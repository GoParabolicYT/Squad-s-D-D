extends Control
## The whole table screen (ui/screens/table/table_screen.gd) on its own, themed, as a practice table:
##   Godot --path . res://game/table/demo/table_screen_demo.tscn [-- --render <abs folder>] [--as-player]
## With --render it saves the DM's screen, a player's prep view and the import dialog, then quits.

var screen: TableScreen


func _ready() -> void:
	theme = ThemeFactory.build()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	screen = TableScreen.new()
	add_child(screen)
	screen.on_enter()
	var args := OS.get_cmdline_user_args()
	var out := ""
	for i in args.size():
		if args[i] == "--render" and i + 1 < args.size():
			out = args[i + 1]
	if not out.is_empty():
		await _render(out)
		screen.on_exit()
		get_tree().quit()


func _shot(dir: String, file: String) -> void:
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(dir.path_join(file))
	print("[table screen demo] wrote ", file)


func _render(out: String) -> void:
	DirAccess.make_dir_recursive_absolute(out)
	await get_tree().create_timer(3.0).timeout
	screen.view.select(["greythorn"] as Array[String])
	screen.view.controller.set_tool(TableController.TEMPLATE)
	await get_tree().create_timer(1.5).timeout
	await _shot(out, "10_screen_dm.png")
	# a player's view while the DM sets the scene
	screen.view.select([] as Array[String])
	screen.view.set_view_as("p_itachi")
	screen.set_phase("prep", "Setting up the next room, two minutes!")
	await get_tree().create_timer(1.5).timeout
	await _shot(out, "11_screen_prep_player.png")
	screen.set_phase("playing")
	screen.view.set_view_as("")
	# the import dialog
	var dlg := MapImportDialog.new()
	screen.add_child(dlg)
	dlg.popup_centered()
	dlg.load_image(ProjectSettings.globalize_path(SampleDungeon.IMAGE))
	await get_tree().create_timer(0.8).timeout
	await _shot(out, "12_import_dialog.png")
	dlg.queue_free()
