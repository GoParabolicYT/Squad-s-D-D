class_name PowersModule
extends RefCounted
## The DM's world powers: what the DM does to the world live, in front of everyone (the "godlike DM" tools).
## Every PC at the table plays the same thing at the same moment, because it travels as events like
## everything else (game/powers/world_fx_view.gd turns them into light, particles, sound and shake).
##
##   powers.cast          {map, power, at: [x, y], from?: [x, y], radius_ft?, label?, seed?, quiet?}
##                        a spell, blast or world event from the catalog (PowerCatalog) at `at` (cast from
##                        `from`, a caster's cell, when given), played once on every screen. Not undoable (it
##                        already happened). quiet: only the DM sees it (a try-out).
##   powers.weather.set   {map, weather: {kind, intensity 0..1, wind 0..1, lightning: bool}}   {} = the map's own
##   powers.light.set     {map, light: {preset, tint: "#rrggbb", dark 0..1}}                    {} = the map's own
##   powers.zone.create   {map, zone: {kind, at: [x, y], radius_ft, label?, hidden?, rounds?, save?}}
##                        a lingering area (wildfire, darkness, fog, briars, ice, poison cloud, holy ground...)
##   powers.zone.update   {id, patch: {at?, radius_ft?, label?, hidden?, rounds?}}
##   powers.zone.delete   {id}
##   powers.zone.clear    {map}
## THE SKY (day, night and weather; the owner: "defaults match the story as it's told and stay that way until
## specified in the story or the DM changes them"):
##   powers.sky.set       {map, sky: {hour? | phase?, region?, pattern?: {kind, period_s} ({} = steady), source?},
##                        weather?: {...}}   the DM sets the time and weather now (undoable)
##   powers.sky.default   {map, sky, weather}  the story's own sky for a map the first time it's on the table
##                        (the host does this, from SkyStory; ignored once the map has a sky)
##   powers.sky.tick      {maps: {map: {hour?, weather?, elapsed_s?}}}  time passing and patterns moving on: the
##                        host sends these while a time flow or a weather pattern runs, and when the calendar moves
##   powers.time.flow     {rate}  game minutes per real minute (0 = time stands still, the default)
## Read it with sky(state, map_id); re-read it after any of SKY_EVENTS.
##
## All DM only. Positions are cells on the map (TableModule's units). State lives at "powers":
##   {"casts": [last casts], "weather": {map: {...}}, "light": {map: {...}}, "zones": {id: zone},
##    "sky": {map: {"hour", "region", "pattern", "source", "label", "note"}}, "flow": {"rate"}, "seq": n}
## Players never see a hidden zone or a quiet cast (project / project_event), not even its id.

const ROOT := "powers"

const CAST := &"powers.cast"
const WEATHER_SET := &"powers.weather.set"
const LIGHT_SET := &"powers.light.set"
const ZONE_CREATE := &"powers.zone.create"
const ZONE_UPDATE := &"powers.zone.update"
const ZONE_DELETE := &"powers.zone.delete"
const ZONE_CLEAR := &"powers.zone.clear"

const CAST_PLAYED := &"powers.cast.played"
const WEATHER_CHANGED := &"powers.weather.changed"
const LIGHT_CHANGED := &"powers.light.changed"
const ZONE_ADDED := &"powers.zone.added"
const ZONE_REMOVED := &"powers.zone.removed"
const ZONE_CHANGED := &"powers.zone.changed"

const SKY_SET := &"powers.sky.set"
const SKY_DEFAULT := &"powers.sky.default"
const SKY_TICK := &"powers.sky.tick"
const TIME_FLOW := &"powers.time.flow"
const SKY_CHANGED := &"powers.sky.changed"
const SKY_DEFAULTED := &"powers.sky.defaulted"
const SKY_TICKED := &"powers.sky.ticked"
const TIME_FLOWED := &"powers.time.flowed"
## Anyone who draws or plays the sky (the table, the looks stream, audio, the overland) re-reads
## sky(state, map_id) after any of these events.
const SKY_EVENTS: Array[StringName] = [SKY_CHANGED, SKY_DEFAULTED, SKY_TICKED, WEATHER_CHANGED, TIME_FLOWED, &"calendar.clock.advanced"]
const MAX_FLOW_RATE := 600.0

