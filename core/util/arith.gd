class_name Arith
extends RefCounted
## Safe arithmetic for number fields: "=12+3", "(8+2)*3", "-4", "7.5/2".
##
## Godot's Expression class can call methods, so it must never see text a user (or a remote player) typed.
## This parser only knows numbers, + - * / (also x and ×) and parentheses.

const MAX_LENGTH := 80
const MAX_DEPTH := 16


## The value of `text` (a leading "=" is allowed). Whole results come back as ints.
static func evaluate(text: String) -> Result:
	var src := text.strip_edges()
	if src.begins_with("="):
		src = src.substr(1).strip_edges()
	if src.is_empty():
		return Result.fail(&"empty", "Type a number, or a sum like =12+3.")
	if src.length() > MAX_LENGTH:
		return Result.fail(&"too_long", "That sum is too long. Keep it under %d characters." % MAX_LENGTH)
	var p := _Parser.new(src)
	var r := p.expression(0)
	if not r.ok:
		return r
	p.skip_spaces()
	if p.pos < src.length():
		return Result.fail(&"unexpected", "Didn't understand \"%s\" in that sum." % src.substr(p.pos, 6))
	var v: float = r.value
	if not is_finite(v):
		return Result.fail(&"not_finite", "That sum doesn't give a number (dividing by zero?).")
	if v == floorf(v) and absf(v) <= JsonUtil.MAX_SAFE_INT:
		return Result.success(int(v))
	return Result.success(v)


class _Parser:
	extends RefCounted
	var src: String
	var pos := 0

	func _init(text: String) -> void:
		src = text

	func skip_spaces() -> void:
		while pos < src.length() and src[pos] == " ":
			pos += 1

	func peek() -> String:
		skip_spaces()
		return src[pos] if pos < src.length() else ""

	func expression(depth: int) -> Result:
		var left := term(depth)
		if not left.ok:
			return left
		var v: float = left.value
		while peek() == "+" or peek() == "-":
			var op := src[pos]
			pos += 1
			var right := term(depth)
			if not right.ok:
				return right
			v = v + float(right.value) if op == "+" else v - float(right.value)
		return Result.success(v)

	func term(depth: int) -> Result:
		var left := factor(depth)
		if not left.ok:
			return left
		var v: float = left.value
		while peek() in ["*", "/", "x", "X", "×"]:
			var op := src[pos]
			pos += 1
			var right := factor(depth)
			if not right.ok:
				return right
			var rv: float = right.value
			if op == "/":
				if rv == 0.0:
					return Result.fail(&"divide_by_zero", "Can't divide by zero.")
				v /= rv
			else:
				v *= rv
		return Result.success(v)

	func factor(depth: int) -> Result:
		if depth > MAX_DEPTH:
			return Result.fail(&"too_deep", "Too many brackets in that sum.")
		var ch := peek()
		if ch == "+" or ch == "-":
			pos += 1
			var inner := factor(depth + 1)
			if not inner.ok:
				return inner
			return Result.success(-float(inner.value) if ch == "-" else float(inner.value))
		if ch == "(":
			pos += 1
			var inner := expression(depth + 1)
			if not inner.ok:
				return inner
			if peek() != ")":
				return Result.fail(&"unclosed", "A bracket was opened but never closed.")
			pos += 1
			return inner
		return number()

	func number() -> Result:
		skip_spaces()
		var start := pos
		var seen_dot := false
		while pos < src.length():
			var c := src[pos]
			if c == "." and not seen_dot:
				seen_dot = true
			elif not c.is_valid_int():
				break
			pos += 1
		var digits := src.substr(start, pos - start)
		if digits.is_empty() or digits == ".":
			return Result.fail(&"expected_number", "Expected a number%s." % ((" at \"%s\"" % src.substr(start, 6)) if start < src.length() else " at the end"))
		return Result.success(digits.to_float())
