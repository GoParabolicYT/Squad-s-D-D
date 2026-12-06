extends TestCase
## The travelling loading screen (ui/screens/loading/): its tips and pictures data, the order tips rotate
## in, the cover fit that never stretches a picture, and the screen itself from show to finish, with a
## picture and without one. Tests that need a picture write a small one to user://, because this copy of
## the project may not hold the big showcase renders.

const TEMP_PICTURE := "user://loading_screen_test_picture.png"
const TEXT_MAX := 260     ## a tip's text has to fit the card in a 1366 x 768 window
const EXAMPLE_MAX := 130
const LONG_TITLE := "The Very Long Name of a Place That Somebody Typed Without Ever Stopping to Think About Line Breaks"
const LONG_SUBTITLE := "Down the hill, across the ford, past the old toll house, through the orchard and along the wall until the road runs out"

var _made: Array = []  # untyped: entries may already be freed when after_each looks at them
var _motion: Variant
var _contrast: Variant


func before_each() -> void:
	_motion = Settings.get_value("access/reduce_motion")
	_contrast = Settings.get_value("access/high_contrast")


func after_each() -> void:
	for v: Variant in _made:
		if is_instance_valid(v):
			var n: Node = v
			if not n.is_queued_for_deletion():
				n.free()
	_made.clear()
	Settings.set_value("access/reduce_motion", _motion)
	Settings.set_value("access/high_contrast", _contrast)
	if FileAccess.file_exists(TEMP_PICTURE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TEMP_PICTURE))


# --- Data -----------------------------------------------------------------------------------------------

func test_loading_tips_parse_and_every_tip_is_complete() -> void:
	var read := JsonUtil.read_file(SceneLoadingScreen.TIPS_PATH)
	assert_ok(read)
	var data: Dictionary = read.value if read.ok else {}
	assert_eq(data.get("schema"), 1, "schema")
	var tips := SceneLoadingScreen.load_tips()
	assert_true(tips.size() >= 40, "at least 40 tips (has %d)" % tips.size())
	var ids := {}
	for t: Dictionary in tips:
		var id := str(t.get("id", ""))
		assert_true(id != "", "every tip has an id")
		assert_false(ids.has(id), "tip ids are unique: " + id)
		ids[id] = true
		for field: String in ["title", "text", "example"]:
			assert_true(t.get(field) is String and str(t.get(field)).strip_edges() != "", "%s has a %s" % [id, field])
		var tags: Variant = t.get("tags")
		assert_true(tags is Array and not (tags as Array).is_empty(), id + " has tags")
		if tags is Array:
			for tag: Variant in (tags as Array):
				assert_has(SceneLoadingScreen.TIP_TAGS, str(tag), id + ": a known tag")
		var keys: Variant = t.get("keys", [])
		assert_true(keys is Array, id + ": keys is a list")
		if keys is Array:
			for k: Variant in (keys as Array):
				assert_true(k is String and str(k).strip_edges() != "", id + ": a key has a name")
		assert_true(str(t.get("text", "")).length() <= TEXT_MAX, "%s: text short enough for the card (%d)" % [id, str(t.get("text", "")).length()])
		var example := str(t.get("example", "")).strip_edges()
		assert_true(example.length() <= EXAMPLE_MAX, "%s: example short enough (%d)" % [id, example.length()])
		assert_false(example.begins_with("\"") or example.begins_with("'") or example.begins_with("“"), id + ": the screen adds the quotation marks")


func test_loading_tips_cover_every_tag() -> void:
	var count := {}
	for t: Dictionary in SceneLoadingScreen.load_tips():
		var tags: Array = t.get("tags", [])
		for tag: Variant in tags:
			count[str(tag)] = int(count.get(str(tag), 0)) + 1
	for tag: String in SceneLoadingScreen.TIP_TAGS:
		assert_true(int(count.get(tag, 0)) >= 2, "at least two tips tagged %s" % tag)


