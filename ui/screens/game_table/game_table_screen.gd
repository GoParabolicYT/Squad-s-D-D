class_name GameTableScreen
extends TableScreen
## The game table (route "table"): where the DM and the players sit once the session starts. The 3D board
## (TableScreen: maps, tokens, tools, the DM's scene builder, the table frame) with what a session needs
## around it:
## - the battle: the DM's "Start a fight" (or "Back to the fight" while one runs); players get "Join the
##   fight" as soon as one starts. Both dock the battle beside the live board (see below);
## - turns in a drawer on the left: the DM's TurnQueue (declarations, "Ask for a roll…") and a planner for
##   playing a hero; a player's TurnPlanner (open by default for players). For the DM the drawer takes the
##   place of the table tools while it's open;
## - quick buttons in the frame: Turns, the player's own Sheet, the World map (beside the frame's Journal,
##   Handouts or Command Center, Compendium and Menu);
## - the chat, docked under the turns (whispers stay private: the replica only holds what this seat may see);
## - a player's own hero at the bottom (PlayerHud: HP, AC, conditions, their turn and what's left of it);
## - the DM's quick panel top right (DmTracker: the initiative order in a fight, else the party's vitals; a
##   row selects that token);
## - the game log under it, for everyone (GameLog: what everyone is doing, from the events this seat may see,
##   the fight's lines, chat and every roll; filters; folded it counts what's new);
## - the battle docked on the right (CombatDock in `combat_dock`, a 480 px column clear of the fight button;
##   the board stays live: picked tokens become targets) with "Battle screen" for the whole thing at once;
## - the 3D dice tray (DiceTrayOverlay in `dice_tray_slot`, bottom centre over the HUD, under the panels),
##   and above it `roll_cards_slot` for the dice helper's cards and banners about other players' rolls (a
##   column that stacks upward from the tray's top edge; add cards as children);
## - a hero's sheet in a drawer on the right (SheetPanel in `sheet_drawer`, once that widget exists; until
##   then the full sheet screen). Players open their own, the DM any hero from the tracker;
## - room for the cinematic letterbox: the bottom docks keep `letterbox` (a share of the height) clear,
##   following the board's CinematicView as its bars ease in, switch off or change with the window;
## - in a fight, the monster AI's planned move drawn on the board while the battle dock previews it;
## - the DM's Set / Reveal the scene; a break banner; and everyone back to the lobby when the DM says so.
## Esc opens the table's menu (PauseMenu). Without a table open it's TableScreen's practice table.

## The battle dock's column, the sheet drawer's and the dice tray's size (px at 1080p).
const DOCK_WIDTH := 480
const LEFT_COLUMN_TOP := 84.0  ## where the turns and chat column starts (px from the top)
const SHEET_WIDTH := 460
const TRAY_SIZE := Vector2(560, 300)
## The roll cards' column above the tray (px at 1080p): as wide as the tray, cards stacked from the bottom.
const CARDS_HEIGHT := 220
## Other streams' widgets, loaded by path so this screen still compiles while they're being written.
const SHEET_PANEL := "res://ui/widgets/sheet_panel.gd"
const DICE_TRAY := "res://game/dice/dice_tray_overlay.gd"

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
## The DM's "Music & SFX" button and its window: the DJ station (mood fader) and the sound effects panel.
var sound_button: Button
var sound_window: Window
var turns_drawer: PanelContainer
var turns_box: VBoxContainer
var left_column: VBoxContainer
var chat_dock: PanelContainer
var chat_toggle: Button
var chat_box: VBoxContainer
var chat_panel: ChatPanel
var player_hud: PlayerHud
var dm_tracker: DmTracker
var game_log: GameLog
## A player's Raise hand / Step away / X-card (left, over the turns and chat).
var seat_tools: SeatTools
## The DM's door and join code (top right, over the tracker), in its tray.
var door: DoorPanel
var door_tray: PanelContainer
## Slots for other streams (see the top).
var combat_dock: Control
var dice_tray_slot: Control
var roll_cards_slot: VBoxContainer
## The dice stream's live roll cards, in roll_cards_slot.
var roll_cards: DiceRollCards
## The dice stream's roll-request cards ("The DM asks for…", Roll), also in roll_cards_slot.
var roll_requests: Control
var sheet_drawer: Control
var combat_dock_node: CombatDock
var dice_tray: Control
var sheet_panel: Control
var big_view_button: Button
var actions_corner: VBoxContainer
## The share of the height a cinematic letterbox bar takes at the bottom (and top): the bottom docks sit
## just above it. Kept by the board's CinematicView (bands_changed); 0 with no bars.
var letterbox := 0.0
var break_label: Label
var fight_running := false
## "Your turn, <hero>!" on the table itself (ux audit P0 4), and what watches for it (players only). With the
## battle docked, the battle's own banner and sound do it instead, so it's never twice.
var turn_banner: YourTurnBanner
var turn_watch: CombatPresenter

