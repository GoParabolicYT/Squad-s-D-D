class_name Visibility
extends RefCounted
## The spoiler firewall (MASTER_PLAN 4.5): what each person at the table may be sent. HostSession asks it
## for every snapshot and every batch of events it sends to someone who isn't the DM, so a player's
## computer never receives anything their character can't know: not the value, not the key, not the id.
##
##   var vis := Visibility.new(store.registry)            # once per table
##   var who := vis.viewer(store.state, actor, lobby_role)  # {"id", "role": dm | player | spectator, ...}
##   vis.snapshot_for(store, who)                         # the welcome and "sync" snapshot
##   vis.project_events(events, who, store.state)         # {"events": [...], "resync": bool}
##
## One place for every module's rules. A module projects its own part of the state with
##   static func project(state, viewer) -> Dictionary     (the subtree at its ROOT, e.g. "story/notes")
## and is found through the registry it registered with, so a module added later is projected just by
## having project(). CharacterModule's project_for(state, actor, role) is adapted, and the battle map gets
## a built-in projection until TableModule has its own (hidden tokens, DM-only notes and markers, unfound
## secret doors, HP by hp_visible). Anywhere else, objects carrying a "vis" rule (core/story/vis.gd form,
## or the short forms in core/net/data/visibility.json) are removed for anyone the rule doesn't name.
## unprojected_roots() lists state roots nobody projects (HostSession warns about them in debug builds).
##
## Events: an event about something the viewer may not see becomes a "net.hidden" placeholder with the
## same sequence number, so their replica stays in step. Events of a module with project() are sent raw
## only if the module says its events carry their own rule (const EVENTS_CARRY_VIS := true, as chat does)
## or it offers project_event(e, viewer, state); otherwise they become placeholders and the player gets a
## fresh projected snapshot instead ("resync"), which is also how reveals reach them. Snapshots for players
## carry the latest snapshot_history events (projected), not the DM's whole history.

const DATA_PATH := "res://core/net/data/visibility.json"
const HIDDEN_EVENT := ActionRegistry.HIDDEN_EVENT
## A player's fresh copy of one module's part of the table, in place of an event they may not see as it is
## (a module with project() but no project_event()). Far smaller than a whole snapshot: the stress campaign
## sent 1740 snapshots of 180 KB in ten minutes before this.
const ROOT_EVENT := ActionRegistry.ROOT_EVENT
const DM := "dm"
const PLAYER := "player"
const SPECTATOR := "spectator"
const _DROP := &"vis:drop"

var config: Dictionary = {}
## [{"root": "story/notes", "fn": Callable(state, viewer) -> Dictionary, "script": Script}]
var projectors: Array[Dictionary] = []

var _event_script: Dictionary[StringName, Object] = {}   # event type -> the script that reduces it
var _event_roots: Dictionary[StringName, Array] = {}     # event type -> projector roots its reducer is bound to
var _projected_scripts: Array[Object] = []
var _table_scripts: Array[Object] = []
var _table_fallback := false


func _init(reg: ActionRegistry, settings: Dictionary = {}) -> void:
	config = settings if not settings.is_empty() else load_data()
	_discover(reg)


static func load_data() -> Dictionary:
	var r := JsonUtil.read_file(DATA_PATH)
	if not r.ok or not (r.value is Dictionary):
		push_error("Visibility data missing or unreadable: %s" % DATA_PATH)
		return {}
	return r.value


## Every ActionRegistry already knows the placeholder event (it changes nothing), so a hidden event still
## advances a player's sequence. Kept for registries built by hand in tests.
static func register(reg: ActionRegistry) -> void:
	if not reg.has_event(HIDDEN_EVENT):
		reg.event(HIDDEN_EVENT, _reduce_hidden)
	if not reg.has_event(ROOT_EVENT):
		reg.event(ROOT_EVENT, _reduce_root, Callable(), _describe_root)
		reg.ambient([ROOT_EVENT] as Array[StringName])  # never what Undo or Redo acts on


# ------------------------------------------------------------------------------------------------ who

