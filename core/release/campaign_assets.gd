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
##
## Reading a model costs 0.2-1.2 s (decoding its 2K images), so a table can ask early and never wait on the
## main thread (perf ticket PERF-013):
##   CampaignAssets.request(rel)        # starts reading on a worker thread (nothing to do when imported/read)
##   CampaignAssets.is_ready(rel)       # true once load_glb(rel) answers without reading
##   CampaignAssets.load_glb(rel)       # as before; waits for a read still running
## and for a model held in memory (ModelShare): scene_from_glb_async(id, bytes), scene_async_ready(id),
## scene_async_take(id). Every image gets mipmaps as it is decoded (a release build cannot VRAM-compress at run
## time, but without mipmaps the textures shimmer at table distance and miss the GPU's texture cache).

const MODEL_EXTS := ["glb", "gltf"]

static var _cache: Dictionary = {}  # source path -> {"stamp": int, "scene": PackedScene}
static var _jobs: Dictionary = {}  # source path -> {"task": int, "stamp": int, "out": Array} while a worker reads it
static var _byte_jobs: Dictionary = {}  # caller's id -> {"task": int, "out": Array}
static var _mipmaps: MipmapImages = null


## Decodes a model's images itself so it can add mipmaps before GLTFDocument makes the textures (its own run-time
## path makes them without). Registered once; only reads that set FLAG on their GLTFState use it, so any other
## GLTFDocument use is untouched.
class MipmapImages extends GLTFDocumentExtension:
	const FLAG := &"lantern_mipmaps"

	func _import_preflight(state: GLTFState, _extensions: PackedStringArray) -> Error:
		var on: Variant = state.get_additional_data(FLAG)
		return OK if on is bool and on else ERR_SKIP

	func _parse_image_data(_state: GLTFState, data: PackedByteArray, mime_type: String, ret_image: Image) -> Error:
		var mime := mime_type if not mime_type.is_empty() else sniff(data)
		var err := ERR_SKIP
		match mime:
			"image/png":
				err = ret_image.load_png_from_buffer(data)
			"image/jpeg":
				err = ret_image.load_jpg_from_buffer(data)
			"image/webp":
				err = ret_image.load_webp_from_buffer(data)
		if err != OK or ret_image.is_empty():
			return ERR_SKIP  # GLTFDocument decodes it the usual way
		if not ret_image.is_compressed() and not ret_image.has_mipmaps():
			ret_image.generate_mipmaps()
		return OK

	static func sniff(data: PackedByteArray) -> String:
		if data.size() >= 4 and data[0] == 0x89 and data[1] == 0x50 and data[2] == 0x4E and data[3] == 0x47:
			return "image/png"
		if data.size() >= 3 and data[0] == 0xFF and data[1] == 0xD8 and data[2] == 0xFF:
			return "image/jpeg"
		if data.size() >= 12 and data.slice(0, 4).get_string_from_ascii() == "RIFF" and data.slice(8, 12).get_string_from_ascii() == "WEBP":
			return "image/webp"
		return ""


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
	if _jobs.has(src):
		_finish(src)  # a worker is reading it (request()): wait for that read instead of starting another
	var hit: Dictionary = _cache.get(src, {})
	if hit.is_empty() or int(hit["stamp"]) != stamp:
		var scene := _read(src)
		if scene == null:
			return null
		hit = {"stamp": stamp, "scene": scene}
		_cache[src] = hit
	return _as_node3d((hit["scene"] as PackedScene).instantiate())


## Starts reading the campaign model `rel` on a worker thread, so load_glb(rel) later returns at once. Does
## nothing when this PC doesn't have it, has it imported (the resource loader's job), or has read it already.
static func request(rel: String) -> void:
	request_from(rel, CampaignFiles.user_dir(), CampaignFiles.dev_dir())


## request() with the two folders given (tests use temporary ones).
static func request_from(rel: String, user_folder: String, dev_folder: String) -> void:
	var src := _source(rel, user_folder, dev_folder)
	if src.is_empty() or (src.begins_with(CampaignFiles.DEV_ROOT) and ResourceLoader.exists(src)):
		return
	var stamp := FileAccess.get_modified_time(src)
	var hit: Dictionary = _cache.get(src, {})
	if not hit.is_empty() and int(hit["stamp"]) == stamp:
		return
	var job: Dictionary = _jobs.get(src, {})
	if not job.is_empty():
		if int(job["stamp"]) == stamp:
			return
		_finish(src)
	_ensure_mipmaps()  # registered here, on the caller's thread, before any worker reads
	var out: Array = []
	var task := WorkerThreadPool.add_task(func() -> void: out.append(_read_root(src)), false, "Lantern: campaign model")
	_jobs[src] = {"task": task, "stamp": stamp, "out": out}


## Can load_glb(rel) answer without reading on this thread: read already, imported, missing, or a worker done?
static func is_ready(rel: String) -> bool:
	return is_ready_from(rel, CampaignFiles.user_dir(), CampaignFiles.dev_dir())


