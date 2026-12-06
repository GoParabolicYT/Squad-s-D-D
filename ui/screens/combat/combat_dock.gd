class_name CombatDock
extends CombatScreen
## The battle docked beside the live board (D2-SYS-02): the same fight as the battle screen (setup, the
## initiative order, the turn panel, the DM's damage box, the log), in one column on the right of the table,
## while the 3D board stays live and usable underneath. Nothing pauses; tokens move as usual.
##
##   var dock := CombatDock.new(GameTableScreen.combat_link())    # the table's link (map_id = the board's map)
##   hud.add_child(dock)
##   view.selection_changed.connect(dock.on_board_selection)      # tokens picked on the board become targets
##   dock.focus_requested.connect(view.focus_token)               # a name picked in the order centres its token
##   dock.closed.connect(dock.queue_free)                         # "✕" (the fight goes on; reopen any time)
##
## Board selection: during a fight, the selected tokens' combatants become the targets (the acting creature's
## own token is skipped, so selecting it to move it doesn't target it); before the fight, new monsters' tokens
## go next to the selection.

## The ✕ was pressed. The fight goes on; the table decides whether to hide or free the dock.
signal closed
## A combatant was picked in the order: centre the board on its token.
signal focus_requested(token_id: String)
signal collapsed_changed(is_collapsed: bool)

## Preferred and smallest widths (px at 1080p; the UI scale applies).
const WIDTH := 480
const MIN_WIDTH := 400
## Clear of the table frame's top bar and the bottom-right action buttons.
const TOP := 84
const BOTTOM := 96

var collapsed := false
var collapse_button: Button
var close_button: Button


func _init(combat_link: CombatLink = null, extra: Dictionary = {}) -> void:
	super()
	params = extra.duplicate()
	params["link"] = combat_link
	params["docked"] = true
	name = "CombatDock"
	custom_minimum_size.x = MIN_WIDTH
	mouse_filter = Control.MOUSE_FILTER_IGNORE  # only the panel takes clicks; the board gets the rest
	if bool(extra.get("fill", false)):
		# Inside the table's own dock container: fill it.
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		size_flags_vertical = Control.SIZE_EXPAND_FILL
		return
	set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE)
	offset_left = -WIDTH - UiTokens.SPACE_4
	offset_right = -UiTokens.SPACE_4
	offset_top = TOP
	offset_bottom = -BOTTOM


func _ready() -> void:
	if body == null:
		on_enter()


func on_enter() -> void:
	super()
	collapse_button = CombatUi.button("▾", &"FlatButton", toggle_collapsed, "Fold the battle panel away (the order stays one click away).")
	collapse_button.name = "Collapse"
	bar_row.add_child(collapse_button)
	close_button = CombatUi.button("✕", &"FlatButton", func() -> void: closed.emit(), "Close the battle panel. The fight goes on: reopen it with the fight button.")
	close_button.name = "Close"
	bar_row.add_child(close_button)


func toggle_collapsed() -> void:
	set_collapsed(not collapsed)


## Folds the panel to its header (status and buttons) or opens it again.
func set_collapsed(on: bool) -> void:
	collapsed = on
	if body != null:
		body.visible = not on
	if dock_tools != null:
		dock_tools.visible = not on
	if dock_panel != null:
		dock_panel.anchor_bottom = 0.0 if on else 1.0
		dock_panel.offset_bottom = 0.0
	if collapse_button != null:
		collapse_button.text = "▸" if on else "▾"
	collapsed_changed.emit(on)


## Tokens selected on the board (TableView.selection_changed). In a fight: their combatants become the
## targets (not the one whose turn it is); before one: where new monsters' tokens go.
func on_board_selection(token_ids: Array[String]) -> void:
	if link == null:
		return
	link.board_selection = token_ids.duplicate()
	var state := link.state()
	if not CombatState.is_active(state) or tracker == null:
		return
	var map_id := link.board_map()
	var cur := CombatState.current_id(state)
	var ids: Array = []
	for tid: String in token_ids:
		var c := CombatState.by_token(state, map_id, tid)
		if c.is_empty():
			# a hero's token: the combatant of the character it stands for
			var chr := CombatRunner.character_of_token(link.store.state, TableData.token(link.store.state, map_id, tid))
			c = CombatState.by_character(state, chr) if not chr.is_empty() else {}
		if c.is_empty() or String(c["id"]) == cur:
			continue
		ids.append(String(c["id"]))
	if ids.is_empty() and token_ids.size() > 0:
		return  # only the actor (or tokens outside the fight): keep the ticked targets
	set_targets(ids)


## Ticks these combatants as the targets.
func set_targets(ids: Array) -> void:
	if tracker == null:
		return
	tracker.set_targets(ids)
	_queue_refresh()


## Shows this combatant in the turn panel.
func select_combatant(id: String) -> void:
	_select(id)


func _select(id: String) -> void:
	super(id)
	if link == null:
		return
	var ref := CombatState.token_ref(CombatState.combatant(link.state(), id))
	if not ref.is_empty():
		focus_requested.emit(String(ref.get("id", "")))
