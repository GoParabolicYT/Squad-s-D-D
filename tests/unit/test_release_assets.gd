extends TestCase
## Phase 10 release: campaign models at run time (CampaignAssets). An exported build has no imported
## res://campaign files, so the DM pack's raw .glb files are read with GLTFDocument. Every model here is a
## small synthetic one the test writes itself.

var tmp := ""


func before_each() -> void:
	tmp = "user://test_tmp/%s/" % Ids.make("ca_").to_lower()
	DirAccess.make_dir_recursive_absolute(tmp)
	CampaignAssets.clear_cache()


func after_each() -> void:
	CampaignAssets.clear_cache()
	FileTree.remove(tmp)


func test_a_glb_in_the_user_folder_loads_with_its_texture() -> void:
	_write_glb(tmp + "user/campaign/monsters/beast.glb", 1, true)
	var a := CampaignAssets.load_from("monsters/beast.glb", tmp + "user/campaign/", tmp + "dev/campaign/")
	assert_not_null(a, "the model loads")
	if a == null:
		return
	var meshes := _meshes(a)
	assert_eq(meshes.size(), 1)
	if meshes.size() == 1:
		var mi := meshes[0]
		assert_not_null(mi.mesh)
		var mat := mi.get_active_material(0) as BaseMaterial3D
		assert_not_null(mat, "the material comes along")
		if mat != null:
			assert_not_null(mat.albedo_texture, "the embedded texture comes along")
	var b := CampaignAssets.load_from("campaign/monsters/beast.glb", tmp + "user/campaign/", tmp + "dev/campaign/")
	assert_not_null(b)
	assert_true(a != b, "each call gives its own instance")
	assert_eq(CampaignAssets.cached(), 1, "the file is read once")
	a.free()
	if b != null:
		b.free()


func test_the_user_copy_wins_over_the_development_copy() -> void:
	_write_glb(tmp + "dev/campaign/monsters/m.glb", 2, false)
	var dev_only := CampaignAssets.load_from("monsters/m.glb", tmp + "user/campaign/", tmp + "dev/campaign/")
	assert_eq(_meshes(dev_only).size(), 2, "only the dev copy: the dev copy")
	_write_glb(tmp + "user/campaign/monsters/m.glb", 1, false)
	var both := CampaignAssets.load_from("monsters/m.glb", tmp + "user/campaign/", tmp + "dev/campaign/")
	assert_eq(_meshes(both).size(), 1, "both: the DM pack's copy")
	for n: Node3D in [dev_only, both]:
		if n != null:
			n.free()


func test_missing_or_unsafe_models_give_null_quietly() -> void:
	for rel: String in ["monsters/none.glb", "../escape.glb", "monsters/notes.json", "", "C:/x.glb"]:
		assert_null(CampaignAssets.load_from(rel, tmp + "user/campaign/", tmp + "dev/campaign/"), rel)
	assert_eq(CampaignAssets.cached(), 0)


func test_a_monster_from_a_dm_pack_loads() -> void:
	_write_glb(tmp + "src.glb", 3, true)
	var glb := FileAccess.get_file_as_bytes(tmp + "src.glb")
	var pack := tmp + "monsters.lanterndm"
	var zp := ZIPPacker.new()
	assert_eq(zp.open(pack), OK)
	zp.start_file("campaign/monsters/brute.glb")
	zp.write_file(glb)
	zp.close_file()
	var manifest := {"kind": DmPack.KIND, "format": DmPack.FORMAT, "files": [{"path": "campaign/monsters/brute.glb", "size": glb.size(), "sha256": HashChain.sha256_bytes(glb)}]}
	zp.start_file(DmPack.MANIFEST)
	zp.write_file(JSON.stringify(manifest).to_utf8_buffer())
	zp.close_file()
	zp.close()
	DirAccess.make_dir_recursive_absolute(tmp + "dm")
	assert_ok(DmPack.install(pack, tmp + "dm/campaign"))
	var m := CampaignAssets.load_from("monsters/brute.glb", tmp + "dm/campaign", "res://no_such_folder/campaign/")
	assert_not_null(m, "the pack's monster loads from the DM's folder")
	assert_eq(_meshes(m).size(), 3)
	if m != null:
		m.free()


func test_the_real_user_folder_and_any_model_path() -> void:
	var dir := "zz_release_test_%s" % Ids.make("m_").to_lower()
	var rel := dir + "/m.glb"
	var had := DirAccess.dir_exists_absolute(CampaignFiles.user_dir())
	_write_glb(CampaignFiles.user_dir() + rel, 1, false)
	assert_true(CampaignAssets.has_model(rel))
	assert_true(CampaignAssets.is_campaign("campaign/" + rel))
	assert_true(CampaignAssets.is_campaign("res://campaign/" + rel))
	assert_true(CampaignAssets.is_campaign(CampaignFiles.user_dir() + rel))
	assert_false(CampaignAssets.is_campaign("res://assets/characters/vax/vax.glb"))
	assert_true(CampaignAssets.exists("campaign/" + rel), "a token model path under campaign/")
	assert_false(CampaignAssets.exists("campaign/" + dir + "/other.glb"))
	for n: Node3D in [CampaignAssets.load_glb(rel), CampaignAssets.instantiate("campaign/" + rel), CampaignAssets.instantiate("res://campaign/" + rel)]:
		assert_not_null(n)
		if n != null:
			assert_eq(_meshes(n).size(), 1)
			n.free()
	assert_null(CampaignAssets.instantiate("res://no/such/model.glb"))
	FileTree.remove(CampaignFiles.user_dir() + dir)
	if not had:
		DirAccess.remove_absolute(CampaignFiles.user_dir().trim_suffix("/"))


# ------------------------------------------------------------------------------------------------ helpers

## Writes a .glb with `boxes` box meshes (with a tiny embedded texture when `textured`).
func _write_glb(path: String, boxes: int, textured: bool) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var root := Node3D.new()
	root.name = "Model"
	for i in range(boxes):
		var mi := MeshInstance3D.new()
		mi.name = "Box%d" % i
		var box := BoxMesh.new()
		var mat := StandardMaterial3D.new()
		if textured:
			var img := Image.create(4, 4, false, Image.FORMAT_RGBA8)
			img.fill(Color(0.8, 0.2, 0.1))
			mat.albedo_texture = ImageTexture.create_from_image(img)
		box.material = mat
		mi.mesh = box
		mi.position.x = float(i)
		root.add_child(mi)
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	assert_eq(doc.append_from_scene(root, state), OK)
	assert_eq(doc.write_to_filesystem(state, path), OK)
	root.free()


func _meshes(n: Node) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	if n == null:
		return out
	for c in n.find_children("*", "MeshInstance3D", true, false):
		out.append(c as MeshInstance3D)
	return out
