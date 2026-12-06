class_name VfxWeather
extends RefCounted
## Weather and ambient effects for VfxPlayer (start_weather / set_weather / stop_weather): light and heavy
## rain with ripples and spray where it lands, storms with lightning strikes and a ground flash, snow,
## blizzards, fog banks, wind-blown leaves and grass, ash, embers, blood rain, spores, night fireflies,
## dust motes (in sunbeams when given), and drips in caves. The looks live in the library's "weather" table.
##
## Each weather is a few pooled emitters over a window (40 m by default) that follows the camera's focus
## inside the map's area, so a big map costs no more than a small one. Wind (0..1, and a direction) slants
## the rain and carries snow, leaves and fog. Lightning respects reduced flashes (no screen flash, a softer
## light). Particles scale with the tier; the Low tier drops the ripples and spray.

const DEFAULT_WIND_DIR := 30.0  # degrees from +X (east) toward +Z

var player: VfxPlayer
var _all: Dictionary = {}       # handle -> state
var _next := 1
var _rng := RandomNumberGenerator.new()


func _init(owner: VfxPlayer) -> void:
	player = owner
	_rng.seed = 4242


func kinds() -> Array:
	return (_table().get("kinds", {}) as Dictionary).keys()


func active() -> int:
	return _all.size()


func state_of(handle: int) -> Dictionary:
	return _all.get(handle, {})


func _table() -> Dictionary:
	return player.library.data.get("weather", {})


## area: the map's ground in metres (x, z); w: {kind, intensity 0..1, wind 0..1, lightning?, wind_dir? (deg),
## height? (cave ceiling, m), beams? ([{at, radius, height}] sunbeams for dust)}. 0 when nothing plays.
func start(area: Rect2, w: Dictionary) -> int:
	var kind := String(w.get("kind", ""))
	if kind.is_empty() or not (_table().get("kinds", {}) as Dictionary).has(kind) or not player.effects_on():
		return 0
	var h := _next
	_next += 1
	var st := {"area": area, "w": w.duplicate(true), "emitters": [], "drips": [], "pending": [], "window": Rect2(), "floor": 0.0,
		"next_strike": 0.0, "view_k": 1.0}
	_all[h] = st
	_build(st)
	return h


func set_weather(handle: int, w: Dictionary) -> int:
	if not _all.has(handle):
		return 0
	var st: Dictionary = _all[handle]
	var old: Dictionary = st["w"]
	if String(w.get("kind", "")) != String(old.get("kind", "")):
		var area: Rect2 = st["area"]
		stop(handle)
		return start(area, w)
	st["w"] = w.duplicate(true)
	for e: Dictionary in st["emitters"]:
		_tune(st, e)
	_schedule_strike(st)
	return handle


func set_area(handle: int, area: Rect2) -> void:
	if _all.has(handle):
		(_all[handle] as Dictionary)["area"] = area
		_follow(_all[handle], true)


## Stops a weather: its particles fall out over their lives, or vanish at once with `now`.
func stop(handle: int, now: bool = false) -> void:
	if not _all.has(handle):
		return
	var st: Dictionary = _all[handle]
	_all.erase(handle)
	var nodes: Array = []
	var longest := 0.0
	for e: Dictionary in st["emitters"]:
		var p: GPUParticles3D = e["node"]
		if is_instance_valid(p):
			p.emitting = false
			nodes.append(p)
			longest = maxf(longest, p.lifetime)
	for d: Dictionary in st["drips"]:
		for k: String in ["drop", "ripple"]:
			var p: GPUParticles3D = d[k]
			if is_instance_valid(p):
				p.emitting = false
				nodes.append(p)
				longest = maxf(longest, p.lifetime)
	if now:
		for n: Variant in nodes:
			player.pool.release_particles(n as GPUParticles3D)
	elif not nodes.is_empty():
		player._dying.append({"t": player._time + longest + 0.2, "nodes": nodes})


func stop_all(now: bool = false) -> void:
	for h: Variant in _all.keys():
		stop(int(h), now)


# ------------------------------------------------------------------------------------------------ building

