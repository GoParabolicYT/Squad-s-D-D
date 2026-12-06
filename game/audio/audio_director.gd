class_name AudioDirector
extends Node
## Lantern's sound: music states with crossfades, layered ambience, one-shot effects (flat or placed in
## 3D), interface sounds, and stings that duck the music. Meant to run as the autoload `Audio`; tests and
## the Sound Test screen make their own, so nothing here relies on being an autoload.
##
## Everything it plays is data:
## - assets/audio/audio_catalog.json lists every sound (built by tools/audio/build_audio.py);
## - assets/audio/audio_mix.json holds the buses, fade and duck times, the music-state map and the
##   game-moment map ("dice.land" -> "dice.settle"), so callers name moments or ids, never files.
##
##   Audio.play(&"dice.land", die_node)      # a moment or a sound id; a Node3D or Vector3 places it in 3D
##   Audio.play_ui("ui.click")
##   Audio.set_music(&"combat")              # menu, explore, town, dungeon, combat, boss, silence
##   Audio.set_ambience(["amb.rain_light", "amb.campfire"])
##   Audio.play_sting("sting.victory")       # ducks the music while it plays

signal music_changed(state: StringName)
signal ambience_changed(ids: PackedStringArray)
signal played(id: String, path: String)

const CATALOG_PATH := "res://assets/audio/audio_catalog.json"
const MIX_PATH := "res://assets/audio/audio_mix.json"
const BUS_MUSIC := &"Music"
const BUS_AMBIENCE := &"Ambience"
const BUS_EFFECTS := &"Effects"
const BUS_INTERFACE := &"Interface"
const BUS_DICE := &"Dice"
const SILENCE := &"silence"
const SILENT_DB := -80.0

## Multiplies every fade and duck time. Tests make it small.
var time_scale := 1.0
## The music state set last (menu, explore, town, dungeon, combat, boss or silence).
var music_state: StringName = SILENCE
## The file the last one-shot played (the Sound Test shows it).
var last_path := ""

var _sounds: Dictionary[String, Dictionary] = {}
var _mix: Dictionary = {}
var _moments: Dictionary = {}
var _streams: Dictionary[String, AudioStream] = {}
var _last_variant: Dictionary[String, int] = {}
var _last_ms: Dictionary[String, int] = {}
var _music: Array[_Channel] = []
var _ambience: Dictionary[String, _Channel] = {}
var _one_shots := 0
var _duck_db := 0.0
var _duck_tween: Tween
var _explore_turn := 0
var _started_music := false
var _rng := RandomNumberGenerator.new()


## One looping player and its fade level (0..1). Volume = base + fade + (music only) the duck.
class _Channel:
	extends RefCounted
	var id := ""
	var player: AudioStreamPlayer
	var base_db := 0.0
	var fade := 0.0
	var is_music := false
	var tween: Tween


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS  # music and fades carry on under a pause menu
	if _sounds.is_empty():
		load_data()
	ensure_buses()


func _exit_tree() -> void:
	for ch: _Channel in _music:
		_kill(ch)
	for id: String in _ambience:
		_kill(_ambience[id])
	_music.clear()
	_ambience.clear()
	# Release every stream now: a sound still playing at quit would otherwise outlive the audio server
	# ("resources still in use at exit").
	for c: Node in get_children():
		if c is AudioStreamPlayer:
			(c as AudioStreamPlayer).stop()
			(c as AudioStreamPlayer).stream = null
		elif c is AudioStreamPlayer3D:
			(c as AudioStreamPlayer3D).stop()
			(c as AudioStreamPlayer3D).stream = null
	_streams.clear()


## Reads the catalog and the mix. Returns false (and logs why) when either is missing or broken.
func load_data(catalog_path: String = CATALOG_PATH, mix_path: String = MIX_PATH) -> bool:
	var catalog: Variant = _read_json(catalog_path)
	var mix_data: Variant = _read_json(mix_path)
	if not (catalog is Dictionary) or not (mix_data is Dictionary):
		return false
	_sounds.clear()
	for entry: Variant in (catalog as Dictionary).get("sounds", []):
		if entry is Dictionary:
			var e: Dictionary = entry
			_sounds[String(e.get("id", ""))] = e
	_mix = mix_data
	_moments = _mix.get("moments", {})
	return true


