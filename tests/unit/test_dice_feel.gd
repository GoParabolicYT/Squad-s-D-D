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
	signal outcome_revealed(roller_id: String, outcome: Dictionary, dice: Array)
	var fx_root: Node3D
	var reduced_motion := false
	var board: DiceBoard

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
		set_field(die, String(pair[0]), pair[1])
	return die


## Sets a DieVisual contract field, or its metadata stand-in on an older DieVisual.
func set_field(die: DieVisual, key: String, v: Variant) -> void:
	if key in die:
		die.set(key, v)
	else:
		die.set_meta(StringName(key), v)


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
	fake.die_settled.emit(make_die("d20", "dragons_hoard"), 9)
	await wait_frames(2)
	var streaks: GPUParticles3D = null
	for c: Node in fake.fx_root.get_children():
		if String(c.name).begins_with("Streaks"):
			streaks = c
	assert_false(streaks.trail_enabled, "no particle trails on Low")
	assert_true(streaks.amount <= 10, "a light hit (%d)" % streaks.amount)
	assert_eq(named("Flash"), 0, "no lights on Low")
	feel.set_quality("ultra")
	assert_almost(DiceFx.particle_scale, 1.0, 0.001)


func test_touch_down_and_settle_effects_come_and_go() -> void:
	var die := make_die("d20", "midnight_galaxy")
	fake.throw_started.emit("p1", [die])
	var before := fake.fx_root.get_child_count()
	fake.die_touched_down.emit(die, die.global_position)
	assert_true(fake.fx_root.get_child_count() > before, "a dust puff (and the set's ripple)")
	fake.die_settled.emit(die, 17)
	assert_eq(feel.popup_layer.get_child_count(), 1, "the number pops up")
	assert_eq((feel.popup_layer.get_child(0) as Label).text, "17")
	await wait_frames(2)
	assert_eq(named("Streaks"), 1, "the d20's starburst plays as the number lands")
	assert_eq(feel.live_hits(), 1)
	await tree.create_timer(2.4).timeout
	assert_eq(named("Streaks") + named("Glint") + named("Flash"), 0, "hits free themselves")
	assert_eq(feel.live_hits(), 0)
	assert_eq(feel.popup_layer.get_child_count(), 0, "the number flew away")
	var e := ribbon.entries()
	assert_eq(e.size(), 1)
	assert_eq(int(e[0]["running"]), 17, "and was counted into the ribbon")
	assert_eq(named("ContactShadow"), 1, "the shadow stays while the die does")


func test_every_die_type_has_its_own_number_hit() -> void:
	var expect := {"d4": "Shards", "d6": "Shockwave", "d8": "Motes", "d10": "SplitRipple", "d100": "SplitRipple", "d12": "RuneRing", "d20": "Streaks"}
	for kind: String in expect:
		var die := make_die(kind, "jade_temple")
		fake.die_settled.emit(die, 3)
		await wait_frames(2)
		assert_true(named(String(expect[kind])) >= 1, "%s plays its %s" % [kind, expect[kind]])
		die.queue_free()
		await tree.create_timer(1.8).timeout
	assert_eq(feel.live_hits(), 0, "and every one cleans up")


func test_nat_20s_upgrade_the_hit_and_nat_1s_break_it() -> void:
	var plain := make_die("d20", "dragons_hoard")
	fake.die_settled.emit(plain, 12)
	await wait_frames(2)
	var normal_amount := _amount_of("Streaks")
	await tree.create_timer(1.6).timeout
	var crit := make_die("d20", "dragons_hoard")
	fake.die_settled.emit(crit, 20)
	fake.flourish.emit(&"crit", crit)
	await wait_frames(2)
	assert_eq(named("Streaks"), 1, "one hit: the waiting one plays upgraded, not twice")
	assert_true(_amount_of("Streaks") > normal_amount, "a natural 20 bursts harder (%d vs %d)" % [_amount_of("Streaks"), normal_amount])
	assert_true(named("Shockwave") >= 1, "with a ring")
	await tree.create_timer(2.2).timeout
	var d6 := make_die("d6", "marble_hall")
	fake.die_settled.emit(d6, 1)
	fake.flourish.emit(&"fumble", d6)
	await wait_frames(2)
	assert_true(named("Crack") >= 1, "a fumbled d6 stamps a crack")
	var late := make_die("d12", "jade_temple")
	fake.die_settled.emit(late, 7)
	await tree.create_timer(0.3).timeout
	fake.flourish.emit(&"max", late)
	assert_eq(named("RuneRing"), 3, "a late flourish adds the upgraded hit (two rings) to the plain one")


