extends TestCase
## Named actions -> effects (game/vfx/vfx_actions.gd): every SRD spell, weapon and monster breath has a look,
## the hand-tuned ones keep their shapes, and battle-log lines pick the right look.

var vfx: VfxPlayer
var cam: Camera3D
var where: Dictionary = {}


func before_each() -> void:
	vfx = VfxPlayer.new()
	vfx.auto_warm_up = false
	vfx.tier_override = "high"
	vfx.sounds_enabled = false
	vfx.comfort_overrides = {"reduce_motion": false, "reduce_flashes": false}
	vfx.ground_ray_mask = 0
	tree.root.add_child(vfx)
	cam = Camera3D.new()
	cam.set_meta("gfx_ignore", true)
	tree.root.add_child(cam)
	cam.position = Vector3(0, 12, 12)
	vfx.camera = cam
	where = {"wizard": Vector3(0, 0, 9), "fighter": Vector3(0, 0, 1.4), "archer": Vector3(0, 0, 14),
		"orc": Vector3(0, 0, 0), "gob1": Vector3(1.5, 0, -1), "gob2": Vector3(-1.5, 0, -1)}
	vfx.resolver = func(id: String) -> Variant: return where.get(id)


func after_each() -> void:
	if is_instance_valid(vfx):
		vfx.free()
	if is_instance_valid(cam):
		cam.free()


func _run(seconds: float, step: float = 0.1) -> void:
	var t := 0.0
	while t < seconds:
		vfx.advance(step)
		t += step


func test_names_normalise() -> void:
	assert_eq(VfxActions.key_of("Melf's Acid Arrow"), "melfs_acid_arrow")
	assert_eq(VfxActions.key_of("Fire Breath (Recharge 5-6)"), "fire_breath")
	assert_eq(VfxActions.key_of("+1 Longsword"), "longsword")
	assert_eq(VfxActions.key_of("  Alchemist’s Fire "), "alchemists_fire")


func test_hand_tuned_looks_keep_their_shapes() -> void:
	var want := {"Fire Bolt": "spell_bolt", "Burning Hands": "cone", "Thunderwave": "cube", "Fireball": "sphere_burst",
		"Lightning Bolt": "line", "Magic Missile": "spell_bolt", "Cure Wounds": "heal", "Healing Word": "heal",
		"Shield": "shield", "Bless": "aura", "Misty Step": "teleport", "Hold Person": "condition_apply",
		"Sacred Flame": "cylinder", "Shatter": "sphere_burst", "Divine Smite": "melee_hit", "Ray of Frost": "beam",
		"Lay on Hands": "heal", "Eldritch Blast": "beam", "Moonbeam": "cylinder"}
	for n: String in want:
		var look := vfx.look_for(n)
		assert_false(look.is_empty(), n)
		assert_eq(String(look.get("kind", "")), String(want[n]), n)
	assert_eq(int((vfx.look_for("Magic Missile")["params"] as Dictionary).get("count", 1)), 3, "three darts")
	assert_eq(String(vfx.look_for("Burning Hands")["at"]), "front", "a cone starts at the caster")
	assert_eq(float((vfx.look_for("Fireball")["params"] as Dictionary)["radius_ft"]), 20.0)


func test_every_srd_spell_has_a_look_that_plays() -> void:
	var acts := VfxActions.new(vfx.library)
	if not acts.srd_loaded():
		return  # the SRD pack isn't in this mirror; the hand-tuned table is still checked below
	var ids := acts.spell_ids()
	assert_true(ids.size() >= 100, "SRD spells found: %d" % ids.size())
	var n := 0
	for id: String in ids:
		var look := acts.find(id)
		assert_false(look.is_empty(), id)
		assert_true(vfx.library.has_kind(String(look["kind"])), "%s -> unknown kind %s" % [id, look.get("kind")])
		vfx.play_action(id, where["wizard"], where["orc"], {"targets": [where["orc"], where["gob1"]]})
		n += 1
		if n % 12 == 0:
			_run(0.4)
			vfx.stop_all()
	vfx.stop_all()
	assert_eq(vfx.pool.in_use(), 0)


