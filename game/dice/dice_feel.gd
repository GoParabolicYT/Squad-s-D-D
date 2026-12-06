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
## - gem and glass dice let light through: their own shadow is switched off and replaced by a light, tinted one
##   plus a moving caustic on the felt, on the side away from the key light;
## - a "number hit" as each die comes to rest: the number pops up and flies to the results ribbon
##   (DiceResultsRibbon), and the die type's own effect plays in its colours (DiceFx.number_hit), upgraded on a
##   natural 20 / max and broken on a natural 1;
## - crit / max celebrations (light, the set's burst, a hop, the crit sting) and fumble fizzles or cracks;
## - the roll's outcome once its dice rest (outcome_revealed): a success glow and chime, a failure's ember dim and
##   thud, a natural 20's burst, sparks, flash and fanfare, a natural 1's crack, smoke and groan, a red-gold
##   double burst for critical damage, "MAX" over max damage, and an accent for the kind of roll (attack slash,
##   save shield, initiative sand, death-save heartbeat, damage tinted by its type) and for who it is for (a seal
##   when the DM asked for it, a steel ring in a fight, nothing extra otherwise). A hidden DC shows neither
##   success nor failure;
## - dice clatter through the audio director: volume and pitch from impact strength, throttled, with the
##   rattle in a cup kept separate. Missing sound ids are skipped silently.
## Glow is the DM's alone: only the DM's dice (DieVisual.glows, or the Emberfire model set) glow on the die
## itself (settle glow, flourish flash, drifting embers at rest, emissive gem light). Everyone else's dice get
## particles and light instead.
## Quality tiers (Graphics autoload) scale particle counts, switch trails and streaks off on Low and cap how
## many hits and lights run at once; reduced motion turns off trails, bounces and flying numbers, and a hit
## becomes a simple fade.

const TUNABLES_PATH := "res://game/dice/data/dice_feel.json"
const TIERS: Array[String] = ["low", "medium", "high", "ultra"]
const EMBER_MODEL := "dungeons_and_dragons_dice_set/emberfire"
const CLEAR_MATERIALS: Array[String] = ["gem", "glass"]
const FALLBACK_SUN := Vector3(-0.35, -1.0, -0.45)
const MAX_FACE := {"d3": 3, "d4": 4, "d6": 6, "d8": 8, "d10": 10, "d100": 90, "d12": 12, "d20": 20}
const CRIT_COLORS := {"golden_burst": Color(1.0, 0.78, 0.35), "arcane_nova": Color(0.66, 0.5, 1.0), "fireworks": Color(1.0, 0.55, 0.85), "inferno": Color(1.0, 0.45, 0.12), "none": Color(1.0, 0.8, 0.45)}
const FUMBLE_COLORS := {"smoke": Color(0.55, 0.5, 0.62), "crack": Color(0.85, 0.12, 0.12), "fizzle": Color(0.55, 0.6, 0.8), "none": Color(0.6, 0.5, 0.6)}

## "low" | "medium" | "high" | "ultra". Follows the Graphics autoload unless set by hand.
var quality: String = "high":
	set(value):
		quality = value if TIERS.has(value) else "high"
		DiceFx.particle_scale = float(_tier().get("particles", 1.0))
## Forces reduced motion on (it is also on when the tray or the player's settings ask for it).
var reduced_motion := false
## Forces reduced flashes on (also on when the tray or the player's settings ask for it): no flash lights, dimmer glints.
var reduce_flashes := false
## What the last outcome reveal showed, for tests and diagnostics: {"effects": [names], "cue": "roll.success" or ""}.
var last_reveal: Dictionary = {}
var tunables: Dictionary = {}
var tray: Node3D
var ribbon: DiceResultsRibbon
var fx_root: Node3D
var popup_layer: CanvasLayer

var _dice: Array[Dictionary] = []      # {"die", "shadow", "caustic", "trail", "embers", "last", "speed", "trailing", "clear", "glows", "tint"}
var _labels: Dictionary = {}           # roller_id -> {"name", "color"}
var _popups: Dictionary = {}           # die instance id -> Label
var _styles: Dictionary = {}           # die instance id -> &"crit" | &"max" | &"fumble"
var _pending: Dictionary = {}          # die instance id -> {"die", "due"}: number hits waiting a moment for a flourish
var _played: Dictionary = {}           # die instance id -> the variant its number hit played (&"" plain)
var _celebrated: Dictionary = {}       # die instance id -> true once its crit / fumble celebration ran
var _has_outcomes := false             # the tray sends outcome_revealed (which then plays the stings)
var _pile_frame := -1                  # _pile_top() cache: the frame it was read in, and the height
var _pile_height := 0.0
static var _tokens_flashes := -1        # whether UiTokens has reduce_flashes(): -1 unknown, 0 no, 1 yes
var _hits: Array[Array] = []           # live number hits (each the nodes it made)
var _one_shots: Array[Node] = []
var _clatter_ms: Array[int] = []
var _last_cup_ms := -100000
var _last_many_ms := -100000
var _last_settle_ms := -100000
var _last_usec := 0
var _follow_graphics := true
var _key_light: DirectionalLight3D
var _light_searched := false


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
	if target.has_method("tray_size"):
		var size: Variant = target.call("tray_size")
		if size is Vector2:
			var colliders := DiceFx.tray_colliders(target, size as Vector2)
			colliders.position = Vector3.ZERO
	_connect(&"throw_started", _on_throw_started)
	_connect(&"impact", _on_impact)
	_connect(&"die_touched_down", _on_touched_down)
	_connect(&"die_settled", _on_settled)
	_connect(&"throw_finished", _on_throw_finished)
	_connect(&"flourish", _on_flourish)
	_connect(&"shake_started", _on_shake_started)
	_connect(&"outcome_revealed", _on_outcome)
	_has_outcomes = target.has_signal(&"outcome_revealed")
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


