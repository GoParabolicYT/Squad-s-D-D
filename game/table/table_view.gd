class_name TableView
extends Node3D
## The 3D tabletop (Phase 7): one map shown as a lit diorama, kept in step with the table state.
##
## Add it to a 3D world (or a SubViewport), call `bind(link)`, and it builds the board, walls, lights,
## tokens, overlays, fog and camera for the map the link's viewer is on, then follows every change: tokens
## walk their paths, doors swing, the fog opens up, pings ring out and the DM's "Look here" glides
## everyone's camera (unless `follow_look_here` is off). Input lives in TableController.

## A mini stepped on an armed trap (the DM's table only): the screen springs it and asks for the damage.
signal trap_triggered(trap_id: String, token_id: String)
## A hero came close to a hidden trap its player hasn't spotted (the DM's table only): check passive Perception.
signal trap_noticed(trap_id: String, token_id: String)
signal selection_changed(ids: Array[String])
signal message(text: String, kind: StringName)
signal map_changed(map_id: String)
signal prep_changed(on: bool)

var link: TableLink
var quality_name := ""
var quality: Dictionary = {}
var follow_look_here := true
## Load hero and monster models on background threads, a shimmering pawn standing in meanwhile (on unless
## headless: tests and tools build at once).
var stream_models := DisplayServer.get_name() != "headless"
var env_node: TableEnvironment
var board: BoardView
var walls: WallsView
var lights: LightsView
var props: PropsView
var tokens_root: Node3D
var overlay: OverlayView
var fog: FogView
var camera: TableCamera
var rig: TokenRig
var controller: TableController
var tokens: Dictionary = {}          # id -> TokenView
var selected: Array[String] = []
var map_id := ""
var mpc := 1.524
var visible_tokens: Dictionary = {}  # id -> true, for a player's view
## Scene prep (the lobby phase "prep"): players see the table with the map shrouded while the DM builds.
var prep := false
var _dirty := false
var _built_sig := ""
var _textures: Dictionary = {}
var _declutter_t := 0.0
var _shadow_t := 0.0
var _reveal_sig := ""
var portals: PortalsView
## Tall grass areas drawn as swaying blades (terrain of kind "tall_grass").
var grass: GrassView
## Trap markers (TrapModule): every trap for the DM, spotted or sprung ones for players.
var traps: TrapsView
## The spell and attack effects over the board (VfxPlayer, D2-SYS-42).
var vfx: VfxPlayer
## The map's fires drawn through the effects (FireModule state -> VfxPlayer).
var fires: FiresView
var _fires_live := false   # false until the first sync after a (re)build: no keg bursts for old fires
var _last_throw_seen := -1
## func() -> String: the map to show (SpaceDirector.shown_map). Unset: the link's map.
var map_source: Callable = Callable()
var _lobby_seats: Dictionary = {}      # hero ids the lobby has seats for -> true
## Map images shared by hash between PCs (the net layer's content-addressed assets).
var assets := TableAssets.new()
var _waiting_hash := ""                # the map image this PC is waiting for ("" = none)
var _told_missing: Dictionary = {}
var _loading: Label3D
var _asset_poll := 0.0
var _lobby_controls: Dictionary = {}   # hero ids this viewer may act for right now -> true


func _ready() -> void:
	rig = TokenRig.new()
	rig.name = "Rig"
	add_child(rig)
	env_node = TableEnvironment.new()
	env_node.name = "Environment"
	add_child(env_node)
	board = BoardView.new()
	board.name = "Board"
	add_child(board)
	walls = WallsView.new()
	walls.name = "Walls"
	add_child(walls)
	lights = LightsView.new()
	lights.name = "Lights"
	add_child(lights)
	props = PropsView.new()
	props.name = "Props"
	add_child(props)
	portals = PortalsView.new()
	portals.name = "Portals"
	add_child(portals)
	grass = GrassView.new()
	grass.name = "Grass"
	add_child(grass)
	traps = TrapsView.new()
	traps.name = "Traps"
	add_child(traps)
	tokens_root = Node3D.new()
	tokens_root.name = "Tokens"
	add_child(tokens_root)
	overlay = OverlayView.new()
	overlay.name = "Overlay"
	add_child(overlay)
	fog = FogView.new()
	fog.name = "Fog"
	add_child(fog)
	camera = TableCamera.new()
	camera.name = "CameraRig"
	add_child(camera)
	# the spell and attack effects (game/vfx): it warms itself up off-screen and connects to every
	# CombatPresenter's combat_fx by itself
	vfx = VfxPlayer.new()
	vfx.name = "Vfx"
	vfx.table_view = self
	vfx.camera = camera.cam
	add_child(vfx)
	WorldFxView.attach(self)   # the DM's world powers: spells, weather, sky light, zones (core/powers)
	fires = FiresView.new()
	fires.name = "Fires"
	fires.vfx = vfx
	fires.top_of = props.top_of
	add_child(fires)
	controller = TableController.new()
	controller.name = "Controller"
	controller.view = self
	add_child(controller)
	assets.arrived.connect(_on_asset_arrived)
	assets.progressed.connect(func(h: String, f: float) -> void:
		if h == _waiting_hash:
			_show_loading(f))


