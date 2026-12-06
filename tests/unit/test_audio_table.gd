extends TestCase
## The table's sound in live play (D2-SYS-40): AudioTableModule (the DM's soundboard picks and cues, synced
## as chatter events), AudioPlace (which ambience and music fit the place), and the director following a
## table: the place picks the bed, a fight picks music by the foes, every PC plays the DM's cue once. Also
## the director's music_follow (the cabin radio), intensity layers and main-theme reprises.

const SOUNDBOARD := "res://ui/screens/dm/data/soundboard.json"

var dm_store: StateStore
var director: AudioDirector
var other: AudioDirector
var heard: Array[String] = []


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


func _director() -> AudioDirector:
	var d := AudioDirector.new()
	d.time_scale = 0.01
	d.spots_enabled = false
	tree.root.add_child(d)
	return d


func before_each() -> void:
	dm_store = StateStore.new(_registry(), _fresh_state())
	director = _director()
	heard.clear()


func after_each() -> void:
	director.unfollow_store()
	director.queue_free()
	if other != null:
		other.unfollow_store()
		other.queue_free()
		other = null
	await wait_frames(2)


func _map(id: String, map_name: String, environment: String = "day_clear") -> void:
	assert_ok(run(TableModule.MAP_CREATE, {"id": id, "name": map_name, "cols": 8, "rows": 8, "ambient": "dim",
		"environment": environment, "activate": true}))


func _on_played(id: String, _path: String) -> void:
	heard.append(id)


## Lets the (time-scaled) fades finish. Timers fire before tweens step in a frame, so on a busy machine a
## fade can lag a whole frame behind a timer: wait some frames as well as some time.
func _settle() -> void:
	await tree.create_timer(0.06).timeout
	await wait_frames(4)


# ------------------------------------------------------------------------------------------------ module

func test_only_the_dm_picks_the_sound_and_it_is_chatter() -> void:
	assert_false(run(AudioTableModule.SET, {"space": "m", "music": "tension"}, "p1", CommandContext.PLAYER).ok, "players can't")
	assert_ok(run(AudioTableModule.SET, {"space": "m", "ambience": "meadow_hush", "music": "tension"}))
	var pick := AudioTableModule.pick(dm_store.state, "m")
	assert_eq(String(pick["ambience"]), "meadow_hush")
	assert_eq(String(pick["music"]), "tension")
	assert_eq(String(AudioTableModule.pick(dm_store.state, "elsewhere")["music"]), "", "a pick belongs to its place")
	assert_ok(run(AudioTableModule.SET, {"space": "*", "music": "boss", "combat": true}))
	assert_eq(String(AudioTableModule.pick(dm_store.state, "elsewhere")["combat_music"]), "boss", "the everywhere pick fills in")
	assert_ok(run(AudioTableModule.SET, {"space": "m", "music": "auto"}))
	assert_eq(String(AudioTableModule.pick(dm_store.state, "m")["music"]), "", "auto hands the music back")
	assert_eq(String(AudioTableModule.pick(dm_store.state, "m")["ambience"]), "meadow_hush", "and keeps the ambience pick")
	assert_false(run(AudioTableModule.SET, {"space": "m", "music": "no way!"}).ok, "odd ids are refused")
	assert_false(run(AudioTableModule.SET, {"space": "m"}).ok, "nothing to change is refused")
	assert_true(dm_store.registry.is_ambient(AudioTableModule.CHANGED), "picks are chatter: undo steps over them")
	assert_true(dm_store.registry.is_ambient(AudioTableModule.CUED))
	assert_eq(AudioTableModule.project(dm_store.state, {"id": "p1", "role": "player"}), AudioTableModule.root(dm_store.state), "players see it all")


func test_cues_count_up_and_only_the_dm_plays_them() -> void:
	assert_false(run(AudioTableModule.CUE, {"cue": "creature.ghoul_screech"}, "p1", CommandContext.PLAYER).ok)
	assert_false(run(AudioTableModule.CUE, {"cue": ""}).ok)
	assert_ok(run(AudioTableModule.CUE, {"cue": "creature.ghoul_screech"}))
	assert_ok(run(AudioTableModule.CUE, {"cue": "sting.horror"}))
	assert_eq(AudioTableModule.cue_n(dm_store.state), 2)
	assert_eq(String(AudioTableModule.root(dm_store.state)["last_cue"]["cue"]), "sting.horror")