var _leaving := false
var _played := false  # the lobby has been past "lobby" while this table was open
var _turns_open := false
var _built_turns_for := ""  # the actor the drawer was built for
var _quick_count := 0  # buttons this screen added to the frame's quick row (they go first)
var _glowing := false
var _chat_open := false
var _chat_seen := 0  # chat lines there were when the dock was last open
var _docks_queued := false
var _pending_turns := 0  # the DM's turn plans waiting (the Turns button's count)
var _ai_path_shown := false  # the board shows the battle's AI preview (so only that path is cleared)


func _init() -> void:
	super()
	frame = tool_holder as TableFrame
	_build_actions()
	_build_left_column()
	_build_docks()
	# TableScreen draws the board in a CinematicView: the docks follow its bars as they ease in or change.
	var cine := find_child("CinematicView", false, false) as CinematicView
	if cine != null:
		cine.bands_changed.connect(_on_bands)
		letterbox = cine.fraction()
	if frame != null:
		turns_button = _quick("Turns", "Turn plans and roll requests: what everyone means to do next.", toggle_turns)
		turns_button.name = "TurnsButton"  # "Turns" is the drawer (Help's tour points there): names stay unique
		sheet_button = _quick("Sheet", "Your hero's character sheet.", open_my_sheet)
		world_button = _quick("World", "The world map: where the party is and where it's going.", func() -> void: Bus.go(&"overland"))
		sound_button = _quick("Music & SFX", "The DJ station (calm to battle music) and sound effects: everyone at the table hears them.", toggle_sound)
		sound_button.name = "MusicSfxButton"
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
	if sound_button != null:
		sound_button.visible = dm
	if turns_button != null:
		turns_button.visible = online
	seat_tools.visible = online and not dm
	door_tray.visible = online and dm
	_build_turns()
	set_turns_open(online and not dm)  # players plan in it; the DM opens it when they need it
	_build_chat()
	set_chat_open(online and not dm)  # the DM has the table tools on the left; the chat opens with a click
	_attach_dice_tray()
	_watch_turns(online and not dm)
	_refresh_fight()
	_queue_docks()
	if online:
		_on_lobby(Net.seat.lobby)
		Net.seat.turns_changed.connect(_on_turns)
		_on_turns(Net.seat.turns)
	_start_log()


func on_exit() -> void:
	if Net.seat != null and Net.seat.turns_changed.is_connected(_on_turns):
		Net.seat.turns_changed.disconnect(_on_turns)
	if Store.seat != null and Store.seat.store.events_applied.is_connected(game_log.add_events):
		Store.seat.store.events_applied.disconnect(game_log.add_events)
	super()


## The game log follows this seat's events from here on, starting with the recent history it already has.
func _start_log() -> void:
	game_log.visible = online and Store.seat != null
	if not game_log.visible:
		return
	var st := Store.seat.store
	game_log.bind(st.registry, link != null and link.is_dm)
	game_log.set_people(Net.seat.lobby.get("people", []) as Array)
	var recent: Array[GameEvent] = []
	for e: GameEvent in st.history.slice(maxi(0, st.history.size() - 80)):
		recent.append(e)
	game_log.add_events(recent)
	game_log.add_rolls(Net.seat.turns.get("rolls", []) as Array)
	if not st.events_applied.is_connected(game_log.add_events):
		st.events_applied.connect(game_log.add_events)


