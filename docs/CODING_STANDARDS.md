# Coding standards

Lantern is typed GDScript on Godot 4.7.2. The rules below keep a large codebase predictable for whoever picks it up next.

## Typing (enforced)
- `untyped_declaration` is an **error** in `project.godot`. Every variable, parameter, return value, lambda and loop variable has a type (or is inferred with `:=` from something typed).
  ```gdscript
  for key: String in dict:            # loop variables over Dictionaries/untyped Arrays need a type
  arr.sort_custom(func(a: int, b: int) -> bool: return a < b)
  ```
- The `unsafe_*` warnings are on as warnings. Prefer typed access: `var hp: int = d.get("hp", 0)` over `d.hp`.
- Use typed collections where the element type is known: `Array[GameEvent]`, `Dictionary[StringName, Callable]`.

## Names
- `class_name` on every reusable class in `core/`, `ui/` and `tests/framework/`. Autoload scripts have their own `class_name` (`SettingsService`) that differs from the autoload name (`Settings`).
- Signals are past tense: `changed`, `events_applied`, `rejected`. Requests are verbs on methods: `send()`, `undo()`.
- Command and event types are namespaced strings: `feature.noun.verb` for commands (`demo.counter.add`), `feature.noun.past_tense` for events (`demo.counter.changed`).
- Files are `snake_case.gd`; classes are `PascalCase`.

## Layers
| Folder | May use | Must not use |
|---|---|---|
| `core/` | other `core/` classes, `RefCounted`, engine singletons for math, time and files | Nodes, the scene tree, autoloads, UI |
| `services/` | `core/`, other services | screens |
| `ui/`, `game/` | services, `core/` | each other's internals (use `Bus` signals) |
| `tests/` | everything | the real user folder (tests run under `--profile=test`) |

- Reducers are deterministic: no clock, no randomness, no I/O, no autoloads (ADR 0002).
- Command handlers read the state and never change it. Time and ids come from `CommandContext`.

## Errors and text
- Functions that can fail return `Result`. Messages are plain English for the person at the table: say what happened and what to do next. Codes (`&"too_high"`) are for logic and tests.
- Never show raw engine errors to users. Log them (`Log.error`), and show a friendly message.
- Never load `.tres`/`.res` files from outside the project, and never `var_to_bytes` network data (ADR 0005).

## Comments
- `##` doc comments on every class and on public methods whose purpose isn't obvious from the name.
- Comments explain **why**, not what. Point to the plan step (`Phase 2.3`) where future work plugs in.

## Tests
- Every `core/` class has tests in `tests/unit/test_<name>.gd`. Bugs get a regression test first.
- Run `tools/test.ps1` before every commit. A test fails if it logs any engine error.

## Spoilers
No campaign names, places, plot or DM notes anywhere in the repository: not in code, tests, sample data, comments or commit messages. Use generic examples ("the goblin", "Before the vault door").
