class_name Formula
extends RefCounted
## The formula engine (Phase 4.4): a small, safe parser for rules formulas such as
## `1d8 + @str.mod + @prof`, `max(1, @con.mod)`, `floor(@level / 2)`, `(ceil(@rogue.level / 2))d6` or `4d6kh3`.
##
## It knows numbers, + - * /, brackets, dice (`NdS`, `dS`, `d%`, keep-highest/lowest `kh`/`kl`), references
## (`@name`, looked up in a Dictionary) and the functions max, min, floor, ceil, round and abs. Nothing else:
## Godot's Expression must never see text a user or a remote player typed, because it can call methods.
##
## Results:
## - `evaluate(text, refs)` gives a plain int when the formula has no dice (5e rounds down: each added
##   term is floored), and fails with code `has_dice` otherwise.
## - `resolve(text, refs)` gives the formula as a sum of terms for the dice roller (core/dice/, Phase 6):
##   `{"dice": [{"count", "sides", "sign", "keep", "keep_count", "label"}], "flat": [{"value", "label"}],
##   "constant": int, "deterministic": bool, "text": "2d6 + 5"}`. Dice may only be added or subtracted;
##   `2 * 1d6` or `max(1d4, 2)` are refused with a plain-English reason.
##
## References: a key in `refs` either flat (`{"str.mod": 3}`) or nested (`{"str": {"mod": 3}}`). `@str` on its
## own means the Strength modifier when `refs["str"]` is a Dictionary. Booleans count as 1 or 0.

const MAX_LENGTH := 240
const MAX_DEPTH := 24
const MAX_DICE := 1000
const MAX_SIDES := 1000
const FUNCTIONS := {"max": -1, "min": -1, "floor": 1, "ceil": 1, "round": 1, "abs": 1}  # -1: one or more arguments

## Friendly names for common references, for breakdown labels ("+3 Str").
const REF_LABELS := {
	"str": "Str", "dex": "Dex", "con": "Con", "int": "Int", "wis": "Wis", "cha": "Cha",
	"str.mod": "Str", "dex.mod": "Dex", "con.mod": "Con", "int.mod": "Int", "wis.mod": "Wis", "cha.mod": "Cha",
	"prof": "proficiency", "level": "level", "mod": "ability modifier", "slot": "slot level",
}


## Parses `text` into an AST (a plain Dictionary: `{"src": text, "ast": {...}}`). Fails with a reason.
static func parse(text: String) -> Result:
	var src := text.strip_edges()
	if src.is_empty():
		return _fail(&"empty", text, "is empty")
	if src.length() > MAX_LENGTH:
		return _fail(&"too_long", text, "is too long (keep it under %d characters)" % MAX_LENGTH)
	var toks := _tokenize(src)
	if not toks.ok:
		return _fail(toks.code, text, toks.message)
	var p := _Parser.new(src, toks.value)
	var r := p.expression(0)
	if not r.ok:
		return _fail(r.code, text, r.message)
	if not p.at_end():
		return _fail(&"unexpected", text, "has something unexpected at '%s'" % p.rest_text())
	return Result.success({"src": src, "ast": r.value})


## "" when `text` is a valid formula, otherwise the reason ("is missing a die size"), for validation messages.
static func problem(text: String) -> String:
	var r := parse(text)
	return "" if r.ok else String(r.details.get("reason", r.message))


## True when the formula rolls dice.
static func has_dice(text: String) -> bool:
	var r := parse(text)
	return r.ok and _contains_dice((r.value as Dictionary)["ast"])


## Every reference name used (without the @), in order of appearance.
static func references(text: String) -> PackedStringArray:
	var out := PackedStringArray()
	var r := parse(text)
	if r.ok:
		_collect_refs((r.value as Dictionary)["ast"], out)
	return out


