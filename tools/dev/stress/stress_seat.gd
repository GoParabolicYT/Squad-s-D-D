extends Node
## One seat of the stress campaign (tools/dev/stress/stress_campaign.ps1): the DM, a friend, a friend's
## second window, or a hostile client, each a separate Godot process over real UDP (ENet + DTLS), through
## the real Net, Store, Vault, lobby, turn desk and battle. The friends sit behind bad lines
## (tools/dev/stress/udp_proxy.gd). Tunables: tools/dev/stress/data/stress.json.
##
## The DM plays a compressed four-hour session, phase by phase (WORK/phase.txt tells the others):
##   gather → build (story, maps, interiors, hero tokens) → explore (chat, rolls, declarations, roll calls,
##   secret calls, handouts, whispers, interior changes) → travel (overland legs) → combat (six heroes and
##   fifteen monsters, two of them hidden, monsters run by the AI) → late_join (the sixth friend joins after
##   "two hours") → afternoon → save_resume (the DM closes, reopens the campaign and hosts again) →
##   duplicate (a friend opens a second window with the same identity) → limits (a hostile client sends
##   malformed, oversized and flooding packets) → finale → close.
## Friends chat, roll, move their heroes, mark the overland map, declare, answer roll calls and take their
## combat turns; four of them drop on purpose (mid-combat, mid-declaration, mid-roll, mid-interior change).
##
## Every seat measures itself: time spent in Net per frame (host CPU per event), the longest frame gap
## (freezes), memory, bytes received by message kind, command round trips, reconnect and catch-up times.
## Friends compare their replica with a fresh projected snapshot from the host every N events (desync) and
## scan every message they receive for the DM-only markers (the spoiler firewall).
##
## User args: --role=dm|player|hostile --name=Sam [--as=Sam2 --dup=1] --dir=WORK
## Prints "STRESS ..." lines, and "STRESS RESULT {json}" then "STRESS OK|FAIL <who>" at the end.

const DATA := "res://tools/dev/stress/data/stress.json"
const PHASES: Array[String] = ["host", "gather", "build", "explore", "travel", "combat", "late_join", "afternoon", "before_save", "save_resume", "duplicate", "limits", "finale", "close"]

var cfg: Dictionary = {}
var role := ""
var who := ""
var display := ""
var dir := ""
var dup := false
var rng := RandomNumberGenerator.new()
var started := 0
var done := false

# ------------------------------------------------------------------------------------------------ metrics
var met: Dictionary = {}
var checks: Dictionary = {}
var errors: _Errors
var _net_samples := PackedInt32Array()
var _net_total_us := 0
var _net_max_us := 0
var _net_phase: Dictionary = {}   # phase -> [frames, total_us, max_us, max_gap_ms]
var _last_frame_us := 0
var _gap_max_ms := 0
var _next_mem := 0
var _mem_first: Dictionary = {}
var _mem_last: Dictionary = {}
var _kinds: Dictionary = {}       # message kind -> [count, chars]
var _sent_at: Dictionary = {}     # command id -> ticks sent
var _rtts := PackedInt32Array()
var _refusals: Dictionary = {}
var _phase_seen := ""

# ------------------------------------------------------------------------------------------------ the tap
var _tapped: ClientSession = null
var _sync_pending := false
var _sync_sent := 0
var _last_check_seq := 0
var _force_check := false
var _markers: Array = []

# ------------------------------------------------------------------------------------------------ DM state
var phase := ""
var phase_at := 0
var campaign_id := ""
var setup: Dictionary = {}
var _queue: Array[Array] = []
var _queue_budget := 0.0
var _last_pump := 0
var _due: Dictionary = {}
var _answered: Dictionary = {}
var _call_seen: Dictionary = {}
var _handouts_left: Array[String] = []
var _interior_inside := false
var _runner: CombatRunner = null
var _ai: AiTurnRunner = null
var _turn_id := ""
var _turn_at := 0
var _turn_plan: Dictionary = {}
var _turn_step := 0
var _turn_stage := ""
var _step_at := 0
var _away_since: Dictionary = {}
var _resume_started := 0
var _seq_before_resume := 0
var _self_check_seq := 0
var _host_problems := 0
var _limits_before: Dictionary = {}
var _travel_n := 0

# ------------------------------------------------------------------------------------------------ friend state
var seat_id := ""
var _pstate := "wait_invite"
var _invite_used := ""
var _join_started := 0
var _joined_once := false
var _drop_at := 0
var _churn_done := false
var _churn_decl := ""
var _churn_call := ""
var _my_turn_seen := ""
var _calls_answered: Dictionary = {}
var _rolls_answered: Dictionary = {}
var _cmd_budget := 0.0
var _rate_at := 0
var _final_written := false
var _final_from := -1
var _dup_left_at := 0
var _rejoin_at := 0


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		if kv.size() == 2:
			match kv[0]:
				"role": role = kv[1]
				"name": display = kv[1]
				"as": who = kv[1]
				"dir": dir = kv[1]
				"dup": dup = kv[1] == "1"
	if who.is_empty():
		who = "DM" if role == "dm" else display
	var read := JsonUtil.read_file(DATA)
	cfg = read.value if read.ok and read.value is Dictionary else {}
	rng.seed = who.hash()
	Engine.max_fps = int(cfg.get("fps", 60))
	errors = _Errors.new()
	OS.add_logger(errors)
	started = Time.get_ticks_msec()
	_markers = cfg.get("dm_only_markers", [])
	seat_id = String((cfg.get("players", {}) as Dictionary).get(display, ""))
	if role == "hostile":
		return  # the hostile client drives its own raw connection (_hostile_tick)
	Net.set_process(false)  # this seat pumps Net itself, to time it (host CPU per event, freezes)
	Net.join_state_changed.connect(_on_join_state)
	if role == "dm":
		_dm_host()


func _exit_tree() -> void:
	if errors != null:
		OS.remove_logger(errors)


func _process(delta: float) -> void:
	var now_us := Time.get_ticks_usec()
	var gap := int((now_us - _last_frame_us) / 1000) if _last_frame_us > 0 else 0
	_last_frame_us = now_us
	if done:
		return
	if role == "hostile":
		_hostile_tick()
		return
	var t0 := Time.get_ticks_usec()
	var seq0 := _seq()
	var sent0 := Net.host.transport.bytes_sent if role == "dm" and Net.host != null and "bytes_sent" in Net.host.transport else 0
	Net._process(delta)
	var spent := int(Time.get_ticks_usec() - t0)
	_note_frame(spent, gap)
	if spent > 250000 and (int(met.get("slow_frames_printed", 0)) < 25 or spent > int(met.get("slowest_frame_us", 0))):
		# What a long frame was doing: how many events it ran and (on the host) how much it sent. The first 25,
		# then every new slowest one (run 3's 3 s frame in the limits phase came after the first 25).
		_bump("slow_frames_printed")
		met["slowest_frame_us"] = maxi(int(met.get("slowest_frame_us", 0)), spent)
		var sent1 := Net.host.transport.bytes_sent if role == "dm" and Net.host != null and "bytes_sent" in Net.host.transport else 0
		print("STRESS SLOW %s %.0f ms in %s: events #%d..#%d, %d bytes sent" % [who, spent / 1000.0, phase if role == "dm" else _read_phase(), seq0, _seq(), sent1 - sent0])
	_retap()
	var now := Time.get_ticks_msec()
	if now >= _next_mem:
		_next_mem = now + 5000
		_sample_memory()
	if role == "dm":
		_dm_tick(now)
	else:
		_player_tick(now)


func _note_frame(spent_us: int, gap_ms: int) -> void:
	var ph := phase if role == "dm" else _read_phase()
	if ph.is_empty():
		ph = "start"  # an empty key breaks the launcher's ConvertFrom-Json (PowerShell 5.1)
	_net_samples.append(spent_us)
	_net_total_us += spent_us
	_net_max_us = maxi(_net_max_us, spent_us)
	if not _net_phase.has(ph):
		_net_phase[ph] = [0, 0, 0, 0]
	var row: Array = _net_phase[ph]
	row[0] = int(row[0]) + 1
	row[1] = int(row[1]) + spent_us
	row[2] = maxi(int(row[2]), spent_us)
	row[3] = maxi(int(row[3]), gap_ms)
	if ph != "save_resume" and ph != "host":
		_gap_max_ms = maxi(_gap_max_ms, gap_ms)


## Work this seat does for the test itself (desync hashing) doesn't count as a freeze of the game.
func _skip_frame_gap() -> void:
	_last_frame_us = Time.get_ticks_usec()


func _sample_memory() -> void:
	var m := {"t_s": (Time.get_ticks_msec() - started) / 1000.0, "phase": phase if role == "dm" else _read_phase(),
		"static_mb": snappedf(OS.get_static_memory_usage() / 1048576.0, 0.01), "objects": int(Performance.get_monitor(Performance.OBJECT_COUNT)),
		"seq": _seq()}
	if _mem_first.is_empty() and m["phase"] in ["explore", "afternoon"]:
		_mem_first = m
	_mem_last = m
	print("STRESS MEM %s %s" % [who, JSON.stringify(m)])


func _seq() -> int:
	if role == "dm" and Net.host_store != null:
		return Net.host_store.last_seq
	return Net.seat.store.last_seq if Net.seat != null else 0


func _check(name: String, passed: bool, detail: String = "") -> void:
	if checks.has(name) and bool((checks[name] as Dictionary)["ok"]) == passed and String((checks[name] as Dictionary)["detail"]) == detail:
		return
	checks[name] = {"ok": passed, "detail": detail}
	print("STRESS CHECK %s %s %s %s" % [who, name, "PASS" if passed else "FAIL", detail])


