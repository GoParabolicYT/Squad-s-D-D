extends TestCase
## The battle screen (Phase 8) end to end, with scripted dice: the DM sets up a fight from the screen (the
## party and 2 goblins on one initiative), attacks from the panel, ends the turn, rewinds from the log; a
## player's screen shows nothing hidden; the presenter's sounds and effects hook; "Your turn!" respects
## reduced motion.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var pc := ""
var screen: CombatScreen


func before_each() -> void:
	s = Kit.store()
	pc = Kit.pc(s)


func after_each() -> void:
	if screen != null and is_instance_valid(screen):
		screen.queue_free()
	screen = null
	for d: Node in tree.get_nodes_in_group(Modal.OPEN_GROUP):
		d.queue_free()


func _dm_link(faces: Array[int]) -> CombatLink:
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload)
	var undo := func() -> Result: return Kit.undo(s)
	return CombatLink.new(s, send, {"id": "dm", "role": "dm"}, CombatDice.scripted(faces), undo)


func _player_link(who: String) -> CombatLink:
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload, who, Kit.PLAYER)
	return CombatLink.new(s, send, {"id": who, "role": "player"})


func _open(l: CombatLink) -> void:
	screen = CombatScreen.new()
	screen.params = {"link": l, "play_cue": func(_what: String) -> void: pass}
	tree.root.add_child(screen)
	screen.on_enter()
	await wait_frames(2)


static func _texts(root: Node) -> String:
	var out := PackedStringArray()
	for n: Node in root.find_children("*", "", true, false):
		if n is Label:
			out.append((n as Label).text)
		elif n is RichTextLabel:
			out.append((n as RichTextLabel).get_parsed_text())
		elif n is Button:
			out.append((n as Button).text)
	return "\n".join(out)


func _tick_target(id: String) -> void:
	var row := screen.tracker.list.find_child("Row_" + id, true, false)
	assert_not_null(row, "a row for %s" % id)
	var cb := row.find_children("*", "CheckBox", true, false)[0] as CheckBox
	cb.button_pressed = true


## Party ticked, 2 goblins on one initiative, start: the fighter rolls 15 (+1), the goblins 2 (+2).
func _start_from_setup(l: CombatLink) -> void:
	await _open(l)
	var setup := screen.setup
	assert_not_null(setup, "the setup view shows before a fight")
	for i in setup.monster_list.item_count:
		if String(setup.monster_list.get_item_metadata(i)) == "goblin":
			setup.monster_list.select(i)
	setup.count_field.set_value(2)
	(setup.find_child("AddMonster", true, false) as Button).pressed.emit()
	assert_has(_texts(setup), "2 × Goblin (one initiative)")
	(setup.find_child("Start", true, false) as Button).pressed.emit()
	await wait_frames(2)


func test_the_dm_runs_a_two_goblin_fight_from_the_screen() -> void:
	# Faces: fighter init 15, roll-off 1; goblins 2, roll-off 1; then the longsword: 15 to hit, 5 damage.
	var l := _dm_link([15, 1, 2, 1, 15, 5])
	await _start_from_setup(l)
	assert_true(CombatState.is_active(s.state), "the fight started")
	assert_eq(Kit.current_name(s), "Test Fighter")
	assert_eq(int(Kit.named(s, "Goblin 1")["init"]), 4)
	assert_eq(int(Kit.named(s, "Goblin 2")["init"]), 4, "one initiative for the group")
	var text := _texts(screen)
	assert_has(text, "Goblin 2")
	assert_has(text, "Round 1")
	# Two clicks: tick Goblin 1, press Longsword.
	var g1 := Kit.id_of(s, "Goblin 1")
	_tick_target(g1)
	var sword := screen.panel.find_child("Act_pc_longsword", true, false) as Button
	assert_not_null(sword, "the fighter's longsword is a button")
	sword.pressed.emit()
	await wait_frames(2)
	assert_has(String(Kit.log_of(s, "attack").back()["text"]), "Test Fighter hits Goblin 1 with Longsword")
	assert_true(CombatState.is_defeated(s.state, Kit.named(s, "Goblin 1")), "8 slashing drops a 7 HP goblin")
	assert_has(_texts(screen.log_view), "hits Goblin 1")
	# Next turn skips the fallen goblin.
	(screen.tracker.find_child("NextTurn", true, false) as Button).pressed.emit()
	await wait_frames(2)
	assert_eq(Kit.current_name(s), "Goblin 2")
	# Rewind to before the attack: a confirm, then two undos.
	var attack_tx := String(Kit.log_of(s, "attack").back()["tx"])
	screen.log_view._ask_rewind(attack_tx)
	var dialogs := tree.get_nodes_in_group(Modal.OPEN_GROUP)
	assert_eq(dialogs.size(), 1, "a confirm before rewinding")
	assert_has(_texts(dialogs[0]), "This undoes 2 steps")
	(dialogs[0] as Modal).close(true)
	await wait_frames(2)
	assert_false(CombatState.is_defeated(s.state, Kit.named(s, "Goblin 1")), "the attack is undone")
	assert_eq(Kit.current_name(s), "Test Fighter")


