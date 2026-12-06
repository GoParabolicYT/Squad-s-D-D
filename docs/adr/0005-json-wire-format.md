# 0005. JSON on the wire and on disk, never Godot binary variants
*Status: Accepted · Date: 2026-12-05*

## Context
Godot can serialize anything with `var_to_bytes` or `.tres`/`.res` files, but those formats can carry objects and scripts. A hostile peer or a tampered save file could then run code on the DM's machine. Godot's JSON parser also returns every number as a float (`3` → `3.0`) and loses digits past 2^53.

## Decision
- Network messages are JSON objects (`Envelope`: `{"v", "kind", "body"}`), size-capped before parsing.
- Saves and settings are JSON written through `AtomicFile` (temp file, flush, rename).
- `JsonUtil.parse` turns whole numbers back into ints. Ids and anything that may exceed 2^53 are strings.
- `JsonUtil.stringify` sorts keys, so the same data always gives the same text (stable diffs, and hashes in Phase 2).
- The **actor** of a command is taken from the connection it arrived on, never from the message.

## Consequences
- Slightly larger messages than binary. Phase 3 can compress envelopes if bandwidth matters.
- A field meant as a float that happens to be whole (`1.0`) comes back as an int: code reading floats must accept ints (`float(x)`).
