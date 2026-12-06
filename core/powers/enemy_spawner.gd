class_name EnemySpawner
extends RefCounted
## Enemies for the DM's powers: a preset's groups (or any compendium monster) placed as tokens around a point
## on the map, and taken away again. Pure functions that build TokenModule commands, so every spawn and every
## removal is an ordinary, undoable table change that reaches every PC (hidden ones only the DM's).
##
## A group: {"monster": SRD id, "name": token name, "count": n, "hidden": bool, "hp"?: n, "size"?: s,
##           "stand_in"?: SRD id whose numbers it borrows when "monster" isn't in the packs yet,
##           "look"?: campaign bestiary id (its 3D model when the DM's PC has it), "notes"?: text,
##           "variant"?: colour variant for the token (TokenVariant: "forest", "red+lantern", {tint, hair, hand}),
##           "tint"?: a lone tint colour, used when there's no "variant"}
## Token names number themselves ("Ghoul 4" after "Ghoul 3"), so combat finds the stat block by name
## (CombatRunner.guess_monster) wherever the name is the monster's.

const FOOTPRINT := {"tiny": 1, "small": 1, "medium": 1, "large": 2, "huge": 3, "gargantuan": 4}
const MAX_PER_SPAWN := 30
const INDEX := "campaign/monsters/index.json"
const MODELS := "res://campaign/monsters/%s/%s.glb"
## The story bestiary's model for each compendium creature it stands for (campaign/bestiary.json "srd"), so
## a ghoul or a bandit from the compendium wears the story's own model too. A group's own "look" wins.
const LOOK_BY_MONSTER := {
	"ghoul": "monster_01", "ghast": "monster_01", "goblin": "monster_02", "goblin_boss": "monster_03", "orc": "monster_04",
	"ogre": "monster_05", "gladiator": "monster_05", "specter": "monster_06", "ghost": "monster_06", "mimic": "monster_07",
	"green_hag": "monster_08", "sea_hag": "monster_08", "dire_wolf": "monster_09", "wolf": "monster_09", "giant_boar": "monster_10",
	"boar": "monster_10", "saber_toothed_tiger": "monster_11", "panther": "monster_11", "owlbear": "monster_12",
	"will_o_wisp": "monster_13", "hydra": "monster_14", "death_knight": "monster_15", "wight": "monster_17",
	"warhorse_skeleton": "monster_17", "bandit": "monster_18", "thug": "monster_18", "bandit_captain": "monster_18",
	"cultist": "monster_19", "cult_fanatic": "monster_19",
}

static var _models: Dictionary = {}
static var _models_loaded := false


## The stat block a group uses: its monster's, else its stand-in's, else {}.
static func stat_of(group: Dictionary) -> Dictionary:
	var stat := MonsterStats.entry(String(group.get("monster", "")))
	if stat.is_empty():
		stat = MonsterStats.entry(String(group.get("stand_in", "")))
	return stat


## One monster token (TokenModule's shape) at `cell`.
static func token_for(group: Dictionary, token_name: String, cell: Vector2, hidden: bool) -> Dictionary:
	var stat := stat_of(group)
	var tok := {"name": token_name, "owner": "", "at": [cell.x, cell.y], "hidden": hidden, "hp_visible": "dm"}
	var size := String(group.get("size", stat.get("size", "medium")))
	tok["size"] = size if FOOTPRINT.has(size) else "medium"
	var hp := int(group.get("hp", MonsterStats.hp_average(stat) if not stat.is_empty() else 0))
	if hp > 0:
		tok["hp"] = {"cur": hp, "max": hp, "temp": 0}
	if not stat.is_empty():
		tok["speed"] = MonsterStats.walk_speed(stat)
		var senses: Dictionary = stat.get("senses", {}) if stat.get("senses") is Dictionary else {}
		var vision := {}
		for k: String in ["darkvision", "blindsight", "tremorsense", "truesight"]:
			if int(senses.get(k, 0)) > 0:
				vision[k] = int(senses[k])
		if not vision.is_empty():
			tok["vision"] = vision
		if (stat.get("speed", {}) as Dictionary).has("fly"):
			tok["flying"] = true
	var model := model_path(look_of(group))
	if not model.is_empty():
		tok["model"] = model
	# The group's colour variant, the same token field the scenes' tokens carry (TokenView -> TokenVariant).
	# A lone "tint" (a colour name or hex) reads as a one-word variant string, which TokenVariant takes as a tint.
	var variant: Variant = group.get("variant", String(group.get("tint", "")))
	if not (variant is String and String(variant).is_empty()):
		var v: Variant = TokenModule.variant(variant)
		if not (v is String and String(v).is_empty()):
			tok["variant"] = v
	return tok


