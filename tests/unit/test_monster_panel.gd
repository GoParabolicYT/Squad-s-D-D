extends TestCase
## Monster stat panels (Phase 8): the SRD stat block's lines, actions and their summaries, multiattack,
## recharge (rolled at the start of the monster's turn), per-day uses, legendary actions (back on its turn)
## and Legendary Resistance.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore


func before_each() -> void:
	s = Kit.store()


func _line(stat: Dictionary, label: String) -> String:
	for l: Dictionary in MonsterStats.lines(stat):
		if String(l["label"]) == label:
			return String(l["text"])
	return ""


func test_the_goblins_panel() -> void:
	var g := MonsterStats.entry("goblin")
	assert_false(g.is_empty(), "the SRD goblin is loaded")
	assert_eq(_line(g, "Armor Class"), "15 (leather armor, shield)")
	assert_eq(_line(g, "Hit Points"), "7 (2d6)")
	assert_eq(_line(g, "Speed"), "30 ft.")
	assert_eq(_line(g, "Skills"), "Stealth +6")
	assert_eq(_line(g, "Senses"), "darkvision 60 ft., passive Perception 9")
	assert_eq(_line(g, "Challenge"), "1/4 (50 XP)")
	assert_eq(MonsterStats.type_line(g), "Small humanoid (goblinoid), neutral evil")
	var scim := MonsterStats.find_action(g, "Scimitar")
	assert_eq(MonsterStats.action_summary(scim), "+4 to hit, reach 5 ft. · 1d6 + 2 slashing")
	assert_eq(MonsterStats.action_summary(MonsterStats.find_action(g, "Shortbow")), "+4 to hit, range 80/320 ft. · 1d6 + 2 piercing")
	var mods: Array = []
	for a: Dictionary in MonsterStats.abilities(g):
		mods.append(int(a["mod"]))
	assert_eq(mods, [-1, 2, 0, 0, -1, -1])


func test_the_dragons_panel_multiattack_and_recharge() -> void:
	var d := MonsterStats.entry("young_red_dragon")
	assert_eq(_line(d, "Saving Throws"), "Dex +4, Con +9, Wis +4, Cha +8")
	assert_eq(_line(d, "Damage Immunities"), "fire")
	assert_eq(_line(d, "Speed"), "40 ft., climb 40 ft., fly 80 ft.")
	var multi := MonsterStats.multiattack(d)
	assert_eq(multi, [{"name": "Bite", "count": 1}, {"name": "Claw", "count": 2}])
	var uses := MonsterStats.uses(d)
	assert_eq(String(uses["fire_breath"]["recharge"]), "recharge_roll")
	assert_eq(int(uses["fire_breath"]["recharge_on"]), 5)
	assert_has(MonsterStats.action_summary(MonsterStats.find_action(d, "Fire Breath")), "DC 17 Dex save · 16d6 fire · Recharge 5-6")


func test_recharge_is_rolled_at_the_start_of_the_monsters_turn() -> void:
	assert_ok(Kit.start(s, [{"monster": "young_red_dragon", "name": "Dragon", "init": 20}, {"name": "Hero", "init": 10, "hp": 50}]))
	var dragon := Kit.id_of(s, "Dragon")
	assert_ok(Kit.run(s, CombatModule.USES, {"id": dragon, "key": "fire_breath", "used": 1}))
	assert_ok(Kit.run(s, CombatModule.NEXT))  # the hero's turn
	assert_ok(Kit.runner(s, [4]).next_turn())  # the dragon rolls a 4: not yet
	assert_eq(int(Kit.named(s, "Dragon")["uses"]["fire_breath"]["used"]), 1)
	assert_has(String(Kit.log_of(s, "recharge").back()["dm"]), "rolls 4 to recharge Fire Breath: not yet")
	assert_true(bool(Kit.log_of(s, "recharge").back()["secret"]), "the DM's roll, hidden from players")
	assert_ok(Kit.run(s, CombatModule.NEXT))
	assert_ok(Kit.runner(s, [6]).next_turn())
	assert_eq(int(Kit.named(s, "Dragon")["uses"]["fire_breath"]["used"]), 0, "a 6 recharges it")


func test_legendary_actions_come_back_on_its_turn() -> void:
	assert_ok(Kit.start(s, [{"monster": "unicorn", "name": "Unicorn", "init": 20}, {"name": "Hero", "init": 10, "hp": 50}]))
	var uni := Kit.id_of(s, "Unicorn")
	assert_eq(int(Kit.named(s, "Unicorn")["legendary"]["max"]), 3)
	assert_ok(Kit.run(s, CombatModule.NEXT))
	assert_ok(Kit.run(s, CombatModule.LEGENDARY, {"id": uni, "kind": "action", "n": 2, "name": "Shimmering Shield"}))
	assert_err(Kit.run(s, CombatModule.LEGENDARY, {"id": uni, "kind": "action", "n": 2}), &"no_uses")
	assert_has(String(Kit.last_log(s)["text"]), "Unicorn uses a legendary action: Shimmering Shield.")
	assert_ok(Kit.run(s, CombatModule.NEXT))
	assert_eq(int(Kit.named(s, "Unicorn")["legendary"]["used"]), 0, "back at the start of its turn")
	assert_err(Kit.run(s, CombatModule.LEGENDARY, {"id": uni, "kind": "resist"}), &"none")


