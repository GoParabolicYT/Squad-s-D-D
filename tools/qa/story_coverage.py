#!/usr/bin/env python3
"""Counts-only check that the world, the prepared areas and the monster models cover the DM's story.

The QA session runs this without ever seeing the story. It reads the DM's private data in campaign/ (git-ignored)
and the public world/iknoxia.json, and writes docs/qa/private/story_coverage.md (git-ignored) with COUNTS AND
PERCENTAGES ONLY: no names, ids, titles, descriptions or place types. Before writing, it checks its own report
against every name/id/title/kind string in campaign/ and refuses to write if any of them would leak.

Reads only:
  campaign/story_outline.json, campaign/areas_todo.json, campaign/iknoxia_secrets.json,
  campaign/bestiary.json, campaign/monsters/** (optional), campaign/areas/** (optional), world/iknoxia.json
Prints one line: "story coverage: N rows, M not met".
Usage: python -I tools/qa/story_coverage.py [repo root]      (standard library only)
"""
import datetime
import json
import os
import re
import sys

ROOT = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
CAMPAIGN = os.path.join(ROOT, "campaign")
MONSTERS = os.path.join(CAMPAIGN, "monsters")
AREAS = os.path.join(CAMPAIGN, "areas")
OUT_DIR = os.path.join(ROOT, "docs", "qa", "private")
OUT = os.path.join(OUT_DIR, "story_coverage.md")

BUILT_STATUSES = {"done", "built", "ready", "pass", "passed", "complete", "completed", "ok"}
SCENE_EXTS = {".json", ".tscn", ".scn", ".tres", ".res", ".glb", ".gltf"}


def load(path):
    """Parsed JSON, or None when the file is missing or unreadable (the report says so)."""
    try:
        with open(path, encoding="utf-8-sig") as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


def as_list(v):
    return v if isinstance(v, list) else []


def as_dict(v):
    return v if isinstance(v, dict) else {}


def pct(n, d):
    return "n/a" if d == 0 else "%.0f %%" % (100.0 * n / d)


# ---------------------------------------------------------------- inputs
outline = load(os.path.join(CAMPAIGN, "story_outline.json"))
areas_todo = load(os.path.join(CAMPAIGN, "areas_todo.json"))
secrets = load(os.path.join(CAMPAIGN, "iknoxia_secrets.json"))
bestiary = load(os.path.join(CAMPAIGN, "bestiary.json"))
world = load(os.path.join(ROOT, "world", "iknoxia.json"))
monster_index = load(os.path.join(MONSTERS, "index.json")) if os.path.isdir(MONSTERS) else None
inputs = [
    ("campaign/story_outline.json", outline is not None),
    ("campaign/areas_todo.json", areas_todo is not None),
    ("campaign/iknoxia_secrets.json", secrets is not None),
    ("campaign/bestiary.json", bestiary is not None),
    ("campaign/monsters/", os.path.isdir(MONSTERS)),
    ("campaign/areas/", os.path.isdir(AREAS)),
    ("world/iknoxia.json", world is not None),
]
outline, areas_todo, secrets, bestiary, world = (as_dict(x) for x in (outline, areas_todo, secrets, bestiary, world))

secret_places = {p.get("id"): p for p in as_list(secrets.get("places")) if isinstance(p, dict) and p.get("id")}
secret_routes = {r.get("id"): r for r in as_list(secrets.get("routes")) if isinstance(r, dict) and r.get("id")}
world_place_ids = {p.get("id") for p in as_list(world.get("places")) if isinstance(p, dict)}
world_route_ids = set()
for key in ("routes", "roads", "paths"):
    for r in as_list(world.get(key)):
        if isinstance(r, dict) and r.get("id"):
            world_route_ids.add(r["id"])
size = as_list(world.get("size"))
world_w, world_h = (size[0], size[1]) if len(size) == 2 else (None, None)
bestiary_ids = [m.get("id") for m in as_list(bestiary.get("monsters")) if isinstance(m, dict) and m.get("id")]
bestiary_set = set(bestiary_ids)

