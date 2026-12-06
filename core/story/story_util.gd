class_name StoryUtil
extends RefCounted
## Shared plumbing for the Storyteller modules (Phase 9): input checks with plain-English refusals, ids, and
## one undoable event trio for "a collection of things keyed by id" (codex pages, NPCs, handouts, quests,
## notes, tracks, calendar events, custom tables):
##
##   <ns>.created  {"id", "entity"}                       inverse: deleted
##   <ns>.changed  {"id", "name", "set": {path: v}, "was": {...}}  inverse: set and was swapped
##   <ns>.deleted  {"id", "entity"}                       inverse: created
##
## Field paths inside an entity use "/" ("sections/history/vis"); a null value removes the field. Storing
## the old values in the event keeps undo exact even after others have acted.

const ID_CHARS := "abcdefghijklmnopqrstuvwxyz0123456789_-"
const MAX_ID := 48


# ------------------------------------------------------------------------------------------------ checks

static func dm_only(ctx: CommandContext, what: String) -> Result:
	if ctx.is_dm():
		return Result.success()
	return Result.fail(&"dm_only", "Only the DM can %s." % what)


## A string of at most `max_len` characters. Missing is "" unless `required`.
static func text(raw: Variant, max_len: int, field: String, required: bool = false) -> Result:
	if raw == null:
		raw = ""
	if not (raw is String or raw is StringName):
		return Result.fail(&"bad_text", "%s should be text." % field.capitalize())
	var s := String(raw).strip_edges()
	if required and s.strip_edges().is_empty():
		return Result.fail(&"missing", "Give it a %s first." % field)
	if s.length() > max_len:
		return Result.fail(&"too_long", "%s is too long (%d characters; the most is %d)." % [field.capitalize(), s.length(), max_len])
	return Result.success(s)


static func whole(raw: Variant, field: String, lowest: int = -1000000000, highest: int = 1000000000) -> Result:
	var n := 0
	if raw is int:
		n = raw
	elif raw is float and is_finite(raw as float) and (raw as float) == floorf(raw as float) and absf(raw as float) < 1e12:
		n = int(raw as float)
	else:
		return Result.fail(&"not_a_number", "%s should be a whole number." % field.capitalize())
	if n < lowest or n > highest:
		return Result.fail(&"out_of_range", "%s should be between %d and %d." % [field.capitalize(), lowest, highest])
	return Result.success(n)


static func one_of(raw: Variant, allowed: Array, field: String) -> Result:
	var s := String(raw) if (raw is String or raw is StringName) else ""
	if not allowed.has(s):
		return Result.fail(&"bad_choice", "%s should be one of: %s." % [field.capitalize(), ", ".join(PackedStringArray(allowed))])
	return Result.success(s)


## Up to `max_items` trimmed, non-empty strings of at most `max_len` characters.
static func strings(raw: Variant, max_items: int = 64, max_len: int = 200) -> Array:
	var out: Array = []
	if not (raw is Array):
		return out
	for item: Variant in raw:
		if item is String or item is StringName:
			var s := String(item).strip_edges().left(max_len)
			if not s.is_empty() and not out.has(s):
				out.append(s)
		if out.size() >= max_items:
			break
	return out


static func is_id(s: String) -> bool:
	if s.is_empty() or s.length() > MAX_ID:
		return false
	for ch: String in s:
		if not ID_CHARS.contains(ch):
			return false
	return true


## A new id: the payload's own (imports, tests) if it's clean and free, else one made from the command's id,
## which is unique and the same wherever the command is replayed.
static func new_id(prefix: String, cmd: Command, existing: Dictionary, suffix: String = "") -> Result:
	var wanted: Variant = cmd.payload.get("id")
	if wanted is String and not (wanted as String).is_empty():
		var w: String = wanted
		if not is_id(w):
			return Result.fail(&"bad_id", "Ids use lower-case letters, digits, - and _ (at most %d)." % MAX_ID)
		if existing.has(w):
			return Result.fail(&"exists", "Something called \"%s\" already exists." % w)
		return Result.success(w)
	var body := cmd.id.substr(4).to_lower() if cmd.id.begins_with("cmd_") else cmd.id.to_lower()
	var made := (prefix + body + suffix).left(MAX_ID)
	if not is_id(made) or existing.has(made):
		return Result.fail(&"bad_id", "Lantern couldn't make an id for that. Please try again.")
	return Result.success(made)


## A Dictionary read from the state without changing it ({} when missing).
static func dict_at(state: Dictionary, path: String) -> Dictionary:
	var v: Variant = StateStore.read(state, path, {})
	return v if v is Dictionary else {}


static func get_field(entity: Dictionary, path: String) -> Variant:
	return StateStore.read(entity, path, null)


