# UX audit, 2026-12-06 (ux stream)

How the table reads to a confused player or a busy DM, screen by screen. Sources: a code read of every screen
by four help writers (each guide in content/help/ was checked against the code), the tooltip test
(tests/unit/test_tooltips.gd), and the screenshot tour (ui/help/preview/ux_tour.gd; shots in this folder when
it has run). Each finding: where, what goes wrong for a person, the concrete fix, and the owner stream.
P0 = hurts tonight's session (days 1-3), P1 = confusing, P2 = polish.

## What ux built for this (ui/help/, ui/widgets/{help_bar,action_tree,coach_ribbon}.gd, content/help/)
- **Help bar** (F1, or ? bottom left): 560+ guides, typo and slang tolerant, Show me (opens the screen and rings
  the control in gold, switching tabs if needed) and Do it (runs the matching action).
- **Action tree** (F2, or ☰): ~95 actions in categories (DM: Scene and maps, Places and doors, Party, Battle,
  Story, Sky, Sound, Dice, Time machine, Connection, Settings, Help; players: My hero, My turn, Talk, Dice, Look
  around, Connection, Settings, Help), search as you type, a tooltip and shortcut on every row, greyed rows say
  why. Streams add their own with one line: `Actions.add(path, tip, callable, opts)`.
- **Coach**: one hint at a time when someone seems stuck (your turn and idle 20 s, waiting for X's turn, a
  fight started and you haven't joined, the DM has no map, a player request is waiting, the whole party is down
  → undo/rewind/Time Machine), rate-limited (25 s gap, 3 min per hint), ✕ hides, right-click ✕ mutes for good,
  an off switch in Help.
- **First-run tours** for the DM and for players at the table; skippable, "Don't show tours again", re-openable
  from Help.

## P0: tonight

| # | Where | What goes wrong | Fix | Owner |
|---|---|---|---|---|
| 1 | Nothing mounts the help layer yet | F1, ?, F2, hints and tours don't exist in the game until App adds the layer | One line in `ui/app.gd` `_ready()`: `add_child(HelpLayer.new())` | phase1 / orchestrator |
| 2 | `ui/screens/sheet/sheet_link.gd:71` (player PCs) | A roll from the sheet answers later, but death saves, hit-die Spend (`sheet_view.gd:1634,1640`), short-rest hit dice (`rest_dialog.gd:73`) and the level-up HP roll (`level_up_dialog.gd:174`) expect it at once: the roll shows but is never recorded; under "roll only" HP a player can't level up | **Fixed by sheet_ui 06:20** (SheetLink.roll_then; "Finish the rest" and "Level up" wait for the dice; test_sheet_ui_rolls.gd). The heroes guides' workaround tips are replaced | done |
| 3 | `ui/screens/game_table/game_table_screen.gd:162-165` + `player_hud.gd:117` | A player's "Answer" calls `open_fight`, which toggles: if the battle panel is already open it closes | Use a show-only call (open if closed, else focus) | ui_table |
| 4 | Turn cue for players who never pressed "Join the fight" | "Your turn!" banner and sound live only inside the battle panel (`combat_screen.gd:77-88`); the hero bar's glow is easy to miss | Raise YourTurnBanner on the table itself (GameTableScreen) for the seat whose turn it is; the coach already nudges after 20 s idle | ui_table, battle |
| 5 | Door labels (`game/table/walls_view.gd:95-96`) | Wall doors only say "Door · double-click to open", never where they lead; overland exits say just "to outside" (`table_interiors.gd:103`) | Use the clearer words that already exist in `core/interiors/interior_module.gd:245` ("Enter X", "Take the stairs to X") for portals and doors | interiors, table |
| 6 | Teleport | No on-screen way to teleport, place or split the party (`interior_module.gd:44-49,589`, `token_module.gd:283`), and the map picker's tooltip promises "put someone on another map" (`table_screen.gd:345`) | Land "Send heroes…" / "Bring everyone here" (interiors handoff); then `Actions.add("Places and doors/Teleport the party", ...)` makes the tree's greyed row live | interiors, phase1 |
| 7 | Hero minis made by portals get no owner (`interior_module.gd:828`) | Fog follows owners, so a player can see a black map with no way to fix it | Copy the owner from the hero's seat when a portal makes the mini | interiors |
| 8 | DM Table panel | Hidden while the Turns drawer is open (`game_table_screen.gd:253`), can't scroll (`table_screen.gd` dm panel), and requests show internal ids ("p_3 wants to move tok_9") (`table_screen.gd:~430`) | Scroll the panel; show names; show a count badge on the Turns button when requests wait | table, ui_table |
| 9 | X-card, Raise hand, Step away | Only in the lobby (`lobby_screen.gd:501-515`), not at the table | Put them in the table frame (players) or the pause menu | ui_table |
| 10 | Join code / Let in mid-session | Only in the lobby (`lobby_screen.gd:336,423`): a latecomer means sending everyone back to the lobby | Let in + Copy code in the DM's pause menu or frame | ui_table, net |

