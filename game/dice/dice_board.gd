class_name DiceBoard
extends Node3D
## What the dice tray looks like (Phase 6.3 / 10): the felt lining, the varnished wooden rim with brass caps and an
## inlaid brass line, the old table around it, a few props, and the candles and lantern behind it whose lights
## melt into bokeh. Purely visual: DiceTray owns the colliders (floor top at y = 0, inner wall faces at
## x = ±width/2 and z = ±depth/2, walls `wall_height` tall). Nothing visible is ever inside that box except the
## felt at y = 0, so dice can't look like they clip into anything.
##
## The rim is one swept mesh: a moulded profile (rounded inner and outer top edges, a plinth at the foot) carried
## around the tray with mitred corners, with UVs along the grain (no stretching, no seams on the curves).
## Tunables per quality tier: game/dice/data/dice_board.json.

const SURFACE_SHADER := preload("res://game/dice/shaders/tray_surface.gdshader")
const WOOD_SHADER := preload("res://game/dice/shaders/board_wood.gdshader")
const TABLE_SHADER := preload("res://game/dice/shaders/board_table.gdshader")
const PARCHMENT_SHADER := preload("res://game/dice/shaders/board_parchment.gdshader")
const FLAME_SHADER := preload("res://game/dice/shaders/board_flame.gdshader")
const WAX_SHADER := preload("res://game/dice/shaders/board_wax.gdshader")
const PILE_SHADER := preload("res://game/dice/shaders/felt_pile.gdshader")
const FIBRE_BAKE_SHADER := preload("res://game/dice/shaders/felt_fibre_bake.gdshader")
const CONFIG_PATH := "res://game/dice/data/dice_board.json"
const SURFACES: Array[String] = ["felt", "velvet", "leather", "wood"]
const TIERS: Array[String] = ["low", "medium", "high", "ultra"]
const MAX_LANDINGS := 8
const BAKE_PIECE := 1024   # texels per fibre-map piece drawn each frame
const TABLE_Y := -0.62
const COIN_HEIGHT := 0.04
## Render layer (bit value) of everything the board draws. The table, props and room are on it alone, so the stage's
## rim light (meant for dice edges) skips them: no glare streaks across the table.
const SCENERY_LAYER := 2

var floor_material: ShaderMaterial
## The felt's pile: shell layers over the cloth (felt_pile.gdshader), Medium and up, felt and velvet linings.
var pile_material: ShaderMaterial
var pile: MeshInstance3D
var wood_material: ShaderMaterial
var table_material: ShaderMaterial
var brass_material: StandardMaterial3D
var quality := "high"
var config: Dictionary = {}
var width := 7.2
var depth := 4.6
var wall_height := 0.62
var wall_thickness := 0.34
var candle_lights: Array[OmniLight3D] = []   # every flame's light (props and background)
var background_lights: Array[OmniLight3D] = []
var props: Node3D
var still := false   # no flicker and no flame motion (reference renders); reduced motion does the same
var background: Node3D

var _landings: Array[Dictionary] = []   # {"at": Vector2, "strength": float, "age": float}
var _flicker_t := 0.0
var _base_energy: Dictionary = {}       # light -> its unflickered energy
var _flames: Array[ShaderMaterial] = []
var _flames_moving := true
var _pile_shells := -1                  # layers in the pile mesh now
var _lining := 0                        # SURFACES index of the lining
## Scanned textures and models, loaded once per run and shared by every board (the menu cabin's and the dice
## stage's): opening the dice tray never waits on a disk read. release_library() lets them go.
static var _library: Dictionary = {}
## False: boards built from now on use their procedural stand-ins only (A/B checks in board_demo --no-library).
static var library_enabled := true
## The felt's fibre map, baked on the GPU once per run and shared by every board (see _want_fibres).
static var _fibres: Texture2D = null
static var _bake_state := 0             # 0 not started, 1 drawing, 2 mipmapping on a worker, 3 done, -1 can't here
static var _bake_view: SubViewport = null
static var _bake_frame := 0
static var _bake_task := -1
static var _bake_image: Image = null
static var _bake_mat: ShaderMaterial = null
static var _bake_size := 0
static var _bake_piece_index := 0
static var _bake_start_us := 0
## How long the last fibre bake took, start to texture (ms), and the longest single piece's readback (ms).
static var fibre_bake_ms := 0.0
static var fibre_readback_ms := 0.0


func _ready() -> void:
	set_process(false)


## Builds every visual part for a tray of this size.
func build(tray_width: float, tray_depth: float, tray_wall_height: float, tray_wall_thickness: float) -> void:
	width = tray_width
	depth = tray_depth
	wall_height = tray_wall_height
	wall_thickness = tray_wall_thickness
	config = JsonUtil.read_file(CONFIG_PATH).value_or({})
	_make_materials()
	_build_felt()
	_build_pile()
	_build_rim()
	_build_brass()
	_build_table()
	props = Node3D.new()
	props.name = "Props"
	add_child(props)
	_build_props()
	background = Node3D.new()
	background.name = "Background"
	add_child(background)
	_build_background()
	for part: Node in [get_node("Table"), props, background]:
		_set_layers(part, SCENERY_LAYER)
	for part: Node in get_children():
		if part != props and part != background and part.name != "Table":
			_set_layers(part, 1 | SCENERY_LAYER)
	set_quality(quality)
	set_process(true)


## Lining and colour: {"surface": "felt" | "velvet" | "leather" | "wood", "color": "#rrggbb"}.
func set_tray_style(style: Dictionary) -> void:
	if floor_material == null:
		return
	var text := String(style.get("color", "#1d3b2c"))
	var color := Color.html(text) if Color.html_is_valid(text) else Color("1d3b2c")
	_lining = maxi(SURFACES.find(String(style.get("surface", "felt"))), 0)
	floor_material.set_shader_parameter("base_color", color)
	floor_material.set_shader_parameter("surface", _lining)
	if pile_material != null:
		pile_material.set_shader_parameter("base_color", color)
		pile_material.set_shader_parameter("velvet", 1.0 if _lining == 1 else 0.0)
	_update_pile()


## A die hit the felt here (strength 0..1): a soft dent that darkens the nap and fades over about 1.5 s.
func mark_landing(at: Vector3, strength: float) -> void:
	if strength <= 0.0:
		return
	_landings.append({"at": Vector2(at.x, at.z), "strength": clampf(strength, 0.0, 1.0), "age": 0.0})
	while _landings.size() > MAX_LANDINGS:
		_landings.pop_front()
	_push_landings()


