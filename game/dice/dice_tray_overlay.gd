class_name DiceTrayOverlay
extends Control
## The live table's 3D dice (D2-SYS-31): every roll at the table, thrown into one shared tray on every screen,
## each die landing on the number the DM's PC already rolled. One line puts it on a screen:
##
##   DiceTrayOverlay.attach(dice_tray_slot)          # the Net autoload is found by itself
##
## It fills its slot (about 560x300 at 1080p suits it). It opens when someone rolls, shrinks to a small "Dice"
## chip when the table has been quiet for a few seconds (and then stops rendering, so it costs nothing), and can
## be switched off from the chip (saved with the player's dice preferences). Everything but the chip lets the
## mouse through to the map.
##
## What it shows comes from DiceTableFeed (sheet rolls, checks, saves, group and secret calls, turns, chat /r,
## and on the DM's PC the battle's rolls), so a player never sees a roll the spoiler firewall keeps from them;
## a hidden roll they know of shows as a little DM screen with a rattle and no numbers.
## Whose dice look how: your own active set for your rolls; the DM's Emberfire dice with lit-fire numbers for
## the DM (only the DM's dice glow); a steady player preset for everyone else; the DM's "uniform dice" rule and
## your "show others in my set" choice apply. The tray uses the board's locked lighting (dice_board.json).

signal opened
signal closed

const IDLE_SECONDS := 6.0
const PREF_KEY := "table_tray"
const DM_COLOR := Color(0.89, 0.67, 0.36)
const MAX_THROWN_DICE := 24   # more dice than this in one roll are laid down at rest instead of thrown

## False: the tray stays shut (the chip still shows, to switch it back on). Saved.
var enabled := true:
	set(value):
		enabled = value
		_prefs[PREF_KEY] = value
		if is_inside_tree():
			DiceSet.save_prefs(_prefs)
			if not value:
				close_tray()
			_update_chip()
## Kept open (the player clicked the chip) instead of closing when the table is quiet.
var pinned := false
var feed := DiceTableFeed.new()
var stage: DiceStage
var feel: DiceFeel
var ribbon: DiceResultsRibbon
var viewport: SubViewport
var frame: PanelContainer
var chip: Button
var shown: Array[Dictionary] = []   # entries thrown (or screened) this session, newest last (tests, diagnostics)

var _prefs: Dictionary = {}
var _my_set: Dictionary = {}
var _idle := 0.0
var _open := false
var _poll := 0.0
var _results: Dictionary = {}       # roller id -> {"name", "color", "total", "breakdown"} until their dice land
var _off: Button


## Puts the tray in `slot` (full size) and follows the table through `net` (default: the Net autoload).
static func attach(slot: Control, net: Node = null) -> DiceTrayOverlay:
	var o := DiceTrayOverlay.new()
	o.name = "DiceTrayOverlay"
	slot.add_child(o)
	o.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	o.feed.bind_net(net if net != null else o.get_node_or_null(^"/root/Net"))
	return o


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_prefs = DiceSet.load_prefs()
	enabled = bool(_prefs.get(PREF_KEY, true))
	feed.rolled.connect(_on_roll)
	frame = PanelContainer.new()
	frame.name = "Frame"
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var box := StyleBoxFlat.new()
	box.bg_color = Color(UiTokens.SURFACE, 0.0)
	box.border_color = Color(UiTokens.BORDER, 0.9)
	box.set_border_width_all(1)
	box.set_corner_radius_all(UiTokens.RADIUS_L)
	box.shadow_color = Color(0, 0, 0, 0.45)
	box.shadow_size = 10
	frame.add_theme_stylebox_override("panel", box)
	frame.visible = false
	add_child(frame)
	chip = Button.new()
	chip.name = "Chip"
	chip.focus_mode = Control.FOCUS_NONE
	chip.mouse_filter = Control.MOUSE_FILTER_STOP
	chip.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	chip.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	chip.grow_vertical = Control.GROW_DIRECTION_BEGIN
	chip.offset_left = -96
	chip.offset_top = -32
	chip.offset_right = -6
	chip.offset_bottom = -4
	chip.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	chip.pressed.connect(_on_chip)
	add_child(chip)
	_update_chip()


func _ready() -> void:
	_my_set = _own_set()


func _exit_tree() -> void:
	feed.unbind(true)


func _process(delta: float) -> void:
	_poll -= delta
	if _poll <= 0.0:
		_poll = 0.5
		feed.poll()
	if not _open:
		return
	if stage != null and stage.tray.busy:
		_idle = 0.0
	else:
		_idle += delta
	if _idle > IDLE_SECONDS and not pinned:
		close_tray()


