extends TestCase
## Turn declarations (core/turns/turn_desk.gd): a player lays out their turn, the DM answers, and private
## plans stay between that player and the DM.

var desk: TurnDesk
var notices: Array[Dictionary] = []


func before_each() -> void:
	desk = TurnDesk.new()
	notices.clear()
	desk.notice.connect(func(to: String, text: String, _k: StringName) -> void: notices.append({"to": to, "text": text}))


func after_each() -> void:
	desk = null  # the lambda above captures this test: drop the desk to break the cycle


func plan(text: String = "Rush the guard", private: bool = false) -> Dictionary:
	return {"intent": text, "private": private, "steps": [{"kind": "move", "text": "to the crates"}, {"kind": "action", "text": "attack the guard"}]}


func test_a_plan_goes_to_the_dm_and_the_answer_comes_back() -> void:
	var r := desk.submit("p_sam", "Sam", plan())
	assert_ok(r)
	var id := String(r.value)
	assert_eq(desk.pending().size(), 1)
	assert_eq(notices[0]["to"], "dm")
	assert_ok(desk.answer("approve", id, {"note": "Roll to hit"}))
	assert_eq(desk.declaration(id)["status"], TurnDesk.APPROVED)
	var to_sam := notices.filter(func(n: Dictionary) -> bool: return n["to"] == "p_sam")
	assert_has(String(to_sam[0]["text"]), "Roll to hit")
	assert_err(desk.answer("approve", "turn_999", {}), &"gone")


func test_the_dm_can_change_a_plan_and_the_player_sees_the_dms_version() -> void:
	var id := String(desk.submit("p_sam", "Sam", plan()).value)
	assert_ok(desk.answer("change", id, {"steps": [{"kind": "move", "text": "only halfway: difficult terrain"}]}))
	var d := desk.declaration(id)
	assert_eq(d["status"], TurnDesk.CHANGED)
	assert_has(TurnDesk.summary(d), "halfway")


func test_resending_replaces_the_open_plan() -> void:
	var first := String(desk.submit("p_sam", "Sam", plan("A")).value)
	desk.answer("revise", first, {"note": "The guard is too far"})
	var second := String(desk.submit("p_sam", "Sam", plan("B")).value)
	assert_eq(desk.declaration(first)["status"], TurnDesk.WITHDRAWN)
	assert_eq(desk.pending().size(), 1)
	assert_eq(desk.pending()[0]["id"], second)


func test_the_turn_budget_is_advice_not_a_refusal() -> void:
	var p := {"intent": "", "steps": [{"kind": "action", "text": "attack"}, {"kind": "action", "text": "attack again (Action Surge)"}, {"kind": "bonus", "text": "Second Wind"}]}
	var r := desk.submit("p_kim", "Kim", p)
	assert_ok(r, "the DM decides, so it still goes through")
	var w: PackedStringArray = desk.declaration(String(r.value))["warnings"]
	assert_eq(w.size(), 1)
	assert_has(w[0], "Action Surge")


func test_empty_and_oversized_plans_are_explained() -> void:
	assert_err(desk.submit("p_sam", "Sam", {"intent": "", "steps": []}), &"empty")
	var many: Array = []
	for i in 20:
		many.append({"kind": "other", "text": "step %d" % i})
	assert_err(desk.submit("p_sam", "Sam", {"steps": many}), &"too_many")


func test_in_combat_only_the_spotlight_may_declare() -> void:
	desk.mode = "combat"
	desk.set_spotlight("p_sam", true)
	assert_err(desk.submit("p_kim", "Kim", plan()), &"not_your_turn")
	assert_ok(desk.submit("p_sam", "Sam", plan()))
	desk.mode = "off"
	assert_err(desk.submit("p_sam", "Sam", plan()), &"off")


func test_private_plans_reach_only_the_author_and_the_dm() -> void:
	var id := String(desk.submit("p_sam", "Sam", plan("SECRET-PICKPOCKET", true)).value)
	desk.answer("approve", id, {})
	assert_false(JSON.stringify(desk.view_for("p_kim", false)).contains("SECRET-PICKPOCKET"), "Kim never gets it")
	assert_true(JSON.stringify(desk.view_for("p_sam", false)).contains("SECRET-PICKPOCKET"))
	assert_true(JSON.stringify(desk.view_for("dm", true)).contains("SECRET-PICKPOCKET"))
	for n in notices:
		if n["to"] == "all":
			assert_false(String(n["text"]).contains("SECRET"), "and no announcement to everyone")


