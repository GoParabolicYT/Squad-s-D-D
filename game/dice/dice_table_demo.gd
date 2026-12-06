extends Control
## Live-table dice demo (D2-SYS-31): the dice tray overlay in its slot at the bottom of a table-like screen,
## with several people rolling at once (a group save, an advantage check, the DM's attack, a damage roll),
## fed through the real TurnDesk views exactly as at the table. Runs as the DM (sees everything) or, with
## --player, as Bram (the DM's hidden roll shows as a screen).
##
##   Godot --path <repo> res://game/dice/dice_table_demo.tscn -- [--player] [--render <absolute folder>]

var overlay: DiceTrayOverlay
var desk := TurnDesk.new()
var as_player := false
var _viewer := "dm"


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var args := OS.get_cmdline_user_args()
	as_player = args.has("--player")
	_viewer = "p2" if as_player else "dm"
	var bg := ColorRect.new()
	bg.color = Color("1f2a24")
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	var grid := _grid()
	add_child(grid)
	var slot := Control.new()
	slot.name = "dice_tray_slot"
	slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	slot.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	slot.offset_left = -280
	slot.offset_right = 280
	slot.offset_top = -320
	slot.offset_bottom = -20
	add_child(slot)
	overlay = DiceTrayOverlay.attach(slot)
	overlay.feed.viewer = _viewer
	overlay.feed.is_dm = not as_player
	overlay.feed.names = {"dm": "DM", "p1": "Aria", "p2": "Bram", "p3": "Cleo"}
	overlay.feed.colors = {"p1": Color("e2735f"), "p2": Color("6fa8dc"), "p3": Color("86c48f")}
	overlay.feed.roles = {"dm": "dm", "p1": "player", "p2": "player", "p3": "player"}
	overlay.feed.take_view({})
	overlay.pinned = true
	var r := args.find("--render")
	if r >= 0 and r + 1 < args.size():
		_render(args[r + 1])
	else:
		_round()


## One busy moment at the table.
func _round() -> void:
	var stealth := RollRequest.new(&"skill", "Stealth").add_modifier("Dex", 3).add_advantage("Pass without Trace")
	desk.free_roll("p1", "Aria", stealth.to_dict())
	var call: Result = desk.call_for_rolls([{"actor": "p2", "name": "Bram"}, {"actor": "p3", "name": "Cleo"}], {"label": "Dex save", "dc": 14, "group": true})
	desk.answer_call(String(call.value), "p2")
	desk.answer_call(String(call.value), "p3")
	var attack := RollRequest.new(&"attack", "Ogre: Greatclub").add_modifier("to hit", 6)
	desk.free_roll("dm", "DM", attack.to_dict(), "", as_player)
	var dmg := RollRequest.new(&"damage", "Smite", "2d6 + 2d8 + 3")
	desk.free_roll("p3", "Cleo", dmg.to_dict())
	overlay.feed.take_view(desk.view_for(_viewer, not as_player))


func _render(folder: String) -> void:
	DirAccess.make_dir_recursive_absolute(folder)
	await _frames(20)
	var t0 := Time.get_ticks_msec()
	_round()
	var marks := [[700, "1_in_hand"], [1700, "2_mid_throw"], [2400, "3_landing"]]
	var tag := "player" if as_player else "dm"
	for m: Array in marks:
		while Time.get_ticks_msec() - t0 < int(m[0]):
			await get_tree().process_frame
		_save(folder, "%s_%s" % [tag, m[1]])
	var deadline := Time.get_ticks_msec() + 15000
	while overlay.stage.tray.busy and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	await _frames(40)
	_save(folder, "%s_4_at_rest" % tag)
	var frame_ms: float = await _frame_ms(60)  # a coroutine: awaited here (the 07:04 export refused the old form)
	print("dice_table_demo: frame time with the tray open %.2f ms" % frame_ms)
	get_tree().quit()


func _frame_ms(n: int) -> float:
	var start := Time.get_ticks_usec()
	for i in range(n):
		await get_tree().process_frame
	return float(Time.get_ticks_usec() - start) / 1000.0 / n


func _save(folder: String, file: String) -> void:
	get_viewport().get_texture().get_image().save_png(folder.path_join(file + ".png"))
	overlay.viewport.get_texture().get_image().save_png(folder.path_join(file + "_tray.png"))
	print("dice_table_demo: saved ", file)


func _frames(n: int) -> void:
	for i in range(n):
		await get_tree().process_frame


## A faint battle-map grid, so the overlay is seen over something.
func _grid() -> Control:
	var c := Control.new()
	c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.draw.connect(func() -> void:
		var s := c.size
		for x in range(0, int(s.x), 48):
			c.draw_line(Vector2(x, 0), Vector2(x, s.y), Color(1, 1, 1, 0.05))
		for y in range(0, int(s.y), 48):
			c.draw_line(Vector2(0, y), Vector2(s.x, y), Color(1, 1, 1, 0.05)))
	return c
