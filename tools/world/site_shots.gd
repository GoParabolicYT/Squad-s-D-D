extends Node
## Checks the DM's campaign sites (campaign/iknoxia_props.json) by eye: for every site in the DM's file, a
## close view by night and by day and a wide view, from the DM's practice overland screen. Needs the DM's
## campaign files, which only the DM's PC has; the images show the DM's world, so save them outside the repo.
##   godot --path <project> res://tools/world/site_shots.tscn -- --shot <absolute folder> [--only <n>]
## Files are numbered by the site's order in the DM's file; no names are printed.

const SCREEN := "res://ui/screens/overland/overland_screen.gd"
const SIZE := Vector2i(1366, 768)
## distance as a share of the site's radius (with a floor in metres), pitch, yaw, night
const VIEWS := [[0.3, 32.0, -0.3, 0.6, 1.0], [0.3, 32.0, -0.3, 0.6, 0.0], [1.4, 120.0, -0.55, 2.4, 0.0]]

var screen: Screen
var _dir := ""
var _only := -1


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	for i: int in args.size():
		if args[i] == "--shot" and i + 1 < args.size():
			_dir = args[i + 1]
		if args[i] == "--only" and i + 1 < args.size():
			_only = int(args[i + 1])
	get_window().mode = Window.MODE_WINDOWED
	get_window().size = SIZE
	var script: GDScript = load(SCREEN)
	screen = script.new()
	screen.params = {"view_as": "dm"}
	screen.theme = ThemeFactory.build(false)
	add_child(screen)
	screen.on_enter()
	if _dir != "":
		_shoot.call_deferred()


func _shoot() -> void:
	var streamer: Node = screen.get("streamer")
	var specs: Dictionary = (load("res://world/scripts/world_sites.gd") as GDScript).call("campaign_specs", streamer.get("data"))
	var cam: Camera3D = screen.get("cam")
	var atmo: Node = screen.get("atmosphere")
	(screen.get("hud") as Control).visible = false
	var n := 0
	for key: Variant in specs:
		n += 1
		if _only >= 0 and n != _only:
			continue
		var sd: Dictionary = specs[key]
		var x := float(sd["x_m"])
		var z := float(sd["z_m"])
		var radius := float(sd.get("radius_m", 120.0))
		screen.call("send", OverlandModule.MOVE, {"x_m": x + 3.0, "z_m": z + 3.0})
		var v := 0
		for view: Array in VIEWS:
			v += 1
			atmo.call("set_night", float(view[4]))
			cam.call("look_at_world", x, z, true)
			cam.call("set_distance", maxf(float(view[1]), radius * float(view[0])), true)
			cam.set("want_pitch", float(view[2]))
			cam.set("want_yaw", float(view[3]))
			await get_tree().create_timer(9.0 if v == 1 else 3.0).timeout
			# a busy PC can still be building the site: wait for the world's content to settle (at most 90 s)
			var content: Node = streamer.get("content")
			var waited := 0.0
			while not bool(content.call("is_idle")) and waited < 90.0:
				await get_tree().create_timer(0.5).timeout
				waited += 0.5
			await get_tree().create_timer(1.0).timeout
			await RenderingServer.frame_post_draw
			var img := get_viewport().get_texture().get_image()
			DirAccess.make_dir_recursive_absolute(_dir)
			var file := "site%02d_%d.png" % [n, v]
			img.save_png(_dir.path_join(file))
			print("site_shots: %s (%d fps)" % [file, Engine.get_frames_per_second()])
	get_tree().quit()
