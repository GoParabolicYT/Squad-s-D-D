class_name DiceSchema
extends RefCounted
## Checks data against the dice JSON schemas (core/dice/schemas/, game/dice/data/*.schema.json), so the network,
## the UI and imported dice sets all agree on one shape.
##
## Supports the subset of JSON Schema the dice schemas use: type (also a list), enum, const, minimum, maximum,
## minLength, maxLength, pattern, properties, required, additionalProperties (bool or schema), items, minItems,
## maxItems, and $ref to "#/$defs/<name>". "integer" means a real int: 3.0 fails (JSON loaders must restore ints).

const MAX_ERRORS := 8


## Loads a schema file (a res:// path inside the project). Value: the schema Dictionary.
static func load_schema(path: String) -> Result:
	return JsonUtil.read_file(path)


## Every problem found, as "path: what's wrong" lines; empty when `data` fits.
static func check(data: Variant, schema: Dictionary) -> PackedStringArray:
	var errors := PackedStringArray()
	_check(data, schema, schema, "$", errors)
	return errors


## check() as a Result: success, or a plain-English failure listing the first problems.
static func validate(data: Variant, schema: Dictionary, what: String = "This data") -> Result:
	var errors := check(data, schema)
	if errors.is_empty():
		return Result.success(data)
	return Result.fail(&"schema", "%s isn't in the right shape: %s." % [what, "; ".join(errors.slice(0, 3))], {"errors": errors})


static func _check(v: Variant, s: Dictionary, root: Dictionary, path: String, errors: PackedStringArray) -> void:
	if errors.size() >= MAX_ERRORS:
		return
	if s.has("$ref"):
		var ref := String(s["$ref"])
		var defs: Dictionary = root.get("$defs", {})
		var target: Variant = defs.get(ref.trim_prefix("#/$defs/"), null)
		if not ref.begins_with("#/$defs/") or not (target is Dictionary):
			errors.append("%s: unknown schema reference %s" % [path, ref])
			return
		_check(v, target, root, path, errors)
		return
	if s.has("type"):
		var types: Array = s["type"] if s["type"] is Array else [s["type"]]
		var fits := false
		for t: Variant in types:
			fits = fits or _is_type(v, String(t))
		if not fits:
			errors.append("%s should be %s" % [path, " or ".join(PackedStringArray(types))])
			return
	if s.has("const") and not _equal(v, s["const"]):
		errors.append("%s should be %s" % [path, JSON.stringify(s["const"])])
	if s.has("enum"):
		var found := false
		for option: Variant in s["enum"]:
			found = found or _equal(v, option)
		if not found:
			errors.append("%s should be one of %s" % [path, JSON.stringify(s["enum"])])
	if v is int or v is float:
		var n := float(v)
		if s.has("minimum") and n < float(s["minimum"]):
			errors.append("%s should be at least %s" % [path, str(s["minimum"])])
		if s.has("maximum") and n > float(s["maximum"]):
			errors.append("%s should be at most %s" % [path, str(s["maximum"])])
	if v is String:
		var text: String = v
		if s.has("minLength") and text.length() < int(s["minLength"]):
			errors.append("%s is too short" % path)
		if s.has("maxLength") and text.length() > int(s["maxLength"]):
			errors.append("%s is too long (at most %d characters)" % [path, int(s["maxLength"])])
		if s.has("pattern") and RegEx.create_from_string(String(s["pattern"])).search(text) == null:
			errors.append("%s isn't in the right format" % path)
	if v is Array:
		var arr: Array = v
		if s.has("minItems") and arr.size() < int(s["minItems"]):
			errors.append("%s needs at least %d items" % [path, int(s["minItems"])])
		if s.has("maxItems") and arr.size() > int(s["maxItems"]):
			errors.append("%s has too many items (at most %d)" % [path, int(s["maxItems"])])
		if s.get("items") is Dictionary:
			for i in range(arr.size()):
				_check(arr[i], s["items"], root, "%s[%d]" % [path, i], errors)
	if v is Dictionary:
		var obj: Dictionary = v
		for key: Variant in s.get("required", []):
			if not obj.has(key):
				errors.append("%s is missing \"%s\"" % [path, String(key)])
		var props: Dictionary = s.get("properties", {})
		var extra: Variant = s.get("additionalProperties", true)
		for key: Variant in obj:
			var child_path := "%s.%s" % [path, String(key)]
			if props.has(key):
				_check(obj[key], props[key], root, child_path, errors)
			elif extra is bool and not bool(extra):
				errors.append("%s isn't allowed here" % child_path)
			elif extra is Dictionary:
				_check(obj[key], extra, root, child_path, errors)


static func _is_type(v: Variant, t: String) -> bool:
	match t:
		"object":
			return v is Dictionary
		"array":
			return v is Array
		"string":
			return v is String or v is StringName
		"integer":
			return v is int
		"number":
			return v is int or v is float
		"boolean":
			return v is bool
		"null":
			return v == null
	return false


static func _equal(a: Variant, b: Variant) -> bool:
	if (a is int or a is float) and (b is int or b is float):
		return float(a) == float(b)
	if (a is String or a is StringName) and (b is String or b is StringName):
		return String(a) == String(b)
	return typeof(a) == typeof(b) and a == b
