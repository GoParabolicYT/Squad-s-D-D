extends Node
## The UX audit's screenshot tour (run windowed, not headless):
##   bash tools/dev/mirror_test.sh ux --with=assets,showcase --scene=res://ui/help/preview/ux_tour.tscn -- --out=<folder>
## Boots the real app with the help layer, hosts on this PC only with two test players, and saves a PNG of
## each place people get lost: the menu, help for joining, the lobby, the DM's table with the action tree,
## the Help bar ("teleport players"), Show me, the DM tour, a fight, then the same table as a player (help
## "whisper", their action tree, the coach's hint, the player tour).

var out := "user://ux_tour/"
var app: App
var layer: HelpLayer


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.substr(6).trim_suffix("/") + "/"
	DirAccess.make_dir_recursive_absolute(out)
	# A step that never finishes (a dialog that didn't open, a script error) must not keep the window open.
	get_tree().create_timer(300.0).timeout.connect(_give_up)
	app = (load("res://ui/app.tscn") as PackedScene).instantiate() as App
	get_tree().root.add_child.call_deferred(app)
	await get_tree().process_frame
	await get_tree().process_frame
	await _until(func() -> bool: return app.booted, 15.0)
	layer = get_tree().get_first_node_in_group(Actions.HELP_GROUP) as HelpLayer
	if layer == null:  # until App mounts it
		layer = HelpLayer.new("")
		app.add_child(layer)
	await _wait(1.0)
	await _snap("01_menu")
	layer.open_help("join a game")
	await _wait(0.6)
	await _snap("02_help_join_a_game")
	layer.bar.close()

	Bus.go(&"host")
	await _wait(0.6)
	var setup := app.router.current() as HostSetupScreen
	if setup != null:
		setup.load_preset(TableSetup.PRESET_OUR_CAMPAIGN)
		setup.values["connection/address"] = "this_pc"
		setup.values["connection/port"] = 24996
		setup._show(setup.values)
		await _wait(0.4)
		await _snap("03_host")
		setup.host_now()
	await _wait(0.6)
	for m in get_tree().get_nodes_in_group(Modal.OPEN_GROUP):
		var unsaved := (m as Node).find_child("HostUnsaved", true, false) as Button
		if unsaved != null:
			unsaved.pressed.emit()
	await _wait(0.6)
	for m in get_tree().get_nodes_in_group(Modal.OPEN_GROUP):
		var ok := (m as Node).find_child("HostConfirmed", true, false) as Button
		if ok != null:
			ok.pressed.emit()
	await _wait(1.0)
	var sam := Net.add_test_player("Sam")
	var kim := Net.add_test_player("Kim")
	await _wait(0.5)
	sam.lobby_request("claim_seat", {"seat": "avander"})
	kim.lobby_request("claim_seat", {"seat": "brisky"})
	sam.lobby_request("ready", {"ready": true})
	await _wait(6.0)
	await _snap("04_lobby_dm")
	Net.seat.lobby_request("start")
	await _wait(2.0)
	await _snap("05_table_dm")
	layer.toggle_actions()
	await _wait(0.5)
	await _snap("06_action_tree_dm")
	layer.tree.search.text = "weather"
	layer.tree.refresh()
	await _wait(0.3)
	await _snap("07_action_tree_dm_search_weather")
	layer.drawer.visible = false
	layer.open_help("teleport players")
	await _wait(0.5)
	await _snap("08_help_teleport_players")
	layer.open_help("undo")
	await _wait(0.5)
	await _snap("09_help_undo")
	layer.bar.close()
	layer.ring("PowersButton", "World powers")
	await _wait(0.8)
	await _snap("10_show_me_world_powers")
	layer.start_tour(HelpTour.DM)
	layer._show_step(1)
	await _wait(0.6)
	await _snap("11_tour_dm")
	layer.end_tour()
	Actions.run("Battle/Start a fight")
	await _wait(1.2)
	await _snap("12_fight_setup_dm")

	# The same table as a player sees it (Sam's seat on this PC, as the tests do).
	Store.open(sam)
	Net.seat = sam
	app.router.replace(&"table")
	await _wait(2.0)
	await _snap("13_table_player")
	layer.open_help("")
	await _wait(0.5)
	await _snap("14_help_player_suggested")
	layer.open_help("how do i whisper")
	await _wait(0.5)
	await _snap("15_help_player_whisper")
	layer.bar.close()
	layer.toggle_actions()
	await _wait(0.5)
	await _snap("16_action_tree_player")
	layer.drawer.visible = false
	layer.ribbon.offer(Coach.next_hint({"role": "player", "screen": "table", "online": true, "fight": true, "my_turn": true,
		"turn_name": "Avander", "turn_id": "x", "idle": 30.0, "dock_open": true}), 100000.0)
	await _wait(0.6)
	await _snap("17_coach_your_turn")
	layer.start_tour(HelpTour.PLAYER)
	layer._show_step(1)
	await _wait(0.6)
	await _snap("18_tour_player_sheet")
	layer.end_tour()
	Net.stop()
	await _wait(0.5)
	print("UX TOUR DONE ", ProjectSettings.globalize_path(out))
	get_tree().quit()


func _give_up() -> void:
	print("UX TOUR TIMEOUT: stopped after 300 s; the shots taken so far are in ", ProjectSettings.globalize_path(out))
	Net.stop()
	get_tree().quit()


func _snap(file: String) -> void:
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(out + file + ".png")
	print("UX TOUR shot ", file)


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _until(cond: Callable, seconds: float) -> void:
	var until := Time.get_ticks_msec() + int(seconds * 1000)
	while not bool(cond.call()) and Time.get_ticks_msec() < until:
		await get_tree().process_frame
