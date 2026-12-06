class_name ThemeFactory
extends RefCounted
## Builds Lantern's Theme from UiTokens, in code, so every colour has one source.
##
## Type variations (set `theme_type_variation` on a control):
##   Buttons:  PrimaryButton (the one main action), FlatButton, DangerButton, MenuTile (main-menu choices),
##             MenuItem (quiet main/pause-menu entries), Segment (one choice in a SegmentedControl),
##             IconButton (square, for the HUD's menu button)
##   Labels:   Display, H1, H2, H3, Muted, Caption, Value (big accent number), Mono, Banner (gold small caps)
##   Panels:   Card, Sunken, Toast, TopBar, Chip, Ornate (gilt-edged card), HudBar and HudTray (the table's
##             leather chrome), Badge, SegmentTrack
##   Inputs:   CodeInput (the big join-code box)
##
## The look: night-blue surfaces, parchment text, gold leaf on what matters, leather for the table's chrome.
## Hovered buttons catch the light (a soft gold glow); pressed ones sink. UiFeedback adds the motion and
## sounds; OrnateFrame draws the corner filigree that a StyleBox can't.

const VARIATIONS := {
	"PrimaryButton": "Button", "FlatButton": "Button", "DangerButton": "Button", "MenuTile": "Button",
	"MenuItem": "Button", "Segment": "Button", "IconButton": "Button",
	"Display": "Label", "H1": "Label", "H2": "Label", "H3": "Label", "Muted": "Label", "Caption": "Label", "Value": "Label", "Mono": "Label",
	"Banner": "Label",
	"CodeInput": "LineEdit",
	"Card": "PanelContainer", "Sunken": "PanelContainer", "Toast": "PanelContainer", "TopBar": "PanelContainer", "Chip": "PanelContainer",
	"Ornate": "PanelContainer", "HudBar": "PanelContainer", "HudTray": "PanelContainer", "Badge": "PanelContainer", "SegmentTrack": "PanelContainer",
}


static func build(high_contrast: bool = false) -> Theme:
	var p := UiTokens.palette(high_contrast)
	var t := Theme.new()
	var body := UiTokens.body_font()
	var heading := UiTokens.heading_font()
	t.default_font = body
	t.default_font_size = UiTokens.SIZE_BODY
	for variation: String in VARIATIONS:
		t.set_type_variation(variation, VARIATIONS[variation])

	_labels(t, p, heading)
	_panels(t, p)
	_buttons(t, p, heading)
	_inputs(t, p)
	_tabs(t, p)
	_misc(t, p)
	_table_chrome(t, p, heading)
	_icons(t, p)
	return t


## A soft glow around a box: StyleBoxFlat's shadow with no offset, in the given colour.
static func glow(sb: StyleBoxFlat, color: Color, size: int = 12) -> StyleBoxFlat:
	sb.shadow_color = color
	sb.shadow_size = size
	sb.shadow_offset = Vector2.ZERO
	return sb


static func box(bg: Color, border: Color = Color.TRANSPARENT, radius: int = UiTokens.RADIUS_M, border_width: int = 0, pad_h: int = UiTokens.SPACE_4, pad_v: int = UiTokens.SPACE_2) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_width)
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = pad_h
	sb.content_margin_right = pad_h
	sb.content_margin_top = pad_v
	sb.content_margin_bottom = pad_v
	sb.anti_aliasing = true
	return sb


static func _focus(p: Dictionary[String, Color], radius: int = UiTokens.RADIUS_M) -> StyleBoxFlat:
	var sb := box(Color.TRANSPARENT, p["focus"], radius, 2)
	sb.draw_center = false
	sb.set_expand_margin_all(3)
	return sb