# ------------------------------------------------------------------------------------------------ public

## Shows a roll by hand (solo practice, tests). result: RollResult.to_dict(); hidden: the viewer may not see it.
func show_roll(roller_id: String, roller_name: String, result: Dictionary, hidden: bool = false) -> void:
	var e := {"key": "manual:%d" % Time.get_ticks_usec(), "roller_id": roller_id, "name": roller_name,
		"label": str((result.get("request", {}) as Dictionary).get("label", "")) if result.get("request") is Dictionary else "",
		"source": "manual", "hidden": hidden, "secret": false, "visible": not hidden and not result.is_empty(),
		"faces": DiceTableFeed.faces_of(result) if not hidden else [] as Array[Dictionary], "total": int(result.get("total", 0)) if not hidden else 0,
		"breakdown": str(result.get("breakdown", "")) if not hidden else "", "crit": bool(result.get("crit", false)) and not hidden,
		"fumble": bool(result.get("fumble", false)) and not hidden, "result": result if not hidden else {}, "receipt": {}, "at": 0, "mine": roller_id == feed.viewer}
	_on_roll(e)


## Opens the tray (building the 3D scene the first time).
func open_tray() -> void:
	if _open:
		return
	_build_stage()
	_open = true
	_idle = 0.0
	frame.visible = true
	_off.visible = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_update_chip()
	opened.emit()


## Shuts the tray: clears it and stops rendering.
func close_tray() -> void:
	if not _open:
		return
	_open = false
	pinned = false
	frame.visible = false
	if _off != null:
		_off.visible = false
	if viewport != null:
		viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	if stage != null:
		stage.tray.clear()
		stage.tray.set_lanes([])
	if ribbon != null:
		ribbon.clear()
	_results.clear()
	_update_chip()
	closed.emit()


func is_open() -> bool:
	return _open


# ------------------------------------------------------------------------------------------------ rolls

func _on_roll(e: Dictionary) -> void:
	if not enabled:
		return
	open_tray()
	_idle = 0.0
	var rid := str(e.get("roller_id", DiceTableFeed.DM_ACTOR))
	var who := str(e.get("name", ""))
	var dm := feed.is_dm_actor(rid)
	var color := _color_of(rid, dm)
	var label := str(e.get("label", ""))
	shown.append(e)
	if shown.size() > 200:
		shown.pop_front()
	if not bool(e.get("visible", false)):
		stage.tray.screen_roll(rid, ("The DM" if dm else who) + " rolls behind the screen")
		return
	var faces: Array = e.get("faces", [])
	feel.set_label(rid, who, color)
	var breakdown := "%s: %s" % [label, str(e.get("breakdown", ""))] if not label.is_empty() else str(e.get("breakdown", ""))
	if bool(e.get("hidden", false)) or bool(e.get("secret", false)):
		breakdown += "  (only you and the DM see this)" if not feed.is_dm else "  (secret)"
	_results[rid] = {"name": who, "color": color, "total": int(e.get("total", 0)), "breakdown": breakdown}
	if faces.is_empty():
		_post_result(rid)
		return
	var tag := who if label.is_empty() else "%s · %s" % [who, label]
	stage.tray.throw_for(rid, faces, _set_for(rid, dm), {"label": tag, "color": color, "glows": dm,
		"outcome": outcome_of(e), "fast": faces.size() > MAX_THROWN_DICE,
		"seed": hash(str(e.get("commitment", ""))) if e.has("commitment") else 0})  # same roll, same throw on every screen


## What the tray's reveal effects need to know about a feed entry (see DiceTray.outcome_revealed).
static func outcome_of(e: Dictionary) -> Dictionary:
	var result: Dictionary = e.get("result", {}) if e.get("result") is Dictionary else {}
	var req: Dictionary = result.get("request", {}) if result.get("request") is Dictionary else {}
	var kind := str(req.get("source", "custom"))
	var label := str(e.get("label", ""))
	if kind == "save" and label.to_lower().contains("death"):
		kind = "death_save"
	return {"crit": bool(e.get("crit", false)), "fumble": bool(e.get("fumble", false)), "result": str(result.get("outcome", "")),
		"kind": kind, "critical_damage": kind == "damage" and bool(req.get("critical", false)), "damage_type": str(req.get("damage_type", "")),
		"total": int(e.get("total", 0)), "label": label, "roller": str(e.get("name", "")),
		# The DM asked for it (a roll call or a ruling's "roll for it"); a fight roll (the battle's dice).
		"requested": str(e.get("source", "")) in ["call", "turn"],
		"in_combat": str(e.get("source", "")) == "host" or kind in ["attack", "damage", "initiative", "death_save"]}


