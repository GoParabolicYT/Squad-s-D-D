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
##   Audio.set_music(&"combat")              # menu, explore, town, dungeon, combat, boss, silence...
##   Audio.set_ambience(["amb.rain_light", "amb.campfire"])
##   Audio.play_sting("sting.victory")       # ducks the music while it plays
##
## At the table (live play) the autoload follows the open table by itself (Store's table_opened): the place
## everyone looks at picks the ambience and the music (AudioPlace, the "places" part of the mix), a fight
## switches to combat music picked by what the party fights, with an intensity layer when it goes badly, and
## the DM's soundboard picks and cues (AudioTableModule events) play on every PC. Between fights the main
## theme comes back now and then as a reprise. Random one-shots ("spots": an owl, a far dog) play on top of
## the ambience beds, around the camera in 3D when there is one.
##
##   Audio.soundboard("sting_thunder")       # the DM's soundboard: to every PC at the table (alone: here)
##   Audio.music_follow(radio)               # the music plays from a 3D speaker instead (null: back)

signal music_changed(state: StringName)
signal ambience_changed(ids: PackedStringArray)
signal played(id: String, path: String)
signal place_changed(place: Dictionary)

const CATALOG_PATH := "res://assets/audio/audio_catalog.json"
const MIX_PATH := "res://assets/audio/audio_mix.json"
const BUS_MUSIC := &"Music"
const BUS_AMBIENCE := &"Ambience"
const BUS_EFFECTS := &"Effects"
const BUS_INTERFACE := &"Interface"
const BUS_DICE := &"Dice"
const SILENCE := &"silence"
const COMBAT := &"combat"
const SILENT_DB := -80.0
const LAYER_SUFFIX := "_hi"
## State roots whose changes can move the table's sound (AudioPlace reads them).
const WATCHED: Array[String] = ["table", "interiors", "combat", "audio", "powers", "calendar", "overland", "heroes"]
const CUE_EVENT := "audio.cue.played"
## Events whose sound the director plays itself (D2-SYS-71): a fight's log lines, map items (fires, traps).
const COMBAT_LOGGED := "combat.log.added"
const TABLE_ITEM := "table.item."
const AUDIO_SET := &"audio.set"
const AUDIO_CUE := &"audio.cue"
## The table helpers are loaded when first needed, never referenced by class name: this autoload must load even
## when some core script it would depend on is broken mid-edit (it then just doesn't follow the table).
const PLACE_PATH := "res://game/audio/audio_place.gd"
const TABLE_PATH := "res://game/audio/audio_table_module.gd"
## The DM's imported sounds (fetch, decode, play): loaded by path like the helpers above.
const CUSTOM_PATH := "res://game/audio/custom_audio.gd"
const CUSTOM_EVENT := "audio.custom.played"
## music_state while the DM's own music plays (play_stream_music).
const CUSTOM := &"custom"

## Multiplies every fade and duck time. Tests make it small.
var time_scale := 1.0
## The music state set last (menu, explore, town, dungeon, combat, boss or silence).
var music_state: StringName = SILENCE
## The file the last one-shot played (the Sound Test shows it).
var last_path := ""
## What the party fights ("undead", "beasts"...; "any" at the table when nothing matches): picks the
## combat music. "" away from the table: the combat state's own track.
var combat_kind := ""
## The realm the party is in ("greenhaven"...): picks that realm's arrangement of a music state.
var region := ""
## The place the table's sound follows (AudioPlace.resolve), {} away from the table.
var place: Dictionary = {}
## The map this PC's screen shows (show_space), "" for the table's place.
var shown_space := ""
## Random spots on top of the ambience (off for the Sound Test and tests that count players).
var spots_enabled := true

var _sounds: Dictionary[String, Dictionary] = {}
var _mix: Dictionary = {}
var _moments: Dictionary = {}
var _streams: Dictionary[String, AudioStream] = {}
var _last_variant: Dictionary[String, int] = {}
var _last_ms: Dictionary[String, int] = {}
var _music: Array[_Channel] = []
var _layer: _Channel
var _intense := false
var _ambience: Dictionary[String, _Channel] = {}
var _one_shots := 0
var _duck_db := 0.0
var _duck_tween: Tween
var _last_track: Dictionary[String, String] = {}
var _last_combat_track := ""
var _started_music := false
var _rng := RandomNumberGenerator.new()
# the music played from a 3D speaker (music_follow)
var _follow: AudioStreamPlayer3D
var _follow_db := 0.0
# reprises of the main theme
var _in_reprise := false
var _last_reprise := ""
var _explore_s := 0.0
var _next_reprise_s := -1.0
var _last_reprise_ms := -1000000
# spots on top of the ambience: bed id -> seconds to the next one
var _spot_wait: Dictionary[String, float] = {}
# the table this PC follows (a StateStore; Object so this autoload never type-checks project classes)
var _store: Object
var _cue_seen := 0
var _refresh_queued := false
var _last_region := ""
var _last_time := ""
var _last_sting_ms := -1000000
var _last_sting_id := ""
var _last_voice_ms := -1000000
var _helpers: Dictionary[String, Object] = {}
var _custom: Object


