# Planner handoff (spoiler-free)

Written 2026-12-06 06:28. Story details are in the DM-only plan (campaign/plan/handoff/planner.md). Ids, owners and statuses only, plus generic titles where an item has a spoiler-free version.

- Tool: `python -I tools/story/plan_check.py --counts` (one JSON object of integers, P0-P3; days 1-3 + days 4+); `--plan first` for days 1-3 only; `--gaps P0` lists open ids.
- Next step: the owning streams close the open items below; the planner re-sweeps and rebuilds.

## Open days 1-3 system items (47 of 123 open)

| id | priority | status | owner | title |
|---|---|---|---|---|
| D2-SYS-40 | P0 | partial | audio | Audio in live play |
| D2-SYS-71 | P0 | none | audio | Creature voices and event sounds |
| D2-SYS-72 | P0 | partial | audio | Single source for place ambience |
| D2-SYS-12 | P0 | partial | battle | Class features in the attack flow |
| D2-SYS-13 | P0 | partial | battle | Spellcasting in combat |
| D2-SYS-53 | P0 | partial | battle | Dodge/Help/Hide states |
| D2-SYS-58 | P0 | partial | battle | Grapple and shove |
| D2-SYS-79 | P0 | partial | battle | Stand-ins in combat |
| D2-SYS-80 | P0 | partial | battle | Monster trait automation |
| D2-SYS-81 | P0 | partial | battle | Rules edges |
| D2-SYS-32 | P0 | partial | dice | Roll log panel |
| D2-SYS-06 | P0 | partial | heroes | Exhaustion levels with every effect |
| D2-SYS-09 | P0 | partial | heroes | Real player characters on full sheets |
| D2-SYS-46 | P0 | partial | heroes | Loot and inventory |
| D2-AI-02 | P0 | partial | monster_ai | Behaviour archetypes |
| D2-AI-04 | P0 | partial | monster_ai | Perception-aware targeting |
| D2-AI-07 | P0 | partial | monster_ai | Ambush reveal |
| D2-SYS-74 | P0 | none (blocks) | net | Large welcome messages |
| D2-SYS-76 | P0 | partial | net | Resume the table's working state |
| D2-SYS-65 | P0 | none | perf | Performance at the table |
| D2-SYS-29 | P0 | partial | phase1 | Declaration loop at the live table |
| D2-SYS-75 | P0 | partial | phase1 | Move the party between maps |
| D2-SYS-66 | P0 | none | qa | Dress rehearsal |
| D2-SYS-89 | P0 | none | qa | Full-party network test |
| D2-SYS-26 | P0 | partial | story | Custom and encounter tables |
| D2-SYS-36 | P0 | partial | story | Quests and notes |
| D2-SYS-77 | P0 | partial | story | Story sky defaults |
| D2-SYS-78 | P0 | none | story | Speak as an NPC |
| D2-SYS-90 | P0 | partial | story | Content import tests |
| D2-SYS-17 | P0 | partial (blocks) | table | Private data on the host PC; same build everywhere |
| D2-UI-01 | P0 | partial | ui_shell | Fast path to hosting |
| D2-UI-06 | P0 | partial | ui_shell | Cinematic bars |
| D2-SYS-88 | P0 | partial | ui_table | Sixth seat |
| D2-SYS-42 | P0 | partial | vfx | VFX at the live table |
| D2-SYS-54 | P1 | partial | battle | Cover from props |
| D2-SYS-61 | P1 | none | battle | Chase tracker |
| D2-SYS-85 | P1 | none | battle | Alarm and wake triggers |
| D3-SYS-02 | P1 | partial | battle | Alarm triggers and sleep |
| D3-SYS-03 | P1 | partial | battle | Stealth vs sentries |
| D3-SYS-05 | P1 | none | battle | Object and structure damage |
| D3-SYS-06 | P1 | partial | heroes | Milestone level-up |
| D3-SYS-07 | P1 | partial | heroes | Group payout |
| D2-SYS-84 | P1 | none | interiors | Traps in scene files |
| D3-AI-08 | P1 | partial | monster_ai | Boss phases and triggers |
| D2-SYS-91 | P1 | none | monsters | Monster portraits |
| D2-SYS-87 | P1 | partial | story | Scene run sheet |
| D3-SYS-13 | P2 | partial | battle | XP award |

## Open days 1-3 story-content items (counts only)

| stream | P0 | P1 | P2 |
|---|---|---|---|
| audio | 7 | 5 | 1 |
| battle | 8 | 7 | 1 |
| heroes | 3 | 5 | 2 |
| interiors | 5 | 4 | 1 |
| monsters | 4 | 3 | 0 |
| story | 6 | 8 | 4 |
| unassigned | 1 | 0 | 0 |
| world | 0 | 1 | 0 |

## Days 4+ open items per stream

| stream | P2 open | P3 open |
|---|---|---|
| audio | 12 | 17 |
| battle | 14 | 36 |
| heroes | 0 | 16 |
| interiors | 16 | 78 |
| monster_ai | 6 | 9 |
| monsters | 15 | 29 |
| perf | 1 | 2 |
| rules | 8 | 9 |
| story | 87 | 120 |
| table | 2 | 3 |
| ui_table | 2 | 7 |
| world | 21 | 38 |
