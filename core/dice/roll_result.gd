class_name RollResult
extends RefCounted
## A finished roll (Phase 6.4): the request, every die, the total, crit/fumble, success against a DC, a breakdown
## anyone can read ("1d20 (17) + 5 Dex + 2 prof = 24") and the fairness receipt.
##
## Crits: on any d20 roll a natural 20 is `crit` and a natural 1 is `fumble`; attacks crit from `crit_range` up
## (19 for a Champion). Against a DC an attack's natural 20 always hits and natural 1 always misses; other rolls
## compare the total. Schema: core/dice/schemas/roll_result.schema.json.

var request: RollRequest
var notation: String = ""
var total: int = 0
var advantage: int = 0             # 1, 0 or -1 after advantage and disadvantage cancelled
var advantage_note: String = ""    # "Advantage (Flanking) and disadvantage (Prone) cancel out"
var natural: int = 0               # the d20 that counted (0 when no d20 was rolled)
var d20_rolls: Array[int] = []     # every d20 face rolled for it (two with advantage)
var crit: bool = false
var fumble: bool = false
var outcome: StringName = &""      # &"success", &"failure", or &"" when there's no DC
var margin: int = 0                # total - dc
var breakdown: String = ""
var groups: Array = []             # DiceRoller groups: every die, for the 3D tray and the UI
var labels: Dictionary = {}        # label -> signed total
var damage: Dictionary = {}        # damage rolls: damage type -> amount
var receipt: Dictionary = {}       # DiceFairness receipt (seed revealed)


## Rolls `req` with `source`. Value: a RollResult (its receipt is filled in by DiceHost).
static func resolve(req: RollRequest, source: DiceSource) -> Result:
	var checked := req.validate()
	if not checked.ok:
		return checked
	var text: String = checked.value
	var rolled := DiceRoller.new(source).roll(text)
	if not rolled.ok:
		return rolled
	var o: Dictionary = rolled.value
	var res := RollResult.new()
	res.request = req
	res.notation = text
	res.total = int(o["total"])
	res.advantage = req.advantage_state()
	res.advantage_note = req.advantage_note()
	res.groups = o["groups"]
	res.labels = o["labels"]
	res.breakdown = String(o["text"])
	if req.source != &"damage":
		res._read_d20()
	res._judge()
	if req.source == &"damage":
		res.damage = res._damage_by_type()
	return Result.success(res)


## Every die to throw in the 3D tray, in order: [{"sides": 20, "value": 17, "kept": true}, ...]. A d100 is one
## entry with sides 100 (the tray shows it as a tens die and a units die).
func dice_faces() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for g: Dictionary in groups:
		for die: Dictionary in g["dice"]:
			out.append({"sides": int(die["sides"]), "value": int(die.get("raw", die["value"])), "kept": bool(die.get("kept", true))})
	return out


## "Stealth: 1d20 (17) + 3 Dex + 2 prof = 22", with the advantage note and outcome when there are any.
func summary() -> String:
	var head := request.label if request != null and not request.label.is_empty() else "Roll"
	var out := "%s: %s" % [head, breakdown]
	if not advantage_note.is_empty():
		out += " · " + advantage_note
	if crit:
		out += " · Natural 20!" if natural == 20 else " · Critical (%d)!" % natural
	elif fumble:
		out += " · Natural 1"
	if outcome == &"success":
		out += " · Success vs %d" % request.dc
	elif outcome == &"failure":
		out += " · Failure vs %d" % request.dc
	return out


func to_dict() -> Dictionary:
	return {
		"request": request.to_dict() if request != null else {},
		"notation": notation, "total": total, "advantage": advantage, "advantage_note": advantage_note,
		"natural": natural, "d20_rolls": d20_rolls.duplicate(), "crit": crit, "fumble": fumble,
		"outcome": String(outcome), "margin": margin, "breakdown": breakdown,
		"groups": groups.duplicate(true), "labels": labels.duplicate(), "damage": damage.duplicate(),
		"receipt": receipt.duplicate(true),
	}


static func from_dict(d: Dictionary) -> RollResult:
	var data: Dictionary = JsonUtil.restore_ints(d)
	var res := RollResult.new()
	res.request = RollRequest.from_dict(data.get("request", {}))
	res.notation = String(data.get("notation", ""))
	res.total = int(data.get("total", 0))
	res.advantage = int(data.get("advantage", 0))
	res.advantage_note = String(data.get("advantage_note", ""))
	res.natural = int(data.get("natural", 0))
	for v: Variant in data.get("d20_rolls", []):
		res.d20_rolls.append(int(v))
	res.crit = bool(data.get("crit", false))
	res.fumble = bool(data.get("fumble", false))
	res.outcome = StringName(String(data.get("outcome", "")))
	res.margin = int(data.get("margin", 0))
	res.breakdown = String(data.get("breakdown", ""))
	res.groups = data.get("groups", [])
	res.labels = data.get("labels", {})
	res.damage = data.get("damage", {})
	res.receipt = data.get("receipt", {})
	return res


## The d20 that counts: the first d20 term (one die kept). Its kept face is the natural roll.
func _read_d20() -> void:
	for g: Dictionary in groups:
		if int(g["sides"]) != 20:
			continue
		var kept: Array[int] = []
		for die: Dictionary in g["dice"]:
			d20_rolls.append(int(die.get("raw", die["value"])))
			if bool(die.get("kept", true)):
				kept.append(int(die.get("raw", die["value"])))
		if kept.size() == 1:
			natural = kept[0]
		break


func _judge() -> void:
	if natural > 0:
		var attack := request.source == &"attack"
		crit = natural >= request.crit_range if attack else natural == 20
		fumble = natural == 1
	if request.dc > 0:
		margin = total - request.dc
		var hit := total >= request.dc
		if request.source == &"attack" and natural > 0:
			hit = (hit or crit) and not fumble
		outcome = &"success" if hit else &"failure"


## Labels that are damage types count as that type; everything else counts as the request's damage type (or the
## first damage type rolled, so "1d8[slashing] + 3[Str]" is 1d8+3 slashing).
func _damage_by_type() -> Dictionary:
	var main := request.damage_type
	if main.is_empty():
		for key: String in labels:
			if RollRequest.DAMAGE_TYPES.has(key.to_lower()):
				main = key.to_lower()
				break
	var out := {}
	if labels.is_empty():
		out[main] = total
		return out
	for key: String in labels:
		var kind := key.to_lower() if RollRequest.DAMAGE_TYPES.has(key.to_lower()) else main
		out[kind] = int(out.get(kind, 0)) + int(labels[key])
	return out
