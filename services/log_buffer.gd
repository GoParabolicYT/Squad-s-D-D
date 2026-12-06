class_name LogBuffer
extends RefCounted
## The newest log lines, oldest first, for the F3 overlay and "Copy diagnostics". Thread-safe: Godot's
## logger calls arrive from any thread. LogService owns one, and so does the engine logger it installs.

const CAPACITY := 2000

var started_msec := Time.get_ticks_msec()
var quiet := false  # set while LogService prints its own lines, so they aren't captured twice

var _entries: Array[Dictionary] = []
var _next := 0      # where the next entry goes once the ring is full
var _total := 0     # entries ever added: lets the overlay ask "anything new?"
var _mutex := Mutex.new()


func add(level: String, text: String) -> void:
	var entry := {"ms": Time.get_ticks_msec() - started_msec, "level": level, "text": text.strip_edges(false, true)}
	_mutex.lock()
	if _entries.size() < CAPACITY:
		_entries.append(entry)
	else:
		_entries[_next] = entry
		_next = (_next + 1) % CAPACITY
	_total += 1
	_mutex.unlock()


func total() -> int:
	return _total


## Oldest first. `limit` keeps only the newest entries.
func entries(limit: int = CAPACITY) -> Array[Dictionary]:
	_mutex.lock()
	var ordered: Array[Dictionary] = []
	if _entries.size() < CAPACITY:
		ordered = _entries.duplicate()
	else:
		ordered = _entries.slice(_next)
		ordered.append_array(_entries.slice(0, _next))
	_mutex.unlock()
	return ordered.slice(maxi(0, ordered.size() - limit))


func count(level: String) -> int:
	var n := 0
	for e in entries():
		if e["level"] == level:
			n += 1
	return n
