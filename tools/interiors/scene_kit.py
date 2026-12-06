"""Lantern scene kit: build table scenes (format "lantern.scene", version 1) in code, and check them.

Generic and reusable (no campaign content). A recipe makes a Scene, draws rooms and walls on the 5 ft grid
(x east, y south, a cell's centre is n + 0.5), places props, lights, terrain and creatures, then writes the
JSON that the table screen's "Load scene" button reads (game/table/scene_io.gd).

    from scene_kit import Scene
    s = Scene("Old mill", 16, 12, ambient="dim", environment="golden_hour")
    s.box(2, 2, 14, 10)                                   # walls round a room + its floor
    s.door((7, 10), (8, 10))                              # a door in the south wall
    s.window((3, 2), (5, 2))
    s.against("bookshelf", "n", 2, 6.0)                   # flush against the north wall
    s.prop("table", 8.0, 6.0, rot=90)
    s.light(8.0, 6.0, preset="candle")
    s.token("Miller", 9.5, 6.5, facing=180)
    s.entrance(7.5, 9.5, "front door")
    s.write("old_mill.scene.json")                        # and s.check() to validate in-process

Walls are kept as unit edges on grid lines and merged into long segments on output, so rooms that share a
wall never double it, and doors/windows/openings cut it cleanly. Caves use carve() + cave_walls(), which
traces the outline of the carved cells and softens it (cut corners, a little seeded jitter).

The written file carries an extra "nav" block (ignored by the loader): the floor cells and entrance cells,
so `validate` can run the reachability audit from the file alone.

CLI:  python -I scene_kit.py validate <file.scene.json ...>   (exit code 1 if any file has errors)

Checks: the schema rules (required fields, enums, ranges), everything inside the map, at most 256 walls
(one wall command), no prop overlapping a wall or a blocking prop, no creature standing in a solid prop,
every door set into a wall line, and the reachability audit: a flood fill from every entrance over
8-neighbour steps between cell centres, using the table's own movement rules (core/interiors/nav_grid.gd):
a step is blocked when the line crosses a wall, a locked door or a blocking prop's outline (grown 0.02),
closed unlocked doors open, no diagonal corner cutting and no diagonal through a doorway, and a cell
whose centre is inside a blocking prop can't be stood on. Areas behind locked doors are reported apart
(reachable once the lock is opened); floor cells, doors or creatures that can't be reached even then are
errors, and so is any step out of the declared floor (a gap in the walls).
"""
from __future__ import annotations

import json
import math
import os
import random
import re
import sys
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", ".."))
CATALOGUES = [os.path.join(ROOT, "game", "table", "data", "props.json"),
              os.path.join(ROOT, "game", "interiors", "data", "props_interiors.json")]
ENV_PRESETS = os.path.join(ROOT, "game", "table", "data", "environment_presets.json")
VISION_RULES = os.path.join(ROOT, "core", "table", "data", "vision_rules.json")

FORMAT, VERSION = "lantern.scene", 1
MAX_WALLS = 256
WALL_KINDS = {"wall": (True, True, True), "window": (True, False, False), "door": (True, True, True),
              "secret": (True, True, True), "one_way": (True, True, True), "invisible": (True, False, False),
              "curtain": (False, True, True)}
SIZES = ["tiny", "small", "medium", "large", "huge", "gargantuan"]
FOOTPRINT = {"tiny": 1, "small": 1, "medium": 1, "large": 2, "huge": 3, "gargantuan": 4}
AMBIENT = ["bright", "dim", "dark"]
ID_RE = re.compile(r"^[A-Za-z0-9_-]{1,48}$")
DEF_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]{0,47}$")
HEX_RE = re.compile(r"^[0-9a-fA-F]{6}$")
# Floor-level and wall-high decorations: they may sit under/over furniture without counting as overlap.
FLAT_DEFS = {"rug", "rubble", "bones", "tall_grass", "flowers", "magic_circle", "spike_trap", "pool", "scorch_mark",
             "bloodstain", "pit_trap", "trapdoor", "straw_pile", "bedding_pile", "loot_pile", "glow_mushrooms",
             "fishing_nets", "broken_crate", "rope_coil", "charred_beam"}
HIGH_DEFS = {"hunting_trophy", "skull_trophy", "wall_trophy_arms", "hanging_sign"}
# A terrain area's "kind": what the ground looks like there, for the renderers (grass, ground materials, water).
# The rules come from the area's own cost/obscured fields, never from the kind. The table's presets (WallModule.
# TERRAIN_KINDS) are tall_grass, undergrowth and fog; the rest are looks only:
#   water: river (deep, flowing: swimming), stream (shallow, flowing: a ford or a wade), pond (still water: a
#     pond, a pool, a flooded cave floor);
#   ground: mud, path (a footpath or trodden track), road (a cart road: ruts, packed earth), ditch, rubble
#     (rubble, ash, a collapsed ceiling).
# Ground areas are usually cost 1 (ground(), ground_path()): they change the look, not the walk.
WATER_KINDS = ("river", "stream", "pond")
GROUND_KINDS = ("mud", "path", "road", "ditch", "rubble")
TERRAIN_KINDS = ("", "tall_grass", "undergrowth", "fog") + WATER_KINDS + GROUND_KINDS
# Door precedence when edges are drawn twice (a door cut into a wall survives a later wall over it).
_RANK = {"wall": 0, "invisible": 0, "one_way": 1, "window": 2, "curtain": 3, "door": 4, "secret": 4}

_catalogue_cache: dict | None = None


def catalogue() -> dict:
    """Every prop def the table knows: props.json plus props_interiors.json (id -> def, with "_src")."""
    global _catalogue_cache
    if _catalogue_cache is None:
        out = {}
        for path in CATALOGUES:
            if os.path.exists(path):
                with open(path, encoding="utf-8") as f:
                    for k, v in json.load(f).get("props", {}).items():
                        if k not in out:
                            out[k] = dict(v, _src=os.path.basename(path))
        _catalogue_cache = out
    return _catalogue_cache


def _load(path, key):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f).get(key, {})
    except OSError:
        return None


def facing(a, b) -> float:
    """Degrees a creature at a faces to look at b (0 = east, 90 = south)."""
    return round(math.degrees(math.atan2(b[1] - a[1], b[0] - a[0])) % 360.0, 1)


def seed_of(text: str) -> int:
    return zlib.crc32(text.encode("utf-8")) & 0x7FFFFFFF


# ====================================================================================== the builder

