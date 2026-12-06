extends TestCase
## Perf ticket PERF-013: campaign models read at run time (CampaignAssets) get mipmapped textures, can be read on
## a worker thread ahead of time, and the synchronous API still behaves as before. Every model is a small
## synthetic one the test writes itself.

var tmp := ""


func before_each() -> void:
	tmp = "user://test_tmp/%s/" % Ids.make("pca_").to_lower()
	DirAccess.make_dir_recursive_absolute(tmp)
	CampaignAssets.clear_cache()


func after_each() -> void:
	CampaignAssets.clear_cache()
	FileTree.remove(tmp)


func test_textures_read_at_run_time_have_mipmaps() -> void:
	_write_glb(tmp + "user/campaign/monsters/beast.glb")
	var n := CampaignAssets.load_from("monsters/beast.glb", tmp + "user/campaign/", tmp + "dev/campaign/")
	assert_not_null(n, "the model loads")
	var img := _albedo_image(n)
	assert_not_null(img, "its texture comes along")
	if img != null:
		assert_true(img.has_mipmaps(), "the texture has mipmaps (no shimmer at table distance)")
		assert_eq(img.get_width(), 64, "full size kept")
	if n != null:
		n.free()


func test_a_requested_model_is_read_on_a_worker_and_then_served_from_the_cache() -> void:
	_write_glb(tmp + "user/campaign/monsters/a.glb")
	CampaignAssets.request_from("monsters/a.glb", tmp + "user/campaign/", tmp + "dev/campaign/")
	var waited := 0
	while not CampaignAssets.is_ready_from("monsters/a.glb", tmp + "user/campaign/", tmp + "dev/campaign/") and waited < 10000:
		OS.delay_msec(2)
		waited += 2
	assert_true(waited < 10000, "the worker finishes")
	assert_eq(CampaignAssets.cached(), 1, "the worker's read is in the cache")
	var n := CampaignAssets.load_from("monsters/a.glb", tmp + "user/campaign/", tmp + "dev/campaign/")
	assert_not_null(n)
	assert_eq(CampaignAssets.cached(), 1, "read once")
	var img := _albedo_image(n)
	assert_true(img != null and img.has_mipmaps(), "worker reads get mipmaps too")
	if n != null:
		n.free()


func test_loading_while_a_worker_still_reads_waits_for_that_read() -> void:
	_write_glb(tmp + "user/campaign/monsters/b.glb")
	CampaignAssets.request_from("monsters/b.glb", tmp + "user/campaign/", tmp + "dev/campaign/")
	CampaignAssets.request_from("monsters/b.glb", tmp + "user/campaign/", tmp + "dev/campaign/")  # asking twice is harmless
	var n := CampaignAssets.load_from("monsters/b.glb", tmp + "user/campaign/", tmp + "dev/campaign/")
	assert_not_null(n, "the synchronous call still answers")
	assert_eq(CampaignAssets.cached(), 1)
	assert_true(CampaignAssets.is_ready_from("monsters/b.glb", tmp + "user/campaign/", tmp + "dev/campaign/"))
	if n != null:
		n.free()


func test_missing_models_are_ready_at_once_and_load_null() -> void:
	CampaignAssets.request_from("monsters/none.glb", tmp + "user/campaign/", tmp + "dev/campaign/")
	assert_true(CampaignAssets.is_ready_from("monsters/none.glb", tmp + "user/campaign/", tmp + "dev/campaign/"))
	assert_null(CampaignAssets.load_from("monsters/none.glb", tmp + "user/campaign/", tmp + "dev/campaign/"))
	assert_eq(CampaignAssets.cached(), 0)


func test_a_model_in_memory_is_read_on_a_worker() -> void:
	_write_glb(tmp + "m.glb")
	var bytes := FileAccess.get_file_as_bytes(tmp + "m.glb")
	CampaignAssets.scene_from_glb_async("job1", bytes)
	var waited := 0
	while not CampaignAssets.scene_async_ready("job1") and waited < 10000:
		OS.delay_msec(2)
		waited += 2
	var scene := CampaignAssets.scene_async_take("job1")
	assert_not_null(scene, "the scene arrives")
	assert_null(CampaignAssets.scene_async_take("job1"), "taken once")
	assert_true(CampaignAssets.scene_async_ready("unknown"), "no such job: nothing to wait for")
	if scene != null:
		var n := CampaignAssets.node_of(scene)
		var img := _albedo_image(n)
		assert_true(img != null and img.has_mipmaps())
		n.free()
	assert_null(CampaignAssets.scene_from_glb(PackedByteArray()), "empty bytes: null, as before")


func test_other_gltf_reads_are_untouched() -> void:
	_write_glb(tmp + "plain.glb")
	var first := CampaignAssets.load_from("plain.glb", tmp, tmp + "dev/")  # registers the mipmap reader
	assert_not_null(first)
	if first != null:
		first.free()
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	state.handle_binary_image = GLTFState.HANDLE_BINARY_EMBED_AS_UNCOMPRESSED
	assert_eq(doc.append_from_file(tmp + "plain.glb", state), OK)
	var root := doc.generate_scene(state)
	var img := _albedo_image(root)
	assert_true(img != null and not img.has_mipmaps(), "a GLTFDocument read without the flag decodes as the engine does")
	if root != null:
		root.free()


func _write_glb(path: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var root := Node3D.new()
	root.name = "Model"
	var mi := MeshInstance3D.new()
	mi.name = "Box"
	var box := BoxMesh.new()
	var mat := StandardMaterial3D.new()
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.8, 0.2, 0.1))
	mat.albedo_texture = ImageTexture.create_from_image(img)
	box.material = mat
	mi.mesh = box
	root.add_child(mi)
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	assert_eq(doc.append_from_scene(root, state), OK)
	assert_eq(doc.write_to_filesystem(state, path), OK)
	root.free()


func _albedo_image(n: Node) -> Image:
	if n == null:
		return null
	for c in n.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		var mat := mi.get_active_material(0) as BaseMaterial3D
		if mat != null and mat.albedo_texture != null:
			return mat.albedo_texture.get_image()
	return null
