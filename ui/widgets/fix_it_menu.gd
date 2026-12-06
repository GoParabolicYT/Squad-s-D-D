class_name FixItMenu
extends MenuButton
## "Fix it ▾": the way into Net's Fix-it doctor (phase 14) from the join box, the lobby and the pause menu.
## It lists the connection problems most likely where it sits, in the Help bar's words (ActionSeed.FIXES),
## and "Check everything" last. Picking one opens the Connection Doctor on that problem (ActionSeed.doctor):
## the doctor runs that check first and offers its Fix it button, or says the one step only you can take.
## The checks and fixes are Net's; this is only the door to them.
##
## Places: &"join" (not at a table yet), &"lobby", &"lobby_dm", &"table", &"table_dm".

## The problems each place offers, most likely first.
const PLACES := {
	&"join": ["cant_join", "wrong_version", "firewall", "lobby_stuck"],
	&"lobby": ["lobby_stuck", "lag", "out_of_sync", "lost_connection", "wrong_version", "firewall"],
	&"lobby_dm": ["cant_host", "firewall", "lag", "out_of_sync", "wrong_version"],
	&"table": ["lag", "out_of_sync", "lost_connection", "firewall", "wrong_version"],
	&"table_dm": ["lag", "out_of_sync", "cant_host", "firewall", "wrong_version"],
}
## Not one of the doctor's problems, so it runs every check (as agreed with net).
const ALL := "all"
const TIP := "Something wrong with the connection? Pick what's happening: Lantern checks it and fixes what it can, or tells you the one step only you can take."

## Called with the problem picked (ActionSeed.doctor unless a screen or test sets its own).
var open_fix: Callable = func(fix: String) -> void: ActionSeed.doctor(fix)
## The problems in menu order, ALL last (for tests and screens).
var fixes: Array[String] = []


func _init(place: StringName = &"lobby", words: String = "Fix it  ▾") -> void:
	name = "FixIt"
	text = words
	flat = false
	custom_minimum_size.y = UiTokens.TARGET_MIN
	size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	focus_mode = Control.FOCUS_ALL  # a MenuButton takes focus on click only; Tab and Enter must reach it too
	tooltip_text = TIP
	fixes = fill(get_popup(), place)
	get_popup().index_pressed.connect(func(i: int) -> void:
		var fix := String(get_popup().get_item_metadata(i))
		if not fix.is_empty():
			open_fix.call(fix))


## Fills `pop` with `place`'s problems (title, hover text and the fix id as metadata) and "Check
## everything"; returns the fix ids in order. For a menu of its own (the pause menu's).
static func fill(pop: PopupMenu, place: StringName) -> Array[String]:
	var known := {}
	for f: Array in ActionSeed.FIXES:
		known[String(f[0])] = f
	var out: Array[String] = []
	for id: Variant in PLACES.get(place, PLACES[&"lobby"]):
		if not known.has(String(id)):
			continue
		var f: Array = known[String(id)]
		pop.add_item(title_of(String(f[1])))
		pop.set_item_metadata(pop.item_count - 1, String(id))
		pop.set_item_tooltip(pop.item_count - 1, String(f[2]))
		out.append(String(id))
	pop.add_separator()
	pop.add_item("Check everything")
	pop.set_item_metadata(pop.item_count - 1, ALL)
	pop.set_item_tooltip(pop.item_count - 1, "Runs every check, from this PC's network to the DM's, and fixes what it can.")
	out.append(ALL)
	return out


## "Fix it: can't join" -> "Can't join" (the menu already says Fix it).
static func title_of(help_title: String) -> String:
	var t := help_title.trim_prefix("Fix it: ").strip_edges()
	return t.substr(0, 1).to_upper() + t.substr(1) if not t.is_empty() else help_title
