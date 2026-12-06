class_name CustomAudio
extends RefCounted
## The DM's own sounds: music and effects imported from their PC ("My sounds", CustomSoundsPanel), kept in
## user://custom_audio/<sha256>.<ext> with a library.json, and played for the whole table.
##
## Library (static, the DM's PC):
##   var r := CustomAudio.import_file(picked)   # r.value: {hash, ext, name, type, volume, length}
##   CustomAudio.load_library() / save_library(entries)
## Playing: the panel sends AudioTableModule's audio.custom (DM only). The state names the file by hash
## ("file_hash" beside the DM's copy), so every player's PC fetches it through the asset transfer
## (core/net/assets: chunked, sha256-checked on arrival, cached in user://cache/assets/). Each PC's
## AudioDirector owns one of these (Audio.custom_audio()) and plays what arrives on its own Music / Effects
## bus, so each player's volume settings apply:
##   music   loops in place of the table's music, with the usual crossfade, starting whenever the file is
##           here (late music still starts); "stop" hands the music back to the place (music_auto).
##   effect  plays once on top; one that would start more than LATE_EFFECT_MS late is skipped.
## Large files decode on a worker thread so the table never stalls.

signal played(sha: String, type: String)
signal skipped(sha: String, why: String)

const DIR := AudioTableModule.CUSTOM_DIR
const LIBRARY := "library.json"
const MAX_BYTES := 60 << 20
const MUSIC_OVER_S := 45.0
const LATE_EFFECT_MS := 3000
const THREAD_OVER_BYTES := 4 << 20
const DEFAULT_VOLUME := 0.8
const MAX_CACHED := 12
const BUS_EFFECTS := &"Effects"

## The AudioDirector this plays through (set by Audio.custom_audio()).
var director: Node
## Where this PC's own copies are (the DM's library).
var dir := DIR
## Where files from the DM come from: request(hash), path_for(hash), a ready(hash) signal. null: Net.assets.
var assets: Object = null
var clock: Callable = func() -> int: return Time.get_ticks_msec()
## {"hash", "type", "name"} of the last sound this PC played.
var last_played: Dictionary = {}

var _streams: Dictionary[String, AudioStream] = {}   # path (+ "#loop") -> decoded stream
var _decoding: Dictionary[String, Array] = {}        # path key -> callbacks waiting for a worker
var _waiting: Dictionary[String, Array] = {}         # hash -> [{"loop", "then", "since"}] until it arrives
var _want_key := ""    # the DM's music wanted now: "hash:n"
var _music_key := ""   # the one playing
var _hooked: Object = null
var _offline_n := 0


# ------------------------------------------------------------------------------------------------ library

## Checks a file the DM picked (kind, size, that it really decodes) and copies it into `to_dir` by its
## sha256. Value: a library entry {hash, ext, name, type, volume, length}. Safe on a worker thread.
static func import_file(src: String, to_dir: String = DIR, max_bytes: int = MAX_BYTES) -> Result:
	var file_name := src.get_file()
	var ext := src.get_extension().to_lower()
	if not AudioTableModule.CUSTOM_EXTS.has(ext):
		return Result.fail(&"bad_kind", "%s: Lantern plays OGG, MP3 and WAV files." % file_name)
	var f := FileAccess.open(src, FileAccess.READ)
	if f == null:
		return Result.fail(&"unreadable", "%s: Lantern couldn't read that file." % file_name)
	var size := f.get_length()
	var head := f.get_buffer(16)
	f.close()
	if size > max_bytes:
		return Result.fail(&"too_big", "%s is too big (%d MB). The most is %d MB." % [file_name, ceili(size / 1048576.0), max_bytes >> 20])
	if size <= 0 or not AssetRef.sniff(head, ext):
		return Result.fail(&"broken", "%s isn't a sound Lantern can play." % file_name)
	var stream := load_stream(src, false)
	if stream == null or stream.get_length() <= 0.0:
		return Result.fail(&"broken", "%s isn't a sound Lantern can play." % file_name)
	var sha := FileAccess.get_sha256(src)
	DirAccess.make_dir_recursive_absolute(to_dir)
	var dest := to_dir + sha + "." + ext
	if not FileAccess.file_exists(dest) and DirAccess.copy_absolute(ProjectSettings.globalize_path(src), ProjectSettings.globalize_path(dest)) != OK:
		return Result.fail(&"unwritable", "%s: Lantern couldn't save a copy." % file_name)
	var length := stream.get_length()
	return Result.success({"hash": sha, "ext": ext, "name": file_name.get_basename().left(AudioTableModule.MAX_NAME),
		"type": guess_type(length), "volume": DEFAULT_VOLUME, "length": snappedf(length, 0.1)})


