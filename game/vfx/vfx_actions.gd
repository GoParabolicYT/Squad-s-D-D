class_name VfxActions
extends RefCounted
## Which effect a named action plays: a spell, a weapon, an explosive or thrown item, a class feature or a
## monster's attack ("Fire Bolt", "Burning Hands", "Longsword", "Fire Breath (Recharge 5-6)", "Alchemist's fire").
##
## Order: the library's hand-tuned "actions" table, then its explosive "items", then SRD 5.1 spells (shape,
## size, damage, attack or save read from content/srd51), then SRD weapons (melee or ranged and the weapon's
## look), then SRD monster actions (breaths and sprays from their "N-foot cone / line" text).
## A look is {id, kind, damage_type, params, at, per_target, ranged?, weapon?, item?} ({} when unknown):
##   at: "target" (on each target / the area's middle), "caster" (centred on the caster), "front" (a cube
##   or cone that starts at the caster and reaches towards the targets).

const SRD_DIR := "res://content/srd51/"
const AREA_KINDS: Array[String] = ["sphere_burst", "cylinder", "cone", "line", "cube"]
const SCHOOL_STYLE: Dictionary = {"enchantment": "psychic", "illusion": "psychic", "necromancy": "necrotic",
	"evocation": "force", "abjuration": "force", "conjuration": "arcane", "transmutation": "arcane", "divination": "arcane"}
const SHAPE_KIND: Dictionary = {"sphere": "sphere_burst", "cube": "cube", "square": "cube", "cone": "cone",
	"cylinder": "cylinder", "line": "line", "wall": "line", "radius": "sphere_burst", "emanation": "sphere_burst"}

static var _srd_cache: Dictionary = {}

var library: VfxLibrary
var _curated: Dictionary = {}
var _spells: Dictionary = {}
var _weapons: Dictionary = {}
var _monster: Dictionary = {}


func _init(lib: VfxLibrary) -> void:
	library = lib
	var c: Variant = lib.data.get("actions", {})
	if c is Dictionary:
		for k: String in c:
			if k != "about" and (c as Dictionary)[k] is Dictionary:
				_curated[k] = (c as Dictionary)[k]
	if _srd_cache.is_empty():
		_srd_cache = _load_srd()
	_spells = _srd_cache.get("spells", {})
	_weapons = _srd_cache.get("weapons", {})
	_monster = _srd_cache.get("monster", {})


## "Melf's Acid Arrow" -> "melfs_acid_arrow"; "+1 Longsword" -> "longsword"; "Fire Breath (Recharge 5-6)" -> "fire_breath".
static func key_of(name: String) -> String:
	var s := name.strip_edges().to_lower()
	var paren := s.find("(")
	if paren > 0:
		s = s.substr(0, paren)
	s = s.replace("'", "").replace("’", "")
	var out := ""
	for i in s.length():
		var ch := s.unicode_at(i)
		var ok := (ch >= 97 and ch <= 122) or (ch >= 48 and ch <= 57)
		out += String.chr(ch) if ok else "_"
	while out.contains("__"):
		out = out.replace("__", "_")
	out = out.strip_edges().trim_prefix("_").trim_suffix("_")
	if out.begins_with("1_") or out.begins_with("2_") or out.begins_with("3_"):
		out = out.substr(2)
	return out


func spell_ids() -> PackedStringArray:
	return PackedStringArray(_spells.keys())


func curated_ids() -> PackedStringArray:
	return PackedStringArray(_curated.keys())


func srd_loaded() -> bool:
	return not _spells.is_empty()


## The look for a name or id; {} when nothing matches. Tries the whole name, then without leading words
## ("Silvered Shortsword" -> "shortsword", "Flask of Alchemist's Fire" -> "alchemists_fire").
func find(name: String) -> Dictionary:
	var key := key_of(name)
	if key.is_empty():
		return {}
	var words := key.split("_")
	for i in words.size():
		var k := "_".join(words.slice(i))
		var look := _find_key(k)
		if not look.is_empty():
			return look
	return {}


func _find_key(k: String) -> Dictionary:
	if _curated.has(k):
		return _from_curated(k, _curated[k])
	var it := library.item(k)
	if not it.is_empty():
		return {"id": k, "kind": String(it.get("kind", "sphere_burst")), "damage_type": String(it.get("damage_type", "fire")),
			"params": {}, "at": "target", "per_target": false, "item": k}
	if _spells.has(k):
		return _from_spell(k, _spells[k])
	if _weapons.has(k):
		return (_weapons[k] as Dictionary).duplicate(true)
	if _monster.has(k):
		return (_monster[k] as Dictionary).duplicate(true)
	return {}


