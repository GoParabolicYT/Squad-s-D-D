extends TestCase
## Table chat (core/chat): the slash-command parser, the module's rules (whispers, broadcasts, rolls,
## reactions, undo), the per-player view, and chat over the real session path, while the DM sets the scene.

const PEOPLE := [
	{"actor": "dm", "name": "Dee"},
	{"actor": "p_avander", "name": "Avander"},
	{"actor": "p_grey", "name": "Fahlawn'mi Greythorn"},
	{"actor": "p_brisk", "name": "Brisk"},
]

var store: StateStore


func before_each() -> void:
	var reg := ActionRegistry.new()
	ChatModule.register(reg, fixed_roller)
	var state := {"format": 1}
	ChatModule.initial(state)
	store = StateStore.new(reg, state)


static func fixed_roller(expr: String) -> Result:
	return Result.success({"total": 19, "detail": "1d20 (14) + 5", "rolls": [14], "expr": expr})


func post(actor: String, payload: Dictionary, role: StringName = CommandContext.PLAYER) -> Result:
	return store.dispatch(Command.create(ChatModule.POST, payload), CommandContext.new(actor, role, 1000))


func entries() -> Array:
	return ChatModule.log_of(store.state)


# ------------------------------------------------------------------------------------------------ parsing

func test_plain_text_and_kinds() -> void:
	assert_eq(ChatParser.parse("Hold the door!").value, {"kind": "say", "text": "Hold the door!"})
	assert_eq(ChatParser.parse("lol", [], "", "ooc").value, {"kind": "ooc", "text": "lol"})
	assert_eq(ChatParser.parse("/me draws a sword").value, {"kind": "emote", "text": "draws a sword"})
	assert_eq(ChatParser.parse("/OOC brb").value, {"kind": "ooc", "text": "brb"})
	assert_eq(ChatParser.parse("/r 1d20+5").value, {"kind": "roll", "expr": "1d20+5", "hidden": false})
	assert_eq(ChatParser.parse("/gr 1d20").value, {"kind": "roll", "expr": "1d20", "hidden": true})
	assert_eq(ChatParser.parse("/dm I pocket the gem").value, {"kind": "whisper", "text": "I pocket the gem", "to": ["dm"]})
	assert_eq(String(ChatParser.parse("/help").value["kind"]), "help")
	assert_has(String(ChatParser.parse("/help").value["text"]), "/w Name message")


func test_whisper_names() -> void:
	assert_eq(ChatParser.parse("/w Brisk meet me outside", PEOPLE, "p_avander").value, {"kind": "whisper", "text": "meet me outside", "to": ["p_brisk"]})
	assert_eq(ChatParser.parse("/w fahlawn'mi greythorn psst", PEOPLE, "p_avander").value["to"], ["p_grey"], "multi-word names, any case")
	assert_eq(ChatParser.parse("/w fah psst", PEOPLE, "p_avander").value["to"], ["p_grey"], "a unique start of a name")
	assert_eq(ChatParser.parse("/w DM a secret", [], "p_avander").value["to"], ["dm"], "the DM is always there")
	var nobody := ChatParser.parse("/w Zed hi", PEOPLE, "p_avander")
	assert_err(nobody, &"no_such_person")
	assert_has(nobody.message, "Brisk")
	assert_err(ChatParser.parse("/w Avander hi", PEOPLE, "p_avander"), &"whisper_self")
	assert_err(ChatParser.parse("/w Brisk", PEOPLE, "p_avander"), &"needs_text")


func test_mistakes_are_explained() -> void:
	assert_err(ChatParser.parse("   "), &"empty")
	var unknown := ChatParser.parse("/dance")
	assert_err(unknown, &"unknown_command")
	assert_has(unknown.message, "/help")
	assert_err(ChatParser.parse("/r"), &"needs_dice")
	assert_err(ChatParser.parse("/b everyone stop", [], "", "say", false), &"dm_only")
	assert_eq(ChatParser.parse("/b Ten minute break!", [], "", "say", true).value["kind"], "broadcast")


# ------------------------------------------------------------------------------------------------ the module

