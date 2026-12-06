class_name Result
extends RefCounted
## The outcome of something that can fail: a value, or a plain-English reason it didn't work.
##
## `message` is written for the person at the table, not for a programmer: say what happened and what to
## do next ("The counter can't go above 999."). `code` is the stable, machine-readable id that logic and
## tests check.

var ok: bool = false
var value: Variant = null
var code: StringName = &""
var message: String = ""
var details: Dictionary = {}


static func success(v: Variant = null) -> Result:
	var r := Result.new()
	r.ok = true
	r.value = v
	return r


static func fail(error_code: StringName, plain_message: String, extra: Dictionary = {}) -> Result:
	var r := Result.new()
	r.ok = false
	r.code = error_code
	r.message = plain_message
	r.details = extra
	return r


func is_err() -> bool:
	return not ok


## The value when this succeeded, otherwise `fallback`.
func value_or(fallback: Variant) -> Variant:
	return value if ok else fallback


func _to_string() -> String:
	return ("Ok(%s)" % [value]) if ok else ("Err(%s: %s)" % [code, message])
