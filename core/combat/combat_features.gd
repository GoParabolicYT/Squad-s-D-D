class_name CombatFeatures
extends RefCounted
## Class features a hero uses in a fight (D2-SYS-12), as rules: who has them and how big they are. Pure.
##   Sneak Attack (rogue): +Nd6 once per turn, after a hit with a finesse or ranged weapon, with advantage or
##     an ally of the rogue within 5 ft of the target (and no disadvantage).
##   Divine Smite (paladin 2+): after a melee weapon hit, spend a slot: 2d8 radiant, +1d8 per slot level above
##     1st (5d8 at most), +1d8 against an undead or a fiend.
##   Lay on Hands (paladin): heal from a pool of 5 x paladin level (no effect on undead or constructs).

const SMITE_MAX_DICE := 5


## The character's level in a class (0 when it has none). `c`: a combatant.
static func class_level(state: Dictionary, c: Dictionary, class_id: String) -> int:
	if CombatState.home(state, c) != CombatState.HOME_CHARACTER:
		return 0
	var rows: Variant = (CombatState.character_of(state, c).get("sheet", {}) as Dictionary).get("classes", [])
	if not (rows is Array):
		return 0
	for r: Variant in rows:
		if r is Dictionary and String((r as Dictionary).get("id", "")) == class_id:
			return int((r as Dictionary).get("level", 0))
	return 0


static func sneak_dice(state: Dictionary, c: Dictionary) -> String:
	var lvl := class_level(state, c, "rogue")
	return RulesMath.sneak_attack_dice(lvl) if lvl > 0 else ""


## "3d8" for a 1st-level smite on a ghoul.
static func smite_formula(slot_level: int, undead_or_fiend: bool) -> String:
	var n := mini(2 + maxi(slot_level, 1) - 1, SMITE_MAX_DICE) + (1 if undead_or_fiend else 0)
	return "%dd8" % n


static func is_undead_or_fiend(state: Dictionary, t: Dictionary) -> bool:
	var kinds := CombatRiders.kinds_of(state, t)
	return kinds.has("undead") or kinds.has("fiend")


## Spell slot levels this character can still spend: [1, 1, 2] style list of levels with a free slot.
static func free_slot_levels(state: Dictionary, c: Dictionary) -> Array[int]:
	var out: Array[int] = []
	if CombatState.home(state, c) != CombatState.HOME_CHARACTER:
		return out
	var rec := CombatState.character_of(state, c)
	var d := RulesAdapter.derive(rec.get("sheet", {}))
	var slots: Array = d.get("spell_slots", []) if d.get("spell_slots") is Array else []
	var used: Array = CharacterData.read(rec, "sheet/spellcasting/slots_used", []) if CharacterData.read(rec, "sheet/spellcasting/slots_used", []) is Array else []
	for i in slots.size():
		var left := int(slots[i]) - (int(used[i]) if i < used.size() else 0)
		if left > 0:
			out.append(i + 1)
	return out


## Lay on Hands: {"max", "left"} ({} when the character has no pool).
static func lay_on_hands(state: Dictionary, c: Dictionary) -> Dictionary:
	if CombatState.home(state, c) != CombatState.HOME_CHARACTER:
		return {}
	var res: Variant = CharacterData.read(CombatState.character_of(state, c), "sheet/resources/lay_on_hands", {})
	if res is Dictionary and int((res as Dictionary).get("max", 0)) > 0:
		return {"max": int(res["max"]), "left": int(res["max"]) - int((res as Dictionary).get("used", 0))}
	var lvl := class_level(state, c, "paladin")
	return {"max": lvl * 5, "left": lvl * 5} if lvl > 0 else {}


## This turn's key ("round:turn"): Sneak Attack works once per turn (anyone's turn, e.g. an opportunity attack).
static func turn_key(state: Dictionary) -> String:
	return "%d:%d" % [CombatState.round_number(state), int(CombatState.root(state).get("turn", -1))]


