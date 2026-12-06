# Handoff: audio (live-play sound: director, table sync, soundboard, mix)

Written 2026-12-06 before the 08:00 stop. The sound content itself (the synth pipeline in tools/audio and the files in
assets/audio) has its own handoff: docs/qa/handoff/audio_synth.md.

How to test:
- `bash tools/dev/mirror_test.sh <name> --with=assets --filter=test_audio` runs test_audio_catalog, test_audio_director,
  test_audio_sound_test and test_audio_table: 25 tests.
  - At 06:43 all 4 files were green with the files as landed.
  - So were the suites that touch the files edited outside game/audio: test_combat_screen, test_combat_spell_screen,
    test_combat_tokens, test_encounter_ambush, test_interior*, test_game_table, test_codex_ui and test_session_ui.
    That run had 105 passed.
  - The only failures in it were load errors in the powers stream's WorldFxView (test_powers, test_powers_sky,
    test_app_boot).
  - Godot segfaults on exit after the summary in runs that include the combat and table suites. Other streams' runs
    show it too, so it isn't from audio.
  - Later runs on the current files:
    - 07:11: test_audio* with test_dice_feel, 47 passed, 0 failed.
    - 07:20: test_app_boot, 5 passed, 0 failed. It boots the real app, hosts a table and leaves it, with the Audio
      director following the table.
  - No whole-suite run finished. On the loaded machine one app boot took 60 to 120 s, and a run started at 06:18 was
    stopped at 07:15 while still inside test_app_boot.
- The Sound Test scene (game/audio/sound_test.tscn) plays every sound, music state and ambience scene, plus the main-theme
  reprise and the intensity layer.

## 1. What plays at the table (D2-SYS-40)

- **Follows the table by itself.** The `Audio` autoload hooks Store's `table_opened` and `table_closed` signals and
  follows the seat's StateStore (`AudioDirector.follow_store`).
  - On every change under table, interiors, combat, audio, powers, calendar, overland or heroes, it works out the place
    again with `AudioPlace.resolve` (game/audio/audio_place.gd), at most once a frame. Then it crossfades the ambience
    and the music.
  - Nobody else needs to call set_ambience_scene.
- **The place** is the map this PC's screen shows, when SpaceDirector says so (`Audio.show_space(map_id)`). Otherwise
  it is `InteriorModule.view_for(state, "", false)`: the DM's focus, else the place of the hero whose turn it is, else
  the active map, else the overland.
- **One writer (D2-SYS-72).** Only the Audio director sets the music and ambience at a table.
  - SpaceDirector (game/interiors/space_director.gd) now only calls `show_space`. It no longer calls
    set_ambience_scene, so the two can't crossfade against each other.
  - A space's own "ambience" / "music" from its interior pack wins over the computed one. A DM pick wins over both.
  - CombatPresenter (game/combat/combat_presenter.gd) no longer sets the music while the director follows a table.
    Away from a table, as in tests and the battle demo, it still does.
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
  - Combat music is chosen by what the party fights ("combat_kinds"): undead, beasts, goblins, monsters (ogres, trolls,
    giants), bandits, brawl or any.
    The same track is never picked twice running.
  - A `<track>_hi` intensity layer fades in when a hero is at a quarter of their HP or less, or on a boss's turn.
  - An intro sting `sting.combat_<kind>` plays when one is built and no sting played in the last 1.5 s.
- **Main-theme reprises** ("reprise" in the mix):
  - one pass of music.reprise_*, then back to the bed;
  - every 20 to 40 minutes of exploration, on arrival in a new realm, at dawn, and after a long rest;
  - never in a fight.
