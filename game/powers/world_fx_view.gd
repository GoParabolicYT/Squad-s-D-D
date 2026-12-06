class_name WorldFxView
extends Node3D
## The DM's world powers on every screen (core/powers): a child of the TableView that turns PowersModule's
## state and events into what everyone sees and hears. Spells and blasts play through the table's VfxPlayer
## (game/vfx) with the same seed on every PC, so the same bolts land in the same places; weather falls over
## the board; the DM's light preset, tint and darkness replace the map's own; lingering zones glow on the
## ground and flare every few seconds.
##
##   WorldFxView.attach(table_view)    # once; idempotent. Follows the view's link and map by itself.
##
## Presentation only: nothing here changes the game. Follows the Graphics tier (particle counts) and the
## comfort settings (reduced motion: no shake, through VfxPlayer; reduced flashes: softer flashes).

const NODE_NAME := "WorldFx"
const ZONE_COLOURS := {"fire": "#ff7a2e", "cold": "#9fdcff", "necrotic": "#7a4fc0", "poison": "#7bd34a", "piercing": "#5f9a44",
	"arcane": "#b9a6ff", "bludgeoning": "#9a8a72", "radiant": "#ffe8a0", "lightning": "#9fc4ff", "acid": "#b6ff3a", "thunder": "#a0b0ff",
	"force": "#c8b0ff", "psychic": "#ff8ad8", "slashing": "#d0d0d0", "heal": "#9dffb0"}
const TIER_SCALE := {"low": 0.35, "medium": 0.6, "high": 1.0, "ultra": 1.4}

var view: Node3D = null   # TableView (typed loosely so this file loads without the table)
var vfx: VfxPlayer = null

var _link: TableLink = null
var _map_id := ""
var _queue: Array[Dictionary] = []      # {"t": ms, "step": {...}}
var _weather: Dictionary = {}
var _weather_nodes: Array[GPUParticles3D] = []
var _next_lightning := 0
## The table's VfxPlayer draws the weather when there is one (start_weather: retuned live, its own strikes and
## ground flashes); the particles below are the fallback for a view without one.
var _wx := 0
var _wx_area := Rect2()
var _thunder_wired := false
var _light: Dictionary = {}
var _applied_preset := ""
var _light_dirty := false
var _sky: Dictionary = {}
var _sky_preset := ""
var _preview: Dictionary = {}
var _preview_until := 0
var _overlay: CanvasLayer = null
var _tint: ColorRect = null
var _flash: ColorRect = null
var _flash_tween: Tween = null
var _zones: Dictionary = {}             # id -> {"node", "zone", "next": ms}
var _rng := RandomNumberGenerator.new()


## Adds the world effects to a TableView (once).
static func attach(table_view: Node3D) -> WorldFxView:
	if table_view == null:
		return null
	var have := table_view.get_node_or_null(NODE_NAME)
	if have is WorldFxView:
		return have
	var w := WorldFxView.new()
	w.name = NODE_NAME
	w.view = table_view
	table_view.add_child(w)
	return w


func _ready() -> void:
	_rng.randomize()
	_build_overlay()


func _exit_tree() -> void:
	_stop_vfx_weather(true)
	_unwire()
	if _flash_tween != null:
		_flash_tween.kill()


func _process(_delta: float) -> void:
	if view == null or not is_instance_valid(view):
		return
	if vfx == null:
		var v: Variant = view.get("vfx")
		vfx = v if v is VfxPlayer else null
	if vfx != null and not _thunder_wired:
		_thunder_wired = true
		vfx.lightning_struck.connect(_on_lightning)
	var l: Variant = view.get("link")
	var link: TableLink = l if l is TableLink else null
	if link != _link:
		_unwire()
		_link = link
		if _link != null:
			_link.events_applied.connect(_on_events)
		_refresh_all()
	var shown := String(view.call("shown_map")) if view.has_method("shown_map") else ""
	if shown != _map_id:
		_stop_vfx_weather(true)  # a new map: the old weather vanishes at once, the new one starts
		_map_id = shown
		_refresh_all()
	_keep_light()
	var now := Time.get_ticks_msec()
	if _preview_until > 0 and now >= _preview_until:
		_preview_until = 0
		_preview = {}
		_refresh_all()
	while not _queue.is_empty() and int(_queue[0]["t"]) <= now:
		_fire(_queue.pop_front()["step"])
	_tick_zones(now)
	_tick_storm(now)
	if _wx != 0 and vfx != null and _area() != _wx_area:
		_wx_area = _area()
		vfx.set_weather_area(_wx, _wx_area)


