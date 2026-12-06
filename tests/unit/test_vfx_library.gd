extends TestCase
## The VFX library data (game/vfx/data/vfx_library.json) and its recipe resolver (Phase 10).

var lib: VfxLibrary


func before_each() -> void:
	lib = VfxLibrary.new()
	lib.load_file()


func test_library_loads_and_every_entry_is_valid() -> void:
	assert_true(lib.is_loaded(), lib.load_error)
	assert_eq(lib.validate(), PackedStringArray(), "library problems")


func test_sounds_are_checked_against_the_audio_mix_when_present() -> void:
	lib.validate()
	if FileAccess.file_exists(VfxLibrary.AUDIO_MIX):
		assert_true(lib.sounds_checked(), "audio_mix.json is here, so every sound moment was checked")


func test_all_thirteen_damage_types_are_listed() -> void:
	var want := ["acid", "bludgeoning", "cold", "fire", "force", "lightning", "necrotic", "piercing", "poison", "psychic", "radiant", "slashing", "thunder"]
	var have := Array(lib.damage_types())
	have.sort()
	assert_eq(have, want)


func test_every_damage_type_looks_distinct() -> void:
	var mains := {}
	var motif_sets := {}
	for t: String in lib.damage_types():
		var r := lib.resolve("sphere_burst", t)
		var main: Color = (r["palette"] as Dictionary)["main"]
		var key := main.to_html(false)
		assert_false(mains.has(key), "%s shares its main colour with %s" % [t, mains.get(key, "")])
		mains[key] = t
		var names := PackedStringArray()
		for l: Dictionary in r["motifs"]:
			names.append(String(l.get("motif", "")))
		var sig := ",".join(names)
		assert_false(motif_sets.has(sig), "%s uses exactly the same motifs as %s" % [t, motif_sets.get(sig, "")])
		motif_sets[sig] = t


func test_every_damage_type_resolves_for_every_kind() -> void:
	assert_true(lib.kinds().size() >= 17, "all the kinds in the brief")
	for kind: String in lib.kinds():
		for t: String in lib.damage_types():
			var r := lib.resolve(kind, t, {"radius_ft": 20})
			assert_eq(String(r["kind"]), kind)
			assert_eq(String(r["warning"]), "", "%s x %s" % [kind, t])
			var kd := lib.kind_def(kind)
			if not bool(kd.get("force_style", false)):
				assert_eq(String(r["style"]), t, "%s x %s style" % [kind, t])
			assert_true((r["layers"] as Array).size() + (r["motifs"] as Array).size() > 0, "%s x %s draws something" % [kind, t])
			assert_true(float(r["duration"]) > 0.0)


func test_main_kinds_carry_their_damage_motifs() -> void:
	for kind: String in ["melee_hit", "projectile", "spell_bolt", "beam", "cone", "sphere_burst", "cylinder", "line"]:
		for t: String in lib.damage_types():
			var r := lib.resolve(kind, t)
			if kind == "line" and t == "lightning":
				continue  # Lightning Bolt replaces its layers with the bolt itself
			assert_false((r["motifs"] as Array).is_empty(), "%s x %s has no %s motifs" % [kind, t, t])


func test_unknown_kind_falls_back_and_says_so() -> void:
	var r := lib.resolve("no_such_kind", "fire")
	assert_eq(String(r["kind"]), "spell_bolt")
	assert_ne(String(r["warning"]), "")


func test_homebrew_colour_override_rebuilds_the_palette() -> void:
	var r := lib.resolve("spell_bolt", "", {"colour_override": "#22cc88"})
	var main: Color = (r["palette"] as Dictionary)["main"]
	assert_almost(main.g, Color.html("#22cc88").g, 0.01)
	var light: Dictionary = r["light"]
	assert_almost((light["color"] as Color).r, Color.html("#22cc88").r, 0.01)
	assert_eq(String(r["style"]), "arcane", "no damage type -> the kind's default style")


func test_particle_counts_never_drop_on_a_higher_tier() -> void:
	for name: String in (lib.data["motifs"] as Dictionary):
		var m := lib.motif(name)
		if String(m.get("layer", "")) != "particles":
			continue
		var layer := lib._layer(m, "impact")
		var prev := -1
		for tier: String in VfxLibrary.TIERS:
			var n := lib.count_for(layer, tier)
			assert_true(n >= prev, "%s: %s has fewer particles than the tier below" % [name, tier])
			prev = n


func test_low_tier_has_no_lights_and_no_refraction() -> void:
	var low := lib.tier_info("low")
	assert_false(bool(low["lights"]))
	assert_eq(int(low["max_lights"]), 0)
	assert_false(bool(low["refraction"]))
	assert_true(bool(lib.tier_info("high")["lights"]))


