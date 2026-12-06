class_name CharacterOps
extends RefCounted
## The character rules that change a sheet (Phases 5.4-5.9), as pure functions: each reads a record (and the
## derived numbers from RulesAdapter.derive) and returns Result.value = {"ops": [...], "what": "plain English"},
## plus extras some callers use ("concentration_dc", "removed"). Ops are CharacterData's ({"p", "from", "to"}
## or {"p", "add"}), relative to the record. Nothing here changes the record it is given.

const ZERO_HP_SOURCE := "0 hit points"


static func done(ops: Array, what: String, extra: Dictionary = {}) -> Result:
	var v := {"ops": ops, "what": what}
	v.merge(extra)
	return Result.success(v)


static func _sheet(record: Dictionary) -> Dictionary:
	return record.get("sheet", {})


static func name_of(record: Dictionary) -> String:
	var n := String(_sheet(record).get("name", "")).strip_edges()
	return n if not n.is_empty() else "The character"


# ------------------------------------------------------------------------------------------------ hit points

static func hp_max(derived: Dictionary) -> int:
	var b: Variant = derived.get("hp_max")
	return (b as Breakdown).total() if b is Breakdown else 1


static func hp_current(record: Dictionary, derived: Dictionary) -> int:
	var hp: Dictionary = _sheet(record).get("hp", {})
	return int(hp.get("current", hp_max(derived)))


static func hp_temp(record: Dictionary) -> int:
	return int((_sheet(record).get("hp", {}) as Dictionary).get("temp", 0))


## Damage through temp HP, then immunity → resistance → vulnerability, death saves at 0 HP, massive damage,
## and the concentration reminder. `same_hit`: a later part of one hit (a sword's slashing, then its fire): at
## 0 HP only the hit's first part costs death saves (SRD: one failure per hit, two on a critical hit).
static func damage(record: Dictionary, derived: Dictionary, amount: int, damage_type: String = "", magical: bool = false, crit: bool = false, same_hit: bool = false) -> Result:
	if amount <= 0:
		return Result.fail(&"no_change", "Enter how much damage, like 7.")
	var vulnerable: Array = Effects.values(derived.get("effects", []), "damage", "vulnerable", {})
	var def := RulesAdapter.apply_defenses(amount, damage_type, derived.get("resistances", []), derived.get("immunities", []), vulnerable, magical)
	var dealt := int(def["amount"])
	var who := name_of(record)
	var what := "%s took %s" % [who, String(def["explain"])] if not damage_type.is_empty() else "%s took %d damage" % [who, dealt]
	if dealt <= 0:
		return done([], what + ".", {"dealt": 0})
	var ops: Array = []
	var temp := hp_temp(record)
	var cur := hp_current(record, derived)
	var mx := hp_max(derived)
	var left := dealt
	if temp > 0:
		var soak := mini(temp, left)
		ops.append(CharacterData.set_op(record, "sheet/hp/temp", temp - soak))
		left -= soak
		what += " (%d absorbed by temporary HP)" % soak
	var extra := {"dealt": dealt}
	var spell: Variant = CharacterData.read(record, "sheet/spellcasting/concentrating_on")
	if spell != null and not String(spell).is_empty():
		extra["concentration_dc"] = RulesAdapter.concentration_dc(dealt)
	var dropped := false  # down to 0 HP (or dead): concentration simply ends, no save
	if left > 0:
		if cur <= 0:
			# Already down: each hit is a failed death save (a critical hit, two), and any damage ends "stable".
			if bool(CharacterData.read(record, "sheet/flags/stable", false)):
				ops.append(CharacterData.set_op(record, "sheet/flags/stable", null))
				what += ". No longer stable"
			var fails := int(CharacterData.read(record, "sheet/death_saves/failures", 0))
			var add := 0 if same_hit else (2 if crit else 1)
			if left >= mx:
				add = 3
				what += ". Massive damage: instant death"
			if add > 0:
				ops.append(CharacterData.set_op(record, "sheet/death_saves/failures", mini(3, fails + add)))
			if add > 0 and fails + add >= 3:
				ops.append(CharacterData.set_op(record, "sheet/flags/dead", true))
				what += ". Three failed death saves: dead"
			elif add > 0:
				what += ". %d failed death save%s" % [add, "" if add == 1 else "s"]
		else:
			var after := cur - left
			if after <= 0:
				ops.append(CharacterData.set_op(record, "sheet/hp/current", 0))
				dropped = true
				if -after >= mx:
					ops.append(CharacterData.set_op(record, "sheet/flags/dead", true))
					ops.append_array(_end_concentration(record))
					what += ". Massive damage: instant death"
				else:
					ops.append_array(_fall_unconscious(record))
					what += ". Down to 0 HP: unconscious and making death saves"
			else:
				ops.append(CharacterData.set_op(record, "sheet/hp/current", after))
	if extra.has("concentration_dc") and (dropped or cur <= 0):
		extra.erase("concentration_dc")
		if dropped:
			what += ". Concentration on %s ends" % RulesAdapter.name_of("spell", String(spell))
	if extra.has("concentration_dc"):
		what += ". Concentration save DC %d" % int(extra["concentration_dc"])
	return done(ops, what + ".", extra)


static func _fall_unconscious(record: Dictionary) -> Array:
	var ops: Array = []
	var conds: Array = (_sheet(record).get("conditions", []) as Array).duplicate(true)
	if not _has_condition(conds, "unconscious"):
		conds.append({"id": "unconscious", "source": ZERO_HP_SOURCE})
		ops.append(CharacterData.set_op(record, "sheet/conditions", conds))
	ops.append(CharacterData.set_op(record, "sheet/death_saves", {"successes": 0, "failures": 0}))
	ops.append_array(_end_concentration(record))  # unconscious is incapacitated: concentration ends
	return ops


