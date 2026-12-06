class_name PowersActions
extends RefCounted
## The DM's table powers in the action tree (ux's Actions), registered when a table opens (PowersHooks):
## the sky's cycles and "Back to the story", sending the party (or chosen heroes) somewhere and pointing
## every screen at one spot (D2-SYS-75, interiors' commands), and the campaign's backups (Phase 14). The
## "coming" entries ActionSeed planted under the same paths go live.


static func register() -> void:
	var dm := {"roles": "dm", "when": Actions.when_table()}
	Actions.add("Sky/Day and night cycle", "World powers ▸ Sky ▸ Time passes: let the hours go by while you play. Moving the calendar moves the sky too.",
		func() -> void: Actions.open_powers("Sky"), dm.merged({"keywords": ["cycle", "day night", "automatic time", "time passes"], "help": "world.day_night_cycle"}))
	Actions.add("Sky/Weather cycle", "World powers ▸ Sky ▸ Pattern: showers that come and go, a storm that builds, clearing up, fog rolling in.",
		func() -> void: Actions.open_powers("Sky"), dm.merged({"keywords": ["weather cycle", "automatic weather", "storm building", "showers"], "help": "world.weather_cycle"}))
	Actions.add("Sky/Back to the story", "The time of day and weather the story gives this place.", back_to_story,
		dm.merged({"keywords": ["story sky", "reset sky", "default weather"], "help": "world.change_weather"}))
	Actions.add("Places and doors/Teleport the party to a spot…", "Click a spot on this map: the whole party goes there (anyone changing place sees the loading screen). Undo brings them back.",
		send_party, dm.merged({"keywords": ["teleport", "move party", "warp", "send players"], "help": "world.teleport_to_spot"}))
	Actions.add("Places and doors/Put one hero on a spot…", "Select the heroes' tokens, then click where they go (switch the map first to send them to another place).",
		send_selected, dm.merged({"keywords": ["teleport player", "move player", "split party"], "help": "world.send_selected_to_spot"}))
	Actions.add("Places and doors/Focus everyone here", "Click a spot: every screen looks there until you release it.", focus_here,
		dm.merged({"keywords": ["focus", "look here", "everyone look", "camera"], "help": "world.focus_everyone"}))
	Actions.add("Places and doors/Release the focus", "Everyone's view follows the turn again.", release_focus,
		dm.merged({"keywords": ["release", "unfocus", "follow turn"], "help": "world.focus_everyone"}))
	Actions.add("World powers/Unleash a spell or blast", "Fireball, lightning, earthquakes, holy light… where you click, live on every screen (the aftermath can be undone; the blast already happened).",
		func() -> void: Actions.open_powers("Powers"), dm.merged({"keywords": ["spell", "blast", "explosion", "lightning", "fire", "magic", "god", "power"]}))
	Actions.add("World powers/Lay a zone", "Wildfire, magical darkness, fog, ice, webs, briars, holy ground: on the ground until you take it away (undoable).",
		func() -> void: Actions.open_powers("Zones"), dm.merged({"keywords": ["zone", "area", "hazard", "darkness", "fog", "ice", "trap"]}))
	Actions.add("Campaign/Back up now", "A full backup of the campaign right now. They also happen every few minutes while you play, and every change is saved as it happens.",
		backup_now, {"roles": "dm", "keywords": ["backup", "save", "save now", "back up"]})
	Actions.add("Campaign/Restore a backup…", "Pick any backup: it comes back as a new campaign beside this one (nothing is overwritten).",
		restore_backup, {"roles": "dm", "keywords": ["restore", "backup", "recover", "lost"]})


static func _view() -> Node3D:
	var s := Actions.table_screen()
	var v: Variant = s.get("view") if s != null else null
	return v if v is Node3D else null


static func _request(view: Node3D, type: StringName, payload: Dictionary) -> Result:
	var l: Variant = view.get("link")
	if not l is TableLink:
		return Result.fail(&"no_table", "Open a table first.")
	var r := (l as TableLink).request(type, payload)
	if not r.ok:
		Bus.toast(r.message, Bus.WARNING)
	return r


