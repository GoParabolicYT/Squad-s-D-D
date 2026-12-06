extends Node
## Captures every frame of the slow screen changes (menu > campaigns, host > lobby, lobby > table) and flags
## any frame with a magenta/pink patch (an unrendered viewport or a material that isn't ready). Run windowed:
##   Godot --path . res://tools/dev/transition_frames.tscn -- --profile=frames --out=<folder> [--quality=high]
## Prints one "FRAMES <step> frames=<n> worst=<ratio> at=<frame>" line per step and "FRAMES DONE <out>".
## Saves every 10th frame (half size) and every flagged frame as <step>_<frame>.png.

const PINK_LIMIT := 0.01  # share of sampled pixels that may look magenta before a frame is flagged

var out := "user://frames/"
var app: App
var _step := ""
var _frame := 0
var _worst := 0.0
var _worst_at := -1
var _flagged := 0
var _capturing := false


func _ready() -> void:
	var quality := ""
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.substr(6).trim_suffix("/") + "/"
		elif arg.begins_with("--quality="):
			quality = arg.substr(10)
	DirAccess.make_dir_recursive_absolute(out)
	if quality == "high":
		for pair: Array in [["graphics/quality", "high"], ["graphics/post", "high"], ["graphics/upscaler", "quality"]]:
			Settings.set_value(pair[0], pair[1])
	print("FRAMES quality=%s upscaler=%s" % [Settings.get_value("graphics/quality"), Settings.get_value("graphics/upscaler")])
	app = (load("res://ui/app.tscn") as PackedScene).instantiate() as App
	get_tree().root.add_child.call_deferred(app)
	await get_tree().process_frame
	await _until(func() -> bool: return app.booted, 10.0)
	await _wait(1.0)
	_begin("a_campaigns")
	Bus.go(&"campaigns")
	await _wait(3.0)
	_end()
	Bus.home()
	await _wait(0.8)
	Bus.go(&"host")
	await _wait(0.8)
	var setup := app.router.current() as HostSetupScreen
	setup.load_preset(TableSetup.PRESET_OUR_CAMPAIGN)
	setup.values["connection/address"] = "this_pc"
	setup.values["connection/port"] = 24996
	setup.values["story/confirmed"] = int(setup.values.get("table/session_number", 1))
	_begin("b_lobby")
	setup._host()
	await _wait(9.0)
	_end()
	var sam := Net.add_test_player("Sam")
	await _wait(0.5)
	sam.lobby_request("claim_seat", {"seat": "avander"})
	_begin("c_table")
	Net.seat.lobby_request("start")
	await _wait(6.0)
	_end()
	Net.stop()
	await _wait(0.3)
	print("FRAMES DONE ", ProjectSettings.globalize_path(out))
	get_tree().quit()


func _begin(step: String) -> void:
	_step = step
	_frame = 0
	_worst = 0.0
	_worst_at = -1
	_flagged = 0
	_capturing = true
	_capture_loop()


func _end() -> void:
	_capturing = false
	print("FRAMES %s frames=%d worst=%.4f at=%d flagged=%d" % [_step, _frame, _worst, _worst_at, _flagged])


func _capture_loop() -> void:
	var step := _step
	while _capturing and _step == step:
		await RenderingServer.frame_post_draw
		if not _capturing or _step != step:
			return
		var img := get_viewport().get_texture().get_image()
		var r := pink_ratio(img)
		if r > _worst:
			_worst = r
			_worst_at = _frame
		var bad := r > PINK_LIMIT
		if bad:
			_flagged += 1
		if (bad and _flagged <= 12) or _frame % 10 == 0:
			img.resize(img.get_width() / 2, img.get_height() / 2)
			img.save_png(out + "%s_%04d%s.png" % [step, _frame, "_PINK" if bad else ""])
		_frame += 1


## The share of a grid of samples that look magenta or hot pink (red and blue high, green well below both).
static func pink_ratio(img: Image) -> float:
	var w := img.get_width()
	var h := img.get_height()
	if w <= 0 or h <= 0:
		return 0.0
	var hits := 0
	var total := 0
	for gy in range(48):
		for gx in range(80):
			var c := img.get_pixel(int((gx + 0.5) * w / 80.0), int((gy + 0.5) * h / 48.0))
			total += 1
			if c.r > 0.5 and c.b > 0.35 and c.g < 0.55 * minf(c.r, c.b):
				hits += 1
	return float(hits) / float(total)


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _until(cond: Callable, seconds: float) -> void:
	var until := Time.get_ticks_msec() + int(seconds * 1000)
	while not bool(cond.call()) and Time.get_ticks_msec() < until:
		await get_tree().process_frame
