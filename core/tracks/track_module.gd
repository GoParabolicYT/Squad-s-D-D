class_name TrackModule
extends RefCounted
## The Tracks engine (docs/MASTER_PLAN.md section 6, Phase 9.18): one kind of value behind faction
## influence, progress clocks, settlement standing, stance toward a ruling power and anything the DM adds.
##
## state["tracks"]["tracks"][id] = {
##   "id", "name", "kind": influence | clock | standing | stance | renown | custom,
##   "attached": {"kind": faction | settlement | party | character | group | world, "id", "name"},
##   "party": "<party id>" (standing is per party), "group": {"region", "type"} (the dashboard's grouping),
##   "min", "max", "value", "tiers": [{"at", "label"}], "states": [names] (a named scale),
##   "display": exact | label | bar | hidden (how much the players see), "vis": <Vis rule: who sees it>,
##   "alerts": [{"op", "value", "message"}], "notes": "" (DM), "order": int,
##   "history": [{"seq", "at_ms", "actor", "by", "from", "to", "why", "undo"}]   (who, when, how much, why)
## }
## state["tracks"]["alerts"]    = [{"id", "track", "name", "message", "value", "seq"}]  (raised, not dismissed)
## state["tracks"]["relations"] = {id: {"id", "a", "b", "a_name", "b_name", "kind": ally | rival | cooperation,
##                                      "note", "vis"}}   (the faction web; each link revealed on its own, C4)

const CREATE := &"tracks.track.create"
const ADJUST := &"tracks.track.adjust"
const SET_VALUE := &"tracks.track.set"
const EDIT := &"tracks.track.edit"
const REVEAL := &"tracks.track.reveal"
const DELETE := &"tracks.track.delete"
const DISMISS := &"tracks.alert.dismiss"
const RELATE := &"tracks.relation.set"
const REVEAL_RELATION := &"tracks.relation.reveal"
const UNRELATE := &"tracks.relation.remove"

const CREATED := &"tracks.track.created"
const CHANGED := &"tracks.track.changed"
const DELETED := &"tracks.track.deleted"
const ADJUSTED := &"tracks.track.adjusted"
const ALERT_RAISED := &"tracks.alert.raised"
const ALERT_DISMISSED := &"tracks.alert.dismissed"
const RELATION_CREATED := &"tracks.relation.created"
const RELATION_CHANGED := &"tracks.relation.changed"
const RELATION_DELETED := &"tracks.relation.deleted"

## The module's whole subtree (what project() returns: tracks, relations and alerts together; the net layer
## projects state at ROOT with it).
const ROOT := "tracks"
const TRACKS := "tracks/tracks"
const RELATIONS := "tracks/relations"
const ALERTS := "tracks/alerts"
const ATTACH_KINDS: Array[String] = ["faction", "settlement", "party", "character", "group", "world"]
const RELATION_KINDS: Array[String] = ["ally", "rival", "cooperation"]
const ALERT_OPS: Array[String] = ["full", "empty", "at_least", "at_most", "tier"]
const MAX_HISTORY := 500
const MAX_ALERTS_SHOWN := 50
const LIMIT := 1000000


static func register(reg: ActionRegistry) -> void:
	reg.command(CREATE, _handle_create)
	reg.command(ADJUST, _handle_adjust)
	reg.command(SET_VALUE, _handle_set)
	reg.command(EDIT, _handle_edit)
	reg.command(REVEAL, _handle_reveal)
	reg.command(DELETE, _handle_delete)
	reg.command(DISMISS, _handle_dismiss)
	reg.command(RELATE, _handle_relate)
	reg.command(REVEAL_RELATION, _handle_reveal_relation)
	reg.command(UNRELATE, _handle_unrelate)
	StoryUtil.register_collection(reg, CREATED, CHANGED, DELETED, TRACKS, _describe)
	StoryUtil.register_collection(reg, RELATION_CREATED, RELATION_CHANGED, RELATION_DELETED, RELATIONS, _describe_relation)
	reg.event(ADJUSTED, _reduce_adjusted, _invert_adjusted, _describe_adjusted, _guard_adjusted)
	reg.event(ALERT_RAISED, _reduce_alert_raised, _invert_alert_raised, _describe_alert)
	reg.event(ALERT_DISMISSED, _reduce_alert_dismissed, _invert_alert_dismissed, _describe_alert)