## The value of a formula without dice, as an int (each added term rounds down).
static func evaluate(text: String, refs: Dictionary = {}) -> Result:
	var r := resolve(text, refs)
	if not r.ok:
		return r
	var res: Dictionary = r.value
	if not bool(res["deterministic"]):
		return Result.fail(&"has_dice", "\"%s\" rolls dice, so it has no fixed value. Roll it instead." % text.strip_edges(), {"resolved": res})
	return Result.success(int(res["constant"]))


## The formula as a sum of dice terms and flat terms (see the class description).
static func resolve(text: String, refs: Dictionary = {}) -> Result:
	var pr := parse(text)
	if not pr.ok:
		return pr
	var ast: Dictionary = (pr.value as Dictionary)["ast"]
	var terms: Array[Dictionary] = []
	_flatten(ast, 1, terms)
	var dice: Array[Dictionary] = []
	var flat: Array[Dictionary] = []
	var constant := 0
	for t: Dictionary in terms:
		var node: Dictionary = t["node"]
		var sign: int = t["sign"]
		if node["k"] == "dice":
			var count := int(node.get("count", 1))
			if node.has("count_node"):
				var cr := _eval(node["count_node"], refs, 0)
				if not cr.ok:
					return _with_text(cr, text)
				count = int(floorf(float(cr.value)))
			if count < 0:
				return _fail(&"negative_dice", text, "asks for a negative number of dice")
			if count > MAX_DICE:
				return _fail(&"too_many_dice", text, "rolls too many dice (the most is %d)" % MAX_DICE)
			if count == 0:
				continue
			dice.append({"count": count, "sides": int(node["sides"]), "sign": sign, "keep": String(node.get("keep", "")),
				"keep_count": int(node.get("keep_count", 0)), "label": String(node["src"])})
		elif _contains_dice(node):
			return _fail(&"dice_inside", text, "uses dice inside a function, a multiplication or a division; dice can only be added or subtracted (write 2d6, not 2 * 1d6)")
		else:
			var er := _eval(node, refs, 0)
			if not er.ok:
				return _with_text(er, text)
			var v := int(floorf(float(er.value) + 1e-9)) * sign
			constant += v
			flat.append({"value": v, "label": _label_for(node)})
	var out := {"dice": dice, "flat": flat, "constant": constant, "deterministic": dice.is_empty()}
	out["text"] = to_text(out)
	return Result.success(out)


## A resolved formula back as text: "2d6 + 1d4 + 5".
static func to_text(resolved: Dictionary) -> String:
	var bits: Array[String] = []
	for d: Dictionary in resolved.get("dice", []):
		var keep := ""
		if not String(d.get("keep", "")).is_empty():
			keep = "%s%d" % [d["keep"], int(d["keep_count"])]
		var term := "%dd%d%s" % [int(d["count"]), int(d["sides"]), keep]
		bits.append(("- " if int(d["sign"]) < 0 else "+ ") + term)
	var c := int(resolved.get("constant", 0))
	if c != 0 or bits.is_empty():
		bits.append(("- %d" if c < 0 else "+ %d") % absi(c))
	var s := " ".join(bits)
	if s.begins_with("+ "):
		s = s.substr(2)
	elif s.begins_with("- "):
		s = "-" + s.substr(2)
	return s


## The average of a resolved formula (keep-highest/lowest dice are counted exactly when small enough).
static func average(resolved: Dictionary) -> float:
	var total := float(resolved.get("constant", 0))
	for d: Dictionary in resolved.get("dice", []):
		total += _dice_average(d) * int(d["sign"])
	return total


## The lowest and highest results: [min, max].
static func bounds(resolved: Dictionary) -> Array[int]:
	var lo := int(resolved.get("constant", 0))
	var hi := lo
	for d: Dictionary in resolved.get("dice", []):
		var n := int(d["count"])
		if not String(d.get("keep", "")).is_empty():
			n = mini(n, int(d["keep_count"]))
		var dmin := n
		var dmax := n * int(d["sides"])
		if int(d["sign"]) < 0:
			lo -= dmax
			hi -= dmin
		else:
			lo += dmin
			hi += dmax
	return [lo, hi]


