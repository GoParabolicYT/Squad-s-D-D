class_name WorldContent
extends Node3D
## Content tiers: what exists around the parties. A 512 m cell is ACTIVE within ~2 km of any focus
## (WorldStreamer.set_focus); a site (settlement, landmark) is active when a focus is within its radius plus
## that distance. Everything else has nothing loaded: no props, no settlements, no ambient life.
##
## Cells and sites are built on WorkerThreadPool threads as plain data (WorldCellBuilder, WorldSites) and
## applied here on the main thread, a few MultiMeshes at a time, within apply_budget_ms per frame. A cell
## that falls out of range (keep_radius_m, a little wider, so walking back and forth doesn't thrash) is freed
## with everything in it, including its villagers, birds and fires.

var streamer: WorldStreamer
var data: WorldData
var styles: Dictionary = {}
var grass: WorldGrass
var cell_size := 512.0
var sub_size := 128.0
var kinds: Dictionary = {}  ## WorldCellBuilder.kind_specs(): ranges, shadows, sub-cells per kind
var active_r := 2000.0
var keep_r := 2400.0
var budget_ms := 2.0
var max_inflight := 6
var hlod_m := 720.0  ## far trees draw whole cells beyond this (streaming.json content.hlod_m; 0 = off). At least
## the near range plus a cell's and a sub-cell's half diagonal, so near trees and a whole-cell parent never overlap.
var shadow_proxy := true  ## near trees cast their sun shadow from the far LOD's mesh (content.tree_shadow_proxy)
var cells: Dictionary[Vector2i, Dictionary] = {}
var sites: Dictionary[String, Dictionary] = {}
var secrets: Array[Dictionary] = []  ## campaign sites (campaign/iknoxia_props.json): all for the DM, revealed ones for players; never logged
var _secret_clear: Array = []  ## [x, z, r] of those sites: no trees or rocks grow there
var _apply_queue: Array[Callable] = []
var _apply_labels := PackedStringArray()  # what each queued job is, for the hitch report
var _inflight := 0
var _mutex := Mutex.new()
var _results: Dictionary = {}  # key (Vector2i or String) -> result, filled by workers
var _tasks: Dictionary = {}  # key -> WorkerThreadPool task id, while in flight
var _hitches := PackedFloat64Array()
var _hitch_labels := PackedStringArray()
var _build_ms := PackedFloat64Array()
var _origin_x := 0.0
var _origin_z := 0.0
## Solid props for the camera (top_at): kind -> [centre x, y, z, half width, top] of its mesh, filled on the
## main thread at setup and only read by the workers.
var _solid_spec: Dictionary[String, PackedFloat32Array] = {}

const SOLID_BUCKET_M := 16.0
const SOLID_MARGIN_M := 2.0  ## every prop is filed this much wider, so a query may pad up to it
const SOLID_CELL_KINDS := ["broadleaf", "pine", "willow", "dead_tree", "spiky_dead", "boulder", "basalt", "crystal"]
const SOLID_SITE_KINDS := ["box", "cyl", "hex", "cone", "spire", "pyr", "prism", "sphere", "dome", "tent", "arch", "hull", "crystal", "crystal_single", "boulder", "broadleaf", "pine"]


func setup(s: WorldStreamer) -> void:
	streamer = s
	data = s.data
	var c: Dictionary = data.tune.get("content", {})
	cell_size = float(c.get("cell_size_m", 512.0))
	sub_size = float(c.get("sub_cell_m", 128.0))
	kinds = WorldCellBuilder.kind_specs(data)
	active_r = float(c.get("active_radius_m", 2000.0))
	keep_r = float(c.get("keep_radius_m", 2400.0))
	budget_ms = float(c.get("apply_budget_ms", 2.0))
	max_inflight = int(c.get("max_builds_in_flight", 6))
	hlod_m = float(c.get("hlod_m", 720.0))
	shadow_proxy = bool(c.get("tree_shadow_proxy", true))
	styles = WorldCellBuilder.parse_styles(data)
	# warm the mesh and material caches on the main thread (workers only produce numbers)
	for kind: String in WorldCellBuilder.KINDS:
		WorldMeshes.get_mesh(kind)
	for kind: String in WorldSites.MESH_KINDS:
		WorldMeshes.get_mesh(kind)
	WorldLife.figure_mesh()
	WorldSites.prepare_env()
	# compile every shared material now, while loading, not when the first rock or crystal streams in
	for kind: String in WorldCellBuilder.KINDS:
		WorldMeshes.material_for(kind)
	for kind: String in WorldSites.MESH_KINDS + ["sail", "flagq", "ribbon", "ring"]:
		WorldMeshes.material_for(kind)
	WorldMeshes.material("figure")
	WorldMeshes.compile_materials()
	for kind: String in SOLID_CELL_KINDS + SOLID_SITE_KINDS:
		var box := WorldMeshes.get_mesh(kind).get_aabb()
		var mid := box.get_center()
		_solid_spec[kind] = PackedFloat32Array([mid.x, mid.y, mid.z, maxf(box.size.x, box.size.z) * 0.5, box.end.y, box.size.x * 0.5, box.size.z * 0.5])
	WorldSites.warm_particles()
	WorldLife.warm()
	grass = WorldGrass.new()
	grass.name = "Grass"
	add_child(grass)
	grass.setup(s)
	if s.dm_view:
		set_secret_sites(WorldSites.load_campaign_props(data))