## is_ready() with the two folders given (tests).
static func is_ready_from(rel: String, user_folder: String, dev_folder: String) -> bool:
	var src := _source(rel, user_folder, dev_folder)
	if not _jobs.has(src):
		return true
	if not WorkerThreadPool.is_task_completed(int((_jobs[src] as Dictionary)["task"])):
		return false
	_finish(src)
	return true


## Reads a binary glTF held in memory (scene_from_glb) on a worker thread; `id` names the job (e.g. the sealed
## file's hash). Collect it with scene_async_take(id) once scene_async_ready(id).
static func scene_from_glb_async(id: String, bytes: PackedByteArray) -> void:
	if id.is_empty() or _byte_jobs.has(id):
		return
	_ensure_mipmaps()
	var out: Array = []
	var task := WorkerThreadPool.add_task(func() -> void: out.append(_root_from_glb(bytes)), false, "Lantern: shared model")
	_byte_jobs[id] = {"task": task, "out": out}


## Is the read started with scene_from_glb_async(id) finished (true too when there is no such job)?
static func scene_async_ready(id: String) -> bool:
	return not _byte_jobs.has(id) or WorkerThreadPool.is_task_completed(int((_byte_jobs[id] as Dictionary)["task"]))


## The PackedScene read by scene_from_glb_async(id) (waits if it is still running), or null when it failed or
## there was no such job. The job is forgotten: keep the scene.
static func scene_async_take(id: String) -> PackedScene:
	if not _byte_jobs.has(id):
		return null
	var job: Dictionary = _byte_jobs[id]
	_byte_jobs.erase(id)
	WorkerThreadPool.wait_for_task_completion(int(job["task"]))
	var out: Array = job["out"]
	return _pack_root(out[0] as Node) if not out.is_empty() else null


## How many models are kept read (for tests and diagnostics).
static func cached() -> int:
	return _cache.size()


## Forgets every model read so far (a new DM pack was loaded; tests). Reads still running are waited for first.
static func clear_cache() -> void:
	for job: Dictionary in _jobs.values() + _byte_jobs.values():
		WorkerThreadPool.wait_for_task_completion(int(job["task"]))
		var out: Array = job["out"]
		if not out.is_empty() and out[0] != null:
			(out[0] as Node).free()
	_jobs.clear()
	_byte_jobs.clear()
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
## run time; a release build has no texture compressor either) but get mipmaps (MipmapImages).
static func _read(path: String) -> PackedScene:
	return _pack_root(_read_root(path))


## A binary glTF held in memory (a model ModelShare opened: it never touches the disk) as a PackedScene, or
## null when it can't be read.
static func scene_from_glb(bytes: PackedByteArray) -> PackedScene:
	return _pack_root(_root_from_glb(bytes))


## The model's node tree, built outside the scene tree: the part that runs on a worker thread (decoding the
## images is most of the cost). It never waits on the main thread, so the main thread may wait on it.
static func _read_root(path: String) -> Node:
	_ensure_mipmaps()
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	state.handle_binary_image = GLTFState.HANDLE_BINARY_EMBED_AS_UNCOMPRESSED
	state.set_additional_data(MipmapImages.FLAG, true)
	if doc.append_from_file(path, state, 0, path.get_base_dir()) != OK:
		return null
	return _root_of(doc, state)


static func _root_from_glb(bytes: PackedByteArray) -> Node:
	_ensure_mipmaps()
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	state.handle_binary_image = GLTFState.HANDLE_BINARY_EMBED_AS_UNCOMPRESSED
	state.set_additional_data(MipmapImages.FLAG, true)
	if bytes.is_empty() or doc.append_from_buffer(bytes, "", state) != OK:
		return null
	return _root_of(doc, state)


## Registers MipmapImages once. The first call comes from the main thread (request() and the synchronous
## readers call it before any worker starts), so the engine's extension list never changes under a worker.
static func _ensure_mipmaps() -> void:
	if _mipmaps == null:
		_mipmaps = MipmapImages.new()
		GLTFDocument.register_gltf_document_extension(_mipmaps)


## Moves a worker's finished read of `src` into the cache (waiting for it if it still runs).
static func _finish(src: String) -> void:
	var job: Dictionary = _jobs.get(src, {})
	_jobs.erase(src)
	if job.is_empty():
		return
	WorkerThreadPool.wait_for_task_completion(int(job["task"]))
	var out: Array = job["out"]
	var scene: PackedScene = _pack_root(out[0] as Node) if not out.is_empty() else null
	if scene != null:
		_cache[src] = {"stamp": int(job["stamp"]), "scene": scene}


## A fresh Node3D instance of `scene` (wrapped when its root isn't a Node3D), or null.
static func node_of(scene: PackedScene) -> Node3D:
	return _as_node3d(scene.instantiate()) if scene != null else null


static func _root_of(doc: GLTFDocument, state: GLTFState) -> Node:
	var root := doc.generate_scene(state)
	if root != null:
		_own(root, root)
	return root


## Packs a built tree and frees it. Main thread only: packing reads the meshes back from the RenderingServer,
## which from a worker would wait for the main thread (a deadlock when the main thread waits for that worker).
static func _pack_root(root: Node) -> PackedScene:
	if root == null:
		return null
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
