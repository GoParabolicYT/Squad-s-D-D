class_name TableGrid
extends RefCounted
## Grid math for battle maps (Phase 7.3): square, hex (pointy-top) and gridless.
##
## Table positions are in **cells**: one grid cell is 1.0 wide, x to the right and y down, with the origin on
## a grid line of the map image (the grid's pixel offset). A token's position is its centre. A cell is
## `feet` wide (5 by default), and the 3D board shows it at real scale: 5 ft = 1.524 m.
##
## A grid is a JSON-shaped Dictionary (see data/grid_presets.json):
##   {"type": "square"|"hex"|"gridless", "cell_px": 100.0, "offset_px": [0, 0], "feet": 5,
##    "diagonal": "5e"|"alternate"|"euclidean"}

const SQUARE := "square"
const HEX := "hex"
const GRIDLESS := "gridless"
const TYPES := [SQUARE, HEX, GRIDLESS]
const RULE_5E := "5e"              # every diagonal costs 5 ft (the PHB default)
const RULE_ALTERNATE := "alternate"  # 5, 10, 5, 10... (the DMG variant)
const RULE_EUCLIDEAN := "euclidean"  # true distance
const RULES := [RULE_5E, RULE_ALTERNATE, RULE_EUCLIDEAN]
const FEET_TO_M := 0.3048
const HEX_ROW := 0.8660254037844386  # sqrt(3)/2: row spacing of pointy-top hexes one cell wide
const MIN_CELL_PX := 8.0
const MAX_CELL_PX := 1024.0


static func default_grid() -> Dictionary:
	return {"type": SQUARE, "cell_px": 100.0, "offset_px": [0, 0], "feet": 5, "diagonal": RULE_5E}


static func type_of(grid: Dictionary) -> String:
	var t := String(grid.get("type", SQUARE))
	return t if t in TYPES else SQUARE


static func feet_per_cell(grid: Dictionary) -> float:
	return maxf(float(grid.get("feet", 5)), 0.5)


static func meters_per_cell(grid: Dictionary) -> float:
	return feet_per_cell(grid) * FEET_TO_M


static func cell_px(grid: Dictionary) -> float:
	return clampf(float(grid.get("cell_px", 100.0)), MIN_CELL_PX, MAX_CELL_PX)


static func offset_px(grid: Dictionary) -> Vector2:
	var o: Variant = grid.get("offset_px", [0, 0])
	if o is Array and (o as Array).size() == 2:
		return Vector2(float((o as Array)[0]), float((o as Array)[1]))
	return Vector2.ZERO


static func diagonal_rule(grid: Dictionary) -> String:
	var r := String(grid.get("diagonal", RULE_5E))
	return r if r in RULES else RULE_5E


## The playable rectangle in cells. A map with an image covers the image; otherwise `cols` x `rows`.
static func bounds(map: Dictionary) -> Rect2:
	var grid: Dictionary = map.get("grid", {})
	var size_v: Variant = map.get("image_size", [])
	if size_v is Array and (size_v as Array).size() == 2 and float((size_v as Array)[0]) > 0.0:
		var px := cell_px(grid)
		var off := offset_px(grid)
		var w := float((size_v as Array)[0])
		var h := float((size_v as Array)[1])
		return Rect2(-off / px, Vector2(w, h) / px)
	return Rect2(0, 0, maxf(float(map.get("cols", 20)), 1.0), maxf(float(map.get("rows", 20)), 1.0))


## Pixel position on the map image -> cells.
static func px_to_cells(grid: Dictionary, px: Vector2) -> Vector2:
	return (px - offset_px(grid)) / cell_px(grid)


static func cells_to_px(grid: Dictionary, c: Vector2) -> Vector2:
	return c * cell_px(grid) + offset_px(grid)


## Where a token of `footprint` cells settles nearest to `p`. Odd footprints centre on a cell, even ones on
## a grid corner, so a Large token covers exactly 2x2 squares.
static func snap(grid: Dictionary, p: Vector2, footprint: int = 1) -> Vector2:
	match type_of(grid):
		GRIDLESS:
			return p
		HEX:
			return hex_center(hex_at(p))
	if footprint % 2 == 0:
		return Vector2(roundf(p.x), roundf(p.y))
	return Vector2(floorf(p.x) + 0.5, floorf(p.y) + 0.5)


