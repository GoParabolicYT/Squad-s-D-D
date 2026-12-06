"""Audit Lantern's audio: clipping, DC offset, clicks, loop seams, loudness, and spectrogram images.

    python -I tools/audio/audit_audio.py [--files a.ogg b.ogg] [--spectrograms out_dir] [--readme]

Without --files it audits everything listed in assets/audio/audio_catalog.json. --readme rewrites the
loudness table in tools/audio/README.md (between the AUDIT markers).
"""
from __future__ import annotations

import argparse
import json
import math
import os
import sys
from concurrent.futures import ProcessPoolExecutor

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import numpy as np  # noqa: E402

import lantern_dsp as d  # noqa: E402

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
CATALOG = os.path.join(ROOT, "assets", "audio", "audio_catalog.json")
README = os.path.join(ROOT, "tools", "audio", "README.md")


def _local_rms(x: np.ndarray, win: int) -> np.ndarray:
    c = np.concatenate([[0.0], np.cumsum(x * x)])
    half = win // 2
    idx = np.arange(len(x))
    lo = np.clip(idx - half, 0, len(x))
    hi = np.clip(idx + half, 0, len(x))
    return np.sqrt((c[hi] - c[lo]) / np.maximum(hi - lo, 1))


def clicks(x: np.ndarray) -> int:
    """Count isolated sample discontinuities: second differences far above their neighbourhood (and above
    what the signal's own high band would explain). Musical transients rise over several samples; a click is
    a step at one sample."""
    m = d.mono(x)
    if len(m) < 64:
        return 0
    dd = np.abs(np.diff(m, 2))
    ref = _local_rms(np.diff(m, 2), 441) + 1e-5
    hits = np.where((dd > 10 * ref) & (dd > 0.02))[0]
    if len(hits) == 0:
        return 0
    return int(1 + np.sum(np.diff(hits) > 64))


def seam(x: np.ndarray) -> dict:
    """Loop seam check: the jump from the last sample to the first, against typical sample-to-sample steps,
    plus the level 50 ms either side of the seam."""
    m = x if x.ndim == 2 else x[:, None]
    step = np.abs(m[0] - m[-1]).max()
    typical = np.percentile(np.abs(np.diff(m, axis=0)), 99.5)
    w = d.n_of(0.05)
    def jump(i: int) -> float:
        a = math.sqrt(np.mean(np.take(m, range(i - w, i), axis=0, mode="wrap") ** 2)) + 1e-9
        b = math.sqrt(np.mean(np.take(m, range(i, i + w), axis=0, mode="wrap") ** 2)) + 1e-9
        return 20 * math.log10(b / a)
    at_seam = jump(0)
    rng = np.random.default_rng(1)
    others = np.abs([jump(int(i)) for i in rng.integers(w, len(m) - w, 300)])
    rank = float(np.mean(others < abs(at_seam)))  # 0.99 = only 1 % of cut points change level more than the seam
    return {"step": float(step), "typical": float(typical), "ratio": float(step / (typical + 1e-9)),
            "level_jump_db": float(at_seam), "level_jump_rank": rank}


def audit_file(args: tuple[str, bool]) -> dict:
    path, loop = args
    x = d.read_audio(path)
    mx = float(np.abs(x).max())
    dc = float(np.abs(x.mean(axis=0)).max())
    ld = d.loudness(x)
    res = {
        "file": os.path.relpath(path, ROOT).replace("\\", "/"),
        "seconds": len(x) / d.SR,
        "channels": x.shape[1],
        "peak_db": 20 * math.log10(max(mx, 1e-9)),
        "clipped": int(np.sum(np.abs(x) >= 0.999)),
        "dc": dc,
        "clicks": clicks(x),
        "lufs_i": ld["integrated"],
        "lufs_m_max": ld["momentary_max"],
        "lufs_s_max": ld["short_max"],
        "true_peak": ld["true_peak"],
        "loop": loop,
        "start_abs": float(np.abs(x[0]).max()),
        "end_abs": float(np.abs(x[-1]).max()),
    }
    if loop:
        res["seam"] = seam(x)
    return res


# ------------------------------------------------------------------------------------------ spectrogram

def _colormap(v: np.ndarray) -> np.ndarray:
    """Perceptual-ish 'magma' style ramp without matplotlib: v in [0,1] -> RGB uint8."""
    stops = np.array([[0, 0, 4], [40, 11, 84], [101, 21, 110], [159, 42, 99], [212, 72, 66], [245, 125, 21],
                      [250, 193, 39], [252, 255, 164]], dtype=float)
    pos = np.clip(v, 0, 1) * (len(stops) - 1)
    i = np.floor(pos).astype(int)
    i2 = np.minimum(i + 1, len(stops) - 1)
    f = (pos - i)[..., None]
    return (stops[i] * (1 - f) + stops[i2] * f).astype(np.uint8)


