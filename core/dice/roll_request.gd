class_name RollRequest
extends RefCounted
## What to roll and why (Phase 6.4): the source (skill, save, attack...), the dice, every modifier with where it
## came from, and every reason for advantage or disadvantage. RollResult.resolve() rolls it.
##
##   var req := RollRequest.new(&"skill", "Stealth")
##   req.add_modifier("Dex", 3, "Dexterity modifier").add_modifier("prof", 2, "Proficiency (Stealth)")
##   req.add_advantage("Pass without Trace")
## Schema: core/dice/schemas/roll_request.schema.json. Ints stay ints through to_dict/from_dict.

const SOURCES: Array[StringName] = [&"skill", &"save", &"attack", &"damage", &"check", &"initiative", &"custom"]
const D20_SOURCES: Array[StringName] = [&"skill", &"save", &"attack", &"check", &"initiative"]
const DAMAGE_TYPES: Array[String] = ["acid", "bludgeoning", "cold", "fire", "force", "lightning", "necrotic", "piercing", "poison", "psychic", "radiant", "slashing", "thunder"]

var id: String = ""
var source: StringName = &"custom"
var label: String = ""        # what the table sees: "Stealth", "Longsword", "Dex save"
var actor: String = ""        # who rolls (character or player id)
var dice: String = "1d20"     # the dice part; modifiers are added on top
var modifiers: Array[Dictionary] = []   # {"label": "Dex", "value": 5, "origin": "Dexterity modifier"} or {"label": "Bless", "dice": "1d4", "origin": "Bless"}
var advantage: Array[String] = []       # every reason for advantage ("Reckless Attack")
var disadvantage: Array[String] = []    # every reason for disadvantage ("Poisoned")
var crit_range: int = 20      # attacks crit on a natural roll this high or higher (19 for a Champion)
var dc: int = 0               # target number (DC or AC); 0 = none
var critical: bool = false    # damage for a critical hit: the dice are rolled twice
var damage_type: String = ""  # damage rolls: the type unlabelled parts count as


func _init(roll_source: StringName = &"custom", what: String = "", dice_text: String = "") -> void:
	source = roll_source
	label = what
	if not dice_text.is_empty():
		dice = dice_text
	elif roll_source == &"damage":
		dice = "1d6"


## Adds a flat modifier and returns self, for chaining.
func add_modifier(mod_label: String, value: int, origin: String = "") -> RollRequest:
	modifiers.append({"label": mod_label, "value": value, "origin": origin if not origin.is_empty() else mod_label})
	return self


## Adds a dice modifier (Bless +1d4, Bardic Inspiration +1d6) and returns self.
func add_dice_modifier(mod_label: String, dice_text: String, origin: String = "") -> RollRequest:
	modifiers.append({"label": mod_label, "dice": dice_text, "origin": origin if not origin.is_empty() else mod_label})
	return self


func add_advantage(reason: String) -> RollRequest:
	if not advantage.has(reason):
		advantage.append(reason)
	return self


func add_disadvantage(reason: String) -> RollRequest:
	if not disadvantage.has(reason):
		disadvantage.append(reason)
	return self


func is_d20() -> bool:
	return D20_SOURCES.has(source)


## 1 advantage, -1 disadvantage, 0 neither. 5e: any advantage and any disadvantage cancel out completely, however
## many of each there are.
func advantage_state() -> int:
	if not is_d20() and not _has_single_d20():
		return 0
	if not advantage.is_empty() and not disadvantage.is_empty():
		return 0
	if not advantage.is_empty():
		return 1
	if not disadvantage.is_empty():
		return -1
	return 0


## Plain English for the advantage state: "Advantage (Reckless Attack)", "Advantage (Flanking) and disadvantage
## (Poisoned, Prone) cancel out", or "" when there is neither.
func advantage_note() -> String:
	var a := ", ".join(advantage)
	var d := ", ".join(disadvantage)
	match advantage_state():
		1:
			return "Advantage (%s)" % a
		-1:
			return "Disadvantage (%s)" % d
	if not advantage.is_empty() and not disadvantage.is_empty():
		return "Advantage (%s) and disadvantage (%s) cancel out" % [a, d]
	return ""