## The commands that place every group around `at` (cells): each group's count, numbered on from what's
## already on the map, in free cells spiralling out from the point. `hidden` overrides the groups' own flag
## when it isn't null.
static func spawn_commands(state: Dictionary, map_id: String, groups: Array, at: Vector2, hidden: Variant = null) -> Array[Command]:
	var out: Array[Command] = []
	var m: Variant = StateStore.read(state, "table/maps/" + map_id, {})
	if not m is Dictionary or (m as Dictionary).is_empty():
		return out
	var map: Dictionary = m
	var taken: Array[Vector2] = []
	var names: Dictionary = {}
	var toks: Variant = map.get("tokens", {})
	if toks is Dictionary:
		for t: Variant in (toks as Dictionary).values():
			var td: Dictionary = t
			taken.append(Vector2(float(td.get("x", 0.0)), float(td.get("y", 0.0))))
			names[String(td.get("name", ""))] = true
	var placed := 0
	for g: Variant in groups:
		if not g is Dictionary:
			continue
		var group: Dictionary = g
		var count := clampi(int(group.get("count", 1)), 0, MAX_PER_SPAWN - placed)
		if count <= 0:
			continue
		var base := String(group.get("name", "")).strip_edges()
		if base.is_empty():
			var stat := stat_of(group)
			base = String(stat.get("name", "Monster"))
		var size := String(group.get("size", stat_of(group).get("size", "medium")))
		var step := int(FOOTPRINT.get(size, 1))
		var cells := free_cells(map, at, count, step, taken)
		var number := next_number(names, base)
		var hide: bool = bool(hidden) if hidden != null else bool(group.get("hidden", false))
		for c in cells:
			var token_name := base if count == 1 and number == 1 and not names.has(base) else "%s %d" % [base, number]
			names[token_name] = true
			number += 1
			taken.append(c)
			out.append(Command.create(TokenModule.CREATE, {"map": map_id, "token": token_for(group, token_name, c, hide)}))
			placed += 1
	return out


## "Ghoul" with "Ghoul", "Ghoul 2" and "Ghoul 3" on the map -> 4; nothing yet -> 1.
static func next_number(names: Dictionary, base: String) -> int:
	var top := 0
	for n: Variant in names:
		var s := String(n)
		if s == base:
			top = maxi(top, 1)
		elif s.begins_with(base + " ") and s.substr(base.length() + 1).is_valid_int():
			top = maxi(top, int(s.substr(base.length() + 1)))
	return top + 1


## `count` cell centres on the map near `at`, `step` cells apart, avoiding `taken` (token centres).
static func free_cells(map: Dictionary, at: Vector2, count: int, step: int, taken: Array[Vector2]) -> Array[Vector2]:
	var out: Array[Vector2] = []
	var centre := Vector2(floorf(at.x) + 0.5 * step, floorf(at.y) + 0.5 * step) if step % 2 == 1 else Vector2(roundf(at.x), roundf(at.y))
	var ring := 0
	while out.size() < count and ring < 40:
		for c in _ring(centre, ring, step):
			if out.size() >= count:
				break
			if not TableModule.on_map(map, c):
				continue
			var clear := true
			for t: Vector2 in taken + out:
				if t.distance_to(c) < 0.5 * step + 0.45:
					clear = false
					break
			if clear:
				out.append(c)
		ring += 1
	return out


static func _ring(centre: Vector2, ring: int, step: int) -> Array[Vector2]:
	var out: Array[Vector2] = []
	if ring == 0:
		out.append(centre)
		return out
	for dx in range(-ring, ring + 1):
		for dy in range(-ring, ring + 1):
			if maxi(absi(dx), absi(dy)) == ring:
				out.append(centre + Vector2(dx * step, dy * step))
	return out


