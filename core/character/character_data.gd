class_name CharacterData
extends RefCounted
## The character record and the small pure helpers everything else in core/character uses (Phase 5).
##
## A record is {"id", "sheet", "meta"} (core/character/data/record_defaults.json):
## - sheet: the rules data, exactly content/schemas/character.schema.json (CharacterRules computes every
##   derived number from it, so each one explains itself);
## - meta: Lantern's own: owner, status, appearance, custom counters, notes, locks, pending requests, audit.
##
## Every change is a list of ops on the record, so one event type covers every change, undo is exact, and
## the audit trail reads the same everywhere:
##   {"p": "sheet/hp/current", "from": 12, "to": 5}    set (a missing value is null; "to": null erases)
##   {"p": "sheet/xp", "add": 300}                       relative change (safe when others act in between)

const DATA_DIR := "res://core/character/data/"
const ABILITIES: Array[String] = ["str", "dex", "con", "int", "wis", "cha"]
const ABILITY_LABELS := {"str": "Strength", "dex": "Dexterity", "con": "Constitution", "int": "Intelligence", "wis": "Wisdom", "cha": "Charisma"}
const ABILITY_SHORT := {"str": "STR", "dex": "DEX", "con": "CON", "int": "INT", "wis": "WIS", "cha": "CHA"}

static var _cache: Dictionary = {}


## A data file from core/character/data/ (cached). Missing or broken files give {} and an engine error.
static func data(file_name: String) -> Dictionary:
	if _cache.has(file_name):
		return _cache[file_name]
	var r := JsonUtil.read_file(DATA_DIR + file_name + ".json")
	var d: Dictionary = {}
	if r.ok and r.value is Dictionary:
		d = r.value
	else:
		push_error("Character data file %s couldn't be read." % file_name)
	_cache[file_name] = d
	return d


static func progression() -> Dictionary:
	return data("progression")


static func policy_defaults() -> Dictionary:
	var d := data("policy_defaults").duplicate(true)
	d.erase("about")
	return d


# ------------------------------------------------------------------------------------------------ records

## A fresh record with every default filled in. `sheet` may be partial.
static func new_record(id: String, sheet: Dictionary = {}, owner: String = "") -> Dictionary:
	var rec := {"id": id, "sheet": sheet.duplicate(true), "meta": {"owner": owner}}
	return normalize(rec)


## Fills in every missing default (never overwrites), and keeps sheet.id equal to the record id.
static func normalize(record: Dictionary) -> Dictionary:
	var defaults: Dictionary = data("record_defaults")
	var out := record.duplicate(true)
	if not (out.get("sheet") is Dictionary):
		out["sheet"] = {}
	if not (out.get("meta") is Dictionary):
		out["meta"] = {}
	_fill(out["sheet"], defaults.get("sheet", {}))
	_fill(out["meta"], defaults.get("meta", {}))
	var sheet: Dictionary = out["sheet"]
	if out.has("id"):
		sheet["id"] = String(out["id"])
	var used: Array = (sheet["spellcasting"] as Dictionary).get("slots_used", [])
	while used.size() < 9:
		used.append(0)
	(sheet["spellcasting"] as Dictionary)["slots_used"] = used
	return out


static func _fill(target: Dictionary, defaults: Dictionary) -> void:
	for k: Variant in defaults:
		if not target.has(k):
			target[k] = defaults[k].duplicate(true) if (defaults[k] is Dictionary or defaults[k] is Array) else defaults[k]
		elif target[k] is Dictionary and defaults[k] is Dictionary:
			_fill(target[k], defaults[k])


static func status_label(status: String) -> String:
	return String((data("record_defaults").get("status_labels", {}) as Dictionary).get(status, status.capitalize()))


# ------------------------------------------------------------------------------------------------ paths and ops

static func read(root: Variant, path: String, default: Variant = null) -> Variant:
	var node: Variant = root
	for key in path.split("/", false):
		if node is Dictionary:
			if not (node as Dictionary).has(key):
				return default
			node = (node as Dictionary)[key]
		elif node is Array and key.is_valid_int():
			var i := key.to_int()
			if i < 0 or i >= (node as Array).size():
				return default
			node = (node as Array)[i]
		else:
			return default
	return node


