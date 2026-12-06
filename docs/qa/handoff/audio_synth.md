# Handoff: audio_synth (the sound content: synth pipeline in tools/audio, files in assets/audio)

Written 2026-12-06 before the 08:00 stop. The live-play side (director, table sync, soundboard, the mix) is in
docs/qa/handoff/audio.md. That stream owns assets/audio/audio_mix.json, game/audio/*, tests/* and ui/*; this one owns
tools/audio/** and assets/audio/** except audio_mix.json.

State at the stop: **238 sounds in the catalog (438 OGG files, 129.4 MB); batch 2 added 93 of them (84.9 MB)**. Every file is original numpy synthesis. Nothing is sampled or downloaded.
The audit is clean and test_audio_catalog is green (see "How to test").

## The pipeline (read this first)

- **Recipes.** tools/audio/recipes.json lists every sound with these fields: id, category, generator (`module:function`),
  seed, variants, params and loudness target. Categories set the folder, bus, normalisation, default target, Vorbis
  quality and channels.
- **Build.** tools/audio/build_audio.py renders each recipe to WAV (in the build folder, outside the repo) and normalises
  the loudness. It then encodes OGG Vorbis into assets/audio/<folder>/, seeds the .import files (loop flags) and
  rewrites assets/audio/audio_catalog.json.
- **Generators.** The batch-2 modules are lantern_music3.py through lantern_music7.py and lantern_ambience3.py.
  build_audio.py maps them in MODULES ("music3".."music7", "amb3", "spot") and DEPS (the files whose bytes go into each
  recipe's cache hash).
- **Python.** System python has no numpy. Use Blender's bundled python and always pass `-I`:
  `PY="/c/Program Files/Blender Foundation/Blender 5.2/5.2/python/bin/python.exe"`. Do not pip install anything.
- **Rebuild.** Always rebuild by id prefix: `"$PY" -I tools/audio/build_audio.py --only amb.cellar music.combat_monsters`.
  The match is a prefix, so check that a prefix does not also catch an older id (`dice.roll_` catches `dice.roll_many`).
- **Cache.** The cache is %TEMP%/lantern_audio_build/stamps.json. Each id's stamp is a hash of its recipe, its category,
  and the bytes of its module and DEPS. It was restamped at the stop, so a plain `build_audio.py` with no arguments
  rebuilds nothing.
- **Audit.** `"$PY" -I tools/audio/audit_audio.py` (all files, about 5 min) checks clipping, true peak, DC, clicks,
  loop seams and silent ends. Add `--readme` to refresh the table in tools/audio/README.md. Add `--files a.ogg b.ogg
  [--loop]` to check only some files.
- **Import uids.** After a mirror import, `"$PY" -I tools/audio/build_audio.py --imports "<mirror path>"` copies the
  Godot .import files (with uids) back and fixes the loop flags.
- **README.** tools/audio/README.md has the full design notes: the motif table, how each family of sound is made,
  loudness, the API table and the audit table.

### Loudness targets

| What | Method | Target |
|---|---|---|
| Music | ffmpeg loudnorm, 2 passes, linear, -1.5 dBTP | combat and combat variety -20; `_hi` layers -22 (boss_hi -21); boss -19; explore and place day/night themes -24; dungeon, tension, cave -23; town themes -21 |
| Reprises (category `reprise`, one-shot) | as music | -22 (night -23, fiddle -21) |
| Ambience | as music | -26 (weather: rain_heavy and wind_storm -24, rain_roof -25; tavern_bard -24; cellar -27; snow_hush -29) |
| Spots (category `spot`, mono, Ambience bus) | max momentary loudness, up to 6 dB limiting, -3 dBTP | -26 |
| Dice result stings (`dice.roll_*`) | as spots | -24 |
| Stings (victory, combat intros) | as spots | -15 |

Loudnorm only stays linear if the true peak after gain is at or below -1.5 dBTP. With a -26 target, that means a
peak-to-loudness ratio of at most about 24.5 dB. When loudnorm refuses linear, the build applies the same gain as a fixed
volume and logs "(volume)".

### Rules the next person must not break

- **Leave existing files byte-identical.**
  - scratchpad md5 lists were used to check this after every build: "existing files unchanged" after each build in
    batch 2.
  - Never use `--force`.
  - Never run a full rebuild with a changed SHARED file: lantern_dsp.py, lantern_instruments.py and the batch-1 modules
    feed old ids' hashes.
- **Put new generators in new modules**, or append to a batch-2 module. Then restamp, because appending changes that
  module's hash for every id in it.
- **`_hi` layers must keep the base track's bpm, bars and bpb.** Their sample count is then identical (for example,
  combat 5215304 samples, boss 5376000). The director starts them in sync.
- **Only categories music and ambience may loop, and every music entry must loop** (test_audio_catalog). That is why
  the one-shot reprises have their own category `reprise`.
  - Music loops must be 100 s or longer.
  - Ambience loops must be 60 s or longer.
- **Spots must be mono and start and end in silence.**
- **Beds must be circular**: filter noise on the loop-length buffer, and wrap events with `scatter`/`every`/
  `d.place(..., loop=True)`. Run peaky beds through `settle()` so true peaks stay near sample peaks.
- **The Bash tool turns `\\` into `\`.** Write files that contain backslashes with the Write tool.

## Open items

### 1. Map the 11 ids landed after 227 (mix owner)

- **What:** the mix wiring covers the catalog up to 227 sounds. These 11 are built, audited and in the catalog, but
  nothing in assets/audio/audio_mix.json plays them yet:
  - `music.combat_monsters` (+ `music.combat_monsters_hi`, `sting.combat_monsters`): a combat kind for ogres, trolls,
    giants, owlbears, ettins, minotaurs. It needs a "combat_kinds" rule placed before "beasts", plus "music.monsters".
    It could also join "any".
  - `music.<realm>_night` for frosthaven, zephyrcliff, drakonia, xanthe, emberwood, mirefen and sunreach. Add them to
    "region_music" under explore_night, in front of the explore fallback.
  - `amb.mountains_day`: the day bed for the "mountains" env. Today that env uses amb.mountain_wind by day.
- **Where:** assets/audio/audio_mix.json, which the audio stream owns. This stream does not edit it.
- **Test:** the Sound Test plays them by id. test_audio_director covers the combat_kinds and region_music look-ups.

### 2. Import uids

- **Done:** every .ogg.import in assets/audio has its `uid=` line. `--imports` ran after the 06:2x mirror pass and wrote
  16 files.
- **If ids are added later:**
  1. `bash tools/dev/mirror_test.sh audio3 --with=assets --filter=audio_catalog`
  2. `"$PY" -I tools/audio/build_audio.py --imports "$(cygpath -m "$TEMP")/lantern_mirrors/audio3"`
- **Test:** `grep -L "uid=" $(find assets/audio -name "*.ogg.import")` prints nothing.
- **Do not:** run two mirror_test.sh on the same mirror name at once. A stopped background run can survive and import
  in parallel. Kill it, and free its slot folder in %TEMP%/lantern_test_slots. (At 05:57 a stale audio3 run from
  04:40 was found and killed.)

### 3. Content not made (asked for later, or nice to have)

- **What:**
  - Town themes for the realms other than Greenhaven and Aranthor. Today region_music falls back to music.town.
  - Second day takes for the coast and the swamp. The old beds amb.sea_shore and amb.swamp serve by day.
  - Spots for the coast (bell buoy, gulls) and for towns (a far bell toll).
  - A second "any" combat track. Today "any" is drawn from combat, bandits, beasts, and now monsters too if the
    mix adds it.
- **Where:**
  - Themes: tools/audio/lantern_music5.py (`place(...)` arranges a piece from a plan of (progression, options); each
    theme is about 15 lines) or a new module like lantern_music7.py.
  - Beds and spots: tools/audio/lantern_ambience3.py (register beds in `AMBIENCES`, spots in `SPOTS`).
- **Next step:**
  1. Add the function.
  2. Add a recipe with a new seed. The json check in the insertion step must report no duplicate seeds.
  3. `--only <id>`.
  4. Run the audit on the file.
  5. Ask the mix owner to map it (audio_mix.json "region_music", "places.envs", "ambience_spots").
- **Test:** see "How to test".

### 4. Not audio: other streams' load failures in mirror runs

- The mirror runs list other streams' scripts that fail to load. These do not affect the audio tests.
  - At 05:26: 34 files (test_app_boot, test_combat_*, test_monster_ai*, test_powers ...), from a parse error in
    core/combat/combat_runner.gd. This had cleared by 06:2x.
  - At 06:2x: only test_looks.gd. game/looks/looks_library.gd:511-517 uses `_globals_read` / `_globals_declared`,
    which are not declared.
- Nothing in tools/audio or assets/audio touches these files.
- test_audio_catalog passed in both runs (5 passed).

## How to test

- **Unit test.** `bash tools/dev/mirror_test.sh audio3 --with=assets --filter=audio_catalog` should end with "5 passed".
  Load failures of other streams' scripts are listed but do not affect it.
- **The whole audio suite.** `--filter=test_audio` runs the 4 audio test files (24 tests); see audio.md.
- **Audit.** `"$PY" -I tools/audio/audit_audio.py` should report 0 files with problems.
- **By ear.** Use the Sound Test (game/audio/sound_test.tscn). It has a tab per category, including Spots, Reprises
  and Foley, plus buttons for the reprise and the intensity layer.

## Ids made in batch 2 (2026-12-06), with lengths

The 145 ids from before batch 2 (the original set and batch 1: creatures, foley, ambience2, music2) are in assets/audio/audio_catalog.json and tools/audio/README.md. They were not changed: their files are byte-identical.

### P0: 35 ids, 30.4 MB

| Id | Category | Length (s) | Takes | MB |
|---|---|---|---|---|
| `dice.roll_success` | dice | 1.4 | 3 | 0.04 |
| `dice.roll_fail` | dice | 1.0 | 3 | 0.02 |
| `dice.roll_nat20` | dice | 1.5 | 2 | 0.04 |
| `dice.roll_nat1` | dice | 1.5 | 2 | 0.02 |
| `music.combat_hi` | music | 118.3 | 1 | 1.92 |
| `music.boss_hi` | music | 121.9 | 1 | 2.01 |
| `music.combat_undead` | music | 109.1 | 1 | 1.69 |
| `music.combat_undead_hi` | music | 109.1 | 1 | 1.66 |
| `music.combat_beasts` | music | 106.7 | 1 | 1.67 |
| `music.combat_beasts_hi` | music | 106.7 | 1 | 1.87 |
| `music.combat_brawl` | music | 107.6 | 1 | 1.71 |
| `music.combat_brawl_hi` | music | 107.6 | 1 | 1.67 |
| `sting.victory_small` | sting | 4.2 | 1 | 0.06 |
| `music.reprise_solo` | reprise | 85.5 | 1 | 0.94 |
| `music.reprise_night` | reprise | 90.0 | 1 | 1.00 |
| `music.reprise_travel` | reprise | 71.2 | 1 | 0.97 |
| `music.reprise_fiddle` | reprise | 65.2 | 1 | 1.00 |
| `music.greenhaven_day` | music | 102.9 | 1 | 1.40 |
| `music.greenhaven_night` | music | 108.0 | 1 | 1.11 |
| `music.greenhaven_town` | music | 103.6 | 1 | 1.59 |
| `amb.field_night` | ambience | 76.0 | 1 | 1.11 |
| `amb.forest_night_2` | ambience | 88.0 | 1 | 1.18 |
| `amb.village_day` | ambience | 80.0 | 1 | 1.05 |
| `amb.village_night` | ambience | 70.0 | 1 | 0.96 |
| `amb.house_night` | ambience | 74.0 | 1 | 0.92 |
| `amb.rain_heavy` | ambience | 84.0 | 1 | 1.09 |
| `amb.rain_roof` | ambience | 78.0 | 1 | 1.02 |
| `spot.owl` | spot | 3.8-7.7 | 4 | 0.11 |
| `spot.wolf_far` | spot | 6.9-8.1 | 4 | 0.17 |
| `spot.bird_call` | spot | 1.6-3.0 | 4 | 0.04 |
| `spot.frog` | spot | 2.5-3.9 | 4 | 0.08 |
| `spot.dog_bark_far` | spot | 3.7-3.9 | 3 | 0.07 |
| `spot.wood_creak` | spot | 1.1-2.2 | 4 | 0.06 |
| `spot.drip_echo` | spot | 3.5-5.0 | 3 | 0.10 |
| `spot.thunder_far` | spot | 8.6-9.1 | 3 | 0.08 |

### P1: 32 ids, 25.6 MB

| Id | Category | Length (s) | Takes | MB |
|---|---|---|---|---|
| `music.combat_goblins` | music | 101.1 | 1 | 1.42 |
| `music.combat_goblins_hi` | music | 101.1 | 1 | 1.54 |
| `music.combat_bandits` | music | 112.0 | 1 | 1.76 |
| `music.combat_bandits_hi` | music | 112.0 | 1 | 1.80 |
| `sting.combat_undead` | sting | 3.6 | 1 | 0.06 |
| `sting.combat_beasts` | sting | 3.4 | 1 | 0.05 |
| `sting.combat_goblins` | sting | 2.8 | 1 | 0.04 |
| `sting.combat_bandits` | sting | 3.4 | 1 | 0.05 |
| `sting.combat_brawl` | sting | 3.0 | 1 | 0.05 |
| `amb.dungeon_deep` | ambience | 92.0 | 1 | 1.15 |
| `amb.cave_deep` | ambience | 86.0 | 1 | 1.05 |
| `amb.forest_day_2` | ambience | 82.0 | 1 | 1.10 |
| `amb.field_day` | ambience | 78.0 | 1 | 1.34 |
| `amb.river_night` | ambience | 84.0 | 1 | 1.11 |
| `amb.tavern_bard` | ambience | 90.0 | 1 | 1.23 |
| `amb.graveyard_night` | ambience | 80.0 | 1 | 1.28 |
| `amb.ruins_day` | ambience | 74.0 | 1 | 1.01 |
| `amb.wind_storm` | ambience | 88.0 | 1 | 1.17 |
| `amb.snow_hush` | ambience | 70.0 | 1 | 0.97 |
| `spot.chain_rattle` | spot | 2.3-2.6 | 3 | 0.07 |
| `spot.rat_squeak` | spot | 0.6-1.3 | 4 | 0.05 |
| `spot.cart_pass` | spot | 4.3-5.2 | 3 | 0.14 |
| `spot.smith_hammer` | spot | 3.0-4.4 | 3 | 0.08 |
| `spot.crow` | spot | 2.5-3.5 | 3 | 0.07 |
| `spot.gate_creak` | spot | 2.3-2.7 | 3 | 0.07 |
| `spot.stone_settle` | spot | 1.7-2.1 | 3 | 0.06 |
| `spot.lark` | spot | 4.5-5.7 | 3 | 0.08 |
| `music.aranthor_day` | music | 102.0 | 1 | 1.51 |
| `music.aranthor_night` | music | 103.6 | 1 | 1.22 |
| `music.aranthor_town` | music | 101.5 | 1 | 1.56 |
| `music.house_quiet` | music | 102.9 | 1 | 1.20 |
| `music.cave` | music | 111.4 | 1 | 1.28 |

### P2: 7 ids, 10.4 MB

| Id | Category | Length (s) | Takes | MB |
|---|---|---|---|---|
| `music.frosthaven_day` | music | 105.0 | 1 | 1.41 |
| `music.zephyrcliff_day` | music | 128.0 | 1 | 1.79 |
| `music.drakonia_day` | music | 104.3 | 1 | 1.56 |
| `music.xanthe_day` | music | 108.0 | 1 | 1.43 |
| `music.emberwood_day` | music | 102.0 | 1 | 1.37 |
| `music.mirefen_day` | music | 116.4 | 1 | 1.23 |
| `music.sunreach_day` | music | 104.3 | 1 | 1.59 |

### Cabin addendum: 3 ids, 0.1 MB

| Id | Category | Length (s) | Takes | MB |
|---|---|---|---|---|
| `spot.log_shift` | spot | 1.8-2.7 | 3 | 0.07 |
| `spot.chair_creak` | spot | 0.6-1.6 | 3 | 0.04 |
| `spot.mug_set` | spot | 0.8-1.2 | 3 | 0.02 |

### Extra night beds (in the 227): 5 ids, 4.6 MB

| Id | Category | Length (s) | Takes | MB |
|---|---|---|---|---|
| `amb.swamp_night` | ambience | 82.0 | 1 | 0.78 |
| `amb.coast_night` | ambience | 86.0 | 1 | 1.06 |
| `amb.mountains_night` | ambience | 90.0 | 1 | 1.20 |
| `amb.town_night` | ambience | 76.0 | 1 | 0.92 |
| `amb.cellar` | ambience | 68.0 | 1 | 0.62 |

### Landed after 227: 11 ids, 13.8 MB

| Id | Category | Length (s) | Takes | MB |
|---|---|---|---|---|
| `music.combat_monsters` | music | 106.7 | 1 | 1.59 |
| `music.combat_monsters_hi` | music | 106.7 | 1 | 1.82 |
| `sting.combat_monsters` | sting | 3.6 | 1 | 0.05 |
| `music.frosthaven_night` | music | 102.0 | 1 | 1.29 |
| `music.zephyrcliff_night` | music | 102.9 | 1 | 1.11 |
| `music.drakonia_night` | music | 106.7 | 1 | 1.46 |
| `music.xanthe_night` | music | 109.1 | 1 | 1.39 |
| `music.emberwood_night` | music | 110.8 | 1 | 1.28 |
| `music.mirefen_night` | music | 112.0 | 1 | 1.23 |
| `music.sunreach_night` | music | 106.7 | 1 | 1.46 |
| `amb.mountains_day` | ambience | 84.0 | 1 | 1.12 |

Batch 2 in all: 93 ids, 84.9 MB.