## Problems with the request, in plain English. Success value: the full notation that will be rolled.
func validate() -> Result:
	if not SOURCES.has(source):
		return Result.fail(&"unknown_source", "\"%s\" isn't a kind of roll Lantern knows." % source)
	if crit_range < 2 or crit_range > 20:
		return Result.fail(&"bad_crit_range", "The critical range has to be between 2 and 20.")
	if dc < 0:
		return Result.fail(&"bad_dc", "The DC can't be negative.")
	var parsed := DiceNotation.parse(dice)
	if not parsed.ok:
		return parsed
	for m: Dictionary in modifiers:
		if m.has("dice"):
			var md := DiceNotation.parse(String(m["dice"]))
			if not md.ok:
				return Result.fail(md.code, "The %s bonus: %s" % [String(m.get("label", "")), md.message], md.details)
		elif typeof(m.get("value")) != TYPE_INT:
			return Result.fail(&"bad_modifier", "The %s modifier has to be a whole number." % String(m.get("label", "")))
	return Result.success(notation())


## The full notation: dice (with advantage and critical doubling applied) plus labelled modifiers,
## e.g. "2d20kh1 + 5[Dex] + 2[prof] + 1d4[Bless]". Empty if the dice don't parse.
func notation() -> String:
	var parsed := DiceNotation.parse(dice)
	if not parsed.ok:
		return ""
	var tree: Dictionary = parsed.value
	tree = DiceNotation.with_advantage(tree, advantage_state())
	if critical:
		tree = DiceNotation.double_dice(tree)
	var out := DiceNotation.to_text(tree)
	for m: Dictionary in modifiers:
		var l := clean_label(String(m.get("label", "")))
		var tag := "" if l.is_empty() else "[%s]" % l
		if m.has("dice"):
			var md := DiceNotation.parse(String(m["dice"]))
			if md.ok:
				out += " + (%s)%s" % [DiceNotation.to_text(md.value), tag] if _needs_brackets(md.value) else " + %s%s" % [DiceNotation.to_text(md.value), tag]
		else:
			var v := int(m.get("value", 0))
			out += (" + %d%s" if v >= 0 else " - %d%s") % [absi(v), tag]
	return out


## Labels go inside [ ], so they can't contain brackets.
static func clean_label(text: String) -> String:
	return text.replace("[", "(").replace("]", ")").strip_edges().left(DiceNotation.MAX_LABEL)


func to_dict() -> Dictionary:
	return {
		"id": id, "source": String(source), "label": label, "actor": actor, "dice": dice,
		"modifiers": modifiers.duplicate(true), "advantage": advantage.duplicate(), "disadvantage": disadvantage.duplicate(),
		"crit_range": crit_range, "dc": dc, "critical": critical, "damage_type": damage_type,
	}


static func from_dict(d: Dictionary) -> RollRequest:
	var data: Dictionary = JsonUtil.restore_ints(d)
	var req := RollRequest.new(StringName(String(data.get("source", "custom"))), String(data.get("label", "")), String(data.get("dice", "")))
	req.id = String(data.get("id", ""))
	req.actor = String(data.get("actor", ""))
	for m: Variant in data.get("modifiers", []):
		if m is Dictionary:
			var md: Dictionary = m
			var clean := {"label": String(md.get("label", "")), "origin": String(md.get("origin", md.get("label", "")))}
			if md.has("dice"):
				clean["dice"] = String(md["dice"])
			else:
				clean["value"] = int(md.get("value", 0))
			req.modifiers.append(clean)
	for a: Variant in data.get("advantage", []):
		req.advantage.append(String(a))
	for a: Variant in data.get("disadvantage", []):
		req.disadvantage.append(String(a))
	req.crit_range = int(data.get("crit_range", 20))
	req.dc = int(data.get("dc", 0))
	req.critical = bool(data.get("critical", false))
	req.damage_type = String(data.get("damage_type", ""))
	return req


## Custom rolls written as "1d20+3" still get advantage on their single d20.
func _has_single_d20() -> bool:
	var parsed := DiceNotation.parse(dice)
	if not parsed.ok:
		return false
	for d: Dictionary in DiceNotation.dice_nodes(parsed.value):
		if int(d["s"]) == 20 and int(d["n"]) == 1:
			return true
	return false


static func _needs_brackets(tree: Dictionary) -> bool:
	return String(tree.get("t", "")) == "op"
