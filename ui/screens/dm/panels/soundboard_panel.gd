class_name SoundboardPanel
extends DmPanel
## One-press sound cues for the DM (Phase 9.2), from ui/screens/dm/data/soundboard.json. The audio director
## plays them: StoryLink.play_cue is injected by game/audio.

const FILE := "res://ui/screens/dm/data/soundboard.json"


func build() -> void:
	var r := JsonUtil.read_file(FILE)
	var groups: Array = (r.value as Dictionary).get("groups", []) if r.ok and r.value is Dictionary else []
	var body := DmUi.column(UiTokens.SPACE_3)
	add_child(DmUi.scroll(body))
	for g: Variant in groups:
		var gd: Dictionary = g
		body.add_child(DmUi.header(String(gd.get("name", ""))))
		var grid := HFlowContainer.new()
		grid.add_theme_constant_override("h_separation", UiTokens.SPACE_2)
		grid.add_theme_constant_override("v_separation", UiTokens.SPACE_2)
		body.add_child(grid)
		for c: Variant in gd.get("cues", []):
			var cd: Dictionary = c
			var key := String(cd.get("key", ""))
			var b := DmUi.button(String(cd.get("label", "")) + (("  [%s]" % key) if not key.is_empty() else ""), _play.bind(String(cd.get("cue", "")), String(cd.get("label", ""))))
			b.custom_minimum_size = Vector2(112, 38)
			grid.add_child(b)
	if groups.is_empty():
		body.add_child(DmUi.empty("No sound cues yet. Add them to ui/screens/dm/data/soundboard.json."))


func _play(cue: String, label_text: String) -> void:
	if link != null and link.play_cue.is_valid():
		link.play_cue.call(cue)
	else:
		DmUi.toast(self, "\"%s\" would play here once the audio director is connected." % label_text)
