extends TestCase
## env_props: the props catalog (game/env/data/props.json) maps table prop kinds to real models. Every kind is a
## table kind this stream owns, every variant is a wrapper scene at scale 1 on the kind's footprint, and every
## model that is on this PC builds through EnvLibrary standing on the ground (docs/data/grounding_rules.json),
## inside its footprint, with its fires where the light sources expect them. The five PBR surface sets build.

const MPC := 1.524
## Kinds other streams own (orchestrator, 2026-12-06): nature, architecture, tavern and home furniture.
const NOT_MINE: PackedStringArray = ["tree_oak", "tree_pine", "bush", "log", "stump", "boulder", "tall_grass", "flowers",
	"rock_pile", "stalagmite", "crystal_cluster", "glow_mushrooms", "pool", "well", "fountain", "pillar", "broken_column",
	"ruin_wall", "arch", "palisade", "fence", "stairs_up", "stairs_down", "spiral_stairs", "scaffolding", "bar_counter",
	"keg_rack", "round_table", "table", "chair", "stool", "bench", "bed", "bunk_bed", "cot", "wardrobe", "bookshelf", "desk",
	"fireplace", "cook_pot", "cauldron", "spit_roast", "pantry_shelf", "wine_rack", "candle_cluster", "candelabra", "bucket",
	"cradle", "spinning_wheel"]
const SURFACES: PackedStringArray = ["metal", "gold", "paper", "plaster", "bone"]


func test_catalog_kinds_are_table_kinds_this_stream_owns() -> void:
	var kinds := EnvProps.kinds()
	for k: String in kinds:
		assert_true(PropBuilder.defs().has(k), "%s is a table prop kind" % k)
		assert_false(NOT_MINE.has(k), "%s belongs to another stream" % k)
		var vs: Array = (kinds[k] as Dictionary).get("variants", [])
		assert_true(vs.size() >= 1 and vs.size() <= 4, "%s has 1-4 variants (%d)" % [k, vs.size()])


func test_variants_follow_the_contract() -> void:
	var kinds := EnvProps.kinds()
	for k: String in kinds:
		var size: Array = PropBuilder.def(k).get("size", [1, 1])
		for vv: Variant in (kinds[k] as Dictionary).get("variants", []):
			var v: Dictionary = vv
			var scene := String(v.get("scene", ""))
			assert_true(scene.begins_with("res://game/env/props/scenes/") and scene.ends_with(".tscn"), "%s: wrapper scene %s" % [k, scene])
			assert_true(ResourceLoader.exists(scene), "%s: %s is in the project" % [k, scene])
			assert_almost(float(v.get("scale", 0.0)), 1.0, 1e-6, "%s: scale 1" % k)
			assert_almost(float(v.get("y_offset", 1.0)), 0.0, 1e-6, "%s: y_offset 0" % k)
			var fp: Array = v.get("footprint_m", [])
			assert_eq(fp.size(), 2, "%s: footprint_m" % k)
			if fp.size() == 2:
				assert_almost(float(fp[0]), float(size[0]) * MPC, 0.002, "%s: footprint x is the kind's" % k)
				assert_almost(float(fp[1]), float(size[1]) * MPC, 0.002, "%s: footprint z is the kind's" % k)


func test_models_on_this_pc_build_grounded_and_inside_their_footprint() -> void:
	var built := 0
	var kinds := EnvProps.kinds()
	for k: String in kinds:
		var size: Array = PropBuilder.def(k).get("size", [1, 1])
		var fp := Vector2(float(size[0]), float(size[1])) * MPC
		var vs: Array = (kinds[k] as Dictionary).get("variants", [])
		for i in vs.size():
			var v: Dictionary = vs[i]
			if not EnvProps.deps_ok(String(v["scene"])):
				continue
			var n := EnvLibrary.build(k, {"footprint_m": fp, "variant": i}, 7)
			assert_not_null(n, "%s/%s builds" % [k, v.get("id", i)])
			if n == null:
				continue
			built += 1
			var low := EnvProps.lowest_point(n)
			assert_true(low <= 0.02 and low >= -0.05, "%s/%s stands on the ground (lowest point %.3f m)" % [k, v.get("id", i), low])
			var es: Vector3 = n.get_meta(&"env_size", Vector3.ZERO)
			var overhang := bool((kinds[k] as Dictionary).get("overhang", false))
			assert_true(overhang or (es.x <= fp.x * 1.1 + 0.01 and es.z <= fp.y * 1.1 + 0.01),
				"%s/%s fits its footprint (%.2f x %.2f in %.2f x %.2f)" % [k, v.get("id", i), es.x, es.z, fp.x, fp.y])
			n.free()
	if built == 0:
		print("  (no env_props models on this PC: assets/hq/ is not in git; grounding not checked)")


