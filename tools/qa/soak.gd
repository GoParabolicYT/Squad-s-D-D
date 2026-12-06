extends Node
## QA: performance and soak test of the table (plan item D2-SYS-65). Run it in a WINDOW (a headless run has no GPU to measure), one
## run at a time on a private copy, with no other Godot windows open: they share the GPU and distort the frame times. tools/qa/soak.ps1
## does the copy, the run and the report; this scene is the measuring part.
##
##   Godot --path <copy> res://tools/qa/soak.tscn -- --profile=test-qa
##   env SOAK_SECONDS   how long to measure, after the scene has settled (default 120 = the quick check; 1800 = the 30-minute soak)
##   env SOAK_TIER      low | medium | high | ultra (default "high")
##   env SOAK_SIZE      window size, e.g. "2560x1440" (default: keep). project.godot starts MAXIMIZED, so --resolution is ignored;
##                      the soak switches to a plain window of this size once the scene has settled
##   env SOAK_GHOULS    extra monster tokens added to the sample map (default 12; with the party and two monsters that is 19 tokens)
##   env SOAK_GHOUL_MODEL  a res:// model for those tokens (default "": the plain monster mini the sample dungeon's skeleton uses)
##   env SOAK_TARGET   "demo" the table demo (game/table/demo, default) | "screen" the real table screen (ui/screens/table) as a practice
##                      table: its HUD, toolbar and SubViewport with the anti-aliasing the game uses, the closest to what a player sees
##                      "net" the DM's PC at a HOSTED table: the real Net host, the real table screen bound to its seat, and SOAK_BOTS bot
##                      players (tools/qa/soak_bot.tscn, started by soak.ps1 -Bots N) as separate headless processes over real UDP. Needs
##                      SOAK_CODE_FILE (where the invite is written for the bots). Each bot moves its own hero, one pulls its cable and must
##                      come back to its seat; at the end the host prints a SOAK_STATE checksum of the party that every bot's SOAKBOT_STATE
##                      must equal (a difference is a desync). SOAK_DRAIN (default 40) is the quiet time after the measuring.
##   env SOAK_VIEW      "map" the whole map from above and the side (worst case for draw calls, default) | "close" the hall
##   env SOAK_OVERLAY   "1": show the game's DiagnosticsOverlay (F3) during the run and print its lines at the end (default "1")
##   env SOAK_MOVE_EVERY   seconds between token moves (default 0.5); a hit point change happens every 4 s, and three hidden
##                      monsters are revealed 40% into the run
##   env SOAK_ACTIONS   "0": the control run: no moves, hit point changes or reveals, only the camera swing (default "1"). Compare the two to see whether
##                      the hitches come from the soak's own work or from the machine
##   env SOAK_SEED      random seed for the moves (default 1234): two runs do the same work
##   env SOAK_P95_MS / SOAK_P99_MS   frame-time budgets (default 16.7 / 33.3 ms = 60 fps at High, from docs/data/art_direction.json;
##                      33.3 / 50.0 at Low = 30 fps on the weakest laptop)
##   env SOAK_OUT       a file path: one CSV row per second is written there
##   env SOAK_SETTLE    frames to let the scene load and settle before measuring (default 240)
##
## Prints one SOAK line (and SOAK_MINUTE lines, SOAK_HITCH lines for frames over 50 ms, SOAK_ERROR lines, SOAK_OVERLAY lines) and exits
## 0 on PASS, 1 on FAIL, 2 when the scene could not be set up. A PASS needs: p95 and p99 inside the budgets, no script or engine
## error, no frame over SOAK_MAX_HANG_MS (500), and, on runs of 10 minutes or more, no growth in objects, nodes, orphan nodes, video
## memory or process memory beyond the thresholds below (a quick run reports those numbers but does not judge them: two minutes is too
## short for a slope).
##
##   env SOAK_SCENE    an absolute path to a saved scene (a "lantern.scene" file, game/table/scene_io.gd). The soak builds it as a map
##                      next to the sample dungeon, moves the five heroes onto it and measures THAT map (default: the sample dungeon).
##                      tools/qa/soak.ps1 -Scene <file> copies the file (and, with it, the monster models the scene uses) into the
##                      private copy, so nothing about a campaign map is written to the project.
##
## The default map is the sample dungeon (game/table/demo); the numbers say which map was measured (SOAK_MAP line).

const DEMO := "res://game/table/demo/table_demo.tscn"
## The cells inside the sample dungeon's hall (rooms are cell-aligned, centres at .5), where the monsters and the random moves go.
const HALL_MIN := Vector2(3.5, 4.5)
const HALL_MAX := Vector2(8.5, 9.5)
const PARTY := ["avander", "itachi", "greythorn", "brisky", "vax"]
## The bots' seats (target net): who sits where, as the host's seat list says (the same names as tools/dev/session_rehearsal.gd).
const SEATS := {"Sam": "avander", "Kim": "brisky", "Lee": "itachi", "Ash": "greythorn", "Ren": "vax", "Mo": "hero6"}
## Leak thresholds for a run of 10 minutes or more, per minute of measuring (after the first fifth of it, which is warm-up).
const LEAK_NODES_PER_MIN := 50.0
const LEAK_OBJECTS_PER_MIN := 200.0
const LEAK_ORPHANS_PER_MIN := 2.0
const LEAK_VRAM_MB_PER_MIN := 10.0
const LEAK_STATIC_MB_PER_MIN := 10.0

var _tier := "high"
var _size := ""
var _seconds := 120
var _ghouls := 12
var _ghoul_model := ""
var _view_mode := "map"
var _overlay_on := true
var _move_every := 0.5
var _p95_budget := 16.7
var _p99_budget := 33.3
var _max_hang := 500.0
var _out := ""
var _scene_path := ""
var _target := "demo"
var _bots := 0
var _actions_on := true
var _code_file := ""
var _net_refused := 0
var _map_id := SampleDungeon.MAP_ID
var _cells_min := HALL_MIN
var _cells_max := HALL_MAX
var _cam_centre := Vector2(12.5, 7.5)
var _cam_dist := 26.0
var _map_info := ""
var _scene_refused := 0
var _rng := RandomNumberGenerator.new()

