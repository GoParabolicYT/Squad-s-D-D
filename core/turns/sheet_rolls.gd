class_name SheetRolls
extends RefCounted
## The bridge between the sheet's roll buttons and the table's dice (Phase 6). A sheet button builds a RollHook
## request ({"kind", "label", "formula": "1d20+7", "mode", "explain", "crit_on", "damage_type"}); at a table it
## is rolled on the DM's PC with receipts (TurnDesk.free_roll, through NetService.sheet_roll) and comes back in
## the shape the sheet already shows ({"total", "dice", "kept", "formula", "label", "provisional": false}).

const SOURCE_OF := {"check": &"check", "save": &"save", "attack": &"attack", "damage": &"damage", "initiative": &"initiative",
	"death_save": &"save", "hit_die": &"custom", "custom": &"custom"}


## A RollHook request as a RollRequest. Null for what the table's dice don't roll this way (ability scores,
## a formula with no dice): the sheet keeps its own roll for those.
static func to_request(hook: Dictionary) -> RollRequest:
	var kind := String(hook.get("kind", "custom"))
	if not SOURCE_OF.has(kind):
		return null
	var parsed := RollHook.parse(String(hook.get("formula", "1d20")))
	var dice := ""
	for t: Variant in parsed["dice"]:
		var d: Dictionary = t
		var sign := "-" if int(d["sign"]) < 0 else ("+" if not dice.is_empty() else "")
		dice += "%s%dd%d" % [sign, int(d["count"]), int(d["sides"])]
	if dice.is_empty():
		return null
	var req := RollRequest.new(SOURCE_OF[kind], String(hook.get("label", "Roll")), dice)
	var bonus := int(parsed["bonus"])
	if bonus != 0:
		req.add_modifier("Bonus", bonus, String(hook.get("explain", "")))
	match String(hook.get("mode", "normal")):
		"advantage":
			req.add_advantage("Advantage")
		"disadvantage":
			req.add_disadvantage("Disadvantage")
	if hook.has("crit_on"):
		req.crit_range = clampi(int(hook["crit_on"]), 2, 20)
	var dtype := String(hook.get("damage_type", ""))
	if RollRequest.DAMAGE_TYPES.has(dtype):
		req.damage_type = dtype
	return req


## A RollResult (as a Dictionary) in the RollHook result shape, plus the receipt and the crit/fumble flags.
static func to_hook_result(result: Dictionary, hook: Dictionary) -> Dictionary:
	var dice: Array = []
	var kept: Array = []
	for g: Variant in result.get("groups", []):
		if not g is Dictionary:
			continue
		for d: Variant in (g as Dictionary).get("dice", []):
			if not d is Dictionary:
				continue
			var die: Dictionary = d
			dice.append(int(die.get("value", 0)))
			if bool(die.get("kept", true)):
				kept.append(int(die.get("value", 0)))
	return {"total": int(result.get("total", 0)), "dice": dice, "kept": kept, "formula": String(hook.get("formula", "")),
		"label": String(hook.get("label", "")), "kind": String(hook.get("kind", "")), "provisional": false,
		"notation": String(result.get("notation", "")), "crit": bool(result.get("crit", false)), "fumble": bool(result.get("fumble", false)),
		"receipt": result.get("receipt", {})}
