class_name VfxPlayer
extends Node3D
## Lantern's spell and attack effects (Phase 10, The Shine). The table or combat screen adds one:
##
##   var vfx := VfxPlayer.new(); vfx.name = "Vfx"; vfx.table_view = self; add_child(vfx)   # in TableView._ready()
##   (it warms itself up off-screen on the next frame and connects to every CombatPresenter's combat_fx)
##   vfx.play(&"sphere_burst", &"fire", caster_pos, point, {"radius_ft": 20, "targets": [tok_a, tok_b]})
##   presenter.combat_fx.connect(vfx.on_combat_fx)    # Battle's per-target signal
##   vfx.play_from_event(log_entry["fx"])             # or a whole fx payload (see play_from_event)
##   vfx.play_action("Burning Hands", caster_pos, target_pos, {"targets": [...]})   # any spell / weapon / item by name
##
## Everything is data: game/vfx/data/vfx_library.json maps (kind x damage type) to a recipe (VfxLibrary).
## Positions are points on the board (a token's base); the player raises them to hand, chest or head height
## and grounds every ground layer (rings, scorches, frost, columns, auras) on the real surface under it:
## `ground_height` (the table's), else a physics ray down, else `floor_y`.
##
## Presentation only: nothing here changes an outcome, and nothing waits on an effect. Respects the Graphics
## tier (particle counts per tier; Low has no lights and no refraction), reduced motion (no screen shake) and
## reduced flashes (softer light pulses, no screen flash). Nodes are pooled (VfxPool).

signal effect_started(id: int, kind: String, damage_type: String)
signal effect_finished(id: int)
signal warmed_up
## A lightning strike landed (weather storms, lightning_strike): for thunder.
signal lightning_struck(at: Vector3)

const UP := Vector3.UP
const HIT_KINDS: Array[String] = ["melee_hit", "projectile", "spell_bolt", "beam"]
const AREA_KINDS: Array[String] = ["sphere_burst", "cylinder", "cone", "line"]
const RANGED_M := 2.3  # attacker farther than this (about 7.5 ft) -> a ranged attack

## "" follows the Graphics service (Graphics.tier()); "low" / "medium" / "high" / "ultra" pins a tier.
var tier_override := ""
## Comfort settings for tests and previews: {"reduce_motion": bool, "reduce_flashes": bool}. Otherwise Settings.
var comfort_overrides: Dictionary = {}
var sounds_enabled := true
## The camera to shake and to face ribbons toward (default: the viewport's camera).
var camera: Camera3D = null
## The board top when nothing better is known (BoardView puts the board at y = 0).
var floor_y := 0.0
## func(x: float, z: float) -> float: the table's surface height at a point (preferred over the ray).
var ground_height: Callable = Callable()
## Physics layers the downward ground ray hits (0 = no ray).
var ground_ray_mask := 1
## func(id: String) -> Variant: a combatant or token id -> Node3D (a token) or Vector3. Optional.
var resolver: Callable = Callable()
## The table view (game/table/table_view.gd): used to find a combatant's token when there's no resolver.
var table_view: Node = null
## Effects on or off (the table's switch). Also off when Settings has "graphics/vfx" set to false.
var enabled := true
## Compile every effect material off-screen on the first idle frame after entering the tree.
var auto_warm_up := true
## Connect on_combat_fx to every node with a combat_fx signal (CombatPresenter) already in or later added to
## the tree, so Battle needs no wiring. A manual connect is harmless: it is never connected twice.
var auto_connect := true
## Floating combat text over the tokens (VfxCombatText): numbers, MISS, heals, tags, conditions. They still show
## (plain) when effects are off.
var combat_numbers := true
var numbers: VfxCombatText = null
## Weather and ambient effects (VfxWeather): start_weather / set_weather / stop_weather.
var weather: VfxWeather = null
var last_id := 0
var last_recipe: Dictionary = {}
## Seconds from the last play() to its impact (travel time included).
var last_impact_s := 0.0
var warmed := false

var library: VfxLibrary
var assets: VfxAssets
var pool: VfxPool
var _actions: VfxActions = null

var _time := 0.0
var _tracks: Array[VfxTrack] = []
var _effects: Dictionary = {}       # id -> remaining track count
var _next_id := 1
var _seen_ids: PackedStringArray = []
var _shake := 0.0
var _shake_t := 0.0
var _shake_cam: Camera3D = null
var _shake_base := Vector2.ZERO
var _lights_active := 0
var _flash_layer: CanvasLayer = null
var _flash_rect: ColorRect = null
var _pending_fx: Array[Dictionary] = []
var _flush_queued := false
var _held: Dictionary = {}          # GeometryInstance3D instance id -> original transparency (dissolves held hidden)
var _dissolving: Dictionary = {}    # GeometryInstance3D instance id -> {"t", "o", "n"}: its look before any dissolve
var _rng := RandomNumberGenerator.new()
var _warming := false
var _sent: Dictionary = {}          # emitter instance id -> the process parameters it was last sent
var _tier_frame := -1
var _tier_cached := ""
var _ground_frame := -1
var _ground_cache: Dictionary = {}  # Vector3i spot -> ground height, this frame
var _dry := false                    # warm_for is playing: no shake, no screen flash
## Spread a salvo's building over the frames before each part shows (a fireball's blast is built while it
## flies), within `build_budget_ms` of CPU per frame; parts due within two frames are always built.
var lazy_build := true
var build_budget_ms := 1.5
var _lazy: Array[Dictionary] = []   # {"at": absolute time it shows, "eid", "seed", "kind", "args"}, by "at"
## Tests and benchmarks: time spent building each layer type (microseconds) while profile_cpu is on.
var profile_cpu := false
var profile: Dictionary = {}


func _init() -> void:
	library = VfxLibrary.new()
	library.load_file()
	assets = VfxAssets.new()
	weather = VfxWeather.new(self)
	_rng.seed = 7


func _ready() -> void:
	_ensure_built()
	_ensure_numbers()
	add_to_group(&"lantern_vfx")
	if auto_connect:
		_connect_presenters(get_tree().root)
		if not get_tree().node_added.is_connected(_on_node_added):
			get_tree().node_added.connect(_on_node_added)
	if auto_warm_up and not warmed:
		warm_up.call_deferred()


func _on_node_added(n: Node) -> void:
	if n.has_signal(&"combat_fx"):
		_connect_presenter(n)


func _connect_presenters(root: Node) -> void:
	for n: Node in root.find_children("*", "", true, false):
		if n.has_signal(&"combat_fx"):
			_connect_presenter(n)


func _connect_presenter(n: Node) -> void:
	var cb := Callable(self, &"on_combat_fx")
	if not n.is_connected(&"combat_fx", cb):
		n.connect(&"combat_fx", cb)


func _exit_tree() -> void:
	stop_all()
	stop_all_weather(true)
	stop_all_loops()
	release_all_targets()
	if is_inside_tree() and get_tree().node_added.is_connected(_on_node_added):
		get_tree().node_added.disconnect(_on_node_added)


func _process(delta: float) -> void:
	advance(delta)


func _ensure_built() -> void:
	if pool != null:
		return
	assets.build()
	pool = VfxPool.new(self, assets)


func _ensure_numbers() -> void:
	if numbers != null and is_instance_valid(numbers):
		return
	numbers = VfxCombatText.new()
	numbers.camera_source = _camera
	numbers.height_source = func(n: Variant) -> float: return _height_of(n as Node3D, {})
	add_child(numbers)


# ------------------------------------------------------------------------------------------------ settings

func current_tier() -> String:
	if not tier_override.is_empty():
		return tier_override
	var frame := Engine.get_process_frames()
	if frame == _tier_frame and not _tier_cached.is_empty():
		return _tier_cached
	_tier_frame = frame
	_tier_cached = "high"
	var g := get_node_or_null("/root/Graphics") if is_inside_tree() else null
	if g != null and g.has_method("tier"):
		var t := String(g.call("tier"))
		if VfxLibrary.TIERS.has(t):
			_tier_cached = t
	return _tier_cached


func tier_info() -> Dictionary:
	return library.tier_info(current_tier())


func reduce_motion() -> bool:
	if comfort_overrides.has("reduce_motion"):
		return bool(comfort_overrides["reduce_motion"])
	return _setting("access/reduce_motion")


## Reduced flashes: the Settings key when the schema has one, else reduced motion stands in for it.
func reduce_flashes() -> bool:
	if comfort_overrides.has("reduce_flashes"):
		return bool(comfort_overrides["reduce_flashes"])
	if not SettingsSchema.entry("access/reduce_flashes").is_empty():
		return _setting("access/reduce_flashes")
	return reduce_motion()


## Whether effects play at all: `enabled` and, when the settings schema has it, "graphics/vfx".
func effects_on() -> bool:
	if not enabled:
		return false
	if not SettingsSchema.entry("graphics/vfx").is_empty():
		var s := get_node_or_null("/root/Settings") if is_inside_tree() else null
		if s != null and s.has_method("get_value"):
			return bool(s.call("get_value", "graphics/vfx"))
	return true


func _setting(key: String) -> bool:
	var s := get_node_or_null("/root/Settings") if is_inside_tree() else null
	if s == null or not s.has_method("get_value"):
		return false
	return bool(s.call("get_value", key))


# ------------------------------------------------------------------------------------------------ public API

## Plays one effect. `from` is the source (caster or attacker) and `to` the target point, both on the board;
## `to` = INF plays it at `from` (or at params.target_node). Params (all optional):
##   radius_ft, length_ft, width_ft, height_ft   area sizes (5 ft = one square)
##   crit: bool                                  adds the crit flash to a hit
##   target_node: Node3D                         the token hit (height, dissolve, follow)
##   targets: Array of Node3D / Vector3          per-target impacts inside an area
##   colour_override: Color / "#hex"             a homebrew spell's colour
##   weapon: "slashing" / "piercing" / "bludgeoning" (melee look), count (darts), seed, id (dedupe), delay (s),
##   sound: false (silent), height_m (target height), source_height_m, miss: true (projectile flies past)
func play(kind: StringName, damage_type: StringName, from: Vector3, to: Vector3 = Vector3.INF, params: Dictionary = {}) -> void:
	_ensure_built()
	if not effects_on():
		return
	var key := String(params.get("id", ""))
	if not key.is_empty():
		if _seen_ids.has(key):
			return
		_seen_ids.append(key)
		while _seen_ids.size() > int(library.limit("dedupe_ids", 64)):
			_seen_ids.remove_at(0)
	var recipe := library.resolve(String(kind), String(damage_type), params)
	if _effects.size() >= int(library.limit("max_active_effects", 48)) and not bool(recipe["critical"]):
		return
	if params.has("seed"):
		_rng.seed = int(params["seed"])
	last_recipe = recipe
	var eid := _next_id
	_next_id += 1
	last_id = eid
	_effects[eid] = 0
	var g := _geometry(recipe, from, to, params)
	var t_hit := _build(eid, recipe, g, params)
	last_impact_s = t_hit
	var rk := String(recipe["kind"])
	if bool(params.get("crit", false)) and HIT_KINDS.has(rk):
		var p2 := params.duplicate()
		p2.erase("crit")
		p2.erase("id")
		p2["delay"] = t_hit
		p2["sound"] = params.get("sound", true)
		play(&"crit_flash", damage_type, from, to, p2)
		last_impact_s = t_hit
	effect_started.emit(eid, rk, String(damage_type))
	if int(_effects.get(eid, 0)) == 0:
		_effects.erase(eid)
		effect_finished.emit.call_deferred(eid)


## An explosive item or weapon from the library's "items" (alchemist's fire, bomb, grenade, powder keg,
## explosive): thrown from `from` to `to` (or set off at `from` when `to` is INF or it isn't thrown).
func play_item(item: StringName, from: Vector3, to: Vector3 = Vector3.INF, params: Dictionary = {}) -> void:
	var it := library.item(String(item))
	if it.is_empty():
		play(&"sphere_burst", &"fire", from, to, params)
		return
	var p := params.duplicate()
	for k: String in ["radius_ft", "explosion", "shake"]:
		if it.has(k) and not p.has(k):
			p[k] = it[k]
	p["travel"] = it.get("travel", {})
	p["extra_motifs"] = it.get("extra", [])
	var dest := to
	if (p["travel"] as Dictionary).is_empty() and dest == Vector3.INF:
		dest = from
	play(StringName(String(it.get("kind", "sphere_burst"))), StringName(String(params.get("damage_type", it.get("damage_type", "fire")))), from, dest, p)


## The look for a named spell, weapon, explosive or thrown item, class feature or monster action (VfxActions):
## {kind, damage_type, params, at, per_target, ranged?, weapon?, item?, condition?}, or {} when unknown.
func look_for(action_name: String) -> Dictionary:
	if _actions == null:
		_actions = VfxActions.new(library)
	return _actions.find(action_name)


## Plays a named action ("Fireball", "Burning Hands", "Longsword", "Alchemist's fire", "Fire Breath") from
## `from` toward `to` (a target or the area's point). params as for play(); params.targets for areas.
## Unknown names play a spell bolt of params.damage_type.
func play_action(action_name: String, from: Vector3, to: Vector3 = Vector3.INF, params: Dictionary = {}) -> void:
	var look := look_for(action_name)
	var dtype := String(params.get("damage_type", ""))
	if look.is_empty():
		play(&"spell_bolt" if not VfxLibrary.PHYSICAL.has(dtype) else &"projectile", StringName(dtype), from, to, params)
		return
	if not String(look.get("item", "")).is_empty():
		play_item(StringName(String(look["item"])), from, to, params)
		return
	if dtype.is_empty() or String(look["kind"]) in ["heal", "condition_apply", "aura", "shield", "summon", "teleport"]:
		dtype = String(look["damage_type"])
	var p := _look_params(look, params)
	var kind := String(look["kind"])
	if kind == "condition_apply" and look.has("condition"):
		dtype = String(look["condition"])
	var src := from
	var dest := to
	match String(look.get("at", "target")):
		"caster":
			if kind != "teleport":
				dest = from
		"front":
			if kind == "cube":
				dest = _front_of(from, to, float(p.get("length_ft", 15)))
	if kind in ["aura", "shield", "heal", "condition_apply", "summon", "death_dissolve"] and dest == Vector3.INF:
		dest = from
	if kind in ["aura", "shield", "heal", "condition_apply", "summon"]:
		src = dest
	play(StringName(kind), StringName(dtype), src, dest, p)


## A look's own sizes and colours under the caller's params (the caller's win).
func _look_params(look: Dictionary, params: Dictionary) -> Dictionary:
	var p: Dictionary = (look.get("params", {}) as Dictionary).duplicate(true)
	for k: Variant in params:
		p[k] = params[k]
	if look.has("weapon") and not p.has("weapon") and String(look["kind"]) == "melee_hit":
		p["weapon"] = look["weapon"]
	return p


## Where a cube that starts at the caster sits: its middle, half a side out toward `toward`.
func _front_of(caster: Vector3, toward: Vector3, side_ft: float) -> Vector3:
	var dir := Vector3(0, 0, -1)
	if toward != Vector3.INF:
		var flat := Vector3(toward.x - caster.x, 0.0, toward.z - caster.z)
		if flat.length() > 0.05:
			dir = flat.normalized()
	return caster + dir * (side_ft * TableGrid.FEET_TO_M * 0.5 + 0.35)


## Battle's signal (CombatPresenter.combat_fx): kind, target combatant id, damage type, amount. Calls in the
## same frame are gathered, so a save that hits ten creatures plays one burst with ten impacts.
func on_combat_fx(kind: StringName, target: String, damage_type: String, amount: int) -> void:
	_pending_fx.append({"kind": String(kind), "target": target, "damage_type": damage_type, "amount": amount})
	if not _flush_queued:
		_flush_queued = true
		_flush_combat_fx.call_deferred()


## A whole effect payload. The battle log's fx shape is read as is:
##   {kind: "hit"|"crit"|"miss"|"heal"|"save"|"down"|"death_save"|"concentration_lost"|"concentration_kept"
##          |"condition"|"death", target: id, targets: [ids], attacker: id, damage_type, amount, natural}
## and these optional fields, when Battle (or a spell) supplies them, take over:
##   vfx: an effect kind ("sphere_burst"...), origin / point: [x, y, z] or Vector3 (or an id), radius_ft,
##   length_ft, width_ft, colour, condition, weapon, ranged: bool, dies: bool, id (dedupe), seed.
func play_from_event(fx: Dictionary) -> void:
	_ensure_built()
	var key := String(fx.get("id", ""))
	if not key.is_empty() and _seen_ids.has(key):
		return
	var bkind := String(fx.get("kind", ""))
	var dtype := String(fx.get("damage_type", ""))
	var ids: Array = []
	var raw_targets: Variant = fx.get("targets")
	if raw_targets is Array and not (raw_targets as Array).is_empty():
		ids = raw_targets
	elif not String(fx.get("target", "")).is_empty():
		ids = [String(fx["target"])]
	var targets: Array[Dictionary] = []
	for t: Variant in ids:
		var r := _resolve_target(t)
		if not r.is_empty():
			targets.append(r)
	var origin := _resolve_point(fx.get("origin", fx.get("attacker", fx.get("actor", ""))))
	var point := _resolve_point(fx.get("point", fx.get("center", "")))
	var params := {}
	for k: String in ["radius_ft", "length_ft", "width_ft", "height_ft", "weapon", "seed", "count"]:
		if fx.has(k):
			params[k] = fx[k]
	if fx.has("colour") or fx.has("color"):
		params["colour_override"] = fx.get("colour", fx.get("color"))
	params["sound"] = bool(fx.get("sound", false))  # Battle's presenter already plays the cues
	if not key.is_empty():
		params["id"] = key
	var vkind := String(fx.get("vfx", fx.get("effect", "")))
	var item_id := String(fx.get("item", fx.get("weapon", vkind)))
	var label := String(fx.get("spell", fx.get("action_id", fx.get("action", fx.get("label", "")))))
	var look := look_for(label) if not label.is_empty() and vkind.is_empty() else {}
	if not look.is_empty() and not String(look.get("item", "")).is_empty():
		item_id = String(look["item"])
	if not library.item(item_id).is_empty():
		var at := point
		if at == Vector3.INF and not targets.is_empty():
			at = Vector3.ZERO
			for t: Dictionary in targets:
				at += Vector3(t["pos"])
			at /= float(targets.size())
		var ip := params.duplicate()
		var nodes: Array = []
		for t: Dictionary in targets:
			nodes.append(t["node"] if t.get("node") != null else t["pos"])
		ip["targets"] = nodes
		play_item(StringName(item_id), origin if origin != Vector3.INF else at, at, ip)
		return
	if not vkind.is_empty() and library.has_kind(vkind):
		_play_kind_for(vkind, dtype, origin, point, targets, params)
		return
	if not look.is_empty() and _play_look(look, bkind, dtype, origin, point, targets, params, fx):
		return
	var first: Dictionary = targets[0] if not targets.is_empty() else {}
	match bkind:
		"hit", "crit":
			for t: Dictionary in targets:
				var p := _with_target(params, t)
				p["crit"] = bkind == "crit"
				var kind := _attack_kind(dtype, origin, t, fx)
				play(StringName(kind), StringName(dtype), origin if origin != Vector3.INF else t["pos"], t["pos"], p)
				p.erase("id")
		"miss":
			for t: Dictionary in targets:
				var p := _with_target(params, t)
				var kind := _attack_kind(dtype, origin, t, fx)
				if kind == "melee_hit":
					play(&"miss_whiff", StringName(dtype), origin if origin != Vector3.INF else t["pos"], t["pos"], p)
				else:
					p["miss"] = true
					play(StringName(kind), StringName(dtype), origin, t["pos"], p)
				p.erase("id")
		"heal":
			for t: Dictionary in targets:
				play(&"heal", StringName(dtype), t["pos"], Vector3.INF, _with_target(params, t))
				params.erase("id")
		"save":
			if dtype.is_empty():
				var cond := String(fx.get("condition", "arcane"))
				for t: Dictionary in targets:
					play(&"condition_apply", StringName(cond), t["pos"], Vector3.INF, _with_target(params, t))
					params.erase("id")
			elif targets.size() >= 2 or point != Vector3.INF or fx.has("radius_ft"):
				_play_kind_for("sphere_burst", dtype, origin, point, targets, params)
			elif not targets.is_empty():
				var src: Vector3 = origin if origin != Vector3.INF else Vector3(first["pos"])
				play(&"spell_bolt", StringName(dtype), src, first["pos"], _with_target(params, first))
		"down", "death", "dies":
			for t: Dictionary in targets:
				var dies := bkind != "down" or bool(fx.get("dies", false))
				play(&"death_dissolve" if dies else &"condition_apply", StringName(dtype if dies else "unconscious"), t["pos"], Vector3.INF, _with_target(params, t))
				params.erase("id")
		"death_save":
			for t: Dictionary in targets:
				var good := int(fx.get("natural", 10)) >= 10
				play(&"condition_apply", &"radiant" if good else &"necrotic", t["pos"], Vector3.INF, _with_target(params, t))
				params.erase("id")
		"concentration_lost":
			for t: Dictionary in targets:
				play(&"condition_apply", &"psychic", t["pos"], Vector3.INF, _with_target(params, t))
				params.erase("id")
		"concentration_kept":
			for t: Dictionary in targets:
				play(&"aura", &"arcane", t["pos"], Vector3.INF, _with_target(params, t))
				params.erase("id")
		"condition":
			for t: Dictionary in targets:
				play(&"condition_apply", StringName(String(fx.get("condition", dtype))), t["pos"], Vector3.INF, _with_target(params, t))
				params.erase("id")
		_:
			if library.has_kind(bkind):
				_play_kind_for(bkind, dtype, origin, point, targets, params)