def spectrogram_png(path: str, out_png: str, width: int = 1400, height: int = 420, fmin: float = 30.0,
                    max_seconds: float | None = None) -> None:
    from PIL import Image, ImageDraw
    x = d.mono(d.read_audio(path))
    if max_seconds:
        x = x[: d.n_of(max_seconds)]
    nfft = 4096
    hop = max(64, (len(x) - nfft) // width) if len(x) > nfft else 64
    win = np.hanning(nfft)
    frames = []
    for s in range(0, max(1, len(x) - nfft), hop):
        seg = x[s:s + nfft]
        if len(seg) < nfft:
            seg = np.pad(seg, (0, nfft - len(seg)))
        frames.append(np.abs(np.fft.rfft(seg * win)))
    S = np.array(frames).T + 1e-9
    freqs = np.fft.rfftfreq(nfft, 1 / d.SR)
    # log-frequency rows
    rows = np.geomspace(fmin, 20000, height)
    idx = np.clip(np.searchsorted(freqs, rows), 1, len(freqs) - 1)
    img_db = 20 * np.log10(S[idx][::-1])
    top = np.percentile(img_db, 99.7)
    v = np.clip((img_db - (top - 80)) / 80, 0, 1)
    rgb = _colormap(v)
    im = Image.fromarray(rgb).resize((width, height))
    canvas = Image.new("RGB", (width + 60, height + 40), (20, 20, 24))
    canvas.paste(im, (55, 5))
    dr = ImageDraw.Draw(canvas)
    for f in (50, 100, 200, 500, 1000, 2000, 5000, 10000, 20000):
        y = 5 + int((1 - math.log(f / fmin) / math.log(20000 / fmin)) * (height - 1))
        dr.line([(50, y), (55, y)], fill=(200, 200, 200))
        dr.text((2, y - 6), f"{f // 1000}k" if f >= 1000 else str(f), fill=(200, 200, 200))
    dur = len(x) / d.SR
    step = 1 if dur < 4 else (5 if dur < 30 else (10 if dur < 90 else 20))
    t = 0.0
    while t <= dur:
        xp = 55 + int(t / dur * (width - 1))
        dr.line([(xp, height + 5), (xp, height + 10)], fill=(200, 200, 200))
        dr.text((xp - 8, height + 12), f"{t:g}s", fill=(200, 200, 200))
        t += step
    dr.text((60, height + 26), os.path.basename(path), fill=(240, 220, 160))
    canvas.save(out_png)


# ------------------------------------------------------------------------------------------------ main

def catalog_files() -> list[tuple[str, bool]]:
    with open(CATALOG, encoding="utf-8") as fh:
        cat = json.load(fh)
    out = []
    for e in cat["sounds"]:
        for f in e["files"]:
            out.append((os.path.join(ROOT, f.replace("res://", "")), bool(e.get("loop", False))))
    return out


def problems(r: dict) -> list[str]:
    p = []
    if r["clipped"]:
        p.append(f"{r['clipped']} clipped samples")
    if r["true_peak"] > -0.5:
        p.append(f"true peak {r['true_peak']:.1f} dBTP")
    if r["dc"] > 0.002:
        p.append(f"DC offset {r['dc']:.4f}")
    if r["clicks"]:
        p.append(f"{r['clicks']} click(s)")
    if r["loop"]:
        s = r["seam"]
        # music loops restart on a downbeat, so a level rise there is the music, not a seam
        level_odd = abs(s["level_jump_db"]) > 3 and s["level_jump_rank"] > 0.99 and "/music/" not in r["file"]
        if s["ratio"] > 1.5 or level_odd:
            p.append(f"loop seam step {s['step']:.4f} ({s['ratio']:.2f}x typical), level jump {s['level_jump_db']:.1f} dB")
    else:
        if r["start_abs"] > 0.05:
            p.append(f"starts at {r['start_abs']:.3f} (not from silence)")
        if r["end_abs"] > 0.01:
            p.append(f"ends at {r['end_abs']:.3f} (not at silence)")
    return p


def write_readme_table(results: list[dict]) -> None:
    lines = ["| File | Length | Loop | Integrated LUFS | Max momentary LUFS | True peak dBTP | Clicks | Seam |",
             "|---|---|---|---|---|---|---|---|"]
    for r in sorted(results, key=lambda r: r["file"]):
        seam_txt = f"{r['seam']['ratio']:.2f}x, {r['seam']['level_jump_db']:+.1f} dB" if r["loop"] else ""
        name = r["file"].replace("assets/audio/", "")
        lufs_i = f"{r['lufs_i']:.1f}" if r["lufs_i"] > -69 else "short"
        lines.append(f"| {name} | {r['seconds']:.1f} s | {'yes' if r['loop'] else ''} | {lufs_i} | "
                     f"{r['lufs_m_max']:.1f} | {r['true_peak']:.1f} | {r['clicks']} | {seam_txt} |")
    table = "\n".join(lines)
    with open(README, encoding="utf-8") as fh:
        text = fh.read()
    a = text.index("<!-- AUDIT:BEGIN -->")
    b = text.index("<!-- AUDIT:END -->")
    text = text[:a] + "<!-- AUDIT:BEGIN -->\n" + table + "\n" + text[b:]
    with open(README, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(text)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--files", nargs="*")
    ap.add_argument("--loop", action="store_true", help="treat --files as loops")
    ap.add_argument("--spectrograms", help="write spectrogram PNGs of --files (or a default selection) here")
    ap.add_argument("--readme", action="store_true")
    ap.add_argument("--json", help="write the full results here")
    ap.add_argument("--workers", type=int, default=8)
    a = ap.parse_args()
    files = [(f, a.loop) for f in a.files] if a.files else catalog_files()
    if a.spectrograms:
        os.makedirs(a.spectrograms, exist_ok=True)
        for f, _ in files:
            spectrogram_png(f, os.path.join(a.spectrograms, os.path.splitext(os.path.basename(f))[0] + ".png"))
        return 0
    with ProcessPoolExecutor(a.workers) as ex:
        results = list(ex.map(audit_file, files))
    bad = 0
    for r in results:
        p = problems(r)
        if p:
            bad += 1
            print(f"PROBLEM {r['file']}: " + "; ".join(p))
    total = sum(os.path.getsize(f) for f, _ in files)
    print(f"{len(results)} files, {bad} with problems, {total / 1e6:.1f} MB")
    if a.json:
        with open(a.json, "w", encoding="utf-8") as fh:
            json.dump(results, fh, indent=1)
    if a.readme:
        write_readme_table(results)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())


def contact_sheet(paths: list[str], out_png: str, cols: int = 4, tile_w: int = 420, tile_h: int = 150) -> None:
    """Small spectrogram + waveform tiles for many files in one image (for quick visual review)."""
    from PIL import Image, ImageDraw
    rows = (len(paths) + cols - 1) // cols
    sheet = Image.new("RGB", (cols * (tile_w + 10) + 10, rows * (tile_h + 60) + 10), (16, 16, 20))
    dr = ImageDraw.Draw(sheet)
    for k, p in enumerate(paths):
        x = d.mono(d.read_audio(p))
        nfft = 1024
        hop = max(16, (len(x) - nfft) // tile_w) if len(x) > nfft else 16
        win = np.hanning(nfft)
        frames = [np.abs(np.fft.rfft(np.pad(x[s:s + nfft], (0, max(0, nfft - len(x[s:s + nfft])))) * win))
                  for s in range(0, max(1, len(x) - nfft // 2), hop)]
        S = np.array(frames).T + 1e-9
        freqs = np.fft.rfftfreq(nfft, 1 / d.SR)
        rws = np.geomspace(40, 20000, tile_h)
        idx = np.clip(np.searchsorted(freqs, rws), 1, len(freqs) - 1)
        img_db = 20 * np.log10(S[idx][::-1])
        top = img_db.max()
        v = np.clip((img_db - (top - 70)) / 70, 0, 1)
        im = Image.fromarray(_colormap(v)).resize((tile_w, tile_h))
        cx = 10 + (k % cols) * (tile_w + 10)
        cy = 10 + (k // cols) * (tile_h + 60)
        sheet.paste(im, (cx, cy))
        # waveform envelope
        env_n = tile_w
        seg = max(1, len(x) // env_n)
        m = np.abs(x[: seg * env_n]).reshape(env_n, seg).max(axis=1) if len(x) >= env_n else np.abs(x)
        m = m / (m.max() + 1e-12)
        for i in range(len(m)):
            dr.line([(cx + i, cy + tile_h + 30), (cx + i, cy + tile_h + 30 - int(m[i] * 20))], fill=(120, 200, 140))
        dr.text((cx, cy + tile_h + 33), f"{os.path.basename(p)}  {len(x) / d.SR:.2f}s", fill=(240, 220, 160))
    sheet.save(out_png)
