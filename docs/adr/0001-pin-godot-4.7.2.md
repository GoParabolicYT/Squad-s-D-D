# 0001. Pin Godot 4.7.2-stable
*Status: Accepted · Date: 2026-12-05*

## Context
Engine upgrades change rendering, import and GDScript behaviour. Upgrading in the middle of a phase mixes engine problems into feature work.

## Decision
Lantern is built and tested on **Godot 4.7.2-stable** (Forward+). The pin lives in `AppInfo.ENGINE_PIN`. At startup the app logs a warning when it runs on a different engine version. Upgrades happen only **between** phases, on their own branch, with the full test suite and a visual check of the showcase.

## Consequences
- Everyone (and CI later) uses the same binary: `Godot_v4.7.2-stable_win64` (the `_console` build for headless runs).
- 4.7 features we rely on: typed dictionaries, `Logger` / `OS.add_logger`, per-folder GDScript warning rules, viewport `oversampling_override`.
- A newer engine must earn its upgrade with a reason written in a new record.