## Reduced flashes: own flag, the tray's, UiTokens.reduce_flashes() when it exists, the Settings key when the schema
## has one, else reduced motion.
func is_reduced_flashes() -> bool:
	if reduce_flashes:
		return true
	if tray != null:
		var rf: Variant = tray.get("reduce_flashes")
		if rf is bool and bool(rf):
			return true
	if _tokens_flashes < 0:
		_tokens_flashes = 0
		var tokens: Variant = UiTokens
		if tokens is Script:
			for m: Dictionary in (tokens as Script).get_script_method_list():
				if String(m.get("name", "")) == "reduce_flashes":
					_tokens_flashes = 1
	if _tokens_flashes == 1:
		var tokens_script: Variant = UiTokens
		return bool((tokens_script as Object).call("reduce_flashes"))
	var settings := _autoload(&"Settings")
	if settings != null and settings.has_method("get_value") and not SettingsSchema.entry("access/reduce_flashes").is_empty():
		return bool(settings.call("get_value", "access/reduce_flashes"))
	# No reduce-flashes setting (yet): reduced motion stands in for it, as in VfxPlayer.
	return is_reduced_motion()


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


## Dice being followed right now (shadows, caustics, trails, embers), for tests and diagnostics.
func tracked_count() -> int:
	return _dice.size()


## Number hits still playing, for tests and diagnostics.
func live_hits() -> int:
	_prune_hits()
	return _hits.size()


## True for the DM's dice: the only dice that glow (DieVisual.glows, or the Emberfire model set).
static func glows(die: Node3D) -> bool:
	if die == null:
		return false
	if bool(_field(die, "glows", false)):
		return true
	return String(_set_of(die).get("model", "")) == EMBER_MODEL


## True for gem and glass dice, which let light through (caustics, light tinted shadows).
static func is_clear(die: Node3D) -> bool:
	if die == null or bool(_field(die, "is_model", false)):
		return false
	var set_data := _set_of(die)
	if set_data.is_empty():
		return false
	return CLEAR_MATERIALS.has(String(DiceSet.style_for(set_data, _kind(die)).get("material", "resin")))


func _exit_tree() -> void:
	var g := _autoload(&"Graphics")
	if g is GraphicsService and (g as GraphicsService).changed.is_connected(_on_graphics_changed):
		(g as GraphicsService).changed.disconnect(_on_graphics_changed)


func _process(_delta: float) -> void:
	# Real time, not scaled time: the tray may speed the engine up for a moment while it simulates a throw.
	var now := Time.get_ticks_usec()
	var dt := clampf((now - _last_usec) / 1000000.0, 0.001, 0.1) if _last_usec > 0 else 1.0 / 60.0
	_last_usec = now
	_flush_hits(false)
	DiceFx.soft_flashes = is_reduced_flashes()
	var floor_y := _floor_y()
	var sh: Dictionary = tunables.get("shadow", {})
	var ca: Dictionary = tunables.get("caustic", {})
	var tr: Dictionary = tunables.get("trail", {})
	var light := _light_dir()
	# How far a point's shadow (and its focused light) lands from it, per unit of height.
	var lean := Vector2(light.x, light.z) / maxf(-light.y, 0.25)
	var lean_dir := lean.normalized() if lean.length() > 0.001 else Vector2(0.6, 0.8)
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
		var height := maxf(pos.y - floor_y - radius * 0.6, 0.0)
		var fade := clampf(1.0 - height / (float(sh.get("fade_height", 4.0)) * radius), 0.0, 1.0)
		var clear := bool(t["clear"])
		var shadow: Variant = t["shadow"]
		if is_instance_valid(shadow):
			var s := shadow as MeshInstance3D
			s.visible = d.visible and fade > 0.01
			var shift := lean * (radius * 0.35 + height) * (1.0 if clear else 0.25)
			s.global_position = Vector3(pos.x + shift.x, floor_y + 0.004, pos.z + shift.y)
			s.scale = Vector3.ONE * radius * float(sh.get("size", 2.7)) * (1.0 + height * 0.35)
			var strength := float(sh.get("clear_opacity", 0.45) if clear else sh.get("opacity", 0.5)) * fade
			(s.material_override as ShaderMaterial).set_shader_parameter("strength", strength)
		var caustic: Variant = t["caustic"]
		if is_instance_valid(caustic):
			var c := caustic as MeshInstance3D
			c.visible = d.visible and fade > 0.01
			var reach := lean * (radius * float(ca.get("offset_radii", 0.9)) + height)
			c.global_position = Vector3(pos.x + reach.x, floor_y + 0.006, pos.z + reach.y)
			c.rotation = Vector3(0.0, atan2(-lean_dir.y, lean_dir.x), 0.0)
			var spread := 1.0 + height * float(ca.get("spread_per_height", 0.6))
			var size := radius * float(ca.get("size_radii", 3.4)) * spread
			c.scale = Vector3(size * (1.0 + minf(lean.length(), 2.0) * 0.3), 1.0, size)
			var cm := c.material_override as ShaderMaterial
			cm.set_shader_parameter("strength", float(ca.get("energy", 1.1)) * fade / (spread * spread))
			var spin := d.global_transform.basis.get_euler()
			cm.set_shader_parameter("drift", Vector2(spin.x + spin.y * 0.5, spin.z - spin.y * 0.5) * float(ca.get("drift_per_radian", 0.8)))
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
			if bool(_tier().get("lights", true)) and not is_reduced_flashes():
				_one_shot(DiceFx.flash_light(fx_root, floor_at + Vector3(0, 0.3, 0), glow, 1.6, 0.45, 1.4), false)


