extends Modal
## The DM's fallback room: one click makes a map ready to build on (walls, doors, props, buildings and trees,
## monsters, a fight), when the prepared maps won't do or time runs out. It starts from:
## - a blank, brightly lit room with a real floor (stone, wood, flagstone, dirt, cave, grass: the interiors'
##   floor materials, by marking the map as that kind of place);
## - a ready-made place (tavern, dungeon, cave, house, clearing): a built map of that kind from the DM's
##   interiors pack, without its story tokens;
## - a copy of any built map in the pack, walls, props, lights and tokens and all, as a NEW map (the original
##   stays clean).
## Two ways in:
## - "Hide the table and build here": the scene is set (players see the waiting message), the room becomes
##   everyone's map; the DM builds, then presses Reveal the scene.
## - "Build it privately": only the DM's own view moves there (the table's split-party view on himself), so
##   the players keep playing wherever they are.
## Then "Bring everyone here" (bring_everyone) is the teleport: the room becomes everyone's map, the party's
## minis land in it (InteriorModule's teleport: by a door if it has one, else the middle) and the DM's private
## view is cleared.
##
## The static helpers take `request` (type: StringName, payload: Dictionary) -> Result, so the table screen
## passes its link and the tests pass a store.

const SIZES := {"small": [20, 15], "medium": [30, 20], "large": [40, 30]}
const SIZE_ORDER := ["small", "medium", "large"]
## floor -> the interiors' kind of place (its floor and wall materials, InteriorSurfaces) and the room's look
## (the table's environment preset). Every blank room stays "bright" so it reads.
const FLOORS := {
	"stone": {"kind": "hall", "environment": "indoor_lamplit"},
	"wood": {"kind": "house", "environment": "indoor_lamplit"},
	"flagstone": {"kind": "dungeon", "environment": "dungeon_torchlight"},
	"dirt": {"kind": "lair", "environment": "indoor_lamplit"},
	"cave": {"kind": "cave", "environment": "dungeon_torchlight"},
	"grass": {"kind": "outdoors", "environment": "day_clear"},
}
const FLOOR_ORDER := ["stone", "wood", "flagstone", "dirt", "cave", "grass"]
const FLOOR_LABELS := {"flagstone": "Dungeon flagstone"}
## Ready-made places: the pack's interior kinds that stand for each (the first built map of those kinds).
const TEMPLATES := {"tavern": ["tavern", "inn", "hall"], "dungeon": ["dungeon", "sewer", "vault"], "cave": ["cave", "lair"],
	"house": ["cottage", "house", "shop"], "clearing": ["outdoors"]}
const TEMPLATE_ORDER := ["tavern", "dungeon", "cave", "house", "clearing"]
const TEMPLATE_LABELS := {"tavern": "Tavern or hall", "dungeon": "Dungeon", "cave": "Cave", "house": "House", "clearing": "Outdoor clearing"}
const NAME_PREFIX := "Quick room "
const ID_PREFIX := "quick_room_"
const HERE := "here"
const PRIVATE := "private"

var _request: Callable
var _state: Dictionary
var _actor := ""
var _set_scene := Callable()
var _dir := ""
var _pack: Array[Dictionary] = []
var _start_pick: OptionButton
var _size_pick: OptionButton
var _floor_pick: OptionButton
var _mode_pick: OptionButton
var _search: LineEdit
var _list: ItemList
var _shown: Array[Dictionary] = []
var _done: Callable


## The next free number for "Quick room N" (one more than the highest already on the table).
static func next_number(state: Dictionary) -> int:
	var n := 0
	for mid: Variant in TableData.maps(state):
		var nm := String((TableData.maps(state)[mid] as Dictionary).get("name", ""))
		var num := nm.trim_prefix(NAME_PREFIX).get_slice(":", 0)
		if nm.begins_with(NAME_PREFIX) and num.is_valid_int():
			n = maxi(n, int(num))
		var id := String(mid)
		if id.begins_with(ID_PREFIX) and id.trim_prefix(ID_PREFIX).is_valid_int():
			n = maxi(n, int(id.trim_prefix(ID_PREFIX)))
	return n + 1


