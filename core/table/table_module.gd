class_name TableModule
extends RefCounted
## The battle-map table as a Lantern module (Phase 7.1): maps, tokens, walls, doors, lights, terrain, pings,
## drawings, markers, notes, templates, fog memory and the DM's "Look here". Shaped like CounterModule:
## handlers validate and return events, reducers are pure, every change has an inverse for undo.
##
## Most things on a map are "items" in a collection (TableData.COLLECTIONS), and share three generic events,
## so every kind of item gets undo, redo and history labels for free:
##   table.item.added   {map, coll, item}            inverse: removed
##   table.item.removed {map, coll, item}            inverse: added
##   table.item.changed {map, coll, id, before, after} (field -> value; null removes a field)  inverse: swap
## Token movement (TokenModule) and walls and doors (WallModule) register their own commands on top.
##
## Wire it in core/modules.gd:  TableModule.register(reg)  and  TableModule.initial(state).

# commands
const MAP_CREATE := &"table.map.create"
const MAP_UPDATE := &"table.map.update"
const MAP_DELETE := &"table.map.delete"
const MAP_ACTIVATE := &"table.map.activate"
const VIEW_ASSIGN := &"table.view.assign"
const SETTINGS_UPDATE := &"table.settings.update"
const PING := &"table.ping"
const DRAWING_CREATE := &"table.drawing.create"
const DRAWING_DELETE := &"table.drawing.delete"
const DRAWING_CLEAR := &"table.drawing.clear"
const MARKER_CREATE := &"table.marker.create"
const MARKER_DELETE := &"table.marker.delete"
const NOTE_CREATE := &"table.note.create"
const NOTE_UPDATE := &"table.note.update"
const NOTE_DELETE := &"table.note.delete"
const TEMPLATE_CREATE := &"table.template.create"
const TEMPLATE_DELETE := &"table.template.delete"
const FOG_REVEAL := &"table.fog.reveal"
const FOG_RESET := &"table.fog.reset"
const LOOK := &"table.look"
const REQUEST_ANSWER := &"table.request.answer"
const REQUEST_WITHDRAW := &"table.request.withdraw"
# events
const MAP_ADDED := &"table.map.added"
const MAP_REMOVED := &"table.map.removed"
const MAP_CHANGED := &"table.map.changed"
const ACTIVE_CHANGED := &"table.active.changed"
const VIEW_CHANGED := &"table.view.changed"
const SETTINGS_CHANGED := &"table.settings.changed"
const ITEM_ADDED := &"table.item.added"
const ITEM_REMOVED := &"table.item.removed"
const ITEM_CHANGED := &"table.item.changed"
const EXPLORED_ADDED := &"table.explored.added"      # the DM revealed fog (undoable)
const EXPLORED_REMOVED := &"table.explored.removed"
const EXPLORED_GREW := &"table.explored.grew"        # players saw more; undoing a move doesn't unsee it
const REQUEST_ADDED := &"table.request.added"
const REQUEST_RESOLVED := &"table.request.resolved"
const LOOK_REQUESTED := &"table.look.requested"

const PATH := "table"
const MAP_FIELDS := ["name", "image", "image_hash", "image_size", "grid", "cols", "rows", "ambient", "environment", "notes_dm"]
const AMBIENTS := ["bright", "dim", "dark"]
const ITEM_LABELS := {"tokens": "token", "walls": "wall", "lights": "light", "terrain": "difficult terrain",
	"drawings": "drawing", "markers": "marker", "notes": "note", "templates": "area template", "pings": "ping", "props": "prop", "fires": "fire", "traps": "trap"}
const ID_PREFIX := {"tokens": "tok_", "walls": "wall_", "lights": "light_", "terrain": "ter_", "drawings": "draw_",
	"markers": "mark_", "notes": "note_", "templates": "tpl_", "pings": "ping_", "props": "prop_", "fires": "fire_", "traps": "trap_"}
const GROWTH_KEEP := 256   # players x maps whose sight explored_growth remembers

static var _growth: Dictionary = {}   # "map/actor" -> {"seen_key", "seen", "known", "fresh"}


