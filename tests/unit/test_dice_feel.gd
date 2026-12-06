extends TestCase
## Dice feel (Phase 6.3): effects, flying numbers, the results ribbon and dice sounds, driven through the tray's
## signals by a stand-in tray.

var fake: FakeTray
var feel: DiceFeel
var ribbon: DiceResultsRibbon


## Has the DiceTray signals DiceFeel listens to, and nothing else.
class FakeTray:
	extends Node3D
	signal throw_started(roller_id: String, dice: Array)
	signal impact(strength: float, position: Vector3, sound: String, in_cup: bool)
	signal die_touched_down(die: DieVisual, position: Vector3)
	signal die_settled(die: DieVisual, value: int)
	signal throw_finished(roller_id: String, values: Array)
	signal flourish(kind: StringName, die: DieVisual)
	signal shake_started(roller_id: String, cup: Node3D)
	signal shake_ended(roller_id: String)
	var fx_root: Node3D
	var reduced_motion := false

	func _init() -> void:
		fx_root = Node3D.new()
		fx_root.name = "Fx"
		add_child(fx_root)


func before_each() -> void:
	fake = FakeTray.new()
	tree.root.add_child(fake)
	var cam := Camera3D.new()
	fake.add_child(cam)
	cam.look_at_from_position(Vector3(0, 6, 6), Vector3.ZERO, Vector3.UP)
	cam.current = true
	ribbon = DiceResultsRibbon.new()
	tree.root.add_child(ribbon)
	feel = DiceFeel.new()
	feel.attach(fake, ribbon)
	feel.set_quality("high")


func after_each() -> void:
	fake.queue_free()
	ribbon.queue_free()
	await tree.process_frame


func make_die(kind: String, preset: String, roller: String = "p1", kept: bool = true, value: int = 0) -> DieVisual:
	var die := DieVisual.new()
	var dice_set := DiceSet.preset(preset)
	die.setup(kind, dice_set, 0.024)
	fake.add_child(die)
	die.global_position = Vector3(0, 0.3, 0)
	for pair: Array in [["roller_id", roller], ["kept", kept], ["value", value], ["dice_set", dice_set]]:
		if String(pair[0]) in die:
			die.set(String(pair[0]), pair[1])
		else:
			die.set_meta(StringName(String(pair[0])), pair[1])
	return die


func named(prefix: String) -> int:
	var n := 0
	for c: Node in fake.fx_root.get_children():
		if String(c.name).begins_with(prefix) and not c.is_queued_for_deletion():
			n += 1
	return n


func test_a_throw_gets_shadows_and_themed_trails() -> void:
	var a := make_die("d20", "dragons_hoard")
	var b := make_die("d6", "ivory_scholar")
	fake.throw_started.emit("p1", [a, b])
	assert_eq(feel.tracked_count(), 2)
	assert_eq(named("ContactShadow"), 2, "every die gets a contact shadow")
	assert_eq(named("Trail"), 1, "sparks for the gold set, none for the plain one")
	fake.throw_started.emit("p1", [a])
	assert_eq(feel.tracked_count(), 2, "a die is followed once")
	a.global_position = Vector3(1, 2, 0)
	await wait_frames(3)
	var shadow: MeshInstance3D = null
	for c: Node in fake.fx_root.get_children():
		if String(c.name).begins_with("ContactShadow"):
			shadow = c
	assert_almost(shadow.global_position.y, 0.004, 0.01, "shadows lie on the felt")
	a.queue_free()
	b.queue_free()
	await wait_frames(3)
	assert_eq(feel.tracked_count(), 0, "freed dice are let go")
	await wait_frames(2)
	assert_eq(named("ContactShadow"), 0, "with their shadows")


func test_low_quality_has_no_trails_and_fewer_particles() -> void:
	feel.set_quality("low")
	assert_almost(DiceFx.particle_scale, 0.25, 0.001)
	fake.throw_started.emit("p1", [make_die("d20", "dragons_hoard")])
	assert_eq(named("Trail"), 0)
	feel.set_quality("ultra")
	assert_almost(DiceFx.particle_scale, 1.0, 0.001)


func test_touch_down_and_settle_effects_come_and_go() -> void:
	var die := make_die("d20", "midnight_galaxy")
	fake.throw_started.emit("p1", [die])
	var before := fake.fx_root.get_child_count()
	fake.die_touched_down.emit(die, die.global_position)
	assert_true(fake.fx_root.get_child_count() > before, "a dust puff (and the set's ripple)")
	fake.die_settled.emit(die, 17)
	assert_true(named("Ripple") >= 1, "a settle glow ring")
	assert_eq(feel.popup_layer.get_child_count(), 1, "the number pops up")
	assert_eq((feel.popup_layer.get_child(0) as Label).text, "17")
	await tree.create_timer(2.4).timeout
	assert_eq(named("Ripple"), 0, "rings free themselves")
	assert_eq(feel.popup_layer.get_child_count(), 0, "the number flew away")
	var e := ribbon.entries()
	assert_eq(e.size(), 1)
	assert_eq(int(e[0]["running"]), 17, "and was counted into the ribbon")
	assert_eq(named("ContactShadow"), 1, "the shadow stays while the die does")


