extends TestCase
## The audio catalog and mix (assets/audio/*.json): every file exists and loads, loops are flagged in the
## catalog, in the .import files and on the loaded streams, and every id the mix names is real.

const CATALOG := "res://assets/audio/audio_catalog.json"
const MIX := "res://assets/audio/audio_mix.json"
const UI_IDS := ["ui.hover", "ui.click", "ui.toggle", "ui.toggle_off", "ui.open", "ui.close", "ui.tab", "ui.toast",
	"ui.error", "ui.success", "ui.notify", "ui.type", "ui.drag", "ui.drop"]
const BUSES := ["Music", "Ambience", "Effects", "Interface", "Dice"]
const LOOPING := ["music", "ambience"]


func _json(path: String) -> Dictionary:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	assert_true(parsed is Dictionary, "%s parses to an object" % path)
	return parsed if parsed is Dictionary else {}


func _sounds() -> Dictionary[String, Dictionary]:
	var out: Dictionary[String, Dictionary] = {}
	for e: Variant in _json(CATALOG).get("sounds", []):
		var d: Dictionary = e
		out[String(d["id"])] = d
	return out


func test_catalog_entries_are_complete() -> void:
	var sounds := _sounds()
	assert_true(sounds.size() >= 100, "about a hundred sounds (got %d)" % sounds.size())
	for id: String in sounds:
		var e: Dictionary = sounds[id]
		for key: String in ["category", "files", "volume_db", "pitch_variation", "loop", "bus", "tags"]:
			assert_true(e.has(key), "%s has %s" % [id, key])
		assert_has(BUSES, String(e.get("bus", "")), "%s plays on a known bus" % id)
		assert_false((e.get("files", []) as Array).is_empty(), "%s has at least one file" % id)
		assert_eq(bool(e.get("loop", false)), LOOPING.has(String(e.get("category", ""))), "%s: only music and ambience loop" % id)


func test_every_file_exists_and_loads_as_audio() -> void:
	var sounds := _sounds()
	var count := 0
	for id: String in sounds:
		for f: Variant in sounds[id]["files"]:
			var path := String(f)
			assert_true(ResourceLoader.exists(path), "%s exists" % path)
			var stream := ResourceLoader.load(path) as AudioStream
			assert_not_null(stream, "%s loads as an AudioStream" % path)
			if stream != null:
				assert_true(stream.get_length() > 0.01, "%s isn't empty" % path)
			count += 1
	assert_true(count >= 200, "a couple of hundred files with all the variants (got %d)" % count)


func test_loops_are_flagged_on_import_and_long_enough() -> void:
	var sounds := _sounds()
	for id: String in sounds:
		var e: Dictionary = sounds[id]
		if not bool(e["loop"]):
			continue
		var path := String((e["files"] as Array)[0])
		var cfg := ConfigFile.new()
		assert_eq(cfg.load(path + ".import"), OK, "%s has an .import file" % path)
		assert_true(bool(cfg.get_value("params", "loop", false)), "%s is imported as a loop" % path)
		var stream := ResourceLoader.load(path) as AudioStreamOggVorbis
		assert_not_null(stream, "%s is Ogg Vorbis" % path)
		if stream != null:
			assert_true(stream.loop, "%s loads looping" % path)
			var minimum := 100.0 if String(e["category"]) == "music" else 60.0
			assert_true(stream.get_length() >= minimum, "%s is at least %d s (got %.1f)" % [path, minimum, stream.get_length()])


func test_the_ui_ids_other_screens_use_are_there() -> void:
	var sounds := _sounds()
	var mix := _json(MIX)
	var listed: Dictionary = mix.get("ui_ids", {})
	for id: String in UI_IDS:
		assert_true(sounds.has(id), "catalog has %s" % id)
		assert_true(listed.has(id), "audio_mix.json documents %s" % id)
		assert_eq(String(sounds.get(id, {}).get("bus", "")), "Interface", "%s plays on Interface" % id)


func test_the_mix_only_names_real_sounds() -> void:
	var sounds := _sounds()
	var mix := _json(MIX)
	var states: Dictionary = mix.get("music_states", {})
	for state: String in ["menu", "explore", "town", "dungeon", "combat", "boss", "silence"]:
		assert_true(states.has(state), "music state %s" % state)
	for state: Variant in states:
		for id: Variant in states[state]:
			assert_eq(String(sounds.get(String(id), {}).get("category", "")), "music", "%s -> %s is music" % [state, id])
	var scenes: Dictionary = mix.get("ambience_scenes", {})
	for scene: Variant in scenes:
		for id: Variant in scenes[scene]:
			assert_eq(String(sounds.get(String(id), {}).get("category", "")), "ambience", "%s -> %s is ambience" % [scene, id])
	var moments: Dictionary = mix.get("moments", {})
	assert_true(moments.size() >= 50, "the game-moment map is filled in")
	for m: Variant in moments:
		var target: Variant = moments[m]
		var ids: Array = target if target is Array else [target]
		for id: Variant in ids:
			assert_true(sounds.has(String(id)), "moment %s -> %s exists" % [m, id])
	var bus_names: Array[String] = []
	for b: Variant in mix.get("buses", []):
		bus_names.append(String((b as Dictionary)["name"]))
	for bus: String in BUSES:
		assert_has(bus_names, bus, "mix declares bus %s" % bus)
	for kind: String in ["fire", "cold", "lightning", "thunder", "acid", "poison", "necrotic", "radiant", "force", "psychic"]:
		assert_true(moments.has("damage." + kind), "a sound for %s damage" % kind)
