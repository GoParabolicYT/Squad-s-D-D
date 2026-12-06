extends TestCase
## InteriorPack (game/interiors/interior_pack.gd): a folder of interior scenes plus index.json becomes
## maps, interiors and portals, as ordinary commands. Also checks the DM's own campaign pack, when this
## PC has one, builds without a single refused command.

const Kit := preload("res://tests/unit/test_table_kit.gd")
const Interiors := preload("res://tests/unit/test_interiors.gd")
const DIR := "user://test_interior_pack"


func before_each() -> void:
	DirAccess.make_dir_recursive_absolute(DIR)
	_write("hut__ground.scene.json", {"format": "lantern.scene", "version": 1, "name": "Hut",
		"map": {"cols": 6, "rows": 6, "ambient": "dim"},
		"walls": [{"id": "w_n", "a": [0, 0], "b": [6, 0], "kind": "wall"}, {"id": "door1", "a": [2, 6], "b": [3, 6], "kind": "door"}],
		"props": [{"def": "crate", "at": [1.5, 1.5], "blocks_move": true}], "tokens": [{"name": "Rat", "at": [4.5, 4.5], "size": "tiny"}]})
	_write("hut__cellar.scene.json", {"format": "lantern.scene", "version": 1, "name": "Hut cellar",
		"map": {"cols": 4, "rows": 4, "ambient": "dark"}, "walls": [], "props": [], "tokens": []})
	_write("index.json", {"interiors": [{"id": "hut", "name": "The Hut", "kind": "cottage", "place_id": "village",
		"maps": [{"floor": "ground", "file": "hut__ground.scene.json"}, {"floor": "cellar", "file": "hut__cellar.scene.json"}],
		"portals": [
			{"id": "front", "kind": "door", "from": {"map": "hut__ground", "at": [2.5, 5.5]}, "to": {"map": "overland", "place_id": "village", "at": null}},
			{"id": "down", "kind": "stairs_down", "from": {"map": "hut__ground", "at": [4.5, 1.5]}, "to": {"map": "hut__cellar", "at": [1.5, 1.5]}},
			{"id": "up", "kind": "stairs_up", "from": {"map": "hut__cellar", "at": [1.5, 1.5]}, "to": {"map": "hut__ground", "at": [4.5, 1.5]}}]}]})


func _write(file: String, data: Dictionary) -> void:
	var f := FileAccess.open(DIR.path_join(file), FileAccess.WRITE)
	f.store_string(JSON.stringify(data, "\t"))
	f.close()


func _build(s: StateStore, commands: Array) -> int:
	var refused := 0
	for c: Variant in commands:
		var cmd: Dictionary = c
		var r := Kit.run(s, StringName(cmd["type"]), cmd["payload"])
		if not r.ok:
			refused += 1
			print("  refused %s: %s" % [String(cmd["type"]), r.message])
	return refused


func test_a_pack_builds_its_floors_interiors_and_portals() -> void:
	var s := Interiors.store_with_interiors()
	assert_ok(Kit.blank_map(s))
	var r := InteriorPack.load_dir(DIR)
	assert_ok(r)
	assert_eq(_build(s, (r.value as Dictionary)["commands"]), 0, "every command accepted")
	assert_false(TableData.map_of(s.state, "hut__ground").is_empty())
	assert_false(TableData.map_of(s.state, "hut__cellar").is_empty())
	assert_eq(String(TableData.root(s.state).get("active_map", "")), "m", "nobody's screen jumps to a pack map")
	assert_eq(String((InteriorModule.spaces(s.state)["hut__cellar"] as Dictionary)["name"]), "The Hut: Cellar")
	assert_eq(String((InteriorModule.spaces(s.state)["hut__ground"] as Dictionary)["kind"]), "cottage")
	var ports := InteriorModule.portals(s.state)
	assert_eq(ports.size(), 3)
	assert_eq(String((ports["hut__down"] as Dictionary)["kind"]), "stairs")
	assert_true(bool((ports["hut__down"] as Dictionary)["one_way"]), "a stair listed both ways is two one-way links")
	assert_false(bool((ports["hut__front"] as Dictionary)["one_way"]), "the front door works both ways")


