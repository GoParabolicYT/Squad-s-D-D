class_name ReleaseCheck
extends RefCounted
## What a player's build may never contain, checked path by path on the exported pack (PckIndex). The
## installer everyone gets must hold none of the DM's private data (campaign/, world/reference/), none of
## the development folders (tests/, tools/, docs/), and no raw source art (.fbx, .blend): Mixamo clips ship
## only as Godot's imported animations, never as the files themselves.
##
## The private rules report counts only: a path under campaign/ is itself a spoiler, and so is the name of
## an imported file (Godot names it after its source), so neither is ever printed.

## Top-level folders, by rule id. "private" rules never show a path.
const FOLDERS := {
	"campaign": "campaign/",
	"world_reference": "world/reference/",
	"tests": "tests/",
	"tools": "tools/",
	"docs": "docs/",
	"github": ".github/",
	"git": ".git/",
}
const PRIVATE := ["campaign", "world_reference", "orphan_import"]
const SOURCE_ART := ["fbx", "blend", "blend1"]
const DEV_FILES := ["md", "py"]
const CLIP_DIR := "showcase/mixamo_local/"
const IMPORTED_DIR := ".godot/imported/"
const LABELS := {
	"campaign": "files from the DM's private campaign folder (campaign/)",
	"world_reference": "files from the DM's original map art (world/reference/)",
	"tests": "test files (tests/)",
	"tools": "developer tools (tools/)",
	"docs": "documentation (docs/)",
	"github": "GitHub settings (.github/)",
	"git": "git history (.git/)",
	"source_art": "raw source art (.fbx or .blend; only Godot's imported versions may ship)",
	"dev_file": "developer notes or scripts (.md or .py)",
	"orphan_import": "imported files whose source isn't in the build (they would come from an excluded folder)",
}


## The rule a path breaks, or "" when it may ship. `path` is as the pack stores it (with or without res://).
static func rule_for(path: String) -> String:
	var p := normalize(path)
	for id: String in FOLDERS:
		if p.begins_with(String(FOLDERS[id])):
			return id
	if p.contains("/" + String(FOLDERS["world_reference"])):
		return "world_reference"
	var ext := p.get_extension()
	if SOURCE_ART.has(ext):
		return "source_art"
	if p.begins_with(CLIP_DIR) and not (ext == "import" or ext == "remap"):
		return "source_art"
	if DEV_FILES.has(ext):
		return "dev_file"
	return ""


## Lower case, forward slashes, no "res://" and no leading slash.
static func normalize(path: String) -> String:
	var p := path.strip_edges().replace("\\", "/").to_lower().trim_prefix("res://")
	while p.begins_with("/"):
		p = p.substr(1)
	return p


## The whole verdict for a pack's paths: {"ok", "files", "counts": {rule: n}, "examples": {rule: [paths]}}.
## Examples are kept only for rules that aren't private (at most 3 each).
static func check(paths: PackedStringArray) -> Dictionary:
	var counts := {}
	var examples := {}
	for path in paths:
		var rule := rule_for(path)
		if rule.is_empty():
			continue
		_count(counts, examples, rule, path)
	for path in orphan_imports(paths):
		_count(counts, examples, "orphan_import", path)
	return {"ok": counts.is_empty(), "files": paths.size(), "counts": counts, "examples": examples}


