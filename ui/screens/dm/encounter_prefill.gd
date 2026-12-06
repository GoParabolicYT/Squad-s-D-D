class_name EncounterPrefill
extends RefCounted
## "Set up this fight" (D2-SYS-26): a fight rolled on a random table (or picked from the prepared fights)
## waits here until the battle's setup opens, which takes it and lists the monsters with their counts.
##
##   EncounterPrefill.offer(roll["encounter"])         # the DM screen
##   pending.append_array(EncounterPrefill.take())     # CombatSetupView, when it opens
##
## Lives on the DM's PC only (the DM sets up fights), for this run of the app.

static var _waiting: Array[Dictionary] = []
static var _name := ""


## Queues a fight: {"name", "monsters": [{"id", "count"}], "notes"} (RandomTables.roll_encounter's shape).
## Counts that are still dice text count as 1. Replaces a fight queued earlier.
static func offer(encounter: Dictionary) -> int:
	_waiting.clear()
	_name = String(encounter.get("name", ""))
	for m: Variant in encounter.get("monsters", []):
		if not (m is Dictionary):
			continue
		var md: Dictionary = m
		var id := String(md.get("id", ""))
		if id.is_empty():
			continue
		var count: Variant = md.get("count", 1)
		var n := int(count) if (count is int or count is float) else 1
		_waiting.append({"monster": id, "count": clampi(n, 1, RandomTables.MAX_FIGHT), "grouped": n > 1, "hidden": true})
	return _waiting.size()


## The queued monsters in the battle setup's shape ([{"monster", "count", "grouped", "hidden"}]); empties the queue.
static func take() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	out.assign(_waiting)
	_waiting = []
	_name = ""
	return out


static func has_waiting() -> bool:
	return not _waiting.is_empty()


static func waiting_name() -> String:
	return _name


## "3 × Dire Wolf, 1 × Bandit Captain" for a fight (names from the compendium when it has them).
static func describe(encounter: Dictionary) -> String:
	var bits := PackedStringArray()
	for m: Variant in encounter.get("monsters", []):
		if not (m is Dictionary):
			continue
		var md: Dictionary = m
		var name := RulesAdapter.name_of("monster", String(md.get("id", "")))
		var rolled := String(md.get("rolled", ""))
		bits.append("%s × %s%s" % [str(md.get("count", 1)), name, (" (%s)" % rolled) if not rolled.is_empty() else ""])
	return ", ".join(bits)