## Swaps the campaign sites (a player's screen gets one when its place is revealed). Sites that changed or went
## are taken down, and the cells around them rebuilt so the woods make room (or grow back).
func set_secret_sites(list: Array[Dictionary]) -> void:
	var before := {}
	for s in secrets:
		before[String(s.get("id", ""))] = s
	var after := {}
	for s in list:
		after[String(s.get("id", ""))] = s
	var touched: Array[Rect2] = []
	for id: String in before:
		if not after.has(id) or JSON.stringify(after[id]) != JSON.stringify(before[id]):
			touched.append(_site_rect(before[id] as Dictionary))
			if sites.has(id):
				var st: Dictionary = sites[id]
				var n: Variant = st.get("node")
				if n is Node:
					(n as Node).queue_free()
				st["status"] = "dropped"
				sites.erase(id)
	for id: String in after:
		if not before.has(id) or JSON.stringify(after[id]) != JSON.stringify(before[id]):
			touched.append(_site_rect(after[id] as Dictionary))
	secrets = list
	var clear: Array = []
	for s in list:
		clear.append([float(s.get("clear_x", s["x"])), float(s.get("clear_z", s["z"])), float(s.get("clear_m", s.get("radius_m", 120.0)))])
	_secret_clear = clear
	for k: Vector2i in cells.keys():
		var cell := Rect2(k.x * cell_size, k.y * cell_size, cell_size, cell_size)
		for rect in touched:
			if cell.intersects(rect):
				_drop_cell(k)
				break


static func _site_rect(s: Dictionary) -> Rect2:
	var r := maxf(float(s.get("clear_m", 0.0)), float(s.get("radius_m", 120.0))) + 30.0
	var cx := float(s.get("clear_x", s["x"]))
	var cz := float(s.get("clear_z", s["z"]))
	return Rect2(cx - r, cz - r, r * 2.0, r * 2.0).merge(Rect2(float(s["x"]) - r, float(s["z"]) - r, r * 2.0, r * 2.0))


## World-space foci: every party, plus the camera when DM scouting is on.
func _foci() -> Array[PackedFloat64Array]:
	var out: Array[PackedFloat64Array] = []
	for id: String in streamer.focuses:
		out.append(streamer.focuses[id])
	if streamer.scout_camera and streamer.camera:
		var cw := streamer.camera_world()
		out.append(PackedFloat64Array([cw[0], cw[2]]))
	return out


func update_content(_delta: float) -> void:
	var foci := _foci()
	_update_cells(foci)
	_update_sites(foci)
	_collect()
	_apply(Time.get_ticks_usec())
	var cw := streamer.camera_world()
	var near_focus := false
	for f in foci:
		if Vector2(cw[0] - f[0], cw[2] - f[1]).length() < active_r:
			near_focus = true
	grass.follow(cw, near_focus)


# ------------------------------------------------------------------------------------------------ cells

## The cells within `radius` of world (x, z).
func cells_around(x: float, z: float, radius: float) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var c0 := floori((x - radius) / cell_size)
	var c1 := floori((x + radius) / cell_size)
	var r0 := floori((z - radius) / cell_size)
	var r1 := floori((z + radius) / cell_size)
	for cz in range(r0, r1 + 1):
		for cx in range(c0, c1 + 1):
			var nx := clampf(x, cx * cell_size, (cx + 1) * cell_size)
			var nz := clampf(z, cz * cell_size, (cz + 1) * cell_size)
			if Vector2(x - nx, z - nz).length() <= radius and cx >= 0 and cz >= 0 and cx * cell_size < data.width_m and cz * cell_size < data.depth_m:
				out.append(Vector2i(cx, cz))
	return out


