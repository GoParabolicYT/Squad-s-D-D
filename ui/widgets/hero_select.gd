class_name HeroSelect
extends VBoxContainer
## The lobby's character select. The live party showcase (HeroStage) on top, and under it a large
## square-cornered portrait card for every hero at the table (HeroCard). Pointing at a card glides the
## camera to that hero.
##
## Players click a free hero to take it, or ask the DM for it when the DM gives out the heroes. The DM
## casts the party:
## - clicking a card opens "Who plays …?", which lists everyone, plus Nobody, a stand-in for tonight, the
##   sheet, and starting the hero over in the builder;
## - people can be dragged from the tray, or from one card to another (the two players swap);
## - the toolbar has "Picked by players / Given by me", Deal heroes, Clear, Edit heroes and Start over.
##
## It never talks to the network: everything goes out through `op_requested`, so the lobby screen (and a
## test) decides what happens.

## A lobby request (TableLobby.handle's op and args).
signal op_requested(op: String, args: Dictionary)
signal sheet_requested(hero_id: String, as_dm: bool)
## The DM wants to remake one hero from the start, in the character builder.
signal builder_requested(hero_id: String)
## The DM wants the table setup open at a section ("Seats").
signal setup_requested(section: String)
signal start_over_requested

const MAX_CARD := 300.0
const MIN_CARD := 130.0
## The live stage's smallest height; below it the column scrolls instead (only in very small windows).
const MIN_STAGE := 200.0
const PER_ROW := 6

var stage: HeroStage
var view: Dictionary = {}
var is_dm := false

var _header: VBoxContainer
## Holds the stage at its 16:9 in the room _fit offers (a height only, so it never widens the column).
var _stage_box: AspectRatioContainer
var _title: Label
var _hint: Label
var _tools: HBoxContainer
var _picks: SegmentedControl
var _cards_box: HFlowContainer
var _cards: Dictionary[String, HeroCard] = {}
var _order: Array[String] = []
var _tray_box: VBoxContainer
var _tray: HFlowContainer
var _tray_note: Label
var _player_row: HBoxContainer
var _my_sheet: Button
var _menu: PopupMenu
var _stand_in_menu: PopupMenu
var _menu_actions: Array[Callable] = []
var _stand_in_actions: Array[Callable] = []
var _spot := "-"
var _shown_once := false
var _fit_queued := false


func _init() -> void:
	name = "HeroSelect"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_theme_constant_override(&"separation", UiTokens.SPACE_4)
	_build_header()
	# The live stage in a thin square gilt frame, centred at its 16:9 in the room the cards leave. _fit sets
	# only the height on offer: a width set from the column's own width could never shrink again, and held
	# the lobby wider than a small window.
	stage = HeroStage.new()
	_stage_box = AspectRatioContainer.new()
	_stage_box.name = "StageBox"
	_stage_box.ratio = stage.aspect
	_stage_box.stretch_mode = AspectRatioContainer.STRETCH_FIT
	_stage_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_stage_box.custom_minimum_size.y = MIN_STAGE
	add_child(_stage_box)
	var stage_frame := PanelContainer.new()
	stage_frame.name = "StageFrame"
	stage_frame.add_theme_stylebox_override(&"panel", ThemeFactory.box(UiTokens.NIGHT, UiTokens.GOLD_DEEP, 0, 1, 1, 1))
	_stage_box.add_child(stage_frame)
	stage_frame.add_child(stage)
	_cards_box = HFlowContainer.new()
	_cards_box.name = "Heroes"
	_cards_box.alignment = FlowContainer.ALIGNMENT_CENTER
	_cards_box.add_theme_constant_override(&"h_separation", UiTokens.SPACE_3)
	_cards_box.add_theme_constant_override(&"v_separation", UiTokens.SPACE_4)
	add_child(_cards_box)
	_build_tray()
	_build_player_row()
	_menu = PopupMenu.new()
	_menu.name = "CastMenu"
	_menu.index_pressed.connect(_run_menu.bind(false))
	add_child(_menu)
	_stand_in_menu = PopupMenu.new()
	_stand_in_menu.name = "StandIn"
	_stand_in_menu.index_pressed.connect(_run_menu.bind(true))
	_menu.add_child(_stand_in_menu)
	resized.connect(_queue_fit)


