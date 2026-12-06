class_name DmDock
extends Control
## The DM command center's docking area (Phase 9.2): columns of areas, each area a set of tabbed panels.
## - Drag a tab onto another area to move a panel (Godot's tab rearranging, shared across areas).
## - Drag the handles between columns and areas to resize.
## - Each area's menu (the button at the right of its tabs) pops the panel out into its own window, which
##   goes to a second monitor when there is one, moves it to another column, or closes it.
## A layout is plain JSON (see ui/screens/dm/data/dm_layouts.json):
##   {"columns": [{"width": 1.0, "areas": [{"height": 1.0, "tabs": ["session", "notes"], "current": 0}]}],
##    "popped": ["calendar"]}

signal layout_changed

const REARRANGE_GROUP := 1709
const POP_SIZE := Vector2i(520, 640)

var link: StoryLink

var _columns: HBoxContainer
var _panels: Dictionary = {}    # id -> DmPanel (docked or popped)
var _windows: Dictionary = {}   # id -> Window
var _cleanup_queued := false


func _init(l: StoryLink = null) -> void:
	link = l
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_columns = HBoxContainer.new()
	_columns.name = "Columns"
	_columns.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_columns.add_theme_constant_override("separation", 0)
	add_child(_columns)


# ------------------------------------------------------------------------------------------------ layouts

## Shows `layout`. Panels already open keep their state (and stay put if the layout still has them).
func apply_layout(layout: Dictionary) -> void:
	for id: StringName in _windows.keys():
		_dock_back(id, false)
	for id: StringName in _panels:
		var p: DmPanel = _panels[id]
		if p.get_parent() != null:
			p.get_parent().remove_child(p)
	for c in _columns.get_children():
		_columns.remove_child(c)
		c.queue_free()
	var used := {}
	var cols: Array = layout.get("columns", [])
	if cols.is_empty():
		cols = [{"width": 1.0, "areas": [{"height": 1.0, "tabs": ["session"]}]}]
	for ci in cols.size():
		var col: Dictionary = cols[ci]
		if ci > 0:
			_columns.add_child(_splitter(false))
		var col_box := _new_column(float(col.get("width", 1.0)))
		_columns.add_child(col_box)
		var areas: Array = col.get("areas", [])
		for ai in areas.size():
			var area: Dictionary = areas[ai]
			if ai > 0:
				col_box.add_child(_splitter(true))
			var tabs := _new_area(float(area.get("height", 1.0)))
			col_box.add_child(tabs)
			for raw: Variant in area.get("tabs", []):
				var id := StringName(String(raw))
				if used.has(id) or not DmPanelRegistry.has(id):
					continue
				var p := _panel(id)
				if p != null:
					used[id] = true
					_add_tab(tabs, p)
			if tabs.get_tab_count() > 0:
				tabs.current_tab = clampi(int(area.get("current", 0)), 0, tabs.get_tab_count() - 1)
	for raw: Variant in layout.get("popped", []):
		var id := StringName(String(raw))
		if not used.has(id) and DmPanelRegistry.has(id) and _panel(id) != null:
			used[id] = true
			pop_out(id)
	for id: StringName in _panels.keys():
		if not used.has(id):
			(_panels[id] as Node).queue_free()
			_panels.erase(id)
	_queue_cleanup()
	layout_changed.emit()


## The layout as it is now (sizes, tabs, the shown tab, popped-out panels).
func to_layout() -> Dictionary:
	var cols: Array = []
	for c in _columns.get_children():
		if not (c is VBoxContainer):
			continue
		var col := c as VBoxContainer
		var areas: Array = []
		for a in col.get_children():
			if not (a is TabContainer):
				continue
			var tabs := a as TabContainer
			var ids: Array = []
			for p in tabs.get_children():
				if p is DmPanel:
					ids.append(String((p as DmPanel).panel_id))
			if not ids.is_empty():
				areas.append({"height": snappedf(tabs.size_flags_stretch_ratio, 0.01), "tabs": ids, "current": maxi(tabs.current_tab, 0)})
		if not areas.is_empty():
			cols.append({"width": snappedf(col.size_flags_stretch_ratio, 0.01), "areas": areas})
	var popped: Array = []
	for id: StringName in _windows:
		popped.append(String(id))
	return {"columns": cols, "popped": popped}


func open_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for id: StringName in _panels:
		out.append(id)
	return out


func panel(id: StringName) -> DmPanel:
	return _panels.get(id)


func is_open(id: StringName) -> bool:
	return _panels.has(id)


