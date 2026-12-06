class_name HeroStage
extends SubViewportContainer
## The lobby's "Choose your hero" stage: the party showcase (res://showcase/party_showcase.tscn, the ruined
## temple with every hero on their ring) running live inside the lobby. Picking a hero glides the camera to
## them; name plates say who plays whom.
##
## The 3D loads a frame after the stage appears (a "Setting the stage…" note shows meanwhile). Headless runs
## (tests) and PCs that can't render 3D get the party's 4K portrait render instead.

const SCENE := "res://showcase/party_showcase.tscn"
const STILL := "res://showcase/renders/02_front.png"

## Width over height of the stage; HeroSelect sets it so the stage and the hero cards fill the screen.
var aspect := 16.0 / 9.0
var viewport: SubViewport
var showcase: Node = null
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
	viewport.add_child(_note)


## Keeps the stage at the showcase's 16:9 as the card's width changes (a container can't ask for that).
func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		var h := clampf(size.x / maxf(aspect, 0.1), 200.0, 900.0)
		if absf(custom_minimum_size.y - h) > 1.0:
			custom_minimum_size.y = h


func _ready() -> void:
	if DisplayServer.get_name() == "headless" or RenderingServer.get_rendering_device() == null:
		_show_still()
		return
	await get_tree().process_frame  # let the lobby draw first, then load the heavy 3D
	if not is_inside_tree():
		return
	var scene := load(SCENE) as PackedScene
	if scene == null:
		_show_still()
		return
	showcase = scene.instantiate()
	showcase.set("embedded", true)
	viewport.add_child(showcase)
	_note.visible = false
	for id: String in _plates:
		showcase.call("set_plate", id, _plates[id])
	if not _pending_focus.is_empty():
		focus(_pending_focus)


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


func _show_still() -> void:
	_note.visible = false
	var tex := load(STILL) as Texture2D if ResourceLoader.exists(STILL) else null
	var still := TextureRect.new()
	still.texture = tex
	still.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	still.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	still.set_anchors_preset(Control.PRESET_FULL_RECT)
	viewport.add_child(still)