## A table.map.create payload for a blank room (no picture): size "small" / "medium" / "large", floor one of
## FLOOR_ORDER (unknown values fall back to medium stone).
static func payload(state: Dictionary, size: String = "medium", floor_kind: String = "stone") -> Dictionary:
	var dims: Array = SIZES.get(size, SIZES["medium"])
	var n := next_number(state)
	var f: Dictionary = FLOORS.get(floor_kind, FLOORS["stone"])
	return {"id": "%s%d" % [ID_PREFIX, n], "name": "%s%d" % [NAME_PREFIX, n], "cols": int(dims[0]), "rows": int(dims[1]),
		"ambient": "bright", "environment": String(f["environment"])}


## Every built map in the interiors pack at `dir`: [{file, name, kind, interior}], in the pack's order.
static func pack_maps(dir: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if dir.is_empty():
		return out
	var r := JsonUtil.read_file(dir.path_join(InteriorPack.INDEX))
	if not r.ok or not (r.value is Dictionary) or not ((r.value as Dictionary).get("interiors") is Array):
		return out
	for v: Variant in (r.value as Dictionary)["interiors"]:
		if not (v is Dictionary):
			continue
		var it: Dictionary = v
		var floors: Array = it.get("maps", []) if it.get("maps") is Array else []
		for f: Variant in floors:
			if f is Dictionary and not String((f as Dictionary).get("file", "")).is_empty():
				out.append({"file": String((f as Dictionary)["file"]), "name": InteriorPack._floor_name(it, f as Dictionary),
					"kind": String(it.get("kind", "interior")), "interior": String(it.get("id", ""))})
	return out


## The pack map standing for a ready-made place (TEMPLATES), or {} when the pack has none of that kind.
static func template_map(maps: Array[Dictionary], template: String) -> Dictionary:
	for k: Variant in TEMPLATES.get(template, []):
		for m in maps:
			if String(m["kind"]) == String(k):
				return m
	return {}


## The commands for a quick room: `start` is {} or {"size", "floor"} for a blank room, or {"dir", "file",
## "name", "kind", "keep_tokens"} to copy a pack map as a new map. Nothing is shown yet (the map isn't made
## everyone's). Value: {"id", "commands"}.
static func commands(state: Dictionary, start: Dictionary) -> Result:
	var n := next_number(state)
	var id := "%s%d" % [ID_PREFIX, n]
	var out: Array[Dictionary] = []
	var kind := ""
	var nm := ""
	if String(start.get("file", "")).is_empty():
		var p := payload(state, String(start.get("size", "medium")), String(start.get("floor", "stone")))
		p["activate"] = false
		out.append({"type": TableModule.MAP_CREATE, "payload": p})
		kind = String((FLOORS.get(String(start.get("floor", "stone")), FLOORS["stone"]) as Dictionary)["kind"])
		nm = String(p["name"])
	else:
		var loaded := TableSceneIO.load_file(String(start.get("dir", "")).path_join(String(start["file"])), id)
		if not loaded.ok:
			return loaded
		nm = "%s%d: %s" % [NAME_PREFIX, n, String(start.get("name", "copy"))]
		kind = String(start.get("kind", "interior"))
		for c: Dictionary in loaded.value["commands"]:
			var t := StringName(c["type"])
			if t == TokenModule.CREATE and not bool(start.get("keep_tokens", true)):
				continue
			if t == TableModule.MAP_CREATE:
				(c["payload"] as Dictionary)["activate"] = false
				(c["payload"] as Dictionary)["name"] = nm
			out.append(c)
	out.append({"type": InteriorModule.SPACE_SET, "payload": {"map": id, "name": nm, "kind": kind}})
	return Result.success({"id": id, "commands": out})


## Makes the room. `mode` HERE: sets the scene (via `set_scene`, (note: String) -> void, when given) and makes
## the room everyone's map. PRIVATE: moves only `actor`'s view there. `start` as for commands(); the old
## (size, floor) form is make_blank(). Value: the new map's id.
static func make_from(request: Callable, state: Dictionary, start: Dictionary, mode: String, actor: String,
		set_scene: Callable = Callable()) -> Result:
	var built := commands(state, start)
	if not built.ok:
		return built
	var id := String(built.value["id"])
	if mode == HERE and set_scene.is_valid():
		set_scene.call("The DM is building the next room.")
	for c: Dictionary in built.value["commands"]:
		var r: Result = request.call(StringName(c["type"]), c["payload"] as Dictionary)
		if r.ok or r.code == &"no_change":
			continue
		if StringName(c["type"]) == TableModule.MAP_CREATE:
			return r
		if r.code == &"unknown_command":
			continue  # a table without interiors: the floor stays the plain board
		push_warning("Quick room: %s refused (%s)" % [c["type"], r.message])
	if mode == HERE:
		var act: Result = request.call(TableModule.MAP_ACTIVATE, {"map": id})
		if not act.ok and act.code != &"no_change":
			return act
	elif mode == PRIVATE and not actor.is_empty():
		var v: Result = request.call(TableModule.VIEW_ASSIGN, {"actor": actor, "map": id})
		if not v.ok and v.code != &"no_change":
			return v
	return Result.success(id)


static func make(request: Callable, state: Dictionary, size: String, floor_kind: String, mode: String, actor: String,
		set_scene: Callable = Callable()) -> Result:
	return make_from(request, state, {"size": size, "floor": floor_kind}, mode, actor, set_scene)


## The teleport: `map_id` becomes everyone's map, every hero in play lands on it (by its door, else its
## middle), and `actor`'s private view is cleared. With no heroes on the table yet it still moves the table.
static func bring_everyone(request: Callable, map_id: String, actor: String, state: Dictionary = {}) -> Result:
	var c := InteriorModule.teleport_command("all", map_id)
	var moved: Result = request.call(StringName(c["type"]), c["payload"] as Dictionary)
	var problem := ""
	if not moved.ok and moved.code not in [&"no_heroes", &"no_change", &"unknown_command"]:
		problem = moved.message
	var act: Result = request.call(TableModule.MAP_ACTIVATE, {"map": map_id})
	if not act.ok and act.code != &"no_change":
		return act
	if not actor.is_empty():
		var v: Result = request.call(TableModule.VIEW_ASSIGN, {"actor": actor, "map": ""})
		if not v.ok and v.code != &"no_change":
			return v
	# anyone whose own view points at this map now just follows the party's map (no stale views left)
	var views: Dictionary = (TableData.root(state).get("views", {}) as Dictionary).duplicate() if not state.is_empty() else {}
	for a: Variant in views:
		if String(views[a]) == map_id:
			request.call(TableModule.VIEW_ASSIGN, {"actor": String(a), "map": ""})
	if not problem.is_empty():
		return Result.fail(moved.code, "Everyone is on this map now, but the minis didn't move: " + problem)
	return Result.success(map_id)


## Every hero in play and where they are: [{hero, name, space, actor}] (actor: the player who plays them, or "").
static func heroes_where(state: Dictionary) -> Array[Dictionary]:
	var actors: Dictionary = {}
	var players := InteriorModule._players(state)
	for a: Variant in players:
		actors[String(players[a])] = String(a)
	var out: Array[Dictionary] = []
	for h in InteriorModule.heroes_in_play(state):
		out.append({"hero": h, "name": InteriorModule.hero_name(state, h), "space": String(InteriorModule.location(state, h).get("space", "")),
			"actor": String(actors.get(h, ""))})
	return out


## Brings some heroes (ids) to `map_id`, live: their minis land there (by a door, else the middle) and their
## players' screens follow (view.assign per player); everyone else stays on their own map with their own view,
## and the party's map doesn't change. Taking every hero is bring_everyone(). Sending people back is the
## same call with the party's map as `map_id`.
static func bring(request: Callable, state: Dictionary, map_id: String, heroes: Array, dm_actor: String) -> Result:
	var chosen: Array[String] = []
	for h: Variant in heroes:
		chosen.append(String(h))
	if chosen.is_empty():
		return Result.fail(&"no_heroes", "Tick who to bring.")
	var everyone := true
	for h in InteriorModule.heroes_in_play(state):
		if not h in chosen:
			everyone = false
	var active := String(TableData.root(state).get("active_map", ""))
	if everyone and map_id != active:
		return bring_everyone(request, map_id, dm_actor, state)
	var before_views: Dictionary = (TableData.root(state).get("views", {}) as Dictionary).duplicate()
	var c := InteriorModule.teleport_command(chosen, map_id)
	var moved: Result = request.call(StringName(c["type"]), c["payload"] as Dictionary)
	if not moved.ok and moved.code != &"no_change":
		return moved
	# the teleport may follow the turn onto the new map: the party's map stays where it was
	if String(TableData.root(state).get("active_map", "")) != active and not active.is_empty():
		request.call(TableModule.MAP_ACTIVATE, {"map": active})
	var now_active := String(TableData.root(state).get("active_map", ""))
	for w in heroes_where(state):
		var actor := String(w["actor"])
		if actor.is_empty() or actor == dm_actor:
			continue
		var want := (map_id if String(w["hero"]) in chosen else String(before_views.get(actor, "")))
		if want == now_active:
			want = ""
		var have := String((TableData.root(state).get("views", {}) as Dictionary).get(actor, ""))
		if have != want:
			var v: Result = request.call(TableModule.VIEW_ASSIGN, {"actor": actor, "map": want})
			if not v.ok and v.code != &"no_change":
				return v
	return Result.success(map_id)


## True when the DM is looking at a map that isn't the party's (so "Bring everyone here" makes sense).
static func away_from_party(state: Dictionary, shown_map: String) -> bool:
	var active := String(TableData.root(state).get("active_map", ""))
	return not shown_map.is_empty() and shown_map != active and not TableData.map_of(state, shown_map).is_empty()


# ------------------------------------------------------------------------------------------------ the dialog

## `set_scene` may be invalid (a practice table: there's nobody to hide it from). `pack_dir` is the DM's
## interiors pack ("" when there's none: only blank rooms). `done` gets the Result of make_from().
func setup(request: Callable, state: Dictionary, actor: String, set_scene: Callable, done: Callable = Callable(), pack_dir: String = "") -> void:
	_request = request
	_state = state
	_actor = actor
	_set_scene = set_scene
	_done = done
	_dir = pack_dir
	_pack = pack_maps(pack_dir)
	name = "QuickRoom"
	set_title("Quick room")
	set_message("A room to build on: walls and doors, props, buildings and trees, monsters from the compendium, a fight. You can speak the story over it.")
	_start_pick = OptionButton.new()
	_start_pick.tooltip_text = "Start from a blank room, a ready-made place, or a copy of one of your built maps."
	_start_pick.add_item("Start from: a blank room")
	_start_pick.set_item_metadata(0, "")
	for t: String in TEMPLATE_ORDER:
		if not template_map(_pack, t).is_empty():
			_start_pick.add_item("Start from: %s" % String(TEMPLATE_LABELS[t]))
			_start_pick.set_item_metadata(_start_pick.item_count - 1, t)
	if not _pack.is_empty():
		_start_pick.add_item("Start from: a copy of a built map…")
		_start_pick.set_item_metadata(_start_pick.item_count - 1, "copy")
	_start_pick.item_selected.connect(func(_i: int) -> void: _sync())
	body.add_child(_start_pick)
	_size_pick = OptionButton.new()
	_size_pick.tooltip_text = "How big the room is, in 5 ft squares."
	for s: String in SIZE_ORDER:
		_size_pick.add_item("%s (%d x %d)" % [s.capitalize(), int(SIZES[s][0]), int(SIZES[s][1])])
	_size_pick.select(1)
	body.add_child(_size_pick)
	_floor_pick = OptionButton.new()
	_floor_pick.tooltip_text = "The floor (and the room's light and look)."
	for f: String in FLOOR_ORDER:
		_floor_pick.add_item("Floor: %s" % String(FLOOR_LABELS.get(f, f.capitalize())))
	body.add_child(_floor_pick)
	_search = LineEdit.new()
	_search.placeholder_text = "Search your built maps"
	_search.text_changed.connect(func(_t: String) -> void: _fill())
	body.add_child(_search)
	_list = ItemList.new()
	_list.custom_minimum_size = Vector2(0, 180)
	_list.tooltip_text = "A copy is made as a new map: the original stays as it is. Story tokens come too: hide or remove them."
	body.add_child(_list)
	_mode_pick = OptionButton.new()
	_mode_pick.add_item("Players wait while I build")
	_mode_pick.set_item_metadata(0, HERE)
	_mode_pick.add_item("Build privately, players keep playing")
	_mode_pick.set_item_metadata(1, PRIVATE)
	_mode_pick.tooltip_text = ("Wait: players see \"The DM is setting the scene\" until you press Reveal the scene. Privately: only you go to the room; " +
		"bring players in later with \"Bring players here…\".") if set_scene.is_valid() else "Wait: the room becomes the table's map now. Privately: only you go there."
	body.add_child(_mode_pick)
	var go := add_button("Make the room", false, &"PrimaryButton", true)
	go.tooltip_text = "Makes the room with these choices and takes you there."
	go.pressed.connect(func() -> void: _go(String(_mode_pick.get_item_metadata(maxi(_mode_pick.selected, 0)))))
	add_button("Cancel", false).tooltip_text = "Close without making a room."
	_fill()
	_sync()


## The "Bring players here…" / "Send players back…" picker: a box per hero (all ticked), All and None.
## `candidates` from heroes_where(); `done` gets bring()'s Result.
func setup_bring(request: Callable, state: Dictionary, map_id: String, dm_actor: String, candidates: Array[Dictionary], title: String,
		verb: String, done: Callable = Callable()) -> void:
	name = "BringPlayers"
	set_title(title)
	set_message("Tick who goes to %s. Everyone else stays where they are." % InteriorModule.space_name(state, map_id))
	var boxes: Array[CheckBox] = []
	var heroes: Array[String] = []
	for w in candidates:
		var cb := CheckBox.new()
		cb.text = "%s  (now: %s)" % [String(w["name"]), InteriorModule.space_name(state, String(w["space"]))]
		cb.button_pressed = true
		cb.focus_mode = Control.FOCUS_ALL
		cb.tooltip_text = "Tick to move %s." % String(w["name"])
		body.add_child(cb)
		boxes.append(cb)
		heroes.append(String(w["hero"]))
	var row := HBoxContainer.new()
	var all_b := Button.new()
	all_b.text = "All"
	all_b.tooltip_text = "Tick everyone."
	all_b.pressed.connect(func() -> void:
		for b in boxes:
			b.button_pressed = true)
	row.add_child(all_b)
	var none_b := Button.new()
	none_b.text = "None"
	none_b.tooltip_text = "Untick everyone."
	none_b.pressed.connect(func() -> void:
		for b in boxes:
			b.button_pressed = false)
	row.add_child(none_b)
	body.add_child(row)
	var go := add_button(verb, false, &"PrimaryButton", true)
	go.tooltip_text = "Moves the ticked heroes' minis there; their players' screens follow."
	go.pressed.connect(func() -> void:
		var pick: Array = []
		for i in boxes.size():
			if boxes[i].button_pressed:
				pick.append(heroes[i])
		var r := bring(request, state, map_id, pick, dm_actor)
		if done.is_valid():
			done.call(r))
	add_button("Cancel", false).tooltip_text = "Close without moving anyone."


func _start_kind() -> String:
	return String(_start_pick.get_item_metadata(_start_pick.selected)) if _start_pick.selected >= 0 else ""


func _sync() -> void:
	var k := _start_kind()
	_size_pick.visible = k.is_empty()
	_floor_pick.visible = k.is_empty()
	_search.visible = k == "copy"
	_list.visible = k == "copy"


func _fill() -> void:
	_list.clear()
	_shown.clear()
	var q := _search.text.strip_edges().to_lower()
	for m in _pack:
		if q.is_empty() or ("%s %s %s" % [m["name"], m["kind"], m["file"]]).to_lower().contains(q):
			_shown.append(m)
			_list.add_item("%s  (%s)" % [String(m["name"]), String(m["kind"])])
	if _list.item_count > 0:
		_list.select(0)


func _go(mode: String) -> void:
	var k := _start_kind()
	var start: Dictionary = {}
	if k.is_empty():
		start = {"size": String(SIZE_ORDER[maxi(_size_pick.selected, 0)]), "floor": String(FLOOR_ORDER[maxi(_floor_pick.selected, 0)])}
	elif k == "copy":
		var sel := _list.get_selected_items()
		if sel.is_empty() or sel[0] >= _shown.size():
			if _done.is_valid():
				_done.call(Result.fail(&"no_pick", "Pick a map to copy."))
			return
		start = _shown[sel[0]].duplicate()
		start["keep_tokens"] = true
	else:
		start = template_map(_pack, k).duplicate()
		start["name"] = String(TEMPLATE_LABELS[k])
		start["keep_tokens"] = false
	start["dir"] = _dir
	var r := make_from(_request, _state, start, mode, _actor, _set_scene)
	if _done.is_valid():
		_done.call(r)
