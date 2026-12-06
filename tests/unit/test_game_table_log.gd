extends TestCase
## The game log at the live table (GameLog): every event type reads as a sentence, a player's log never shows
## what their hero may not know, six players acting at once come out in the host's order, and the log's own
## filters, details and unread count. Hosted with Net.host_local (loopback), each seat's log fed from that
## seat's own copy of the state, as at the table.

var dm_seat: ClientSession
var _made: Array[Node] = []


func after_each() -> void:
	for n in _made:
		if is_instance_valid(n):
			n.queue_free()
	_made.clear()
	if dm_seat != null:
		Net.seat = dm_seat
	dm_seat = null
	Store.close()
	Net.stop()
	await wait_frames(3)


func settle(frames: int = 6) -> void:
	for i in frames:
		Net.poll()
		await wait_frames()


## Net wires a seat to its lobby, notice and turn signals once (host_local now does it for the DM's seat; a
## test player stands in for a player's own PC, where joining wires it): wire it if it isn't yet.
func wire(seat: ClientSession) -> void:
	if not seat.lobby_changed.is_connected(Net._on_seat_lobby):
		Net._wire_seat(seat)


func host() -> void:
	dm_seat = Net.host_local("Dee")
	wire(dm_seat)
	Store.open(dm_seat)
	await settle()
	assert_ok(dm_seat.lobby_request("start"))
	await settle()


## A log fed from `seat`'s own copy of the state, as the table screen feeds it.
func log_for(seat: ClientSession, dm: bool = false) -> GameLog:
	var l := GameLog.new()
	tree.root.add_child(l)
	_made.append(l)
	l.bind(seat.store.registry, dm)
	l.set_people(seat.lobby.get("people", []) as Array)
	seat.store.events_applied.connect(l.add_events)
	return l


func say(seat: ClientSession, typed: String) -> void:
	var parsed := ChatParser.parse(typed, seat.lobby.get("people", []) as Array, seat.actor, "say", seat.is_dm())
	assert_ok(parsed, typed)
	if parsed.ok:
		assert_ok(seat.request(ChatModule.POST, parsed.value as Dictionary))


func texts(l: GameLog) -> PackedStringArray:
	var out := PackedStringArray()
	for line in l.shown():
		out.append(String(line["text"]))
	return out


# ------------------------------------------------------------------------------------------------ sentences

func test_every_event_type_the_table_knows_has_a_sentence() -> void:
	var reg := Modules.registry()
	var missing: Array[String] = []
	for t: StringName in reg.event_types():
		if t == ActionRegistry.HIDDEN_EVENT:
			continue  # the firewall's placeholder: the log skips it
		if not reg._describers.has(t):
			missing.append(String(t))
	assert_eq(missing, [] as Array[String], "event types without a describer would read as a plain type name")


func test_a_type_nobody_described_still_reads_as_words() -> void:
	var e := GameEvent.new()
	e.type = &"token.hp_changed"
	var said := GameLog.sentence(ActionRegistry.new(), e)
	assert_ne(said, "token.hp_changed", "never the raw id")
	assert_false(said.contains("."), said)
	assert_eq(GameLog.plain(&""), "Something happened")


# ------------------------------------------------------------------------------------------------ order

func test_six_players_acting_at_once_come_out_in_the_hosts_order() -> void:
	await host()
	assert_ok(dm_seat.lobby_request("set_setup", {"key": "table/max_players", "value": 6}))
	await settle()
	var players: Array[ClientSession] = []
	for i in 6:
		players.append(Net.add_test_player("Player %d" % (i + 1)))
	await settle(10)
	var dm_log := log_for(dm_seat, true)
	for i in 6:
		say(players[i], "Line %d" % (i + 1))  # all sent before the host reads any
	await settle(10)
	var chat_lines: Array[Dictionary] = []
	for line in dm_log.lines:
		if String(line["cat"]) == "chat":
			chat_lines.append(line)
	assert_eq(chat_lines.size(), 6, "every player's line, once")
	var last_seq := 0
	for line in chat_lines:
		assert_true(int(line["seq"]) > last_seq, "in the host's order")
		last_seq = int(line["seq"])
	var said := PackedStringArray()
	for line in chat_lines:
		said.append(String(line["name"]) + ": " + String(line["text"]))
	for i in 6:
		assert_true(said.has("Player %d: said: \"Line %d\"" % [i + 1, i + 1]), "who said what: %s" % [said])
	var a_players := log_for(players[0])
	assert_eq(a_players.lines.size(), 0, "a log starts from when it opens")


