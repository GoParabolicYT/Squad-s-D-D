extends TestCase
## Tooltips on everything (owner, 2026-12-06): builds each screen people use at the table and lists every
## control you can click or type in that says nothing on hover. The full list prints to the test log
## ("TOOLTIPS MISSING"), so the UX stream can fill them in; the test fails only when a screen gets WORSE than
## its recorded ceiling (lower a ceiling when you add tooltips, never raise it).
##
## Interactive: buttons of every kind, text fields, sliders and spin boxes, item lists and trees. Not counted:
## scroll bars, a spin box's own text field, and controls inside popups.

## The most controls without a tooltip each screen may have (measured 2026-12-06; only ever lower these).
const CEILING := {
	"PauseMenu (DM)": 0, "PauseMenu (player)": 0,
	"GameTableScreen (practice)": 0, "JoinScreen": 0, "LobbyScreen": 0, "SettingsScreen": 0,
	"HelpLayer": 0, "ActionTree": 0, "HelpBar": 0, "CoachRibbon": 0, "MainMenu": 0,
}

var _made: Array[Node] = []


func after_each() -> void:
	for n in _made:
		if is_instance_valid(n):
			n.queue_free()
	_made.clear()
	await wait_frames(2)


## Interactive controls under `root` without hover text, as "Type 'name' (text) at path".
static func missing(root: Node) -> PackedStringArray:
	var out := PackedStringArray()
	for n: Node in root.find_children("*", "Control", true, false):
		var c := n as Control
		if c == null or not _interactive(c) or _inside_popup(c, root):
			continue
		if c.tooltip_text.strip_edges().is_empty() and not _has_own_tooltip(c):
			var words := ""
			var b := c as BaseButton
			if b != null and b.get("text") is String:
				words = String(b.get("text"))
			var le := c as LineEdit
			if le != null:
				words = le.placeholder_text
			out.append("%s '%s' (%s) at %s" % [c.get_class(), c.name, words.left(40), root.get_path_to(c)])
	return out


static func _interactive(c: Control) -> bool:
	if c is ScrollBar:
		return false
	if c is LineEdit and c.get_parent() is SpinBox:
		return false
	return c is BaseButton or c is LineEdit or c is TextEdit or c is Slider or c is SpinBox or c is ItemList or c is Tree


static func _inside_popup(c: Control, root: Node) -> bool:
	var p := c.get_parent()
	while p != null and p != root:
		if p is Popup:
			return true
		p = p.get_parent()
	return false


## Some widgets explain themselves through a custom tooltip script method (StatLabel, StatButton).
static func _has_own_tooltip(c: Control) -> bool:
	var s := c.get_script() as Script
	return s != null and s.get_script_method_list().any(func(m: Dictionary) -> bool: return String(m.get("name", "")) == "_make_custom_tooltip")


func _check(label: String, root: Node) -> void:
	var list := missing(root)
	print("TOOLTIPS MISSING %s: %d" % [label, list.size()])
	for line: String in list:
		print("  - " + line)
	var ceiling := int(CEILING.get(label, 9999))
	assert_true(list.size() <= ceiling, "%s: %d controls without a tooltip (ceiling %d). First: %s" % [label, list.size(), ceiling, "; ".join(list.slice(0, 5))])


func _add(n: Node) -> Node:
	tree.root.add_child(n)
	_made.append(n)
	return n


func test_the_table_menu_explains_every_entry() -> void:
	for dm: bool in [true, false]:
		var m := PauseMenu.new(dm, true)
		_add(m)
		await wait_frames(1)
		_check("PauseMenu (DM)" if dm else "PauseMenu (player)", m)


func test_the_practice_table() -> void:
	var t := GameTableScreen.new()
	_add(t)
	t.on_enter()
	await wait_frames(3)
	_check("GameTableScreen (practice)", t)


func test_join_and_lobby() -> void:
	var j := JoinScreen.new()
	_add(j)
	await wait_frames(2)
	_check("JoinScreen", j)
	var l := LobbyScreen.new()
	_add(l)
	await wait_frames(2)
	_check("LobbyScreen", l)


func test_the_main_menu() -> void:
	var m := MainMenu.new()
	_add(m)
	m.on_enter()
	await wait_frames(2)
	_check("MainMenu", m)


func test_settings() -> void:
	var s := SettingsScreen.new()
	_add(s)
	s.on_enter()
	await wait_frames(2)
	_check("SettingsScreen", s)


func test_help_itself_explains_everything() -> void:
	var layer := HelpLayer.new("")
	_add(layer)
	await wait_frames(1)
	layer.open_help("whisper")
	layer.toggle_actions()
	await wait_frames(2)
	_check("HelpLayer", layer)
	var t := ActionTree.new()
	t.role = "dm"
	_add(t)
	t.refresh({"role": "dm", "screen": "table"})
	for c: String in ActionCatalog.DM_CATEGORIES:
		t._open[c] = true
	t.refresh({"role": "dm", "screen": "table"})
	await wait_frames(1)
	_check("ActionTree", t)
