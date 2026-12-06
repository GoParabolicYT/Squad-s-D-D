class_name HelpLayer
extends CanvasLayer
## Help on every screen, over everything (the app adds one: `add_child(HelpLayer.new())` in App._ready):
## - F1 or the ? button (bottom left) opens the Help bar (HelpBar): guides, Show me, Do it;
## - F2 or ☰ opens the action tree (ActionTree) in a drawer on the left: the DM's long one, a player's short one;
## - the coach's ribbon (CoachRibbon) offers one gentle hint when someone seems stuck (Coach);
## - the first-run tours (HelpTour) for the DM and for players, the first time each reaches the table.
## It never takes the mouse except on its own buttons and panels, so the board stays clickable.

const LAYER := 90
const BAND := 0.055  # the cinematic letterbox share the table keeps clear at the bottom (GameTableScreen.LETTERBOX)
const TICK := 1.0
const TOUR_DELAY := 2.5
## Screens where the corner buttons stay out of the way (the start-up loading screen has its own look).
const QUIET_SCREENS: Array[StringName] = [&""]

var prefs := HelpPrefs.new()
var index: HelpIndex
var root: Control
var help_button: Button
var actions_button: Button
var ribbon: CoachRibbon
var drawer: PanelContainer
var tree: ActionTree
var bar: HelpBar
var tour_card: PanelContainer

var _tick := 0.0
var _idle := 0.0
var _visits: Dictionary[String, int] = {}
var _last_screen := ""
var _tour: Array[Dictionary] = []
var _tour_id := ""
var _tour_step := 0
var _tour_title: Label
var _tour_text: Label
var _tour_count: Label
var _tour_never: CheckBox
var _tour_back: Button
var _tour_next: Button
var _tour_wait := -1.0
## The screen the tour belongs to: on any other screen, or while a dialog is open, the card waits hidden.
var _tour_screen: StringName = &""
## The screen showing now (tests swap it for a fake).
var screen_now: Callable = func() -> StringName: return Actions.current_id()


func _init(prefs_path: String = HelpPrefs.PATH) -> void:
	layer = LAYER
	name = "Help"
	prefs = HelpPrefs.new(prefs_path)
	prefs.load_prefs()
	root = Control.new()
	root.name = "HelpRoot"
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	_build_corner()
	_build_drawer()
	_build_tour_card()


func _enter_tree() -> void:
	add_to_group(Actions.HELP_GROUP)


## Calls `method` on the help layer that's in the tree, if there is one.
static func call_on_layer(method: StringName, args: Array = []) -> void:
	var t := Engine.get_main_loop() as SceneTree
	if t == null:
		return
	var l := t.get_first_node_in_group(Actions.HELP_GROUP)
	if l != null and l.has_method(method):
		l.callv(method, args)


# ------------------------------------------------------------------------------------------------ building

func _build_corner() -> void:
	var corner := HBoxContainer.new()
	corner.name = "HelpCorner"
	corner.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	corner.grow_vertical = Control.GROW_DIRECTION_BEGIN
	corner.offset_left = UiTokens.SPACE_4
	corner.offset_bottom = -UiTokens.SPACE_2
	corner.add_theme_constant_override(&"separation", UiTokens.SPACE_2)
	corner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(corner)
	help_button = Screen.button("?", &"IconButton", func() -> void: toggle_help())
	help_button.name = "HelpButton"
	help_button.tooltip_text = "Help: how to do anything. Type what you want to do (F1)."
	help_button.custom_minimum_size = Vector2(UiTokens.TARGET_MIN, UiTokens.TARGET_MIN)
	help_button.add_theme_font_override(&"font", UiTokens.heading_font())
	help_button.add_theme_font_size_override(&"font_size", UiTokens.SIZE_LARGE)
	corner.add_child(help_button)
	actions_button = Screen.button("☰", &"IconButton", func() -> void: toggle_actions())
	actions_button.name = "ActionsButton"
	actions_button.tooltip_text = "Every action you can take, sorted into a tree, with search (F2)."
	actions_button.custom_minimum_size = Vector2(UiTokens.TARGET_MIN, UiTokens.TARGET_MIN)
	corner.add_child(actions_button)
	ribbon = CoachRibbon.new()
	ribbon.prefs = prefs
	ribbon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	ribbon.custom_minimum_size.x = 560
	ribbon.action_requested.connect(func(path: String) -> void:
		ribbon.dismiss()
		Actions.run(path))
	ribbon.topic_requested.connect(func(id: String) -> void:
		ribbon.dismiss()
		open_help(id))
	corner.add_child(ribbon)