## Stops every effect now and returns every node to the pool.
func stop_all() -> void:
	_lazy.clear()
	for tr: VfxTrack in _tracks:
		if tr.started and not tr.done:
			_finish(tr)
		elif not tr.started:
			_discard(tr)
	_tracks.clear()
	for eid: Variant in _effects.keys():
		effect_finished.emit(int(eid))
	_effects.clear()
	_lights_active = 0
	_shake = 0.0
	_restore_shake()
	if numbers != null and is_instance_valid(numbers):
		numbers.clear()


## Brings back every token a dissolve left hidden (params.hold).
func release_all_targets() -> void:
	for id: Variant in _held.keys():
		var gi := instance_from_id(int(id)) as GeometryInstance3D
		if gi != null and is_instance_valid(gi) and not _dissolving.has(int(id)):
			gi.transparency = float(_held[id])
	_held.clear()


func active_effects() -> int:
	return _effects.size()


## Parts of playing effects still waiting to be built (lazy_build).
func queued_parts() -> int:
	return _lazy.size()


func active_tracks() -> int:
	return _tracks.size()


func lights_active() -> int:
	return _lights_active


func shake_level() -> float:
	return _shake


## The surface height under a point: the table's height function, else a ray down, else floor_y.
func ground_at(p: Vector3) -> float:
	if ground_height.is_valid():
		var h: Variant = ground_height.call(p.x, p.z)
		if h is float or h is int:
			return float(h)
	if ground_ray_mask != 0 and is_inside_tree():
		# One ray per spot per frame: a salvo asks about the same squares many times.
		var frame := Engine.get_process_frames()
		if frame != _ground_frame:
			_ground_frame = frame
			_ground_cache.clear()
		var key := Vector3i(roundi(p.x * 8.0), roundi(p.y * 4.0), roundi(p.z * 8.0))
		if _ground_cache.has(key):
			return float(_ground_cache[key])
		var gy := _ground_ray(p)
		_ground_cache[key] = gy
		return gy
	return floor_y


func _ground_ray(p: Vector3) -> float:
	var w := get_world_3d()
	var space := w.direct_space_state if w != null else null
	if space == null:
		return floor_y
	var q := PhysicsRayQueryParameters3D.create(Vector3(p.x, p.y + 3.0, p.z), Vector3(p.x, p.y - 30.0, p.z), ground_ray_mask)
	q.collide_with_areas = false
	var hit := space.intersect_ray(q)
	return float((hit["position"] as Vector3).y) if not hit.is_empty() else floor_y


## Compiles every effect material once by drawing it in a small off-screen viewport, and fills the pool, so
## the first fireball doesn't hitch. Await it after adding the player.
func warm_up() -> void:
	if warmed:
		return
	if _warming:
		await warmed_up
		return
	_warming = true
	_ensure_built()
	for m: Variant in (library.data.get("motifs", {}) as Dictionary).values():
		_warm_sprite(m)
	for kd: Variant in (library.data.get("kinds", {}) as Dictionary).values():
		for l: Variant in (kd as Dictionary).get("layers", []):
			_warm_sprite(l)
	var lights := int(library.tier_info("ultra").get("max_lights", 12))
	pool.prewarm({8: 8, 16: 10, 32: 10, 64: 8, 128: 6, 256: 3}, {"add": 14, "mix": 4, "distort": 4, "ribbon_add": 6, "ribbon_mix": 2}, lights)
	if DisplayServer.get_name() == "headless" or not is_inside_tree():
		warmed = true
		_warming = false
		warmed_up.emit()
		return
	var vp := SubViewport.new()
	vp.name = "VfxWarmUp"
	vp.size = Vector2i(192, 192)
	vp.own_world_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.msaa_3d = get_viewport().msaa_3d
	vp.set_meta("gfx_ignore", true)
	add_child(vp)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.environment.glow_enabled = true
	env.set_meta("gfx_ignore", true)
	vp.add_child(env)
	var cam := Camera3D.new()
	cam.position = Vector3(0, 0, 6)
	cam.set_meta("gfx_ignore", true)
	vp.add_child(cam)
	var floor_mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(20, 0.2, 20)
	floor_mesh.mesh = box
	floor_mesh.position = Vector3(0, -1.2, 0)
	vp.add_child(floor_mesh)
	var light := OmniLight3D.new()
	light.position = Vector3(0, 0.5, 1)
	vp.add_child(light)
	var i := 0
	var mats: Array[Material] = assets.all_materials()
	for m: Material in mats:
		var mi := MeshInstance3D.new()
		mi.mesh = assets.quad
		mi.material_override = m
		mi.position = Vector3(-2.0 + float(i % 5), -1.0 + float(i / 5) * 0.7, 0)
		vp.add_child(mi)
		i += 1
	var sprites: Dictionary = assets.sprite_materials()
	for key: String in sprites:
		var p := GPUParticles3D.new()
		p.set_meta("gfx_ignore", true)
		p.amount = 4
		p.lifetime = 0.5
		p.process_material = assets.new_process_material()
		p.draw_pass_1 = assets.draw_mesh(key.get_slice("|", 0))
		p.material_override = sprites[key] as Material
		p.position = Vector3(-2.0 + float(i % 5), -1.0 + float(i / 5) * 0.7, 0)
		vp.add_child(p)
		p.emitting = true
		i += 1
	var rib := MeshInstance3D.new()
	var im := ImmediateMesh.new()
	rib.mesh = im
	rib.material_override = assets.mesh_add(VfxAssets.MODE_BOLT)
	VfxBolt.ribbons(im, [{"pts": PackedVector3Array([Vector3(-1, 0, 0), Vector3(1, 0.2, 0)]), "w": 1.0}], cam.position, 0.2)
	vp.add_child(rib)
	var rib2 := MeshInstance3D.new()
	var im2 := ImmediateMesh.new()
	rib2.mesh = im2
	rib2.material_override = assets.mesh_mix(VfxAssets.MIX_TENDRIL)
	VfxBolt.ribbons(im2, [{"pts": PackedVector3Array([Vector3(-1, -0.5, 0), Vector3(1, -0.3, 0)]), "w": 1.0}], cam.position, 0.2)
	vp.add_child(rib2)
	for f in 4:
		await RenderingServer.frame_post_draw
	vp.queue_free()
	warmed = true
	_warming = false
	warmed_up.emit()


## Gets the looks a scene can use ready while the loading screen covers the view, so their first play
## doesn't hitch (call it after warm_up, during the scene's loading screen):
##   await vfx.warm_for(VfxPlayer.looks_in(encounter_and_party_data), {"max_targets": 8})
##   await vfx.warm_for(["Fireball", "Longsword", "Bite", "Hold Person", "sphere_burst:fire", {"kind": "line", "damage_type": "lightning"}])
## Each look (an action / spell / item / monster ability name, "kind:damage_type", or {kind, damage_type}) is
## played in front of the camera, `concurrent` at a time, with up to `max_targets` targets for areas, plus its
## critical hit; that fills the pool with every emitter, mesh and light it needs, already holding the look's
## settings. With "draw" (default true) they are drawn for two frames, so the GPU has every pipeline ready;
## pass false where the board is visible (then only the CPU side is warmed). Sounds, shake and screen
## flashes are held back. "fires": true also warms the lasting-fire look. Returns {looks, made, ms}.
func warm_for(looks: Array, opts: Dictionary = {}) -> Dictionary:
	_ensure_built()
	if not warmed:
		await warm_up()
	var t0 := Time.get_ticks_usec()
	var made0 := pool.created
	var draw := bool(opts.get("draw", true)) and is_inside_tree() and DisplayServer.get_name() != "headless"
	var concurrent := clampi(int(opts.get("concurrent", 3)), 1, 8)
	var n_targets := clampi(int(opts.get("max_targets", 8)), 1, 24)
	var cam := _camera()
	var eye := cam.global_position if cam != null else Vector3(0, 12, 12)
	var fwd := -cam.global_basis.z if cam != null else Vector3(0, -0.7, -0.7)
	var right := cam.global_basis.x if cam != null else Vector3.RIGHT
	var centre := eye + fwd * 10.0
	centre.y = ground_at(centre)
	var from := centre - right * 4.0
	var to := centre + right * 3.0
	var ring: Array = []
	for i in n_targets:
		var a := TAU * float(i) / float(n_targets)
		ring.append(to + Vector3(cos(a), 0.0, sin(a)) * 2.5)
	var sounds_were := sounds_enabled
	sounds_enabled = false
	_dry = true
	var done := 0
	var batch := 0
	for look: Variant in looks:
		if _warm_one(look, from, to, ring):
			done += 1
			batch += 1
		if batch >= concurrent:
			await _warm_flush(draw)
			batch = 0
	if bool(opts.get("fires", false)):
		var h := fire_at(to, 5.0)
		await _warm_flush(draw)
		if h != 0:
			fire_stop(h, false)
		stop_all_loops()
	if batch > 0:
		await _warm_flush(draw)
	_dry = false
	sounds_enabled = sounds_were
	return {"looks": done, "made": pool.created - made0, "ms": float(Time.get_ticks_usec() - t0) / 1000.0}


func _warm_one(look: Variant, from: Vector3, to: Vector3, ring: Array) -> bool:
	var params := {"targets": ring, "sound": false}
	if look is Dictionary:
		var d: Dictionary = look
		play(StringName(String(d.get("kind", "spell_bolt"))), StringName(String(d.get("damage_type", ""))), from, to, params)
		return true
	var name := String(look)
	if name.is_empty():
		return false
	if name.contains(":") and library.has_kind(name.get_slice(":", 0)):
		play(StringName(name.get_slice(":", 0)), StringName(name.get_slice(":", 1)), from, to, params)
		return true
	if look_for(name).is_empty() and library.item(name).is_empty():
		return false
	play_action(name, from, to, params)
	var p2 := params.duplicate()
	p2["crit"] = true
	play_action(name, from, to, p2)
	return true


func _warm_flush(draw: bool) -> void:
	if draw:
		advance(0.12)   # past the start of the impact layers, so they are drawn too
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
	stop_all()


## Every name in some data (an encounter, a party, a map) that may have a look: the values of "name",
## "spell", "action", "weapon", "item", "label" and the entries of "spells", "actions", "attacks",
## "weapons", "items", "reactions", "legendary_actions", wherever they sit. For warm_for.
static func looks_in(data: Variant, out: Array[String] = [], depth: int = 0) -> Array[String]:
	if depth > 12:
		return out
	if data is Dictionary:
		for k: Variant in data:
			var v: Variant = (data as Dictionary)[k]
			var key := String(k)
			if v is String and key in ["name", "spell", "action", "action_id", "weapon", "item", "label", "attack"]:
				if not out.has(String(v)) and not String(v).is_empty():
					out.append(String(v))
			elif v is Array and key in ["spells", "actions", "attacks", "weapons", "items", "reactions", "legendary_actions", "cantrips", "bonus_actions"]:
				for e: Variant in v:
					if e is String:
						if not out.has(String(e)):
							out.append(String(e))
					else:
						looks_in(e, out, depth + 1)
			elif v is Dictionary or v is Array:
				looks_in(v, out, depth + 1)
	elif data is Array:
		for e: Variant in data:
			looks_in(e, out, depth + 1)
	return out


func _warm_sprite(src: Variant) -> void:
	if not (src is Dictionary):
		return
	var d: Dictionary = src
	if String(d.get("layer", "particles")) != "particles":
		return
	var key := String(d.get("mat", VfxLibrary.PARTICLE_DEFAULTS["mat"]))
	assets.sprite_material(key, float(d.get("glow", 1.0)), float(d.get("soft", 0.15)))


# ------------------------------------------------------------------------------------------------ the clock

## Moves every effect on by `delta` seconds (called each frame; tests call it directly).
func advance(delta: float) -> void:
	_time += delta
	if not _lazy.is_empty():
		_build_lazy()
	var i := 0
	while i < _tracks.size():
		var tr := _tracks[i]
		if not tr.started and _time >= tr.start:
			_start(tr)
		if tr.started and not tr.done:
			_update(tr, delta)
		if tr.started and not tr.done and _time >= tr.end:
			_finish(tr)
		if tr.done:
			_tracks.remove_at(i)
			_track_done(tr)
			continue
		i += 1
	_update_shake(delta)
	if weather.active() > 0:
		weather.update()
	if not _loops.is_empty() or not _dying.is_empty():
		_update_loops()


func _track_done(tr: VfxTrack) -> void:
	_effect_less(tr.effect)


func _effect_less(eid: int) -> void:
	if not _effects.has(eid):
		return
	var left := int(_effects[eid]) - 1
	if left <= 0:
		_effects.erase(eid)
		effect_finished.emit(eid)
	else:
		_effects[eid] = left


## Builds a part now, or queues it when it shows later (lazy_build). `t`: seconds from now.
func _part(eid: int, t: float, kind: String, args: Array) -> void:
	if not lazy_build or _dry or t < 0.07:
		_run_part(eid, t, kind, args)
		return
	var item := {"at": _time + t, "eid": eid, "seed": _rng.randi(), "kind": kind, "args": args}
	_effects[eid] = int(_effects.get(eid, 0)) + 1   # the effect isn't over while parts wait
	var i := _lazy.bsearch_custom(item, func(a: Dictionary, b: Dictionary) -> bool: return float(a["at"]) < float(b["at"]))
	_lazy.insert(i, item)


func _run_part(eid: int, t: float, kind: String, args: Array) -> void:
	match kind:
		"layer":
			_add_layer(eid, args[0], args[1], args[2], t, args[3], args[4])
		"impact":
			_particles(eid, args[0], args[1], args[2], t, float(args[3]), args[4], float(args[5]))
		"flash":
			_flash(eid, args[0], args[1], args[2], t, args[3])


## Queued parts: everything due within two frames, then more while this frame's budget lasts.
func _build_lazy() -> void:
	var t0 := Time.get_ticks_usec()
	var budget := int(build_budget_ms * 1000.0)
	while not _lazy.is_empty():
		var item: Dictionary = _lazy[0]
		var due := float(item["at"]) <= _time + 0.034
		if not due and Time.get_ticks_usec() - t0 > budget:
			break
		_lazy.remove_at(0)
		var eid := int(item["eid"])
		if not _effects.has(eid):
			continue
		var saved := _rng.state
		_rng.seed = int(item["seed"])
		_run_part(eid, float(item["at"]) - _time, String(item["kind"]), item["args"])
		_rng.state = saved
		_effect_less(eid)


func _add_track(eid: int, type: int, start: float, end: float, node: Node3D, data: Dictionary = {}) -> VfxTrack:
	var tr := VfxTrack.new()
	tr.type = type
	tr.effect = eid
	tr.start = _time + start
	tr.end = _time + maxf(end, start + 0.016)
	tr.node = node
	tr.data = data
	_tracks.append(tr)
	_effects[eid] = int(_effects.get(eid, 0)) + 1
	return tr


# ------------------------------------------------------------------------------------------------ geometry

func _geometry(recipe: Dictionary, from: Vector3, to: Vector3, params: Dictionary) -> Dictionary:
	var kd: Dictionary = recipe["kind_def"]
	var node: Node3D = null
	var tn: Variant = params.get("target_node")
	if tn is Node3D and is_instance_valid(tn):
		node = tn
	var dest := to
	if dest == Vector3.INF:
		dest = node.global_position if node != null else from
	var src := from
	if src == Vector3.INF:
		src = dest
	var th := _height_of(node, params)
	var sh := float(params.get("source_height_m", 1.7))
	var flat := Vector3(dest.x - src.x, 0.0, dest.z - src.z)
	var dir := flat.normalized() if flat.length() > 0.01 else Vector3(0, 0, -1)
	var ft := TableGrid.FEET_TO_M
	var dft: Dictionary = kd.get("default_ft", {})
	var geo := String(recipe["geometry"])
	var size := float(kd.get("size_m", 0.6)) * float(params.get("scale", 1.0))
	var length := 0.0
	var width := 0.0
	var height := th
	var center := dest
	var origin := src + UP * sh * 0.62
	if params.has("origin_height_m"):
		origin = src + UP * float(params["origin_height_m"])
	match geo:
		"sphere":
			size = float(params.get("radius_ft", dft.get("radius", 20))) * ft
		"column":
			size = float(params.get("radius_ft", dft.get("radius", 10))) * ft
			height = minf(float(params.get("height_ft", dft.get("height", 40))) * ft, 9.0)
		"cone":
			length = float(params.get("length_ft", dft.get("length", 15))) * ft
			size = length * 0.5
			center = src + dir * length * 0.5
		"line":
			length = float(params.get("length_ft", dft.get("length", 60))) * ft
			width = float(params.get("width_ft", dft.get("width", 5))) * ft
			size = maxf(width, 1.0)
			center = src + dir * length * 0.5
		"cube":
			var side := float(params.get("length_ft", params.get("radius_ft", dft.get("length", 15)))) * ft
			size = side * 0.5
			center = dest if src.distance_to(dest) > 0.05 else src + dir * side * 0.5
			geo = "sphere"
	var ground_dest := ground_at(dest)
	var ground_center := ground_at(center)
	var miss := bool(params.get("miss", false))
	# A hit lands on the target's surface facing the attacker, not inside it.
	var hit_r := clampf(th * 0.16, 0.18, 0.55) if node != null else 0.15
	var impact := dest + UP * th * 0.58 - dir * hit_r
	if miss:
		var side := dir.cross(UP).normalized() * (0.55 if _rng.randf() < 0.5 else -0.55)
		impact = dest + side + dir * 1.6 + UP * 0.15
	var g := {
		"geometry": geo, "from": src, "to": dest, "node": node, "th": th, "dir": dir, "size": size,
		"length": length, "width": width, "height": height, "origin": origin,
		"from_chest": src + UP * sh * 0.58, "impact": impact, "chest": dest + UP * th * 0.58,
		"head": dest + UP * th * 0.95, "feet": dest, "feet_ground": Vector3(dest.x, ground_dest, dest.z),
		"center": Vector3(center.x, ground_center, center.z), "dist": origin.distance_to(impact), "miss": miss,
	}
	var aim := (impact - origin)
	g["dir3"] = aim.normalized() if aim.length() > 0.01 else dir
	if geo == "cone":
		var far := src + dir * length
		var far_p := Vector3(far.x, ground_at(far) + 0.45, far.z)
		g["axis"] = (far_p - origin).normalized()
	elif geo == "line":
		g["axis"] = dir
	else:
		g["axis"] = g["dir3"]
	return g