## The monsters on a map (tokens nobody owns that stand for no hero), grouped by name without its number:
## [{"name": "Ghoul", "ids": [...], "hidden": n hidden, "down": n at 0 HP}], by name.
static func enemies_on(state: Dictionary, map_id: String) -> Array[Dictionary]:
	var by: Dictionary = {}
	var toks: Variant = StateStore.read(state, "table/maps/%s/tokens" % map_id, {})
	if not toks is Dictionary:
		return []
	var re := RegEx.create_from_string("\\s+\\d+$")
	for id: Variant in toks:
		var t: Dictionary = (toks as Dictionary)[id]
		if not String(t.get("owner", "")).is_empty() or not TokenModule.hero_of(t).is_empty():
			continue
		var base := re.sub(String(t.get("name", "Token")), "").strip_edges()
		var e: Dictionary = by.get_or_add(base, {"name": base, "ids": [], "hidden": 0, "down": 0})
		(e["ids"] as Array).append(String(id))
		if bool(t.get("hidden", false)):
			e["hidden"] = int(e["hidden"]) + 1
		var hp: Variant = t.get("hp", {})
		if hp is Dictionary and int((hp as Dictionary).get("max", 0)) > 0 and int((hp as Dictionary).get("cur", 1)) <= 0:
			e["down"] = int(e["down"]) + 1
	var out: Array[Dictionary] = []
	for k: Variant in by:
		var e: Dictionary = by[k]
		(e["ids"] as Array).sort()
		out.append(e)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return String(a["name"]) < String(b["name"]))
	return out


static func remove_commands(map_id: String, ids: Array) -> Array[Command]:
	var out: Array[Command] = []
	for id: Variant in ids:
		out.append(Command.create(TokenModule.DELETE, {"map": map_id, "id": String(id)}))
	return out


static func reveal_commands(map_id: String, ids: Array, hidden: bool = false) -> Array[Command]:
	var out: Array[Command] = []
	for id: Variant in ids:
		out.append(Command.create(TokenModule.UPDATE, {"map": map_id, "id": String(id), "patch": {"hidden": hidden}}))
	return out


## The token ids at 0 HP among `ids` (a group's fallen).
static func fallen(state: Dictionary, map_id: String, ids: Array) -> Array[String]:
	var out: Array[String] = []
	for id: Variant in ids:
		var t: Variant = StateStore.read(state, "table/maps/%s/tokens/%s" % [map_id, String(id)], {})
		if t is Dictionary:
			var hp: Variant = (t as Dictionary).get("hp", {})
			if hp is Dictionary and int((hp as Dictionary).get("max", 0)) > 0 and int((hp as Dictionary).get("cur", 1)) <= 0:
				out.append(String(id))
	return out


## Which story model a group wears: its own "look", else the one its monster (or stand-in) stands for.
static func look_of(group: Dictionary) -> String:
	var look := String(group.get("look", ""))
	if look.is_empty():
		look = String(LOOK_BY_MONSTER.get(String(group.get("monster", "")), LOOK_BY_MONSTER.get(String(group.get("stand_in", "")), "")))
	return look


## The campaign bestiary's 3D model for a look id ("monster_01"), when this PC has it; else "". The model's
## own folder first (campaign/monsters/<id>/<id>.glb), then the index's path.
static func model_path(look: String) -> String:
	if look.is_empty() or not look.is_valid_filename():
		return ""
	var direct := MODELS % [look, look]
	if ResourceLoader.exists(direct):
		return direct
	if not _models_loaded:
		_models_loaded = true
		var r := JsonUtil.read_file("res://" + INDEX)
		if r.ok and r.value is Dictionary:
			var ms: Variant = (r.value as Dictionary).get("monsters", [])
			var list: Array = (ms as Dictionary).values() if ms is Dictionary else (ms if ms is Array else [])
			for m: Variant in list:
				# A model not built yet has "glb": null in the index (String(null) is a script error), so only
				# a real path counts.
				var glb: Variant = (m as Dictionary).get("glb") if m is Dictionary else null
				if glb is String and not String(glb).is_empty():
					_models[str((m as Dictionary).get("id", ""))] = "res://" + String(glb)
	var p := String(_models.get(look, ""))
	return p if not p.is_empty() and ResourceLoader.exists(p) else ""
