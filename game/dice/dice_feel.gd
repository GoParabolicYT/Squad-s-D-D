class_name DiceFeel
extends Node
## Effects and sound for one dice tray (Phase 6.3): what makes a roll satisfying. All cosmetic.
##
##   var feel := DiceFeel.new()
##   feel.attach(tray, ribbon)          # tray: a DiceTray (or anything with its signals); ribbon optional
##   feel.set_label("p1", "Avery", Color.ORANGE)
##
## It listens to the tray's signals and adds, themed by each die's dice set:
## - a soft contact shadow under every die, a dust puff where it touches down, faint trails while it tumbles;
## - a gentle glow as the result face settles, then the number pops up over the die and flies to the
##   results ribbon (DiceResultsRibbon), whose chip counts it in;
## - crit / max celebrations (light burst, sparks, a little bounce, the crit sting) and fumble fizzles or cracks;
## - drifting embers on fire dice (the DM's Emberfire set, and any set whose trail is "embers"), also at rest;
## - dice clatter through the audio director: volume and pitch from impact strength, throttled, with the
##   rattle in a cup kept separate. Missing sound ids are skipped silently.
## Quality tiers (Graphics autoload) scale particle counts and switch trails off on Low; reduced motion turns
## off trails, bounces and flying numbers.

const TUNABLES_PATH := "res://game/dice/data/dice_feel.json"
const TIERS: Array[String] = ["low", "medium", "high", "ultra"]
const CRIT_COLORS := {"golden_burst": Color(1.0, 0.78, 0.35), "arcane_nova": Color(0.66, 0.5, 1.0), "fireworks": Color(1.0, 0.55, 0.85), "inferno": Color(1.0, 0.45, 0.12), "none": Color(1.0, 0.8, 0.45)}
const FUMBLE_COLORS := {"smoke": Color(0.55, 0.5, 0.62), "crack": Color(0.85, 0.12, 0.12), "fizzle": Color(0.55, 0.6, 0.8), "none": Color(0.6, 0.5, 0.6)}

## "low" | "medium" | "high" | "ultra". Follows the Graphics autoload unless set by hand.
var quality: String = "high":
	set(value):
		quality = value if TIERS.has(value) else "high"
		DiceFx.particle_scale = float(_tier().get("particles", 1.0))
## Forces reduced motion on (it is also on when the tray or the player's settings ask for it).
var reduced_motion := false
var tunables: Dictionary = {}
var tray: Node3D
var ribbon: DiceResultsRibbon
var fx_root: Node3D
var popup_layer: CanvasLayer

var _dice: Array[Dictionary] = []      # {"die": Node3D, "shadow", "trail", "embers", "last": Vector3, "speed": float, "trailing": bool}
var _labels: Dictionary = {}           # roller_id -> {"name", "color"}
var _popups: Dictionary = {}           # die instance id -> Label
var _styles: Dictionary = {}           # die instance id -> &"crit" | &"max" | &"fumble"
var _one_shots: Array[Node] = []
var _clatter_ms: Array[int] = []
var _last_cup_ms := -100000
var _last_many_ms := -100000
var _last_settle_ms := -100000
var _last_usec := 0
var _follow_graphics := true


## Hooks this director up to a tray (adds itself under the tray when it has no parent yet).
func attach(target: Node3D, results: DiceResultsRibbon = null) -> void:
	tray = target
	ribbon = results
	tunables = JsonUtil.read_file(TUNABLES_PATH).value_or({})
	if get_parent() == null:
		target.add_child(self)
	var fr: Variant = target.get("fx_root")
	fx_root = fr if fr is Node3D else null
	if fx_root == null:
		fx_root = Node3D.new()
		fx_root.name = "FeelFx"
		target.add_child(fx_root)
	popup_layer = CanvasLayer.new()
	popup_layer.name = "DicePopups"
	popup_layer.layer = 6
	add_child(popup_layer)
	_connect(&"throw_started", _on_throw_started)
	_connect(&"impact", _on_impact)
	_connect(&"die_touched_down", _on_touched_down)
	_connect(&"die_settled", _on_settled)
	_connect(&"throw_finished", _on_throw_finished)
	_connect(&"flourish", _on_flourish)
	_connect(&"shake_started", _on_shake_started)
	var g := _autoload(&"Graphics")
	if g is GraphicsService:
		var gs := g as GraphicsService
		if not gs.changed.is_connected(_on_graphics_changed):
			gs.changed.connect(_on_graphics_changed)
	_on_graphics_changed()