func test_damage_box_and_conditions_for_ticked_targets() -> void:
	var l := _dm_link([15, 1, 2, 1])
	await _start_from_setup(l)
	var g1 := Kit.id_of(s, "Goblin 1")
	var g2 := Kit.id_of(s, "Goblin 2")
	_tick_target(g1)
	_tick_target(g2)
	await wait_frames(1)
	assert_has(screen.target_box.who.text, "Goblin 1, Goblin 2")
	screen.target_box.amount.set_value(3)
	screen.target_box.dtype.select(CombatUi.DAMAGE_TYPES.find("fire"))
	(screen.target_box.find_child("Damage", true, false) as Button).pressed.emit()
	assert_eq(int(CombatState.hp(s.state, Kit.named(s, "Goblin 1"))["cur"]), 4)
	assert_eq(int(CombatState.hp(s.state, Kit.named(s, "Goblin 2"))["cur"]), 4)
	(screen.target_box.find_child("AddCondition", true, false) as Button).pressed.emit()
	assert_true(CombatState.has_condition(s.state, Kit.named(s, "Goblin 2"), String(CombatUi.picked(screen.target_box.condition))))


func test_a_players_screen_shows_nothing_hidden() -> void:
	var dm := _dm_link([15, 1, 2, 1, 9, 1])
	var specs: Array = [CombatRunner.character_spec(pc)]
	specs.append_array(CombatRunner.monster_specs("goblin", 2, true))
	assert_ok(dm.runner.start(specs))
	assert_ok(dm.runner.add([{"monster": "ogre", "name": "Lurker_Q7Z", "hidden": true}]))
	await _open(_player_link("p1"))
	var text := _texts(screen)
	assert_has(text, "Test Fighter")
	assert_has(text, "Goblin 1")
	assert_false(text.contains("Lurker_Q7Z"), "an unrevealed combatant")
	assert_false(text.contains("7 / 7"), "a goblin's hidden HP")
	assert_false(text.contains("leather armor, shield"), "a goblin's stat block")
	assert_has(text, "End my turn")
	assert_null(screen.target_box, "players get no damage box")
	assert_false(screen.end_button.visible)


func test_presenter_sounds_effects_and_your_turn() -> void:
	var dm := _dm_link([2, 1, 15, 1, 18, 3])
	var specs: Array = [CombatRunner.character_spec(pc)]
	specs.append_array(CombatRunner.monster_specs("goblin", 1, false))
	var p := CombatPresenter.new()
	tree.root.add_child(p)
	p.play_cue = func(_what: String) -> void: pass
	p.bind(s, {"id": "p1", "role": "player"})
	var fx: Array = []
	var turns: Array = []
	p.combat_fx.connect(func(kind: StringName, target: String, dtype: String, amount: int) -> void: fx.append([kind, target, dtype, amount]))
	p.your_turn.connect(func(id: String) -> void: turns.append(id))
	assert_ok(dm.runner.start(specs))
	assert_has(p.cues, "turn.initiative")
	assert_eq(Kit.current_name(s), "Goblin")
	# The goblin (roll hidden from players) hits: 18 + 4 vs AC 16, 3 + 2 slashing.
	var gob := Kit.named(s, "Goblin")
	assert_ok(dm.runner.attack(String(gob["id"]), Kit.id_of(s, "Test Fighter"), MonsterStats.find_action(gob["stat"], "Scimitar")))
	assert_eq(fx.size(), 1)
	assert_eq(fx[0], [&"hit", Kit.id_of(s, "Test Fighter"), "slashing", 5])
	assert_has(p.cues, "combat.hit")
	assert_has(p.cues, "damage.slashing")
	assert_ok(dm.runner.next_turn())
	assert_eq(turns, [Kit.id_of(s, "Test Fighter")], "the player's turn")
	assert_has(p.cues, "turn.yours")
	var before := p.cues.size()
	assert_ok(Kit.undo(s))
	assert_eq(p.cues.size(), before, "undo plays nothing")
	p.queue_free()


func test_your_turn_banner_respects_reduced_motion() -> void:
	var was: Variant = Settings.get_value("access/reduce_motion")
	Settings.set_value("access/reduce_motion", true)
	var b := YourTurnBanner.new()
	tree.root.add_child(b)
	b.show_turn("Test Fighter")
	assert_true(b.visible)
	assert_eq(b.modulate.a, 1.0, "no fade with reduced motion")
	assert_eq(b.title.text, "Your turn, Test Fighter!")
	b.dismiss()
	assert_false(b.visible, "gone at once")
	Settings.set_value("access/reduce_motion", was)
	b.queue_free()
