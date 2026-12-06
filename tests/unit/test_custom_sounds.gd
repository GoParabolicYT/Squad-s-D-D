extends TestCase
## The DM's own sounds ("My sounds", game/audio/custom_audio.gd): importing music and effects, playing them
## for the table (AudioTableModule's audio.custom, DM only), a player's PC fetching the file by hash and
## playing it when it arrives, and music that replaces the table's music until the DM stops it.
## Fixtures are tiny WAV files written here, byte by byte.

## Stands in for the net layer's asset transfer on a player's PC (request / path_for / ready).
class FakeAssets:
	extends RefCounted
	signal ready(asset_hash: String)
	var asked: Array[String] = []
	var files: Dictionary = {}

	func request(asset_hash: String) -> void:
		asked.append(asset_hash)

	func path_for(asset_hash: String) -> String:
		return String(files.get(asset_hash, ""))

	func arrive(asset_hash: String, path: String) -> void:
		files[asset_hash] = path
		ready.emit(asset_hash)


var dm_store: StateStore
var director: AudioDirector
var other: AudioDirector
var lib := ""
var src := ""
var now_ms := 100000


func _registry() -> ActionRegistry:
	var reg := Modules.registry()
	if not reg.has_event(AudioTableModule.CHANGED):
		AudioTableModule.register(reg)
	return reg


func _fresh_state() -> Dictionary:
	var st := Modules.initial_state()
	if not st.has(AudioTableModule.ROOT):
		AudioTableModule.initial(st)
	return st


func run(type: StringName, payload: Dictionary, actor: String = "dm", role: StringName = CommandContext.DM) -> Result:
	return dm_store.dispatch(Command.create(type, payload), CommandContext.new(actor, role, 1000))


func _director(folder: String) -> AudioDirector:
	var d := AudioDirector.new()
	d.time_scale = 0.01
	d.spots_enabled = false
	tree.root.add_child(d)
	var c: CustomAudio = d.custom_audio()
	c.dir = folder
	c.clock = func() -> int: return now_ms
	return d


func before_each() -> void:
	var stamp := Time.get_ticks_usec()
	lib = "user://test_custom_audio_%d/" % stamp
	src = "user://test_custom_src_%d/" % stamp
	DirAccess.make_dir_recursive_absolute(src)
	dm_store = StateStore.new(_registry(), _fresh_state())
	director = _director(lib)
	now_ms = 100000


func after_each() -> void:
	director.unfollow_store()
	director.queue_free()
	if other != null:
		other.unfollow_store()
		other.queue_free()
		other = null
	for d: String in [lib, src, lib + "player/"]:
		_wipe(d)
	await wait_frames(2)


func _wipe(d: String) -> void:
	var da := DirAccess.open(d)
	if da == null:
		return
	for f: String in da.get_files():
		da.remove(f)
	for sub: String in da.get_directories():
		_wipe(d + sub + "/")
	DirAccess.remove_absolute(d)


## A mono 8-bit PCM WAV of `seconds` (a quiet tone, so two lengths never share a hash).
func wav(file_name: String, seconds: float, rate: int = 8000) -> String:
	var n := int(seconds * rate)
	var b := StreamPeerBuffer.new()
	b.put_data("RIFF".to_ascii_buffer())
	b.put_u32(36 + n)
	b.put_data("WAVEfmt ".to_ascii_buffer())
	b.put_u32(16)
	b.put_u16(1)      # PCM
	b.put_u16(1)      # mono
	b.put_u32(rate)
	b.put_u32(rate)   # bytes a second
	b.put_u16(1)      # block align
	b.put_u16(8)      # bits
	b.put_data("data".to_ascii_buffer())
	b.put_u32(n)
	var pcm := PackedByteArray()
	pcm.resize(n)
	for i in n:
		pcm[i] = 128 + int(20.0 * sin(float(i) * 0.3))
	b.put_data(pcm)
	var path := src + file_name
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(b.data_array)
	f.close()
	return path


func _import(path: String) -> Dictionary:
	var r := CustomAudio.import_file(path, lib)
	assert_ok(r)
	return r.value if r.ok else {}


# ------------------------------------------------------------------------------------------------ library

func test_the_decoders_exist_in_this_godot() -> void:
	assert_true(ClassDB.class_has_method(&"AudioStreamOggVorbis", &"load_from_file"))
	assert_true(ClassDB.class_has_method(&"AudioStreamWAV", &"load_from_file"))
	assert_true(&"data" in ClassDB.class_get_property_list(&"AudioStreamMP3").map(func(p: Dictionary) -> StringName: return StringName(p["name"])))


