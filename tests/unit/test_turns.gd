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
