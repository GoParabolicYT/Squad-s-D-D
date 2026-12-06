class_name ModelShare
extends RefCounted
## Campaign models (monsters, story figures) on every PC at the table, sent from the DM's PC over the
## network: the installer never holds campaign/, so the players' PCs only ever get a model this way.
##
## The DM's side:
##   ModelShare.token_fields(ModelShare.dm_files(), "res://campaign/monsters/m1/m1.glb")
##       -> {"model": "asset://<sha256>", "model_key": "<hex>"}: merge into the token the DM places
##   ModelShare.prefetch(dm_seat, ModelShare.dm_files(), paths)
##       -> at session start: the models the map and the planned encounters use, sealed and listed in the
##          public "prefetch" root (ModelPrefetchModule), so every player's PC fetches them in the background
## Every PC (the DM's seat too):
##   ModelShare.instantiate(tok, Net.assets)   # a Node3D, or null while the model is still on its way
##   ModelShare.pending(tok, Net.assets)       # true meanwhile: show the pawn with ModelShare.shimmer(pawn, true)
##   Net.assets.ready                          # a file arrived: try instantiate() again, swap it in
##
## How the spoiler firewall stays whole: what travels ahead of time is the sealed file (ModelSeal: AES-256,
## inside an empty glTF wrapper), and the existing transfer (core/net/assets) sends it only because the
## public prefetch list or a visible token names it. The key ("model_key") lives in the token itself, and a
## hidden token never reaches a player's PC (core/net/visibility.gd), so a player holds the key exactly when
## the token is shown. The cached file is user://cache/assets/<sha256>.glb: a hashed name, an empty scene
## to anything but this code, kept across sessions (the same model always seals to the same file, so the
## next session doesn't fetch it again). The opened model only ever exists in memory.

const SECRET_FILE := "release/model_secret.key"
const KEY_FIELD := "model_key"
const MODEL_FIELD := "model"

static var _opened: Dictionary = {}   # sealed sha256 -> PackedScene (memory only)
static var _sealed: Dictionary = {}   # source file -> {"stamp", "hash", "key", "size"}


# ------------------------------------------------------------------------------------------------ the DM's side

## The DM's secret for sealing (32 random bytes in the DM's own folder, made once). Players never see it.
static func secret() -> PackedByteArray:
	var path := AppPaths.root() + SECRET_FILE
	if FileAccess.file_exists(path):
		var have := FileAccess.get_file_as_bytes(path)
		if have.size() == ModelSeal.KEY_BYTES:
			return have
	var fresh := Crypto.new().generate_random_bytes(ModelSeal.KEY_BYTES)
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return PackedByteArray()
	f.store_buffer(fresh)
	f.close()
	return fresh


## The DM's asset store: the hosted table's (what AssetHost sends from), else the campaign's own.
static func dm_files() -> AssetStore:
	var tree := Engine.get_main_loop() as SceneTree
	var net: Node = tree.root.get_node_or_null("Net") if tree != null else null
	var host: Variant = net.get("host") if net != null else null
	if host is HostSession and (host as HostSession).assets != null:
		return (host as HostSession).assets.files
	return AssetStore.for_table()


## Seals the campaign model `model_path` into `files` (once per file version). Value: {"uri", "hash",
## "key", "size"}, or {} when this PC has no such campaign .glb (a player's PC, a res:// model that ships in
## the game anyway, a .gltf with separate files, or a file too big to share).
static func share(files: AssetStore, model_path: String, secret_bytes: PackedByteArray = PackedByteArray()) -> Dictionary:
	if not CampaignAssets.is_campaign(model_path):
		return {}
	var src := CampaignAssets.source_file(model_path)
	if src.is_empty() or src.get_extension().to_lower() != "glb":
		return {}
	var stamp := FileAccess.get_modified_time(src)
	var known: Dictionary = _sealed.get(src, {})
	if not known.is_empty() and int(known["stamp"]) == stamp and files.has(String(known["hash"])):
		return _out(known)
	var key_source := secret_bytes if not secret_bytes.is_empty() else secret()
	var s := ModelSeal.seal(FileAccess.get_file_as_bytes(src), key_source)
	if s.is_empty():
		return {}
	var r := files.import_bytes(s["bytes"] as PackedByteArray, "model.glb")
	if not r.ok:
		return {}
	known = {"stamp": stamp, "hash": String((r.value as Dictionary)["hash"]), "key": String(s["key"]), "size": int((r.value as Dictionary)["size"])}
	_sealed[src] = known
	return _out(known)


## What a token placed by the DM carries for `model_path`: {"model": "asset://…", "model_key": "…"}, or {}
## (keep the token's own model: the pawn, or a model that ships in the game).
static func token_fields(files: AssetStore, model_path: String) -> Dictionary:
	var s := share(files, model_path)
	if s.is_empty():
		return {}
	return {MODEL_FIELD: String(s["uri"]), KEY_FIELD: String(s["key"])}


## For a fight's setup on the DM's PC (before the command, never inside it): every combatant spec with a
## "place" whose "model" is a campaign model gets the shared "model" and its "model_key" instead
## (CombatPlacement.place's output). Value: the uris shared, for prefetch(…, keep = true).
static func share_places(specs: Array, files: AssetStore = null) -> Array[String]:
	var out: Array[String] = []
	var store := files if files != null else dm_files()
	for spec: Variant in specs:
		var place: Variant = (spec as Dictionary).get("place") if spec is Dictionary else null
		if not (place is Dictionary):
			continue
		var fields := token_fields(store, String((place as Dictionary).get(MODEL_FIELD, "")))
		if fields.is_empty():
			continue
		(place as Dictionary).merge(fields, true)
		if not out.has(String(fields[MODEL_FIELD])):
			out.append(String(fields[MODEL_FIELD]))
	return out


