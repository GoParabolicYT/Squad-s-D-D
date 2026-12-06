class_name WorldStreamer
extends Node3D
## The overland world of Iknoxia, streamed: the one node a game scene adds to show it.
##
## - Terrain LOD and the sea follow the CAMERA (view-only geometry).
## - Content (trees, rocks, settlements, ambient life) follows the PARTIES: a 512 m cell is active only
##   within ~2 km of a focus set with set_focus(). Everything else has no props, no settlements and no AI.
## - Floating origin: everything streamed lives under this node at (world - origin). When the camera strays
##   more than ~2 km from the origin, the origin moves and `origin_shifted` fires; nodes registered with
##   track() are moved for you. World positions are float pairs (64-bit); see WorldData.
##
## Usage:
##   var w := WorldStreamer.new(); add_child(w); w.setup(); w.set_camera($Camera3D)
##   w.set_focus("party", x_m, z_m)   # every time the party moves
##   var p := w.to_local_pos(x_m, z_m)  # where to put a node for a world position (y = ground)

signal origin_shifted(dx: float, dz: float)

const GLOBALS := {
	&"world_view": Vector4(0, 0, 0, 0),
	&"world_wind": Vector4(0.8, 0.6, 1.0, 0.0),
	&"world_origin_tex": Vector4(0, 0, 0, 0),
	&"world_origin_detail": Vector4(0, 0, 0, 0),
}

var data: WorldData
var textures: Dictionary = {}
var terrain: WorldTerrain
var ocean: MeshInstance3D
var ocean_mat: ShaderMaterial
var content: WorldContent
var labels: WorldLabels
var camera: Camera3D
var origin_x := 0.0
var origin_z := 0.0
var rebase_distance := 2000.0
var focuses: Dictionary[String, PackedFloat64Array] = {}
var scout_camera := false  ## DM scouting: also load content around the camera
var dm_view := false  ## shows hidden places and routes (campaign/iknoxia_secrets.json) when the file exists
var secrets: Dictionary = {}  ## that file, parsed (never logged); players' machines don't have it
var routes: Array = []  ## story routes in metres (WorldSecrets.routes_in_metres): all in the DM view, else revealed
var route_lines: WorldRoutes
var _tracked: Array[Node3D] = []
var _wind_t := 0.0


static var _globals_added := false


## Registers the shared shader globals (wind, party camera). Call before any world shader is loaded.
## (The engine's "list globals" call is editor-only, so a static flag remembers it was done.)
static func ensure_globals() -> void:
	if _globals_added:
		return
	_globals_added = true
	for k: StringName in GLOBALS:
		RenderingServer.global_shader_parameter_add(k, RenderingServer.GLOBAL_VAR_TYPE_VEC4, GLOBALS[k])


## Loads the world (or uses `world` if given) and builds terrain, sea and the content manager.
## `secrets_path`: "" finds the DM's campaign file (WorldSecrets.path()), WorldSecrets.NO_FILE reads none (a
## player's screen), anything else is a file (tests use a synthetic fixture).
func setup(world: WorldData = null, with_dm_view: bool = false, secrets_path: String = "") -> bool:
	ensure_globals()
	dm_view = with_dm_view
	data = world
	if data == null:
		data = WorldData.new()
		if not data.load_world():
			push_error("WorldStreamer: %s" % data.error)
			return false
	var o: Dictionary = data.tune.get("origin", {})
	rebase_distance = float(o.get("rebase_distance_m", 2000.0))
	secrets = WorldSecrets.read(secrets_path)
	routes = WorldSecrets.routes_in_metres(WorldSecrets.routes(secrets, data, dm_view), data)
	var c: Dictionary = data.tune.get("content", {})
	scout_camera = bool(c.get("camera_scout_default", false))
	textures = data.make_textures()
	textures["albedo"] = load("res://world/terrain/iknoxia_albedo.jpg") as Texture2D
	terrain = WorldTerrain.new()
	terrain.name = "Terrain"
	add_child(terrain)
	terrain.setup(data, textures)
	_build_ocean()
	content = WorldContent.new()
	content.name = "Content"
	add_child(content)
	content.setup(self)
	labels = WorldLabels.new()
	labels.name = "Labels"
	add_child(labels)
	labels.setup(self)
	route_lines = WorldRoutes.new()
	route_lines.name = "Routes"
	add_child(route_lines)
	route_lines.setup(data, routes, data.tune.get("routes", {}) as Dictionary)
	return true


