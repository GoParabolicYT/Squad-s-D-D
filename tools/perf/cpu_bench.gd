extends Node
## CPU bench (stream perf): what the DM's PC spends, in GDScript, on each kind of table action with six players,
## measured headless on a private copy. It builds the state a real day-1-3 table has (all modules, the sample
## dungeon, six heroes, 20 monsters and, where this PC has it, the DM's whole interiors pack), then times the host's
## path for each command: validate + reduce (StateStore.dispatch), the DM's envelope, and for each of six players
## the spoiler-firewall projection and its envelope, or the full projected snapshot when the firewall asks for a
## resync. It also times what a joining player costs (snapshots) and a client applying the events.
##
##   Godot --headless --path <copy> res://tools/perf/cpu_bench.tscn -- --profile=test-perf [--reps=60] [--no-pack]
##
## Prints BENCH {json}: per action avg/p95/max milliseconds and bytes per player. No names from the story are
## printed (maps, tokens and heroes are counted, never named).

const PLAYERS := 6

var _last: Array[GameEvent] = []
var _opts: Dictionary = {}
var _out: Dictionary = {}


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--"):
			var kv := a.substr(2).split("=", true, 1)
			_opts[kv[0]] = kv[1] if kv.size() > 1 else "1"
	_run.call_deferred()


