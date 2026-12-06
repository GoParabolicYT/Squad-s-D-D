extends Node
## One side of the multiplayer smoke test (tools/dev/net_smoke.ps1): separate Godot processes, real UDP,
## the real Net service. Run with user args:
##   --role=host   --port=N --code-file=PATH --players=2
##   --role=client --code-file=PATH --name=Sam
## Prints "SMOKE OK ..." and exits 0 on success, or "SMOKE FAIL ..." and exits 1.

const TIMEOUT_MS := 45000

var role := ""
var port := 24990
var code_file := ""
var display_name := "Friend"
var players := 2

var _started := 0
var _step := ""
var _done := false


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		if kv.size() != 2:
			continue
		match kv[0]:
			"role": role = kv[1]
			"port": port = kv[1].to_int()
			"code-file": code_file = kv[1]
			"name": display_name = kv[1]
			"players": players = kv[1].to_int()
	_started = Time.get_ticks_msec()
	Net.join_state_changed.connect(_on_join_state)
	if role == "host":
		_host()
	else:
		_step = "waiting for the code"


func _host() -> void:
	var setup := TableSetup.preset(TableSetup.PRESET_OUR_CAMPAIGN)
	setup["connection/port"] = port
	setup["connection/address"] = "this_pc"
	setup["connection/open_router"] = false
	setup["table/dm_notes"] = "SMOKE-SECRET-NOTE"
	setup["seats"] = [{"character": "Avander", "player": "Sam"}, {"character": "Brisky", "player": "Kim"}]
	var r := Net.host_online(setup)
	if not r.ok:
		_finish(false, "couldn't host: " + r.message)
		return
	var f := FileAccess.open(code_file, FileAccess.WRITE)
	f.store_string(Net.invite.invite_message())  # the whole invite, as pasted from Discord
	f.close()
	_step = "gathering"
	print("SMOKE host code ", Net.invite.text())


func _process(_d: float) -> void:
	if _done:
		return
	if Time.get_ticks_msec() - _started > TIMEOUT_MS:
		_finish(false, "timed out while " + _step)
		return
	if role == "host":
		_host_tick()
	else:
		_client_tick()


func _host_tick() -> void:
	if Net.seat == null:
		return
	var view := Net.seat.lobby
	var here := 0
	var ready := 0
	for p: Variant in view.get("people", []):
		var who := p as Dictionary
		if String(who["role"]) == "player":
			here += 1
			if bool(who["ready"]):
				ready += 1
	match _step:
		"gathering":
			if ready == players:
				_step = "playing"
				Net.seat.lobby_request("start")
		"playing":
			if int(Store.value(CounterModule.PATH, 0)) == players:
				var seated := 0
				for p: Variant in view.get("people", []):
					if not String((p as Dictionary)["seat"]).is_empty():
						seated += 1
				_step = "closing"
				print("SMOKE host saw %d players, counter=%d, seated=%d" % [here, int(Store.value(CounterModule.PATH, 0)), seated])
				Net.stop()  # tells everyone "The DM closed the table"
				_finish(seated == players, "host: everyone joined, readied, played and was seated (%d/%d)" % [seated, players])


func _client_tick() -> void:
	match _step:
		"waiting for the code":
			if FileAccess.file_exists(code_file):
				var text := FileAccess.get_file_as_string(code_file)
				var code := InviteCode.read(text)
				if code.ok:
					_step = "joining"
					var r := Net.join(code.value, display_name)
					if not r.ok:
						_finish(false, "join: " + r.message)
		"in the lobby":
			if Net.seat != null and String(Net.seat.lobby.get("phase", "")) == "playing":
				_step = "playing"
				Store.request(CounterModule.ADD, {"amount": 1})
				_step = "waiting for the DM to close"


func _on_join_state(state: StringName, text: String) -> void:
	print("SMOKE %s join state: %s (%s)" % [display_name if role != "host" else "host", state, text])
	if role == "host":
		return
	match state:
		&"joined":
			var setup_text := JSON.stringify(Net.seat.lobby)
			if setup_text.contains("SMOKE-SECRET-NOTE"):
				_finish(false, "a DM-only note reached a player")
				return
			_step = "in the lobby"
			Net.seat.lobby_request("ready", {"ready": true})
		&"failed":
			if _step == "waiting for the DM to close" and text.contains("closed the table"):
				_finish(true, "%s: joined, readied, played, and was told the table closed" % display_name)
			else:
				_finish(false, "%s failed while %s: %s" % [display_name, _step, text])


func _finish(ok: bool, what: String) -> void:
	if _done:
		return
	_done = true
	print("SMOKE %s %s" % ["OK" if ok else "FAIL", what])
	await get_tree().create_timer(0.5).timeout
	get_tree().quit(0 if ok else 1)
