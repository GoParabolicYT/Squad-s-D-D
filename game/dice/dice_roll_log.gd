class_name DiceRollLog
extends RefCounted
## The table's roll log (D2-SYS-32): who rolled what, the result with its breakdown, and the fairness receipt,
## newest first, filterable by player. It holds only what this seat's DiceTableFeed let through: secret rolls
## reach the DM's log alone, and a roll this viewer may not see is kept as "rolled behind the screen" with no
## number, no dice and no receipt (stripped again here, so a mistake upstream can't leak one).

signal changed

const MAX_ENTRIES := 400
const KEEP := ["key", "roller_id", "name", "label", "source", "hidden", "secret", "visible", "total", "breakdown", "crit", "fumble", "receipt", "at", "mine"]

var entries: Array[Dictionary] = []   # oldest first


## Adds a feed entry (DiceTableFeed.rolled).
func add(e: Dictionary) -> void:
	var clean := {}
	for k: String in KEEP:
		if e.has(k):
			clean[k] = e[k]
	if not bool(clean.get("visible", false)):
		for k: String in ["total", "breakdown", "crit", "fumble", "receipt"]:
			clean.erase(k)
	var result: Variant = e.get("result")
	if bool(clean.get("visible", false)) and result is Dictionary:
		var r: Dictionary = result
		clean["advantage_note"] = str(r.get("advantage_note", ""))
		clean["outcome"] = str(r.get("outcome", ""))
		clean["natural"] = int(r.get("natural", 0))
	entries.append(clean)
	while entries.size() > MAX_ENTRIES:
		entries.pop_front()
	changed.emit()


func clear() -> void:
	entries.clear()
	changed.emit()


## Newest first; only `actor`'s rolls when given.
func filtered(actor: String = "") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for i in range(entries.size() - 1, -1, -1):
		if actor.is_empty() or str(entries[i].get("roller_id", "")) == actor:
			out.append(entries[i])
	return out


## Everyone who has rolled, in the order they first did: [{"id", "name"}].
func people() -> Array[Dictionary]:
	var seen := {}
	var out: Array[Dictionary] = []
	for e: Dictionary in entries:
		var id := str(e.get("roller_id", ""))
		if id.is_empty() or seen.has(id):
			continue
		seen[id] = true
		out.append({"id": id, "name": str(e.get("name", id))})
	return out


## "Aria · Stealth: 17" / "Aria rolled behind the screen".
static func headline(e: Dictionary) -> String:
	var who := str(e.get("name", "Someone"))
	var what := str(e.get("label", ""))
	if not bool(e.get("visible", false)):
		return "%s rolled%s behind the screen" % [who, (" " + what) if not what.is_empty() and bool(e.get("mine", false)) else ""]
	return "%s · %s: %d" % [who, what if not what.is_empty() else "Roll", int(e.get("total", 0))]


## The breakdown line with notes: "1d20 (14) + 3 Dex = 17 · Natural 20! · secret".
static func detail(e: Dictionary) -> String:
	if not bool(e.get("visible", false)):
		return "Only the DM sees this roll."
	var bits := PackedStringArray()
	var b := str(e.get("breakdown", ""))
	if not b.is_empty():
		bits.append(b)
	var adv := str(e.get("advantage_note", ""))
	if not adv.is_empty():
		bits.append(adv)
	if bool(e.get("crit", false)):
		bits.append("Natural 20!" if int(e.get("natural", 20)) == 20 else "Critical!")
	elif bool(e.get("fumble", false)):
		bits.append("Natural 1")
	match str(e.get("outcome", "")):
		"success":
			bits.append("Success")
		"failure":
			bits.append("Failure")
	if bool(e.get("secret", false)):
		bits.append("Secret: players don't see this")
	elif bool(e.get("hidden", false)):
		bits.append("Only the roller and the DM see this")
	return " · ".join(bits)


## The fairness check, in plain words: {"state": "verified" | "failed" | "none", "text"}.
static func receipt_check(e: Dictionary) -> Dictionary:
	var receipt: Variant = e.get("receipt")
	if not bool(e.get("visible", false)) or not receipt is Dictionary or (receipt as Dictionary).is_empty():
		return {"state": "none", "text": "No receipt (chat rolls and hidden rolls don't carry one here)."}
	var r := DiceFairness.verify(receipt as Dictionary)
	if r.ok:
		return {"state": "verified", "text": "Fair: the DM's PC locked in its secret before the roll (commitment %s…), and the dice follow from it." % str((receipt as Dictionary).get("commitment", "")).left(12)}
	return {"state": "failed", "text": "This receipt doesn't check out: %s" % r.message}


## "14:05" from the entry's time (ms since the epoch, the DM's clock).
static func clock_text(e: Dictionary) -> String:
	var at := int(e.get("at", 0))
	if at <= 0:
		return ""
	var t := Time.get_datetime_dict_from_unix_time(at / 1000 + int(Time.get_time_zone_from_system().get("bias", 0)) * 60)
	return "%02d:%02d" % [int(t["hour"]), int(t["minute"])]
