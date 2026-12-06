extends Node
## A guided tour of the hosting flow for screenshots (run windowed, not headless):
##   Godot --path . res://tools/dev/screen_tour.tscn -- --profile=tour --out=<folder>
## Boots the real app, hosts "Our campaign" on this PC only, seats two test players, and saves a PNG of
## each step: host setup, the story prompt, the lobby with the hero stage, a hero sheet, the table with a
## declared turn, and the scene veil.

var out := "user://tour/"
var app: App


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.substr(6).trim_suffix("/") + "/"
	DirAccess.make_dir_recursive_absolute(out)
	app = (load("res://ui/app.tscn") as PackedScene).instantiate() as App
	# Straight under the window, as in the real app: a plain Node in between would cut the app off from the
	# window's theme (theme inheritance only passes through Controls and Windows).
	get_tree().root.add_child.call_deferred(app)
	await get_tree().process_frame
	await get_tree().process_frame
	await _until(func() -> bool: return app.booted, 10.0)
	await _wait(0.6)
	await _snap("01_menu")
	Bus.go(&"host")
	await _wait(0.6)
	var setup := app.router.current() as HostSetupScreen
	setup.load_preset(TableSetup.PRESET_OUR_CAMPAIGN)
	setup.values["connection/address"] = "this_pc"
	setup.values["connection/port"] = 24997
	setup.values["table/recap"] = "The party met on the road and agreed to travel together."
	setup.values["story/catch_up_note"] = "Everyone is level 2 after the first day."
	setup._show(setup.values)
	setup.tabs.current_tab = 0
	await _wait(0.5)
	await _snap("02_host_story_tab")
	setup.host_now()
	await _wait(0.6)
	for m in get_tree().get_nodes_in_group(Modal.OPEN_GROUP):
		var unsaved := (m as Node).find_child("HostUnsaved", true, false) as Button
		if unsaved != null:
			unsaved.pressed.emit()
	await _wait(0.6)
	await _snap("03_story_prompt")
	var prompt := get_tree().get_nodes_in_group(Modal.OPEN_GROUP)
	((prompt[0] as Node).find_child("HostConfirmed", true, false) as Button).pressed.emit()
	await _wait(1.0)
	var sam := Net.add_test_player("Sam")
	var kim := Net.add_test_player("Kim")
	await _wait(0.5)
	sam.lobby_request("claim_seat", {"seat": "avander"})
	kim.lobby_request("claim_seat", {"seat": "brisky"})
	sam.lobby_request("ready", {"ready": true})
	await _wait(8.0)  # the hero stage loads the party in the ruined temple
	var lobby := app.router.current() as LobbyScreen
	if lobby != null:
		lobby.stage.focus("avander")
	await _wait(2.5)
	await _snap("04_lobby_dm")
	if lobby != null:
		lobby.open_sheet("avander", true)
	await _wait(0.8)
	await _snap("05_hero_sheet_dm")
	for m in get_tree().get_nodes_in_group(Modal.OPEN_GROUP):
		(m as Modal).close(false)
	await _wait(0.5)
	Net.seat.lobby_request("start")
	await _wait(1.0)
	sam.turn_request("submit", {"intent": "Slip past the guard and grab the ledger", "steps": [{"kind": "move", "text": "behind the crates, staying low"}, {"kind": "action", "text": "Stealth past the guard"}, {"kind": "free", "text": "pick up the ledger"}]})
	kim.turn_request("submit", {"intent": "Cover Avander", "private": true, "steps": [{"kind": "bonus", "text": "Hide"}, {"kind": "action", "text": "Ready a shortbow shot at the guard"}, {"kind": "action", "text": "and another one"}]})
	await _wait(1.0)
	await _snap("06_table_turns_dm")
	Net.seat.lobby_request("set_scene", {"note": "Building the harbour, two minutes"})
	await _wait(1.0)
	await _snap("07_setting_the_scene")
	Net.stop()
	await _wait(0.5)
	print("TOUR DONE ", ProjectSettings.globalize_path(out))
	get_tree().quit()


func _snap(file: String) -> void:
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(out + file + ".png")


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _until(cond: Callable, seconds: float) -> void:
	var until := Time.get_ticks_msec() + int(seconds * 1000)
	while not bool(cond.call()) and Time.get_ticks_msec() < until:
		await get_tree().process_frame
