extends TestCase
## AudioDirector (game/audio/audio_director.gd): buses, one-shots, music crossfades, ambience layers,
## stings that duck, bus volumes and mute. Fades run 100x faster here (time_scale).

var director: AudioDirector
var _saved_db: Dictionary[String, float] = {}


func before_each() -> void:
	for bus: String in ["Master", "Music", "Ambience", "Effects", "Interface", "Dice"]:
		var idx := AudioServer.get_bus_index(bus)
		if idx != -1:
			_saved_db[bus] = AudioServer.get_bus_volume_db(idx)
	director = AudioDirector.new()
	director.time_scale = 0.01
	tree.root.add_child(director)


func after_each() -> void:
	director.queue_free()
	await wait_frames(2)
	AudioServer.set_bus_mute(0, false)
	for bus: String in _saved_db:
		var idx := AudioServer.get_bus_index(bus)
		if idx != -1:
			AudioServer.set_bus_volume_db(idx, _saved_db[bus])
			AudioServer.set_bus_mute(idx, false)


## Waits some time and then some frames: timers fire before tweens step in a frame, so on a busy machine a
## (time-scaled) fade can lag a frame behind a timer.
func _wait(seconds: float) -> void:
	await tree.create_timer(seconds).timeout
	await wait_frames(3)


func _children_named(prefix: String) -> Array[Node]:
	var out: Array[Node] = []
	for c: Node in director.get_children():
		if String(c.name).begins_with(prefix) and not c.is_queued_for_deletion():
			out.append(c)
	return out


func test_it_makes_the_buses_and_a_master_limiter() -> void:
	for bus: String in ["Music", "Ambience", "Effects", "Interface", "Dice"]:
		assert_ne(AudioServer.get_bus_index(bus), -1, "bus %s exists" % bus)
	assert_eq(String(AudioServer.get_bus_send(AudioServer.get_bus_index("Dice"))), "Effects", "dice mix inside Effects")
	var has_limiter := false
	for i in range(AudioServer.get_bus_effect_count(0)):
		has_limiter = has_limiter or AudioServer.get_bus_effect(0, i) is AudioEffectHardLimiter
	assert_true(has_limiter, "Master has a limiter")
	var before := AudioServer.bus_count
	director.ensure_buses()
	assert_eq(AudioServer.bus_count, before, "running it again adds nothing")


func test_one_shots_play_flat_or_in_3d_and_unknown_ids_are_refused() -> void:
	assert_true(director.play_sfx("dice.roll"))
	# Right after, before anything else loads: on a loaded machine the 3D play below can outlast the 30 ms gap.
	assert_false(director.play_sfx("dice.roll"), "the same sound twice in one instant is skipped")
	assert_true(director.last_path.begins_with("res://assets/audio/sfx/dice/dice_roll_"))
	assert_true(director.play_ui("ui.click"))
	assert_true(director.play(&"dice.land", Vector3(1, 0, 2)), "a moment name resolves to its sound")
	var placed := false
	for c: Node in _children_named("sfx_dice_settle"):
		placed = placed or c is AudioStreamPlayer3D
	assert_true(placed, "a position makes a 3D player")
	assert_false(director.play("no.such.sound"), "unknown ids are refused (with a warning, not an error)")
	assert_eq(director.resolve("damage.fire"), PackedStringArray(["magic.fire"]))
	# the dice tray's outcome reveals (game/dice/data/dice_feel.json "outcome"/"cues") all have a sound
	for cue: String in ["roll.success", "roll.fail", "roll.nat20", "roll.nat1"]:
		assert_eq(director.resolve(cue), PackedStringArray(["dice." + cue.replace(".", "_")]), cue + " sounds")


func test_variants_rotate_without_repeating() -> void:
	var seen: Dictionary[String, bool] = {}
	var last := ""
	for i in range(12):
		director._last_ms.clear()
		assert_true(director.play_sfx("combat.sword_swing"))
		assert_ne(director.last_path, last, "never the same take twice running")
		last = director.last_path
		seen[last] = true
	assert_true(seen.size() >= 3, "several takes get used")
	director.stop_all()


