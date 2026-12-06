# Net stream handoff (stress campaign, phase 14 "Multiplayer that never fails")

Updated 2026-12-06 08:05. Owner: net. Mirrors: `$TEMP/lantern_mirrors/net` (campaign, census), `net3`, `netG` (tests).
While the 8 test slots are busy, run Godot straight on a synced mirror (robocopy as mirror_test.sh does, then
`--import`). Never run it on the live project.

## 1. Full-party stress campaign (P0)

What it is: a DM, six players, a second window with Sam's identity and a hostile client. Each is a separate
Godot process over real UDP (ENet + DTLS), and each player sits behind its own bad line (150-300 ms, 2-5 % loss,
jitter, Lee at 24 KB/s). Together they play a compressed session: gather, build, explore, travel, a fight with
6 heroes and 15 monsters, a late join, a save and resume, a duplicate identity, hostile packets, final checks.

Files: `tools/dev/stress/`:
- `stress_campaign.ps1`: the launcher.
- `stress_seat.gd`: every role.
- `udp_proxy.gd`: the bad lines.
- `data/stress.json`: the tunables.
- `command_fuzz.gd`: every command with bad values.
- `resync_census.gd`: replays a journal.
- `dtls_probe.gd`: joins through a bad line.

Tests: `tests/unit/test_net_stress.gd` (in-process, simulated clock) and `test_net_stress_big.gd` (real ENet + DTLS).

Run: `powershell -File <mirror>/tools/dev/stress/stress_campaign.ps1 -Keep`. It prints the pass/fail table and
keeps `report.json` and `samples.csv` in `%TEMP%/lantern_stress_<id>`. The DM's campaign is in
`%APPDATA%/Lantern/profiles/test-stress-dm/campaigns/`. Copy it out before the next run, which deletes it.

Census: run the scene `res://tools/dev/stress/resync_census.tscn` with `-- --campaign=<campaign folder>`. It reports:
- snapshots per event type;
- what one snapshot costs;
- the wire cost per event type ("CENSUS WIRE");
- any desync between a simulated player PC and the host's projection.

| Run | Events | Host Net time | Worst frame | Snapshots / player | Desync checks | Firewall |
|---|---|---|---|---|---|---|
| 1 (03:52) | 1231 in 585 s | 170 ms/event | 11.1 s | 191-288 | all players mismatched (chat "vis") | PASS |
| 2 (05:41) | 3163 in 792 s | 79.5 ms/event | 7.1 s | see census | 39 of 79 mismatched (chat trim) | PASS |
| 3 (06:33) | 4308 in 757 s | 48.0 ms/event | 3.0 s | 4 (census, current code) | 4 of 115 (chat, hidden whisper trim: fixed) | PASS |
| 4 (07:47) | 4926 in 736 s | 26.7 ms/event | 1.1 s | about 4 | 0 of 145 | PASS |

Run 3 ran on a mirror taken before phase1's T1 (coalesced resyncs), before the T6 fix and before
sections 3 and 6 below.

Run 3 PASS:
- memory (DM -26 MB);
- no ObjectDB leaks;
- 20-55 KB/s per friend;
- Lee's slow link;
- 4 of 6 reconnects in 10-16 s;
- all four churn cases;
- the late join (Mo in 4.4 s after 2062 events, welcome 405 KB);
- save/resume (all back in 22.9 s, state identical);
- duplicate identity;
- the DM piloting dropped heroes;
- the flood guard;
- log growth.

Run 3 FAIL:
- Script errors on the DM: T6 (Command.from_dict with "type": 5), fixed in the tree since.
- Host CPU of 48 ms/event, and frames in explore that sent 0.4-1 MB. Run 3 had no T1. See the census in section 2.
- The 3 s frame in the hostile-packets phase. The slow-frame log now prints every new slowest frame, so
  run 4 will say what it was.
- Chat desyncs: fixed, section 3.
- Kim's 76.7 s reconnect: section 7.
- Ash's 624 s: a measuring error, now fixed. He rode out his 12 s cut without reconnecting. The seat now
  records that, and a new per-player "longest_stall" check reports what a player feels.
- Engine errors: 11 DTLS -30464 (noise, section 8) + T6.

Run 4 used the 07:20 tree plus the 08:00 patches: T1, T4-T8, T9, T11, the player history keep, and the fixes below.

Run 4 PASS:
- no desync (145 checks);
- the firewall;
- hostile packets (0 host engine errors; the worst frame in that phase was 273 ms, was 3 s);
- every reconnect within 40 s: Sam 7.6, Lee 15.5, Ash 8.8, Ren 8.1, Mo 7.8, and Kim 39.2 s (was 76.7);
- Ash rode out his cut in 16 s, and the longest stall was Kim's 39 s;
- the late join (3.5 s after 2306 events);
- save/resume (all back in 18.1 s, host reopened in 0.6 s);
- duplicate identity;
- piloting;
- memory, leaks and log growth.

