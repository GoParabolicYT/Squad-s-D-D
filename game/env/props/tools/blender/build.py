"""Build env_props models in a private headless Blender:

    LANTERN_ROOT=<project> blender --background --factory-startup \
        --python game/env/props/tools/blender/build.py -- [--preview <dir>] <model> [<model> ...]

Each model is a function in models.py (or models_*.py) named build_<model>(); it returns (objects, flames).
Output: assets/hq/envprops/<model>/<model>.gltf + .bin + build.json (size, tris, flames).
"""
import importlib
import os
import sys
import traceback

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import kit  # noqa: E402

MODULES = ["models", "models_camp", "models_dungeon", "models_town", "models_magic"]


def find(name):
    for mod in MODULES:
        try:
            m = importlib.import_module(mod)
        except ModuleNotFoundError:
            continue
        fn = getattr(m, "build_" + name, None)
        if fn is not None:
            return fn
    return None


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    preview = None
    names = []
    i = 0
    while i < len(argv):
        if argv[i] == "--preview":
            preview = argv[i + 1]
            i += 2
            continue
        names.append(argv[i])
        i += 1
    failed = []
    for name in names:
        fn = find(name)
        if fn is None:
            print("NO BUILDER", name)
            failed.append(name)
            continue
        try:
            kit.reset()
            res = fn()
            objs, flames = res[0], res[1]
            anchors = res[2] if len(res) > 2 else {}
            objs = [kit.join(objs, name)]  # one mesh, one surface per material: few draw calls
            lo, hi, off = kit.ground(objs)
            kit.bake_ao(objs)
            gd = {k: [round(v[0] + off.x, 4), round(v[2] + off.z, 4), round(-(v[1] + off.y), 4)] for k, v in anchors.items()}
            kit.export(name, objs, flames=[(f[0] + off.x, f[1] + off.y, f[2] + off.z) for f in flames],
                       extra={"anchors": gd})
            if preview:
                kit.preview(name, preview)
        except Exception:
            traceback.print_exc()
            failed.append(name)
    print("BUILD DONE", len(names) - len(failed), "ok;", "failed:", failed)


main()
