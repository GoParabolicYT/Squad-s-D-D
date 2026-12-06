class_name Journal
extends RefCounted
## Phase 2.3: the write-ahead journal. Every accepted action is appended here, and flushed, before it
## changes the state or reaches anyone at the table. It is the autosave: nothing is ever unsaved.
##
## Files: `journal/00000001.jsonl`, `journal/00002001.jsonl`, ... (named by their first action's number).
## Line 1 of a segment is a header: {"kind": "lantern.journal", "schema_version", "branch", "first_seq"}.
## Every other line is one event (schema: core/save/schemas/journal_line.schema.json):
##   {"e": <event>, "end": true, "hash": "<sha256>", "prev": "<hash of the line before>", "seq": 42}
## `hash` covers everything else on the line as canonical JSON (sorted keys). `end` marks the last event
## of one command: a command's events are confirmed together, so a crash can never leave half a command.
##
## scan() re-checks the chain and reports the first damaged line exactly (file, line, byte, action);
## quarantine_from() moves everything from there on into `journal/damaged/` (kept, never deleted) so new
## actions continue a valid chain.

const SCHEMA := 1
const KIND := "lantern.journal"
const EXT := ".jsonl"
const DAMAGED_DIR := "damaged/"
const NEWLINE := 10
const OPEN_BRACE := 123
const CLOSE_BRACE := 125

var dir: String
var branch: String
var events_per_segment: int
var schema_version := SCHEMA  # what new segments are written as
var last_seq := 0
var last_hash := HashChain.GENESIS

var _file: FileAccess = null
var _seg_first := 0
var _seg_count := 0
var _broken := ""  # a write failed and couldn't be taken back: refuse more until the campaign is reopened


func _init(journal_dir: String, branch_id: String = "main", per_segment: int = 2000) -> void:
	dir = journal_dir if journal_dir.ends_with("/") else journal_dir + "/"
	branch = branch_id
	events_per_segment = maxi(1, per_segment)


static func segment_name(first_seq: int) -> String:
	return "%08d%s" % [first_seq, EXT]


## The segment files, oldest first: [{"first": int, "path": String}].
func segments() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not DirAccess.dir_exists_absolute(dir):
		return out
	for f: String in DirAccess.get_files_at(dir):
		if f.ends_with(EXT) and f.get_basename().is_valid_int():
			out.append({"first": f.get_basename().to_int(), "path": dir + f})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["first"]) < int(b["first"]))
	return out


## One journal line for event `seq`, chained to `prev`: {"text", "hash"}.
static func make_line(seq: int, prev: String, event: Dictionary, batch_end: bool) -> Dictionary:
	var body := {"seq": seq, "prev": prev, "e": event}
	if batch_end:
		body["end"] = true
	var h := HashChain.sha256_text(JsonUtil.stringify(body))
	body["hash"] = h
	return {"text": JsonUtil.stringify(body), "hash": h}


# ------------------------------------------------------------------------------------------------ writing

## Continues the journal after action `seq` whose hash is `chain_hash` (both from a scan).
func open_append(seq: int, chain_hash: String) -> Result:
	close()
	_broken = ""
	last_seq = seq
	last_hash = chain_hash
	var mk := DirAccess.make_dir_recursive_absolute(dir)
	if mk != OK:
		return Result.fail(&"no_folder", "Couldn't create the campaign's journal folder (%s)." % error_string(mk))
	var segs := segments()
	if segs.is_empty():
		return _start_segment(seq + 1)
	var newest: Dictionary = segs.back()
	var path := String(newest["path"])
	var first := int(newest["first"])
	var bytes := FileAccess.get_file_as_bytes(path)
	var lines := bytes.count(NEWLINE)
	# Only append to the newest segment when it ends exactly at `seq` with a complete line, in today's save
	# format. Otherwise (cut back by recovery, ahead of a snapshot after damage, or written by an older
	# Lantern) start a fresh one.
	var header_end := bytes.find(NEWLINE)
	var same_format := header_end > 0 and _read_header(bytes.slice(0, header_end), first) == schema_version
	if lines < 1 or first + lines - 2 != seq or bytes[bytes.size() - 1] != NEWLINE or not same_format:
		return _start_segment(seq + 1)
	_file = FileAccess.open(path, FileAccess.READ_WRITE)
	if _file == null:
		return Result.fail(&"journal_locked", "Couldn't open the campaign's journal for writing (%s). Is the campaign open in another Lantern window?" % error_string(FileAccess.get_open_error()))
	_file.seek_end()
	_seg_first = first
	_seg_count = seq - first + 1
	return Result.success(seq)


