# Interiors stream: handoff

Story-free. The campaign's own items (which maps, which enemies, the story checks) are in the DM's private
`campaign/plan/handoff/interiors.md`.

**Status at the 08:00 stop (final pass 07:48; QA set QO-002 verified at 07:46):** all landed work is verified (test_interiors 15/15, test_interior_pack
6/6 and test_interior_tour 1/1 at 07:05, 0 failed; after that only the campaign's private build script changed,
checked by its own validation and the story checker: section 1e); nothing is left only in a private copy, and this stream's test
mirror is deleted. Open items for other streams are under each section's "Next step".

**Open for the next shift (this stream):**
- The day-3 maps haven't been walked yet (QA order QO-006 covered day 2). Run the tour with `--chapters=d3`, in an
  already-imported copy only while disk is short.
- Re-walk the large hall from its front doors (the tour picked the back door there). QO-006 finding #3.
- Look at the inn's common room on screen with its 2 new lanterns (07:39; QA: "warm but dim", the brief says bright
  indoors). If it still reads dim, raise the lamp energy in the build. QO-006 finding #2. Both walks: the tour with
  `--maps=<map id>`, in an already-imported copy, after the orchestrator OKs one (disk).

**Open for the table stream (DM-only, cosmetic):** labels of tokens or doors at the same spot draw on top of each
other (two doors with the same hover text, a patrol of three, two stairs side by side).

What this stream owns: `core/interiors/`, `game/interiors/`, `ui/screens/loading/`, `tools/interiors/scene_kit.py`,
`docs/INTERIORS.md`, and the campaign's private interior pack (`campaign/interiors/`, built by its own script).

## Weakest spots

1. **Players' network view is unit-tested only.** `InteriorModule.project_event()` and `hero_owner()`
   (`core/interiors/interior_module.gd`) decide what each player receives when someone moves between areas, and
   whose fog a hero's mini feeds. Their tests (`tests/unit/test_interiors.gd`, 15/15 at 07:05) run in one process.
   They have never run with a real host and two clients. First check at the table: one player goes through a door
   while another stays outside, and the one outside must not see the hidden room or door.
2. **Nothing has been looked at on screen since 07:05.** That covers the four new enemy models in the pack, the inn's
   two extra lanterns, and the 21 outdoor arrival points moved off the map edge. All are checked only by the build's
   own validation and the story checker; the disk rule allowed no Godot run. Run
   `tools/interiors/interior_tour.tscn` (see its header) with `--chapters=d2` in an already-imported copy.
