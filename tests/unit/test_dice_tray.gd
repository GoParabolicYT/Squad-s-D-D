extends TestCase
## 3D dice (Phase 6.3) and dice sets: shapes, face tables, the symmetry turn that makes a die show the decided
## face, dice-set data and share codes, and a real (headless) physics throw that lands on the host's numbers.


func test_procedural_face_tables_are_complete_and_standard() -> void:
	var sums := {"d6": 7, "d8": 9, "d12": 13, "d20": 21}
	for kind: String in ["d4", "d6", "d8", "d10", "d100", "d12", "d20", "d3"]:
		var table := DieGeometry.up_table(kind)
		var expected := {"d4": 4, "d6": 6, "d8": 8, "d10": 10, "d100": 10, "d12": 12, "d20": 20, "d3": 6}
		assert_eq(table.size(), int(expected[kind]), kind)
		var seen := {}
		for e: Dictionary in table:
			seen[int(e["value"])] = int(seen.get(int(e["value"]), 0)) + 1
			assert_almost((e["dir"] as Vector3).length(), 1.0, 1e-4)
			if sums.has(kind) or kind == "d10" or kind == "d100":
				var opp := DieGeometry.read_up(table, -(e["dir"] as Vector3))
				var a := int(e["value"])
				var b := int(opp["value"])
				if sums.has(kind):
					assert_eq(a + b, int(sums[kind]), "%s opposite faces" % kind)
				elif kind == "d10":
					assert_eq(a % 10 + b % 10, 9, "d10 printed digits add to 9")
				else:
					assert_eq(a + b, 90, "tens die opposite faces")
		if kind == "d3":
			assert_eq(seen, {1: 2, 2: 2, 3: 2}, "a d3 is a d6 numbered 1-3 twice")
		elif kind != "d100":
			assert_eq(seen.size(), table.size(), "%s: every number once" % kind)


func test_symmetry_turn_shows_every_value_on_every_face() -> void:
	for kind: String in ["d4", "d6", "d8", "d10", "d100", "d12", "d20"]:
		var table := DieGeometry.up_table(kind)
		var dirs: Array[Vector3] = []
		for e: Dictionary in table:
			dirs.append(e["dir"])
		var bad := 0
		for landed: Dictionary in table:
			for want: Dictionary in table:
				var r := DieGeometry.symmetry_to(table, int(want["value"]), landed["dir"])
				var moved := r * (want["dir"] as Vector3)
				if moved.dot(landed["dir"] as Vector3) < 0.999:
					bad += 1
				for d: Vector3 in dirs:
					var hit := false
					for e2: Vector3 in dirs:
						hit = hit or (r * d).dot(e2) > 0.999
					if not hit:
						bad += 1
						break
		assert_eq(bad, 0, "%s: every value can be turned onto every landed face by a true symmetry" % kind)


func test_meshes_build_with_numbers_on_every_face() -> void:
	for kind: String in ["d4", "d6", "d8", "d10", "d100", "d12", "d20"]:
		for rounding: float in [0.0, 1.0]:
			var mesh := DieGeometry.build_mesh(kind, rounding)
			assert_eq(mesh.get_surface_count(), 1)
			var arrays := mesh.surface_get_arrays(0)
			var uv2: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
			var cells := {}
			for v: Vector2 in uv2:
				if v.x >= 0.0:
					cells[int(v.x)] = true
			var want := 4 if kind == "d4" else (DieGeometry.up_table(kind).size())
			assert_eq(cells.size(), want, "%s: one glyph per number" % kind)
			var pos: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var outward := true
			for i in range(0, pos.size(), 3):
				var n := (pos[i + 1] - pos[i]).cross(pos[i + 2] - pos[i])
				if n.dot(pos[i] + pos[i + 1] + pos[i + 2]) > 1e-6:
					outward = false
			assert_true(outward, "%s: every triangle wound for the engine's front faces" % kind)


func test_glyph_atlas_has_every_label() -> void:
	for label: String in ["1", "6", "9", "10", "20", "00", "90", "0"]:
		assert_true(DiceGlyphs.cell_of(label) >= 0, label)
	assert_eq(DiceGlyphs.cell_of("21"), -1)
	var img := DiceGlyphs.build_image("classic")
	assert_eq(img.get_width(), DiceGlyphs.COLUMNS * DiceGlyphs.CELL)
	var cell := DiceGlyphs.cell_of("8")
	var origin := Vector2i((cell % DiceGlyphs.COLUMNS) * DiceGlyphs.CELL, (cell / DiceGlyphs.COLUMNS) * DiceGlyphs.CELL)
	var inked := 0
	for y in range(0, DiceGlyphs.CELL, 4):
		for x in range(0, DiceGlyphs.CELL, 4):
			if img.get_pixel(origin.x + x, origin.y + y).a > 0.5:
				inked += 1
	assert_true(inked > 20, "the 8 is drawn (%d samples inked)" % inked)


