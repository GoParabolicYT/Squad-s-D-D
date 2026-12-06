# Release stream: handoff

Story-free. Phase 10 "The Shine", the installer part: the Windows export, the leak-proof build, the Inno Setup
installer, the DM campaign pack, campaign models at run time and over the network, the build stamp, and the
quick-start guides. Updated 2026-12-06 05:10.

**Owns:**
- `export_presets.cfg`
- `tools/release/**` (`publish_cycle.sh` is the orchestrator's, built on `build.ps1`)
- `tools/installer/**`
- `core/release/**`
- `docs/guides/**`
- `ui/screens/vault/dm_pack_*.gd`, plus one marked hook in `ui/screens/vault/campaigns_screen.gd`
- `tests/unit/test_release*.gd`, `tests/unit/test_dm_pack*.gd`

## The rules that never change

- The player installer never contains `campaign/` or `world/reference/`. That keeps the DM's secrets off the other
  players' PCs, and the in-game spoiler firewall depends on it.
- Step 4 of `build.ps1` reads every file in `Lantern.pck` (`core/release/pck_index.gd`) and fails the build on any of:
  - `campaign/`, `world/reference/`, `tests/`, `tools/`, `docs/`
  - raw `.fbx`, `.blend`, `.md` or `.py` files
  - imports whose source was left out
  - broken remaps
  - missing Mixamo clips or `assets/hq/` files

  Private rules report counts only.
- The DM's data reaches the DM's PC only as the `.lanterndm` pack:
  - `make_dm_pack.py` prints counts and sizes only.
  - "Load DM campaign pack…" checks every file's sha256 before swapping it in.

## How to test

| What | Command |
|---|---|
| Unit tests (private mirror) | `bash tools/dev/mirror_test.sh release --filter=test_release` (24 tests), then `--filter=test_dm_pack` (10) |
| Full build | `powershell -ExecutionPolicy Bypass -File tools\release\build.ps1` (about 6 min with an imported mirror; output in `Documents\Lantern Builds`) |
| End-to-end proof | `powershell -ExecutionPolicy Bypass -File tools\release\smoke_install.ps1 -DmPack "<pack>"` (install, boot, DM pack models, minis' clips, uninstall) |
| DM pack | `python -I tools/release/make_dm_pack.py "<folder outside the repo>"` |
| Network bench | `Godot --headless --path <mirror> --script res://tools/release/model_stream_bench.gd -- --mbps=10 --players=5` |

## Where things stand

- **Build at 02:52** (Godot 4.7.2):
  - `Lantern.pck` 2,692 MB, 2,232 files.
  - Leak check PASS: 0 forbidden; 231 of 231 required resources shipped (all 16 Mixamo clips imported, `assets/hq/` 215 of 215).
  - Installer 2,067 MB: an `.exe` plus one `.bin` slice.
  - Since then, publish_cycle uses 2,000,000,000-byte slices for GitHub.
- **Smoke test passed:**
  - silent install;
  - boot exit 0, "Ready in 12552 ms", 0 errors;
  - DM pack probe in the installed pck: PASS, 232 files, 18 of 18 models loaded with meshes;
  - the minis use the real Walk, Run and Idle clips;
  - uninstall kept the user's data.
- **DM pack (02:43):**
  - 232 files, 474 MB;
  - monsters 101, interiors 37, plan 24, world_reference 3, others 67;
  - `campaign/story/` was still empty then: rebuild the pack after the story helper writes it.

## Waiting on other owners (exact lines)

1. **`core/modules.gd` (orchestrator).**
   - In `registry()`: `ModelPrefetchModule.register(reg)  # Phase 10: models sent ahead to the players (core/release/model_prefetch_module.gd)`
   - In `initial_state()`: `ModelPrefetchModule.initial(state)`
2. **`core/table/token_module.gd` (table).**
   - Add `"model_key"` to `DM_FIELDS`.
   - In `sanitize()`, after the `"model"` line, add `"model_key": TableModule.text(raw.get("model_key"), 64),`.
3. **`core/combat/combat_module.gd` `_place_token` (combat).** In the `tok` dictionary, add `"model_key": _text(place.get("model_key"), 64),`.
4. **`ui/screens/combat/combat_setup_view.gd`, after the `CombatPlacement.place(...)` line (combat UI).**
   - Add `ModelShare.share_places(group)  # [release] seal campaign models for the players (DM's PC)`.
   - Optionally follow it with `ModelShare.prefetch(Net.seat, ModelShare.dm_files(), PackedStringArray(uris), true)`.
5. **`game/table/token_view.gd` `setup()` (table).** Replace the `if not path.is_empty() and ResourceLoader.exists(path):` block:
   - First try `var shared := ModelShare.instantiate(tok, Net.assets)` and build with it when it isn't null.
   - Otherwise use `CampaignAssets.exists(path)` and `CampaignAssets.instantiate(path)` instead of `ResourceLoader.exists` and `load`.
   - Otherwise build the pawn, and call `ModelShare.shimmer(model_root, true)` when `ModelShare.pending(tok, Net.assets)`.
   - The table view rebuilds a token when `Net.assets.ready(sha)` matches `AssetRef.hash_of(tok.model)`.
6. **Session start (DM command center or session panel).** Call `ModelShare.prefetch(Net.seat, ModelShare.dm_files(), ModelShare.map_models(state, map_in_play) + planned model paths)`.
7. **`core/combat/monster_models.gd` (combat).**
   - Line 35: `_table = build(_read(CampaignFiles.path("monsters/index.json")), _read(CampaignFiles.path("monsters/token_models.json")))`
   - Line 86: `return ResourceLoader.exists(path) or FileAccess.file_exists(path) or CampaignAssets.exists(path)`
8. **`core/combat/ai/ai_profiles.gd:26` (combat).** `JsonUtil.read_file(CampaignFiles.path("monsters/behaviour.json"))`
9. **`core/app_info.gd` (phase1).**
   - Add `static func build() -> String: return BuildInfo.build()`.
   - Change `summary()` to `"Lantern %s%s (%s) on Godot %s" % [version(), (" " + BuildInfo.label()) if not BuildInfo.label().is_empty() else "", PHASE, engine_version()]`.
   - The main menu's about line already shows `AppInfo.summary()`.
10. **Lobby build check (phase1, `core/net/client_session.gd:135` and `host_session.gd:189`).**
    - The hello carries `"build": AppInfo.build()`.
    - When the versions match but both builds are stamped and differ, let the player in with a notice: "The DM is on build X, you're on Y: download the latest from the link."
11. **`core/net/assets/data/assets.json` "transfer" (net, item 4 from the orchestrator).**
    - `"chunk_bytes": 16384`, `"peer_bytes_per_s": 196608`, `"total_bytes_per_s": 393216`, `"burst_bytes": 65536`
    - The current 4 MB/s throttle lags the table by 31 s at a 10 Mbps upload (see the numbers below).
12. **`game/table/table_environment.gd:9` (table).** `docs/data/art_direction.json` isn't in exports (`docs/` is excluded): copy it into `game/table/data/` and point `ART` there.
13. **`.gitignore`.** Add `*.lanterndm`.

## Models over the network (D2-SYS-17 follow-up): the design

- The DM's PC seals each campaign `.glb` (`ModelSeal`):
  - AES-256-CBC with an HMAC-SHA256 tag;
  - the key and IV are derived from a per-DM secret plus the model's sha256, so the same model always seals to
    the same file;
  - the result is wrapped in an empty, valid glTF, so the existing asset transfer carries and caches it unchanged.
- The public `prefetch` root (`ModelPrefetchModule`) lists the sealed uris. It names no paths, and only the DM can set it.
  Every player's `AssetClient` fetches them in the background, throttled. They're cached as
  `user://cache/assets/<sha256>.glb`, survive restarts and aren't fetched again.
- The key travels only inside the token (`model_key`). A hidden token never reaches a player (`core/net/visibility.gd`),
  so a player can open the model exactly when it's shown.
  - Opened in memory only (`GLTFDocument.append_from_buffer`).
  - Opened in anything else, the cached file is an empty scene.
- Bench (`tools/release/model_stream_bench.gd`): a 12.4 MB monster (the campaign's median 2K-texture model),
  5 players, 30 ms latency.

  | DM upload | Throttle | Last player has the model | Table lag (median / 95th / worst) |
  |---|---|---|---|
  | 10 Mbps | current | 73 s | 31.3 s / 33.0 s / 33.2 s |
  | 10 Mbps | 732 KB/s | 97 s | 34 ms / 44 ms / 253 ms |
  | 10 Mbps | 384 KB/s | 198 s | 30 ms / 44 ms / 238 ms |
  | 5 Mbps | current | 219 s | 103 s / 134 s / 136 s |
  | 5 Mbps | 366 KB/s | 195 s | 39 ms / 59 ms / 497 ms |

  Four models in one run took too long for the bench (over 20 minutes of wall time). The time scales with the bytes
  sent, so about 6.5 min at 732 KB/s is an estimate, not a measurement.

## Notes

- The character 8K copies (`assets/characters/*_8k*`) are kept out of the export (the orchestrator's call).
  `assets/hq/` ships whole.
- The local backup zip should include `assets/hq/` next to `campaign/`. This stream has no backup script.
- No app icon is set in `project.godot`.
- Campaign GLB textures load uncompressed at run time, which costs VRAM.
- The shared tree sometimes doesn't compile while other streams are mid-edit. The build's test step then stops
  the build, as it should. Rebuild once things settle.
