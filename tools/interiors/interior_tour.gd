extends Node
## Screenshots of the DM's interiors pack on the real table, for QA's area walks (run windowed, in a private
## copy that has the campaign):
##   bash tools/dev/mirror_test.sh <name> --with=campaign --scene=res://tools/interiors/interior_tour.tscn -- \
##       --profile=tour-interiors --out=<folder> [--chapters=d2] [--maps=<map id>,<map id>]
## Boots the app, opens the practice table as the DM, loads the pack from the campaign folder and, for each
## map of the chosen chapters, saves:
##   <map>_1_dm.jpg      the whole map as the DM sees it (every token, the hidden ones too)
##   <map>_2_player.jpg  a player's view from the map's way in (their fog; hidden tokens never show)
##   <map>_3_close.jpg   the DM's close look at the same way in, at playing distance
## and prints one "TOUR map ..." line per map: tokens, hidden, lights, props, and what that player sees.
## Run with --headless for a dry run (no pictures): it checks every map loads and no hidden token reaches a player.
## Story-free: every name comes from the pack at run time and the pictures go only to the folder given.

const EYES := "tour_player"
var out := "user://interior_tour/"
var chapters := "d2"
var only: PackedStringArray = []
var app: App


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.substr(6).trim_suffix("/") + "/"
		elif arg.begins_with("--chapters="):
			chapters = arg.substr(11)
		elif arg.begins_with("--maps="):
			only = arg.substr(7).split(",", false)
	DirAccess.make_dir_recursive_absolute(out)
	app = (load("res://ui/app.tscn") as PackedScene).instantiate() as App
	get_tree().root.add_child.call_deferred(app)
	await get_tree().process_frame
	await get_tree().process_frame
	await _until(func() -> bool: return app.booted, 15.0)
	Bus.go(&"table")
	await _wait(3.0)
	var screen := app.router.current()
	var tv: Variant = screen.get("view")
	if not tv is TableView or not screen.has_method("load_interiors"):
		print("TOUR FAILED: no table view")
		get_tree().quit(1)
		return
	var view: TableView = tv
	var dir := InteriorPack.campaign_dir()
	var loaded: Result = screen.call("load_interiors", dir)
	print("TOUR pack ", dir, " ok=", loaded.ok, " ", loaded.message)
	var idx := JsonUtil.read_file(dir.path_join(InteriorPack.INDEX))
	if not idx.ok or not idx.value is Dictionary:
		print("TOUR FAILED: no pack index")
		get_tree().quit(1)
		return
	await _wait(2.0)
	for it: Variant in (idx.value as Dictionary).get("interiors", []):
		var chs: Array = (it as Dictionary).get("chapter_ids", [])
		if not chs.any(func(c: Variant) -> bool: return String(c).begins_with(chapters)):
			continue
		for m: Variant in (it as Dictionary).get("maps", []):
			var mid := InteriorPack.map_id_for(String((m as Dictionary).get("file", "")))
			if not only.is_empty() and not only.has(mid):
				continue
			await _tour_map(view, mid)
	print("TOUR DONE ", ProjectSettings.globalize_path(out))
	get_tree().quit()


func _tour_map(view: TableView, mid: String) -> void:
	var link := view.link
	link.view_as = ""
	if TableData.map_of(view.state(), mid).is_empty():
		print("TOUR map ", mid, " MISSING from the table")
		return
	link.request(TableModule.MAP_ACTIVATE, {"map": mid})
	await _wait(0.5)
	await _until(func() -> bool: return view.shown_map() == mid and not view.loading_map(), 30.0)
	await _wait(2.0)
	var mp := TableData.map_of(view.state(), mid)
	var b := TableGrid.bounds(mp)
	view.camera.frame_rect(Rect2(b.position * view.mpc, b.size * view.mpc))
	await _wait(2.0)
	await _snap(mid + "_1_dm")
	# a player's mini at the way in (a door or path end on this map, else the middle), then their eyes
	var at := b.get_center()
	var ways := InteriorModule.portals_in(view.state(), mid, false)
	if not ways.is_empty():
		# where a party usually comes in: a door, gate, path or cave mouth to another map, before stairs and hatches
		var pick: Dictionary = ways[0]
		for w: Dictionary in ways:
			if String(w.get("kind", "")) in ["door", "gate", "path", "cave_mouth"] and String(InteriorModule.leads_to(w).get("space", "")) != mid:
				pick = w
				break
		at = TableInteriors.end_at(pick)
	var tok := {"id": "tour_eyes", "name": "Scout", "owner": EYES, "size": "medium"}
	at = NavGrid.free_spot(mp, tok, at)
	tok["at"] = [at.x, at.y]
	var made := link.request(TokenModule.CREATE, {"map": mid, "token": tok})
	link.view_as = EYES
	view.rebuild()
	await _wait(2.5)
	view.camera.look_at_point(Vector3(at.x * view.mpc, 0.0, at.y * view.mpc), 16.0)
	await _wait(2.0)
	await _snap(mid + "_2_player")
	var toks := TableData.items(mp, "tokens")
	var hidden := 0
	for id: Variant in toks:
		if bool((toks[id] as Dictionary).get("hidden", false)):
			hidden += 1
	var seen: Array = VisionQuery.visible_ids(view.state(), mid, EYES)["tokens"]
	var leaked := 0
	for id: Variant in seen:
		if bool((toks.get(id, {}) as Dictionary).get("hidden", false)):
			leaked += 1
	link.view_as = ""
	view.rebuild()
	await _wait(1.5)
	await _snap(mid + "_3_close")
	print("TOUR map %s cells=%dx%d tokens=%d hidden=%d lights=%d props=%d player_sees=%d hidden_seen=%d way_in=%s eyes_token=%s" % [
		mid, int(b.size.x), int(b.size.y), toks.size(), hidden, VisionQuery.light_sources(mp).size(),
		TableData.items(mp, "props").size(), seen.size() - 1, leaked, str(at), made.ok])
	if made.ok:
		link.request(TokenModule.DELETE, {"map": mid, "id": "tour_eyes"})
		await _wait(0.3)


func _snap(file: String) -> void:
	if DisplayServer.get_name() == "headless":
		return  # a dry run (--headless): every step but the pictures, to check the tour before a windowed run
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if img.get_height() > 1080:  # 1080p JPGs: the disk is shared by many chats
		img.resize(int(img.get_width() * 1080.0 / img.get_height()), 1080, Image.INTERPOLATE_BILINEAR)
	img.save_jpg(out + file + ".jpg", 0.85)


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _until(cond: Callable, seconds: float) -> void:
	var until := Time.get_ticks_msec() + int(seconds * 1000)
	while not bool(cond.call()) and Time.get_ticks_msec() < until:
		await get_tree().process_frame
