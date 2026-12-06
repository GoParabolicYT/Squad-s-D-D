# Net stream handoff (stress campaign, phase 14 "Multiplayer that never fails")

Updated 2026-12-06 06:40. Owner: net. Mirrors: `$TEMP/lantern_mirrors/net` (campaign, census), `net2` (tests).
While 8 test slots are busy, run Godot straight on a synced mirror (robocopy as mirror_test.sh does, then
`--import`), never on the live project.

## 1. Full-party stress campaign (P0)

What: a DM, six players, a second window with Sam's identity and a hostile client, each a separate Godot process
over real UDP (ENet + DTLS), each player behind its own bad line (150-300 ms, 2-5 % loss, jitter, Lee at 24 KB/s).
It plays a compressed session: gather, build, explore, travel, a fight with 6 heroes and 15 monsters, a late
join, a save and resume, a duplicate identity, hostile packets, final checks.

Files: `tools/dev/stress/` (`stress_campaign.ps1` launcher, `stress_seat.gd` every role, `udp_proxy.gd` bad lines,
`data/stress.json` tunables, `command_fuzz.gd` every command with bad values, `resync_census.gd` journal replay,
`dtls_probe.gd` joins through a bad line), `tests/unit/test_net_stress.gd` (in-process, simulated clock).

Run: `powershell -File <mirror>/tools/dev/stress/stress_campaign.ps1 -Keep`. It prints the pass/fail table and
keeps `report.json` and `samples.csv` in `%TEMP%/lantern_stress_<id>`. Census: run the scene
`res://tools/dev/stress/resync_census.tscn` with `-- --campaign=<campaign folder>`. It reports snapshots per event
type, what one snapshot costs, and any desync between a simulated player PC and the host's projection.

| Run | Events | Host Net time | Worst frame | Snapshots / player | Desync checks | Firewall |
|---|---|---|---|---|---|---|
| 1 (03:52) | 1231 in 585 s | 170 ms/event | 11.1 s | 191-288 | all players mismatched (chat "vis") | PASS |
| 2 (05:41) | 3163 in 792 s | 79.5 ms/event | 7.1 s | see census | 39 of 79 mismatched (chat trim) | PASS |

Run 2 passes: late join (Mo in 5.4 s after 1650 events), save/resume (state identical, all back in 48.5 s),
duplicate identity, all four churn cases, the DM piloting dropped heroes, flood guard, log growth, no ObjectDB
leaks. Run 2 fails: host freezes (p99 300 ms), desync (chat trim, fixed since), command round trip (p50 3-9 s,
caused by the snapshot traffic), Kim's reconnect (215 s: stale join secret after the DM restarted, ticket T4),
engine errors (String(5) in command.gd, ticket T6; invalid UTF-8 prints; DTLS noise), and DM memory +66 MB
(StateStore.history is never trimmed on the host: ticket).

Next exact step: campaign run 3 with root events and the chat trim fix (sections 2-3), then the final table.

## 2. Resync storms (P0 #1)

Run 1, 1740 snapshots of about 180 KB each: presence.typing 798, interiors.camera 252, interiors.where 252,
session 102, story.* about 300, calendar 84, tracks 108, combat 6.

Done:
- PresenceModule.project_event.
- Visibility skips the generic walk under module roots: a snapshot went from 31.6 to 14.0 ms.
- Visibility ROOT_EVENT "net.root": an event of a module that projects but has no project_event now reaches a
  player as a fresh projected copy of that module's root(s), not a whole snapshot. It's registered through
  Visibility.register, which PresenceModule.register calls until ActionRegistry does it (ticket).
- Snapshot history turns root events back into plain placeholders, so snapshots stay small.
- A player's own commands keep their tx through placeholders and root events.

Tickets: T1 coalesce resyncs in HostSession; T2 InteriorModule.project_event; T3 CalendarModule.project_event.
Don't break: a player never receives DM-only data (`test_leak*.gd`, the campaign's firewall check, and the census,
which compares every simulated player PC with the host's projection).

## 3. Chat desyncs (fixed)

Run 1: snapshots carried "vis", events didn't. Fixed in ChatModule.project.
Run 2: past 300 lines a player's PC trimmed by its own count, so it kept older lines. Fixed: every message has
a running "n", and a post past the limit carries "trim_to": {"n"}. Tested in test_chat.gd (over-the-wire test).

## 4. Same picture for everyone (P0 #3)

Done: `Visibility.checksum(state, viewer)` and `Visibility.replica_checksum(state)` over visibility.json
`checksum_roots` (table, combat, interiors), tested in test_net_stress. Ticket T8: HostSession sends "sum" every
50th seq; ClientSession compares it and asks for "sync" on a mismatch.

## 5. Fix it (P0 #2)

Done: `core/net/data/fix_it.json` (21 cases using the help writer's case names, plus "asks" for ux's Help bar
ids). `ui/screens/doctor/fix_it.gd` (FixIt: cases_for, cases_for_step, can_run, run, register). DoctorScreen
honours params {"fix"}: a Fix it panel above the verdict, and a Fix it button on a failed check.
Built-in actions: resync, rejoin, open_join, run_checks, firewall_rule (runs lantern_firewall.cmd elevated).
Actions still to register (owners): new_port, ipv6_code (phase1), restore_backup (vault).
Tests: `tests/unit/test_doctor_fixit.gd`.
Next: tell ux the button wording (in fix_it.json); the lobby and pause-menu entry points (ux/phase1).

## 6. DTLS -30464

Noise, not retries: it comes after a client leaves on a delayed line (6 of 12 leaves, 0 of 12 joins; tool
dtls_probe.tscn). Separately, a join costs about 510 ms on loopback and 4.2 s median on a 250 ms jittery line.
That's ENet's first CONNECT sent before DTLS is up, then a retransmit. Ticket for phase1.

## 7. Not started

Asset throttle auto-size (P0 #4), player-side save copies (P0 #5, with phase1), build id compare (P0 #6:
phase1 adds "build" to hello; the Fix it case "version_mismatch" is ready for its notice).