class Scene:
    def __init__(self, name: str, cols: int, rows: int, ambient: str = "dim", environment: str = "dungeon_torchlight"):
        self.name, self.cols, self.rows = name, int(cols), int(rows)
        self.ambient, self.environment = ambient, environment
        self.edges: dict = {}          # ("h"|"v", x, y) -> {"kind", "group", "door", "id"}
        self.opened: set = set()       # unit edges explicitly left open
        self.free: list = []           # free wall segments (caves, diagonal walls)
        self.floor: set = set()        # walkable cells (x, y)
        self.cave: set = set()         # carved cells whose outline cave_walls() traces
        self.lights, self.terrain, self.props, self.tokens = [], [], [], []
        self.entrances: list = []      # [x, y, label]
        self.rng = random.Random(seed_of(name))
        self._group = 0
        self._ids: set = set()

    # ------------------------------------------------------------------ edges
    @staticmethod
    def _units(a, b):
        (x0, y0), (x1, y1) = a, b
        if y0 == y1:
            lo, hi = sorted((int(x0), int(x1)))
            return [("h", x, int(y0)) for x in range(lo, hi)]
        if x0 == x1:
            lo, hi = sorted((int(y0), int(y1)))
            return [("v", int(x0), y) for y in range(lo, hi)]
        raise ValueError("grid walls must be horizontal or vertical: %s -> %s" % (a, b))

    def _put(self, a, b, kind, door=None, wid=None, force=False):
        self._group += 1
        for e in self._units(a, b):
            old = self.edges.get(e)
            if kind == "wall" and (e in self.opened):
                continue
            if old is not None and not force and _RANK[old["kind"]] > _RANK[kind]:
                continue
            self.edges[e] = {"kind": kind, "group": self._group if kind in ("door", "secret") else 0, "door": door, "id": wid}

    def wall(self, a, b, kind="wall"):
        """A straight wall along a grid line (kind wall/window/curtain/invisible/one_way)."""
        self._put(a, b, kind)

    def hwall(self, y, x0, x1, kind="wall"):
        self._put((x0, y), (x1, y), kind)

    def vwall(self, x, y0, y1, kind="wall"):
        self._put((x, y0), (x, y1), kind)

    def box(self, x0, y0, x1, y1, floor=True, walls=True):
        """A rectangular room: walls round (x0, y0)-(x1, y1) (grid lines) and its cells as floor."""
        if walls:
            self.hwall(y0, x0, x1); self.hwall(y1, x0, x1); self.vwall(x0, y0, y1); self.vwall(x1, y0, y1)
        if floor:
            self.floor_rect(x0, y0, x1, y1)

    def door(self, a, b, open=False, locked=False, id=None, kind="door"):
        """A door (or "secret" door) between grid points a and b, cut into whatever wall is there."""
        self._put(a, b, kind, {"open": bool(open), "locked": bool(locked)}, id, force=True)
        for e in self._units(a, b):
            self.opened.discard(e)

    def secret(self, a, b, locked=False, id=None):
        self.door(a, b, open=False, locked=locked, id=id, kind="secret")

    def window(self, a, b):
        self._put(a, b, "window", force=True)

    def curtain(self, a, b):
        self._put(a, b, "curtain", force=True)

    def opening(self, a, b):
        """Leave a gap (archway, open passage): removes walls on those edges, now and later."""
        for e in self._units(a, b):
            self.edges.pop(e, None)
            self.opened.add(e)

    def seg(self, a, b, kind="wall", door=None, id=None):
        """A free wall segment anywhere (diagonal walls, cave outlines)."""
        w = {"a": [round(a[0], 3), round(a[1], 3)], "b": [round(b[0], 3), round(b[1], 3)], "kind": kind}
        if kind in ("door", "secret"):
            w["door"] = door or {"open": False, "locked": False}
        if id:
            w["id"] = id
        self.free.append(w)

    def poly_walls(self, pts, closed=True, kind="wall"):
        n = len(pts)
        for i in range(n if closed else n - 1):
            self.seg(pts[i], pts[(i + 1) % n], kind)

    # ------------------------------------------------------------------ floor and caves
    def floor_rect(self, x0, y0, x1, y1):
        for y in range(int(y0), int(y1)):
            for x in range(int(x0), int(x1)):
                self.floor.add((x, y))

    def unfloor_rect(self, x0, y0, x1, y1):
        for y in range(int(y0), int(y1)):
            for x in range(int(x0), int(x1)):
                self.floor.discard((x, y))
                self.cave.discard((x, y))

    def carve(self, cells):
        for c in cells:
            c = (int(c[0]), int(c[1]))
            if 0 <= c[0] < self.cols and 0 <= c[1] < self.rows:
                self.cave.add(c)
                self.floor.add(c)

    def carve_rect(self, x0, y0, x1, y1):
        self.carve((x, y) for y in range(int(y0), int(y1)) for x in range(int(x0), int(x1)))

    def blob(self, cx, cy, rx, ry, rough=0.22, seed=0):
        """Cells of a rough ellipse centred on (cx, cy) with radii rx, ry (cells)."""
        rng = random.Random(seed_of("%s:%s:%s:%s" % (self.name, cx, cy, seed)))
        out = []
        for y in range(int(cy - ry - 2), int(cy + ry + 3)):
            for x in range(int(cx - rx - 2), int(cx + rx + 3)):
                dx, dy = (x + 0.5 - cx) / rx, (y + 0.5 - cy) / ry
                ang = math.atan2(dy, dx)
                wob = 1.0 + rough * (0.6 * math.sin(3 * ang + rng.random() * 0.4 + seed) + 0.4 * math.sin(5 * ang + seed * 1.7))
                if dx * dx + dy * dy <= wob * wob:
                    out.append((x, y))
        return out

    def tunnel(self, pts, width=2):
        """Cells along a polyline (cell coordinates), `width` cells wide."""
        out = set()
        r = width / 2.0
        for (ax, ay), (bx, by) in zip(pts, pts[1:]):
            n = int(max(abs(bx - ax), abs(by - ay)) * 4) + 1
            for i in range(n + 1):
                t = i / n
                px, py = ax + (bx - ax) * t, ay + (by - ay) * t
                for y in range(int(py - r - 1), int(py + r + 2)):
                    for x in range(int(px - r - 1), int(px + r + 2)):
                        if abs(x + 0.5 - px) <= r and abs(y + 0.5 - py) <= r:
                            out.add((x, y))
        return out

    def cave_walls(self, chamfer=0.5, jitter=0.1, seed=0):
        """Wall segments round the carved cells (not where they meet other floor, a built wall or the map
        edge). Corners are cut (stair-stepped outlines become straight diagonals through the edge midpoints,
        which never cross a line between two floor-cell centres) and the vertices get a little seeded jitter,
        so the rock looks worn by water rather than drawn on graph paper. Endpoints of built walls and doors
        stay exactly in place, so a door can be set into a cave passage."""
        changed = True
        while changed:   # close diagonal pinch points (two cells touching only at a corner)
            changed = False
            for (x, y) in sorted(self.cave):
                for dx, dy in ((1, 1), (1, -1)):
                    if (x + dx, y + dy) in self.cave and (x + dx, y) not in self.floor and (x, y + dy) not in self.floor:
                        self.carve([(x + dx, y)]); changed = True
        F = self.floor
        inb = lambda c: 0 <= c[0] < self.cols and 0 <= c[1] < self.rows
        pinned = set()
        for (o, x, y) in self.edges:
            pinned.update([(x, y), (x + 1, y)] if o == "h" else [(x, y), (x, y + 1)])
        nxt = {}   # directed boundary edges, floor on the right (y down)
        for (x, y) in self.cave:
            for (dx, dy, a, b, e) in ((0, -1, (x, y), (x + 1, y), ("h", x, y)), (1, 0, (x + 1, y), (x + 1, y + 1), ("v", x + 1, y)),
                                      (0, 1, (x + 1, y + 1), (x, y + 1), ("h", x, y + 1)), (-1, 0, (x, y + 1), (x, y), ("v", x, y))):
                n = (x + dx, y + dy)
                if n in F or not inb(n) or e in self.edges:
                    continue
                nxt.setdefault(a, []).append(b)
        rng = random.Random(seed_of("%s:cave:%d" % (self.name, seed)))
        incoming = {}
        for a, bs in nxt.items():
            for b in bs:
                incoming[b] = incoming.get(b, 0) + 1

        def walk(start):
            pts, cur = [start], start
            while nxt.get(cur):
                cur = nxt[cur].pop()
                pts.append(cur)
                if cur == start:
                    break
            return pts
        chains = []
        for a in sorted(nxt):
            if incoming.get(a, 0) == 0 and nxt.get(a):
                chains.append(walk(a))
        for a in sorted(nxt):
            while nxt.get(a):
                chains.append(walk(a))
        col = lambda p0, p1, p2: abs((p1[0] - p0[0]) * (p2[1] - p1[1]) - (p1[1] - p0[1]) * (p2[0] - p1[0])) < 1e-9
        border = lambda p: p[0] in (0, self.cols) or p[1] in (0, self.rows)
        for pts in chains:
            closed = len(pts) > 3 and pts[0] == pts[-1]
            if closed:
                pts = pts[:-1]
                k = next((i for i, p in enumerate(pts) if p in pinned), None)
                if k is not None:      # start a pinned loop at a pinned point so it stays put
                    pts = pts[k:] + pts[:k]
            fixed = lambda i: (not closed and i in (0, len(pts) - 1)) or pts[i] in pinned
            # turning points only (pinned points always kept)
            keep = []
            n = len(pts)
            for i in range(n):
                if fixed(i) or (closed or 0 < i < n - 1) and not col(pts[i - 1], pts[i], pts[(i + 1) % n]):
                    keep.append(i)
            simp = [pts[i] for i in keep]
            fx = [fixed(i) for i in keep]
            m = len(simp)
            out, ofx = [], []
            for i, v in enumerate(simp):
                if fx[i] or (not closed and i in (0, m - 1)):
                    out.append(v); ofx.append(True); continue
                pv, nv = simp[i - 1], simp[(i + 1) % m]
                din = (v[0] - pv[0], v[1] - pv[1]); lin = math.hypot(*din)
                dout = (nv[0] - v[0], nv[1] - v[1]); lout = math.hypot(*dout)
                c = min(chamfer, lin * (0.5 if not fx[i - 1] else 0.45), lout * (0.5 if not fx[(i + 1) % m] else 0.45))
                for q in ((v[0] - din[0] / lin * c, v[1] - din[1] / lin * c), (v[0] + dout[0] / lout * c, v[1] + dout[1] / lout * c)):
                    q = (round(q[0], 6), round(q[1], 6))
                    if out and abs(out[-1][0] - q[0]) < 1e-6 and abs(out[-1][1] - q[1]) < 1e-6:
                        continue
                    out.append(q); ofx.append(False)
            if closed and len(out) > 1 and abs(out[0][0] - out[-1][0]) < 1e-6 and abs(out[0][1] - out[-1][1]) < 1e-6:
                out.pop(); ofx.pop()
            # merge collinear runs (stair steps become one diagonal)
            changed = True
            while changed and len(out) > 3:
                changed = False
                L = len(out)
                for i in range(L):
                    if ofx[i] or (not closed and i in (0, L - 1)):
                        continue
                    if col(out[i - 1], out[i], out[(i + 1) % L]):
                        del out[i]; del ofx[i]; changed = True
                        break
            pts2 = []
            for q, f in zip(out, ofx):
                if f or jitter <= 0:
                    pts2.append(q); continue
                jx = 0.0 if q[0] in (0, self.cols) else rng.uniform(-jitter, jitter)
                jy = 0.0 if q[1] in (0, self.rows) else rng.uniform(-jitter, jitter)
                pts2.append((q[0] + jx, q[1] + jy))
            # drop slivers: a point within 0.1 of the previous one (pinned points win)
            clean, cfx = [], []
            for q, f in zip(pts2, ofx):
                if clean and math.dist(clean[-1], q) < 0.1:
                    if f and not cfx[-1]:
                        clean[-1], cfx[-1] = q, True
                    continue
                clean.append(q); cfx.append(f)
            if closed and len(clean) > 2 and math.dist(clean[0], clean[-1]) < 0.1:
                if cfx[-1] and not cfx[0]:
                    clean[0] = clean[-1]
                clean.pop(); cfx.pop()
            self.poly_walls(clean, closed=closed)

    # ------------------------------------------------------------------ props
    def prop(self, def_id, x, y, rot=0.0, scale=1.0, label=None, color=None, seed=None, size=None,
             blocks_move=None, blocks_sight=None, light=None):
        d = catalogue().get(def_id, {})
        bm = bool(d.get("blocks_move", False) if blocks_move is None else blocks_move)
        if bm and int(round(rot)) % 90 == 0 and abs(rot - round(rot)) < 1e-9:
            # keep a solid prop's edges off cell centres, where "is this square blocked?" would be a coin toss
            w, dd = self.dims(def_id, rot, scale, size)
            for axis, half in ((0, w / 2.0), (1, dd / 2.0)):
                c = float(x if axis == 0 else y)
                for edge in (c - half, c + half):
                    if abs((edge % 1.0) - 0.5) < 0.04:
                        c += 0.07 if edge < c else -0.07
                        break
                if axis == 0:
                    x = c
                else:
                    y = c
        p = {"def": def_id, "label": label if label is not None else d.get("label", def_id.replace("_", " ").capitalize()),
             "x": round(float(x), 3), "y": round(float(y), 3), "rot": round(float(rot) % 360.0, 2), "scale": round(float(scale), 3),
             "size": list(size or d.get("size", [1.0, 1.0])),
             "blocks_move": bool(d.get("blocks_move", False) if blocks_move is None else blocks_move),
             "blocks_sight": bool(d.get("blocks_sight", False) if blocks_sight is None else blocks_sight),
             "seed": int(self.rng.randint(0, 99999) if seed is None else seed)}
        lt = light if light is not None else d.get("light")
        if lt:
            p["light"] = {"bright": lt.get("bright", 0), "dim": lt["dim"], "color": lt.get("color", "ffb46b")}
        if color:
            p["color"] = color
        self.props.append(p)
        return p

    def find_spot(self, def_id, x, y, rot=0.0, scale=1.0, size=None, radius=3.0, step=0.2, margin=0.1):
        """The nearest point to (x, y) where the prop sits on floor, clear of walls and of solid props
        (searched in rings out to `radius` cells). Returns (x, y), or the original point if none fits."""
        walls = [(tuple(w["a"]), tuple(w["b"])) for w in self._walls()]
        solids = [corners(p, -0.03) for p in self.props if p.get("blocks_move") or p.get("blocks_sight")]
        sz = list(size or catalogue().get(def_id, {}).get("size", [1.0, 1.0]))
        rings = int(radius / step)
        for k in range(rings + 1):
            n = max(1, 8 * k)
            for i in range(n):
                a = 2 * math.pi * i / n
                cx, cy = x + math.cos(a) * k * step, y + math.sin(a) * k * step
                rec = {"x": cx, "y": cy, "rot": rot, "scale": scale, "size": sz}
                grown = corners(rec, margin)
                if any(not (0 <= gx <= self.cols and 0 <= gy <= self.rows) for gx, gy in grown):
                    continue
                if any((int(math.floor(gx)), int(math.floor(gy))) not in self.floor for gx, gy in corners(rec, -0.05)):
                    continue
                if any(seg_hits_poly(a2, b2, grown) for a2, b2 in walls if abs(a2[0] - cx) < 8 and abs(a2[1] - cy) < 8 or abs(b2[0] - cx) < 8 and abs(b2[1] - cy) < 8):
                    continue
                mine = corners(rec, -0.03)
                if any(convex_overlap(mine, q) for q in solids):
                    continue
                return round(cx, 3), round(cy, 3)
        return x, y

    def prop_near(self, def_id, x, y, rot=0.0, scale=1.0, radius=3.0, **kw):
        """prop() at the nearest free spot to (x, y) (see find_spot)."""
        fx, fy = self.find_spot(def_id, x, y, rot, scale, kw.get("size"), radius)
        return self.prop(def_id, fx, fy, rot=rot, scale=scale, **kw)

    def dims(self, def_id, rot=0.0, scale=1.0, size=None):
        w, d = size or catalogue().get(def_id, {}).get("size", [1.0, 1.0])
        if int(round(rot)) % 180 == 90:
            w, d = d, w
        return w * scale, d * scale

    def against(self, def_id, side, line, at, gap=0.12, scale=1.0, **kw):
        """A prop with its back flush to a wall: side n/s/e/w is where the wall is (the prop faces away),
        `line` the wall's grid line, `at` the position along the wall (the prop's centre)."""
        rot = {"n": 0, "s": 180, "e": 90, "w": 270}[side]
        _w, d = catalogue().get(def_id, {}).get("size", [1.0, 1.0]) if "size" not in kw else kw["size"]
        off = d * scale / 2.0 + gap
        if side == "n":
            return self.prop(def_id, at, line + off, rot=rot, scale=scale, **kw)
        if side == "s":
            return self.prop(def_id, at, line - off, rot=rot, scale=scale, **kw)
        if side == "w":
            return self.prop(def_id, line + off, at, rot=rot, scale=scale, **kw)
        return self.prop(def_id, line - off, at, rot=rot, scale=scale, **kw)

    def headboard(self, def_id, side, line, at, gap=0.12, scale=1.0, **kw):
        """A long prop whose back end is its -x end (a bed's headboard) pushed against a wall on `side`."""
        rot = {"w": 0, "n": 90, "e": 180, "s": 270}[side]
        length = (kw.get("size") or catalogue().get(def_id, {}).get("size", [1.0, 1.0]))[0]
        off = length * scale / 2.0 + gap
        x, y = {"w": (line + off, at), "e": (line - off, at), "n": (at, line + off), "s": (at, line - off)}[side]
        return self.prop(def_id, x, y, rot=rot, scale=scale, **kw)

    def row(self, def_id, x, y, dx, dy, n, rot=0.0, jitter_rot=0.0, scale=1.0, **kw):
        out = []
        for i in range(n):
            out.append(self.prop(def_id, x + dx * i, y + dy * i, rot=rot + self.rng.uniform(-jitter_rot, jitter_rot), scale=scale, **kw))
        return out

    def scatter(self, def_ids, x0, y0, x1, y1, n, min_gap=0.7, rot=True, **kw):
        """n props picked from def_ids at seeded spots in the rect, kept apart and off walls (best effort)."""
        placed = []
        tries = 0
        while len(placed) < n and tries < n * 40:
            tries += 1
            x, y = self.rng.uniform(x0, x1), self.rng.uniform(y0, y1)
            if any(math.hypot(x - a, y - b) < min_gap for a, b in placed):
                continue
            placed.append((x, y))
            self.prop(self.rng.choice(def_ids), x, y, rot=self.rng.uniform(0, 360) if rot else 0, **kw)
        return placed

    def table_set(self, x, y, rot=0, seats="chair", per_side=2, ends=False, def_id="table", label=None, seat_color=None, scale=1.0):
        """A table with seats round it (chairs/stools face the table)."""
        t = self.prop(def_id, x, y, rot=rot, label=label, scale=scale)
        w, d = self.dims(def_id, rot, scale)
        horiz = int(round(rot)) % 180 == 0
        long_len = w if horiz else d
        short_len = d if horiz else w
        sw = catalogue().get(seats, {}).get("size", [0.4, 0.4])
        off = short_len / 2 + max(sw) / 2 + 0.06
        for side in (-1, 1):
            if seats == "bench":
                sx, sy = (x, y + side * (short_len / 2 + 0.26)) if horiz else (x + side * (short_len / 2 + 0.26), y)
                self.prop("bench", sx, sy, rot=0 if horiz else 90, scale=min(1.0, long_len / 1.2), color=seat_color)
                continue
            for i in range(per_side):
                f = (i + 0.5) / per_side - 0.5
                along = f * long_len * 0.9
                jit = self.rng.uniform(-0.05, 0.05)
                if horiz:
                    self.prop(seats, x + along + jit, y + side * off, rot=(0 if side < 0 else 180) + self.rng.uniform(-12, 12), color=seat_color)
                else:
                    self.prop(seats, x + side * off, y + along + jit, rot=(270 if side < 0 else 90) + self.rng.uniform(-12, 12), color=seat_color)
        if ends and seats != "bench":
            eo = long_len / 2 + max(sw) / 2 + 0.06
            for side in (-1, 1):
                if horiz:
                    self.prop(seats, x + side * eo, y, rot=(270 if side < 0 else 90), color=seat_color)
                else:
                    self.prop(seats, x, y + side * eo, rot=(0 if side < 0 else 180), color=seat_color)
        return t

    # ------------------------------------------------------------------ lights, terrain, creatures
    def light(self, x, y, preset=None, bright=None, dim=None, color=None, label=None, enabled=True):
        l = {"x": round(float(x), 3), "y": round(float(y), 3)}
        if preset:
            l["preset"] = preset
        if bright is not None:
            l["bright"] = bright
        if dim is not None:
            l["dim"] = dim
        if color:
            l["color"] = color
        if label:
            l["label"] = label
        if not enabled:
            l["enabled"] = False
        self.lights.append(l)
        return l

    def window_light(self, x, y, dim=15, label="Daylight through the window", color="cfdcff"):
        """A soft cool fill where daylight falls through a window (no bright radius)."""
        return self.light(x, y, bright=0, dim=dim, color=color, label=label)

    def terrain_rect(self, x0, y0, x1, y1, cost=2, label="Difficult terrain", kind=""):
        return self.terrain_poly([[x0, y0], [x1, y0], [x1, y1], [x0, y1]], cost, label, kind)

    def terrain_poly(self, pts, cost=2, label="Difficult terrain", kind=""):
        t = {"poly": [[round(float(p[0]), 3), round(float(p[1]), 3)] for p in pts], "cost": cost, "label": label}
        if kind:
            assert kind in TERRAIN_KINDS, "unknown terrain kind %r (see TERRAIN_KINDS)" % kind
            t["kind"] = kind
        self.terrain.append(t)
        return t

    def ground(self, x0, y0, x1, y1, kind, label):
        """A rectangle of ground that looks different (a lane, a mud patch) but walks as normal ground."""
        return self.terrain_rect(x0, y0, x1, y1, 1, label, kind)

    def ground_path(self, pts, width, kind="path", label="Footpath", cost=1):
        """A winding track along a polyline (cell coordinates), `width` cells wide, as ONE terrain polygon
        (few areas keep path-finding fast). Corners are mitred; points are kept on the map."""
        assert len(pts) >= 2, "a path needs 2+ points"
        r = width / 2.0
        n = len(pts)
        clamp = lambda x, y: [min(max(x, 0.0), float(self.cols)), min(max(y, 0.0), float(self.rows))]
        left, right = [], []
        for i in range(n):
            dirs = []  # unit directions of the segments meeting at this point
            for j in (i - 1, i):
                if 0 <= j < n - 1:
                    dx, dy = pts[j + 1][0] - pts[j][0], pts[j + 1][1] - pts[j][1]
                    ln = math.hypot(dx, dy) or 1.0
                    dirs.append((dx / ln, dy / ln))
            tx, ty = sum(d[0] for d in dirs), sum(d[1] for d in dirs)
            tl = math.hypot(tx, ty) or 1.0
            tx, ty = tx / tl, ty / tl
            # mitre: the offset grows by 1/cos(half the bend) to keep the band `width` wide; capped at 2x
            cos_half = max(0.5, abs(tx * dirs[0][0] + ty * dirs[0][1]))
            k = r / cos_half
            px, py = pts[i]
            left.append(clamp(px - ty * k, py + tx * k))
            right.append(clamp(px + ty * k, py - tx * k))
        return self.terrain_poly(left + right[::-1], cost, label, kind)

    def token(self, name, x, y, size="medium", model="", hp=None, hidden=False, facing_deg=90.0, vision=None,
              speed=30, light=None, conditions=None, color=None, hp_visible=None, **extra):
        t = {"name": name, "at": [float(x), float(y)], "size": size, "model": model, "hidden": bool(hidden),
             "facing": round(float(facing_deg), 1), "speed": speed}
        if hp is not None:
            t["hp"] = {"cur": int(hp), "max": int(hp)} if isinstance(hp, int) else dict(hp)
        if vision:
            t["vision"] = dict(vision)
        if light:
            t["light"] = light
        if conditions:
            t["conditions"] = list(conditions)
        if color:
            t["color"] = color
        if hp_visible:
            t["hp_visible"] = hp_visible
        t.update(extra)
        self.tokens.append(t)
        return t

    def entrance(self, x, y, label=""):
        self.entrances.append([float(x), float(y), label])

    # ------------------------------------------------------------------ output
    def _walls(self):
        out = []
        lines = {}
        for (o, x, y), spec in self.edges.items():
            key = (o, y) if o == "h" else (o, x)
            lines.setdefault(key, []).append(((x if o == "h" else y), spec))
        n = 0
        for key in sorted(lines):
            o, c = key
            runs = sorted(lines[key], key=lambda t: t[0])
            i = 0
            while i < len(runs):
                start, spec = runs[i]
                end = start + 1
                k = i + 1
                while k < len(runs) and runs[k][0] == end and runs[k][1]["kind"] == spec["kind"] and runs[k][1]["group"] == spec["group"] \
                        and runs[k][1].get("id") == spec.get("id"):
                    end += 1
                    k += 1
                a, b = ([start, c], [end, c]) if o == "h" else ([c, start], [c, end])
                w = {"a": a, "b": b, "kind": spec["kind"]}
                if spec["kind"] in ("door", "secret"):
                    w["door"] = dict(spec["door"] or {"open": False, "locked": False})
                n += 1
                w["id"] = spec.get("id") or ("%s%d" % ({"door": "door", "secret": "secret", "window": "win"}.get(spec["kind"], "w"), n))
                out.append(w)
                i = k
        for f in self.free:
            n += 1
            w = dict(f)
            w.setdefault("id", "%s%d" % ("door" if w["kind"] == "door" else "w", n))
            out.append(w)
        return out

    def to_dict(self):
        rows = []
        for y in range(self.rows):
            rows.append("".join("." if (x, y) in self.floor else " " for x in range(self.cols)).rstrip())
        return {"format": FORMAT, "version": VERSION, "name": self.name[:64],
                "map": {"cols": self.cols, "rows": self.rows,
                        "grid": {"type": "square", "cell_px": 128, "offset_px": [0, 0], "feet": 5, "diagonal": "5e"},
                        "ambient": self.ambient, "environment": self.environment, "image": ""},
                "walls": self._walls(), "lights": self.lights, "terrain": self.terrain, "props": self.props,
                "tokens": self.tokens,
                "nav": {"about": "Reachability-audit data for tools/interiors/scene_kit.py (ignored by the loader): "
                                 "entrance cells and the walkable floor ('.' per cell, row by row).",
                        "entrances": self.entrances, "floor": rows}}

    def write(self, path):
        d = self.to_dict()
        os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
        with open(path, "w", encoding="utf-8", newline="\n") as f:
            json.dump(d, f, indent=1, ensure_ascii=False)
            f.write("\n")
        return d

    def check(self, path_hint=""):
        return validate(self.to_dict(), path_hint or self.name)


