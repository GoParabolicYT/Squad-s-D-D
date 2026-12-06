class_name UiFeedbackService
extends Node
## Autoload `UiFeedback`: every control answers the player with motion and sound, without each screen
## wiring it up. It watches controls as they enter the tree:
## - buttons lift a little on hover or keyboard focus, sink when pressed, flash gold when they fire, and
##   wobble when a disabled one is clicked (with the "can't" sound, so it never feels dead);
## - switches, tabs, sliders, text boxes, dialogs, screens and toasts each get their sound.
## Sounds are AudioDirector's UI catalog ids (the `Audio` autoload, owned by the audio stream); while it
## isn't there, everything still moves and stays silent. Reduce motion turns the motion off, not the sound.
## Set metadata "fx_off" = true on a control to leave it alone.

const SOUNDS := {
	"hover": &"ui.hover", "click": &"ui.click", "toggle": &"ui.toggle", "toggle_off": &"ui.toggle_off", "open": &"ui.open", "close": &"ui.close",
	"tab": &"ui.tab", "toast": &"ui.toast", "error": &"ui.error", "success": &"ui.success", "notify": &"ui.notify",
	"type": &"ui.type", "drag": &"ui.drag", "drop": &"ui.drop",
}
## Smallest gap between two plays of the same sound, so a sweep across a menu or a slider drag ticks
## instead of buzzing.
const MIN_GAP_MS := {&"ui.hover": 45, &"ui.type": 55, &"ui.tab": 80, &"ui.click": 30}
## A control's own changes (a screen choosing its first tab, a value loaded into a slider) make no sound:
## only changes within this long after the player pressed something do.
const INPUT_WINDOW_MS := 600
## How much each kind of button grows on hover.
const LIFT := {&"": 1.02, &"PrimaryButton": 1.035, &"MenuTile": 1.015, &"DangerButton": 1.02, &"IconButton": 1.06, &"FlatButton": 1.0, &"Segment": 1.0, &"MenuItem": 1.0,
	&"HeroCard": 1.03, &"CastChip": 1.04, &"TableTile": 1.01}
const WIRED_META := &"_fx_wired"

var _last_played: Dictionary[StringName, int] = {}
var _last_input_ms := -100000


func _ready() -> void:
	get_tree().node_added.connect(_on_node_added)
	Bus.toast_requested.connect(_on_toast)
	Bus.screen_requested.connect(func(_id: StringName, _p: Dictionary) -> void: play_if_input(&"ui.open"))
	Bus.back_requested.connect(func() -> void: play_if_input(&"ui.close"))


func _input(event: InputEvent) -> void:
	if (event is InputEventMouseButton or event is InputEventKey) and event.is_pressed():
		_last_input_ms = Time.get_ticks_msec()


## Plays a UI sound by catalog id (see SOUNDS), respecting the per-sound gap.
func play(id: StringName) -> void:
	var now := Time.get_ticks_msec()
	var gap := int(MIN_GAP_MS.get(id, 25))
	if now - int(_last_played.get(id, -100000)) < gap:
		return
	_last_played[id] = now
	var audio := get_node_or_null(^"/root/Audio")
	if audio != null and audio.has_method(&"play_ui"):
		audio.call(&"play_ui", id)


## Plays only when the player just did something, so code changing a control stays quiet.
func play_if_input(id: StringName) -> void:
	if Time.get_ticks_msec() - _last_input_ms <= INPUT_WINDOW_MS:
		play(id)


## A gold flash on any control: used when something the player did lands (a value applied, a seat taken).
func flash(c: CanvasItem, strength: float = 0.35) -> void:
	if UiTokens.reduce_motion() or not is_instance_valid(c):
		return
	c.self_modulate = Color(1.0 + strength, 1.0 + strength * 0.8, 1.0 + strength * 0.3)
	UiTokens.tween(c).tween_property(c, "self_modulate", Color.WHITE, 0.35)


## A short shake: "no". Rotates around the centre, so containers don't fight it.
func wobble(c: Control) -> void:
	if UiTokens.reduce_motion() or not is_instance_valid(c):
		return
	c.pivot_offset = c.size * 0.5
	var tw := c.create_tween().set_trans(Tween.TRANS_SINE)
	for angle: float in [-2.2, 2.0, -1.4, 0.8, 0.0]:
		tw.tween_property(c, "rotation_degrees", angle, 0.05)


