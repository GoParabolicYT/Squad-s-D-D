extends TestCase
## The 2D dice cards: the roll icons (DiceRollIcons), the live roll cards everyone sees (DiceRollCards) and the
## card a player gets when the DM asks for a roll (DiceRequestCard), including its self-managing stack. Fed by
## hand and through the real TurnDesk views; no Net needed.

var _root: Control
var _no_net: Node  # stands in for Net: has no seat, so nothing binds to the live table


func before_each() -> void:
	_root = Control.new()
	_root.size = Vector2(1600, 900)
	tree.root.add_child(_root)
	_no_net = Node.new()


func after_each() -> void:
	if is_instance_valid(_root):
		_root.free()
	if is_instance_valid(_no_net):
		_no_net.free()
	_root = null
	_no_net = null


## A feed entry as DiceTableFeed makes it.
func _e(who: String, actor: String, label: String, source: String, total: int, natural: int, outcome: String, extra: Dictionary = {}) -> Dictionary:
	var faces: Array[Dictionary] = []
	if natural > 0:
		faces.append({"sides": 20, "value": natural, "kept": true})
	for f: Variant in extra.get("faces", []):
		faces.append(f)
	var req := {"source": source, "label": label, "damage_type": str(extra.get("damage_type", "")), "critical": bool(extra.get("critical", false))}
	var result := {"request": req, "total": total, "natural": natural, "crit": natural == 20, "fumble": natural == 1, "outcome": outcome,
		"damage": extra.get("damage", {})}
	return {"key": str(extra.get("key", "k:%s:%s:%d" % [actor, label, total])), "roller_id": actor, "name": who, "label": label, "source": "sheet",
		"hidden": bool(extra.get("hidden", false)), "secret": bool(extra.get("secret", false)), "visible": bool(extra.get("visible", true)),
		"faces": faces, "total": total, "breakdown": "1d20 (%d) + %d = %d" % [natural, total - natural, total], "crit": natural == 20,
		"fumble": natural == 1, "result": result, "receipt": {}, "at": 0, "mine": false}


func _cards() -> DiceRollCards:
	var c := DiceRollCards.attach(_root, _no_net)
	c.comfort_overrides = {"reduce_motion": true}
	return c


func _desk() -> TurnDesk:
	var desk := TurnDesk.new()
	desk.clock = func() -> int: return 1_700_000_000_000
	return desk


## Every Label's and Button's text under a node, and every tooltip, joined.
func _all_text(n: Node) -> String:
	var out := PackedStringArray()
	if n is Label:
		out.append((n as Label).text)
	if n is Button:
		out.append((n as Button).text)
	if n is Control:
		out.append((n as Control).tooltip_text)
	for c: Node in n.get_children():
		out.append(_all_text(c))
	return " ".join(out)


# ------------------------------------------------------------------------------------------------ icons

func test_kind_for_picks_the_damage_type_the_skill_or_the_roll_kind() -> void:
	assert_eq(DiceRollIcons.kind_for(_e("Cleo", "p3", "Fireball", "damage", 28, 0, "", {"damage_type": "fire"})), "fire")
	assert_eq(DiceRollIcons.kind_for(_e("Cleo", "p3", "Smite", "damage", 12, 0, "", {"damage": {"radiant": 9, "slashing": 3}})), "radiant", "the biggest share of the damage")
	assert_eq(DiceRollIcons.kind_for(_e("Cleo", "p3", "Ray of Frost", "damage", 7, 0, "", {"damage_type": "cold"})), "cold")
	assert_eq(DiceRollIcons.kind_for(_e("Cleo", "p3", "Mystery", "damage", 7, 0, "")), "damage", "a damage roll with no type")
	assert_eq(DiceRollIcons.kind_for(_e("Aria", "p1", "Perception", "skill", 14, 12, "")), "perception")
	assert_eq(DiceRollIcons.kind_for(_e("Aria", "p1", "Wisdom (Insight)", "check", 14, 12, "")), "insight", "a check whose label names a skill")
	assert_eq(DiceRollIcons.kind_for(_e("Aria", "p1", "Sleight of Hand", "skill", 14, 12, "")), "sleight_of_hand")
	assert_eq(DiceRollIcons.kind_for(_e("Aria", "p1", "Animal Handling", "skill", 14, 12, "")), "animal_handling")
	assert_eq(DiceRollIcons.kind_for(_e("Aria", "p1", "Dex save", "check", 14, 12, "")), "save", "the DM's calls roll as checks; the label says save")
	assert_eq(DiceRollIcons.kind_for(_e("Aria", "p1", "Wisdom", "save", 14, 12, "")), "save")
	assert_eq(DiceRollIcons.kind_for(_e("Aria", "p1", "Death save", "save", 14, 12, "")), "death_save")
	assert_eq(DiceRollIcons.kind_for(_e("Aria", "p1", "Longsword", "attack", 19, 14, "")), "attack")
	assert_eq(DiceRollIcons.kind_for(_e("Aria", "p1", "Initiative", "initiative", 17, 14, "")), "initiative")
	assert_eq(DiceRollIcons.kind_for(_e("Aria", "p1", "Strength", "check", 9, 7, "")), "check")
	assert_eq(DiceRollIcons.kind_for(_e("Aria", "p1", "1d20+3", "custom", 9, 6, "")), "check")
	assert_eq(DiceRollIcons.kind_for(_e("DM", "dm", "Goblin stealth", "check", 9, 6, "", {"visible": false})), "hidden", "a roll this seat may not see")
	assert_eq(DiceRollIcons.all_kinds().size(), 8 + 18 + 13, "every roll kind, skill and damage type")


