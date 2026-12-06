extends TestCase
## Streamed token models (QA perf: building the table was one 9-10 s frame while every GLB loaded in turn):
## a token stands in as a shimmering pawn while its model loads on background threads, then the model
## swaps in, never more than one token per frame, and the main thread keeps running meanwhile.

var holder: Node3D


func before_each() -> void:
	holder = Node3D.new()
	tree.root.add_child(holder)


func after_each() -> void:
	holder.queue_free()
	ModelStream.clear()


func _heroes() -> Array[String]:
	var out: Array[String] = []
	for id: Variant in TokenView.roster():
		var path := "res://" + String((TokenView.roster()[id] as Dictionary).get("model_file", ""))
		if ResourceLoader.exists(path):
			out.append(String(id))
	return out


func _token(hero: String) -> TokenView:
	var tv := TokenView.new()
	tv.stream_model = true
	holder.add_child(tv)
	tv.setup({"id": "t_" + hero, "name": hero, "model": hero, "x": 2.5, "y": 2.5, "color": "4a90d9"}, TableGrid.default_grid(), null)
	return tv


func test_a_pawn_shimmers_until_the_model_arrives() -> void:
	var heroes := _heroes()
	if heroes.is_empty():
		return
	var tv := _token(heroes[0])
	assert_true(tv.model_pending())
	assert_eq(String(tv.model_root.name), "Pawn", "a stand-in right away")
	assert_not_null(tv.meshes[0].material_overlay, "shimmering")
	var worst := 0.0
	var last := Time.get_ticks_usec()
	for i in 2400:
		if not tv.model_pending():
			break
		await wait_frames(1)
		var now := Time.get_ticks_usec()
		worst = maxf(worst, (now - last) / 1000.0)
		last = now
	assert_false(tv.model_pending(), "the model arrived")
	assert_eq(String(tv.model_root.name), "Model")
	assert_true(tv.meshes.size() > 0)
	print("    streamed %s; longest frame while loading %.0f ms" % [heroes[0], worst])


func test_models_swap_in_one_token_per_frame() -> void:
	var heroes := _heroes()
	# (Brisky's and Avander's models side by side log a dummy-renderer error when freed headless, streamed
	# or not; the pair below is clean.)
	var pair: Array[String] = heroes.slice(0, 2)
	if heroes.has("avander") and heroes.has("itachi"):
		pair = ["avander", "itachi"]
	if pair.size() < 2:
		return
	var frames: Array[int] = []
	var views: Array[TokenView] = []
	for h: String in pair:
		var tv := _token(h)
		tv.model_ready.connect(func(_id: String) -> void: frames.append(Engine.get_process_frames()))
		views.append(tv)
	for i in 2400:
		if frames.size() >= 2:
			break
		await wait_frames(1)
	assert_eq(frames.size(), 2, "both arrived")
	if frames.size() == 2:
		assert_ne(frames[0], frames[1], "on different frames")


func test_without_streaming_the_model_is_built_at_once() -> void:
	var heroes := _heroes()
	if heroes.is_empty():
		return
	var tv := TokenView.new()
	holder.add_child(tv)
	tv.setup({"id": "t", "name": "x", "model": heroes[0], "x": 2.5, "y": 2.5}, TableGrid.default_grid(), null)
	assert_false(tv.model_pending())
	assert_eq(String(tv.model_root.name), "Model")
