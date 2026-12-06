class_name AudioPlace
extends RefCounted
## Where the table is, as sound: the place everyone is looking at, what kind of place it is, day or night, the
## weather, the realm, and the fight if there is one. Pure functions over the table state and the "places" and
## "combat_kinds" parts of assets/audio/audio_mix.json, so every PC works out the same answer from its own
## copy of the state. AudioDirector.follow_store() turns the answer into music and ambience.
##
##   var where := AudioPlace.resolve(state, mix)
##   # {space, env, time: "day" | "night", outdoor, region, weather, weather_intensity, ambience, music,
##   #  combat, combat_kind, intense}
##
## The place: InteriorModule.view_for(state, "", false): the DM's focus, else the place of the hero whose turn
## it is, else the table's active map, else the overland. A map's kind of place comes, in order, from a name
## rule (a tavern's cellar is a cellar), the interior's kind (InteriorModule spaces), a keyword in the map's
## id or name, and the map's environment preset. Out on the overland it comes from the party's place and the
## realm it stands in (world/iknoxia.json polygons). Day or night: the sky state (PowersModule "sky"/"time",
## when there is one), the map's environment preset (night_moon), then the world clock (CalendarModule).

const OVERLAND := "overland"


## The place the table's sound follows: a map id, or "overland".
static func space(state: Dictionary) -> String:
	var v := InteriorModule.view_for(state, "", false)
	var s := String(v.get("space", ""))
	return s if not s.is_empty() else OVERLAND


## `shown` is the map this PC's screen shows (SpaceDirector tells AudioDirector.show_space), when it knows: a
## player whose hero stands somewhere else than the table's place hears their own place.
static func resolve(state: Dictionary, mix: Dictionary, shown: String = "") -> Dictionary:
	var cfg: Dictionary = mix.get("places", {})
	var sp := shown if not shown.is_empty() else space(state)
	var out := {"space": sp, "env": "", "time": "day", "outdoor": true, "region": party_region(state),
		"weather": "", "weather_intensity": 0.0, "ambience": "", "music": "", "combat": false, "combat_kind": "", "intense": false}
	var map: Dictionary = {}
	if sp == OVERLAND:
		out["env"] = _overland_env(state, cfg, String(out["region"]))
	else:
		map = TableData.map_of(state, sp)
		out["env"] = map_env(state, sp, map, cfg)
	out["time"] = time_of_day(state, sp, map, cfg)
	var envs: Dictionary = cfg.get("envs", {})
	var env: Dictionary = envs.get(String(out["env"]), envs.get(String(cfg.get("default_env", "field")), {}))
	out["outdoor"] = bool(env.get("outdoor", true)) and not SkyMath.indoors(String(PowersModule.sky_entry(state, sp).get("region", "")))
	out["ambience"] = _by_time(env.get("ambience", ""), String(out["time"]), sp)
	out["music"] = _by_time(env.get("music", ""), String(out["time"]), sp)
	# A place's own sound, as its interior pack wrote it (InteriorModule space "ambience" / "music"), comes first.
	var own: Dictionary = InteriorModule.spaces(state).get(sp, {}) if sp != OVERLAND else {}
	if (mix.get("ambience_scenes", {}) as Dictionary).has(String(own.get("ambience", ""))):
		out["ambience"] = String(own["ambience"])
	if (mix.get("music_states", {}) as Dictionary).has(String(own.get("music", ""))):
		out["music"] = String(own["music"])
	if sp != OVERLAND:
		var w := PowersModule.weather(state, sp)
		out["weather"] = String(w.get("kind", ""))
		out["weather_intensity"] = float(w.get("intensity", 0.5))
	if CombatState.is_active(state):
		out["combat"] = true
		out["combat_kind"] = combat_kind(state, mix.get("combat_kinds", {}))
		out["intense"] = is_intense(state, mix.get("combat_kinds", {}))
	return out


## Is a fight on? (for the soundboard: a music pick made during a fight is for fights there)
static func in_combat(state: Dictionary) -> bool:
	return CombatState.is_active(state)


# ------------------------------------------------------------------------------------------ what happens (SYS-71)

## A combatant's voice set from audio_mix.json "creature_voices" ({match, start, attack, hurt, death}: lists
## of sound ids or moments), by its monster id, name, group and stat block: {} for heroes, allies, hidden
## creatures and creatures with no voice set.
static func voice_set(state: Dictionary, id: String, cfg: Dictionary) -> Dictionary:
	var c := CombatState.combatant(state, id)
	if c.is_empty() or String(c.get("kind", "")) == "pc" or bool(c.get("ally", false)) or bool(c.get("hidden", false)):
		return {}
	var text := _foe_text(c)
	for s: Variant in cfg.get("sets", []):
		if not (s is Dictionary):
			continue
		for word: Variant in (s as Dictionary).get("match", []):
			if String(word) in text:
				return s as Dictionary
	return {}