## Long sounds are music (they loop), short ones effects. The DM can change it.
static func guess_type(length_s: float) -> String:
	return "music" if length_s > MUSIC_OVER_S else "effect"


## Decodes an .ogg / .mp3 / .wav file (null when it can't).
static func load_stream(path: String, loop: bool) -> AudioStream:
	match path.get_extension().to_lower():
		"ogg":
			var o := AudioStreamOggVorbis.load_from_file(path)
			if o != null:
				o.loop = loop
			return o
		"mp3":
			var bytes := FileAccess.get_file_as_bytes(path)
			if bytes.is_empty():
				return null
			var m := AudioStreamMP3.new()
			m.data = bytes   # a file that doesn't decode leaves the length at 0
			m.loop = loop
			return m if m.get_length() > 0.0 else null
		"wav":
			var w := AudioStreamWAV.load_from_file(path)
			if w != null and loop:
				w.loop_mode = AudioStreamWAV.LOOP_FORWARD
				w.loop_begin = 0
				w.loop_end = int(w.get_length() * w.mix_rate)
			return w
	return null


static func load_library(from_dir: String = DIR) -> Array:
	var out: Array = []
	if not FileAccess.file_exists(from_dir + LIBRARY):
		return out
	var r := JsonUtil.read_file(from_dir + LIBRARY)
	if not r.ok or not (r.value is Dictionary):
		return out
	for e: Variant in (r.value as Dictionary).get("sounds", []):
		if e is Dictionary and AssetRef.is_hash(String(e.get("hash", ""))) \
				and FileAccess.file_exists(from_dir + String(e["hash"]) + "." + String(e.get("ext", ""))):
			out.append(e)
	return out


static func save_library(entries: Array, to_dir: String = DIR) -> bool:
	DirAccess.make_dir_recursive_absolute(to_dir)
	var f := FileAccess.open(to_dir + LIBRARY, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify({"version": 1, "sounds": entries}, " "))
	f.close()
	return true


## Removes an entry's file (when no other entry uses it). The caller saves the library.
static func delete_file(entry: Dictionary, others: Array, from_dir: String = DIR) -> void:
	var sha := String(entry.get("hash", ""))
	for o: Variant in others:
		if o is Dictionary and o != entry and String((o as Dictionary).get("hash", "")) == sha:
			return
	if AssetRef.is_hash(sha):
		DirAccess.remove_absolute(from_dir + sha + "." + String(entry.get("ext", "")))


## The audio.custom payload that plays an entry ("music" / "effect") or stops the DM's music ("stop").
static func command(entry: Dictionary, type: String) -> Dictionary:
	if type == "stop":
		return {"type": "stop"}
	return {"type": type, "hash": String(entry.get("hash", "")), "ext": String(entry.get("ext", "")),
		"name": String(entry.get("name", "")), "volume": clampf(float(entry.get("volume", DEFAULT_VOLUME)), 0.0, 1.0)}


# ------------------------------------------------------------------------------------------------ sending