var _errors: _ErrorCounter
var _demo: Node
var _store: StateStore
var _view: TableView
var _ids: Array[String] = []
var _hidden_ids: Array[String] = []
var _moves_ok := 0
var _moves_refused := 0
var _refused_by: Dictionary = {}
var _hp_changes := 0
var _reveals := 0

var _all := PackedFloat32Array()
var _bucket := PackedFloat32Array()
var _minute := PackedFloat32Array()
var _rows := PackedStringArray()
var _t := PackedFloat64Array()
var _vram := PackedFloat64Array()
var _objects := PackedFloat64Array()
var _events := PackedFloat64Array()   # the host store's event log length (StateStore.history keeps one GameEvent object per event, in memory, with no limit yet)
var _nodes := PackedFloat64Array()
var _orphans := PackedFloat64Array()
var _static := PackedFloat64Array()
var _hitches: PackedStringArray = PackedStringArray()
var _hitch_count_33 := 0
var _slow_at := PackedFloat32Array()   # when (seconds into the run) frames over 25 ms happened, up to 400 of them
var _slow_what := PackedStringArray()   # what the soak had just done for the first of them (a move, a hit point change, a reveal)
var _last_action := ""
var _last_action_us := 0
var _cost: Dictionary = {}   # action kind -> PackedFloat32Array of ms the command call itself took (handler + the table view reacting, on the main thread)
var _hitch_count_50 := 0
# Combat metric (battle P0: every combat turn resyncs the players). SOAK_COMBAT=1 starts a fight a quarter of the way in and sends one
# combat.turn.next every 8 seconds; each turn records the host's time for the call, the events it added and, over the next 1.5 s, the bytes the
# host sent beyond its usual traffic (rough: the bots' moves go on at the same time).
var _combat_on := false
var _combat_started := false
var _turn_ms := PackedFloat32Array()
var _turn_events := PackedFloat32Array()
var _turn_bytes := PackedFloat64Array()
var _bytes_hist := PackedFloat64Array()   # the host's bytes_sent at each one-second flush
var _turn_check_at_us := 0
var _turn_bytes_before := 0.0
var _turn_ev0 := 0
var _worst := 0.0
var _orphans_max := 0.0
var _draw_calls_max := 0.0