## Conditions that make a creature incapacitated, so its concentration ends (SRD: Concentration).
const ENDS_CONCENTRATION: Array[String] = ["incapacitated", "paralyzed", "petrified", "stunned", "unconscious"]


## Ops ending the character's concentration and the spell's effects on the sheet; [] when not concentrating.
static func _end_concentration(record: Dictionary) -> Array:
	var spell: Variant = CharacterData.read(record, "sheet/spellcasting/concentrating_on")
	if spell == null or String(spell).is_empty():
		return []
	var r := set_concentration(record, "")
	return ((r.value as Dictionary)["ops"] as Array) if r.ok else []


static func _wake_ops(record: Dictionary) -> Array:
	var ops: Array = []
	var conds: Array = _sheet(record).get("conditions", [])
	var kept: Array = []
	for c: Variant in conds:
		if not (String((c as Dictionary).get("id", "")) == "unconscious" and String((c as Dictionary).get("source", "")) == ZERO_HP_SOURCE):
			kept.append(c)
	if kept.size() != conds.size():
		ops.append(CharacterData.set_op(record, "sheet/conditions", kept))
	var ds: Dictionary = _sheet(record).get("death_saves", {})
	if int(ds.get("successes", 0)) != 0 or int(ds.get("failures", 0)) != 0:
		ops.append(CharacterData.set_op(record, "sheet/death_saves", {"successes": 0, "failures": 0}))
	if bool(CharacterData.read(record, "sheet/flags/stable", false)):
		ops.append(CharacterData.set_op(record, "sheet/flags/stable", null))
	return ops


static func heal(record: Dictionary, derived: Dictionary, amount: int) -> Result:
	if amount <= 0:
		return Result.fail(&"no_change", "Enter how much healing, like 7.")
	if bool(CharacterData.read(record, "sheet/flags/dead", false)):
		return Result.fail(&"dead", "%s is dead: healing alone won't bring them back. The DM can undo the death or use a resurrection." % name_of(record))
	var cur := hp_current(record, derived)
	var mx := hp_max(derived)
	var after := mini(mx, maxi(cur, 0) + amount)
	if after == cur:
		return Result.fail(&"no_change", "%s is already at full hit points (%d)." % [name_of(record), mx])
	var ops: Array = [CharacterData.set_op(record, "sheet/hp/current", after)]
	var what := "%s regained %d HP (%d/%d)" % [name_of(record), after - maxi(cur, 0), after, mx]
	if cur <= 0:
		ops.append_array(_wake_ops(record))
		what += " and is back on their feet"
	return done(ops, what + ".")


## Temporary HP don't stack: the higher amount wins.
static func temp_hp(record: Dictionary, amount: int) -> Result:
	var old := hp_temp(record)
	if amount < 0:
		return Result.fail(&"bad_amount", "Temporary hit points can't be negative.")
	if amount <= old and amount != 0:
		return Result.fail(&"no_change", "%s already has %d temporary HP; they don't stack, so the higher amount stays." % [name_of(record), old])
	if amount == old:
		return Result.fail(&"no_change", "Nothing to change.")
	return done([CharacterData.set_op(record, "sheet/hp/temp", amount)], "%s has %d temporary HP." % [name_of(record), amount])


static func set_hp(record: Dictionary, derived: Dictionary, current: int) -> Result:
	var mx := hp_max(derived)
	var v := clampi(current, 0, mx)
	if v == hp_current(record, derived) and CharacterData.read(record, "sheet/hp/current") != null:
		return Result.fail(&"no_change", "HP is already %d." % v)
	var ops: Array = [CharacterData.set_op(record, "sheet/hp/current", v)]
	if v > 0 and hp_current(record, derived) <= 0:
		ops.append_array(_wake_ops(record))
	elif v == 0 and hp_current(record, derived) > 0:
		ops.append_array(_fall_unconscious(record))
	return done(ops, "%s's HP set to %d/%d." % [name_of(record), v, mx])


## A death save from a d20 roll: 10+ succeeds, 20 = back up with 1 HP, 1 = two failures.
static func death_save(record: Dictionary, derived: Dictionary, roll: int) -> Result:
	if hp_current(record, derived) > 0:
		return Result.fail(&"not_dying", "%s isn't at 0 HP, so there's no death save to make." % name_of(record))
	if bool(CharacterData.read(record, "sheet/flags/dead", false)):
		return Result.fail(&"dead", "%s is dead." % name_of(record))
	var ds: Dictionary = _sheet(record).get("death_saves", {})
	var s := int(ds.get("successes", 0))
	var f := int(ds.get("failures", 0))
	var who := name_of(record)
	if roll >= 20:
		var ops: Array = [CharacterData.set_op(record, "sheet/hp/current", 1)]
		ops.append_array(_wake_ops(record))
		return done(ops, "%s rolled a natural 20 on a death save: back up with 1 HP!" % who)
	var ops2: Array = []
	var what := ""
	if roll <= 1:
		f = mini(3, f + 2)
		what = "%s rolled a natural 1 on a death save: two failures (%d/3)" % [who, f]
	elif roll >= 10:
		s = mini(3, s + 1)
		what = "%s succeeded on a death save (%d/3)" % [who, s]
	else:
		f = mini(3, f + 1)
		what = "%s failed a death save (%d/3)" % [who, f]
	ops2.append(CharacterData.set_op(record, "sheet/death_saves", {"successes": s, "failures": f}))
	if s >= 3:
		ops2.append(CharacterData.set_op(record, "sheet/flags/stable", true))
		what += ": stable"
	if f >= 3:
		ops2.append(CharacterData.set_op(record, "sheet/flags/dead", true))
		what += ": dead"
	return done(ops2, what + ".")


