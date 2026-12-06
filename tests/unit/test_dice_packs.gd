extends TestCase
## The dice model packs (game/dice/data/packs/*.json, DicePackLibrary): full attribution, face tables
## that can be right (every result once, one direction each, opposite faces where the shape has them),
## and, when the models are in the build, meshes that are centred and whose faces match the tables.

const PACKS := ["dd_dice", "dnd_dice_set", "dungeons_and_dragons_dice_set", "rpg_dice_set"]
const FACES := {"d4": 4, "d6": 6, "d8": 8, "d10": 10, "d100": 10, "d12": 12, "d20": 20}
const STYLE_KEYS := ["material", "pattern", "primary", "secondary", "ink", "numbers", "finish"]
const CC_BY := "https://creativecommons.org/licenses/by/4.0/"
## Dice whose shape has no opposite faces: the dd_dice d10 is a pentagonal bipyramid.
const NO_OPPOSITES := ["dd_dice:d10"]
## Centre-to-face distance in mm that the pack tool scales each die to (a d20 is about 22 mm across). The
## d4's table points at its corners instead, which sit 9-12 mm out (less where the tips are rounded).
const INRADIUS_MM := {"d6": 8.0, "d8": 5.8, "d10": 7.4, "d100": 7.4, "d12": 9.0, "d20": 8.74}


func before_each() -> void:
	DicePackLibrary.clear_cache()


func after_each() -> void:
	DicePackLibrary.clear_cache()


func test_every_pack_parses_with_full_attribution() -> void:
	assert_eq(DicePackLibrary.pack_ids(), PackedStringArray(PACKS), "one JSON per pack")
	for pid: String in PACKS:
		var p := DicePackLibrary.pack(pid)
		assert_false(p.is_empty(), "%s parses as a dice pack" % pid)
		assert_eq(p.get("version"), 1, "%s version" % pid)
		assert_eq(p.get("id"), pid, "%s id matches its file name" % pid)
		for key: String in ["title", "author", "source"]:
			assert_false(String(p.get(key, "")).strip_edges().is_empty(), "%s names its %s" % [pid, key])
		assert_true(String(p.get("source", "")).begins_with("https://sketchfab.com/3d-models/"), "%s links its source page" % pid)
		assert_eq(p.get("license"), "CC-BY-4.0", "%s licence" % pid)
		assert_eq(p.get("license_url"), CC_BY, "%s licence link" % pid)
		assert_eq(p.get("file"), "res://assets/dice/%s/%s.glb" % [pid, pid], "%s model path" % pid)
		var sets: Array = p.get("sets", [])
		assert_false(sets.is_empty(), "%s has sets" % pid)
		var seen := {}
		for s: Dictionary in sets:
			var sid := String(s.get("id", ""))
			assert_false(seen.has(sid), "%s: set id %s appears once" % [pid, sid])
			seen[sid] = true
			assert_true(sid.is_valid_identifier(), "%s: set id %s is snake_case" % [pid, sid])
			assert_false(String(s.get("name", "")).is_empty(), "%s/%s has a display name" % [pid, sid])
			assert_true(s.get("emissive") is bool, "%s/%s says whether it glows" % [pid, sid])
			var style: Dictionary = s.get("fallback_style", {})
			for key: String in STYLE_KEYS:
				assert_true(style.has(key), "%s/%s fallback_style has %s" % [pid, sid, key])
			assert_false((s.get("dice", {}) as Dictionary).is_empty(), "%s/%s has dice" % [pid, sid])
	var credits := DicePackLibrary.credits()
	assert_eq(credits.size(), PACKS.size(), "one credit per pack")
	for c: Dictionary in credits:
		assert_eq(c.get("license"), "CC-BY-4.0", "%s credit licence" % c.get("pack_id"))
		assert_false(String(c.get("author", "")).is_empty(), "%s credit names the author" % c.get("pack_id"))


