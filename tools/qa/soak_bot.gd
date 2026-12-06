extends Node
## QA: one BOT PLAYER of the network soak (tools/qa/soak.ps1 -Bots 4, plan items D2-SYS-65 and D2-SYS-66). A headless Godot process that does
## what a friend's PC does: joins the host by its invite over real UDP, takes its seat, readies up, and then, while the DM's window is being
## measured, moves its own hero to a random cell every SOAK_MOVE_EVERY seconds through the real Store (the host checks every command).
## One bot pulls its own cable at 40% of the run and must come back to the same seat by itself (D2-SYS-44). When its time is up it stops moving
## and prints the checksum of what it sees of the party; the DM prints the same checksum of the host's copy, and tools/qa/soak.ps1 compares
## them: a difference is a desync.
##
##   Godot --headless --path <copy> res://tools/qa/soak_bot.tscn -- --name=Sam --seat=avander --code-file=PATH --seconds=N [--drop]
##   user args: --name  the player's display name (the host's seat list names who sits where)
##              --seat  the seat id (the hero) this bot expects to sit in
##              --code-file  where the DM writes the invite (the bot waits for it)
##              --seconds  how long to keep moving once the table is playing (the DM's measuring time plus its settling time)
##              --drop  pull the cable once, at 40% of the run, and check that the seat comes back
##   env SOAK_MOVE_EVERY  seconds between moves (default 1.0); env SOAK_SEED  random seed (default 77)
##
## Prints SOAKBOT lines. The last two are "SOAKBOT_STATE hash=<md5> party=<n> maps=<n>" (printed every 2 s after the bot stopped moving, so the
## last one wins) and "SOAKBOT_DONE ok|fail <what>".

const TIMEOUT_MS := 900000
const PLAYING_TIMEOUT_MS := 240000

var display_name := ""
var seat_id := ""
var code_file := ""
var seconds := 120.0
var drop := false

var _step := "waiting for the invite"
var _started := 0
var _done := false
var _play_started := 0
var _stopped_at := 0
var _next_move := 0
var _next_state := 0
var _dropped := false
var _rejoined := false
var _move_every := 1.0
var _moves_sent := 0
var _moves_refused := 0
var _refusals: Dictionary = {}
var _rng := RandomNumberGenerator.new()
var _last_hash := ""


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		match kv[0]:
			"name": display_name = kv[1] if kv.size() > 1 else ""
			"seat": seat_id = kv[1] if kv.size() > 1 else ""
			"code-file": code_file = kv[1] if kv.size() > 1 else ""
			"seconds": seconds = float(kv[1]) if kv.size() > 1 else seconds
			"drop": drop = true
	var env_move := OS.get_environment("SOAK_MOVE_EVERY")
	_move_every = maxf(float(env_move), 0.1) if not env_move.is_empty() else 1.0
	_rng.seed = int(OS.get_environment("SOAK_SEED") if not OS.get_environment("SOAK_SEED").is_empty() else "77") + seat_id.hash() % 1000
	_started = Time.get_ticks_msec()
	Net.join_state_changed.connect(_on_join_state)
	Store.refused.connect(_on_refused)
	print("SOAKBOT %s: waiting for the invite" % display_name)


func _process(_d: float) -> void:
	if _done:
		return
	var now := Time.get_ticks_msec()
	# The overall limit grows with --seconds: a fixed 15 minutes once ended a 30-minute run's bots half way, with no state to compare. The slack
	# after --seconds covers a host that is still loading its map (a first import under load takes minutes) and its settling time.
	if now - _started > maxi(TIMEOUT_MS, int((seconds + 900.0) * 1000.0)):
		_finish(false, "timed out while: " + _step)
		return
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
			if Net.seat != null and String((Net.seat.lobby.get("you", {}) as Dictionary).get("seat", "")) == seat_id:
				Net.seat.lobby_request("ready", {"ready": true})
				_go("ready, waiting for the table to start")
				_play_started = 0
		"ready, waiting for the table to start":
			if Net.seat != null and String(Net.seat.lobby.get("phase", "")) == "playing" and not _my_token().is_empty():
				_play_started = now
				_next_move = now + 1000
				_go("playing")
			elif now - _started > PLAYING_TIMEOUT_MS:
				_finish(false, "the table never started playing (phase %s)" % (Net.seat.lobby.get("phase", "") if Net.seat != null else "none"))
		"playing":
			var elapsed := float(now - _play_started) / 1000.0
			if drop and not _dropped and elapsed >= seconds * 0.4:
				_dropped = true
				_go("dropping my connection on purpose")
				Net.seat.transport.close()   # the cable is pulled: Net reconnects by itself
				return
			if Net.seat == null or not Net.seat.is_joined():
				return   # reconnecting
			if elapsed >= seconds:
				_stopped_at = now
				_next_state = now + 3000
				_go("stopped moving, reporting the party I see")
				return
			if now >= _next_move:
				_next_move = now + int(_move_every * 1000.0)
				_move()
		"stopped moving, reporting the party I see":
			if Net.seat != null and now >= _next_state:
				_next_state = now + 2000
				_report_state()