## Shows a panel: brings its tab or window to the front, or opens it in the last area of the first column
## that has room (the main column when there's one).
func open_panel(id: StringName) -> void:
	if _windows.has(id):
		(_windows[id] as Window).grab_focus()
		return
	if _panels.has(id):
		_focus_tab(_panels[id])
		return
	var p := _panel(id)
	if p == null:
		return
	var target := _areas().back() as TabContainer if not _areas().is_empty() else null
	if target == null:
		apply_layout({"columns": [{"width": 1.0, "areas": [{"height": 1.0, "tabs": [String(id)]}]}]})
		return
	_add_tab(target, p)
	target.current_tab = target.get_tab_count() - 1
	layout_changed.emit()


func close_panel(id: StringName) -> void:
	if _windows.has(id):
		var w: Window = _windows[id]
		_windows.erase(id)
		w.queue_free()
	var p: DmPanel = _panels.get(id)
	if p != null:
		_panels.erase(id)
		if p.get_parent() != null:
			p.get_parent().remove_child(p)
		p.queue_free()
	_queue_cleanup()
	layout_changed.emit()


## Moves a panel into its own window (on the second monitor when there is one).
func pop_out(id: StringName) -> void:
	var p: DmPanel = _panels.get(id)
	if p == null or _windows.has(id):
		return
	if p.get_parent() != null:
		p.get_parent().remove_child(p)
	var w := Window.new()
	w.title = "Lantern: " + p.title
	w.size = POP_SIZE
	w.min_size = Vector2i(320, 240)
	w.wrap_controls = false
	if "force_native" in w and DisplayServer.has_feature(DisplayServer.FEATURE_SUBWINDOWS):
		w.set("force_native", true)  # a real OS window, even when dialogs are embedded
	var bg := PanelContainer.new()
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.add_theme_stylebox_override("panel", ThemeFactory.box(UiTokens.BG, Color.TRANSPARENT, 0, 0, UiTokens.SPACE_3, UiTokens.SPACE_3))
	w.add_child(bg)
	bg.add_child(p)
	_windows[id] = w
	w.close_requested.connect(_dock_back.bind(id, true))
	add_child(w)
	if is_inside_tree():
		w.theme = get_tree().root.theme
		var screens := DisplayServer.get_screen_count()
		var here := get_window().current_screen
		if screens > 1:
			w.current_screen = (here + 1) % screens
			var rect := DisplayServer.screen_get_usable_rect(w.current_screen)
			w.position = rect.position + (rect.size - POP_SIZE) / 2
		else:
			w.position = get_window().position + Vector2i(80 + 30 * _windows.size(), 80 + 30 * _windows.size())
	w.show()
	_queue_cleanup()
	layout_changed.emit()


func is_popped(id: StringName) -> bool:
	return _windows.has(id)


## Puts a popped-out panel back into the dock.
func _dock_back(id: StringName, announce: bool = true) -> void:
	var w: Window = _windows.get(id)
	if w == null:
		return
	_windows.erase(id)
	var p: DmPanel = _panels.get(id)
	if p != null and p.get_parent() != null:
		p.get_parent().remove_child(p)
	w.queue_free()
	if p != null and announce:
		var areas := _areas()
		if areas.is_empty():
			_panels.erase(id)
			p.queue_free()
		else:
			var target: TabContainer = areas.back()
			_add_tab(target, p)
			target.current_tab = target.get_tab_count() - 1
	if announce:
		layout_changed.emit()


## Moves a docked panel to column `index` (making a new column at the right when index == count).
func move_to_column(id: StringName, index: int) -> void:
	var p: DmPanel = _panels.get(id)
	if p == null:
		return
	if _windows.has(id):
		_dock_back(id, false)
	var cols := _column_boxes()
	var target: TabContainer
	if index >= cols.size():
		_columns.add_child(_splitter(false))
		var col := _new_column(1.0)
		_columns.add_child(col)
		target = _new_area(1.0)
		col.add_child(target)
	else:
		var areas: Array = cols[index].get_children().filter(func(n: Node) -> bool: return n is TabContainer)
		target = areas.back() if not areas.is_empty() else null
		if target == null:
			target = _new_area(1.0)
			cols[index].add_child(target)
	if p.get_parent() != null:
		p.get_parent().remove_child(p)
	_add_tab(target, p)
	target.current_tab = target.get_tab_count() - 1
	_queue_cleanup()
	layout_changed.emit()


# ------------------------------------------------------------------------------------------------ building

func _panel(id: StringName) -> DmPanel:
	if _panels.has(id):
		return _panels[id]
	var p := DmPanelRegistry.make(id)
	if p == null:
		return null
	p.name = String(id)
	_panels[id] = p
	p.setup(link)
	return p


func _add_tab(tabs: TabContainer, p: DmPanel) -> void:
	tabs.add_child(p)
	tabs.set_tab_title(tabs.get_tab_idx_from_control(p), p.title)


func _new_column(ratio: float) -> VBoxContainer:
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.size_flags_stretch_ratio = maxf(ratio, 0.1)
	col.add_theme_constant_override("separation", 0)
	return col