func _on_settled(die: Node3D, value: int) -> void:
	_track(die)
	var kept := _kept(die)
	var id := die.get_instance_id()
	for t: Dictionary in _dice:
		if t["die"] == die:
			t["trailing"] = false
	if kept:
		# The DM's dice glow as their face settles; nobody else's do.
		if glows(die) and not is_reduced_motion() and die.has_method("set_flash"):
			var glow_cfg: Dictionary = tunables.get("settle_glow", {})
			var amount := float(glow_cfg.get("amount", 0.6))
			var tw := die.create_tween()
			tw.tween_method(func(v: float) -> void: _flash(die, v), 0.0, amount, 0.12)
			tw.tween_method(func(v: float) -> void: _flash(die, v), amount, 0.0, float(glow_cfg.get("seconds", 0.8)))
		# A 1 or a top face may be a crit or fumble: give the tray a moment to say so before the hit plays.
		var hit: Dictionary = tunables.get("hit", {})
		var wait := int(hit.get("flourish_wait_ms", 120)) if _is_extreme(die, value) else 0
		if not _played.has(id):
			_pending[id] = {"die": die, "due": Time.get_ticks_msec() + wait}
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
	_flush_hits(true)
	for t: Dictionary in _dice:
		var d: Variant = t["die"]
		if is_instance_valid(d) and _roller(d as Node3D) == roller_id:
			t["trailing"] = false


func _on_flourish(kind: StringName, die: Node3D) -> void:
	if die == null or not is_instance_valid(die):
		return
	var id := die.get_instance_id()
	_styles[id] = kind
	_celebrate(kind, die)
	# The upgraded hit plays now: in place of one still waiting, or on top of a plain one that already played
	# (a late flourish), or alone (a flourish without a settle).
	_pending.erase(id)
	if StringName(_played.get(id, &"-")) != kind:
		_number_hit(die)
	var pop: Variant = _popups.get(id)
	if is_instance_valid(pop):
		_style_popup(pop as Label, kind, true)


