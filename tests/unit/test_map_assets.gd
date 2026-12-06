extends TestCase
## Map pictures between PCs: a map names its picture by the sha256 of its bytes ("image_hash"), saved scenes
## carry it, and the table asks the net layer's asset transfer for it (TableAssets), showing progress until
## it arrives. The DM's own copy ("image") is used wherever it exists.

const Kit := preload("res://tests/unit/test_table_kit.gd")


## Stands in for the net layer's content-addressed assets (request / path_for / ready / progress).
class FakeAssets:
	extends RefCounted
	signal ready(asset_hash: String)
	signal progress(asset_hash: String, fraction: float)
	var asked: Array[String] = []
	var files: Dictionary = {}

	func request(asset_hash: String) -> void:
		asked.append(asset_hash)

	func path_for(asset_hash: String) -> String:
		return String(files.get(asset_hash, ""))


var files: Array[String] = []


func after_each() -> void:
	for f in files:
		DirAccess.remove_absolute(f)
	files.clear()


func picture(color: Color) -> String:
	var img := Image.create(8, 8, false, Image.FORMAT_RGB8)
	img.fill(color)
	var path := "user://test_map_assets_%d.png" % Time.get_ticks_usec()
	img.save_png(path)
	files.append(path)
	return path


func test_a_map_keeps_a_proper_image_hash_and_drops_anything_else() -> void:
	var s := Kit.store()
	var h := "ab".repeat(32)
	assert_ok(Kit.run(s, TableModule.MAP_CREATE, {"id": "m", "name": "Crypt", "image": "user://maps/crypt.png", "image_hash": h.to_upper()}))
	assert_eq(String(Kit.map(s)["image_hash"]), h, "kept, in lower case")
	assert_ok(Kit.run(s, TableModule.MAP_UPDATE, {"map": "m", "patch": {"image_hash": "../../etc/passwd"}}))
	assert_eq(String(Kit.map(s)["image_hash"]), "", "not a sha256: dropped")
	assert_ok(Kit.run(s, StateStore.UNDO, {}))
	assert_eq(String(Kit.map(s)["image_hash"]), h)
	assert_true(TableModule.is_sha256(h))
	assert_false(TableModule.is_sha256("xyz"))


func test_a_scene_names_its_picture_by_hash() -> void:
	var pic := picture(Color(0.4, 0.2, 0.1))
	var want := FileAccess.get_sha256(pic)
	assert_eq(TableAssets.hash_file(pic), want)
	assert_eq(TableAssets.hash_file("user://no_such_picture.png"), "")
	var scene := {"format": TableSceneIO.FORMAT, "version": 1, "name": "Cellar", "map": {"cols": 8, "rows": 8, "image": pic}}
	var create: Dictionary = TableSceneIO.commands(scene, "scene_cellar")[0]["payload"]
	assert_eq(String(create["image_hash"]), want, "worked out from the picture")
	var s := Kit.store()
	assert_ok(Kit.run(s, TableModule.MAP_CREATE, create))
	var saved := TableSceneIO.to_scene(TableData.map_of(s.state, "scene_cellar"))
	assert_eq(String((saved["map"] as Dictionary)["image_hash"]), want, "and saved with the scene")
	var elsewhere := scene.duplicate(true)
	(elsewhere["map"] as Dictionary)["image"] = "user://not_on_this_pc.png"
	(elsewhere["map"] as Dictionary)["image_hash"] = want
	assert_eq(String(TableSceneIO.commands(elsewhere, "x")[0]["payload"]["image_hash"]), want, "a saved hash is kept when the file isn't here")


func test_the_table_asks_for_a_picture_once_and_hears_when_it_arrives() -> void:
	var src := FakeAssets.new()
	var assets := TableAssets.new()
	var h := "cd".repeat(32)
	assert_false(assets.fetch(h), "no asset source: nothing to ask")
	assets.set_source(src)
	var seen: Array = []
	assets.progressed.connect(func(got: String, f: float) -> void: seen.append([got, f]))
	assets.arrived.connect(func(got: String, path: String) -> void: seen.append([got, path]))
	assert_true(assets.fetch(h))
	assert_true(assets.fetch(h))
	assert_eq(src.asked, [h] as Array[String], "asked once")
	assert_true(assets.is_waiting(h))
	src.progress.emit(h, 0.4)
	assert_almost(assets.fraction(h), 0.4)
	assert_eq(assets.path_for(h), "", "a path that isn't on disk doesn't count")
	var pic := picture(Color(0.1, 0.3, 0.2))
	src.files[h] = pic
	src.ready.emit(h)
	assert_false(assets.is_waiting(h))
	assert_eq(seen, [[h, 0.4], [h, pic]])
	assets.set_source(null)
	assert_false(src.ready.is_connected(assets._on_ready), "letting go of a source disconnects it")