## The name and colour shown for a roller (ribbon chips).
func set_label(roller_id: String, display_name: String, color: Color) -> void:
	_labels[roller_id] = {"name": display_name, "color": color}
	if ribbon != null:
		ribbon.set_label(roller_id, display_name, color)


## Sets the quality by hand and stops following the Graphics setting.
func set_quality(tier: String) -> void:
	_follow_graphics = false
	quality = tier


func is_reduced_motion() -> bool:
	if reduced_motion:
		return true
	if tray != null:
		var rm: Variant = tray.get("reduced_motion")
		if rm is bool and bool(rm):
			return true
	if _autoload(&"Settings") != null:
		return UiTokens.reduce_motion()
	return false


## Dice being followed right now (shadows, trails, embers), for tests and diagnostics.
func tracked_count() -> int:
	return _dice.size()


func _exit_tree() -> void:
	var g := _autoload(&"Graphics")
	if g is GraphicsService and (g as GraphicsService).changed.is_connected(_on_graphics_changed):
		(g as GraphicsService).changed.disconnect(_on_graphics_changed)


func _process(_delta: float) -> void:
	# Real time, not scaled time: the tray may speed the engine up for a moment while it simulates a throw.
	var now := Time.get_ticks_usec()
	var dt := clampf((now - _last_usec) / 1000000.0, 0.001, 0.1) if _last_usec > 0 else 1.0 / 60.0
	_last_usec = now
	var floor_y := tray.global_position.y if tray != null and tray.is_inside_tree() else 0.0
	var sh: Dictionary = tunables.get("shadow", {})
	var tr: Dictionary = tunables.get("trail", {})
	for i in range(_dice.size() - 1, -1, -1):
		var t: Dictionary = _dice[i]
		var die: Variant = t["die"]
		if not is_instance_valid(die) or not (die as Node3D).is_inside_tree():
			_untrack(i)
			continue
		var d := die as Node3D
		var pos := d.global_position
		var speed_v: Variant = d.get("speed")
		var speed := float(speed_v) if speed_v != null and float(speed_v) > 0.0 else (pos - (t["last"] as Vector3)).length() / dt
		t["last"] = pos
		t["speed"] = speed
		var radius := _radius(d)
		var shadow: Variant = t["shadow"]
		if is_instance_valid(shadow):
			var s := shadow as MeshInstance3D
			var height := maxf(pos.y - floor_y - radius * 0.6, 0.0)
			var fade := clampf(1.0 - height / (float(sh.get("fade_height", 4.0)) * radius), 0.0, 1.0)
			s.visible = d.visible and fade > 0.01
			s.global_position = Vector3(pos.x, floor_y + 0.004, pos.z)
			s.scale = Vector3.ONE * radius * float(sh.get("size", 2.7)) * (1.0 + height * 0.35)
			var m := s.material_override as StandardMaterial3D
			m.albedo_color.a = float(sh.get("opacity", 0.5)) * fade
		var trail: Variant = t["trail"]
		if is_instance_valid(trail):
			var p := trail as GPUParticles3D
			p.global_position = pos
			var on := bool(t["trailing"])
			if speed > float(tr.get("min_speed", 1.6)):
				on = true
			elif speed < float(tr.get("stop_speed", 0.9)):
				on = false
			t["trailing"] = on
			p.emitting = on and d.visible
		var embers: Variant = t["embers"]
		if is_instance_valid(embers):
			var e := embers as GPUParticles3D
			e.global_position = pos + Vector3(0, radius * 0.4, 0)
			e.visible = d.visible