3. **The build's hidden assumptions** (`campaign/interiors/_tools/build_interiors.py`):
   - `look_of()` reads the chapters of whichever interior `interior()` last set (`_CHAPTERS`). A builder that places
     tokens before calling `interior()` would get the previous place's model.
   - `step_inside()` and `off_the_edge()` move an arrival point onto floor without checking for a prop that blocks
     movement or a token. At 07:46 this was checked by hand (0 of 21; two sit by rubble, which doesn't block). The
     build should check it itself.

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
- **Hover text rules** (`portal_hint`, 06:00):
  - both ends on the same map (a gate in a palisade, a door inside a dungeon): says what it is ("Through the gate"), not where it goes
  - a street map's own road out to the world map at the same place: "On to the open road", not the town's own name
  - a building's door onto its town names the town: the world map's public name, else the name of the town's own street map
  - a two-way stair is stored as two one-way links: `exits()` skips the "b" side of a one-way link
- **Ask for `portals_view.gd`:** skip `portals_in` entries with `one_way` set and side "b", or a two-way stair draws two rings.
- **Test:** `test_interior_pack` prints every door's hover text and every banner of the campaign pack and fails on an empty one, a map id or a DM note. `test_interiors` covers the rules above.
- **Don't break:** `portal_hint` and the banner use player-safe names only (the space's loading title, the world map's public place names).

## 1b. Hero minis keep their player; players get interiors events, not snapshots (06:20, orchestrator P0 + net T2)

- **Owner (P0 from ux's audit):** a mini a door, stair, PLACE or teleport makes or moves now always belongs to
  the hero's player (`InteriorModule.hero_owner`: the mini's owner, else the player who claimed the hero's
  character, `meta.owner`, else the owner of another mini of that hero). Before, a fresh mini had no owner and
  that player's fog showed a black map.
- **`InteriorModule.project_event`** (core/net/visibility.gd calls it): each interiors event goes to a player as
  an event, by the same rules as `project()`. Spaces, held props and helpers go as they are. A door that is hidden
  before or after never goes out (that player gets a snapshot). A hero moving into or out of a private place, seen
  by someone who doesn't play them, means a snapshot. A hidden door's name is erased from a move. The DM's focus
  point only travels while the cameras are focused.
- **Test:** `test_interiors`: `test_a_hero_mini_always_belongs_to_its_player_so_their_fog_sees_through_it`,
  `test_players_get_each_move_without_hidden_doors_or_private_rooms`.
- **Don't break:** any new interiors event type must be added to `project_event`'s match. An unknown type falls
  back to a snapshot, which is safe but costly.

## 1d. Heroes arrive inside the door (06:27)

- A door's end on an indoor map now stands half a square inside the door, not on the doorstep: heroes who "Enter"
  arrive in the room with its people in view, and the "Out to ..." ring sits by the door inside. The campaign build
  does it for every indoor door that leads to another map (`step_inside()`); same-map doors are left alone.
- **Don't break:** when you draw a new interior, put the door's end inside the room, or let the build move it.

## 1e. Creature models follow the DM's spawner (07:25-07:35)

- **What:** the campaign build gives each enemy token the model the DM's own spawner would give it
  (`core/powers/enemy_spawner.gd`, "a group's own look wins"):
  1. in a chapter whose encounter preset has a group of that creature, the group's `look` (for that chapter only);
  2. anywhere else, the monsters stream's model list (`campaign/monsters/token_models.json`);
  3. failing both, the build's own table.
  So pack tokens match the encounters the DM spawns from the World powers tab. A model change in either file
  reaches the maps on the next full build, with no code change.
- **Why per chapter:** at 07:14 the model list gave four SRD creatures (thug, bandit captain, ghast, cult fanatic)
  their own models. The presets were then moved one chapter at a time (07:29-07:32). While that happened, two
  chapters named different models for the same creature; one model per creature would have broken one of them.
- **State at 07:35:** all four creatures are on their own models; seated tokens keep their seat clip; the story
  checker shows 0 P0 and 0 `ENC-STATS`. `ENC-STATS` is never closed by a review: the HP must match the stat block.
  Count flags (P2) on labelled DM-option tokens whose model id changed keep their earlier reasons, re-filed under the
  new id at QA's request; the reason for an extra token is also written into the interior's `dm_notes`.
- **Groups and extras:** a preset's `groups` are placed (the build can read their counts with `preset_count()`); its
  `extras` (waves, leaders, variants) are spawned by the DM later and are not pre-placed.
- **Next step:** QA's on-screen look at the four new models (MODEL-VISUAL). One inn's common room got 2 more
  lanterns at 07:40 (QA: "warm but dim"); look at it on the next walk.

## 1f. Outdoor arrivals step in off the edge (07:46)

- **What:** a path or gate end on an outdoor map that sat on the map's outer row now stands one square in. The build
  step `off_the_edge()` runs after `step_inside()`, and moves an end only onto floor.
- **Result:** 21 ends moved, none onto a prop that blocks movement or onto a token. The portal floor check passes
  (36 maps, 0 failing). Found by QA's area walks: half of a player's first view was off the board.
- **Next step:** see it on the next walk.

## 1c. Screenshot tour of the pack (QA area walks)

- `tools/interiors/interior_tour.tscn`: boots the app, loads the campaign pack on the practice table and saves, per
  map, the DM's whole-map view, a player's fogged view from the way in, and the DM's close look. Prints one
  line per map (tokens, hidden, lights, props, what the player sees, hidden tokens the player sees: must be 0).
  Run it windowed in a private copy with the campaign:
  `bash tools/dev/mirror_test.sh interiors --with=campaign --scene=res://tools/interiors/interior_tour.tscn -- --profile=tour-interiors --out=<folder> --chapters=d2`
- Without `--with=assets` the surface textures and hero art are missing, so the walk judges layout, enemies,
  fog, lighting and labels only. Pictures are 1080p JPGs. `--headless` gives a dry run with no pictures, which still
  checks that every map loads and that a player sees no hidden token.
- **Done 07:02:** the day-2 walk (18 maps, 0 hidden tokens seen). Notes are in the campaign's private QA folder.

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
- **Done:** the campaign build sets a pose from the token's name and refuses a clip the model doesn't have. Every enemy
  token the story shows doing something has one (QA order QO-001, interiors part; counts in `docs/qa/orders.json`).
- **Next step:**
  - QA's on-screen check of each model's pose clips (MODEL-VISUAL in the story checker).
  - Table stream: a seated pose shares its square with the seat prop, and one seat stands on a 0.4 m dais. The grounding check
    must look at a token posed on a seat, not only one standing on the floor.

## 5. Building shells (env_buildings)

- **What:** footprints, doors (side, position, width, locked/open, which interior they lead into) and windows of every building on the day 1-3 street and yard maps. Walk-in buildings (inside drawn on the street map) are marked: they need a cut-away or hideable roof.
- **Where:** generated privately by the campaign's tools. The orchestrator has the list.
- **Added 05:45 at env_buildings' request:** `env_kind` where a name-based guess would be wrong, `chimney_side` (n/e/s/w,
  from the wall the fireplace stands on inside, turned by the front door's side), `ground_h` for the tall halls, and
  per-map `structures`: `bridges` [{a, b, width_cells}], `docks` [{footprint, water_side}], `fences` and `walls` as
  {lines: [{a, b, kind, label}]} (cells, x east, y south). Bridge parapets are part of the bridge, not fences.
- **07:00:** buildings on an abandoned street map carry `"lived_in": false` (no chimney smoke, no lit windows) and a
  looted kind. They come from the generator's list of abandoned maps, so a rebuild keeps them.
- **Next step:** env_buildings' follow-ups, if any (interior window positions were not asked for yet).

## 6. Townsfolk bodies (QA order QO-007, step 1)

- **What:** a townsperson may stand on a library model if it carries a townsfolk `variant`
  (`game/table/data/token_variants.json`) and no enemy ring colour; QA's checker tells foes from townsfolk by that.
- **Done:** every townsperson keeps the plain mini on purpose: every human body in the library is an enemy's, and QA
  confirmed on screen (06:15) that even a variant can't make one read as friendly (it changes tint and hand prop,
  not a hood or a mask). A friendly figure that looks like a foe is a false clue at the table.
  The campaign's private roster lists every townsfolk token with the model it wants (an own model or one of five base
  humans), its variant and its pose, for the monsters stream.
- **Next step:** when the base humans exist, the campaign build's name-to-body table gets one line per base; rebuild.
