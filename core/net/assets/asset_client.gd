class_name AssetClient
extends RefCounted
## A seat's side of asset transfer (core/net/assets): fetches the files the table points at from the DM's
## PC, keeps them in a cache by hash (user://cache/assets/), and says when each is ready.
##
##   Net.assets.resolve(map["image"])   # a path to load now ("" while "asset://…" is still on its way)
##   Net.assets.ready.connect(func(sha: String) -> void: ...)   # then build the board and fade it in
##   Net.assets.status_text(sha, "map") # "Loading map… 43%" for the board meanwhile
##   Net.assets.request(sha); Net.assets.path_for(sha); Net.assets.progress(sha)
##
## Everything the seat's replica points at ("asset://<sha256>" anywhere outside chat) is fetched by itself;
## the replica only holds what this person may see, so that's exactly what the host agrees to send. A
## transfer that stops (a dropped connection, a stall) asks again with how much is already here and carries
## on from there, even in a new session. A file is kept only if its size and sha256 match: anything else
## is thrown away and fetched again (up to max_tries). The DM's own seat reads the DM's files directly
## (`local`), so nothing crosses the loopback.

signal ready(sha: String)
signal progressed(sha: String, fraction: float)
signal failed(sha: String, message: String)

var cache: AssetStore
## The DM's own asset store, when this PC is the host.
var local: AssetStore = null
var seat: ClientSession = null
var settings: Dictionary = {}
var clock: Callable = func() -> int: return Time.get_ticks_msec()
## Fetch whatever the replica points at (off: only what request() asks for).
var auto := true
var bytes_received := 0
## Files thrown away because they didn't match their hash.
var mismatches := 0

var _jobs: Dictionary[String, Dictionary] = {}  # hash -> see _new_job()
var _dirty := true
var _last_scan := -1
var _last_refs: Dictionary[String, bool] = {}


func _init(files: AssetStore, local_files: AssetStore = null, settings_override: Dictionary = {}) -> void:
	cache = files
	local = local_files
	settings = settings_override if not settings_override.is_empty() else AssetRef.data()


## Follows `s`: the first seat, or a new one after a reconnect (unfinished files carry on).
func bind(s: ClientSession) -> void:
	if seat != null:
		if seat.asset_message.is_connected(_on_message):
			seat.asset_message.disconnect(_on_message)
		if seat.store.changed.is_connected(_on_changed):
			seat.store.changed.disconnect(_on_changed)
		if seat.joined.is_connected(_on_joined):
			seat.joined.disconnect(_on_joined)
	seat = s
	if seat == null:
		return
	seat.asset_message.connect(_on_message)
	seat.store.changed.connect(_on_changed)
	seat.joined.connect(_on_joined)
	_on_joined("", &"")


# ------------------------------------------------------------------------------------------------ asking

func has(sha: String) -> bool:
	return not path_for(sha).is_empty()


## The file on this PC, or "" while it isn't here.
func path_for(sha: String) -> String:
	if local != null:
		var mine := local.path_for(sha)
		if not mine.is_empty():
			return mine
	return cache.path_for(sha)


## A path for what the state holds: "asset://…" becomes the cached file ("" until it arrives, and it's
## asked for); anything else (res://, user://) comes back as it is.
func resolve(path_or_uri: String) -> String:
	var sha := AssetRef.hash_of(path_or_uri)
	if sha.is_empty():
		return path_or_uri
	var path := path_for(sha)
	if path.is_empty():
		request(sha)
	return path


## Asks the DM's PC for `sha` (again, if it failed before). True if it's here already.
func request(sha: String) -> bool:
	if not AssetRef.is_hash(sha):
		return false
	if has(sha):
		return true
	var job: Dictionary = _jobs.get(sha, {})
	if job.is_empty() or String(job["state"]) == "failed":
		_jobs[sha] = _new_job(true)
	else:
		job["asked"] = true
	return false


## 0..1 while on its way, 1 when here, -1 when nobody asked for it.
func progress(sha: String) -> float:
	if has(sha):
		return 1.0
	var job: Dictionary = _jobs.get(sha, {})
	if job.is_empty():
		return -1.0
	var size := int((job["desc"] as Dictionary).get("size", 0))
	return clampf(float(cache.part_size(sha)) / float(size), 0.0, 1.0) if size > 0 else 0.0


## What the board shows meanwhile: "Loading map… 43%", "Waiting for map…", why it failed, or "" when here.
func status_text(sha: String, what: String = "map") -> String:
	if has(sha):
		return ""
	var job: Dictionary = _jobs.get(sha, {})
	if not job.is_empty() and String(job["state"]) == "failed":
		return String(job["message"])
	if not job.is_empty() and String(job["state"]) == "receiving":
		return AssetRef.say("loading", {"what": what, "percent": floori(progress(sha) * 100.0)}, settings)
	return AssetRef.say("waiting", {"what": what}, settings)


func is_failed(sha: String) -> bool:
	return String((_jobs.get(sha, {}) as Dictionary).get("state", "")) == "failed"


