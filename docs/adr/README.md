# Architecture decision records

Short notes on decisions that would be expensive to reverse: what we chose, why, and what we gave up. Add one whenever a "locked decision" in the [master plan](../MASTER_PLAN.md) changes or a new one is made. Never edit an accepted record's decision; supersede it with a new one.

| # | Decision | Status |
|---|---|---|
| [0001](0001-pin-godot-4.7.2.md) | Pin Godot 4.7.2-stable | Accepted |
| [0002](0002-event-sourced-state.md) | Event-sourced state: Command → Event → Reducer | Accepted |
| [0003](0003-in-house-test-runner.md) | In-house headless test runner instead of GUT | Accepted (amends the plan) |
| [0004](0004-branch-per-phase.md) | One git branch per phase | Accepted |
| [0005](0005-json-wire-format.md) | JSON on the wire and on disk, never Godot binary variants | Accepted |
| [0006](0006-no-self-type-checks.md) | No runtime type checks against a script's own class (4.7.2 exit leak) | Accepted |
| [0007](0007-self-hosted-no-third-party.md) | Fully self-hosted: the DM's PC is the server, join by code, no third parties, own installer | Accepted (replaces the relay default) |

## Template

```markdown
# NNNN. Title
*Status: Proposed | Accepted | Superseded by NNNN · Date: YYYY-MM-DD*

## Context
What problem, what constraints.

## Decision
What we do.

## Consequences
What gets easier, what gets harder, what we'd watch for.
```
