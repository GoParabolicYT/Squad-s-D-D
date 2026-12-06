class_name App
extends Control
## The app shell (res://ui/app.tscn, the main scene). It owns:
## - the theme, rebuilt when high contrast changes;
## - the screens (Router), the dialog layer, toasts and the F3 overlay;
## - the global shortcuts (undo, redo, full screen, diagnostics, Esc = back);
## - start-up: a loading screen with progress, the cold-start time (Log.ready_msec), and notices for a
##   settings file that couldn't be used or a previous run that didn't close properly.

const MIN_WINDOW := Vector2i(1280, 720)

var router: Router
## The official loading screen for the slow screen changes (campaign, lobby, table): ui/screens/loading/screen_transition.gd.
var transition: ScreenTransition
var toasts: ToastLayer
var diagnostics: DiagnosticsOverlay
var modal_layer: Control
var loading: LoadingScreen
var booted := false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	apply_theme()
	if DisplayServer.get_name() != "headless":
		get_window().min_size = MIN_WINDOW
	router = Router.new()
	router.name = "Router"
	add_child(router)
	transition = ScreenTransition.new(router)
	add_child(transition)
	var overlays := _layer("Overlays")
	add_child(overlays)
	overlays.add_to_group(SceneLoadingScreen.LAYER_GROUP)  # interiors: the scenic loading screen opens here, under dialogs and toasts
	modal_layer = _layer("Dialogs")
	modal_layer.add_to_group(Modal.LAYER_GROUP)
	overlays.add_child(modal_layer)
	toasts = ToastLayer.new()
	toasts.name = "Toasts"
	overlays.add_child(toasts)
	diagnostics = DiagnosticsOverlay.new()
	diagnostics.name = "Diagnostics"
	overlays.add_child(diagnostics)
	loading = LoadingScreen.new()
	loading.name = "Loading"
	add_child(loading)
	# Help on every screen (ux): F1 help bar, F2 action tree, the coach's hints and the first-run tours.
	add_child(HelpLayer.new())

	_register_screens()
	Bus.toast_requested.connect(_on_toast_requested)
	Bus.screen_requested.connect(_on_screen_requested)
	Bus.back_requested.connect(_on_back_requested)
	Bus.screen_replace_requested.connect(func(id: StringName, params: Dictionary) -> void: transition.request(id, params, true))
	Bus.home_requested.connect(router.home)
	router.screen_changed.connect(_on_screen_changed)
	Bus.diagnostics_toggled.connect(diagnostics.toggle)
	Settings.changed.connect(_on_setting_changed)
	_boot()


## Every table screen gets the DM's world powers (core/powers): the effects for everyone, the palette for the DM.
func _on_screen_changed(_id: StringName) -> void:
	var s := router.current()
	if s is TableScreen:
		PowersHooks.attach(s)


func apply_theme() -> void:
	RenderingServer.set_default_clear_color(UiTokens.BG)  # behind every screen, instead of the engine's grey
	get_tree().root.theme = ThemeFactory.build(bool(Settings.get_value("access/high_contrast")))


func _register_screens() -> void:
	router.register(&"menu", func() -> Screen: return MainMenu.new())
	# The game table: the 3D board, the battle, turns and the frame (GameTableScreen). Its practice table when
	# nothing is hosted.
	router.register(&"table", func() -> Screen: return GameTableScreen.new())
	# Phase 1's counter demo (host on this PC, test players, undo), for tests and tours.
	router.register(&"counter_demo", func() -> Screen: return TableDemo.new())
	router.register(&"join", func() -> Screen: return JoinScreen.new())
	router.register(&"host", func() -> Screen: return HostSetupScreen.new())
	router.register(&"campaigns", func() -> Screen: return CampaignsScreen.new())  # Phase 2: pick or create, then Host
	router.register(&"time_machine", func() -> Screen: return TimeMachineScreen.new())
	router.register(&"lobby", func() -> Screen: return LobbyScreen.new())
	router.register(&"settings", func() -> Screen: return SettingsScreen.new())
	# Phase 5: the party list, full character sheets (DM edits every field) and the character builder.
	router.register(&"characters", func() -> Screen: return CharactersScreen.new())
	router.register(&"sheet", func() -> Screen: return CharacterSheetScreen.new())
	router.register(&"builder", func() -> Screen: return BuilderScreen.new())
	# Phase 4: the rules compendium and the homebrew editor (the compendium's "Duplicate & edit" opens homebrew).
	router.register(&"content", func() -> Screen: return CompendiumScreen.new())
	router.register(&"homebrew", func() -> Screen: return HomebrewScreen.new())
	# Phase 3: the Connection Doctor (Join opens it when joining fails; params in doctor_screen.gd).
	router.register(&"doctor", func() -> Screen: return DoctorScreen.new())
	# Phase 9: the DM command center, the players' journal and the handouts gallery.
	router.register(&"dm", func() -> Screen: return DmCommandCenter.new())
	router.register(&"journal", func() -> Screen: return PlayerJournalScreen.new())
	router.register(&"handouts", func() -> Screen: return HandoutGalleryScreen.new())
	# Phase 7: the 3D tabletop (maps, minis, fog, ruler, scene builder). The composed game table will use it.
	router.register(&"tabletop", func() -> Screen: return TableScreen.new())
	# Phase 8: the battle screen. It needs a "link" param (CombatLink: store, send, viewer, dice, undo); the
	# composed table opens it. Without one it says so.
	router.register(&"combat", func() -> Screen: return CombatScreen.new())
	# Phase 7 world + Phase 9 overland travel: the 3D overland map. Loaded by path because it uses the world/ classes,
	# which helper mirrors may leave out. No params at a table; {"view_as": "player"} for a practice view.
	router.register(&"overland", func() -> Screen:
		return (load("res://ui/screens/overland/overland_screen.gd") as GDScript).new() as Screen)


