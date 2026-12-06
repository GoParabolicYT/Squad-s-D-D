extends Node
## Why does a player get so many full snapshots? Replays a campaign's journal (a stress campaign's, or any
## saved one) through the spoiler firewall and counts, per event type, how often a player's copy of the
## event had to become a fresh snapshot ("resync") instead of an event. Then times what one player
## snapshot costs the host, piece by piece (the generic walk, each module's projection, the history, the
## JSON text). Read-only: it never writes to the campaign.
##
## It also plays each player's PC alongside (projected events, or the fresh snapshot), through JSON as on
## the wire, and every --check-every batches compares that copy with the host's projection for them: a
## difference is a desync the real game would have ("CENSUS DESYNC <who> at #seq <path>: host .. | replica ..").
##
## User args: --campaign=<folder with genesis.json and journal/> (required), --actor=<p_...> (default: every
## player who sent a command), --repeat=N snapshot timings (default 5), --check-every=N batches (default 25),
## --no-replicas (only the snapshot timings: no per-type counts, no desync check),
## --coalesce-ms=N (default 250: how many snapshots there would be at one per player per N ms).
## Prints "CENSUS RESYNC <count> <type>", "CENSUS COST <ms> <part>" and "CENSUS SUMMARY {json}".


func _ready() -> void:
	var folder := ""
	var only_actor := ""
	var repeat := 5
	var check_every := 25
	var coalesce_ms := 250
	var replicas_on := not OS.get_cmdline_user_args().has("--no-replicas")
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		if kv.size() != 2:
			continue
		match kv[0]:
			"campaign":
				folder = kv[1]
			"actor":
				only_actor = kv[1]
			"repeat":
				repeat = maxi(1, kv[1].to_int())
			"check-every":
				check_every = maxi(1, kv[1].to_int())
			"coalesce-ms":
				coalesce_ms = maxi(0, kv[1].to_int())
	if folder.is_empty():
		print("CENSUS usage: --campaign=<campaign folder>")
		get_tree().quit(2)
		return
	var genesis: Variant = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("genesis.json")))
	if not (genesis is Dictionary):
		print("CENSUS can't read %s" % folder.path_join("genesis.json"))
		get_tree().quit(2)
		return
	var store := StateStore.new(Modules.registry(), ((genesis as Dictionary).get("state", {}) as Dictionary).duplicate(true))
	var vis := Visibility.new(store.registry)
	var events := _journal(folder.path_join("journal"))
	var actors: Array[String] = []
	for e: GameEvent in events:
		if e.actor.begins_with("p_") and not actors.has(e.actor) and (only_actor.is_empty() or e.actor == only_actor):
			actors.append(e.actor)
	var per_type: Dictionary[String, int] = {}
	var totals: Dictionary[String, int] = {}
	var resyncs := 0
	var batches := 0
	var desyncs := 0
	var desync_roots: Dictionary[String, int] = {}
	# What each event type costs on the wire once projected (all players): "type as shown type" -> chars.
	var wire_chars: Dictionary[String, int] = {}
	var wire_count: Dictionary[String, int] = {}
	# If HostSession sent at most one snapshot per player per coalesce_ms (the events in between ride in it).
	var coalesced := 0
	var next_ok: Dictionary[String, int] = {}
	var pending: Dictionary[String, bool] = {}
	# Each player's PC, as HostSession and ClientSession treat it: projected events, or a fresh snapshot
	# when the firewall says "resync", everything through JSON as on the wire.
	var replicas: Dictionary[String, StateStore] = {}
	for a in actors:
		replicas[a] = StateStore.new(Modules.registry())
		replicas[a].load_snapshot(_wire(vis.snapshot_for(store, vis.viewer(store.state, a, "player"))) as Dictionary)
	var i := 0
	while i < events.size():
		# One command's events arrive as one batch (same tx), as HostSession sends them.
		var batch: Array[GameEvent] = [events[i]]
		while i + batch.size() < events.size() and not events[i].tx.is_empty() and events[i + batch.size()].tx == events[i].tx:
			batch.append(events[i + batch.size()])
		i += batch.size()
		var r := store.apply_events(batch)
		if not r.ok:
			print("CENSUS replay stopped at #%d: %s" % [batch[0].seq, r.message])
			break
		batches += 1
		var dicts: Array = []
		for e in batch:
			totals[String(e.type)] = totals.get(String(e.type), 0) + 1
			dicts.append(e.to_dict())
		for a in actors:
			if not replicas_on:
				break
			var v := vis.viewer(store.state, a, "player")
			var shown := vis.project_events(dicts, v, store.state)
			var replica := replicas[a]
			var at := batch[0].at_ms
			if pending.get(a, false) and at >= next_ok.get(a, 0):
				pending[a] = false
				coalesced += 1
				next_ok[a] = at + coalesce_ms
			if bool(shown["resync"]):
				resyncs += 1
				if at >= next_ok.get(a, 0):
					coalesced += 1
					next_ok[a] = at + coalesce_ms
				else:
					pending[a] = true
				for d: Variant in dicts:
					if bool(vis.project_event(d as Dictionary, v, store.state)["resync"]):
						var t := str((d as Dictionary)["type"])
						per_type[t] = per_type.get(t, 0) + 1
				replica.load_snapshot(_wire(vis.snapshot_for(store, v)) as Dictionary)
				continue
			var shown_list: Array = shown["events"]
			for k in mini(shown_list.size(), dicts.size()):
				var as_type := str((shown_list[k] as Dictionary).get("type", ""))
				var key := str((dicts[k] as Dictionary)["type"]) + ("" if as_type == str((dicts[k] as Dictionary)["type"]) else " as " + as_type)
				wire_chars[key] = wire_chars.get(key, 0) + JSON.stringify(shown_list[k]).length()
				wire_count[key] = wire_count.get(key, 0) + 1
			var incoming: Array[GameEvent] = []
			for d: Variant in _wire(shown["events"]) as Array:
				incoming.append(GameEvent.from_dict(d as Dictionary).value)
			if not replica.apply_events(incoming).ok:
				print("CENSUS %s's PC missed an update at #%d: it asks for a sync" % [a, batch[0].seq])
				replica.load_snapshot(_wire(vis.snapshot_for(store, v)) as Dictionary)
		if replicas_on and (batches % check_every == 0 or i >= events.size()):
			for a in actors:
				var v := vis.viewer(store.state, a, "player")
				var want := vis.project_state(store.state, v)
				var d := _first_diff(want, replicas[a].state)
				if not d.is_empty():
					desyncs += 1
					var root := d.trim_prefix("/").get_slice("/", 0).get_slice(":", 0)
					desync_roots[root] = desync_roots.get(root, 0) + 1
					if desync_roots[root] <= 3:
						print("CENSUS DESYNC %s at #%d %s" % [a, store.last_seq, d])
					replicas[a].load_snapshot(_wire(vis.snapshot_for(store, v)) as Dictionary)
	var types := per_type.keys()
	types.sort_custom(func(a: String, b: String) -> bool: return per_type[a] > per_type[b])
	for t: String in types:
		print("CENSUS RESYNC %d of %d (x%d players) %s" % [per_type[t], totals[t], actors.size(), t])
	print("CENSUS DESYNC ROOTS %s" % JSON.stringify(desync_roots))
	var heavy := wire_chars.keys()
	heavy.sort_custom(func(a: String, b: String) -> bool: return wire_chars[a] > wire_chars[b])
	for key: String in heavy.slice(0, 15):
		print("CENSUS WIRE %d KB to all players, %d events, %d chars each: %s" % [wire_chars[key] / 1024, wire_count[key], wire_chars[key] / maxi(1, wire_count[key]), key])
	# What one player snapshot costs, piece by piece.
	var cost: Dictionary[String, float] = {}
	var chars := 0
	for _i in repeat:
		for a: String in actors.slice(0, 1):
			var v := vis.viewer(store.state, a, "player")
			var t0 := Time.get_ticks_usec()
			vis.call("_project", store.state, v, store.state)
			_add(cost, "generic walk of the whole state", t0)
			for p in vis.projectors:
				t0 = Time.get_ticks_usec()
				(p["fn"] as Callable).call(store.state, v)
				_add(cost, "project %s" % p["root"], t0)
			t0 = Time.get_ticks_usec()
			var snap := vis.snapshot_for(store, v)
			_add(cost, "snapshot_for (all of it)", t0)
			t0 = Time.get_ticks_usec()
			var text := Envelope.encode(&"snapshot", {"snapshot": snap})
			_add(cost, "Envelope.encode", t0)
			chars = text.length()
			t0 = Time.get_ticks_usec()
			text.to_utf8_buffer().compress(FileAccess.COMPRESSION_ZSTD)
			_add(cost, "zstd", t0)
	var parts := cost.keys()
	parts.sort_custom(func(a: String, b: String) -> bool: return cost[a] > cost[b])
	for part: String in parts:
		print("CENSUS COST %.2f ms %s" % [cost[part] / repeat, part])
	print("CENSUS SUMMARY %s" % JSON.stringify({"events": events.size(), "players": actors.size(), "resyncs": resyncs,
		"resyncs_per_player": resyncs / maxf(1.0, actors.size()), "batches": batches, "desyncs": desyncs,
		"snapshots_if_coalesced": coalesced + pending.values().count(true), "coalesce_ms": coalesce_ms, "snapshot_chars": chars,
		"history": store.history.size()}))
	get_tree().quit(0)