static func _labels(t: Theme, p: Dictionary[String, Color], heading: Font) -> void:
	t.set_color("font_color", "Label", p["text"])
	t.set_color("font_shadow_color", "Label", Color(0, 0, 0, 0))
	t.set_constant("line_spacing", "Label", 3)
	var sizes := {"Display": UiTokens.SIZE_DISPLAY, "H1": UiTokens.SIZE_H1, "H2": UiTokens.SIZE_H2, "H3": UiTokens.SIZE_H3}
	for v: String in sizes:
		t.set_font("font", v, heading)
		t.set_font_size("font_size", v, int(sizes[v]))
	t.set_font("font", "Display", UiTokens.display_font())
	t.set_color("font_color", "Display", p["accent"])
	t.set_color("font_shadow_color", "Display", Color(0.9, 0.55, 0.2, 0.35))
	t.set_constant("shadow_outline_size", "Display", 18)
	t.set_constant("shadow_offset_x", "Display", 0)
	t.set_constant("shadow_offset_y", "Display", 0)
	t.set_color("font_color", "Muted", p["text_muted"])
	t.set_color("font_color", "Caption", p["text_faint"])
	t.set_font_size("font_size", "Caption", UiTokens.SIZE_CAPTION)
	t.set_font("font", "Value", heading)
	t.set_font_size("font_size", "Value", UiTokens.SIZE_DISPLAY)
	t.set_color("font_color", "Value", p["accent"])
	t.set_font("font", "Mono", UiTokens.mono_font())
	t.set_font_size("font_size", "Mono", UiTokens.SIZE_SMALL)
	t.set_color("font_color", "Mono", p["text_muted"])
	t.set_font("font", "Banner", UiTokens.banner_font())
	t.set_font_size("font_size", "Banner", UiTokens.SIZE_CAPTION)
	t.set_color("font_color", "Banner", p["gold"])


static func _panels(t: Theme, p: Dictionary[String, Color]) -> void:
	t.set_stylebox("panel", "Panel", box(p["bg"], Color.TRANSPARENT, 0))
	t.set_stylebox("panel", "PanelContainer", box(p["surface"], p["border"], UiTokens.RADIUS_M, 1, UiTokens.SPACE_4, UiTokens.SPACE_4))
	var card := box(p["surface"], p["border"], UiTokens.RADIUS_L, 1, UiTokens.SPACE_5, UiTokens.SPACE_5)
	card.shadow_color = Color(0, 0, 0, 0.35)
	card.shadow_size = 18
	card.shadow_offset = Vector2(0, 6)
	t.set_stylebox("panel", "Card", card)
	t.set_stylebox("panel", "Sunken", box(p["surface_sunken"], p["border"], UiTokens.RADIUS_M, 1, UiTokens.SPACE_3, UiTokens.SPACE_3))
	var toast := box(p["surface_raised"], p["border_strong"], UiTokens.RADIUS_M, 1, UiTokens.SPACE_3, UiTokens.SPACE_3)
	toast.shadow_color = Color(0, 0, 0, 0.45)
	toast.shadow_size = 14
	toast.shadow_offset = Vector2(0, 4)
	t.set_stylebox("panel", "Toast", toast)
	var top := box(p["surface"], p["border"], 0, 0, UiTokens.SPACE_5, UiTokens.SPACE_2)
	top.border_width_bottom = 1
	t.set_stylebox("panel", "TopBar", top)
	t.set_stylebox("panel", "Chip", box(p["surface_raised"], p["border"], 99, 1, UiTokens.SPACE_3, UiTokens.SPACE_1))
	# Gilt-edged card: menus and dialogs that deserve a frame (OrnateFrame adds the corner filigree).
	var ornate := box(Color(p["surface"], 0.94), Color(p["gold_deep"], 0.9), UiTokens.RADIUS_M, 1, UiTokens.SPACE_6, UiTokens.SPACE_6)
	ornate.shadow_color = Color(0, 0, 0, 0.55)
	ornate.shadow_size = 28
	ornate.shadow_offset = Vector2(0, 10)
	t.set_stylebox("panel", "Ornate", ornate)
	t.set_stylebox("panel", "Badge", box(Color(p["gold_deep"], 0.25), Color(p["gold"], 0.7), 99, 1, UiTokens.SPACE_3, 3))
	t.set_stylebox("panel", "SegmentTrack", box(p["surface_sunken"], p["border"], UiTokens.RADIUS_M, 1, 3, 3))