func _update_cells(foci: Array[PackedFloat64Array]) -> void:
	var want: Dictionary[Vector2i, float] = {}
	var keep: Dictionary[Vector2i, bool] = {}
	for f in foci:
		for k in cells_around(f[0], f[1], active_r):
			var d := Vector2((k.x + 0.5) * cell_size - f[0], (k.y + 0.5) * cell_size - f[1]).length()
			want[k] = minf(float(want.get(k, INF)), d)
		for k in cells_around(f[0], f[1], keep_r):
			keep[k] = true
	for k: Vector2i in cells.keys():
		if not keep.has(k):
			_drop_cell(k)
	var queue: Array[Vector2i] = []
	for k: Vector2i in want:
		if not cells.has(k) and not _tasks.has(k):
			queue.append(k)
	queue.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return want[a] < want[b])
	for k in queue:
		if _inflight >= max_inflight:
			break
		cells[k] = {"status": "building", "node": null}
		_inflight += 1
		_tasks[k] = WorkerThreadPool.add_task(_task_cell.bind(k), false, "world cell")


func _task_cell(k: Vector2i) -> void:
	var r := WorldCellBuilder.build(data, styles, k.x, k.y, streamer.routes, _secret_clear)
	r["solid"] = _solids(r, SOLID_CELL_KINDS)
	if hlod_m > 0.0:
		r["hlod"] = WorldCellBuilder.merge_subcells(r["batches"] as Dictionary, WorldCellBuilder.HLOD_KINDS, cell_size, sub_size)
	_mutex.lock()
	_results[k] = r
	_mutex.unlock()


func _drop_cell(k: Vector2i) -> void:
	var c: Dictionary = cells[k]
	var n: Variant = c.get("node")
	if n is Node:
		(n as Node).queue_free()
	c["status"] = "dropped"
	cells.erase(k)


# ------------------------------------------------------------------------------------------------ sites

func _all_sites() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	out.append_array(data.sites)
	out.append_array(secrets)
	return out


func _update_sites(foci: Array[PackedFloat64Array]) -> void:
	for s in _all_sites():
		var id := String(s.get("id", ""))
		var r := float(s.get("radius_m", 100.0))
		var best := INF
		for f in foci:
			best = minf(best, Vector2(float(s["x"]) - f[0], float(s["z"]) - f[1]).length() - r)
		var live := sites.has(id)
		if best < active_r and not live and _inflight < max_inflight and not _tasks.has(id):
			sites[id] = {"status": "building", "node": null}
			_inflight += 1
			_tasks[id] = WorkerThreadPool.add_task(_task_site.bind(s), false, "world site")
		elif best > keep_r and live:
			var st: Dictionary = sites[id]
			var n: Variant = st.get("node")
			if n is Node:
				(n as Node).queue_free()
			st["status"] = "dropped"
			sites.erase(id)


func _task_site(s: Dictionary) -> void:
	var r := WorldSites.build(data, styles, s)
	r["solid"] = _solids(r, SOLID_SITE_KINDS)
	_mutex.lock()
	_results[String(s.get("id", ""))] = r
	_mutex.unlock()


# ------------------------------------------------------------------------------------------------ apply

func _collect() -> void:
	_mutex.lock()
	var ready := _results.duplicate()
	_results.clear()
	_mutex.unlock()
	for key: Variant in ready:
		_inflight -= 1
		WorkerThreadPool.wait_for_task_completion(int(_tasks[key]))
		_tasks.erase(key)
		var r: Dictionary = ready[key]
		if key is Vector2i:
			var k: Vector2i = key
			if not cells.has(k) or String(cells[k].get("status")) != "building":
				continue
			cells[k]["status"] = "applying"
			cells[k]["solid"] = r.get("solid", {})
			_build_ms.append(float(r.get("ms", 0.0)))
			_queue_apply(cells[k], r, "Cell_%d_%d" % [k.x, k.y], kinds)
		else:
			var id := String(key)
			if not sites.has(id) or String(sites[id].get("status")) != "building":
				continue
			sites[id]["status"] = "applying"
			sites[id]["solid"] = r.get("solid", {})
			_build_ms.append(float(r.get("ms", 0.0)))
			_queue_apply(sites[id], r, "Site_" + id, WorldSites.SITE_KINDS)