func test_loading_tip_order_is_deterministic_and_never_repeats_back_to_back() -> void:
	var tips := SceneLoadingScreen.load_tips()
	var tag_sets: Array[PackedStringArray] = [PackedStringArray(), PackedStringArray(["tavern"]), PackedStringArray(["dungeon", "combat"]), PackedStringArray(["cave"]), PackedStringArray(["no-such-tag"])]
	for tags: PackedStringArray in tag_sets:
		for s: int in [1, 7, 42, 9001]:
			var a := _ids(SceneLoadingScreen.tip_order(tips, tags, s, 90))
			var b := _ids(SceneLoadingScreen.tip_order(tips, tags, s, 90))
			assert_eq(a, b, "same seed, same order (%s, seed %d)" % [tags, s])
			assert_eq(a.size(), 90)
			for i: int in range(1, a.size()):
				if a[i] == a[i - 1]:
					fail("%s twice in a row (%s, seed %d, at %d)" % [a[i], tags, s, i])
	assert_ne(_ids(SceneLoadingScreen.tip_order(tips, PackedStringArray(), 1, 12)), _ids(SceneLoadingScreen.tip_order(tips, PackedStringArray(), 2, 12)), "another seed, another order")


func test_loading_tips_match_the_destination_first() -> void:
	var tips := SceneLoadingScreen.load_tips()
	for s: int in [3, 5, 8, 13, 21]:
		var first := SceneLoadingScreen.tip_order(tips, PackedStringArray(["tavern"]), s, 1)[0]
		assert_has(first.get("tags", []), "tavern", "a tavern tip first (seed %d)" % s)
	var pool := SceneLoadingScreen.tip_pool(tips, PackedStringArray(["cave"]))
	assert_true(pool.size() >= SceneLoadingScreen.MIN_POOL, "enough tips to rotate")
	for t: Dictionary in pool:
		var tags: Array = t.get("tags", [])
		assert_true(tags.has("cave") or tags.has("general"), str(t.get("id")) + " fits a cave")
	var first_id := str(SceneLoadingScreen.tip_order(tips, PackedStringArray(), 5, 1)[0].get("id"))
	var next_id := str(SceneLoadingScreen.tip_order(tips, PackedStringArray(), 5, 1, first_id)[0].get("id"))
	assert_ne(next_id, first_id, "a new screen doesn't open on the tip the last one ended on")


func test_a_places_own_tips_show_first() -> void:
	var own := SceneLoadingScreen.place_tips([{"text": "Walk up to a door to go inside.", "example": "'We go into the hall.'"},
		{"example": "no text: skipped"}, "junk"], "Millford")
	assert_eq(own.size(), 1)
	assert_eq(str(own[0]["title"]), "Millford")
	assert_eq(SceneLoadingScreen.tip_topic(own[0]), "HERE")
	assert_true(SceneLoadingScreen.place_tips(null).is_empty())
	var screen := _screen(Vector2(1366, 768))
	screen.art = []
	screen.show_destination({"title": "Millford", "mode": "enter", "tips_tags": PackedStringArray(["travel"]), "seed": 4,
		"tips": [{"text": "Walk up to a door to go inside.", "example": "'We go into the hall.'"}]})
	assert_eq(str(screen.current_tip().get("text", "")), "Walk up to a door to go inside.", "the place's own tip comes first")
	screen.finish()


func test_loading_tip_order_alternates_two_tips() -> void:
	var two: Array[Dictionary] = [{"id": "a", "tags": ["dice"]}, {"id": "b", "tags": ["dice"]}]
	var ids := _ids(SceneLoadingScreen.tip_order(two, PackedStringArray(["dice"]), 3, 30))
	assert_eq(ids.size(), 30)
	for i: int in range(1, ids.size()):
		assert_ne(ids[i], ids[i - 1], "no repeat at %d" % i)
	var one: Array[Dictionary] = [{"id": "solo", "tags": ["dice"]}]
	assert_eq(SceneLoadingScreen.tip_order(one, PackedStringArray(["dice"]), 3, 3).size(), 3, "one tip still fills the order")
	assert_eq(SceneLoadingScreen.tip_order([], PackedStringArray(), 3, 3).size(), 0, "no tips, no order")