## The title and hint, with the DM's casting tools on their own line under them (side by side they needed
## more width than the lobby has in a 1280-wide window).
func _build_header() -> void:
	_header = VBoxContainer.new()
	_header.add_theme_constant_override(&"separation", UiTokens.SPACE_3)
	add_child(_header)
	var words := VBoxContainer.new()
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.add_theme_constant_override(&"separation", 2)
	words.add_child(Screen.label("THE PARTY", &"Banner"))
	_title = Screen.label("Choose your hero", &"H2")
	words.add_child(_title)
	_hint = Screen.label("", &"Muted", true)
	words.add_child(_hint)
	_header.add_child(words)
	_tools = HBoxContainer.new()
	_tools.name = "CastTools"
	_tools.add_theme_constant_override(&"separation", UiTokens.SPACE_2)
	_tools.size_flags_horizontal = Control.SIZE_SHRINK_END
	var picks_col := VBoxContainer.new()
	picks_col.add_theme_constant_override(&"separation", 2)
	picks_col.add_child(Screen.label("Heroes are", &"Caption"))
	var options: Array[Dictionary] = [
		{"value": true, "label": "Picked by players", "tooltip": "Players click a hero to take it. You can still move anyone."},
		{"value": false, "label": "Given by me", "tooltip": "Only you give out heroes. Players can ask for the one they'd like."},
	]
	_picks = SegmentedControl.new(options)
	_picks.name = "WhoPicks"
	_picks.custom_minimum_size.x = 320
	_picks.selected.connect(func(v: Variant) -> void: op_requested.emit("set_setup", {"key": "seats/claim", "value": bool(v)}))
	picks_col.add_child(_picks)
	_tools.add_child(picks_col)
	var deal := Screen.button("Deal heroes", &"", func() -> void: op_requested.emit("deal_seats", {}))
	deal.name = "Deal"
	deal.tooltip_text = "Everyone who hasn't got a hero gets a free one, in the order they joined."
	deal.size_flags_vertical = Control.SIZE_SHRINK_END
	_tools.add_child(deal)
	var more := MenuButton.new()
	more.name = "MoreCasting"
	more.text = "More  ▾"
	more.flat = false
	more.focus_mode = Control.FOCUS_ALL  # a MenuButton takes focus on click only; Tab and Enter must reach it too
	more.custom_minimum_size.y = UiTokens.TARGET_MIN
	more.tooltip_text = "Clear every hero, edit the heroes and seats, or start the whole party over."
	more.size_flags_vertical = Control.SIZE_SHRINK_END
	var pop := more.get_popup()
	pop.add_item("Clear every hero")
	pop.add_item("Edit heroes and seats…")
	pop.add_item("When a player can't make it…")
	pop.add_separator()
	pop.add_item("Start everyone over with fresh sheets…")
	pop.set_item_tooltip(0, "Frees every hero, so nobody plays anyone until you cast them again.")
	pop.set_item_tooltip(1, "Opens the table setup at Seats: which heroes are at the table, their colours and who has a seat kept.")
	pop.set_item_tooltip(2, "Opens the table setup at Seats: what happens to a hero whose player can't make it tonight.")
	pop.set_item_tooltip(4, "Every hero goes back to their starting sheet, then the character builder opens so you can remake them one by one.")
	pop.index_pressed.connect(_on_more)
	_tools.add_child(more)
	_header.add_child(_tools)


func _on_more(i: int) -> void:
	if i == 0:
		_confirm_clear()
	elif i == 1 or i == 2:
		setup_requested.emit("Seats")
	elif i == 4:
		start_over_requested.emit()


func _build_tray() -> void:
	_tray_box = VBoxContainer.new()
	_tray_box.name = "CastTray"
	_tray_box.add_theme_constant_override(&"separation", UiTokens.SPACE_2)
	var rule := OrnateDivider.new(false, UiTokens.GOLD_DEEP)
	_tray_box.add_child(rule)
	_tray_note = Screen.label("", &"Caption", true)
	_tray_box.add_child(_tray_note)
	_tray = HFlowContainer.new()
	_tray.add_theme_constant_override(&"h_separation", UiTokens.SPACE_2)
	_tray.add_theme_constant_override(&"v_separation", UiTokens.SPACE_2)
	_tray_box.add_child(_tray)
	add_child(_tray_box)


