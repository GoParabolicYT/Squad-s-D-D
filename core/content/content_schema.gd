class_name ContentSchema
extends RefCounted
## Checks JSON data against the schemas in content/schemas/ (Phases 2.12 and 4.2), and says what's wrong in
## plain English, naming the field the way a person would ("damage formula", "casting time").
##
## Supports the subset of JSON Schema the content schemas use: type, properties, required,
## additionalProperties, propertyNames, items, minItems, maxItems, uniqueItems, enum, const, minimum,
## maximum, minLength, maxLength, pattern, anyOf, $ref (inside a file and across files in the folder),
## title, plus Lantern's extensions:
## - `format: "formula"`: the text must parse with the formula engine (core/rules/formula.gd);
## - `x-ref: "<type>"`: the value names an entry of that type; collected for a later reference check;
## - `x-switch: {"on": "kind", "cases": {...}}`: pick the schema by the value of a field.
##
## An issue is `{"path": "damage[0].formula", "label": "damage formula", "message": "damage formula '2d' is
## missing a die size", "code": &"formula"}`. Callers put the entry's name in front.

const SCHEMA_DIR := "res://content/schemas"

var _dir: String
var _schemas: Dictionary[String, Dictionary] = {}
var _regex_cache: Dictionary[String, RegEx] = {}
var load_errors: PackedStringArray = PackedStringArray()


func _init(schema_dir: String = SCHEMA_DIR) -> void:
	_dir = schema_dir


## The schema file `name` ("spell.schema.json"), loaded once. Empty when it doesn't exist.
func schema(name: String) -> Dictionary:
	if _schemas.has(name):
		return _schemas[name]
	var r := JsonUtil.read_file(_dir.path_join(name))
	var s: Dictionary = {}
	if r.ok and r.value is Dictionary:
		s = r.value
	else:
		load_errors.append("Couldn't read the schema %s: %s" % [name, r.message])
	_schemas[name] = s
	return s


func has_schema(name: String) -> bool:
	return not schema(name).is_empty()


## Checks `value` against the schema file `file` ("spell.schema.json"). Returns the issues and fills
## `refs_out` with every x-ref found: {"path", "label", "type", "id"}.
func validate(value: Variant, file: String, refs_out: Array[Dictionary] = []) -> Array[Dictionary]:
	var issues: Array[Dictionary] = []
	var root := schema(file)
	if root.is_empty():
		issues.append({"path": "", "label": "", "message": "there's no schema called %s" % file, "code": &"no_schema"})
		return issues
	_check(value, root, file, "", String(root.get("title", "")), issues, refs_out, 0)
	return issues


# ------------------------------------------------------------------------------------------------ internals

