class_name GrassView
extends Node3D
## Tall grass on the board (D2-SYS-23): every terrain area of kind "tall_grass" (or "undergrowth") filled
## with swaying clumps of blades, chest-high on a Medium creature. One MultiMeshInstance3D per area, one
## shared clump mesh, wind in the shader (shaders/grass.gdshader), so a whole meadow is a handful of draw
## calls. The rules side (difficult terrain, obscurement, hiding) is the terrain record's; this is the look.

const SHADER := preload("res://game/table/shaders/grass.gdshader")
const KINDS := ["tall_grass", "undergrowth"]
const BLADES := 9
const PER_M2 := 2.4                  # clumps per square metre at the high tier
const MAX_CLUMPS := 14000            # per map, whatever the size
const HEIGHT_M := Vector2(1.05, 1.5) # clump height range (tall grass: about chest high)

var mpc := 1.524
var areas: Array[MultiMeshInstance3D] = []
var _sig := ""
static var _clump: ArrayMesh
static var _mat: ShaderMaterial


func sync(map: Dictionary, metres_per_cell: float, density: float = 1.0) -> void:
	mpc = metres_per_cell
	var list: Array = []
	var terr := TableData.items(map, "terrain")
	var ids := terr.keys()
	ids.sort()
	for id: Variant in ids:
		var t: Dictionary = terr[id]
		if String(t.get("kind", "")) in KINDS:
			list.append(t)
	var sig := JsonUtil.stringify([list, mpc, density])
	if sig == _sig:
		return
	_sig = sig
	for a in areas:
		a.queue_free()
	areas.clear()
	if list.is_empty():
		return
	var total_m2 := 0.0
	for t: Dictionary in list:
		total_m2 += absf(_area(_poly(t))) * mpc * mpc
	var per_m2 := minf(PER_M2 * density, float(MAX_CLUMPS) / maxf(total_m2, 1.0))
	for t: Dictionary in list:
		var mmi := _field(t, per_m2)
		if mmi != null:
			add_child(mmi)
			areas.append(mmi)


## How many clumps are drawn (for tests and the performance overlay).
func clumps() -> int:
	var n := 0
	for a in areas:
		n += a.multimesh.instance_count
	return n


func _poly(t: Dictionary) -> PackedVector2Array:
	var out := PackedVector2Array()
	for v: Variant in t.get("poly", []):
		out.append(TableModule.point(v))
	return out


static func _area(poly: PackedVector2Array) -> float:
	var a := 0.0
	for i in poly.size():
		var p := poly[i]
		var q := poly[(i + 1) % poly.size()]
		a += p.x * q.y - q.x * p.y
	return a * 0.5


func _field(t: Dictionary, per_m2: float) -> MultiMeshInstance3D:
	var poly := _poly(t)
	if poly.size() < 3:
		return null
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for p in poly:
		lo = lo.min(p)
		hi = hi.max(p)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(String(t.get("id", ""))) & 0x7fffffff
	var box_m2 := (hi.x - lo.x) * (hi.y - lo.y) * mpc * mpc
	var tries := int(box_m2 * per_m2)
	var xfs: Array[Transform3D] = []
	var short := String(t.get("kind", "")) == "undergrowth"
	for i in tries:
		var c := Vector2(rng.randf_range(lo.x, hi.x), rng.randf_range(lo.y, hi.y))
		if not Geometry2D.is_point_in_polygon(c, poly):
			continue
		var h := rng.randf_range(HEIGHT_M.x, HEIGHT_M.y) * (0.55 if short else 1.0)
		var w := rng.randf_range(0.7, 1.15)
		var b := Basis(Vector3.UP, rng.randf() * TAU) * Basis.from_scale(Vector3(w, h, w))
		xfs.append(Transform3D(b, Vector3(c.x * mpc, 0.0, c.y * mpc)))
	if xfs.is_empty():
		return null
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = clump_mesh()
	mm.instance_count = xfs.size()
	for i in xfs.size():
		mm.set_instance_transform(i, xfs[i])
		var k := rng.randf_range(0.82, 1.12)
		mm.set_instance_color(i, Color(k, k * rng.randf_range(0.95, 1.05), k * 0.95))
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Grass_" + String(t.get("id", "")).validate_node_name()
	mmi.multimesh = mm
	mmi.material_override = material()
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mmi


## One clump: BLADES tapered blades leaning out from a common root, 1 m tall (instances scale it).
static func clump_mesh() -> ArrayMesh:
	if _clump != null:
		return _clump
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = 1234
	for i in BLADES:
		var yaw := TAU * float(i) / float(BLADES) + rng.randf_range(-0.3, 0.3)
		var out := Vector3(cos(yaw), 0.0, sin(yaw))
		var side := Vector3(-out.z, 0.0, out.x)
		var base := out * rng.randf_range(0.02, 0.16)
		var lean := out * rng.randf_range(0.12, 0.34)
		var top_h := rng.randf_range(0.7, 1.0)
		var w := rng.randf_range(0.035, 0.06)
		var a := base - side * w
		var b := base + side * w
		var m1 := base + lean * 0.45 + Vector3(0, top_h * 0.55, 0) - side * w * 0.6
		var m2 := base + lean * 0.45 + Vector3(0, top_h * 0.55, 0) + side * w * 0.6
		var tip := base + lean + Vector3(0, top_h, 0)
		var n := side.cross(Vector3.UP).normalized()
		for v: Vector3 in [a, b, m2, a, m2, m1, m1, m2, tip]:
			st.set_normal(n)
			st.set_color(Color.WHITE)
			st.add_vertex(v)
	_clump = st.commit()
	return _clump


static func material() -> ShaderMaterial:
	if _mat == null:
		_mat = ShaderMaterial.new()
		_mat.shader = SHADER
	return _mat