static func _ask(view: Node3D, prompt: String, then: Callable) -> void:
	var c: Variant = view.get("controller")
	if c is Object and (c as Object).has_method("ask_point"):
		(c as Object).call("ask_point", prompt, then)


static func back_to_story() -> void:
	Actions.open_powers("Sky")
	var view := _view()
	if view == null:
		return
	for p: Node in view.get_tree().root.find_children("*", "PowersPalette", true, false):
		(p as PowersPalette)._back_to_story()


static func send_party() -> void:
	var view := _view()
	if view == null:
		return
	var map_id := String(view.call("shown_map"))
	_ask(view, "Click where the party goes", func(cell: Vector2) -> void:
		if _request(view, InteriorModule.TELEPORT, {"heroes": "all", "space": map_id, "at": [cell.x, cell.y]}).ok:
			Bus.toast("The party is here.", Bus.INFO))


static func send_selected() -> void:
	var view := _view()
	if view == null:
		return
	var heroes: Array = []
	var state: Dictionary = (view.get("link") as TableLink).state() if view.get("link") is TableLink else {}
	var map_id := String(view.call("shown_map"))
	var sel: Variant = view.get("selected")
	for id: Variant in (sel as Array if sel is Array else []):
		var t: Variant = StateStore.read(state, "table/maps/%s/tokens/%s" % [map_id, String(id)], {})
		var hero := TokenModule.hero_of(t as Dictionary) if t is Dictionary else ""
		if not hero.is_empty():
			heroes.append(hero)
	if heroes.is_empty():
		Bus.toast("Select the heroes' tokens first (click, or drag a box round them).", Bus.INFO)
		return
	_ask(view, "Click where %d hero%s go" % [heroes.size(), "es" if heroes.size() > 1 else ""], func(cell: Vector2) -> void:
		var target := String(view.call("shown_map"))
		if _request(view, InteriorModule.TELEPORT, {"heroes": heroes, "space": target, "at": [cell.x, cell.y]}).ok:
			Bus.toast("Sent.", Bus.INFO))


static func focus_here() -> void:
	var view := _view()
	if view == null:
		return
	var map_id := String(view.call("shown_map"))
	_ask(view, "Click where everyone looks", func(cell: Vector2) -> void:
		_request(view, InteriorModule.FOCUS, {"space": map_id, "at": [cell.x, cell.y], "zoom": 1.0}))


static func release_focus() -> void:
	var view := _view()
	if view != null:
		_request(view, InteriorModule.RELEASE, {})


static func backup_now() -> void:
	if not Vault.is_open():
		Bus.toast("Open a campaign first: practice tables aren't saved.", Bus.INFO)
		return
	var r := Vault.backup_now("manual")
	Bus.toast("Backed up." if r.ok else r.message, Bus.INFO if r.ok else Bus.WARNING)


## Two clicks: this list, then the backup. It comes back as a new campaign; nothing is overwritten.
static func restore_backup() -> void:
	if not Vault.is_open():
		Bus.toast("Open the campaign whose backups you want (Campaigns).", Bus.INFO)
		return
	var list := Vault.backups(Vault.open_id())
	list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.get("at", 0)) > int(b.get("at", 0)))
	var m := Modal.new()
	m.name = "RestoreBackup"
	m.set_title("Restore a backup")
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", UiTokens.SPACE_1)
	if list.is_empty():
		box.add_child(Screen.label("No backups yet. Back up now, or wait for the next automatic one.", &"Caption", true))
	for e: Dictionary in list.slice(0, 30):
		var when := Time.get_datetime_string_from_unix_time(int(e.get("at", 0)) / 1000, true)
		var b := Screen.button("%s   (%s)" % [when, String(e.get("reason", "")).replace("_", " ")], &"FlatButton")
		b.tooltip_text = "Brings this backup back as a new campaign beside this one."
		var path := String(e["path"])
		b.pressed.connect(func() -> void:
			var r := Vault.restore_backup(path)
			Bus.toast("Restored as a new campaign: open it from Campaigns." if r.ok else r.message, Bus.INFO if r.ok else Bus.WARNING)
			m.close(r.ok))
		box.add_child(b)
	m.body.add_child(box)
	m.add_button("Close", false)
	m.open()