## The sealed uris for `models` (campaign model paths, or uris already shared), in order, once each; models
## this PC lacks are skipped.
static func prefetch_uris(files: AssetStore, models: PackedStringArray) -> Array[String]:
	var out: Array[String] = []
	for p in models:
		var uri := p if AssetRef.is_uri(p) else String(share(files, p).get("uri", ""))
		if not uri.is_empty() and not out.has(uri):
			out.append(uri)
	return out


## Lists the sealed models for `models` (campaign model paths or shared uris, the most urgent first) in the
## public prefetch root through the DM's seat, so every player's PC fetches them in the background.
## Session start: map_models() of the map in play, then the planned encounters' MonsterModels.model_for().
## A monster spawned later: prefetch(seat, files, [its path], true) adds it after the others.
## `keep`: keep what's listed already (first). Value: how many are listed.
static func prefetch(dm_seat: ClientSession, files: AssetStore, models: PackedStringArray, keep: bool = false) -> Result:
	var all := PackedStringArray(ModelPrefetchModule.models(dm_seat.store.state)) if keep else PackedStringArray()
	all.append_array(models)
	var uris := prefetch_uris(files, all)
	var r := dm_seat.request(ModelPrefetchModule.SET, {"models": uris})
	return Result.success(uris.size()) if r.ok else r


## The shared models of every token on map `map_id` in the DM's state, hidden ones included (they're the
## ones worth sending ahead: sealed, they show nothing until revealed).
static func map_models(state: Dictionary, map_id: String) -> PackedStringArray:
	var out := PackedStringArray()
	var m: Variant = StateStore.read(state, "table/maps/" + map_id, {})
	var toks: Variant = (m as Dictionary).get("tokens", {}) if m is Dictionary else {}
	if toks is Dictionary:
		for tid: Variant in (toks as Dictionary):
			var t: Variant = (toks as Dictionary)[tid]
			if t is Dictionary and is_shared(t as Dictionary) and not out.has(String((t as Dictionary)[MODEL_FIELD])):
				out.append(String((t as Dictionary)[MODEL_FIELD]))
	return out


# ------------------------------------------------------------------------------------------------ every PC

## Does the token use a shared (sealed) campaign model?
static func is_shared(tok: Dictionary) -> bool:
	return AssetRef.is_uri(String(tok.get(MODEL_FIELD, ""))) and String(tok.get(KEY_FIELD, "")).length() == ModelSeal.KEY_BYTES * 2


## A new instance of the token's shared model, or null while it isn't on this PC yet (it's asked for) or
## can't be opened. `client` is Net.assets (the DM's seat reads the DM's own files through it).
static func instantiate(tok: Dictionary, client: AssetClient) -> Node3D:
	if not is_shared(tok):
		return null
	var sha := AssetRef.hash_of(String(tok[MODEL_FIELD]))
	var scene: PackedScene = _opened.get(sha)
	if scene == null:
		var path := client.resolve(String(tok[MODEL_FIELD])) if client != null else ""
		if path.is_empty():
			return null
		scene = open_scene(path, String(tok[KEY_FIELD]))
		if scene == null:
			return null
		_opened[sha] = scene
	return CampaignAssets.node_of(scene)


## The model in the sealed file at `path`, opened in memory with `key_hex`, or null.
static func open_scene(path: String, key_hex: String) -> PackedScene:
	if not FileAccess.file_exists(path):
		return null
	return CampaignAssets.scene_from_glb(ModelSeal.open(FileAccess.get_file_as_bytes(path), key_hex))


## Is the token's shared model still on its way (show the pawn, shimmering)?
static func pending(tok: Dictionary, client: AssetClient) -> bool:
	if not is_shared(tok) or client == null:
		return false
	var sha := AssetRef.hash_of(String(tok[MODEL_FIELD]))
	return not _opened.has(sha) and not client.has(sha) and not client.is_failed(sha)


## A soft light band sweeping up `root`'s meshes while its model loads (on), or gone (off).
static func shimmer(root: Node, on: bool) -> void:
	if root == null:
		return
	var mat: ShaderMaterial = null
	if on:
		var sh := Shader.new()
		sh.code = SHIMMER_SHADER
		mat = ShaderMaterial.new()
		mat.shader = sh
	var list: Array[Node] = root.find_children("*", "GeometryInstance3D", true, false)
	if root is GeometryInstance3D:
		list.append(root)
	for n: Node in list:
		(n as GeometryInstance3D).material_overlay = mat


## Models opened and sealed so far (diagnostics, tests).
static func opened() -> int:
	return _opened.size()


## Forgets opened and sealed models (a table closed, a new DM pack, tests).
static func clear_cache() -> void:
	_opened.clear()
	_sealed.clear()


static func _out(known: Dictionary) -> Dictionary:
	return {"uri": AssetRef.uri(String(known["hash"])), "hash": String(known["hash"]), "key": String(known["key"]), "size": int(known["size"])}


const SHIMMER_SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_back, shadows_disabled;

void fragment() {
	float y = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).y;
	float band = fract(TIME * 0.45 - y * 0.6);
	float k = smoothstep(0.0, 0.12, band) * (1.0 - smoothstep(0.12, 0.3, band));
	ALBEDO = vec3(1.0, 0.86, 0.6) * k * 0.35;
	ALPHA = k * 0.35;
}
"""
