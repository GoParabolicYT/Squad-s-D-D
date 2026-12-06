class_name HeroStage
extends SubViewportContainer
## The lobby's "Choose your hero" stage: the party showcase (res://showcase/party_showcase.tscn, the ruined
## temple with every hero on their ring) running live inside the lobby. Picking a hero glides the camera to
## them; name plates say who plays whom.
##
## The 3D loads on a worker thread after the stage appears (a "Setting the stage…" note shows meanwhile); the
## lobby's loading screen (ScreenTransition) has usually loaded it already. The stage's picture stays hidden
## until the showcase has drawn SETTLE_FRAMES frames: a 3D view shown before it has rendered (temporal
## upscaling with no history yet, materials whose shaders are still compiling) flashed pink. `stage_ready`
## says it's showing for real. Headless runs (tests) and PCs that can't render 3D get the party's 4K
## portrait render instead.

signal stage_ready

const SCENE := "res://showcase/party_showcase.tscn"
const STILL := "res://showcase/renders/02_front.png"
const ROSTER := "res://assets/characters/party_roster.json"
## Frames the showcase draws out of sight before its picture shows.
const SETTLE_FRAMES := 8

## Width over height of the stage; HeroSelect sets it so the stage and the hero cards fill the screen.
var aspect := 16.0 / 9.0
var viewport: SubViewport
var showcase: Node = null
## The stage shows its real picture (the live party, or the still): `stage_ready` has gone out.
var is_ready := false
var _note: Label
var _pending_focus := ""
var _plates: Dictionary = {}


func _init() -> void:
	name = "HeroStage"
	stretch = true
	custom_minimum_size = Vector2(320, 180)
	tooltip_text = "The party in the ruined temple. Drag to look around; hover a hero's card to bring the camera to them."
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	viewport = SubViewport.new()
	viewport.handle_input_locally = true
	viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	add_child(viewport)
	_note = Screen.label("Setting the stage…", &"Muted")
	_note.set_anchors_preset(Control.PRESET_CENTER)
	add_child(_note)  # beside the viewport, not in it: it shows while the viewport's picture is hidden


## Keeps the stage at the showcase's 16:9 as the card's width changes (a container can't ask for that).
func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		var h := clampf(size.x / maxf(aspect, 0.1), 200.0, 900.0)
		if absf(custom_minimum_size.y - h) > 1.0:
			custom_minimum_size.y = h
		if _note != null:
			_note.position = (size - _note.size) * 0.5


## What the stage loads, for the loading screen to fetch on worker threads first: the showcase scene and
## every hero's model (the 8K version where there is one, as the embedded showcase uses).
static func preload_paths() -> Array[String]:
	var out: Array[String] = [SCENE]
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(ROSTER)) if FileAccess.file_exists(ROSTER) else null
	var script := load("res://showcase/party_showcase.gd") as GDScript if ResourceLoader.exists("res://showcase/party_showcase.gd") else null
	var on_stage := {}
	if script != null:
		for p: Variant in script.get_script_constant_map().get("PARTY", []):
			on_stage[String((p as Dictionary).get("id", ""))] = true
	if data is Dictionary:
		for c: Variant in (data as Dictionary).get("characters", []):
			if c is Dictionary and String((c as Dictionary).get("model_file", "")) != "" \
					and (on_stage.is_empty() or on_stage.has(String((c as Dictionary).get("id", "")))):
				var path := "res://" + String((c as Dictionary)["model_file"])
				var hi := path.get_basename() + "_8k.glb"
				out.append(hi if ResourceLoader.exists(hi) else path)
	return out


func _ready() -> void:
	if DisplayServer.get_name() == "headless" or RenderingServer.get_rendering_device() == null:
		_show_still()
		_mark_ready()
		return
	self_modulate.a = 0.0  # the viewport's picture stays out of sight until it has drawn real frames
	await get_tree().process_frame  # let the lobby draw first, then load the heavy 3D
	var scene: PackedScene = null
	if ResourceLoader.load_threaded_request(SCENE, "", true) == OK:
		while ResourceLoader.load_threaded_get_status(SCENE) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			await get_tree().process_frame
			if not is_inside_tree():
				return
		scene = ResourceLoader.load_threaded_get(SCENE) as PackedScene
	if not is_inside_tree():
		return
	if scene == null:
		_show_still()
		_reveal()
		return
	showcase = scene.instantiate()
	showcase.set("embedded", true)
	viewport.add_child(showcase)
	for id: String in _plates:
		showcase.call("set_plate", id, _plates[id])
	if not _pending_focus.is_empty():
		focus(_pending_focus)
	for i in range(SETTLE_FRAMES):
		await RenderingServer.frame_post_draw
		if not is_inside_tree():
			return
	_reveal()


## Frames one hero ("" for the whole party).
func focus(id: String) -> void:
	_pending_focus = id
	if showcase == null:
		return
	if id.is_empty():
		showcase.call("overview")
	else:
		showcase.call("focus", id)


func set_plate(id: String, text: String) -> void:
	_plates[id] = text
	if showcase != null:
		showcase.call("set_plate", id, text)


## Shows the stage's picture (a quick fade) and says so.
func _reveal() -> void:
	_note.visible = false
	var t := UiTokens.dur(UiTokens.DUR)
	if t > 0.0 and is_inside_tree():
		UiTokens.tween(self).tween_property(self, "self_modulate:a", 1.0, t)
	else:
		self_modulate.a = 1.0
	_mark_ready()


func _mark_ready() -> void:
	if is_ready:
		return
	is_ready = true
	stage_ready.emit()


func _show_still() -> void:
	_note.visible = false
	var tex := load(STILL) as Texture2D if ResourceLoader.exists(STILL) else null
	var still := TextureRect.new()
	still.texture = tex
	still.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	still.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	still.set_anchors_preset(Control.PRESET_FULL_RECT)
	viewport.add_child(still)