## Every sound id in the catalog, optionally only one category ("ui", "dice", "music", "ambience"...).
func sound_ids(category: String = "") -> PackedStringArray:
	var out := PackedStringArray()
	for id: String in _sounds:
		if category.is_empty() or String(_sounds[id].get("category", "")) == category:
			out.append(id)
	out.sort()
	return out


func has_sound(id: String) -> bool:
	return _sounds.has(id)


## The catalog entry for a sound id (empty when unknown).
func sound(id: String) -> Dictionary:
	return _sounds.get(id, {})


## The mix settings (audio_mix.json).
func mix() -> Dictionary:
	return _mix


## Game-moment names ("dice.land", "combat.crit"...) from audio_mix.json.
func moment_names() -> PackedStringArray:
	var out := PackedStringArray()
	for k: Variant in _moments:
		out.append(String(k))
	out.sort()
	return out


## The sound ids a moment or id stands for (a moment can layer several).
func resolve(what: String) -> PackedStringArray:
	if _moments.has(what):
		var target: Variant = _moments[what]
		if target is String:
			return PackedStringArray([target])
		if target is Array:
			return PackedStringArray(target as Array)
	if _sounds.has(what):
		return PackedStringArray([what])
	return PackedStringArray()


# ------------------------------------------------------------------------------------------------ buses

## Makes the buses Lantern mixes through (Music, Ambience, Effects, Interface, and Dice inside Effects),
## keeping any that the Settings service already made, and puts a gentle limiter on Master.
func ensure_buses() -> void:
	# Settings may set volumes before this node's _ready (autoloads start in order), so load on demand.
	if _mix.is_empty():
		load_data()
	for b: Variant in _mix.get("buses", []):
		if not (b is Dictionary):
			continue
		var bd: Dictionary = b
		var bus_name := StringName(bd.get("name", ""))
		var idx := AudioServer.get_bus_index(bus_name)
		if idx == -1:
			idx = AudioServer.bus_count
			AudioServer.add_bus(idx)
			AudioServer.set_bus_name(idx, bus_name)
			AudioServer.set_bus_volume_db(idx, float(bd.get("volume_db", 0.0)))
		var parent := StringName(bd.get("parent", "Master"))
		var p_idx := AudioServer.get_bus_index(parent)
		if p_idx != -1 and p_idx < idx:
			AudioServer.set_bus_send(idx, parent)
	var lim: Dictionary = _mix.get("master_limiter", {})
	if lim.is_empty():
		return
	for i in range(AudioServer.get_bus_effect_count(0)):
		if AudioServer.get_bus_effect(0, i) is AudioEffectHardLimiter:
			return
	var fx := AudioEffectHardLimiter.new()
	fx.ceiling_db = float(lim.get("ceiling_db", -1.0))
	fx.pre_gain_db = float(lim.get("pre_gain_db", 0.0))
	fx.release = float(lim.get("release_s", 0.1))
	AudioServer.add_bus_effect(0, fx)


## Volume of a bus as a 0..1 slider value (what Settings stores). 0 mutes the bus.
func set_bus_volume_linear(bus: StringName, value: float) -> void:
	var idx := AudioServer.get_bus_index(bus)
	if idx == -1:
		ensure_buses()
		idx = AudioServer.get_bus_index(bus)
	if idx == -1:
		push_warning("Audio: there's no bus called %s" % bus)
		return
	var v := clampf(value, 0.0, 1.0)
	AudioServer.set_bus_mute(idx, v <= 0.001)
	AudioServer.set_bus_volume_db(idx, linear_to_db(maxf(v, 0.001)))


func get_bus_volume_linear(bus: StringName) -> float:
	var idx := AudioServer.get_bus_index(bus)
	if idx == -1:
		return 0.0
	if AudioServer.is_bus_mute(idx):
		return 0.0
	return db_to_linear(AudioServer.get_bus_volume_db(idx))


## Silences everything (Master) without touching any bus levels.
func mute_all(muted: bool) -> void:
	AudioServer.set_bus_mute(0, muted)


func is_muted() -> bool:
	return AudioServer.is_bus_mute(0)


# ---------------------------------------------------------------------------------------------- one-shots

