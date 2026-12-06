# Lantern audio

Every sound in Lantern is original and synthesized in code (numpy), then encoded to OGG Vorbis with
ffmpeg. Nothing is sampled, licensed or downloaded. The build is deterministic: the same recipes and
code give the same files.

## Quick reference (for other screens and systems)

**Buses** (made by `AudioDirector.ensure_buses()`; the first four match the Settings sliders):

| Bus | Parent | Settings key | Carries |
|---|---|---|---|
| `Music` | Master | `audio/music` | music tracks and stings |
| `Ambience` | Master | `audio/ambience` | looping place sounds |
| `Effects` | Master | `audio/effects` | table, combat, magic, footsteps, creatures, turn moments |
| `Interface` | Master | `audio/interface` | menus, buttons, notifications |
| `Dice` | Effects | (Effects slider) | dice |

Master gets a gentle hard limiter (ceiling -1 dB). Volume sliders call
`Audio.set_bus_volume_linear(&"Music", 0.6)` (0 mutes the bus).

**Interface sound ids** (stable; Interface bus; call `Audio.play_ui(id)`):

| Id | When |
|---|---|
| `ui.hover` | pointer over a button (3 takes) |
| `ui.click` | button pressed (3 takes) |
| `ui.toggle` / `ui.toggle_off` | switch or checkbox on / off |
| `ui.open` / `ui.close` | panel, menu or dialog opens / closes |
| `ui.tab` | tab changed (2 takes) |
| `ui.toast` | a toast appears |
| `ui.error` | an action was refused |
| `ui.success` | something worked (saved, joined) |
| `ui.notify` | a message or invite arrived |
| `ui.type` | a key typed in a field (4 takes) |
| `ui.drag` / `ui.drop` | picked something up / dropped it |

**Music states** (`Audio.set_music(&"menu")`, crossfades of 2-3 s): `menu`, `explore` (alternates two
quiet beds), `town` (= `tavern`), `dungeon`, `combat`, `boss`, `silence`. The first `set_music` after
launch fades in from silence over 2 s, from the start of the track.

**Game moments**: game code should name moments, not sounds: `Audio.play(&"dice.land", die_node)`.
The map lives in `assets/audio/audio_mix.json` (`moments`): dice (`dice.throw`, `dice.land`,
`dice.crit`, `dice.fumble`...), tokens and table (`token.place`, `map.ping`, `door.locked`...), combat
(`combat.hit`, `combat.crit`, `combat.miss`, `ranged.release`...), damage types (`damage.fire` ...
`damage.psychic`, plus slashing/piercing/bludgeoning), spells (`spell.heal`, `spell.fizzle`,
`spell.concentration_lost`), turns (`turn.initiative`, `turn.yours`, `turn.round`), stings
(`encounter.victory`, `encounter.defeat`, `character.level_up`), footsteps (`footstep.grass`...) and
creatures. Ambience scenes (`Audio.set_ambience_scene("tavern_rain")`) are in the same file.

## AudioDirector API (`game/audio/audio_director.gd`, autoload name `Audio`)

| Call | Does |
|---|---|
| `play(moment_or_id, where = null, volume_db = 0)` | a moment or sound id; `where` = `Vector3` or `Node3D` for 3D; stings duck the music |
| `play_sfx(id, where = null, volume_db = 0)` | one-shot: random take (never the same twice running), random pitch from the catalog |
| `play_ui(id)` | flat, on the Interface bus |
| `play_sting(id)` | plays over the music and ducks it (-12 dB) until it ends |
| `set_music(state)` | crossfade to a music state; same state again is a no-op |
| `set_ambience(ids: Array[String])` | crossfade to exactly these layers; layers already playing carry on |
| `set_ambience_scene(name)` | a named layer set from the mix |
| `set_bus_volume_linear(bus, v)`, `get_bus_volume_linear(bus)` | slider values 0..1 |
| `mute_all(bool)`, `is_muted()`, `stop_all()` | |
| `sound_ids(category)`, `moment_names()`, `resolve(name)`, `sound(id)`, `mix()` | look-ups (the Sound Test uses them) |
| `follow_store(store)` / `unfollow_store()` | follow a table's StateStore: the place picks ambience + music (AudioPlace, mix "places"), fights pick combat music by foe kind ("combat_kinds") with a `_hi` intensity layer, the DM's cues play here. The autoload follows Store's open table by itself |
| `soundboard(cue)` | the DM soundboard: to every PC at a table (audio.cue / audio.set, AudioTableModule), locally otherwise |
| `play_cue(cue)` | a sound id, moment or soundboard cue ("amb_<scene>", "music_<state>", mix "cues"), here |
| `set_music_intensity(on)`, `set_combat_kind(kind)`, `set_region(id)` | intensity layer; combat music by foe kind; the realm's arrangements ("region_music") |
| `play_reprise(id = "")` | one pass of a main-theme reprise (mix "reprise"), then back to the bed; also every 20-40 min of exploration, new realm, dawn, long rest |
| `music_follow(player3d)` | the music plays from a 3D speaker (the menu cabin's radio); null gives it back |
| `play_loop_at(id, node3d)` | a looping 3D sound on a node (amb.grass_rustle on a hidden creature) |
| `weather_ids(kind, intensity, outdoor)`, `scene_ids(scene)` | look-ups for the mix's "weather" and "ambience_scenes" |
| signals `music_changed(state)`, `ambience_changed(ids)`, `played(id, path)` | |

Random "spots" (mix "ambience_spots") play over their beds around the camera.

Tunables (bus levels, crossfade and duck times, voice limits, 3D attenuation, the maps) are all in
`assets/audio/audio_mix.json`. `time_scale` speeds every fade up (tests use 0.01).

**Sound Test**: `game/audio/sound_test.tscn` auditions everything by category, switches music states,
layers ambience, fires stings and has a slider per bus. `-- --screenshot=<abs path.png>` saves a
screenshot and quits.

## Files

```
tools/audio/
  recipes.json            every sound: id, generator, seed, variants, params, loudness target, bus, tags
  build_audio.py          renders recipes -> WAV (build folder) -> loudness -> OGG, writes the catalog
  audit_audio.py          clipping, DC, clicks, loop seams, LUFS table, spectrogram PNGs
  lantern_dsp.py          numpy DSP: filters, oscillators, modal synthesis, reverb, BS.1770 loudness
  lantern_instruments.py  harp, lute, strings, flute, choir, horn, drums, bells + the little sequencer
  lantern_music.py        the score (all tracks, stings and musical moments)
  lantern_sfx.py          the sound effects
  lantern_ambience.py     the ambience loops
  lantern_creatures.py    creature voices: ghouls, wolves, boar, big cat, goblins, specters (+ claw hits, rustling)
  lantern_foley.py        brawl (chairs, bottles, mugs, crowds), fire, alarm gong, war horn, bell, traps
  lantern_ambience2.py    night meadow and its hush, grass rustle, burning building, cottage, goblin camp
  lantern_music2.py       tension, the tavern reel (bowed fiddle), horror and dramatic stings
  lantern_music3.py       combat variety (undead, beasts, brawl, goblins, bandits), the _hi intensity layers,
                          combat intro stings, the small victory, the dice result stings
  lantern_music4.py       reprises of the menu theme (one-shot), Greenhaven day / night / town
  lantern_music5.py       a small arranger (`place`) and the themes for places: Aranthor day / night / town, a quiet
                          house, a cave, and a day theme for each other kingdom
  lantern_music6.py       combat for the big monsters (ogres, trolls, giants) + its _hi layer and intro sting
  lantern_music7.py       the realms by night: each realm's day tune set for the dark (uses lantern_music5.place)
  lantern_ambience3.py    more beds (day and night per environment, rain, storm, snow, deep places, a cellar) and
                          the spots
assets/audio/
  audio_catalog.json      generated: id, category, files, volume_db, pitch_variation, loop, bus, tags, seconds,
                          source (the function and seed that render it) and licence
  audio_mix.json          hand-edited: buses, fades, ducking, music states, ambience scenes, moments
  music/ stings/ ambience/ sfx/{ui,dice,table,combat,footsteps,magic,moments,creatures,foley,spot}/
```

## Building

Python 3 with numpy and Pillow, and ffmpeg (with libvorbis) on the PATH.

```
python -I tools/audio/build_audio.py                  # builds what changed (everything the first time, ~5 min)
python -I tools/audio/build_audio.py --only magic. ui # ids starting with these
python -I tools/audio/build_audio.py --force          # ignore the cache
python -I tools/audio/build_audio.py --imports <mirror>  # copy .import files (uids) from a Godot import, fix loop flags
python -I tools/audio/audit_audio.py --readme         # audit everything, refresh the table below
python -I tools/audio/audit_audio.py --files a.ogg --spectrograms out/
```

Intermediate WAVs and the cache live outside the repo (`LANTERN_AUDIO_BUILD`, default the temp folder).
To change a sound: edit its recipe (seed, params, target) or its function, rebuild with `--only`.

Loops: Godot's `.import` files carry `loop=true` for every music and ambience file (the build seeds or
fixes them), and the director also sets `loop` on the stream when it loads it.

## Loudness

| What | Method | Target |
|---|---|---|
| Music | ffmpeg `loudnorm`, two passes, linear gain, -1.5 dBTP | -20 LUFS integrated (explore beds -24, dungeon and tension -23, town and tavern -21, boss -19) |
| Ambience | same | -26 LUFS (storm -20, blizzard -21, tavern and fire_large -24, cottage and goblin_camp -27, meadow_hush -29: the hush is meant to feel like the night went quiet; grass_rustle -22, a positional loop on the Effects bus) |
| SFX | max momentary loudness (BS.1770, 400 ms), up to 6 dB look-ahead limiting, -3 dBTP | combat -16, creatures -17 (ghoul screech -16, idle hiss and goblin chatter -19, feeding and grass approach -20), magic -17, dice -18, foley -18 (mugs -20), table -20, footsteps -22 |
| UI | same as SFX | -22 (hover -30, typing -32: they happen constantly) |
| Stings | same as SFX | -15 |
| Music, batch 2 | as music | combat variety -20, the `_hi` layers -22 (boss_hi -21: they sit on top of a full track), place day / night themes -24, towns -21, cave -23 |
| Reprises | as music (category `reprise`, one-shot) | -22 (night -23, fiddle -21) |
| Ambience, batch 2 | as ambience | -26 (rain_heavy, wind_storm, tavern_bard -24, rain_roof -25, cellar -27, snow_hush -29) |
| Spots | as SFX (category `spot`, mono, Ambience bus) | -26: they are sprinkled over a bed, never in front of it |
| Dice result stings | as SFX | -24 (`dice.roll_success`, `roll_fail`, `roll_nat20`, `roll_nat1`, all under 1.5 s) |

