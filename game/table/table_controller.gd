class_name TableController
extends Node
## Mouse and keyboard on the table (Phase 7.8-7.11). Tools: select (click, Shift+click, box select, and drag
## a token to move it), move (click squares to lay waypoints, Enter or double-click to go), ruler,
## templates, ping, draw, walls, fog reveal and props (the DM's scene builder). Anywhere: Alt+click pings, double-click opens a door,
## right-drag orbits, middle-drag pans, the wheel zooms toward the cursor.
## Keys: arrows nudge the selected tokens one square (or pan), WASD pans, Q/E turn, T tactical view,
## F follow my token, P photo mode, Home frames the map, Space adds a waypoint while dragging,
## Delete removes what the DM has selected (tokens, monsters included; else the clicked prop or trap),
## Ctrl+Z / Ctrl+Y undo and redo, Esc cancels. Delete, undo and redo are marked handled here, so App's own
## Ctrl+Z (the table sits in a SubViewport, and the window sees the key too) doesn't undo a second time.
##
## Every change goes through view.request() as a table command; previews use the same pure functions the
## host uses (TableMovement.plan, AreaTemplate), so what you see while dragging is what will happen.

signal tool_changed(tool: StringName)
signal measured(text: String)
signal prop_selected(id: String)
## A portal marker (door, stairs, ladder…) was clicked ("" when the click hit nothing).
signal portal_selected(id: String)
## The DM clicked a trap's square (select tool, nothing else under the pointer).
signal trap_selected(id: String)

const SELECT := &"select"
const MOVE := &"move"
const RULER := &"ruler"
const TEMPLATE := &"template"
const PING := &"ping"
const DRAW := &"draw"
const WALL := &"wall"
const FOG := &"fog"
const PROP := &"prop"
const TOOLS := [SELECT, MOVE, RULER, TEMPLATE, PING, DRAW, WALL, FOG, PROP]
const DM_TOOLS := [WALL, FOG, PROP]

var view: TableView
var tool: StringName = SELECT
var template_shape := "sphere"
var template_size_ft := 20.0
var wall_kind := "wall"
var draw_color := "e3ac5c"
var permanent_drawings := false
## Scene builder: the catalogue prop being placed ("" = pick and move props), its turn, size and snapping.
var prop_def := ""
var prop_rot := 0.0
var prop_scale := 1.0
var prop_snap := true
var selected_prop := ""
## The trap the DM last clicked with the select tool ("" = none): Delete removes it.
var selected_trap := ""
var _prop_drag := false
var _prop_grab := Vector2.ZERO
var _prop_seed := 1

var _press_pos := Vector2.ZERO
var _pressed := false
var _dragging_token := ""
var _drag_start_cell := Vector2.ZERO
var _waypoints: Array[Vector2] = []
var _move_waypoints: Array[Vector2] = []
var _box_start := Vector3.INF
var _ruler: Array[Vector2] = []
var _template_origin := Vector2.INF
var _draw_points: Array[Vector2] = []
var _wall_start := Vector2.INF
var _fog_start := Vector2.INF
var _orbiting := false
var _panning := false
var _hover := ""
var _last_cell := Vector2(INF, INF)
var _box: ColorRect
## A one-off "click a spot" request (throw at, drag to): func(cell: Vector2). Esc or right-click cancels.
var _ask: Callable = Callable()
## Walking routes from NavGrid (round walls, furniture and creatures) for moves on square grids.
var use_routes := true
var _route_doors := PackedStringArray()
var _route_key := ""
var _route_wps: Array[Vector2] = []


func _ready() -> void:
	_box = ColorRect.new()
	_box.color = Color(1.0, 0.82, 0.45, 0.12)
	_box.visible = false
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_box)


func set_tool(t: StringName) -> void:
	if not (t in TOOLS):
		return
	if t in DM_TOOLS and not view.link.is_dm:
		view.message.emit("Only the DM can use that tool.", &"info")
		return
	cancel()
	if t != PROP and not selected_prop.is_empty():
		select_prop("")
	tool = t
	tool_changed.emit(t)


## Asks the user to click a spot on the board; `then` gets the cell. Anything else in progress is cancelled.
func ask_point(prompt: String, then: Callable) -> void:
	cancel()
	_ask = then
	view.message.emit(prompt + " (Esc to cancel)", &"info")


func asking() -> bool:
	return _ask.is_valid()


func cancel() -> void:
	if _ask.is_valid():
		_ask = Callable()
		view.message.emit("Cancelled.", &"info")
	_pressed = false
	_dragging_token = ""
	_waypoints.clear()
	_move_waypoints.clear()
	_ruler.clear()
	_template_origin = Vector2.INF
	_draw_points.clear()
	_wall_start = Vector2.INF
	_fog_start = Vector2.INF
	_box_start = Vector3.INF
	_box.visible = false
	_prop_drag = false
	view.props.show_ghost("", {})
	view.overlay.clear_path()
	view.overlay.clear_ruler()
	view.overlay.clear_template()
	_clear_targets()
	measured.emit("")