func bind(l: TableLink) -> void:
	if link != null:
		link.changed.disconnect(_on_changed)
		link.events_applied.disconnect(_on_events)
	link = l
	link.changed.connect(_on_changed)
	link.events_applied.connect(_on_events)
	_follow_lobby(true)
	rebuild()


func unbind() -> void:
	_follow_lobby(false)
	if link != null:
		link.changed.disconnect(_on_changed)
		link.events_applied.disconnect(_on_events)
		link = null


## Who plays which hero comes from the lobby: the seat's lobby view shapes this PC's UI, and on the DM's PC
## the host's permission rules ask the lobby itself (TablePermissions.use_lobby). Net is reached by name, so
## the table still works (owner rules) if the network code isn't there or doesn't compile.
func _follow_lobby(on: bool) -> void:
	var net := _net()
	if net == null or not net.has_signal("lobby_changed"):
		return
	if not on:
		if net.is_connected("lobby_changed", set_lobby_view):
			net.disconnect("lobby_changed", set_lobby_view)
		return
	if not net.is_connected("lobby_changed", set_lobby_view):
		net.connect("lobby_changed", set_lobby_view)
	var seat: Variant = net.get("seat")
	if seat is Object:
		var lv: Variant = (seat as Object).get("lobby")
		if lv is Dictionary:
			set_lobby_view(lv as Dictionary)
	if net.has_method("is_hosting") and bool(net.call("is_hosting")):
		var lobby: Variant = net.get("lobby")
		if lobby is RefCounted:
			TablePermissions.use_lobby(lobby as RefCounted)


static func _net() -> Object:
	var tree := Engine.get_main_loop() as SceneTree
	return tree.root.get_node_or_null("Net") if tree != null else null


## The lobby's view for this seat ({"seats": [...], "you": {"controls": [hero ids]}}): which heroes this
## viewer may move right now (their own while here, any they stand in for).
func set_lobby_view(v: Dictionary) -> void:
	_lobby_seats.clear()
	_lobby_controls.clear()
	var seats: Variant = v.get("seats", [])
	if seats is Array:
		for s: Variant in seats:
			if s is Dictionary:
				_lobby_seats[String((s as Dictionary).get("id", ""))] = true
	var you: Variant = v.get("you", {})
	if you is Dictionary:
		var controls: Variant = (you as Dictionary).get("controls", [])
		if controls is Array or controls is PackedStringArray:
			for h: Variant in controls:
				_lobby_controls[String(h)] = true
	if link != null and not link.is_dm:
		var keep: Array[String] = []
		for id in selected:
			if can_control(id) or not _lobby_seats.has(TokenModule.hero_of(TableData.token(state(), map_id, id))):
				keep.append(id)
		if keep.size() != selected.size():
			select(keep)


## Which map this screen shows: the link's, unless a SpaceDirector holds it back while the loading screen
## covers a change of place (set `map_source` to director.shown_map; the director then calls rebuild()).
func shown_map() -> String:
	if map_source.is_valid():
		return String(map_source.call())
	return link.map_id() if link != null else ""


func set_quality(name: String) -> void:
	quality_name = name
	rebuild()


func state() -> Dictionary:
	return link.state() if link != null else {}


func map() -> Dictionary:
	return TableData.map_of(state(), map_id)


## Scene prep on or off (fed from the lobby's phase by the screen, or any provider). Players see the map
## fully shrouded and no tokens, lights or marks; the DM sees and edits everything as usual.
func set_prep(on: bool) -> void:
	if on == prep:
		return
	prep = on
	prep_changed.emit(on)
	_on_changed("")


## True when this screen shows the shrouded prep view (a player, or the DM previewing a player).
func shrouded() -> bool:
	return prep and link != null and not link.eyes().is_empty()


## Shows a player's view on the DM's screen ("" = the DM's own view).
func set_view_as(actor: String) -> void:
	link.view_as = actor
	rebuild()


# ------------------------------------------------------------------------------------------------ building