## Spends one hit die of `die` sides: heals `roll` + Con modifier (at least 0).
static func spend_hit_die(record: Dictionary, derived: Dictionary, die: int, roll: int) -> Result:
	var dice := CharacterData.hit_dice(_sheet(record), RulesAdapter.class_defs(_sheet(record)))
	var row: Dictionary = dice.get(str(die), {})
	if row.is_empty():
		return Result.fail(&"no_die", "%s has no d%d hit dice." % [name_of(record), die])
	if int(row["spent"]) >= int(row["total"]):
		return Result.fail(&"no_dice_left", "No d%d hit dice left: they come back on a long rest." % die)
	if roll < 1 or roll > die:
		return Result.fail(&"bad_roll", "A d%d roll is between 1 and %d." % [die, die])
	var con := int(((derived.get("abilities", {}) as Dictionary).get("con", {}) as Dictionary).get("mod", 0))
	var gain := maxi(0, roll + con)
	var cur := hp_current(record, derived)
	var mx := hp_max(derived)
	var after := mini(mx, cur + gain)
	var ops: Array = [CharacterData.set_op(record, "sheet/hit_dice_spent/%d" % die, int(row["spent"]) + 1)]
	if after != cur:
		ops.append(CharacterData.set_op(record, "sheet/hp/current", after))
	return done(ops, "%s spent a hit die: d%d rolled %d %+d Con = %d HP (%d/%d)." % [name_of(record), die, roll, con, gain, after, mx])


# ------------------------------------------------------------------------------------------------ slots and resources

## Uses (n > 0) or restores (n < 0) spell slots of `level` (1-9), or pact slots.
static func use_slot(record: Dictionary, derived: Dictionary, level: int, pact: bool = false, n: int = 1) -> Result:
	if pact:
		var p: Dictionary = derived.get("pact_slots", {})
		var total := int(p.get("slots", 0))
		var used := int(CharacterData.read(record, "sheet/spellcasting/pact_slots_used", 0))
		var after := used + n
		if total == 0:
			return Result.fail(&"no_slots", "%s has no pact slots." % name_of(record))
		if after > total:
			return Result.fail(&"no_slots", "No pact slots left: they come back on a short or long rest.")
		if after < 0:
			return Result.fail(&"no_change", "All pact slots are already available.")
		return done([CharacterData.set_op(record, "sheet/spellcasting/pact_slots_used", after)],
			"%s %s a pact slot (%d of %d left)." % [name_of(record), "used" if n > 0 else "got back", total - after, total])
	if level < 1 or level > 9:
		return Result.fail(&"bad_level", "Spell slots go from level 1 to 9.")
	var slots: Array = derived.get("spell_slots", [])
	var total2 := int(slots[level - 1]) if level - 1 < slots.size() else 0
	if total2 == 0:
		return Result.fail(&"no_slots", "%s has no level %d spell slots." % [name_of(record), level])
	var used_list: Array = (CharacterData.read(record, "sheet/spellcasting/slots_used", []) as Array).duplicate()
	while used_list.size() < 9:
		used_list.append(0)
	var after2 := int(used_list[level - 1]) + n
	if after2 > total2:
		return Result.fail(&"no_slots", "No level %d slots left. Cast it with a higher slot, or rest." % level)
	if after2 < 0:
		return Result.fail(&"no_change", "All level %d slots are already available." % level)
	used_list[level - 1] = after2
	return done([CharacterData.set_op(record, "sheet/spellcasting/slots_used", used_list)],
		"%s %s a level %d spell slot (%d of %d left)." % [name_of(record), "used" if n > 0 else "got back", level, total2 - after2, total2])


## A class resource (by feature id) or a custom counter ("counter:<id>"): use n (or restore with n < 0).
static func use_resource(record: Dictionary, derived: Dictionary, key: String, n: int = 1) -> Result:
	var base := ""
	var res: Dictionary = {}
	var label := key
	if key.begins_with("counter:"):
		var cid := key.trim_prefix("counter:")
		res = CharacterData.read(record, "meta/counters/" + cid, {})
		if res.is_empty():
			return Result.fail(&"unknown", "There's no counter called '%s'." % cid)
		base = "meta/counters/" + cid
		label = String(res.get("label", cid))
	else:
		var uses := RulesAdapter.feature_uses(_sheet(record), derived)
		var saved: Dictionary = CharacterData.read(record, "sheet/resources/" + key, {})
		if uses.has(key):
			res = {"max": int((uses[key] as Dictionary)["max"]), "used": int(saved.get("used", 0)), "recharge": String((uses[key] as Dictionary)["recharge"])}
			label = String((uses[key] as Dictionary)["label"])
		elif not saved.is_empty():
			res = saved
		else:
			return Result.fail(&"unknown", "%s doesn't have '%s'." % [name_of(record), key.replace("_", " ")])
		base = "sheet/resources/" + key
	var mx := int(res.get("max", 0))
	var after := int(res.get("used", 0)) + n
	if after > mx:
		var r := ActionModel.use(res, n)
		return Result.fail(&"no_uses", "%s: %s" % [label, r.message])
	if after < 0:
		return Result.fail(&"no_change", "%s is already full (%d)." % [label, mx])
	var ops: Array = []
	if base.begins_with("sheet/") and CharacterData.read(record, base) == null:
		ops.append(CharacterData.set_op(record, base, {"max": mx, "used": after, "recharge": String(res.get("recharge", "long_rest"))}))
	else:
		ops.append(CharacterData.set_op(record, base + "/used", after))
		if base.begins_with("sheet/") and int(CharacterData.read(record, base + "/max", -1)) != mx:
			ops.append(CharacterData.set_op(record, base + "/max", mx))
	return done(ops, "%s %s %s (%d of %d left)." % [name_of(record), "used" if n > 0 else "got back", label, mx - after, mx])