func _build_player_row() -> void:
	_player_row = HBoxContainer.new()
	_player_row.add_theme_constant_override(&"separation", UiTokens.SPACE_3)
	_player_row.alignment = BoxContainer.ALIGNMENT_CENTER
	_my_sheet = Screen.button("Open my sheet", &"PrimaryButton", func() -> void:
		var mine := String(_you().get("seat", ""))
		if mine.is_empty():
			Bus.toast("Pick your hero first: click their card.", Bus.INFO)
			return
		sheet_requested.emit(mine, false))
	_my_sheet.name = "MySheet"
	_my_sheet.tooltip_text = "Your hero's full character sheet. What you may change there yourself is up to the DM."
	_my_sheet.custom_minimum_size.x = 220
	_player_row.add_child(_my_sheet)
	add_child(_player_row)


# ------------------------------------------------------------------------------------------------ showing

## Shows the lobby as `v` describes it (TableLobby.view_for), for the DM or for a player.
func show_view(v: Dictionary, dm: bool) -> void:
	view = v
	is_dm = dm
	_tools.visible = dm
	_tray_box.visible = dm
	_player_row.visible = not dm
	var setup: Dictionary = v.get("setup", {})
	var players_pick := bool(setup.get("seats/claim", true))
	_picks.set_value(players_pick, _shown_once)
	_title.text = "Cast the party" if dm else ("Choose your hero" if players_pick else "Your hero")
	if dm:
		_hint.text = ("Players click a hero to take it. You can still give anyone any hero: click a card, or drag a player onto it." if players_pick
			else "You give out the heroes: click a card, or drag a player onto it. Players can ask for the one they'd like.")
	else:
		_hint.text = "Click a free hero to play them." if players_pick else "The DM gives out the heroes at this table. Click one to ask for it."
	_refresh_cards()
	if dm:
		_refresh_tray()
	else:
		_my_sheet.visible = not String(_you().get("seat", "")).is_empty()
	if not _shown_once:
		_shown_once = true
		_spotlight(String(_you().get("seat", "")) if not dm else "")
		_enter()
	_queue_fit()


func card(hero_id: String) -> HeroCard:
	return _cards.get(hero_id, null)


func _refresh_cards() -> void:
	var seats: Array = view.get("seats", [])
	var wanted: Array[String] = []
	for s: Variant in seats:
		wanted.append(String((s as Dictionary)["id"]))
	for id: String in _cards.keys():
		if not wanted.has(id):
			_cards[id].queue_free()
			_cards.erase(id)
	_order = wanted
	for i in range(seats.size()):
		var seat := seats[i] as Dictionary
		var id := String(seat["id"])
		var c: HeroCard = _cards.get(id, null)
		if c == null:
			c = HeroCard.new()
			c.pressed.connect(_on_card_pressed.bind(id))
			c.mouse_entered.connect(_spotlight.bind(id))
			c.focus_entered.connect(_spotlight.bind(id))
			c.gui_input.connect(_on_card_input.bind(id))
			c.cast_dropped.connect(_on_dropped.bind(id))
			_cards[id] = c
			_cards_box.add_child(c)
		_cards_box.move_child(c, i)
		var before := c.holder_text
		var info := _card_info(seat)
		c.show_hero(info)
		c.disabled = bool(info.get("locked", false))
		if _shown_once and not before.is_empty() and before != c.holder_text:
			UiFeedback.flash(c, 0.6)
		stage.set_plate(id, String(info["plate"]))


