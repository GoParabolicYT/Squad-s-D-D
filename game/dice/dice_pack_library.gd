class_name DicePackLibrary
extends RefCounted
## The dice model packs: one JSON per pack in game/dice/data/packs/, each naming a GLB in assets/dice/ and
## the face table of every die in it. Credits for the models: assets/dice/CREDITS.md.
##
## Ids: a pack id ("dd_dice") and a full set id "<pack_id>/<set_id>"
## ("dungeons_and_dragons_dice_set/emberfire"). Kinds: d4 d6 d8 d10 d12 d20, plus d100 for a percentile
## tens die (printed 00-90; its value is the tens amount, so "00" is 0).
##
## Meshes are in millimetres, centred on the die's centre, with no node transform. A face table entry
## {"dir": Vector3, "label": String, "value": int} says which result shows when `dir` (in mesh space)
## points up. "read" in the set data says how a player reads it: "face" (the top face), "vertex" (the
## d4's top point) or "bottom" (the d4's resting face); `dir` points up in every case. A d10 printed "0"
## counts as 10.
##
## The JSON is cached as plain data. Meshes are cached too, and dropped again when the scene tree
## closes (a Resource still held in a static variable at exit counts as a leak, ADR 0006).

const PACK_DIR := "res://game/dice/data/packs"
const FORMAT := "lantern.dice_pack"
const KINDS: Array[String] = ["d4", "d6", "d8", "d10", "d100", "d12", "d20"]
## The DM's dice by default: dark smoky dice with glowing orange flame numbers.
const DM_DEFAULT_SET := "dungeons_and_dragons_dice_set/emberfire"
## A low-poly alternative with the same look (black with glowing orange numbers).
const DM_ALTERNATIVE_SET := "rpg_dice_set/ember_black"

static var _packs: Dictionary = {}  # pack id -> parsed pack Dictionary ({} if it failed to load)
static var _ids: PackedStringArray = []
static var _scanned := false
static var _meshes: Dictionary = {}  # "<pack_id>/<node>" -> Mesh
static var _loaded_files: Dictionary = {}  # pack id -> true once its GLB was opened
static var _exit_hooked := false


## Every pack with a JSON file, sorted.
static func pack_ids() -> PackedStringArray:
	if not _scanned:
		_scanned = true
		_ids = PackedStringArray()
		if DirAccess.dir_exists_absolute(PACK_DIR):
			for f: String in DirAccess.get_files_at(PACK_DIR):
				if f.get_extension() == "json":
					_ids.append(f.get_basename())
		_ids.sort()
	return _ids


## The pack's JSON as a Dictionary, or {} if there is no such pack or its file isn't a dice pack.
static func pack(pack_id: String) -> Dictionary:
	if not _packs.has(pack_id):
		var data := {}
		if pack_id.is_valid_filename() and not pack_id.is_empty():
			var r := JsonUtil.read_file(PACK_DIR.path_join(pack_id + ".json"))
			if r.ok and r.value is Dictionary:
				var d: Dictionary = r.value
				if String(d.get("format", "")) == FORMAT and d.get("sets") is Array:
					data = d
				else:
					push_warning("Dice pack %s isn't a %s file; skipped." % [pack_id, FORMAT])
		_packs[pack_id] = data
	return _packs[pack_id]


## Every set as "<pack_id>/<set_id>", in pack order then file order.
static func set_ids() -> PackedStringArray:
	var out := PackedStringArray()
	for pid: String in pack_ids():
		for s: Variant in pack(pid).get("sets", []):
			if s is Dictionary:
				out.append("%s/%s" % [pid, String((s as Dictionary).get("id", ""))])
	return out


## The set's entry from the pack (id, name, emissive, fallback_style, dice, surfaces, notes) plus
## pack_id, title, author, source, license, license_url and kinds (PackedStringArray, in KINDS order).
## {} if there is no such set.
static func set_info(full_id: String) -> Dictionary:
	var s := _find_set(full_id)
	if s.is_empty():
		return {}
	var pid := full_id.get_slice("/", 0)
	var p := pack(pid)
	var info := s.duplicate(true)
	info["pack_id"] = pid
	for key: String in ["title", "author", "source", "license", "license_url"]:
		info[key] = String(p.get(key, ""))
	var dice: Dictionary = s.get("dice", {})
	var kinds := PackedStringArray()
	for kind: String in KINDS:
		if dice.has(kind):
			kinds.append(kind)
	info["kinds"] = kinds
	return info


static func has_die(full_id: String, kind: String) -> bool:
	return not _find_die(full_id, kind).is_empty()