`loudnorm` needs about 3 s of audio to measure anything, so short sounds are normalized in Python to
a maximum-momentary target instead. Very short, peaky impacts (punches, arrow hits, stone steps) stop
at the peak ceiling a few dB under their target: they still read as loud because they're all attack.

## How the sounds are made

- **Impacts** (dice, tokens, weapons, doors, footsteps): modal synthesis, sums of decaying inharmonic
  partials (resin die, wooden tray, board, blade, shield boss, stone) plus a band-passed noise
  transient. The dice are a little physics model: bounces with shrinking gaps, a tumble of edge hits,
  then the rocking settle, all ringing the same wooden tray.
- **Creaks** (doors, chests, bow, floorboards): stick-slip friction pulse trains through narrow
  resonances, with the slip rate following the motion.
- **Whooshes** (swings, arrows, misses, wings): pink noise through a moving band-pass (STFT filter)
  with a swell-and-fall envelope; arrows get a Doppler-ish fall.
- **Magic**: one recipe per 5e damage type (fire roar and crackle, crystalline cold, buzzing
  lightning arcs, a thunder boom, acid fizz and bubbles, poison gas and a sick detuned drone, necrotic
  swell with breath through drifting vowel formants, a radiant choir and bells, a force "thoom",
  a psychic ring-modulated warble) plus heal, buff, debuff, fizzle and concentration break.
- **Creatures**: a glottal pulse source with jitter, sub-harmonics and roughness through
  vowel-like formants scaled by size. The generic growls are deliberately not any real animal.
