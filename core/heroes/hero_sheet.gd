class_name HeroSheet
extends RefCounted
## DEPRECATED (2026-12-06): the one character model is core/character (heroes stream). The lobby uses
## core/heroes/lobby_heroes.gd and opens the sheet screen (&"sheet" with the character id). This file stays only
## until ui/screens/lobby_screen.gd stops using it; then delete it.
## A hero's save file: the 5e character sheet a player gets when they pick their hero in the lobby. The DM's
## PC keeps the real one (with the table); the player's PC keeps a copy (AppPaths.characters_dir()).
##
## Plain data (a Dictionary), checked by clean(). Derived numbers (modifiers, proficiency, skill bonuses)
## are computed, never stored, and come with a Breakdown so every number can explain itself.
##
## Starting sheets come from assets/characters/party_roster.json: player-known facts only (name, ancestry,
## class, size). Everything else starts at sensible defaults for the DM to adjust.

const VERSION := 1
const ROSTER := "res://assets/characters/party_roster.json"
const ABILITIES: PackedStringArray = ["str", "dex", "con", "int", "wis", "cha"]
const ABILITY_NAMES := {"str": "Strength", "dex": "Dexterity", "con": "Constitution", "int": "Intelligence", "wis": "Wisdom", "cha": "Charisma"}
const SKILL_ABILITY := {
	"Acrobatics": "dex", "Animal Handling": "wis", "Arcana": "int", "Athletics": "str", "Deception": "cha", "History": "int",
	"Insight": "wis", "Intimidation": "cha", "Investigation": "int", "Medicine": "wis", "Nature": "int", "Perception": "wis",
	"Performance": "cha", "Persuasion": "cha", "Religion": "int", "Sleight of Hand": "dex", "Stealth": "dex", "Survival": "wis",
}
const COINS: PackedStringArray = ["cp", "sp", "ep", "gp", "pp"]
## What a player may change on their own sheet, by the table's "play/player_sheets" choice.
const PLAYER_KEYS := {"none": [], "inventory": ["inventory", "coins", "notes", "hp"], "all": ["*"]}
const MAX_ITEMS := 200
const MAX_LINES := 100


## A fresh sheet for `id` at `level`, from the roster's player-known facts.
static func starting(id: String, level: int = 1) -> Dictionary:
	var info := roster_entry(id)
	var s := {
		"version": VERSION, "id": id, "name": str(info.get("name", id.capitalize())), "ancestry": str(info.get("ancestry", "")),
		"class": str(info.get("class", "")).get_slice(" (", 0).strip_edges(), "subclass": "", "background": "",
		"size": str(info.get("size", "Medium")), "level": clampi(level, 1, 20), "xp": 0,
		"abilities": {"str": 10, "dex": 10, "con": 10, "int": 10, "wis": 10, "cha": 10},
		"hp": {"max": 10, "current": 10, "temp": 0}, "ac": 10, "speed": 25 if str(info.get("size", "")) == "Small" else 30,
		"saves": [], "skills": [], "expertise": [], "languages": ["Common"],
		"inventory": [], "coins": {"cp": 0, "sp": 0, "ep": 0, "gp": 0, "pp": 0},
		"features": [], "spells": [], "conditions": [], "notes": "",
	}
	return s


## Player-known roster facts for `id` ({} if unknown).
static func roster_entry(id: String) -> Dictionary:
	for c: Dictionary in roster():
		if str(c.get("id", "")) == id:
			return c
	return {}


static func roster() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not FileAccess.file_exists(ROSTER):
		return out
	var r := JsonUtil.read_file(ROSTER)
	if r.ok and r.value is Dictionary:
		for c: Variant in (r.value as Dictionary).get("characters", []):
			if c is Dictionary:
				out.append(c as Dictionary)
	return out


## Makes any received or saved sheet safe: known fields only, numbers in range, lists capped.
static func clean(raw: Dictionary, id: String = "") -> Dictionary:
	var s := starting(id if not id.is_empty() else str(raw.get("id", "hero")))
	for key: String in ["name", "ancestry", "class", "subclass", "background", "size"]:
		if raw.has(key):
			s[key] = str(raw[key]).strip_edges().left(60)
	s["notes"] = str(raw.get("notes", "")).left(8000)
	s["level"] = clampi(int(raw.get("level", s["level"])), 1, 20)
	s["xp"] = clampi(int(raw.get("xp", 0)), 0, 10000000)
	s["ac"] = clampi(int(raw.get("ac", s["ac"])), 0, 40)
	s["speed"] = clampi(int(raw.get("speed", s["speed"])), 0, 200)
	var ab: Variant = raw.get("abilities", {})
	if ab is Dictionary:
		for a in ABILITIES:
			(s["abilities"] as Dictionary)[a] = clampi(int((ab as Dictionary).get(a, 10)), 1, 30)
	var hp: Variant = raw.get("hp", {})
	if hp is Dictionary:
		var mx := clampi(int((hp as Dictionary).get("max", 10)), 1, 999)
		s["hp"] = {"max": mx, "current": clampi(int((hp as Dictionary).get("current", mx)), -mx, mx), "temp": clampi(int((hp as Dictionary).get("temp", 0)), 0, 999)}
	s["saves"] = _pick(raw.get("saves", []), ABILITIES)
	s["skills"] = _pick(raw.get("skills", []), PackedStringArray(SKILL_ABILITY.keys()))
	s["expertise"] = _pick(raw.get("expertise", []), PackedStringArray(SKILL_ABILITY.keys()))
	for key: String in ["languages", "features", "spells", "conditions"]:
		s[key] = _lines(raw.get(key, s[key]))
	var coins: Variant = raw.get("coins", {})
	if coins is Dictionary:
		for c in COINS:
			(s["coins"] as Dictionary)[c] = clampi(int((coins as Dictionary).get(c, 0)), 0, 100000000)
	var items: Array = []
	var inv: Variant = raw.get("inventory", [])
	for it: Variant in (inv as Array if inv is Array else []):
		if not (it is Dictionary) or items.size() >= MAX_ITEMS:
			continue
		var n := str((it as Dictionary).get("name", "")).strip_edges().left(80)
		if n.is_empty():
			continue
		items.append({"name": n, "qty": clampi(int((it as Dictionary).get("qty", 1)), 0, 100000), "weight": clampf(float((it as Dictionary).get("weight", 0.0)), 0.0, 10000.0),
			"equipped": bool((it as Dictionary).get("equipped", false)), "notes": str((it as Dictionary).get("notes", "")).left(300)})
	s["inventory"] = items
	return s


