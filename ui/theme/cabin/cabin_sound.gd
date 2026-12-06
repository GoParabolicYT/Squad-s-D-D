class_name CabinSound
extends Node
## What the cabin sounds like (ui/theme/cabin/cabin_scene.gd), all of it placed in the room: the menu music playing
## from the old radio on the mantel (through a small speaker's band: its own bus, CabinRadio, sending to Music),
## the fire crackling in the corner, crickets out in the dark beyond the glass (muffled, as through a window), a
## faint wind in the trees, and now and then a tawny owl far off down the slope.
##
## The music: Audio.music_follow(radio) plays the director's music from the radio instead of everywhere at once.
## Until the director has that call, this node does the same itself: it moves the director's music players to a
## muted bus and plays their stream, in step and at their volume, from the radio (the prototype the call replaces).

const RADIO_BUS := &"CabinRadio"
const MUTED_BUS := &"CabinMuted"
const RADIO_DB := -1.0
const CATALOG := "res://assets/audio/audio_catalog.json"
const OWL_WAIT := Vector2(16.0, 42.0)
const OWL_RATE := 16000

var radio: AudioStreamPlayer3D
var fire: AudioStreamPlayer3D
var crickets: AudioStreamPlayer3D
var wind: AudioStreamPlayer3D
var owl: AudioStreamPlayer3D
var active := false
var follows_director := false   # true when Audio.music_follow did the work

var _borrowed: Array[AudioStreamPlayer] = []
var _owl_wait := 0.0
var _rng := RandomNumberGenerator.new()
var _made_buses: Array[StringName] = []
var _catalog: Dictionary = {}
var _owl_task := -1
var _owl_made: AudioStreamWAV


func _init() -> void:
	name = "Sound"
	_rng.randomize()


## Places the sounds (cabin units): the radio from the decor, the fire from the hearth, the night outside.
func build(scene: CabinScene) -> void:
	var u := CabinScene.UNIT
	_ensure_bus(RADIO_BUS, &"Music", false)
	_ensure_bus(MUTED_BUS, &"Master", true)
	radio = _player("Radio", scene.decor.radio_point if scene.decor != null else Vector3(2.0, 1.5, -2.0) * u, RADIO_BUS, 4.0, RADIO_DB)
	radio.max_db = 3.0
	radio.panning_strength = 0.6
	fire = _player("Fire", scene.hearth.to_room(Vector3(0, 0.3, CabinHearth.FRONT - 0.3)) * u, &"Ambience", 2.5, -3.0)
	fire.stream = _stream("amb.campfire")
	var window := CabinRoom.window_centre()
	crickets = _player("Crickets", (window + Vector3(0.2, 0.3, -6.0)) * u, &"Ambience", 6.0, -5.0)
	crickets.stream = _stream("amb.forest_night")
	_muffle(crickets, 2600.0)
	wind = _player("Wind", (window + Vector3(-2.5, 3.0, -9.0)) * u, &"Ambience", 6.0, -20.0)
	wind.stream = _stream("amb.mountain_wind")
	_muffle(wind, 1800.0)
	owl = _player("Owl", Vector3(-14.0, 9.0, -34.0) * u, &"Ambience", 10.0, -9.0)
	_muffle(owl, 2200.0)
	_owl_wait = _rng.randf_range(6.0, 14.0)
	_owl_task = WorkerThreadPool.add_task(_make_owl, false, "Cabin owl")   # made off the main thread: no hitch


func _player(node_name: String, at: Vector3, bus: StringName, unit_m: float, db: float) -> AudioStreamPlayer3D:
	var p := AudioStreamPlayer3D.new()
	p.name = node_name
	p.position = at
	p.bus = bus
	p.unit_size = unit_m * CabinScene.UNIT
	p.volume_db = db
	p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	p.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
	p.set_meta(&"base_db", db)
	add_child(p)
	return p