func test_loading_art_entries_point_at_pictures_that_exist() -> void:
	var read := JsonUtil.read_file(SceneLoadingScreen.ART_PATH)
	assert_ok(read)
	var data: Dictionary = read.value if read.ok else {}
	assert_eq(data.get("schema"), 1, "schema")
	var entries := SceneLoadingScreen.load_art()
	assert_true(entries.size() >= 3, "a few pictures to choose from")
	var absent := PackedStringArray()
	for e: Dictionary in entries:
		var path := str(e.get("path", ""))
		assert_true(path.begins_with("res://"), path + " is in the project")
		assert_false(path.begins_with("res://docs/qa/evidence"), path + ": QA evidence isn't scenery")
		assert_has(["png", "jpg", "jpeg", "webp"], path.get_extension().to_lower(), path + " is a picture")
		var tags: Variant = e.get("tags")
		assert_true(tags is Array and not (tags as Array).is_empty(), path + " has tags")
		assert_true(e.get("credit") is String, path + " has a credit field")
		if e.has("crop"):
			var c: Array = e["crop"]
			assert_eq(c.size(), 4, path + ": crop is [x, y, w, h]")
			if c.size() == 4:
				assert_true(float(c[0]) >= 0.0 and float(c[1]) >= 0.0 and float(c[2]) > 0.0 and float(c[3]) > 0.0, path + ": crop is positive")
				assert_true(float(c[0]) + float(c[2]) <= 1.0001 and float(c[1]) + float(c[3]) <= 1.0001, path + ": crop inside the picture")
		if e.has("focus"):
			var f: Array = e["focus"]
			assert_true(f.size() == 2 and float(f[0]) >= 0.0 and float(f[0]) <= 1.0 and float(f[1]) >= 0.0 and float(f[1]) <= 1.0, path + ": focus inside the picture")
		# The private test copies leave the big top-level folders (showcase/, world/) out on purpose; a
		# picture there is checked wherever that folder is present (the full project's test run).
		var hires := str(e.get("hires", ""))
		if hires != "":
			assert_true(hires.begins_with("res://") and hires.get_extension().to_lower() in ["png", "jpg", "jpeg", "webp"], path + ": hires is a picture in the project")
		var top := "res://" + path.trim_prefix("res://").get_slice("/", 0)
		if DirAccess.dir_exists_absolute(top):
			assert_true(SceneLoadingScreen.picture_exists(path), path + " exists")
			if hires != "":
				assert_true(FileAccess.file_exists(hires), hires + " exists")
		else:
			absent.append(path)
	if not absent.is_empty():
		print("      note: %d loading picture(s) not checked; this copy has no %s" % [absent.size(), ", ".join(_tops(absent))])


func test_loading_art_prefers_the_best_tag_match_else_any() -> void:
	var entries: Array[Dictionary] = [
		{"path": "a", "tags": ["overland", "forest"]},
		{"path": "b", "tags": ["dungeon"]},
		{"path": "c", "tags": ["dungeon", "torchlight", "interior"]},
	]
	assert_eq(str(SceneLoadingScreen.art_order(entries, PackedStringArray(["dungeon", "interior"]), 1)[0]["path"]), "c")
	assert_eq(str(SceneLoadingScreen.art_order(entries, PackedStringArray(["overland"]), 1)[0]["path"]), "a")
	var any_a := _paths(SceneLoadingScreen.art_order(entries, PackedStringArray(["tavern"]), 5))
	var any_b := _paths(SceneLoadingScreen.art_order(entries, PackedStringArray(["tavern"]), 5))
	assert_eq(any_a.size(), 3, "nothing matches: every picture is still a candidate")
	assert_eq(any_a, any_b, "and the seed decides which")