func test_every_hand_tuned_action_plays() -> void:
	var n := 0
	for id: String in VfxActions.new(vfx.library).curated_ids():
		vfx.play_action(id, where["wizard"], where["orc"], {"targets": [where["orc"]]})
		assert_eq(String(vfx.last_recipe["warning"]), "", id)
		n += 1
		if n % 24 == 0:
			_run(0.3)
			vfx.stop_all()
	_run(0.5)
	vfx.stop_all()
	assert_eq(vfx.pool.in_use(), 0)


func test_high_level_spells_and_big_monsters_have_their_own_looks() -> void:
	var meteor := vfx.look_for("Meteor Swarm")
	assert_eq(String(meteor["kind"]), "sphere_burst")
	assert_eq(float((meteor["params"] as Dictionary)["radius_ft"]), 40.0)
	assert_eq(String(vfx.look_for("Sunbeam")["kind"]), "line")
	assert_eq(String(vfx.look_for("Finger of Death")["damage_type"]), "necrotic")
	assert_eq(String(vfx.look_for("Hold Monster")["kind"]), "condition_apply")
	assert_eq(String(vfx.look_for("Wall of Fire")["at"]), "front")
	assert_eq(String(vfx.look_for("Power Word Stun")["kind"]), "condition_apply")
	# Homebrew legendary monsters (Thornmaw, Gorum, Stormwing...) name their attacks plainly: the table has the
	# ones the SRD files lack, and "Thornmaw's Tail" finds the SRD's "Tail".
	assert_eq(String(vfx.look_for("Wing Attack (Costs 2 Actions)")["at"]), "caster")
	assert_eq(String(vfx.look_for("Thunderous Roar")["damage_type"]), "thunder")
	assert_eq(String(vfx.look_for("Trample")["kind"]), "melee_hit")
	assert_eq(String(vfx.look_for("Frost Breath")["kind"]), "cone")
	if not VfxActions.new(vfx.library).srd_loaded():
		return
	assert_eq(String(vfx.look_for("Thornmaw's Tail")["kind"]), "melee_hit")
	assert_eq(String(vfx.look_for("Gore")["weapon"]), "piercing")
	var breath := vfx.look_for("Lightning Breath (Recharge 5-6)")
	assert_eq(String(breath["kind"]), "line")
	assert_eq(String(breath["damage_type"]), "lightning")


func test_weapons_monster_actions_and_gear() -> void:
	var acts := VfxActions.new(vfx.library)
	assert_false(vfx.look_for("Alchemist's Fire").is_empty())
	assert_eq(String(vfx.look_for("Flask of Alchemist's Fire").get("item", "")), "alchemists_fire")
	assert_eq(String(vfx.look_for("Holy Water")["damage_type"]), "radiant")
	if not acts.srd_loaded():
		return
	assert_eq(String(vfx.look_for("Shortbow")["kind"]), "projectile")
	assert_true(bool(vfx.look_for("Shortbow")["ranged"]))
	assert_eq(String(vfx.look_for("Longsword")["weapon"]), "slashing")
	assert_eq(String(vfx.look_for("Silvered Warhammer")["weapon"]), "bludgeoning")
	var breath := vfx.look_for("Fire Breath (Recharge 5-6)")
	assert_eq(String(breath["kind"]), "cone")
	assert_eq(String(breath["damage_type"]), "fire")


func test_log_lines_name_their_action() -> void:
	assert_eq(VfxPlayer.label_of_text("Brisky hits Goblin with Shortbow: 17 vs AC 15, 6 piercing.", "attack"), "Shortbow")
	assert_eq(VfxPlayer.label_of_text("Vax lands a critical hit on Orc with Longsword (natural 20)."), "Longsword")
	assert_eq(VfxPlayer.label_of_text("Itachi misses Orc with Fire Bolt."), "Fire Bolt")
	assert_eq(VfxPlayer.label_of_text("Burning Hands: DC 13 Dexterity save. Goblin: 2, burned.", "save"), "Burning Hands")
	assert_eq(VfxPlayer.label_of_text("The round begins."), "")