func test_credits_files_name_every_pack() -> void:
	if not FileAccess.file_exists("res://assets/dice/credits.json"):
		return  # a build without the assets folder
	var md := FileAccess.get_file_as_string("res://assets/dice/CREDITS.md")
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/dice/credits.json"))
	assert_true(parsed is Dictionary, "credits.json parses")
	var listed := {}
	var entries: Array = (parsed as Dictionary).get("assets", []) if parsed is Dictionary else []
	for e: Variant in entries:
		var d: Dictionary = e
		listed[String(d.get("pack_id", ""))] = d
	for pid: String in PACKS:
		var p := DicePackLibrary.pack(pid)
		assert_true(listed.has(pid), "credits.json lists %s" % pid)
		assert_true(md.contains(String(p.get("author", "?"))) and md.contains(String(p.get("source", "?"))), "CREDITS.md credits %s" % pid)


func test_face_tables_are_consistent() -> void:
	var dice_checked := 0
	for full_id: String in DicePackLibrary.set_ids():
		var pid := full_id.get_slice("/", 0)
		var sid := full_id.get_slice("/", 1)
		var dice: Dictionary = DicePackLibrary.set_info(full_id).get("dice", {})
		for kind: String in dice:
			var where := "%s %s" % [full_id, kind]
			assert_true(FACES.has(kind), "%s: known kind" % where)
			if not FACES.has(kind):
				continue
			var die: Dictionary = dice[kind]
			assert_eq(die.get("node"), "%s_%s" % [sid, kind], "%s node name" % where)
			assert_has(["vertex", "bottom"] if kind == "d4" else ["face"], String(die.get("read", "")), "%s read style" % where)
			var raw: Array = die.get("up_table", [])
			for e: Dictionary in raw:
				var d: Array = e.get("dir", [])
				assert_eq(d.size(), 3, "%s: dir has 3 parts" % where)
				if d.size() == 3:
					assert_almost(Vector3(d[0], d[1], d[2]).length(), 1.0, 0.002, "%s: dir is a unit vector" % where)
			var table := DicePackLibrary.up_table(full_id, kind)
			var n: int = FACES[kind]
			assert_eq(table.size(), n, "%s has %d entries" % [where, n])
			var values: Array[int] = []
			for e: Dictionary in table:
				values.append(int(e["value"]))
			values.sort()
			assert_eq(values, _expected_values(kind), "%s: every result exactly once" % where)
			_check_directions(where, table, kind, "%s:%s" % [pid, kind], bool(die.get("standard_opposites", false)))
			dice_checked += 1
	assert_true(dice_checked >= 90, "checked every die (%d)" % dice_checked)


func test_library_lookups() -> void:
	var ids := DicePackLibrary.set_ids()
	assert_has(ids, DicePackLibrary.DM_DEFAULT_SET, "the DM's default set exists")
	assert_has(ids, DicePackLibrary.DM_ALTERNATIVE_SET, "the alternative DM set exists")
	var ember := DicePackLibrary.set_info(DicePackLibrary.DM_DEFAULT_SET)
	assert_eq(ember.get("emissive"), true, "emberfire glows")
	assert_eq(ember.get("author"), "JayDesigns3D", "set_info carries the pack's attribution")
	assert_eq(ember.get("kinds"), PackedStringArray(["d4", "d6", "d8", "d100", "d12", "d20"]), "emberfire kinds")
	assert_eq((ember.get("surfaces", {}) as Dictionary).get("Numbers"), "numbers", "emberfire numbers surface")
	assert_eq(DicePackLibrary.set_info("rpg_dice_set/ember_black").get("emissive"), true, "ember black glows")
	assert_false(DicePackLibrary.has_die("dd_dice/gold", "d4"), "dd_dice has no d4")
	assert_true(DicePackLibrary.has_die("dd_dice/gold", "d20"), "dd_dice has a d20")
	assert_eq(DicePackLibrary.set_info("nope/none"), {}, "unknown set")
	assert_eq(DicePackLibrary.set_info("dd_dice"), {}, "a pack id isn't a set id")
	assert_eq(DicePackLibrary.pack("no_such_pack"), {}, "unknown pack")
	assert_true(DicePackLibrary.up_table("dd_dice/gold", "d4").is_empty(), "no table for a missing die")
	assert_null(DicePackLibrary.die_mesh("dd_dice/gold", "d4"), "no mesh for a missing die")
	assert_null(DicePackLibrary.die_mesh("nope/none", "d6"), "no mesh for an unknown set")
	# A d10 printed "0" counts as 10; the percentile die's "00" counts as 0.
	assert_eq(_label_of("rpg_dice_set/azure", "d10", 10), "0", "rpg d10 prints 0 for 10")
	assert_eq(_label_of("dnd_dice_set/red", "d10", 10), "10", "dnd d10 prints 10")
	assert_eq(_label_of(DicePackLibrary.DM_DEFAULT_SET, "d100", 0), "00", "percentile 00 is 0")
	assert_eq(_label_of(DicePackLibrary.DM_DEFAULT_SET, "d100", 90), "90", "percentile 90")