## Counts what the engine reports as an error or a warning, from any thread.
class _ErrorCounter:
	extends Logger
	var mutex := Mutex.new()
	var errors := 0
	var warnings := 0
	var handshakes := 0   # the engine's DTLS server logs one "TLS handshake error" per joining client; counted apart, reported in the SOAK_NET line
	var first: PackedStringArray = PackedStringArray()

	func _log_error(function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		mutex.lock()
		if error_type == Logger.ERROR_TYPE_WARNING:
			warnings += 1
		elif rationale.contains("TLS handshake error") or code.contains("TLS handshake error"):
			handshakes += 1
		else:
			errors += 1
			if first.size() < 8:
				first.append("%s (%s:%d in %s)" % [rationale if not rationale.is_empty() else code, file.get_file(), line, function])
		mutex.unlock()

	func snapshot() -> Array:
		mutex.lock()
		var out := [errors, warnings, first.duplicate(), handshakes]
		mutex.unlock()
		return out


func _ready() -> void:
	_errors = _ErrorCounter.new()
	OS.add_logger(_errors)
	_read_config()
	TableQuality.override_tier = _tier
	_rng.seed = int(_env("SOAK_SEED", "1234"))
	print("SOAK_STAGE building the table (target %s)" % _target)
	if _target == "screen":
		# The real table screen (ui/screens/table) as a practice table: the HUD, the SubViewport with its anti-aliasing, the toolbar and the
		# space director, as a player sees them, over the sample dungeon the screen builds for itself.
		var screen := TableScreen.new()
		screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		add_child(screen)
		screen.on_enter()
		_demo = screen
		_store = screen.get("_local_store") as StateStore
		_view = screen.view
		for i in 30:
			await get_tree().process_frame
		if _store == null:
			print("SOAK_SETUP_FAILED the table screen did not build a practice table (is a hosted table open?)")
			_quit(2)
			return
	elif _target == "net":
		# The DM's PC at a hosted table: the real Net host, the bots (tools/qa/soak_bot.tscn, started by soak.ps1 -Bots N) as separate processes
		# over real UDP, and the real table screen bound to the host's seat.
		if not await _host_and_gather():
			_quit(2)
			return
		_store = Net.seat.store
		if not _send_map_for_net():
			_quit(2)
			return
		var heroes: Array[String] = _hero_seats()
		if not await _wait_for_tokens(heroes):
			print("SOAK_SETUP_FAILED the heroes never appeared on the host's copy of the table")
			_quit(2)
			return
		var net_screen := TableScreen.new()
		net_screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		add_child(net_screen)
		net_screen.on_enter()
		_demo = net_screen
		_view = net_screen.view
		for i in 30:
			await get_tree().process_frame
	else:
		_demo = (load(DEMO) as PackedScene).instantiate()
		add_child(_demo)
		var waited := 0
		while _demo.get("view") == null and waited < 3600:
			await get_tree().process_frame
			waited += 1
		if _demo.get("view") == null:
			print("SOAK_SETUP_FAILED the table demo never built its view (waited %d frames; it needs a window, not --headless)" % waited)
			_quit(2)
			return
		_store = _demo.get("store") as StateStore
		_view = _demo.get("view") as TableView
	print("SOAK_STAGE the table is built")
	if _target != "net" and not _scene_path.is_empty() and not _load_scene():
		_quit(2)
		return
	_spawn_monsters()
	if _target == "net":
		var expect: Array[String] = _hero_seats()
		for i in _ghouls:
			expect.append("soak_ghoul_%d" % i)
		if not await _wait_for_tokens(expect):
			print("SOAK_SETUP_FAILED the monsters never appeared on the host's copy of the table")
			_quit(2)
			return
	_ids.clear()
	var tokens := TableData.items(TableData.map_of(_store.state, _map_id), "tokens")
	for id: String in tokens:
		_ids.append(id)
	_map_info = "map=%s tokens=%d%s" % ["scene" if not _scene_path.is_empty() else "sample_dungeon", _ids.size(), "" if _scene_path.is_empty() else " scene_commands_refused=%d" % _scene_refused]
	print("SOAK_MAP ", _map_info)
	var overlay: DiagnosticsOverlay = null
	if _overlay_on:
		var layer := CanvasLayer.new()
		layer.layer = 100
		add_child(layer)
		overlay = DiagnosticsOverlay.new()
		layer.add_child(overlay)
		overlay.set_shown(true)
	_set_camera(0.0)
	var settle := int(_env("SOAK_SETTLE", "240"))
	for i in settle:
		await get_tree().process_frame
	_prepare_window()
	for i in 90:
		await get_tree().process_frame
	_prepare_window()   # a second time: the settings service may have re-applied its own values meanwhile
	for i in 60:
		await get_tree().process_frame
	print("SOAK_STAGE measuring for %d s" % _seconds)
	await _measure(overlay)


# ------------------------------------------------------------------------------------------------ the run

func _measure(overlay: DiagnosticsOverlay) -> void:
	var span_us := int(_seconds) * 1000000
	var move_us := int(_move_every * 1e6)
	var t0 := Time.get_ticks_usec()
	var last := t0
	var sec_start := t0
	var minute_start := t0
	var next_move := t0 + move_us
	var next_hp := t0 + 4000000
	var reveal_at := t0 + int(span_us * 0.4)
	var next_reveal := reveal_at
	var combat_at := t0 + int(span_us * 0.25)
	var next_turn := 0
	var frames := 0
	# Where a long frame went: the script's own time, the renderer's CPU time and the GPU's time (the last two are for the frame
	# drawn just before, so a hitch line shows this frame and the one before it). What is left over of a long frame is the
	# operating system, the driver or another program using the GPU.
	var vp_rid := get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp_rid, true)
	var prev_cpu := 0.0
	var prev_gpu := 0.0
	var prev_proc := 0.0
	while true:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		var ft := float(now - last) / 1000.0
		last = now
		frames += 1
		var cur_cpu := RenderingServer.viewport_get_measured_render_time_cpu(vp_rid)
		var cur_gpu := RenderingServer.viewport_get_measured_render_time_gpu(vp_rid)
		var cur_proc := Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
		_all.append(ft)
		_bucket.append(ft)
		_minute.append(ft)
		_worst = maxf(_worst, ft)
		if ft > 25.0 and _slow_at.size() < 400:
			_slow_at.append(float(now - t0) / 1e6)
			# blamed on the soak's own work only when the frame came within 100 ms of a move, a hit point change or a reveal
			_slow_what.append("%.0f ms after %s" % [ft, _last_action if now - _last_action_us < 100000 else "nothing of ours"])
		if ft > 33.4:
			_hitch_count_33 += 1
		if ft > 50.0:
			_hitch_count_50 += 1
			if _hitches.size() < 24 or (ft > 200.0 and _hitches.size() < 64):   # the first 24, and every hitch over 200 ms after them (06:42 run: the worst frame, 2101 ms, was never listed)
				_hitches.append("SOAK_HITCH t=%.1fs frame_ms=%.1f script_ms=%.1f (before: %.1f) render_cpu_ms=%.1f (before: %.1f) gpu_ms=%.1f (before: %.1f) after=%s" % [
					float(now - t0) / 1e6, ft, cur_proc, prev_proc, cur_cpu, prev_cpu, cur_gpu, prev_gpu,
					_last_action if now - _last_action_us < 100000 else "nothing of ours"])
		prev_cpu = cur_cpu
		prev_gpu = cur_gpu
		prev_proc = cur_proc
		var elapsed := float(now - t0) / 1e6
		if not _actions_on:
			pass   # the control run: the scene just sits there, to tell the soak's own work from the machine's noise
		elif now >= next_move:
			next_move += move_us
			_random_move()
			_last_action = "move"
			_last_action_us = now
		if _actions_on and now >= next_hp:
			next_hp += 4000000
			_random_hp()
			_last_action = "hit point change"
			_last_action_us = now
		if _actions_on and now >= next_reveal and _reveals < _hidden_ids.size():
			next_reveal += 1000000
			_reveal_one()
			_last_action = "reveal"
			_last_action_us = now
		if _actions_on and _combat_on:
			if not _combat_started and now >= combat_at:
				_combat_start()
				next_turn = now + 8000000
				_last_action = "combat start"
				_last_action_us = now
			elif _combat_started and now >= next_turn:
				next_turn += 8000000
				_combat_turn(now)
				_last_action = "combat turn"
				_last_action_us = now
		if _turn_check_at_us > 0 and now >= _turn_check_at_us:
			_combat_turn_bytes()
		_set_camera(elapsed)
		if now - sec_start >= 1000000:
			_flush_second(elapsed)
			sec_start = now
			if int(elapsed) % 10 == 0:
				print("SOAK_PROGRESS t=%.0fs fps=%d" % [elapsed, Engine.get_frames_per_second()])
		if now - minute_start >= 60000000:
			_print_minute(elapsed)
			minute_start = now
		if now - t0 >= span_us:
			break
	var measured_s := float(Time.get_ticks_usec() - t0) / 1e6
	if _target == "net":
		await _drain()
	_finish(frames, measured_s, overlay)


