extends TestCase
## Presence (core/presence): status and note, typing that can't get stuck, the connection badge, and the
## row a player list shows (TableLobby's person plus this module's facts).

var store: StateStore


func before_each() -> void:
	var reg := ActionRegistry.new()
	PresenceModule.register(reg)
	var state := {"format": 1}
	PresenceModule.initial(state)
	store = StateStore.new(reg, state)


func run(actor: String, type: StringName, payload: Dictionary, now: int = 1000, role: StringName = CommandContext.PLAYER) -> Result:
	return store.dispatch(Command.create(type, payload), CommandContext.new(actor, role, now))


func test_status_and_note() -> void:
	assert_eq(PresenceModule.of(store.state, "p_a")["status"], "here", "everyone starts here")
	assert_ok(run("p_a", PresenceModule.SET_STATUS, {"status": "brb", "note": "pizza's here"}))
	assert_eq(PresenceModule.of(store.state, "p_a"), {"status": "brb", "note": "pizza's here", "typing_at": 0})
	assert_err(run("p_a", PresenceModule.SET_STATUS, {"status": "asleep"}), &"bad_status")
	assert_err(run("p_a", PresenceModule.SET_STATUS, {"status": "afk", "note": "x".repeat(61)}), &"note_too_long")
	assert_err(run("p_w", PresenceModule.SET_STATUS, {"status": "afk"}, 1, CommandContext.SPECTATOR), &"spectator")
	var same: Result = run("p_a", PresenceModule.SET_STATUS, {"status": "brb", "note": "pizza's here"})
	assert_eq((same.value as Array).size(), 0, "no change, no event")
	assert_ok(run("p_a", PresenceModule.TYPING, {"on": true}, 1500))
	assert_ok(store.dispatch(Command.create(StateStore.UNDO), CommandContext.new("p_a", CommandContext.PLAYER, 2)))
	assert_eq(PresenceModule.of(store.state, "p_a")["status"], "here", "undo steps over typing and puts the old status back")
	assert_eq(PresenceModule.of(store.state, "p_a")["typing_at"], 1500, "typing is chatter: undo leaves it alone")


func test_typing_expires_and_does_not_flood() -> void:
	assert_ok(run("p_a", PresenceModule.TYPING, {"on": true}, 1000))
	assert_eq(store.last_seq, 1)
	assert_ok(run("p_a", PresenceModule.TYPING, {"on": true}, 2000))
	assert_eq(store.last_seq, 1, "still typing within 3 s: no new event")
	assert_ok(run("p_a", PresenceModule.TYPING, {"on": true}, 4500))
	assert_eq(store.last_seq, 2, "a refresh after 3 s")
	assert_true(PresenceModule.is_typing(store.state, "p_a", 6000))
	assert_false(PresenceModule.is_typing(store.state, "p_a", 11000), "a lost 'stopped' can't leave them typing forever")
	assert_ok(run("p_b", PresenceModule.TYPING, {"on": true}, 5000))
	assert_eq(PresenceModule.typing(store.state, 5500, "p_b"), ["p_a"] as Array[String])
	assert_ok(run("p_a", PresenceModule.TYPING, {"on": false}, 5600))
	assert_eq(PresenceModule.typing(store.state, 5700), ["p_b"] as Array[String])
	assert_ok(run("p_a", PresenceModule.TYPING, {"on": false}, 5800))
	assert_eq(store.last_seq, 4, "stopping twice is one event")
	assert_true(store.registry.is_ambient(PresenceModule.TYPED), "typing is chatter")
	assert_false(store.registry.is_ambient(PresenceModule.CHANGED), "a status change is not")


func test_typing_line() -> void:
	assert_eq(PresenceModule.typing_line([] as Array[String]), "")
	assert_eq(PresenceModule.typing_line(["Brisk"] as Array[String]), "Brisk is typing…")
	assert_eq(PresenceModule.typing_line(["Brisk", "Thorn"] as Array[String]), "Brisk and Thorn are typing…")
	assert_eq(PresenceModule.typing_line(["A", "B", "C"] as Array[String]), "3 people are typing…")


func test_connection_badge() -> void:
	assert_eq(PresenceModule.quality(40)["level"], "good")
	assert_eq(PresenceModule.quality(40, 0.03)["level"], "fair", "loss counts too")
	assert_eq(PresenceModule.quality(200)["level"], "fair")
	assert_eq(PresenceModule.quality(900)["level"], "poor")
	assert_eq(PresenceModule.quality(-1)["level"], "unknown")
	assert_eq(PresenceModule.quality(0, 0.0, true)["level"], "local")
	assert_has(String(PresenceModule.quality(900)["label"]), "Laggy")


func test_a_player_list_row() -> void:
	assert_ok(run("p_a", PresenceModule.SET_STATUS, {"status": "afk", "note": "kids"}))
	assert_ok(run("p_a", PresenceModule.TYPING, {"on": true}, 1000))
	var person := {"actor": "p_a", "name": "Avander", "ready": true, "hand": false, "ping": 75, "color": "#e3ac5c"}
	var row := PresenceModule.row(person, store.state, 1500)
	assert_eq(row["name"], "Avander", "the lobby's facts stay")
	assert_eq(row["presence"], "afk")
	assert_eq(row["note"], "kids")
	assert_true(bool(row["typing"]))
	assert_eq(row["quality"]["level"], "good")
	assert_eq(PresenceModule.row({"actor": "dm", "ping": 0}, store.state, 1)["quality"]["level"], "local")