func on_state_changed() -> void:
	if not _dragging_token.is_empty() and not view.tokens.has(_dragging_token):
		cancel()
	if not selected_prop.is_empty():
		var rec := TableData.item(view.map(), PropModule.COLL, selected_prop)
		if rec.is_empty():
			select_prop("")
		elif not _prop_drag:
			view.props.mark(rec)


func _grid() -> Dictionary:
	return view.map().get("grid", {})


func _cell_at(screen: Vector2) -> Vector2:
	var p := view.camera.board_point(screen)
	return view.cell_of(p) if p != Vector3.INF else Vector2(INF, INF)


func _corner(c: Vector2) -> Vector2:
	if TableGrid.type_of(_grid()) == TableGrid.GRIDLESS:
		return c
	return Vector2(roundf(c.x), roundf(c.y))


# ------------------------------------------------------------------------------------------------ input

func _unhandled_input(event: InputEvent) -> void:
	if view == null or view.link == null or view.map().is_empty():
		return
	if event is InputEventMouseButton:
		_mouse_button(event as InputEventMouseButton)
	elif event is InputEventMouseMotion:
		_mouse_motion(event as InputEventMouseMotion)
	elif event is InputEventKey and (event as InputEventKey).pressed and not view.shrouded():
		_key(event as InputEventKey)


func _mouse_button(mb: InputEventMouseButton) -> void:
	var cam := view.camera
	match mb.button_index:
		MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
			if mb.pressed:
				cam.zoom_by(-1.0 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0, cam.board_point(mb.position))
			return
		MOUSE_BUTTON_RIGHT:
			if mb.pressed and _ask.is_valid():
				cancel()
				return
			if mb.pressed and tool == WALL and _wall_start != Vector2.INF:
				_wall_start = Vector2.INF
				view.overlay.clear_ruler()
				return
			if mb.pressed and tool == MOVE and not _move_waypoints.is_empty():
				_commit_click_move()
				return
			_orbiting = mb.pressed
			return
		MOUSE_BUTTON_MIDDLE:
			_panning = mb.pressed
			return
		MOUSE_BUTTON_LEFT:
			if view.shrouded():
				return  # scene prep: the map is hidden, only the camera moves
		_:
			return
	var cell := _cell_at(mb.position)
	if mb.pressed and _ask.is_valid():
		var then := _ask
		_ask = Callable()
		if is_finite(cell.x):
			then.call(cell)
		return
	if mb.pressed and mb.double_click:
		_double_click(cell, mb.position)
		return
	if mb.pressed:
		_pressed = true
		_press_pos = mb.position
		if mb.alt_pressed:
			_ping(cell)
			_pressed = false
			return
		_press(cell, mb)
	else:
		_pressed = false
		_release(cell, mb)


func _press(cell: Vector2, mb: InputEventMouseButton) -> void:
	match tool:
		SELECT:
			var hit := view.token_at(mb.position)
			if not hit.is_empty():
				_pick_object("", "")  # a token click: Delete acts on tokens, not a prop or trap picked before
				if mb.shift_pressed:
					var sel := view.selected.duplicate()
					if hit in sel:
						sel.erase(hit)
					else:
						sel.append(hit)
					view.select(sel)
				elif not (hit in view.selected):
					view.select([hit] as Array[String])
				if view.can_control(hit):
					_dragging_token = hit
					_drag_start_cell = TableData.token_pos(TableData.token(view.state(), view.map_id, hit))
					_waypoints.clear()
			else:
				var portal := TableInteriors.portal_at(view.state(), view.map_id, cell, view.link.is_dm and view.link.eyes().is_empty())
				portal_selected.emit(portal)
				if not portal.is_empty():
					return
				var picked := false
				if view.link.is_dm and view.link.eyes().is_empty():
					var trap := TrapModule.at(view.map(), cell)
					if not trap.is_empty():
						_pick_object("", trap)
						trap_selected.emit(trap)
						return
					# The DM picks a prop with the select tool too, so Delete can remove it. A drag that starts on
					# it still draws a box around tokens.
					var prop := PropsView.prop_at(view.map(), cell)
					if not prop.is_empty():
						_pick_object(prop, "")
						if not mb.shift_pressed:
							view.select([] as Array[String])
						picked = true
				if not picked:
					_pick_object("", "")
				_box_start = Vector3(mb.position.x, mb.position.y, 1.0 if mb.shift_pressed else 0.0)
		MOVE:
			if view.selected.is_empty():
				view.message.emit("Select a token first, then click where it should go.", &"info")
				return
			_move_waypoints.append(cell)
			_preview_click_move()
		RULER:
			_ruler = [TableGrid.snap(_grid(), cell), TableGrid.snap(_grid(), cell)]
			_show_ruler()
		TEMPLATE:
			_template_origin = _template_snap(cell)
			_preview_template(cell)
		PING:
			_ping(cell)
		DRAW:
			_draw_points = [cell]
		WALL:
			var p := _corner(cell)
			if _wall_start == Vector2.INF:
				_wall_start = p
			else:
				if p.distance_to(_wall_start) > 0.05:
					view.request(WallModule.CREATE, {"map": view.map_id, "walls": [{"a": [_wall_start.x, _wall_start.y], "b": [p.x, p.y], "kind": wall_kind}]})
				_wall_start = p
		FOG:
			_fog_start = cell
		PROP:
			if not prop_def.is_empty():
				place_prop(cell)
				return
			var hit := PropsView.prop_at(view.map(), cell)
			select_prop(hit)
			if not hit.is_empty():
				var rec := TableData.item(view.map(), PropModule.COLL, hit)
				_prop_grab = Vector2(float(rec.get("x", 0.0)), float(rec.get("y", 0.0))) - cell
				_prop_drag = true


