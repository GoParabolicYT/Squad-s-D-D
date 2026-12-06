class_name MainMenu
extends Screen
## The first thing everyone sees: a night scene with a gilt banner hanging on the left. Two big choices,
## Host (the DM) and Join (everyone else), because those are what people come here to do; the rest is a
## quieter list below (Hick's law: fewer equal choices). The banner's contents arrive one after another,
## and a "table tip" in the corner teaches the shortcuts while people wait for their group.

const TIP_SECONDS := 9.0
const TILE_MIN_HEIGHT := 72.0  # Host and Join tiles: a title and a one-line description; taller when it wraps

var host_tile: Button
var join_tile: Button
var banner: PanelContainer
var _column: VBoxContainer
var _continue: MenuItemButton
var _continue_id := ""
var _tip: Label
var _tip_index := 0
var _tip_timer: Timer
var _entered := false
## What stands behind the banner, chosen by Settings ▸ Graphics ▸ Main menu background (display/menu_background):
## the 3D hunting cabin (CabinBackdrop, ui/theme/cabin/) or the 2D night sky (MenuBackdrop). "auto" is the cabin
## unless Base quality is Low. Changing either setting swaps it at once (the menu waits under the settings screen).
var backdrop: Control
## The cabin when it is the backdrop (Host and Join glide its camera to the table first), else null.
var cabin: CabinBackdrop
var _swap_pending := false


## "cabin" or "sky" for a menu_background choice and a Base quality.
static func background_for(choice: String, quality: String) -> String:
	match choice:
		"cabin", "sky":
			return choice
	return "sky" if quality == "low" else "cabin"


## True when the menu shows the 3D cabin with the current settings.
static func uses_cabin() -> bool:
	return background_for(String(Settings.get_value("display/menu_background")), String(Settings.get_value("graphics/quality"))) == "cabin"


func _init() -> void:
	super()
	_build_backdrop()

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_theme_constant_override("margin_left", UiTokens.SPACE_8)
	# 16 px above and below, not 32: with Continue showing, the banner needs 714 of the 720 px a 1280 x 720
	# room has (D2-UI-01; tools/dev/host_path_probe.gd reports any screen that outgrows it).
	margin.add_theme_constant_override("margin_top", UiTokens.SPACE_4)
	margin.add_theme_constant_override("margin_bottom", UiTokens.SPACE_4)
	margin.add_theme_constant_override("margin_right", UiTokens.SPACE_6)
	add_child(margin)

	# The banner: a gilt-edged hanging panel.
	banner = PanelContainer.new()
	banner.name = "Banner"
	banner.theme_type_variation = &"Ornate"
	banner.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	banner.custom_minimum_size.x = 520
	margin.add_child(banner)
	# Sized to fit the smallest window Lantern allows (1280 x 720) without scrolling.
	_column = VBoxContainer.new()
	_column.add_theme_constant_override("separation", UiTokens.SPACE_2)
	banner.add_child(_column)
	banner.add_child(OrnateFrame.new(true))

	_column.add_child(_spacer(true))
	var mark := label("LANTERN", &"Display")
	mark.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_column.add_child(mark)
	var tagline := label("A TABLE FOR YOUR ADVENTURING PARTY", &"Banner")
	tagline.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_column.add_child(tagline)
	_column.add_child(OrnateDivider.new())

	# Hosting starts from the campaign library (Phase 2): pick, continue or create one, then set the table.
	host_tile = _tile("Host a game", "You're the DM: set up a table, share a code.", &"campaigns",
		"You're the DM. Pick or start a campaign, set up your table, and share a join code.")
	host_tile.name = "Host"
	_column.add_child(host_tile)
	join_tile = _tile("Join a game", "Got a code from your DM? Paste it here.", &"join")
	join_tile.name = "Join"
	_column.add_child(join_tile)

	_column.add_child(OrnateDivider.new(false, UiTokens.GOLD_DEEP))
	var items := VBoxContainer.new()
	items.add_theme_constant_override("separation", 0)
	_column.add_child(items)
	# Filled in on_enter: the campaign library can change while we're away (a campaign made or deleted).
	_continue = MenuItemButton.new("Continue")
	_continue.name = "Continue"
	_continue.visible = false
	_continue.tooltip_text = "Open it and set up tonight's table"
	_continue.pressed.connect(func() -> void: _continue_campaign(_continue_id))
	items.add_child(_continue)
	# [label, route, node name, tooltip]: the node names stay stable for tests and tours.
	for item: Array in [["Characters", &"characters", "Characters", "Make, edit and level up heroes."],
			["Compendium", &"content", "Content", "Look up rules, spells, monsters and items."],
			["Homebrew", &"homebrew", "Homebrew", "Make your own monsters, spells and items."],
			["Practice table", &"table", "Demo table", "Try the table on your own, no players needed."],
			["Settings", &"settings", "Settings", "Graphics, sound, controls and accessibility."]]:
		var b := MenuItemButton.new(String(item[0]))
		b.name = String(item[2])
		b.tooltip_text = String(item[3])
		b.pressed.connect(Bus.go.bind(StringName(item[1]), {}))
		items.add_child(b)
	var quit := MenuItemButton.new("Quit")
	quit.name = "Quit"
	quit.tooltip_text = "Close Lantern."
	quit.pressed.connect(_quit)
	items.add_child(quit)
	_column.add_child(_spacer(true))

	_build_tip()


