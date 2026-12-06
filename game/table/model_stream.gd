class_name ModelStream
extends RefCounted
## Loads the table's heavy files (hero and monster models, animation clips) on background threads, so
## building a table never freezes the screen, or the network, for seconds (QA perf: a 9-10 s frame while
## TokenView loaded every GLB in turn). Ask early with request(); ready() says when there is nothing left
## to wait for; fetch() hands the file over. Loaded files are kept until clear() (the table closing), so the
## next token with the same model, or the next map, gets them at once.
##
##   ModelStream.request(path)          # starts a threaded load (sub-threads on), or does nothing if known
##   ModelStream.ready(path)            # loaded, or failed for good: true; still loading: false
##   ModelStream.fetch(path)            # the resource (waits for it if it isn't ready yet), or null

static var _asked: Dictionary = {}    # path -> true while its threaded load runs
static var _kept: Dictionary = {}     # path -> Resource
static var _failed: Dictionary = {}   # path -> true


static func request(path: String) -> void:
	if path.is_empty() or _kept.has(path) or _asked.has(path) or _failed.has(path):
		return
	if ResourceLoader.has_cached(path):
		_kept[path] = ResourceLoader.get_cached_ref(path)
		return
	if not ResourceLoader.exists(path):
		_failed[path] = true
		return
	# No sub-threads: with them 4.7.2 leaks a load token per sub-resource (PERF-018, the exit leak).
	if ResourceLoader.load_threaded_request(path, "", false) == OK:
		_asked[path] = true
	else:
		_failed[path] = true


## Nothing left to wait for: loaded, or it can't be (missing, broken). Asks for it when it wasn't asked yet.
static func ready(path: String) -> bool:
	if path.is_empty() or _kept.has(path) or _failed.has(path):
		return true
	if not _asked.has(path):
		request(path)
		if not _asked.has(path):
			return true
	if ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		return false
	_finish(path)
	return true


## The loaded file, or null when it can't load. Waits for a load still running (only when asked to build
## something at once: a test, a static scene).
static func fetch(path: String) -> Resource:
	if path.is_empty() or _failed.has(path):
		return null
	if _kept.has(path):
		return _kept[path]
	if _asked.has(path):
		_finish(path)
		return _kept.get(path, null)
	var r: Resource = load(path) if ResourceLoader.exists(path) else null
	if r == null:
		_failed[path] = true
	else:
		_kept[path] = r
	return r


## Files still loading.
static func pending() -> int:
	return _asked.size()


## Lets the kept files go (the table closed). Loads still running finish into Godot's own cache.
static func clear() -> void:
	for path: String in _asked.keys():
		_finish(path)
	_kept.clear()
	_failed.clear()


static func _finish(path: String) -> void:
	_asked.erase(path)
	var r := ResourceLoader.load_threaded_get(path)
	if r == null:
		_failed[path] = true
	else:
		_kept[path] = r
