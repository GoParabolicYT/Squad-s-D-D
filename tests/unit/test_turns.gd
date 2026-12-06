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


func _two() -> Array:
	return [{"actor": "p_sam", "name": "Sam", "hero": "avander"}, {"actor": "p_kim", "name": "Kim", "hero": "brisky"}]


func test_the_dm_asks_everyone_and_a_group_check_follows_the_half_rule() -> void:
	var r := desk.call_for_rolls(_two(), {"label": "Stealth", "dc": 1, "group": true})
	assert_ok(r)
	var id := String(r.value)
	assert_eq(String(desk.roll_call(id)["status"]), "open")
	assert_eq(notices.filter(func(n: Dictionary) -> bool: return String(n["text"]).contains("Stealth")).size(), 2, "each player is asked")
	assert_ok(desk.answer_call(id, "p_sam"))
	assert_err(desk.answer_call(id, "p_sam"), &"rolled", "once each")
	assert_err(desk.answer_call(id, "p_nobody"), &"not_asked")
	assert_ok(desk.answer_call(id, "p_kim"))
	var call := desk.roll_call(id)
	assert_eq(String(call["status"]), "closed", "closed when everyone has rolled")
	assert_true(bool(call["group_success"]), "DC 1: everyone beats it, so the group succeeds")


func test_secret_rolls_happen_behind_the_screen() -> void:
	notices.clear()
	var id := String(desk.call_for_rolls(_two(), {"label": "Arcana", "secret": true}).value)
	var call := desk.roll_call(id)
	assert_eq(String(call["status"]), "closed", "rolled at once")
	for t: Variant in call["targets"]:
		assert_true((t as Dictionary).has("result"))
	assert_eq(notices.size(), 0, "nobody is told")
	assert_false(JSON.stringify(desk.view_for("p_sam", false)).contains("Arcana"), "and players never see it")
	assert_true(JSON.stringify(desk.view_for("dm", true)).contains("Arcana"))


func test_a_player_sees_only_their_own_row_and_no_hidden_dc() -> void:
	var id := String(desk.call_for_rolls(_two(), {"label": "Perception", "dc": 14, "dc_hidden": true}).value)
	desk.answer_call(id, "p_kim")
	var sam_calls: Array = desk.view_for("p_sam", false)["calls"]
	assert_eq(sam_calls.size(), 1)
	assert_eq((sam_calls[0]["targets"] as Array).size(), 1, "only Sam's own row")
	assert_false((sam_calls[0] as Dictionary).has("dc"))
	assert_ok(desk.close_call(id), "the DM can end it with Sam still to roll")
	assert_err(desk.answer_call(id, "p_sam"), &"no_call")


func test_never_means_the_dice_fall_where_they_fall() -> void:
	desk.fudging = "never"
	var id := String(desk.call_for_rolls(_two(), {"label": "Arcana", "secret": true}).value)
	assert_err(desk.override({"call": id, "who": "p_sam"}, 20), &"no_fudging")


func test_privately_the_dm_may_change_only_hidden_rolls_and_nobody_is_told() -> void:
	desk.fudging = "privately"
	notices.clear()
	var secret := String(desk.call_for_rolls(_two(), {"label": "Arcana", "secret": true}).value)
	assert_ok(desk.override({"call": secret, "who": "p_sam"}, 19, "the plot needs it"))
	assert_eq(int(desk.roll_call(secret)["targets"][0]["result"]["total"]), 19)
	assert_eq(notices.size(), 0, "nobody is told")
	assert_eq(desk.overrides().size(), 1, "but it's in the DM's log")
	assert_false(bool(desk.overrides()[0]["told"]))
	var open := String(desk.call_for_rolls(_two(), {"label": "Perception"}).value)
	desk.answer_call(open, "p_sam")
	assert_err(desk.override({"call": open, "who": "p_sam"}, 1), &"players_see_it", "a roll players saw can't be changed privately")
	assert_false(JSON.stringify(desk.view_for("p_sam", false)).contains("overridden_from"))


func test_openly_any_roll_can_change_and_the_table_is_told() -> void:
	desk.fudging = "openly"
	var id := String(desk.submit("p_sam", "Sam", plan("Climb")).value)
	desk.answer("roll", id, {"label": "Athletics", "dc": 12, "dc_hidden": false})
	desk.player_roll(id)
	var before := int(desk.declaration(id)["roll"]["result"]["total"])
	notices.clear()
	assert_ok(desk.override({"declaration": id, "side": "player"}, 15, "a lucky handhold"))
	var told := notices.filter(func(n: Dictionary) -> bool: return n["to"] == "all" and String(n["text"]).contains("%d → 15" % before))
	assert_eq(told.size(), 1, "the table hears the old and new totals")
	assert_true(bool(desk.declaration(id)["roll"]["beats_dc"]), "and the verdict follows the new total")
	assert_true(JSON.stringify(desk.view_for("p_sam", false)).contains("overridden_from"), "players can see it was changed")


