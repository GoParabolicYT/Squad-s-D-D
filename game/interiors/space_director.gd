class_name SpaceDirector
extends Node
## Puts the travelling loading screen (SceneLoadingScreen) between two places on this PC's screen. When the
## map this screen shows changes (a hero went through a door, the turn passed to a hero somewhere else, the
## DM pointed every camera at one spot), it covers the screen first and only then lets the table swap maps
## underneath, so the swap is never seen and heavy loading never stutters the fade.
##
## The table view reads `shown_map()` instead of TableLink.map_id(). The director follows the link: when the
## link's map changes it opens the loading screen, waits until it's fully drawn (`covered`), sets shown_map
## and emits `swap(map_id)`. The view rebuilds and calls `loaded()` (or `progress(f)` along the way), and
## the screen fills its bar and fades out. A first map, or a map that only changed while nothing was shown,
## swaps at once with no screen.
##
## Wiring for the table screen (table stream):
##   director = SpaceDirector.new(); add_child(director); director.watch(link)
##   director.swap.connect(func(_m: String) -> void: view.rebuild(); director.loaded())
##   and the view builds `director.shown_map()` wherever it read link.map_id().

signal swap(map_id: String)

var link: TableLink
## The hero this screen plays ("" for the DM or a spectator): for "following <name>'s turn" captions.
var hero: String = ""
var enabled: bool = true
## Show "You are now in <place>" once the travelling screen fades (PlaceBanner).
var show_banner: bool = true
var _shown: String = ""
var _screen: SceneLoadingScreen = null
var _count: int = 0


func watch(table_link: TableLink, my_hero: String = "") -> void:
	link = table_link
	hero = my_hero
	_shown = link.map_id()
	link.changed.connect(_on_changed)
	_apply_sound(_shown)


func _exit_tree() -> void:
	if link != null and link.changed.is_connected(_on_changed):
		link.changed.disconnect(_on_changed)


func shown_map() -> String:
	return _shown


## How far the new place has loaded (0 to 1), while the screen is up.
func progress(f: float) -> void:
	if _screen != null:
		_screen.set_progress(f, "")


## The new place is ready: fill the bar and fade the screen out, then say where you are (PlaceBanner).
func loaded() -> void:
	if _screen != null:
		var place := banner_text(link.state(), _shown) if link != null else ""
		if show_banner and not place.is_empty():
			_screen.finished.connect(_banner.bind(place), CONNECT_ONE_SHOT)
		_screen.finish()
		_screen = null


## The "You are now in" line for a place: its player-safe name ("The Great Hall", "The open road").
static func banner_text(state: Dictionary, map_id: String) -> String:
	var n := InteriorModule.space_name(state, map_id)
	return n.left(1).to_upper() + n.substr(1)


func _banner(place: String) -> void:
	if not is_inside_tree():
		return
	var b := PlaceBanner.new()
	b.open_in(get_tree())
	b.show_place(place)


func _on_changed(_path: String) -> void:
	var want := link.map_id()
	if want == _shown or _screen != null:
		return
	if _shown.is_empty() or not enabled or not is_inside_tree():
		_shown = want
		swap.emit(want)
		_apply_sound(want)
		return
	_count += 1
	var dest := destination(link.state(), want, hero, link.is_dm, _count)
	_screen = SceneLoadingScreen.new()
	_screen.open_in(get_tree())
	_screen.show_destination(dest)
	await _screen.covered
	# the place may have changed again while the screen faded in: go to the latest
	_shown = link.map_id()
	swap.emit(_shown)
	_apply_sound(_shown)


## What a place sounds like: {"ambience": an ambience scene of assets/audio/audio_mix.json ("tavern",
## "camp_night"...) or "", "music": a music state ("town", "dungeon"...) or "", "emitters": [{at, sound,
## radius}] point sounds on the map (a river, a forge) for a positional player}. Pure, so it can be tested.
static func sound_for(state: Dictionary, map_id: String) -> Dictionary:
	var space: Dictionary = InteriorModule.spaces(state).get(map_id, {})
	return {"ambience": String(space.get("ambience", "")), "music": String(space.get("music", "")),
		"emitters": (space.get("emitters", []) as Array).duplicate(true) if space.get("emitters") is Array else []}


## Crossfades this PC's ambience (and music, unless a fight is on: the battle owns the music then) to the
## shown place's. Places without a sound of their own leave whatever is playing alone.
func _apply_sound(map_id: String) -> void:
	var audio := get_node_or_null(^"/root/Audio")
	if audio == null or link == null or map_id.is_empty():
		return
	# D2-SYS-72: the Audio director is the only writer of music and ambience. It is told which map this
	# screen shows and works out its sound itself (this space's own "ambience"/"music" first, see sound_for).
	if audio.has_method(&"show_space"):
		audio.call(&"show_space", map_id)
		return
	var s := sound_for(link.state(), map_id)
	if not String(s["ambience"]).is_empty() and audio.has_method(&"set_ambience_scene"):
		audio.call(&"set_ambience_scene", String(s["ambience"]))
	if not String(s["music"]).is_empty() and audio.has_method(&"set_music") and not CombatState.is_active(link.state()):
		audio.call(&"set_music", StringName(String(s["music"])))


## What the loading screen says for a move to `map_id` (SceneLoadingScreen.show_destination's dictionary).
## Pure, so it can be tested.
static func destination(state: Dictionary, map_id: String, my_hero: String, is_dm: bool, shuffle: int = 0) -> Dictionary:
	var v := InteriorModule.view_for(state, my_hero, is_dm)
	var reason := String(v.get("reason", "own"))
	var space: Dictionary = InteriorModule.spaces(state).get(map_id, {})
	var kind := String(space.get("kind", ""))
	var mode := "travel"
	var who := ""
	if reason == "focus":
		mode = "focus"
	elif reason == "turn" and not String(v.get("who", "")).is_empty() and String(v["who"]) != my_hero:
		mode = "turn"
		who = InteriorModule.hero_name(state, String(v["who"]))
	elif not space.is_empty():
		mode = "enter"
	var art: Array[String] = []
	for t: Variant in space.get("art_tags", []):
		art.append(String(t))
	if not kind.is_empty() and not kind in art:
		art.append(kind)
	art.append("interior" if not space.is_empty() else "map")
	var tips: Array[String] = ["general"]
	if not space.is_empty():
		tips.append("interior")
	if kind in ["tavern", "inn"]:
		tips.append("tavern")
	elif kind in ["cave", "lair"]:
		tips.append("cave")
	elif kind in ["dungeon", "vault", "cellar", "sewer"]:
		tips.append("dungeon")
	elif kind in ["village", "outdoors"]:
		tips.append("travel")
	if mode == "focus" or is_dm:
		tips.append("dm")
	return {"title": InteriorModule.space_name(state, map_id), "subtitle": String(space.get("subtitle", "")), "mode": mode,
		"who": who, "art_tags": art, "tips_tags": tips, "seed": shuffle,
		"tips": (space.get("tips", []) as Array).duplicate(true) if space.get("tips") is Array else []}
