# Lantern: Plan of Action (Phases 1–10)
*Written 2026-12-05, 10 pm, for review before work starts. Nothing below has begun yet.*

**Target:** a working prototype your group can play by **Saturday 3 pm**, then the same plan keeps going until v1.0.

**The bar:**
- An experienced DM opens Lantern and says *"this has everything, and it all works."*
- Players feel the same.
- It's stable first, fast second, and gorgeous in a stylized, themed, painted-miniature way throughout.

**How it's measured:** the two guides you gave me are checklists here.
- **Game-dev vocabulary.** Every term is audited as Have / Partial / Missing / N/A in [GAME_FEEL_AUDIT.md](GAME_FEEL_AUDIT.md), and re-audited after every phase.
- **Art direction** (from the Godot Graphics Field Manual). It sets the renderer stack, the quality tiers, the style presets and the regional lighting identities.

---

## 0. Where things stand right now

| | Status |
|---|---|
| Phase 0, pre-production | ✅ Done: plan, art direction, party models, 462-clip animation library, look test |
| Phase 1, Bedrock | ◐ Finishing in its own session. **Checked tonight:** it writes into this same game folder (no stray copies); **106 tests pass**; the app starts in under half a second with no errors. Nothing is committed yet; that happens when it reports done. |
| World data | The Iknoxia map has been traced: 9 regions, 17 public places, terrain heights, sea, rivers, biomes, and a clean 6144×4096 painted ground texture (labels removed). The DM's hidden places (156) sit in the git-ignored `campaign/` folder. |
| Blender + Meshy | Connected (the portable Blender 4.5 in `Documents\Codex\Tools\BlenderMCP`; Meshy on). |
| Installer tool | Inno Setup 6 is installed, so the Phase 10 installer needs no downloads. |
| Helpers | Six were started and then **paused** at your request. They had written nothing. They resume in place when you say go. |

---

## 1. How every phase runs (the gate)

Each phase ends with the same audit before anything is saved:

1. **Tests**:
   - all unit and integration tests pass headless, with zero engine errors and zero untyped-code warnings;
   - rules math has golden tests;
   - every save version has a fixture test.