# ---------------------------------------------------------------- story outline walk
story_place_refs, story_route_refs = set(), set()
full_chapters = []  # (chapter dict, [scene ids])
scene_ids = set()
encounters_total = encounters_with_ref = 0
bestiary_refs = []  # every bestiary id referenced by the outline
story_monsters = set()  # bestiary ids the prepared (full) chapters use
for day in as_list(outline.get("days")):
    for ch in as_list(as_dict(day).get("chapters")):
        ch = as_dict(ch)
        story_place_refs.update(x for x in as_list(ch.get("place_ids")) if x)
        story_route_refs.update(x for x in as_list(ch.get("route_ids")) if x)
        bestiary_refs.extend(as_list(ch.get("bestiary_ids")))
        is_full = ch.get("prepared") == "full"
        ids = []
        for s in as_list(ch.get("scenes")):
            s = as_dict(s)
            if s.get("id"):
                ids.append(s["id"])
                scene_ids.add(s["id"])
            if s.get("place_id"):
                story_place_refs.add(s["place_id"])
            story_place_refs.update(x for x in as_list(s.get("sub_place_ids")) if x)
            if s.get("route_id"):
                story_route_refs.add(s["route_id"])
            for e in as_list(s.get("encounters")):
                refs = as_list(as_dict(e).get("bestiary_ids"))
                bestiary_refs.extend(refs)
                if is_full:
                    story_monsters.update(refs)
        for e in as_list(ch.get("encounters")):
            refs = as_list(as_dict(e).get("bestiary_ids"))
            bestiary_refs.extend(refs)
            if is_full:
                encounters_total += 1
                encounters_with_ref += 1 if refs else 0
                story_monsters.update(refs)
        if is_full:
            full_chapters.append((ch, ids))
for t in as_list(outline.get("threads")):
    bestiary_refs.extend(as_list(as_dict(t).get("bestiary_ids")))

areas = [as_dict(a) for a in as_list(areas_todo.get("areas"))]
for a in areas:
    if a.get("place_id"):
        story_place_refs.add(a["place_id"])
    if a.get("route_id"):
        story_route_refs.add(a["route_id"])
reuse = [as_dict(r) for r in as_list(areas_todo.get("reused_without_new_area"))]

# ---------------------------------------------------------------- built areas (campaign/areas/**)
areas_exist = os.path.isdir(AREAS)
built_area_ids, pending_area_ids = set(), set()
if areas_exist:
    for dirpath, dirnames, filenames in os.walk(AREAS):
        for d in dirnames:
            built_area_ids.add(d)
        for fn in filenames:
            stem, ext = os.path.splitext(fn)
            if ext.lower() in SCENE_EXTS:
                built_area_ids.add(stem)
            if ext.lower() == ".json":
                data = load(os.path.join(dirpath, fn))
                entries = []
                if isinstance(data, dict):
                    entries.append(data)
                    for v in data.values():
                        entries.extend(x for x in as_list(v) if isinstance(x, dict))
                elif isinstance(data, list):
                    entries.extend(x for x in data if isinstance(x, dict))
                for ent in entries:
                    aid = ent.get("area_id") or ent.get("id")
                    if not isinstance(aid, str):
                        continue
                    status = str(ent.get("status", "")).lower()
                    if status and status not in BUILT_STATUSES:
                        pending_area_ids.add(aid)
                    else:
                        built_area_ids.add(aid)
built_area_ids -= pending_area_ids


def area_built(aid):
    return areas_exist and aid in built_area_ids


# ---------------------------------------------------------------- monsters (campaign/monsters/**)
monsters_exist = os.path.isdir(MONSTERS)
index_by_id = {m.get("id"): as_dict(m) for m in as_list(as_dict(monster_index).get("monsters")) if isinstance(m, dict)}
has_status_fields = any("status" in m or "audit" in m for m in index_by_id.values())


def monster_meta(mid):
    return as_dict(load(os.path.join(MONSTERS, mid, "meta.json"))) if monsters_exist else {}


def monster_model(mid):
    if not monsters_exist:
        return False
    glb = index_by_id.get(mid, {}).get("glb")
    if isinstance(glb, str) and os.path.isfile(os.path.join(ROOT, glb)):
        return True
    folder = os.path.join(MONSTERS, mid)
    return os.path.isdir(folder) and any(fn.lower().endswith((".glb", ".gltf")) for fn in os.listdir(folder))


def monster_rigged(mid):
    ix, meta = index_by_id.get(mid, {}), monster_meta(mid)
    return bool(ix.get("rig_type") or meta.get("rig") or meta.get("rig_type"))


def monster_animated(mid):
    ix, meta = index_by_id.get(mid, {}), monster_meta(mid)
    return bool(as_list(ix.get("clips")) or as_list(meta.get("clips")))


def audit_passes(audit):
    """Every check says pass. Accepts {"check": "pass", ...} or a detailed audit with a "verdict" dict of those."""
    audit = as_dict(audit)
    if isinstance(audit.get("verdict"), dict):
        audit = audit["verdict"]
    return bool(audit) and all(isinstance(v, str) and v.strip().lower().startswith("pass") for v in audit.values())