const CASTS_KEPT := 24
const MAX_ZONES := 64
const MAX_RADIUS_FT := 300.0
const MAX_CELL := 10000.0
const WEATHER_KINDS: Array[String] = ["", "rain", "storm", "snow", "blizzard", "fog", "ash", "embers", "leaves", "fireflies", "blood_rain", "spores", "grass", "dust", "drips"]


static func register(reg: ActionRegistry) -> void:
	reg.command(CAST, _h_cast)
	reg.command(WEATHER_SET, _h_weather)
	reg.command(LIGHT_SET, _h_light)
	reg.command(ZONE_CREATE, _h_zone_create)
	reg.command(ZONE_UPDATE, _h_zone_update)
	reg.command(ZONE_DELETE, _h_zone_delete)
	reg.command(ZONE_CLEAR, _h_zone_clear)
	reg.command(SKY_SET, _h_sky_set)
	reg.command(SKY_DEFAULT, _h_sky_default)
	reg.command(SKY_TICK, _h_sky_tick)
	reg.command(TIME_FLOW, _h_time_flow)
	reg.event(SKY_CHANGED, _r_sky_changed, _inv_swap, _d_sky)
	reg.event(SKY_DEFAULTED, _r_sky_defaulted, Callable(), _d_sky)
	reg.event(SKY_TICKED, _r_sky_ticked, Callable(), _d_sky)
	reg.event(TIME_FLOWED, _r_time_flowed, _inv_swap, _d_sky)
	reg.event(CAST_PLAYED, _r_cast, Callable(), _d_cast)
	reg.event(WEATHER_CHANGED, _r_weather, _inv_swap, _d_weather)
	reg.event(LIGHT_CHANGED, _r_light, _inv_swap, _d_light)
	reg.event(ZONE_ADDED, _r_zone_added, _inv_zone_added, _d_zone)
	reg.event(ZONE_REMOVED, _r_zone_removed, _inv_zone_removed, _d_zone)
	reg.event(ZONE_CHANGED, _r_zone_changed, _inv_swap, _d_zone)
	reg.ambient([CAST_PLAYED, SKY_DEFAULTED, SKY_TICKED])  # it already happened (a blast, time passing): undo steps over it


static func initial(state: Dictionary) -> void:
	state[ROOT] = {"casts": [], "weather": {}, "light": {}, "zones": {}, "sky": {}, "flow": {"rate": 0.0}, "seq": 0}


static func root(state: Dictionary) -> Dictionary:
	var r: Variant = state.get(ROOT)
	return r if r is Dictionary else {"casts": [], "weather": {}, "light": {}, "zones": {}, "seq": 0}


static func weather(state: Dictionary, map_id: String) -> Dictionary:
	var w: Variant = (root(state).get("weather", {}) as Dictionary).get(map_id, {})
	return w if w is Dictionary else {}


static func light(state: Dictionary, map_id: String) -> Dictionary:
	var l: Variant = (root(state).get("light", {}) as Dictionary).get(map_id, {})
	return l if l is Dictionary else {}


## The zones on a map (all of them for the DM; a player's state has no hidden ones).
static func zones(state: Dictionary, map_id: String = "") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for z: Variant in (root(state).get("zones", {}) as Dictionary).values():
		if z is Dictionary and (map_id.is_empty() or String((z as Dictionary).get("map", "")) == map_id):
			out.append(z)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return String(a["id"]) < String(b["id"]))
	return out