func _bump(key: String, by: int = 1) -> void:
	met[key] = int(met.get(key, 0)) + by


# ------------------------------------------------------------------------------------------------ files

func _path(file_name: String) -> String:
	return dir.path_join(file_name)


func _write(file_name: String, text: String) -> void:
	var tmp := _path(file_name + ".part")
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	f.store_string(text)
	f.close()
	DirAccess.rename_absolute(tmp, _path(file_name))


func _has(file_name: String) -> bool:
	return FileAccess.file_exists(_path(file_name))


func _read(file_name: String) -> String:
	return FileAccess.get_file_as_string(_path(file_name)) if _has(file_name) else ""


var _phase_cache := ""
var _phase_read_at := 0


func _read_phase() -> String:
	var now := Time.get_ticks_msec()
	if now - _phase_read_at > 300:
		_phase_read_at = now
		var p := _read("phase.txt").strip_edges()
		if not p.is_empty():
			_phase_cache = p
	return _phase_cache


# ------------------------------------------------------------------------------------------------ the tap: every message this seat receives

## Puts this seat's tap in front of the ClientSession, so it sees each message before the replica changes.
func _retap() -> void:
	var s := Net.seat
	if s == _tapped or s == null:
		return
	_tapped = s
	_sync_pending = false
	_force_check = true
	var t := s.transport
	var session_cb := Callable(s, "_on_message")
	if t.message_received.is_connected(session_cb):
		t.message_received.disconnect(session_cb)
	t.message_received.connect(_tap)
	t.message_received.connect(session_cb)
	s.refused.connect(_on_refused)
	s.store.events_applied.connect(_on_applied)


func _kind_of(text: String) -> String:
	var at := text.rfind("\"kind\":\"")  # keys are sorted: the envelope's kind is the last one
	if at < 0:
		return "?"
	var from := at + 8
	return text.substr(from, text.find("\"", from) - from)


func _tap(_peer: int, text: String) -> void:
	var kind := _kind_of(text)
	if not _kinds.has(kind):
		_kinds[kind] = [0, 0, 0]
	var row: Array = _kinds[kind]
	row[0] = int(row[0]) + 1
	row[1] = int(row[1]) + text.length()
	row[2] = maxi(int(row[2]), text.length())
	_bump("chars_in", text.length())
	if role != "dm":
		_scan_markers(kind, text)
		if kind == "events" and not _saw_where_change and text.contains("interiors.where.changed"):
			_saw_where_change = true
	if kind == "welcome":
		met["last_welcome_chars"] = text.length()
		met["max_welcome_chars"] = maxi(int(met.get("max_welcome_chars", 0)), text.length())
	elif kind == "snapshot" and _sync_pending:
		_compare_snapshot(text)


func _scan_markers(kind: String, text: String) -> void:
	for mk: Variant in _markers:
		var m: Dictionary = mk
		var needle := String(m["text"])
		if text.contains(needle) and not (m.get("allowed", []) as Array).has(display):
			_bump("firewall_leaks")
			if int(met.get("firewall_leaks", 0)) <= 5:
				var at := text.find(needle)
				print("STRESS LEAK %s got \"%s\" in a %s message: …%s…" % [who, needle, kind, text.substr(maxi(0, at - 160), 320)])


func _on_refused(command_type: StringName, code: StringName, message: String) -> void:
	var key := "%s/%s" % [command_type, code]
	_refusals[key] = int(_refusals.get(key, 0)) + 1
	if int(_refusals[key]) <= 2:
		print("STRESS REFUSED %s %s: %s" % [who, key, message])


func _on_applied(evts: Array[GameEvent]) -> void:
	var now := Time.get_ticks_msec()
	for e in evts:
		if _sent_at.has(e.tx):
			_rtts.append(now - int(_sent_at[e.tx]))
			_sent_at.erase(e.tx)


## Sends a command through this seat, timing its round trip (sent → its events applied here).
func _cmd(type: StringName, payload: Dictionary) -> Result:
	if Net.seat == null:
		return Result.fail(&"no_seat", "no seat")
	var r := Net.seat.request(type, payload)
	if r.ok:
		_sent_at[String(r.value)] = Time.get_ticks_msec()
		_bump("commands_sent")
	return r


# ------------------------------------------------------------------------------------------------ desync checks

## Asks the host for a fresh snapshot of what this seat may see. On the reliable channel it arrives after
## every event sent before it, so the replica must equal it at that moment (else: a desync).
func _maybe_check(every: int) -> void:
	var s := Net.seat
	if s == null or not s.is_joined():
		return
	var now := Time.get_ticks_msec()
	if _sync_pending:
		if now - _sync_sent > int((cfg.get("checks", {}) as Dictionary).get("sync_timeout_ms", 30000)):
			_sync_pending = false
			_bump("desync_timeouts")
		return
	if not _force_check and s.store.last_seq - _last_check_seq < every:
		return
	_force_check = false
	_sync_pending = true
	_sync_sent = now
	s.transport.send(s.host_peer, Envelope.encode(&"sync"))


func _compare_snapshot(text: String) -> void:
	var s := Net.seat
	var parsed := JsonUtil.parse_object(text)
	if not parsed.ok:
		return
	var body: Dictionary = (parsed.value as Dictionary).get("body", {})
	var snap: Dictionary = body.get("snapshot", {})
	var seq := int(snap.get("last_seq", -1))
	if seq != s.store.last_seq:
		_bump("desync_skipped_resyncs")  # a resync the host sent on its own: my answer is still coming
		return
	_sync_pending = false
	_last_check_seq = seq
	_bump("desync_checks")
	met["sync_rtt_ms_max"] = maxi(int(met.get("sync_rtt_ms_max", 0)), Time.get_ticks_msec() - _sync_sent)
	var theirs: Dictionary = snap.get("state", {})
	var diff := _first_diff(theirs, s.store.state)
	if not diff.is_empty():
		_bump("desyncs")
		if int(met.get("desyncs", 0)) <= 5:
			print("STRESS DESYNC %s at #%d: %s" % [who, seq, diff])
	_skip_frame_gap()


static func _canon(v: Variant) -> String:
	return JSON.stringify(JSON.parse_string(JSON.stringify(v)), "", true)


## "" when the same; else the path where they first differ (into dictionaries and lists) and both values.
static func _first_diff(a: Variant, b: Variant, path: String = "", depth: int = 0) -> String:
	if _canon(a) == _canon(b):
		return ""
	if depth < 8 and a is Dictionary and b is Dictionary:
		var da: Dictionary = a
		var db: Dictionary = b
		var keys: Array = da.keys()
		for k: Variant in db.keys():
			if not keys.has(k):
				keys.append(k)
		keys.sort()
		for k: Variant in keys:
			if not da.has(k) or not db.has(k):
				return "%s/%s: only on the %s: %s" % [path, k, "host" if da.has(k) else "replica", _canon(da.get(k, db.get(k))).left(400)]
			var d := _first_diff(da[k], db[k], "%s/%s" % [path, k], depth + 1)
			if not d.is_empty():
				return d
	if depth < 8 and a is Array and b is Array:
		var la: Array = a
		var lb: Array = b
		for i in mini(la.size(), lb.size()):
			var d := _first_diff(la[i], lb[i], "%s[%d]" % [path, i], depth + 1)
			if not d.is_empty():
				return d + " (lists of %d on the host, %d in the replica)" % [la.size(), lb.size()]
		var longer: Array = la if la.size() > lb.size() else lb
		return "%s: the %s has %d more, first %s" % [path, "host" if la.size() > lb.size() else "replica", absi(la.size() - lb.size()), _canon(longer[mini(la.size(), lb.size())]).left(400)]
	return "%s: host %s | replica %s" % [path, _canon(a).left(400), _canon(b).left(400)]


# ================================================================================================ the DM

func _dm_host() -> void:
	var made := Vault.create_campaign("Stress campaign")
	if not made.ok:
		_finish(false, "couldn't create the campaign: " + made.message)
		return
	campaign_id = String(made.value)
	var opened := Vault.open_campaign(campaign_id)
	if not opened.ok:
		_finish(false, "couldn't open the campaign: " + opened.message)
		return
	setup = TableSetup.preset(TableSetup.PRESET_OUR_CAMPAIGN)
	setup["connection/address"] = "this_pc"
	setup["connection/open_router"] = false
	setup["seats/absent"] = "dm_pilots"
	setup["table/spectators"] = true
	setup["table/dm_notes"] = String((cfg.get("dm", {}) as Dictionary).get("dm_notes", "STRESS-DM-ONLY-NOTE"))
	var seats: Array = []
	var players: Dictionary = cfg.get("players", {})
	for p: String in players:
		var hero := String(players[p])
		seats.append({"id": hero, "character": "Hero 6" if hero == "hero6" else hero.capitalize(), "player": p})
	setup["seats"] = seats
	if not _open_table():
		return
	_goto("gather")


func _open_table() -> bool:
	var r := Net.host_online(setup, "", true)
	if not r.ok:
		_finish(false, "couldn't host: " + r.message)
		return false
	Net.host.problem.connect(func(_m: String) -> void: _host_problems += 1)
	_write("dm_port.txt", str(Net.listen_port()))
	_write("invite.txt", Net.invite.invite_message())
	return true


