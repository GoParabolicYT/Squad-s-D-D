class_name CabinSound
extends Node
## What the cabin sounds like (ui/theme/cabin/cabin_scene.gd), all of it placed in the room: the menu music playing
## from the old radio on the mantel (through a small speaker's band: its own bus, CabinRadio, sending to Music),
## the fire crackling in the corner, crickets out in the dark beyond the glass (muffled, as through a window), a
## faint wind in the trees, and now and then a tawny owl far off down the slope (three takes, never on a loop).
## Sparse accents between them, each from where it happens: a page turned or a mug set down at the table, a die
## settling, a chair creaking, the cabin's logs settling in the cold, a log shifting in the fire, and only rarely a
## wolf far away. The owl, the creaks and the log are made in code (on a worker thread); the rest are the library's.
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
const SYNTH_RATE := 22050
const ACCENT_WAIT := Vector2(7.0, 18.0)
## Accents: [what, weight, where, volume dB] ("table", "hearth", "room" = a wall, "outside").
const ACCENTS: Array[Array] = [["table.page_turn", 3.0, "table", -17.0], ["foley.mug_clank", 1.5, "table", -24.0],
	["dice.settle", 1.0, "table", -22.0], ["creak.chair", 2.0, "table", -20.0], ["creak.cabin", 3.0, "room", -19.0],
	["log.shift", 3.0, "hearth", -9.0], ["creature.wolf_howl", 0.35, "outside", -27.0]]

var radio: AudioStreamPlayer3D
var fire: AudioStreamPlayer3D
var crickets: AudioStreamPlayer3D
var wind: AudioStreamPlayer3D
var owl: AudioStreamPlayer3D
var accent_table: AudioStreamPlayer3D
var accent_hearth: AudioStreamPlayer3D
var accent_room: AudioStreamPlayer3D
var accent_outside: AudioStreamPlayer3D
var active := false
var follows_director := false   # true when Audio.music_follow did the work

var _borrowed: Array[AudioStreamPlayer] = []
var _owl_wait := 0.0
var _rng := RandomNumberGenerator.new()
var _made_buses: Array[StringName] = []
var _catalog: Dictionary = {}
var _owl_task := -1
var _takes := Takes.new()   # filled by the worker; read here only once its task is done
var _owl_made: AudioStreamWAV
var _owls: Array[AudioStreamWAV] = []
var _synth: Dictionary = {}   # "creak.cabin" / "creak.chair" / "log.shift" -> Array of takes
var _accent_wait := 0.0
var _last_accent := ""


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
	var table_at := Vector3(CabinTable.CENTRE.x, CabinTable.TOP_Y + 0.1, CabinTable.CENTRE.y) * u
	accent_table = _player("AccentTable", table_at, &"Ambience", 2.0, -18.0)
	accent_hearth = _player("AccentHearth", fire.position, &"Ambience", 2.5, -9.0)
	accent_room = _player("AccentRoom", Vector3(-CabinRoom.W, 2.0, -1.0) * u, &"Ambience", 3.0, -19.0)
	accent_outside = _player("AccentOutside", Vector3(18.0, 6.0, -60.0) * u, &"Ambience", 12.0, -27.0)
	_muffle(accent_outside, 1500.0)
	_accent_wait = _rng.randf_range(5.0, 10.0)
	# Made off the main thread (no hitch): pure sample math into a box of its own that the task keeps alive, so
	# nothing here ever waits on it (polled, and left to finish alone if the cabin goes first).
	_owl_task = WorkerThreadPool.add_task(CabinSound._make_takes.bind(_takes), false, "Cabin owl and accents")


func _player(node_name: String, at: Vector3, bus: StringName, unit_m: float, db: float) -> AudioStreamPlayer3D:
	var p := AudioStreamPlayer3D.new()
	p.name = node_name
	p.position = at
	p.bus = bus
	p.unit_size = unit_m * CabinScene.UNIT
	p.volume_db = db
	p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	p.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
	# No distance low-pass in the room (Godot's default is -24 dB above 5 kHz): its cutoff is recomputed every physics
	# tick as the camera breathes, and at a low frame rate those steps came out as crackle on the music and the
	# fire (2026-12-06). Only the sounds beyond the glass are muffled (_muffle), and they are far enough away that
	# the camera's movement barely changes them.
	p.attenuation_filter_db = 0.0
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
		for p: AudioStreamPlayer3D in [fire, crickets, wind, owl, accent_table, accent_hearth, accent_room, accent_outside]:
			p.stop()
		_release_music()