func _release(cell: Vector2, mb: InputEventMouseButton) -> void:
	match tool:
		SELECT:
			if not _dragging_token.is_empty():
				if mb.position.distance_to(_press_pos) > 6.0:
					_commit_drag(cell)
				_dragging_token = ""
				view.overlay.clear_path()
				measured.emit("")
			elif _box_start != Vector3.INF:
				_finish_box(mb.position)
		RULER:
			pass
		TEMPLATE:
			if _template_origin != Vector2.INF:
				var tpl := _template_from(cell)
				view.request(TableModule.TEMPLATE_CREATE, {"map": view.map_id, "template": tpl})
				_template_origin = Vector2.INF
				view.overlay.clear_template()
				_clear_targets()
		DRAW:
			if _draw_points.size() >= 2:
				var pts: Array = []
				for p in _draw_points:
					pts.append([p.x, p.y])
				view.request(TableModule.DRAWING_CREATE, {"map": view.map_id, "points": pts, "color": draw_color, "permanent": permanent_drawings})
			_draw_points.clear()
			view.overlay.clear_ruler()
		FOG:
			if _fog_start != Vector2.INF and is_finite(cell.x):
				var a := _fog_start
				var poly := [[a.x, a.y], [cell.x, a.y], [cell.x, cell.y], [a.x, cell.y]]
				if absf(cell.x - a.x) > 0.2 and absf(cell.y - a.y) > 0.2:
					view.request(TableModule.FOG_REVEAL, {"map": view.map_id, "poly": poly})
			_fog_start = Vector2.INF
			view.overlay.clear_template()
		PROP:
			if _prop_drag and not selected_prop.is_empty():
				_prop_drag = false
				var rec := TableData.item(view.map(), PropModule.COLL, selected_prop)
				if mb.position.distance_to(_press_pos) > 6.0 and is_finite(cell.x) and not rec.is_empty():
					var to := _prop_snap_point(cell + _prop_grab, rec)
					view.request(PropModule.UPDATE, {"map": view.map_id, "id": selected_prop, "patch": {"x": to.x, "y": to.y}})
				else:
					view.props.mark(rec)


