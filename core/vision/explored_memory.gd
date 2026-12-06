class_name ExploredMemory
extends RefCounted
## What each player has already seen on a map, remembered as a grid of samples (Phase 7.5 "explored
## areas stay dimmed"). A map is sampled `spc` times per cell on each axis; a mask holds one byte per
## sample (0 or 1) while computing, and the state stores it as a base64 bitset, so a 40x30 map at 2
## samples per cell is 600 bytes per player.

const DEFAULT_SPC := 2


static func spc() -> int:
	return maxi(int(TableData.vision_rules().get("explored_samples_per_cell", DEFAULT_SPC)), 1)


## Samples across and down for a map's bounds.
static func dims(bounds: Rect2, per_cell: int) -> Vector2i:
	return Vector2i(maxi(ceili(bounds.size.x * per_cell - 1e-6), 1), maxi(ceili(bounds.size.y * per_cell - 1e-6), 1))


static func empty_mask(d: Vector2i) -> PackedByteArray:
	var m := PackedByteArray()
	m.resize(d.x * d.y)
	return m


## The centre of sample i, in cells.
static func sample_pos(i: int, d: Vector2i, bounds: Rect2, per_cell: int) -> Vector2:
	var x := i % d.x
	var y := i / d.x
	return bounds.position + Vector2(x + 0.5, y + 0.5) / float(per_cell)


## Sets every sample whose centre is inside `poly` (scanline fill: fast and exact for any simple polygon).
static func fill_polygon(mask: PackedByteArray, d: Vector2i, bounds: Rect2, per_cell: int, poly: PackedVector2Array) -> void:
	var sp := spans(d, bounds, per_cell, poly)
	var k := 0
	while k + 2 < sp.size():
		var base := sp[k] * d.x
		for col in range(sp[k + 1], sp[k + 2] + 1):
			mask[base + col] = 1
		k += 3


## The samples inside `poly` as runs: [row, first column, last column] triples, rows in order.
static func spans(d: Vector2i, bounds: Rect2, per_cell: int, poly: PackedVector2Array) -> PackedInt32Array:
	var out := PackedInt32Array()
	var n := poly.size()
	if n < 3:
		return out
	var min_y := INF
	var max_y := -INF
	for p in poly:
		min_y = minf(min_y, p.y)
		max_y = maxf(max_y, p.y)
	var row0 := maxi(int(floorf((min_y - bounds.position.y) * per_cell - 0.5)), 0)
	var row1 := mini(int(ceilf((max_y - bounds.position.y) * per_cell - 0.5)), d.y - 1)
	var xs := PackedFloat64Array()
	for row in range(row0, row1 + 1):
		var y := bounds.position.y + (row + 0.5) / float(per_cell)
		xs.clear()
		for k in n:
			var a := poly[k]
			var b := poly[(k + 1) % n]
			if (a.y <= y and b.y > y) or (b.y <= y and a.y > y):
				xs.append(a.x + (y - a.y) / (b.y - a.y) * (b.x - a.x))
		xs.sort()
		var m := 0
		while m + 1 < xs.size():
			var c0 := maxi(ceili((xs[m] - bounds.position.x) * per_cell - 0.5), 0)
			var c1 := mini(floori((xs[m + 1] - bounds.position.x) * per_cell - 0.5), d.x - 1)
			if c0 <= c1:
				out.append(row)
				out.append(c0)
				out.append(c1)
			m += 2
	return out


## Sets every sample within `radius` cells of `center`.
static func fill_circle(mask: PackedByteArray, d: Vector2i, bounds: Rect2, per_cell: int, center: Vector2, radius: float) -> void:
	if radius <= 0.0:
		return
	var r2 := radius * radius
	var row0 := maxi(int(floorf((center.y - radius - bounds.position.y) * per_cell)), 0)
	var row1 := mini(int(ceilf((center.y + radius - bounds.position.y) * per_cell)), d.y - 1)
	var col0 := maxi(int(floorf((center.x - radius - bounds.position.x) * per_cell)), 0)
	var col1 := mini(int(ceilf((center.x + radius - bounds.position.x) * per_cell)), d.x - 1)
	for row in range(row0, row1 + 1):
		for col in range(col0, col1 + 1):
			var p := bounds.position + Vector2(col + 0.5, row + 0.5) / float(per_cell)
			if p.distance_squared_to(center) <= r2:
				mask[row * d.x + col] = 1


static func and_mask(a: PackedByteArray, b: PackedByteArray) -> PackedByteArray:
	var out := a.duplicate()
	for i in mini(a.size(), b.size()):
		out[i] = 1 if a[i] != 0 and b[i] != 0 else 0
	return out


static func or_into(target: PackedByteArray, b: PackedByteArray) -> void:
	for i in mini(target.size(), b.size()):
		if b[i] != 0:
			target[i] = 1


static func count(mask: PackedByteArray) -> int:
	var n := 0
	for v in mask:
		n += 1 if v != 0 else 0
	return n


# ------------------------------------------------------------------------------------------------ storage

## A mask as a compact base64 bitset (what the state keeps).
static func encode(mask: PackedByteArray) -> String:
	var bits := PackedByteArray()
	bits.resize((mask.size() + 7) / 8)
	for i in mask.size():
		if mask[i] != 0:
			bits[i >> 3] |= 1 << (i & 7)
	return Marshalls.raw_to_base64(bits)


static func decode(text: String, sample_count: int) -> PackedByteArray:
	var mask := PackedByteArray()
	mask.resize(sample_count)
	if text.is_empty():
		return mask
	var bits := Marshalls.base64_to_raw(text)
	for i in mini(sample_count, bits.size() * 8):
		if bits[i >> 3] & (1 << (i & 7)):
			mask[i] = 1
	return mask


## Sample indices set in `seen` but not in `known` (what an event needs to carry).
static func new_samples(seen: PackedByteArray, known: PackedByteArray) -> Array[int]:
	var out: Array[int] = []
	for i in seen.size():
		if seen[i] != 0 and (i >= known.size() or known[i] == 0):
			out.append(i)
	return out


## `text` with the listed samples set (or cleared).
static func apply(text: String, sample_count: int, samples: Array, on: bool) -> String:
	var mask := decode(text, sample_count)
	for s: Variant in samples:
		var i := int(s)
		if i >= 0 and i < sample_count:
			mask[i] = 1 if on else 0
	return encode(mask)
