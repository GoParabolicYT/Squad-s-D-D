# Interiors

The inside of a building, each floor of a tower, a cellar, a cave or a dungeon level is its own battle
map, loaded apart from the world outside (as in the Fallout games). Doors, stairs, ladders, trapdoors and
cave mouths are **portals** that join two places. Going through one moves the heroes' minis, and the
screens follow.

This page covers what the code does and how a DM uses it. No campaign content is in the repo: a
campaign's own interiors live in its private `campaign/interiors/` folder (see "Interior packs").

## The pieces

| File | What it is |
|---|---|
| `core/interiors/interior_module.gd` | `InteriorModule`: interiors, portals, where each hero is, and which place every screen shows. |
| `core/interiors/nav_grid.gd` | `NavGrid`: walking paths (A*) round walls, doors, solid props and creatures. It plans exactly what `TableMovement.plan` accepts, at the same cost, so the host never refuses a planned path. |
| `core/interiors/prop_handling.gd` | `PropHandling`: lift, carry, drop, throw and drag props by the 5e Strength rules, alone or together. The DM can fling anything and set any prop's weight. |
| `core/interiors/data/prop_weights.json` | Weight in pounds (or "fixed") for every prop kind. |
| `game/interiors/interior_pack.gd` | `InteriorPack`: a folder of scene files plus `index.json` as one batch of ordinary commands. |
| `game/interiors/data/props_interiors.json` | 61 more prop kinds for interiors (forge, bunks, racks, trapdoors…), waiting to be merged into the prop catalogue. |
| `tools/interiors/scene_kit.py` | Python helpers for authoring scene files, plus a validator and a reachability check: `python -I tools/interiors/scene_kit.py validate <files>`. |
| `ui/screens/loading/` | The scenic loading screen shown while a place loads. |

All of it is ordinary events, so everything syncs, can be undone and replays the same.

## Places and portals

- **An interior** is a table map the DM marks with `interiors.space.set` `{map, name, kind, place, private, subtitle, art_tags, tips}`.
  `kind` is one of tavern, inn, hall, house, cottage, shop, temple, tower, keep, vault, cellar, cave, lair, dungeon, sewer,
  ship, village, outdoors or other. A village street map or a battle map round the buildings is a space too (kind
  village or outdoors), so a building's door can open straight onto it.
  `private` keeps players who aren't inside from following the camera in (a secret scene).
  `tips` (up to 6 `{text, example}`) are the place's own loading-screen tips, shown before the general ones.
  Everything in a space reaches every player, so its name, subtitle and tips must be player-safe.
- **A portal** is set with `interiors.portal.set` `{portal: {id, name, kind, a, b, locked, hidden, one_way}}`.
  - Each end is `{space, at, place}`. `space` is a map id or `"overland"` (the world map). `at` is in cells (x east, y south).
    On the overland, `place` is the world-map place the door belongs to. Kind is door, stairs, ladder, trapdoor,
    cave_mouth, gate, secret, path (a map edge: the road on, a track through the grass) or portal.
  - The DM edits portals with `interiors.portal.remove`, `.lock` and `.reveal`.
  - Hidden portals are never sent to players.
- **Going through:** `interiors.portal.use` `{portal, heroes}`. A player moves only the heroes they play, and must stand
  within reach of the door (about 1.5 squares). A locked portal says so and asks how they'll get past (a key, the
  lock, force, or the DM). The DM can always pass.
  - **Into an interior:** the minis appear around the arrival spot, spread out and never behind a wall, and the fog
    opens up around them.
  - **Out to the overland:** the mini is kept with the hero ("parked") and comes back when they next go in.
  - **Both ends on one map** (a gate in a palisade): the mini moves to the other end.
- **The DM moves anyone anywhere:** `interiors.place` `{heroes, space, at}`. It also gives a mini to a hero who has none yet.
- **The DM teleports some heroes, or all of them:** `interiors.teleport` `{heroes: [ids] | "all", space, at?, portal?}`.
  - `"all"` means every hero with a mini on the table (`InteriorModule.heroes_in_play`).
  - With a `portal`, they arrive just inside that door, on `space` or, when `space` is left out, on the door's map end.
  - With no spot at all, they arrive at the first door players can see into that place, else the map's middle.
  - Minis land on free squares round the spot. Screens follow by the usual rules below, so players get the
    travelling screen. One undo puts everyone back, and the history reads "Sent Ayla to The Copper Kettle".
  - For the DM's menu: `InteriorModule.destinations(state)` lists every place with its doors as spots, and
    `InteriorModule.teleport_command(heroes, space, at, portal)` builds the command for `TableLink.request`.

### Making the ways in and out obvious

