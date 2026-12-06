extends TestCase
## The DM's world powers (core/powers, game/powers): casts every PC plays, weather and light, lingering
## zones, hidden things players never receive, and enemies placed from the story's encounters or the
## compendium and taken away again.

class FakeView extends Node3D:
	var link: TableLink = null
	var vfx: VfxPlayer = null
	var env_node: TableEnvironment = null
	var board: Node = null
	var quality: Dictionary = {}
	var selected: Array[String] = []

	func shown_map() -> String:
		return "m"

	func world_of(cell: Vector2) -> Vector3:
		return Vector3(cell.x * 1.524, 0.0, cell.y * 1.524)

	func map() -> Dictionary:
		return {}


var s: StateStore
var view: FakeView = null


func before_each() -> void:
	var reg := Modules.registry()
	if not reg.command_types().has(PowersModule.CAST):
		PowersModule.register(reg)  # until the orchestrator registers it in core/modules.gd
	var st := Modules.initial_state()
	if not st.has(PowersModule.ROOT):
		PowersModule.initial(st)
	s = StateStore.new(reg, st)
	assert_ok(_run(TableModule.MAP_CREATE, {"id": "m", "name": "Clearing", "cols": 30, "rows": 30, "ambient": "dim"}))


func after_each() -> void:
	if view != null:
		if view.link != null:
			view.link.detach()
			view.link = null
		view.queue_free()
		view = null
	s = null


func _run(type: StringName, payload: Dictionary, role: StringName = CommandContext.DM, actor: String = "dm") -> Result:
	return s.dispatch(Command.create(type, payload, actor), CommandContext.new(actor, role, 1000))


func test_the_dm_unleashes_a_power_and_players_cannot() -> void:
	assert_ok(_run(PowersModule.CAST, {"map": "m", "power": "fireball", "at": [10, 10], "from": [2, 2], "radius_ft": 20}))
	var casts := PowersModule.casts(s.state)
	assert_eq(casts.size(), 1)
	assert_eq(String((casts[0] as Dictionary)["power"]), "fireball")
	var from: Array = (casts[0] as Dictionary)["from"]
	assert_eq([float(from[0]), float(from[1])], [2.0, 2.0], "cast from the caster's cell")
	assert_err(_run(PowersModule.CAST, {"map": "m", "power": "fireball", "at": [1, 1]}, CommandContext.PLAYER, "p1"), &"dm_only")
	assert_err(_run(PowersModule.CAST, {"map": "m", "power": "nope", "at": [1, 1]}), &"unknown_power")
	assert_err(_run(PowersModule.CAST, {"map": "m", "power": "fireball"}), &"no_point")
	assert_err(_run(PowersModule.CAST, {"map": "elsewhere", "power": "fireball", "at": [1, 1]}), &"no_map")


func test_a_cast_reaches_players_raw_and_a_try_out_never_does() -> void:
	var vis := Visibility.new(s.registry)
	var player := {"id": "p1", "role": "player"}
	var cast := {"id": "cast_1", "map": "m", "power": "lightning_strike", "at": [3.0, 3.0], "quiet": false}
	var e := {"id": "e1", "seq": 7, "type": String(PowersModule.CAST_PLAYED), "actor": "dm", "payload": {"cast": cast}}
	var r := vis.project_event(e, player, s.state)
	assert_eq(String((r["event"] as Dictionary)["type"]), String(PowersModule.CAST_PLAYED), "players get the cast itself, live")
	assert_false(bool(r["resync"]), "no snapshot needed")
	cast["quiet"] = true
	r = vis.project_event(e, player, s.state)
	assert_eq(String((r["event"] as Dictionary)["type"]), String(ActionRegistry.HIDDEN_EVENT), "a try-out stays on the DM's screen")
	assert_ok(_run(PowersModule.CAST, {"map": "m", "power": "explosion", "at": [4, 4], "quiet": true}))
	assert_eq((PowersModule.project(s.state, player)["casts"] as Array).size(), 0, "not even in a player's snapshot")


func test_weather_and_light_change_live_and_undo() -> void:
	assert_ok(_run(PowersModule.WEATHER_SET, {"map": "m", "weather": {"kind": "storm", "intensity": 0.8}}))
	assert_eq(String(PowersModule.weather(s.state, "m")["kind"]), "storm")
	assert_true(bool(PowersModule.weather(s.state, "m")["lightning"]), "a storm brings lightning")
	assert_err(_run(PowersModule.WEATHER_SET, {"map": "m", "weather": {"kind": "storm", "intensity": 0.8}}), &"no_change")
	assert_err(_run(PowersModule.WEATHER_SET, {"map": "m", "weather": {"kind": "frogs"}}), &"bad_weather")
	assert_ok(_run(PowersModule.LIGHT_SET, {"map": "m", "light": {"preset": "night_moon", "tint": "#ff3b3b", "dark": 0.4}}))
	assert_eq(String(PowersModule.light(s.state, "m")["tint"]), "#ff3b3b")
	assert_ok(_run(StateStore.UNDO, {}))
	assert_true(PowersModule.light(s.state, "m").is_empty(), "undo gives the map its own light back")
	assert_ok(_run(PowersModule.WEATHER_SET, {"map": "m", "weather": {}}))
	assert_true(PowersModule.weather(s.state, "m").is_empty(), "and the weather clears")


