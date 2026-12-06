extends Node
## Renders the example pictures for Settings ▸ Graphics. The party showcase is drawn through the real
## GraphicsService once per option (everything else on its default), then cropped to where each setting
## shows. Because the pictures come from the same code path the game uses, they also prove each setting
## reaches a real scene.
##
## Run it in a private mirror that has the assets and the showcase (it renders at native 4K):
##   tools/dev/mirror_test.sh capture --with=assets,showcase --scene=res://tools/ui/capture_graphics_examples.tscn -- --profile=capture --4k --out=<folder>
## It writes <folder>/<capture>.png (full 4K frames). tools/ui/crop_graphics_examples.py then cuts them into
## ui/theme/graphics_examples/*.webp, as listed in ui/theme/graphics_examples/examples.json.

const SHOWCASE := "res://showcase/party_showcase.tscn"
## The camera: the cinematic angle without name plates, title or badge, so only the 3D is compared.
const SHOT := {"name": "examples", "caption": "", "pos": Vector3(-5.4, 0.95, 5.7), "target": Vector3(0.5, 1.15, -0.4), "fov": 40.0,
	"far": 9.6, "far_t": 5.0, "blur": 0.11, "labels": false, "title": false, "badge": false}
const SETTLE_FRAMES := 150  # FSR 2, SDFGI and volumetric fog all build up over frames
## Each capture: a name and the settings that differ from the defaults. "scale" draws the 3D at that
## fraction of the output, which is exactly what a lower resolution does in full screen.
const CAPTURES: Array[Array] = [
	["base", {}],
	["res_1440p", {"scale": 1440.0 / 2160.0}],
	["res_1080p", {"scale": 0.5}],
	["fsr_ultra_quality", {"graphics/upscaler": "ultra_quality"}],
	["fsr_quality", {"graphics/upscaler": "quality"}],
	["fsr_balanced", {"graphics/upscaler": "balanced"}],
	["fsr_performance", {"graphics/upscaler": "performance"}],
	["msaa_4", {"graphics/msaa": 4}],
	["post_low", {"graphics/post": "low"}],
	["post_off", {"graphics/post": "off"}],
	["quality_medium", {"graphics/quality": "medium"}],
	["quality_low", {"graphics/quality": "low"}],
]
const GRAPHICS_KEYS := ["graphics/upscaler", "graphics/msaa", "graphics/post", "graphics/quality"]

var out_dir := ""


func _ready() -> void:
	var only: PackedStringArray = []  # --only=post_low,post_off renders just those (the rest stay as they are)
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out_dir = arg.trim_prefix("--out=")
		elif arg.begins_with("--only="):
			only = arg.trim_prefix("--only=").split(",", false)
	if out_dir.is_empty():
		push_error("Give an output folder: -- --out=<folder>")
		get_tree().quit(2)
		return
	DirAccess.make_dir_recursive_absolute(out_dir)
	Settings.set_value("display/window_mode", "windowed")  # keep the capture in a window
	var show := (load(SHOWCASE) as PackedScene).instantiate()
	add_child(show)
	show.set(&"rendering", true)  # holds the camera still and the lamps steady
	show.call(&"_set_shot", SHOT)
	var sv := show.get(&"sv") as SubViewport
	for i in range(SETTLE_FRAMES * 2):
		await get_tree().process_frame
	for cap: Array in CAPTURES:
		var name_text := String(cap[0])
		if not only.is_empty() and not only.has(name_text):
			continue
		var overrides: Dictionary = cap[1]
		for key: String in GRAPHICS_KEYS:
			Settings.set_value(key, overrides.get(key, SettingsSchema.entry(key)["default"]))
		await get_tree().process_frame
		if overrides.has("scale"):
			sv.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
			sv.scaling_3d_scale = float(overrides["scale"])
		for i in range(SETTLE_FRAMES):
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		var img := sv.get_texture().get_image()
		img.save_png(out_dir.path_join(name_text + ".png"))
		print("[capture] %s %s msaa=%d scale=%.3f mode=%d sdfgi=%s ssil=%s vfog=%s" % [name_text, img.get_size(), sv.msaa_3d, sv.scaling_3d_scale, sv.scaling_3d_mode,
			Graphics.feature("sdfgi"), Graphics.feature("ssil"), Graphics.feature("volumetric_fog")])
	get_tree().quit(0)