func _from_curated(k: String, c: Dictionary) -> Dictionary:
	var base := _from_spell(k, _spells[k]) if _spells.has(k) else {}
	var kind := String(c.get("kind", base.get("kind", "spell_bolt")))
	var dtype := String(c.get("damage_type", base.get("damage_type", "")))
	var params: Dictionary = (base.get("params", {}) as Dictionary).duplicate(true) if String(base.get("kind", "")) == kind else {}
	for p: String in ["radius_ft", "length_ft", "width_ft", "height_ft", "count", "explosion", "colour_override", "travel",
			"extra_motifs", "weapon", "shake"]:
		if c.has(p):
			params[p] = c[p]
	var look := {"id": k, "kind": kind, "damage_type": dtype, "params": params,
		"at": String(c.get("at", base.get("at", "target"))), "per_target": bool(c.get("per_target", not AREA_KINDS.has(kind)))}
	if c.has("ranged"):
		look["ranged"] = bool(c["ranged"])
	if c.has("condition"):
		look["condition"] = String(c["condition"])
	if c.has("weapon"):
		look["weapon"] = String(c["weapon"])
	return look


## An SRD spell -> a look, from its range, area, attack, save, damage and healing.
func _from_spell(k: String, s: Dictionary) -> Dictionary:
	var dmg: Array = s.get("damage", []) if s.get("damage") is Array else []
	var dtype := ""
	var count := 1
	if not dmg.is_empty() and dmg[0] is Dictionary:
		dtype = String((dmg[0] as Dictionary).get("type", ""))
		count = maxi(1, int((dmg[0] as Dictionary).get("instances", 1)))
	var rng: Dictionary = s.get("range", {}) if s.get("range") is Dictionary else {}
	var rkind := String(rng.get("kind", "ranged"))
	var area: Dictionary = s.get("area", {}) if s.get("area") is Dictionary else {}
	var attack := String(s.get("attack", ""))
	var school_style := String(SCHOOL_STYLE.get(String(s.get("school", "")), "arcane"))
	var heals := s.has("healing") or String((s.get("scaling", {}) as Dictionary).get("applies_to", "")) == "healing"
	var look := {"id": k, "kind": "spell_bolt", "damage_type": dtype, "params": {}, "at": "target", "per_target": true}
	var p: Dictionary = look["params"]
	if heals:
		look["kind"] = "heal"
		look["damage_type"] = ""
		return look
	if attack == "ranged_spell":
		look["kind"] = "spell_bolt"
		look["ranged"] = true
		if count > 1:
			p["count"] = count
		return look
	if attack == "melee_spell":
		look["kind"] = "melee_hit"
		look["ranged"] = false
		return look
	if not area.is_empty():
		var shape := String(area.get("shape", "sphere"))
		var kind := String(SHAPE_KIND.get(shape, "sphere_burst"))
		var size := float(area.get("size", 20))
		look["kind"] = kind
		look["per_target"] = false
		match kind:
			"sphere_burst":
				p["radius_ft"] = size
			"cylinder":
				p["radius_ft"] = size
				p["height_ft"] = float(area.get("height", 40))
			"cone":
				p["length_ft"] = size
				look["at"] = "front"
			"line":
				p["length_ft"] = size
				p["width_ft"] = float(area.get("width", 5))
				look["at"] = "front"
			"cube":
				p["length_ft"] = size
		if rkind == "self" and kind in ["sphere_burst", "cylinder"]:
			look["at"] = "caster"
		elif rkind == "self" and kind == "cube":
			look["at"] = "front"
		if dtype.is_empty():
			look["damage_type"] = school_style
			p["explosion"] = 0.0
		return look
	if not dtype.is_empty():
		look["kind"] = "melee_hit" if rkind == "touch" else "spell_bolt"
		if count > 1:
			p["count"] = count
		return look
	# No damage: a condition on whoever must save, or a buff / summon / step on the caster or the one touched.
	var name := String(s.get("name", k)).to_lower()
	if s.has("save"):
		look["kind"] = "condition_apply"
		look["damage_type"] = school_style
		return look
	if name.contains("step") or name.contains("teleport") or name.contains("door") or name.contains("blink"):
		look["kind"] = "teleport"
		look["damage_type"] = "arcane"
		look["at"] = "caster"
		return look
	if name.begins_with("conjure") or name.begins_with("summon") or name.begins_with("find ") or name.begins_with("animate") or name.contains("servant"):
		look["kind"] = "summon"
		look["damage_type"] = school_style if school_style != "force" else "arcane"
		return look
	look["kind"] = "shield" if String(s.get("school", "")) == "abjuration" else "aura"
	look["damage_type"] = school_style
	look["at"] = "caster" if rkind == "self" else "target"
	return look