func _check(v: Variant, s: Dictionary, file: String, path: String, label: String, issues: Array[Dictionary], refs: Array[Dictionary], depth: int) -> void:
	if depth > 64:
		return
	if s.has("title"):
		label = String(s["title"])
	if s.has("$ref"):
		var target := _resolve(String(s["$ref"]), file)
		if target.is_empty():
			issues.append(_issue(path, label, "the schema points at %s, which doesn't exist" % s["$ref"], &"bad_schema"))
			return
		var ts: Dictionary = target["schema"]
		if s.has("title") and ts.has("title"):
			ts = ts.duplicate()  # the title beside a $ref ("damage formula") beats the shared one ("formula")
			ts["title"] = label
		_check(v, ts, String(target["file"]), path, String(ts.get("title", label)), issues, refs, depth + 1)
	if s.has("x-switch"):
		var sw: Dictionary = s["x-switch"]
		var on := String(sw.get("on", ""))
		var cases: Dictionary = sw.get("cases", {})
		var key: Variant = (v as Dictionary).get(on) if v is Dictionary else null
		if key == null or not cases.has(String(key)):
			issues.append(_issue(_join(path, on), on, "%s should be one of %s%s" % [on, _list(cases.keys()), (" (it's '%s')" % str(key)) if key != null else " (it's missing)"], &"enum"))
			return
		_check(v, cases[String(key)], file, path, label, issues, refs, depth + 1)
		return
	if s.has("type") and not _type_matches(v, s["type"]):
		issues.append(_issue(path, label, "%s should be %s, not %s" % [label, _type_words(s["type"]), _show(v)], &"type"))
		return
	if s.has("const") and not _same(v, s["const"]):
		issues.append(_issue(path, label, "%s should be '%s'" % [label, str(s["const"])], &"const"))
	if s.has("enum") and not _in_enum(v, s["enum"]):
		var options: Array = s["enum"]
		var hint := _closest(str(v), options)
		issues.append(_issue(path, label, "%s '%s' isn't one of the choices%s" % [label, str(v), (" (did you mean '%s'?)" % hint) if not hint.is_empty() else (": " + _list(options)) if options.size() <= 8 else ""], &"enum"))
	if s.has("anyOf"):
		_check_any_of(v, s["anyOf"], file, path, label, issues, refs, depth)
	match typeof(v):
		TYPE_STRING:
			_check_string(v, s, path, label, issues, refs)
		TYPE_INT, TYPE_FLOAT:
			var x := float(v)
			if s.has("minimum") and x < float(s["minimum"]):
				issues.append(_issue(path, label, "%s should be at least %s (it's %s)" % [label, _num(s["minimum"]), _num(v)], &"minimum"))
			if s.has("maximum") and x > float(s["maximum"]):
				issues.append(_issue(path, label, "%s should be at most %s (it's %s)" % [label, _num(s["maximum"]), _num(v)], &"maximum"))
		TYPE_ARRAY:
			var a: Array = v
			if s.has("minItems") and a.size() < int(s["minItems"]):
				issues.append(_issue(path, label, "%s needs at least %d item%s (it has %d)" % [label, int(s["minItems"]), "" if int(s["minItems"]) == 1 else "s", a.size()], &"min_items"))
			if s.has("maxItems") and a.size() > int(s["maxItems"]):
				issues.append(_issue(path, label, "%s can have at most %d items (it has %d)" % [label, int(s["maxItems"]), a.size()], &"max_items"))
			if bool(s.get("uniqueItems", false)):
				var seen := {}
				for item: Variant in a:
					var key := JSON.stringify(item)
					if seen.has(key):
						issues.append(_issue(path, label, "%s lists %s twice" % [label, _show(item)], &"duplicate"))
						break
					seen[key] = true
			if s.has("items"):
				var item_schema: Dictionary = s["items"]
				var item_label := String(item_schema.get("title", label))
				for i in range(a.size()):
					_check(a[i], item_schema, file, "%s[%d]" % [path, i], item_label, issues, refs, depth + 1)
		TYPE_DICTIONARY:
			_check_object(v, s, file, path, label, issues, refs, depth)


func _check_string(text: String, s: Dictionary, path: String, label: String, issues: Array[Dictionary], refs: Array[Dictionary]) -> void:
	if s.has("minLength") and text.length() < int(s["minLength"]):
		issues.append(_issue(path, label, ("%s is empty" % label) if text.is_empty() else ("%s is too short" % label), &"min_length"))
	if s.has("maxLength") and text.length() > int(s["maxLength"]):
		issues.append(_issue(path, label, "%s is too long (at most %d characters)" % [label, int(s["maxLength"])], &"max_length"))
	if s.has("pattern") and not text.is_empty():
		var re := _regex(String(s["pattern"]))
		if re != null and re.search(text) == null:
			var why := "should use only lowercase letters, digits and underscores" if String(s["pattern"]).begins_with("^[a-z0-9]") else "isn't in the expected form"
			issues.append(_issue(path, label, "%s '%s' %s" % [label, text, why], &"pattern"))
	if String(s.get("format", "")) == "formula" and not text.is_empty():
		var problem := Formula.problem(text)
		if not problem.is_empty():
			issues.append(_issue(path, label, "%s '%s' %s" % [label, text, problem], &"formula"))
	if s.has("x-ref"):
		refs.append({"path": path, "label": label, "type": String(s["x-ref"]), "id": text})


