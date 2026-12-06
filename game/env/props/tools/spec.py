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
        {"id": "plank", "parts": [
            {"model": "polyhaven/wooden_crate_01"},
            {"model": "polyhaven/wooden_crate_01", "on": 0, "yaw": 86},
        ]},
        {"id": "marked", "parts": [{"model": "polyhaven/wooden_crate_02"}]},
        {"id": "lidded", "parts": [
            {"model": "polyhaven/wooden_military_crate"},
            {"model": "polyhaven/wooden_military_crate", "on": 0, "yaw": 4},
        ]},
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
            {"model": "polyhaven/wine_barrel_01", "at": [0.0, -0.1], "on": 0, "pitch": 90, "yaw": 90},
        ]},
    ]},
    "chest": {"yaw": "none", "variants": [
        {"id": "treasure", "parts": [{"model": "polyhaven/treasure_chest"}]},
        {"id": "travel", "parts": [{"model": "polyhaven/wooden_military_crate"}]},
    ]},
    "urn": {"yaw": "random", "variants": [
        {"id": "clay", "parts": [{"model": "polyhaven/planter_pot_clay", "height": 0.5}]},
        {"id": "crock", "parts": [{"model": "polyhaven/ceramic_vase_02", "height": 0.7}]},
        {"id": "jug", "parts": [{"model": "polyhaven/ceramic_vase_04", "height": 0.75}]},
        {"id": "brass", "parts": [{"model": "polyhaven/brass_vase_03", "height": 0.6}]},
    ]},
    # ------------------------------------------------------------------------------------------------ lights
    "lantern_post": {"overhang": True, "variants": [
        {"id": "timber", "parts": [
            {"model": "envprops/lantern_post_timber"},
            {"model": "polyhaven/wooden_lantern_01", "hang": ["hook", 0], "height": 0.34},
        ], "flames": [{"part": 1, "h": 0.42}]},
        {"id": "iron", "parts": [
            {"model": "envprops/lantern_post_iron"},
            {"model": "polyhaven/Lantern_01", "hang": ["hook", 0], "height": 0.36},
        ], "flames": [{"part": 1, "h": 0.45}]},
    ]},
    "lamp_post": {"overhang": True, "variants": [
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
    "weapon_rack": {"variants": [
        {"id": "standing", "parts": [{"model": "envprops/weapon_rack_frame"}]},
        {"id": "armed", "parts": [
            {"model": "envprops/weapon_rack_frame"},
            {"model": "polyhaven/antique_estoc", "sit": ["slot0", 0], "height": 1.05},
            {"model": "polyhaven/ornate_war_hammer", "sit": ["slot1", 0], "height": 0.8},
            {"model": "polyhaven/ornate_medieval_mace", "sit": ["slot2", 0], "height": 0.7},
        ]},
        {"id": "barracks", "parts": [{"model": "envprops/weapon_rack_wall"}]},
    ]},
    "armor_stand": {"variants": [
        {"id": "plate", "parts": [{"model": "envprops/armor_stand_plate"}]},
        {"id": "leather", "parts": [{"model": "envprops/armor_stand_leather"}]},
    ]},
    "strongbox": {"yaw": "flip", "variants": [
        {"id": "oak", "parts": [{"model": "envprops/strongbox_oak"}]},
        {"id": "iron", "parts": [{"model": "envprops/strongbox_iron"}]},
    ]},
    "arrow_barrel": {"yaw": "random", "variants": [
        {"id": "open", "parts": [{"model": "envprops/arrow_barrel"}]},
        {"id": "basket", "parts": [
            {"model": "polyhaven/wicker_basket_02", "height": 0.5},
            {"model": "envprops/arrow_bundle", "on": 0, "y": -0.42},
        ]},
    ]},
    "loot_pile": {"yaw": "random", "variants": [
        {"id": "hoard", "parts": [
            {"model": "envprops/loot_coins"},
            {"model": "polyhaven/brass_goblets", "sit": ["a", 0], "height": 0.2},
            {"model": "polyhaven/brass_vase_03", "sit": ["b", 0], "height": 0.32},
            {"model": "polyhaven/brass_pot_02", "sit": ["c", 0], "height": 0.18},
        ]},
        {"id": "chest", "parts": [
            {"model": "polyhaven/treasure_chest", "length": 0.8, "at": [0.0, 0.25]},
            {"model": "envprops/loot_coins", "at": [0.1, -0.35]},
        ]},
    ]},
    "junk_throne": {"variants": [
        {"id": "goblin", "parts": [{"model": "envprops/junk_throne"}]},
    ]},
    "coffin": {"variants": [
        {"id": "closed", "parts": [{"model": "envprops/coffin_wood", "yaw": 90}]},
        {"id": "open", "parts": [{"model": "envprops/coffin_open", "yaw": 90}]},
    ]},
    "sarcophagus": {"variants": [
        {"id": "stone", "parts": [{"model": "envprops/sarcophagus", "yaw": 90}]},
    ]},
    "cell_bars": {"variants": [
        {"id": "door", "parts": [{"model": "envprops/cell_bars"}]},
    ]},
    "spike_trap": {"variants": [
        {"id": "pit", "parts": [{"model": "envprops/spike_trap"}]},
    ]},
    "lever": {"variants": [
        {"id": "floor", "parts": [{"model": "envprops/lever"}]},
    ]},
    "trapdoor": {"variants": [
        {"id": "planks", "parts": [{"model": "envprops/trapdoor"}]},
    ]},
    "pit_trap": {"variants": [
        {"id": "open", "parts": [{"model": "envprops/pit_trap"}]},
    ]},
    "bones": {"yaw": "random", "variants": [
        {"id": "scatter", "parts": [{"model": "envprops/bones_scatter"}]},
    ]},
    "banner": {"tint": ["banner"], "variants": [
        {"id": "standard", "parts": [{"model": "envprops/banner_standard"}]},
        {"id": "hanging", "parts": [{"model": "envprops/banner_hanging"}]},
    ]},
    "ladder": {"variants": [
        {"id": "wood", "parts": [{"model": "envprops/ladder"}]},
        {"id": "rope", "parts": [{"model": "envprops/ladder_rope"}]},
    ]},
    "wall_trophy_arms": {"overhang": True, "variants": [
        {"id": "shield", "parts": [
            {"model": "envprops/trophy_plaque"},
            {"model": "polyhaven/wooden_axe", "hang": ["face", 0], "drop": -0.36, "height": 0.62, "roll": 32, "dz": 0.02},
            {"model": "polyhaven/wooden_axe_02", "hang": ["face", 0], "drop": -0.36, "height": 0.62, "roll": -32, "dz": 0.02},
            {"model": "polyhaven/kite_shield", "hang": ["face", 0], "drop": -0.3, "height": 0.6, "dz": 0.07},
        ]},
        {"id": "blades", "parts": [
            {"model": "envprops/trophy_plaque"},
            {"model": "polyhaven/ornate_war_hammer", "hang": ["face", 0], "drop": -0.34, "height": 0.62, "roll": 30, "dz": 0.03},
            {"model": "polyhaven/ornate_medieval_mace", "hang": ["face", 0], "drop": -0.34, "height": 0.6, "roll": -30, "dz": 0.03},
            {"model": "polyhaven/antique_estoc", "hang": ["face", 0], "drop": 0.05, "height": 0.85, "roll": 90, "dz": 0.06},
        ]},
    ]},
    "skull_trophy": {"overhang": True, "variants": [
        {"id": "horned", "parts": [{"model": "envprops/skull_trophy"}]},
    ]},
    "hunting_trophy": {"overhang": True, "variants": [
        {"id": "stag", "parts": [{"model": "envprops/hunting_trophy"}]},
        {"id": "bull", "parts": [
            {"model": "envprops/trophy_plaque"},
            {"model": "polyhaven/bull_head", "hang": ["face", 0], "drop": -0.25, "height": 0.5, "dz": 0.12},
        ]},
    ]},
    # ------------------------------------------------------------------------------------------------- camp
    "sack": {"yaw": "random", "variants": [
        {"id": "tied", "parts": [{"model": "envprops/sack_tied"}]},
        {"id": "open", "parts": [{"model": "envprops/sack_open"}]},
        {"id": "heap", "parts": [{"model": "envprops/sack_heap"}]},
    ]},
    "hay_bale": {"yaw": "flip", "variants": [
        {"id": "single", "parts": [{"model": "envprops/hay_bale"}]},
        {"id": "stacked", "parts": [{"model": "envprops/hay_bales_stacked"}]},
        {"id": "broken", "parts": [{"model": "envprops/hay_loose"}]},
    ]},
    "firewood_pile": {"variants": [
        {"id": "stacked", "parts": [{"model": "envprops/firewood_stack"}]},
        {"id": "heap", "parts": [{"model": "envprops/firewood_heap"}]},
    ]},
    "bedroll": {"variants": [
        {"id": "laid", "parts": [{"model": "envprops/bedroll_laid"}]},
        {"id": "rolled", "parts": [{"model": "envprops/bedroll_rolled"}]},
    ]},
    "supplies": {"yaw": "flip", "variants": [
        {"id": "pack", "parts": [{"model": "envprops/supplies_pack"}]},
        {"id": "basket", "parts": [
            {"model": "polyhaven/wicker_basket_01", "height": 0.32, "at": [-0.28, 0.05]},
            {"model": "envprops/pack", "at": [0.25, 0.0], "yaw": -20},
        ]},
    ]},
    "straw_pile": {"yaw": "random", "variants": [
        {"id": "heap", "parts": [{"model": "envprops/straw_pile"}]},
        {"id": "bedding", "parts": [{"model": "envprops/straw_bedding"}]},
    ]},
    "bedding_pile": {"yaw": "random", "variants": [
        {"id": "furs", "parts": [{"model": "envprops/bedding_furs"}]},
        {"id": "straw", "parts": [{"model": "envprops/straw_bedding"}]},
    ]},
    "log_seat": {"yaw": "flip", "variants": [
        {"id": "log", "parts": [{"model": "envprops/log_seat"}]},
        {"id": "bench", "parts": [{"model": "envprops/log_bench"}]},
    ]},
    "rope_coil": {"yaw": "random", "variants": [
        {"id": "coil", "parts": [{"model": "envprops/rope_coil"}]},
        {"id": "hank", "parts": [{"model": "envprops/rope_coil_hank"}]},
    ]},
    "hide_rack": {"overhang": True, "variants": [
        {"id": "frame", "parts": [{"model": "envprops/hide_rack"}]},
    ]},
    "tent": {"variants": [
        {"id": "aframe", "parts": [{"model": "envprops/tent_aframe", "yaw": 90}]},
        {"id": "leanto", "parts": [{"model": "envprops/tent_leanto"}]},
    ]},
    "trophy_totem": {"tint": ["banner"], "variants": [
        {"id": "skulls", "parts": [{"model": "envprops/trophy_totem"}]},
    ]},
    # ------------------------------------------------------------------------------------------------- town
    "rowboat": {"variants": [
        {"id": "oars", "parts": [{"model": "envprops/rowboat"}]},
    ]},
    "cart": {"variants": [
        {"id": "empty", "parts": [{"model": "envprops/cart_empty", "yaw": 90}]},
        {"id": "hay", "parts": [{"model": "envprops/cart_hay", "yaw": 90}]},
        {"id": "sacks", "parts": [{"model": "envprops/cart_sacks", "yaw": 90}]},
    ]},
    "market_stall": {"variants": [
        {"id": "awning", "parts": [
            {"model": "envprops/market_stall"},
            {"model": "polyhaven/wicker_basket_01", "sit": ["top0", 0], "height": 0.26},
            {"model": "polyhaven/planter_pot_clay", "sit": ["top1", 0], "height": 0.22},
            {"model": "polyhaven/wicker_basket_02", "sit": ["top2", 0], "height": 0.3},
        ]},
        {"id": "bare", "parts": [{"model": "envprops/market_stall"}]},
    ]},
    "notice_board": {"variants": [
        {"id": "roofed", "parts": [{"model": "envprops/notice_board"}]},
        {"id": "slate", "parts": [{"model": "polyhaven/standing_chalkboard_01", "height": 1.5}]},
    ]},
    "hanging_sign": {"overhang": True, "variants": [
        {"id": "chains", "parts": [{"model": "envprops/hanging_sign"}]},
    ]},
    "signpost": {"overhang": True, "yaw": "random", "variants": [
        {"id": "three", "parts": [{"model": "envprops/signpost"}]},
    ]},
    "lumber_stack": {"variants": [
        {"id": "planks", "parts": [{"model": "envprops/lumber_stack"}]},
        {"id": "worked", "parts": [
            {"model": "envprops/lumber_stack"},
            {"model": "polyhaven/handsaw_wood", "on": 0, "at": [0.3, 0.05], "length": 0.6, "roll": 90, "yaw": 20},
            {"model": "polyhaven/wooden_hammer_01", "on": 0, "at": [-0.35, -0.1], "height": 0.3, "pitch": 90, "yaw": -30},
        ]},
    ]},
    "sawhorse": {"variants": [
        {"id": "plank", "parts": [{"model": "envprops/sawhorse"}]},
        {"id": "saw", "parts": [
            {"model": "envprops/sawhorse"},
            {"model": "polyhaven/handsaw_wood", "sit": ["top", 0], "length": 0.6, "roll": 90, "yaw": 15},
        ]},
    ]},
    "anvil": {"variants": [
        {"id": "stump", "parts": [{"model": "envprops/anvil"}]},
        {"id": "smithy", "parts": [
            {"model": "envprops/anvil"},
            {"model": "polyhaven/wooden_hammer_01", "on": 0, "at": [0.08, 0.06], "height": 0.3, "pitch": 90, "yaw": 70},
        ]},
    ]},
    "throne": {"variants": [
        {"id": "oak", "parts": [{"model": "envprops/throne"}]},
    ]},
    "signal_horn": {"overhang": True, "variants": [
        {"id": "tripod", "parts": [{"model": "envprops/signal_horn"}]},
    ]},
    "statue": {"variants": [
        {"id": "figure", "parts": [{"model": "polyhaven/gothic_statue", "height": 1.75}]},
        {"id": "bust", "parts": [
            {"model": "envprops/plinth"},
            {"model": "polyhaven/marble_bust_01", "sit": ["top", 0], "height": 0.62},
        ]},
        {"id": "horse", "parts": [
            {"model": "envprops/plinth_low"},
            {"model": "polyhaven/horse_statue_01", "sit": ["top", 0], "height": 0.95},
        ]},
    ]},
    # -------------------------------------------------------------------------------------- ruins, wreckage
    "rubble": {"yaw": "random", "variants": [
        {"id": "masonry", "parts": [{"model": "envprops/rubble_stone"}]},
        {"id": "burnt", "parts": [{"model": "envprops/rubble_timber"}]},
    ]},
    "charred_beam": {"yaw": "flip", "variants": [
        {"id": "beam", "parts": [{"model": "envprops/charred_beam"}]},
    ]},
    "broken_crate": {"yaw": "random", "variants": [
        {"id": "smashed", "parts": [{"model": "envprops/broken_crate"}]},
        {"id": "spilled", "parts": [
            {"model": "envprops/broken_crate"},
            {"model": "polyhaven/food_apple_01", "at": [0.12, 0.22], "height": 0.08},
            {"model": "polyhaven/food_apple_01", "at": [0.3, 0.36], "height": 0.08, "yaw": 70},
            {"model": "polyhaven/food_apple_01", "at": [-0.2, 0.4], "height": 0.08, "yaw": 150},
        ]},
    ]},
    "overturned_table": {"variants": [
        {"id": "side", "parts": [{"model": "envprops/overturned_table"}]},
        {"id": "tipped", "parts": [{"model": "envprops/overturned_table_b"}]},
    ]},
    "toppled_stool": {"yaw": "random", "variants": [
        {"id": "three_leg", "parts": [{"model": "envprops/toppled_stool"}]},
        {"id": "broken", "parts": [{"model": "envprops/toppled_stool_b"}]},
    ]},
    # ------------------------------------------------------------------------------------------- furniture
    "map_table": {"variants": [
        {"id": "war", "parts": [{"model": "envprops/map_table"}]},
        {"id": "feast", "parts": [
            {"model": "envprops/map_table"},
            {"model": "polyhaven/brass_goblets", "on": 0, "at": [0.62, 0.38], "height": 0.18},
            {"model": "polyhaven/food_apple_01", "on": 0, "at": [-0.7, 0.4], "height": 0.08},
        ]},
    ]},
    "ledger_desk": {"variants": [
        {"id": "clerk", "parts": [{"model": "envprops/ledger_desk"}]},
        {"id": "lamplit", "flames": [{"part": 1, "h": 0.45}], "parts": [
            {"model": "envprops/ledger_desk"},
            {"model": "polyhaven/wooden_lantern_01", "on": 0, "at": [0.52, -0.18], "height": 0.32},
        ]},
    ]},
    "potion_shelf": {"variants": [
        {"id": "apothecary", "parts": [{"model": "envprops/potion_shelf"}]},
    ]},
    "herb_rack": {"variants": [
        {"id": "drying", "parts": [{"model": "envprops/herb_rack"}]},
        {"id": "harvest", "parts": [
            {"model": "envprops/herb_rack"},
            {"model": "polyhaven/wicker_basket_01", "at": [0.35, 0.12], "height": 0.12},
        ]},
    ]},
    # ------------------------------------------------------------------------------- wave 5 (models_magic.py)
    "rug": {"yaw": "flip", "tint": ["rug_cloth"], "variants": [
        {"id": "woven", "parts": [{"model": "envprops/rug_woven", "yaw": 90}]},
        {"id": "runner", "parts": [{"model": "envprops/rug_runner", "yaw": 90}]},
        {"id": "hide", "parts": [{"model": "envprops/rug_hide", "yaw": 90}]},
    ]},
    "lectern": {"variants": [
        {"id": "oak", "parts": [{"model": "envprops/lectern"}]},
        {"id": "iron", "parts": [{"model": "envprops/lectern_iron"}]},
    ]},
    "service_counter": {"variants": [
        {"id": "plain", "parts": [{"model": "envprops/service_counter"}]},
        {"id": "stocked", "parts": [
            {"model": "envprops/service_counter"},
            {"model": "polyhaven/brass_goblets", "y": 1.04, "at": [0.25, 0.05], "height": 0.18},
            {"model": "polyhaven/ceramic_vase_04", "y": 1.04, "at": [-1.05, 0.08], "height": 0.3},
            {"model": "polyhaven/ceramic_vase_02", "y": 1.04, "at": [-0.85, 0.12], "height": 0.22},
        ]},
    ]},
    "altar": {"variants": [
        {"id": "stone", "parts": [
            {"model": "envprops/altar_stone"},
            {"model": "polyhaven/brass_pot_02", "y": 1.03, "at": [0.0, 0.05], "height": 0.09},
        ]},
        {"id": "shrine", "parts": [{"model": "envprops/altar_bone"}]},
    ]},
    "runestone": {"yaw": "flip", "variants": [
        {"id": "carved", "parts": [{"model": "envprops/runestone"}]},
    ]},
    "orb_pedestal": {"variants": [
        {"id": "column", "parts": [
            {"model": "envprops/plinth"},
            {"model": "envprops/orb", "sit": ["top", 0]},
        ]},
        {"id": "low", "parts": [
            {"model": "envprops/plinth_low"},
            {"model": "envprops/orb", "sit": ["top", 0], "height": 0.45},
        ]},
    ]},
    "warded_pedestal": {"variants": [
        {"id": "orb", "parts": [
            {"model": "envprops/ward_ring"},
            {"model": "envprops/plinth"},
            {"model": "envprops/orb", "sit": ["top", 1]},
        ]},
        {"id": "bust", "parts": [
            {"model": "envprops/ward_ring"},
            {"model": "envprops/plinth"},
            {"model": "polyhaven/marble_bust_01", "sit": ["top", 1], "height": 0.5},
        ]},
    ]},
    "spyglass_stand": {"yaw": "random", "variants": [
        {"id": "brass", "parts": [{"model": "envprops/spyglass_stand"}]},
    ]},
    "exam_table": {"variants": [
        {"id": "strapped", "parts": [{"model": "envprops/exam_table"}]},
    ]},
    "herb_table": {"variants": [
        {"id": "mortar", "parts": [{"model": "envprops/herb_table"}]},
        {"id": "basket", "parts": [
            {"model": "envprops/herb_table"},
            {"model": "polyhaven/wicker_basket_02", "at": [0.55, 0.38], "height": 0.22},
        ]},
    ]},
    "fish_rack": {"variants": [
        {"id": "drying", "parts": [{"model": "envprops/fish_rack"}]},
    ]},
    "fishing_nets": {"yaw": "random", "variants": [
        {"id": "heap", "parts": [{"model": "envprops/fishing_nets"}]},
    ]},
    "wine_press": {"variants": [
        {"id": "screw", "parts": [{"model": "envprops/wine_press"}]},
    ]},
}

# Kinds that stay built from shapes (with the PBR surface sets), and why.
PROCEDURAL = {
    "magic_circle": "a glowing ground decal: the table's emissive rings are resolution-free and read better than a mesh",
    "bloodstain": "a flat stain decal (no solid part); the table's shader-made splat stays",
    "scorch_mark": "a flat soot decal (no solid part); the table's shader-made mark stays",
    "portal": "a magic effect, not a prop: it belongs with the VFX stream's shaders",
}