func test_read_up_finds_each_result() -> void:
	for full_id: String in DicePackLibrary.set_ids():
		var info := DicePackLibrary.set_info(full_id)
		for kind: String in info.get("kinds", PackedStringArray()):
			for e: Dictionary in DicePackLibrary.up_table(full_id, kind):
				var dir: Vector3 = e["dir"]
				var tilted := (dir + dir.cross(Vector3(0.3, 0.5, 0.8)).normalized() * 0.15).normalized()
				assert_eq(DicePackLibrary.read_up(full_id, kind, tilted).get("value"), e["value"], "%s %s reads %s when slightly tilted" % [full_id, kind, e["label"]])
				assert_true(DicePackLibrary.dir_for_value(full_id, kind, int(e["value"])).is_equal_approx(dir), "%s %s dir_for_value(%s)" % [full_id, kind, e["value"]])
	assert_eq(DicePackLibrary.dir_for_value("rpg_dice_set/azure", "d6", 7), Vector3.ZERO, "a d6 can't show 7")


func test_meshes_are_centred_and_match_the_tables() -> void:
	# The models live in assets/ (Git LFS); test builds without them skip this.
	for pid: String in PACKS:
		if not ResourceLoader.exists(String(DicePackLibrary.pack(pid).get("file", ""))):
			assert_null(DicePackLibrary.die_mesh("%s/%s" % [pid, _first_set(pid)], "d6"), "%s: no model, no mesh" % pid)
			continue
		for full_id: String in DicePackLibrary.set_ids():
			if not full_id.begins_with(pid + "/"):
				continue
			var info := DicePackLibrary.set_info(full_id)
			var roles: Dictionary = info.get("surfaces", {})
			for kind: String in info.get("kinds", PackedStringArray()):
				var where := "%s %s" % [full_id, kind]
				var mesh := DicePackLibrary.die_mesh(full_id, kind)
				assert_not_null(mesh, "%s has a mesh" % where)
				if mesh == null:
					continue
				for i in range(mesh.get_surface_count()):
					var mat := mesh.surface_get_material(i)
					if not roles.is_empty() and mat != null:
						assert_true(roles.has(mat.resource_name), "%s surface %s has a role" % [where, mat.resource_name])
				_check_centre_and_size(where, mesh, DicePackLibrary.up_table(full_id, kind), kind)
				if full_id.get_slice("/", 1) == _first_set(pid):
					_check_mesh_faces(where, mesh, DicePackLibrary.up_table(full_id, kind), kind)


# --- helpers ---


func _expected_values(kind: String) -> Array[int]:
	var out: Array[int] = []
	if kind == "d100":
		for i in range(10):
			out.append(i * 10)
	else:
		for i in range(1, int(FACES[kind]) + 1):
			out.append(i)
	return out


