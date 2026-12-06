# Handoff: help_setup (Help bar topics: setup and settings)

Stream files: `content/help/setup.json` (78 topics, prefix `setup.`) and `content/help/settings.json` (41 topics, prefix `settings.`). Both validate (unique ids, see_also resolve, 3-6 steps under 120 characters). Every button name in them was copied from the code as of 2026-12-06 04:40.

Validate after any edit:

```
python -c "import json;d=json.load(open('content/help/setup.json',encoding='utf-8'));print(len(d['topics']))"
python -c "import json;d=json.load(open('content/help/settings.json',encoding='utf-8'));print(len(d['topics']))"
```

Godot gate: `tests/unit/test_help.gd` (loads every help file; search cases "join a game", "fix lag", "undo").

## Must not break

- Topic ids are referenced from code: `ui/help/help_index.gd` SUGGEST, `ui/help/action_seed.gd` ("help": ids) and `tests/unit/test_help.gd`. Never rename or remove an id; add new ones instead. Referenced today: setup.join_game, lobby_pick_hero, join_rejoin, ts_friend_cant_connect, host_game, share_code, lobby_start_session, lobby_let_in, lobby_raise_hand, time_machine_open, time_machine_restore, time_machine_checkpoint, undo_redo, ts_lag, ts_diagnostics, doctor_player, back_to_lobby_end, main_menu; settings.slow_game, open, rebind, fullscreen_f11, graphics_presets, high_contrast, volume_overall.
- No story content in these files (public repo).

## 1. Fix it hooks (waiting on net, then ux)

- What: phase 14's Fix it button. 20 setup topics carry a `fix_it` field: `{"cases": [...], "does": "...", "status": "coming"}`, and a tip that starts "Coming soon:". HelpIndex ignores the field; it is there for ux to wire Do it.
- Where: `content/help/setup.json`.
- Done: topics written with today's real steps. These are the case ids I proposed; net may rename them:
  - `cant_reach`: ts_couldnt_reach, ts_cant_join
  - `friends_cant_reach`: ts_friend_cant_connect
  - `wrong_code`, `stale_code`: ts_code_typo, ts_code_not_current, ts_cant_join
  - `port_in_use`: ts_port_in_use, ts_cant_host
  - `firewall`: firewall, ts_cant_host, ts_friend_cant_connect
  - `no_upnp`: upnp, port_forward, ts_friend_cant_connect
  - `no_network`: ts_cant_host
  - `cgnat`, `double_nat`, `ipv6_fallback`, `ipv6_only`: cgnat, ts_ipv6
  - `vpn`, `antivirus`: ts_vpn_antivirus
  - `version_mismatch`: ts_version_mismatch, ts_cant_join
  - `slow_upload`, `packet_loss`: ts_lag
  - `wifi_drop`, `rejoin`: ts_disconnected
  - `resync`: ts_out_of_sync
  - `stuck_join`, `stuck_lobby`: ts_stuck_waiting
  - `restore_backup`: restore_backup, where_saves_are
- Next step: when net lands a fix, match its case id here. Then set that topic's `fix_it.status` to "ready", replace the "Coming soon" tip with a step naming the real button text and where it sits, and add `show_me` with the button's node name.
- Test: the validator above, plus `test_help.gd`.

## 2. Topics that phase 14/15 will make wrong

- `setup.campaign_open_save` says "there's no Save button"; `setup.backups`, `setup.restore_backup` and `setup.where_saves_are` describe restoring through Import…. When manual Save, Back up and two-click restore land, rewrite those steps.
- `setup.ts_version_mismatch`: when the lobby checks versions (phase 15), name that check and the group's download link.
- `setup.ts_out_of_sync`: when the checksum resync lands, the Leave-and-Rejoin workaround becomes the fallback.
- `setup.campaign_rename` is "coming": there is no rename yet, although the New campaign dialog promises one.

## 3. UX gaps found while writing (for the ux auditor)

- The DM's Connection check (`ui/screens/settings_screen.gd:194`) opens the Doctor without telling it Lantern is hosting, so while hosting step 2 wrongly fails ("port in use"). The lobby has no Doctor button and no Settings button.
- X-card, Raise hand, Step away, the join code, New code and Let in exist only in the lobby, not at the table.
- Reconnecting shows only in the lobby and on the Join screen. At the table a dropped player sees nothing until all 5 tries fail.
- F3 on a joined player says "Not hosting or joined" and shows no ping (`ui/widgets/diagnostics_overlay.gd:106`).
- There is no Close campaign button, though Delete says "Close it" (`services/vault_service.gd:107`). The session-end backup runs only on quit or when another campaign is opened.
- Connection changes made in the lobby apply only on the next host, and nothing says so.
- Same setting, two labels: "Let people in yourself" / "Allow spectators" (setup tabs) vs "Let people in myself" / "Spectators can watch" (lobby).
- Copy invite, New code, Connection help, Raise hand and Step away have no node names, so `show_me` can't ring them.
