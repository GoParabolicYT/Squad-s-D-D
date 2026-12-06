class_name DmPanel
extends VBoxContainer
## The panel interface of the DM command center (Phase 9.2). Every dockable panel is one of these: the
## Storyteller's own (notes, NPCs, codex, tracks...) and other phases' (intent queue, initiative, roll log).
##
## To add a panel from another phase:
##   1. extend DmPanel; set `title` in _init(); build controls in build(); show the state in refresh();
##      list the state paths it shows in watches() ("combat/initiative"), so it only redraws when they change;
##   2. register it once at start-up: DmPanelRegistry.register(&"initiative", "Initiative",
##      func() -> DmPanel: return InitiativePanel.new())
##      Registering one of the reserved slot ids (DmPanelRegistry.SLOTS) replaces its placeholder.
## `link` gives the state, requests and injected helpers (StoryLink); it may be null in a bare test.

var panel_id: StringName = &""
var title: String = "Panel"
var link: StoryLink

var _dirty := false


func _init() -> void:
	add_theme_constant_override("separation", UiTokens.SPACE_2)
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	size_flags_horizontal = Control.SIZE_EXPAND_FILL


## Called once by the dock, before the panel is shown.
func setup(l: StoryLink) -> void:
	link = l
	build()
	if link != null:
		link.changed.connect(_on_state_changed)
		refresh()


## Makes the panel's controls (once).
func build() -> void:
	pass


## Shows the current state. Called after setup and whenever a watched path changes (at most once a frame).
func refresh() -> void:
	pass


## State paths this panel shows; empty means "refresh on any change".
func watches() -> PackedStringArray:
	return PackedStringArray()


## The state as this panel's viewer may see it ({} without a link).
func state() -> Dictionary:
	return link.state() if link != null else {}


func request(type: StringName, payload: Dictionary = {}) -> Result:
	if link == null:
		return Result.fail(&"no_table", "Open a table first.")
	var r := link.request(type, payload)
	if not r.ok and is_inside_tree():
		Bus.toast(r.message, Bus.WARNING)
	return r


## Panels that show the lobby (phase, safety) call this in build(): they redraw when the lobby changes too.
func watch_lobby() -> void:
	if link != null and not link.lobby_changed.is_connected(_on_lobby_changed):
		link.lobby_changed.connect(_on_lobby_changed)


## Redraws soon (once per frame at most).
func mark_dirty() -> void:
	if _dirty:
		return
	_dirty = true
	_refresh_soon.call_deferred()


func _on_lobby_changed(_view: Dictionary) -> void:
	mark_dirty()


func _on_state_changed(path: String) -> void:
	var paths := watches()
	if not paths.is_empty():
		var hit := false
		for p: String in paths:
			if StateStore.touches(path, p):
				hit = true
				break
		if not hit:
			return
	mark_dirty()


func _refresh_soon() -> void:
	if not is_inside_tree():
		return
	if not is_visible_in_tree():
		return  # shown later: refreshed then (see _notification)
	_dirty = false
	refresh()


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and _dirty and is_visible_in_tree():
		_dirty = false
		refresh()
