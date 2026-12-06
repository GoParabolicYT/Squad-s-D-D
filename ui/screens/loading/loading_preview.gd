extends Node
## Tries the travelling loading screen on its own, or takes screenshots of each look:
##   godot --path <project> res://ui/screens/loading/loading_preview.tscn -- [--size 1366x768] [--shot <absolute folder>]
## Without --shot it opens the first look; Space shows the next, F advances the progress, Esc finishes.
## The pictures come from showcase/ and world/; without them the painted backdrop shows.

const LOOKS: Array[Dictionary] = [
	{"file": "travel", "progress": 0.35, "dest": {"title": "The Northern Road", "subtitle": "Three days through the hills to the border fort",
		"mode": "travel", "art_tags": ["overland", "travel"], "tips_tags": ["travel"], "seed": 1}},
	{"file": "enter", "progress": 0.7, "dest": {"title": "The Sunken Chapel", "subtitle": "Second level: the flooded crypts",
		"mode": "enter", "art_tags": ["dungeon", "interior"], "tips_tags": ["dungeon"], "seed": 4}},
	{"file": "turn", "progress": -1.0, "dest": {"title": "The Lantern Inn", "subtitle": "The common room, by the fire",
		"mode": "turn", "who": "Tamsin", "art_tags": ["tavern", "interior"], "tips_tags": ["tavern", "social"], "seed": 6}},
	{"file": "focus", "progress": 0.5, "dest": {"title": "The Old Watchtower", "mode": "focus", "art_tags": ["forest", "ruins"],
		"tips_tags": ["combat"], "seed": 9}},
	{"file": "map", "progress": 0.15, "dest": {"title": "Across the Western Kingdoms", "subtitle": "By road and river, about a week",
		"mode": "travel", "art_tags": ["map", "world"], "tips_tags": ["travel"], "seed": 21}},
	{"file": "painted", "progress": -1.0, "no_art": true, "dest": {"title": "The Whispering Caves", "subtitle": "Follow the cold air down",
		"mode": "enter", "tips_tags": ["cave"], "seed": 12}},
]

var screen: SceneLoadingScreen
var _dir := ""
var _size := Vector2i(1366, 768)
var _look := 0
var _progress := 0.0


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	for i: int in args.size():
		if args[i] == "--shot" and i + 1 < args.size():
			_dir = args[i + 1]
		elif args[i] == "--size" and i + 1 < args.size():
			var parts := args[i + 1].split("x")
			if parts.size() == 2:
				_size = Vector2i(parts[0].to_int(), parts[1].to_int())
	get_window().mode = Window.MODE_WINDOWED
	get_window().size = _size
	get_tree().root.theme = ThemeFactory.build(false)
	if _dir != "":
		_shoot.call_deferred()
	else:
		_open(0)


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo or screen == null or not is_instance_valid(screen):
		return
	match key.keycode:
		KEY_SPACE:
			_open((_look + 1) % LOOKS.size())
		KEY_F:
			_progress = minf(1.0, maxf(0.0, _progress) + 0.2)
			screen.set_progress(_progress, "")
		KEY_ESCAPE:
			screen.finish()


func _open(i: int) -> void:
	if screen != null and is_instance_valid(screen):
		screen.free()
	_look = i
	var look := LOOKS[i]
	screen = SceneLoadingScreen.new()
	screen.min_visible_seconds = 0.0
	screen.free_when_finished = false
	if bool(look.get("no_art", false)):
		screen.art = []
	add_child(screen)
	var dest: Dictionary = look["dest"]
	screen.show_destination(dest)
	_progress = float(look["progress"])
	screen.set_progress(_progress, "")


func _shoot() -> void:
	DirAccess.make_dir_recursive_absolute(_dir)
	for i: int in LOOKS.size():
		_open(i)
		await get_tree().create_timer(1.6).timeout
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		var file := "%s_%dx%d.png" % [str(LOOKS[i]["file"]), _size.x, _size.y]
		img.save_png(_dir.path_join(file))
		print("loading_preview: saved %s (tip: %s, picture: %s)" % [file, screen.current_tip().get("id", ""), screen.current_art().get("path", "painted")])
	screen.free()
	get_tree().quit()
