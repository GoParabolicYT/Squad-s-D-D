class_name AssetHost
extends RefCounted
## The DM's side of asset transfer (core/net/assets): sends a player the files their own view of the table
## points at, in chunks over the same reliable channel as everything else, throttled so chat and moves
## never wait behind a map.
##
##   host.assets = AssetHost.new(host, AssetStore.for_table())   # NetService does this when hosting
##   host.tick() calls tick(); HostSession hands it every "asset" message from someone let in.
##
## A player asks for a hash ("want", with how much of it they already have, so a dropped transfer resumes
## where it stopped). The host checks the hash is referenced by that player's projected state (the spoiler
## firewall's view, core/net/visibility.gd): a hidden map, an unrevealed handout or a file nothing uses is
## refused, with the same answer as a file that doesn't exist, so a player can't even learn it's there.
## Messages, both ways: Envelope kind "asset", body {"op": ...}
##   player -> DM: want {hash, have}, cancel {hash}
##   DM -> player: queued {hash}, begin {hash, size, kind, name, from}, chunk {hash, at, data (base64)},
##                 end {hash}, refused {hash, code, message}

## A whole file went out to someone.
signal sent(client_id: String, sha: String)

## What it needs of the HostSession (not the session itself, so the two don't keep each other alive).
var transport: Transport
var table: StateStore
var lobby: TableLobby
var visibility: Visibility
var files: AssetStore
var settings: Dictionary = {}
var clock: Callable = func() -> int: return Time.get_ticks_msec()
## Bytes sent, per client id, this session (the per-session limit) and in all.
var sent_to: Dictionary[String, int] = {}
var bytes_sent := 0
var refusals := 0

var _jobs: Dictionary[int, Array] = {}        # peer -> [{hash, client_id, at, size, desc, started, seq}]
var _allowance: Dictionary[int, float] = {}   # peer -> bytes they may be sent right now
var _total_allowance := 0.0
var _last_tick := -1
var _refs: Dictionary[String, Dictionary] = {}  # client id -> {"seq", "hashes"}
var _not_found: Dictionary[String, int] = {}     # hash -> table seq when no file of the DM's matched it


func _init(session: HostSession, asset_files: AssetStore, settings_override: Dictionary = {}) -> void:
	transport = session.transport
	table = session.store
	lobby = session.lobby
	visibility = session.visibility
	files = asset_files
	settings = settings_override if not settings_override.is_empty() else AssetRef.data()
	transport.peer_disconnected.connect(_on_peer_gone)


## One "asset" message from `client_id` (already let in: HostSession checks that first).
func on_message(peer: int, client_id: String, body: Dictionary) -> void:
	var sha := str(body.get("hash", ""))
	match str(body.get("op", "")):
		"want":
			_want(peer, client_id, sha, int(body.get("have", 0)))
		"cancel":
			var list: Array = _jobs.get(peer, [])
			for i in range(list.size() - 1, -1, -1):
				if String((list[i] as Dictionary)["hash"]) == sha:
					list.remove_at(i)


## Sends what the throttle allows. Call about once a frame (HostSession.tick does).
func tick() -> void:
	var now := int(clock.call())
	var t := _transfer()
	var chunk := int(t.get("chunk_bytes", 65536))
	var burst := float(maxi(int(t.get("burst_bytes", 262144)), chunk))
	if _last_tick < 0:
		_total_allowance = burst * 4.0
	var elapsed := 0.0 if _last_tick < 0 else float(maxi(now - _last_tick, 0)) / 1000.0
	_last_tick = now
	_total_allowance = minf(burst * 4.0, _total_allowance + elapsed * float(t.get("total_bytes_per_s", 4194304)))
	for peer: int in _jobs.keys():
		var list: Array = _jobs[peer]
		if list.is_empty():
			_jobs.erase(peer)
			_allowance.erase(peer)
			continue
		var allowance := minf(burst, float(_allowance.get(peer, burst)) + elapsed * float(t.get("peer_bytes_per_s", 1048576)))
		while not list.is_empty() and allowance >= 1.0 and _total_allowance >= 1.0:
			var job: Dictionary = list[0]
			if not bool(job["started"]):
				if not _may_have(String(job["client_id"]), String(job["hash"])):
					_refuse(peer, String(job["hash"]), &"unavailable")
					list.pop_front()
					continue
				job["started"] = true
				_send(peer, {"op": "begin", "hash": job["hash"], "size": job["size"], "kind": job["desc"]["kind"],
					"name": job["desc"]["name"], "from": job["at"]})
			elif int(job["seq"]) != table.last_seq and not _may_have(String(job["client_id"]), String(job["hash"])):
				_refuse(peer, String(job["hash"]), &"unavailable")  # hidden again mid-transfer: stop
				list.pop_front()
				continue
			job["seq"] = table.last_seq
			var at := int(job["at"])
			var size := int(job["size"])
			if at >= size:
				_send(peer, {"op": "end", "hash": job["hash"]})
				list.pop_front()
				sent.emit(String(job["client_id"]), String(job["hash"]))
				continue
			var bytes := files.read(String(job["hash"]), at, mini(chunk, size - at))
			if bytes.is_empty():
				_refuse(peer, String(job["hash"]), &"unavailable")
				list.pop_front()
				continue
			_send(peer, {"op": "chunk", "hash": job["hash"], "at": at, "data": Marshalls.raw_to_base64(bytes)})
			job["at"] = at + bytes.size()
			allowance -= bytes.size()
			_total_allowance -= bytes.size()
			bytes_sent += bytes.size()
			var cid := String(job["client_id"])
			sent_to[cid] = int(sent_to.get(cid, 0)) + bytes.size()
		_allowance[peer] = allowance


