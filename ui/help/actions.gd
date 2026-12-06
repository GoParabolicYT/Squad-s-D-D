class_name Actions
extends RefCounted
## The one door to the shared ActionCatalog, plus small helpers actions use to reach the screen that's showing.
##
## Register an action with one line (other streams: when your screen opens, bound to the live screen):
##   Actions.add("Battle/Start a fight", "Set up a fight and roll initiative.", open_fight, {"roles": "dm",
##       "keywords": ["combat", "initiative"], "when": Actions.when_fight(false)})
## Run one: `Actions.run("Sky/Change the weather")`. What can run now depends on `Actions.context()`.
##
## The catalog lives on the scene tree's root (as metadata), so it goes away with the tree: no globals to leak
## at exit, and no autoload. The built-in actions (ActionSeed) are added the first time anyone asks.

const META := &"_lantern_action_catalog"
const HELP_GROUP := &"lantern_help_layer"


static func catalog() -> ActionCatalog:
	var root := _root()
	if root == null:
		return ActionCatalog.new()
	if root.has_meta(META):
		var c := root.get_meta(META) as ActionCatalog
		if c != null:
			return c
	var made := ActionCatalog.new()
	root.set_meta(META, made)
	ActionSeed.register(made)
	return made


## Adds (or replaces) an action: see ActionCatalog.add for `opts`.
static func add(path: String, tooltip: String, call: Callable, opts: Dictionary = {}) -> void:
	catalog().add(path, tooltip, call, opts)


static func run(path: String) -> Result:
	var r := catalog().run(path, context())
	if not r.ok:
		Bus.toast(r.message, Bus.INFO)
	return r


## What's true right now, for actions' `when` and the coach: {role ("dm" | "player" | "none"), online, hosting,
## screen (route id), phase (the table's: "lobby", "prep", "live", "break"...), actor, fight, round, my_turn,
## turn_name, turn_kind ("pc" | "monster" | "npc"), turn_owner, maps}.
static func context() -> Dictionary:
	var ctx := {"role": "none", "online": false, "hosting": false, "screen": "", "phase": "", "actor": "",
		"fight": false, "round": 0, "my_turn": false, "turn_name": "", "turn_kind": "", "turn_owner": "", "turn_id": ""}
	ctx["screen"] = String(current_id())
	ctx["hosting"] = Net.is_hosting()
	if Net.seat != null:
		ctx["online"] = Net.is_at_table()
		ctx["role"] = "dm" if Net.seat.is_dm() else "player"
		ctx["phase"] = String(Net.seat.lobby.get("phase", ""))
		ctx["actor"] = String(Net.seat.actor)
	else:
		var s := current_screen()
		var l: Variant = s.get("link") if s != null else null
		if l is TableLink:
			ctx["role"] = "dm" if (l as TableLink).is_dm else "player"  # a practice table makes you the DM
	if Store.seat != null and Store.seat.store != null:
		var st: Dictionary = Store.seat.store.state
		ctx["fight"] = CombatState.is_active(st)
		ctx["round"] = CombatState.round_number(st)
		var cur := CombatState.current(st)
		if not cur.is_empty():
			ctx["turn_id"] = String(cur.get("id", ""))
			ctx["turn_name"] = String(cur.get("name", ""))
			ctx["turn_kind"] = String(cur.get("kind", ""))
			ctx["turn_owner"] = String(cur.get("owner", ""))
			ctx["my_turn"] = not String(ctx["actor"]).is_empty() and String(cur.get("owner", "")) == String(ctx["actor"])
	return ctx


# ------------------------------------------------------------------------------------------------ `when` helpers

static func when_dm() -> Callable:
	return func(c: Dictionary) -> bool: return String(c.get("role", "")) == "dm"


static func when_online() -> Callable:
	return func(c: Dictionary) -> bool: return bool(c.get("online", false))


## True while a fight runs (`running` true) or while none does (false).
static func when_fight(running: bool) -> Callable:
	return func(c: Dictionary) -> bool: return bool(c.get("fight", false)) == running


static func when_screen(id: String) -> Callable:
	return func(c: Dictionary) -> bool: return String(c.get("screen", "")) == id


