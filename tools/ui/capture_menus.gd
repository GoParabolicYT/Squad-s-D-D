extends Node
## Screenshots of the menus over the 3D night scene, for checking the look at a window size (run windowed):
##   tools/dev/mirror_test.sh <mirror> --scene=res://tools/ui/capture_menus.tscn -- --out=<folder> [--size=1600x900] [--only=menu]
## Saves 01_menu and 02_menu_later (the circle turned, the camera leaned toward the pointer), 03_join,
## 04_join_code (a valid code typed), 05_host and 06_settings. --only=menu stops after the menu.

var out := "user://menu_shots/"
var only := ""
var app: App
var window_size := Vector2i.ZERO


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.substr(6).trim_suffix("/") + "/"
		elif arg.begins_with("--only="):
			only = arg.substr(7)
		elif arg.begins_with("--size="):
			var parts := arg.substr(7).split("x")
			if parts.size() == 2:
				window_size = Vector2i(int(parts[0]), int(parts[1]))
	DirAccess.make_dir_recursive_absolute(out)
	app = (load("res://ui/app.tscn") as PackedScene).instantiate() as App
	get_tree().root.add_child.call_deferred(app)
	await get_tree().process_frame
	await get_tree().process_frame
	await _until(func() -> bool: return app.booted, 10.0)
	if window_size != Vector2i.ZERO:
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = window_size
	await _wait(2.5)
	await _snap("01_menu")
	Input.warp_mouse(Vector2(get_window().size) * Vector2(0.9, 0.2))
	await _wait(4.0)
	await _snap("02_menu_later")
	if only == "menu":
		get_tree().quit()
		return
	Bus.go(&"join")
	await _wait(1.2)
	await _snap("03_join")
	var join := app.router.current() as JoinScreen
	if join != null:
		var r := InviteCode.create("192.168.1.20", 24990)
		if r.ok:
			join.set_code_text((r.value as InviteCode).text())
	await _wait(1.0)
	await _snap("04_join_code")
	Bus.back()
	await _wait(0.6)
	Bus.go(&"host")
	await _wait(1.2)
	await _snap("05_host")
	Bus.back()
	await _wait(0.6)
	Bus.go(&"settings")
	await _wait(1.2)
	await _snap("06_settings")
	get_tree().quit()


func _snap(file: String) -> void:
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(out + file + ".png")
	print("[shot] ", file, " ", get_viewport().get_visible_rect().size)


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _until(cond: Callable, seconds: float) -> void:
	var until := Time.get_ticks_msec() + int(seconds * 1000)
	while not bool(cond.call()) and Time.get_ticks_msec() < until:
		await get_tree().process_frame