func _build(st: Dictionary) -> void:
	var w: Dictionary = st["w"]
	var spec: Dictionary = (_table().get("kinds", {}) as Dictionary).get(String(w["kind"]), {})
	_follow(st, true)
	if bool(spec.get("drips", false)):
		_build_drips(st, spec)
	else:
		for l: Variant in spec.get("layers", []):
			var layer: Dictionary = l
			if String(w.get("kind", "")) == "dust" and w.get("beams") is Array and not (w["beams"] as Array).is_empty():
				for b: Variant in w["beams"]:
					_add_emitter(st, layer, b as Dictionary)
			else:
				_add_emitter(st, layer, {})
	_schedule_strike(st)


func _add_emitter(st: Dictionary, layer: Dictionary, beam: Dictionary) -> void:
	var most := _count(st, layer, beam, 1.0)
	if most <= 0 or _count(st, layer, beam) <= 0:
		return
	# Room for the heaviest this weather can get (set_weather turns it up without new emitters); a dense
	# layer (heavy rain) is split over several 1024-particle emitters.
	var parts := ceili(float(most) / 1024.0)
	for i in parts:
		_add_part(st, layer, beam, parts, mini(1024, ceili(float(most) / float(parts))))


func _add_part(st: Dictionary, layer: Dictionary, beam: Dictionary, parts: int, room: int) -> void:
	var mat := String(layer.get("mat", "add.glow.cam"))
	var p := player.pool.particles(room, mat)
	var e := {"layer": layer, "node": p, "beam": beam, "parts": parts}
	(st["emitters"] as Array).append(e)
	var life := float(layer.get("life", 2.0))
	p.lifetime = life
	p.explosiveness = 0.0
	p.randomness = 0.0
	p.one_shot = false
	p.preprocess = minf(life, 2.5)
	p.material_override = player.assets.sprite_material(mat, float(layer.get("glow", 1.0)), float(layer.get("soft", 0.15)))
	p.draw_pass_1 = player.assets.draw_mesh(mat)
	_tune(st, e)
	p.visible = true
	p.restart()
	p.emitting = true


## Sends an emitter its settings for the weather now (intensity, wind, where the window is).
func _tune(st: Dictionary, e: Dictionary) -> void:
	var p: GPUParticles3D = e["node"]
	if not is_instance_valid(p):
		return
	var layer: Dictionary = e["layer"]
	var beam: Dictionary = e["beam"]
	var w: Dictionary = st["w"]
	var k := clampf(float(w.get("intensity", 0.6)), 0.05, 1.0)
	var count := ceili(float(_count(st, layer, beam)) / float(e.get("parts", 1)))
	p.amount_ratio = clampf(float(count) / float(p.amount), 0.0, 1.0)
	var win: Rect2 = st["window"]
	var ground := float(st["floor"])
	var band := _vec2(layer, "band", Vector2(0.0, 0.0))
	var fall := _vec2(layer, "fall", Vector2(0.0, 0.0))
	var wind := _wind(w) * float(layer.get("wind_k", 0.5))
	var v_lo := wind + Vector3.DOWN * fall.x
	var v_hi := wind + Vector3.DOWN * fall.y
	var dir := (v_lo + v_hi) * 0.5
	if dir.length() < 0.001:
		dir = Vector3.UP
	var floor_mode := String(layer.get("floor", "none"))
	var info := VfxLibrary.parse_mat(String(layer.get("mat", "add.glow.cam")))
	var blend := String(info.get("blend", "add"))
	var cols: Array = layer.get("col", ["#ffffff", "#ffffff", "#ffffff"])
	var centre := Vector3(win.get_center().x, ground, win.get_center().y)
	var shape := 9
	var radius := 1.0
	var height := 0.0
	if not beam.is_empty():
		centre = _point(beam.get("at", Vector3.ZERO))
		centre.y = player.ground_at(centre)
		shape = 7
		radius = float(beam.get("radius", 1.0))
		height = float(beam.get("height", 3.0))
	var params := {
		&"emit_shape": shape, &"emit_radius": radius, &"emit_inner": 0.0, &"emit_outer": 1.0, &"emit_height": height,
		&"axis": Vector3.UP, &"shape_length": 1.0, &"cone_tan": 0.5, &"line_width": 0.5, &"emit_y": band.x,
		&"box": Vector3(win.size.x * 0.5, maxf(band.y - band.x, 0.0), win.size.y * 0.5),
		&"vel_mode": 0, &"direction": dir.normalized(), &"spread": float(layer.get("spread", 0.05)),
		&"speed": Vector2(minf(v_lo.length(), v_hi.length()), maxf(v_lo.length(), v_hi.length())), &"speed_scale": 1.0,
		&"up_bias": 0.0, &"gravity": float(layer.get("grav", 0.0)), &"drag": float(layer.get("drag", 0.0)),
		&"turbulence": float(layer.get("turb", 0.0)) * (0.6 + 0.6 * float(w.get("wind", 0.3))), &"turb_scale": float(layer.get("turb_scale", 1.0)),
		&"swirl": 0.0, &"attract": 0.0, &"size": _size(st, layer, Vector2(0.02, 0.04)), &"size_in": float(layer.get("grow", 0.04)),
		&"size_end": float(layer.get("end", 1.0)), &"stretch": float(layer.get("stretch", 0.0)), &"spin": float(layer.get("spin", 0.0)),
		&"align": int(info.get("billboard", 0)),
		&"color_a": _colour(cols, 0), &"color_b": _colour(cols, 1), &"color_c": _colour(cols, 2), &"color_mid": 0.5,
		&"emission": float(layer.get("glow", 1.0)) if blend == "add" else 1.0,
		&"alpha_scale": float(layer.get("alpha", 1.0)) * lerpf(0.65, 1.0, k), &"fade_in": _vec2(layer, "fade", Vector2(0.05, 0.2)).x,
		&"fade_out": _vec2(layer, "fade", Vector2(0.05, 0.2)).y, &"life_var": float(layer.get("lv", 0.3)),
		&"floor_y": (ground + 0.01) if floor_mode != "none" else -1000.0, &"bounce": float(layer.get("bounce", 0.0)), &"floor_drag": 0.5,
		&"center": centre, &"use_center": false, &"floor_kill": floor_mode == "kill", &"blink": float(layer.get("blink", 0.0)),
	}
	player._send_params(p, p.process_material as ShaderMaterial, params)
	p.global_transform = Transform3D(Basis.IDENTITY, centre)
	var reach := maxf(win.size.x, win.size.y) * 0.5 + 6.0
	p.visibility_aabb = AABB(Vector3(-reach, -2.0, -reach), Vector3(reach * 2.0, maxf(band.y, height) + 6.0, reach * 2.0))