# ------------------------------------------------------------------------------------------------ firewall

func test_a_whisper_never_reaches_a_third_players_log() -> void:
	await host()
	var ann := Net.add_test_player("Ann")
	var bo := Net.add_test_player("Bo")
	await settle(10)
	var ann_log := log_for(ann)
	var bo_log := log_for(bo)
	say(dm_seat, "/w Ann The door on the left is a trap")
	say(dm_seat, "Everyone roll initiative soon")
	await settle(10)
	var ann_said := " ".join(texts(ann_log))
	var bo_said := " ".join(texts(bo_log))
	assert_true(ann_said.contains("The door on the left is a trap"), "the whisper reaches who it was for: " + ann_said)
	assert_false(bo_said.contains("trap"), "and nobody else: " + bo_said)
	assert_true(bo_said.contains("Everyone roll initiative soon"), "open chat reaches everyone")
	for line in bo_log.lines:
		assert_false(String(line["text"]).to_lower().contains("hidden"), "no placeholders for what was held back")


func test_rolls_are_logged_with_their_breakdown() -> void:
	await host()
	var ann := Net.add_test_player("Ann")
	await settle(10)
	var dm_log := log_for(dm_seat, true)
	say(ann, "/r 1d20+5")
	await settle(10)
	dm_log.set_filter("rolls")
	var rolls := dm_log.shown()
	assert_eq(rolls.size(), 1, "the chat roll is in Rolls")
	if rolls.size() == 1:
		assert_true(String(rolls[0]["text"]).begins_with("rolled 1d20+5: "), String(rolls[0]["text"]))
		assert_false(String(rolls[0]["detail"]).is_empty(), "with the dice breakdown to open")
		assert_eq(String(rolls[0]["name"]), "Ann")


func test_rolls_from_sheets_and_turns_are_merged_once() -> void:
	var l := GameLog.new()
	tree.root.add_child(l)
	_made.append(l)
	var roll := {"id": "fr1", "actor": "p_ann", "name": "Ann", "label": "Stealth", "hidden": false, "at": 1_700_000_000_000,
		"result": {"total": 17, "breakdown": "1d20 (14) + 3", "crit": false, "fumble": false}}
	l.add_rolls([roll])
	l.add_rolls([roll])  # the next turn view carries it again
	assert_eq(l.lines.size(), 1, "once, however often the turn view repeats it")
	assert_eq(String(l.lines[0]["text"]), "rolled Stealth: 17")
	assert_eq(String(l.lines[0]["detail"]), "1d20 (14) + 3")
	assert_eq(String(l.lines[0]["cat"]), "rolls")


# ------------------------------------------------------------------------------------------------ the panel

func test_filters_unread_and_details() -> void:
	var l := GameLog.new()
	tree.root.add_child(l)
	_made.append(l)
	l.add_line("combat", "dm", "The goblin hits Ann for 5.", "1d6+3 = 5 slashing")
	l.add_line("chat", "dm", "said: \"hello\"")
	l.add_line("story", "dm", "The weather turned: rain.")
	assert_eq(l.shown().size(), 3)
	l.set_filter("combat")
	assert_eq(texts(l), PackedStringArray(["The goblin hits Ann for 5."]))
	assert_true(l.filter_buttons["combat"].button_pressed)
	l.set_filter("all")
	var row := l.list.get_child(0)
	var detail := row.find_child("Detail", true, false) as Label
	assert_not_null(detail, "a line with a breakdown has a detail row")
	assert_false(detail.visible, "closed until clicked")
	l.set_collapsed(true)
	l.add_line("party", "dm", "Ann joined the table.")
	l.add_line("rolls", "dm", "rolled 1d20: 12")
	assert_eq(l.unread, 2)
	assert_true(l.header.text.contains("2 new"), l.header.text)
	l.set_collapsed(false)
	assert_eq(l.unread, 0, "opening it reads them")


func test_typed_text_never_becomes_formatting() -> void:
	var l := GameLog.new()
	tree.root.add_child(l)
	_made.append(l)
	l.add_line("chat", "dm", "said: \"[color=red]boo[/color]\"")
	var row := l.list.get_child(0)
	var text := row.get_child(0) as RichTextLabel
	assert_true(text.get_parsed_text().contains("[color=red]"), "shown as typed: " + text.get_parsed_text())