# ====================================================================================== geometry

def _orient(a, b, c):
    return (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])


def _on_seg(a, b, p, eps=1e-9):
    return min(a[0], b[0]) - eps <= p[0] <= max(a[0], b[0]) + eps and min(a[1], b[1]) - eps <= p[1] <= max(a[1], b[1]) + eps


def seg_cross(p1, p2, q1, q2, eps=1e-9) -> bool:
    """Do two segments meet (touching counts)?"""
    d1, d2 = _orient(q1, q2, p1), _orient(q1, q2, p2)
    d3, d4 = _orient(p1, p2, q1), _orient(p1, p2, q2)
    if ((d1 > eps and d2 < -eps) or (d1 < -eps and d2 > eps)) and ((d3 > eps and d4 < -eps) or (d3 < -eps and d4 > eps)):
        return True
    if abs(d1) <= eps and _on_seg(q1, q2, p1): return True
    if abs(d2) <= eps and _on_seg(q1, q2, p2): return True
    if abs(d3) <= eps and _on_seg(p1, p2, q1): return True
    if abs(d4) <= eps and _on_seg(p1, p2, q2): return True
    return False


def corners(p, grow=0.0):
    """A prop's footprint corners (cells), like PropModule.corners."""
    cx, cy = float(p["x"]), float(p["y"])
    sz = p.get("size", [1, 1])
    sc = float(p.get("scale", 1.0))
    hx, hy = sz[0] * sc * 0.5 + grow, sz[1] * sc * 0.5 + grow
    r = math.radians(float(p.get("rot", 0.0)))
    cs, sn = math.cos(r), math.sin(r)
    out = []
    for kx, ky in ((-hx, -hy), (hx, -hy), (hx, hy), (-hx, hy)):
        out.append((cx + kx * cs - ky * sn, cy + kx * sn + ky * cs))
    return out