## The whole check of an exported pack: check() on its paths; every .import and .remap in it must point at a
## file that is also in it; and each of `required` (source paths such as "showcase/mixamo_local/x.fbx" or
## "assets/hq/manifest.json") must ship: an imported resource as its .import plus the imported file, plain
## data as itself (never a raw .fbx/.blend, which check() fails anyway). Value: check()'s verdict plus
## {"engine", "format", "broken_remaps": [paths], "missing_required": [paths]}; "ok" covers all of it.
static func check_pack(pck_path: String, required: PackedStringArray = PackedStringArray()) -> Result:
	var read := PckIndex.read(pck_path)
	if not read.ok:
		return read
	var index: Dictionary = read.value
	var paths := PckIndex.paths(index)
	var verdict := check(paths)
	var present := {}
	for p in paths:
		present[p] = true
	var targets_of := {}
	var broken: Array = []
	for e: Dictionary in index["files"] as Array:
		var p := String(e["path"]).trim_prefix("res://")
		if not (p.ends_with(".import") or p.ends_with(".remap")):
			continue
		var targets := remap_targets(PckIndex.read_bytes(pck_path, index, e).get_string_from_utf8())
		targets_of[p] = targets
		if targets.is_empty():
			continue
		var found := false
		for t in targets:
			found = found or present.has(t)
		if not found and rule_for(p).is_empty():
			broken.append(p)
	var missing: Array = []
	for req in required:
		var src := req.trim_prefix("res://")
		var targets: PackedStringArray = targets_of.get(src + ".import", targets_of.get(src + ".remap", PackedStringArray()))
		var shipped := present.has(src) and rule_for(src).is_empty()  # plain data (JSON) ships as itself
		for t in targets:
			shipped = shipped or present.has(t)
		if not shipped:
			missing.append(src)
	verdict["engine"] = index["engine"]
	verdict["format"] = index["format"]
	verdict["broken_remaps"] = broken
	verdict["missing_required"] = missing
	verdict["ok"] = bool(verdict["ok"]) and broken.is_empty() and missing.is_empty()
	return Result.success(verdict)


## Plain lines for the build log: one per broken rule, with a count (and a few paths when that's safe).
static func report(verdict: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var counts: Dictionary = verdict.get("counts", {})
	for rule: String in counts:
		var line := "  %d %s" % [int(counts[rule]), String(LABELS.get(rule, rule))]
		var ex: Array = (verdict.get("examples", {}) as Dictionary).get(rule, [])
		if not ex.is_empty():
			line += ", e.g. " + ", ".join(PackedStringArray(ex))
		out.append(line)
	var broken: Array = verdict.get("broken_remaps", [])
	if not broken.is_empty():
		out.append("  %d imported resources whose imported file is missing, e.g. %s" % [broken.size(), ", ".join(PackedStringArray(broken.slice(0, 3)))])
	var missing: Array = verdict.get("missing_required", [])
	if not missing.is_empty():
		out.append("  %d required resources not shipped as imported files: %s" % [missing.size(), ", ".join(PackedStringArray(missing))])
	return out


## Imported files (.godot/imported/<file>-<md5 of its res:// path>.<ext>) whose source has no .import entry
## in the same pack: something pulled in from a folder the export left out.
static func orphan_imports(paths: PackedStringArray) -> PackedStringArray:
	var sources := {}
	for path in paths:
		var p := path.trim_prefix("res://")
		if p.ends_with(".import") or p.ends_with(".remap"):
			sources[("res://" + p.get_basename()).md5_text()] = true
	var out := PackedStringArray()
	var hash_re := RegEx.create_from_string("-([0-9a-f]{32})\\.")
	for path in paths:
		var p := path.trim_prefix("res://")
		if not p.begins_with(IMPORTED_DIR):
			continue
		var m := hash_re.search(p.get_file())
		if m == null or not sources.has(m.get_string(1)):
			out.append(p)
	return out


## The files a .import or .remap file points at (its path="res://..." lines), without "res://".
static func remap_targets(text: String) -> PackedStringArray:
	var out := PackedStringArray()
	var re := RegEx.create_from_string("(?m)^path(\\.[A-Za-z0-9_]+)?\\s*=\\s*\"([^\"]+)\"")
	for m in re.search_all(text):
		out.append(m.get_string(2).trim_prefix("res://"))
	return out


static func _count(counts: Dictionary, examples: Dictionary, rule: String, path: String) -> void:
	counts[rule] = int(counts.get(rule, 0)) + 1
	if PRIVATE.has(rule):
		return
	var ex: Array = examples.get_or_add(rule, [])
	if ex.size() < 3:
		ex.append(path.trim_prefix("res://"))