## "low" | "medium" | "high" | "ultra": fibre detail, background lights, candle shadows, flicker.
func set_quality(tier: String) -> void:
	quality = tier if TIERS.has(tier) else "high"
	var t := tier_settings()
	if floor_material != null:
		floor_material.set_shader_parameter("fibre_detail", float(t.get("fibre_detail", 1.0)))
	if wood_material != null:
		wood_material.set_shader_parameter("detail", float(t.get("fibre_detail", 1.0)))
	if table_material != null:
		table_material.set_shader_parameter("detail", float(t.get("fibre_detail", 1.0)))
	var bg_lights := bool(t.get("background_lights", true))
	for l: OmniLight3D in background_lights:
		l.visible = bg_lights
		l.shadow_enabled = false
	for l: OmniLight3D in candle_lights:
		if not background_lights.has(l):
			l.shadow_enabled = bool(t.get("candle_shadows", false))
	if props != null:
		props.visible = bool(t.get("props", true))
	_update_pile()


## This tier's settings from dice_board.json.
func tier_settings() -> Dictionary:
	var tiers: Dictionary = config.get("tiers", {})
	return tiers.get(quality, tiers.get("high", {}))


func landing_count() -> int:
	return _landings.size()


## Shell layers in the felt's pile right now (0: the flat cloth only: Low, leather or wood, or no fibre map yet).
func pile_layers() -> int:
	return _pile_shells if pile != null and pile.visible else 0


func _process(delta: float) -> void:
	step(delta)


## Moves time on by `delta` seconds: landing dents fade, candle flames flicker (not with reduced motion).
func step(delta: float) -> void:
	if _bake_state == 1 or _bake_state == 2:
		DiceBoard._poll_bake()
	if _fibres != null and pile_material != null and pile_material.get_shader_parameter("fibres") == null:
		_update_pile()
	if not _landings.is_empty():
		var seconds := float((config.get("landing", {}) as Dictionary).get("seconds", 1.5))
		for l: Dictionary in _landings:
			l["age"] = float(l["age"]) + delta
		while not _landings.is_empty() and float(_landings[0]["age"]) > seconds:
			_landings.pop_front()
		_push_landings()
	var moving := bool(tier_settings().get("flicker", true)) and not _reduced_motion() and not still
	if moving != _flames_moving:
		_flames_moving = moving
		for m: ShaderMaterial in _flames:
			m.set_shader_parameter("motion", 1.0 if moving else 0.0)
	if moving:
		_flicker_t += delta
		var i := 0
		for l: OmniLight3D in candle_lights:
			var base: float = _base_energy.get(l, l.light_energy)
			var n := sin(_flicker_t * 7.3 + i * 1.7) * 0.5 + sin(_flicker_t * 13.1 + i * 3.1) * 0.3 + sin(_flicker_t * 2.3 + i) * 0.2
			l.light_energy = base * (1.0 + _light_f("candles", "flicker", 0.07) * n)
			i += 1


func _push_landings() -> void:
	if floor_material == null:
		return
	var seconds := float((config.get("landing", {}) as Dictionary).get("seconds", 1.5))
	var radius := float((config.get("landing", {}) as Dictionary).get("radius", 0.28))
	var arr := PackedVector4Array()
	arr.resize(MAX_LANDINGS)
	for i in range(_landings.size()):
		var l := _landings[i]
		var life := clampf(1.0 - float(l["age"]) / seconds, 0.0, 1.0)
		var at: Vector2 = l["at"]
		var s := float(l["strength"])
		arr[i] = Vector4(at.x, at.y, s * life * life, radius * (0.8 + 0.5 * s))
	floor_material.set_shader_parameter("landings", arr)
	if pile_material != null:
		pile_material.set_shader_parameter("landings", arr)
		pile_material.set_shader_parameter("landing_count", _landings.size())


func _reduced_motion() -> bool:
	var settings := get_node_or_null("/root/Settings")
	if settings == null or not settings.has_method("get_value"):
		return false
	return bool(settings.call("get_value", "access/reduce_motion"))


# ------------------------------------------------------------------------------------------------ materials

func _make_materials() -> void:
	var felt: Dictionary = config.get("felt", {})
	var rim: Dictionary = config.get("rim", {})
	floor_material = ShaderMaterial.new()
	floor_material.shader = SURFACE_SHADER
	floor_material.set_shader_parameter("base_color", Color(String(felt.get("color", "#1d3b2c"))))
	floor_material.set_shader_parameter("surface", 0)
	floor_material.set_shader_parameter("sheen", float(felt.get("sheen", 0.55)))
	floor_material.set_shader_parameter("wear", float(felt.get("wear", 0.55)))
	floor_material.set_shader_parameter("dust", float(felt.get("dust", 0.5)))
	floor_material.set_shader_parameter("tray_half", Vector2(width * 0.5, depth * 0.5))
	floor_material.set_shader_parameter("landings", PackedVector4Array([Vector4(), Vector4(), Vector4(), Vector4(), Vector4(), Vector4(), Vector4(), Vector4()]))
	var pd: Dictionary = felt.get("pile", {})
	pile_material = ShaderMaterial.new()
	pile_material.shader = PILE_SHADER
	pile_material.set_shader_parameter("base_color", Color(String(felt.get("color", "#1d3b2c"))))
	pile_material.set_shader_parameter("sheen", float(felt.get("sheen", 0.55)))
	pile_material.set_shader_parameter("wear", float(felt.get("wear", 0.55)))
	pile_material.set_shader_parameter("dust", float(felt.get("dust", 0.5)))
	pile_material.set_shader_parameter("tray_half", Vector2(width * 0.5, depth * 0.5))
	pile_material.set_shader_parameter("landings", PackedVector4Array([Vector4(), Vector4(), Vector4(), Vector4(), Vector4(), Vector4(), Vector4(), Vector4()]))
	for key: String in ["tile", "lean", "fibre_glint", "brightness"]:
		if pd.has(key):
			pile_material.set_shader_parameter(key, float(pd[key]))
	pile_material.set_shader_parameter("pile", float(pd.get("height", 0.024)))
	pile_material.set_shader_parameter("nap", _nap())
	floor_material.set_shader_parameter("nap", _nap())
	floor_material.set_shader_parameter("fibre_glint", float(pd.get("fibre_glint", 0.55)))
	wood_material = ShaderMaterial.new()
	wood_material.shader = WOOD_SHADER
	wood_material.set_shader_parameter("wood_light", Color(String(rim.get("wood_light", "#7a4524"))))
	wood_material.set_shader_parameter("wood_dark", Color(String(rim.get("wood_dark", "#341a0c"))))
	wood_material.set_shader_parameter("brass", Color(String(rim.get("brass", "#c79b55"))))
	wood_material.set_shader_parameter("rim_top", wall_height)
	wood_material.set_shader_parameter("rim_width", wall_thickness)
	wood_material.set_shader_parameter("tray_half", Vector2(width * 0.5, depth * 0.5))
	_apply_maps(wood_material, rim.get("maps", {}))
	var table: Dictionary = config.get("table", {})
	table_material = ShaderMaterial.new()
	table_material.shader = TABLE_SHADER
	table_material.set_shader_parameter("wood_light", Color(String(table.get("wood_light", "#5a3820"))))
	table_material.set_shader_parameter("wood_dark", Color(String(table.get("wood_dark", "#22130a"))))
	_apply_maps(table_material, table.get("maps", {}))
	brass_material = StandardMaterial3D.new()
	brass_material.albedo_color = Color(String(rim.get("brass", "#c79b55")))
	brass_material.metallic = 1.0
	brass_material.roughness = 0.42
	brass_material.roughness_texture = _noise_texture(0.04, false, 0.72)
	brass_material.normal_enabled = true
	brass_material.normal_texture = _noise_texture(0.12, true, 0.0)
	brass_material.normal_scale = 0.06
	brass_material.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	brass_material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	brass_material.uv1_triplanar = true
	brass_material.uv1_scale = Vector3(3, 3, 3)