# ------------------------------------------------------------------------------------------------ places

func test_the_place_picks_ambience_and_music() -> void:
	var mix := director.mix()
	_map("tav", "Borin Copperkeg's Tavern", "golden_hour")
	var p := AudioPlace.resolve(dm_store.state, mix)
	assert_eq(String(p["space"]), "tav", "the active map is the place")
	assert_eq(String(p["env"]), "tavern")
	assert_eq(String(p["ambience"]), "tavern")
	assert_eq(String(p["music"]), "tavern")
	assert_false(bool(p["outdoor"]))
	_map("cel", "Borin's keg cellar", "dungeon_torchlight")
	assert_eq(String(AudioPlace.resolve(dm_store.state, mix)["env"]), "cellar", "a tavern's cellar is a cellar")
	_map("clr", "Tall-grass clearing", "night_moon")
	p = AudioPlace.resolve(dm_store.state, mix)
	assert_eq(String(p["env"]), "field")
	assert_eq(String(p["time"]), "night", "night_moon is night")
	assert_has(["meadow_night", "field_night"], String(p["ambience"]), "a night meadow bed (SND-01)")
	assert_eq(String(p["music"]), "explore_night")
	_map("hut", "Somewhere quiet", "day_clear")
	assert_ok(run(InteriorModule.SPACE_SET, {"map": "hut", "kind": "cottage", "name": "Elara's"}))
	assert_eq(String(AudioPlace.resolve(dm_store.state, mix)["env"]), "house", "an interior's kind counts")
	assert_eq(AudioPlace.region_at(OverlandModule.party(dm_store.state).get("x_m", 0.0), OverlandModule.party(dm_store.state).get("z_m", 0.0)),
		AudioPlace.party_region(dm_store.state))
	for env: Variant in (mix["places"] as Dictionary)["envs"]:
		var e: Dictionary = (mix["places"] as Dictionary)["envs"][env]
		for t: String in ["day", "night"]:
			for place_id: String in ["a", "b", "c", "d", "e", "f"]:
				var scene := AudioPlace._by_time(e.get("ambience", ""), t, place_id)
				var state := AudioPlace._by_time(e.get("music", ""), t, place_id)
				assert_true((mix["ambience_scenes"] as Dictionary).has(scene), "%s/%s: scene %s exists" % [env, t, scene])
				assert_true((mix["music_states"] as Dictionary).has(state), "%s/%s: music state %s exists" % [env, t, state])


func test_what_the_party_fights_picks_the_combat_music() -> void:
	var cfg: Dictionary = director.mix()["combat_kinds"]
	var st := {"combat": {"active": true, "round": 1, "turn": 0, "order": ["g1", "g2", "w", "p"], "combatants": {
		"g1": {"id": "g1", "kind": "monster", "monster": "ghoul", "name": "Ghoul"},
		"g2": {"id": "g2", "kind": "monster", "monster": "ghoul", "name": "Ghoul 2"},
		"w": {"id": "w", "kind": "monster", "monster": "wolf", "name": "Wolf"},
		"p": {"id": "p", "kind": "pc", "name": "Hero"}}}}
	assert_eq(AudioPlace.combat_kind(st, cfg), "undead", "two ghouls outvote a wolf")
	assert_false(AudioPlace.is_intense(st, cfg), "a ghoul's turn is not a boss's")
	((st["combat"] as Dictionary)["combatants"] as Dictionary)["g1"]["legendary"] = {"max": 3, "used": 0}
	assert_true(AudioPlace.is_intense(st, cfg), "a boss's turn is")
	director.set_combat_kind("undead")
	assert_true(director.set_music(&"combat"))
	var want := "music.combat_undead" if director.has_sound("music.combat_undead") else "music.combat"
	assert_eq(director.music_track(), want)
	director.set_combat_kind("any")
	var tracks := director.tracks_for(&"combat")
	var last := ""
	for i in range(4):
		director.set_music(&"explore")
		director.set_music(&"combat")
		if tracks.size() > 1:
			assert_ne(director.music_track(), last, "never the same fight music twice running")
		last = director.music_track()