## The printed stat-block average ("7 (2d6)"): the formula's average, rounded down.
static func printed_average(text: String, refs: Dictionary = {}) -> Result:
	var r := resolve(text, refs)
	if not r.ok:
		return r
	return Result.success(int(floorf(average(r.value) + 1e-9)))


## A copy of a resolved formula with every dice count multiplied (critical hits double the dice).
static func scale_dice(resolved: Dictionary, factor: int) -> Dictionary:
	var out := resolved.duplicate(true)
	for d: Dictionary in out["dice"]:
		d["count"] = int(d["count"]) * factor
		if not String(d.get("keep", "")).is_empty():
			d["keep_count"] = int(d["keep_count"]) * factor
	out["text"] = to_text(out)
	return out


# ------------------------------------------------------------------------------------------------ internals

static func _fail(code: StringName, text: String, reason: String) -> Result:
	return Result.fail(code, "The formula '%s' %s." % [text.strip_edges(), reason], {"reason": reason})


static func _with_text(r: Result, text: String) -> Result:
	return _fail(r.code, text, r.message)


static func _tokenize(src: String) -> Result:
	var toks: Array[Dictionary] = []
	var i := 0
	var n := src.length()
	while i < n:
		var c := src[i]
		if c == " " or c == "\t":
			i += 1
			continue
		var start := i
		if c.is_valid_int() or c == "." or c == "d" or c == "D":
			# A number, optionally followed directly by a dice term: 12, 2.5, 2d6, d20, 4d6kh3, d%.
			var num := ""
			while i < n and (src[i].is_valid_int() or src[i] == "."):
				num += src[i]
				i += 1
			if i < n and (src[i] == "d" or src[i] == "D") and not (i + 1 < n and src[i + 1].to_lower() >= "a" and src[i + 1].to_lower() <= "z" and src[i + 1].to_lower() != "k"):
				if num.contains("."):
					return Result.fail(&"bad_dice", "has a dice count that isn't a whole number")
				i += 1
				var sides := ""
				if i < n and src[i] == "%":
					sides = "100"
					i += 1
				else:
					while i < n and src[i].is_valid_int():
						sides += src[i]
						i += 1
				if sides.is_empty():
					return Result.fail(&"missing_die_size", "is missing a die size")
				if int(sides) < 1:
					return Result.fail(&"bad_die_size", "has a die with %s sides" % sides)
				if int(sides) > MAX_SIDES:
					return Result.fail(&"bad_die_size", "has a die with too many sides (the most is %d)" % MAX_SIDES)
				var tok := {"t": "dice", "sides": int(sides), "src": src.substr(start, i - start)}
				if not num.is_empty():
					tok["count"] = int(num)
				if i + 1 < n and src[i].to_lower() == "k" and (src[i + 1].to_lower() == "h" or src[i + 1].to_lower() == "l"):
					var kind := "k" + src[i + 1].to_lower()
					i += 2
					var kn := ""
					while i < n and src[i].is_valid_int():
						kn += src[i]
						i += 1
					tok["keep"] = kind
					tok["keep_count"] = int(kn) if not kn.is_empty() else 1
					tok["src"] = src.substr(start, i - start)
				toks.append(tok)
				continue
			if num.is_empty():
				# A word starting with d (no function starts with d today, but keep the message clear).
				return Result.fail(&"unexpected", "has something unexpected at '%s'" % src.substr(start, 6))
			if num == "." or num.count(".") > 1:
				return Result.fail(&"bad_number", "has a number it can't read ('%s')" % num)
			toks.append({"t": "num", "v": num.to_float(), "src": num})
			continue
		if c == "@":
			i += 1
			var name := ""
			while i < n and (src[i].is_valid_identifier() or src[i].is_valid_int() or src[i] == "." or src[i] == "_"):
				name += src[i]
				i += 1
			name = name.trim_suffix(".")
			if name.is_empty():
				return Result.fail(&"bad_reference", "has an @ without a name after it")
			toks.append({"t": "ref", "name": name.to_lower(), "src": "@" + name})
			continue
		if c == "×" or (c == "x" and not (i + 1 < n and src[i + 1].to_lower() >= "a" and src[i + 1].to_lower() <= "z")):
			toks.append({"t": "*", "src": c})
			i += 1
			continue
		if c.to_lower() >= "a" and c.to_lower() <= "z":
			var word := ""
			while i < n and (src[i].to_lower() >= "a" and src[i].to_lower() <= "z"):
				word += src[i]
				i += 1
			word = word.to_lower()
			if not FUNCTIONS.has(word):
				return Result.fail(&"unknown_function", "uses '%s', which isn't a known function (use max, min, floor, ceil, round or abs)" % word)
			toks.append({"t": "fn", "name": word, "src": word})
			continue
		if c in ["+", "-", "*", "/", "(", ")", ","]:
			toks.append({"t": c, "src": c})
			i += 1
			continue
		return Result.fail(&"unexpected", "has something unexpected at '%s'" % src.substr(start, 6))
	return Result.success(toks)