func test_import_makes_a_library_entry_with_the_right_type() -> void:
	var hit := _import(wav("door knock.wav", 0.2))
	assert_eq(String(hit["type"]), "effect", "short: an effect")
	assert_eq(String(hit["name"]), "door knock", "named after the file")
	assert_true(FileAccess.file_exists(lib + String(hit["hash"]) + ".wav"), "copied in by its sha256")
	var song := _import(wav("long song.wav", 46.0))
	assert_eq(String(song["type"]), "music", "over 45 s: music")
	assert_true(CustomAudio.save_library([hit, song], lib))
	var back := CustomAudio.load_library(lib)
	assert_eq(back.size(), 2, "the library survives a restart")
	assert_eq(String((back[1] as Dictionary)["type"]), "music")
	var panel := CustomSoundsPanel.new()
	panel.dir = lib
	tree.root.add_child(panel)
	panel.setup(null)
	assert_eq(panel.entries.size(), 2, "the panel lists the library")
	panel.set_type(panel.entries[0], "music")
	assert_eq(String((CustomAudio.load_library(lib)[0] as Dictionary)["type"]), "music", "the DM can change the type")
	panel.delete_entry(panel.entries[0])
	assert_eq(CustomAudio.load_library(lib).size(), 1)
	assert_false(FileAccess.file_exists(lib + String(hit["hash"]) + ".wav"), "deleting removes the copy")
	panel.queue_free()


func test_a_too_big_or_broken_file_is_rejected() -> void:
	var path := wav("big.wav", 0.5)
	var r := CustomAudio.import_file(path, lib, 1000)
	assert_err(r, &"too_big")
	assert_true(r.message.contains("too big"), "a plain message")
	var junk := src + "broken.wav"
	var f := FileAccess.open(junk, FileAccess.WRITE)
	f.store_string("this is not a sound at all")
	f.close()
	assert_err(CustomAudio.import_file(junk, lib), &"broken")
	var text := src + "notes.txt"
	f = FileAccess.open(text, FileAccess.WRITE)
	f.store_string("hello")
	f.close()
	assert_err(CustomAudio.import_file(text, lib), &"bad_kind")
	var panel := CustomSoundsPanel.new()
	panel.dir = lib
	tree.root.add_child(panel)
	panel.setup(null)
	var problems := panel.import_files(PackedStringArray([junk, wav("ok.wav", 0.1)]), false)
	assert_eq(problems.size(), 1, "one problem, said plainly")
	assert_eq(panel.entries.size(), 1, "the good one is still added")
	assert_true(panel.status.text.contains("broken.wav"))
	panel.queue_free()


# ------------------------------------------------------------------------------------------------ the table

func test_playing_sends_a_cue_with_the_hash() -> void:
	var hit := _import(wav("hit.wav", 0.2))
	var panel := CustomSoundsPanel.new()
	panel.dir = lib
	var sent: Array = []
	panel.sink = func(p: Dictionary) -> void: sent.append(p)
	tree.root.add_child(panel)
	panel.setup(null)
	panel.entries.append(hit)
	panel.play(hit)
	assert_eq(sent.size(), 1)
	var p: Dictionary = sent[0]
	assert_eq(String(p["hash"]), String(hit["hash"]))
	assert_eq(String(p["type"]), "effect")
	assert_eq(String(p["ext"]), "wav")
	var r := run(AudioTableModule.CUSTOM, p)
	assert_ok(r)
	var e: GameEvent = r.value[0]
	assert_eq(String(e.payload["hash"]), String(hit["hash"]), "the cue carries the hash")
	assert_true(dm_store.registry.is_ambient(AudioTableModule.CUSTOM_PLAYED), "chatter: undo steps over it")
	assert_true(AssetRef.find_all(dm_store.state).has(String(hit["hash"])), "the asset transfer shares it")
	assert_true(AssetRef.find_sources(dm_store.state).has(String(hit["hash"])), "from the DM's own copy")
	panel.stop_music()
	assert_eq(String((sent[1] as Dictionary)["type"]), "stop")
	panel.queue_free()


func test_a_player_cannot_send_the_cue() -> void:
	var hit := _import(wav("hit.wav", 0.2))
	assert_err(run(AudioTableModule.CUSTOM, CustomAudio.command(hit, "effect"), "p1", CommandContext.PLAYER), &"dm_only")
	assert_err(run(AudioTableModule.CUSTOM, CustomAudio.command(hit, "music"), "p1", CommandContext.PLAYER), &"dm_only")
	assert_ok(run(AudioTableModule.CUSTOM, CustomAudio.command(hit, "music")))
	assert_err(run(AudioTableModule.CUSTOM, {"type": "stop"}, "p1", CommandContext.PLAYER), &"dm_only")
	assert_err(run(AudioTableModule.CUSTOM, {"type": "effect", "hash": "../../x", "ext": "wav"}), &"bad_sound")
	assert_err(run(AudioTableModule.CUSTOM, {"type": "effect", "hash": String(hit["hash"]), "ext": "exe"}), &"bad_sound")