## A custom counter with its own recharge rule (5.5): {"label", "max", "used", "recharge"}.
static func add_counter(record: Dictionary, counter_id: String, label: String, max_uses: int, recharge: String) -> Result:
	var clean := label.strip_edges()
	if clean.is_empty() or clean.length() > 40:
		return Result.fail(&"bad_label", "Give the counter a short name (up to 40 letters).")
	if max_uses < 1 or max_uses > 999:
		return Result.fail(&"bad_max", "A counter holds from 1 to 999.")
	if not ActionModel.RECHARGES.has(recharge):
		return Result.fail(&"bad_recharge", "Pick when it recharges: short rest, long rest, dawn, or never.")
	if CharacterData.read(record, "meta/counters/" + counter_id) != null:
		return Result.fail(&"exists", "There's already a counter with that id.")
	return done([CharacterData.set_op(record, "meta/counters/" + counter_id, {"label": clean, "max": max_uses, "used": 0, "recharge": recharge})],
		"%s added a counter: %s (%d)." % [name_of(record), clean, max_uses])


static func remove_counter(record: Dictionary, counter_id: String) -> Result:
	var c: Variant = CharacterData.read(record, "meta/counters/" + counter_id)
	if c == null:
		return Result.fail(&"unknown", "There's no counter called '%s'." % counter_id)
	return done([CharacterData.set_op(record, "meta/counters/" + counter_id, null)], "%s removed the counter %s." % [name_of(record), (c as Dictionary).get("label", counter_id)])


## Brings the class resources on the sheet in line with the class levels (after level-up or a new build),
## keeping what's been used.
static func sync_resources(record: Dictionary, derived: Dictionary) -> Array:
	var uses := RulesAdapter.feature_uses(_sheet(record), derived)
	var saved: Dictionary = _sheet(record).get("resources", {})
	var next := {}
	for k: Variant in uses:
		var u: Dictionary = uses[k]
		var old: Dictionary = saved.get(k, {})
		next[k] = {"max": int(u["max"]), "used": mini(int(old.get("used", 0)), int(u["max"])), "recharge": String(u["recharge"])}
	for k: Variant in saved:
		if not next.has(k) and not uses.has(k) and String(k).begins_with("custom_"):
			next[k] = saved[k]
	if CharacterData.same(next, saved):
		return []
	return [CharacterData.set_op(record, "sheet/resources", next)]


# ------------------------------------------------------------------------------------------------ conditions

static func _has_condition(conds: Array, cid: String) -> bool:
	for c: Variant in conds:
		if String((c as Dictionary).get("id", "")) == cid:
			return true
	return false


static func add_condition(record: Dictionary, cid: String, level: int = 0, source: String = "", confirm_death: bool = false) -> Result:
	if not RulesAdapter.condition_ids().has(cid):
		return Result.fail(&"unknown", "'%s' isn't a condition. Try poisoned, prone, frightened..." % cid)
	var conds: Array = (_sheet(record).get("conditions", []) as Array).duplicate(true)
	var label := cid.capitalize()
	if cid == "exhaustion":
		var lvl := clampi(level if level > 0 else exhaustion_of(record) + 1, 1, 6)
		return set_exhaustion(record, lvl, confirm_death, source)
	if _has_condition(conds, cid):
		return Result.fail(&"no_change", "%s is already %s." % [name_of(record), label.to_lower()])
	var entry := {"id": cid}
	if not source.is_empty():
		entry["source"] = source.left(80)
	conds.append(entry)
	var ops: Array = [CharacterData.set_op(record, "sheet/conditions", conds)]
	var what := "%s is now %s." % [name_of(record), label.to_lower()]
	if ENDS_CONCENTRATION.has(cid):
		var ended := _end_concentration(record)
		if not ended.is_empty():
			ops.append_array(ended)
			what += " Concentration on %s ends." % RulesAdapter.name_of("spell", String(CharacterData.read(record, "sheet/spellcasting/concentrating_on")))
	return done(ops, what)


static func remove_condition(record: Dictionary, cid: String) -> Result:
	var conds: Array = _sheet(record).get("conditions", [])
	var out: Array = []
	var lvl := 0
	for c: Variant in conds:
		if String((c as Dictionary).get("id", "")) == cid:
			lvl = int((c as Dictionary).get("level", 0))
			if cid == "exhaustion" and lvl > 1:
				var lower := (c as Dictionary).duplicate()
				lower["level"] = lvl - 1
				out.append(lower)
			continue
		out.append(c)
	if out.size() == conds.size() and lvl <= 1:
		return Result.fail(&"no_change", "%s isn't %s." % [name_of(record), cid])
	var what := "%s is no longer %s." % [name_of(record), cid] if not (cid == "exhaustion" and lvl > 1) else "%s's exhaustion drops to %d." % [name_of(record), lvl - 1]
	return done([CharacterData.set_op(record, "sheet/conditions", out)], what)


## The character's exhaustion level (0-6).
static func exhaustion_of(record: Dictionary) -> int:
	return CharacterRules.exhaustion_level(_sheet(record).get("conditions", []))


## Sets exhaustion to `level` (0 removes it). 2014 rules: 1 disadvantage on ability checks (initiative too),
## 2 speed halved, 3 disadvantage on attacks and saves, 4 HP maximum halved, 5 speed 0, 6 death. Level 6 needs
## `confirm_death` (the DM confirms; the code is "confirm_death" otherwise) and marks the character dead.
static func set_exhaustion(record: Dictionary, level: int, confirm_death: bool = false, source: String = "") -> Result:
	var lvl := clampi(level, 0, 6)
	var now := exhaustion_of(record)
	var who := name_of(record)
	if lvl == now:
		return Result.fail(&"no_change", "%s already has %s." % [who, "no exhaustion" if lvl == 0 else "exhaustion level %d" % lvl])
	if lvl >= 6 and not confirm_death:
		return Result.fail(&"confirm_death", "Exhaustion level 6 is death. Confirm to mark %s dead, or choose a lower level." % who)
	var out: Array = []
	for c: Variant in _sheet(record).get("conditions", []):
		if String((c as Dictionary).get("id", "")) != "exhaustion":
			out.append(c)
	if lvl > 0:
		var entry := {"id": "exhaustion", "level": lvl}
		if not source.is_empty():
			entry["source"] = source.left(80)
		out.append(entry)
	var ops: Array = [CharacterData.set_op(record, "sheet/conditions", out)]
	var what := ""
	if lvl == 0:
		what = "%s is no longer exhausted." % who
	else:
		var rows: Array = (RulesAdapter.entry("condition", "exhaustion").get("levels", []) as Array)
		var effects: Array[String] = []
		for r: Variant in rows:
			if int((r as Dictionary).get("level", 0)) <= lvl:
				effects.append(String((r as Dictionary).get("text", "")).to_lower())
		what = "%s has exhaustion level %d%s." % [who, lvl, (": " + ", ".join(effects)) if not effects.is_empty() else ""]
	if lvl >= 6 and not bool(CharacterData.read(record, "sheet/flags/dead", false)):
		ops.append(CharacterData.set_op(record, "sheet/flags/dead", true))
		what = "%s died of exhaustion (level 6)." % who
	return done(ops, what)