func rebuild() -> void:
	if link == null:
		return
	quality = TableQuality.tier(quality_name)
	map_id = shown_map()
	var m := map()
	for c in tokens_root.get_children():
		c.queue_free()
	tokens.clear()
	selected.clear()
	_built_sig = ""
	_fog_sig = ""
	_seen_sig = ""
	_fires_live = false
	_last_throw_seen = int((InteriorModule.root(state()).get("last_throw", {}) as Dictionary).get("at_ms", -1)) if state().has(InteriorModule.ROOT) else -1
	if m.is_empty():
		board.build({"cols": 20, "rows": 14, "grid": TableGrid.default_grid()}, null)
		env_node.apply("dungeon_torchlight", quality, board.world_rect)
		camera.frame_rect(board.world_rect)
		camera.snap_now()
		fog.set_enabled(false)
		map_changed.emit("")
		return
	mpc = TableGrid.meters_per_cell(m.get("grid", {}))
	_build_static(m)
	camera.frame_rect(board.world_rect)
	camera.snap_now()
	_sync()
	map_changed.emit(map_id)


func _build_static(m: Dictionary) -> void:
	var surf := InteriorSurfaces.for_map(state(), map_id) if state().has(InteriorModule.ROOT) else {}
	board.build(m, _map_texture(m), surf.get("floor", {}) if surf.get("floor") is Dictionary else {})
	var space_kind := String((InteriorModule.spaces(state()).get(map_id, {}) as Dictionary).get("kind", "")) if state().has(InteriorModule.ROOT) else ""
	board.set_env_ground(m, space_kind in ["outdoors", "village"] and String(m.get("image", "")).is_empty(), quality_name if not quality_name.is_empty() else TableQuality.current())
	walls.set_surface(surf.get("wall", {}) if surf.get("wall") is Dictionary else {})
	if _loading != null:
		var c := board.world_rect.get_center()
		_loading.position = Vector3(c.x, 0.4, c.y)
	env_node.apply(String(m.get("environment", "")), quality, board.world_rect, String(m.get("ambient", "")))
	camera.dof_allowed = bool(quality.get("dof", true))
	_built_sig = _static_sig(m)


func _static_sig(m: Dictionary) -> String:
	var space: Variant = InteriorModule.spaces(state()).get(map_id, {}) if state().has(InteriorModule.ROOT) else {}
	return JsonUtil.stringify([m.get("image"), m.get("image_hash"), m.get("image_size"), m.get("grid"), m.get("environment"), m.get("ambient"), m.get("cols"), m.get("rows"), quality_name,
		(space as Dictionary).get("kind", "") if space is Dictionary else "", TableData.items(m, "terrain")])


## The map's image: the DM's own copy where it's on this PC, else the shared copy by its hash, asked for from
## the net layer with "Loading map… N%" over the board until it arrives (then the board rebuilds).
func _map_texture(m: Dictionary) -> Texture2D:
	var path := String(m.get("image", ""))
	var h := String(m.get("image_hash", ""))
	_waiting_hash = ""
	if h.is_empty() or _has_local(path):
		_show_loading(-1.0)
		return _texture(path)
	if _textures.has("#" + h):
		_show_loading(-1.0)
		return _textures["#" + h]
	if not assets.has_source():
		assets.set_source(_find_asset_source())
	var got := assets.path_for(h)
	if not got.is_empty():
		_show_loading(-1.0)
		return _cache_hash_texture(h, got)
	if assets.fetch(h):
		_waiting_hash = h
		_show_loading(assets.fraction(h))
	else:
		_show_loading(-1.0)
		if not _told_missing.has(h):
			_told_missing[h] = true
			message.emit("The map image isn't on this PC yet, so the board is plain for now.", &"info")
	return null


static func _has_local(path: String) -> bool:
	if path.is_empty():
		return false
	if path == SampleDungeon.IMAGE:
		return true  # painted on each PC
	return (path.begins_with("res://") and ResourceLoader.exists(path)) or FileAccess.file_exists(path)


## Where the net layer's asset transfer lives once it lands: Net.assets, the seat's assets, or an Assets
## autoload. A screen can also hand one over with `assets.set_source(obj)`.
func _find_asset_source() -> Object:
	var net := _net()
	if net != null:
		var found: Variant = net.get("assets")
		if found is Object:
			return found
		var seat: Variant = net.get("seat")
		if seat is Object:
			found = (seat as Object).get("assets")
			if found is Object:
				return found
	var tree := Engine.get_main_loop() as SceneTree
	return tree.root.get_node_or_null("Assets") if tree != null else null


func _cache_hash_texture(h: String, path: String) -> Texture2D:
	var tex := _texture(path)
	_textures["#" + h] = tex
	return tex


func _on_asset_arrived(h: String, path: String) -> void:
	if h != _waiting_hash:
		return
	var got := path if not path.is_empty() else assets.path_for(h)
	if got.is_empty():
		return
	_cache_hash_texture(h, got)
	_waiting_hash = ""
	_show_loading(-1.0)
	_built_sig = ""
	_on_changed("")


