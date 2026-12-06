# LANTERN — Master Engineering Plan
*A 3D virtual tabletop for D&D 5e, built in Godot, for a remote Discord group. The DM hosts and the players join.*

> **Codename: Lantern.** The DM carries the lantern, and the players only see what its light touches. Rename it whenever you like.

| | |
|---|---|
| **Engine** | Godot **4.7.2-stable**, already installed at `Desktop\Game Design\_Godot` |
| **Language** | Typed GDScript |
| **Rules** | D&D 5e, 2014 and 2024 rules through a per-campaign Ruleset switch |
| **Table** | 1 DM (host) + up to 8 players + spectators |
| **Voice** | Stays in Discord |
| **Independence** | **Self-hosted.** The DM's PC is the server and friends connect straight to it. No accounts, no relay, no cloud, no store or launcher: Lantern ships as its own installer ([ADR 0007](adr/0007-self-hosted-no-third-party.md)) |
| **Companion docs** | [FEATURE_BIBLE.md](FEATURE_BIBLE.md) (every mechanic, mapped to phases) · [DM_REQUIREMENTS_BRIEF.md](DM_REQUIREMENTS_BRIEF.md) (spoiler-free questions for the DM) |

## Phase map

| # | Phase | What you can do when it's done | Status |
|---|---|---|---|
| 0 | **Pre-production** | Plan, rules map, art direction, party models, animation library, look test | ✅ |
| 1 | **Bedrock** | The app launches; the core engine works and is tested | ◐ built and verified; gate and commit 2026-12-06 (`phase-1-bedrock`) |
| 2 | **The Vault** ⭐ | Create a campaign that *cannot* lose data; rewind time | ◐ built (67 tests, crash torture); hooked into hosting by Phase 1 |
| 3 | **The Table** | The DM hosts on their own PC; friends paste the DM's invite code and are in within 60 s; chat and presence | ◐ built ahead of schedule: 3.1 direct + loopback (DTLS), 3.2 UPnP (RouterDoor), 3.4 flood and size limits, 3.5 join by code end to end, 3.6 roles incl. co-DM and spectator, 3.8 reconnect with resume tokens, 3.11 ready/hand/away/ping; chat, presence, Connection Doctor, lossy test bench; spoiler firewall (per-viewer projection) in progress |
| 4 | **The Rules** | Full 5e rules engine + compendium + homebrew editor | ◐ built: engine, SRD pack (593 entries), compendium, homebrew (spells/monsters/items) |
| 5 | **The Heroes** | Build and play your real characters on full sheets with 3D looks | ◐ building |
| 6 | **Dice & Declarations** ⭐ | **Run a real theater-of-the-mind session.** First real-use milestone | ◐ declarations built (Phase 1 session); dice engine + 3D dice + shared rolls and cups building |
| 7 | **The World** | Explore 2D/3D/HD maps with fog, light and animated minis | ◐ building (tabletop + Iknoxia 3D) |
| 8 | **The Battle** | Full tactical combat: initiative, AoE, reactions, undo | ◐ building |
| 9 | **The Storyteller** | DM command center: lore, NPCs, influence, audio, cinematics | ◐ built: command center, codex, NPCs, handouts, quests, Tracks, calendar, random tables, session tools; 9.1 prep mode (set the scene) built by Phase 1 |
| 10 | **The Shine** | VFX, styles, accessibility, performance, installer → **v1.0** | ☐ |

Phases 1–3 are the foundation and stay invisible; everything later stands on them. Graphics polish comes late on purpose: the brief ranks **saves and ease of use first**, then graphics, effects and styles, so the phase order does too.

---

## 1. Pillars (ranked: when two collide, the higher one wins)

1. **Never lose anything.** Every action is on disk before the table sees it. There's no Save button because nothing is ever unsaved.
2. **Effortless.** A new player joins and rolls their first check in under 2 minutes, without reading a manual.
3. **The DM is in charge.** Every automation can be turned off, every number overridden, every rule customized.
4. **Declare → Rule → Roll → Resolve.** Players say what they want to do, the DM decides what it takes, and the dice settle it.
5. **Spoiler firewall.** A player's computer never receives anything their character can't know.
6. **Beautiful.** HD diorama look, 3D animated characters, effects worth cheering for.
7. **Complete.** Everything in the Feature Bible, plus homebrew for anything it's missing.

## 2. Golden UX rules (every phase must pass these)

- **2-click rule:** any common table action (roll a skill, attack, cast, apply damage, reveal) takes 2 clicks or fewer.
- **Nothing is final:** every action can be undone (the DM can undo anything; players can undo their own until the DM acts on it).
- **Every number explains itself:** hover → full breakdown (*AC 17 = 10 base + 3 Dex + 2 shield + 2 Defense style*).
- **Plain-English errors:** never "Error 0x3F". Say what happened and what to do next.
- **No networking knowledge needed:** the DM's invite code is all a player needs to join. When the DM's router needs a change, Lantern says exactly which one, in plain words.
- **Readable on a laptop:** works at 1366×768, UI scale 75–200 %.
- **Teach in context:** empty screens show what to do; hovering any rules term shows its rules text.
- **Same place, same thing:** an action lives in the same spot on every screen, so it's learned once.

## 3. Locked decisions (defaults that can be revisited, with the reason recorded)

| Decision | Choice | Why |
|---|---|---|
| Engine version | Godot 4.7.2, pinned for each phase | Upgrading mid-phase only adds risk; re-check between phases |
| Language | Typed GDScript, with untyped-code warnings treated as errors | Fast iteration, and it's the engine's best-supported language, so every export target stays open |
| Renderer | Forward+ on desktop (Compatibility for a future web client) | Forward+ provides volumetric fog, SSIL and SDFGI for the HD look |
| Physics | Jolt (built into Godot) | Stable stacking and contacts for dice and props |
| Authority | **Host-authoritative**: the DM's machine is the server and owns the save | One source of truth; nothing to cheat; works offline for prep |
| State model | **Event-sourced**: Command → validate → Event → reducer → state | One mechanism provides saves, undo, rewind, network sync and session recaps |
| Saved data | JSON (+ zstd-compressed snapshots), schema-versioned | Human-readable, diffable and safe. **Never** load `.tres/.res` files from outside the project: Godot resource files can contain scripts |
| Network | **Direct, self-hosted**: the DM's PC runs the server (ENet over UDP). Lantern asks the DM's own router to open the port (UPnP) and turns the address into an invite code. **Loopback** for solo prep and tests. No relay, no cloud, no accounts ([ADR 0007](adr/0007-self-hosted-no-third-party.md)) | The group wants Lantern to depend on nothing but their own PCs. It costs nothing, can't be shut down by anyone else, and the game data never leaves the table |
| Voice | Discord, not rebuilt, and not integrated: Lantern only puts text on the clipboard ("Copy invite", "Copy recap") for pasting anywhere | It already works, and everyone's already there. No Discord SDK or webhook means no outside dependency |
| Distribution | **Lantern's own Windows installer** (built offline with Inno Setup from the Godot export). No store, launcher or update server; a new version is a new installer the DM hands out | Fully independent; one file to install, one click to uninstall |
| Rules content | SRD 5.2.1 + SRD 5.1 (CC-BY-4.0) built in; everything else through homebrew packs | Legal and complete |
| Ruleset | Per-campaign switch: 2014 / 2024 / custom mix | Groups mix editions, so every rule that differs is a toggle |
| Dice RNG | Host-side cryptographic RNG with commit-reveal receipts | Fair and verifiable; clients never get seeds |
| Tests | GUT (headless) + your Godot Playtest Kit for visual runs | Rules math needs golden tests; visuals need screenshots |
| Version control | Git from day one; one branch per phase | Every step can be reviewed and reverted |

