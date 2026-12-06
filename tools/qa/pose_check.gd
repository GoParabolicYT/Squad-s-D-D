extends Node3D
## QA (order QO-005): renders every (monster model, pose) pair the built scenes use, so a person can look at the pose and see that it reads right
## and that nothing floats or sinks. A pose is resolved the way the table has to: through the model's meta.json clip_map, else as a clip name. A pose
## that resolves to no clip on its model is printed as POSE_UNRESOLVED and listed in report.json: the table could not play it either.
## Run in a private copy that includes campaign/monsters (not committed, not the live project):
##   godot --path <copy> res://tools/qa/pose_check.tscn -- <abs output folder> <abs jobs.json>
## jobs.json: [{"id": "monster_18", "pose": "sit_idle"}, ...] (made from the built scenes by the QA watcher; it stays in docs/qa/private/).
## Writes <id>__<pose>.png (three moments of the clip in a row, 10 %, 50 % and 90 %) and report.json. Output belongs in docs/qa/private/.

const ROOT_DIR: String = "res://campaign/monsters"
const MOMENTS: Array[float] = [0.1, 0.5, 0.9]

var _out: String = ""
var _cam: Camera3D
var _stage: Node3D
var _report: Dictionary = {}


func _ready() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	if args.size() < 2:
		print("POSE_CHECK usage: -- <abs output folder> <abs jobs.json>")
		get_tree().quit(2)
		return
	_out = args[0]
	DirAccess.make_dir_recursive_absolute(_out)
	var jobs: Variant = JSON.parse_string(FileAccess.get_file_as_string(args[1]))
	if not (jobs is Array):
		print("POSE_CHECK the jobs file could not be read as a JSON list")
		get_tree().quit(2)
		return
	get_window().size = Vector2i(1600, 900)
	_setup_world()
	for j: Variant in jobs as Array:
		if j is Dictionary:
			await _one(j as Dictionary)
	var unresolved: int = 0
	for k: Variant in _report:
		if (_report[k] as Dictionary).has("problem"):
			unresolved += 1
	var f: FileAccess = FileAccess.open(_out.path_join("report.json"), FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(_report, "  "))
		f.close()
	print("POSE_CHECK_DONE pairs=%d with_problem=%d" % [_report.size(), unresolved])
	get_tree().quit()


func _setup_world() -> void:
	var env: WorldEnvironment = WorldEnvironment.new()
	var e: Environment = Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.23, 0.24, 0.26)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.75, 0.75, 0.8)
	e.ambient_light_energy = 0.6
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	add_child(env)
	var sun: DirectionalLight3D = DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50.0, 30.0, 0.0)
	sun.light_energy = 1.3
	sun.shadow_enabled = true
	add_child(sun)
	var fill: DirectionalLight3D = DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(-20.0, 200.0, 0.0)
	fill.light_energy = 0.4
	add_child(fill)
	# A flat grey floor at height 0: a model that floats or sinks shows against it.
	var floor_mesh: MeshInstance3D = MeshInstance3D.new()
	var plane: PlaneMesh = PlaneMesh.new()
	plane.size = Vector2(40.0, 40.0)
	floor_mesh.mesh = plane
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = Color(0.36, 0.37, 0.4)
	floor_mesh.material_override = mat
	add_child(floor_mesh)
	_cam = Camera3D.new()
	_cam.fov = 32.0
	add_child(_cam)
	_cam.current = true
	_stage = Node3D.new()
	add_child(_stage)


func _read_meta(id: String) -> Dictionary:
	var p: String = ROOT_DIR.path_join(id).path_join("meta.json")
	if not FileAccess.file_exists(p):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(p))
	return parsed as Dictionary if parsed is Dictionary else {}


func _find_player(n: Node) -> AnimationPlayer:
	if n is AnimationPlayer:
		return n as AnimationPlayer
	for c: Node in n.get_children():
		var r: AnimationPlayer = _find_player(c)
		if r != null:
			return r
	return null


func _find_skeleton(n: Node) -> Skeleton3D:
	if n is Skeleton3D:
		return n as Skeleton3D
	for c: Node in n.get_children():
		var r: Skeleton3D = _find_skeleton(c)
		if r != null:
			return r
	return null


