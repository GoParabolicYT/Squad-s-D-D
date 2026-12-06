class_name DjStationPanel
extends DmPanel
## The DM's DJ station: one mood fader from calm to boss, plus one-press extras (tavern, town, dungeon,
## silence). Moving the fader crossfades the table's music for every PC (3 s, audio_mix.json "crossfade")
## through the soundboard's music cues: Audio.soundboard turns "music_<state>" into AudioTableModule's
## audio.set for the place the table is at, so players who join later hear the same mood.
## Lives in the DM command center (id "dj") and in the table's DM-only "Music & SFX" window.

## The fader's stops, calm to deadly: [label, music state (audio_mix.json "music_states"), tooltip].
const MOODS: Array = [
	["Calm", "house", "Quiet and relaxing: a hearth, a rest, a gentle moment."],
	["Explore", "explore", "Travel and wandering: steady and curious."],
	["Tense", "tension", "Something is wrong: suspense before a fight."],
	["Battle", "combat", "A fight breaks out: driving battle music."],
	["Boss", "boss", "A deadly foe: the biggest battle music."],
]
## One-press extras: [label, soundboard cue, tooltip].
const EXTRAS: Array = [
	["Tavern", "music_tavern", "A lively tavern tune."],
	["Town", "music_town", "A busy town or village."],
	["Dungeon", "music_dungeon", "Deep halls and old stone."],
	["Cave", "music_cave", "Dripping dark caves."],
	["Silence", "music_stop", "Fade the music out."],
	["Automatic", "music_auto", "Let the place pick its own music again."],
]
## The fader waits this long after the last move before it switches, so a sweep from Calm to Boss is one change.
const SETTLE_S := 0.35

## Plays a soundboard cue for the table. Defaults to the link's play_cue; the table window sets it directly.
var sink: Callable = Callable()
var fader: HSlider
var now_label: Label
var _settle: Timer
var _last_cue := ""


func _init() -> void:
	super()
	title = "DJ station"


func build() -> void:
	var body := DmUi.column(UiTokens.SPACE_3)
	add_child(DmUi.scroll(body))
	body.add_child(DmUi.header("Mood"))
	now_label = DmUi.label("Now playing: the place's own music")
	body.add_child(now_label)
	var buttons := DmUi.row(UiTokens.SPACE_2)
	body.add_child(buttons)
	for i: int in MOODS.size():
		var m: Array = MOODS[i]
		var b := DmUi.button(String(m[0]), set_mood.bind(i), &"", String(m[2]))
		b.name = "Mood%s" % String(m[0])
		b.custom_minimum_size = Vector2(88, 40)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		buttons.add_child(b)
	fader = HSlider.new()
	fader.name = "MoodFader"
	fader.min_value = 0
	fader.max_value = MOODS.size() - 1
	fader.step = 1
	fader.tick_count = MOODS.size()
	fader.ticks_on_borders = true
	fader.custom_minimum_size = Vector2(320, 36)
	fader.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fader.tooltip_text = "Slide from calm to battle: the music crossfades for everyone at the table."
	fader.value_changed.connect(_on_fader)
	body.add_child(fader)
	var marks := DmUi.row(0)
	body.add_child(marks)
	for m: Variant in MOODS:
		var l := DmUi.small(String((m as Array)[0]))
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		marks.add_child(l)
	body.add_child(DmUi.small("Everyone hears the change, crossfaded over about 3 seconds."))
	body.add_child(DmUi.header("More music"))
	var grid := HFlowContainer.new()
	grid.add_theme_constant_override("h_separation", UiTokens.SPACE_2)
	grid.add_theme_constant_override("v_separation", UiTokens.SPACE_2)
	body.add_child(grid)
	for e: Variant in EXTRAS:
		var ea: Array = e
		var b := DmUi.button(String(ea[0]), _play.bind(String(ea[1]), String(ea[0])), &"", String(ea[2]))
		b.custom_minimum_size = Vector2(104, 38)
		grid.add_child(b)
	_settle = Timer.new()
	_settle.one_shot = true
	_settle.wait_time = SETTLE_S
	_settle.timeout.connect(func() -> void: _apply(int(fader.value)))
	add_child(_settle)


## Jumps the fader to mood `i` (0 = Calm ... 4 = Boss) and switches the music now.
func set_mood(i: int) -> void:
	i = clampi(i, 0, MOODS.size() - 1)
	if fader != null:
		fader.set_value_no_signal(i)
	_apply(i)


## The soundboard cue for mood `i`.
static func cue_for(i: int) -> String:
	return "music_" + String((MOODS[clampi(i, 0, MOODS.size() - 1)] as Array)[1])


func _on_fader(_v: float) -> void:
	if _settle != null and _settle.is_inside_tree():
		_settle.start()
	else:
		_apply(int(fader.value))


func _apply(i: int) -> void:
	var cue := cue_for(i)
	if cue == _last_cue:
		return
	_play(cue, String((MOODS[i] as Array)[0]))


func _play(cue: String, label_text: String) -> void:
	_last_cue = cue
	if now_label != null:
		now_label.text = "Now playing: %s" % label_text
	var play := sink
	if not play.is_valid() and link != null:
		play = link.play_cue
	if play.is_valid():
		play.call(cue)
	elif is_inside_tree():
		DmUi.toast(self, "\"%s\" would play here once the table's sound is connected." % label_text)