func _unwire() -> void:
	if _link != null and _link.events_applied.is_connected(_on_events):
		_link.events_applied.disconnect(_on_events)
	_link = null


func _state() -> Dictionary:
	return _link.state() if _link != null else {}


func _refresh_all() -> void:
	var s := _state()
	var sky := PowersModule.sky(s, _map_id) if _preview.is_empty() else _preview
	_sky = sky
	_sky_preset = SkyMath.table_preset(sky) if not String(sky.get("source", "")).is_empty() else ""
	_set_weather(sky.get("weather", {}) as Dictionary)
	_set_light(PowersModule.light(s, _map_id))
	_sync_zones()


## Shows a sky on this PC only for a few seconds (the DM's preview), then the table's own again.
func preview_sky(sky: Dictionary, seconds: float = 8.0) -> void:
	_preview = sky.duplicate(true)
	_preview["source"] = "preview"
	_preview["phase"] = SkyMath.phase_of(float(_preview.get("hour", 12.0)))
	_preview_until = Time.get_ticks_msec() + int(seconds * 1000.0)
	_refresh_all()


func sky_preset() -> String:
	return _sky_preset


func _on_events(events: Array[GameEvent]) -> void:
	var zones_dirty := false
	var sky_dirty := false
	for e in events:
		if PowersModule.SKY_EVENTS.has(e.type):
			sky_dirty = true
		match e.type:
			PowersModule.CAST_PLAYED:
				var c: Dictionary = e.payload.get("cast", {})
				if String(c.get("map", "")) == _map_id and not e.is_undo() and not e.is_redo():
					play_cast(c)
			PowersModule.LIGHT_CHANGED:
				if String(e.payload.get("map", "")) == _map_id:
					_set_light(PowersModule.light(_state(), _map_id))
			PowersModule.ZONE_ADDED, PowersModule.ZONE_REMOVED, PowersModule.ZONE_CHANGED:
				zones_dirty = true
			TableModule.ACTIVE_CHANGED, TableModule.VIEW_CHANGED:
				zones_dirty = true
	if zones_dirty:
		_sync_zones()
	if sky_dirty and _preview.is_empty():
		_refresh_all()


# ------------------------------------------------------------------------------------------------ casts

func _world(cell: Variant) -> Vector3:
	if not cell is Array or (cell as Array).size() < 2 or view == null:
		return Vector3.INF
	var p: Variant = view.call("world_of", Vector2(float((cell as Array)[0]), float((cell as Array)[1])))
	return p if p is Vector3 else Vector3.INF