static func register(reg: ActionRegistry) -> void:
	reg.command(MAP_CREATE, _handle_map_create)
	reg.command(MAP_UPDATE, _handle_map_update)
	reg.command(MAP_DELETE, _handle_map_delete)
	reg.command(MAP_ACTIVATE, _handle_map_activate)
	reg.command(VIEW_ASSIGN, _handle_view_assign)
	reg.command(SETTINGS_UPDATE, _handle_settings_update)
	reg.command(PING, _handle_ping)
	reg.command(DRAWING_CREATE, _handle_drawing_create)
	reg.command(DRAWING_DELETE, _handle_remove.bind("drawings", &"drawing"))
	reg.command(DRAWING_CLEAR, _handle_drawing_clear)
	reg.command(MARKER_CREATE, _handle_marker_create)
	reg.command(MARKER_DELETE, _handle_remove.bind("markers", &"marker"))
	reg.command(NOTE_CREATE, _handle_note_create)
	reg.command(NOTE_UPDATE, _handle_note_update)
	reg.command(NOTE_DELETE, _handle_remove.bind("notes", &"note"))
	reg.command(TEMPLATE_CREATE, _handle_template_create)
	reg.command(TEMPLATE_DELETE, _handle_remove.bind("templates", &"template"))
	reg.command(FOG_REVEAL, _handle_fog_reveal)
	reg.command(FOG_RESET, _handle_fog_reset)
	reg.command(LOOK, _handle_look)
	reg.command(REQUEST_ANSWER, _handle_request_answer)
	reg.command(REQUEST_WITHDRAW, _handle_request_withdraw)
	reg.event(MAP_ADDED, _reduce_map_added, _invert_map_added, _describe_map, _guard_map_absent)
	reg.event(MAP_REMOVED, _reduce_map_removed, _invert_map_removed, _describe_map, _guard_map_present)
	reg.event(MAP_CHANGED, _reduce_map_changed, _invert_swap, _describe_map, _guard_map_present)
	reg.event(ACTIVE_CHANGED, _reduce_active, _invert_swap, _describe_active)
	reg.event(VIEW_CHANGED, _reduce_view, _invert_swap, _describe_view)
	reg.event(SETTINGS_CHANGED, _reduce_settings, _invert_swap, _describe_settings)
	reg.event(ITEM_ADDED, _reduce_item_added, _invert_item_added, _describe_item, _guard_item_absent)
	reg.event(ITEM_REMOVED, _reduce_item_removed, _invert_item_removed, _describe_item, _guard_item_present)
	reg.event(ITEM_CHANGED, _reduce_item_changed, _invert_swap, _describe_item, _guard_item_present)
	reg.event(EXPLORED_ADDED, _reduce_explored.bind(true), _invert_explored_added, _describe_explored)
	reg.event(EXPLORED_REMOVED, _reduce_explored.bind(false), _invert_explored_removed, _describe_explored)
	reg.event(EXPLORED_GREW, _reduce_explored.bind(true), _invert_nothing, _describe_explored)
	reg.event(REQUEST_ADDED, _reduce_request_added, _invert_request_added, _describe_request)
	reg.event(REQUEST_RESOLVED, _reduce_request_resolved, _invert_request_resolved, _describe_request)
	reg.event(LOOK_REQUESTED, _reduce_look, _invert_nothing, _describe_look)
	TokenModule.register(reg)
	WallModule.register(reg)
	PropModule.register(reg)
	FireModule.register(reg)
	TrapModule.register(reg)


static func initial(state: Dictionary) -> void:
	state[PATH] = {"maps": {}, "active_map": "", "views": {}, "settings": TableData.default_settings(), "requests": {}, "look": {}}


# ------------------------------------------------------------------------------------------------ helpers

## A fresh id: the payload's own (if it's tidy and free) or one derived from the command id, so handlers
## never use the clock or randomness.
static func new_id(coll_or_prefix: String, cmd: Command, n: int, wanted: Variant, taken: Dictionary) -> String:
	var w := String(wanted) if wanted is String or wanted is StringName else ""
	if not w.is_empty() and w.length() <= 48 and RegEx.create_from_string("^[A-Za-z0-9_\\-]+$").search(w) != null and not taken.has(w):
		return w
	var prefix := String(ID_PREFIX.get(coll_or_prefix, coll_or_prefix))
	var base := prefix + cmd.id.trim_prefix("cmd_").to_lower()
	var id := base if n == 0 else "%s_%d" % [base, n]
	while taken.has(id):
		n += 1
		id = "%s_%d" % [base, n]
	return id


static func map_or_fail(state: Dictionary, payload: Dictionary) -> Result:
	var id := String(payload.get("map", ""))
	var m := TableData.map_of(state, id)
	if m.is_empty():
		return Result.fail(&"no_map", "That map isn't on the table any more.")
	return Result.success(m)


static func item_or_fail(map: Dictionary, coll: String, id: String) -> Result:
	var it := TableData.item(map, coll, id)
	if it.is_empty():
		return Result.fail(&"not_found", "That %s isn't on the map any more." % String(ITEM_LABELS.get(coll, "thing")))
	return Result.success(it)


static func text(v: Variant, max_len: int, fallback: String = "") -> String:
	if not (v is String or v is StringName):
		return fallback
	var s := String(v).strip_edges()
	return s.left(max_len) if not s.is_empty() else fallback


static func number(v: Variant, fallback: float, lo: float = -1.0e6, hi: float = 1.0e6) -> float:
	if v is int or v is float:
		var f := float(v)
		if is_finite(f):
			return clampf(f, lo, hi)
	return fallback


## A point given as [x, y] or {"x", "y"}; NAN when missing or broken.
static func point(v: Variant) -> Vector2:
	if v is Array and (v as Array).size() >= 2:
		var a: Array = v
		if (a[0] is int or a[0] is float) and (a[1] is int or a[1] is float):
			var p := Vector2(float(a[0]), float(a[1]))
			return p if is_finite(p.x) and is_finite(p.y) else Vector2(NAN, NAN)
	if v is Dictionary:
		return point([(v as Dictionary).get("x"), (v as Dictionary).get("y")])
	return Vector2(NAN, NAN)


static func on_map(map: Dictionary, p: Vector2, margin: float = 0.0) -> bool:
	return is_finite(p.x) and is_finite(p.y) and TableGrid.bounds(map).grow(margin + 1e-4).has_point(p)


static func added(map_id: String, coll: String, item: Dictionary) -> Dictionary:
	return {"type": ITEM_ADDED, "payload": {"map": map_id, "coll": coll, "item": item}}


static func removed(map_id: String, coll: String, item: Dictionary) -> Dictionary:
	return {"type": ITEM_REMOVED, "payload": {"map": map_id, "coll": coll, "item": item}}