# ------------------------------------------------------------------------------------------------ following

func test_the_director_follows_the_table() -> void:
	director.follow_store(dm_store)
	assert_true(director.is_following())
	_map("tav", "Borin Copperkeg's Tavern", "golden_hour")
	await wait_frames(2)
	assert_eq(director.ambience_ids(), PackedStringArray(["amb.tavern"]), "the tavern's bed")
	assert_eq(director.music_state, &"tavern")
	assert_eq(director.music_track(), "music.tavern", "the tavern's own music (SND-07)")
	assert_ok(run(AudioTableModule.SET, {"space": "tav", "ambience": "meadow_hush", "music": "tension"}))
	await wait_frames(2)
	assert_eq(director.ambience_ids(), PackedStringArray(["amb.meadow_hush"]), "the DM's pick for this place")
	assert_eq(director.music_state, &"tension")
	_map("clr", "Tall-grass clearing", "night_moon")
	await wait_frames(2)
	var bed := director.ambience_ids()
	assert_eq(bed.size(), 1)
	assert_has(["amb.meadow_night", "amb.field_night"], bed[0], "another place, its own bed (SND-01)")
	assert_eq(director.music_state, &"explore_night")
	assert_ok(run(PowersModule.WEATHER_SET, {"map": "clr", "weather": {"kind": "rain", "intensity": 0.3}}))
	await wait_frames(2)
	assert_has(director.ambience_ids(), "amb.rain_light", "rain on top outdoors")
	assert_ok(run(TableModule.MAP_ACTIVATE, {"map": "tav"}))
	await wait_frames(2)
	assert_eq(director.music_state, &"tension", "back at the tavern, the pick made there")
	director.unfollow_store()
	assert_false(director.is_following())


func test_every_pc_plays_the_dms_cue_once() -> void:
	var player_store := StateStore.new(_registry(), dm_store.state.duplicate(true))
	director.follow_store(dm_store)
	other = _director()
	other.follow_store(player_store)
	director.played.connect(_on_played)
	other.played.connect(_on_played)
	var r := run(AudioTableModule.CUE, {"cue": "creature.ghoul_screech"})
	assert_ok(r)
	assert_ok(player_store.apply_events(r.value))  # what the host sends every seat
	assert_eq(heard.count("creature.ghoul_screech"), 2, "the DM and the player each hear it once")
	var late := _director()
	late.played.connect(_on_played)
	late.follow_store(player_store)
	assert_eq(heard.count("creature.ghoul_screech"), 2, "someone who joins later doesn't hear old cues")
	late.unfollow_store()
	late.queue_free()


func test_the_soundboard_cues_all_resolve() -> void:
	var r := JsonUtil.read_file(SOUNDBOARD)
	assert_ok(r)
	var count := 0
	for g: Variant in (r.value as Dictionary).get("groups", []):
		for c: Variant in (g as Dictionary).get("cues", []):
			var cue := String((c as Dictionary).get("cue", ""))
			count += 1
			var d := director._cue(cue)
			if d.has("music"):
				var m := String(d["music"])
				assert_true(m == "auto" or (director.mix()["music_states"] as Dictionary).has(m), "%s -> music %s" % [cue, m])
			elif d.has("ambience"):
				var a := String(d["ambience"])
				assert_true(a == "auto" or (director.mix()["ambience_scenes"] as Dictionary).has(a), "%s -> ambience %s" % [cue, a])
			else:
				var id := String(d.get("sound", cue))
				assert_false(director.resolve(id).is_empty(), "%s -> %s is a sound" % [cue, id])
	assert_true(count >= 20, "the board has the day 2 and 3 cues")
	assert_true(director.soundboard("creature.ghoul_screech"), "away from a table it plays here")
	assert_true(director.soundboard("music_tension"))
	assert_eq(director.music_state, &"tension")


# ------------------------------------------------------------------------------------------------ music extras

