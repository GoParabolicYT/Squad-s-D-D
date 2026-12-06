extends Node
## Leak census (stream perf): which static variables still hold script objects when the app quits. Godot prints
## "N ObjectDB instances were leaked at exit" for RefCounted objects that are still referenced then; the usual
## holder is a `static var` (a registry or a cache) that nothing clears. This boots the real app (ui/app.tscn)
## beside itself, waits, then reads every `static var` of every script under core/, game/, ui/, world/ and
## counts the script objects (RefCounted, not Resources) reachable from each. On a private copy, headless:
##
##   Godot --headless --verbose --path <copy> res://tools/perf/leak_census.tscn -- [--frames=120] [--clear]
##
## Prints LEAKS {json} (per static var: objects reachable, their scripts). With --clear it then sets each of
## those statics to an empty value before quitting, so the engine's own leak line shows what is left.
## Also prints LEAKMAP <id> <script> <where> for every script object reachable from the tree (match the ids of
## the engine's "Leaked instance: RefCounted:<id>" lines; id >> 24 is the creation order), and OPEN_REQUEST
## lines for threaded loads asked for and never collected (each leaks one engine load token). The 07:40 finding:
## sub-threaded loads leak tokens even when collected (docs/qa/perf/tickets.md, PERF-018).

const ROOTS: Array[String] = ["res://core", "res://game", "res://ui", "res://world"]
const STATIC_RE := "(?m)^static var ([A-Za-z_][A-Za-z0-9_]*)"

var _frames := 120
var _clear := false


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--frames="):
			_frames = int(a.get_slice("=", 1))
		elif a == "--clear":
			_clear = true
	var app_scene := load("res://ui/app.tscn") as PackedScene
	if app_scene != null:
		var app := app_scene.instantiate()
		get_tree().root.add_child.call_deferred(app)
		_set_current.call_deferred(app)
	_run.call_deferred()


func _set_current(app: Node) -> void:
	get_tree().current_scene = app


func _run() -> void:
	for _i in _frames:
		await get_tree().process_frame
	var re := RegEx.new()
	re.compile(STATIC_RE)
	var rows: Array[Dictionary] = []
	var total := 0
	var seen := {}
	for path: String in _scripts():
		var src := FileAccess.get_file_as_string(path)
		var names: Array[String] = []
		for m: RegExMatch in re.search_all(src):
			names.append(m.get_string(1))
		if names.is_empty():
			continue
		var script := load(path) as Script
		if script == null:
			continue
		for n: String in names:
			var v: Variant = script.get(n)
			var found := {}
			_reach(v, found, 0)
			var fresh := 0
			for id: int in found:
				if not seen.has(id):
					seen[id] = true
					fresh += 1
			if found.is_empty():
				continue
			total += fresh
			var kinds := {}
			for id: int in found:
				var k := String(found[id])
				kinds[k] = int(kinds.get(k, 0)) + 1
			rows.append({"script": path, "var": n, "objects": found.size(), "new": fresh, "kinds": kinds})
			if _clear:
				script.set(n, _empty_like(v))
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["objects"]) > int(b["objects"]))
	print("LEAKS ", JSON.stringify({"distinct_objects": total, "statics": rows, "cleared": _clear}, "", false))
	# Every script object reachable from the running tree (node variables, signal connections), with where it
	# was found: match the ids in the engine's "Leaked instance: RefCounted:<id>" lines against this map.
	var where := {}
	_map_node(get_tree().root, where)
	for line: String in _map_lines(where):
		print("LEAKMAP ", line)
	# Threaded loads asked for and never collected keep the engine's load token (a plain RefCounted) alive
	# until exit. --drain collects the ones the table's ModelStream still has open, to see what that removes.
	var stream := load("res://game/table/model_stream.gd") as Script
	var asked: Dictionary = stream.get("_asked") if stream != null else {}
	print("OPEN_REQUESTS model_stream=%d" % asked.size())
	# Every file with a request still open (asked, never collected with load_threaded_get): one leaked token each.
	var open: Array[String] = []
	for r: String in ["res://assets", "res://world", "res://game", "res://ui", "res://core", "res://campaign"]:
		_open_requests(r, open)
	for p: String in open:
		print("OPEN_REQUEST %s %d" % [p, ResourceLoader.load_threaded_get_status(p)])
	print("OPEN_REQUESTS total=%d" % open.size())
	if OS.get_cmdline_user_args().has("--drain"):
		for p: String in asked.keys():
			ResourceLoader.load_threaded_get(p)
		asked.clear()
		for p: String in open:
			ResourceLoader.load_threaded_get(p)
	get_tree().quit(0)


