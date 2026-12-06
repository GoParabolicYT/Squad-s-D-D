class_name WorldGrass
extends MultiMeshInstance3D
## Grass, wildflowers and reeds near the camera, entirely on the GPU (world/shaders/grass.gdshader): one
## MultiMesh of crossed quads on a 1 m grid, snapped to whole metres of the world so clumps never swim. Each
## clump finds its own ground with the terrain's height function and decides from the maps what it is.
## Shown only when the camera is near a party (or DM scouting), like the rest of the content.

var streamer: WorldStreamer
var radius := 90.0
var _origin_x := 0.0
var _origin_z := 0.0


func setup(s: WorldStreamer) -> void:
	streamer = s
	var data := s.data
	radius = float((data.tune.get("vegetation", {}) as Dictionary).get("grass_radius_m", 90.0))
	var mat := ShaderMaterial.new()
	mat.shader = load("res://world/shaders/grass.gdshader") as Shader
	var c := data.shader_constants()
	for k: String in c:
		if k in ["h_texel", "height_scale", "hsize", "map_size", "periods", "offs_x", "offs_z", "amp_flat", "amp_rug", "ridge_mix", "fade0", "fade1", "coast"]:
			mat.set_shader_parameter(k, c[k])
	var t := s.textures
	mat.set_shader_parameter("height_tex", t["height"])
	mat.set_shader_parameter("shape_tex", t["shape"])
	mat.set_shader_parameter("detail_tex", t["detail"])
	mat.set_shader_parameter("ground_smooth", t["ground_smooth"])
	mat.set_shader_parameter("shape_smooth", t["shape_smooth"])
	mat.set_shader_parameter("accent_a_tex", t["accent_a_smooth"])
	mat.set_shader_parameter("accent_b_tex", t["accent_b_smooth"])
	mat.set_shader_parameter("tint_tex", t["tint_smooth"])
	mat.set_shader_parameter("radius", radius)
	var quad := QuadMesh.new()
	quad.size = Vector2(1, 1)
	quad.center_offset = Vector3(0, 0.5, 0)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.append_from(quad, 0, Transform3D.IDENTITY)
	st.append_from(quad, 0, Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3.ZERO))
	var clump := st.commit()
	var n := int(radius) * 2
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = clump
	mm.instance_count = n * n
	var buf := PackedFloat32Array()
	buf.resize(n * n * 12)
	var i := 0
	for z in n:
		for x in n:
			var o := i * 12
			buf[o] = 1.0
			buf[o + 3] = float(x - n / 2)
			buf[o + 5] = 1.0
			buf[o + 10] = 1.0
			buf[o + 11] = float(z - n / 2)
			i += 1
	mm.buffer = buf
	multimesh = mm
	material_override = mat
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	custom_aabb = AABB(Vector3(-radius - 4.0, -1000.0, -radius - 4.0), Vector3(radius * 2.0 + 8.0, 6000.0, radius * 2.0 + 8.0))
	_push_origin(0.0, 0.0)


## Follows the camera at world `cw` ([x, y, z]); hidden when no party is near or the camera is high.
func follow(cw: PackedFloat64Array, near_focus: bool) -> void:
	var ground := streamer.data.base_at(cw[0], cw[2]) * streamer.data.height_scale
	visible = near_focus and cw[1] - ground < radius * 2.5
	if not visible:
		return
	var sx := floorf(cw[0])
	var sz := floorf(cw[2])
	position = Vector3(sx - _origin_x, 0.0, sz - _origin_z)


func set_origin(ox: float, oz: float) -> void:
	_push_origin(ox, oz)


func _push_origin(ox: float, oz: float) -> void:
	_origin_x = ox
	_origin_z = oz
	var data := streamer.data
	var tx := ox / data.h_texel
	var tz := oz / data.h_texel
	RenderingServer.global_shader_parameter_set(&"world_origin_tex", Vector4(floorf(tx), floorf(tz), tx - floorf(tx), tz - floorf(tz)))
	RenderingServer.global_shader_parameter_set(&"world_origin_detail", Vector4(fposmod(ox, data.tile_m), fposmod(oz, data.tile_m), 0.0, 0.0))
