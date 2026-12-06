class_name RandomTables
extends RefCounted
## The random tables engine (Phase 9.9): any dice, weighted, nested, as JSON (content/random_tables/*.json).
##
## A file holds {"tables": [table, ...]}. A table:
##   {"id": "trinkets", "name": "Trinkets", "category": "Loot", "dice": "1d100",
##    "entries": [{"range": [1, 2], "text": "..."}, ...]}            rolled: the entry whose range holds the roll
##   {"id": "...", "entries": [{"weight": 3, "text": "..."}, {"text": "..."}]}   no dice: weighted (default 1)
## An entry may also be a fight (the DM's road and wilderness tables): "encounter": {"name", "monsters": [{"id":
## "<compendium monster id>", "count": 3 | "1d4+1", "bestiary": "<campaign model id>"}], "notes"}. A roll that
## lands on one returns it with each count rolled, so the DM screen can offer "Set up this fight".
## Entry text may contain:
##   {@other_table}    a roll on another table (nested, up to MAX_DEPTH deep)
##   [[2d6+3]]         a dice roll, replaced by its total ([[2d6*10]] multiplies a dice term)
##   {red|green|blue}  one of the choices
##
## The dice come from an injected Callable, func(sides: int) -> int returning 1..sides, so the host's dice
## engine (core/dice) does the rolling; without one, a plain RandomNumberGenerator is used.

const DIR := "res://content/random_tables/"
const MAX_DEPTH := 6
const MAX_EXPANSIONS := 64
const MAX_ENTRIES := 1000
const MAX_DICE := 100
const MAX_SIDES := 1000
const MAX_FIGHT := 60   # of one kind of monster in a table's fight
const MAX_KINDS := 12   # kinds of monster in one fight

var tables: Dictionary = {}  # id -> table
var dice: Callable = Callable()
var problems: PackedStringArray = []  # files or tables that were skipped, in plain English

var _rng := RandomNumberGenerator.new()
var _found: Dictionary = {}  # the first fight a roll landed on
var _table_re := RegEx.create_from_string("\\{@([a-z0-9_\\-]+)\\}")
var _dice_re := RegEx.create_from_string("\\[\\[([0-9dD+\\-*% ]+)\\]\\]")
var _choice_re := RegEx.create_from_string("\\{([^{}@][^{}]*\\|[^{}]*)\\}")
var _term_re := RegEx.create_from_string(TERM)

## One dice term ("+2d6", "d%", "2d6*10") or a constant ("-3").
const TERM := "([+-]?)(\\d*)([dD])(\\d+|%)(?:\\*(\\d+))?|([+-]?)(\\d+)"


## Loads every .json file in `dir`. Result.value = how many tables loaded; bad files are listed in `problems`.
func load_dir(dir: String = DIR) -> Result:
	if not DirAccess.dir_exists_absolute(dir):
		return Result.fail(&"no_tables", "There's no random tables folder (%s)." % dir)
	var files := DirAccess.get_files_at(dir)
	files.sort()
	var count := 0
	for f in files:
		if not f.ends_with(".json"):
			continue
		var r := JsonUtil.read_file(dir.path_join(f))
		if not r.ok or not (r.value is Dictionary):
			problems.append("%s couldn't be read." % f)
			continue
		for t: Variant in (r.value as Dictionary).get("tables", []):
			var added := add_table(t)
			if added.ok:
				count += 1
			else:
				problems.append("%s: %s" % [f, added.message])
	return Result.success(count)


## Checks a table and adds it (replacing one with the same id). Result.value = the cleaned table.
func add_table(raw: Variant) -> Result:
	var checked := validate(raw)
	if checked.ok:
		tables[String((checked.value as Dictionary)["id"])] = checked.value
	return checked


