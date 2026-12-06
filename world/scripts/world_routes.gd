class_name WorldRoutes
extends Node3D
## Story routes (WorldSecrets) seen from the air: one dashed line per route, following the ground, fading in
## above route_fade_m[0] of altitude. Close to the ground the same routes are walkable path tiles laid by
## WorldCellBuilder in the active cells instead. The streamer only builds this in the DM view, or with the
## revealed routes for players. Nothing about a route is logged.

const HIDDEN_COLOUR := Color(0.95, 0.3, 0.22, 0.9)
const REVEALED_COLOUR := Color(1.0, 0.82, 0.38, 0.95)
const STEP_M := 400.0  ## the line is resampled this often so it follows the terrain

var mat: ShaderMaterial
var fade := Vector2(900.0, 3000.0)
var route_count := 0
var _mesh: MeshInstance3D


## `routes` from WorldSecrets.routes_in_metres(); `tune` is streaming.json "routes".
func setup(data: WorldData, routes: Array, tune: Dictionary = {}) -> void:
	var f: Array = tune.get("line_fade_m", [900.0, 3000.0])
	fade = Vector2(float(f[0]), float(f[1]))
	mat = ShaderMaterial.new()
	mat.shader = load("res://world/shaders/route_line.gdshader") as Shader
	mat.render_priority = 20
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var cols := PackedColorArray()
	for r: Dictionary in routes:
		var xs: PackedFloat64Array = r["xs"]
		var zs: PackedFloat64Array = r["zs"]
		var c := REVEALED_COLOUR if bool(r.get("revealed", false)) else HIDDEN_COLOUR
		var along := 0.0
		var prev := Vector3.ZERO
		var first := true
		for i: int in xs.size() - 1:
			var length := Vector2(xs[i + 1] - xs[i], zs[i + 1] - zs[i]).length()
			var n := maxi(1, ceili(length / STEP_M))
			for k: int in n + (1 if i == xs.size() - 2 else 0):
				var t := float(k) / n
				var x := lerpf(xs[i], xs[i + 1], t)
				var z := lerpf(zs[i], zs[i + 1], t)
				var p := Vector3(x, maxf(data.height_at(x, z), 0.0) + 6.0, z)
				if not first:
					# PRIMITIVE_LINES: one segment per pair
					verts.append(prev)
					uvs.append(Vector2(along, 0.0))
					cols.append(c)
					along += Vector2(p.x - prev.x, p.z - prev.z).length()
					verts.append(p)
					uvs.append(Vector2(along, 0.0))
					cols.append(c)
				prev = p
				first = false
		route_count += 1
	if verts.is_empty():
		return
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = cols
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)
	am.surface_set_material(0, mat)
	_mesh = MeshInstance3D.new()
	_mesh.name = "RouteLines"
	_mesh.mesh = am
	_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mesh.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_mesh.extra_cull_margin = 16384.0
	add_child(_mesh)


## Shows the lines from high up only, with dashes scaled to the altitude.
func update_routes(altitude: float) -> void:
	if _mesh == null:
		return
	var a := smoothstep(fade.x, fade.y, altitude)
	_mesh.visible = a > 0.01
	mat.set_shader_parameter("alpha", a)
	mat.set_shader_parameter("dash_m", maxf(60.0, altitude * 0.04))


func set_origin(ox: float, oz: float) -> void:
	position = Vector3(-ox, 0.0, -oz)
