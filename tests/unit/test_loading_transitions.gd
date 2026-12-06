extends TestCase
## The official loading screen for slow screen changes (ui/screens/loading/screen_transition.gd): which
## changes get it, that they go through it, and that it stays until the new screen says it has drawn its
## first real frame (Screen.ready_to_show).

## A screen that puts itself together late, like the lobby's hero stage.
class SlowScreen:
	extends Screen
	var ready_now := false

	func is_ready_to_show() -> bool:
		return ready_now


var _motion: Variant
var _made: Array = []


func before_each() -> void:
	_motion = Settings.get_value("access/reduce_motion")
	Settings.set_value("access/reduce_motion", true)  # instant fades: the test counts frames, not seconds


func after_each() -> void:
	Settings.set_value("access/reduce_motion", _motion)
	for n: Variant in _made:
		if is_instance_valid(n):
			(n as Node).queue_free()
	_made.clear()
	Net.stop()
	await wait_frames(3)
	tree.root.theme = null  # the app's theme, once nothing uses its fonts any more


func _transition() -> ScreenTransition:
	var router := Router.new()
	router.register(&"join", func() -> Screen: return Screen.new())
	router.register(&"menu", func() -> Screen: return Screen.new())
	router.register(&"lobby", func() -> Screen: return SlowScreen.new())
	router.register(&"table", func() -> Screen: return Screen.new())
	tree.root.add_child(router)
	var t := ScreenTransition.new(router)
	t.enabled = true
	t.min_visible = 0.0
	t.preload_assets = false  # the real lobby's models: seconds of loading this test doesn't need
	tree.root.add_child(t)
	_made.append_array([router, t])
	return t


func _until(cond: Callable, frames: int) -> void:
	for i in range(frames):
		if bool(cond.call()):
			return
		await wait_frames()


func test_the_slow_changes_have_a_loading_screen() -> void:
	assert_eq(String(ScreenTransition.plan(&"host", {"campaign_id": "c1"}, &"campaigns").get("title")), "Opening the campaign…")
	assert_true(ScreenTransition.plan(&"host", {}, &"menu").is_empty(), "a new table's setup opens at once")
	assert_eq(String(ScreenTransition.plan(&"lobby", {}, &"join").get("title")), "Joining the table…", "players joining")
	assert_eq(String(ScreenTransition.plan(&"lobby", {}, &"host").get("title")), "Opening the lobby…", "the DM hosting")
	assert_true(ScreenTransition.plan(&"lobby", {}, &"host").has("preload"), "the lobby's 3D loads on worker threads first")
	assert_false(ScreenTransition.plan(&"table", {}, &"lobby").is_empty(), "lobby to table")
	assert_true(ScreenTransition.plan(&"settings", {}, &"menu").is_empty(), "quick screens open at once")
	assert_true(ScreenTransition.plan(&"table", {}, &"menu").is_empty(), "the practice table isn't a session start")


func test_the_app_routes_screen_changes_through_it() -> void:
	var app := (load("res://ui/app.tscn") as PackedScene).instantiate() as App
	tree.root.add_child(app)
	_made.append(app)
	await _until(func() -> bool: return app.booted, 120)
	assert_not_null(app.transition, "the app has a transition")
	assert_eq(app.transition.router, app.router)
	var seen: Array[StringName] = []
	app.transition.opened.connect(func(id: StringName) -> void: seen.append(id))
	Bus.go(&"settings")
	await wait_frames(2)
	assert_has(seen, &"settings", "Bus.go goes through the transition")
	Bus.replace(&"join")
	await wait_frames(2)
	assert_has(seen, &"join", "Bus.replace too")


func test_it_covers_then_waits_for_the_new_screen() -> void:
	var t := _transition()
	t.router.go(&"join")
	t.request(&"lobby")
	assert_true(t.busy, "the change is running")
	var cover := t.screen
	assert_not_null(cover, "the loading screen is up")
	if cover == null:
		return
	assert_eq(cover.title_text(), "Joining the table…")
	assert_eq(cover.headline(), "JOINING")
	assert_eq(t.router.current_id(), &"join", "nothing changes until the loading screen covers the window")
	await _until(func() -> bool: return t.router.current_id() == &"lobby", 200)
	assert_eq(t.router.current_id(), &"lobby", "the lobby opened under the loading screen")
	await wait_frames(20)
	assert_true(t.busy, "still waiting: the lobby hasn't said it's ready")
	assert_true(is_instance_valid(cover) and cover.visible, "so the loading screen stays")
	var lobby := t.router.current() as SlowScreen
	lobby.ready_now = true
	lobby.ready_to_show.emit()
	await _until(func() -> bool: return not t.busy, 120)
	assert_false(t.busy, "ready: the change finishes")
	var gone: WeakRef = weakref(cover)  # a lambda mustn't capture the screen itself: it's freed while we wait
	cover = null
	await _until(func() -> bool: return gone.get_ref() == null, 60)
	assert_null(gone.get_ref(), "the loading screen faded out and freed itself")


func test_quick_changes_open_at_once() -> void:
	var t := _transition()
	t.router.go(&"menu")
	t.request(&"join")
	assert_eq(t.router.current_id(), &"join")
	assert_false(t.busy)
	assert_null(t.screen)


func test_headless_runs_skip_the_loading_screen() -> void:
	var t := _transition()
	t.enabled = false
	t.router.go(&"join")
	t.request(&"lobby")
	assert_eq(t.router.current_id(), &"lobby", "opens at once, as before")
	assert_null(t.screen)


func test_the_lobby_waits_for_its_hero_stage() -> void:
	var stage := HeroStage.new()
	tree.root.add_child(stage)
	_made.append(stage)
	await wait_frames(2)
	assert_true(stage.is_ready, "headless: the still picture, ready at once")
	var paths := HeroStage.preload_paths()
	assert_eq(paths[0], HeroStage.SCENE, "the stage's scene is preloaded first")


func test_a_load_that_fails_stays_put() -> void:
	var t := _transition()
	t.router.register(&"host", func() -> Screen: return Screen.new())
	t.router.go(&"menu")
	t.request(&"host", {"campaign_id": "c1", "load": func() -> bool: return false})
	await _until(func() -> bool: return not t.busy, 120)
	assert_eq(t.router.current_id(), &"menu", "the campaign didn't open: no table setup")
	var got := {}
	t.request(&"host", {"campaign_id": "c1", "load": func() -> bool: return true})
	await _until(func() -> bool: return t.router.current_id() == &"host", 200)
	got = t.router.current().params
	assert_eq(t.router.current_id(), &"host", "it opened")
	assert_false(got.has("load"), "the load step isn't passed on to the screen")