func test_zones_hidden_ones_stay_secret_until_revealed() -> void:
	assert_ok(_run(PowersModule.ZONE_CREATE, {"map": "m", "zone": {"kind": "wildfire", "at": [5, 5], "radius_ft": 15}}))
	assert_ok(_run(PowersModule.ZONE_CREATE, {"map": "m", "zone": {"kind": "ice", "at": [9, 9], "hidden": true}}))
	assert_eq(PowersModule.zones(s.state, "m").size(), 2)
	var player := {"id": "p1", "role": "player"}
	assert_eq((PowersModule.project(s.state, player)["zones"] as Dictionary).size(), 1, "the trap isn't in a player's state")
	var hidden: Dictionary = PowersModule.zones(s.state, "m")[1]
	assert_eq(PowersModule.project_event({"type": String(PowersModule.ZONE_ADDED), "payload": {"zone": hidden}}, player, s.state), {}, "nor its event")
	assert_ok(_run(PowersModule.ZONE_UPDATE, {"id": String(hidden["id"]), "patch": {"hidden": false}}))
	var reveal := {"type": String(PowersModule.ZONE_CHANGED), "payload": {"id": hidden["id"], "from": hidden, "to": {}, "vis_changed": true}}
	assert_null(PowersModule.project_event(reveal, player, s.state), "revealing it sends players a fresh snapshot")
	assert_err(_run(PowersModule.ZONE_CREATE, {"map": "m", "zone": {"kind": "lava_lake", "at": [1, 1]}}), &"unknown_zone")
	assert_ok(_run(PowersModule.ZONE_CLEAR, {"map": "m"}))
	assert_eq(PowersModule.zones(s.state, "m").size(), 0)
	assert_ok(_run(StateStore.UNDO, {}))
	assert_eq(PowersModule.zones(s.state, "m").size(), 2, "undo brings the zones back")


func test_a_story_group_comes_in_numbered_spread_out_and_hidden() -> void:
	var group := {"monster": "ghoul", "name": "Ghoul", "count": 3, "hidden": true}
	var cmds := EnemySpawner.spawn_commands(s.state, "m", [group], Vector2(10, 10))
	assert_eq(cmds.size(), 3)
	for c in cmds:
		assert_ok(s.dispatch(c, CommandContext.new("dm", CommandContext.DM, 1000)))
	var enemies := EnemySpawner.enemies_on(s.state, "m")
	assert_eq(enemies.size(), 1)
	assert_eq(String(enemies[0]["name"]), "Ghoul")
	assert_eq(int(enemies[0]["hidden"]), 3, "they wait in the grass")
	var toks: Dictionary = StateStore.read(s.state, "table/maps/m/tokens", {})
	var names: Array = []
	var cells: Array = []
	for t: Variant in toks.values():
		names.append(String((t as Dictionary)["name"]))
		cells.append(Vector2(float((t as Dictionary)["x"]), float((t as Dictionary)["y"])))
		assert_eq(int(((t as Dictionary)["hp"] as Dictionary)["max"]), 22, "a ghoul's hit points")
	names.sort()
	assert_eq(names, ["Ghoul 1", "Ghoul 2", "Ghoul 3"], "numbered, so combat finds the stat block")
	assert_ne(cells[0], cells[1], "each on its own cell")
	assert_eq(CombatRunner.guess_monster("Ghoul 2"), "ghoul")
	var wave := EnemySpawner.spawn_commands(s.state, "m", [{"monster": "ghoul", "name": "Ghoul", "count": 1}], Vector2(10, 10))
	assert_eq(String((wave[0].payload["token"] as Dictionary)["name"]), "Ghoul 4", "the next wave numbers on")
	var ids: Array = enemies[0]["ids"]
	for c in EnemySpawner.reveal_commands("m", ids):
		assert_ok(s.dispatch(c, CommandContext.new("dm", CommandContext.DM, 1000)))
	assert_eq(int(EnemySpawner.enemies_on(s.state, "m")[0]["hidden"]), 0, "they break cover")
	for c in EnemySpawner.remove_commands("m", ids):
		assert_ok(s.dispatch(c, CommandContext.new("dm", CommandContext.DM, 1000)))
	assert_eq(EnemySpawner.enemies_on(s.state, "m").size(), 0, "and the DM can take them all away")