## The seat's turn view changed: a player's reaction prompts go to the HUD; the DM's Turns button counts
## the plans waiting for them.
func _on_turns(view: Dictionary) -> void:
	if link != null and not link.is_dm:
		player_hud.show_reactions(view)
	elif link != null:
		var waiting := 0
		for d: Variant in view.get("declarations", []):
			if d is Dictionary and String((d as Dictionary).get("status", "")) == "pending":
				waiting += 1
		if waiting != _pending_turns:
			_pending_turns = waiting
			_show_turns_title()
	if game_log.visible:
		game_log.add_rolls(view.get("rolls", []) as Array)


## "Use it" / "Skip" on the HUD.
func _on_reaction_chosen(id: String, choice: StringName) -> void:
	if Net.seat == null:
		return
	var r := Net.seat.turn_request("react", {"id": id, "choice": String(choice)})
	if not r.ok:
		Bus.toast(r.message, Bus.WARNING)


func on_resume() -> void:
	_refresh_fight()
	_queue_docks()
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
	if dice != null:
		# The DM's fight rolls join the table's recent rolls, so everyone's dice tray and log show them
		# (hidden ones only say the DM rolled).
		dice.rolled.connect(Net.note_combat_roll)
	return CombatLink.new(seat.store, send, viewer, dice, func() -> Result: return Store.undo())


## Shows the battle docked beside the board, and never hides it: what a prompt's "Answer" calls, so a
## second press (or a panel already open) leaves it open.
func show_fight() -> void:
	if fight_docked():
		return
	if combat_dock_node != null and is_instance_valid(combat_dock_node):
		combat_dock_node.visible = true
		_queue_docks()
		return
	open_fight()


## The fight button: opens the battle docked beside the live board, or shows and hides it once docked.
func open_fight() -> void:
	if Store.seat == null or practice:
		Bus.toast("Fights need a hosted table: host one from the main menu.", Bus.INFO)
		return
	if combat_dock_node != null and is_instance_valid(combat_dock_node):
		combat_dock_node.visible = not combat_dock_node.visible
		_queue_docks()
		return
	var l := combat_link()
	l.map_id = view.map_id
	combat_dock_node = CombatDock.new(l, {"fill": true})
	combat_dock.add_child(combat_dock_node)
	view.selection_changed.connect(combat_dock_node.on_board_selection)
	combat_dock_node.focus_requested.connect(view.focus_token)
	combat_dock_node.ai_preview.connect(_show_ai_preview)
	combat_dock_node.closed.connect(func() -> void:
		combat_dock_node.visible = false
		_show_ai_preview({})
		_queue_docks())
	combat_dock_node.visibility_changed.connect(_queue_docks)
	_queue_docks()


## The battle's monster AI previews a move (D2-AI-01): its path on this board, labelled, or cleared when
## the preview ends, is for another map, or the dock closes. Only a path this drew is cleared, so a
## move someone is dragging stays.
func _show_ai_preview(pv: Dictionary) -> void:
	if view == null or view.overlay == null:
		return
	if pv.is_empty() or String(pv.get("map", "")) != view.map_id:
		if _ai_path_shown:
			view.overlay.clear_path()
			_ai_path_shown = false
		return
	var cells: Array[Vector2] = []
	for c: Variant in pv.get("cells", []):
		if c is Array and (c as Array).size() >= 2:
			cells.append(Vector2(float((c as Array)[0]), float((c as Array)[1])))
	var none: Array[Vector2] = []
	view.overlay.show_path(cells, none, String(pv.get("label", "")), true, view.mpc)
	_ai_path_shown = true


## A roll card is shown: its outcome over the roller's token on the board, for everyone at the table (phase 12,
## vfx's play_roll_outcome). Silent: the dice tray plays the stings. A roller with no token here shows nothing.
func _on_roll_shown(entry: Dictionary, outcome: StringName, origin: String) -> void:
	if view == null or view.vfx == null or not is_instance_valid(view.vfx):
		return
	view.vfx.play_roll_outcome(outcome, str(entry.get("roller_id", "")),
		{"roll_type": origin, "label": str(entry.get("label", "")), "total": int(entry.get("total", 0))})