## Appends one command's events (dictionaries from GameEvent.to_dict) and flushes them. Their `seq` must
## continue the journal. Either all of them are confirmed or, on failure, none are.
func append(events: Array[Dictionary]) -> Result:
	if not _broken.is_empty():
		return Result.fail(&"journal_broken", _broken)
	if events.is_empty():
		return Result.success(last_seq)
	if _file == null:
		var opened := open_append(last_seq, last_hash)
		if not opened.ok:
			return opened
	if _seg_count >= events_per_segment:
		var rolled := _start_segment(last_seq + 1)
		if not rolled.ok:
			return rolled
	var text := ""
	var seq := last_seq
	var h := last_hash
	for i in range(events.size()):
		var normalized: Variant = JsonUtil.round_trip(events[i]) if is_storable(events[i]) else null
		if not (normalized is Dictionary):
			return Result.fail(&"unsaveable", "An action couldn't be saved because it holds a value Lantern can't store (such as an infinite number). Nothing was changed.")
		var ev: Dictionary = normalized
		seq += 1
		if ev.has("seq") and int(ev["seq"]) != seq:
			return Result.fail(&"out_of_order", "An action arrived out of order (#%d after #%d) and wasn't saved. Nothing was changed." % [int(ev["seq"]), seq - 1])
		var line := make_line(seq, h, ev, i == events.size() - 1)
		h = String(line["hash"])
		text += String(line["text"]) + "\n"
	var bytes := text.to_utf8_buffer()
	var start := _file.get_position()
	_file.store_buffer(bytes)
	_file.flush()
	if _file.get_position() != start + bytes.size() or _file.get_length() != start + bytes.size():
		_take_back(start)
		return Result.fail(&"write_failed", "That couldn't be saved (is the disk full?), so it wasn't applied. Free some space and try again.")
	last_seq = seq
	last_hash = h
	_seg_count += events.size()
	return Result.success(last_seq)


## Plain JSON data only: no infinite or NaN numbers (they wouldn't read back), no objects.
static func is_storable(v: Variant) -> bool:
	match typeof(v):
		TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_STRING, TYPE_STRING_NAME:
			return true
		TYPE_FLOAT:
			return is_finite(float(v))
		TYPE_DICTIONARY:
			var d: Dictionary = v
			for k: Variant in d:
				if not (k is String or k is StringName) or not is_storable(d[k]):
					return false
			return true
		TYPE_ARRAY:
			for item: Variant in (v as Array):
				if not is_storable(item):
					return false
			return true
	return false


func close() -> void:
	if _file != null:
		_file.flush()
		_file.close()
		_file = null


func is_writing() -> bool:
	return _file != null


func _start_segment(first: int) -> Result:
	close()
	var path := dir + segment_name(first)
	if FileAccess.file_exists(path):
		# Left over from a crash (recovery would have kept it if it held anything): keep it aside, never overwrite.
		_quarantine_file(path, _stamp())
	_file = FileAccess.open(path, FileAccess.WRITE)
	if _file == null:
		return Result.fail(&"write_failed", "Couldn't start a new journal file (%s). Check there's free disk space." % error_string(FileAccess.get_open_error()))
	var header := {"kind": KIND, "schema_version": schema_version, "branch": branch, "first_seq": first}
	_file.store_buffer((JsonUtil.stringify(header) + "\n").to_utf8_buffer())
	_file.flush()
	_seg_first = first
	_seg_count = 0
	return Result.success(first)


## Removes a partly written batch so it can never be mistaken for a confirmed one.
func _take_back(start: int) -> void:
	var err := _file.resize(start)
	if err == OK:
		_file.seek(start)
		_file.flush()
		return
	_broken = "Lantern couldn't write to the campaign's journal and stopped saving to keep what's there safe. Free some disk space, then reopen the campaign."
	close()