## One looping player and its fade level (0..1). Volume = base + fade + (music only) the duck.
class _Channel:
	extends RefCounted
	var id := ""
	var player: AudioStreamPlayer
	var base_db := 0.0
	var fade := 0.0
	var is_music := false
	var is_layer := false
	var tween: Tween


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS  # music and fades carry on under a pause menu
	_rng.randomize()
	if _sounds.is_empty():
		load_data()
	ensure_buses()
	if get_parent() != null and get_parent() == get_tree().root and name == "Audio":
		_hook_store.call_deferred()


func _exit_tree() -> void:
	unfollow_store()
	_follow = null
	for ch: _Channel in _music:
		_kill(ch)
	if _layer != null:
		_kill(_layer)
		_layer = null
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


func _process(delta: float) -> void:
	_tick_reprise(delta)
	_tick_spots(delta)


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


## A looping sound attached to a node in 3D, e.g. "amb.grass_rustle" on a hidden creature creeping through tall
## grass: it moves with the node and stops when the node goes. Returns the player (free it to stop early), or
## null for an unknown id.
func play_loop_at(id: String, node: Node3D, volume_db: float = 0.0) -> AudioStreamPlayer3D:
	if not _sounds.has(id) or node == null or not is_instance_valid(node):
		push_warning("Audio: can't loop \"%s\" there" % id)
		return null
	var entry: Dictionary = _sounds[id]
	var stream := _stream(String((entry.get("files", [""]) as Array)[0]), true)
	if stream == null:
		return null
	var sp: Dictionary = _mix.get("spatial", {})
	var p3 := AudioStreamPlayer3D.new()
	p3.name = "loop_" + id.replace(".", "_")
	p3.stream = stream
	p3.bus = StringName(entry.get("bus", BUS_EFFECTS))
	p3.volume_db = float(entry.get("volume_db", 0.0)) + volume_db
	p3.unit_size = float(sp.get("unit_size", 6.0))
	p3.max_distance = float(sp.get("max_distance", 80.0))
	p3.attenuation_filter_cutoff_hz = float(sp.get("filter_cutoff_hz", 9000.0))
	p3.panning_strength = float(sp.get("panning_strength", 0.8))
	node.add_child(p3)
	p3.play(_rng.randf_range(0.0, maxf(0.0, stream.get_length() - 1.0)))
	return p3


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
	if sid == _last_sting_id and Time.get_ticks_msec() - _last_sting_ms < 1000:
		return false  # the same sting from two places at once (the battle screen and the table): play it once
	var entry: Dictionary = _sounds[sid]
	var stream := _pick(sid, entry)
	if stream == null:
		return false
	_last_sting_id = sid
	var p := AudioStreamPlayer.new()
	p.stream = stream
	p.bus = StringName(entry.get("bus", BUS_MUSIC))
	p.volume_db = float(entry.get("volume_db", 0.0))
	p.name = "sting_" + sid.replace(".", "_")
	_last_sting_ms = Time.get_ticks_msec()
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


## A soundboard cue, a sound id or a moment, played here (what every PC does with the DM's cues).
## Soundboard cues are in audio_mix.json "cues": {"sound": id} | {"music": state} | {"ambience": scene}.
func play_cue(cue: String) -> bool:
	var c: Dictionary = _cue(cue)
	if c.has("sound"):
		return play(String(c["sound"]))
	if c.has("music"):
		var state := String(c["music"])
		return set_music(&"explore" if state == "auto" else StringName(state))
	if c.has("ambience"):
		var scene := String(c["ambience"])
		if scene == "auto":
			if is_following():
				refresh_place()
			return true
		return set_ambience_scene(scene)
	if resolve(cue).is_empty():
		push_warning("Audio: no cue called \"%s\"" % cue)
		return false
	return play(cue)


## The DM's soundboard button. At an open table it asks the host, so every PC hears it: a sound becomes an
## audio.cue event; music and ambience become the pick for the place the table is at (audio.set), which also
## reaches players who join later. Away from a table it just plays here.
func soundboard(cue: String) -> bool:
	var c: Dictionary = _cue(cue)
	var store := _store_service()
	var st := _state()
	if store == null or not bool(store.call(&"is_open")) or st.is_empty():
		return play_cue(cue)
	var reg: Variant = store.get("registry")
	if reg is Object and not bool((reg as Object).call(&"has_command", AUDIO_SET)):
		return play_cue(cue)  # a table without the audio module (core/modules.gd): at least the DM hears it
	if c.has("music") or c.has("ambience"):
		var here := shown_space if not shown_space.is_empty() else String(_helper_call(PLACE_PATH, &"space", [st], "*"))
		var payload := {"space": here}
		if c.has("music"):
			payload["music"] = String(c["music"])
			payload["combat"] = bool(_helper_call(PLACE_PATH, &"in_combat", [st], false))
		if c.has("ambience"):
			payload["ambience"] = String(c["ambience"])
		return _request(store, AUDIO_SET, payload)
	var sound_id := String(c.get("sound", cue))
	if resolve(sound_id).is_empty():
		push_warning("Audio: no cue called \"%s\"" % cue)
		return false
	return _request(store, AUDIO_CUE, {"cue": sound_id})