## A player's turn starts while they're on the table: the banner across the top and the "turn.yours" sound,
## as the battle shows them (ux audit P0 4). A CombatPresenter watches this seat's copy of the state; only
## its turn cue is played here (the battle's own presenter plays the fight's other sounds and music).
func _watch_turns(on: bool) -> void:
	if not on or Store.seat == null:
		if turn_watch != null:
			turn_watch.queue_free()
			turn_watch = null
		return
	if turn_banner == null:
		turn_banner = YourTurnBanner.new()
		turn_banner.name = "YourTurn"
		hud.add_child(turn_banner)
	if turn_watch == null:
		turn_watch = CombatPresenter.new()
		turn_watch.name = "TurnWatch"
		turn_watch.play_cue = func(what: String) -> void:
			if what == "turn.yours" and not fight_docked():
				_play_cue(what)
		add_child(turn_watch)
		turn_watch.your_turn.connect(_on_your_turn)
	turn_watch.bind(Store.seat.store, {"id": Store.seat.actor, "role": "player"})


func _on_your_turn(combatant_id: String) -> void:
	if fight_docked() or not is_visible_in_tree() or Store.seat == null:
		return  # the docked battle shows its own banner; the battle screen, when open, does too
	turn_banner.show_turn(CombatState.name_of(Store.seat.store.state, combatant_id))


func _play_cue(what: String) -> void:
	var audio := get_node_or_null("/root/Audio")
	if audio == null or not audio.has_method("play") or not audio.has_method("resolve"):
		return
	var ids: Variant = audio.call("resolve", what)
	if ids is PackedStringArray and not (ids as PackedStringArray).is_empty():
		audio.call("play", what)


## The board's letterbox bars changed (switched, resized, easing in): the bottom docks follow.
func _on_bands(fraction: float) -> void:
	letterbox = fraction
	_fit_bands()


## The whole battle on one screen (the board waits underneath); Back returns here.
func open_battle_screen() -> void:
	if Store.seat == null or practice:
		return
	var l := combat_link()
	l.map_id = view.map_id
	Bus.go(&"combat", {"link": l})


func fight_docked() -> bool:
	return combat_dock_node != null and is_instance_valid(combat_dock_node) and combat_dock_node.visible


## The player's own hero's sheet.
func open_my_sheet() -> void:
	var chr := my_character_id()
	if chr.is_empty():
		Bus.toast("You haven't got a hero yet: the DM can give you one in the lobby.", Bus.INFO)
		return
	open_sheet(chr)


## A hero's sheet in the drawer on the right (SheetPanel), or the full sheet screen until that exists.
## Pressing it again for the hero already shown closes the drawer.
func open_sheet(chr: String) -> void:
	if chr.is_empty():
		return
	if not ResourceLoader.exists(SHEET_PANEL):
		Bus.go(&"sheet", {"id": chr, "back_label": "Table"})
		return
	if sheet_panel != null and is_instance_valid(sheet_panel):
		if sheet_drawer.visible and String(sheet_panel.get_meta(&"_chr", "")) == chr:
			close_sheet()
			return
		sheet_panel.call(&"set_character", chr)
	else:
		sheet_panel = (load(SHEET_PANEL) as GDScript).new() as Control
		sheet_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		sheet_panel.call(&"setup", HeroLinks.current(), chr)
		sheet_drawer.add_child(sheet_panel)
		if sheet_panel.has_signal(&"closed"):
			sheet_panel.connect(&"closed", func() -> void: sheet_drawer.visible = false)
	sheet_panel.set_meta(&"_chr", chr)
	sheet_panel.visible = true
	sheet_drawer.visible = true


func close_sheet() -> void:
	sheet_drawer.visible = false


