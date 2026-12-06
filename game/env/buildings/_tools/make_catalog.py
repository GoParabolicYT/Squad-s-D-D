"""Writes game/env/data/buildings.json and one tiny scene per recipe in game/env/buildings/scenes/.
Run from the project root: python -I game/env/buildings/_tools/make_catalog.py .
Edit the recipes and kinds here, then regenerate; the tests (tests/unit/test_env_buildings.gd) check the result."""
import json
import os
import sys

ROOT = sys.argv[1]
CELL = 1.524

R = {}

def rec(rid, **kw):
    R[rid] = kw

# --- cottages ---------------------------------------------------------------------------------------------
rec("cottage_timber_thatch", type="house", footprint_m=[9.1, 7.6], walls="timber_frame", roof=["gable", "gable", "hip"], roof_mat=["thatch", "thatch"], pitch=52.0, chimney="gable", porch=[False, False, True], wall_mat=["plaster", "plaster", "daub"])
rec("cottage_stone_thatch", type="house", footprint_m=[9.1, 7.0], walls="stone", roof=["gable", "gable", "hip"], porch=[False, True], roof_mat=["thatch_old", "thatch"], pitch=50.0, chimney="gable", wall_mat="stone")
rec("cottage_plaster_slate", type="house", footprint_m=[8.5, 7.0], walls="plaster", roof="gable", roof_mat="slate", pitch=42.0, chimney="gable", porch=True)
rec("cottage_timber_shingle", type="house", footprint_m=[9.1, 7.6], walls="timber_frame", roof="hip", roof_mat="shingle", pitch=44.0, chimney="ridge", porch=True, close_studding=True)
rec("cottage_log", type="house", footprint_m=[8.0, 6.5], walls="log", roof="gable", roof_mat=["shingle", "thatch_old"], pitch=40.0, chimney="gable", porch=[True, False], plinth_h=0.3)
rec("cottage_stone_tile", type="house", footprint_m=[9.1, 7.6], walls="stone", roof="hip", roof_mat="tile", pitch=38.0, chimney="ridge", wall_mat="stone_warm", trim_mat="cut_stone")
rec("cottage_herbalist", type="house", footprint_m=[10.7, 9.1], walls="timber_frame", roof="gable", roof_mat="thatch_old", pitch=53.0, chimney="gable", porch=True, wall_mat="plaster", weather=0.8, porch_depth=1.9, porch_wide=1.3)
rec("cottage_looted", type="house", footprint_m=[10.7, 10.7], walls="timber_frame", roof=["gable", "gable", "hip"], wall_mat=["plaster", "daub"], roof_mat=["thatch", "thatch_old"], pitch=50.0, chimney="gable", state="looted")
rec("cottage_looted_stone", type="house", footprint_m=[10.7, 10.7], walls="stone", roof=["gable", "hip"], roof_mat=["thatch_old", "shingle"], pitch=48.0, chimney="gable", state="looted")
rec("cottage_burned", type="house", footprint_m=[10.7, 10.7], walls="timber_frame", roof="gable", roof_mat="thatch", pitch=50.0, chimney="gable", state="burned")
# --- two-storey houses, tavern ------------------------------------------------------------------------------
rec("house_jetty", type="house", footprint_m=[9.1, 7.6], floors=2, walls="stone_timber", jetty=0.4, roof="gable", roof_mat=["tile", "slate"], pitch=44.0, chimney="gable", wall_mat="stone")
rec("house_timber2", type="house", footprint_m=[9.1, 7.6], floors=2, walls="timber_frame", roof="gable", roof_mat=["thatch", "shingle"], pitch=50.0, chimney="gable", porch=True)
rec("house_stone2", type="house", footprint_m=[9.1, 7.6], floors=2, walls="stone", roof="hip", roof_mat="slate", pitch=40.0, chimney="ridge", wall_mat="stone_slate")
rec("tavern_large", type="house", footprint_m=[18.3, 12.2], floors=2, walls="stone_timber", jetty=0.45, roof="gable", roof_mat="slate", pitch=44.0, chimney="gable", porch=True, porch_wide=1.6, porch_depth=2.0, door_w=1.6, wall_mat="stone_warm", win_spacing=2.6, door_lantern=True)
rec("inn_timber", type="house", footprint_m=[15.2, 10.7], floors=2, walls="timber_frame", roof="gable", roof_mat="thatch", pitch=50.0, chimney="gable", porch=True, porch_wide=1.4, door_w=1.5, close_studding=True, door_lantern=True)
# --- barns, sheds ------------------------------------------------------------------------------------------
rec("barn_planks", type="house", footprint_m=[12.2, 15.2], walls="planks", ground_h=4.2, plinth_h=0.35, roof="gable", roof_mat=["thatch", "thatch_old"], pitch=50.0, chimney="none", windows="small", win_spacing=4.5, shutters="closed", doors=[{"side": "w", "at": 0.0, "w": 3.0, "h": 3.0}], loft_door={"side": "s", "at": 0.0, "w": 1.5}, interior="dark", wall_mat="clapboard", doors_out=True)
rec("barn_boards", type="house", footprint_m=[12.2, 15.2], walls="planks", ground_h=4.4, plinth_h=0.4, roof="gable", roof_mat="shingle", pitch=46.0, chimney="none", windows="small", win_spacing=5.0, shutters="closed", doors=[{"side": "w", "at": 0.0, "w": 3.0, "h": 3.0}], loft_door={"side": "n", "at": 0.0, "w": 1.5}, wall_mat="planks", doors_out=True)
rec("barn_looted", type="house", footprint_m=[12.2, 15.2], walls="planks", ground_h=4.2, plinth_h=0.35, roof="gable", roof_mat="thatch_old", pitch=50.0, chimney="none", windows="small", win_spacing=4.5, shutters="closed", doors=[{"side": "w", "at": 0.0, "w": 3.0, "h": 3.0}], loft_door={"side": "s", "at": 0.0, "w": 1.5}, state="looted", wall_mat="clapboard", doors_out=True)
rec("shed_lean", type="house", footprint_m=[4.5, 3.0], walls="planks", ground_h=2.2, plinth_h=0.2, roof="lean_to", roof_mat="shingle", pitch=22.0, chimney="none", windows="none", ridge="x", wall_mat="planks_grey")
# --- halls ---------------------------------------------------------------------------------------------------
rec("great_hall", type="house", footprint_m=[24.4, 15.2], walls="hall", ground_h=3.8, plinth_h=0.6, roof="gable", roof_mat="shingle#0", pitch=48.0, overhang=0.8, chimney="none", horns=True, louvre=True, porch=True, porch_wide=1.6, porch_depth=2.4, door_w=2.4, door_h=2.8, doors=[{"side": "s", "at": 0.0, "w": 2.4, "h": 2.8, "double": True, "id": "hall_doors"}], windows="high", win_w=0.7, win_h=0.9, win_spacing=3.2, shutters="open", weather=0.55, door_lantern=True)
rec("great_hall_repair", type="house", footprint_m=[24.4, 15.2], walls="hall", ground_h=3.8, plinth_h=0.6, roof="gable", roof_mat="shingle#0", pitch=48.0, overhang=0.8, chimney="none", horns=True, porch=True, porch_wide=1.6, porch_depth=2.4, door_w=2.4, door_h=2.8, doors=[{"side": "s", "at": 0.0, "w": 2.4, "h": 2.8, "double": True, "id": "hall_doors"}], windows="high", win_w=0.7, win_h=0.9, win_spacing=3.2, shutters="open", state="repair")
rec("longhouse_thatch", type="house", footprint_m=[18.0, 8.0], walls="hall", ground_h=2.6, plinth_h=0.45, roof="gable", roof_mat="thatch", pitch=52.0, overhang=0.7, chimney="none", louvre=True, windows="high", win_w=0.6, win_h=0.7)
# --- towers -------------------------------------------------------------------------------------------------
rec("watchtower_stone", type="tower", style="stone", footprint_m=[7.6, 7.6], floors=3, floor_h=3.2, wall_mat="stone_slate", top="crenel_roof", door={"side": "s", "at": 1.5})
rec("watchtower_stone_open", type="tower", style="stone", footprint_m=[7.6, 7.6], floors=3, floor_h=3.2, wall_mat="stone", top="crenel", door={"side": "s", "at": 0.0})
rec("watchtower_timber", type="tower", style="timber", footprint_m=[3.6, 3.6], platform_h=6.0, roof_mat="shingle")
# --- palisades, gates ---------------------------------------------------------------------------------------
rec("palisade_patched", type="palisade", length=3.05, patched=True)
rec("palisade_logs", type="palisade", length=3.05, patched=False, log_mat="bark")
rec("palisade_old", type="palisade", length=3.05, patched=True, log_mat="bark_grey", h_min=2.3, h_max=2.9)
rec("palisade_gate", type="gate", opening=6.1, gate_h=3.3, roof_mat="shingle", wing=0.0)
rec("palisade_gate_wings", type="gate", opening=4.6, gate_h=3.2, roof_mat="shingle", wing=3.05)
rec("stronghold_gate", type="stronghold_gate", opening=3.05, wing=3.5)
# --- bridges, docks ----------------------------------------------------------------------------------------
rec("bridge_stone", type="bridge_stone", width=6.1, length=10.7, span=7.6, deck_y=0.03, bed_y=-1.7)
rec("bridge_stone_narrow", type="bridge_stone", width=4.0, length=9.0, span=6.0, deck_y=0.03, bed_y=-1.5, face_mat="ashlar")
rec("bridge_timber", type="bridge_timber", width=3.6, length=10.0, deck_y=0.03, bed_y=-1.6)
rec("dock_timber", type="dock", width=3.0, length=9.0, deck_y=0.06, bed_y=-1.6)
rec("dock_long", type="dock", width=2.4, length=13.7, deck_y=0.06, bed_y=-1.8)
rec("dock_pier_model", type="model", model="res://assets/hq/polyhaven/modular_wooden_pier/modular_wooden_pier_4k.gltf", target_len=0.0, base_y=-1.6)
# --- village pieces -------------------------------------------------------------------------------------------
rec("well_shingle", type="well", roof_mat="shingle", stone_mat="stone_layer")
rec("well_slate", type="well", roof_mat="slate", stone_mat="stone")
rec("fence_rail", type="fence", style="rail", length=3.05)
rec("fence_wattle", type="fence", style="wattle", length=3.05)
rec("fence_picket", type="fence", style="picket", length=3.05)
rec("wall_dry", type="wall_dry", length=3.05, height=1.0)
rec("wall_dry_low", type="wall_dry", length=3.05, height=0.7, stone_mat="stone")
# --- ruins and stone pieces -------------------------------------------------------------------------------------
rec("ruin_wall_tall", type="ruin_wall", length=3.05, height=2.8, thickness=0.6)
rec("ruin_wall_low", type="ruin_wall", length=3.05, height=1.6, thickness=0.6)
rec("pillar_round", type="pillar", radius=0.32, height=2.5)
rec("pillar_tall", type="pillar", radius=0.3, height=3.0)
rec("broken_column", type="broken_column", radius=0.32, height=2.6)
rec("arch_stone", type="arch", span=2.0, pier_h=2.2, depth=0.6)
rec("fountain_stone", type="fountain", radius=1.45)
rec("stairs_stone_up", type="stairs_up", width=1.3, depth=2.8, rise=1.4, steps=7)
rec("stairs_stone_down", type="stairs_down", width=1.4, depth=2.0, steps=6, drop=1.2)
rec("spiral_stone", type="spiral_stairs", height=2.7, radius=1.05, steps=12)
rec("scaffold_timber", type="scaffolding", length=3.0, depth=1.4, height=3.0)

