extends TestCase
## The UI building blocks (ui/widgets/, ui/router.gd, the Join screen). Each test builds what it needs
## under the window root and frees it afterwards.

var _made: Array[Node] = []
var _toasts: Array[Dictionary] = []


func before_each() -> void:
	_toasts.clear()
	Bus.toast_requested.connect(_on_toast)


func after_each() -> void:
	Bus.toast_requested.disconnect(_on_toast)
	for n in _made:
		if is_instance_valid(n):
			n.queue_free()
	_made.clear()
	await wait_frames(2)


func _add(n: Node) -> Node:
	tree.root.add_child(n)
	_made.append(n)
	return n


func _on_toast(text: String, kind: StringName, _action_label: String, _action: Callable) -> void:
	_toasts.append({"text": text, "kind": kind})


# ------------------------------------------------------------------------------------------------ StatLabel

func test_a_stat_shows_its_total_and_explains_itself() -> void:
	var s := StatLabel.new()
	_add(s)
	assert_eq(s.text, "–", "nothing to show yet")
	s.breakdown = Breakdown.new("AC").add("base", 10).add("Dex", 3).add("shield", 2)
	assert_eq(s.text, "15")
	assert_eq(s.tooltip_text, "AC 15 = 10 base + 3 Dex + 2 shield")
	var tip: Control = s._make_custom_tooltip("")
	assert_not_null(tip, "a custom tooltip with one row per part")
	if tip != null:
		tip.free()


# ------------------------------------------------------------------------------------------------ NumberField

func test_a_number_field_reads_sums() -> void:
	var f := NumberField.new(0, -999, 999)
	_add(f)
	f.field.text = "=12+3"
	assert_true(f.commit())
	assert_eq(f.value, 15)
	f.field.text = "(8+2)*3"
	f.commit()
	assert_eq(f.value, 30)


func test_a_number_field_keeps_its_value_and_explains_bad_input() -> void:
	var f := NumberField.new(7, -999, 999)
	_add(f)
	f.field.text = "seven"
	assert_false(f.commit())
	assert_eq(f.value, 7)
	assert_eq(f.field.text, "7", "the box shows the kept value again")
	assert_eq(_toasts.size(), 1)
	assert_eq(_toasts[0]["kind"], Bus.WARNING)


func test_a_number_field_clamps_and_says_so() -> void:
	var f := NumberField.new(0, -10, 10)
	_add(f)
	f.field.text = "50"
	assert_true(f.commit())
	assert_eq(f.value, 10)
	assert_eq(_toasts.size(), 1)
	assert_true(String(_toasts[0]["text"]).contains("highest"))


func test_a_number_field_steps_by_one_or_ten() -> void:
	var f := NumberField.new(0, -999, 999)
	_add(f)
	var changes: Array[int] = []
	f.value_changed.connect(func(v: int) -> void: changes.append(v))
	f.nudge(1)
	f.nudge(1, true)
	f.nudge(-1)
	assert_eq(f.value, 10)
	assert_eq(changes, [1, 11, 10] as Array[int])
	f.set_value(10)
	assert_eq(changes.size(), 3, "no signal when nothing changes")


# ------------------------------------------------------------------------------------------------ toasts

func test_toasts_show_and_make_room() -> void:
	var layer := ToastLayer.new()
	_add(layer)
	for i in range(6):
		layer.show_toast("toast %d" % i)
	assert_eq(layer.count(), ToastLayer.MAX_VISIBLE)


func test_a_toast_action_runs_and_closes_the_toast() -> void:
	var layer := ToastLayer.new()
	_add(layer)
	var ran := [false]
	var toast := layer.show_toast("Counter reset.", Bus.SUCCESS, "Undo", func() -> void: ran[0] = true)
	var action := toast.find_child("Action", true, false) as Button
	assert_not_null(action)
	if action != null:
		action.pressed.emit()
	assert_true(bool(ran[0]))
	assert_eq(layer.count(), 0)


func test_toasts_fade_after_their_time() -> void:
	var layer := ToastLayer.new()
	_add(layer)
	layer.show_toast("hello")
	layer.show_toast("careful", Bus.WARNING)
	await wait_frames(2)  # laid out in the corner, away from the mouse
	layer._process(5.0)
	assert_eq(layer.count(), 1, "info goes after 4 s, the warning stays")
	layer._process(2.0)
	assert_eq(layer.count(), 0)