## Hands a wood shader its scanned texture set ({"albedo", "normal", "arm"} paths, "size" in world units, "tint"
## [r, g, b] linear, "normal_strength"). The files live in assets/hq/ (git-ignored, fetched from the manifest), so
## when any is missing the shader keeps its procedural wood. Returns whether the maps are in use.
func _apply_maps(mat: ShaderMaterial, maps: Dictionary) -> bool:
	var paths: Array[String] = []
	for key: String in ["albedo", "normal", "arm"]:
		var path := String(maps.get(key, ""))
		if not library_enabled or path.is_empty() or not ResourceLoader.exists(path):
			mat.set_shader_parameter("use_maps", false)
			return false
		paths.append(path)
	mat.set_shader_parameter("albedo_map", _library_load(paths[0]))
	mat.set_shader_parameter("normal_map", _library_load(paths[1]))
	mat.set_shader_parameter("arm_map", _library_load(paths[2]))
	mat.set_shader_parameter("map_size", float(maps.get("size", 6.0)))
	var tint: Array = maps.get("tint", [1.0, 1.0, 1.0])
	mat.set_shader_parameter("map_tint", Vector3(float(tint[0]), float(tint[1]), float(tint[2])) if tint.size() >= 3 else Vector3.ONE)
	mat.set_shader_parameter("normal_strength", float(maps.get("normal_strength", 1.0)))
	mat.set_shader_parameter("use_maps", true)
	return true


## A library model from dice_board.json "models" (files in assets/hq/, fetched from the manifest), or null when
## they aren't on this machine (callers then build a procedural stand-in). "node" keeps one top node of the file.
func _model(key: String) -> Node3D:
	var spec: Dictionary = (config.get("models", {}) as Dictionary).get(key, {})
	var path := String(spec.get("scene", ""))
	if not library_enabled or path.is_empty() or not ResourceLoader.exists(path):
		return null
	var packed := _library_load(path) as PackedScene
	var root: Node3D = packed.instantiate() as Node3D if packed != null else null
	if root == null:
		return null
	var keep := String(spec.get("node", ""))
	if not keep.is_empty():
		var wanted := root.get_node_or_null(NodePath(keep)) as Node3D
		if wanted == null:
			root.free()
			return null
		for c: Node in root.get_children():
			if c != wanted:
				root.remove_child(c)
				c.free()
		wanted.position = Vector3.ZERO   # the file lines several models up along x
	root.name = "Model"
	root.set_meta(&"source", String(spec.get("source", path)))
	return root


## Every mesh under `root` (itself included).
func _meshes(root: Node) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		var mi := n as MeshInstance3D
		if mi != null and mi.mesh != null:
			out.append(mi)
		stack.append_array(n.get_children())
	return out


## `node`'s transform in `root`'s space (no scene tree needed).
func _relative(root: Node3D, node: Node3D) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var n: Node3D = node
	while n != null and n != root:
		xf = n.transform * xf
		n = n.get_parent() as Node3D
	return xf


## The box round everything `node` draws, in its parent's space (flames and other "floats" parts left out).
static func bounds_of(node: Node3D) -> AABB:
	var out := AABB()
	var first := true
	var stack: Array = [[node, node.transform]]
	while not stack.is_empty():
		var item: Array = stack.pop_back()
		var n: Node3D = item[0]
		var xf: Transform3D = item[1]
		if n.has_meta(&"floats") or not n.visible:
			continue
		var gi := n as GeometryInstance3D
		if gi != null:
			var box: AABB = xf * gi.get_aabb()
			out = box if first else out.merge(box)
			first = false
		for c: Node in n.get_children():
			var c3 := c as Node3D
			if c3 != null:
				stack.append([c3, xf * c3.transform])
	return out


## Grounding rule (docs/data/grounding_rules.json): moves `node` up or down so its lowest point sits on `surface_y`
## (in its parent's space). Measured, never a hand-tuned height.
func _rest_on(node: Node3D, surface_y: float) -> void:
	node.position.y += surface_y - bounds_of(node).position.y


## Scales `node` evenly so it stands `height` tall.
func _fit_height(node: Node3D, height: float) -> void:
	node.scale = Vector3.ONE
	var h := bounds_of(node).size.y
	if h > 1e-5:
		node.scale = Vector3.ONE * (height / h)


static func _library_load(path: String) -> Resource:
	if not _library.has(path):
		_library[path] = load(path)
		_hook_library_release()
	return _library[path]


## Lets the shared scanned assets go when the app closes, so they aren't reported as leaked.
static func _hook_library_release() -> void:
	if OS.get_thread_caller_id() != OS.get_main_thread_id():
		_hook_library_release.call_deferred()  # a worker thread may not touch the scene tree
		return
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null or tree.root.tree_exiting.is_connected(release_library):
		return
	tree.root.tree_exiting.connect(release_library)