static func _button_set(t: Theme, type: String, normal: Color, hover: Color, pressed: Color, text: Color, text_hover: Color, border: Color, pad_h: int = UiTokens.SPACE_4, pad_v: int = 9, radius: int = UiTokens.RADIUS_M) -> void:
	var p_border := 1 if border.a > 0.0 else 0
	t.set_stylebox("normal", type, box(normal, border, radius, p_border, pad_h, pad_v))
	t.set_stylebox("hover", type, box(hover, border.lightened(0.15) if p_border else border, radius, p_border, pad_h, pad_v))
	t.set_stylebox("pressed", type, box(pressed, border, radius, p_border, pad_h, pad_v))
	t.set_stylebox("hover_pressed", type, box(pressed, border, radius, p_border, pad_h, pad_v))
	t.set_stylebox("disabled", type, box(Color(normal, normal.a * 0.45), Color(border, border.a * 0.5), radius, p_border, pad_h, pad_v))
	t.set_color("font_color", type, text)
	t.set_color("font_hover_color", type, text_hover)
	t.set_color("font_pressed_color", type, text_hover)
	t.set_color("font_hover_pressed_color", type, text_hover)
	t.set_color("font_focus_color", type, text_hover)
	t.set_color("font_disabled_color", type, Color(text, 0.4))
	t.set_color("icon_normal_color", type, text)
	t.set_color("icon_hover_color", type, text_hover)
	t.set_color("icon_pressed_color", type, text_hover)
	t.set_constant("h_separation", type, UiTokens.SPACE_2)


