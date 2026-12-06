extends TestCase
## The spoiler firewall's leak test (MASTER_PLAN 4.5 and Phase 3 "done when"): a real table (HostSession,
## TableLobby, the Storyteller modules) with hidden things in it. Every message sent to each player is
## captured byte for byte and searched for the hidden ids and texts. None may appear.
##
## The DM's own capture must contain them, so the test can't pass by accident (a table that sends nothing).

const SECRET_HEX := "c0ffee42"
const CODE_TEXT := "235G-0W87-9H0M-WN10"
const ALPHA_ID := "c_alpha0123456789"
const BRAVO_ID := "c_bravo0123456789"
const NOTE_TEXT := "SECRET_DC_17 under the altar"
const NOTE_TITLE := "Trapdoor_7Q"
const LURKER_ID := "tok_lurker_x9"
const LURKER_NAME := "Lurker_Q7"
const OGRE_ID := "tok_ogre_v3"
const WHISPER_TEXT := "WHISPER_8Z I pocket the gem"

var host_store: StateStore
var host_end: LoopbackTransport
var host: HostSession
var dm: ClientSession
var _ends: Array[LoopbackTransport] = []
var heard: Dictionary[String, PackedStringArray] = {}


func registry() -> ActionRegistry:
	var reg := ActionRegistry.new()
	CounterModule.register(reg)
	StoryModules.register_all(reg)
	TableModule.register(reg)
	ChatModule.register(reg)
	PresenceModule.register(reg)
	return reg


func before_each() -> void:
	var state := {"format": 1}
	CounterModule.initial(state)
	StoryModules.initial_all(state)
	TableModule.initial(state)
	ChatModule.initial(state)
	PresenceModule.initial(state)
	host_store = StateStore.new(registry(), state)
	host_end = LoopbackTransport.new()
	host = HostSession.new(host_store, host_end)
	host.lobby.secret = SECRET_HEX.hex_decode()
	host.lobby.code_text = CODE_TEXT
	_ends = [host_end]
	heard.clear()
	dm = seat("Dee", "", host.dm_key)
	pump()


func after_each() -> void:
	_ends.clear()
	heard.clear()
	dm = null
	host = null


func seat(display_name: String, client_id: String, dm_key: String = "") -> ClientSession:
	var end := LoopbackTransport.new()
	LoopbackTransport.link(host_end, end)
	_ends.append(end)
	heard[display_name] = PackedStringArray()
	end.message_received.connect(func(_p: int, t: String) -> void: heard[display_name].append(t))
	var join := {"secret": SECRET_HEX}
	if not client_id.is_empty():
		join["client_id"] = client_id
	return ClientSession.new(StateStore.new(registry()), end, display_name, dm_key, join)


func pump(rounds: int = 8) -> void:
	for i in rounds:
		for end in _ends:
			end.poll()
		host.tick()  # a player's fresh snapshot goes out from tick() (at most one per HostSession.RESYNC_EVERY_MS)
	var until := Time.get_ticks_msec() + HostSession.RESYNC_EVERY_MS * 16  # generous: a busy PC (8 test slots) can be slow to build a snapshot
	while not host._resync_due.is_empty() and Time.get_ticks_msec() < until:
		OS.delay_msec(10)
		host.tick()
		for end in _ends:
			end.poll()
	for end in _ends:
		end.poll()


func all_heard(display_name: String) -> String:
	return "\n".join(heard[display_name])


## The secrets in `display_name`'s capture: [] means no leak.
func leaks(display_name: String, secrets: Array[String]) -> Array[String]:
	var text := all_heard(display_name)
	var found: Array[String] = []
	for s in secrets:
		if text.contains(s):
			found.append(s)
	return found


# ------------------------------------------------------------------------------------------------ the lobby channel