static func validate(raw: Variant) -> Result:
	if not (raw is Dictionary):
		return Result.fail(&"bad_table", "A table must be an object with an id and entries.")
	var t: Dictionary = raw
	var id := String(t.get("id", ""))
	if not StoryUtil.is_id(id):
		return Result.fail(&"bad_table", "A table needs an id of lower-case letters, digits, - and _.")
	var entries: Variant = t.get("entries", [])
	if not (entries is Array) or (entries as Array).is_empty() or (entries as Array).size() > MAX_ENTRIES:
		return Result.fail(&"bad_table", "Table \"%s\" needs between 1 and %d entries." % [id, MAX_ENTRIES])
	var dice_expr := String(t.get("dice", ""))
	var clean: Array = []
	for e: Variant in entries:
		var entry: Dictionary = e if e is Dictionary else {"text": str(e)}
		var c := {"text": String(entry.get("text", "")).left(2000)}
		if entry.has("range"):
			var rg: Variant = entry["range"]
			if rg is Array and (rg as Array).size() == 2:
				c["range"] = [int(rg[0]), int(rg[1])]
			elif rg is int or rg is float:
				c["range"] = [int(rg), int(rg)]
		elif entry.has("roll"):
			c["range"] = [int(entry["roll"]), int(entry["roll"])]
		c["weight"] = maxi(int(entry.get("weight", 1)), 0)
		if entry.get("encounter") is Dictionary:
			var enc := clean_encounter(entry["encounter"])
			if not enc.ok:
				return Result.fail(&"bad_encounter", "Table \"%s\": %s" % [id, enc.message])
			c["encounter"] = enc.value
		clean.append(c)
	if not dice_expr.is_empty():
		var bounds := dice_bounds(dice_expr)
		if bounds.x > bounds.y:
			return Result.fail(&"bad_dice", "Table \"%s\" has dice Lantern can't read: %s." % [id, dice_expr])
		for c: Variant in clean:
			if not (c as Dictionary).has("range"):
				return Result.fail(&"bad_table", "Table \"%s\" rolls %s, so every entry needs a range." % [id, dice_expr])
	return Result.success({"id": id, "name": String(t.get("name", id.capitalize())).left(80), "category": String(t.get("category", "Other")).left(40),
		"dice": dice_expr, "entries": clean, "hidden": bool(t.get("hidden", false)), "about": String(t.get("about", "")).left(400)})


## A fight on a table entry, checked: {"name", "monsters": [{"id", "count": int or dice text, "bestiary"}], "notes"}.
static func clean_encounter(raw: Variant) -> Result:
	if not (raw is Dictionary):
		return Result.fail(&"bad_encounter", "a fight needs a list of monsters.")
	var d: Dictionary = raw
	var monsters: Array = []
	var given: Variant = d.get("monsters", [])
	for m: Variant in (given as Array if given is Array else []):
		if not (m is Dictionary):
			continue
		var mid := String((m as Dictionary).get("id", "")).strip_edges().to_lower()
		if mid.is_empty() or mid.length() > 64:
			return Result.fail(&"bad_encounter", "every monster in a fight needs a compendium id.")
		var count: Variant = (m as Dictionary).get("count", 1)
		if count is float:
			count = int(count)
		if count is int:
			if int(count) < 1 or int(count) > MAX_FIGHT:
				return Result.fail(&"bad_encounter", "a fight has between 1 and %d of each monster." % MAX_FIGHT)
		else:
			var expr := String(count).strip_edges()
			var b := dice_bounds(expr)
			if expr.is_empty() or expr.length() > 20 or b.x > b.y or b.x < 0 or b.y > MAX_FIGHT:
				return Result.fail(&"bad_encounter", "Lantern can't read the count \"%s\" (try 3 or 1d4+1)." % expr)
			count = expr
		monsters.append({"id": mid, "count": count, "bestiary": String((m as Dictionary).get("bestiary", "")).left(48)})
		if monsters.size() >= MAX_KINDS:
			break
	if monsters.is_empty():
		return Result.fail(&"bad_encounter", "a fight needs at least one monster.")
	return Result.success({"name": String(d.get("name", "")).left(80), "monsters": monsters, "notes": String(d.get("notes", "")).left(2000)})