# ------------------------------------------------------------------------------------------------ signals

func _on_throw_started(_roller_id: String, dice: Array) -> void:
	for d: Variant in dice:
		if d is Node3D:
			_track(d as Node3D)


func _on_impact(strength: float, position: Vector3, sound: String, in_cup: bool = false) -> void:
	var a: Dictionary = tunables.get("audio", {})
	var now := Time.get_ticks_msec()
	if strength < float(a.get("min_strength", 0.06)):
		return
	var ids: Dictionary = a.get("ids", {})
	if in_cup:
		if now - _last_cup_ms < int(a.get("cup_gap_ms", 60)):
			return
		_last_cup_ms = now
		_play(ids.get("cup", []), position, float(a.get("cup_db", -9.0)) + strength * 6.0, lerpf(1.1, 0.95, strength), sound)
		return
	var window := int(a.get("window_ms", 100))
	while not _clatter_ms.is_empty() and now - _clatter_ms[0] > window:
		_clatter_ms.pop_front()
	if _clatter_ms.size() >= int(a.get("max_per_window", 3)):
		return
	_clatter_ms.append(now)
	var volume := lerpf(float(a.get("quiet_db", -22.0)), float(a.get("loud_db", 0.0)), sqrt(clampf(strength, 0.0, 1.0)))
	var pitch := lerpf(float(a.get("pitch_max", 1.12)), float(a.get("pitch_min", 0.9)), clampf(strength, 0.0, 1.0))
	if _moving_dice() >= int(a.get("many_dice", 5)) and now - _last_many_ms > 400:
		_last_many_ms = now
		_play(ids.get("clatter_many", []), position, volume, 1.0, sound)
		return
	_play(ids.get("clatter", []), position, volume, pitch, sound)


func _on_touched_down(die: Node3D, position: Vector3) -> void:
	_track(die)
	var set_data := _set_of(die)
	var effects: Dictionary = set_data.get("effects", {})
	var floor_at := Vector3(position.x, _floor_y() + 0.02, position.z)
	var glow := _glow(die)
	_one_shot(DiceFx.burst(fx_root, floor_at, "dust", Color.WHITE, 0.6 * clampf(_radius(die) / 0.28, 0.6, 1.6)), false)
	match String(effects.get("landing", "dust")):
		"sparks":
			_one_shot(DiceFx.burst(fx_root, floor_at, "sparks", Color(1.0, 0.8, 0.45), 0.45), false)
		"ripple":
			_one_shot(DiceFx.ripple(fx_root, floor_at, glow * 0.6, _radius(die) * 2.2, 0.6), false)
		"flash":
			if bool(_tier().get("lights", true)):
				_one_shot(DiceFx.flash_light(fx_root, floor_at + Vector3(0, 0.3, 0), glow, 1.6, 0.45, 1.4), false)


func _on_settled(die: Node3D, value: int) -> void:
	_track(die)
	var kept := _kept(die)
	var glow_cfg: Dictionary = tunables.get("settle_glow", {})
	var radius := _radius(die)
	var id := die.get_instance_id()
	for t: Dictionary in _dice:
		if t["die"] == die:
			t["trailing"] = false
	if kept:
		if not is_reduced_motion() and die.has_method("set_flash"):
			var amount := float(glow_cfg.get("amount", 0.6))
			var tw := die.create_tween()
			tw.tween_method(func(v: float) -> void: _flash(die, v), 0.0, amount, 0.12)
			tw.tween_method(func(v: float) -> void: _flash(die, v), amount, 0.0, float(glow_cfg.get("seconds", 0.8)))
		_one_shot(DiceFx.ripple(fx_root, Vector3(die.global_position.x, _floor_y(), die.global_position.z), _glow(die) * 0.55, radius * float(glow_cfg.get("ring_size", 1.7)), 0.8), false)
	else:
		if die.has_method("set_dim"):
			var tw2 := die.create_tween()
			tw2.tween_method(func(v: float) -> void: die.call("set_dim", v), 0.0, 1.0, 0.1 if is_reduced_motion() else 0.45)
	var now := Time.get_ticks_msec()
	if now - _last_settle_ms > 140:
		_last_settle_ms = now
		var a: Dictionary = tunables.get("audio", {})
		_play((a.get("ids", {}) as Dictionary).get("settle", []), die.global_position, -8.0, 1.0, String(_set_of(die).get("sound", "stone")))
	_popup(die, value, _label_of(die, value), kept, StringName(_styles.get(id, &"")))


