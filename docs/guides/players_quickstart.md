# Lantern quick start: players

Lantern is our table for heroes, turns and dice. Voice stays in Discord. From your DM you need two things: the installer and a join code.

## Install

1. Double-click **Lantern_Setup_0.1.0.exe** (your DM has it). If it came with files like **Lantern_Setup_0.1.0-1.bin**, keep them in the same folder.
2. If Windows says **Windows protected your PC**, click **More info**, then **Run anyway**. That's expected: the installer isn't signed yet.
3. Click through. No administrator rights needed. Leave **Allow Lantern through Windows Firewall** unticked: only the DM needs it.
4. Open **Lantern** from the Start menu.

Uninstalling keeps your characters and settings; a reinstall picks them up again.

## Join with the DM's code

1. Copy the code the DM posts in Discord. It looks like `235G-0W87-9H0M-WN10`.
2. Click **Join a game**. The box fills itself from your clipboard, or press **Paste**. You'll see "The code checks out."
3. Under **Your name**, type the name the DM expects: a seat reserved for that name comes with your hero.
4. Click **Join the table**. You may wait "at the door" until the DM lets you in. Then the **Lobby** opens.

Next time, **Rejoin** on the Join screen reuses the code that worked. The code is your table's address: if the DM presses **New code**, ask for the new one.

## Pick your hero

- Click a hero marked **Free** to take them. **Free · ask the DM** means clicking sends the DM a request instead.
- Click your own hero, or **Open my sheet**, to see your character sheet.
- On the **You** card, press **I'm ready**. **Raise hand** gets the DM's attention.

When the DM starts, you move to the table automatically. "The DM is setting the scene…" means hang on until they reveal it.

## Declare and roll

At the table, use the **Your turn** panel:

1. Write one line on how you approach it, then add steps: **+ Move**, **+ Action**, **+ Bonus**, **+ Say**, **+ Other**.
2. Something secret? Tick **Only the DM sees this**.
3. Press **Send to the DM**. The answer appears underneath: approved, changed, "rethink it", or declined.
4. If the DM asks for a check, a big **Roll** button appears. Press it. Your PC adds its own random value, so nobody picks the result.

In combat you can plan ahead, but you can only send on your turn.

## The safety tools

- The lobby's **Safety** tab lists the table's lines and veils; content notes are on the **Tonight** tab.
- **X-card** (on your **You** card): tap it whenever something isn't OK. The DM learns someone tapped it, never who. No explanation needed. For now it's only in the lobby (a table-screen button is coming), so mid-scene a private message to the DM works too.
- **Step away** marks you as away; your seat is kept.

## Fix it ▾ (the button that fixes things)

**Fix it ▾** sits in the Join box, the lobby and the pause menu. Open it when something seems wrong: it lists what might be wrong where you are. A **Fix it** button runs a fix Lantern can do itself; otherwise it tells you the one step only you can take. The problems it knows about:

- **Can't join**: the code didn't connect. Check it with the DM.
- **Stuck in the lobby**: the table is waiting, or the connection stalled.
- **Lag**: your connection is slow; Lantern shows the delay.
- **Out of sync**: your table and the DM's table disagree. Lantern asks for a fresh copy.
- **Wrong version**: your Lantern and the DM's are different. Use the same installer as the DM.
- **Firewall**: Windows is blocking Lantern. Allow it when Windows asks.
- **Lost connection**: you dropped off. Lantern tries to reconnect you.

## F1 and F2: finding things

- **F1** (or the **?** button, bottom left) opens **Help**. Type what you want to do; Help can show you where it is (**Show me**) or do it for you (**Do it**).
- **F2** (or the **☰** button) opens the action tree: every action sorted into groups, with search. Esc closes it.

## Undo and Redo

**Undo** and **Redo** in the top bar take back and replay actions (up to 25 steps). As a player you can undo your own latest action, until the DM acts after it.

## Your characters and settings

Your characters and settings live in Lantern's own folder, `%APPDATA%\Lantern`, not in the program folder. Uninstalling leaves them there, so a reinstall picks them up again.

## If joining fails

Lantern says why and shows **Open Connection Doctor**. Click it. It checks the code, your network and whether the DM's PC answers, marking each step PASSED, WARNING or FAILED with a **How to fix** note. Press **Copy report** and paste it to your DM. Usual causes: the DM isn't hosting yet, or pressed **New code** (ask for the new one).
