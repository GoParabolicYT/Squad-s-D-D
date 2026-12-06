extends Node
## QA: GPU memory and frame-time probe for the hero texture sets (owner rule 9: 8K heroes, and the game must run well on an
## 8 GB GPU at the High tier, docs/data/asset_quality.json). Run it in a WINDOW (a headless run has no GPU to measure), one run
## at a time on a private copy: other Godot windows on the same GPU distort the frame times.
##
##   Godot --path <copy> res://tools/qa/vram_probe.tscn -- --profile=test-qa
##   env PROBE_TARGET   "hero"     one roster hero alone in an empty scene: the memory DELTA is that hero's own cost (default)
##                      "table"    the table demo with all five heroes (world textures included: the totals are big)
##                      "showcase" the character-select stage
##   env PROBE_HERO     roster id for the "hero" target (default "avander")
##   env PROBE_8K       "1": use <model>_8k.glb where it exists; "0": the 4K models the roster names (default "0")
##   env PROBE_SIZE     window size, e.g. "2560x1440" (default: keep). project.godot starts MAXIMIZED, so --resolution is ignored;
##                      the probe switches to a plain window of this size once the scene has settled
##   env PROBE_QUALITY  low | medium | high | ultra, for the table demo (default "high")
##   env PROBE_SETTLE   frames to let the scene load and settle before measuring (default 240)
##   env PROBE_FRAMES   frames measured (default 600)
##
## Prints ONE line, easy to grep:
##   PROBE target=table tex=8K tier=high window=2560x1440 vsync=0 max_fps=0 vram_mb=.. texture_mb=.. buffer_mb=..
##         frame_ms_avg=.. p95=.. p99=.. max=.. fps=..                       (and, for "hero": base_*, delta_texture_mb, delta_vram_mb)
## vsync is switched off AFTER the scene settles (the game's settings service applies the player's vsync at start) so the frame
## time is the work, not the refresh rate; the line says what was really in effect. It changes no project file: for the table
## demo it rewrites the roster entries IN MEMORY (TokenView.roster()) before the scene builds its tokens.

var _target := "hero"
var _use_8k := false
var _tier := "high"
var _size := ""


func _ready() -> void:
	_target = _env("PROBE_TARGET", "hero")
	_use_8k = _env("PROBE_8K", "0") == "1"
	_tier = _env("PROBE_QUALITY", "high")
	_size = _env("PROBE_SIZE", "")
	var settle := int(_env("PROBE_SETTLE", "240"))
	var frames := int(_env("PROBE_FRAMES", "600"))
	var swapped: PackedStringArray = PackedStringArray()
	var extra := ""
	var base_tex := 0.0
	var base_vram := 0.0
	var hero_node: Node3D = null
	match _target:
		"table":
			TableQuality.override_tier = _tier
			var roster := TokenView.roster()
			for id: String in roster:
				var entry: Dictionary = roster[id]
				var hi := _model_for(entry)
				if hi != String(entry.get("model_file", "")):
					entry["model_file"] = hi
					swapped.append(id)
			add_child((load("res://game/table/demo/table_demo.tscn") as PackedScene).instantiate())
		"showcase":
			var showcase := (load("res://showcase/party_showcase.tscn") as PackedScene).instantiate()
			# Embedded (as the lobby's hero stage uses it) ignores the command line, so its texture choice is the scene's own
			# default: 8K wherever an _8k copy exists, whatever PROBE_8K says. PROBE_EMBEDDED=0 runs the full stage, which reads
			# --tex4k from the command line (put it after the "--"), so a real 4K versus 8K comparison needs that.
			if _env("PROBE_EMBEDDED", "1") == "1":
				showcase.set("embedded", true)
				showcase.set("use_8k_textures", _use_8k)
			add_child(showcase)
		_:
			# A bare stage: a camera, a light and nothing else, so the memory delta of adding the hero is the hero's own.
			var cam := Camera3D.new()
			cam.position = Vector3(0, 1.0, 3.2)
			add_child(cam)
			var sun := DirectionalLight3D.new()
			sun.rotation_degrees = Vector3(-50, 30, 0)
			add_child(sun)
			_prepare_window()
			for i in 90:
				await get_tree().process_frame
			base_tex = Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED)
			base_vram = Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)
			var info: Dictionary = TokenView.roster().get(_env("PROBE_HERO", "avander"), {})
			var rel := _model_for(info)
			if _use_8k and rel != String(info.get("model_file", "")):
				swapped.append(_env("PROBE_HERO", "avander"))
			var ps := load("res://" + rel) as PackedScene
			hero_node = ps.instantiate() as Node3D
			add_child(hero_node)
			extra = " hero=%s file=%s" % [_env("PROBE_HERO", "avander"), rel.get_file()]
	for i in settle:
		await get_tree().process_frame
	_prepare_window()
	for i in 90:
		await get_tree().process_frame
	_prepare_window()   # a second time: the settings service may have re-applied its own values meanwhile
	for i in 30:
		await get_tree().process_frame
	var samples: Array[float] = []
	var last := Time.get_ticks_usec()
	for i in frames:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		samples.append(float(now - last) / 1000.0)
		last = now
	samples.sort()
	var total := 0.0
	for s in samples:
		total += s
	var avg := total / maxf(samples.size(), 1)
	var win := get_window().size
	var tex := Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED)
	var vram := Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)
	if hero_node != null:
		extra += " base_texture_mb=%.1f delta_texture_mb=%.1f delta_vram_mb=%.1f" % [base_tex / 1048576.0, (tex - base_tex) / 1048576.0, (vram - base_vram) / 1048576.0]
	print("PROBE target=%s tex=%s tier=%s window=%dx%d vsync=%d max_fps=%d vram_mb=%.0f texture_mb=%.0f buffer_mb=%.0f frame_ms_avg=%.2f p95=%.2f p99=%.2f max=%.2f fps=%.0f swapped=%s%s" % [
		_target, "8K" if _use_8k else "4K", _tier, win.x, win.y, DisplayServer.window_get_vsync_mode(), Engine.max_fps,
		vram / 1048576.0, tex / 1048576.0, Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED) / 1048576.0,
		avg, _pct(samples, 0.95), _pct(samples, 0.99), samples[samples.size() - 1], 1000.0 / maxf(avg, 0.001),
		",".join(swapped), extra])
	get_tree().quit(0)


## The roster's model file, or its _8k copy when asked for and present (a res://-relative path either way).
func _model_for(entry: Dictionary) -> String:
	var rel := String(entry.get("model_file", ""))
	var hi := rel.get_basename() + "_8k.glb"
	if _use_8k and ResourceLoader.exists("res://" + hi):
		return hi
	return rel


func _prepare_window() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	if _size.contains("x"):
		var wh := _size.split("x")
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		DisplayServer.window_set_size(Vector2i(int(wh[0]), int(wh[1])))
		DisplayServer.window_set_position(Vector2i(0, 0))


static func _pct(sorted: Array[float], p: float) -> float:
	if sorted.is_empty():
		return 0.0
	return sorted[clampi(int(ceil(p * sorted.size())) - 1, 0, sorted.size() - 1)]


static func _env(key: String, fallback: String) -> String:
	var v := OS.get_environment(key)
	return v if v != "" else fallback
