class_name GameTableScreen
extends TableScreen
## The game table (route "table"): where the DM and the players sit once the session starts. The 3D board
## (TableScreen: maps, tokens, tools, the DM's scene builder, the table frame) with what a session needs
## around it:
## - the battle: the DM's "Start a fight" (or "Back to the fight" while one runs); players get "Join the
##   fight" as soon as one starts. The battle screen opens over the table, and Back returns here;
## - turns in a drawer on the left: the DM's TurnQueue (declarations, "Ask for a roll…") and a planner for
##   playing a hero; a player's TurnPlanner (open by default for players). For the DM the drawer takes the
##   place of the table tools while it's open;
## - quick buttons in the frame: Turns, the player's own Sheet, the World map (beside the frame's Journal,
##   Handouts or Command Center, Compendium and Menu);
## - the DM's Set / Reveal the scene; a break banner; and everyone back to the lobby when the DM says so.
## Esc opens the table's menu (PauseMenu). Without a table open it's TableScreen's practice table.

## What the battle button says it does, by state.
const FIGHT_TIPS := {
	"start": "Set up a fight: the party, monsters from the compendium or the map's tokens, then roll initiative.",
	"back": "The fight is on: back to the initiative order and the turn panel.",
	"join": "A fight has started: see the initiative order, your turn and your attacks.",
}

var online := false
var frame: TableFrame
var fight_button: Button
var scene_button: Button
var turns_button: Button
var sheet_button: Button
var world_button: Button
var turns_drawer: PanelContainer
var turns_box: VBoxContainer
var break_label: Label
var fight_running := false

var _leaving := false
var _played := false  # the lobby has been past "lobby" while this table was open
var _turns_open := false
var _built_turns_for := ""  # the actor the drawer was built for
var _quick_count := 0  # buttons this screen added to the frame's quick row (they go first)
var _glowing := false


func _init() -> void:
	super()
	frame = tool_holder as TableFrame
	_build_actions()
	_build_turns_drawer()
	if frame != null:
		turns_button = _quick("Turns", "Turn plans and roll requests: what everyone means to do next.", toggle_turns)
		sheet_button = _quick("Sheet", "Your hero's character sheet.", open_my_sheet)
		world_button = _quick("World", "The world map: where the party is and where it's going.", func() -> void: Bus.go(&"overland"))
		break_label = label("", &"Caption")
		break_label.add_theme_color_override(&"font_color", UiTokens.WARNING)
		break_label.visible = false
		frame.presence.get_parent().add_child(break_label)


func on_enter() -> void:
	super()
	online = Net.seat != null and Net.is_at_table() and not practice
	var dm := link != null and link.is_dm
	scene_button.visible = online and dm
	if sheet_button != null:
		sheet_button.visible = online and not dm
	if world_button != null:
		world_button.visible = online
	if turns_button != null:
		turns_button.visible = online
	_build_turns()
	set_turns_open(online and not dm)  # players plan in it; the DM opens it when they need it
	_refresh_fight()
	if online:
		_on_lobby(Net.seat.lobby)


func on_resume() -> void:
	_refresh_fight()
	if online and Net.seat != null:
		_on_lobby(Net.seat.lobby)  # the DM may have called everyone back while a sheet was open


## Esc: TableScreen's (deselect, else the table's menu). While following the DM back to the lobby the
## router's back() must close the table, not open the menu.
func handle_back() -> bool:
	if _leaving:
		return false
	return super()


## The battle screen's link for this seat: the table's state (this seat's copy, as projected for it),
## Store's request and undo, who's looking, and for the DM on the host PC the table's shared dice
## (HostSession.dice: one DiceHost per table, so every roll has a fairness receipt).
static func combat_link() -> CombatLink:
	var seat := Store.seat
	var role := String(seat.lobby_role)
	var runs_it := role in ["dm", "co_dm"]
	var viewer := {"id": seat.actor, "role": role if runs_it else "player"}
	var send := func(type: StringName, payload: Dictionary) -> Result: return Store.request(type, payload)
	# The host's dice are the DM's; a player (even a test player on the host PC) gets none.
	var dice: CombatDice = CombatDice.new(Net.host.dice) if Net.host != null and runs_it else null
	return CombatLink.new(seat.store, send, viewer, dice, func() -> Result: return Store.undo())