func test_a_reaction_prompt_is_answered_and_the_battle_hears_it() -> void:
	var heard := []
	desk.reaction_answered.connect(func(id: String, actor: String, choice: StringName, trigger: Dictionary) -> void: heard.append([actor, choice, trigger]))
	var id := String(desk.prompt_reaction("p_sam", {"kind": "opportunity_attack", "text": "The guard leaves your reach: opportunity attack?", "trigger": {"target": "guard"}}).value)
	assert_eq((desk.view_for("p_sam", false)["reactions"] as Array).size(), 1, "Sam sees the prompt")
	assert_eq((desk.view_for("p_kim", false)["reactions"] as Array).size(), 0, "Kim doesn't")
	assert_err(desk.answer_reaction("p_kim", id, &"use"), &"not_yours")
	assert_ok(desk.answer_reaction("p_sam", id, &"use"))
	assert_eq(heard.size(), 1)
	assert_eq(heard[0][1], &"use")
	assert_eq((heard[0][2] as Dictionary)["target"], "guard", "the trigger comes back to the battle")
	assert_err(desk.answer_reaction("p_sam", id, &"pass"), &"gone", "answered once")


func test_standing_choices_settle_reactions_without_asking() -> void:
	var heard: Array[StringName] = []
	desk.reaction_answered.connect(func(_i: String, _a: String, choice: StringName, _t: Dictionary) -> void: heard.append(choice))
	assert_ok(desk.set_reaction_pref("p_sam", "shield", "auto"))
	assert_ok(desk.set_reaction_pref("p_sam", "opportunity_attack", "never"))
	desk.prompt_reaction("p_sam", {"kind": "shield"})
	desk.prompt_reaction("p_sam", {"kind": "opportunity_attack"})
	assert_eq(heard, [&"use", &"pass"] as Array[StringName])
	assert_eq((desk.view_for("p_sam", false)["reactions"] as Array).size(), 0, "nothing left to ask")
	assert_err(desk.set_reaction_pref("p_sam", "shield", "sometimes"), &"bad_pref")


func test_silence_lets_a_reaction_pass_when_the_timer_runs_out() -> void:
	var now := [1000]
	desk.clock = func() -> int: return int(now[0])
	var heard: Array[StringName] = []
	desk.reaction_answered.connect(func(_i: String, _a: String, choice: StringName, _t: Dictionary) -> void: heard.append(choice))
	desk.prompt_reaction("p_sam", {"kind": "counterspell", "seconds": 5})
	desk.tick()
	assert_eq(heard.size(), 0, "still time")
	now[0] = 7000
	desk.tick()
	assert_eq(heard, [&"pass"] as Array[StringName], "silence passes")


func test_the_battle_asks_for_a_reaction_and_the_dm_can_answer_for_an_absent_player() -> void:
	var heard: Array[StringName] = []
	desk.reaction_answered.connect(func(_i: String, _a: String, choice: StringName, _t: Dictionary) -> void: heard.append(choice))
	var id := desk.ask_reaction("p_kim", "uncanny_dodge", {"attacker": "ogre"}, 15)
	assert_false(id.is_empty())
	assert_ok(desk.answer_reaction_for(id, &"use"), "Kim is AFK: the DM answers for her")
	assert_eq(heard, [&"use"] as Array[StringName])


func test_the_spotlight_signal_fires_once_per_real_change() -> void:
	var seen: Array[String] = []
	desk.spotlight_changed.connect(func(actor: String, _c: bool) -> void: seen.append(actor))
	desk.set_spotlight("p_sam", true)
	desk.set_spotlight("p_sam", true)
	desk.set_spotlight("p_kim", true)
	assert_eq(seen, ["p_sam", "p_kim"] as Array[String], "the same turn twice is one change")