## The cell containing `p` (square: integer cell; hex: axial q, r; gridless: the square under it).
static func cell_at(grid: Dictionary, p: Vector2) -> Vector2i:
	if type_of(grid) == HEX:
		return hex_at(p)
	return Vector2i(floori(p.x), floori(p.y))


static func cell_center(grid: Dictionary, c: Vector2i) -> Vector2:
	if type_of(grid) == HEX:
		return hex_center(c)
	return Vector2(c.x + 0.5, c.y + 0.5)


# ------------------------------------------------------------------------------------------------ hexes

static func hex_center(axial: Vector2i) -> Vector2:
	return Vector2(axial.x + axial.y * 0.5, axial.y * HEX_ROW)


static func hex_at(p: Vector2) -> Vector2i:
	var r := p.y / HEX_ROW
	var q := p.x - r * 0.5
	return _cube_round(q, r)


static func _cube_round(qf: float, rf: float) -> Vector2i:
	var sf := -qf - rf
	var q := roundf(qf)
	var r := roundf(rf)
	var s := roundf(sf)
	var dq := absf(q - qf)
	var dr := absf(r - rf)
	var ds := absf(s - sf)
	if dq > dr and dq > ds:
		q = -r - s
	elif dr > ds:
		r = -q - s
	return Vector2i(int(q), int(r))


static func hex_distance(a: Vector2i, b: Vector2i) -> int:
	var dq := a.x - b.x
	var dr := a.y - b.y
	return (absi(dq) + absi(dr) + absi(dq + dr)) / 2


# ------------------------------------------------------------------------------------------------ distance

## The ruler's straight-line distance from a to b, in feet, by this grid's rule.
static func distance_ft(grid: Dictionary, a: Vector2, b: Vector2) -> float:
	var ft := feet_per_cell(grid)
	match type_of(grid):
		GRIDLESS:
			return a.distance_to(b) * ft
		HEX:
			return hex_distance(hex_at(a), hex_at(b)) * ft
	var ca := cell_at(grid, a)
	var cb := cell_at(grid, b)
	var dx := absi(cb.x - ca.x)
	var dy := absi(cb.y - ca.y)
	match diagonal_rule(grid):
		RULE_ALTERNATE:
			var diag := mini(dx, dy)
			return (maxi(dx, dy) - diag + diag + diag / 2) * ft
		RULE_EUCLIDEAN:
			return roundf(Vector2(dx, dy).length()) * ft
	return maxi(dx, dy) * ft


## The cells a token passes through walking from `from` to `to` on the grid, as positions (excluding the
## start). Square grids walk diagonally first, then straight, like a miniature moved square by square.
## Gridless maps go straight there.
static func steps(grid: Dictionary, from: Vector2, to: Vector2, footprint: int = 1) -> Array[Vector2]:
	var out: Array[Vector2] = []
	match type_of(grid):
		GRIDLESS:
			if from.distance_to(to) > 1e-4:
				out.append(to)
			return out
		HEX:
			var a := hex_at(from)
			var b := hex_at(to)
			var n := hex_distance(a, b)
			var pa := hex_center(a)
			var pb := hex_center(b)
			for i in range(1, n + 1):
				var t := float(i) / float(n)
				out.append(hex_center(hex_at(pa.lerp(pb, t) + Vector2(1e-6, 2e-6))))
			return out
	var start := snap(grid, from, footprint)
	var goal := snap(grid, to, footprint)
	var cur := start
	var guard := 0
	while cur.distance_to(goal) > 1e-4 and guard < 4096:
		var dx := signf(goal.x - cur.x) if absf(goal.x - cur.x) > 1e-4 else 0.0
		var dy := signf(goal.y - cur.y) if absf(goal.y - cur.y) > 1e-4 else 0.0
		cur += Vector2(dx, dy)
		out.append(cur)
		guard += 1
	return out


## Cell size in image pixels from a drag across `cells` grid cells (the import dialog's "drag across two
## grid lines"). Uses the longer axis of the drag, so a slightly diagonal drag still measures correctly.
static func detect_cell_px(p1: Vector2, p2: Vector2, cells: int = 1) -> float:
	var d := (p2 - p1).abs()
	return maxf(d.x, d.y) / float(maxi(cells, 1))


## The grid offset that puts a grid line through image pixel `on_line`, for a given cell size.
static func offset_for(on_line: Vector2, cell: float) -> Vector2:
	return Vector2(fposmod(on_line.x, cell), fposmod(on_line.y, cell))