func test_music_crossfades_between_states() -> void:
	assert_true(director.set_music(&"menu"))
	assert_eq(director.music_state, &"menu")
	assert_eq(director.music_track(), "music.menu")
	await _wait(0.1)
	var players := _children_named("music_")
	assert_eq(players.size(), 1)
	var p: AudioStreamPlayer = players[0]
	assert_true(p.playing, "menu music plays")
	assert_true(p.volume_db > -1.0, "and has faded all the way in (%.1f dB)" % p.volume_db)
	assert_true((p.stream as AudioStreamOggVorbis).loop, "music loops")
	assert_true(director.set_music(&"combat"))
	assert_true(director.set_music(&"combat"), "the same state again is fine")
	await _wait(0.12)
	players = _children_named("music_")
	assert_eq(players.size(), 1, "the old track faded out and was freed")
	assert_eq(String(players[0].name), "music_music_combat")
	assert_true(director.set_music(&"explore"))
	var first := director.music_track()
	director.set_music(&"town")
	director.set_music(&"explore")
	assert_ne(director.music_track(), first, "explore alternates between its two beds")
	assert_false(director.set_music(&"disco"), "unknown states are refused")
	assert_true(director.set_music(&"silence"))
	await _wait(0.12)
	assert_eq(_children_named("music_").size(), 0, "silence stops the music")


func test_ambience_layers_fade_in_and_out() -> void:
	director.set_ambience(["amb.rain_light", "amb.campfire"] as Array[String])
	await _wait(0.1)
	assert_eq(_children_named("amb_").size(), 2)
	assert_eq(director.ambience_ids().size(), 2)
	director.set_ambience(["amb.campfire"] as Array[String])
	await _wait(0.1)
	var left := _children_named("amb_")
	assert_eq(left.size(), 1)
	assert_eq(String(left[0].name), "amb_amb_campfire")
	assert_true(director.set_ambience_scene("storm"))
	await _wait(0.1)
	assert_eq(director.ambience_ids(), PackedStringArray(["amb.storm"]))
	director.set_ambience([] as Array[String])
	await _wait(0.1)
	assert_eq(_children_named("amb_").size(), 0)


func test_stings_duck_the_music_and_let_it_back() -> void:
	director.set_music(&"town")
	await _wait(0.05)
	assert_true(director.play_sting("sting.victory"))
	# Step the duck by hand: on a loaded machine one frame can outlast the whole (time-scaled) duck, so
	# waiting real time made this flaky in full runs.
	director._duck_tween.custom_step(0.01)
	assert_true(director.duck_db() < -6.0, "the music ducks under the sting (%.1f dB)" % director.duck_db())
	director._duck_tween.custom_step(10.0)
	assert_almost(director.duck_db(), 0.0, 0.01, "and comes back afterwards")
	assert_true(director.play(&"character.level_up"), "a moment can be a sting")


func test_bus_volumes_and_mute() -> void:
	director.set_bus_volume_linear(&"Music", 0.5)
	assert_almost(AudioServer.get_bus_volume_db(AudioServer.get_bus_index("Music")), linear_to_db(0.5), 0.01)
	assert_almost(director.get_bus_volume_linear(&"Music"), 0.5, 0.001)
	director.set_bus_volume_linear(&"Interface", 0.0)
	assert_true(AudioServer.is_bus_mute(AudioServer.get_bus_index("Interface")), "zero mutes the bus")
	director.set_bus_volume_linear(&"Interface", 1.0)
	assert_false(AudioServer.is_bus_mute(AudioServer.get_bus_index("Interface")))
	director.mute_all(true)
	assert_true(director.is_muted())
	director.mute_all(false)
	assert_false(director.is_muted())
