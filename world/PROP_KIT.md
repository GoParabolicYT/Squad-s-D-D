# The overland prop kit

The 3D world of Iknoxia builds its settlements and landmarks from a small kit of stylised props
(`world/scripts/world_prop_kit.gd`). The same kit lets the DM drop extra props into the world from a JSON
file, without touching code: towers, ruins, camps, shrines, shipwrecks, standing stones and so on.

- Public props (anyone may see them) go in the `props` array of a site in `world/data/sites.json`.
- Secret props go in **`campaign/iknoxia_props.json`** (found like every campaign file: the DM pack in user
  data first, then a development copy; `CampaignFiles`). The `campaign/` folder is git-ignored. The DM view
  builds every site in it; a player's screen builds a site only once its place is revealed at the table (the
  host sends that one site with the place, `WorldSecrets.reveal_table`). Nothing from it is ever printed or
  logged. A missing or malformed file simply adds nothing.

The machine-readable schema is `world/data/prop_kit.schema.json`.

## File format

```json
{
  "sites": [
    {
      "place_id": "an id from world/iknoxia.json places or world/data/sites.json",
      "radius_m": 120,
      "props": [
        {"kind": "camp", "offset_m": [20, -15], "count": 5},
        {"kind": "ruin_wall", "offset_m": [-30, 10], "rot_deg": 35, "length": 14, "color": "#8a8478"},
        {"kind": "standing_stones", "offset_m": [0, 60], "glow": "#7fc8ff"}
      ]
    },
    {
      "pos": [812.5, 431.0],
      "props": [{"kind": "ship_wreck", "rot_deg": 120}]
    }
  ]
}
```