## The roll's verdict once its dice rest (DiceTray.outcome_revealed): see the class notes.
func _on_outcome(_roller_id: String, outcome: Dictionary, dice: Array) -> void:
	_flush_hits(true)
	last_reveal = {"effects": [], "cue": "", "context": ""}
	var kept: Array[Node3D] = []
	for d: Variant in dice:
		if d is Node3D and is_instance_valid(d) and (d as Node3D).is_inside_tree() and _kept(d as Node3D):
			kept.append(d as Node3D)
	if kept.is_empty() or fx_root == null:
		return
	var main := kept[0]
	for d: Node3D in kept:
		if _kind(d) == "d20":
			main = d
			break
	var center := Vector3.ZERO
	for d: Node3D in kept:
		center += d.global_position
	center /= float(kept.size())
	var floor_y := _floor_y()
	var ground := Vector3(center.x, floor_y, center.z)
	var radius := _radius(main)
	var at := main.global_position
	var main_ground := Vector3(at.x, floor_y, at.z)
	var cfg: Dictionary = tunables.get("outcome", {})
	var colors: Dictionary = cfg.get("colors", {})
	var result := String(outcome.get("result", ""))
	var kind := String(outcome.get("kind", "custom"))
	var reduced := is_reduced_motion()
	# Lights: the tier allows them and (except for a natural 20 / 1) fewer than its cap are lit already.
	var lights := bool(_tier().get("lights", true))
	var spare_light := lights and _live_lights() < int(_tier().get("max_lights", 8))
	var flashes := lights and not is_reduced_flashes()
	var gold := _cfg_color(colors, "success", Color(1.0, 0.8, 0.4))
	var ember := _cfg_color(colors, "failure", Color(0.62, 0.16, 0.1))
	# 1. The verdict.
	if bool(outcome.get("crit", false)):
		_celebrate(&"crit", main)
		if not reduced:
			_reveal(DiceFx.burst(fx_root, at + Vector3.UP * radius * 0.5, "sparks", gold, 1.0), "Nat20Sparks", true)
		_reveal(_ring(main_ground, _hdr(gold, 1.6), radius, radius * 6.0, 0.0, 0.7, true, "Nat20Ring"), "Nat20Ring", true)
		if flashes:
			_reveal(DiceFx.flash_light(fx_root, at + Vector3.UP * radius * 3.0, gold, float(cfg.get("nat20_flash", 6.0)), 0.6, radius * 14.0), "Nat20Flash", true)
		_cue("nat20", at)
	elif bool(outcome.get("fumble", false)):
		_celebrate(&"fumble", main)
		if not bool(_field(main, "is_model", false)) and not is_clear(main):
			_reveal(DiceFx.die_crack(fx_root, at, radius), "DieCrack", true)
		_darken(main, 0.6, 2.0)
		_reveal(_ring(main_ground, Color(ember.darkened(0.65), 0.7), radius * 3.4, radius * 2.0, 0.0, 1.6, false, "Nat1Stain"), "Nat1Stain", true)
		if not reduced:
			var wisp := DiceFx.burst(fx_root, at + Vector3.UP * radius * 0.6, "smoke", Color.BLACK, 0.9)
			(wisp.process_material as ParticleProcessMaterial).color = Color(0.1, 0.09, 0.1, 0.65)
			_reveal(wisp, "Nat1Smoke", true)
		_cue("nat1", at)
	elif result == "success":
		if spare_light:
			_reveal(DiceFx.pulse_light(fx_root, at + Vector3.UP * radius * 1.6, gold, 2.2, 1.1, radius * 7.0), "SuccessGlow", false)
		_reveal(_ring(main_ground, _hdr(gold, 1.3), radius * 1.4, radius * 3.2, radius * 0.8, 1.0, true, "SuccessRing"), "SuccessRing", true)
		if glows(main) and main.has_method("set_flash") and not reduced:
			var tw := main.create_tween()
			tw.tween_method(func(v: float) -> void: _flash(main, v), 0.0, 0.5, 0.15)
			tw.tween_method(func(v: float) -> void: _flash(main, v), 0.5, 0.0, 0.9)
		_cue("success", at)
	elif result == "failure":
		if spare_light:
			_reveal(DiceFx.pulse_light(fx_root, at + Vector3.UP * radius * 1.4, ember, 0.9, 1.0, radius * 5.0), "FailGlow", false)
		_reveal(_ring(main_ground, Color(ember.darkened(0.5), 0.55), radius * 2.6, radius * 1.6, 0.0, 1.0, false, "FailRing"), "FailRing", true)
		_darken(main, 0.35, 1.2)
		_cue("fail", at)
	# 2. Damage extras.
	if bool(outcome.get("critical_damage", false)):
		var red := _cfg_color(colors, "critical_damage", Color(1.0, 0.25, 0.15))
		_reveal(_ring(ground, _hdr(red.lerp(gold, 0.5), 1.4), radius, radius * 7.0, 0.0, 0.6, true, "CritDamageRing"), "CritDamageRing", true)
		if not reduced:
			_reveal(DiceFx.burst(fx_root, center + Vector3.UP * radius, "golden_burst", gold, 0.9), "CritDamage", true)
			var t2 := fx_root.create_tween()
			t2.tween_interval(0.16)
			t2.tween_callback(func() -> void: _reveal(DiceFx.burst(fx_root, center + Vector3.UP * radius * 1.4, "sparks", red, 1.0), "CritDamage", true))
	if bool(outcome.get("max", false)):
		_max_pop(center, radius)
	# 3. Who the roll is for: the DM's call lands a seal, a fight roll a steel ring; other rolls stay clean.
	var context := roll_context(outcome)
	last_reveal["context"] = context
	if context == "dm":
		var seal := _cfg_color(colors, "dm_seal", Color(0.94, 0.63, 0.31))
		_reveal(_ring(main_ground, _hdr(seal, 1.3), radius * 4.6, radius * 3.0, 0.0, 0.8, true, "DmSeal"), "DmSeal", false)
	elif context == "combat":
		var steel := _cfg_color(colors, "combat", Color(0.78, 0.82, 0.86))
		_reveal(_ring(main_ground, Color(steel.r, steel.g, steel.b, 0.5), radius * 2.0, radius * 3.4, 0.0, 0.45, true, "CombatRing"), "CombatRing", false)
	# 4. What kind of roll it was.
	var tint := gold if result == "success" else (ember.lightened(0.2) if result == "failure" else _cfg_color(colors, "neutral", Color(0.92, 0.9, 0.85)))
	if reduced and kind in ["attack", "save", "initiative", "death_save", "damage"]:
		_reveal(DiceFx.soft_fade(fx_root, main_ground, tint, radius * 3.0), "KindFade", false)
		return
	match kind:
		"attack":
			_reveal(DiceFx.slash(fx_root, at + Vector3.UP * radius * 0.6, _hdr(tint, 1.5), radius * 4.5, 0.4 if result != "failure" else 0.3), "Slash", false)
		"save":
			var shield_col := _cfg_color(colors, "shield", Color(0.6, 0.8, 1.0)).lerp(tint, 0.4)
			_reveal(DiceFx.halo_ring(fx_root, main_ground, _hdr(shield_col, 1.4), radius * 2.6, radius * (2.9 if result != "failure" else 3.6), radius * 1.6, 0.9, true, "Shield", DiceFx.SHIELD), "Shield", false)
			if result == "failure":
				_reveal(DiceFx.burst(fx_root, at + Vector3.UP * radius, "crack", ember.lightened(0.3), 0.8), "ShieldShards", false)
		"initiative":
			_reveal(DiceFx.sand_swirl(fx_root, at, radius, _cfg_color(colors, "sand", Color(0.92, 0.76, 0.46))), "Sand", false)
		"death_save":
			var beat_key := "heart_success" if result == "success" else ("heart_failure" if result == "failure" else "neutral")
			var beat := _cfg_color(colors, beat_key, tint)
			_reveal(DiceFx.shockwave(fx_root, main_ground, _hdr(beat, 1.4), radius, radius * 4.0, 0.35, true, 0.0, DiceFx.RING), "Heartbeat", false)
			_reveal(DiceFx.shockwave(fx_root, main_ground, _hdr(beat, 1.2), radius, radius * 4.6, 0.4, true, 0.24, DiceFx.RING), "Heartbeat", false)
			if spare_light:
				_reveal(DiceFx.pulse_light(fx_root, at + Vector3.UP * radius * 1.5, beat, 1.8, 0.9, radius * 6.0, 2, "HeartLight"), "HeartLight", false)
		"damage":
			var types: Dictionary = cfg.get("damage_types", {})
			var dt: Dictionary = types.get(String(outcome.get("damage_type", "")).to_lower(), {})
			var style := String(dt.get("style", "dust"))
			var col := _cfg_color(dt, "color", Color(0.85, 0.8, 0.72))
			for n: Node in DiceFx.damage_accent(fx_root, center, ground, radius, style, col, spare_light and flashes):
				_reveal(n, String(n.name), false)
			(last_reveal["effects"] as Array).append("damage:" + style)