## A target's height: params.height_m, a token's own height_m, its meshes' bounds, else 1.7 m.
func _height_of(node: Node3D, params: Dictionary) -> float:
	if params.has("height_m"):
		return clampf(float(params["height_m"]), 0.3, 8.0)
	if node == null:
		return 1.7
	var hm: Variant = node.get("height_m")
	if hm is float and float(hm) > 0.1:
		return clampf(float(hm), 0.3, 8.0)
	var top := -INF
	for gi: GeometryInstance3D in _meshes_of(node):
		var vi := gi as VisualInstance3D
		var box: AABB = vi.global_transform * vi.get_aabb()
		top = maxf(top, box.end.y)
	if top == -INF:
		return 1.7
	return clampf(top - node.global_position.y, 0.3, 8.0)


## The meshes that make up a token (its own `meshes` list when it has one), skipping labels and bars.
func _meshes_of(node: Node3D) -> Array[GeometryInstance3D]:
	var out: Array[GeometryInstance3D] = []
	var own: Variant = node.get("meshes")
	if own is Array:
		for m: Variant in own:
			var gi := m as GeometryInstance3D
			if gi != null and is_instance_valid(gi):
				out.append(gi)
		if not out.is_empty():
			return out
	_collect_meshes(node, out, 0)
	return out


func _collect_meshes(n: Node, out: Array[GeometryInstance3D], depth: int) -> void:
	if depth > 8:
		return
	var mi := n as MeshInstance3D
	if mi != null and mi.visible and not String(mi.name).to_lower().contains("hp") and not mi.has_meta("vfx_family"):
		out.append(mi)
	for c in n.get_children():
		_collect_meshes(c, out, depth + 1)


# ------------------------------------------------------------------------------------------------ building

## Builds every track of one effect. Returns the impact time (s after now).
func _build(eid: int, recipe: Dictionary, g: Dictionary, params: Dictionary) -> float:
	if lazy_build:
		params = params.duplicate()   # parts built later must not see the caller's later changes
	var kd: Dictionary = recipe["kind_def"]
	var ti := tier_info()
	var t0 := float(params.get("delay", 0.0))
	var t_hit := t0 + float(recipe["impact_s"])
	var travel: Dictionary = kd.get("travel", {})
	if params.get("travel") is Dictionary:
		travel = params["travel"]
	var hits: Array[Dictionary] = []
	if not travel.is_empty() and float(g["dist"]) > 0.6:
		var count := clampi(int(recipe["count"]), 1, 8)
		for i in count:
			var start := t0 + float(i) * 0.11
			var dur := maxf(float(g["dist"]) / maxf(float(travel.get("speed", 15.0)), 1.0), 0.08)
			var bend := 0.0 if count == 1 else (float(i) - float(count - 1) * 0.5) * 0.9
			var land := Vector3(g["impact"]) + (Vector3.ZERO if i == 0 else Vector3(_rng.randf_range(-0.18, 0.18), _rng.randf_range(-0.2, 0.2), _rng.randf_range(-0.18, 0.18)))
			_travel(eid, recipe, g, travel, start, dur, land, bend, ti)
			hits.append({"t": start + dur, "at": land})
		t_hit = float(hits[0]["t"]) + float(recipe["impact_s"])
	var pal: Dictionary = recipe["palette"]
	for layer: Dictionary in recipe["layers"]:
		var at := String(layer.get("at", ""))
		var base := t0 if at in ["origin", "origin_body", "start"] else t_hit
		_part(eid, base + float(layer.get("delay", 0.0)), "layer", [recipe, g, layer, ti, params])
	for layer: Dictionary in recipe["motifs"]:
		_part(eid, t_hit + float(layer.get("delay", 0.0)), "layer", [recipe, g, layer, ti, params])
	# Extra darts (magic missile) each land with their own small impact.
	for i in range(1, hits.size()):
		for layer: Dictionary in recipe["impact_layers"]:
			_part(eid, float(hits[i]["t"]), "impact", [recipe, g, layer, 0.6, hits[i]["at"], float(g["size"]) * 0.8])
		_part(eid, float(hits[i]["t"]), "flash", [recipe, g, {"r": 0.35, "life": 0.18, "col": ["core", "main"], "glow": 1.4, "rays": 4}, hits[i]["at"]])
	# Per-target impacts inside an area.
	var tp0 := Time.get_ticks_usec()
	if bool(kd.get("per_target", false)):
		var targets: Variant = params.get("targets", [])
		if targets is Array:
			for t: Variant in targets:
				var tp := _point_of(t)
				if tp == Vector3.INF:
					continue
				var tnode: Node3D = (t as Node3D) if t is Node3D else null
				var th := _height_of(tnode, {})
				var chest := tp + UP * th * 0.55
				var dist := Vector2(tp.x - float((g["center"] as Vector3).x), tp.z - float((g["center"] as Vector3).z)).length()
				var at_t := t_hit + 0.05 + clampf(dist / maxf(float(g["size"]), 0.1), 0.0, 1.0) * 0.2
				for layer: Dictionary in recipe["impact_layers"]:
					_part(eid, at_t, "impact", [recipe, g, layer, 0.4, chest, 0.45])
	if profile_cpu:
		profile["per_target"] = int(profile.get("per_target", 0)) + Time.get_ticks_usec() - tp0
	# The light.
	_main_light(eid, recipe, g, t_hit, ti, hits)
	# Sound.
	if sounds_enabled and bool(params.get("sound", true)):
		for s: Dictionary in recipe["sounds"]:
			var when := t0 if String(s["at"]) == "start" else t_hit
			var where: Vector3 = g["origin"] if String(s["at"]) == "start" else _anchor(g, {}, "impact")
			_add_track(eid, VfxTrack.SOUND, when, when + 0.02, null, {"id": String(s["id"]), "at": where})
	# Shake.
	var shake := float(recipe["shake"])
	if shake > 0.01:
		_add_track(eid, VfxTrack.SHAKE, t_hit, t_hit + 0.02, null, {"amount": shake})
	return t_hit


func _add_layer(eid: int, recipe: Dictionary, g: Dictionary, layer: Dictionary, t: float, ti: Dictionary, params: Dictionary) -> void:
	if profile_cpu:
		var t0 := Time.get_ticks_usec()
		_add_layer_now(eid, recipe, g, layer, t, ti, params)
		var key := String(layer.get("layer", "particles"))
		profile[key] = int(profile.get(key, 0)) + Time.get_ticks_usec() - t0
		return
	_add_layer_now(eid, recipe, g, layer, t, ti, params)


func _add_layer_now(eid: int, recipe: Dictionary, g: Dictionary, layer: Dictionary, t: float, ti: Dictionary, params: Dictionary) -> void:
	match String(layer.get("layer", "particles")):
		"particles":
			_particles(eid, recipe, g, layer, t, 1.0)
		"ring":
			var reps := maxi(int(layer.get("repeat", 1)), 1)
			for i in reps:
				_ring(eid, recipe, g, layer, t + float(i) * float(layer.get("life", 0.5)) * 0.3)
		"decal":
			_decal(eid, recipe, g, layer, t)
		"shell":
			_shell(eid, recipe, g, layer, t)
		"distort":
			if bool(ti.get("refraction", false)):
				_distort(eid, recipe, g, layer, t)
			if bool(layer.get("also_ring", false)):
				_ring(eid, recipe, g, {"layer": "ring", "pattern": "plain", "r": layer.get("r", [0.1, 1.0]), "w": 0.035, "life": float(layer.get("life", 0.6)), "col": ["core", "main"], "glow": 1.2, "alpha": 0.9, "role": String(layer.get("role", "area"))}, t)
		"bolt":
			_bolts(eid, recipe, g, layer, t, ti)
		"tendrils":
			_tendrils(eid, recipe, g, layer, t)
		"shafts":
			_shafts(eid, recipe, g, layer, t)
		"flash":
			_flash(eid, recipe, g, layer, t, Vector3.INF)
		"arc":
			_arc(eid, recipe, g, layer, t, false)
		"whiff":
			_arc(eid, recipe, g, layer, t, true)
		"beam":
			_beam(eid, recipe, g, layer, t)
		"thrust":
			var len := float(layer.get("len", 1.0))
			var tip: Vector3 = g["impact"]
			var d3: Vector3 = g["dir3"]
			_beam(eid, recipe, g, {"width": 0.028, "life": float(layer.get("life", 0.16)), "col": layer.get("col", ["core", "main"]), "glow": float(layer.get("glow", 1.5)), "a": tip - d3 * len, "b": tip + d3 * 0.3, "fast": true}, t)
		"dissolve":
			_dissolve(eid, recipe, g, layer, t, 0, params)
		"materialize":
			_dissolve(eid, recipe, g, layer, maxf(t - 0.4, 0.0), 1, params)
		"blink":
			_dissolve(eid, recipe, g, {"life": 0.65}, t, 2, params)
		"screen_flash":
			_screen_flash(eid, recipe, layer, t)
		"blast":
			_blast(eid, recipe, g, layer, t, ti)


## Where a layer sits: its "at", else a sensible default for its role and the effect's shape.
func _anchor(g: Dictionary, layer: Dictionary, role: String) -> Vector3:
	match String(layer.get("at", "")):
		"origin":
			return g["origin"]
		"origin_body":
			return g["from_chest"]
		"chest":
			return g["chest"]
		"head":
			return g["head"]
		"feet", "start":
			return g["feet_ground"]
		"body":
			return g["feet"]
		"behind":
			var p: Vector3 = Vector3(g["feet"]) + Vector3(g["dir"]) * 0.9
			return Vector3(p.x, ground_at(p), p.z)
		"center":
			return g["center"]
	var geo := String(g["geometry"])
	match role:
		"impact":
			if geo in ["sphere", "column", "cone", "line"]:
				return Vector3(g["center"]) + UP * 0.6
			return g["impact"]
		"area", "linger", "ground":
			if geo in ["sphere", "column", "cone", "line"]:
				return g["center"]
			return g["feet_ground"]
		"ambient":
			return g["feet"]
	if geo in ["sphere", "column", "cone", "line"]:
		return g["center"]
	if geo == "target" or geo == "teleport":
		return g["chest"]
	return g["impact"]


## The scale a layer's sizes multiply by: the area radius, or the impact size.
func _scale_for(g: Dictionary, role: String) -> float:
	var geo := String(g["geometry"])
	if role == "impact":
		if geo in ["sphere", "column", "cone", "line"]:
			return clampf(float(g["size"]) * 0.35, 0.6, 1.6)
		return float(g["size"])
	if role == "ambient":
		return float(g["size"]) * clampf(float(g["th"]) / 1.7, 0.6, 2.5)
	return float(g["size"])


func _intensity(recipe: Dictionary, layer: Dictionary) -> float:
	return float(layer.get("glow", 1.0)) * (0.6 + 0.32 * float(recipe["glow"]))


func _col(recipe: Dictionary, layer: Dictionary, i: int, fallback: String) -> Color:
	var cols: Array = layer.get("col", [])
	var ref: Variant = cols[i] if i < cols.size() else fallback
	return VfxLibrary.colour_ref(ref, recipe["palette"])


func _vec2(layer: Dictionary, key: String, fallback: Vector2) -> Vector2:
	var a: Variant = layer.get(key)
	if a is Array and (a as Array).size() >= 2:
		return Vector2(float((a as Array)[0]), float((a as Array)[1]))
	return fallback


func _camera() -> Camera3D:
	if camera != null and is_instance_valid(camera):
		return camera
	if is_inside_tree():
		return get_viewport().get_camera_3d()
	return null


func _cam_pos() -> Vector3:
	var c := _camera()
	return c.global_position if c != null else Vector3(0, 12, 12)


# ------------------------------------------------------------------------------------------------ layers

func _particles(eid: int, recipe: Dictionary, g: Dictionary, layer: Dictionary, t: float, mul: float, at_override: Vector3 = Vector3.INF, k_override: float = -1.0, follow: Dictionary = {}) -> void:
	var tier := current_tier()
	var kd: Dictionary = recipe["kind_def"]
	var count := roundi(float(library.count_for(layer, tier)) * float(kd.get("count_mul", 1.0)) * mul * float(layer.get("xscale", 1.0)))
	if count <= 0:
		if library.count_for(layer, tier) > 0:
			count = 1
		else:
			return
	count = mini(count, int(library.limit("max_particles_per_emitter", 1024)))
	var role := String(layer.get("role", "kind"))
	var k := k_override if k_override > 0.0 else _scale_for(g, role) * sqrt(float(layer.get("xscale", 1.0)))
	var geo := String(g["geometry"])
	var emit := String(layer.get("emit", "auto"))
	var vel := String(layer.get("vel", "out"))
	var er := _vec2(layer, "er", Vector2(0, 1))
	var shape := 1
	var radius := k
	var height := 0.0
	var length := 0.0
	var line_w := 0.0
	var axis: Vector3 = g["axis"]
	var pos := at_override if at_override != Vector3.INF else _anchor(g, layer, role)
	var speed_k := k
	if not follow.is_empty():
		k = 1.0
		speed_k = 1.0
		radius = 0.05
		shape = 0
	elif emit == "auto":
		if role in ["area", "linger", "ground"]:
			match geo:
				"sphere":
					shape = 8
				"column":
					shape = 7
					height = float(g["height"]) * 0.85
				"cone":
					shape = 5
					length = float(g["length"])
					pos = g["origin"]
					if vel == "out":
						vel = "axis"
				"line":
					shape = 6
					length = float(g["length"])
					line_w = float(g["width"]) * 0.5
					height = 0.6
					pos = Vector3(Vector3(g["origin"]).x, Vector3(g["center"]).y + 0.25, Vector3(g["origin"]).z)
				_:
					shape = 1
		elif role == "ambient":
			shape = 7
			height = float(g["th"])
		else:
			shape = 1
			radius = k * 0.3
	else:
		shape = int(VfxLibrary.EMIT_SHAPES.get(emit, 1))
		if shape == 7:
			height = float(g["th"]) if role in ["ambient", "kind"] else float(g["height"])
		elif shape == 5:
			length = float(g["length"]) if float(g["length"]) > 0.0 else k * 2.0
		elif shape == 6:
			length = float(g["length"]) if float(g["length"]) > 0.0 else k * 2.0
			line_w = maxf(float(g["width"]) * 0.5, 0.3)
	if bool(layer.get("y_from_top", false)):
		pos = pos + UP * float(g["height"])
		shape = 3
	pos += UP * float(layer.get("y", 0.0))
	var mat_key := String(layer.get("mat", "add.glow.cam"))
	var info := VfxLibrary.parse_mat(mat_key)
	if info.is_empty():
		info = VfxLibrary.parse_mat("add.glow.cam")
		mat_key = "add.glow.cam"
	var blend := String(info["blend"])
	var align := int(info["billboard"])
	var p := pool.particles(count, mat_key)
	var m := p.process_material as ShaderMaterial
	var dir_arr: Variant = layer.get("dir")
	var direction: Vector3 = g["dir3"]
	if dir_arr is Array and (dir_arr as Array).size() >= 3 and not (vel == "dir" and String(layer.get("motif", "")).begins_with("puncture")):
		direction = Vector3(float((dir_arr as Array)[0]), float((dir_arr as Array)[1]), float((dir_arr as Array)[2]))
	if String(layer.get("motif", "")).begins_with("puncture"):
		direction = g["dir3"]
	var sz := _vec2(layer, "sz", Vector2(0.05, 0.1)) * sqrt(maxf(k, 0.05))
	var spd := _vec2(layer, "spd", Vector2(0.5, 1.5))
	var fade := _vec2(layer, "fade", Vector2(0.05, 0.4))
	var glow := _intensity(recipe, layer) if blend == "add" else 1.0
	var life := maxf(float(layer.get("life", 1.0)), 0.05)
	var ground := ground_at(pos) if follow.is_empty() else floor_y
	var floor_on := bool(layer.get("floor", true))
	var params := {
		&"emit_shape": shape, &"emit_radius": radius, &"emit_inner": er.x, &"emit_outer": er.y, &"emit_height": height,
		&"axis": axis, &"shape_length": length, &"cone_tan": 0.5, &"line_width": line_w, &"emit_y": 0.0,
		&"vel_mode": int(VfxLibrary.VEL_MODES.get(vel, 1)), &"direction": direction, &"spread": float(layer.get("spread", 0.3)),
		&"speed": spd, &"speed_scale": speed_k, &"up_bias": float(layer.get("up", 0.0)), &"gravity": float(layer.get("grav", 0.0)),
		&"drag": float(layer.get("drag", 0.0)), &"turbulence": float(layer.get("turb", 0.0)) * sqrt(maxf(k, 0.1)),
		&"turb_scale": float(layer.get("turb_scale", 1.5)) / sqrt(maxf(k, 0.3)), &"swirl": float(layer.get("swirl", 0.0)) * k,
		&"attract": float(layer.get("attract", 0.0)) * k, &"size": sz, &"size_in": float(layer.get("grow", 0.1)),
		&"size_end": float(layer.get("end", 1.0)), &"stretch": float(layer.get("stretch", 0.0)), &"spin": float(layer.get("spin", 0.0)),
		&"align": align, &"color_a": _col(recipe, layer, 0, "core"), &"color_b": _col(recipe, layer, 1, "main"),
		&"color_c": _col(recipe, layer, 2, "edge"), &"color_mid": float(layer.get("mid", 0.4)), &"emission": glow,
		&"alpha_scale": float(layer.get("alpha", 1.0)), &"fade_in": fade.x, &"fade_out": fade.y,
		&"life_var": float(layer.get("lv", 0.3)), &"floor_y": (ground + 0.012) if floor_on else -1000.0,
		&"bounce": float(layer.get("bounce", 0.25)), &"floor_drag": 0.6, &"center": pos, &"use_center": true,
		&"floor_kill": false, &"blink": 0.0,
	}
	_send_params(p, m, params)
	var continuous := not follow.is_empty() or bool(layer.get("continuous", false))
	var expl := clampf(float(layer.get("expl", 0.9)), 0.0, 1.0)
	p.amount_ratio = float(count) / float(p.amount)
	if p.lifetime != life:
		p.lifetime = life
	var ex := 0.0 if continuous else expl
	if p.explosiveness != ex:
		p.explosiveness = ex
	if p.one_shot == continuous:
		p.one_shot = not continuous
	var smat := assets.sprite_material(mat_key, float(layer.get("glow", 1.0)), float(layer.get("soft", 0.15)))
	if p.material_override != smat:
		p.material_override = smat
	var dmesh := assets.draw_mesh(mat_key)
	if p.draw_pass_1 != dmesh:
		p.draw_pass_1 = dmesh
	p.global_transform = Transform3D(Basis.IDENTITY, pos)
	var reach := maxf(k * 3.0 + spd.y * k * life, 4.0)
	p.visibility_aabb = AABB(Vector3(-reach, -reach * 0.5 - 2.0, -reach), Vector3(reach * 2.0, reach * 1.5 + 6.0, reach * 2.0))
	if "use_fixed_seed" in p:
		p.set("use_fixed_seed", true)
		p.set("seed", _rng.randi())
	var end := t + life * (2.0 - expl) + 0.1
	if continuous:
		end = float(follow.get("end", t + life)) + life + 0.05
	_add_track(eid, VfxTrack.PARTICLES, t, end, p, {"follow": follow, "continuous": continuous})