A site is anchored either at `place_id` (it takes that place's position: a public site or place, or a hidden
place of the DM's secrets file) or at `pos`, in reference-map pixels (the 1536 x 1024 map, y down). `radius_m` (default 120) is the area kept clear of trees and the
distance at which the site counts as "near" a party. Props are built when a party comes within about 2 km
and freed when it leaves.

## Every prop

| key | meaning |
| --- | --- |
| `kind` | one of the kinds below (required) |
| `offset_m` | `[x, z]` metres from the site centre (x east, z south). Default `[0, 0]` |
| `rot_deg` | turn about the vertical, degrees |
| `scale` | overall size factor (default 1) |
| `seed` | integer; the same seed always builds the same prop |
| `color`, `accent`, `glow`, `banner` | colours as `"#rrggbb"` (sRGB). Unset colours come from the region's building palette (`world/data/region_styles.json`) |

Props always stand on the ground: each one samples the terrain under its footprint, sets its floor just
above the highest point and adds a stone foundation reaching 2 m below the lowest, so nothing floats or
hangs over a slope. Lights and particle effects are capped per site (10 lights, 14 emitters).

## Kinds and their parameters

Sizes are metres; numbers in brackets are the defaults.

| kind | parameters | notes |
| --- | --- | --- |
| `tower` | `height` (18), `radius` (3.5), `roof` (`cone`/`spire`/`flat`), `color`, `accent` (roof), `banner` | round tower with crenels or a roof and a pennant |
| `keep` | `width` (16), `height` (20), `color`, `accent`, `banner` | square keep, corner turrets |
| `house` | `width` (6-9), `depth` (5-7), `stories` (1-2), `roof` (`gable`/`cone`), `color`, `accent` | cottage; villagers use its door |
| `hall` | `width` (26), `depth` (11), `color`, `accent`, `banner` | long hall with banners |
| `tavern` | `sign` ("Tavern"), `accent` | inn with a hanging sign, lanterns and benches |
| `wall_segment` | `length` (12), `height` (8), `thickness` (3), `color` | crenellated curtain wall |
| `gate` | `width` (14), `height` (10), `burned` (false), `color` | gatehouse; `burned` leaves charred timbers and smoke |
| `ruin_wall` | `length` (10), `height` (6), `count` (6), `color` | broken wall with fallen blocks |
| `broken_column` | `height` (6), `color` | toppled column and drum stones |
| `statue` | `height` (4), `color`, `accent` | figure on a plinth |
| `obelisk` | `height` (9), `color`, `accent`, `glow` | needle with a capstone, optional glowing runes |
| `shrine` | `color`, `accent`, `glow` | small roofed shrine with candles |
| `altar` | `count` (5), `color`, `glow` | stone altar ringed by pillars |
| `standing_stones` | `count` (9), `radius` (9), `color`, `glow` | stone circle |
| `monolith` | `height` (12), `color`, `glow` | a single dark slab, faint light |
| `camp` | `count` (4), `radius` (6), `color` (tent cloth) | tents around a campfire |
| `bonfire` | | big fire with smoke and light |
| `well` | `color`, `accent` | stone well with a roof |
| `cart` | `color`, `accent` (load) | farm cart |
| `dock` | `length` (40), `color` | pier on posts with a lantern |
| `ship` | `length` (26), `color` (hull), `accent` (sails), `banner` | moored sailing ship |
| `ship_wreck` | same as `ship` | broken, listing hull |
| `cave_mouth` | `radius` (6), `count` (14), `color` | dark opening framed by boulders |
| `bridge` | `length` (30), `width` (5), `color` | timber bridge on piers |
| `crystal_cluster` | `count` (6), `radius` (5), `glow` | glowing crystals |
| `portal_ring` | `radius` (4), `color`, `glow` | standing magic ring |
| `great_tree` | `height` (34), `color` (leaves), `glow` | huge old tree with roots |
| `banner_pole` | `height` (7), `color` | tall pole with a pennant |
| `grave_field` | `count` (16), `radius` (10), `color` | headstones |
| `windmill` | `height` (14), `color`, `accent` | turning sails |
| `lighthouse` | `height` (30), `color`, `accent` | sweeping lamp |
| `bedroll` | `sleeper` (true), `color` (blanket) | bedroll, maybe with someone asleep on it |
| `pack` | `weapons` (true) | dropped pack with a rolled blanket, a sword and a bow |
| `sack` | `coins` (7) | tied sack with coins spilled beside it |
| `stain` | `size` (1), `color` | dark smear on the ground |
| `flowers` | `count` (14), `radius` (1), `glow` | small pale flowers that glow faintly |
| `tree` | `type` (`broadleaf`/`pine`/`dead_tree`/`willow`), `height` (12), `color` | one tree |
| `rowboat` | `length` (4.2), `color`, `afloat` (false) | fishing boat, pulled up or on the water |
| `net_rack` | `length` (4), `fish` (false) | nets (or fish) hung to dry |
| `stall` | `color`, `accent` | market stall with a striped awning |
| `bunting` | `to` ([dx, dz] metres), `height` (4.5) | pennants on a sagging rope between two poles |
| `hay_bale` | `target` (false) | hay bale; an archery butt with painted rings |
| `herb_garden` | `width` (6), `depth` (9) | fenced plot with rows of herbs |
| `signpost`, `notice_board` | | a signpost; a roofed board with notices |
| `lantern_post` | `height` (2.6) | post with a hanging lantern (a light) |
| `palisade` | `points` ([[dx, dz], ...]), `height` (4.5), `gate` ([point index, width]), `color` | sharpened stakes, patched here and there |
| `watchtower` | `height` (12), `width` (4), `accent` | timber tower with a fighting platform and roof |
| `crypt_door` | `width` (3), `color` | stone doorway into a mound, steps down into the dark |
| `rock_outcrop` | `width` (30), `height` (12), `depth` (10), `color` | boulders piled into a cliff face |
| `firewood`, `barrels` | `count` | a woodpile; a cluster of barrels |

## Site layouts (campaign sites)

A campaign site may also have a `layout` and `params` (all metres from the site centre, x east, z south):

- `meadow`: `tall_grass` {`zones`: [[x, z, r]], `clear`: [[x, z, r]], `paths`: [[[x, z], ...]], `path_width`,
  `spacing`, `min_height` (1.5), `max_height` (2.5), `color`, `turf`}: clumps of grass as tall as a person or
  taller, thinning to the edges, trampled flat along the paths, with a light far LOD past about 250 m;
  `turf` (a colour) lays matted-grass ground tiles under the zones so a rocky hillside reads as meadow;
  `roads` (dirt roads, `road_width`); `river` and `river_width` (water level across the stream and sloping
  along it, reeds on the banks, soft silver at night).
- `river_village`: `river`, `roads`, `palisade` {`centre`, `radius`, `height`, `gates`: [degrees], `ditch`},
  `houses`, `houses_in` [x, z, r], `keep_clear` [[x, z, r]] (the landmarks' plots), and `tall_grass` as above.
  The landmarks themselves are the site's props.

`clear_radius_m` (and `clear_offset_m`) set the ground kept free of trees, if not `radius_m` around the
centre. `portals` (DM notes for the battle maps' entrances: `map`, `at` cell, `offset_m`, and the computed
world `x_m` / `z_m`) are not built; the overland screen offers a place's maps to the DM.

### Detailed library models (EnvLibrary)

Where this PC has the shared environment library's models (game/env, `EnvLibrary.has`), a campaign site uses
them up close and keeps its stylised pieces for the distance and for PCs without them:

- a `tree` prop of type `broadleaf` or `pine` becomes a library `tree_oak` / `tree_pine` of the same height;
  its stylised tree draws from 400 m (`ENV_TREE_HANDOFF_M`) as the library trees' visibility parent, so the
  two swap exactly. `"stylised": true` keeps the stylised tree at every distance.
- a site's params `env`: [{`kind`, `zones`: [[x, z, r]], `count`, `clear`: [[x, z, r]], `height_m`?, `scale`?}]
  scatter that many library models (`bush`, `fern`, `flower_clump`, `stump`, `log`, `mossy_rock`, `boulder`,
  `sapling`) at random spots in the zones, each on the lowest ground under it; kinds the PC lacks are
  skipped. They draw to the library's own distances (grass and flowers about 150 m, bushes 260 m).
