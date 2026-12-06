extends TestCase
## Opportunity attacks (Phase 8): reach from the stat block or the weapon, and a move that leaves an enemy's
## reach tells the DM who may strike, unless that enemy has no reaction left or can't act.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var pc := ""


func before_each() -> void:
	s = Kit.store()
	pc = Kit.pc(s)
	Kit.map(s)
	Kit.token(s, "hero", [2.5, 2.5], {"name": "Hero", "owner": "p1"})
	Kit.token(s, "gob", [3.5, 2.5], {"name": "Goblin"})
	Kit.token(s, "drake", [8.5, 8.5], {"name": "Young Red Dragon", "size": "large"})
	var specs: Array = []
	for t: String in ["hero", "gob", "drake"]:
		specs.append(CombatRunner.token_spec(s.state, "m", t).merged({"init": 10}))
	assert_ok(Kit.start(s, specs))


func _path(points: Array) -> Array:
	var out: Array = []
	for p: Variant in points:
		out.append(Vector2(float((p as Array)[0]), float((p as Array)[1])))
	return out


func test_reach_comes_from_the_attacks() -> void:
	assert_eq(CombatReach.reach_ft(s.state, Kit.named(s, "Goblin")), 5)
	assert_eq(CombatReach.reach_ft(s.state, Kit.named(s, "Young Red Dragon")), 10, "Bite, reach 10 ft.")
	assert_eq(CombatReach.reach_ft(s.state, Kit.named(s, "Hero")), 5)


func test_leaving_reach_provokes_and_staying_close_does_not() -> void:
	var me := Kit.id_of(s, "Hero")
	var away := CombatReach.opportunity_attacks(s.state, me, _path([[2.5, 2.5], [1.5, 2.5], [0.5, 2.5]]))
	assert_eq(away.size(), 1)
	assert_eq(String(away[0]["attacker"]), Kit.id_of(s, "Goblin"))
	assert_eq(String(away[0]["text"]), "Hero leaves Goblin's reach: Goblin may make an opportunity attack (its reaction).")
	var around := CombatReach.opportunity_attacks(s.state, me, _path([[2.5, 2.5], [2.5, 3.5], [3.5, 3.5]]))
	assert_true(around.is_empty(), "moving around it, still within 5 ft.")


func test_no_reaction_or_no_way_to_act_means_no_attack() -> void:
	var me := Kit.id_of(s, "Hero")
	var gob := Kit.id_of(s, "Goblin")
	var away := _path([[2.5, 2.5], [1.5, 2.5]])
	assert_ok(Kit.run(s, CombatModule.ECONOMY, {"id": gob, "what": "reaction", "value": 0}))
	assert_true(CombatReach.opportunity_attacks(s.state, me, away).is_empty(), "its reaction is used")
	assert_ok(Kit.run(s, CombatModule.ECONOMY, {"id": gob, "what": "reaction", "value": 1}))
	assert_ok(Kit.run(s, CombatModule.CONDITION_ADD, {"target": gob, "condition": "paralyzed"}))
	assert_true(CombatReach.opportunity_attacks(s.state, me, away).is_empty(), "paralyzed: incapacitated")


func test_from_a_move_event_and_monsters_dont_provoke_each_other() -> void:
	var payload := {"map": "m", "id": "hero", "from": {"x": 2.5, "y": 2.5}, "path": [[1.5, 2.5]], "to": {"x": 1.5, "y": 2.5}}
	assert_eq(CombatReach.for_move_event(s.state, payload).size(), 1)
	# The goblin walking away from the dragon: they're on the same side.
	var g := {"map": "m", "id": "gob", "from": {"x": 7.5, "y": 8.5}, "path": [[4.5, 8.5]], "to": {"x": 4.5, "y": 8.5}}
	assert_true(CombatReach.for_move_event(s.state, g).is_empty())
	# Large creatures are measured from their edge: 10 ft. reach covers two squares beyond its own.
	var me := Kit.id_of(s, "Hero")
	var at := TableData.token_pos(TableData.token(s.state, "m", "drake"))
	var left := floorf(at.x - 1.0 + 0.01)   # the dragon's left column of squares
	var row := floorf(at.y - 1.0 + 0.01) + 0.5
	var near_dragon := CombatReach.opportunity_attacks(s.state, me, _path([[left - 1.5, row], [left - 2.5, row]]))
	assert_eq(near_dragon.size(), 1, "from 10 ft. to 15 ft. of the dragon's nearest square")
	var still_near := CombatReach.opportunity_attacks(s.state, me, _path([[left - 0.5, row], [left - 1.5, row]]))
	assert_true(still_near.is_empty(), "5 ft. to 10 ft.: still within its reach")