func test_glow_is_the_dms_alone() -> void:
	var player := make_die("d20", "frost_crystal")
	var dm := make_die("d20", "frost_crystal", "dm")
	set_field(dm, "glows", true)
	fake.throw_started.emit("p1", [player, dm])
	assert_false(DiceFeel.glows(player))
	assert_true(DiceFeel.glows(dm))
	assert_almost(float(player.mesh_instance.get_instance_shader_parameter("allow_glow")), 0.0, 0.001, "a player's gem never emits its own light")
	assert_almost(float(dm.mesh_instance.get_instance_shader_parameter("allow_glow")), 1.0, 0.001)
	fake.die_settled.emit(player, 20)
	fake.die_settled.emit(dm, 20)
	fake.flourish.emit(&"crit", player)
	fake.flourish.emit(&"crit", dm)
	await tree.create_timer(0.15).timeout
	var pf: Variant = player.mesh_instance.get_instance_shader_parameter("flash")
	assert_true(pf == null or float(pf) == 0.0, "no settle glow or crit flash on a player's die")
	assert_true(float(dm.mesh_instance.get_instance_shader_parameter("flash")) > 0.05, "the DM's die lights up")


func test_clear_dice_cast_light_not_black_shadows() -> void:
	var gem := make_die("d20", "frost_crystal")
	var glass := make_die("d8", "sea_glass")
	var solid := make_die("d6", "marble_hall")
	fake.throw_started.emit("p1", [gem, glass, solid])
	assert_true(DiceFeel.is_clear(gem) and DiceFeel.is_clear(glass) and not DiceFeel.is_clear(solid))
	assert_eq(named("Caustic"), 2, "a caustic beside each clear die")
	assert_eq(gem.mesh_instance.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "light goes through gems")
	assert_eq(solid.mesh_instance.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_ON, "opaque dice keep theirs")
	await wait_frames(3)
	var caustic: MeshInstance3D = null
	for c: Node in fake.fx_root.get_children():
		if String(c.name).begins_with("Caustic"):
			caustic = c
	assert_true(float((caustic.material_override as ShaderMaterial).get_shader_parameter("strength")) > 0.1, "lit while the die is down")
	assert_true(Vector2(caustic.global_position.x, caustic.global_position.z).length() > 0.05, "offset away from the light")
	gem.queue_free()
	await wait_frames(3)
	assert_eq(named("Caustic"), 1, "and goes with its die")


func test_a_real_tray_drives_the_feel() -> void:
	var t := DiceTray.new()
	t.throw_seed = 77
	t.own_effects = false
	tree.root.add_child(t)
	var f := DiceFeel.new()
	f.attach(t, ribbon)
	f.set_quality("high")
	var settled: Array[int] = []
	t.die_settled.connect(func(_d: DieVisual, v: int) -> void: settled.append(v))
	t.throw_for("p1", [{"sides": 20, "value": 20}, {"sides": 6, "value": 4}], DiceSet.preset("frost_crystal"), {"label": "Avery", "color": Color.ORANGE, "outcome": {"crit": true}})
	var waited := 0
	while t.busy and waited < 2400:
		await tree.process_frame
		waited += 1
	assert_false(t.busy, "the throw finished")
	assert_eq(settled.size(), 2)
	assert_eq(f.tracked_count(), 2, "both dice followed from the throw")
	await wait_frames(2)
	var count := func(prefix: String) -> int:
		var n := 0
		for c: Node in t.fx_root.get_children():
			if String(c.name).begins_with(prefix) and not c.is_queued_for_deletion():
				n += 1
		return n
	assert_eq(int(count.call("Caustic")), 2, "gem dice throw caustics")
	assert_eq(int(count.call("Streaks")), 1, "the natural 20 bursts once, upgraded")
	assert_true(int(count.call("Shockwave")) >= 2, "the d6 stamps and the crit rings")
	await tree.create_timer(2.2).timeout
	var running := 0
	for e: Dictionary in ribbon.entries():
		if String(e["roller_id"]) == "p1":
			running = int(e["running"])
	assert_eq(running, 24, "both numbers flew into the ribbon")
	t.queue_free()
	await tree.process_frame


