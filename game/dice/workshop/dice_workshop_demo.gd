extends Node
## Runs the Dice Workshop on its own, with Lantern's theme.
##
##   Godot --path <repo> res://game/dice/workshop/dice_workshop_demo.tscn
##   ... -- --render <absolute folder>    screenshots of the workshop and a gallery of sets, then quits
##   ... -- --small                       a 1366x768 window, to check the laptop layout

const GALLERY: Array[String] = ["dm_emberfire", "ivory_scholar", "dragons_hoard", "midnight_galaxy", "wizards_ember", "frost_crystal",
	"blood_ruby", "oak_grove", "obsidian_kintsugi", "jade_temple", "sea_glass", "sunset_swirl", "stardust", "necromancer_bone",
	"honey_amber", "marble_hall", "venom_arcane"]

var workshop: DiceWorkshop


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var win := get_window()
	win.mode = Window.MODE_WINDOWED
	win.size = Vector2i(1366, 768) if args.has("--small") else Vector2i(1600, 900)
	get_tree().root.theme = ThemeFactory.build()
	var backdrop := ColorRect.new()
	backdrop.color = UiTokens.BG
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(backdrop)
	workshop = DiceWorkshop.new()
	workshop.theme = ThemeFactory.build()  # a plain Node parent stops theme inheritance from the window
	add_child(workshop)
	workshop.on_enter()
	var r := args.find("--render")
	if r >= 0 and r + 1 < args.size():
		_render(args[r + 1], args.has("--small"))


func _render(folder: String, small: bool) -> void:
	DirAccess.make_dir_recursive_absolute(folder)
	var prefix := "small_" if small else ""
	await _frames(30)
	workshop.load_set(DiceSet.preset("obsidian_kintsugi"), "obsidian_kintsugi")
	await _frames(40)
	await _save_screen(folder, prefix + "workshop_procedural")
	if small:
		get_tree().quit()
		return
	workshop.load_set(DiceSet.preset(DiceSet.DM_DEFAULT_PRESET), DiceSet.DM_DEFAULT_PRESET)
	await _frames(40)
	await _save_screen(folder, "workshop_emberfire")
	workshop.load_set(DiceSet.preset("frost_crystal"), "frost_crystal")
	workshop.set_target("d20")
	workshop.set_value("primary", "#ff5ab4")
	workshop.set_value("numbers", "glowing")
	await _frames(40)
	await _save_screen(folder, "workshop_d20_override")
	workshop.set_target("all")
	workshop.load_set(DiceSet.preset("sunset_swirl"), "sunset_swirl")
	workshop.show_import(true)
	workshop.import_box.text = "LDS1:eyJmb3JtYXQiOiAibm90IGEgc2V0In0="
	workshop.import_code(workshop.import_box.text)
	workshop._copy_code()
	await _frames(30)
	await _save_screen(folder, "workshop_share_import")
	workshop.show_import(false)
	workshop.roll_test()
	await workshop.stage.tray.roll_finished
	await _frames(20)
	await _save_screen(folder, "workshop_roll_test")
	# Gallery: every preset's dice close up, straight from the preview viewport.
	var shots: Array[Image] = []
	var names: Array[String] = []
	var ids: Array[String] = GALLERY.duplicate()
	var preset_shots := 0
	for id: String in DiceSet.preset_ids():
		if id.begins_with("pack:"):
			ids.append(id)
	for id: String in ids:
		var preset := DiceSet.preset(id)
		if preset.is_empty():
			continue
		workshop.load_set(preset, id)
		workshop.stage.orbit_speed = 0.0
		workshop.stage.set_orbit(0.35)
		await _frames(12)
		await RenderingServer.frame_post_draw
		var img := workshop.viewport.get_texture().get_image()
		var file := "gallery_%02d_%s" % [shots.size() + 1, id.replace("pack:", "").replace("/", "_")]
		img.save_png(folder.path_join(file + ".png"))
		shots.append(img)
		if not id.begins_with("pack:"):
			preset_shots += 1
		names.append(String(preset.get("name", id)))
	_contact_sheet(folder, shots.slice(0, preset_shots), "gallery_sheet_presets")
	_contact_sheet(folder, shots.slice(preset_shots), "gallery_sheet_models")
	print("rendered ", shots.size(), " gallery shots")
	get_tree().quit()


func _contact_sheet(folder: String, shots: Array[Image], file: String) -> void:
	if shots.is_empty():
		return
	var cols := 4
	var tw := 480
	var th := int(tw * float(shots[0].get_height()) / shots[0].get_width())
	var rows := ceili(float(shots.size()) / cols)
	var sheet := Image.create_empty(cols * tw, rows * th, false, Image.FORMAT_RGBA8)
	sheet.fill(Color("0b0a10"))
	for i in range(shots.size()):
		var s := shots[i].duplicate() as Image
		s.convert(Image.FORMAT_RGBA8)
		s.resize(tw, th, Image.INTERPOLATE_LANCZOS)
		sheet.blit_rect(s, Rect2i(Vector2i.ZERO, s.get_size()), Vector2i((i % cols) * tw, (i / cols) * th))
	sheet.save_png(folder.path_join(file + ".png"))


func _frames(n: int) -> void:
	for i in range(n):
		await get_tree().process_frame


func _save_screen(folder: String, file: String) -> void:
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(folder.path_join(file + ".png"))
	print("saved ", file)