---

## 4. Architecture

### 4.1 The one loop everything runs on

```
 PLAYER CLIENT                                DM HOST (authoritative)
 ┌───────────────────────┐   Command      ┌─────────────────────────────────────┐
 │ UI · 3D view · dice   │ ─────────────▶ │ 1 Validate (permissions + rules)    │
 │                       │                │ 2 Resolve (rules engine, dice RNG)  │
 │ local projection      │                │ 3 Event → JOURNAL on disk (flushed) │
 │ (only what this       │   Filtered     │ 4 Reducer applies event → State     │
 │  character knows)     │ ◀───────────── │ 5 Visibility filter per recipient   │
 └───────────────────────┘   events       │ 6 Broadcast                         │
                                          └─────────────────────────────────────┘
```

- **Commands** are requests ("move token A to C4", "declare: I climb the wall"). The host can refuse them.
- **Events** are facts ("token A moved", "rolled 17 vs DC 15: success"). Once journaled, they're permanent history.
- The **reducer** is a pure function, `(state, event) → state`, with no randomness and no I/O. That's what makes replay, undo and rewind exact.
- **Undo** appends a compensating event, so history is never deleted. **Rewind** rebuilds the state from the journal up to any point.
- The DM's own UI goes through the same path over a loopback connection: **one** code path, not two.

### 4.2 Folder layout

```
lantern/
├─ project.godot
├─ core/              # PURE logic: no Nodes, no scene tree → fully headless-testable
│  ├─ commands/       # command classes + validators
│  ├─ events/         # event classes + reducer
│  ├─ state/          # campaign / world / character data models
│  ├─ rules/          # ruleset, effects & modifiers, formula engine, conditions
│  ├─ dice/           # notation parser, RNG, fairness receipts
│  ├─ content/        # content-pack loader, schema validation, migrations
│  ├─ net/            # protocol, envelopes, transports, visibility filter
│  └─ save/           # journal, snapshots, atomic writer, recovery
├─ services/          # autoload singletons wrapping core (kept thin)
├─ game/              # 3D world: table, maps, tokens, dice tray, camera, fx, lighting
├─ ui/                # theme, widgets, sheets, DM panels, player HUD, menus
├─ content/
│  ├─ srd51/          # SRD 5.1 JSON pack + attribution
│  └─ srd521/         # SRD 5.2.1 JSON pack + attribution
├─ assets/            # models, animations, textures, audio, shaders, fonts
├─ tests/             # GUT unit + integration + golden rules tests + save fixtures
├─ tools/             # SRD converter, schema tools, test & run scripts
└─ docs/              # this plan, the feature bible, decision records (ADRs)
```

**Campaign content never goes in the repository.** Your DM's world lives only in their campaign folder (below), which keeps it out of the source code and out of your sight.

### 4.3 Autoload services

| Service | Job |
|---|---|
| `Log` | Ring-buffer log, crash log, diagnostics bundle |
| `Bus` | Typed app-wide signals between the UI and services |
| `Settings` | Per-user settings (graphics, audio, keys, accessibility), separate from campaigns |
| `Content` | Loads and validates content packs; answers "what is spell X?" |
| `Store` | Holds the state, runs the reducer, emits the change signals the UI binds to |
| `Vault` | Journal, snapshots, backups, recovery, migrations |
| `Net` | Transports, sessions, roles, sync, asset streaming |
| `Rules` | Derived stats, the effect pipeline, validation, automation levels |
| `Dice` | Parsing, rolling (host only), receipts, roll requests |
| `Audio` | Music, ambience, SFX, soundboard, per-player mix |

### 4.4 Where data lives

`project.godot` sets a custom user folder, so everything sits under `%APPDATA%\Lantern\`:

```
%APPDATA%\Lantern\
├─ settings.json
├─ characters\<char-id>\           # each player's own copies of their characters
├─ cache\assets\<sha256>           # downloaded maps / portraits / audio (players)
└─ campaigns\<campaign-id>\        # DM only
   ├─ campaign.json                # manifest: name, ruleset, schema_version, packs
   ├─ journal\00000001.jsonl       # append-only events, hash-chained
   ├─ snapshots\00004200.json.zst  # full state every N events
   ├─ checkpoints.json             # named save points ("Before the vault door")
   ├─ packs\                       # the campaign's own content (the world)
   ├─ assets\                      # imported maps, portraits, music
   ├─ backups\                     # rolling backups
   └─ LOCK                         # detects unclean shutdowns