func _mouse_motion(mm: InputEventMouseMotion) -> void:
	var cam := view.camera
	if _orbiting:
		cam.orbit_by(mm.relative.x, mm.relative.y)
		return
	if _panning:
		cam.pan_by(mm.relative.x, mm.relative.y, CinematicView.fov_span(cam.cam))
		return
	var cell := _cell_at(mm.position)
	# hover
	var hit := view.token_at(mm.position) if not _pressed else _hover
	if hit != _hover:
		if view.tokens.has(_hover):
			(view.tokens[_hover] as TokenView).set_hovered(false)
		_hover = hit
		if view.tokens.has(_hover):
			(view.tokens[_hover] as TokenView).set_hovered(true)
	if not is_finite(cell.x):
		return
	# a door or stairway under the pointer lights up and says where it leads
	if view.portals != null:
		var over := TableInteriors.portal_at(view.state(), view.map_id, cell, view.link.is_dm and view.link.eyes().is_empty()) if hit.is_empty() and view.link != null else ""
		view.portals.hover(over)
		var door := WallsView.door_near(view.map(), cell, view.link.actor, view.link.is_dm) if hit.is_empty() and over.is_empty() and view.link != null else ""
		view.walls.hover_door(door, view.map(), view.link != null and view.link.is_dm, view.door_hint(door) if not door.is_empty() else "")
	match tool:
		SELECT:
			if not _dragging_token.is_empty() and mm.position.distance_to(_press_pos) > 6.0:
				_preview_drag(cell)
			elif _box_start != Vector3.INF and _pressed:
				var a := Vector2(_box_start.x, _box_start.y)
				_box.position = Vector2(minf(a.x, mm.position.x), minf(a.y, mm.position.y))
				_box.size = (mm.position - a).abs()
				_box.visible = _box.size.length() > 6.0
		MOVE:
			if not _move_waypoints.is_empty():
				_preview_click_move(cell)
		RULER:
			if _pressed and not _ruler.is_empty():
				_ruler[_ruler.size() - 1] = TableGrid.snap(_grid(), cell)
				_show_ruler()
		TEMPLATE:
			if _template_origin != Vector2.INF:
				_preview_template(cell)
		DRAW:
			if _pressed and not _draw_points.is_empty() and cell.distance_to(_draw_points.back()) > 0.12:
				_draw_points.append(cell)
				var pts: Array[Vector2] = _draw_points.duplicate()
				view.overlay.show_ruler(pts, "")
		WALL:
			if _wall_start != Vector2.INF:
				var p := _corner(cell)
				view.overlay.show_ruler([_wall_start, p] as Array[Vector2], "%s · %d ft" % [wall_kind.capitalize(), roundi(_wall_start.distance_to(p) * TableGrid.feet_per_cell(_grid()))])
		PROP:
			if not prop_def.is_empty():
				var ghost := PropBuilder.record(prop_def, Vector2.ZERO, prop_rot, prop_scale, _prop_seed)
				var at := _prop_snap_point(cell, ghost)
				ghost["x"] = at.x
				ghost["y"] = at.y
				view.props.show_ghost(prop_def, ghost)
			elif _prop_drag and _pressed and not selected_prop.is_empty() and view.props.nodes.has(selected_prop):
				var rec := TableData.item(view.map(), PropModule.COLL, selected_prop).duplicate()
				var to := _prop_snap_point(cell + _prop_grab, rec)
				rec["x"] = to.x
				rec["y"] = to.y
				view.props.place(view.props.nodes[selected_prop] as Node3D, rec)
				view.props.mark(rec)
		FOG:
			if _fog_start != Vector2.INF and _pressed:
				var a := _fog_start
				var tpl := {"shape": "cube"}
				var outline := PackedVector2Array([a, Vector2(cell.x, a.y), cell, Vector2(a.x, cell.y)])
				_show_rect(outline)
				tpl.clear()


## The table's shortcuts are input actions, so Settings → Controls can change them (the list and the
## defaults: core/settings/data/controls.json). Esc stays Esc: it always cancels.
const NUDGE_ACTIONS := {&"lantern_nudge_up": Vector2(0, -1), &"lantern_nudge_down": Vector2(0, 1), &"lantern_nudge_left": Vector2(-1, 0), &"lantern_nudge_right": Vector2(1, 0)}
const PAN_ACTIONS := {&"lantern_pan_forward": Vector3(0, 0, 1), &"lantern_pan_back": Vector3(0, 0, -1), &"lantern_pan_left": Vector3(-1, 0, 0), &"lantern_pan_right": Vector3(1, 0, 0)}


## Whether `k` is the shortcut `action`. `exact`: the modifiers must match too (so Ctrl+D isn't D);
## otherwise extra modifiers are allowed (Shift+Up still nudges, Shift+R still turns).
static func _is(k: InputEventKey, action: StringName, exact: bool = true) -> bool:
	return InputMap.has_action(action) and k.is_action_pressed(action, true, exact)


func _key(k: InputEventKey) -> void:
	var cam := view.camera
	var ctrl := k.ctrl_pressed or k.meta_pressed
	if tool == PROP and _prop_key(k, ctrl):
		return
	if k.keycode == KEY_ESCAPE:
		if _dragging_token.is_empty() and _ruler.is_empty() and _move_waypoints.is_empty() and _wall_start == Vector2.INF:
			view.select([] as Array[String])
			_pick_object("", "")
		cancel()
		return
	if _is(k, &"lantern_waypoint"):
		if not _dragging_token.is_empty():
			_waypoints.append(_last_cell)
		elif tool == RULER and not _ruler.is_empty():
			_ruler.append(_ruler.back())
		return
	if _is(k, &"lantern_confirm_move"):
		if tool == MOVE and not _move_waypoints.is_empty():
			_commit_click_move()
		return
	for action: StringName in NUDGE_ACTIONS:
		if _is(k, action, false):
			var step: Vector2 = NUDGE_ACTIONS[action]
			var mine: Array[String] = []
			for id in view.selected:
				if view.can_control(id):
					mine.append(id)
			if mine.is_empty() or k.shift_pressed:
				cam.pan_world(Vector3(step.x, 0, -step.y) * 2.0)
			else:
				_nudge(mine, _screen_step(step))
			return
	if not ctrl:
		for action: StringName in PAN_ACTIONS:
			if _is(k, action, false):
				cam.pan_world((PAN_ACTIONS[action] as Vector3) * 2.0)
				return
	if _is(k, &"lantern_turn_left"):
		cam.yaw += 45.0
	elif _is(k, &"lantern_turn_right"):
		cam.yaw -= 45.0
	elif _is(k, &"lantern_tactical_view"):
		cam.set_tactical(not cam.tactical)
	elif _is(k, &"lantern_follow_mine"):
		follow_mine()
	elif _is(k, &"lantern_photo_mode"):
		cam.set_photo(not cam.photo)
		view.message.emit("Photo mode: drag to frame, wheel to get close. %s to leave." % Settings.shortcut_text("input/photo_mode") if cam.photo else "Back to the table.", &"info")
	elif _is(k, &"lantern_frame_map"):
		cam.frame_rect(view.board.world_rect)
	elif _is(k, &"lantern_delete"):
		if delete_selection():
			get_viewport().set_input_as_handled()
	elif _is(k, &"lantern_undo", false):
		undo(k.shift_pressed)  # Ctrl+Shift+Z redoes too
		get_viewport().set_input_as_handled()  # else App's Ctrl+Z undoes a second step (it sees the key too)
	elif _is(k, &"lantern_redo"):
		undo(true)
		get_viewport().set_input_as_handled()
	else:
		for i in range(TOOLS.size()):
			if _is(k, StringName("lantern_tool_" + String(TOOLS[i]))):
				set_tool(TOOLS[i])
				return