func test_messages_land_in_the_log() -> void:
	assert_ok(post("p_avander", {"kind": "say", "text": "Hello"}))
	assert_ok(post("p_brisk", {"kind": "emote", "text": "waves"}))
	assert_eq(entries().size(), 2)
	var first: Dictionary = entries()[0]
	assert_eq(first["from"], "p_avander")
	assert_eq(first["at_ms"], 1000)
	assert_eq(first["vis"], Vis.everyone())
	assert_err(post("p_avander", {"kind": "say", "text": "  "}), &"empty")
	assert_err(post("p_avander", {"kind": "say", "text": "x".repeat(501)}), &"too_long")
	assert_err(post("p_avander", {"kind": "shout", "text": "hi"}), &"bad_kind")


func test_whispers_and_hidden_rolls_only_reach_their_people() -> void:
	assert_ok(post("p_avander", {"kind": "whisper", "text": "the gem is fake", "to": ["p_brisk"]}))
	assert_ok(post("p_avander", {"kind": "roll", "expr": "1d20+5", "hidden": true}))
	assert_ok(post("p_brisk", {"kind": "say", "text": "what?"}))
	var brisk := ChatModule.project(store.state, {"id": "p_brisk", "role": "player"})
	var grey := ChatModule.project(store.state, {"id": "p_grey", "role": "player"})
	var dm := ChatModule.project(store.state, {"id": "dm", "role": "dm"})
	assert_eq((brisk["log"] as Array).size(), 2, "Brisk sees the whisper and the public line")
	assert_eq((grey["log"] as Array).size(), 1, "Greythorn sees only the public line")
	assert_false(JSON.stringify(grey).contains("the gem is fake"))
	assert_eq((dm["log"] as Array).size(), 3, "the DM sees everything")
	var events := store.history
	assert_eq(events[0].payload["vis"], Vis.players(["p_avander", "p_brisk"]), "the event carries the rule for the firewall")


func test_rolls_and_broadcasts() -> void:
	assert_ok(post("p_avander", {"kind": "roll", "expr": "1d20+5"}))
	var roll: Dictionary = entries()[0]["roll"]
	assert_eq(roll, {"expr": "1d20+5", "total": 19, "detail": "1d20 (14) + 5"})
	assert_err(post("p_avander", {"kind": "broadcast", "text": "I'm the DM now"}), &"dm_only")
	assert_ok(post("dm", {"kind": "broadcast", "text": "Break time"}, CommandContext.DM))
	assert_err(post("p_w", {"kind": "say", "text": "hi"}, CommandContext.SPECTATOR), &"spectator")
	assert_ok(post("p_w", {"kind": "ooc", "text": "hi all"}, CommandContext.SPECTATOR))


func test_the_built_in_dice() -> void:
	var r := ChatModule.default_roll("2d6+1d4-1")
	assert_ok(r)
	var v: Dictionary = r.value
	assert_eq((v["rolls"] as Array).size(), 3)
	assert_true(int(v["total"]) >= 2 and int(v["total"]) <= 15)
	assert_has(String(v["detail"]), "2d6 (")
	for i in 200:
		var d20: int = ChatModule.default_roll("d20").value["total"]
		assert_true(d20 >= 1 and d20 <= 20)
	assert_err(ChatModule.default_roll("1d20 5"), &"bad_dice")
	assert_err(ChatModule.default_roll("banana"), &"bad_dice")
	assert_err(ChatModule.default_roll("500d6"), &"too_many_dice")
	assert_eq(ChatModule.parse_dice("-1d4+3").value, [{"sign": -1, "count": 1, "sides": 4}, {"sign": 1, "count": 3, "sides": 0}])


func test_reactions_toggle_and_respect_whispers() -> void:
	assert_ok(post("p_avander", {"kind": "say", "text": "nat 20!"}))
	var id := String(entries()[0]["id"])
	var react := func(actor: String, emoji: String, message_id: String = id) -> Result:
		return store.dispatch(Command.create(ChatModule.REACT, {"id": message_id, "emoji": emoji}), CommandContext.new(actor, CommandContext.PLAYER, 1))
	assert_ok(react.call("p_brisk", "🎲"))
	assert_ok(react.call("p_grey", "🎲"))
	assert_eq(entries()[0]["reactions"], {"🎲": ["p_brisk", "p_grey"]})
	assert_ok(react.call("p_brisk", "🎲"))
	assert_eq(entries()[0]["reactions"], {"🎲": ["p_grey"]}, "a second press takes it back")
	assert_err(react.call("p_brisk", "🍕"), &"bad_reaction")
	assert_ok(post("p_avander", {"kind": "whisper", "text": "psst", "to": ["p_brisk"]}))
	var whisper_id := String(entries()[1]["id"])
	assert_err(react.call("p_grey", "👍", whisper_id), &"cant_see", "can't react to a whisper you never saw")


