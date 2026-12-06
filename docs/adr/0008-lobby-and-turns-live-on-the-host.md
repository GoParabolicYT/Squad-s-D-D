# 0008. The lobby, turn declarations and hero sheets live on the DM's PC; each person gets their own view
*Status: Accepted · Date: 2026-12-06*

## Context
Real multiplayer arrived before the game-state spoiler firewall (MASTER_PLAN 3.7): every player's PC holds a full copy of the replicated game state. The lobby, though, carries things players must not have:
- the DM's notes and the DM-only setup choices (fudging, the story chapter);
- the join code and the people still waiting at the door;
- other people's private client ids and resume tokens;
- the X-card count;
- secret turn declarations ("I pocket the letter");
- other heroes' full sheets.

## Decision
The lobby (`core/lobby/table_lobby.gd`), turn declarations (`core/turns/turn_desk.gd`) and hero sheets (`core/heroes/hero_sheet.gd`) are **host-side desks**, not replicated state:
- **Pure rules, no networking.** Each desk is tested on its own. HostSession routes the `lobby` and `turn` messages to the desks.
- **One view per person.** After every change the host sends each person their own view (`view_for`): the DM and co-DMs see everything; a player sees only what TableSetup marks player-visible, their own hero in full and a glimpse of the others, their own declarations, and other players' public ones once approved.
- **Two ids per person.**
  - Their private client id (made on their PC; it identifies them for reconnecting) is never sent to anyone else.
  - Others see a public actor id derived from a hash of it, checked for uniqueness. A test caught two ids with the same tail colliding.
- **Settings are schema-driven.** One field list (`TableSetup`) drives the host screen, the live "Edit setup" dialog, validation, saving and the player view (each field's `players` flag). The "Our campaign" preset switches on the campaign layer's mechanics (MASTER_PLAN §6), with no story content.
- **Story data never ships.**
  - The story position (day, chapter) reads a private outline from `campaign/story_outline.json` (git-ignored), written by a spoiler-isolated helper.
  - Players see the day and whether the DM continues or starts over, never the chapter.
  - Chapter titles stay hidden even from the DM's picker until "Show details" is ticked, in case a player hosts a test table.

## Consequences
- **Leaks are tested at the byte level.** Tests scan every byte a player's socket receives for DM-only strings (`tests/unit/test_online.gd`), so the guarantee is checked on real traffic rather than on intentions.
- **Lobby data isn't in the undo history.** Lobby and turns are ephemeral session data; hero sheets and setup are saved with the table profile on the DM's PC (`TableProfiles`), and a player keeps a copy of their own hero in `characters/`.
- **The game-state firewall stays separate.** When 3.7 lands (`core/net/visibility.gd`, the net stream), approved turns may also become game events. The desks stay separate because the DM must answer a declaration before it happens.