## An item.changed spec for the fields in `after` that differ; {} when nothing would change.
static func changed(map_id: String, coll: String, item: Dictionary, after: Dictionary) -> Dictionary:
	var before := {}
	var real_after := {}
	for k: String in after:
		var old: Variant = item.get(k, null)
		if JsonUtil.stringify(old) != JsonUtil.stringify(after[k]):
			before[k] = old
			real_after[k] = after[k]
	if real_after.is_empty():
		return {}
	return {"type": ITEM_CHANGED, "payload": {"map": map_id, "coll": coll, "id": String(item.get("id", "")), "before": before, "after": real_after}}


static func _table(state: Dictionary) -> Dictionary:
	var t: Variant = state.get(PATH, null)
	if not (t is Dictionary):
		initial(state)
	return state[PATH]


static func _map_mut(state: Dictionary, id: String) -> Dictionary:
	var maps: Dictionary = _table(state).get_or_add("maps", {})
	return maps.get(id, {})


static func _patch(target: Dictionary, after: Dictionary) -> void:
	for k: String in after:
		var v: Variant = after[k]
		if v == null:
			target.erase(k)
		elif v is Dictionary:
			target[k] = (v as Dictionary).duplicate(true)
		elif v is Array:
			target[k] = (v as Array).duplicate(true)
		else:
			target[k] = v


static func _sanitize_map(p: Dictionary, id: String) -> Dictionary:
	var grid := TableGrid.default_grid()
	if p.get("grid") is Dictionary:
		grid.merge(p["grid"], true)
	grid["type"] = TableGrid.type_of(grid)
	grid["cell_px"] = TableGrid.cell_px(grid)
	grid["feet"] = TableGrid.feet_per_cell(grid)
	grid["diagonal"] = TableGrid.diagonal_rule(grid)
	var off := TableGrid.offset_px(grid)
	grid["offset_px"] = [off.x, off.y]
	var m := {"id": id, "name": text(p.get("name"), TableData.limit("name", 64), "New map"), "image": text(p.get("image"), 512),
		"grid": grid, "cols": int(number(p.get("cols"), 20, 1, 400)), "rows": int(number(p.get("rows"), 20, 1, 400)),
		"ambient": String(p.get("ambient", "bright")) if String(p.get("ambient", "bright")) in AMBIENTS else "bright",
		"environment": text(p.get("environment"), 64, "dungeon_torchlight"), "explored": {}}
	# the image as shared between PCs: the sha256 of its bytes (the net layer sends it by hash); "image" stays
	# the DM's own copy, used where it exists
	var img_hash := text(p.get("image_hash"), 64).to_lower()
	m["image_hash"] = img_hash if is_sha256(img_hash) else ""
	var size_v: Variant = p.get("image_size", [])
	if size_v is Array and (size_v as Array).size() == 2:
		m["image_size"] = [number((size_v as Array)[0], 0, 0, 65536), number((size_v as Array)[1], 0, 0, 65536)]
	for coll: String in TableData.COLLECTIONS:
		m[coll] = {}
	return m


## True for a sha256 written as 64 lower-case hex digits (how map images are named between PCs).
static func is_sha256(text: String) -> bool:
	if text.length() != 64:
		return false
	for ch: String in text:
		if not ((ch >= "0" and ch <= "9") or (ch >= "a" and ch <= "f")):
			return false
	return true


# ------------------------------------------------------------------------------------------------ maps

