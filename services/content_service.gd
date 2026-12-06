class_name ContentService
extends Node
## Autoload `Content` (planned; Phase 4): the loaded content packs for the whole app. A thin Node around
## ContentLibrary (core/content/content_library.gd), which does the work and is what tests use directly.
##
## API (stable):
##   Content.library                       -> ContentLibrary (lookups, search, errors, warnings, packs)
##   Content.get_entry(type, id)           -> Dictionary ({} when missing; don't modify it, duplicate first)
##   Content.search(query, filters)        -> Array[Dictionary] {"type", "id", "name", "score", "entry"}
##   Content.entries(type)                 -> Array[Dictionary], sorted by name
##   Content.reload()                      -> rebuilds from the SRD and every homebrew pack; emits `reloaded`
##   Content.homebrew_dir()                -> the folder homebrew packs live in (user://homebrew/ per profile)
##   signal reloaded                       -> after every (re)load
##
##   ContentService.library_for(node)      -> the autoload's library, or a private one until it's registered
## (Lives beside the compendium for now; the orchestrator moves it to services/ when registering the autoload.)

signal reloaded

var library: ContentLibrary = null
var load_ms: int = 0


func _ready() -> void:
	if library == null:
		reload()


## Loads the SRD pack and every homebrew pack again.
func reload() -> void:
	var started := Time.get_ticks_msec()
	library = ContentLibrary.new()
	var dirs := PackedStringArray([ContentLibrary.SRD_DIR])
	dirs.append_array(HomebrewPack.pack_dirs())
	library.load_dirs(dirs)
	load_ms = Time.get_ticks_msec() - started
	for e: Dictionary in library.errors:
		push_warning("Content: %s" % e["message"])
	reloaded.emit()


func get_entry(type: String, id: String) -> Dictionary:
	_ensure()
	return library.get_entry(type, id)


func search(query: String, filters: Dictionary = {}) -> Array[Dictionary]:
	_ensure()
	return library.search(query, filters)


func entries(type: String) -> Array[Dictionary]:
	_ensure()
	return library.entries(type)


func homebrew_dir() -> String:
	return HomebrewPack.root_dir()


func _ensure() -> void:
	if library == null:
		reload()


## The library of the `Content` autoload when it exists; otherwise a shared private one, loaded once, so a
## screen also works on its own (and in tests).
static func library_for(from: Node) -> ContentLibrary:
	if from != null and from.is_inside_tree():
		var auto := from.get_tree().root.get_node_or_null("Content")
		if auto != null:
			var lib: Variant = auto.get("library")
			if lib == null:
				auto.call("reload")
				lib = auto.get("library")
			return lib
	if _fallback == null:
		_fallback = ContentLibrary.new()
		var dirs := PackedStringArray([ContentLibrary.SRD_DIR])
		dirs.append_array(HomebrewPack.pack_dirs())
		_fallback.load_dirs(dirs)
	return _fallback


## Forget the private library (after a homebrew save), so the next library_for() loads it again.
static func invalidate_fallback() -> void:
	_fallback = null


static var _fallback: ContentLibrary = null