K = {}

def kind(kid, label, category, recipes, cells, blocks_move=True, blocks_sight=True, tags=(), props_id=None):
    vs = []
    for rid in recipes:
        r = R[rid]
        fp = r.get("footprint_m")
        if not fp:
            fp = [round(cells[0] * CELL, 3), round(cells[1] * CELL, 3)]
        vs.append({"scene": "res://game/env/buildings/scenes/%s.tscn" % rid, "recipe": rid, "scale": 1.0,
                   "footprint_m": fp, "y_offset": 0.0, "collision": "none",
                   "lod": {"method": "visibility_ranges", "levels": ["body", "detail", "far"]}, "fit": "params"})
    K[kid] = {"label": label, "category": category, "cells": cells, "blocks_move": blocks_move, "blocks_sight": blocks_sight,
              "tags": list(tags), "variants": vs, "wind": False}
    if props_id:
        K[kid]["replaces_prop"] = props_id

# Architectural kinds from game/table/data/props.json (ids kept).
kind("well", "Well", "town", ["well_shingle", "well_slate"], [1.2, 1.2], True, False, ["water", "village square"], "well")
kind("fountain", "Fountain", "town", ["fountain_stone"], [2.0, 2.0], True, False, ["plaza", "water"], "fountain")
kind("pillar", "Pillar", "dungeon", ["pillar_round", "pillar_tall"], [0.8, 0.8], True, True, ["column", "temple"], "pillar")
kind("broken_column", "Broken column", "ruins", ["broken_column"], [1.4, 0.8], True, False, ["column", "ancient"], "broken_column")
kind("ruin_wall", "Ruined wall", "ruins", ["ruin_wall_tall", "ruin_wall_low"], [2.0, 0.4], True, True, ["wall", "ancient", "cover"], "ruin_wall")
kind("arch", "Stone arch", "ruins", ["arch_stone"], [2.2, 0.5], False, False, ["gate", "doorway", "ancient"], "arch")
kind("palisade", "Palisade section", "camp", ["palisade_patched", "palisade_logs", "palisade_old"], [2.0, 0.4], True, True, ["stockade", "fort", "wall", "stakes"], "palisade")
kind("fence", "Fence", "town", ["fence_rail", "fence_wattle", "fence_picket"], [2.0, 0.2], True, False, ["farm", "pen"], "fence")
kind("stairs_up", "Stairs up", "dungeon", ["stairs_stone_up"], [1.0, 2.0], False, False, ["stairway", "upstairs"], "stairs_up")
kind("stairs_down", "Stairs down", "dungeon", ["stairs_stone_down"], [1.0, 1.4], False, False, ["exit", "descend", "stairway"], "stairs_down")
kind("spiral_stairs", "Spiral stairs", "dungeon", ["spiral_stone"], [1.6, 1.6], False, False, ["stairway", "tower"], "spiral_stairs")
kind("scaffolding", "Repair scaffolding", "town", ["scaffold_timber"], [2.0, 1.0], True, False, ["repair", "builders", "construction"], "scaffolding")
# Whole buildings.
kind("cottage", "Cottage", "buildings", ["cottage_timber_thatch", "cottage_stone_thatch", "cottage_plaster_slate", "cottage_timber_shingle", "cottage_log", "cottage_stone_tile"], [6.0, 5.0], tags=["house", "home", "village"])
kind("cottage_looted", "Looted cottage", "buildings", ["cottage_looted", "cottage_looted_stone"], [7.0, 7.0], tags=["house", "raided", "looted"])
kind("cottage_burned", "Burned cottage", "buildings", ["cottage_burned"], [7.0, 7.0], tags=["house", "fire", "ruin"])
kind("herbalist_cottage", "Herbalist's cottage", "buildings", ["cottage_herbalist"], [7.0, 6.0], tags=["house", "herbs", "healer"])
kind("house", "Two-storey house", "buildings", ["house_jetty", "house_timber2", "house_stone2"], [6.0, 5.0], tags=["house", "town"])
kind("tavern", "Tavern", "buildings", ["tavern_large", "inn_timber"], [12.0, 8.0], tags=["inn", "tavern", "alehouse"])
kind("barn", "Barn", "buildings", ["barn_planks", "barn_boards"], [8.0, 10.0], tags=["farm", "hay", "barn"])
kind("barn_looted", "Looted barn", "buildings", ["barn_looted"], [8.0, 10.0], tags=["farm", "raided"])
kind("shed", "Shed", "buildings", ["shed_lean"], [3.0, 2.0], tags=["farm", "store"])
kind("great_hall", "Great hall", "buildings", ["great_hall", "longhouse_thatch"], [16.0, 10.0], tags=["hall", "elder", "meeting"])
kind("great_hall_repair", "Great hall under repair", "buildings", ["great_hall_repair"], [16.0, 10.0], tags=["hall", "burned", "repair"])
kind("watchtower", "Stone watchtower", "buildings", ["watchtower_stone", "watchtower_stone_open"], [5.0, 5.0], tags=["tower", "lookout", "guard"])
kind("timber_watchtower", "Timber watchtower", "buildings", ["watchtower_timber"], [3.0, 3.0], tags=["tower", "lookout"])
kind("palisade_gate", "Palisade gate", "camp", ["palisade_gate", "palisade_gate_wings"], [4.8, 0.6], True, True, ["gate", "stockade"])
kind("stronghold_gate", "Stronghold gate", "camp", ["stronghold_gate"], [7.0, 1.8], True, True, ["goblin", "fort", "gate"])
kind("bridge_stone", "Stone bridge", "town", ["bridge_stone", "bridge_stone_narrow"], [4.0, 7.0], False, False, ["bridge", "river", "crossing"])
kind("bridge_timber", "Timber bridge", "town", ["bridge_timber"], [2.4, 6.6], False, False, ["bridge", "river"])
kind("dock", "Dock", "town", ["dock_timber", "dock_long"], [2.0, 6.0], False, False, ["pier", "jetty", "boats"])
kind("stone_wall_low", "Dry-stone wall", "town", ["wall_dry", "wall_dry_low"], [2.0, 0.4], True, False, ["wall", "field", "farm"])

