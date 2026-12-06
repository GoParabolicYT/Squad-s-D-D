# docs/data: Lantern as data

Small JSON files that hold the project's facts, so people and helpers stay consistent and can read one short file instead of the whole repository. The prose docs explain the *why*; these files are the *what*.

| File | What it holds | Kept up to date by |
|---|---|---|
| [project.json](project.json) | Identity, the user's brief, locked decisions, commands, contributor rules, spoiler and backup rules | Hand, when a decision changes (plus an ADR) |
| [phases.json](phases.json) | Every phase and step with status, the prototype cut, done-when, and each phase's gate results | Hand, as steps land and gates pass |
| [ownership.json](ownership.json) | Which work stream may edit which paths; the integration files | Hand, when a stream starts or ends |
| [code_map.json](code_map.json) | Every class, script, scene, autoload and test, with public signatures | **Generated**: `python tools/dev/build_code_map.py` |
| [art_direction.json](art_direction.json) | Environment defaults, quality tiers, budgets, style presets, regional lighting, VFX contract | Hand, alongside docs/ART_DIRECTION.md |
| [quality_gate.json](quality_gate.json) | The checklist every phase passes before commit and backup | Hand |
| [context_index.json](context_index.json) | Per topic: which file to read first | Hand, when a new area appears |

Each feature area keeps its own data next to its code, e.g.:
- `world/iknoxia.json` and `world/data/`;
- `assets/audio/audio_catalog.json`;
- `content/schemas/`;
- `core/dice/schemas/` and `game/dice/data/`;
- `core/save/schemas/`.

The private campaign data lives only in the git-ignored `campaign/` folder.