## Sends an emitter's process material only the parameters that changed since it last played (pooled
## emitters keep their look's settings; see VfxPool.particles), so starting a 50-emitter salvo stays cheap.
func _send_params(p: GPUParticles3D, m: ShaderMaterial, params: Dictionary) -> void:
	var id := p.get_instance_id()
	var last: Dictionary = _sent.get(id, {})
	if last.is_empty():
		_sent[id] = last
	for key: StringName in params:
		var v: Variant = params[key]
		if not last.has(key) or last[key] != v:
			m.set_shader_parameter(key, v)
			last[key] = v


func _ring(eid: int, recipe: Dictionary, g: Dictionary, layer: Dictionary, t: float) -> void:
	var role := String(layer.get("role", "kind"))
	var k := _scale_for(g, role)
	if String(layer.get("facing", "")) == "camera" and role == "area":
		k = minf(k, 3.5)
	var cam_facing := String(layer.get("facing", "")) == "camera"
	var r := _vec2(layer, "r", Vector2(0.1, 1.0)) * k
	var big := maxf(maxf(r.x, r.y), 0.05)
	var m := pool.mesh("add")
	m.mesh = assets.quad if cam_facing else assets.ground
	m.material_override = assets.mesh_add(VfxAssets.MODE_RING)
	m.custom_aabb = AABB(Vector3(-0.6, -0.6, -0.6), Vector3(1.2, 1.2, 1.2)) if cam_facing else AABB()
	var pos := _anchor(g, layer, role)
	var drop := bool(layer.get("drop", false))
	var y0 := pos.y
	var y1 := pos.y
	if drop:
		var feet: Vector3 = g["feet_ground"]
		y1 = feet.y + 0.05
	if not cam_facing and not drop:
		pos.y = ground_at(pos) + 0.015
	var basis := Basis.IDENTITY.scaled(Vector3(big * 2.0, big * 2.0, 1.0) if cam_facing else Vector3(big * 2.0, 1.0, big * 2.0))
	m.global_transform = Transform3D(basis, pos)
	var pattern := int(VfxLibrary.RING_PATTERNS.get(String(layer.get("pattern", "plain")), 0))
	var w := float(layer.get("w", 0.08))
	m.set_instance_shader_parameter("fx_color", _col(recipe, layer, 0, "core"))
	m.set_instance_shader_parameter("fx_color2", _col(recipe, layer, 1, "main"))
	m.set_instance_shader_parameter("fx_a", Vector4(r.x / big, _intensity(recipe, layer), w, _rng.randf() * 10.0))
	m.set_instance_shader_parameter("fx_b", Vector4(0.0, float(pattern), 0.0, 1.0 if cam_facing else 0.0))
	var life := float(layer.get("life", 0.5))
	_add_track(eid, VfxTrack.MESH, t, t + life, m, {"anim": "ring", "r0": r.x / big, "r1": r.y / big, "alpha": float(layer.get("alpha", 0.8)),
		"w": w, "persist": pattern >= 2, "drop": drop, "y0": y0, "y1": y1, "intensity": _intensity(recipe, layer), "pattern": pattern, "cam": cam_facing})


func _decal(eid: int, recipe: Dictionary, g: Dictionary, layer: Dictionary, t: float) -> void:
	var role := String(layer.get("role", "ground"))
	var k := _scale_for(g, role)
	var along := int(layer.get("along", 1))
	var radius := float(layer.get("r", 1.0)) * (k if role != "kind" or along <= 1 else 1.0)
	if String(g["geometry"]) in ["point", "beam", "target", "teleport"] and role != "kind":
		radius = float(layer.get("r", 1.0)) * maxf(k, 0.5) * 1.2
	var points: Array[Vector3] = []
	if along > 1:
		var o: Vector3 = g["from"]
		var d: Vector3 = g["dir"]
		var L := float(g["length"])
		radius = float(layer.get("r", 0.6)) * maxf(float(g["width"]), 1.0)
		for i in along:
			points.append(o + d * L * (float(i) + 0.5) / float(along))
	else:
		points.append(_anchor(g, layer, "ground"))
	var pattern := int(VfxLibrary.DECAL_PATTERNS.get(String(layer.get("pattern", "scorch")), 0))
	for p: Vector3 in points:
		var m := pool.mesh("mix")
		m.mesh = assets.ground
		m.material_override = assets.mesh_mix(VfxAssets.MIX_DECAL)
		var pos := Vector3(p.x, ground_at(p) + 0.012, p.z)
		var rot := Basis(UP, _rng.randf() * TAU)
		m.global_transform = Transform3D(rot.scaled(Vector3(radius * 2.0, 1.0, radius * 2.0)), pos)
		m.set_instance_shader_parameter("fx_color", _col(recipe, layer, 0, "dark"))
		m.set_instance_shader_parameter("fx_color2", _col(recipe, layer, 1, "main"))
		m.set_instance_shader_parameter("fx_a", Vector4(0.0, float(layer.get("glow", 1.0)), 0.1, _rng.randf() * 10.0))
		m.set_instance_shader_parameter("fx_b", Vector4(0.0, float(pattern), 0.0, 0.0))
		var life := float(layer.get("life", 3.0))
		_add_track(eid, VfxTrack.MESH, t, t + life, m, {"anim": "decal", "fade": _vec2(layer, "fade", Vector2(0.05, 0.5)), "alpha": float(layer.get("alpha", 1.0))})


func _shell(eid: int, recipe: Dictionary, g: Dictionary, layer: Dictionary, t: float) -> void:
	var role := String(layer.get("role", "kind"))
	var geo := String(layer.get("geo", "sphere"))
	var m := pool.mesh("add")
	m.material_override = assets.mesh_add(VfxAssets.MODE_SHELL)
	m.custom_aabb = AABB()
	var k := _scale_for(g, role)
	var r := _vec2(layer, "r", Vector2(1.0, 1.0))
	var data := {"anim": "shell", "geo": geo, "alpha": float(layer.get("alpha", 0.6)), "bubble": bool(layer.get("bubble", false))}
	var pos := _anchor(g, layer, role)
	match geo:
		"sphere":
			m.mesh = assets.sphere
			var radius := k
			if bool(layer.get("bubble", false)):
				radius = float(g["th"]) * 0.62
				pos = Vector3(g["feet"]) + UP * float(g["th"]) * 0.5
			elif String(g["geometry"]) == "sphere":
				pos = g["center"]
			data["r0"] = r.x * radius
			data["r1"] = r.y * radius
		"cylinder":
			m.mesh = assets.cylinder
			var h := float(g["height"]) if String(g["geometry"]) == "column" else float(layer.get("height", 1.0)) * float(g["th"])
			var base: Vector3 = g["center"] if String(g["geometry"]) == "column" else g["feet_ground"]
			base.y = ground_at(base)
			pos = base + UP * h * 0.5
			data["r0"] = k
			data["r1"] = k
			data["h"] = h
		"cone":
			m.mesh = assets.cone
			var L := float(g["length"])
			var axis: Vector3 = g["axis"]
			var o: Vector3 = g["origin"]
			data["cone"] = true
			data["o"] = o
			data["axis"] = axis
			data["L"] = L
			pos = o + axis * L * 0.5
	m.global_position = pos
	data["pos"] = pos
	var pattern := int(VfxLibrary.SHELL_PATTERNS.get(String(layer.get("pattern", "flow")), 0))
	m.set_instance_shader_parameter("fx_color", _col(recipe, layer, 0, "core"))
	m.set_instance_shader_parameter("fx_color2", _col(recipe, layer, 1, "main"))
	m.set_instance_shader_parameter("fx_a", Vector4(0.0, _intensity(recipe, layer), 0.1, _rng.randf() * 10.0))
	m.set_instance_shader_parameter("fx_b", Vector4(0.0, float(pattern), 0.0, 0.0))
	_shell_transform(m, data, 0.0)
	var life := float(layer.get("life", 0.6))
	_add_track(eid, VfxTrack.MESH, t, t + life, m, data)


func _shell_transform(m: MeshInstance3D, data: Dictionary, x: float) -> void:
	var pos: Vector3 = data["pos"]
	if bool(data.get("cone", false)):
		var axis: Vector3 = data["axis"]
		var L := float(data["L"]) * lerpf(0.55, 1.0, 1.0 - pow(1.0 - x, 3.0))
		var side := axis.cross(UP)
		side = side.normalized() if side.length() > 0.01 else Vector3.RIGHT
		var up2 := side.cross(axis).normalized()
		var o: Vector3 = data["o"]
		m.global_transform = Transform3D(Basis(side * L * 0.5, -axis * L, up2 * L * 0.5), o + axis * L * 0.5)
		return
	var e := 1.0 - pow(1.0 - x, 3.0)
	var r := lerpf(float(data.get("r0", 1.0)), float(data.get("r1", 1.0)), e)
	if String(data["geo"]) == "cylinder":
		m.global_transform = Transform3D(Basis.IDENTITY.scaled(Vector3(r, float(data["h"]), r)), pos)
	else:
		m.global_transform = Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * maxf(r, 0.01)), pos)


func _distort(eid: int, recipe: Dictionary, g: Dictionary, layer: Dictionary, t: float) -> void:
	var role := String(layer.get("role", "kind"))
	var k := _scale_for(g, role) * sqrt(float(layer.get("xscale", 1.0)))
	var mode_name := String(layer.get("mode", "shock"))
	var r := _vec2(layer, "r", Vector2(0.1, 1.0))
	var m := pool.mesh("distort")
	var pos := _anchor(g, layer, role)
	var big := maxf(r.y, r.x) * k
	var mode := int(VfxLibrary.DISTORT_MODES.get(mode_name, 0))
	if mode_name == "shock" and role == "impact" and not (String(g["geometry"]) in ["sphere", "column", "cone", "line"]):
		mode = 1
	var basis := Basis.IDENTITY
	match mode:
		0:
			m.mesh = assets.ground
			pos.y = ground_at(pos) + 0.02
			basis = basis.scaled(Vector3(big * 2.0, 1.0, big * 2.0))
		2:
			m.mesh = assets.quad
			var h := float(layer.get("height", 1.6)) * sqrt(maxf(k, 0.5))
			var ground_p := Vector3(pos.x, ground_at(pos), pos.z)
			pos = ground_p + UP * h * 0.5
			basis = basis.scaled(Vector3(big * 2.0, h, 1.0))
		_:
			m.mesh = assets.quad
			if role in ["area", "linger", "ground"]:
				pos = pos + UP * minf(big * 0.4, 1.5)
			basis = basis.scaled(Vector3(big * 2.0, big * 2.0, 1.0))
	m.custom_aabb = AABB(Vector3(-0.6, -0.6, -0.6), Vector3(1.2, 1.2, 1.2)) if mode != 0 else AABB()
	m.material_override = assets.distort(mode)
	m.global_transform = Transform3D(basis, pos)
	m.set_instance_shader_parameter("fx_color", _col(recipe, {"col": ["main"]}, 0, "main"))
	m.set_instance_shader_parameter("fx_a", Vector4(r.x / maxf(r.y, 0.01), float(layer.get("strength", 0.03)), 0.12, _rng.randf() * 10.0))
	var floor_k := blast_floor() if bool(layer.get("blast", false)) else 0.0
	m.set_instance_shader_parameter("fx_b", Vector4(0.0, floor_k, 0.0, 0.0))
	var life := float(layer.get("life", 0.6))
	_add_track(eid, VfxTrack.MESH, t, t + life, m, {"anim": "distort", "r0": r.x / maxf(r.y, 0.01), "mode": mode, "strength": float(layer.get("strength", 0.03)), "floor": floor_k})


## How much distortion a blast keeps when the Graphics distortion scale is low or reduced motion is on:
## half the tier's own scale (the user's rule for explosions).
func blast_floor() -> float:
	var g := get_node_or_null("/root/Graphics") if is_inside_tree() else null
	var scale := 1.0
	if g != null and g.has_method("feature"):
		var v: Variant = g.call("feature", "distortion_scale")
		if v is float or v is int:
			scale = float(v)
	return 0.5 * scale


## An explosion's shockwave: a camera-facing refraction ring (chromatic leading edge) and a refracting ring
## on the ground, both with a bright rim ring that also carries the look on Low (no refraction there).
func _blast(eid: int, recipe: Dictionary, g: Dictionary, layer: Dictionary, t: float, ti: Dictionary) -> void:
	var xs := float(layer.get("xscale", 1.0))
	var r := _vec2(layer, "r", Vector2(0.05, 1.3))
	var life := float(layer.get("life", 0.5)) * clampf(sqrt(xs), 0.8, 1.25)
	var strength := float(layer.get("strength", 0.07)) * clampf(xs, 0.6, 1.4)
	var area := String(g["geometry"]) in ["sphere", "column", "cone", "line"]
	var role := "area" if area else "impact"
	if bool(ti.get("refraction", false)):
		_distort(eid, recipe, g, {"mode": "shock_cam", "r": [r.x, r.y], "life": life, "strength": strength, "xscale": xs, "role": role, "blast": true}, t)
		_distort(eid, recipe, g, {"mode": "shock", "r": [r.x, r.y * 1.1], "life": life * 1.15, "strength": strength * 0.8, "xscale": xs, "role": "area" if area else "ground", "blast": true}, t)
	var rim := {"layer": "ring", "pattern": "plain", "r": [r.x, r.y * sqrt(xs)], "w": 0.035, "life": life * 1.1, "col": layer.get("col", ["core", "main"]),
		"glow": float(layer.get("glow", 1.3)), "alpha": 0.6, "role": "area" if area else "ground"}
	_ring(eid, recipe, g, rim, t)
	var cam_rim := rim.duplicate()
	cam_rim["facing"] = "camera"
	cam_rim["alpha"] = 0.14 if bool(ti.get("refraction", false)) else 0.4
	cam_rim["w"] = 0.025
	cam_rim["role"] = role
	_ring(eid, recipe, g, cam_rim, t)


func _bolts(eid: int, recipe: Dictionary, g: Dictionary, layer: Dictionary, t: float, ti: Dictionary) -> void:
	var role := String(layer.get("role", "kind"))
	var k := _scale_for(g, role)
	var mode := String(layer.get("mode", "path"))
	var n := library.count_for(layer, current_tier())
	n = maxi(n, 1)
	var branches := int(ti.get("bolt_branches", 2))
	var width := float(layer.get("width", 0.05))
	var life := float(layer.get("life", 0.5))
	var flick := float(layer.get("flicker", 18.0))
	for i in n:
		var a := Vector3.ZERO
		var b := Vector3.ZERO
		match mode:
			"path":
				a = g["origin"]
				if String(g["geometry"]) == "line":
					var far: Vector3 = Vector3(g["from"]) + Vector3(g["dir"]) * float(g["length"])
					b = Vector3(far.x, ground_at(far) + 1.0, far.z)
				else:
					b = g["impact"]
			"sky":
				var c: Vector3 = g["center"] if String(g["geometry"]) in ["sphere", "column", "cone", "line"] else g["feet_ground"]
				var ang := _rng.randf() * TAU
				var rr := sqrt(_rng.randf()) * k * 0.85
				var hit := c + Vector3(cos(ang) * rr, 0.0, sin(ang) * rr)
				hit.y = ground_at(hit)
				b = hit
				a = hit + Vector3(_rng.randf_range(-1.5, 1.5), 7.0 + _rng.randf() * 2.0, _rng.randf_range(-1.5, 1.5))
			_:
				var c2: Vector3 = _anchor(g, layer, role)
				var reach := float(layer.get("len", 0.8)) * maxf(k, 0.5)
				var d1 := Vector3(_rng.randf_range(-1, 1), _rng.randf_range(-0.6, 1.0), _rng.randf_range(-1, 1)).normalized()
				var d2 := (d1 + Vector3(_rng.randf_range(-0.9, 0.9), _rng.randf_range(-0.9, 0.9), _rng.randf_range(-0.9, 0.9))).normalized()
				a = c2 + d1 * reach * 0.2
				b = c2 + d2 * reach
				b.y = maxf(b.y, ground_at(b) + 0.03)
		var m := pool.mesh("ribbon_add")
		m.material_override = assets.mesh_add(VfxAssets.MODE_BOLT)
		m.global_transform = Transform3D.IDENTITY
		m.set_instance_shader_parameter("fx_color", _col(recipe, layer, 1, "main"))
		m.set_instance_shader_parameter("fx_color2", _col(recipe, layer, 0, "core"))
		m.set_instance_shader_parameter("fx_a", Vector4(0.0, _intensity(recipe, layer), flick * 2.0, _rng.randf() * 10.0))
		m.set_instance_shader_parameter("fx_b", Vector4(0.0, 0.0, 0.0, 0.0))
		var start := t + (float(i) * life * 0.35 if mode != "path" else float(i) * 0.04)
		_add_track(eid, VfxTrack.RIBBON, start, start + life, m, {"anim": "bolt", "a": a, "b": b, "w": width * (1.0 if mode != "around" else 0.7),
			"branches": branches if mode != "around" else 1, "jag": 0.16 if mode != "around" else 0.25, "flicker": flick, "next": 0.0, "seed": _rng.randi()})
		if mode == "sky":
			_ring(eid, recipe, g, {"pattern": "plain", "r": [0.05, 0.9], "w": 0.08, "life": 0.35, "col": ["core", "main"], "glow": 1.4, "alpha": 0.9, "role": "kind", "at": "center"}, start)
			var spark := library.motif("sparks")
			if not spark.is_empty():
				var sl := library._layer(spark, "impact")
				_particles(eid, recipe, g, sl, start, 0.5, b + UP * 0.1, 0.6)


func _tendrils(eid: int, recipe: Dictionary, g: Dictionary, layer: Dictionary, t: float) -> void:
	var role := String(layer.get("role", "area"))
	var k := _scale_for(g, role)
	var n := maxi(library.count_for(layer, current_tier()), 1)
	var m := pool.mesh("ribbon_mix")
	m.material_override = assets.mesh_mix(VfxAssets.MIX_TENDRIL)
	m.global_transform = Transform3D.IDENTITY
	m.set_instance_shader_parameter("fx_color", _col(recipe, layer, 0, "dark"))
	m.set_instance_shader_parameter("fx_color2", _col(recipe, layer, 1, "main"))
	m.set_instance_shader_parameter("fx_a", Vector4(0.0, float(layer.get("glow", 1.0)), 0.1, _rng.randf() * 10.0))
	m.set_instance_shader_parameter("fx_b", Vector4(1.0, 0.0, 0.0, 0.0))
	var c := _anchor(g, layer, role)
	c.y = ground_at(c)
	var angles: Array[float] = []
	for i in n:
		angles.append(TAU * (float(i) + _rng.randf() * 0.6) / float(n))
	var life := float(layer.get("life", 1.5))
	_add_track(eid, VfxTrack.RIBBON, t, t + life, m, {"anim": "tendrils", "c": c, "angles": angles, "len": float(layer.get("len", 1.0)) * k,
		"w": float(layer.get("width", 0.15)) * sqrt(maxf(k, 0.3)), "seed": _rng.randf() * 10.0})