func _goto(p: String) -> void:
	if not phase.is_empty():
		met["events_in_" + phase] = _seq() - int(met.get("seq_at_" + phase, 0))
		met["seconds_in_" + phase] = (Time.get_ticks_msec() - phase_at) / 1000.0
	phase = p
	phase_at = Time.get_ticks_msec()
	met["seq_at_" + p] = _seq()
	_write("phase.txt", p)
	_due.clear()
	print("STRESS DM phase %s at #%d (%.0f s)" % [p, _seq(), (phase_at - started) / 1000.0])


func _phase_s(p: String) -> int:
	return int((cfg.get("phases_s", {}) as Dictionary).get(p, 60)) * 1000


func _timed_out() -> bool:
	return Time.get_ticks_msec() - phase_at > _phase_s(phase)


func _every(key: String, now: int) -> bool:
	var secs := float(((cfg.get("dm", {}) as Dictionary).get("every_s", {}) as Dictionary).get(key, 10))
	if not _due.has(key):
		_due[key] = now + int(secs * 1000.0 * rng.randf_range(0.3, 1.0))
		return false
	if now < int(_due[key]):
		return false
	_due[key] = now + int(secs * 1000.0)
	return true


func _q(type: StringName, payload: Dictionary) -> void:
	_queue.append([type, payload])


## The DM's own clicks, at most commands_per_s (the host's flood guard counts the DM's seat too).
func _pump(now: int) -> void:
	var rate := float((cfg.get("dm", {}) as Dictionary).get("commands_per_s", 12))
	_queue_budget = minf(rate, _queue_budget + (now - _last_pump) / 1000.0 * rate) if _last_pump > 0 else 1.0
	_last_pump = now
	while not _queue.is_empty() and _queue_budget >= 1.0:
		var item: Array = _queue.pop_front()
		_queue_budget -= 1.0
		var r := _cmd(StringName(item[0]), item[1] as Dictionary)
		if not r.ok:
			_bump("dm_send_failed")


func _caught_up() -> bool:
	return Net.seat != null and Net.host_store != null and Net.seat.store.last_seq == Net.host_store.last_seq and Net.seat.waiting_count() == 0 and _queue.is_empty()


func _people() -> Array[Dictionary]:
	return Net.lobby.people() if Net.lobby != null else ([] as Array[Dictionary])


func _actor_of(player_name: String) -> String:
	for p in _people():
		if String(p["name"]) == player_name:
			return String(p["actor"])
	return ""


## Here and seated (and ready, before the game starts: someone who joins a live table never marks ready).
func _players_here(names: Array, need_ready: bool = true) -> bool:
	for n: Variant in names:
		var found := false
		for p in _people():
			if String(p["name"]) == String(n) and String(p["status"]) == "here" and (bool(p["ready"]) or not need_ready) and not String(p["seat"]).is_empty():
				found = true
		if not found:
			return false
	return true


func _early_players() -> Array:
	var out: Array = []
	for p: String in cfg.get("players", {}):
		if p != String(cfg.get("late_joiner", "")):
			out.append(p)
	return out


func _all_players() -> Array:
	return (cfg.get("players", {}) as Dictionary).keys()


func _dm_tick(now: int) -> void:
	if Net.seat == null:
		return
	_pump(now)
	_watch_people(now)
	_dm_self_check()
	match phase:
		"gather":
			if _players_here(_early_players()):
				_check("gather", true, "%d friends in their seats after %.1f s" % [_early_players().size(), (now - phase_at) / 1000.0])
				Net.seat.lobby_request("start")
				Net.seat.lobby_request("set_scene", {"note": "stress"})
				_goto("build")
				_build()
			elif _timed_out():
				_check("gather", false, "not everyone arrived: " + JSON.stringify(_people().map(func(p: Dictionary) -> String: return "%s:%s" % [p["name"], p["status"]])))
				_finish(false, "gather timed out")
		"build":
			if _caught_up():
				Net.seat.lobby_request("lower_hands")
				Net.seat.lobby_request("reveal_scene")
				_goto("explore")
			elif _timed_out():
				_check("build", false, "the build never finished")
				_goto("explore")
		"explore", "afternoon":
			_explore(now)
			if _timed_out():
				if _interior_inside:
					_interior(false)
				_goto("travel" if phase == "explore" else "before_save")
		"before_save":
			# The DM's own last commands land first (run 1 saved #1119 while a whisper of the DM's was still
			# on its way: it became #1120 on disk, which is right, but the check compared the wrong seq).
			if _caught_up() or now - phase_at > 10000:
				_goto("save_resume")
				_save_and_resume()
		"travel":
			_answer_turns(now)
			if _every("travel_leg", now):
				_travel_leg()
			if _timed_out() and _caught_up():
				_goto("combat")
				_start_fight()
		"combat":
			_answer_turns(now)
			_fight(now)
		"late_join":
			_answer_turns(now)
			_explore_light(now)
			var late := String(cfg.get("late_joiner", ""))
			if _players_here([late], false):
				_check("late_join", true, "%s seated %.1f s after the go" % [late, (now - phase_at) / 1000.0])
				_goto("afternoon")
			elif _timed_out():
				_check("late_join", false, "%s never got in" % late)
				_goto("afternoon")
		"save_resume":
			_resume_tick(now)
		"duplicate":
			_answer_turns(now)
			if _has("dup_back.txt"):
				var p := _person(String(cfg.get("duplicate_of", "Sam")))
				var ok := not p.is_empty() and String(p["status"]) == "here" and String(p["seat"]) == String((cfg.get("players", {}) as Dictionary).get(cfg.get("duplicate_of", "Sam"), ""))
				_check("duplicate_identity", ok and _has("dup_kicked.txt") and _has("dup_joined.txt"),
					"second window took the seat, first window was told why, first window came back: %s" % ("yes" if ok else "no"))
				_goto("limits")
				_limits_before = {"dropped": Net.host.messages_dropped, "problems": _host_problems, "refused": Net.host.commands_refused, "errors": errors.count}
				_write("hostile_go.txt", "go")
			elif _timed_out():
				_check("duplicate_identity", false, "files: kicked=%s joined=%s done=%s back=%s" % [_has("dup_kicked.txt"), _has("dup_joined.txt"), _has("dup_done.txt"), _has("dup_back.txt")])
				_goto("limits")
				_limits_before = {"dropped": Net.host.messages_dropped, "problems": _host_problems, "refused": Net.host.commands_refused, "errors": errors.count}
				_write("hostile_go.txt", "go")
			elif now - phase_at < 100:
				pass
			elif not _has("dup_go.txt"):
				_write("dup_go.txt", "go")
		"limits":
			_answer_turns(now)
			if _has("hostile_done.txt") or _timed_out():
				met["limits_dropped"] = Net.host.messages_dropped - int(_limits_before.get("dropped", 0))
				met["limits_problems"] = _host_problems - int(_limits_before.get("problems", 0))
				met["limits_refused"] = Net.host.commands_refused - int(_limits_before.get("refused", 0))
				met["limits_host_errors"] = errors.count - int(_limits_before.get("errors", 0))
				var row: Array = _net_phase.get("limits", [0, 0, 0, 0])
				met["limits_net_ms_max"] = int(row[2]) / 1000.0
				_check("limits_host_survived", _has("hostile_done.txt") and Net.host != null, "hostile client done; host net max %.1f ms in this phase, %d messages dropped by the flood guard" % [float(met["limits_net_ms_max"]), int(met["limits_dropped"])])
				_goto("finale")
		"finale":
			_explore_light(now)
			_answer_turns(now)
			if now - phase_at > _phase_s("finale") and not _has("final_check.txt"):
				_write("final_check.txt", "go")
			if _has("final_check.txt"):
				var all_in := true
				for p: Variant in _all_players():
					if not _has("final_%s.txt" % p):
						all_in = false
				if all_in or now - phase_at > _phase_s("finale") + _phase_s("close"):
					_check("final_checks", all_in, "every friend ran a last desync check")
					_goto("close")
					_close_table()


## Who dropped and came back (from the host's lobby), and the DM piloting a dropped friend's hero.
func _watch_people(now: int) -> void:
	if Net.lobby == null:
		return
	for p in _people():
		var n := String(p["name"])
		if String(p["status"]) == "away" and not _away_since.has(n):
			_away_since[n] = now
			_bump("drops_seen")
		elif String(p["status"]) == "here" and _away_since.has(n):
			var ms := now - int(_away_since[n])
			_away_since.erase(n)
			met["away_ms_max"] = maxi(int(met.get("away_ms_max", 0)), ms)
			print("STRESS DM %s was away %.1f s" % [n, ms / 1000.0])
	for s: Variant in Net.seat.lobby.get("seats", []):
		var sd: Dictionary = s
		if String(sd.get("controller", "")) == "dm":
			met["dm_piloted_" + String(sd["id"])] = true


func _dm_self_check() -> void:
	var every := int((cfg.get("checks", {}) as Dictionary).get("self_check_every_events", 200))
	if Net.host_store == null or Net.host_store.last_seq - _self_check_seq < every or not _caught_up():
		return
	_self_check_seq = Net.host_store.last_seq
	_bump("dm_self_checks")
	var diff := _first_diff(Net.host_store.state, Net.seat.store.state)
	if not diff.is_empty():
		_bump("dm_desyncs")
		print("STRESS DESYNC DM at #%d: %s" % [Net.host_store.last_seq, diff])
	_skip_frame_gap()


# ------------------------------------------------------------------------------------------------ build