# ------------------------------------------------------------------------------------------------ props

## Picks a catalogue prop to place ("" = back to picking and moving props) and switches to the prop tool.
func pick_prop(def_id: String) -> void:
	if tool != PROP:
		set_tool(PROP)
	prop_def = def_id
	if def_id.is_empty():
		view.props.show_ghost("", {})
	else:
		select_prop("")


func select_prop(id: String) -> void:
	selected_prop = id
	view.props.mark(TableData.item(view.map(), PropModule.COLL, id) if not id.is_empty() else {})
	prop_selected.emit(id)


## Undo (or Redo) one step, for the keys and the toolbar's buttons. A refusal ("nothing to undo", the
## 25-step reach) is said on the table; at a hosted table it arrives later, through Store's refusals.
func undo(redo: bool = false) -> void:
	var r := view.request(StateStore.REDO if redo else StateStore.UNDO, {})
	if not r.ok:
		view.message.emit(r.message, &"info")


## Delete (DM): removes what's selected: the selected tokens (heroes and monsters alike, one Undo step
## each); with no token selected, the picked prop, else the picked trap. Returns false when there was
## nothing to remove (the key is then left to anyone else who wants it).
func delete_selection() -> bool:
	if not view.link.is_dm:
		return false
	var what := ""
	var r: Result
	if not view.selected.is_empty():
		var ids: Array[String] = view.selected.duplicate()
		what = String(TableData.token(view.state(), view.map_id, ids[0]).get("name", "the token")) if ids.size() == 1 else "%d tokens" % ids.size()
		for id: String in ids:  # one action each, so each Undo brings one back
			# in a fight a monster's token leaves the initiative with it (one action: one Undo restores both)
			var del := CombatModule.token_delete(view.state(), view.map_id, id)
			r = view.request(StringName(del["type"]), del["payload"] as Dictionary)
			if not r.ok:
				break
		if r.ok:
			view.select([] as Array[String])
	elif not selected_prop.is_empty():
		var rec := TableData.item(view.map(), PropModule.COLL, selected_prop)
		what = String(rec.get("label", "")) if not String(rec.get("label", "")).is_empty() else "the prop"
		r = view.request(PropModule.DELETE, {"map": view.map_id, "id": selected_prop})
		if r.ok:
			select_prop("")
	elif not selected_trap.is_empty():
		what = "the trap"
		r = view.request(TrapModule.DELETE, {"map": view.map_id, "id": selected_trap})
		if r.ok:
			selected_trap = ""
	else:
		return false
	if r.ok:
		view.message.emit("Removed %s. Undo (%s) brings it back." % [what, Settings.shortcut_text("input/undo")], &"info")
	else:
		view.message.emit(r.message, &"info")
	return true


## What Delete acts on besides tokens: a prop or a trap the DM clicked ("" and "" = neither).
func _pick_object(prop: String, trap: String) -> void:
	selected_trap = trap
	if selected_prop != prop:
		select_prop(prop)


func place_prop(cell: Vector2) -> void:
	if prop_def.is_empty() or not is_finite(cell.x):
		return
	var rec := PropBuilder.record(prop_def, Vector2.ZERO, prop_rot, prop_scale, _prop_seed)
	var at := _prop_snap_point(cell, rec)
	rec["x"] = at.x
	rec["y"] = at.y
	var r := view.request(PropModule.CREATE, {"map": view.map_id, "prop": rec})
	if r.ok:
		_prop_seed += 1