func _check_object(d: Dictionary, s: Dictionary, file: String, path: String, label: String, issues: Array[Dictionary], refs: Array[Dictionary], depth: int) -> void:
	var props: Dictionary = s.get("properties", {})
	for req: Variant in s.get("required", []):
		if not d.has(req):
			var sub: Dictionary = props.get(req, {})
			var req_label := _prop_label(String(req), sub, file)
			issues.append(_issue(_join(path, String(req)), req_label, "%s is missing" % req_label, &"required"))
	for key: Variant in d:
		var k := String(key)
		if s.has("propertyNames"):
			var before := issues.size()
			_check(k, s["propertyNames"], file, _join(path, k), "key", issues, refs, depth + 1)
			if issues.size() > before:
				continue
		if props.has(k):
			var sub: Dictionary = props[k]
			_check(d[key], sub, file, _join(path, k), _prop_label(k, sub, file), issues, refs, depth + 1)
		elif s.has("additionalProperties"):
			var extra: Variant = s["additionalProperties"]
			if extra is bool and not bool(extra):
				var hint := _closest(k, props.keys())
				issues.append(_issue(_join(path, k), k, "'%s' isn't a known %s field%s" % [k, label.to_lower() if not label.is_empty() else "", (" (did you mean '%s'?)" % hint) if not hint.is_empty() else ""], &"unknown_field"))
			elif extra is Dictionary:
				_check(d[key], extra, file, _join(path, k), "%s %s" % [label, k], issues, refs, depth + 1)


func _check_any_of(v: Variant, options: Array, file: String, path: String, label: String, issues: Array[Dictionary], refs: Array[Dictionary], depth: int) -> void:
	var best: Array[Dictionary] = []
	var best_refs: Array[Dictionary] = []
	var best_score := -1
	for opt: Variant in options:
		var o: Dictionary = opt
		var tmp: Array[Dictionary] = []
		var tmp_refs: Array[Dictionary] = []
		_check(v, o, file, path, label, tmp, tmp_refs, depth + 1)
		if tmp.is_empty():
			refs.append_array(tmp_refs)
			return
		# Report the option whose type fits the value: its problems are the useful ones.
		var score := 1 if _option_type_fits(v, o, file) else 0
		if score > best_score:
			best_score = score
			best = tmp
			best_refs = tmp_refs
	if best_score > 0:
		issues.append_array(best)
	else:
		var kinds: Array[String] = []
		for opt: Variant in options:
			kinds.append(_option_words(opt, file))
		issues.append(_issue(path, label, "%s should be %s, not %s" % [label, " or ".join(kinds), _show(v)], &"type"))


func _option_type_fits(v: Variant, o: Dictionary, file: String) -> bool:
	var s := o
	var f := file
	var guard := 0
	while s.has("$ref") and not s.has("type") and guard < 8:
		var t := _resolve(String(s["$ref"]), f)
		if t.is_empty():
			return false
		s = t["schema"]
		f = t["file"]
		guard += 1
	if s.has("type"):
		return _type_matches(v, s["type"])
	if s.has("anyOf"):
		for sub: Variant in s["anyOf"]:
			if _option_type_fits(v, sub, f):
				return true
	return false


func _option_words(o: Variant, file: String) -> String:
	var s: Dictionary = o
	var guard := 0
	var f := file
	while s.has("$ref") and not s.has("type") and guard < 8:
		var t := _resolve(String(s["$ref"]), f)
		if t.is_empty():
			break
		s = t["schema"]
		f = t["file"]
		guard += 1
	return _type_words(s.get("type", "something else"))


