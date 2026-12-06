extends TestCase
## Phase 10 release: campaign models reach the players' PCs over the network, never in the installer
## (ModelShare, ModelSeal, ModelPrefetchModule). The DM's PC seals a model and lists it in the public prefetch
## root; every player's PC fetches the sealed file in the background through the existing asset transfer
## (core/net/assets), keeps it by hash and opens it only with the key a visible token carries. Every model
## is a small synthetic one; time is simulated, so nothing sleeps.

const SECRET_HEX := "c0ffee42"
const PLAYERS := ["Avander", "Brisk", "Corin", "Dell", "Esk"]

var root := ""
var settings: Dictionary = {}
var now := 1000
var host_store: StateStore
var host_end: LoopbackTransport
var host: HostSession
var dm: ClientSession
var files: AssetStore
var dir := ""
var _ends: Array[Transport] = []
var _clients: Array[AssetClient] = []


func registry() -> ActionRegistry:
	var reg := ActionRegistry.new()
	TableModule.register(reg)
	ChatModule.register(reg)
	PresenceModule.register(reg)
	ModelPrefetchModule.register(reg)
	return reg


func before_each() -> void:
	root = "user://test_tmp/%s/" % Ids.make("rm_").to_lower()
	dir = "zz_release_test_%s/" % Ids.make("m_").to_lower()
	now = 1000
	settings = AssetRef.data().duplicate(true)
	var t: Dictionary = settings["transfer"]
	t["chunk_bytes"] = 4096
	t["peer_bytes_per_s"] = 64 * 1024
	t["total_bytes_per_s"] = 256 * 1024
	t["burst_bytes"] = 16384
	t["stall_ms"] = 2000
	t["scan_every_ms"] = 0
	_ends.clear()
	_clients.clear()
	ModelShare.clear_cache()
	var state := {"format": 1}
	TableModule.initial(state)
	ChatModule.initial(state)
	PresenceModule.initial(state)
	ModelPrefetchModule.initial(state)
	host_store = StateStore.new(registry(), state)
	host_end = LoopbackTransport.new()
	host = HostSession.new(host_store, host_end)
	host.lobby.secret = SECRET_HEX.hex_decode()
	files = AssetStore.new(root + "dm_assets/", PackedStringArray(), settings)
	host.assets = AssetHost.new(host, files, settings)
	host.assets.clock = func() -> int: return now
	_ends.append(host_end)
	dm = seat("Dee", "", host.dm_key)
	pump()


func after_each() -> void:
	for c in _clients:
		c.bind(null)
	_clients.clear()
	for e in _ends:
		e.close()
	_ends.clear()
	dm = null
	host = null
	host_store = null
	host_end = null
	files = null
	ModelShare.clear_cache()
	FileTree.remove(root)
	FileTree.remove(CampaignFiles.user_dir() + dir)
	DirAccess.remove_absolute(CampaignFiles.user_dir().trim_suffix("/"))  # only if this test made it (empty)


# ------------------------------------------------------------------------------------------------ the seal

func test_a_sealed_model_opens_only_with_its_key() -> void:
	var glb := glb_bytes(2)
	var secret := "0123456789abcdef0123456789abcdef".to_utf8_buffer()
	var s := ModelSeal.seal(glb, secret)
	assert_false(s.is_empty())
	var sealed: PackedByteArray = s["bytes"]
	assert_true(ModelSeal.is_glb(sealed), "a valid glTF file, so the asset transfer carries it as a model")
	assert_true(AssetRef.sniff(sealed.slice(0, 16), "glb"))
	assert_true(ModelSeal.is_sealed(sealed))
	assert_eq(ModelSeal.open(sealed, String(s["key"])), glb, "the key gives the model back, byte for byte")
	assert_eq(ModelSeal.seal(glb, secret)["bytes"], sealed, "the same model seals to the same file: caches stay valid")
	var other := ModelSeal.seal(glb, "another DM's secret, 32 bytes!!".to_utf8_buffer())
	assert_true(other["bytes"] != sealed and other["key"] != s["key"], "another DM's seal differs")
	assert_true(ModelSeal.open(sealed, String(other["key"])).is_empty(), "a wrong key opens nothing")
	assert_true(ModelSeal.open(sealed, "").is_empty())
	var damaged := sealed.duplicate()
	var mid := damaged.size() >> 1
	damaged[mid] = damaged[mid] ^ 0x5A
	assert_true(ModelSeal.open(damaged, String(s["key"])).is_empty(), "a damaged file is refused, never half-read")
	assert_true(ModelSeal.seal("not a model".to_utf8_buffer(), secret).is_empty())
	var as_found := CampaignAssets.scene_from_glb(sealed)
	var shown := 0
	if as_found != null:
		var n := as_found.instantiate()
		shown = n.find_children("*", "MeshInstance3D", true, false).size()
		n.free()
	assert_eq(shown, 0, "opened as a plain glTF (the game, or a 3D program) it shows nothing")