## Through the glass: the farther, the duller.
static func _muffle(p: AudioStreamPlayer3D, cutoff: float) -> void:
	p.attenuation_filter_cutoff_hz = cutoff
	p.attenuation_filter_db = -18.0


## Starts or stops everything (the cabin shown or hidden).
func set_active(value: bool) -> void:
	if value == active:
		return
	active = value
	if value:
		for p: AudioStreamPlayer3D in [fire, crickets, wind]:
			if p.stream != null:
				p.play(_rng.randf_range(0.0, maxf(0.0, p.stream.get_length() - 1.0)))
		_take_music()
	else:
		for p: AudioStreamPlayer3D in [fire, crickets, wind, owl]:
			p.stop()
		_release_music()


func _process(delta: float) -> void:
	if not active:
		return
	if not follows_director:
		_mirror_music()
	_owl_wait -= delta
	if _owl_wait <= 0.0:
		_owl_wait = _rng.randf_range(OWL_WAIT.x, OWL_WAIT.y)
		if owl.stream == null:
			if _owl_task >= 0 and WorkerThreadPool.is_task_completed(_owl_task):
				WorkerThreadPool.wait_for_task_completion(_owl_task)
				_owl_task = -1
				owl.stream = _owl_made
			if owl.stream == null:
				return
		owl.pitch_scale = _rng.randf_range(0.94, 1.05)
		owl.play()


func _exit_tree() -> void:
	set_active(false)
	if _owl_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_owl_task)
		_owl_task = -1
	for b: StringName in _made_buses:
		var i := AudioServer.get_bus_index(b)
		if i >= 0:
			AudioServer.remove_bus(i)
	_made_buses.clear()


# ------------------------------------------------------------------------------------------------ the music

func _take_music() -> void:
	var audio := get_node_or_null(^"/root/Audio")
	if audio != null and audio.has_method(&"music_follow"):
		audio.call(&"music_follow", radio)
		follows_director = true
	else:
		follows_director = false
		_mirror_music()


func _release_music() -> void:
	var audio := get_node_or_null(^"/root/Audio")
	if follows_director and audio != null and audio.has_method(&"music_follow"):
		audio.call(&"music_follow", null)
	follows_director = false
	for p: AudioStreamPlayer in _borrowed:
		if is_instance_valid(p):
			p.bus = &"Music"
	_borrowed.clear()
	if radio != null:
		radio.stop()


## The prototype of Audio.music_follow: the director's music players go quiet (a muted bus) and the radio plays
## the current one's stream, in step, at its volume (so its fades and ducking carry over).
func _mirror_music() -> void:
	var audio := get_node_or_null(^"/root/Audio")
	if audio == null or not audio.has_method(&"music_track"):
		return
	var current_name := "music_" + String(audio.call(&"music_track")).replace(".", "_")
	var current: AudioStreamPlayer = null
	for c: Node in audio.get_children():
		var p := c as AudioStreamPlayer
		if p == null or not String(p.name).begins_with("music_"):
			continue
		if p.bus != MUTED_BUS:
			p.bus = MUTED_BUS
			_borrowed.append(p)
		if String(p.name) == current_name and p.playing:
			current = p
	if current == null:
		if radio.playing:
			radio.stop()
		return
	if radio.stream != current.stream or not radio.playing:
		radio.stream = current.stream
		radio.play(current.get_playback_position())
	radio.volume_db = current.volume_db + RADIO_DB


# ------------------------------------------------------------------------------------------------ buses and streams