# ------------------------------------------------------------------------------------------------ reading

## Reads and checks the journal after action `from_seq`, whose hash is `start_hash` ("" skips checking
## that first link). `visit(event: Dictionary, schema_version: int)` gets every event of each complete
## command, in order. Stops after `to_seq` (-1: read to the end). Returns:
##   {"last_seq", "last_hash", "count", "damage": {} or {"file", "line", "seq", "offset", "reason",
##    "cut_path", "cut_offset", "tail_only", "lost"}}
## `tail_only` damage is an unfinished write (a crash): nothing confirmed is lost. Otherwise `lost`
## confirmed actions after the damaged line couldn't be read.
func scan(from_seq: int, start_hash: String, visit: Callable = Callable(), to_seq: int = -1) -> Dictionary:
	var out := {"last_seq": from_seq, "last_hash": start_hash, "count": 0, "damage": {}, "notes": []}
	var segs := segments()
	if segs.is_empty():
		return out
	var start_idx := 0
	for i in range(segs.size()):
		if int(segs[i]["first"]) <= from_seq + 1:
			start_idx = i
	var expect := from_seq + 1
	var running := start_hash
	var pending: Array[Dictionary] = []
	var batch_offset := -1
	var batch_line := 0
	var schema := SCHEMA
	for si in range(start_idx, segs.size()):
		var seg: Dictionary = segs[si]
		var path := String(seg["path"])
		var first := int(seg["first"])
		if first > expect:
			out["damage"] = _damage(segs, si, path, 0, 1, expect, "actions #%d to #%d are missing (a journal file is gone)" % [expect, first - 1], path, 0, first - expect + pending.size(), false)
			return out
		var bytes := FileAccess.get_file_as_bytes(path)
		var pos := 0
		var line_no := 0
		while pos < bytes.size():
			var nl := bytes.find(NEWLINE, pos)
			var stop := _content_end(bytes, pos, nl if nl >= 0 else bytes.size())
			line_no += 1
			if line_no == 1:
				var header_schema := _read_header(bytes.slice(pos, stop), first)
				if header_schema > 0:
					schema = header_schema
				else:  # each line checks itself, so a damaged header only costs its format number
					(out["notes"] as Array).append("The first line of %s is damaged; its actions were checked one by one." % path.get_file())
				pos = (nl if nl >= 0 else bytes.size()) + 1
				continue
			if pending.is_empty() and _before_start(bytes, pos, stop, first + line_no - 2, expect):
				pos = (nl if nl >= 0 else bytes.size()) + 1  # before where we start: a snapshot covers it, so it's skipped unread
				continue
			if nl < 0:
				out["damage"] = _cut(segs, si, path, stop, line_no, expect, "the last line was never finished (Lantern stopped while saving it)", pending, batch_offset, batch_line, pos, false)
				return out
			var parsed := parse_line(bytes.slice(pos, stop), expect, running)
			if not parsed.ok:
				var whole := bytes[pos] == OPEN_BRACE and stop > pos and bytes[stop - 1] == CLOSE_BRACE  # a finished line, so a confirmed action
				out["damage"] = _cut(segs, si, path, nl + 1, line_no, expect, parsed.message, pending, batch_offset, batch_line, pos, whole)
				return out
			var info: Dictionary = parsed.value
			if pending.is_empty():
				batch_offset = pos
				batch_line = line_no
			pending.append(info["event"])
			running = String(info["hash"])
			expect += 1
			pos = (nl if nl >= 0 else bytes.size()) + 1
			if bool(info["end"]):
				for ev in pending:
					if visit.is_valid():
						visit.call(ev, schema)
				out["count"] = int(out["count"]) + pending.size()
				out["last_seq"] = expect - 1
				out["last_hash"] = running
				pending.clear()
				if to_seq >= 0 and expect - 1 >= to_seq:
					return out
		if not pending.is_empty():
			var reason := "the last action was only partly saved (Lantern stopped while saving it)"
			out["damage"] = _cut(segs, si, path, bytes.size(), line_no + 1, expect, reason, pending, batch_offset, batch_line, bytes.size(), false)
			return out
	return out


