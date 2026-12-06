class_name DiceSet
extends RefCounted
## Dice sets (Phase 6.3 customisation): how a player's dice look. Purely cosmetic: a set never changes a result.
##
## A set is a plain Dictionary (schema: game/dice/data/dice_set.schema.json), small enough to sync to every
## player, so everyone sees each player's dice the same way. Presets live in game/dice/data/presets/ and every
## model-pack set (DicePackLibrary) is a preset too. Players' own sets are saved in <user folder>/dice_sets/
## (AppPaths.root(), so test runs and extra profiles keep their own).
## Share codes are "LDS1:" + base64 of the JSON, checked against the schema and size-limited on import.
##
## Who sees which dice: effective() applies the DM's "uniform dice" table rule and each viewer's "show
## everyone's dice in my set" option.

const FORMAT := "lantern.dice_set"
const VERSION := 1
const SCHEMA_PATH := "res://game/dice/data/dice_set.schema.json"
const SKINS_PATH := "res://game/dice/data/dice_skins.json"
const PRESET_DIR := "res://game/dice/data/presets"
const CODE_PREFIX := "LDS1:"
const MAX_JSON_BYTES := 4096
const MAX_CODE_LENGTH := 6000
const KINDS: Array[String] = ["d4", "d6", "d8", "d10", "d100", "d12", "d20"]
const DM_DEFAULT_PRESET := "dm_emberfire"
## Varied starting sets for players (by seat), so a new table doesn't look like one bag of dice.
const PLAYER_DEFAULTS: Array[String] = ["ivory_scholar", "midnight_galaxy", "dragons_hoard", "frost_crystal", "oak_grove", "obsidian_kintsugi", "sunset_swirl", "jade_temple"]

const DEFAULT_STYLE := {
	"material": "resin", "pattern": "none", "primary": "#efe5cf", "secondary": "#b89a6a", "ink": "#22160c",
	"tint": "#ffffff", "glow_color": "#ffb347", "finish": "gloss", "metallic": 0.0, "roughness": 0.2,
	"pattern_scale": 1.0, "glow": 0.0, "font": "classic", "numbers": "painted", "rounding": 0.5, "size": 1.0,
}
const DEFAULT_EFFECTS := {"trail": "none", "landing": "dust", "crit": "golden_burst", "fumble": "smoke"}

static var _schema: Dictionary = {}


## Where saved sets and dice preferences live.
static func user_dir() -> String:
	return AppPaths.root().path_join("dice_sets")


static func prefs_file() -> String:
	return user_dir().path_join("_prefs.json")

static var _skins: Dictionary = {}
static var _presets: Dictionary = {}  # preset id -> set
static var _preset_order: PackedStringArray = []


## A complete default set.
static func defaults(set_name: String = "My Dice") -> Dictionary:
	return {"format": FORMAT, "version": VERSION, "name": set_name, "model": "", "style": DEFAULT_STYLE.duplicate(),
		"overrides": {}, "effects": DEFAULT_EFFECTS.duplicate(), "sound": "stone"}


## The schema (loaded once).
static func schema() -> Dictionary:
	if _schema.is_empty():
		_schema = JsonUtil.read_file(SCHEMA_PATH).value_or({})
	return _schema


## dice_skins.json: materials, finishes, fonts, patterns, effects and their labels.
static func skins() -> Dictionary:
	if _skins.is_empty():
		_skins = JsonUtil.read_file(SKINS_PATH).value_or({})
	return _skins


## Checks a set against the schema and fills in anything missing. Value: the complete set.
static func validate(data: Variant) -> Result:
	if not (data is Dictionary):
		return Result.fail(&"not_a_set", "That isn't a dice set.")
	var checked := DiceSchema.validate(data, schema(), "This dice set")
	if not checked.ok:
		return checked
	return Result.success(normalize(data))


