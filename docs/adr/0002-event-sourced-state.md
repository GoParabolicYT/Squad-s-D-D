# 0002. Event-sourced state: Command → Event → Reducer
*Status: Accepted · Date: 2026-12-05*

## Context
The plan's top pillars are "never lose anything" and "nothing is final" (undo everywhere), plus a host-authoritative network where players only receive what their character can know. Saving, undo, rewind, sync and session recaps all need the same thing: an exact record of what changed.

## Decision
- A **Command** is a request (`demo.counter.add {amount: 5}`). Only the host runs commands.
- A command handler validates it against the state and the sender's role, then returns **event specs**. It reads the state but never changes it, and gets the clock from `CommandContext`, never from `Time`.
- An **Event** is a fact with a sequence number, actor, role and transaction id. Events are permanent: undo appends compensating events and never deletes history.
- A **reducer** applies one event to the state (a JSON-shaped `Dictionary`) and returns the paths it changed (`demo/counter`). Reducers are deterministic: no clock, no randomness, no files, no autoloads. Replaying the same events on the same starting state always gives the same state; a test checks this.
- `StateStore` runs the loop. An optional **journal** callable runs *before* the state changes (write-ahead); if it fails, nothing is applied. Phase 2 plugs the on-disk journal in there.
- **Undo** is a built-in command (`core.undo` / `core.redo`). Every invertible event type registers an inverse. The DM can undo the latest action at the table; a player can undo their own latest action until the DM acts after it.
- The DM's own UI is a client connected over a **loopback transport**, so there is one code path, not a local fast path plus a network path.

## Consequences
- One mechanism provides saves (Phase 2), sync (Phase 3), undo, rewind and recaps.
- Every feature costs a little ceremony: a handler, a reducer and (to be undoable) an inverse. Modules keep that in one file per feature.
- Event types are a public format once saves exist: renaming one needs a migration (Phase 2.8).
