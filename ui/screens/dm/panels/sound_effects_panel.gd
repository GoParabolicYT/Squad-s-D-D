class_name SoundEffectsPanel
extends DmPanel
## The DM's sound effects panel: big one-press buttons by kind (doors, swords, arrows, lightning, the place,
## big moments), from ui/screens/dm/data/sound_effects.json. Each press plays the sound once for every PC at
## the table (Audio.soundboard -> AudioTableModule's audio.cue). Lives in the DM command center (id "sfx")
## and in the table's DM-only "Music & SFX" window, next to the DJ station.

const FILE := "res://ui/screens/dm/data/sound_effects.json"

## Plays a cue for the table. Defaults to the link's play_cue; the table window sets it directly.
var sink: Callable = Callable()
var last_label: Label


func _init() -> void:
	super()
	title = "Sound effects"


## The panel's groups from the data file ([] when it can't be read).
static func groups() -> Array:
	var r := JsonUtil.read_file(FILE)
	return (r.value as Dictionary).get("groups", []) if r.ok and r.value is Dictionary else []


func build() -> void:
	var body := DmUi.column(UiTokens.SPACE_3)
	add_child(DmUi.scroll(body))
	last_label = DmUi.small("Press a sound: everyone at the table hears it once.")
	body.add_child(last_label)
	var gs := groups()
	for g: Variant in gs:
		var gd: Dictionary = g
		body.add_child(DmUi.header(String(gd.get("name", ""))))
		var grid := HFlowContainer.new()
		grid.add_theme_constant_override("h_separation", UiTokens.SPACE_2)
		grid.add_theme_constant_override("v_separation", UiTokens.SPACE_2)
		body.add_child(grid)
		for c: Variant in gd.get("cues", []):
			var cd: Dictionary = c
			var text := String(cd.get("label", ""))
			var b := DmUi.button(text, play.bind(String(cd.get("cue", "")), text))
			b.custom_minimum_size = Vector2(120, 40)
			grid.add_child(b)
	if gs.is_empty():
		body.add_child(DmUi.empty("No sound effects yet. Add them to ui/screens/dm/data/sound_effects.json."))


## Plays `cue` once for the table.
func play(cue: String, label_text: String) -> void:
	if last_label != null:
		last_label.text = "Played: %s" % label_text
	var p := sink
	if not p.is_valid() and link != null:
		p = link.play_cue
	if p.is_valid():
		p.call(cue)
	elif is_inside_tree():
		DmUi.toast(self, "\"%s\" would play here once the table's sound is connected." % label_text)
