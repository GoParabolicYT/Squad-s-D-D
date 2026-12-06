class_name WorldTerrain
extends Node3D
## The ground as a GPU-displaced chunked-LOD quadtree. View-only geometry: it follows the camera, never
## the party, and holds no gameplay state.
##
## Every node is the same grid mesh (streaming.json grid_quads, 48 x 48) (with a skirt ring pushed down to hide LOD cracks) and the same
## ShaderMaterial; a node differs only in its position and two instance uniforms (its origin in height
## texels, split into integer + fraction so the shader stays precise, and its detail-tile origin). The leaf
## is 128 m (2 m spacing); the root covers the world. A node splits while the camera is closer than
## split_factor x its size (3D distance, altitude included).
##
## Far levels draw a coarser grid (streaming.json "level_grids": quads a side per level, the last entry for
## every level above): a node of level L is at least split_factor x its size away, where the terrain shader
## has already faded the fine octaves out, so its hills keep their shape at a fraction of the triangles.
## Only nodes up to "shadow_levels", or nearer than the sun's shadow reach (`shadow_reach`, which the screen
## keeps equal to the sun's shadow distance), cast sun shadows: the big far nodes' tall bounds would otherwise
## pull them into every cascade.

const SHADER_PATH := "res://world/shaders/terrain.gdshader"

var data: WorldData
var material: ShaderMaterial
var grid_mesh: ArrayMesh
var leaf := 128.0
var levels := 14
var grid := 64
var level_grids := PackedInt32Array()  ## quads a side per level (the last entry for all levels above)
var shadow_levels := 2  ## nodes of this level and finer cast sun shadows...
var shadow_reach := 0.0  ## ...and so do nodes nearer than this (metres; the sun's shadow distance)
var _meshes: Dictionary[int, ArrayMesh] = {}
var _detail_margin := 400.0  ## metres the detail octaves can lift or sink the ground from its base
var tight_levels := 5  ## nodes up to this level get bounds from their own heights (cheap to find; -1 = none)
var split_factor := 2.4
var skirt_fraction := 0.08
var origin_x := 0.0
var origin_z := 0.0
var nodes: Dictionary[Vector3i, MeshInstance3D] = {}
var per_level := PackedInt32Array()
var _pool: Array[MeshInstance3D] = []
var _last := PackedFloat64Array([INF, INF, INF])
var _move_threshold := 8.0


func setup(world: WorldData, textures: Dictionary) -> void:
	data = world
	var t: Dictionary = data.tune.get("terrain", {})
	leaf = float(t.get("leaf_size_m", 128.0))
	levels = int(t.get("levels", 14))
	grid = int(t.get("grid_quads", 64))
	split_factor = float(t.get("split_factor", 2.4))
	skirt_fraction = float(t.get("skirt_fraction", 0.08))
	_move_threshold = float(t.get("update_move_m", 8.0))
	grid_mesh = build_grid_mesh(grid)
	_meshes = {grid: grid_mesh}
	level_grids = PackedInt32Array()
	for g: Variant in t.get("level_grids", [grid]):
		level_grids.append(clampi(int(g), 4, 256))
	if level_grids.is_empty():
		level_grids.append(grid)
	shadow_levels = int(t.get("shadow_levels", levels))
	tight_levels = int(t.get("tight_bounds_levels", 5))
	measure_detail()
	material = ShaderMaterial.new()
	material.shader = load(SHADER_PATH) as Shader
	var c := data.shader_constants()
	for k: String in c:
		material.set_shader_parameter(k, c[k])
	material.set_shader_parameter("height_tex", textures["height"])
	material.set_shader_parameter("shape_tex", textures["shape"])
	material.set_shader_parameter("detail_tex", textures["detail"])
	material.set_shader_parameter("detail_smooth", textures["detail_smooth"])
	material.set_shader_parameter("ground_smooth", textures["ground_smooth"])
	material.set_shader_parameter("shape_smooth", textures["shape_smooth"])
	material.set_shader_parameter("accent_a_tex", textures["accent_a_smooth"])
	material.set_shader_parameter("accent_b_tex", textures["accent_b_smooth"])
	material.set_shader_parameter("tint_tex", textures["tint_smooth"])
	material.set_shader_parameter("albedo_tex", textures["albedo"])
	per_level.resize(levels + 1)


