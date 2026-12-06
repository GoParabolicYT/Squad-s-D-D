# Handoff: audio (live-play sound: director, table sync, soundboard, mix)

Written 2026-12-06 before the 08:00 stop. The sound content itself (the synth pipeline in tools/audio and the files in
assets/audio) has its own handoff: docs/qa/handoff/audio_synth.md.

How to test:
- `bash tools/dev/mirror_test.sh <name> --with=assets --filter=test_audio` runs test_audio_catalog, test_audio_director,
  test_audio_sound_test and test_audio_table. All 4 files are green with the files as landed: 23 tests.
- The Sound Test scene (game/audio/sound_test.tscn) plays every sound, music state and ambience scene, plus the main-theme
  reprise and the intensity layer.

## 1. What plays at the table (D2-SYS-40)

- **Follows the table by itself.** The `Audio` autoload hooks Store's `table_opened` and `table_closed` signals and
  follows the seat's StateStore (`AudioDirector.follow_store`).
  - On every change under table, interiors, combat, audio, powers, calendar, overland or heroes, it works out the place
    again with `AudioPlace.resolve` (game/audio/audio_place.gd), at most once a frame. Then it crossfades the ambience
    and the music.
  - Nobody else needs to call set_ambience_scene.
- **The place** is `InteriorModule.view_for(state, "", false)`: the DM's focus, else the place of the hero whose turn
  it is, else the active map, else the overland.
- **Which kind of place a map is** comes from the first match among these:
  - a floor rule: cellar, lookout, vault, gate;
  - the interior's kind: tavern, cottage, cave, lair...;
  - a name keyword;
  - the environment preset;
  - the default, field.
  - On the overland it comes from the party's place, else its realm (from the iknoxia.json polygons).
  - All of this is data in `assets/audio/audio_mix.json` under "places".
- **Day or night**, in this order:
  - `PowersModule` sky hour (SkyMath.phase_of);
  - the map's environment preset (night_moon);
  - the world clock (CalendarModule).
- **Weather layers** come from PowersModule weather and are listed under "weather" in the mix. Outdoors you hear rain,
  heavy rain, a storm, snow or a blizzard. Indoors it is rain on the roof.
- **Fights.**
  - Combat music is chosen by what the party fights ("combat_kinds"): undead, beasts, goblins, bandits, brawl or any.
    The same track is never picked twice running.
  - A `<track>_hi` intensity layer fades in when a hero is at a quarter of their HP or less, or on a boss's turn.
  - An intro sting `sting.combat_<kind>` plays when one is built and no sting played in the last 1.5 s.
- **Main-theme reprises** ("reprise" in the mix):
  - one pass of music.reprise_*, then back to the bed;
  - every 20 to 40 minutes of exploration, on arrival in a new realm, at dawn, and after a long rest;
  - never in a fight.
- **Spots** ("ambience_spots") are random one-shots on top of a bed: an owl, a far wolf, a dog, drips, chains... They
  play in 3D around the active camera, or flat and quieter when there is no camera.

## 2. The DM soundboard and sync to every player

- **AudioTableModule** (game/audio/audio_table_module.gd) is a pure module, like the core ones.
  - `audio.set {space, ambience?, music?, combat?}` stores a DM pick for a place. "*" means everywhere; "auto" clears it.
  - `audio.cue {cue}` makes every PC play a sound once.
  - Both events are ambient (Undo steps over them) and public (EVENTS_CARRY_VIS).
  - A seat that joins later gets the picks in the snapshot, but no old cues.
- **Audio.soundboard(cue)** is what the soundboard buttons call.
  - At an open table, a sound becomes `audio.cue`, and music or ambience becomes `audio.set` for the place the table is
    at. A music pick made during a fight applies only to fights there, so the Boss button doesn't stick after the fight.
  - Away from a table, it plays locally.
- **ui/screens/dm/data/soundboard.json** has 5 groups: Stingers, Creatures, Tavern/fire/traps, Ambience, Music.
  test_audio_table checks that every cue resolves.

## 3. Waiting on integration (orchestrator or story stream)

1. core/modules.gd:
   - add `AudioTableModule.register(reg)` in registry() and `AudioTableModule.initial(state)` in initial_state();
   - until then, `audio.set` and `audio.cue` are unknown commands: the soundboard is refused at a table, and the
     automatic music and ambience still work.
2. ui/screens/dm/dm_command_center.gd, `_link_from_table()`, after `var l := StoryLink.new(...)`:
   ```
   var audio := get_node_or_null(^"/root/Audio")
   if audio != null and audio.has_method(&"soundboard"):
       l.play_cue = Callable(audio, &"soundboard")
   ```
   - Without it, the soundboard only toasts "would play here".
   - Help topics story.play_sound and story.change_music are "coming" until it is in.
3. The cabin (cabin stream):
   - `Audio.music_follow(player: AudioStreamPlayer3D)` is in, with the cabin helper's lines; null gives the music back.
   - The accents asked for in cabin_spec.json exist as spot ids: spot.owl, spot.wolf_far, spot.log_shift,
     spot.chair_creak, spot.mug_set, table.page_turn.
   - Play them with `Audio.play_sfx(id, position)`.

## 4. Known gaps and next steps

- The music loudness scheme is unchanged: combat -20, explore beds -24, town -21 LUFS.
  - The owner asked for "about -16". Raising every track by 4 dB (or giving the Music bus +4 dB) is a one-line choice
    left to the owner.
  - The relative mix is matched, and the bus sliders set the absolute level.
- Region music lists already name music.<realm>_day/_night/_town and skip ids not built yet.
  - Built now: greenhaven, and whatever docs/qa/handoff/audio_synth.md lists.
- Map emitters for spots: the map data has no emitter positions, so spots play around the camera.
- The long-rest reprise matches `character.rest*` events whose payload kind is "long". Check it against the rest event
  when it is final.