## A ring on the felt; with reduced motion a light only fades in and out (a soft glow) and a stain stays still.
func _ring(at: Vector3, color: Color, from_size: float, to_size: float, rise: float, seconds: float, additive: bool, label: String) -> Node:
	if is_reduced_motion():
		if additive:
			return DiceFx.soft_fade(fx_root, at, color, to_size, seconds)
		return DiceFx.halo_ring(fx_root, at, color, to_size, to_size, 0.0, seconds, false, label)
	return DiceFx.halo_ring(fx_root, at, color, from_size, to_size, rise, seconds, additive, label)


## Who a roll is for, from its outcome: "dm" when the DM asked for it ("requested" true, or "source" "dm" or
## "dm_asked", VfxPlayer's roll_type name), "combat" for fight rolls ("source" "combat", "in_combat" true, or an
## attack, damage, initiative or death save), else "other".
static func roll_context(outcome: Dictionary) -> String:
	var source := String(outcome.get("source", "")).to_lower()
	if bool(outcome.get("requested", false)) or source in ["dm", "dm_asked", "dm_request", "asked"]:
		return "dm"
	if source == "combat" or bool(outcome.get("in_combat", false)):
		return "combat"
	if String(outcome.get("kind", "")) in ["attack", "damage", "initiative", "death_save"]:
		return "combat"
	return "other"


## Registers one reveal effect (capped like the other one-shots) and notes it in last_reveal.
func _reveal(n: Node, label: String, important: bool) -> void:
	if n == null:
		return
	if not String(n.name).begins_with(label):
		n.name = label
	_one_shot(n, important)
	if is_instance_valid(n) and not n.is_queued_for_deletion():
		(last_reveal["effects"] as Array).append(label)


## Plays an outcome sting ("success", "fail", "nat20", "nat1"); the first id that exists plays, else silence.
func _cue(key: String, where: Vector3) -> void:
	var ids: Dictionary = (tunables.get("outcome", {}) as Dictionary).get("cues", {})
	var candidates: Array = ids.get(key, [])
	last_reveal["cue"] = String(candidates[0]) if not candidates.is_empty() else ""
	_play(candidates, where, 0.0, 1.0, "")


