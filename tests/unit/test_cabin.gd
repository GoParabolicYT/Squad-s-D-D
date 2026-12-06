extends TestCase
## The main menu's hunting cabin (ui/theme/cabin/): it builds headless and frees without leaving nodes behind, the
## glide to the table ends with `arrived` (and back with `returned`), Reduce motion cuts instead of gliding, Low
## drops the costly parts, the window shows the night scene, the radio plays the music while the cabin is shown
## and gives it back when hidden, and the backdrop drives it all.


func _cabin(tier: String = "high", sound: bool = false) -> CabinScene:
	var cabin := CabinScene.new()
	cabin.async_load = false
	cabin.hq = false
	cabin.forced_tier = tier
	cabin.with_sound = sound
	cabin.glide_seconds = 0.25
	cabin.reduce_motion_override = 0
	tree.root.add_child(cabin)
	return cabin


func _free(node: Node) -> void:
	node.queue_free()
	await tree.process_frame
	await tree.process_frame


## The cabin's own lights (not the night scene's, in the window's viewport).
func _lights(node: Node, out: Array[Light3D]) -> void:
	var l := node as Light3D
	if l != null:
		out.append(l)
	for c: Node in node.get_children():
		if not (c is SubViewport):
			_lights(c, out)


## Waits until `flag[0]` is set or `seconds` pass. True when it was set.
func _wait_for(flag: Array, seconds: float) -> bool:
	var until := Time.get_ticks_msec() + int(seconds * 1000.0)
	while not bool(flag[0]) and Time.get_ticks_msec() < until:
		await tree.process_frame
	return bool(flag[0])


func test_the_cabin_builds_headless() -> void:
	var cabin := _cabin()
	assert_true(cabin.built, "built at once without threaded loading")
	for part: String in ["Room", "Fx", "Camera", "Environment", "DiceTray", "NightView"]:
		assert_not_null(cabin.get_node_or_null(part), part)
	assert_not_null(cabin.tray.board, "the dice board is in the cabin")
	assert_not_null(cabin.outside.night, "the night scene is outside the window")
	assert_true(cabin.environment.sky.sky_material is ShaderMaterial, "the window view is the cabin's sky")
	assert_true(cabin.decor.radio_point != Vector3.ZERO, "the radio has a place")
	assert_eq(cabin.camera.fov, CabinScene.ROOM_FOV, "the camera starts in the room")
	assert_false(cabin.at_table)
	await _free(cabin)


func test_building_and_freeing_leaves_no_orphans() -> void:
	var before := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var buses := AudioServer.bus_count
	var cabin := _cabin("high", true)
	cabin.set_active(true)
	await tree.process_frame
	await _free(cabin)
	var after := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	assert_eq(after, before, "orphan nodes after the cabin is freed")
	assert_eq(AudioServer.bus_count, buses, "the cabin's audio buses are removed with it")


func test_the_glide_ends_at_the_table_and_returns() -> void:
	var cabin := _cabin()
	var got := [false]
	cabin.arrived.connect(func() -> void: got[0] = true, CONNECT_ONE_SHOT)
	cabin.glide_to_table()
	await tree.process_frame
	assert_true(cabin.gliding, "gliding")
	assert_true(await _wait_for(got, 3.0), "arrived is emitted")
	assert_true(cabin.at_table)
	assert_false(cabin.gliding)
	var pose := cabin.table.closeup_pose()
	assert_almost(cabin.camera.global_position.distance_to(pose.origin), 0.0, 0.5, "at the close-up")
	var back := [false]
	cabin.returned.connect(func() -> void: back[0] = true, CONNECT_ONE_SHOT)
	cabin.return_to_room()
	assert_true(await _wait_for(back, 3.0), "returned is emitted")
	assert_false(cabin.at_table)
	# Already there: the signal still comes, at once.
	var again := [false]
	cabin.returned.connect(func() -> void: again[0] = true, CONNECT_ONE_SHOT)
	cabin.return_to_room()
	assert_true(bool(again[0]), "returned at once when already in the room")
	await _free(cabin)


func test_the_glide_takes_about_two_seconds() -> void:
	assert_true(CabinScene.GLIDE_SECONDS >= 1.6 and CabinScene.GLIDE_SECONDS <= 2.2, "1.6 to 2.2 s")
	assert_almost(CabinScene._ease(0.0), 0.0, 1e-6)
	assert_almost(CabinScene._ease(1.0), 1.0, 1e-6)
	assert_almost(CabinScene._ease(0.5), 0.5, 1e-6, "eased in and out")
	assert_true(CabinScene._ease(0.1) < 0.1, "starts gently")