## Drops the shared scanned textures and models (boards still showing keep theirs until they're freed).
static func release_library() -> void:
	_library.clear()
	if _bake_state == 3:
		_fibres = null
		_bake_state = 0


## Whether a wood material shows its scanned maps (false: procedural stand-in).
func uses_maps(mat: ShaderMaterial) -> bool:
	return mat != null and bool(mat.get_shader_parameter("use_maps"))


## A number from dice_board.json "lighting" (locked to the reference shot).
func _light_f(section: String, key: String, fallback: float) -> float:
	var d: Dictionary = (config.get("lighting", {}) as Dictionary).get(section, {})
	return float(d.get(key, fallback))


func _light_col(section: String, key: String, fallback: Color) -> Color:
	var d: Dictionary = (config.get("lighting", {}) as Dictionary).get(section, {})
	var v: Variant = d.get(key)
	if v is Array and (v as Array).size() >= 3:
		var a: Array = v
		return Color(float(a[0]), float(a[1]), float(a[2]))
	return fallback


func _set_layers(node: Node, layers: int) -> void:
	var g := node as GeometryInstance3D
	if g != null:
		g.layers = layers
	for c: Node in node.get_children():
		_set_layers(c, layers)


## Seamless noise; `floor_value` > 0 squeezes it into floor_value..1 (for gentle roughness variation).
func _noise_texture(frequency: float, as_normal: bool, floor_value: float) -> NoiseTexture2D:
	var noise := FastNoiseLite.new()
	noise.frequency = frequency
	var tex := NoiseTexture2D.new()
	tex.width = 256
	tex.height = 256
	tex.seamless = true
	tex.noise = noise
	tex.generate_mipmaps = true
	tex.as_normal_map = as_normal
	tex.bump_strength = 4.0
	if floor_value > 0.0:
		var ramp := Gradient.new()
		ramp.set_color(0, Color(floor_value, floor_value, floor_value))
		ramp.set_color(1, Color.WHITE)
		tex.color_ramp = ramp
	return tex


# ------------------------------------------------------------------------------------------------ felt and rim

func _build_felt() -> void:
	var mi := MeshInstance3D.new()
	mi.name = "Felt"
	var plane := PlaneMesh.new()
	# A hand's breadth under the rim on every side, so no gap ever shows where felt meets wood.
	plane.size = Vector2(width + 0.1, depth + 0.1)
	mi.mesh = plane
	mi.material_override = floor_material
	add_child(mi)


## The pile: one mesh of stacked layers (rebuilt when the tier changes the count), lit but never casting shadows.
func _build_pile() -> void:
	pile = MeshInstance3D.new()
	pile.name = "FeltPile"
	pile.material_override = pile_material
	pile.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	pile.visible = false
	add_child(pile)


## How many layers this tier and lining want, and whether the fibre map is here yet; asks for the map if not.
func _update_pile() -> void:
	if pile == null or pile_material == null:
		return
	var t := tier_settings()
	var n := int(t.get("pile_shells", 0)) if _lining <= 1 else 0
	if n > 0 and _fibres == null:
		_want_fibres(int(t.get("pile_map", 4096)))
	if _fibres != null and pile_material.get_shader_parameter("fibres") == null:
		pile_material.set_shader_parameter("fibres", _fibres)
		pile_material.set_shader_parameter("map_size", float(_fibres.get_width()))
		# Fibres keep their size in the world whatever the map's size: a smaller map just repeats sooner.
		var pd: Dictionary = (config.get("felt", {}) as Dictionary).get("pile", {})
		pile_material.set_shader_parameter("tile", float(pd.get("tile", 1.6)) * float(_fibres.get_width()) / 4096.0)
	if n != _pile_shells:
		_pile_shells = n
		pile.mesh = _pile_mesh(n) if n > 0 else null
		if n > 0:
			pile_material.set_shader_parameter("layer_gap", 0.95 / float(n))
	pile.visible = n > 0 and _fibres != null


## `n` layers covering the inner tray, from the tips down (the top layers hide most of the lower ones early in the
## depth prepass). COLOR.r is the layer's height in the pile.
func _pile_mesh(n: int) -> ArrayMesh:
	var top := float(((config.get("felt", {}) as Dictionary).get("pile", {}) as Dictionary).get("height", 0.024))
	var hw := width * 0.5
	var hd := depth * 0.5
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var uvs := PackedVector2Array()
	var index := PackedInt32Array()
	for i in range(n - 1, -1, -1):
		var f := (float(i) + 0.5) / float(n) * 0.95
		var y := top * f
		var base := verts.size()
		for c: Vector2 in [Vector2(-hw, -hd), Vector2(hw, -hd), Vector2(hw, hd), Vector2(-hw, hd)]:
			verts.append(Vector3(c.x, y, c.y))
			normals.append(Vector3.UP)
			colors.append(Color(f, 0.0, 0.0))
			uvs.append(Vector2(c.x / width + 0.5, c.y / depth + 0.5))
		index.append_array([base, base + 1, base + 2, base, base + 2, base + 3])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = index
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## The direction the nap is brushed (x, z), from dice_board.json felt.pile.nap.
func _nap() -> Vector2:
	var v: Variant = ((config.get("felt", {}) as Dictionary).get("pile", {}) as Dictionary).get("nap", [0.94, 0.34])
	if v is Array and (v as Array).size() >= 2:
		return Vector2(float((v as Array)[0]), float((v as Array)[1])).normalized()
	return Vector2(0.94, 0.34).normalized()


