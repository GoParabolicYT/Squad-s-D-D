#!/usr/bin/env python3
"""Story conformance check (owner order, 2026-12-06): does what is BUILT match the story, area by area?

Reads the private story data in campaign/ (git-ignored) and the built scenes and models, and lists every mismatch as a flag:
which enemies are in each area, how many, hidden or visible, what they are doing (pose), which model, whether the model
is rigged, animated, grounded and within the texture cap, and whether the area's size, ambience and lights fit its brief.

  python -I tools/qa/story_conformance.py            # writes the two files below, prints a summary
  python -I tools/qa/story_conformance.py --counts   # prints only the counts JSON (story-free)

Output:
  docs/qa/private/story_conformance.json   FULL detail with story specifics (git-ignored: never commit)
  docs/qa/story_conformance_counts.json    counts only, no names, no story text (safe to commit)
Reviews: docs/qa/private/story_reviews.json lists flags a person has looked at: [{"key", "status": "accepted"|"fixed", "by", "note", "at"}].
A flag with a review is "signed off" and is not counted as open. "accepted" means the build differs from the preset on purpose.

Exit code 0 = no open P0/P1 flag, 1 = open P0 or P1 flags, 2 = the story data is missing (no campaign/ folder).
"""
import datetime
import json
import os
import re
import shutil
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
CAMP = os.path.join(ROOT, "campaign")
PRIV = os.path.join(ROOT, "docs", "qa", "private")
COUNTS = os.path.join(ROOT, "docs", "qa", "story_conformance_counts.json")
FULL = os.path.join(PRIV, "story_conformance.json")
REVIEWS = os.path.join(PRIV, "story_reviews.json")

REQUIRED_ROLES = ["idle", "walk", "run", "attack", "hit", "death"]
TEX_CAP = 2048
MAX_TRIS = 60000
# Words in a token's name that say what it is doing; the scene must then carry a "pose" for it (the table's token field).
ACTIVITY = re.compile(r"\b(asleep|sleeping|sleeps|feeding|eating|dicing|cook|cooking|sorting|polishing|map table|on watch|lookout|"
                      r"sentry|gong|throne|crouch\w*|hiding|waiting|praying|drinking|brawl\w*|fishing|reading|writing)\b", re.I)