func _shafts(eid: int, recipe: Dictionary, g: Dictionary, layer: Dictionary, t: float) -> void:
	var role := String(layer.get("role", "area"))
	var k := _scale_for(g, role)
	var n := maxi(library.count_for(layer, current_tier()), 1)
	var c := _anchor(g, layer, role)
	if role == "impact":
		c = g["feet_ground"] if not (String(g["geometry"]) in ["sphere", "column", "cone", "line"]) else g["center"]
	var life := float(layer.get("life", 1.2))
	for i in n:
		var off := Vector3.ZERO
		var r := float(layer.get("r", 0.5)) * k
		if r > 0.01 and n > 1:
			var ang := TAU * float(i) / float(n) + _rng.randf() * 0.8
			off = Vector3(cos(ang), 0.0, sin(ang)) * r * sqrt(_rng.randf_range(0.15, 1.0))
		var base := c + off
		base.y = ground_at(base)
		var h := float(layer.get("height", 5.0))
		var w := float(layer.get("width", 0.6)) * (sqrt(maxf(k, 0.5)) if role != "kind" else 1.0)
		var m := pool.mesh("add")
		m.mesh = assets.beam
		m.custom_aabb = AABB()
		m.material_override = assets.mesh_add(VfxAssets.MODE_SHAFT)
		var tilt := Basis(Vector3(1, 0, 0), _rng.randf_range(-0.08, 0.08)) * Basis(Vector3(0, 0, 1), _rng.randf_range(-0.08, 0.08))
		m.global_transform = Transform3D(tilt.scaled(Vector3(w, h, w)), base + UP * h * 0.5)
		m.set_instance_shader_parameter("fx_color", _col(recipe, layer, 0, "core"))
		m.set_instance_shader_parameter("fx_color2", _col(recipe, layer, 1, "main"))
		m.set_instance_shader_parameter("fx_a", Vector4(0.0, _intensity(recipe, layer), 0.1, _rng.randf() * 10.0))
		m.set_instance_shader_parameter("fx_b", Vector4(0.0, 0.0, 0.0, 0.0))
		var st := t + float(i) * 0.06
		_add_track(eid, VfxTrack.MESH, st, st + life, m, {"anim": "fade", "alpha": float(layer.get("alpha", 0.5)), "in": 0.2, "out": 0.45})


func _flash(eid: int, recipe: Dictionary, g: Dictionary, layer: Dictionary, t: float, at: Vector3) -> void:
	var role := String(layer.get("role", "kind"))
	var k := _scale_for(g, role)
	var pos := at if at != Vector3.INF else _anchor(g, layer, role)
	if at == Vector3.INF and String(g["geometry"]) == "sphere" and String(layer.get("at", "")).is_empty():
		pos = Vector3(g["center"]) + UP * minf(float(g["size"]) * 0.3, 1.8)
	var radius := float(layer.get("r", 0.5)) * sqrt(maxf(k, 0.3))
	var reduced := reduce_flashes()
	if reduced:
		radius *= 0.75
	var m := pool.mesh("add")
	m.mesh = assets.quad
	m.custom_aabb = AABB(Vector3(-0.6, -0.6, -0.6), Vector3(1.2, 1.2, 1.2))
	m.material_override = assets.mesh_add(VfxAssets.MODE_FLASH)
	m.global_transform = Transform3D(Basis.IDENTITY.scaled(Vector3(radius * 2.0, radius * 2.0, 1.0)), pos)
	m.set_instance_shader_parameter("fx_color", _col(recipe, layer, 0, "core"))
	m.set_instance_shader_parameter("fx_color2", _col(recipe, layer, 1, "main"))
	m.set_instance_shader_parameter("fx_a", Vector4(0.0, _intensity(recipe, layer) * (0.6 if reduced else 1.0), 0.1, _rng.randf() * 6.0))
	m.set_instance_shader_parameter("fx_b", Vector4(0.0, float(layer.get("rays", 0)), 0.0, 0.0))
	var life := float(layer.get("life", 0.2))
	_add_track(eid, VfxTrack.MESH, t, t + life, m, {"anim": "flash", "radius": radius, "pos": pos, "alpha": 0.6 if reduced else 1.0})


## One weapon arc, or a claw rake ("rake": 3 parallel arcs, "gap" apart) or a bite ("jaws": two arcs
## closing from above and below).
func _arc(eid: int, recipe: Dictionary, g: Dictionary, layer: Dictionary, t: float, whiff: bool) -> void:
	var dir: Vector3 = g["dir"]
	var side := dir.cross(UP).normalized()
	var r := float(layer.get("r", 0.85)) * clampf(float(g["th"]) / 1.7, 0.6, 2.0)
	var pos: Vector3 = g["chest"]
	var xaxis := -dir
	if whiff:
		r = 0.7 * clampf(float(g["th"]) / 1.7, 0.6, 2.0)
		var s := 1.0 if _rng.randf() < 0.5 else -1.0
		pos = Vector3(g["chest"]) + side * s * 0.55 - dir * 0.1
		xaxis = side * s
	var tilt := _rng.randf_range(0.35, 0.75) * (1.0 if _rng.randf() < 0.5 else -1.0)
	var normal := UP.rotated(xaxis, tilt)
	var zaxis := xaxis.cross(normal).normalized()
	if _rng.randf() < 0.5:
		zaxis = -zaxis
		normal = -normal
	var jaws := bool(layer.get("jaws", false)) and not whiff
	var n := 2 if jaws else (1 if whiff else maxi(1, int(layer.get("rake", 1))))
	var gap := float(layer.get("gap", 0.12)) * clampf(float(g["th"]) / 1.7, 0.6, 2.0)
	if jaws:
		normal = UP
		zaxis = xaxis.cross(normal).normalized()
	var life := float(layer.get("life", 0.22))
	for i in n:
		var m := pool.mesh("add")
		m.mesh = assets.arc
		m.custom_aabb = AABB()
		m.material_override = assets.mesh_add(VfxAssets.MODE_ARC)
		var nrm := normal
		var zx := zaxis
		var off := (float(i) - float(n - 1) * 0.5) * gap
		var at := pos + normal * off
		if jaws:
			# Upper jaw sweeps down, lower jaw sweeps up: two crescents facing each other.
			var up_jaw := i == 0
			var tilt_j := 1.25 if up_jaw else -1.25
			nrm = UP.rotated(side, tilt_j)
			zx = xaxis.cross(nrm).normalized()
			at = pos + UP * (gap if up_jaw else -gap)
		m.global_transform = Transform3D(Basis(xaxis * r, nrm * r, zx * r), at)
		m.set_instance_shader_parameter("fx_color", _col(recipe, layer, 0, "core"))
		m.set_instance_shader_parameter("fx_color2", _col(recipe, layer, 1, "main"))
		m.set_instance_shader_parameter("fx_a", Vector4(0.0, _intensity(recipe, layer), 0.1, _rng.randf() * 10.0))
		m.set_instance_shader_parameter("fx_b", Vector4(1.0, 0.0, 0.0, 0.0))
		var lag := 0.03 * float(i) if n > 1 and not jaws else 0.0
		_add_track(eid, VfxTrack.MESH, t + lag, t + lag + life * 1.6, m, {"anim": "arc", "alpha": 0.75 if whiff else 1.0, "sweep": 1.0 / 1.6})


func _beam(eid: int, recipe: Dictionary, g: Dictionary, layer: Dictionary, t: float) -> void:
	var a: Vector3 = g["origin"]
	var b: Vector3 = g["impact"]
	if layer.has("a"):
		a = layer["a"]
		b = layer["b"]
	elif bool(layer.get("body", false)):
		a = g["from_chest"]
		b = g["chest"]
	elif String(g["geometry"]) == "line":
		var far: Vector3 = Vector3(g["from"]) + Vector3(g["dir"]) * float(g["length"])
		b = Vector3(far.x, a.y, far.z)
	var width := float(layer.get("width", 0.08))
	if String(g["geometry"]) == "line" and not layer.has("a"):
		width *= maxf(float(g["width"]) / 1.524, 0.5)
	var m := pool.mesh("add")
	m.mesh = assets.beam
	m.custom_aabb = AABB()
	m.material_override = assets.mesh_add(VfxAssets.MODE_BEAM)
	var L := maxf(a.distance_to(b), 0.05)
	m.set_instance_shader_parameter("fx_color", _col(recipe, layer, 1, "main"))
	m.set_instance_shader_parameter("fx_color2", _col(recipe, layer, 0, "core"))
	m.set_instance_shader_parameter("fx_a", Vector4(0.0, _intensity(recipe, layer), L * 0.6, _rng.randf() * 10.0))
	m.set_instance_shader_parameter("fx_b", Vector4(0.0, 0.0, 0.0, 0.0))
	var data := {"anim": "beam", "a": a, "b": b, "w": width, "fast": bool(layer.get("fast", false))}
	_beam_transform(m, data, 0.0)
	var life := float(layer.get("life", 0.5))
	_add_track(eid, VfxTrack.MESH, t, t + life, m, data)


func _beam_transform(m: MeshInstance3D, data: Dictionary, x: float) -> void:
	var a: Vector3 = data["a"]
	var b: Vector3 = data["b"]
	var w := float(data["w"])
	var env := 1.0
	if bool(data.get("fast", false)):
		b = a.lerp(b, clampf(x * 3.0, 0.05, 1.0))
		env = 1.0 - smoothstep(0.5, 1.0, x)
	else:
		env = smoothstep(0.0, 0.08, x) * (1.0 - smoothstep(0.7, 1.0, x) * 0.85)
	var y := b - a
	var L := maxf(y.length(), 0.01)
	var ny := y / L
	var side := ny.cross(UP)
	side = side.normalized() if side.length() > 0.01 else Vector3.RIGHT
	var fwd := side.cross(ny).normalized()
	var ww := maxf(w * env, 0.001)
	m.global_transform = Transform3D(Basis(side * ww, y, fwd * ww), (a + b) * 0.5)


func _dissolve(eid: int, recipe: Dictionary, g: Dictionary, layer: Dictionary, t: float, mode: int, params: Dictionary) -> void:
	var node: Node3D = g["node"]
	if node == null or not is_instance_valid(node):
		return
	var life := float(layer.get("life", 2.0))
	var dis: Dictionary = recipe["dissolve"]
	_add_track(eid, VfxTrack.DISSOLVE, t, t + life, null, {"target": node, "mode": mode, "hold": bool(params.get("hold", false)),
		"edge": dis["edge"], "char": dis["char"], "items": []})


func _screen_flash(eid: int, recipe: Dictionary, layer: Dictionary, t: float) -> void:
	if reduce_flashes() or not bool(tier_info().get("screen_fx", true)) or _dry:
		return
	_add_track(eid, VfxTrack.SCREEN_FLASH, t, t + float(layer.get("life", 0.2)), null, {"alpha": float(layer.get("alpha", 0.2)), "color": _col(recipe, layer, 0, "white")})


func _travel(eid: int, recipe: Dictionary, g: Dictionary, travel: Dictionary, start: float, dur: float, land: Vector3, bend: float, ti: Dictionary) -> void:
	var body := String(travel.get("body", "orb"))
	var a: Vector3 = g["origin"]
	var m := pool.mesh("add" if body == "orb" else "lit")
	m.scale = Vector3.ONE
	var state := {"pos": a, "hist": [], "end": start + dur, "active": false}
	if body == "orb":
		m.mesh = assets.quad
		m.custom_aabb = AABB(Vector3(-0.6, -0.6, -0.6), Vector3(1.2, 1.2, 1.2))
		m.material_override = assets.mesh_add(VfxAssets.MODE_ORB)
		var size := 0.75 * (1.3 if String(recipe["kind"]) == "sphere_burst" else 1.0)
		m.scale = Vector3(size, size, 1.0)
		m.set_instance_shader_parameter("fx_color", VfxLibrary.colour_ref("main", recipe["palette"]))
		m.set_instance_shader_parameter("fx_color2", VfxLibrary.colour_ref("edge", recipe["palette"]))
		m.set_instance_shader_parameter("fx_a", Vector4(0.0, 2.2 * (0.5 + 0.5 * float(recipe["glow"])), 0.1, _rng.randf() * 10.0))
		m.set_instance_shader_parameter("fx_b", Vector4(1.0, 0.0, 0.0, 0.0))
	elif body == "flask" or body == "bomb":
		m.mesh = assets.sphere
		m.custom_aabb = AABB()
		m.material_override = assets.flask_material if body == "flask" else assets.bomb_material
		state["scale"] = 0.07 if body == "flask" else 0.1
	else:
		m.mesh = assets.arrow if body == "arrow" else assets.chunk
		m.custom_aabb = AABB()
		m.material_override = assets.arrow_material
		var s := 1.0 if body == "arrow" else 0.08
		state["scale"] = s
	var side := Vector3(g["dir"]).cross(UP).normalized()
	_add_track(eid, VfxTrack.TRAVEL, start, start + dur, m, {"state": state, "a": a, "b": land, "arc": float(travel.get("arc", 0.05)) * a.distance_to(land),
		"bend": side * bend, "orb": body == "orb", "scale": float(state.get("scale", 1.0))})
	if bool(ti.get("trails", true)) or body == "orb" or String(travel.get("trail", "ribbon")) == "thin":
		var trail := pool.mesh("ribbon_add")
		trail.material_override = assets.mesh_add(VfxAssets.MODE_TRAIL)
		trail.global_transform = Transform3D.IDENTITY
		var thin := String(travel.get("trail", "ribbon")) == "thin"
		trail.set_instance_shader_parameter("fx_color", Color(0.95, 0.93, 0.88) if thin else VfxLibrary.colour_ref("main", recipe["palette"]))
		trail.set_instance_shader_parameter("fx_color2", Color(0.7, 0.7, 0.72) if thin else VfxLibrary.colour_ref("edge", recipe["palette"]))
		trail.set_instance_shader_parameter("fx_a", Vector4(0.0, 0.9 if thin else 1.6 * (0.5 + 0.5 * float(recipe["glow"])), 0.1, _rng.randf() * 10.0))
		trail.set_instance_shader_parameter("fx_b", Vector4(0.6 if thin else 0.9, 0.0, 0.0, 0.0))
		_add_track(eid, VfxTrack.RIBBON, start, start + dur + 0.25, trail, {"anim": "trail", "state": state, "w": 0.04 if thin else 0.3, "keep": 0.26 if thin else 0.36})
	for layer: Dictionary in recipe["travel_layers"]:
		_particles(eid, recipe, g, layer, start, 1.0, a, 1.0, state)
	var light: Dictionary = recipe["light"]
	if bool(light.get("travel", false)) and float(light["energy"]) > 0.0:
		_light(eid, a, start, start + dur, float(light["energy"]) * 0.5, 2.2, light["color"], 0.1, false, state)


func _main_light(eid: int, recipe: Dictionary, g: Dictionary, t_hit: float, ti: Dictionary, hits: Array[Dictionary]) -> void:
	var light: Dictionary = recipe["light"]
	var energy := float(light["energy"])
	if energy <= 0.0 or not bool(ti.get("lights", false)):
		return
	var geo := String(g["geometry"])
	var pos: Vector3 = g["impact"]
	var size := float(g["size"])
	if geo in ["sphere", "column"]:
		pos = Vector3(g["center"]) + UP * clampf(size * 0.25, 0.6, 2.2)
	elif geo in ["cone", "line"]:
		pos = Vector3(g["center"]) + UP * 0.9
	elif geo in ["target", "teleport"]:
		pos = Vector3(g["chest"]) + UP * 0.2
	var range_m := float(light["range"]) * maxf(size, 1.0)
	var dur := float(light["duration"]) * (1.0 + 0.08 * minf(size, 8.0))
	_light(eid, pos, t_hit, t_hit + dur, energy, range_m, light["color"], float(light["flicker"]), bool(recipe["critical"]), {})
	if float(light.get("dark_pulse", 0.0)) > 0.0:
		_light(eid, pos, t_hit + 0.05, t_hit + dur * 1.2, float(light["dark_pulse"]), range_m * 1.1, Color(0.9, 0.9, 1.0), 0.0, false, {}, true)


func _light(eid: int, pos: Vector3, t: float, end: float, energy: float, range_m: float, colour: Color, flicker: float, critical: bool, follow: Dictionary, negative: bool = false) -> void:
	if not bool(tier_info().get("lights", false)):
		return
	var cap := int(tier_info().get("max_lights", 0))
	var queued := 0
	for tr: VfxTrack in _tracks:
		if tr.type == VfxTrack.LIGHT and not tr.done:
			queued += 1
	if queued >= cap and not critical:
		return
	var l := pool.light()
	l.light_color = colour
	l.omni_range = range_m
	l.light_negative = negative
	l.global_position = pos
	l.light_energy = 0.0
	var tr := _add_track(eid, VfxTrack.LIGHT, t, end, l, {"peak": energy, "flicker": flicker, "follow": follow, "negative": negative})
	tr.critical = critical


# ------------------------------------------------------------------------------------------------ track life

func _start(tr: VfxTrack) -> void:
	tr.started = true
	match tr.type:
		VfxTrack.PARTICLES:
			var p := tr.node as GPUParticles3D
			var follow: Dictionary = tr.data.get("follow", {})
			if not follow.is_empty():
				p.global_position = follow["pos"]
			p.visible = true
			p.restart()
			p.emitting = true
		VfxTrack.MESH, VfxTrack.RIBBON, VfxTrack.TRAVEL:
			tr.node.visible = true
			if tr.type == VfxTrack.TRAVEL:
				(tr.data["state"] as Dictionary)["active"] = true
		VfxTrack.LIGHT:
			tr.node.visible = true
		VfxTrack.SOUND:
			_play_sound(String(tr.data["id"]), tr.data["at"])
		VfxTrack.SHAKE:
			add_shake(float(tr.data["amount"]))
		VfxTrack.DISSOLVE:
			_dissolve_begin(tr)
		VfxTrack.SCREEN_FLASH:
			_ensure_flash_rect()
			_flash_rect.visible = true
	if tr.type == VfxTrack.LIGHT:
		_lights_active += 1


func _update(tr: VfxTrack, _delta: float) -> void:
	var x := tr.progress(_time)
	match tr.type:
		VfxTrack.PARTICLES:
			var follow: Dictionary = tr.data.get("follow", {})
			if not follow.is_empty():
				var p := tr.node as GPUParticles3D
				if bool(follow.get("active", false)) and _time < float(follow["end"]):
					p.global_position = follow["pos"]
				elif p.emitting and _time >= float(follow["end"]):
					p.emitting = false
		VfxTrack.MESH:
			_update_mesh(tr, x)
		VfxTrack.RIBBON:
			_update_ribbon(tr, x)
		VfxTrack.TRAVEL:
			_update_travel(tr, x)
		VfxTrack.LIGHT:
			_update_light(tr, x)
		VfxTrack.DISSOLVE:
			_dissolve_update(tr, x)
		VfxTrack.SCREEN_FLASH:
			if _flash_rect != null:
				var c: Color = tr.data["color"]
				c.a = float(tr.data["alpha"]) * pow(1.0 - x, 2.0)
				_flash_rect.color = c


func _finish(tr: VfxTrack) -> void:
	tr.done = true
	match tr.type:
		VfxTrack.PARTICLES:
			pool.release_particles(tr.node as GPUParticles3D)
		VfxTrack.MESH, VfxTrack.RIBBON, VfxTrack.TRAVEL:
			if tr.type == VfxTrack.TRAVEL:
				(tr.data["state"] as Dictionary)["active"] = false
				tr.node.scale = Vector3.ONE
			pool.release_mesh(tr.node as MeshInstance3D)
		VfxTrack.LIGHT:
			pool.release_light(tr.node as OmniLight3D)
			_lights_active = maxi(_lights_active - 1, 0)
		VfxTrack.DISSOLVE:
			_dissolve_end(tr)
		VfxTrack.SCREEN_FLASH:
			if _flash_rect != null:
				_flash_rect.visible = false
	tr.node = null


