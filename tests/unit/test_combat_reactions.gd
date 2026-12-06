extends TestCase
## Opportunity attacks as reaction prompts (core/combat/combat_reactions.gd): when a monster leaves a hero's
## reach, whoever controls the hero is asked; "Use it" makes the attack and spends the hero's reaction;
## monsters' own opportunity attacks stay with the DM.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var pc := ""
var lobby: TableLobby
var desk: TurnDesk
var bridge: CombatReactions
var sam := ""


func before_each() -> void:
	s = Kit.store()
	pc = Kit.pc(s)
	Kit.map(s)
	Kit.token(s, "hero", [2.5, 2.5], {"name": "Hero", "owner": "p1"})
	Kit.token(s, "gob", [3.5, 2.5], {"name": "Goblin"})
	var specs: Array = []
	for t: String in ["hero", "gob"]:
		specs.append(CombatRunner.token_spec(s.state, "m", t).merged({"init": 10}))
	assert_ok(Kit.start(s, specs))
	# The hero sits in seat "s1", held by Sam.
	lobby = TableLobby.new()
	lobby.setup["seats"] = TableSetup.validate_seats([{"id": "s1", "character": "Hero", "player": "Sam"}]).value
	lobby.add_dm("Dee")
	lobby.admit("c_sam00000001", "Sam", "", "")
	sam = String(lobby.person("c_sam00000001")["actor"])
	assert_ok(Kit.run(s, CharacterModule.CLAIM, {"id": pc, "owner": sam, "seat": "s1"}))
	desk = TurnDesk.new()
	bridge = CombatReactions.new(s, desk, lobby, DiceHost.new())


func after_each() -> void:
	bridge = null
	desk = null
	lobby = null
	s = null


func _goblin_walks_away() -> Dictionary:
	return {"map": "m", "id": "gob", "from": {"x": 3.5, "y": 2.5}, "path": [[4.5, 2.5], [5.5, 2.5]], "to": {"x": 5.5, "y": 2.5}}


func test_the_heroes_player_is_asked_and_use_it_makes_the_attack() -> void:
	var ids := bridge.offer_for_move(_goblin_walks_away())
	assert_eq(ids.size(), 1, "the goblin leaves the hero's reach")
	var prompts: Array = desk.view_for(sam, false)["reactions"]
	assert_eq(prompts.size(), 1, "Sam (who controls the hero) is asked")
	assert_has(String((prompts[0] as Dictionary)["text"]), "opportunity attack?")
	assert_ok(desk.answer_reaction(sam, ids[0], &"use"))
	var hero := CombatState.combatant(s.state, Kit.id_of(s, "Hero"))
	assert_eq(int((hero["economy"] as Dictionary)["reaction"]), 0, "the attack happened and spent the hero's reaction")


func test_letting_it_pass_keeps_the_reaction() -> void:
	var ids := bridge.offer_for_move(_goblin_walks_away())
	assert_ok(desk.answer_reaction(sam, ids[0], &"pass"))
	var hero := CombatState.combatant(s.state, Kit.id_of(s, "Hero"))
	assert_eq(int((hero["economy"] as Dictionary).get("reaction", 1)), 1)


func test_a_monsters_opportunity_attack_is_not_a_prompt() -> void:
	var hero_moves := {"map": "m", "id": "hero", "from": {"x": 2.5, "y": 2.5}, "path": [[1.5, 2.5]], "to": {"x": 1.5, "y": 2.5}}
	assert_eq(bridge.offer_for_move(hero_moves).size(), 0, "the goblin's attack stays with the DM's toast")