func test_every_icon_draws_without_errors() -> void:
	var box := HFlowContainer.new()
	box.size = Vector2(1200, 400)
	_root.add_child(box)
	for k: String in DiceRollIcons.all_kinds():
		var icon := DiceRollIcons.make(k, 32.0)
		assert_eq(icon.custom_minimum_size, Vector2(32.0, 32.0))
		box.add_child(icon)
	box.add_child(DiceRollIcons.make("no_such_kind", 32.0))  # falls back to the d20
	await wait_frames(2)  # a draw that fails (a bad polygon) logs an error, which fails the test
	assert_eq(box.get_child_count(), DiceRollIcons.all_kinds().size() + 1)


# ------------------------------------------------------------------------------------------------ roll cards

func test_card_text_for_success_and_failure() -> void:
	var c := _cards()
	c.show_entry(_e("Aria", "p2", "Stealth", "skill", 21, 18, "success"))
	c.show_entry(_e("Rook", "p1", "Dex save", "save", 7, 4, "failure"))
	c.show_entry(_e("Bram", "p3", "Longsword", "attack", 17, 12, "success"))
	var t := c.texts()
	assert_eq(t[0], "Bram · Longsword · 17 · hit", "attacks hit or miss; newest on top")
	assert_eq(t[1], "Rook · Dex save · 7 · failed")
	assert_eq(t[2], "Aria · Stealth · 21 · success")
	assert_eq(str(c.card_info(1)["tone"]), "failure")
	assert_eq(str(c.card_info(2)["tone"]), "success")
	assert_eq(str(c.card_info(2)["icon"]), "stealth")
	assert_eq(str(c.card_info(0)["origin"]), "combat", "an attack is the fight's")
	assert_eq(str(c.card_info(2)["origin"]), "other", "a player's own check")
	var tags := _all_text(c.card_node(0))
	assert_true(tags.contains("COMBAT"), "the roll type shows on the card: " + tags)


func test_no_outcome_word_when_the_dc_is_hidden() -> void:
	var c := _cards()
	c.show_entry(_e("Bram", "p3", "Perception", "skill", 14, 11, ""))
	assert_eq(c.texts()[0], "Bram · Perception · 14")
	assert_eq(str(c.card_info(0)["tone"]), "plain")


func test_hidden_roll_shows_no_numbers_anywhere() -> void:
	var c := _cards()
	var e := _e("DM", "dm", "Goblin stealth", "check", 17, 11, "success", {"visible": false, "hidden": true})
	c.show_entry(e)  # even with numbers left in the entry, a card this seat may not see shows none
	assert_eq(c.texts()[0], "DM rolls behind the screen")
	var all := _all_text(c.card_node(0))
	assert_true(RegEx.create_from_string("\\d").search(all) == null, "no digits on the card: " + all)
	assert_eq(str(c.card_info(0)["icon"]), "hidden")
	assert_eq(str(c.card_info(0)["tone"]), "hidden")


func test_the_dm_sees_a_secret_badge() -> void:
	var c := _cards()
	c.show_entry(_e("DM", "dm", "Goblin stealth", "check", 17, 11, "", {"secret": true}))
	assert_eq(c.texts()[0], "DM · Goblin stealth · 17")
	assert_has(c.card_info(0)["badges"], "SECRET")


