"""Cuts the Settings > Graphics example pictures out of the 4K captures.

    python -I tools/ui/crop_graphics_examples.py <folder with the captures>

The captures come from tools/ui/capture_graphics_examples.gd (one full 3840x2160 PNG per option). For each
setting in ui/theme/graphics_examples/examples.json this takes its 'crop' rectangle from the capture each
option uses, resizes it to 'size' and writes ui/theme/graphics_examples/<slug>__<option>.webp.
Close-ups are enlarged with nearest-neighbour so pixels and edges stay honest (no smoothing that would hide
the difference); whole-scene views are reduced with Lanczos. Needs Pillow.
"""
from __future__ import annotations

import json
import os
import sys

from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
EXAMPLES = os.path.join(ROOT, "ui", "theme", "graphics_examples")


def main() -> int:
    if len(sys.argv) != 2:
        print(__doc__)
        return 2
    captures = sys.argv[1]
    with open(os.path.join(EXAMPLES, "examples.json"), encoding="utf-8") as fh:
        data = json.load(fh)
    written = 0
    for key, spec in data["settings"].items():
        if "images" not in spec:
            continue
        x, y, w, h = spec["crop"]
        out_w, out_h = spec["size"]
        enlarge = out_w > w
        for option, capture in spec["images"].items():
            src = os.path.join(captures, capture + ".png")
            if not os.path.exists(src):
                print(f"missing capture {capture}.png for {key} = {option}")
                return 1
            with Image.open(src) as img:
                part = img.convert("RGB").crop((x, y, x + w, y + h))
                part = part.resize((out_w, out_h), Image.Resampling.NEAREST if enlarge else Image.Resampling.LANCZOS)
                dest = os.path.join(EXAMPLES, f"{spec['slug']}__{option}.webp")
                part.save(dest, "WEBP", quality=88, method=6)
                written += 1
                print(f"{key} = {option}: {os.path.basename(dest)} ({os.path.getsize(dest) // 1024} KB)")
    print(f"{written} pictures written")
    return 0


if __name__ == "__main__":
    sys.exit(main())
