extends Node
## Are the "TLS handshake error: -30464" lines (packet_peer_mbed_dtls.cpp:100) noise or real retries? Opens a
## host (EnetTransport + the profile's host key, as NetService does) and joins it N times in a row from this
## PC, one fresh client socket per join, as a player's Lantern does. For each join it notes how long the link
## took and which engine errors came with it, and when in the join they came.
## -30464 = -0x7700 = MBEDTLS_ERR_SSL_UNEXPECTED_MESSAGE: a DTLS record the handshake didn't expect.
##
## User args: --joins=N (default 10), --wait-ms=M between joins (default 300), --work=<dir> --lane=<name>: join
## through the stress campaign's bad line for that friend (run tools/dev/stress/udp_proxy.tscn --dir=<dir>
## alongside; this writes <dir>/dm_port.txt and reads <dir>/proxy_ports.json, and <dir>/stop.txt at the end).
## Prints "DTLS JOIN <n> <ms> ms, <errors> errors [...]" and "DTLS SUMMARY {json}".

var _errors: Array[Dictionary] = []   # {"at_us", "what"}


func _ready() -> void:
	var joins := 10
	var wait_ms := 300
	var work := ""
	var lane := ""
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		if kv.size() == 2 and kv[0] == "joins":
			joins = maxi(1, kv[1].to_int())
		elif kv.size() == 2 and kv[0] == "wait-ms":
			wait_ms = maxi(0, kv[1].to_int())
		elif kv.size() == 2 and kv[0] == "work":
			work = kv[1]
		elif kv.size() == 2 and kv[0] == "lane":
			lane = kv[1]
	var catcher := _Catch.new()
	catcher.sink = _errors
	OS.add_logger(catcher)
	var host := EnetTransport.new()
	var opened := host.listen(0, HostKey.server_options(), 16)
	if not opened.ok:
		print("DTLS SUMMARY %s" % JSON.stringify({"problem": opened.message}))
		get_tree().quit(2)
		return
	var port := host.local_port()
	if not work.is_empty():
		FileAccess.open(work.path_join("dm_port.txt"), FileAccess.WRITE).store_string(str(port))
		var waited := Time.get_ticks_msec()
		while not FileAccess.file_exists(work.path_join("proxy_ports.json")) and Time.get_ticks_msec() - waited < 30000:
			await get_tree().process_frame
		var ports: Variant = JSON.parse_string(FileAccess.get_file_as_string(work.path_join("proxy_ports.json")))
		port = int((ports as Dictionary).get(lane, port)) if ports is Dictionary else port
		print("DTLS through %s's line on port %d" % [lane, port])
	var times: Array[int] = []
	var with_errors := 0
	var total_errors := 0
	for n in joins:
		var client := EnetTransport.new()
		var linked := {"at": 0}
		client.peer_connected.connect(func(_p: int) -> void: linked["at"] = Time.get_ticks_usec())
		var before := _errors.size()
		var t0 := Time.get_ticks_usec()
		client.connect_to("127.0.0.1", port)
		while int(linked["at"]) == 0 and Time.get_ticks_usec() - t0 < 20_000_000:
			host.poll()
			client.poll()
			await get_tree().process_frame
		var ms := (int(linked["at"]) - t0) / 1000 if int(linked["at"]) > 0 else -1
		var mine := _errors.slice(before)
		var when := PackedStringArray()
		for e: Dictionary in mine:
			when.append("%s at %.0f ms" % [e["what"], (int(e["at_us"]) - t0) / 1000.0])
		times.append(ms)
		total_errors += mine.size()
		with_errors += 1 if not mine.is_empty() else 0
		print("DTLS JOIN %d %d ms, %d errors %s" % [n + 1, ms, mine.size(), ", ".join(when)])
		# Leave as a player's Lantern does (a goodbye, then the socket closes), and see what the host says.
		var before_close := _errors.size()
		var t1 := Time.get_ticks_usec()
		client.close()
		var until := Time.get_ticks_msec() + wait_ms
		while Time.get_ticks_msec() < until:
			host.poll()
			await get_tree().process_frame
		for e: Dictionary in _errors.slice(before_close):
			print("DTLS LEAVE %d %s at %.0f ms after closing" % [n + 1, e["what"], (int(e["at_us"]) - t1) / 1000.0])
	OS.remove_logger(catcher)
	host.close()
	if not work.is_empty():
		FileAccess.open(work.path_join("stop.txt"), FileAccess.WRITE).store_string("done")
	var sorted := times.duplicate()
	sorted.sort()
	print("DTLS SUMMARY %s" % JSON.stringify({"joins": joins, "joins_with_errors": with_errors, "errors": total_errors,
		"join_ms_median": sorted[sorted.size() / 2], "join_ms_max": sorted[sorted.size() - 1], "failed": times.count(-1), "errors_in_all": _errors.size()}))
	get_tree().quit(0)


class _Catch:
	extends Logger
	var sink: Array[Dictionary]
	var _lock := Mutex.new()

	func _log_error(_function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		if error_type == Logger.ERROR_TYPE_WARNING:
			return
		_lock.lock()
		sink.append({"at_us": Time.get_ticks_usec(), "what": "%s:%d %s" % [file.get_file(), line, (rationale if not rationale.is_empty() else code).left(80)]})
		_lock.unlock()

	func _log_message(_message: String, _error: bool) -> void:
		pass