static func _buttons(t: Theme, p: Dictionary[String, Color], heading: Font) -> void:
	var text := p["text"]
	_button_set(t, "Button", p["surface_raised"], p["surface_raised"].lightened(0.08), p["surface"], text, text, p["border_strong"])
	t.set_stylebox("focus", "Button", _focus(p))
	# Hover catches the lamp light: a gold edge and a faint glow.
	t.set_stylebox("hover", "Button", glow(box(p["surface_raised"].lightened(0.08), Color(p["gold"], 0.75), UiTokens.RADIUS_M, 1, UiTokens.SPACE_4, 9), Color(p["gold"], 0.14), 8))
	_button_set(t, "PrimaryButton", p["accent"], p["accent_hover"], p["accent_pressed"], p["on_accent"], p["on_accent"], Color.TRANSPARENT)
	var primary := box(p["accent"], p["gold_deep"], UiTokens.RADIUS_M, 1, UiTokens.SPACE_4, 9)
	primary.border_width_bottom = 2  # a little depth: the gold sits on a darker edge
	t.set_stylebox("normal", "PrimaryButton", primary)
	t.set_stylebox("hover", "PrimaryButton", glow(box(p["accent_hover"], p["gold_bright"], UiTokens.RADIUS_M, 1, UiTokens.SPACE_4, 9), Color(p["accent"], 0.4), 14))
	t.set_font("font", "PrimaryButton", heading)
	_button_set(t, "FlatButton", Color(0, 0, 0, 0), Color(p["surface_raised"], 0.85), p["surface"], p["text_muted"], text, Color.TRANSPARENT, UiTokens.SPACE_3)
	_button_set(t, "DangerButton", p["danger"].darkened(0.55), p["danger"].darkened(0.4), p["danger"].darkened(0.65), p["danger"].lightened(0.25), Color.WHITE, p["danger"].darkened(0.2))
	# Main-menu tiles: big, left-aligned, a gold edge on hover and focus.
	var tile_pad := UiTokens.SPACE_5
	t.set_stylebox("normal", "MenuTile", box(Color(p["surface"], 0.82), p["border"], UiTokens.RADIUS_L, 1, tile_pad, UiTokens.SPACE_3))
	var tile_hover := box(Color(p["surface_raised"], 0.95), p["accent"], UiTokens.RADIUS_L, 1, tile_pad, UiTokens.SPACE_3)
	tile_hover.border_width_left = 4
	t.set_stylebox("hover", "MenuTile", tile_hover)
	t.set_stylebox("pressed", "MenuTile", box(p["surface_sunken"], p["accent_pressed"], UiTokens.RADIUS_L, 1, tile_pad, UiTokens.SPACE_3))
	t.set_stylebox("hover_pressed", "MenuTile", box(p["surface_sunken"], p["accent_pressed"], UiTokens.RADIUS_L, 1, tile_pad, UiTokens.SPACE_3))
	t.set_stylebox("disabled", "MenuTile", box(Color(p["surface"], 0.5), p["border"], UiTokens.RADIUS_L, 1, tile_pad, UiTokens.SPACE_3))
	t.set_stylebox("focus", "MenuTile", _focus(p, UiTokens.RADIUS_L))
	t.set_font("font", "MenuTile", heading)
	t.set_font_size("font_size", "MenuTile", UiTokens.SIZE_LARGE)
	t.set_stylebox("hover", "MenuTile", glow(tile_hover, Color(p["gold"], 0.16), 16))
	# Menu items: quiet text that turns gold, with a gilt rule drawn by MenuItemButton.
	var clear := box(Color.TRANSPARENT, Color.TRANSPARENT, UiTokens.RADIUS_S, 0, UiTokens.SPACE_5, UiTokens.SPACE_2)
	for state: String in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		t.set_stylebox(state, "MenuItem", clear)
	t.set_stylebox("focus", "MenuItem", _focus(p, UiTokens.RADIUS_S))
	t.set_font("font", "MenuItem", heading)
	t.set_font_size("font_size", "MenuItem", UiTokens.SIZE_LARGE)
	t.set_color("font_color", "MenuItem", p["text_muted"])
	t.set_color("font_hover_color", "MenuItem", p["gold_bright"])
	t.set_color("font_focus_color", "MenuItem", p["gold_bright"])
	t.set_color("font_pressed_color", "MenuItem", p["gold"])
	t.set_color("font_hover_pressed_color", "MenuItem", p["gold"])
	t.set_color("font_disabled_color", "MenuItem", Color(p["text_faint"], 0.5))
	# Segments sit on a SegmentTrack; the chosen one is gold (SegmentedControl slides a highlight behind).
	var seg_pad := UiTokens.SPACE_4
	for state: String in ["normal", "hover", "disabled"]:
		t.set_stylebox(state, "Segment", box(Color.TRANSPARENT, Color.TRANSPARENT, UiTokens.RADIUS_S, 0, seg_pad, 7))
	t.set_stylebox("hover", "Segment", box(Color(p["surface_raised"], 0.9), Color.TRANSPARENT, UiTokens.RADIUS_S, 0, seg_pad, 7))
	t.set_stylebox("pressed", "Segment", box(Color.TRANSPARENT, Color.TRANSPARENT, UiTokens.RADIUS_S, 0, seg_pad, 7))
	t.set_stylebox("hover_pressed", "Segment", box(Color.TRANSPARENT, Color.TRANSPARENT, UiTokens.RADIUS_S, 0, seg_pad, 7))
	t.set_stylebox("focus", "Segment", _focus(p, UiTokens.RADIUS_S))
	t.set_color("font_color", "Segment", p["text_muted"])
	t.set_color("font_hover_color", "Segment", p["text"])
	t.set_color("font_focus_color", "Segment", p["text"])
	t.set_color("font_pressed_color", "Segment", p["on_accent"])
	t.set_color("font_hover_pressed_color", "Segment", p["on_accent"])
	t.set_color("font_disabled_color", "Segment", Color(p["text_faint"], 0.45))
	# Square icon button (the HUD's menu button).
	_button_set(t, "IconButton", Color(p["leather_raised"], 0.9), p["leather_raised"].lightened(0.1), p["leather"], p["gold"], p["gold_bright"], Color(p["gold_deep"], 0.8), UiTokens.SPACE_3, UiTokens.SPACE_2)
	t.set_stylebox("hover", "IconButton", glow(box(p["leather_raised"].lightened(0.1), p["gold"], UiTokens.RADIUS_M, 1, UiTokens.SPACE_3, UiTokens.SPACE_2), Color(p["gold"], 0.2), 10))
	t.set_stylebox("focus", "IconButton", _focus(p))