## Starts (spell id) or ends ("" ) concentration. Starting a new one ends the old one.
static func set_concentration(record: Dictionary, spell: String) -> Result:
	var now: Variant = CharacterData.read(record, "sheet/spellcasting/concentrating_on")
	var now_s := "" if now == null else String(now)
	if now_s == spell:
		return Result.fail(&"no_change", "Nothing to change.")
	var to: Variant = null if spell.is_empty() else spell
	var ops: Array = [CharacterData.set_op(record, "sheet/spellcasting/concentrating_on", to)]
	if not now_s.is_empty():
		var ended := remove_effects(record, now_s)  # the old spell's effects end with the concentration
		if ended.ok:
			ops.append_array((ended.value as Dictionary)["ops"])
	var what := ""
	if spell.is_empty():
		what = "%s stopped concentrating on %s." % [name_of(record), RulesAdapter.name_of("spell", now_s)]
	elif now_s.is_empty():
		what = "%s is concentrating on %s." % [name_of(record), RulesAdapter.name_of("spell", spell)]
	else:
		what = "%s switched concentration from %s to %s." % [name_of(record), RulesAdapter.name_of("spell", now_s), RulesAdapter.name_of("spell", spell)]
	return done(ops, what)


## Active effects on the sheet (sheet/effects: a spell like Mage Armor, a potion, a magic item's temporary power).
## Each gets "source" (shown in every breakdown) and "id" (the spell id, or a key for removing them together);
## adding effects with an id already there replaces them (casting it again refreshes it).
static func add_effects(record: Dictionary, effects: Array, key: String, source: String, duration: Dictionary = {}) -> Result:
	if effects.is_empty():
		return Result.fail(&"no_effects", "That has no effects Lantern can apply: track it as a note or a condition.")
	if not key.replace("-", "_").is_valid_ascii_identifier():
		return Result.fail(&"bad_key", "Give the effect a short id, like mage_armor.")
	var list: Array = []
	for e: Variant in _sheet(record).get("effects", []):
		if e is Dictionary and String((e as Dictionary).get("id", "")) != key:
			list.append(e)
	for e: Variant in effects:
		if not (e is Dictionary) or String((e as Dictionary).get("target", "")).is_empty() or String((e as Dictionary).get("op", "")).is_empty():
			return Result.fail(&"bad_effect", "Each effect needs a target and an op, like {\"target\": \"ac\", \"op\": \"add\", \"value\": 1}.")
		var c: Dictionary = JsonUtil.round_trip(e)
		c["id"] = key
		c["source"] = source.left(60) if not source.is_empty() else key.replace("_", " ").capitalize()
		if not duration.is_empty():
			c["duration"] = duration.duplicate(true)
		list.append(c)
	return done([CharacterData.set_op(record, "sheet/effects", list)], "%s: %s is in effect." % [name_of(record), source if not source.is_empty() else key])


## Ends the effects added under `key` (a spell id). Fails with "no_change" when there are none.
static func remove_effects(record: Dictionary, key: String) -> Result:
	var all: Array = _sheet(record).get("effects", [])
	var kept: Array = []
	var label := ""
	for e: Variant in all:
		if e is Dictionary and String((e as Dictionary).get("id", "")) == key:
			label = String((e as Dictionary).get("source", key))
			continue
		kept.append(e)
	if kept.size() == all.size():
		return Result.fail(&"no_change", "%s has no effect called %s." % [name_of(record), key])
	return done([CharacterData.set_op(record, "sheet/effects", kept)], "%s: %s ended." % [name_of(record), label])


# ------------------------------------------------------------------------------------------------ inventory

static func find_item(record: Dictionary, uid: String) -> int:
	var inv: Array = _sheet(record).get("inventory", [])
	for i in range(inv.size()):
		if String((inv[i] as Dictionary).get("uid", "")) == uid:
			return i
	return -1


static func item_label(inst: Dictionary) -> String:
	if inst.has("name") and not String(inst["name"]).is_empty():
		return String(inst["name"])
	return RulesAdapter.name_of("item", String(inst.get("item", "")))


## Is this instance a container (backpack, sack, pouch, chest...)?
static func is_container(inst: Dictionary) -> bool:
	var id := String(inst.get("item", ""))
	if (CharacterData.progression().get("container_kinds", []) as Array).has(id):
		return true
	return RulesAdapter.entry("item", id).has("capacity")


