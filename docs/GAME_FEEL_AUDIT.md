# Game-feel audit

This audit checks Lantern against the game-dev vocabulary checklist (Ziwen's list, from the user's `GAME_DEV_VOCABULARY.md`). Each term is marked:
- **Have**: built, with evidence.
- **Partial**: some of it exists.
- **Missing**: applies, but not built yet. The "Phase" column says when it's planned.
- **N/A**: doesn't fit a tabletop tool.

*First audit: 2026-12-05, during Phase 1 (Bedrock). Update it at the end of every phase.*

## Profile

| | |
|---|---|
| What it is | A D&D 5e virtual tabletop: "a tool more than a game". The DM hosts; players join remotely; voice stays on Discord. |
| Camera | Menus and panels now. From Phase 4, a 3D table you look down on (orbit and zoom), plus the 3D party/look-dev showcase. |
| Input | Mouse and keyboard. No controller or touch in scope. |
| Platform | Windows desktop. The DM's PC has an RTX 4070; players' PCs vary. |
| Engine | Godot 4.7.2, Forward+. |
| Online | Yes. The host is authoritative (ADR 0002). Play is turn-based, with no real-time physics combat. |
| Priorities (master plan) | Extremely user-friendly, then saves that never lose anything, then graphics, effects and style. |

What doesn't apply:
- The whole jump, air and movement-physics group (no avatar is moved by direct control).
- Controller-only items.
- Real-time netcode (prediction, rollback, lag compensation, interpolation): a turn-based table never needs to hide twitch latency.

**Rule kept from the checklist: presentation never changes the simulation.** Reducers are deterministic and know nothing of tweens, sound or the UI (ADR 0002; `tests/unit/test_conventions.gd` keeps `core/` free of nodes and autoloads).

## Priorities for Phase 1 (what the player feels per hour of work)

1. **Instant feedback.** Every click answers within a frame: pressed and hover states, a "sending…" state while the host answers, and refusals as a toast in plain English.
2. **Clarity.** A strong visual hierarchy (one primary button per screen), large targets (Fitts), short menus (Hick), and shortcuts shown in tooltips (recognition over recall). The Undo button is disabled with the reason when undo isn't allowed.
3. **Comfort and accessibility.** Reduce motion, high contrast, interface size, remappable keys, a visible keyboard focus everywhere, and Esc to go back.
4. **Robustness.** Crash notice on the next launch, diagnostics that are safe to share, atomic saves, and a clean exit.

## Responsiveness

| Term | Status | Evidence / plan |
|---|---|---|
| Perceived latency | Have | The command button reacts on press; the toast/pending state shows at once (`ui/screens/table_demo.gd`). |
| Optimistic UI | N/A for now | Commands wait for the host (authoritative). Over loopback the round trip is one or two frames. Phase 3 (internet) adds a pending ghost value for token drags. |
| Graceful degradation | Partial | Bad settings files fall back per value and keep a `.bad` copy (`services/settings_service.gd`). A missing 8K model falls back to the 4K one (`showcase/party_showcase.gd`). |
| Progressive enhancement | Partial | 8K textures are optional and local (`tools/upscale_textures.py`). |
| Skeleton screens / placeholders | Have | Loading screen with a progress bar (`ui/screens/loading_screen.gd`). Placeholder screens say which phase brings a feature. |
| Instant feedback | Have | Theme hover, pressed and focus styles for every button (`ui/theme/theme_factory.gd`). |
| Debounce / throttle | Have | Settings save 0.5 s after the last change (`SettingsService.SAVE_DELAY`). The NumberField key-repeat is throttled. |
| Prefetching | Missing | Phase 4 (maps and tokens). |
| Loading masking | Have | Screen changes fade, or cut instantly with reduce motion (`ui/router.gd`). |

## Interface