## Who someone is to the rules: {"id", "actor", "role": dm | player | spectator, "party", "character",
## "languages", "seen", "known"}. `role` may be a lobby role (co_dm counts as the DM) or a command role.
func viewer(state: Dictionary, actor: String, role: Variant) -> Dictionary:
	var r := role_for(str(role))
	var v := {"id": actor, "actor": actor, "role": r, "party": "", "character": "", "languages": [], "seen": [], "known": []}
	if r == DM:
		return v
	var entry := Vis.viewer_for(state, actor)
	v["party"] = entry.get("party", "")
	v["character"] = entry.get("character", "")
	v["languages"] = entry.get("languages", [])
	v["role"] = r  # Vis.viewer_for says "player"; keep spectators as spectators
	v["seen"] = _list(state, "visibility/seen/" + actor)
	var known := _list(state, "visibility/known/party")
	known.append_array(_list(state, "visibility/known/" + actor))
	v["known"] = known
	return v


static func role_for(raw: String) -> String:
	match raw:
		"dm", "co_dm":
			return DM
		"spectator":
			return SPECTATOR
	return PLAYER


static func is_dm(v: Dictionary) -> bool:
	return str(v.get("role", "")) == DM


## May viewer `v` receive something with `rule`? Story rules ({"rule": ...}) go through Vis.can_see.
static func allows(rule: Variant, v: Dictionary, state: Dictionary = {}, own_id: String = "") -> bool:
	if is_dm(v) or rule == null:
		return true
	var role := str(v.get("role", ""))
	if rule is String or rule is StringName:
		match str(rule):
			"", "public", "everyone", "all":
				return true
			"party":
				return role == PLAYER
			"if_seen":
				return not own_id.is_empty() and (v.get("seen", []) as Array).has(own_id)
		return false
	if not (rule is Dictionary):
		return false
	var d: Dictionary = rule
	if d.has("rule"):
		return Vis.can_see(d, v, state)
	if d.size() != 1:
		return false
	var key := str(d.keys()[0])
	var arg: Variant = d[key]
	match key:
		"players":
			return arg is Array and (arg as Array).has(str(v.get("id", "")))
		"if_seen":
			return (v.get("seen", []) as Array).has(str(arg))
		"if_known":
			return (v.get("known", []) as Array).has(str(arg))
		"if_language":
			return (v.get("languages", []) as Array).has(str(arg))
		"any":
			for r: Variant in (arg as Array if arg is Array else []):
				if allows(r, v, state, own_id):
					return true
			return false
		"all":
			if not (arg is Array) or (arg as Array).is_empty():
				return false
			for r: Variant in arg:
				if not allows(r, v, state, own_id):
					return false
			return true
	return false


# ------------------------------------------------------------------------------------------------ state

## The state as `v` may see it (a deep copy).
func project_state(state: Dictionary, v: Dictionary) -> Dictionary:
	if is_dm(v):
		return state.duplicate(true)
	# The generic rules only where no module projects: walking (and copying) a subtree a module replaces
	# anyway was half of a player snapshot's cost (16 of 32 ms in the stress census).
	var covered: Dictionary[String, bool] = {}
	for p in projectors:
		covered[String(p["root"])] = true
	var projected: Variant = _project_around(state, v, state, covered, "")
	var out: Dictionary = projected if projected is Dictionary else {}
	for root: Variant in config.get("dm_only_roots", []):
		out.erase(str(root))
	for p in projectors:
		var fn: Callable = p["fn"]
		var sub: Variant = fn.call(state, v)
		_set_path(out, String(p["root"]), sub if sub is Dictionary else {})
	return out