func test_music_follows_a_speaker_and_comes_back() -> void:
	var radio := AudioStreamPlayer3D.new()
	radio.volume_db = -4.0
	tree.root.add_child(radio)
	director.set_music(&"menu")
	await _settle()
	director.music_follow(radio)
	var main: AudioStreamPlayer = null
	for c: Node in director.get_children():
		if String(c.name) == "music_music_menu":
			main = c
	assert_not_null(main)
	assert_eq(radio.stream, main.stream, "the speaker plays the director's track")
	assert_true(radio.playing)
	assert_almost(main.volume_db, AudioDirector.SILENT_DB, 0.01, "and the flat music goes quiet")
	assert_true(radio.volume_db > -6.0 and radio.volume_db < -3.0, "at the speaker's own offset (%.1f dB)" % radio.volume_db)
	director.music_follow(null)
	assert_false(radio.playing, "giving it back stops the speaker")
	assert_true(main.volume_db > -1.0, "and the music plays flat again")
	director.music_follow(radio)
	radio.queue_free()
	await wait_frames(2)
	assert_null(director.music_follower(), "a freed speaker lets go by itself")
	assert_true(main.volume_db > -1.0)


func test_the_intensity_layer_rides_on_the_combat_track() -> void:
	if not director.has_sound("music.combat_hi"):
		print("  (skipped: %s)" % "music.combat_hi isn't built yet")
		return
	director.set_music(&"combat")
	await _settle()
	var layer: AudioStreamPlayer = null
	for c: Node in director.get_children():
		if String(c.name).begins_with("layer_"):
			layer = c
	assert_not_null(layer, "the combat track brings its layer")
	assert_true(layer.volume_db < -60.0, "silent until things go badly")
	director.set_music_intensity(true)
	await _settle()
	assert_true(layer.volume_db > -3.0, "then it fades in (%.1f dB)" % layer.volume_db)


func test_reprises_of_the_main_theme_play_once_and_hand_back() -> void:
	var tracks: Array = (director.mix()["reprise"] as Dictionary)["tracks"]
	var built := tracks.filter(func(t: Variant) -> bool: return director.has_sound(String(t)))
	assert_false(director.play_reprise(), "not on the menu or in silence")
	director.set_music(&"combat")
	assert_false(director.play_reprise(), "never in a fight")
	if built.is_empty():
		print("  (skipped: %s)" % "no reprise is built yet")
		return
	director.set_music(&"explore")
	assert_true(director.play_reprise())
	assert_true(director.in_reprise())
	assert_has(built, director.music_track())
	assert_false(director.play_reprise(), "one at a time")
	var length := float((director.sound(director.music_track())["seconds"] as Array)[0])
	await tree.create_timer(length * 0.01 + 0.3).timeout
	assert_false(director.in_reprise(), "it ends by itself")
	assert_eq(director.music_state, &"explore")
	assert_has(director.tracks_for(&"explore"), director.music_track(), "and the bed comes back")
	# A long rest, as CharacterModule records it (character_ops.gd rest(): "<name> took a long rest").
	var asked := _sheet_event("Asked the DM: Mira took a long rest (full HP).")
	var undone := _sheet_event("Mira took a long rest (full HP).")
	undone.undoes = "tx1"
	director._on_store_events([asked, undone])
	assert_false(director.in_reprise(), "not for a rest still waiting for the DM, nor for an undo")
	director._on_store_events([_sheet_event("Mira took a long rest (full HP)."), _sheet_event("Bram took a long rest.")])
	assert_true(director.in_reprise(), "a long rest brings the main theme back, once for the party")
	director._on_store_events([_sheet_event("Mira took a short rest.")])
	assert_true(director.in_reprise(), "and a short rest leaves it be")


