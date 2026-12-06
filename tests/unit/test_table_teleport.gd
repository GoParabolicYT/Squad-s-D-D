extends TestCase
## The DM's "Send heroes" tools on the table screen (InteriorModule.TELEPORT): the picker lists who and
## where, sending puts the minis on the other map, "Bring everyone here" brings them through a door, the
## actions sit in the DM's action tree, and portal signs show for players only on hover or when near.

var screen: TableScreen


func before_each() -> void:
	screen = TableScreen.new()
	tree.root.add_child(screen)
	screen.on_enter()
	var v := screen.view
	assert_ok(v.request(TableModule.MAP_CREATE, {"id": "inn", "name": "Inn floor", "cols": 8, "rows": 8}))
	assert_ok(v.request(InteriorModule.SPACE_SET, {"map": "inn", "name": "The Copper Kettle", "kind": "tavern"}))
	assert_ok(v.request(InteriorModule.PORTAL_SET, {"portal": {"id": "front", "name": "the front door", "kind": "door",
		"a": {"space": v.map_id, "at": [3, 3.5]}, "b": {"space": "inn", "at": [4, 7.5]}}}))
	assert_ok(v.request(TokenModule.CREATE, {"map": v.map_id, "token": {"id": "ayla_t", "name": "Ayla", "at": [2.5, 3.5], "owner": "p1", "hero": "ayla"}}))


func after_each() -> void:
	screen.on_exit()
	screen.queue_free()


func _ayla_on() -> String:
	var st := screen.view.state()
	for mid: Variant in TableData.maps(st):
		if TableData.items(TableData.map_of(st, String(mid)), "tokens").has("ayla_t"):
			return String(mid)
	return ""


func test_the_picker_lists_heroes_and_places() -> void:
	screen.open_send_heroes(["ayla"])
	var dlg := screen.get_node_or_null(^"SendHeroes") as AcceptDialog
	assert_not_null(dlg, "the picker opened")
	var boxes := dlg.find_children("*", "CheckBox", true, false)
	var names: Array[String] = []
	for b: Node in boxes:
		names.append((b as CheckBox).text)
	assert_has(names, "Everyone")
	assert_has(names, "Ayla")
	var lists := dlg.find_children("*", "OptionButton", true, false)
	assert_eq(lists.size(), 2, "where, and the spot there")
	assert_true((lists[0] as OptionButton).item_count >= 3, "the world map and both maps")
	assert_true((lists[1] as OptionButton).get_item_text(0).begins_with("Any door in"))
	dlg.queue_free()


func test_sending_and_bringing_back_through_a_door() -> void:
	var home := screen.view.map_id
	assert_ok(screen.send_heroes(["ayla"], "inn"))
	assert_eq(_ayla_on(), "inn", "Ayla's mini is in the inn")
	screen.view.rebuild()
	assert_ok(screen.bring_everyone("front"))
	assert_eq(_ayla_on(), home, "back through the front door")


func test_the_send_tools_are_in_the_dms_action_tree() -> void:
	for path: String in ["Places and doors/Send heroes…", "Places and doors/Teleport the party", "Places and doors/Bring everyone through this door",
			"Scene and maps/Set something on fire", "Scene and maps/Place a light…"]:
		var a := Actions.catalog().find(path)
		assert_false(a.is_empty(), path)
		assert_false(String(a.get("tooltip", "")).is_empty(), "%s explains itself" % path)
		assert_eq(String(a.get("status", "")), "ready", path)


func test_portal_signs_show_on_hover_or_near_for_players() -> void:
	var pv := PortalsView.new()
	tree.root.add_child(pv)
	pv.sync(screen.view.state(), screen.view.map_id, false, 1.524)
	assert_false(pv.sign_shown("front"), "a player far away sees the ring only")
	pv.hover("front")
	assert_true(pv.sign_shown("front"), "pointing at it")
	pv.hover("")
	pv.set_near({"front": true})
	assert_true(pv.sign_shown("front"), "standing next to it")
	var l := pv.find_children("*", "Label3D", true, false)[0] as Label3D
	assert_eq(l.text, InteriorModule.portal_hint(screen.view.state(), InteriorModule.portals_in(screen.view.state(), screen.view.map_id, false)[0]))
	pv.queue_free()


func test_a_door_that_leads_somewhere_says_where() -> void:
	var v := screen.view
	assert_ok(v.request(WallModule.CREATE, {"map": v.map_id, "walls": [{"id": "dw", "a": [3, 3], "b": [3, 4], "kind": "door"}]}))
	v._sync()
	var hint := v.door_hint("dw")
	assert_true(hint.contains("Copper Kettle"), "the door says where it goes: %s" % hint)
	v.walls.hover_door("dw", v.map(), true, hint)
	var labels := v.walls.find_children("*", "Label3D", true, false)
	assert_true((labels[0] as Label3D).text.begins_with(hint), "the hover sign leads with where it goes")
	v.walls.hover_door("", v.map())


func test_a_one_way_link_draws_only_its_way_in() -> void:
	var v := screen.view
	assert_ok(v.request(InteriorModule.PORTAL_SET, {"portal": {"id": "chute", "name": "the chute", "kind": "trapdoor", "one_way": true,
		"a": {"space": "inn", "at": [2, 2]}, "b": {"space": v.map_id, "at": [6, 6]}}}))
	var pv := PortalsView.new()
	tree.root.add_child(pv)
	pv.sync(v.state(), v.map_id, true, 1.524)
	assert_false(pv.markers.has("chute/b"), "its landing end has no ring")
	assert_true(pv.markers.has("front/a"))
	pv.queue_free()