## Everything a card shows, worked out from the view.
func _card_info(seat: Dictionary) -> Dictionary:
	var id := String(seat["id"])
	var heroes: Dictionary = view.get("heroes", {})
	var h: Dictionary = heroes.get(id, {})
	var hero_name := String(h.get("name", seat.get("character", id)))
	if hero_name.is_empty():
		hero_name = String(seat.get("character", id))
	# The card's line comes from the character itself, e.g. "Level 3 Gnome Rogue · Urchin"; the stage's
	# nameplate keeps the part before the background.
	var summary := String(h.get("summary", ""))
	var subtitle := summary if not summary.is_empty() else "Level %d" % int(h.get("level", 1))
	var what := summary.get_slice(" · ", 0)
	var you := _you()
	var holder := String(seat.get("taken_by", ""))
	var stand_in := String(seat.get("stand_in", ""))
	var person := _person(holder)
	var state := HeroCard.State.FREE
	var words := ""
	var players_pick := bool((view.get("setup", {}) as Dictionary).get("seats/claim", true))
	if not holder.is_empty() and holder == String(you.get("actor", "-")):
		state = HeroCard.State.YOURS
		words = "You" if not is_dm else "You (DM)"
	elif not holder.is_empty():
		var who := String(person.get("name", "someone"))
		if String(person.get("status", "here")) == "away":
			state = HeroCard.State.AWAY
			words = "%s · away" % who
			if not stand_in.is_empty():
				words += " · " + _stand_in_words(stand_in, true)
		else:
			state = HeroCard.State.TAKEN
			words = "Played by " + who
	elif not stand_in.is_empty():
		state = HeroCard.State.STAND_IN
		words = _stand_in_words(stand_in, false)
	else:
		words = "Not cast yet" if is_dm else ("Free" if players_pick else "Free · ask the DM")
	var marks := PackedStringArray()
	if not person.is_empty() and String(person.get("status", "")) == "here":
		if bool(person.get("ready", false)):
			marks.append("ready")
		if bool(person.get("hand", false)):
			marks.append("hand")
	var wanters := _wanters(id)
	if is_dm and not wanters.is_empty():
		marks.append("wants")
	var tip := ""
	if is_dm:
		tip = "Click to choose who plays %s, or drag a player here." % hero_name
		if not wanters.is_empty():
			tip += "\n%s would like to play %s." % [" and ".join(wanters), hero_name]
	else:
		match state:
			HeroCard.State.YOURS: tip = "Your hero. Click to open your sheet."
			HeroCard.State.TAKEN, HeroCard.State.AWAY: tip = "%s plays %s." % [String(person.get("name", "Someone")), hero_name]
			_: tip = ("Play %s" % hero_name) if players_pick else ("Ask the DM to let you play %s" % hero_name)
	var tint := Color.html(String(seat.get("color", "#c9a25e"))) if Color.html_is_valid(String(seat.get("color", ""))) else UiTokens.GOLD
	return {
		"id": id, "name": hero_name, "subtitle": subtitle, "color": tint, "holder_text": words, "holder_actor": holder,
		"state": state, "marks": marks, "castable": is_dm, "tooltip": tip,
		"locked": not is_dm and (state == HeroCard.State.TAKEN or state == HeroCard.State.AWAY),
		"plate": ("%s · %s" % [what, words]) if not what.is_empty() else words,
	}


func _stand_in_words(stand_in: String, short: bool) -> String:
	if stand_in == "dm":
		return "the DM plays them" if short else "The DM plays them tonight"
	var who := String(_person(stand_in).get("name", "another player"))
	return ("%s plays them" if short else "%s plays them tonight") % who


func _refresh_tray() -> void:
	for child in _tray.get_children():
		child.queue_free()
	var people := _castable_people()
	var seats := _seat_names()
	var waiting := 0
	for p in people:
		if String(p.get("seat", "")).is_empty():
			waiting += 1
	if people.is_empty():
		_tray_note.text = "Nobody has joined yet. Send your join code; each player appears here to cast."
	elif waiting > 0:
		_tray_note.text = "%d without a hero. Drag someone onto a hero, or click them for a list." % waiting
	else:
		_tray_note.text = "Everyone has a hero. Drag a card's player onto another hero to swap the two."
	# The ones still waiting for a hero first.
	people.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return String(a.get("seat", "")).is_empty() and not String(b.get("seat", "")).is_empty())
	for p in people:
		var hero := String(seats.get(String(p.get("seat", "")), ""))
		var chip := CastChip.new(p, hero)
		var wants := String(p.get("wants", ""))
		if not wants.is_empty() and seats.has(wants):
			chip.text += "  (would like %s)" % seats[wants]
		chip.pressed.connect(_open_person_menu.bind(chip))
		_tray.add_child(chip)


