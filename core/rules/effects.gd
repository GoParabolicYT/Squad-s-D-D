class_name Effects
extends RefCounted
## The effect & modifier pipeline (Phase 4.5): effects are data, and every stat is computed in layers, each
## step kept for the hover breakdown (golden UX rule: every number explains itself).
##
## An effect: {"target": "ac", "op": "add", "value": 2, "while": "wielding_shield", "source": "Shield",
## "layer": "items", "duration": {...}, "stacking": "stack"}.
## - target: a stat id. A broader target covers narrower ones: an effect on "save" applies to "save.dex",
##   one on "attack" to "attack.ranged".
## - op: add / set / min / max / mul change numbers; advantage / disadvantage / auto_fail / auto_succeed /
##   deny / auto_crit change rolls and actions; resist / immune / vulnerable / grant / includes / note are read by
##   the code that cares (damage, conditions).
## - value: a number or a formula ("@prof", "1d4"). Dice can't be part of a fixed stat, so dice values are
##   returned separately by `dice_bonuses` (Bless adds 1d4 to the roll, not to the number on the sheet).
## - while: flags that must all hold ("wearing_armor", "!wearing_armor", "within_5ft").
## - stacking: "stack" (the default) or a key: of the effects sharing a key, only the best counts (two
##   castings of the same spell don't stack).
##
## Layer order: base → species → class → feats → items → conditions → temporary → override (the DM).

const LAYERS: Array[String] = ["base", "species", "class", "feats", "items", "conditions", "temporary", "override"]
const NUMERIC_OPS: Array[String] = ["add", "set", "min", "max", "mul"]


## True when the effect's `while` flags all hold. "!flag" means the flag must be false. A missing flag is false.
static func active(effect: Dictionary, flags: Dictionary) -> bool:
	var w: Variant = effect.get("while")
	if w == null:
		return true
	var conds: Array = w if w is Array else [w]
	for c: Variant in conds:
		var flag := String(c).strip_edges()
		if flag.is_empty():
			continue
		var want := true
		if flag.begins_with("!"):
			want = false
			flag = flag.substr(1)
		if bool(flags.get(flag, false)) != want:
			return false
	return true


## True when an effect aimed at `effect_target` reaches `stat` ("save" reaches "save.dex").
static func reaches(effect_target: String, stat: String) -> bool:
	return effect_target == stat or stat.begins_with(effect_target + ".")


## The active effects reaching any of `stats`, in layer order.
static func for_stats(effects: Array, stats: PackedStringArray, flags: Dictionary, ops: Array = []) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e: Variant in effects:
		if not (e is Dictionary):
			continue
		var ed: Dictionary = e
		if not ops.is_empty() and not ops.has(String(ed.get("op", ""))):
			continue
		var hit := false
		for s: String in stats:
			if reaches(String(ed.get("target", "")), s):
				hit = true
				break
		if hit and active(ed, flags):
			out.append(ed)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return layer_index(a) < layer_index(b))
	return out


static func layer_index(e: Dictionary) -> int:
	var i := LAYERS.find(String(e.get("layer", "temporary")))
	return i if i >= 0 else LAYERS.find("temporary")