## D2-SYS-71: creatures cry out, fires roar and hiss, traps go off and the fight's end plays its sting, from the
## table's own events, on every PC (no battle screen needed).
func test_fights_fires_and_traps_make_their_sounds() -> void:
	director.follow_store(dm_store)
	director.played.connect(_on_played)
	dm_store.state["combat"] = {"active": true, "round": 1, "turn": 0, "order": ["g1", "g2", "p"], "combatants": {
		"g1": {"id": "g1", "kind": "monster", "monster": "ghoul", "name": "Ghoul", "hp": {"cur": 22, "max": 22}},
		"g2": {"id": "g2", "kind": "monster", "monster": "ghoul", "name": "Ghoul 2", "hp": {"cur": 22, "max": 22}},
		"p": {"id": "p", "kind": "pc", "name": "Hero", "hp": {"cur": 12, "max": 12}}}}
	director._on_store_events([_line({"id": "log_1", "kind": "start", "text": "The fight begins."})])
	assert_has(heard, "creature.ghoul_screech", "the ghouls screech as the fight opens")
	director._last_voice_ms = -1000000   # the gap between two voices, and between two of the same sound
	director._last_ms.clear()
	heard.clear()
	director._on_store_events([_line({"id": "log_1b", "kind": "reveal", "text": "Ghoul 2 joins the fight!",
		"fx": {"kind": "reveal", "target": "g2"}})])
	assert_has(heard, "creature.ghoul_screech", "and one breaking cover screeches too")
	((dm_store.state["combat"] as Dictionary)["combatants"] as Dictionary)["g1"]["hp"] = {"cur": 0, "max": 22}
	director._on_store_events([_line({"id": "log_2", "kind": "attack", "text": "Ghoul drops.",
		"fx": {"kind": "hit", "target": "g1", "attacker": "p", "damage_type": "slashing", "amount": 9}})])
	assert_has(heard, "creature.ghoul_death", "and one dies with a cry")
	heard.clear()
	director._on_store_events([_line({"id": "log_3", "kind": "attack", "text": "Hero hits.", "secret": true,
		"fx": {"kind": "hit", "target": "g2", "attacker": "p"}})])
	assert_eq(heard.size(), 0, "a secret line stays quiet")
	((dm_store.state["combat"] as Dictionary)["combatants"] as Dictionary)["g2"]["hp"] = {"cur": 0, "max": 22}
	director._on_store_events([_line({"id": "log_4", "kind": "end", "text": "The fight is over."})])
	assert_has(heard, "sting.victory", "the party won: the victory sting, docked fight or not")
	assert_false(director.play(&"encounter.victory"), "and the battle screen's own victory cue doesn't double it")
	heard.clear()
	var here := String(director.place.get("space", ""))
	var lit := _item_event("added", {"map": here, "coll": "fires", "item": {"id": "fire_1"}})
	var out := _item_event("removed", {"map": here, "coll": "fires", "item": {"id": "fire_1"}})
	var sprung := _item_event("changed", {"map": here, "coll": "traps", "id": "t1", "before": {"sprung": false}, "after": {"sprung": true}})
	var undone := _item_event("added", {"map": here, "coll": "fires", "item": {"id": "fire_2"}})
	undone.undoes = "tx9"
	director._on_store_events([undone])
	assert_eq(heard.size(), 0, "an undo replays no flames")
	director._on_store_events([lit, _item_event("added", {"map": here, "coll": "fires", "item": {"id": "fire_3"}})])
	assert_eq(heard.count("foley.fire_ignite"), 1, "a fire catches, once however many cells it takes")
	director._on_store_events([out, sprung])
	assert_has(heard, "foley.fire_extinguish", "it hisses out")
	assert_has(heard, "foley.snare_snap", "and a trap goes off")
	var elsewhere := _item_event("added", {"map": "somewhere_else", "coll": "fires", "item": {"id": "fire_4"}})
	heard.clear()
	director._on_store_events([elsewhere])
	assert_eq(heard.size(), 0, "a fire on a map nobody here looks at stays quiet")


func _line(entry: Dictionary) -> GameEvent:
	var e := GameEvent.new()
	e.type = &"combat.log.added"
	e.payload = {"entry": entry}
	return e


func _item_event(what: String, payload: Dictionary) -> GameEvent:
	var e := GameEvent.new()
	e.type = StringName("table.item." + what)
	e.payload = payload
	return e


func _sheet_event(what: String) -> GameEvent:
	var e := GameEvent.new()
	e.type = &"character.sheet.changed"
	e.payload = {"id": "h1", "ops": [], "what": what}
	return e


func test_a_hidden_creature_can_rustle_through_the_grass() -> void:
	var creature := Node3D.new()
	tree.root.add_child(creature)
	var loop := director.play_loop_at("amb.grass_rustle", creature)
	assert_not_null(loop, "a looping 3D player")
	assert_eq(loop.get_parent(), creature, "that moves with the creature")
	assert_true((loop.stream as AudioStreamOggVorbis).loop, "and loops")
	assert_null(director.play_loop_at("no.such.loop", creature), "unknown ids are refused")
	creature.queue_free()
	await wait_frames(2)