# ------------------------------------------------------------------------------------------------ over the network

func test_five_players_get_the_model_ahead_and_open_it_when_the_token_shows() -> void:
	write_campaign_glb(dir + "brute.glb", 3)
	var players: Array[ClientSession] = []
	var caches: Array[AssetClient] = []
	for i in PLAYERS.size():
		var p := seat(PLAYERS[i], "c_player%02d_abcdefgh" % i)
		players.append(p)
		caches.append(client_for(p, "cache_%d" % i))
	assert_true(run_until(func() -> bool:
		for p in players:
			if not p.is_joined():
				return false
		return true), "everyone is at the table")
	# Session start: the DM's PC lists the planned model; nothing about it is visible yet.
	var listed := ModelShare.prefetch(dm, files, PackedStringArray(["campaign/" + dir + "brute.glb", "campaign/" + dir + "missing.glb"]))
	assert_ok(listed)
	assert_eq(int(listed.value), 1, "a model this PC doesn't have is skipped")
	var shared := ModelShare.share(files, "campaign/" + dir + "brute.glb")
	var sha := String(shared["hash"])
	assert_true(files.has(sha), "the sealed file is in the DM's asset store")
	pump()
	assert_true(run_until(func() -> bool:
		for c in caches:
			if not c.has(sha):
				return false
		return true, 120000), "every player's PC fetched it in the background")
	for i in caches.size():
		var path := caches[i].path_for(sha)
		assert_true(path.begins_with(root + "cache_%d/" % i) and path.get_file() == sha + ".glb", "kept under its hash")
		assert_eq(AssetStore.sha256_file(path), sha)
		assert_true(ModelSeal.is_sealed(FileAccess.get_file_as_bytes(path)), "sealed: no model in it without the key")
	for p in players:
		assert_false(JSON.stringify(p.store.state).contains(String(shared["key"])), "no player holds the key yet")
	# The DM places the monster hidden, then shows it: the token carries the key (the firewall decides).
	var tok := {"id": "brute", "name": "Brute", "x": 2.5, "y": 2.5, "hidden": true}
	tok.merge(ModelShare.token_fields(files, "res://campaign/" + dir + "brute.glb"), true)
	assert_eq(String(tok["model"]), "asset://" + sha)
	var state := {"table": {"maps": {"m": {"tokens": {"brute": tok}}}}}
	var player_view := Visibility.project_table(state, {"id": "avander", "role": "player"})
	assert_false(JSON.stringify(player_view).contains(String(tok["model_key"])), "hidden: neither the token nor its key reaches a player")
	tok["hidden"] = false
	var shown := Visibility.project_table(state, {"id": "avander", "role": "player"})
	var seen: Dictionary = (((shown["maps"] as Dictionary)["m"] as Dictionary)["tokens"] as Dictionary)["brute"]
	var received := 0
	for c in caches:
		received += c.bytes_received
	for c in caches:
		ModelShare.clear_cache()
		assert_false(ModelShare.pending(seen, c), "already here: no shimmer")
		var model := ModelShare.instantiate(seen, c)
		assert_not_null(model, "shown: the player's PC opens it at once")
		if model != null:
			assert_eq(model.find_children("*", "MeshInstance3D", true, false).size(), 3)
			model.free()
	var after := 0
	for c in caches:
		after += c.bytes_received
	assert_eq(after, received, "the reveal costs no transfer")
	assert_true(int(host.assets.sent_to.get("c_player00_abcdefgh", 0)) >= int(shared["size"]), "sent once per player")
	# The DM's own seat opens it from the DM's files.
	var mine := AssetClient.new(AssetStore.new(root + "dm_cache/", PackedStringArray(), settings), files, settings)
	var dm_model := ModelShare.instantiate(seen, mine)
	assert_not_null(dm_model)
	if dm_model != null:
		dm_model.free()
	# Next session: the cache is still there, nothing to fetch.
	var again := AssetClient.new(AssetStore.new(root + "cache_0/", PackedStringArray(), settings), null, settings)
	assert_true(again.has(sha), "kept across sessions by its sha256")
	assert_eq(ModelShare.share(files, "campaign/" + dir + "brute.glb")["hash"], sha, "and the DM's PC seals it to the same file again")