## "Loading map… N%" floating over the board (a fraction < 0 hides it).
func _show_loading(fraction: float) -> void:
	if fraction < 0.0:
		if _loading != null:
			_loading.visible = false
		return
	if _loading == null:
		_loading = Label3D.new()
		_loading.name = "LoadingMap"
		_loading.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		_loading.fixed_size = true
		_loading.pixel_size = 0.0009
		_loading.font_size = 44
		_loading.outline_size = 12
		_loading.outline_modulate = Color(0.04, 0.03, 0.06, 0.9)
		_loading.modulate = Color(1.0, 0.86, 0.55)
		_loading.no_depth_test = true
		_loading.render_priority = 30
		_loading.outline_render_priority = 29
		add_child(_loading)
		var c := board.world_rect.get_center()
		_loading.position = Vector3(c.x, 0.4, c.y)
	_loading.text = "Loading map… %d%%" % roundi(clampf(fraction, 0.0, 1.0) * 100.0)
	_loading.visible = true


## True while this PC waits for the map image.
func loading_map() -> bool:
	return not _waiting_hash.is_empty()


## The map image: res:// paths through the resource loader, others (user://, absolute) read as images.
func _texture(path: String) -> Texture2D:
	if path.is_empty():
		return null
	if _textures.has(path):
		return _textures[path]
	var tex: Texture2D = null
	if path.begins_with("res://") and ResourceLoader.exists(path):
		tex = load(path) as Texture2D
	elif FileAccess.file_exists(path):
		var img := Image.load_from_file(path)
		if img != null and not img.is_empty():
			img.generate_mipmaps()
			tex = ImageTexture.create_from_image(img)
	if tex == null and path == SampleDungeon.IMAGE:
		_paint_sample()
		return null
	if tex == null:
		message.emit("The map image couldn't be loaded (%s). Showing a plain board." % path.get_file(), &"warning")
	_textures[path] = tex
	return tex


## The sample dungeon's image is painted on each PC the first time it's needed, then the board rebuilds.
func _paint_sample() -> void:
	if has_node("SamplePainter"):
		return
	var painter := DungeonPainter.new()
	painter.name = "SamplePainter"
	add_child(painter)
	painter.paint(SampleDungeon.IMAGE)
	var result: Array = await painter.painted
	provide_texture(String(result[0]), result[1] as Texture2D)
	painter.queue_free()
	_built_sig = ""
	_on_changed("")


## Lets a freshly made image stand in for a path (the sample dungeon paints its own map).
func provide_texture(path: String, tex: Texture2D) -> void:
	_textures[path] = tex


## The state roots the board draws from. Chat, presence, the story, the calendar, the session and music
## tracks change often and never touch the board, so they don't cost a sync (QA PERF-009: 22-48 ms per chat
## message on a player's PC).
const VIEW_ROOTS := {"table": true, "interiors": true, "combat": true, "heroes": true}

var vision_queries := 0   # times a player's visible tokens were worked out (perf tests)
var _fog_sig := ""
var _seen_sig := ""
var _seen_ids: Dictionary = {}


func _on_changed(path: String) -> void:
	if not path.is_empty() and not VIEW_ROOTS.has(path.get_slice("/", 0)):
		return
	if not _dirty:
		_dirty = true
		_sync.call_deferred()


func _sync() -> void:
	_dirty = false
	if link == null:
		return
	var want := shown_map()
	if want != map_id:
		rebuild()
		return
	var m := map()
	if m.is_empty():
		return
	if _static_sig(m) != _built_sig:
		_build_static(m)
	var eyes := link.eyes()
	var dm_view := eyes.is_empty()
	var shroud := shrouded()
	walls.sync(m, eyes if not dm_view else link.actor, dm_view)
	lights.sync(m, quality, float((env_node.preset).get("torch_flicker", 1.0)))
	props.water_terrain = TableData.items(m, "terrain") if board.env_ground != null else null
	props.sync(m, quality)
	props.visible = not shroud
	portals.sync(state(), map_id, dm_view and link.is_dm, mpc)
	portals.set_near(_portals_near(m, dm_view))
	portals.visible = not shroud
	traps.sync(m, eyes if not dm_view else link.actor, dm_view and link.is_dm, mpc)
	traps.visible = not shroud
	# EnvGround draws its own tall grass and cover; the old blades only stand on the plain board
	grass.sync(m if board.env_ground == null else {}, mpc, float(quality.get("grass_density", 1.0)))
	grass.visible = not shroud
	fires.sync(m, map_id, mpc, _fires_live)
	_fires_live = true
	_animate_throw()
	_sync_tokens(m, eyes, dm_view)
	budget_shadows()   # at once, so a re-sync's lights never flash their own shadows on for half a second
	var colors := {}
	for id: String in TableData.items(m, "tokens"):
		var t: Dictionary = TableData.item(m, "tokens", id)
		if not String(t.get("owner", "")).is_empty():
			colors[String(t["owner"])] = String(t.get("color", "ffd27a"))
	overlay.sync_items(m, link.actor, link.is_dm, colors)
	overlay.visible = not shroud
	lights.visible = not shroud
	fog.set_enabled(not dm_view)
	if not dm_view:
		# only when what the player sees can have changed: their eyes, the room (walls, doors, scenery,
		# lights) or their explored memory
		var sig := "%s|%d|%d" % [_vision_sig(m, eyes, shroud), hash((m.get("explored", {}) as Dictionary).get(eyes, "")),
			int(quality.get("fog_mask_px_per_cell", 16))]
		if sig != _fog_sig:
			_fog_sig = sig
			fog.redraw(state(), m, eyes, quality, shroud)
	else:
		_fog_sig = ""
	controller.on_state_changed()