## Starts the one-time bake of the fibre map: the bake shader drawn one 1024-texel piece a frame into a small
## SubViewport (a child of this board until the bake is done), each piece read back into one `size` image, which
## is then mipmapped on a worker thread and made a texture. A piece costs the GPU a few milliseconds, so the bake
## never stalls a frame. Nothing to draw with on the headless test runner: the pile simply stays off there.
func _want_fibres(size: int) -> void:
	if _fibres != null or _bake_state == -1 or _bake_state == 2:
		return
	if _bake_state == 1 and is_instance_valid(_bake_view):
		return
	if DisplayServer.get_name() == "headless" or RenderingServer.get_rendering_device() == null:
		_bake_state = -1
		return
	var piece := mini(size, BAKE_PIECE)
	var vp := SubViewport.new()
	vp.name = "FibreBake"
	vp.size = Vector2i(piece, piece)
	vp.disable_3d = true
	vp.transparent_bg = true
	vp.use_debanding = false
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	var rect := ColorRect.new()
	rect.size = Vector2(piece, piece)
	var mat := ShaderMaterial.new()
	mat.shader = FIBRE_BAKE_SHADER
	mat.set_shader_parameter("size", float(size))
	mat.set_shader_parameter("piece", float(piece))
	mat.set_shader_parameter("offset", Vector2.ZERO)
	mat.set_shader_parameter("nap", _nap())
	rect.material = mat
	vp.add_child(rect)
	add_child(vp)
	_bake_view = vp
	_bake_mat = mat
	_bake_size = size
	_bake_piece_index = 0
	_bake_image = Image.create(size, size, false, Image.FORMAT_RGBA8)
	_bake_frame = Engine.get_process_frames()
	_bake_start_us = Time.get_ticks_usec()
	fibre_readback_ms = 0.0
	_bake_state = 1


static func _poll_bake() -> void:
	if _bake_state == 1:
		if not is_instance_valid(_bake_view):
			_bake_state = 0
			_bake_image = null
			return
		if Engine.get_process_frames() - _bake_frame < 2:
			return
		var piece := _bake_view.size.x
		var per_row := _bake_size / piece
		var at := Vector2i((_bake_piece_index % per_row) * piece, (_bake_piece_index / per_row) * piece)
		var read_start := Time.get_ticks_usec()
		var img := _bake_view.get_texture().get_image()
		fibre_readback_ms = maxf(fibre_readback_ms, (Time.get_ticks_usec() - read_start) / 1000.0)
		if img == null or img.is_empty():
			_bake_view.queue_free()
			_bake_view = null
			_bake_image = null
			_bake_state = -1
			return
		if img.get_format() != Image.FORMAT_RGBA8:
			img.convert(Image.FORMAT_RGBA8)
		_bake_image.blit_rect(img, Rect2i(0, 0, piece, piece), at)
		_bake_piece_index += 1
		if _bake_piece_index < per_row * per_row:
			var next := Vector2i((_bake_piece_index % per_row) * piece, (_bake_piece_index / per_row) * piece)
			_bake_mat.set_shader_parameter("offset", Vector2(next))
			_bake_view.render_target_update_mode = SubViewport.UPDATE_ONCE
			_bake_frame = Engine.get_process_frames()
			return
		_bake_view.queue_free()
		_bake_view = null
		_bake_mat = null
		var whole := _bake_image
		_bake_task = WorkerThreadPool.add_task(func() -> void: whole.generate_mipmaps(), false, "Felt fibre mipmaps")
		_bake_state = 2
	elif _bake_state == 2:
		if not WorkerThreadPool.is_task_completed(_bake_task):
			return
		WorkerThreadPool.wait_for_task_completion(_bake_task)
		_fibres = ImageTexture.create_from_image(_bake_image)
		_bake_image = null
		fibre_bake_ms = (Time.get_ticks_usec() - _bake_start_us) / 1000.0
		_bake_task = -1
		_bake_state = 3


## The rim's cross-section, outward (u, from the inner wall face) and up (v): [[Vector2 point, Vector2 normal]].
## Repeated points with different normals make hard edges; arcs are smooth.
func rim_profile() -> Array:
	var rim: Dictionary = config.get("rim", {})
	var r_in := float(rim.get("inner_radius", 0.05))
	var r_out := float(rim.get("outer_radius", 0.08))
	var steps := int(rim.get("arc_steps", 7))
	var h := wall_height
	var t := wall_thickness
	var base := TABLE_Y
	var out: Array = []
	out.append([Vector2(0.0, -0.02), Vector2(-1, 0)])
	out.append([Vector2(0.0, h - r_in), Vector2(-1, 0)])
	for i in range(1, steps + 1):
		var a := PI - (PI * 0.5) * float(i) / steps
		var n := Vector2(cos(a), sin(a))
		out.append([Vector2(r_in, h - r_in) + n * r_in, n])
	out.append([Vector2(t - r_out, h), Vector2(0, 1)])
	for i in range(1, steps + 1):
		var a := (PI * 0.5) - (PI * 0.5) * float(i) / steps
		var n := Vector2(cos(a), sin(a))
		out.append([Vector2(t - r_out, h - r_out) + n * r_out, n])
	out.append([Vector2(t, base + 0.17), Vector2(1, 0)])
	# A chamfered plinth at the foot.
	var slope := Vector2(0.04, 0.045).normalized()
	out.append([Vector2(t, base + 0.17), slope])
	out.append([Vector2(t + 0.045, base + 0.13), slope])
	out.append([Vector2(t + 0.045, base + 0.13), Vector2(1, 0)])
	out.append([Vector2(t + 0.045, base), Vector2(1, 0)])
	return out


func _build_rim() -> void:
	var profile := rim_profile()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var hw := width * 0.5
	var hd := depth * 0.5
	# outward, along, inner-plane offset, inner half-length, grain offset, board seed
	var sides := [
		[Vector3(0, 0, 1), Vector3(1, 0, 0), hd, hw, 0.0, 0.12],
		[Vector3(0, 0, -1), Vector3(-1, 0, 0), hd, hw, 17.0, 0.38],
		[Vector3(1, 0, 0), Vector3(0, 0, -1), hw, hd, 33.0, 0.63],
		[Vector3(-1, 0, 0), Vector3(0, 0, 1), hw, hd, 51.0, 0.87],
	]
	for side: Array in sides:
		var o: Vector3 = side[0]
		var a: Vector3 = side[1]
		var plane_offset: float = side[2]
		var half_len: float = side[3]
		var grain0: float = side[4]
		var board_seed: float = side[5]
		for i in range(profile.size() - 1):
			var p0: Vector2 = profile[i][0]
			var n0: Vector2 = profile[i][1]
			var p1: Vector2 = profile[i + 1][0]
			var n1: Vector2 = profile[i + 1][1]
			if p0.is_equal_approx(p1):
				continue
			var l0 := half_len + p0.x
			var l1 := half_len + p1.x
			var A := _rim_point(o, a, plane_offset, p0, -l0)
			var B := _rim_point(o, a, plane_offset, p0, l0)
			var C := _rim_point(o, a, plane_offset, p1, l1)
			var D := _rim_point(o, a, plane_offset, p1, -l1)
			var na := (o * n0.x + Vector3.UP * n0.y).normalized()
			var nb := (o * n1.x + Vector3.UP * n1.y).normalized()
			var verts := [[A, na, -l0 + grain0, p0], [B, na, l0 + grain0, p0], [C, nb, l1 + grain0, p1], [D, nb, -l1 + grain0, p1]]
			_quad(st, verts, a, board_seed)
	st.index()
	var mesh := st.commit()
	var mi := MeshInstance3D.new()
	mi.name = "Rim"
	mi.mesh = mesh
	mi.material_override = wood_material
	add_child(mi)