## The die's mesh, or null if the set has no such die or its model file isn't there (e.g. a build without
## assets). Logs nothing in that case, so callers can fall back to procedural dice quietly.
static func die_mesh(full_id: String, kind: String) -> Mesh:
	var die := _find_die(full_id, kind)
	if die.is_empty():
		return null
	var pid := full_id.get_slice("/", 0)
	var key := "%s/%s" % [pid, String(die.get("node", ""))]
	if not _meshes.has(key) and not _loaded_files.has(pid):
		_load_meshes(pid)
	return _meshes.get(key) as Mesh


## The face table: [{"dir": Vector3 (unit, mesh space), "label": String, "value": int}], sorted by value.
## [] if there is no such die.
static func up_table(full_id: String, kind: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e: Variant in _find_die(full_id, kind).get("up_table", []):
		var entry: Dictionary = e
		var d: Array = entry.get("dir", [0, 1, 0])
		out.append({
			"dir": Vector3(float(d[0]), float(d[1]), float(d[2])).normalized(),
			"label": String(entry.get("label", "")),
			"value": int(entry.get("value", 0)),
		})
	return out


## The face table entry that shows when `up` (a direction in the die's mesh space) points up: the entry
## whose dir is closest to it. {} if there is no such die. For a die body with basis B in the world,
## pass B.inverse() * Vector3.UP.
static func read_up(full_id: String, kind: String, up: Vector3) -> Dictionary:
	var best := {}
	var best_dot := -INF
	var u := up.normalized()
	for e: Dictionary in up_table(full_id, kind):
		var dot := u.dot(e["dir"] as Vector3)
		if dot > best_dot:
			best_dot = dot
			best = e
	return best


## The mesh-space direction that points up when `value` shows, or Vector3.ZERO if the die can't show it.
## Rotating the mesh by Quaternion(dir, physics_up_dir) makes a baked-number model show a chosen result.
static func dir_for_value(full_id: String, kind: String, value: int) -> Vector3:
	for e: Dictionary in up_table(full_id, kind):
		if int(e["value"]) == value:
			return e["dir"]
	return Vector3.ZERO


## One entry per pack, for the credits screen: {title, author, source, license, license_url, pack_id}.
static func credits() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for pid: String in pack_ids():
		var p := pack(pid)
		if p.is_empty():
			continue
		out.append({
			"title": String(p.get("title", "")),
			"author": String(p.get("author", "")),
			"source": String(p.get("source", "")),
			"license": String(p.get("license", "")),
			"license_url": String(p.get("license_url", "")),
			"pack_id": pid,
		})
	return out


## Forgets every cached pack and mesh (after the files change, and in tests).
static func clear_cache() -> void:
	_packs.clear()
	_ids = PackedStringArray()
	_scanned = false
	_meshes.clear()
	_loaded_files.clear()


static func _find_set(full_id: String) -> Dictionary:
	if full_id.get_slice_count("/") != 2:
		return {}
	var p := pack(full_id.get_slice("/", 0))
	var sid := full_id.get_slice("/", 1)
	for s: Variant in p.get("sets", []):
		if s is Dictionary and String((s as Dictionary).get("id", "")) == sid:
			return s
	return {}


static func _find_die(full_id: String, kind: String) -> Dictionary:
	var dice: Dictionary = _find_set(full_id).get("dice", {})
	var die: Variant = dice.get(kind, {})
	return die if die is Dictionary else {}


## Opens the pack's GLB once and keeps the mesh of every node in it.
static func _load_meshes(pack_id: String) -> void:
	_loaded_files[pack_id] = true
	var path := String(pack(pack_id).get("file", ""))
	if path.is_empty() or not ResourceLoader.exists(path):
		return
	var scene := load(path) as PackedScene
	if scene == null:
		return
	var root_node := scene.instantiate()
	for n: Node in root_node.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh != null:
			_meshes["%s/%s" % [pack_id, String(mi.name)]] = mi.mesh
	root_node.free()
	_hook_exit()


static func _hook_exit() -> void:
	if _exit_hooked:
		return
	_exit_hooked = true
	# A worker thread (warming dice up off the main thread) may not touch the scene tree: hook up later.
	if OS.get_thread_caller_id() != OS.get_main_thread_id():
		_connect_exit.call_deferred()
		return
	_connect_exit()


static func _connect_exit() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		_exit_hooked = false
		return
	if not tree.root.tree_exiting.is_connected(_release_caches):
		tree.root.tree_exiting.connect(_release_caches)


static func _release_caches() -> void:
	_meshes.clear()
	_loaded_files.clear()
	_exit_hooked = false