## Through JSON, as on the wire.
static func _wire(v: Variant) -> Variant:
	return JSON.parse_string(JSON.stringify(v))


## The first place two trees differ ("" when equal), with its path.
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
				return "%s/%s: only on the %s: %s" % [path, k, "host" if da.has(k) else "replica", _canon(da.get(k, db.get(k))).left(300)]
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
		return "%s: the %s has %d more, first %s" % [path, "host" if la.size() > lb.size() else "replica", absi(la.size() - lb.size()), _canon(longer[mini(la.size(), lb.size())]).left(300)]
	return "%s: host %s | replica %s" % [path, _canon(a).left(300), _canon(b).left(300)]


static func _canon(v: Variant) -> String:
	return JSON.stringify(JSON.parse_string(JSON.stringify(v)), "", true)


static func _add(cost: Dictionary[String, float], part: String, t0: int) -> void:
	cost[part] = cost.get(part, 0.0) + (Time.get_ticks_usec() - t0) / 1000.0


static func _journal(dir: String) -> Array[GameEvent]:
	var out: Array[GameEvent] = []
	var files := Array(DirAccess.get_files_at(dir))
	files.sort()
	for f: Variant in files:
		if not String(f).ends_with(".jsonl"):
			continue
		for line in FileAccess.get_file_as_string(dir.path_join(String(f))).split("\n", false):
			var d: Variant = JSON.parse_string(line)
			if d is Dictionary and (d as Dictionary).get("e") is Dictionary:
				var r := GameEvent.from_dict((d as Dictionary)["e"])
				if r.ok:
					out.append(r.value)
	return out
