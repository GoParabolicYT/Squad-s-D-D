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

- **An interior** is a table map the DM marks with `interiors.space.set` `{map, name, kind, place, private, subtitle, art_tags}`.
  `kind` is one of tavern, inn, hall, house, cottage, shop, temple, tower, keep, vault, cellar, cave, lair, dungeon, sewer, ship or other.
  `private` keeps players who aren't inside from following the camera in (a secret scene).
- **A portal** is set with `interiors.portal.set` `{portal: {id, name, kind, a, b, locked, hidden, one_way}}`.
  - Each end is `{space, at, place}`. `space` is a map id or `"overland"` (the world map). `at` is in cells (x east, y south).
    On the overland, `place` is the world-map place the door belongs to.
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

`InteriorPack.load_dir(dir, only, existing_maps)` turns the whole folder into commands:
- every floor as a map, built without switching anyone's screen;
- every map marked as an interior;
- every portal set. A portal listed both ways becomes two one-way links.

Maps already on the table are skipped, so loading twice is safe. `tests/unit/test_interior_pack.gd` also builds
the DM's own pack, when the PC has one, and fails if any command is refused.

Until the "Load interiors" button is wired, a DM can load single floors with the table's **Load scene…**.

## What still needs wiring (owned by other streams)

1. `core/modules.gd`: `InteriorModule.register(reg)` and `InteriorModule.initial(state)` after TableModule.
2. Merge `game/interiors/data/props_interiors.json` into the prop catalogue and builder (until then those props show as crates).
3. Table screen, for the DM: a "Load interiors…" button that runs `InteriorPack.load_dir`. For everyone: a "Go through"
   button on portals. Lift, throw, drag and help in the token menu.
4. The scenic loading screen (`ui/screens/loading/`) shown when a screen's place changes.
5. The DM's spotlight and the initiative turn send `interiors.turn`.