## Is the line at bytes[pos, stop) one we skip? It ends with `"seq":N}` (keys are sorted), which is read
## without parsing the line. When that's damaged, its position (`guess`) decides, so a damaged line
## before the start is never mistaken for damage after it, even if a newline was lost or added.
static func _before_start(bytes: PackedByteArray, pos: int, stop: int, guess: int, expect: int) -> bool:
	var quick := quick_seq(bytes, pos, stop)
	if quick >= 0 and quick < expect:
		return true
	if guess >= expect:
		return false
	# Its position says "before" but its number doesn't (or is unreadable): check the whole line.
	var full := parse_line(bytes.slice(pos, stop), -1, "")
	if full.code == &"out_of_order":
		return int(full.details.get("seq", 0)) < expect
	return true


## The action number at the end of a line, or -1 when it isn't there.
static func quick_seq(bytes: PackedByteArray, pos: int, stop: int) -> int:
	if stop - pos < 9 or bytes[stop - 1] != CLOSE_BRACE:
		return -1
	var colon := bytes.rfind(58, stop - 1)  # ":"
	if colon < pos + 6 or colon > stop - 2:
		return -1
	var digits := bytes.slice(colon + 1, stop - 1).get_string_from_ascii()
	var key := bytes.slice(colon - 5, colon).get_string_from_ascii()
	if key != "\"seq\"" or not digits.is_valid_int():
		return -1
	return digits.to_int()


## Checks one event line: readable, its checksum right, the expected number, and chained to `prev`
## ("" skips the chain check). Value: {"event", "hash", "end"}.
static func parse_line(bytes: PackedByteArray, expect_seq: int, prev: String) -> Result:
	if bytes.is_empty() or bytes[0] != OPEN_BRACE or bytes[bytes.size() - 1] != CLOSE_BRACE:
		return Result.fail(&"unreadable", "the line is unreadable")
	var parsed := JsonUtil.parse_object(bytes.get_string_from_utf8())
	if not parsed.ok:
		return Result.fail(&"unreadable", "the line is unreadable")
	var d: Dictionary = parsed.value
	var h: Variant = d.get("hash")
	if not (h is String) or not (d.get("e") is Dictionary) or not (d.get("seq") is int) or not (d.get("prev") is String):
		return Result.fail(&"unreadable", "the line is missing parts")
	d.erase("hash")
	if HashChain.sha256_text(JsonUtil.stringify(d)) != String(h):
		return Result.fail(&"hash_mismatch", "its checksum doesn't match (the bytes changed on disk)")
	if int(d["seq"]) != expect_seq:
		return Result.fail(&"out_of_order", "it holds action #%d where #%d belongs" % [int(d["seq"]), expect_seq], {"seq": int(d["seq"])})
	if not prev.is_empty() and String(d["prev"]) != prev:
		return Result.fail(&"broken_chain", "it doesn't follow on from the action before it")
	return Result.success({"event": d["e"], "hash": String(h), "end": bool(d.get("end", false))})


## Moves everything from byte `cut_offset` of `cut_path` on (and every later segment) into
## journal/damaged/, then cuts the journal back so it ends at the last complete action.
func quarantine_from(cut_path: String, cut_offset: int, stamp: String = "") -> Result:
	close()
	var tag := stamp if not stamp.is_empty() else _stamp()
	var cut_first := cut_path.get_file().get_basename().to_int()
	for seg in segments():
		var path := String(seg["path"])
		var first := int(seg["first"])
		if path == cut_path:
			var bytes := FileAccess.get_file_as_bytes(path)
			if cut_offset >= bytes.size():
				continue
			if cut_offset <= 0:
				_quarantine_file(path, tag)
				continue
			var kept := AtomicWriter.write_bytes(dir + DAMAGED_DIR + "%s.%s.tail" % [path.get_file(), tag], bytes.slice(cut_offset))
			if not kept.ok:
				return kept
			var cut := AtomicWriter.write_bytes(path, bytes.slice(0, cut_offset))
			if not cut.ok:
				return cut
		elif first > cut_first:
			_quarantine_file(path, tag)
	return Result.success()


