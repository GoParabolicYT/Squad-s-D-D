class_name MapImportDialog
extends AcceptDialog
## "Import map" (Phase 7.3): pick a battle-map image, line the grid up with the one painted on it, and
## create the map. Drag across a run of squares on the preview (say four) and the cell size and offset are
## worked out (TableGrid.detect_cell_px / offset_for); or type them; or pick a preset. The grid preview
## updates as you go, so what you see is what the board will use. Emits `created(payload)` with a ready
## table.map.create payload; the screen sends it. The picture is copied into user://maps/ first, so the
## table's state never carries a path from the DM's own folders.

signal created(payload: Dictionary)

const PRESETS := "res://core/table/data/grid_presets.json"

var image_path := ""
var image_size := Vector2.ZERO
var preview: MapGridPreview
var name_edit: LineEdit
var type_pick: OptionButton
var cell_spin: SpinBox
var off_x: SpinBox
var off_y: SpinBox
var feet_spin: SpinBox
var span_spin: SpinBox
var ambient_pick: OptionButton
var env_pick: OptionButton
var status: Label
var _file: FileDialog
var _diagonal := "5e"


func _init() -> void:
	title = "Import a map"
	ok_button_text = "Create map"
	min_size = Vector2i(960, 680)
	var root := HBoxContainer.new()
	root.add_theme_constant_override("separation", UiTokens.SPACE_4)
	add_child(root)
	preview = MapGridPreview.new()
	preview.custom_minimum_size = Vector2(600, 560)
	preview.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preview.dragged.connect(_on_dragged)
	root.add_child(preview)
	var side := VBoxContainer.new()
	side.custom_minimum_size = Vector2(300, 0)
	side.add_theme_constant_override("separation", UiTokens.SPACE_2)
	root.add_child(side)
	var pick := Button.new()
	pick.text = "Choose an image…"
	pick.theme_type_variation = &"PrimaryButton"
	pick.pressed.connect(_choose)
	side.add_child(pick)
	name_edit = LineEdit.new()
	name_edit.placeholder_text = "Map name"
	side.add_child(name_edit)
	type_pick = OptionButton.new()
	for t: String in ["square", "hex", "gridless"]:
		type_pick.add_item(t.capitalize())
	type_pick.item_selected.connect(func(_i: int) -> void: _update())
	side.add_child(_row("Grid", type_pick))
	cell_spin = _spin(10, 1000, 0.5, 100)
	side.add_child(_row("Square size (px)", cell_spin))
	off_x = _spin(-1000, 1000, 0.5, 0)
	side.add_child(_row("Offset x (px)", off_x))
	off_y = _spin(-1000, 1000, 0.5, 0)
	side.add_child(_row("Offset y (px)", off_y))
	feet_spin = _spin(1, 100, 1, 5)
	side.add_child(_row("Feet per square", feet_spin))
	span_spin = _spin(1, 30, 1, 4)
	side.add_child(_row("Squares in a drag", span_spin))
	var tip := Label.new()
	tip.text = "Drag on the picture from one grid line across that many squares to the matching line. The grid snaps to it."
	tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tip.theme_type_variation = &"Caption"
	side.add_child(tip)
	var r := JsonUtil.read_file(PRESETS)
	var data: Dictionary = r.value if r.ok and r.value is Dictionary else {}
	var presets := OptionButton.new()
	presets.add_item("Grid presets…")
	for p: Variant in data.get("presets", []):
		if p is Dictionary:
			presets.add_item(String((p as Dictionary).get("label", "?")))
			presets.set_item_metadata(presets.item_count - 1, (p as Dictionary).get("grid", {}))
	presets.item_selected.connect(func(i: int) -> void:
		if i > 0:
			var g: Dictionary = presets.get_item_metadata(i)
			type_pick.select(maxi(["square", "hex", "gridless"].find(String(g.get("type", "square"))), 0))
			feet_spin.value = float(g.get("feet", feet_spin.value))
			_diagonal = String(g.get("diagonal", "5e"))
			_update())
	side.add_child(presets)
	var sizes := OptionButton.new()
	sizes.add_item("Common square sizes…")
	for px: Variant in data.get("common_cell_px", []):
		sizes.add_item("%d px" % int(px))
		sizes.set_item_metadata(sizes.item_count - 1, float(px))
	sizes.item_selected.connect(func(i: int) -> void:
		if i > 0:
			cell_spin.value = float(sizes.get_item_metadata(i)))
	side.add_child(sizes)
	ambient_pick = OptionButton.new()
	for a: String in ["bright", "dim", "dark"]:
		ambient_pick.add_item(a.capitalize())
	side.add_child(_row("Light", ambient_pick))
	env_pick = OptionButton.new()
	var ids := TableEnvironment.preset_ids()
	ids.sort()
	for e: Variant in ids:
		env_pick.add_item(String(e).replace("_", " ").capitalize())
		env_pick.set_item_metadata(env_pick.item_count - 1, String(e))
	side.add_child(_row("Mood", env_pick))
	status = Label.new()
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status.theme_type_variation = &"Muted"
	side.add_child(status)
	cell_spin.value_changed.connect(func(_v: float) -> void: _update())
	off_x.value_changed.connect(func(_v: float) -> void: _update())
	off_y.value_changed.connect(func(_v: float) -> void: _update())
	confirmed.connect(_on_confirmed)
	_update()


