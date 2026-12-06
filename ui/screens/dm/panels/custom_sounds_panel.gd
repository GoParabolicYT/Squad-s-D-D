class_name CustomSoundsPanel
extends DmPanel
## "My sounds": music and effects the DM imports from their own PC (game/audio/custom_audio.gd). Import
## sounds… picks .ogg / .mp3 / .wav files (several at once); each becomes an entry with a name, a type
## (Music loops in place of the table's music, Effect plays once on top; guessed from the length) and a
## volume. Play sends it to every PC at the table (AudioTableModule's audio.custom, DM only); "Stop my music"
## hands the music back to the place. The library survives restarts (user://custom_audio/library.json).
## Lives in the DM command center (id "mysounds") and in the table's "Music & SFX" window.

## Takes an audio.custom payload. Defaults to Audio.custom_audio().send; tests set it.
var sink: Callable = Callable()
## The library's folder (tests use their own).
var dir := CustomAudio.DIR
var entries: Array = []
var status: Label
var search: LineEdit
var list: VBoxContainer
var _file: FileDialog
var _busy := false


func _init() -> void:
	super()
	title = "My sounds"


func build() -> void:
	entries = CustomAudio.load_library(dir)
	var top := DmUi.row()
	add_child(top)
	top.add_child(DmUi.button("Import sounds…", open_picker, &"", "Add .ogg, .mp3 or .wav files from this PC"))
	top.add_child(DmUi.button("Stop my music", stop_music, &"", "Back to the table's normal music"))
	search = LineEdit.new()
	search.placeholder_text = "Search"
	search.clear_button_enabled = true
	search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	search.text_changed.connect(func(_t: String) -> void: _rebuild())
	top.add_child(search)
	status = DmUi.small("Music loops instead of the table's music; effects play once. Everyone hears them.")
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(status)
	list = DmUi.column(UiTokens.SPACE_1)
	add_child(DmUi.scroll(list))
	_rebuild()


func open_picker() -> void:
	if _file == null:
		_file = FileDialog.new()
		_file.file_mode = FileDialog.FILE_MODE_OPEN_FILES
		_file.access = FileDialog.ACCESS_FILESYSTEM
		_file.use_native_dialog = true
		_file.filters = PackedStringArray(["*.ogg, *.mp3, *.wav ; Sounds"])
		_file.files_selected.connect(func(paths: PackedStringArray) -> void: import_files(paths))
		add_child(_file)
	_file.popup_centered_ratio(0.6)


## Imports files into the library: on a worker thread (decoding a long song takes a moment), or right away
## with `threaded` false. Returns the problems, one plain sentence each, when done right away.
func import_files(paths: PackedStringArray, threaded: bool = true) -> PackedStringArray:
	if paths.is_empty() or _busy:
		return PackedStringArray()
	if not threaded:
		var results: Array = []
		for p: String in paths:
			results.append(CustomAudio.import_file(p, dir))
		return _imported(results)
	_busy = true
	_say("Importing %d sound%s…" % [paths.size(), "" if paths.size() == 1 else "s"])
	var to_dir := dir
	WorkerThreadPool.add_task(func() -> void:
		var results: Array = []
		for p: String in paths:
			results.append(CustomAudio.import_file(p, to_dir))
		_imported.call_deferred(results))
	return PackedStringArray()


func _imported(results: Array) -> PackedStringArray:
	_busy = false
	var problems := PackedStringArray()
	var added := 0
	for r: Result in results:
		if not r.ok:
			problems.append(r.message)
			continue
		var e: Dictionary = r.value
		if entry_for(String(e["hash"])).is_empty():
			entries.append(e)
			added += 1
	if added > 0:
		CustomAudio.save_library(entries, dir)
	var msg := "Added %d sound%s." % [added, "" if added == 1 else "s"]
	if not problems.is_empty():
		msg += " " + " ".join(problems)
	_say(msg)
	_rebuild()
	return problems


