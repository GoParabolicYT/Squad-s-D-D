# Dress rehearsal: how to run it (plan item D2-SYS-66)

The rehearsal plays the scripted run of day 2 and day 3 from start to finish, twice:

1. **Loopback with bots** (QA runs this alone on one PC): the DM's window plus headless bot players over real UDP.
   `tools/qa/soak.ps1 -Bots 4 -Target net -Quick` covers joining by code, seats, moves through the real host, one
   player dropping and coming back to the same seat, and a checksum of the party on every client. It does not cover
   the story steps: those need a person at the DM's controls.
2. **Over the internet with two real clients** (needs the DM and two friends, on their own PCs, about 45 minutes).
   This page is the script for that run.

The step list and what each step needs are in the git-ignored `docs/qa/private/rehearsal_matrix.md` (step titles
mention the campaign, so they never go in a committed file). `python -I tools/qa/rehearsal_matrix.py` prints the counts:
how many steps could be tried yet. **Do not start the internet run while fewer than 5 of 10 steps show BUILT**: a step
that needs an unbuilt item only produces a long list of known gaps.

## Before anybody joins

- [ ] The same build on every PC (plan item D2-SYS-17): the DM's PC and both friends' PCs show the same version line in the F3
      diagnostics ("Lantern 0.1.0 (...) on Godot ...").
- [ ] The campaign files exist on the DM's PC only. The friends' PCs have no `campaign` folder (the installer never ships it).
- [ ] The DM hosts from **Campaigns, Continue** (not a fresh table), picks the chapter, and shares the invite code. The host
      card must show how the table is reachable (a router door opened, or "this PC only"). For friends over the internet the
      reach line has to say the table is reachable from the internet; if it does not, stop and fix that first.
- [ ] Everyone presses **F3** once: the overlay shows frame rate, draw calls and network traffic. Leave it on.
- [ ] Close every other program that uses the GPU or the network on all three PCs (video calls are fine if nothing else runs).

## During the run

For each step the DM does what the script says and **all three people** answer the same two questions:

- Did I see what I should see? (the DM's list for the step is the "What each step must show" section of the private matrix)
- Did I see anything I should NOT see? (hidden monsters, DM-only notes, other players' private handouts; any leak is a High finding)

Write down, per step: PASS or FAIL, the clock time, what happened, the lowest frame rate you noticed on the F3 line,
and any red message. A step is a FAIL when something the step needs does not work, even if the run can go on.

When something breaks:

1. Note the step number and the time.
2. Press **F3**, then the copy button: the diagnostics report goes to the clipboard. Paste it into the notes.
3. Carry on with the next step if you can; if the table is stuck, the DM closes it and reopens with Continue (that is step 10
   anyway, so the result counts).

## After the run

Give the notes to QA. QA writes each step's result into `docs/qa/private/rehearsal_runs.json`, routes every FAIL to the
stream that owns the blocking item (the matrix names it), and the next hourly gate shows the live counts in row `r`.

## Weakest-laptop check (plan item D2-SYS-65)

On the weakest laptop, with nothing else open: `powershell ./tools/qa/soak.ps1 -Quick -Tier low -Target screen`.
It takes about 5 minutes and prints PASS or FAIL against 30 fps at the Low tier. Send QA the printed lines.
