# Cabin listening pass, 2026-12-06 07:16 (60 s of the menu)

**How it was recorded**
- Command: `cabin_demo.tscn -- --listen <dir> --seconds 60`, run with Godot's Movie Maker (`--write-movie f.png --fixed-fps 2`), so the mix went to a WAV (48 kHz stereo).
- The setup: the High cabin with its sounds, and `Audio.set_music(&"menu")`, so the radio plays the director's menu track.
- `listen.json` logs each sound start: the game time, the player, the sound, its dB and its distance from the camera. It also logs the master bus peak every second.
- `listen_levels.json` has the WAV's RMS and peak for each second, and the left/right balance.
- The WAV itself (25 MB) is not in the repo. It is in the cabin stream's scratch folder as `cabin/audit5/listen/listen_60s.wav`.

**Sound starts in 60 s (12)**

| t (s) | Player | Sound | dB | Distance (m) |
|---|---|---|---|---|
| 0.5 | Radio | music_menu.ogg (the director's menu track) | -9.3 | 6.3 |
| 0.5 | Fire | amb_campfire.ogg | -3.0 | 6.9 |
| 0.5 | Crickets | amb_forest_night.ogg (beyond the window, muffled) | -5.0 | 11.4 |
| 0.5 | Wind | amb_mountain_wind.ogg (muffled) | -20.0 | 14.3 |
| 6.0 | AccentTable | table_page_turn_01.ogg | -17.9 | 4.0 |
| 9.0 | Owl | synthesized take, 2.8 s | -9.1 | 38.8 |
| 19.5 | AccentTable | synthesized chair creak, 0.6 s | -20.3 | 4.0 |
| 28.0 | Owl | another take, 2.9 s | -9.1 | 38.8 |
| 35.0 | AccentHearth | synthesized log shift, 1.4 s | -9.8 | 6.9 |
| 47.0 | AccentRoom | synthesized cabin creak, 0.7 s | -18.2 | 6.6 |
| 54.5 | AccentTable | dice_settle_01.ogg | -20.9 | 4.0 |
| 55.0 | Owl | a third take, 2.8 s | -10.7 | 38.8 |

**Against the spec**
- **C10, crickets from the window side.** ✅ The crickets start at once from beyond the glass. The mix leans right (the hearth side) by 0.1–3.7 dB, because the fire, the loudest bed, sits right of the POV.
- **C11, an owl now and then, never on a loop.** ✅ The owl calls at 9, 28 and 55 s (gaps of 19 and 27 s) and plays three different takes. It is far down the slope (39 m) and quiet.
- **C12, the radio.** ✅ It plays the director's `music.menu` (`radio_follows_director: true`) from 6.3 m away, across the room.
- **Accents.** ✅ There were 5 accents in 60 s at 7–18 s spacing: page, chair creak, log shift, cabin creak, dice. No accent played twice in a row, and the wolf (weight 0.35) did not come up this minute.
- **Never overbearing.** ✅ No samples clipped. The loudest peak was -15.4 dBFS. The per-second RMS is -36 to -45 dBFS, and the master bus peak -23 to -37 dB.
- **Nothing loops audibly.** ✅ Every layer starts at a random point. The owl and the synthesized accents have 2–3 takes each, and the bed's recorded loops are longer than this minute.

**For the audio stream**
- **The whole mix is quiet:** about -40 dBFS RMS with the default volume settings.
  - That suits a menu sitting under the music, but the radio's music may be too far down at 6 m across the room.
  - Someone needs to listen to it for real; this pass measured levels only. A person should play `listen_60s.wav`.
- The first 6 s are silent while the cabin loads; the Movie Maker clock starts before the build.
