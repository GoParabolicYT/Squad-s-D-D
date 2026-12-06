extends TestCase
## D2-SYS-79: when a hero's turn comes up and nobody is at the table to play it (its player dropped, no
## stand-in), the DM is asked: skip the turn, play it for them, or skip their turns while they're away, so a
## dropped player never stalls the order. Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var screen: CombatScreen


func before_each() -> void:
	s = Kit.store()
	var pc := Kit.pc(s)
	assert_ok(Kit.start(s, [{"character": pc, "init": 20}, {"monster": "goblin", "name": "Goblin", "init": 10}]))


func after_each() -> void:
	if screen != null and is_instance_valid(screen):
		screen.queue_free()
	screen = null
	for d: Node in tree.get_nodes_in_group(Modal.OPEN_GROUP):
		d.queue_free()


func _open(away: bool) -> void:
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload)
	var undo := func() -> Result: return Kit.undo(s)
	var link := CombatLink.new(s, send, {"id": "dm", "role": "dm"}, CombatDice.scripted([]), undo)
	screen = CombatScreen.new()
	screen.params = {"link": link, "play_cue": func(_what: String) -> void: pass}
	screen.away_check = func(_c: Dictionary) -> bool: return away
	tree.root.add_child(screen)
	screen.on_enter()
	await wait_frames(3)


func _dialog() -> ConfirmDialog:
	for d: Node in tree.get_nodes_in_group(Modal.OPEN_GROUP):
		if d is ConfirmDialog and is_instance_valid(d) and not d.is_queued_for_deletion():
			return d as ConfirmDialog
	return null


func test_the_dm_is_asked_and_skips_the_turn() -> void:
	await _open(true)
	var d := _dialog()
	assert_not_null(d, "the DM is asked")
	if d == null:
		return
	d.close(true)
	await wait_frames(2)
	assert_eq(Kit.current_name(s), "Goblin")


func test_skip_while_away_skips_their_later_turns_too() -> void:
	await _open(true)
	var d := _dialog()
	assert_not_null(d)
	if d == null:
		return
	var b := d.find_child("SkipAway", true, false) as Button
	assert_not_null(b)
	if b == null:
		return
	b.pressed.emit()
	await wait_frames(2)
	assert_eq(Kit.current_name(s), "Goblin")
	assert_true(screen.skip_away)
	assert_ok(Kit.run(s, CombatModule.NEXT, {}), "the goblin's turn ends: the hero's comes up")
	await wait_frames(4)
	assert_eq(Kit.current_name(s), "Goblin", "skipped by itself while they're away")


func test_no_question_when_someone_plays_the_hero() -> void:
	await _open(false)
	assert_null(_dialog())
	assert_eq(Kit.current_name(s), "Test Fighter")