## Plays one cast (PowersModule's cast record) now. Public so the DM's palette can preview without a table.
func play_cast(cast: Dictionary) -> void:
	var power := PowerCatalog.power(String(cast.get("power", "")))
	if power.is_empty():
		return
	var at := _world(cast.get("at"))
	if at == Vector3.INF:
		return
	var origin := _world(cast.get("from")) if cast.has("from") else Vector3.INF
	var rng := RandomNumberGenerator.new()
	rng.seed = int(cast.get("seed", 1))
	var radius := float(cast.get("radius_ft", power.get("radius_ft", 10)))
	var shape := String(power.get("shape", "point"))
	var now := Time.get_ticks_msec()
	var n := 0
	for raw: Variant in power.get("play", []):
		if not raw is Dictionary:
			continue
		var step: Dictionary = raw
		var reps := maxi(1, int(step.get("repeat", 1)))
		for i in reps:
			var p := at
			var scatter := float(step.get("scatter", 0.0))
			if scatter > 0.0:
				var ang := rng.randf() * TAU
				var dist := sqrt(rng.randf()) * radius * scatter * TableGrid.FEET_TO_M
				p = at + Vector3(cos(ang) * dist, 0.0, sin(ang) * dist)
			var from := origin
			if bool(step.get("sky", false)):
				from = p + Vector3(rng.randf_range(-3.0, 3.0), 16.0, rng.randf_range(-3.0, 3.0))
			elif from == Vector3.INF:
				from = p + Vector3(-4.0, 7.0, 4.0) if shape == "from_to" else p
			var params := {"seed": int(cast.get("seed", 1)) + n, "id": "%s_%d" % [String(cast.get("id", "")), n]}
			if step.has("radius_ft"):
				params["radius_ft"] = float(step["radius_ft"])
			else:
				params["radius_ft"] = radius * float(step.get("scale", 1.0))
			for k: String in ["length_ft", "width_ft", "height_ft"]:
				if step.has(k):
					params[k] = float(step[k])
			var kind := String(step.get("kind", ""))
			if shape == "from_to" and (kind == "cone" or kind == "line"):
				params["length_ft"] = radius
			if step.has("colour"):
				params["colour_override"] = step["colour"]
			var delay_ms := int((float(step.get("delay_s", 0.0)) + i * float(step.get("every_s", 0.0))) * 1000.0)
			_queue_step(now + delay_ms, {"play": step, "from": from, "to": p, "params": params})
			n += 1
	var flash := String(power.get("flash", ""))
	if not flash.is_empty():
		_queue_step(now + 60, {"flash": flash})
	if float(power.get("shake", 0.0)) > 0.0:
		_queue_step(now + 120, {"shake": float(power["shake"])})
	for s: Variant in power.get("sound", []):
		_queue_step(now + 80, {"sound": String(s)})


func _queue_step(t: int, step: Dictionary) -> void:
	var i := _queue.size()
	while i > 0 and int(_queue[i - 1]["t"]) > t:
		i -= 1
	_queue.insert(i, {"t": t, "step": step})


func _fire(step: Dictionary) -> void:
	if step.has("flash"):
		flash(Color.html(String(step["flash"])))
		return
	if step.has("shake"):
		if vfx != null:
			vfx.add_shake(float(step["shake"]))
		return
	if step.has("sound"):
		var audio := get_node_or_null("/root/Audio")
		if audio != null and audio.has_method("play"):
			audio.call("play", String(step["sound"]))
		return
	if vfx == null:
		return
	var play: Dictionary = step["play"]
	var from: Vector3 = step["from"]
	var to: Vector3 = step["to"]
	var params: Dictionary = step["params"]
	if play.has("action"):
		vfx.play_action(String(play["action"]), from, to, params)
	elif play.has("item"):
		vfx.play_item(StringName(String(play["item"])), from, to, params)
	elif play.has("kind"):
		vfx.play(StringName(String(play["kind"])), StringName(String(play.get("type", "arcane"))), from, to, params)


# ------------------------------------------------------------------------------------------------ screen flash, tint, darkness

func _build_overlay() -> void:
	_overlay = CanvasLayer.new()
	_overlay.name = "PowersOverlay"
	_overlay.layer = 1
	add_child(_overlay)
	_tint = ColorRect.new()
	_tint.name = "Tint"
	_tint.set_anchors_preset(Control.PRESET_FULL_RECT)
	_tint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mul := CanvasItemMaterial.new()
	mul.blend_mode = CanvasItemMaterial.BLEND_MODE_MUL
	_tint.material = mul
	_tint.color = Color.WHITE
	_tint.visible = false
	_overlay.add_child(_tint)
	_flash = ColorRect.new()
	_flash.name = "Flash"
	_flash.set_anchors_preset(Control.PRESET_FULL_RECT)
	_flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_flash.color = Color(1, 1, 1, 0)
	_overlay.add_child(_flash)


## A brief full-view flash (lightning, explosions). Softer with reduced flashes.
func flash(c: Color) -> void:
	if _flash == null:
		return
	var peak := 0.55
	if vfx != null and vfx.reduce_flashes():
		peak = 0.15
	if _flash_tween != null:
		_flash_tween.kill()
	_flash.color = Color(c.r, c.g, c.b, peak)
	_flash_tween = create_tween()
	_flash_tween.tween_property(_flash, "color:a", 0.0, 0.45).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)


func flash_alpha() -> float:
	return _flash.color.a if _flash != null else 0.0


# ------------------------------------------------------------------------------------------------ light

