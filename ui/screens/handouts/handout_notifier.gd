class_name HandoutNotifier
extends RefCounted
## "A handout arrived" (D2-SYS-35): when the DM gives this player a letter, a map or a picture, a toast says so
## with a button to read it, wherever the player is (the board, their sheet). Watches the seat's own copy of
## the table, which only ever holds what the spoiler firewall let through.
##
##   HandoutNotifier.watch(seat)   # once per seat (NetService does it); the seat keeps the notifier alive

const META := &"story_handout_notifier"

var _seat: WeakRef
var _known: Dictionary = {}
var _primed := false


static func watch(seat: ClientSession) -> HandoutNotifier:
	if seat == null or seat.store == null or seat.has_meta(META):
		return null
	var n := HandoutNotifier.new()
	n._seat = weakref(seat)
	seat.set_meta(META, n)
	seat.store.changed.connect(n._on_changed)
	return n


## The handouts this seat holds now: {id: title}.
func current() -> Dictionary:
	var seat: Variant = _seat.get_ref() if _seat != null else null
	if not (seat is ClientSession) or (seat as ClientSession).store == null:
		return {}
	var out := {}
	var all := HandoutModule.all((seat as ClientSession).store.state)
	for id: String in all:
		out[id] = String((all[id] as Dictionary).get("title", ""))
	return out


## Handouts that weren't here before (and remembers them). The first look only learns what is already here.
func arrived() -> Array[String]:
	var now := current()
	var fresh: Array[String] = []
	if _primed:
		for id: String in now:
			if not _known.has(id):
				fresh.append(String(now[id]))
	_known = now
	_primed = true
	return fresh


func _on_changed(path: String) -> void:
	if not (path.is_empty() or StateStore.touches(path, HandoutModule.ROOT)):
		return
	var seat: Variant = _seat.get_ref()
	if not (seat is ClientSession):
		return
	var titles := arrived()
	if (seat as ClientSession).is_dm() or titles.is_empty():
		return
	var tree := Engine.get_main_loop() as SceneTree
	var bus: Node = tree.root.get_node_or_null("Bus") if tree != null else null
	if bus == null:
		return
	var text := "New handout: %s" % titles[0] if titles.size() == 1 else "%d new handouts: %s" % [titles.size(), ", ".join(PackedStringArray(titles))]
	bus.call(&"toast", text, &"info", "Read", func() -> void: bus.call(&"go", &"handouts"))
