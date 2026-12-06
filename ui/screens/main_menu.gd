class_name MainMenu
extends Screen
## The first thing everyone sees. Two big choices, Host (the DM) and Join (everyone else), because those
## are what people come here to do. The rest sits in a quieter row below (Hick's law: fewer equal choices).

var host_tile: Button
var join_tile: Button


func _init() -> void:
	super()
	add_child(Backdrop.new())
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side: String in ["left", "right"]:
		margin.add_theme_constant_override("margin_" + side, UiTokens.SPACE_8 + UiTokens.SPACE_5)
	for side: String in ["top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, UiTokens.SPACE_7)
	add_child(margin)
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	column.add_theme_constant_override("separation", UiTokens.SPACE_4)
	margin.add_child(column)

	var spacer_top := Control.new()
	spacer_top.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(spacer_top)
	column.add_child(label("LANTERN", &"Display"))
	var tagline := label("A table for your D&D group. The DM hosts on their own PC; friends join with a code.", &"Muted", true)
	tagline.custom_minimum_size.x = 520
	column.add_child(tagline)
	var gap := Control.new()
	gap.custom_minimum_size.y = UiTokens.SPACE_4
	column.add_child(gap)

	host_tile = _tile("Host a game", "You're the DM. Your PC runs the table and gives you a join code.", &"table")
	host_tile.name = "Host"
	column.add_child(host_tile)
	join_tile = _tile("Join a game", "Got a code from your DM? Paste it here.", &"join")
	join_tile.name = "Join"
	column.add_child(join_tile)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UiTokens.SPACE_2)
	column.add_child(row)
	for item: Array in [["Characters", &"characters"], ["Content", &"content"], ["Settings", &"settings"]]:
		var b := button(String(item[0]), &"FlatButton", Bus.go.bind(StringName(item[1]), {}))
		b.name = String(item[0])
		row.add_child(b)
	var quit := button("Quit", &"FlatButton", _quit)
	quit.name = "Quit"
	row.add_child(quit)

	var spacer_bottom := Control.new()
	spacer_bottom.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(spacer_bottom)
	column.add_child(label("No accounts and no outside servers: your table runs on your own computers.", &"Caption"))
	column.add_child(label(AppInfo.summary(), &"Caption"))


func default_focus() -> Control:
	return host_tile


func _tile(title_text: String, subtitle: String, target: StringName) -> Button:
	var b := Button.new()
	b.theme_type_variation = &"MenuTile"
	b.custom_minimum_size = Vector2(500, 92)
	b.pressed.connect(Bus.go.bind(target, {}))
	b.tooltip_text = subtitle
	var inner := MarginContainer.new()
	inner.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	inner.add_theme_constant_override("margin_left", UiTokens.SPACE_5)
	inner.add_theme_constant_override("margin_right", UiTokens.SPACE_5)
	b.add_child(inner)
	var text := VBoxContainer.new()
	text.alignment = BoxContainer.ALIGNMENT_CENTER
	text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	text.add_theme_constant_override("separation", UiTokens.SPACE_1)
	inner.add_child(text)
	var heading := label(title_text, &"H3")
	heading.mouse_filter = Control.MOUSE_FILTER_IGNORE
	text.add_child(heading)
	var sub := label(subtitle, &"Muted")
	sub.mouse_filter = Control.MOUSE_FILTER_IGNORE
	text.add_child(sub)
	return b


func _quit() -> void:
	Net.stop()
	get_tree().quit()