func test_the_lobby_never_sends_a_player_anyone_elses_keys() -> void:
	var alpha := seat("Avander", ALPHA_ID)
	var bravo := seat("Brisk", BRAVO_ID)
	pump()
	assert_true(alpha.is_joined() and bravo.is_joined())
	host.lobby.setup["table/approve_joins"] = true
	var _waiting := seat("Wanderer_Q", "c_waiting0123456")
	pump()
	assert_ok(bravo.lobby_request("x_card"))
	pump()
	var secrets: Array[String] = [CODE_TEXT, SECRET_HEX, host.dm_key, BRAVO_ID, bravo.resume, "Wanderer_Q", "c_waiting0123456"]
	assert_eq(leaks("Avander", secrets), [] as Array[String], "the lobby sent Avander someone else's keys")
	assert_false(all_heard("Avander").contains(ALPHA_ID), "not even their own client id comes back")
	for line in heard["Avander"]:
		if line.contains("X-card"):
			assert_false(line.contains("Brisk"), "the X-card never says who")
	var dm_secrets: Array[String] = [CODE_TEXT, "Wanderer_Q"]
	assert_eq(leaks("Dee", dm_secrets), dm_secrets, "the DM's view has them (the test isn't vacuous)")


# ------------------------------------------------------------------------------------------------ the game state

## The messages name the HostSession path that leaked before the firewall (core/net/visibility.gd).
func test_dm_notes_never_reach_a_player() -> void:
	var alpha := seat("Avander", ALPHA_ID)
	pump()
	assert_true(alpha.is_joined())
	assert_ok(dm.request(NotesModule.CREATE, {"title": NOTE_TITLE, "text": NOTE_TEXT}))
	pump()
	assert_eq(StateStore.read(host_store.state, "story/notes", {}).size(), 1, "the DM wrote a note")
	assert_true(all_heard("Dee").contains(NOTE_TEXT), "the DM's seat got it (the test isn't vacuous)")
	var secrets: Array[String] = [NOTE_TEXT, NOTE_TITLE]
	assert_eq(leaks("Avander", secrets), [] as Array[String],
		"LEAK via HostSession._on_events_applied: raw events (e.to_dict()) go to every player")


func test_a_late_joiner_gets_a_projected_snapshot() -> void:
	assert_ok(dm.request(NotesModule.CREATE, {"title": NOTE_TITLE, "text": NOTE_TEXT}))
	pump()
	var late := seat("Thorn", ALPHA_ID)
	pump()
	assert_true(late.is_joined())
	var secrets: Array[String] = [NOTE_TEXT, NOTE_TITLE]
	assert_eq(leaks("Thorn", secrets), [] as Array[String],
		"LEAK via HostSession._welcome: \"snapshot\": store.to_snapshot() is the DM's whole state and history")
	assert_null(StateStore.read(late.store.state, "story/notes/" + _note_id()), "the replica holds no DM note")


func test_a_resync_is_projected_too() -> void:
	var alpha := seat("Avander", ALPHA_ID)
	pump()
	assert_ok(dm.request(NotesModule.CREATE, {"title": NOTE_TITLE, "text": NOTE_TEXT}))
	pump()
	heard["Avander"].clear()
	alpha.transport.send(alpha.host_peer, Envelope.encode(&"sync"))
	pump()
	var secrets: Array[String] = [NOTE_TEXT, NOTE_TITLE]
	assert_eq(leaks("Avander", secrets), [] as Array[String],
		"LEAK via HostSession._on_message \"sync\": the snapshot answer is the DM's whole state")


# ------------------------------------------------------------------------------------------------ the battle map