# ------------------------------------------------------------------------------------------------- music

## Crossfades to the music for a state: menu, explore, town (also tavern), dungeon, combat, boss or
## silence. The same state again changes nothing. Returns false for a state the mix doesn't know.
func set_music(state: StringName) -> bool:
	var states: Dictionary = _mix.get("music_states", {})
	if not states.has(String(state)):
		push_warning("Audio: no music state \"%s\"" % state)
		return false
	if state == music_state and (state == SILENCE or not _music.is_empty()) and not _in_reprise:
		return true
	_start_state(state)
	return true


## Crossfades to a stream the DM imported (CustomAudio) as the music: music_state becomes CUSTOM until
## set_music (or the table's place, once the DM stops it) picks a state again.
func play_stream_music(id: String, stream: AudioStream, volume_db: float = 0.0) -> void:
	var fades: Dictionary = _mix.get("crossfade", {})
	_fade_out_music(float(fades.get("music_out_s", 2.5)) * time_scale)
	_in_reprise = false
	music_state = CUSTOM
	var ch := _Channel.new()
	ch.id = id
	ch.is_music = true
	ch.base_db = volume_db
	ch.player = AudioStreamPlayer.new()
	ch.player.stream = stream
	ch.player.bus = BUS_MUSIC
	ch.player.name = "music_custom"
	ch.player.volume_db = SILENT_DB
	add_child(ch.player)
	ch.player.play()
	_music.append(ch)
	_fade_to(ch, 1.0, float(fades.get("music_s", 3.0)) * time_scale, false)
	_started_music = true
	music_changed.emit(music_state)


## The DM's imported sounds on this PC (game/audio/custom_audio.gd), made when first needed; null when that
## script can't load right now.
func custom_audio() -> Object:
	if _custom == null and ResourceLoader.exists(CUSTOM_PATH):
		var script := load(CUSTOM_PATH) as GDScript
		if script != null and script.can_instantiate():
			_custom = script.new()
			_custom.set(&"director", self)
	return _custom


## The sound id of the music playing now ("" in silence).
func music_track() -> String:
	return _music.back().id if not _music.is_empty() else ""


## The tracks a state can play here: the combat kind's for a fight, the realm's arrangement, or the state's.
func tracks_for(state: StringName) -> Array:
	var states: Dictionary = _mix.get("music_states", {})
	var tracks: Array = states.get(String(state), [])
	if state == COMBAT and not combat_kind.is_empty():
		var kinds: Dictionary = (_mix.get("combat_kinds", {}) as Dictionary).get("music", {})
		if kinds.has(combat_kind):
			tracks = kinds[combat_kind]
	elif not region.is_empty():
		var by_region: Dictionary = (_mix.get("region_music", {}) as Dictionary).get(region, {})
		if by_region.has(String(state)):
			tracks = by_region[String(state)]
	var out: Array = []
	for t: Variant in tracks:
		if _sounds.has(String(t)):
			out.append(String(t))
	return out if not out.is_empty() else (states.get(String(state), []) as Array)


## What the party fights; switches the combat track when a fight is on and the new kind has other music.
func set_combat_kind(kind: String) -> void:
	if kind == combat_kind:
		return
	combat_kind = kind
	if music_state == COMBAT and not _music.is_empty() and not tracks_for(COMBAT).has(music_track()):
		_start_state(COMBAT)


## The realm the party is in; its own arrangement of the current state takes over when there is one.
func set_region(id: String) -> void:
	if id == region:
		return
	region = id
	if music_state != SILENCE and music_state != COMBAT and not _music.is_empty() and not _in_reprise \
			and not tracks_for(music_state).has(music_track()):
		_start_state(music_state)


## The intensity layer of the combat track (low hit points, the boss's turn): fades in or out.
func set_music_intensity(on: bool) -> void:
	if on == _intense:
		return
	_intense = on
	if _layer != null:
		var fades: Dictionary = _mix.get("crossfade", {})
		_fade_to(_layer, 1.0 if on else 0.0, float(fades.get("layer_s", 1.5)) * time_scale, false)


func is_intense() -> bool:
	return _intense