- **Hover text for a door or path:** `InteriorModule.portal_hint(state, portals_in entry)`. It only uses names
  players may see. Examples:
  - "Enter The Copper Kettle"
  - "Out to Millford" (a world-map end uses the world map's public place name, else the name of that place's own street map)
  - "Take the stairs to The Copper Kettle: Loft"
  - "On to The Mill Road"
  - with " (locked)" added when it's locked.
  - A door with both ends on one map (a gate in a palisade, a door inside a dungeon) says what it is: "Through the gate (locked)".
  - On a village street, its own road out to the world map at that same place reads "On to the open road", not
    the village's own name. A building's door onto its town still names the town.
  - Show only the entries a player can use: skip the arriving end of a one-way link (`one_way` and `side == "b"`).
    A stair listed both ways is two one-way links, so it would otherwise show twice. `exits()` already skips them.
- **Every place has a visible way out:**
  - `InteriorModule.exits(state, space)` lists a place's ways out.
  - `InteriorModule.spaces_without_exit(state)` flags any place whose only door is hidden or missing.
  - The campaign pack's test and build script both fail if a place has none.
- **"You are now in":** when the travelling screen fades, SpaceDirector shows a short banner at the top
  (`ui/screens/loading/place_banner.gd`), "YOU ARE NOW IN" over the place's player-safe name. Clicks pass
  through it, a newer banner replaces it, and with Reduce motion it doesn't fade.

A hero's true place is where their mini stands, so moving a token to another map with the table's own tools
never confuses the module.

## Who sees what: turn, own and focus

Several heroes can be in different places at once, each in their own interior or out in the world, and the
game stays playable:

- **"turn" (the default):** every screen goes to the place of the hero whose turn it is.
  `interiors.turn` `{hero}` comes from the DM's spotlight or the initiative order. When it's Jo's turn in the
  cellar, the whole table loads into the cellar. The next turn takes everyone wherever that hero is.
- **"own":** each player sees their own hero's place, for a party roaming freely.
- **"focus":** the DM points every camera at one spot in any place: `interiors.focus` `{space, at, zoom}`.
  `interiors.focus.release` goes back to how the cameras worked before.
- **A private place** is never followed by players who aren't in it. They stay with their own hero and are told
  it's someone's turn elsewhere.
- **The DM switches** between turn and own with `interiors.camera.mode` `{mode: "turn" | "own"}`.

`InteriorModule.view_for(state, hero, is_dm, follow)` answers "what does this screen show, and why".
Every command that changes the answer also sets the table's own active map and split-party views. So the
existing table screen follows with no extra wiring. `view_for(..., follow = false)` gives the answer for a
player who has opted out of following. Their screen keeping its own place is client-side and not wired yet
(see the end of this page).

**What players receive.** `InteriorModule.project(state, viewer)` is a player's copy of the interiors state: no
hidden portals, heroes in a private place shown as "elsewhere" to anyone who doesn't play them, and the DM's
focus point only while focused. `InteriorModule.project_event(event, viewer, state)` applies the same rules to
each event, so the network sends players small events instead of fresh snapshots. It returns null (send a
snapshot) for a hidden door's change, and for a move into or out of a private place seen by someone who
doesn't play that hero. It never names a hidden door. Add any new event type to it.

**Whose mini it is.** A mini a door, stair, `interiors.place` or teleport creates or moves belongs to the hero's
player (`InteriorModule.hero_owner`: the mini's owner, else the player who claimed the hero's character, else the
owner of another mini of that hero). The fog follows owned minis, so an ownerless one leaves its player blind.

## Walking paths

`NavGrid.find(map, token, goal, opts)` returns every square of the shortest walk, its cost in feet,
where it ends, and the doors it would open (`opts.open_doors`).
- It goes round walls, closed and locked doors, solid props and enemies, and passes through friends without stopping on them.
- It uses the map's diagonal rule (5e, alternate or euclidean) and difficult terrain.
- Click on a table and the hero walks up to it (`closest`); a speed limit (`max_ft`) stops the walk part-way.
- Large creatures need room to fit, and hidden monsters never shape a player's path.

Other helpers:
- `NavGrid.reachable(map, token, feet)` gives every square in range, for highlighting movement.
- `NavGrid.free_spot(map, token, near)` finds where someone can be put down.

## Picking things up, throwing and dragging

The 5e rules (PHB, "Lifting and Carrying"):
- Carrying capacity is 15 × Strength lb; push, drag or lift is 30 × Strength. Tiny creatures halve these, and each size above Medium doubles them.
- Strength comes from the hero's character sheet. Other creatures count as 10.

| Command | Payload | What it does |
|---|---|---|
| `interiors.prop.lift` | `{map, token, prop}` | Pick it up (one thing at a time). The prop leaves the map, so sight and paths open. |
| `interiors.prop.drop` | `{map, token, at?}` | Set it down within reach. A solid prop never lands on anyone. |
| `interiors.prop.throw` | `{map, token, at}` | Range is 5 ft × ⌊Strength × 5 / weight⌋, up to 60 ft. It stops at walls and tall scenery, and at the first creature it meets. The table gets the improvised-weapon roll (d20 + Strength modifier, 1d4 + Strength modifier, disadvantage beyond 20 ft). |
| `interiors.prop.drag` | `{map, token, prop, to}` | Up to 30 ft if you could carry it; 5 ft at a time if it's between carry and drag. It stops at walls, other solid props and creatures. |
| `interiors.prop.help` | `{map, token, prop}` / `{…, clear: true}` | Stand ready to help. Helpers next to the prop add their capacity to the next lift or drag. |
| `interiors.prop.weigh` (DM) | `{map, prop, lb?, fixed?, clear?}` | Override a prop's weight, or fix it in place. |
| `interiors.prop.fling` (DM) | `{map, prop, to}` | Throw anything, with the same flight and no limits. |