## Fills in missing fields with defaults (a valid set stays the same otherwise).
static func normalize(data: Dictionary) -> Dictionary:
	var out := defaults(String(data.get("name", "My Dice")))
	out["model"] = String(data.get("model", ""))
	var style: Dictionary = out["style"]
	style.merge(data.get("style", {}) as Dictionary, true)
	var overrides := {}
	var given: Dictionary = data.get("overrides", {})
	for kind: String in KINDS:
		if given.has(kind) and given[kind] is Dictionary and not (given[kind] as Dictionary).is_empty():
			overrides[kind] = (given[kind] as Dictionary).duplicate()
	out["overrides"] = overrides
	var effects: Dictionary = out["effects"]
	effects.merge(data.get("effects", {}) as Dictionary, true)
	out["sound"] = String(data.get("sound", sound_of_material(String(style["material"]))))
	return out


## The style for one kind of die: the set's style with that kind's overrides on top.
static func style_for(dice_set: Dictionary, kind: String) -> Dictionary:
	var style: Dictionary = DEFAULT_STYLE.duplicate()
	style.merge(dice_set.get("style", {}) as Dictionary, true)
	var overrides: Dictionary = dice_set.get("overrides", {})
	if overrides.has(kind):
		style.merge(overrides[kind] as Dictionary, true)
	return style


## The impact sound a material makes, for sets that don't say.
static func sound_of_material(material: String) -> String:
	var mats: Dictionary = skins().get("materials", {})
	return String((mats.get(material, {}) as Dictionary).get("sound", "stone"))


# ------------------------------------------------------------------------------------------------ share codes

## A copyable text code for a set: "LDS1:" + base64 of its JSON.
static func to_code(dice_set: Dictionary) -> String:
	return CODE_PREFIX + Marshalls.utf8_to_base64(JSON.stringify(dice_set, "", true))


## Reads a share code. Value: the complete, checked set. Plain-English failures for anything else.
static func from_code(code: String) -> Result:
	var text := code.strip_edges().replace("\n", "").replace("\r", "").replace(" ", "")
	if text.is_empty():
		return Result.fail(&"empty", "Paste a dice code first. They start with %s" % CODE_PREFIX)
	if text.length() > MAX_CODE_LENGTH:
		return Result.fail(&"too_long", "That code is too long to be a dice set.")
	if not text.begins_with(CODE_PREFIX):
		return Result.fail(&"not_a_code", "That isn't a Lantern dice code. They start with %s" % CODE_PREFIX)
	var body := text.substr(CODE_PREFIX.length())
	var valid := RegEx.create_from_string("^[A-Za-z0-9+/]+={0,2}$")
	if valid.search(body) == null or body.length() % 4 != 0:
		return Result.fail(&"bad_code", "That code is damaged: some characters are missing or changed. Copy it again.")
	var bytes := Marshalls.base64_to_raw(body)
	if bytes.size() > MAX_JSON_BYTES:
		return Result.fail(&"too_long", "That code is too long to be a dice set.")
	var json := bytes.get_string_from_utf8()
	var parsed := JsonUtil.parse(json)
	if not parsed.ok:
		return Result.fail(&"bad_code", "That code is damaged and can't be read. Copy it again.")
	var checked := validate(parsed.value)
	if not checked.ok:
		return Result.fail(&"bad_set", "That code holds a dice set Lantern can't use: %s" % checked.message)
	return checked


# ------------------------------------------------------------------------------------------------ presets

## Preset ids in gallery order: the JSON presets (DM default first), then every model-pack set.
static func preset_ids() -> PackedStringArray:
	_load_presets()
	return _preset_order


static func preset(id: String) -> Dictionary:
	_load_presets()
	return (_presets.get(id, {}) as Dictionary).duplicate(true)


## The DM's dice by default: the Emberfire model set (glowing flame numbers).
static func dm_default() -> Dictionary:
	var p := preset(DM_DEFAULT_PRESET)
	return p if not p.is_empty() else defaults("DM Dice")


## A starting set for the player in seat `index` (0-based), varied around the table.
static func player_default(index: int) -> Dictionary:
	var p := preset(PLAYER_DEFAULTS[posmod(index, PLAYER_DEFAULTS.size())])
	return p if not p.is_empty() else defaults()