func test_explosions_get_shockwave_air_burst_and_heat() -> void:
	for kind: String in ["sphere_burst", "cube", "cylinder"]:
		var r := lib.resolve(kind, "fire")
		var names := PackedStringArray()
		for l: Dictionary in r["motifs"]:
			names.append(String(l.get("motif", "")))
		for want: String in ["blast_shockwave", "air_burst_dust", "air_burst_sparks", "blast_heat"]:
			assert_true(names.has(want), "%s x fire lacks %s" % [kind, want])
		assert_false(names.has("heat_haze"), "the explosion's heat replaces the plain haze")
		assert_true(float(r["explosion"]) > 0.0)
	assert_eq(float(lib.resolve("melee_hit", "fire")["explosion"]), 0.0, "a sword hit is no explosion")


func test_explosive_items_resolve() -> void:
	for id: String in ["alchemists_fire", "bomb", "grenade", "powder_keg", "explosive"]:
		var it := lib.item(id)
		assert_false(it.is_empty(), id)
		var r := lib.resolve(String(it["kind"]), String(it["damage_type"]), {"explosion": it["explosion"], "radius_ft": it["radius_ft"]})
		assert_true(float(r["explosion"]) > 0.0, id)


func test_conditions_map_to_styles() -> void:
	assert_eq(lib.style_of("condition_apply", "poisoned"), "poison")
	assert_eq(lib.style_of("condition_apply", "frightened"), "psychic")
	assert_eq(lib.style_of("heal", "fire"), "heal", "healing always looks like healing")


func test_material_keys_parse() -> void:
	assert_eq(int(VfxLibrary.parse_mat("add.spark.vel")["billboard"]), 1)
	assert_eq(int(VfxLibrary.parse_mat("mix.chunk.mesh")["shape"]), 11)
	assert_true(VfxLibrary.parse_mat("add.nope.cam").is_empty())


func test_a_broken_library_is_reported() -> void:
	var bad := VfxLibrary.new()
	bad.load_dict({"tiers": {"low": {"lights": true}}, "damage_types": ["fire"], "styles": {"fire": {"palette": {"core": "nope"}, "motifs": {"impact": ["missing"]}}},
		"motifs": {"m": {"layer": "particles", "n": [4, 2, 8, 9], "mat": "add.x.cam"}}, "kinds": {"k": {"geometry": "blob"}}})
	var problems := bad.validate()
	var text := "\n".join(problems)
	assert_true(text.contains("Low must have no effect lights"), text)
	assert_true(text.contains("unknown motif 'missing'"), text)
	assert_true(text.contains("counts must not drop"), text)
	assert_true(text.contains("geometry 'blob'"), text)
	assert_true(text.contains("13 5e damage types"), text)


func test_ribbons_fill_a_mesh_in_one_surface() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var lines := VfxBolt.channel(rng, Vector3(-5, 1, 0), Vector3(5, 1, 0), 0.16, 2)
	var segs := 0
	for l: Dictionary in lines:
		segs += (l["pts"] as PackedVector3Array).size() - 1
	var am := ArrayMesh.new()
	VfxBolt.ribbons(am, lines, Vector3(0, 10, 10), 0.2, 0.3)
	assert_eq(am.get_surface_count(), 1)
	assert_eq(am.surface_get_array_len(0), segs * 6, "two triangles per segment")
	VfxBolt.ribbons(am, lines, Vector3(0, 10, 10), 0.2)
	assert_eq(am.get_surface_count(), 1, "redrawn, not added to")
	var im := ImmediateMesh.new()
	VfxBolt.ribbons(im, lines, Vector3(0, 10, 10), 0.2)
	assert_eq(im.get_surface_count(), 1, "an ImmediateMesh still works")
	VfxBolt.ribbons(am, [], Vector3.ZERO, 0.2)
	assert_eq(am.get_surface_count(), 0, "no lines: an empty mesh")


func test_ribbons_cost() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	var lines := VfxBolt.channel(rng, Vector3(-9, 1, 0), Vector3(9, 1, 0), 0.16, 2)
	var best := {"array": 1 << 40, "immediate": 1 << 40, "channel": 1 << 40}
	var am := ArrayMesh.new()
	var im := ImmediateMesh.new()
	for i in 20:
		var t0 := Time.get_ticks_usec()
		VfxBolt.ribbons(am, lines, Vector3(0, 10, 10), 0.2, 0.3)
		var t1 := Time.get_ticks_usec()
		VfxBolt.ribbons(im, lines, Vector3(0, 10, 10), 0.2, 0.3)
		var t2 := Time.get_ticks_usec()
		VfxBolt.channel(rng, Vector3(-9, 1, 0), Vector3(9, 1, 0), 0.16, 2)
		var t3 := Time.get_ticks_usec()
		best["array"] = mini(int(best["array"]), t1 - t0)
		best["immediate"] = mini(int(best["immediate"]), t2 - t1)
		best["channel"] = mini(int(best["channel"]), t3 - t2)
	print("[vfx cost] one bolt (us, best of 20): ribbons into ArrayMesh %d, into ImmediateMesh %d, channel %d" % [best["array"], best["immediate"], best["channel"]])
	assert_true(int(best["array"]) < 5000)