# ------------------------------------------------------------------------------------------------ choosing

func _on_card_pressed(id: String) -> void:
	_spotlight(id)
	if is_dm:
		_open_cast_menu(id)
		return
	var you := _you()
	if String(you.get("seat", "")) == id:
		sheet_requested.emit(id, false)
		return
	if String(you.get("role", "player")) == "spectator":
		Bus.toast("You're watching as a spectator. Ask the DM for a seat.", Bus.INFO)
		return
	var players_pick := bool((view.get("setup", {}) as Dictionary).get("seats/claim", true))
	if players_pick:
		op_requested.emit("claim_seat", {"seat": id})
	else:
		op_requested.emit("request_seat", {"seat": id})
		Bus.toast("You asked the DM for %s." % _cards[id].hero_name, Bus.INFO)


func _on_card_input(event: InputEvent, id: String) -> void:
	var mb := event as InputEventMouseButton
	if is_dm and mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
		_spotlight(id)
		_open_cast_menu(id)


## Someone was dropped on a hero. Dragged from another card, the two players swap heroes.
func _on_dropped(actor: String, _from_hero: String, id: String) -> void:
	_cast(actor, id)


func _cast(actor: String, hero_id: String) -> void:
	if String(_person(actor).get("role", "")) == "spectator":
		op_requested.emit("set_role", {"who": actor, "role": "player"})
	op_requested.emit("assign_seat", {"who": actor, "seat": hero_id, "swap": true})
	_spotlight(hero_id)


## "Who plays …?": everyone at the table, nobody, a stand-in for tonight, and the sheet.
func _open_cast_menu(id: String) -> void:
	var c := _cards[id]
	_menu.clear()
	_menu_actions.clear()
	_add_menu_title(_menu, _menu_actions, "Who plays %s?" % c.hero_name)
	var holder := c.holder_actor
	var seats := _seat_names()
	for p in _castable_people():
		var actor := String(p["actor"])
		var label := String(p["name"])
		var now := String(seats.get(String(p.get("seat", "")), ""))
		if actor != holder and not now.is_empty():
			label += "   (now %s; swaps)" % now if not holder.is_empty() else "   (now %s)" % now
		if String(p.get("status", "")) == "away":
			label += "   · away"
		if String(p.get("role", "")) == "spectator":
			label += "   · watching"
		if String(p.get("wants", "")) == id:
			label += "   · asked for them"
		_menu.add_radio_check_item(label)
		_menu.set_item_checked(_menu.item_count - 1, actor == holder)
		_menu_actions.append(_cast.bind(actor, id))
	if _castable_people().is_empty():
		_menu.add_item("Nobody has joined yet")
		_menu.set_item_disabled(_menu.item_count - 1, true)
		_menu_actions.append(Callable())
	_menu.add_separator()
	_menu_actions.append(Callable())
	_menu.add_item("Nobody: free %s" % c.hero_name)
	_menu.set_item_disabled(_menu.item_count - 1, holder.is_empty())
	_menu.set_item_tooltip(_menu.item_count - 1, "%s's player goes back to the tray, and %s is free to take." % [c.hero_name, c.hero_name])
	_menu_actions.append(func() -> void: op_requested.emit("assign_seat", {"who": holder, "seat": ""}))
	# Tonight's stand-in, for a hero whose player isn't here.
	_stand_in_menu.clear()
	_stand_in_actions.clear()
	var seat := _seat(id)
	var current := String(seat.get("stand_in", ""))
	_stand_in_menu.add_radio_check_item("Nobody (they stay in the background)")
	_stand_in_menu.set_item_checked(0, current.is_empty())
	_stand_in_actions.append(func() -> void: op_requested.emit("set_stand_in", {"seat": id, "who": ""}))
	_stand_in_menu.add_radio_check_item("Me, the DM")
	_stand_in_menu.set_item_checked(1, current == "dm")
	_stand_in_actions.append(func() -> void: op_requested.emit("set_stand_in", {"seat": id, "who": "dm"}))
	for p in _castable_people():
		var actor := String(p["actor"])
		if actor == holder or String(p.get("role", "")) != "player":
			continue
		_stand_in_menu.add_radio_check_item(String(p["name"]))
		_stand_in_menu.set_item_checked(_stand_in_menu.item_count - 1, current == actor)
		_stand_in_actions.append(func() -> void: op_requested.emit("set_stand_in", {"seat": id, "who": actor}))
	_menu.add_submenu_node_item("Tonight, if their player isn't here", _stand_in_menu)
	_menu.set_item_tooltip(_menu.item_count - 1, "Who plays %s tonight if their player is away: nobody, you, or another player." % c.hero_name)
	_menu_actions.append(Callable())
	_menu.add_separator()
	_menu_actions.append(Callable())
	_menu.add_item("Edit %s's sheet…" % c.hero_name)
	_menu.set_item_tooltip(_menu.item_count - 1, "Opens %s's character sheet, where you can catch them up to where the story is." % c.hero_name)
	_menu_actions.append(func() -> void: sheet_requested.emit(id, true))
	_menu.add_item("Start %s over in the builder…" % c.hero_name)
	_menu.set_item_tooltip(_menu.item_count - 1, "Opens the character builder on %s, to remake them step by step. Nothing changes until you save." % c.hero_name)
	_menu_actions.append(func() -> void: builder_requested.emit(id))
	_popup_under(_menu, c)


