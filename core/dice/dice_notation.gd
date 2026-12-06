class_name DiceNotation
extends RefCounted
## Dice notation (Phase 6.1): "4d6kh3", "2d20kl1 + 5", "1d8r<=2", "3d6!", "2d6[fire] + 1d8[radiant]", "(1d6+2)*2".
##
## parse() turns text into a tree of plain Dictionaries (JSON-safe, so a parsed roll can travel over the network
## as it is). DiceRoller rolls a tree. Nodes:
##   {"t": "num", "v": 5, "label": "Dex"}
##   {"t": "dice", "n": 4, "s": 6, "keep": {"mode": "kh", "n": 3}, "reroll": [{"op": "<=", "v": 2, "once": false}],
##    "explode": {"op": "=", "v": 6}, "min": 0, "max": 0, "label": "fire", "pct": false}
##   {"t": "op", "op": "+" | "-" | "*" | "/", "a": node, "b": node}     ("/" divides and rounds down, as 5e does)
##   {"t": "neg", "a": node}
##   {"t": "group", "a": node, "label": ""}                              (brackets)
## Every node also has "pos", the character it started at, so errors and tools can point at it.
##
## Options on a dice term, in any order: kh/kl/k N (keep highest/lowest), dh/dl/d N (drop), r<cmp> (reroll
## until it stops matching), ro<cmp> (reroll once), !<cmp> (exploding: matching dice add another die; plain "!"
## explodes on the highest face), minN/maxN (each die counts as at least/at most N), adv/dis (a single die becomes
## two, keep the higher/lower). <cmp> is N, =N, <N, <=N, >N or >=N. "adv"/"dis" on their own mean 2d20kh1/2d20kl1.

const MAX_LENGTH := 300
const MAX_DEPTH := 12
const MAX_COUNT := 500
const MAX_SIDES := 10000
const MAX_NUMBER := 999999999
const MAX_LABEL := 40
const OPTION_HINT := "Try kh3 (keep the highest 3), dl1 (drop the lowest), r1 (reroll 1s), ! (exploding) or min2."


## The tree for `text`, or a plain-English error whose details say where: {"pos": int, "length": int}.
static func parse(text: String) -> Result:
	var p := _Parser.new(text)
	return p.run()


static func is_valid(text: String) -> bool:
	return parse(text).ok


## Canonical text for a tree: parse(to_text(tree)) gives the same tree back.
static func to_text(node: Dictionary) -> String:
	match String(node.get("t", "")):
		"num":
			return str(int(node["v"])) + _label_text(node)
		"dice":
			return dice_text(node) + _label_text(node)
		"op":
			return "%s %s %s" % [to_text(node["a"]), String(node["op"]), to_text(node["b"])]
		"neg":
			return "-" + to_text(node["a"])
		"group":
			return "(" + to_text(node["a"]) + ")" + _label_text(node)
	return ""


## "4d6kh3", "1d20r1", "3d6!" (a dice term without its label).
static func dice_text(node: Dictionary) -> String:
	var out := "%dd%d" % [int(node["n"]), int(node["s"])]
	var keep: Dictionary = node.get("keep", {})
	if not keep.is_empty():
		out += "%s%d" % [String(keep["mode"]), int(keep["n"])]
	for c: Dictionary in node.get("reroll", []):
		out += ("ro" if bool(c.get("once", false)) else "r") + _cmp_text(c)
	var ex: Dictionary = node.get("explode", {})
	if not ex.is_empty():
		var default_max := String(ex["op"]) == "=" and int(ex["v"]) == int(node["s"])
		out += "!" + ("" if default_max else _cmp_text(ex))
	if int(node.get("min", 0)) > 0:
		out += "min%d" % int(node["min"])
	if int(node.get("max", 0)) > 0:
		out += "max%d" % int(node["max"])
	return out