## A track that never started (stop_all): its node goes straight back.
func _discard(tr: VfxTrack) -> void:
	tr.done = true
	match tr.type:
		VfxTrack.PARTICLES:
			pool.release_particles(tr.node as GPUParticles3D)
		VfxTrack.MESH, VfxTrack.RIBBON, VfxTrack.TRAVEL:
			pool.release_mesh(tr.node as MeshInstance3D)
		VfxTrack.LIGHT:
			pool.release_light(tr.node as OmniLight3D)
	tr.node = null


func _update_mesh(tr: VfxTrack, x: float) -> void:
	var m := tr.node as MeshInstance3D
	var d := tr.data
	match String(d.get("anim", "")):
		"ring":
			var e := 1.0 - pow(1.0 - x, 2.4)
			var rr := lerpf(float(d["r0"]), float(d["r1"]), e)
			var a := float(d["alpha"])
			if bool(d["persist"]):
				a *= smoothstep(0.0, 0.15, x) * (1.0 - smoothstep(0.65, 1.0, x))
			else:
				a *= smoothstep(0.0, 0.06, x) * pow(1.0 - x, 1.3)
			var w := float(d["w"]) * (1.0 + x * 0.6)
			m.set_instance_shader_parameter("fx_a", Vector4(rr, float(d["intensity"]), w, 0.0))
			m.set_instance_shader_parameter("fx_b", Vector4(a, float(d["pattern"]), 0.0, 1.0 if bool(d["cam"]) else 0.0))
			if bool(d["drop"]):
				var p := m.global_position
				p.y = lerpf(float(d["y0"]), float(d["y1"]), smoothstep(0.0, 0.8, x))
				m.global_position = p
		"decal":
			var f: Vector2 = d["fade"]
			var a := float(d["alpha"]) * smoothstep(0.0, maxf(f.x, 0.001), x) * (1.0 - smoothstep(1.0 - f.y, 1.0, x))
			var cur: Variant = m.get_instance_shader_parameter("fx_a")
			var fa: Vector4 = cur if cur is Vector4 else Vector4(0, 1, 0.1, 0)
			fa.x = x
			m.set_instance_shader_parameter("fx_a", fa)
			var fb: Variant = m.get_instance_shader_parameter("fx_b")
			var b4: Vector4 = fb if fb is Vector4 else Vector4.ZERO
			b4.x = a
			m.set_instance_shader_parameter("fx_b", b4)
		"shell":
			_shell_transform(m, d, x)
			var a := float(d["alpha"])
			var dis := 0.0
			if bool(d.get("bubble", false)):
				a *= smoothstep(0.0, 0.08, x)
				dis = (1.0 - smoothstep(0.0, 0.14, x)) * 0.9 + smoothstep(0.62, 1.0, x)
			else:
				a *= smoothstep(0.0, 0.05, x) * pow(1.0 - x, 0.9)
				dis = smoothstep(0.45, 1.0, x) * 0.85
			var fb: Variant = m.get_instance_shader_parameter("fx_b")
			var b4: Vector4 = fb if fb is Vector4 else Vector4.ZERO
			b4.x = a
			b4.z = dis
			m.set_instance_shader_parameter("fx_b", b4)
		"distort":
			var e := 1.0 - pow(1.0 - x, 2.2)
			var cur: Variant = m.get_instance_shader_parameter("fx_a")
			var fa: Vector4 = cur if cur is Vector4 else Vector4.ZERO
			fa.x = lerpf(float(d["r0"]), 0.95, e)
			m.set_instance_shader_parameter("fx_a", fa)
			var a := smoothstep(0.0, 0.08, x) * (1.0 - smoothstep(0.55, 1.0, x))
			if int(d["mode"]) == 2:
				a = smoothstep(0.0, 0.15, x) * (1.0 - smoothstep(0.6, 1.0, x))
			m.set_instance_shader_parameter("fx_b", Vector4(a, float(d.get("floor", 0.0)), 0.0, 0.0))
		"flash":
			var r := float(d["radius"]) * lerpf(0.55, 1.15, 1.0 - pow(1.0 - x, 3.0))
			m.global_transform = Transform3D(Basis.IDENTITY.scaled(Vector3(r * 2.0, r * 2.0, 1.0)), d["pos"])
			var a := float(d["alpha"]) * smoothstep(0.0, 0.12, x) * pow(1.0 - x, 1.6)
			var fb: Variant = m.get_instance_shader_parameter("fx_b")
			var b4: Vector4 = fb if fb is Vector4 else Vector4.ZERO
			b4.x = a
			m.set_instance_shader_parameter("fx_b", b4)
		"arc":
			var sw := float(d["sweep"])
			var prog := clampf(x / sw, 0.0, 1.0)
			var a := float(d["alpha"]) * (1.0 - smoothstep(sw, 1.0, x))
			var cur: Variant = m.get_instance_shader_parameter("fx_a")
			var fa: Vector4 = cur if cur is Vector4 else Vector4.ZERO
			fa.x = prog
			m.set_instance_shader_parameter("fx_a", fa)
			m.set_instance_shader_parameter("fx_b", Vector4(a, 0.0, 0.0, 0.0))
		"beam":
			_beam_transform(m, d, x)
			m.set_instance_shader_parameter("fx_b", Vector4(1.0 - smoothstep(0.75, 1.0, x), 0.0, 0.0, 0.0))
		"fade":
			var a := float(d["alpha"]) * smoothstep(0.0, float(d["in"]), x) * (1.0 - smoothstep(1.0 - float(d["out"]), 1.0, x))
			m.set_instance_shader_parameter("fx_b", Vector4(a, 0.0, 0.0, 0.0))


func _update_ribbon(tr: VfxTrack, x: float) -> void:
	var m := tr.node as MeshInstance3D
	var im := m.mesh as ImmediateMesh
	if im == null:
		return
	var d := tr.data
	var cam := _cam_pos()
	match String(d.get("anim", "")):
		"bolt":
			var reduced := reduce_flashes()
			var interval := 1.0 / maxf(float(d["flicker"]) * (0.3 if reduced else 1.0), 1.0)
			if _time >= float(d["next"]):
				d["next"] = _time + interval
				var rng := RandomNumberGenerator.new()
				rng.seed = int(d["seed"]) + int(_time * 1000.0)
				var lines := VfxBolt.channel(rng, d["a"], d["b"], float(d["jag"]), int(d["branches"]))
				VfxBolt.ribbons(im, lines, cam, float(d["w"]) * 4.0, 0.3)
			var a := (1.0 - smoothstep(0.6, 1.0, x))
			if not reduced:
				a *= 0.55 + 0.45 * float(int(_time * 37.0) % 3 != 0)
			m.set_instance_shader_parameter("fx_b", Vector4(a, 0.0, 0.0, 0.0))
		"trail":
			var st: Dictionary = d["state"]
			var hist: Array = st["hist"]
			if bool(st.get("active", false)):
				hist.push_front({"p": st["pos"], "t": _time})
			var keep := float(d["keep"])
			while hist.size() > 2 and _time - float((hist[hist.size() - 1] as Dictionary)["t"]) > keep:
				hist.pop_back()
			if not bool(st.get("active", false)) and _time > float(st["end"]):
				while hist.size() > 0 and _time - float((hist[hist.size() - 1] as Dictionary)["t"]) > keep * maxf(0.0, 1.0 - (_time - float(st["end"])) / 0.25):
					hist.pop_back()
			var pts := PackedVector3Array()
			for h: Variant in hist:
				pts.append((h as Dictionary)["p"])
			VfxBolt.ribbons(im, [{"pts": pts, "w": 1.0}], cam, float(d["w"]), 0.6)
		"tendrils":
			var grow := smoothstep(0.0, 0.35, x)
			var shrink := 1.0 - smoothstep(0.7, 1.0, x)
			var lines: Array = []
			var c: Vector3 = d["c"]
			var L := float(d["len"]) * grow * (0.6 + 0.4 * shrink)
			var seed := float(d["seed"])
			for i in (d["angles"] as Array).size():
				var a0 := float((d["angles"] as Array)[i])
				var pts := PackedVector3Array()
				for s in 14:
					var u := float(s) / 13.0
					var wob := sin(u * 4.0 + _time * 3.0 + float(i) * 1.7 + seed) * 0.45 * u
					var ang := a0 + wob
					var p := c + Vector3(cos(ang), 0.0, sin(ang)) * u * L
					p.y = ground_at(p) + 0.08 + sin(u * PI) * 0.45 * L * 0.25 + u * 0.15
					pts.append(p)
				lines.append({"pts": pts, "w": 1.0})
			VfxBolt.ribbons(im, lines, cam, float(d["w"]), 0.85)
			m.set_instance_shader_parameter("fx_b", Vector4(shrink, 0.0, 0.0, 0.0))


func _update_travel(tr: VfxTrack, x: float) -> void:
	var d := tr.data
	var a: Vector3 = d["a"]
	var b: Vector3 = d["b"]
	var bend: Vector3 = d["bend"]
	var s := x
	var lift := float(d["arc"]) * 4.0 * s * (1.0 - s)
	var p := a.lerp(b, s) + UP * lift + bend * 4.0 * s * (1.0 - s)
	var st: Dictionary = d["state"]
	st["pos"] = p
	tr.node.global_position = p
	if not bool(d["orb"]):
		var s2 := minf(s + 0.02, 1.0)
		var ahead := a.lerp(b, s2) + UP * float(d["arc"]) * 4.0 * s2 * (1.0 - s2) + bend * 4.0 * s2 * (1.0 - s2)
		if ahead.distance_to(p) > 0.0001:
			var fwd := (ahead - p).normalized()
			var up2 := UP if absf(fwd.dot(UP)) < 0.98 else Vector3.RIGHT
			tr.node.global_transform = Transform3D(Basis.looking_at(fwd, up2).scaled(Vector3.ONE * float(d["scale"])), p)


func _update_light(tr: VfxTrack, x: float) -> void:
	var l := tr.node as OmniLight3D
	var d := tr.data
	var follow: Dictionary = d.get("follow", {})
	if not follow.is_empty():
		l.global_position = follow["pos"]
	var env := smoothstep(0.0, 0.05, x) * pow(1.0 - x, 1.5)
	if not follow.is_empty():
		env = smoothstep(0.0, 0.2, x)
	var flick := float(d["flicker"])
	var reduced := reduce_flashes()
	var scale := float(library.data.get("flash_limits", {}).get("reduced_light_scale", 0.35)) if reduced else 1.0
	var f := 1.0
	if flick >= 0.99 and not reduced:
		f = _rng.randf_range(0.7, 1.6) if _rng.randf() < 0.6 else 0.15
	elif flick > 0.0:
		f = 1.0 + flick * (sin(_time * 23.0) * 0.5 + sin(_time * 37.0 + 1.3) * 0.5) * (0.2 if reduced else 1.0)
	l.light_energy = maxf(float(d["peak"]) * env * f * scale, 0.0)


func _play_sound(id: String, at: Vector3) -> void:
	if not sounds_enabled or not is_inside_tree():
		return
	var audio := get_node_or_null("/root/Audio")
	if audio == null or not audio.has_method("play"):
		return
	audio.call("play", id, at)


# ------------------------------------------------------------------------------------------------ dissolve

func _dissolve_begin(tr: VfxTrack) -> void:
	var node: Node3D = tr.data["target"]
	if node == null or not is_instance_valid(node):
		return
	var items: Array = []
	var ymin := node.global_position.y
	var ymax := ymin + _height_of(node, {})
	for gi: GeometryInstance3D in _meshes_of(node):
		var key := gi.get_instance_id()
		if not _dissolving.has(key):
			_dissolving[key] = {"t": gi.transparency if not _held.has(key) else float(_held[key]), "o": gi.material_overlay, "n": 0}
		var rec: Dictionary = _dissolving[key]
		rec["n"] = int(rec["n"]) + 1
		items.append({"t": float(rec["t"]), "o": rec["o"], "key": key})
		if int(tr.data["mode"]) != 2:
			gi.material_overlay = assets.dissolve
			gi.set_instance_shader_parameter("fx_dissolve", Vector4(0.0, ymin, ymax, 1.0 if int(tr.data["mode"]) == 1 else 0.0))
			gi.set_instance_shader_parameter("fx_edge", tr.data["edge"])
			gi.set_instance_shader_parameter("fx_char", tr.data["char"])
	tr.data["items"] = items
	tr.data["ymin"] = ymin
	tr.data["ymax"] = ymax


func _dissolve_update(tr: VfxTrack, x: float) -> void:
	var mode := int(tr.data["mode"])
	for it: Variant in tr.data["items"]:
		var gi := instance_from_id(int((it as Dictionary)["key"])) as GeometryInstance3D
		if gi == null or not is_instance_valid(gi):
			continue
		var base := float((it as Dictionary)["t"])
		match mode:
			0:
				gi.set_instance_shader_parameter("fx_dissolve", Vector4(x, float(tr.data["ymin"]), float(tr.data["ymax"]), 0.0))
				gi.transparency = maxf(base, smoothstep(0.55, 1.0, x))
			1:
				gi.set_instance_shader_parameter("fx_dissolve", Vector4(x, float(tr.data["ymin"]), float(tr.data["ymax"]), 1.0))
				gi.transparency = maxf(base, 1.0 - smoothstep(0.0, 0.6, x))
			_:
				var v := smoothstep(0.0, 0.35, x) * (1.0 - smoothstep(0.5, 0.9, x))
				gi.transparency = maxf(base, v)


func _dissolve_end(tr: VfxTrack) -> void:
	var hold := bool(tr.data.get("hold", false)) and int(tr.data["mode"]) == 0
	for it: Variant in tr.data["items"]:
		var key := int((it as Dictionary)["key"])
		var rec: Dictionary = _dissolving.get(key, {})
		var last := true
		if not rec.is_empty():
			rec["n"] = int(rec["n"]) - 1
			last = int(rec["n"]) <= 0
			if last:
				_dissolving.erase(key)
		var gi := instance_from_id(key) as GeometryInstance3D
		if gi == null or not is_instance_valid(gi):
			continue
		if hold:
			_held[key] = float((it as Dictionary)["t"])
		if not last:
			continue  # another dissolve on this mesh is still running; it restores at its end
		gi.material_overlay = (it as Dictionary)["o"] as Material
		gi.transparency = 1.0 if _held.has(key) else float((it as Dictionary)["t"])
	tr.data["items"] = []


# ------------------------------------------------------------------------------------------------ shake, flash

## Adds screen shake (0..1+). Does nothing with reduced motion on.
func add_shake(amount: float) -> void:
	if reduce_motion() or amount <= 0.0 or _dry:
		return
	_shake = clampf(_shake + amount, 0.0, 1.5)


func _update_shake(delta: float) -> void:
	if _shake <= 0.001:
		if _shake_cam != null:
			_restore_shake()
		_shake = 0.0
		return
	var cam := _camera()
	if cam == null:
		_shake = maxf(0.0, _shake - delta * 3.0)
		return
	if _shake_cam != cam:
		_restore_shake()
		_shake_cam = cam
		_shake_base = Vector2(cam.h_offset, cam.v_offset)
	_shake_t += delta
	var sd: Dictionary = library.data.get("shake", {})
	var amp := float(sd.get("max_offset_m", 0.09)) * _shake * _shake
	var f := float(sd.get("frequency", 24.0))
	cam.h_offset = _shake_base.x + amp * (sin(_shake_t * f) * 0.6 + sin(_shake_t * f * 2.3 + 1.7) * 0.4)
	cam.v_offset = _shake_base.y + amp * (sin(_shake_t * f * 1.31 + 0.5) * 0.6 + sin(_shake_t * f * 2.7 + 2.1) * 0.4)
	_shake = maxf(0.0, _shake - float(sd.get("decay", 5.0)) * delta * (0.3 + _shake))


func _restore_shake() -> void:
	if _shake_cam != null and is_instance_valid(_shake_cam):
		_shake_cam.h_offset = _shake_base.x
		_shake_cam.v_offset = _shake_base.y
	_shake_cam = null


func _ensure_flash_rect() -> void:
	if _flash_rect != null:
		return
	_flash_layer = CanvasLayer.new()
	_flash_layer.layer = 90
	add_child(_flash_layer)
	_flash_rect = ColorRect.new()
	_flash_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_flash_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	var mat := CanvasItemMaterial.new()
	mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	_flash_rect.material = mat
	_flash_rect.color = Color(1, 1, 1, 0)
	_flash_rect.visible = false
	_flash_layer.add_child(_flash_rect)


# ------------------------------------------------------------------------------------------------ combat events

func _flush_combat_fx() -> void:
	_flush_queued = false
	var groups: Dictionary = {}
	var order: Array[String] = []
	for f: Dictionary in _pending_fx:
		var key := "%s|%s" % [f["kind"], f["damage_type"]]
		if not groups.has(key):
			groups[key] = {"kind": f["kind"], "damage_type": f["damage_type"], "amount": f["amount"], "targets": []}
			order.append(key)
		var g: Dictionary = groups[key]
		if not (g["targets"] as Array).has(f["target"]):
			(g["targets"] as Array).append(f["target"])
	var raw := _pending_fx.duplicate()
	_pending_fx.clear()
	for key: String in order:
		var fx: Dictionary = groups[key]
		var line := _latest_log_fx(String(fx["kind"]), fx["targets"])
		for k: String in ["attacker", "vfx", "origin", "point", "radius_ft", "length_ft", "width_ft", "natural", "condition", "weapon", "colour", "id",
				"spell", "action", "action_id", "label", "item", "ranged"]:
			if line.has(k) and not fx.has(k):
				fx[k] = line[k]
		if not fx.has("attacker") and line.has("actor"):
			fx["attacker"] = line["actor"]
		var was := last_impact_s
		last_impact_s = -1.0
		play_from_event(fx)
		var delay := last_impact_s if last_impact_s >= 0.0 and effects_on() else 0.0
		if last_impact_s < 0.0:
			last_impact_s = was
		var each: Array[Dictionary] = []
		for f: Dictionary in raw:
			if "%s|%s" % [f["kind"], f["damage_type"]] == key:
				each.append(f)
		_numbers_for(String(fx["kind"]), String(fx["damage_type"]), each, fx, line, delay)


## Floating combat text for one gathered combat_fx group, per target: the signal's amount and type, and from
## the battle log's public line (when the table state is at hand) the damage parts and their RESISTED /
## IMMUNE / VULNERABLE notes, each target's share of a save, and conditions as they land. Fields Battle may add
## to the fx take over: crit, resisted, immune, vulnerable (bool), absorbed (temp HP soaked), amounts {id: n}.
func _numbers_for(kind: String, dtype: String, each: Array[Dictionary], fx: Dictionary, line: Dictionary, delay: float) -> void:
	if not combat_numbers:
		return
	_ensure_numbers()
	numbers.plain = not effects_on()
	var text := String(line.get("_text", ""))
	var amounts: Dictionary = line.get("amounts", {}) if line.get("amounts", {}) is Dictionary else {}
	var state := _table_state() if kind == "save" else {}
	var names_seen: Dictionary = {}
	for f: Dictionary in each:
		var tid := String(f["target"])
		var r := _resolve_target(tid)
		if r.is_empty():
			continue
		var tgt: Variant = r["node"] if r.get("node") != null else r["pos"]
		var amount := int(amounts.get(tid, f["amount"]))
		match kind:
			"hit", "crit":
				var opts := {"crit": kind == "crit" or bool(line.get("crit", false)), "absorbed": int(line.get("absorbed", line.get("temp_absorbed", 0))),
					"resisted": bool(line.get("resisted", false)), "immune": bool(line.get("immune", false)), "vulnerable": bool(line.get("vulnerable", false))}
				var parts := VfxCombatText.parse_parts(text)
				var sum := 0
				for pt: Dictionary in parts:
					sum += int(pt["amount"])
				if not parts.is_empty() and (sum == amount or amount == 0):
					opts["parts"] = parts
				numbers.damage(tgt, amount, dtype, opts, delay)
			"miss":
				numbers.miss(tgt, delay)
			"heal":
				numbers.heal(tgt, amount, delay)
			"save":
				var seg := ""
				if not text.is_empty() and not state.is_empty():
					var nm := String(CombatState.combatant(state, tid).get("name", ""))
					if not nm.is_empty():
						seg = VfxCombatText.save_segment(text, nm, int(names_seen.get(nm, 0)))
						names_seen[nm] = int(names_seen.get(nm, 0)) + 1
				var parts := VfxCombatText.parse_parts(seg)
				if not parts.is_empty():
					numbers.damage(tgt, amount, dtype, {"parts": parts}, delay)
				elif amount > 0 and not dtype.is_empty():
					numbers.damage(tgt, amount, dtype, {}, delay)
				var cond := _condition_in_text(seg) if not seg.is_empty() else ""
				if not cond.is_empty() and not seg.contains("succeeds") and not seg.contains("success"):
					numbers.condition(tgt, cond, delay + 0.1)
				elif parts.is_empty() and (seg.contains("succeeds") or seg.contains(": success")):
					numbers.saved(tgt, delay)
			"condition":
				numbers.condition(tgt, String(fx.get("condition", line.get("condition", dtype))), delay)
			"concentration_lost":
				numbers.tag(tgt, "Concentration lost", VfxCombatText.COLOURS["psychic"], delay)


