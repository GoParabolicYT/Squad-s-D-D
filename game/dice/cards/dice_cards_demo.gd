extends Control
## Dice cards demo: the table as one player (Rook) sees it while the party rolls at once. The DM's request
## cards (a Perception check with advantage, a group Constitution save with disadvantage), then a burst of
## live roll cards: a natural 20 attack, a natural 1 save, a group Dexterity save filling in as three people
## roll (and failing), a max fire damage roll, the DM rolling behind the screen, an initiative, and one more
## roll than fits ("+1 more"). Every roll icon is shown bottom right. Fed by hand; no table needed.
##
##   Godot --path <repo> res://game/dice/cards/dice_cards_demo.tscn -- [--reduce-motion] [--render <absolute folder>]
##
## --render saves three frames (early, mid-animation, settled) plus close-ups of the settled cards, then quits.

const NAMES := {"dm": "DM", "p1": "Rook", "p2": "Aria", "p3": "Bram", "p4": "Cleo"}
const COLORS := {"p1": Color("e2735f"), "p2": Color("7f9fe0"), "p3": Color("86c48f"), "p4": Color("d9a6e8")}

var cards: DiceRollCards
var requests: DiceRequestCard
var _quiet := false
var _round := 0


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	theme = ThemeFactory.build()
	resized.connect(queue_redraw)
	var args := OS.get_cmdline_user_args()
	_quiet = args.has("--reduce-motion")
	_gallery()
	cards = DiceRollCards.attach(self)
	cards.place(CORNER_TOP_LEFT, Vector2(40.0, 40.0))
	cards.feed.viewer = "p1"
	cards.feed.is_dm = false
	cards.feed.names = NAMES.duplicate()
	cards.feed.colors = COLORS.duplicate()
	requests = DiceRequestCard.attach_requests(self) as DiceRequestCard
	requests.viewer = "p1"
	requests.roll_pressed.connect(_on_roll)
	if _quiet:
		cards.comfort_overrides = {"reduce_motion": true}
		requests.comfort_overrides = {"reduce_motion": true}
	var r := args.find("--render")
	if r >= 0 and r + 1 < args.size():
		_render(args[r + 1])
	else:
		_loop()


func _loop() -> void:
	while is_inside_tree():
		await _play()
		await _wait(7.0)
		cards.clear()
		requests.take_view({})
		await _wait(1.0)


## One busy moment at the table.
func _play() -> void:
	_round += 1
	requests.take_view({"calls": [_perception_call(), _con_save_call()]})
	await _wait(0.35)
	cards.show_entry(_entry("p1", "Longsword", "attack", 26, [[20, 20]], "success", {"breakdown": "1d20 (20) + 6 = 26"}))
	await _wait(0.16)
	cards.show_entry(_entry("p2", "Wis save", "save", 3, [[20, 1]], "failure", {"breakdown": "1d20 (1) + 2 = 3"}))
	await _wait(0.16)
	var group := _group_call()
	cards.show_call(group)
	await _wait(0.16)
	var sixes: Array = []
	for i in range(8):
		sixes.append([6, 6])
	cards.show_entry(_entry("p4", "Fireball", "damage", 48, sixes, "", {"damage_type": "fire", "breakdown": "8d6 (6, 6, 6, 6, 6, 6, 6, 6) = 48"}))
	await _wait(0.16)
	cards.show_entry(_entry("dm", "Goblin boss: Stealth", "check", 19, [[20, 13]], "", {"screen": true}))
	await _wait(0.16)
	cards.show_entry(_entry("p3", "Initiative", "initiative", 17, [[20, 14]], "", {"breakdown": "1d20 (14) + 3 = 17"}))
	var rolls := [[9, 7, false], [15, 12, true], [6, 4, false]]
	for i in range(3):
		await _wait(0.32)
		var t: Dictionary = (group["targets"] as Array)[i]
		t["result"] = {"total": int(rolls[i][0]), "natural": int(rolls[i][1]), "outcome": "", "crit": false, "fumble": false}
		t["beats_dc"] = bool(rolls[i][2])
		if i == 2:
			group["status"] = "closed"
		cards.show_call(group)
	await _wait(0.4)
	cards.show_entry(_entry("p2", "Stealth", "skill", 21, [[20, 16]], "success", {"breakdown": "1d20 (16) + 5 = 21"}))


