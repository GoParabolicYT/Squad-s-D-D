extends Control
## A look at the battle screen without hosting a table: a local table with two sample heroes (invented:
## Sample Fighter and Sample Rogue), a map with two goblin tokens, and SRD monsters only.
##
##   Godot --path . res://ui/screens/combat/combat_demo.tscn -- [--view=dm|player] [--fight] [--steps]
##       [--scale=1.0] [--shot=<abs path>.png]
##
## --fight starts a fight at once (the heroes and 2 goblins on one initiative); --steps also plays a few
## turns (an attack, a hit, a condition). --view=player shows the first hero's player through the spoiler
## firewall. --shot saves a 1366x768 screenshot and quits.

const SIZE := Vector2i(1366, 768)
const PLAYER := "player_1"

var store: StateStore
var link: CombatLink
var screen: CombatScreen
var hero_ids: Array[String] = []


func _ready() -> void:
	var args := _args()
	if DisplayServer.get_name() != "headless":
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = SIZE
	get_tree().root.theme = ThemeFactory.build(false)
	get_tree().root.content_scale_factor = float(args.get("scale", "1.0"))
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg := Panel.new()
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	store = sample_store()
	hero_ids = sample_heroes(store)
	var dm_link := CombatLink.new(store, _send_as.bind("dm", CommandContext.DM), {"id": "dm", "role": "dm"}, CombatDice.new(), _undo)
	dm_link.map_id = "m"
	if args.has("fight") or args.has("steps"):
		var specs: Array = []
		for h: String in hero_ids:
			specs.append(CombatRunner.character_spec(h))
		specs.append_array(CombatRunner.monster_specs("goblin", 2, true))
		dm_link.check(dm_link.runner.start(specs, "Ambush on the road"))
	if args.has("steps"):
		_play_steps(dm_link)
	if String(args.get("view", "dm")) == "player":
		link = CombatLink.new(store, _send_as.bind(PLAYER, CommandContext.PLAYER), {"id": PLAYER, "role": "player"})
	else:
		link = dm_link

	var dialogs := Control.new()
	dialogs.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dialogs.mouse_filter = Control.MOUSE_FILTER_IGNORE
	screen = CombatScreen.new()
	screen.params = {"link": link}
	add_child(screen)
	add_child(dialogs)
	dialogs.add_to_group(Modal.LAYER_GROUP)
	var toasts := ToastLayer.new()
	add_child(toasts)
	Bus.toast_requested.connect(func(text: String, kind: StringName, action_label: String, action: Callable) -> void: toasts.show_toast(text, kind, action_label, action))
	screen.on_enter()

	if args.has("shot"):
		for i in range(12):
			await get_tree().process_frame
		var path := String(args["shot"])
		var err := get_viewport().get_texture().get_image().save_png(path)
		print("battle demo: saved %s (%s)" % [path, error_string(err)])
		get_tree().quit()


## A table with the map, character and combat modules, and a 12x12 map with two goblin tokens.
static func sample_store() -> StateStore:
	var reg := ActionRegistry.new()
	TableModule.register(reg)
	CharacterModule.register(reg)
	CombatModule.register(reg)
	var state := {"format": 1}
	TableModule.initial(state)
	CharacterModule.initial(state)
	CombatModule.initial(state)
	var s := StateStore.new(reg, state)
	_run(s, TableModule.MAP_CREATE, {"id": "m", "name": "The road", "cols": 12, "rows": 12, "ambient": "bright"})
	_run(s, TokenModule.CREATE, {"map": "m", "token": {"id": "g1", "name": "Goblin 1", "at": [6.5, 3.5]}})
	_run(s, TokenModule.CREATE, {"map": "m", "token": {"id": "g2", "name": "Goblin 2", "at": [7.5, 3.5]}})
	return s


## Two invented heroes: a fighter for player_1 and a rogue for player_2.
static func sample_heroes(s: StateStore) -> Array[String]:
	var out: Array[String] = []
	var sheets := [
		{"owner": PLAYER, "sheet": {"name": "Sample Fighter", "species": "human", "background": "acolyte",
			"abilities": {"str": 16, "dex": 12, "con": 14, "int": 10, "wis": 12, "cha": 8}, "classes": [{"id": "fighter", "level": 3}],
			"proficiencies": {"skills": ["athletics", "perception"]},
			"inventory": [{"uid": "itm_a", "item": "chain_mail", "equipped": true}, {"uid": "itm_b", "item": "longsword", "equipped": true}], "currency": {"gp": 10}}},
		{"owner": "player_2", "sheet": {"name": "Sample Rogue", "species": "human", "background": "acolyte",
			"abilities": {"str": 10, "dex": 16, "con": 12, "int": 12, "wis": 10, "cha": 14}, "classes": [{"id": "rogue", "level": 3}],
			"proficiencies": {"skills": ["stealth", "perception", "acrobatics", "deception"]},
			"inventory": [{"uid": "itm_c", "item": "leather_armor", "equipped": true}, {"uid": "itm_d", "item": "shortsword", "equipped": true},
				{"uid": "itm_e", "item": "shortbow", "equipped": true}], "currency": {"gp": 10}}},
	]
	for h: Dictionary in sheets:
		var id := Ids.make("chr_")
		var r := _run(s, CharacterModule.CREATE, {"record": {"sheet": h["sheet"]}, "new_id": id, "owner": h["owner"]})
		if r.ok:
			out.append(id)
		else:
			push_warning("battle demo: %s" % r.message)
	return out


static func _run(s: StateStore, type: StringName, payload: Dictionary, actor: String = "dm", role: StringName = CommandContext.DM) -> Result:
	return s.dispatch(Command.create(type, payload, actor), CommandContext.new(actor, role, Time.get_ticks_msec()))


func _send_as(type: StringName, payload: Dictionary, actor: String, role: StringName) -> Result:
	return _run(store, type, payload, actor, role)


func _undo() -> Result:
	return _run(store, StateStore.UNDO, {})


## A few steps, so the log, the HP and the conditions have something to show.
func _play_steps(l: CombatLink) -> void:
	for i in 3:
		var state := store.state
		var cur := CombatState.current(state)
		if cur.is_empty():
			break
		var foes: Array[String] = []
		for c: Dictionary in CombatState.in_order(state):
			if (String(c.get("kind", "")) == "pc") != (String(cur.get("kind", "")) == "pc") and not CombatState.is_defeated(state, c):
				foes.append(String(c["id"]))
		var acts := CombatRunner.actions_for(state, cur)
		if not foes.is_empty() and not acts.is_empty():
			l.runner.attack(String(cur["id"]), foes[0], acts[0])
		l.check(l.runner.next_turn())
	var any_goblin := ""
	for c: Dictionary in CombatState.in_order(store.state):
		if String(c.get("monster", "")) == "goblin":
			any_goblin = String(c["id"])
	if not any_goblin.is_empty():
		l.request(CombatModule.CONDITION_ADD, {"target": any_goblin, "condition": "frightened", "duration": {"kind": "rounds", "rounds": 2, "who": any_goblin}})


func _args() -> Dictionary:
	var out := {}
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--"):
			var kv := a.substr(2).split("=", true, 1)
			out[kv[0]] = kv[1] if kv.size() > 1 else "true"
	return out