func test_a_model_not_here_yet_is_pending_then_arrives() -> void:
	write_campaign_glb(dir + "ghoul.glb", 1)
	var tok := ModelShare.token_fields(files, "campaign/" + dir + "ghoul.glb")
	assert_false(tok.is_empty())
	var p := seat("Avander", "c_player00_abcdefgh")
	var c := client_for(p, "cache_p")
	assert_true(run_until(func() -> bool: return p.is_joined()))
	assert_true(ModelShare.is_shared(tok))
	assert_true(ModelShare.pending(tok, c), "the pawn shows, shimmering")
	assert_null(ModelShare.instantiate(tok, c), "nothing to show yet")
	assert_false(ModelShare.is_shared({"model": "res://assets/characters/vax/vax.glb"}), "a model in the game isn't shared")
	assert_true(ModelShare.token_fields(files, "res://assets/characters/vax/vax.glb").is_empty())
	var specs: Array = [{"monster": "ghoul", "place": {"map": "m", "at": [1.5, 1.5], "model": "res://campaign/" + dir + "ghoul.glb"}},
		{"monster": "orc", "place": {"map": "m", "at": [2.5, 1.5], "model": ""}}, {"monster": "x"}]
	var uris := ModelShare.share_places(specs, files)
	assert_eq(uris.size(), 1)
	var place: Dictionary = (specs[0] as Dictionary)["place"]
	assert_eq(String(place["model"]), String(tok["model"]), "a fight's placement gets the shared model")
	assert_eq(String(place["model_key"]), String(tok["model_key"]))
	assert_eq(String(((specs[1] as Dictionary)["place"] as Dictionary)["model"]), "", "no model: the pawn")
	var pawn := MeshInstance3D.new()
	pawn.mesh = BoxMesh.new()
	ModelShare.shimmer(pawn, true)
	assert_not_null(pawn.material_overlay, "shimmering")
	ModelShare.shimmer(pawn, false)
	assert_null(pawn.material_overlay, "and back to normal")
	pawn.free()


func test_only_the_dm_lists_models_and_only_shared_files() -> void:
	var p := seat("Avander", "c_player00_abcdefgh")
	assert_true(run_until(func() -> bool: return p.is_joined()))
	var uri := "asset://" + "ab".repeat(32)
	assert_ok(dm.request(ModelPrefetchModule.SET, {"models": [uri, uri]}))
	pump()
	var listed := ModelPrefetchModule.models(host_store.state)
	assert_eq(listed.size(), 1, "once each")
	assert_eq(listed[0] if not listed.is_empty() else "", uri)
	assert_eq(ModelPrefetchModule.models(p.store.state).size(), 1, "the same list for everyone")
	p.request(ModelPrefetchModule.SET, {"models": []})
	pump()
	assert_eq(ModelPrefetchModule.models(host_store.state).size(), 1, "a player can't change it")
	dm.request(ModelPrefetchModule.SET, {"models": ["campaign/monsters/x.glb"]})
	pump()
	assert_eq(ModelPrefetchModule.models(host_store.state), listed, "names and paths never go in")
	var direct := ModelPrefetchModule._handle_set(host_store.state, Command.create(ModelPrefetchModule.SET, {"models": ["campaign/monsters/x.glb"]}), CommandContext.new("dm", CommandContext.DM, now))
	assert_false(direct.ok)


