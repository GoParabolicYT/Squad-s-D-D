# 0004. One git branch per phase
*Status: Accepted · Date: 2026-12-05*

## Context
Each phase ends with exit criteria ("Done when"). Work-in-progress shouldn't reach `main` before those pass.

## Decision
- Phase work happens on `phase-<n>-<name>` (e.g. `phase-1-bedrock`). It is pushed to GitHub as a backup.
- It merges into `main` when the phase's "Done when" list passes: tests green, the visual check done, and the phase map updated.
- Fixes to an already-merged phase go on a short `fix/<topic>` branch.
- Commits use the GitHub noreply address; the repository is public, so no personal details and no campaign content.

## Consequences
`main` always has a working, tested app. Phases that overlap (asset work during code phases) still merge cleanly because each phase owns its folders.
