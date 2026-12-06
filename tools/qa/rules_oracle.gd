extends Node
## QA: the independent combat rules oracle (owner request, relayed by the orchestrator, 2026-12-06).
##
## It plays seeded and scripted fights through the REAL combat commands (the same CombatModule, CharacterModule and
## CombatRunner the table uses) and compares every result with what the SRD 5.1 says. Every expected value is worked out
## in THIS file from the SRD's own arithmetic (hit if the total reaches the AC, a natural 20 always hits, half damage rounds
## down, and so on). It never calls the game's rule helpers to get an expected value, so it does not share the battle or
## rules streams' assumptions: a wrong rule there shows up here as a mismatch.
##
## Sections: attack rolls, cover, advantage and disadvantage, hit points / temporary hit points / healing, death saves and
## massive damage, saving throws, the damage-defence sweep over the whole monster compendium, a sweep of every monster's
## stat block and attacks (content against engine), and the heroes' armour class and attacks (SRD tables).
##
## Output lines: ORACLE_SECTION, ORACLE_MISMATCH (the first 150), ORACLE_NOTE (things worth a look that are not rule
## violations: SRD stat-block oddities, unfinished hero sheets), ORACLE_STREAM, ORACLE_SUMMARY, ORACLE_VERDICT.
## Exit 0 = no mismatch and no harness failure; 1 = at least one; run through tools/qa/rules_oracle.ps1.
## Streams (who to tell): battle = core/combat, rules = core/character + core/rules, content = content/ data,
## character = the heroes' sheets.

const DAMAGE_TYPES: Array[String] = ["acid", "bludgeoning", "cold", "fire", "force", "lightning", "necrotic", "piercing", "poison", "psychic", "radiant", "slashing", "thunder"]
const PHYSICAL: Array[String] = ["bludgeoning", "piercing", "slashing"]
const ABILITIES: Array[String] = ["str", "dex", "con", "int", "wis", "cha"]

# SRD armour: id -> [base AC, adds Dex (1 yes, 0 no), Dex cap (-1 none)]
const ARMOR := {
	"padded_armor": [11, 1, -1], "leather_armor": [11, 1, -1], "studded_leather_armor": [12, 1, -1],
	"hide_armor": [12, 1, 2], "chain_shirt": [13, 1, 2], "scale_mail": [14, 1, 2], "breastplate": [14, 1, 2], "half_plate": [15, 1, 2],
	"ring_mail": [14, 0, -1], "chain_mail": [16, 0, -1], "splint_armor": [17, 0, -1], "plate_armor": [18, 0, -1],
}
# SRD weapons: id -> [dice, damage type, category (simple/martial), ranged (1) or melee (0), finesse (1), thrown (1)]
const WEAPONS := {
	"club": ["1d4", "bludgeoning", "simple", 0, 0, 0], "dagger": ["1d4", "piercing", "simple", 0, 1, 1], "greatclub": ["1d8", "bludgeoning", "simple", 0, 0, 0],
	"handaxe": ["1d6", "slashing", "simple", 0, 0, 1], "javelin": ["1d6", "piercing", "simple", 0, 0, 1], "light_hammer": ["1d4", "bludgeoning", "simple", 0, 0, 1],
	"mace": ["1d6", "bludgeoning", "simple", 0, 0, 0], "quarterstaff": ["1d6", "bludgeoning", "simple", 0, 0, 0], "sickle": ["1d4", "slashing", "simple", 0, 0, 0],
	"spear": ["1d6", "piercing", "simple", 0, 0, 1], "light_crossbow": ["1d8", "piercing", "simple", 1, 0, 0], "shortbow": ["1d6", "piercing", "simple", 1, 0, 0],
	"battleaxe": ["1d8", "slashing", "martial", 0, 0, 0], "flail": ["1d8", "bludgeoning", "martial", 0, 0, 0], "greataxe": ["1d12", "slashing", "martial", 0, 0, 0],
	"greatsword": ["2d6", "slashing", "martial", 0, 0, 0], "longsword": ["1d8", "slashing", "martial", 0, 0, 0], "maul": ["2d6", "bludgeoning", "martial", 0, 0, 0],
	"morningstar": ["1d8", "piercing", "martial", 0, 0, 0], "rapier": ["1d8", "piercing", "martial", 0, 1, 0], "scimitar": ["1d6", "slashing", "martial", 0, 1, 0],
	"shortsword": ["1d6", "piercing", "martial", 0, 1, 0], "trident": ["1d6", "piercing", "martial", 0, 0, 1], "warhammer": ["1d8", "bludgeoning", "martial", 0, 0, 0],
	"hand_crossbow": ["1d6", "piercing", "martial", 1, 0, 0], "heavy_crossbow": ["1d10", "piercing", "martial", 1, 0, 0], "longbow": ["1d8", "piercing", "martial", 1, 0, 0],
}
# Weapons a class is proficient with, beyond its categories (SRD 5.1 class tables).
const CLASS_WEAPONS := {
	"fighter": ["simple", "martial"], "paladin": ["simple", "martial"], "barbarian": ["simple", "martial"], "ranger": ["simple", "martial"],
	"cleric": ["simple"], "warlock": ["simple"],
	"rogue": ["simple", "hand_crossbow", "longsword", "rapier", "shortsword"], "bard": ["simple", "hand_crossbow", "longsword", "rapier", "shortsword"],
	"wizard": ["dagger", "quarterstaff", "light_crossbow"], "sorcerer": ["dagger", "quarterstaff", "light_crossbow"],
}

