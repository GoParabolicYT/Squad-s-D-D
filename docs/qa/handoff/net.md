# Net stream handoff (stress campaign, phase 14 "Multiplayer that never fails")

Updated 2026-12-06 05:00. Owner: net. Mirrors: `$TEMP/lantern_mirrors/net` (campaign, census), `net2` (unit tests).

## 1. Full-party stress campaign (P0, running)

What: a DM, six players, a second window with Sam's identity and a hostile client, each a separate Godot process
over real UDP (ENet + DTLS), each player behind its own bad line (150-300 ms, 2-5 % loss, jitter, Lee capped at
24 KB/s). The run compresses a four-hour session: gather, build, explore, travel, a fight with 6 heroes and 15
monsters, a late join, a save and resume, a duplicate identity, hostile packets, final checks.

Files: `tools/dev/stress/` (`stress_campaign.ps1` launcher, `stress_seat.gd` every role, `udp_proxy.gd` bad lines,
`data/stress.json` all tunables, `command_fuzz.gd` every command with bad values, `resync_census.gd` journal
replay), `tests/unit/test_net_stress.gd` (the same checks in-process, simulated clock).

Run: `powershell -File tools/dev/stress/stress_campaign.ps1 -Keep` from a synced mirror (never the live project).
It prints a pass/fail table and writes `report.json` and `samples.csv` (CPU and memory per process every 2 s) to
`%TEMP%/lantern_stress_<id>`. Each seat prints `STRESS CHECK`, `STRESS DESYNC`, `STRESS SLOW` and one
`STRESS RESULT <who> {json}`. Census: `mirror_test.sh net --scene=res://tools/dev/stress/resync_census.tscn --
--campaign=<campaign folder>` replays a saved campaign through the firewall and plays each player's PC beside it.

Run 1 (585 s, 1231 events): the host spent 36 % of its time in Net._process (worst frame 11.1 s, p99 374 ms).
It sent 33 MB, mostly 1740 full player snapshots of about 180 KB each. The cause was "resync storms" (section 2).
Results: firewall PASS (0 DM-only markers in about 160 MB received), churn PASS (Ash, Kim, duplicate window),
save/resume PASS (everyone back in 23.7 s), memory flat. Desync checks failed for every player because of chat
"vis" (fixed). Lee's and Ren's churn never triggered (bot, fixed). The hostile client was cut short (bot, fixed).

Next exact step: campaign run 2 on a freshly synced `net` mirror, then fill the table below.

## 2. Resync storms (P0 #1)

Census of run 1 (snapshots sent to 6 players): presence.typing.changed 798, interiors.camera.changed 252,
interiors.where.changed 252, session.changed 102, story.* about 300, calendar 84, tracks 108, combat 6.
One player snapshot cost 31.6 ms: generic walk 15.8 ms, JSON 11.7 ms, module projections about 8 ms.

Done (mine): presence events go as events (`PresenceModule.project_event`). Visibility no longer walks the subtrees
a module projects (`_project_around`). Chat snapshots match chat events (no "vis" in a player's copy).
Hidden placeholders of a player's own commands keep their tx.
Ticketed (other streams): resync coalescing in HostSession (at most one snapshot per player per 250 ms);
`InteriorModule.project_event`; `CalendarModule.project_event`.
Don't break: a player must never receive DM-only data. `tests/unit/test_leak*.gd` and the campaign's firewall
check prove it.

## 3. Same picture for everyone (P0 #3)

Done: `Visibility.checksum(state, viewer)` (host) and `Visibility.replica_checksum(state)` (player's PC) hash the
roots in `core/net/data/visibility.json` `checksum_roots` (table, combat, interiors). Tested in test_net_stress.
Next: HostSession sends `"sum"` with every Nth events batch and ClientSession compares it and asks for "sync" on a
mismatch (ticket sent).

## 4. Fix-it doctor (P0 #2), asset throttle (#4), saves (#5), build id (#6)

Not started. Agreed with ux: DoctorScreen reads params {"side", "fix": id} with ids cant_join, lobby_stuck, lag,
out_of_sync, wrong_version, firewall, cant_host, lost_connection; ux's Help paths call Bus.go(&"doctor", ...).