## What a player's sight depends on, short of the other tokens: the map, whose eyes, those eyes' tokens
## (where they stand, their senses), and the room (VisionQuery.env_key: walls and doors, scenery, lights,
## ambient light, grid).
func _vision_sig(m: Dictionary, eyes: String, shroud: bool) -> String:
	var toks := TableData.items(m, "tokens")
	var viewers: Array = []
	for vid in VisionQuery.viewers(state(), m, eyes):
		var t: Dictionary = toks.get(vid, {})
		viewers.append([vid, t.get("x"), t.get("y"), t.get("vision"), t.get("size"), t.get("elevation")])
	return "%s|%s|%s|%d|%s" % [map_id, eyes, shroud, hash(viewers), VisionQuery.env_key(m, VisionQuery.light_sources(m), ExploredMemory.spc())]


## Where a door wall leads when a portal to another place sits in it ("Enter The Great Hall"), else "".
func door_hint(wall_id: String) -> String:
	var st := state()
	if wall_id.is_empty() or not st.has(InteriorModule.ROOT):
		return ""
	var w := TableData.item(map(), "walls", wall_id)
	if w.is_empty():
		return ""
	var mid := (TableData.vec(w.get("a")) + TableData.vec(w.get("b"))) * 0.5
	var best := ""
	var best_d := 1.2   # cells
	for p in InteriorModule.portals_in(st, map_id, link != null and link.is_dm and link.eyes().is_empty()):
		var d := TableInteriors.end_at(p).distance_to(mid)
		if d < best_d:
			best_d = d
			best = InteriorModule.portal_hint(st, p)
	return best


## The portals one of the viewer's own heroes stands near: their signs show and their rings glow.
func _portals_near(m: Dictionary, dm_view: bool) -> Dictionary:
	var out: Dictionary = {}
	if link == null or not state().has(InteriorModule.ROOT):
		return out
	for tid: String in TableData.items(m, "tokens"):
		var t := TableData.item(m, "tokens", tid)
		if TokenModule.hero_of(t).is_empty() or not can_control(tid):
			continue
		for p in TableInteriors.portals_near(state(), map_id, t, dm_view):
			out[String(p.get("id", ""))] = true
	return out


## A prop thrown or flung on this map flies along its arc from where it left to where it landed (the
## state already has it at the landing spot; this is only the show).
func _animate_throw() -> void:
	if not state().has(InteriorModule.ROOT):
		return
	var t: Dictionary = InteriorModule.root(state()).get("last_throw", {})
	var at_ms := int(t.get("at_ms", -1))
	if t.is_empty() or at_ms == _last_throw_seen:
		return
	_last_throw_seen = at_ms
	if String(t.get("map", "")) != map_id:
		return
	props.fly(String(t.get("prop", "")), TableModule.point(t.get("from")), TableModule.point(t.get("to")))


## Every light on the board (map lights, lit props, carried torches, fires) shares the quality tier's shadow
## budget ("light_shadows"; High = 4): the brightest and nearest to where the camera looks cast shadows.
func budget_shadows() -> int:
	var list: Array[Light3D] = []
	for root: Node in [lights, props, tokens_root, fires]:
		if root == null:
			continue
		for n: Node in root.find_children("*", "OmniLight3D", true, false):
			list.append(n as Light3D)
		for n: Node in root.find_children("*", "SpotLight3D", true, false):
			list.append(n as Light3D)
	return LightsView.cap_shadows(list, int(quality.get("light_shadows", 4)), camera.target if camera != null else Vector3.ZERO)


## Tokens still standing in as pawns while their models load on background threads (TokenView.stream_model).
func models_pending() -> int:
	var n := 0
	for tv: Variant in tokens.values():
		if is_instance_valid(tv) and (tv as TokenView).model_pending():
			n += 1
	return n