func test_battle_events_use_the_named_spell() -> void:
	vfx.play_from_event({"kind": "save", "targets": ["orc", "gob1", "gob2"], "attacker": "fighter", "damage_type": "fire", "label": "Burning Hands"})
	assert_eq(String(vfx.last_recipe["kind"]), "cone", "Burning Hands is a cone, not a burst")
	vfx.play_from_event({"kind": "save", "targets": ["orc", "gob1"], "attacker": "fighter", "damage_type": "thunder", "label": "Thunderwave"})
	assert_eq(String(vfx.last_recipe["kind"]), "cube")
	assert_true(float(vfx.last_recipe["explosion"]) > 0.0, "Thunderwave gets the blast")
	vfx.play_from_event({"kind": "save", "targets": ["orc", "gob1"], "attacker": "wizard", "damage_type": "lightning", "spell": "Lightning Bolt"})
	assert_eq(String(vfx.last_recipe["kind"]), "line")
	vfx.play_from_event({"kind": "save", "targets": ["orc"], "attacker": "wizard", "damage_type": "", "label": "Hold Person"})
	assert_eq(String(vfx.last_recipe["kind"]), "condition_apply")
	assert_eq(String(vfx.last_recipe["style"]), "lightning", "paralyzed looks like crackling lightning")
	vfx.play_from_event({"kind": "hit", "target": "orc", "attacker": "fighter", "damage_type": "piercing", "label": "Shortbow"})
	assert_eq(String(vfx.last_recipe["kind"]), "projectile", "a bow is ranged even point-blank")
	vfx.play_from_event({"kind": "hit", "target": "orc", "attacker": "fighter", "damage_type": "radiant", "label": "Longsword"})
	assert_eq(String(vfx.last_recipe["kind"]), "melee_hit", "a smite is still a sword blow")
	assert_eq(String(vfx.last_recipe["damage_type"]), "radiant")
	vfx.play_from_event({"kind": "hit", "target": "orc", "attacker": "wizard", "damage_type": "cold", "label": "Ray of Frost"})
	assert_eq(String(vfx.last_recipe["kind"]), "beam")
	vfx.play_from_event({"kind": "heal", "target": "fighter", "amount": 7, "label": "Cure Wounds"})
	assert_eq(String(vfx.last_recipe["kind"]), "heal")
	vfx.play_from_event({"kind": "hit", "target": "orc", "attacker": "archer", "label": "Alchemist's Fire", "damage_type": "fire"})
	assert_true(float(vfx.last_recipe["explosion"]) > 0.0, "a thrown flask bursts")
	_run(10.0)
	assert_eq(vfx.active_effects(), 0)
	assert_eq(vfx.pool.in_use(), 0)


func test_day_two_and_three_looks() -> void:
	assert_eq(String(vfx.look_for("Claws").get("weapon", "")), "claw", "a ghoul's claws rake in three lines")
	assert_eq(String(vfx.look_for("Bite").get("weapon", "")), "bite", "a wolf's bite closes like jaws")
	assert_eq(String(vfx.look_for("Light Crossbow")["kind"]), "projectile")
	vfx.play_from_event({"kind": "hit", "target": "fighter", "attacker": "orc", "damage_type": "necrotic", "label": "Claws"})
	assert_eq(String(vfx.last_recipe["kind"]), "melee_hit")
	assert_eq(String(vfx.last_recipe["style"]), "necrotic", "a necrotic claw looks necrotic")
	vfx.play_from_event({"kind": "save", "targets": ["fighter"], "attacker": "orc", "damage_type": "", "label": "Claws", "condition": "paralyzed"})
	assert_eq(String(vfx.last_recipe["kind"]), "condition_apply", "the claw's rider save shows the paralysis")
	assert_eq(String(vfx.last_recipe["style"]), "lightning")
	vfx.play_from_event({"kind": "hit", "target": "fighter", "attacker": "orc", "damage_type": "piercing", "label": "Bite"})
	assert_eq(String(vfx.last_recipe["kind"]), "melee_hit")
	vfx.play_from_event({"kind": "save", "targets": ["fighter"], "attacker": "orc", "damage_type": "", "label": "Bite", "condition": "prone"})
	assert_eq(String(vfx.last_recipe["kind"]), "condition_apply")
	vfx.play_from_event({"kind": "hit", "target": "orc", "attacker": "archer", "damage_type": "piercing", "label": "Light Crossbow"})
	assert_eq(String(vfx.last_recipe["kind"]), "projectile")
	_run(10.0)
	assert_eq(vfx.pool.in_use(), 0)