func _set_light(l: Dictionary) -> void:
	_light = l.duplicate(true)
	_light_dirty = true
	_keep_light()
	var tint := Color.WHITE
	if _light.has("tint"):
		tint = Color.WHITE.lerp(Color.html(String(_light["tint"])), 0.28)
	var dark := clampf(float(_light.get("dark", 0.0)) + SkyMath.extra_dark(_sky), 0.0, 1.0)
	tint = tint.lerp(Color.BLACK, dark * 0.8)
	if _tint != null:
		_tint.color = tint
		_tint.visible = tint != Color.WHITE


## The DM's preset replaces the map's own, and stays when the table rebuilds the map.
func _keep_light() -> void:
	if view == null:
		return
	var env: Variant = view.get("env_node")
	if not env is TableEnvironment:
		return
	var te: TableEnvironment = env
	var want := String(_light.get("preset", ""))
	if want.is_empty():
		want = _sky_preset  # the sky's look for an outdoor map (its time of day and weather)
	var map: Variant = view.call("map") if view.has_method("map") else {}
	var md: Dictionary = map if map is Dictionary else {}
	var target := want if not want.is_empty() else String(md.get("environment", ""))
	if want.is_empty() and _applied_preset.is_empty() and not _light_dirty:
		return  # nothing of ours to keep: the table runs its own light
	if not _light_dirty and te.preset_id == target and _applied_preset == target:
		return
	var board: Variant = view.get("board")
	var rect: Rect2 = (board as Node).get("world_rect") if board is Node else Rect2(0, 0, 40, 26)
	var q: Variant = view.get("quality")
	te.apply(target, q if q is Dictionary else {}, rect, String(md.get("ambient", "")))
	_applied_preset = target if not want.is_empty() else ""
	_light_dirty = false


# ------------------------------------------------------------------------------------------------ weather

func _tier_scale() -> float:
	return float(TIER_SCALE.get(vfx.current_tier() if vfx != null else "high", 1.0))


func _area() -> Rect2:
	var board: Variant = view.get("board") if view != null else null
	var r: Variant = (board as Node).get("world_rect") if board is Node else null
	return r if r is Rect2 else Rect2(0, 0, 40, 26)


## The wind every tree, field of grass and stretch of water sways in (EnvLibrary): 0 calm, 1 a breeze, 3 a storm.
static func wind_for(w: Dictionary) -> Dictionary:
	var kind := String(w.get("kind", ""))
	var gusts := clampf(float(w.get("wind", 0.25)), 0.0, 1.0)
	var base := 0.3
	match kind:
		"storm", "blizzard":
			base = 2.0
		"rain", "snow", "blood_rain", "ash", "leaves":
			base = 0.7
		"fog", "fireflies", "spores":
			base = 0.15
	return {"strength": clampf(base + gusts * (1.0 + float(w.get("intensity", 0.5))), 0.0, 3.0), "gust": 0.3 + gusts * 0.7}