## Writes `value` at `path`, making dictionaries on the way. A null value erases the key. A number steps into an
## existing list ("sheet/inventory/0/effects", "sheet/classes/0/subclass"); list entries are never added or
## removed this way (set the whole list for that), so undo stays exact.
static func write(root: Dictionary, path: String, value: Variant) -> void:
	var keys := path.split("/", false)
	if keys.is_empty():
		return
	var node: Variant = root
	for i in range(keys.size() - 1):
		var k := keys[i]
		if node is Array:
			var arr: Array = node
			if not k.is_valid_int() or k.to_int() < 0 or k.to_int() >= arr.size():
				return
			if not (arr[k.to_int()] is Dictionary or arr[k.to_int()] is Array):
				arr[k.to_int()] = {}
			node = arr[k.to_int()]
			continue
		var d: Dictionary = node
		var into_list := d.get(k) is Array and keys[i + 1].is_valid_int()
		if not (d.get(k) is Dictionary) and not into_list:
			d[k] = {}
		node = d[k]
	var last := keys[keys.size() - 1]
	var copy: Variant = value.duplicate(true) if (value is Dictionary or value is Array) else value
	if node is Array:
		var list: Array = node
		if last.is_valid_int() and last.to_int() >= 0 and last.to_int() < list.size():
			list[last.to_int()] = copy
		return
	var dict: Dictionary = node
	if value == null:
		dict.erase(last)
	else:
		dict[last] = copy


## A set op from what's there now to `value` (deep copies, so the state is never shared with the event).
static func set_op(root: Dictionary, path: String, value: Variant) -> Dictionary:
	var current: Variant = read(root, path)
	return {"p": path, "from": _copy(current), "to": _copy(value)}


static func add_op(path: String, amount: int) -> Dictionary:
	return {"p": path, "add": amount}


static func _copy(v: Variant) -> Variant:
	if v is Dictionary or v is Array:
		return JsonUtil.round_trip(v)
	return v


## Applies ops in order. Returns the touched paths.
static func apply_ops(root: Dictionary, ops: Array) -> PackedStringArray:
	var touched := PackedStringArray()
	for ov: Variant in ops:
		if not (ov is Dictionary):
			continue
		var op: Dictionary = ov
		var p := String(op.get("p", ""))
		if p.is_empty():
			continue
		if op.has("add"):
			var now: Variant = read(root, p, 0)
			var base := int(now) if (now is int or now is float) else 0
			write(root, p, base + int(op["add"]))
		else:
			write(root, p, op.get("to"))
		touched.append(p)
	return touched


## The ops that undo `ops` (reverse order, from/to swapped, adds negated).
static func invert_ops(ops: Array) -> Array:
	var out: Array = []
	for i in range(ops.size() - 1, -1, -1):
		var op: Dictionary = ops[i]
		if op.has("add"):
			out.append({"p": op["p"], "add": -int(op["add"])})
		else:
			out.append({"p": op["p"], "from": op.get("to"), "to": op.get("from")})
	return out


## Would these ops apply cleanly? Set ops must find exactly what they expect ("from"): undo and redo replay
## them later, after others may have changed the same thing.
static func ops_fit(root: Dictionary, ops: Array) -> Result:
	var sim := root.duplicate(true)
	for ov: Variant in ops:
		var op: Dictionary = ov
		if not op.has("add"):
			var now: Variant = read(sim, String(op["p"]))
			if not same(now, op.get("from")):
				return Result.fail(&"changed_since", "%s has changed since then." % path_label(String(op["p"])).capitalize())
		apply_ops(sim, [op])
	return Result.success()


## Deep equality where 3 and 3.0 count as equal (JSON may turn one into the other).
static func same(a: Variant, b: Variant) -> bool:
	if (a is int or a is float) and (b is int or b is float):
		return float(a) == float(b)
	if typeof(a) != typeof(b):
		if (a is String or a is StringName) and (b is String or b is StringName):
			return String(a) == String(b)
		return false
	if a is Dictionary:
		var da: Dictionary = a
		var db: Dictionary = b
		if da.size() != db.size():
			return false
		for k: Variant in da:
			if not db.has(k) or not same(da[k], db[k]):
				return false
		return true
	if a is Array:
		var aa: Array = a
		var ab: Array = b
		if aa.size() != ab.size():
			return false
		for i in range(aa.size()):
			if not same(aa[i], ab[i]):
				return false
		return true
	return a == b


# ------------------------------------------------------------------------------------------------ field groups

