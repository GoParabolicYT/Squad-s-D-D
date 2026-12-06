"""Cuts the lobby's hero portraits out of the party showcase's "faces" render.

    python -I tools/ui/crop_hero_portraits.py

Reads showcase/renders/05_faces.png (1920x1080: four gold-framed portraits, rendered by the showcase) and,
for heroes beyond the first four, 05b_faces_more.png (same layout; its first tile is the fifth hero) and
writes ui/theme/hero_portraits/<hero id>.webp, 420x560 (3:4), cut inside each gold frame and above the name
plate. Heroes without a portrait get a painted crest in the lobby instead (ui/widgets/hero_card.gd).
Re-run it after re-rendering the showcase. Needs Pillow.
"""
from __future__ import annotations

import os
import sys

from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
RENDERS = os.path.join(ROOT, "showcase", "renders")
OUT = os.path.join(ROOT, "ui", "theme", "hero_portraits")

# Left edge inside each gold frame, in the render's order. Frames are 427 px wide with 4 px borders,
# picture area y 194..793; the name plates start at y 758, so the cut stops at 754.
SHEETS = [
    ("05_faces.png", [("greythorn", 64), ("avander", 524), ("itachi", 984), ("brisky", 1444)]),
    ("05b_faces_more.png", [("vax", 64)]),
]
TOP, WIDTH, HEIGHT = 194, 420, 560


def main() -> int:
    os.makedirs(OUT, exist_ok=True)
    cut = 0
    for sheet, heroes in SHEETS:
        source = os.path.join(RENDERS, sheet)
        if not os.path.exists(source):
            print(f"missing {source}")
            if sheet == SHEETS[0][0]:
                return 1
            continue  # the extra sheet only exists once the showcase has more than four heroes
        with Image.open(source) as img:
            rgb = img.convert("RGB")
            if rgb.size != (1920, 1080):
                print(f"expected a 1920x1080 render in {sheet}, got {rgb.size}")
                return 1
            for hero, left in heroes:
                part = rgb.crop((left, TOP, left + WIDTH, TOP + HEIGHT))
                dest = os.path.join(OUT, f"{hero}.webp")
                part.save(dest, "WEBP", quality=90, method=6)
                print(f"{hero}: {os.path.basename(dest)} ({os.path.getsize(dest) // 1024} KB)")
                cut += 1
    return 0 if cut else 1


if __name__ == "__main__":
    sys.exit(main())