## "MAX" over the dice: every kept damage die landed on its top face.
func _max_pop(center: Vector3, radius: float) -> void:
	var cam: Camera3D = null
	if tray != null and tray.is_inside_tree():
		cam = tray.get_viewport().get_camera_3d()
	if cam == null:
		return
	var world := center + Vector3.UP * radius * 2.4
	if cam.is_position_behind(world):
		return
	var p: Dictionary = tunables.get("popup", {})
	var l := Label.new()
	l.name = "MaxPop"
	l.text = "MAX"
	l.add_theme_font_override("font", UiTokens.heading_font())
	l.add_theme_font_size_override("font_size", int(float(p.get("font_size", 44)) * 1.3))
	l.add_theme_constant_override("outline_size", 12)
	l.add_theme_color_override("font_outline_color", Color(UiTokens.NIGHT, 0.9))
	l.add_theme_color_override("font_color", UiTokens.ACCENT_HOVER)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	popup_layer.add_child(l, true)
	l.reset_size()
	l.pivot_offset = l.size * 0.5
	# On screen even in a close-up: below the results ribbon at the top, inside the edges.
	var view := cam.get_viewport().get_visible_rect().size
	var at := cam.unproject_position(world) - l.size * 0.5
	at.x = clampf(at.x, 0.0, maxf(view.x - l.size.x, 0.0))
	at.y = clampf(at.y, view.y * 0.14, maxf(view.y - l.size.y, view.y * 0.14))
	l.position = at.round()
	(last_reveal["effects"] as Array).append("MaxPop")
	var t := l.create_tween()
	if is_reduced_motion():
		l.modulate.a = 0.0
		t.tween_property(l, "modulate:a", 1.0, 0.12)
	else:
		l.scale = Vector2.ONE * 0.3
		t.tween_property(l, "scale", Vector2.ONE, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	t.tween_interval(0.9)
	t.tween_property(l, "modulate:a", 0.0, 0.35)
	t.tween_callback(l.queue_free)


## Briefly darkens a die (procedural dice; a model die would turn see-through instead, so it is left alone).
func _darken(die: Node3D, amount: float, seconds: float) -> void:
	if not die.has_method("set_dim") or bool(_field(die, "is_model", false)) or not _kept(die):
		return
	var t := die.create_tween()
	t.tween_method(func(v: float) -> void: die.call("set_dim", v), 0.0, amount, 0.15 if not is_reduced_motion() else 0.05)
	t.tween_interval(seconds)
	t.tween_method(func(v: float) -> void: die.call("set_dim", v), amount, 0.0, 0.5)


static func _cfg_color(d: Dictionary, key: String, fallback: Color) -> Color:
	var text := String(d.get(key, ""))
	return Color.html(text) if Color.html_is_valid(text) else fallback


static func _hdr(c: Color, k: float) -> Color:
	return Color(c.r * k, c.g * k, c.b * k, c.a)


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
	var shines := glows(die)
	var clear := is_clear(die)
	var sh: Dictionary = tunables.get("shadow", {})
	var tint := _body_tint(die)
	var shadow_tint := tint.lerp(Color.WHITE, float(sh.get("clear_lightness", 0.35))) if clear else Color(0.1, 0.09, 0.12)
	var shadow := DiceFx.contact_shadow(shadow_tint, 0.0)
	fx_root.add_child(shadow, true)
	var entry := {"die": die, "shadow": shadow, "caustic": null, "trail": null, "embers": null, "last": die.global_position,
		"speed": 0.0, "trailing": false, "clear": clear, "glows": shines, "tint": tint, "id": die.get_instance_id()}
	var mesh: Variant = _field(die, "mesh_instance", null)
	if mesh is MeshInstance3D:
		var mi := mesh as MeshInstance3D
		if not bool(_field(die, "is_model", false)):
			mi.set_instance_shader_parameter("allow_glow", 1.0 if shines else 0.0)
		if clear:
			# Light passes through: no hard black shadow; the tinted one above and a caustic take its place.
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if clear:
		var caustic := DiceFx.caustic(_vivid(tint), 1 if quality == "low" else 2)
		fx_root.add_child(caustic, true)
		entry["caustic"] = caustic
	var tier := _tier()
	if bool(tier.get("trails", true)) and not is_reduced_motion() and _trail_count() < int(tier.get("max_trails", 16)):
		var trail := DiceFx.trail(String(effects.get("trail", "none")), glow, radius / 0.28)
		if trail != null:
			fx_root.add_child(trail, true)
			trail.global_position = die.global_position
			entry["trail"] = trail
	if shines and _is_ember_set(set_data):
		var ec: Dictionary = tunables.get("embers", {})
		var embers := DiceFx.embers(glow, radius / 0.28, DiceFx.scaled(int(ec.get("amount", 10))), float(ec.get("lifetime", 1.8)))
		fx_root.add_child(embers, true)
		embers.global_position = die.global_position
		entry["embers"] = embers
	_dice.append(entry)


func _untrack(i: int) -> void:
	var t: Dictionary = _dice[i]
	for key: String in ["shadow", "caustic", "trail", "embers"]:
		var n: Variant = t[key]
		if is_instance_valid(n):
			(n as Node).queue_free()
	var d: Variant = t["die"]
	for id: int in [_id_of(t)]:
		_styles.erase(id)
		_played.erase(id)
		_pending.erase(id)
		_celebrated.erase(id)
	if bool(t["clear"]) and is_instance_valid(d):
		var mesh: Variant = _field(d as Node3D, "mesh_instance", null)
		if mesh is MeshInstance3D:
			(mesh as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	_dice.remove_at(i)


## Plays the hits whose wait is over (all of them when `all`).
func _flush_hits(all: bool) -> void:
	if _pending.is_empty():
		return
	var now := Time.get_ticks_msec()
	for id: int in _pending.keys():
		var p: Dictionary = _pending[id]
		if all or now >= int(p["due"]):
			_pending.erase(id)
			var d: Variant = p["die"]
			if is_instance_valid(d):
				_number_hit(d as Node3D)


## The die type's own effect as the number lands, upgraded or broken after a flourish.
func _number_hit(die: Node3D) -> void:
	if not die.is_inside_tree():
		return
	var style := StringName(_styles.get(die.get_instance_id(), &""))
	_played[die.get_instance_id()] = style
	var important := style != &""
	var radius := _radius(die)
	var palette := _palette(die)
	var ground := Vector3(die.global_position.x, _floor_y(), die.global_position.z)
	_prune_hits()
	var tier := _tier()
	if is_reduced_motion() or (not important and _hits.size() >= int(tier.get("max_hits", 20))):
		var fade := DiceFx.soft_fade(fx_root, ground, palette["main"], radius * 3.0)
		_hits.append([fade])
		return
	var lights := bool(tier.get("lights", true)) and (important or _live_lights() < int(tier.get("max_lights", 8)))
	var nodes := DiceFx.number_hit(fx_root, _kind(die), die.global_position, radius, _floor_y(), palette, style, lights, bool(tier.get("trails", true)))
	_hits.append(nodes)
	# The d6 stamps down as its shockwave goes out.
	if _kind(die) == "d6" and style != &"fumble":
		var t := die.create_tween()
		var s := die.scale
		t.tween_property(die, "scale", s * Vector3(1.06, 0.9, 1.06), 0.06)
		t.tween_property(die, "scale", s, 0.3).set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)


## Crit / max / fumble extras on top of the upgraded hit: light, the set's own burst, a hop or squash, the sting.
func _celebrate(kind: StringName, die: Node3D) -> void:
	if _celebrated.has(die.get_instance_id()):
		return
	_celebrated[die.get_instance_id()] = true
	var effects: Dictionary = _set_of(die).get("effects", {})
	var a: Dictionary = tunables.get("audio", {})
	var ids: Dictionary = a.get("ids", {})
	var at := die.global_position
	var radius := _radius(die)
	var reduced := is_reduced_motion()
	var lights := bool(_tier().get("lights", true))
	var flashes := lights and not is_reduced_flashes()
	var shines := glows(die)
	# With outcome reveals, the natural 20 / 1 stings play there (fanfare / groan) instead of here.
	var stings := not _has_outcomes
	if kind == &"fumble":
		var fk := String(effects.get("fumble", "smoke"))
		var fc: Color = FUMBLE_COLORS.get(fk, FUMBLE_COLORS["none"])
		var cfg: Dictionary = tunables.get("fumble", {})
		# With outcome reveals a natural 1 darkens instead (a light would brighten the die it should dim).
		if flashes and not _has_outcomes:
			_one_shot(DiceFx.flash_light(fx_root, at + Vector3(0, 0.5, 0), fc, float(cfg.get("light_energy", 2.6)), float(cfg.get("light_seconds", 1.1)), 2.6), true)
		if not reduced:
			match fk:
				"crack":
					_one_shot(DiceFx.crack(fx_root, Vector3(at.x, _floor_y(), at.z), radius * 5.0), true)
					_one_shot(DiceFx.burst(fx_root, at, "crack", fc, 1.0), true)
				"fizzle":
					_one_shot(DiceFx.burst(fx_root, at + Vector3(0, radius, 0), "fizzle", fc, 1.0), true)
					_one_shot(DiceFx.burst(fx_root, at, "smoke", fc, 0.5), true)
				"smoke":
					_one_shot(DiceFx.burst(fx_root, at, "smoke", fc, 1.0), true)
			var t := die.create_tween()
			var s := die.scale
			t.tween_property(die, "scale", s * Vector3(1.1, 0.84, 1.1), 0.1)
			t.tween_property(die, "scale", s, 0.45).set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)
		if stings:
			_play(ids.get("fumble", []), at, 0.0, 1.0, "")
		return
	var ck := String(effects.get("crit", "golden_burst"))
	var cc: Color = CRIT_COLORS.get(ck, CRIT_COLORS["none"])
	var cfg2: Dictionary = tunables.get("crit", {})
	var strength := float(cfg2.get("burst_strength", 1.0)) * (0.75 if kind == &"max" else 1.0)
	if flashes:
		_one_shot(DiceFx.flash_light(fx_root, at + Vector3(0, 0.7, 0), cc, float(cfg2.get("light_energy", 7.5)) * (0.7 if kind == &"max" else 1.0), float(cfg2.get("light_seconds", 1.6)), float(cfg2.get("light_range", 4.0))), true)
	if not reduced:
		match ck:
			"golden_burst":
				_one_shot(DiceFx.burst(fx_root, at, "golden_burst", cc, strength), true)
			"arcane_nova":
				_one_shot(DiceFx.burst(fx_root, at, "arcane_nova", cc, strength), true)
			"fireworks":
				for k in range(3):
					var tw := fx_root.create_tween()
					tw.tween_interval(0.18 * k)
					var offset := Vector3(randf_range(-0.3, 0.3), 0.2 * k, randf_range(-0.3, 0.3))
					tw.tween_callback(func() -> void: _one_shot(DiceFx.burst(fx_root, at + offset, "fireworks", cc, strength * 0.8), true))
			"inferno":
				_one_shot(DiceFx.burst(fx_root, at, "inferno", cc, strength), true)
				_one_shot(DiceFx.burst(fx_root, at, "sparks", Color(1.0, 0.6, 0.25), strength * 0.6), true)
		var base := die.position
		var lift := radius * float(cfg2.get("bounce_radii", 1.5))
		var t2 := die.create_tween()
		t2.tween_property(die, "position", base + Vector3(0, lift, 0), 0.22).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		t2.tween_property(die, "position", base, 0.55).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)
	# Only the DM's dice light up from inside.
	if shines and die.has_method("set_flash"):
		var gt := die.create_tween()
		gt.tween_method(func(v: float) -> void: _flash(die, v), 1.0, 0.0, 0.4 if reduced else 1.8)
	# A max face keeps its own sting: outcome reveals only voice natural 20s and 1s.
	if stings or kind == &"max":
		_play(ids.get("max" if kind == &"max" else "crit", []), at, 0.0, 1.0, "")