func _run() -> void:
	var t0 := Time.get_ticks_usec()
	var reg := Modules.registry()
	var store := StateStore.new(reg, Modules.initial_state())
	# The debug guard deep-copies and compares the whole state on every command; release exports run without it
	# (OS.is_debug_build() is false there). --strict=1 measures the editor/console build as it is.
	store.strict = _opts.get("strict", "0") == "1"
	_out["strict"] = store.strict
	store.events_applied.connect(func(applied: Array[GameEvent]) -> void: _last = applied)
	for c: Dictionary in SampleDungeon.commands():
		_dm(store, StringName(c["type"]), c["payload"])
	var heroes := _heroes(store)
	var pack_maps := 0
	if not _opts.has("no-pack") and InteriorPack.has_campaign_pack():
		var r := InteriorPack.load_dir(InteriorPack.campaign_dir(), [], TableData.maps(store.state))
		if r.ok:
			for c: Dictionary in r.value["commands"]:
				_dm(store, StringName(c["type"]), c["payload"])
			pack_maps = (r.value["maps"] as Array).size()
	for i in 20:
		_dm(store, TokenModule.CREATE, {"map": SampleDungeon.MAP_ID, "token": {"id": "m%02d" % i, "name": "Monster", "at": [15.5 + float(i % 7), 3.5 + float(i / 7) * 2.0],
			"size": "medium", "color": "c94f3c", "hp": {"cur": 13, "max": 13}, "hp_visible": "dm", "vision": {"darkvision": 60}}})
	_out["setup_ms"] = _ms(Time.get_ticks_usec() - t0)
	_out["maps"] = TableData.maps(store.state).size()
	_out["pack_maps"] = pack_maps
	_out["heroes"] = heroes.size()
	_out["events_in_history"] = store.history.size()
	var vis := Visibility.new(store.registry)
	var viewers: Array[Dictionary] = []
	for p: Dictionary in SampleDungeon.PARTY:
		viewers.append(vis.viewer(store.state, String(p["owner"]), "player"))
	viewers.append(vis.viewer(store.state, "p_seat6", "player"))
	# ---- joins: the DM's snapshot and each player's projected one (welcome and every resync)
	var t := Time.get_ticks_usec()
	var dm_text := Envelope.encode(&"snapshot", {"snapshot": store.to_snapshot()})
	_out["snapshot_dm"] = {"ms": _ms(Time.get_ticks_usec() - t), "kb": snappedf(dm_text.length() / 1024.0, 0.1)}
	var proj_ms: Array[float] = []
	var proj_kb := 0.0
	for v in viewers:
		t = Time.get_ticks_usec()
		var text := Envelope.encode(&"snapshot", {"snapshot": vis.snapshot_for(store, v)})
		proj_ms.append(_ms(Time.get_ticks_usec() - t))
		proj_kb = text.length() / 1024.0
	_out["snapshot_player"] = {"ms_each": _stats(proj_ms), "kb": snappedf(proj_kb, 0.1)}
	t = Time.get_ticks_usec()
	var unsorted := JSON.stringify({"v": 1, "kind": "snapshot", "body": {"snapshot": store.to_snapshot()}}, "", false)
	_out["snapshot_dm_unsorted_ms"] = _ms(Time.get_ticks_usec() - t)
	t = Time.get_ticks_usec()
	var parsed: Variant = JSON.parse_string(dm_text)
	_out["snapshot_parse_ms"] = _ms(Time.get_ticks_usec() - t)
	_out["sizes_kb_by_root"] = _root_sizes(store.state)
	# ---- vision: what a token move pays for the party's explored-area memory (TableModule.explored_growth)
	var sm := TableData.map_of(store.state, SampleDungeon.MAP_ID)
	var growth_ms: Array[float] = []
	var mask_ms: Array[float] = []
	for i in 10:
		t = Time.get_ticks_usec()
		TableModule.explored_growth(store.state, sm)
		growth_ms.append(_ms(Time.get_ticks_usec() - t))
	var toks := TableData.items(sm, "tokens")
	for actor in TableData.players_on(sm):
		var eyes: Array[Dictionary] = []
		for id in VisionQuery.viewers(store.state, sm, actor):
			eyes.append(toks[id])
		t = Time.get_ticks_usec()
		VisionQuery.seen_mask(sm, eyes)
		mask_ms.append(_ms(Time.get_ticks_usec() - t))
	_out["vision"] = {"explored_growth_ms": _stats(growth_ms), "seen_mask_ms_per_actor": _stats(mask_ms), "actors": mask_ms.size(),
		"samples_per_cell": ExploredMemory.spc()}
	# ---- the actions of a session, each timed through the host's whole fan-out
	var reps := int(_opts.get("reps", "60"))
	var hero_tok := "avander"
	var st := {"flip": false, "hp": 13}  # lambdas capture locals by value: keep what they change in a Dictionary
	_bench("token_move", reps, store, vis, viewers, func() -> Result:
		st["flip"] = not bool(st["flip"])
		return _dm(store, TokenModule.MOVE, {"map": SampleDungeon.MAP_ID, "id": hero_tok, "path": [[5.5, 5.5], [6.5, 5.5]] if bool(st["flip"]) else [[6.5, 5.5], [5.5, 5.5]]}))
	_bench("monster_hp", reps, store, vis, viewers, func() -> Result:
		st["hp"] = 12 if int(st["hp"]) == 13 else 13
		return _dm(store, TokenModule.UPDATE, {"map": SampleDungeon.MAP_ID, "id": "m03", "patch": {"hp": {"cur": int(st["hp"]), "max": 13}}}))
	_bench("door_toggle", reps, store, vis, viewers, func() -> Result:
		return _dm(store, WallModule.DOOR_TOGGLE, {"map": SampleDungeon.MAP_ID, "id": "hall_door"}))
	_bench("chat_say", reps, store, vis, viewers, func() -> Result:
		return store.dispatch(Command.create(ChatModule.POST, {"kind": "say", "text": "We hold the door!"}, "p_avander"), CommandContext.new("p_avander", CommandContext.PLAYER, 1000)))
	# ---- the battle: 6 heroes + 20 monsters on one initiative, then turns
	var link := CombatLink.new(store, func(type: StringName, payload: Dictionary) -> Result: return _dm(store, type, payload), {"id": "dm", "role": "dm"}, CombatDice.new(), func() -> Result: return Result.success(null))
	link.map_id = SampleDungeon.MAP_ID
	var specs: Array = []
	for p: Dictionary in SampleDungeon.PARTY:
		specs.append(CombatRunner.token_spec(store.state, SampleDungeon.MAP_ID, String(p["id"])))
	specs.append(CombatRunner.token_spec(store.state, SampleDungeon.MAP_ID, "skeleton"))
	for i in 20:
		specs.append(CombatRunner.token_spec(store.state, SampleDungeon.MAP_ID, "m%02d" % i))
	_bench("combat_start_26", 1, store, vis, viewers, func() -> Result: return link.runner.start(specs, "Bench fight"))
	_bench("combat_next_turn", reps, store, vis, viewers, func() -> Result: return link.runner.next_turn())
	# ---- a client applying a batch (the DM's own events, as a co-DM's PC does)
	if parsed is Dictionary:
		var client := StateStore.new(Modules.registry(), Modules.initial_state())
		var snap: Dictionary = ((parsed as Dictionary).get("body", {}) as Dictionary).get("snapshot", {})
		t = Time.get_ticks_usec()
		var lr := client.load_snapshot(snap)
		_out["client_load_snapshot_ms"] = _ms(Time.get_ticks_usec() - t)
		_out["client_load_snapshot_ok"] = lr.ok
	print("BENCH ", JSON.stringify(_out, "", false))
	get_tree().quit(0)