## Applies a player's own edit, keeping only what the table lets players change.
static func player_edit(current: Dictionary, edit: Dictionary, allowed: String) -> Dictionary:
	var keys: Array = PLAYER_KEYS.get(allowed, [])
	if keys.has("*"):
		return clean(edit, str(current.get("id", "")))
	var merged := current.duplicate(true)
	for key: Variant in keys:
		if edit.has(key):
			if key == "hp":
				# players track damage and healing; the maximum stays the DM's
				var hp := (merged["hp"] as Dictionary).duplicate()
				var e: Variant = edit["hp"]
				if e is Dictionary:
					hp["current"] = (e as Dictionary).get("current", hp["current"])
					hp["temp"] = (e as Dictionary).get("temp", hp["temp"])
				merged["hp"] = hp
			else:
				merged[key] = edit[key]
	return clean(merged, str(current.get("id", "")))


static func modifier(score: int) -> int:
	return floori((score - 10) / 2.0)


static func proficiency(level: int) -> int:
	return 2 + (clampi(level, 1, 20) - 1) / 4


static func ability_breakdown(s: Dictionary, a: String) -> Breakdown:
	var score := int((s["abilities"] as Dictionary).get(a, 10))
	return Breakdown.new("%s modifier" % ABILITY_NAMES[a]).add("from a score of %d" % score, modifier(score))


static func skill_breakdown(s: Dictionary, skill: String) -> Breakdown:
	var a := String(SKILL_ABILITY.get(skill, "str"))
	var b := Breakdown.new(skill).add(ABILITY_NAMES[a], modifier(int((s["abilities"] as Dictionary).get(a, 10))))
	if (s["skills"] as Array).has(skill):
		b.add("proficient", proficiency(int(s["level"])))
	if (s["expertise"] as Array).has(skill):
		b.add("expertise", proficiency(int(s["level"])))
	return b


static func save_breakdown(s: Dictionary, a: String) -> Breakdown:
	var b := Breakdown.new("%s save" % ABILITY_NAMES[a]).add(ABILITY_NAMES[a], modifier(int((s["abilities"] as Dictionary).get(a, 10))))
	if (s["saves"] as Array).has(a):
		b.add("proficient", proficiency(int(s["level"])))
	return b


static func carried_weight(s: Dictionary) -> float:
	var w := 0.0
	for it: Variant in s.get("inventory", []):
		w += float((it as Dictionary).get("weight", 0.0)) * int((it as Dictionary).get("qty", 1))
	return w


## "Healthy", "Bloodied" or "Down", for the "status only" health setting.
static func health_status(s: Dictionary) -> String:
	var hp := s.get("hp", {}) as Dictionary
	var cur := int(hp.get("current", 1))
	if cur <= 0:
		return "Down"
	return "Bloodied" if cur * 2 <= int(hp.get("max", 1)) else "Healthy"


## What other players see of this hero, by the table's "play/party_hp" choice.
static func public_view(s: Dictionary, party_hp: String) -> Dictionary:
	var v := {"id": s["id"], "name": s["name"], "ancestry": s["ancestry"], "class": s["class"], "level": s["level"], "conditions": s["conditions"]}
	match party_hp:
		"exact":
			v["hp"] = s["hp"]
		"status":
			v["health"] = health_status(s)
	return v


static func _pick(raw: Variant, allowed: PackedStringArray) -> Array:
	var out: Array = []
	for v: Variant in (raw as Array if raw is Array else []):
		var t := str(v)
		if allowed.has(t) and not out.has(t):
			out.append(t)
	return out


static func _lines(raw: Variant) -> Array:
	var out: Array = []
	for v: Variant in (raw as Array if raw is Array else []):
		var t := str(v).strip_edges().left(300)
		if not t.is_empty() and out.size() < MAX_LINES:
			out.append(t)
	return out