func _sync_tokens(m: Dictionary, eyes: String, dm_view: bool) -> void:
	var toks := TableData.items(m, "tokens")
	visible_tokens.clear()
	if not dm_view and not shrouded():
		# worked out again only when sight or any token (where it is, hidden, spotted...) or the terrain changed
		var sig := "%s|%d|%d|%d" % [_vision_sig(m, eyes, false), hash(toks), hash(TableData.items(m, "terrain")), hash(TableData.settings(state()))]
		if sig != _seen_sig:
			_seen_sig = sig
			_seen_ids = {}
			vision_queries += 1
			for id: Variant in VisionQuery.visible_ids(state(), map_id, eyes)["tokens"]:
				_seen_ids[String(id)] = true
		visible_tokens = _seen_ids.duplicate()
	else:
		_seen_sig = ""
	var fight := CombatState.is_active(state())
	for id: String in toks:
		var t: Dictionary = toks[id]
		var tv: TokenView = tokens.get(id, null)
		var down := TokenView.looks_down(t) or combat_down(id)
		if tv == null:
			tv = TokenView.new()
			tv.stream_model = stream_models
			tokens_root.add_child(tv)
			tv.setup(t, m.get("grid", {}), rig)
			tokens[id] = tv
			tv.set_down(down, false)
		else:
			tv.refresh(t, link.actor if not link.is_dm else "", link.is_dm)
			tv.set_down(down, true)
		tv.set_in_fight(fight and not CombatState.by_token(state(), map_id, id).is_empty())
		tv.visible = dm_view or visible_tokens.has(id)
		if bool(t.get("hidden", false)) and dm_view:
			tv.name_label.modulate = Color(0.75, 0.7, 1.0, 0.6)
	_declutter_hidden_names(toks, dm_view)
	for id: String in tokens.keys():
		if not toks.has(id):
			(tokens[id] as TokenView).queue_free()
			tokens.erase(id)
			selected.erase(id)


const HIDDEN_NAMES_CLUTTER_M := 4.0   # hidden names closer than this stack (a name is about 4 m wide at the usual zoom)


## The DM's hidden tokens (violet names) can stand a square apart, so their names would print over each other:
## stack the names of the ones that crowd each other. Everyone else's name stays where it was.
func _declutter_hidden_names(toks: Dictionary, dm_view: bool) -> void:
	var ids: Array[String] = []
	var pts: Array[Vector2] = []
	for id: String in toks:
		var tv: TokenView = tokens.get(id, null)
		if tv == null or tv.name_label == null:
			continue
		tv.name_label.offset = Vector2.ZERO
		if dm_view and bool((toks[id] as Dictionary).get("hidden", false)):
			var at := TableData.token_pos(toks[id] as Dictionary)
			ids.append(id)
			pts.append(Vector2(at.x * mpc, at.y * mpc))
	var tiers := LabelDeclutter.tiers(pts, HIDDEN_NAMES_CLUTTER_M)
	for k in ids.size():
		(tokens[ids[k]] as TokenView).name_label.offset = LabelDeclutter.offset_for(tiers[k])


func _on_events(evts: Array[GameEvent]) -> void:
	for e in evts:
		if e.type == CombatModule.LOGGED and not (e.is_undo() or e.is_redo()):
			combat_moment(e.payload.get("entry", {}))
		elif e.type == TokenModule.MOVED and String(e.payload.get("map", "")) == map_id:
			var tv: TokenView = tokens.get(String(e.payload.get("id", "")), null)
			if tv == null:
				continue
			var pts: Array[Vector3] = []
			for p: Variant in e.payload.get("path", []):
				var c := TableData.vec(p)
				pts.append(Vector3(c.x * mpc, 0, c.y * mpc))
			_check_traps(String(e.payload.get("id", "")), e.payload.get("path", []))
			var to: Dictionary = e.payload.get("to", {})
			tv.tok["facing"] = to.get("facing", tv.tok.get("facing", 90.0))
			tv.tok["x"] = to.get("x", tv.tok.get("x"))
			tv.tok["y"] = to.get("y", tv.tok.get("y"))
			if not pts.is_empty():
				tv.walk_path(pts, pts.size())
		elif e.type == TableModule.LOOK_REQUESTED and follow_look_here and String(e.payload.get("map", "")) == map_id:
			camera.look_at_point(Vector3(float(e.payload.get("x", 0.0)) * mpc, 0, float(e.payload.get("y", 0.0)) * mpc), float(e.payload.get("zoom", 0.0)))
			if e.actor != link.actor:
				message.emit("The DM asks you to look here.", &"info")


# ------------------------------------------------------------------------------------------------ traps