func _flush_second(elapsed: float) -> void:
	var sorted := _bucket.duplicate()
	sorted.sort()
	var total := 0.0
	for s in sorted:
		total += s
	var vram := Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0
	var tex := Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0
	var objs := Performance.get_monitor(Performance.OBJECT_COUNT)
	var nodes := Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	var orph := Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	var stat := Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0
	var calls := Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
	_orphans_max = maxf(_orphans_max, orph)
	_draw_calls_max = maxf(_draw_calls_max, calls)
	var snap := _errors.snapshot()
	_t.append(elapsed)
	_vram.append(vram)
	_objects.append(objs)
	var evs := float(_store.history.size()) if _store != null else 0.0
	_events.append(evs)
	if _combat_on and _target == "net":
		_bytes_hist.append(float(Net.stats().get("bytes_sent", 0)))
	_nodes.append(nodes)
	_orphans.append(orph)
	_static.append(stat)
	_rows.append("%.0f,%d,%.2f,%.2f,%.2f,%.0f,%.0f,%d,%d,%d,%.0f,%d,%d,%d" % [elapsed, sorted.size(), total / maxf(sorted.size(), 1), _pct(sorted, 0.95),
		sorted[sorted.size() - 1] if not sorted.is_empty() else 0.0, vram, tex, int(objs), int(nodes), int(orph), stat, int(calls), int(snap[0]), int(evs)])
	_bucket.clear()


func _print_minute(elapsed: float) -> void:
	var sorted := _minute.duplicate()
	sorted.sort()
	print("SOAK_MINUTE t=%.0fs frames=%d p95=%.2f p99=%.2f max=%.2f vram_mb=%.0f nodes=%d objects=%d" % [elapsed, sorted.size(), _pct(sorted, 0.95), _pct(sorted, 0.99),
		sorted[sorted.size() - 1] if not sorted.is_empty() else 0.0, _vram[_vram.size() - 1] if not _vram.is_empty() else 0.0,
		int(_nodes[_nodes.size() - 1]) if not _nodes.is_empty() else 0, int(_objects[_objects.size() - 1]) if not _objects.is_empty() else 0])
	_minute.clear()


## If anything in _finish fails with a script error the function stops early and the run would never end (a cost-run bug did exactly
## that once); this timer makes sure it still ends, with exit code 2, instead of hanging.
func _watchdog() -> void:
	print("SOAK_WATCHDOG the summary did not finish; quitting")
	get_tree().quit(2)


