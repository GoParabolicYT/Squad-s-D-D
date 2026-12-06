extends TestCase
## QO-001, the table's half: a token's "pose" plays that clip on its model (here a monster that ships its
## own clips, built in code: a small skeleton with "idle" and "sit"), the figure stays on its base while
## seated (rule #8: never more than 0.05 m into the floor, nor 0.02 m above it), and a fight stands it up.

const MAX_SINK := 0.05
const MAX_GAP := 0.02

var holder: Node3D


func before_each() -> void:
	holder = Node3D.new()
	tree.root.add_child(holder)


func after_each() -> void:
	holder.queue_free()


## A 1.8 m figure: hips at 1 m, legs of 0.5 + 0.4 m, feet 0.1 m high with the toes on the floor. "sit" drops
## the hips to 0.5 m with the thighs forward and the shins straight down, so the feet stay where they were.
static func seated_model() -> Node3D:
	var inst := Node3D.new()
	inst.name = "Rig"
	var skel := Skeleton3D.new()
	skel.name = "Skeleton3D"
	inst.add_child(skel)
	var bones := [["Hips", -1, Vector3(0, 1.0, 0)], ["Spine", 0, Vector3(0, 0.5, 0)], ["HeadTop_End", 1, Vector3(0, 0.3, 0)]]
	for side: String in ["Left", "Right"]:
		var x := 0.1 if side == "Left" else -0.1
		var up := bones.size()
		bones.append([side + "UpLeg", 0, Vector3(x, 0, 0)])
		bones.append([side + "Leg", up, Vector3(0, -0.5, 0)])
		bones.append([side + "Foot", up + 1, Vector3(0, -0.4, 0)])
		bones.append([side + "ToeBase", up + 2, Vector3(0, -0.1, 0.12)])
	for b: Array in bones:
		var i := skel.add_bone(String(b[0]))
		skel.set_bone_parent(i, int(b[1]))
		skel.set_bone_rest(i, Transform3D(Basis(), b[2] as Vector3))
	skel.reset_bone_poses()
	var body := MeshInstance3D.new()
	body.name = "Body"
	var box := BoxMesh.new()
	box.size = Vector3(0.4, 1.0, 0.25)
	body.mesh = box
	body.position.y = 1.2
	skel.add_child(body)
	var lib := AnimationLibrary.new()
	var idle := Animation.new()
	idle.length = 1.0
	idle.loop_mode = Animation.LOOP_LINEAR
	var t := idle.add_track(Animation.TYPE_POSITION_3D)
	idle.track_set_path(t, NodePath("Skeleton3D:Hips"))
	idle.position_track_insert_key(t, 0.0, Vector3(0, 1.0, 0))
	lib.add_animation(&"idle", idle)
	var sit := Animation.new()
	sit.length = 1.0
	sit.loop_mode = Animation.LOOP_LINEAR
	t = sit.add_track(Animation.TYPE_POSITION_3D)
	sit.track_set_path(t, NodePath("Skeleton3D:Hips"))
	sit.position_track_insert_key(t, 0.0, Vector3(0, 0.5, 0))
	for side: String in ["Left", "Right"]:
		t = sit.add_track(Animation.TYPE_ROTATION_3D)
		sit.track_set_path(t, NodePath("Skeleton3D:%sUpLeg" % side))
		sit.rotation_track_insert_key(t, 0.0, Quaternion(Vector3.RIGHT, -PI * 0.5))
		t = sit.add_track(Animation.TYPE_ROTATION_3D)
		sit.track_set_path(t, NodePath("Skeleton3D:%sLeg" % side))
		sit.rotation_track_insert_key(t, 0.0, Quaternion(Vector3.RIGHT, PI * 0.5))
	lib.add_animation(&"sit", sit)
	var ap := AnimationPlayer.new()
	ap.name = "AnimationPlayer"
	inst.add_child(ap)
	ap.add_animation_library(&"", lib)
	return inst


func _token(pose: String) -> TokenView:
	var tv := TokenView.new()
	holder.add_child(tv)
	tv.setup({"id": "boss", "name": "Seated boss", "x": 2.5, "y": 2.5, "pose": pose}, TableGrid.default_grid(), null)
	var inst := seated_model()
	tv._replace_model(func() -> void: tv._build_model_node(inst, "res://tests/no_such_dir/boss.glb", null))
	return tv


## The lowest bone of the posed skeleton, in metres above the base top (where a figure's feet belong).
func _lowest(tv: TokenView) -> float:
	var low := INF
	for b in tv.skel.get_bone_count():
		low = minf(low, (tv.skel.global_transform * tv.skel.get_bone_global_pose(b)).origin.y)
	return low - (tv.global_position.y + TokenView.BASE_H)


func test_a_seated_token_plays_its_sit_clip_on_the_floor() -> void:
	var tv := _token("sit")
	assert_true(tv.animated, "the model's own clips")
	assert_eq(String(tv.player.current_animation), "sit", "the pose's clip plays")
	assert_almost(tv._lie_target, 0.0, 1e-6, "sitting isn't lying down")
	await wait_frames(3)
	var low := _lowest(tv)
	assert_true(low >= -MAX_SINK, "not sunk into the floor (%.3f m)" % low)
	assert_true(low <= MAX_GAP, "not floating either (%.3f m)" % low)
	var hips := (tv.skel.global_transform * tv.skel.get_bone_global_pose(tv.skel.find_bone("Hips"))).origin.y - tv.global_position.y
	assert_true(hips < 0.7 * tv.height_m, "the hips really are down (%.2f m)" % hips)


func test_standing_and_fighting_play_the_idle() -> void:
	var tv := _token("")
	assert_eq(String(tv.player.current_animation), "idle")
	await wait_frames(2)
	assert_almost(_lowest(tv), 0.0, MAX_GAP, "on its feet, on the base")
	var seated := _token("sit")
	seated.set_in_fight(true)
	assert_eq(String(seated.player.current_animation), "idle", "a fight stands it up")
	seated.set_in_fight(false)
	assert_eq(String(seated.player.current_animation), "sit", "and it sits back down after")