## Swaps the hidden places and story routes shown (a reveal at the table): `doc` has the secrets file's shape,
## e.g. WorldSecrets.with_reveals() for the DM or WorldSecrets.from_reveals() for a player. Pins, route lines
## and the trodden paths of the cells the changed routes cross are rebuilt; nothing is logged.
func apply_secrets(doc: Dictionary) -> void:
	if doc == secrets:
		return
	var before := routes
	secrets = doc
	routes = WorldSecrets.routes_in_metres(WorldSecrets.routes(secrets, data, dm_view), data)
	labels.refresh_pins()
	if not dm_view:
		content.set_secret_sites(WorldSites.sites_from_doc(doc, data))  # revealed places' 3D sites
	if routes != before:
		route_lines.free()
		route_lines = WorldRoutes.new()
		route_lines.name = "Routes"
		add_child(route_lines)
		route_lines.setup(data, routes, data.tune.get("routes", {}) as Dictionary)
		route_lines.set_origin(origin_x, origin_z)
		var gone: Array = []
		for r: Variant in before:
			if not routes.has(r):
				gone.append(r)
		var added: Array = []
		for r: Variant in routes:
			if not before.has(r):
				added.append(r)
		content.refresh_routes(gone, added)


func set_camera(cam: Camera3D) -> void:
	camera = cam


## A party (or anything that should make the world around it real) is at world metres (x, z).
func set_focus(id: String, x: float, z: float) -> void:
	focuses[id] = PackedFloat64Array([x, z])


func clear_focus(id: String) -> void:
	focuses.erase(id)


## Nodes moved along when the floating origin shifts (party markers, camera rigs).
func track(n: Node3D) -> void:
	if not _tracked.has(n):
		_tracked.append(n)


func untrack(n: Node3D) -> void:
	_tracked.erase(n)


## Scene position for world metres (x, z); y defaults to the ground there.
func to_local_pos(x: float, z: float, y: float = NAN) -> Vector3:
	var yy := y if not is_nan(y) else data.height_at(x, z)
	return Vector3(x - origin_x, yy, z - origin_z)


## World metres [x, y, z] of a scene position.
func to_world(v: Vector3) -> PackedFloat64Array:
	return PackedFloat64Array([float(v.x) + origin_x, float(v.y), float(v.z) + origin_z])


## The camera's world position [x, y, z], or the map centre if there is none.
func camera_world() -> PackedFloat64Array:
	if camera == null:
		return PackedFloat64Array([data.width_m * 0.5, 1000.0, data.depth_m * 0.5])
	return to_world(camera.global_position)


func _process(delta: float) -> void:
	if data == null or camera == null:
		return
	var cp := camera.global_position
	if Vector2(cp.x, cp.z).length() > rebase_distance:
		rebase(float(cp.x), float(cp.z))
		cp = camera.global_position
	var cw := to_world(cp)
	var ground := data.base_at(cw[0], cw[2]) * data.height_scale
	_wind_t += delta
	RenderingServer.global_shader_parameter_set(&"world_view", Vector4(cp.x, cp.y, cp.z, cw[1] - ground))
	var gust := 1.0 + 0.35 * sin(_wind_t * 0.23)
	RenderingServer.global_shader_parameter_set(&"world_wind", Vector4(0.8, 0.6, gust, _wind_t))
	EnvLibrary.set_wind(Vector2(0.8, 0.6), gust)  # the library's trees and plants on the sites sway in step
	terrain.update_view(cw[0], cw[1], cw[2])
	_follow_ocean(cp, maxf(cw[1] - ground, cw[1]))
	content.update_content(delta)
	labels.update_labels(cw[1] - ground)
	route_lines.update_routes(cw[1] - ground)


