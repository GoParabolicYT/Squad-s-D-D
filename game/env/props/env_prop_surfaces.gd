class_name EnvPropSurfaces
extends RefCounted
## Poly Haven PBR surface sets (CC0, 2K) for prop parts that are still built from shapes: metal, gold, paper,
## plaster and bone (the table's prop_surfaces.json covers wood, bark, stone, rock, cloth and leaf). The sets
## live in the "surfaces" section of game/env/data/props.json. Each part keeps its own colour: the albedo is
## tinted by colour / mean (the texture's average), so the grain shows at the part's colour; an entry with
## "albedo": "" keeps the flat colour and adds only the relief and the roughness (clean gold).
## Roughness and AO come from Poly Haven's packed ARM map (G and R); metalness is a plain number, because
## rusty or painted metal sets carry no metal mask, and wrought iron or gold must still read as metal.

const CATALOG := "res://game/env/data/props.json"

static var _entries: Dictionary = {}
static var _loaded := false
static var _materials: Dictionary = {}
static var _textures: Dictionary = {}


## Every surface set, by name: {"set", "albedo", "normal", "arm", "tile_m", "mean", "roughness", "metallic"}.
static func entries() -> Dictionary:
	if not _loaded:
		_loaded = true
		var r := JsonUtil.read_file(CATALOG)
		if r.ok and r.value is Dictionary:
			var s: Variant = (r.value as Dictionary).get("surfaces", {})
			if s is Dictionary:
				_entries = s
	return _entries


static func has(surface: String) -> bool:
	return entries().has(surface)


## The surface's material at a part's colour, mapped triplanar in the part's own space; null when the
## surface has no set here or its textures aren't on this PC (the caller keeps its flat colour then).
## Cached per surface and colour: callers share it and must duplicate it before changing it per object.
static func material(surface: String, color: Color = Color.WHITE) -> BaseMaterial3D:
	var key := "%s|%s" % [surface, color.to_html(false)]
	if _materials.has(key):
		return _materials[key]
	var e: Dictionary = entries().get(surface, {})
	var m: BaseMaterial3D = null
	if not e.is_empty():
		m = _make(e, color)
	_materials[key] = m
	return m


static func _make(e: Dictionary, color: Color) -> BaseMaterial3D:
	var normal := _tex(String(e.get("normal", "")))
	var arm := _tex(String(e.get("arm", "")))
	if normal == null or arm == null:
		return null
	var m := StandardMaterial3D.new()
	var albedo := _tex(String(e.get("albedo", "")))
	if albedo != null:
		var mean := _v3(e.get("mean", [0.5, 0.5, 0.5]))
		m.albedo_texture = albedo
		m.albedo_color = Color(clampf(color.r / maxf(mean.x, 0.05), 0.0, 3.0), clampf(color.g / maxf(mean.y, 0.05), 0.0, 3.0),
			clampf(color.b / maxf(mean.z, 0.05), 0.0, 3.0))
	else:
		m.albedo_color = color
	m.normal_enabled = true
	m.normal_texture = normal
	m.normal_scale = float(e.get("normal_scale", 1.0))
	m.roughness_texture = arm
	m.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
	m.roughness = float(e.get("roughness", 1.0))
	m.ao_enabled = true
	m.ao_texture = arm
	m.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	m.ao_light_affect = 0.0
	m.metallic = float(e.get("metallic", 0.0))
	m.metallic_specular = 0.5
	m.uv1_triplanar = true
	m.uv1_triplanar_sharpness = 3.0
	m.uv1_scale = Vector3.ONE / maxf(float(e.get("tile_m", 1.0)), 0.05)
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return m


static func _tex(path: String) -> Texture2D:
	if path.is_empty():
		return null
	if not _textures.has(path):
		_textures[path] = load(path) as Texture2D if ResourceLoader.exists(path) else null
	return _textures[path]


static func _v3(v: Variant) -> Vector3:
	if v is Array and (v as Array).size() >= 3:
		var a: Array = v
		return Vector3(float(a[0]), float(a[1]), float(a[2]))
	return Vector3(0.5, 0.5, 0.5)
