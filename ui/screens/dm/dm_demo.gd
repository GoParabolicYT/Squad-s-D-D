extends Control
## A look at the Storyteller's screens with invented placeholder data (StorySample: Testville, Sample
## Faction, Brother Example) and an in-process lobby, without hosting a table.
##
##   Godot --path . res://ui/screens/dm/dm_demo.tscn -- [--view=dm|journal|gallery] [--layout=Live]
##       [--panels=codex,influence] [--player=ana] [--tab=0] [--phase=lobby|prep|playing|break] [--xcard]
##       [--fresh] [--minsizes] [--scale=1.0] [--shot=<abs path>.png]
##
## --view=dm shows the DM command center (default); journal and gallery show what one player sees, through
## the spoiler firewall. --panels brings those panels' tabs to the front. --fresh starts from the sample
## campaign before any session was played. --minsizes prints every panel's minimum size (each must fit a
## column at 1366x768). --shot saves a 1366x768 screenshot and quits.

const SIZE := Vector2i(1366, 768)
const PLAYERS := {"ana": {"hp": 31, "max_hp": 38, "temp_hp": 0, "ac": 16, "conditions": []},
	"ben": {"hp": 12, "max_hp": 27, "temp_hp": 5, "ac": 13, "conditions": ["poisoned"]},
	"cai": {"hp": 44, "max_hp": 44, "temp_hp": 0, "ac": 18, "conditions": []},
	"dee": {"hp": 0, "max_hp": 22, "temp_hp": 0, "ac": 12, "conditions": ["unconscious"]}}

var store: StateStore
var lobby: TableLobby
var link: StoryLink
var screen: Screen


func _ready() -> void:
	var args := _args()
	if DisplayServer.get_name() != "headless":
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = SIZE
	get_tree().root.theme = ThemeFactory.build(false)
	get_tree().root.content_scale_factor = float(args.get("scale", "1.0"))
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg := Panel.new()
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	store = StorySample.store()
	if not args.has("fresh"):
		StorySample.play_session(store)
		StorySample.run(store, SessionModule.SET_RECORD, {"n": 1, "recap": RecapBuilder.recap_draft(store.state, store.history, 1), "recap_public": true}, _now())
		StorySample.run(store, SessionModule.START, {"title": "Under the Toll Bridge"}, _now())
		StorySample.run(store, SessionModule.SET_RECORD, {"previously": RecapBuilder.previously_on(store.state, store.history, "The Sample Campaign"), "previously_public": true}, _now())
		StorySample.run(store, SessionModule.ATTENDANCE, {"player": "dee", "status": "late"}, _now())
	lobby = TableLobby.new()
	lobby.add_dm("Demo DM")
	lobby.handle(TableLobby.DM_CLIENT, "set_setup", {"key": "safety/lines", "value": StorySample.SAMPLE_LINES})
	lobby.handle(TableLobby.DM_CLIENT, "set_setup", {"key": "safety/veils", "value": StorySample.SAMPLE_VEILS})
	lobby.handle(TableLobby.DM_CLIENT, "set_setup", {"key": "safety/content_notes", "value": "A flooded crypt; a creepy bell"})
	match String(args.get("phase", "playing" if not args.has("fresh") else "lobby")):
		"prep":
			lobby.handle(TableLobby.DM_CLIENT, "set_scene", {"note": "Setting up the toll bridge"})
		"playing":
			lobby.handle(TableLobby.DM_CLIENT, "start", {})
		"break":
			lobby.handle(TableLobby.DM_CLIENT, "start", {})
			lobby.handle(TableLobby.DM_CLIENT, "take_break", {"minutes": 10})
	link = StoryLink.new(store, _send, {"id": "dm", "role": "dm"})
	link.campaign_name = "The Sample Campaign"
	link.lobby_send = _lobby_send
	link.vitals = func() -> Dictionary: return PLAYERS
	link.set_lobby(lobby.view_for(TableLobby.DM_CLIENT))

	match String(args.get("view", "dm")):
		"journal":
			var who := String(args.get("player", "ana"))
			screen = PlayerJournalScreen.new()
			screen.params = {"link": _player_link(who)}
		"gallery":
			screen = HandoutGalleryScreen.new()
			screen.params = {"link": _player_link(String(args.get("player", "ana")))}
		_:
			screen = DmCommandCenter.new()
			screen.params = {"link": link, "layout": String(args.get("layout", "Live")), "persist": false}
	add_child(screen)
	screen.on_enter()
	if args.has("xcard"):
		lobby.handle(TableLobby.DM_CLIENT, "x_card", {})
		link.set_lobby(lobby.view_for(TableLobby.DM_CLIENT))
	if screen is DmCommandCenter:
		for id: String in String(args.get("panels", "")).split(",", false):
			(screen as DmCommandCenter).dock.open_panel(StringName(id))
	if screen is PlayerJournalScreen and args.has("tab"):
		(screen as PlayerJournalScreen).tabs.current_tab = int(args["tab"])

	if args.has("minsizes") and screen is DmCommandCenter:
		var dock := (screen as DmCommandCenter).dock
		for id: StringName in DmPanelRegistry.ids():
			dock.open_panel(id)
		await get_tree().process_frame
		for id: StringName in DmPanelRegistry.ids():
			print("min width %-14s %s" % [id, dock.panel(id).get_combined_minimum_size()])
	if args.has("shot"):
		for i in range(12):
			await get_tree().process_frame
		var path := String(args["shot"])
		var err := get_viewport().get_texture().get_image().save_png(path)
		print("storyteller demo: saved %s (%s)" % [path, error_string(err)])
		get_tree().quit()


func _send(type: StringName, payload: Dictionary) -> Result:
	return StorySample.run(store, type, payload, _now())


func _lobby_send(op: String, args: Dictionary) -> Result:
	var r := lobby.handle(TableLobby.DM_CLIENT, op, args)
	link.set_lobby(lobby.view_for(TableLobby.DM_CLIENT))
	return r


## A player's link: they see the projection, and their requests run as them.
func _player_link(player_id: String) -> StoryLink:
	var l := StoryLink.new(store, func(type: StringName, payload: Dictionary) -> Result:
		return StorySample.run(store, type, payload, _now(), player_id, CommandContext.PLAYER), StoryModules.viewer_for(store.state, player_id))
	l.campaign_name = link.campaign_name
	return l


func _now() -> int:
	return int(Time.get_unix_time_from_system() * 1000.0)


func _args() -> Dictionary:
	var out := {}
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--"):
			var kv := a.substr(2).split("=", true, 1)
			out[kv[0]] = kv[1] if kv.size() > 1 else "true"
	return out