func test_natural_20_natural_1_and_damage_cards() -> void:
	var c := _cards()
	var outcomes: Array[StringName] = []
	c.roll_shown.connect(func(_e: Dictionary, outcome: StringName, _origin: String) -> void: outcomes.append(outcome))
	c.show_entry(_e("Rook", "p1", "Longsword", "attack", 26, 20, "success", {"key": "a"}))
	c.show_entry(_e("Aria", "p2", "Wis save", "save", 3, 1, "failure", {"key": "b"}))
	var sixes: Array = []
	for i in range(8):
		sixes.append({"sides": 6, "value": 6, "kept": true})
	c.show_entry(_e("Cleo", "p4", "Fireball", "damage", 48, 0, "", {"key": "c", "damage_type": "fire", "faces": sixes}))
	c.show_entry(_e("Bram", "p3", "Greataxe", "damage", 19, 0, "", {"key": "d", "damage_type": "slashing", "critical": true,
		"faces": [{"sides": 12, "value": 7, "kept": true}, {"sides": 12, "value": 9, "kept": true}]}))
	assert_eq(str(c.card_info(3)["tone"]), "nat20")
	assert_has(c.card_info(3)["badges"], "NAT 20")
	assert_eq(str(c.card_info(2)["tone"]), "nat1")
	assert_has(c.card_info(2)["badges"], "NAT 1")
	assert_eq(c.texts()[1], "Cleo · Fireball · 48 · fire", "damage names its type")
	assert_eq(str(c.card_info(1)["tone"]), "damage:fire")
	assert_has(c.card_info(1)["badges"], "MAX")
	assert_eq(str(c.card_info(1)["icon"]), "fire")
	assert_has(c.card_info(0)["badges"], "CRIT")
	assert_false((c.card_info(0)["badges"] as PackedStringArray).has("MAX"))
	assert_eq(outcomes, [&"nat20", &"nat1", &"neutral", &"neutral"] as Array[StringName], "roll_shown, in the 3D effects' words")
	await wait_frames(2)  # the sparkle and the crack draw


func test_at_most_six_cards_newest_on_top_with_more_line() -> void:
	var c := _cards()
	for i in range(9):
		c.show_entry(_e("P%d" % i, "p%d" % i, "Roll", "check", 10 + i, 5, "", {"key": "k%d" % i}))
	assert_eq(c.visible_count(), DiceRollCards.MAX_VISIBLE)
	assert_eq(c.more_text(), "+3 more")
	assert_true(c.texts()[0].begins_with("P8 "), "the newest is on top: " + c.texts()[0])
	assert_true(c.texts()[5].begins_with("P3 "), "the oldest that still fits is at the bottom")
	await wait_frames(1)
	assert_eq(c.column.get_child_count(), DiceRollCards.MAX_VISIBLE + 1, "six cards and the +N line")
	c.show_entry(_e("P8", "p8", "Roll", "check", 18, 5, "", {"key": "k8"}))
	assert_eq(c.visible_count(), DiceRollCards.MAX_VISIBLE, "the same roll never shows twice")


func test_cards_go_straight_into_a_slot_the_screen_made() -> void:
	var slot := VBoxContainer.new()  # like GameTableScreen.roll_cards_slot
	slot.custom_minimum_size.x = 560
	_root.add_child(slot)
	var c := DiceRollCards.attach(slot, _no_net)
	c.comfort_overrides = {"reduce_motion": true}
	c.show_entry(_e("Aria", "p2", "Stealth", "skill", 21, 18, "success"))
	c.show_entry(_e("Bram", "p3", "Perception", "skill", 14, 11, ""))
	assert_true(c.column == slot, "the cards use the screen's column")
	assert_false(c.visible, "the helper itself takes no room")
	assert_eq(slot.get_child_count(), 4, "the hidden helper, two cards and the +N line")
	assert_eq((slot.get_child(0) as Control).size_flags_horizontal, Control.SIZE_SHRINK_CENTER, "cards are centred")
	assert_eq(c.texts()[0], "Bram · Perception · 14")
	c.free()
	await wait_frames(1)
	assert_eq(slot.get_child_count(), 0, "the cards go with it")