## The character id of this seat's hero ("" when it hasn't got one).
func my_character_id() -> String:
	var lobby: Dictionary = Net.seat.lobby if Net.seat != null else {}
	var seat := String((lobby.get("you", {}) as Dictionary).get("seat", ""))
	var hero: Dictionary = (lobby.get("heroes", {}) as Dictionary).get(seat, {})
	return String(hero.get("character_id", ""))


func toggle_turns() -> void:
	set_turns_open(not _turns_open)


## Shows or hides the turns drawer. For the DM it takes the table tools' place on the left.
func set_turns_open(open: bool) -> void:
	_turns_open = open and online
	turns_drawer.visible = _turns_open
	_show_turns_title()
	_refresh_dm_panel()


## "Turns", "Turns (2)" while plans wait for the DM (ux audit P0 8), or "Hide turns" while it's open.
func _show_turns_title() -> void:
	if turns_button == null:
		return
	if _turns_open:
		turns_button.text = "Hide turns"
	else:
		turns_button.text = ("Turns (%d)" % _pending_turns) if _pending_turns > 0 else "Turns"
	turns_button.tooltip_text = ("%d turn plan(s) waiting for you. " % _pending_turns if _pending_turns > 0 else "") + "Turn plans and roll requests: what everyone means to do next."


## The DM's Table panel stays while the turns are open (ux audit P0 8): the turns and chat column moves over
## to sit beside it instead of hiding it.
func _refresh_dm_panel() -> void:
	super()
	if left_column == null:
		return  # TableScreen's _init asks before this screen has built its column
	var beside := dm_panel.visible
	var w := maxf(dm_panel.size.x, dm_panel.get_combined_minimum_size().x)
	left_column.offset_left = (UiTokens.SPACE_4 + w + UiTokens.SPACE_2) if beside else float(UiTokens.SPACE_4)
	# Tucked away, the Table panel leaves a small tab at the top left: the column starts below it.
	var tab_bottom := 0.0
	if dm_tab != null and dm_tab.visible:
		tab_bottom = dm_panel_top() + dm_tab.get_combined_minimum_size().y + UiTokens.SPACE_2
	left_column.offset_top = maxf(LEFT_COLUMN_TOP, tab_bottom)


func _on_state_changed(path: String) -> void:
	super(path)
	_refresh_fight()
	if path.begins_with(ChatModule.ROOT) or path.is_empty():
		_show_chat_title()
	_queue_docks()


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
	game_log.set_people(lobby_view.get("people", []) as Array)
	seat_tools.show_you(lobby_view.get("you", {}) as Dictionary)
	if door_tray.visible:
		var before := door.waiting_names.duplicate()
		door.show_view(lobby_view)
		for who: String in door.waiting_names:
			if not before.has(who) and frame != null:
				frame.notify("%s is at the door: let them in from the top right." % who)
	_queue_docks()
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


## The Quick room's "Hide the table and build here": the same Set the scene, without its dialog.
func set_scene_for_quick_room(note: String) -> void:
	if Net.seat != null and String(Net.seat.lobby.get("phase", "")) != "prep":
		Net.seat.lobby_request("set_scene", {"note": note})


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
	actions_corner = corner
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
	scene_button.tooltip_text = "Hide the table from players while you build it; press again to reveal it."
	scene_button.visible = false
	corner.add_child(scene_button)
	big_view_button = button("Battle screen", &"", open_battle_screen)
	big_view_button.name = "BigView"
	big_view_button.tooltip_text = "The whole fight on one screen: the order, the turn panel, the log. Back returns to the table."
	big_view_button.visible = false
	corner.add_child(big_view_button)
	fight_button = button("Start a fight", &"PrimaryButton", open_fight)
	fight_button.name = "Fight"
	fight_button.custom_minimum_size = Vector2(220, 52)
	fight_button.visible = false
	corner.add_child(fight_button)


