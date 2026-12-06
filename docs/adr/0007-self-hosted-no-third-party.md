# 0007. Fully self-hosted: the DM's PC is the server, no third parties, own installer
*Status: Accepted · Date: 2026-12-05 · Replaces the "Relay (room code)" default in the master plan*

## Context
Lantern is for one small group of friends who play D&D 5e remotely, with voice on Discord. The group's brief (2026-12-05):
- the DM makes a server that everyone else joins;
- the game has its own installer;
- Lantern is completely independent of any third-party server or platform;
- connecting to the DM is very easy: the lobby generates a join code, and a friend who has just installed the game pastes it into a clearly shown Join area.

The plan's earlier default was a room-code relay on a free serverless host (Cloudflare Workers), plus Discord webhooks and Rich Presence. Each of those is a third-party service that can change its terms, go down, or be switched off, and the relay would carry the table's traffic.

## Decision
**Networking.**
- The DM's PC runs the server: ENet over UDP, IPv4 and IPv6, encrypted with DTLS using a key the DM's PC generates itself.
- On Host, Lantern asks the DM's own router to forward the port (UPnP, Godot's built-in `UPNP` class; it talks only to the router in the DM's house) and reads the public address from it.
- If that fails, Lantern explains why in plain words, with a port-forwarding guide and a local "connection doctor".
- There is no relay, STUN service, matchmaking server, account system or telemetry. The only machines involved are the players' PCs, the DM's PC and the DM's router.

**Joining.** The DM's lobby shows a **join code**: Crockford base32, groups of four, for example `235G-0W87-9H0M-WN10`. The code packs:
- a version and flags byte;
- the DM's address (4 bytes for IPv4, 16 for IPv6);
- the port, only when it isn't the default;
- a 4-byte join secret;
- a CRC-8 check byte.

The Join screen:
- accepts the code in any case, with or without spaces and dashes, and with the look-alike characters O/0 and I/L/1;
- finds the code inside a whole pasted invite message;
- fills itself from the clipboard;
- rejects typos through the check byte before connecting.

`core/net/invite_code.gd` implements the format, and `tests/unit/test_invite_code.gd` tests it.

**Discord.** Voice stays on Discord, but Lantern has no Discord integration: no SDK, no webhook, no Rich Presence. "Copy invite" and "Copy recap" put plain text on the clipboard.

**Distribution.**
- Lantern ships as its own Windows installer, built offline with Inno Setup from the Godot export.
- The installer installs per-user, adds the shortcuts and the firewall rule, and upgrades in place.
- There is no store, launcher or update server. The version handshake tells a player when the DM has a newer installer, and the DM hands it out.

**Rules.** Standard D&D 5e (SRD 5.1 and 5.2.1) with every rule customisable per campaign. This is unchanged and repeated here because it belongs to the same brief.

## Consequences
- **Easier:**
  - nothing to pay for, sign up for or keep running;
  - nobody outside the table sees its traffic or its data;
  - Lantern keeps working for as long as the group has the installer.
- **Harder:** connecting depends on the DM's router.
  - Most home routers allow UPnP, so most DMs change nothing.
  - Some need UPnP switched on, or one port forwarded.
  - A DM behind **carrier-grade NAT** (common on mobile, satellite and some fibre ISPs) can't accept incoming connections at all. The fixes then are IPv6, asking the ISP for a public address, or a virtual LAN the group chooses for itself.
  - Lantern detects this case locally (the router's own outside address is a shared one) and says so plainly.
  - Checking the DM's connection is open question 4 in the master plan, to answer before Phase 3.
- **Join code exposure:** a join code contains the DM's public address, as any direct-connect game must. Share it only with the group, and press "New code" to revoke it.
- **Unsigned installer:** until it is code-signed, Windows SmartScreen asks once ("More info → Run anyway"). The Player guide shows this screen.
- **Verification:** Phase 3's "done when" includes a packet capture showing no traffic to anything except the DM's PC and router.