## A unit grid in XZ (0..1) with `n` quads a side, plus a skirt ring: skirt vertices carry y = 1, which the
## shader turns into "this far below the edge".
static func build_grid_mesh(n: int) -> ArrayMesh:
	var verts := PackedVector3Array()
	var idx := PackedInt32Array()
	var row := n + 1
	for z in row:
		for x in row:
			verts.append(Vector3(float(x) / n, 0.0, float(z) / n))
	for z in n:
		for x in n:
			var a := z * row + x
			idx.append_array([a, a + 1, a + row, a + 1, a + row + 1, a + row])
	# skirt: walk the border once, duplicating each edge vertex with y = 1
	var border: Array[int] = []
	for x in n:
		border.append(x)
	for z in n:
		border.append(z * row + n)
	for x in range(n, 0, -1):
		border.append(n * row + x)
	for z in range(n, 0, -1):
		border.append(z * row)
	var first_skirt := verts.size()
	for b in border:
		var v := verts[b]
		verts.append(Vector3(v.x, 1.0, v.z))
	var count := border.size()
	for i in count:
		var a := border[i]
		var b := border[(i + 1) % count]
		var sa := first_skirt + i
		var sb := first_skirt + (i + 1) % count
		idx.append_array([a, sa, b, b, sa, sb])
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
	return m


## Re-selects the visible nodes for a camera at world (x, y, z). Cheap when the camera hasn't moved.
func update_view(cx: float, cy: float, cz: float, force: bool = false) -> void:
	var moved := absf(cx - _last[0]) + absf(cz - _last[2]) + absf(cy - _last[1]) * 0.5
	if not force and moved < maxf(_move_threshold, absf(cy - data.base_at(cx, cz) * data.height_scale) * 0.02):
		return
	_last = PackedFloat64Array([cx, cy, cz])
	var want: Dictionary[Vector3i, float] = {}
	_select(levels, 0, 0, cx, cy, cz, want)
	for key: Vector3i in nodes.keys():
		if not want.has(key):
			var mi: MeshInstance3D = nodes[key]
			nodes.erase(key)
			mi.visible = false
			_pool.append(mi)
	per_level.fill(0)
	for key: Vector3i in want:
		per_level[key.x] += 1
		if not nodes.has(key):
			nodes[key] = _make_node(key)
		var casts := key.x <= shadow_levels or want[key] < shadow_reach
		var mode := GeometryInstance3D.SHADOW_CASTING_SETTING_ON if casts else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if nodes[key].cast_shadow != mode:
			nodes[key].cast_shadow = mode


func _select(level: int, ix: int, iz: int, cx: float, cy: float, cz: float, out: Dictionary[Vector3i, float]) -> void:
	var size := leaf * float(1 << level)
	var x0 := ix * size
	var z0 := iz * size
	if x0 >= data.width_m or z0 >= data.depth_m:
		return
	var nx := clampf(cx, x0, x0 + size)
	var nz := clampf(cz, z0, z0 + size)
	var ground := data.base_at(nx, nz) * data.height_scale
	var dy := cy - ground
	var d := sqrt((cx - nx) * (cx - nx) + (cz - nz) * (cz - nz) + dy * dy)
	if level > 0 and d < split_factor * size:
		for j in 2:
			for i in 2:
				_select(level - 1, ix * 2 + i, iz * 2 + j, cx, cy, cz, out)
	else:
		out[Vector3i(level, ix, iz)] = d


## Quads a side of a node of `level`.
func grid_for(level: int) -> int:
	if level_grids.is_empty():
		return grid
	return level_grids[mini(level, level_grids.size() - 1)]


