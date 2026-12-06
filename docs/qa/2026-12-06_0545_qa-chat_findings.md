# QA chat findings: 2026-12-06, 05:45 (written by the QA watcher chat, not an hourly scheduled run)

Written to its own file because the hourly scheduled runs also write `docs/qa` reports (QA-033: two watchers); this file continues the numbering after the 04:00 report (QA-037 to QA-039). Story-free: counts only.

## QA-040: Disk space is nearly exhausted by private project copies  **High** · Status: Open (new, tools added, owner decision needed)
- Evidence (05:31 to 05:47): a plain file write failed with `ENOSPC: no space left on device`. Free space on C: swung between 8 GB and 33 GB of 1.86 TB. `%TEMP%\lantern_mirrors` held 43 copies of 1 GB or more, 232 GB in all (largest: 16.6, 14.3, 13.5, 13.0, 12.4 GB), plus 8.5 GB in `%TEMP%\lantern_qa`. Copies that include `assets/hq` are 10 to 16 GB; copies that leave it out are about 2 GB. 15 copies (35.5 GB) were idle for 3 hours or more and used by no process.
- Cause: every chat makes its own copy with its own import cache, and six imports ran at once (five copies and the live project; one took 17 minutes and about 1,540 CPU seconds) while ten headless test processes started.
- Risk: a save that fails or is cut short at 0 bytes free can damage project files for every chat.
- Done so far: QA removed its own regenerable copies (11 GB). Added `tools/qa/mirror_prune.ps1` (dry run by default, lists size, idle hours, in-use; `-Delete` removes only idle, unused copies) and `tools/qa/godot_import.ps1` (at most 2 imports at once on the machine). Nothing of other chats was deleted.
- Done when: each chat uses `godot_import.ps1` for its copy, leaves `assets\hq` and `*_8k*` out of copies, deletes its own copy when finished, and free space stays above 40 GB. Owner or orchestrator decides on `mirror_prune.ps1 -Delete`.

## QA-041: Several oracle runs at once on one copy, none finished  **Medium** · Status: Fixed in the tool, to verify
- Evidence: between 05:09 and 05:24 five `rules_oracle.ps1` runs (four started by other chats through `timeout 1200`) copied into and imported the same private copy and wrote the same output file; none finished in 18 minutes.
- Fix: `tools/qa/rules_oracle.ps1` takes a machine-wide lock (`%TEMP%\lantern_oracle.lock`); a second caller waits up to 15 minutes. README updated.
- Done when: one run finishes with a result file and a second caller is seen to wait.

## QA-042: Four of the five starter hero sheets cannot fight  **Medium** · Status: Open (new)
- Evidence (files, `content/characters/party/*.json` and the sample hero): only the sample hero has ability scores, class, armour and a weapon. The other four sheets hold a name, a ruleset, sometimes a species or class, and details only. The combat dock would show armour class 10 and no attacks for them.
- Owner: character / heroes stream.
- Done when: each starter sheet has abilities, class, armour, a weapon and the starting kit, and the oracle's "heroes" section passes for them.

## QA-043: Story checker: sign-offs and roles can drift  **Low** · Status: Fixed
- The checker now counts props that give light and fires as lights (as the engine does), judges each brief against the map closest in size, reports orphaned sign-offs (0 now; 4 stale ones removed, backup kept), and separates foes from townsfolk by the enemy ring colour and a townsfolk variant, flagging any token whose role is unclear (`TOKEN-ROLE`). Counts unchanged by these fixes: 52 flags, 15 signed off, 37 open.

## Carried from `docs/qa/soak_2026-12-06.md` (the 04:40 run is not a valid clean soak)
- QA-044 (Info): `StateStore.history` keeps one event object per command in memory with no limit; about 9 commands per second in the soak, so objects grow about 570 per minute while bots play.
- QA-045 (Low): one DTLS handshake error per join in the engine log (7 in the run), not counted as errors.
- QA-046 (Info): the debug binary pays `StateStore.strict` on every command (about +90 to 100 ms per command); all host numbers from it say so. A release export run is wanted.
- QA-047 (High, battle, not yet measured): every combat turn resyncs all players (1.2 to 2.4 s freeze, about 6 MB). `soak.ps1 -Combat` will measure host time and bytes per turn.

## Not yet confirmed (not numbered until seen)
- Combat rules oracle: harness fixed at 05:15 (death-save roll source, unconscious also prone, auto-crit within 5 ft, petrified resistance, species ability bonuses). A clean re-run is waiting for the import storm to end; real mismatches go to their streams with the result.
- Parse errors in the dice card scripts and a dice face sheet needing the graphics-ignore meta (from the 04:00 notes): to re-check in the next load-all.
- Cabin audit (phase 11), glitch sweep (phase 12), full-party soak (phase 14), fresh-install rehearsal (phase 15): need the screen and a quiet window; see `docs/qa/handoff/qa.md`.