func entry_for(sha: String) -> Dictionary:
	for e: Variant in entries:
		if e is Dictionary and String((e as Dictionary).get("hash", "")) == sha:
			return e
	return {}


## Plays an entry for the table as what it is (music or effect).
func play(entry: Dictionary) -> void:
	_send(CustomAudio.command(entry, String(entry.get("type", "effect"))))
	_say("Playing: %s" % String(entry.get("name", "")))


func stop_music() -> void:
	_send(CustomAudio.command({}, "stop"))
	_say("Back to the table's music.")


func rename(entry: Dictionary, new_name: String) -> void:
	var n := new_name.strip_edges().left(AudioTableModule.MAX_NAME)
	if n.is_empty() or n == String(entry.get("name", "")):
		return
	entry["name"] = n
	CustomAudio.save_library(entries, dir)


func set_type(entry: Dictionary, type: String) -> void:
	entry["type"] = "music" if type == "music" else "effect"
	CustomAudio.save_library(entries, dir)
	_rebuild()


func set_volume(entry: Dictionary, v: float) -> void:
	entry["volume"] = clampf(v, 0.0, 1.0)
	CustomAudio.save_library(entries, dir)


func delete_entry(entry: Dictionary) -> void:
	CustomAudio.delete_file(entry, entries, dir)
	entries.erase(entry)
	CustomAudio.save_library(entries, dir)
	_rebuild()


func _send(payload: Dictionary) -> void:
	var p := sink
	if not p.is_valid():
		var audio := get_node_or_null(^"/root/Audio") if is_inside_tree() else null
		var custom: Variant = audio.call(&"custom_audio") if audio != null and audio.has_method(&"custom_audio") else null
		if custom is Object:
			p = Callable(custom as Object, &"send")
	if p.is_valid():
		p.call(payload)


func _say(text: String) -> void:
	if status != null:
		status.text = text


func _rebuild() -> void:
	if list == null:
		return
	DmUi.clear(list)
	var q := search.text.strip_edges().to_lower() if search != null else ""
	var shown := 0
	for e: Variant in entries:
		var entry: Dictionary = e
		if not q.is_empty() and not String(entry.get("name", "")).to_lower().contains(q):
			continue
		shown += 1
		list.add_child(_row(entry))
	if shown == 0:
		list.add_child(DmUi.empty("No sounds yet. Import sounds… adds music and effects from this PC." if q.is_empty() else "No sound matches that."))


func _row(entry: Dictionary) -> Control:
	var row := DmUi.row()
	var is_music := String(entry.get("type", "")) == "music"
	var play_b := DmUi.button("Play", play.bind(entry))
	row.add_child(play_b)
	if is_music:
		row.add_child(DmUi.flat("Stop", stop_music, "Back to the table's music"))
	var name_edit := LineEdit.new()
	name_edit.text = String(entry.get("name", ""))
	name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_edit.text_submitted.connect(func(t: String) -> void: rename(entry, t))
	name_edit.focus_exited.connect(func() -> void: rename(entry, name_edit.text))
	row.add_child(name_edit)
	var kind := DmUi.flat("Music" if is_music else "Effect", set_type.bind(entry, "effect" if is_music else "music"),
		"Music loops instead of the table's music; an effect plays once. Click to switch.")
	kind.custom_minimum_size.x = 64
	row.add_child(kind)
	var vol := HSlider.new()
	vol.min_value = 0.0
	vol.max_value = 1.0
	vol.step = 0.05
	vol.value = float(entry.get("volume", CustomAudio.DEFAULT_VOLUME))
	vol.custom_minimum_size.x = 80
	vol.tooltip_text = "Volume"
	vol.drag_ended.connect(func(_changed: bool) -> void: set_volume(entry, vol.value))
	row.add_child(vol)
	row.add_child(DmUi.flat("Delete", delete_entry.bind(entry), "Remove it from My sounds"))
	return row
