# 0006. No runtime type checks against a script's own class
*Status: Accepted · Date: 2026-12-05*

## Context
Once the `Store` and `Net` autoloads were both running, every quit printed "7 ObjectDB instances were leaked at exit" and "resources still in use". The leaked scripts were `result.gd`, `game_event.gd`, `ids.gd` and `command.gd`; with every autoload, 17 objects leaked. The output looked like a failure and would hide real leaks later.

Bisecting a copy of the project traced the trigger to one line in `loopback_transport.gd`:

```gdscript
return ref.get_ref() as LoopbackTransport   # inside loopback_transport.gd
```

In Godot 4.7.2, any *runtime* type check against the script's own class leaks it at exit, together with the scripts it was compiled alongside. That covers:
- `x as MyClass` and `x is MyClass` inside my_class.gd;
- a `var v: MyClass = <Variant>` assignment there;
- `Array[MyClass]` / `Dictionary[..., MyClass]` there.

These don't leak:
- `MyClass.new()`;
- return types filled from a statically typed value;
- parameters typed `MyClass`;
- checks against a parent class.

`log_service.gd` had the same pattern: its inner logger did `get_ref() as LogService`.

## Decision
A script never type-checks a value against its own class at runtime. When an object needs to reach another instance of its own class, it holds plain data instead:
- loopback ends share their inbox Arrays;
- the logger holds a `LogBuffer`, not the `LogService`.

`tests/unit/test_conventions.gd` scans `core/`, `services/` and `ui/` and fails on the pattern.

## Consequences
- Clean exits: a leak warning now means a real leak.
- Some designs take a small detour. Holding shared data instead of the other object also removes reference cycles, so the detour is usually better design anyway.
- Re-check this when moving past 4.7.2. If the engine fixes it, supersede this record and drop the test.

## Follow-up (2026-12-05): a second form, and a gate that catches any form
Building the app shell found another trigger. `placeholder_screen.gd` had a static factory, `make() -> Screen`, that did `var s := PlaceholderScreen.new()` and returned it as the parent type. Loading that script alone was clean. Once `app.gd` referred to `PlaceholderScreen`, the same core scripts leaked at exit (`result.gd`, `game_event.gd`, `ids.gd`, `command.gd`, plus the `Crypto` in `Ids`).
- Fix: screens take their data through the Router's default params, so no screen builds itself.
- `ConfirmDialog.ask() -> ConfirmDialog` and `InviteCode.create() -> Result` still construct their own class, and the full app exits cleanly with them.

Patterns can't be listed exhaustively, so `tools/test.ps1` now:
- fails whenever Godot reports leaks at exit, in the test run or in a 180-frame headless boot of the real app;
- fails if that boot logs any error.

The regex test stays as the fast, specific check. The leak gate is the safety net.

## Second follow-up (2026-12-06): the static-factory form, found by bisecting the boot
Once several streams' modules and screens were compiled together, the app leaked at exit again: about 40 scripts, among them `result.gd`, `command.gd`, `state_store.gd`, the table and story modules, `table_setup.gd` and `hero_sheet.gd`. It happened even with zero tests run.

How it was bisected:
- **Autoloads were ruled out.** An empty main scene with the same autoloads exits clean.
- **The trigger was in the routes.** `app.gd` with only the menu route exits clean. Adding the table, lobby *or* settings route leaks.
- **The common factor** of those three screens was `ConfirmDialog.ask()`: a static function in `confirm_dialog.gd` that builds its own class, while `ConfirmDialog` extends another script class (`Modal`). That's the same shape as the `PlaceholderScreen.make()` case above (`extends Screen`).
- **Static self-factories in scripts that extend a built-in class are unaffected.** `Result.success()` and `Command.create()` are examples.

Fix: the factory moved to its own helper, `Confirm.ask()` in `ui/widgets/confirm.gd`. `tests/unit/test_conventions.gd` now flags any script that extends a script class and constructs itself inside a static function.
