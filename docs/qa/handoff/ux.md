# Handoff: ux (guided UI: action tree, Help bar, coach, tours, tooltips)

Phase 13 P0. Everything a lost player or a busy DM needs to find their way: every action in a categorized
tree, a tooltip on every control, a Help bar that answers typed questions with Show me and Do it, a coach
that notices when someone is stuck, and first-run tours. Phase 14 P0 (with net): Help-bar Fix it entries that
open net's Connection Doctor on the matching fix.

## Files (all owned by ux)

| File | What |
|---|---|
| `ui/help/action_catalog.gd` (ActionCatalog) | The action list: paths, roles, keywords, shortcut, when, help topic, status, search |
| `ui/help/actions.gd` (Actions) | Static facade every stream calls: `Actions.add`, `Actions.run`, `Actions.context()`, `when_*` gates, helpers to reach the table screen, tools, powers tabs, controls |
| `ui/help/action_seed.gd` (ActionSeed) | About 130 built-in actions (DM: 12 categories, players: 8), the 8 Fix it actions and the fix_it case map (`CASES`, `fix_path`, `doctor`); helpers `guide`, `table`, `route`, `pick_tool`, `key`, `press_or_guide`, `ring_or_guide`, `show_on`, `overland` |
| `ui/help/help_text.gd` (HelpText) | Word splitting, stop words, stemming, synonyms (pm → whisper, hp → hit points, teleport → move/portal), typo distance |
| `ui/help/help_index.gd` (HelpIndex) | Loads `content/help/*.json`, scores a query, role filter (players never see "dm" topics), suggestions per screen (`SUGGEST`) |
| `ui/help/help_prefs.gd` (HelpPrefs) | `user://help.cfg`: hints on/off, tours done, muted hints |
| `ui/help/help_spotlight.gd` (HelpSpotlight) | Show me's pulsing gold ring with a caption |
| `ui/help/coach.gd` (Coach) | Picks one hint from the context (your turn and idle, the DM has no map, party down…) |
| `ui/help/help_tour.gd` (HelpTour) | Tour steps for the DM and for players at the table |
| `ui/help/help_layer.gd` (HelpLayer) | CanvasLayer 90 that holds all of it: ? and ☰ buttons bottom left, the coach ribbon, the action drawer, the tour card; F1 / F2 / Esc / Enter |
| `ui/widgets/help_bar.gd` (HelpBar) | The F1 window: search, results, guide view, Show me, Do it, Tour, Hints switch |
| `ui/widgets/action_tree.gd` (ActionTree) | The F2 drawer: search plus collapsible categories, a tooltip and shortcut chip on every row |
| `ui/widgets/coach_ribbon.gd` (CoachRibbon) | The hint ribbon: Do it, How?, ✕ (right-click ✕ mutes that hint for good); rate limits |
| `ui/help/preview/ux_tour.gd/.tscn` | Windowed screenshot tour for the audit (not run yet, see item 1) |
| `content/help/*.json` | 566 topics in 9 files (setup 78, settings 41, table 88, world 55, combat 94, dice 45, heroes 85, story 72, fixit 8, plus 3 world guides at 07:15 = 569); 25 marked "coming" |
| `tests/unit/test_help.gd`, `test_action_catalog.gd`, `test_coach.gd`, `test_tooltips.gd` | The gates |
| `docs/qa/ux/audit.md` | The UX audit: P0/P1/P2 tables with file:line and owner |

## Must not break

- `HelpBar` must never have a signal named `closed`: UiFeedback hooks any Control with `closed` + `open()`
  and connects a 1-argument lambda. Ours is `dismissed`.
- No autoload and no static vars: the catalog lives as metadata on the root Window (`Actions.META`), so tests
  and quitting leak nothing. Reach it only through `Actions`.
- ADR 0006: no `is`/`as`/typed var against a script's own class inside its own script. The facade class does
  the casts.
- Topic ids are referenced from code (`HelpIndex.SUGGEST`, `ActionSeed` "help" fields, `HelpTour`, tests).
  Never rename or remove one; add new ones.