func _mesh_for(level: int) -> ArrayMesh:
	var n := grid_for(level)
	if not _meshes.has(n):
		_meshes[n] = build_grid_mesh(n)
	return _meshes[n]


func _make_node(key: Vector3i) -> MeshInstance3D:
	var mi: MeshInstance3D
	if _pool.is_empty():
		mi = MeshInstance3D.new()
		mi.material_override = material
		add_child(mi)
	else:
		mi = _pool.pop_back()
		mi.visible = true
	mi.mesh = _mesh_for(key.x)
	var size := leaf * float(1 << key.x)
	var x0 := key.y * size
	var z0 := key.z * size
	var tx := x0 / data.h_texel
	var tz := z0 / data.h_texel
	var ix := floorf(tx)
	var iz := floorf(tz)
	mi.set_instance_shader_parameter("node_a", Vector4(ix, iz, tx - ix, tz - iz))
	mi.set_instance_shader_parameter("node_b", Vector4(fposmod(x0, data.tile_m), fposmod(z0, data.tile_m), size, size * skirt_fraction))
	mi.custom_aabb = node_bounds(key)
	mi.position = Vector3(x0 - origin_x, 0.0, z0 - origin_z)
	mi.set_meta("wx", x0)
	mi.set_meta("wz", z0)
	return mi


## How far the detail octaves can move the ground from its base (metres, with room to spare).
func measure_detail() -> void:
	var amp := 0.0
	for i: int in mini(data.d_flat.size(), data.d_rug.size()):
		amp += maxf(absf(data.d_flat[i]), absf(data.d_rug[i]))
	_detail_margin = amp * 1.2 + 10.0


## A node's bounds (relative to its corner): for the smaller nodes, from the base heights under it (the base is
## a cubic B-spline, so it never leaves the range of the texels around it) plus what the detail octaves can
## add and the skirt, so shadow cascades and the camera cull them tightly; the big far nodes keep a bound that
## holds anything the world has.
func node_bounds(key: Vector3i) -> AABB:
	var size := leaf * float(1 << key.x)
	var skirt := size * skirt_fraction
	if key.x > tight_levels or data.heights.is_empty():
		return AABB(Vector3(0, -700.0 - skirt, 0), Vector3(size, 4500.0 + skirt, size))
	var x0 := key.y * size
	var z0 := key.z * size
	var ix0 := clampi(floori(x0 / data.h_texel - 0.5) - 1, 0, data.hw - 1)
	var ix1 := clampi(floori((x0 + size) / data.h_texel - 0.5) + 2, 0, data.hw - 1)
	var iz0 := clampi(floori(z0 / data.h_texel - 0.5) - 1, 0, data.hh - 1)
	var iz1 := clampi(floori((z0 + size) / data.h_texel - 0.5) + 2, 0, data.hh - 1)
	var lo := INF
	var hi := -INF
	for iz: int in range(iz0, iz1 + 1):
		var row := iz * data.hw
		for ix: int in range(ix0, ix1 + 1):
			var h: float = data.heights[row + ix]
			lo = minf(lo, h)
			hi = maxf(hi, h)
	lo = lo * data.height_scale - _detail_margin - skirt
	hi = hi * data.height_scale + _detail_margin
	return AABB(Vector3(0, lo, 0), Vector3(size, hi - lo, size))


## Moves every node for a new floating origin (world metres of the scene's 0,0).
func set_origin(ox: float, oz: float) -> void:
	origin_x = ox
	origin_z = oz
	for key: Vector3i in nodes:
		var mi: MeshInstance3D = nodes[key]
		mi.position = Vector3(float(mi.get_meta("wx")) - ox, 0.0, float(mi.get_meta("wz")) - oz)


func node_count() -> int:
	return nodes.size()


func triangle_estimate() -> int:
	var total := 0
	for key: Vector3i in nodes:
		var n := grid_for(key.x)
		total += n * n * 2 + n * 8
	return total