static func _inputs(t: Theme, p: Dictionary[String, Color]) -> void:
	for type: String in ["LineEdit", "TextEdit"]:
		t.set_stylebox("normal", type, box(p["surface_sunken"], p["border_strong"], UiTokens.RADIUS_M, 1, UiTokens.SPACE_3, 9))
		t.set_stylebox("focus", type, box(Color.TRANSPARENT, p["focus"], UiTokens.RADIUS_M, 2, UiTokens.SPACE_3, 9))
		t.set_stylebox("read_only", type, box(p["surface"], p["border"], UiTokens.RADIUS_M, 1, UiTokens.SPACE_3, 9))
		t.set_color("font_color", type, p["text"])
		t.set_color("font_placeholder_color", type, p["text_faint"])
		t.set_color("caret_color", type, p["accent"])
		t.set_color("selection_color", type, Color(p["accent"], 0.35))
	t.set_font("font", "CodeInput", UiTokens.mono_font())
	t.set_font_size("font_size", "CodeInput", UiTokens.SIZE_H2)
	t.set_stylebox("normal", "CodeInput", box(p["surface_sunken"], p["border_strong"], UiTokens.RADIUS_M, 2, UiTokens.SPACE_4, UiTokens.SPACE_3))
	t.set_stylebox("focus", "CodeInput", box(Color.TRANSPARENT, p["accent"], UiTokens.RADIUS_M, 2, UiTokens.SPACE_4, UiTokens.SPACE_3))
	# Option buttons look like buttons, with a popup that matches.
	_button_set(t, "OptionButton", p["surface_raised"], p["surface_raised"].lightened(0.08), p["surface"], p["text"], p["text"], p["border_strong"])
	t.set_stylebox("focus", "OptionButton", _focus(p))
	t.set_stylebox("panel", "PopupMenu", box(p["surface_raised"], p["border_strong"], UiTokens.RADIUS_M, 1, UiTokens.SPACE_1, UiTokens.SPACE_1))
	t.set_stylebox("hover", "PopupMenu", box(Color(p["accent"], 0.18), Color.TRANSPARENT, UiTokens.RADIUS_S, 0))
	t.set_color("font_color", "PopupMenu", p["text"])
	t.set_color("font_hover_color", "PopupMenu", p["text"])
	t.set_constant("v_separation", "PopupMenu", UiTokens.SPACE_3)
	for type: String in ["CheckBox", "CheckButton"]:
		var clear := box(Color.TRANSPARENT, Color.TRANSPARENT, UiTokens.RADIUS_M, 0, UiTokens.SPACE_1, 6)
		for state: String in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
			t.set_stylebox(state, type, clear)
		t.set_stylebox("focus", type, _focus(p))
		t.set_color("font_color", type, p["text"])
		t.set_color("font_hover_color", type, p["text"])
		t.set_color("font_pressed_color", type, p["text"])
		t.set_color("font_hover_pressed_color", type, p["text"])
		t.set_color("font_focus_color", type, p["text"])
		t.set_constant("h_separation", type, UiTokens.SPACE_2)
	# Sliders: a thin track, a gold fill.
	var track := box(p["surface_sunken"], p["border"], 3, 1, 0, 3)
	t.set_stylebox("slider", "HSlider", track)
	t.set_stylebox("grabber_area", "HSlider", box(p["accent"], Color.TRANSPARENT, 3, 0, 0, 3))
	t.set_stylebox("grabber_area_highlight", "HSlider", box(p["accent_hover"], Color.TRANSPARENT, 3, 0, 0, 3))
	t.set_stylebox("focus", "HSlider", _focus(p, 6))


static func _tabs(t: Theme, p: Dictionary[String, Color]) -> void:
	t.set_stylebox("panel", "TabContainer", box(p["surface"], p["border"], UiTokens.RADIUS_L, 1, UiTokens.SPACE_5, UiTokens.SPACE_5))
	for type: String in ["TabContainer", "TabBar"]:
		var selected := box(p["surface"], p["accent"], UiTokens.RADIUS_M, 0, UiTokens.SPACE_5, UiTokens.SPACE_3)
		selected.border_width_bottom = 3
		selected.corner_radius_bottom_left = 0
		selected.corner_radius_bottom_right = 0
		t.set_stylebox("tab_selected", type, selected)
		t.set_stylebox("tab_unselected", type, box(Color.TRANSPARENT, Color.TRANSPARENT, UiTokens.RADIUS_M, 0, UiTokens.SPACE_5, UiTokens.SPACE_3))
		t.set_stylebox("tab_hovered", type, box(Color(p["surface_raised"], 0.7), Color.TRANSPARENT, UiTokens.RADIUS_M, 0, UiTokens.SPACE_5, UiTokens.SPACE_3))
		t.set_stylebox("tab_focus", type, _focus(p))
		t.set_color("font_selected_color", type, p["text"])
		t.set_color("font_unselected_color", type, p["text_muted"])
		t.set_color("font_hovered_color", type, p["text"])
		t.set_font_size("font_size", type, UiTokens.SIZE_LARGE)