doc = {
    "about": "Building and architecture kinds for EnvLibrary (stream env_buildings). 'kinds' follow the shared catalog format (category, variants[{scene, scale, footprint_m, y_offset, collision, lod}], wind); each variant's scene is a BuildingNode (game/env/buildings/building_node.gd) that builds itself from its 'recipe'. Pass params to EnvLibrary.build / BuildingNode.env_build to fit a building to a map: footprint_m [w, d] (metres on the wall centre lines), doors [{side n|s|e|w, at (m from the side's middle), w, h, open, id}], windows 'auto'|'none'|[...], state intact|looted|burned|repair, interior 'dark'|'none', collision 'box'|'none' (variants say collision 'none' because BuildingNode adds its own wall-box collider on EnvLibrary's environment layer; params collision 'none' turns it off). 'fit': 'params' means: do not scale the instance to a footprint, pass footprint_m instead (scaling would stretch the 4K textures). BuildingFit.params_for_prop(prop, map) builds those params from a table map's walls. 'replaces_prop' names the game/table/data/props.json kind it stands in for. 'cells' is the default footprint in 5-ft cells for the DM palette.",
    "version": 1,
    "kinds": K,
    "recipes": R,
}
os.makedirs(os.path.join(ROOT, "game", "env", "data"), exist_ok=True)
with open(os.path.join(ROOT, "game", "env", "data", "buildings.json"), "w", encoding="utf-8", newline="\n") as f:
    json.dump(doc, f, indent=1)
sd = os.path.join(ROOT, "game", "env", "buildings", "scenes")
os.makedirs(sd, exist_ok=True)
for rid in R:
    name = "".join(w.capitalize() for w in rid.split("_"))
    text = ('[gd_scene load_steps=2 format=3]\n\n'
            '[ext_resource type="Script" path="res://game/env/buildings/building_node.gd" id="1_bn"]\n\n'
            '[node name="%s" type="Node3D"]\nscript = ExtResource("1_bn")\nrecipe_id = "%s"\n') % (name, rid)
    with open(os.path.join(sd, rid + ".tscn"), "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
print(len(K), "kinds", len(R), "recipes")