static func _flatten(node: Dictionary, sign: int, out: Array[Dictionary]) -> void:
	var k: String = node["k"]
	if k == "bin" and (node["op"] == "+" or node["op"] == "-"):
		_flatten(node["a"], sign, out)
		_flatten(node["b"], sign * (1 if node["op"] == "+" else -1), out)
	elif k == "neg":
		_flatten(node["a"], -sign, out)
	elif k == "group":
		_flatten(node["a"], sign, out)
	else:
		out.append({"node": node, "sign": sign})


static func _contains_dice(node: Dictionary) -> bool:
	match String(node["k"]):
		"dice":
			return true
		"bin":
			return _contains_dice(node["a"]) or _contains_dice(node["b"])
		"neg", "group":
			return _contains_dice(node["a"])
		"call":
			for a: Dictionary in node["args"]:
				if _contains_dice(a):
					return true
	return false


static func _collect_refs(node: Dictionary, out: PackedStringArray) -> void:
	match String(node["k"]):
		"ref":
			if not out.has(String(node["name"])):
				out.append(String(node["name"]))
		"bin":
			_collect_refs(node["a"], out)
			_collect_refs(node["b"], out)
		"neg", "group":
			_collect_refs(node["a"], out)
		"call":
			for a: Dictionary in node["args"]:
				_collect_refs(a, out)
		"dice":
			if node.has("count_node"):
				_collect_refs(node["count_node"], out)


static func _eval(node: Dictionary, refs: Dictionary, depth: int) -> Result:
	if depth > MAX_DEPTH:
		return Result.fail(&"too_deep", "is nested too deeply")
	match String(node["k"]):
		"num":
			return Result.success(float(node["v"]))
		"ref":
			return _lookup(String(node["name"]), refs)
		"neg":
			var r := _eval(node["a"], refs, depth + 1)
			return Result.success(-float(r.value)) if r.ok else r
		"group":
			return _eval(node["a"], refs, depth + 1)
		"bin":
			var a := _eval(node["a"], refs, depth + 1)
			if not a.ok:
				return a
			var b := _eval(node["b"], refs, depth + 1)
			if not b.ok:
				return b
			var x := float(a.value)
			var y := float(b.value)
			match String(node["op"]):
				"+":
					return Result.success(x + y)
				"-":
					return Result.success(x - y)
				"*":
					return Result.success(x * y)
				"/":
					if y == 0.0:
						return Result.fail(&"divide_by_zero", "divides by zero")
					return Result.success(x / y)
		"call":
			var vals: Array[float] = []
			for a: Dictionary in node["args"]:
				var r := _eval(a, refs, depth + 1)
				if not r.ok:
					return r
				vals.append(float(r.value))
			match String(node["fn"]):
				"max":
					return Result.success(vals.max())
				"min":
					return Result.success(vals.min())
				"floor":
					return Result.success(floorf(vals[0]))
				"ceil":
					return Result.success(ceilf(vals[0]))
				"round":
					return Result.success(roundf(vals[0]))
				"abs":
					return Result.success(absf(vals[0]))
		"dice":
			return Result.fail(&"dice_inside", "uses dice where a fixed number is needed")
	return Result.fail(&"unexpected", "has something it can't work out")