func test_a_spawned_monster_joins_the_list_and_the_map_in_play_comes_first() -> void:
	var first := "asset://" + "aa".repeat(32)
	var later := "asset://" + "bb".repeat(32)
	assert_ok(ModelShare.prefetch(dm, files, PackedStringArray([first])))
	pump()
	assert_ok(ModelShare.prefetch(dm, files, PackedStringArray([later, first]), true))
	pump()
	var listed := ModelPrefetchModule.models(host_store.state)
	assert_eq(listed.size(), 2, "added after the others, once each")
	assert_eq(listed[0] if listed.size() == 2 else "", first)
	var key := "cd".repeat(32)
	var state := {"table": {"maps": {"m": {"tokens": {
		"ghoul": {"id": "ghoul", "model": later, "model_key": key, "hidden": true},
		"twin": {"id": "twin", "model": later, "model_key": key},
		"hero": {"id": "hero", "model": "res://assets/characters/vax/vax.glb"}}}}}}
	var on_map := ModelShare.map_models(state, "m")
	assert_eq(on_map.size(), 1, "hidden ones count; each model once; models in the game don't")
	assert_eq(on_map[0] if on_map.size() == 1 else "", later)
	assert_eq(ModelShare.map_models(state, "nowhere").size(), 0)


# ------------------------------------------------------------------------------------------------ helpers

func seat(display_name: String, client_id: String, dm_key: String = "") -> ClientSession:
	var end := LoopbackTransport.new()
	LoopbackTransport.link(host_end, end)
	_ends.append(end)
	var join := {"secret": SECRET_HEX}
	if not client_id.is_empty():
		join["client_id"] = client_id
	return ClientSession.new(StateStore.new(registry()), end, display_name, dm_key, join)


func client_for(s: ClientSession, cache_folder: String) -> AssetClient:
	var c := AssetClient.new(AssetStore.new(root + cache_folder + "/", PackedStringArray(), settings), null, settings)
	c.clock = func() -> int: return now
	c.bind(s)
	_clients.append(c)
	return c


func pump(rounds: int = 6) -> void:
	for i in rounds:
		for e in _ends:
			e.poll()


func step(ms: int = 50) -> void:
	now += ms
	pump(2)
	host.assets.tick()
	for c in _clients:
		c.poll()
	pump(2)


func run_until(done: Callable, max_ms: int = 60000, ms: int = 50) -> bool:
	var waited := 0
	while waited < max_ms:
		if bool(done.call()):
			return true
		step(ms)
		waited += ms
	return bool(done.call())


## A binary glTF with `boxes` textured boxes.
static func glb_bytes(boxes: int) -> PackedByteArray:
	var model := Node3D.new()
	model.name = "Model"
	for i in range(boxes):
		var mi := MeshInstance3D.new()
		mi.name = "Box%d" % i
		var box := BoxMesh.new()
		var mat := StandardMaterial3D.new()
		var img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
		img.fill(Color(0.3, 0.6, 0.2))
		mat.albedo_texture = ImageTexture.create_from_image(img)
		box.material = mat
		mi.mesh = box
		mi.position.x = float(i)
		model.add_child(mi)
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	doc.append_from_scene(model, state)
	var out := doc.generate_buffer(state)
	model.free()
	return out


func write_campaign_glb(rel: String, boxes: int) -> void:
	var path := CampaignFiles.user_dir() + rel
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(glb_bytes(boxes))
	f.close()