func _on_throw_finished(roller_id: String, _values: Array) -> void:
	for t: Dictionary in _dice:
		var d: Variant = t["die"]
		if is_instance_valid(d) and _roller(d as Node3D) == roller_id:
			t["trailing"] = false


func _on_flourish(kind: StringName, die: Node3D) -> void:
	if die == null or not is_instance_valid(die):
		return
	_styles[die.get_instance_id()] = kind
	var effects: Dictionary = _set_of(die).get("effects", {})
	var a: Dictionary = tunables.get("audio", {})
	var ids: Dictionary = a.get("ids", {})
	var at := die.global_position
	var radius := _radius(die)
	var reduced := is_reduced_motion()
	var lights := bool(_tier().get("lights", true))
	if kind == &"fumble":
		var fk := String(effects.get("fumble", "smoke"))
		var fc: Color = FUMBLE_COLORS.get(fk, FUMBLE_COLORS["none"])
		var cfg: Dictionary = tunables.get("fumble", {})
		if lights:
			_one_shot(DiceFx.flash_light(fx_root, at + Vector3(0, 0.5, 0), fc, float(cfg.get("light_energy", 2.6)), float(cfg.get("light_seconds", 1.1)), 2.6), true)
		match fk:
			"crack":
				_one_shot(DiceFx.crack(fx_root, Vector3(at.x, _floor_y(), at.z), radius * 5.0), true)
				_one_shot(DiceFx.burst(fx_root, at, "crack", fc, 1.0), true)
			"fizzle":
				_one_shot(DiceFx.burst(fx_root, at + Vector3(0, radius, 0), "fizzle", fc, 1.0), true)
				_one_shot(DiceFx.burst(fx_root, at, "smoke", fc, 0.5), true)
			"smoke":
				_one_shot(DiceFx.burst(fx_root, at, "smoke", fc, 1.0), true)
		if not reduced:
			var t := die.create_tween()
			var s := die.scale
			t.tween_property(die, "scale", s * Vector3(1.1, 0.84, 1.1), 0.1)
			t.tween_property(die, "scale", s, 0.45).set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)
		_play(ids.get("fumble", []), at, 0.0, 1.0, "")
	else:
		var ck := String(effects.get("crit", "golden_burst"))
		var cc: Color = CRIT_COLORS.get(ck, CRIT_COLORS["none"])
		var cfg: Dictionary = tunables.get("crit", {})
		var strength := float(cfg.get("burst_strength", 1.3)) * (0.75 if kind == &"max" else 1.0)
		if lights:
			_one_shot(DiceFx.flash_light(fx_root, at + Vector3(0, 0.7, 0), cc, float(cfg.get("light_energy", 7.5)) * (0.7 if kind == &"max" else 1.0), float(cfg.get("light_seconds", 1.6)), float(cfg.get("light_range", 4.0))), true)
		match ck:
			"golden_burst":
				_one_shot(DiceFx.burst(fx_root, at, "golden_burst", cc, strength), true)
				_one_shot(DiceFx.ripple(fx_root, Vector3(at.x, _floor_y(), at.z), cc, radius * 4.5, 0.9), true)
			"arcane_nova":
				_one_shot(DiceFx.burst(fx_root, at, "arcane_nova", cc, strength), true)
				_one_shot(DiceFx.ripple(fx_root, Vector3(at.x, _floor_y(), at.z), cc, radius * 6.0, 1.1), true)
			"fireworks":
				for k in range(3):
					var delay := 0.18 * k
					var tw := fx_root.create_tween()
					tw.tween_interval(delay)
					var offset := Vector3(randf_range(-0.3, 0.3), 0.2 * k, randf_range(-0.3, 0.3))
					tw.tween_callback(func() -> void: _one_shot(DiceFx.burst(fx_root, at + offset, "fireworks", cc, strength * 0.8), true))
			"inferno":
				_one_shot(DiceFx.burst(fx_root, at, "inferno", cc, strength), true)
				_one_shot(DiceFx.burst(fx_root, at, "sparks", Color(1.0, 0.6, 0.25), strength * 0.6), true)
		if die.has_method("set_flash"):
			var gt := die.create_tween()
			gt.tween_method(func(v: float) -> void: _flash(die, v), 1.0, 0.0, 0.4 if reduced else 1.8)
		if not reduced:
			var base := die.position
			var lift := radius * float(cfg.get("bounce_radii", 1.5))
			var t := die.create_tween()
			t.tween_property(die, "position", base + Vector3(0, lift, 0), 0.22).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
			t.tween_property(die, "position", base, 0.55).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)
		_play(ids.get("max" if kind == &"max" else "crit", []), at, 0.0, 1.0, "")
	# A number already up gets the celebration colours.
	var pop: Variant = _popups.get(die.get_instance_id())
	if is_instance_valid(pop):
		_style_popup(pop as Label, kind, true)


