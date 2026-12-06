extends Node
## Screenshots of the overland screen as a PLAYER sees it, on a practice map (never the DM view):
##   godot --path <project> res://ui/screens/overland/overland_preview.tscn -- --shot <absolute folder>
## Without --shot it just opens the screen at 1366 x 768 to try it.

const SCREEN := "res://ui/screens/overland/overland_screen.gd"
const SIZE := Vector2i(1366, 768)

var screen: Screen
var _dir := ""


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	for i: int in args.size():
		if args[i] == "--shot" and i + 1 < args.size():
			_dir = args[i + 1]
	get_window().mode = Window.MODE_WINDOWED
	get_window().size = SIZE
	get_tree().root.theme = ThemeFactory.build(false)
	var script: GDScript = load(SCREEN)
	screen = script.new()
	screen.params = {"view_as": "player"}
	screen.theme = ThemeFactory.build(false)  # the app themes its root; here the screen sits under a plain Node
	add_child(screen)
	screen.on_enter()
	if _dir != "":
		_shoot.call_deferred()


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _save(file_name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	DirAccess.make_dir_recursive_absolute(_dir)
	img.save_png(_dir.path_join(file_name))
	print("overland_preview: saved %s (%d fps)" % [file_name, Engine.get_frames_per_second()])


func _shoot() -> void:
	var cam: Camera3D = screen.get("cam")
	var st: Dictionary = screen.call("state")
	var p := OverlandModule.party(st)
	var px := float(p["x_m"])
	var pz := float(p["z_m"])
	# 1: the party at the edge of the village clearing, looking north into the village
	cam.call("set_distance", 85.0, true)
	cam.set("want_pitch", -0.24)
	cam.set("want_yaw", 0.15)
	await _wait(7.0)
	await _save("01_party.png")
	# 2: a trip measured to the nearest village, seen from higher up
	var target := OverlandPlaces.place("buddys-bar")
	if not target.is_empty():
		screen.call("measure_to", float(target["x_m"]), float(target["z_m"]))
	else:
		screen.call("measure_to", px + 40000.0, pz + 10000.0)
	# from behind the party, looking down the ruler toward the target
	var rx: PackedFloat64Array = screen.get("ruler_xs")
	var rz: PackedFloat64Array = screen.get("ruler_zs")
	var to := Vector2(rx[1] - px, rz[1] - pz).normalized()
	cam.set("want_yaw", atan2(-to.x, -to.y))
	cam.call("set_distance", 900.0)
	cam.set("want_pitch", -0.42)
	await _wait(5.0)
	await _save("02_ruler.png")
	# 3: the painted map on Tab, with the ruler
	screen.call("_toggle_atlas")
	await _wait(1.0)
	await _save("03_atlas.png")
	screen.call("_toggle_atlas")
	# 4: a ping near the party, low over the ground
	screen.call("clear_ruler")
	screen.call("ping_at", px - 14.0, pz - 26.0)
	cam.call("set_distance", 34.0)
	cam.set("want_pitch", -0.2)
	cam.set("want_yaw", 0.35)
	await _wait(4.0)
	await _save("04_ping.png")
	screen.on_exit()
	get_tree().quit()
