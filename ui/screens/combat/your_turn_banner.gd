class_name YourTurnBanner
extends PanelContainer
## "Your turn, Brisky!" across the top of a player's screen when their turn starts (Phase 8). It slides
## and fades in, unless the player asked for reduced motion: then it just appears. It goes after a few
## seconds, or on a click.

const SHOW_FOR := 3.5

var title: Label
var _tween: Tween
var _shown_at := 0


func _init() -> void:
	theme_type_variation = &"Ornate"
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	var box := CombatUi.column(0)
	add_child(box)
	title = CombatUi.label("Your turn!", &"H1")
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)
	var sub := CombatUi.label("Your action, bonus action, movement and reaction are back.", &"Muted")
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(sub)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		dismiss()


func show_turn(who: String) -> void:
	title.text = "Your turn, %s!" % who if not who.is_empty() else "Your turn!"
	visible = true
	position.y = UiTokens.SPACE_7
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_shown_at = Time.get_ticks_msec()
	var stamp := _shown_at
	if UiTokens.reduce_motion():
		modulate.a = 1.0
	else:
		modulate.a = 0.0
		position.y = UiTokens.SPACE_4
		_tween = UiTokens.tween(self)
		_tween.set_parallel(true)
		_tween.tween_property(self, "modulate:a", 1.0, UiTokens.DUR_SLOW)
		_tween.tween_property(self, "position:y", float(UiTokens.SPACE_7), UiTokens.DUR_SLOW)
	if is_inside_tree():
		get_tree().create_timer(SHOW_FOR).timeout.connect(_auto_hide.bind(stamp))


func _auto_hide(stamp: int) -> void:
	if stamp == _shown_at:
		dismiss()


func dismiss() -> void:
	if not visible:
		return
	if _tween != null and _tween.is_valid():
		_tween.kill()
	var t := UiTokens.dur(UiTokens.DUR)
	if t <= 0.0:
		visible = false
		return
	_tween = UiTokens.tween(self)
	_tween.tween_property(self, "modulate:a", 0.0, t)
	_tween.tween_callback(hide)