func _build() -> void:
	var problems := StorySample.fill(Net.host_store, int(Time.get_unix_time_from_system() * 1000.0))  # the DM's prep, on the DM's PC
	met["story_problems"] = problems.size()
	_q(TableModule.MAP_CREATE, {"id": "street", "name": "Market street", "cols": 30, "rows": 20, "ambient": "bright", "activate": true})
	_q(TableModule.MAP_CREATE, {"id": "inn", "name": "The Gilded Goose", "cols": 12, "rows": 10, "ambient": "dim", "activate": false})
	_q(InteriorModule.SPACE_SET, {"map": "inn", "name": "The Gilded Goose", "kind": "tavern"})
	_q(InteriorModule.PORTAL_SET, {"portal": {"id": "front", "name": "the front door", "kind": "door", "a": {"space": "street", "at": [12, 10.5]}, "b": {"space": "inn", "at": [6, 9.5]}}})
	_q(InteriorModule.PORTAL_SET, {"portal": {"id": "cellar", "name": "STRESS-SECRET-CELLAR hatch", "kind": "trapdoor", "hidden": true, "a": {"space": "street", "at": [14.5, 12.5]}, "b": {"space": "inn", "at": [1.5, 1.5]}}})
	var i := 0
	var players: Dictionary = cfg.get("players", {})
	for p: String in players:
		var hero := String(players[p])
		_q(TokenModule.CREATE, {"map": "street", "token": {"id": "tok_" + hero, "name": hero.capitalize(), "hero": hero, "at": [4.5 + i, 10.5], "size": "medium", "hp_visible": "party", "hp": {"cur": 30, "max": 30, "temp": 0}}})
		i += 1
	_q(HandoutModule.CREATE, {"id": "ho_secret", "kind": "letter", "title": "STRESS-SECRET-HANDOUT", "body": "Only the DM reads this."})
	for n in 8:
		var id := "ho_stress_%d" % n
		_handouts_left.append(id)
		_q(HandoutModule.CREATE, {"id": id, "kind": "letter", "title": "Handout %d" % (n + 1), "body": "A note found in the street. ".repeat(6 + n)})
	_handouts_left.append("ho_map")


# ------------------------------------------------------------------------------------------------ explore

func _explore(now: int) -> void:
	_answer_turns(now)
	_explore_light(now)
	var actors := _people().filter(func(p: Dictionary) -> bool: return String(p["role"]) == "player" and String(p["status"]) == "here")
	if _every("roll_call", now):
		Net.seat.turn_request("call", {"who": ["all"], "label": ["Perception", "Stealth", "Investigation", "Athletics"][rng.randi_range(0, 3)], "dc": 12, "group": true})
	if _every("secret_call", now) and not actors.is_empty():
		var target: Dictionary = actors[rng.randi_range(0, actors.size() - 1)]
		Net.seat.turn_request("call", {"who": [target["actor"]], "label": "Insight", "dc": int(((cfg.get("dm", {}) as Dictionary).get("combat", {}) as Dictionary).get("hidden_dc", 23)), "dc_hidden": true})
	if _every("handout", now) and not _handouts_left.is_empty():
		_q(HandoutModule.REVEAL, {"id": _handouts_left.pop_front(), "to": Vis.everyone()})
	if _every("interior", now):
		_interior(not _interior_inside)
	if _every("story_reveal", now):
		var reveals: Array = [[CodexModule.REVEAL, {"id": "river_wardens", "sections": ["identity", "overview"], "to": Vis.everyone()}],
			[NpcModule.REVEAL, {"id": "npc_keeper", "what": "exists", "to": Vis.everyone()}],
			[CodexModule.REVEAL, {"id": "night_market", "sections": ["identity"], "to": Vis.everyone()}],
			[QuestModule.SET_OBJECTIVE, {"id": "q_ferryman", "objective": "o2", "state": "done"}]]
		var pick: Array = reveals[rng.randi_range(0, reveals.size() - 1)]
		_q(StringName(pick[0]), pick[1] as Dictionary)


## The DM's own chatter, in every phase with players at the table.
func _explore_light(now: int) -> void:
	if _every("whisper", now):
		var sam := _actor_of(String(cfg.get("duplicate_of", "Sam")))
		if not sam.is_empty() and rng.randf() < 0.5:
			_q(ChatModule.POST, {"kind": "whisper", "text": "STRESS-WHISPER-TO-SAM: you notice a loose stone", "to": [sam]})
		else:
			_q(ChatModule.POST, {"kind": ["say", "broadcast", "ooc"][rng.randi_range(0, 2)], "text": "The DM describes the scene, beat %d." % rng.randi_range(1, 999)})


func _interior(inside: bool) -> void:
	_interior_inside = inside
	var heroes: Array = (cfg.get("players", {}) as Dictionary).values()
	if inside:
		_q(InteriorModule.PLACE, {"heroes": heroes, "space": "inn", "at": [5.5, 5.5]})
	else:
		_q(InteriorModule.PLACE, {"heroes": heroes, "space": "street", "at": [8.5, 10.5]})
	_bump("interior_changes")
	_write("interior_change.txt", str(int(met.get("interior_changes", 0))))  # the "drop during an interior change" churn waits for this


## Declarations: roll for it, then resolve; roll calls left open too long are closed.
func _answer_turns(now: int) -> void:
	var turns := Net.seat.turns
	var current_hero_actor := ""
	if phase == "combat" and _runner != null:
		current_hero_actor = _turn_actor
	for d: Variant in turns.get("declarations", []):
		var dd: Dictionary = d
		var id := String(dd["id"])
		var st := String(dd["status"])
		if String(dd.get("actor", "")) == current_hero_actor and not current_hero_actor.is_empty() and not _answered.has(id):
			continue  # the battle answers the hero whose turn it is
		if st == "pending" and not _answered.has(id):
			_answered[id] = "roll"
			Net.seat.turn_request("roll", {"id": id, "label": "Investigation", "dc": 12})
		elif st == "rolled" and String(_answered.get(id, "")) == "roll":
			_answered[id] = "resolved"
			Net.seat.turn_request("resolve", {"id": id, "success": rng.randf() < 0.6, "note": "stress"})
	for c: Variant in turns.get("calls", []):
		var call: Dictionary = c
		var id := String(call["id"])
		if String(call["status"]) != "open":
			continue
		if not _call_seen.has(id):
			_call_seen[id] = now
		elif now - int(_call_seen[id]) > 60000 and int(_call_seen[id]) > 0:
			_call_seen[id] = -1
			Net.seat.turn_request("call_close", {"id": id})
			_bump("calls_closed_by_dm")


# ------------------------------------------------------------------------------------------------ travel

func _travel_leg() -> void:
	var st := Net.seat.store.state
	var party := OverlandModule.party(st)
	var at := Vector2(float(party.get("x_m", 0.0)), float(party.get("z_m", 0.0)))
	_travel_n += 1
	var dirn := Vector2(1, 0) if _travel_n % 2 == 1 else Vector2(0, 1)
	var to := at + dirn * 1609.344 * 3.0
	if not OverlandPlaces.inside(to.x, to.y):
		to = at - dirn * 1609.344 * 3.0
	_q(OverlandModule.TRAVEL, {"path": [[at.x, at.y], [to.x, to.y]], "pace": "normal"})
	if _travel_n == 1:
		_q(OverlandModule.SUPPLIES, {"rations": 60, "size": 6})


# ------------------------------------------------------------------------------------------------ combat

var _turn_actor := ""


func _start_fight() -> void:
	var st := Net.seat.store.state
	var dice := CombatDice.new(Net.host.dice)
	var read := func() -> Dictionary: return Net.seat.store.state if Net.seat != null else {}
	var send := func(type: StringName, payload: Dictionary) -> Result: return _cmd(type, payload)
	_runner = CombatRunner.new(dice, read, send)
	_ai = AiTurnRunner.new(_runner, read, send)
	var specs: Array = []
	for hero: Variant in (cfg.get("players", {}) as Dictionary).values():
		var spec := CombatRunner.token_spec(st, "street", "tok_" + String(hero))
		if spec.has("character"):
			specs.append(spec)
	met["combat_heroes"] = specs.size()
	var monsters: Array = []
	var dmc: Dictionary = cfg.get("dm", {})
	for row: Variant in dmc.get("monsters", []):
		var r: Array = row
		monsters.append_array(CombatRunner.monster_specs(String(r[0]), int(r[1]), bool(r[2]), st, false))
	for row: Variant in dmc.get("hidden_monsters", []):
		var r: Array = row
		var hs: Array = CombatRunner.monster_specs(String(r[0]), 1, false, st, true)
		(hs[0] as Dictionary)["name"] = String(r[1])
		monsters.append_array(hs)
	met["combat_monsters"] = monsters.size()
	specs.append_array(CombatPlacement.place(st, monsters, "street", Vector2(22.5, 10.5), func(_id: String) -> String: return ""))
	var r := _runner.start(specs, "Stress fight")
	_check("combat_started", r.ok, r.message if not r.ok else "%d heroes, %d monsters" % [met["combat_heroes"], met["combat_monsters"]])


