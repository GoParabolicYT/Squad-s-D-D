class_name DiceRoller
extends RefCounted
## Rolls dice notation (Phase 6.1) with a DiceSource, so the same code runs with the host's fair dice, a seed or
## scripted values.
##
## roll() returns an outcome Dictionary (JSON-safe):
##   "notation": canonical text, "total": int,
##   "groups":  one per dice term, left to right: {"notation": "4d6kh3", "label": "", "sides": 6, "value": 14,
##              "dice": [{"sides": 6, "value": 6, "kept": true, ...}]}. A die may also carry "rolls" (every value
##              it showed, when rerolled), "exploded" (it set off another die), "bonus" (it came from an explosion)
##              and "raw" (its value before min/max changed it),
##   "labels":  signed totals per label of the top-level terms ({"fire": 7, "radiant": 6, "": 3}); empty if no
##              term has a label,
##   "text":    "4d6kh3 (6, 5, 3; dropped 1) = 14",
##   "tree":    the parsed tree with "value" on every node and "dice" on dice nodes.
## Order of options on a die: rerolls, then explosions, then min/max, then keep/drop.

const MAX_DRAWS := 5000
const MAX_REROLLS := 100
const MAX_EXPLOSIONS := 100
const MAX_RESULT := 1000000000000000

var source: DiceSource
var _draws := 0


func _init(dice_source: DiceSource = null) -> void:
	source = dice_source if dice_source != null else SeededDiceSource.new()


func roll(text: String) -> Result:
	var parsed := DiceNotation.parse(text)
	if not parsed.ok:
		return parsed
	return evaluate(parsed.value)


## Rolls an already parsed tree (it isn't changed).
func evaluate(tree: Dictionary) -> Result:
	_draws = 0
	var work: Dictionary = tree.duplicate(true)
	var r := _eval(work)
	if not r.ok:
		return r
	var total: int = r.value
	var groups: Array = []
	for d: Dictionary in DiceNotation.dice_nodes(work):
		groups.append({"notation": DiceNotation.dice_text(d), "label": String(d.get("label", "")), "sides": int(d["s"]), "value": int(d["value"]), "dice": d["dice"]})
	return Result.success({
		"notation": DiceNotation.to_text(tree),
		"total": total,
		"groups": groups,
		"labels": label_totals(work),
		"text": "%s = %d" % [describe(work), total],
		"tree": work,
	})


## The plain-English breakdown of an evaluated tree, without the total: "1d20 (17) + 5 Dex + 2 prof".
static func describe(node: Dictionary) -> String:
	match String(node.get("t", "")):
		"num":
			var l := String(node.get("label", ""))
			return str(int(node["v"])) + ("" if l.is_empty() else " " + l)
		"dice":
			return describe_dice(node)
		"op":
			var op := String(node["op"])
			var shown := {"+": "+", "-": "-", "*": "×", "/": "÷"}
			return "%s %s %s" % [describe(node["a"]), shown.get(op, op), describe(node["b"])]
		"neg":
			return "-" + describe(node["a"])
		"group":
			var gl := String(node.get("label", ""))
			return "(" + describe(node["a"]) + ")" + ("" if gl.is_empty() else " " + gl)
	return ""


## "1d20 with advantage (17; dropped 4)", "2d6 fire (3, 5)", "1d6r1 (1→4)", "3d6! (6!, 2, 4)".
static func describe_dice(node: Dictionary) -> String:
	var keep: Dictionary = node.get("keep", {})
	var name := DiceNotation.dice_text(node)
	var plain_adv := int(node["n"]) == 2 and int(node["s"]) == 20 and not keep.is_empty() and int(keep["n"]) == 1 and (node.get("reroll", []) as Array).is_empty() and (node.get("explode", {}) as Dictionary).is_empty() and int(node.get("min", 0)) == 0 and int(node.get("max", 0)) == 0
	if plain_adv and String(keep["mode"]) == "kh":
		name = "1d20 with advantage"
	elif plain_adv and String(keep["mode"]) == "kl":
		name = "1d20 with disadvantage"
	var l := String(node.get("label", ""))
	if not l.is_empty():
		name += " " + l
	var kept: Array[String] = []
	var dropped: Array[String] = []
	for die: Dictionary in node.get("dice", []):
		var shown := ""
		var history: Array = die.get("rolls", [])
		if history.size() > 1:
			var bits: Array[String] = []
			for v: Variant in history:
				bits.append(str(int(v)))
			shown = "→".join(bits)
		else:
			shown = str(int(die.get("raw", die["value"])))
		if die.has("raw"):
			shown += "→%d" % int(die["value"])
		if bool(die.get("exploded", false)):
			shown += "!"
		if bool(die.get("kept", true)):
			kept.append(shown)
		else:
			dropped.append(shown)
	var inside := ", ".join(kept)
	if not dropped.is_empty():
		inside += "; dropped " + ", ".join(dropped)
	return "%s (%s)" % [name, inside]


## Signed totals per label over the top-level + and - terms of an evaluated tree.
static func label_totals(tree: Dictionary) -> Dictionary:
	var terms: Array = []
	_flatten(tree, 1, terms)
	var any_label := false
	var out := {}
	for t: Array in terms:
		var node: Dictionary = t[0]
		var sign: int = t[1]
		var l := String(node.get("label", ""))
		any_label = any_label or not l.is_empty()
		out[l] = int(out.get(l, 0)) + sign * int(node.get("value", 0))
	return out if any_label else {}


