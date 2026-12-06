class_name CreditsView
extends VBoxContainer
## Credits and licences, as the licences require: the rules content (SRD 5.1, CC-BY-4.0), each dice pack
## (CC-BY-4.0, via Sketchfab) and the software Lantern is built on. The words come from the packs
## themselves and ui/theme/credits.json, so a new dice pack or content pack credits itself.

const DATA := "res://ui/theme/credits.json"


func _init() -> void:
	name = "Credits"
	add_theme_constant_override(&"separation", UiTokens.SPACE_3)


func _ready() -> void:
	var data := _data()
	add_child(Screen.label("CREDITS AND LICENCES", &"Banner"))
	var made_by: Variant = data.get("made_by", [])
	if made_by is Array and not (made_by as Array).is_empty():
		_section("Made by")
		for line: Variant in made_by:
			add_child(Screen.label(String(line), &"", true))
	_section("Rules content")
	var rules := rules_attributions(data)
	if rules.is_empty():
		add_child(Screen.label("No rules content is loaded.", &"Muted"))
	for text in rules:
		add_child(Screen.label(text, &"", true))
	_section("Dice")
	var dice := dice_credits(String(data.get("dice_packs", "")))
	if dice.is_empty():
		add_child(Screen.label("No dice packs are installed.", &"Muted"))
	for d in dice:
		_entry(String(d["title"]), "by %s · %s, via Sketchfab" % [d["author"], d["license"]], String(d["source"]))
	_section("Built with")
	for s: Variant in data.get("software", []):
		var e := s as Dictionary
		_entry(String(e.get("name", "")), "by %s · %s licence" % [e.get("by", ""), e.get("license", "")], String(e.get("url", "")))


## Every content pack's attribution; the SRD's own notice when no pack has one (or none are loaded).
static func rules_attributions(data: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var tree := Engine.get_main_loop() as SceneTree
	var content := tree.root.get_node_or_null(^"Content") if tree != null else null
	if content != null:
		var lib: Variant = content.get(&"library")
		if lib is Object and (lib as Object).has_method(&"attributions"):
			out = (lib as Object).call(&"attributions") as PackedStringArray
	if out.is_empty():
		var path := String(data.get("srd_fallback", ""))
		if not path.is_empty() and FileAccess.file_exists(path):
			for para in FileAccess.get_file_as_string(path).split("\n\n"):
				var text := para.strip_edges()
				if not text.is_empty() and not text.begins_with("#"):
					out.append(text)
	return out


## {"title", "author", "license", "source"} for every dice pack that names an author, sorted by title.
static func dice_credits(folder: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if folder.is_empty() or not DirAccess.dir_exists_absolute(folder):
		return out
	for file in DirAccess.get_files_at(folder):
		if not file.ends_with(".json"):
			continue
		var r := JsonUtil.read_file(folder.path_join(file))
		if not r.ok or not (r.value is Dictionary):
			continue
		var pack := r.value as Dictionary
		if String(pack.get("author", "")).is_empty():
			continue
		out.append({"title": String(pack.get("title", file.get_basename())), "author": String(pack["author"]),
			"license": String(pack.get("license", "")), "source": String(pack.get("source", ""))})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return String(a["title"]) < String(b["title"]))
	return out


static func _data() -> Dictionary:
	var r := JsonUtil.read_file(DATA)
	return r.value as Dictionary if r.ok and r.value is Dictionary else {}


func _section(title_text: String) -> void:
	var h := Screen.label(title_text, &"H3")
	h.custom_minimum_size.y = 34
	h.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	add_child(h)


func _entry(title_text: String, line: String, url: String) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", UiTokens.SPACE_3)
	var words := VBoxContainer.new()
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.add_theme_constant_override(&"separation", 0)
	words.add_child(Screen.label(title_text))
	words.add_child(Screen.label(line, &"Muted", true))
	row.add_child(words)
	if not url.is_empty():
		var link := Screen.button("Open page", &"FlatButton", func() -> void: OS.shell_open(url))
		link.tooltip_text = url
		link.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(link)
	add_child(row)