func _count(st: Dictionary, layer: Dictionary, beam: Dictionary, intensity: float = -1.0) -> int:
	var w: Dictionary = st["w"]
	var k := clampf(float(w.get("intensity", 0.6)) if intensity < 0.0 else intensity, 0.05, 1.0)
	var n := float(player.library.count_for(layer, player.current_tier()))
	var full := float(_table().get("window_m", 40.0))
	var win: Rect2 = st["window"]
	var share := clampf(win.size.x * win.size.y / (full * full), 0.1, 1.0)
	if not beam.is_empty():
		share = clampf(float(beam.get("radius", 1.0)) * float(beam.get("radius", 1.0)) * PI * float(beam.get("height", 3.0)) / 60.0, 0.05, 1.0)
	var curve := pow(k, 1.3) if bool(layer.get("splash", false)) else lerpf(0.18, 1.0, k)
	return clampi(roundi(n * share * curve), 0, 8192)


## Cave drips: a few fixed spots under the ceiling, each a drop that falls and a ripple where it lands.
func _build_drips(st: Dictionary, spec: Dictionary) -> void:
	var w: Dictionary = st["w"]
	var layers: Array = spec.get("layers", [])
	if layers.size() < 2:
		return
	var spots: Array = spec.get("spots", [4, 6, 9, 12])
	var n := roundi(float(spots[player.library.tier_index(player.current_tier())]) * lerpf(0.4, 1.0, clampf(float(w.get("intensity", 0.6)), 0.0, 1.0)))
	var win: Rect2 = st["window"]
	var ceiling := float(w.get("height", 3.5))
	for i in maxi(n, 1):
		var at := Vector3(_rng.randf_range(win.position.x, win.end.x), 0.0, _rng.randf_range(win.position.y, win.end.y))
		var gy := player.ground_at(at)
		var period := _rng.randf_range(1.4, 3.2)
		var fall_t := sqrt(2.0 * ceiling / 9.8)
		var drop := _drip_emitter(st, layers[0] as Dictionary, Vector3(at.x, gy + ceiling, at.z), gy, period)
		var ripple := _drip_emitter(st, layers[1] as Dictionary, Vector3(at.x, gy + 0.012, at.z), gy, period)
		ripple.emitting = false
		(st["drips"] as Array).append({"drop": drop, "ripple": ripple, "at": at})
		(st["pending"] as Array).append({"t": player._time + fall_t * 0.97, "node": ripple})