func _on_shake_started(_roller_id: String, _cup: Node3D) -> void:
	pass  # the rattle comes from in-cup impacts, so it follows the real collisions


func _on_graphics_changed() -> void:
	if not _follow_graphics:
		DiceFx.particle_scale = float(_tier().get("particles", 1.0))
		return
	var g := _autoload(&"Graphics")
	if g is GraphicsService:
		quality = (g as GraphicsService).tier()
	else:
		quality = quality


# ------------------------------------------------------------------------------------------------ pieces

func _track(die: Node3D) -> void:
	if die == null:
		return
	for t: Dictionary in _dice:
		if t["die"] == die:
			return
	var set_data := _set_of(die)
	var effects: Dictionary = set_data.get("effects", {})
	var radius := _radius(die)
	var glow := _glow(die)
	var shadow := DiceFx.contact_shadow()
	fx_root.add_child(shadow, true)
	var entry := {"die": die, "shadow": shadow, "trail": null, "embers": null, "last": die.global_position, "speed": 0.0, "trailing": false}
	var tier := _tier()
	if bool(tier.get("trails", true)) and not is_reduced_motion() and _trail_count() < int(tier.get("max_trails", 16)):
		var trail := DiceFx.trail(String(effects.get("trail", "none")), glow, radius / 0.28)
		if trail != null:
			fx_root.add_child(trail, true)
			trail.global_position = die.global_position
			entry["trail"] = trail
	if _is_ember_set(set_data):
		var ec: Dictionary = tunables.get("embers", {})
		var embers := DiceFx.embers(glow, radius / 0.28, DiceFx.scaled(int(ec.get("amount", 10))), float(ec.get("lifetime", 1.8)))
		fx_root.add_child(embers, true)
		embers.global_position = die.global_position
		entry["embers"] = embers
	_dice.append(entry)


func _untrack(i: int) -> void:
	var t: Dictionary = _dice[i]
	for key: String in ["shadow", "trail", "embers"]:
		var n: Variant = t[key]
		if is_instance_valid(n):
			(n as Node).queue_free()
	_dice.remove_at(i)