## Floating combat text by hand (a trap, the DM's own damage): kind "damage" | "crit" | "heal" | "miss" |
## "condition" | "saved"; target: a combatant / token id, Node3D or Vector3. opts: as VfxCombatText.damage.
func show_number(kind: String, target: Variant, amount: int = 0, damage_type: String = "", opts: Dictionary = {}) -> void:
	_ensure_numbers()
	numbers.plain = not effects_on()
	var r := _resolve_target(target)
	if r.is_empty():
		return
	var tgt: Variant = r["node"] if r.get("node") != null else r["pos"]
	match kind:
		"damage", "crit":
			var o := opts.duplicate()
			o["crit"] = kind == "crit" or bool(opts.get("crit", false))
			numbers.damage(tgt, amount, damage_type, o)
		"heal":
			numbers.heal(tgt, amount)
		"miss":
			numbers.miss(tgt)
		"saved":
			numbers.saved(tgt)
		"condition":
			numbers.condition(tgt, damage_type)


## The newest battle-log entry whose fx matches (for the attacker and any spell data the signal leaves out).
func _latest_log_fx(kind: String, targets: Array) -> Dictionary:
	var state := _table_state()
	if state.is_empty():
		return {}
	var log: Array = CombatState.log_entries(state)
	for i in range(log.size() - 1, maxi(log.size() - 12, -1), -1):
		var e: Variant = log[i]
		if not (e is Dictionary):
			continue
		var fx: Variant = (e as Dictionary).get("fx")
		if not (fx is Dictionary) or String((fx as Dictionary).get("kind", "")) != kind:
			continue
		var out: Dictionary = (fx as Dictionary).duplicate()
		out["_text"] = String((e as Dictionary).get("text", ""))
		if (e as Dictionary).has("actor"):
			out["actor"] = (e as Dictionary)["actor"]
		if not out.has("label") and not out.has("spell") and not out.has("action"):
			var named := label_of_text(String((e as Dictionary).get("text", "")), String((e as Dictionary).get("kind", "")))
			if not named.is_empty():
				out["label"] = named
		if kind == "save" and not out.has("condition"):
			var cond := _condition_in_text(String((e as Dictionary).get("text", "")))
			if not cond.is_empty():
				out["condition"] = cond
		var t := String(out.get("target", ""))
		var ts: Variant = out.get("targets", [])
		if targets.has(t) or (ts is Array and not (ts as Array).is_empty() and targets.has((ts as Array)[0])):
			return out
	return {}


func _table_state() -> Dictionary:
	if table_view == null or not is_instance_valid(table_view) or not table_view.has_method("state"):
		return {}
	var s: Variant = table_view.call("state")
	return s if s is Dictionary else {}


## A combatant / token id -> {"pos": Vector3 (on the board), "node": Node3D or null}. {} when unknown.
func _resolve_target(id: Variant) -> Dictionary:
	if id is Vector3:
		return {"pos": id, "node": null}
	if id is Node3D:
		return {"pos": (id as Node3D).global_position, "node": id}
	var sid := String(id)
	if sid.is_empty():
		return {}
	if resolver.is_valid():
		var r: Variant = resolver.call(sid)
		if r is Node3D and is_instance_valid(r):
			return {"pos": (r as Node3D).global_position, "node": r}
		if r is Vector3:
			return {"pos": r, "node": null}
	var node := _token_node(sid)
	if node != null:
		return {"pos": node.global_position, "node": node}
	return {}


func _token_node(id: String) -> Node3D:
	if table_view == null or not is_instance_valid(table_view):
		return null
	var tokens: Variant = table_view.get("tokens")
	if not (tokens is Dictionary):
		return null
	var toks: Dictionary = tokens
	if toks.has(id):
		return toks[id] as Node3D
	var state := _table_state()
	if state.is_empty():
		return _token_of_owner(toks, id)
	var c := CombatState.combatant(state, id)
	if c.is_empty():
		return _token_of_owner(toks, id)
	var ref := CombatState.token_ref(c)
	var tid := String(ref.get("id", ""))
	if not tid.is_empty() and toks.has(tid):
		return toks[tid] as Node3D
	var character := String(c.get("character", ""))
	var owner_id := String(c.get("owner", ""))
	for v: Variant in toks.values():
		var n := v as Node3D
		if n == null or not is_instance_valid(n):
			continue
		var tok: Variant = n.get("tok")
		if not (tok is Dictionary):
			continue
		var td: Dictionary = tok
		if not character.is_empty() and (String(td.get("hero", "")) == character or String(td.get("character", "")) == character):
			return n
		if String(c.get("kind", "")) == "pc" and not owner_id.is_empty() and String(td.get("owner", "")) == owner_id:
			return n
	return null


## A lobby actor's (a player's) token: the hero they own, else any token they own. null when none.
func _token_of_owner(toks: Dictionary, actor: String) -> Node3D:
	var any: Node3D = null
	for v: Variant in toks.values():
		var n := v as Node3D
		if n == null or not is_instance_valid(n):
			continue
		var tok: Variant = n.get("tok")
		if not (tok is Dictionary) or String((tok as Dictionary).get("owner", "")) != actor:
			continue
		if not String((tok as Dictionary).get("hero", (tok as Dictionary).get("character", ""))).is_empty():
			return n
		if any == null:
			any = n
	return any


func _resolve_point(v: Variant) -> Vector3:
	if v is Vector3:
		return v
	if v is Array and (v as Array).size() >= 3:
		var a: Array = v
		return Vector3(float(a[0]), float(a[1]), float(a[2]))
	if v is String and not String(v).is_empty():
		var r := _resolve_target(v)
		if not r.is_empty():
			return r["pos"]
	if v is Node3D:
		return (v as Node3D).global_position
	return Vector3.INF


func _point_of(v: Variant) -> Vector3:
	if v is Node3D and is_instance_valid(v):
		return (v as Node3D).global_position
	if v is Vector3:
		return v
	return _resolve_point(v)


func _with_target(params: Dictionary, t: Dictionary) -> Dictionary:
	var p := params.duplicate()
	if t.get("node") != null:
		p["target_node"] = t["node"]
	return p


## Melee or ranged, and which ranged look, from the distance and the damage type.
func _attack_kind(dtype: String, origin: Vector3, t: Dictionary, fx: Dictionary) -> String:
	var ranged := bool(fx.get("ranged", false))
	if origin != Vector3.INF and not fx.has("ranged"):
		var tp: Vector3 = t["pos"]
		ranged = Vector2(origin.x - tp.x, origin.z - tp.z).length() > RANGED_M
	if not ranged:
		return "melee_hit"
	if VfxLibrary.PHYSICAL.has(dtype) or dtype.is_empty():
		return "projectile"
	return "spell_bolt"


func _play_kind_for(kind: String, dtype: String, origin: Vector3, point: Vector3, targets: Array[Dictionary], params: Dictionary) -> void:
	if AREA_KINDS.has(kind):
		var c := point
		if c == Vector3.INF:
			c = Vector3.ZERO
			for t: Dictionary in targets:
				c += Vector3(t["pos"])
			c = c / float(maxi(targets.size(), 1)) if not targets.is_empty() else (origin if origin != Vector3.INF else Vector3.ZERO)
		var p := params.duplicate()
		var nodes: Array = []
		for t: Dictionary in targets:
			nodes.append(t["node"] if t.get("node") != null else t["pos"])
		p["targets"] = nodes
		if kind == "sphere_burst" and not p.has("radius_ft"):
			var far := 0.0
			for t: Dictionary in targets:
				var tp: Vector3 = t["pos"]
				far = maxf(far, Vector2(tp.x - c.x, tp.z - c.z).length())
			p["radius_ft"] = clampf((far + 0.8) / TableGrid.FEET_TO_M, 10.0, 40.0)
		play(StringName(kind), StringName(dtype), origin if origin != Vector3.INF else c, c, p)
		return
	for t: Dictionary in targets:
		var src: Vector3 = origin if origin != Vector3.INF else Vector3(t["pos"])
		play(StringName(kind), StringName(dtype), src, t["pos"], _with_target(params, t))
		params.erase("id")
	if targets.is_empty() and point != Vector3.INF:
		play(StringName(kind), StringName(dtype), origin if origin != Vector3.INF else point, point, params)


## The action named in a battle-log line: "A hits B with Longsword: 17 vs AC 15, ..." -> "Longsword";
## "Burning Hands: DC 13 Dexterity save. ..." -> "Burning Hands". "" when the line names none.
static func label_of_text(text: String, log_kind: String = "") -> String:
	if text.is_empty():
		return ""
	if log_kind == "save" or text.contains(": DC "):
		var i := text.find(": DC ")
		if i > 0:
			return text.substr(0, i).strip_edges()
	for verb: String in [" lands a critical hit on ", " hits ", " misses "]:
		var v := text.find(verb)
		if v < 0:
			continue
		var w := text.find(" with ", v + verb.length())
		if w < 0:
			return ""
		var rest := text.substr(w + 6)
		var cut := rest.length()
		for stop: String in [":", " (", "."]:
			var c := rest.find(stop)
			if c >= 0 and c < cut:
				cut = c
		return rest.substr(0, cut).strip_edges()
	return ""


## Plays a battle event through a named action's look. False when the look doesn't fit the event (the
## caller then uses the plain rules).
func _play_look(look: Dictionary, bkind: String, dtype: String, origin: Vector3, point: Vector3, targets: Array[Dictionary], params: Dictionary, fx: Dictionary) -> bool:
	var kind := String(look["kind"])
	var ldt := String(look.get("damage_type", ""))
	var dt := dtype if not dtype.is_empty() else ldt
	var p := _look_params(look, params)
	if bkind in ["hit", "crit", "miss"]:
		if not HIT_KINDS.has(kind):
			return false
		for t: Dictionary in targets:
			var tp := _with_target(p, t)
			var k := kind
			if look.has("ranged") and not bool(look["ranged"]):
				k = "melee_hit"
			elif look.has("weapon") and not look.has("ranged"):
				k = _attack_kind(dt, origin, t, fx)  # a thrown melee weapon: the distance decides
				if k == "melee_hit":
					tp["weapon"] = look["weapon"]
			elif bool(look.get("ranged", false)) and k == "melee_hit":
				k = "projectile" if VfxLibrary.PHYSICAL.has(dt) else "spell_bolt"
			var src: Vector3 = origin if origin != Vector3.INF else Vector3(t["pos"])
			if bkind == "miss":
				if k == "melee_hit":
					play(&"miss_whiff", StringName(dt), src, t["pos"], tp)
				else:
					tp["miss"] = true
					play(StringName(k), StringName(dt), src, t["pos"], tp)
			else:
				tp["crit"] = bkind == "crit"
				play(StringName(k), StringName(dt), src, t["pos"], tp)
			p.erase("id")
		return true
	if bkind == "heal" and kind != "heal":
		return false
	if bkind == "save" and kind in ["melee_hit", "projectile", "miss_whiff"]:
		return false  # a weapon's rider save (a ghoul's paralysis, a wolf's knock-down): the plain rules show the condition
	if bkind in ["save", "heal", "condition", ""] or library.has_kind(bkind):
		var c := point
		if c == Vector3.INF and not targets.is_empty():
			c = Vector3.ZERO
			for t: Dictionary in targets:
				c += Vector3(t["pos"])
			c /= float(targets.size())
		if c == Vector3.INF:
			c = origin
		if c == Vector3.INF:
			return false
		var src2: Vector3 = origin if origin != Vector3.INF else c
		var at := String(look.get("at", "target"))
		if AREA_KINDS.has(kind) or kind == "cube":
			var nodes: Array = []
			for t: Dictionary in targets:
				nodes.append(t["node"] if t.get("node") != null else t["pos"])
			p["targets"] = nodes
			if bool(look.get("per_target", false)):
				for t: Dictionary in targets:
					var tp2 := _with_target(p, t)
					tp2.erase("targets")
					play(StringName(kind), StringName(dt), src2, t["pos"], tp2)
					p.erase("id")
				return true
			var dest := c
			if at == "caster":
				dest = src2
			elif kind == "cube" and at == "front":
				dest = _front_of(src2, c, float(p.get("length_ft", 15)))
			play(StringName(kind), StringName(dt), src2, dest, p)
			return true
		var cdt := dt
		if kind == "condition_apply":
			cdt = String(look.get("condition", fx.get("condition", ldt if not ldt.is_empty() else dt)))
		elif kind in ["heal", "aura", "shield", "summon", "teleport"]:
			cdt = ldt
		if at == "caster" or targets.is_empty():
			var who := src2
			var cp := p.duplicate()
			var actor := _resolve_target(fx.get("attacker", fx.get("actor", "")))
			if not actor.is_empty() and actor.get("node") != null:
				cp["target_node"] = actor["node"]
			play(StringName(kind), StringName(cdt), who, Vector3.INF if kind != "teleport" else c, cp)
			return true
		for t: Dictionary in targets:
			var tp3 := _with_target(p, t)
			if HIT_KINDS.has(kind) and kind != "melee_hit":
				play(StringName(kind), StringName(cdt), src2, t["pos"], tp3)
			else:
				play(StringName(kind), StringName(cdt), t["pos"], Vector3.INF, tp3)
			p.erase("id")
		return true
	return false


## The first condition a log line names ("... Avander: failed, paralyzed."), or "".
func _condition_in_text(text: String) -> String:
	var low := text.to_lower()
	var best := ""
	var at := 1 << 30
	for c: String in (library.data.get("conditions", {}) as Dictionary):
		var i := low.find(c)
		if i >= 0 and i < at:
			at = i
			best = c
	return best


# ------------------------------------------------------------------------------------------------ roll outcomes

## Roll outcomes on the table (phase 12): colours shared with the dice tray (game/dice/data/dice_feel.json).
const ROLL_COLOURS := {"nat20": Color("ffcf6b"), "nat1": Color("c8503a"), "success": Color("ffcf6b"), "fail": Color("d0603a"),
	"neutral": Color("e9dcc0")}
const ROLL_WORDS := {"nat20": "Natural 20", "nat1": "Natural 1", "success": "Success", "fail": "Fail"}
const ROLL_TYPE_COLOURS := {"dm_asked": Color("f0a050"), "dm": Color("f0a050"), "combat": Color("c8d0dc")}

## A roll's outcome over the roller's token, for everyone at the table (ui_table calls it as a result reaches
## the table; the dice tray's own effects and stings are DiceFeel's, so this one is silent):
##   vfx.play_roll_outcome(&"nat20", "tok_mira", {"roll_type": "dm_asked", "label": "Perception", "total": 21})
## outcome: nat20 (a golden burst, light from above, "NATURAL 20"), nat1 (a grey fizzle: smoke, sputtering
## sparks, a crack, "NATURAL 1"), success (a soft gold ring), fail (an ember fade), neutral (the DC is hidden:
## only the total). roller: a token / combatant id, Node3D or Vector3. params: roll_type "dm_asked" | "combat" |
## "other" (a thin ring in the DM's amber or combat steel), label, total. Text shows even with effects off.
func play_roll_outcome(outcome: StringName, roller: Variant, params: Dictionary = {}) -> void:
	_ensure_built()
	_ensure_numbers()
	var r := _resolve_target(roller)
	if r.is_empty():
		return
	var pos: Vector3 = r["pos"]
	var tgt: Variant = r["node"] if r.get("node") != null else pos
	var o := String(outcome)
	var label := String(params.get("label", ""))
	var sub := label
	if params.has("total"):
		sub = ("%s %d" % [label, int(params["total"])]).strip_edges()
	numbers.plain = not effects_on()
	if ROLL_WORDS.has(o):
		numbers.banner(tgt, String(ROLL_WORDS[o]), ROLL_COLOURS[o], o == "nat20" or o == "nat1", sub, 0.05)
	elif not sub.is_empty():
		numbers.banner(tgt, sub, ROLL_COLOURS["neutral"], false, "", 0.05)
	if not effects_on() or not ROLL_WORDS.has(o):
		return
	var prm := {"sound": false}
	if r.get("node") != null:
		prm["target_node"] = r["node"]
	play(StringName("roll_" + o), &"", pos, Vector3.INF, prm)
	var rt := String(params.get("roll_type", ""))
	if ROLL_TYPE_COLOURS.has(rt) and _effects.has(last_id):
		var c: Color = ROLL_TYPE_COLOURS[rt]
		var hex := "#" + c.to_html(false)
		var g := _geometry(last_recipe, pos, Vector3.INF, prm)
		_ring(last_id, last_recipe, g, {"layer": "ring", "pattern": "rune" if rt != "combat" else "hex", "r": [0.75, 0.95], "w": 0.05, "life": 1.2,
			"col": [hex, hex], "glow": 0.9, "alpha": 0.7, "role": "ambient", "drop": true}, 0.0)


## The same from the dice tray's outcome dict (DiceTray.outcome_revealed): crit / fumble, result "success" |
## "failure" | "" (hidden DC), kind, label, total, roller, and the roll type fields DiceFeel reads.
func play_roll_outcome_from(outcome: Dictionary, roller: Variant = null) -> void:
	var o := &"neutral"
	var d20 := String(outcome.get("kind", "check")) in ["attack", "save", "check", "skill", "initiative", "death_save", "custom"]
	if d20 and bool(outcome.get("crit", false)):
		o = &"nat20"
	elif d20 and bool(outcome.get("fumble", false)):
		o = &"nat1"
	elif String(outcome.get("result", "")) == "success":
		o = &"success"
	elif String(outcome.get("result", "")) == "failure":
		o = &"fail"
	var rt := "other"
	if bool(outcome.get("requested", false)) or String(outcome.get("source", "")) in ["dm", "dm_asked"]:
		rt = "dm_asked"
	elif bool(outcome.get("in_combat", false)) or String(outcome.get("source", "")) == "combat" or String(outcome.get("kind", "")) in ["attack", "damage", "initiative", "death_save"]:
		rt = "combat"
	var who: Variant = roller if roller != null else outcome.get("roller", "")
	play_roll_outcome(o, who, {"roll_type": rt, "label": String(outcome.get("label", "")), "total": int(outcome.get("total", 0))})


# ------------------------------------------------------------------------------------------------ weather