func _on_throw_finished(roller_id: String, _values: Array) -> void:
	_post_result(roller_id)


func _post_result(roller_id: String) -> void:
	if not _results.has(roller_id) or ribbon == null:
		return
	var r: Dictionary = _results[roller_id]
	_results.erase(roller_id)
	ribbon.add_result(roller_id, str(r["name"]), r["color"] as Color, int(r["total"]), str(r["breakdown"]))


## Whose dice look how (see the class notes).
func _set_for(roller_id: String, dm: bool) -> Dictionary:
	if dm:
		return DiceSet.dm_default() if roller_id != feed.viewer else _my_set
	var theirs := _my_set if roller_id == feed.viewer else DiceSet.player_default(_player_index(roller_id))
	var rules := {}
	if bool(_prefs.get("uniform_dice", false)) and feed.is_dm and _prefs.get("uniform_set") is Dictionary:
		rules = {"uniform_dice": true, "uniform_set": _prefs["uniform_set"]}
	return DiceSet.effective(theirs, _my_set, rules, _prefs if roller_id != feed.viewer else {})


func _own_set() -> Dictionary:
	var active: Variant = _prefs.get("active_set")
	if active is Dictionary and not (active as Dictionary).is_empty():
		var r := DiceSet.validate(active)
		if r.ok:
			return r.value
	return DiceSet.dm_default() if feed.is_dm else DiceSet.player_default(_player_index(feed.viewer))


static func _player_index(actor: String) -> int:
	return absi(hash(actor)) % DiceSet.PLAYER_DEFAULTS.size()


func _color_of(roller_id: String, dm: bool) -> Color:
	if feed.colors.has(roller_id):
		return feed.colors[roller_id]
	if dm:
		return DM_COLOR
	return Color.from_hsv(float(_player_index(roller_id)) / DiceSet.PLAYER_DEFAULTS.size(), 0.45, 0.95)


# ------------------------------------------------------------------------------------------------ building

func _build_stage() -> void:
	if stage != null:
		return
	if feed.is_dm or _my_set.is_empty():
		_my_set = _own_set()
	var holder := SubViewportContainer.new()
	holder.name = "View"
	holder.stretch = true
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.add_child(holder)
	viewport = SubViewport.new()
	viewport.name = "DiceViewport"
	viewport.own_world_3d = true
	viewport.transparent_bg = false
	viewport.audio_listener_enable_3d = true
	viewport.msaa_3d = Viewport.MSAA_4X
	viewport.handle_input_locally = false
	viewport.gui_disable_input = true
	holder.add_child(viewport)
	stage = DiceStage.new()
	stage.name = "DiceStage"
	viewport.add_child(stage)
	# Closer and steeper than the full-screen view: the tray just fills a slot this wide, so dice read larger.
	stage.frame_point(Vector3(0, 0, 0.2), 6.9, 52.0)
	stage.tray.own_effects = false
	stage.tray.reduced_motion = _reduced_motion()
	stage.tray.throw_finished.connect(_on_throw_finished)
	if String(stage.quality) == "low":
		viewport.msaa_3d = Viewport.MSAA_2X
	ribbon = DiceResultsRibbon.new()
	viewport.add_child(ribbon)
	feel = DiceFeel.new()
	feel.attach(stage.tray, ribbon)
	var off := Button.new()
	off.name = "Off"
	off.text = "×"
	off.tooltip_text = "Turn the 3D dice off (the chip turns them back on)"
	off.flat = true
	off.focus_mode = Control.FOCUS_NONE
	off.mouse_filter = Control.MOUSE_FILTER_STOP
	off.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	off.offset_left = -30
	off.offset_right = -4
	off.offset_top = 2
	off.offset_bottom = 28
	off.pressed.connect(func() -> void: enabled = false)
	_off = off
	add_child(off)  # beside the frame, not in it: a container would stretch it over the view
	_off.visible = _open


func _reduced_motion() -> bool:
	if get_node_or_null(^"/root/Settings") != null:
		return UiTokens.reduce_motion()
	return false


func _on_chip() -> void:
	if not enabled:
		enabled = true
		open_tray()
		pinned = true
	elif _open:
		close_tray()
	else:
		open_tray()
		pinned = true
	_update_chip()


func _update_chip() -> void:
	if chip == null:
		return
	if not enabled:
		chip.text = "Dice: off"
		chip.tooltip_text = "The 3D dice are off. Click to turn them back on."
	elif _open:
		chip.text = "Hide dice"
		chip.tooltip_text = "Hide the dice tray (it opens again when someone rolls)"
	else:
		chip.text = "Dice"
		chip.tooltip_text = "Show the dice tray"