func test_loading_cover_fit_never_stretches_or_leaves_the_crop() -> void:
	var tex := Vector2(1920.0, 1080.0)
	var crop := Rect2(0.0, 0.14, 1.0, 0.72)
	var region := Rect2(crop.position * tex, crop.size * tex).grow(0.01)
	var views: Array[Vector2] = [Vector2(1366, 768), Vector2(3840, 2160), Vector2(1280, 1024), Vector2(3440, 1440), Vector2(768, 1024)]
	var drifts: Array[Vector2] = [Vector2.ZERO, Vector2(0.7, -0.7), Vector2(-1.0, 1.0)]
	for view: Vector2 in views:
		for zoom: float in [1.0, 1.08]:
			for drift: Vector2 in drifts:
				var src := LoadingPicture.cover_source(tex, crop, view, Vector2(0.58, 0.5), zoom, drift)
				assert_almost(src.size.x / src.size.y, view.x / view.y, 0.001, "the picture keeps the window's shape at %s" % view)
				assert_true(region.encloses(src), "stays inside the crop at %s, zoom %s, drift %s" % [view, zoom, drift])
	var full := LoadingPicture.cover_source(tex, Rect2(0.0, 0.0, 1.0, 1.0), Vector2(1920, 1080), Vector2(0.5, 0.5), 1.0, Vector2.ZERO)
	assert_almost(full.size.x, 1920.0, 0.01, "the same shape fills the whole picture")


func test_loading_destination_labels() -> void:
	assert_eq(SceneLoadingScreen.destination_label("travel", ""), "TRAVELLING TO")
	assert_eq(SceneLoadingScreen.destination_label("enter", "Tamsin"), "ENTERING")
	assert_eq(SceneLoadingScreen.destination_label("turn", "Tamsin"), "FOLLOWING TAMSIN'S TURN")
	assert_eq(SceneLoadingScreen.destination_label("turn", ""), "FOLLOWING THE NEXT TURN")
	assert_eq(SceneLoadingScreen.destination_label("focus", ""), "THE DM IS SHOWING YOU")


# --- The screen -----------------------------------------------------------------------------------------

func test_loading_screen_without_a_picture_runs_from_show_to_finish() -> void:
	Settings.set_value("access/reduce_motion", false)
	var screen := _screen(Vector2(1366, 768))
	screen.art = []
	var seen := _watch(screen)
	screen.show_destination({"title": "The Old Mill", "subtitle": "Half a day east along the river road", "mode": "turn", "who": "Tamsin",
		"art_tags": PackedStringArray(["overland"]), "tips_tags": PackedStringArray(["travel"]), "seed": 11})
	assert_eq(screen.headline(), "FOLLOWING TAMSIN'S TURN")
	assert_eq(screen.title_text(), "The Old Mill")
	assert_true(screen.current_art().is_empty(), "no picture: the painted backdrop shows")
	assert_false(screen.current_tip().is_empty(), "a tip is showing")
	assert_true(screen.modulate.a < 0.5, "fades in rather than popping")
	var shown: bool = await _wait_until(seen, "covered")
	assert_true(shown, "covered after the fade in")
	assert_almost(screen.modulate.a, 1.0, 0.001, "fully on screen")
	screen.set_progress(0.4, "Raising the walls")
	assert_eq(screen.stage_text(), "Raising the walls")
	assert_false(screen.progress_unknown())
	screen.set_progress(-1.0, "")
	assert_true(screen.progress_unknown(), "unknown progress shimmers")
	assert_true(screen.stage_text().length() > 0, "a stage line even when nobody says what's loading")
	await wait_frames(4)
	screen.finish()
	assert_false(screen.progress_unknown(), "finishing fills the bar")
	var done: bool = await _wait_until(seen, "finished")
	assert_true(done, "finished after the fade out")
	await wait_frames(2)
	assert_false(is_instance_valid(screen), "frees itself when finished")