def monster_audited(mid):
    """The index's audit when there is one (it includes the Godot check), else the model's own verdict."""
    ix_audit = index_by_id.get(mid, {}).get("audit")
    return audit_passes(ix_audit) if ix_audit else audit_passes(monster_meta(mid).get("audit"))


def monster_done(mid):
    return str(index_by_id.get(mid, {}).get("status", "")).lower() in BUILT_STATUSES


# ---------------------------------------------------------------- rows
rows = []  # (section, check, count text, percent, target, met)


def row(section, check, n, d, target_pct, detail="", missing_note=None):
    """A ratio row: met when n/d reaches target_pct (an empty denominator counts as met, nothing to cover).
    A 0 % target is a tracked-only row and is always met."""
    met = (d == 0) or (100.0 * n / d >= target_pct)
    count = "%d / %d" % (n, d)
    if missing_note:
        count += " (" + missing_note + ")"
        met = False if (d and target_pct > 0) else met
    if detail:
        count += "; " + detail
    rows.append((section, check, count, pct(n, d), "%d %%" % target_pct, met))


def in_frame(pos):
    pos = as_list(pos)
    if world_w is None or len(pos) != 2 or not all(isinstance(v, (int, float)) for v in pos):
        return False
    return 0 <= pos[0] < world_w and 0 <= pos[1] < world_h


# Inputs (without them the remaining rows would all be trivially met)
required = [ok for p, ok in inputs if not p.endswith("/")]
row("Inputs", "Required input files present and readable", sum(required), len(required), 100)

# Places
resolved =[p for p in story_place_refs if p in secret_places]
public = [p for p in resolved if p in world_place_ids]
hidden = [p for p in resolved if p not in world_place_ids]
row("Places", "Story places that exist in the secrets file", len(resolved), len(story_place_refs), 100,
    "%d on the public map, %d hidden" % (len(public), len(hidden)))
built_places = {a.get("place_id") for a in areas if a.get("place_id") and area_built(a.get("id"))}
represented = [p for p in resolved if p in world_place_ids or in_frame(secret_places[p].get("pos")) or p in built_places]
row("Places", "Story places with a world representation (public map place, streamable coordinates, or built area)",
    len(represented), len(resolved), 100, "%d with none" % (len(resolved) - len(represented)))
row("Places", "Hidden story places with coordinates inside the world map frame",
    sum(1 for p in hidden if in_frame(secret_places[p].get("pos"))), len(hidden), 100)
all_ids = list(secret_places)
row("Places", "All secrets-file places on the public map", sum(1 for p in all_ids if p in world_place_ids), len(all_ids), 0,
    "tracked only")
row("Places", "All secrets-file places with coordinates inside the world map frame",
    sum(1 for p in all_ids if in_frame(secret_places[p].get("pos"))), len(all_ids), 100)

# Areas
note = None if areas_exist else "not built yet"
for prio in ("must", "likely", "optional"):
    group = [a for a in areas if a.get("priority") == prio]
    target = 100 if prio == "must" else 0
    row("Areas", "Areas to prepare, priority '%s', built" % prio, sum(1 for a in group if area_built(a.get("id"))), len(group),
        target, "" if prio == "must" else "tracked only", note)
row("Areas", "All areas to prepare, built", sum(1 for a in areas if area_built(a.get("id"))), len(areas), 100, "", note)
row("Areas", "Area entries pointing at a place or route that exists", sum(
    1 for a in areas if (not a.get("place_id") or a["place_id"] in secret_places) and (not a.get("route_id") or a["route_id"] in secret_routes)),
    len(areas), 100)
scene_to_areas = {}
for a in areas:
    for s in as_list(a.get("scene_ids")):
        scene_to_areas.setdefault(s, set()).add(a.get("id"))
for r in reuse:
    if r.get("scene_id"):
        scene_to_areas.setdefault(r["scene_id"], set()).add(r.get("uses"))
planned = sum(1 for ch, ids in full_chapters if ids and all(s in scene_to_areas for s in ids))
row("Areas", "Prepared chapters with a planned map for every scene", planned, len(full_chapters), 100,
    "%d without" % (len(full_chapters) - planned))
built_maps = sum(1 for ch, ids in full_chapters if ids and all(any(area_built(x) for x in scene_to_areas.get(s, ())) for s in ids))
row("Areas", "Prepared chapters with a built map for every scene", built_maps, len(full_chapters), 100,
    "%d without" % (len(full_chapters) - built_maps), note)

