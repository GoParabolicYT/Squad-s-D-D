class_name OverlandPieces
extends RefCounted
## The overland screen's pieces on the world: the party's banner (a miniature on a bronze base), map pins
## for pings and notes, and the ruler's ground-hugging line. Plain builders; the screen owns what they make.

const PARTY_CLOTH := Color(0.55, 0.08, 0.1)
const PING_DM := Color(0.86, 0.34, 0.29)
const PING_PLAYER := Color(0.5, 0.64, 0.92)
const RULER := Color(0.98, 0.84, 0.42, 0.95)
const TRAIL := Color(0.93, 0.55, 0.3, 0.85)  ## where the party has been


## The party: a little banner on a bronze base, about 2.4 m tall (the screen scales it up as the view zooms out).
static func party_banner(cloth: Color = PARTY_CLOTH) -> Node3D:
	var root := Node3D.new()
	root.name = "PartyBanner"
	var bronze := StandardMaterial3D.new()
	bronze.albedo_color = Color(0.55, 0.38, 0.18)
	bronze.metallic = 0.85
	bronze.roughness = 0.35
	var wood := StandardMaterial3D.new()
	wood.albedo_color = Color(0.3, 0.19, 0.1)
	wood.roughness = 0.8
	var base := CylinderMesh.new()
	base.top_radius = 0.42
	base.bottom_radius = 0.48
	base.height = 0.1
	base.radial_segments = 24
	_part(root, base, bronze, Vector3(0, 0.05, 0))
	var pole := CylinderMesh.new()
	pole.top_radius = 0.025
	pole.bottom_radius = 0.035
	pole.height = 2.3
	pole.radial_segments = 8
	_part(root, pole, wood, Vector3(0, 1.2, 0))
	var knob := SphereMesh.new()
	knob.radius = 0.07
	knob.height = 0.14
	_part(root, knob, bronze, Vector3(0, 2.38, 0))
	var flag := QuadMesh.new()
	flag.size = Vector2(0.95, 0.6)
	flag.center_offset = Vector3(0.475, 0, 0)
	flag.subdivide_width = 8
	flag.subdivide_depth = 2
	var fm := ShaderMaterial.new()
	fm.shader = load("res://world/shaders/flag.gdshader") as Shader
	fm.set_shader_parameter("cloth", cloth)
	_part(root, flag, fm, Vector3(0.03, 1.95, 0))
	var ring := TorusMesh.new()
	ring.inner_radius = 0.55
	ring.outer_radius = 0.62
	ring.rings = 32
	var glow := StandardMaterial3D.new()
	glow.albedo_color = Color(1.0, 0.85, 0.4)
	glow.emission_enabled = true
	glow.emission = Color(1.0, 0.75, 0.3)
	glow.emission_energy_multiplier = 1.5
	var r := _part(root, ring, glow, Vector3(0, 0.03, 0))
	r.scale = Vector3(1, 0.2, 1)
	r.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return root


## A map pin: a glowing spike with a bead on top, and the note (if any) floating above it.
static func pin(colour: Color, note: String = "") -> Node3D:
	var root := Node3D.new()
	root.name = "Pin"
	var glow := StandardMaterial3D.new()
	glow.albedo_color = colour
	glow.emission_enabled = true
	glow.emission = colour
	glow.emission_energy_multiplier = 1.2
	glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var spike := CylinderMesh.new()
	spike.top_radius = 0.06
	spike.bottom_radius = 0.0
	spike.height = 2.2
	spike.radial_segments = 8
	var s := _part(root, spike, glow, Vector3(0, 1.1, 0))
	s.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var bead := SphereMesh.new()
	bead.radius = 0.22
	bead.height = 0.44
	var b := _part(root, bead, glow, Vector3(0, 2.3, 0))
	b.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if not note.is_empty():
		var lb := Label3D.new()
		lb.text = note
		lb.font_size = 26
		lb.outline_size = 8
		lb.modulate = Color(1.0, 0.96, 0.88)
		lb.outline_modulate = Color(0.1, 0.07, 0.05)
		lb.fixed_size = true
		lb.pixel_size = 0.0011
		lb.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		lb.no_depth_test = true
		lb.position = Vector3(0, 2.9, 0)
		lb.width = 320.0
		lb.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		root.add_child(lb)
	return root


static func _part(root: Node3D, mesh: Mesh, mat: Material, at: Vector3) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	m.mesh = mesh
	m.material_override = mat
	m.position = at
	root.add_child(m)
	return m


## The ruler's line through world points (metres), hugging the ground a little above it. Vertices are relative
## to the first point (keeps 32-bit precision), so the caller places the mesh at that point. Dashed, drawn over
## the terrain.
static func ruler_mesh(data: WorldData, xs: PackedFloat64Array, zs: PackedFloat64Array, mat: ShaderMaterial, colour: Color = RULER) -> ArrayMesh:
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var cols := PackedColorArray()
	var along := 0.0
	var prev := Vector3.ZERO
	var first := true
	var total := 0.0
	for i: int in xs.size() - 1:
		total += Vector2(xs[i + 1] - xs[i], zs[i + 1] - zs[i]).length()
	var step := clampf(total / 240.0, 4.0, 2000.0)
	for i: int in xs.size() - 1:
		var length := Vector2(xs[i + 1] - xs[i], zs[i + 1] - zs[i]).length()
		var n := maxi(1, ceili(length / step))
		for k: int in n + (1 if i == xs.size() - 2 else 0):
			var t := float(k) / n
			var x := lerpf(xs[i], xs[i + 1], t)
			var z := lerpf(zs[i], zs[i + 1], t)
			var p := Vector3(x - xs[0], maxf(data.height_at(x, z), 0.0) + 1.5 + step * 0.01, z - zs[0])
			if not first:
				verts.append(prev)
				uvs.append(Vector2(along, 0.0))
				cols.append(colour)
				along += Vector2(p.x - prev.x, p.z - prev.z).length()
				verts.append(p)
				uvs.append(Vector2(along, 0.0))
				cols.append(colour)
			prev = p
			first = false
	var am := ArrayMesh.new()
	if verts.is_empty():
		return am
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = cols
	am.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)
	am.surface_set_material(0, mat)
	return am