## The panel's Play / Stop: at an open table it asks the host (who checks it's the DM), so every PC plays
## it; away from a table it just plays here. False when the table refused.
func send(payload: Dictionary) -> bool:
	var store := _node(^"/root/Store")
	var reg: Variant = store.get("registry") if store != null else null
	if store != null and bool(store.call(&"is_open")) and reg is Object and bool((reg as Object).call(&"has_command", AudioTableModule.CUSTOM)):
		_share_then(payload, func() -> void: store.call(&"request", AudioTableModule.CUSTOM, payload))
		return true
	match String(payload.get("type", "")):
		"stop":
			stop_music()
		"music":
			_offline_n += 1
			var m := payload.duplicate()
			m["n"] = -_offline_n
			want_music(m)
		"effect":
			play_effect(payload)
	return true


## Away from a table: back to the normal music.
func stop_music() -> void:
	_want_key = ""
	if director != null and director.get(&"music_state") == &"custom":
		if bool(director.call(&"is_following")):
			director.call(&"refresh_place")
		else:
			director.call(&"set_music", &"explore")


## On the DM's PC while hosting: puts the file in the table's asset store first (on a worker thread), so
## players' requests are answered straight from it and the DM's own seat never fetches it over loopback.
func _share_then(payload: Dictionary, then: Callable) -> void:
	var sha := String(payload.get("hash", ""))
	var src := dir + sha + "." + String(payload.get("ext", ""))
	var net := _node(^"/root/Net")
	var host: Variant = net.get("host") if net != null else null
	var host_assets: Variant = (host as Object).get("assets") if host is Object else null
	var files: Variant = (host_assets as Object).get("files") if host_assets is Object else null
	if not (files is AssetStore) or not AssetRef.is_hash(sha) or (files as AssetStore).has(sha) or not FileAccess.file_exists(src):
		then.call()
		return
	var dest_dir := (files as AssetStore).dir
	var label := String(payload.get("name", "")) + "." + String(payload.get("ext", ""))
	WorkerThreadPool.add_task(func() -> void:
		AssetStore.new(dest_dir).import_file(src, label)   # its own instance: the host's is main-thread only
		then.call_deferred())


# ------------------------------------------------------------------------------------------------ playing

## The table's custom music (AudioTableModule.custom_music, or a payload): crossfades to it once it's here.
func want_music(m: Dictionary) -> void:
	var sha := _sha(m)
	if not AssetRef.is_hash(sha):
		return
	var key := "%s:%d" % [sha, int(m.get("n", 0))]
	if key == _want_key and (_music_key != key or (director != null and director.get(&"music_state") == &"custom")):
		return  # already playing it, or still fetching it
	_want_key = key
	_with_stream(m, true, func(stream: AudioStream) -> void:
		if not _music_wanted(key) or director == null:
			return
		_music_key = key
		director.call(&"play_stream_music", "custom." + sha.left(12), stream, _db(m))
		_played(m, "music"))


## One of the DM's effects (an audio.custom.played payload): once, on top of everything.
func play_effect(p: Dictionary) -> void:
	if not AssetRef.is_hash(_sha(p)):
		return
	_with_stream(p, false, func(stream: AudioStream) -> void: _effect_now(p, stream))


## This PC's copy of a sound: the DM's library, else what the asset transfer brought ("" while it's not here).
func local_path(sha: String, ext: String) -> String:
	var mine := dir + sha + "." + ext
	if FileAccess.file_exists(mine):
		return mine
	var src := _source()
	if src != null and src.has_method(&"path_for"):
		var p: Variant = src.call(&"path_for", sha)
		if p is String and not (p as String).is_empty() and FileAccess.file_exists(p):
			return p
	return ""


func is_waiting(sha: String) -> bool:
	return _waiting.has(sha)