Run 4 FAIL:
- Host CPU of 26.7 ms/event (the limit is 2), and frames of up to 1.1 s in explore. Those frames each send
  0.5-1.3 MB: one fresh snapshot (about 225 KB) to every player, after an interiors portal or map change. That's T2
  (InteriorModule.project_event).
- The DM's "limits_host_survived": one 273 ms frame (the limit is 250).
- Engine errors: 33 DTLS -30464, the known noise after leaves (section 8). Nothing else.

Next exact step: T2 and T3 (an interiors and a calendar project_event), then run 5.

## 2. Resync storms (P0 #1)

Run 1, 1740 snapshots of about 180 KB each: presence.typing 798, interiors.camera 252, interiors.where 252,
session 102, story.* about 300, calendar 84, tracks 108, combat 6.

The census of run 3's journal (4308 events, 12 simulated players) with the current code finds 48 snapshots in
all, 4 per player: table.map.added (2 events), interiors.portal.changed (2) and combat.state.changed (1 of 260).
It also finds 0 desyncs, chat included. If HostSession coalesces as in T1 (250 ms), that's 36 snapshots.
One player snapshot costs 24 ms (generic walk 23 ms, encode 15 ms).

Done:
- PresenceModule.project_event.
- Visibility skips the generic walk under module roots.
- ROOT_EVENT "net.root": an event of a module that projects but has no project_event reaches a player as a
  fresh projected copy of that module's root(s), not as a whole snapshot.
- Snapshot history turns root events back into placeholders.
- A player's own commands keep their tx.

Root events can be heavy when a module's root is big (see "CENSUS WIRE"). T2 (InteriorModule.project_event) and
T3 (CalendarModule.project_event) would send those events as events.

T9 (landed 08:00): ActionRegistry registers net.root itself (`ActionRegistry.ROOT_EVENT`, `_reduce_roots`, ambient),
and the line in PresenceModule.register is gone. `Visibility.ROOT_EVENT` is the same constant, and
`Visibility.register` stays as a guarded no-op.

Ticket (sent): `ui/screens/game_table/game_log.gd:36` SKIP_TYPES must include &"net.root" and &"chat.log.trimmed",
or players' Game Log shows "The table caught up." on every root event.

Don't break this: a player never receives DM-only data. Guarded by `test_leak*.gd`, the campaign's firewall check,
and the census.

## 3. Chat desyncs (fixed)

Run 1: snapshots carried "vis", events didn't. Fixed in ChatModule.project.

Run 2: past 300 lines a player's PC trimmed by its own count. Fixed: every message has a running "n", and a post
past the limit carries "trim_to": {"n"}.

