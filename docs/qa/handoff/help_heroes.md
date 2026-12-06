# Handoff: help_heroes (help topics for heroes and story)

Written 2026-12-06 04:50 (before the 08:00 stop, because this helper's run ended early). Both files are landed, valid JSON and loadable by HelpIndex: content/help/heroes.json (85 topics) and content/help/story.json (72 topics). Ids are unique across content/help/*.json and every see_also resolves.

How to test any change here:
- `python -c "import json;d=json.load(open('content/help/heroes.json',encoding='utf-8'));print(len(d['topics']))"` (same for story.json).
- Godot: tests/unit/test_help.gd (the ux stream runs it). It expects these ids to exist: story.whisper, story.whisper_dm, story.roll_in_chat, heroes.level_up, heroes.find_my_sheet. Don't rename or delete them.
- Write with a temp file + rename (the 30-minute publish cycle can snapshot mid-write).

## 1. Save, back up and restore topics: waiting for the new buttons

- What: the owner's Phase 14 P0 item (phase1, net): every player keeps a local copy of their hero sheets and notes, Save and Back up buttons for everyone, and two-click restore.
- Where: content/help/heroes.json, ids heroes.save_buttons (status "coming"), heroes.hero_save_location, heroes.backup_hero, heroes.restore_hero (all "Your sheet").
- Done: the ready topics describe what exists today. Heroes made away from a table save themselves in %APPDATA%\Lantern\characters (CharacterLibrary, with history). At a table, the DM's PC holds the copy. "Export" writes %APPDATA%\Lantern\exports\<name>.lantern.json. Main menu ▸ Characters ▸ "Import" restores by pasting the file.
- Next step: when net, phase1 and sheet_ui give the button names, rewrite heroes.save_buttons with the exact labels. Then set it to "ready" and add show_me with the buttons' node names. Also update heroes.hero_save_location with the per-player table-copy folder, and heroes.restore_hero with the two-click restore.
- Don't break: keep the Export and Import steps (they stay valid).

## 2. Topics marked "coming" to flip once built

- heroes.give_coins: no direct coin hand-over (coins put in the party stash also can't be taken back out, sheet_pages.gd _stash).
- story.chat_reactions: reactions and delete aren't in the chat box.
- story.cc_missing_panels: Initiative, Intent queue and Roll log are placeholder panels.
- story.share_secret_quest: no way to share a secret quest, make a personal quest, or edit a quest's summary or reward.
- story.play_sound, story.change_music: the Soundboard isn't connected (dm_command_center.gd _link_from_table sets no play_cue).
- story.x_card_at_table: the X-card is lobby-only.

## 3. Tips written around a sheet bug (remove when fixed)

On a player's PC, sheet rolls come back later (sheet_link.gd _table_roll returns "pending"). Death saves, hit-die "Spend", short-rest hit dice and the level-up HP roll are therefore announced but never applied (sheet_view.gd _roll_death_save / _spend_hit_die, rest_dialog.gd _roll, level_up_dialog.gd _roll_hp). Tips telling players to ask the DM are in heroes.death_saves, heroes.short_rest, heroes.hit_dice and heroes.level_up_hp. Drop those tips once sheet_ui fixes it.