How heavy is too heavy:
- Up to a quarter over the limit, the answer is "make a Strength (Athletics) check"; the DM's `force: true` lets it happen.
- Further over, it doesn't move.
- Fixed things (wells, altars, stairs, trees, stains) never move for players.

The latest throw is kept in `state.interiors.last_throw` so screens can animate the arc.

## Interior packs

A campaign's interiors live in its private folder (`campaign/interiors/`): one `<interior>__<floor>.scene.json`
per floor, plus `index.json`:

```json
{"interiors": [{"id": "old_mill", "name": "The Old Mill", "kind": "house", "place_id": "millford",
  "maps": [{"floor": "ground", "file": "old_mill__ground.scene.json"}, {"floor": "cellar", "file": "old_mill__cellar.scene.json"}],
  "portals": [
    {"id": "front", "kind": "door", "from": {"map": "old_mill__ground", "at": [5.5, 9.5]}, "to": {"map": "overland", "place_id": "millford"}},
    {"id": "down", "kind": "stairs", "from": {"map": "old_mill__ground", "at": [2.5, 2.5]}, "to": {"map": "old_mill__cellar", "at": [1.5, 1.5]}},
    {"id": "up", "kind": "stairs", "from": {"map": "old_mill__cellar", "at": [1.5, 1.5]}, "to": {"map": "old_mill__ground", "at": [2.5, 2.5]}}]}]}
```

### Ground and water kinds

A terrain area's `kind` says what the ground looks like there, so the grass, ground-material and water renderers can
draw it. The rules (cost, obscured, hides) always come from the area's own fields, never from the kind.

| Kind | What it is | Usual cost |
|---|---|---|
| `river` | deep, flowing water (swimming) | 2 |
| `stream` | shallow, flowing water: a ford, a wade, a cave inlet | 2 |
| `pond` | still water: a pond, a bathing pool, a flooded cave floor | 2 |
| `mud` | riverbanks, a trodden yard | 1 |
| `path` | a footpath, a trodden track, a market square | 1 |
| `road` | a cart road or village lane: ruts, packed earth | 1 |
| `ditch` | a dug ditch before a palisade | 2 |
| `rubble` | rubble, ash, a collapsed ceiling | 2 |
| `tall_grass`, `undergrowth`, `fog` | the table's own presets (`WallModule.TERRAIN_KINDS`) | 2 / 2 / 1 |

- Cost-1 areas change only the look: movement takes the highest cost of the areas under a step, so a road
  through tall grass is still difficult where the grass is.
- Where areas overlap, water draws over ground, and ground over grass. A bridge is a prop over a gap in the water.
- `scene_kit.py` writes them with `ground(x0, y0, x1, y1, kind, label)`, `ground_path(points, width, kind, label)`
  (a winding track as one polygon) and `terrain_rect(..., kind)`. Its validator rejects any other kind.

An entry may also carry `"loading": {"title", "subtitle", "art_tags", "tips": [{"text", "example"}]}`: the only
player-safe part of the entry. When it is there, players see its title (not the DM's `name`), its subtitle and its
tips on the loading screen.

A portal's `to` may be another entry's map: a tavern's front door `"to": {"map": "village__street", "at": [12.5, 8.5]}`
opens onto the village street map. List such a link once, on either entry; it works both ways.

`InteriorPack.load_dir(dir, only, existing_maps)` turns the whole folder into commands:
- every floor as a map, built without switching anyone's screen;
- every map marked as a space (name, kind, and the loading block's subtitle, art tags and tips);
- every portal set. A portal listed both ways becomes two one-way links. A door onto a map that isn't on the table
  leads outside (to its place on the world map) instead, and loading that map later joins the door to it.

Maps already on the table are skipped, so loading twice is safe. `tests/unit/test_interior_pack.gd` also builds
the DM's own pack, when the PC has one, and fails if any command is refused.

Until the "Load interiors" button is wired, a DM can load single floors with the table's **Load scene…**.

## What still needs wiring (owned by other streams)

1. Done: `core/modules.gd` registers `InteriorModule`.
2. Done: `game/interiors/data/props_interiors.json` is merged into the prop catalogue.
3. Table screen, for the DM: a "Load interiors…" button that runs `InteriorPack.load_dir`. For everyone: a "Go through"
   button on portals. Lift, throw, drag and help in the token menu.
4. The scenic loading screen (`ui/screens/loading/`) shown when a screen's place changes.
5. The DM's spotlight and the initiative turn send `interiors.turn`.