- Action paths are referenced by topics (`"action"` field), by the coach (`Coach` hints' `action`) and by
  tests. Same rule.
- `content/help` stays story-free (public repo): generic examples only.
- Node names the tours and Show me look up: `ActionsButton`, `PowersButton`, `SetScene`, `Fight`, `Menu`,
  `HelpButton`, `Sheet`, `Turns`, `ChatToggle` (other streams' nodes). If one is renamed, update
  `HelpTour` and the topics' `show_me`.

## How other streams add an action (the registration convention)

One line, usually when the screen opens, bound to the live screen (a freed screen's actions stop showing):

```
Actions.add("Battle/Start a fight", "Set up a fight and roll initiative.", open_fight,
    {"roles": "dm", "keywords": ["combat", "initiative"], "when": Actions.when_fight(false), "help": "combat.start_fight"})
```

Opts: `roles` ("dm" | "player" | "both"), `keywords`, `shortcut` (shown as a chip), `when` (func(ctx) -> bool;
ready-made: `Actions.when_dm()`, `when_online()`, `when_fight(bool)`, `when_screen(id)`, `when_table()`),
`help` (topic id; greyed rows open it), `status` ("coming" shows the row greyed with "coming soon"), `order`.
Adding the same path again replaces it. Top-level DM categories: Scene and maps, Places and doors, Party,
Battle, Story, Sky, Sound, Dice, Time machine, Connection, Settings, Help. Players: My hero, My turn, Talk,
Dice, Look around, Connection, Settings, Help.

## 1. Screenshot tour (first thing after the pause; never run yet)

- What: 18 shots of the places people get lost (menu, help for joining, host, lobby, DM table, action tree,
  Help "teleport players" and "undo", Show me, DM tour, fight setup, the player's table, help "whisper",
  player tree, coach "your turn", player tour), for the audit.
- Where: `ui/help/preview/ux_tour.gd` / `.tscn`. A 300 s watchdog inside quits if a step hangs.
- Why it hasn't run: it needs `--with=assets,showcase`, and a fresh mirror then imports all of assets (about
  10 GB on disk, more than 15 minutes). Run 6 timed out in that import. Run 7 was cancelled at 06:50 by the
  orchestrator's disk alert (C: was down to 25 GB), and the ux mirror was deleted (10.1 GB freed).
- Next step: check free space first (`df -BG /c`, ask the orchestrator if under ~40 GB), then
  `timeout -k 30 2400 bash tools/dev/mirror_test.sh ux --with=assets,showcase --scene=res://ui/help/preview/ux_tour.tscn -- --out=<abs path>/docs/qa/private/ux_tour`
  (windowed; not 04:00-04:40). Shots go to `docs/qa/private/` only (gitignored): the tour hosts the campaign
  preset, so they can show story content. Look at every shot: the ring on the right control, nothing clipped
  at 1080p, the tree's greyed rows readable. Add findings to `docs/qa/ux/audit.md`. Then delete the ux mirror
  (`rm -rf /tmp/lantern_mirrors/ux`), and if the run was killed, free its slot under
  `%TEMP%/lantern_test_slots` (the folder whose file reads "ux pid …").
- Watch out: it hosts on port 24996 with test players Sam and Kim and claims seats "avander" and "brisky";
  if the preset's seat ids change, update those two lines.

## 2. Mount the layer (done)

- Done: the orchestrator mounted it at 06:10 (`ui/app.gd`, right after `add_child(loading)`) and set
  `[gui] timers/tooltip_delay_sec=0.3` in project.godot.
- Next step: none. If F1 does nothing in the game, check that line first.
- Test: `tests/unit/test_coach.gd` (F1/F2/Esc through the layer), then open the game and press F1.

## 3. Verification runs

- What: the gate for everything above.
- Where: `bash tools/dev/mirror_test.sh ux "--filter=test_help|test_action_catalog|test_coach|test_tooltips|test_game_table|test_ui_chrome|test_settings"`
- Done: run 3 (06:00): 99 passed, every ux suite green, the `dismissed` rename verified. Its only failures were
  other streams' (`test_dice_cards` can't load because `game/dice/cards/dice_roll_cards.gd` doesn't parse;
  `test_audio_catalog` fails to parse JSON without `--with=assets`). Ceilings lowered to 0 after it.
  Run 4 (06:06): 0 controls without a tooltip on every screen tested (pause menu, practice table, Join,
  lobby, Settings, help layer); 99 passed. Its 3 failures were other streams':
  dice cards (parse), ui_table's latecomer test (in progress), and `net.root` without a log sentence
  (`test_game_table_log.gd:81`). Latest: run 9b (07:13, lean): 40 passed, 0 failed (details in item 7).
- Next step: none, unless a stream adds a control without a tooltip (the test names it). Run lean (no
  `--with`) unless you need assets, and delete `/tmp/lantern_mirrors/ux` afterwards if disk is tight.
- Test: the same command.

## 4. Tooltip ceilings

- What: `test_tooltips.gd` prints "TOOLTIPS MISSING <screen>: n" and fails if n is above that screen's
  ceiling (`CEILING` dict). Ceilings only go down.
- Done: run 2 found GameTable (practice) 31, Join 1, Settings 35, Lobby 0, PauseMenu 0, help widgets 0. Since
  then ux added tooltips to all of those (tooltip_text lines only): `table_screen.gd` (DM Table panel, fire),
  `prop_palette.gd`, `settings_screen.gd` `_row`, `settings_graphics_tab.gd` (choice buttons, Keep / Go back,
  Reset), `game_table_screen.gd` (SetScene), `join_screen.gd` (Rejoin), `chat_panel.gd`, `table_toolbar.gd`.
  Runs 4 and 5: 0 on every screen, and every `CEILING` is now 0.
- Next step: none. If a stream adds a control without hover text, the test fails and names it ("First:
  Button 'X' (text) at path"). The fix is one `tooltip_text` line in that stream's file.
- Not covered yet (ideas for more screens in the test): the battle panel (`combat_screen.gd`), the sheet,
  the host setup, the DM Command Center, World powers. Add a test that builds the screen (`_add(...)`) and
  calls `_check("<label>", screen)`, read its printed count, then add that label to `CEILING`.
- Test: `--filter=test_tooltips`.

## 5. "Coming" rows and topics that turn ready as features land

- Actions: none left "coming" (07:10). Teleport and "Put one hero on another map" (interiors' Send heroes…,
  powers), the Sky cycles (powers' Time passes / Pattern) and the soundboard and music (wired to audio)
  all landed. The seed rows are now ready: they open the guide off the table (`when`), and at the table the
  streams' own `Actions.add` on the same path replaces them. The sound rows open the Command Center on its
  Soundboard (`ActionSeed.open_dm_panel`).
- Duplicate paths, settled 07:15 by the orchestrator: `table_screen.gd`'s Send heroes dialog keeps
  "Places and doors/Teleport the party" and "Put one hero on another map" (guides world.teleport_party,
  world.send_heroes, world.move_one_player). Phase1 renames `powers_actions.gd`'s click-a-spot versions to
  "… to a spot …". Their own guides: `world.teleport_to_spot` (the party), `world.send_selected_to_spot`
  (selected heroes) and `world.focus_everyone` (for "Focus everyone here" / "Release the focus", which
  pointed at world.teleport_party). Next step for phase1: set those as the renamed entries' "help". Once the
  final labels are known, ux can quote them in the three guides; for now the steps say "the 'to a spot' row".
  Verified in run 10 (07:20, lean, `--filter=test_help|test_action_catalog`): 23 passed, 0 failed.
- `help_table.md`'s list of misleading toolbar tips is closed: Move and Reveal were fixed by ux, Ruler and Look
  here by table (audit #11, #12).
- Guides: six flipped to "ready" with the real steps (world.teleport_party, world.move_one_player,
  world.day_night_cycle, world.weather_cycle, story.play_sound, story.change_music). 25 are still "coming",
  listed per writer in `help_setup.md`, `help_heroes.md`, `help_table.md`, `help_combat.md`. Flip each to
  "ready" with the real button names and a `show_me` node name as its feature lands.
- Fix it: the 8 `Connection/Fix it: …` actions call `Bus.go(&"doctor", {"side": "player"|"dm", "fix": id})`
  (agreed with net). Writers' case names map through `ActionSeed.CASES`; if net renames a fix id, change
  `FIXES` and `CASES` there and nothing else.

## 6. Tickets sent to other streams

The P0 list (mount, sheet rolls, Answer toggling the battle panel, turn cue on the table, door labels,
teleport, portal minis' owner, DM Table panel, X-card at the table, Let in mid-session) and the P1 list are
in `docs/qa/ux/audit.md` with file:line and owner; sent to the orchestrator 05:50.

## 7. Latest additions (06:10-07:15)

- Tour card fix (ui_table's 1080p tour, 07:10): the DM's first-visit tour card stayed over Host, the lobby,
  Settings and the pause menu, on top of dialogs, and the table showed through it. Now the tour belongs to
  the screen it started on (`HelpLayer._tour_screen`). On any other screen, or while any dialog is open
  (`Modal.OPEN_GROUP`), the card hides and the tour waits. It comes back at the same step on that screen.
  The 2.5 s first-visit auto-start checks that the table is still showing. The card has its own opaque
  panel. Why hide rather than move: the help layer is CanvasLayer 90, above App's "Dialogs" control, and
  App is not ux's file. Test: `test_coach.gd::test_the_tour_hides_off_its_screen_and_under_dialogs` (a
  swappable `HelpLayer.screen_now` stands in for the router).
- Run 9b (07:13, lean, `--filter=test_help|test_action_catalog|test_coach|test_tooltips`): 40 passed, 0
  failed; 0 controls without a tooltip on every screen (now including MainMenu). It covers the tour fix,
  the ready seed rows and the six rewritten guides. The lean mirror was deleted after it.

- World map (the world helper's request, 06:55): `ActionSeed._world_map` adds the overland screen's controls.
  Both trees ("Places and doors/World map: …" for the DM, "Look around/World map: …" for players): travel
  somewhere, set the pace and hours, find the party (F), the painted atlas (Tab), clear the ruler (Esc), the
  journey report. DM only: reveal a hidden place or road, reveal what the party knows, let players travel,
  road encounters, food and rations, put the party at the ruler's end. Rows that ring a control (`show_on`)
  open the world map first; rows that call the screen (`overland`, `key`) wait until it's showing (`when`).
  No change to `overland_screen.gd`. If its node names change (`Destination`, `Pace`, `Journey`, `DmTray`,
  `Encounters`), update `_world_map`. Test: `test_action_catalog.gd::test_world_map_actions_are_in_both_trees`.
- Run 8 (07:01, lean: no assets, `--filter=test_help|test_action_catalog|test_coach|test_tooltips`): 38
  passed, 0 failed, 0 controls without a tooltip on every screen. It covers the world map rows, the seat and
  door rows, the AI guides and the heroes tips. The lean mirror was deleted afterwards; ux holds no mirror.

- Action tree: "Talk/Raise your hand", "Talk/Step away", "Talk/The X-card" (players) and "Party/Let a latecomer
  in", "Connection/Copy the join code" (DM) press ui_table's new buttons (SeatTools `Hand` / `Away` / `XCard`,
  DoorPanel `Door` / `CopyCode`; the lobby uses the same names). Where they aren't showing, the row opens its
  guide instead (`ActionSeed.press_or_guide`, `ring_or_guide`).
- Enemy AI (monster_ai): the panel registers its own 8 "Battle/Enemy AI: …" actions; the seed's "Battle/Enemy
  AI: Auto, Suggest or Manual" is ready and is replaced by the panel's while it exists. New guides
  `combat.ai_shield_question` ("Waiting for the hero's answer: Shield?", Show me rings `AiCastShield`) and
  `combat.ai_lair` ("lair actions: you play them"); `combat.other_reactions` and `combat.enemy_not_moving`
  updated. AiCastShield / AiTakeHit already had tooltips.
- Tests: `test_action_catalog.gd::test_seat_and_door_actions_press_the_real_buttons_or_explain`,
  `test_help.gd::test_the_enemy_ai_waiting_and_the_lair_have_guides`. Run 5 (06:17, filter
  `test_help|test_action_catalog|test_coach|test_tooltips|test_monster_ai_panel`): 44 passed, 0 failed.
  (mirror_test's "EXIT 139" is Godot crashing on quit after the summary line in every run; read the
  PASSED/FAILED line, not the exit code.)
- Sheet rolls (audit P0 2) fixed by sheet_ui at 06:20: the workaround tips in heroes.death_saves,
  heroes.short_rest, heroes.hit_dice and heroes.level_up_hp now describe the real wait ("Rolling on the DM's
  table…", "Finish the rest" / "Level up" wait for the dice). That closes section 3 of `help_heroes.md`.
  Tip text only; verified in run 8.

## Proposals for integration files (not ux's)

- `project.godot`: `[gui] timers/tooltip_delay_sec=0.3` (done by the orchestrator).
- `core/settings/data/controls.json`, group "Everywhere" (makes F1/F2 rebindable; the layer already reads
  `lantern_help` / `lantern_actions` and falls back to F1/F2):
  `{"key": "input/help", "label": "Help: find how to do anything", "default": "F1", "help": "Type what you want to do and get a short guide."}`
  `{"key": "input/actions", "label": "Everything you can do, by category", "default": "F2", "help": "Opens the action tree: every action sorted into branches."}`