func test_public_plans_are_shared_once_approved() -> void:
	var id := String(desk.submit("p_sam", "Sam", plan("Charge")).value)
	assert_false(JSON.stringify(desk.view_for("p_kim", false)).contains("Charge"), "not while it's only a proposal")
	desk.answer("approve", id, {})
	assert_true(JSON.stringify(desk.view_for("p_kim", false)).contains("Charge"))


func test_roll_for_it_is_sealed_rolled_by_the_host_and_resolved_by_the_dm() -> void:
	var id := String(desk.submit("p_sam", "Sam", plan("Sneak past")).value)
	assert_ok(desk.answer("roll", id, {"label": "Stealth", "dc": 15, "dc_hidden": true, "bonus": 3, "advantage": ["Dim light"]}))
	var d := desk.declaration(id)
	assert_eq(d["status"], TurnDesk.ROLL)
	assert_false(String(d["roll"]["commitment"]).is_empty(), "the roll is sealed before it happens")
	var sam_view := JSON.stringify(desk.view_for("p_sam", false))
	assert_false(sam_view.contains("\"dc\":15"), "a secret DC never reaches the player")
	var rolled := desk.player_roll(id, "player-seed")
	assert_ok(rolled)
	var res: Dictionary = d["roll"]["result"]
	assert_true(int(res["total"]) >= 4 and int(res["total"]) <= 23, "1d20 + 3: %d" % int(res["total"]))
	assert_eq((res["d20_rolls"] as Array).size(), 2, "advantage rolls two d20s")
	assert_false((res["receipt"] as Dictionary).is_empty(), "with a receipt anyone can verify")
	assert_err(desk.player_roll(id), &"no_roll", "each roll happens once")
	assert_true(d["roll"].has("beats_dc"), "the DM sees whether it beat the DC")
	var after := JSON.stringify(desk.view_for("p_sam", false))
	assert_false(after.contains("beats_dc") or after.contains("\"dc\":15"), "the player sees neither the DC nor the verdict, until the DM resolves")
	assert_ok(desk.answer("resolve", id, {"success": false, "note": "A guard turns"}))
	assert_eq(desk.declaration(id)["status"], TurnDesk.DONE)
	assert_false(bool(desk.declaration(id)["success"]))


func test_contested_rolls_compare_and_hide_the_opponent() -> void:
	var id := String(desk.submit("p_sam", "Sam", plan("Shove the guard")).value)
	assert_ok(desk.answer("contested", id, {"label": "Athletics", "opponent": "Guard's Athletics", "opponent_bonus": 2}))
	assert_ok(desk.player_roll(id))
	var spec: Dictionary = desk.declaration(id)["roll"]
	assert_true(spec.has("opposed") and spec.has("wins"))
	var seen := JSON.stringify(desk.view_for("p_sam", false))
	assert_false(seen.contains("opposed"), "the opponent's roll stays with the DM")


func test_let_it_ride_and_hold() -> void:
	var first := String(desk.submit("p_sam", "Sam", plan("Search the room")).value)
	desk.answer("roll", first, {"label": "Investigation", "dc": 12})
	desk.player_roll(first)
	desk.answer("resolve", first, {"success": true})
	var second := String(desk.submit("p_sam", "Sam", plan("Search the next room too")).value)
	assert_ok(desk.answer("ride", second, {"from": first}))
	assert_eq(desk.declaration(second)["status"], TurnDesk.ROLLED, "the earlier roll stands")
	assert_eq(desk.declaration(second)["roll"]["result"]["total"], desk.declaration(first)["roll"]["result"]["total"])
	var third := String(desk.submit("p_kim", "Kim", plan("Wait")).value)
	assert_ok(desk.answer("hold", third, {}))
	assert_eq(desk.declaration(third)["status"], TurnDesk.HELD)
	assert_ok(desk.answer("approve", third, {}), "a held turn can be picked up later")