## Plays one of the main theme's reprises once (solo, night, travel, fiddle), then goes back to the state's
## music. Never in a fight, on the menu or in silence. `id` "" picks one (never the last one again).
func play_reprise(id: String = "") -> bool:
	var cfg: Dictionary = _mix.get("reprise", {})
	if _in_reprise or not (String(music_state) in (cfg.get("states", []) as Array)):
		return false
	var pool: Array[String] = []
	for t: Variant in cfg.get("tracks", []):
		if _sounds.has(String(t)) and String(t) != _last_reprise:
			pool.append(String(t))
	if not id.is_empty():
		pool.clear()
		if _sounds.has(id):
			pool.append(id)
	if pool.is_empty():
		return false
	var pick_id := pool[_rng.randi_range(0, pool.size() - 1)]
	var fades: Dictionary = _mix.get("crossfade", {})
	_fade_out_music(float(fades.get("music_out_s", 2.5)) * time_scale)
	var ch := _start_loop(pick_id, true, 0.0)
	if ch == null:
		return false
	_music.append(ch)
	_fade_to(ch, 1.0, float(fades.get("music_s", 3.0)) * time_scale, false)
	_in_reprise = true
	_last_reprise = pick_id
	_last_reprise_ms = Time.get_ticks_msec()
	_explore_s = 0.0
	_next_reprise_s = -1.0
	var length := ch.player.stream.get_length()
	if DisplayServer.get_name() == "headless":
		# nothing mixes without an audio device, so "finished" would never come: end it on time
		get_tree().create_timer(maxf(length * minf(time_scale, 1.0), 0.05)).timeout.connect(_reprise_done.bind(ch))
	else:
		ch.player.finished.connect(_reprise_done.bind(ch))
	music_changed.emit(music_state)
	return true


func in_reprise() -> bool:
	return _in_reprise


## Plays the music from a speaker in a 3D scene (the menu cabin's radio) instead of everywhere at once; null
## gives it back. The speaker keeps its bus and its volume_db as an offset; fades, crossfades and ducking
## carry over. Intensity layers stay quiet while a speaker plays (it has one stream).
func music_follow(player: AudioStreamPlayer3D) -> void:
	if player == _follow:
		return
	if _follow != null and is_instance_valid(_follow):
		_follow.stop()
		if _follow.tree_exiting.is_connected(_on_follow_gone):
			_follow.tree_exiting.disconnect(_on_follow_gone)
	_follow = player
	if player != null:
		_follow_db = player.volume_db
		player.tree_exiting.connect(_on_follow_gone)
	for ch: _Channel in _music:
		_apply(ch)
	if _layer != null:
		_apply(_layer)


func music_follower() -> AudioStreamPlayer3D:
	return _follow if _follow != null and is_instance_valid(_follow) else null


func _on_follow_gone() -> void:
	music_follow(null)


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
	var changed := false
	for id: String in _ambience.keys():
		if not keep.has(id):
			_fade_to(_ambience[id], 0.0, t, true)
			_ambience.erase(id)
			_spot_wait.erase(id)
			changed = true
	for id: String in keep:
		if _ambience.has(id):
			continue
		var ch := _start_loop(id, false, -1.0)
		if ch != null:
			_ambience[id] = ch
			_fade_to(ch, 1.0, t, false)
			changed = true
	if changed or ids.is_empty():
		ambience_changed.emit(PackedStringArray(_ambience.keys()))


## A named set of layers from audio_mix.json ("tavern", "storm", "camp_night"...).
func set_ambience_scene(scene: String) -> bool:
	var scenes: Dictionary = _mix.get("ambience_scenes", {})
	if not scenes.has(scene):
		push_warning("Audio: no ambience scene \"%s\"" % scene)
		return false
	set_ambience(scene_ids(scene))
	return true


## The layers of an ambience scene ([] for an unknown one).
func scene_ids(scene: String) -> Array[String]:
	var ids: Array[String] = []
	for v: Variant in (_mix.get("ambience_scenes", {}) as Dictionary).get(scene, []):
		ids.append(String(v))
	return ids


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


# ------------------------------------------------------------------------------------------- the table

## Follows a table's state (a StateStore: its "changed" and "events_applied" signals): the place picks the
## ambience and music, fights switch the music, and the DM's cues play here. The autoload does this by
## itself when the Store service opens a table; tests and the demo call it directly.
func follow_store(store: Object) -> void:
	unfollow_store()
	if store == null or not store.has_signal(&"changed") or not store.has_signal(&"events_applied"):
		return
	_store = store
	store.connect(&"changed", _on_store_changed)
	store.connect(&"events_applied", _on_store_events)
	_cue_seen = int(_helper_call(TABLE_PATH, &"cue_n", [_state()], 0))
	_last_region = ""
	_last_time = ""
	refresh_place()


func unfollow_store() -> void:
	if _store != null and is_instance_valid(_store):
		if _store.is_connected(&"changed", _on_store_changed):
			_store.disconnect(&"changed", _on_store_changed)
		if _store.is_connected(&"events_applied", _on_store_events):
			_store.disconnect(&"events_applied", _on_store_events)
	_store = null
	place = {}
	combat_kind = ""
	region = ""
	_intense = false
	shown_space = ""