| Term | Status | Evidence / plan |
|---|---|---|
| Progressive disclosure | Have | Settings are split into tabs. The table demo's history panel can be collapsed. |
| Information scent | Have | Menu buttons have a subtitle saying what's inside ("Build and level your heroes"). |
| Visual hierarchy | Have | Type scale and a primary/secondary/flat button set (`ui/theme/ui_tokens.gd`). |
| Gestalt principles | Have | Panels group related controls; spacing comes from one scale (`UiTokens.SPACE_*`). |
| Fitts's law | Have | Buttons are at least 40 px tall (`UiTokens.TARGET_MIN`); the counter's +/- are large. |
| Hick's law | Have | Five main-menu choices; settings grouped into four sections. |
| Recognition over recall | Have | Tooltips show the shortcut ("Undo · Ctrl+Z"); the Undo button names the action it will undo. |
| Consistency / standards | Have | Esc goes back or closes; Enter confirms dialogs; the same button styles everywhere. |
| Mental model | Have | Undo says *why* it's unavailable ("The DM has acted since then…"). Errors explain what to do next. |
| Wayfinding | Partial | A breadcrumb title on every screen. Map wayfinding comes in Phase 4. |
| Minimap / compass | Missing | Phase 4 (map overview). |
| Waypoints / markers | Missing | Phase 4 (pings and markers on the map). |
| Contextual prompts | Have | Set is shown only to the DM; Undo/Redo are enabled only when possible. |
| Focus states / keyboard navigation | Have | A visible focus ring in the theme; each screen focuses its first control. Tab and arrow keys move through every menu. |
| Legibility | Have | 17 px base text at 1080p, scaled by the interface-size setting (auto from screen DPI and size). |
| Safe area / overscan | N/A | Desktop windows. |
| Accessibility | Partial | Have: interface size, reduce motion, high contrast, remappable shortcuts (`core/settings/settings_schema.gd`). Missing: colour-blind-safe status colours (Phase 4, with token conditions) and captions (no voice in-app). |
| Localization | Partial | All user-facing text is plain strings in one place per screen. String tables are not started (later). |

## Game feel (applicable items)

| Term | Status | Evidence / plan |
|---|---|---|
| Easing curves | Have | Every tween uses a cubic ease-out (`UiTokens.tween`); none are linear. |
| Juice | Partial | The counter value pops on change and toasts slide in. Dice and spell effects come in Phase 6. |
| Feedback layering | Partial | Visual only. Interface sounds come once the Interface bus has sounds (Phase 2 asset pass). |
| Animation principles | Partial | No overshoot yet: the counter changes with a plain cubic ease-out (anticipation and overshoot are a Phase 10 polish item). Character animations: showcase poses (retargeted). |
| Screen shake / trauma | Missing | Optional crit shake in Phase 6, behind a setting (off with reduce motion). |
| Camera damping / smoothing | Missing | Phase 4 table camera. |
| Readability / telegraphing | Missing | Phase 6: area-of-effect templates and turn indicators. |
| Inverse kinematics / foot planting | Missing | Phase 4+ tokens on uneven ground (optional). |
| Hitstop, impact frame | N/A | No real-time hits; dice results are the impact. |
| Coyote time, jump buffering, air control and the other movement items | N/A | No direct-control avatar. |
| Haptics, adaptive triggers, aim assist, dead zones | N/A | No controller support planned. |

## Fun and motivation

The DM's story supplies the core loop, so most of this belongs to the DM. Lantern's part:

| Term | Status | Evidence / plan |
|---|---|---|
| Onboarding / FTUE | Missing | Phase 2: first-launch guide ("Host a table / Join a table"). |
| Teach by doing | Partial | The counter demo is a safe sandbox that shows undo, refusals and other players live. |
| Affordance / signifiers | Partial | Buttons look pressable and disabled ones explain why. On-map signifiers come in Phase 4. |
| Diegetic UI | Missing | Phase 6: dice tray and initiative on the table itself. |
| Social presence | Partial | The demo shows who did what in the history. Pings and cursors come in Phase 3. |
| Player agency / expression | Missing | Phase 5 characters. |
| Photo mode | Missing | Phase 7 recap screenshots (the showcase already renders 4K stills). |
| Environmental storytelling, ambient life | Partial | Showcase ruins set (particles, flickering fire light). Content comes from the DM. |
| Collections, meta loop, variable reward, difficulty curve, rubber-banding | N/A | These are the DM's job at the table, not the tool's. |

## Multiplayer

| Term | Status | Evidence / plan |
|---|---|---|
| Authoritative server | Have | `core/net/host_session.gd`. The actor comes from the connection, never the message (`test_the_host_decides_who_sent_a_command`). |
| Cheat resistance | Partial | Every command is validated on the host. Phase 3 adds per-player projections so hidden things are never sent. |
| Interest management | Missing | Phase 3 (fog of war and DM-only notes). |
| Bandwidth budget | Partial | Envelope cap of 1 MiB (`core/net/envelope.gd`). The budget is set in Phase 3. |
| Clock synchronization | Partial | The host's clock stamps every event. |
| Snapshot / delta | Partial | Welcome snapshot plus event deltas, with resync on a gap (`test_a_replica_that_misses_an_update_resyncs`). |
| Prediction, reconciliation, interpolation, rollback, lag compensation, tick rate, jitter buffer | N/A | Turn-based table. |
| Onboarding: joining a game | Partial | Self-hosted by design (ADR 0007): the DM's PC is the server, with no relay or accounts. `core/net/invite_code.gd` gives typo-proof join codes (`tests/unit/test_invite_code.gd`). `ui/screens/join_screen.gd` shows a large paste box that fills itself from the clipboard and checks the code as it's typed. Phase 3 connects it, with UPnP and the connection doctor. |