static func _lookup(name: String, refs: Dictionary) -> Result:
	var v: Variant = null
	var found := false
	if refs.has(name):
		v = refs[name]
		found = true
	else:
		var node: Variant = refs
		found = true
		for part: String in name.split("."):
			if node is Dictionary and (node as Dictionary).has(part):
				node = (node as Dictionary)[part]
			else:
				found = false
				break
		if found:
			v = node
	if found and v is Dictionary and (v as Dictionary).has("mod"):
		v = (v as Dictionary)["mod"]  # @str means the Strength modifier
	if not found:
		return Result.fail(&"unknown_reference", "refers to @%s, which isn't known here" % name)
	match typeof(v):
		TYPE_INT, TYPE_FLOAT:
			return Result.success(float(v))
		TYPE_BOOL:
			return Result.success(1.0 if bool(v) else 0.0)
		TYPE_STRING:
			var s: String = v
			if s.is_valid_float():
				return Result.success(s.to_float())
	return Result.fail(&"bad_reference", "refers to @%s, which isn't a number (%s)" % [name, str(v)])


static func _label_for(node: Dictionary) -> String:
	if node["k"] == "ref":
		var name: String = node["name"]
		if REF_LABELS.has(name):
			return String(REF_LABELS[name])
		if name.ends_with(".level"):
			return "%s level" % name.trim_suffix(".level").capitalize()
		return name.replace(".", " ").capitalize()
	if node["k"] == "num":
		return ""
	return String(node.get("src", ""))


static func _dice_average(d: Dictionary) -> float:
	var n := int(d["count"])
	var s := int(d["sides"])
	var keep := String(d.get("keep", ""))
	if keep.is_empty():
		return n * (s + 1) / 2.0
	var kc := mini(int(d["keep_count"]), n)
	if pow(s, n) > 200000.0:
		return kc * (s + 1) / 2.0  # too many outcomes to count; a fair estimate
	var total := 0.0
	var count := 0
	var faces := PackedInt32Array()
	faces.resize(n)
	faces.fill(1)
	while true:
		var sorted := faces.duplicate()
		sorted.sort()
		var sum := 0
		for j in range(kc):
			sum += sorted[n - 1 - j] if keep == "kh" else sorted[j]
		total += sum
		count += 1
		var idx := 0
		while idx < n:
			faces[idx] += 1
			if faces[idx] <= s:
				break
			faces[idx] = 1
			idx += 1
		if idx >= n:
			break
	return total / count