## Where a prop goes for a board point: footprint edges on grid lines (odd sizes centre on a square, even
## sizes on a line), half squares for odd angles, or exactly there with snapping off.
func _prop_snap_point(p: Vector2, rec: Dictionary) -> Vector2:
	if not prop_snap or TableGrid.type_of(_grid()) != TableGrid.SQUARE:
		return p
	var rot := fposmod(float(rec.get("rot", 0.0)), 180.0)
	var size := TableData.vec(rec.get("size", [1, 1])) * float(rec.get("scale", 1.0))
	if is_equal_approx(rot, 90.0):
		size = Vector2(size.y, size.x)
	elif not is_zero_approx(rot):
		return (p * 2.0).round() / 2.0
	var out := p
	for axis in 2:
		var n := maxi(roundi(size[axis]), 1)
		out[axis] = roundf(p[axis]) if n % 2 == 0 else floorf(p[axis]) + 0.5
	return out


## R turns (Shift: 15°), [ and ] resize, Ctrl+D copies, Delete removes, G toggles snapping, Esc drops the
## prop in hand (the defaults: Settings → Controls changes all but Esc). Works on the prop being placed,
## else on the selected one.
func _prop_key(k: InputEventKey, _ctrl: bool) -> bool:
	var rec := TableData.item(view.map(), PropModule.COLL, selected_prop) if not selected_prop.is_empty() else {}
	if _is(k, &"lantern_prop_turn", false):
		var step := (15.0 if k.shift_pressed else 45.0)
		if not prop_def.is_empty() or rec.is_empty():
			prop_rot = fposmod(prop_rot + step, 360.0)
			measured.emit("Turn %d°" % roundi(prop_rot))
		else:
			view.request(PropModule.UPDATE, {"map": view.map_id, "id": selected_prop, "patch": {"rot": fposmod(float(rec.get("rot", 0.0)) + step, 360.0)}})
		return true
	if _is(k, &"lantern_prop_smaller") or _is(k, &"lantern_prop_bigger"):
		var d := 0.25 if _is(k, &"lantern_prop_bigger") else -0.25
		if not prop_def.is_empty() or rec.is_empty():
			prop_scale = clampf(prop_scale + d, 0.25, 4.0)
			measured.emit("Size × %.2f" % prop_scale)
		else:
			view.request(PropModule.UPDATE, {"map": view.map_id, "id": selected_prop, "patch": {"scale": clampf(float(rec.get("scale", 1.0)) + d, 0.25, 4.0)}})
		return true
	if _is(k, &"lantern_prop_copy"):
		if not rec.is_empty():
			var copy := rec.duplicate(true)
			copy.erase("id")
			copy["x"] = float(rec.get("x", 0.0)) + 1.0
			copy["seed"] = int(rec.get("seed", 0)) + 1
			view.request(PropModule.CREATE, {"map": view.map_id, "prop": copy})
			return true
	if _is(k, &"lantern_delete"):
		if not rec.is_empty():
			view.request(PropModule.DELETE, {"map": view.map_id, "id": selected_prop})
			select_prop("")
			return true
	if _is(k, &"lantern_prop_snap"):
		prop_snap = not prop_snap
		view.message.emit("Snapping to the grid is %s." % ("on" if prop_snap else "off"), &"info")
		return true
	if k.keycode == KEY_ESCAPE:
		if not prop_def.is_empty():
			pick_prop("")
			return true
	return false


## A grid step that matches what "up" means on screen at the camera's current yaw.
func _screen_step(step: Vector2) -> Vector2:
	var yaw := deg_to_rad(roundf(view.camera.yaw / 90.0) * 90.0)
	var fwd := Vector2(-sin(yaw), -cos(yaw))
	var right := Vector2(cos(yaw), -sin(yaw))
	var v := right * step.x - fwd * step.y
	return Vector2(roundf(v.x), roundf(v.y))


func follow_mine() -> void:
	var cam := view.camera
	if cam.follow != null:
		cam.set_follow(null)
		view.message.emit("Stopped following.", &"info")
		return
	var pick := ""
	for id in view.selected:
		pick = id
		break
	if pick.is_empty():
		var own := TableData.owned_tokens(view.map(), view.link.actor)
		pick = own[0] if not own.is_empty() else ""
	if pick.is_empty() or not view.tokens.has(pick):
		view.message.emit("Select a token to follow.", &"info")
		return
	cam.set_follow(view.tokens[pick] as Node3D)


# ------------------------------------------------------------------------------------------------ moving

func _preview_drag(cell: Vector2) -> void:
	var m := view.map()
	var tok := TableData.token(view.state(), view.map_id, _dragging_token)
	if tok.is_empty():
		return
	var fp := TableData.footprint(String(tok.get("size", "medium")))
	_last_cell = TableGrid.snap(_grid(), cell, fp)
	var wps: Array[Vector2] = _waypoints.duplicate()
	wps.append(_last_cell)
	_show_plan(m, tok, _routed(m, tok, wps))