# ------------------------------------------------------------------------------------------------ wiring

func _on_node_added(node: Node) -> void:
	if node.has_meta(WIRED_META) or node.has_meta(&"fx_off"):
		return
	if node is BaseButton:
		_wire_button(node as BaseButton)
	elif node is Slider:
		var s := node as Slider
		s.value_changed.connect(func(_v: float) -> void: play_if_input(&"ui.type"))
		s.drag_started.connect(play.bind(&"ui.drag"))
		s.drag_ended.connect(func(_changed: bool) -> void: play(&"ui.drop"))
	elif node is TabBar:
		(node as TabBar).tab_changed.connect(func(_i: int) -> void: play_if_input(&"ui.tab"))
		(node as TabBar).tab_hovered.connect(func(_i: int) -> void: play(&"ui.hover"))
	elif node is LineEdit:
		(node as LineEdit).text_changed.connect(func(_t: String) -> void: play_if_input(&"ui.type"))
	elif node is Control and node.has_signal(&"closed") and node.has_method(&"open"):
		# A Modal, duck-typed: an autoload that names a project class (`is Modal`) drags the whole widget
		# script graph into Godot 4.7.2's exit leak (docs/adr/0006). Engine classes are fine.
		play(&"ui.open")
		# Modal's closed(accepted) has one argument; panels that also open and close (HelpBar, SheetPanel, the
		# dice tray) emit closed() with none: the default takes either.
		node.connect(&"closed", func(_accepted: Variant = null) -> void: play(&"ui.close"))
	else:
		return
	node.set_meta(WIRED_META, true)


func _wire_button(b: BaseButton) -> void:
	var c := b as Control
	c.resized.connect(func() -> void: c.pivot_offset = c.size * 0.5)
	c.mouse_entered.connect(_on_hover.bind(b, true))
	c.mouse_exited.connect(_on_hover.bind(b, false))
	c.focus_entered.connect(_on_hover.bind(b, true))
	c.focus_exited.connect(_on_hover.bind(b, false))
	b.button_down.connect(_on_down.bind(b))
	b.button_up.connect(_on_up.bind(b))
	if b is CheckButton or b is CheckBox:
		b.toggled.connect(func(on: bool) -> void: play_if_input(&"ui.toggle" if on else &"ui.toggle_off"))
	else:
		b.pressed.connect(_on_pressed.bind(b))
	c.gui_input.connect(_on_gui_input.bind(b))


func _lift(b: BaseButton) -> float:
	var v := (b as Control).theme_type_variation
	return float(LIFT.get(v, 1.02))


func _on_hover(b: BaseButton, inside: bool) -> void:
	if not is_instance_valid(b) or b.disabled:
		return
	if inside:
		play(&"ui.hover")
	_scale_to(b, _lift(b) if inside else 1.0, UiTokens.DUR_FAST)


func _on_down(b: BaseButton) -> void:
	_scale_to(b, 0.95, 0.06)


func _on_up(b: BaseButton) -> void:
	var hovered := b.is_hovered() or (b as Control).has_focus()
	if UiTokens.reduce_motion() or not is_instance_valid(b):
		return
	var tw := b.create_tween().set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_property(b, "scale", Vector2.ONE * (_lift(b) if hovered else 1.0), 0.22)


func _on_pressed(b: BaseButton) -> void:
	play(&"ui.toggle" if b.toggle_mode else &"ui.click")
	flash(b)


func _on_gui_input(event: InputEvent, b: BaseButton) -> void:
	var click := event as InputEventMouseButton
	if b.disabled and click != null and click.pressed and click.button_index == MOUSE_BUTTON_LEFT:
		play(&"ui.error")
		wobble(b)


func _scale_to(b: BaseButton, s: float, seconds: float) -> void:
	if UiTokens.reduce_motion() or not is_instance_valid(b):
		return
	var c := b as Control
	c.pivot_offset = c.size * 0.5
	UiTokens.tween(c).tween_property(c, "scale", Vector2.ONE * s, seconds)


func _on_toast(_text: String, kind: StringName, _label: String, _action: Callable) -> void:
	if kind == Bus.SUCCESS:
		play(&"ui.success")
	elif kind == Bus.WARNING or kind == Bus.ERROR:
		play(&"ui.error")
	else:
		play(&"ui.toast")
