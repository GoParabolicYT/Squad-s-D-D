class_name CoachRibbon
extends PanelContainer
## The coach's hint, in a slim leather ribbon at the bottom of the screen: "It's your turn: plan it in Turns…"
## with "Do it", "How?" and ✕. It never nags:
## - at most one hint every GAP seconds (urgent ones, like a player waiting on the DM, after URGENT_GAP);
## - the same hint again only after REPEAT seconds; ✕ hides it for this session, right-click on ✕ for good;
## - it fades out on its own, and the whole coach has an off switch (Help ▸ Hints on or off).
## Feed it with `offer(hint)` (a Coach hint, or {}); `prefs` is the person's HelpPrefs.

signal action_requested(path: String)
signal topic_requested(id: String)

const GAP := 25.0
const URGENT_GAP := 8.0
const REPEAT := 180.0

var prefs: HelpPrefs = HelpPrefs.new("")
var current: Dictionary = {}
var text_label: Label
var do_button: Button
var how_button: Button
var close_button: Button

var _clock := 0.0
var _last_shown := -1000.0
var _shown_at: Dictionary[String, float] = {}
var _dismissed: Dictionary[String, bool] = {}
var _left := 0.0


func _init() -> void:
	name = "CoachRibbon"
	theme_type_variation = &"HudTray"
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", UiTokens.SPACE_2)
	add_child(row)
	var spark := Label.new()
	spark.text = "✦"
	spark.add_theme_color_override(&"font_color", UiTokens.GOLD_BRIGHT)
	spark.tooltip_text = "A hint from Lantern. Turn hints off in Help (F1)."
	spark.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_child(spark)
	text_label = Label.new()
	text_label.name = "HintText"
	text_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text_label.custom_minimum_size.x = 380
	text_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text_label.add_theme_font_size_override(&"font_size", UiTokens.SIZE_SMALL)
	row.add_child(text_label)
	do_button = Screen.button("Do it", &"PrimaryButton", func() -> void: action_requested.emit(String(current.get("action", ""))))
	do_button.name = "HintDoIt"
	do_button.tooltip_text = "Does it for you."
	do_button.custom_minimum_size.y = 32
	row.add_child(do_button)
	how_button = Screen.button("How?", &"FlatButton", func() -> void: topic_requested.emit(String(current.get("topic", ""))))
	how_button.name = "HintHow"
	how_button.tooltip_text = "Opens the step-by-step guide in Help (F1)."
	how_button.custom_minimum_size.y = 32
	row.add_child(how_button)
	close_button = Screen.button("✕", &"FlatButton", dismiss)
	close_button.name = "HintClose"
	close_button.tooltip_text = "Hide this hint. Right-click: never show this one again."
	close_button.custom_minimum_size = Vector2(32, 32)
	close_button.gui_input.connect(_on_close_input)
	row.add_child(close_button)


## Offers a hint (or {} for none). Shows it if the rules allow. `now` is for tests (seconds).
func offer(hint: Dictionary, now: float = -1.0) -> bool:
	var t := _clock if now < 0.0 else now
	if hint.is_empty() or not prefs.hints_on:
		return false
	var id := String(hint.get("id", ""))
	if id.is_empty() or _dismissed.has(id) or prefs.muted.has(_base(id)):
		return false
	if visible and String(current.get("id", "")) == id:
		return false
	var gap := URGENT_GAP if bool(hint.get("urgent", false)) else GAP
	if t - _last_shown < gap:
		return false
	if t - float(_shown_at.get(id, -1000.0)) < REPEAT:
		return false
	current = hint
	_shown_at[id] = t
	_last_shown = t
	_left = float(hint.get("seconds", 12.0))
	text_label.text = String(hint.get("text", ""))
	var action := String(hint.get("action", ""))
	do_button.visible = not action.is_empty() and ActionCatalog.available(Actions.catalog().find(action), Actions.context())
	how_button.visible = not String(hint.get("topic", "")).is_empty()
	visible = true
	if not UiTokens.reduce_motion():
		modulate.a = 0.0
		UiTokens.tween(self).tween_property(self, "modulate:a", 1.0, UiTokens.DUR)
	return true


## Hides the hint and doesn't offer it again this session.
func dismiss() -> void:
	if not current.is_empty():
		_dismissed[String(current.get("id", ""))] = true
	_hide()


## Never shows this hint again (kept in the person's help settings).
func mute_current() -> void:
	if not current.is_empty():
		prefs.mute(_base(String(current.get("id", ""))))
	_hide()


func _hide() -> void:
	visible = false
	current = {}


func _process(delta: float) -> void:
	_clock += delta
	if visible:
		_left -= delta
		if _left <= 0.0:
			_hide()


func _on_close_input(e: InputEvent) -> void:
	var mb := e as InputEventMouseButton
	if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
		mute_current()
		Bus.toast("That hint won't show again. Hints can be turned off in Help (F1).", Bus.INFO)


## Per-turn hints ("my_turn:goblin_2") share one mute.
static func _base(id: String) -> String:
	return id.get_slice(":", 0)