func test_loading_screen_with_a_picture_runs_from_show_to_finish() -> void:
	_write_picture()
	var screen := _screen(Vector2(1920, 1080))
	screen.art = [
		{"path": "user://no_such_picture.png", "tags": ["dungeon", "extra"], "credit": ""},
		{"path": TEMP_PICTURE, "hires": TEMP_PICTURE, "tags": ["dungeon"], "credit": "", "crop": [0.0, 0.1, 1.0, 0.8], "focus": [0.5, 0.5]},
	]
	screen.hires_mode = "always"
	var seen := _watch(screen)
	screen.show_destination({"title": "Under the Mill", "mode": "enter", "art_tags": ["dungeon", "extra"], "tips_tags": ["dungeon"], "seed": 3})
	assert_eq(str(screen.current_art().get("path", "")), TEMP_PICTURE, "a missing picture falls through to the next match")
	assert_not_null(screen.picture().texture, "the picture loaded")
	var shown: bool = await _wait_until(seen, "covered")
	assert_true(shown, "covered")
	var until := Time.get_ticks_msec() + 5000
	while screen.hires_state() != "sharp" and Time.get_ticks_msec() < until:
		await tree.process_frame
	assert_eq(screen.hires_state(), "sharp", "the sharper copy, decoded in the background, is swapped in")
	await wait_frames(3)
	var pic := screen.picture()
	var src := LoadingPicture.cover_source(pic.texture.get_size(), pic.crop, pic.size, pic.focus, pic.zoom_to, pic.drift_to)
	assert_almost(src.size.x / src.size.y, pic.size.x / pic.size.y, 0.001, "never stretched")
	screen.set_progress(0.75, "")
	assert_true(screen.stage_text().ends_with("…"), "an automatic stage line")
	screen.finish()
	var done: bool = await _wait_until(seen, "finished")
	assert_true(done, "finished")
	await wait_frames(2)
	assert_false(is_instance_valid(screen), "frees itself when finished")


func test_loading_screen_uses_the_project_pictures_when_present() -> void:
	var present := PackedStringArray()
	for e: Dictionary in SceneLoadingScreen.load_art():
		if SceneLoadingScreen.picture_exists(str(e.get("path", ""))):
			present.append(str(e.get("path", "")))
	if present.is_empty():
		print("      note: no project pictures in this copy; the painted backdrop is covered by the other tests")
		return
	Settings.set_value("access/reduce_motion", true)
	var screen := _screen(Vector2(1366, 768))
	var seen := _watch(screen)
	screen.show_destination({"title": "The Northern Road", "mode": "travel", "art_tags": ["overland", "travel"], "seed": 9})
	assert_has(present, str(screen.current_art().get("path", "")), "one of the project's pictures")
	assert_not_null(screen.picture().texture)
	screen.finish()
	var done: bool = await _wait_until(seen, "finished")
	assert_true(done, "finished")


func test_loading_screen_reduced_motion_is_instant_and_still() -> void:
	Settings.set_value("access/reduce_motion", true)
	_write_picture()
	var screen := _screen(Vector2(1366, 768))
	screen.art = [{"path": TEMP_PICTURE, "tags": ["cave"], "credit": ""}]
	var seen := _watch(screen)
	screen.show_destination({"title": "The Echoing Cave", "mode": "focus", "art_tags": ["cave"], "seed": 4})
	assert_almost(screen.modulate.a, 1.0, 0.0001, "no fade in")
	await wait_frames(4)
	assert_true(bool(seen.get("covered", false)), "covered within a couple of frames")
	assert_almost(screen.picture().progress, 0.5, 0.0001, "the picture holds still")
	var before := screen.current_tip()
	screen.next_tip()
	assert_ne(str(screen.current_tip().get("id")), str(before.get("id")), "the next tip shows at once")
	screen.set_progress(-1.0, "")
	screen.finish()
	await wait_frames(4)
	assert_true(bool(seen.get("finished", false)), "finished without a fade")


