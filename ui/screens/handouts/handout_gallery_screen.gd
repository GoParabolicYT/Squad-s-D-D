class_name HandoutGalleryScreen
extends Screen
## The player's handouts gallery as its own screen (Phase 9.5). params: "link" (a StoryLink for the player;
## without one, the open table's seat, as that player).

var link: StoryLink
var gallery: HandoutGallery
var _dirty := false


func on_enter() -> void:
	var given: Variant = params.get("link")
	link = given as StoryLink if given is StoryLink else PlayerJournalScreen.link_for_seat()
	var column := layout_with_bar("Handouts")
	var body := MarginContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for side: String in ["left", "right", "top", "bottom"]:
		body.add_theme_constant_override("margin_" + side, UiTokens.SPACE_4)
	column.add_child(body)
	if link == null:
		body.add_child(DmUi.empty("Join a table to see the handouts the DM gives you."))
		return
	gallery = HandoutGallery.new()
	body.add_child(gallery)
	link.changed.connect(_on_changed)
	gallery.show_state(link.state())


func _on_changed(path: String) -> void:
	if not (StateStore.touches(path, HandoutModule.ROOT) or StateStore.touches(path, "session/roster")) or _dirty:
		return
	_dirty = true
	_refresh.call_deferred()


func _refresh() -> void:
	_dirty = false
	if gallery != null and is_inside_tree():
		gallery.show_state(link.state())
