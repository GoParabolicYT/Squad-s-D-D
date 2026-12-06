extends TestCase
## Campaign models in the installed game (release P0): a token carries its sealed model ("asset://<sha>")
## and the key that opens it ("model_key"); the mini stands in as a shimmering pawn while the model is on
## its way and swaps it in when Net.assets says it arrived; campaign paths the DM's PC has come through
## CampaignAssets; and the table's art direction ships inside game/ (docs/ isn't exported).

const Kit := preload("res://tests/unit/test_table_kit.gd")
const SHA := "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
const KEY := "fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210"

var holder: Node3D


func before_each() -> void:
	holder = Node3D.new()
	tree.root.add_child(holder)


func after_each() -> void:
	holder.queue_free()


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
