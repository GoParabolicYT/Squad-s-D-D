class_name SaveMigrations
extends RefCounted
## Phase 2.8: old saves load forever. Every saved file carries one `schema_version` (the save format).
## Upgrades are chained steps, one per version: v1 -> v2 -> v3 ... Each step changes one kind of data:
##   "manifest", "checkpoints", "sessions", "branches", "genesis"  whole JSON files (rewritten, after a backup)
##   "event"  one journal event, upgraded as it's read (the journal itself is never rewritten, so its hash
##            chain stays checkable); the version comes from its segment's header
##   "state"  a snapshot's state, upgraded as it's read; the version comes from the snapshot's header
## A kind with no step for a version is unchanged by that version.
##
## v1 is the first saved format. tests/fixtures/saves/v1_basic is a v1 campaign that must keep loading:
## when you add a step, that test proves the chain still reads it.

const CURRENT := 1

var current := CURRENT
var _steps: Dictionary = {}  # kind -> {from_version -> Callable(data: Dictionary) -> Dictionary or Result}


func _init() -> void:
	_add_production_steps()


## The real upgrade chain. Example for v2: add_step("event", 1, _rename_event_types_1_to_2)
func _add_production_steps() -> void:
	pass


## `fn(data: Dictionary) -> Dictionary` (or a Result holding one) upgrades `kind` from `from_version`.
func add_step(kind: String, from_version: int, fn: Callable) -> void:
	var steps: Dictionary = _steps.get_or_add(kind, {})
	steps[from_version] = fn


func check_version(version: int, what: String = "This campaign") -> Result:
	if version < 1:
		return Result.fail(&"unknown_version", "%s doesn't say which save format it uses, so Lantern can't read it safely. Nothing was changed." % what)
	if version > current:
		return Result.fail(&"too_new", "%s was saved by a newer version of Lantern (save format %d; this version reads up to %d). Update Lantern to open it. Nothing was changed." % [what, version, current])
	return Result.success(version)


## Upgrades `data` of `kind` from `version` (-1: read its "schema_version") to the current format.
## Value: the upgraded copy (the original is untouched).
func upgrade(kind: String, data: Dictionary, version: int = -1, what: String = "This campaign") -> Result:
	var v := version if version > 0 else int(data.get("schema_version", 0))
	var ok := check_version(v, what)
	if not ok.ok:
		return ok
	if v == current:
		return Result.success(data)
	var out: Dictionary = data.duplicate(true)
	var steps: Dictionary = _steps.get(kind, {})
	while v < current:
		var fn: Callable = steps.get(v, Callable())
		if fn.is_valid():
			var r: Variant = fn.call(out)
			if r is Result:
				var res: Result = r
				if not res.ok:
					return Result.fail(&"upgrade_failed", "Couldn't upgrade %s from save format %d: %s Nothing was changed." % [what.to_lower(), v, res.message])
				r = res.value
			if not (r is Dictionary):
				return Result.fail(&"upgrade_failed", "Couldn't upgrade %s from save format %d. Nothing was changed." % [what.to_lower(), v])
			out = r
		v += 1
		if out.has("schema_version"):
			out["schema_version"] = v
	return Result.success(out)


func needs_upgrade(version: int) -> bool:
	return version < current