## Hashes still on their way.
func pending() -> PackedStringArray:
	var out := PackedStringArray()
	for sha: String in _jobs:
		if String(_jobs[sha]["state"]) != "failed":
			out.append(sha)
	return out


## Call about once a frame (NetService does): finds new references, asks, and asks again after a stall.
func poll() -> void:
	if seat == null or not seat.is_joined() or seat.host_peer == -1:
		return
	var now := int(clock.call())
	var t: Dictionary = settings.get("transfer", {})
	if auto and _dirty and (_last_scan < 0 or now - _last_scan >= int(t.get("scan_every_ms", 250))):
		_scan(now)
	for sha: String in _jobs.keys():
		var job: Dictionary = _jobs[sha]
		match String(job["state"]):
			"wanted":
				if int(job["want_ms"]) < 0:
					_send_want(sha, now)
				elif now - int(job["want_ms"]) >= int(t.get("resend_ms", 1000)):
					if int(job["last_ms"]) > int(job["want_ms"]):
						_send_want(sha, now)  # pieces kept coming since we asked: ask for the rest
					else:
						_stalled(sha, now)  # asked, and no answer
			"queued":
				if now - int(job["last_ms"]) > int(t.get("stall_ms", 10000)):
					_send_want(sha, now)  # still waiting behind other files: just checking in (not a stall)
			"receiving":
				if now - int(job["last_ms"]) > int(t.get("stall_ms", 10000)):
					_stalled(sha, now)


# ------------------------------------------------------------------------------------------------ the host's answers

func _on_message(body: Dictionary) -> void:
	var sha := str(body.get("hash", ""))
	var job: Dictionary = _jobs.get(sha, {})
	if job.is_empty():
		return  # nobody here asked for it
	var now := int(clock.call())
	match str(body.get("op", "")):
		"queued":
			if String(job["state"]) == "wanted":
				job["state"] = "queued"
			job["last_ms"] = now
		"begin":
			_on_begin(sha, job, body, now)
		"chunk":
			_on_chunk(sha, job, body, now)
		"end":
			_on_end(sha, job, now)
		"refused":
			_fail(sha, str(body.get("message", AssetRef.say("unavailable", {}, settings))), str(body.get("code", "unavailable")))


func _on_begin(sha: String, job: Dictionary, body: Dictionary, now: int) -> void:
	var desc := {"hash": sha, "size": int(body.get("size", 0)), "kind": str(body.get("kind", "")),
		"name": AssetRef.clean_name(str(body.get("name", "")), int(_limits().get("max_name", 120)))}
	var size := int(desc["size"])
	var ext := String(desc["name"]).get_extension()
	if AssetRef.kind_for(ext, settings).is_empty() or AssetRef.kind_for(ext, settings) != String(desc["kind"]):
		_cancel(sha)
		_fail(sha, AssetRef.say("bad_kind", {}, settings), "bad_kind")
		return
	if size <= 0 or size > int(_limits().get("max_asset_bytes", 64 << 20)):
		_cancel(sha)
		_fail(sha, AssetRef.say("too_big", {"mb": size >> 20, "max": int(_limits().get("max_asset_bytes", 64 << 20)) >> 20}, settings), "too_big")
		return
	var from := int(body.get("from", 0))
	if from != cache.part_size(sha):
		if from == 0 or cache.part_size(sha) > size:
			cache.drop_part(sha)
		if from != cache.part_size(sha):
			_ask_again(sha, job, now)  # the host's idea of where we are is out of date: say again
			return
	if bytes_received + size - from > int(_limits().get("max_session_bytes", 512 << 20)):
		_cancel(sha)
		_fail(sha, AssetRef.say("session_limit", {}, settings), "session_limit")
		return
	job["desc"] = desc
	job["state"] = "receiving"
	job["last_ms"] = now
	progressed.emit(sha, float(from) / float(size))


## A piece of the file. Taken whenever it's the next one (even while asking again after a gap, so a lost
## "begin" costs nothing); a later piece means one went missing.
func _on_chunk(sha: String, job: Dictionary, body: Dictionary, now: int) -> void:
	var desc: Dictionary = job["desc"]
	if desc.is_empty() or String(job["state"]) == "failed":
		return  # no "begin" yet: we don't know its size
	var at := int(body.get("at", -1))
	var have := cache.part_size(sha)
	if at < have:
		return  # a repeat
	if at > have:
		_ask_again(sha, job, now)  # a gap (only on a lossy line): from where we are
		return
	var bytes := Marshalls.base64_to_raw(str(body.get("data", "")))
	var size := int(desc["size"])
	if bytes.is_empty() or have + bytes.size() > size or not cache.append_part(sha, at, bytes):
		_reject(sha, now)
		return
	bytes_received += bytes.size()
	job["state"] = "receiving"
	job["last_ms"] = now
	job["stalls"] = 0
	progressed.emit(sha, float(have + bytes.size()) / float(size))