func test_a_sheet_roll_is_rolled_on_the_host_and_shared() -> void:
	var req := RollRequest.new(&"check", "Athletics", "1d20").add_modifier("Str", 3)
	var r := desk.free_roll("p_sam", "Sam", req.to_dict(), "sam-seed")
	assert_ok(r)
	assert_true(int((r.value as Dictionary)["total"]) >= 4 and int((r.value as Dictionary)["total"]) <= 23)
	assert_false(((r.value as Dictionary)["receipt"] as Dictionary).is_empty(), "with a receipt")
	assert_eq((desk.view_for("p_kim", false)["rolls"] as Array).size(), 1, "the table sees it")
	desk.free_roll("p_sam", "Sam", RollRequest.new(&"check", "Insight", "1d20").to_dict(), "", true)
	var kims: Array = desk.view_for("p_kim", false)["rolls"]
	assert_eq(kims.size(), 2, "the table hears a hidden roll rattle")
	assert_false((kims[1] as Dictionary).has("result"), "but only the roller and the DM see it")
	assert_true(((desk.view_for("p_sam", false)["rolls"] as Array)[1] as Dictionary).has("result"), "Sam sees his own")
	assert_eq((desk.view_for("dm", true)["rolls"] as Array).size(), 2)


func test_a_sheet_button_request_becomes_a_table_roll_and_back() -> void:
	var hook := RollHook.d20("attack", "Longsword", 5, "c1", "attack.longsword", "advantage", "Str +3, prof +2")
	hook["crit_on"] = 19
	var req := SheetRolls.to_request(hook)
	assert_not_null(req)
	assert_eq(String(req.source), "attack")
	assert_eq(req.dice, "1d20")
	assert_eq(req.advantage_state(), 1, "advantage carries over")
	assert_eq(req.crit_range, 19)
	var r := desk.free_roll("p_sam", "Sam", req.to_dict(), "seed")
	assert_ok(r)
	var shown := SheetRolls.to_hook_result(r.value, hook)
	assert_eq(int(shown["total"]), int((r.value as Dictionary)["total"]))
	assert_eq((shown["dice"] as Array).size(), 2, "both d20s with advantage")
	assert_eq((shown["kept"] as Array).size(), 1)
	assert_false(bool(shown["provisional"]), "a table roll, not a local one")
	assert_null(SheetRolls.to_request(RollHook.ability_scores()), "ability scores stay with the builder")


func test_combat_dice_join_the_recent_rolls_and_hidden_ones_only_rattle() -> void:
	var r := RollRequest.new(&"attack", "Ghoul 1: Claws", "1d20").add_modifier("Atk", 4)
	r.actor = "dm"
	var c := desk.dice.commit()
	var res: RollResult = desk.dice.roll(r, int(c["nonce"]), "").value
	desk.note_roll("dm", "DM", res.to_dict(), false)
	var seen: Array = desk.view_for("p_kim", false)["rolls"]
	assert_eq(seen.size(), 1, "players see the battle's rolls")
	assert_eq(String((seen[0] as Dictionary)["label"]), "Ghoul 1: Claws")
	desk.note_roll("dm", "DM", res.to_dict(), true)
	seen = desk.view_for("p_kim", false)["rolls"]
	assert_eq(seen.size(), 2, "a hidden roll still shows that something was rolled")
	var rattle: Dictionary = seen[1]
	assert_true(bool(rattle["hidden"]))
	assert_false(rattle.has("result") or rattle.has("label"), "but no faces and no label")
	assert_true(((desk.view_for("dm", true)["rolls"] as Array)[1] as Dictionary).has("result"), "the DM sees it all")


func test_a_group_roll_is_seen_by_the_whole_table() -> void:
	assert_ok(desk.call_for_rolls([{"actor": "p_sam", "name": "Sam"}, {"actor": "p_kim", "name": "Kim"}], {"label": "Stealth", "dc": 14, "group": true}))
	var id := String((desk.calls_for("dm", true)[0] as Dictionary)["id"])
	assert_ok(desk.answer_call(id, "p_sam", "s"))
	var kim: Dictionary = desk.calls_for("p_kim", false)[0]
	assert_eq((kim["targets"] as Array).size(), 1, "Kim's own entry first, for her Roll button")
	var others: Array = kim["others"]
	assert_eq(String((others[0] as Dictionary)["name"]), "Sam")
	assert_true((others[0] as Dictionary).has("result"), "and she sees Sam's roll")
	var sam_result: Dictionary = (others[0] as Dictionary)["result"]
	assert_false(sam_result.has("outcome") or sam_result.has("margin") or (others[0] as Dictionary).has("beats_dc"), "nothing that gives the hidden DC away")
	var lee: Dictionary = desk.calls_for("p_lee", false)[0]
	assert_eq((lee["targets"] as Array).size(), 0, "Lee wasn't asked")
	assert_eq((lee["others"] as Array).size(), 2, "but watches the group roll")