func _rim_point(o: Vector3, a: Vector3, plane_offset: float, p: Vector2, along: float) -> Vector3:
	return o * (plane_offset + p.x) + a * along + Vector3.UP * p.y


## Two triangles with the engine's front-face winding (clockwise seen from the normal's side).
func _quad(st: SurfaceTool, verts: Array, along: Vector3, board_seed: float) -> void:
	for tri: Array in [[0, 1, 2], [0, 2, 3]]:
		var v0: Vector3 = verts[tri[0]][0]
		var v1: Vector3 = verts[tri[1]][0]
		var v2: Vector3 = verts[tri[2]][0]
		var n_avg: Vector3 = (verts[tri[0]][1] as Vector3) + (verts[tri[1]][1] as Vector3) + (verts[tri[2]][1] as Vector3)
		var order: Array = tri
		if (v1 - v0).cross(v2 - v0).dot(n_avg) > 0.0:
			order = [tri[0], tri[2], tri[1]]
		for k: int in order:
			var v: Array = verts[k]
			var p: Vector2 = v[3]
			st.set_normal(v[1])
			st.set_tangent(Plane(along, 1.0))
			st.set_color(Color(board_seed, 0, 0))
			st.set_uv(Vector2(float(v[2]), p.y))
			st.set_uv2(p)
			st.add_vertex(v[0])


func _build_brass() -> void:
	var hw := width * 0.5
	var hd := depth * 0.5
	var t := wall_thickness
	var h := wall_height
	var arm := 0.62
	var thick := 0.028
	var r_out := float((config.get("rim", {}) as Dictionary).get("outer_radius", 0.08))
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			var corner := Node3D.new()
			corner.name = "BrassCorner"
			add_child(corner)
			# An L-shaped cap on the rim top, covering the mitre (inner edge just outside the collider plane).
			var x0 := hw + 0.006
			var z0 := hd + 0.006
			var w_cap := t - 0.02
			# One arm along the front/back rim (it also covers the corner square), one along the side rim that
			# stops where the first begins, so the plates never overlap (no z-fighting).
			var outer := t - 0.01
			_brass_box(corner, Vector3(arm, thick, w_cap), Vector3(sx * (hw + outer - arm * 0.5), h + thick * 0.5, sz * (z0 + w_cap * 0.5)))
			var side_len := arm - (outer - 0.006)
			_brass_box(corner, Vector3(w_cap, thick, side_len), Vector3(sx * (x0 + w_cap * 0.5), h + thick * 0.5, sz * (z0 - side_len * 0.5)))
			var mid := w_cap * 0.5
			_rivet(corner, Vector3(sx * (x0 + mid), h + thick, sz * (z0 + mid)))
			_rivet(corner, Vector3(sx * (hw + outer - arm + 0.09), h + thick, sz * (z0 + mid)))
			_rivet(corner, Vector3(sx * (x0 + mid), h + thick, sz * (z0 - side_len + 0.09)))
			# A brass angle down the outer corner.
			var y0 := TABLE_Y + 0.19
			var y1 := h - r_out
			var len_v := y1 - y0
			var ox := hw + t
			var oz := hd + t
			_brass_box(corner, Vector3(0.012, len_v, 0.15), Vector3(sx * (ox + 0.006), y0 + len_v * 0.5, sz * (oz - 0.075)))
			_brass_box(corner, Vector3(0.15, len_v, 0.012), Vector3(sx * (ox - 0.075), y0 + len_v * 0.5, sz * (oz + 0.006)))
			for k in range(3):
				var y := y0 + 0.08 + k * (len_v - 0.16) * 0.5
				_rivet(corner, Vector3(sx * (ox + 0.012), y, sz * (oz - 0.08)), Vector3(sx, 0, 0))
				_rivet(corner, Vector3(sx * (ox - 0.08), y, sz * (oz + 0.012)), Vector3(0, 0, sz))


func _brass_box(parent: Node3D, size: Vector3, at: Vector3) -> void:
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mi.mesh = box
	mi.material_override = brass_material
	mi.position = at
	parent.add_child(mi)


func _rivet(parent: Node3D, at: Vector3, facing: Vector3 = Vector3.UP) -> void:
	var mi := MeshInstance3D.new()
	var dome := SphereMesh.new()
	dome.radius = 0.026
	dome.height = 0.03
	dome.radial_segments = 16
	dome.rings = 8
	mi.mesh = dome
	mi.material_override = brass_material
	mi.position = at
	if facing != Vector3.UP:
		mi.basis = Basis(Quaternion(Vector3.UP, facing.normalized()))
	parent.add_child(mi)


# ------------------------------------------------------------------------------------------------ table and props

func _build_table() -> void:
	var size := float((config.get("table", {}) as Dictionary).get("size", 46.0))
	var mi := MeshInstance3D.new()
	mi.name = "Table"
	var plane := PlaneMesh.new()
	plane.size = Vector2(size, size)
	mi.mesh = plane
	mi.material_override = table_material
	mi.position = Vector3(0, TABLE_Y, -size * 0.25)
	add_child(mi)