## Plays a game moment ("dice.land") or a sound id ("dice.settle"). `where` is null (flat), a Vector3 or a
## Node3D (placed in 3D there). Stings duck the music; loops are refused (use set_music / set_ambience).
func play(what: String, where: Variant = null, volume_db: float = 0.0) -> bool:
	var ids := resolve(what)
	if ids.is_empty():
		push_warning("Audio: no sound or moment called \"%s\"" % what)
		return false
	var any := false
	for id: String in ids:
		var cat := String(_sounds[id].get("category", ""))
		if cat == "sting":
			any = play_sting(id) or any
		elif bool(_sounds[id].get("loop", false)):
			push_warning("Audio: \"%s\" loops; use set_music or set_ambience" % id)
		else:
			any = play_sfx(id, where, volume_db) or any
	return any


## A one-shot effect: a random variant (never the same one twice running) at a slightly random pitch.
func play_sfx(id: String, where: Variant = null, volume_db: float = 0.0) -> bool:
	if not _sounds.has(id):
		var ids := resolve(id)
		if ids.size() == 1 and ids[0] != id:
			return play_sfx(ids[0], where, volume_db)
		push_warning("Audio: no sound called \"%s\"" % id)
		return false
	var entry: Dictionary = _sounds[id]
	var voices: Dictionary = _mix.get("voices", {})
	var now := Time.get_ticks_msec()
	var min_gap := int(float(voices.get("min_interval_s", 0.03)) * 1000.0)
	if _last_ms.has(id) and now - _last_ms[id] < min_gap:
		return false  # the same sound twice in one instant only phases and gets louder
	if _one_shots >= int(voices.get("max_one_shots", 32)):
		return false
	var stream := _pick(id, entry)
	if stream == null:
		return false
	_last_ms[id] = now
	var pv := float(entry.get("pitch_variation", 0.0))
	var pitch := 1.0 + _rng.randf_range(-pv, pv)
	var vol := float(entry.get("volume_db", 0.0)) + volume_db
	var bus := StringName(entry.get("bus", BUS_EFFECTS))
	var node: Node
	if where is Vector3 or where is Node3D:
		var p3 := AudioStreamPlayer3D.new()
		var sp: Dictionary = _mix.get("spatial", {})
		p3.stream = stream
		p3.bus = bus
		p3.volume_db = vol
		p3.pitch_scale = pitch
		p3.unit_size = float(sp.get("unit_size", 6.0))
		p3.max_distance = float(sp.get("max_distance", 80.0))
		p3.attenuation_filter_cutoff_hz = float(sp.get("filter_cutoff_hz", 9000.0))
		p3.panning_strength = float(sp.get("panning_strength", 0.8))
		add_child(p3)
		var pos: Vector3 = where if where is Vector3 else (where as Node3D).global_position
		p3.global_position = pos
		p3.finished.connect(_one_shot_done.bind(p3))
		if not _start_one_shot(p3, stream):
			p3.play()
		node = p3
	else:
		var p := AudioStreamPlayer.new()
		p.stream = stream
		p.bus = bus
		p.volume_db = vol
		p.pitch_scale = pitch
		add_child(p)
		p.finished.connect(_one_shot_done.bind(p))
		if not _start_one_shot(p, stream):
			p.play()
		node = p
	node.name = "sfx_" + id.replace(".", "_")
	_one_shots += 1
	return true


## An interface sound (always flat, on the Interface bus as the catalog says).
func play_ui(id: String) -> bool:
	return play_sfx(id, null)


## A short musical phrase over the music, which ducks under it and comes back.
func play_sting(id: String) -> bool:
	var ids := resolve(id)
	if ids.is_empty():
		push_warning("Audio: no sting called \"%s\"" % id)
		return false
	var sid := ids[0]
	var entry: Dictionary = _sounds[sid]
	var stream := _pick(sid, entry)
	if stream == null:
		return false
	var p := AudioStreamPlayer.new()
	p.stream = stream
	p.bus = StringName(entry.get("bus", BUS_MUSIC))
	p.volume_db = float(entry.get("volume_db", 0.0))
	p.name = "sting_" + sid.replace(".", "_")
	add_child(p)
	p.finished.connect(_one_shot_done.bind(p))
	if not _start_one_shot(p, stream):
		p.play()
	_one_shots += 1
	var duck: Dictionary = _mix.get("ducking", {})
	var length := stream.get_length()
	var attack := float(duck.get("attack_s", 0.25)) * time_scale
	var release := float(duck.get("release_s", 1.5)) * time_scale
	var hold := maxf(0.0, length * minf(time_scale, 1.0) - attack - release * 0.5)
	if _duck_tween != null:
		_duck_tween.kill()
	_duck_tween = create_tween()
	_duck_tween.tween_method(_set_duck, _duck_db, float(duck.get("sting_db", -12.0)), maxf(attack, 0.001))
	_duck_tween.tween_interval(hold)
	_duck_tween.tween_method(_set_duck, float(duck.get("sting_db", -12.0)), 0.0, maxf(release, 0.001))
	return true