func _drip_emitter(st: Dictionary, layer: Dictionary, pos: Vector3, ground: float, period: float) -> GPUParticles3D:
	var mat := String(layer.get("mat", "add.glow.cam"))
	var p := player.pool.particles(1, mat)
	var info := VfxLibrary.parse_mat(mat)
	var cols: Array = layer.get("col", ["#ffffff", "#ffffff", "#ffffff"])
	var fade := _vec2(layer, "fade", Vector2(0.02, 0.1))
	var params := {
		&"emit_shape": 0, &"emit_radius": 0.0, &"emit_inner": 0.0, &"emit_outer": 1.0, &"emit_height": 0.0, &"axis": Vector3.UP,
		&"shape_length": 1.0, &"cone_tan": 0.5, &"line_width": 0.5, &"emit_y": 0.0, &"box": Vector3.ONE, &"vel_mode": 0,
		&"direction": Vector3.DOWN, &"spread": 0.0, &"speed": _vec2(layer, "fall", Vector2(0.0, 0.0)), &"speed_scale": 1.0, &"up_bias": 0.0,
		&"gravity": float(layer.get("grav", 0.0)), &"drag": 0.0, &"turbulence": 0.0, &"turb_scale": 1.0, &"swirl": 0.0, &"attract": 0.0,
		&"size": _size(st, layer, Vector2(0.01, 0.01)), &"size_in": float(layer.get("grow", 0.02)), &"size_end": float(layer.get("end", 1.0)),
		&"stretch": float(layer.get("stretch", 0.0)), &"spin": 0.0, &"align": int(info.get("billboard", 0)),
		&"color_a": _colour(cols, 0), &"color_b": _colour(cols, 1), &"color_c": _colour(cols, 2), &"color_mid": 0.5,
		&"emission": float(layer.get("glow", 1.0)) if String(info.get("blend", "add")) == "add" else 1.0,
		&"alpha_scale": float(layer.get("alpha", 1.0)), &"fade_in": fade.x, &"fade_out": fade.y, &"life_var": 0.0,
		&"floor_y": ground + 0.01 if String(layer.get("floor", "none")) != "none" else -1000.0, &"bounce": 0.0, &"floor_drag": 0.5,
		&"center": pos, &"use_center": false, &"floor_kill": String(layer.get("floor", "none")) == "kill", &"blink": 0.0,
	}
	player._send_params(p, p.process_material as ShaderMaterial, params)
	p.amount_ratio = 1.0 / float(p.amount)
	p.lifetime = period
	p.explosiveness = 0.0
	p.randomness = 0.0
	p.one_shot = false
	p.preprocess = 0.0
	p.material_override = player.assets.sprite_material(mat, float(layer.get("glow", 1.0)), float(layer.get("soft", 0.15)))
	p.draw_pass_1 = player.assets.draw_mesh(mat)
	p.global_transform = Transform3D(Basis.IDENTITY, pos)
	p.visibility_aabb = AABB(Vector3(-2, -pos.y + ground - 1.0, -2), Vector3(4, absf(pos.y - ground) + 3.0, 4))
	p.visible = true
	p.restart()
	p.emitting = true
	return p


# ------------------------------------------------------------------------------------------------ each frame

func update() -> void:
	for h: Variant in _all.keys():
		var st: Dictionary = _all[h]
		_follow(st, false)
		var pend: Array = st["pending"]
		var i := 0
		while i < pend.size():
			var d: Dictionary = pend[i]
			if player._time >= float(d["t"]):
				var p: GPUParticles3D = d["node"]
				if is_instance_valid(p):
					p.restart()
					p.emitting = true
				pend.remove_at(i)
				continue
			i += 1
		if float(st["next_strike"]) > 0.0 and player._time >= float(st["next_strike"]):
			var win: Rect2 = st["window"]
			var at := Vector3(_rng.randf_range(win.position.x + 3.0, win.end.x - 3.0), 0.0, _rng.randf_range(win.position.y + 3.0, win.end.y - 3.0))
			player.lightning_strike(at)
			_schedule_strike(st)