## Start-up in small steps, one frame each, so the progress bar moves and the window never looks frozen.
func _boot() -> void:
	loading.set_progress(0.25, "Reading your settings")
	await get_tree().process_frame
	loading.set_progress(0.6, "Setting the table")
	await get_tree().process_frame
	router.go(&"menu")
	loading.set_progress(1.0, "Ready")
	await get_tree().process_frame
	Log.ready_msec = Time.get_ticks_msec()
	Log.info("Ready in %d ms (%s)" % [Log.ready_msec, AppInfo.summary()])
	booted = true
	var t := UiTokens.dur(UiTokens.DUR)
	if t > 0.0:
		var tw := UiTokens.tween(loading)
		tw.tween_property(loading, "modulate:a", 0.0, t)
		tw.tween_callback(loading.queue_free)
	else:
		loading.queue_free()
	_startup_notices()


func _startup_notices() -> void:
	if not Settings.load_problem.is_empty():
		Bus.toast(Settings.load_problem, Bus.WARNING)
	if Log.previous_crash:
		Bus.toast("Lantern didn't close properly last time (%s). If something went wrong, copy a report for your bug report." % Log.previous_crash_info,
			Bus.WARNING, "Copy report", func() -> void:
				Clipboard.copy(Log.diagnostics_text({"Started in": "%d ms" % Log.ready_msec}))
				Bus.toast("Report copied.", Bus.SUCCESS))


func _unhandled_input(event: InputEvent) -> void:
	if not booted or not event.is_pressed() or event.is_echo():
		return
	if _pressed(event, &"lantern_diagnostics"):
		diagnostics.toggle()
	elif _pressed(event, &"lantern_fullscreen"):
		Settings.toggle_fullscreen()
	elif _pressed(event, &"lantern_undo"):
		if Store.seat != null:
			var r := Store.undo()
			if not r.ok:
				Bus.toast(r.message)
	elif _pressed(event, &"lantern_redo"):
		if Store.seat != null:
			var r := Store.redo()
			if not r.ok:
				Bus.toast(r.message)
	elif event.is_action_pressed(&"ui_cancel"):
		router.back()
	else:
		return
	get_viewport().set_input_as_handled()


func _pressed(event: InputEvent, action: StringName) -> bool:
	return InputMap.has_action(action) and event.is_action_pressed(action, false, true)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		Net.stop()


func _on_toast_requested(text: String, kind: StringName, action_label: String, action: Callable) -> void:
	toasts.show_toast(text, kind, action_label, action)
	if kind == Bus.ERROR:
		Log.warn("Shown to the user: " + text)


func _on_screen_requested(id: StringName, params: Dictionary) -> void:
	if not router.has_route(id):
		Bus.toast("That part of Lantern isn't built yet.", Bus.INFO)
		return
	transition.request(id, params)


func _on_back_requested() -> void:
	router.back()


func _on_setting_changed(key: String, _value: Variant) -> void:
	if key == "access/high_contrast":
		apply_theme()


static func _layer(layer_name: String) -> Control:
	var c := Control.new()
	c.name = layer_name
	c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c