func _amount_of(prefix: String) -> int:
	for c: Node in fake.fx_root.get_children():
		if String(c.name).begins_with(prefix) and c is GPUParticles3D:
			return (c as GPUParticles3D).amount
	return 0


func test_crits_celebrate_and_fumbles_crack() -> void:
	var die := make_die("d20", "dragons_hoard")
	fake.throw_started.emit("p1", [die])
	var y := die.position.y
	fake.flourish.emit(&"crit", die)
	assert_true(named("Flash") >= 1, "a light burst")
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
	var calm := make_die("d8", "jade_temple")
	fake.die_settled.emit(calm, 5)
	await wait_frames(2)
	assert_eq(named("Motes"), 0, "no moving hit")
	assert_true(named("SoftFade") >= 1, "just a soft fade")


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


## Clears the effects, reveals an outcome for `dice` and returns the effect names it showed.
func reveal(outcome: Dictionary, dice: Array, roller: String = "p1") -> Array:
	for c: Node in fake.fx_root.get_children():
		c.free()
	fake.outcome_revealed.emit(roller, outcome, dice)
	return feel.last_reveal.get("effects", [])


func test_each_outcome_picks_its_effect_and_cue() -> void:
	var fx := reveal({"result": "success", "kind": "check"}, [make_die("d20", "ivory_scholar")])
	assert_true("SuccessRing" in fx and "SuccessGlow" in fx, "a success glows gold: %s" % [fx])
	assert_false("FailRing" in fx)
	assert_eq(feel.last_reveal["cue"], "roll.success")
	fx = reveal({"result": "failure", "kind": "check"}, [make_die("d20", "ivory_scholar")])
	assert_true("FailRing" in fx and "FailGlow" in fx, "a failure dims in ember red: %s" % [fx])
	assert_false("SuccessRing" in fx)
	assert_eq(feel.last_reveal["cue"], "roll.fail")
	fx = reveal({"crit": true, "result": "success", "kind": "attack"}, [make_die("d20", "dragons_hoard")])
	assert_true("Nat20Sparks" in fx and "Nat20Ring" in fx and "Nat20Flash" in fx, "a natural 20 bursts: %s" % [fx])
	assert_false("SuccessRing" in fx, "the natural 20 look replaces the plain success")
	assert_eq(feel.last_reveal["cue"], "roll.nat20")
	var one := make_die("d20", "ivory_scholar")
	fx = reveal({"fumble": true, "result": "failure", "kind": "save"}, [one])
	assert_true("Nat1Smoke" in fx and "Nat1Stain" in fx, "a natural 1 smokes and stains the felt: %s" % [fx])
	assert_eq(named("Flash"), 0, "and doesn't light up the die it darkens")
	if not bool(one.get("is_model")) and not DiceFeel.is_clear(one):
		assert_true("DieCrack" in fx, "and cracks")
		await tree.create_timer(0.3).timeout
		assert_true(float(one.mesh_instance.get_instance_shader_parameter("dim")) > 0.3, "and darkens")
	assert_eq(feel.last_reveal["cue"], "roll.nat1")
	fx = reveal({"kind": "damage", "critical_damage": true, "damage_type": "fire", "total": 31}, [make_die("d8", "ivory_scholar"), make_die("d8", "ivory_scholar")])
	assert_true("CritDamage" in fx and "CritDamageRing" in fx, "critical damage bursts red-gold: %s" % [fx])
	assert_true("damage:embers" in fx, "fire damage throws embers")
	await tree.create_timer(0.25).timeout
	assert_eq(named("CritDamage") - named("CritDamageRing"), 2, "twice")
	fx = reveal({"kind": "damage", "max": true, "damage_type": "cold"}, [make_die("d6", "ivory_scholar")])
	assert_true("MaxPop" in fx and "damage:frost" in fx, "MAX pops over cold damage: %s" % [fx])
	var pop := feel.popup_layer.get_node_or_null("MaxPop") as Label
	assert_true(pop != null and pop.position.y >= 0.0 and pop.position.x >= 0.0, "MAX stays on screen")
	assert_eq(feel.last_reveal["cue"], "", "damage has no verdict sting")