static func _spin(lo: float, hi: float, step: float, v: float) -> SpinBox:
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.value = v
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return s


static func _row(text: String, control: Control) -> HBoxContainer:
	var row := HBoxContainer.new()
	var l := Label.new()
	l.text = text
	l.custom_minimum_size = Vector2(130, 0)
	row.add_child(l)
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(control)
	return row


func _choose() -> void:
	if _file == null:
		_file = FileDialog.new()
		_file.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		_file.access = FileDialog.ACCESS_FILESYSTEM
		_file.use_native_dialog = true
		_file.filters = PackedStringArray(["*.png, *.jpg, *.jpeg, *.webp ; Map images"])
		_file.file_selected.connect(load_image)
		add_child(_file)
	_file.popup_centered(Vector2i(900, 600))


## Loads a map image from any path (also used by tests and the scene loader).
func load_image(path: String) -> bool:
	var img := Image.load_from_file(path)
	if img == null or img.is_empty():
		status.text = "That picture couldn't be opened."
		return false
	image_path = path
	image_size = Vector2(img.get_width(), img.get_height())
	preview.set_image(ImageTexture.create_from_image(img))
	if name_edit.text.is_empty():
		name_edit.text = path.get_file().get_basename().replace("_", " ").capitalize()
	_update()
	return true


func _on_dragged(a: Vector2, b: Vector2) -> void:
	var cell := TableGrid.detect_cell_px(a, b, int(span_spin.value))
	if cell < 4.0:
		return
	cell_spin.set_value_no_signal(snappedf(cell, 0.5))
	var off := TableGrid.offset_for(a, cell)
	off_x.set_value_no_signal(snappedf(off.x, 0.5))
	off_y.set_value_no_signal(snappedf(off.y, 0.5))
	_update()


func grid() -> Dictionary:
	return {"type": ["square", "hex", "gridless"][type_pick.selected], "cell_px": cell_spin.value,
		"offset_px": [off_x.value, off_y.value], "feet": feet_spin.value, "diagonal": _diagonal}


func _update() -> void:
	preview.grid = grid()
	preview.queue_redraw()
	if image_path.is_empty():
		status.text = "Choose a battle-map image to begin."
		get_ok_button().disabled = true
		return
	var g := grid()
	var cols := ceili((image_size.x - float(g["offset_px"][0])) / float(g["cell_px"]))
	var rows := ceili((image_size.y - float(g["offset_px"][1])) / float(g["cell_px"]))
	status.text = "%d × %d px → %d × %d squares (%d × %d ft)." % [image_size.x, image_size.y, cols, rows, cols * int(feet_spin.value), rows * int(feet_spin.value)]
	get_ok_button().disabled = false


## The table.map.create payload for what's set up now.
func payload() -> Dictionary:
	var g := grid()
	var cell := float(g["cell_px"])
	var cols := clampi(ceili((image_size.x - float(g["offset_px"][0])) / cell), 1, 400)
	var rows := clampi(ceili((image_size.y - float(g["offset_px"][1])) / cell), 1, 400)
	var env := String(env_pick.get_item_metadata(env_pick.selected)) if env_pick.item_count > 0 else ""
	# the picture is shared with players by its hash (the net layer sends it); the path is the DM's own copy
	return {"name": name_edit.text.strip_edges(), "image": stored_path(), "image_hash": TableAssets.hash_file(image_path),
		"image_size": [image_size.x, image_size.y],
		"grid": g, "cols": cols, "rows": rows, "ambient": ["bright", "dim", "dark"][ambient_pick.selected],
		"environment": env, "activate": true}