## Moves the window with the camera's focus (inside the area); `force` re-sends every emitter.
func _follow(st: Dictionary, force: bool) -> void:
	var area: Rect2 = st["area"]
	if area.size.x <= 0.0 or area.size.y <= 0.0:
		area = Rect2(-20, -20, 40, 40)
	var full := float(_table().get("window_m", 40.0))
	var size := Vector2(minf(full, area.size.x), minf(full, area.size.y))
	var focus := _focus(area)
	var c := Vector2(clampf(focus.x, area.position.x + size.x * 0.5, area.end.x - size.x * 0.5),
		clampf(focus.y, area.position.y + size.y * 0.5, area.end.y - size.y * 0.5))
	var win := Rect2(c - size * 0.5, size)
	var old: Rect2 = st["window"]
	var vk := _view_k(focus)
	var old_vk := float(st.get("view_k", 1.0))
	if not force and old.size == win.size and old.get_center().distance_to(win.get_center()) < 2.0 and absf(vk - old_vk) < old_vk * 0.12:
		return
	st["window"] = win
	st["view_k"] = vk
	st["floor"] = player.ground_at(Vector3(c.x, player.floor_y + 4.0, c.y))
	if not force:
		for e: Dictionary in st["emitters"]:
			if (e["beam"] as Dictionary).is_empty():
				_tune(st, e)


## How much bigger the specks are drawn from far away: 1 up close (VIEW_NEAR_M), up to VIEW_K_MAX at table
## distance, so rain and snow stay a few pixels wide on screen instead of vanishing when the camera pulls back.
const VIEW_NEAR_M := 7.0
const VIEW_K_MAX := 3.0


func _view_k(focus: Vector2) -> float:
	var cam := player._camera()
	if cam == null or not cam.is_inside_tree():
		return 1.0
	var d := cam.global_position.distance_to(Vector3(focus.x, player.floor_y, focus.y))
	return clampf(d / VIEW_NEAR_M, 1.0, VIEW_K_MAX)


## A layer's speck size [min, max] scaled for the view (big things such as fog banks keep their size).
func _size(st: Dictionary, layer: Dictionary, fallback: Vector2) -> Vector2:
	var sz := _vec2(layer, "sz", fallback)
	if sz.y >= 0.5:
		return sz
	return sz * float(st.get("view_k", 1.0))


func _focus(area: Rect2) -> Vector2:
	var cam := player._camera()
	if cam == null or not cam.is_inside_tree():
		return area.get_center()
	var o := cam.global_position
	var f := -cam.global_basis.z
	if f.y > -0.05:
		var ahead := o + Vector3(f.x, 0.0, f.z).normalized() * 18.0
		return Vector2(ahead.x, ahead.z)
	var t := (player.floor_y - o.y) / f.y
	var p := o + f * t
	return Vector2(p.x, p.z)


func _schedule_strike(st: Dictionary) -> void:
	var w: Dictionary = st["w"]
	var spec: Dictionary = (_table().get("kinds", {}) as Dictionary).get(String(w.get("kind", "")), {})
	if not bool(w.get("lightning", spec.get("lightning", false))):
		st["next_strike"] = 0.0
		return
	var k := clampf(float(w.get("intensity", 0.6)), 0.1, 1.0)
	var gap := _rng.randf_range(6.0, 14.0) / (0.5 + k)
	if float(st["next_strike"]) <= 0.0:
		gap = minf(gap, 3.0)
	st["next_strike"] = player._time + gap


# ------------------------------------------------------------------------------------------------ helpers

func _wind(w: Dictionary) -> Vector3:
	var ang := deg_to_rad(float(w.get("wind_dir", DEFAULT_WIND_DIR)))
	return Vector3(cos(ang), 0.0, sin(ang)) * clampf(float(w.get("wind", 0.3)), 0.0, 1.5) * float(_table().get("wind_mps", 7.0))


static func _vec2(layer: Dictionary, key: String, fallback: Vector2) -> Vector2:
	var v: Variant = layer.get(key)
	if v is Array and (v as Array).size() >= 2:
		return Vector2(float((v as Array)[0]), float((v as Array)[1]))
	return fallback


static func _colour(cols: Array, i: int) -> Color:
	var v: Variant = cols[mini(i, cols.size() - 1)] if not cols.is_empty() else "#ffffff"
	return VfxLibrary.parse_colour_value(v)


static func _point(v: Variant) -> Vector3:
	if v is Vector3:
		return v
	if v is Array and (v as Array).size() >= 3:
		return Vector3(float((v as Array)[0]), float((v as Array)[1]), float((v as Array)[2]))
	return Vector3.ZERO