func test_a_creature_missing_from_the_packs_borrows_its_stand_ins_numbers() -> void:
	var boar := {"monster": "giant_boar", "stand_in": "boar", "name": "Briar boar", "count": 1, "size": "large", "hp": 42}
	var tok := EnemySpawner.token_for(boar, "Briar boar", Vector2(5, 5), false)
	assert_eq(String(tok["size"]), "large")
	assert_eq(int((tok["hp"] as Dictionary)["max"]), 42, "the story's hit points")
	assert_true(int(tok["speed"]) > 0, "and the stand-in's speed")
	var cells := EnemySpawner.free_cells(StateStore.read(s.state, "table/maps/m", {}), Vector2(5, 5), 2, 2, [] as Array[Vector2])
	assert_eq(cells.size(), 2)
	assert_true(cells[0].distance_to(cells[1]) >= 2.0, "large creatures don't overlap")


func test_the_story_encounters_resolve_to_real_stat_blocks() -> void:
	if EncounterPresets.dir().is_empty():
		return  # the campaign lives only on the DM's and the developer's PCs
	var presets := EncounterPresets.presets()
	assert_true(presets.size() >= 10, "days 1-3 have their encounters")
	var ambush := EncounterPresets.find("d2c1_ghoul_ambush")
	assert_false(ambush.is_empty(), "day 2 opens with the ghoul ambush")
	var g: Dictionary = (ambush["groups"] as Array)[0]
	assert_eq(String(g["monster"]), "ghoul")
	assert_eq(int(g["count"]), 3, "three ghouls break into the clearing first")
	assert_true(bool(g["hidden"]))
	for p in presets:
		var all: Array = (p.get("groups", []) as Array).duplicate()
		for x: Variant in p.get("extras", []):
			all.append_array((x as Dictionary).get("groups", []))
		for gv: Variant in all:
			var gd: Dictionary = gv
			assert_false(EnemySpawner.stat_of(gd).is_empty(), "%s: %s has numbers to fight with" % [p["id"], gd.get("name")])
			if String(gd.get("monster", "")) != "commoner":
				assert_false(EnemySpawner.model_path(EnemySpawner.look_of(gd)).is_empty(), "%s: %s wears its story model" % [p["id"], gd.get("name")])
	var spawned := EnemySpawner.token_for({"monster": "bandit_captain", "count": 1}, "Bandit captain", Vector2(3, 3), false)
	assert_eq(String(spawned["model"]), "res://campaign/monsters/monster_18/monster_18.glb", "a compendium bandit captain wears the story's outlaw")


func test_every_power_and_zone_uses_real_effects() -> void:
	var lib: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://game/vfx/data/vfx_library.json"))
	var acts: Dictionary = lib["actions"]
	var kinds: Dictionary = lib["kinds"]
	var items: Dictionary = lib["items"]
	var steps: Array = []
	for g: Variant in PowerCatalog.groups():
		for p in PowerCatalog.powers_in(String((g as Array)[0])):
			for st: Variant in p.get("play", []):
				steps.append([p["id"], st])
			var leaves := String(p.get("leaves", ""))
			if not leaves.is_empty():
				assert_false(PowerCatalog.zone(leaves).is_empty(), "%s leaves a known zone" % p["id"])
	for zid in PowerCatalog.zone_ids():
		steps.append([zid, PowerCatalog.zone(zid)["look"]])
	assert_true(steps.size() > 50)
	for pair: Variant in steps:
		var st: Dictionary = (pair as Array)[1]
		var who := String((pair as Array)[0])
		if st.has("action"):
			assert_true(acts.has(String(st["action"])), "%s: action %s" % [who, st["action"]])
		if st.has("kind"):
			assert_true(kinds.has(String(st["kind"])), "%s: kind %s" % [who, st["kind"]])
		if st.has("item"):
			assert_true(items.has(String(st["item"])), "%s: item %s" % [who, st["item"]])


func test_the_world_effects_follow_the_table() -> void:
	view = FakeView.new()
	view.link = TableLink.local(s)
	tree.root.add_child(view)
	var fx := WorldFxView.attach(view)
	assert_eq(WorldFxView.attach(view), fx, "attached once")
	await wait_frames(2)
	assert_ok(view.link.request(PowersModule.WEATHER_SET, {"map": "m", "weather": {"kind": "snow"}}))
	await wait_frames(1)
	assert_true(fx.weather_emitters() > 0, "snow falls over the board")
	assert_ok(view.link.request(PowersModule.ZONE_CREATE, {"map": "m", "zone": {"kind": "darkness", "at": [6, 6]}}))
	await wait_frames(1)
	assert_eq(fx.zone_count(), 1, "the darkness lies on the ground")
	assert_ok(view.link.request(PowersModule.CAST, {"map": "m", "power": "lightning_strike", "at": [6, 6]}))
	await tree.create_timer(0.15).timeout
	assert_true(fx.flash_alpha() > 0.0, "the lightning flashes on screen")
	assert_ok(view.link.request(StateStore.UNDO, {}))
	await wait_frames(1)
	assert_eq(fx.zone_count(), 0, "undo takes the zone away; the bolt already happened")
	assert_ok(view.link.request(PowersModule.WEATHER_SET, {"map": "m", "weather": {}}))
	await wait_frames(1)
	assert_eq(fx.weather_emitters(), 0)