func test_loading_screen_fits_small_and_large_windows() -> void:
	Settings.set_value("access/reduce_motion", true)  # tips change at once, so every one can be measured
	var views: Array[Vector2] = [Vector2(1280, 720), Vector2(1366, 768), Vector2(1920, 1080), Vector2(3840, 2160)]
	for view: Vector2 in views:
		var screen := _screen(view)
		screen.art = []
		screen.show_destination({"title": LONG_TITLE, "subtitle": LONG_SUBTITLE, "mode": "turn", "who": "Somebody With A Rather Long Name", "seed": 5})
		var bounds := Rect2(Vector2.ZERO, view).grow(1.0)
		var tips_seen := {}
		# Every tip in the smallest window (the tightest fit); a dozen in the others.
		var how_many := screen.tips.size() + 1 if view.y <= 720.0 else 12
		for i: int in how_many:
			await wait_frames(2)
			var tip_id := str(screen.current_tip().get("id", ""))
			if tips_seen.has(tip_id):
				break
			tips_seen[tip_id] = true
			for part: Control in screen.layout_parts():
				if not part.visible:
					continue
				if not bounds.encloses(part.get_global_rect()):
					fail("%s pokes out of a %s window with tip %s: %s" % [part.name, view, tip_id, part.get_global_rect()])
				var words := ""
				if part is Label:
					words = (part as Label).text
				elif part is RichTextLabel:
					words = (part as RichTextLabel).get_parsed_text()
				if words != "" and (part.size.y < 12.0 or part.size.x < 40.0):
					fail("%s has no room to show \"%s\" in a %s window: %s" % [part.name, words.left(30), view, part.size])
			screen.next_tip()
		assert_true(tips_seen.size() >= 10, "measured the tips at %s" % view)
		screen.free()


func test_loading_screen_settings_change_while_showing() -> void:
	Settings.set_value("access/reduce_motion", false)
	var screen := _screen(Vector2(1366, 768))
	screen.art = []
	screen.show_destination({"title": "The Lantern Inn", "mode": "enter", "tips_tags": ["tavern"], "seed": 2})
	await wait_frames(3)
	Settings.set_value("access/high_contrast", true)
	Settings.set_value("access/reduce_motion", true)
	await wait_frames(3)
	assert_almost(screen.modulate.a, 1.0, 0.0001, "reduced motion finishes the fade at once")
	Settings.set_value("access/high_contrast", false)
	await wait_frames(2)


func test_loading_screen_opens_under_the_apps_dialogs_and_toasts() -> void:
	var layer := Control.new()
	var toasts := Control.new()
	layer.add_child(toasts)
	layer.add_to_group(SceneLoadingScreen.LAYER_GROUP)
	tree.root.add_child(layer)
	_made.append(layer)
	var screen := SceneLoadingScreen.new()
	screen.open_in(tree)
	assert_eq(screen.get_parent(), layer, "added to the app's loading layer")
	assert_eq(screen.get_index(), 0, "below the toasts")
	layer.remove_from_group(SceneLoadingScreen.LAYER_GROUP)
	var loose := SceneLoadingScreen.new()
	loose.open_in(tree)
	_made.append(loose)
	assert_eq(loose.get_parent(), tree.root, "no layer: on top of the window")


func test_loading_screen_finish_before_show_still_finishes() -> void:
	var screen := _screen(Vector2(1366, 768))
	var seen := _watch(screen)
	screen.finish()
	await wait_frames(3)
	assert_true(bool(seen.get("finished", false)), "finished")
	assert_false(is_instance_valid(screen), "and freed")


# --- Helpers --------------------------------------------------------------------------------------------