## {"schema": Dictionary, "file": String}, or {} when the reference doesn't resolve.
func _resolve(ref: String, current_file: String) -> Dictionary:
	var file := ref.get_slice("#", 0)
	var frag := ref.substr(ref.find("#") + 1) if ref.contains("#") else ""
	if file.is_empty():
		file = current_file
	var node: Variant = schema(file)
	for part: String in frag.split("/", false):
		if node is Dictionary and (node as Dictionary).has(part):
			node = (node as Dictionary)[part]
		else:
			return {}
	if not (node is Dictionary):
		return {}
	return {"schema": node, "file": file}


func _prop_label(key: String, sub: Dictionary, file: String) -> String:
	if sub.has("title"):
		return String(sub["title"])
	if sub.has("$ref"):
		var t := _resolve(String(sub["$ref"]), file)
		if not t.is_empty() and (t["schema"] as Dictionary).has("title"):
			return String((t["schema"] as Dictionary)["title"])
	return key.replace("_", " ")


func _type_matches(v: Variant, t: Variant) -> bool:
	if t is Array:
		for one: Variant in t:
			if _type_matches(v, one):
				return true
		return false
	match String(t):
		"object":
			return v is Dictionary
		"array":
			return v is Array
		"string":
			return v is String or v is StringName
		"integer":
			return typeof(v) == TYPE_INT or (typeof(v) == TYPE_FLOAT and is_finite(float(v)) and float(v) == floorf(float(v)))
		"number":
			return typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT
		"boolean":
			return typeof(v) == TYPE_BOOL
		"null":
			return v == null
	return true


func _type_words(t: Variant) -> String:
	if t is Array:
		var words: Array[String] = []
		for one: Variant in t:
			words.append(_type_words(one))
		return " or ".join(words)
	match String(t):
		"object":
			return "a group of fields"
		"array":
			return "a list"
		"string":
			return "text"
		"integer":
			return "a whole number"
		"number":
			return "a number"
		"boolean":
			return "true or false"
		"null":
			return "empty"
	return String(t)


func _in_enum(v: Variant, options: Array) -> bool:
	for o: Variant in options:
		if _same(v, o):
			return true
	return false


func _same(a: Variant, b: Variant) -> bool:
	if (typeof(a) == TYPE_INT or typeof(a) == TYPE_FLOAT) and (typeof(b) == TYPE_INT or typeof(b) == TYPE_FLOAT):
		return float(a) == float(b)
	if typeof(a) != typeof(b):
		return false
	return a == b


func _closest(word: String, options: Array) -> String:
	var best := ""
	var best_score := 0.0
	for o: Variant in options:
		var cand := str(o)
		var score := word.to_lower().similarity(cand.to_lower())
		if score > best_score:
			best_score = score
			best = cand
	return best if best_score >= 0.55 else ""


func _regex(pattern: String) -> RegEx:
	if not _regex_cache.has(pattern):
		_regex_cache[pattern] = RegEx.create_from_string(pattern)
	return _regex_cache[pattern]


func _issue(path: String, label: String, message: String, code: StringName) -> Dictionary:
	return {"path": path, "label": label, "message": message, "code": code}


static func _join(path: String, key: String) -> String:
	return key if path.is_empty() else "%s.%s" % [path, key]


static func _list(items: Array) -> String:
	var words: Array[String] = []
	for i: Variant in items:
		words.append(str(i))
	return ", ".join(words)


static func _num(v: Variant) -> String:
	if typeof(v) == TYPE_FLOAT and float(v) == floorf(float(v)):
		return str(int(v))
	return str(v)


static func _show(v: Variant) -> String:
	match typeof(v):
		TYPE_NIL:
			return "empty"
		TYPE_STRING, TYPE_STRING_NAME:
			return "'%s'" % str(v)
		TYPE_DICTIONARY:
			return "a group of fields"
		TYPE_ARRAY:
			return "a list"
		TYPE_BOOL:
			return "true" if bool(v) else "false"
	return _num(v)