func test_a_hidden_token_and_a_monsters_hp_never_reach_a_player() -> void:
	var alpha := seat("Avander", ALPHA_ID)
	pump()
	assert_ok(dm.request(TableModule.MAP_CREATE, {"id": "m", "name": "Crypt", "cols": 10, "rows": 10, "ambient": "bright"}))
	pump()
	var lurker := {"id": LURKER_ID, "name": LURKER_NAME, "at": [7.5, 3.5], "hidden": true, "hp": {"cur": 31, "max": 31}}
	assert_ok(dm.request(TokenModule.CREATE, {"map": "m", "token": lurker}))
	var ogre := {"id": OGRE_ID, "name": "Ogre", "at": [2.5, 2.5], "hp_visible": "dm", "hp": {"cur": 59, "max": 59}}
	assert_ok(dm.request(TokenModule.CREATE, {"map": "m", "token": ogre}))
	pump()
	assert_ok(dm.request(TokenModule.MOVE, {"map": "m", "id": LURKER_ID, "path": [[8.5, 5.5]]}))
	assert_ok(dm.request(TokenModule.UPDATE, {"map": "m", "id": LURKER_ID, "patch": {"hp": {"cur": 12, "max": 31}}}))
	assert_ok(dm.request(TokenModule.UPDATE, {"map": "m", "id": OGRE_ID, "patch": {"hp": {"cur": 40, "max": 59}}}))
	pump()
	var late := seat("Thorn", BRAVO_ID)
	pump()
	assert_true(late.is_joined())
	assert_true(all_heard("Dee").contains(LURKER_NAME), "the DM's seat got the hidden token (the test isn't vacuous)")
	assert_true(_hp_of(heard["Dee"], OGRE_ID), "the DM's seat got the ogre's HP")
	var secrets: Array[String] = [LURKER_ID, LURKER_NAME]
	for who: String in ["Avander", "Thorn"]:
		assert_eq(leaks(who, secrets), [] as Array[String], "%s heard about the hidden token (its id, name, moves or HP)" % who)
		assert_true(all_heard(who).contains(OGRE_ID), "%s sees the ogre" % who)
		assert_false(_hp_of(heard[who], OGRE_ID), "%s got the ogre's HP (hp_visible: dm)" % who)
	assert_eq(alpha.store.last_seq, host_store.last_seq, "hidden events still keep the replica in step")
	assert_null(StateStore.read(alpha.store.state, "table/maps/m/tokens/" + LURKER_ID))
	# The reveal: Avander's replica gets a fresh projected view with the token in it.
	assert_ok(dm.request(TokenModule.UPDATE, {"map": "m", "id": LURKER_ID, "patch": {"hidden": false}}))
	pump()
	assert_not_null(StateStore.read(alpha.store.state, "table/maps/m/tokens/" + LURKER_ID), "revealed, so now it's there")
	assert_eq(alpha.store.last_seq, host_store.last_seq)
	assert_false(_hp_of(heard["Avander"], OGRE_ID), "and the fresh view still hides the ogre's HP")


# ------------------------------------------------------------------------------------------------ chat

func test_a_whisper_reaches_only_its_people() -> void:
	var alpha := seat("Avander", ALPHA_ID)
	var bravo := seat("Brisk", BRAVO_ID)
	pump()
	assert_ok(alpha.request(ChatModule.POST, {"kind": "whisper", "text": WHISPER_TEXT, "to": ["dm"]}))
	assert_ok(alpha.request(ChatModule.POST, {"kind": "roll", "expr": "1d20+7", "hidden": true}))
	assert_ok(bravo.request(ChatModule.POST, {"kind": "say", "text": "Anyone hear that?"}))
	pump()
	assert_true(all_heard("Dee").contains(WHISPER_TEXT), "the DM got the whisper (the test isn't vacuous)")
	assert_true(all_heard("Avander").contains(WHISPER_TEXT), "and so did its writer")
	assert_eq(leaks("Brisk", [WHISPER_TEXT, "1d20+7"] as Array[String]), [] as Array[String], "Brisk heard a whisper or a hidden roll")
	assert_eq(ChatModule.log_of(bravo.store.state).size(), 1, "Brisk's chat shows only the open line")
	assert_eq(bravo.store.last_seq, host_store.last_seq, "hidden lines still keep the replica in step")
	var late := seat("Thorn", "c_thorn0123456789")
	pump()
	assert_eq(leaks("Thorn", [WHISPER_TEXT, "1d20+7"] as Array[String]), [] as Array[String], "a late joiner's snapshot holds it either")
	assert_eq(ChatModule.log_of(late.store.state).size(), 1)


## Does any message in `lines` carry HP for token `id` (in a token, or in a change to it)?
func _hp_of(lines: PackedStringArray, id: String) -> bool:
	for line in lines:
		if line.contains(id) and _has_hp(JSON.parse_string(line), id):
			return true
	return false


func _has_hp(v: Variant, id: String) -> bool:
	if v is Dictionary:
		var d: Dictionary = v
		if str(d.get("id", "")) == id:
			if d.has("hp"):
				return true
			for side: String in ["before", "after"]:
				if d.get(side) is Dictionary and (d[side] as Dictionary).has("hp"):
					return true
		for k: Variant in d:
			if _has_hp(d[k], id):
				return true
	elif v is Array:
		for x: Variant in v:
			if _has_hp(x, id):
				return true
	return false


func _note_id() -> String:
	var notes: Dictionary = StateStore.read(host_store.state, "story/notes", {})
	return String(notes.keys()[0]) if not notes.is_empty() else ""