func _build_props() -> void:
	var hw := width * 0.5 + wall_thickness
	var hd := depth * 0.5 + wall_thickness
	# A character sheet's corner, tucked under the front right of the tray.
	var sheet := MeshInstance3D.new()
	sheet.name = "CharacterSheet"
	var pm := PlaneMesh.new()
	pm.size = Vector2(2.1, 2.8)
	sheet.mesh = pm
	var paper := ShaderMaterial.new()
	paper.shader = PARCHMENT_SHADER
	paper.set_shader_parameter("sheet_size", Vector2(2.1, 2.8))
	sheet.material_override = paper
	sheet.position = Vector3(hw - 0.35, TABLE_Y + 0.004, hd + 0.55)
	sheet.rotation.y = deg_to_rad(-13.0)
	props.add_child(sheet)
	# A stack of coins, and two strays.
	var coins := Node3D.new()
	coins.name = "Coins"
	coins.position = Vector3(-hw - 0.75, TABLE_Y, hd - 0.2)
	props.add_child(coins)
	var gold := StandardMaterial3D.new()
	gold.albedo_color = Color("d9ac4a")
	gold.metallic = 1.0
	gold.roughness = 0.3
	gold.normal_enabled = true
	gold.normal_texture = _noise_texture(0.09, true, 0.0)
	gold.normal_scale = 0.35
	gold.uv1_triplanar = true
	gold.uv1_scale = Vector3(6, 6, 6)
	gold.roughness_texture = brass_material.roughness_texture
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	# Stacked coin on coin (each one's base on the face below), and two strays lying flat on the table.
	for i in range(9):
		_coin(coins, gold, Vector3(rng.randf_range(-0.025, 0.025), COIN_HEIGHT * (0.5 + i), rng.randf_range(-0.025, 0.025)), rng.randf() * TAU)
	_coin(coins, gold, Vector3(0.42, COIN_HEIGHT * 0.5, 0.28), 0.6)
	_coin(coins, gold, Vector3(0.3, COIN_HEIGHT * 0.5, -0.38), 1.9)
	# A pillar candle on a brass dish at the back left. (The library's candlesticks hold thin tapers, which read as
	# matchsticks at this scale; the wax here is shader-made: drips, translucency, glow under the flame.)
	_candle(props, Vector3(-hw - 0.9, TABLE_Y, -hd + 0.35), 0.82, 0.13, _light_f("candles", "prop_energy", 1.6))


func _coin(parent: Node3D, mat: Material, at: Vector3, spin: float) -> void:
	var mi := MeshInstance3D.new()
	mi.name = "Coin"
	var c := CylinderMesh.new()
	c.top_radius = 0.17
	c.bottom_radius = 0.17
	c.height = COIN_HEIGHT
	c.radial_segments = 32
	mi.mesh = c
	mi.material_override = mat
	mi.position = at
	mi.rotation = Vector3(0.0, spin, 0.0)
	parent.add_child(mi)


## A candle: wax, wick, flame billboard and its light (none when `light_energy` is 0). Returns the light.
func _candle(parent: Node3D, at: Vector3, height: float, radius: float, light_energy: float) -> OmniLight3D:
	var root := Node3D.new()
	root.name = "Candle"
	root.position = at
	parent.add_child(root)
	var dish := MeshInstance3D.new()
	var dm := CylinderMesh.new()
	dm.top_radius = radius * 2.1
	dm.bottom_radius = radius * 1.7
	dm.height = 0.05
	dish.mesh = dm
	dish.material_override = brass_material
	dish.position.y = 0.025
	root.add_child(dish)
	var wax := MeshInstance3D.new()
	var wm := CylinderMesh.new()
	wm.top_radius = radius * 0.95
	wm.bottom_radius = radius
	wm.height = height
	wm.radial_segments = 24
	wax.mesh = wm
	var wax_mat := ShaderMaterial.new()
	wax_mat.shader = WAX_SHADER
	wax_mat.set_shader_parameter("height", height)
	wax_mat.set_shader_parameter("glow", 1.0 if light_energy > 0.0 else 0.6)
	wax.material_override = wax_mat
	wax.position.y = 0.05 + height * 0.5
	root.add_child(wax)
	var wick := MeshInstance3D.new()
	var km := CylinderMesh.new()
	km.top_radius = 0.008
	km.bottom_radius = 0.01
	km.height = 0.06
	wick.mesh = km
	var wick_mat := StandardMaterial3D.new()
	wick_mat.albedo_color = Color(0.05, 0.04, 0.03)
	wick.material_override = wick_mat
	wick.position.y = 0.05 + height + 0.03
	root.add_child(wick)
	return _add_flame(root, Vector3(0.0, 0.05 + height + 0.06, 0.0), radius, at, light_energy)


## A flame card standing on `wick` (in `root`'s space) and, when `light_energy` > 0, its light. Returns the light.
func _add_flame(root: Node3D, wick: Vector3, radius: float, at: Vector3, light_energy: float) -> OmniLight3D:
	var flame := MeshInstance3D.new()
	flame.name = "Flame"
	var q := QuadMesh.new()
	q.size = Vector2(radius * 1.1, radius * 2.4)
	flame.mesh = q
	var fm := ShaderMaterial.new()
	fm.shader = FLAME_SHADER
	fm.set_shader_parameter("flicker_seed", at.x * 3.1 + at.z)
	fm.set_shader_parameter("energy", _light_f("candles", "flame_energy", 6.0))
	flame.material_override = fm
	_flames.append(fm)
	flame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	flame.position = wick + Vector3(0.0, radius * 0.9, 0.0)
	flame.set_meta(&"floats", "a flame: not solid (docs/data/grounding_rules.json)")
	root.add_child(flame)
	if light_energy <= 0.0:
		return null
	var light := OmniLight3D.new()
	light.light_color = _light_col("candles", "color", Color(1.0, 0.66, 0.34))
	light.light_energy = light_energy
	light.omni_range = _light_f("candles", "range", 4.5)
	light.omni_attenuation = _light_f("candles", "attenuation", 1.4)
	light.position = flame.position + Vector3(0.0, 0.05, 0.0)
	light.shadow_enabled = false
	root.add_child(light)
	candle_lights.append(light)
	_base_energy[light] = light_energy
	return light


