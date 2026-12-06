"""Build every Lantern sound from tools/audio/recipes.json into assets/audio/ (OGG Vorbis) and write
assets/audio/audio_catalog.json. Deterministic: the same recipes and code give the same audio.

    python -I tools/audio/build_audio.py                 # build what changed (all of it the first time)
    python -I tools/audio/build_audio.py --only ui. dice # ids starting with these prefixes
    python -I tools/audio/build_audio.py --force         # ignore the cache
    python -I tools/audio/build_audio.py --catalog-only  # just rewrite the catalog from recipes + files

Loudness:
  * music and ambience: ffmpeg loudnorm, two passes (measure, then a linear gain to the target
    integrated loudness with a -1.5 dBTP ceiling);
  * SFX, UI and stings: loudnorm needs about 3 s of audio to mean anything, so short sounds are
    normalized here to a target *maximum momentary* loudness (BS.1770, 400 ms window) with a -3 dBTP
    ceiling, which keeps the perceived level of short and long effects consistent.
Intermediate WAVs live in a build folder outside the repo (LANTERN_AUDIO_BUILD, default: temp).
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ProcessPoolExecutor, as_completed

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import numpy as np  # noqa: E402

import lantern_dsp as d  # noqa: E402

ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
ASSETS = os.path.join(ROOT, "assets", "audio")
RECIPES = os.path.join(HERE, "recipes.json")
CATALOG = os.path.join(ASSETS, "audio_catalog.json")
BUILD = os.environ.get("LANTERN_AUDIO_BUILD") or os.path.join(tempfile.gettempdir(), "lantern_audio_build")
MODULES = {"sfx": "lantern_sfx.py", "moment": "lantern_music.py", "music": "lantern_music.py", "amb": "lantern_ambience.py",
           "crea": "lantern_creatures.py", "foley": "lantern_foley.py", "amb2": "lantern_ambience2.py",
           "music2": "lantern_music2.py", "music3": "lantern_music3.py", "music4": "lantern_music4.py", "music5": "lantern_music5.py", "music6": "lantern_music6.py", "music7": "lantern_music7.py",
           "amb3": "lantern_ambience3.py", "spot": "lantern_ambience3.py"}
# modules a generator module imports helpers from (their code changes the sound too)
DEPS = {"amb": ["lantern_sfx.py"], "crea": ["lantern_sfx.py"], "foley": ["lantern_sfx.py", "lantern_creatures.py"],
        "amb2": ["lantern_sfx.py", "lantern_ambience.py", "lantern_creatures.py"], "music2": ["lantern_music.py"],
        "music3": ["lantern_music.py", "lantern_music2.py"], "music4": ["lantern_music.py", "lantern_music2.py"],
        "music5": ["lantern_music.py", "lantern_music2.py"],
        "music6": ["lantern_music.py", "lantern_music2.py", "lantern_music3.py"],
        "music7": ["lantern_music.py", "lantern_music2.py", "lantern_music5.py"],
        "amb3": ["lantern_sfx.py", "lantern_ambience.py", "lantern_ambience2.py", "lantern_creatures.py", "lantern_music.py"],
        "spot": ["lantern_sfx.py", "lantern_ambience.py", "lantern_ambience2.py", "lantern_creatures.py"]}
LICENCE = "Lantern original: synthesized in code, no third-party material"
SHARED = ["lantern_dsp.py", "lantern_instruments.py", "build_audio.py"]


def file_base(sound_id: str) -> str:
    return sound_id.replace(".", "_")


def out_paths(recipe: dict, cats: dict) -> list[str]:
    cat = cats[recipe["category"]]
    n = int(recipe.get("variants", 1))
    base = file_base(recipe["id"])
    names = [f"{base}.ogg"] if n == 1 else [f"{base}_{v + 1:02d}.ogg" for v in range(n)]
    return [os.path.join(ASSETS, cat["folder"], nm) for nm in names]


def res_path(path: str) -> str:
    return "res://" + os.path.relpath(path, ROOT).replace("\\", "/")


def source_hash(recipe: dict, cats: dict, peaks: dict) -> str:
    h = hashlib.sha256()
    h.update(json.dumps([recipe, cats[recipe["category"]], peaks], sort_keys=True).encode())
    mod = recipe["gen"].split(":")[0]
    files = SHARED + [MODULES[mod]] + DEPS.get(mod, [])
    for f in files:
        with open(os.path.join(HERE, f), "rb") as fh:
            h.update(fh.read())
    return h.hexdigest()[:16]


# ------------------------------------------------------------------------------------------------ render

def render(recipe: dict, v: int) -> tuple[np.ndarray, bool]:
    mod, fn = recipe["gen"].split(":")
    params = recipe.get("params", {})
    seed = int(recipe["seed"]) + 7919 * v
    if mod == "sfx":
        import lantern_sfx
        x = lantern_sfx.SFX[fn](np.random.default_rng(seed), v + int(recipe.get("v_offset", 0)), **params)
        return x, False
    if mod == "moment":
        import lantern_music
        return getattr(lantern_music, fn)(int(recipe["seed"]), v)
    if mod == "music":
        import lantern_music
        return lantern_music.TRACKS[fn](seed=int(recipe["seed"]))
    if mod == "amb":
        import lantern_ambience
        return lantern_ambience.AMBIENCES[fn](np.random.default_rng(seed), **params), True
    if mod == "crea":
        import lantern_creatures
        x = lantern_creatures.CREATURES[fn](np.random.default_rng(seed), v + int(recipe.get("v_offset", 0)), **params)
        return x, False
    if mod == "foley":
        import lantern_foley
        x = lantern_foley.FOLEY[fn](np.random.default_rng(seed), v + int(recipe.get("v_offset", 0)), **params)
        return x, False
    if mod == "amb2":
        import lantern_ambience2
        return lantern_ambience2.AMBIENCES[fn](np.random.default_rng(seed), **params), True
    if mod == "music2":
        import lantern_music2
        return lantern_music2.TRACKS[fn](seed=int(recipe["seed"]))
    if mod in ("music3", "music4", "music5", "music6", "music7"):
        import importlib
        tracks = importlib.import_module("lantern_" + mod).TRACKS
        return tracks[fn](seed=seed, v=v + int(recipe.get("v_offset", 0)))
    if mod == "amb3":
        import lantern_ambience3
        return lantern_ambience3.AMBIENCES[fn](np.random.default_rng(seed), **params), True
    if mod == "spot":
        import lantern_ambience3
        x = lantern_ambience3.SPOTS[fn](np.random.default_rng(seed), v + int(recipe.get("v_offset", 0)), **params)
        return x, False
    raise ValueError(f"unknown generator {recipe['gen']}")


MAX_LIMITING_DB = 6.0


def normalize_short(x: np.ndarray, target: float, peak_db: float) -> tuple[np.ndarray, dict]:
    """Gain to the target max-momentary loudness. When the peaks would cross the ceiling, up to 6 dB of
    transparent look-ahead limiting shaves them (impacts are mostly peak), then the level is settled again."""
    ld = d.loudness(x)
    gain = target - ld["momentary_max"]
    limiting = 0.0
    y = x * d.db(gain)
    over = ld["true_peak"] + gain - peak_db
    if over > 0:
        limiting = min(over, MAX_LIMITING_DB)
        y = x * d.db(gain - over + limiting)  # peaks now sit `limiting` dB over the ceiling...
        y = d.limiter(y, peak_db - 0.5)       # ...and the limiter takes them back under it
        for _ in range(3):  # settle: limiting lowers loudness a little; true peak must stay under the ceiling
            ld2 = d.loudness(y)
            fix = min(target - ld2["momentary_max"], peak_db - ld2["true_peak"])
            if abs(fix) < 0.1:
                break
            y = y * d.db(fix) if fix < 0 else d.limiter(y * d.db(fix), peak_db - 0.5)
    ld3 = d.loudness(y)
    return y, {"gain_db": round(gain, 2), "peak_limited": ld3["momentary_max"] < target - 0.5,
               "limiting_db": round(limiting, 1), "momentary_max": round(ld3["momentary_max"], 2),
               "true_peak": round(ld3["true_peak"], 2)}


def ffmpeg(args: list[str]) -> subprocess.CompletedProcess:
    return subprocess.run(["ffmpeg", "-hide_banner", "-nostdin", "-y"] + args, capture_output=True, text=True)


def _last_json(text: str) -> dict:
    a = text.rindex("{")
    b = text.rindex("}")
    return json.loads(text[a:b + 1])


def encode(wav: str, ogg: str, quality: int, channels: int, loudnorm: tuple[float, float] | None) -> dict:
    os.makedirs(os.path.dirname(ogg), exist_ok=True)
    info: dict = {}
    af = []
    if loudnorm is not None:
        target, tp = loudnorm
        base = f"loudnorm=I={target}:TP={tp}:LRA=20"
        r = ffmpeg(["-i", wav, "-af", base + ":print_format=json", "-f", "null", "-"])
        m = _last_json(r.stderr)
        gain = target - float(m["input_i"])
        if float(m["input_tp"]) + gain > tp:
            # a linear gain would cross the ceiling: take the largest linear gain that doesn't
            gain = tp - float(m["input_tp"])
        # second pass: loudnorm with the measured values, linear mode (one fixed gain, no pumping)
        meas = (f":measured_I={m['input_i']}:measured_TP={m['input_tp']}:measured_LRA={m['input_lra']}"
                f":measured_thresh={m['input_thresh']}:offset={m['target_offset']}:linear=true:print_format=json")
        af = [base + meas, "aresample=44100"]
        info = {"input_i": float(m["input_i"]), "input_tp": float(m["input_tp"]), "gain_db": round(gain, 2)}
        tmp = ogg + ".tmp.wav"
        r2 = ffmpeg(["-i", wav, "-af", ",".join(af), "-ar", "44100", "-c:a", "pcm_f32le", tmp])
        m2 = _last_json(r2.stderr)
        info["normalization"] = m2.get("normalization_type", "?")
        if info["normalization"] != "linear":
            # loudnorm refused linear mode: apply the equivalent fixed gain ourselves
            r2 = ffmpeg(["-i", wav, "-af", f"volume={gain:.3f}dB", "-c:a", "pcm_f32le", tmp])
            info["normalization"] = "linear (volume)"
        src = tmp
    else:
        src = wav
    r3 = ffmpeg(["-i", src, "-ac", str(channels), "-ar", "44100", "-c:a", "libvorbis", "-q:a", str(quality),
                 "-map_metadata", "-1", "-fflags", "+bitexact", ogg])
    if loudnorm is not None:
        os.remove(src)
    if r3.returncode != 0:
        raise RuntimeError(r3.stderr[-2000:])
    return info


def build_one(recipe: dict, cats: dict, peaks: dict) -> dict:
    t0 = time.time()
    cat = cats[recipe["category"]]
    paths = out_paths(recipe, cats)
    target = float(recipe.get("target", cat["target"]))
    stats = []
    loop = False
    seconds = []
    for v, ogg in enumerate(paths):
        x, loop = render(recipe, v)
        x = np.asarray(x, dtype=float)
        if cat["channels"] == 1:
            x = d.mono(x)
        else:
            x = d.stereo(x)
        x = d.remove_dc(x)
        wav = os.path.join(BUILD, "wav", os.path.basename(ogg).replace(".ogg", ".wav"))
        os.makedirs(os.path.dirname(wav), exist_ok=True)
        if cat["norm"] == "momentary":
            x, st = normalize_short(x, target, peaks["sfx"])
            d.write_wav(wav, x)
            st.update(encode(wav, ogg, cat["quality"], cat["channels"], None))
        else:
            # leave headroom in the float WAV; loudnorm sets the final level
            pk = np.abs(x).max()
            if pk > 0.9:
                x = x * (0.9 / pk)
            d.write_wav(wav, x)
            st = encode(wav, ogg, cat["quality"], cat["channels"], (target, peaks["loudnorm"]))
        seconds.append(round(len(x) / d.SR, 3))
        stats.append(st)
    return {"id": recipe["id"], "files": [res_path(p) for p in paths], "loop": loop, "seconds": seconds,
            "stats": stats, "build_s": round(time.time() - t0, 1)}


# ----------------------------------------------------------------------------------------------- catalog

def source_of(recipe: dict) -> str:
    """Where a sound comes from: every Lantern sound is rendered by a function in tools/audio."""
    if "source" in recipe:
        return recipe["source"]
    mod, fn = recipe["gen"].split(":")
    return f"procedural: tools/audio/{MODULES[mod]} {fn} (seed {recipe['seed']})"


def write_catalog(recipes: dict, built: dict) -> None:
    cats = recipes["categories"]
    sounds = []
    for r in recipes["sounds"]:
        cat = cats[r["category"]]
        paths = out_paths(r, cats)
        b = built.get(r["id"], {})
        loop = bool(r.get("loop", False))
        sounds.append({
            "id": r["id"],
            "category": r["category"],
            "files": [res_path(p) for p in paths],
            "volume_db": float(r.get("volume_db", 0.0)),
            "pitch_variation": float(r.get("pitch_variation", 0.0)),
            "loop": loop,
            "bus": r.get("bus", cat["bus"]),
            "tags": r.get("tags", []),
            "seconds": b.get("seconds", []),
            "source": source_of(r),
            "licence": r.get("licence", LICENCE),
        })
    out = {
        "version": 1,
        "about": "Every sound Lantern ships. Generated by tools/audio/build_audio.py from tools/audio/recipes.json; "
                 "do not edit by hand. Play by id through AudioDirector (game/audio/audio_director.gd); "
                 "assets/audio/audio_mix.json maps game moments to these ids.",
        "buses": sorted({s["bus"] for s in sounds}),
        "sounds": sounds,
    }
    with open(CATALOG, "w", encoding="utf-8", newline="\n") as fh:
        json.dump(out, fh, indent=1)
        fh.write("\n")


MINIMAL_IMPORT = """[remap]