## Weather over a map area (phase1's sky system: PowersModule weather per map, cycles the DM controls):
##   var h := vfx.start_weather(Rect2(x, z, w, d), {"kind": "rain", "intensity": 0.8, "wind": 0.4})
##   vfx.set_weather(h, {"kind": "rain", "intensity": 0.3, "wind": 0.1})   # same kind: retuned live; a new
##                                                                         # kind fades this one out and starts it
##   vfx.stop_weather(h)                                                   # falls off over its particles' lives
## kind: PowersModule's (rain, storm, snow, blizzard, fog, ash, embers, leaves, fireflies, blood_rain, spores)
## and grass (wind-blown), dust (motes; "beams": [{at, radius, height}] puts them in sunbeams) and drips (a
## cave; "height": the ceiling in metres). intensity 0..1 (light rain 0.3, heavy 0.9), wind 0..1,
## wind_dir (degrees, 0 = +X), lightning (storms default to true): strikes in view every 5-20 s, each
## emitting lightning_struck(at) for thunder. Returns 0 when effects are off or the kind is unknown.
func start_weather(area: Rect2, w: Dictionary) -> int:
	_ensure_built()
	return weather.start(area, w)


func set_weather(handle: int, w: Dictionary) -> int:
	_ensure_built()
	return weather.set_weather(handle, w)


func set_weather_area(handle: int, area: Rect2) -> void:
	weather.set_area(handle, area)


## Stops a weather: it falls out over a few seconds, or vanishes at once with `now` (a map change).
func stop_weather(handle: int, now: bool = false) -> void:
	weather.stop(handle, now)


func stop_all_weather(now: bool = false) -> void:
	if weather != null:
		weather.stop_all(now)


func weather_active() -> int:
	return weather.active()


## A lightning strike from the sky (storms, spells, the DM): a jagged bolt, a ground flash, scorch and
## sparks, and a cold light over the whole area. Reduced flashes: no screen flash and a softer, longer light.
## Emits lightning_struck(at).
func lightning_strike(at: Vector3, params: Dictionary = {}) -> void:
	if not effects_on():
		return
	var p := Vector3(at.x, ground_at(Vector3(at.x, at.y + 4.0, at.z)), at.z)
	var prm := {"radius_ft": float(params.get("radius_ft", 2.5)), "height_ft": float(params.get("height_ft", 70.0)),
		"sound": bool(params.get("sound", false))}
	play(&"cylinder", &"lightning", p, p, prm)
	if _effects.has(last_id):
		var soft := reduce_flashes()
		var e := 7.0 if not soft else 2.2
		_light(last_id, p + UP * 14.0, 0.0, 0.28 if not soft else 0.6, e, 45.0, Color(0.78, 0.86, 1.0), 26.0 if not soft else 0.0, true, {})
	lightning_struck.emit(p)


# ------------------------------------------------------------------------------------------------ lasting fires

## Lasting effects the table keeps alive (D2-SYS-43): burning props and areas, smouldering patches, clouds.
## The table owns the state (what burns, how it spreads); VfxPlayer owns the look:
##   var h := vfx.fire_at(pos, 2.5)       # a handle (0 = effects off). size: radius in feet (1 torch, 2.5 a burning
##                                        # crate, 5 one square, 10+ a burning area); flames, embers, smoke, a warm
##                                        # flickering light (not on Low) and heat distortion over it (not on Low)
##   vfx.fire_set_size(h, 5.0)            # grow or shrink in place
##   vfx.fire_stop(h)                     # dies down over ~1.5 s and leaves a burnt-out scorch mark
##   vfx.fire_burst(pos, &"powder_keg")   # a keg / bomb going up: blast + shockwave + air burst + heat + scorch
##   vfx.clear_burn_marks()               # e.g. on a map change
## start_loop(style, pos, params) is the general form (style "fire", "poison", "cold", "necrotic", "acid"...).

const MAX_BURN_MARKS := 32

var _loops: Dictionary = {}       # handle -> {"style", "pos", "params", "nodes": [GPUParticles3D], "light", "haze", "energy"}
var _next_loop := 1
var _dying: Array[Dictionary] = []   # {"t": release time, "nodes": [...]} emitters that stopped emitting
var _marks: Array[MeshInstance3D] = []


func fire_at(pos: Vector3, size_ft: float = 2.5) -> int:
	return start_loop(&"fire", pos, {"radius_ft": size_ft})


func fire_set_size(handle: int, size_ft: float) -> void:
	if not _loops.has(handle):
		return
	var l: Dictionary = _loops[handle]
	var p: Dictionary = (l["params"] as Dictionary).duplicate()
	p["radius_ft"] = size_ft
	_release_loop_parts(l, true)
	_build_loop(handle, StringName(String(l["style"])), l["pos"], p)


func fire_stop(handle: int, burnt: bool = true) -> void:
	if not _loops.has(handle):
		return
	var l: Dictionary = _loops[handle]
	if burnt and String(l["style"]) == "fire":
		burn_mark(l["pos"], float((l["params"] as Dictionary).get("radius_ft", 2.5)))
	stop_loop(handle)


## An explosive going up (powder keg, bomb, grenade, alchemist's fire): the item's blast with its shockwave,
## air burst and heat distortion, then a scorch mark that stays.
func fire_burst(pos: Vector3, item: StringName = &"powder_keg", params: Dictionary = {}) -> void:
	if not effects_on():
		return
	play_item(item, pos, Vector3.INF, params)
	var it := library.item(String(item))
	burn_mark(pos, float(params.get("radius_ft", it.get("radius_ft", 10.0))) * 0.6)


## A burnt-out scorch mark on the surface, kept until clear_burn_marks() (the oldest go past MAX_BURN_MARKS).
func burn_mark(pos: Vector3, radius_ft: float = 2.5) -> void:
	_ensure_built()
	if not effects_on():
		return
	var r := clampf(radius_ft * TableGrid.FEET_TO_M, 0.3, 12.0) * 1.15
	var m := pool.mesh("mix")
	m.mesh = assets.ground
	m.material_override = assets.mesh_mix(VfxAssets.MIX_DECAL)
	var ground := ground_at(pos)
	m.global_transform = Transform3D(Basis(UP, _rng.randf() * TAU).scaled(Vector3(r * 2.0, 1.0, r * 2.0)), Vector3(pos.x, ground + 0.011, pos.z))
	m.set_instance_shader_parameter("fx_color", Color(0.07, 0.055, 0.05))
	m.set_instance_shader_parameter("fx_color2", Color(0.45, 0.16, 0.05))
	m.set_instance_shader_parameter("fx_a", Vector4(0.95, 0.15, 0.1, _rng.randf() * 10.0))
	m.set_instance_shader_parameter("fx_b", Vector4(0.9, float(VfxLibrary.DECAL_PATTERNS["scorch"]), 0.0, 0.0))
	m.visible = true
	_marks.append(m)
	while _marks.size() > MAX_BURN_MARKS:
		pool.release_mesh(_marks.pop_front())


func clear_burn_marks() -> void:
	for m: MeshInstance3D in _marks:
		if is_instance_valid(m):
			pool.release_mesh(m)
	_marks.clear()


func burn_marks() -> int:
	return _marks.size()


## The general lasting effect; returns a handle for stop_loop() (0 when effects are off).
## params: radius_ft (default 2.5), smoke: bool (default: fire only), light: bool (default true).
func start_loop(style: StringName, at: Vector3, params: Dictionary = {}) -> int:
	_ensure_built()
	if not effects_on():
		return 0
	var id := _next_loop
	_next_loop += 1
	_build_loop(id, style, at, params)
	return id


## Stops a lasting effect: its emitters stop emitting and their last particles burn out before release.
func stop_loop(id: int) -> void:
	if not _loops.has(id):
		return
	_release_loop_parts(_loops[id], false)
	_loops.erase(id)


func stop_all_loops() -> void:
	for id: Variant in _loops.keys():
		stop_loop(int(id))
	for d: Dictionary in _dying:
		for n: Variant in d["nodes"]:
			var p := n as GPUParticles3D
			if p != null and is_instance_valid(p):
				pool.release_particles(p)
	_dying.clear()


func loops_active() -> int:
	return _loops.size()


func _build_loop(id: int, style: StringName, at: Vector3, params: Dictionary) -> void:
	var st := String(style)
	var recipe := library.resolve("aura", st, params)
	var pal: Dictionary = recipe["palette"]
	var tier := current_tier()
	var ti := tier_info()
	var r := clampf(float(params.get("radius_ft", 2.5)) * TableGrid.FEET_TO_M, 0.15, 12.0)
	# On the surface under the point; a raised point (the top of a burning crate or table) is a surface itself.
	var gy := ground_at(at)
	var base := Vector3(at.x, (at.y if at.y > gy + 0.05 else gy) + 0.02, at.z)
	var fire := st == "fire"
	var k := clampf(r / 0.76, 0.35, 6.0)       # 1 = a 2.5 ft burning object
	var nodes: Array = []
	var flame_h := sqrt(k)
	if fire:
		# Tall licking flames in the middle, low flickering tongues at the edge, embers, then smoke above.
		nodes.append(_loop_emitter(recipe, {"mat": "add.flame.cam", "n": [6, 12, 20, 28], "life": 0.85, "emit": "disc", "er": [0.0, 0.65],
			"vel": "up", "spd": [0.7 * flame_h, 1.5 * flame_h], "spread": 0.18, "drag": 1.0, "turb": 0.9,
			"sz": [0.34 * flame_h, 0.6 * flame_h], "grow": 0.12, "end": 0.35, "col": ["core", "main", "edge"], "mid": 0.18,
			"glow": 1.0, "fade": [0.06, 0.45], "lv": 0.35, "soft": 0.3}, base, r, k, tier))
		nodes.append(_loop_emitter(recipe, {"mat": "add.flame.cam", "n": [4, 8, 14, 20], "life": 0.6, "emit": "disc", "er": [0.5, 1.0],
			"vel": "up", "spd": [0.3, 0.8], "spread": 0.3, "drag": 1.2, "turb": 1.4,
			"sz": [0.18 * flame_h, 0.34 * flame_h], "grow": 0.1, "end": 0.3, "col": ["main", "edge", "edge"], "mid": 0.2,
			"glow": 0.9, "fade": [0.05, 0.5], "lv": 0.4, "soft": 0.3}, base, r, k, tier))
		nodes.append(_loop_emitter(recipe, {"mat": "add.spark.vel", "n": [4, 10, 16, 24], "life": 1.8, "emit": "disc", "er": [0.0, 0.8],
			"vel": "up", "spd": [0.9, 2.4], "spread": 0.45, "turb": 2.6, "sz": [0.012, 0.024], "stretch": 0.04,
			"col": ["core", "main", "edge"], "mid": 0.3, "glow": 2.0, "fade": [0.0, 0.4], "lv": 0.5}, base, r, k, tier))
	else:
		nodes.append(_loop_emitter(recipe, {"mat": "mix.smoke.cam", "n": [5, 10, 16, 24], "life": 2.6, "emit": "disc", "er": [0.0, 1.0],
			"vel": "up", "spd": [0.12, 0.35], "spread": 0.4, "drag": 0.8, "turb": 0.5, "sz": [0.5, 0.9], "grow": 0.2, "end": 1.8,
			"col": ["main", "edge", "dark"], "mid": 0.3, "glow": 0.4, "fade": [0.15, 0.5], "lv": 0.3, "soft": 0.5, "alpha": 0.45}, base, r, k, tier))
		nodes.append(_loop_emitter(recipe, {"mat": "add.glow.cam", "n": [3, 6, 10, 14], "life": 1.6, "emit": "disc", "er": [0.0, 0.9],
			"vel": "up", "spd": [0.1, 0.4], "spread": 0.5, "turb": 0.8, "sz": [0.05, 0.1], "col": ["core", "main", "edge"],
			"glow": 1.2, "fade": [0.2, 0.5], "lv": 0.4}, base, r, k, tier))
	if bool(params.get("smoke", fire)):
		nodes.append(_loop_emitter(recipe, {"mat": "mix.smoke.cam", "n": [3, 6, 10, 14], "life": 4.2, "emit": "disc", "er": [0.0, 0.6],
			"vel": "up", "spd": [0.45, 1.0], "spread": 0.25, "drag": 0.25, "turb": 0.5, "sz": [0.45 * flame_h, 0.8 * flame_h], "grow": 0.25,
			"end": 2.8, "col": ["#4a3a30", "#2e2926", "#1d1b1a"], "mid": 0.2, "glow": 0.0, "fade": [0.18, 0.5], "lv": 0.3,
			"soft": 0.6, "alpha": 0.5, "y": 0.5 * flame_h}, base, r, k, tier))
	var light: OmniLight3D = null
	if bool(params.get("light", true)) and bool(ti.get("lights", false)):
		light = pool.light()
		light.light_color = VfxLibrary.colour_ref("light" if fire else "main", pal)
		light.omni_range = clampf(r * 4.0, 2.5, 14.0)
		light.light_energy = clampf(1.2 + r * 0.5, 1.2, 4.0) if fire else 0.7
		light.global_position = base + UP * (0.5 * flame_h + 0.3)
		light.visible = true
	# Heat distortion over every fire (the owner's rule: every light gets heat distortion).
	var haze: MeshInstance3D = null
	if fire and bool(ti.get("refraction", false)):
		haze = pool.mesh("distort")
		haze.mesh = assets.quad
		haze.custom_aabb = AABB(Vector3(-0.6, -0.6, -0.6), Vector3(1.2, 1.2, 1.2))
		haze.material_override = assets.distort(int(VfxLibrary.DISTORT_MODES["haze"]))
		var h := clampf(1.4 * flame_h + 0.6, 0.8, 6.0)
		haze.global_transform = Transform3D(Basis.IDENTITY.scaled(Vector3(r * 2.4, h, 1.0)), base + UP * (h * 0.5 + 0.2 * flame_h))
		haze.set_instance_shader_parameter("fx_color", VfxLibrary.colour_ref("main", pal))
		haze.set_instance_shader_parameter("fx_a", Vector4(0.9, 0.011, 0.12, _rng.randf() * 10.0))
		haze.set_instance_shader_parameter("fx_b", Vector4(1.0, 0.0, 0.0, 0.0))
		haze.visible = true
	_loops[id] = {"style": String(style), "pos": at, "params": params.duplicate(), "nodes": nodes, "light": light, "haze": haze,
		"energy": light.light_energy if light != null else 0.0, "fire": fire}


## Stops a loop's parts. now = true releases at once (a resize); otherwise flames burn out first.
func _release_loop_parts(l: Dictionary, now: bool) -> void:
	var nodes: Array = l["nodes"]
	if now:
		for n: Variant in nodes:
			var p := n as GPUParticles3D
			if p != null and is_instance_valid(p):
				pool.release_particles(p)
	else:
		var longest := 0.0
		for n: Variant in nodes:
			var p := n as GPUParticles3D
			if p != null and is_instance_valid(p):
				p.emitting = false
				longest = maxf(longest, p.lifetime)
		_dying.append({"t": _time + longest + 0.15, "nodes": nodes})
	var light: Variant = l["light"]
	if light is OmniLight3D and is_instance_valid(light):
		pool.release_light(light as OmniLight3D)
	var haze: Variant = l["haze"]
	if haze is MeshInstance3D and is_instance_valid(haze):
		pool.release_mesh(haze as MeshInstance3D)
	l["nodes"] = []
	l["light"] = null
	l["haze"] = null


## Fire lights flicker; stopped emitters go back to the pool once their last particles are gone.
func _update_loops() -> void:
	for id: Variant in _loops:
		var l: Dictionary = _loops[id]
		var light: Variant = l["light"]
		if light is OmniLight3D and is_instance_valid(light) and bool(l["fire"]):
			var f := 0.82 + 0.1 * sin(_time * 11.0 + float(id)) + 0.08 * sin(_time * 23.7 + float(id) * 2.3)
			if reduce_flashes():
				f = 0.94 + 0.06 * sin(_time * 3.0 + float(id))
			(light as OmniLight3D).light_energy = float(l["energy"]) * f
	var i := 0
	while i < _dying.size():
		if _time >= float(_dying[i]["t"]):
			for n: Variant in _dying[i]["nodes"]:
				var p := n as GPUParticles3D
				if p != null and is_instance_valid(p):
					pool.release_particles(p)
			_dying.remove_at(i)
			continue
		i += 1


func _loop_emitter(recipe: Dictionary, layer: Dictionary, base: Vector3, r: float, k: float, tier: String) -> GPUParticles3D:
	var count := clampi(roundi(float(library.count_for(layer, tier)) * clampf(k, 0.6, 8.0)), 1, 512)
	var p := pool.particles(count, String(layer["mat"]))
	var m := p.process_material as ShaderMaterial
	var sz := _vec2(layer, "sz", Vector2(0.3, 0.5))
	var fade := _vec2(layer, "fade", Vector2(0.05, 0.4))
	var glow := float(layer.get("glow", 1.0)) * (0.6 + 0.32 * float(recipe["glow"]))
	var params := {
		&"emit_shape": int(VfxLibrary.EMIT_SHAPES.get(String(layer.get("emit", "disc")), 3)), &"emit_radius": r,
		&"emit_inner": _vec2(layer, "er", Vector2(0, 1)).x, &"emit_outer": _vec2(layer, "er", Vector2(0, 1)).y, &"emit_height": 0.0,
		&"axis": Vector3.UP, &"shape_length": 1.0, &"cone_tan": 0.5, &"line_width": 0.5, &"emit_y": float(layer.get("y", 0.0)),
		&"vel_mode": int(VfxLibrary.VEL_MODES.get(String(layer.get("vel", "up")), 4)), &"direction": Vector3.UP,
		&"spread": float(layer.get("spread", 0.3)), &"speed": _vec2(layer, "spd", Vector2(0.5, 1.0)), &"speed_scale": 1.0,
		&"up_bias": 0.0, &"gravity": 0.0, &"drag": float(layer.get("drag", 0.0)), &"turbulence": float(layer.get("turb", 0.0)),
		&"turb_scale": 1.5, &"swirl": 0.0, &"attract": 0.0, &"size": sz, &"size_in": float(layer.get("grow", 0.1)),
		&"size_end": float(layer.get("end", 1.0)), &"stretch": float(layer.get("stretch", 0.0)), &"spin": 0.0,
		&"align": int(VfxLibrary.parse_mat(String(layer["mat"])).get("billboard", 0)),
		&"color_a": _col(recipe, layer, 0, "core"), &"color_b": _col(recipe, layer, 1, "main"), &"color_c": _col(recipe, layer, 2, "edge"),
		&"color_mid": float(layer.get("mid", 0.4)), &"emission": glow if String(layer["mat"]).begins_with("add") else 1.0,
		&"alpha_scale": float(layer.get("alpha", 1.0)), &"fade_in": fade.x, &"fade_out": fade.y, &"life_var": float(layer.get("lv", 0.3)),
		&"floor_y": base.y - 0.01, &"bounce": 0.2, &"floor_drag": 0.6, &"center": base, &"use_center": true,
		&"floor_kill": false, &"blink": 0.0,
	}
	_send_params(p, m, params)
	p.amount_ratio = float(count) / float(p.amount)
	p.lifetime = float(layer.get("life", 1.0))
	p.explosiveness = 0.0
	p.one_shot = false
	p.preprocess = p.lifetime
	p.material_override = assets.sprite_material(String(layer["mat"]), float(layer.get("glow", 1.0)), float(layer.get("soft", 0.15)))
	p.draw_pass_1 = assets.draw_mesh(String(layer["mat"]))
	p.global_transform = Transform3D(Basis.IDENTITY, base)
	var reach := r + 6.0
	p.visibility_aabb = AABB(Vector3(-reach, -1.0, -reach), Vector3(reach * 2.0, 10.0, reach * 2.0))
	p.visible = true
	p.restart()
	p.emitting = true
	return p