## At the table (the game table or the practice tabletop).
static func when_table() -> Callable:
	return func(c: Dictionary) -> bool: return String(c.get("screen", "")) in ["table", "tabletop"]


# ------------------------------------------------------------------------------------------------ reaching the UI

static func _root() -> Window:
	var tree := Engine.get_main_loop() as SceneTree
	return tree.root if tree != null else null


static func router() -> Router:
	var root := _root()
	if root == null:
		return null
	var scene := root.get_tree().current_scene
	if scene != null:
		var r := scene.get_node_or_null("Router") as Router
		if r != null:
			return r
	return root.find_child("Router", true, false) as Router


static func current_screen() -> Screen:
	var r := router()
	return r.current() if r != null else null


static func current_id() -> StringName:
	var r := router()
	return r.current_id() if r != null else &""


## The table screen, if it's the one showing (else null, with a toast saying where this works).
static func table_screen(say: bool = true) -> Screen:
	var s := current_screen()
	if s != null and s.get("view") is Node3D:
		return s
	if say:
		Bus.toast("That works at the table. Open the table first.", Bus.INFO)
	return null


## Calls a method on the table screen, if it has it.
static func on_table(method: StringName, args: Array = []) -> void:
	var s := table_screen()
	if s == null:
		return
	if not s.has_method(method):
		Bus.toast("That isn't on this table yet.", Bus.INFO)
		return
	s.callv(method, args)


## Picks a table tool (&"select", &"move", &"ruler", &"template", &"ping", &"draw", &"wall", &"fog", &"prop").
static func use_tool(tool_id: StringName) -> void:
	var s := table_screen()
	if s == null:
		return
	var view: Variant = s.get("view")
	var ctrl: Variant = (view as Node).get("controller") if view is Node else null
	if ctrl is Object and (ctrl as Object).has_method(&"set_tool"):
		(ctrl as Object).call(&"set_tool", tool_id)


## Opens the DM's World powers drawer on a tab ("Powers", "Sky", "Zones", "Enemies").
static func open_powers(tab: String = "") -> void:
	var s := table_screen()
	if s == null:
		return
	var b := s.find_child("PowersButton", true, false) as BaseButton
	if b == null or not b.visible:
		Bus.toast("World powers are the DM's, at a live or practice table.", Bus.INFO)
		return
	b.button_pressed = true
	var drawer := s.find_child("PowersDrawer", true, false) as Control
	if drawer == null or tab.is_empty():
		return
	for t: Node in drawer.find_children("*", "TabContainer", true, false):
		var tabs := t as TabContainer
		for i in tabs.get_tab_count():
			if tabs.get_tab_control(i).name == tab:
				tabs.current_tab = i
				return


## Presses a button by name on the current screen (when it's there and visible).
static func press(control_name: String) -> bool:
	var s := current_screen()
	var c := find_control(s, control_name)
	var b := c as BaseButton
	if b == null or not b.is_visible_in_tree() or b.disabled:
		return false
	if b.toggle_mode:
		b.button_pressed = not b.button_pressed
	else:
		b.pressed.emit()
	return true


## The first control called `control_name` under `under`, preferring one that's showing.
static func find_control(under: Node, control_name: String) -> Control:
	if under == null or control_name.is_empty():
		return null
	var first: Control = null
	for n: Node in under.find_children(control_name, "Control", true, false):
		var c := n as Control
		if c == null:
			continue
		if c.is_visible_in_tree():
			return c
		if first == null:
			first = c
	return first


## Opens the Help bar (F1) on a search, from anywhere.
static func open_help(query: String = "") -> void:
	var root := _root()
	if root == null:
		return
	var layer := root.get_tree().get_first_node_in_group(HELP_GROUP)
	if layer != null and layer.has_method(&"open_help"):
		layer.call(&"open_help", query)
	else:
		Bus.toast("Help isn't available on this screen.", Bus.INFO)


## Opens a screen after the current one, then calls `method` on it once it's showing (e.g. the Characters
## screen's open_award).
static func go_then(route: StringName, method: StringName, params: Dictionary = {}) -> void:
	Bus.go(route, params)
	var root := _root()
	if root == null:
		return
	await root.get_tree().process_frame
	var s := current_screen()
	if s != null and s.screen_id == route and s.has_method(method):
		s.call(method)
