# Interiors stream: handoff

Story-free. The campaign's own items (which maps, which enemies, the story checks) are in the DM's private
`campaign/plan/handoff/interiors.md`.

What this stream owns: `core/interiors/`, `game/interiors/`, `ui/screens/loading/`, `tools/interiors/scene_kit.py`,
`docs/INTERIORS.md`, and the campaign's private interior pack (`campaign/interiors/`, built by its own script).

## How to test anything here

- Unit tests run in a private copy, one at a time:
  - `bash tools/dev/mirror_test.sh interiors --filter=test_interiors`
  - the same with `--filter=test_loading_screen`, `--filter=test_prop_handling`, or `--with=campaign --filter=test_interior_pack`
- The copy is made BEFORE the script waits for a free test slot (8 per PC), so a queued run tests the files as they were when it started.
- A campaign pack is rebuilt only with its FULL build script, never a filtered run: a filtered run writes a partial `index.json`.
- Validate any scene file: `python -I tools/interiors/scene_kit.py validate <files>`. Exit 1 means errors.

## 1. DM teleport and door hover text: the table screen's buttons

- **What:** the rules side is done and tested:
  - `interiors.teleport` (some heroes or "all", to a place, a spot or a door; undoable)
  - `InteriorModule.destinations`, `teleport_command`, `heroes_in_play`
  - `InteriorModule.portal_hint` (the hover text) and `exits` / `spaces_without_exit`
  - the "You are now in" banner (`ui/screens/loading/place_banner.gd`, shown by `SpaceDirector`)
- **Where the rest goes (table helper's files, routed by the orchestrator at ~04:58):**
  - `ui/screens/table/table_screen.gd`:
    - a "Send heroes…" picker in `_refresh_dm_panel`
    - "Send to…" in `_add_interior_actions`
    - "Bring everyone here" in `_show_portal`
    - send with `view.request.call(c["type"], c["payload"])`, where `c = InteriorModule.teleport_command(...)`
  - `game/table/portals_view.gd:58`: use `InteriorModule.portal_hint(state, p)` for the label (p is already a `portals_in` entry)
- **Next step:**
  1. After the table helper lands it, open a pack map and hover a door: it should read like "Enter …", "Out to …", "Take the stairs to …".
  2. Go through: the loading screen, then the banner.
- **Test:** `test_interior_pack` prints every door's hover text and every banner of the campaign pack and fails on an empty one, a map id or a DM note.
- **Don't break:** `portal_hint` and the banner use player-safe names only (the space's loading title, the world map's public place names).

## 2. Ground and water kinds (for env_nature's renderer)

- **What:** a terrain area's optional `kind` names its look:
  - water: river, stream, pond
  - ground: mud, path, road, ditch, rubble
  - the table's presets: tall_grass, undergrowth, fog
- **Where:** `tools/interiors/scene_kit.py`:
  - `TERRAIN_KINDS`
  - helpers `ground()` (a rectangle), `ground_path()` (a winding track as ONE polygon) and `terrain_rect(..., kind)`
  - documented in `docs/INTERIORS.md` "Ground and water kinds"
- **Done:** the campaign pack marks its rivers, fords, pools, mud banks, roads, lanes and tracks.
- **Next step:** the table stream adds the new kinds to `game/table/data/scene.schema.json`'s `kind` enum (asked via the orchestrator). WallModule already keeps any kind up to 32 characters.
- **Don't break:**
  - the kind is the look only; rules stay in cost/obscured
  - ground areas are cost 1, and movement takes the highest cost under a step
  - keep tracks as one polygon each (every terrain area is checked on every path step)

## 3. World filling (phase 11 P0, shared with env_props, env_buildings, env_nature, world)

- **What:** every day 1-3 area dressed densely and sensibly with the catalogue's prop KINDS:
  - interiors stream: placement
  - env_props: the models and textures
  - env_buildings: exterior shells
- **Done:** every day 1-3 map has had a seeded dressing pass:
  - no overlaps
  - every floor square still reachable (`settle()` drops any prop that cuts a square off)
  - extra dressing kept out of 2-square tunnels, doorways, water and the paths players walk
- **Next step:** when env_props lands real models, look at each map in the app for scale, floating or clipping, and adjust sizes in the prop catalogue rather than per scene.
- **Don't break:** dressing is seeded, so a rebuild gives the same layout. Change a seed only on purpose.

## 4. Creature poses

- **What:** a token's `pose` (a clip name from its model's meta.json `clip_map`) loops instead of idle: asleep, feeding, cooking, on watch, sitting. `wake` plays once on reveal.
  - The table keeps the field (`TokenModule`).
  - `TokenView` plays the pose clip.
- **Done:** the campaign build sets a pose from the token's name and refuses a clip the model doesn't have.
- **Next step:** QA's on-screen check of each model's pose clips (MODEL-VISUAL in the story checker).

## 5. Building shells (env_buildings)

- **What:** footprints, doors (side, position, width, locked/open, which interior they lead into) and windows of every building on the day 1-3 street and yard maps. Walk-in buildings (inside drawn on the street map) are marked: they need a cut-away or hideable roof.
- **Where:** generated privately by the campaign's tools. The orchestrator has the list.
- **Next step:** answer env_buildings' follow-ups (roof heights, chimney spots, interior window positions).