## Systems correctness

| Term | Status | Evidence / plan |
|---|---|---|
| Determinism | Have | Pure reducers; replay rebuilds identical state (`test_replaying_history_rebuilds_the_same_state`). |
| Atomicity | Have | `core/save/atomic_file.gd`; the journal runs before state changes (`test_a_failing_journal_stops_the_change`). |
| Invariants | Have | Guards stop undo/redo that would break rules (`test_undo_is_refused_when_it_would_break_the_rules_now`). |
| Idempotency | Partial | Events carry sequence numbers; clients skip events they already have. Command de-duplication comes in Phase 3. |
| Eventual consistency | Have | Replicas converge, resyncing from a snapshot on a gap. |
| Fuzzing | Partial | Garbage network messages are ignored (`test_garbage_messages_are_ignored`). A save fuzzer comes in Phase 2. |
| Regression gates | Have | `tools/test.ps1`; the whole suite runs headless with exit code 0/1. |
| Golden / snapshot tests | Missing | Phase 2 save-format golden files. |
| Race conditions, deadlock, livelock | Have | Single-threaded event loop; the logger is mutex-protected (`services/log_buffer.gd`). |
| Fixed timestep, float determinism, large worlds | N/A | No physics simulation in the rules. |

## Performance

| Term | Status | Evidence / plan |
|---|---|---|
| Frame budget / profiling | Partial | F3 overlay: fps, frame time, events per second, network traffic (`ui/widgets/diagnostics_overlay.gd`). |
| Asset compression | Have | BC7/BC5 textures for the 8K models (`tools/upscale_textures.py` seeds Godot import presets). |
| Instancing | Have | MultiMesh scatter in the showcase set (`showcase/ruins_set.gd`). |
| Shader precompilation | Missing | Phase 4: warm up on the loading screen. |
| LOD / culling / streaming | Missing | Phase 4 maps. |
| Thermal throttling | Have | Frame-rate limit setting (`display/max_fps`). |

## Visual polish (3D, from the showcase; the table itself comes in Phase 4)

| Term | Status | Evidence |
|---|---|---|
| PBR, normal maps, roughness/metalness | Have | Character GLBs; upscaled maps. |
| Global illumination | Have | SDFGI + SSIL (`showcase/party_showcase.gd`). |
| Ambient occlusion | Have | SSAO quality 3 (`project.godot`). |
| Soft shadows | Have | 8192 directional shadows, soft-filter quality 4 (`project.godot`). |
| Volumetric fog, aerial perspective | Have | `showcase/party_showcase.gd` (environment setup). |
| Bloom / glow, depth of field, adjustments | Have | Same file; bokeh quality 3 (`project.godot`). |
| MSAA, debanding, anisotropic filtering, mipmaps | Have | `project.godot`; mipmapped portraits. |
| Reflections, decals, weathering, wind, terrain blending | Missing | Phase 4 look-dev for maps. |

## Audio

| Term | Status | Evidence / plan |
|---|---|---|
| Bus layout (music, ambience, effects, interface) | Have | Created and volume-controlled by `services/settings_service.gd`. |
| Ambience beds, adaptive music, random variation, voice limiting | Missing | Phase 7 (DM soundboard). Use `AudioStreamRandomizer` for dice. |
| Spatial audio, occlusion, reverb zones | N/A or later | A table, not a world to walk through. |

## Production and quality

| Term | Status | Evidence / plan |
|---|---|---|
| Crash reporting | Have | A crash marker leads to a notice on the next launch; "Copy diagnostics" with home paths removed (`services/log_service.gd`). |
| Feature flags | Partial | Every effect added gets a setting (reduce motion turns off all UI motion). |
| A/B captures, visual regression | Partial | Showcase renders at 1080p and 4K (`showcase/renders/`). Automated comparisons come later. |
| Playtesting | Partial | The Playtest Kit exists outside the repo (not wired in; it's the user's private kit). |
| Bisecting regressions | Have | Used to find the exit leak (ADR 0006). |