func _process(delta: float) -> void:
	if not active:
		return
	if not follows_director:
		_mirror_music()
	if _owl_task >= 0 and WorkerThreadPool.is_task_completed(_owl_task):
		WorkerThreadPool.wait_for_task_completion(_owl_task)   # done already: this only releases the task
		_owl_task = -1
		_owls = _takes.owls
		_owl_made = _owls[0] if not _owls.is_empty() else null
		_synth = _takes.synth
	_owl_wait -= delta
	if _owl_wait <= 0.0:
		_owl_wait = _rng.randf_range(OWL_WAIT.x, OWL_WAIT.y)
		if _owl_task < 0 and not _owls.is_empty():
			owl.stream = _owls[_rng.randi() % _owls.size()]
			owl.pitch_scale = _rng.randf_range(0.95, 1.04)
			owl.volume_db = float(owl.get_meta(&"base_db", -9.0)) + _rng.randf_range(-3.0, 1.0)
			owl.play()
	_accent_wait -= delta
	if _accent_wait <= 0.0:
		_accent_wait = _rng.randf_range(ACCENT_WAIT.x, ACCENT_WAIT.y)
		if _owl_task < 0:
			play_accent(_pick_accent())


## Picks an accent by weight (never the same one twice running).
func _pick_accent() -> String:
	var total := 0.0
	for a: Array in ACCENTS:
		if String(a[0]) != _last_accent:
			total += float(a[1])
	var r := _rng.randf() * total
	for a: Array in ACCENTS:
		if String(a[0]) == _last_accent:
			continue
		r -= float(a[1])
		if r <= 0.0:
			return String(a[0])
	return String(ACCENTS[0][0])


## Plays one accent from where it happens. False when its sound is missing.
func play_accent(id: String) -> bool:
	var spec: Array = []
	for a: Array in ACCENTS:
		if String(a[0]) == id:
			spec = a
	if spec.is_empty():
		return false
	var stream: AudioStream = null
	if _synth.has(id):
		var takes: Array = _synth[id]
		if not takes.is_empty():
			stream = takes[_rng.randi() % takes.size()] as AudioStream
	else:
		stream = _one_shot(id)
	if stream == null:
		return false
	var p: AudioStreamPlayer3D = accent_table
	match String(spec[2]):
		"hearth":
			p = accent_hearth
		"room":
			p = accent_room
			# Somewhere along the walls (the logs settle all round).
			var u := CabinScene.UNIT
			var side := _rng.randi() % 3
			var along := _rng.randf_range(-0.8, 0.8)
			p.position = (Vector3(-CabinRoom.W, 1.8, along * CabinRoom.D) if side == 0 else (Vector3(CabinRoom.W, 1.8, along * CabinRoom.D) if side == 1 else Vector3(along * CabinRoom.W, 2.3, -CabinRoom.D))) * u
		"outside":
			p = accent_outside
	p.stream = stream
	p.volume_db = float(spec[3]) + _rng.randf_range(-2.5, 1.5)
	p.pitch_scale = _rng.randf_range(0.93, 1.06)
	p.play()
	_last_accent = id
	return true


func _exit_tree() -> void:
	set_active(false)
	if _owl_task >= 0 and WorkerThreadPool.is_task_completed(_owl_task):
		WorkerThreadPool.wait_for_task_completion(_owl_task)   # done already: this only releases the task
	_owl_task = -1   # (a task still running finishes into its own box)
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


## A one-shot from the catalog, by id: one of its takes at random (left as the library made it, never looped).
func _one_shot(id: String) -> AudioStream:
	var entry: Dictionary = {}
	var audio := get_node_or_null(^"/root/Audio")
	if audio != null and audio.has_method(&"sound"):
		entry = audio.call(&"sound", id)
	if entry.is_empty():
		if _catalog.is_empty():
			_catalog = _read_catalog()
		entry = _catalog.get(id, {})
	var files: Array = []
	for f: Variant in entry.get("files", []):
		if ResourceLoader.exists(String(f)):
			files.append(String(f))
	if files.is_empty():
		return null
	return load(String(files[_rng.randi() % files.size()])) as AudioStream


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


## The takes the worker makes: the owl's calls and the synthesized accents.
class Takes extends RefCounted:
	var owls: Array[AudioStreamWAV] = []
	var synth: Dictionary = {}   # "creak.cabin" / "creak.chair" / "log.shift" -> Array of takes


static func _make_takes(box: Takes) -> void:
	var owls: Array[AudioStreamWAV] = []
	for k in range(3):
		owls.append(CabinSound.owl_call(911 + k * 37))
	box.synth = {
		"creak.cabin": [CabinSound.creak(5, 0.9, 210.0), CabinSound.creak(17, 1.2, 170.0), CabinSound.creak(29, 0.7, 260.0)],
		"creak.chair": [CabinSound.creak(41, 0.45, 420.0), CabinSound.creak(53, 0.6, 360.0)],
		"log.shift": [CabinSound.log_shift(61), CabinSound.log_shift(73), CabinSound.log_shift(89)],
	}
	box.owls = owls