func test_expand_turns_a_roll_into_physical_dice() -> void:
	var dice := DiceTray.expand([{"sides": 100, "value": 37}, {"sides": 100, "value": 100}, {"sides": 100, "value": 40}, {"sides": 7, "value": 3}, {"sides": 20, "value": 5, "kept": false}])
	assert_eq(dice.size(), 7, "three d100s are six dice; the d7 has no physical die")
	assert_eq(dice[0], {"kind": "d100", "value": 30, "kept": true})
	assert_eq(dice[1], {"kind": "d10", "value": 7, "kept": true})
	assert_eq(dice[2], {"kind": "d100", "value": 0, "kept": true}, "100 is 00 + 0")
	assert_eq(dice[3], {"kind": "d10", "value": 10, "kept": true}, "the units die shows 0 (its value 10)")
	assert_eq(dice[5], {"kind": "d10", "value": 10, "kept": true})
	assert_eq(dice[6], {"kind": "d20", "value": 5, "kept": false})


func test_dice_sets_validate_and_presets_load() -> void:
	var ids := DiceSet.preset_ids()
	assert_true(ids.size() >= 16, "at least 16 presets (got %d)" % ids.size())
	assert_eq(ids[0], DiceSet.DM_DEFAULT_PRESET, "the DM's set leads the gallery")
	for id: String in ids:
		if id.begins_with("pack:"):
			continue
		var r := DiceSet.validate(DiceSet.preset(id))
		assert_ok(r, id)
	assert_eq(String(DiceSet.dm_default()["model"]), "dungeons_and_dragons_dice_set/emberfire")
	assert_ne(DiceSet.player_default(0)["name"], DiceSet.player_default(1)["name"], "players start with different dice")
	var custom := DiceSet.defaults("Mine")
	custom["overrides"] = {"d20": {"primary": "#ff0000", "numbers": "glowing"}}
	var style := DiceSet.style_for(custom, "d20")
	assert_eq(String(style["primary"]), "#ff0000")
	assert_eq(String(DiceSet.style_for(custom, "d6")["primary"]), String(DiceSet.DEFAULT_STYLE["primary"]), "overrides are per die type")
	var broken := DiceSet.defaults()
	(broken["style"] as Dictionary)["material"] = "cheese"
	assert_err(DiceSet.validate(broken), &"schema")
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	for i in range(20):
		assert_ok(DiceSet.validate(DiceSet.random_set(rng)), "random set %d" % i)


func test_share_codes_round_trip_and_reject_junk() -> void:
	var original := DiceSet.preset("obsidian_kintsugi")
	var code := DiceSet.to_code(original)
	assert_true(code.begins_with("LDS1:"))
	assert_true(code.length() < 1500, "codes stay short enough to paste in chat (%d)" % code.length())
	var back := DiceSet.from_code(code)
	assert_ok(back)
	assert_eq(JsonUtil.stringify(back.value), JsonUtil.stringify(original))
	assert_ok(DiceSet.from_code("  " + code.insert(20, "\n") + "  "), "line breaks from chat apps are ignored")
	assert_err(DiceSet.from_code(""), &"empty")
	assert_err(DiceSet.from_code("hello"), &"not_a_code")
	assert_err(DiceSet.from_code("LDS1:%%%%"), &"bad_code")
	assert_err(DiceSet.from_code(code.left(code.length() - 8)), &"bad_code")
	assert_err(DiceSet.from_code("LDS1:" + Marshalls.utf8_to_base64("{\"format\": \"something else\"}")), &"bad_set")
	var huge := "LDS1:" + Marshalls.utf8_to_base64(JSON.stringify({"format": "lantern.dice_set", "version": 1, "name": "x".repeat(5000), "style": {}}))
	assert_err(DiceSet.from_code(huge), &"too_long")


func test_table_rules_decide_whose_dice_you_see() -> void:
	var mine := DiceSet.preset("jade_temple")
	var theirs := DiceSet.preset("dragons_hoard")
	assert_eq(DiceSet.effective(theirs, mine)["name"], theirs["name"], "normally you see their dice")
	assert_eq(DiceSet.effective(theirs, mine, {}, {"show_others_in_my_set": true})["name"], mine["name"])
	var uniform := DiceSet.preset("marble_hall")
	assert_eq(DiceSet.effective(theirs, mine, {"uniform_dice": true, "uniform_set": uniform}, {"show_others_in_my_set": true})["name"], uniform["name"], "the DM's rule wins")


