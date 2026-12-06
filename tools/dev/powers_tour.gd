extends Node
## Screenshots of the DM's world powers (run windowed, not headless):
##   Godot --path <mirror> res://tools/dev/powers_tour.tscn -- --profile=tour-powers --out=<folder>
## Boots the real app, opens the practice table as the DM, opens the World powers drawer, then changes the
## light and weather, lays zones, brings in a group of enemies and unleashes a few powers, saving a PNG of each.

var out := "user://powers_tour/"
var app: App


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.substr(6).trim_suffix("/") + "/"
	DirAccess.make_dir_recursive_absolute(out)
	app = (load("res://ui/app.tscn") as PackedScene).instantiate() as App
	get_tree().root.add_child.call_deferred(app)
	await get_tree().process_frame
	await get_tree().process_frame
	await _until(func() -> bool: return app.booted, 10.0)
	Bus.go(&"table")
	await _wait(3.0)
	var screen := app.router.current()
	var view: Variant = screen.get("view")
	var hud: Variant = screen.get("hud")
	if not view is Node3D or not hud is Control:
		print("TOUR FAILED: no table view")
		get_tree().quit(1)
		return
	var tv: Node3D = view
	var button := (hud as Control).get_node_or_null(PowersHooks.BUTTON) as Button
	var drawer := (hud as Control).get_node_or_null(PowersHooks.DRAWER) as Control
	print("TOUR button=", button != null, " visible=", button != null and button.visible)
	if button != null:
		button.button_pressed = true
	await _wait(0.6)
	await _snap("01_palette_unleash")
	var link: TableLink = tv.get("link")
	var map_id := String(tv.call("shown_map"))
	var m: Dictionary = StateStore.read(link.state(), "table/maps/" + map_id, {})
	var b := TableGrid.bounds(m)
	var c := b.get_center()
	print("TOUR map=", map_id, " bounds=", b)
	print("TOUR env ", link.request(TableModule.MAP_UPDATE, {"map": map_id, "patch": {"environment": "night_moon"}}).message)
	print("TOUR light ", link.request(PowersModule.LIGHT_SET, {"map": map_id, "light": {"tint": "#6a7cff", "dark": 0.15}}).message)
	print("TOUR weather ", link.request(PowersModule.WEATHER_SET, {"map": map_id, "weather": {"kind": "storm", "intensity": 0.8, "wind": 0.5}}).message)
	await _wait(1.5)
	await _snap("02_storm_night")
	print("TOUR fire ", link.request(FireModule.IGNITE, {"map": map_id, "at": [c.x - 4, c.y], "size_ft": 15}).message)
	link.request(PowersModule.ZONE_CREATE, {"map": map_id, "zone": {"kind": "darkness", "at": [c.x - 8, c.y - 3], "radius_ft": 10}})
	link.request(PowersModule.ZONE_CREATE, {"map": map_id, "zone": {"kind": "ice", "at": [c.x + 4, c.y + 2], "radius_ft": 10}})
	link.request(PowersModule.ZONE_CREATE, {"map": map_id, "zone": {"kind": "poison_cloud", "at": [c.x + 1, c.y - 4], "radius_ft": 10, "hidden": true}})
	await _wait(2.0)
	await _snap("03_zones")
	var palette := drawer.find_children("*", "PowersPalette", true, false)[0] as PowersPalette if drawer != null else null
	var preset := EncounterPresets.find("d2c1_ghoul_ambush")
	var groups: Array = preset.get("groups", [{"monster": "ghoul", "name": "Ghoul", "count": 3, "hidden": true}])
	for cmd in EnemySpawner.spawn_commands(link.state(), map_id, groups, Vector2(c.x + 3, c.y - 1)):
		link.request(cmd.type, cmd.payload)
	if palette != null:
		palette.tabs.current_tab = 3
		palette._dirty = true
	await _wait(1.0)
	await _snap("04_enemies")
	if palette != null:
		palette.tabs.current_tab = 0
	link.request(PowersModule.CAST, {"map": map_id, "power": "fireball", "at": [c.x + 3, c.y - 1], "from": [c.x - 6, c.y + 4], "radius_ft": 20, "seed": 7})
	await _wait(0.75)
	await _snap("05_fireball")
	await _wait(1.5)
	link.request(PowersModule.CAST, {"map": map_id, "power": "lightning_strike", "at": [c.x - 2, c.y - 2], "seed": 3})
	await _wait(0.2)
	await _snap("06_lightning")
	await _wait(1.5)
	link.request(PowersModule.CAST, {"map": map_id, "power": "meteor_strike", "at": [c.x, c.y + 3], "radius_ft": 20, "seed": 11})
	await _wait(0.9)
	await _snap("07_meteor")
	await _wait(2.0)
	link.request(PowersModule.WEATHER_SET, {"map": map_id, "weather": {"kind": "embers", "intensity": 0.9}})
	link.request(TableModule.MAP_UPDATE, {"map": map_id, "patch": {"environment": "golden_hour"}})
	link.request(PowersModule.LIGHT_SET, {"map": map_id, "light": {"tint": "#ff3b3b", "dark": 0.1}})
	link.request(PowersModule.CAST, {"map": map_id, "power": "holy_light", "at": [c.x - 3, c.y + 2], "seed": 5})
	await _wait(0.6)
	await _snap("08_blood_moon_holy_light")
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
