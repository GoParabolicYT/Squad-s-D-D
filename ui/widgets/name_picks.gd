class_name NamePicks
extends HFlowContainer
## One-tap name chips: the table's usual players, offered wherever a name is typed (Join, the lobby's You
## card). Picking a chip only fills the name in: the name field stays free text.
##
## The names live in a local file on this PC, <user folder>/roster_defaults.json (AppPaths.root(), so every
## --profile has its own and tests never see the real one), never in the project: the repo is public.
## {"players": ["…", …], "dm": "…"}. Without the file the chips are placeholders ("Player 1".."Player 4",
## the DM "DM"). "Edit names…" changes this PC's list (up to six players, the DM's name).
##
## Names someone at the table already uses are dimmed and marked "in use", not hidden: picking one anyway is
## allowed (the lobby adds "(2)").

signal picked(name: String)

const FILE := "roster_defaults.json"
const PLACEHOLDER_PLAYERS := 4
const MAX_PLAYERS := 6
const MAX_NAME := 32
const DM_PLACEHOLDER := "DM"

## Name -> its chip.
var chips: Dictionary[String, Button] = {}
var edit_button: Button
var in_use: PackedStringArray = []


func _init() -> void:
	name = "NamePicks"
	add_theme_constant_override(&"h_separation", UiTokens.SPACE_1)
	add_theme_constant_override(&"v_separation", UiTokens.SPACE_1)
	refresh()


## The file's path on this PC.
static func path() -> String:
	return AppPaths.root() + FILE


## {"players": PackedStringArray, "dm": String, "from_file": bool}. Placeholders when there's no file.
static func defaults() -> Dictionary:
	var players := PackedStringArray()
	var dm := ""
	var from_file := false
	if FileAccess.file_exists(path()):
		var r := JsonUtil.read_file(path())
		if r.ok and r.value is Dictionary:
			var d: Dictionary = r.value
			var raw: Variant = d.get("players", [])
			if raw is Array:
				for p: Variant in raw as Array:
					var n := _clean(str(p))
					if not n.is_empty() and not players.has(n) and players.size() < MAX_PLAYERS:
						players.append(n)
			dm = _clean(str(d.get("dm", "")))
			from_file = not players.is_empty() or not dm.is_empty()
	if players.is_empty():
		for i in PLACEHOLDER_PLAYERS:
			players.append("Player %d" % (i + 1))
	if dm.is_empty():
		dm = DM_PLACEHOLDER
	return {"players": players, "dm": dm, "from_file": from_file}


## Saves this PC's list (blank names dropped). An empty list and no DM name removes the file.
static func save(players: PackedStringArray, dm: String) -> Result:
	var keep := PackedStringArray()
	for p: String in players:
		var n := _clean(p)
		if not n.is_empty() and not keep.has(n) and keep.size() < MAX_PLAYERS:
			keep.append(n)
	var dm_name := _clean(dm)
	if keep.is_empty() and dm_name.is_empty():
		if FileAccess.file_exists(path()):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path()))
		return Result.success(null)
	return AtomicFile.write_json(path(), {"players": Array(keep), "dm": dm_name})


static func _clean(raw: String) -> String:
	var out := ""
	for ch: String in raw.strip_edges():
		if ch.unicode_at(0) >= 32:
			out += ch
	return out.strip_edges().left(MAX_NAME)


## Rebuilds the chips from this PC's list.
func refresh() -> void:
	for c: Node in get_children():
		remove_child(c)
		c.queue_free()
	chips.clear()
	for n: String in defaults()["players"]:
		var b := Screen.button(n, &"FlatButton", func() -> void: _pick(n))
		b.name = "Pick_" + str(chips.size() + 1)
		b.focus_mode = Control.FOCUS_NONE  # the name field keeps the keyboard
		b.add_theme_font_size_override(&"font_size", UiTokens.SIZE_SMALL)
		add_child(b)
		chips[n] = b
	edit_button = Screen.button("Edit names…", &"FlatButton", open_editor)
	edit_button.name = "EditNames"
	edit_button.focus_mode = Control.FOCUS_NONE
	edit_button.add_theme_font_size_override(&"font_size", UiTokens.SIZE_SMALL)
	edit_button.modulate = Color(1, 1, 1, 0.7)
	edit_button.tooltip_text = "Change the names offered here. They're kept on this PC only."
	add_child(edit_button)
	mark_in_use(in_use)


## Dims the names already taken at the table (case doesn't matter), without hiding them.
func mark_in_use(names: PackedStringArray) -> void:
	in_use = names
	var taken := {}
	for n: String in names:
		taken[n.strip_edges().to_lower()] = true
	for n: String in chips:
		var b := chips[n]
		var used := taken.has(n.to_lower())
		b.modulate = Color(1, 1, 1, 0.45) if used else Color.WHITE
		b.tooltip_text = ("%s is already at this table: picking it anyway makes you \"%s (2)\"." % [n, n]) if used else "Use the name %s." % n


func _pick(n: String) -> void:
	picked.emit(n)


## The list editor: up to six players and the DM's name, saved on this PC.
func open_editor() -> Modal:
	var d := defaults()
	var m := Modal.new()
	m.name = "EditNames"
	m.set_title("Names to offer")
	m.set_message("The people who usually play, as one-tap choices when someone types a name. Kept on this PC only. Anyone can still type any name.")
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override(&"h_separation", UiTokens.SPACE_3)
	grid.add_theme_constant_override(&"v_separation", UiTokens.SPACE_2)
	m.body.add_child(grid)
	var fields: Array[LineEdit] = []
	var players: PackedStringArray = d["players"]
	for i in MAX_PLAYERS:
		grid.add_child(Screen.label("Player %d" % (i + 1), &"Caption"))
		var f := LineEdit.new()
		f.name = "Player%d" % (i + 1)
		f.max_length = MAX_NAME
		f.custom_minimum_size.x = 260
		f.placeholder_text = "(optional)" if i >= PLACEHOLDER_PLAYERS else "Name"
		if bool(d["from_file"]) and i < players.size():
			f.text = players[i]
		grid.add_child(f)
		fields.append(f)
	grid.add_child(Screen.label("DM", &"Caption"))
	var dm_field := LineEdit.new()
	dm_field.name = "DmName"
	dm_field.max_length = MAX_NAME
	dm_field.placeholder_text = DM_PLACEHOLDER
	dm_field.text = String(d["dm"]) if bool(d["from_file"]) and String(d["dm"]) != DM_PLACEHOLDER else ""
	dm_field.tooltip_text = "The name Host a game fills in for the DM."
	grid.add_child(dm_field)
	var ok := m.add_button("Save", true, &"PrimaryButton", true)
	m.add_button("Cancel", false)
	ok.pressed.connect(func() -> void:
		var names := PackedStringArray()
		for f: LineEdit in fields:
			names.append(f.text)
		var r := NamePicks.save(names, dm_field.text)
		if not r.ok:
			Bus.toast(r.message, Bus.WARNING)
		refresh())
	m.open()
	return m