def point_in_poly(pt, poly) -> bool:
    inside = False
    n = len(poly)
    for i in range(n):
        a, b = poly[i], poly[(i + 1) % n]
        if (a[1] > pt[1]) != (b[1] > pt[1]):
            x = a[0] + (pt[1] - a[1]) * (b[0] - a[0]) / (b[1] - a[1])
            if pt[0] < x:
                inside = not inside
    return inside


def convex_overlap(P, Q) -> bool:
    for poly in (P, Q):
        n = len(poly)
        for i in range(n):
            ax, ay = poly[i]; bx, by = poly[(i + 1) % n]
            nx, ny = by - ay, ax - bx
            pa = [nx * x + ny * y for x, y in P]
            qa = [nx * x + ny * y for x, y in Q]
            if max(pa) <= min(qa) + 1e-9 or max(qa) <= min(pa) + 1e-9:
                return False
    return True


def seg_hits_poly(a, b, poly) -> bool:
    if point_in_poly(a, poly) or point_in_poly(b, poly):
        return True
    n = len(poly)
    return any(seg_cross(a, b, poly[i], poly[(i + 1) % n]) for i in range(n))


class SegIndex:
    """Segments bucketed by the cells their bounding box covers."""
    def __init__(self, segs):
        self.b = {}
        for i, (a, b) in enumerate(segs):
            for y in range(int(math.floor(min(a[1], b[1]))) - 1, int(math.floor(max(a[1], b[1]))) + 1):
                for x in range(int(math.floor(min(a[0], b[0]))) - 1, int(math.floor(max(a[0], b[0]))) + 1):
                    self.b.setdefault((x, y), []).append(i)
        self.segs = segs

    def blocked(self, p, q) -> bool:
        seen = set()
        for y in range(int(math.floor(min(p[1], q[1]))), int(math.floor(max(p[1], q[1]))) + 1):
            for x in range(int(math.floor(min(p[0], q[0]))), int(math.floor(max(p[0], q[0]))) + 1):
                for i in self.b.get((x, y), ()):
                    if i in seen:
                        continue
                    seen.add(i)
                    a, b = self.segs[i]
                    if seg_cross(p, q, a, b):
                        return True
        return False