## The screen closing frees its column, cards and helper together, in any order: no "previously freed" errors
## (an error anywhere fails the running test).
func test_the_screen_can_free_the_column_with_everything_in_it() -> void:
	var slot := VBoxContainer.new()
	_root.add_child(slot)
	var c := DiceRollCards.attach(slot, _no_net)
	c.show_entry(_e("Aria", "p2", "Stealth", "skill", 21, 18, "success"))
	c.show_entry(_e("Bram", "p3", "Perception", "skill", 14, 11, ""))
	slot.move_child(c, 0)  # Godot frees children from the last one: the cards go before the helper
	slot.free()
	await wait_frames(2)
	assert_false(is_instance_valid(c), "the helper went with the column")


func test_cards_fade_after_their_time() -> void:
	var c := _cards()
	c.lifetime = 0.05
	c.show_entry(_e("Aria", "p2", "Stealth", "skill", 21, 18, "success"))
	assert_eq(c.visible_count(), 1)
	await tree.create_timer(0.2).timeout
	assert_eq(c.visible_count(), 0)


func test_a_group_call_is_one_card_that_fills_in() -> void:
	var desk := _desk()
	var c := _cards()
	c.feed.viewer = "dm"
	c.feed.is_dm = true
	var sync := func() -> void:
		var view := desk.view_for("dm", true)
		c.take_view(view)       # the seat's turn view first, as when bound to the table
		c.feed.take_view(view)
	sync.call()  # primes
	var shown: Array[String] = []
	c.roll_shown.connect(func(e: Dictionary, _outcome: StringName, origin: String) -> void: shown.append("%s:%s" % [str(e["name"]), origin]))
	var call := desk.call_for_rolls([{"actor": "p1", "name": "Aria"}, {"actor": "p2", "name": "Bram"}, {"actor": "p3", "name": "Cleo"}],
		{"label": "Dex save", "dc": 14, "group": true, "dc_hidden": false})
	assert_ok(call)
	var id := String(call.value)
	sync.call()
	assert_eq(c.visible_count(), 1)
	assert_eq(c.group_waiting(id), "Waiting for: Aria, Bram, Cleo")
	assert_eq(str(c.card_info(0)["icon"]), "group")
	assert_ok(desk.answer_call(id, "p1"))
	sync.call()
	assert_eq(c.visible_count(), 1, "Aria's roll fills her mini card; no card of its own")
	assert_eq(c.group_waiting(id), "Waiting for: Bram, Cleo")
	assert_ok(desk.answer_call(id, "p2"))
	assert_ok(desk.answer_call(id, "p3"))
	sync.call()
	assert_eq(c.visible_count(), 1)
	assert_eq(c.group_waiting(id), "")
	var text := c.texts()[0]
	assert_true(text.begins_with("Group · Dex save · Aria "), text)
	assert_true(text.ends_with("group succeeds") or text.ends_with("group fails"), "the verdict once the call closes: " + text)
	sync.call()
	assert_eq(c.visible_count(), 1, "a closed call isn't shown again")
	assert_eq(shown, ["Aria:dm_asked", "Bram:dm_asked", "Cleo:dm_asked"] as Array[String], "each roll in the group reaches roll_shown once")


func test_a_players_single_call_shows_its_outcome_from_the_view() -> void:
	var desk := _desk()
	var c := _cards()
	c.feed.viewer = "p1"
	c.feed.is_dm = false
	var sync := func() -> void:
		var view := desk.view_for("p1", false)
		c.take_view(view)
		c.feed.take_view(view)
	sync.call()
	var call := desk.call_for_rolls([{"actor": "p1", "name": "Aria"}], {"label": "Athletics", "dc": 5, "dc_hidden": false})
	assert_ok(desk.answer_call(String(call.value), "p1"))
	sync.call()
	assert_eq(c.visible_count(), 1)
	var text := c.texts()[0]
	assert_true(text.begins_with("Aria · Athletics · "), text)
	assert_true(text.ends_with(" · success") or text.ends_with(" · failed"), "the DC was shown, so the outcome is too: " + text)
	assert_eq(str(c.card_info(0)["icon"]), "athletics")
	assert_eq(str(c.card_info(0)["origin"]), "dm_asked")
	assert_true(_all_text(c.card_node(0)).contains("DM ASKED"))


# ------------------------------------------------------------------------------------------------ request card