**Status at 06:35.** 1 mounted by the orchestrator (06:10). 2 fixed by sheet_ui (06:20). 3, 4, 8, 9, 10 have
code and tests from ui_table (`game_table_screen.gd`, `seat_tools.gd`, `door_panel.gd`; tests in
`test_game_table.gd` citing "ux audit P0 n"). The latecomer test was still failing at 06:06 while that work
was in progress. 5, 6, 7 open (interiors). The action tree already reaches 9 and 10: Talk/Raise your hand,
Step away, X-card; Party/Let a latecomer in; Connection/Copy the join code.

## P1: confusing

| # | Where | What goes wrong | Fix | Owner |
|---|---|---|---|---|
| 11 | `ui/screens/table/table_toolbar.gd` tips | Move said "double-click to go" (it's Enter or right-click), Reveal said "Shift hides it again" (it doesn't) | **Fixed by ux** (tooltip text) | done |
| 12 | Same file, Ruler (line 16) and "Look here" (line 73) | Ruler: each press starts over, not "click to add points"; "players can turn this off" isn't wired (`table_view.gd:22`) | **Fixed by table** (07:20: the Ruler and Look here tooltips now say what happens) | done |
| 13 | controls.json Q/E | Says a token turns "a quarter", code turns 45° (`table_controller.gd:463`) | Fix the words | ui_table |
| 14 | Time of day in two places | Table panel "Light and time of day" and World powers ▸ Sky ▸ Light | One home (Sky), the other a link; the tree's Sky category already points to World powers | powers, table |
| 15 | World powers button (`powers_hooks.gd:48-52`) | Likely overlaps the DM tracker in the frame's side slot (`table_frame.gd:116`) at 1080p | Put it in the frame's quick row or under the tracker | powers, ui_table |
| 16 | Rewind | ⟲ is a small unlabelled icon per log line (`combat_log_view.gd:69-73`), Undo is in the panel's second row | Label it "⟲ Rewind to here"; the Help bar and the tree's Time machine row point at it | battle |
| 17 | AI panel | "Follow battle" does nothing when the mode comes from the group (`ai_turn_panel.gd:219,288`); the lair row shows mode buttons but is always Manual (`ai_control.gd:42`); modes not saved (`ai_control.gd:145`); planned path never drawn | Fix per the battle handoff | monster_ai, battle |
| 18 | Players can't act in the battle panel | Attack buttons disabled for players (`combatant_panel.gd:258`); the sheet's "In combat" buttons only show a note (`sheet_view.gd:1611-1618`) | Wire the sheet's combat card to a declaration (the hook exists) | battle, sheet_ui |
| 19 | Hero bar movement | Feet left never go down when you move your token, only Dash changes it (`player_hud.gd:176`) | Read the combatant's economy.movement | ui_table |
| 20 | Chat `/r` | Only plain dice with + or - (`chat_module.gd:309-345`); no "adv" or "kh1" though the dice notation supports them | Use DiceNotation for /r | net |
| 21 | Receipts | Tooltips promise anyone can check a roll receipt (`turn_planner.gd:80`, `turn_queue.gd:440`) but the Roll log panel isn't registered (`dm_panel_registry.gd:10`) | Register it or drop the promise | dice, story |
| 22 | Soundboard / music | Soundboard cues only say "would play" (`dm_command_center.gd:82`); no manual music control anywhere | Connect the soundboard to Audio; add a music picker; the tree's Sound rows go live with one Actions.add each | story, audio |
| 23 | Setup options that do nothing | "Players move their tokens", "Initiative", "Physical dice", "Death saving throws", "Checks the DM rolls secretly" (`table_setup.gd:89-106`), "What players may change on their own sheet" (`table_setup.gd:110`) | Wire or hide them | phase1 |
| 24 | Connection | "Connection check" in Settings runs the doctor as if not hosting (step 2 wrongly FAILED when hosting, `settings_screen.gd:194`); F3 on a joined player says "Not hosting or joined" (`diagnostics_overlay.gd:106`); reconnecting only shows in the lobby and Join screen (`lobby_screen.gd:199`) | Pass hosting context; show ping for joined; a reconnect banner at the table | net |
| 25 | Back labels | Command Center's back says "Menu" (`dm_command_center.gd:37`), Compendium's "Main menu" (`compendium_screen.gd:38`) even when opened from the table | Use the caller's name ("Table") like the sheet does (`back_label`) | story, rules |
| 26 | Wording drift | "Let people in yourself"/"Allow spectators" (`table_setup.gd:61-62`) vs "Let people in myself"/"Spectators can watch" (`lobby_screen.gd:432-434`); a toast names "the table's Battle button" (`tables_panel.gd:122`) but it's "Start a fight" | One wording | phase1, story |
| 27 | Node names | The quick "Turns" button and the turns drawer are both named "Turns" (`game_table_screen.gd:92,377`); Copy invite, New code, Connection help, Raise hand, Step away have no names; `settings_graphics_tab.gd:273` reuses "About" | Unique names, so Help's Show me and tests can find them | ui_table |

