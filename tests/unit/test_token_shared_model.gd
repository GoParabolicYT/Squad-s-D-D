extends TestCase
## Campaign models in the installed game (release P0): a token carries its sealed model ("asset://<sha>")
## and the key that opens it ("model_key"); the mini stands in as a shimmering pawn while the model is on
## its way and swaps it in when Net.assets says it arrived; campaign paths the DM's PC has come through
## CampaignAssets; and the table's art direction ships inside game/ (docs/ isn't exported).
## D2-SYS-17: with streaming on (the table), a sealed model on this PC opens on a worker thread
## (CampaignAssets.scene_from_glb_async) and swaps in; every token with that model shares the one read.

const Kit := preload("res://tests/unit/test_table_kit.gd")
const Release := preload("res://tests/unit/test_release_models.gd")
const SHA := "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
const KEY := "fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210"

var holder: Node3D
var _net_assets: AssetClient
var _tmp := ""


func before_each() -> void:
	holder = Node3D.new()
	tree.root.add_child(holder)


func after_each() -> void:
	holder.queue_free()
	TokenView.clear_shared()
	if _net_assets != null:
		Net.assets = _net_assets
		_net_assets = null
	if not _tmp.is_empty():
		FileTree.remove(_tmp)
		_tmp = ""


## A sealed model in an asset store Net.assets reads (as if the DM's PC had sent it): its token fields.
func _sealed_on_this_pc() -> Dictionary:
	_tmp = "user://test_tmp/%s/" % Ids.make("tvs_").to_lower()
	DirAccess.make_dir_recursive_absolute(_tmp)
	var s := ModelSeal.seal(Release.glb_bytes(2), "a test DM's secret, 32 bytes!!!!".to_utf8_buffer())
	var f := FileAccess.open(_tmp + "brute.glb", FileAccess.WRITE)
	f.store_buffer(s["bytes"] as PackedByteArray)
	f.close()
	var store := AssetStore.new(_tmp + "store/")
	var r := store.import_file(_tmp + "brute.glb")
	assert_ok(r)
	_net_assets = Net.assets
	# as this PC's cache (Net sets the client's "local" store to the hosted table's files every frame)
	Net.assets = AssetClient.new(store)
	return {"model": String((r.value as Dictionary)["uri"]), "model_key": String(s["key"])}


func _streamed(fields: Dictionary, tid: String) -> TokenView:
	var tv := TokenView.new()
	tv.stream_model = true
	holder.add_child(tv)
	var t := {"id": tid, "name": "Brute", "x": 2.5, "y": 2.5}
	t.merge(fields, true)
	tv.setup(t, TableGrid.default_grid(), null)
	return tv


func test_the_token_keeps_its_model_key() -> void:
	var s := Kit.store()
	assert_ok(Kit.blank_map(s))
	assert_ok(Kit.token(s, "brute", [2.5, 2.5], {"model": "asset://" + SHA, "model_key": KEY}))
	assert_eq(String(Kit.tok(s, "brute")["model_key"]), KEY)
	assert_ok(Kit.run(s, TokenModule.UPDATE, {"map": "m", "id": "brute", "patch": {"model_key": ""}}))
	assert_eq(String(Kit.tok(s, "brute")["model_key"]), "")


func test_a_shared_model_on_its_way_shimmers_on_a_pawn() -> void:
	var tv := TokenView.new()
	holder.add_child(tv)
	tv.setup({"id": "brute", "name": "Brute", "x": 2.5, "y": 2.5, "model": "asset://" + SHA, "model_key": KEY}, TableGrid.default_grid(), null)
	assert_eq(String(tv.model_root.name), "Pawn")
	assert_true(tv.shared_pending(), "waiting for the DM's PC to send it")
	assert_not_null(tv.meshes[0].material_overlay, "shimmering")
	tv._on_asset_ready("another file")
	assert_false(tv._shared_arrived, "someone else's model arriving changes nothing")


func test_a_campaign_model_this_pc_lacks_is_a_pawn() -> void:
	var tv := TokenView.new()
	holder.add_child(tv)
	tv.setup({"id": "x", "name": "X", "x": 2.5, "y": 2.5, "model": "res://campaign/monsters/nobody/nobody.glb"}, TableGrid.default_grid(), null)
	assert_eq(String(tv.model_root.name), "Pawn")
	assert_false(tv.shared_pending())


func test_the_art_direction_ships_with_the_game() -> void:
	assert_true(TableEnvironment.ART.begins_with("res://game/"), "not under docs/, which exports leave out")
	assert_true(FileAccess.file_exists(TableEnvironment.ART))


func test_a_sealed_model_here_opens_off_the_main_thread_and_swaps_in() -> void:
	var fields := _sealed_on_this_pc()
	var a := _streamed(fields, "a")
	var b := _streamed(fields, "b")
	assert_eq(String(a.model_root.name), "Pawn", "the mini stands in while it opens")
	assert_true(a.shared_pending())
	assert_not_null(a.meshes[0].material_overlay, "shimmering")
	for i in 600:
		if not a.shared_pending() and not b.shared_pending():
			break
		await wait_frames(1)
	assert_false(a.shared_pending(), "opened")
	assert_eq(String(a.model_root.name), "Model")
	assert_eq(String(b.model_root.name), "Model", "the second token with that model too")
	assert_true(a.meshes.size() >= 2, "the model's own meshes")
	assert_true(a.meshes[0].material_overlay != TokenView._shimmer, "no shimmer once it's in")
	var c := _streamed(fields, "c")
	assert_eq(String(c.model_root.name), "Model", "opened once: the next token has it at once")
	assert_false(c.shared_pending())


func test_a_sealed_model_with_the_wrong_key_stays_a_pawn() -> void:
	var fields := _sealed_on_this_pc()
	fields["model_key"] = "00".repeat(32)
	var a := _streamed(fields, "a")
	for i in 60:
		if not a.shared_pending():
			break
		await wait_frames(1)
	assert_false(a.shared_pending(), "given up")
	assert_eq(String(a.model_root.name), "Pawn")
	assert_true(a.meshes[0].material_overlay != TokenView._shimmer, "no shimmer: nothing is coming")