## Kinds whose table shapes burn (a "flame" part): their models must carry the fire too. Glowing kinds without
## a flame (an orb, a ward) light the map from the prop itself and need no marker.
func _burns(k: String) -> bool:
	for p: Variant in PropBuilder.def(k).get("parts", []):
		if p is Dictionary and String((p as Dictionary).get("shape", "")) == "flame":
			return true
	return false


func test_light_sources_keep_their_fire() -> void:
	var kinds := EnvProps.kinds()
	for k: String in kinds:
		if _burns(k):
			var vs: Array = (kinds[k] as Dictionary).get("variants", [])
			for i in vs.size():
				var v: Dictionary = vs[i]
				assert_false((v.get("flames", []) as Array).is_empty(), "%s/%s lists its flames" % [k, v.get("id", i)])
				if not EnvProps.deps_ok(String(v["scene"])):
					continue
				var size: Array = PropBuilder.def(k).get("size", [1, 1])
				var n := EnvLibrary.build(k, {"footprint_m": Vector2(float(size[0]), float(size[1])) * MPC, "variant": i}, 1)
				assert_not_null(n, "%s/%s builds" % [k, v.get("id", i)])
				if n == null:
					continue
				var fl := EnvProps.flames(n)
				assert_false(fl.is_empty(), "%s/%s has a flame marker" % [k, v.get("id", i)])
				var es: Vector3 = n.get_meta(&"env_size", Vector3.ONE)
				for f: Vector3 in fl:
					assert_true(f.y > 0.0 and f.y <= es.y + 0.3, "%s/%s: flame at %.2f m inside its %.2f m height" % [k, v.get("id", i), f.y, es.y])
				n.free()


func test_build_for_table_gives_a_model_or_nothing() -> void:
	assert_true(EnvProps.build_for_table("no_such_kind", {}).is_empty(), "an unknown kind leaves the table's shapes")
	var built := 0
	for k: String in EnvProps.kinds():
		var r := EnvProps.build_for_table(k, {"id": "p1", "seed": 5, "color": "3355aa"})
		if r.is_empty():
			continue
		built += 1
		var n: Node3D = r["node"]
		assert_not_null(n, "%s: a node" % k)
		assert_true(r["flames"] is Array, "%s: its flames" % k)
		var again := EnvProps.build_for_table(k, {"id": "p1", "seed": 5})
		assert_eq(str(n.get_meta(&"env_variant", "")), str((again["node"] as Node3D).get_meta(&"env_variant", "")),
			"%s: the same record builds the same variant" % k)
		(again["node"] as Node3D).free()
		n.free()
		if built >= 6:
			break


func test_flames_follow_the_model_through_turns_and_scale() -> void:
	var root := Node3D.new()
	var model := Node3D.new()
	model.rotation.y = PI * 0.5
	model.scale = Vector3.ONE * 2.0
	root.add_child(model)
	var m := Marker3D.new()
	m.position = Vector3(1, 0.5, 0)
	m.set_meta(&"flame", true)
	model.add_child(m)
	var fl := EnvProps.flames(root)
	assert_eq(fl.size(), 1)
	assert_true(fl[0].is_equal_approx(Vector3(0, 1, -2)), "turned and scaled: %s" % fl[0])
	root.free()


func test_surface_sets_are_listed_and_build_when_imported() -> void:
	for s: String in SURFACES:
		assert_true(EnvPropSurfaces.has(s), "%s has a set" % s)
		var e: Dictionary = EnvPropSurfaces.entries()[s]
		var arm := String(e.get("arm", ""))
		if not ResourceLoader.exists(arm):
			continue
		var m := EnvPropSurfaces.material(s, Color(0.5, 0.4, 0.3))
		assert_not_null(m, "%s builds" % s)
		if m == null:
			continue
		assert_true(m.normal_enabled and m.normal_texture != null, "%s has relief" % s)
		assert_true(m.roughness_texture != null, "%s has its roughness map" % s)
		assert_true(m.uv1_triplanar, "%s is triplanar like the table's sets" % s)
		assert_eq(EnvPropSurfaces.material(s, Color(0.5, 0.4, 0.3)), m, "%s is cached per colour" % s)
	assert_null(EnvPropSurfaces.material("glass", Color.WHITE), "surfaces without a set stay shader-made")
	assert_null(EnvLibrary.surface("water", Color.WHITE), "EnvLibrary forwards to the same sets")
