class_name TableSurfaces
extends RefCounted
## The 4K PBR floor and wall sets for interiors (D: interior_surfaces.json via InteriorSurfaces) as Godot
## textures and materials for the board and the walls. Loaded once and shared; a set whose files aren't on
## this PC gives nothing, and the views keep their procedural shaders.

static var _tex: Dictionary = {}    # path -> Texture2D (or null when it can't load)
static var _mats: Dictionary = {}   # set id -> ORMMaterial3D


## {"albedo", "normal", "arm"} textures for a set (InteriorSurfaces.set_info), or {} when it isn't usable.
static func textures(set_info: Dictionary) -> Dictionary:
	if set_info.is_empty() or not bool(set_info.get("available", false)):
		return {}
	var files: Dictionary = set_info.get("files", {})
	var out: Dictionary = {}
	for role: String in ["albedo", "normal", "arm"]:
		var t := _load(String(files.get(role, "")))
		if t == null:
			return {}
		out[role] = t
	return out


## A wall material for a set: triplanar in world space, so long and short walls tile alike; null when the set
## isn't usable.
static func material(set_info: Dictionary) -> BaseMaterial3D:
	var id := String(set_info.get("id", ""))
	if id.is_empty():
		return null
	if _mats.has(id):
		return _mats[id]
	var maps := textures(set_info)
	if maps.is_empty():
		return null
	var m := ORMMaterial3D.new()
	m.albedo_texture = maps["albedo"]
	m.normal_enabled = true
	m.normal_texture = maps["normal"]
	m.orm_texture = maps["arm"]
	m.uv1_triplanar = true
	m.uv1_world_triplanar = true
	var k := 1.0 / maxf(float(set_info.get("tile_m", 2.0)), 0.05)
	m.uv1_scale = Vector3(k, k, k)
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	_mats[id] = m
	return m


## Whether an imported file can load: it exists, and its .import file says where the imported copy is (a
## .import written by hand, without the [remap] path, can't load and would only log an error).
static func loadable(path: String) -> bool:
	if path.is_empty() or not ResourceLoader.exists(path):
		return false
	var imp := path + ".import"
	if not FileAccess.file_exists(imp):
		return true
	for line: String in FileAccess.get_file_as_string(imp).split("\n"):
		if line.begins_with("path=") or line.begins_with("path."):
			return true
	return false


static func _load(path: String) -> Texture2D:
	if path.is_empty():
		return null
	if _tex.has(path):
		return _tex[path]
	var t: Texture2D = null
	if loadable(path):
		t = load(path) as Texture2D
	_tex[path] = t
	return t