func _check_directions(where: String, table: Array[Dictionary], kind: String, pack_kind: String, standard: bool) -> void:
	for i in range(table.size()):
		for j in range(i + 1, table.size()):
			var dot := (table[i]["dir"] as Vector3).dot(table[j]["dir"] as Vector3)
			assert_true(dot < 0.99, "%s: %s and %s point different ways" % [where, table[i]["label"], table[j]["label"]])
	if kind == "d4":
		# A regular tetrahedron: every pair of corner (or face) directions is 109.5 degrees apart.
		for i in range(table.size()):
			for j in range(i + 1, table.size()):
				assert_almost((table[i]["dir"] as Vector3).dot(table[j]["dir"] as Vector3), -1.0 / 3.0, 0.02, "%s is a regular tetrahedron" % where)
		return
	if NO_OPPOSITES.has(pack_kind):
		return
	var sums := {}
	for e: Dictionary in table:
		var partner := {}
		for o: Dictionary in table:
			if (e["dir"] as Vector3).dot(o["dir"] as Vector3) < -0.99:
				partner = o
		assert_false(partner.is_empty(), "%s: %s has an opposite face" % [where, e["label"]])
		if not partner.is_empty():
			sums[String(e["label"]).to_int() + String(partner["label"]).to_int()] = true
	if standard:
		var expected := int(FACES[kind]) + 1
		if kind == "d10" and _has_label(table, "0"):
			expected = 9
		assert_eq(sums.keys(), [expected], "%s: opposite faces add up to %d" % [where, expected])


## The die is centred: every face (d4: corner) is the same distance from the origin, within 1 mm.
func _check_centre_and_size(where: String, mesh: Mesh, table: Array[Dictionary], kind: String) -> void:
	var verts := PackedVector3Array()
	for i in range(mesh.get_surface_count()):
		verts.append_array(mesh.surface_get_arrays(i)[Mesh.ARRAY_VERTEX])
	var low := INF
	var high := -INF
	var sum := 0.0
	for e: Dictionary in table:
		var dir: Vector3 = e["dir"]
		var reach := -INF
		for v: Vector3 in verts:
			reach = maxf(reach, v.dot(dir))
		low = minf(low, reach)
		high = maxf(high, reach)
		sum += reach
	var mean := sum / maxf(table.size(), 1)
	assert_true(high - low < 1.0, "%s is centred within 1 mm (faces %.2f-%.2f mm out)" % [where, low, high])
	if kind == "d4":
		assert_true(mean > 9.0 and mean < 12.5, "%s corners are %.2f mm out" % [where, mean])
	else:
		assert_almost(mean, float(INRADIUS_MM[kind]), 0.5, "%s faces are %.2f mm out" % [where, mean])


## Every face direction is the outward normal of a real flat face of the mesh (d4: points at a corner).
func _check_mesh_faces(where: String, mesh: Mesh, table: Array[Dictionary], kind: String) -> void:
	var verts := mesh.get_faces()
	if kind == "d4":
		var far := 0.0
		for v: Vector3 in verts:
			far = maxf(far, v.length())
		for e: Dictionary in table:
			var best := -1.0
			for v: Vector3 in verts:
				if v.length() > far * 0.8:
					best = maxf(best, v.normalized().dot(e["dir"] as Vector3))
			assert_true(best > 0.97, "%s: %s points at a corner (%.3f)" % [where, e["label"], best])
		return
	var dirs: Array[Vector3] = []
	var area: Array[float] = []
	for e: Dictionary in table:
		dirs.append(e["dir"])
		area.append(0.0)
	var total := 0.0
	for t in range(0, verts.size(), 3):
		# Godot's front faces wind clockwise, so this cross product points out of the die.
		var c := (verts[t + 2] - verts[t]).cross(verts[t + 1] - verts[t])
		var a := c.length()
		if a < 1e-9:
			continue
		total += a
		var nrm := c / a
		for k in range(dirs.size()):
			if nrm.dot(dirs[k]) > 0.996:
				area[k] += a
				break
	for k in range(dirs.size()):
		var share := area[k] / maxf(total, 1e-9)
		assert_true(share > 0.25 / dirs.size(), "%s: %s matches a flat face of the mesh (%.1f%% of the area)" % [where, table[k]["label"], share * 100.0])


func _has_label(table: Array[Dictionary], label: String) -> bool:
	for e: Dictionary in table:
		if e["label"] == label:
			return true
	return false


func _label_of(full_id: String, kind: String, value: int) -> String:
	for e: Dictionary in DicePackLibrary.up_table(full_id, kind):
		if int(e["value"]) == value:
			return e["label"]
	return ""


func _first_set(pid: String) -> String:
	var sets: Array = DicePackLibrary.pack(pid).get("sets", [])
	return String((sets[0] as Dictionary).get("id", "")) if not sets.is_empty() else ""
