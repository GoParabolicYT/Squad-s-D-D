class_name AiProfiles
extends RefCounted
## The monster AI's data (core/combat/data/ai_profiles.json): generic behaviour profiles (brute, pack,
## ranged kiter, skirmisher, caster, ambusher, guard, cowardly, undead, boss), which monster plays which,
## on-hit riders, special moves (Pounce, Charge, Aggressive, Nimble Escape), extra actions (a caster's spells)
## and fallback stat blocks for SRD monsters the content pack doesn't have yet.
##
## A private mapping (PRIVATE_FILE, on the DM's PC only, never committed) can add story names and per-creature
## overrides: {"monsters": {srd_id: {...}}, "by_name": {"lower-case name": {"monster": srd_id, "profile": ..., ...}}}.
##
## Pure and read-only: the files are loaded once and cached; profile_for() returns merged copies.

const DATA_FILE := "res://core/combat/data/ai_profiles.json"
const PRIVATE_FILE := "res://campaign/monsters/behaviour.json"
## The story's enemy groups (private, on the DM's PC): each group's token name -> the monster it really is, so
## a creature with a story name plays as its monster even when it borrows another's numbers.
const PRESETS_DIR := "res://campaign/encounters"

static var _data: Dictionary = {}
static var _private: Dictionary = {}
## lower-case name (no trailing number) -> {"monster": srd id}, from the encounter presets
static var _presets: Dictionary = {}
static var _loaded := false
static var _words: Dictionary = {}
static var _name_re: RegEx = null


static func data() -> Dictionary:
	if not _loaded:
		_loaded = true
		var r := JsonUtil.read_file(DATA_FILE)
		_data = r.value if r.ok and r.value is Dictionary else {}
		var p := JsonUtil.read_file(CampaignFiles.path("monsters/behaviour.json"))  # the DM pack's copy, else res://campaign/
		_private = p.value if p.ok and p.value is Dictionary else {}
		_presets = {}
		if DirAccess.dir_exists_absolute(PRESETS_DIR):
			for f: String in DirAccess.get_files_at(PRESETS_DIR):
				if f.get_extension() == "json":
					var r2 := JsonUtil.read_file(PRESETS_DIR.path_join(f))
					if r2.ok and r2.value is Dictionary:
						_presets.merge(names_from_presets(r2.value), true)
	return _data