func test_a_real_throw_lands_on_the_host_numbers() -> void:
	var tray := DiceTray.new()
	tray.throw_seed = 4242
	tree.root.add_child(tray)
	var host := DiceHost.new()
	var req := RollRequest.new(&"custom", "Every die", "1d4 + 1d6 + 1d8 + 1d10 + 1d12 + 2d20 + 1d100")
	var res: RollResult = host.roll_now(req).value
	var landed: Array[int] = []
	tray.die_landed.connect(func(_i: int, v: int) -> void: landed.append(v))
	var impacts: Array[float] = []
	tray.impact.connect(func(s: float, _p: Vector3, _snd: String, _cup: bool) -> void: impacts.append(s))
	tray.roll_result(res, DiceSet.preset("ivory_scholar"))
	var deadline := Time.get_ticks_msec() + 25000
	while tray.busy and Time.get_ticks_msec() < deadline:
		await tree.process_frame
	assert_false(tray.busy, "the throw finished")
	assert_eq(landed, tray.values, "every die shows the host's number on top")
	assert_eq(tray.values.size(), 9, "the d100 is two dice")
	assert_true(impacts.size() > 3, "impacts are reported for clatter sounds")
	for v: DieVisual in tray.dice:
		var size := tray.tray_size()
		var p := v.global_position
		assert_true(absf(p.x) < size.x * 0.5 and absf(p.z) < size.y * 0.5 and p.y > 0.0 and p.y < 1.0, "the %s rests inside the tray (%s)" % [v.kind, p])
		var up_local := (v.global_transform.basis * v.pivot.basis.orthonormalized()).inverse() * Vector3.UP
		assert_true(DieGeometry.rest_quality(v.table, up_local) > 0.97, "the %s rests flat, not on an edge" % v.kind)
	assert_eq(Engine.time_scale, 1.0, "the hidden run never changes the game's clock (the live table keeps its pace)")
	assert_eq(Engine.physics_ticks_per_second, 60)
	tray.queue_free()
	await tree.process_frame


func test_fast_dice_skip_the_throw() -> void:
	var tray := DiceTray.new()
	tray.fast_dice = true
	tree.root.add_child(tray)
	var finished: Array[int] = []
	tray.roll_finished.connect(func(vals: Array) -> void: finished.append(vals.size()))
	tray.roll([{"sides": 20, "value": 20}, {"sides": 6, "value": 3}, {"sides": 100, "value": 58}], DiceSet.preset("frost_crystal"), {"crit": true})
	assert_eq(finished, [4] as Array[int], "fast dice finish at once")
	for i in range(tray.dice.size()):
		assert_eq(int(tray.dice[i].top_entry()["value"]), tray.values[i])
	tray.queue_free()
	await tree.process_frame


func test_many_rollers_share_the_tray_in_lanes() -> void:
	var tray := DiceTray.new()
	tray.throw_seed = 77
	tree.root.add_child(tray)
	tray.set_lanes(["aria", "bram", "dm"])
	var started: Array[String] = []
	var finished: Dictionary = {}
	var glowing: Array[bool] = []  # one per settled die (lambdas capture ints by value, arrays by reference)
	var cups: Array[bool] = []  # whether each shake came with a real cup node
	var rattles: Array[float] = []
	tray.shake_started.connect(func(_id: String, cup: Node3D) -> void: cups.append(cup != null and cup.is_inside_tree()))
	tray.impact.connect(func(s: float, _p: Vector3, _snd: String, in_cup: bool) -> void:
		if in_cup:
			rattles.append(s))
	tray.throw_started.connect(func(id: String, _d: Array) -> void: started.append(id))
	tray.throw_finished.connect(func(id: String, vals: Array) -> void: finished[id] = vals)
	tray.die_settled.connect(func(die: DieVisual, _v: int) -> void: glowing.append(die.glows))
	tray.throw_for("aria", [{"sides": 20, "value": 17}], DiceSet.preset("jade_temple"), {"label": "Aria"})
	tray.throw_for("bram", [{"sides": 20, "value": 3}, {"sides": 20, "value": 12, "kept": false}], DiceSet.preset("frost_crystal"), {"label": "Bram"})
	tray.throw_for("dm", [{"sides": 6, "value": 6}, {"sides": 6, "value": 1}], DiceSet.dm_default(), {"label": "DM", "glows": true})
	assert_true(tray.busy)
	assert_eq(tray.rollers().size(), 3)
	var deadline := Time.get_ticks_msec() + 25000
	while tray.busy and Time.get_ticks_msec() < deadline:
		await tree.process_frame
	assert_false(tray.busy, "every throw finished")
	assert_eq(started.size(), 3, "each roller's dice leave the hand once")
	assert_eq(cups.size(), 3, "each roller shakes a cup first")
	assert_eq(cups.count(true), 3, "a real cup in the tray for the effects to follow")
	assert_true(rattles.size() >= 6, "the dice rattle in the cups (%d rattles)" % rattles.size())
	assert_eq(finished.get("aria"), [17], "Aria's d20 shows 17")
	assert_eq(finished.get("bram"), [3, 12], "Bram's two d20s show the host's numbers, the dropped one too")
	assert_eq(finished.get("dm"), [6, 1])
	assert_eq(glowing.size(), 5, "every die reports where it settled")
	assert_eq(glowing.count(true), 2, "only the DM's dice glow")
	for id: String in ["aria", "bram", "dm"]:
		for v: DieVisual in tray.dice_of(id):
			var base := v.global_position.y + v.lowest_offset(v.global_transform.basis)
			assert_true(base > -0.05 and base < 0.02, "the %s rests on the felt (base %.3f): nothing floats" % [v.kind, base])
	tray.screen_roll("dm")
	assert_true(tray.dice_of("dm").is_empty(), "a roll the viewer may not see leaves no dice")
	assert_eq(finished.get("dm"), [], "and reports no values")
	tray.queue_free()
	await tree.process_frame