## A bus made for the cabin: the radio's (a small speaker: no deep bass, no sparkle) or a muted one.
func _ensure_bus(bus: StringName, send: StringName, muted: bool) -> void:
	if AudioServer.get_bus_index(bus) >= 0:
		return
	AudioServer.add_bus()
	var i := AudioServer.bus_count - 1
	AudioServer.set_bus_name(i, bus)
	AudioServer.set_bus_send(i, send if AudioServer.get_bus_index(send) >= 0 else &"Master")
	AudioServer.set_bus_mute(i, muted)
	if not muted:
		var hp := AudioEffectHighPassFilter.new()
		hp.cutoff_hz = 190.0
		hp.resonance = 0.6
		AudioServer.add_bus_effect(i, hp)
		var lp := AudioEffectLowPassFilter.new()
		lp.cutoff_hz = 5200.0
		lp.resonance = 0.55
		AudioServer.add_bus_effect(i, lp)
		var eq := AudioEffectEQ6.new()
		eq.set_band_gain_db(2, 1.5)   # 1 kHz: the little speaker's honk, gently
		eq.set_band_gain_db(0, -2.0)
		AudioServer.add_bus_effect(i, eq)
	_made_buses.append(bus)


## A looping sound from the catalog, by id (through the Audio director's list when it is there).
func _stream(id: String) -> AudioStream:
	var entry: Dictionary = {}
	var audio := get_node_or_null(^"/root/Audio")
	if audio != null and audio.has_method(&"sound"):
		entry = audio.call(&"sound", id)
	if entry.is_empty():
		if _catalog.is_empty():
			_catalog = _read_catalog()
		entry = _catalog.get(id, {})
	var files: Array = entry.get("files", [])
	if files.is_empty() or not ResourceLoader.exists(String(files[0])):
		return null
	var s := load(String(files[0])) as AudioStream
	var ogg := s as AudioStreamOggVorbis
	if ogg != null:
		ogg.loop = true
	return s


static func _read_catalog() -> Dictionary:
	var out: Dictionary = {}
	var data: Variant = JsonUtil.read_file(CATALOG).value_or({})
	var list: Array = []
	if data is Dictionary:
		var d: Dictionary = data
		var sounds: Variant = d.get("sounds", [])
		if sounds is Array:
			list = sounds
	elif data is Array:
		list = data
	for e: Variant in list:
		if e is Dictionary:
			out[String((e as Dictionary).get("id", ""))] = e
	return out


func _make_owl() -> void:
	_owl_made = CabinSound.owl_call()


## A tawny owl's call: a hoot, a pause, then a short "hu" and a long wavering "hoooo".
static func owl_call() -> AudioStreamWAV:
	# [start s, length s, pitch Hz, glide (pitch change over the note), vibrato depth]
	var notes: Array[Array] = [[0.0, 0.42, 430.0, -30.0, 0.0], [1.35, 0.11, 410.0, 10.0, 0.0], [1.6, 1.05, 450.0, -50.0, 0.018]]
	var total := 2.9
	var n := int(total * OWL_RATE)
	var data := PackedByteArray()
	data.resize(n * 2)
	var rng := RandomNumberGenerator.new()
	rng.seed = 911
	data.fill(0)
	var phase := 0.0
	for note: Array in notes:
		var t0 := float(note[0])
		var length := float(note[1])
		var first := int(t0 * OWL_RATE)
		var count := int(length * OWL_RATE)
		for j in range(count):
			var i := first + j
			if i >= n:
				break
			var t := float(i) / OWL_RATE
			var k := float(j) / float(count)
			var env := smoothstep(0.0, 0.08, k * length) * (1.0 - smoothstep(length - 0.16, length, k * length))
			var f := float(note[2]) + float(note[3]) * k + float(note[2]) * float(note[4]) * sin(TAU * 5.5 * t) * smoothstep(0.2, 0.5, k)
			phase += TAU * f / OWL_RATE
			var v := env * (sin(phase) + 0.14 * sin(phase * 2.0) + 0.05 * sin(phase * 3.0) + 0.04 * rng.randf_range(-1.0, 1.0))
			data.encode_s16(i * 2, clampi(int(v * 0.42 * 32767.0), -32768, 32767))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = OWL_RATE
	w.stereo = false
	w.data = data
	return w
