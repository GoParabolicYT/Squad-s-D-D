class_name JsonSchema
extends RefCounted
## A small JSON Schema checker for Lantern's own file formats (core/save/schemas/*.schema.json), so the
## documented formats and the files actually written can't drift apart (tests check every file the Vault
## writes). It understands the parts those schemas use: type, properties, required, additionalProperties,
## items, enum, const, minimum, maximum, minLength, maxLength, pattern, minItems, maxItems, $ref to
## "#/$defs/...", and anyOf.

const DIR := "res://core/save/schemas/"


## Problems with `data` against the schema file `schema_name` ("campaign_manifest"), as
## "path: what's wrong" lines. Empty when it fits.
static func check_file(data: Variant, schema_name: String) -> PackedStringArray:
	var schema := load_schema(schema_name)
	if schema.is_empty():
		return PackedStringArray(["the schema %s couldn't be read" % schema_name])
	return check(data, schema, schema)


static func load_schema(schema_name: String) -> Dictionary:
	var path := DIR + schema_name + ".schema.json"
	if not FileAccess.file_exists(path):
		return {}
	var r := JsonUtil.parse_object(FileAccess.get_file_as_string(path))
	return r.value if r.ok else {}


static func check(data: Variant, schema: Dictionary, root: Dictionary, path: String = "$") -> PackedStringArray:
	var out := PackedStringArray()
	if schema.has("$ref"):
		var ref := String(schema["$ref"])
		var target: Variant = root
		for part in ref.trim_prefix("#/").split("/"):
			target = (target as Dictionary).get(part, {}) if target is Dictionary else {}
		return check(data, target as Dictionary if target is Dictionary else {}, root, path)
	if schema.has("anyOf"):
		var any_ok := false
		for option: Variant in schema["anyOf"]:
			if check(data, option as Dictionary, root, path).is_empty():
				any_ok = true
				break
		if not any_ok:
			out.append("%s: matches none of the allowed shapes" % path)
			return out
	if schema.has("type") and not _type_ok(data, schema["type"]):
		out.append("%s: should be %s" % [path, str(schema["type"])])
		return out
	if schema.has("const") and not _equal(data, schema["const"]):
		out.append("%s: should be %s" % [path, JSON.stringify(schema["const"])])
	if schema.has("enum"):
		var found := false
		for option: Variant in schema["enum"]:
			found = found or _equal(data, option)
		if not found:
			out.append("%s: %s isn't one of %s" % [path, JSON.stringify(data), JSON.stringify(schema["enum"])])
	if data is int or data is float:
		var n := float(data)
		if schema.has("minimum") and n < float(schema["minimum"]):
			out.append("%s: below %s" % [path, str(schema["minimum"])])
		if schema.has("maximum") and n > float(schema["maximum"]):
			out.append("%s: above %s" % [path, str(schema["maximum"])])
	if data is String:
		var s := String(data)
		if schema.has("minLength") and s.length() < int(schema["minLength"]):
			out.append("%s: shorter than %d" % [path, int(schema["minLength"])])
		if schema.has("maxLength") and s.length() > int(schema["maxLength"]):
			out.append("%s: longer than %d" % [path, int(schema["maxLength"])])
		if schema.has("pattern") and RegEx.create_from_string(String(schema["pattern"])).search(s) == null:
			out.append("%s: \"%s\" doesn't match %s" % [path, s.left(40), schema["pattern"]])
	if data is Array:
		var a: Array = data
		if schema.has("minItems") and a.size() < int(schema["minItems"]):
			out.append("%s: fewer than %d items" % [path, int(schema["minItems"])])
		if schema.has("maxItems") and a.size() > int(schema["maxItems"]):
			out.append("%s: more than %d items" % [path, int(schema["maxItems"])])
		if schema.get("items") is Dictionary:
			for i in range(a.size()):
				out.append_array(check(a[i], schema["items"] as Dictionary, root, "%s[%d]" % [path, i]))
	if data is Dictionary:
		var d: Dictionary = data
		var props: Dictionary = schema.get("properties", {})
		for key: Variant in schema.get("required", []):
			if not d.has(key):
				out.append("%s: missing \"%s\"" % [path, key])
		for key: Variant in d:
			if props.has(key):
				out.append_array(check(d[key], props[key] as Dictionary, root, "%s.%s" % [path, key]))
			elif schema.get("additionalProperties") is bool and not bool(schema["additionalProperties"]):
				out.append("%s: unexpected \"%s\"" % [path, key])
			elif schema.get("additionalProperties") is Dictionary:
				out.append_array(check(d[key], schema["additionalProperties"] as Dictionary, root, "%s.%s" % [path, key]))
	return out


static func _type_ok(data: Variant, wanted: Variant) -> bool:
	if wanted is Array:
		for w: Variant in wanted:
			if _type_ok(data, w):
				return true
		return false
	match String(wanted):
		"object":
			return data is Dictionary
		"array":
			return data is Array
		"string":
			return data is String
		"integer":
			return data is int
		"number":
			return data is int or data is float
		"boolean":
			return data is bool
		"null":
			return data == null
	return false


static func _equal(a: Variant, b: Variant) -> bool:
	if (a is int or a is float) and (b is int or b is float):
		return float(a) == float(b)
	return typeof(a) == typeof(b) and a == b