## A tawny owl's call: a hoot, a pause, then a short "hu" and a long wavering "hoooo". Each seed is its own take
## (another bird, another breath: pitch, timing and the long note's waver differ).
static func owl_call(seed_value: int = 911) -> AudioStreamWAV:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var f0 := rng.randf_range(0.94, 1.06)
	var gap := rng.randf_range(1.15, 1.5)
	# [start s, length s, pitch Hz, glide (pitch change over the note), vibrato depth]
	var notes: Array[Array] = [[0.0, rng.randf_range(0.36, 0.46), 430.0 * f0, -30.0, 0.0], [gap, 0.11, 410.0 * f0, 10.0, 0.0],
		[gap + 0.25, rng.randf_range(0.9, 1.15), 450.0 * f0, rng.randf_range(-60.0, -35.0), rng.randf_range(0.012, 0.024)]]
	var total := gap + 0.25 + 1.3
	var n := int(total * OWL_RATE)
	var data := PackedByteArray()
	data.resize(n * 2)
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


## Wood under strain (the cabin's logs settling in the cold, a chair taking someone's weight): stick-slip clicks at
## a wandering rate, rung through the wood's resonances. `rate` is the clicks per second at the start.
static func creak(seed_value: int, length: float, rate: float) -> AudioStreamWAV:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var n := int(length * SYNTH_RATE)
	var excite := PackedFloat32Array()
	excite.resize(n)
	var t := 0.0
	while t < length:
		var k := t / length
		var i := int(t * SYNTH_RATE)
		if i < n:
			excite[i] = rng.randf_range(0.5, 1.0) * sin(PI * k)
		var r := rate * (0.7 + 0.6 * sin(k * PI * rng.randf_range(1.0, 2.0) + 0.3)) * rng.randf_range(0.85, 1.15)
		t += 1.0 / maxf(r, 20.0)
	var out := PackedFloat32Array()
	out.resize(n)
	for f: Vector2 in [Vector2(rng.randf_range(380.0, 520.0), 0.9), Vector2(rng.randf_range(900.0, 1250.0), 0.55), Vector2(rng.randf_range(1900.0, 2600.0), 0.3)]:
		CabinSound._resonate(excite, out, f.x, 0.9965, f.y)
	return CabinSound._wav(out, SYNTH_RATE, 0.5)


## A log slumping in the grate: a soft thud and a spill of crackles.
static func log_shift(seed_value: int) -> AudioStreamWAV:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var length := 1.4
	var n := int(length * SYNTH_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var lp := 0.0
	for i in range(n):
		var t := float(i) / SYNTH_RATE
		var thud := sin(TAU * 62.0 * t) * exp(-t * 18.0) * 0.8
		lp += (rng.randf_range(-1.0, 1.0) - lp) * 0.08
		out[i] = thud + lp * exp(-t * 9.0) * 1.6
	var excite := PackedFloat32Array()
	excite.resize(n)
	for _c in range(rng.randi_range(9, 16)):
		var at := int(rng.randf_range(0.02, 1.1) * SYNTH_RATE)
		if at < n:
			excite[at] = rng.randf_range(0.3, 1.0)
	CabinSound._resonate(excite, out, rng.randf_range(2200.0, 3400.0), 0.985, 0.6)
	CabinSound._resonate(excite, out, rng.randf_range(4500.0, 6000.0), 0.97, 0.35)
	return CabinSound._wav(out, SYNTH_RATE, 0.55)


## Adds `input` rung through a two-pole resonator at `hz` (pole radius `r`) to `out`, scaled by `gain`.
static func _resonate(input: PackedFloat32Array, out: PackedFloat32Array, hz: float, r: float, gain: float) -> void:
	var w := TAU * hz / SYNTH_RATE
	var a1 := 2.0 * r * cos(w)
	var a2 := -r * r
	var y1 := 0.0
	var y2 := 0.0
	var norm := (1.0 - r) * 2.0
	for i in range(input.size()):
		var y := input[i] * norm + a1 * y1 + a2 * y2
		y2 = y1
		y1 = y
		out[i] += y * gain * 6.0


## 16-bit mono WAV from samples, normalised to `peak` and faded at both ends.
static func _wav(samples: PackedFloat32Array, rate: int, peak: float) -> AudioStreamWAV:
	var top := 0.0001
	for v: float in samples:
		top = maxf(top, absf(v))
	var n := samples.size()
	var fade := maxi(1, mini(n >> 2, int(0.01 * rate)))
	var data := PackedByteArray()
	data.resize(n * 2)
	for i in range(n):
		var g := peak / top
		if i < fade:
			g *= float(i) / fade
		elif i > n - fade:
			g *= float(n - i) / fade
		data.encode_s16(i * 2, clampi(int(samples[i] * g * 32767.0), -32768, 32767))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = rate
	w.stereo = false
	w.data = data
	return w