func _finish(frames: int, measured_s: float, overlay: DiagnosticsOverlay) -> void:
	get_tree().create_timer(30.0).timeout.connect(_watchdog)
	var sorted := _all.duplicate()
	sorted.sort()
	var total := 0.0
	for s in sorted:
		total += s
	var avg := total / maxf(sorted.size(), 1)
	var p95 := _pct(sorted, 0.95)
	var p99 := _pct(sorted, 0.99)
	var snap := _errors.snapshot()
	var errors := int(snap[0])
	var warnings := int(snap[1])
	# Slopes per minute, after the first fifth of the run (the scene is still loading and caching then).
	var skip := int(_t.size() * 0.2)
	var ts := _t.slice(skip)
	var d_nodes := _slope_per_min(ts, _nodes.slice(skip))
	var d_objects := _slope_per_min(ts, _objects.slice(skip))
	# The store keeps every event as a GameEvent object in memory (StateStore.history, no limit until the Phase 2 journal), so the object count
	# rises with the command rate by design. The leak verdict judges what is left after taking one object per logged event away: a real leak
	# shows up there. Both numbers are printed so the log itself stays visible.
	var d_events := _slope_per_min(ts, _events.slice(skip))
	var d_objects_left := d_objects - d_events
	var d_orphans := _slope_per_min(ts, _orphans.slice(skip))
	var d_vram := _slope_per_min(ts, _vram.slice(skip))
	var d_static := _slope_per_min(ts, _static.slice(skip))
	var reasons: PackedStringArray = PackedStringArray()
	if p95 > _p95_budget:
		reasons.append("p95 %.1f ms over the %.1f ms budget" % [p95, _p95_budget])
	if p99 > _p99_budget:
		reasons.append("p99 %.1f ms over the %.1f ms budget" % [p99, _p99_budget])
	if errors > 0:
		reasons.append("%d script or engine error(s)" % errors)
	if _worst > _max_hang:
		reasons.append("a %.0f ms hang (limit %.0f ms)" % [_worst, _max_hang])
	var judged_leaks := measured_s >= 600.0
	if judged_leaks:
		if d_nodes > LEAK_NODES_PER_MIN:
			reasons.append("nodes grow %.0f per minute" % d_nodes)
		if d_objects_left > LEAK_OBJECTS_PER_MIN:
			reasons.append("objects grow %.0f per minute beyond the %.0f per minute of the event log" % [d_objects_left, d_events])
		if d_orphans > LEAK_ORPHANS_PER_MIN:
			reasons.append("orphan nodes grow %.1f per minute" % d_orphans)
		if d_vram > LEAK_VRAM_MB_PER_MIN:
			reasons.append("video memory grows %.1f MB per minute" % d_vram)
		if d_static > LEAK_STATIC_MB_PER_MIN:
			reasons.append("process memory grows %.1f MB per minute" % d_static)
	var win := get_window().size
	var verdict := "PASS" if reasons.is_empty() else "FAIL"
	var refused := ""
	for code: String in _refused_by:
		refused += "%s:%d " % [code, int(_refused_by[code])]
	print("SOAK target=%s tier=%s window=%dx%d vsync=%d view=%s tokens=%d seconds=%.0f frames=%d fps=%.1f frame_ms_avg=%.2f p50=%.2f p95=%.2f p99=%.2f max=%.2f over33ms=%d over50ms=%d" % [
		_target, _tier, win.x, win.y, DisplayServer.window_get_vsync_mode(), _view_mode, _ids.size(), measured_s, frames, 1000.0 / maxf(avg, 0.001), avg,
		_pct(sorted, 0.5), p95, p99, _worst, _hitch_count_33, _hitch_count_50])
	print("SOAK_MEMORY vram_mb=%.0f vram_start_mb=%.0f nodes=%d objects=%d orphans_max=%d draw_calls_max=%d static_mb=%.0f d_nodes=%.1f d_objects=%.1f d_events=%.1f d_objects_beyond_log=%.1f d_orphans=%.2f d_vram_mb=%.2f d_static_mb=%.2f (growth per minute) judged=%s" % [
		_vram[_vram.size() - 1] if not _vram.is_empty() else 0.0, _vram[0] if not _vram.is_empty() else 0.0, int(_nodes[_nodes.size() - 1]) if not _nodes.is_empty() else 0,
		int(_objects[_objects.size() - 1]) if not _objects.is_empty() else 0, int(_orphans_max), int(_draw_calls_max),
		_static[_static.size() - 1] if not _static.is_empty() else 0.0, d_nodes, d_objects, d_events, d_objects_left, d_orphans, d_vram, d_static, "yes" if judged_leaks else "no (run under 10 minutes)"])
	print("SOAK_WORK moves_ok=%d moves_refused=%d (%s) hp_changes=%d reveals=%d errors=%d warnings=%d" % [_moves_ok, _moves_refused, refused.strip_edges(), _hp_changes, _reveals, errors, warnings])
	print("SOAK_GPU adapter=\"%s\" godot=%s budget_p95=%.1f budget_p99=%.1f" % [RenderingServer.get_video_adapter_name(), Engine.get_version_info().get("string", "?"), _p95_budget, _p99_budget])
	for kind: String in _cost:
		var costs: PackedFloat32Array = _cost[kind]
		if costs.is_empty():
			continue
		costs.sort()
		var sum := 0.0
		for c in costs:
			sum += c
		print("SOAK_COST %s n=%d avg_ms=%.2f p95_ms=%.2f max_ms=%.2f (the command call alone: handler plus the table view reacting)" % [kind, costs.size(), sum / maxf(costs.size(), 1), _pct(costs, 0.95), costs[costs.size() - 1]])
	if _combat_on:
		var t_sum := 0.0
		var t_max := 0.0
		for v in _turn_ms:
			t_sum += v
			t_max = maxf(t_max, v)
		var e_sum := 0.0
		for v in _turn_events:
			e_sum += v
		var b_sum := 0.0
		var b_max := 0.0
		for v in _turn_bytes:
			b_sum += v
			b_max = maxf(b_max, v)
		print("SOAK_COMBAT started=%d turns=%d host_ms_avg=%.1f host_ms_max=%.1f events_per_turn_avg=%.1f bytes_per_turn_avg=%.0f bytes_per_turn_max=%.0f (bytes: what the host sent in the 1.5 s after a turn beyond its usual traffic; rough)" % [
			1 if _combat_started else 0, _turn_ms.size(), t_sum / maxf(_turn_ms.size(), 1), t_max, e_sum / maxf(_turn_events.size(), 1), b_sum / maxf(_turn_bytes.size(), 1), b_max])
	if _target == "net":
		var ph := _party_hash()
		print("SOAK_STATE hash=%s party=%d maps=%d" % [ph[0], int(ph[1]), int(ph[2])])
		print("SOAK_NET bots=%d events_per_second=%d refused_by_host=%d dtls_handshake_errors=%d (engine log, one per join; not counted as errors) stats=%s" % [_bots, Net.events_per_second(), _net_refused, int(snap[3]), JSON.stringify(Net.stats())])
	for line in _hitches:
		print(line)
	if not _slow_at.is_empty():
		var stamps: PackedStringArray = PackedStringArray()
		for i in mini(_slow_at.size(), 60):
			stamps.append("%.1f" % _slow_at[i])
		print("SOAK_SLOW frames_over_25ms=%d (first %d at seconds): %s" % [_slow_at.size(), stamps.size(), " ".join(stamps)])
		var by_action: Dictionary = {}
		for w in _slow_what:
			var key := String(w).get_slice(" after ", 1)
			by_action[key] = int(by_action.get(key, 0)) + 1
		print("SOAK_SLOW_AFTER %s" % JSON.stringify(by_action))
	for msg in (snap[2] as PackedStringArray):
		print("SOAK_ERROR ", msg)
	if overlay != null:
		for line in overlay.lines():
			print("SOAK_OVERLAY ", line)
	print("SOAK_VERDICT %s%s" % [verdict, "" if reasons.is_empty() else ": " + "; ".join(reasons)])
	_write_csv()
	_quit(0 if verdict == "PASS" else 1)


func _write_csv() -> void:
	if _out.is_empty():
		return
	var f := FileAccess.open(_out, FileAccess.WRITE)
	if f == null:
		print("SOAK_CSV_FAILED could not write ", _out)
		return
	f.store_line("t_s,frames,avg_ms,p95_ms,max_ms,vram_mb,texture_mb,objects,nodes,orphans,static_mb,draw_calls,errors,events")
	for r in _rows:
		f.store_line(r)
	f.close()


func _quit(code: int) -> void:
	if _target == "net" and Net.is_hosting():
		Net.stop()   # the bots hear that the table closed and finish
	OS.remove_logger(_errors)
	get_tree().quit(code)


# ------------------------------------------------------------------------------------------------ the work the table does