func _fight(now: int) -> void:
	var st := Net.seat.store.state
	var rounds := int(((cfg.get("dm", {}) as Dictionary).get("combat", {}) as Dictionary).get("rounds", 4))
	if _timed_out() or (CombatState.is_active(st) and CombatState.round_number(st) > rounds) or (now - phase_at > 5000 and not CombatState.is_active(st)):
		if CombatState.is_active(st):
			if not _caught_up():
				return
			met["combat_rounds"] = CombatState.round_number(st)
			met["combat_log_lines"] = CombatState.log_entries(st).size()
			_cmd(CombatModule.END, {})
			_check("combat", not _timed_out(), "%d rounds, %d log lines, %d events" % [met["combat_rounds"], met["combat_log_lines"], _seq() - int(met.get("seq_at_combat", 0))])
			_turn_actor = ""
			return
		_goto("late_join")
		_measure_snapshots("late_join")
		_write("late_go.txt", "go")
		return
	if not CombatState.is_active(st) or not _caught_up():
		return
	var cur := CombatState.current(st)
	if cur.is_empty():
		_runner.next_turn()
		return
	var cid := String(cur["id"])
	if cid != _turn_id:
		_turn_id = cid
		_turn_at = now
		_turn_plan = {}
		_turn_step = 0
		_turn_stage = "start"
		_turn_actor = ""
		_bump("combat_turns")
	var cdm: Dictionary = (cfg.get("dm", {}) as Dictionary).get("combat", {})
	if _turn_stage == "wait":
		if now - _step_at > 2500:
			_bump("next_turn_retries")
			_end_turn()
		return
	if CombatState.home(st, cur) == CombatState.HOME_CHARACTER:
		_hero_turn(now, st, cur, int(cdm.get("hero_wait_ms", 2500)))
	elif bool(cur.get("hidden", false)) or CombatState.is_defeated(st, cur):
		_end_turn()
	else:
		_monster_turn(now, st, cur, int(cdm.get("step_ms", 150)))


func _hero_turn(now: int, st: Dictionary, cur: Dictionary, wait_ms: int) -> void:
	var chr := String(cur.get("character", ""))
	var hero := ""
	var linked := LobbyHeroes.linked(st)
	for h: Variant in linked:
		if String(linked[h]) == chr:
			hero = String(h)
	_turn_actor = ""
	for p in _people():
		if String(p["seat"]) == hero and String(p["status"]) == "here":
			_turn_actor = String(p["actor"])
	match _turn_stage:
		"start":
			var decl := _pending_decl(_turn_actor)
			if not decl.is_empty() or _turn_actor.is_empty() or now - _turn_at > wait_ms:
				if decl.is_empty():
					_bump("hero_turns_without_declaration")
				else:
					_answered[String(decl["id"])] = "battle"
					Net.seat.turn_request("done", {"id": decl["id"], "note": "the battle rolls it"})
				var target := _nearest_foe(st, cur)
				var acts := CombatRunner.actions_for(st, cur)
				if not target.is_empty() and not acts.is_empty() and not CombatState.is_defeated(st, cur):
					var r := _runner.attack(String(cur["id"]), String(target["id"]), acts[0])
					_bump("hero_attacks" if r.ok else "hero_attacks_refused")
				_turn_stage = "end"
				_step_at = now
		"end":
			if now - _step_at > 150:
				_end_turn()


func _monster_turn(now: int, st: Dictionary, cur: Dictionary, step_ms: int) -> void:
	if _turn_stage == "start":
		_turn_plan = MonsterBrain.plan(st, String(cur["id"]), rng.randi_range(1, 99999))
		_turn_step = 0
		_turn_stage = "steps"
		_step_at = now
		return
	if now - _step_at < step_ms:
		return
	var steps: Array = _turn_plan.get("steps", [])
	if _turn_step >= steps.size() or _turn_step > 12:
		_end_turn()
		return
	var r := _ai.run_step(_turn_plan, _turn_step)
	_bump("monster_steps" if r.ok else "monster_steps_refused")
	_turn_step += 1
	_step_at = now


func _end_turn() -> void:
	var r := _runner.next_turn()
	if not r.ok:
		_bump("next_turn_refused")
	_turn_stage = "wait"
	_step_at = Time.get_ticks_msec()


func _pending_decl(actor: String) -> Dictionary:
	if actor.is_empty():
		return {}
	for d: Variant in Net.seat.turns.get("declarations", []):
		var dd: Dictionary = d
		if String(dd.get("actor", "")) == actor and String(dd["status"]) == "pending" and not _answered.has(String(dd["id"])):
			return dd
	return {}


func _nearest_foe(st: Dictionary, me: Dictionary) -> Dictionary:
	var my_tok := CombatState.token_of(st, me)
	var at := TableData.token_pos(my_tok) if not my_tok.is_empty() else Vector2.ZERO
	var best: Dictionary = {}
	var best_d := INF
	for c: Dictionary in CombatState.in_order(st):
		if CombatState.home(st, c) == CombatState.HOME_CHARACTER or bool(c.get("hidden", false)) or CombatState.is_defeated(st, c):
			continue
		var tok := CombatState.token_of(st, c)
		var dist := at.distance_to(TableData.token_pos(tok)) if not tok.is_empty() else 999.0
		if dist < best_d:
			best_d = dist
			best = c
	return best


# ------------------------------------------------------------------------------------------------ snapshots, save and resume, closing

func _measure_snapshots(when: String) -> void:
	var t0 := Time.get_ticks_usec()
	var full := JSON.stringify(Net.host_store.to_snapshot())
	met["dm_snapshot_chars_" + when] = full.length()
	met["dm_snapshot_ms_" + when] = (Time.get_ticks_usec() - t0) / 1000.0
	met["history_events_" + when] = Net.host_store.history.size()
	var dmv := Net.host.visibility.viewer(Net.host_store.state, "dm", "dm")
	met["dm_capped_snapshot_chars_" + when] = JSON.stringify(Net.host.visibility.snapshot_for(Net.host_store, dmv)).length()
	var sam := _actor_of(String(cfg.get("duplicate_of", "Sam")))
	if not sam.is_empty():
		t0 = Time.get_ticks_usec()
		var v := Net.host.visibility.viewer(Net.host_store.state, sam, "player")
		var proj := JSON.stringify(Net.host.visibility.snapshot_for(Net.host_store, v))
		met["player_snapshot_chars_" + when] = proj.length()
		met["player_snapshot_ms_" + when] = (Time.get_ticks_usec() - t0) / 1000.0
	print("STRESS DM snapshots at %s: DM %d chars (%d events of history), a player %d chars" % [when, int(met["dm_snapshot_chars_" + when]), int(met["history_events_" + when]), int(met.get("player_snapshot_chars_" + when, 0))])
	_skip_frame_gap()


func _save_and_resume() -> void:
	_resume_started = Time.get_ticks_msec()
	var host_store := Net.host_store
	Net.stop()
	# What the host had applied when it stopped: that's what must come back.
	_seq_before_resume = host_store.last_seq
	var state_before := _canon(host_store.state)
	var closed := Vault.close_campaign()
	var opened := Vault.open_campaign(campaign_id)
	if not closed.ok or not opened.ok:
		_check("save_resume", false, "close: %s, open: %s" % [closed.message, opened.message])
	# What the campaign kept on disk, before hosting again re-links the seats (that adds a few events).
	var kept_seq := int(Vault.loaded.get("last_seq", -1))
	var same := _canon(Vault.loaded.get("state", {})) == state_before
	_check("resume_state_intact", kept_seq == _seq_before_resume and same,
		"saved at #%d, reopened at #%d, state %s, %d events of undo history kept" % [_seq_before_resume, kept_seq, "identical" if same else "DIFFERENT", (Vault.loaded.get("history", []) as Array).size()])
	if not _open_table():
		return
	met["resume_host_ms"] = Time.get_ticks_msec() - _resume_started
	met["resume_relink_events"] = Net.host_store.last_seq - kept_seq
	_self_check_seq = Net.host_store.last_seq
	_tapped = null


func _resume_tick(now: int) -> void:
	if Net.seat == null:
		return
	var names: Array = _all_players()
	if _players_here(names):
		if Net.lobby.phase != TableLobby.PHASE_PLAYING:
			Net.seat.lobby_request("start")
			return
		met["resume_all_back_ms"] = now - _resume_started
		_check("save_resume", true, "everyone back in their seats %.1f s after the DM closed (host reopened in %d ms)" % [(now - _resume_started) / 1000.0, int(met.get("resume_host_ms", 0))])
		_goto("duplicate")
	elif _timed_out():
		_check("save_resume", false, "not back: " + JSON.stringify(_people().map(func(p: Dictionary) -> String: return "%s:%s:%s" % [p["name"], p["status"], p["ready"]])))
		if Net.lobby.phase != TableLobby.PHASE_PLAYING:
			Net.seat.lobby_request("start")
		_goto("duplicate")


func _person(player_name: String) -> Dictionary:
	for p in _people():
		if String(p["name"]) == player_name:
			return p
	return {}


func _close_table() -> void:
	_measure_snapshots("end")
	met["host_events"] = Net.host_store.last_seq
	met["host_commands_run"] = Net.host.commands_run
	met["host_commands_refused"] = Net.host.commands_refused
	met["host_messages_dropped"] = Net.host.messages_dropped
	met["host_problems"] = _host_problems
	var s := Net.stats()
	met["host_bytes_sent"] = int(s.get("bytes_sent", 0))
	met["host_messages_sent"] = int(s.get("messages_sent", 0))
	met["host_bytes_received"] = int(s.get("bytes_received", 0))
	Net.stop()
	Vault.close_campaign()
	await get_tree().create_timer(1.5).timeout
	_write("stop.txt", "stop")
	_finish(true, "the DM played the whole session")


# ================================================================================================ a friend