## The left column: the turns drawer (filling what's free) over the chat dock, both clear of the frame's bar.
func _build_left_column() -> void:
	left_column = VBoxContainer.new()
	left_column.name = "LeftColumn"
	left_column.set_anchors_and_offsets_preset(Control.PRESET_LEFT_WIDE)
	left_column.offset_left = UiTokens.SPACE_4
	left_column.offset_top = LEFT_COLUMN_TOP
	left_column.offset_bottom = -UiTokens.SPACE_4
	left_column.custom_minimum_size.x = 420
	left_column.alignment = BoxContainer.ALIGNMENT_END
	left_column.add_theme_constant_override(&"separation", UiTokens.SPACE_2)
	left_column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(left_column)

	# A player's Raise hand, Step away and X-card, as in the lobby (ux audit P0 9): over the turns and chat.
	seat_tools = SeatTools.new()
	seat_tools.visible = false
	left_column.add_child(seat_tools)

	turns_drawer = PanelContainer.new()
	turns_drawer.name = "Turns"
	turns_drawer.theme_type_variation = &"HudTray"
	turns_drawer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	turns_drawer.visible = false
	left_column.add_child(turns_drawer)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	turns_drawer.add_child(scroll)
	turns_box = VBoxContainer.new()
	turns_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	turns_box.add_theme_constant_override(&"separation", UiTokens.SPACE_3)
	scroll.add_child(turns_box)

	chat_dock = PanelContainer.new()
	chat_dock.name = "ChatDock"
	chat_dock.theme_type_variation = &"HudTray"
	chat_dock.visible = false
	left_column.add_child(chat_dock)
	var col := VBoxContainer.new()
	col.add_theme_constant_override(&"separation", UiTokens.SPACE_1)
	chat_dock.add_child(col)
	chat_toggle = button("Chat", &"FlatButton", toggle_chat)
	chat_toggle.name = "ChatToggle"
	chat_toggle.alignment = HORIZONTAL_ALIGNMENT_LEFT
	chat_toggle.tooltip_text = "The table's chat: say something, whisper (/w name), roll (/r 1d20+5). Click to hide or show it."
	col.add_child(chat_toggle)
	chat_box = VBoxContainer.new()
	chat_box.name = "ChatBox"
	chat_box.custom_minimum_size.y = 260
	chat_box.visible = false
	col.add_child(chat_box)


## The player's HUD, the DM's tracker, and the two slots other streams fill.
func _build_docks() -> void:
	dice_tray_slot = Control.new()
	dice_tray_slot.name = "DiceTraySlot"
	dice_tray_slot.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	dice_tray_slot.offset_left = -TRAY_SIZE.x / 2.0
	dice_tray_slot.offset_right = TRAY_SIZE.x / 2.0
	dice_tray_slot.custom_minimum_size = Vector2(360, 200)
	dice_tray_slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(dice_tray_slot)
	hud.move_child(dice_tray_slot, 0)  # under the table's panels
	roll_cards_slot = VBoxContainer.new()
	roll_cards_slot.name = "RollCardsSlot"
	roll_cards_slot.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	roll_cards_slot.offset_left = -TRAY_SIZE.x / 2.0
	roll_cards_slot.offset_right = TRAY_SIZE.x / 2.0
	roll_cards_slot.alignment = BoxContainer.ALIGNMENT_END  # newest at the bottom, nearest the tray
	roll_cards_slot.add_theme_constant_override(&"separation", UiTokens.SPACE_1)
	roll_cards_slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(roll_cards_slot)
	hud.move_child(roll_cards_slot, 1)  # with the tray, under the table's panels
	# Live roll cards for every seat (dice): only what this seat may see; they follow /root/Net and free with
	# the slot.
	roll_cards = DiceRollCards.attach(roll_cards_slot)
	roll_cards.roll_shown.connect(_on_roll_shown)
	# dice: the DM's roll requests for this seat (D2-SYS), a card with a big Roll button per open call; it sends
	# call_roll like the Turns panel does, and the host takes only the first roll for a call (TurnDesk.answer_call).
	roll_requests = DiceRequestCard.attach_requests(roll_cards_slot)

	player_hud = PlayerHud.new()
	player_hud.answer_requested.connect(show_fight)  # "Answer" never closes the fight it means to show
	player_hud.reaction_chosen.connect(_on_reaction_chosen)
	player_hud.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	player_hud.grow_horizontal = Control.GROW_DIRECTION_BOTH
	player_hud.grow_vertical = Control.GROW_DIRECTION_BEGIN
	player_hud.offset_bottom = -UiTokens.SPACE_4
	hud.add_child(player_hud)

	dm_tracker = DmTracker.new()
	dm_tracker.visible = false
	dm_tracker.row_pressed.connect(_on_tracker_row)
	dm_tracker.sheet_requested.connect(open_sheet)  # the DM opens any hero's sheet
	game_log = GameLog.new()
	game_log.visible = false
	# The DM's door during play (ux audit P0 10): latecomers let in or turned away, the join code copied.
	door_tray = PanelContainer.new()
	door_tray.name = "DoorTray"
	door_tray.theme_type_variation = &"HudTray"
	door_tray.custom_minimum_size.x = 300
	door_tray.visible = false
	door = DoorPanel.new()
	door_tray.add_child(door)
	if frame != null:
		frame.side_slot.add_child(door_tray)
		frame.side_slot.add_child(dm_tracker)
		frame.side_slot.add_child(game_log)
	else:
		var corner := VBoxContainer.new()
		corner.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
		corner.grow_horizontal = Control.GROW_DIRECTION_BEGIN
		corner.offset_top = 84
		corner.offset_right = -UiTokens.SPACE_4
		corner.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hud.add_child(corner)
		corner.add_child(door_tray)
		corner.add_child(dm_tracker)
		corner.add_child(game_log)

	combat_dock = _right_column("CombatDockSlot", DOCK_WIDTH)
	sheet_drawer = _right_column("SheetDrawer", SHEET_WIDTH)
	sheet_drawer.visible = false
	sheet_drawer.mouse_filter = Control.MOUSE_FILTER_PASS
	hud.resized.connect(_fit_bands)
	_fit_bands()