## A random but good-looking procedural set.
static func random_set(rng: RandomNumberGenerator) -> Dictionary:
	var dice_set := defaults("Random Dice")
	var style: Dictionary = dice_set["style"]
	var materials: Array = (skins().get("materials", {}) as Dictionary).keys()
	var patterns: Array = (skins().get("patterns", {}) as Dictionary).keys()
	var fonts: Array = (skins().get("fonts", {}) as Dictionary).keys()
	var material := String(materials[rng.randi() % materials.size()]) if not materials.is_empty() else "resin"
	style["material"] = material
	style["pattern"] = String(patterns[rng.randi() % patterns.size()]) if not patterns.is_empty() else "none"
	var hue := rng.randf()
	var base := Color.from_hsv(hue, rng.randf_range(0.45, 0.9), rng.randf_range(0.15, 0.85))
	var accent := Color.from_hsv(fposmod(hue + rng.randf_range(0.08, 0.5), 1.0), rng.randf_range(0.3, 0.9), rng.randf_range(0.5, 1.0))
	var ink := Color(0.96, 0.92, 0.82) if base.get_luminance() < 0.45 else Color(0.08, 0.06, 0.05)
	style["primary"] = "#" + base.to_html(false)
	style["secondary"] = "#" + accent.to_html(false)
	style["ink"] = "#" + ink.to_html(false)
	style["glow_color"] = "#" + accent.to_html(false)
	style["finish"] = ["matte", "satin", "gloss"][rng.randi() % 3]
	style["metallic"] = 1.0 if material == "metal" else 0.0
	style["roughness"] = snappedf(rng.randf_range(0.05, 0.6), 0.01)
	style["font"] = String(fonts[rng.randi() % fonts.size()]) if not fonts.is_empty() else "classic"
	style["numbers"] = ["painted", "engraved", "embossed", "glowing"][rng.randi() % 4]
	style["glow"] = snappedf(rng.randf_range(1.5, 3.0), 0.1) if material == "arcane" or style["numbers"] == "glowing" else 0.0
	style["rounding"] = snappedf(rng.randf_range(0.2, 0.9), 0.05)
	var effects: Dictionary = dice_set["effects"]
	effects["trail"] = ["none", "sparks", "embers", "frost", "smoke", "runes"][rng.randi() % 6]
	effects["landing"] = ["dust", "sparks", "ripple", "flash"][rng.randi() % 4]
	effects["crit"] = ["golden_burst", "arcane_nova", "fireworks", "inferno"][rng.randi() % 4]
	effects["fumble"] = ["smoke", "crack", "fizzle"][rng.randi() % 3]
	dice_set["sound"] = sound_of_material(material)
	return dice_set


## A preset for a model-pack set, styled from the pack's fallback style (used for its missing dice).
static func from_model(full_id: String) -> Dictionary:
	var info := DicePackLibrary.set_info(full_id)
	if info.is_empty():
		return {}
	var dice_set := defaults(String(info.get("name", full_id)))
	dice_set["model"] = full_id
	var style: Dictionary = dice_set["style"]
	var fallback: Dictionary = info.get("fallback_style", {})
	for key: String in fallback:
		if DEFAULT_STYLE.has(key):
			style[key] = fallback[key]
	var emissive := bool(info.get("emissive", false))
	style["glow"] = 4.0 if emissive else 0.0
	if style.has("ink"):
		style["glow_color"] = style["ink"]
	var effects: Dictionary = dice_set["effects"]
	effects["trail"] = "embers" if emissive else "none"
	dice_set["sound"] = sound_of_material(String(style["material"]))
	return dice_set


# ------------------------------------------------------------------------------------------------ table rules