## Is anything waiting to go out?
func busy() -> bool:
	for peer in _jobs:
		if not (_jobs[peer] as Array).is_empty():
			return true
	return false


## The hashes `client_id` may be sent: those in their projected state (everything, for the DM).
func shared_with(client_id: String) -> Dictionary[String, bool]:
	var seq := table.last_seq
	var cached: Dictionary = _refs.get(client_id, {})
	if not cached.is_empty() and int(cached["seq"]) == seq:
		return cached["hashes"]
	var p := lobby.person(client_id)
	var skip: Array = settings.get("skip_roots", ["chat", "presence"])
	var hashes: Dictionary[String, bool] = {}
	if not p.is_empty():
		if TableLobby.is_dm_role(p["role"]):
			hashes = AssetRef.find_all(table.state, skip)
		else:
			var v := visibility.viewer(table.state, str(p.get("actor", "")), str(p.get("role", "")))
			hashes = AssetRef.find_all(visibility.project_state(table.state, v), skip)
	_refs[client_id] = {"seq": seq, "hashes": hashes}
	return hashes


# ------------------------------------------------------------------------------------------------ inside

func _want(peer: int, client_id: String, sha: String, have: int) -> void:
	if not AssetRef.is_hash(sha) or not _may_have(client_id, sha):
		_refuse(peer, sha, &"unavailable")
		return
	var desc := files.descriptor(sha)
	var size := int(desc["size"])
	var limits: Dictionary = settings.get("limits", {})
	if int(sent_to.get(client_id, 0)) + size - clampi(have, 0, size) > int(limits.get("max_session_bytes", 512 << 20)):
		_refuse(peer, sha, &"session_limit")
		return
	var list: Array = _jobs.get_or_add(peer, [])
	for job: Dictionary in list:
		if String(job["hash"]) == sha:
			# Asked again (a gap, or a stall): start over from what they have, with a fresh "begin".
			job["at"] = clampi(have, 0, size)
			job["started"] = false
			_send(peer, {"op": "queued", "hash": sha})
			return
	if list.size() >= int(limits.get("max_queue", 64)):
		_refuse(peer, sha, &"queue_full")
		return
	list.append({"hash": sha, "client_id": client_id, "at": clampi(have, 0, size), "size": size, "desc": desc,
		"started": false, "seq": table.last_seq})
	_send(peer, {"op": "queued", "hash": sha})


func _may_have(client_id: String, sha: String) -> bool:
	return shared_with(client_id).has(sha) and (files.has(sha) or _adopt(sha))


## A map the table names by "image_hash" next to the DM's own copy ("image": "user://maps/…"): checks that
## copy really has that hash, then keeps it in the asset store. Only user:// files, only shareable kinds.
func _adopt(sha: String) -> bool:
	if int(_not_found.get(sha, -1)) == table.last_seq:
		return false
	var candidates: PackedStringArray = AssetRef.find_sources(table.state).get(sha, PackedStringArray())
	for path: String in candidates:
		if FileAccess.file_exists(path) and AssetStore.sha256_file(path) == sha and files.import_file(path).ok:
			_not_found.erase(sha)
			return true
	_not_found[sha] = table.last_seq
	return false


## The same answer whether the file is hidden, unused or missing: a player can't probe for it.
func _refuse(peer: int, sha: String, code: StringName) -> void:
	refusals += 1
	var key := "unavailable" if code == &"unavailable" else String(code)
	_send(peer, {"op": "refused", "hash": sha if AssetRef.is_hash(sha) else "", "code": key, "message": AssetRef.say(key, {}, settings)})


func _send(peer: int, body: Dictionary) -> void:
	transport.send_on(peer, Envelope.encode(&"asset", body), CHANNEL_ASSETS)  # never ahead of the table's own messages


## Table assets travel on their own ENet channel (EnetTransport.CHANNELS is 2), so a model never holds up a move.
const CHANNEL_ASSETS := 1


func _on_peer_gone(peer: int) -> void:
	_jobs.erase(peer)
	_allowance.erase(peer)


func _transfer() -> Dictionary:
	return settings.get("transfer", {})