## How far the music is ducked right now, in dB (0 = not at all).
func duck_db() -> float:
	return _duck_db


# ------------------------------------------------------------------------------------------------- music

## Crossfades to the music for a state: menu, explore, town (also tavern), dungeon, combat, boss or
## silence. The same state again changes nothing. Returns false for a state the mix doesn't know.
func set_music(state: StringName) -> bool:
	var states: Dictionary = _mix.get("music_states", {})
	if not states.has(String(state)):
		push_warning("Audio: no music state \"%s\"" % state)
		return false
	if state == music_state and (state == SILENCE or not _music.is_empty()):
		return true
	var tracks: Array = states[String(state)]
	var fades: Dictionary = _mix.get("crossfade", {})
	var fade_in := float(fades.get("music_s", 3.0))
	if not _started_music:
		fade_in = float(fades.get("music_first_s", 2.0))  # app launch: a gentle start from silence
	var fade_out := float(fades.get("music_out_s", 2.5))
	for ch: _Channel in _music:
		_fade_to(ch, 0.0, fade_out * time_scale, true)
	_music.clear()
	music_state = state
	if not tracks.is_empty():
		var id := String(tracks[_explore_turn % tracks.size()])
		if tracks.size() > 1:
			_explore_turn += 1
		var ch := _start_loop(id, true, 0.0)
		if ch != null:
			_music.append(ch)
			_fade_to(ch, 1.0, fade_in * time_scale, false)
			_started_music = true
	music_changed.emit(state)
	return true


## The sound id of the music playing now ("" in silence).
func music_track() -> String:
	return _music[0].id if not _music.is_empty() else ""


# ---------------------------------------------------------------------------------------------- ambience

## Crossfades the ambience to exactly these layers (sound ids like "amb.rain_light"). Layers already
## playing carry on untouched; an empty list fades everything out.
func set_ambience(ids: Array[String]) -> void:
	var fades: Dictionary = _mix.get("crossfade", {})
	var t := float(fades.get("ambience_s", 2.5)) * time_scale
	var keep: Dictionary[String, bool] = {}
	for id: String in ids:
		if _sounds.has(id):
			keep[id] = true
		else:
			push_warning("Audio: no ambience called \"%s\"" % id)
	for id: String in _ambience.keys():
		if not keep.has(id):
			_fade_to(_ambience[id], 0.0, t, true)
			_ambience.erase(id)
	for id: String in keep:
		if _ambience.has(id):
			continue
		var ch := _start_loop(id, false, -1.0)
		if ch != null:
			_ambience[id] = ch
			_fade_to(ch, 1.0, t, false)
	ambience_changed.emit(PackedStringArray(_ambience.keys()))


## A named set of layers from audio_mix.json ("tavern", "storm", "camp_night"...).
func set_ambience_scene(scene: String) -> bool:
	var scenes: Dictionary = _mix.get("ambience_scenes", {})
	if not scenes.has(scene):
		push_warning("Audio: no ambience scene \"%s\"" % scene)
		return false
	var ids: Array[String] = []
	for v: Variant in scenes[scene]:
		ids.append(String(v))
	set_ambience(ids)
	return true


func ambience_ids() -> PackedStringArray:
	return PackedStringArray(_ambience.keys())


## Fades out music and ambience and stops every one-shot.
func stop_all() -> void:
	set_music(SILENCE)
	set_ambience([] as Array[String])
	for c: Node in get_children():
		if (c is AudioStreamPlayer or c is AudioStreamPlayer3D) and String(c.name).begins_with("sfx_"):
			c.queue_free()
	_one_shots = 0


# ----------------------------------------------------------------------------------------------- helpers