## Everything about a map's sky, for whoever draws or plays it:
##   {"map", "region", "indoors": bool, "hour": 0..24, "phase": dawn|day|dusk|night, "weather": {kind, intensity,
##    wind, lightning} ({} = clear), "pattern": {kind, period_s, elapsed_s, base} ({} = steady), "source": story|dm|"",
##    "flow_rate": game minutes per real minute, "label"}
## A map without a sky yet reads as midday, clear, the map's own look.
static func sky(state: Dictionary, map_id: String) -> Dictionary:
	var s := sky_entry(state, map_id)
	var hour := SkyMath.wrap_hour(float(s.get("hour", 12.0)))
	var region := String(s.get("region", ""))
	var p: Variant = s.get("pattern", {})
	return {"map": map_id, "region": region, "indoors": SkyMath.indoors(region), "hour": hour, "phase": SkyMath.phase_of(hour),
		"weather": weather(state, map_id), "pattern": (p as Dictionary).duplicate(true) if p is Dictionary else {}, "source": String(s.get("source", "")),
		"flow_rate": flow_rate(state), "label": String(s.get("label", ""))}


static func sky_entry(state: Dictionary, map_id: String) -> Dictionary:
	var s: Variant = (root(state).get("sky", {}) as Dictionary).get(map_id, {}) if root(state).get("sky") is Dictionary else {}
	return s if s is Dictionary else {}


static func flow_rate(state: Dictionary) -> float:
	var f: Variant = root(state).get("flow", {})
	return float((f as Dictionary).get("rate", 0.0)) if f is Dictionary else 0.0


static func casts(state: Dictionary) -> Array:
	var c: Variant = root(state).get("casts", [])
	return c if c is Array else []


# ------------------------------------------------------------------------------------------------ commands

