extends TestCase
## EnvGround (game/env/ground/env_ground.gd) and EnvWater (game/env/water/env_water.gd): terrain areas are read
## and drawn in order (water over ground over grass), a bridge's gap is filled for the look only, river beds
## are carved inside the water and never under the bank cells, and water surfaces follow the river.

const MPC := 1.524


func _terrain() -> Array:
	return [
		{"kind": "river", "poly": [[0, 10], [10, 10], [10, 14], [0, 14]]},
		{"kind": "river", "poly": [[12, 10], [20, 10], [20, 14], [12, 14]]},
		{"kind": "tall_grass", "poly": [[0, 0], [6, 0], [6, 6], [0, 6]]},
		{"kind": "road", "poly": [[10, 0], [12, 0], [12, 20], [10, 20]]},
		{"kind": "fog", "poly": [[0, 0], [2, 0], [2, 2]]},
		{"poly": [[0, 0], [1, 0], [1, 1]], "cost": 2},
	]


func test_areas_are_read_in_draw_order() -> void:
	var areas := EnvGround.areas_from_terrain(_terrain(), MPC)
	assert_eq(areas.size(), 4, "fog and kind-less areas draw nothing")
	assert_eq(areas[0]["kind"], "tall_grass", "grass first")
	assert_eq(areas[1]["kind"], "road", "then ground")
	assert_eq(areas[3]["kind"], "river", "water last, over the rest")
	var poly: PackedVector2Array = areas[1]["poly"]
	assert_almost(poly[1].x, 12.0 * MPC, 0.001, "cells to metres")


func test_bridge_gap_is_filled_for_the_look() -> void:
	var areas := EnvGround._bridge_gaps(EnvGround.areas_from_terrain(_terrain(), MPC))
	var under := 0
	for a: Dictionary in areas:
		if String(a["label"]) == "under the bridge":
			under += 1
			var bb := EnvGround._bbox(a["poly"])
			assert_true(bb.position.x <= 10.0 * MPC and bb.end.x >= 12.0 * MPC, "spans the 2-cell gap")
	assert_eq(under, 1)


func test_river_bed_is_carved_inside_never_under_the_bank() -> void:
	var areas := EnvGround.areas_from_terrain(_terrain(), MPC)
	var rect := Rect2(0, 0, 20 * MPC, 20 * MPC)
	var layers: Array[String] = ["grass", "meadow", "road", "riverbed"]
	var maps := EnvGround._paint(areas, layers, rect)
	var w: int = maps["w"]
	var h: int = maps["h"]
	var carve: PackedFloat32Array = maps["carve"]
	var at := func(x_m: float, z_m: float) -> float:
		var px := clampi(int(x_m / rect.size.x * w), 0, w - 1)
		var pz := clampi(int(z_m / rect.size.y * h), 0, h - 1)
		return carve[pz * w + px]
	assert_true(float(at.call(5.0 * MPC, 12.0 * MPC)) > 0.5, "deep in mid-river")
	assert_almost(float(at.call(5.0 * MPC, 9.5 * MPC)), 0.0, 0.0001, "the bank cell stays level")
	assert_true(float(at.call(5.0 * MPC, 10.1 * MPC)) < float(at.call(5.0 * MPC, 11.5 * MPC)), "the bed slopes down from the edge")
	var idx: PackedByteArray = maps["layer"]
	var mid := int(12.0 * MPC / rect.size.y * h) * w + int(5.0 * MPC / rect.size.x * w)
	assert_eq(int(idx[mid]), 3, "riverbed layer under the water")


func test_is_water() -> void:
	assert_true(EnvGround.is_water(_terrain(), MPC, Vector2(5, 12) * MPC))
	assert_false(EnvGround.is_water(_terrain(), MPC, Vector2(5, 2) * MPC))


func test_water_surface_follows_the_river() -> void:
	var poly := PackedVector2Array([Vector2(0, 0), Vector2(30, 0), Vector2(30, 5), Vector2(0, 5)])
	var axis := EnvWater.principal_axis(poly)
	assert_true(absf(axis.x) > 0.99, "flows along the long side")
	var mi := EnvWater.surface(poly, -0.03, "river")
	assert_not_null(mi)
	assert_true(mi.has_meta(&"not_solid"), "water isn't solid (grounding audit)")
	var mat := mi.material_override as ShaderMaterial
	assert_not_null(mat)
	assert_true(bool(mat.get_shader_parameter(&"use_vertex_flow")))
	var aabb := mi.mesh.get_aabb()
	assert_almost(aabb.position.y, -0.03, 0.001)
	assert_true(aabb.size.x >= 30.0, "covers the river (and a little of the bank)")
	mi.free()


func test_low_tier_water_reads_no_screen() -> void:
	EnvWater.set_tier("low")
	var m := EnvWater.material("pond")
	assert_eq(m.shader.resource_path, EnvWater.SHADER_LOW)
	assert_false(m.shader.code.contains("hint_screen_texture"), "the cheap variant is really cheaper")
	EnvWater.set_tier("high")
	assert_eq(EnvWater.material("pond").shader.resource_path, EnvWater.SHADER_HQ)