## Builds the saved scene as a map, makes it the active one and moves the five heroes onto it (the demo put them on the sample map).
func _load_scene() -> bool:
	var r := TableSceneIO.load_file(_scene_path)
	if not r.ok:
		print("SOAK_SETUP_FAILED could not load the scene file: ", r.message)
		return false
	var info: Dictionary = r.value
	_map_id = String(info["map_id"])
	for c: Dictionary in info["commands"]:
		var cr := _dispatch(StringName(c["type"]), c["payload"] as Dictionary)
		if not cr.ok:
			_scene_refused += 1
			if _scene_refused <= 5:
				print("SOAK_SCENE_REFUSED %s: %s" % [c["type"], cr.message])
	_note_scene(info["scene"] as Dictionary)
	var offsets := [Vector2(-1, 0), Vector2(1, 0), Vector2(0, -1), Vector2(0, 1), Vector2(0, 0)]
	for i in PARTY.size():
		var at: Vector2 = _cam_centre + (offsets[i] as Vector2)
		var tr := _dispatch(TokenModule.TRANSFER, {"map": SampleDungeon.MAP_ID, "id": PARTY[i], "to_map": _map_id, "at": [at.x, at.y]})
		if not tr.ok:
			print("SOAK_SCENE_REFUSED transfer of %s: %s" % [PARTY[i], tr.message])
			_scene_refused += 1
	return true


## Where the random moves go and where the camera looks, from the size of the loaded scene's map; prints the scene's size in numbers.
func _note_scene(scene: Dictionary) -> void:
	var m: Dictionary = scene.get("map", {})
	var cols := int(m.get("cols", 20))
	var rows := int(m.get("rows", 20))
	_cells_min = Vector2(1.5, 1.5)
	_cells_max = Vector2(maxf(cols - 1.5, 2.5), maxf(rows - 1.5, 2.5))
	_cam_centre = Vector2(cols * 0.5, rows * 0.5)
	_cam_dist = maxf(cols, rows) * 1.1
	print("SOAK_SCENE props=%d terrain=%d lights=%d walls=%d tokens=%d cols=%d rows=%d" % [(scene.get("props", []) as Array).size(), (scene.get("terrain", []) as Array).size(),
		(scene.get("lights", []) as Array).size(), (scene.get("walls", []) as Array).size(), (scene.get("tokens", []) as Array).size(), cols, rows])


func _spawn_monsters() -> void:
	for i in _ghouls:
		var at := _random_cell()
		var hidden := i < 3
		var tok := {"id": "soak_ghoul_%d" % i, "name": "Ghoul %d" % (i + 1), "at": [at.x, at.y], "size": "medium", "facing": float(_rng.randi_range(0, 7) * 45),
			"color": "c94f3c", "hp": {"cur": 22, "max": 22}, "hp_visible": "dm", "vision": {"darkvision": 60}, "hidden": hidden}
		if not _ghoul_model.is_empty():
			tok["model"] = _ghoul_model
		var r := _dispatch(TokenModule.CREATE, {"map": _map_id, "token": tok})
		if not r.ok:
			push_error("soak: could not add %s: %s" % [tok["id"], r.message])
		elif hidden:
			_hidden_ids.append(String(tok["id"]))


func _random_move() -> void:
	var id := _ids[_rng.randi_range(0, _ids.size() - 1)]
	var to := _random_cell()
	var t0 := Time.get_ticks_usec()
	var r := _dispatch(TokenModule.MOVE, {"map": _map_id, "id": id, "path": [[to.x, to.y]]})
	_note_cost("move" if r.ok else "move_refused", t0)
	if r.ok:
		_moves_ok += 1
	else:
		_moves_refused += 1
		var code := String(r.code)
		_refused_by[code] = int(_refused_by.get(code, 0)) + 1


func _random_hp() -> void:
	var id := _ids[_rng.randi_range(0, _ids.size() - 1)]
	var t0 := Time.get_ticks_usec()
	var r := _dispatch(TokenModule.UPDATE, {"map": _map_id, "id": id, "patch": {"hp": {"cur": _rng.randi_range(1, 22), "max": 30, "temp": 0}}})
	_note_cost("hit_points", t0)
	if r.ok:
		_hp_changes += 1


func _reveal_one() -> void:
	var id := _hidden_ids[_reveals]
	_reveals += 1
	var t0 := Time.get_ticks_usec()
	_dispatch(TokenModule.UPDATE, {"map": _map_id, "id": id, "patch": {"hidden": false}})
	_note_cost("reveal", t0)


## Starts a fight with the first 14 tokens (heroes and monsters) so the turn metric has something to resync.
func _combat_start() -> void:
	var specs: Array = []
	for i in mini(_ids.size(), 14):
		specs.append({"token": {"map": _map_id, "id": _ids[i]}, "init": 30 - i})
	var t0 := Time.get_ticks_usec()
	var r := _dispatch(CombatModule.START, {"combatants": specs, "name": "soak"})
	_note_cost("combat_start" if r.ok else "combat_start_refused", t0)
	_combat_started = r.ok
	if not r.ok:
		print("SOAK_COMBAT_NOTE the fight did not start: %s (%s)" % [String(r.code), r.message])


func _combat_turn(now_us: int) -> void:
	_turn_bytes_before = float(Net.stats().get("bytes_sent", 0)) if _target == "net" else 0.0
	_turn_ev0 = _store.history.size()
	var t0 := Time.get_ticks_usec()
	var r := _dispatch(CombatModule.NEXT, {})
	_turn_ms.append(float(Time.get_ticks_usec() - t0) / 1000.0)
	_turn_events.append(0.0)
	_note_cost("combat_turn" if r.ok else "combat_turn_refused", t0)
	_turn_check_at_us = now_us + 1500000


## 1.5 s after a turn: the events it added and the bytes the host sent since, minus the usual traffic of that long (taken from the five
## seconds before the turn).
func _combat_turn_bytes() -> void:
	_turn_check_at_us = 0
	if not _turn_events.is_empty():
		_turn_events[_turn_events.size() - 1] = float(_store.history.size() - _turn_ev0)
	if _target != "net":
		return
	var after := float(Net.stats().get("bytes_sent", 0))
	var n := _bytes_hist.size()
	var usual := 0.0
	if n >= 6:
		usual = (_bytes_hist[n - 1] - _bytes_hist[n - 6]) / 5.0 * 1.5
	_turn_bytes.append(maxf(after - _turn_bytes_before - usual, 0.0))


