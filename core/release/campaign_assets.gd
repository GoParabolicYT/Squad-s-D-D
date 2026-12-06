class_name CampaignAssets
extends RefCounted
## The DM's campaign models (monsters, story props) at run time, from wherever this PC has them.
##
## The DM plays from an exported build plus the DM pack, and an export never holds campaign/: nothing in it
## was imported by Godot, so load("res://campaign/...") can't work there. The pack unpacks the raw .glb/.gltf
## files into <user folder>/campaign/ (DmPack), and this reads them with GLTFDocument instead, embedded or
## relative textures included. Resolution, like CampaignFiles:
##   1. <user folder>/campaign/<rel>, read with GLTFDocument (the DM's exported build);
##   2. res://campaign/<rel> as the editor imported it (a development PC running the project);
##   3. res://campaign/<rel> read with GLTFDocument (the project, before Godot has imported it).
## Each file is read once and kept as a PackedScene (until the file changes, e.g. a newer DM pack), so every
## call returns a fresh instance that shares meshes and textures. Nothing here prints or logs a path.

const MODEL_EXTS := ["glb", "gltf"]

static var _cache: Dictionary = {}  # source path -> {"stamp": int, "scene": PackedScene}


## A new instance of the campaign model `rel` ("monsters/x.glb"; a leading "campaign/" or "res://campaign/"
## is fine), or null when this PC doesn't have it or it can't be read.
static func load_glb(rel: String) -> Node3D:
	return load_from(rel, CampaignFiles.user_dir(), CampaignFiles.dev_dir())


## Does this PC have the campaign model `rel` in any of the three places?
static func has_model(rel: String) -> bool:
	return not _source(rel, CampaignFiles.user_dir(), CampaignFiles.dev_dir()).is_empty()


## Is `path` a campaign path ("campaign/...", "res://campaign/..." or inside the user folder's campaign/)?
static func is_campaign(path: String) -> bool:
	var p := path.strip_edges().replace("\\", "/")
	return p.begins_with(CampaignFiles.FOLDER) or p.begins_with(CampaignFiles.dev_dir()) or p.begins_with(CampaignFiles.user_dir())


## For model loaders that take any path (a token's "model"): can `path` be instantiated on this PC? Campaign
## paths through has_model(), everything else through the resource loader.
static func exists(path: String) -> bool:
	if is_campaign(path):
		return has_model(_rel(path))
	return not path.is_empty() and ResourceLoader.exists(path)


## The file the campaign model `path` is read from on this PC (the DM pack's copy first, else the project's
## raw file), or "" when there's none to read (ModelShare seals it from here).
static func source_file(path: String) -> String:
	var src := _source(_rel(path), CampaignFiles.user_dir(), CampaignFiles.dev_dir())
	return src if not src.is_empty() and FileAccess.file_exists(src) else ""


## A new instance of any model path: campaign paths through load_glb(), others with load(). Null when it
## can't be loaded.
static func instantiate(path: String) -> Node3D:
	if is_campaign(path):
		return load_glb(_rel(path))
	if path.is_empty() or not ResourceLoader.exists(path):
		return null
	var ps := load(path) as PackedScene
	if ps == null:
		return null
	return _as_node3d(ps.instantiate())


## load_glb() with the two folders given (tests use temporary ones).
static func load_from(rel: String, user_folder: String, dev_folder: String) -> Node3D:
	var src := _source(rel, user_folder, dev_folder)
	if src.is_empty():
		return null
	if src.begins_with(CampaignFiles.DEV_ROOT) and ResourceLoader.exists(src):
		var imported := load(src) as PackedScene
		return _as_node3d(imported.instantiate()) if imported != null else null
	var stamp := FileAccess.get_modified_time(src)
	var hit: Dictionary = _cache.get(src, {})
	if hit.is_empty() or int(hit["stamp"]) != stamp:
		var scene := _read(src)
		if scene == null:
			return null
		hit = {"stamp": stamp, "scene": scene}
		_cache[src] = hit
	return _as_node3d((hit["scene"] as PackedScene).instantiate())


## How many models are kept read (for tests and diagnostics).
static func cached() -> int:
	return _cache.size()


## Forgets every model read so far (a new DM pack was loaded; tests).
static func clear_cache() -> void:
	_cache.clear()


# ------------------------------------------------------------------------------------------------ internals

## Where `rel` is read from: the user copy, the dev import, the dev file; "" when none.
static func _source(rel: String, user_folder: String, dev_folder: String) -> String:
	var clean := CampaignFiles.clean_rel(_rel(rel))
	if clean.is_empty() or not MODEL_EXTS.has(clean.get_extension().to_lower()):
		return ""
	var mine := _slash(user_folder) + clean
	if FileAccess.file_exists(mine):
		return mine
	var dev := _slash(dev_folder) + clean
	if ResourceLoader.exists(dev) or FileAccess.file_exists(dev):
		return dev
	return ""


static func _rel(path: String) -> String:
	var p := path.strip_edges().replace("\\", "/")
	if p.begins_with(CampaignFiles.user_dir()):
		return p.substr(CampaignFiles.user_dir().length())
	return p


## Reads a .glb/.gltf with GLTFDocument into a PackedScene. Textures are kept uncompressed (no importer at
## run time).
static func _read(path: String) -> PackedScene:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	state.handle_binary_image = GLTFState.HANDLE_BINARY_EMBED_AS_UNCOMPRESSED
	if doc.append_from_file(path, state, 0, path.get_base_dir()) != OK:
		return null
	return _pack(doc, state)


## A binary glTF held in memory (a model ModelShare opened: it never touches the disk) as a PackedScene, or
## null when it can't be read.
static func scene_from_glb(bytes: PackedByteArray) -> PackedScene:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	state.handle_binary_image = GLTFState.HANDLE_BINARY_EMBED_AS_UNCOMPRESSED
	if bytes.is_empty() or doc.append_from_buffer(bytes, "", state) != OK:
		return null
	return _pack(doc, state)


## A fresh Node3D instance of `scene` (wrapped when its root isn't a Node3D), or null.
static func node_of(scene: PackedScene) -> Node3D:
	return _as_node3d(scene.instantiate()) if scene != null else null


static func _pack(doc: GLTFDocument, state: GLTFState) -> PackedScene:
	var root := doc.generate_scene(state)
	if root == null:
		return null
	_own(root, root)
	var ps := PackedScene.new()
	var err := ps.pack(root)
	root.free()
	return ps if err == OK else null


static func _own(node: Node, owner: Node) -> void:
	for c in node.get_children():
		c.owner = owner
		_own(c, owner)


static func _as_node3d(n: Node) -> Node3D:
	if n == null:
		return null
	if n is Node3D:
		return n as Node3D
	var wrap := Node3D.new()
	wrap.name = n.name
	wrap.add_child(n)
	return wrap


static func _slash(dir: String) -> String:
	return dir if dir.ends_with("/") else dir + "/"