func test_each_kind_of_roll_has_its_accent() -> void:
	var cases := [
		[{"kind": "attack", "result": "success"}, "Slash"],
		[{"kind": "save", "result": "success"}, "Shield"],
		[{"kind": "save", "result": "failure"}, "ShieldShards"],
		[{"kind": "initiative"}, "Sand"],
		[{"kind": "death_save", "result": "success"}, "Heartbeat"],
		[{"kind": "death_save", "result": "failure"}, "HeartLight"],
		[{"kind": "damage", "damage_type": "radiant"}, "damage:rays"],
		[{"kind": "damage", "damage_type": "Necrotic"}, "damage:smoke"],
		[{"kind": "damage", "damage_type": "lightning"}, "damage:sparks"],
		[{"kind": "damage", "damage_type": "psychic"}, "damage:ripple"],
		[{"kind": "damage", "damage_type": "slashing"}, "damage:dust"],
		[{"kind": "damage", "damage_type": "mystery"}, "damage:dust"],
	]
	for c: Array in cases:
		var fx := reveal(c[0], [make_die("d20", "jade_temple")])
		assert_true(String(c[1]) in fx, "%s shows %s: %s" % [c[0], c[1], fx])
	var green := reveal({"kind": "death_save", "result": "success"}, [make_die("d20", "jade_temple")])
	var beat: MeshInstance3D = null
	for n: Node in fake.fx_root.get_children():
		if String(n.name).begins_with("Heartbeat"):
			beat = n
	var col := (beat.material_override as StandardMaterial3D).albedo_color
	assert_true(col.g > col.r, "a saved death save beats green")
	assert_true("Heartbeat" in green)


func test_a_hidden_dc_shows_no_verdict() -> void:
	for kind: String in ["check", "attack", "save", "death_save"]:
		var fx := reveal({"result": "", "kind": kind}, [make_die("d20", "ivory_scholar")])
		for verdict: String in ["SuccessRing", "SuccessGlow", "FailRing", "FailGlow"]:
			assert_false(verdict in fx, "%s with a hidden DC shows no %s" % [kind, verdict])
		assert_eq(feel.last_reveal["cue"], "", "and plays no verdict sting")
	var slash := reveal({"result": "", "kind": "attack"}, [make_die("d20", "ivory_scholar")])
	assert_true("Slash" in slash, "the kind of roll still shows")


func test_reduce_flashes_suppresses_the_flash() -> void:
	feel.reduce_flashes = true
	var fx := reveal({"crit": true, "result": "success", "kind": "check"}, [make_die("d20", "dragons_hoard")])
	assert_false("Nat20Flash" in fx, "no flash light")
	assert_eq(named("Flash") + named("Nat20Flash"), 0, "not from the celebration either")
	assert_true("Nat20Ring" in fx and "Nat20Sparks" in fx, "the rest of the burst stays")
	assert_eq(feel.last_reveal["cue"], "roll.nat20")
	fx = reveal({"kind": "damage", "damage_type": "lightning"}, [make_die("d8", "ivory_scholar")])
	assert_eq(named("Flash"), 0, "lightning damage doesn't flash either")
	feel.reduce_flashes = false
	if not feel.is_reduced_flashes():
		fx = reveal({"crit": true, "result": "success", "kind": "check"}, [make_die("d20", "dragons_hoard")])
		assert_true("Nat20Flash" in fx, "flashes are back when allowed")