## On the DM's table: a mini that stepped on an armed trap sets it off (trap_triggered), and a hero passing
## close to a hidden one prompts a passive Perception check (trap_noticed). Players' tables do nothing here.
func _check_traps(token_id: String, path: Variant) -> void:
	if link == null or not link.is_dm or not (path is Array):
		return
	var m := map()
	for tid: String in TrapModule.on_path(m, path as Array):
		trap_triggered.emit(tid, token_id)
		return
	var tok := TableData.item(m, "tokens", token_id)
	if String(tok.get("owner", "")).is_empty():
		return
	for tid: String in TrapModule.near(m, tok):
		trap_noticed.emit(tid, token_id)


# ------------------------------------------------------------------------------------------------ fights

## Is this token's creature defeated in the fight (dead, or dying at 0 hit points)?
func combat_down(token_id: String) -> bool:
	var st := state()
	if not st.has(CombatState.ROOT):
		return false
	var c := CombatState.by_token(st, map_id, token_id)
	return not c.is_empty() and (CombatState.is_defeated(st, c) or CombatState.is_dying(st, c))


## The token on this map that a combatant stands for (null when it has none here).
func token_for_combatant(cid: String) -> TokenView:
	if cid.is_empty():
		return null
	if tokens.has(cid):
		return tokens[cid]
	var st := state()
	var c := CombatState.combatant(st, cid)
	if c.is_empty():
		return null
	var ref := CombatState.token_ref(c)
	if String(ref.get("map", map_id)) == map_id and tokens.has(String(ref.get("id", ""))):
		return tokens[String(ref.get("id", ""))]
	var character := String(c.get("character", ""))
	if character.is_empty():
		return null
	for tv: Variant in tokens.values():
		var t := tv as TokenView
		if t != null and is_instance_valid(t) and (TokenModule.hero_of(t.tok) == character or String(t.tok.get("character", "")) == character):
			return t
	return null


## A blow from the fight's log, shown on the minis (D2-SYS-15): the attacker strikes, shoots or casts facing
## its target, then each target flinches, or falls if the blow defeated it. Players see nothing of steps the
## DM keeps secret. Presentation only: it never changes an outcome.
func combat_moment(raw: Variant) -> void:
	if not (raw is Dictionary) or link == null:
		return
	var entry: Dictionary = raw
	if bool(entry.get("secret", false)) and not (link.is_dm and link.eyes().is_empty()):
		return
	var fx: Dictionary = entry.get("fx", {}) if entry.get("fx") is Dictionary else {}
	var kind := String(fx.get("kind", ""))
	var targets: Array = []
	if fx.get("targets") is Array and not (fx["targets"] as Array).is_empty():
		targets = fx["targets"]
	elif not String(fx.get("target", entry.get("target", ""))).is_empty():
		targets = [String(fx.get("target", entry.get("target", "")))]
	var a := token_for_combatant(String(entry.get("actor", fx.get("attacker", ""))))
	var first: TokenView = token_for_combatant(String(targets[0])) if not targets.is_empty() else null
	var what := String(entry.get("kind", ""))
	if a != null and what in ["attack", "save", "contest"]:
		var move := "cast" if what == "save" else "attack"
		if move == "attack" and first != null and a.position.distance_to(first.position) > VfxPlayer.RANGED_M:
			move = "shoot"
		a.act(move, first.position if first != null else Vector3.INF)
	if not (kind in ["hit", "crit", "save", "down", "death"]):
		return
	var st := state()
	for t: Variant in targets:
		var tv := token_for_combatant(String(t))
		if tv == null or tv == a:
			continue
		var c := CombatState.combatant(st, String(t))
		var dead := kind in ["down", "death"] or (not c.is_empty() and (CombatState.is_defeated(st, c) or CombatState.is_dying(st, c)))
		if kind == "save" and String(fx.get("damage_type", "")).is_empty() and not dead:
			continue
		var slot := "death" if dead else "hit"
		if a == null or not is_inside_tree():
			tv.act(slot)
			continue
		get_tree().create_timer(0.35).timeout.connect(func() -> void:
			if is_instance_valid(tv):
				tv.act(slot))


# ------------------------------------------------------------------------------------------------ nameplates

func _process(delta: float) -> void:
	_shadow_t -= delta
	if _shadow_t <= 0.0:
		_shadow_t = 0.5
		budget_shadows()
	_declutter_t -= delta
	if _declutter_t <= 0.0:
		_declutter_t = 0.1
		declutter_names()
		reveal_tokens()
	if not _waiting_hash.is_empty():
		_asset_poll -= delta
		if _asset_poll <= 0.0:
			_asset_poll = 0.25
			var got := assets.path_for(_waiting_hash)
			if not got.is_empty():
				_on_asset_arrived(_waiting_hash, got)
			else:
				_show_loading(assets.fraction(_waiting_hash))