func test_reduced_motion_cuts_with_a_fade() -> void:
	var cabin := _cabin()
	cabin.reduce_motion_override = 1
	var room := cabin.camera.global_transform
	var pose := cabin.table.closeup_pose()
	var got := [false]
	cabin.arrived.connect(func() -> void: got[0] = true, CONNECT_ONE_SHOT)
	cabin.glide_to_table()
	var between := 0
	var until := Time.get_ticks_msec() + 3000
	while not bool(got[0]) and Time.get_ticks_msec() < until:
		await tree.process_frame
		var at := cabin.camera.global_position
		if at.distance_to(room.origin) > 0.5 and at.distance_to(pose.origin) > 0.5:
			between += 1
	assert_true(bool(got[0]), "arrived after the fade")
	assert_eq(between, 0, "no frames part-way: a cut, not a glide")
	assert_true(cabin.at_table)
	await _free(cabin)


func test_low_drops_the_costly_parts() -> void:
	var cabin := _cabin("low")
	assert_false(cabin.environment.volumetric_fog_enabled, "no volumetric fog on Low")
	assert_false(cabin.environment.ssao_enabled, "no SSAO on Low")
	assert_false(cabin.environment.sdfgi_enabled, "no SDFGI on Low")
	var lights: Array[Light3D] = []
	_lights(cabin, lights)
	var shadowed: Array[String] = []
	for l: Light3D in lights:
		if l.shadow_enabled and not (l is DirectionalLight3D):
			shadowed.append(String(l.name))
	assert_eq(shadowed, ["Moonlight"] as Array[String], "on Low only the moonlight through the window casts shadows")
	assert_true(cabin.outside.view.size.y <= 360, "a small window view on Low")
	await _free(cabin)
	var high := _cabin("high")
	assert_true(high.environment.volumetric_fog_enabled, "volumetric fog on High")
	assert_true(high.environment.ssao_enabled, "SSAO on High")
	await _free(high)


func test_only_the_fire_hazes_the_air() -> void:
	var cabin := _cabin()
	var lights: Array[Light3D] = []
	_lights(cabin, lights)
	var hazed: Array[String] = []
	for l: Light3D in lights:
		var omni := l as OmniLight3D
		if omni != null and omni.omni_range > 2.0 and not omni.has_meta(&"no_haze"):
			hazed.append(String(l.name))
	assert_eq(hazed.size(), 1, "one light with heat haze (the fire): %s" % [hazed])
	await _free(cabin)


func test_stillness_holds_the_flicker_and_the_window() -> void:
	var cabin := _cabin()
	cabin.still = true
	var fire := cabin.hearth.fire_light
	var e := fire.light_energy
	for i in range(5):
		await tree.process_frame
	assert_almost(fire.light_energy, e, 1e-6, "the fire's light holds")
	assert_true(cabin.outside.night.still, "the night outside holds too")
	await _free(cabin)


func test_the_radio_takes_the_music_and_gives_it_back() -> void:
	var cabin := _cabin("low", true)
	cabin.set_active(true)
	assert_true(cabin.sound.active, "the sounds start when shown")
	assert_true(AudioServer.get_bus_index(CabinSound.RADIO_BUS) >= 0, "the radio's bus")
	assert_eq(AudioServer.get_bus_send(AudioServer.get_bus_index(CabinSound.RADIO_BUS)), &"Music", "the radio plays on Music's volume")
	assert_eq(cabin.sound.radio.bus, CabinSound.RADIO_BUS)
	if ResourceLoader.exists("res://assets/audio/ambience/amb_campfire.ogg"):
		assert_not_null(cabin.sound.fire.stream, "the fire crackles")
		assert_not_null(cabin.sound.crickets.stream, "crickets outside")
	var audio := tree.root.get_node_or_null(^"Audio")
	var moved := 0
	if audio != null:
		for c: Node in audio.get_children():
			var p := c as AudioStreamPlayer
			if p != null and String(p.name).begins_with("music_") and p.bus == CabinSound.MUTED_BUS:
				moved += 1
	cabin.set_active(false)
	assert_false(cabin.sound.active)
	assert_false(cabin.sound.radio.playing, "the radio stops when the cabin is hidden")
	if audio != null:
		for c: Node in audio.get_children():
			var p := c as AudioStreamPlayer
			if p != null and String(p.name).begins_with("music_"):
				assert_ne(p.bus, CabinSound.MUTED_BUS, "the music is given back")
	await _free(cabin)


func test_the_owl_is_made_in_code() -> void:
	var owl := CabinSound.owl_call()
	assert_true(owl.get_length() > 2.0, "a full call: hoot, pause, hu-hooo")
	assert_eq(owl.format, AudioStreamWAV.FORMAT_16_BITS)
	var loud := 0
	for i in range(0, owl.data.size() - 1, 400):
		if absi(owl.data.decode_s16(i)) > 2000:
			loud += 1
	assert_true(loud > 20, "it is not silent")