func is_following() -> bool:
	return _store != null and is_instance_valid(_store)


## The map this PC's screen shows ("" = the table's place, InteriorModule.view_for). SpaceDirector calls this
## when it swaps the shown map, instead of setting the ambience itself: this director is the only one that
## writes music and ambience (D2-SYS-72), so two writers can't crossfade against each other.
func show_space(map_id: String) -> void:
	if map_id == shown_space:
		return
	shown_space = map_id
	if is_following() and not _refresh_queued:
		_refresh_queued = true
		refresh_place.call_deferred()


## Works out the place again and moves the music and ambience to it (with crossfades; nothing changes when
## it is the same). Called on every relevant state change (batched to once a frame).
func refresh_place() -> void:
	_refresh_queued = false
	var st := _state()
	if st.is_empty():
		return
	var resolved: Variant = _helper_call(PLACE_PATH, &"resolve", [st, _mix, shown_space], {})
	if not (resolved is Dictionary) or (resolved as Dictionary).is_empty():
		return
	var p: Dictionary = resolved
	place = p
	var picked: Variant = _helper_call(TABLE_PATH, &"pick", [st, String(p["space"])], {})
	var pick: Dictionary = picked if picked is Dictionary else {}
	for part: String in ["ambience", "music", "combat_music"]:
		if not pick.has(part):
			pick[part] = ""
	region = String(p["region"])  # the realm's arrangements; the music moves below
	var scene := String(pick["ambience"]) if not String(pick["ambience"]).is_empty() else String(p["ambience"])
	var ids := scene_ids(scene)
	if scene != "silence":  # the DM's Silence button means silence, rain or not
		for w: String in weather_ids(String(p["weather"]), float(p["weather_intensity"]), bool(p["outdoor"])):
			if not ids.has(w):
				ids.append(w)
	set_ambience(ids)
	var want := ""
	if bool(p["combat"]):
		var kind := String(p["combat_kind"]) if not String(p["combat_kind"]).is_empty() else "any"
		set_combat_kind(kind)
		want = String(pick["combat_music"]) if not String(pick["combat_music"]).is_empty() else String(COMBAT)
		set_music_intensity(bool(p["intense"]))
		# the fight's intro sting, unless one just played (the ambush sting, say)
		var quiet_ms := Time.get_ticks_msec() - _last_sting_ms
		if music_state != StringName(want) and has_sound("sting.combat_" + kind) and quiet_ms > 1500:
			play_sting("sting.combat_" + kind)
	else:
		set_music_intensity(false)
		want = String(pick["music"]) if not String(pick["music"]).is_empty() else String(p["music"])
	if want.is_empty() or not (_mix.get("music_states", {}) as Dictionary).has(want):
		want = "explore"
	var mine: Variant = _helper_call(TABLE_PATH, &"custom_music", [st], {})
	if mine is Dictionary and not (mine as Dictionary).is_empty() and custom_audio() != null:
		_custom.call(&"want_music", mine)  # the DM's own music plays over the place's until they stop it
	elif _in_reprise and String(music_state) == want:
		pass  # a reprise of the main theme is playing for this state: let it finish
	elif want == String(music_state) and not _music.is_empty() and not tracks_for(music_state).has(music_track()):
		_start_state(music_state)  # same state, but this realm (or fight) has its own music for it
	else:
		set_music(StringName(want))
	# the main theme comes back on arrival in a new realm and at dawn
	var reg := String(p["region"])
	if not bool(p["combat"]):
		if not _last_region.is_empty() and not reg.is_empty() and reg != _last_region:
			play_reprise()
		elif _last_time == "night" and String(p["time"]) == "day":
			play_reprise()
	if not reg.is_empty():
		_last_region = reg
	_last_time = String(p["time"])
	place_changed.emit(p)


## The weather layers for a kind of weather (PowersModule): rain on the roof indoors, heavy rain above
## `heavy_at` intensity... from audio_mix.json "weather".
func weather_ids(kind: String, intensity: float, outdoor: bool) -> Array[String]:
	var out: Array[String] = []
	var w: Dictionary = (_mix.get("weather", {}) as Dictionary).get(kind, {})
	if w.is_empty():
		return out
	var key := "outdoor" if outdoor else "indoor"
	if intensity >= float(w.get("heavy_at", 2.0)) and w.has("heavy_" + key):
		key = "heavy_" + key
	for id: Variant in w.get(key, []):
		if _sounds.has(String(id)):
			out.append(String(id))
	return out


func _on_store_changed(path: String) -> void:
	var root := path.get_slice("/", 0)
	if not (root in WATCHED) or _refresh_queued:
		return
	_refresh_queued = true
	refresh_place.call_deferred()