## Splits a result into small main-thread jobs: the root, one MultiMesh per kind, the effects, the life.
func _queue_apply(state: Dictionary, r: Dictionary, node_name: String, kinds: Dictionary) -> void:
	var root := Node3D.new()
	root.name = node_name
	root.set_meta("wx", float(r["x"]))
	root.set_meta("wz", float(r["z"]))
	state["node"] = root
	_apply_labels.append(node_name + " root")
	_apply_queue.append(func() -> void:
		if String(state.get("status")) == "dropped":
			root.free()
			return
		add_child(root)
		root.position = Vector3(float(r["x"]) - _origin_x, 0.0, float(r["z"]) - _origin_z))
	var batches: Dictionary = r.get("batches", {})
	var offsets: Dictionary = r.get("offsets", {})  # site tiles carry their own centres
	# HLOD: a far kind's whole-cell batch draws while the camera is over hlod_m from it; nearer it hides and its
	# sub-cell pieces (which defer to it as their visibility parent) take over. Parents first.
	var hlod: Dictionary = r.get("hlod", {})
	var parents := {}
	for kind: String in hlod:
		var hbuf: PackedFloat32Array = hlod[kind]
		if hbuf.is_empty():
			continue
		var hspec: Dictionary = (kinds.get(kind, {}) as Dictionary).duplicate()
		var hr: Array = hspec.get("range", [0.0, 5000.0])
		hspec["range"] = [maxf(hlod_m, float(hr[0])), float(hr[1])]
		hspec["fade"] = false
		_apply_labels.append("%s %s cell (%d)" % [node_name, kind, hbuf.size() / 16])
		_apply_queue.append(func() -> void:
			if String(state.get("status")) == "dropped":
				return
			parents[kind] = _add_multimesh(root, kind, hbuf, hspec, Vector3.ZERO, kind + "_cell"))
	for key: String in batches:
		var buf: PackedFloat32Array = batches[key]
		if buf.is_empty():
			continue
		var kind := key.get_slice("#", 0)
		var offset := Vector3.ZERO
		if offsets.has(key):
			offset = offsets[key]
		else:
			offset = WorldCellBuilder.sub_offset(key, cell_size, sub_size)
		var spec: Dictionary = kinds.get(kind, {})
		var child := hlod.has(kind) and key.contains("#")
		if child:
			spec = spec.duplicate()
			spec["range"] = [float((spec.get("range", [0.0, 5000.0]) as Array)[0]), 0.0]
			spec["fade"] = false
		# a near tree's sun shadow comes from its far LOD's low mesh (same instances): the canopy's shadow keeps
		# its shape at a tenth of the triangles in every cascade
		var proxy := ""
		if shadow_proxy and WorldCellBuilder.FAR_OF.has(kind) and bool(spec.get("shadow", true)):
			proxy = String(WorldCellBuilder.FAR_OF[kind])
			spec = spec.duplicate()
			spec["shadow"] = false
		_apply_labels.append("%s %s (%d)" % [node_name, key, buf.size() / 16])
		_apply_queue.append(func() -> void:
			if String(state.get("status")) == "dropped":
				return
			var mmi := _add_multimesh(root, kind, buf, spec, offset, key)
			if child and parents.get(kind) is MultiMeshInstance3D:
				mmi.visibility_parent = mmi.get_path_to(parents[kind] as Node)
			if not proxy.is_empty():
				var sh := _add_multimesh(root, proxy, buf, spec, offset, key + "_shadow")
				sh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY)
	if r.has("env"):
		_apply_labels.append(node_name + " env")
		_apply_queue.append(func() -> void:
			if String(state.get("status")) == "dropped":
				return
			WorldSites.apply_env(root, r))
	if r.has("fx") or r.has("life"):
		# effects a few at a time (particles and lights are slow to create), then flags and life
		var fx: Array = r.get("fx", [])
		var fx_state := {}
		for i: int in range(0, fx.size(), WorldSites.FX_PER_JOB):
			var chunk := fx.slice(i, i + WorldSites.FX_PER_JOB)
			_apply_labels.append("%s fx %d" % [node_name, i])
			_apply_queue.append(func() -> void:
				if String(state.get("status")) == "dropped":
					return
				WorldSites.apply_fx(root, chunk, fx_state))
		_apply_labels.append(node_name + " life")
		_apply_queue.append(func() -> void:
			if String(state.get("status")) == "dropped":
				return
			WorldSites.finish_extras(root, r, streamer, fx_state))
	_apply_labels.append(node_name + " done")
	_apply_queue.append(func() -> void:
		if String(state.get("status")) != "dropped":
			state["status"] = "live")