static func _handle_map_create(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := TablePermissions.check(state, ctx, &"map.create")
	if not ok.ok:
		return ok
	var id := new_id("map_", cmd, 0, cmd.payload.get("id"), TableData.maps(state))
	var m := _sanitize_map(cmd.payload, id)
	var specs: Array = [{"type": MAP_ADDED, "payload": {"map": m}}]
	var active := String(TableData.root(state).get("active_map", ""))
	if active.is_empty() or bool(cmd.payload.get("activate", false)):
		specs.append({"type": ACTIVE_CHANGED, "payload": {"before": active, "after": id}})
	return Result.success(specs)


static func _handle_map_update(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := TablePermissions.check(state, ctx, &"map.update")
	if not ok.ok:
		return ok
	var found := map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var patch: Dictionary = cmd.payload.get("patch", {}) if cmd.payload.get("patch", {}) is Dictionary else {}
	var merged := m.duplicate(true)
	for k: String in patch:
		if k in MAP_FIELDS:
			merged[k] = patch[k]
	var clean := _sanitize_map(merged, String(m["id"]))
	var before := {}
	var after := {}
	for k: String in patch:
		if k in MAP_FIELDS and JsonUtil.stringify(m.get(k)) != JsonUtil.stringify(clean.get(k)):
			before[k] = m.get(k)
			after[k] = clean.get(k)
	if after.is_empty():
		return Result.fail(&"no_change", "Nothing about the map would change.")
	return Result.success([{"type": MAP_CHANGED, "payload": {"id": String(m["id"]), "before": before, "after": after}}])


static func _handle_map_delete(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := TablePermissions.check(state, ctx, &"map.delete")
	if not ok.ok:
		return ok
	var found := map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var specs: Array = []
	var t := TableData.root(state)
	if String(t.get("active_map", "")) == String(m["id"]):
		specs.append({"type": ACTIVE_CHANGED, "payload": {"before": String(m["id"]), "after": ""}})
	var views: Dictionary = t.get("views", {})
	for actor: String in views:
		if String(views[actor]) == String(m["id"]):
			specs.append({"type": VIEW_CHANGED, "payload": {"actor": actor, "before": String(m["id"]), "after": ""}})
	specs.append({"type": MAP_REMOVED, "payload": {"map": m.duplicate(true)}})
	return Result.success(specs)


static func _handle_map_activate(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := TablePermissions.check(state, ctx, &"map.activate")
	if not ok.ok:
		return ok
	var found := map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var before := String(TableData.root(state).get("active_map", ""))
	var id := String(cmd.payload["map"])
	if before == id:
		return Result.fail(&"no_change", "Everyone is already on that map.")
	return Result.success([{"type": ACTIVE_CHANGED, "payload": {"before": before, "after": id}}])


## Splits the party: shows `actor` a different map ("" puts them back on the DM's active map).
static func _handle_view_assign(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := TablePermissions.check(state, ctx, &"view.assign")
	if not ok.ok:
		return ok
	var actor := text(cmd.payload.get("actor"), 64)
	if actor.is_empty():
		return Result.fail(&"no_actor", "Pick who to move to another map.")
	var target := String(cmd.payload.get("map", ""))
	if not target.is_empty() and TableData.map_of(state, target).is_empty():
		return Result.fail(&"no_map", "That map isn't on the table any more.")
	var before := String((TableData.root(state).get("views", {}) as Dictionary).get(actor, ""))
	if before == target:
		return Result.fail(&"no_change", "They're already looking at that map.")
	return Result.success([{"type": VIEW_CHANGED, "payload": {"actor": actor, "before": before, "after": target}}])


static func _handle_settings_update(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := TablePermissions.check(state, ctx, &"settings.update")
	if not ok.ok:
		return ok
	var patch: Dictionary = cmd.payload.get("patch", {}) if cmd.payload.get("patch", {}) is Dictionary else {}
	var current := TableData.settings(state)
	var defaults := TableData.default_settings()
	var before := {}
	var after := {}
	for k: String in patch:
		if not defaults.has(k):
			return Result.fail(&"unknown_setting", "There's no table setting called \"%s\"." % k)
		if typeof(patch[k]) != typeof(defaults[k]) and not (defaults[k] is int and patch[k] is float):
			return Result.fail(&"bad_setting", "\"%s\" needs a %s." % [k, "yes/no" if defaults[k] is bool else "number"])
		if patch[k] != current.get(k):
			before[k] = current.get(k)
			after[k] = patch[k]
	if after.is_empty():
		return Result.fail(&"no_change", "Those settings are already set that way.")
	return Result.success([{"type": SETTINGS_CHANGED, "payload": {"before": before, "after": after}}])


# ------------------------------------------------------------------------------------------------ annotations

static func _handle_ping(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := TablePermissions.check(state, ctx, &"ping")
	if not ok.ok:
		return ok
	var found := map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var p := point(cmd.payload.get("at", [cmd.payload.get("x"), cmd.payload.get("y")]))
	if not on_map(m, p, 0.5):
		return Result.fail(&"off_map", "Ping somewhere on the map.")
	var pings := TableData.items(m, "pings")
	var id := new_id("pings", cmd, 0, null, pings)
	var item := {"id": id, "x": p.x, "y": p.y, "by": ctx.actor, "at_ms": ctx.now_ms, "color": text(cmd.payload.get("color"), 16)}
	var specs: Array = [added(String(m["id"]), "pings", item)]
	var keep := int(TableData.setting(state, "max_pings_kept", 8))
	if pings.size() >= keep:
		var order := pings.values()
		order.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.get("at_ms", 0)) < int(b.get("at_ms", 0)) or (int(a.get("at_ms", 0)) == int(b.get("at_ms", 0)) and String(a.get("id")) < String(b.get("id"))))
		for i in pings.size() - keep + 1:
			var oldest: Dictionary = order[i]
			specs.append(removed(String(m["id"]), "pings", oldest))
	return Result.success(specs)


static func _handle_drawing_create(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := TablePermissions.check(state, ctx, &"drawing.add")
	if not ok.ok:
		return ok
	var found := map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var pts: Array = []
	var raw: Variant = cmd.payload.get("points", [])
	if not (raw is Array) or (raw as Array).size() < 2 or (raw as Array).size() > TableData.limit("drawing_points", 512):
		return Result.fail(&"bad_drawing", "A drawing needs between 2 and %d points." % TableData.limit("drawing_points", 512))
	for v: Variant in raw:
		var p := point(v)
		if not on_map(m, p, 2.0):
			return Result.fail(&"off_map", "Keep drawings on the map.")
		pts.append([snappedf(p.x, 0.001), snappedf(p.y, 0.001)])
	var permanent := bool(cmd.payload.get("permanent", ctx.is_dm()))
	var item := {"id": new_id("drawings", cmd, 0, cmd.payload.get("id"), TableData.items(m, "drawings")), "points": pts,
		"color": text(cmd.payload.get("color"), 16, "e3ac5c"), "width": number(cmd.payload.get("width"), 0.08, 0.01, 1.0),
		"permanent": permanent, "by": ctx.actor, "at_ms": ctx.now_ms}
	return Result.success([added(String(m["id"]), "drawings", item)])


## Removes every temporary drawing (or, with "all": true and as the DM, every drawing).
static func _handle_drawing_clear(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var found := map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var everything := bool(cmd.payload.get("all", false)) and ctx.is_dm()
	var specs: Array = []
	var drawings := TableData.items(m, "drawings")
	var ids := drawings.keys()
	ids.sort()
	for id: Variant in ids:
		var d: Dictionary = drawings[id]
		var mine := String(d.get("by", "")) == ctx.actor
		if (everything or not bool(d.get("permanent", false))) and (ctx.is_dm() or mine):
			specs.append(removed(String(m["id"]), "drawings", d))
	if specs.is_empty():
		return Result.fail(&"no_change", "There are no drawings to clear.")
	return Result.success(specs)


static func _handle_marker_create(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := TablePermissions.check(state, ctx, &"marker.add")
	if not ok.ok:
		return ok
	var found := map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var p := point(cmd.payload.get("at"))
	if not on_map(m, p):
		return Result.fail(&"off_map", "Put the marker on the map.")
	var item := {"id": new_id("markers", cmd, 0, cmd.payload.get("id"), TableData.items(m, "markers")), "x": p.x, "y": p.y,
		"icon": text(cmd.payload.get("icon"), 32, "pin"), "color": text(cmd.payload.get("color"), 16, "e3ac5c"),
		"label": text(cmd.payload.get("label"), TableData.limit("name", 64)), "by": ctx.actor, "dm_only": bool(cmd.payload.get("dm_only", false)) and ctx.is_dm()}
	return Result.success([added(String(m["id"]), "markers", item)])


static func _handle_note_create(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := TablePermissions.check(state, ctx, &"note.add")
	if not ok.ok:
		return ok
	var found := map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var p := point(cmd.payload.get("at"))
	if not on_map(m, p):
		return Result.fail(&"off_map", "Stick the note on the map.")
	var body := text(cmd.payload.get("text"), TableData.limit("text", 2000))
	if body.is_empty():
		return Result.fail(&"empty_note", "Write something on the note first.")
	var item := {"id": new_id("notes", cmd, 0, cmd.payload.get("id"), TableData.items(m, "notes")), "x": p.x, "y": p.y, "text": body,
		"color": text(cmd.payload.get("color"), 16, "f2d98a"), "by": ctx.actor, "dm_only": bool(cmd.payload.get("dm_only", false)) and ctx.is_dm()}
	return Result.success([added(String(m["id"]), "notes", item)])


static func _handle_note_update(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var found := map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var it := item_or_fail(m, "notes", String(cmd.payload.get("id", "")))
	if not it.ok:
		return it
	var note: Dictionary = it.value
	var ok := TablePermissions.check(state, ctx, &"note.remove_own", note)
	if not ok.ok:
		return ok
	var body := text(cmd.payload.get("text"), TableData.limit("text", 2000))
	if body.is_empty():
		return Result.fail(&"empty_note", "A note can't be empty. Remove it instead.")
	var spec := changed(String(m["id"]), "notes", note, {"text": body})
	return Result.success([spec]) if not spec.is_empty() else Result.fail(&"no_change", "The note already says that.")


static func _handle_template_create(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := TablePermissions.check(state, ctx, &"template.add")
	if not ok.ok:
		return ok
	var found := map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var raw: Dictionary = cmd.payload.get("template", {}) if cmd.payload.get("template", {}) is Dictionary else {}
	var valid := AreaTemplate.valid(raw)
	if not valid.ok:
		return valid
	var p := Vector2(number(raw.get("x"), NAN), number(raw.get("y"), NAN))
	if not on_map(m, p, 1.0):
		return Result.fail(&"off_map", "Place the area on the map.")
	var item := {"id": new_id("templates", cmd, 0, cmd.payload.get("id"), TableData.items(m, "templates")), "shape": String(raw["shape"]),
		"x": p.x, "y": p.y, "dir": number(raw.get("dir"), 0.0, -720.0, 720.0), "size": number(raw.get("size"), 5.0, 1.0, 5280.0),
		"width": number(raw.get("width"), 5.0, 1.0, 1000.0), "height": number(raw.get("height"), number(raw.get("size"), 5.0), 1.0, 5280.0),
		"elevation": number(raw.get("elevation"), 0.0), "color": text(raw.get("color"), 16, "e2735f"), "by": ctx.actor}
	item["targets"] = AreaTemplate.affected(m, item)
	return Result.success([added(String(m["id"]), "templates", item)])


## Removes a drawing, marker, note or template. Players may remove what they added themselves.
static func _handle_remove(state: Dictionary, cmd: Command, ctx: CommandContext, coll: String, what: StringName) -> Result:
	var found := map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var it := item_or_fail(m, coll, String(cmd.payload.get("id", "")))
	if not it.ok:
		return it
	var ok := TablePermissions.check(state, ctx, StringName(String(what) + ".remove_own"), it.value)
	if not ok.ok:
		return ok
	return Result.success([removed(String(m["id"]), coll, it.value)])


# ------------------------------------------------------------------------------------------------ fog

## The DM reveals part of the fog: a polygon (cells) for one player ("actor") or every player ("").
static func _handle_fog_reveal(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := TablePermissions.check(state, ctx, &"fog.reveal")
	if not ok.ok:
		return ok
	var found := map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var poly := PackedVector2Array()
	var raw: Variant = cmd.payload.get("poly", [])
	if raw is Array:
		for v: Variant in raw:
			var p := point(v)
			if is_finite(p.x):
				poly.append(p)
	if poly.size() < 3:
		return Result.fail(&"bad_area", "Drag out an area to reveal.")
	var bounds := TableGrid.bounds(m)
	var spc := ExploredMemory.spc()
	var d := ExploredMemory.dims(bounds, spc)
	var area := ExploredMemory.empty_mask(d)
	ExploredMemory.fill_polygon(area, d, bounds, spc, poly)
	return _explored_specs(m, area, String(cmd.payload.get("actor", "")), EXPLORED_ADDED, true)


static func _handle_fog_reset(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := TablePermissions.check(state, ctx, &"fog.reset")
	if not ok.ok:
		return ok
	var found := map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var d := ExploredMemory.dims(TableGrid.bounds(m), ExploredMemory.spc())
	var all := ExploredMemory.empty_mask(d)
	all.fill(1)
	return _explored_specs(m, all, String(cmd.payload.get("actor", "")), EXPLORED_REMOVED, false)


static func _explored_specs(m: Dictionary, area: PackedByteArray, only: String, type: StringName, adding: bool) -> Result:
	var explored: Dictionary = m.get("explored", {})
	var actors: Array[String] = TableData.players_on(m)
	for a: String in explored:
		if not (a in actors):
			actors.append(a)
	if not only.is_empty():
		actors = [only]
	actors.sort()
	var specs: Array = []
	for a in actors:
		var known := ExploredMemory.decode(String(explored.get(a, "")), area.size())
		var samples: Array[int] = []
		for i in area.size():
			if area[i] != 0 and (known[i] == 0) == adding:
				samples.append(i)
		if not samples.is_empty():
			specs.append({"type": type, "payload": {"map": String(m["id"]), "actor": a, "samples": samples, "count": area.size()}})
	if specs.is_empty():
		return Result.fail(&"no_change", "Nothing there would change.")
	return Result.success(specs)


## What each player on `map` now sees that they hadn't explored yet, as explored.grew specs. Handlers pass
## the map as it will be after their change (their own copy), so moves and doors reveal what they open up.
static func explored_growth(state: Dictionary, map: Dictionary) -> Array:
	var specs: Array = []
	var explored: Dictionary = map.get("explored", {})
	var toks := TableData.items(map, "tokens")
	var per_cell := ExploredMemory.spc()
	var env := ""
	for actor in TableData.players_on(map):
		var eyes: Array[Dictionary] = []
		for id in VisionQuery.viewers(state, map, actor):
			eyes.append(toks[id])
		if eyes.is_empty():
			continue
		if env.is_empty():
			env = VisionQuery.env_key(map, VisionQuery.light_sources(map), per_cell)
		# What a player sees only changes when the room or one of their own eyes does, so another player's
		# mini walking about costs nothing here; the answer is remembered per player (pure: same inputs,
		# same samples).
		var seen_key := "%s|%d" % [env, hash(eyes)]
		var known_text := String(explored.get(actor, ""))
		var ck := String(map.get("id", "")) + "/" + actor
		var c: Dictionary = _growth.get(ck, {})
		var seen: PackedByteArray
		if String(c.get("seen_key", "")) == seen_key:
			seen = c["seen"]
		else:
			seen = VisionQuery.seen_mask(map, eyes, per_cell)
			c = {"seen_key": seen_key, "seen": seen}
		var fresh: Array[int] = []
		if c.has("known") and int(c["known"]) == known_text.hash():
			fresh = c["fresh"]
		else:
			fresh = ExploredMemory.new_samples(seen, ExploredMemory.decode(known_text, seen.size()))
			c["known"] = known_text.hash()
			c["fresh"] = fresh
		if _growth.size() >= GROWTH_KEEP and not _growth.has(ck):
			_growth.clear()
		_growth[ck] = c
		if not fresh.is_empty():
			specs.append({"type": EXPLORED_GREW, "payload": {"map": String(map["id"]), "actor": actor, "samples": fresh.duplicate(), "count": seen.size()}})
	return specs


# ------------------------------------------------------------------------------------------------ look here, requests

## The DM's "Look here": everyone's camera glides to a spot (players can opt out in their settings).
static func _handle_look(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := TablePermissions.check(state, ctx, &"look")
	if not ok.ok:
		return ok
	var found := map_or_fail(state, cmd.payload)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var p := point(cmd.payload.get("at"))
	if not on_map(m, p, 1.0):
		return Result.fail(&"off_map", "Pick a spot on the map.")
	return Result.success([{"type": LOOK_REQUESTED, "payload": {"map": String(m["id"]), "x": p.x, "y": p.y,
		"zoom": number(cmd.payload.get("zoom"), 0.0, 0.0, 200.0), "by": ctx.actor, "at_ms": ctx.now_ms}}])


static func _handle_request_answer(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := TablePermissions.check(state, ctx, &"request.answer")
	if not ok.ok:
		return ok
	var req: Dictionary = (TableData.root(state).get("requests", {}) as Dictionary).get(String(cmd.payload.get("id", "")), {})
	if req.is_empty():
		return Result.fail(&"not_found", "That request was already answered or withdrawn.")
	var allow := bool(cmd.payload.get("allow", false))
	var specs: Array = [{"type": REQUEST_RESOLVED, "payload": {"request": req, "allowed": allow}}]
	if not allow:
		return Result.success(specs)
	var follow := Result.success([])
	match String(req.get("kind", "")):
		"move":
			follow = TokenModule.approved_move(state, req)
		"door":
			follow = WallModule.approved_door(state, req)
	if not follow.ok:
		return follow
	specs.append_array(follow.value)
	return Result.success(specs)


static func _handle_request_withdraw(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var req: Dictionary = (TableData.root(state).get("requests", {}) as Dictionary).get(String(cmd.payload.get("id", "")), {})
	if req.is_empty():
		return Result.fail(&"not_found", "That request was already answered.")
	var ok := TablePermissions.check(state, ctx, &"request.withdraw", req)
	if not ok.ok:
		return ok
	return Result.success([{"type": REQUEST_RESOLVED, "payload": {"request": req, "allowed": false, "withdrawn": true}}])


# ------------------------------------------------------------------------------------------------ reducers

static func _reduce_map_added(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var m: Dictionary = e.payload.get("map", {})
	var maps: Dictionary = _table(state).get_or_add("maps", {})
	maps[String(m.get("id", ""))] = m.duplicate(true)
	return PackedStringArray(["table/maps"])


static func _reduce_map_removed(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var m: Dictionary = e.payload.get("map", {})
	var maps: Dictionary = _table(state).get_or_add("maps", {})
	maps.erase(String(m.get("id", "")))
	return PackedStringArray(["table/maps"])


static func _reduce_map_changed(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var id := String(e.payload.get("id", ""))
	var m := _map_mut(state, id)
	if m.is_empty():
		return PackedStringArray()
	_patch(m, e.payload.get("after", {}))
	return PackedStringArray(["table/maps/" + id])


static func _reduce_active(state: Dictionary, e: GameEvent) -> PackedStringArray:
	_table(state)["active_map"] = String(e.payload.get("after", ""))
	return PackedStringArray(["table/active_map"])


static func _reduce_view(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var views: Dictionary = _table(state).get_or_add("views", {})
	var after := String(e.payload.get("after", ""))
	var actor := String(e.payload.get("actor", ""))
	if after.is_empty():
		views.erase(actor)
	else:
		views[actor] = after
	return PackedStringArray(["table/views"])


static func _reduce_settings(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var s: Dictionary = _table(state).get_or_add("settings", {})
	_patch(s, e.payload.get("after", {}))
	return PackedStringArray(["table/settings"])


static func _reduce_item_added(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var map_id := String(e.payload.get("map", ""))
	var m := _map_mut(state, map_id)
	if m.is_empty():
		return PackedStringArray()
	var coll := String(e.payload.get("coll", ""))
	var it: Dictionary = e.payload.get("item", {})
	(m.get_or_add(coll, {}) as Dictionary)[String(it.get("id", ""))] = it.duplicate(true)
	return PackedStringArray(["table/maps/%s/%s" % [map_id, coll]])


static func _reduce_item_removed(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var map_id := String(e.payload.get("map", ""))
	var m := _map_mut(state, map_id)
	if m.is_empty():
		return PackedStringArray()
	var coll := String(e.payload.get("coll", ""))
	var it: Dictionary = e.payload.get("item", {})
	(m.get_or_add(coll, {}) as Dictionary).erase(String(it.get("id", "")))
	return PackedStringArray(["table/maps/%s/%s" % [map_id, coll]])


static func _reduce_item_changed(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var map_id := String(e.payload.get("map", ""))
	var coll := String(e.payload.get("coll", ""))
	var it: Dictionary = TableData.item(_map_mut(state, map_id), coll, String(e.payload.get("id", "")))
	if it.is_empty():
		return PackedStringArray()
	_patch(it, e.payload.get("after", {}))
	return PackedStringArray(["table/maps/%s/%s" % [map_id, coll]])


static func _reduce_explored(state: Dictionary, e: GameEvent, on: bool) -> PackedStringArray:
	var map_id := String(e.payload.get("map", ""))
	var m := _map_mut(state, map_id)
	if m.is_empty():
		return PackedStringArray()
	var explored: Dictionary = m.get_or_add("explored", {})
	var actor := String(e.payload.get("actor", ""))
	explored[actor] = ExploredMemory.apply(String(explored.get(actor, "")), int(e.payload.get("count", 0)), e.payload.get("samples", []), on)
	return PackedStringArray(["table/maps/%s/explored" % map_id])


static func _reduce_request_added(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var req: Dictionary = e.payload.get("request", {})
	(_table(state).get_or_add("requests", {}) as Dictionary)[String(req.get("id", ""))] = req.duplicate(true)
	return PackedStringArray(["table/requests"])


static func _reduce_request_resolved(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var req: Dictionary = e.payload.get("request", {})
	(_table(state).get_or_add("requests", {}) as Dictionary).erase(String(req.get("id", "")))
	return PackedStringArray(["table/requests"])


static func _reduce_look(state: Dictionary, e: GameEvent) -> PackedStringArray:
	_table(state)["look"] = e.payload.duplicate(true)
	return PackedStringArray(["table/look"])


# ------------------------------------------------------------------------------------------------ inverses, guards

static func _invert_map_added(e: GameEvent) -> Array:
	return [{"type": MAP_REMOVED, "payload": e.payload.duplicate(true)}]


static func _invert_map_removed(e: GameEvent) -> Array:
	return [{"type": MAP_ADDED, "payload": e.payload.duplicate(true)}]


static func _invert_item_added(e: GameEvent) -> Array:
	return [{"type": ITEM_REMOVED, "payload": e.payload.duplicate(true)}]


static func _invert_item_removed(e: GameEvent) -> Array:
	return [{"type": ITEM_ADDED, "payload": e.payload.duplicate(true)}]


## For events shaped {before, after}: undo swaps them.
static func _invert_swap(e: GameEvent) -> Array:
	var p := e.payload.duplicate(true)
	p["before"] = e.payload.get("after")
	p["after"] = e.payload.get("before")
	return [{"type": e.type, "payload": p}]


static func _invert_explored_added(e: GameEvent) -> Array:
	return [{"type": EXPLORED_REMOVED, "payload": e.payload.duplicate(true)}]


static func _invert_explored_removed(e: GameEvent) -> Array:
	return [{"type": EXPLORED_ADDED, "payload": e.payload.duplicate(true)}]


static func _invert_request_added(e: GameEvent) -> Array:
	return [{"type": REQUEST_RESOLVED, "payload": {"request": e.payload.get("request", {}), "allowed": false, "withdrawn": true}}]


static func _invert_request_resolved(e: GameEvent) -> Array:
	return [{"type": REQUEST_ADDED, "payload": {"request": e.payload.get("request", {})}}]


## Undoing these leaves no trace (what a player saw stays seen; a "Look here" can't be taken back).
static func _invert_nothing(_e: GameEvent) -> Array:
	return []


static func _guard_map_absent(state: Dictionary, e: GameEvent) -> Result:
	var id := String((e.payload.get("map", {}) as Dictionary).get("id", ""))
	return Result.fail(&"exists", "that map is already back.") if TableData.maps(state).has(id) else Result.success()


static func _guard_map_present(state: Dictionary, e: GameEvent) -> Result:
	var id := String(e.payload.get("id", (e.payload.get("map", {}) as Dictionary).get("id", "") if e.payload.get("map") is Dictionary else ""))
	return Result.success() if TableData.maps(state).has(id) else Result.fail(&"gone", "that map has been removed since.")


static func _guard_item_absent(state: Dictionary, e: GameEvent) -> Result:
	var m := TableData.map_of(state, String(e.payload.get("map", "")))
	if m.is_empty():
		return Result.fail(&"gone", "its map has been removed since.")
	var id := String((e.payload.get("item", {}) as Dictionary).get("id", ""))
	return Result.fail(&"exists", "it's already there.") if TableData.items(m, String(e.payload.get("coll", ""))).has(id) else Result.success()


static func _guard_item_present(state: Dictionary, e: GameEvent) -> Result:
	var m := TableData.map_of(state, String(e.payload.get("map", "")))
	var id := String(e.payload.get("id", (e.payload.get("item", {}) as Dictionary).get("id", "") if e.payload.get("item") is Dictionary else ""))
	if m.is_empty() or not TableData.items(m, String(e.payload.get("coll", ""))).has(id):
		return Result.fail(&"gone", "it has been removed since.")
	return Result.success()


# ------------------------------------------------------------------------------------------------ describers

static func _describe_map(e: GameEvent) -> String:
	var m: Dictionary = e.payload.get("map", {}) if e.payload.get("map") is Dictionary else {}
	match e.type:
		MAP_ADDED:
			return "Added the map \"%s\"" % String(m.get("name", "map"))
		MAP_REMOVED:
			return "Removed the map \"%s\"" % String(m.get("name", "map"))
	var after: Dictionary = e.payload.get("after", {})
	if after.has("grid"):
		return "Aligned the map's grid"
	if after.has("ambient"):
		return "Set the map's light to %s" % String(after["ambient"])
	return "Changed the map"


static func _describe_active(e: GameEvent) -> String:
	return "Showed everyone a different map" if not String(e.payload.get("after", "")).is_empty() else "Cleared the active map"


static func _describe_view(e: GameEvent) -> String:
	return "Moved a player to another map" if not String(e.payload.get("after", "")).is_empty() else "Brought a player back to the main map"


static func _describe_settings(e: GameEvent) -> String:
	var keys: Array = (e.payload.get("after", {}) as Dictionary).keys()
	return "Changed the table rules (%s)" % ", ".join(PackedStringArray(keys))


static func _describe_item(e: GameEvent) -> String:
	var coll := String(e.payload.get("coll", ""))
	var what := String(ITEM_LABELS.get(coll, "thing"))
	var it: Dictionary = e.payload.get("item", {}) if e.payload.get("item") is Dictionary else {}
	var name := String(it.get("name", ""))
	match e.type:
		ITEM_ADDED:
			if coll == "pings":
				return "Pinged the map"
			return "Added %s" % (name if not name.is_empty() else "a " + what)
		ITEM_REMOVED:
			return "Removed %s" % (name if not name.is_empty() else "a " + what)
	var after: Dictionary = e.payload.get("after", {})
	if after.has("door"):
		var d: Dictionary = after["door"] if after["door"] is Dictionary else {}
		var b: Dictionary = (e.payload.get("before", {}) as Dictionary).get("door", {}) if (e.payload.get("before", {}) as Dictionary).get("door") is Dictionary else {}
		if bool(d.get("locked", false)) != bool(b.get("locked", false)):
			return "Locked a door" if bool(d.get("locked", false)) else "Unlocked a door"
		return "Opened a door" if bool(d.get("open", false)) else "Closed a door"
	if after.has("revealed_to"):
		return "Revealed a secret door"
	if after.has("conditions"):
		return "Changed conditions"
	return "Changed a %s" % what


static func _describe_explored(e: GameEvent) -> String:
	match e.type:
		EXPLORED_ADDED:
			return "Revealed part of the map"
		EXPLORED_REMOVED:
			return "Hid part of the map again"
	return "Explored more of the map"


static func _describe_request(e: GameEvent) -> String:
	var req: Dictionary = e.payload.get("request", {})
	var kind := String(req.get("kind", ""))
	if e.type == REQUEST_ADDED:
		return "Asked the DM to open a door" if kind == "door" else "Asked the DM to approve a move"
	if bool(e.payload.get("withdrawn", false)):
		return "Withdrew a request"
	return ("Approved a %s" if bool(e.payload.get("allowed", false)) else "Declined a %s") % ("door request" if kind == "door" else "move")


static func _describe_look(_e: GameEvent) -> String:
	return "Asked everyone to look here"