## What a newly joined (or resyncing) person gets: their projection of the state, and the latest events
## as they may see them. The DM gets the whole state, with the latest dm_snapshot_history events (the
## stress campaign: the store's own snapshot carries the session's whole history, which grows past the
## 1 MiB message limit in a long evening).
func snapshot_for(store: StateStore, v: Dictionary) -> Dictionary:
	if is_dm(v):
		var dm_keep := int(config.get("dm_snapshot_history", 1000))
		var evts: Array = []
		for i in range(maxi(0, store.history.size() - dm_keep), store.history.size()):
			evts.append(store.history[i].to_dict())
		return {"state": store.state.duplicate(true), "last_seq": store.last_seq, "history": evts}
	var keep := int(config.get("snapshot_history", 200))
	var history: Array = []
	var from := maxi(0, store.history.size() - keep)
	for i in range(from, store.history.size()):
		var shown: Dictionary = project_event(store.history[i].to_dict(), v, store.state)["event"]
		if shown.get("type", "") == String(ROOT_EVENT):
			shown["type"] = String(HIDDEN_EVENT)  # the state above already holds it: no copy of a whole part per line
			shown["payload"] = {}
		history.append(shown)
	return {"state": project_state(store.state, v), "last_seq": store.last_seq, "history": history}


## A fingerprint of the shared picture as `v` sees it (checksum_roots in the data: the battle map's tokens,
## facing, HP and conditions, the fight, who is in which room). The host computes it for each player after
## a batch; the player's PC computes replica_checksum() of its own copy at the same sequence number. Any
## difference means that copy drifted, and a fresh snapshot fixes it (phase 14: same picture for everyone).
func checksum(state: Dictionary, v: Dictionary) -> int:
	var parts := {}
	for raw: Variant in config.get("checksum_roots", []):
		var root := str(raw)
		parts[root] = _projected_root(state, v, root)
	return _fingerprint(parts)


## The same fingerprint of a player's own copy (already their projection, so nothing is removed).
static func replica_checksum(state: Dictionary, roots: Array = []) -> int:
	if roots.is_empty():
		roots = load_data().get("checksum_roots", [])
	var parts := {}
	for raw: Variant in roots:
		var root := str(raw)
		var sub: Variant = StateStore.read(state, root, {})
		parts[root] = sub if sub is Dictionary else {}
	return _fingerprint(parts)


## Canonical text (sorted keys, numbers as JSON reads them back) so the DM's ints and a player's floats agree.
static func _fingerprint(parts: Dictionary) -> int:
	return JSON.stringify(JSON.parse_string(JSON.stringify(parts)), "", true).hash()


func _projected_root(state: Dictionary, v: Dictionary, root: String) -> Dictionary:
	var raw: Variant = StateStore.read(state, root, {})
	if is_dm(v):
		return raw if raw is Dictionary else {}
	for p in projectors:
		if String(p["root"]) == root:
			var sub: Variant = (p["fn"] as Callable).call(state, v)
			return sub if sub is Dictionary else {}
	var generic: Variant = _project(raw, v, state)
	return generic if generic is Dictionary else {}