## Where the picture lives once imported: user://maps/<file name>.
func stored_path() -> String:
	return "user://maps/" + image_path.get_file().validate_filename()


func _on_confirmed() -> void:
	if not image_path.is_empty():
		var dest := stored_path()
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://maps"))
		if ProjectSettings.globalize_path(dest) != image_path and DirAccess.copy_absolute(image_path, ProjectSettings.globalize_path(dest)) != OK:
			status.text = "Lantern couldn't copy that picture into its maps folder."
			return
		created.emit(payload())
	queue_free()


## The image with the grid drawn over it; drag across squares to measure them.
class MapGridPreview:
	extends Control

	signal dragged(a: Vector2, b: Vector2)

	var tex: Texture2D
	var grid: Dictionary = {}
	var _drag_from := Vector2.INF
	var _drag_to := Vector2.INF

	func _init() -> void:
		clip_contents = true
		mouse_filter = Control.MOUSE_FILTER_STOP

	func set_image(t: Texture2D) -> void:
		tex = t
		queue_redraw()

	func _fit() -> Rect2:
		if tex == null:
			return Rect2(Vector2.ZERO, size)
		var k := minf(size.x / tex.get_width(), size.y / tex.get_height())
		var s := Vector2(tex.get_width(), tex.get_height()) * k
		return Rect2((size - s) * 0.5, s)

	func _to_image(p: Vector2) -> Vector2:
		var r := _fit()
		return (p - r.position) / r.size * Vector2(tex.get_width(), tex.get_height())

	func _gui_input(event: InputEvent) -> void:
		if tex == null:
			return
		var mb := event as InputEventMouseButton
		if mb != null and mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_drag_from = mb.position
				_drag_to = mb.position
			elif _drag_from != Vector2.INF:
				if _drag_from.distance_to(mb.position) > 6.0:
					dragged.emit(_to_image(_drag_from), _to_image(mb.position))
				_drag_from = Vector2.INF
			queue_redraw()
		var mm := event as InputEventMouseMotion
		if mm != null and _drag_from != Vector2.INF:
			_drag_to = mm.position
			queue_redraw()

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), UiTokens.SURFACE_SUNKEN)
		if tex == null:
			return
		var r := _fit()
		draw_texture_rect(tex, r, false)
		var k := r.size.x / tex.get_width()
		var cell := float(grid.get("cell_px", 100.0)) * k
		var off: Array = grid.get("offset_px", [0, 0])
		var o := r.position + Vector2(float(off[0]), float(off[1])) * k
		var line := Color(UiTokens.GOLD_BRIGHT, 0.55)
		if String(grid.get("type", "square")) == "square" and cell >= 3.0:
			var x := o.x - floorf((o.x - r.position.x) / cell) * cell
			while x <= r.end.x:
				draw_line(Vector2(x, r.position.y), Vector2(x, r.end.y), line, 1.0)
				x += cell
			var y := o.y - floorf((o.y - r.position.y) / cell) * cell
			while y <= r.end.y:
				draw_line(Vector2(r.position.x, y), Vector2(r.end.x, y), line, 1.0)
				y += cell
		elif String(grid.get("type", "")) == "hex" and cell >= 6.0:
			var w := cell
			var h := cell * 0.866
			var row := 0
			var cy := o.y - floorf((o.y - r.position.y) / h) * h
			while cy <= r.end.y + h:
				var shift := (w * 0.5) if row % 2 == 1 else 0.0
				var cx := o.x - floorf((o.x - r.position.x) / w) * w + shift
				while cx <= r.end.x + w:
					var pts := PackedVector2Array()
					for i in 7:
						var a := deg_to_rad(60.0 * i + 30.0)
						pts.append(Vector2(cx, cy) + Vector2(cos(a), sin(a)) * (w * 0.577))
					draw_polyline(pts, line, 1.0)
					cx += w
				cy += h
				row += 1
		if _drag_from != Vector2.INF:
			draw_line(_drag_from, _drag_to, UiTokens.ACCENT, 2.0)
			draw_circle(_drag_from, 4.0, UiTokens.ACCENT)
			draw_circle(_drag_to, 4.0, UiTokens.ACCENT)