## Story names -> monsters from an encounter presets document ({"presets": [{"groups": [{"monster", "name"}]}]}):
## {"lower-case name": {"monster": srd id}}, leaving out names that already say the monster.
static func names_from_presets(doc: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for pv: Variant in doc.get("presets", []):
		if not (pv is Dictionary):
			continue
		for gv: Variant in (pv as Dictionary).get("groups", []):
			if not (gv is Dictionary):
				continue
			var g: Dictionary = gv
			var nm := name_key(String(g.get("name", "")))
			var mid := String(g.get("monster", ""))
			if nm.is_empty() or mid.is_empty() or nm == mid.replace("_", " "):
				continue
			out[nm] = {"monster": mid}
	return out


## Tests and tools: replace the story names read from the encounter presets.
static func set_presets(doc: Dictionary) -> void:
	data()
	_presets = names_from_presets(doc)


## Tests and tools: replace the private mapping (pass {} to clear it).
static func set_private(mapping: Dictionary) -> void:
	data()
	_private = mapping.duplicate(true)


static func section(key: String) -> Dictionary:
	var v: Variant = data().get(key, {})
	return v if v is Dictionary else {}


static func words(key: String) -> PackedStringArray:
	if _words.has(key):
		return _words[key]
	var out := PackedStringArray()
	for v: Variant in data().get(key, []):
		out.append(String(v))
	_words[key] = out
	return out


static func profile_ids() -> PackedStringArray:
	var ids := PackedStringArray()
	for k: Variant in section("profiles"):
		ids.append(String(k))
	ids.sort()
	return ids


static func mode_ids() -> PackedStringArray:
	var out := PackedStringArray()
	for m: Variant in data().get("modes", []):
		out.append(String((m as Dictionary).get("id", "")))
	return out


static func default_mode() -> String:
	return String(data().get("default_mode", "suggest"))


static func step_delay_ms() -> int:
	return int(data().get("step_delay_ms", 900))


## A base profile by id (a copy), or the fallback profile.
static func base_profile(id: String) -> Dictionary:
	var profiles := section("profiles")
	var p: Variant = profiles.get(id, profiles.get(String(data().get("fallback_profile", "brute")), {}))
	var out: Dictionary = (p as Dictionary).duplicate(true) if p is Dictionary else {}
	out["id"] = id if profiles.has(id) else String(data().get("fallback_profile", "brute"))
	return out


## "Goblin 3" -> "goblin", "Giant Boar" -> "giant_boar".
static func name_key(n: String) -> String:
	if _name_re == null:
		_name_re = RegEx.create_from_string("\\s*\\d+$")
	return _name_re.sub(n.strip_edges(), "").strip_edges().to_lower()


## The monster id the AI should treat a combatant as: its SRD id, else a private by_name entry, else its
## name when that names a known monster or fallback stat block ("Giant Boar 2" -> giant_boar).
static func monster_id_of(c: Dictionary) -> String:
	var mid := String(c.get("monster", ""))
	var named := _by_name(c)
	if named.has("monster"):
		return String(named["monster"])
	var key := name_key(String(c.get("name", ""))).replace(" ", "_").replace("-", "_")
	var known := section("fallback_stats").has(key) or section("monsters").has(key)
	if not mid.is_empty():
		# "Goblin Boss" that combat guessed as a plain goblin: the fuller name the data knows wins (it plays
		# as the boss; combat's own stat block still decides its numbers)
		if known and key != mid and key.begins_with(mid + "_"):
			return key
		return mid
	return key if known else ""


## A story name's entry: the private behaviour mapping's, else the encounter presets' ({} when neither).
static func _by_name(c: Dictionary) -> Dictionary:
	data()
	var key := name_key(String(c.get("name", "")))
	var by: Variant = _private.get("by_name", {})
	if by is Dictionary:
		var v: Variant = (by as Dictionary).get(key, {})
		if v is Dictionary and not (v as Dictionary).is_empty():
			return v
	var pv: Variant = _presets.get(key, {})
	return pv if pv is Dictionary else {}


## The monster's mapping entry, public then private, merged (deep for "target" and "morale").
static func monster_entry(mid: String, c: Dictionary = {}) -> Dictionary:
	var out: Dictionary = {}
	var pub: Variant = section("monsters").get(mid, {})
	if pub is Dictionary:
		out = (pub as Dictionary).duplicate(true)
	var priv_m: Variant = (_private.get("monsters", {}) as Dictionary).get(mid, {}) if _private.get("monsters", {}) is Dictionary else {}
	if priv_m is Dictionary:
		out = merge(out, priv_m)
	var named := _by_name(c)
	if not named.is_empty():
		out = merge(out, named)
	return out


## Deep-ish merge: nested dictionaries merge, everything else is replaced.
static func merge(base: Dictionary, over: Variant) -> Dictionary:
	var out := base.duplicate(true)
	if not (over is Dictionary):
		return out
	for k: Variant in over:
		var v: Variant = (over as Dictionary)[k]
		if v is Dictionary and out.get(k) is Dictionary:
			out[k] = merge(out[k], v)
		else:
			out[k] = v.duplicate(true) if (v is Dictionary or v is Array) else v
	return out


## The full profile for a combatant: base profile, then the monster's overrides, then an explicit override
## (the DM picked a profile in the AI panel). Keys: everything in the base profile, plus "monster" (the id the
## AI used), "monster_entry", "leader", "ambush", "pounce", "charge", "aggressive", "exit".
static func profile_for(c: Dictionary, override_id: String = "") -> Dictionary:
	var mid := monster_id_of(c)
	var entry := monster_entry(mid, c)
	var pid := override_id
	if pid.is_empty():
		pid = String(entry.get("profile", ""))
	if pid.is_empty():
		pid = _guess_profile(stat_for(c))
	var p := base_profile(pid)
	var over := entry.duplicate(true)
	over.erase("profile")
	if not override_id.is_empty():
		# the DM's choice wins over the monster's own move and target tuning; morale stays the monster's
		for k: String in ["target", "move", "attack", "keep_ft"]:
			over.erase(k)
	p = merge(p, over)
	p["monster"] = mid
	p["profile"] = String(p.get("id", pid))
	if not p.has("leader"):
		p["leader"] = false
	return p


## A best guess when nothing maps the monster: undead are relentless, beasts hunt in packs or brawl,
## Int 4 or less plays like a brute, anything with a ranged attack and no better melee kites.
static func _guess_profile(st: Dictionary) -> String:
	if st.is_empty():
		return String(data().get("fallback_profile", "brute"))
	if String(st.get("creature_type", "")) == "undead":
		return "undead"
	for t: Variant in st.get("traits", []):
		var tn := String((t as Dictionary).get("name", "")).to_lower()
		if tn.begins_with("pack tactics"):
			return "pack"
		if tn.begins_with("nimble escape"):
			return "skirmisher"
	var best_melee := 0.0
	var best_ranged := 0.0
	for a: Variant in st.get("actions", []):
		var ad: Dictionary = a
		var atk: Dictionary = ad.get("attack", {}) if ad.get("attack") is Dictionary else {}
		if atk.is_empty():
			continue
		var avg := 0.0
		for d: Variant in ad.get("damage", []):
			avg += float((d as Dictionary).get("average", 0))
		var kind := String(atk.get("kind", ""))
		if kind.begins_with("ranged"):
			best_ranged = maxf(best_ranged, avg)
		else:
			best_melee = maxf(best_melee, avg)
			if kind.contains("ranged"):
				best_ranged = maxf(best_ranged, avg * 0.9)
	if best_ranged > best_melee:
		return "ranged_kiter"
	return "brute"


## The stat block the AI reads for a combatant: its snapshot, else a fallback block from the data (an NPC
## token named like a missing SRD monster), plus the extra actions the data lists for that monster (a
## caster's spells), each tagged {"list", "key", "extra": true}.
static func stat_for(c: Dictionary) -> Dictionary:
	var st: Dictionary = (c.get("stat", {}) as Dictionary).duplicate(true) if c.get("stat") is Dictionary else {}
	var mid := monster_id_of(c)
	if st.is_empty() and not mid.is_empty():
		var fb: Variant = section("fallback_stats").get(mid, {})
		if fb is Dictionary:
			st = (fb as Dictionary).duplicate(true)
		if st.is_empty():
			st = MonsterStats.entry(mid).duplicate(true)
	return st


## Extra actions (spells the stat block only names in its Spellcasting text) for this combatant.
static func extra_actions(c: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var mid := monster_id_of(c)
	var list: Variant = section("extra_actions").get(mid, [])
	if list is Array:
		for a: Variant in list:
			var ad: Dictionary = (a as Dictionary).duplicate(true)
			ad["key"] = MonsterStats.action_key(ad)
			ad["extra"] = true
			out.append(ad)
	return out


## The on-hit rider for "monster:action_key", or {} (shared data: read it, don't change it).
static func rider(mid: String, action_key: String) -> Dictionary:
	var r: Variant = section("riders").get("%s:%s" % [mid, action_key], {})
	return r if r is Dictionary else {}


## Monster ids whose fall breaks this monster's morale.
static func leaders_of(mid: String) -> PackedStringArray:
	var out := PackedStringArray()
	for v: Variant in section("leaders").get(mid, []):
		out.append(String(v))
	return out


static func fallback_stat(mid: String) -> Dictionary:
	var fb: Variant = section("fallback_stats").get(mid, {})
	return (fb as Dictionary).duplicate(true) if fb is Dictionary else {}