func _set_weather(w: Dictionary) -> void:
	var air := wind_for(w)
	EnvLibrary.set_wind(Vector2(0.8, 0.6), float(air["strength"]), float(air["gust"]))
	if vfx != null:
		_set_vfx_weather(w)
		return
	if JsonUtil.round_trip(w) == JsonUtil.round_trip(_weather) and (w.is_empty() == _weather_nodes.is_empty()):
		return  # the same weather: keep the particles falling
	_weather = w.duplicate(true)
	for n in _weather_nodes:
		n.queue_free()
	_weather_nodes.clear()
	_next_lightning = Time.get_ticks_msec() + 2500 if bool(_weather.get("lightning", false)) else 0
	var kind := String(_weather.get("kind", ""))
	if kind.is_empty():
		return
	var k := clampf(float(_weather.get("intensity", 0.6)), 0.05, 1.0) * _tier_scale()
	var wind := float(_weather.get("wind", 0.3))
	match kind:
		"rain":
			_add_precip(int(1800 * k), Color(0.72, 0.78, 0.9, 0.45), Vector2(0.012, 0.42), 15.0, 1.1, wind, true, false)
		"storm":
			_add_precip(int(2800 * k), Color(0.7, 0.76, 0.9, 0.5), Vector2(0.014, 0.5), 18.0, 1.0, wind + 0.4, true, false)
		"blood_rain":
			_add_precip(int(1600 * k), Color(0.75, 0.08, 0.1, 0.55), Vector2(0.014, 0.4), 14.0, 1.1, wind, true, false)
		"snow":
			_add_precip(int(1400 * k), Color(1, 1, 1, 0.85), Vector2(0.06, 0.06), 1.2, 8.0, wind, false, false)
		"blizzard":
			_add_precip(int(3200 * k), Color(0.95, 0.97, 1.0, 0.8), Vector2(0.05, 0.05), 3.0, 4.0, wind + 1.2, false, false)
			_add_haze(int(80 * k), Color(0.9, 0.93, 1.0, 0.08))
		"fog":
			_add_haze(int(160 * k), Color(0.78, 0.8, 0.84, 0.1))
		"ash":
			_add_precip(int(900 * k), Color(0.32, 0.3, 0.3, 0.8), Vector2(0.05, 0.05), 0.8, 9.0, wind, false, false)
		"embers":
			_add_precip(int(500 * k), Color(1.0, 0.55, 0.15, 1.0), Vector2(0.045, 0.045), -0.8, 5.0, wind, false, true)
		"leaves":
			_add_precip(int(260 * k), Color(0.78, 0.45, 0.15, 1.0), Vector2(0.14, 0.1), 0.9, 9.0, wind + 0.3, false, false)
		"fireflies":
			_add_motes(int(140 * k), Color(0.85, 1.0, 0.35, 1.0))
		"spores":
			_add_motes(int(220 * k), Color(0.35, 1.0, 0.85, 1.0))


func _particle_mesh(size: Vector2, colour: Color, glow: bool, streak: bool) -> QuadMesh:
	var q := QuadMesh.new()
	q.size = size
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.vertex_color_use_as_albedo = true
	m.albedo_color = colour
	m.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y if streak else BaseMaterial3D.BILLBOARD_PARTICLES
	m.no_depth_test = false
	m.disable_receive_shadows = true
	if not streak:
		m.albedo_texture = _dot()
	if glow:
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		m.emission_enabled = true
		m.emission = colour
		m.emission_energy_multiplier = 2.0
	q.material = m
	return q


static var _dot_tex: GradientTexture2D = null


static func _dot() -> GradientTexture2D:
	if _dot_tex == null:
		var g := Gradient.new()
		g.set_color(0, Color(1, 1, 1, 1))
		g.set_color(1, Color(1, 1, 1, 0))
		_dot_tex = GradientTexture2D.new()
		_dot_tex.gradient = g
		_dot_tex.fill = GradientTexture2D.FILL_RADIAL
		_dot_tex.fill_from = Vector2(0.5, 0.5)
		_dot_tex.fill_to = Vector2(1.0, 0.5)
		_dot_tex.width = 32
		_dot_tex.height = 32
	return _dot_tex


func _emitter(amount: int, lifetime: float, height: float, box_h: float) -> GPUParticles3D:
	var area := _area()
	var p := GPUParticles3D.new()
	p.amount = clampi(amount, 8, 8000)
	p.lifetime = lifetime
	p.preprocess = lifetime
	p.visibility_aabb = AABB(Vector3(-area.size.x, -height - 4.0, -area.size.y), Vector3(area.size.x * 2.0, height * 2.0 + 8.0, area.size.y * 2.0))
	p.position = Vector3(area.position.x + area.size.x * 0.5, height, area.position.y + area.size.y * 0.5)
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := ParticleProcessMaterial.new()
	mat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	mat.emission_box_extents = Vector3(area.size.x * 0.5, box_h, area.size.y * 0.5)
	p.process_material = mat
	add_child(p)
	_weather_nodes.append(p)
	return p


