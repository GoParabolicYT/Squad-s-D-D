class_name ModelPrefetchModule
extends RefCounted
## The models every player's PC fetches in the background (ModelShare): a public list of sealed files.
##
##   Modules.registry():      ModelPrefetchModule.register(reg)
##   Modules.initial_state(): ModelPrefetchModule.initial(state)
##   The DM's seat:           request(ModelPrefetchModule.SET, {"models": ["asset://<sha256>", ...]})
##
## state["prefetch"] = {"models": ["asset://<sha256>", ...]}, first ones fetched first. The list only names
## sealed files (ModelSeal): no names, no paths, nothing a player can open without a visible token's key, so
## it's the same for everyone. AssetClient fetches every "asset://" its replica names, so listing a file
## here is all it takes; the DM's PC sends it at the asset transfer's throttled pace.

const ROOT := "prefetch"
const SET := &"prefetch.models.set"
const CHANGED := &"prefetch.models.changed"
const MAX_MODELS := 256
## Housekeeping, not a table action: Undo and Redo step over it.
const AMBIENT: Array[StringName] = [CHANGED]
## The list is public, and so are its events (the spoiler firewall, core/net/visibility.gd, asks).
const EVENTS_CARRY_VIS := true


static func register(reg: ActionRegistry) -> void:
	reg.command(SET, _handle_set)
	reg.event(CHANGED, _reduce, _invert, _describe)
	reg.ambient(AMBIENT)


static func initial(state: Dictionary) -> void:
	state[ROOT] = {"models": []}


static func project(state: Dictionary, _viewer: Dictionary) -> Dictionary:
	var raw: Variant = state.get(ROOT, {})
	return (raw as Dictionary).duplicate(true) if raw is Dictionary else {}


## The listed uris.
static func models(state: Dictionary) -> Array[String]:
	var out: Array[String] = []
	var raw: Variant = StateStore.read(state, ROOT + "/models", [])
	if raw is Array:
		for u: Variant in (raw as Array):
			out.append(str(u))
	return out


static func _handle_set(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM decides which models are sent ahead.")
	var raw: Variant = cmd.payload.get("models", [])
	if not (raw is Array):
		return Result.fail(&"bad_models", "The models must be a list.")
	var list: Array[String] = []
	for u: Variant in (raw as Array):
		var s := str(u)
		if not AssetRef.is_uri(s):
			return Result.fail(&"bad_models", "Only shared model files can be sent ahead.")
		if not list.has(s):
			list.append(s)
	if list.size() > MAX_MODELS:
		return Result.fail(&"too_many", "At most %d models can be sent ahead." % MAX_MODELS)
	var before := models(state)
	if before == list:
		return Result.success([])
	return Result.success([{"type": CHANGED, "payload": {"before": before, "after": list}}])


static func _reduce(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var root: Dictionary = state.get_or_add(ROOT, {"models": []})
	var after: Variant = e.payload.get("after", [])
	root["models"] = (after as Array).duplicate() if after is Array else []
	return PackedStringArray([ROOT])


static func _invert(e: GameEvent) -> Array:
	return [{"type": e.type, "payload": {"before": e.payload.get("after", []), "after": e.payload.get("before", [])}}]


static func _describe(e: GameEvent) -> String:
	var after: Variant = e.payload.get("after", [])
	return "Models sent ahead: %d" % ((after as Array).size() if after is Array else 0)