func _new_area(ratio: float) -> TabContainer:
	var tabs := TabContainer.new()
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tabs.size_flags_stretch_ratio = maxf(ratio, 0.1)
	tabs.drag_to_rearrange_enabled = true
	tabs.tabs_rearrange_group = REARRANGE_GROUP
	tabs.clip_tabs = true
	tabs.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	tabs.add_theme_stylebox_override("panel", ThemeFactory.box(UiTokens.SURFACE, UiTokens.BORDER, UiTokens.RADIUS_M, 1, UiTokens.SPACE_3, UiTokens.SPACE_3))
	for state_name: String in ["tab_selected", "tab_unselected", "tab_hovered"]:
		var sb := (tabs.get_theme_stylebox(state_name) as StyleBox)
		if sb is StyleBoxFlat:
			var c := (sb as StyleBoxFlat).duplicate() as StyleBoxFlat
			c.content_margin_left = UiTokens.SPACE_3
			c.content_margin_right = UiTokens.SPACE_3
			c.content_margin_top = 6
			c.content_margin_bottom = 6
			tabs.add_theme_stylebox_override(state_name, c)
	var menu := PopupMenu.new()
	tabs.add_child(menu, false, Node.INTERNAL_MODE_BACK)  # set_popup doesn't own it: as a child it's freed with the area
	tabs.set_popup(menu)
	menu.about_to_popup.connect(_fill_area_menu.bind(tabs, menu))
	menu.id_pressed.connect(_on_area_menu.bind(tabs))
	tabs.child_exiting_tree.connect(func(_n: Node) -> void: _queue_cleanup())
	tabs.tab_changed.connect(func(_i: int) -> void: layout_changed.emit())
	return tabs


func _splitter(stacked: bool) -> DockSplitter:
	var s := DockSplitter.new(stacked)
	s.moved.connect(func() -> void: layout_changed.emit())
	return s


func _fill_area_menu(tabs: TabContainer, menu: PopupMenu) -> void:
	menu.clear()
	var p := tabs.get_current_tab_control() as DmPanel
	if p == null:
		menu.add_item("Empty area", 0)
		menu.set_item_disabled(0, true)
		return
	menu.add_item("Pop out \"%s\" to its own window" % p.title, 1)
	menu.add_separator()
	var cols := _column_boxes()
	for i in cols.size():
		menu.add_item("Move to column %d" % (i + 1), 100 + i)
	menu.add_item("Move to a new column", 100 + cols.size())
	menu.add_separator()
	menu.add_item("Close \"%s\"" % p.title, 2)


func _on_area_menu(item: int, tabs: TabContainer) -> void:
	var p := tabs.get_current_tab_control() as DmPanel
	if p == null:
		return
	match item:
		1:
			pop_out(p.panel_id)
		2:
			close_panel(p.panel_id)
		_:
			if item >= 100:
				move_to_column(p.panel_id, item - 100)


func _focus_tab(p: DmPanel) -> void:
	var tabs := p.get_parent() as TabContainer
	if tabs != null:
		tabs.current_tab = tabs.get_tab_idx_from_control(p)


func _column_boxes() -> Array[VBoxContainer]:
	var out: Array[VBoxContainer] = []
	for c in _columns.get_children():
		if c is VBoxContainer and not c.is_queued_for_deletion():
			out.append(c)
	return out


func _areas() -> Array[TabContainer]:
	var out: Array[TabContainer] = []
	for col in _column_boxes():
		for a in col.get_children():
			if a is TabContainer and not a.is_queued_for_deletion():
				out.append(a)
	return out


## Removes areas and columns left empty (after drags, closes and pop-outs), and splitters left dangling.
func _queue_cleanup() -> void:
	if _cleanup_queued:
		return
	_cleanup_queued = true
	_cleanup.call_deferred()


func _cleanup() -> void:
	_cleanup_queued = false
	var total_areas := _areas().size()
	for col in _column_boxes():
		for a in col.get_children():
			if a is TabContainer and (a as TabContainer).get_tab_count() == 0 and total_areas > 1:
				col.remove_child(a)
				a.queue_free()
				total_areas -= 1
		_tidy_splitters(col)
		if col.get_child_count() == 0 and _column_boxes().size() > 1:
			_columns.remove_child(col)
			col.queue_free()
	_tidy_splitters(_columns)


## No splitter at either end, and never two in a row.
func _tidy_splitters(box: Node) -> void:
	var kids := box.get_children()
	var prev_was_splitter := true
	for i in kids.size():
		var k := kids[i]
		if k is DockSplitter:
			var last := true
			for j in range(i + 1, kids.size()):
				if not (kids[j] is DockSplitter):
					last = false
					break
			if prev_was_splitter or last:
				box.remove_child(k)
				k.queue_free()
				continue
			prev_was_splitter = true
		else:
			prev_was_splitter = false