func _on_end(sha: String, job: Dictionary, now: int) -> void:
	var desc: Dictionary = job["desc"]
	if desc.is_empty() or String(job["state"]) == "failed":
		return
	if cache.part_size(sha) < int(desc["size"]):
		_ask_again(sha, job, now)  # something went missing on the way: the rest, please
		return
	var done := cache.finish_part(sha, desc)
	if not done.ok:
		_reject(sha, now)
		return
	_jobs.erase(sha)
	ready.emit(sha)


## The file didn't match: throw it away and fetch it again, a few times at most.
func _reject(sha: String, now: int) -> void:
	mismatches += 1
	cache.drop_part(sha)
	var job: Dictionary = _jobs[sha]
	job["tries"] = int(job["tries"]) + 1
	if int(job["tries"]) >= int((settings.get("transfer", {}) as Dictionary).get("max_tries", 5)):
		_cancel(sha)
		_fail(sha, AssetRef.say("gave_up", {}, settings), "gave_up")
		return
	job["state"] = "wanted"
	_send_want(sha, now)


## Nothing heard for a while: ask again, a few times in a row at most (any progress starts the count over).
func _stalled(sha: String, now: int) -> void:
	var job: Dictionary = _jobs[sha]
	job["stalls"] = int(job["stalls"]) + 1
	if int(job["stalls"]) >= int((settings.get("transfer", {}) as Dictionary).get("max_tries", 5)):
		_cancel(sha)
		_fail(sha, AssetRef.say("gave_up", {}, settings), "gave_up")
		return
	job["state"] = "wanted"
	_send_want(sha, now)


## Ask for the rest, but not more than once per resend_ms (a lossy line can open many gaps at once, and the
## host counts messages): until then the job just waits, and poll() asks.
func _ask_again(sha: String, job: Dictionary, now: int) -> void:
	job["state"] = "wanted"
	if int(job["want_ms"]) < 0 or now - int(job["want_ms"]) >= int((settings.get("transfer", {}) as Dictionary).get("resend_ms", 1000)):
		_send_want(sha, now)


func _fail(sha: String, message: String, code: String) -> void:
	var job: Dictionary = _jobs.get_or_add(sha, _new_job(false))
	job["state"] = "failed"
	job["message"] = message
	job["code"] = code
	failed.emit(sha, message)


# ------------------------------------------------------------------------------------------------ inside

func _scan(now: int) -> void:
	_dirty = false
	_last_scan = now
	var refs := AssetRef.find_all(seat.store.state, settings.get("skip_roots", ["chat", "presence"]))
	for sha: String in refs:
		if has(sha):
			continue
		var known: Dictionary = _jobs.get(sha, {})
		if known.is_empty():
			_jobs[sha] = _new_job(false)
		elif String(known["state"]) == "failed" and String(known["code"]) == "unavailable" and not _last_refs.has(sha):
			_jobs[sha] = _new_job(bool(known["asked"]))  # refused before, newly shown (a reveal): ask again
	_last_refs = refs
	# Something no longer shown (the DM hid it again): stop fetching it; what's here is kept for later.
	for sha: String in _jobs.keys():
		var job: Dictionary = _jobs[sha]
		if not refs.has(sha) and not bool(job["asked"]) and String(job["state"]) != "failed":
			_cancel(sha)
			_jobs.erase(sha)


func _send_want(sha: String, now: int) -> void:
	var job: Dictionary = _jobs[sha]
	job["last_ms"] = now
	job["want_ms"] = now
	if seat != null and seat.host_peer != -1:
		seat.transport.send(seat.host_peer, Envelope.encode(&"asset", {"op": "want", "hash": sha, "have": cache.part_size(sha)}))


func _cancel(sha: String) -> void:
	if seat != null and seat.host_peer != -1:
		seat.transport.send(seat.host_peer, Envelope.encode(&"asset", {"op": "cancel", "hash": sha}))


func _on_changed(path: String) -> void:
	if not (settings.get("skip_roots", ["chat", "presence"]) as Array).has(path.get_slice("/", 0)):
		_dirty = true


## (Re)joined: everything unfinished is asked for again, from what's already here.
func _on_joined(_actor: String, _role: StringName) -> void:
	_dirty = true
	_last_scan = -1
	for sha: String in _jobs:
		var job: Dictionary = _jobs[sha]
		if String(job["state"]) != "failed":
			job["state"] = "wanted"
			job["want_ms"] = -1
			job["stalls"] = 0


## state: wanted (to ask, or asked) | queued (the host will send it) | receiving | failed.
## tries: damaged copies so far; stalls: silences in a row; asked: request() wanted it (not just the scan).
static func _new_job(asked: bool) -> Dictionary:
	return {"state": "wanted", "desc": {}, "last_ms": -1, "want_ms": -1, "tries": 0, "stalls": 0, "asked": asked,
		"message": "", "code": ""}


func _limits() -> Dictionary:
	return settings.get("limits", {})