static func groups() -> Array:
	return data("field_groups").get("groups", [])


static func group(group_id: String) -> Dictionary:
	for g: Variant in groups():
		if String((g as Dictionary).get("id", "")) == group_id:
			return g
	return {}


## The group a path belongs to (the longest group path that holds it wins; for a path above every group
## path, like "sheet/spellcasting", the first group under it), or {} if none.
static func group_of(path: String) -> Dictionary:
	var best: Dictionary = {}
	var best_len := -1
	var below: Dictionary = {}
	for g: Variant in groups():
		var gd: Dictionary = g
		for pv: Variant in gd.get("paths", []):
			var p := String(pv)
			if (path == p or path.begins_with(p + "/")) and p.length() > best_len:
				best = gd
				best_len = p.length()
			elif below.is_empty() and p.begins_with(path + "/"):
				below = gd
	return best if not best.is_empty() else below


## Who may see a path's value: "" (everyone at the table), "owner" (the owner, and the DM if shared) or "dm".
static func privacy_of(path: String) -> String:
	return String(group_of(path).get("private", ""))


## Every group the ops touch (ids, no repeats).
static func groups_of_ops(ops: Array) -> PackedStringArray:
	var out := PackedStringArray()
	for ov: Variant in ops:
		var g := group_of(String((ov as Dictionary).get("p", "")))
		var id := String(g.get("id", "other"))
		if not out.has(id):
			out.append(id)
	return out


static func group_label(group_id: String) -> String:
	return String(group(group_id).get("label", group_id))


static func path_label(path: String) -> String:
	var g := group_of(path)
	return String(g.get("label", path.get_file().replace("_", " ")))


# ------------------------------------------------------------------------------------------------ sheet facts

static func total_level(sheet: Dictionary) -> int:
	var n := 0
	for cv: Variant in sheet.get("classes", []):
		n += int((cv as Dictionary).get("level", 0))
	return n


static func class_level(sheet: Dictionary, class_id: String) -> int:
	for cv: Variant in sheet.get("classes", []):
		if String((cv as Dictionary).get("id", "")) == class_id:
			return int((cv as Dictionary).get("level", 0))
	return 0


## Hit dice by die size from the class entries: {"8": {"total": 3, "spent": 1}}.
static func hit_dice(sheet: Dictionary, class_defs: Dictionary) -> Dictionary:
	var out := {}
	for cv: Variant in sheet.get("classes", []):
		var cd: Dictionary = cv
		var def: Dictionary = class_defs.get(String(cd.get("id", "")), {})
		var die := str(int(def.get("hit_die", 8)))
		var row: Dictionary = out.get_or_add(die, {"total": 0, "spent": 0})
		row["total"] = int(row["total"]) + int(cd.get("level", 0))
	var spent: Dictionary = sheet.get("hit_dice_spent", {})
	for die: Variant in out:
		(out[die] as Dictionary)["spent"] = mini(int(spent.get(String(die), 0)), int((out[die] as Dictionary)["total"]))
	return out


## XP needed for `level` (1-20).
static func xp_for_level(level: int) -> int:
	var t: Array = progression().get("xp_thresholds", [])
	var i := clampi(level, 1, t.size()) - 1
	return int(t[i]) if i < t.size() else 0


## The level `xp` reaches.
static func level_for_xp(xp: int) -> int:
	var t: Array = progression().get("xp_thresholds", [])
	var lvl := 1
	for i in range(t.size()):
		if xp >= int(t[i]):
			lvl = i + 1
	return lvl


## What still needs filling in, as plain words for the sheet's "to fill in" banner: [{"field", "label", "hint"}].
static func todo(record: Dictionary) -> Array[Dictionary]:
	var sheet: Dictionary = record.get("sheet", {})
	var meta: Dictionary = record.get("meta", {})
	var hints: Dictionary = meta.get("hints", {})
	var out: Array[Dictionary] = []
	var add := func(field: String, label: String) -> void:
		out.append({"field": field, "label": label, "hint": String(hints.get(field, ""))})
	if String(sheet.get("name", "")).strip_edges().is_empty() or hints.has("name"):
		add.call("name", "Name")
	if String(sheet.get("species", "")).is_empty():
		add.call("species", "Race")
	if (sheet.get("classes", []) as Array).is_empty():
		add.call("class", "Class")
	if hints.has("level"):
		add.call("level", "Level")
	if String(sheet.get("background", "")).is_empty():
		add.call("background", "Background")
	var scores: Dictionary = sheet.get("abilities", {})
	var all_ten := true
	for ab: String in ABILITIES:
		all_ten = all_ten and int(scores.get(ab, 10)) == 10
	if all_ten:
		add.call("abilities", "Ability scores")
	if ((sheet.get("proficiencies", {}) as Dictionary).get("skills", []) as Array).is_empty() and not (sheet.get("classes", []) as Array).is_empty():
		add.call("skills", "Skills")
	if (sheet.get("inventory", []) as Array).is_empty():
		add.call("equipment", "Equipment")
	return out