# ====================================================================================== validation

def _num(v):
    return isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(v)


def _pt(v):
    return isinstance(v, list) and len(v) == 2 and all(_num(c) for c in v)


def validate(scene: dict, name: str = "scene") -> dict:
    """Checks a scene dict. Returns {"errors": [...], "warnings": [...], "info": [...], "stats": {...}}."""
    E, W, I = [], [], []
    st = {}
    if not isinstance(scene, dict) or scene.get("format") != FORMAT:
        return {"errors": ["not a lantern.scene file"], "warnings": [], "info": [], "stats": {}}
    if scene.get("version") != VERSION:
        E.append("version must be 1")
    m = scene.get("map")
    if not isinstance(m, dict):
        return {"errors": ["no map section"], "warnings": [], "info": [], "stats": {}}
    cols, rows = m.get("cols"), m.get("rows")
    if not (isinstance(cols, int) and isinstance(rows, int) and 1 <= cols <= 400 and 1 <= rows <= 400):
        return {"errors": ["map cols/rows must be integers 1..400"], "warnings": [], "info": [], "stats": {}}
    if "name" in scene and (not isinstance(scene["name"], str) or len(scene["name"]) > 64):
        E.append("name must be a string of at most 64 characters")
    if m.get("ambient", "bright") not in AMBIENT:
        E.append("map.ambient must be one of %s" % AMBIENT)
    envs = _load(ENV_PRESETS, "presets")
    if m.get("environment") and envs is not None and m["environment"] not in envs:
        E.append("map.environment '%s' is not a preset (%s)" % (m["environment"], ", ".join(envs)))
    g = m.get("grid", {})
    if g and (g.get("type", "square") not in ("square", "hex", "gridless") or g.get("diagonal", "5e") not in ("5e", "alternate", "euclidean")):
        E.append("map.grid type/diagonal not allowed")
    for key in ("walls", "lights", "terrain", "props", "tokens"):
        if key in scene and not isinstance(scene[key], list):
            E.append("%s must be a list" % key)
    walls = scene.get("walls", []) or []
    lights = scene.get("lights", []) or []
    terrain = scene.get("terrain", []) or []
    props = scene.get("props", []) or []
    tokens = scene.get("tokens", []) or []
    inb = lambda p, pad=0.0: -pad - 1e-9 <= p[0] <= cols + pad + 1e-9 and -pad - 1e-9 <= p[1] <= rows + pad + 1e-9
    light_presets = _load(VISION_RULES, "light_presets") or {}
    cat = catalogue()

    # ---- walls
    if len(walls) > MAX_WALLS:
        E.append("%d walls: the table takes at most %d in one scene (one wall command)" % (len(walls), MAX_WALLS))
    ids = set()
    for i, w in enumerate(walls):
        tag = "wall %s" % w.get("id", i)
        if not (_pt(w.get("a")) and _pt(w.get("b"))):
            E.append("%s: a and b must be [x, y]" % tag); continue
        if not (inb(w["a"]) and inb(w["b"])):
            E.append("%s: off the map" % tag)
        if math.dist(w["a"], w["b"]) < 0.05:
            E.append("%s: too short" % tag)
        k = w.get("kind", "wall")
        if k not in WALL_KINDS:
            E.append("%s: kind '%s' not allowed" % (tag, k))
        if "id" in w:
            if not isinstance(w["id"], str) or not ID_RE.match(w["id"]):
                E.append("%s: bad id" % tag)
            elif w["id"] in ids:
                E.append("%s: duplicate id" % tag)
            ids.add(w.get("id"))
        if k in ("door", "secret"):
            d = w.get("door")
            if not isinstance(d, dict) or not all(isinstance(d.get(f, False), bool) for f in ("open", "locked")):
                E.append("%s: door needs {open, locked} booleans" % tag)
            elif d.get("open") and d.get("locked"):
                W.append("%s: a door can't be open and locked at once" % tag)
    # ---- lights
    for i, l in enumerate(lights):
        if not (_num(l.get("x")) and _num(l.get("y")) and inb((l["x"], l["y"]))):
            E.append("light %d: x/y off the map" % i)
        if "preset" in l and l["preset"] not in light_presets:
            E.append("light %d: unknown preset '%s'" % (i, l["preset"]))
        dim = l.get("dim", light_presets.get(l.get("preset", ""), {}).get("dim", 40))
        if not _num(dim) or dim <= 0:
            E.append("light %d: dim must be > 0" % i)
        if "bright" in l and (not _num(l["bright"]) or l["bright"] < 0):
            E.append("light %d: bright must be >= 0" % i)
        if "color" in l and not HEX_RE.match(str(l["color"])):
            E.append("light %d: colour must be rrggbb" % i)
    # ---- terrain
    for i, t in enumerate(terrain):
        poly = t.get("poly")
        if not isinstance(poly, list) or len(poly) < 3 or not all(_pt(p) and inb(p) for p in poly):
            E.append("terrain %d: poly needs 3+ points on the map" % i)
        if "cost" in t and (not _num(t["cost"]) or not 1 <= t["cost"] <= 10):
            E.append("terrain %d: cost must be 1..10" % i)
        if "kind" in t and t["kind"] not in TERRAIN_KINDS:
            E.append("terrain %d: kind %r is not one of %s" % (i, t["kind"], ", ".join(k for k in TERRAIN_KINDS if k)))
    # ---- props
    uses_new, unknown = set(), set()
    for i, p in enumerate(props):
        tag = "prop %d (%s)" % (i, p.get("def"))
        if not isinstance(p.get("def"), str) or not DEF_RE.match(p["def"]):
            E.append("%s: def must be an identifier" % tag); continue
        if not (_num(p.get("x")) and _num(p.get("y"))):
            E.append("%s: needs x and y" % tag); continue
        if "scale" in p and (not _num(p["scale"]) or not 0.25 <= p["scale"] <= 4):
            E.append("%s: scale must be 0.25..4" % tag)
        if "seed" in p and (not isinstance(p["seed"], int) or p["seed"] < 0 or p["seed"] > 1000000):
            E.append("%s: seed must be an integer 0..1000000" % tag)
        if "color" in p and p["color"] and not HEX_RE.match(str(p["color"])):
            E.append("%s: colour must be rrggbb" % tag)
        if len(str(p.get("label", ""))) > 64:
            E.append("%s: label longer than 64 characters" % tag)
        if "size" in p and not (_pt(p["size"]) and p["size"][0] > 0 and p["size"][1] > 0):
            E.append("%s: size must be [w, d]" % tag)
        if not all(inb(c) for c in corners(p)):
            E.append("%s at (%.2f, %.2f): footprint leaves the map" % (tag, p["x"], p["y"]))
        if p["def"] not in cat:
            unknown.add(p["def"])
        elif cat[p["def"]]["_src"] != "props.json":
            uses_new.add(p["def"])
        lt = p.get("light")
        if lt and (not _num(lt.get("dim")) or lt["dim"] <= 0):
            E.append("%s: light.dim must be > 0" % tag)
    if unknown:
        W.append("unknown prop defs (shown as crates): %s" % ", ".join(sorted(unknown)))
    if uses_new:
        I.append("uses defs from props_interiors.json (crates until merged): %s" % ", ".join(sorted(uses_new)))
    st["new_defs"] = sorted(uses_new)
    # ---- tokens
    for i, t in enumerate(tokens):
        tag = "token %s" % t.get("name", i)
        if not isinstance(t.get("name"), str) or not t["name"] or len(t["name"]) > 64:
            E.append("%s: name must be 1..64 characters" % tag)
        if not _pt(t.get("at")) or not inb(t["at"]):
            E.append("%s: 'at' off the map" % tag); continue
        if t.get("size", "medium") not in SIZES:
            E.append("%s: size must be one of %s" % (tag, SIZES))
        hp = t.get("hp")
        if hp is not None and (not isinstance(hp, dict) or not all(isinstance(hp.get(k, 0), int) for k in ("cur", "max", "temp"))):
            E.append("%s: hp must be {cur, max} integers" % tag)
        if "hidden" in t and not isinstance(t["hidden"], bool):
            E.append("%s: hidden must be true/false" % tag)
        if "hp_visible" in t and t["hp_visible"] not in ("dm", "owner", "party", "all"):
            E.append("%s: hp_visible not allowed" % tag)
        fp = FOOTPRINT.get(t.get("size", "medium"), 1)
        off = 0.5 if fp % 2 else 0.0
        if abs((t["at"][0] - off) - round(t["at"][0] - off)) > 1e-6 or abs((t["at"][1] - off) - round(t["at"][1] - off)) > 1e-6:
            W.append("%s: not centred on its squares (the table will snap it)" % tag)

    # ---- geometry: props against walls and each other
    wsegs = [(tuple(w["a"]), tuple(w["b"])) if (_pt(w.get("a")) and _pt(w.get("b"))) else ((-99.0, -99.0), (-99.0, -98.0)) for w in walls]
    widx = SegIndex(wsegs)
    shr = [corners(p, -0.03) if _num(p.get("x")) else None for p in props]
    for i, p in enumerate(props):
        poly = shr[i]
        if poly is None:
            continue
        xs = [c[0] for c in poly]; ys = [c[1] for c in poly]
        hit = False
        cand = set()
        for y in range(int(math.floor(min(ys))) - 1, int(math.floor(max(ys))) + 2):
            for x in range(int(math.floor(min(xs))) - 1, int(math.floor(max(xs))) + 2):
                cand.update(widx.b.get((x, y), ()))
        for k in cand:
            a, b = wsegs[k]
            if seg_hits_poly(a, b, poly):
                hit = True
                break
        if hit:
            E.append("prop %d (%s '%s') at (%.2f, %.2f) overlaps a wall" % (i, p["def"], p.get("label", ""), p["x"], p["y"]))
    solid_props = [i for i, p in enumerate(props) if shr[i] and (p.get("blocks_move") or p.get("blocks_sight"))]
    for i in solid_props:
        for k in range(len(props)):
            if k == i or shr[k] is None or (k in solid_props and k < i):
                continue
            q = props[k]
            qb = q.get("blocks_move") or q.get("blocks_sight")
            if (q["def"] in FLAT_DEFS and not qb) or q["def"] in HIGH_DEFS or props[i]["def"] in HIGH_DEFS:
                continue
            if abs(props[i]["x"] - q["x"]) > 6 or abs(props[i]["y"] - q["y"]) > 6:
                continue
            if convex_overlap(shr[i], shr[k]):
                E.append("prop %d (%s '%s') overlaps blocking prop %d (%s '%s') near (%.1f, %.1f)" % (
                    k, q["def"], q.get("label", ""), i, props[i]["def"], props[i].get("label", ""), q["x"], q["y"]))

    # ---- doors set into walls
    for i, w in enumerate(walls):
        if w.get("kind") not in ("door", "secret") or not (_pt(w.get("a")) and _pt(w.get("b"))):
            continue
        for end in (tuple(w["a"]), tuple(w["b"])):
            ok = False
            for k, (a, b) in enumerate(wsegs):
                if k == i:
                    continue
                if abs(_orient(a, b, end)) <= 1e-6 * max(1.0, math.dist(a, b)) and _on_seg(a, b, end, 1e-6):
                    ok = True
                    break
            if not ok:
                E.append("door %s: its end %s isn't set into a wall" % (w.get("id", i), list(end)))

    # ---- reachability audit
    nav = scene.get("nav") or {}
    floor = set()
    for y, row in enumerate(nav.get("floor", []) or []):
        for x, ch in enumerate(row):
            if ch == "." and x < cols and y < rows:
                floor.add((x, y))
    ents = [(int(math.floor(e[0])), int(math.floor(e[1])), e[2] if len(e) > 2 else "") for e in nav.get("entrances", []) or [] if _pt(list(e[:2]))]
    st.update({"cols": cols, "rows": rows, "walls": len(walls), "doors": sum(1 for w in walls if w.get("kind") in ("door", "secret")),
               "props": len(props), "lights": len(lights) + sum(1 for p in props if p.get("light")), "tokens": len(tokens),
               "hidden_tokens": sum(1 for t in tokens if t.get("hidden")), "floor_cells": len(floor)})
    if not floor or not ents:
        W.append("no nav block (floor/entrances): reachability audit skipped")
        return {"errors": E, "warnings": W, "info": I, "stats": st}
    solid = set()
    for p in props:
        if not p.get("blocks_move") or not _num(p.get("x")):
            continue
        poly = corners(p)
        xs = [c[0] for c in poly]; ys = [c[1] for c in poly]
        for y in range(int(math.floor(min(ys))), int(math.ceil(max(ys)))):
            for x in range(int(math.floor(min(xs))), int(math.ceil(max(xs)))):
                if point_in_poly((x + 0.5, y + 0.5), poly):
                    solid.add((x, y))
    prop_edges = []
    for p in props:
        if p.get("blocks_move") and _num(p.get("x")):
            c = corners(p, 0.02)
            prop_edges += [(c[j], c[(j + 1) % 4]) for j in range(4)]

    def build(locked_open):
        hard, doors = [], []
        for w in walls:
            if not (_pt(w.get("a")) and _pt(w.get("b"))):
                continue
            k = w.get("kind", "wall")
            mv = w.get("move", WALL_KINDS.get(k, (True,))[0])
            if not mv:
                continue
            seg = (tuple(w["a"]), tuple(w["b"]))
            if k in ("door", "secret"):
                locked = bool((w.get("door") or {}).get("locked"))
                if not locked or locked_open:
                    doors.append(seg)
                    continue
            hard.append(seg)
        return SegIndex(hard + prop_edges), SegIndex(doors)

    def flood(cells_ok, locked_open):
        hard, doors = build(locked_open)
        stand = lambda c: c in cells_ok and c not in solid and 0 <= c[0] < cols and 0 <= c[1] < rows
        cen = lambda c: (c[0] + 0.5, c[1] + 0.5)
        seen = set()
        stack = [(e[0], e[1]) for e in ents if stand((e[0], e[1]))]
        seen.update(stack)
        while stack:
            a = stack.pop()
            ca = cen(a)
            for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (1, -1), (-1, 1), (-1, -1)):
                b = (a[0] + dx, a[1] + dy)
                if b in seen or not stand(b):
                    continue
                cb = cen(b)
                if hard.blocked(ca, cb):
                    continue
                if dx and dy:
                    ok = True
                    for leg in ((a[0] + dx, a[1]), (a[0], a[1] + dy)):
                        cl = cen(leg)
                        if not stand(leg) or hard.blocked(ca, cl) or hard.blocked(cl, cb) or doors.blocked(ca, cl) or doors.blocked(cl, cb):
                            ok = False
                            break
                    if not ok or doors.blocked(ca, cb):
                        continue
                seen.add(b)
                stack.append(b)
        return seen

    for e in ents:
        if (e[0], e[1]) not in floor or (e[0], e[1]) in solid:
            E.append("entrance %s at (%d, %d) is not on open floor" % (e[2] or "", e[0], e[1]))
    open_reach = flood(floor, False)
    all_reach = flood(floor, True)
    walkable = {c for c in floor if c not in solid}
    unreach = sorted(walkable - all_reach, key=lambda c: (c[1], c[0]))
    locked_only = all_reach - open_reach
    st.update({"walkable": len(walkable), "reached": len(all_reach), "behind_locks": len(locked_only), "unreachable": len(unreach)})
    if unreach:
        E.append("%d floor cells can't be reached: %s%s" % (len(unreach), " ".join("(%d,%d)" % c for c in unreach[:24]), " ..." if len(unreach) > 24 else ""))
    if locked_only:
        I.append("%d cells only reachable through locked doors" % len(locked_only))
    leak = flood({(x, y) for x in range(cols) for y in range(rows)}, True) - floor
    if leak:
        lk = sorted(leak, key=lambda c: (c[1], c[0]))
        E.append("the walls leak: %d cells outside the floor are reachable, e.g. %s" % (len(lk), " ".join("(%d,%d)" % c for c in lk[:12])))
    for w in walls:
        if w.get("kind") not in ("door", "secret") or not (_pt(w.get("a")) and _pt(w.get("b"))):
            continue
        (ax, ay), (bx, by) = w["a"], w["b"]
        mx, my = (ax + bx) / 2, (ay + by) / 2
        L = math.dist(w["a"], w["b"]) or 1
        nx, ny = -(by - ay) / L * 0.5, (bx - ax) / L * 0.5
        sides = [(int(math.floor(mx + nx)), int(math.floor(my + ny))), (int(math.floor(mx - nx)), int(math.floor(my - ny)))]
        if not any(s in all_reach for s in sides):
            E.append("door %s can't be reached from either side" % w.get("id"))
    for t in tokens:
        if not _pt(t.get("at")):
            continue
        fp = FOOTPRINT.get(t.get("size", "medium"), 1)
        x0, y0 = int(math.floor(t["at"][0] - fp / 2.0 + 1e-6)), int(math.floor(t["at"][1] - fp / 2.0 + 1e-6))
        sq = [(x0 + i, y0 + j) for i in range(fp) for j in range(fp)]
        if any(s in solid for s in sq):
            E.append("token %s at %s stands inside a solid prop" % (t.get("name"), t["at"]))
        elif not any(s in all_reach for s in sq):
            E.append("token %s at %s can't be reached" % (t.get("name"), t["at"]))
    return {"errors": E, "warnings": W, "info": I, "stats": st}