func _on_roll(id: String) -> void:
	# The table would roll it; here the call simply goes away a moment later.
	await _wait(0.6)
	var left: Array = []
	for c: Dictionary in [_perception_call(), _con_save_call()]:
		if str(c["id"]) != id and requests.card_for(str(c["id"])) != null:
			left.append(c)
	requests.take_view({"calls": left})


func _perception_call() -> Dictionary:
	return {"id": "call_%d_a" % _round, "label": "Perception", "dice": "1d20", "dc": 15, "dc_hidden": false, "group": false, "bonus": 0,
		"advantage": ["Keen Senses"], "disadvantage": [], "status": "open", "targets": [{"actor": "p1", "name": "Rook"}]}


func _con_save_call() -> Dictionary:
	return {"id": "call_%d_b" % _round, "label": "Con save", "dice": "1d20", "dc_hidden": true, "group": true, "bonus": 0,
		"advantage": [], "disadvantage": ["Poisoned"], "status": "open", "targets": [{"actor": "p1", "name": "Rook"}]}


func _group_call() -> Dictionary:
	return {"id": "call_%d_g" % _round, "label": "Dex save", "dice": "1d20", "dc": 14, "dc_hidden": false, "group": true, "status": "open",
		"targets": [{"actor": "p2", "name": "Aria"}, {"actor": "p3", "name": "Bram"}, {"actor": "p4", "name": "Cleo"}]}


## A feed entry as DiceTableFeed makes it. faces: [[sides, value], ...]. extra: damage_type, critical,
## breakdown, screen (behind the DM's screen: this player can't see it).
func _entry(actor: String, label: String, source: String, total: int, faces: Array, outcome: String, extra: Dictionary = {}) -> Dictionary:
	var dice: Array[Dictionary] = []
	var natural := 0
	for f: Variant in faces:
		var pair: Array = f
		dice.append({"sides": int(pair[0]), "value": int(pair[1]), "kept": true})
		if int(pair[0]) == 20:
			natural = int(pair[1])
	var screen := bool(extra.get("screen", false))
	var req := {"source": source, "label": label, "damage_type": str(extra.get("damage_type", "")), "critical": bool(extra.get("critical", false))}
	var result := {"request": req, "total": total, "natural": natural, "crit": natural == 20, "fumble": natural == 1, "outcome": outcome,
		"breakdown": str(extra.get("breakdown", ""))}
	return {"key": "demo:%d:%s:%s" % [_round, actor, label], "roller_id": actor, "name": str(NAMES.get(actor, actor)), "label": label,
		"source": "sheet", "hidden": screen, "secret": false, "visible": not screen,
		"faces": [] if screen else dice, "total": 0 if screen else total, "breakdown": "" if screen else str(extra.get("breakdown", "")),
		"crit": natural == 20 and not screen, "fumble": natural == 1 and not screen, "result": {} if screen else result,
		"receipt": {}, "at": 0, "mine": actor == "p1"}


# ------------------------------------------------------------------------------------------------ the table behind

func _draw() -> void:
	var s := size
	draw_rect(Rect2(Vector2.ZERO, s), Color("0f141c"))
	var c := Vector2(s.x * 0.56, s.y * 0.56)
	for i in range(28):
		var r := lerpf(s.x * 0.75, 60.0, float(i) / 27.0)
		draw_circle(c, r, Color(0.89, 0.67, 0.36, 0.011))
	var step := 64.0
	var x := fmod(s.x * 0.5, step)
	while x < s.x:
		draw_line(Vector2(x, 0.0), Vector2(x, s.y), Color(1.0, 1.0, 1.0, 0.03), 1.0)
		x += step
	var y := fmod(s.y * 0.5, step)
	while y < s.y:
		draw_line(Vector2(0.0, y), Vector2(s.x, y), Color(1.0, 1.0, 1.0, 0.03), 1.0)
		y += step
	for t: Array in [[0.5, 0.52, "e2735f"], [0.56, 0.6, "7f9fe0"], [0.47, 0.64, "86c48f"], [0.6, 0.47, "d9a6e8"], [0.7, 0.55, "c8564b"]]:
		var p := Vector2(s.x * float(t[0]), s.y * float(t[1]))
		draw_circle(p + Vector2(0.0, 5.0), 21.0, Color(0.0, 0.0, 0.0, 0.35))
		draw_circle(p, 20.0, Color(String(t[2])).darkened(0.35))
		draw_circle(p, 20.0, UiTokens.GOLD_DEEP, false, 2.0, true)