func on_enter() -> void:
	_refresh_continue()
	_entrance()
	var audio := get_node_or_null(^"/root/Audio")
	if audio != null and audio.has_method(&"set_music"):
		audio.call(&"set_music", &"menu")


func on_resume() -> void:
	_refresh_continue()
	if cabin != null:
		cabin.return_to_room()
	var audio := get_node_or_null(^"/root/Audio")
	if audio != null and audio.has_method(&"set_music"):
		audio.call(&"set_music", &"menu")


func _ready() -> void:
	if not Settings.changed.is_connected(_on_setting_changed):
		Settings.changed.connect(_on_setting_changed)


## Host and Join: with the cabin, its camera glides to the table first and the screen changes when it arrives;
## with the night sky (or a cabin still loading) they go straight there.
func _go_to_table(target: StringName) -> void:
	if cabin == null or not cabin.scene.built or not cabin.is_visible_in_tree():
		Bus.go(target, {})
		return
	if cabin.scene.gliding:
		return
	cabin.arrived.connect(Bus.go.bind(target, {}), CONNECT_ONE_SHOT)
	cabin.glide_to_table()


## The cabin or the night sky, from the settings; first in the tree, so the banner draws over it.
func _build_backdrop() -> void:
	if uses_cabin():
		cabin = CabinBackdrop.new()
		backdrop = cabin
	else:
		cabin = null
		backdrop = MenuBackdrop.new()  # the night scene: the lantern in the arcane circle over the castle
	add_child(backdrop)
	move_child(backdrop, 0)


func _on_setting_changed(key: String, _value: Variant) -> void:
	if key != "display/menu_background" and key != "graphics/quality":
		return
	if not _swap_pending:
		_swap_pending = true
		_swap_backdrop.call_deferred()   # a preset sets several keys at once: one swap for them all


## Rebuilds the backdrop when the settings now ask for the other one (or the cabin for a new quality tier).
func _swap_backdrop() -> void:
	_swap_pending = false
	if not is_instance_valid(backdrop):
		return
	var want_cabin := uses_cabin()
	if want_cabin == (cabin != null) and (cabin == null or cabin.scene.tier() == cabin.scene.current_tier()):
		return
	backdrop.queue_free()
	remove_child(backdrop)
	_build_backdrop()


func default_focus() -> Control:
	return host_tile


## "Continue “<name>”" for the last campaign played; hidden when there's none to open.
func _refresh_continue() -> void:
	var last := _last_campaign()
	_continue_id = String(last.get("id", ""))
	_continue.visible = not _continue_id.is_empty()
	if _continue.visible:
		_continue.text = "Continue “%s”" % String(last.get("name", "your campaign"))
		_continue.tooltip_text = "Open it and set up tonight's table"


## The most recently played campaign that can be opened, or {} (no Vault, or nothing saved yet).
func _last_campaign() -> Dictionary:
	if not is_inside_tree():
		return {}
	var vault := get_node_or_null(^"/root/Vault")
	if vault == null or not vault.has_method(&"list_campaigns"):
		return {}
	var list: Array = vault.call(&"list_campaigns")
	for c: Variant in list:
		var entry := c as Dictionary
		if String(entry.get("problem", "")).is_empty():
			return entry
	return {}


func _continue_campaign(campaign_id: String) -> void:
	var vault := get_node_or_null(^"/root/Vault")
	if vault == null:
		return
	var r: Result = vault.call(&"open_campaign", campaign_id)
	if not r.ok:
		Bus.toast(r.message, Bus.WARNING)
		Bus.go(&"campaigns")
		return
	Bus.go(&"host", {"campaign_id": campaign_id})


# ------------------------------------------------------------------------------------------------ building

## A big choice: its title and a one-line description (the menu has about 6 px of height to spare with Continue
## showing, so a description that wraps makes the menu too tall for 1280 x 720); `tip` is the longer hover text.
func _tile(title_text: String, subtitle: String, target: StringName, tip: String = "") -> Button:
	var b := Button.new()
	b.theme_type_variation = &"MenuTile"
	b.custom_minimum_size = Vector2(0, TILE_MIN_HEIGHT)  # grows to fit its words, below
	b.pressed.connect(_go_to_table.bind(target))
	b.tooltip_text = tip if not tip.is_empty() else subtitle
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
	var sub := label(subtitle, &"Muted", true)
	sub.mouse_filter = Control.MOUSE_FILTER_IGNORE
	text.add_child(sub)
	# A Button doesn't grow with its children, so a description that wraps to two lines (150 % on 1080p, a
	# narrower banner) would run past the tile's edge: keep the tile as tall as its words need.
	var fit := func() -> void:
		var need := maxf(TILE_MIN_HEIGHT, inner.get_combined_minimum_size().y)
		if not is_equal_approx(b.custom_minimum_size.y, need):
			b.custom_minimum_size.y = need
	inner.minimum_size_changed.connect(fit)
	inner.resized.connect(fit)
	return b