## Sets (or with null, removes) a field inside an entity, making the Dictionaries along the way.
static func set_field(entity: Dictionary, path: String, value: Variant) -> void:
	var keys := path.split("/", false)
	if keys.is_empty():
		return
	var node: Dictionary = entity
	for i in range(keys.size() - 1):
		var next: Variant = node.get(keys[i])
		if not (next is Dictionary):
			if value == null:
				return
			next = {}
			node[keys[i]] = next
		node = next
	if value == null:
		node.erase(keys[keys.size() - 1])
	else:
		node[keys[keys.size() - 1]] = value


# ------------------------------------------------------------------------------------------------ event specs

static func created_spec(type: StringName, id: String, entity: Dictionary) -> Dictionary:
	return {"type": type, "payload": {"id": id, "entity": entity}}


static func deleted_spec(type: StringName, id: String, entity: Dictionary) -> Dictionary:
	return {"type": type, "payload": {"id": id, "entity": entity}}


## One "changed" spec for the fields in `changes` that really differ, or [] when nothing would change.
static func changed_specs(type: StringName, id: String, entity: Dictionary, changes: Dictionary, label: String = "") -> Array:
	var set_map := {}
	var was := {}
	for path: String in changes:
		var now: Variant = get_field(entity, path)
		var want: Variant = changes[path]
		if JsonUtil.stringify(now) == JsonUtil.stringify(want):
			continue
		set_map[path] = want
		was[path] = now
	if set_map.is_empty():
		return []
	var name := label if not label.is_empty() else String(entity.get("title", entity.get("name", id)))
	return [{"type": type, "payload": {"id": id, "name": name, "set": set_map, "was": was}}]


# ------------------------------------------------------------------------------------------------ the event trio

## Registers <created>, <changed>, <deleted> for the collection at `root` ("story/npcs").
static func register_collection(reg: ActionRegistry, created: StringName, changed: StringName, deleted: StringName, root: String, describer: Callable) -> void:
	reg.event(created, reduce_created.bind(root), invert_created.bind(deleted), describer, guard_absent.bind(root))
	reg.event(changed, reduce_changed.bind(root), invert_changed.bind(changed), describer, guard_present.bind(root))
	reg.event(deleted, reduce_deleted.bind(root), invert_deleted.bind(created), describer, guard_present.bind(root))


static func _root(state: Dictionary, root: String) -> Dictionary:
	var node: Dictionary = state
	for key in root.split("/", false):
		node = node.get_or_add(key, {})
	return node


static func reduce_created(state: Dictionary, e: GameEvent, root: String) -> PackedStringArray:
	var id := String(e.payload.get("id", ""))
	var entity: Variant = e.payload.get("entity", {})
	_root(state, root)[id] = (entity as Dictionary).duplicate(true) if entity is Dictionary else {}
	return PackedStringArray([root + "/" + id])


static func reduce_changed(state: Dictionary, e: GameEvent, root: String) -> PackedStringArray:
	var id := String(e.payload.get("id", ""))
	var coll := _root(state, root)
	var entity: Variant = coll.get(id)
	if not (entity is Dictionary):
		return PackedStringArray()
	var set_map: Dictionary = e.payload.get("set", {})
	for path: String in set_map:
		var v: Variant = set_map[path]
		set_field(entity, path, (v as Dictionary).duplicate(true) if v is Dictionary else ((v as Array).duplicate(true) if v is Array else v))
	return PackedStringArray([root + "/" + id])


static func reduce_deleted(state: Dictionary, e: GameEvent, root: String) -> PackedStringArray:
	var id := String(e.payload.get("id", ""))
	_root(state, root).erase(id)
	return PackedStringArray([root + "/" + id])


static func invert_created(e: GameEvent, deleted: StringName) -> Array:
	return [{"type": deleted, "payload": e.payload.duplicate(true)}]


static func invert_deleted(e: GameEvent, created: StringName) -> Array:
	return [{"type": created, "payload": e.payload.duplicate(true)}]


static func invert_changed(e: GameEvent, changed: StringName) -> Array:
	return [{"type": changed, "payload": {"id": e.payload.get("id", ""), "name": e.payload.get("name", ""), "set": e.payload.get("was", {}), "was": e.payload.get("set", {})}}]


static func guard_absent(state: Dictionary, e: GameEvent, root: String) -> Result:
	if StateStore.read(state, root + "/" + String(e.payload.get("id", "")), null) != null:
		return Result.fail(&"exists", "it already exists again.")
	return Result.success()


static func guard_present(state: Dictionary, e: GameEvent, root: String) -> Result:
	if StateStore.read(state, root + "/" + String(e.payload.get("id", "")), null) == null:
		return Result.fail(&"gone", "it has been deleted since.")
	return Result.success()


## The entity an event is about, as it is in the state now (for describers that want its name).
static func name_in(e: GameEvent, key: String = "title") -> String:
	var entity: Variant = e.payload.get("entity")
	if entity is Dictionary:
		return String((entity as Dictionary).get(key, e.payload.get("id", "")))
	var name := String(e.payload.get("name", ""))
	return name if not name.is_empty() else String(e.payload.get("id", ""))