func test_after_the_trip_a_banner_says_where_you_are_then_goes() -> void:
	Settings.set_value("access/reduce_motion", false)
	var host := Control.new()
	host.size = Vector2(1366, 768)
	tree.root.add_child(host)
	_made.append(host)
	var b := PlaceBanner.new()
	host.add_child(b)
	var seen := {}
	b.finished.connect(func() -> void: seen["finished"] = true)
	b.show_place("the great hall")
	assert_eq(b.title_text(), "The great hall", "the place's name, capitalised")
	assert_eq(b.mouse_filter, Control.MOUSE_FILTER_IGNORE, "clicks pass through to the table")
	assert_true(b.modulate.a < 0.5, "fades in rather than popping")
	await wait_frames(30)
	var card: Control = b.get_node("Card")
	assert_true(card.position.y >= 0.0 and card.position.x > 0.0 and card.position.x + card.size.x < 1366.0, "a card at the top, inside the window")
	var done: bool = await _wait_until(seen, "finished", b.lifetime() + 2.0)
	assert_true(done, "it goes by itself")
	await wait_frames(2)
	assert_false(is_instance_valid(b), "and frees itself")


func test_a_new_place_banner_replaces_the_old_one_and_reduced_motion_skips_the_fade() -> void:
	Settings.set_value("access/reduce_motion", true)
	var first := PlaceBanner.new()
	first.open_in(tree)
	_made.append(first)
	first.show_place("The Copper Kettle")
	assert_almost(first.modulate.a, 1.0, 0.0001, "no fade with reduced motion")
	var second := PlaceBanner.new()
	second.open_in(tree)
	_made.append(second)
	second.show_place("The Cellar")
	await wait_frames(2)
	assert_false(is_instance_valid(first), "the old banner is gone")
	assert_eq(second.title_text(), "The Cellar")
	assert_almost(second.lifetime(), PlaceBanner.HOLD, 0.0001, "just the hold, no fades")


func _screen(view: Vector2) -> SceneLoadingScreen:
	var host := Control.new()
	host.size = view
	host.theme = ThemeFactory.build(false)
	tree.root.add_child(host)
	_made.append(host)
	var screen := SceneLoadingScreen.new()
	screen.min_visible_seconds = 0.0
	host.add_child(screen)
	return screen


func _watch(screen: SceneLoadingScreen) -> Dictionary:
	var seen := {}
	screen.covered.connect(func() -> void: seen["covered"] = true)
	screen.finished.connect(func() -> void: seen["finished"] = true)
	return seen


## Waits until `flags[key]` is set, or `seconds` pass. True when it happened.
func _wait_until(flags: Dictionary, key: String, seconds: float = 5.0) -> bool:
	var until := Time.get_ticks_msec() + int(seconds * 1000.0)
	while not bool(flags.get(key, false)) and Time.get_ticks_msec() < until:
		await tree.process_frame
	return bool(flags.get(key, false))


func _write_picture() -> void:
	var img := Image.create(320, 180, false, Image.FORMAT_RGB8)
	img.fill(Color(0.25, 0.2, 0.35))
	img.fill_rect(Rect2i(100, 40, 120, 100), Color(0.9, 0.7, 0.3))
	assert_eq(img.save_png(TEMP_PICTURE), OK, "test picture written")


static func _ids(tips: Array[Dictionary]) -> PackedStringArray:
	var out := PackedStringArray()
	for t: Dictionary in tips:
		out.append(str(t.get("id", "")))
	return out


static func _paths(entries: Array[Dictionary]) -> PackedStringArray:
	var out := PackedStringArray()
	for e: Dictionary in entries:
		out.append(str(e.get("path", "")))
	return out


static func _tops(paths: PackedStringArray) -> PackedStringArray:
	var out := PackedStringArray()
	for p: String in paths:
		var top := p.trim_prefix("res://").get_slice("/", 0) + "/"
		if not out.has(top):
			out.append(top)
	return out