## Adds `qty` of an item. Stackable items (same item, no custom name, same container, not equipped) merge.
static func add_item(record: Dictionary, item_id: String, qty: int, uid: String, custom_name: String = "", container: String = "") -> Result:
	if item_id.strip_edges().is_empty():
		return Result.fail(&"no_item", "Pick an item to add.")
	if qty < 1 or qty > 9999:
		return Result.fail(&"bad_qty", "Add between 1 and 9999.")
	if not container.is_empty() and find_item(record, container) < 0:
		return Result.fail(&"no_container", "That container isn't in the inventory any more.")
	var inv: Array = (_sheet(record).get("inventory", []) as Array).duplicate(true)
	var label := custom_name if not custom_name.is_empty() else RulesAdapter.name_of("item", item_id)
	if custom_name.is_empty():
		for i in range(inv.size()):
			var inst: Dictionary = inv[i]
			if String(inst.get("item", "")) == item_id and not inst.has("name") and String(inst.get("container", "")) == container and not bool(inst.get("equipped", false)) and not is_container(inst):
				inst["qty"] = int(inst.get("qty", 1)) + qty
				return done([CharacterData.set_op(record, "sheet/inventory", inv)], "%s got %d × %s." % [name_of(record), qty, label], {"uid": String(inst.get("uid", ""))})
	var inst2 := {"uid": uid, "item": item_id, "qty": qty}
	if not custom_name.is_empty():
		inst2["name"] = custom_name.left(60)
	if not container.is_empty():
		inst2["container"] = container
	inv.append(inst2)
	return done([CharacterData.set_op(record, "sheet/inventory", inv)], "%s got %s%s." % [name_of(record), ("%d × " % qty) if qty > 1 else "", label], {"uid": uid})


## Adds an item instance moved from somewhere else (the stash, a loot pile, another character), keeping what makes
## it that item: its custom name, note and effects (a magic item's powers). Plain items stack like add_item.
## Equipped, attuned and container never travel: the new owner equips and attunes it again.
static func add_instance(record: Dictionary, inst: Dictionary, uid: String) -> Result:
	var item_id := String(inst.get("item", ""))
	var qty := int(inst.get("qty", 1))
	var plain := not inst.has("effects") and not inst.has("note") and String(inst.get("name", "")).is_empty()
	if plain or item_id.is_empty() or qty < 1:
		return add_item(record, item_id, qty, uid, String(inst.get("name", "")))
	var inv: Array = (_sheet(record).get("inventory", []) as Array).duplicate(true)
	var copy := {"uid": uid, "item": item_id, "qty": clampi(qty, 1, 9999)}
	for k: String in ["name", "note", "effects", "two_handed"]:
		if inst.has(k) and inst[k] != null:
			copy[k] = JsonUtil.round_trip(inst[k]) if (inst[k] is Dictionary or inst[k] is Array) else inst[k]
	inv.append(copy)
	return done([CharacterData.set_op(record, "sheet/inventory", inv)], "%s got %s%s." % [name_of(record), ("%d × " % qty) if qty > 1 else "", item_label(copy)], {"uid": uid})


## Removes `qty` (0 = all) of an instance. Anything inside a removed container drops out of it.
## Extra value "removed": the removed instance (with the removed quantity).
static func remove_item(record: Dictionary, uid: String, qty: int = 0) -> Result:
	var i := find_item(record, uid)
	if i < 0:
		return Result.fail(&"no_item", "That item isn't in the inventory any more.")
	var inv: Array = (_sheet(record).get("inventory", []) as Array).duplicate(true)
	var inst: Dictionary = inv[i]
	var have := int(inst.get("qty", 1))
	var take := have if qty <= 0 or qty >= have else qty
	var removed := inst.duplicate(true)
	removed["qty"] = take
	removed.erase("container")
	removed.erase("equipped")
	removed.erase("attuned")
	if take < have:
		inst["qty"] = have - take
	else:
		inv.remove_at(i)
		for other: Variant in inv:
			if String((other as Dictionary).get("container", "")) == uid:
				(other as Dictionary).erase("container")
	return done([CharacterData.set_op(record, "sheet/inventory", inv)], "%s gave up %s%s." % [name_of(record), ("%d × " % take) if take > 1 else "", item_label(inst)], {"removed": removed})


## Equip, attune (at most `max_attuned`), hold in two hands, move into a container, rename or set quantity.
static func update_item(record: Dictionary, uid: String, changes: Dictionary, max_attuned: int = 3) -> Result:
	var i := find_item(record, uid)
	if i < 0:
		return Result.fail(&"no_item", "That item isn't in the inventory any more.")
	var inv: Array = (_sheet(record).get("inventory", []) as Array).duplicate(true)
	var inst: Dictionary = inv[i]
	var label := item_label(inst)
	var bits: Array[String] = []
	for k: Variant in changes:
		var key := String(k)
		var v: Variant = changes[k]
		match key:
			"equipped", "two_handed":
				if bool(v):
					inst[key] = true
				else:
					inst.erase(key)
				if key == "equipped":
					bits.append("equipped" if bool(v) else "unequipped")
					if bool(v):
						inst.erase("container")
				else:
					bits.append("held in two hands" if bool(v) else "held in one hand")
			"attuned":
				if bool(v) and not bool(inst.get("attuned", false)):
					var count := 0
					for other: Variant in inv:
						if bool((other as Dictionary).get("attuned", false)):
							count += 1
					if count >= max_attuned:
						return Result.fail(&"attunement_full", "%s is already attuned to %d items, the most allowed. End one attunement first." % [name_of(record), max_attuned])
				if bool(v):
					inst["attuned"] = true
				else:
					inst.erase("attuned")
				bits.append("attuned" if bool(v) else "no longer attuned")
			"container":
				var target := String(v) if v != null else ""
				if target == uid:
					return Result.fail(&"bad_container", "An item can't go inside itself.")
				if not target.is_empty():
					var ti := find_item(record, target)
					if ti < 0:
						return Result.fail(&"no_container", "That container isn't in the inventory any more.")
					if not is_container(inv[ti] as Dictionary):
						return Result.fail(&"not_container", "%s can't hold other items." % item_label(inv[ti] as Dictionary))
					if _inside(inv, target, uid):
						return Result.fail(&"bad_container", "That container is inside %s already." % label)
					inst["container"] = target
					inst.erase("equipped")
					bits.append("put in %s" % item_label(inv[ti] as Dictionary))
				else:
					inst.erase("container")
					bits.append("taken out")
			"name":
				var n := String(v).strip_edges().left(60)
				if n.is_empty():
					inst.erase("name")
				else:
					inst["name"] = n
				bits.append("renamed")
			"qty":
				var q := int(v)
				if q < 0 or q > 9999:
					return Result.fail(&"bad_qty", "Quantity goes from 0 to 9999.")
				inst["qty"] = q
				bits.append("quantity %d" % q)
			_:
				return Result.fail(&"bad_field", "Items can't change '%s' here." % key)
	if bits.is_empty():
		return Result.fail(&"no_change", "Nothing to change.")
	return done([CharacterData.set_op(record, "sheet/inventory", inv)], "%s: %s %s." % [name_of(record), label, ", ".join(bits)])