## Every dice term in the tree, left to right.
static func dice_nodes(node: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	_collect_dice(node, out)
	return out


## A copy with every dice count doubled: critical-hit damage (5e rolls the damage dice twice; modifiers stay).
static func double_dice(node: Dictionary) -> Dictionary:
	var copy: Dictionary = node.duplicate(true)
	for d: Dictionary in dice_nodes(copy):
		d["n"] = mini(int(d["n"]) * 2, MAX_COUNT)
	return copy


## A copy where the first single d20 (no keep/drop) is rolled twice, keeping the higher (state 1) or the lower
## (state -1). State 0 returns an unchanged copy.
static func with_advantage(node: Dictionary, state: int) -> Dictionary:
	var copy: Dictionary = node.duplicate(true)
	if state == 0:
		return copy
	for d: Dictionary in dice_nodes(copy):
		if int(d["s"]) == 20 and int(d["n"]) == 1 and (d.get("keep", {}) as Dictionary).is_empty():
			d["n"] = 2
			d["keep"] = {"mode": "kh" if state > 0 else "kl", "n": 1}
			break
	return copy


## Whether a die showing `value` matches a compare point {"op": "<=", "v": 2}.
static func matches(cond: Dictionary, value: int) -> bool:
	var v := int(cond.get("v", 0))
	match String(cond.get("op", "=")):
		"<":
			return value < v
		"<=":
			return value <= v
		">":
			return value > v
		">=":
			return value >= v
	return value == v


## The text with the problem marked, for error messages: "4d6»x«3".
static func mark(text: String, pos: int, length: int = 1) -> String:
	pos = clampi(pos, 0, text.length())
	var bit := text.substr(pos, maxi(length, 0))
	if bit.is_empty():
		return text + "»«"
	return text.left(pos) + "»" + bit + "«" + text.substr(pos + bit.length())


static func _label_text(node: Dictionary) -> String:
	var l := String(node.get("label", ""))
	return "" if l.is_empty() else "[%s]" % l


static func _cmp_text(c: Dictionary) -> String:
	var op := String(c.get("op", "="))
	return ("" if op == "=" else op) + str(int(c.get("v", 0)))


static func _collect_dice(node: Dictionary, out: Array[Dictionary]) -> void:
	match String(node.get("t", "")):
		"dice":
			out.append(node)
		"op":
			_collect_dice(node["a"], out)
			_collect_dice(node["b"], out)
		"neg", "group":
			_collect_dice(node["a"], out)


## Recursive descent: expression := term (("+"|"-") term)*, term := unary (("*"|"/") unary)*,
## unary := "-" unary | primary, primary := number | dice | "(" expression ")" | adv | dis.
class _Parser:
	extends RefCounted
	var src: String
	var low: String
	var pos := 0
	var depth := 0

	func _init(text: String) -> void:
		src = text
		low = text.to_lower()

	func run() -> Result:
		if src.strip_edges().is_empty():
			return Result.fail(&"empty", "Type some dice, like 1d20+5 or 2d6.", {"pos": 0, "length": 0})
		if src.length() > MAX_LENGTH:
			return fail(&"too_long", "That roll is too long. Keep it under %d characters" % MAX_LENGTH, MAX_LENGTH, 1, false)
		var r := expression()
		if not r.ok:
			return r
		skip()
		if pos < src.length():
			if src[pos] == ")":
				return fail(&"unopened", "There's a closing bracket with no opening one", pos)
			if src[pos] == "]":
				return fail(&"unopened_label", "There's a \"]\" with no \"[\" before it", pos)
			return fail(&"unexpected", "Didn't understand \"%s\" here: put + or - between parts of a roll" % src[pos], pos)
		return r

	# ---- errors

	func fail(code: StringName, what: String, at: int, length: int = 1, show: bool = true) -> Result:
		var where := (" in %s" % DiceNotation.mark(src, at, length)) if show else ""
		return Result.fail(code, what + where + ".", {"pos": at, "length": length})

	# ---- scanning

	func skip() -> void:
		while pos < src.length() and (src[pos] == " " or src[pos] == "\t"):
			pos += 1

	func peek() -> String:
		skip()
		return src[pos] if pos < src.length() else ""

	func at_word(word: String) -> bool:
		return low.substr(pos, word.length()) == word

	func is_digit(i: int) -> bool:
		return i < src.length() and src.unicode_at(i) >= 48 and src.unicode_at(i) <= 57

	func is_letter(i: int) -> bool:
		if i >= src.length():
			return false
		var c := low.unicode_at(i)
		return c >= 97 and c <= 122

	## Digits at `pos` as an int; -1 when there are none, -2 when the number is too big.
	func read_int() -> int:
		var start := pos
		while is_digit(pos):
			pos += 1
		if pos == start:
			return -1
		var digits := src.substr(start, pos - start).lstrip("0")
		if digits.length() > 9:
			return -2
		return 0 if digits.is_empty() else digits.to_int()

	# ---- grammar

	func expression() -> Result:
		var left := term()
		if not left.ok:
			return left
		var node: Dictionary = left.value
		while peek() == "+" or peek() == "-":
			var op_pos := pos
			var op := src[pos]
			pos += 1
			var right := term()
			if not right.ok:
				return right
			node = {"t": "op", "op": op, "a": node, "b": right.value, "pos": op_pos}
		return Result.success(node)

	func term() -> Result:
		var left := unary()
		if not left.ok:
			return left
		var node: Dictionary = left.value
		while peek() in ["*", "/", "×", "÷"]:
			var op_pos := pos
			var op := "*" if src[pos] in ["*", "×"] else "/"
			pos += 1
			var right := unary()
			if not right.ok:
				return right
			node = {"t": "op", "op": op, "a": node, "b": right.value, "pos": op_pos}
		return Result.success(node)

	func unary() -> Result:
		var ch := peek()
		if ch == "-" or ch == "+":
			var start := pos
			pos += 1
			depth += 1
			if depth > MAX_DEPTH:
				return fail(&"too_deep", "Too many signs or brackets in a row", start)
			var inner := unary()
			depth -= 1
			if not inner.ok:
				return inner
			if ch == "+":
				return inner
			return Result.success({"t": "neg", "a": inner.value, "pos": start})
		return primary()

	func primary() -> Result:
		skip()
		if pos >= src.length():
			return fail(&"ends_early", "The roll stops too soon: add dice or a number after the last sign", pos, 0)
		var start := pos
		var ch := src[pos]
		if ch == "(":
			pos += 1
			depth += 1
			if depth > MAX_DEPTH:
				return fail(&"too_deep", "Too many brackets inside each other", start)
			if peek() == ")":
				return fail(&"empty_brackets", "These brackets are empty", start, 2)
			var inner := expression()
			depth -= 1
			if not inner.ok:
				return inner
			if peek() != ")":
				return fail(&"unclosed", "This bracket is never closed: add a \")\"", start)
			pos += 1
			var group := {"t": "group", "a": inner.value, "label": "", "pos": start}
			return with_label(group)
		if is_digit(pos):
			var n := read_int()
			if n == -2:
				return fail(&"too_big", "That number is too big", start, pos - start)
			if pos < src.length() and low[pos] == "d" and (is_digit(pos + 1) or (pos + 1 < src.length() and src[pos + 1] == "%")):
				return dice(n, start)
			if pos < src.length() and low[pos] == "d":
				return fail(&"no_sides", "Say how many sides the dice have after \"d\", like %sd6" % src.substr(start, pos - start), pos)
			return with_label({"t": "num", "v": n, "label": "", "pos": start})
		if low[pos] == "d" and (is_digit(pos + 1) or (pos + 1 < src.length() and src[pos + 1] == "%")):
			return dice(1, start)
		if is_letter(pos):
			var word_end := pos
			while is_letter(word_end):
				word_end += 1
			var word := low.substr(pos, word_end - pos)
			if word in ["adv", "advantage", "dis", "disadvantage"]:
				pos = word_end
				var keep_mode := "kh" if word.begins_with("adv") else "kl"
				var node := {"t": "dice", "n": 2, "s": 20, "keep": {"mode": keep_mode, "n": 1}, "reroll": [], "explode": {}, "min": 0, "max": 0, "label": "", "pct": false, "pos": start}
				return with_label(node)
			if word == "d":
				return fail(&"no_sides", "Say how many sides the dice have after \"d\", like d6 or d20", pos)
			return fail(&"unknown_word", "Didn't understand \"%s\". Dice look like 2d6, and adv / dis mean 2d20 keeping the higher / lower" % src.substr(pos, word_end - pos), pos, word_end - pos)
		if ch == "[":
			return fail(&"label_first", "A label in [ ] goes after the dice it names, like 2d6[fire]", pos)
		return fail(&"unexpected", "Didn't expect \"%s\" here" % ch, pos)

	func dice(count: int, start: int) -> Result:
		pos += 1  # the "d"
		var sides := 0
		var pct := false
		var sides_pos := pos
		if pos < src.length() and src[pos] == "%":
			pos += 1
			sides = 100
			pct = true
		else:
			sides = read_int()
			if sides == -2:
				return fail(&"too_many_sides", "Dice can have at most %d sides" % MAX_SIDES, sides_pos, pos - sides_pos)
		if count == 0:
			return fail(&"no_dice", "Roll at least one die (0d%d rolls nothing)" % sides, start, pos - start)
		if count > MAX_COUNT:
			return fail(&"too_many_dice", "That's too many dice: roll at most %d at once" % MAX_COUNT, start, pos - start)
		if sides < 1:
			return fail(&"no_sides", "A die needs at least one side", sides_pos, maxi(pos - sides_pos, 1))
		if sides > MAX_SIDES:
			return fail(&"too_many_sides", "Dice can have at most %d sides" % MAX_SIDES, sides_pos, pos - sides_pos)
		var node := {"t": "dice", "n": count, "s": sides, "keep": {}, "reroll": [], "explode": {}, "min": 0, "max": 0, "label": "", "pct": pct, "pos": start}
		var r := options(node)
		if not r.ok:
			return r
		r = check(node, start)
		if not r.ok:
			return r
		return with_label(node)

	## The options after "NdX", in any order.
	func options(node: Dictionary) -> Result:
		while true:
			skip()
			if pos >= src.length():
				break
			var at := pos
			if at_word("advantage") or at_word("adv") or at_word("disadvantage") or at_word("dis"):
				var adv := at_word("adv")
				pos += 9 if at_word("advantage") else (12 if at_word("disadvantage") else 3)
				if int(node["n"]) != 1:
					return fail(&"adv_needs_one_die", "Advantage and disadvantage work on a single die; for more, write it out, like 3d20kh1", at, pos - at)
				if not (node["keep"] as Dictionary).is_empty():
					return fail(&"two_keeps", "Only one keep or drop option per dice term", at, pos - at)
				node["n"] = 2
				node["keep"] = {"mode": "kh" if adv else "kl", "n": 1}
				continue
			if at_word("min") or at_word("max"):
				var which := low.substr(pos, 3)
				pos += 3
				var v := read_int()
				if v < 0:
					return fail(&"needs_number", "Put a number after \"%s\", like %s2" % [which, which], at, 3)
				if int(node[which]) > 0:
					return fail(&"repeated_option", "\"%s\" is given twice" % which, at, pos - at)
				node[which] = v
				continue
			var c := low[pos]
			if c == "k" or (c == "d" and (is_digit(pos + 1) or (pos + 1 < src.length() and low[pos + 1] in ["h", "l"]))):
				pos += 1
				var mode := ("k" if c == "k" else "d") + ("h" if c == "k" else "l")
				if pos < src.length() and low[pos] in ["h", "l"]:
					mode = mode[0] + low[pos]
					pos += 1
				var n := read_int()
				if n == -1:
					n = 1
				if not (node["keep"] as Dictionary).is_empty():
					return fail(&"two_keeps", "Only one keep or drop option per dice term", at, pos - at)
				node["keep"] = {"mode": mode, "n": n}
				continue
			if c == "r":
				pos += 1
				var once := false
				if pos < src.length() and low[pos] == "o":
					once = true
					pos += 1
				var cmp := compare(at)
				if not cmp.ok:
					return cmp
				var cond: Dictionary = cmp.value
				cond["once"] = once
				(node["reroll"] as Array).append(cond)
				continue
			if c == "!":
				pos += 1
				if pos < src.length() and src[pos] == "!":
					return fail(&"no_compounding", "Compounding dice (!!) aren't supported yet: use ! instead", at, 2)
				if not (node["explode"] as Dictionary).is_empty():
					return fail(&"repeated_option", "\"!\" is given twice", at)
				if pos < src.length() and (is_digit(pos) or src[pos] in ["<", ">", "="]):
					var cmp := compare(at)
					if not cmp.ok:
						return cmp
					node["explode"] = cmp.value
				else:
					node["explode"] = {"op": "=", "v": int(node["s"])}
				continue
			if c == "d":
				return fail(&"bad_option", "\"d\" here should be dl or dh with a number, like dl1", at)
			if is_letter(pos):
				var end := pos
				while is_letter(end):
					end += 1
				return fail(&"bad_option", "\"%s\" isn't a dice option. %s" % [src.substr(pos, end - pos), OPTION_HINT], at, end - at)
			break
		return Result.success(node)

	## A compare point after r, ro or !: N, =N, <N, <=N, >N, >=N.
	func compare(opt_start: int) -> Result:
		var op := "="
		for candidate: String in ["<=", ">=", "<", ">", "="]:
			if src.substr(pos, candidate.length()) == candidate:
				op = candidate
				pos += candidate.length()
				break
		var v := read_int()
		if v < 0:
			return fail(&"needs_number", "Say which numbers this applies to, like r1, r<3 or !>5", opt_start, maxi(pos - opt_start, 1))
		return Result.success({"op": op, "v": v})

	## Options that can't work on this die.
	func check(node: Dictionary, start: int) -> Result:
		var n := int(node["n"])
		var s := int(node["s"])
		var span := pos - start
		var keep: Dictionary = node["keep"]
		if not keep.is_empty():
			var k := int(keep["n"])
			var mode := String(keep["mode"])
			var explodes := not (node["explode"] as Dictionary).is_empty()
			if mode.begins_with("k") and k == 0:
				return fail(&"keep_zero", "Keeping 0 dice leaves nothing to add up", start, span)
			if mode.begins_with("k") and k > n and not explodes:
				return fail(&"keep_too_many", "You can't keep %d dice when you roll %d" % [k, n], start, span)
			if mode.begins_with("d") and k >= n and not explodes:
				return fail(&"drop_too_many", "Dropping %d of %d dice leaves nothing to add up" % [k, n], start, span)
		var always: Array[Dictionary] = []
		for c: Dictionary in node["reroll"]:
			var hits := 0
			for face in range(1, s + 1):
				if DiceNotation.matches(c, face):
					hits += 1
			if hits == 0:
				return fail(&"reroll_never", "A d%d never rolls %s, so that reroll does nothing" % [s, _describe_cmp(c)], start, span)
			if not bool(c["once"]):
				always.append(c)
		if not always.is_empty():
			var all_faces := true
			for face in range(1, s + 1):
				var hit := false
				for c: Dictionary in always:
					hit = hit or DiceNotation.matches(c, face)
				all_faces = all_faces and hit
			if all_faces:
				return fail(&"reroll_forever", "That reroll would never stop: every face of a d%d matches. Use ro to reroll only once" % s, start, span)
		var ex: Dictionary = node["explode"]
		if not ex.is_empty():
			var hits := 0
			for face in range(1, s + 1):
				if DiceNotation.matches(ex, face):
					hits += 1
			if hits == 0:
				return fail(&"explode_never", "A d%d never rolls %s, so it can't explode" % [s, _describe_cmp(ex)], start, span)
			if hits == s:
				return fail(&"explode_forever", "Every face of a d%d would explode, so it would never stop" % s, start, span)
		var lo := int(node["min"])
		var hi := int(node["max"])
		if lo > s:
			return fail(&"min_too_high", "min%d is more than a d%d can roll" % [lo, s], start, span)
		if hi > 0 and lo > hi:
			return fail(&"min_above_max", "min%d is higher than max%d" % [lo, hi], start, span)
		return Result.success(node)

	func _describe_cmp(c: Dictionary) -> String:
		var v := int(c["v"])
		match String(c["op"]):
			"<":
				return "below %d" % v
			"<=":
				return "%d or less" % v
			">":
				return "above %d" % v
			">=":
				return "%d or more" % v
		return "a %d" % v

	func with_label(node: Dictionary) -> Result:
		skip()
		if pos < src.length() and src[pos] == "[":
			var open := pos
			var close := src.find("]", pos)
			if close < 0:
				return fail(&"unclosed_label", "This label is never closed: add a \"]\"", open)
			var text := src.substr(open + 1, close - open - 1).strip_edges()
			if text.length() > MAX_LABEL:
				return fail(&"label_too_long", "Labels can be at most %d characters" % MAX_LABEL, open, close - open + 1)
			if text.contains("["):
				return fail(&"label_bracket", "A label can't contain \"[\"", open, close - open + 1)
			node["label"] = text
			pos = close + 1
		return Result.success(node)
