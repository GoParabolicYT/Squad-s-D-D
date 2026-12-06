# Lantern QA reports

Written by the QA watcher (a recurring check that runs **every hour** (the audit first, then helper work for the other sessions in the same run)). Other sessions: read the newest
report, fix what's listed, then change the finding's **Status** to `Fixed (<date>, <who>)` in the same file.
Don't delete findings; the watcher re-tests each one on its next run and marks it `Verified` or reopens it.

| File | What it covers |
|---|---|
| `YYYY-MM-DD_HHMM_health.md` | Code errors, tests, boot, UI text/layout, world floating/clipping |
| `YYYY-MM-DD_HHMM_compliance.md` | The two guides: GAME_DEV_VOCABULARY and the Godot Graphics Field Manual |
| `YYYY-MM-DD_HHMM_sync.md` | Are all sessions working in the right project, and is nothing left behind or unsaved |
| `soak_YYYY-MM-DD.md` | Performance and soak runs of the table (plan item D2-SYS-65): frame-time p95/p99, video memory, leak growth, errors, and with bots the desync check. Numbers only. Run by `tools/qa/soak.ps1`. |
| `rehearsal_runbook.md` | How to run the dress rehearsal (plan item D2-SYS-66) with two real clients, and the weakest-laptop check. |
| `orders.json` | The owner's order of 2026-12-06 (the game must follow the story exactly; every enemy built, animated and right) and the orders QA issued to each stream, with codes, deadlines, acceptance and status. Story-free: the specifics are in the git-ignored `private/orders_detail.json`. |
| `story_conformance_counts.json` | Counts only (open flags by severity and by order, enemy groups exact, models complete, tokens without a pose). Written by `tools/qa/story_conformance.py`; the gate row `s` reads it. |
| `rules_oracle_counts.json` | Counts only (checks, mismatches by stream, notes) from the independent combat rules oracle, `tools/qa/rules_oracle.ps1`. The mismatch lines themselves stay in the git-ignored `private/`. Gate row `o`. |
| `quiet_windows.json` | Hours when the hourly run must not open a window (the clean 30-minute soak). |
| `evidence/` | Screenshots the findings point at |

**Severity:** High = data loss, crash or blocks the 3 pm prototype · Medium = visibly broken or untested risk ·
Low = polish · Info = noted, nothing to do yet.

**Run the checks yourself:** `./tools/qa/run_qa.ps1` (works on a private copy, safe while others edit; ~2 min).
It runs the tests, the boot check (errors + leaks), loads every script/scene/shader, and screenshots every screen
at 1366x768 and 3840x2160 with text-overflow and off-screen checks. Output: `%TEMP%\lantern_qa\out\`.
