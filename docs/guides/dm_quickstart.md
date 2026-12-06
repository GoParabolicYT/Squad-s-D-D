# Lantern quick start: the DM

You host the game: your PC is the server, and friends connect straight to it with a join code. No accounts, no outside servers. Voice stays in Discord.

## Install

1. Run **Lantern_Setup_0.1.0.exe**. If Windows says **Windows protected your PC**, click **More info**, then **Run anyway** (the installer isn't signed yet).
2. It installs for your Windows user only, with no administrator rights, into `%LOCALAPPDATA%\Programs\Lantern`, adds a Start menu entry **Lantern** and offers a desktop shortcut.
3. Tick **Allow Lantern through Windows Firewall**. Windows asks for administrator permission once and adds a firewall rule named **Lantern**. You need this: your players connect to your PC.
4. Skipped it, or said no? The first time you host, Windows shows its own **Allow access** prompt: tick both **Private** and **Public** networks, then click **Allow**. (Or later: open the Lantern folder, right-click **lantern_firewall.cmd** and choose **Run as administrator**.)

Send your players the same installer (and any **Lantern_Setup_0.1.0-1.bin**, **-2.bin**… files that came with it: they belong in the same folder); they don't need the firewall option.

Uninstalling (Windows **Settings > Apps > Lantern > Uninstall**, or **Uninstall Lantern** in the Start menu) removes the program but keeps saves, campaigns, characters and settings in `%APPDATA%\Lantern`. Reinstalling picks them up again. The uninstaller also offers to remove the firewall rule; it asks first and needs administrator permission.

## Host a campaign

1. On the main menu, click **Host a game**. The **Campaigns** screen opens.
2. The first time, click **Create your first campaign** (later: **New campaign** in the top bar). Type a name, pick the **Rules**, click **Create**.
3. Click **Open** on the campaign's row. Next time, the main menu's **Continue** button does this in one click.
4. The **Host a game** screen opens. **Your tables** lists tables you've hosted before; under **Start something new**, pick a starting point such as **Standard 5e (2014)** or **One-shot**.
5. The tabs (**Story**, **Table**, **Seats**, **Rules**, **At the table**, **Campaign**, **Safety**, **Connection**) hold every choice. All have sensible defaults, so you can skip them.
6. Click **Host this table**. Lantern asks **Where does tonight's story start?**: continue or start over, the day and the chapter. Players learn whether you continue and the day, never the chapter. Click **Host this table** again.

If Lantern says no campaign is open, choose **Pick a campaign**, or nothing from tonight is saved.

## Load the DM pack

Your private campaign data is never in the installer everyone gets. It comes as a separate file named like **Lantern_DM_Pack_2026-12-06.lanterndm**, from whoever builds Lantern. Keep it to yourself: don't post it in Discord or pass it to players.

1. Main menu > **Host a game** opens the **Campaigns** screen.
2. In the top bar, click **Load DM campaign pack…** and pick the `.lanterndm` file.
3. Lantern checks the file first (a real Lantern DM pack, not too large, no unsafe paths), unpacks it into your own Lantern folder and shows a short result with the number of files loaded.
4. If the world map was already open, restart Lantern.

A newer pack later? Load it the same way: it replaces the old data and keeps the previous copy as a backup. The button only appears on your Campaigns screen; it's hidden while this PC is connected to someone else's table as a player.

## Open the table (join code, seats)

After **Host this table**, the **Lobby** opens.

The join code in short: copy the invite from the lobby; friends paste it into **Join a game**; a friend with a reserved seat is seated by name; with **Let people in myself** on, newcomers wait at the door for you. **New code** replaces the code for newcomers.

1. On the **Invite your friends** card, press **Copy invite** (install steps plus the code) or **Copy code**, and paste it into Discord.
2. Below the code, Lantern says who can reach you. It asks your router to open the port by itself; "Your router opened the door: friends anywhere can join with your code." is what you want. When a friend joins from the internet, a tick appears.
3. If only your home network can join, press **Connection help**. Lantern uses **UDP port 24850**: forward it to this PC in your router's settings if the router didn't. Only change the port (**Edit setup > Connection > Port**) if another program uses it.
4. **New code** makes a fresh code. The old one stops working for newcomers; people already in stay.

Seats and heroes:

- Under **Edit setup > Seats**, **+ Add a seat** reserves a seat: the character's name and the player's name in Lantern. A friend who joins with that exact name is seated automatically.
- **Cast the party** shows every hero. **Heroes are: Picked by players / Given by me** decides who chooses. Click a hero card to pick who plays them, or drag a player onto a hero (card to card swaps them). **Deal heroes** gives everyone without a hero a free one. **More** has **Clear every hero** and **Start everyone over with fresh sheets…**.
- In a hero's menu, **Tonight, if their player isn't here** sets a stand-in: nobody, **Me, the DM**, or another player.
- **Who can join**: **Let people in myself** (newcomers wait **At the door** until you press **Let in** or **Turn away**), **Latecomers can join**, **Spectators can watch**, and **Player seats**.
- **At the table** lists everyone; the menu beside each person gives a hero, a role (co-DM, spectator) or removes them. **Add a test player** shows you a player's view.

Safety: **Edit setup > Safety** holds lines, veils, content notes, the **X-card**, open door, and stars and wishes. When someone taps the X-card you get a message saying so, never who.

## Prep vs live (the table phases)

The badge at the top right of the lobby shows the phase; every player sees it.

- **Gathering**: everyone is in the lobby. **Ready check** asks players to press Ready; **Run the session** counts them.
- **Setting the scene**: players are at the table but see "The DM is setting the scene…" instead of the table; they can still read their sheets. Use **Start with the map hidden…** in the lobby, or **Set the scene** in the table's top bar (with an optional note). Press **Reveal the scene** when ready.
- **In session**: press **Start the session** (if someone isn't ready, Lantern asks **Start anyway?**). Everyone moves to the table.
- **On a break**: the table shows "Break · back in N min". A break button on the table screen is coming; it isn't there yet.

To return to the lobby, press Esc at the table and choose **Back to the lobby**; everyone comes with you. **Leave** in the lobby stops hosting; your table setup is saved for next time.

## Run a fight

Today this means turn declarations and rolls. **Edit setup > At the table > Players declare their turn for your approval** can be **Always**, **Only on their turn in combat**, or **Off**.

At the table, on the **Declared turns** card:

1. Switch **Combat** on and set **Whose turn:** to the player who's up; only they can send a turn. Set it back to **Anyone (out of combat)** afterwards.
2. Each plan arrives as a card with its steps and any turn-budget warnings. Add an optional note, then:
   - **Just do it**: it happens as declared.
   - **Change…**: edit the steps, then **Approve my version**.
   - **Roll for it…**: pick the **Check**, a **DC** (secret unless you untick **Keep the DC secret**) and any advantage, then **Ask for the roll**. Their sheet's bonus is added. **Contested…** rolls the opponent's side secretly on your PC.
   - **Clarify** sends it back, **Can't** declines, **Hold** parks it, **Let it ride** reuses their last roll.
3. After the roll, choose **Success** or **Failure**. When it has played out, press **Done: it happened**.

**Play a hero** lets you declare for any hero, such as an absent player's. **Undo** and **Redo** in the top bar take back the last action.

Coming, not there yet: the battle screen (initiative order, monster stat blocks, damage and conditions) and the 3D map are built but not yet connected to the table; the **Counter** card at the table stands in for them. Until then, track initiative and hit points as you do today and step through the order with **Whose turn:**.

## Find things, undo and delete

- **F1** (or **?**, bottom left) opens **Help**: type what you want to do, then **Show me** or **Do it**. **F2** (or **☰**) opens the action tree, with search. Esc closes either.
- **Undo** and **Redo** in the top bar take back and replay actions at the table, whoever made them (up to 25 steps). As DM you can undo the latest action.
- **Delete** on a campaign's row moves it to Lantern's trash, and the message that follows has **Undo**. Nothing is removed at once.

## Fix it (the problems you can hit)

**Fix it ▾** sits in the join box, the lobby and the pause menu. It lists the problems for your side and a **Fix it** button where Lantern can fix one itself; otherwise it names the one step only you can take. On your side: **Can't host** (check the firewall step above), **Firewall**, **Lag**, **Out of sync**, **Wrong version** and **Lost connection**. **Connection help** in the lobby runs the full check.

## Backups and the Time Machine

- There's no Save button: everything is saved as you play. Backups are made every 60 minutes while you play and when a session ends; the last 30 are kept.
- **Backups…** (Campaigns top bar) changes **Back up every (minutes)** and **Backups to keep per campaign**, and sets a **Mirror folder** (**Choose…**), such as a OneDrive, Google Drive or Dropbox folder, for a copy off this PC.
- **Export…** saves a campaign as a `.lantern` file; **Import…** adds one back. **Duplicate** copies it. **Delete** moves it to Lantern's trash, with **Undo** in the message.
- **Time Machine** (on each campaign's row) lists every session, checkpoint and action under **History**. Click a moment to see the table as it was.
  - **Restore to this moment** starts a new timeline from there. Nothing is deleted: the **Timeline** menu switches back, and the message has **Undo**.
  - **Name a checkpoint here…** bookmarks a moment for later.
- If Lantern ever closes unexpectedly, **Open** recovers anything unfinished first.