func _add_precip(amount: int, colour: Color, size: Vector2, fall: float, life: float, wind: float, streak: bool, rise: bool) -> void:
	var p := _emitter(amount, life, 0.2 if rise else 9.0, 0.2 if rise else 1.0)
	var mat: ParticleProcessMaterial = p.process_material
	mat.direction = Vector3(wind * 0.35, 1.0 if rise else -1.0, wind * 0.15)
	mat.spread = 6.0 if streak else 25.0
	mat.initial_velocity_min = absf(fall) * 0.8
	mat.initial_velocity_max = absf(fall) * 1.2
	mat.gravity = Vector3(wind * 1.5, -2.0 if not rise else 0.6, wind * 0.6) if streak else Vector3(wind * 0.8, -0.3 if not rise else 0.25, wind * 0.3)
	if not streak:
		mat.turbulence_enabled = true
		mat.turbulence_noise_strength = 0.6
		mat.turbulence_noise_scale = 4.0
	mat.color = colour
	p.draw_pass_1 = _particle_mesh(size, colour, rise, streak)


func _add_haze(amount: int, colour: Color) -> void:
	var p := _emitter(amount, 14.0, 0.8, 0.6)
	var mat: ParticleProcessMaterial = p.process_material
	mat.direction = Vector3(1, 0, 0.3)
	mat.spread = 40.0
	mat.initial_velocity_min = 0.1
	mat.initial_velocity_max = 0.35
	mat.gravity = Vector3.ZERO
	mat.scale_min = 0.7
	mat.scale_max = 1.4
	mat.color = colour
	p.draw_pass_1 = _particle_mesh(Vector2(7.0, 4.0), colour, false, false)


func _add_motes(amount: int, colour: Color) -> void:
	var p := _emitter(amount, 6.0, 1.0, 0.9)
	var mat: ParticleProcessMaterial = p.process_material
	mat.direction = Vector3(0, 1, 0)
	mat.spread = 180.0
	mat.initial_velocity_min = 0.05
	mat.initial_velocity_max = 0.3
	mat.gravity = Vector3.ZERO
	mat.turbulence_enabled = true
	mat.turbulence_noise_strength = 1.2
	mat.color = colour
	p.draw_pass_1 = _particle_mesh(Vector2(0.06, 0.06), colour, true, false)


func _set_vfx_weather(w: Dictionary) -> void:
	var kind := String(w.get("kind", ""))
	if JsonUtil.round_trip(w) == JsonUtil.round_trip(_weather) and (_wx != 0) == (not kind.is_empty()):
		return  # the same weather: let it keep falling
	_weather = w.duplicate(true)
	_next_lightning = 0  # strikes come from the VFX weather itself
	for n in _weather_nodes:
		n.queue_free()  # the fallback's particles, if it ran before the table's VfxPlayer was there
	_weather_nodes.clear()
	if kind.is_empty():
		_stop_vfx_weather(false)
	elif _wx != 0:
		_wx = vfx.set_weather(_wx, w)
	else:
		_wx_area = _area()
		_wx = vfx.start_weather(_wx_area, w)


func _stop_vfx_weather(now: bool) -> void:
	if _wx != 0 and vfx != null and is_instance_valid(vfx):
		vfx.stop_weather(_wx, now)
	_wx = 0


## A VFX strike (its own bolt, ground flash and light): the thunder follows a moment later.
func _on_lightning(_at: Vector3) -> void:
	_queue_step(Time.get_ticks_msec() + _rng.randi_range(300, 1400), {"sound": "magic.thunder"})


## The fallback storm's lightning (no VfxPlayer): a far strike, a flash and thunder now and then.
func _tick_storm(now: int) -> void:
	if _next_lightning == 0 or now < _next_lightning:
		return
	_next_lightning = now + _rng.randi_range(6000, 14000)
	var area := _area()
	var p := Vector3(_rng.randf_range(area.position.x, area.end.x), 0.0, _rng.randf_range(area.position.y, area.end.y))
	if vfx != null:
		vfx.play(&"cylinder", &"lightning", p, p, {"radius_ft": 3, "height_ft": 80, "sound": false})
	flash(Color(0.88, 0.92, 1.0))
	_queue_step(now + _rng.randi_range(300, 1400), {"sound": "magic.thunder"})


func weather_emitters() -> int:
	if _wx != 0 and vfx != null and vfx.weather != null:
		return (vfx.weather.state_of(_wx).get("emitters", []) as Array).size()
	return _weather_nodes.size()


# ------------------------------------------------------------------------------------------------ zones