# Monsters
mnote = None if monsters_exist else "not built yet"
snote = mnote or (None if has_status_fields else "no status data; files only")
n = len(bestiary_ids)
row("Monsters", "Bestiary monsters with a model file", sum(1 for m in bestiary_ids if monster_model(m)), n, 100, "", mnote)
row("Monsters", "Bestiary monsters rigged", sum(1 for m in bestiary_ids if monster_rigged(m)), n, 100, "", snote)
row("Monsters", "Bestiary monsters animated (clips present)", sum(1 for m in bestiary_ids if monster_animated(m)), n, 100, "", snote)
row("Monsters", "Bestiary monsters passing every audit check", sum(1 for m in bestiary_ids if monster_audited(m)), n, 100, "", snote)
row("Monsters", "Bestiary monsters marked done", sum(1 for m in bestiary_ids if monster_done(m)), n, 100, "", snote)
used = [m for m in story_monsters if m in bestiary_set]
row("Monsters", "Monsters used by prepared chapters with a model file", sum(1 for m in used if monster_model(m)), len(used), 100, "", mnote)
row("Monsters", "Monsters used by prepared chapters marked done", sum(1 for m in used if monster_done(m)), len(used), 100, "", snote)

# Routes
row("Routes", "Secrets-file routes with a path on the world map", sum(1 for r in secret_routes if r in world_route_ids),
    len(secret_routes), 100, "" if world_route_ids else "the world map has no routes yet")
row("Routes", "Secrets-file routes with every point inside the world map frame",
    sum(1 for r in secret_routes.values() if as_list(r.get("points")) and all(in_frame(p) for p in as_list(r.get("points")))),
    len(secret_routes), 100)
row("Routes", "Story route references that exist in the secrets file", sum(1 for r in story_route_refs if r in secret_routes),
    len(story_route_refs), 100)

# Encounters
refs = [b for b in bestiary_refs if isinstance(b, str) and b]
row("Encounters", "Bestiary references in the outline that resolve", sum(1 for b in refs if b in bestiary_set), len(refs), 100,
    "%d missing" % sum(1 for b in refs if b not in bestiary_set))
row("Encounters", "Prepared-chapter encounters that name at least one bestiary monster", encounters_with_ref, encounters_total, 0,
    "tracked only (social or DM-option encounters may have none)")

# ---------------------------------------------------------------- report
not_met = sum(1 for r in rows if not r[5])
now = datetime.datetime.now().strftime("%Y-%m-%d %H:%M")
lines = [
    "# Story coverage (counts only)",
    "",
    "Generated %s by `tools/qa/story_coverage.py`. Counts and percentages only; nothing from campaign/ is quoted." % now,
    "A row is *met* when its percentage reaches the target. A 0 % target means the row is tracked only.",
    "",
    "Inputs: " + ", ".join("`%s` %s" % (p, "found" if ok else "missing") for p, ok in inputs),
    "",
    "| Section | Check | Count | % | Target | Result |",
    "|---|---|---|---|---|---|",
]
for section, check, count, percent, target, met in rows:
    lines.append("| %s | %s | %s | %s | %s | %s |" % (section, check, count, percent, target, "met" if met else "**not met**"))
lines += ["", "**%d rows, %d not met.**" % (len(rows), not_met), ""]
report = "\n".join(lines)

# ---------------------------------------------------------------- leak guard
forbidden = set()


def collect(node):
    if isinstance(node, dict):
        for k, v in node.items():
            if isinstance(v, str) and (k in ("id", "name", "title", "kind", "area_id", "place_id", "route_id", "scene_id", "encounter_id", "uses", "region")
                                       or k.endswith("_id")):
                forbidden.add(v)
            elif isinstance(v, list) and (k.endswith("_ids") or k in ("npcs_present",)):
                forbidden.update(x for x in v if isinstance(x, str))
            collect(v)
    elif isinstance(node, list):
        for x in node:
            collect(x)


for src in (outline, areas_todo, secrets, bestiary, as_dict(monster_index)):
    collect(src)
low = report.lower()
leaks = 0
for s in forbidden:
    s = s.strip().lower()
    if len(s) < 3:
        continue
    if re.search(r"(?<![a-z0-9])" + re.escape(s) + r"(?![a-z0-9])", low):
        leaks += 1
if leaks:
    print("story coverage: refused to write the report, %d campaign strings would have leaked" % leaks)
    sys.exit(2)

os.makedirs(OUT_DIR, exist_ok=True)
with open(OUT, "w", encoding="utf-8", newline="\n") as f:
    f.write(report)
print("story coverage: %d rows, %d not met" % (len(rows), not_met))