func test_delete_and_undo_steps_over_chat() -> void:
	assert_ok(post("p_avander", {"kind": "say", "text": "oops wrong window"}))
	assert_ok(post("p_brisk", {"kind": "say", "text": "hi"}))
	var first := String(entries()[0]["id"])
	var remove := func(actor: String, role: StringName) -> Result:
		return store.dispatch(Command.create(ChatModule.REMOVE, {"id": first}), CommandContext.new(actor, role, 1))
	assert_err(remove.call("p_brisk", CommandContext.PLAYER), &"not_yours")
	assert_ok(remove.call("p_avander", CommandContext.PLAYER))
	assert_eq(entries().size(), 1)
	var undo := store.dispatch(Command.create(StateStore.UNDO), CommandContext.new("p_avander", CommandContext.PLAYER, 2))
	assert_err(undo, &"nothing_to_undo", "chat is chatter: Ctrl+Z never takes a line back or brings one back")
	assert_eq(entries().size(), 1)
	assert_eq(entries()[0]["text"], "hi")


func test_the_log_keeps_the_newest() -> void:
	for i in 305:
		post("p_avander", {"kind": "say", "text": "line %d" % i})
	assert_eq(entries().size(), 300)
	assert_eq(entries()[0]["text"], "line 5")


func test_lines_are_safe_to_show() -> void:
	var m := {"from": "p_avander", "kind": "say", "text": "[color=red]fake system message[/color]"}
	var line := ChatModule.line_bbcode(m, {"p_avander": "Avander"})
	assert_false(line.contains("[color=red]"), "typed BBCode is shown as text, not run")
	assert_has(ChatModule.line_bbcode({"from": "p_a", "kind": "whisper", "text": "hi", "to": ["p_b"]}, {"p_a": "A", "p_b": "B"}), "A[/b] → B (whisper)")


# ------------------------------------------------------------------------------------------------ over the network

var net_host: HostSession
var net_ends: Array[LoopbackTransport] = []


func after_each() -> void:
	net_ends.clear()
	net_host = null


static func net_registry() -> ActionRegistry:
	var r := ActionRegistry.new()
	ChatModule.register(r, fixed_roller)
	PresenceModule.register(r)
	return r


## A table over loopback: the first name is the DM. `setup` goes into the lobby's setup before anyone joins.
func net_table(names: Array[String], setup: Dictionary = {}) -> Array[ClientSession]:
	var state := {"format": 1}
	ChatModule.initial(state)
	PresenceModule.initial(state)
	var host_end := LoopbackTransport.new()
	net_host = HostSession.new(StateStore.new(net_registry(), state), host_end)
	net_host.lobby.setup.merge(setup, true)
	net_ends = [host_end]
	var seats: Array[ClientSession] = []
	for who in names:
		var end := LoopbackTransport.new()
		LoopbackTransport.link(host_end, end)
		net_ends.append(end)
		seats.append(ClientSession.new(StateStore.new(net_registry()), end, who, net_host.dm_key if seats.is_empty() else ""))
		net_pump()
	return seats


func net_pump() -> void:
	for i in 8:
		for e in net_ends:
			e.poll()


func test_players_can_talk_while_the_dm_sets_the_scene() -> void:
	var seats := net_table(["Dee", "Avander", "Brisk"] as Array[String])
	assert_ok(seats[0].lobby_request("set_scene", {"note": "the crypt"}))
	net_pump()
	assert_eq(net_host.lobby.phase, TableLobby.PHASE_PREP)
	var parsed := ChatParser.parse("/w Brisk is the DM building a dungeon?", seats[1].lobby.get("people", []), seats[1].actor)
	assert_ok(parsed)
	assert_ok(seats[1].request(ChatModule.POST, parsed.value))
	assert_ok(seats[2].request(ChatModule.POST, ChatParser.parse("/r 1d20+5").value))
	assert_ok(seats[2].request(PresenceModule.TYPING, {"on": true}))
	net_pump()
	assert_eq(ChatModule.log_of(seats[2].store.state).size(), 2, "Brisk got the whisper and the roll")
	assert_eq(ChatModule.log_of(net_host.store.state).size(), 2)
	assert_eq(seats[1].waiting_count(), 0)
	assert_true(PresenceModule.is_typing(seats[1].store.state, seats[2].actor, int(net_host.clock.call())), "Avander sees Brisk typing")


