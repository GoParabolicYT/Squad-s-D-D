class_name FactionWeb
extends Control
## The faction relationship web (campaign feature C4): factions around a circle, grouped by region, linked by
## ally (green), rival (red) and cooperation (blue) lines. Links the players don't know are dashed. Clicking
## a link selects it (`link_clicked`), so the DM can reveal it on its own.

signal link_clicked(id: String)

var nodes: Array = []    # [{"id", "name", "region"}]
var links: Array = []    # [{"id", "a", "b", "kind", "hidden": bool}]
var selected := ""

var _pos: Dictionary = {}


func _init() -> void:
	custom_minimum_size = Vector2(240, 220)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	mouse_filter = Control.MOUSE_FILTER_STOP


func show_web(node_list: Array, link_list: Array) -> void:
	nodes = node_list
	links = link_list
	nodes.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if String(a.get("region", "")) != String(b.get("region", "")):
			return String(a.get("region", "")) < String(b.get("region", ""))
		return String(a.get("name", "")) < String(b.get("name", "")))
	queue_redraw()


func _layout() -> void:
	_pos.clear()
	var n := nodes.size()
	if n == 0:
		return
	var c := size * 0.5
	var r := Vector2(maxf(size.x * 0.5 - 90.0, 30.0), maxf(size.y * 0.5 - 34.0, 30.0))
	for i in n:
		var a := -PI / 2.0 + TAU * float(i) / float(n)
		_pos[String((nodes[i] as Dictionary)["id"])] = c + Vector2(cos(a) * r.x, sin(a) * r.y)


func _draw() -> void:
	_layout()
	var font := get_theme_default_font()
	var fs := UiTokens.SIZE_SMALL
	for l: Variant in links:
		var ld: Dictionary = l
		var pa: Variant = _pos.get(String(ld["a"]))
		var pb: Variant = _pos.get(String(ld["b"]))
		if pa == null or pb == null:
			continue
		var col: Color = DmUi.KIND_COLORS.get(String(ld.get("kind", "")), UiTokens.TEXT_MUTED)
		var width := 3.0 if String(ld["id"]) == selected else 2.0
		if bool(ld.get("hidden", false)):
			draw_dashed_line(pa, pb, Color(col, 0.75), width, 8.0)
		else:
			draw_line(pa, pb, col, width, true)
	for nd: Variant in nodes:
		var d: Dictionary = nd
		var p: Vector2 = _pos[String(d["id"])]
		draw_circle(p, 9.0, UiTokens.SURFACE_RAISED)
		draw_arc(p, 9.0, 0, TAU, 24, UiTokens.ACCENT, 2.0, true)
		var name := String(d.get("name", d["id"]))
		var w := font.get_string_size(name, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var tx := clampf(p.x - w * 0.5, 2.0, size.x - w - 2.0)
		var ty := p.y + (26.0 if p.y >= size.y * 0.5 else -16.0)
		draw_string(font, Vector2(tx, ty), name, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, UiTokens.TEXT)


func _gui_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb == null or not mb.pressed or mb.button_index != MOUSE_BUTTON_LEFT:
		return
	var best := ""
	var best_d := 10.0
	for l: Variant in links:
		var ld: Dictionary = l
		var pa: Variant = _pos.get(String(ld["a"]))
		var pb: Variant = _pos.get(String(ld["b"]))
		if pa == null or pb == null:
			continue
		var q := Geometry2D.get_closest_point_to_segment(mb.position, pa, pb)
		var dist := q.distance_to(mb.position)
		if dist < best_d:
			best_d = dist
			best = String(ld["id"])
	if not best.is_empty():
		selected = best
		queue_redraw()
		link_clicked.emit(best)
		accept_event()