## Every icon, labelled, bottom right.
func _gallery() -> void:
	var panel := PanelContainer.new()
	panel.name = "Gallery"
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(UiTokens.SURFACE, 0.92)
	sb.border_color = UiTokens.BORDER
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(UiTokens.RADIUS_L)
	sb.set_content_margin_all(12.0)
	panel.add_theme_stylebox_override(&"panel", sb)
	panel.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	panel.offset_left = -24.0
	panel.offset_right = -24.0
	panel.offset_top = -24.0
	panel.offset_bottom = -24.0
	add_child(panel)
	var col := VBoxContainer.new()
	col.add_theme_constant_override(&"separation", 8)
	panel.add_child(col)
	var title := Label.new()
	title.text = "ROLL ICONS"
	title.add_theme_font_override(&"font", UiTokens.banner_font())
	title.add_theme_font_size_override(&"font_size", 12)
	title.add_theme_color_override(&"font_color", UiTokens.GOLD)
	col.add_child(title)
	var grid := GridContainer.new()
	grid.columns = 10
	grid.add_theme_constant_override(&"h_separation", 6)
	grid.add_theme_constant_override(&"v_separation", 6)
	col.add_child(grid)
	for k: String in DiceRollIcons.all_kinds():
		var cell := VBoxContainer.new()
		cell.custom_minimum_size = Vector2(68.0, 0.0)
		cell.add_theme_constant_override(&"separation", 2)
		var icon := DiceRollIcons.make(k, 34.0)
		icon.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		cell.add_child(icon)
		var l := Label.new()
		l.text = k.replace("_", " ")
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		l.add_theme_font_size_override(&"font_size", 10)
		l.add_theme_color_override(&"font_color", UiTokens.TEXT_MUTED)
		cell.add_child(l)
		grid.add_child(cell)


# ------------------------------------------------------------------------------------------------ render

func _render(folder: String) -> void:
	DirAccess.make_dir_recursive_absolute(folder)
	await _frames(12)
	var t0 := Time.get_ticks_msec()
	var f0 := Engine.get_frames_drawn()
	_play()
	var marks := [[600, "dice_cards_1_early"], [1560, "dice_cards_2_mid"], [3800, "dice_cards_3_settled"]]
	var burst_ms := 0.0
	for m: Array in marks:
		while Time.get_ticks_msec() - t0 < int(m[0]):
			await get_tree().process_frame
		if str(m[1]).ends_with("mid"):
			burst_ms = float(Time.get_ticks_msec() - t0) / float(maxi(1, Engine.get_frames_drawn() - f0))
		_save(folder, str(m[1]))
	var img := get_viewport().get_texture().get_image()
	# The window may be scaled (content scale), so canvas rects are mapped to image pixels.
	var k := Vector2(img.get_size()) / get_viewport().get_visible_rect().size
	_crop(img, cards.column.get_global_rect().grow(16.0), k, folder.path_join("dice_cards_3_settled_cards.png"))
	_crop(img, requests.get_global_rect().grow(24.0), k, folder.path_join("dice_cards_3_settled_requests.png"))
	_crop(img, (get_node(^"Gallery") as Control).get_global_rect(), k, folder.path_join("dice_cards_icons.png"))
	print("dice_cards_demo: %.2f ms a frame during the burst" % burst_ms)
	get_tree().quit()


func _crop(img: Image, area: Rect2, k: Vector2, path: String) -> void:
	var px := Rect2i(Vector2i((area.position * k).floor()), Vector2i((area.size * k).ceil()))
	var r := px.intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	if r.size.x <= 0 or r.size.y <= 0:
		return
	var part := img.get_region(r)
	part.save_png(path)
	print("dice_cards_demo: saved ", path.get_file())


func _save(folder: String, file: String) -> void:
	get_viewport().get_texture().get_image().save_png(folder.path_join(file + ".png"))
	print("dice_cards_demo: saved ", file)


func _frames(n: int) -> void:
	for i in range(n):
		await get_tree().process_frame


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout
