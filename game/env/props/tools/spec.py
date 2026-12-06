"""env_props variant spec: which models make each prop kind, and how they are put together.

A variant is {"id", "parts": [part, ...], optional "flames", "fit", "max_h", "scale", "weight", "lod"}.
A part is {"model": "polyhaven/<id>" | "envprops/<name>", optional:
    "yaw"/"pitch"/"roll" (degrees), "scale" | "height" | "width" | "length" (metres, sets the scale),
    "at": [x, z] (footprint centre of the part), "y" (base height), "on": i (stand on part i's top),
    "hang": [anchor, i] (top centre at part i's anchor), "drop" (m below the anchor)}.
Godot frame: x east, y up, z south = the prop's front. Flames from a Blender model's build.json come along;
"flames": [{"part": i, "h": 0..1 of its height, "dx", "dz"}] adds one inside a part (a lantern's candle).
"""

KINDS = {
    # ------------------------------------------------------------------------------------------ containers
    "crate": {"yaw": "flip", "variants": [
        {"id": "plank", "parts": [{"model": "polyhaven/wooden_crate_01"}]},
        {"id": "marked", "parts": [{"model": "polyhaven/wooden_crate_02"}]},
        {"id": "lidded", "parts": [{"model": "polyhaven/wooden_military_crate"}]},
    ]},
    "crate_stack": {"variants": [
        {"id": "three", "parts": [
            {"model": "polyhaven/wooden_crate_01", "at": [-0.36, 0.0]},
            {"model": "polyhaven/wooden_crate_02", "at": [0.36, 0.02], "yaw": 6},
            {"model": "polyhaven/wooden_crate_01", "at": [-0.3, 0.02], "on": 0, "yaw": 14},
        ]},
        {"id": "pair", "parts": [
            {"model": "polyhaven/wooden_crate_02", "at": [-0.34, 0.0], "yaw": -4},
            {"model": "polyhaven/wooden_military_crate", "at": [0.36, 0.05], "yaw": 90},
            {"model": "polyhaven/wooden_crate_02", "at": [-0.32, 0.0], "on": 0, "yaw": 180},
        ]},
    ]},
    "barrel": {"yaw": "random", "variants": [
        {"id": "oak", "parts": [{"model": "polyhaven/wine_barrel_01"}]},
    ]},
    "barrels": {"variants": [
        {"id": "row", "parts": [
            {"model": "polyhaven/wine_barrel_01", "at": [-0.38, 0.0]},
            {"model": "polyhaven/wine_barrel_01", "at": [0.36, -0.06], "yaw": 70},
        ]},
        {"id": "trio", "parts": [
            {"model": "polyhaven/wine_barrel_01", "at": [-0.38, -0.1]},
            {"model": "polyhaven/wine_barrel_01", "at": [0.36, -0.1], "yaw": 140},
            {"model": "polyhaven/wine_barrel_01", "at": [0.0, 0.32], "pitch": 90, "yaw": 90},
        ]},
    ]},
    "chest": {"yaw": "none", "variants": [
        {"id": "treasure", "parts": [{"model": "polyhaven/treasure_chest"}]},
        {"id": "travel", "parts": [{"model": "polyhaven/wooden_military_crate"}]},
    ]},
    "urn": {"yaw": "random", "variants": [
        {"id": "clay", "parts": [{"model": "polyhaven/planter_pot_clay"}]},
        {"id": "crock", "parts": [{"model": "polyhaven/ceramic_vase_02"}]},
        {"id": "jug", "parts": [{"model": "polyhaven/ceramic_vase_04"}]},
        {"id": "brass", "parts": [{"model": "polyhaven/brass_vase_03"}]},
    ]},
    # ------------------------------------------------------------------------------------------------ lights
    "lantern_post": {"variants": [
        {"id": "timber", "parts": [
            {"model": "envprops/lantern_post_timber"},
            {"model": "polyhaven/wooden_lantern_01", "hang": ["hook", 0], "height": 0.34},
        ], "flames": [{"part": 1, "h": 0.42}]},
        {"id": "iron", "parts": [
            {"model": "envprops/lantern_post_iron"},
            {"model": "polyhaven/Lantern_01", "hang": ["hook", 0], "height": 0.36},
        ], "flames": [{"part": 1, "h": 0.45}]},
    ]},
    "lamp_post": {"variants": [
        {"id": "timber", "parts": [
            {"model": "envprops/lamp_post_timber"},
            {"model": "polyhaven/wooden_lantern_01", "sit": ["seat", 0], "height": 0.4},
        ], "flames": [{"part": 1, "h": 0.4}]},
        {"id": "iron", "parts": [
            {"model": "envprops/lamp_post_iron"},
            {"model": "polyhaven/Lantern_01", "hang": ["hook", 0], "height": 0.42},
        ], "flames": [{"part": 1, "h": 0.45}]},
    ]},
    "torch_stand": {"variants": [
        {"id": "iron", "parts": [{"model": "envprops/torch_stand_iron"}]},
        {"id": "post", "parts": [{"model": "envprops/torch_stand_post"}]},
    ]},
    "brazier": {"variants": [
        {"id": "tripod", "parts": [{"model": "envprops/brazier_tripod"}]},
        {"id": "pedestal", "parts": [{"model": "envprops/brazier_stone"}]},
    ]},
    "campfire": {"variants": [
        {"id": "pit", "parts": [
            {"model": "polyhaven/stone_fire_pit", "length": 1.05},
            {"model": "envprops/campfire_logs", "y": 0.02},
        ]},
        {"id": "ring", "parts": [{"model": "envprops/campfire_ring"}]},
    ]},
    # ---------------------------------------------------------------------------------------------- dungeon
    "cage": {"variants": [
        {"id": "iron", "parts": [{"model": "envprops/cage_iron"}]},
        {"id": "timber", "parts": [{"model": "envprops/cage_timber"}]},
        {"id": "round", "parts": [{"model": "envprops/cage_round"}]},
    ]},
    "alarm_gong": {"variants": [
        {"id": "gong", "parts": [{"model": "envprops/gong"}]},
        {"id": "bell", "parts": [{"model": "envprops/alarm_bell"}]},
    ]},
}

# Kinds that stay built from shapes (with the PBR surface sets), and why.
PROCEDURAL = {}