## A copy of every effect with its source and layer filled in (effects from content often omit them).
static func tag(effects: Array, source: String, layer: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e: Variant in effects:
		if e is Dictionary:
			var c: Dictionary = (e as Dictionary).duplicate(true)
			if not c.has("source") or String(c["source"]).is_empty():
				c["source"] = source
			if not c.has("layer"):
				c["layer"] = layer
			out.append(c)
	return out


## Runs a numeric stat through the layers. `base` holds the starting parts ("10 base", "+3 Dex"); every
## effect on `stats` changes it in layer order, and `override` ({"value", "reason"}) is the DM's last word.
## Each step is a part of the returned Breakdown, so the hover shows exactly how the number came to be.
static func compute(base: Breakdown, effects: Array, stats: PackedStringArray, refs: Dictionary, flags: Dictionary, override: Dictionary = {}) -> Breakdown:
	var out := Breakdown.new(base.label)
	out.parts = base.parts.duplicate(true)
	var applicable := for_stats(effects, stats, flags, NUMERIC_OPS)
	for layer: String in LAYERS:
		var in_layer: Array[Dictionary] = []
		for e: Dictionary in applicable:
			if String(e.get("layer", "temporary")) == layer or (layer == "temporary" and not LAYERS.has(String(e.get("layer", "")))):
				in_layer.append(e)
		if in_layer.is_empty():
			continue
		_apply_layer(out, in_layer, refs)
	if not override.is_empty() and override.has("value"):
		var delta := int(override["value"]) - out.total()
		var why := String(override.get("reason", ""))
		out.add("DM override" + (" (%s)" % why if not why.is_empty() else ""), delta)
	return out


static func _apply_layer(out: Breakdown, layer_effects: Array[Dictionary], refs: Dictionary) -> void:
	# set: the best replacement wins; it replaces everything so far.
	var best_set: Dictionary = {}
	var best_set_parts: Array[Dictionary] = []
	var best_set_total := -999999
	for e: Dictionary in layer_effects:
		if String(e["op"]) != "set":
			continue
		var parts := value_parts(e, refs)
		var t := 0
		for p: Dictionary in parts:
			t += int(p["value"])
		if t > best_set_total:
			best_set_total = t
			best_set = e
			best_set_parts = parts
	if not best_set.is_empty():
		out.parts.clear()
		for p: Dictionary in best_set_parts:
			out.parts.append(p)
	# add: everything stacks, except effects sharing a stacking key (only the best of those counts).
	var best_by_key: Dictionary = {}
	for e: Dictionary in layer_effects:
		if String(e["op"]) != "add":
			continue
		var key := String(e.get("stacking", "stack"))
		var v := _number(e, refs)
		if key == "stack" or key.is_empty():
			if v != 0:
				out.add(String(e.get("source", "effect")), v)
		elif not best_by_key.has(key) or v > int((best_by_key[key] as Dictionary)["v"]):
			best_by_key[key] = {"e": e, "v": v}
	for key: Variant in best_by_key:
		var pick: Dictionary = best_by_key[key]
		if int(pick["v"]) != 0:
			out.add(String((pick["e"] as Dictionary).get("source", "effect")), int(pick["v"]))
	# mul, then min (a floor) and max (a cap): shown as the change they make.
	for e: Dictionary in layer_effects:
		var op := String(e["op"])
		var now := out.total()
		match op:
			"mul":
				var factor := float(e.get("value", 1))
				var after := int(floorf(now * factor))
				if after != now:
					out.add("%s (×%s)" % [e.get("source", "effect"), _short(factor)], after - now)
			"min":
				var floor_v := _number(e, refs)
				if now < floor_v:
					out.add("%s (at least %d)" % [e.get("source", "effect"), floor_v], floor_v - now)
			"max":
				var cap := _number(e, refs)
				if now > cap:
					out.add("%s (at most %d)" % [e.get("source", "effect"), cap], cap - now)


## An effect's value as labelled parts: a formula like "13 + @dex.mod" becomes [13 source, 2 Dex].
static func value_parts(e: Dictionary, refs: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var v: Variant = e.get("value", 0)
	var source := String(e.get("source", "effect"))
	if typeof(v) == TYPE_STRING:
		var r := Formula.resolve(String(v), refs)
		if r.ok and bool((r.value as Dictionary)["deterministic"]):
			for f: Dictionary in (r.value as Dictionary)["flat"]:
				var label := String(f["label"])
				out.append({"label": source if label.is_empty() else label, "value": int(f["value"])})
			if out.is_empty():
				out.append({"label": source, "value": 0})
			return out
		out.append({"label": source, "value": 0})
		return out
	out.append({"label": source, "value": int(floorf(float(v)))})
	return out


static func _number(e: Dictionary, refs: Dictionary) -> int:
	var v: Variant = e.get("value", 0)
	if typeof(v) == TYPE_STRING:
		var r := Formula.evaluate(String(v), refs)
		return int(r.value) if r.ok else 0
	if typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT:
		return int(floorf(float(v)))
	return 0


static func _short(f: float) -> String:
	return str(int(f)) if f == floorf(f) else str(f)


## Dice an effect adds to a roll (Bless: +1d4 to attacks and saves): [{"formula": "1d4", "source": "Bless"}].
static func dice_bonuses(effects: Array, stats: PackedStringArray, flags: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e: Dictionary in for_stats(effects, stats, flags, ["add"]):
		var v: Variant = e.get("value")
		if typeof(v) == TYPE_STRING and Formula.has_dice(String(v)):
			out.append({"formula": String(v), "source": String(e.get("source", "effect"))})
	return out


## How a d20 roll on `stats` is made: {"mode": "advantage" | "disadvantage" | "normal", "advantage": [sources],
## "disadvantage": [sources], "auto_fail": [sources], "auto_succeed": [sources], "denied": [sources],
## "maybe": [reminder texts for effects whose condition the caller didn't say]}. Any advantage plus any
## disadvantage is a normal roll, however many of each (they never stack).
static func roll_mode(effects: Array, stats: PackedStringArray, flags: Dictionary) -> Dictionary:
	var adv: Array[String] = []
	var dis: Array[String] = []
	var fail_src: Array[String] = []
	var succeed: Array[String] = []
	var denied: Array[String] = []
	var crit: Array[String] = []
	var maybe: Array[String] = []
	for e: Variant in effects:
		if not (e is Dictionary):
			continue
		var ed: Dictionary = e
		var hit := false
		for s: String in stats:
			if reaches(String(ed.get("target", "")), s):
				hit = true
		if not hit:
			continue
		var source := String(ed.get("source", "effect"))
		if not active(ed, flags):
			if _flags_unknown(ed, flags):
				var t := String(ed.get("text", ""))
				maybe.append("%s: %s" % [source, t if not t.is_empty() else "%s %s" % [ed.get("op", ""), ed.get("while", "")]])
			continue
		match String(ed.get("op", "")):
			"advantage":
				adv.append(source)
			"disadvantage":
				dis.append(source)
			"auto_fail":
				fail_src.append(source)
			"auto_succeed":
				succeed.append(source)
			"deny":
				denied.append(source)
			"auto_crit":
				crit.append(source)
	var mode := "normal"
	if not adv.is_empty() and dis.is_empty():
		mode = "advantage"
	elif not dis.is_empty() and adv.is_empty():
		mode = "disadvantage"
	return {"mode": mode, "advantage": adv, "disadvantage": dis, "auto_fail": fail_src, "auto_succeed": succeed, "denied": denied, "auto_crit": crit, "maybe": maybe}


static func _flags_unknown(e: Dictionary, flags: Dictionary) -> bool:
	var w: Variant = e.get("while")
	var conds: Array = w if w is Array else [w]
	for c: Variant in conds:
		var flag := String(c).trim_prefix("!")
		if not flags.has(flag):
			return true
	return false


## Effects with `op` reaching `target`, as their values: e.g. values(effects, "damage", "resist") -> ["all"].
static func values(effects: Array, target: String, op: String, flags: Dictionary) -> Array:
	var out: Array = []
	for e: Dictionary in for_stats(effects, PackedStringArray([target]), flags, [op]):
		out.append(e.get("value"))
	return out