## Whether Sneak Attack applies to a hit: {"ok": bool, "why": String}. `attack`: {"advantage": bool,
## "disadvantage": bool, "finesse_or_ranged": bool}.
static func sneak_eligible(state: Dictionary, a: Dictionary, t: Dictionary, attack: Dictionary) -> Dictionary:
	if sneak_dice(state, a).is_empty():
		return {"ok": false, "why": "not a rogue"}
	if String(a.get("sneak_turn", "")) == turn_key(state):
		return {"ok": false, "why": "already used this turn"}
	if not bool(attack.get("finesse_or_ranged", true)):
		return {"ok": false, "why": "needs a finesse or ranged weapon"}
	if bool(attack.get("disadvantage", false)) and not bool(attack.get("advantage", false)):
		return {"ok": false, "why": "the attack had disadvantage"}
	if bool(attack.get("advantage", false)) and not bool(attack.get("disadvantage", false)):
		return {"ok": true, "why": "advantage"}
	if ally_next_to(state, a, t):
		return {"ok": true, "why": "an ally is next to the target"}
	return {"ok": false, "why": "needs advantage or an ally next to the target"}


## Another creature on the rogue's side (a PC or an ally) within 5 ft of the target, able to act.
static func ally_next_to(state: Dictionary, a: Dictionary, t: Dictionary) -> bool:
	var tt := CombatState.token_of(state, t)
	if tt.is_empty():
		return false
	var map_id := String(CombatState.token_ref(t).get("map", ""))
	var grid: Dictionary = TableData.map_of(state, map_id).get("grid", {})
	var side := String(a.get("kind", "")) == "pc" or bool(a.get("ally", false))
	for c: Dictionary in CombatState.in_order(state):
		if String(c["id"]) == String(a["id"]) or String(c["id"]) == String(t["id"]):
			continue
		var same := (String(c.get("kind", "")) == "pc" or bool(c.get("ally", false))) == side
		if not same or CombatState.is_defeated(state, c) or CombatState.is_dying(state, c):
			continue
		if CombatState.has_condition(state, c, "incapacitated") or CombatState.has_condition(state, c, "paralyzed") or CombatState.has_condition(state, c, "unconscious"):
			continue
		var ct := CombatState.token_of(state, c)
		if ct.is_empty() or String(CombatState.token_ref(c).get("map", "")) != map_id:
			continue
		if CombatReach.gap_ft(state, c, t) <= 5.01:
			return true
	return false


# ------------------------------------------------------------------------------------------------ more rules
# Evasion, Magic Resistance and Gnome Cunning on saves; the fighter's Second Wind and Action Surge.

## Whether a monster's stat block has a trait by name ("Magic Resistance"), case-insensitive.
static func has_trait(c: Dictionary, trait_name: String) -> bool:
	var st: Dictionary = c.get("stat", {}) if c.get("stat") is Dictionary else {}
	for tr: Variant in st.get("traits", []):
		if tr is Dictionary and String((tr as Dictionary).get("name", "")).to_lower() == trait_name.to_lower():
			return true
	return false


## Whether a hero has a class feature by id ("evasion"), from the derived sheet.
static func has_feature(state: Dictionary, c: Dictionary, feature_id: String) -> bool:
	if CombatState.home(state, c) != CombatState.HOME_CHARACTER:
		return false
	var f: Variant = CombatState.derived(state, c).get("features", [])
	return (f is Array and (f as Array).has(feature_id)) or (f is PackedStringArray and (f as PackedStringArray).has(feature_id))


## Evasion (rogue 7, monk 7, or a stat block's trait): on a Dex save for half, a success takes none and a
## failure takes half.
static func evasion(state: Dictionary, c: Dictionary) -> bool:
	return has_feature(state, c, "evasion") or has_trait(c, "evasion")


## Advantage on a save against magic: Magic Resistance (any save against spells and other magical effects)
## or Gnome Cunning (Int, Wis and Cha saves against magic). The source's name, or "".
static func magic_save_advantage(state: Dictionary, c: Dictionary, ability: String) -> String:
	if has_trait(c, "magic resistance"):
		return "Magic Resistance"
	if ability in ["int", "wis", "cha"] and is_gnome(state, c):
		return "Gnome Cunning"
	return ""


static func is_gnome(state: Dictionary, c: Dictionary) -> bool:
	if CombatState.home(state, c) != CombatState.HOME_CHARACTER:
		return false
	var sheet: Dictionary = CombatState.character_of(state, c).get("sheet", {})
	var sp := String(sheet.get("species", sheet.get("race", ""))).to_lower()
	return sp == "gnome" or sp.ends_with("_gnome")