func _note_cost(kind: String, started_us: int) -> void:
	# A packed array is copied when it is read out of a Dictionary, so append to the copy and put it back.
	var list: PackedFloat32Array = _cost.get(kind, PackedFloat32Array())
	list.append(float(Time.get_ticks_usec() - started_us) / 1000.0)
	_cost[kind] = list


func _dispatch(type: StringName, payload: Dictionary) -> Result:
	if _target == "net":
		return Store.request(type, payload)   # sent to the host, which checks it and answers with events; a refusal arrives by signal
	return _store.dispatch(Command.create(type, payload, "dm"), CommandContext.new("dm", CommandContext.DM, Time.get_ticks_msec()))


func _random_cell() -> Vector2:
	return Vector2(floorf(_rng.randf_range(_cells_min.x, _cells_max.x)) + 0.5, floorf(_rng.randf_range(_cells_min.y, _cells_max.y)) + 0.5)


## The view the soak watches: the whole map from above (default) or the hall close up, with a slow swing so the shadows and the culling
## have work to do. The swing is a function of time, so two runs see the same pictures.
func _set_camera(elapsed: float) -> void:
	var cam := _view.camera
	cam.set_tactical(false)
	cam.set_photo(false)
	var swing := sin(elapsed / 20.0) * 18.0
	if _view_mode == "close":
		cam.target = _view.world_of(Vector2(6.0, 7.0) if _scene_path.is_empty() else _cam_centre)
		cam.yaw = 30.0 + swing
		cam.pitch = -38.0
		cam.distance = 13.0 if _scene_path.is_empty() else 14.0
	else:
		cam.target = _view.world_of(_cam_centre)
		cam.yaw = 18.0 + swing
		cam.pitch = -44.0
		cam.distance = _cam_dist


# ------------------------------------------------------------------------------------------------ the network target

## The seats the bots sit in, in order (the host's seat list names who sits where; see soak_bot.gd). Seat id = hero id = roster id.
func _hero_seats() -> Array[String]:
	var out: Array[String] = []
	for who: String in SEATS:
		if out.size() >= _bots:
			break
		out.append(String(SEATS[who]))
	return out


## Hosts a table on this PC (the OS picks a free port), writes the invite for the bots and waits until every bot is seated and ready, then
## starts the session: lobby "start" -> "set_scene" -> "reveal_scene", the way the rehearsal does it (tools/dev/session_rehearsal.gd).
func _host_and_gather() -> bool:
	if _bots < 1 or _code_file.is_empty():
		print("SOAK_SETUP_FAILED target net needs SOAK_BOTS (1 to 6) and SOAK_CODE_FILE")
		return false
	var setup := TableSetup.preset(TableSetup.PRESET_OUR_CAMPAIGN)
	setup["connection/address"] = "this_pc"
	setup["connection/open_router"] = false
	setup["seats/absent"] = "dm_pilots"
	var seats: Array = []
	var n := 0
	for who: String in SEATS:
		if n >= _bots:
			break
		seats.append({"id": SEATS[who], "character": String(SEATS[who]).capitalize(), "player": who})
		n += 1
	setup["seats"] = seats
	var r := Net.host_online(setup, "", true)
	if not r.ok:
		print("SOAK_SETUP_FAILED could not host: ", r.message)
		return false
	var f := FileAccess.open(_code_file, FileAccess.WRITE)
	if f == null:
		print("SOAK_SETUP_FAILED could not write the invite file ", _code_file)
		return false
	f.store_string(Net.invite.invite_message())
	f.close()
	Store.refused.connect(_on_net_refused)
	print("SOAK_STAGE hosting on a free port; waiting for %d bot(s) to be seated and ready" % _bots)
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 240000:
		await get_tree().process_frame
		if _ready_players() >= _bots:
			break
	if _ready_players() < _bots:
		print("SOAK_SETUP_FAILED only %d of %d bot(s) were ready after 4 minutes" % [_ready_players(), _bots])
		return false
	Net.seat.lobby_request("start")
	Net.seat.lobby_request("set_scene", {"note": "soak"})
	await get_tree().create_timer(1.0).timeout
	Net.seat.lobby_request("lower_hands")
	Net.seat.lobby_request("reveal_scene")
	t0 = Time.get_ticks_msec()
	while String(Net.seat.lobby.get("phase", "")) != "playing" and Time.get_ticks_msec() - t0 < 30000:
		await get_tree().process_frame
	if String(Net.seat.lobby.get("phase", "")) != "playing":
		print("SOAK_SETUP_FAILED the table never reached the playing phase (phase %s)" % Net.seat.lobby.get("phase", ""))
		return false
	print("SOAK_STAGE the table is playing with %d bot(s)" % _bots)
	return true


func _ready_players() -> int:
	var n := 0
	if Net.seat == null:
		return 0
	for p: Variant in Net.seat.lobby.get("people", []):
		var d := p as Dictionary
		if String(d.get("role", "")) == "player" and bool(d.get("ready", false)) and not String(d.get("seat", "")).is_empty():
			n += 1
	return n