## The voice set of the creatures most of the visible foes are (for the cry that opens a fight).
static func main_voice_set(state: Dictionary, cfg: Dictionary) -> Dictionary:
	var count: Dictionary[String, int] = {}
	var sets: Dictionary[String, Dictionary] = {}
	var best := ""
	for c: Dictionary in CombatState.in_order(state):
		var s := voice_set(state, String(c.get("id", "")), cfg)
		if s.is_empty():
			continue
		var key := JSON.stringify(s.get("match", []))
		sets[key] = s
		count[key] = count.get(key, 0) + 1
		if best.is_empty() or count[key] > count[best]:
			best = key
	return sets[best] if sets.has(best) else {}


## How a fight that just ended went for the party: "won" (every foe down), "lost" (every hero down), or "".
static func fight_outcome(state: Dictionary) -> String:
	var foes_up := 0
	var heroes := 0
	var heroes_up := 0
	for c: Dictionary in CombatState.in_order(state):
		var down := CombatState.is_defeated(state, c)
		if String(c.get("kind", "")) == "pc":
			heroes += 1
			if not down and int(CombatState.hp(state, c).get("cur", 0)) > 0:
				heroes_up += 1
		elif not bool(c.get("ally", false)) and not down:
			foes_up += 1
	if heroes > 0 and heroes_up == 0 and foes_up > 0:
		return "lost"
	if foes_up == 0 and heroes_up > 0:
		return "won"
	return ""


## The moment a sprung trap plays: a pit (it drops someone: fall_ft, or "pit" in its name) or a snare.
static func trap_moment(state: Dictionary, map_id: String, trap_id: String) -> String:
	var t := TableData.item(TableData.map_of(state, map_id), "traps", trap_id)
	if float(t.get("fall_ft", 0.0)) > 0.0 or String(t.get("label", "")).to_lower().contains("pit"):
		return "trap.pit"
	return "trap.snare"


## The kind of place a map is ("tavern", "cellar", "field"...), from audio_mix.json "places".
static func map_env(state: Dictionary, map_id: String, map: Dictionary, cfg: Dictionary) -> String:
	var space_info: Dictionary = InteriorModule.spaces(state).get(map_id, {}) if InteriorModule.spaces(state).get(map_id) is Dictionary else {}
	var kind := String(space_info.get("kind", ""))
	var text := " ".join([map_id, String(map.get("name", "")), String(space_info.get("name", ""))]).to_lower()
	var env := _first_rule(cfg.get("floor_rules", []), text)
	if not env.is_empty():
		return env
	var kinds: Dictionary = cfg.get("kinds", {})
	if not kind.is_empty() and kinds.has(kind):
		return String(kinds[kind])
	env = _first_rule(cfg.get("rules", []), text)
	if not env.is_empty():
		return env
	var presets: Dictionary = cfg.get("environments", {})
	var preset := String(map.get("environment", ""))
	if presets.has(preset):
		return String(presets[preset])
	return String(cfg.get("default_env", "field"))


## "day" or "night" at `space`.
static func time_of_day(state: Dictionary, space_id: String, map: Dictionary, cfg: Dictionary) -> String:
	var sky := _sky_phase(state, space_id)
	if not sky.is_empty():
		return "night" if sky in (cfg.get("night_phases", ["night", "dusk_late", "midnight"]) as Array) else "day"
	var preset := String(map.get("environment", ""))
	if preset in (cfg.get("night_environments", []) as Array):
		return "night"
	if preset in (cfg.get("day_environments", []) as Array):
		return "day"
	var def := CalendarModule.definition(state)
	var per_day := maxi(1, CalendarMath.minutes_per_day(def))
	var minutes := posmod(CalendarModule.now(state), per_day)
	return "night" if CalendarMath.time_of_day(minutes) == "Night" else "day"


## The realm the overland party stands in ("greenhaven"...), "" off every realm.
static func party_region(state: Dictionary) -> String:
	var p := OverlandModule.party(state)
	if p.is_empty():
		return ""
	return region_at(float(p.get("x_m", 0.0)), float(p.get("z_m", 0.0)))


static func region_at(x_m: float, z_m: float) -> String:
	var info := OverlandPlaces.info()
	var per := OverlandPlaces.m_per_px()
	var at := Vector2(x_m / per, z_m / per)
	for r: Variant in info.get("regions", []):
		if not (r is Dictionary):
			continue
		var poly := PackedVector2Array()
		for pt: Variant in (r as Dictionary).get("polygon", []):
			if pt is Array and (pt as Array).size() >= 2:
				poly.append(Vector2(float((pt as Array)[0]), float((pt as Array)[1])))
		if poly.size() >= 3 and Geometry2D.is_point_in_polygon(at, poly):
			return String((r as Dictionary).get("id", ""))
	return ""