## A rotating tip in the bottom-right corner: shortcuts and how the table works (never campaign content).
func _build_tip() -> void:
	var anchor := MarginContainer.new()
	anchor.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	anchor.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	anchor.grow_vertical = Control.GROW_DIRECTION_BEGIN
	anchor.add_theme_constant_override("margin_right", UiTokens.SPACE_6)
	anchor.add_theme_constant_override("margin_bottom", UiTokens.SPACE_6)
	anchor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(anchor)
	var stack := VBoxContainer.new()
	stack.add_theme_constant_override("separation", UiTokens.SPACE_3)
	anchor.add_child(stack)
	var card := PanelContainer.new()
	card.name = "Tip"
	card.theme_type_variation = &"Sunken"
	card.custom_minimum_size.x = 400
	card.modulate = Color(1, 1, 1, 0.92)
	stack.add_child(card)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", UiTokens.SPACE_1)
	card.add_child(col)
	col.add_child(label("TABLE TIP", &"Banner"))
	_tip = label(_tips()[0], &"Muted", true)
	_tip.custom_minimum_size.x = 360
	col.add_child(_tip)
	# What Lantern is, and its version, quietly under the tip.
	var about := label("No accounts and no outside servers: your table runs on your own computers.\n" + AppInfo.summary(), &"Caption", true)
	about.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	about.custom_minimum_size.x = 400
	stack.add_child(about)
	var credits := button("About and credits", &"FlatButton", Bus.go.bind(&"settings", {"tab": "About"}))
	credits.name = "Credits"
	credits.tooltip_text = "The rules content, dice and software Lantern is built with, and their licences."
	credits.size_flags_horizontal = Control.SIZE_SHRINK_END
	credits.custom_minimum_size.y = 32
	stack.add_child(credits)
	_tip_timer = Timer.new()
	_tip_timer.wait_time = TIP_SECONDS
	_tip_timer.timeout.connect(_next_tip)
	_tip_timer.autostart = true
	add_child(_tip_timer)


func _tips() -> PackedStringArray:
	return PackedStringArray([
		"Esc always goes back. During a game it opens the table menu.",
		"%s switches between a window and full screen." % Settings.shortcut_text("input/fullscreen"),
		"%s takes back your last action. The DM can take back anyone's." % Settings.shortcut_text("input/undo"),
		"Settings ▸ Graphics has one-click presets for slower PCs. They only change how your own screen looks.",
		"%s shows performance, and a report you can copy into a bug report." % Settings.shortcut_text("input/diagnostics"),
		"Voice stays in Discord. Lantern handles the table, the dice and the map.",
	])


func _next_tip() -> void:
	var tips := _tips()
	_tip_index = (_tip_index + 1) % tips.size()
	var t := UiTokens.dur(UiTokens.DUR_SLOW)
	if t <= 0.0:
		_tip.text = tips[_tip_index]
		return
	var tw := UiTokens.tween(_tip)
	tw.tween_property(_tip, "modulate:a", 0.0, t * 0.5)
	tw.tween_callback(func() -> void: _tip.text = tips[_tip_index])
	tw.tween_property(_tip, "modulate:a", 1.0, t * 0.5)


## The banner slides in, then its rows rise into place one after another.
func _entrance() -> void:
	if _entered or UiTokens.reduce_motion():
		return
	_entered = true
	banner.modulate.a = 0.0
	var tw := UiTokens.tween(banner)
	tw.tween_property(banner, "modulate:a", 1.0, 0.35)
	var delay := 0.08
	var rows: Array[Node] = []
	for child in _column.get_children():
		if child is VBoxContainer:
			rows.append_array(child.get_children())  # the menu items, one by one
		else:
			rows.append(child)
	for child in rows:
		var c := child as Control
		if c == null:
			continue
		c.modulate.a = 0.0
		var row := c.create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		row.tween_interval(delay)
		row.tween_property(c, "modulate:a", 1.0, 0.3)
		delay += 0.035


static func _gap(height: int) -> Control:
	var c := Control.new()
	c.custom_minimum_size.y = height
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c


static func _spacer(expand: bool) -> Control:
	var c := Control.new()
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if expand:
		c.size_flags_vertical = Control.SIZE_EXPAND_FILL
	return c


func _quit() -> void:
	Net.stop()
	get_tree().quit()