## State roots that no module projects and that aren't listed as public or DM-only: the DM's copy of
## them goes to every player as it is.
func unprojected_roots(state: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var public: Array = config.get("public_roots", [])
	var dm_only: Array = config.get("dm_only_roots", [])
	for key: Variant in state:
		var root := str(key)
		if public.has(root) or dm_only.has(root):
			continue
		var covered := false
		for p in projectors:
			var pr := String(p["root"])
			if pr == root or pr.begins_with(root + "/"):
				covered = true
		if not covered:
			out.append(root)
	return out


# ------------------------------------------------------------------------------------------------ events

## A batch of events as `v` may see them. "resync": true means send `v` a fresh snapshot_for() instead.
func project_events(events: Array, v: Dictionary, state: Dictionary) -> Dictionary:
	if is_dm(v):
		return {"events": events, "resync": false}
	var out: Array = []
	var resync := false
	for e: Variant in events:
		if not (e is Dictionary):
			continue
		var r := project_event(e as Dictionary, v, state)
		out.append(r["event"])
		resync = resync or bool(r["resync"])
	return {"events": out, "resync": resync}


## One event for `v`: {"event": the event or a placeholder, "resync": bool}.
func project_event(e: Dictionary, v: Dictionary, state: Dictionary) -> Dictionary:
	if is_dm(v):
		return {"event": e, "resync": false}
	var r := _project_event(e, v, state)
	# A placeholder for the viewer's own command still carries its tx: that's how their PC knows the host
	# ran it (ClientSession stops waiting for it). The tx is their own command id, so it tells them nothing.
	var out: Dictionary = r["event"]
	var who := str(e.get("actor", ""))
	if out.get("type", "") in [String(HIDDEN_EVENT), String(ROOT_EVENT)] and not who.is_empty() and who == str(v.get("actor", "")):
		out["tx"] = str(e.get("tx", ""))
	return r


func _project_event(e: Dictionary, v: Dictionary, state: Dictionary) -> Dictionary:
	var type := StringName(str(e.get("type", "")))
	var raw: Variant = e.get("payload", {})
	var payload: Dictionary = raw if raw is Dictionary else {}
	var flagged := bool(payload.get(str(config.get("resync_flag", "vis_changed")), false))
	var script: Object = _event_script.get(type)
	var projected_module := _projected_scripts.has(script)
	if payload.has("vis") and (not projected_module or _carries_vis(script)):
		if not allows(payload["vis"], v, state, str(payload.get("id", ""))):
			return {"event": _hidden_form(e, script), "resync": flagged}
		return {"event": _generic_event(e, v, state), "resync": flagged}
	if _table_fallback and _table_scripts.has(script):
		var t := _table_event(e, payload, v, state)
		t["resync"] = bool(t["resync"]) or flagged
		return t
	if projected_module:
		if script.has_method("project_event"):
			var custom: Variant = script.call("project_event", e, v, state)
			if custom == null:
				return {"event": hidden_placeholder(e), "resync": true}
			if custom is Dictionary and not (custom as Dictionary).is_empty():
				return {"event": custom, "resync": flagged}
			return {"event": hidden_placeholder(e), "resync": flagged}
		if flagged:
			return {"event": hidden_placeholder(e), "resync": true}  # who may see what changed: everything may differ
		return _root_event(e, v, state, script)
	return {"event": _generic_event(e, v, state), "resync": flagged}


## The event as a fresh projected copy of its module's part(s) of the table (ROOT_EVENT), or a placeholder and
## a resync when no projector owns that module's events.
func _root_event(e: Dictionary, v: Dictionary, state: Dictionary, script: Object) -> Dictionary:
	var roots := {}
	var bound: Array = _event_roots.get(StringName(str(e.get("type", ""))), [])
	for p in projectors:
		if p["script"] == script or bound.has(String(p["root"])):
			var sub: Variant = (p["fn"] as Callable).call(state, v)
			roots[String(p["root"])] = sub if sub is Dictionary else {}
	if roots.is_empty():
		return {"event": hidden_placeholder(e), "resync": true}
	var out := hidden_placeholder(e)
	out["type"] = String(ROOT_EVENT)
	out["payload"] = {"roots": roots}
	return {"event": out, "resync": false}


## What the table's log says for it: nothing about what changed (that's the point), just that it's current.
static func _describe_root(_e: GameEvent) -> String:
	return "The table caught up."


static func _reduce_root(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var touched := PackedStringArray()
	var roots: Variant = e.payload.get("roots", {})
	if not (roots is Dictionary):
		return touched
	for path: Variant in roots:
		var value: Variant = (roots as Dictionary)[path]
		_set_path(state, str(path), (value as Dictionary).duplicate(true) if value is Dictionary else {})
		touched.append(str(path))
	return touched


## Same sequence number and time; nothing else.
## A placeholder for an event the viewer may not see, or its module's stand-in when it has one
## (hidden_event: a chat post's log trim without the line, say).
func _hidden_form(e: Dictionary, script: Object) -> Dictionary:
	var out := hidden_placeholder(e)
	if script != null and script.has_method("hidden_event"):
		var stand_in: Variant = script.call("hidden_event", e)
		if stand_in is Dictionary and not (stand_in as Dictionary).is_empty():
			out["type"] = str((stand_in as Dictionary).get("type", out["type"]))
			var p: Variant = (stand_in as Dictionary).get("payload", {})
			out["payload"] = p if p is Dictionary else {}
	return out


static func hidden_placeholder(e: Dictionary) -> Dictionary:
	return {"id": "", "seq": int(e.get("seq", 0)), "type": String(HIDDEN_EVENT), "actor": "", "role": "", "at_ms": int(e.get("at_ms", 0)), "tx": "", "payload": {}}


func _generic_event(e: Dictionary, v: Dictionary, state: Dictionary) -> Dictionary:
	var out := e.duplicate()
	var p: Variant = _project(e.get("payload", {}), v, state)
	out["payload"] = p if p is Dictionary else {}
	return out


func _carries_vis(script: Object) -> bool:
	return script is Script and bool((script as Script).get_script_constant_map().get("EVENTS_CARRY_VIS", false))


# ------------------------------------------------------------------------------------------------ discovery

func _discover(reg: ActionRegistry) -> void:
	var scripts: Array[Object] = []
	for t in reg.command_types():
		_note(scripts, reg.handler_for(t).get_object())
	for t in reg.event_types():
		var o := reg.reducer_for(t).get_object()
		_note(scripts, o)
		if o is Script:
			_event_script[t] = o
	for o in scripts:
		var s: Script = o
		var consts := s.get_script_constant_map()
		var root := str(consts.get("ROOT", ""))
		if root.is_empty():
			continue
		if s.has_method("project"):
			projectors.append({"root": root, "fn": Callable(s, "project"), "script": s})
			_projected_scripts.append(s)
		elif s.has_method("project_for"):
			projectors.append({"root": root, "fn": _project_for.bind(s), "script": s})
			_projected_scripts.append(s)
	# The Storyteller: a story module without a ROOT of its own (random tables) is projected through
	# StoryModules.project(), which names its roots. Story events are DM-only (StoryModules' rule).
	var story := false
	for t: StringName in _event_script:
		if _is_story_type(t):
			story = true
			_note(_projected_scripts, _event_script[t])
	if story:
		for root: String in StoryModules.ROOTS:
			if not _covers(root):
				projectors.append({"root": root, "fn": _story_root.bind(root), "script": StoryModules})
	# The battle map, until TableModule projects itself.
	var table: Script = TableModule
	if scripts.has(table) and not table.has_method("project"):
		_table_fallback = true
		for o in scripts:
			if o == table or o == TokenModule or o == WallModule:
				_table_scripts.append(o)
		projectors.append({"root": TableModule.PATH, "fn": project_table.bind(config), "script": table})
	# Shared reducers (StoryUtil's create/change/delete, bound to their module's root) name the part of the
	# table they change in their bound arguments: that's the root a player's fresh copy is made of.
	for t in reg.event_types():
		for arg: Variant in reg.reducer_for(t).get_bound_arguments():
			if not (arg is String or arg is StringName):
				continue
			for p in projectors:
				var pr := String(p["root"])
				if (String(arg) == pr or String(arg).begins_with(pr + "/")) and not (_event_roots.get_or_add(t, []) as Array).has(pr):
					(_event_roots[t] as Array).append(pr)


## CharacterModule's older shape: project_for(state, actor, command role).
static func _project_for(state: Dictionary, v: Dictionary, s: Script) -> Dictionary:
	var cmd_role := CommandContext.DM if is_dm(v) else (CommandContext.SPECTATOR if str(v.get("role", "")) == SPECTATOR else CommandContext.PLAYER)
	var r: Variant = s.call("project_for", state, str(v.get("id", "")), cmd_role)
	return r if r is Dictionary else {}


static func _is_story_type(t: StringName) -> bool:
	for prefix: String in StoryModules.EVENT_PREFIXES:
		if String(t).begins_with(prefix):
			return true
	return false


## Does some projector already cover `root` (the root itself, a part of it, or a tree around it)?
func _covers(root: String) -> bool:
	for p in projectors:
		var pr := String(p["root"])
		if pr == root or pr.begins_with(root + "/") or root.begins_with(pr + "/"):
			return true
	return false


static func _story_root(state: Dictionary, v: Dictionary, root: String) -> Dictionary:
	var sub: Variant = StoryModules.project(state, v).get(root, {})
	return sub if sub is Dictionary else {}


static func _note(scripts: Array[Object], o: Object) -> void:
	if o is Script and not scripts.has(o):
		scripts.append(o)


# ------------------------------------------------------------------------------------------------ the battle map

## The table (maps, tokens, walls...) as `v` may see it, until TableModule has its own project().
static func project_table(state: Dictionary, v: Dictionary, settings: Dictionary = {}) -> Dictionary:
	var t: Dictionary = (state.get(TableModule.PATH, {}) as Dictionary).duplicate(true)
	if is_dm(v):
		return t
	var table_cfg: Dictionary = settings.get("table", {})
	var maps: Dictionary = t.get("maps", {})
	for mid: Variant in maps:
		var m: Dictionary = maps[mid]
		for f: Variant in table_cfg.get("dm_only_map_fields", ["notes_dm"]):
			m.erase(str(f))
		for coll: String in TableData.COLLECTIONS:
			var items: Variant = m.get(coll)
			if not (items is Dictionary):
				continue
			var d: Dictionary = items
			for id: Variant in d.keys():
				var it: Dictionary = d[id]
				if not table_item_visible(coll, it, v, state):
					d.erase(id)
				else:
					d[id] = table_item_view(coll, it, v)
	return t


static func table_item_visible(_coll: String, it: Dictionary, v: Dictionary, state: Dictionary = {}) -> bool:
	if is_dm(v):
		return true
	if bool(it.get("hidden", false)) or bool(it.get("dm_only", false)):
		return false
	return not it.has("vis") or allows(it["vis"], v, state, str(it.get("id", "")))


static func table_item_view(coll: String, it: Dictionary, v: Dictionary) -> Dictionary:
	if is_dm(v):
		return it
	match coll:
		"tokens":
			if not token_hp_visible(it, v):
				var copy := it.duplicate(true)
				copy.erase("hp")
				return copy
		"walls":
			return WallModule.projected_for(it, str(v.get("id", "")))
	return it


static func token_hp_visible(tok: Dictionary, v: Dictionary) -> bool:
	if is_dm(v):
		return true
	match str(tok.get("hp_visible", "owner")):
		"all":
			return true
		"party":
			return str(v.get("role", "")) == PLAYER
		"dm":
			return false
	return str(tok.get("owner", "")) == str(v.get("id", "")) and not str(v.get("id", "")).is_empty()


func _table_event(e: Dictionary, p: Dictionary, v: Dictionary, state: Dictionary) -> Dictionary:
	var type := StringName(str(e.get("type", "")))
	var map_id := str(p.get("map", ""))
	var table_cfg: Dictionary = config.get("table", {})
	match type:
		TokenModule.MOVED:
			var tok := TableData.token(state, map_id, str(p.get("id", "")))
			if tok.is_empty() or not table_item_visible("tokens", tok, v, state):
				return {"event": hidden_placeholder(e), "resync": false}
			return {"event": e, "resync": false}
		TableModule.ITEM_ADDED, TableModule.ITEM_REMOVED:
			var coll := str(p.get("coll", ""))
			var it: Dictionary = p.get("item", {}) if p.get("item") is Dictionary else {}
			if not table_item_visible(coll, it, v, state):
				return {"event": hidden_placeholder(e), "resync": false}
			var out := e.duplicate(true)
			(out["payload"] as Dictionary)["item"] = table_item_view(coll, it, v)
			return {"event": out, "resync": false}
		TableModule.ITEM_CHANGED:
			var coll := str(p.get("coll", ""))
			var before: Dictionary = p.get("before", {}) if p.get("before") is Dictionary else {}
			var after: Dictionary = p.get("after", {}) if p.get("after") is Dictionary else {}
			var it := TableData.item(TableData.map_of(state, map_id), coll, str(p.get("id", "")))
			for k: Variant in table_cfg.get("sensitive_change_keys", ["hidden", "hp_visible", "owner", "dm_only", "kind", "revealed_to"]):
				if before.has(str(k)) or after.has(str(k)):
					return {"event": hidden_placeholder(e), "resync": true}  # who may see it changed: send a fresh view
			if coll == "walls" and str(it.get("kind", "")) == "secret" and not WallModule.known_door(it, str(v.get("id", "")), false):
				return {"event": hidden_placeholder(e), "resync": false}  # a secret door they haven't found stays a wall
			if it.is_empty() or not table_item_visible(coll, it, v, state):
				return {"event": hidden_placeholder(e), "resync": false}
			if coll == "tokens" and (before.has("hp") or after.has("hp")) and not token_hp_visible(it, v):
				var out := e.duplicate(true)
				((out["payload"] as Dictionary)["before"] as Dictionary).erase("hp")
				((out["payload"] as Dictionary)["after"] as Dictionary).erase("hp")
				return {"event": out, "resync": false}
			return {"event": e, "resync": false}
		TableModule.MAP_ADDED, TableModule.MAP_REMOVED, TableModule.MAP_CHANGED:
			return {"event": hidden_placeholder(e), "resync": true}  # whole maps travel in these: send a fresh view
	return {"event": _generic_event(e, v, state), "resync": false}


# ------------------------------------------------------------------------------------------------ inside

## A deep copy without the objects (and "vis_fields" fields) `v` may not see, and without the rules
## themselves (a rule can name a page or a token the player hasn't found yet). Only called for non-DMs.
func _project(value: Variant, v: Dictionary, state: Dictionary) -> Variant:
	if value is Dictionary:
		var d: Dictionary = value
		var own_id := str(d.get("id", ""))
		if d.has("vis") and not allows(d["vis"], v, state, own_id):
			return _DROP
		var fields: Dictionary = d["vis_fields"] if d.get("vis_fields") is Dictionary else {}
		var out := {}
		for k: Variant in d:
			var name := str(k)
			if name == "vis" or name == "vis_fields" or (fields.has(name) and not allows(fields[name], v, state, own_id)):
				continue
			var pv: Variant = _project(d[k], v, state)
			if not (pv is StringName and pv == _DROP):
				out[k] = pv
		return out
	if value is Array:
		var out_a: Array = []
		for item: Variant in value:
			var pv: Variant = _project(item, v, state)
			if not (pv is StringName and pv == _DROP):
				out_a.append(pv)
		return out_a
	return value


## _project() for a dictionary on the way down to the module roots: a subtree some module projects is left
## out (its projector fills it in after), one that holds a module root further down is walked into, and
## everything else gets the generic rules.
func _project_around(d: Dictionary, v: Dictionary, state: Dictionary, covered: Dictionary[String, bool], prefix: String) -> Variant:
	if d.has("vis") and not allows(d["vis"], v, state, str(d.get("id", ""))):
		return _DROP
	var fields: Dictionary = d["vis_fields"] if d.get("vis_fields") is Dictionary else {}
	var out := {}
	for k: Variant in d:
		var name := str(k)
		if name == "vis" or name == "vis_fields" or (fields.has(name) and not allows(fields[name], v, state, str(d.get("id", "")))):
			continue
		var path := name if prefix.is_empty() else prefix + "/" + name
		if covered.has(path):
			continue
		var pv: Variant
		if d[k] is Dictionary and _holds_root(covered, path):
			pv = _project_around(d[k] as Dictionary, v, state, covered, path)
		else:
			pv = _project(d[k], v, state)
		if not (pv is StringName and pv == _DROP):
			out[k] = pv
	return out


static func _holds_root(covered: Dictionary[String, bool], path: String) -> bool:
	for root: String in covered:
		if root.begins_with(path + "/"):
			return true
	return false


static func _set_path(root: Dictionary, path: String, value: Dictionary) -> void:
	var parts := path.split("/", false)
	var node := root
	for i in range(parts.size() - 1):
		var next: Variant = node.get(parts[i])
		if not (next is Dictionary):
			next = {}
			node[parts[i]] = next
		node = next
	if not parts.is_empty():
		node[parts[parts.size() - 1]] = value


static func _list(state: Dictionary, path: String) -> Array:
	var raw: Variant = StateStore.read(state, path, [])
	return (raw as Array).duplicate() if raw is Array else []


static func _reduce_hidden(_state: Dictionary, _e: GameEvent) -> PackedStringArray:
	return PackedStringArray()