## A column on the right, clear of the frame's bar, over the table's panels (its height is set by _fit_bands).
func _right_column(column_name: String, width: int) -> Control:
	var c := Control.new()
	c.name = column_name
	c.set_anchors_preset(Control.PRESET_RIGHT_WIDE)
	c.offset_left = -width - UiTokens.SPACE_4
	c.offset_right = -UiTokens.SPACE_4
	c.offset_top = 84
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(c)
	return c


## Keeps the bottom docks just above a cinematic letterbox band (`letterbox` of the height), and the tray
## and the battle column clear of the HUD and the action buttons.
func _fit_bands() -> void:
	var band := roundf(hud.size.y * letterbox)
	var foot := band + UiTokens.SPACE_2
	player_hud.offset_bottom = -foot
	actions_corner.offset_bottom = -foot
	left_column.offset_bottom = -foot
	sheet_drawer.offset_bottom = -foot
	combat_dock.offset_bottom = -(foot + 132)  # the fight and scene buttons stay clickable under it
	dice_tray_slot.offset_bottom = -(foot + 128)  # over the HUD
	dice_tray_slot.offset_top = dice_tray_slot.offset_bottom - TRAY_SIZE.y
	roll_cards_slot.offset_bottom = dice_tray_slot.offset_top - UiTokens.SPACE_1
	roll_cards_slot.offset_top = roll_cards_slot.offset_bottom - CARDS_HEIGHT
	toast.offset_bottom = -(foot + 180)
	toast.offset_top = toast.offset_bottom - 36


func _attach_dice_tray() -> void:
	if dice_tray != null or not online or not ResourceLoader.exists(DICE_TRAY):
		return
	var script := load(DICE_TRAY) as GDScript
	if script == null or not script.can_instantiate():
		return
	dice_tray = script.call(&"attach", dice_tray_slot) as Control


func _build_chat() -> void:
	if chat_panel != null or not online or Net.seat == null:
		chat_dock.visible = online and chat_panel != null
		return
	chat_panel = ChatPanel.new(Net.seat)
	chat_box.add_child(chat_panel)
	chat_dock.visible = true


func toggle_chat() -> void:
	set_chat_open(not _chat_open)