class _ErrorCounter:
	extends Logger
	var mutex := Mutex.new()
	var errors := 0
	var first: PackedStringArray = PackedStringArray()

	func _log_error(function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		if error_type == Logger.ERROR_TYPE_WARNING:
			return
		mutex.lock()
		errors += 1
		if first.size() < 8:
			first.append("%s (%s:%d in %s)" % [rationale if not rationale.is_empty() else code, file.get_file(), line, function])
		mutex.unlock()


var _errors: _ErrorCounter
var _checks := 0
var _mismatches := 0
var _notes := 0
var _harness_failures := 0
var _printed := 0
var _streams := {}
var _section := ""
var _sec_checks := 0
var _sec_mismatches := 0
var _day_monsters := {}


func _ready() -> void:
	_errors = _ErrorCounter.new()
	OS.add_logger(_errors)
	await get_tree().process_frame
	await get_tree().process_frame
	_load_day_monsters()
	var t0 := Time.get_ticks_msec()
	_section_attacks()
	_section_cover()
	_section_advantage_dice()
	_section_advantage_conditions()
	_section_hit_points()
	_section_death()
	_section_saves()
	_section_defences()
	_section_monsters()
	_section_heroes()
	_finish(float(Time.get_ticks_msec() - t0) / 1000.0)


# ------------------------------------------------------------------------------------------------ bookkeeping

func _begin(title: String) -> void:
	_section = title
	_sec_checks = 0
	_sec_mismatches = 0


func _end() -> void:
	print("ORACLE_SECTION %s checks=%d mismatches=%d" % [_section, _sec_checks, _sec_mismatches])


## One comparison. `stream` says whose rule it was (battle, rules, content, character).
func _eq(stream: String, id: String, got: Variant, want: Variant, what: String = "") -> bool:
	_checks += 1
	_sec_checks += 1
	var row: Dictionary = _streams.get(stream, {"checks": 0, "mismatches": 0})
	row["checks"] = int(row["checks"]) + 1
	var same := str(got) == str(want)
	if not same:
		row["mismatches"] = int(row["mismatches"]) + 1
		_mismatches += 1
		_sec_mismatches += 1
		if _printed < 150:
			_printed += 1
			print("ORACLE_MISMATCH stream=%s section=%s id=[%s] want=%s got=%s%s" % [stream, _section, id, str(want), str(got), (" (%s)" % what) if not what.is_empty() else ""])
	_streams[stream] = row
	return same


func _note(text: String) -> void:
	_notes += 1
	if _notes <= 120:
		print("ORACLE_NOTE %s" % text)


func _harness(text: String) -> void:
	_harness_failures += 1
	print("ORACLE_HARNESS %s: %s" % [_section, text])


func _finish(seconds: float) -> void:
	for stream: String in ["battle", "rules", "content", "character"]:
		var row: Dictionary = _streams.get(stream, {"checks": 0, "mismatches": 0})
		print("ORACLE_STREAM %s checks=%d mismatches=%d" % [stream, int(row["checks"]), int(row["mismatches"])])
	var snap_errors := 0
	var first := PackedStringArray()
	_errors.mutex.lock()
	snap_errors = _errors.errors
	first = _errors.first.duplicate()
	_errors.mutex.unlock()
	for line in first:
		print("ORACLE_ERROR %s" % line)
	print("ORACLE_SUMMARY checks=%d mismatches=%d notes=%d harness_failures=%d script_errors=%d seconds=%.1f" % [_checks, _mismatches, _notes, _harness_failures, snap_errors, seconds])
	var bad := _mismatches > 0 or _harness_failures > 0 or snap_errors > 0 or _checks == 0
	print("ORACLE_VERDICT %s" % ("FAIL" if bad else "PASS"))
	get_tree().quit(1 if bad else 0)


func _load_day_monsters() -> void:
	# Optional, git-ignored: {"day1": ["goblin", ...], ...}. Only used to group the monster sweep's counts.
	var path := "res://docs/qa/private/day_monsters.json"
	if not FileAccess.file_exists(path):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if parsed is Dictionary:
		_day_monsters = parsed


# ------------------------------------------------------------------------------------------------ harness

func _store() -> StateStore:
	var reg := ActionRegistry.new()
	TableModule.register(reg)
	CharacterModule.register(reg)
	CombatModule.register(reg)
	var state := {"format": 1}
	TableModule.initial(state)
	CharacterModule.initial(state)
	CombatModule.initial(state)
	return StateStore.new(reg, state)


func _run(s: StateStore, type: StringName, payload: Dictionary = {}) -> Result:
	return s.dispatch(Command.create(type, payload, "dm"), CommandContext.new("dm", CommandContext.DM, 1000))


func _start(s: StateStore, specs: Array) -> bool:
	var r := _run(s, CombatModule.START, {"combatants": specs})
	if not r.ok:
		_harness("the fight would not start: %s" % r.message)
	return r.ok


func _cb(s: StateStore, who: String) -> Dictionary:
	for c: Variant in CombatState.combatants(s.state).values():
		if String((c as Dictionary).get("name", "")) == who:
			return c
	return {}


func _cid(s: StateStore, who: String) -> String:
	return String(_cb(s, who).get("id", ""))


func _hp(s: StateStore, who: String) -> Dictionary:
	return CombatState.hp(s.state, _cb(s, who))


func _pc(s: StateStore, who: String, abilities: Dictionary = {}, species: String = "human") -> String:
	var ab := {"str": 16, "dex": 12, "con": 14, "int": 10, "wis": 12, "cha": 8}
	ab.merge(abilities, true)
	var sheet := {
		"name": who, "species": species, "background": "acolyte", "abilities": ab,
		"classes": [{"id": "fighter", "level": 3}],
		"proficiencies": {"skills": ["athletics", "perception"]},
		"inventory": [{"uid": "itm_a", "item": "chain_mail", "equipped": true}, {"uid": "itm_b", "item": "longsword", "equipped": true}],
		"currency": {"gp": 10},
	}
	var id := Ids.make("chr_")
	var r := _run(s, CharacterModule.CREATE, {"record": {"sheet": sheet}, "new_id": id, "owner": "p1"})
	if not r.ok:
		_harness("could not create the test character: %s" % r.message)
		return ""
	return id


## A fresh table with one hero (fighter 3) and one foe in a fight. Value: {s, chr, cid, foe, who}.
func _pc_fight(who: String = "Oracle Fighter", species: String = "human") -> Dictionary:
	var s := _store()
	var chr := _pc(s, who, {}, species)
	_start(s, [{"character": chr, "init": 10}, {"name": "Foe", "init": 5, "hp": 99999, "ac": 10}])
	return {"s": s, "chr": chr, "cid": _cid(s, who), "foe": _cid(s, "Foe"), "who": who}


func _d20(natural: int, bonus: int, crit_from: int = 20, source: StringName = &"attack") -> Dictionary:
	var req := RollRequest.new(source, "oracle", "1d20")
	req.add_modifier("bonus", bonus)
	req.crit_range = crit_from
	return (RollResult.resolve(req, ScriptedDiceSource.new([natural])).value as RollResult).to_dict()


func _dmg(formula: String, faces: Array[int], type: String, critical: bool = false) -> Dictionary:
	var req := RollRequest.new(&"damage", "oracle damage", formula)
	req.damage_type = type
	req.critical = critical
	return (RollResult.resolve(req, ScriptedDiceSource.new(faces)).value as RollResult).to_dict()


func _runner(s: StateStore, faces: Array[int]) -> CombatRunner:
	var send := func(type: StringName, payload: Dictionary) -> Result: return _run(s, type, payload)
	var read := func() -> Dictionary: return s.state
	return CombatRunner.new(CombatDice.scripted(faces), read, send)


func _mod(score: int) -> int:
	return floori((score - 10) / 2.0)


## "2d6 + 2" -> {"dice": [[2, 6]], "flat": 2}; a minus sign makes the count negative.
func _parse_formula(f: String) -> Dictionary:
	var dice: Array = []
	var flat := 0
	var re := RegEx.create_from_string("([+-]?)\\s*(\\d+)(?:d(\\d+))?")
	for m: RegExMatch in re.search_all(f):
		var sgn := -1 if m.get_string(1) == "-" else 1
		var n := int(m.get_string(2))
		var sides_text := m.get_string(3)
		if sides_text.is_empty():
			flat += sgn * n
		else:
			dice.append([sgn * n, int(sides_text)])
	return {"dice": dice, "flat": flat}


## The SRD average of a damage or hit point formula: each die averages (sides + 1) / 2, the total rounds down.
func _average(f: String) -> int:
	var p := _parse_formula(f)
	var total := float(int(p["flat"]))
	for d: Variant in p["dice"]:
		total += float((d as Array)[0]) * (float((d as Array)[1]) + 1.0) / 2.0
	return floori(total)


## What the formula comes to when every die shows `face`.
func _all_faces(f: String, face: int) -> int:
	var p := _parse_formula(f)
	var total := int(p["flat"])
	for d: Variant in p["dice"]:
		total += int((d as Array)[0]) * mini(face, int((d as Array)[1]))
	return total


func _dice_count(f: String) -> int:
	var n := 0
	for d: Variant in _parse_formula(f)["dice"]:
		n += absi(int((d as Array)[0]))
	return n


# ------------------------------------------------------------------------------------------------ 1. attack rolls

func _section_attacks() -> void:
	_begin("attack rolls")
	var s := _store()
	var armour_classes: Array[int] = [8, 10, 15, 20, 30]
	var specs: Array = [{"name": "Striker", "init": 30, "hp": 99999, "ac": 10}]
	for ac: int in armour_classes:
		specs.append({"name": "Dummy %d" % ac, "init": 5, "hp": 99999, "ac": ac})
	if not _start(s, specs):
		_end()
		return
	var striker := _cid(s, "Striker")
	for ac: int in armour_classes:
		var target := "Dummy %d" % ac
		for bonus: int in [-2, 0, 3, 7, 12]:
			for nat: int in range(1, 21):
				for crit_from: int in [20, 19]:
					if crit_from == 19 and nat < 18:
						continue
					# SRD: a natural 1 misses and a natural 20 hits whatever the numbers; otherwise the total must reach the AC.
					var want_crit := nat >= crit_from
					var want_hit := nat != 1 and (want_crit or nat + bonus >= ac)
					want_crit = want_crit and want_hit
					var want_dealt := 0
					if want_hit:
						want_dealt = 8 + 6 if want_crit else 8   # 1d8 + 3 showing 5; critical: both dice (5 + 6) + 3
					var id := "AC %d, %+d to hit, natural %d, crits on %d" % [ac, bonus, nat, crit_from]
					var before := int(_hp(s, target)["cur"])
					var r := _attack(s, striker, _cid(s, target), nat, bonus, crit_from, want_hit, want_crit, "")
					if not r.ok:
						_eq("battle", id, "refused (%s)" % String(r.code), "dealt %d" % want_dealt, "the command was refused")
						continue
					_eq("battle", id, before - int(_hp(s, target)["cur"]), want_dealt, "damage dealt")
	_end()


func _attack(s: StateStore, attacker: String, target: String, nat: int, bonus: int, crit_from: int, want_hit: bool, want_crit: bool, cover: String) -> Result:
	var payload := {"attacker": attacker, "target": target, "roll": _d20(nat, bonus, crit_from), "within_5ft": true, "action": {"name": "Oracle blade"}, "damage": []}
	if want_hit:
		var faces: Array[int] = [5]
		if want_crit:
			faces = [5, 6]
		payload["damage"] = [_dmg("1d8 + 3", faces, "slashing", want_crit)]
	if not cover.is_empty():
		payload["cover"] = cover
	return _run(s, CombatModule.ATTACK, payload)


# ------------------------------------------------------------------------------------------------ 2. cover

func _section_cover() -> void:
	_begin("cover")
	var s := _store()
	if not _start(s, [{"name": "Striker", "init": 30, "hp": 99999, "ac": 10}, {"name": "Target", "init": 5, "hp": 99999, "ac": 15}]):
		_end()
		return
	var striker := _cid(s, "Striker")
	var target := _cid(s, "Target")
	# SRD: half cover +2 AC, three-quarters cover +5 AC, total cover can't be targeted directly.
	var bonus_of := {"": 0, "none": 0, "half": 2, "three_quarters": 5}
	for cover: String in ["", "none", "half", "three_quarters"]:
		for nat: int in range(2, 20):
			var total := nat + 3
			var want_hit := total >= 15 + int(bonus_of[cover])
			var id := "cover '%s', natural %d (+3) against AC 15" % [cover, nat]
			var before := int(_hp(s, "Target")["cur"])
			var r := _attack(s, striker, target, nat, 3, 20, want_hit, false, cover)
			if not r.ok:
				_eq("battle", id, "refused (%s)" % String(r.code), "hit=%s" % want_hit, "refused")
				continue
			_eq("battle", id, before - int(_hp(s, "Target")["cur"]) > 0, want_hit, "hit")
	var r2 := _attack(s, striker, target, 15, 3, 20, true, false, "total")
	_eq("battle", "total cover", r2.ok, false, "an attack against a target behind total cover must be refused")
	_end()


# ------------------------------------------------------------------------------------------------ 3. advantage and disadvantage

func _section_advantage_dice() -> void:
	_begin("advantage and disadvantage (dice)")
	for pair: Array in [[4, 15], [15, 4], [9, 9], [1, 20], [20, 1]]:
		var a: int = pair[0]
		var b: int = pair[1]
		for mode: String in ["straight", "advantage", "disadvantage", "both"]:
			var req := RollRequest.new(&"attack", "oracle", "1d20")
			req.add_modifier("bonus", 2)
			if mode == "advantage" or mode == "both":
				req.add_advantage("oracle")
			if mode == "disadvantage" or mode == "both":
				req.add_disadvantage("oracle")
			var res := RollResult.resolve(req, ScriptedDiceSource.new([a, b]))
			if not res.ok:
				_harness("a roll could not be made: %s" % res.message)
				continue
			var roll: RollResult = res.value
			# SRD: advantage = the higher of two d20s, disadvantage = the lower, and any advantage with any disadvantage cancel to one d20.
			var want_nat := a
			var want_state := 0
			if mode == "advantage":
				want_nat = maxi(a, b)
				want_state = 1
			elif mode == "disadvantage":
				want_nat = mini(a, b)
				want_state = -1
			var id := "dice %d and %d, %s" % [a, b, mode]
			_eq("rules", id + " natural", roll.natural, want_nat)
			_eq("rules", id + " total", roll.total, want_nat + 2)
			_eq("rules", id + " state", roll.advantage, want_state)
	_end()


func _section_advantage_conditions() -> void:
	_begin("advantage and disadvantage (conditions)")
	# Attacker's own conditions that give disadvantage on its attack rolls, or advantage (SRD conditions appendix).
	var attacker_conditions: Array = [[], ["blinded"], ["poisoned"], ["prone"], ["restrained"], ["invisible"], ["poisoned", "invisible"]]
	var target_conditions: Array = [[], ["blinded"], ["paralyzed"], ["petrified"], ["restrained"], ["stunned"], ["unconscious"], ["prone"], ["invisible"], ["prone", "invisible"], ["blinded", "invisible"]]
	for ac: Array in attacker_conditions:
		for tc: Array in target_conditions:
			for within: bool in [true, false]:
				var s := _store()
				if not _start(s, [{"name": "Striker", "init": 30, "hp": 99999, "ac": 10}, {"name": "Target", "init": 5, "hp": 99999, "ac": 10}]):
					continue
				for cond: String in ac:
					_run(s, CombatModule.CONDITION_ADD, {"targets": [_cid(s, "Striker")], "condition": cond})
				for cond: String in tc:
					_run(s, CombatModule.CONDITION_ADD, {"targets": [_cid(s, "Target")], "condition": cond})
				var adv := 0
				var dis := 0
				for cond: String in ac:
					if cond in ["blinded", "poisoned", "prone", "restrained"]:
						dis += 1
					if cond == "invisible":
						adv += 1
				for cond: String in tc:
					if cond in ["blinded", "paralyzed", "petrified", "restrained", "stunned", "unconscious"]:
						adv += 1
					if cond == "prone":
						if within:
							adv += 1
						else:
							dis += 1
					if cond == "invisible":
						dis += 1
					if cond == "unconscious":
						# An unconscious creature also falls prone (the engine's condition table says "unconscious includes prone"), so a ranged
						# attacker gets disadvantage from the prone half; within 5 feet the prone half adds advantage.
						if within:
							adv += 1
						else:
							dis += 1
				var want := 0
				if adv > 0 and dis == 0:
					want = 1
				elif dis > 0 and adv == 0:
					want = -1
				var faces: Array[int] = [11, 6, 3, 3, 3, 3]
				var runner := _runner(s, faces)
				var action := {"name": "Oracle strike", "key": "oracle_strike", "list": "actions", "attack": {"kind": "melee_weapon", "bonus": 3}, "damage": [{"formula": "1d6", "type": "slashing"}]}
				var plan := runner.plan_attack(_cid(s, "Striker"), _cid(s, "Target"), action, {"within_5ft": within, "rider": "skip"})
				var id := "attacker %s, target %s, within 5 ft %s" % [str(ac), str(tc), str(within)]
				if not plan.ok:
					_eq("battle", id, "refused (%s)" % String(plan.code), "state %d" % want, "the attack could not be planned")
					continue
				_eq("battle", id, int((plan.value as Dictionary)["advantage"]), want, "advantage state")
				# SRD: against a paralyzed or unconscious target, an attack that hits from within 5 feet is a critical hit. (Natural 11 + 3 = 14 beats AC 10 either way.)
				var want_crit := within and ("paralyzed" in tc or "unconscious" in tc)
				var pv := plan.value as Dictionary
				if pv.has("crit"):
					_eq("battle", id + " (auto-crit)", bool(pv["crit"]), want_crit, "a hit on a paralyzed or unconscious target from within 5 feet is a critical hit")
	_end()


# ------------------------------------------------------------------------------------------------ 4. hit points, temporary hit points, healing

func _pcs(f: Dictionary) -> Dictionary:
	var s: StateStore = f["s"]
	var c := CombatState.combatant(s.state, String(f["cid"]))
	var rec := CombatState.character_of(s.state, c)
	var hp := CombatState.hp(s.state, c)
	var ds := CombatState.death_saves(s.state, c)
	return {"cur": int(hp["cur"]), "max": int(hp["max"]), "temp": int(hp["temp"]), "successes": int(ds["successes"]), "failures": int(ds["failures"]),
		"dead": bool(CharacterData.read(rec, "sheet/flags/dead", false)), "stable": bool(CharacterData.read(rec, "sheet/flags/stable", false)),
		"unconscious": CombatState.has_condition(s.state, c, "unconscious")}


func _hurt(f: Dictionary, amount: int, type: String = "", crit: bool = false) -> Result:
	return _run(f["s"], CombatModule.DAMAGE, {"target": f["cid"], "amount": amount, "type": type, "crit": crit})


func _section_hit_points() -> void:
	_begin("hit points, temporary hit points, healing")
	var f := _pc_fight()
	var mx := int(_pcs(f)["max"])
	_eq("rules", "max HP of a fighter 3 with Con 14 (hit die 10, 3 levels)", mx, 10 + 2 + 2 * (6 + 2), "SRD: 10 + Con at level 1, then 6 + Con per level")
	_hurt(f, 5)
	_eq("rules", "5 damage", _pcs(f)["cur"], mx - 5)
	# Temporary hit points soak damage first and are lost first.
	f = _pc_fight()
	_run(f["s"], CombatModule.TEMP_HP, {"target": f["cid"], "amount": 8})
	_eq("rules", "temp HP given", _pcs(f)["temp"], 8)
	_hurt(f, 5)
	_eq("rules", "5 damage into 8 temp: temp left", _pcs(f)["temp"], 3)
	_eq("rules", "5 damage into 8 temp: HP untouched", _pcs(f)["cur"], mx)
	_hurt(f, 6)
	_eq("rules", "6 more: temp gone", _pcs(f)["temp"], 0)
	_eq("rules", "6 more: 3 reached HP", _pcs(f)["cur"], mx - 3)
	# Temporary hit points do not stack: the higher amount stays (SRD).
	f = _pc_fight()
	_run(f["s"], CombatModule.TEMP_HP, {"target": f["cid"], "amount": 5})
	_run(f["s"], CombatModule.TEMP_HP, {"target": f["cid"], "amount": 3})
	_eq("rules", "temp HP 5 then 3 keeps 5", _pcs(f)["temp"], 5)
	_run(f["s"], CombatModule.TEMP_HP, {"target": f["cid"], "amount": 9})
	_eq("rules", "temp HP 5 then 9 becomes 9", _pcs(f)["temp"], 9)
	# Healing is capped at the maximum and never touches temporary hit points.
	f = _pc_fight()
	_run(f["s"], CombatModule.TEMP_HP, {"target": f["cid"], "amount": 4})
	_hurt(f, 6)   # 4 temp + 2 real
	_eq("rules", "temp 4, damage 6: HP", _pcs(f)["cur"], mx - 2)
	_run(f["s"], CombatModule.HEAL, {"target": f["cid"], "amount": 50})
	_eq("rules", "heal 50 is capped at the maximum", _pcs(f)["cur"], mx)
	_eq("rules", "healing leaves temp alone", _pcs(f)["temp"], 0)
	f = _pc_fight()
	_run(f["s"], CombatModule.TEMP_HP, {"target": f["cid"], "amount": 4})
	_hurt(f, 1)
	_run(f["s"], CombatModule.HEAL, {"target": f["cid"], "amount": 5})
	_eq("rules", "heal does not add temp HP", _pcs(f)["temp"], 3)
	# Massive damage: damage left over after dropping to 0 that equals or exceeds the maximum kills outright.
	f = _pc_fight()
	_hurt(f, mx)
	var st := _pcs(f)
	_eq("rules", "damage equal to HP: at 0", st["cur"], 0)
	_eq("rules", "damage equal to HP: unconscious", st["unconscious"], true)
	_eq("rules", "damage equal to HP: not dead", st["dead"], false)
	f = _pc_fight()
	_hurt(f, mx + mx - 1)
	_eq("rules", "excess max-1 is not instant death", _pcs(f)["dead"], false)
	f = _pc_fight()
	_hurt(f, mx + mx)
	_eq("rules", "excess equal to max is instant death", _pcs(f)["dead"], true)
	# Damage types against a hero: resistance halves (rounded down), as the species rules say.
	var tf := _pc_fight("Oracle Tiefling", "tiefling")
	var tmx := int(_pcs(tf)["max"])
	_hurt(tf, 11, "fire")
	var fire_res := tmx - int(_pcs(tf)["cur"])
	if fire_res == 11:
		_note("a tiefling hero took full damage from fire: the species' fire resistance is missing or the species is not in the content (rules/character stream)")
	_eq("rules", "tiefling hero, 11 fire (resistant, SRD)", fire_res, 5)
	var df := _pc_fight("Oracle Dwarf", "dwarf")
	var dmx := int(_pcs(df)["max"])
	_hurt(df, 11, "poison")
	_eq("rules", "dwarf hero, 11 poison (resistant, SRD)", dmx - int(_pcs(df)["cur"]), 5)
	# Concentration: DC 10 or half the damage, whichever is higher.
	for dealt: int in range(1, 81):
		_eq("rules", "concentration DC after %d damage" % dealt, CombatRules.concentration_dc(dealt), maxi(10, floori(dealt / 2.0)))
	_end()


# ------------------------------------------------------------------------------------------------ 5. death saves

func _save_roll(f: Dictionary, natural: int) -> Result:
	# "death_save" is not a roll source (SOURCES in core/dice/roll_request.gd); a death save is a plain d20 and the engine reads its natural face.
	return _run(f["s"], CombatModule.DEATH_SAVE, {"target": f["cid"], "roll": _d20(natural, 0, 20, &"save")})


func _dying(who: String = "Oracle Fighter") -> Dictionary:
	var f := _pc_fight(who)
	_hurt(f, int(_pcs(f)["max"]))
	return f


func _section_death() -> void:
	_begin("death saves")
	# SRD: 10 or more is a success, 9 or less a failure; a 1 counts as two failures; a 20 brings the hero back with 1 HP;
	# three successes make them stable, three failures kill.
	var f := _dying()
	for n: int in [10, 10, 19]:
		_save_roll(f, n)
	var st := _pcs(f)
	_eq("rules", "10, 10, 19: three successes", st["successes"], 3)
	_eq("rules", "10, 10, 19: stable", st["stable"], true)
	_eq("rules", "10, 10, 19: still at 0 HP", st["cur"], 0)
	_eq("rules", "10, 10, 19: not dead", st["dead"], false)
	f = _dying()
	for n: int in [9, 2, 5]:
		_save_roll(f, n)
	st = _pcs(f)
	_eq("rules", "9, 2, 5: three failures", st["failures"], 3)
	_eq("rules", "9, 2, 5: dead", st["dead"], true)
	f = _dying()
	_save_roll(f, 1)
	_eq("rules", "natural 1 is two failures", _pcs(f)["failures"], 2)
	_save_roll(f, 10)
	st = _pcs(f)
	_eq("rules", "then a 10 is a success (2 failures, 1 success)", "%d/%d" % [st["failures"], st["successes"]], "2/1")
	_save_roll(f, 2)
	_eq("rules", "then a 2: the third failure kills", _pcs(f)["dead"], true)
	f = _dying()
	_save_roll(f, 9)
	_eq("rules", "natural 9 is one failure", _pcs(f)["failures"], 1)
	_save_roll(f, 20)
	st = _pcs(f)
	_eq("rules", "natural 20: back with 1 HP", st["cur"], 1)
	_eq("rules", "natural 20: conscious again", st["unconscious"], false)
	_eq("rules", "natural 20: counters cleared", "%d/%d" % [st["failures"], st["successes"]], "0/0")
	# Damage while at 0 HP: each hit is a failed death save, two for a critical hit; damage equal to the maximum kills.
	f = _dying()
	_hurt(f, 3)
	_eq("rules", "3 damage at 0 HP: one failure", _pcs(f)["failures"], 1)
	f = _dying()
	_hurt(f, 3, "", true)
	_eq("rules", "critical damage at 0 HP: two failures", _pcs(f)["failures"], 2)
	f = _dying()
	_hurt(f, int(_pcs(f)["max"]))
	_eq("rules", "damage of the maximum at 0 HP: dead", _pcs(f)["dead"], true)
	# One melee hit within 5 feet of a dying hero is a critical hit: two failures, once, whatever its damage types.
	f = _dying()
	var r := _foe_hits(f, true, [["1d6", [3, 3], "slashing"], ["1d4", [2, 2], "fire"]])
	if not r.ok:
		_eq("battle", "melee hit on a dying hero", "refused (%s)" % String(r.code), "two failures", r.message)
	else:
		_eq("battle", "melee hit within 5 ft on a dying hero (two damage types): failures", _pcs(f)["failures"], 2, "SRD: one hit is one crit = 2 failures, not 2 per damage type")
	# A hit from range (no auto-crit) with two damage types is ONE hit: one failure.
	f = _dying()
	r = _foe_hits(f, false, [["1d6", [3], "piercing"], ["1d4", [2], "fire"]])
	if not r.ok:
		_eq("battle", "ranged hit on a dying hero", "refused (%s)" % String(r.code), "one failure", r.message)
	else:
		_eq("battle", "ranged hit on a dying hero (two damage types): failures", _pcs(f)["failures"], 1, "SRD: one hit is one failed death save")
	# Healing a dying hero: back on their feet with that many HP and the counters cleared.
	f = _dying()
	_save_roll(f, 9)
	_run(f["s"], CombatModule.HEAL, {"target": f["cid"], "amount": 5})
	st = _pcs(f)
	_eq("rules", "heal 5 at 0 HP: HP", st["cur"], 5)
	_eq("rules", "heal at 0 HP: conscious", st["unconscious"], false)
	_eq("rules", "heal at 0 HP: counters cleared", "%d/%d" % [st["failures"], st["successes"]], "0/0")
	# A stable hero at 0 HP who takes damage is dying again (one failure).
	f = _dying()
	for n: int in [12, 12, 12]:
		_save_roll(f, n)
	_hurt(f, 1)
	st = _pcs(f)
	_eq("rules", "stable hero hit again: no longer stable", st["stable"], false)
	_eq("rules", "stable hero hit again: one failure", st["failures"], 1)
	# The dead stay dead: healing does not raise them.
	f = _dying()
	_hurt(f, int(_pcs(f)["max"]))
	_run(f["s"], CombatModule.HEAL, {"target": f["cid"], "amount": 20})
	_eq("rules", "healing a dead hero does nothing", _pcs(f)["cur"], 0)
	_end()


## The foe hits the hero with a scripted attack (a 20 with +10, so it always hits); `parts` = [[formula, faces, type]].
func _foe_hits(f: Dictionary, within: bool, parts: Array) -> Result:
	var rows: Array = []
	for p: Array in parts:
		var faces: Array[int] = []
		for v: Variant in p[1]:
			faces.append(int(v))
		rows.append(_dmg(String(p[0]), faces, String(p[2]), within))
	return _run(f["s"], CombatModule.ATTACK, {"attacker": f["foe"], "target": f["cid"], "roll": _d20(18, 10), "damage": rows, "within_5ft": within, "action": {"name": "Oracle claw"}})


# ------------------------------------------------------------------------------------------------ 6. saving throws

func _section_saves() -> void:
	_begin("saving throws")
	var s := _store()
	if not _start(s, [{"name": "Caster", "init": 30, "hp": 99999, "ac": 10}, {"name": "Target", "init": 5, "hp": 99999, "ac": 10}]):
		_end()
		return
	var target := _cid(s, "Target")
	var faces: Array[int] = [4, 4, 4, 4, 4, 4, 4, 5]   # 8d6 showing 33
	for dc: int in [10, 14, 20]:
		for nat: int in [1, 5, 9, 10, 11, 13, 20]:
			for bonus: int in [0, 4]:
				for mode: String in ["half", "negates"]:
					var total := nat + bonus
					# SRD: a save succeeds when the total meets or beats the DC; a natural 20 or 1 is not special on a save.
					var success := total >= dc
					var want := 33
					if success:
						want = floori(33 / 2.0) if mode == "half" else 0
					var before := int(_hp(s, "Target")["cur"])
					var r := _run(s, CombatModule.SAVE, {"targets": [target], "ability": "dex", "dc": dc, "on_success": mode, "magical": true,
						"saves": {target: _d20(nat, bonus, 20, &"save")}, "damage": [_dmg("8d6", faces, "fire")]})
					var id := "DC %d, natural %d %+d, %s" % [dc, nat, bonus, mode]
					if not r.ok:
						_eq("battle", id, "refused (%s)" % String(r.code), "dealt %d" % want, r.message)
						continue
					_eq("battle", id, before - int(_hp(s, "Target")["cur"]), want, "damage taken")
	# Conditions that make a creature fail Strength and Dexterity saves on their own (SRD: paralyzed, stunned, unconscious, petrified).
	for cond: String in ["paralyzed", "stunned", "unconscious", "petrified"]:
		var s2 := _store()
		if not _start(s2, [{"name": "Caster", "init": 30, "hp": 99999, "ac": 10}, {"name": "Target", "init": 5, "hp": 99999, "ac": 10}]):
			continue
		var t2 := _cid(s2, "Target")
		_run(s2, CombatModule.CONDITION_ADD, {"targets": [t2], "condition": cond})
		for ab: String in ["str", "dex", "con"]:
			var before2 := int(_hp(s2, "Target")["cur"])
			_run(s2, CombatModule.SAVE, {"targets": [t2], "ability": ab, "dc": 5, "on_success": "half", "magical": true, "saves": {t2: _d20(19, 5, 20, &"save")}, "damage": [_dmg("8d6", faces, "fire")]})
			var want_dealt := 33 if ab != "con" else floori(33 / 2.0)
			if cond == "petrified":
				# SRD: a petrified creature has resistance to all damage, applied after the save's half (rounding down at each step).
				want_dealt = floori(want_dealt / 2.0)
			_eq("battle", "%s target, %s save against DC 5 with a total of 24" % [cond, ab], before2 - int(_hp(s2, "Target")["cur"]), want_dealt, "SRD: auto-fails Str and Dex saves only" + ("; petrified also resists all damage" if cond == "petrified" else ""))
	# Half damage comes before resistance (rounding down each step): a resistant target saving for half takes a quarter.
	var f := _pc_fight("Oracle Tiefling", "tiefling")
	var tmx := int(_pcs(f)["max"])
	_run(f["s"], CombatModule.SAVE, {"targets": [f["cid"]], "ability": "dex", "dc": 5, "on_success": "half", "magical": true, "saves": {f["cid"]: _d20(19, 5, 20, &"save")}, "damage": [_dmg("8d6", faces, "fire")]})
	_eq("rules", "tiefling hero saves for half of 33 fire", tmx - int(_pcs(f)["cur"]), floori(floori(33 / 2.0) / 2.0), "SRD: half (16) then resistance (8)")
	_end()


# ------------------------------------------------------------------------------------------------ 7. damage defences over the monster compendium

func _srd_defend(amount: int, dtype: String, resist: Array, immune: Array, vulnerable: Array, magical: bool) -> int:
	var physical := dtype in PHYSICAL
	var immune_to := dtype in immune
	var resistant := dtype in resist
	if physical and not magical:
		for e: Variant in immune:
			if String(e).begins_with("bps_nonmagical"):
				immune_to = true
		for e: Variant in resist:
			if String(e).begins_with("bps_nonmagical"):
				resistant = true
	if immune_to:
		return 0
	var out := amount
	if resistant:
		out = floori(out / 2.0)
	if dtype in vulnerable:
		out *= 2
	return out


func _section_defences() -> void:
	_begin("damage defences (every monster in the compendium)")
	var checked := 0
	for row: Dictionary in MonsterStats.catalog():
		var mid := String(row["id"])
		var e := MonsterStats.entry(mid)
		var res: Array = e.get("damage_resistances", [])
		var imm: Array = e.get("damage_immunities", [])
		var vul: Array = e.get("damage_vulnerabilities", [])
		if res.is_empty() and imm.is_empty() and vul.is_empty() and checked % 8 != 0:
			checked += 1
			continue
		checked += 1
		var s := _store()
		if not _start(s, [{"monster": mid, "name": "Subject", "init": 5, "hp": 9000}]):
			continue
		for dtype: String in DAMAGE_TYPES:
			for magical: bool in [false, true]:
				var before := int(_hp(s, "Subject")["cur"])
				var r := _run(s, CombatModule.DAMAGE, {"target": _cid(s, "Subject"), "amount": 11, "type": dtype, "magical": magical})
				var want := _srd_defend(11, dtype, res, imm, vul, magical)
				var id := "%s takes 11 %s%s" % [mid, dtype, " (magical)" if magical else ""]
				if not r.ok:
					_eq("battle", id, "refused (%s)" % String(r.code), "dealt %d" % want, r.message)
					continue
				_eq("battle", id, before - int(_hp(s, "Subject")["cur"]), want, "resist %s, immune %s, vulnerable %s" % [str(res), str(imm), str(vul)])
	_end()


# ------------------------------------------------------------------------------------------------ 8. every monster's stat block and attacks

func _pb_for_cr(cr: String) -> int:
	var v := 0.0
	if "/" in cr:
		var parts := cr.split("/")
		v = float(parts[0]) / maxf(1.0, float(parts[1]))
	else:
		v = float(cr)
	if v < 5.0:
		return 2
	if v < 9.0:
		return 3
	if v < 13.0:
		return 4
	if v < 17.0:
		return 5
	if v < 21.0:
		return 6
	if v < 25.0:
		return 7
	if v < 29.0:
		return 8
	return 9


func _day_of(mid: String) -> String:
	for day: Variant in _day_monsters:
		if (_day_monsters[day] as Array).has(mid):
			return String(day)
	return ""


## The damage the hit of an attack deals, from a stat block text: after "Hit:", to the end of that sentence, cut before a variant clause.
func _hit_text(text: String, with_save_rider: bool = false) -> String:   # with_save_rider: keep the next sentence too ("taking 24 (7d6) poison damage on a failed save"), for attacks whose data has a save
	var at := text.find("Hit:")
	if at < 0:
		return text
	var rest := text.substr(at + 4)
	var sentence_end := RegEx.create_from_string("\\.(?=\\s+[A-Z])").search(rest)
	if sentence_end != null and not with_save_rider:
		rest = rest.substr(0, sentence_end.get_start())
	var variant := RegEx.create_from_string(",? or \\d+ \\(").search(rest)
	if variant != null:
		rest = rest.substr(0, variant.get_start())
	return rest


func _section_monsters() -> void:
	_begin("monster stat blocks and attacks (content against engine)")
	var per_day := {}
	var attack_runs := 0
	# One damage part in the stat block text: "9 (2d6 + 2) piercing damage", or a flat "1 piercing damage" (no dice).
	var hit_re := RegEx.create_from_string("(\\d+)(?: \\(([^)]*)\\))? (\\w+) damage")
	var bonus_re := RegEx.create_from_string("([+-]\\d+) to hit")
	for row: Dictionary in MonsterStats.catalog():
		var mid := String(row["id"])
		var e := MonsterStats.entry(mid)
		var stat_abilities: Dictionary = e.get("abilities", {})
		var pb := _pb_for_cr(String(e.get("cr", "0")))
		var day := _day_of(mid)
		# Content: hit points average against their formula (SRD arithmetic), armour class and ability scores present.
		var hp: Dictionary = e.get("hp", {})
		if not String(hp.get("formula", "")).is_empty():
			_eq("content", "%s hit point average" % mid, int(hp.get("average", -1)), _average(String(hp["formula"])), "formula %s" % String(hp["formula"]))
		for ab: String in ABILITIES:
			if not stat_abilities.has(ab):
				_eq("content", "%s has %s" % [mid, ab], false, true, "ability score missing")
		# Saves in the stat block against ability modifier + proficiency bonus (an oddity is a note, not a rule violation).
		var saves: Dictionary = e.get("saves", {})
		for ab: Variant in saves:
			var want_save := _mod(int(stat_abilities.get(String(ab), 10))) + pb
			if int(saves[ab]) != want_save:
				_note("%s: stated %s save %+d, SRD arithmetic (modifier + proficiency %d) gives %+d" % [mid, String(ab), int(saves[ab]), pb, want_save])
		# The engine's view of the creature: AC, hit points and save bonuses as the table shows them.
		var s := _store()
		if not _start(s, [{"monster": mid, "name": "Subject", "init": 5}, {"name": "Dummy", "init": 1, "hp": 99999, "ac": 5}]):
			continue
		var subject := _cb(s, "Subject")
		var acs: Array = e.get("ac", [])
		if not acs.is_empty():
			_eq("battle", "%s armour class at the table" % mid, CombatState.ac(s.state, subject), int((acs[0] as Dictionary).get("value", 10)))
		_eq("battle", "%s hit points at the table" % mid, int(CombatState.hp(s.state, subject)["max"]), int(hp.get("average", 1)))
		for ab: String in ABILITIES:
			var want_bonus := int(saves[ab]) if saves.has(ab) else _mod(int(stat_abilities.get(ab, 10)))
			_eq("battle", "%s %s save at the table" % [mid, ab], CombatState.save_bonus(s.state, subject, ab).total(), want_bonus)
		# Each attack: the text, the data and the engine must agree.
		var actions: Array[Dictionary] = CombatRunner.actions_for(s.state, subject)
		for a: Variant in e.get("actions", []):
			var ad: Dictionary = a
			if not ad.has("attack"):
				continue
			var atk: Dictionary = ad["attack"]
			var text := String(ad.get("text", ""))
			var aid := "%s %s" % [mid, String(ad.get("name", "?"))]
			var mb := bonus_re.search(text)
			if mb != null:
				_eq("content", aid + " to-hit text against data", int(mb.get_string(1)), int(atk.get("bonus", 0)))
			var spent := pb + maxi(_mod(int(stat_abilities.get("str", 10))), _mod(int(stat_abilities.get("dex", 10))))
			var caster_best := pb + maxi(_mod(int(stat_abilities.get("int", 10))), maxi(_mod(int(stat_abilities.get("wis", 10))), _mod(int(stat_abilities.get("cha", 10)))))
			var b := int(atk.get("bonus", 0))
			var matches := false
			for ab: String in ABILITIES:
				if b == pb + _mod(int(stat_abilities.get(ab, 10))):
					matches = true
			if not matches:
				_note("%s: attack bonus %+d is not proficiency %d + any ability modifier (best melee %+d, best spell %+d): an SRD oddity or a typo" % [aid, b, pb, spent, caster_best])
			# The damage text ("9 (2d6 + 2) piercing damage") against the data's formulas, and the average against the formula.
			var texts: Array = hit_re.search_all(_hit_text(text, String((ad.get("save", {}) as Dictionary).get("on_success", "")) == "half"))   # a save that deals half on success has its damage in the next sentence; a disease clause ("6 acid damage every 10 minutes") is not part of the hit   # only the damage of the hit itself (not later riders, not "or ..." variants)
			var dmg: Array = ad.get("damage", [])
			if not dmg.is_empty() and not texts.is_empty():
				_eq("content", aid + " damage parts in text against data", texts.size(), dmg.size())
				for i in mini(texts.size(), dmg.size()):
					var tm: RegExMatch = texts[i]
					var dd: Dictionary = dmg[i]
					_eq("content", aid + " damage formula %d" % i, (tm.get_string(2) if not tm.get_string(2).is_empty() else tm.get_string(1)).replace(" ", ""), String(dd.get("formula", "")).replace(" ", ""))
					_eq("content", aid + " damage type %d" % i, tm.get_string(3), String(dd.get("type", "")))
					_eq("content", aid + " damage average %d against SRD arithmetic" % i, int(tm.get_string(1)), _average(tm.get_string(2)) if not tm.get_string(2).is_empty() else int(tm.get_string(1)))
			# Through the real command: d20 of 15, every damage die showing 2, an AC 5 dummy.
			if dmg.is_empty():
				continue
			var found: Dictionary = {}
			for act: Dictionary in actions:
				if String(act.get("key", "")) == MonsterStats.action_key(ad):
					found = act
					break
			if found.is_empty():
				_eq("battle", aid + " is offered to the DM as an action", false, true)
				continue
			var faces: Array[int] = [15]
			for i in 80:
				faces.append(2)
			var runner := _runner(s, faces)
			var plan := runner.plan_attack(String(subject["id"]), _cid(s, "Dummy"), found, {"within_5ft": true, "rider": "skip"})
			if not plan.ok:
				_eq("battle", aid + " attack planned", "refused (%s)" % String(plan.code), "planned", plan.message)
				continue
			attack_runs += 1
			var payload: Dictionary = (plan.value as Dictionary)["payload"]
			_eq("battle", aid + " to-hit total (15 + bonus)", int((payload["roll"] as Dictionary).get("total", -99)), 15 + b)
			var want_hit := 15 + b >= 5
			_eq("battle", aid + " hit against AC 5", bool((plan.value as Dictionary)["hit"]), want_hit)
			if not want_hit:
				continue
			var want_dealt := 0
			for dd: Variant in dmg:
				want_dealt += maxi(0, _all_faces(String((dd as Dictionary).get("formula", "0")), 2))
			var before := int(_hp(s, "Dummy")["cur"])
			var sent := runner.send_plan(plan.value)
			if not sent.ok:
				_eq("battle", aid + " attack sent", "refused (%s)" % String(sent.code), "accepted", sent.message)
				continue
			_eq("battle", aid + " damage dealt (dice showing 2)", before - int(_hp(s, "Dummy")["cur"]), want_dealt)
			if not day.is_empty():
				per_day[day] = int(per_day.get(day, 0)) + 1
	for day: Variant in per_day:
		print("ORACLE_DAY %s attacks_run=%d" % [String(day), int(per_day[day])])
	print("ORACLE_INFO monster attacks run through the combat commands: %d" % attack_runs)
	_end()


# ------------------------------------------------------------------------------------------------ 9. the heroes

var _race_rows: Dictionary = {}
var _subrace_rows: Dictionary = {}


func _content_rows(path: String) -> Dictionary:
	var out := {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if parsed is Dictionary:
		for e: Variant in (parsed as Dictionary).get("entries", []):
			out[String((e as Dictionary).get("id", ""))] = e
	return out


## The scores the sheet really has: base scores + species bonus + subspecies bonus + the species' free choice (half-elf) + ability increases
## (capped at 20 only when an increase took the score there). This is the SRD sum that core/rules/character_rules.gd builds as a Breakdown;
## the oracle keeps its own copy, read straight from the species files, so a wrong bonus in the content or the engine shows up as a difference.
func _final_abilities(sheet: Dictionary) -> Dictionary:
	if _race_rows.is_empty():
		_race_rows = _content_rows("res://content/srd51/races.json")
		_subrace_rows = _content_rows("res://content/srd51/subraces.json")
		# The project's own species and subspecies (homebrew, e.g. avian: +2 Dex, +1 Wis) add to the SRD ones; a file that is not there is skipped.
		if FileAccess.file_exists("res://content/lantern_extras/races.json"): _race_rows.merge(_content_rows("res://content/lantern_extras/races.json"))
		if FileAccess.file_exists("res://content/lantern_extras/subraces.json"): _subrace_rows.merge(_content_rows("res://content/lantern_extras/subraces.json"))
	var race: Dictionary = _race_rows.get(String(sheet.get("species", "")), {})
	var sub: Dictionary = _subrace_rows.get(String(sheet.get("subspecies", "")), {})
	var base: Dictionary = sheet.get("abilities", {})
	var picks: Array = (sheet.get("species_choices", {}) as Dictionary).get("abilities", [])
	var incs: Dictionary = sheet.get("ability_increases", {})
	var out := {}
	for ab: String in ABILITIES:
		var v := int(base.get(ab, 10))
		v += int((race.get("ability_bonuses", {}) as Dictionary).get(ab, 0))
		v += int((sub.get("ability_bonuses", {}) as Dictionary).get(ab, 0))
		if picks.has(ab):
			v += int((race.get("ability_choices", {}) as Dictionary).get("amount", 1))
		var inc := int(incs.get(ab, 0))
		v += inc
		if v > 20 and inc > 0:
			v = 20
		out[ab] = v
	return out


func _hero_expected(classes: Array, abilities: Dictionary, items: Array, defense: bool = false) -> Dictionary:
	var level := 0
	for c: Variant in classes:
		level += int((c as Dictionary).get("level", 1))
	var pb := 2 + floori((maxi(level, 1) - 1) / 4.0)
	var dex := _mod(int(abilities.get("dex", 10)))
	var ac := 10 + dex
	var armour := ""
	var shield := false
	for it: Variant in items:
		var id := String((it as Dictionary).get("item", ""))
		if not bool((it as Dictionary).get("equipped", false)):
			continue
		if id == "shield":
			shield = true
		elif ARMOR.has(id):
			armour = id
	if not armour.is_empty():
		var row: Array = ARMOR[armour]
		ac = int(row[0])
		if int(row[1]) == 1:
			ac += dex if int(row[2]) < 0 else mini(dex, int(row[2]))
	else:
		var first := String((classes[0] as Dictionary).get("id", ""))
		if first == "barbarian":
			ac = 10 + dex + _mod(int(abilities.get("con", 10)))
		elif first == "monk":
			ac = 10 + dex + _mod(int(abilities.get("wis", 10)))
	if shield:
		ac += 2
	if defense and not armour.is_empty():
		ac += 1   # SRD fighting style "Defense": +1 armour class while wearing armour
	var attacks := {}
	var first_class := String((classes[0] as Dictionary).get("id", ""))
	var profs: Array = CLASS_WEAPONS.get(first_class, [])
	for it: Variant in items:
		var wid := String((it as Dictionary).get("item", ""))
		if not WEAPONS.has(wid) or not bool((it as Dictionary).get("equipped", false)):
			continue
		var w: Array = WEAPONS[wid]
		var ability_mod := _mod(int(abilities.get("str", 10)))
		if int(w[3]) == 1:
			ability_mod = dex
		elif int(w[4]) == 1:
			ability_mod = maxi(ability_mod, dex)
		var proficient := String(w[2]) in profs or wid in profs
		attacks[wid] = {"attack": ability_mod + (pb if proficient else 0), "damage": "%s%+d" % [String(w[0]), ability_mod], "type": String(w[1])}
	return {"ac": ac, "attacks": attacks, "pb": pb}


func _section_heroes() -> void:
	_begin("heroes: armour class and attacks (SRD tables)")
	# Heroes built here from SRD classes, armour and weapons, so every number has an SRD answer.
	var cases: Array = [
		{"name": "fighter, chain mail, longsword", "classes": [{"id": "fighter", "level": 3}], "abilities": {"str": 16, "dex": 12, "con": 14, "int": 10, "wis": 12, "cha": 8},
			"items": [["chain_mail", true], ["longsword", true]]},
		{"name": "paladin, chain mail, shield, longsword", "classes": [{"id": "paladin", "level": 5}], "abilities": {"str": 15, "dex": 10, "con": 13, "int": 8, "wis": 12, "cha": 15},
			"items": [["chain_mail", true], ["shield", true], ["longsword", true], ["javelin", true]]},
		{"name": "rogue, studded leather, rapier, shortbow", "classes": [{"id": "rogue", "level": 4}], "abilities": {"str": 10, "dex": 17, "con": 12, "int": 13, "wis": 10, "cha": 12},
			"items": [["studded_leather_armor", true], ["rapier", true], ["shortbow", true], ["dagger", true]]},
		{"name": "wizard, no armour, quarterstaff, dagger", "classes": [{"id": "wizard", "level": 3}], "abilities": {"str": 8, "dex": 14, "con": 13, "int": 16, "wis": 12, "cha": 10},
			"items": [["quarterstaff", true], ["dagger", true]]},
		{"name": "barbarian, unarmoured, greataxe", "classes": [{"id": "barbarian", "level": 3}], "abilities": {"str": 17, "dex": 14, "con": 16, "int": 8, "wis": 10, "cha": 9},
			"items": [["greataxe", true]]},
		{"name": "cleric, scale mail, shield, mace", "classes": [{"id": "cleric", "level": 3}], "abilities": {"str": 14, "dex": 16, "con": 14, "int": 10, "wis": 17, "cha": 12},
			"items": [["scale_mail", true], ["shield", true], ["mace", true]]},
		{"name": "ranger, hide armour, longbow, shortsword", "classes": [{"id": "ranger", "level": 5}], "abilities": {"str": 12, "dex": 17, "con": 13, "int": 10, "wis": 15, "cha": 8},
			"items": [["hide_armor", true], ["longbow", true], ["shortsword", true]]},
		{"name": "fighter, plate, greatsword", "classes": [{"id": "fighter", "level": 6}], "abilities": {"str": 18, "dex": 8, "con": 16, "int": 10, "wis": 10, "cha": 10},
			"items": [["plate_armor", true], ["greatsword", true]]},
	]
	for c: Dictionary in cases:
		var inv: Array = []
		var n := 0
		for it: Array in c["items"]:
			n += 1
			inv.append({"uid": "itm_o%d" % n, "item": String(it[0]), "equipped": bool(it[1])})
		var sheet := {"name": "Oracle", "species": "human", "background": "acolyte", "abilities": c["abilities"], "classes": c["classes"],
			"proficiencies": {"skills": ["athletics", "perception"]}, "inventory": inv, "currency": {"gp": 1}}
		var d := RulesAdapter.derive(sheet)
		var want := _hero_expected(c["classes"], _final_abilities(sheet), inv)
		var label := String(c["name"])
		var ac_b: Variant = d.get("ac")
		_eq("character", label + ": armour class", (ac_b as Breakdown).total() if ac_b is Breakdown else -1, want["ac"], "SRD armour table")
		var got_attacks: Dictionary = {}
		for a: Variant in d.get("attacks", []):
			var ad: Dictionary = a
			got_attacks[String(ad.get("name", "")).to_lower().replace(" ", "_")] = ad
		var wants: Dictionary = want["attacks"]
		for wid: Variant in wants:
			var key := String(wid)
			var w: Dictionary = wants[wid]
			if not got_attacks.has(key):
				_eq("character", "%s: %s is offered as an attack" % [label, key], false, true)
				continue
			var ga: Dictionary = got_attacks[key]
			var ab: Variant = ga.get("attack")
			_eq("character", "%s: %s to hit" % [label, key], (ab as Breakdown).total() if ab is Breakdown else -999, int(w["attack"]), "ability modifier + proficiency by class and weapon")
			_eq("character", "%s: %s damage" % [label, key], String(ga.get("damage", "")).replace(" ", ""), String(w["damage"]))
			_eq("character", "%s: %s damage type" % [label, key], String(ga.get("damage_type", "")), String(w["type"]))
	# The starter heroes and the sample hero as they are on disk: complete enough to fight with?
	var dir := DirAccess.open("res://content/characters/party")
	if dir != null:
		var files: Array[String] = []
		for f: String in dir.get_files():
			if f.ends_with(".json"):
				files.append(f)
		files.sort()
		for f in files:
			_check_starter("res://content/characters/party/" + f)
	_check_starter("res://content/characters/samples/sera_vale.json")
	_end()


func _check_starter(path: String) -> void:
	if not FileAccess.file_exists(path):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (parsed is Dictionary):
		_note("%s could not be read as JSON" % path.get_file())
		return
	var rec: Dictionary = (parsed as Dictionary).get("record", {})
	var sheet: Dictionary = rec.get("sheet", {})
	var who := path.get_file().get_basename()
	var missing: Array[String] = []
	if (sheet.get("classes", []) as Array).is_empty():
		missing.append("class")
	var ab: Dictionary = sheet.get("abilities", {})
	if ab.size() < 6:
		missing.append("ability scores")
	var armour := false
	var weapon := false
	for it: Variant in sheet.get("inventory", []):
		var id := String((it as Dictionary).get("item", ""))
		if ARMOR.has(id):
			armour = true
		if WEAPONS.has(id):
			weapon = true
	if not armour:
		missing.append("armour")
	if not weapon:
		missing.append("weapon")
	if missing.is_empty():
		var d := RulesAdapter.derive(sheet)
		var want := _hero_expected(sheet["classes"], _final_abilities(sheet), sheet.get("inventory", []), "defense" in ((sheet.get("choices", {}) as Dictionary).get("fighting_style", []) as Array))
		var ac_b: Variant = d.get("ac")
		_eq("character", "%s (on disk): armour class" % who, (ac_b as Breakdown).total() if ac_b is Breakdown else -1, want["ac"], "SRD armour table")
		var got_attacks := {}
		for a: Variant in d.get("attacks", []):
			got_attacks[String((a as Dictionary).get("name", "")).to_lower().replace(" ", "_")] = a
		for wid: Variant in (want["attacks"] as Dictionary):
			var w: Dictionary = want["attacks"][wid]
			if not got_attacks.has(String(wid)):
				_eq("character", "%s (on disk): %s is offered as an attack" % [who, String(wid)], false, true)
				continue
			var ab2: Variant = (got_attacks[String(wid)] as Dictionary).get("attack")
			_eq("character", "%s (on disk): %s to hit" % [who, String(wid)], (ab2 as Breakdown).total() if ab2 is Breakdown else -999, int(w["attack"]))
	else:
		_note("hero sheet %s is not ready for a fight: missing %s (the combat dock would show AC 10 and no attacks)" % [who, ", ".join(missing)])