func _on_store_events(evts: Array) -> void:
	var rested := false
	var moments: Array[String] = []   # fire and traps: each at most once a batch
	for e: Variant in evts:
		var o: Object = e
		if o == null:
			continue
		var t := String(o.get("type"))
		var raw: Variant = o.get("payload")
		var payload: Dictionary = raw if raw is Dictionary else {}
		if t == CUSTOM_EVENT:
			if custom_audio() != null and String(payload.get("type", "")) == "effect":
				_custom.call(&"play_effect", payload)
			continue
		if t == CUE_EVENT:
			var n := int(payload.get("n", 0))
			if n > _cue_seen:
				_cue_seen = n
				play_cue(String(payload.get("cue", "")))
			continue
		if _is_replay(o):
			continue  # undo and redo replay a change: no cries, flames or traps again
		if _is_long_rest(o, t, payload):
			rested = true
		elif t == COMBAT_LOGGED and payload.get("entry") is Dictionary:
			_on_fight_line(payload["entry"])
		elif t.begins_with(TABLE_ITEM) and _here(String(payload.get("map", ""))):
			var m := _table_moment(t, payload)
			if not m.is_empty() and not moments.has(m):
				moments.append(m)
	if moments.has("fire.ignite"):
		moments.erase("fire.extinguish")   # a fire spreading and one burning out in the same step
	for m: String in moments:
		play(m)
	if rested:
		play_reprise()   # once, however many heroes rested in this batch


## What a map item change sounds like (D2-SYS-71): a fire lit or put out (FireModule "fires"), a trap going off
## (TrapModule "traps" turning "sprung"). "" for anything else.
func _table_moment(t: String, payload: Dictionary) -> String:
	var coll := String(payload.get("coll", ""))
	if coll == "fires":
		if t == TABLE_ITEM + "added":
			return "fire.ignite"
		if t == TABLE_ITEM + "removed":
			return "fire.extinguish"
	elif coll == "traps" and t == TABLE_ITEM + "changed":
		var after: Variant = payload.get("after", {})
		if after is Dictionary and bool((after as Dictionary).get("sprung", false)):
			return String(_helper_call(PLACE_PATH, &"trap_moment",
				[_state(), String(payload.get("map", "")), String(payload.get("id", ""))], "trap.snare"))
	return ""


## Is a map the one this PC hears? (a fire on a map nobody here looks at stays quiet)
func _here(map_id: String) -> bool:
	return place.is_empty() or map_id.is_empty() or String(place.get("space", "")) == map_id


## A fight's log line (CombatModule "combat.log.added"): the creatures' voices from audio_mix.json
## "creature_voices" (a cry when the fight starts, on attacking, on being hurt, on dying) and the victory or
## defeat sting when it ends. Every PC works out the same from its own copy: chances come from the line's id.
func _on_fight_line(entry: Dictionary) -> void:
	if bool(entry.get("secret", false)):
		return
	var cfg: Dictionary = _mix.get("creature_voices", {})
	var st := _state()
	var kind := String(entry.get("kind", ""))
	var line_id := String(entry.get("id", ""))
	if kind == "start":
		var opening: Variant = _helper_call(PLACE_PATH, &"main_voice_set", [st, cfg], {})
		if opening is Dictionary:
			_voice(opening, "start", line_id, cfg)
		return
	if kind == "end":
		var how := String(_helper_call(PLACE_PATH, &"fight_outcome", [st], ""))
		if how == "won":
			play(&"encounter.victory")
		elif how == "lost":
			play(&"encounter.defeat")
		return
	var fx: Dictionary = entry.get("fx", {}) if entry.get("fx") is Dictionary else {}
	var fx_kind := String(fx.get("kind", ""))
	var target := String(fx.get("target", entry.get("target", "")))
	var text := String(entry.get("text", ""))
	if kind == "reveal" and not target.is_empty():
		# hidden creatures break cover (an ambush): the first of them cries out
		var revealed: Variant = _helper_call(PLACE_PATH, &"voice_set", [st, target, cfg], {})
		if revealed is Dictionary:
			_voice(revealed, "start", line_id, cfg)
		return
	if not target.is_empty() and (text.contains(" drops") or text.contains(" dies")):
		var dying: Variant = _helper_call(PLACE_PATH, &"voice_set", [st, target, cfg], {})
		if dying is Dictionary and _voice(dying, "death", line_id, cfg):
			return
	if fx_kind in ["hit", "crit", "miss"]:
		var attacker := String(fx.get("attacker", entry.get("actor", "")))
		var by: Variant = _helper_call(PLACE_PATH, &"voice_set", [st, attacker, cfg], {}) if not attacker.is_empty() else {}
		if by is Dictionary and _voice(by, "attack", line_id, cfg):
			return
		if fx_kind != "miss" and not target.is_empty():
			var hurt: Variant = _helper_call(PLACE_PATH, &"voice_set", [st, target, cfg], {})
			if hurt is Dictionary:
				_voice(hurt, "hurt", line_id, cfg)


## Plays one of a voice set's sounds for `role` (start, attack, hurt, death), with that role's chance (from
## the line id, so every PC agrees) and a short gap between voices (deaths always speak).
func _voice(vset: Dictionary, role: String, line_id: String, cfg: Dictionary) -> bool:
	var ids: Array = vset.get(role, []) if vset.get(role) is Array else []
	if ids.is_empty():
		return false
	var chance := float((cfg.get("chance", {}) as Dictionary).get(role, 1.0))
	var roll := float(absi(hash(line_id + role)) % 1000) / 1000.0
	if roll >= chance:
		return false
	var now := Time.get_ticks_msec()
	if role != "death" and now - _last_voice_ms < int(float(cfg.get("gap_s", 1.2)) * 1000.0):
		return false
	var pick := String(ids[absi(hash(line_id)) % ids.size()])
	if not play(pick, null, float(cfg.get("volume_db", -3.0))):
		return false
	_last_voice_ms = now
	return true


func _is_replay(o: Object) -> bool:
	for field: String in ["undoes", "redoes"]:
		var v: Variant = o.get(field)
		if v is String and not (v as String).is_empty():
			return true
	return false


## A long rest, as CharacterModule records it: a sheet change whose "what" says "<name> took a long rest" (one per
## hero; a rest waiting for the DM's approval says "Asked the DM: ..." and doesn't count). Undo and redo don't count.
func _is_long_rest(o: Object, t: String, payload: Dictionary) -> bool:
	if _is_replay(o):
		return false
	if t.begins_with("character.rest"):
		return String(payload.get("kind", "")) in ["long", "long_rest"]
	var what := String(payload.get("what", ""))
	return t.begins_with("character.") and what.contains("took a long rest") and not what.begins_with("Asked the DM")


func _state() -> Dictionary:
	if _store == null or not is_instance_valid(_store):
		return {}
	var s: Variant = _store.get("state")
	return s if s is Dictionary else {}


func _hook_store() -> void:
	var store := _store_service()
	if store == null or not store.has_signal(&"table_opened") or not store.has_signal(&"table_closed"):
		return
	if not store.is_connected(&"table_opened", _on_table_opened):
		store.connect(&"table_opened", _on_table_opened)
		store.connect(&"table_closed", _on_table_closed)
	if bool(store.call(&"is_open")):
		_on_table_opened()


func _on_table_opened() -> void:
	var store := _store_service()
	var seat: Variant = store.get("seat") if store != null else null
	if seat is Object and is_instance_valid(seat):
		var st: Variant = (seat as Object).get("store")
		if st is Object:
			follow_store(st)


func _on_table_closed() -> void:
	unfollow_store()


## Calls a static function of a table helper script (AudioPlace, AudioTableModule), or gives `fallback` when
## the script can't be loaded right now.
func _helper_call(path: String, method: StringName, args: Array, fallback: Variant) -> Variant:
	if not _helpers.has(path):
		var obj: Object = null
		var script: GDScript = null
		if ResourceLoader.exists(path):
			script = load(path) as GDScript
		if script != null and script.can_instantiate():
			obj = script.new()
		_helpers[path] = obj
	var helper: Object = _helpers[path]
	if helper == null or not helper.has_method(method):
		return fallback
	return helper.callv(method, args)


func _store_service() -> Node:
	return get_node_or_null(^"/root/Store") if is_inside_tree() else null


func _request(store: Node, type: StringName, payload: Dictionary) -> bool:
	var r: Variant = store.call(&"request", type, payload)
	return r is Object and bool((r as Object).get("ok"))


## A soundboard cue as {"sound"} | {"music"} | {"ambience"}: the mix's "cues", or "amb_<scene>" /
## "music_<state>" for any scene or state ({} for a plain sound id or moment).
func _cue(cue: String) -> Dictionary:
	var c: Variant = (_mix.get("cues", {}) as Dictionary).get(cue, null)
	if c is Dictionary:
		return c
	if cue.begins_with("amb_") and (_mix.get("ambience_scenes", {}) as Dictionary).has(cue.substr(4)):
		return {"ambience": cue.substr(4)}
	if cue.begins_with("music_") and (_mix.get("music_states", {}) as Dictionary).has(cue.substr(6)):
		return {"music": cue.substr(6)}
	return {}


# ----------------------------------------------------------------------------------------- reprises, spots

func _tick_reprise(delta: float) -> void:
	var cfg: Dictionary = _mix.get("reprise", {})
	if _in_reprise or cfg.is_empty() or not (String(music_state) in (cfg.get("states", []) as Array)) or _music.is_empty():
		_explore_s = 0.0 if music_state == COMBAT else _explore_s
		return
	if _next_reprise_s < 0.0:
		var span: Array = cfg.get("every_s", [1200, 2400])
		_next_reprise_s = _rng.randf_range(float(span[0]), float(span[1]))
	_explore_s += delta
	if _explore_s >= _next_reprise_s:
		play_reprise()