func _with_stream(d: Dictionary, loop: bool, then: Callable) -> void:
	var sha := _sha(d)
	var path := local_path(sha, String(d.get("ext", "")))
	if not path.is_empty():
		_decode(path, loop, then)
		return
	var src := _source()
	if src == null or not src.has_method(&"request"):
		skipped.emit(sha, "not here")
		return
	_hook(src)
	(_waiting.get_or_add(sha, []) as Array).append({"loop": loop, "then": then, "since": int(clock.call()),
		"ext": String(d.get("ext", ""))})
	src.call(&"request", sha)


func _on_arrived(asset_hash: Variant, _extra: Variant = null) -> void:
	var sha := String(asset_hash)
	if not _waiting.has(sha):
		return
	var waiters: Array = _waiting[sha]
	_waiting.erase(sha)
	var now := int(clock.call())
	for w: Dictionary in waiters:
		if not bool(w["loop"]) and now - int(w["since"]) > LATE_EFFECT_MS:
			skipped.emit(sha, "late")  # an effect long after its moment would only confuse
			continue
		var path := local_path(sha, String(w["ext"]))
		if not path.is_empty():
			_decode(path, bool(w["loop"]), w["then"])


func _decode(path: String, loop: bool, then: Callable) -> void:
	var key := path + ("#loop" if loop else "")
	if _streams.has(key):
		then.call(_streams[key])
		return
	if _decoding.has(key):
		_decoding[key].append(then)
		return
	var f := FileAccess.open(path, FileAccess.READ)
	var size := f.get_length() if f != null else 0
	if f != null:
		f.close()
	_decoding[key] = [then]
	if size < THREAD_OVER_BYTES:
		_decoded(key, load_stream(path, loop))
	else:
		WorkerThreadPool.add_task(func() -> void: _decoded.call_deferred(key, load_stream(path, loop)))


func _decoded(key: String, stream: AudioStream) -> void:
	var waiting: Array = _decoding.get(key, [])
	_decoding.erase(key)
	if stream == null:
		push_warning("Audio: couldn't decode %s" % key)
		return
	if _streams.size() >= MAX_CACHED:
		_streams.clear()
	_streams[key] = stream
	for cb: Callable in waiting:
		cb.call(stream)


func _effect_now(p: Dictionary, stream: AudioStream) -> void:
	if director != null and director.is_inside_tree() and DisplayServer.get_name() != "headless":
		var player := AudioStreamPlayer.new()
		player.name = "sfx_custom"
		player.stream = stream
		player.bus = BUS_EFFECTS
		player.volume_db = _db(p)
		player.finished.connect(player.queue_free)
		director.add_child(player)
		player.play()
	_played(p, "effect")


## Still the music the table wants? (The DM may have stopped it, or picked another, while it travelled.)
func _music_wanted(key: String) -> bool:
	if key != _want_key or director == null:
		return false
	if not bool(director.call(&"is_following")):
		return true
	var m := AudioTableModule.custom_music(director.call(&"_state"))
	return "%s:%d" % [_sha(m), int(m.get("n", 0))] == key


func _played(d: Dictionary, type: String) -> void:
	last_played = {"hash": _sha(d), "type": type, "name": String(d.get("name", ""))}
	played.emit(_sha(d), type)


func _hook(src: Object) -> void:
	if _hooked == src:
		return
	_hooked = src
	for sig: StringName in [&"ready", &"asset_ready"]:
		if src.has_signal(sig):
			if not src.is_connected(sig, _on_arrived):
				src.connect(sig, _on_arrived)
			return


func _source() -> Object:
	if assets != null:
		return assets
	var net := _node(^"/root/Net")
	var a: Variant = net.get("assets") if net != null else null
	return a if a is Object else null


func _node(path: NodePath) -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	return tree.root.get_node_or_null(path) if tree != null else null


static func _sha(d: Dictionary) -> String:
	return String(d.get("hash", d.get("file_hash", "")))


static func _db(d: Dictionary) -> float:
	return linear_to_db(maxf(clampf(float(d.get("volume", DEFAULT_VOLUME)), 0.0, 1.0), 0.001))