## A person's chip was clicked: the heroes, to give them one.
func _open_person_menu(chip: CastChip) -> void:
	var p := _person(chip.actor)
	_menu.clear()
	_menu_actions.clear()
	_add_menu_title(_menu, _menu_actions, "Give %s a hero" % String(p.get("name", "them")))
	var mine := String(p.get("seat", ""))
	for id in _order:
		var c := _cards[id]
		var label := c.hero_name
		if not c.holder_actor.is_empty() and c.holder_actor != chip.actor:
			label += "   (%s; swaps)" % c.holder_text.trim_prefix("Played by ")
		_menu.add_radio_check_item(label)
		_menu.set_item_checked(_menu.item_count - 1, id == mine)
		_menu_actions.append(_cast.bind(chip.actor, id))
	_menu.add_separator()
	_menu_actions.append(Callable())
	_menu.add_item("No hero")
	_menu.set_item_disabled(_menu.item_count - 1, mine.is_empty())
	_menu_actions.append(func() -> void: op_requested.emit("assign_seat", {"who": chip.actor, "seat": ""}))
	_popup_under(_menu, chip)


func _add_menu_title(menu: PopupMenu, actions: Array[Callable], words: String) -> void:
	menu.add_separator(words)
	actions.append(Callable())


func _run_menu(i: int, stand_in: bool) -> void:
	var actions := _stand_in_actions if stand_in else _menu_actions
	if i >= 0 and i < actions.size() and actions[i].is_valid():
		UiFeedback.play(&"ui.click")
		actions[i].call()


func _popup_under(menu: PopupMenu, under: Control) -> void:
	UiFeedback.play(&"ui.open")
	var at := under.get_screen_position() + Vector2(0, under.size.y + 4.0)
	menu.reset_size()
	menu.popup(Rect2i(Vector2i(at), Vector2i(int(maxf(under.size.x, 260.0)), 0)))


func _confirm_clear() -> void:
	var d := Confirm.ask("Clear every hero?", "Every player goes back to having no hero, and the heroes' sheets stay as they are. You can cast them again straight away.", "Clear", true, "Keep them")
	d.confirmed.connect(func() -> void: op_requested.emit("clear_seats", {}))


func _spotlight(id: String) -> void:
	if id == _spot:
		return
	_spot = id
	stage.focus(id)


# ------------------------------------------------------------------------------------------------ sizing

func _queue_fit() -> void:
	if _fit_queued:
		return
	_fit_queued = true
	# Next frame, so the containers have laid out whatever just changed (the tray shown or hidden…).
	if is_inside_tree():
		# A direct _fit() call (a test, a resize) clears the flag but leaves this one-shot waiting.
		if not get_tree().process_frame.is_connected(_fit):
			get_tree().process_frame.connect(_fit, CONNECT_ONE_SHOT)
	else:
		_fit_queued = false