func _mesh_aabb(n: Node, xf: Transform3D, acc: Array[AABB]) -> void:
	var t: Transform3D = xf
	if n is Node3D:
		t = xf * (n as Node3D).transform
	if n is MeshInstance3D:
		var mi: MeshInstance3D = n as MeshInstance3D
		if mi.mesh != null:
			var b: AABB = t * mi.mesh.get_aabb()
			if acc.is_empty():
				acc.append(b)
			else:
				acc[0] = acc[0].merge(b)
	for c: Node in n.get_children():
		_mesh_aabb(c, t, acc)


## Godot strips a "_loop" suffix on import and marks the clip as looping.
func _resolve(ap: AnimationPlayer, clip: String) -> String:
	if clip == "" or ap == null:
		return ""
	if ap.has_animation(clip):
		return clip
	var stripped: String = clip.trim_suffix("_loop").trim_suffix("-loop")
	if ap.has_animation(stripped):
		return stripped
	return ""


## Height of the lowest bone above the floor, in metres: how far down the body reaches in this frame (feet and, for a lying pose, the back).
func _lowest_bone(inst: Node3D) -> float:
	var sk: Skeleton3D = _find_skeleton(inst)
	if sk == null:
		return 0.0
	var low: float = 1000.0
	for i: int in sk.get_bone_count():
		var y: float = (sk.global_transform * sk.get_bone_global_pose(i)).origin.y
		low = minf(low, y)
	return low


func _bone_positions(inst: Node3D) -> PackedVector3Array:
	var out: PackedVector3Array = PackedVector3Array()
	var sk: Skeleton3D = _find_skeleton(inst)
	if sk == null:
		return out
	for i: int in sk.get_bone_count():
		out.append((sk.global_transform * sk.get_bone_global_pose(i)).origin)
	return out