func _sync_zones() -> void:
	var want := {}
	for z in PowersModule.zones(_state(), _map_id):
		want[String(z["id"])] = z
	for id: Variant in _zones.keys():
		var have: Dictionary = _zones[id]
		if not want.has(id) or JsonUtil.round_trip(have["zone"]) != JsonUtil.round_trip(want[id]):
			(have["node"] as Node).queue_free()
			_zones.erase(id)
	for id: Variant in want:
		if not _zones.has(id):
			var z: Dictionary = want[id]
			_zones[id] = {"node": _zone_node(z), "zone": z, "next": Time.get_ticks_msec() + 200}


func zone_count() -> int:
	return _zones.size()


func _zone_node(z: Dictionary) -> Node3D:
	var def := PowerCatalog.zone(String(z.get("kind", "")))
	var look: Dictionary = def.get("look", {})
	var colour := Color.html(String(ZONE_COLOURS.get(String(look.get("type", "arcane")), "#b9a6ff")))
	var hidden := bool(z.get("hidden", false))
	var root := Node3D.new()
	root.name = "Zone_" + String(z["id"])
	var at := _world(z.get("at"))
	if at == Vector3.INF:
		at = Vector3.ZERO
	if vfx != null:
		at.y = vfx.ground_at(at) + 0.03
	root.position = at
	var r := float(z.get("radius_ft", 15)) * TableGrid.FEET_TO_M
	var disc := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = r
	cyl.bottom_radius = r
	cyl.height = 0.02
	cyl.radial_segments = 48
	disc.mesh = cyl
	disc.material_override = _flat(colour, 0.08 if hidden else 0.18)
	disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(disc)
	var ring := MeshInstance3D.new()
	var tor := TorusMesh.new()
	tor.inner_radius = maxf(r - 0.06, 0.05)
	tor.outer_radius = r
	tor.rings = 48
	tor.ring_segments = 6
	ring.mesh = tor
	ring.scale = Vector3(1.0, 0.25, 1.0)
	ring.material_override = _flat(colour, 0.35 if hidden else 0.75, true)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(ring)
	var light_hex := String(def.get("light", ""))
	if not light_hex.is_empty() and not hidden:
		var o := OmniLight3D.new()
		o.light_color = Color.html(light_hex)
		o.light_energy = 1.4
		o.omni_range = r + 2.0
		o.position = Vector3(0, 1.2, 0)
		o.shadow_enabled = false
		root.add_child(o)
	var label := Label3D.new()
	label.text = String(z.get("label", "")) + ("  (hidden)" if hidden else "")
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.font_size = 28
	label.pixel_size = 0.004
	label.outline_size = 6
	label.modulate = Color(colour, 0.9)
	label.position = Vector3(0, 0.25, 0)
	label.no_depth_test = true
	root.add_child(label)
	add_child(root)
	return root


func _flat(c: Color, alpha: float, glow: bool = false) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_color = Color(c, alpha)
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	if glow:
		m.emission_enabled = true
		m.emission = c
		m.emission_energy_multiplier = 1.5
	return m


func _tick_zones(now: int) -> void:
	if vfx == null:
		return
	for id: Variant in _zones:
		var e: Dictionary = _zones[id]
		if now < int(e["next"]):
			continue
		var z: Dictionary = e["zone"]
		var def := PowerCatalog.zone(String(z.get("kind", "")))
		var look: Dictionary = def.get("look", {})
		e["next"] = now + int(maxf(float(look.get("every_s", 2.0)), 0.6) * 1000.0 / clampf(_tier_scale(), 0.5, 1.2))
		if bool(z.get("hidden", false)):
			continue  # the DM sees where it is; it stays quiet until revealed
		var centre := (e["node"] as Node3D).position
		var r := float(z.get("radius_ft", 15)) * TableGrid.FEET_TO_M
		for i in maxi(1, int(look.get("count", 1))):
			var ang := _rng.randf() * TAU
			var dist := sqrt(_rng.randf()) * r * float(look.get("scatter", 0.0))
			var p := centre + Vector3(cos(ang) * dist, 0.0, sin(ang) * dist)
			var params := {"sound": false}
			for k: String in ["radius_ft", "height_ft"]:
				if look.has(k):
					params[k] = float(look[k])
			vfx.play(StringName(String(look.get("kind", "aura"))), StringName(String(look.get("type", "arcane"))), p, p, params)