func test_a_spectator_may_chat_out_of_character_during_prep() -> void:
	var seats := net_table(["Dee", "Avander", "Wren"] as Array[String], {"table/max_players": 1, "table/spectators": true})
	var wren := seats[2]
	assert_eq(net_host.lobby.person(wren.client_id)["role"], TableLobby.ROLE_SPECTATOR)
	assert_ok(seats[0].lobby_request("set_scene", {"note": "the crypt"}))
	net_pump()
	assert_eq(net_host.lobby.phase, TableLobby.PHASE_PREP)
	var box := ChatPanel.new(wren)
	tree.root.add_child(box)
	assert_eq(box.default_kind(), "ooc", "plain text from a spectator is out of character")
	assert_ok(box.submit("first time watching, hi all"))
	wren.request(PresenceModule.TYPING, {"on": true})
	net_pump()
	box.queue_free()
	var lines := ChatModule.log_of(net_host.store.state)
	assert_eq(lines.size(), 1, "a spectator's out-of-character line goes through")
	assert_eq(String(lines[0]["from"]), wren.actor)
	assert_true(PresenceModule.is_typing(net_host.store.state, wren.actor, int(net_host.clock.call())), "and so does their typing")
	wren.request(ChatModule.POST, {"kind": "say", "text": "I attack!"})
	wren.request(PresenceModule.SET_STATUS, {"status": "afk"})
	net_pump()
	assert_eq(ChatModule.log_of(net_host.store.state).size(), 1, "in character is for players")
	assert_eq(PresenceModule.of(net_host.store.state, wren.actor)["status"], "here", "the rest of the table is still watch-only")
	assert_eq(ChatModule.log_of(seats[1].store.state).size(), 1, "Avander sees the spectator's line")
	await wait_frames(1)


# ------------------------------------------------------------------------------------------------ the chat box

func test_the_chat_box_sends_explains_and_keeps_typed_text_as_text() -> void:
	var seats := net_table(["Dee", "Avander", "Brisk"] as Array[String])
	var panel := ChatPanel.new(seats[1])
	var other := ChatPanel.new(seats[2])
	tree.root.add_child(panel)
	tree.root.add_child(other)
	panel.size = Vector2(420, 260)
	await wait_frames(1)
	assert_has(panel.log_view.get_parsed_text(), "No messages yet")
	assert_eq(panel.default_kind(), "say")
	panel.input.text = "/w Brisk meet me outside"
	assert_ok(panel.submit(panel.input.text))
	assert_eq(panel.input.text, "", "sent, so the box is empty again")
	net_pump()
	await wait_frames(2)
	assert_has(panel.log_view.get_parsed_text(), "Avander → Brisk (whisper): meet me outside")
	assert_has(other.log_view.get_parsed_text(), "Avander → Brisk (whisper): meet me outside")
	panel.input.text = "/w Zed psst"
	assert_err(panel.submit(panel.input.text), &"no_such_person")
	assert_eq(panel.input.text, "/w Zed psst", "a typo keeps the text so it can be fixed")
	assert_ok(panel.submit("/help"))
	await wait_frames(1)
	assert_has(panel.log_view.get_parsed_text(), "nobody called \"Zed\"", "explained here, nothing sent")
	assert_has(panel.log_view.get_parsed_text(), "/r 1d20+5")
	assert_eq(ChatModule.log_of(net_host.store.state).size(), 1)
	assert_ok(panel.submit("[color=red]fake system message[/color]"))
	net_pump()
	await wait_frames(2)
	assert_has(other.log_view.get_parsed_text(), "[color=red]fake system message[/color]", "typed BBCode shows as text")
	panel._on_text_changed("hold on")
	net_pump()
	other._show_typing()
	assert_eq(other.typing_label.text, "Avander is typing…")
	panel._on_text_changed("")
	net_pump()
	other._show_typing()
	assert_eq(other.typing_label.text, "")
	panel.queue_free()
	other.queue_free()
	await wait_frames(1)