## The way a token walks through the waypoints the user gave: NavGrid's route round walls, furniture and
## creatures (opening unlocked doors on the way) when the grid is square, else the straight legs. Cached
## per goal, so dragging stays smooth. Doors to open first are kept for the commit.
func _routed(m: Dictionary, tok: Dictionary, wps: Array[Vector2]) -> Array[Vector2]:
	var key := JsonUtil.stringify([String(tok.get("id", "")), TableData.token_pos(tok), wps])
	if key == _route_key:
		return _route_wps
	_route_key = key
	_route_doors = PackedStringArray()
	_route_wps = wps.duplicate()
	if use_routes and TableGrid.type_of(m.get("grid", {})) == TableGrid.SQUARE:
		var r := TableInteriors.route(m, tok, wps, view.link.actor, view.link.is_dm)
		if r.ok and not (r.value["waypoints"] as Array).is_empty():
			_route_wps.assign(r.value["waypoints"])
			_route_doors = r.value["doors"]
	return _route_wps


func _show_plan(m: Dictionary, tok: Dictionary, wps: Array[Vector2]) -> void:
	var map_now := m
	for d in _route_doors:
		map_now = TableInteriors.with_door_open(map_now, d)
	var planned := TableMovement.plan(map_now, tok, wps)
	var fp := TableData.footprint(String(tok.get("size", "medium")))
	var start := TableData.token_pos(tok)
	if planned.ok:
		var plan: Dictionary = planned.value
		var cells: Array[Vector2] = [start]
		cells.append_array(plan["path"] as Array[Vector2])
		var cost := float(plan["cost_ft"])
		var left := TableMovement.remaining_ft(tok) - cost
		var text := "%d ft" % roundi(cost)
		text += (" · %d ft left" % roundi(left)) if left >= 0.0 else (" · %d ft over" % roundi(-left))
		view.overlay.show_path(cells, _waypoints, text, left >= 0.0 or view.link.is_dm, fp * view.mpc)
		measured.emit(text)
	else:
		var cells2: Array[Vector2] = [start, wps.back()]
		view.overlay.show_path(cells2, _waypoints, planned.message.split(".")[0], false, fp * view.mpc)
		measured.emit(planned.message)


func _commit_drag(cell: Vector2) -> void:
	var tok := TableData.token(view.state(), view.map_id, _dragging_token)
	var fp := TableData.footprint(String(tok.get("size", "medium")))
	var end := TableGrid.snap(_grid(), cell, fp)
	var wps: Array[Vector2] = _waypoints.duplicate()
	wps.append(end)
	var r := _send_move(tok, _routed(view.map(), tok, wps))
	if r.ok and _is_request(r):
		view.message.emit("Move sent to the DM for approval.", &"info")
	# the rest of a multi-selection moves by the same offset
	var delta := end - _drag_start_cell
	for id in view.selected:
		if id == _dragging_token or not view.can_control(id):
			continue
		var t := TableData.token(view.state(), view.map_id, id)
		var dest := TableData.token_pos(t) + delta
		view.request(TokenModule.MOVE, {"map": view.map_id, "id": id, "path": [[dest.x, dest.y]]})
	_waypoints.clear()


## Opens the doors the route goes through (unlocked ones; a free object interaction), then moves.
func _send_move(tok: Dictionary, wps: Array[Vector2]) -> Result:
	for d in _route_doors:
		view.request(WallModule.DOOR_TOGGLE, {"map": view.map_id, "id": d})
	var path: Array = []
	for w in wps:
		path.append([w.x, w.y])
	_route_key = ""
	_route_doors = PackedStringArray()
	return view.request(TokenModule.MOVE, {"map": view.map_id, "id": String(tok.get("id", "")), "path": path})


func _is_request(r: Result) -> bool:
	if r.value is Array:
		for e: Variant in r.value:
			if e is GameEvent and (e as GameEvent).type == TableModule.REQUEST_ADDED:
				return true
	return false


func _preview_click_move(hover: Vector2 = Vector2.INF) -> void:
	var id := view.selected[0] if not view.selected.is_empty() else ""
	var tok := TableData.token(view.state(), view.map_id, id)
	if tok.is_empty():
		return
	var fp := TableData.footprint(String(tok.get("size", "medium")))
	var wps: Array[Vector2] = []
	for w in _move_waypoints:
		wps.append(TableGrid.snap(_grid(), w, fp))
	if hover != Vector2.INF:
		wps.append(TableGrid.snap(_grid(), hover, fp))
	_waypoints = wps.slice(0, _move_waypoints.size())
	_show_plan(view.map(), tok, _routed(view.map(), tok, wps))


func _commit_click_move() -> void:
	var id := view.selected[0] if not view.selected.is_empty() else ""
	if id.is_empty() or _move_waypoints.is_empty():
		return
	var tok := TableData.token(view.state(), view.map_id, id)
	var fp := TableData.footprint(String(tok.get("size", "medium")))
	var wps: Array[Vector2] = []
	for w in _move_waypoints:
		wps.append(TableGrid.snap(_grid(), w, fp))
	_send_move(tok, _routed(view.map(), tok, wps))
	_move_waypoints.clear()
	_waypoints.clear()
	view.overlay.clear_path()
	measured.emit("")


