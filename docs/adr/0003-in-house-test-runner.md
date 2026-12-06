# 0003. In-house headless test runner instead of GUT
*Status: Accepted (amends the master plan's "Tests: GUT") · Date: 2026-12-05*

## Context
The plan named GUT. GUT is a large third-party addon that has to be downloaded and kept in step with each engine version. Our strict typing (untyped code is an error) and the 4.7 pin make that friction. Most of Lantern's tests are pure logic: rules math, the event loop, saves.

## Decision
A small runner in `tests/framework/` (about 250 lines):
- discovers `tests/**/test_*.gd`, runs every `test_*` method, and supports `before_each` / `after_each` and `await`;
- gives `TestCase` assertions that print readable failures;
- treats any engine or script error logged during a test as a failure, caught through Godot's `Logger`;
- exits with code 0 or 1 for scripts and CI.

Run it with `tools/test.ps1` (`-Filter <text>` for a subset). Tests run under `--profile=test`, so they never touch the real settings or logs. Visual checks use the Godot Playtest Kit separately.

## Consequences
- No download, no version drift, fully typed.
- No GUT extras (doubles, parameterised tests, its GUI). Add helpers to `TestCase` as real tests need them.
- If the suite outgrows it, GUT can be adopted later; the test files are plain classes with `test_*` methods, close to GUT's shape.