func test_a_player_pc_fetches_the_file_and_plays_it_when_it_arrives() -> void:
	var hit := _import(wav("hit.wav", 0.2))
	var song := _import(wav("song.wav", 46.0))
	var player_store := StateStore.new(_registry(), dm_store.state.duplicate(true))
	director.follow_store(dm_store)
	other = _director(lib + "player/")
	var fake := FakeAssets.new()
	var theirs: CustomAudio = other.custom_audio()
	theirs.assets = fake
	other.follow_store(player_store)
	var heard: Array = []
	theirs.played.connect(func(h: String, t: String) -> void: heard.append([h, t]))
	var r := run(AudioTableModule.CUSTOM, CustomAudio.command(hit, "effect"))
	assert_ok(r)
	assert_eq(String((director.custom_audio() as CustomAudio).last_played.get("hash", "")), String(hit["hash"]), "the DM hears it at once")
	assert_ok(player_store.apply_events(r.value))
	assert_has(fake.asked, String(hit["hash"]), "the player's PC asks for the file by hash")
	assert_true(heard.is_empty(), "nothing to play yet")
	now_ms += 1000
	fake.arrive(String(hit["hash"]), lib + String(hit["hash"]) + ".wav")
	assert_eq(heard, [[String(hit["hash"]), "effect"]], "played once it arrived")
	# an effect that turns up long after its moment is skipped
	var other_hit := _import(wav("late.wav", 0.3))
	r = run(AudioTableModule.CUSTOM, CustomAudio.command(other_hit, "effect"))
	assert_ok(player_store.apply_events(r.value))
	now_ms += 5000
	fake.arrive(String(other_hit["hash"]), lib + String(other_hit["hash"]) + ".wav")
	assert_eq(heard.size(), 1, "more than 3 s late: skipped")
	# music that arrives late still starts
	r = run(AudioTableModule.CUSTOM, CustomAudio.command(song, "music"))
	assert_ok(player_store.apply_events(r.value))
	await wait_frames(2)
	assert_has(fake.asked, String(song["hash"]))
	assert_ne(other.music_state, AudioDirector.CUSTOM, "not before it's here")
	now_ms += 20000
	fake.arrive(String(song["hash"]), lib + String(song["hash"]) + ".wav")
	assert_eq(other.music_state, AudioDirector.CUSTOM, "late music starts when it arrives")
	assert_eq(director.music_state, AudioDirector.CUSTOM, "and the DM's plays too")


func test_music_replaces_music_and_stop_restores_it_and_effects_do_not_stop_it() -> void:
	var hit := _import(wav("hit.wav", 0.2))
	var song := _import(wav("song.wav", 46.0))
	director.follow_store(dm_store)
	assert_ok(run(TableModule.MAP_CREATE, {"id": "m", "name": "Cellar", "cols": 8, "rows": 8, "ambient": "dim",
		"environment": "day_clear", "activate": true}))
	await wait_frames(2)
	var before := director.music_state
	assert_ne(before, AudioDirector.CUSTOM)
	assert_ok(run(AudioTableModule.CUSTOM, CustomAudio.command(song, "music")))
	await wait_frames(2)
	assert_eq(director.music_state, AudioDirector.CUSTOM, "the DM's music replaces the table's")
	assert_true(director.music_track().begins_with("custom."))
	assert_ok(run(AudioTableModule.CUSTOM, CustomAudio.command(hit, "effect")))
	await wait_frames(2)
	assert_eq(director.music_state, AudioDirector.CUSTOM, "an effect plays on top")
	assert_ok(run(AudioTableModule.CUSTOM, {"type": "stop"}))
	await wait_frames(2)
	assert_eq(director.music_state, before, "stop hands the music back")
	assert_true(AudioTableModule.custom_music(dm_store.state).is_empty())
	assert_ok(run(AudioTableModule.CUSTOM, CustomAudio.command(song, "music")))
	await wait_frames(2)
	assert_eq(director.music_state, AudioDirector.CUSTOM)
	assert_ok(run(AudioTableModule.SET, {"space": "m", "music": "tension"}))
	await wait_frames(2)
	assert_eq(director.music_state, &"tension", "a DJ pick ends the DM's music too")


func test_my_sounds_is_a_panel_next_to_the_dj() -> void:
	assert_true(DmPanelRegistry.has(&"mysounds"))
	var p := DmPanelRegistry.make(&"mysounds")
	assert_true(p is CustomSoundsPanel)
	p.free()
