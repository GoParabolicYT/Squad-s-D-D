extends TestCase
## The DM's DJ station (mood fader, calm to boss) and sound effects panel: every button's cue is a sound the
## game really has (a typo would be a silent button at the table), the fader sends one music cue per mood
## change, and both panels are in the command center's registry.

var sent: Array[String] = []


func _sink(cue: String) -> bool:
	sent.append(cue)
	return true


func _known() -> Dictionary:
	var known := {}
	var cat := JsonUtil.read_file("res://assets/audio/audio_catalog.json")
	if cat.ok and cat.value is Dictionary:
		var sounds: Variant = (cat.value as Dictionary).get("sounds", [])
		if sounds is Array:  # a list of {"id", "files", ...}
			for s: Variant in sounds:
				if s is Dictionary:
					known[String((s as Dictionary).get("id", ""))] = true
		elif sounds is Dictionary:
			for k: Variant in (sounds as Dictionary).keys():
				known[String(k)] = true
	var mix := JsonUtil.read_file("res://assets/audio/audio_mix.json")
	if mix.ok and mix.value is Dictionary:
		var m: Dictionary = mix.value
		for k: Variant in (m.get("cues", {}) as Dictionary).keys():
			known[String(k)] = true
		for k: Variant in (m.get("moments", {}) as Dictionary).keys():
			known[String(k)] = true
		for k: Variant in (m.get("music_states", {}) as Dictionary).keys():
			known["music_" + String(k)] = true
	return known


func test_every_sound_effect_button_plays_a_real_sound() -> void:
	var known := _known()
	assert_true(known.size() > 100, "the sound catalog loads")
	var groups := SoundEffectsPanel.groups()
	assert_true(groups.size() >= 5, "doors, weapons, arrows, magic, the place")
	var n := 0
	for g: Variant in groups:
		for c: Variant in (g as Dictionary).get("cues", []):
			var cue := String((c as Dictionary).get("cue", ""))
			n += 1
			assert_true(known.has(cue), "sound effect '%s' (%s) exists" % [cue, String((c as Dictionary).get("label", ""))])
	assert_true(n >= 40, "a full panel of sound effects (%d)" % n)
	for want: String in ["table.door_open", "combat.arrow_hit", "combat.sword_clash", "magic.lightning"]:
		var found := false
		for g: Variant in groups:
			for c: Variant in (g as Dictionary).get("cues", []):
				found = found or String((c as Dictionary).get("cue", "")) == want
		assert_true(found, "the basics are there: %s" % want)


func test_every_dj_mood_and_extra_is_a_real_music_cue() -> void:
	var known := _known()
	for i: int in DjStationPanel.MOODS.size():
		assert_true(known.has(DjStationPanel.cue_for(i)), "mood %d plays %s" % [i, DjStationPanel.cue_for(i)])
	for e: Variant in DjStationPanel.EXTRAS:
		assert_true(known.has(String((e as Array)[1])), "extra %s exists" % String((e as Array)[0]))
	assert_eq(DjStationPanel.cue_for(0), "music_house", "calm is the quiet music")
	assert_eq(DjStationPanel.cue_for(3), "music_combat", "battle is the fight music")


func test_the_fader_sends_one_cue_per_mood_change() -> void:
	sent.clear()
	var dj := DjStationPanel.new()
	dj.sink = _sink
	(Engine.get_main_loop() as SceneTree).root.add_child(dj)
	dj.setup(null)
	await wait_frames(1)
	dj.set_mood(0)
	dj.set_mood(0)
	dj.set_mood(3)
	dj.set_mood(4)
	assert_eq(sent, ["music_house", "music_combat", "music_boss"] as Array[String], "one cue per change, no repeats")
	assert_eq(int(dj.fader.value), 4, "the fader follows the mood buttons")
	assert_true(dj.now_label.text.contains("Boss"))
	dj.fader.value = 1  # a drag: waits a moment, then switches once
	await (Engine.get_main_loop() as SceneTree).create_timer(DjStationPanel.SETTLE_S + 0.2).timeout
	assert_eq(sent.back(), "music_explore", "the fader switches after it settles")
	dj.queue_free()


func test_sound_effects_play_once_per_press() -> void:
	sent.clear()
	var fx := SoundEffectsPanel.new()
	fx.sink = _sink
	(Engine.get_main_loop() as SceneTree).root.add_child(fx)
	fx.setup(null)
	await wait_frames(1)
	assert_true(fx.get_child_count() > 0, "the panel built its buttons")
	fx.play("magic.lightning", "Lightning crackle")
	fx.play("table.door_open", "Door opens")
	assert_eq(sent, ["magic.lightning", "table.door_open"] as Array[String])
	assert_true(fx.last_label.text.contains("Door opens"))
	fx.queue_free()


func test_both_panels_are_in_the_command_center() -> void:
	assert_true(DmPanelRegistry.has(&"dj"), "DJ station registered")
	assert_true(DmPanelRegistry.has(&"sfx"), "sound effects registered")
	assert_false(DmPanelRegistry.is_placeholder(&"dj"))
	var dj := DmPanelRegistry.make(&"dj")
	var fx := DmPanelRegistry.make(&"sfx")
	assert_true(dj is DjStationPanel)
	assert_true(fx is SoundEffectsPanel)
	dj.free()
	fx.free()