func _popup(die: Node3D, value: int, text: String, kept: bool, style: StringName) -> void:
	var roller := _roller(die)
	var cam: Camera3D = null
	if die.is_inside_tree():
		cam = die.get_viewport().get_camera_3d()
	var reduced := is_reduced_motion()
	if cam == null:
		if ribbon != null:
			ribbon.note_die(roller, _sum_value(die, value), kept)
		return
	var p: Dictionary = tunables.get("popup", {})
	var world := die.global_position + Vector3.UP * _radius(die) * 1.4
	if cam.is_position_behind(world):
		if ribbon != null:
			ribbon.note_die(roller, _sum_value(die, value), kept)
		return
	var screen := cam.unproject_position(world)
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", UiTokens.heading_font())
	l.add_theme_font_size_override("font_size", int(p.get("font_size", 44)))
	l.add_theme_constant_override("outline_size", 10)
	l.add_theme_color_override("font_outline_color", Color(UiTokens.NIGHT, 0.85))
	l.add_theme_constant_override("shadow_offset_y", 3)
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.35))
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	popup_layer.add_child(l)
	l.reset_size()
	l.pivot_offset = l.size * 0.5
	l.position = screen - l.size * 0.5
	_popups[die.get_instance_id()] = l
	_style_popup(l, style, kept)
	var rise := float(p.get("rise_px", 46))
	var t := l.create_tween()
	if reduced:
		l.modulate.a = 0.0
		t.tween_property(l, "modulate:a", 1.0, 0.1)
		t.tween_interval(float(p.get("hold", 0.5)) + 0.3)
		t.tween_property(l, "modulate:a", 0.0, 0.2)
		t.tween_callback(func() -> void: _arrive(l, die, roller, value, kept))
		return
	l.scale = Vector2.ONE * 0.25
	var big := float(p.get("crit_scale", 1.45)) if style == &"crit" or style == &"max" else 1.0
	t.set_parallel(true)
	t.tween_property(l, "scale", Vector2.ONE * big, float(p.get("pop", 0.18))).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	t.tween_property(l, "position:y", l.position.y - rise, float(p.get("pop", 0.18)) + 0.15).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	t.set_parallel(false)
	t.tween_interval(float(p.get("hold", 0.5)))
	if kept and ribbon != null and ribbon.is_inside_tree():
		var target := ribbon.target_for(roller) - l.size * 0.5
		var fly := float(p.get("fly", 0.55))
		t.set_parallel(true)
		t.tween_property(l, "position", target, fly).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
		t.tween_property(l, "scale", Vector2.ONE * 0.55, fly).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
		t.tween_property(l, "modulate:a", 0.15, fly).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_IN)
		t.set_parallel(false)
	else:
		t.tween_property(l, "modulate:a", 0.0, 0.35)
	t.tween_callback(func() -> void: _arrive(l, die, roller, value, kept))


func _arrive(l: Label, die: Node3D, roller: String, value: int, kept: bool) -> void:
	if ribbon != null and is_instance_valid(ribbon):
		ribbon.note_die(roller, _sum_value(die, value) if is_instance_valid(die) else value, kept)
	if is_instance_valid(die):
		_popups.erase(die.get_instance_id())
	l.queue_free()


func _style_popup(l: Label, style: StringName, kept: bool) -> void:
	var color := UiTokens.TEXT
	if style == &"crit" or style == &"max":
		color = UiTokens.ACCENT_HOVER
	elif style == &"fumble":
		color = UiTokens.DANGER
	if not kept:
		color = UiTokens.TEXT_MUTED
	# Fade text and outline together so a dropped number reads as ghosted, not dark.
	l.self_modulate.a = 1.0 if kept else float((tunables.get("popup", {}) as Dictionary).get("dropped_alpha", 0.45))
	l.add_theme_color_override("font_color", color)


## Plays the first sound id that exists among `candidates` ("{sound}" becomes the set's material). Never
## errors or warns when none exists.
func _play(candidates: Variant, where: Variant, volume_db: float, pitch: float, sound: String) -> bool:
	var audio := _autoload(&"Audio")
	if not (audio is AudioDirector) or not (candidates is Array):
		return false
	var a := audio as AudioDirector
	for c: Variant in candidates:
		var id := String(c).replace("{sound}", sound if not sound.is_empty() else "stone")
		if a.resolve(id).is_empty():
			continue
		var before := a.get_child_count()
		var ok := a.play(id, where, volume_db)
		if ok and pitch != 1.0:
			for k in range(before, a.get_child_count()):
				var n := a.get_child(k)
				if n is AudioStreamPlayer3D:
					(n as AudioStreamPlayer3D).pitch_scale *= pitch
				elif n is AudioStreamPlayer:
					(n as AudioStreamPlayer).pitch_scale *= pitch
		return ok
	return false