func test_heroes_walk_in_from_the_road_and_down_the_stairs() -> void:
	var s := Interiors.store_with_interiors()
	assert_eq(_build(s, (InteriorPack.load_dir(DIR).value as Dictionary)["commands"]), 0)
	assert_eq(String(InteriorModule.location(s.state, "ayla")["space"]), InteriorModule.OVERLAND, "out on the road")
	assert_ok(Kit.run(s, InteriorModule.USE, {"portal": "hut__front", "heroes": ["ayla"]}))
	assert_eq(String(InteriorModule.location(s.state, "ayla")["space"]), "hut__ground")
	assert_ok(Kit.run(s, InteriorModule.PLACE, {"heroes": ["ayla"], "space": "hut__ground", "at": [4.5, 2.5]}))
	assert_ok(Kit.run(s, InteriorModule.USE, {"portal": "hut__down", "heroes": ["ayla"]}))
	assert_eq(String(InteriorModule.location(s.state, "ayla")["space"]), "hut__cellar")


func test_loading_twice_never_builds_a_map_again() -> void:
	var s := Interiors.store_with_interiors()
	assert_eq(_build(s, (InteriorPack.load_dir(DIR).value as Dictionary)["commands"]), 0)
	var again := InteriorPack.load_dir(DIR, [], TableData.maps(s.state))
	assert_ok(again)
	for c: Variant in (again.value as Dictionary)["commands"]:
		assert_ne(StringName((c as Dictionary)["type"]), TableModule.MAP_CREATE)


func test_a_door_onto_another_places_street_joins_up_once_both_are_loaded() -> void:
	_write("lane__street.scene.json", {"format": "lantern.scene", "version": 1, "name": "Village lane",
		"map": {"cols": 8, "rows": 5, "ambient": "bright"}, "walls": [], "props": [], "tokens": []})
	_write("index.json", {"interiors": [
		{"id": "hut", "name": "The Hut", "kind": "cottage", "place_id": "village",
			"maps": [{"floor": "ground", "file": "hut__ground.scene.json"}],
			"portals": [{"id": "front", "kind": "door", "from": {"map": "hut__ground", "at": [2.5, 5.5]},
				"to": {"map": "lane__street", "place_id": "village", "at": [3.5, 1.5]}}]},
		{"id": "lane", "name": "The Village (DM: the cult runs it)", "kind": "village", "place_id": "village",
			"loading": {"title": "The Village", "subtitle": "Smoke from every chimney.", "art_tags": ["night"],
				"tips": [{"text": "Walk up to a door to go inside.", "example": "'We go into the hut.'"}]},
			"ambience": "town", "music": "town",
			"maps": [{"floor": "street", "file": "lane__street.scene.json",
				"emitters": [{"at": [6.5, 4.5], "sound": "amb.river", "radius": 40, "label": "The brook"}]}], "portals": []}]})
	var s := Interiors.store_with_interiors()
	assert_eq(_build(s, (InteriorPack.load_dir(DIR, ["hut"]).value as Dictionary)["commands"]), 0, "the hut alone loads")
	var front: Dictionary = InteriorModule.portals(s.state)["hut__front"]
	assert_eq(String((front["b"] as Dictionary)["space"]), InteriorModule.OVERLAND, "without the street on the table the door leads outside")
	assert_eq(String((front["b"] as Dictionary)["place"]), "village")
	var later := InteriorPack.load_dir(DIR, ["lane"], TableData.maps(s.state))
	assert_ok(later)
	assert_eq(_build(s, (later.value as Dictionary)["commands"]), 0, "loading the street later is accepted")
	front = InteriorModule.portals(s.state)["hut__front"]
	assert_eq(String((front["b"] as Dictionary)["space"]), "lane__street", "and joins the hut's door to it")
	var lane: Dictionary = InteriorModule.spaces(s.state)["lane__street"]
	assert_eq(String(lane["kind"]), "village")
	assert_eq(String(lane["name"]), "The Village", "players see the loading title, never the DM's own name for a place")
	assert_eq(String(lane["subtitle"]), "Smoke from every chimney.")
	assert_has(lane["art_tags"], "night")
	var dest := SpaceDirector.destination(s.state, "lane__street", "ayla", false)
	assert_eq((dest["tips"] as Array).size(), 1, "the place's own tips reach the loading screen")
	assert_eq(String(((dest["tips"] as Array)[0] as Dictionary)["example"]), "'We go into the hut.'")
	assert_has(dest["tips_tags"], "travel")
	var sound := SpaceDirector.sound_for(s.state, "lane__street")
	assert_eq(String(sound["ambience"]), "town", "the street sounds like a town")
	assert_eq(String(sound["music"]), "town")
	assert_eq((sound["emitters"] as Array).size(), 1, "with a point sound where the brook runs")
	assert_eq(String(((sound["emitters"] as Array)[0] as Dictionary)["sound"]), "amb.river")
	assert_eq(String(SpaceDirector.sound_for(s.state, "hut__ground")["ambience"]), "", "a place without its own sound leaves the current one alone")
	assert_ok(Kit.run(s, InteriorModule.PLACE, {"heroes": ["ayla"], "space": "hut__ground", "at": [2.5, 4.5]}))
	assert_ok(Kit.run(s, InteriorModule.USE, {"portal": "hut__front", "heroes": ["ayla"]}))
	assert_eq(String(InteriorModule.location(s.state, "ayla")["space"]), "lane__street", "out of the door onto the lane")
	assert_ok(Kit.run(s, InteriorModule.USE, {"portal": "hut__front", "heroes": ["ayla"]}))
	assert_eq(String(InteriorModule.location(s.state, "ayla")["space"]), "hut__ground", "and back in")