## The fight with every count rolled: {"name", "monsters": [{"id", "count": int, "rolled": "1d4+1" | "", "bestiary"}], "notes"}.
func roll_encounter(enc: Dictionary, rolls: Array = []) -> Dictionary:
	var out := enc.duplicate(true)
	var list: Array = []
	for m: Variant in enc.get("monsters", []):
		var md: Dictionary = (m as Dictionary).duplicate()
		var count: Variant = md.get("count", 1)
		md["rolled"] = ""
		if not (count is int or count is float):
			var d := roll_dice(String(count))
			md["rolled"] = String(count)
			md["count"] = clampi(int((d.value as Dictionary)["total"]), 1, MAX_FIGHT) if d.ok else 1
			if d.ok:
				rolls.append({"table": "", "roll": int(md["count"]), "dice": String(count)})
		else:
			md["count"] = clampi(int(count), 1, MAX_FIGHT)
		list.append(md)
	out["monsters"] = list
	return out


## Tables for a picker, by category then name (helper tables marked "hidden" are left out).
func list() -> Array:
	var out: Array = []
	for id: String in tables:
		var t: Dictionary = tables[id]
		if not bool(t.get("hidden", false)):
			out.append({"id": id, "name": t["name"], "category": t["category"], "dice": t["dice"]})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a["category"] != b["category"]:
			return String(a["category"]) < String(b["category"])
		return String(a["name"]).naturalnocasecmp_to(String(b["name"])) < 0)
	return out


## Rolls on a table. `extra` tables (the DM's own, from the campaign) are checked before the built-in ones.
## Result.value = {"table", "name", "text", "rolls": [{"table", "roll", "dice"}]}, plus "encounter" (counts
## rolled) when the entry rolled (or a table it rolled on) is a fight.
func roll(id: String, extra: Dictionary = {}) -> Result:
	var budget := [MAX_EXPANSIONS]
	var rolls: Array = []
	_found = {}
	var r := _roll(id, extra, 0, rolls, budget)
	if not r.ok:
		return r
	var t := _find(id, extra)
	var out := {"table": id, "name": t.get("name", id), "text": r.value, "rolls": rolls}
	if not _found.is_empty():
		out["encounter"] = roll_encounter(_found, rolls)
	return Result.success(out)


func _find(id: String, extra: Dictionary) -> Dictionary:
	var t: Variant = extra.get(id, tables.get(id))
	return t if t is Dictionary else {}


func _roll(id: String, extra: Dictionary, depth: int, rolls: Array, budget: Array) -> Result:
	if depth > MAX_DEPTH:
		return Result.fail(&"too_deep", "Those tables refer to each other too deeply (more than %d levels)." % MAX_DEPTH)
	var t := _find(id, extra)
	if t.is_empty():
		return Result.fail(&"no_table", "There's no random table called \"%s\"." % id)
	var entries: Array = t["entries"]
	var picked: Dictionary = {}
	var expr := String(t.get("dice", ""))
	if not expr.is_empty():
		var d := roll_dice(expr)
		if not d.ok:
			return d
		var n := int((d.value as Dictionary)["total"])
		rolls.append({"table": id, "roll": n, "dice": expr})
		for e: Variant in entries:
			var rg: Array = (e as Dictionary)["range"]
			if n >= int(rg[0]) and n <= int(rg[1]):
				picked = e
				break
		if picked.is_empty():
			return Result.fail(&"gap", "Table \"%s\" has nothing for a roll of %d." % [t["name"], n])
	else:
		var total := 0
		for e: Variant in entries:
			total += int((e as Dictionary)["weight"])
		if total <= 0:
			return Result.fail(&"empty", "Table \"%s\" has no entries with any weight." % t["name"])
		var n := _die(total)
		rolls.append({"table": id, "roll": n, "dice": "weighted 1-%d" % total})
		for e: Variant in entries:
			n -= int((e as Dictionary)["weight"])
			if n <= 0:
				picked = e
				break
	if _found.is_empty() and picked.get("encounter") is Dictionary:
		_found = picked["encounter"]
	return expand(String(picked.get("text", "")), extra, depth, rolls, budget)


