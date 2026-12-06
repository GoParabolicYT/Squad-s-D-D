class_name HelpPrefs
extends RefCounted
## What each person chose about help, kept on their own PC (user://help.cfg): hints on or off, which tours
## they've finished or skipped, and the hints they asked never to see again. Never synced, never in a save.
## An empty `path` keeps everything in memory (tests and previews).

const PATH := "user://help.cfg"

var path := PATH
var hints_on := true
var tours_done := PackedStringArray()
var muted := PackedStringArray()


func _init(file_path: String = PATH) -> void:
	path = file_path


func load_prefs() -> void:
	if path.is_empty() or not FileAccess.file_exists(path):
		return
	var cfg := ConfigFile.new()
	if cfg.load(path) != OK:
		return
	hints_on = bool(cfg.get_value("help", "hints_on", true))
	tours_done = PackedStringArray(cfg.get_value("help", "tours_done", PackedStringArray()))
	muted = PackedStringArray(cfg.get_value("help", "muted", PackedStringArray()))


func save_prefs() -> void:
	if path.is_empty():
		return
	var cfg := ConfigFile.new()
	cfg.set_value("help", "hints_on", hints_on)
	cfg.set_value("help", "tours_done", tours_done)
	cfg.set_value("help", "muted", muted)
	cfg.save(path)


func tour_done(id: String) -> bool:
	return tours_done.has(id)


func mark_tour(id: String) -> void:
	if not tours_done.has(id):
		tours_done.append(id)
		save_prefs()


func mute(hint_id: String) -> void:
	if not muted.has(hint_id):
		muted.append(hint_id)
		save_prefs()


func set_hints(on: bool) -> void:
	hints_on = on
	save_prefs()
