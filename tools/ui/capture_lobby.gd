extends Node
## Screenshots of the lobby's character select, for checking the layout at a window size (run windowed):
##   tools/dev/mirror_test.sh <mirror> --with=assets,showcase --scene=res://tools/ui/capture_lobby.tscn -- --out=<folder> [--size=1600x900]
## Hosts "Our campaign" on this PC only with three test players, casts some heroes, and saves:
## 01_dm (the DM's lobby), 02_dm_cast_menu ("Who plays …?"), 03_dm_request (the DM gives out heroes and a
## player asked for one), 04_player (a player's lobby).

var out := "user://lobby_shots/"
var app: App
var window_size := Vector2i.ZERO


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.substr(6).trim_suffix("/") + "/"
		elif arg.begins_with("--size="):
			var parts := arg.substr(7).split("x")
			if parts.size() == 2:
				window_size = Vector2i(int(parts[0]), int(parts[1]))
	DirAccess.make_dir_recursive_absolute(out)
	app = (load("res://ui/app.tscn") as PackedScene).instantiate() as App
	get_tree().root.add_child.call_deferred(app)
	await get_tree().process_frame
	await get_tree().process_frame
	await _until(func() -> bool: return app.booted, 10.0)
	if window_size != Vector2i.ZERO:
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = window_size
		await _wait(0.5)
	Bus.go(&"host")
	await _wait(0.6)
	var setup := app.router.current() as HostSetupScreen
	setup.load_preset(TableSetup.PRESET_OUR_CAMPAIGN)
	setup.values["connection/address"] = "this_pc"
	setup.values["connection/port"] = 24996
	setup._show(setup.values)
	setup.host_now()
	await _wait(0.6)
	# No campaign is open in a capture: "Host without saving", then confirm where the story starts.
	for step: String in ["HostUnsaved", "HostConfirmed"]:
		for m in get_tree().get_nodes_in_group(Modal.OPEN_GROUP):
			var b := (m as Node).find_child(step, true, false) as Button
			if b != null:
				b.pressed.emit()
		await _wait(0.6)
	await _wait(0.4)
	var sam := Net.add_test_player("Sam")
	var kim := Net.add_test_player("Kim")
	var ana := Net.add_test_player("Ana")
	await _wait(0.5)
	sam.lobby_request("claim_seat", {"seat": "avander"})
	kim.lobby_request("claim_seat", {"seat": "brisky"})
	sam.lobby_request("ready", {"ready": true})
	kim.lobby_request("hand", {"up": true})
	Net.seat.lobby_request("set_stand_in", {"seat": "itachi", "who": "dm"})
	await _wait(8.0)  # the stage loads the party in the ruined temple
	var lobby := app.router.current() as LobbyScreen
	if lobby == null:
		push_error("the lobby didn't open")
		get_tree().quit(1)
		return
	lobby.hero_select.card("avander").grab_focus()
	await _wait(2.0)
	await _snap("01_dm")
	lobby.hero_select._open_cast_menu("greythorn")
	await _wait(0.5)
	await _snap("02_dm_cast_menu")
	lobby.hero_select._menu.hide()
	Net.seat.lobby_request("set_setup", {"key": "seats/claim", "value": false})
	ana.lobby_request("request_seat", {"seat": "greythorn"})
	await _wait(1.0)
	await _snap("03_dm_request")
	# Kim's own screen: the lobby as Kim's PC shows it.
	Net.lobby_changed.disconnect(lobby._on_lobby)
	lobby._on_lobby(kim.lobby)
	await _wait(2.5)
	await _snap("04_player")
	Net.stop()
	await _wait(0.5)
	print("LOBBY SHOTS DONE ", ProjectSettings.globalize_path(out))
	get_tree().quit()


func _snap(file: String) -> void:
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(out + file + ".png")
	print("[shot] ", file, " ", get_viewport().get_visible_rect().size)


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _until(cond: Callable, seconds: float) -> void:
	var until := Time.get_ticks_msec() + int(seconds * 1000)
	while not bool(cond.call()) and Time.get_ticks_msec() < until:
		await get_tree().process_frame