static func _flatten(node: Dictionary, sign: int, out: Array) -> void:
	var kind := String(node.get("t", ""))
	if kind == "op" and String(node["op"]) in ["+", "-"]:
		_flatten(node["a"], sign, out)
		_flatten(node["b"], sign if String(node["op"]) == "+" else -sign, out)
	elif kind == "neg":
		_flatten(node["a"], -sign, out)
	else:
		out.append([node, sign])


func _eval(node: Dictionary) -> Result:
	var value := 0
	match String(node.get("t", "")):
		"num":
			value = int(node["v"])
		"dice":
			var r := _roll_dice(node)
			if not r.ok:
				return r
			value = r.value
		"neg":
			var inner := _eval(node["a"])
			if not inner.ok:
				return inner
			value = -int(inner.value)
		"group":
			var inner := _eval(node["a"])
			if not inner.ok:
				return inner
			value = inner.value
		"op":
			var ra := _eval(node["a"])
			if not ra.ok:
				return ra
			var rb := _eval(node["b"])
			if not rb.ok:
				return rb
			var a: int = ra.value
			var b: int = rb.value
			match String(node["op"]):
				"+":
					value = a + b
				"-":
					value = a - b
				"*":
					if a != 0 and absi(b) > MAX_RESULT / absi(a):
						return Result.fail(&"too_big", "That roll's result is too big to work with.")
					value = a * b
				"/":
					if b == 0:
						return Result.fail(&"divide_by_zero", "Can't divide by zero: %s came out as 0." % DiceNotation.to_text(node["b"]), {"pos": int(node.get("pos", 0))})
					value = floor_div(a, b)
		_:
			return Result.fail(&"bad_tree", "This roll is damaged and can't be rolled. Type it again.")
	if absi(value) > MAX_RESULT:
		return Result.fail(&"too_big", "That roll's result is too big to work with.")
	node["value"] = value
	return Result.success(value)


## Division that rounds down (5e: "round down"), also for negative numbers.
static func floor_div(a: int, b: int) -> int:
	var q := a / b
	if (a % b != 0) and ((a < 0) != (b < 0)):
		q -= 1
	return q


func _roll_dice(node: Dictionary) -> Result:
	var dice: Array = []
	var count := int(node["n"])
	for i in range(count):
		var r := _roll_one(node, false, dice)
		if not r.ok:
			return r
	_apply_keep(node, dice)
	var total := 0
	for die: Dictionary in dice:
		if bool(die["kept"]):
			total += int(die["value"])
	node["dice"] = dice
	node["value"] = total
	return Result.success(total)


## Rolls one die (with its rerolls) into `out`, then any dice its explosions add.
func _roll_one(node: Dictionary, bonus: bool, out: Array) -> Result:
	var sides := int(node["s"])
	var chain := 0
	var is_bonus := bonus
	while true:
		var first := _draw(sides)
		if first < 0:
			return Result.fail(&"too_many_dice", "That roll needs more than %d dice. Roll fewer, or make explosions and rerolls rarer." % MAX_DRAWS)
		var history: Array = [first]
		var v := first
		var used_once := false
		for i in range(MAX_REROLLS):
			var hit := _reroll_match(node, v)
			if hit == 0 or (hit == 2 and used_once):
				break
			if hit == 2:
				used_once = true
			v = _draw(sides)
			if v < 0:
				return Result.fail(&"too_many_dice", "That roll needs more than %d dice. Roll fewer, or make explosions and rerolls rarer." % MAX_DRAWS)
			history.append(v)
		var die := {"sides": sides, "value": v, "kept": true}
		if history.size() > 1:
			die["rolls"] = history
		if is_bonus:
			die["bonus"] = true
		var ex: Dictionary = node.get("explode", {})
		var explodes := not ex.is_empty() and DiceNotation.matches(ex, v) and chain < MAX_EXPLOSIONS
		if explodes:
			die["exploded"] = true
		var lo := int(node.get("min", 0))
		var hi := int(node.get("max", 0))
		var clamped := v
		if lo > 0:
			clamped = maxi(clamped, lo)
		if hi > 0:
			clamped = mini(clamped, hi)
		if clamped != v:
			die["raw"] = v
			die["value"] = clamped
		out.append(die)
		if not explodes:
			break
		chain += 1
		is_bonus = true
	return Result.success(null)


## 0: no reroll; 1: matches a reroll-until rule; 2: matches only a reroll-once rule.
func _reroll_match(node: Dictionary, v: int) -> int:
	var once := false
	for c: Dictionary in node.get("reroll", []):
		if DiceNotation.matches(c, v):
			if not bool(c.get("once", false)):
				return 1
			once = true
	return 2 if once else 0


func _draw(sides: int) -> int:
	_draws += 1
	if _draws > MAX_DRAWS:
		return -1
	return source.roll(sides)


static func _apply_keep(node: Dictionary, dice: Array) -> void:
	var keep: Dictionary = node.get("keep", {})
	if keep.is_empty():
		return
	var mode := String(keep["mode"])
	var k := int(keep["n"])
	var order: Array[int] = []
	for i in range(dice.size()):
		order.append(i)
	var high_first := mode == "kh" or mode == "dh"
	order.sort_custom(func(x: int, y: int) -> bool:
		var vx := int((dice[x] as Dictionary)["value"])
		var vy := int((dice[y] as Dictionary)["value"])
		if vx == vy:
			return x < y
		return vx > vy if high_first else vx < vy)
	for rank in range(order.size()):
		var die: Dictionary = dice[order[rank]]
		if mode.begins_with("k"):
			die["kept"] = rank < k
		else:
			die["kept"] = rank >= k