func _player_tick(now: int) -> void:
	var ph := _read_phase()
	_track_stall(now, ph)
	match _pstate:
		"wait_invite":
			if dup and not _has("dup_go.txt"):
				return
			if who == String(cfg.get("late_joiner", "")) and not _has("late_go.txt"):
				return
			if _has("invite.txt") and _has("proxy_ports.json"):
				_join()
		"wait_new_invite":
			if _read("invite.txt") != _invite_used and _has("invite.txt"):
				_join()
		"wait_dup_done":
			if _has("dup_done.txt"):
				_join()
		"rejoin_later":
			if now >= _rejoin_at:
				_join()
		"in":
			_play(now, ph)
	if _pstate == "in" or _pstate == "joining":
		_maybe_check(int((cfg.get("checks", {}) as Dictionary).get("desync_every_events", 120)))
	if ph == "close" and _pstate != "in" and _pstate != "joining" and now - started > 5000 and not done:
		_finish_player()


func _join() -> void:
	var text := _read("invite.txt")
	var code := InviteCode.read(text)
	if not code.ok:
		return
	var ports: Variant = JSON.parse_string(_read("proxy_ports.json"))
	var port := int((ports as Dictionary).get(who, 0)) if ports is Dictionary else 0
	if port <= 0:
		return
	var real: InviteCode = code.value
	var via := InviteCode.create("127.0.0.1", port, real.secret)
	if not via.ok:
		_finish(false, "couldn't make the proxy code: " + via.message)
		return
	_invite_used = text
	_join_started = Time.get_ticks_msec()
	_pstate = "joining"
	var r := Net.join(via.value as InviteCode, display)
	if not r.ok:
		_bump("join_errors")
		_pstate = "rejoin_later"
		_rejoin_at = Time.get_ticks_msec() + 2000
	_retap()


func _on_join_state(state: StringName, text: String) -> void:
	if role == "dm" or done:
		return
	var now := Time.get_ticks_msec()
	match state:
		&"joined":
			var took := now - (_drop_at if _drop_at > 0 else _join_started)
			if not _joined_once:
				_joined_once = true
				met["first_join_ms"] = now - _join_started
				met["first_welcome_chars"] = int(met.get("last_welcome_chars", 0))
				print("STRESS %s joined in %d ms (welcome %d chars)" % [who, now - _join_started, int(met["first_welcome_chars"])])
				if who == String(cfg.get("late_joiner", "")):
					_check("late_join_catch_up", now - _join_started <= int((cfg.get("limits", {}) as Dictionary).get("late_join_ms_max", 15000)),
						"%d ms to join after %d events, welcome %d chars" % [now - _join_started, Net.seat.store.last_seq, int(met["first_welcome_chars"])])
			else:
				_bump("rejoins")
				met["rejoin_ms_max"] = maxi(int(met.get("rejoin_ms_max", 0)), took)
				print("STRESS %s back at the table after %d ms" % [who, took])
			_drop_at = 0
			_pstate = "in"
			_force_check = true
			if dup:
				var seat := String((Net.seat.lobby.get("you", {}) as Dictionary).get("seat", ""))
				_check("dup_took_the_seat", seat == seat_id, "seat %s" % seat)
				_write("dup_joined.txt", seat)
				_dup_left_at = now + 4000
			elif _has("dup_kicked.txt") and _has("dup_done.txt") and not _has("dup_back.txt") and who == String(cfg.get("duplicate_of", "Sam")):
				var seat := String((Net.seat.lobby.get("you", {}) as Dictionary).get("seat", ""))
				_check("dup_first_window_back", seat == seat_id, "seat %s" % seat)
				_write("dup_back.txt", seat)
		&"reconnecting":
			if _drop_at == 0:
				_drop_at = now
			_bump("reconnect_attempts")
		&"failed":
			_pstate = "lost"
			if text.contains("another window"):
				_check("dup_first_window_told", true, text)
				_write("dup_kicked.txt", text)
				_pstate = "wait_dup_done"
				_drop_at = now
			elif text.contains("closed the table"):
				if _read_phase() == "close":
					_finish_player()
				else:
					_pstate = "wait_new_invite"  # the DM saved and is hosting again: a new code
					_drop_at = now
			elif dup and text.contains("left"):
				pass
			else:
				_bump("join_failures")
				print("STRESS %s join failed: %s" % [who, text])
				_pstate = "rejoin_later"
				_rejoin_at = now + 2000
				if _drop_at == 0:
					_drop_at = now


func _play(now: int, ph: String) -> void:
	var s := Net.seat
	if s == null or not s.is_joined():
		return
	var you: Dictionary = s.lobby.get("you", {})
	if String(you.get("seat", "")) == seat_id and not bool(you.get("ready", false)) and String(s.lobby.get("phase", "")) != "playing":
		if _spend(now):
			s.lobby_request("ready", {"ready": true})
	if dup:
		if _dup_left_at > 0 and now >= _dup_left_at:
			_dup_left_at = 0
			_cmd(ChatModule.POST, {"kind": "say", "text": "Oops, two windows."})
			Net.leave()
			_write("dup_done.txt", "left")
			_finish(true, "second window took the seat and left")
		return
	if not _final_written and _has("final_check.txt"):
		if _final_from < 0:
			_final_from = int(met.get("desync_checks", 0))
			_force_check = true
		elif int(met.get("desync_checks", 0)) > _final_from:
			_final_written = true
			_write("final_%s.txt" % who, "done")
	_answer_rolls(now)
	_churn(now, ph)
	if String(s.lobby.get("phase", "")) != "playing":
		return
	var st := s.store.state
	var my_turn := _is_my_combat_turn(st)
	var per_min: Dictionary = (cfg.get("player", {}) as Dictionary).get("per_min", {})
	var fps := float(cfg.get("fps", 60))
	var chance := func(key: String) -> bool: return rng.randf() < float(per_min.get(key, 0.0)) / 60.0 / fps
	if bool(chance.call("chat")) and _spend(now):
		if bool((cfg.get("player", {}) as Dictionary).get("typing", true)):
			_cmd(PresenceModule.TYPING, {"on": true})
		if display == "Kim" and rng.randf() < 0.3:
			var lee := _actor_named("Lee")
			if not lee.is_empty():
				_cmd(ChatModule.POST, {"kind": "whisper", "text": "STRESS-WHISPER-KIM-LEE meet me by the well", "to": [lee]})
		else:
			_cmd(ChatModule.POST, {"kind": ["say", "say", "ooc", "emote"][rng.randi_range(0, 3)], "text": "%s says something about the %s (%d)" % [display, ["weather", "bell", "ferry", "cheese", "goblins"][rng.randi_range(0, 4)], rng.randi_range(1, 9999)]})
	if bool(chance.call("roll")) and _spend(now):
		_cmd(ChatModule.POST, {"kind": "roll", "expr": ["1d20+3", "2d6+2", "1d8", "4d6"][rng.randi_range(0, 3)]})
	if bool(chance.call("marker")) and _spend(now):
		var party := OverlandModule.party(st)
		_cmd(OverlandModule.MARKER_SET, {"id": "mk_%s_%d" % [who.to_lower(), rng.randi_range(0, 3)], "x_m": float(party.get("x_m", 0.0)) + rng.randf_range(-500, 500), "z_m": float(party.get("z_m", 0.0)) + rng.randf_range(-500, 500)})
	var in_fight := CombatState.is_active(st)
	if in_fight:
		if my_turn and _my_turn_seen != CombatState.current_id(st):
			_my_turn_seen = CombatState.current_id(st)
			if _spend(now):
				_move_hero(st, Vector2(1, 0))
			s.turn_request("submit", {"intent": "Attack the nearest foe", "steps": [{"kind": "action", "text": "Attack"}]})
			_bump("combat_turns_taken")
	else:
		if bool(chance.call("move")) and _spend(now):
			_move_hero(st, [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)][rng.randi_range(0, 3)])
		var churn_when := String(((cfg.get("churn", {}) as Dictionary).get(display, {}) as Dictionary).get("when", ""))
		var must_declare := churn_when == "after_declaring" and _churn_decl.is_empty() and not _churn_done and now - phase_at > 20000
		if (bool(chance.call("declare")) or must_declare) and _spend(now) and ph in ["explore", "afternoon", "finale"]:
			s.turn_request("submit", {"intent": "I search the %s" % ["stalls", "alley", "bar", "cellar door"][rng.randi_range(0, 3)], "steps": [{"kind": "action", "text": "Investigation"}]})
			_bump("declarations")
			if churn_when == "after_declaring" and not _churn_done:
				_churn_decl = "pending"


## Roll calls and declarations the DM asked this seat to roll (after a human-ish pause).
func _answer_rolls(now: int) -> void:
	var s := Net.seat
	for c: Variant in s.turns.get("calls", []):
		var call: Dictionary = c
		if String(call["status"]) != "open":
			continue
		for t: Variant in call.get("targets", []):
			var td: Dictionary = t
			if String(td.get("actor", "")) != s.actor or td.has("result"):
				continue
			var id := String(call["id"])
			if display == "Ash" and not _churn_done and _churn_call.is_empty():
				_churn_call = id
				return  # Ash's line goes down before rolling (see _churn)
			if not _calls_answered.has(id):
				_calls_answered[id] = now + rng.randi_range(300, 2000)
			elif int(_calls_answered[id]) > 0 and now >= int(_calls_answered[id]):
				_calls_answered[id] = 0
				s.turn_request("call_roll", {"id": id, "seed": who})
				if id == _churn_call:
					_check("ash_rolled_after_reconnect", true, "the open roll call survived the drop")
	for d: Variant in s.turns.get("declarations", []):
		var dd: Dictionary = d
		var id := String(dd["id"])
		if String(dd.get("actor", "")) != s.actor:
			continue
		if _churn_decl == "pending":
			_churn_decl = id
		if String(dd["status"]) == "roll" and not _rolls_answered.has(id):
			_rolls_answered[id] = true
			s.turn_request("roll_now", {"id": id, "seed": who})
		if id == _churn_decl and _churn_done and String(dd["status"]) == "done":
			_check("lee_declaration_survived", true, "declared, dropped, and the DM's answer still came through")