func _build_drawer() -> void:
	drawer = PanelContainer.new()
	drawer.name = "ActionDrawer"
	drawer.theme_type_variation = &"HudTray"
	drawer.set_anchors_and_offsets_preset(Control.PRESET_LEFT_WIDE)
	drawer.offset_left = UiTokens.SPACE_4
	drawer.offset_right = UiTokens.SPACE_4 + 400
	drawer.offset_top = 84
	drawer.offset_bottom = -64
	drawer.visible = false
	root.add_child(drawer)
	var col := VBoxContainer.new()
	col.add_theme_constant_override(&"separation", UiTokens.SPACE_2)
	drawer.add_child(col)
	var head := HBoxContainer.new()
	col.add_child(head)
	var title := Screen.label("ACTIONS", &"Banner")
	title.name = "ActionsTitle"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	head.add_child(title)
	var x := Screen.button("✕", &"FlatButton", func() -> void: drawer.visible = false)
	x.name = "ActionsClose"
	x.tooltip_text = "Close the action tree (F2 or Esc)."
	head.add_child(x)
	tree = ActionTree.new()
	tree.ran.connect(func(_p: String) -> void: drawer.visible = false)
	tree.guide_requested.connect(func(id: String) -> void: open_help(id))
	col.add_child(tree)


func _build_tour_card() -> void:
	tour_card = PanelContainer.new()
	tour_card.name = "TourCard"
	tour_card.theme_type_variation = &"Ornate"
	# Opaque (the Ornate card is slightly see-through, and the table's text bled through it).
	var card := StyleBoxFlat.new()
	card.bg_color = UiTokens.SURFACE
	card.border_color = UiTokens.GOLD_DEEP
	card.set_border_width_all(1)
	card.set_corner_radius_all(UiTokens.RADIUS_M)
	card.set_content_margin_all(UiTokens.SPACE_6)
	card.shadow_color = Color(0, 0, 0, 0.55)
	card.shadow_size = 28
	card.shadow_offset = Vector2(0, 10)
	tour_card.add_theme_stylebox_override(&"panel", card)
	tour_card.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	tour_card.grow_horizontal = Control.GROW_DIRECTION_BOTH
	tour_card.grow_vertical = Control.GROW_DIRECTION_BEGIN
	tour_card.offset_bottom = -200
	tour_card.custom_minimum_size = Vector2(560, 0)
	tour_card.visible = false
	root.add_child(tour_card)
	var col := VBoxContainer.new()
	col.add_theme_constant_override(&"separation", UiTokens.SPACE_2)
	tour_card.add_child(col)
	_tour_count = Screen.label("", &"Banner")
	col.add_child(_tour_count)
	_tour_title = Screen.label("", &"H3")
	col.add_child(_tour_title)
	_tour_text = Screen.label("", &"", true)
	_tour_text.custom_minimum_size.x = 500
	col.add_child(_tour_text)
	var row := HBoxContainer.new()
	col.add_child(row)
	_tour_never = CheckBox.new()
	_tour_never.name = "TourNever"
	_tour_never.text = "Don't show tours again"
	_tour_never.tooltip_text = "You can still take a tour any time from Help (F1)."
	_tour_never.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_tour_never)
	var skip := Screen.button("Skip tour", &"FlatButton", func() -> void: end_tour())
	skip.name = "TourSkip"
	skip.tooltip_text = "Close the tour. Help (F1) ▸ Take the tour brings it back."
	row.add_child(skip)
	_tour_back = Screen.button("Back", &"", func() -> void: _show_step(_tour_step - 1))
	_tour_back.name = "TourBack"
	_tour_back.tooltip_text = "The step before."
	row.add_child(_tour_back)
	_tour_next = Screen.button("Next", &"PrimaryButton", func() -> void: _show_step(_tour_step + 1))
	_tour_next.name = "TourNext"
	_tour_next.tooltip_text = "The next step (Enter)."
	row.add_child(_tour_next)


# ------------------------------------------------------------------------------------------------ help bar

func _ensure_bar() -> void:
	if bar != null:
		return
	if index == null:
		index = HelpIndex.new()
		index.load_dir()
		for p: String in index.problems:
			Log.warn("Help: " + p)
	bar = HelpBar.new(index)
	bar.set_hints(prefs.hints_on)
	bar.show_me_requested.connect(show_me)
	bar.tour_requested.connect(func() -> void: start_tour())
	bar.hints_toggled.connect(func() -> void: toggle_hints())
	root.add_child(bar)