## Keeps at most the tier's number of one-shot effects alive; celebrations always get through.
func _one_shot(n: Node, important: bool) -> void:
	if n == null:
		return
	for i in range(_one_shots.size() - 1, -1, -1):
		if not is_instance_valid(_one_shots[i]) or _one_shots[i].is_queued_for_deletion():
			_one_shots.remove_at(i)
	var cap := int(_tier().get("max_emitters", 24))
	if not important and _one_shots.size() >= cap:
		n.queue_free()
		return
	_one_shots.append(n)


func _connect(signal_name: StringName, handler: Callable) -> void:
	if tray.has_signal(signal_name) and not tray.is_connected(signal_name, handler):
		tray.connect(signal_name, handler)


func _flash(die: Node3D, v: float) -> void:
	if is_instance_valid(die) and die.has_method("set_flash"):
		die.call("set_flash", v)


func _tier() -> Dictionary:
	var tiers: Dictionary = tunables.get("tiers", {})
	return tiers.get(quality, tiers.get("high", {}))


func _trail_count() -> int:
	var n := 0
	for t: Dictionary in _dice:
		if is_instance_valid(t["trail"]):
			n += 1
	return n


func _moving_dice() -> int:
	var n := 0
	for t: Dictionary in _dice:
		if float(t["speed"]) > 0.5:
			n += 1
	return n


func _floor_y() -> float:
	return tray.global_position.y if tray != null and tray.is_inside_tree() else 0.0


func _autoload(node_name: StringName) -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return null
	return tree.root.get_node_or_null(NodePath(String(node_name)))


static func _is_ember_set(set_data: Dictionary) -> bool:
	var model := String(set_data.get("model", ""))
	if model == "dungeons_and_dragons_dice_set/emberfire":
		return true
	return String((set_data.get("effects", {}) as Dictionary).get("trail", "")) == "embers"


# ------------------------------------------------------------------------------------------------ die fields
# The tray contract gives DieVisual roller_id, kept, value and dice_set; until a field exists we fall back to
# node metadata of the same name, so stand-ins and older trays still work.

static func _field(die: Node3D, key: String, fallback: Variant) -> Variant:
	if key in die:
		var v: Variant = die.get(key)
		if v != null:
			return v
	return die.get_meta(StringName(key), fallback)


static func _roller(die: Node3D) -> String:
	return String(_field(die, "roller_id", ""))


static func _kept(die: Node3D) -> bool:
	return bool(_field(die, "kept", true))


static func _set_of(die: Node3D) -> Dictionary:
	var s: Variant = _field(die, "dice_set", {})
	return s if s is Dictionary else {}


static func _radius(die: Node3D) -> float:
	return maxf(float(_field(die, "radius_world", 0.28)), 0.05)


func _glow(die: Node3D) -> Color:
	var set_data := _set_of(die)
	var kind := String(_field(die, "kind", "d20"))
	return DiceStyle.color(DiceSet.style_for(set_data, kind), "glow_color") if not set_data.is_empty() else UiTokens.ACCENT


## What the number shows: the face label ("00", "0") when the die can say, else the value.
static func _label_of(die: Node3D, value: int) -> String:
	if die.has_method("top_entry"):
		var e: Variant = die.call("top_entry")
		if e is Dictionary and not (e as Dictionary).is_empty() and int((e as Dictionary).get("value", -1)) == value:
			return String((e as Dictionary).get("label", str(value)))
	return str(value)


## What a die adds to its roller's running sum: a percentile units die showing 0 counts 0, not 10.
static func _sum_value(die: Node3D, value: int) -> int:
	if String(_field(die, "kind", "")) == "d10" and _label_of(die, value) == "0":
		return 0
	return value