class _Parser:
	extends RefCounted
	var src: String
	var toks: Array[Dictionary]
	var pos := 0

	func _init(text: String, tokens: Array[Dictionary]) -> void:
		src = text
		toks = tokens

	func at_end() -> bool:
		return pos >= toks.size()

	func rest_text() -> String:
		return String(toks[pos]["src"]) if pos < toks.size() else ""

	func peek() -> String:
		return String(toks[pos]["t"]) if pos < toks.size() else ""

	func expression(depth: int) -> Result:
		if depth > MAX_DEPTH:
			return Result.fail(&"too_deep", "is nested too deeply")
		var left := term(depth)
		if not left.ok:
			return left
		var node: Dictionary = left.value
		while peek() == "+" or peek() == "-":
			var op: String = toks[pos]["t"]
			pos += 1
			var right := term(depth)
			if not right.ok:
				return right
			node = {"k": "bin", "op": op, "a": node, "b": right.value, "src": _join(node, right.value, op)}
		return Result.success(node)

	func term(depth: int) -> Result:
		var left := unary(depth)
		if not left.ok:
			return left
		var node: Dictionary = left.value
		while peek() == "*" or peek() == "/":
			var op: String = toks[pos]["t"]
			pos += 1
			var right := unary(depth)
			if not right.ok:
				return right
			node = {"k": "bin", "op": op, "a": node, "b": right.value, "src": _join(node, right.value, op)}
		return Result.success(node)

	func unary(depth: int) -> Result:
		if peek() == "-" or peek() == "+":
			var op: String = toks[pos]["t"]
			pos += 1
			var inner := unary(depth + 1)
			if not inner.ok:
				return inner
			if op == "+":
				return inner
			return Result.success({"k": "neg", "a": inner.value, "src": "-" + String((inner.value as Dictionary)["src"])})
		return primary(depth)

	func primary(depth: int) -> Result:
		if depth > MAX_DEPTH:
			return Result.fail(&"too_deep", "is nested too deeply")
		if at_end():
			return Result.fail(&"ends_early", "ends too early: something is missing after the last sign")
		var t: Dictionary = toks[pos]
		match String(t["t"]):
			"num":
				pos += 1
				return Result.success({"k": "num", "v": float(t["v"]), "src": String(t["src"])})
			"dice":
				pos += 1
				var node := {"k": "dice", "sides": int(t["sides"]), "src": String(t["src"]), "count": int(t.get("count", 1))}
				if t.has("keep"):
					node["keep"] = t["keep"]
					node["keep_count"] = t["keep_count"]
				return Result.success(node)
			"ref":
				pos += 1
				return Result.success({"k": "ref", "name": String(t["name"]), "src": String(t["src"])})
			"fn":
				pos += 1
				var fn: String = t["name"]
				if peek() != "(":
					return Result.fail(&"bad_function", "uses %s without brackets: write %s(...)" % [fn, fn])
				pos += 1
				var args: Array[Dictionary] = []
				if peek() != ")":
					while true:
						var a := expression(depth + 1)
						if not a.ok:
							return a
						args.append(a.value)
						if peek() == ",":
							pos += 1
							continue
						break
				if peek() != ")":
					return Result.fail(&"unclosed", "has a bracket that's never closed")
				pos += 1
				var arity: int = FUNCTIONS[fn]
				if (arity == -1 and args.is_empty()) or (arity > 0 and args.size() != arity):
					return Result.fail(&"bad_arguments", "gives %s the wrong number of values (%s)" % [fn, "one or more" if arity == -1 else str(arity)])
				var arg_src: Array[String] = []
				for a: Dictionary in args:
					arg_src.append(String(a["src"]))
				return Result.success(_maybe_dice({"k": "call", "fn": fn, "args": args, "src": "%s(%s)" % [fn, ", ".join(arg_src)]}))
			"(":
				pos += 1
				var inner := expression(depth + 1)
				if not inner.ok:
					return inner
				if peek() != ")":
					return Result.fail(&"unclosed", "has a bracket that's never closed")
				pos += 1
				var g := {"k": "group", "a": inner.value, "src": "(%s)" % String((inner.value as Dictionary)["src"])}
				return Result.success(_maybe_dice(g))
			")":
				return Result.fail(&"unexpected", "has a closing bracket with no opening one")
		return Result.fail(&"unexpected", "has '%s' where a number, dice or @reference should be" % String(t["src"]))

	## `(expr)d6` and `max(1, x)d6`: a bracket or function followed directly by a die uses it as the dice count.
	func _maybe_dice(count_node: Dictionary) -> Dictionary:
		if pos < toks.size() and String(toks[pos]["t"]) == "dice" and not toks[pos].has("count"):
			var t: Dictionary = toks[pos]
			pos += 1
			var node := {"k": "dice", "sides": int(t["sides"]), "count_node": count_node, "src": String(count_node["src"]) + String(t["src"])}
			if t.has("keep"):
				node["keep"] = t["keep"]
				node["keep_count"] = t["keep_count"]
			return node
		return count_node

	func _join(a: Dictionary, b: Dictionary, op: String) -> String:
		return "%s %s %s" % [a["src"], op, b["src"]]
