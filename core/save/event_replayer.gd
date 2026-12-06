class_name EventReplayer
extends RefCounted
## Applies saved events to a state with the feature modules' reducers: loading a campaign, and the Time
## Machine's "what did the table look like at action #120?". It runs exactly the reducers StateStore runs,
## so replaying the journal gives exactly the state the table had (ADR 0002).

var registry: ActionRegistry
var migrations: SaveMigrations


func _init(reg: ActionRegistry, migs: SaveMigrations = null) -> void:
	registry = reg
	migrations = migs if migs != null else SaveMigrations.new()


## Applies one saved event (written in save format `schema_version`) to `state`, in place. Value: the
## event as it reads today (upgraded).
func apply(state: Dictionary, event: Dictionary, schema_version: int = SaveMigrations.CURRENT) -> Result:
	var up := upgrade_event(event, schema_version)
	if not up.ok:
		return up
	var d: Dictionary = up.value
	var r := GameEvent.from_dict(d)
	if not r.ok:
		return Result.fail(&"bad_event", "Action #%d in this campaign couldn't be read." % int(event.get("seq", 0)))
	var e: GameEvent = r.value
	if not registry.has_event(e.type):
		return Result.fail(&"unknown_event", "This campaign contains \"%s\", which this version of Lantern doesn't know. Update Lantern to open it. Nothing was changed." % e.type)
	registry.reducer_for(e.type).call(state, e)
	return Result.success(d)


## A saved event in today's format.
func upgrade_event(event: Dictionary, schema_version: int) -> Result:
	if not migrations.needs_upgrade(schema_version):
		return Result.success(event)
	return migrations.upgrade("event", event, schema_version, "Action #%d" % int(event.get("seq", 0)))


## Upgrades a snapshot's state from `schema_version` to the current save format.
func upgrade_state(state: Dictionary, schema_version: int) -> Result:
	return migrations.upgrade("state", state, schema_version, "A snapshot")