func test_legendary_resistance_turns_a_failed_save_into_a_success() -> void:
	assert_ok(Kit.start(s, [{"monster": "goblin", "name": "Boss", "init": 20}]))
	var boss := Kit.id_of(s, "Boss")
	# The SRD goblin has no Legendary Resistance: the DM's homebrew boss gets it.
	var c: Dictionary = Kit.named(s, "Boss")
	assert_true((c["legendary_resist"] as Dictionary).is_empty())
	assert_eq(MonsterStats.legendary_resistance({"traits": [{"name": "Legendary Resistance (3/Day)", "text": "..."}]}), {"max": 3, "used": 0})
	assert_ok(Kit.run(s, CombatModule.SAVE, {"targets": [boss], "ability": "wis", "dc": 15, "label": "Hold Person",
		"saves": {boss: Kit.d20(2, -1, &"save")}, "conditions": [{"condition": "paralyzed", "duration": {"kind": "save_ends", "save": {"ability": "wis", "dc": 15}}}]}))
	assert_true(CombatState.has_condition(s.state, Kit.named(s, "Boss"), "paralyzed"), "no Legendary Resistance to spend")


func test_monster_actions_menu_marks_uses_left() -> void:
	assert_ok(Kit.start(s, [{"monster": "young_red_dragon", "name": "Dragon", "init": 20}]))
	var acts := CombatRunner.actions_for(s.state, Kit.named(s, "Dragon"))
	var names: Array = []
	for a: Dictionary in acts:
		names.append(a["name"])
	assert_eq(names, ["Bite", "Claw", "Fire Breath"], "Multiattack is text, not a roll")
	assert_eq(int(acts[2]["uses_left"]), 1)


func test_tactics_hints_for_the_dm() -> void:
	assert_ok(Kit.start(s, [{"monster": "goblin", "name": "Goblin", "init": 15}, {"monster": "young_red_dragon", "name": "Dragon", "init": 10},
		{"monster": "wolf", "name": "Wolf", "init": 5}]))
	var gob := "
".join(CombatTactics.hints(s.state, Kit.named(s, "Goblin")))
	assert_has(gob, "Nimble Escape")
	assert_has(gob, "Ranged: Shortbow (80/320 ft.)")
	var dragon := "
".join(CombatTactics.hints(s.state, Kit.named(s, "Dragon")))
	assert_has(dragon, "Multiattack every turn: Bite ×1, Claw ×2.")
	assert_has(dragon, "Fire Breath is ready")
	var wolf := "
".join(CombatTactics.hints(s.state, Kit.named(s, "Wolf")))
	assert_has(wolf, "Pack Tactics")
	assert_has(wolf, "Int 3")
	assert_ok(Kit.run(s, CombatModule.DAMAGE, {"targets": [Kit.id_of(s, "Wolf")], "amount": 7}))
	assert_has("
".join(CombatTactics.hints(s.state, Kit.named(s, "Wolf"))), "Bloodied (4 / 11)")
	# Players never get them: they're built from the stat block, which never leaves the DM.
	var view := CombatView.project(s.state, {"id": "p1", "role": "player"})
	assert_true(CombatTactics.hints(CombatView.state_for(s.state, {"id": "p1", "role": "player"}), (view["combatants"] as Dictionary)[Kit.id_of(s, "Goblin")]).is_empty())


## D7-SYS-07: after each other creature's turn, the DM's log says a legendary creature may act (not after its own
## turn, not once it has none left or can't act; players never see it).
func test_the_dm_hears_when_a_legendary_action_is_open() -> void:
	assert_ok(Kit.start(s, [{"monster": "unicorn", "name": "Unicorn", "init": 20}, {"name": "Hero", "init": 10, "hp": 50},
		{"name": "Sidekick", "init": 5, "hp": 20}]))
	var uni := Kit.id_of(s, "Unicorn")
	assert_ok(Kit.run(s, CombatModule.NEXT))  # the unicorn's own turn ends: no reminder
	assert_eq(Kit.log_of(s, "legendary_open").size(), 0)
	assert_ok(Kit.run(s, CombatModule.NEXT))  # the hero's turn ends
	assert_has(String(Kit.log_of(s, "legendary_open").back()["dm"]), "Unicorn can take a legendary action now (3 of 3 left this round).")
	assert_true(bool(Kit.log_of(s, "legendary_open").back()["secret"]))
	assert_ok(Kit.run(s, CombatModule.LEGENDARY, {"id": uni, "kind": "action", "n": 3, "name": "Teleport"}))
	assert_ok(Kit.run(s, CombatModule.NEXT))  # the sidekick's turn ends, none left
	assert_eq(Kit.log_of(s, "legendary_open").size(), 1)