## Hides nameplates that would overprint a more important one (selected/hovered, then your own tokens, then
## other player characters, then the rest; nearer first), so crowded groups stay readable from any angle.
## Tree crowns and tall foliage between the camera and the tokens fade out (EnvLibrary.set_reveal, Field
## Manual A143), on the maps that have them: up to 8 tokens, the selected and the controllable first.
func reveal_tokens() -> void:
	var pts: Array[Vector3] = []
	if board != null and board.env_ground != null:
		var order: Array[String] = []
		for id: String in selected:
			order.append(id)
		for id: Variant in tokens:
			if not order.has(String(id)) and can_control(String(id)):
				order.append(String(id))
		for id: Variant in tokens:
			if not order.has(String(id)):
				order.append(String(id))
		for id: String in order:
			if pts.size() >= 8:
				break
			var tv: Variant = tokens.get(id)
			if is_instance_valid(tv) and (tv as Node3D).visible:
				pts.append((tv as Node3D).global_position)
	var sig := str(pts)
	if sig == _reveal_sig:
		return
	_reveal_sig = sig
	EnvLibrary.set_reveal(pts, 1.5)


func declutter_names() -> void:
	if camera == null or camera.cam == null or tokens.is_empty():
		return
	var cam := camera.cam
	var k := CinematicView.fov_span(cam) / (2.0 * tan(deg_to_rad(cam.fov) * 0.5))
	var order: Array[Dictionary] = []
	for id: String in tokens:
		var tv: TokenView = tokens[id]
		if not tv.visible or tv.name_label == null or tv.name_label.text.is_empty():
			continue
		var p := tv.name_label.global_position
		if cam.is_position_behind(p):
			continue
		var rank := 0
		if tv.selected or tv.hovered:
			rank = 3
		elif link != null and String(tv.tok.get("owner", "")) == link.actor:
			rank = 2
		elif not String(tv.tok.get("owner", "")).is_empty():
			rank = 1
		order.append({"tv": tv, "rank": rank, "dist": cam.global_position.distance_to(p), "id": id})
	order.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["rank"]) != int(b["rank"]):
			return int(a["rank"]) > int(b["rank"])
		if not is_equal_approx(float(a["dist"]), float(b["dist"])):
			return float(a["dist"]) < float(b["dist"])
		return String(a["id"]) < String(b["id"]))
	var taken: Array[Rect2] = []
	for o: Dictionary in order:
		var tv: TokenView = o["tv"]
		var lbl := tv.name_label
		var font: Font = lbl.font if lbl.font != null else ThemeDB.fallback_font
		var size := font.get_string_size(lbl.text, HORIZONTAL_ALIGNMENT_LEFT, -1, lbl.font_size) * lbl.pixel_size * k
		var sp := cam.unproject_position(lbl.global_position)
		var r := Rect2(sp.x - size.x * 0.5, sp.y - size.y, size.x, size.y).grow(2.0)
		var free := true
		for t: Rect2 in taken:
			if t.intersects(r):
				free = false
				break
		lbl.visible = free
		if free:
			taken.append(r)


# ------------------------------------------------------------------------------------------------ helpers

func cell_of(world: Vector3) -> Vector2:
	return Vector2(world.x, world.z) / mpc


func world_of(cell: Vector2) -> Vector3:
	return Vector3(cell.x * mpc, 0, cell.y * mpc)


## The token under a screen position (nearest along the ray), or "".
func token_at(screen: Vector2) -> String:
	var from := camera.cam.project_ray_origin(screen)
	var dir := camera.cam.project_ray_normal(screen)
	var best := ""
	var best_t := INF
	for id: String in tokens:
		var tv: TokenView = tokens[id]
		if not tv.visible:
			continue
		var t := tv.hit_distance(from, dir)
		if t < best_t:
			best_t = t
			best = id
	return best


func select(ids: Array[String]) -> void:
	for id in selected:
		if tokens.has(id):
			(tokens[id] as TokenView).set_selected(false)
	selected = ids.duplicate()
	for id in selected:
		if tokens.has(id):
			(tokens[id] as TokenView).set_selected(true)
	selection_changed.emit(selected)


## May this viewer move this token? (the host checks again; this only shapes the UI)
func can_control(id: String) -> bool:
	if link == null:
		return false
	if link.is_dm:
		return true
	var tok := TableData.token(state(), map_id, id)
	var hero := TokenModule.hero_of(tok)
	var says: Variant = null
	if not hero.is_empty() and _lobby_seats.has(hero):
		says = _lobby_controls.has(hero)
	return TablePermissions.decide(tok, link.actor, says)


func request(type: StringName, payload: Dictionary) -> Result:
	var r := link.request(type, payload)
	if not r.ok and r.code != &"no_change":
		message.emit(r.message, &"warning")
	return r


## Frames a world point (used by follow-my-token and double-click).
func focus_token(id: String) -> void:
	if tokens.has(id):
		camera.look_at_point((tokens[id] as TokenView).position)