func test_request_card_wording() -> void:
	assert_eq(DiceRequestCard.headline({"label": "Perception"}), "The DM asks for a Wisdom (Perception) check")
	assert_eq(DiceRequestCard.headline({"label": "Arcana"}), "The DM asks for an Intelligence (Arcana) check")
	assert_eq(DiceRequestCard.headline({"label": "Sleight of hand"}), "The DM asks for a Dexterity (Sleight of Hand) check")
	assert_eq(DiceRequestCard.headline({"label": "Dex save"}), "The DM asks for a Dexterity saving throw")
	assert_eq(DiceRequestCard.headline({"label": "Wisdom saving throw"}), "The DM asks for a Wisdom saving throw")
	assert_eq(DiceRequestCard.headline({"label": "Death save"}), "The DM asks for a death saving throw")
	assert_eq(DiceRequestCard.headline({"label": "Strength"}), "The DM asks for a Strength check")
	assert_eq(DiceRequestCard.headline({"label": "Initiative"}), "The DM asks you to roll initiative")
	assert_eq(DiceRequestCard.headline({"label": "Luck"}), "The DM asks for a Luck roll")

	var skill := {"id": "call_1", "label": "Perception", "dice": "1d20", "dc": 15, "dc_hidden": false, "advantage": ["Keen Senses"],
		"disadvantage": [], "status": "open", "targets": [{"actor": "p1", "name": "Aria"}]}
	var card := DiceRequestCard.for_call(skill)
	_root.add_child(card)
	assert_eq(card.call_id, "call_1")
	assert_eq(card.title_label.text, "The DM asks for a Wisdom (Perception) check")
	assert_eq(card.detail_label.text, "Roll 2d20 (keep the higher) + your Perception bonus")
	assert_has(card.chip_texts(), "DC 15")
	assert_has(card.chip_texts(), "Advantage: Keen Senses")
	assert_false(card.chip_texts().has("Group roll: everyone"))
	assert_eq(card.roll_button.text, "Roll")

	var save := {"id": "call_2", "label": "Dex save", "dc": 14, "dc_hidden": true, "disadvantage": ["Restrained"], "status": "open"}
	var save_card := DiceRequestCard.for_call(save)
	_root.add_child(save_card)
	assert_eq(save_card.title_label.text, "The DM asks for a Dexterity saving throw")
	assert_false(save_card.chip_texts().has("DC 14"), "a hidden DC stays hidden")
	assert_has(save_card.chip_texts(), "Disadvantage: Restrained")

	var group := {"id": "call_3", "label": "Constitution save", "group": true, "status": "open", "bonus": 2}
	var group_card := DiceRequestCard.for_call(group)
	_root.add_child(group_card)
	assert_eq(group_card.title_label.text, "The DM asks for a Constitution saving throw")
	assert_has(group_card.chip_texts(), "Group roll: everyone")
	assert_has(group_card.chip_texts(), "DM's bonus +2")
	var got: Array[String] = []
	group_card.roll_pressed.connect(func(id: String) -> void: got.append(id))
	group_card.roll_button.pressed.emit()
	assert_eq(got, ["call_3"] as Array[String])
	assert_true(group_card.roll_button.disabled, "waits for the result")
	group_card.roll_button.pressed.emit()
	assert_eq(got.size(), 1, "one press, one roll")


func test_requests_stack_follows_the_turn_view() -> void:
	var stack := DiceRequestCard.attach_requests(_root, _no_net) as DiceRequestCard
	stack.comfort_overrides = {"reduce_motion": true}
	stack.viewer = "p1"
	var open := {"id": "call_7", "label": "Perception", "dice": "1d20", "dc_hidden": true, "status": "open", "targets": [{"actor": "p1", "name": "Aria"}]}
	stack.take_view({"calls": [open]})
	assert_eq(stack.card_count(), 1)
	stack.take_view({"calls": [open]})
	assert_eq(stack.card_count(), 1, "one card per call")
	var pressed: Array[String] = []
	stack.roll_pressed.connect(func(id: String) -> void: pressed.append(id))
	stack.press("call_7")
	assert_eq(pressed, ["call_7"] as Array[String])

	var rolled := open.duplicate(true)
	((rolled["targets"] as Array)[0] as Dictionary)["result"] = {"total": 15}
	stack.take_view({"calls": [rolled]})
	assert_eq(stack.card_count(), 0, "gone once the result arrives")

	stack.take_view({"calls": [{"id": "call_8", "label": "Stealth", "status": "open", "targets": [{"actor": "p2", "name": "Bram"}]}]})
	assert_eq(stack.card_count(), 0, "a call for someone else")

	var both := {"id": "call_9", "label": "Dex save", "group": true, "status": "open",
		"targets": [{"actor": "p2", "name": "Bram", "result": {"total": 12}}, {"actor": "p1", "name": "Aria"}]}
	stack.take_view({"calls": [both]})
	assert_eq(stack.card_count(), 1, "a group call where others already rolled")
	var closed := both.duplicate(true)
	closed["status"] = "closed"
	stack.take_view({"calls": [closed]})
	assert_eq(stack.card_count(), 0, "gone when the call closes")
	await wait_frames(1)
	assert_eq((stack.get_node(^"List") as Node).get_child_count(), 0)