importer="oggvorbisstr"
type="AudioStreamOggVorbis"

[params]

loop={loop}
loop_offset=0
bpm=0
beat_count=0
bar_beats=4
"""


def sync_imports(recipes: dict, mirror: str | None) -> int:
    """Godot's .import files carry the OGG loop flag. Copy the ones a mirror's import generated (so uids are
    stable), set loop=true exactly for the looping sounds, and seed a minimal file where none exists yet:
    Godot keeps the [params] it finds when it imports, and fills in the rest."""
    import re
    changed = 0
    for r in recipes["sounds"]:
        loop = "true" if r.get("loop", False) else "false"
        for path in out_paths(r, recipes["categories"]):
            imp = path + ".import"
            text = None
            if mirror:
                m = os.path.join(mirror, os.path.relpath(imp, ROOT))
                if os.path.exists(m):
                    text = open(m, encoding="utf-8").read()
            if text is None and os.path.exists(imp):
                text = open(imp, encoding="utf-8").read()
            if text is None:
                text = MINIMAL_IMPORT.format(loop=loop)
            text = re.sub(r"(?m)^loop=(true|false)$", f"loop={loop}", text)
            old = open(imp, encoding="utf-8").read() if os.path.exists(imp) else None
            if text != old:
                with open(imp, "w", encoding="utf-8", newline="\n") as fh:
                    fh.write(text)
                changed += 1
    print(f"import files: {changed} written")
    return changed


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--only", nargs="*", default=[])
    ap.add_argument("--force", action="store_true")
    ap.add_argument("--catalog-only", action="store_true")
    ap.add_argument("--imports", nargs="?", const="", default=None,
                    help="only sync the .import files (loop flags); optionally copy uids from this mirror folder")
    ap.add_argument("--workers", type=int, default=max(2, min(10, (os.cpu_count() or 4) - 2)))
    a = ap.parse_args()
    with open(RECIPES, encoding="utf-8") as fh:
        recipes = json.load(fh)
    cats = recipes["categories"]
    peaks = recipes["peak_dbtp"]
    if a.imports is not None:
        sync_imports(recipes, a.imports or None)
        return 0
    os.makedirs(BUILD, exist_ok=True)
    stamp_file = os.path.join(BUILD, "stamps.json")
    stamps = json.load(open(stamp_file, encoding="utf-8")) if os.path.exists(stamp_file) else {}
    built_file = os.path.join(BUILD, "built.json")
    built = json.load(open(built_file, encoding="utf-8")) if os.path.exists(built_file) else {}
    todo = []
    for r in recipes["sounds"]:
        if a.only and not any(r["id"].startswith(p) for p in a.only):
            continue
        h = source_hash(r, cats, peaks)
        exists = all(os.path.exists(p) for p in out_paths(r, cats))
        if a.force or not exists or stamps.get(r["id"]) != h:
            todo.append((r, h))
    if not a.catalog_only and todo:
        order = {"music": 0, "ambience": 1}
        todo.sort(key=lambda rh: order.get(rh[0]["category"], 2))
        print(f"building {len(todo)} sounds with {a.workers} workers into {ASSETS}")
        t0 = time.time()
        with ProcessPoolExecutor(a.workers) as ex:
            futs = {ex.submit(build_one, r, cats, peaks): (r, h) for r, h in todo}
            for f in as_completed(futs):
                r, h = futs[f]
                try:
                    res = f.result()
                except Exception as e:  # report and carry on, so one bad recipe doesn't sink the batch
                    print(f"FAILED {r['id']}: {e!r}")
                    continue
                stamps[r["id"]] = h
                built[r["id"]] = res
                extra = ""
                if res["stats"] and "normalization" in res["stats"][0]:
                    extra = f" loudnorm in {res['stats'][0]['input_i']:.1f} LUFS, {res['stats'][0]['normalization']}"
                elif res["stats"]:
                    lim = sum(1 for s in res["stats"] if s.get("peak_limited"))
                    extra = f" gain {res['stats'][0]['gain_db']:+.1f} dB" + (f" ({lim} peak-limited)" if lim else "")
                print(f"  {r['id']:28s} {len(res['files'])} file(s) {res['build_s']:6.1f}s{extra}", flush=True)
                with open(stamp_file, "w", encoding="utf-8") as fh:
                    json.dump(stamps, fh, indent=1)
                with open(built_file, "w", encoding="utf-8") as fh:
                    json.dump(built, fh, indent=1)
        print(f"done in {time.time() - t0:.0f} s")
    write_catalog(recipes, built)
    sync_imports(recipes, None)
    # remove files no recipe makes any more
    keep = {os.path.normcase(p) for r in recipes["sounds"] for p in out_paths(r, cats)}
    for dirpath, _, files in os.walk(ASSETS):
        for f in files:
            p = os.path.join(dirpath, f)
            if f.endswith(".ogg") and os.path.normcase(p) not in keep:
                os.remove(p)
                if os.path.exists(p + ".import"):
                    os.remove(p + ".import")
                print("removed stale", os.path.relpath(p, ROOT))
    total = sum(os.path.getsize(os.path.join(dp, f)) for dp, _, fs in os.walk(ASSETS) for f in fs if f.endswith(".ogg"))
    print(f"catalog: {len(recipes['sounds'])} sounds, {total / 1e6:.1f} MB of OGG")
    return 0


if __name__ == "__main__":
    sys.exit(main())