static func initial(state: Dictionary) -> void:
	state["tracks"] = {"tracks": {}, "relations": {}, "alerts": []}


static func all(state: Dictionary) -> Dictionary:
	return StoryUtil.dict_at(state, TRACKS)


static func track(state: Dictionary, id: String) -> Dictionary:
	return StoryUtil.dict_at(state, TRACKS + "/" + id)


static func relations(state: Dictionary) -> Dictionary:
	return StoryUtil.dict_at(state, RELATIONS)


static func alerts(state: Dictionary) -> Array:
	var a: Variant = StateStore.read(state, ALERTS, [])
	return a if a is Array else []


# ------------------------------------------------------------------------------------------------ commands

## {"preset": "influence", "name", "attached"?, "group"?, "party"?, "min"?, "max"?, "value"?, "tiers"?,
##  "states"?, "display"?, "vis"?, "alerts"?, "notes"?}
static func _handle_create(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "add tracks")
	if not allowed.ok:
		return allowed
	var kind := String(cmd.payload.get("preset", cmd.payload.get("kind", "custom")))
	if not TrackMath.presets().has(kind):
		return Result.fail(&"bad_preset", "There's no \"%s\" kind of track. Pick one from the list." % kind)
	var id := StoryUtil.new_id("trk_", cmd, all(state))
	if not id.ok:
		return id
	var t := TrackMath.preset(kind)
	t.merge({"id": id.value, "kind": String(t.get("kind", kind)), "attached": {"kind": "world", "id": "", "name": ""}, "party": "",
		"group": {"region": "", "type": ""}, "tiers": t.get("tiers", []), "states": t.get("states", []), "alerts": t.get("alerts", []),
		"vis": Vis.dm_only(), "notes": "", "history": [], "order": all(state).size()}, true)
	var fields := _fields(cmd.payload)
	if not fields.ok:
		return fields
	t.merge(fields.value, true)
	var r := TrackMath.range_of(t)
	if r.y <= r.x:
		return Result.fail(&"bad_range", "A track's top must be above its bottom.")
	var start: Variant = cmd.payload.get("value", t.get("value", r.x))
	var v := StoryUtil.whole(start, "starting value", r.x, r.y)
	if not v.ok:
		return v
	t["value"] = v.value
	if String(t["name"]).strip_edges().is_empty():
		return Result.fail(&"missing", "Give the track a name first.")
	return Result.success([StoryUtil.created_spec(CREATED, id.value, t)])


## Validated fields from a create or edit payload (only the keys present).
static func _fields(payload: Dictionary) -> Result:
	var out := {}
	if payload.has("name"):
		var n := StoryUtil.text(payload["name"], 120, "name", true)
		if not n.ok:
			return n
		out["name"] = n.value
	if payload.has("notes"):
		var n := StoryUtil.text(payload["notes"], 8000, "notes")
		if not n.ok:
			return n
		out["notes"] = n.value
	if payload.get("attached") is Dictionary:
		var a: Dictionary = payload["attached"]
		var k := StoryUtil.one_of(a.get("kind", "world"), ATTACH_KINDS, "attached to")
		if not k.ok:
			return k
		out["attached"] = {"kind": k.value, "id": String(a.get("id", "")).left(StoryUtil.MAX_ID), "name": String(a.get("name", "")).left(120)}
	if payload.get("group") is Dictionary:
		var g: Dictionary = payload["group"]
		out["group"] = {"region": String(g.get("region", "")).strip_edges().left(60), "type": String(g.get("type", "")).strip_edges().left(60)}
	if payload.has("party"):
		out["party"] = String(payload["party"]).left(StoryUtil.MAX_ID)
	for key: String in ["min", "max"]:
		if payload.has(key):
			var n := StoryUtil.whole(payload[key], key, -LIMIT, LIMIT)
			if not n.ok:
				return n
			out[key] = n.value
	if payload.has("tiers"):
		out["tiers"] = TrackMath.sorted_tiers(payload["tiers"]).slice(0, 16)
	if payload.has("states"):
		var states := StoryUtil.strings(payload["states"], 12, 40)
		if states.size() == 1:
			return Result.fail(&"bad_states", "A named scale needs at least two states.")
		out["states"] = states
	if payload.has("display"):
		var d := StoryUtil.one_of(payload["display"], TrackMath.DISPLAYS, "display")
		if not d.ok:
			return d
		out["display"] = d.value
	if payload.has("vis"):
		if not Vis.is_valid(payload["vis"]):
			return Result.fail(&"bad_audience", "Choose who may see the track.")
		out["vis"] = Vis.normalize(payload["vis"])
	if payload.has("alerts"):
		var list: Array = []
		var raw: Variant = payload["alerts"]
		for a: Variant in (raw as Array if raw is Array else []):
			if not (a is Dictionary) or not ALERT_OPS.has(String((a as Dictionary).get("op", ""))):
				return Result.fail(&"bad_alert", "An alert fires when a track is full, empty, at least or at most a value, or changes tier.")
			var ad: Dictionary = a
			list.append({"op": String(ad["op"]), "value": int(ad.get("value", 0)), "message": String(ad.get("message", "")).left(200)})
		out["alerts"] = list.slice(0, 8)
	return Result.success(out)