- **What happens in the game makes its sound, on every PC, with no battle screen needed (D2-SYS-71).** The director
  plays these from the table's own events. Undo and redo replay none of them.
  - **Creature voices** ("creature_voices" in the mix) come from the combat log:
    - a cry when the fight opens, from the set most of the foes share;
    - a voice when a foe attacks or is hit, by chance;
    - always a death cry.
    - The chance comes from the log line's id, so every PC hears the same.
    - There are sets for ghouls, specters, goblins, wolves, boars, big cats, bears and giants, and winged beasts.
      Spiders, snakes, skeletons and constructs are left silent on purpose.
  - **Fight's end:** the victory or defeat sting. A second copy of the same sting within 1 s is skipped, so the battle
    screen's own cue doesn't double it.
  - **Fires:** a fire lit plays the ignite sound and one put out plays the hiss (FireModule "fires" items), once per
    step.
  - **Traps:** a trap that is sprung plays the pit collapse when it drops someone, else the snare.
  - Fire and trap sounds only play on the map this PC hears.
- **Dice outcome reveals** (game/dice/data/dice_feel.json "cues") resolve through mix moments:
  - roll.success → dice.roll_success, roll.fail → dice.roll_fail, roll.nat20 → dice.roll_nat20, roll.nat1 →
    dice.roll_nat1;
  - each is under 1.5 s, on the Dice bus, at -25 to -28 LUFS;
  - test_audio_director checks all four.
  - "MAX" asks for dice.max, which isn't built, and falls back to dice.crit (the dice stream's own fallback).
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

## 3. Integration (done) and the cabin

1. core/modules.gd registers AudioTableModule (the orchestrator did this at 06:10).
2. ui/screens/dm/dm_command_center.gd `_link_from_table()` sets `l.play_cue = Callable(Audio, &"soundboard")` (the
   audio stream did this at 07:10 for D2-SYS-40).
   - The story stream owns this file: please keep that line.
   - Help topics story.play_sound and story.change_music can stop saying "coming".
3. Edits outside game/audio, all for the P0s:
   - game/interiors/space_director.gd: `_apply_sound` (SYS-72);
   - game/combat/combat_presenter.gd: `_start_music` and `_end_music` (SYS-72);
   - ui/screens/dm/dm_command_center.gd (SYS-40);
   - ui/screens/dm/data/soundboard.json (the soundboard ids).
4. The cabin (cabin stream):
   - `Audio.music_follow(player: AudioStreamPlayer3D)` is in, with the cabin helper's lines; null gives the music back.
   - The accents asked for in cabin_spec.json exist as spot ids: spot.owl, spot.wolf_far, spot.log_shift,
     spot.chair_creak, spot.mug_set, table.page_turn.
   - Play them with `Audio.play_sfx(id, position)`.

## 4. Known gaps and next steps

- The music loudness scheme is unchanged: combat -20, explore beds -24, town -21 LUFS.
  - The owner asked for "about -16". Raising every track by 4 dB (or giving the Music bus +4 dB) is a one-line choice
    left to the owner.
  - The relative mix is matched, and the bus sliders set the absolute level.
- Region music lists name music.<realm>_day/_night/_town and skip ids not built yet.
  - Built now (238 sounds): a day theme and a night theme for all 9 realms, plus town arrangements for greenhaven and
    aranthor.
  - The other realms' towns fall back to the shared town bed.
- Every bed in the catalog is wired into a scene, including the night beds for swamp, coast, mountains and town.
  - "meadow_stalked" is the hush bed plus grass rustle, for the ambush build-up. It is a soundboard button.
- Point sounds on a map: interior spaces can carry "emitters" ({at, sound, radius}; SpaceDirector.sound_for), but
  nothing plays them yet.
  - They need a 3D position in the table view. `Audio.play_loop_at(id, node3d)` is ready for that.
  - Until then, spots play around the camera.
- Creature voices play flat (not at the token). Positional voices need the token's 3D node from the table view.
- How the long-rest reprise is detected:
  - CharacterModule records a rest as `character.sheet.changed` with "what": "<name> took a long rest...".
  - The director matches that text. It skips "Asked the DM: ..." requests and undo/redo events, and plays the reprise
    once per batch.
  - It is tested in test_audio_table. If the rest event ever gets its own type, `_is_long_rest` already accepts a
    `character.rest*` event with kind "long_rest".