## Is `uid` (directly or deeper) inside `holder`?
static func _inside(inv: Array, uid: String, holder: String) -> bool:
	var seen := {}
	var cur := uid
	while not cur.is_empty() and not seen.has(cur):
		seen[cur] = true
		var parent := ""
		for other: Variant in inv:
			if String((other as Dictionary).get("uid", "")) == cur:
				parent = String((other as Dictionary).get("container", ""))
		if parent == holder:
			return true
		cur = parent
	return false


## Adds or spends coins. `delta` {"gp": -5, "sp": 3}: spending makes change automatically.
static func change_coins(record: Dictionary, delta: Dictionary, path: String = "sheet/currency", who: String = "") -> Result:
	var purse: Dictionary = (CharacterData.read(record, path, {}) as Dictionary).duplicate()
	var label := who if not who.is_empty() else name_of(record)
	var gained: Array[String] = []
	var spent: Array[String] = []
	for d: Variant in delta:
		var n := int(delta[d])
		if CharacterData.coin_value(String(d)) <= 0:
			return Result.fail(&"bad_coin", "'%s' isn't a coin. Use cp, sp, ep, gp or pp." % d)
		if n > 0:
			purse[String(d)] = int(purse.get(String(d), 0)) + n
			gained.append("%d %s" % [n, d])
	for d: Variant in delta:
		var n := int(delta[d])
		if n < 0:
			var r := CharacterData.spend_coins(purse, String(d), -n)
			if not r.ok:
				return r
			purse = r.value
			spent.append("%d %s" % [-n, d])
	if gained.is_empty() and spent.is_empty():
		return Result.fail(&"no_change", "Enter an amount of coins.")
	var what := label
	if not gained.is_empty():
		what += " got " + ", ".join(gained)
	if not spent.is_empty():
		what += (" and" if not gained.is_empty() else "") + " spent " + ", ".join(spent)
	return done([CharacterData.set_op(record, path, purse)], "%s (now %s)." % [what, CharacterData.purse_text(purse)])


# ------------------------------------------------------------------------------------------------ xp, spells

## A DM's XP award: adds `amount` (never below 0 XP) and writes it in sheet/xp_log ({amount, reason, by, at},
## the last `keep` awards kept).
static func award_xp(record: Dictionary, amount: int, reason: String, by: String, at_ms: int, keep: int = 100) -> Result:
	if amount == 0:
		return Result.fail(&"no_change", "Enter some XP.")
	var xp := int(_sheet(record).get("xp", 0))
	var after := maxi(0, xp + amount)
	if after == xp:
		return Result.fail(&"no_change", "%s has no XP to take away." % name_of(record))
	var log: Array = (_sheet(record).get("xp_log", []) as Array).duplicate(true)
	var entry := {"amount": after - xp, "by": by, "at": at_ms}
	if not reason.strip_edges().is_empty():
		entry["reason"] = reason.strip_edges().left(120)
	log.append(entry)
	while log.size() > maxi(1, keep):
		log.remove_at(0)
	var what := "%s %s %d XP (%d total)%s" % [name_of(record), "gained" if amount > 0 else "lost", absi(after - xp), after, (" for " + String(entry["reason"])) if entry.has("reason") else ""]
	var lvl := CharacterData.total_level(_sheet(record))
	if lvl > 0 and lvl < 20 and CharacterData.level_for_xp(after) > lvl:
		what += ": enough to level up"
	return done([CharacterData.add_op("sheet/xp", after - xp), CharacterData.set_op(record, "sheet/xp_log", log)], what + ".")


static func add_xp(record: Dictionary, amount: int) -> Result:
	if amount == 0:
		return Result.fail(&"no_change", "Enter some XP.")
	var xp := int(_sheet(record).get("xp", 0))
	var after := maxi(0, xp + amount)
	var what := "%s %s %d XP (%d total)" % [name_of(record), "gained" if amount > 0 else "lost", absi(amount), after]
	var lvl := CharacterData.total_level(_sheet(record))
	if CharacterData.level_for_xp(after) > maxi(lvl, 1) and lvl > 0:
		what += ": enough to level up"
	return done([CharacterData.add_op("sheet/xp", after - xp)], what + ".")


## Adds or removes a spell from the known or prepared list.
static func set_spell(record: Dictionary, spell: String, list: String, on: bool) -> Result:
	if not list in ["known", "prepared"]:
		return Result.fail(&"bad_list", "Spells are either known or prepared.")
	if on and RulesAdapter.entry("spell", spell).is_empty():
		return Result.fail(&"unknown", "There's no spell '%s' in the loaded content." % spell)
	var cur: Array = (CharacterData.read(record, "sheet/spellcasting/" + list, []) as Array).duplicate()
	if on == cur.has(spell):
		return Result.fail(&"no_change", "Nothing to change.")
	if on:
		cur.append(spell)
	else:
		cur.erase(spell)
	var sname := RulesAdapter.name_of("spell", spell)
	var what := "%s %s %s." % [name_of(record), ("learned" if on else "forgot") if list == "known" else ("prepared" if on else "unprepared"), sname]
	return done([CharacterData.set_op(record, "sheet/spellcasting/" + list, cur)], what)


# ------------------------------------------------------------------------------------------------ rests