## Times `action` `reps` times through the host's fan-out (HostSession._on_events_applied's work, in order).
func _bench(name: String, reps: int, store: StateStore, vis: Visibility, viewers: Array[Dictionary], action: Callable) -> void:
	var dispatch_ms: Array[float] = []
	var fanout_ms: Array[float] = []
	var total_kb: Array[float] = []
	var resyncs := 0
	var refused := 0
	var why := ""
	var events := 0
	for i in reps:
		_last = []
		var t0 := Time.get_ticks_usec()
		var r: Variant = action.call()
		var t1 := Time.get_ticks_usec()
		if r is Result and not (r as Result).ok:
			refused += 1
			why = (r as Result).message
			continue
		var list: Array = []
		for e in _last:
			list.append(e.to_dict())
		events += list.size()
		var bytes := 0
		var text := Envelope.encode(&"events", {"events": list})
		bytes += text.length()
		for v in viewers:
			var fresh := vis.viewer(store.state, String(v["actor"]), "player")
			var shown := vis.project_events(list, fresh, store.state)
			if bool(shown["resync"]):
				resyncs += 1
				bytes += Envelope.encode(&"snapshot", {"snapshot": vis.snapshot_for(store, fresh)}).length()
			else:
				bytes += Envelope.encode(&"events", {"events": shown["events"]}).length()
		var t2 := Time.get_ticks_usec()
		dispatch_ms.append(_ms(t1 - t0))
		fanout_ms.append(_ms(t2 - t1))
		total_kb.append(bytes / 1024.0)
	_out[name] = {"dispatch_ms": _stats(dispatch_ms), "fanout_ms": _stats(fanout_ms), "kb_sent_total": _stats(total_kb),
		"player_resyncs": resyncs, "refused": refused, "why_refused": why, "events": events, "reps": reps}


func _heroes(store: StateStore) -> Array[String]:
	var out: Array[String] = []
	var i := 0
	for p: Dictionary in SampleDungeon.PARTY + [{"owner": "p_seat6"}]:
		var id := "chr_bench_%d" % i
		var sheet := {"name": "Hero %d" % i, "species": "human", "background": "acolyte",
			"abilities": {"str": 14, "dex": 14, "con": 14, "int": 10, "wis": 12, "cha": 10}, "classes": [{"id": "fighter", "level": 3}],
			"proficiencies": {"skills": ["athletics", "perception"]},
			"inventory": [{"uid": "itm_%d_a" % i, "item": "chain_mail", "equipped": true}, {"uid": "itm_%d_b" % i, "item": "longsword", "equipped": true}],
			"currency": {"gp": 10}}
		var r := _dm(store, CharacterModule.CREATE, {"record": {"sheet": sheet}, "new_id": id, "owner": String(p["owner"])})
		if r.ok:
			out.append(id)
		i += 1
	return out


static func _dm(store: StateStore, type: StringName, payload: Dictionary) -> Result:
	return store.dispatch(Command.create(type, payload, "dm"), CommandContext.new("dm", CommandContext.DM, Time.get_ticks_msec()))


static func _root_sizes(state: Dictionary) -> Dictionary:
	var out := {}
	for k: Variant in state:
		out[str(k)] = snappedf(JSON.stringify(state[k]).length() / 1024.0, 0.1)
	return out


static func _stats(values: Array[float]) -> Dictionary:
	if values.is_empty():
		return {}
	var s := values.duplicate()
	s.sort()
	var total := 0.0
	for v in values:
		total += v
	return {"avg": snappedf(total / values.size(), 0.001), "p95": snappedf(float(s[clampi(int(ceil(0.95 * s.size())) - 1, 0, s.size() - 1)]), 0.001),
		"max": snappedf(float(s[s.size() - 1]), 0.001)}


static func _ms(usec: int) -> float:
	return float(usec) / 1000.0