static func _handle_adjust(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var by := StoryUtil.whole(cmd.payload.get("by"), "amount", -LIMIT, LIMIT)
	if not by.ok:
		return by
	return _adjust(state, cmd, ctx, int(by.value))


static func _handle_set(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var t := track(state, String(cmd.payload.get("id", "")))
	if t.is_empty():
		return Result.fail(&"not_found", "That track doesn't exist any more.")
	var v := StoryUtil.whole(cmd.payload.get("value"), "value", -LIMIT, LIMIT)
	if not v.ok:
		return v
	return _adjust(state, cmd, ctx, int(v.value) - int(t.get("value", 0)))


## Changes are stored as relative amounts, already clamped to the range, so undo puts back exactly what moved.
static func _adjust(state: Dictionary, cmd: Command, ctx: CommandContext, wanted: int) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "change tracks")
	if not allowed.ok:
		return allowed
	var t := track(state, String(cmd.payload.get("id", "")))
	if t.is_empty():
		return Result.fail(&"not_found", "That track doesn't exist any more.")
	var why := StoryUtil.text(cmd.payload.get("why", ""), 300, "reason")
	if not why.ok:
		return why
	var before := int(t.get("value", 0))
	var after := TrackMath.clamp_value(t, before + wanted)
	if after == before:
		var r := TrackMath.range_of(t)
		if wanted != 0 and (after == r.x or after == r.y):
			return Result.fail(&"at_limit", "%s is already at its %s (%s)." % [t.get("name", "The track"), "top" if wanted > 0 else "bottom", TrackMath.label(t, after)])
		return Result.fail(&"no_change", "That wouldn't change anything.")
	var specs: Array = [{"type": ADJUSTED, "payload": {"id": t["id"], "name": t.get("name", ""), "by": after - before, "why": why.value}}]
	var body := cmd.id.substr(4).to_lower()
	var i := 0
	for a: Variant in t.get("alerts", []):
		var alert: Dictionary = a
		if TrackMath.alert_holds(t, alert, after, before) and not TrackMath.alert_holds(t, alert, before, before):
			i += 1
			specs.append({"type": ALERT_RAISED, "payload": {"alert": {"id": "al_%s_%d" % [body, i], "track": t["id"], "name": t.get("name", ""),
				"message": TrackMath.alert_message(t, alert, after), "value": after}}})
	return Result.success(specs)


static func _handle_edit(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "edit tracks")
	if not allowed.ok:
		return allowed
	var t := track(state, String(cmd.payload.get("id", "")))
	if t.is_empty():
		return Result.fail(&"not_found", "That track doesn't exist any more.")
	var fields := _fields(cmd.payload)
	if not fields.ok:
		return fields
	var after := t.duplicate(true)
	after.merge(fields.value, true)
	var r := TrackMath.range_of(after)
	if r.y <= r.x:
		return Result.fail(&"bad_range", "A track's top must be above its bottom.")
	var v := int(t.get("value", 0))
	if v < r.x or v > r.y:
		return Result.fail(&"out_of_range", "The value (%d) would be outside the new range. Change the value first." % v)
	var specs := StoryUtil.changed_specs(CHANGED, t["id"], t, fields.value)
	return Result.success(specs) if not specs.is_empty() else Result.fail(&"no_change", "Nothing changed.")


## {"id", "to": <Vis rule>, "display"?: exact | label | bar}. Revealing a hidden track shows its label.
static func _handle_reveal(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "reveal tracks")
	if not allowed.ok:
		return allowed
	var t := track(state, String(cmd.payload.get("id", "")))
	if t.is_empty():
		return Result.fail(&"not_found", "That track doesn't exist any more.")
	var hide := bool(cmd.payload.get("hide", false))
	var who: Variant = cmd.payload.get("to", Vis.everyone())
	if not Vis.is_valid(who):
		return Result.fail(&"bad_audience", "Choose who may see the track.")
	var changes := {"vis": Vis.narrow(t.get("vis"), who) if hide else Vis.widen(t.get("vis"), who)}
	if cmd.payload.has("display"):
		var d := StoryUtil.one_of(cmd.payload["display"], TrackMath.DISPLAYS, "display")
		if not d.ok:
			return d
		changes["display"] = d.value
	elif not hide and String(t.get("display", "hidden")) == "hidden":
		changes["display"] = "label"
	var specs := StoryUtil.changed_specs(CHANGED, t["id"], t, changes)
	if specs.is_empty():
		return Result.fail(&"no_change", "They can already see it that way.")
	(specs[0]["payload"] as Dictionary)["reveal"] = not hide
	return Result.success(specs)


static func _handle_delete(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "delete tracks")
	if not allowed.ok:
		return allowed
	var t := track(state, String(cmd.payload.get("id", "")))
	if t.is_empty():
		return Result.fail(&"not_found", "That track doesn't exist any more.")
	var entity := t.duplicate(true)
	entity["title"] = t.get("name", "")
	return Result.success([StoryUtil.deleted_spec(DELETED, t["id"], entity)])


static func _handle_dismiss(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "dismiss alerts")
	if not allowed.ok:
		return allowed
	var id := String(cmd.payload.get("id", ""))
	var specs: Array = []
	for a: Variant in alerts(state):
		var alert: Dictionary = a
		if id == "*" or String(alert.get("id", "")) == id:
			specs.append({"type": ALERT_DISMISSED, "payload": {"alert": alert.duplicate(true)}})
	return Result.success(specs) if not specs.is_empty() else Result.fail(&"not_found", "That alert is already gone.")


## {"a", "b", "a_name"?, "b_name"?, "kind": ally | rival | cooperation, "note"?}. One link per pair: setting
## it again changes the kind.
static func _handle_relate(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "link factions")
	if not allowed.ok:
		return allowed
	var a := String(cmd.payload.get("a", ""))
	var b := String(cmd.payload.get("b", ""))
	if not StoryUtil.is_id(a) or not StoryUtil.is_id(b) or a == b:
		return Result.fail(&"bad_link", "Choose two different factions to link.")
	var kind := StoryUtil.one_of(cmd.payload.get("kind", "ally"), RELATION_KINDS, "link")
	if not kind.ok:
		return kind
	var note := StoryUtil.text(cmd.payload.get("note", ""), 300, "note")
	if not note.ok:
		return note
	var key := relation_id(a, b)
	var existing := StoryUtil.dict_at(state, RELATIONS + "/" + key)
	var names := {"a_name": String(cmd.payload.get("a_name", existing.get("a_name", a))).left(120),
		"b_name": String(cmd.payload.get("b_name", existing.get("b_name", b))).left(120)}
	if a > b:
		names = {"a_name": names["b_name"], "b_name": names["a_name"]}
	if existing.is_empty():
		var lo := a if a < b else b
		var hi := b if a < b else a
		var link := {"id": key, "a": lo, "b": hi, "kind": kind.value, "note": note.value, "vis": Vis.dm_only(), "title": "%s and %s" % [names["a_name"], names["b_name"]]}
		link.merge(names)
		return Result.success([StoryUtil.created_spec(RELATION_CREATED, key, link)])
	var specs := StoryUtil.changed_specs(RELATION_CHANGED, key, existing, {"kind": kind.value, "note": note.value}, String(existing.get("title", key)))
	return Result.success(specs) if not specs.is_empty() else Result.fail(&"no_change", "They're already linked that way.")


static func relation_id(a: String, b: String) -> String:
	return ("rel_%s__%s" % [a, b]) if a < b else ("rel_%s__%s" % [b, a])


static func _handle_reveal_relation(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "reveal links")
	if not allowed.ok:
		return allowed
	var link := StoryUtil.dict_at(state, RELATIONS + "/" + String(cmd.payload.get("id", "")))
	if link.is_empty():
		return Result.fail(&"not_found", "That link doesn't exist any more.")
	var who: Variant = cmd.payload.get("to", Vis.everyone())
	if not Vis.is_valid(who):
		return Result.fail(&"bad_audience", "Choose who may see the link.")
	var hide := bool(cmd.payload.get("hide", false))
	var specs := StoryUtil.changed_specs(RELATION_CHANGED, link["id"], link, {"vis": Vis.narrow(link.get("vis"), who) if hide else Vis.widen(link.get("vis"), who)}, String(link.get("title", "")))
	if specs.is_empty():
		return Result.fail(&"no_change", "They can already see that link.")
	(specs[0]["payload"] as Dictionary)["reveal"] = not hide
	return Result.success(specs)


static func _handle_unrelate(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "remove links")
	if not allowed.ok:
		return allowed
	var link := StoryUtil.dict_at(state, RELATIONS + "/" + String(cmd.payload.get("id", "")))
	if link.is_empty():
		return Result.fail(&"not_found", "That link doesn't exist any more.")
	return Result.success([StoryUtil.deleted_spec(RELATION_DELETED, link["id"], link.duplicate(true))])


# ------------------------------------------------------------------------------------------------ events

static func _reduce_adjusted(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var id := String(e.payload.get("id", ""))
	var tracks: Dictionary = (state.get_or_add("tracks", {}) as Dictionary).get_or_add("tracks", {})
	var t: Variant = tracks.get(id)
	if not (t is Dictionary):
		return PackedStringArray()
	var td: Dictionary = t
	var before := int(td.get("value", 0))
	var after := TrackMath.clamp_value(td, before + int(e.payload.get("by", 0)))
	td["value"] = after
	var history: Array = td.get_or_add("history", [])
	history.append({"seq": e.seq, "at_ms": e.at_ms, "actor": e.actor, "by": after - before, "from": before, "to": after,
		"why": String(e.payload.get("why", "")), "undo": e.is_undo()})
	if history.size() > MAX_HISTORY:
		td["history"] = history.slice(history.size() - MAX_HISTORY)
	return PackedStringArray([TRACKS + "/" + id])


static func _invert_adjusted(e: GameEvent) -> Array:
	var why := String(e.payload.get("why", ""))
	return [{"type": ADJUSTED, "payload": {"id": e.payload.get("id", ""), "name": e.payload.get("name", ""), "by": -int(e.payload.get("by", 0)),
		"why": ("Undo: " + why) if not why.is_empty() else "Undo"}}]


static func _guard_adjusted(state: Dictionary, e: GameEvent) -> Result:
	var t := track(state, String(e.payload.get("id", "")))
	if t.is_empty():
		return Result.fail(&"gone", "the track has been deleted since.")
	var v := int(t.get("value", 0)) + int(e.payload.get("by", 0))
	if v != TrackMath.clamp_value(t, v):
		return Result.fail(&"out_of_range", "%s would go past its range." % t.get("name", "the track"))
	return Result.success()


static func _reduce_alert_raised(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var list: Array = (state.get_or_add("tracks", {}) as Dictionary).get_or_add("alerts", [])
	var alert: Dictionary = (e.payload.get("alert", {}) as Dictionary).duplicate(true)
	alert["seq"] = e.seq
	list.append(alert)
	if list.size() > MAX_ALERTS_SHOWN:
		list.pop_front()
	return PackedStringArray([ALERTS])


static func _reduce_alert_dismissed(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var list: Array = (state.get_or_add("tracks", {}) as Dictionary).get_or_add("alerts", [])
	var id := String((e.payload.get("alert", {}) as Dictionary).get("id", ""))
	for i in range(list.size() - 1, -1, -1):
		if String((list[i] as Dictionary).get("id", "")) == id:
			list.remove_at(i)
	return PackedStringArray([ALERTS])


static func _invert_alert_raised(e: GameEvent) -> Array:
	return [{"type": ALERT_DISMISSED, "payload": e.payload.duplicate(true)}]


static func _invert_alert_dismissed(e: GameEvent) -> Array:
	return [{"type": ALERT_RAISED, "payload": e.payload.duplicate(true)}]


# ------------------------------------------------------------------------------------------------ reading

static func _describe(e: GameEvent) -> String:
	var name := StoryUtil.name_in(e, "name")
	if name.is_empty() or name == String(e.payload.get("id", "")):
		name = StoryUtil.name_in(e)
	match e.type:
		CREATED:
			return "Added the track \"%s\"" % name
		DELETED:
			return "Deleted the track \"%s\"" % name
	if e.payload.has("reveal"):
		return ("Revealed the track \"%s\"" if bool(e.payload["reveal"]) else "Hid the track \"%s\"") % name
	return "Edited the track \"%s\"" % name


static func _describe_adjusted(e: GameEvent) -> String:
	var by := int(e.payload.get("by", 0))
	var why := String(e.payload.get("why", ""))
	var text := "%s %s by %d" % [e.payload.get("name", "A track"), "rose" if by > 0 else "fell", absi(by)]
	return text + (" (%s)" % why if not why.is_empty() else "")


static func _describe_alert(e: GameEvent) -> String:
	var alert: Dictionary = e.payload.get("alert", {})
	return ("Alert: " if e.type == ALERT_RAISED else "Dismissed: ") + String(alert.get("message", ""))


static func _describe_relation(e: GameEvent) -> String:
	var title := StoryUtil.name_in(e)
	match e.type:
		RELATION_CREATED:
			var kind := String((e.payload.get("entity", {}) as Dictionary).get("kind", ""))
			return "Linked %s (%s)" % [title, kind]
		RELATION_DELETED:
			return "Unlinked %s" % title
	if e.payload.has("reveal"):
		return ("Revealed the link between %s" if bool(e.payload["reveal"]) else "Hid the link between %s") % title
	return "Changed the link between %s" % title


## Tracks as `viewer` may see them: only visible ones, and only as much as their display allows (exact
## numbers, a label, or a vague bar). History, notes and alerts never leave the DM.
static func project(state: Dictionary, viewer: Dictionary) -> Dictionary:
	var tracks := all(state)
	var links := relations(state)
	if Vis.is_dm(viewer):
		return {"tracks": tracks.duplicate(true), "relations": links.duplicate(true), "alerts": alerts(state).duplicate(true)}
	var out := {}
	for id: String in tracks:
		var t: Dictionary = tracks[id]
		var display := String(t.get("display", "hidden"))
		if display == "hidden" or not Vis.can_see(t.get("vis"), viewer, state):
			continue
		var shown := {"id": id, "name": t.get("name", ""), "kind": t.get("kind", ""), "display": display, "group": (t.get("group", {}) as Dictionary).duplicate(),
			"attached": {"kind": (t.get("attached", {}) as Dictionary).get("kind", ""), "name": (t.get("attached", {}) as Dictionary).get("name", "")},
			"label": TrackMath.label(t), "order": t.get("order", 0)}
		match display:
			"exact":
				shown["value"] = t.get("value", 0)
				var r := TrackMath.range_of(t)
				shown["min"] = r.x
				shown["max"] = r.y
				shown["states"] = (t.get("states", []) as Array).duplicate()
				shown["bar"] = TrackMath.fraction(t)
			"bar":
				shown["bar"] = TrackMath.vague(t)
				shown.erase("label")
		out[id] = shown
	var shown_links := {}
	for id: String in links:
		var l: Dictionary = links[id]
		if Vis.can_see(l.get("vis"), viewer, state):
			shown_links[id] = {"id": id, "a": l.get("a", ""), "b": l.get("b", ""), "a_name": l.get("a_name", ""), "b_name": l.get("b_name", ""), "kind": l.get("kind", "")}
	return {"tracks": out, "relations": shown_links, "alerts": []}
