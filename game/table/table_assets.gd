class_name TableAssets
extends RefCounted
## The table's side of content-addressed assets: map images are referenced by the sha256 of their bytes
## ("image_hash" on a map), and the net layer moves them between PCs (chunked, cached, only to players who
## can see them). This adapter keeps the table independent of that API's exact shape. The source needs:
##     request(hash)      start fetching (or do nothing if it's cached)
##     path_for(hash)     a local path once the asset is here, else ""
##     ready(hash)        a signal when it has arrived (asset_ready(hash) also works)
## and optionally a progress(hash, fraction) signal or a progress(hash) -> float method for "Loading map… N%".
## With no source (an offline table, or before the net API lands) fetch() says so and the DM's local path
## is used where it exists.

signal progressed(asset_hash: String, fraction: float)
signal arrived(asset_hash: String, path: String)

var source: Object = null
var _asked: Dictionary = {}   # hash -> last known fraction


## The sha256 of a file as lower-case hex ("" when it can't be read): the id a map image is shared by.
static func hash_file(path: String) -> String:
	if path.is_empty() or not FileAccess.file_exists(path):
		return ""
	return FileAccess.get_sha256(path)


static func is_hash(text: String) -> bool:
	return TableModule.is_sha256(text)


func set_source(src: Object) -> void:
	if source == src:
		return
	if source != null and is_instance_valid(source):
		for sig: String in ["ready", "asset_ready"]:
			if source.has_signal(sig) and source.is_connected(sig, _on_ready):
				source.disconnect(sig, _on_ready)
		if source.has_signal("progress") and source.is_connected("progress", _on_progress):
			source.disconnect("progress", _on_progress)
	source = src
	if source == null:
		return
	for sig: String in ["asset_ready", "ready"]:
		if _signal_args(sig) >= 1:
			source.connect(sig, _on_ready)
			break
	if _signal_args("progress") >= 2:
		source.connect("progress", _on_progress)


func has_source() -> bool:
	return source != null and is_instance_valid(source) and source.has_method("request")


## A local path for the asset if it's on this PC ("" if not).
func path_for(asset_hash: String) -> String:
	if source == null or not is_instance_valid(source) or not source.has_method("path_for"):
		return ""
	var p: Variant = source.call("path_for", asset_hash)
	if p is String and not (p as String).is_empty() and (FileAccess.file_exists(p) or ResourceLoader.exists(p)):
		return p
	return ""


## Asks for the asset once. False when there's nothing to ask (no source).
func fetch(asset_hash: String) -> bool:
	if not has_source():
		return false
	if not _asked.has(asset_hash):
		_asked[asset_hash] = 0.0
		source.call("request", asset_hash)
	return true


func is_waiting(asset_hash: String) -> bool:
	return _asked.has(asset_hash)


## How much has arrived, 0..1.
func fraction(asset_hash: String) -> float:
	if source != null and is_instance_valid(source) and source.has_method("progress"):
		var f: Variant = source.call("progress", asset_hash)
		if f is float or f is int:
			_asked[asset_hash] = clampf(float(f), 0.0, 1.0)
	return float(_asked.get(asset_hash, 0.0))


func _signal_args(sig: String) -> int:
	if source == null or not source.has_signal(sig):
		return -1
	for s: Dictionary in source.get_signal_list():
		if String(s.get("name", "")) == sig:
			return (s.get("args", []) as Array).size()
	return -1


func _on_ready(asset_hash: Variant, _extra: Variant = null) -> void:
	var h := String(asset_hash)
	_asked.erase(h)
	arrived.emit(h, path_for(h))


func _on_progress(asset_hash: Variant, f: Variant, _extra: Variant = null) -> void:
	var h := String(asset_hash)
	_asked[h] = clampf(float(f), 0.0, 1.0)
	progressed.emit(h, float(_asked[h]))