func _one(job: Dictionary) -> void:
	var id: String = String(job.get("id", ""))
	var pose: String = String(job.get("pose", ""))
	var key: String = "%s__%s" % [id, pose]
	var rep: Dictionary = {"id": id, "pose": pose}
	_report[key] = rep
	var path: String = ROOT_DIR.path_join(id).path_join(id + ".glb")
	if not ResourceLoader.exists(path):
		rep["problem"] = "GLB not imported"
		print("POSE_UNRESOLVED %s: GLB not imported" % key)
		return
	var ps: PackedScene = load(path) as PackedScene
	if ps == null:
		rep["problem"] = "GLB failed to load"
		print("POSE_UNRESOLVED %s: GLB failed to load" % key)
		return
	var cmap: Dictionary = _read_meta(id).get("clip_map", {}) as Dictionary
	for c: Node in _stage.get_children():
		c.queue_free()
	await get_tree().process_frame
	var probe: Node3D = ps.instantiate() as Node3D
	_stage.add_child(probe)
	var ap0: AnimationPlayer = _find_player(probe)
	var acc: Array[AABB] = []
	_mesh_aabb(probe, Transform3D.IDENTITY, acc)
	var box: AABB = acc[0] if not acc.is_empty() else AABB(Vector3(-0.5, 0.0, -0.5), Vector3(1.0, 1.0, 1.0))
	var wanted: String = String(cmap.get(pose, pose))
	var clip: String = _resolve(ap0, wanted)
	rep["via_clip_map"] = cmap.has(pose)
	rep["clip"] = clip
	rep["size_m"] = [snappedf(box.size.x, 0.01), snappedf(box.size.y, 0.01), snappedf(box.size.z, 0.01)]
	if clip == "":
		rep["problem"] = "no clip for this pose on this model (clip_map %s, wanted '%s')" % ["has the key" if cmap.has(pose) else "lacks the key", wanted]
		print("POSE_UNRESOLVED %s: %s" % [key, String(rep["problem"])])
		probe.queue_free()
		return
	var an: Animation = ap0.get_animation(clip)
	rep["length_s"] = snappedf(an.length, 0.01)
	rep["loops"] = an.loop_mode != Animation.LOOP_NONE
	# The idle clip as the reference for how low the body reaches when the model just stands.
	var idle: String = _resolve(ap0, String(cmap.get("idle", "")))
	if idle != "":
		ap0.play(idle)
		ap0.seek(0.0, true)
		ap0.pause()
		await get_tree().process_frame
		rep["lowest_bone_idle_m"] = snappedf(_lowest_bone(probe), 0.001)
		# How big the creature really stands (the skeleton's joints at the idle pose: the bounding box of the mesh is the bind pose and says little).
		# Joints sit inside the body, so the height is a little under the visible height (feet joints above the sole, the head joint below the crown).
		var ip: PackedVector3Array = _bone_positions(probe)
		if ip.size() > 0:
			var lo: Vector3 = ip[0]
			var hi: Vector3 = ip[0]
			for b3: Vector3 in ip:
				lo = Vector3(minf(lo.x, b3.x), minf(lo.y, b3.y), minf(lo.z, b3.z))
				hi = Vector3(maxf(hi.x, b3.x), maxf(hi.y, b3.y), maxf(hi.z, b3.z))
			rep["idle_joint_extent_m"] = [snappedf(hi.x - lo.x, 0.01), snappedf(hi.y - lo.y, 0.01), snappedf(hi.z - lo.z, 0.01)]
	if an.loop_mode != Animation.LOOP_NONE:
		# Popping at the loop point: how far the farthest bone jumps between the first instant of the clip and its last one.
		ap0.play(clip)
		ap0.seek(0.0, true)
		ap0.pause()
		await get_tree().process_frame
		var first: PackedVector3Array = _bone_positions(probe)
		ap0.seek(an.length * 0.999, true)
		await get_tree().process_frame
		var last: PackedVector3Array = _bone_positions(probe)
		var worst: float = 0.0
		for bi: int in mini(first.size(), last.size()):
			worst = maxf(worst, first[bi].distance_to(last[bi]))
		rep["loop_pop_m"] = snappedf(worst, 0.001)
	probe.queue_free()
	await get_tree().process_frame
	var w: float = maxf(minf(box.size.x, box.size.y * 0.6), box.size.z * 0.8) * 1.3
	var lows: Array = []
	var n: int = MOMENTS.size()
	for i: int in n:
		var inst: Node3D = ps.instantiate() as Node3D
		_stage.add_child(inst)
		inst.position = Vector3((float(i) - float(n - 1) * 0.5) * w, 0.0, 0.0)
		var ap: AnimationPlayer = _find_player(inst)
		ap.play(clip)
		ap.seek(ap.current_animation_length * MOMENTS[i], true)
		ap.pause()
		var lab: Label3D = Label3D.new()
		lab.text = "%d %%" % int(MOMENTS[i] * 100.0)
		lab.pixel_size = box.size.y * 0.0012
		lab.position = inst.position + Vector3(0.0, 0.0, box.size.z * 0.7 + 0.1)
		lab.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		_stage.add_child(lab)
	await get_tree().process_frame
	for inst2: Node in _stage.get_children():
		if inst2 is Node3D and not (inst2 is Label3D):
			lows.append(snappedf(_lowest_bone(inst2 as Node3D), 0.001))
	rep["lowest_bone_pose_m"] = lows
	var row_w: float = w * float(n)
	var h: float = maxf(box.size.y, 0.4)
	var half_v: float = deg_to_rad(_cam.fov * 0.5)
	var half_h: float = atan(tan(half_v) * (16.0 / 9.0))
	var dist: float = maxf(row_w * 0.5 / tan(half_h), h * 0.62 / tan(half_v)) * 1.12
	var centre: Vector3 = Vector3(0.0, h * 0.4, 0.0)
	_cam.position = centre + Vector3(dist * 0.28, dist * 0.32, dist)
	_cam.look_at(centre, Vector3.UP)
	_cam.near = 0.05
	_cam.far = dist * 6.0
	for k: int in 4:
		await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(_out.path_join(key + ".png"))
	print("POSE_OK %s clip=%s length=%.2f" % [key, clip, an.length])