- **Creature voices** (lantern_creatures.py): the same source with formants that move over time (an STFT
  filter interpolating vowel tables), consonant noises and a little gibberish sequencer (syllables with
  pitch contours, no words). Ghouls are human throats pushed past breaking: a split second pitch
  (biphonation), period doubling, vocal fry, distortion, a death rattle and wet gurgles; feeding is
  chewing cycles of squelch, bone crunch and sinew tearing (stick-slip). Wolves howl in near-pure tones
  that glide up a fifth or so and hold, as real howls do; snarls are rough low voices with a bared-teeth
  hiss. The boar squeals high and harsh and gallops in on soft ground; the big cat hisses, then growls up
  into a snarl. Goblins are small throats (formants about 1.4x an adult's), nasal and raspy. Specters
  are thin detuned voices with a reverse-reverb swell and a long tail.
- **Foley** (lantern_foley.py): breakage is modal (wood, glass, pewter) plus fracture crackle and
  debris that bounces with shrinking gaps; crowds are a few dozen short shouted voices from the creature
  voice model, with claps, thumps and whistles; fire is a low-pass sweep ("whoomph") into crackle, and
  steam is a hiss that brightens and dies; the gong and bell are modal metal.
- **Ambience**: band-limited noise beds with slow gusts, resonant whistles that ride the wind,
  scattered events (birds as FM chirps and trills, crickets, owls, frogs, drips as rising-pitch
  bubbles, rain droplets, fire pops, mug clinks), a crowd murmur made of glottal sources through
  drifting vowel formants (syllable rhythm, no words), waves, thunder rolls. Everything is circular,
  so the loops have no seam: noise is filtered on the loop-length buffer, oscillators fit a whole
  number of cycles, and events that run past the end wrap onto the start. The night meadow adds field
  crickets in steady rhythms, a far tree cricket's trill and a tawny owl's call (hoot, pause, short hoot,
  quavering hoot); the burning building has a gusting roar, timbers splitting and groaning and the odd
  collapse; the goblin camp is chatter muffled by a tunnel, a cook fire and hens.
- **Ambience, batch 2** (lantern_ambience3.py): day and night beds per environment (fields, forests, villages,
  houses, rivers, a graveyard, ruins, a cave, a deep dungeon, the mountains; nights for the swamp, the coast and
  the town; a cellar under a lived-in house), heavy rain, rain on a roof, a dry gale and a
  snowy hush, 70-92 s long and mostly not 64 s, so stacked beds drift against each other. New critters:
  katydids, toad trills, bullfrogs, the tawny owl's sharp "ke-wick", an eagle owl's deep hoot, sparrows, blackbirds, a cuckoo,
  larks, chaffinches, crows, rats; plus a smithy, carts, doors, gates and settling timbers. Peaks are softened
  (`settle`: soft clip, then the top octave rolled off on the loop) so true peaks stay near sample peaks.
- **Spots** (category `spot`, Ambience bus, mono, 3-4 takes each): short one-shots for the game to scatter
  over a bed at random times and places (owl, far wolf, bird call, frog, far dog, wood creak, echoing drip,
  far thunder, chains, rats, a passing cart, the smith's hammer, crow, gate, settling stones, lark, and for
  the menu cabin a log settling in the fire, a chair creak and a mug set down). They start and end in silence.
- **Music**: additive harp and lute (plucked partials with frequency-dependent decay), band-limited
  detuned saw strings, breathy flute (near-sine + filtered breath + delayed vibrato), formant choir,
  brass with an opening filter, frame drums, taiko, toms, timpani, bells, all through a synthetic
  stereo hall (convolution with a generated impulse response whose decay shortens with frequency).
  Loops are folded: notes and reverb that ring past the end are added onto the start. The tavern reel
  adds a bowed fiddle (a saw whose brightness follows the bow, a scoop into the pitch, vibrato on held
  notes, bow-hair noise and a rosin scratch, and a violin body on its bus).

### The motif

All the music hangs on one figure in D Dorian: **D - A . G F | E F G A** (a rising fifth that steps
back down and climbs again), answered by **C - A . G F | E . D D**.

| Track | Bars, tempo | How the motif appears |
|---|---|---|
| Main menu (2:57) | 56 bars of 4/4 at 76, D Dorian | flute melody; strings, choir and horns carry it in the climax; harp solo in the break |
| Exploration 1 (2:40) | 44 bars at 66 | far-off flute, slowed down, twice; pad + sparse harp |
| Exploration 2 (2:40) | 64 bars of 3/4 at 72, G Mixolydian | alto flute in 3/4; celesta arpeggios, hummed choir |
| Town / tavern (2:00) | 104 bars of 6/8, dotted quarter 104, D Mixolydian | it's the jig's first phrase (AABB x3: lute, then whistle and drone, then shaker) |
| Dungeon (2:32) | 38 bars at 60, A Phrygian | celesta fragments over a drone, cluster swells, heartbeat drum |
| Combat (1:58) | 68 bars at 138, D minor | augmented in the low brass, then high strings; string ostinato, frame drums, taiko, tom fills |
| Boss (2:02) | 64 bars at 126, C Phrygian | lowest brass, doubled; chanting choir stabs, heavier taiko |
| Tension (2:00) | 28 bars at 56, D Phrygian | the motif slowed to a crawl in the low harp, then bent (A flat); Phrygian string swells over a D drone, a distant heartbeat, glassy harmonics |
| Tavern (2:20) | 64 bars of 4/4 at 110, G Mixolydian | a reel, AABB twice: fiddle lead (cuts and double stops the second time), cittern boom-chick and a low doubling, bodhran; its A part climbs D A G F like the motif |
| Victory / level up / defeat stings | 6-11 s | major fanfare / harp glissando and bells / minor, slow |
| Horror / dramatic stings | 5.5-6.5 s | a low boom, a tremolo cluster and a screeching glissando / a D minor hit swelling to an unresolved A |
| Combat / boss `_hi` layers | exactly the base track's bars, tempo and sample count | no tune of their own: 16th-note strings on the base's chords, brass (and, for the boss, choir) stabs in 3+3+2, war drums, anvils; start them in sync with the base and fade them in |
| Combat: undead (1:49) | 60 bars at 132 | the motif with a flat fifth (D Ab G F, Eb F G Ab) in the brass over a creeping half-step ostinato; col legno, chant, string screeches |
| Combat: beasts (1:47) | 64 bars at 144 | a hunting-horn call on the motif over 3+3+2 tribal drums; strings sliding up like howls |
| Combat: brawl (1:48) | 52 bars of 8/8 at 116 | a D Dorian reel built on the motif: fiddle, cittern, bodhran, chopping bass; `_hi` adds stamping, claps, bones and a second fiddle |
| Combat: goblins (1:41) | 64 bars at 152 | the motif skittering on a xylophone, sneaky pizzicato, a reedy bassoon, piccolo jeers |
| Combat: bandits (1:52) | 56 bars at 120 | a field-drum march with the motif as the march tune in the brass |
| Combat: monsters (1:47) | 48 bars at 108 | ogres, trolls, giants: a half-time stomp, the motif augmented in the low brass over a 3+3+2 string crunch, choir roars, a high string lament in the middle |
| Combat intro stings | 2-4 s | one per combat flavour, each a fragment of its track (screech, horn call, xylophone run, snare roll, fiddle run, two stomps and a roar) |
| Reprises (one-shot, 65-90 s) | the menu theme's tune and chords | solo harp; slow flute at night; on the road (walking pizzicato); the tavern fiddler |
| Greenhaven day / night / town | 6/8, 3/4, 3/4 (village dance) | the motif in compound time on a recorder / a celesta music box / the dance tune |
| Aranthor day / night / town | 4/4 at 80, 6/8 barcarolle, hornpipe | a stately horn tune; harp rocking like the swell with a far horn; fiddle and whistle in D Mixolydian |
| House, cave | 3/4 at 63; 4/4 at 56 | a lute and a soft recorder; celesta drops echoing over a drone |
| Kingdom day themes | 100-128 s each | Frosthaven: high strings and celesta in 3/4. Zephyrcliff: a flute lament in D Phrygian. Drakonia: low brass, anvils, big drums. Xanthe: D Lydian harp and celesta. Emberwood: 6/8 whistle. Mirefen: bassoon over a drone. Sunreach: bright strumming and tambourine |
| Kingdom night themes | 100-112 s each | the same realm's day tune, slower and softer: celesta, alto flute and low strings over a choir or warm pad, bells, no drums (Drakonia keeps a smouldering string pulse and a heartbeat) |
| Dice result stings | 0.96-1.46 s | success: a chime rising a fifth (the motif's first step); nat 20: the motif's head as a tiny fanfare; fail and nat 1: a soft thud, a muted brass slide down a fifth ("unlucky, not unkind") |

## Audit

`audit_audio.py` decodes every OGG and checks: clipped samples, true peak, DC offset, clicks
(isolated second-difference spikes far above their neighbourhood), that one-shots start and end at
silence, and for loops that the end flows into the start (the jump from the last sample to the first
compared with the file's own sample-to-sample steps, and the level change across the seam compared
with the level changes at 300 random points). Music loops start on a downbeat, so their level rises at
the seam by design while the waveform itself is continuous.

<!-- AUDIT:BEGIN -->
| File | Length | Loop | Integrated LUFS | Max momentary LUFS | True peak dBTP | Clicks | Seam |
|---|---|---|---|---|---|---|---|
| ambience/amb_arcane_hum.ogg | 64.0 s | yes | -26.9 | -22.6 | -13.5 | 0 | 0.32x, +0.2 dB |
| ambience/amb_blizzard.ogg | 72.0 s | yes | -21.1 | -16.5 | -6.7 | 0 | 0.18x, +2.4 dB |
| ambience/amb_campfire.ogg | 64.0 s | yes | -28.3 | -23.9 | -1.0 | 0 | 0.13x, -1.8 dB |
| ambience/amb_cave_deep.ogg | 86.0 s | yes | -26.1 | -19.0 | -9.4 | 0 | 0.10x, +1.0 dB |
| ambience/amb_cave_drips.ogg | 64.0 s | yes | -26.2 | -19.8 | -6.0 | 0 | 0.52x, -3.8 dB |
| ambience/amb_cellar.ogg | 68.0 s | yes | -27.1 | -16.2 | -10.3 | 0 | 0.10x, +0.7 dB |
| ambience/amb_coast_night.ogg | 86.0 s | yes | -26.1 | -17.3 | -9.8 | 0 | 0.08x, -1.6 dB |
| ambience/amb_cottage.ogg | 64.0 s | yes | -27.2 | -20.3 | -8.5 | 0 | 0.01x, +3.5 dB |
| ambience/amb_dungeon.ogg | 72.0 s | yes | -26.0 | -15.7 | -4.9 | 0 | 0.07x, +0.7 dB |
| ambience/amb_dungeon_deep.ogg | 92.0 s | yes | -26.1 | -17.1 | -7.3 | 0 | 0.58x, -0.0 dB |
| ambience/amb_field_day.ogg | 78.0 s | yes | -26.1 | -18.5 | -7.9 | 0 | 0.19x, -0.3 dB |
| ambience/amb_field_night.ogg | 76.0 s | yes | -26.1 | -21.6 | -4.2 | 0 | 0.14x, -2.4 dB |
| ambience/amb_fire_large.ogg | 64.0 s | yes | -24.3 | -18.4 | -5.7 | 0 | 0.18x, +1.3 dB |
| ambience/amb_forest_day.ogg | 64.0 s | yes | -26.1 | -16.3 | -8.8 | 0 | 0.11x, -0.3 dB |
| ambience/amb_forest_day_2.ogg | 82.0 s | yes | -26.0 | -17.1 | -9.1 | 0 | 0.08x, +0.3 dB |
| ambience/amb_forest_night.ogg | 64.0 s | yes | -26.0 | -19.5 | -5.1 | 0 | 0.05x, +1.3 dB |
| ambience/amb_forest_night_2.ogg | 88.0 s | yes | -26.0 | -20.3 | -2.1 | 0 | 0.11x, -0.7 dB |
| ambience/amb_goblin_camp.ogg | 64.0 s | yes | -27.2 | -18.7 | -7.8 | 0 | 0.23x, -1.6 dB |
| ambience/amb_grass_rustle.ogg | 64.0 s | yes | -22.6 | -15.3 | -1.9 | 0 | 0.03x, +0.6 dB |
| ambience/amb_graveyard_night.ogg | 80.0 s | yes | -26.0 | -16.1 | -8.3 | 0 | 0.10x, -2.0 dB |
| ambience/amb_house_night.ogg | 74.0 s | yes | -26.0 | -20.2 | -10.7 | 0 | 0.43x, -0.8 dB |
| ambience/amb_lava.ogg | 64.0 s | yes | -25.0 | -19.0 | -7.8 | 0 | 0.04x, -3.8 dB |
| ambience/amb_meadow_day.ogg | 64.0 s | yes | -26.0 | -17.8 | -9.0 | 0 | 0.06x, -0.4 dB |
| ambience/amb_meadow_hush.ogg | 64.0 s | yes | -29.2 | -25.8 | -15.1 | 0 | 0.66x, +0.2 dB |
| ambience/amb_meadow_night.ogg | 64.0 s | yes | -26.1 | -18.3 | -8.2 | 0 | 0.25x, -1.9 dB |
| ambience/amb_mountain_wind.ogg | 72.0 s | yes | -25.1 | -19.5 | -9.5 | 0 | 0.24x, +1.0 dB |
| ambience/amb_mountains_day.ogg | 84.0 s | yes | -26.1 | -19.3 | -10.2 | 0 | 0.63x, +0.0 dB |
| ambience/amb_mountains_night.ogg | 90.0 s | yes | -26.0 | -19.9 | -8.9 | 0 | 0.18x, -1.4 dB |
| ambience/amb_rain_heavy.ogg | 84.0 s | yes | -24.0 | -23.3 | -13.8 | 0 | 0.41x, +0.7 dB |
| ambience/amb_rain_light.ogg | 64.0 s | yes | -26.1 | -23.9 | -14.4 | 0 | 0.35x, -1.5 dB |
| ambience/amb_rain_roof.ogg | 78.0 s | yes | -25.2 | -23.0 | -12.2 | 0 | 0.49x, -0.3 dB |
| ambience/amb_river.ogg | 64.0 s | yes | -26.1 | -24.8 | -13.6 | 0 | 0.25x, -0.9 dB |
| ambience/amb_river_night.ogg | 84.0 s | yes | -26.2 | -19.5 | -11.7 | 0 | 0.51x, -0.6 dB |
| ambience/amb_ruins_day.ogg | 74.0 s | yes | -26.9 | -19.6 | -2.1 | 0 | 0.47x, +0.2 dB |
| ambience/amb_ruins_wind.ogg | 72.0 s | yes | -26.1 | -18.2 | -2.3 | 0 | 0.29x, -0.1 dB |
| ambience/amb_sea_shore.ogg | 72.0 s | yes | -24.9 | -16.4 | -6.8 | 0 | 0.02x, -0.4 dB |
| ambience/amb_snow_hush.ogg | 70.0 s | yes | -29.5 | -20.8 | -1.8 | 0 | 0.34x, +0.8 dB |
| ambience/amb_storm.ogg | 72.0 s | yes | -20.0 | -17.4 | -4.4 | 0 | 0.23x, -0.2 dB |
| ambience/amb_swamp.ogg | 64.0 s | yes | -26.3 | -16.0 | -7.1 | 0 | 0.14x, -1.2 dB |
| ambience/amb_swamp_night.ogg | 82.0 s | yes | -26.1 | -19.0 | -11.6 | 0 | 0.39x, -3.4 dB |
| ambience/amb_tavern.ogg | 64.0 s | yes | -24.8 | -18.4 | -3.1 | 0 | 0.77x, -0.7 dB |
| ambience/amb_tavern_bard.ogg | 90.0 s | yes | -24.0 | -18.6 | -8.8 | 0 | 0.20x, +5.9 dB |
| ambience/amb_town_crowd.ogg | 64.0 s | yes | -26.0 | -19.9 | -8.2 | 0 | 0.59x, -4.6 dB |
| ambience/amb_town_night.ogg | 76.0 s | yes | -26.2 | -18.9 | -9.8 | 0 | 0.80x, +1.0 dB |
| ambience/amb_village_day.ogg | 80.0 s | yes | -26.3 | -18.9 | -8.7 | 0 | 0.18x, +1.0 dB |
| ambience/amb_village_night.ogg | 70.0 s | yes | -26.0 | -19.2 | -6.6 | 0 | 0.11x, +0.8 dB |
| ambience/amb_wind_storm.ogg | 88.0 s | yes | -24.1 | -16.6 | -8.1 | 0 | 0.16x, -1.4 dB |
| music/music_aranthor_day.ogg | 102.0 s | yes | -23.9 | -18.8 | -11.8 | 0 | 0.29x, -0.3 dB |
| music/music_aranthor_night.ogg | 103.6 s | yes | -23.9 | -20.0 | -11.5 | 0 | 0.25x, -0.1 dB |
| music/music_aranthor_town.ogg | 101.5 s | yes | -20.9 | -15.7 | -6.2 | 0 | 0.12x, +9.7 dB |
| music/music_boss.ogg | 121.9 s | yes | -19.0 | -14.9 | -4.7 | 0 | 0.22x, +0.8 dB |
| music/music_boss_hi.ogg | 121.9 s | yes | -21.0 | -16.9 | -6.7 | 0 | 0.18x, +2.6 dB |
| music/music_cave.ogg | 111.4 s | yes | -22.9 | -15.5 | -7.3 | 0 | 0.08x, +1.0 dB |
| music/music_combat.ogg | 118.3 s | yes | -20.0 | -15.5 | -3.5 | 0 | 0.06x, +4.3 dB |
| music/music_combat_bandits.ogg | 112.0 s | yes | -20.0 | -16.0 | -5.4 | 0 | 0.34x, -1.5 dB |
| music/music_combat_bandits_hi.ogg | 112.0 s | yes | -22.0 | -18.0 | -6.7 | 0 | 0.15x, -1.6 dB |
| music/music_combat_beasts.ogg | 106.7 s | yes | -20.0 | -15.9 | -6.2 | 0 | 0.07x, -0.7 dB |
| music/music_combat_beasts_hi.ogg | 106.7 s | yes | -22.0 | -17.1 | -6.4 | 0 | 0.17x, +2.0 dB |
| music/music_combat_brawl.ogg | 107.6 s | yes | -20.0 | -16.1 | -7.0 | 0 | 0.13x, +4.4 dB |
| music/music_combat_brawl_hi.ogg | 107.6 s | yes | -22.0 | -19.3 | -4.5 | 0 | 0.10x, +10.6 dB |
| music/music_combat_goblins.ogg | 101.1 s | yes | -19.9 | -16.0 | -4.5 | 0 | 0.12x, -0.5 dB |
| music/music_combat_goblins_hi.ogg | 101.1 s | yes | -22.0 | -19.1 | -8.8 | 0 | 0.19x, +0.3 dB |
| music/music_combat_hi.ogg | 118.3 s | yes | -22.0 | -17.3 | -7.1 | 0 | 0.28x, -4.2 dB |
| music/music_combat_monsters.ogg | 106.7 s | yes | -20.0 | -15.8 | -4.3 | 0 | 0.26x, +0.4 dB |
| music/music_combat_monsters_hi.ogg | 106.7 s | yes | -22.0 | -18.0 | -7.0 | 0 | 0.13x, +4.4 dB |
| music/music_combat_undead.ogg | 109.1 s | yes | -20.0 | -15.4 | -5.1 | 0 | 0.59x, -0.3 dB |
| music/music_combat_undead_hi.ogg | 109.1 s | yes | -22.1 | -18.7 | -8.1 | 0 | 0.24x, +3.3 dB |
| music/music_drakonia_day.ogg | 104.3 s | yes | -23.9 | -19.2 | -9.0 | 0 | 0.07x, +10.5 dB |
| music/music_drakonia_night.ogg | 106.7 s | yes | -23.9 | -19.4 | -10.5 | 0 | 0.17x, +6.3 dB |
| music/music_dungeon.ogg | 152.0 s | yes | -22.9 | -16.4 | -6.2 | 0 | 0.05x, +8.1 dB |
| music/music_emberwood_day.ogg | 102.0 s | yes | -23.9 | -19.6 | -10.9 | 0 | 0.05x, +1.2 dB |
| music/music_emberwood_night.ogg | 110.8 s | yes | -23.9 | -19.4 | -11.9 | 0 | 0.11x, +0.9 dB |
| music/music_explore_1.ogg | 160.0 s | yes | -23.9 | -20.0 | -11.5 | 0 | 0.25x, +0.1 dB |
| music/music_explore_2.ogg | 160.0 s | yes | -24.0 | -20.1 | -10.2 | 0 | 0.39x, +3.5 dB |
| music/music_frosthaven_day.ogg | 105.0 s | yes | -23.9 | -19.2 | -11.7 | 0 | 0.13x, +0.0 dB |
| music/music_frosthaven_night.ogg | 102.0 s | yes | -23.9 | -18.0 | -10.2 | 0 | 0.15x, +1.2 dB |
| music/music_greenhaven_day.ogg | 102.9 s | yes | -23.9 | -19.7 | -11.6 | 0 | 0.05x, +5.5 dB |
| music/music_greenhaven_night.ogg | 108.0 s | yes | -23.9 | -18.0 | -11.0 | 0 | 0.05x, +2.0 dB |
| music/music_greenhaven_town.ogg | 103.6 s | yes | -20.9 | -16.2 | -9.4 | 0 | 0.07x, +12.6 dB |
| music/music_house_quiet.ogg | 102.9 s | yes | -23.9 | -20.0 | -11.5 | 0 | 0.08x, +7.8 dB |
| music/music_menu.ogg | 176.8 s | yes | -19.9 | -15.6 | -4.9 | 0 | 0.18x, +1.6 dB |
| music/music_mirefen_day.ogg | 116.4 s | yes | -23.9 | -20.1 | -11.3 | 0 | 0.27x, +5.9 dB |
| music/music_mirefen_night.ogg | 112.0 s | yes | -24.0 | -19.5 | -11.1 | 0 | 0.37x, +3.2 dB |
| music/music_reprise_fiddle.ogg | 65.2 s |  | -21.0 | -17.7 | -7.8 | 0 |  |
| music/music_reprise_night.ogg | 90.0 s |  | -22.9 | -20.0 | -12.0 | 0 |  |
| music/music_reprise_solo.ogg | 85.5 s |  | -22.0 | -17.8 | -9.7 | 0 |  |
| music/music_reprise_travel.ogg | 71.2 s |  | -21.9 | -19.5 | -11.1 | 0 |  |
| music/music_sunreach_day.ogg | 104.3 s | yes | -23.9 | -18.8 | -9.8 | 0 | 0.09x, +0.2 dB |
| music/music_sunreach_night.ogg | 106.7 s | yes | -23.9 | -19.0 | -11.4 | 0 | 0.09x, -0.4 dB |
| music/music_tavern.ogg | 139.6 s | yes | -21.0 | -17.4 | -7.2 | 0 | 0.04x, +4.2 dB |
| music/music_tension.ogg | 120.0 s | yes | -23.0 | -18.4 | -10.1 | 0 | 0.17x, -1.6 dB |
| music/music_town.ogg | 120.0 s | yes | -20.9 | -17.9 | -6.7 | 0 | 0.02x, +6.9 dB |
| music/music_xanthe_day.ogg | 108.0 s | yes | -23.9 | -19.5 | -11.9 | 0 | 0.05x, +3.5 dB |
| music/music_xanthe_night.ogg | 109.1 s | yes | -23.9 | -19.6 | -11.1 | 0 | 0.05x, +2.5 dB |
| music/music_zephyrcliff_day.ogg | 128.0 s | yes | -23.9 | -19.9 | -12.4 | 0 | 0.10x, +0.6 dB |
| music/music_zephyrcliff_night.ogg | 102.9 s | yes | -23.9 | -19.0 | -10.5 | 0 | 0.24x, -0.3 dB |
| sfx/combat/combat_arrow_hit_01.ogg | 0.5 s |  | -21.3 | -21.3 | -3.7 | 0 |  |
| sfx/combat/combat_arrow_hit_02.ogg | 0.5 s |  | -20.8 | -20.8 | -3.4 | 0 |  |
| sfx/combat/combat_arrow_hit_03.ogg | 0.5 s |  | -20.8 | -20.8 | -3.5 | 0 |  |
| sfx/combat/combat_arrow_whoosh_01.ogg | 0.3 s |  | -20.3 | -20.3 | -3.8 | 0 |  |
| sfx/combat/combat_arrow_whoosh_02.ogg | 0.3 s |  | -20.2 | -20.2 | -4.4 | 0 |  |
| sfx/combat/combat_arrow_whoosh_03.ogg | 0.3 s |  | -20.4 | -20.4 | -2.6 | 0 |  |
| sfx/combat/combat_axe_chop_01.ogg | 1.1 s |  | -20.3 | -18.8 | -3.1 | 0 |  |
| sfx/combat/combat_axe_chop_02.ogg | 1.1 s |  | -20.3 | -18.8 | -3.5 | 0 |  |
| sfx/combat/combat_axe_chop_03.ogg | 1.1 s |  | -20.4 | -18.9 | -3.5 | 0 |  |
| sfx/combat/combat_body_fall_01.ogg | 1.7 s |  | -19.7 | -17.7 | -3.4 | 0 |  |
| sfx/combat/combat_body_fall_02.ogg | 1.7 s |  | -20.0 | -17.8 | -3.6 | 0 |  |
| sfx/combat/combat_body_fall_03.ogg | 1.7 s |  | -20.1 | -17.5 | -3.3 | 0 |  |
| sfx/combat/combat_bow_draw_01.ogg | 0.9 s |  | -22.9 | -22.2 | -3.5 | 0 |  |
| sfx/combat/combat_bow_draw_02.ogg | 0.9 s |  | -23.2 | -22.2 | -4.0 | 0 |  |
| sfx/combat/combat_bow_release_01.ogg | 0.5 s |  | -18.0 | -18.0 | -3.5 | 0 |  |
| sfx/combat/combat_bow_release_02.ogg | 0.5 s |  | -18.0 | -18.0 | -3.4 | 0 |  |
| sfx/combat/combat_bow_release_03.ogg | 0.5 s |  | -18.0 | -18.0 | -3.5 | 0 |  |
| sfx/combat/combat_claw_hit_01.ogg | 0.8 s |  | -20.5 | -19.5 | -2.8 | 0 |  |
| sfx/combat/combat_claw_hit_02.ogg | 0.5 s |  | -20.1 | -20.1 | -3.2 | 0 |  |
| sfx/combat/combat_claw_hit_03.ogg | 0.8 s |  | -21.9 | -20.9 | -3.4 | 0 |  |
| sfx/combat/combat_crit_impact_01.ogg | 1.8 s |  | -17.5 | -14.3 | -3.2 | 0 |  |
| sfx/combat/combat_crit_impact_02.ogg | 1.7 s |  | -17.5 | -14.1 | -3.3 | 0 |  |
| sfx/combat/combat_mace_thud_01.ogg | 1.1 s |  | -20.4 | -19.1 | -3.6 | 0 |  |
| sfx/combat/combat_mace_thud_02.ogg | 0.8 s |  | -20.0 | -19.4 | -3.4 | 0 |  |
| sfx/combat/combat_mace_thud_03.ogg | 0.8 s |  | -20.3 | -18.9 | -3.5 | 0 |  |
| sfx/combat/combat_miss_01.ogg | 0.5 s |  | -20.3 | -20.2 | -3.9 | 0 |  |
| sfx/combat/combat_miss_02.ogg | 0.6 s |  | -20.3 | -20.3 | -5.7 | 0 |  |
| sfx/combat/combat_miss_03.ogg | 0.5 s |  | -20.3 | -20.3 | -5.6 | 0 |  |
| sfx/combat/combat_punch_01.ogg | 0.3 s |  | -22.8 | -22.8 | -3.6 | 0 |  |
| sfx/combat/combat_punch_02.ogg | 0.3 s |  | -22.9 | -22.9 | -3.7 | 0 |  |
| sfx/combat/combat_punch_03.ogg | 0.3 s |  | -22.3 | -22.3 | -3.4 | 0 |  |
| sfx/combat/combat_shield_block_01.ogg | 1.4 s |  | -22.3 | -17.6 | -3.3 | 0 |  |
| sfx/combat/combat_shield_block_02.ogg | 1.4 s |  | -22.8 | -17.4 | -3.6 | 0 |  |
| sfx/combat/combat_shield_block_03.ogg | 1.4 s |  | -22.1 | -17.2 | -3.4 | 0 |  |
| sfx/combat/combat_sword_clash_01.ogg | 1.3 s |  | -20.6 | -16.0 | -4.8 | 0 |  |
| sfx/combat/combat_sword_clash_02.ogg | 1.3 s |  | -20.6 | -16.0 | -4.5 | 0 |  |
| sfx/combat/combat_sword_clash_03.ogg | 1.3 s |  | -21.0 | -16.0 | -4.8 | 0 |  |
| sfx/combat/combat_sword_clash_04.ogg | 1.3 s |  | -20.5 | -16.0 | -6.5 | 0 |  |
| sfx/combat/combat_sword_hit_01.ogg | 0.7 s |  | -21.3 | -20.5 | -3.1 | 0 |  |
| sfx/combat/combat_sword_hit_02.ogg | 0.7 s |  | -20.7 | -19.9 | -3.2 | 0 |  |
| sfx/combat/combat_sword_hit_03.ogg | 0.7 s |  | -20.5 | -19.6 | -3.3 | 0 |  |
| sfx/combat/combat_sword_hit_04.ogg | 0.7 s |  | -21.2 | -20.4 | -3.4 | 0 |  |
| sfx/combat/combat_sword_swing_01.ogg | 0.3 s |  | -19.3 | -19.3 | -3.6 | 0 |  |
| sfx/combat/combat_sword_swing_02.ogg | 0.4 s |  | -19.3 | -19.3 | -4.3 | 0 |  |
| sfx/combat/combat_sword_swing_03.ogg | 0.3 s |  | -19.4 | -19.4 | -4.0 | 0 |  |
| sfx/combat/combat_sword_swing_04.ogg | 0.4 s |  | -19.3 | -19.3 | -3.4 | 0 |  |
| sfx/creatures/creature_boar_charge_01.ogg | 4.8 s |  | -23.5 | -17.2 | -7.1 | 0 |  |
| sfx/creatures/creature_boar_charge_02.ogg | 5.0 s |  | -22.6 | -17.2 | -3.3 | 0 |  |
| sfx/creatures/creature_boar_squeal_01.ogg | 1.3 s |  | -18.7 | -17.2 | -10.0 | 0 |  |
| sfx/creatures/creature_boar_squeal_02.ogg | 1.4 s |  | -19.4 | -17.0 | -11.5 | 0 |  |
| sfx/creatures/creature_cat_snarl_01.ogg | 2.1 s |  | -19.8 | -17.0 | -7.3 | 0 |  |
| sfx/creatures/creature_cat_snarl_02.ogg | 1.8 s |  | -20.2 | -17.0 | -7.9 | 0 |  |
| sfx/creatures/creature_ghoul_death_01.ogg | 2.6 s |  | -22.3 | -17.0 | -8.3 | 0 |  |
| sfx/creatures/creature_ghoul_death_02.ogg | 2.4 s |  | -22.2 | -17.0 | -10.5 | 0 |  |
| sfx/creatures/creature_ghoul_feed_01.ogg | 3.4 s |  | -22.8 | -20.1 | -4.5 | 0 |  |
| sfx/creatures/creature_ghoul_feed_02.ogg | 3.1 s |  | -22.6 | -20.1 | -3.5 | 0 |  |
| sfx/creatures/creature_ghoul_hiss_01.ogg | 1.7 s |  | -20.9 | -19.3 | -9.5 | 0 |  |
| sfx/creatures/creature_ghoul_hiss_02.ogg | 1.8 s |  | -20.9 | -19.2 | -10.0 | 0 |  |
| sfx/creatures/creature_ghoul_hiss_03.ogg | 1.8 s |  | -21.0 | -19.2 | -8.7 | 0 |  |
| sfx/creatures/creature_ghoul_hurt_01.ogg | 1.1 s |  | -20.3 | -17.0 | -6.4 | 0 |  |
| sfx/creatures/creature_ghoul_hurt_02.ogg | 0.9 s |  | -20.2 | -17.0 | -6.8 | 0 |  |
| sfx/creatures/creature_ghoul_screech_01.ogg | 2.3 s |  | -17.7 | -16.0 | -9.9 | 0 |  |
| sfx/creatures/creature_ghoul_screech_02.ogg | 1.7 s |  | -18.6 | -16.1 | -9.6 | 0 |  |
| sfx/creatures/creature_ghoul_screech_03.ogg | 1.9 s |  | -18.5 | -16.3 | -9.9 | 0 |  |
| sfx/creatures/creature_goblin_cackle_01.ogg | 1.4 s |  | -19.5 | -17.0 | -6.1 | 0 |  |
| sfx/creatures/creature_goblin_cackle_02.ogg | 1.7 s |  | -19.4 | -17.0 | -7.5 | 0 |  |
| sfx/creatures/creature_goblin_cackle_03.ogg | 1.7 s |  | -18.9 | -17.0 | -4.7 | 0 |  |
| sfx/creatures/creature_goblin_chatter_01.ogg | 2.9 s |  | -21.5 | -19.0 | -6.1 | 0 |  |
| sfx/creatures/creature_goblin_chatter_02.ogg | 2.8 s |  | -21.6 | -19.0 | -7.0 | 0 |  |
| sfx/creatures/creature_goblin_chatter_03.ogg | 3.9 s |  | -22.4 | -18.9 | -8.7 | 0 |  |
| sfx/creatures/creature_goblin_death_01.ogg | 1.7 s |  | -19.2 | -17.0 | -10.3 | 0 |  |
| sfx/creatures/creature_goblin_death_02.ogg | 1.7 s |  | -19.6 | -17.0 | -8.1 | 0 |  |
| sfx/creatures/creature_goblin_hurt_01.ogg | 0.9 s |  | -18.0 | -17.0 | -7.2 | 0 |  |
| sfx/creatures/creature_goblin_hurt_02.ogg | 0.6 s |  | -18.7 | -17.2 | -8.3 | 0 |  |
| sfx/creatures/creature_goblin_hurt_03.ogg | 0.8 s |  | -19.2 | -17.0 | -5.4 | 0 |  |
| sfx/creatures/creature_goblin_warcry_01.ogg | 2.5 s |  | -18.7 | -17.0 | -8.7 | 0 |  |
| sfx/creatures/creature_goblin_warcry_02.ogg | 2.5 s |  | -20.0 | -17.0 | -11.1 | 0 |  |
| sfx/creatures/creature_goblin_warcry_03.ogg | 1.9 s |  | -19.2 | -17.1 | -6.2 | 0 |  |
| sfx/creatures/creature_growl_huge_01.ogg | 2.8 s |  | -17.6 | -15.1 | -3.6 | 0 |  |
| sfx/creatures/creature_growl_huge_02.ogg | 2.8 s |  | -17.0 | -15.1 | -3.4 | 0 |  |
| sfx/creatures/creature_growl_huge_03.ogg | 3.0 s |  | -17.6 | -15.1 | -3.4 | 0 |  |
| sfx/creatures/creature_growl_medium_01.ogg | 1.5 s |  | -19.5 | -17.0 | -4.2 | 0 |  |
| sfx/creatures/creature_growl_medium_02.ogg | 1.9 s |  | -19.6 | -17.1 | -4.1 | 0 |  |
| sfx/creatures/creature_growl_medium_03.ogg | 1.8 s |  | -19.4 | -17.0 | -3.8 | 0 |  |
| sfx/creatures/creature_growl_small_01.ogg | 0.9 s |  | -19.4 | -17.0 | -6.5 | 0 |  |
| sfx/creatures/creature_growl_small_02.ogg | 0.8 s |  | -19.0 | -17.0 | -5.4 | 0 |  |
| sfx/creatures/creature_growl_small_03.ogg | 0.8 s |  | -19.0 | -17.0 | -6.5 | 0 |  |
| sfx/creatures/creature_rustle_approach_01.ogg | 5.8 s |  | -24.9 | -20.2 | -9.3 | 0 |  |
| sfx/creatures/creature_rustle_approach_02.ogg | 5.6 s |  | -25.3 | -20.2 | -7.9 | 0 |  |
| sfx/creatures/creature_specter_moan_01.ogg | 6.3 s |  | -23.0 | -18.9 | -9.6 | 0 |  |
| sfx/creatures/creature_specter_moan_02.ogg | 6.1 s |  | -21.3 | -19.0 | -8.3 | 0 |  |
| sfx/creatures/creature_specter_shriek_01.ogg | 6.5 s |  | -20.7 | -17.0 | -7.2 | 0 |  |
| sfx/creatures/creature_specter_shriek_02.ogg | 6.8 s |  | -19.8 | -17.1 | -6.5 | 0 |  |
| sfx/creatures/creature_wings_01.ogg | 0.9 s |  | -19.3 | -17.5 | -3.0 | 0 |  |
| sfx/creatures/creature_wings_02.ogg | 1.2 s |  | -19.4 | -17.1 | -3.3 | 0 |  |
| sfx/creatures/creature_wings_03.ogg | 1.5 s |  | -18.1 | -17.6 | -3.2 | 0 |  |
| sfx/creatures/creature_wolf_howl_01.ogg | 5.3 s |  | -20.6 | -16.9 | -8.7 | 0 |  |
| sfx/creatures/creature_wolf_howl_02.ogg | 5.7 s |  | -18.6 | -17.0 | -6.8 | 0 |  |
| sfx/creatures/creature_wolf_howl_03.ogg | 6.0 s |  | -20.1 | -17.0 | -7.2 | 0 |  |
| sfx/creatures/creature_wolf_snarl_01.ogg | 1.8 s |  | -18.7 | -17.1 | -7.3 | 0 |  |
| sfx/creatures/creature_wolf_snarl_02.ogg | 2.0 s |  | -19.2 | -17.1 | -7.2 | 0 |  |
| sfx/creatures/creature_wolf_snarl_03.ogg | 1.8 s |  | -18.9 | -17.1 | -6.9 | 0 |  |
| sfx/creatures/creature_wolf_yelp_01.ogg | 2.1 s |  | -21.9 | -17.0 | -4.6 | 0 |  |
| sfx/creatures/creature_wolf_yelp_02.ogg | 2.1 s |  | -20.4 | -17.1 | -2.9 | 0 |  |
| sfx/dice/dice_crit.ogg | 2.5 s |  | -19.6 | -16.0 | -5.6 | 0 |  |
| sfx/dice/dice_fumble.ogg | 2.4 s |  | -22.6 | -18.9 | -3.5 | 0 |  |
| sfx/dice/dice_roll_01.ogg | 1.2 s |  | -26.8 | -20.7 | -3.0 | 0 |  |
| sfx/dice/dice_roll_02.ogg | 1.0 s |  | -24.0 | -20.7 | -3.5 | 0 |  |
| sfx/dice/dice_roll_03.ogg | 1.0 s |  | -22.2 | -19.4 | -3.3 | 0 |  |
| sfx/dice/dice_roll_04.ogg | 0.9 s |  | -23.6 | -20.8 | -3.3 | 0 |  |
| sfx/dice/dice_roll_05.ogg | 1.0 s |  | -22.1 | -19.6 | -3.7 | 0 |  |
| sfx/dice/dice_roll_fail_01.ogg | 1.0 s |  | -28.2 | -24.0 | -12.1 | 0 |  |
| sfx/dice/dice_roll_fail_02.ogg | 1.0 s |  | -28.7 | -24.0 | -11.8 | 0 |  |
| sfx/dice/dice_roll_fail_03.ogg | 1.0 s |  | -28.5 | -24.0 | -12.5 | 0 |  |
| sfx/dice/dice_roll_many_01.ogg | 1.9 s |  | -22.6 | -18.5 | -3.3 | 0 |  |
| sfx/dice/dice_roll_many_02.ogg | 1.9 s |  | -23.0 | -18.8 | -3.4 | 0 |  |
| sfx/dice/dice_roll_many_03.ogg | 2.0 s |  | -24.5 | -18.8 | -3.1 | 0 |  |
| sfx/dice/dice_roll_nat1_01.ogg | 1.5 s |  | -25.3 | -24.0 | -15.2 | 0 |  |
| sfx/dice/dice_roll_nat1_02.ogg | 1.5 s |  | -25.5 | -24.0 | -14.2 | 0 |  |
| sfx/dice/dice_roll_nat20_01.ogg | 1.5 s |  | -26.7 | -24.0 | -11.1 | 0 |  |
| sfx/dice/dice_roll_nat20_02.ogg | 1.5 s |  | -26.5 | -24.0 | -13.0 | 0 |  |
| sfx/dice/dice_roll_success_01.ogg | 1.4 s |  | -26.9 | -24.0 | -14.5 | 0 |  |
| sfx/dice/dice_roll_success_02.ogg | 1.4 s |  | -26.3 | -24.0 | -14.4 | 0 |  |
| sfx/dice/dice_roll_success_03.ogg | 1.4 s |  | -27.2 | -24.0 | -14.2 | 0 |  |
| sfx/dice/dice_settle_01.ogg | 0.5 s |  | -24.9 | -22.8 | -3.6 | 0 |  |
| sfx/dice/dice_settle_02.ogg | 0.5 s |  | -25.3 | -22.9 | -3.4 | 0 |  |
| sfx/dice/dice_settle_03.ogg | 0.5 s |  | -26.1 | -24.2 | -2.9 | 0 |  |
| sfx/foley/foley_bell_toll.ogg | 9.8 s |  | -24.3 | -18.0 | -8.1 | 0 |  |
| sfx/foley/foley_bottle_break_01.ogg | 1.1 s |  | -22.5 | -18.0 | -4.4 | 0 |  |
| sfx/foley/foley_bottle_break_02.ogg | 1.1 s |  | -22.0 | -18.0 | -4.4 | 0 |  |
| sfx/foley/foley_bottle_break_03.ogg | 1.1 s |  | -21.9 | -18.1 | -6.0 | 0 |  |
| sfx/foley/foley_chair_smash_01.ogg | 1.9 s |  | -22.9 | -18.2 | -3.4 | 0 |  |
| sfx/foley/foley_chair_smash_02.ogg | 1.9 s |  | -21.9 | -18.1 | -3.3 | 0 |  |
| sfx/foley/foley_crowd_cheer_01.ogg | 3.0 s |  | -20.5 | -18.1 | -6.9 | 0 |  |
| sfx/foley/foley_crowd_cheer_02.ogg | 3.0 s |  | -19.8 | -18.1 | -6.4 | 0 |  |
| sfx/foley/foley_crowd_jeer_01.ogg | 2.8 s |  | -19.8 | -18.0 | -5.9 | 0 |  |
| sfx/foley/foley_crowd_jeer_02.ogg | 2.8 s |  | -20.4 | -18.0 | -7.8 | 0 |  |
| sfx/foley/foley_crowd_panic_01.ogg | 3.6 s |  | -19.7 | -18.0 | -7.2 | 0 |  |
| sfx/foley/foley_crowd_panic_02.ogg | 4.9 s |  | -22.2 | -18.1 | -8.0 | 0 |  |
| sfx/foley/foley_fire_extinguish_01.ogg | 3.0 s |  | -23.5 | -18.2 | -6.9 | 0 |  |
| sfx/foley/foley_fire_extinguish_02.ogg | 2.6 s |  | -23.6 | -18.2 | -6.5 | 0 |  |
| sfx/foley/foley_fire_ignite_01.ogg | 2.3 s |  | -22.8 | -18.1 | -5.4 | 0 |  |
| sfx/foley/foley_fire_ignite_02.ogg | 2.7 s |  | -23.2 | -18.1 | -4.7 | 0 |  |
| sfx/foley/foley_gong_01.ogg | 5.7 s |  | -21.7 | -18.0 | -8.1 | 0 |  |
| sfx/foley/foley_gong_02.ogg | 5.6 s |  | -21.9 | -17.9 | -8.7 | 0 |  |
| sfx/foley/foley_mug_clank_01.ogg | 0.9 s |  | -24.4 | -20.0 | -5.0 | 0 |  |
| sfx/foley/foley_mug_clank_02.ogg | 0.8 s |  | -24.1 | -21.3 | -3.3 | 0 |  |
| sfx/foley/foley_mug_clank_03.ogg | 1.0 s |  | -24.3 | -20.1 | -6.2 | 0 |  |
| sfx/foley/foley_pit_collapse_01.ogg | 2.0 s |  | -21.7 | -18.1 | -3.3 | 0 |  |
| sfx/foley/foley_pit_collapse_02.ogg | 2.0 s |  | -21.4 | -18.1 | -3.2 | 0 |  |
| sfx/foley/foley_snare_snap_01.ogg | 0.7 s |  | -21.0 | -19.3 | -3.9 | 0 |  |
| sfx/foley/foley_snare_snap_02.ogg | 0.7 s |  | -20.8 | -18.9 | -3.4 | 0 |  |
| sfx/foley/foley_war_horn_01.ogg | 4.9 s |  | -21.0 | -18.0 | -8.7 | 0 |  |
| sfx/foley/foley_war_horn_02.ogg | 5.2 s |  | -20.9 | -18.0 | -7.0 | 0 |  |
| sfx/footsteps/foot_grass_01.ogg | 0.2 s |  | -23.0 | -23.0 | -3.9 | 0 |  |
| sfx/footsteps/foot_grass_02.ogg | 0.2 s |  | -22.6 | -22.6 | -4.0 | 0 |  |
| sfx/footsteps/foot_grass_03.ogg | 0.2 s |  | -22.2 | -22.2 | -4.2 | 0 |  |
| sfx/footsteps/foot_grass_04.ogg | 0.2 s |  | -22.4 | -22.4 | -3.3 | 0 |  |
| sfx/footsteps/foot_mud_01.ogg | 0.4 s |  | -22.1 | -22.1 | -3.4 | 0 |  |
| sfx/footsteps/foot_mud_02.ogg | 0.4 s |  | -22.1 | -22.1 | -5.0 | 0 |  |
| sfx/footsteps/foot_mud_03.ogg | 0.4 s |  | -22.1 | -22.1 | -5.3 | 0 |  |
| sfx/footsteps/foot_mud_04.ogg | 0.4 s |  | -22.1 | -22.1 | -5.1 | 0 |  |
| sfx/footsteps/foot_snow_01.ogg | 0.3 s |  | -22.2 | -22.2 | -6.7 | 0 |  |
| sfx/footsteps/foot_snow_02.ogg | 0.3 s |  | -22.2 | -22.2 | -3.6 | 0 |  |
| sfx/footsteps/foot_snow_03.ogg | 0.3 s |  | -22.3 | -22.3 | -7.8 | 0 |  |
| sfx/footsteps/foot_snow_04.ogg | 0.3 s |  | -22.3 | -22.3 | -8.2 | 0 |  |
| sfx/footsteps/foot_stone_01.ogg | 0.3 s |  | -24.1 | -24.1 | -3.7 | 0 |  |
| sfx/footsteps/foot_stone_02.ogg | 0.3 s |  | -25.4 | -25.4 | -3.5 | 0 |  |
| sfx/footsteps/foot_stone_03.ogg | 0.4 s |  | -26.3 | -26.3 | -3.9 | 0 |  |
| sfx/footsteps/foot_stone_04.ogg | 0.5 s |  | -25.8 | -25.8 | -3.5 | 0 |  |
| sfx/footsteps/foot_wood_01.ogg | 0.7 s |  | -24.7 | -22.0 | -4.8 | 0 |  |
| sfx/footsteps/foot_wood_02.ogg | 0.7 s |  | -24.6 | -22.0 | -5.4 | 0 |  |
| sfx/footsteps/foot_wood_03.ogg | 0.7 s |  | -24.5 | -22.0 | -4.2 | 0 |  |
| sfx/footsteps/foot_wood_04.ogg | 0.7 s |  | -24.4 | -22.0 | -5.1 | 0 |  |
| sfx/magic/magic_acid_01.ogg | 1.6 s |  | -20.5 | -17.2 | -3.7 | 0 |  |
| sfx/magic/magic_acid_02.ogg | 1.6 s |  | -19.5 | -17.3 | -3.2 | 0 |  |
| sfx/magic/magic_buff_01.ogg | 2.1 s |  | -21.0 | -17.0 | -7.3 | 0 |  |
| sfx/magic/magic_buff_02.ogg | 2.0 s |  | -20.8 | -17.0 | -4.8 | 0 |  |
| sfx/magic/magic_cold_01.ogg | 2.0 s |  | -19.5 | -17.0 | -8.2 | 0 |  |
| sfx/magic/magic_cold_02.ogg | 2.0 s |  | -19.2 | -17.0 | -7.4 | 0 |  |
| sfx/magic/magic_concentration_break_01.ogg | 1.7 s |  | -21.3 | -17.0 | -6.2 | 0 |  |
| sfx/magic/magic_concentration_break_02.ogg | 1.6 s |  | -21.2 | -17.1 | -5.2 | 0 |  |
| sfx/magic/magic_debuff_01.ogg | 1.7 s |  | -19.1 | -17.0 | -4.3 | 0 |  |
| sfx/magic/magic_debuff_02.ogg | 1.8 s |  | -19.1 | -17.0 | -6.2 | 0 |  |
| sfx/magic/magic_fire_01.ogg | 1.7 s |  | -20.7 | -17.2 | -3.6 | 0 |  |
| sfx/magic/magic_fire_02.ogg | 1.7 s |  | -20.3 | -17.4 | -3.5 | 0 |  |
| sfx/magic/magic_fizzle_01.ogg | 0.9 s |  | -21.1 | -20.2 | -3.4 | 0 |  |
| sfx/magic/magic_fizzle_02.ogg | 0.9 s |  | -21.2 | -20.2 | -6.3 | 0 |  |
| sfx/magic/magic_force_01.ogg | 1.0 s |  | -20.8 | -17.0 | -6.9 | 0 |  |
| sfx/magic/magic_force_02.ogg | 1.0 s |  | -20.8 | -17.0 | -8.7 | 0 |  |
| sfx/magic/magic_heal_01.ogg | 3.5 s |  | -21.1 | -17.0 | -6.8 | 0 |  |
| sfx/magic/magic_heal_02.ogg | 3.5 s |  | -21.7 | -17.0 | -6.0 | 0 |  |
| sfx/magic/magic_lightning_01.ogg | 2.1 s |  | -20.9 | -17.2 | -3.3 | 0 |  |
| sfx/magic/magic_lightning_02.ogg | 2.1 s |  | -22.0 | -19.6 | -3.3 | 0 |  |
| sfx/magic/magic_necrotic_01.ogg | 2.8 s |  | -20.2 | -17.0 | -4.8 | 0 |  |
| sfx/magic/magic_necrotic_02.ogg | 2.8 s |  | -20.8 | -17.0 | -4.2 | 0 |  |
| sfx/magic/magic_poison_01.ogg | 2.2 s |  | -19.1 | -17.1 | -5.6 | 0 |  |
| sfx/magic/magic_poison_02.ogg | 2.2 s |  | -19.2 | -17.1 | -5.7 | 0 |  |
| sfx/magic/magic_psychic_01.ogg | 2.6 s |  | -18.8 | -17.0 | -7.4 | 0 |  |
| sfx/magic/magic_psychic_02.ogg | 2.6 s |  | -19.0 | -17.0 | -7.9 | 0 |  |
| sfx/magic/magic_radiant_01.ogg | 2.8 s |  | -20.7 | -17.0 | -6.4 | 0 |  |
| sfx/magic/magic_radiant_02.ogg | 2.8 s |  | -19.9 | -17.0 | -6.6 | 0 |  |
| sfx/magic/magic_thunder_01.ogg | 3.0 s |  | -20.6 | -15.0 | -5.0 | 0 |  |
| sfx/magic/magic_thunder_02.ogg | 2.9 s |  | -20.5 | -15.0 | -3.5 | 0 |  |
| sfx/moments/moment_initiative_01.ogg | 2.2 s |  | -20.4 | -15.1 | -3.4 | 0 |  |
| sfx/moments/moment_initiative_02.ogg | 2.2 s |  | -20.4 | -15.2 | -3.3 | 0 |  |
| sfx/moments/moment_round_start_01.ogg | 2.6 s |  | -23.0 | -18.0 | -5.9 | 0 |  |
| sfx/moments/moment_round_start_02.ogg | 2.6 s |  | -22.8 | -18.0 | -6.0 | 0 |  |
| sfx/moments/moment_your_turn_01.ogg | 2.4 s |  | -22.2 | -19.0 | -8.2 | 0 |  |
| sfx/moments/moment_your_turn_02.ogg | 2.4 s |  | -23.9 | -18.9 | -10.1 | 0 |  |
| sfx/spot/spot_bird_call_01.ogg | 1.6 s |  | -28.8 | -26.1 | -20.2 | 0 |  |
| sfx/spot/spot_bird_call_02.ogg | 3.0 s |  | -28.4 | -25.9 | -18.4 | 0 |  |
| sfx/spot/spot_bird_call_03.ogg | 2.7 s |  | -28.4 | -25.9 | -17.6 | 0 |  |
| sfx/spot/spot_bird_call_04.ogg | 2.7 s |  | -28.6 | -26.2 | -18.9 | 0 |  |
| sfx/spot/spot_cart_pass_01.ogg | 4.9 s |  | -29.1 | -26.0 | -13.0 | 0 |  |
| sfx/spot/spot_cart_pass_02.ogg | 4.3 s |  | -28.9 | -26.0 | -13.2 | 0 |  |
| sfx/spot/spot_cart_pass_03.ogg | 5.2 s |  | -28.7 | -26.1 | -14.0 | 0 |  |
| sfx/spot/spot_chain_rattle_01.ogg | 2.6 s |  | -29.7 | -26.1 | -16.1 | 0 |  |
| sfx/spot/spot_chain_rattle_02.ogg | 2.4 s |  | -29.2 | -26.0 | -12.7 | 0 |  |
| sfx/spot/spot_chain_rattle_03.ogg | 2.3 s |  | -30.4 | -26.1 | -15.3 | 0 |  |
| sfx/spot/spot_chair_creak_01.ogg | 0.6 s |  | -26.9 | -26.1 | -4.4 | 0 |  |
| sfx/spot/spot_chair_creak_02.ogg | 1.6 s |  | -29.4 | -26.1 | -5.1 | 0 |  |
| sfx/spot/spot_chair_creak_03.ogg | 1.3 s |  | -30.8 | -26.1 | -7.4 | 0 |  |
| sfx/spot/spot_crow_01.ogg | 3.5 s |  | -28.6 | -26.1 | -16.6 | 0 |  |
| sfx/spot/spot_crow_02.ogg | 3.0 s |  | -28.7 | -26.0 | -15.5 | 0 |  |
| sfx/spot/spot_crow_03.ogg | 2.5 s |  | -29.0 | -26.1 | -17.2 | 0 |  |
| sfx/spot/spot_dog_bark_far_01.ogg | 3.7 s |  | -27.7 | -26.0 | -12.1 | 0 |  |
| sfx/spot/spot_dog_bark_far_02.ogg | 3.8 s |  | -28.6 | -26.1 | -12.4 | 0 |  |
| sfx/spot/spot_dog_bark_far_03.ogg | 3.9 s |  | -28.9 | -26.0 | -13.6 | 0 |  |
| sfx/spot/spot_drip_echo_01.ogg | 3.5 s |  | -33.1 | -26.5 | -14.1 | 0 |  |
| sfx/spot/spot_drip_echo_02.ogg | 4.9 s |  | -33.5 | -26.4 | -14.0 | 0 |  |
| sfx/spot/spot_drip_echo_03.ogg | 5.0 s |  | -30.0 | -26.2 | -13.1 | 0 |  |
| sfx/spot/spot_frog_01.ogg | 2.5 s |  | -31.4 | -26.0 | -17.2 | 0 |  |
| sfx/spot/spot_frog_02.ogg | 2.8 s |  | -28.9 | -26.2 | -5.8 | 0 |  |
| sfx/spot/spot_frog_03.ogg | 2.7 s |  | -30.0 | -26.0 | -16.9 | 0 |  |
| sfx/spot/spot_frog_04.ogg | 3.9 s |  | -26.8 | -26.0 | -18.3 | 0 |  |
| sfx/spot/spot_gate_creak_01.ogg | 2.3 s |  | -30.9 | -26.0 | -11.6 | 0 |  |
| sfx/spot/spot_gate_creak_02.ogg | 2.4 s |  | -31.3 | -25.9 | -11.1 | 0 |  |
| sfx/spot/spot_gate_creak_03.ogg | 2.7 s |  | -30.9 | -26.0 | -10.0 | 0 |  |
| sfx/spot/spot_lark_01.ogg | 4.5 s |  | -28.1 | -26.2 | -18.5 | 0 |  |
| sfx/spot/spot_lark_02.ogg | 5.1 s |  | -28.2 | -26.0 | -18.0 | 0 |  |
| sfx/spot/spot_lark_03.ogg | 5.7 s |  | -27.6 | -26.3 | -17.7 | 0 |  |
| sfx/spot/spot_log_shift_01.ogg | 1.9 s |  | -33.0 | -26.0 | -8.3 | 0 |  |
| sfx/spot/spot_log_shift_02.ogg | 2.7 s |  | -32.4 | -26.0 | -10.5 | 0 |  |
| sfx/spot/spot_log_shift_03.ogg | 1.8 s |  | -31.5 | -26.0 | -8.5 | 0 |  |
| sfx/spot/spot_mug_set_01.ogg | 0.9 s |  | -26.0 | -26.0 | -5.6 | 0 |  |
| sfx/spot/spot_mug_set_02.ogg | 1.2 s |  | -30.0 | -26.0 | -8.5 | 0 |  |
| sfx/spot/spot_mug_set_03.ogg | 0.7 s |  | -25.9 | -25.9 | -6.6 | 0 |  |
| sfx/spot/spot_owl_01.ogg | 7.7 s |  | -31.7 | -25.9 | -16.3 | 0 |  |
| sfx/spot/spot_owl_02.ogg | 4.0 s |  | -29.5 | -26.3 | -16.6 | 0 |  |
| sfx/spot/spot_owl_03.ogg | 5.9 s |  | -30.2 | -25.9 | -18.2 | 0 |  |
| sfx/spot/spot_owl_04.ogg | 3.8 s |  | -29.2 | -25.9 | -17.7 | 0 |  |
| sfx/spot/spot_rat_squeak_01.ogg | 0.6 s |  | -26.4 | -26.4 | -13.8 | 0 |  |
| sfx/spot/spot_rat_squeak_02.ogg | 1.0 s |  | -27.9 | -26.2 | -19.5 | 0 |  |
| sfx/spot/spot_rat_squeak_03.ogg | 1.3 s |  | -29.0 | -26.2 | -20.3 | 0 |  |
| sfx/spot/spot_rat_squeak_04.ogg | 0.8 s |  | -26.5 | -26.5 | -13.6 | 0 |  |
| sfx/spot/spot_smith_hammer_01.ogg | 4.4 s |  | -29.5 | -26.0 | -18.1 | 0 |  |
| sfx/spot/spot_smith_hammer_02.ogg | 3.0 s |  | -28.4 | -26.0 | -17.4 | 0 |  |
| sfx/spot/spot_smith_hammer_03.ogg | 3.8 s |  | -29.1 | -26.0 | -16.9 | 0 |  |
| sfx/spot/spot_stone_settle_01.ogg | 2.0 s |  | -28.5 | -26.1 | -8.2 | 0 |  |
| sfx/spot/spot_stone_settle_02.ogg | 1.7 s |  | -28.9 | -26.1 | -5.1 | 0 |  |
| sfx/spot/spot_stone_settle_03.ogg | 2.1 s |  | -32.0 | -25.9 | -7.7 | 0 |  |
| sfx/spot/spot_thunder_far_01.ogg | 8.9 s |  | -28.9 | -26.0 | -13.2 | 0 |  |
| sfx/spot/spot_thunder_far_02.ogg | 9.1 s |  | -29.7 | -26.0 | -13.2 | 0 |  |
| sfx/spot/spot_thunder_far_03.ogg | 8.6 s |  | -28.7 | -26.1 | -10.8 | 0 |  |
| sfx/spot/spot_wolf_far_01.ogg | 6.9 s |  | -29.0 | -26.0 | -15.8 | 0 |  |
| sfx/spot/spot_wolf_far_02.ogg | 7.9 s |  | -29.3 | -25.9 | -16.7 | 0 |  |
| sfx/spot/spot_wolf_far_03.ogg | 8.1 s |  | -28.6 | -26.0 | -15.7 | 0 |  |
| sfx/spot/spot_wolf_far_04.ogg | 6.9 s |  | -29.0 | -26.0 | -14.6 | 0 |  |
| sfx/spot/spot_wood_creak_01.ogg | 1.9 s |  | -29.0 | -26.1 | -5.9 | 0 |  |
| sfx/spot/spot_wood_creak_02.ogg | 1.1 s |  | -28.4 | -26.1 | -6.4 | 0 |  |
| sfx/spot/spot_wood_creak_03.ogg | 2.2 s |  | -28.6 | -26.0 | -3.8 | 0 |  |
| sfx/spot/spot_wood_creak_04.ogg | 1.8 s |  | -28.5 | -26.0 | -4.4 | 0 |  |
| sfx/table/table_chest_open_01.ogg | 2.6 s |  | -24.9 | -20.0 | -6.9 | 0 |  |
| sfx/table/table_chest_open_02.ogg | 2.6 s |  | -24.9 | -20.0 | -6.5 | 0 |  |
| sfx/table/table_coins_01.ogg | 1.6 s |  | -23.4 | -20.1 | -9.1 | 0 |  |
| sfx/table/table_coins_02.ogg | 1.7 s |  | -22.9 | -20.1 | -10.2 | 0 |  |
| sfx/table/table_coins_03.ogg | 1.6 s |  | -23.9 | -20.1 | -10.6 | 0 |  |
| sfx/table/table_door_close_01.ogg | 2.0 s |  | -22.8 | -20.0 | -5.4 | 0 |  |
| sfx/table/table_door_close_02.ogg | 2.0 s |  | -22.8 | -20.0 | -5.1 | 0 |  |
| sfx/table/table_door_locked_01.ogg | 1.0 s |  | -22.2 | -20.0 | -4.4 | 0 |  |
| sfx/table/table_door_locked_02.ogg | 1.2 s |  | -21.4 | -20.0 | -5.9 | 0 |  |
| sfx/table/table_door_open_01.ogg | 1.5 s |  | -22.8 | -20.1 | -4.3 | 0 |  |
| sfx/table/table_door_open_02.ogg | 1.5 s |  | -22.7 | -20.1 | -5.1 | 0 |  |
| sfx/table/table_equip_01.ogg | 1.0 s |  | -21.1 | -20.0 | -4.6 | 0 |  |
| sfx/table/table_equip_02.ogg | 1.0 s |  | -21.5 | -20.1 | -5.5 | 0 |  |
| sfx/table/table_equip_03.ogg | 1.0 s |  | -20.8 | -20.0 | -5.4 | 0 |  |
| sfx/table/table_map_unfurl_01.ogg | 1.2 s |  | -24.0 | -22.2 | -8.2 | 0 |  |
| sfx/table/table_map_unfurl_02.ogg | 1.3 s |  | -24.4 | -22.2 | -6.8 | 0 |  |
| sfx/table/table_page_turn_01.ogg | 0.5 s |  | -24.3 | -24.2 | -10.9 | 0 |  |
| sfx/table/table_page_turn_02.ogg | 0.4 s |  | -24.1 | -24.1 | -10.3 | 0 |  |
| sfx/table/table_page_turn_03.ogg | 0.5 s |  | -24.3 | -24.2 | -11.9 | 0 |  |
| sfx/table/table_ping_01.ogg | 2.0 s |  | -21.8 | -18.0 | -7.7 | 0 |  |
| sfx/table/table_ping_02.ogg | 2.0 s |  | -22.0 | -18.0 | -5.4 | 0 |  |
| sfx/table/table_ruler_tick_01.ogg | 0.1 s |  | -30.5 | -30.5 | -5.7 | 0 |  |
| sfx/table/table_ruler_tick_02.ogg | 0.1 s |  | -30.2 | -30.2 | -3.8 | 0 |  |
| sfx/table/table_ruler_tick_03.ogg | 0.1 s |  | -30.0 | -30.0 | -6.1 | 0 |  |
| sfx/table/table_token_pick_stone_01.ogg | 0.2 s |  | -26.2 | -26.2 | -8.2 | 0 |  |
| sfx/table/table_token_pick_stone_02.ogg | 0.2 s |  | -26.2 | -26.2 | -6.5 | 0 |  |
| sfx/table/table_token_pick_wood_01.ogg | 0.2 s |  | -26.3 | -26.3 | -9.1 | 0 |  |
| sfx/table/table_token_pick_wood_02.ogg | 0.2 s |  | -26.2 | -26.2 | -8.7 | 0 |  |
| sfx/table/table_token_pick_wood_03.ogg | 0.2 s |  | -26.2 | -26.2 | -9.1 | 0 |  |
| sfx/table/table_token_place_stone_01.ogg | 0.6 s |  | -22.8 | -22.8 | -3.4 | 0 |  |
| sfx/table/table_token_place_stone_02.ogg | 0.7 s |  | -24.8 | -22.0 | -3.4 | 0 |  |
| sfx/table/table_token_place_stone_03.ogg | 0.7 s |  | -22.8 | -22.8 | -3.3 | 0 |  |
| sfx/table/table_token_place_wood_01.ogg | 0.6 s |  | -22.1 | -22.1 | -3.7 | 0 |  |
| sfx/table/table_token_place_wood_02.ogg | 0.6 s |  | -24.3 | -21.4 | -3.7 | 0 |  |
| sfx/table/table_token_place_wood_03.ogg | 0.6 s |  | -21.6 | -21.6 | -3.5 | 0 |  |
| sfx/ui/ui_click_01.ogg | 0.3 s |  | -24.6 | -24.6 | -3.3 | 0 |  |
| sfx/ui/ui_click_02.ogg | 0.3 s |  | -23.9 | -23.9 | -3.3 | 0 |  |
| sfx/ui/ui_click_03.ogg | 0.3 s |  | -23.9 | -23.9 | -3.6 | 0 |  |
| sfx/ui/ui_close.ogg | 0.3 s |  | -24.4 | -24.4 | -6.6 | 0 |  |
| sfx/ui/ui_drag.ogg | 0.1 s |  | -26.0 | -26.0 | -6.5 | 0 |  |
| sfx/ui/ui_drop.ogg | 0.1 s |  | -24.0 | -24.0 | -3.3 | 0 |  |
| sfx/ui/ui_error.ogg | 0.6 s |  | -22.8 | -21.9 | -10.8 | 0 |  |
| sfx/ui/ui_hover_01.ogg | 0.1 s |  | -30.0 | -30.0 | -7.8 | 0 |  |
| sfx/ui/ui_hover_02.ogg | 0.1 s |  | -29.9 | -29.9 | -7.5 | 0 |  |
| sfx/ui/ui_hover_03.ogg | 0.1 s |  | -30.2 | -30.2 | -7.5 | 0 |  |
| sfx/ui/ui_notify.ogg | 1.9 s |  | -25.7 | -22.0 | -13.4 | 0 |  |
| sfx/ui/ui_open.ogg | 0.3 s |  | -24.3 | -24.3 | -6.0 | 0 |  |
| sfx/ui/ui_success.ogg | 1.3 s |  | -25.7 | -22.0 | -10.4 | 0 |  |
| sfx/ui/ui_tab_01.ogg | 0.3 s |  | -24.0 | -24.0 | -10.7 | 0 |  |
| sfx/ui/ui_tab_02.ogg | 0.3 s |  | -24.1 | -24.1 | -11.4 | 0 |  |
| sfx/ui/ui_toast.ogg | 1.2 s |  | -25.6 | -22.0 | -11.5 | 0 |  |
| sfx/ui/ui_toggle.ogg | 0.2 s |  | -21.9 | -21.9 | -3.8 | 0 |  |
| sfx/ui/ui_toggle_off.ogg | 0.2 s |  | -22.1 | -22.1 | -3.4 | 0 |  |
| sfx/ui/ui_type_01.ogg | 0.0 s |  | -32.4 | -32.4 | -6.6 | 0 |  |
| sfx/ui/ui_type_02.ogg | 0.0 s |  | -32.2 | -32.2 | -5.3 | 0 |  |
| sfx/ui/ui_type_03.ogg | 0.0 s |  | -32.2 | -32.2 | -6.6 | 0 |  |
| sfx/ui/ui_type_04.ogg | 0.0 s |  | -32.6 | -32.6 | -5.5 | 0 |  |
| stings/sting_combat_bandits.ogg | 3.4 s |  | -18.8 | -15.1 | -4.1 | 0 |  |
| stings/sting_combat_beasts.ogg | 3.4 s |  | -17.8 | -15.0 | -5.1 | 0 |  |
| stings/sting_combat_brawl.ogg | 3.0 s |  | -17.8 | -15.0 | -5.4 | 0 |  |
| stings/sting_combat_goblins.ogg | 2.8 s |  | -18.9 | -15.0 | -4.2 | 0 |  |
| stings/sting_combat_monsters.ogg | 3.6 s |  | -17.4 | -15.0 | -3.9 | 0 |  |
| stings/sting_combat_undead.ogg | 3.6 s |  | -17.1 | -15.1 | -3.3 | 0 |  |
| stings/sting_defeat.ogg | 11.0 s |  | -20.1 | -17.0 | -8.7 | 0 |  |
| stings/sting_dramatic.ogg | 6.5 s |  | -18.9 | -15.1 | -4.5 | 0 |  |
| stings/sting_horror.ogg | 5.5 s |  | -17.4 | -15.2 | -4.5 | 0 |  |
| stings/sting_level_up.ogg | 6.5 s |  | -18.2 | -15.0 | -6.4 | 0 |  |
| stings/sting_victory.ogg | 8.0 s |  | -18.7 | -15.0 | -5.5 | 0 |  |
| stings/sting_victory_small.ogg | 4.2 s |  | -17.9 | -15.0 | -6.5 | 0 |  |
<!-- AUDIT:END -->