static func _dm(ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM wields the world's powers.")
	return Result.success()


static func _map(state: Dictionary, payload: Dictionary) -> Result:
	var map_id := str(payload.get("map", ""))
	if map_id.is_empty():
		return Result.fail(&"no_map", "Pick a map first.")
	var maps: Variant = StateStore.read(state, "table/maps", {})
	if maps is Dictionary and not (maps as Dictionary).is_empty() and not (maps as Dictionary).has(map_id):
		return Result.fail(&"no_map", "There's no map \"%s\" on this table." % map_id)
	return Result.success(map_id)


static func _cell(v: Variant) -> Variant:
	if not v is Array or (v as Array).size() < 2:
		return null
	var a: Array = v
	if not (a[0] is float or a[0] is int) or not (a[1] is float or a[1] is int):
		return null
	return [clampf(float(a[0]), -MAX_CELL, MAX_CELL), clampf(float(a[1]), -MAX_CELL, MAX_CELL)]


static func _h_cast(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := _dm(ctx)
	if not ok.ok:
		return ok
	var m := _map(state, cmd.payload)
	if not m.ok:
		return m
	var power_id := str(cmd.payload.get("power", ""))
	var power := PowerCatalog.power(power_id)
	if power.is_empty():
		return Result.fail(&"unknown_power", "There's no power called \"%s\"." % power_id)
	var at: Variant = _cell(cmd.payload.get("at"))
	if at == null:
		return Result.fail(&"no_point", "Pick where it happens on the map.")
	var cast := {"id": "cast_%d" % (int(root(state).get("seq", 0)) + 1), "map": m.value, "power": power_id, "at": at,
		"radius_ft": clampf(float(cmd.payload.get("radius_ft", power.get("radius_ft", 10))), 0.0, MAX_RADIUS_FT),
		"label": str(cmd.payload.get("label", power.get("label", power_id))).left(80), "by": ctx.actor,
		"seed": int(cmd.payload.get("seed", hash(str(cmd.id)) & 0x7fffffff)), "quiet": bool(cmd.payload.get("quiet", false))}
	var from: Variant = _cell(cmd.payload.get("from"))
	if from != null:
		cast["from"] = from
	return Result.success([{"type": CAST_PLAYED, "payload": {"cast": cast}}])


static func _h_weather(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := _dm(ctx)
	if not ok.ok:
		return ok
	var m := _map(state, cmd.payload)
	if not m.ok:
		return m
	var raw: Variant = cmd.payload.get("weather", {})
	var w: Dictionary = raw if raw is Dictionary else {}
	var to := {}
	var kind := str(w.get("kind", ""))
	if not WEATHER_KINDS.has(kind):
		return Result.fail(&"bad_weather", "Lantern doesn't know the weather \"%s\"." % kind)
	if not kind.is_empty():
		to = {"kind": kind, "intensity": clampf(float(w.get("intensity", 0.6)), 0.0, 1.0), "wind": clampf(float(w.get("wind", 0.3)), 0.0, 1.0),
			"lightning": bool(w.get("lightning", kind == "storm"))}
	var from := weather(state, m.value)
	if JsonUtil.round_trip(from) == JsonUtil.round_trip(to):
		return Result.fail(&"no_change", "The weather is already like that.")
	return Result.success([{"type": WEATHER_CHANGED, "payload": {"map": m.value, "from": from, "to": to}}])


static func _h_light(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := _dm(ctx)
	if not ok.ok:
		return ok
	var m := _map(state, cmd.payload)
	if not m.ok:
		return m
	var raw: Variant = cmd.payload.get("light", {})
	var l: Dictionary = raw if raw is Dictionary else {}
	var to := {}
	if not l.is_empty():
		var preset := str(l.get("preset", ""))
		to = {"preset": preset.left(40), "dark": clampf(float(l.get("dark", 0.0)), 0.0, 1.0)}
		var tint := str(l.get("tint", ""))
		if not tint.is_empty():
			if not Color.html_is_valid(tint):
				return Result.fail(&"bad_colour", "\"%s\" isn't a colour." % tint)
			to["tint"] = tint
	var from := light(state, m.value)
	if JsonUtil.round_trip(from) == JsonUtil.round_trip(to):
		return Result.fail(&"no_change", "The light is already like that.")
	return Result.success([{"type": LIGHT_CHANGED, "payload": {"map": m.value, "from": from, "to": to}}])


static func _h_zone_create(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := _dm(ctx)
	if not ok.ok:
		return ok
	var m := _map(state, cmd.payload)
	if not m.ok:
		return m
	if zones(state).size() >= MAX_ZONES:
		return Result.fail(&"too_many", "That's a lot of zones already: clear a few first.")
	var raw: Variant = cmd.payload.get("zone", {})
	var z: Dictionary = raw if raw is Dictionary else {}
	var kind := str(z.get("kind", ""))
	var def := PowerCatalog.zone(kind)
	if def.is_empty():
		return Result.fail(&"unknown_zone", "There's no zone called \"%s\"." % kind)
	var at: Variant = _cell(z.get("at"))
	if at == null:
		return Result.fail(&"no_point", "Pick where the zone goes on the map.")
	var id := "zone_%d" % (int(root(state).get("seq", 0)) + 1)
	var zone := {"id": id, "map": m.value, "kind": kind, "at": at,
		"radius_ft": clampf(float(z.get("radius_ft", def.get("radius_ft", 15))), 2.5, MAX_RADIUS_FT),
		"label": str(z.get("label", def.get("label", kind))).left(60), "hidden": bool(z.get("hidden", false)),
		"rounds": clampi(int(z.get("rounds", 0)), 0, 1000)}
	return Result.success([{"type": ZONE_ADDED, "payload": {"zone": zone}}])


static func _h_zone_update(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := _dm(ctx)
	if not ok.ok:
		return ok
	var id := str(cmd.payload.get("id", ""))
	var zs: Dictionary = root(state).get("zones", {})
	if not zs.has(id):
		return Result.fail(&"not_found", "That zone is gone.")
	var from: Dictionary = (zs[id] as Dictionary).duplicate(true)
	var to := from.duplicate(true)
	var raw: Variant = cmd.payload.get("patch", {})
	var patch: Dictionary = raw if raw is Dictionary else {}
	if patch.has("at"):
		var at: Variant = _cell(patch["at"])
		if at == null:
			return Result.fail(&"no_point", "That isn't a place on the map.")
		to["at"] = at
	if patch.has("radius_ft"):
		to["radius_ft"] = clampf(float(patch["radius_ft"]), 2.5, MAX_RADIUS_FT)
	if patch.has("label"):
		to["label"] = str(patch["label"]).left(60)
	if patch.has("hidden"):
		to["hidden"] = bool(patch["hidden"])
	if patch.has("rounds"):
		to["rounds"] = clampi(int(patch["rounds"]), 0, 1000)
	if JsonUtil.round_trip(from) == JsonUtil.round_trip(to):
		return Result.fail(&"no_change", "Nothing to change.")
	return Result.success([{"type": ZONE_CHANGED, "payload": {"id": id, "from": from, "to": to, "vis_changed": bool(from["hidden"]) != bool(to["hidden"])}}])


static func _h_zone_delete(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := _dm(ctx)
	if not ok.ok:
		return ok
	var id := str(cmd.payload.get("id", ""))
	var zs: Dictionary = root(state).get("zones", {})
	if not zs.has(id):
		return Result.fail(&"not_found", "That zone is already gone.")
	return Result.success([{"type": ZONE_REMOVED, "payload": {"zone": (zs[id] as Dictionary).duplicate(true)}}])


static func _h_zone_clear(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := _dm(ctx)
	if not ok.ok:
		return ok
	var specs: Array = []
	for z in zones(state, str(cmd.payload.get("map", ""))):
		specs.append({"type": ZONE_REMOVED, "payload": {"zone": z.duplicate(true)}})
	if specs.is_empty():
		return Result.fail(&"no_change", "There are no zones to clear.")
	return Result.success(specs)


static func _clean_weather(raw: Variant) -> Variant:
	var w: Dictionary = raw if raw is Dictionary else {}
	var kind := str(w.get("kind", ""))
	if not WEATHER_KINDS.has(kind):
		return null
	if kind.is_empty():
		return {}
	return {"kind": kind, "intensity": clampf(float(w.get("intensity", 0.6)), 0.0, 1.0), "wind": clampf(float(w.get("wind", 0.3)), 0.0, 1.0),
		"lightning": bool(w.get("lightning", kind == "storm"))}


## A sky entry from a request: hour (or a phase), region, pattern, where it came from.
static func _clean_sky(from: Dictionary, raw: Dictionary, current_weather: Dictionary) -> Variant:
	var to := from.duplicate(true)
	if raw.has("phase"):
		if not str(raw["phase"]) in SkyMath.PHASES:
			return null
		to["hour"] = SkyMath.hour_of(str(raw["phase"]))
	if raw.has("hour"):
		to["hour"] = snappedf(SkyMath.wrap_hour(float(raw["hour"])), 0.01)
	if not to.has("hour"):
		to["hour"] = 12.0
	if raw.has("region"):
		to["region"] = str(raw["region"]).left(40)
	if raw.has("label"):
		to["label"] = str(raw["label"]).left(60)
	if raw.has("note"):
		to["note"] = str(raw["note"]).left(300)
	if raw.has("pattern"):
		var pr: Dictionary = raw["pattern"] if raw["pattern"] is Dictionary else {}
		var pk := str(pr.get("kind", "steady"))
		if not pk in SkyMath.PATTERNS:
			return null
		if pk == "steady":
			to.erase("pattern")
		else:
			to["pattern"] = {"kind": pk, "period_s": clampf(float(pr.get("period_s", 600.0)), 60.0, 7200.0), "elapsed_s": 0.0,
				"base": current_weather.duplicate(true)}
	to["source"] = str(raw.get("source", "dm")) if str(raw.get("source", "dm")) in ["dm", "story"] else "dm"
	return to


static func _h_sky_set(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := _dm(ctx)
	if not ok.ok:
		return ok
	var m := _map(state, cmd.payload)
	if not m.ok:
		return m
	var map_id: String = m.value
	var specs: Array = []
	var w_from := weather(state, map_id)
	var w_to := w_from
	if cmd.payload.has("weather"):
		var cw: Variant = _clean_weather(cmd.payload["weather"])
		if cw == null:
			return Result.fail(&"bad_weather", "Lantern doesn't know that weather.")
		w_to = cw
		if JsonUtil.round_trip(w_from) != JsonUtil.round_trip(w_to):
			specs.append({"type": WEATHER_CHANGED, "payload": {"map": map_id, "from": w_from, "to": w_to}})
	var raw: Dictionary = cmd.payload.get("sky", {}) if cmd.payload.get("sky") is Dictionary else {}
	if not raw.is_empty():
		var from := sky_entry(state, map_id)
		var to: Variant = _clean_sky(from, raw, w_to)
		if to == null:
			return Result.fail(&"bad_sky", "That time of day or weather pattern isn't one Lantern knows.")
		if JsonUtil.round_trip(from) != JsonUtil.round_trip(to):
			specs.append({"type": SKY_CHANGED, "payload": {"map": map_id, "from": from, "to": to}})
	if specs.is_empty():
		return Result.fail(&"no_change", "The sky is already like that.")
	return Result.success(specs)


static func _h_sky_default(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := _dm(ctx)
	if not ok.ok:
		return ok
	var m := _map(state, cmd.payload)
	if not m.ok:
		return m
	if not sky_entry(state, m.value).is_empty():
		return Result.fail(&"no_change", "This map's sky is already set.")
	var raw: Dictionary = cmd.payload.get("sky", {}) if cmd.payload.get("sky") is Dictionary else {}
	var cw: Variant = _clean_weather(cmd.payload.get("weather", {}))
	if cw == null:
		return Result.fail(&"bad_weather", "Lantern doesn't know that weather.")
	raw["source"] = "story"
	var to: Variant = _clean_sky({}, raw, cw)
	if to == null:
		return Result.fail(&"bad_sky", "That time of day or weather pattern isn't one Lantern knows.")
	return Result.success([{"type": SKY_DEFAULTED, "payload": {"map": m.value, "sky": to, "weather": cw}}])


static func _h_sky_tick(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := _dm(ctx)
	if not ok.ok:
		return ok
	var raw: Dictionary = cmd.payload.get("maps", {}) if cmd.payload.get("maps") is Dictionary else {}
	var maps := {}
	for id: Variant in raw:
		if not raw[id] is Dictionary:
			continue
		var v: Dictionary = raw[id]
		var out := {}
		if v.has("hour"):
			out["hour"] = snappedf(SkyMath.wrap_hour(float(v["hour"])), 0.001)
		if v.has("weather"):
			var cw: Variant = _clean_weather(v["weather"])
			if cw != null:
				out["weather"] = cw
		if v.has("elapsed_s"):
			out["elapsed_s"] = maxf(float(v["elapsed_s"]), 0.0)
		if not out.is_empty():
			maps[str(id)] = out
	if maps.is_empty():
		return Result.fail(&"no_change", "Nothing moved on.")
	return Result.success([{"type": SKY_TICKED, "payload": {"maps": maps}}])


static func _h_time_flow(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var ok := _dm(ctx)
	if not ok.ok:
		return ok
	var to := clampf(float(cmd.payload.get("rate", 0.0)), 0.0, MAX_FLOW_RATE)
	var from := flow_rate(state)
	if is_equal_approx(from, to):
		return Result.fail(&"no_change", "Time already runs at that pace.")
	return Result.success([{"type": TIME_FLOWED, "payload": {"from": from, "to": to}}])


# ------------------------------------------------------------------------------------------------ reducers

static func _r_sky_changed(state: Dictionary, e: GameEvent) -> PackedStringArray:
	_put(_root_of(state).get_or_add("sky", {}), str(e.payload.get("map", "")), e.payload.get("to", {}))
	return PackedStringArray([ROOT + "/sky"])


static func _r_sky_defaulted(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var map_id := str(e.payload.get("map", ""))
	_put(_root_of(state).get_or_add("sky", {}), map_id, e.payload.get("sky", {}))
	_put(_root_of(state).get_or_add("weather", {}), map_id, e.payload.get("weather", {}))
	return PackedStringArray([ROOT + "/sky", ROOT + "/weather"])


static func _r_sky_ticked(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var r := _root_of(state)
	var skies: Dictionary = r.get_or_add("sky", {})
	var weathers: Dictionary = r.get_or_add("weather", {})
	var maps: Dictionary = e.payload.get("maps", {}) if e.payload.get("maps") is Dictionary else {}
	for id: Variant in maps:
		var v: Dictionary = maps[id]
		var entry: Dictionary = skies.get_or_add(str(id), {"hour": 12.0, "source": "dm"})
		if v.has("hour"):
			entry["hour"] = float(v["hour"])
		if v.has("elapsed_s") and entry.get("pattern") is Dictionary:
			(entry["pattern"] as Dictionary)["elapsed_s"] = float(v["elapsed_s"])
		if v.has("weather"):
			_put(weathers, str(id), v["weather"])
	return PackedStringArray([ROOT + "/sky", ROOT + "/weather"])


static func _r_time_flowed(state: Dictionary, e: GameEvent) -> PackedStringArray:
	(_root_of(state).get_or_add("flow", {}) as Dictionary)["rate"] = float(e.payload.get("to", 0.0))
	return PackedStringArray([ROOT + "/flow"])


static func _d_sky(e: GameEvent) -> String:
	match e.type:
		TIME_FLOWED:
			return "Time runs at %d minutes a minute" % int(float(e.payload.get("to", 0.0))) if float(e.payload.get("to", 0.0)) > 0.0 else "Time stands still"
		SKY_TICKED:
			return "Time passes"
		SKY_DEFAULTED:
			return "The story's sky for this place"
	var to: Dictionary = e.payload.get("to", {})
	return "The sky changed: %s" % (SkyMath.hour_text(float(to.get("hour", 12.0))) if not to.is_empty() else "back to the map's own")

static func _root_of(state: Dictionary) -> Dictionary:
	if not state.get(ROOT) is Dictionary:
		initial(state)
	return state[ROOT]


static func _bump(r: Dictionary, id: String) -> void:
	var tail := id.get_slice("_", id.get_slice_count("_") - 1)
	if tail.is_valid_int():
		r["seq"] = maxi(int(r.get("seq", 0)), int(tail))


static func _r_cast(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var r := _root_of(state)
	var cast: Dictionary = (e.payload.get("cast", {}) as Dictionary).duplicate(true)
	_bump(r, str(cast.get("id", "")))
	var list: Array = r.get_or_add("casts", [])
	list.append(cast)
	while list.size() > CASTS_KEPT:
		list.pop_front()
	return PackedStringArray([ROOT + "/casts"])


static func _r_weather(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var w: Dictionary = _root_of(state).get_or_add("weather", {})
	_put(w, str(e.payload.get("map", "")), e.payload.get("to", {}))
	return PackedStringArray([ROOT + "/weather"])


static func _r_light(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var l: Dictionary = _root_of(state).get_or_add("light", {})
	_put(l, str(e.payload.get("map", "")), e.payload.get("to", {}))
	return PackedStringArray([ROOT + "/light"])


static func _put(d: Dictionary, key: String, value: Variant) -> void:
	if value is Dictionary and not (value as Dictionary).is_empty():
		d[key] = (value as Dictionary).duplicate(true)
	else:
		d.erase(key)


static func _r_zone_added(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var r := _root_of(state)
	var z: Dictionary = (e.payload.get("zone", {}) as Dictionary).duplicate(true)
	_bump(r, str(z.get("id", "")))
	(r.get_or_add("zones", {}) as Dictionary)[str(z.get("id", ""))] = z
	return PackedStringArray([ROOT + "/zones"])


static func _r_zone_removed(state: Dictionary, e: GameEvent) -> PackedStringArray:
	(_root_of(state).get_or_add("zones", {}) as Dictionary).erase(str((e.payload.get("zone", {}) as Dictionary).get("id", "")))
	return PackedStringArray([ROOT + "/zones"])


static func _r_zone_changed(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var zs: Dictionary = _root_of(state).get_or_add("zones", {})
	var to: Variant = e.payload.get("to", {})
	if to is Dictionary and not (to as Dictionary).is_empty():
		zs[str(e.payload.get("id", ""))] = (to as Dictionary).duplicate(true)
	return PackedStringArray([ROOT + "/zones"])


static func _inv_swap(e: GameEvent) -> Array:
	var p := e.payload.duplicate(true)
	p["from"] = e.payload.get("to", {})
	p["to"] = e.payload.get("from", {})
	return [{"type": e.type, "payload": p}]


static func _inv_zone_added(e: GameEvent) -> Array:
	return [{"type": ZONE_REMOVED, "payload": e.payload.duplicate(true)}]


static func _inv_zone_removed(e: GameEvent) -> Array:
	return [{"type": ZONE_ADDED, "payload": e.payload.duplicate(true)}]


static func _d_cast(e: GameEvent) -> String:
	return "The DM unleashed %s" % str((e.payload.get("cast", {}) as Dictionary).get("label", "a power"))


static func _d_weather(e: GameEvent) -> String:
	var to: Dictionary = e.payload.get("to", {})
	return "The weather turned: %s" % (str(to.get("kind", "")).replace("_", " ") if not to.is_empty() else "back to normal")


static func _d_light(e: GameEvent) -> String:
	var to: Dictionary = e.payload.get("to", {})
	return "The light changed: %s" % (str(to.get("preset", "")).replace("_", " ") if not to.is_empty() else "back to normal")


static func _d_zone(e: GameEvent) -> String:
	var z: Dictionary = e.payload.get("zone", e.payload.get("to", {}))
	match e.type:
		ZONE_ADDED:
			return "%s appeared" % str(z.get("label", "A zone"))
		ZONE_REMOVED:
			return "%s faded" % str(z.get("label", "A zone"))
	return "%s changed" % str(z.get("label", "A zone"))


# ------------------------------------------------------------------------------------------------ what players see

## A player's copy of "powers": no hidden zones, no quiet casts.
static func project(state: Dictionary, viewer: Dictionary) -> Dictionary:
	var r := root(state).duplicate(true)
	if Visibility.is_dm(viewer):
		return r
	var zs := {}
	for id: Variant in (r.get("zones", {}) as Dictionary):
		var z: Dictionary = (r["zones"] as Dictionary)[id]
		if not bool(z.get("hidden", false)):
			zs[id] = z
	r["zones"] = zs
	r["casts"] = (r.get("casts", []) as Array).filter(func(c: Variant) -> bool: return c is Dictionary and not bool((c as Dictionary).get("quiet", false)))
	var skies: Variant = r.get("sky", {})
	if skies is Dictionary:
		for id: Variant in skies:
			if (skies as Dictionary)[id] is Dictionary:
				((skies as Dictionary)[id] as Dictionary).erase("note")  # the DM's own notes on a place
	return r


## One event for a player: as is, {} (a placeholder: they don't learn it happened) or null (send them a fresh
## snapshot: a hidden zone was revealed or hidden).
static func project_event(e: Dictionary, viewer: Dictionary, _state: Dictionary) -> Variant:
	if Visibility.is_dm(viewer):
		return e
	var p: Dictionary = e.get("payload", {}) if e.get("payload") is Dictionary else {}
	match StringName(str(e.get("type", ""))):
		CAST_PLAYED:
			return {} if bool((p.get("cast", {}) as Dictionary).get("quiet", false)) else e
		ZONE_ADDED, ZONE_REMOVED:
			return {} if bool((p.get("zone", {}) as Dictionary).get("hidden", false)) else e
		ZONE_CHANGED:
			if bool(p.get("vis_changed", false)):
				return null
			return {} if bool((p.get("to", {}) as Dictionary).get("hidden", false)) else e
		SKY_CHANGED, SKY_DEFAULTED:
			var out := e.duplicate(true)
			var op: Dictionary = out["payload"]
			for k: String in ["from", "to", "sky"]:
				if op.get(k) is Dictionary:
					(op[k] as Dictionary).erase("note")
			return out
	return e