## Reads every line without applying anything: for the Time Machine and integrity checks.
func read_events(from_seq: int, to_seq: int = -1) -> Dictionary:
	var collected: Array[Dictionary] = []
	var sc := scan(from_seq, "", func(e: Dictionary, _schema: int) -> void: collected.append(e), to_seq)
	sc["events"] = collected
	return sc


func _read_header(bytes: PackedByteArray, first: int) -> int:
	if bytes.is_empty() or bytes[0] != OPEN_BRACE:
		return 0
	var r := JsonUtil.parse_object(bytes.get_string_from_utf8())
	if not r.ok:
		return 0
	var h: Dictionary = r.value
	if String(h.get("kind", "")) != KIND or not (h.get("schema_version") is int) or int(h.get("first_seq", -1)) != first:
		return 0
	if int(h["schema_version"]) > schema_version or int(h["schema_version"]) < 1:
		return 0  # the campaign's own files say what Lantern wrote it with; a header claiming newer is damaged
	return int(h["schema_version"])


## A damage record that cuts at the start of an unfinished command, or at the bad line itself.
## `whole`: the bad line was finished (newline-terminated), so it was a confirmed action that got damaged.
func _cut(segs: Array[Dictionary], si: int, path: String, resume: int, line_no: int, seq: int, reason: String, pending: Array[Dictionary], batch_offset: int, batch_line: int, line_offset: int, whole: bool) -> Dictionary:
	var cut_offset := line_offset
	var at_seq := seq
	var at_line := line_no
	if not pending.is_empty():
		cut_offset = batch_offset
		at_seq -= pending.size()
		at_line = batch_line
	var d := _damage(segs, si, path, resume, at_line, at_seq, reason, path, cut_offset, pending.size(), whole)
	if not pending.is_empty():
		d["bad_line"] = line_no
	return d


## `before`: actions already read but cut with it (the start of an unfinished command, or missing ones).
## Damage is only an unfinished write (`tail_only`, nothing confirmed lost) when nothing intact follows
## it and the bad line itself was never finished.
func _damage(segs: Array[Dictionary], si: int, path: String, resume: int, line_no: int, seq: int, reason: String, cut_path: String, cut_offset: int, before: int, whole: bool) -> Dictionary:
	var intact := _count_intact_after(segs, si, resume)
	var tail_only := intact == 0 and not whole and not reason.contains("missing")
	var lost := 0 if tail_only else intact + before + (1 if (whole or intact > 0) and not reason.contains("missing") else 0)
	return {
		"file": path, "line": line_no, "seq": seq, "offset": cut_offset, "reason": reason,
		"cut_path": cut_path, "cut_offset": cut_offset, "tail_only": tail_only, "lost": lost,
	}


## Where a line's content ends: before a trailing carriage return (a copy that went through Windows line
## endings still reads).
static func _content_end(bytes: PackedByteArray, pos: int, stop: int) -> int:
	return stop - 1 if stop > pos and bytes[stop - 1] == 13 else stop


## Lines after the damage that are themselves intact: confirmed actions a crash couldn't have produced.
func _count_intact_after(segs: Array[Dictionary], si: int, from_offset: int) -> int:
	var n := 0
	for i in range(si, segs.size()):
		var bytes := FileAccess.get_file_as_bytes(String(segs[i]["path"]))
		var pos := from_offset if i == si else 0
		while pos < bytes.size():
			var nl := bytes.find(NEWLINE, pos)
			if nl < 0:
				break
			var parsed := parse_line(bytes.slice(pos, _content_end(bytes, pos, nl)), -1, "")
			if parsed.ok or parsed.code == &"out_of_order":
				n += 1
			pos = nl + 1
	return n


func _quarantine_file(path: String, tag: String) -> void:
	DirAccess.make_dir_recursive_absolute(dir + DAMAGED_DIR)
	DirAccess.rename_absolute(path, dir + DAMAGED_DIR + "%s.%s.segment" % [path.get_file(), tag])


static func _stamp() -> String:
	return "%d" % int(Time.get_unix_time_from_system() * 1000.0)