def jload(path, default=None):
    try:
        with open(path, "r", encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def res_path(p):
    p = str(p or "")
    if p.startswith("res://"):
        p = p[6:]
    return os.path.join(ROOT, p.replace("/", os.sep)) if p else ""


def look_of(model):
    m = re.search(r"(monster_\d+)", str(model or ""))
    return m.group(1) if m else ""


# Who is a foe and who is townsfolk (agreed with the interiors chat 05:40, QO-007). Every foe() token in the built scenes carries this ring colour and no
# NPC does (checked 05:40: 81 of 81 monster tokens have it, 0 others). Townsfolk may stand on a library model (a human body in the monster library)
# if they carry a `variant` from game/table/data/token_variants.json. The rule cannot hide an enemy: a monster-model token WITHOUT the ring colour and
# without a townsfolk variant, or a ring-coloured token without a monster model, is "unclear": it is counted as an enemy AND flagged (TOKEN-ROLE).
ENEMY_RING = "c94f3c"      # compared without a leading '#', in lower case: the scenes spell it "c94f3c"
_VARIANTS = None


def townsfolk_variants():
    global _VARIANTS
    if _VARIANTS is None:
        d = jload(os.path.join(ROOT, "game", "table", "data", "token_variants.json"), {})
        _VARIANTS = set((d.get("variants") or {}).keys()) if isinstance(d, dict) else set()
    return _VARIANTS


def token_role(t):
    """'enemy', 'npc' (library model + townsfolk variant, no ring), 'unclear' (role cannot be told) or '' (no library model, no ring)."""
    ring = str(t.get("color") or "").strip().lstrip("#").lower() == ENEMY_RING
    if look_of(t.get("model")):
        if ring:
            return "enemy"
        return "npc" if str(t.get("variant") or "") in townsfolk_variants() else "unclear"
    return "unclear" if ring else ""


def squares(text):
    m = re.search(r"(\d+)\s*[xX×]\s*(\d+)", str(text or ""))
    return (int(m.group(1)), int(m.group(2))) if m else None


def _rows(x):
    """The rows of a scene section, whether the file keeps them as a dict (id -> row) or a list."""
    if isinstance(x, dict):
        return [v for v in x.values() if isinstance(v, dict)]
    return [v for v in (x or []) if isinstance(v, dict)]


def lit_sources(sc):
    """How many things give light on a built map, by the engine's own rule (core/vision/vision_query.gd light_sources):
    enabled map lights, props whose light reaches (light.dim > 0), and fires."""
    n = len([l for l in _rows(sc.get("lights")) if l.get("enabled", True)])
    n += len([p for p in _rows(sc.get("props")) if isinstance(p.get("light"), dict) and float(p["light"].get("dim", 0) or 0) > 0])
    return n + len(_rows(sc.get("fires")))


class Flags:
    def __init__(self, reviews):
        self.items = []
        self.reviews = {r.get("key"): r for r in reviews if isinstance(r, dict)}

    def add(self, code, key, severity, stream, day, chapter, where, text, fix=""):
        full_key = "%s:%s" % (code, key)
        rev = self.reviews.get(full_key)
        self.items.append({"key": full_key, "code": code, "severity": severity, "stream": stream, "day": day, "chapter": chapter,
                           "where": where, "text": text, "fix": fix, "signed_off": bool(rev and rev.get("status") in ("accepted", "fixed")),
                           "review": rev or None})


def severity_for(day, base="P1"):
    if day == 2:
        return "P0"      # the 15:00 session plays day 2
    if day == 3:
        return "P1"
    return "P2" if base == "P1" else base


def main():
    counts_only = "--counts" in sys.argv
    if not os.path.isdir(CAMP):
        print("story_conformance: no campaign/ folder here, nothing to check (exit 2)")
        return 2
    story = jload(os.path.join(CAMP, "story_outline.json"), {})
    presets = (jload(os.path.join(CAMP, "encounters", "days_1_3.json"), {}) or {}).get("presets", [])
    areas = (jload(os.path.join(CAMP, "areas_todo.json"), {}) or {}).get("areas", [])
    index = (jload(os.path.join(CAMP, "interiors", "index.json"), {}) or {}).get("interiors", [])
    tmodels = (jload(os.path.join(CAMP, "monsters", "token_models.json"), {}) or {}).get("models", {})
    reviews = jload(REVIEWS, [])
    reviews = reviews if isinstance(reviews, list) else reviews.get("reviews", [])
    srd = {}
    import glob
    for p in glob.glob(os.path.join(ROOT, "content", "srd51", "monsters_*.json")):
        for e in (jload(p, {}) or {}).get("entries", []):
            srd[e["id"]] = e
    fl = Flags(reviews)
    detail = {"generated": datetime.datetime.now().isoformat(timespec="seconds"), "days": [], "monsters": {}, "interiors": {}}

    # ---- the interiors and their scene files
    interiors = {}
    for it in index:
        maps = []
        for m in it.get("maps", []):
            path = os.path.join(CAMP, "interiors", m.get("file", ""))
            sc = jload(path)
            maps.append({"floor": m.get("floor"), "file": m.get("file"), "exists": sc is not None, "cols": m.get("cols"), "rows": m.get("rows"),
                         "ambience": m.get("ambience"), "music": m.get("music"), "scene": sc})
        interiors[it["id"]] = {"entry": it, "maps": maps}

    # ---- monsters: files, rig, clips, grounding, textures
    looks = set()
    for p in presets:
        for g in p.get("groups", []):
            if g.get("look"):
                looks.add(g["look"])
    for it in interiors.values():
        for m in it["maps"]:
            for t in (m["scene"] or {}).get("tokens", []):
                if look_of(t.get("model")):
                    looks.add(look_of(t["model"]))
    for look in sorted(looks):
        d = os.path.join(CAMP, "monsters", look)
        meta = jload(os.path.join(d, "meta.json"))
        glb = os.path.join(d, look + ".glb")
        info = {"glb": os.path.exists(glb), "import": os.path.exists(glb + ".import"), "meta": meta is not None}
        if meta:
            cmap = meta.get("clip_map", {}) or {}
            info["rig"] = (meta.get("rig") or {}).get("type")
            info["roles"] = sorted(cmap.keys())
            info["tris"] = meta.get("triangles")
            info["tex"] = [t.get("size") for t in meta.get("textures", [])]
            info["grounding"] = (meta.get("grounding") or {}).get("verdict")
            info["height_m"] = meta.get("height_m")
        detail["monsters"][look] = info
        sev = "P1"
        if not info["glb"]:
            fl.add("MODEL-FILE", look, "P0", "monsters", 0, "", look, "%s has no .glb on disk" % look, "export the model to campaign/monsters/%s/%s.glb" % (look, look))
            continue
        if not info["import"]:
            fl.add("MODEL-IMPORT", look, sev, "monsters", 0, "", look, "%s has not been imported by Godot (no .glb.import)" % look, "open the project once so Godot imports it, commit the .import")
        if not meta:
            fl.add("MODEL-META", look, sev, "monsters", 0, "", look, "%s has no meta.json (rig, clips, audits)" % look, "write meta.json in the monsters' format")
            continue
        missing = [r for r in REQUIRED_ROLES if r not in info["roles"]]
        if missing:
            fl.add("MODEL-CLIPS", look, sev, "monsters", 0, "", look, "%s lacks clips for: %s" % (look, ", ".join(missing)), "add the clips and list them in meta.json clip_map")
        if not (str(info.get("grounding")) == "pass" or str(info.get("grounding")).startswith("floats (declared)")):
            fl.add("MODEL-GROUND", look, sev, "monsters", 0, "", look, "%s grounding audit is '%s' (rule 8: nothing floats or sinks)" % (look, info.get("grounding")), "fix the clips so the lowest point stays within 2 cm above / 5 cm below the board")
        if any(isinstance(s, list) and max(s) > TEX_CAP for s in info.get("tex", [])):
            fl.add("MODEL-TEX", look, sev, "monsters", 0, "", look, "%s has a texture above %d px (asset_quality v2 caps monsters at 2K)" % (look, TEX_CAP), "downscale the textures to 2048 and re-export")
        if (info.get("tris") or 0) > MAX_TRIS:
            fl.add("MODEL-TRIS", look, sev, "monsters", 0, "", look, "%s has %s triangles (budget %d)" % (look, info.get("tris"), MAX_TRIS), "retopologise or decimate")
        vis = [r for r in reviews if isinstance(r, dict) and r.get("kind") == "visual" and r.get("monster") == look and r.get("status") in ("accepted", "fixed")]
        if not vis:
            fl.add("MODEL-VISUAL", look, "P1", "qa", 0, "", look, "%s has not been looked at on screen yet (idle, walk, attack, death, the clips the scenes use)" % look, "QA contact sheet + sign-off in story_reviews.json (kind visual)")

    # SRD ids named by the encounter presets must have a model mapping
    for p in presets:
        for g in p.get("groups", []):
            mid = g.get("monster")
            if g.get("look") and mid not in tmodels:
                fl.add("MODEL-MAPPING", str(mid), severity_for(p.get("day", 2)), "monsters", p.get("day"), p.get("chapter"), p.get("id"),
                       "the encounter uses SRD monster '%s' but monsters/token_models.json has no entry for it" % mid, "add it to token_models.json")

    # ---- chapter by chapter (days 1-3 are built; later days are outlines)
    npc_placeholder_total = 0
    npc_on_model_total = 0
    activity_missing_total = 0
    for day in story.get("days", []):
        dn = day.get("day")
        built_day = dn in (1, 2, 3)
        dentry = {"day": dn, "title": day.get("title"), "built": built_day, "chapters": []}
        for ch in day.get("chapters", []):
            cid = ch.get("id")
            centry = {"id": cid, "title": ch.get("title"), "places": ch.get("place_ids", []), "interiors": [], "enemies": []}
            if not built_day:
                dentry["chapters"].append(centry)
                continue
            # Enemy counts use only the interiors the index assigns to this chapter (an interior reused by a recap chapter is not counted twice);
            # coverage (is anything built for the chapter's places?) also accepts an interior found by place id.
            its = [i for i in interiors.values() if cid in (i["entry"].get("chapter_ids") or [])]
            by_place = [i for i in interiors.values() if i["entry"].get("place_id") in (ch.get("place_ids") or []) and i not in its]
            sev = severity_for(dn)
            if not its and not by_place:
                fl.add("AREA-MISSING", cid, sev, "interiors", dn, cid, cid, "no interior is built for this chapter's places %s" % (ch.get("place_ids"),), "build the area (areas_todo.json / interiors/index.json)")
            placed = {}      # look -> [count, hidden]
            for i in its + by_place:
                centry["interiors"].append(i["entry"]["id"])
            for i in its:
                for m in i["maps"]:
                    for t in (m["scene"] or {}).get("tokens", []):
                        lk = look_of(t.get("model"))
                        if lk and token_role(t) != "npc":      # townsfolk on a library model are not enemies; an unclear role still counts as one
                            row = placed.setdefault(lk, [0, 0])
                            row[0] += 1
                            row[1] += 1 if t.get("hidden") else 0
            # expected vs placed, per monster look, for this chapter
            expect = {}
            for p in presets:
                if p.get("chapter") != cid:
                    continue
                for g in p.get("groups", []):
                    lk = g.get("look")
                    if not lk:
                        continue
                    row = expect.setdefault(lk, {"count": 0, "hidden": 0, "presets": [], "monsters": set()})
                    row["count"] += int(g.get("count", 0))
                    row["hidden"] += int(g.get("count", 0)) if g.get("hidden") else 0
                    row["presets"].append(p.get("id"))
                    row["monsters"].add(g.get("monster"))
            for lk in sorted(set(expect) | set(placed)):
                e = expect.get(lk)
                pl = placed.get(lk, [0, 0])
                rec = {"look": lk, "expected": e["count"] if e else 0, "placed": pl[0], "expected_hidden": e["hidden"] if e else 0, "placed_hidden": pl[1],
                       "presets": e["presets"] if e else [], "monsters": sorted(e["monsters"]) if e else []}
                centry["enemies"].append(rec)
                if e is None:
                    fl.add("ENC-UNPLANNED", "%s:%s" % (cid, lk), "P2", "story", dn, cid, cid, "%d enemy token(s) with model %s are placed but the story data has no encounter for them" % (pl[0], lk),
                           "confirm the story wants them (then accept the flag) or remove them")
                    continue
                if pl[0] == 0:
                    fl.add("ENC-NOT-PLACED", "%s:%s" % (cid, lk), sev, "interiors", dn, cid, cid, "encounter %s (%d x %s) is not placed on any map of this chapter" % (",".join(e["presets"]), e["count"], lk),
                           "place the encounter's tokens in the chapter's maps")
                elif pl[0] < e["count"]:
                    fl.add("ENC-FEWER", "%s:%s" % (cid, lk), sev, "interiors", dn, cid, cid, "story/preset says %d x %s, the maps have %d" % (e["count"], lk, pl[0]), "add the missing tokens")
                elif pl[0] > e["count"]:
                    fl.add("ENC-MORE", "%s:%s" % (cid, lk), "P2", "interiors", dn, cid, cid, "preset says %d x %s, the maps have %d (waves/options?): a person must confirm it is on purpose" % (e["count"], lk, pl[0]),
                           "accept in story_reviews.json with a note if intended")
                if pl[0] and pl[1] < e["hidden"]:
                    fl.add("ENC-HIDDEN", "%s:%s" % (cid, lk), sev, "interiors", dn, cid, cid, "preset says %d of the %s are hidden ambushers, only %d of the placed tokens are hidden" % (e["hidden"], lk, pl[1]), "set hidden on the ambushers")
            # hit points of placed enemies against the SRD stat blocks
            for i in its:
                for m in i["maps"]:
                    for t in (m["scene"] or {}).get("tokens", []):
                        lk = look_of(t.get("model"))
                        if not lk or token_role(t) == "npc":
                            continue
                        cands = set()
                        for sid, path in tmodels.items():
                            if look_of(path.get("glb") if isinstance(path, dict) else path) == lk and sid in srd:
                                cands.add(int(srd[sid]["hp"]["average"]))
                        mx = int((t.get("hp") or {}).get("max", 0))
                        if cands and mx not in cands:
                            fl.add("ENC-STATS", "%s/%s:%s" % (i["entry"]["id"], m["floor"], t.get("name")), "P1", "interiors", dn, cid, "%s/%s" % (i["entry"]["id"], m["floor"]),
                                   "token '%s' has %d max HP, the SRD stat blocks for this model say %s" % (t.get("name"), mx, sorted(cands)), "use the SRD average HP")
            dentry["chapters"].append(centry)
        detail["days"].append(dentry)

    # ---- map-level checks, once per map (an interior shared by two chapters is not counted twice)
    for iid, i in interiors.items():
        cids = [c for c in (i["entry"].get("chapter_ids") or []) if re.match(r"d[123]c", c)]
        if not cids:
            continue
        dn = min(int(c[1]) for c in cids)
        cid0 = [c for c in cids if int(c[1]) == dn][0]
        sev = severity_for(dn)
        for m in i["maps"]:
            where = "%s/%s" % (iid, m["floor"])
            sc = m["scene"]
            if sc is None:
                fl.add("MAP-FILE", where, sev, "interiors", dn, cid0, where, "map file %s is missing or unreadable" % m["file"], "re-run campaign/interiors/_tools/build_interiors.py")
                continue
            if not m.get("ambience"):
                fl.add("MAP-ENV", where, "P2", "interiors", dn, cid0, where, "no ambience set for the map", "set ambience in interiors/index.json")
            if not (sc.get("map") or {}).get("environment"):
                fl.add("MAP-ENV", where + "#env", "P2", "interiors", dn, cid0, where, "no environment (sky/lighting preset) in the scene", "set map.environment")
            pose_missing = 0
            placeholder = 0
            unclear = 0
            for t in sc.get("tokens", []):
                lk = look_of(t.get("model"))
                role = token_role(t)
                if role == "unclear":
                    unclear += 1
                elif role == "npc":
                    npc_on_model_total += 1
                if lk:
                    if not os.path.exists(res_path(t.get("model"))):
                        fl.add("ENC-MODEL", "%s:%s" % (where, t.get("name")), sev, "interiors", dn, cid0, where, "token '%s' points at a model file that is not there" % t.get("name"), "fix the token's model path")
                    if ACTIVITY.search(str(t.get("name", ""))) and not t.get("pose"):
                        pose_missing += 1
                elif not t.get("color"):
                    placeholder += 1
            if unclear:
                fl.add("TOKEN-ROLE", where, "P1", "interiors", dn, cid0, where,
                       "%d token(s) cannot be told apart as enemy or townsfolk (a monster model without the enemy ring colour and without a townsfolk variant, or the ring colour without a monster model); they count as enemies until fixed" % unclear,
                       "give foes the enemy ring colour; give townsfolk on a library model a variant from game/table/data/token_variants.json")
            if pose_missing:
                fl.add("TOKEN-POSE", where, sev, "table", dn, cid0, where,
                       "%d enemy token(s) are named for what they are doing (asleep, feeding, on watch...) but the token has no pose, so they stand in combat idle" % pose_missing,
                       "table stream: token 'pose' field + token view plays the clip; interiors: set pose on these tokens")
                activity_missing_total += pose_missing
            if placeholder:
                npc_placeholder_total += placeholder
                fl.add("NPC-PLACEHOLDER", where, "P2", "monsters", dn, cid0, where, "%d NPC token(s) still use the plain placeholder mini" % placeholder,
                       "NPC models per campaign/interiors/MODELS_TODO.md section 2")

    # ---- area briefs (areas_todo.json): size, lights, ambience against the built map
    for a in areas:
        dn = int(re.sub(r"\D", "", str(a.get("chapter_id", "d2"))[:2]) or 2)
        sev = severity_for(dn)
        cands = [i for i in interiors.values() if set(i["entry"].get("scene_ids") or []) & set(a.get("scene_ids") or [])]
        if not cands:
            fl.add("AREA-MISSING", a["id"], sev, "interiors", dn, a.get("chapter_id"), a["id"], "no interior covers the scenes of this area brief", "build it")
            continue
        want = squares((a.get("size_estimate") or {}).get("squares"))
        maps = [m for i in cands for m in i["maps"] if m["scene"] is not None]
        best = None
        for m in maps:
            if want and (m["cols"], m["rows"]) == want:
                best = m
                break
        closest = None
        if want and best is None and maps:
            # No exact size: judge the map whose size is closest to the brief's, not simply the first of the candidates (interiors chat, 05:11).
            closest_gap = None
            for m in maps:
                gap = abs(m["cols"] - want[0]) + abs(m["rows"] - want[1])
                if closest_gap is None or gap < closest_gap:
                    closest_gap, closest = gap, m
        if want and best is None and maps and not any(abs(m["cols"] - want[0]) <= 0.25 * want[0] and abs(m["rows"] - want[1]) <= 0.25 * want[1] for m in maps):
            have = ", ".join("%sx%s" % (m["cols"], m["rows"]) for m in maps)
            fl.add("MAP-SIZE", a["id"], "P2", "interiors", dn, a.get("chapter_id"), a["id"], "brief says %dx%d squares, built maps are %s" % (want[0], want[1], have), "resize, or accept if the brief was only an estimate")
        pick = best or closest or (maps[0] if maps else None)
        if pick is None:
            continue
        sc = pick["scene"]
        light_txt = json.dumps(a.get("lighting", {})).lower()
        ambient = str((sc.get("map") or {}).get("ambient", ""))
        if ("dim" in light_txt or "night" in light_txt or "dark" in light_txt) and ambient == "bright":
            fl.add("MAP-LIGHT", a["id"], "P1", "interiors", dn, a.get("chapter_id"), a["id"], "the brief is dim/night/dark but the map's ambient light is 'bright'", "set ambient to dim or dark")
        srcs = (a.get("lighting") or {}).get("sources") or []
        n_lit = lit_sources(sc)
        if srcs and n_lit == 0:
            fl.add("MAP-LIGHT", a["id"] + "#sources", "P1", "interiors", dn, a.get("chapter_id"), a["id"], "the brief names %d light source(s) but the map has no lights, no props that give light and no fires" % len(srcs), "place the lights")
        if (a.get("props") or []) and not sc.get("props"):
            fl.add("MAP-PROPS", a["id"], "P1", "interiors", dn, a.get("chapter_id"), a["id"], "the brief lists props but the map has none", "place the props")

    # ---- later days are outlines only
    outline_days = [d.get("day") for d in story.get("days", []) if d.get("day") not in (1, 2, 3)]
    for dn in outline_days:
        fl.add("DAY-OUTLINE", "d%s" % dn, "P2", "story", dn, "", "day %s" % dn, "day %s has a story outline only: no area briefs, encounters or models yet" % dn, "plan areas_todo / encounters for this day after days 1-3 are signed off")

    # ---- results
    open_flags = [f for f in fl.items if not f["signed_off"]]
    by_code, by_stream, by_sev = {}, {}, {}
    for f in open_flags:
        by_code[f["code"]] = by_code.get(f["code"], 0) + 1
        by_stream[f["stream"]] = by_stream.get(f["stream"], 0) + 1
        by_sev[f["severity"]] = by_sev.get(f["severity"], 0) + 1
    built_chapters = [c for d in detail["days"] if d["built"] for c in d["chapters"]]
    counts = {
        "generated": detail["generated"],
        "days_built": 3, "days_outline_only": len(outline_days),
        "chapters_checked": len(built_chapters),
        "chapters_with_an_interior": sum(1 for c in built_chapters if c["interiors"]),
        "interiors": len(interiors), "maps": sum(len(i["maps"]) for i in interiors.values()),
        "monster_models_checked": len(detail["monsters"]),
        "monster_models_complete": sum(1 for k, v in detail["monsters"].items() if v.get("glb") and v.get("import") and v.get("meta") and (str(v.get("grounding")) == "pass" or str(v.get("grounding")).startswith("floats (declared)"))),
        "enemy_groups_checked": sum(len(c["enemies"]) for c in built_chapters),
        "enemy_groups_exact": sum(1 for c in built_chapters for e in c["enemies"] if e["expected"] == e["placed"] and e["expected"] > 0),
        "enemy_tokens_without_pose": activity_missing_total,
        "npc_tokens_still_placeholder": npc_placeholder_total,
        "npc_tokens_on_library_model": npc_on_model_total,
        "flags_total": len(fl.items), "flags_signed_off": len(fl.items) - len(open_flags), "flags_open": len(open_flags),
        "open_by_severity": by_sev, "open_by_stream": by_stream, "open_by_code": by_code,
    }
    # A sign-off whose flag no longer exists is an orphan: delete it, because a later real defect with the same key would be pre-approved by it.
    live_keys = {f["key"] for f in fl.items}
    orphans = [r.get("key") for r in reviews if isinstance(r, dict) and r.get("kind") != "visual" and r.get("key") not in live_keys]
    counts["reviews_orphaned"] = len(orphans)
    detail["orphaned_reviews"] = orphans
    # ---- orders: which open flags belong to which order (docs/qa/orders.json), written to the private detail file
    orders = (jload(os.path.join(ROOT, "docs", "qa", "orders.json"), {}) or {}).get("orders", [])
    order_rows = {}
    open_by_order = {}
    for o in orders:
        mine = [f for f in open_flags if f["code"] in (o.get("codes") or [])]
        mine.sort(key=lambda f: (f["severity"], f["day"] if isinstance(f["day"], int) else 9, f["where"]))
        open_by_order[o["id"]] = len(mine)
        order_rows[o["id"]] = {"to": o.get("to"), "priority": o.get("priority"), "title": o.get("title"), "status": o.get("status"), "open_flags": len(mine),
                               "flags": [{"key": f["key"], "severity": f["severity"], "day": f["day"], "chapter": f["chapter"], "where": f["where"], "text": f["text"], "fix": f["fix"]} for f in mine]}
    counts["open_by_order"] = open_by_order
    detail["counts"] = counts
    detail["flags"] = fl.items
    os.makedirs(PRIV, exist_ok=True)
    if not counts_only:
        write_atomic(FULL, json.dumps(detail, indent=1, ensure_ascii=False))
        write_atomic(os.path.join(PRIV, "orders_detail.json"), json.dumps({"generated": detail["generated"], "about": "Open flags per order (docs/qa/orders.json), with story specifics. Private: never commit.", "orders": order_rows}, indent=1, ensure_ascii=False))
        write_atomic(COUNTS, json.dumps(counts, indent=1) + "\n")
    print(json.dumps(counts, indent=1))
    return 1 if (by_sev.get("P0", 0) or by_sev.get("P1", 0)) else 0


def write_atomic(path, text):
    """Project rule 13: write shared files atomically. The text goes to a file in the system temp folder (outside the tree, so a
    half-written file never shows up for a reader or for `git add -A`), then is renamed over the target in one step. Retries a
    few times when a reader holds the target open (Windows)."""
    fd, tmp = tempfile.mkstemp(prefix="lantern_qa_", suffix=".part", dir=tempfile.gettempdir())
    try:
        with os.fdopen(fd, "w", encoding="utf-8", newline="\n") as f:
            f.write(text)
        for attempt in range(8):
            try:
                os.replace(tmp, path)
                tmp = ""
                return
            except PermissionError:
                time.sleep(0.25 * (attempt + 1))
            except OSError:   # another drive: copy next to the target under a temporary name, then rename (rare)
                side = path + ".part"
                shutil.copyfile(tmp, side)
                os.replace(side, path)
                return
        raise PermissionError("could not replace " + path)
    finally:
        if tmp and os.path.exists(tmp):
            os.remove(tmp)


if __name__ == "__main__":
    sys.exit(main())
