extends Node
## Load bench (stream perf): how long the table's heavy resources take to load, and how long the main thread
## freezes while they do, synchronously (load(), what TokenView and TokenRig do today) versus through
## ResourceLoader.load_threaded_request (with and without sub-threads), on a private copy:
##
##   Godot [--headless] --path <copy> res://tools/perf/load_bench.tscn -- --profile=test-perf --mode=seq|threaded|subthreads
##       [--monsters=5] [--clips=12]
##
## The set: the five heroes' models (party_roster.json), up to --monsters models from the DM's monster folder (when
## this PC has it) and up to --clips animation clips from the clip folder. One mode per process (the resource cache
## would make a second pass free). Prints LOADBENCH {json}: total ms, the longest main-thread frame meanwhile, files.

var _opts: Dictionary = {}


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--"):
			var kv := a.substr(2).split("=", true, 1)
			_opts[kv[0]] = kv[1] if kv.size() > 1 else "1"
	_run.call_deferred()


func _run() -> void:
	for i in 5:
		await get_tree().process_frame
	var paths := _paths()
	var mode := String(_opts.get("mode", "seq"))
	var out := {"mode": mode, "files": paths.size(), "threads": OS.get_processor_count(),
		"worker_max": ProjectSettings.get_setting("threading/worker_pool/max_threads", -1),
		"worker_low_ratio": ProjectSettings.get_setting("threading/worker_pool/low_priority_thread_ratio", 0.3)}
	var t0 := Time.get_ticks_usec()
	var worst := 0.0
	var per_file: Array[float] = []
	if mode == "seq":
		# what the table does today: one blocking load() after another, all inside one frame
		for p in paths:
			var t := Time.get_ticks_usec()
			var r := load(p)
			per_file.append(float(Time.get_ticks_usec() - t) / 1000.0)
			if r == null:
				push_warning("load_bench: could not load " + p)
		worst = float(Time.get_ticks_usec() - t0) / 1000.0
	else:
		var sub := mode == "subthreads"
		for p in paths:
			ResourceLoader.load_threaded_request(p, "", sub)
		var pending := paths.duplicate()
		var last := Time.get_ticks_usec()
		while not pending.is_empty():
			await get_tree().process_frame
			var now := Time.get_ticks_usec()
			worst = maxf(worst, float(now - last) / 1000.0)
			last = now
			for p: String in pending.duplicate():
				var st := ResourceLoader.load_threaded_get_status(p)
				if st == ResourceLoader.THREAD_LOAD_LOADED or st == ResourceLoader.THREAD_LOAD_FAILED or st == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
					var t := Time.get_ticks_usec()
					var r := ResourceLoader.load_threaded_get(p)
					worst = maxf(worst, float(Time.get_ticks_usec() - t) / 1000.0)
					if r == null:
						push_warning("load_bench: could not load " + p)
					pending.erase(p)
	out["total_ms"] = snappedf(float(Time.get_ticks_usec() - t0) / 1000.0, 0.1)
	out["worst_main_thread_frame_ms"] = snappedf(worst, 0.1)
	if not per_file.is_empty():
		per_file.sort()
		out["slowest_file_ms"] = snappedf(per_file[per_file.size() - 1], 0.1)
	print("LOADBENCH ", JSON.stringify(out, "", false))
	get_tree().quit(0)


func _paths() -> Array[String]:
	var out: Array[String] = []
	for id: String in TokenView.roster():
		var entry: Dictionary = TokenView.roster()[id]
		var p := "res://" + String(entry.get("model_file", ""))
		if ResourceLoader.exists(p):
			out.append(p)
	var want := int(_opts.get("monsters", "5"))
	for i in range(1, 20):
		if want <= 0:
			break
		var m := "res://campaign/monsters/monster_%02d/monster_%02d.glb" % [i, i]
		if ResourceLoader.exists(m):
			out.append(m)
			want -= 1
	var clips := int(_opts.get("clips", "12"))
	var dir := "res://showcase/mixamo_local/"
	var names := DirAccess.get_files_at(dir)
	for n in names:
		if clips <= 0:
			break
		if n.get_extension().to_lower() == "fbx" and ResourceLoader.exists(dir + n):
			out.append(dir + n)
			clips -= 1
	return out
