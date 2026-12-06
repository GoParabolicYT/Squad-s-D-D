extends Node
## One seat of the session rehearsal (tools/dev/session_rehearsal.ps1): a DM and four friends as separate
## Godot processes over real UDP, through the real Net, Store and lobby, playing the prototype flow:
##
##   host, join by pasted invite, seats by name, ready → set the scene (players' actions refused) → reveal →
##   Sam declares, the DM asks for Stealth (hidden DC), Sam rolls, the DM resolves → the DM asks everyone for
##   a group Perception check → Kim's line drops (the DM pilots Brisky) and Kim reconnects to the same seat →
##   the DM closes the table and everyone hears why.
##
## User args: --role=dm|player --name=Sam --code-file=PATH --port=N
## Prints "REHEARSAL <step>" as it goes and "REHEARSAL OK ..." or "REHEARSAL FAIL ..." at the end.

const TIMEOUT_MS := 150000
## Six seats: the party's five starters and the generic sixth hero (a placeholder until the owner supplies one).
const PLAYERS := {"Sam": "avander", "Kim": "brisky", "Lee": "itachi", "Ash": "greythorn", "Ren": "vax", "Mo": "hero6"}

var role := ""
var display_name := ""
var code_file := ""

var _step := "start"
var _started := 0
var _done := false
var _decl_id := ""
var _call_id := ""
var _dropped_once := false
var _saw_dm_pilot := false


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		if kv.size() == 2:
			match kv[0]:
				"role": role = kv[1]
				"name": display_name = kv[1]
				"code-file": code_file = kv[1]
	_started = Time.get_ticks_msec()
	Net.join_state_changed.connect(_on_join_state)
	Store.refused.connect(_on_refused)
	if role == "dm":
		_host()
	else:
		_go("waiting for the invite")


func _go(step: String) -> void:
	_step = step
	print("REHEARSAL %s: %s" % [display_name if role != "dm" else "DM", step])


func _process(_d: float) -> void:
	if _done:
		return
	if Time.get_ticks_msec() - _started > TIMEOUT_MS:
		_finish(false, "timed out while: " + _step)
		return
	if role == "dm":
		_dm_tick()
	else:
		_player_tick()


# ------------------------------------------------------------------------------------------------ the DM

func _host() -> void:
	var setup := TableSetup.preset(TableSetup.PRESET_OUR_CAMPAIGN)
	setup["connection/address"] = "this_pc"
	setup["connection/open_router"] = false
	setup["seats/absent"] = "dm_pilots"
	setup["table/dm_notes"] = "REHEARSAL-DM-ONLY-NOTE"
	var seats: Array = []
	for who: String in PLAYERS:
		seats.append({"id": PLAYERS[who], "character": "Hero 6" if PLAYERS[who] == "hero6" else String(PLAYERS[who]).capitalize(), "player": who})
	setup["seats"] = seats
	var r := Net.host_online(setup, "", true)  # the OS picks a free port (QA-025); the code carries it
	if not r.ok:
		_finish(false, "couldn't host: " + r.message)
		return
	var f := FileAccess.open(code_file, FileAccess.WRITE)
	f.store_string(Net.invite.invite_message())
	f.close()
	_go("gathering the party")


func _dm_tick() -> void:
	if Net.seat == null:
		return
	var view := Net.seat.lobby
	var turns := Net.seat.turns
	match _step:
		"gathering the party":
			if _count(view, func(p: Dictionary) -> bool: return p["role"] == "player" and p["ready"] and not String(p["seat"]).is_empty()) == PLAYERS.size():
				Net.seat.lobby_request("start")
				Net.seat.lobby_request("set_scene", {"note": "rehearsal"})
				_go("setting the scene (players should be refused)")
		"setting the scene (players should be refused)":
			if _count(view, func(p: Dictionary) -> bool: return bool(p["hand"])) == PLAYERS.size():
				Net.seat.lobby_request("lower_hands")
				Net.seat.lobby_request("reveal_scene")
				_go("waiting for Sam's declaration")
		"waiting for Sam's declaration":
			for d: Variant in turns.get("declarations", []):
				if String((d as Dictionary)["status"]) == "pending":
					_decl_id = String((d as Dictionary)["id"])
					Net.seat.turn_request("roll", {"id": _decl_id, "label": "Stealth", "dc": 10, "dc_hidden": true})
					_go("waiting for Sam's Stealth roll")
		"waiting for Sam's Stealth roll":
			if _status_of(turns, _decl_id) == "rolled":
				Net.seat.turn_request("resolve", {"id": _decl_id, "success": true, "note": "rehearsal"})
				Net.seat.turn_request("call", {"who": ["all"], "label": "Perception", "dc": 5, "group": true})
				_go("everyone rolls Perception")
		"everyone rolls Perception":
			for c: Variant in turns.get("calls", []):
				var call := c as Dictionary
				if String(call["label"]) == "Perception" and String(call["status"]) == "closed":
					_go("waiting for Kim to drop and come back")
		"waiting for Kim to drop and come back":
			for s: Variant in view.get("seats", []):
				if String((s as Dictionary)["id"]) == "brisky" and String((s as Dictionary).get("controller", "")) == "dm":
					_saw_dm_pilot = true
			var kim := _person(view, "Kim")
			if _saw_dm_pilot and not kim.is_empty() and String(kim["status"]) == "here" and String(kim["seat"]) == "brisky":
				_go("closing the table")
				Net.stop()
				_finish(true, "DM: hosted, gathered 6, scene gate, declaration + hidden-DC roll + resolve, group Perception, DM piloted Brisky while Kim dropped, Kim back in his seat")