func test_the_campaign_pack_on_this_pc_builds_cleanly() -> void:
	if not InteriorPack.has_campaign_pack():
		assert_true(true, "no campaign pack on this PC")
		return
	var s := Interiors.store_with_interiors()
	var r := InteriorPack.load_dir(InteriorPack.campaign_dir())
	assert_ok(r)
	if not r.ok:
		return
	var v: Dictionary = r.value
	assert_eq(_build(s, v["commands"]), 0, "every floor, interior and portal of the campaign pack is accepted")
	print("  campaign pack: %d interiors, %d maps, %d portals" % [(v["interiors"] as Array).size(), (v["maps"] as Array).size(), InteriorModule.portals(s.state).size()])
	for mid: String in v["maps"]:
		var m := TableData.map_of(s.state, mid)
		assert_false(m.is_empty(), "%s was built" % mid)
	var stuck := InteriorModule.spaces_without_exit(s.state)
	assert_true(stuck.is_empty(), "every place in the pack has a visible way out: %s" % ", ".join(PackedStringArray(stuck)))
	# what players read: every door's hover text and every place's "You are now in" banner names a real, player-safe
	# place (never a map id, never a DM note), printed so a person can read them all
	for mid: String in v["maps"]:
		var banner := SpaceDirector.banner_text(s.state, mid)
		assert_true(_player_safe(banner), "%s's banner reads '%s'" % [mid, banner])
		var hints: Array[String] = []
		for p: Dictionary in InteriorModule.portals_in(s.state, mid, false):
			if bool(p.get("one_way", false)) and String(p.get("side", "a")) == "b":
				continue  # the arriving end of a one-way link (a stair listed both ways): not a way to use from here
			var hint := InteriorModule.portal_hint(s.state, p)
			assert_true(_player_safe(hint) and hint.length() > 8, "%s: door %s reads '%s'" % [mid, String(p.get("id", "")), hint])
			hints.append(hint)
		print("  %s | %s" % [banner, " / ".join(PackedStringArray(hints))])


## Text players see: not empty, no map ids (a__b), no DM notes or encounter codes.
static func _player_safe(text: String) -> bool:
	return not text.strip_edges().is_empty() and not text.contains("__") and not text.contains("DM") \
		and RegEx.create_from_string("\\bd\\d+c\\d+").search(text) == null


func test_each_interior_gets_floor_and_wall_materials_by_kind_and_floor() -> void:
	var s := Interiors.store_with_interiors()
	assert_ok(Kit.blank_map(s))
	assert_eq(_build(s, (InteriorPack.load_dir(DIR).value as Dictionary)["commands"]), 0)
	var ground := InteriorSurfaces.for_map(s.state, "hut__ground")
	assert_eq(String((ground["floor"] as Dictionary)["id"]), "weathered_planks", "a cottage has plank floors")
	assert_eq(String((ground["wall"] as Dictionary)["id"]), "brown_planks_03")
	var cellar := InteriorSurfaces.for_map(s.state, "hut__cellar")
	assert_eq(String((cellar["floor"] as Dictionary)["id"]), "slate_floor", "any building's cellar is stone")
	assert_true(String(((cellar["wall"] as Dictionary)["files"] as Dictionary)["normal"]).ends_with("stacked_stone_wall_nor_gl_4k.jpg"))
	assert_true(InteriorSurfaces.for_map(s.state, "m").is_empty(), "ordinary maps keep the table's own look")
	var data := InteriorSurfaces.data()
	for kind: String in InteriorModule.SPACE_KINDS:
		var k: Dictionary = (data["kinds"] as Dictionary).get(kind, {})
		assert_false(k.is_empty(), "%s has materials" % kind)
		assert_true((data["sets"] as Dictionary).has(String(k.get("floor", ""))) and (data["sets"] as Dictionary).has(String(k.get("wall", ""))), "%s names known sets" % kind)