func test_crits_celebrate_and_fumbles_crack() -> void:
	var die := make_die("d20", "dragons_hoard")
	fake.throw_started.emit("p1", [die])
	var y := die.position.y
	fake.flourish.emit(&"crit", die)
	assert_eq(named("Flash"), 1, "a light burst")
	assert_true(fake.fx_root.get_child_count() >= 4, "sparks and a ring")
	await tree.create_timer(0.15).timeout
	assert_true(die.position.y > y + 0.05, "the die hops")
	await tree.create_timer(2.2).timeout
	assert_almost(die.position.y, y, 0.01, "and lands back")
	assert_eq(named("Flash"), 0)
	var bone := make_die("d20", "necromancer_bone")
	fake.throw_started.emit("p2", [bone])
	fake.flourish.emit(&"fumble", bone)
	assert_eq(named("Crack"), 1, "the bone set cracks on a 1")
	await tree.create_timer(2.6).timeout
	assert_eq(named("Crack"), 0)


func test_dropped_dice_fade_and_show_dim_numbers() -> void:
	var die := make_die("d20", "ivory_scholar", "p1", false)
	fake.throw_started.emit("p1", [die])
	fake.die_settled.emit(die, 4)
	await tree.create_timer(0.7).timeout
	assert_almost(float(die.mesh_instance.get_instance_shader_parameter("dim")), 1.0, 0.01)
	await tree.create_timer(1.6).timeout
	var e := ribbon.entries()
	assert_eq(int(e[0]["running"]), 0, "a dropped die doesn't count")


func test_fire_dice_drift_embers() -> void:
	var die := make_die("d20", DiceSet.DM_DEFAULT_PRESET, "dm")
	fake.throw_started.emit("dm", [die])
	assert_eq(named("Embers"), 1, "the DM's fire dice ember")
	var plain := make_die("d6", "marble_hall")
	fake.throw_started.emit("p1", [plain])
	assert_eq(named("Embers"), 1, "plain dice don't")


func test_reduced_motion_keeps_it_calm() -> void:
	fake.reduced_motion = true
	var die := make_die("d20", "dragons_hoard")
	fake.throw_started.emit("p1", [die])
	assert_eq(named("Trail"), 0, "no trails")
	var y := die.position.y
	fake.flourish.emit(&"crit", die)
	await tree.create_timer(0.2).timeout
	assert_almost(die.position.y, y, 0.001, "no hop")


func test_ribbon_sorts_high_to_low_and_shows_who_is_waiting() -> void:
	ribbon.add_result("a", "Ana", Color.RED, 12, "1d20 (10) + 2 Dex = 12")
	ribbon.add_result("b", "Bo", Color.BLUE, 19, "1d20 (16) + 3 Dex = 19")
	ribbon.add_result("c", "Cy", Color.GREEN, 15, "1d20 (15) = 15")
	ribbon.add_result("d", "Dee", Color.WHITE, 15, "1d20 (13) + 2 = 15", 1502)
	var order: Array[String] = []
	for e: Dictionary in ribbon.entries():
		order.append(String(e["name"]))
	assert_eq(order, ["Dee", "Bo", "Cy", "Ana"] as Array[String], "sort keys break ties (initiative Dex)")
	ribbon.add_result("d", "Dee", Color.WHITE, 15, "1d20 (13) + 2 = 15")
	order.clear()
	for e: Dictionary in ribbon.entries():
		order.append(String(e["name"]))
	assert_eq(order, ["Bo", "Cy", "Dee", "Ana"] as Array[String], "equal totals sort by name")
	assert_eq(String(ribbon.entries()[0]["breakdown"]), "1d20 (16) + 3 Dex = 19", "the breakdown goes in the tooltip")
	ribbon.set_waiting(PackedStringArray(["Eve", "Finn"]))
	var waiting := ""
	for l: Node in ribbon.find_children("*", "Label", true, false):
		if (l as Label).text.begins_with("Waiting"):
			waiting = (l as Label).text
	assert_eq(waiting, "Waiting for: Eve, Finn")
	ribbon.note_die("e", 6)
	ribbon.note_die("e", 3, false)
	var eve := ribbon.entries().filter(func(e: Dictionary) -> bool: return String(e["roller_id"]) == "e")
	assert_eq(int((eve[0] as Dictionary)["running"]), 6, "provisional sums count kept dice only")
	assert_false(bool((eve[0] as Dictionary)["final"]))
	await wait_frames(2)
	var target := ribbon.target_for("b")
	assert_true(target.x > 0.0 and target.y > 0.0, "numbers fly to a real point")
	ribbon.clear()
	await wait_frames(1)
	assert_eq(ribbon.entries().size(), 0)


func test_sound_is_throttled_and_missing_ids_are_silent() -> void:
	assert_false(feel._play(["dice.no_such_sound"], null, 0.0, 1.0, "stone"), "nothing plays, nothing errors")
	assert_false(feel._play(["dice.land.{sound}"], Vector3.ZERO, 0.0, 1.0, "felt"), "unknown materials are skipped too")
	var audio := tree.root.get_node_or_null("Audio")
	var before := audio.get_child_count() if audio != null else 0
	for i in range(12):
		fake.impact.emit(0.8, Vector3.ZERO, "glass", false)
	var after := audio.get_child_count() if audio != null else 0
	assert_true(after - before <= 3, "a burst of hits plays at most a few clatters (%d)" % (after - before))
	fake.impact.emit(0.01, Vector3.ZERO, "glass", false)
	fake.impact.emit(0.5, Vector3.ZERO, "glass", true)
	fake.shake_started.emit("p1", null)
	fake.shake_ended.emit("p1")
	fake.throw_finished.emit("p1", [3, 4])
