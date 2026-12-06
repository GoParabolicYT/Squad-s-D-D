extends Control
## Developer preview: shows the compendium (or the homebrew editor) alone at laptop size and saves a
## screenshot. Run through tools/dev/mirror_test.sh:
##   --scene=res://ui/screens/compendium/dev_preview.tscn -- --shot=<absolute png path> [--screen=homebrew]
##   [--type=monster --id=goblin] [--query=fire] [--size=1366x768] [--scale=1.0]


func _ready() -> void:
	var args := {}
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--") and a.contains("="):
			args[a.substr(2, a.find("=") - 2)] = a.substr(a.find("=") + 1)
	var size_text := String(args.get("size", "1366x768"))
	var size := Vector2i(int(size_text.get_slice("x", 0)), int(size_text.get_slice("x", 1)))
	get_window().mode = Window.MODE_WINDOWED
	get_window().size = size
	get_tree().root.theme = ThemeFactory.build(false)
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg := ColorRect.new()
	bg.color = UiTokens.BG
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var screen: Screen = (load("res://ui/screens/homebrew/homebrew_screen.gd").new() if String(args.get("screen", "")) == "homebrew" else CompendiumScreen.new())
	for k: String in ["type", "id", "query"]:
		if args.has(k):
			screen.params[k] = args[k]
	add_child(screen)
	screen.on_enter()
	await get_tree().process_frame
	if args.has("scale"):
		get_window().content_scale_factor = float(args["scale"])
	for i in range(8):
		await get_tree().process_frame
	if args.has("shot"):
		var img := get_viewport().get_texture().get_image()
		img.save_png(String(args["shot"]))
		print("saved ", args["shot"], " ", img.get_size())
	if not args.has("stay"):
		get_tree().quit()