## Opens the battle screen over the table.
func open_fight() -> void:
	if Store.seat == null or practice:
		Bus.toast("Fights need a hosted table: host one from the main menu.", Bus.INFO)
		return
	Bus.go(&"combat", {"link": combat_link()})


## The player's own hero's sheet.
func open_my_sheet() -> void:
	var lobby: Dictionary = Net.seat.lobby if Net.seat != null else {}
	var seat := String((lobby.get("you", {}) as Dictionary).get("seat", ""))
	var hero: Dictionary = (lobby.get("heroes", {}) as Dictionary).get(seat, {})
	var chr := String(hero.get("character_id", ""))
	if chr.is_empty():
		Bus.toast("You haven't got a hero yet: the DM can give you one in the lobby.", Bus.INFO)
		return
	Bus.go(&"sheet", {"id": chr, "back_label": "Table"})


func toggle_turns() -> void:
	set_turns_open(not _turns_open)


## Shows or hides the turns drawer. For the DM it takes the table tools' place on the left.
func set_turns_open(open: bool) -> void:
	_turns_open = open and online
	turns_drawer.visible = _turns_open
	if turns_button != null:
		turns_button.text = "Hide turns" if _turns_open else "Turns"
	_refresh_dm_panel()


func _refresh_dm_panel() -> void:
	super()
	if _turns_open and dm_panel.visible:
		dm_panel.visible = false


func _on_state_changed(path: String) -> void:
	super(path)
	_refresh_fight()


func _on_lobby(lobby_view: Dictionary) -> void:
	super(lobby_view)
	var phase := String(lobby_view.get("phase", ""))
	scene_button.text = "Reveal the scene" if phase == "prep" else "Set the scene"
	scene_button.tooltip_text = ("Players see the table again." if phase == "prep"
		else "Hide the table from players while you build the next area. They can still talk and check their sheets.")
	if break_label != null:
		break_label.visible = phase == "break"
		if phase == "break":
			var left_min := maxi(0, ceili((int(lobby_view.get("break_until_ms", 0)) - Time.get_unix_time_from_system() * 1000.0) / 60000.0))
			break_label.text = "Break · back in %d min" % left_min
	if Net.seat != null and String(Net.seat.actor) != _built_turns_for:
		_build_turns()
	if phase != "lobby" and not phase.is_empty():
		_played = true
	# The DM called everyone back to the lobby: go with them (once the session has started here, so
	# opening the table before the start doesn't bounce straight back; only when this screen is showing).
	if phase == "lobby" and _played and online and not _leaving and is_visible_in_tree():
		_leaving = true
		Bus.back()


## A fight starting or ending changes the battle button; players hear about it.
func _refresh_fight() -> void:
	var st: Dictionary = Store.seat.store.state if Store.seat != null and online else {}
	var running := bool((st.get("combat", {}) as Dictionary).get("active", false))
	var dm := link != null and link.is_dm
	if running and not fight_running and not dm and frame != null and is_inside_tree():
		frame.notify("A fight has started! Join the fight to see the initiative order.", &"warning")
	fight_running = running
	fight_button.visible = online and (dm or running)
	if dm:
		fight_button.text = "Back to the fight" if running else "Start a fight"
		fight_button.tooltip_text = String(FIGHT_TIPS["back" if running else "start"])
	else:
		fight_button.text = "Join the fight"
		fight_button.tooltip_text = String(FIGHT_TIPS["join"])
	var glow := running and not dm and fight_button.is_inside_tree()
	if glow != _glowing:  # only on a change, so state updates don't restart the breath
		_glowing = glow
		UiMotion.breathe(fight_button, glow)