## The planned drops: mid-combat (cut line), mid-declaration (closed), mid-roll (cut), mid-interior change.
func _churn(now: int, ph: String) -> void:
	if _churn_done:
		return
	var plan: Dictionary = (cfg.get("churn", {}) as Dictionary).get(display, {})
	if plan.is_empty() or dup:
		return
	var s := Net.seat
	var go := false
	match String(plan.get("when", "")):
		"my_combat_turn":
			go = _is_my_combat_turn(s.store.state) and CombatState.round_number(s.store.state) >= int(plan.get("round", 2))
		"after_declaring":
			go = not _churn_decl.is_empty() and _churn_decl != "pending"
		"roll_call_open":
			go = not _churn_call.is_empty()
		"interior_change":
			go = (_saw_where_change or _has("interior_change.txt")) and ph in ["explore", "afternoon"]
	if not go:
		return
	_churn_done = true
	_drop_at = now
	met["churn"] = String(plan.get("when", ""))
	print("STRESS %s dropping on purpose (%s, %s)" % [who, plan.get("when", ""), plan.get("how", "")])
	if String(plan.get("how", "")) == "cut":
		_write("cut_%s.txt" % who, str(plan.get("seconds", 15)))
		_cut_until = now + int(plan.get("seconds", 15)) * 1000
	else:
		s.transport.close()  # the client hangs up: Net reconnects by itself


var _saw_where_change := false


func _is_my_combat_turn(st: Dictionary) -> bool:
	if not CombatState.is_active(st) or Net.seat == null:
		return false
	var cur := CombatState.current(st)
	var heroes: Dictionary = Net.seat.lobby.get("heroes", {})
	var mine: Dictionary = heroes.get(seat_id, {})
	return not cur.is_empty() and String(cur.get("character", "")) == String(mine.get("character_id", "?"))


func _move_hero(st: Dictionary, step: Vector2) -> void:
	var maps := TableData.maps(st)
	for map_id: Variant in maps:
		var tok := InteriorModule.hero_token(maps[map_id] as Dictionary, seat_id)
		if tok.is_empty():
			continue
		var at := TableData.token_pos(tok) + step
		at.x = clampf(at.x, 1.5, 9.5 if String(map_id) == "inn" else 27.5)
		at.y = clampf(at.y, 1.5, 8.5 if String(map_id) == "inn" else 17.5)
		_cmd(TokenModule.MOVE, {"map": String(map_id), "id": String(tok["id"]), "path": [[at.x, at.y]]})
		_bump("moves")
		return


func _actor_named(player_name: String) -> String:
	for p: Variant in Net.seat.lobby.get("people", []):
		if String((p as Dictionary)["name"]) == player_name:
			return String((p as Dictionary)["actor"])
	return ""


## The longest a friend's table stood still while the DM was playing (the DM makes several events a second):
## what a player feels after a cut, whether ENet rode it out or had to reconnect. A cut the line survives
## without a reconnect ends here too (the table moved again after the cut), so it isn't counted as a rejoin.
var _seq_seen := -1
var _seq_moved_at := 0
var _cut_until := 0


func _track_stall(now: int, ph: String) -> void:
	var seq: int = Net.seat.store.last_seq if Net.seat != null and _pstate == "in" else -1
	if not _joined_once or dup or ph in ["", "start", "host", "gather", "before_save", "save_resume", "close"] or _seq_moved_at == 0:
		_seq_moved_at = now  # the DM is quiet or away on purpose
		_seq_seen = seq
		return
	if seq != _seq_seen and seq > 0:
		var gap := now - _seq_moved_at
		if gap > int(met.get("stall_ms_max", 0)):
			met["stall_ms_max"] = gap
			met["stall_where"] = "%s, until #%d" % [ph, seq]
		_seq_seen = seq
		_seq_moved_at = now
		if _cut_until > 0 and now > _cut_until and _drop_at > 0 and _pstate == "in":
			print("STRESS %s rode out the cut without reconnecting: the table moved again %d ms after it began" % [who, now - _drop_at])
			met["cut_rode_out_ms"] = now - _drop_at
			_drop_at = 0
			_cut_until = 0


## Players' own click rate (max_commands_per_s).
func _spend(now: int) -> bool:
	var rate := float((cfg.get("player", {}) as Dictionary).get("max_commands_per_s", 4))
	_cmd_budget = minf(rate, _cmd_budget + (now - _rate_at) / 1000.0 * rate) if _rate_at > 0 else rate
	_rate_at = now
	if _cmd_budget < 1.0:
		return false
	_cmd_budget -= 1.0
	return true


func _finish_player() -> void:
	var lim: Dictionary = cfg.get("limits", {})
	if not dup:
		_check("desync", int(met.get("desyncs", 0)) == 0 and int(met.get("desync_checks", 0)) > 0, "%d checks, %d mismatches, %d timeouts" % [int(met.get("desync_checks", 0)), int(met.get("desyncs", 0)), int(met.get("desync_timeouts", 0))])
		_check("firewall", int(met.get("firewall_leaks", 0)) == 0, "%d DM-only markers seen" % int(met.get("firewall_leaks", 0)))
		if int(met.get("rejoins", 0)) > 0:
			_check("reconnects", int(met.get("rejoin_ms_max", 0)) <= int(lim.get("reconnect_ms_max", 40000)), "%d rejoins, slowest %d ms" % [int(met.get("rejoins", 0)), int(met.get("rejoin_ms_max", 0))])
		var plan: Dictionary = (cfg.get("churn", {}) as Dictionary).get(display, {})
		if not plan.is_empty():
			var back := int(met.get("rejoins", 0)) > 0 or met.has("cut_rode_out_ms")
			_check("churn_" + String(plan.get("when", "")), _churn_done and back, "dropped: %s, came back: %d, rode out the cut: %s" % [_churn_done, int(met.get("rejoins", 0)), "%d ms" % int(met["cut_rode_out_ms"]) if met.has("cut_rode_out_ms") else "no"])
		_check("longest_stall", int(met.get("stall_ms_max", 0)) <= int(lim.get("stall_ms_max", 45000)), "the table stood still at most %d ms (%s)" % [int(met.get("stall_ms_max", 0)), str(met.get("stall_where", "-"))])
		if display == "Lee" and not checks.has("lee_declaration_survived"):
			_check("lee_declaration_survived", false, "declaration %s never resolved after the drop" % _churn_decl)
		if display == "Ash" and not checks.has("ash_rolled_after_reconnect"):
			_check("ash_rolled_after_reconnect", false, "call %s" % _churn_call)
	_finish(true, "%s played to the end" % who)


# ================================================================================================ the hostile client

var _h_conn: ENetConnection = null
var _h_peer: ENetPacketPeer = null
var _h_stage := "wait"
var _h_at := 0
var _h_res: Dictionary = {}
var _h_kinds: Dictionary = {}
var _h_types: Array[StringName] = []
var _h_i := 0
var _h_next := ""   # the stage to go back to after a reconnect
var _h_protocol := Envelope.VERSION