## A limited-use class feature's uses: {"max", "left"} ({} when the hero doesn't have it).
static func uses_left(state: Dictionary, c: Dictionary, feature_id: String) -> Dictionary:
	if CombatState.home(state, c) != CombatState.HOME_CHARACTER:
		return {}
	var rec := CombatState.character_of(state, c)
	var uses := RulesAdapter.feature_uses(rec.get("sheet", {}), CombatState.derived(state, c))
	if not uses.has(feature_id):
		return {}
	var used := int(CharacterData.read(rec, "sheet/resources/%s/used" % feature_id, 0))
	return {"max": int((uses[feature_id] as Dictionary)["max"]), "left": int((uses[feature_id] as Dictionary)["max"]) - used}


## Second Wind (fighter 1): a bonus action, regain 1d10 + fighter level HP. "" when the hero lacks it.
static func second_wind_formula(state: Dictionary, c: Dictionary) -> String:
	var lvl := class_level(state, c, "fighter")
	return "1d10+%d" % lvl if lvl > 0 else ""


# ------------------------------------------------------------------------------------------------ monster traits
# Relentless (a boar), Charge (a boar's tusk after 20 ft straight) and Pounce (a panther's claw after 20 ft).

## Relentless: the most damage it can take and stay up at 1 HP (once per rest), or 0 when it hasn't the trait.
static func relentless_max(c: Dictionary) -> int:
	for tv: Variant in _traits(c):
		var td: Dictionary = tv
		if String(td.get("name", "")).to_lower().begins_with("relentless"):
			var m := RegEx.create_from_string("takes (\\d+) damage or less").search(String(td.get("text", "")))
			return int(m.get_string(1)) if m != null else 0
	return 0


## Charge or Pounce after a hit with the named attack: {"kind": "charge" | "pounce", "attack", "damage"
## ("1d6 slashing" or ""), "dc", "ability", "condition", "text"}, or {} when it doesn't apply.
static func charge_for(c: Dictionary, action_name: String) -> Dictionary:
	for tv: Variant in _traits(c):
		var td: Dictionary = tv
		var n := String(td.get("name", "")).to_lower()
		if not (n == "charge" or n == "pounce"):
			continue
		var text := String(td.get("text", ""))
		var atk := RegEx.create_from_string("hits (?:it|a target|the target|that target)? ?with an? (\\w+) attack").search(text)
		if atk == null or atk.get_string(1).to_lower() != action_name.to_lower():
			continue
		var out := {"kind": n, "attack": atk.get_string(1), "text": text, "damage": "", "dc": 0, "ability": "str", "condition": "prone"}
		var dm := RegEx.create_from_string("extra \\d+ \\((\\d+d\\d+(?: ?[+-] ?\\d+)?)\\) (\\w+) damage").search(text)
		if dm != null:
			out["damage"] = "%s %s" % [dm.get_string(1).replace(" ", ""), dm.get_string(2)]
		var sv := RegEx.create_from_string("DC (\\d+) (\\w+) saving throw").search(text)
		if sv != null:
			out["dc"] = int(sv.get_string(1))
			out["ability"] = String({"strength": "str", "dexterity": "dex", "constitution": "con"}.get(sv.get_string(2).to_lower(), "str"))
		return out
	return {}


static func _traits(c: Dictionary) -> Array:
	var st: Dictionary = c.get("stat", {}) if c.get("stat") is Dictionary else {}
	return st.get("traits", []) if st.get("traits") is Array else []


## Pack Tactics (wolves, kobolds): advantage on an attack when one of its allies, able to act, is within 5 feet
## of the target. The ally's name, or "" (no trait, no tokens to judge by, nobody close). Allies: its own side
## (monsters and NPCs together, or the heroes).
static func pack_ally(state: Dictionary, a: Dictionary, t: Dictionary) -> String:
	if not has_trait(a, "Pack Tactics") or CombatState.token_of(state, t).is_empty():
		return ""
	var heroes := String(a.get("kind", "")) == "pc"
	for v: Variant in CombatState.combatants(state).values():
		var o: Dictionary = v
		if String(o.get("id", "")) == String(a.get("id", "")) or String(o.get("id", "")) == String(t.get("id", "")):
			continue
		if (String(o.get("kind", "")) == "pc") != heroes or CombatState.is_defeated(state, o):
			continue
		if Conditions.incapacitated(CombatState.effects(state, o)) or CombatState.token_of(state, o).is_empty():
			continue
		if CombatRunner._within_5ft(state, o, t, false):
			return String(o.get("name", "an ally"))
	return ""