func _open_requests(dir: String, out: Array[String]) -> void:
	var d := DirAccess.open(dir)
	if d == null:
		return
	for f: String in d.get_files():
		if f.ends_with(".import") or f.ends_with(".uid"):
			continue
		var p := dir.path_join(f)
		if ResourceLoader.load_threaded_get_status(p) != ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			out.append(p)
	for sub: String in d.get_directories():
		if not sub.begins_with("."):
			_open_requests(dir.path_join(sub), out)


func _map_node(n: Node, where: Dictionary) -> void:
	var holder := str(n.get_path())
	_map_object_vars(n, holder, where, 0)
	_map_signals(n, holder, where)
	for c in n.get_children():
		_map_node(c, where)


func _map_object_vars(o: Object, holder: String, where: Dictionary, depth: int) -> void:
	if depth > 8 or o.get_script() == null:
		return
	for p: Dictionary in o.get_property_list():
		if int(p["usage"]) & PROPERTY_USAGE_SCRIPT_VARIABLE:
			_map_value(o.get(String(p["name"])), "%s.%s" % [holder, p["name"]], where, depth + 1)


func _map_signals(o: Object, holder: String, where: Dictionary) -> void:
	for s: Dictionary in o.get_signal_list():
		for c: Dictionary in o.get_signal_connection_list(StringName(s["name"])):
			var cb: Callable = c["callable"]
			var target := cb.get_object()
			if is_instance_valid(target) and target is RefCounted:
				_map_value(target, "%s signal %s -> %s" % [holder, s["name"], cb.get_method()], where, 1)


func _map_value(v: Variant, holder: String, where: Dictionary, depth: int) -> void:
	if depth > 8:
		return
	if v is Array:
		for e: Variant in (v as Array):
			_map_value(e, holder + "[]", where, depth + 1)
	elif v is Dictionary:
		var d := v as Dictionary
		for k: Variant in d:
			_map_value(k, holder + "{key}", where, depth + 1)
			_map_value(d[k], "%s{%s}" % [holder, str(k).left(24)], where, depth + 1)
	elif v is Callable:
		var obj := (v as Callable).get_object()
		if is_instance_valid(obj) and obj is RefCounted:
			_map_value(obj, holder + "(callable)", where, depth + 1)
	elif typeof(v) == TYPE_OBJECT and is_instance_valid(v):
		var o := v as Object
		if not is_instance_valid(o) or not (o is RefCounted):
			return
		var id := o.get_instance_id()
		if where.has(id):
			return
		var s := o.get_script() as Script
		where[id] = {"script": s.resource_path if s != null else o.get_class(), "via": holder.right(160)}
		_map_object_vars(o, holder, where, depth)
		_map_signals(o, holder, where)


func _map_lines(where: Dictionary) -> Array[String]:
	var out: Array[String] = []
	for id: int in where:
		var e: Dictionary = where[id]
		out.append("%d\t%s\t%s" % [id, e["script"], e["via"]])
	return out


## Script objects (RefCounted that are not Resources) reachable from a value, by instance id -> script file.
func _reach(v: Variant, found: Dictionary, depth: int) -> void:
	if depth > 6:
		return
	if v is Array:
		for e: Variant in (v as Array):
			_reach(e, found, depth + 1)
	elif v is Dictionary:
		var d := v as Dictionary
		for k: Variant in d:
			_reach(k, found, depth + 1)
			_reach(d[k], found, depth + 1)
	elif typeof(v) == TYPE_OBJECT and is_instance_valid(v):
		var o := v as Object
		if not is_instance_valid(o) or not (o is RefCounted) or (o is Resource):
			return
		var id := o.get_instance_id()
		if found.has(id):
			return
		var s := o.get_script() as Script
		found[id] = s.resource_path if s != null else o.get_class()
		if s != null:
			for p: Dictionary in o.get_property_list():
				if int(p["usage"]) & PROPERTY_USAGE_SCRIPT_VARIABLE:
					_reach(o.get(String(p["name"])), found, depth + 1)


func _empty_like(v: Variant) -> Variant:
	if v is Array:
		(v as Array).clear()
		return v
	if v is Dictionary:
		(v as Dictionary).clear()
		return v
	return null


func _scripts() -> Array[String]:
	var out: Array[String] = []
	for r: String in ROOTS:
		_walk(r, out)
	return out


func _walk(dir: String, out: Array[String]) -> void:
	var d := DirAccess.open(dir)
	if d == null:
		return
	for f: String in d.get_files():
		if f.ends_with(".gd"):
			out.append(dir.path_join(f))
	for sub: String in d.get_directories():
		if not sub.begins_with(".") and not sub.begins_with("_"):
			_walk(dir.path_join(sub), out)
