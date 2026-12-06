# Lantern QA reports

Written by the QA watcher (a recurring check that runs **every hour** (the audit first, then helper work for the other sessions in the same run)). Other sessions: read the newest
report, fix what's listed, then change the finding's **Status** to `Fixed (<date>, <who>)` in the same file.
Don't delete findings; the watcher re-tests each one on its next run and marks it `Verified` or reopens it.

| File | What it covers |
|---|---|
| `YYYY-MM-DD_HHMM_health.md` | Code errors, tests, boot, UI text/layout, world floating/clipping |
| `YYYY-MM-DD_HHMM_compliance.md` | The two guides: GAME_DEV_VOCABULARY and the Godot Graphics Field Manual |
| `YYYY-MM-DD_HHMM_sync.md` | Are all sessions working in the right project, and is nothing left behind or unsaved |
| `evidence/` | Screenshots the findings point at |

**Severity:** High = data loss, crash or blocks the 3 pm prototype · Medium = visibly broken or untested risk ·
Low = polish · Info = noted, nothing to do yet.

**Run the checks yourself:** `./tools/qa/run_qa.ps1` (works on a private copy, safe while others edit; ~2 min).
It runs the tests, the boot check (errors + leaks), loads every script/scene/shader, and screenshots every screen
at 1366x768 and 3840x2160 with text-overflow and off-screen checks. Output: `%TEMP%\lantern_qa\out\`.
