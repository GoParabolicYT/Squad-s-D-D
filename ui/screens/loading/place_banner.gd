class_name PlaceBanner
extends Control
## "You are now in: <place>": a short banner at the top of the screen once the travelling screen
## (SceneLoadingScreen) has faded out, so after a door, a follow-the-turn jump or a DM teleport nobody has to
## wonder where they are. Presentation only: it never reads game state, clicks pass through it, and it frees
## itself. Reduce motion makes it appear and go without fading. A newer banner replaces an older one.
##
##   var b := PlaceBanner.new()
##   b.open_in(get_tree())          # the app's loading layer, under dialogs and toasts
##   b.show_place("The Great Hall")

## Faded out (it frees itself next).
signal finished

const GROUP := &"lantern_place_banner"
const CAPS := "YOU ARE NOW IN"
const HOLD := 1.8       ## seconds fully shown (short: it sits over the DM's view of the map)
const FADE := 0.45      ## each way
const RISE := 14.0      ## pixels it settles down while fading in
const TOP := 44.0       ## gap above it
const MIN_WIDTH := 200.0
const MAX_WIDTH := 520.0

var _t := 0.0
var _panel: PanelContainer
var _caps: Label
var _title: Label


func _init() -> void:
	name = "PlaceBanner"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	visible = false
	modulate.a = 0.0
	set_process(false)
	add_to_group(GROUP)
	_panel = PanelContainer.new()
	_panel.name = "Card"
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(UiTokens.LEATHER, 0.88)
	sb.border_color = Color(UiTokens.GOLD, 0.75)
	sb.border_width_bottom = 2
	sb.set_corner_radius_all(6)
	sb.content_margin_left = 18.0
	sb.content_margin_right = 18.0
	sb.content_margin_top = 6.0
	sb.content_margin_bottom = 8.0
	sb.shadow_color = Color(0.0, 0.0, 0.0, 0.45)
	sb.shadow_size = 8
	_panel.add_theme_stylebox_override("panel", sb)
	add_child(_panel)
	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 0)
	_panel.add_child(box)
	var spaced := FontVariation.new()
	spaced.base_font = UiTokens.body_font()
	spaced.spacing_glyph = 3
	_caps = _label(spaced, 11, UiTokens.GOLD_BRIGHT)
	_caps.text = CAPS
	box.add_child(_caps)
	_title = _label(UiTokens.heading_font(), 24, UiTokens.TEXT)
	box.add_child(_title)
	resized.connect(_layout)


## Adds the banner to the app's loading layer (SceneLoadingScreen.LAYER_GROUP), below dialogs and toasts;
## without that layer, on top of the window. Any banner still showing goes.
func open_in(tree: SceneTree) -> void:
	for old: Node in tree.get_nodes_in_group(GROUP):
		if old != self:
			old.queue_free()
	var host := tree.get_first_node_in_group(SceneLoadingScreen.LAYER_GROUP)
	if host == null:
		tree.root.add_child(self)
		return
	host.add_child(self)
	host.move_child(self, 0)


## Shows "YOU ARE NOW IN" over `place` (a player-safe name), then fades away on its own.
func show_place(place: String) -> void:
	var t := place.strip_edges()
	_title.text = (t.left(1).to_upper() + t.substr(1)) if not t.is_empty() else "Somewhere new"
	_t = 0.0
	visible = true
	modulate.a = 1.0 if UiTokens.dur(FADE) <= 0.0 else 0.0
	set_process(true)
	_layout()


## The place line on show ("" before show_place).
func title_text() -> String:
	return _title.text


## Seconds from show_place until it has gone.
func lifetime() -> float:
	return UiTokens.dur(FADE) * 2.0 + HOLD


func _process(delta: float) -> void:
	_t += delta
	var fade := UiTokens.dur(FADE)
	var a := 1.0
	if fade > 0.0:
		if _t < fade:
			a = smoothstep(0.0, 1.0, _t / fade)
		elif _t > fade + HOLD:
			a = 1.0 - smoothstep(0.0, 1.0, (_t - fade - HOLD) / fade)
	modulate.a = a
	_layout()
	if _t >= lifetime():
		set_process(false)
		visible = false
		finished.emit()
		queue_free()


func _layout() -> void:
	if _panel == null:
		return
	var want := _panel.get_combined_minimum_size()
	var w := clampf(want.x, MIN_WIDTH, minf(MAX_WIDTH, maxf(MIN_WIDTH, size.x - 32.0)))
	_panel.size = Vector2(w, want.y)
	var fade := UiTokens.dur(FADE)
	var settle := (1.0 - smoothstep(0.0, 1.0, _t / fade)) * RISE if fade > 0.0 and _t < fade else 0.0
	_panel.position = Vector2(floorf((size.x - w) * 0.5), TOP - settle)


static func _label(font: Font, font_size: int, color: Color) -> Label:
	var l := Label.new()
	l.add_theme_font_override("font", font)
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_shadow_color", Color(0.02, 0.016, 0.03, 0.8))
	l.add_theme_constant_override("shadow_offset_y", 2)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l