func _nudge(ids: Array[String], step: Vector2) -> void:
	for id in ids:
		var t := TableData.token(view.state(), view.map_id, id)
		var to := TableData.token_pos(t) + step
		view.request(TokenModule.MOVE, {"map": view.map_id, "id": id, "path": [[to.x, to.y]]})


func _finish_box(at: Vector2) -> void:
	var a := Vector2(_box_start.x, _box_start.y)
	var add := _box_start.z > 0.5
	_box_start = Vector3.INF
	_box.visible = false
	if at.distance_to(a) < 6.0:
		if not add:
			view.select([] as Array[String])
		return
	var r := Rect2(a, Vector2.ZERO).expand(at)
	var picked: Array[String] = []
	if add:
		picked.assign(view.selected)
	for id: String in view.tokens:
		var tv: TokenView = view.tokens[id]
		if not tv.visible or view.camera.cam.is_position_behind(tv.global_position):
			continue
		if r.has_point(view.camera.cam.unproject_position(tv.global_position)) and not (id in picked):
			picked.append(id)
	view.select(picked)
	if not picked.is_empty():
		_pick_object("", "")  # a box of tokens: Delete acts on them, not on the prop the drag started on


func _double_click(cell: Vector2, screen: Vector2) -> void:
	var hit := view.token_at(screen)
	if not hit.is_empty():
		view.focus_token(hit)
		return
	var door := WallsView.door_near(view.map(), cell, view.link.actor, view.link.is_dm)
	if door.is_empty():
		return
	var w := TableData.item(view.map(), "walls", door)
	var locked := bool((w.get("door", {}) as Dictionary).get("locked", false))
	if locked and not view.link.is_dm:
		var r := view.request(WallModule.DOOR_REQUEST, {"map": view.map_id, "id": door})
		if r.ok:
			view.message.emit("It's locked. You asked the DM to open it.", &"info")
		return
	view.request(WallModule.DOOR_TOGGLE, {"map": view.map_id, "id": door})


func _ping(cell: Vector2) -> void:
	if is_finite(cell.x):
		view.request(TableModule.PING, {"map": view.map_id, "at": [cell.x, cell.y]})


# ------------------------------------------------------------------------------------------------ ruler, templates

func _show_ruler() -> void:
	var total := 0.0
	for i in range(_ruler.size() - 1):
		total += TableGrid.distance_ft(_grid(), _ruler[i], _ruler[i + 1])
	var text := "%d ft" % roundi(total)
	view.overlay.show_ruler(_ruler, text)
	measured.emit(text)


func _template_snap(cell: Vector2) -> Vector2:
	if TableGrid.type_of(_grid()) == TableGrid.GRIDLESS:
		return cell
	if template_shape == "sphere" or template_shape == "cylinder":
		return Vector2(roundf(cell.x), roundf(cell.y))  # spheres centre on a grid corner (DMG)
	return Vector2(roundf(cell.x * 2.0) * 0.5, roundf(cell.y * 2.0) * 0.5)


func _template_from(cell: Vector2) -> Dictionary:
	var o := _template_origin
	var d := cell - o
	var ft := TableGrid.feet_per_cell(_grid())
	var size := template_size_ft
	if d.length() > 0.6:
		size = maxf(roundf(d.length() * ft / 5.0) * 5.0, 5.0)
	var dir := rad_to_deg(d.angle()) if d.length() > 0.05 else 0.0
	if template_shape == "cube" or template_shape == "line":
		dir = roundf(dir / 45.0) * 45.0 if TableGrid.type_of(_grid()) == TableGrid.SQUARE else dir
	return {"shape": template_shape, "x": o.x, "y": o.y, "dir": dir, "size": size, "width": 5.0, "height": size}


func _preview_template(cell: Vector2) -> void:
	var tpl := _template_from(cell)
	var targets := AreaTemplate.affected(view.map(), tpl)
	var names := PackedStringArray()
	_clear_targets()
	for id in targets:
		if view.tokens.has(id) and (view.tokens[id] as TokenView).visible:
			(view.tokens[id] as TokenView).set_targeted(true)
			names.append(String(TableData.token(view.state(), view.map_id, id).get("name", id)))
	var text := "%d ft %s" % [roundi(float(tpl["size"])), template_shape]
	if not names.is_empty():
		text += " · " + ", ".join(names)
	view.overlay.show_template(_grid(), tpl, text)
	measured.emit(text)


func _clear_targets() -> void:
	for id: String in view.tokens:
		var tv: TokenView = view.tokens[id]
		if tv.targeted:
			tv.set_targeted(false)


func _show_rect(outline: PackedVector2Array) -> void:
	var tpl := {"shape": "cube"}
	tpl.clear()
	var pts: Array[Vector2] = []
	for p in outline:
		pts.append(p)
	pts.append(outline[0])
	view.overlay.show_ruler(pts, "Reveal")