## What the party is fighting, by votes of the foes still standing: "undead", "beasts", "goblins",
## "bandits", "brawl"... ("" when nothing matches). Players only count the foes they can see.
static func combat_kind(state: Dictionary, cfg: Dictionary) -> String:
	var votes: Dictionary[String, int] = {}
	for c: Dictionary in CombatState.in_order(state):
		if String(c.get("kind", "")) == "pc" or bool(c.get("ally", false)) or bool(c.get("hidden", false)):
			continue
		var kind := _first_rule(cfg.get("rules", []), _foe_text(c))
		if not kind.is_empty():
			votes[kind] = votes.get(kind, 0) + 1
	var best := ""
	var most := 0
	var keys := votes.keys()
	keys.sort()
	for k: String in keys:
		if votes[k] > most:
			best = k
			most = votes[k]
	return best


## The intensity layer: a hero down or at a quarter of their hit points or less, or a boss's turn.
static func is_intense(state: Dictionary, cfg: Dictionary) -> bool:
	if CombatState.round_number(state) < 1:
		return false
	var low := float(cfg.get("low_hp", 0.25))
	for c: Dictionary in CombatState.in_order(state):
		if String(c.get("kind", "")) != "pc":
			continue
		var h := CombatState.hp(state, c)
		if int(h.get("max", 0)) > 0 and float(h.get("cur", 0)) <= float(h.get("max", 0)) * low:
			return true
	var now := CombatState.current(state)
	return not now.is_empty() and is_boss(now, cfg)


static func is_boss(c: Dictionary, cfg: Dictionary) -> bool:
	if String(c.get("kind", "")) == "pc":
		return false
	if bool(c.get("boss", false)):
		return true
	var leg: Variant = c.get("legendary", {})
	if leg is Dictionary and int((leg as Dictionary).get("max", 0)) > 0:
		return true
	var stat: Dictionary = c.get("stat", {}) if c.get("stat") is Dictionary else {}
	var cr: Variant = stat.get("challenge_rating", stat.get("cr", 0))
	var crf := 0.0
	if cr is float or cr is int:
		crf = float(cr)
	elif cr is String and not String(cr).contains("/"):
		crf = String(cr).to_float()
	return crf >= float(cfg.get("boss_cr", 5.0))


# ------------------------------------------------------------------------------------------------ helpers

static func _overland_env(state: Dictionary, cfg: Dictionary, region: String) -> String:
	var ov: Dictionary = cfg.get("overland", {})
	var place := String(OverlandModule.party(state).get("place", ""))
	var places: Dictionary = ov.get("places", {})
	if not place.is_empty() and places.has(place):
		return String(places[place])
	var regions: Dictionary = ov.get("regions", {})
	if regions.has(region):
		return String(regions[region])
	return String(ov.get("env", "field"))


## A rule list: [{"match": ["cellar", ...], "env" or "kind": "cellar"}, ...]; the first that matches wins.
static func _first_rule(rules: Variant, text: String) -> String:
	if not (rules is Array):
		return ""
	for r: Variant in rules:
		if not (r is Dictionary):
			continue
		var rd: Dictionary = r
		for word: Variant in rd.get("match", []):
			if String(word) in text:
				return String(rd.get("env", rd.get("kind", "")))
	return ""


static func _foe_text(c: Dictionary) -> String:
	var stat: Dictionary = c.get("stat", {}) if c.get("stat") is Dictionary else {}
	var t: Variant = stat.get("type", "")
	var type_text := String((t as Dictionary).get("type", "")) if t is Dictionary else String(t)
	return " ".join([String(c.get("monster", "")), String(c.get("name", "")), String(c.get("group", "")), String(stat.get("name", "")), type_text]).to_lower()


## A value that may be one thing, a list of alternatives, or {"day": .., "night": ..} of those. Of a list, each
## place gets its own pick (by its id, so every PC picks the same one): two meadows at night needn't sound alike.
static func _by_time(v: Variant, time: String, place_id: String = "") -> String:
	var x: Variant = v
	if x is Dictionary:
		x = (x as Dictionary).get(time, (x as Dictionary).get("day", ""))
	if x is Array:
		var a: Array = x
		return String(a[absi(place_id.hash()) % a.size()]) if not a.is_empty() else ""
	return String(x) if x != null else ""


## The sky's phase for `space` from PowersModule's sky (powers.sky.*: {"sky": {map: {"hour", "region"...}}}):
## "night", "dawn", "day", "dusk" (SkyMath.phase_of); "" when the DM hasn't set a sky for that map.
static func _sky_phase(state: Dictionary, space_id: String) -> String:
	var root := PowersModule.root(state)
	var entry: Variant = null
	var sky: Variant = root.get("sky", null)
	if sky is Dictionary:
		entry = (sky as Dictionary).get(space_id, (sky as Dictionary).get("*", null))
	if entry == null:
		entry = root.get("time", null)
	if not (entry is Dictionary):
		return ""
	var e: Dictionary = entry
	if e.has("phase"):
		return String(e["phase"]).to_lower()
	if e.has("hour"):
		return SkyMath.phase_of(float(e["hour"]))
	return ""