func _toggle_scene() -> void:
	if Net.seat == null:
		return
	if String(Net.seat.lobby.get("phase", "")) == "prep":
		Net.seat.lobby_request("reveal_scene")
		return
	var m := Modal.new()
	m.name = "SetScene"
	m.set_title("Set the scene")
	m.set_message("Players see a waiting message instead of the table until you press Reveal. They can still talk, read their sheets and sort their inventory.")
	var note := LineEdit.new()
	note.placeholder_text = "Optional note for the players, e.g. \"Two minutes: building the harbour\""
	note.max_length = 140
	note.tooltip_text = "Shown to players under \"The DM is setting the scene…\"."
	m.body.add_child(note)
	var go := m.add_button("Hide the table", true, &"PrimaryButton", true)
	m.add_button("Cancel", false)
	go.pressed.connect(func() -> void: Net.seat.lobby_request("set_scene", {"note": note.text}))
	m.open()


# ------------------------------------------------------------------------------------------------ building

## The battle button (and the DM's scene button) in the bottom-right corner, clear of the map's panels.
func _build_actions() -> void:
	var corner := VBoxContainer.new()
	corner.name = "Actions"
	corner.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	corner.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	corner.grow_vertical = Control.GROW_DIRECTION_BEGIN
	corner.offset_right = -UiTokens.SPACE_4
	corner.offset_bottom = -UiTokens.SPACE_4
	corner.alignment = BoxContainer.ALIGNMENT_END
	corner.add_theme_constant_override(&"separation", UiTokens.SPACE_2)
	corner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(corner)
	scene_button = button("Set the scene", &"", _toggle_scene)
	scene_button.name = "SetScene"
	scene_button.visible = false
	corner.add_child(scene_button)
	fight_button = button("Start a fight", &"PrimaryButton", open_fight)
	fight_button.name = "Fight"
	fight_button.custom_minimum_size = Vector2(220, 52)
	fight_button.visible = false
	corner.add_child(fight_button)


func _build_turns_drawer() -> void:
	turns_drawer = PanelContainer.new()
	turns_drawer.name = "Turns"
	turns_drawer.theme_type_variation = &"HudTray"
	turns_drawer.set_anchors_and_offsets_preset(Control.PRESET_LEFT_WIDE)
	turns_drawer.offset_left = UiTokens.SPACE_4
	turns_drawer.offset_top = 84
	turns_drawer.offset_bottom = -UiTokens.SPACE_4
	turns_drawer.custom_minimum_size.x = 420
	turns_drawer.visible = false
	hud.add_child(turns_drawer)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	turns_drawer.add_child(scroll)
	turns_box = VBoxContainer.new()
	turns_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	turns_box.add_theme_constant_override(&"separation", UiTokens.SPACE_3)
	scroll.add_child(turns_box)


## The turn widgets for this seat (rebuilt if the seat changes, e.g. after a reconnect).
func _build_turns() -> void:
	for old: Node in turns_box.get_children():
		turns_box.remove_child(old)
		old.queue_free()
	_built_turns_for = ""
	if Net.seat == null or not online:
		return
	_built_turns_for = String(Net.seat.actor)
	if Net.seat.is_dm():
		turns_box.add_child(TurnQueue.new(Net.seat))
		turns_box.add_child(HSeparator.new())
		turns_box.add_child(TurnPlanner.new(Net.seat, "Play a hero"))  # AFK, absent, or just helping out
	else:
		turns_box.add_child(TurnPlanner.new(Net.seat))


## A button in the frame's quick row, before the frame's own.
func _quick(text: String, tip: String, action: Callable) -> Button:
	var b := button(text, &"FlatButton", action)
	b.name = text.replace(" ", "")
	b.tooltip_text = tip
	b.visible = false
	frame.quick.add_child(b)
	frame.quick.move_child(b, _quick_count)  # in the order added, before the frame's own buttons
	_quick_count += 1
	return b
