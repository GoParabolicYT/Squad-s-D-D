class_name PowersHooks
extends RefCounted
## Puts the DM's world powers on a table screen (TableScreen or GameTableScreen) without either knowing:
## everyone's view gets the world effects (WorldFxView), and the DM gets a "World powers" button that opens
## the palette (PowersPalette) in a drawer on the right. The App calls attach() whenever a table screen opens.

const BUTTON := "PowersButton"
const DRAWER := "PowersDrawer"


static func attach(screen: Control) -> void:
	if screen == null:
		return
	var v: Variant = screen.get("view")
	if not v is Node3D:
		return
	var view: Node3D = v
	_practice_ready(view)
	WorldFxView.attach(view)
	PowersActions.register()  # the sky's cycles, the party's places and the backups go live in the action tree
	var h: Variant = screen.get("hud")
	if not h is Control:
		return
	var hud: Control = h
	if hud.get_node_or_null(BUTTON) != null:
		return
	var drawer := PanelContainer.new()
	drawer.name = DRAWER
	drawer.theme_type_variation = &"HudTray"
	drawer.set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE)
	drawer.offset_left = -470
	drawer.offset_right = -UiTokens.SPACE_4
	drawer.offset_top = 132
	drawer.offset_bottom = -UiTokens.SPACE_4
	drawer.visible = false
	var palette := PowersPalette.new()
	palette.setup(view, _sender(view))
	if Net.is_hosting():
		palette.ask_saves = Net.ask_saves
	drawer.add_child(palette)
	hud.add_child(drawer)
	var b := DmOnlyButton.new()
	b.name = BUTTON
	b.view = view
	b.text = "✦  World powers"
	b.toggle_mode = true
	b.theme_type_variation = &"PrimaryButton"
	b.tooltip_text = "Your powers as the DM: unleash spells and blasts, change the weather and the light, lay zones, bring enemies in or take them away. Everyone sees it live."
	b.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	b.offset_left = -220
	b.offset_right = -UiTokens.SPACE_4
	b.offset_top = 84
	b.offset_bottom = 120
	b.toggled.connect(func(on: bool) -> void: drawer.visible = on)
	b.drawer = drawer
	hud.add_child(b)


## A practice table runs on a private store with only the table's modules: give it the powers too, so the DM
## can try everything there. (A real table's registry comes from core/modules.gd, on every PC alike.)
static func _practice_ready(view: Node3D) -> void:
	var l: Variant = view.get("link")
	if not l is TableLink:
		return
	var link: TableLink = l
	var screen: Node = view.get_parent()
	while screen != null and not screen is TableScreen:
		screen = screen.get_parent()
	if screen == null or not bool(screen.get("practice")) or link.store == null:
		return
	if not link.store.registry.command_types().has(PowersModule.CAST):
		PowersModule.register(link.store.registry)
	if not link.store.state.has(PowersModule.ROOT):
		PowersModule.initial(link.store.state)


## The view's own way to ask for a change (the seat's Store on a real table, a local store on a practice table).
static func _sender(view: Node3D) -> Callable:
	return func(type: StringName, payload: Dictionary) -> Result:
		var l: Variant = view.get("link") if is_instance_valid(view) else null
		if l is TableLink:
			return (l as TableLink).request(type, payload)
		return Result.fail(&"no_table", "Open a table first.")