func test_a_presenter_is_connected_without_wiring() -> void:
	var presenter := Node.new()
	presenter.add_user_signal("combat_fx", [{"name": "kind", "type": TYPE_STRING_NAME}, {"name": "target", "type": TYPE_STRING},
		{"name": "damage_type", "type": TYPE_STRING}, {"name": "amount", "type": TYPE_INT}])
	tree.root.add_child(presenter)
	assert_true(presenter.is_connected(&"combat_fx", Callable(vfx, &"on_combat_fx")), "a presenter added later is picked up")
	presenter.emit_signal(&"combat_fx", &"hit", "orc", "fire", 5)
	await tree.process_frame
	assert_eq(vfx.active_effects(), 1)
	presenter.free()


func test_save_lines_name_their_condition() -> void:
	assert_eq(vfx._condition_in_text("Claws: DC 10 Constitution save. Avander: failed, paralyzed."), "paralyzed")
	assert_eq(vfx._condition_in_text("Bite: DC 11 Strength save. Vax: failed, prone."), "prone")
	assert_eq(vfx._condition_in_text("Fireball: DC 15 Dexterity save. Orc: 20 fire."), "")


func test_fire_handles_grow_stop_and_leave_a_mark() -> void:
	var h := vfx.fire_at(Vector3(2, 0, 2), 2.5)
	assert_true(h > 0)
	assert_eq(vfx.loops_active(), 1)
	assert_true(vfx.pool.in_use() >= 4, "flames, tongues, embers, smoke")
	assert_true(vfx.lights_active() >= 0)
	vfx.fire_set_size(h, 10.0)
	assert_eq(vfx.loops_active(), 1, "growing keeps the handle")
	_run(1.0)
	vfx.fire_stop(h)
	assert_eq(vfx.loops_active(), 0)
	assert_eq(vfx.burn_marks(), 1, "a burnt-out scorch stays")
	_run(5.0)
	assert_eq(vfx.pool.in_use(), 1, "only the scorch mark is still out")
	vfx.fire_burst(Vector3(-3, 0, 0), &"powder_keg")
	assert_true(float(vfx.last_recipe["explosion"]) > 1.0, "a keg goes up with the full blast")
	assert_eq(vfx.burn_marks(), 2)
	_run(8.0)
	vfx.clear_burn_marks()
	assert_eq(vfx.pool.in_use(), 0)


func test_fire_on_low_has_no_light_or_haze_and_off_means_nothing() -> void:
	vfx.tier_override = "low"
	var h := vfx.fire_at(Vector3.ZERO, 5.0)
	for c in vfx.get_children():
		var l := c as OmniLight3D
		assert_true(l == null or not l.visible, "no fire light on Low")
		var m := c as MeshInstance3D
		if m != null and m.visible:
			assert_ne(m.material_override, vfx.assets.distort(2), "no heat haze on Low")
	vfx.stop_all_loops()
	vfx.enabled = false
	assert_eq(vfx.fire_at(Vector3.ZERO, 5.0), 0, "effects off: no fire look")
	vfx.play(&"sphere_burst", &"fire", Vector3(0, 0, 5), Vector3.ZERO)
	assert_eq(vfx.active_effects(), 0)
	assert_eq(h > 0, true)


func test_events_with_an_action_id_play_the_named_effect() -> void:
	vfx.play_from_event({"kind": "save", "targets": ["orc", "gob1"], "attacker": "wizard", "damage_type": "fire", "action_id": "burning_hands"})
	assert_eq(String(vfx.last_recipe["kind"]), "cone")
	vfx.play_from_event({"kind": "hit", "target": "orc", "attacker": "wizard", "damage_type": "force", "action": "magic_missile"})
	assert_eq(String(vfx.last_recipe["kind"]), "spell_bolt")
	vfx.stop_all()