## Behind the tray: a cluster of candles and a lantern on the far table. Out of focus they become warm bokeh discs.
func _build_background() -> void:
	var far := -depth * 0.5 - wall_thickness
	for spec: Array in [[Vector3(-3.6, TABLE_Y, far - 2.3), 1.1, 0.12], [Vector3(-3.05, TABLE_Y, far - 2.6), 0.75, 0.11], [Vector3(-3.35, TABLE_Y, far - 2.95), 0.5, 0.1],
			[Vector3(4.6, TABLE_Y, far - 4.2), 0.9, 0.12], [Vector3(0.6, TABLE_Y, far - 6.0), 1.2, 0.13]]:
		var l := _candle(background, spec[0], spec[1], spec[2], _light_f("candles", "background_energy", 1.2))
		background_lights.append(l)
		# Bright cores make round bokeh discs out of focus.
		_flames[-1].set_shader_parameter("energy", _light_f("candles", "background_flame_energy", 10.0))
	# Further back, a few more flames with no light of their own: out of focus they become small warm discs.
	for spec: Array in [[Vector3(-6.2, TABLE_Y, far - 7.5), 0.9], [Vector3(-1.8, TABLE_Y, far - 8.6), 0.6], [Vector3(2.4, TABLE_Y, far - 9.4), 1.0],
			[Vector3(6.8, TABLE_Y, far - 7.0), 0.7], [Vector3(-4.4, TABLE_Y, far - 10.5), 1.3], [Vector3(4.9, TABLE_Y, far - 11.0), 0.8]]:
		_candle(background, spec[0], spec[1], 0.11, 0.0)
		_flames[-1].set_shader_parameter("energy", _light_f("candles", "far_flame_energy", 12.0))
	# A lantern: a scanned hurricane lantern with a glowing globe, or (without the files) an iron frame round a
	# glowing glass core.
	var lantern := Node3D.new()
	lantern.name = "Lantern"
	lantern.position = Vector3(2.7, TABLE_Y, far - 2.6)
	background.add_child(lantern)
	if not _scanned_lantern(lantern):
		_box_lantern(lantern)
	# Old books at the back right: a scanned row of volumes, or (without the files) a stack of three.
	if not _scanned_books(Vector3(5.7, TABLE_Y, far - 1.2)):
		_box_books(Vector3(5.7, TABLE_Y, far - 1.2))


func _scanned_lantern(lantern: Node3D) -> bool:
	var model := _model("lantern")
	if model == null:
		return false
	var spec: Dictionary = (config.get("models", {}) as Dictionary).get("lantern", {})
	lantern.add_child(model)
	_fit_height(model, float(spec.get("height", 1.75)))
	model.rotation.y = deg_to_rad(float(spec.get("yaw", 0.0)))
	_rest_on(model, 0.0)
	var globe := Vector3(0.0, 0.5, 0.0)
	for mi: MeshInstance3D in _meshes(model):
		if String(mi.name).to_lower().contains("glass"):
			globe = _relative(lantern, mi) * mi.get_aabb().get_center()
			var glow := StandardMaterial3D.new()
			glow.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			var tint := _light_col("lantern", "glass", Color(0.3, 0.18, 0.08))
			glow.albedo_color = Color(tint, 0.55)
			glow.emission_enabled = true
			glow.emission = _light_col("lantern", "emission", Color(1.0, 0.62, 0.28))
			glow.emission_energy_multiplier = _light_f("lantern", "globe_emission_energy", 3.0)
			glow.roughness = 0.1
			glow.cull_mode = BaseMaterial3D.CULL_DISABLED
			mi.material_override = glow
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_lantern_light(lantern, globe)
	return true


func _lantern_light(lantern: Node3D, at: Vector3) -> void:
	var ll := OmniLight3D.new()
	ll.light_color = _light_col("lantern", "light_color", Color(1.0, 0.65, 0.32))
	ll.light_energy = _light_f("lantern", "light_energy", 1.1)
	ll.omni_range = _light_f("lantern", "range", 5.0)
	ll.position = at
	lantern.add_child(ll)
	candle_lights.append(ll)
	background_lights.append(ll)
	_base_energy[ll] = ll.light_energy


func _scanned_books(at: Vector3) -> bool:
	var model := _model("books")
	if model == null:
		return false
	var spec: Dictionary = (config.get("models", {}) as Dictionary).get("books", {})
	var books := Node3D.new()
	books.name = "Books"
	books.position = at
	background.add_child(books)
	books.add_child(model)
	_fit_height(model, float(spec.get("height", 0.8)))
	model.rotation.y = deg_to_rad(float(spec.get("yaw", 0.0)))
	_rest_on(model, 0.0)
	return true


func _box_lantern(lantern: Node3D) -> void:
	var iron := StandardMaterial3D.new()
	iron.albedo_color = Color(0.09, 0.08, 0.08)
	iron.metallic = 0.8
	iron.roughness = 0.45
	for y: float in [0.03, 0.95]:
		var plate := MeshInstance3D.new()
		var pb := BoxMesh.new()
		pb.size = Vector3(0.52, 0.06, 0.52)
		plate.mesh = pb
		plate.material_override = iron
		plate.position.y = y
		lantern.add_child(plate)
	for cx: float in [-0.23, 0.23]:
		for cz: float in [-0.23, 0.23]:
			var post := MeshInstance3D.new()
			var pbx := BoxMesh.new()
			pbx.size = Vector3(0.04, 0.9, 0.04)
			post.mesh = pbx
			post.material_override = iron
			post.position = Vector3(cx, 0.49, cz)
			lantern.add_child(post)
	var cap := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.04
	cm.bottom_radius = 0.3
	cm.height = 0.22
	cap.mesh = cm
	cap.material_override = iron
	cap.position.y = 1.09
	lantern.add_child(cap)
	var glass := MeshInstance3D.new()
	var gm := BoxMesh.new()
	gm.size = Vector3(0.4, 0.82, 0.4)
	glass.mesh = gm
	var glow := StandardMaterial3D.new()
	glow.albedo_color = _light_col("lantern", "glass", Color(0.3, 0.18, 0.08))
	glow.emission_enabled = true
	glow.emission = _light_col("lantern", "emission", Color(1.0, 0.62, 0.28))
	glow.emission_energy_multiplier = _light_f("lantern", "emission_energy", 1.5)
	glow.roughness = 0.2
	glass.material_override = glow
	glass.position.y = 0.06 + 0.41   # standing on the base plate (its top is at 0.06)
	lantern.add_child(glass)
	_lantern_light(lantern, Vector3(0.0, 0.5, 0.0))


func _box_books(at: Vector3) -> void:
	var leather := StandardMaterial3D.new()
	leather.roughness = 0.7
	var colors := [Color("4a1e18"), Color("1f2c3a"), Color("3d3020")]
	for i in range(3):
		var book := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(1.1 - i * 0.12, 0.16, 0.8 - i * 0.05)
		book.mesh = bm
		var mat := leather.duplicate() as StandardMaterial3D
		mat.albedo_color = colors[i]
		book.material_override = mat
		book.position = at + Vector3(0.0, 0.08 + i * 0.16, 0.0)
		book.rotation.y = deg_to_rad(8.0 - i * 9.0)
		background.add_child(book)