func test_six_players_revealing_at_once_stay_within_caps() -> void:
	for c: Node in fake.fx_root.get_children():
		c.free()
	var cap := int(feel._tier()["max_lights"])
	for r in range(6):
		var die := make_die("d20", "jade_temple", "p%d" % r)
		die.global_position = Vector3(r * 0.5 - 1.25, 0.3, 0)
		fake.outcome_revealed.emit("p%d" % r, {"result": "success", "kind": "death_save"}, [die])
	var lights := 0
	var rings: Array[MeshInstance3D] = []
	for n: Node in fake.fx_root.get_children():
		if n is OmniLight3D:
			lights += 1
		if String(n.name).begins_with("SuccessRing"):
			rings.append(n)
	assert_true(lights <= cap, "at most the tier's lights (%d of %d)" % [lights, cap])
	assert_eq(rings.size(), 6)
	assert_eq(rings[0].material_override, rings[5].material_override, "the rings share one material")
	assert_eq(rings[0].mesh, rings[5].mesh, "and one mesh")
	feel.set_quality("low")
	for c: Node in fake.fx_root.get_children():
		c.free()
	for r in range(6):
		fake.outcome_revealed.emit("p%d" % r, {"crit": true, "kind": "attack"}, [make_die("d20", "jade_temple", "p%d" % r)])
	for n: Node in fake.fx_root.get_children():
		assert_false(n is OmniLight3D, "no lights on Low")
	assert_eq(named("Nat20Ring"), 6, "every natural 20 still gets its burst")
	assert_true(named("Slash") < 6, "extras beyond the Low cap are dropped (%d slashes)" % named("Slash"))


func test_reduced_motion_reveals_without_moving() -> void:
	fake.reduced_motion = true
	var fx := reveal({"crit": true, "result": "success", "kind": "attack"}, [make_die("d20", "dragons_hoard")])
	assert_false("Nat20Sparks" in fx, "no flying sparks")
	assert_true("Nat20Ring" in fx, "a soft glow instead: %s" % [fx])
	assert_true("KindFade" in fx, "and a fade for the kind of roll")
	assert_false("Slash" in fx, "not a moving slash")
	assert_eq(feel.last_reveal["cue"], "roll.nat20", "the fanfare still plays")


func test_dm_asked_and_combat_rolls_are_marked() -> void:
	var fx := reveal({"result": "success", "kind": "skill", "requested": true}, [make_die("d20", "jade_temple")])
	assert_true("DmSeal" in fx, "the DM's call lands a seal: %s" % [fx])
	assert_eq(feel.last_reveal["context"], "dm")
	fx = reveal({"result": "", "kind": "check", "source": "dm"}, [make_die("d20", "jade_temple")])
	assert_true("DmSeal" in fx, "also with a hidden DC")
	fx = reveal({"result": "success", "kind": "attack"}, [make_die("d20", "jade_temple")])
	assert_true("CombatRing" in fx and "Slash" in fx, "an attack is a fight roll: %s" % [fx])
	assert_false("DmSeal" in fx)
	fx = reveal({"result": "failure", "kind": "save", "in_combat": true}, [make_die("d20", "jade_temple")])
	assert_true("CombatRing" in fx, "a save in a fight too")
	fx = reveal({"kind": "custom"}, [make_die("d6", "jade_temple")])
	assert_eq(feel.last_reveal["context"], "other")
	assert_false("DmSeal" in fx or "CombatRing" in fx, "other rolls stay clean: %s" % [fx])


func test_floor_effects_sit_on_the_felt_pile() -> void:
	assert_almost(feel._floor_y(), 0.0, 0.0001, "flat cloth: the floor itself")
	var board := DiceBoard.new()
	board.pile = MeshInstance3D.new()
	board.set("_pile_shells", 6)
	board.pile_material = ShaderMaterial.new()
	board.pile_material.shader = DiceBoard.PILE_SHADER
	board.pile_material.set_shader_parameter("pile", 0.03)
	fake.board = board
	await wait_frames(1)
	assert_almost(feel._floor_y(), 0.03, 0.001, "on a pile, the tips of the fibres")
	var die := make_die("d20", "jade_temple")
	fake.throw_started.emit("p1", [die])
	await wait_frames(2)
	var shadow: MeshInstance3D = null
	for c: Node in fake.fx_root.get_children():
		if String(c.name).begins_with("ContactShadow"):
			shadow = c
	assert_true(shadow.global_position.y > 0.028, "the shadow lies on top of the pile, not among its fibres")
	var fx := reveal({"result": "success", "kind": "check"}, [die])
	var ring: Node3D = null
	for c: Node in fake.fx_root.get_children():
		if String(c.name).begins_with("SuccessRing"):
			ring = c
	assert_true(ring != null and ring.global_position.y > 0.03, "and so do the outcome rings: %s" % [fx])
	fake.board = null
	board.pile.free()
	board.free()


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