## Opens the Help bar on a search (or a topic id). Also `Actions.open_help(...)`.
func open_help(query: String = "") -> void:
	_ensure_bar()
	drawer.visible = false
	bar.open(query, _context())


func toggle_help() -> void:
	if bar != null and bar.visible:
		bar.close()
	else:
		open_help("")


func toggle_actions() -> void:
	drawer.visible = not drawer.visible
	if drawer.visible:
		if bar != null:
			bar.close()
		var ctx := _context()
		tree.role = "dm" if String(ctx.get("role", "")) == "dm" else "player"
		(drawer.find_child("ActionsTitle", true, false) as Label).text = "DM ACTIONS" if tree.role == "dm" else "YOUR ACTIONS"
		tree.refresh(ctx)
		tree.search.grab_focus.call_deferred()


func toggle_hints() -> void:
	prefs.set_hints(not prefs.hints_on)
	if bar != null:
		bar.set_hints(prefs.hints_on)
	if not prefs.hints_on:
		ribbon.dismiss()
	Bus.toast("Hints on." if prefs.hints_on else "Hints off. Turn them back on in Help (F1).", Bus.INFO)


## "Show me": goes to the guide's screen (if it's another one), then rings the control in gold.
func show_me(topic: Dictionary) -> void:
	var sm: Dictionary = topic.get("show_me", {}) if topic.get("show_me") is Dictionary else {}
	if bar != null:
		bar.close()
	var screen := StringName(String(sm.get("screen", "")))
	if screen != &"" and Actions.current_id() != screen:
		Bus.go(screen)
		await get_tree().process_frame
		await get_tree().process_frame
	ring(String(sm.get("control", "")), String(topic.get("where", "")))


## Rings a control by name on the current screen (or on this layer), after showing its tab. False if not found.
func ring(control_name: String, caption: String = "") -> bool:
	if control_name.is_empty():
		if not caption.is_empty():
			Bus.toast("Look for: " + caption, Bus.INFO)
		return false
	var c := Actions.find_control(Actions.current_screen(), control_name)
	if c == null:
		c = Actions.find_control(root, control_name)
	if c == null:
		c = Actions.find_control(get_tree().root, control_name)
	if c == null:
		Bus.toast("It isn't on this screen right now. Look for: " + (caption if not caption.is_empty() else control_name), Bus.INFO)
		return false
	_reveal(c)
	_ring_now.call_deferred(c, caption if not caption.is_empty() else control_name)
	return true


func _ring_now(c: Control, caption: String) -> void:
	if is_instance_valid(c):
		HelpSpotlight.ring(c, caption, root)


## Opens the tabs (and folded panels) a control sits in, so it can be seen.
static func _reveal(c: Control) -> void:
	var child: Node = c
	var p := c.get_parent()
	while p != null:
		var tabs := p as TabContainer
		if tabs != null:
			var i := tabs.get_tab_idx_from_control(child as Control)
			if i >= 0:
				tabs.current_tab = i
		var sc := p as ScrollContainer
		if sc != null:
			sc.ensure_control_visible(c)
		child = p
		p = p.get_parent()


# ------------------------------------------------------------------------------------------------ tours

## Starts the tour for this seat's role (or `tour`).
func start_tour(tour: String = "") -> void:
	var ctx := _context()
	_tour_id = tour if not tour.is_empty() else HelpTour.for_role(String(ctx.get("role", "player")))
	_tour = HelpTour.steps(_tour_id)
	_tour_screen = StringName(screen_now.call())
	_tour_never.button_pressed = false
	_show_step(0)


func end_tour() -> void:
	if not _tour_id.is_empty():
		prefs.mark_tour(_tour_id)
		if _tour_never.button_pressed:
			prefs.mark_tour(HelpTour.DM)
			prefs.mark_tour(HelpTour.PLAYER)
	tour_card.visible = false
	_tour = []
	_tour_screen = &""
	_clear_spotlights()


func _clear_spotlights() -> void:
	for s: Node in root.get_children():
		if String(s.name).begins_with("Spotlight"):
			s.queue_free()


## The tour waits (hidden, not finished) while another screen shows or a dialog is open: the card is on a
## layer above the app's dialogs, so it must never sit over one.
func _tour_blocked() -> bool:
	if StringName(screen_now.call()) != _tour_screen:
		return true
	return is_inside_tree() and not get_tree().get_nodes_in_group(Modal.OPEN_GROUP).is_empty()


