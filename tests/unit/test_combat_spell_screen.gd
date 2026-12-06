extends TestCase
## Spells and area templates from the battle screen (D2-SYS-13, D2-SYS-55): the wizard's panel lists her spells
## with a button per slot level (upcasting is the higher one); an area template placed on the board during the
## fight ticks the creatures it covers, hidden ones too on the DM's screen; pressing Burning Hands then makes
## one save for all of them. Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var wiz := ""
var screen: CombatScreen


func before_each() -> void:
	s = Kit.store()
	wiz = Kit.pc(s, "Sample Wizard", "p1", {"classes": [{"id": "wizard", "level": 3}],
		"abilities": {"str": 8, "dex": 14, "con": 12, "int": 16, "wis": 12, "cha": 10},
		"inventory": [{"uid": "itm_q", "item": "quarterstaff", "equipped": true}],
		"spellcasting": {"known": ["fire_bolt", "burning_hands", "magic_missile"], "prepared": ["burning_hands", "magic_missile"]}})
	Kit.map(s)
	Kit.token(s, "wiz", [2.5, 2.5], {"name": "Sample Wizard", "owner": "p1"})
	Kit.token(s, "g1", [4.5, 2.5], {"name": "Goblin"})
	Kit.token(s, "g2", [4.5, 3.5], {"name": "Goblin 2", "hidden": true})
	Kit.token(s, "g3", [9.5, 9.5], {"name": "Goblin 3"})
	var specs: Array = []
	var n := 20
	for t: String in ["wiz", "g1", "g2", "g3"]:
		specs.append(CombatRunner.token_spec(s.state, "m", t).merged({"init": n}))
		n -= 1
	assert_ok(Kit.start(s, specs))


func after_each() -> void:
	if screen != null and is_instance_valid(screen):
		screen.queue_free()
	screen = null
	for d: Node in tree.get_nodes_in_group(Modal.OPEN_GROUP):
		d.queue_free()


func _open(faces: Array[int]) -> void:
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload)
	var undo := func() -> Result: return Kit.undo(s)
	var link := CombatLink.new(s, send, {"id": "dm", "role": "dm"}, CombatDice.scripted(faces), undo)
	screen = CombatScreen.new()
	screen.params = {"link": link, "play_cue": func(_what: String) -> void: pass}
	tree.root.add_child(screen)
	screen.on_enter()
	await wait_frames(2)


func test_the_panel_lists_spells_with_slot_buttons() -> void:
	await _open([10])
	var names := PackedStringArray()
	for b: Node in screen.panel.find_children("Spell_*", "Button", true, false):
		names.append(String(b.name))
	var all := " ".join(names)
	assert_has(all, "Spell_fire_bolt_0")
	assert_has(all, "Spell_magic_missile_1")
	assert_has(all, "Spell_magic_missile_2", "upcast with a 2nd-level slot")
	assert_false(all.contains("Spell_burning_hands_0"))


func test_a_template_ticks_who_it_covers_and_burning_hands_saves_them_all() -> void:
	# Saves: Goblin 5, Goblin 2 18 (+2 each, DC 13); then 3d6 = 2 + 2 + 2.
	await _open([5, 18, 2, 2, 2])
	assert_ok(Kit.run(s, TableModule.TEMPLATE_CREATE, {"map": "m", "template": {"shape": "cube", "x": 4.0, "y": 3.0, "size": 10.0, "dir": 0.0}}))
	await wait_frames(2)
	var ticked: Array = screen.tracker.targets
	assert_true(ticked.has(Kit.id_of(s, "Goblin")), "the goblin in the area")
	assert_true(ticked.has(Kit.id_of(s, "Goblin 2")), "the hidden one too, on the DM's screen")
	assert_false(ticked.has(Kit.id_of(s, "Goblin 3")), "not the one outside")
	var btn := screen.panel.find_child("Spell_burning_hands_1", true, false) as Button
	assert_not_null(btn)
	btn.pressed.emit()
	await wait_frames(2)
	assert_eq(int(Kit.hp(s, "Goblin")["cur"]), 1, "failed the save: 6 fire")
	assert_eq(int(Kit.hp(s, "Goblin 2")["cur"]), 4, "saved: 3")
	assert_eq(int(Kit.hp(s, "Goblin 3")["cur"]), 7, "outside the area")
