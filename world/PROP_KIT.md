# The overland prop kit

The 3D world of Iknoxia builds its settlements and landmarks from a small kit of stylised props
(`world/scripts/world_prop_kit.gd`). The same kit lets the DM drop extra props into the world from a JSON
file, without touching code: towers, ruins, camps, shrines, shipwrecks, standing stones and so on.

- Public props (anyone may see them) go in the `props` array of a site in `world/data/sites.json`.
- Secret props go in **`campaign/iknoxia_props.json`**. The `campaign/` folder is git-ignored and the file
  is read only in the DM view (`world_demo.tscn -- --dm`, or `WorldStreamer.setup(data, true)`). Nothing
  from it is ever printed or logged. A missing or malformed file simply adds nothing.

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

A site is anchored either at `place_id` (it takes that place's position) or at `pos`, in reference-map
pixels (the 1536 x 1024 map, y down). `radius_m` (default 120) is the area kept clear of trees and the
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