Run 3: a whisper a player may not read reached them as a bare placeholder, without its trim. Fixed:
`ChatModule.hidden_event` gives the firewall a stand-in, "chat.log.trimmed" (ambient, only on a player's PC), and
`Visibility._hidden_form` uses any module's hidden_event. test_chat compares the player's chat with the host's
view after every post.

## 4. Same picture for everyone (P0 #3)

Done: `Visibility.checksum(state, viewer)` and `Visibility.replica_checksum(state)` over visibility.json
`checksum_roots` (table, combat, interiors), tested in test_net_stress. Ticket T8: HostSession sends "sum" every
50th seq, and ClientSession compares it and asks for "sync" on a mismatch.

## 5. Fix it (P0 #2)

Done:
- `core/net/data/fix_it.json`: 21 cases using the help writer's case names, plus "asks" for ux's Help bar ids.
- `ui/screens/doctor/fix_it.gd` (FixIt: cases_for, cases_for_step, can_run, run, register).
- DoctorScreen honours params {"side", "fix"}: a Fix it panel above the verdict, and a Fix it button on a failed check.
- Built-in actions: resync, rejoin, open_join, run_checks, firewall_rule (runs lantern_firewall.cmd elevated).

Actions still to register, by owner: new_port and ipv6_code (phase1), restore_backup (vault).

Tests: `tests/unit/test_doctor_fixit.gd`.

## 6. Big tables (D2-SYS-74, done)

A join welcome holds the whole table. Two 1 MiB checks dropped bigger ones without a word: Envelope.decode, and
`EnetTransport._on_receive`, which threw away every packet over 1 MiB.

Now:
- `Envelope.MAX_BYTES` (1 MiB) applies to what players send, and `MAX_FROM_HOST` (30 MiB, under ENet's 32 MiB)
  to what the DM's PC sends.
- Sizes count UTF-8 bytes.
- The transport doesn't check sizes.
- A welcome past 30 MiB is refused with join_refused "too_big" (Fix it "cant_join"), and the DM's log says who
  couldn't join and why.
- A player's oversized message gets them a warning notice, and the DM's log names them.

Measured over ENet + DTLS on this PC: a 3.5 MB welcome joins in 2.5 s and 20 MB in 6.7 s
(`test_net_stress_big.gd`). Files: envelope.gd, client_session.gd, host_session.gd, enet_transport.gd
(orchestrator-approved edits outside net's list).

## 7. Reconnects after a cut

Kim, 20 s cut: the line came back, but ENet had backed off its retransmits during the cut, so nothing moved for
45 s until the peer timeout (PEER_TIMEOUT_MAX_MS 45000) dropped him. Then he rejoined at once.

Why: ENet doubles a lost packet's resend delay on every try. On a 300 ms line that's about 3, 6, 12, 24 s, so
the first packet lost in the cut isn't sent again until long after the line is back. Everything after it waits
behind it, because channel 0 is reliable and ordered, until the peer timeout gives up.

Still open (phase1 kept PEER_TIMEOUT at 20-45 s on purpose, for load stalls): PEER_TIMEOUT_MAX_MS 45000 -> 30000
would cap that freeze at 30 s, and it still covers test_online's 10 s stall. Phase1's call.

Client watchdog ("no table traffic -> resume"): not built, on purpose. From the client, a friend stuck behind
a hole looks like a friend on a slow line downloading a big snapshot. In both, their seq stands still while the
DM's moves on, and raw bytes keep arriving (ENet still delivers the later packets, it just holds them). Lee's
24 KB/s line needs 10-40 s for one snapshot, so any timer short enough to help Kim would reconnect Lee in a loop.
A safe version needs the host to say what it has sent and not had acknowledged (ENet doesn't expose that), or a
heartbeat on channel 1 (T11 makes channel 1 real) carrying the host's seq *and* the bytes it has queued for that
friend. Only then can the client tell "behind a hole" from "still downloading". Measure Kim's case first in
campaign run 4, with the new "longest_stall" check.

The stale code after a DM restart is fixed (phase1, 07:04): the join secret is saved with the table
(`TableProfiles.secret_of` / `keep_secret`).

## 8. DTLS -30464

Noise, not retries: it comes after a client leaves on a delayed line (6 of 12 leaves, 0 of 12 joins, measured
with dtls_probe.tscn). Separately, a join costs about 510 ms on loopback and 4.2 s median on a 250 ms jittery line.
That's ENet's first CONNECT sent before DTLS is up, then a retransmit. Ticket for phase1.

## 8b. Memory past the history the stores keep (T10 check)

QA's soak (docs/qa/soak_2026-12-06.md) ran before phase1's trim: 2.00 objects and about 15 KB per event, which
was the host's and the DM's seat's histories filling up. With the trim (HISTORY_KEEP 5000, cut back in chunks
of 500), `test_net_stress.gd::test_memory_stops_growing_past_the_history_the_stores_keep` measures 3006 events
past full histories: 0.0 objects and 20.6 KB of static memory per 1000 events (the soak: 2000 objects and
15,200 KB). Flat.

What remains is a ceiling. A GameEvent costs 6-7 KB in memory, so a full history is about 35 MB per store.

Landed 08:03, net's claim on state_store.gd:
- `StateStore.history_keep` (an instance value, default HISTORY_KEEP 5000).
- `PLAYER_HISTORY_KEEP` 1000, which ClientSession sets on a player's seat. The DM's seat keeps 5000 for recaps.
- A player's screens look back at most 80 events, and Undo works from TX_KEEP.
- `test_net_stress.gd::test_a_players_pc_keeps_a_shorter_history`: after 7000 small events, a player's store is
  2.8 MB against the DM seat's 8.3 MB.

Flaky under heavy load: with 16 Godot processes running, test_leak's hidden-token test and test_net_stress's
whole-session test once failed on timing. Both passed on rerun, and on mirrors with T9 or T11 reverted.
test_leak's resync wait now has 4 s of slack.

## 9. Not started / handed on

- Asset throttle (P0 #4): `NetDoctor.asset_budget(upload, players)` is done and tested. The safe defaults and
  channel 1 are T11 (landed 08:00: assets.json chunk 16384, peer 196608, total 393216, burst 65536, and
  `Transport.send_on(peer, text, channel)`, which AssetHost uses with CHANNEL_ASSETS 1). Still to do: feed the measured upload into AssetHost
  when hosting starts (phase1, services/net_service.gd).
- Player-side save copies (P0 #5, with phase1).
- Build id compare (P0 #6): phase1 landed the notice in HostSession._on_hello. The Fix it case "version_mismatch"
  matches it.
- D2-SYS-76: TurnDesk prompts (declarations, roll calls, reactions), the lobby phase and stand-ins are lost when
  the DM's PC restarts the table. They live only in memory: `core/turns/turn_desk.gd` (_decls, _calls,
  _reactions) and `core/lobby/table_lobby.gd` (phase, stand_ins). Plan:
  1. Add `to_dict()`/`restore(d)` to both.
  2. Write them next to the campaign's session file when the DM saves or closes, in services/net_service.gd,
     where TableLobby.new() is made at lines 135/187.
  3. Restore them before the first hello.
  4. Test: save with an open roll call and a stand-in, reopen, and both are there for the player who rejoins.