func _hostile_tick() -> void:
	var now := Time.get_ticks_msec()
	if _h_conn != null:
		_h_service()
	# The host may hang up on what it just got (that's allowed): note where, come back, carry on.
	if _h_stage in ["malformed", "fuzz", "oversized", "flood"] and (_h_peer == null or _h_peer.get_state() != ENetPacketPeer.STATE_CONNECTED):
		_h_res["hung_up_before_" + _h_stage] = true
		_bump("hostile_reconnects")
		if int(met.get("hostile_reconnects", 0)) > 6:
			_h_done("the host kept hanging up: " + JSON.stringify(_h_res))
			return
		_h_drop()
		_h_next = _h_stage
		_h_stage = "wait"
	match _h_stage:
		"wait":
			if _has("hostile_go.txt") and _has("invite.txt") and _has("dm_port.txt"):
				_h_conn = ENetConnection.new()
				_h_conn.create_host(1, EnetTransport.CHANNELS)
				_h_conn.dtls_client_setup(EnetTransport.TLS_NAME, TLSOptions.client_unsafe())
				_h_conn.compress(ENetConnection.COMPRESS_ZSTD)
				_h_peer = _h_conn.connect_to_host("127.0.0.1", _read("dm_port.txt").strip_edges().to_int(), EnetTransport.CHANNELS)
				_h_stage = "connecting"
				_h_at = now
		"connecting":
			if _h_peer != null and _h_peer.get_state() == ENetPacketPeer.STATE_CONNECTED:
				var code: InviteCode = InviteCode.read(_read("invite.txt")).value
				_h_send(Envelope.encode(&"hello", {"name": "Zed", "client_id": "c_hostile_" + str(now), "app": AppInfo.version(), "protocol": _h_protocol, "secret": code.secret.hex_encode()}))
				_h_stage = "hello"
				_h_at = now
			elif now - _h_at > 30000:
				if _h_protocol != Envelope.VERSION:
					# The flood just ended: a host still digging out of it may not take a new link this soon.
					_h_res["old_protocol_refused"] = "not reached: the host didn't take a new link within 30 s of the flood"
					_h_done("")
				else:
					_h_done("never connected")
		"hello":
			if _h_protocol != Envelope.VERSION and (_h_kinds.has("join_refused") or _h_peer == null):
				_h_res["old_protocol_refused"] = _h_kinds.has("join_refused")
				_h_done("" if _h_kinds.has("join_refused") else "a hello from another protocol was dropped without a reason")
			elif _h_kinds.has("welcome"):
				_h_res["welcomed_as"] = "spectator or player"
				_h_stage = _h_next if not _h_next.is_empty() else "malformed"
				_h_next = ""
				_h_at = now
			elif now - _h_at > 15000:
				_h_done("never welcomed: " + JSON.stringify(_h_kinds))
		"malformed":
			for t: String in ["{", "null", "[]", "{\"v\":1}", "{\"v\":1,\"kind\":\"command\",\"body\":[]}", "{\"v\":1,\"kind\":\"command\",\"body\":{}}",
					"{\"v\":1,\"kind\":\"command\",\"body\":{\"type\":5,\"payload\":\"x\"}}", "{\"v\":1,\"kind\":\"nope\",\"body\":{}}", "{\"v\":1,\"kind\":\"hello\",\"body\":{}}",
					"{\"v\":1,\"kind\":\"lobby\",\"body\":{\"op\":\"set_name\",\"args\":[1,2]}}", "{\"v\":1,\"kind\":\"turn\",\"body\":{\"op\":\"submit\",\"args\":{\"steps\":\"x\"}}}",
					"{\"v\":1,\"kind\":\"asset\",\"body\":{\"op\":\"want\",\"hash\":{}}}", "{\"v\":1,\"kind\":\"sync\",\"body\":{}}"]:
				_h_send(t)
			_h_raw(PackedByteArray([0xff, 0xfe, 0xfd, 0x80, 0x81, 0x00, 0xc3]))
			_h_raw("{\"v\":1,\"kind\":\"command\",\"body\":{\"type\":\"chat.message.post\",\"payload\":{\"text\":\"".to_utf8_buffer() + PackedByteArray([0xc3, 0x28, 0xa0, 0xa1]) + "\"}}}".to_utf8_buffer())
			_h_res["malformed_sent"] = 15
			_h_types = Modules.registry().command_types()
			_h_stage = "fuzz"
			_h_at = now
			_h_i = 0
		"oversized":
			if now - _h_at < 1000:
				return
			var kb := int((cfg.get("hostile", {}) as Dictionary).get("oversized_kb", 1400))
			_h_send(Envelope.encode(&"command", {"id": "big1", "type": "chat.message.post", "payload": {"kind": "say", "text": "A".repeat(kb * 1024)}}))
			_h_send(Envelope.encode(&"command", {"id": "big2", "type": "chat.message.post", "payload": {"kind": "say", "text": "B".repeat(900 * 1024)}}))
			var depth := int((cfg.get("hostile", {}) as Dictionary).get("deep_nesting", 20000))
			_h_send("{\"v\":1,\"kind\":\"command\",\"body\":{\"type\":\"chat.message.post\",\"payload\":" + "[".repeat(depth) + "]".repeat(depth) + "}}")
			_h_res["oversized_sent"] = 3
			_h_stage = "flood"
			_h_at = now
		"fuzz":
			if now - _h_at < 1000:
				return
			var garbage: Array = [{}, {"id": 5}, {"id": [], "map": {}}, {"map": "street", "id": "tok_avander", "path": "x"}, {"text": 7, "kind": []},
				{"heroes": "all", "portal": 3}, {"targets": {}, "amount": "lots"}, {"x_m": "west", "z_m": null}, {"patch": [], "id": "tok_avander"}, {"path": [[1e308, -1e308]], "map": "street", "id": "tok_avander"}]
			var sent := 0
			while _h_i < _h_types.size() and sent < 6:
				var t := _h_types[_h_i]
				_h_send(Envelope.encode(&"command", {"id": Ids.make("cmd_"), "type": String(t), "payload": garbage[_h_i % garbage.size()]}))
				_h_i += 1
				sent += 1
			if _h_i >= _h_types.size():
				_h_res["fuzzed_types"] = _h_types.size()
				_h_stage = "oversized"
				_h_at = now
			else:
				_h_at = now - 750  # 6 every 250 ms: under the host's flood guard (30 a second), so every one is heard
		"flood":
			if now - _h_at < 2500:
				return
			var n := int((cfg.get("hostile", {}) as Dictionary).get("flood", 1500))
			for i in n:
				_h_send(Envelope.encode(&"command", {"id": Ids.make("cmd_"), "type": "chat.message.post", "payload": {"kind": "ooc", "text": "flood %d" % i}}))
			_h_res["flood_sent"] = n
			_h_stage = "after_flood"
			_h_at = now
		"after_flood":
			var gone := _h_peer == null or _h_peer.get_state() != ENetPacketPeer.STATE_CONNECTED
			if gone or now - _h_at > 8000:
				_h_res["flood_disconnected"] = gone
				_h_res["kinds_heard"] = _h_kinds.duplicate()
				# Last: a Lantern from another protocol version must be told why, not dropped.
				_h_drop()
				_h_kinds.clear()
				_h_protocol = Envelope.VERSION + 98
				_h_stage = "wait"


func _h_send(text: String) -> void:
	_h_raw(text.to_utf8_buffer())


func _h_raw(bytes: PackedByteArray) -> void:
	if _h_peer != null and _h_peer.get_state() == ENetPacketPeer.STATE_CONNECTED:
		_h_peer.send(EnetTransport.CHANNEL_MAIN, bytes, ENetPacketPeer.FLAG_RELIABLE)
		_bump("hostile_packets")
		_bump("hostile_bytes", bytes.size())


func _h_service() -> void:
	for i in 256:
		var ev: Array = _h_conn.service(0)
		var kind: int = ev[0]
		if kind == ENetConnection.EVENT_NONE:
			return
		if kind == ENetConnection.EVENT_RECEIVE:
			var p: ENetPacketPeer = ev[1]
			var k := _kind_of(p.get_packet().get_string_from_utf8())
			_h_kinds[k] = int(_h_kinds.get(k, 0)) + 1
		elif kind == ENetConnection.EVENT_DISCONNECT or kind == ENetConnection.EVENT_ERROR:
			_h_peer = null
			return


func _h_drop() -> void:
	if _h_conn != null:
		if _h_peer != null:
			_h_peer.peer_disconnect_now()
		_h_conn.flush()
		_h_conn.destroy()
	_h_conn = null
	_h_peer = null


func _h_done(problem: String) -> void:
	_h_res["problem"] = problem
	met.merge(_h_res, true)
	if _h_conn != null:
		if _h_peer != null:
			_h_peer.peer_disconnect_now()
		_h_conn.flush()
		_h_conn.destroy()
		_h_conn = null
	_write("hostile_done.txt", JSON.stringify(_h_res))
	_check("hostile_ran", problem.is_empty(), problem)
	_finish(problem.is_empty(), "the hostile client is done")


# ================================================================================================ the end

func _finish(passed: bool, what: String) -> void:
	if done:
		return
	done = true
	if role != "hostile":
		met["net_ms_total"] = _net_total_us / 1000.0
		met["net_ms_max"] = _net_max_us / 1000.0
		met["net_ms_p99"] = _p99(_net_samples) / 1000.0
		met["frame_gap_ms_max"] = _gap_max_ms
		met["frames"] = _net_samples.size()
		var ph := {}
		for k: Variant in _net_phase:
			var row: Array = _net_phase[k]
			ph[k] = {"frames": row[0], "net_ms": int(row[1]) / 1000.0, "net_ms_max": int(row[2]) / 1000.0, "gap_ms_max": row[3]}
		met["phases"] = ph
		met["kinds"] = _kinds
		met["refusals"] = _refusals
		met["rtt_ms_p50"] = _pct(_rtts, 0.5)
		met["rtt_ms_p95"] = _pct(_rtts, 0.95)
		met["rtt_ms_max"] = _pct(_rtts, 1.0)
		met["rtt_count"] = _rtts.size()
		met["mem_first"] = _mem_first
		met["mem_last"] = _mem_last
		met["seconds"] = (Time.get_ticks_msec() - started) / 1000.0
		met["replica_seq"] = Net.seat.store.last_seq if Net.seat != null else 0
	met["engine_errors"] = errors.count
	met["engine_error_places"] = errors.where.duplicate()
	var failed := []
	for c: Variant in checks:
		if not bool((checks[c] as Dictionary)["ok"]):
			failed.append(c)
	print("STRESS RESULT %s %s" % [who, JSON.stringify({"who": who, "role": role, "ok": passed and failed.is_empty(), "what": what, "checks": checks, "metrics": met})])
	print("STRESS %s %s %s" % ["OK" if passed and failed.is_empty() else "FAIL", who, what])
	await get_tree().create_timer(0.8).timeout
	get_tree().quit(0 if passed else 1)


static func _p99(samples: PackedInt32Array) -> int:
	return _pct(samples, 0.99)


static func _pct(samples: PackedInt32Array, q: float) -> int:
	if samples.is_empty():
		return 0
	var s := samples.duplicate()
	s.sort()
	return s[mini(s.size() - 1, int(q * (s.size() - 1)))]


## Engine errors in this process (script errors included), counted by place, so a report can say where.
class _Errors:
	extends Logger
	var count := 0
	var where: Dictionary = {}
	var _mutex := Mutex.new()

	func _log_error(_function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		if error_type == Logger.ERROR_TYPE_WARNING:
			return
		_mutex.lock()
		count += 1
		var key := "%s:%d %s" % [file.get_file(), line, (rationale if not rationale.is_empty() else code).left(140)]
		where[key] = int(where.get(key, 0)) + 1
		_mutex.unlock()

	func _log_message(_message: String, _error: bool) -> void:
		pass