func _popup(die: Node3D, value: int, text: String, kept: bool, style: StringName) -> void:
	var roller := _roller(die)
	# The callbacks below hold the die's id and sum, not the die: it may be gone before its number lands.
	var id := die.get_instance_id()
	var sum := _sum_value(die, value)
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
	l.position = (screen - l.size * 0.5).round()
	_popups[die.get_instance_id()] = l
	_style_popup(l, style, kept)
	var rise := float(p.get("rise_px", 46))
	var t := l.create_tween()
	if reduced:
		l.modulate.a = 0.0
		t.tween_property(l, "modulate:a", 1.0, 0.1)
		t.tween_interval(float(p.get("hold", 0.5)) + 0.3)
		t.tween_property(l, "modulate:a", 0.0, 0.2)
		t.tween_callback(func() -> void: _arrive(l, id, roller, sum, kept))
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
	t.tween_callback(func() -> void: _arrive(l, id, roller, sum, kept))


func _arrive(l: Label, id: int, roller: String, sum: int, kept: bool) -> void:
	if ribbon != null and is_instance_valid(ribbon):
		ribbon.note_die(roller, sum, kept)
	_popups.erase(id)
	if is_instance_valid(l):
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


func _prune_hits() -> void:
	for i in range(_hits.size() - 1, -1, -1):
		var alive := false
		for n: Variant in _hits[i]:
			if is_instance_valid(n) and not (n as Node).is_queued_for_deletion():
				alive = true
				break
		if not alive:
			_hits.remove_at(i)


func _live_lights() -> int:
	var n := 0
	for c: Node in fx_root.get_children():
		if c is OmniLight3D and not c.is_queued_for_deletion():
			n += 1
	return n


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