func _show_step(i: int) -> void:
	if i >= _tour.size():
		end_tour()
		return
	_tour_step = maxi(0, i)
	var s := _tour[_tour_step]
	_tour_count.text = "TOUR · %d OF %d" % [_tour_step + 1, _tour.size()]
	_tour_title.text = String(s["title"])
	_tour_text.text = String(s["text"])
	_tour_back.disabled = _tour_step == 0
	_tour_next.text = "Done" if _tour_step == _tour.size() - 1 else "Next"
	tour_card.visible = not _tour_blocked()
	var name_ := String(s.get("control", ""))
	if tour_card.visible and not name_.is_empty():
		var c := Actions.find_control(Actions.current_screen(), name_)
		if c == null:
			c = Actions.find_control(root, name_)
		if c != null and c.is_visible_in_tree():
			HelpSpotlight.ring(c, String(s["title"]), root)


# ------------------------------------------------------------------------------------------------ input and the coach

func _input(event: InputEvent) -> void:
	if event is InputEventMouseButton or event is InputEventKey:
		if event.is_pressed():
			_idle = 0.0
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo:
		return
	if _is(event, &"lantern_help", KEY_F1):
		toggle_help()
	elif _is(event, &"lantern_actions", KEY_F2):
		toggle_actions()
	elif k.keycode == KEY_ESCAPE and bar != null and bar.visible:
		bar.close()
	elif k.keycode == KEY_ESCAPE and drawer.visible:
		drawer.visible = false
	elif k.keycode == KEY_ESCAPE and tour_card.visible:
		end_tour()
	elif (k.keycode == KEY_ENTER or k.keycode == KEY_KP_ENTER) and tour_card.visible:
		_show_step(_tour_step + 1)
	else:
		return
	get_viewport().set_input_as_handled()


func _is(event: InputEvent, action: StringName, fallback: Key) -> bool:
	if InputMap.has_action(action):
		return event.is_action_pressed(action, false, true)
	var k := event as InputEventKey
	return k != null and k.keycode == fallback and not k.ctrl_pressed and not k.alt_pressed and not k.shift_pressed


func _process(delta: float) -> void:
	_idle += delta
	_tick += delta
	if not _tour.is_empty():
		var blocked := _tour_blocked()
		if blocked and tour_card.visible:
			tour_card.visible = false
			_clear_spotlights()
		elif not blocked and not tour_card.visible:
			_show_step(_tour_step)
	if _tour_wait >= 0.0:
		_tour_wait -= delta
		if _tour_wait < 0.0:
			_maybe_tour()
	if _tick < TICK:
		return
	_tick = 0.0
	var screen := String(screen_now.call())
	root.visible = not QUIET_SCREENS.has(StringName(screen))
	if screen != _last_screen:
		_last_screen = screen
		_visits[screen] = int(_visits.get(screen, 0)) + 1
		if screen in ["table", "tabletop"]:
			_tour_wait = TOUR_DELAY
	if drawer.visible and not tree.search.has_focus():
		tree.refresh(_context())
	if tour_card.visible or (bar != null and bar.visible):
		return
	ribbon.offer(Coach.next_hint(coach_context()))


## Actions.context() plus what the coach needs (see Coach).
func coach_context() -> Dictionary:
	var c := _context()
	c["idle"] = _idle
	c["first_visit"] = int(_visits.get(String(c.get("screen", "")), 0)) <= 1
	var s := Actions.current_screen()
	if Store.seat != null and Store.seat.store != null:
		var st: Dictionary = Store.seat.store.state
		c["maps"] = TableData.maps(st).size()
		c["requests"] = (TableData.root(st).get("requests", {}) as Dictionary).size() if String(c.get("role", "")) == "dm" else 0
		c["party_down"] = Coach.party_down(st)
	if s != null:
		if s.has_method(&"my_character_id"):
			c["has_hero"] = not String(s.call(&"my_character_id")).is_empty()
		if s.has_method(&"fight_docked"):
			c["dock_open"] = bool(s.call(&"fight_docked"))
	return c


func _context() -> Dictionary:
	return Actions.context()


func _maybe_tour() -> void:
	# Only on the table itself: not if the DM already moved on (host, lobby, settings) during the delay.
	if not String(screen_now.call()) in ["table", "tabletop"]:
		return
	if not get_tree().get_nodes_in_group(Modal.OPEN_GROUP).is_empty():
		_tour_wait = TOUR_DELAY  # a dialog is open: try again once it's closed
		return
	var ctx := _context()
	var role := String(ctx.get("role", "none"))
	if role == "none" or not prefs.hints_on:
		return
	var id := HelpTour.for_role(role)
	if prefs.tour_done(id) or tour_card.visible:
		return
	start_tour(id)