# ------------------------------------------------------------------------------------------------ coins

static func coin_value(denom: String) -> int:
	return int(((progression().get("currency", {}) as Dictionary).get("value_cp", {}) as Dictionary).get(denom, 0))


static func coin_order() -> Array:
	return (progression().get("currency", {}) as Dictionary).get("order", ["pp", "gp", "ep", "sp", "cp"])


static func purse_total_cp(purse: Dictionary) -> int:
	var t := 0
	for d: Variant in coin_order():
		t += int(purse.get(String(d), 0)) * coin_value(String(d))
	return t


## "12 gp 5 sp" (empty coins left out; "no coins" when empty).
static func purse_text(purse: Dictionary) -> String:
	var bits: Array[String] = []
	for d: Variant in coin_order():
		var n := int(purse.get(String(d), 0))
		if n > 0:
			bits.append("%d %s" % [n, d])
	return " ".join(bits) if not bits.is_empty() else "no coins"


## Pays `amount` coins of `denom` from `purse`, making change automatically (1 pp = 10 gp = 20 ep = 100 sp =
## 1,000 cp): the same coins first, then smaller ones, then the smallest bigger coin is broken and the change
## goes back as gp/sp/cp. Value: the new purse.
static func spend_coins(purse: Dictionary, denom: String, amount: int) -> Result:
	var v := coin_value(denom)
	if v <= 0:
		return Result.fail(&"bad_coin", "'%s' isn't a coin. Use cp, sp, ep, gp or pp." % denom)
	if amount <= 0:
		return Result.success(purse.duplicate())
	var need := amount * v
	var have := purse_total_cp(purse)
	if have < need:
		return Result.fail(&"not_enough", "That costs %s, but there's only %s (%s) in the purse." % [_cp_text(need), _cp_text(have), purse_text(purse)])
	var p := {}
	for d: Variant in coin_order():
		p[String(d)] = int(purse.get(String(d), 0))
	var order: Array = coin_order()  # largest first
	# 1. the same coin
	var use := mini(int(p[denom]), amount)
	p[denom] = int(p[denom]) - use
	need -= use * v
	# 2. smaller coins, largest first, whole coins only
	for d: Variant in order:
		var dv := coin_value(String(d))
		if dv >= v or need <= 0:
			continue
		var n := mini(int(p[String(d)]), floori(float(need) / dv))
		p[String(d)] = int(p[String(d)]) - n
		need -= n * dv
	# 3. break bigger coins (smallest first), then leftover smaller ones, giving change
	if need > 0:
		var by_size: Array = order.duplicate()
		by_size.reverse()  # smallest first
		for pass_bigger: bool in [true, false]:
			for d: Variant in by_size:
				var dv := coin_value(String(d))
				if (dv > v) != pass_bigger:
					continue
				while need > 0 and int(p[String(d)]) > 0:
					p[String(d)] = int(p[String(d)]) - 1
					if dv >= need:
						_give_change(p, dv - need)
						need = 0
					else:
						need -= dv
	return Result.success(p)


static func _give_change(p: Dictionary, cp: int) -> void:
	var left := cp
	for d: Variant in (progression().get("currency", {}) as Dictionary).get("change_in", ["gp", "sp", "cp"]):
		var dv := coin_value(String(d))
		var n := floori(float(left) / dv)
		p[String(d)] = int(p.get(String(d), 0)) + n
		left -= n * dv


static func _cp_text(cp: int) -> String:
	if cp % 100 == 0:
		return "%d gp" % floori(cp / 100.0)
	if cp % 10 == 0:
		return "%d sp" % floori(cp / 10.0)
	return "%d cp" % cp
