extends TestCase
## Minis never glide frozen: a missing walk or run clip is replaced by the closest clip on this PC (the
## animation library's walk/run clips under their local names, then any walk/run-like file), a walk stands
## in for a missing run, and with no clip at all a moving token bobs and sways in step. Clips that appear
## later are picked up.

const Kit := preload("res://tests/unit/test_table_kit.gd")
const SHOWCASE_CLIPS := "res://showcase/mixamo_local/"

var dir := ""
var rigs: Array[TokenRig] = []


func before_each() -> void:
	dir = "user://test_token_anim_%d/" % Time.get_ticks_usec()
	DirAccess.make_dir_recursive_absolute(dir)


func after_each() -> void:
	for f: String in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir + f)
	DirAccess.remove_absolute(dir)
	for r in rigs:
		r.free()
	rigs.clear()


func rig_in(clip_dir: String) -> TokenRig:
	var r := TokenRig.new()
	r.load_data()
	r.data["clip_dirs"] = [clip_dir]
	rigs.append(r)
	return r


func touch(file: String) -> void:
	var f := FileAccess.open(dir + file, FileAccess.WRITE)
	f.store_string("not a real clip")
	f.close()


func test_library_clips_are_found_under_their_local_names() -> void:
	assert_eq(TokenRig.local_name("Locomotion Pack", "walking.fbx"), "locomotion_pack_walking")
	assert_eq(TokenRig.local_name("Pro Melee Axe Pack", "unarmed idle looking ver. 1.fbx"), "pro_melee_axe_pack_unarmed_idle_looking_ver_1",
		"the same names as the clips already in showcase/mixamo_local")
	if not FileAccess.file_exists(TokenRig.LIBRARY):
		return  # the animation library's catalogue lives in assets/ (a mirror without --with=assets has none)
	var r := rig_in(dir)
	var walks := r.library_clips("sword_shield", "walk")
	assert_false(walks.is_empty(), "the library lists walks")
	if walks.is_empty():
		return
	assert_eq(walks[0], "sword_and_shield_pack_sword_and_shield_walk", "the set's own walk first")
	assert_has(walks, "locomotion_pack_walking")
	assert_true(walks.find("locomotion_pack_walking") < walks.find("pro_magic_pack_standing_walk_forward"), "then base locomotion before other sets")
	assert_eq(r.library_clips("caster", "run")[0], "pro_magic_pack_standing_run_forward")


func test_a_walk_like_file_in_the_clip_folder_is_used_when_nothing_better_is_there() -> void:
	touch("my_pack_left_strafe_walking.fbx")
	touch("my_pack_walking.fbx")
	touch("my_pack_run_to_stop.fbx")
	touch("notes.txt")
	var r := rig_in(dir)
	assert_eq(r.folder_clips("walk"), ["my_pack_walking"] as Array[String], "strafes and stops aren't a walk across the board")
	assert_eq(r.folder_clips("run"), [] as Array[String])
	var found := r.resolve("adventure", "walk")
	assert_eq(String(found.get("clip", "")), "my_pack_walking")
	assert_eq(String(found.get("via", "")), "folder")
	touch("locomotion_pack_walking.fbx")
	assert_eq(String(r.resolve("adventure", "walk").get("clip", "")), "locomotion_pack_walking", "the set's own clip wins once it's there")
	assert_eq(r.resolve("adventure", "run"), {})


func test_a_token_with_no_walk_clip_steps_procedurally() -> void:
	var s := Kit.store()
	Kit.blank_map(s)
	Kit.token(s, "orc", [2.5, 2.5])
	var tv := TokenView.new()
	tv.setup(Kit.tok(s, "orc"), Kit.map(s).get("grid", {}), null)
	var holder := Node3D.new()
	holder.add_child(tv)
	(Engine.get_main_loop() as SceneTree).root.add_child(holder)
	tv.set_process(false)  # stepped by hand below
	tv.walk_path([Vector3(3.0, 0, 0), Vector3(6.0, 0, 0)] as Array[Vector3], 2)
	assert_true(tv.steps_procedurally())
	var highest := 0.0
	var rolled := 0.0
	for i in 40:
		tv._process(1.0 / 30.0)
		highest = maxf(highest, tv.gait.position.y)
		rolled = maxf(rolled, absf(tv.gait.rotation.z))
	assert_true(highest > 0.01, "it lifts with each step")
	assert_true(rolled > 0.01, "and sways side to side")
	for i in 400:
		tv._process(1.0 / 30.0)
	assert_false(tv.is_moving())
	assert_eq(tv.gait.transform, Transform3D.IDENTITY, "and stands still again when it arrives")
	holder.free()


func test_a_walk_clip_added_later_is_picked_up_and_stands_in_for_the_run() -> void:
	var source := SHOWCASE_CLIPS + "pro_magic_pack_standing_idle.fbx"
	if not ResourceLoader.exists(source):
		return  # needs a local Mixamo clip (never in git); the folder rules are covered above
	if not ResourceLoader.exists("res://assets/characters/avander/avander.glb"):
		return
	var model: PackedScene = load("res://assets/characters/avander/avander.glb")
	var inst: Node3D = model.instantiate()
	var skel := TokenRig.find_class(inst, "Skeleton3D") as Skeleton3D
	var r := rig_in(dir)
	r.data["sets"] = {"base_m": {"idle": ["pro_magic_pack_standing_idle"]}}
	r.data["clip_dirs"] = [dir, SHOWCASE_CLIPS]
	var lib := r.library_for("avander_test", "base_m", inst, skel, Basis.IDENTITY)
	assert_true(lib.has_animation(&"idle"))
	if r.resolve("base_m", "walk").is_empty():
		assert_false(lib.has_animation(&"walk"), "no walk on this PC yet")
		# an un-imported FBX appears in the clip folder (here a copy of a real clip under a walk's name)
		DirAccess.copy_absolute(ProjectSettings.globalize_path(source), ProjectSettings.globalize_path(dir + "locomotion_pack_walking.fbx"))
		r._looked.clear()
		lib = r.library_for("avander_test", "base_m", inst, skel, Basis.IDENTITY)
	assert_true(lib.has_animation(&"walk"), "the new walk is read and baked")
	assert_true(lib.has_animation(&"run"), "a walk stands in for a missing run")
	inst.free()