## Where floor effects lie: the tray floor, lifted to the tips of the felt's pile when the board shows one (among
## the fibres a shadow, ring or caustic is cut into grain that shimmers as the camera moves).
func _floor_y() -> float:
	if tray == null or not tray.is_inside_tree():
		return 0.0
	return tray.global_position.y + _pile_top()


## Height of the felt's pile (DiceBoard, Medium and up), looked up once a frame; 0 for flat cloth.
func _pile_top() -> float:
	var frame := Engine.get_process_frames()
	if frame == _pile_frame:
		return _pile_height
	_pile_frame = frame
	_pile_height = 0.0
	var b: Variant = tray.get("board")
	if b is DiceBoard and is_instance_valid(b) and (b as DiceBoard).pile_layers() > 0:
		_pile_height = 0.024
		var m: Variant = (b as DiceBoard).get("pile_material")
		if m is ShaderMaterial:
			var h: Variant = (m as ShaderMaterial).get_shader_parameter("pile")
			if h is float:
				_pile_height = float(h)
	return _pile_height


## The direction the key light shines in: the stage's key light when the tray sits in a DiceStage, else the
## strongest shadowed sun in the scene, else a fixed high sun.
func _light_dir() -> Vector3:
	if not is_instance_valid(_key_light) and not _light_searched:
		_light_searched = true
		_key_light = _find_key_light()
	if is_instance_valid(_key_light) and _key_light.is_inside_tree():
		return -_key_light.global_transform.basis.z
	return FALLBACK_SUN.normalized()


func _find_key_light() -> DirectionalLight3D:
	var n: Node = tray
	while n != null:
		var kl: Variant = n.get("key_light")
		if kl is DirectionalLight3D:
			return kl as DirectionalLight3D
		n = n.get_parent()
	if tray != null and tray.is_inside_tree():
		for l: Node in tray.get_tree().root.find_children("*", "DirectionalLight3D", true, false):
			if (l as DirectionalLight3D).shadow_enabled:
				return l as DirectionalLight3D
	return null


func _autoload(node_name: StringName) -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return null
	return tree.root.get_node_or_null(NodePath(String(node_name)))


static func _is_ember_set(set_data: Dictionary) -> bool:
	if String(set_data.get("model", "")) == EMBER_MODEL:
		return true
	return String((set_data.get("effects", {}) as Dictionary).get("trail", "")) == "embers"


static func _id_of(entry: Dictionary) -> int:
	return int(entry.get("id", 0))


## A 1 or the top face: the tray may call it a crit, max or fumble.
func _is_extreme(die: Node3D, value: int) -> bool:
	return value <= 1 or value >= int(MAX_FACE.get(_kind(die), 20))


# ------------------------------------------------------------------------------------------------ die fields
# The tray contract gives DieVisual roller_id, kept, value, dice_set and glows; until a field exists we fall back
# to node metadata of the same name, so stand-ins and older trays still work.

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


static func _kind(die: Node3D) -> String:
	return String(_field(die, "kind", "d20"))


static func _set_of(die: Node3D) -> Dictionary:
	var s: Variant = _field(die, "dice_set", {})
	return s if s is Dictionary else {}


static func _radius(die: Node3D) -> float:
	return maxf(float(_field(die, "radius_world", 0.28)), 0.05)


func _glow(die: Node3D) -> Color:
	var set_data := _set_of(die)
	return DiceStyle.color(DiceSet.style_for(set_data, _kind(die)), "glow_color") if not set_data.is_empty() else UiTokens.ACCENT


func _body_tint(die: Node3D) -> Color:
	var set_data := _set_of(die)
	return DiceStyle.color(DiceSet.style_for(set_data, _kind(die)), "primary") if not set_data.is_empty() else Color(0.8, 0.8, 0.8)


## The colours a die's effects use: its two most vivid style colours (raised so additive light shows) and its
## darkest for smoke and broken rings.
func _palette(die: Node3D) -> Dictionary:
	var set_data := _set_of(die)
	if set_data.is_empty():
		return {"main": UiTokens.ACCENT, "second": Color.WHITE, "dark": Color(0.08, 0.07, 0.09)}
	var style := DiceSet.style_for(set_data, _kind(die))
	var colors: Array[Color] = []
	for key: String in ["primary", "secondary", "ink", "glow_color"]:
		if key == "glow_color" and not glows(die):
			continue
		colors.append(DiceStyle.color(style, key))
	var ranked := colors.duplicate()
	ranked.sort_custom(func(a: Color, b: Color) -> bool: return a.v * (0.4 + a.s) > b.v * (0.4 + b.s))
	var darkest := colors[0]
	for c: Color in colors:
		if c.get_luminance() < darkest.get_luminance():
			darkest = c
	return {"main": _vivid(ranked[0]), "second": _vivid(ranked[1] if ranked.size() > 1 else ranked[0]), "dark": darkest.darkened(0.3)}


static func _vivid(c: Color) -> Color:
	return Color.from_hsv(c.h, minf(c.s * 1.1, 1.0), maxf(c.v, 0.85))


## What the number shows: the face label ("00", "0") when the die can say, else the value.
static func _label_of(die: Node3D, value: int) -> String:
	if die.has_method("top_entry"):
		var e: Variant = die.call("top_entry")
		if e is Dictionary and not (e as Dictionary).is_empty() and int((e as Dictionary).get("value", -1)) == value:
			return String((e as Dictionary).get("label", str(value)))
	return str(value)


## What a die adds to its roller's running sum: a percentile units die showing 0 counts 0, not 10.
static func _sum_value(die: Node3D, value: int) -> int:
	if _kind(die) == "d10" and _label_of(die, value) == "0":
		return 0
	return value