## P2: polish
- Coins in the party stash can't be taken back (`sheet_pages.gd:321,542`); no give-coins (heroes topic marked coming).
- Away from a table a player's own sheet shows "DM edit" and "Start over" (`hero_links.gd:22`, `character_sheet_screen.gd:24`).
- Main menu ▸ Homebrew always opens a copy of Fire Bolt (`homebrew_screen.gd:79`).
- "Finish in the builder" shows on heroes already in play (`sheet_view.gd:905`), then the save is refused.
- Campaigns: "You can rename it later" but there's no rename (`campaigns_screen.gd:241`); Delete says "Close it" but there's no Close; no "Back up now" or restore button; deleted campaigns only come back via the toast's Undo.
- `docs/guides/dm_quickstart.md:84` still says the battle screen isn't connected to the table.

## Tooltips
`tests/unit/test_tooltips.gd` builds the pause menu, the practice table, Join, the lobby, Settings and the
help layer, and prints every clickable control without hover text ("TOOLTIPS MISSING <screen>: n" in the test
log). Ceilings per screen only go down. Fixed by ux so far (tooltip text only): the DM Table panel (Import map,
Sample dungeon, Save/Load scene, Interiors folder, the three table rules, New round, light/terrain/trap pickers
and their buttons, put out / remove light, Set alight / Put out fire), the prop palette (search, category,
list, Hand, and every control of a selected prop), every Settings row (toggle, slider, choice: the label plus
the row's help text), the Graphics tab's choice buttons, Keep / Go back and Reset graphics, Set the scene
(before the first refresh), Join's Rejoin, the chat (Say, Send, Jump) and two wrong toolbar tips.

Proposed tooltip delay (project.godot, integration owner): `[gui] timers/tooltip_delay_sec=0.3` (Godot's
default is 0.5 s, which feels slow when you're hunting for a control).