def validate_file(path) -> dict:
    try:
        with open(path, encoding="utf-8") as f:
            scene = json.load(f)
    except (OSError, ValueError) as ex:
        return {"errors": ["unreadable: %s" % ex], "warnings": [], "info": [], "stats": {}}
    return validate(scene, os.path.basename(path))


def map_id_for(path) -> str:
    """The map id the table gives a scene file (TableSceneIO.id_for)."""
    base = os.path.basename(path)
    base = base[:base.rfind(".")] if "." in base else base
    out = "scene_" + "".join(ch if ("a" <= ch <= "z" or "0" <= ch <= "9") else "_" for ch in base.lower())
    while "__" in out:
        out = out.replace("__", "_")
    return out.rstrip("_")[:40]


def _report(path, r, verbose=True):
    s = r["stats"]
    status = "FAIL" if r["errors"] else "ok"
    line = "%-4s %s" % (status, os.path.basename(path))
    if s:
        line += "  [%sx%s] walls %s doors %s props %s lights %s tokens %s (hidden %s) | floor %s reached %s behind-locks %s unreachable %s" % (
            s.get("cols"), s.get("rows"), s.get("walls"), s.get("doors"), s.get("props"), s.get("lights"), s.get("tokens"),
            s.get("hidden_tokens"), s.get("walkable", "-"), s.get("reached", "-"), s.get("behind_locks", "-"), s.get("unreachable", "-"))
    print(line)
    if verbose:
        for e in r["errors"]:
            print("   ERROR  " + e)
        for w in r["warnings"]:
            print("   warn   " + w)
        for i in r["info"]:
            print("   info   " + i)


def main(argv):
    if len(argv) < 2 or argv[0] != "validate":
        print(__doc__.split("CLI:")[1].split("\n")[0].strip() if "CLI:" in __doc__ else "usage: scene_kit.py validate <files>")
        return 2
    files = argv[1:]
    bad = 0
    ids = {}
    for path in files:
        r = validate_file(path)
        mid = map_id_for(path)
        if mid in ids:
            r["errors"].append("map id '%s' (from the file name) is the same as %s's: rename one" % (mid, os.path.basename(ids[mid])))
        ids[mid] = path
        _report(path, r)
        bad += bool(r["errors"])
    print("%d file(s), %d with errors" % (len(files), bad))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