func _go(step: String) -> void:
	_step = step
	print("SOAKBOT %s: %s" % [display_name, step])


# ------------------------------------------------------------------------------------------------ what a player does at the table

func _my_token() -> Dictionary:
	if Net.seat == null:
		return {}
	var state: Dictionary = Net.seat.store.state
	var maps := TableData.maps(state)
	for map_id: String in maps:
		var toks := TableData.items(maps[map_id] as Dictionary, "tokens")
		if toks.has(seat_id):
			var t: Dictionary = (toks[seat_id] as Dictionary).duplicate()
			t["map"] = map_id
			return t
	return {}


func _move() -> void:
	var tok := _my_token()
	if tok.is_empty():
		return
	var m: Dictionary = TableData.maps(Net.seat.store.state).get(String(tok["map"]), {})
	var cols := int((m.get("cols", 20)))
	var rows := int((m.get("rows", 20)))
	var to := Vector2(floorf(_rng.randf_range(2.0, maxf(cols - 2.0, 3.0))) + 0.5, floorf(_rng.randf_range(2.0, maxf(rows - 2.0, 3.0))) + 0.5)
	var r := Store.request(TokenModule.MOVE, {"map": String(tok["map"]), "id": seat_id, "path": [[to.x, to.y]]})
	if r.ok:
		_moves_sent += 1
	else:
		_moves_refused += 1


func _on_refused(message: String) -> void:
	_moves_refused += 1
	var key := message.substr(0, 40)
	_refusals[key] = int(_refusals.get(key, 0)) + 1


## A checksum of the table as THIS client sees it: every token that stands for a hero (the seat id is the token id) with its place, facing,
## height and hit points, and every other token that is not hidden with its place, facing and height. The host prints the same sum of its
## own copy (hidden tokens are left out: players are not meant to see them).
func _report_state() -> void:
	var state: Dictionary = Net.seat.store.state
	var maps := TableData.maps(state)
	var lines: PackedStringArray = PackedStringArray()
	for map_id: String in maps:
		var toks := TableData.items(maps[map_id] as Dictionary, "tokens")
		for id: String in toks:
			var t: Dictionary = toks[id]
			if String(t.get("hero", "")).is_empty():
				# Not a hero: a player sees it only when it is not hidden, and then sees its place, facing and height (hit points stay with the DM).
				if bool(t.get("hidden", false)):
					continue
				lines.append("%s|%s|%.2f|%.2f|%.1f|%.2f" % [map_id, id, float(t.get("x", 0.0)), float(t.get("y", 0.0)), float(t.get("facing", 90.0)), float(t.get("elevation", 0.0))])
				continue
			var hp: Dictionary = t.get("hp", {}) if t.get("hp") is Dictionary else {}
			lines.append("%s|%s|%.2f|%.2f|%.1f|%.2f|%d" % [map_id, id, float(t.get("x", 0.0)), float(t.get("y", 0.0)), float(t.get("facing", 90.0)), float(t.get("elevation", 0.0)), int(hp.get("cur", -1))])
	lines.sort()
	_last_hash = "\n".join(lines).md5_text()
	print("SOAKBOT_STATE name=%s hash=%s party=%d maps=%d moves_sent=%d refused=%d rejoined=%s" % [display_name, _last_hash, lines.size(), maps.size(), _moves_sent, _moves_refused, str(_rejoined)])
	# Done once the DM has closed the table (join_state "failed" with that text) or after the 3 reports.
	if Time.get_ticks_msec() - _stopped_at > 14000:
		var ok := (not drop or _rejoined)
		_finish(ok, "%s: %d moves sent, %d refused%s" % [display_name, _moves_sent, _moves_refused, ", dropped and came back to the same seat" if _rejoined else (", stayed connected" if not drop else ", NEVER CAME BACK")])


func _on_join_state(state: StringName, text: String) -> void:
	if _done:
		return
	match state:
		&"joined":
			if _dropped:
				var seat := String((Net.seat.lobby.get("you", {}) as Dictionary).get("seat", ""))
				if seat == seat_id:
					_rejoined = true
					_step = "playing"   # the cable is back: carry on moving
					print("SOAKBOT %s: back in my seat %s" % [display_name, seat])
				else:
					_finish(false, "%s came back to seat '%s' instead of '%s'" % [display_name, seat, seat_id])
			else:
				_go("in the lobby")
		&"failed":
			if text.contains("closed the table") and _step.begins_with("stopped moving"):
				_finish(not drop or _rejoined, "%s: the table was closed (%s)" % [display_name, "dropped and came back" if _rejoined else "stayed connected"])
			elif _step != "playing" and not _dropped:
				_finish(false, "%s failed while %s: %s" % [display_name, _step, text])


func _finish(ok: bool, what: String) -> void:
	if _done:
		return
	_done = true
	print("SOAKBOT_DONE %s %s" % ["ok" if ok else "fail", what])
	await get_tree().create_timer(0.5).timeout
	get_tree().quit(0 if ok else 1)