## The set a viewer should see for a roller's dice.
## rules (the DM's, synced from the campaign): {"uniform_dice": bool, "uniform_set": set}
## prefs (the viewer's own): {"show_others_in_my_set": bool}
static func effective(roller_set: Dictionary, viewer_set: Dictionary, rules: Dictionary = {}, prefs: Dictionary = {}) -> Dictionary:
	if bool(rules.get("uniform_dice", false)):
		var uniform: Dictionary = rules.get("uniform_set", {})
		var r := validate(uniform)
		return r.value if r.ok else dm_default()
	if bool(prefs.get("show_others_in_my_set", false)) and not viewer_set.is_empty():
		return viewer_set
	var own := validate(roller_set)
	return own.value if own.ok else defaults()


# ------------------------------------------------------------------------------------------------ saved sets

## Saves a set under its name in user://dice_sets/. Value: the file path.
static func save_user(dice_set: Dictionary) -> Result:
	var checked := validate(dice_set)
	if not checked.ok:
		return checked
	var data: Dictionary = checked.value
	DirAccess.make_dir_recursive_absolute(user_dir())
	var path := user_dir().path_join(file_name_for(String(data["name"])))
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return Result.fail(&"write_failed", "Couldn't save your dice (%s). Check that there's free disk space." % error_string(FileAccess.get_open_error()))
	f.store_string(JsonUtil.stringify(data, "\t"))
	f.close()
	return Result.success(path)


## Every saved set, sorted by name.
static func list_user() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not DirAccess.dir_exists_absolute(user_dir()):
		return out
	var files := DirAccess.get_files_at(user_dir())
	files.sort()
	for f: String in files:
		if not f.ends_with(".json") or f.begins_with("_"):
			continue
		var r := JsonUtil.read_file(user_dir().path_join(f))
		if r.ok:
			var checked := validate(r.value)
			if checked.ok:
				out.append(checked.value)
	return out


static func delete_user(set_name: String) -> void:
	var path := user_dir().path_join(file_name_for(set_name))
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)


## "Dragon's Hoard!" -> "dragon_s_hoard.json"
static func file_name_for(set_name: String) -> String:
	var clean := ""
	for ch: String in set_name.to_lower():
		clean += ch if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9") else "_"
	clean = clean.strip_edges().trim_prefix("_").trim_suffix("_")
	return (clean if not clean.is_empty() else "dice") + ".json"


## The viewer's dice preferences and (for the DM) table rules, stored beside the saved sets.
static func load_prefs() -> Dictionary:
	var base := {"active": "", "show_others_in_my_set": false, "uniform_dice": false, "tray": {"surface": "felt", "color": "#1d3b2c"}}
	var r := JsonUtil.read_file(prefs_file())
	if r.ok and r.value is Dictionary:
		base.merge(r.value as Dictionary, true)
	return base


static func save_prefs(prefs: Dictionary) -> void:
	DirAccess.make_dir_recursive_absolute(user_dir())
	var f := FileAccess.open(prefs_file(), FileAccess.WRITE)
	if f != null:
		f.store_string(JsonUtil.stringify(prefs, "\t"))
		f.close()


static func _load_presets() -> void:
	if not _preset_order.is_empty():
		return
	var ids := PackedStringArray()
	if DirAccess.dir_exists_absolute(PRESET_DIR):
		for f: String in DirAccess.get_files_at(PRESET_DIR):
			if f.get_extension() == "json":
				ids.append(f.get_basename())
	ids.sort()
	if ids.has(DM_DEFAULT_PRESET):
		ids.remove_at(ids.find(DM_DEFAULT_PRESET))
		ids.insert(0, DM_DEFAULT_PRESET)
	for id: String in ids:
		var r := JsonUtil.read_file(PRESET_DIR.path_join(id + ".json"))
		if r.ok:
			var checked := validate(r.value)
			if checked.ok:
				_presets[id] = checked.value
				_preset_order.append(id)
			else:
				push_warning("Dice preset %s skipped: %s" % [id, checked.message])
	for full_id: String in DicePackLibrary.set_ids():
		var id := "pack:" + full_id
		var dice_set := from_model(full_id)
		if not dice_set.is_empty():
			_presets[id] = dice_set
			_preset_order.append(id)