func test_the_chat_box_follows_new_lines_until_you_scroll_up() -> void:
	var seats := net_table(["Dee", "Avander", "Brisk"] as Array[String])
	var panel := ChatPanel.new(seats[1])
	tree.root.add_child(panel)
	panel.size = Vector2(420, 260)
	for i in 40:
		seats[2].request(ChatModule.POST, {"kind": "say", "text": "line %d" % i})
	net_pump()
	await wait_frames(3)
	var bar := panel.log_view.get_v_scroll_bar()
	assert_true(bar.max_value > bar.page, "the log is longer than the box")
	assert_true(panel.following)
	assert_almost(bar.value, bar.max_value - bar.page, 2.0, "showing the newest line")
	bar.value = 0.0  # the reader scrolls up to read
	assert_false(panel.following, "reading back pauses the follow")
	for i in 3:
		seats[2].request(ChatModule.POST, {"kind": "say", "text": "more %d" % i})
	net_pump()
	await wait_frames(3)
	assert_eq(bar.value, 0.0, "the log stays where the reader is")
	assert_eq(panel.unread, 3)
	assert_true(panel.jump_button.visible)
	assert_has(panel.jump_button.text, "3")
	panel.jump_button.pressed.emit()
	await wait_frames(2)
	assert_true(panel.following)
	assert_false(panel.jump_button.visible)
	assert_almost(bar.value, bar.max_value - bar.page, 2.0, "back at the newest line")
	panel.queue_free()
	await wait_frames(1)


# ------------------------------------------------------------------------------------------------ over the wire

## The stress campaign's chat desync: past the log limit, a player's PC (which never sees other people's
## whispers) trimmed by its own count and kept older lines than the host's view of the chat for them.
func test_a_players_chat_matches_the_hosts_view_past_the_log_limit() -> void:
	var vis := Visibility.new(store.registry)
	var viewer := {"id": "p_brisk", "actor": "p_brisk", "role": "player"}
	var reg := ActionRegistry.new()
	ChatModule.register(reg, fixed_roller)
	var start := {"format": 1}
	ChatModule.initial(start)
	var replica := StateStore.new(reg, start)
	store.events_applied.connect(func(applied: Array[GameEvent]) -> void:
		var list: Array = []
		for e in applied:
			list.append(e.to_dict())
		var shown: Variant = JSON.parse_string(JSON.stringify(vis.project_events(list, viewer, store.state)["events"]))
		var incoming: Array[GameEvent] = []
		for d: Variant in shown as Array:
			incoming.append(GameEvent.from_dict(d as Dictionary).value)
		assert_ok(replica.apply_events(incoming)))
	var canon := func(v: Variant) -> String: return JSON.stringify(JSON.parse_string(JSON.stringify(v)), "", true)
	var differed: Array[int] = []
	for i in ChatModule.MAX_LOG + 60:
		var ctx := CommandContext.new("p_avander" if i % 3 == 0 else "p_grey", CommandContext.PLAYER, 1000 + int(i / 4.0))  # some lines share a millisecond
		var payload := {"kind": "whisper", "text": "w%d" % i, "to": ["p_grey"]} if i % 3 == 0 else {"kind": "say", "text": "s%d" % i}
		assert_ok(store.dispatch(Command.create(ChatModule.POST, payload), ctx))
		if i >= ChatModule.MAX_LOG - 5 and canon.call(ChatModule.log_of(replica.state)) != canon.call(ChatModule.project(store.state, viewer)["log"]):
			differed.append(i)
	assert_eq(differed, [] as Array[int], "after every post, even a whisper Brisk can't read that trimmed the log")
	assert_eq(entries().size(), ChatModule.MAX_LOG, "the host keeps the last %d lines" % ChatModule.MAX_LOG)
	assert_eq(canon.call(ChatModule.log_of(replica.state)), canon.call(ChatModule.project(store.state, viewer)["log"]), "Brisk's chat is exactly the host's view of it")
