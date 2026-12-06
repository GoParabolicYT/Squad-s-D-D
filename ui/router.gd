class_name Router
extends Control
## Holds the screens as a stack, so Back (and Esc) always returns to where you came from, with that
## screen as you left it. Screens cross-fade, instantly with reduced motion.
##
## Screens are registered by id with a factory: `register(&"settings", func() -> Screen: return
## SettingsScreen.new())`. Asking for the screen that's already showing does nothing, so a double click
## can't stack two copies.

signal screen_changed(id: StringName)

var _routes: Dictionary[StringName, Callable] = {}
var _defaults: Dictionary[StringName, Dictionary] = {}  # params a screen gets unless the caller overrides them
var _stack: Array[Screen] = []
var _tweens: Dictionary[Screen, Tween] = {}  # the fade running on each screen, so a new one can replace it


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func register(id: StringName, factory: Callable, default_params: Dictionary = {}) -> void:
	_routes[id] = factory
	_defaults[id] = default_params


func has_route(id: StringName) -> bool:
	return _routes.has(id)


func current() -> Screen:
	return _stack.back() if not _stack.is_empty() else null


func current_id() -> StringName:
	var s := current()
	return s.screen_id if s != null else &""


func depth() -> int:
	return _stack.size()


## Opens a screen on top of the current one.
func go(id: StringName, params: Dictionary = {}) -> bool:
	if not _routes.has(id):
		push_error("No screen called '%s'." % id)
		return false
	if current_id() == id:
		return false
	var screen: Screen = _routes[id].call()
	screen.screen_id = id
	screen.params = _defaults.get(id, {}).merged(params, true)
	var below := current()
	if below != null:
		_fade_out(below, false)
	_stack.append(screen)
	screen.modulate.a = 0.0
	add_child(screen)
	screen.on_enter()
	_fade_in(screen)
	screen_changed.emit(id)
	return true


## Closes the current screen and returns to the one below. False when there's nothing to go back to.
func back() -> bool:
	var top := current()
	if top == null:
		return false
	if top.handle_back():
		return true
	if _stack.size() <= 1:
		return false
	_stack.pop_back()
	top.on_exit()
	_fade_out(top, true)
	var below := current()
	below.visible = true
	below.process_mode = Node.PROCESS_MODE_INHERIT
	below.on_resume()
	_fade_in(below)
	screen_changed.emit(below.screen_id)
	return true


## Swaps the current screen for another (no way back to the old one).
func replace(id: StringName, params: Dictionary = {}) -> bool:
	var top := current()
	if top != null:
		_stack.pop_back()
		top.on_exit()
		_fade_out(top, true)
	return go(id, params)


## Back to the first screen (the main menu), closing everything above it.
func home() -> void:
	while _stack.size() > 1:
		var top: Screen = _stack.pop_back()
		top.on_exit()
		_fade_out(top, true)
	var first := current()
	if first != null:
		first.visible = true
		first.process_mode = Node.PROCESS_MODE_INHERIT
		first.on_resume()
		_fade_in(first)
		screen_changed.emit(first.screen_id)


func _fade_in(screen: Screen) -> void:
	var tw := _new_tween(screen)
	tw.tween_property(screen, "modulate:a", 1.0, UiTokens.dur(UiTokens.DUR))
	var focus := screen.default_focus()
	if focus != null:
		focus.grab_focus.call_deferred()


## Hides a screen. `remove` frees it; otherwise it waits, paused, under the new one.
func _fade_out(screen: Screen, remove: bool) -> void:
	var t := UiTokens.dur(UiTokens.DUR_FAST)
	if t <= 0.0:
		_stop_tween(screen)
		_hidden(screen, remove)
		return
	var tw := _new_tween(screen)
	tw.tween_property(screen, "modulate:a", 0.0, t)
	tw.tween_callback(_hidden.bind(screen, remove))


func _new_tween(screen: Screen) -> Tween:
	_stop_tween(screen)
	var tw := UiTokens.tween(screen)
	_tweens[screen] = tw
	return tw


func _stop_tween(screen: Screen) -> void:
	var old: Tween = _tweens.get(screen)
	if old != null and old.is_valid():
		old.kill()
	_tweens.erase(screen)


func _hidden(screen: Screen, remove: bool) -> void:
	_tweens.erase(screen)
	if remove:
		screen.queue_free()
	elif not _stack.is_empty() and screen != current():
		screen.visible = false
		screen.process_mode = Node.PROCESS_MODE_DISABLED
