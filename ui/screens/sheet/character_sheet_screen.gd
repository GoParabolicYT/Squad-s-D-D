class_name CharacterSheetScreen
extends Screen
## The full character sheet as a screen (route "sheet"). Params: {"id": character id, "link": SheetLink
## (optional: the table's or the local one by default)}. The top bar holds Undo, Export, Print and, for the
## DM, the DM-mode switch and Start over.

var link: SheetLink
var view: SheetView
var _dm_toggle: CheckButton
var _copy_menu: MenuButton


func on_enter() -> void:
	link = params.get("link") as SheetLink if params.get("link") is SheetLink else HeroLinks.current()
	var id := String(params.get("id", ""))
	add_child(SheetBackdrop.new())
	var column := layout_with_bar(CharacterOps.name_of(link.record(id)), String(params.get("back_label", "Party" if Store.is_open() or link.is_dm() else "Characters")))
	(column.get_child(0) as PanelContainer).add_theme_stylebox_override("panel", _bar_box())
	var undo := Screen.button("Undo", &"FlatButton", link.undo)
	undo.tooltip_text = "Take back the latest change (Ctrl+Z)"
	bar_row.add_child(undo)
	bar_row.add_child(Screen.button("Export", &"FlatButton", _export))
	_copy_menu = MenuButton.new()
	_copy_menu.text = "My copy ▾"
	_copy_menu.flat = true
	_copy_menu.custom_minimum_size.y = UiTokens.TARGET_MIN
	_copy_menu.tooltip_text = "Your hero is kept on this PC after every change. Keep a copy now, or restore it from this PC."
	_copy_menu.get_popup().add_item("Keep a copy now")
	_copy_menu.get_popup().add_item("Restore my hero…")
	_copy_menu.get_popup().index_pressed.connect(func(i: int) -> void:
		if i == 0:
			act_keep_copy()
		else:
			act_restore())
	bar_row.add_child(_copy_menu)
	bar_row.add_child(Screen.button("Print view", &"FlatButton", _print))
	if link.is_dm():
		_dm_toggle = CheckButton.new()
		_dm_toggle.text = "DM edit"
		_dm_toggle.button_pressed = true
		_dm_toggle.tooltip_text = "Edit any number in place. Every edit is undoable and goes in the history."
		_dm_toggle.toggled.connect(func(on: bool) -> void:
			view.dm_mode = on
			view.refresh())
		bar_row.add_child(_dm_toggle)
		bar_row.add_child(Screen.button("Start over", &"FlatButton", _start_over))
	var margin := MarginContainer.new()
	margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for side: String in ["left", "right"]:
		margin.add_theme_constant_override("margin_" + side, UiTokens.SPACE_5)
	margin.add_theme_constant_override("margin_top", UiTokens.SPACE_3)
	margin.add_theme_constant_override("margin_bottom", UiTokens.SPACE_3)
	column.add_child(margin)
	view = SheetView.new()
	view.setup(link, id)
	view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	view.builder_requested.connect(func(cid: String) -> void: Bus.go(&"builder", {"link": link, "id": cid}))
	view.level_up_requested.connect(_level_up)
	view.rest_requested.connect(_rest)
	margin.add_child(view)
	if params.has("tab"):
		view.show_tab(String(params["tab"]))
	_copy_menu.visible = view.editable
	_register_actions()


## The sheet's actions in the action tree (Help bar, coach), bound to this screen: they stop being offered
## when it closes.
func _register_actions() -> void:
	Actions.add("My hero/Keep a copy of my hero", "Save your hero's sheet and notes on this PC now (a copy is also kept after every change).", act_keep_copy,
		{"roles": "player", "keywords": ["save", "backup", "copy", "keep", "local"]})
	Actions.add("My hero/Restore my hero", "Put this PC's copy of your hero back at the table, after showing every difference.", act_restore,
		{"roles": "player", "keywords": ["restore", "backup", "lost", "copy", "recover"]})
	Actions.add("My hero/My XP and awards", "Your XP, the next level and every award the DM gave, with the reason.", act_show_xp,
		{"roles": "both", "keywords": ["xp", "experience", "award", "level"]})
	Actions.add("Party/Award XP to this hero", "Give XP to the hero whose sheet is open, with a reason.", act_award,
		{"roles": "dm", "keywords": ["xp", "experience", "award", "reward"]})
	Actions.add("Party/Level up this hero", "Open the level-up for the hero whose sheet is open.", act_level_up,
		{"roles": "dm", "keywords": ["level up", "level", "milestone"]})


func act_keep_copy() -> void:
	if view != null and view.editable:
		SheetPages.keep_copy(view)


func act_restore() -> void:
	if view != null and view.editable:
		SheetPages.restore_dialog(view)


func act_show_xp() -> void:
	if view != null:
		view.show_tab("xp")


func act_award() -> void:
	if view != null and link.is_dm():
		var dlg := XpAwardDialog.new()
		var ids: Array[String] = [view.id]
		dlg.setup(link, ids)
		dlg.open()


func act_level_up() -> void:
	if view != null:
		_level_up(view.id)


func _bar_box() -> StyleBoxFlat:
	var sb := ThemeFactory.box(Color(UiTokens.LEATHER, 0.92), Color(SheetStyle.BRASS, 0.6), 0, 0, UiTokens.SPACE_5, UiTokens.SPACE_2)
	sb.border_width_bottom = 1
	sb.shadow_color = Color(0, 0, 0, 0.4)
	sb.shadow_size = 12
	sb.shadow_offset = Vector2(0, 3)
	return sb


func _level_up(cid: String) -> void:
	var d := LevelUpDialog.new()
	d.setup(link, cid)
	d.open()


func _rest(cid: String, kind: String) -> void:
	var d := RestDialog.new()
	d.setup(link, cid, kind)
	d.open()


func _export() -> void:
	var rec := link.record(view.id)
	var dir := AppPaths.root() + "exports/"
	DirAccess.make_dir_recursive_absolute(dir)
	var file := dir + CharacterOps.name_of(rec).to_snake_case().validate_filename() + ".lantern.json"
	if _plain_write(file, CharacterIO.to_json(rec)):
		Bus.toast("Saved %s. Share that file; anyone can import it from Characters." % ProjectSettings.globalize_path(file), Bus.SUCCESS)


func _print() -> void:
	var rec := link.record(view.id)
	var dir := AppPaths.root() + "exports/"
	DirAccess.make_dir_recursive_absolute(dir)
	var file := dir + CharacterOps.name_of(rec).to_snake_case().validate_filename() + "_sheet.html"
	if _plain_write(file, CharacterIO.to_html(rec)):
		OS.shell_open(ProjectSettings.globalize_path(file))
		Bus.toast("The print view opened in your browser. Print it from there.", Bus.SUCCESS)


func _plain_write(path: String, text: String) -> bool:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		Bus.toast("Couldn't write %s." % path, Bus.ERROR)
		return false
	f.store_string(text)
	f.close()
	return true


func _start_over() -> void:
	var name := CharacterOps.name_of(link.record(view.id))
	var dlg := Confirm.ask("Start %s over?" % name,
		"The current version is kept and can be restored. %s goes back to a blank draft with the same name and player; finish it in the builder." % name, "Start over", true)
	dlg.closed.connect(func(ok: bool) -> void:
		if ok and link.send(CharacterModule.RESET, {"id": view.id}).ok:
			Bus.go(&"builder", {"link": link, "id": view.id}))


func handle_back() -> bool:
	return false