# ------------------------------------------------------------------------------------------------ a friend

func _player_tick() -> void:
	match _step:
		"waiting for the invite":
			if FileAccess.file_exists(code_file):
				var code := InviteCode.read(FileAccess.get_file_as_string(code_file))
				if code.ok:
					_go("joining")
					var r := Net.join(code.value, display_name)
					if not r.ok:
						_finish(false, "join: " + r.message)
		"in the lobby":
			if Net.seat != null and String((Net.seat.lobby.get("you", {}) as Dictionary).get("seat", "")) == String(PLAYERS[display_name]):
				Net.seat.lobby_request("ready", {"ready": true})
				_go("ready, waiting for the scene")
		"ready, waiting for the scene":
			if Net.seat != null and String(Net.seat.lobby.get("phase", "")) == "prep":
				_go("trying to act while the DM sets the scene")
				Store.request(CounterModule.ADD, {"amount": 1})
		"refused as expected":
			if Net.seat != null and String(Net.seat.lobby.get("phase", "")) == "playing":
				if display_name == "Sam":
					Net.seat.turn_request("submit", {"intent": "Sneak past the guard", "steps": [{"kind": "move", "text": "behind the crates"}, {"kind": "action", "text": "Stealth"}]})
				_go("playing")
		"playing":
			if Net.seat == null:
				return
			for d: Variant in Net.seat.turns.get("declarations", []):
				var dd := d as Dictionary
				if String(dd["actor"]) == Net.seat.actor and String(dd["status"]) == "roll":
					Net.seat.turn_request("roll_now", {"id": dd["id"], "seed": display_name})
			for c: Variant in Net.seat.turns.get("calls", []):
				var call := c as Dictionary
				var t: Dictionary = (call["targets"] as Array)[0]
				if String(call["status"]) == "open" and not t.has("result") and String(call["id"]) != _call_id:
					_call_id = String(call["id"])
					Net.seat.turn_request("call_roll", {"id": call["id"], "seed": display_name})
				if String(call["status"]) == "closed" and display_name == "Kim" and not _dropped_once:
					_dropped_once = true
					_go("dropping my connection on purpose")
					Net.seat.transport.close()  # the cable is pulled: Net reconnects by itself
				elif String(call["status"]) == "closed" and display_name != "Kim" and _step == "playing":
					_go("waiting for the DM to close")


func _on_join_state(state: StringName, text: String) -> void:
	if role == "dm" or _done:
		return
	match state:
		&"joined":
			if _dropped_once:
				var seat_id := String((Net.seat.lobby.get("you", {}) as Dictionary).get("seat", ""))
				if seat_id == String(PLAYERS[display_name]) and String(Net.seat.lobby.get("phase", "")) == "playing":
					_go("back in my seat, in the running session")
					_step = "waiting for the DM to close"
				else:
					_finish(false, "came back to seat '%s', phase %s" % [seat_id, Net.seat.lobby.get("phase", "")])
			else:
				if JSON.stringify(Net.seat.lobby).contains("REHEARSAL-DM-ONLY-NOTE"):
					_finish(false, "a DM-only note reached a player")
					return
				_go("in the lobby")
		&"failed":
			if _step == "waiting for the DM to close" and text.contains("closed the table"):
				_finish(true, "%s: joined, seated as %s, refused during prep, rolled, %s, told the table closed" % [display_name, PLAYERS[display_name], "dropped and came back" if _dropped_once else "stayed connected"])
			else:
				_finish(false, "%s failed while %s: %s" % [display_name, _step, text])


func _on_refused(message: String) -> void:
	if _step == "trying to act while the DM sets the scene" and message.contains("setting the scene"):
		_go("refused as expected")
		Net.seat.lobby_request("hand", {"up": true})  # tells the DM this check passed


# ------------------------------------------------------------------------------------------------ helpers

func _count(view: Dictionary, test: Callable) -> int:
	var n := 0
	for p: Variant in view.get("people", []):
		if bool(test.call(p as Dictionary)):
			n += 1
	return n


func _person(view: Dictionary, who: String) -> Dictionary:
	for p: Variant in view.get("people", []):
		if String((p as Dictionary)["name"]) == who:
			return p as Dictionary
	return {}


func _status_of(turns: Dictionary, id: String) -> String:
	for d: Variant in turns.get("declarations", []):
		if String((d as Dictionary)["id"]) == id:
			return String((d as Dictionary)["status"])
	return ""


func _finish(ok: bool, what: String) -> void:
	if _done:
		return
	_done = true
	print("REHEARSAL %s %s" % ["OK" if ok else "FAIL", what])
	await get_tree().create_timer(0.6).timeout
	get_tree().quit(0 if ok else 1)