func _add_multimesh(root: Node3D, kind: String, buf: PackedFloat32Array, spec: Dictionary, offset: Vector3, node_name: String) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = WorldMeshes.get_mesh(kind)
	mm.instance_count = buf.size() / 16
	mm.buffer = buf
	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name.replace("#", "_")
	mmi.multimesh = mm
	mmi.position = offset
	var mat := WorldMeshes.material_for(kind)
	if mat:
		mmi.material_override = mat
	var rng: Array = spec.get("range", [0.0, 5000.0])
	mmi.visibility_range_begin = float(rng[0])
	mmi.visibility_range_end = float(rng[1])
	mmi.visibility_range_begin_margin = 20.0 if float(rng[0]) > 0.0 else 0.0
	mmi.visibility_range_end_margin = 20.0 if float(rng[1]) > 0.0 else 0.0
	mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF if bool(spec.get("fade", true)) else GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
	if not bool(spec.get("shadow", true)):
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mmi)
	return mmi


func _apply(t0: int) -> void:
	var limit := int(budget_ms * 1000.0)
	while not _apply_queue.is_empty():
		var start := Time.get_ticks_usec()
		var job: Callable = _apply_queue.pop_front()
		var label := _apply_labels[0]
		_apply_labels.remove_at(0)
		job.call()
		var spent := Time.get_ticks_usec() - start
		if spent > 1000:
			_hitches.append(float(spent) / 1000.0)
			_hitch_labels.append(label)
		if Time.get_ticks_usec() - t0 > limit:
			break


## True when nothing is building or waiting to be applied.
func is_idle() -> bool:
	return _tasks.is_empty() and _apply_queue.is_empty()


## Waits for every worker task (call before freeing the world, so no thread outlives it).
func finish_tasks() -> void:
	for key: Variant in _tasks:
		WorkerThreadPool.wait_for_task_completion(int(_tasks[key]))
	_tasks.clear()
	_results.clear()
	_inflight = 0


func _exit_tree() -> void:
	finish_tasks()


# ------------------------------------------------------------------------------------------------ solids

## The trees, rocks and buildings of a built cell or site as a spatial hash for top_at(): world bucket ->
## [centre x, centre z, radius, top y, ...] in world metres. Worker thread: reads only `_solid_spec`.
func _solids(r: Dictionary, solid_kinds: Array) -> Dictionary:
	var out := {}
	var rx := float(r["x"])
	var rz := float(r["z"])
	var offsets: Dictionary = r.get("offsets", {})
	var batches: Dictionary = r.get("batches", {})
	for key: String in batches:
		var kind := key.get_slice("#", 0)
		if not solid_kinds.has(kind) or not _solid_spec.has(kind):
			continue
		var spec: PackedFloat32Array = _solid_spec[kind]
		var off: Vector3 = offsets[key] if offsets.has(key) else WorldCellBuilder.sub_offset(key, cell_size, sub_size)
		var buf: PackedFloat32Array = batches[key]
		for i: int in range(0, buf.size(), 16):
			# basis columns (x, y, z) and origin, as WorldCellBuilder packs them
			var ox := rx + off.x + buf[i + 3]
			var oy := off.y + buf[i + 7]
			var oz := rz + off.z + buf[i + 11]
			var cx := ox + buf[i] * spec[0] + buf[i + 1] * spec[1] + buf[i + 2] * spec[2]
			var cz := oz + buf[i + 8] * spec[0] + buf[i + 9] * spec[1] + buf[i + 10] * spec[2]
			var half_x := Vector2(buf[i], buf[i + 8]).length() * spec[5]
			var half_z := Vector2(buf[i + 2], buf[i + 10]).length() * spec[6]
			var radius := Vector2(half_x, half_z).length()
			# the highest corner of the mesh's box: each basis column adds its largest contribution
			var top := oy + buf[i + 5] * spec[4]
			top += absf(buf[i + 4]) * spec[5] + absf(buf[i + 6]) * spec[6]
			_file_solid(out, cx, cz, radius, top)
	return out


static func _file_solid(out: Dictionary, x: float, z: float, radius: float, top: float) -> void:
	var r := radius + SOLID_MARGIN_M
	for bz: int in range(floori((z - r) / SOLID_BUCKET_M), floori((z + r) / SOLID_BUCKET_M) + 1):
		for bx: int in range(floori((x - r) / SOLID_BUCKET_M), floori((x + r) / SOLID_BUCKET_M) + 1):
			var b := Vector2i(bx, bz)
			if not out.has(b):
				out[b] = PackedFloat32Array()
			var list: PackedFloat32Array = out[b]
			list.append_array([x, z, radius, top])
			out[b] = list