# ------------------------------------------------------------------------------------------------ dialogs

func test_a_confirm_dialog_reports_the_choice() -> void:
	var answers: Array[String] = []
	var d := ConfirmDialog.ask("Leave the table?", "Everyone will be disconnected.", "Leave", true)
	_made.append(d)
	d.confirmed.connect(func() -> void: answers.append("yes"))
	d.cancelled.connect(func() -> void: answers.append("no"))
	assert_true(d.is_top())
	await wait_frames(2)
	assert_true(d.cancel_button.has_focus(), "for a dangerous action, Cancel has the focus")
	d.confirm_button.pressed.emit()
	assert_eq(answers, ["yes"] as Array[String])
	d.close(false)
	assert_eq(answers.size(), 1, "closing twice reports once")


func test_esc_cancels_a_dialog() -> void:
	var d := ConfirmDialog.ask("Reset?", "", "Reset")
	_made.append(d)
	var answers: Array[String] = []
	d.cancelled.connect(func() -> void: answers.append("no"))
	var esc := InputEventAction.new()
	esc.action = &"ui_cancel"
	esc.pressed = true
	d._input(esc)
	assert_eq(answers, ["no"] as Array[String])


# ------------------------------------------------------------------------------------------------ router

func test_the_router_stacks_screens_and_goes_back() -> void:
	var r := Router.new()
	_add(r)
	r.register(&"a", func() -> Screen: return Screen.new())
	r.register(&"b", func() -> Screen: return Screen.new(), {"title": "B"})
	assert_true(r.go(&"a"))
	assert_true(r.go(&"b", {"extra": 1}))
	assert_false(r.go(&"b"), "the same screen twice is ignored (double clicks)")
	assert_eq(r.depth(), 2)
	assert_eq(r.current().params, {"title": "B", "extra": 1}, "defaults merged with what the caller gave")
	assert_true(r.back())
	assert_eq(r.current_id(), &"a")
	assert_false(r.back(), "nothing below the first screen")
	assert_false(bool(expect_errors(func() -> bool: return r.go(&"missing"))), "an unknown screen is reported, not opened")


# ------------------------------------------------------------------------------------------------ join screen

func test_the_join_box_accepts_a_code_however_it_is_pasted() -> void:
	var j := JoinScreen.new()
	_add(j)
	var c: InviteCode = InviteCode.create("203.0.113.7", InviteCode.DEFAULT_PORT, PackedByteArray([1, 2, 3, 4])).value
	for pasted: String in [c.text().to_lower(), c.text().replace("-", " "), c.invite_message()]:
		j.set_code_text(pasted)
		assert_eq(j.state, JoinScreen.State.VALID, pasted)
		assert_eq(j.field.text, c.text(), "tidied into the standard form")
		assert_false(j.join_button.disabled)


func test_the_join_box_is_gentle_while_typing_and_clear_about_typos() -> void:
	var j := JoinScreen.new()
	_add(j)
	assert_eq(j.state, JoinScreen.State.EMPTY)
	assert_true(j.join_button.disabled)
	j.set_code_text("235G-0W8")
	assert_eq(j.state, JoinScreen.State.TYPING)
	assert_true(j.status.text.begins_with("Keep going"))
	j.set_code_text("235G-0W87-9H0M-WN11")
	assert_eq(j.state, JoinScreen.State.INVALID)
	assert_true(j.status.text.contains("Copy it again"))
	j.try_join()
	assert_false(j.notice.visible, "an invalid code never gets as far as joining")
	j.set_code_text(InviteCode.EXAMPLE)
	j.try_join()
	assert_true(j.notice.visible)


# ------------------------------------------------------------------------------------------------ diagnostics

func test_the_diagnostics_overlay_reports_the_basics() -> void:
	var d := DiagnosticsOverlay.new()
	_add(d)
	var text := "\n".join(d.lines())
	assert_true(text.contains("fps"))
	assert_true(text.contains("Log:"))
	assert_true(text.contains("Not hosting"))
	d.toggle()
	assert_true(d.visible)
	d.toggle()
	assert_false(d.visible)