## Moves the floating origin by (dx, dz) metres: everything streamed and every tracked node shifts back.
func rebase(dx: float, dz: float) -> void:
	origin_x += dx
	origin_z += dz
	var shift := Vector3(dx, 0.0, dz)
	terrain.set_origin(origin_x, origin_z)
	content.set_origin(origin_x, origin_z)
	labels.set_origin(origin_x, origin_z)
	route_lines.set_origin(origin_x, origin_z)
	for n in _tracked:
		if is_instance_valid(n):
			n.global_position -= shift
	if camera and not _tracked.has(camera):
		camera.global_position -= shift
	ocean_mat.set_shader_parameter("origin", Vector4(origin_x, origin_z, fposmod(origin_x, data.tile_m), fposmod(origin_z, data.tile_m)))
	origin_shifted.emit(dx, dz)


## Jumps the origin to world (x, z) at once (teleports): call before moving the camera there.
func recentre(x: float, z: float) -> void:
	rebase(x - origin_x, z - origin_z)


# ------------------------------------------------------------------------------------------------ sea

func _build_ocean() -> void:
	var sea: Dictionary = data.tune.get("ocean", {})
	var rings := int(sea.get("rings", 48))
	var segs := int(sea.get("segments", 96))
	var radius := float(sea.get("radius_m", 60000.0))
	var verts := PackedVector3Array([Vector3.ZERO])
	var idx := PackedInt32Array()
	var r0 := 2.0
	var growth := pow(radius / r0, 1.0 / float(rings - 1))
	for ri in rings:
		var r := r0 * pow(growth, ri)
		for s in segs:
			var a := TAU * s / segs
			verts.append(Vector3(cos(a) * r, 0.0, sin(a) * r))
	for s in segs:
		idx.append_array([0, 1 + (s + 1) % segs, 1 + s])
	for ri in rings - 1:
		var a0 := 1 + ri * segs
		var a1 := 1 + (ri + 1) * segs
		for s in segs:
			var s1 := (s + 1) % segs
			idx.append_array([a0 + s, a0 + s1, a1 + s, a0 + s1, a1 + s1, a1 + s])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_INDEX] = idx
	var normals := PackedVector3Array()
	normals.resize(verts.size())
	normals.fill(Vector3.UP)
	arrays[Mesh.ARRAY_NORMAL] = normals
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	ocean_mat = ShaderMaterial.new()
	ocean_mat.shader = load("res://world/shaders/ocean.gdshader") as Shader
	var hs := Image.create_from_data(data.hw, data.hh, false, Image.FORMAT_RH, data.height_image.get_data())
	ocean_mat.set_shader_parameter("height_smooth", ImageTexture.create_from_image(hs))
	ocean_mat.set_shader_parameter("detail_smooth", textures["detail_smooth"])
	ocean_mat.set_shader_parameter("world_size_m", Vector2(data.width_m, data.depth_m))
	ocean_mat.set_shader_parameter("height_scale", data.height_scale)
	ocean_mat.set_shader_parameter("origin", Vector4(0, 0, 0, 0))
	ocean = MeshInstance3D.new()
	ocean.name = "Sea"
	ocean.mesh = m
	ocean.material_override = ocean_mat
	ocean.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ocean.extra_cull_margin = 16384.0
	add_child(ocean)


func _follow_ocean(cp: Vector3, altitude: float) -> void:
	var s := maxf(1.0, altitude / 400.0)
	ocean.scale = Vector3(s, s, s)
	ocean.position = Vector3(cp.x, 0.0, cp.z)
	ocean_mat.set_shader_parameter("mesh_scale", s)


## Numbers for the debug overlay.
func stats() -> Dictionary:
	var out := {
		"terrain_nodes": terrain.node_count(),
		"terrain_levels": terrain.per_level,
		"terrain_tris": terrain.triangle_estimate(),
		"origin": PackedFloat64Array([origin_x, origin_z]),
		"routes": route_lines.route_count if route_lines else 0,
	}
	out.merge(content.stats())
	return out