func _read_json(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		push_error("Audio: %s is missing; rebuild it with tools/audio/build_audio.py" % path)
		return null
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if parsed == null:
		push_error("Audio: %s isn't valid JSON" % path)
	return parsed


func _pick(id: String, entry: Dictionary) -> AudioStream:
	var files: Array = entry.get("files", [])
	if files.is_empty():
		return null
	var i := 0
	if files.size() > 1:
		i = _rng.randi_range(0, files.size() - 2)
		if i >= _last_variant.get(id, -1):
			i += 1  # skip the variant that played last time
	_last_variant[id] = i
	var path := String(files[i])
	last_path = path
	played.emit(id, path)
	return _stream(path, bool(entry.get("loop", false)))


func _stream(path: String, loop: bool) -> AudioStream:
	if _streams.has(path):
		return _streams[path]
	var res: Resource = ResourceLoader.load(path)
	var stream: AudioStream = res as AudioStream
	if stream == null:
		push_warning("Audio: couldn't load %s" % path)
		return null
	# the .import files flag loops already; this keeps loops right even if one was reimported without it
	if stream is AudioStreamOggVorbis:
		(stream as AudioStreamOggVorbis).loop = loop
	_streams[path] = stream
	return stream


func _start_loop(id: String, is_music: bool, from: float) -> _Channel:
	if not _sounds.has(id):
		push_warning("Audio: no sound called \"%s\"" % id)
		return null
	var entry: Dictionary = _sounds[id]
	var stream := _pick(id, entry)
	if stream == null:
		return null
	var ch := _Channel.new()
	ch.id = id
	ch.is_music = is_music
	ch.base_db = float(entry.get("volume_db", 0.0))
	ch.player = AudioStreamPlayer.new()
	ch.player.stream = stream
	ch.player.bus = StringName(entry.get("bus", BUS_MUSIC if is_music else BUS_AMBIENCE))
	ch.player.name = ("music_" if is_music else "amb_") + id.replace(".", "_")
	ch.player.volume_db = SILENT_DB
	add_child(ch.player)
	# ambience starts somewhere random in its loop so a scene never sounds the same twice
	var start := from if from >= 0.0 else _rng.randf_range(0.0, maxf(0.0, stream.get_length() - 1.0))
	ch.player.play(start)
	return ch


func _fade_to(ch: _Channel, target: float, seconds: float, free_after: bool) -> void:
	if ch.tween != null:
		ch.tween.kill()
	ch.tween = create_tween()
	ch.tween.tween_method(_set_fade.bind(ch), ch.fade, target, maxf(seconds, 0.001))
	if free_after:
		ch.tween.tween_callback(_kill.bind(ch))


func _set_fade(value: float, ch: _Channel) -> void:
	ch.fade = value
	_apply(ch)


func _set_duck(value: float) -> void:
	_duck_db = value
	for ch: _Channel in _music:
		_apply(ch)


func _apply(ch: _Channel) -> void:
	if ch.player == null or not is_instance_valid(ch.player):
		return
	# equal-power-ish fade curve: sounds even to the ear across the crossfade
	var g := sin(clampf(ch.fade, 0.0, 1.0) * PI * 0.5)
	var vol := ch.base_db + (linear_to_db(g) if g > 0.0001 else SILENT_DB)
	if ch.is_music:
		vol += _duck_db
	ch.player.volume_db = maxf(vol, SILENT_DB)


func _kill(ch: _Channel) -> void:
	if ch.tween != null:
		ch.tween.kill()
		ch.tween = null
	if ch.player != null and is_instance_valid(ch.player):
		ch.player.stop()
		ch.player.queue_free()
	ch.player = null


## Without an audio device (headless runs: the tests, a dedicated host) nothing mixes, so a one-shot's
## playback would never finish and would outlive the audio server at quit. There the sound is skipped and
## its node freed after the sound's length, as if it had played. True when it handled the sound.
func _start_one_shot(node: Node, stream: AudioStream) -> bool:
	if DisplayServer.get_name() != "headless":
		return false
	if is_inside_tree():
		get_tree().create_timer(maxf(stream.get_length(), 0.05)).timeout.connect(_one_shot_done.bind(node))
	else:
		_one_shot_done.call_deferred(node)
	return true


func _one_shot_done(node: Node) -> void:
	_one_shots = maxi(0, _one_shots - 1)
	node.queue_free()