## A short or long rest (5.9). `hit_dice` (short rest): [{"die": 8, "roll": 5}] already rolled on the host.
static func rest(record: Dictionary, derived: Dictionary, kind: String, hit_dice: Array = []) -> Result:
	if not kind in ["short_rest", "long_rest"]:
		return Result.fail(&"bad_rest", "A rest is short or long.")
	if bool(CharacterData.read(record, "sheet/flags/dead", false)):
		return Result.fail(&"dead", "%s is dead and can't rest." % name_of(record))
	var sim := record.duplicate(true)
	var ops: Array = []
	var notes: Array[String] = []
	var add_ops := func(list: Array) -> void:
		ops.append_array(list)
		CharacterData.apply_ops(sim, list)
	# hit dice first (short rest), on the simulated record so several dice add up
	if kind == "short_rest":
		var healed := 0
		for hv: Variant in hit_dice:
			var h: Dictionary = hv
			var r := spend_hit_die(sim, derived, int(h.get("die", 0)), int(h.get("roll", 0)))
			if not r.ok:
				return r
			var before := hp_current(sim, derived)
			add_ops.call((r.value as Dictionary)["ops"])
			healed += hp_current(sim, derived) - before
		if not hit_dice.is_empty():
			notes.append("spent %d hit %s (+%d HP)" % [hit_dice.size(), "die" if hit_dice.size() == 1 else "dice", healed])
	# limited uses
	var res: Dictionary = (CharacterData.read(sim, "sheet/resources", {}) as Dictionary).duplicate(true)
	var uses := RulesAdapter.feature_uses(_sheet(sim), derived)
	for k: Variant in uses:
		if not res.has(k):
			res[k] = {"max": int((uses[k] as Dictionary)["max"]), "used": 0, "recharge": String((uses[k] as Dictionary)["recharge"])}
	var res_after := {}
	var restored: Array[String] = []
	for k: Variant in res:
		var before: Dictionary = res[k]
		var after := RulesAdapter.rest_uses(before, kind)
		if kind == "long_rest":
			after = RulesAdapter.rest_uses(after, "dawn")
		res_after[k] = after
		if int(after.get("used", 0)) != int(before.get("used", 0)):
			restored.append(String((uses.get(k, {}) as Dictionary).get("label", String(k).replace("_", " ").capitalize())))
	if not CharacterData.same(res_after, CharacterData.read(sim, "sheet/resources", {})):
		add_ops.call([CharacterData.set_op(sim, "sheet/resources", res_after)])
	var counters: Dictionary = CharacterData.read(sim, "meta/counters", {})
	for k: Variant in counters:
		var c: Dictionary = counters[k]
		var after := RulesAdapter.rest_uses(c, kind)
		if kind == "long_rest":
			after = RulesAdapter.rest_uses(after, "dawn")
		if int(after.get("used", 0)) != int(c.get("used", 0)):
			add_ops.call([CharacterData.set_op(sim, "meta/counters/%s/used" % k, int(after.get("used", 0)))])
			restored.append(String(c.get("label", k)))
	# pact slots: short or long
	if int(CharacterData.read(sim, "sheet/spellcasting/pact_slots_used", 0)) > 0:
		add_ops.call([CharacterData.set_op(sim, "sheet/spellcasting/pact_slots_used", 0)])
		restored.append("pact slots")
	if kind == "long_rest":
		var mx := hp_max(derived)
		if hp_current(sim, derived) != mx or CharacterData.read(sim, "sheet/hp/current") == null:
			add_ops.call([CharacterData.set_op(sim, "sheet/hp/current", mx)])
		if hp_temp(sim) > 0:
			add_ops.call([CharacterData.set_op(sim, "sheet/hp/temp", 0)])
		add_ops.call(_wake_ops(sim))
		var used: Array = CharacterData.read(sim, "sheet/spellcasting/slots_used", [])
		var any_used := false
		for u: Variant in used:
			any_used = any_used or int(u) > 0
		if any_used:
			add_ops.call([CharacterData.set_op(sim, "sheet/spellcasting/slots_used", [0, 0, 0, 0, 0, 0, 0, 0, 0])])
			restored.append("spell slots")
		var dice := CharacterData.hit_dice(_sheet(sim), RulesAdapter.class_defs(_sheet(sim)))
		var total := 0
		for d: Variant in dice:
			total += int((dice[d] as Dictionary)["total"])
		var back := RulesAdapter.hit_dice_regained(total)
		var spent: Dictionary = (CharacterData.read(sim, "sheet/hit_dice_spent", {}) as Dictionary).duplicate()
		var regained := 0
		var keys: Array = spent.keys()
		keys.sort_custom(func(a: Variant, b: Variant) -> bool: return int(a) > int(b))  # biggest dice back first
		for d: Variant in keys:
			var n := mini(int(spent[d]), back - regained)
			if n > 0:
				spent[d] = int(spent[d]) - n
				regained += n
			if int(spent[d]) <= 0:
				spent.erase(d)
		if regained > 0:
			add_ops.call([CharacterData.set_op(sim, "sheet/hit_dice_spent", spent)])
			notes.append("regained %d hit %s" % [regained, "die" if regained == 1 else "dice"])
		var conds: Array = CharacterData.read(sim, "sheet/conditions", [])
		for c: Variant in conds:
			if String((c as Dictionary).get("id", "")) == "exhaustion":
				var r2 := remove_condition(sim, "exhaustion")
				if r2.ok:
					add_ops.call((r2.value as Dictionary)["ops"])
					notes.append("exhaustion down by one")
	if not restored.is_empty():
		notes.push_front("restored " + ", ".join(restored))
	var what := "%s took a %s" % [name_of(record), "long rest" if kind == "long_rest" else "short rest"]
	if kind == "long_rest":
		what += " (full HP)"
	if not notes.is_empty():
		what += ": " + "; ".join(notes)
	return done(ops, what + ".")