## Sends the map (the saved scene, or the sample dungeon without its ready-made party) and one hero token per seat. A hero token carries
## its seat id in "hero", so whoever sits there may move it (TablePermissions).
func _send_map_for_net() -> bool:
	var commands: Array = []
	var origin := Vector2(5.5, 6.5)
	if not _scene_path.is_empty():
		var r := TableSceneIO.load_file(_scene_path)
		if not r.ok:
			print("SOAK_SETUP_FAILED could not load the scene file: ", r.message)
			return false
		var info: Dictionary = r.value
		_map_id = String(info["map_id"])
		commands = info["commands"]
		_note_scene(info["scene"] as Dictionary)
		origin = _cam_centre
	else:
		for c: Dictionary in SampleDungeon.commands():
			var payload: Dictionary = c["payload"]
			if StringName(c["type"]) == TokenModule.CREATE and String((payload.get("token", {}) as Dictionary).get("id", "")) in PARTY:
				continue   # the sample's own party tokens have no seat: the heroes below do
			commands.append(c)
	for c: Dictionary in commands:
		_dispatch(StringName(c["type"]), c["payload"] as Dictionary)
	var offsets := [Vector2(-1, 0), Vector2(1, 0), Vector2(0, -1), Vector2(0, 1), Vector2(0, 0), Vector2(1, 1)]
	var seats := _hero_seats()
	for i in seats.size():
		var def := _party_def(seats[i])
		var at: Vector2 = origin + (offsets[i % offsets.size()] as Vector2)
		_dispatch(TokenModule.CREATE, {"map": _map_id, "token": {"id": seats[i], "name": def["name"], "hero": seats[i], "model": seats[i], "color": def["color"],
			"at": [at.x, at.y], "size": def["size"], "anim_set": def["anim_set"], "hp_visible": "party", "hp": {"cur": 24, "max": 30, "temp": 0}}})
	return true


func _party_def(seat: String) -> Dictionary:
	for p: Dictionary in SampleDungeon.PARTY:
		if String(p["id"]) == seat:
			return p
	return {"name": seat.capitalize(), "color": "ffffff", "size": "medium", "anim_set": "adventure"}


func _wait_for_tokens(ids: Array[String]) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 60000:
		await get_tree().process_frame
		var toks := TableData.items(TableData.map_of(_store.state, _map_id), "tokens")
		var all := true
		for id in ids:
			if not toks.has(id):
				all = false
				break
		if all:
			return true
	return false


func _on_net_refused(message: String) -> void:
	_net_refused += 1
	var key := message.substr(0, 48)
	_refused_by["net: " + key] = int(_refused_by.get("net: " + key, 0)) + 1


## A checksum of the table as the host sees it: every token that stands for a hero with its place, facing, height and hit points, and every
## other token that is not hidden with its place, facing and height. soak_bot.gd prints the same sum of what each player sees; a difference
## after everyone stopped moving is a desync (position, facing or hit points).
func _party_hash() -> Array:
	var maps := TableData.maps(_store.state)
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
	return ["\n".join(lines).md5_text(), lines.size(), maps.size()]


## Net target: after the measuring, nobody is told to stop: the bots stop by themselves a little later (their own clock). The host keeps
## running without moving anything and then reports what it holds.
func _drain() -> void:
	var secs := float(_env("SOAK_DRAIN", "40"))
	print("SOAK_STAGE draining for %.0f s (no more moves from the DM; the bots stop by themselves)" % secs)
	var t0 := Time.get_ticks_msec()
	while float(Time.get_ticks_msec() - t0) < secs * 1000.0:
		await get_tree().process_frame


# ------------------------------------------------------------------------------------------------ helpers

func _read_config() -> void:
	_tier = _env("SOAK_TIER", "high")
	_size = _env("SOAK_SIZE", "")
	_seconds = maxi(int(_env("SOAK_SECONDS", "120")), 5)
	_ghouls = clampi(int(_env("SOAK_GHOULS", "12")), 0, 200)
	_ghoul_model = _env("SOAK_GHOUL_MODEL", "")
	_view_mode = _env("SOAK_VIEW", "map")
	_overlay_on = _env("SOAK_OVERLAY", "1") == "1"
	_move_every = maxf(float(_env("SOAK_MOVE_EVERY", "0.5")), 0.05)
	_max_hang = float(_env("SOAK_MAX_HANG_MS", "500"))
	_out = _env("SOAK_OUT", "")
	_scene_path = _env("SOAK_SCENE", "")
	_target = _env("SOAK_TARGET", "demo")
	_actions_on = _env("SOAK_ACTIONS", "1") == "1"
	_combat_on = _env("SOAK_COMBAT", "0") == "1"
	_bots = clampi(int(_env("SOAK_BOTS", "0")), 0, SEATS.size())
	_code_file = _env("SOAK_CODE_FILE", "")
	var low := _tier == "low"
	_p95_budget = float(_env("SOAK_P95_MS", "33.3" if low else "16.7"))
	_p99_budget = float(_env("SOAK_P99_MS", "50.0" if low else "33.3"))


func _prepare_window() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	if _size.contains("x"):
		var wh := _size.split("x")
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		DisplayServer.window_set_size(Vector2i(int(wh[0]), int(wh[1])))
		DisplayServer.window_set_position(Vector2i(0, 0))


## The least-squares slope of `values` against `seconds`, in units per MINUTE.
static func _slope_per_min(seconds: PackedFloat64Array, values: PackedFloat64Array) -> float:
	var n := mini(seconds.size(), values.size())
	if n < 10:
		return 0.0
	var mt := 0.0
	var mv := 0.0
	for i in n:
		mt += seconds[i]
		mv += values[i]
	mt /= n
	mv /= n
	var num := 0.0
	var den := 0.0
	for i in n:
		num += (seconds[i] - mt) * (values[i] - mv)
		den += (seconds[i] - mt) * (seconds[i] - mt)
	return num / den * 60.0 if den > 0.0 else 0.0


static func _pct(sorted: PackedFloat32Array, p: float) -> float:
	if sorted.is_empty():
		return 0.0
	return sorted[clampi(int(ceil(p * sorted.size())) - 1, 0, sorted.size() - 1)]


static func _env(key: String, fallback: String) -> String:
	var v := OS.get_environment(key)
	return v if v != "" else fallback