## A Stench-like aura (a troglodyte's): {"name", "ability", "dc", "condition"} read from the trait, or {}.
## "starts its turn within 5 feet ... DC n Constitution saving throw or be poisoned until the start of ... next turn".
static func aura_of(c: Dictionary) -> Dictionary:
	for tv: Variant in _traits(c):
		var td: Dictionary = tv
		var text := String(td.get("text", "")).to_lower()
		if not text.contains("starts its turn within 5 feet") or not text.contains("saving throw"):
			continue
		var sv := RegEx.create_from_string("dc (\\d+) (\\w+) saving throw").search(text)
		var cond := ""
		for w: String in ["poisoned", "frightened", "stunned", "paralyzed", "blinded", "charmed"]:
			if text.contains("or be " + w):
				cond = w
		if sv == null or cond.is_empty():
			continue
		return {"name": String(td.get("name", "Aura")), "dc": int(sv.get_string(1)),
			"ability": String({"strength": "str", "dexterity": "dex", "constitution": "con", "intelligence": "int", "wisdom": "wis", "charisma": "cha"}.get(sv.get_string(2), "con")),
			"condition": cond, "others_only": text.contains("other than")}
	return {}


## The auras `c` starts its turn in: [{"source": id, "name", "ability", "dc", "condition"}], from creatures with
## one within 5 feet of it (by their tokens), leaving out its own kind ("other than a troglodyte"), creatures that
## can't act, and auras it already shrugged off this fight.
static func auras_on(state: Dictionary, c: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if CombatState.token_of(state, c).is_empty():
		return out
	var immune: Array = c.get("aura_immune", []) if c.get("aura_immune") is Array else []
	for v: Variant in CombatState.combatants(state).values():
		var o: Dictionary = v
		var oid := String(o.get("id", ""))
		if oid == String(c.get("id", "")) or immune.has(oid) or CombatState.is_defeated(state, o):
			continue
		var aura := aura_of(o)
		if bool(aura.get("others_only", false)) and String(o.get("monster", "")) == String(c.get("monster", "")):
			continue
		if aura.is_empty() or CombatState.token_of(state, o).is_empty() or not CombatRunner._within_5ft(state, o, c, false):
			continue
		aura["source"] = oid
		out.append(aura)
	return out


## Parry (a knight, a bandit captain, a gladiator): the AC it adds against one melee attack that would hit it,
## as its reaction. 0 when it has no Parry, or its reaction is spent.
static func parry_bonus(c: Dictionary) -> int:
	var eco: Variant = c.get("economy")
	if not (eco is Dictionary) or int((eco as Dictionary).get("reaction", 0)) <= 0 or bool(c.get("surprised", false)):
		return 0
	var st: Dictionary = c.get("stat", {}) if c.get("stat") is Dictionary else {}
	var rs: Variant = st.get("reactions", [])
	if not (rs is Array):
		return 0
	for rv: Variant in rs:
		if rv is Dictionary and String((rv as Dictionary).get("name", "")).to_lower() == "parry":
			var m := RegEx.create_from_string("adds (\\d+) to its ac").search(String((rv as Dictionary).get("text", "")).to_lower())
			return int(m.get_string(1)) if m != null else 0
	return 0


## Whether Parry turns this hit into a miss: a melee hit, not a critical, that the bonus lifts the AC over.
static func parry_turns(total: int, ac: int, bonus: int, crit: bool, melee: bool) -> bool:
	return bonus > 0 and melee and not crit and total >= ac and total < ac + bonus


## Redirect Attack (a goblin boss): when it is targeted, it can use its reaction to swap places with an ally of
## its kind (same subtype, or the same monster) within 5 feet, who becomes the target. The allies it could pick;
## [] when it has no such reaction, no reaction left, or nobody close.
static func redirect_allies(state: Dictionary, t: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var eco: Variant = t.get("economy")
	if not (eco is Dictionary) or int((eco as Dictionary).get("reaction", 0)) <= 0 or bool(t.get("surprised", false)):
		return out
	var st: Dictionary = t.get("stat", {}) if t.get("stat") is Dictionary else {}
	var has := false
	for rv: Variant in (st.get("reactions", []) if st.get("reactions") is Array else []):
		if rv is Dictionary and String((rv as Dictionary).get("name", "")).to_lower() == "redirect attack":
			has = true
	if not has or CombatState.token_of(state, t).is_empty() or Conditions.incapacitated(CombatState.effects(state, t)):
		return out
	var kind := _kind_of(t)
	if kind.is_empty():
		return out
	for v: Variant in CombatState.combatants(state).values():
		var o: Dictionary = v
		if String(o.get("id", "")) == String(t.get("id", "")) or String(o.get("kind", "")) == "pc" or CombatState.is_defeated(state, o):
			continue
		if _kind_of(o) != kind or CombatState.token_of(state, o).is_empty() or Conditions.incapacitated(CombatState.effects(state, o)):
			continue
		if CombatRunner._within_5ft(state, o, t, false):
			out.append(o)
	return out


## What "its kind" means for Redirect Attack: the stat block's subtype (goblinoid), else its monster id.
static func _kind_of(c: Dictionary) -> String:
	var st: Dictionary = c.get("stat", {}) if c.get("stat") is Dictionary else {}
	var sub := String(st.get("subtype", ""))
	return sub if not sub.is_empty() else String(st.get("id", c.get("monster", "")))


## Incorporeal Movement (a specter, a ghost, a wraith): it moves through creatures and objects, and takes 1d10
## force damage when it ends its turn inside an object (D2-SYS-80).
static func incorporeal(c: Dictionary) -> bool:
	for tv: Variant in _traits(c):
		if String((tv as Dictionary).get("name", "")).to_lower().begins_with("incorporeal movement"):
			return true
	return false


## The object a creature's token stands inside: a solid prop (one that blocks movement) whose footprint holds the
## token's centre, by its label or kind; "" when none (or no token).
static func inside_object(state: Dictionary, c: Dictionary) -> String:
	var tok := CombatState.token_of(state, c)
	if tok.is_empty():
		return ""
	var m := TableData.map_of(state, String(CombatState.token_ref(c).get("map", "")))
	var at := Vector2(float(tok.get("x", 0.0)), float(tok.get("y", 0.0)))
	for pv: Variant in TableData.items(m, "props").values():
		var p: Dictionary = pv
		if bool(p.get("blocks_move", false)) and Geometry2D.is_point_in_polygon(at, PropModule.corners(p)):
			var label := String(p.get("label", ""))
			return label if not label.is_empty() else String(p.get("def", "object")).replace("_", " ")
	return ""


const DAMAGE_WORDS: Array[String] = ["acid", "bludgeoning", "cold", "fire", "force", "lightning", "necrotic", "piercing", "poison",
	"psychic", "radiant", "slashing", "thunder"]


## Regeneration (a troll, a vampire spawn, an oni; D5-SYS-90), from its stat block: {"amount" (HP at the start of
## its turn), "stopped_by" (damage types that switch it off for its next turn: a troll's acid and fire),
## "needs_hp" (only with at least 1 HP), "dies_only_at_turn" (a troll at 0 HP dies only when its turn starts and
## it can't regenerate)}, or {} without the trait.
static func regeneration(c: Dictionary) -> Dictionary:
	for tv: Variant in _traits(c):
		var td: Dictionary = tv
		if not String(td.get("name", "")).to_lower().begins_with("regeneration"):
			continue
		var text := String(td.get("text", "")).to_lower()
		var m := RegEx.create_from_string("regains (\\d+) hit points").search(text)
		if m == null:
			return {}
		var stops: Array[String] = []
		var s := RegEx.create_from_string("takes ([a-z ,]+?) damage").search(text)
		if s != null:
			for w: String in DAMAGE_WORDS:
				if s.get_string(1).contains(w):
					stops.append(w)
		return {"amount": int(m.get_string(1)), "stopped_by": stops, "needs_hp": text.contains("at least 1 hit point"),
			"dies_only_at_turn": text.contains("dies only if it starts its turn with 0 hit points")}
	return {}