## Fills in {@table}, [[dice]] and {a|b} in `text`.
func expand(text: String, extra: Dictionary = {}, depth: int = 0, rolls: Array = [], budget: Array = [MAX_EXPANSIONS]) -> Result:
	var out := text
	while true:
		var m := _table_re.search(out)
		if m == null:
			break
		budget[0] = int(budget[0]) - 1
		if int(budget[0]) < 0:
			return Result.fail(&"too_many", "That roll kept asking for more rolls, so Lantern stopped it.")
		var inner := _roll(m.get_string(1), extra, depth + 1, rolls, budget)
		if not inner.ok:
			return inner
		out = out.substr(0, m.get_start()) + String(inner.value) + out.substr(m.get_end())
	while true:
		var m := _dice_re.search(out)
		if m == null:
			break
		var d := roll_dice(m.get_string(1))
		if not d.ok:
			return d
		rolls.append({"table": "", "roll": int((d.value as Dictionary)["total"]), "dice": m.get_string(1).strip_edges()})
		out = out.substr(0, m.get_start()) + str((d.value as Dictionary)["total"]) + out.substr(m.get_end())
	while true:
		var m := _choice_re.search(out)
		if m == null:
			break
		var options := m.get_string(1).split("|")
		var pick := _die(options.size())
		out = out.substr(0, m.get_start()) + options[pick - 1].strip_edges() + out.substr(m.get_end())
	return Result.success(out)


## Rolls "2d6+3", "d100", "d%", "1d4+1d6-1", "2d6*10". Result.value = {"total", "dice": [each die], "expr"}.
func roll_dice(expr: String) -> Result:
	var terms := _parse_terms(expr, _term_re)
	if terms.is_empty():
		return Result.fail(&"bad_dice", "Lantern can't read the dice \"%s\". Try something like 2d6+3." % expr)
	var total := 0
	var each: Array = []
	for term: Dictionary in terms:
		var sign := int(term["sign"])
		if int(term["sides"]) == 0:
			total += sign * int(term["count"])
			continue
		var sub := 0
		for i in range(int(term["count"])):
			var v := _die(int(term["sides"]))
			each.append(v)
			sub += v
		total += sign * sub * int(term["times"])
	return Result.success({"total": total, "dice": each, "expr": expr})


## The lowest and highest a dice expression can roll ((1, 0) when it can't be read).
static func dice_bounds(expr: String) -> Vector2i:
	var terms := _parse_terms(expr, RegEx.create_from_string(TERM))
	if terms.is_empty():
		return Vector2i(1, 0)
	var lo := 0
	var hi := 0
	for term: Dictionary in terms:
		var times := int(term["times"])
		var count := int(term["count"])
		var sides := int(term["sides"])
		var a := count * times
		var b := (count if sides == 0 else count * sides) * times
		if int(term["sign"]) > 0:
			lo += a
			hi += b
		else:
			lo -= b
			hi -= a
	return Vector2i(lo, hi)


static func _parse_terms(expr: String, re: RegEx) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var compact := expr.strip_edges().replace(" ", "")
	if compact.is_empty():
		return out
	var consumed := 0
	for m in re.search_all(compact):
		if m.get_start() != consumed:
			return [] as Array[Dictionary]
		consumed = m.get_end()
		if not m.get_string(3).is_empty():
			var count := int(m.get_string(2)) if not m.get_string(2).is_empty() else 1
			var sides_text := m.get_string(4)
			var sides := 100 if sides_text == "%" else int(sides_text)
			var times := int(m.get_string(5)) if not m.get_string(5).is_empty() else 1
			if count < 1 or count > MAX_DICE or sides < 1 or sides > MAX_SIDES or times < 1 or times > 1000:
				return [] as Array[Dictionary]
			out.append({"sign": -1 if m.get_string(1) == "-" else 1, "count": count, "sides": sides, "times": times})
		else:
			out.append({"sign": -1 if m.get_string(6) == "-" else 1, "count": int(m.get_string(7)), "sides": 0, "times": 1})
	if consumed != compact.length():
		return [] as Array[Dictionary]
	return out


func _die(sides: int) -> int:
	if sides <= 1:
		return 1
	if dice.is_valid():
		var v: Variant = dice.call(sides)
		return clampi(int(v), 1, sides)
	return _rng.randi_range(1, sides)
