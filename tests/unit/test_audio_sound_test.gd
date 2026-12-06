extends TestCase
## The Sound Test screen (game/audio/sound_test.tscn) builds a button for every sound and drives its
## own AudioDirector when there's no `Audio` autoload.


func test_the_sound_test_lists_every_sound_and_plays_them() -> void:
	var scene: PackedScene = load("res://game/audio/sound_test.tscn")
	var screen: Control = scene.instantiate()
	tree.root.add_child(screen)
	await wait_frames(2)
	var director: AudioDirector = screen.get("director")
	assert_not_null(director, "it has a director")
	director.time_scale = 0.01
	var buttons: Array[Button] = []
	_collect_buttons(screen, buttons)
	var sfx_count := 0
	for cat: String in ["ui", "dice", "table", "combat", "foot", "magic", "moment", "creature", "foley", "spot"]:
		sfx_count += director.sound_ids(cat).size()
	assert_true(buttons.size() >= sfx_count, "a button per sound at least (%d buttons, %d sounds)" % [buttons.size(), sfx_count])
	# Listen for the dice sound itself: with the Audio autoload live, UI feedback also plays a click on
	# every press, so "the last sound played" isn't necessarily the dice.
	var heard: Array[String] = []
	var on_played := func(id: String, _path: String) -> void: heard.append(id)
	director.played.connect(on_played)
	var played := 0
	for b: Button in buttons:
		if b.tooltip_text.begins_with("dice.roll\n"):
			b.pressed.emit()
			played += 1
	director.played.disconnect(on_played)
	assert_eq(played, 1, "the dice roll button is there")
	assert_has(heard, "dice.roll", "and pressing it plays a dice roll")
	screen.queue_free()
	await wait_frames(2)


func _collect_buttons(n: Node, out: Array[Button]) -> void:
	for c: Node in n.get_children():
		if c is Button:
			out.append(c as Button)
		_collect_buttons(c, out)