func _reprise_done(ch: _Channel) -> void:
	if not _in_reprise or _music.is_empty() or _music.back() != ch:
		return
	_in_reprise = false
	_start_state(music_state)


func _tick_spots(delta: float) -> void:
	if not spots_enabled or _ambience.is_empty():
		return
	var all: Dictionary = _mix.get("ambience_spots", {})
	for bed: String in _ambience:
		var cfg: Variant = all.get(bed)
		if not (cfg is Dictionary):
			continue
		var c: Dictionary = cfg
		var span: Array = c.get("every_s", [12, 40])
		if not _spot_wait.has(bed):
			_spot_wait[bed] = _rng.randf_range(float(span[0]), float(span[1]))
			continue
		_spot_wait[bed] -= delta
		if _spot_wait[bed] > 0.0:
			continue
		_spot_wait[bed] = _rng.randf_range(float(span[0]), float(span[1]))
		var spots: Array = []
		for s: Variant in c.get("spots", []):
			if _sounds.has(String(s)):
				spots.append(String(s))
		if not spots.is_empty():
			_play_spot(String(spots[_rng.randi_range(0, spots.size() - 1)]), c)


## A spot somewhere around the listener: in 3D around the camera when there is one, else flat and a bit quieter.
func _play_spot(id: String, cfg: Dictionary) -> void:
	var gain := _rng.randf_range(-5.0, 0.0)
	var cam: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	if cam != null:
		var dist: Array = cfg.get("distance_m", [12, 40])
		var a := _rng.randf_range(0.0, TAU)
		var r := _rng.randf_range(float(dist[0]), float(dist[1]))
		play_sfx(id, cam.global_position + Vector3(cos(a) * r, _rng.randf_range(0.0, 4.0), sin(a) * r), gain)
	else:
		play_sfx(id, null, gain - 3.0)


# ----------------------------------------------------------------------------------------------- helpers

func _start_state(state: StringName) -> void:
	var fades: Dictionary = _mix.get("crossfade", {})
	var fade_in := float(fades.get("music_s", 3.0))
	if not _started_music:
		fade_in = float(fades.get("music_first_s", 2.0))  # app launch: a gentle start from silence
	_fade_out_music(float(fades.get("music_out_s", 2.5)) * time_scale)
	_in_reprise = false
	music_state = state
	var tracks := tracks_for(state)
	if not tracks.is_empty():
		var id := _choose(state, tracks)
		var ch := _start_loop(id, true, 0.0)
		if ch != null:
			_music.append(ch)
			_fade_to(ch, 1.0, fade_in * time_scale, false)
			_started_music = true
			var layer_id := id + LAYER_SUFFIX
			if _sounds.has(layer_id):
				_layer = _start_loop(layer_id, true, 0.0)
				if _layer != null:
					_layer.is_layer = true
					_layer.player.name = "layer_" + layer_id.replace(".", "_")
					if _intense:
						_fade_to(_layer, 1.0, fade_in * time_scale, false)
	music_changed.emit(state)


## A track for the state: never the one it played last (nor the last fight's track, for fights).
func _choose(state: StringName, tracks: Array) -> String:
	var last: String = _last_combat_track if state == COMBAT else String(_last_track.get(String(state), ""))
	var pool: Array = []
	for t: Variant in tracks:
		if String(t) != last:
			pool.append(String(t))
	if pool.is_empty():
		pool = tracks
	var id := String(pool[_rng.randi_range(0, pool.size() - 1)])
	_last_track[String(state)] = id
	if state == COMBAT:
		_last_combat_track = id
	return id


func _fade_out_music(seconds: float) -> void:
	for ch: _Channel in _music:
		_fade_to(ch, 0.0, seconds, true)
	_music.clear()
	if _layer != null:
		_fade_to(_layer, 0.0, seconds, true)
		_layer = null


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
	if _layer != null:
		_apply(_layer)


func _apply(ch: _Channel) -> void:
	if ch.player == null or not is_instance_valid(ch.player):
		return
	# equal-power-ish fade curve: sounds even to the ear across the crossfade
	var g := sin(clampf(ch.fade, 0.0, 1.0) * PI * 0.5)
	var vol := ch.base_db + (linear_to_db(g) if g > 0.0001 else SILENT_DB)
	if ch.is_music:
		vol += _duck_db
	var follow := ch.is_music and _follow != null and is_instance_valid(_follow)
	ch.player.volume_db = SILENT_DB if follow else maxf(vol, SILENT_DB)
	if follow and not ch.is_layer and (_music.is_empty() or ch == _music.back()):
		if _follow.stream != ch.player.stream or not _follow.playing:
			_follow.stream = ch.player.stream
			_follow.play(ch.player.get_playback_position())
		_follow.volume_db = maxf(vol + _follow_db, SILENT_DB)


func _kill(ch: _Channel) -> void:
	if ch.is_music and not ch.is_layer and _follow != null and is_instance_valid(_follow) and _music.is_empty():
		_follow.stop()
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