## Opens or folds the chat dock. Folded, its title counts the lines that arrived since.
func set_chat_open(open: bool) -> void:
	_chat_open = open and chat_panel != null
	chat_box.visible = _chat_open
	if _chat_open:
		_chat_seen = _chat_count()
		chat_panel.jump_to_end()
	_show_chat_title()


func _chat_count() -> int:
	if Store.seat == null:
		return 0
	var lines: Variant = (Store.seat.store.state.get(ChatModule.ROOT, {}) as Dictionary).get("log", [])
	return (lines as Array).size() if lines is Array else 0


func _show_chat_title() -> void:
	if chat_toggle == null:
		return
	if _chat_open:
		_chat_seen = _chat_count()
		chat_toggle.text = "▾ Chat"
		chat_toggle.add_theme_color_override(&"font_color", UiTokens.TEXT)
		return
	var fresh := maxi(0, _chat_count() - _chat_seen)
	chat_toggle.text = "▸ Chat" + (" · %d new" % fresh if fresh > 0 else "")
	chat_toggle.add_theme_color_override(&"font_color", UiTokens.GOLD if fresh > 0 else UiTokens.TEXT)


func _queue_docks() -> void:
	if _docks_queued:
		return
	_docks_queued = true
	_refresh_docks.call_deferred()


## The HUD for a player, the tracker for the DM, from this seat's state and the lobby.
func _refresh_docks() -> void:
	_docks_queued = false
	if not online or Store.seat == null:
		player_hud.visible = false
		dm_tracker.visible = false
		return
	var st := Store.seat.store.state
	var dm := link != null and link.is_dm
	big_view_button.visible = fight_running
	if dm:
		player_hud.visible = false
		dm_tracker.refresh(st, Net.seat.lobby if Net.seat != null else {}, view.map_id)
		if fight_docked():
			dm_tracker.visible = false  # the dock has the order, in the same place
	else:
		dm_tracker.visible = false
		player_hud.show_hero(st, my_character_id())


func _on_tracker_row(map_id: String, token_id: String) -> void:
	if token_id.is_empty():
		Bus.toast("That one has no token on the map.", Bus.INFO)
		return
	if map_id != view.map_id:
		Bus.toast("That token is on another map.", Bus.INFO)
		return
	view.select([token_id] as Array[String])
	view.focus_token(token_id)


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
## Opens or closes the DM's "Music & SFX" window (built once): the DJ station and the sound effects panel. Both
## play through the Audio autoload's soundboard, so at an open table every PC hears them.
func toggle_sound() -> void:
	if sound_window == null:
		sound_window = Window.new()
		sound_window.name = "MusicSfxWindow"
		sound_window.title = "Music & sound effects"
		sound_window.size = Vector2i(620, 680)
		sound_window.min_size = Vector2i(420, 360)
		sound_window.close_requested.connect(func() -> void: sound_window.hide())
		var bg := PanelContainer.new()
		bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		sound_window.add_child(bg)
		var tabs := TabContainer.new()
		bg.add_child(tabs)
		var audio: Node = get_node_or_null(^"/root/Audio")
		var sink := Callable(audio, &"soundboard") if audio != null and audio.has_method(&"soundboard") else Callable()
		var dj := DjStationPanel.new()
		dj.name = "DJ station"
		dj.sink = sink
		tabs.add_child(dj)
		var fx := SoundEffectsPanel.new()
		fx.name = "Sound effects"
		fx.sink = sink
		tabs.add_child(fx)
		var mine := CustomSoundsPanel.new()
		mine.name = "My sounds"
		tabs.add_child(mine)
		dj.setup(null)
		fx.setup(null)
		mine.setup(null)
		add_child(sound_window)
		sound_window.popup_centered()
		return
	if sound_window.visible:
		sound_window.hide()
	else:
		sound_window.popup_centered()


func _quick(text: String, tip: String, action: Callable) -> Button:
	var b := button(text, &"FlatButton", action)
	b.name = text.replace(" ", "")
	b.tooltip_text = tip
	b.visible = false
	frame.quick.add_child(b)
	frame.quick.move_child(b, _quick_count)  # in the order added, before the frame's own buttons
	_quick_count += 1
	return b
