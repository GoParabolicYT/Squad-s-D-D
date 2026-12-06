class_name ScreenTransition
extends Node
## The official loading screen for the slow screen changes: opening a campaign, entering the lobby (hosting
## or joining) and going from the lobby to the table. The App sends every Bus.go / Bus.replace through
## `request`; a route in `plan` gets the scenic SceneLoadingScreen ("Opening the campaign…", a tip, a
## progress bar), everything else opens at once as before.
##
## The order, so nothing half-made is ever on screen (the pink flash was a 3D view shown before it had drawn):
##   1. the loading screen fades in and covers the window;
##   2. the target's heavy resources load on a worker thread (ResourceLoader.load_threaded_request), the
##      bar showing how far;
##   3. the router opens the screen underneath, out of sight;
##   4. we wait for the screen's `ready_to_show` (Screen.is_ready_to_show: the lobby's hero stage has drawn
##      its first real frames), then for the frames to come steadily (first-use shaders compiled);
##   5. the loading screen fades out.

signal opened(id: StringName)

## A screen that never says it's ready is shown anyway after this long.
const READY_TIMEOUT := 20.0
## "Steady": this many frames in a row, each quicker than STEADY_FRAME seconds (shader compiles are long frames).
const STEADY_FRAMES := 4
const STEADY_FRAME := 0.1
const STEADY_TIMEOUT := 6.0

var router: Router
## The loading screen of the change in progress (null when none).
var screen: SceneLoadingScreen = null
var busy := false
## Off in headless runs (tests, servers): nothing is drawn there, so screens open at once as before.
var enabled := DisplayServer.get_name() != "headless"
## Load the plan's resources on worker threads first (tests switch it off).
var preload_assets := true
## Tests: the loading screen's minimum time on screen (seconds).
var min_visible := 0.8

var _held: Array[Resource] = []  # the preloaded resources, kept until the new screen is up so the cache holds them


func _init(r: Router = null) -> void:
	name = "ScreenTransition"
	router = r


## The loading screen's words and what to preload for a change to `id`, or {} when it opens at once.
## `from` is the screen showing now.
static func plan(id: StringName, params: Dictionary, from: StringName) -> Dictionary:
	match id:
		&"host":
			if String(params.get("campaign_id", "")).is_empty():
				return {}
			return {"caps": "HOSTING A GAME", "title": "Opening the campaign…",
				"subtitle": "Reading the campaign's saves and setting up the table.",
				"art_tags": ["overland", "travel"], "tips_tags": ["dm", "general"]}
		&"lobby":
			if from == &"join":
				return {"caps": "JOINING", "title": "Joining the table…",
					"subtitle": "Taking a seat in the lobby while the party gathers.",
					"art_tags": ["party", "temple"], "tips_tags": ["general", "declare", "social"],
					"preload": HeroStage.preload_paths()}
			return {"caps": "HOSTING A GAME", "title": "Opening the lobby…",
				"subtitle": "Lighting the temple and gathering the party.",
				"art_tags": ["party", "temple"], "tips_tags": ["dm", "general"],
				"preload": HeroStage.preload_paths()}
		&"table":
			if from != &"lobby":
				return {}
			return {"caps": "THE SESSION BEGINS", "title": "Taking your seats at the table…",
				"subtitle": "Unrolling the map and placing the miniatures.",
				"art_tags": ["tabletop", "combat"], "tips_tags": ["dice", "declare", "combat", "general"]}
	return {}


## Opens screen `id` (as Bus.go, or Bus.replace with `replace`), through the loading screen when `plan` has
## one for it. A request while a change is running waits for it.
## `params["load"]`, a Callable returning true when it worked (opening the campaign's saves), runs before the
## screen opens: under the loading screen when there is one. False stays where we are (it said why itself).
func request(id: StringName, params: Dictionary = {}, replace: bool = false) -> void:
	while busy:
		await get_tree().process_frame
	var work: Callable = params.get("load", Callable())
	params = params.duplicate()
	params.erase("load")
	var p := plan(id, params, router.current_id()) if enabled else {}
	if p.is_empty() or router.current_id() == id:
		if work.is_valid() and not bool(work.call()):
			return
		_open(id, params, replace)
		return
	busy = true
	screen = SceneLoadingScreen.new()
	screen.min_visible_seconds = min_visible
	screen.open_in(get_tree())
	screen.show_destination({"caps": p.get("caps", ""), "title": p.get("title", ""), "subtitle": p.get("subtitle", ""),
		"mode": "enter", "art_tags": p.get("art_tags", []), "tips_tags": p.get("tips_tags", [])})
	screen.set_progress(0.0, "Getting ready")
	await screen.covered
	if work.is_valid():
		screen.set_progress(0.1, "Reading the saves")
		await get_tree().process_frame
		if not bool(work.call()):
			_end()
			return
	if preload_assets:
		await _preload(p.get("preload", []) as Array)
	screen.set_progress(0.7, "Setting the scene")
	_open(id, params, replace)
	var target := router.current()
	await wait_until_ready(target)
	screen.set_progress(0.92, "Lighting the lanterns")
	await _steady()
	_end()


## Lets the loading screen fade out (once the screen under it has drawn: see request).
func _end() -> void:
	var s := screen
	screen = null
	_held.clear()
	busy = false
	if is_instance_valid(s):
		s.finish()


## Waits for `target` to say it has drawn its first real frame (Screen.ready_to_show), at most READY_TIMEOUT.
func wait_until_ready(target: Screen) -> void:
	if target == null:
		return
	var until := Time.get_ticks_msec() + int(READY_TIMEOUT * 1000.0)
	while is_instance_valid(target) and not target.is_ready_to_show() and Time.get_ticks_msec() < until:
		await get_tree().process_frame


## Loads `paths` on worker threads, moving the bar from 0 to 0.6 as they come in.
func _preload(paths: Array) -> void:
	var waiting: Array[String] = []
	for path: Variant in paths:
		var p := String(path)
		if ResourceLoader.exists(p) and ResourceLoader.load_threaded_request(p, "", true) == OK:
			waiting.append(p)
	var progress: Array = []
	while not waiting.is_empty():
		var sum := 0.0
		for p: String in waiting.duplicate():
			var st := ResourceLoader.load_threaded_get_status(p, progress)
			if st == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
				sum += float(progress[0]) if not progress.is_empty() else 0.0
				continue
			if st == ResourceLoader.THREAD_LOAD_LOADED:
				var res := ResourceLoader.load_threaded_get(p)
				if res != null:
					_held.append(res)
			waiting.erase(p)
		var total := maxi(paths.size(), 1)
		if is_instance_valid(screen):
			screen.set_progress(0.6 * (float(_held.size()) + sum) / float(total), "Loading the scenery")
		if not waiting.is_empty():
			await get_tree().process_frame


## Waits for the frames to come steadily (the shaders the new screen uses for the first time are compiled).
func _steady() -> void:
	var calm := 0
	var last := Time.get_ticks_usec()
	var until := Time.get_ticks_msec() + int(STEADY_TIMEOUT * 1000.0)
	while calm < STEADY_FRAMES and Time.get_ticks_msec() < until:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		calm = calm + 1 if float(now - last) / 1.0e6 < STEADY_FRAME else 0
		last = now


func _open(id: StringName, params: Dictionary, replace: bool) -> void:
	var ok := router.replace(id, params) if replace else router.go(id, params)
	if ok:
		opened.emit(id)