static func _misc(t: Theme, p: Dictionary[String, Color]) -> void:
	var tip := box(p["surface_raised"], p["border_strong"], UiTokens.RADIUS_M, 1, UiTokens.SPACE_3, UiTokens.SPACE_2)
	tip.shadow_color = Color(0, 0, 0, 0.4)
	tip.shadow_size = 10
	t.set_stylebox("panel", "TooltipPanel", tip)
	t.set_color("font_color", "TooltipLabel", p["text"])
	t.set_font_size("font_size", "TooltipLabel", UiTokens.SIZE_SMALL)
	t.set_stylebox("background", "ProgressBar", box(p["surface_sunken"], p["border"], 99, 1, 0, 4))
	t.set_stylebox("fill", "ProgressBar", box(p["accent"], Color.TRANSPARENT, 99, 0, 0, 4))
	t.set_color("font_color", "ProgressBar", p["text_muted"])
	var sep := StyleBoxLine.new()
	sep.color = p["border"]
	sep.thickness = 1
	t.set_stylebox("separator", "HSeparator", sep)
	t.set_constant("separation", "HSeparator", UiTokens.SPACE_3)
	for type: String in ["VScrollBar", "HScrollBar"]:
		t.set_stylebox("scroll", type, box(Color.TRANSPARENT, Color.TRANSPARENT, 99, 0, 3, 3))
		t.set_stylebox("grabber", type, box(Color(p["border_strong"], 0.8), Color.TRANSPARENT, 99, 0, 3, 3))
		t.set_stylebox("grabber_highlight", type, box(p["text_faint"], Color.TRANSPARENT, 99, 0, 3, 3))
		t.set_stylebox("grabber_pressed", type, box(p["text_muted"], Color.TRANSPARENT, 99, 0, 3, 3))
	t.set_color("default_color", "RichTextLabel", p["text"])
	t.set_constant("separation", "BoxContainer", UiTokens.SPACE_3)
	t.set_constant("separation", "HBoxContainer", UiTokens.SPACE_3)
	t.set_constant("separation", "VBoxContainer", UiTokens.SPACE_3)


## The table's chrome: dark leather bars and trays, edged in gold.
static func _table_chrome(t: Theme, p: Dictionary[String, Color], _heading: Font) -> void:
	var bar := box(Color(p["leather"], 0.94), Color(p["gold_deep"], 0.85), 0, 0, UiTokens.SPACE_4, UiTokens.SPACE_2)
	bar.border_width_bottom = 1
	bar.shadow_color = Color(0, 0, 0, 0.45)
	bar.shadow_size = 16
	bar.shadow_offset = Vector2(0, 4)
	t.set_stylebox("panel", "HudBar", bar)
	var tray := box(Color(p["leather"], 0.92), Color(p["gold_deep"], 0.85), UiTokens.RADIUS_L, 1, UiTokens.SPACE_4, UiTokens.SPACE_3)
	tray.shadow_color = Color(0, 0, 0, 0.5)
	tray.shadow_size = 20
	tray.shadow_offset = Vector2(0, 6)
	t.set_stylebox("panel", "HudTray", tray)


static func _icons(t: Theme, p: Dictionary[String, Color]) -> void:
	for type: String in ["CheckButton"]:
		t.set_icon("checked", type, IconPainter.toggle(true, false, p))
		t.set_icon("unchecked", type, IconPainter.toggle(false, false, p))
		t.set_icon("checked_disabled", type, IconPainter.toggle(true, true, p))
		t.set_icon("unchecked_disabled", type, IconPainter.toggle(false, true, p))
		t.set_icon("checked_mirrored", type, IconPainter.toggle(true, false, p))
		t.set_icon("unchecked_mirrored", type, IconPainter.toggle(false, false, p))
	t.set_icon("checked", "CheckBox", IconPainter.check(true, false, p))
	t.set_icon("unchecked", "CheckBox", IconPainter.check(false, false, p))
	t.set_icon("checked_disabled", "CheckBox", IconPainter.check(true, true, p))
	t.set_icon("unchecked_disabled", "CheckBox", IconPainter.check(false, true, p))
	t.set_icon("grabber", "HSlider", IconPainter.grabber(false, p))
	t.set_icon("grabber_highlight", "HSlider", IconPainter.grabber(true, p))
	t.set_icon("grabber_disabled", "HSlider", IconPainter.grabber(false, UiTokens.palette(false)))
	t.set_icon("arrow", "OptionButton", IconPainter.chevron(p))