static func _load_srd() -> Dictionary:
	var spells := {}
	var weapons := {}
	var monster := {}
	var dir := DirAccess.open(SRD_DIR)
	if dir == null:
		return {"spells": spells, "weapons": weapons, "monster": monster}
	for f: String in dir.get_files():
		if not f.ends_with(".json"):
			continue
		var is_spells := f.begins_with("spells_")
		var is_monsters := f.begins_with("monsters_")
		if not (is_spells or is_monsters or f == "weapons.json"):
			continue
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(SRD_DIR + f))
		if not (parsed is Dictionary):
			continue
		var entries: Variant = (parsed as Dictionary).get("entries", [])
		if not (entries is Array):
			continue
		for e: Variant in entries:
			if not (e is Dictionary):
				continue
			var d: Dictionary = e
			if is_spells:
				spells[key_of(String(d.get("id", d.get("name", ""))))] = d
			elif is_monsters:
				for a: Variant in d.get("actions", []) if d.get("actions") is Array else []:
					if a is Dictionary:
						var look := _monster_look(a as Dictionary)
						var mk := key_of(String((a as Dictionary).get("name", "")))
						if not look.is_empty() and not mk.is_empty() and not monster.has(mk):
							monster[mk] = look
			else:
				var wk := key_of(String(d.get("id", d.get("name", ""))))
				var dm: Variant = d.get("damage")
				var wtype := String((dm as Dictionary).get("type", "")) if dm is Dictionary else ""
				var ranged := String(d.get("range_type", "melee")) == "ranged"
				var wlook := {"id": wk, "kind": "projectile" if ranged else "melee_hit", "damage_type": wtype,
					"params": {}, "at": "target", "per_target": true, "weapon": wtype}
				if ranged:
					wlook["ranged"] = true
				weapons[wk] = wlook
	return {"spells": spells, "weapons": weapons, "monster": monster}


## A monster action: weapon or spell attacks keep their reach; breaths and sprays read "N-foot cone / line".
static func _monster_look(a: Dictionary) -> Dictionary:
	var dmg: Variant = a.get("damage")
	var dtype := ""
	if dmg is Array and not (dmg as Array).is_empty() and (dmg as Array)[0] is Dictionary:
		dtype = String(((dmg as Array)[0] as Dictionary).get("type", ""))
	var text := String(a.get("text", "")).to_lower()
	var re := RegEx.create_from_string("(\\d+)-foot[- ](cone|line|cube|radius|sphere|cylinder)")
	var m := re.search(text)
	var at: Variant = a.get("attack")
	if m != null and not dtype.is_empty():
		var shape := m.get_string(2)
		var kind := String(SHAPE_KIND.get(shape, "sphere_burst"))
		var size := float(m.get_string(1))
		var p := {}
		match kind:
			"cone", "cube":
				p["length_ft"] = size
			"line":
				p["length_ft"] = size
				p["width_ft"] = 5.0
			_:
				p["radius_ft"] = size
		return {"id": key_of(String(a.get("name", ""))), "kind": kind, "damage_type": dtype, "params": p,
			"at": "front" if kind in ["cone", "line", "cube"] else "target", "per_target": false}
	if at is Dictionary and not dtype.is_empty():
		var ak := String((at as Dictionary).get("kind", "melee_weapon"))
		var ranged := ak.begins_with("ranged")
		var physical := VfxLibrary.PHYSICAL.has(dtype)
		var kind2 := ("projectile" if physical else "spell_bolt") if ranged else "melee_hit"
		var look := {"id": key_of(String(a.get("name", ""))), "kind": kind2, "damage_type": dtype, "params": {},
			"at": "target", "per_target": true, "ranged": ranged}
		if physical:
			look["weapon"] = dtype
		return look
	return {}