func test_requests_stack_with_the_real_turn_desk() -> void:
	var desk := _desk()
	var stack := DiceRequestCard.attach_requests(_root, _no_net) as DiceRequestCard
	stack.comfort_overrides = {"reduce_motion": true}
	stack.viewer = "p1"
	stack.take_view(desk.view_for("p1", false))
	assert_eq(stack.card_count(), 0)
	var call := desk.call_for_rolls([{"actor": "p1", "name": "Aria"}, {"actor": "p2", "name": "Bram"}],
		{"label": "Perception", "dc": 12, "dc_hidden": false, "advantage": ["Bless"]})
	var id := String(call.value)
	stack.take_view(desk.view_for("p1", false))
	assert_eq(stack.card_count(), 1)
	var card := stack.card_for(id) as DiceRequestCard
	assert_not_null(card)
	assert_eq(card.title_label.text, "The DM asks for a Wisdom (Perception) check")
	assert_has(card.chip_texts(), "DC 12")
	assert_has(card.chip_texts(), "Advantage: Bless")
	assert_ok(desk.answer_call(id, "p2"))
	stack.take_view(desk.view_for("p1", false))
	assert_eq(stack.card_count(), 1, "Bram rolled; Aria still has to")
	assert_ok(desk.answer_call(id, "p1"))
	stack.take_view(desk.view_for("p1", false))
	assert_eq(stack.card_count(), 0, "Aria rolled")
	var secret := desk.call_for_rolls([{"actor": "p1", "name": "Aria"}], {"label": "Insight", "secret": true})
	assert_ok(secret)
	stack.take_view(desk.view_for("p1", false))
	assert_eq(stack.card_count(), 0, "a secret call never asks the player")


# ------------------------------------------------------------------------------------------------ leaks

func test_nothing_is_left_behind() -> void:
	await wait_frames(1)
	var nodes_before := int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	var orphans_before := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var host := Control.new()
	host.size = Vector2(1600, 900)
	tree.root.add_child(host)
	var c := DiceRollCards.attach(host, _no_net)  # with motion: tweens, sparkles, cracks, slides
	c.show_entry(_e("Rook", "p1", "Longsword", "attack", 26, 20, "success", {"key": "a"}))
	c.show_entry(_e("Aria", "p2", "Wis save", "save", 3, 1, "failure", {"key": "b"}))
	c.show_entry(_e("Bram", "p3", "Initiative", "initiative", 17, 14, "", {"key": "c"}))
	c.show_entry(_e("Cleo", "p4", "Death save", "save", 12, 12, "success", {"key": "d"}))
	c.show_call({"id": "g", "label": "Dex save", "group": true, "status": "open", "targets": [{"actor": "p1", "name": "Rook"}, {"actor": "p2", "name": "Aria"}]})
	c.show_call({"id": "g", "label": "Dex save", "group": true, "status": "closed",
		"targets": [{"actor": "p1", "name": "Rook", "result": {"total": 9}, "beats_dc": false}, {"actor": "p2", "name": "Aria", "result": {"total": 15}, "beats_dc": true}]})
	for i in range(8):
		c.show_entry(_e("P%d" % i, "p%d" % i, "Roll", "check", 10, 5, "", {"key": "x%d" % i}))
	var stack := DiceRequestCard.attach_requests(host, _no_net) as DiceRequestCard
	stack.viewer = "p1"
	stack.take_view({"calls": [{"id": "call_1", "label": "Perception", "status": "open", "targets": [{"actor": "p1"}]}]})
	await wait_frames(6)
	stack.take_view({})
	await wait_frames(2)
	host.queue_free()
	await wait_frames(2)
	assert_eq(int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)), nodes_before, "every node freed")
	assert_eq(int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)), orphans_before, "no orphans")