2. **Visual tour**: screenshots of every new screen and scene, checked by eye for layout, theme, readability at 1366×768 and 4K, and anything **floating, clipping, z-fighting, stretched or flickering**.
3. **Systems audit**: each new feature exercised end to end over loopback by a scripted DM and three bot players. Undo works on it, it survives a save/reload, and nothing hidden leaks to a player.
4. **Performance**: frame times (median, p99, 1% lows), draw calls and memory, compared with the previous phase.
5. **Game-feel audit**: GAME_FEEL_AUDIT.md updated for the terms the phase touched.
6. **Backups, twice**:
   - commit, merge to `main` and push to GitHub (public: no story content, no Mixamo files, noreply author);
   - push to a **local backup on this PC** (`Documents\Lantern Backups\`): a full git mirror, plus a zip of the private `campaign/` folder, which never goes to GitHub.

   The local copy matters: the project lives in a folder this app session created, and deleting the session would delete it.
7. MASTER_PLAN status table updated, and a short changelog.

**Stability rules that apply everywhere:**
- Host-authoritative state.
- Deterministic reducers.
- Write-ahead journal: nothing is shown before it's on disk.
- Every effect behind a toggle; presentation never changes the outcome.
- Plain-English errors.
- Typed code everywhere.
- Floating-origin coordinates for the big world.
- Work spread across threads in small time slices, so loading never stutters.

---

## 2. The phases

Each phase lists its **focus**, the **deep systems** that should impress a veteran DM, the **look & feel** (terms from your two docs), and the **3 pm cut**: what's working by Saturday afternoon. Everything not in the cut continues right after, in the same order.

### Phase 1: Bedrock (finishing now)
- **Focus:** the skeleton every feature hangs on: Command → Event → Reducer, undo/redo, loopback networking, settings, logging, theme, main menu.
- **Remaining:** the session's own wrap-up. Then I audit it, commit, merge and back it up.

### Phase 2: The Vault ⭐ *(your top priority: saves that never lose anything)*
- **Focus:** data loss made structurally impossible.
- **Deep systems:**
  - Write-ahead journal with a SHA-256 hash chain, which pinpoints corruption to the exact line.
  - zstd snapshots.
  - Crash recovery ("Recovered your session: 0 actions lost").
  - Rolling backups plus an optional OneDrive/Drive mirror folder.
  - Chained save migrations, so old saves load forever.
  - **Time Machine:** a timeline you scrub, where restoring makes a branch and never deletes history.
  - Named checkpoints.
  - `.lantern` campaign bundles, safe against malicious files.
  - Players keep their own character copies, reconciled on join.
  - Torture tests: thousands of simulated mid-write crashes, random corruption, and a 200,000-event campaign loading in under 2 s.
- **Look & feel:** campaign cards with last-played and backup badges, a skeleton screen while loading, optimistic UI, an undo toast on delete.
- **3 pm cut:**
  - journal, snapshots, recovery, backups, checkpoints;
  - the Campaigns screen;
  - a basic Time Machine;
  - export/import.

### Phase 3: The Table
- **Focus:** the DM clicks Host on their own PC; friends paste the invite code and they're in. No outside servers.
- **Deep systems:**
  - Encrypted ENet over UDP.
  - UPnP port opening on the DM's router, with a plain-English port-forwarding guide when the router refuses.
  - Carrier-grade NAT detection.
  - The invite code with a typo-catching check digit, which also accepts a pasted whole message.
  - Version handshake with automatic content and asset download.
  - Roles (DM, co-DM, player, spectator) with an editable permission matrix.
  - **The spoiler firewall:** players only ever receive what their character knows, proven by a leak test that searches every byte sent.
  - Reconnect with resume.
  - Chat: in-character, out-of-character, whisper, DM broadcast, `/r 1d20+5`, and speech bubbles over tokens.
  - Presence: ready, AFK, raised hand, typing, connection quality.
  - A connection doctor.
  - A test bench: 200 ms lag, 5 % packet loss, 8 clients.
- **Look & feel:** social presence everywhere (avatars, player colours, typing dots), a big friendly join box, and instant feedback on every paste.
- **3 pm cut:**
  - host and join over the internet with UPnP, plus the manual fallback guide;
  - lobby, chat with rolls, presence;
  - roles;
  - visibility filtering for hidden tokens and DM notes;
  - reconnect.

### Phase 4: The Rules
- **Focus:** all of 5e as data. The engine computes everything and explains every number. The campaign reads as **2014 rules**, so that's the default, with per-rule toggles for 2024.
- **Deep systems:**
  - A safe formula engine (`1d8 + @str.mod + @prof`).
  - The effect & modifier pipeline: every stat has a hover breakdown ("AC 17 = 10 + 3 Dex + 2 shield + 2 Defense").
  - All 15 conditions with their mechanics.
  - Action economy and limited uses with recharges.
  - Automation levels per category (Off / Assist / Auto), plus DM fiat with a logged reason.
  - A compendium with rich filters.
  - A homebrew editor with live preview for every content type.
  - Golden tests for the classic math.
- **Content:** the SRD 5.1 pack (CC-BY, credited in-app):
  - every weapon and armour, gear, the 12 classes, races, conditions;
  - spells (cantrips to 3rd first, then the rest);
  - 60+ monsters with full stat blocks.
- **3 pm cut:** the rules engine, SRD core data, and the compendium. The homebrew editor follows.

### Phase 5: The Heroes
- **Focus:** each player builds their real character in under 15 minutes, and the sheet is the best thing on their screen.
- **Deep systems:**
  - Guided and Quick builder.
  - A full sheet where **everything is a button**: click Stealth to roll, hover for the breakdown.
  - HP tools with resistances.
  - Death saves.
  - Hit dice.
  - Spell slots, pact slots and class resources, plus custom counters.
  - Concentration tracking.
  - Inventory with attunement, containers, encumbrance and a party stash.
  - A level-up wizard.
  - Rests.
  - Bio and private notes.
  - DM approvals and field locks with an audit trail.
  - **3D appearance:** your four party models (Avander, Itachi, Fahlawn'mi Greythorn, Brisky at 3 ft) with colour customisation, and equipped weapons shown on the model.
- **3 pm cut:**
  - the four party characters playable on full sheets: abilities, skills, saves, HP, AC, attacks, spells, inventory and notes;
  - the builder for new characters;
  - 3D models linked.

### Phase 6: Dice & Declarations ⭐ *(first real-session milestone)*
- **Focus:** the core of your brief: *say what you're going to do, the DM decides what it takes, the dice settle it.*
- **Deep systems:**
  - Full dice notation: keep/drop, rerolls, exploding dice, labels.
  - Host-side crypto RNG with **fairness receipts** anyone can verify.
  - **3D physics dice** that land on the host's result. Crit and fumble flourishes.
  - **Deep dice customization** (added at your request; cosmetic only, it never changes a result):
    - materials: resin, gem, metal, wood, bone, stone, glass, obsidian, arcane glow;
    - patterns: marble, galaxy, glitter, inclusions, wood grain, two-tone;
    - colours and number ink, finish sliders, number fonts and styles, edge rounding and size;
    - roll trails, landing effects, crit/fumble effects, and the clatter sound per material;
    - per-die overrides, so you can have a special d20;
    - a **Dice Workshop** with a live 3D preview, presets, Randomize and saved sets;
    - share codes to swap sets with friends;
    - everyone sees each player's own dice;
    - a DM rule to force uniform dice.
  - The **Declaration system:**
    1. A player declares.
    2. The DM's Intent Queue answers with one click: Just do it / Roll for it / Contested / Clarify / Can't / Hold.
    3. A glowing ROLL button appears, pre-filled.
    4. The outcome card resolves it.
  - DM-requested, group and secret rolls.
  - Reaction prompts with timers.
  - A roll log with stats.
  - A transparency policy for DM fudges.
- **Look & feel:** hitstop on the die landing, layered feedback (sound + light + text), readable telegraphing of what's being asked.
- **3 pm cut:**
  - the whole Declare → Rule → Roll → Resolve loop;
  - 3D dice;
  - roll requests and secret rolls;
  - the roll log.

### Phase 7: The World
- **Focus:** the tabletop, with beautiful scenes that build quickly and run fast.
- **Deep systems:**
  - Maps: drop in any battlemap image and align its grid; the 3D tile builder follows.
  - Square, hex and gridless grids.
  - Walls and doors that block sight and movement separately (secret doors, locked doors).
  - **Fog of war and vision computed on the host**: darkvision, light radii, magical darkness. Each player receives only what their tokens see.
  - **Tokens:** the 3D animated minis on bases with player-colour rings, condition icons, HP bars by permission, flyers' height lines.
  - Character positioning: drag with a path preview and distance, difficult terrain, and an optional DM-approves-moves mode.
  - Ruler and AoE templates that light up affected tokens.
  - Camera: orbit, top-down tactical, follow-my-token, and the **DM's "Look here"**.
  - Pings, drawings, sticky notes.
  - Time of day, weather, ambient particles.
  - **The Iknoxia world:** the overland map in 3D at full scale, explained under Streams below.
- **Look & feel** (art direction):
  - AgX tonemapping, SSAO, SSIL, glow, volumetric fog, colour grade with violet/navy shadows;
  - tilt-shift depth of field for the miniature look;
  - style presets: Diorama, Storybook, Grimdark, Classic Tabletop, Painterly;
  - regional lighting identities;
  - the outline only on the selected token;
  - contact shadows.
- **Performance:** Low/Medium/High/Ultra tiers with auto-detection, MultiMesh instancing, LODs, culling, streaming.
- **3 pm cut:**
  - battlemap import with grid;
  - 3D tokens with drag-to-move, distance and snapping;
  - walls with basic fog/vision;
  - ruler and templates;
  - camera modes, pings;
  - the HD look;
  - the overland world map.

### Phase 8: The Battle
- **Focus:** tactical combat that runs itself as much as the DM wants, and undoes any step.
- **Deep systems:**
  - An encounter builder with live difficulty (2014 and 2024 math).
  - Initiative: grouped monsters, delay/ready, lair actions.
  - A turn engine with start/end triggers and action-economy pips.
  - The attack flow: target → roll vs AC (hidden if wanted) → crit → damage types → resistances → concentration prompt.
  - Spells: one save for many targets, AoE templates, durations.
  - Monster panels: multiattack, recharge, legendary actions and resistances.
  - Death and dying.
  - DM tools: multi-select mass damage, automatic cover, opportunity-attack detection, grapple/shove.
  - The **combat log with rewind of any action**.
  - An after-fight summary.
  - A DM-only tactics assistant.
- **Look & feel:** hit-stop, impact flashes, camera shake (off under reduced motion), a "Your turn!" alert, death dissolves.
- **3 pm cut:**
  - initiative tracker and turn engine;
  - attacks and damage with resistances;
  - conditions with durations;
  - monster stat panels;
  - death saves;
  - combat undo.

### Phase 9: The Storyteller
- **Focus:** the DM never needs another app (Discord for voice aside).
- **Deep systems:**
  - Prep vs Live mode, and pausing the table.
  - The **DM command center:** dockable panels, saved layouts, second-monitor pop-outs.
  - The **lore codex** with per-section reveals, so the players' codex fills in as the DM reveals things.
  - The NPC manager ("known as" vs true name, attitudes).
  - Handouts: parchment letters, language-aware.
  - Quests.
  - Factions and the **Tracks engine:** influence ratings, progress clocks and settlement standing, all things your DM's documents use.
  - Calendar and world clock.
  - **Overland travel** on the Iknoxia map with pace, weather and encounter checks.
  - Random tables.
  - Shops and economy.
  - The **audio director** (soundboard, combat music switch).
  - Cinematic scene intros.
  - "Previously on…" and an end-of-session recap to paste into Discord.
  - Safety tools (X-card).
  - The campaign pack with optional password encryption.
- **3 pm cut:**
  - command center with intent queue, initiative, party vitals, notes and soundboard;
  - codex with reveals;
  - NPCs;
  - handouts;
  - Tracks (influence and clocks);
  - travel on the world map;
  - the recap.

### Phase 10: The Shine
- **Focus:** from "works great" to "truly incredible", then v1.0.
- **Deep systems:**
  - A data-driven **VFX library** covering every damage type and shape. A homebrew spell just picks an effect and a colour.
  - UI themes: Parchment, Obsidian, Elven, Infernal, Minimal.
  - Dice and table skins.
  - Guided tours: 2 minutes for players, 10 for the DM.
  - A **Ctrl+K command palette**.
  - Radial menus on tokens.
  - **Accessibility:** UI scale 75–200 %, colour-blind palettes, a dyslexia font, reduced motion, captions, full keyboard navigation, screen-reader labels.
  - A performance pass with a stress map (60 tokens, 8 players).
  - A reliability soak test.
  - **Lantern's own installer** (Inno Setup, already on this PC).
  - Player and DM guides.
- **3 pm cut:**
  - VFX for the common spells and attacks;
  - the Parchment theme fully polished;
  - accessibility basics (scale, reduced motion, colour-blind);
  - the installer;
  - a one-page quick-start for players.

---

## 3. Streams that run alongside the phases

| Stream | What it delivers | Notes |
|---|---|---|
| **Iknoxia, the 3D world** | The whole kingdom at real scale (about 1,000 × 675 miles). Terrain from your map, with painted colours far away and stylized grass, rock, snow, lava cracks, crystal glints, autumn leaves and marsh up close. Ocean, rivers, waterfalls. Region-styled trees and props. Every town on the map built in its region's style: Aranthor's walled city and harbour, floating Skybridge, Frostspire Keep, the taverns, the Golden Fields windmill, the Drakonian wall. Villagers, birds, smoke, torches. A 2D atlas viewer with miles and travel-days ruler. | **Only the areas the party is in are loaded.** Everything else is a super-low-detail painted mesh with no AI and nothing loaded. Floating origin, threaded time-sliced loading, LOD skirts, instancing, a debug overlay. Hidden places appear in the DM's view only. |
| **Sound & music** | Original, synthesized in-house, so there's nothing to license or download: SFX for everything (UI, dice clatter, tokens, doors, weapons, every damage type, footsteps, level-up, initiative); quiet layered ambience (meadow, forest, night, wind, rain, town, tavern, cave, sea, swamp, lava, arcane), with storms loud only when the story calls; music for the main menu theme, subtle exploration, town/tavern, dungeon, combat and boss, plus stings. | An adaptive audio director with crossfades and ducking. Loudness normalized so nothing is overbearing. A "Sound Test" screen. |
| **Story monsters** *(hidden from you)* | Every enemy in the DM's story modelled with Meshy in Blender, sized to real height, rigged (bipeds on the Mixamo skeleton, so the Creature, Mutant, Zombie and Brute packs play on them; other creatures get their own rigs and animations), then audited: no holes, no stretching, every clip checked in Blender and in Godot. | Done by an isolated helper. Files go only to `campaign/`, never GitHub. Reports to me are counts only. **Please don't watch that Blender window while it works**: the models are visible there. It clears the scene when done. |
| **Story props** *(hidden)* | Objects and landmarks for the DM's places, built from a public "prop kit" (towers, shrines, camps, statues, portals, wrecks…), so the kit is public and the story stays private. | The same isolated approach. |
| **UI & theme** | One design system (tokens → theme → widgets), Parchment-and-brass by default. Every screen checked at 1366×768 and 4K. | The Golden UX rules: 2-click actions, undo everything, every number explains itself. |

---

## 4. Order of work and honest timing

It's about 17 hours to 3 pm.

- **The order:** Phase 1 lands first. Then the phases are **built in parallel by helpers, each with its own files**, and **integrated, audited and backed up one phase at a time, in order**. The streams run in the background throughout.
- **What will be working at 3 pm:** a session-ready Lantern. The DM hosts, you join with a code, you play your real characters, declare and roll 3D dice, move minis on a map with fog, and run a fight with initiative and undo. The DM has notes, NPCs, handouts, music and ambience. Saves can't be lost.
- **What can't fit by 3 pm:** every "deep systems" item in all nine phases. That is weeks of work even with helpers. Those items continue straight after, phase by phase, under the same gate.
- **If something isn't ready, it's left out, not faked.** If any part slips, the basics are protected first: hosting and joining, characters, dice, moving tokens on a map, HP and initiative.

## 5. Decisions with defaults (say if you want different)

1. **SRD data:** written from rules knowledge and checked by golden tests (default). Or, with your OK, I import the complete open SRD dataset from GitHub. I'd tell you the exact file and size first.
2. **Music:** synthesized originals (default, free). An AI music service is also connected, but it spends your credits, so only if you ask.
3. **Meshy credits:** one generation per monster, with a retry only when the audit fails. I'll report the total used.
4. **Rules edition:** 2014 (the DM's documents read that way), with 2024 toggles available.