```

### 4.5 The spoiler firewall (how hidden things stay hidden)

Every piece of state carries a **visibility rule**: `dm_only`, `party`, `players:[ids]`, `if_seen` (fog/vision), `if_known` (lore reveals) or `if_language` (written or spoken in a language). Before sending anything, the host builds a **projection** for each recipient. Hidden tokens, secret DCs, unrevealed lore, DM notes and (unless the DM allows it) monster HP are **never serialized** for that player. Data that's never sent can't be datamined, so a player who digs through game files or watches network traffic still learns nothing early. An automated test in Phase 3 dumps every byte sent to a player and searches it for hidden IDs; it must find none.

---

## 5. The Ten Phases

Each phase lists:
- **Steps**: self-contained work units, each with its own tests
- **Ships**: what you can touch at the end
- **Done when**: exit criteria; the phase isn't finished until these pass
- **DM customization added**
- **Risks** and how they're handled

---

### PHASE 0 — Pre-production ✅
*Goal: decide what we're building and prove the look before writing the app.*

**Done**
- **0.1** This plan, the [Feature Bible](FEATURE_BIBLE.md) (every mechanic, mapped to phases) and the spoiler-free [DM requirements brief](DM_REQUIREMENTS_BRIEF.md).
- **0.2** [Art direction](ART_DIRECTION.md): renderer stack, quality tiers, style presets, VFX rules.
- **0.3** The party's four models on the Mixamo rig (Itachi's void face, Brisky's hair fix, Brisky at 3 ft), plus the [462-clip animation library](ANIMATION_LIBRARY.md).
- **0.4** Look test: the party showcase (`showcase/`), a ruined-temple scene with the full graphics stack, rendered at 1080p and native 4K. Pose retargeting with aim alignment.
- **0.5** Asset tools: animation-library builder, GLB editor, GPU texture upscaler (local 8K copies).
- **0.6** Public GitHub repo with Git LFS for models; the spoiler rule written into the README.

**Still open (needs the table, not code):** the DM's answers to the requirements brief and the group's open questions (section 10). Everything defaults sensibly until then.

---

### PHASE 1 — Bedrock: project, architecture, core loop
*Goal: an empty but correct skeleton where every later feature already has a place to go.*

**Steps**
1. **1.1** Create the Godot 4.7.2 project: Forward+, custom user folder `Lantern`, minimum window 1280×720, HiDPI, resizable. Record the pinned version in `docs/`.
2. **1.2** Git repo, `.gitignore`, `.gitattributes` (LFS for models and audio), branch-per-phase convention, `docs/adr/` for decision records.
3. **1.3** Coding standards: static typing everywhere, `class_name` on core classes, past-tense signal names, doc comments, untyped-code warnings promoted to errors.
4. **1.4** Test harness: install GUT; `tools/test.ps1` runs every test headless; wire in your Godot Playtest Kit for screenshot runs.
5. **1.5** Core primitives: sortable unique IDs (time + random), a `Result` type (ok, or an error with a plain-English message), JSON helpers that **turn whole numbers back into ints** (Godot parses every JSON number as a float, so a level 3 comes back as 3.0).
6. **1.6** Command/Event framework: `Command` (id, actor, timestamp, payload) → `Validator` → `Event` → pure `Reducer` → `Store` with fine-grained change signals.
7. **1.7** Undo/redo through compensating events, with an undo stack per actor.
8. **1.8** Loopback transport, so the DM's UI runs through the networked path from day one.
9. **1.9** Logging & diagnostics: ring-buffer log, crash log shown on the next launch, an F3 overlay (FPS, events/sec, network stats), a "Copy diagnostics" button.
10. **1.10** Settings service (graphics, audio, controls, accessibility) that applies changes live and has a reset.
11. **1.11** UI foundation: a Theme built from design tokens (color, spacing, radius, type scale) and base widgets: Panel, Tabs, Tooltip-with-breakdown, Toast, Modal, Confirm-with-undo, and a number field with +/− and expression entry (`=12+3`).
12. **1.12** App shell: main menu (**Host · Join · Characters · Content · Settings**), scene router, loading screen with progress.

**Ships:** the app launches to a polished main menu. A demo "counter" command runs Command → Event → Reducer → UI, with undo and redo.
**Done when:** all tests pass headless; a cold start takes under 3 s; there are zero untyped-code warnings.
**DM customization added:** design tokens exist, so the whole UI can be re-skinned later.
**Risks:** over-building abstractions early. *Mitigation:* every abstraction needs a real user within two phases.

---

### PHASE 2 — The Vault: saves, data integrity, content packs ⭐ *top priority*
*Goal: make data loss structurally impossible, and make old saves load forever.*

**Steps**
1. **2.1** Campaign folder spec + manifest + a `schema_version` in every file.
2. **2.2** **Atomic writer**: write to `.tmp` → flush → rename over the target. A test proves Windows replace behaves, so a crash mid-write can never leave a half-written file.
3. **2.3** **Journal**: every accepted event is appended *before* it's broadcast (write-ahead). One JSON line per event, each carrying `prev_hash` + `hash` (SHA-256 via `HashingContext`), so corruption is pinpointed to the exact line.
4. **2.4** **Snapshots**: zstd-compressed full state every N events, on every scene change and at session end. Loading = newest valid snapshot + replay of the journal after it.
5. **2.5** **The journal is the autosave.** There's nothing to "save". Named **checkpoints** ("Before the boss") are bookmarks in the same timeline.
6. **2.6** **Recovery**: a `LOCK` file detects crashes, and the next launch says *"Recovered your session: 0 actions lost."* A damaged file falls back to the previous snapshot and the hash chain is re-verified.
7. **2.7** **Rolling backups**: hourly during play and at every session end, with the last 30 kept. Optional **mirror folder**: point it at a OneDrive, Google Drive or Dropbox folder for free off-site backups.
8. **2.8** **Migrations**: chained `v1→v2→v3…` upgrade functions. A sample save from every past version stays in the tests forever and must keep loading.
9. **2.9** **Time Machine UI**: a timeline of sessions, checkpoints and key events. Preview any point. Restoring **creates a branch** and never destroys history.
10. **2.10** **Campaign bundles**: export/import `.lantern` files (zip) for moving, sharing or archiving, protected against malicious paths and oversized files.
11. **2.11** **Character portability**: players keep local copies of their characters; versions are reconciled on join (the host wins during a session, and any mismatch is shown side by side).
12. **2.12** **Content packs**: manifest (id, version, dependencies, license), load order, overrides (homebrew can replace SRD entries), and schema validation with readable errors (*"Spell 'Firebolt+': damage formula '2d' is missing a die size"*).
13. **2.13** **Torture tests**: 1,000 simulated kills mid-write, random corrupted bytes, a 200,000-event journal that must load in under 2 s with snapshots.

**Ships:** create and open campaigns that are always saved, the Time Machine, export/import.
**Done when:** killing the app at any random moment and reopening it loses **zero** confirmed actions, and every past save version loads.
**DM customization added:** checkpoint naming, backup frequency, mirror folder, retention.
**Risks:** the journal growing over a long campaign. *Mitigation:* snapshots, with old journal segments archived into the bundle.

---

### PHASE 3 — The Table: networking, lobby, roles, spoiler firewall
*Goal: the DM clicks Host on their own PC, friends paste the DM's invite code, and everyone's in. No outside server is involved at any point ([ADR 0007](adr/0007-self-hosted-no-third-party.md)).*

**Steps**
1. **3.1** `Transport` interface + implementations: **Direct** (ENet over UDP, IPv4 and IPv6, encrypted with DTLS using a key the DM's PC makes itself) and **Loopback**. Direct works the same over the internet, a home LAN, or any virtual LAN a group already uses, but never needs one.
2. **3.2** **Opening the door, automatically and locally**: on Host, Lantern asks the DM's own router to forward the port through UPnP (Godot's built-in `UPNP`; it talks only to the router in the DM's house) and reads the public address from the router. It removes the forward when the session ends. If the router says no, Lantern explains why in plain words and shows a **port-forwarding guide** (one switch for UPnP on most routers, or the exact port to forward), then lets the DM type the public address from the router page. It also detects **carrier-grade NAT** (the router's own outside address is a shared one), where no router setting can help, and says so honestly, with the options: IPv6, asking the ISP for a public address, or a virtual LAN of the group's choosing.
3. **3.3** Protocol: versioned message envelopes. The handshake checks the app version, protocol version and content-pack hashes, and **downloads missing packs and assets automatically** for players.
4. **3.4** Network safety: object decoding stays disabled (`allow_object_decoding = false`), plus message size limits, rate limits, and host-side validation of every command.
5. **3.5** **Join by code, the whole flow** (the user's brief: *"make connecting to the DM very easy"*):
   - **DM:** Host → choose campaign → the lobby shows a **big join code** (`235G-0W87-9H0M-WN10`) with **Copy code** and **Copy invite** (a ready-to-paste message: install Lantern, open it, click Join, paste the code). The code packs the DM's address, port and a per-session join secret, so a stranger who finds the open port still can't get in. **New code** revokes the old one.
   - **Friend:** install → open Lantern → **Join a game** is one of the two big buttons on the main menu → a large, clearly labelled paste box with a **Paste** button. If the clipboard already holds a Lantern code, the box fills itself. Pasting the DM's whole invite message works too: Lantern finds the code inside it.
   - The box checks the code as it's typed or pasted: case, spaces and dashes don't matter, look-alike characters (O/0, I/L/1) are accepted, and a built-in check digit catches typos before any connection is tried (*"That code doesn't check out: a character is missing or mistyped. Copy it again from the DM's message."*). Then → pick or create a character → in.
   - On a version mismatch, both sides see both version numbers and what to do (*"The DM is on 1.3.0 and you're on 1.2.1. Ask the DM for the 1.3.0 installer."*).
   - *Already built in Phase 1:* the code format (`core/net/invite_code.gd`, tested) and the Join screen with its paste box; Phase 3 connects them to the real transport.
6. **3.6** Roles: **DM**, **Co-DM**, **Player**, **Spectator**, with a permission matrix the DM can edit (who moves which tokens, who sees whose HP, who can draw, ping or whisper).
7. **3.7** **Visibility projection** (the spoiler firewall, §4.5) + the automated leak test.
8. **3.8** Late join & reconnect: filtered snapshot → event stream; resume tokens; auto-reconnect with a countdown. If the DM drops, players see *"Waiting for the DM…"* and nothing is lost.
9. **3.9** Asset streaming: chunked, hash-addressed and cached on each player's disk, so each map downloads only once. Progress is shown.
10. **3.10** Chat: in-character / out-of-character / whisper / DM broadcast; roll cards; emoji reactions; `/commands` (`/r 1d20+5`, `/w Name`). In-character lines float above the speaker's token as speech bubbles.
11. **3.11** Presence: ready, AFK, raised hand, typing, player color, connection-quality badge.
12. **3.12** **Connection doctor**: a panel both sides can open that says, step by step, what works and what doesn't (router reached? port open on the router? firewall rule present? DM reachable on IPv4/IPv6?), with the fix for each. All checks run locally; the first friend to join is the outside test, and their join screen names the exact step that failed.
13. **3.13** Absent players: the DM can pilot their character, or set it to "in the background".
14. **3.14** Network test bench: simulated 200 ms latency + 5 % packet loss, 8 clients, a 4-hour soak test.

**Ships:** a working multiplayer lobby, chat and presence on top of the Phase 2 campaign.
**Done when:** the DM + 5 remote friends join within 60 s, with no router changes on a UPnP router; a player's cable can be pulled and reconnected without disruption; the leak test finds zero hidden IDs; a packet capture shows no traffic to anything except the DM's PC and the DM's router.
**DM customization added:** permission matrix, chat channels, what players can see of each other, the port number.
**Risks:** home routers and carrier-grade NAT, now that there's no relay to fall back on. *Mitigation:* UPnP by default, IPv6 when both sides have it, the port-forwarding guide and connection doctor, and checking the DM's connection early (open question 4).

---

### PHASE 4 — The Rules: 5e engine, compendium, homebrew
*Goal: all of 5e as data. The engine computes it and explains it, and the DM can override it.*

**Steps**
1. **4.1** **Ruleset model**: a 2014 or 2024 base, plus a toggle for every rule that differs (exhaustion model, weapon mastery, species vs race, background ability increases, surprise, grapple model, hit-dice recovery, crit variant, encumbrance variant…).
2. **4.2** **Content schemas**: species, class, subclass, background, feat, spell, item (weapon/armor/gear/magic/consumable), monster, condition, language, skill, tool, damage type, action, hazard, trap, disease/poison, vehicle.
3. **4.3** **SRD importer** (`tools/`): converts SRD 5.1 + 5.2.1 into validated JSON packs. The in-app Credits page carries the CC-BY-4.0 attribution.
4. **4.4** **Formula engine**: a safe, purpose-built parser for formulas like `1d8 + @str.mod + @prof`, with references, functions (`max`, `floor`, `ceil`) and per-level scaling. It never runs Godot's `Expression` on user-written text.
5. **4.5** **Effect & modifier pipeline**, the heart of the engine. Effects are data, e.g. `{target: "ac", op: "add", value: 2, while: "wielding shield", source, duration, stacking}`. Every stat is computed in layers (base → species → class → feats → items → conditions → temporary → DM override), and each layer **keeps its explanation** for the hover breakdown.
6. **4.6** **Conditions engine**: all 15 conditions with mechanical effects and reminder text. Custom conditions use the same building blocks.
7. **4.7** **Action model**: action economy, both rulesets' action lists, triggered reactions, limited uses with recharge (short rest / long rest / dawn / d6).
8. **4.8** **Automation levels**, set per category (attacks, damage, saves, conditions, resources, movement): *Off* (pure tracker) · *Assist* (pre-filled, a person confirms) · *Auto*. Plus global **DM fiat**: set any value, with each override logged with a reason.
9. **4.9** **Compendium browser**: search, rich filters, favorites, recently used; drag a spell, item or monster onto a sheet or the map.
10. **4.10** **Homebrew editor**: a form editor for every content type with a live preview card, "duplicate & modify", validation, and pack export to share.
11. **4.11** **Golden tests**: hand-checked expected values (Fighter 5 attack math, the multiclass slot table, AC for every armor, encumbrance, Sneak Attack crits, concentration DCs).

**Ships:** compendium + homebrew editor + a rules engine that computes any SRD build.
**Done when:** every golden test passes on both rulesets, and a homebrew species, spell and item can each be created in under 5 minutes and behave mechanically.
**DM customization added:** the full ruleset panel, automation levels, homebrew for everything.
**Risks:** 5e's endless edge cases. *Mitigation:* an unusual feature falls back to "reminder text + manual" instead of blocking.

---

### PHASE 5 — The Heroes: sheets, builder, progression, 3D appearance
*Goal: every player builds their real character in under 15 minutes, and the sheet is the best thing on their screen.*

**Steps**
1. **5.1** **Builder wizard** with Quick and Guided modes: species → class → background → abilities (methods allowed by the DM; rolled stats are rolled on the host and logged) → equipment → details → appearance → review. The DM can require approval before play.
2. **5.2** **Sheet** tabs: *Main* (abilities, saves, skills, HP, AC, initiative, speed, conditions) · *Actions* · *Spells* · *Inventory* · *Features* · *Bio* · *Notes*. Plus a compact, always-visible **in-play HUD**.
3. **5.3** **Everything is a button**: click Stealth → roll (or declare, Phase 6). Hover → breakdown.
4. **5.4** HP tools: damage/heal/temp-HP input with automatic resistances, death saves, spending hit dice.
5. **5.5** Resources: spell slots, pact slots, class resources (rage, focus, sorcery points, channel divinity, superiority dice, bardic inspiration…) plus **custom counters**, each with its recharge rule.
6. **5.6** Spellcasting: prepared or known per class, rituals, component costs deducted from inventory, upcasting, and a **concentration tracker** linked to the spell's effects.
7. **5.7** Inventory: equipment slots drive AC and attacks; nested containers; weight and encumbrance; **attunement (3 slots)**; charges; automatic currency change; **party stash**; item cards with art.
8. **5.8** **Level-up wizard** that shows exactly what's new: HP by the DM's rule, ASI or feat, spells, multiclass checks.
9. **5.9** Rest flows: short and long rests, group rests, and the DM can interrupt.
10. **5.10** Bio & roleplay: personality, ideals, bonds, flaws, backstory, allies, appearance; **private notes** (only you, plus the DM if you choose) and **shared party notes**.
11. **5.11** **3D appearance**: pick a model from the library; customize colors (skin, hair, eyes, clothing via shader parameters), body preset and size scale. **Equipped weapons and shields appear on the model** (BoneAttachment3D). A portrait is rendered automatically from the model, or you can upload art.
12. **5.12** Sheet permissions: the DM can view and edit every sheet, lock fields, and require approval for chosen changes (gold, items…). Every change goes in an audit trail.
13. **5.13** Character import/export (Lantern JSON) + a print-friendly sheet view.

**Ships:** character creation, sheets, levelling, rests and 3D looks.
**Done when:** each player in your group builds their actual campaign character with the guided builder, and the DM confirms every number.
**DM customization added:** allowed creation methods, approvals, field locks, custom resources on every sheet.
**Risks:** an overwhelming sheet. *Mitigation:* progressive disclosure (Main shows the essentials and depth is one click away), plus a test with a first-time player.

---

### PHASE 6 — Dice & Declarations: the core loop ⭐ *first real-session milestone*
*Goal: the core of the brief: "explain what you're going to do before you do it, and the DM requires the rolls."*

**Steps**
1. **6.1** **Dice notation**: `NdX`, keep/drop (`4d6kh3`, `dl1`), rerolls (`r1`, `ro<3`), exploding (`!`), min/max, advantage/disadvantage, d100, unusual dice (d3, d7), arithmetic, labels (`2d6[fire] + 1d8[radiant]`).
2. **6.2** **Host-side RNG** from cryptographic random bytes. **Fairness receipt**: the host commits to a hash before the roll and reveals it afterwards, so anyone can check that no roll was changed after the fact.
3. **6.3** **3D physics dice**: the host decides the result; the client simulates a throw and then remaps the die's faces so it physically lands on that result. It looks and feels real, but the outcome was settled first. Dice skins (metal, gem, glowing, bone), personal dice sets, crit and fumble flourishes, sound, and a "Fast dice" toggle.
4. **6.4** **Roll context**: every roll knows its source (skill, save, attack, damage), all its modifiers, every advantage/disadvantage source (derived automatically from conditions), and which prompts apply (Heroic Inspiration, Lucky, Bardic Inspiration, Bless…).
5. **6.5** **THE DECLARATION SYSTEM**
   - The player presses **Declare** (`D`, or right-click a target or spot) and writes, e.g., *"I leap the chasm and grab the rope"*, with optional tags (action type, targets, the skill they think applies, an ability or spell). They can make it **private**, so only the DM sees it.
   - It lands in the DM's **Intent Queue** as a card. The DM answers with one click:
     - ✅ **Just do it**: no roll needed
     - 🎲 **Roll for it**: check, save or attack; skill; DC shown or hidden; advantage/disadvantage; who rolls
     - ⚔ **Contested**: against an NPC's roll, open or hidden
     - ❓ **Clarify**: a quick back-and-forth thread
     - ✋ **Can't**: with a reason
     - ⏸ **Hold**: not yet
   - The player gets a big glowing **ROLL** button with modifiers pre-filled. The result is computed and an **outcome card** (success or failure, and by how much) goes to the DM.
   - The DM resolves with quick buttons: apply damage or a condition, move, reveal, hand over an item, play a sound, or just narrate. The whole exchange becomes one tidy entry in the log.
   - **Let it ride**: retrying the same thing reuses the earlier result unless the situation changes.
   - Optional **exploration spotlight**: out of combat, declarations queue fairly so quieter players don't get drowned out.
6. **6.6** **DM-initiated rolls**: ask one, several or all players; **group checks**; **secret rolls** (the DM rolls a player's Perception behind the screen with their modifier, and the player never knows); a passive-scores panel; reusable roll-request presets.
7. **6.7** **Reaction prompts**: interrupt windows with a timer (Shield, Counterspell, opportunity attacks, Uncanny Dodge…). Each player chooses *always ask / never ask / use automatically*.
8. **6.8** **Roll log**: filterable, searchable, exportable, with per-session stats.
9. **6.9** **DM transparency setting**: DM overrides ("fudges") can be shown to the table, logged privately, or disabled. The table decides.

**Ships:** the full Declare → Rule → Roll → Resolve loop, 3D dice and the roll log. **Together with Phases 1–5, your group can now run a real theater-of-the-mind session in the app.** That's the first real-world test: play a session, gather feedback, adjust.
**Done when:** a complete non-combat scene runs entirely on declarations and roll requests, and nobody types a number by hand.
**DM customization added:** roll presets, shown or hidden DCs, transparency policy, intent visibility, timers.
**Risks:** making the DM click too much. *Mitigation:* a keyboard shortcut for every response, presets, and "auto-approve trivial declarations".

---

### PHASE 7 — The World: 3D tabletop, maps, vision, the HD look
*Goal: the 2D + 3D + HD combination, with scenes that look beautiful, build quickly and run fast.*

**Steps**
1. **7.1** **Scene model**: a map = ground layers + terrain + props + walls/doors + lights + regions + tokens + notes. Many maps per campaign, and **the party can be split** across maps.
2. **7.2** Three ways to build a map:
   - **2D battlemap**: drop in any image, align the grid (drag across two grid lines and the cell size is detected), set the scale.
   - **3D tile builder**: GridMap kits (dungeon, cave, forest, town, interior…), auto-joining walls, floors, stairs, **multiple elevation levels**; brush, fill, rectangle and line tools; undo.
   - **Hybrid** (the signature look): a painted 2D ground + 3D walls and props + 2D billboard foliage and decals, all under HD post-processing.
3. **7.3** Grid: square / hex / gridless, diagonal rule, snapping, scale per map.
4. **7.4** Walls & doors as gameplay data: they block movement, sight and light independently. Windows, one-way walls, **secret doors** (revealed per player when found), locked doors (players request to open them).
5. **7.5** **Vision & fog of war**: the host computes gameplay visibility as 2D visibility polygons from wall segments (exact and deterministic), separately from rendered lighting (good-looking Godot lights). Each player receives **only what their tokens can see**; explored areas stay dimmed. Supports darkvision, blindsight, tremorsense, truesight, light sources with bright/dim radii, and magical darkness.
6. **7.6** **Tokens**: 3D characters on bases with a player-colored ring, size footprints, condition icons and auras, HP bars shown by permission, nameplates, height lines for flyers, mounts.
7. **7.7** **Animation system**: every humanoid model is retargeted to Godot's humanoid skeleton profile, so **one shared animation library** drives them all (idle variants, walk, run, melee, ranged, cast, hit, dodge, death, emotes). Actions trigger animations automatically. Non-humanoid monsters get their own sets, with a static "miniature" mode as the fallback.
8. **7.8** **Movement**: drag with a path preview, distance counter, difficult-terrain cost, movement remaining, waypoints, and an optional **DM-approves-moves** mode.
9. **7.9** **Measuring & templates**: a ruler and AoE templates (sphere/emanation, cone, cube, cylinder, line) in true 3D. Affected tokens light up and a target list is built automatically.
10. **7.10** **Camera**: orbit, pan, zoom, a top-down tactical toggle, follow-my-token, **DM "Look here"** (moves everyone's camera, and players can opt out in settings), photo mode.
11. **7.11** Pings (Alt+click), drawings (temporary or permanent, per DM rule), markers, sticky notes.
12. **7.12** Environment: time of day, weather (rain, snow, fog, wind), ambient particles (dust motes, embers, fireflies), water, swaying foliage.
13. **7.13** **The HD diorama stack**: per-scene environment presets with AgX/ACES tonemapping, glow and bloom, SSAO/SSIL, volumetric fog, optional SDFGI, **tilt-shift depth of field** for the miniature look, and color grading. Style presets: *Storybook · Grimdark · Diorama · Classic Tabletop · Painterly*. The board sits on a 3D table with a wooden edge. **All settings, tiers, presets and regional lighting identities are specified in [ART_DIRECTION.md](ART_DIRECTION.md)** (from the Godot Graphics Field Manual).
14. **7.14** **Performance tiers**: Low/Medium/High/Ultra, auto-detected; LODs, MultiMesh foliage, occlusion culling, optional baked lighting for static maps.

**Ships:** map building and exploration with fog, vision, light and animated 3D characters.
**Done when:** the DM builds a 3-room dungeon in 10 minutes, players explore it with correct fog and vision, and it runs at 60 fps on a mid-range GPU and 30+ on a low-end laptop.
**DM customization added:** tile kits, environment presets, style presets, fog, vision and camera rules.
**Risks:** the amount of 3D art. *Mitigation:* hybrid mode makes any 2D battlemap usable on day one, and the 3D kits can grow over time.

---

### PHASE 8 — The Battle: combat & encounters
*Goal: tactical 5e combat that runs itself as much as the DM wants, and can be undone at any step.*

**Steps**
1. **8.1** **Encounter builder**: pick monsters, see the difficulty live (2014 and 2024 math), place them, save as a prepared encounter; "drop on map" starts it.
2. **8.2** **Initiative**: roll for everyone (monsters grouped or individually), drag to reorder, ties, surprise per ruleset, delay/ready, add or remove mid-fight, lair actions at 20.
3. **8.3** **Turn engine**: start- and end-of-turn triggers (regeneration, ongoing damage, saves to end effects), an optional turn timer, a *"Your turn!"* alert with sound, action-economy pips.
4. **8.4** **Attack flow**: choose the attack → targets → roll vs AC (which can stay hidden from players) → crit/miss → damage by type → resistances → apply (confirmation depends on the automation level) → concentration prompt.
5. **8.5** **Spells in combat**: one save for many targets, half damage on a success, AoE templates, upcasting, conditions with tracked durations, concentration tied to its effects (break it and they end).
6. **8.6** **Monsters**: a stat-block panel, a multiattack button, recharge, legendary actions and resistances, lair actions, regional effects, spellcasting monsters, swarms, minions.
7. **8.7** **Death & dying**: death saves, stabilizing, instant death, revival.
8. **8.8** **DM combat tools**: multi-select + mass damage, "damage everything in this template", HP descriptors for players ("Bloodied"), cover worked out automatically (overridable), automatic opportunity-attack detection, grapple/shove per ruleset, forced movement, optional flanking, mounted and underwater rules.
9. **8.9** **Combat log + rewind**: undo any action, in order. This is where event sourcing pays for itself.
10. **8.10** **After the fight**: XP (or milestone), loot to the party stash, a summary card (*"Fight at the Bridge: 4 rounds, 2 crits, MVP…"*).
11. **8.11** ◆ **Tactics assistant** (DM only): suggests sensible monster moves and never acts unless the DM hands it control.

**Ships:** complete combat.
**Done when:** a 4-vs-6 fight against a spellcasting boss (legendary actions, lair actions, AoE, concentration, a downed PC) runs entirely in the app, and the DM can undo any single action.
**DM customization added:** automation per combat step, HP visibility, turn timer, crit rules, optional combat rules.
**Risks:** slow turns from too many confirmations. *Mitigation:* per-step automation, keyboard flow, and timing every action during playtests.

---

### PHASE 9 — The Storyteller: DM command center, world tools, campaign layer
*Goal: the DM never needs another app (apart from Discord for voice).*

**Steps**
1. **9.1** **Prep mode vs Live mode**: in Prep, players see a "The DM is preparing…" lobby while the DM builds freely. **Pause the table** with one hotkey.
2. **9.2** **DM command center**: dockable panels (intent queue, initiative, party vitals, notes, NPCs, soundboard, roll log, quick rules). Layouts can be saved, with **second-monitor support** (panels pop out as separate windows).
3. **9.3** **Lore codex / campaign wiki**: pages for people, places, factions, items and history, with links and images, and **per-section reveal** ("players know the name and appearance; the rest is secret"). The players' codex fills itself in as the DM reveals things.
4. **9.4** **NPC manager**: stat block, portrait or 3D model, voice notes, **"known as" vs true name**, attitude toward each PC, one-click spawn as a token.
5. **9.5** **Handouts**: images, styled letters (parchment, wax seal), maps, items. Reveal them to everyone or chosen players, who keep them in a gallery. Language-aware: only characters who read that language see the text.
6. **9.6** **Quests & objectives** (shared, personal or secret) and **factions & reputation** (see the campaign layer, §6).
7. **9.7** **Calendar & world clock**: custom calendars, moons, holidays, scheduled events, durations in world time, travel time.
8. **9.8** **Exploration & travel**: overland map with a party marker, travel pace, navigation, foraging, weather generator, random-encounter checks each watch.
9. **9.9** **Random tables engine**: any dice, weighted, nested, rolled secretly or openly; generators for names, taverns, loot, trinkets and rumors.
10. **9.10** **Economy**: shops and merchants (inventories, regional prices, haggling), buy/sell requests the DM approves, downtime activities, crafting.
11. **9.11** **Audio director**: playlists per scene, layered ambience with crossfades, soundboard hotkeys, an automatic switch to combat music, a personal mix for each player. Audio streams from the DM and is cached.
12. **9.12** **Cinematics**: scene-intro camera flyovers with chapter title cards, letterbox bars, narration text, NPC "focus" shots with name cards, dramatic screen effects (reduced-motion safe).
13. **9.13** **Session lifecycle**: a "Previously on…" intro (generated from the journal and edited by the DM), attendance, break timer, an **end-of-session recap** the DM edits and copies as text to paste into Discord, XP, Stars & Wishes feedback.
14. **9.14** **Safety tools**: Session Zero wizard, Lines & Veils, **anonymous X-Card** (the DM is notified without names), Open Door.
15. **9.15** **Customization center**: every rule toggle in one searchable panel; **custom stats and tracks added to every sheet or to the party** (influence, renown, corruption…); custom conditions, resources, roll types and sheet sections; campaign branding (title, colors, fonts, logo, loading screens).
16. **9.16** **Triggers & automations**, safe and data-only: *"When a token enters this region → play a sound, reveal the door, show a handout, ask for Perception DC 15."* They run on the host in a constrained rule language, so a shared campaign can never run arbitrary code.
17. **9.17** **The Campaign Pack**: the DM's world (custom species, items, gods, calendar, maps, NPCs, lore, tracks) in one DM-owned pack, with optional **password encryption on disk**. Includes the DM-side document importer (§6, C13).
18. **9.18** **Tracks engine + dashboards**: influence ratings, progress clocks, settlement standing and any future track (§6), plus the influence dashboard and the faction relationship web.
19. **9.19** **Contest events**: multi-contest events with teams, scoreboards, sponsors and wagers; results can feed Tracks.

**Ships:** the full DM toolkit and the campaign layer.
**Done when:** the DM runs a whole session, from prep to recap, with only Lantern and Discord voice.
**DM customization added:** nearly everything; this is the customization phase.
**Risks:** feature sprawl. *Mitigation:* the campaign layer (§6) sets the priority order within this phase.

---

### PHASE 10 — The Shine: effects, styles, accessibility, performance, release
*Goal: from "works great" to "truly incredible", then v1.0.*

**Steps**
1. **10.1** **Data-driven VFX library**: damage type (fire, cold, lightning, thunder, acid, poison, necrotic, radiant, force, psychic…) × shape (bolt, projectile, cone, burst, line, aura, touch), plus healing, buffs, debuffs, condition auras, crits, level-ups and deaths. A homebrew spell just picks an effect and a color.
2. **10.2** Combat feel: hit-stop, impact flashes, camera shake (off under reduced motion), death dissolves, spawn effects, footstep dust.
3. **10.3** **Style system**: UI themes (Parchment, Obsidian, Elven, Infernal, Minimal), dice skins, table skins, cursor sets, fonts. The DM sets the campaign style; players can override it for themselves.
4. **10.4** **UX polish**: a 2-minute player tour, a 10-minute DM tour, a **command palette** (`Ctrl+K` searches any action, spell, item, rule or setting), rebindable shortcuts, radial menus on tokens, empty screens that teach.
5. **10.5** **Accessibility**: UI scale 75–200 %, colorblind-safe palettes with patterns, a dyslexia-friendly font option, high contrast, reduced motion, captions for audio cues, full keyboard navigation, screen-reader labels (Godot has supported screen readers since 4.5), an audio cue for your turn.
6. **10.6** **Performance pass**: frame, memory and bandwidth budgets; a stress map (60 tokens, 8 players); a low-spec preset; compressed textures; mesh LODs.
7. **10.7** **Reliability pass**: an 8-hour soak test, chaos testing (random disconnects and crashes), compatibility tests for every save version.
8. **10.8** **Packaging**: **Lantern's own Windows installer** (Inno Setup, built offline from the Godot export; macOS/Linux builds if anyone needs them). It installs per-user, adds Start-menu and desktop shortcuts, adds the Windows Firewall rule for hosting (one admin prompt), keeps campaigns and settings on uninstall unless asked, and upgrades in place. No update server: the version handshake (3.5) tells players when the DM has a newer installer. A local crash-report bundle ("Copy for the DM"). Until the installer is code-signed, Windows SmartScreen asks once ("More info → Run anyway"); the Player guide shows that screen.
9. **10.9** **Guides**: Player guide, DM guide, Homebrew guide, Troubleshooting.
10. **10.10** ✧ **Stretch**: a phone/tablet companion (sheet + dice) that joins the DM's PC the same direct way, a streamer/spectator overlay, Hall of Fame stats, dice jail.
11. **10.11** **Release gate**: three consecutive real sessions with your group, no blocking bugs, no lost data → **v1.0**.

**Ships:** v1.0.
**Done when:** the release gate passes.

---

## 6. Campaign layer: our table's customizations

> Built from the DM's documents **without spoilers**. It records mechanics, structure and counts only. The world itself lives in the DM's Campaign Pack (9.17), never in this repo.

**Source:** the DM's regional reference documents and session recaps, read by an isolated helper that sent back mechanics, structure and counts only. No names, plot or secrets appear here.

**Ruleset:** the documents read as **2014 rules** (a "Race" field, alignments, CR-based creatures, no 2024 terms). The campaign therefore defaults to the 2014 ruleset, pending the DM's confirmation (see the brief).

**Scale targets** (these size the codex, search and performance budgets): about 190 named NPCs · about 100 factions · about 150 locations · 5 nations · about 20 homebrew creatures · about 10 homebrew artifacts · about 150 DM-secret fields. The codex must stay instant with 1,000+ entries.

### One engine underneath: Tracks
The campaign's custom systems are all variations of one idea, so they get one engine instead of several:

> **Track** = a named value attached to something (a faction, a settlement, a party, a character), with a range, optional named tiers, a visibility rule, alerts, and a full change history ("who changed it, when, by how much, and why").

| Campaign system | As a Track |
|---|---|
| **Faction influence** | 0–100 per faction, grouped by region and type (noble houses / criminal groups / others), with tier bands and labels (*Supreme · Very High · High · Moderate · Low · Minor*) the DM can edit |
| **Progress clocks** | 0–6 segments; the DM ticks them up or down; an alert fires when one fills |
| **Settlement standing** | per party per settlement, with named states (e.g. *Welcome … Banned*) the DM defines |
| **Stance toward a ruling power** | a 3-state scale per group |
| Future needs (renown, honor, corruption…) | any new Track, with no code changes |

Tracks are **DM-only by default** and can be revealed as exact numbers, as labels only ("Very High"), or as a vague bar. That way the DM decides how much the table knows.

### Campaign features, ranked
| # | Feature | What it does | Phase |
|---|---|---|---|
| C1 | **Layered reveals** | Visibility per *field*, per *entry* and per *relationship link*: DM / one player / one party / everyone | 3.7, 9.3 |
| C2 | **Codex templates that match the DM's documents** | NPC profile · Faction (colors, sigil, motto, allies and rivals) · Settlement (population, notable sites) · Creature (rarity class, suggested CR, abilities) · Artifact · Reference tables (laws, courts, rank ladders) | 9.3 |
| C3 | **Influence dashboard** | Ranked bar charts per region and type, tier bands, change history, "what changed since last session" | 9.18 |
| C4 | **Faction relationship web** | An interactive graph of ally / rival / cooperation links across regions; each link revealed separately | 9.18 |
| C5 | **Progress clocks** | 6-segment clocks on the DM screen, with an alert at 6/6 | 9.18 |
| C6 | **More than one party per world** | Separate rosters and separate knowledge (the codex reveals per party), simultaneous scenes, roster changes. This also covers split parties and guest players | 3.6, 7.1, 9.3 |
| C7 | **Redacted session journal** | The DM drafts; publishes a player-safe version; planned and played events kept separate; a "cliffhanger bookmark" when a session ends mid-scene | 9.13 |
| C8 | **Map scales** | Regional overworld · city districts with below-street levels · settlements · dungeons · wilderness (forest, tall grass, marsh, caves, ruins, standing stones) · water travel; night lighting, stealth, fire as a hazard | 7, 9.8 |
| C9 | **Homebrew bestiary** | Creatures arrive as flavor + ability lists, so the stat-block builder + CR calculator turn them into playable stat blocks; rarity class is a field | 9 (stat-block builder) |
| C10 | **Contest events** | Events with teams, scoreboards, sponsors and wagers | 9.19 |
| C11 | **Per-player secret notes** | DM notes tied to one character, never sent to anyone else | 3.7, 9.3 |
| C12 | **Heraldry** | Each faction's colors and sigil drive banners, token rings and codex headers | 10.3 |
| C13 | **DM document importer** (DM-side) | Brings the DM's Word documents into the codex (text + tables; chart images kept as images, with values entered by the DM). It runs on the DM's machine, so the content never passes through the build | 9.17 |

Still open: questions only the DM can answer are in [DM_REQUIREMENTS_BRIEF.md](DM_REQUIREMENTS_BRIEF.md). They're worded so the answers contain rules, not story.

---

## 7. Spoiler-safe development protocol

You're building the tool **and** playing in the campaign. These rules keep both possible:

1. **The repo holds zero campaign content.** The DM's world lives in their campaign folder or Campaign Pack (9.17), optionally password-encrypted.
2. **Mechanics, not story.** To build a campaign feature, Claude needs its *shape* ("each region has a numeric influence track with tiers"), never its *content* (who, what, why).
3. **DM documents are read only by an isolated helper** that sends back mechanics only. Plot never enters the main conversation, this plan, file names or commit messages.
4. **Test data is fake.** Campaign features are built and tested with placeholders ("Testville", "Sample Faction"). The DM loads the real data through the app.
5. **The best route for world content:** the DM enters it with Lantern's editors (Phase 9) or imports it in their own Claude session. You build the tool; they fill it.
6. If a design call ever depends on story detail, Claude asks the DM through you in neutral terms ("Can influence ever drop below zero?") and never quotes the documents.

## 8. Quality gates (every phase)

- **Unit tests** for all `core/` logic (headless GUT); **golden tests** for rules math; **fixture tests** for every save version.
- **Integration tests**: scripted multi-client sessions over loopback (DM + 3 bot players) running full flows: join → declare → roll → combat → recap.
- **Visual checks**: Playtest Kit screenshot tours of every new screen.
- **UX check**: the Golden UX rules (§2) as a checklist, plus a "first-time user" run by someone who hasn't seen the feature.
- **Phase review**: exit criteria demonstrated, a short changelog, and the status table at the top of this file updated.

## 9. Asset pipeline

- **Characters**: GLB/FBX → Godot import with humanoid retargeting → the shared animation library. The party's four player-character models are already in: see [party_roster.json](../assets/characters/party_roster.json). All four use the exact Mixamo skeleton, so every clip plays on them as-is. Your other model folders (e.g. *JoeScape Models + Animations*) are next in line.
- **Animations**: **462 unique Mixamo clips are catalogued** in [ANIMATION_LIBRARY.md](ANIMATION_LIBRARY.md) / [animation_library.json](../assets/animations/animation_library.json). Each clip has a stance **set**, an engine **slot**, its exact length, its loop flag, a priority, where it's useful in Lantern and the D&D moments that trigger it, plus a **game-moment → animation map** for the Phase 7.7 animation director. Rebuild it with `tools/build_animation_library.py` whenever you add more packs.
- **Tile kits**: modular pieces on a 5 ft grid with consistent pivots, exported as MeshLibraries for GridMap.
- **2D maps**: any PNG/JPG/WebP battlemap; the grid tool aligns it.
- **Audio**: OGG music and ambience loops, WAV sound effects, loudness normalized on import.
- **Optional AI-assisted helpers already connected in this setup**: Blender (model cleanup, prop generation), image generation (portraits, handout art), voice design (NPC voice lines), music generation (ambience). All DM-approved, and never with campaign details in prompts written where players can see them.

## 10. Open questions for the group (defaults in brackets)

1. 2014 or 2024 rules, or a mix? *[2014: the DM's documents read that way; to be confirmed]*
2. Maximum party size? *[up to 8 players supported]*
3. Does anyone play on a Mac or a low-end laptop? *[Windows first; Low graphics preset]*
4. Can the DM's internet connection host? *[Decided 2026-12-05: no outside servers, the DM's PC hosts (ADR 0007). Still to check, once Phase 3 starts: does the DM's router allow UPnP, and does their ISP give a public address (not carrier-grade NAT)? Lantern's connection doctor answers both in one click.]*
5. How much automation should the DM get by default? *[Assist everywhere]*
6. Which style should be the campaign default? *[Diorama scenes + Parchment UI]*