func test_the_backdrop_shows_and_hides_the_cabin() -> void:
	var backdrop := CabinBackdrop.new()
	backdrop.scene.async_load = false
	backdrop.scene.hq = false
	backdrop.scene.forced_tier = "low"
	backdrop.scene.with_sound = false
	backdrop.scene.glide_seconds = 0.2
	backdrop.scene.reduce_motion_override = 0
	tree.root.add_child(backdrop)
	await tree.process_frame
	assert_true(backdrop.scene.built)
	assert_eq(backdrop.mouse_filter, Control.MOUSE_FILTER_IGNORE, "never takes the mouse")
	assert_true(backdrop.viewport.audio_listener_enable_3d, "the cabin's sounds are heard from its camera")
	var got := [false]
	backdrop.arrived.connect(func() -> void: got[0] = true, CONNECT_ONE_SHOT)
	backdrop.glide_to_table()
	assert_true(await _wait_for(got, 3.0), "the backdrop passes arrived on")
	backdrop.visible = false
	assert_false(backdrop.scene.is_active(), "hidden: inactive")
	assert_eq(backdrop.scene.outside.view.render_target_update_mode, SubViewport.UPDATE_DISABLED, "the window view stops drawing")
	backdrop.visible = true
	assert_true(backdrop.scene.is_active())
	await _free(backdrop)


func test_the_cabin_uses_capped_library_files() -> void:
	var kit := CabinKit.new()
	for id: String in CabinScene.texture_ids():
		var p := kit.texture_path(id, "diff")
		assert_false(p.contains("_8k"), "%s is capped at 4K" % id)
	for id: String in CabinScene.model_ids():
		assert_false(kit.model_path(id).contains("_8k"), "%s is capped at 4K" % id)


## Every node under `node` (SubViewports left out) whose name starts with `prefix`.
## (Repeated parts are added with readable names, Herbs, Herbs2..., so a prefix finds them all.)
func _named(node: Node, prefix: String, out: Array[Node]) -> void:
	if String(node.name).begins_with(prefix):
		out.append(node)
	for c: Node in node.get_children():
		if not (c is SubViewport):
			_named(c, prefix, out)


func _count(node: Node, prefix: String) -> int:
	var out: Array[Node] = []
	_named(node, prefix, out)
	return out.size()


func test_the_spec_details_are_in_the_cabin() -> void:
	# docs/data/cabin_spec.json, detail lists: the hunter's things, the hearth's pots, the friends' traces.
	var cabin := _cabin("high")
	assert_not_null(cabin.life, "the cabin's life is built")
	for part: String in ["Door", "PegRail", "Bow", "Quiver", "Stump", "Snowshoes", "Crane", "Kettle", "CoffeePot", "RuleBook", "DustMotes", "Soot"]:
		assert_true(_count(cabin, part) >= 1, part)
	assert_true(_count(cabin, "Herbs") >= 3, "herbs drying from the beam")
	assert_true(_count(cabin, "Steam") >= 5, "steam over the cups, the kettle and the pot")
	assert_true(_count(cabin, "Mini") >= 4, "minis on the board")
	assert_true(_count(cabin, "DiceTrayPersonal") >= 2, "a dice tray at each friend's place")
	assert_true(_count(cabin, "CupRing") >= 3, "cup rings on the oak")
	assert_true(_count(cabin, "WaxDrip") >= 1, "wax run off the candles")
	assert_true(_count(cabin, "Drape") >= 2, "a fur throw and a jacket over the chairs")
	assert_true(cabin.life.shimmers.size() >= 4, "heat shimmer over the flames")
	await _free(cabin)
	var low := _cabin("low")
	assert_eq(low.life.shimmers.size(), 0, "no shimmer on Low")
	assert_eq(_count(low, "DustMotes"), 0, "no dust motes on Low")
	await _free(low)


func test_the_view_is_set_and_only_breathes() -> void:
	var cabin := _cabin()
	var rest := cabin.camera.global_transform
	cabin.set_pointer(Vector2(1.0, -1.0))
	for i in range(30):
		await tree.process_frame
	var moved := cabin.camera.global_position.distance_to(rest.origin) / CabinScene.UNIT
	assert_true(moved < 0.01, "a sub-centimetre drift, no free look (%.4f m)" % moved)
	assert_true(rest.basis.z.angle_to(cabin.camera.global_transform.basis.z) < deg_to_rad(0.2), "the view does not turn toward the pointer")
	await _free(cabin)


func test_the_accents_are_several_takes() -> void:
	var a := CabinSound.owl_call(911)
	var b := CabinSound.owl_call(948)
	assert_ne(a.data, b.data, "two owls are two takes")
	for w: AudioStreamWAV in [CabinSound.creak(5, 0.9, 210.0), CabinSound.creak(41, 0.45, 420.0), CabinSound.log_shift(61)]:
		assert_true(w.get_length() > 0.3, "a full sound")
		var loud := 0
		for i in range(0, w.data.size() - 1, 200):
			if absi(w.data.decode_s16(i)) > 1500:
				loud += 1
		assert_true(loud > 5, "not silent")
	var ids: Array[String] = []
	for e: Array in CabinSound.ACCENTS:
		ids.append(String(e[0]))
	for id: String in ["table.page_turn", "creak.cabin", "log.shift", "creature.wolf_howl"]:
		assert_true(ids.has(id), id)