## The highest top (world y) of a tree, rock or building within `pad` metres (up to SOLID_MARGIN_M) of world
## (x, z), or -INF where there is none. Cameras use it to stay out of props.
func top_at(x: float, z: float, pad: float = 1.0) -> float:
	var b := Vector2i(floori(x / SOLID_BUCKET_M), floori(z / SOLID_BUCKET_M))
	var best := -INF
	var k := Vector2i(floori(x / cell_size), floori(z / cell_size))
	for dz: int in range(-1, 2):
		for dx: int in range(-1, 2):
			var c: Variant = cells.get(k + Vector2i(dx, dz))
			if c is Dictionary:
				best = maxf(best, _top_in((c as Dictionary).get("solid", {}) as Dictionary, b, x, z, pad))
	for id: String in sites:
		best = maxf(best, _top_in(sites[id].get("solid", {}) as Dictionary, b, x, z, pad))
	return best


static func _top_in(solid: Dictionary, b: Vector2i, x: float, z: float, pad: float) -> float:
	var best := -INF
	if not solid.has(b):
		return best
	var list: PackedFloat32Array = solid[b]
	for i: int in range(0, list.size(), 4):
		var r := list[i + 2] + pad
		if Vector2(list[i] - x, list[i + 1] - z).length_squared() <= r * r:
			best = maxf(best, list[i + 3])
	return best


## Rebuilds the cells a changed set of story routes passes through (paths are laid when a cell is built).
func refresh_routes(before: Array, after: Array) -> void:
	var boxes: Array[Rect2] = []
	for list: Array in [before, after]:
		for r: Variant in list:
			if not (r is Dictionary):
				continue
			var xs: PackedFloat64Array = (r as Dictionary).get("xs", PackedFloat64Array())
			var zs: PackedFloat64Array = (r as Dictionary).get("zs", PackedFloat64Array())
			for i: int in xs.size() - 1:
				var a := Vector2(xs[i], zs[i])
				var rect := Rect2(a, Vector2.ZERO).expand(Vector2(xs[i + 1], zs[i + 1])).grow(8.0)
				boxes.append(rect)
	if boxes.is_empty():
		return
	for k: Vector2i in cells.keys():
		var cell := Rect2(k.x * cell_size, k.y * cell_size, cell_size, cell_size)
		for rect in boxes:
			if cell.intersects(rect):
				_drop_cell(k)
				break


func set_origin(ox: float, oz: float) -> void:
	_origin_x = ox
	_origin_z = oz
	for c: Node in get_children():
		if c is Node3D and c.has_meta("wx"):
			(c as Node3D).position = Vector3(float(c.get_meta("wx")) - ox, 0.0, float(c.get_meta("wz")) - oz)
	grass.set_origin(ox, oz)


func stats() -> Dictionary:
	var live := 0
	var building := 0
	var instances := 0
	for k: Vector2i in cells:
		if String(cells[k].get("status")) == "live":
			live += 1
		else:
			building += 1
	var live_sites := 0
	for id: String in sites:
		if String(sites[id].get("status")) == "live":
			live_sites += 1
	for c: Node in get_children():
		for m: Node in c.get_children():
			if m is MultiMeshInstance3D:
				instances += (m as MultiMeshInstance3D).multimesh.instance_count
	return {"cells": live, "building": building + _apply_queue.size(), "sites": live_sites, "instances": instances}


## Main-thread time per apply job over 1 ms, and worker build times, for the performance report.
func hitch_report() -> PackedStringArray:
	var worst := 0.0
	for h in _hitches:
		worst = maxf(worst, h)
	var bavg := 0.0
	var bmax := 0.0
	for b in _build_ms:
		bavg += b
		bmax = maxf(bmax, b)
	bavg /= maxf(1.0, _build_ms.size())
	var out := PackedStringArray([
		"apply jobs over 1 ms: %d, worst %.2f ms" % [_hitches.size(), worst],
		"worker builds: %d, average %.1f ms, worst %.1f ms (off the main thread)" % [_build_ms.size(), bavg, bmax],
	])
	var order: Array[int] = []
	for i in _hitches.size():
		order.append(i)
	order.sort_custom(func(a: int, b: int) -> bool: return _hitches[a] > _hitches[b])
	for i: int in order.slice(0, 8):
		out.append("  %.2f ms  %s" % [_hitches[i], _hitch_labels[i]])
	return out