## Cards share the width (up to six a row, at most MAX_CARD wide). The stage takes whatever height the
## window has left, at the showcase's own 16:9 (it letterboxes anything wider), centred in a gilt frame.
## Only heights come from the current width here: a minimum width taken from it would hold the column
## at its widest when the window shrinks (it never gets a smaller size to refit to).
func _fit() -> void:
	_fit_queued = false
	if not is_inside_tree() or size.x <= 0.0:
		return
	var n := maxi(1, _cards.size())
	var gap := float(UiTokens.SPACE_3)
	# Up to six a row (more heroes: two even rows), and never more than fit at the smallest card size.
	var cols := n if n <= PER_ROW else ceili(n / 2.0)
	cols = clampi(mini(cols, int((size.x + gap) / (MIN_CARD + gap))), 1, n)
	var w := clampf(floorf((size.x - gap * (cols - 1)) / cols), MIN_CARD, MAX_CARD)
	var card_size := Vector2(w, HeroCard.height_for(w))
	for c: HeroCard in _cards.values():
		if c.custom_minimum_size != card_size:
			c.custom_minimum_size = card_size
			c.pivot_offset = card_size * 0.5
	var rows := ceili(float(n) / cols)
	var cards_h := rows * card_size.y + (rows - 1) * UiTokens.SPACE_4
	var below := 0.0
	for extra: Control in [_tray_box, _player_row]:
		if extra.visible:
			below += extra.get_combined_minimum_size().y + UiTokens.SPACE_4
	var used := _header.get_combined_minimum_size().y + cards_h + below + UiTokens.SPACE_4 * 2 + 2.0
	var stage_h := floorf(clampf(_room_below_top() - used, MIN_STAGE, size.x / maxf(stage.aspect, 0.1)))
	if absf(_stage_box.custom_minimum_size.y - stage_h) > 1.0:
		_stage_box.custom_minimum_size.y = stage_h


## How tall this select can be without its column scrolling: from its top to the bottom of the scroll
## area it sits in (or the window), less the card's padding underneath.
func _room_below_top() -> float:
	var scroll: ScrollContainer = null
	var n: Node = get_parent()
	while n != null:
		if n is ScrollContainer:
			scroll = n as ScrollContainer
			break
		n = n.get_parent()
	var bottom_pad := 56.0
	if scroll == null:
		return get_viewport_rect().size.y - global_position.y - bottom_pad
	var top_in_content := global_position.y - scroll.global_position.y + scroll.scroll_vertical
	return scroll.size.y - top_in_content - bottom_pad


## The cards rise in one after another the first time the select appears.
func _enter() -> void:
	if UiTokens.reduce_motion():
		return
	var i := 0
	for id in _order:
		var c := _cards[id]
		c.modulate.a = 0.0
		var tw := c.create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		tw.tween_interval(0.12 + i * 0.07)
		tw.tween_property(c, "modulate:a", 1.0, 0.35)
		i += 1


# ------------------------------------------------------------------------------------------------ reading

func _you() -> Dictionary:
	return view.get("you", {})


func _person(actor: String) -> Dictionary:
	if actor.is_empty():
		return {}
	for p: Variant in view.get("people", []):
		if String((p as Dictionary).get("actor", "")) == actor:
			return p as Dictionary
	return {}


func _seat(id: String) -> Dictionary:
	for s: Variant in view.get("seats", []):
		if String((s as Dictionary).get("id", "")) == id:
			return s as Dictionary
	return {}


## Hero names by seat id.
func _seat_names() -> Dictionary:
	var out := {}
	for id in _order:
		out[id] = _cards[id].hero_name
	return out


## Everyone the DM can give a hero to: players and spectators (not the DM or co-DMs).
func _castable_people() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for p: Variant in view.get("people", []):
		var who := p as Dictionary
		if not TableLobby.is_dm_role(who.get("role", "")):
			out.append(who)
	return out


func _wanters(hero_id: String) -> PackedStringArray:
	var out := PackedStringArray()
	for p in _castable_people():
		if String(p.get("wants", "")) == hero_id:
			out.append(String(p["name"]))
	return out
