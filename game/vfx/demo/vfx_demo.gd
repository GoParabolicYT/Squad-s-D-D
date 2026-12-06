extends Node3D
## The VFX gallery (Phase 10): every effect kind with a few damage types, on a sample board with minis.
##
##   Godot --path . res://game/vfx/demo/vfx_demo.tscn                     (watch it loop; Space = next)
##   ... -- --render <absolute folder>                                     (screenshots at 1366x768 on High
##                                                                          and Low, contact sheets, frame times)
##   ... -- --render <folder> --only explosions                            (one group: explosions, melee, ...)
##   ... -- --render <folder> --perf-only [--warm] [--no-lazy]             (first plays only: optionally after
##                                                                          warm_for, or building all at once)
## Each shot is taken mid-effect. The perf pass plays a 10-target fireball and three Lightning Bolts at once,
## over and over, with vsync off, on High and on Low, and writes perf.json next to the screenshots.

const CELL := 1.524
const COLS := 16
const ROWS := 12
const SIZE := Vector2i(1366, 768)

var vfx: VfxPlayer
var cam: Camera3D
var env: Environment
var world_env: WorldEnvironment
var key: DirectionalLight3D
var tokens: Dictionary = {}
var caption: Label
var _shots: Array[Dictionary] = []
var _skip := false
var _temp: Array[Node] = []


func _ready() -> void:
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_size(SIZE)
	_build_world()
	vfx = VfxPlayer.new()
	vfx.name = "Vfx"
	vfx.camera = cam
	vfx.sounds_enabled = false
	add_child(vfx)
	_build_hud()
	_shots = _gallery()
	var args := OS.get_cmdline_user_args()
	var out := _arg(args, "--render", "")
	var only := _arg(args, "--only", "")
	await get_tree().process_frame
	var t0 := Time.get_ticks_usec()
	await vfx.warm_up()
	print("[vfx demo] warm-up took %.0f ms" % (float(Time.get_ticks_usec() - t0) / 1000.0))
	if out.is_empty():
		_loop()
		return
	DirAccess.make_dir_recursive_absolute(out)
	var perf := {}
	if args.has("--perf-only"):
		# First plays straight after warm_up (no gallery before), optionally after warm_for, on High then Low.
		var warm := args.has("--warm")
		if warm:
			perf["warm_for"] = await vfx.warm_for(["sphere_burst:fire", "line:lightning"], {"max_targets": 10})
		vfx.lazy_build = not args.has("--no-lazy")
		for tier: String in ["high", "low"]:
			_set_tier(tier)
			await _settle(0.6)
			perf[tier] = await _measure(tier)
		perf["setup"] = {"warm_for": warm, "lazy_build": vfx.lazy_build}
		var pf := FileAccess.open(out.path_join("perf.json"), FileAccess.WRITE)
		pf.store_string(JSON.stringify(perf, " "))
		pf.close()
		print("[vfx demo] perf: ", JSON.stringify(perf))
		get_tree().quit()
		return
	for tier: String in ["high", "low"]:
		_set_tier(tier)
		await _settle(0.6)
		var dir := out.path_join(tier)
		DirAccess.make_dir_recursive_absolute(dir)
		var files: Array[String] = []
		for s: Dictionary in _shots:
			if (not only.is_empty() and String(s["group"]) != only) or (only.is_empty() and String(s["group"]) == "debug"):
				continue
			files.append(await _shoot(s, dir, tier))
		_contact_sheets(dir, files, tier)
		perf[tier] = await _measure(tier)
	var f := FileAccess.open(out.path_join("perf.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(perf, " "))
	f.close()
	print("[vfx demo] perf: ", JSON.stringify(perf))
	get_tree().quit()


static func _arg(args: PackedStringArray, k: String, fallback: String) -> String:
	for i in args.size():
		if args[i] == k and i + 1 < args.size():
			return args[i + 1]
		if args[i].begins_with(k + "="):
			return args[i].substr(k.length() + 1)
	return fallback


func _unhandled_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k != null and k.pressed and k.keycode == KEY_SPACE:
		_skip = true


# ------------------------------------------------------------------------------------------------ the board

static func cell(cx: float, cz: float) -> Vector3:
	return Vector3((cx + 0.5) * CELL, 0.0, (cz + 0.5) * CELL)


func _build_world() -> void:
	world_env = WorldEnvironment.new()
	world_env.set_meta("gfx_ignore", true)
	env = Environment.new()
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.07, 0.08, 0.16)
	sky_mat.sky_horizon_color = Color(0.16, 0.15, 0.22)
	sky_mat.ground_bottom_color = Color(0.04, 0.035, 0.06)
	sky_mat.ground_horizon_color = Color(0.12, 0.1, 0.14)
	sky.sky_material = sky_mat
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.55
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.1
	env.tonemap_white = 8.0
	env.glow_enabled = true
	env.glow_normalized = false
	env.glow_intensity = 0.75
	env.glow_strength = 1.0
	env.glow_bloom = 0.0
	env.glow_hdr_threshold = 1.0
	env.glow_hdr_scale = 1.0
	env.glow_hdr_luminance_cap = 6.0
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	env.set_glow_level(0, 0.0)
	env.set_glow_level(1, 1.0)
	env.set_glow_level(2, 1.0)
	env.set_glow_level(3, 0.7)
	env.set_glow_level(4, 0.5)
	env.ssao_enabled = true
	env.ssao_radius = 1.0
	env.ssao_intensity = 2.2
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.06
	env.adjustment_saturation = 1.06
	env.fog_enabled = true
	env.fog_light_color = Color(0.16, 0.16, 0.24)
	env.fog_density = 0.004
	env.volumetric_fog_density = 0.012
	env.volumetric_fog_albedo = Color(0.8, 0.82, 0.95)
	env.volumetric_fog_anisotropy = 0.6
	env.volumetric_fog_length = 60.0
	world_env.environment = env
	add_child(world_env)
	key = DirectionalLight3D.new()
	key.light_color = Color(1.0, 0.86, 0.68)
	key.light_energy = 0.9
	key.shadow_enabled = true
	key.rotation_degrees = Vector3(-52, -35, 0)
	key.directional_shadow_max_distance = 60.0
	add_child(key)
	var rim := DirectionalLight3D.new()
	rim.light_color = Color(0.58, 0.68, 1.0)
	rim.light_energy = 0.35
	rim.rotation_degrees = Vector3(-25, 150, 0)
	add_child(rim)
	# The board: flagstones with the 5 ft grid, on a wooden frame and table.
	var board := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(COLS * CELL, ROWS * CELL)
	board.mesh = plane
	var bm := ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = BOARD_SHADER
	bm.shader = sh
	bm.set_shader_parameter("cell_m", CELL)
	board.material_override = bm
	board.position = Vector3(COLS * CELL * 0.5, 0.0, ROWS * CELL * 0.5)
	add_child(board)
	var wood := StandardMaterial3D.new()
	wood.albedo_color = Color(0.32, 0.2, 0.12)
	wood.roughness = 0.7
	var frame := MeshInstance3D.new()
	var fb := BoxMesh.new()
	fb.size = Vector3(COLS * CELL + 1.2, 0.3, ROWS * CELL + 1.2)
	frame.mesh = fb
	frame.material_override = wood
	frame.position = Vector3(COLS * CELL * 0.5, -0.16, ROWS * CELL * 0.5)
	add_child(frame)
	var stone := StandardMaterial3D.new()
	stone.albedo_color = Color(0.46, 0.44, 0.42)
	stone.roughness = 0.9
	# A back wall and pillars so effect light has something to fall on.
	var wall := MeshInstance3D.new()
	var wb := BoxMesh.new()
	wb.size = Vector3(COLS * CELL, 2.4, 0.5)
	wall.mesh = wb
	wall.material_override = stone
	wall.position = Vector3(COLS * CELL * 0.5, 1.2, -0.25)
	add_child(wall)
	for p: Vector2 in [Vector2(1, 1), Vector2(14, 1), Vector2(1, 10), Vector2(14, 10), Vector2(7.5, 2)]:
		var pil := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.34
		cm.bottom_radius = 0.4
		cm.height = 3.2
		pil.mesh = cm
		pil.material_override = stone
		pil.position = cell(p.x, p.y) + Vector3(0, 1.6, 0)
		add_child(pil)
	for p: Vector2 in [Vector2(5, 2), Vector2(12, 9), Vector2(2, 8)]:
		var crate := MeshInstance3D.new()
		var cb := BoxMesh.new()
		cb.size = Vector3(0.8, 0.8, 0.8)
		crate.mesh = cb
		crate.material_override = wood
		crate.position = cell(p.x, p.y) + Vector3(0, 0.4, 0)
		crate.rotation.y = 0.4
		add_child(crate)
	# Minis.
	var heroes := {"wizard": [Vector2(3, 6), Color(0.25, 0.35, 0.8)], "fighter": [Vector2(9, 6), Color(0.7, 0.7, 0.75)],
		"cleric": [Vector2(4, 8), Color(0.85, 0.8, 0.55)], "archer": [Vector2(2, 4), Color(0.3, 0.55, 0.3)]}
	var monsters := {"orc": [Vector2(10, 6), Color(0.55, 0.25, 0.2)], "goblin_a": [Vector2(11, 5), Color(0.4, 0.5, 0.2)],
		"goblin_b": [Vector2(11, 7), Color(0.4, 0.5, 0.2)], "ogre": [Vector2(12, 6), Color(0.5, 0.35, 0.3)],
		"wolf": [Vector2(10, 8), Color(0.35, 0.33, 0.32)], "cultist": [Vector2(12, 4), Color(0.35, 0.15, 0.35)]}
	for id: String in heroes:
		_mini(id, heroes[id][0], heroes[id][1], 1.75)
	for id: String in monsters:
		_mini(id, monsters[id][0], monsters[id][1], 2.3 if id == "ogre" else (1.0 if id == "wolf" else 1.6))
	cam = Camera3D.new()
	cam.fov = 50.0
	cam.set_meta("gfx_ignore", true)
	var attrs := CameraAttributesPractical.new()
	attrs.set_meta("gfx_ignore", true)
	cam.attributes = attrs
	add_child(cam)
	cam.current = true


func _mini(id: String, at: Vector2, colour: Color, height: float) -> void:
	var root := Node3D.new()
	root.name = id
	root.position = cell(at.x, at.y)
	add_child(root)
	var base := MeshInstance3D.new()
	var bc := CylinderMesh.new()
	bc.top_radius = 0.6
	bc.bottom_radius = 0.64
	bc.height = 0.08
	base.mesh = bc
	var bm := StandardMaterial3D.new()
	bm.albedo_color = Color(0.12, 0.1, 0.09)
	base.material_override = bm
	base.position.y = 0.04
	root.add_child(base)
	var body := MeshInstance3D.new()
	var cap := CapsuleMesh.new()
	cap.radius = 0.26 * height / 1.7
	cap.height = height * 0.74
	body.mesh = cap
	var mat := StandardMaterial3D.new()
	mat.albedo_color = colour
	mat.roughness = 0.55
	body.material_override = mat
	body.position.y = 0.08 + height * 0.37
	root.add_child(body)
	var head := MeshInstance3D.new()
	var hs := SphereMesh.new()
	hs.radius = 0.15 * height / 1.7
	hs.height = hs.radius * 2.0
	head.mesh = hs
	var skin := StandardMaterial3D.new()
	skin.albedo_color = colour.lerp(Color(0.85, 0.7, 0.6), 0.6)
	head.material_override = skin
	head.position.y = 0.08 + height * 0.74 + hs.radius * 0.8
	root.add_child(head)
	tokens[id] = root


func _build_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	caption = Label.new()
	caption.position = Vector2(14, SIZE.y - 34)
	caption.add_theme_font_size_override("font_size", 16)
	caption.add_theme_color_override("font_color", Color(1, 0.97, 0.9))
	caption.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	caption.add_theme_constant_override("outline_size", 5)
	layer.add_child(caption)


func _set_tier(tier: String) -> void:
	vfx.tier_override = tier
	var high := tier != "low"
	env.volumetric_fog_enabled = high
	env.ssao_enabled = high
	env.ssil_enabled = tier == "high" or tier == "ultra"
	env.glow_intensity = 0.75 if high else 0.6
	key.shadow_enabled = true


# ------------------------------------------------------------------------------------------------ the gallery

func _p(id: String) -> Vector3:
	return (tokens[id] as Node3D).global_position


func _n(id: String) -> Node3D:
	return tokens[id]


## One shot: what to play and how to frame it. "frame": [target, distance, yaw deg, pitch deg].
func _gallery() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var ring_targets: Array = [_n("orc"), _n("goblin_a"), _n("goblin_b"), _n("ogre"), _n("wolf"), _n("cultist"), _n("fighter"),
		cell(11, 6), cell(10, 4), cell(12, 8)]
	var area_frame := [cell(11, 6), 17.0, 20.0, -42.0]
	var close := [_p("orc") + Vector3(-0.4, 0.9, 0), 5.0, -55.0, -20.0]
	var mid := [(_p("wizard") + _p("orc")) * 0.5, 13.0, 10.0, -38.0]
	# Days 2-3 first: the party's attacks and spells and what the foes do, played by name (VfxPlayer.play_action).
	var hero_close := [_p("fighter") + Vector3(0.4, 0.9, 0), 5.0, 120.0, -20.0]
	var d23: Array = [
		["ghoul_claws_necrotic", "Claws", "orc", "fighter", {"damage_type": "necrotic"}, hero_close],
		["ghoul_claws_slashing", "Claws", "orc", "fighter", {"damage_type": "slashing"}, hero_close],
		["paralyzed", "Hold Person", "wizard", "fighter", {}, hero_close],
		["wolf_bite", "Bite", "wolf", "cleric", {"damage_type": "piercing"}, [_p("cleric") + Vector3(0.5, 0.8, 0.3), 5.0, 130.0, -20.0]],
		["crossbow_bolt", "Light Crossbow", "archer", "goblin_a", {}, [_p("goblin_a") + Vector3(-0.4, 1.0, 0), 5.0, -60.0, -18.0]],
		["fire_bolt", "Fire Bolt", "wizard", "orc", {}, close],
		["burning_hands", "Burning Hands", "fighter", "orc", {"targets": [_n("orc"), _n("goblin_a"), _n("goblin_b")]}, [cell(10, 6), 9.0, 60.0, -34.0]],
		["magic_missile", "Magic Missile", "wizard", "orc", {}, mid],
		["divine_smite", "Divine Smite", "fighter", "orc", {"damage_type": "radiant"}, close],
		["cure_wounds", "Cure Wounds", "cleric", "fighter", {}, hero_close],
		["sneak_attack_shortbow", "Shortbow", "archer", "goblin_a", {"crit": true}, [_p("goblin_a") + Vector3(-0.4, 1.0, 0), 5.0, -60.0, -18.0]],
	]
	for row: Array in d23:
		var prm: Dictionary = (row[4] as Dictionary).duplicate()
		prm["target_node"] = _n(String(row[3]))
		out.append({"group": "day23", "name": "d23_" + String(row[0]), "action": row[1], "from": _p(String(row[2])), "to": _p(String(row[3])),
			"params": prm, "frame": row[5], "label": "%s (%s)" % [String(row[1]), String(row[0]).replace("_", " ")]})
	out.append({"group": "day23", "name": "d23_knocked_prone", "kind": "condition_apply", "type": "prone", "from": _p("cleric"), "to": Vector3.INF,
		"params": {"target_node": _n("cleric")}, "frame": [_p("cleric") + Vector3(0, 0.8, 0), 5.0, 130.0, -20.0], "label": "condition_apply x prone (wolf knock-down)"})
	# Floating combat text at table distance (owner: combat "fully fleshed out ... clean and styled").
	var table_far := [cell(8.5, 6), 16.0, 20.0, -50.0]
	out.append({"group": "numbers", "name": "numbers_attacks", "action": "Greataxe", "from": _p("fighter"), "to": _p("orc"),
		"params": {"target_node": _n("orc")}, "numbers": [["damage", "orc", 9, "slashing", {}], ["crit", "goblin_a", 23, "piercing", {}],
		["miss", "goblin_b"], ["damage", "ogre", 7, "bludgeoning", {}], ["damage", "wolf", 4, "piercing", {}]],
		"frame": table_far, "label": "combat text: hit, crit, miss (table distance)", "wait": 0.3})
	out.append({"group": "numbers", "name": "numbers_fireball", "kind": "sphere_burst", "type": "fire", "from": _p("wizard"), "to": cell(11, 6),
		"params": {"radius_ft": 20, "targets": ring_targets}, "numbers": [["damage", "orc", 28, "fire", {}], ["damage", "goblin_a", 14, "fire", {"resisted": true}],
		["damage", "goblin_b", 28, "fire", {}], ["damage", "ogre", 56, "fire", {"vulnerable": true}], ["damage", "wolf", 0, "fire", {"immune": true}],
		["saved", "cultist"], ["damage", "fighter", 14, "fire", {"absorbed": 5}]], "frame": area_frame, "label": "combat text: Fireball save (resisted, vulnerable, immune, temp HP, saved)", "wait": 0.55})
	out.append({"group": "numbers", "name": "numbers_mixed", "numbers": [["heal", "fighter", 11], ["condition", "cleric", "paralyzed"],
		["damage", "orc", 6, "slashing", {}], ["damage", "orc", 3, "fire", {}], ["damage", "orc", 8, "radiant", {}], ["damage", "ogre", 12, "thunder", {}],
		["damage", "cultist", 9, "psychic", {}], ["damage", "goblin_a", 5, "acid", {}], ["damage", "goblin_b", 6, "poison", {}], ["damage", "wolf", 7, "necrotic", {}],
		["damage", "wizard", 4, "cold", {}], ["damage", "archer", 8, "lightning", {}], ["damage", "cleric", 3, "force", {}]],
		"from": Vector3.ZERO, "to": Vector3.INF, "params": {}, "frame": table_far, "label": "combat text: heal, condition, stacked hits, every damage type", "wait": 0.4})
	out.append({"group": "numbers", "name": "numbers_crit_close", "action": "Flame Tongue", "from": _p("fighter"), "to": _p("orc"), "params": {"target_node": _n("orc"), "crit": true},
		"numbers": [["crit", "orc", 0, "", {"parts": [{"amount": 18, "type": "slashing", "tag": ""}, {"amount": 7, "type": "fire", "tag": "RESISTED"}]}]],
		"frame": [_p("orc") + Vector3(0, 1.2, 0), 7.0, -40.0, -30.0], "label": "combat text: a crit with two damage types, close", "wait": 0.22})
	# Heat shimmer over lights (VfxHeatShimmer): candle, lantern, torch, brazier, campfire, bonfire in front of the wall.
	out.append({"group": "heat", "name": "heat_shimmer_row", "shimmers": [[cell(4, 1.2) + Vector3(0, 0.3, 0), "candle"], [cell(6, 1.2) + Vector3(0, 0.6, 0), "lantern"],
		[cell(8, 1.2) + Vector3(0, 1.2, 0), "torch"], [cell(10, 1.2) + Vector3(0, 0.6, 0), "brazier"], [cell(12, 1.6) + Vector3(0, 0.4, 0), "campfire"]],
		"from": Vector3.ZERO, "to": Vector3.INF, "params": {}, "frame": [cell(8, 1.5) + Vector3(0, 1.2, 0), 10.0, 0.0, -12.0], "label": "VfxHeatShimmer: candle, lantern, torch, brazier, campfire", "wait": 0.6})
	out.append({"group": "heat", "name": "heat_shimmer_table", "shimmers": [[cell(8, 1.2) + Vector3(0, 1.2, 0), "torch"], [cell(12, 1.6) + Vector3(0, 0.4, 0), "campfire"]],
		"from": Vector3.ZERO, "to": Vector3.INF, "params": {}, "frame": [cell(9, 4), 14.0, 10.0, -40.0], "label": "VfxHeatShimmer at table distance", "wait": 0.6})
	# Weather (phase1's sky system): VfxPlayer.start_weather over the board, seen at table distance.
	var wx_frame := [cell(8, 6), 17.0, 20.0, -42.0]
	var wx: Array = [
		["rain_light", {"kind": "rain", "intensity": 0.3, "wind": 0.1}, "light rain"],
		["rain_heavy", {"kind": "rain", "intensity": 0.95, "wind": 0.7}, "heavy rain, windy (ripples and spray where it lands)"],
		["storm", {"kind": "storm", "intensity": 0.9, "wind": 0.8, "lightning": false}, "storm (the strike is its own shot)"],
		["snow", {"kind": "snow", "intensity": 0.7, "wind": 0.3}, "snow"],
		["blizzard", {"kind": "blizzard", "intensity": 0.9, "wind": 1.0}, "blizzard"],
		["fog", {"kind": "fog", "intensity": 0.8, "wind": 0.2}, "fog banks"],
		["leaves", {"kind": "leaves", "intensity": 0.8, "wind": 0.7}, "wind-blown leaves"],
		["grass", {"kind": "grass", "intensity": 0.9, "wind": 0.9}, "wind-blown grass and seeds"],
		["fireflies", {"kind": "fireflies", "intensity": 0.9, "wind": 0.1}, "night fireflies"],
		["dust", {"kind": "dust", "intensity": 0.9, "beams": [{"at": cell(6, 5), "radius": 1.3, "height": 3.2}, {"at": cell(10, 7), "radius": 1.0, "height": 3.2}]}, "dust motes in two sunbeams"],
		["drips", {"kind": "drips", "intensity": 1.0, "height": 3.5}, "cave drips with ripples"],
		["ash", {"kind": "ash", "intensity": 0.8, "wind": 0.3}, "falling ash"],
		["embers", {"kind": "embers", "intensity": 0.8, "wind": 0.3}, "rising embers"],
		["blood_rain", {"kind": "blood_rain", "intensity": 0.7, "wind": 0.3}, "blood rain"],
		["spores", {"kind": "spores", "intensity": 0.8}, "spores"],
	]
	for row: Array in wx:
		out.append({"group": "weather", "name": "weather_" + String(row[0]), "weather": row[1], "from": Vector3.ZERO, "to": Vector3.INF, "params": {},
			"frame": wx_frame, "label": "start_weather: " + String(row[2]), "wait": 1.6})
	out.append({"group": "weather", "name": "weather_lightning_strike", "weather": {"kind": "storm", "intensity": 0.8, "wind": 0.6, "lightning": false},
		"strike": cell(10, 5), "from": Vector3.ZERO, "to": Vector3.INF, "params": {}, "frame": wx_frame, "label": "lightning_strike with its ground flash", "wait": 0.09})
	out.append({"group": "weather", "name": "weather_drips_close", "weather": {"kind": "drips", "intensity": 1.0, "height": 3.5}, "from": Vector3.ZERO, "to": Vector3.INF,
		"params": {}, "frame": [cell(8, 6) + Vector3(0, 1.0, 0), 9.0, 20.0, -20.0], "label": "cave drips, close", "wait": 2.0})
	# Roll outcomes over the roller (Phase 12, DiceRollCards.roll_shown -> play_roll_outcome).
	var roll_close := [_p("fighter") + Vector3(0, 0.9, 0), 6.0, 20.0, -22.0]
	out.append({"group": "rolls", "name": "roll_nat20", "rolls": [["nat20", "fighter", {"roll_type": "combat", "label": "Attack", "total": 27}]],
		"from": Vector3.ZERO, "to": Vector3.INF, "params": {}, "frame": roll_close, "label": "play_roll_outcome: natural 20 (attack)", "wait": 0.45})
	out.append({"group": "rolls", "name": "roll_nat1", "rolls": [["nat1", "fighter", {"roll_type": "combat", "label": "Attack", "total": 6}]],
		"from": Vector3.ZERO, "to": Vector3.INF, "params": {}, "frame": roll_close, "label": "play_roll_outcome: natural 1 (attack)", "wait": 0.45})
	out.append({"group": "rolls", "name": "roll_success", "rolls": [["success", "fighter", {"roll_type": "dm_asked", "label": "Athletics", "total": 17}]],
		"from": Vector3.ZERO, "to": Vector3.INF, "params": {}, "frame": roll_close, "label": "play_roll_outcome: success (DM-asked check)", "wait": 0.45})
	out.append({"group": "rolls", "name": "roll_fail", "rolls": [["fail", "fighter", {"roll_type": "other", "label": "Stealth", "total": 8}]],
		"from": Vector3.ZERO, "to": Vector3.INF, "params": {}, "frame": roll_close, "label": "play_roll_outcome: fail (a player's own check)", "wait": 0.45})
	out.append({"group": "rolls", "name": "roll_table", "rolls": [["nat20", "fighter", {"roll_type": "combat", "label": "Attack", "total": 25}],
		["nat1", "orc", {"roll_type": "combat", "label": "Attack", "total": 3}], ["success", "cleric", {"roll_type": "dm_asked", "label": "WIS save", "total": 15}],
		["fail", "wizard", {"roll_type": "dm_asked", "label": "DEX save", "total": 7}], ["neutral", "archer", {"label": "Perception", "total": 12}]],
		"from": Vector3.ZERO, "to": Vector3.INF, "params": {}, "frame": table_far, "label": "roll outcomes at table distance (nat 20, nat 1, success, fail, hidden DC)", "wait": 0.5})
	# Table fires (D2-SYS-43): a torch-sized fire, a burning crate, a burning square, a 15 ft blaze, burn marks.
	out.append({"group": "fire", "name": "fire_sizes", "fires": [[cell(5, 2) + Vector3(0, 0.8, 0), 1.0], [cell(12, 9) + Vector3(0, 0.8, 0), 2.5],
		[cell(7, 8), 5.0], [cell(11, 3), 15.0]], "marks": [[cell(4, 9), 5.0]], "from": Vector3.ZERO, "to": Vector3.INF, "params": {},
		"frame": [cell(8.5, 6), 17.0, 15.0, -38.0], "label": "fire_at: 1 ft, 2.5 ft (crate), 5 ft, 15 ft + a burnt-out mark", "wait": 1.2})
	out.append({"group": "fire", "name": "fire_close", "fires": [[cell(12, 9) + Vector3(0, 0.8, 0), 2.5]], "from": Vector3.ZERO, "to": Vector3.INF,
		"params": {}, "frame": [cell(12, 9) + Vector3(0, 1.2, 0), 5.0, 30.0, -15.0], "label": "fire_at: a burning crate (2.5 ft)", "wait": 1.2})
	out.append({"group": "fire", "name": "fire_keg_burst", "fires": [[cell(9, 3), 5.0]], "bursts": [cell(11, 3)], "from": Vector3.ZERO, "to": Vector3.INF,
		"params": {}, "frame": [cell(10, 4), 13.0, 15.0, -32.0], "label": "fire_burst: a powder keg goes up next to a fire", "wait": 0.35})
	# Explosions (the owner's request): fireball, alchemist's fire, powder keg.
	out.append({"group": "explosions", "name": "explosion_fireball", "kind": "sphere_burst", "type": "fire", "from": _p("wizard"), "to": cell(11, 6), "params": {"radius_ft": 20, "targets": ring_targets}, "frame": area_frame, "label": "Fireball (sphere_burst x fire, 20 ft, 10 targets)"})
	out.append({"group": "explosions", "name": "explosion_alchemists_fire", "item": "alchemists_fire", "from": _p("archer"), "to": _p("goblin_a"), "params": {}, "frame": [_p("goblin_a"), 7.5, 25.0, -28.0], "label": "Alchemist's fire (item)"})
	out.append({"group": "explosions", "name": "explosion_powder_keg", "item": "powder_keg", "from": cell(11, 3), "to": Vector3.INF, "params": {}, "frame": [cell(11, 4), 14.0, 15.0, -36.0], "label": "Powder keg (item, 15 ft)"})
	for t: String in ["slashing", "piercing", "bludgeoning", "fire", "radiant"]:
		out.append({"group": "melee", "name": "melee_hit_%s" % t, "kind": "melee_hit", "type": t, "from": _p("fighter"), "to": _p("orc"), "params": {"target_node": _n("orc"), "weapon": "slashing" if t in ["fire", "radiant"] else ""}, "frame": close, "label": "melee_hit x %s" % t})
	out.append({"group": "melee", "name": "crit_flash_slashing", "kind": "melee_hit", "type": "slashing", "from": _p("fighter"), "to": _p("orc"), "params": {"target_node": _n("orc"), "crit": true}, "frame": close, "label": "melee_hit x slashing, critical"})
	out.append({"group": "melee", "name": "miss_whiff_slashing", "kind": "miss_whiff", "type": "slashing", "from": _p("fighter"), "to": _p("orc"), "params": {"target_node": _n("orc")}, "frame": close, "label": "miss_whiff"})
	for t: String in ["piercing", "bludgeoning"]:
		out.append({"group": "ranged", "name": "projectile_%s" % t, "kind": "projectile", "type": t, "from": _p("archer"), "to": _p("goblin_a"), "params": {"target_node": _n("goblin_a")}, "frame": [(_p("archer") + _p("goblin_a")) * 0.5, 12.0, 0.0, -40.0], "label": "projectile x %s" % t, "at": "travel"})
	out.append({"group": "ranged", "name": "projectile_piercing_impact", "kind": "projectile", "type": "piercing", "from": _p("archer"), "to": _p("goblin_a"), "params": {"target_node": _n("goblin_a")}, "frame": [_p("goblin_a") + Vector3(0, 1, 0), 5.0, 30.0, -20.0], "label": "projectile impact"})
	for t: String in ["fire", "force", "necrotic", "radiant", "acid", "cold"]:
		var p := {"target_node": _n("orc")}
		if t == "force":
			p["count"] = 3
		out.append({"group": "bolts", "name": "spell_bolt_%s_travel" % t, "kind": "spell_bolt", "type": t, "from": _p("wizard"), "to": _p("orc"), "params": p, "frame": mid, "label": "spell_bolt x %s (in flight)" % t, "at": "travel"})
		out.append({"group": "bolts", "name": "spell_bolt_%s" % t, "kind": "spell_bolt", "type": t, "from": _p("wizard"), "to": _p("orc"), "params": p, "frame": close, "label": "spell_bolt x %s" % t})
	for t: String in ["force", "cold", "fire", "poison", "radiant"]:
		out.append({"group": "beams", "name": "beam_%s" % t, "kind": "beam", "type": t, "from": _p("wizard"), "to": _p("orc"), "params": {"target_node": _n("orc")}, "frame": mid, "label": "beam x %s" % t})
	for t: String in ["fire", "cold", "thunder", "poison", "lightning", "acid"]:
		out.append({"group": "cones", "name": "cone_%s" % t, "kind": "cone", "type": t, "from": _p("fighter"), "to": _p("ogre"), "params": {"length_ft": 15}, "frame": [cell(10.5, 6), 10.0, 70.0, -36.0], "label": "cone x %s (15 ft)" % t})
	for t: String in ["fire", "acid", "bludgeoning", "cold", "force", "lightning", "necrotic", "piercing", "poison", "psychic", "radiant", "slashing", "thunder"]:
		var p := {"radius_ft": 20, "targets": ring_targets} if t == "fire" else {"radius_ft": 15, "targets": [_n("orc"), _n("goblin_a"), _n("goblin_b")]}
		out.append({"group": "bursts", "name": "sphere_burst_%s" % t, "kind": "sphere_burst", "type": t, "from": _p("wizard"), "to": cell(11, 6), "params": p, "frame": area_frame, "label": "sphere_burst x %s (%d ft)" % [t, int(p["radius_ft"])]})
	for t: String in ["radiant", "fire", "necrotic", "cold"]:
		out.append({"group": "columns", "name": "cylinder_%s" % t, "kind": "cylinder", "type": t, "from": _p("cleric"), "to": cell(11, 6), "params": {"radius_ft": 10, "height_ft": 40}, "frame": [cell(11, 6) + Vector3(0, 1.5, 0), 14.0, 20.0, -24.0], "label": "cylinder x %s (10 ft radius)" % t})
	for t: String in ["thunder", "force"]:
		out.append({"group": "columns", "name": "cube_%s" % t, "kind": "cube", "type": t, "from": _p("fighter"), "to": Vector3.INF, "params": {"length_ft": 15}, "frame": [_p("fighter"), 11.0, 30.0, -36.0], "label": "cube x %s (15 ft)" % t})
	for t: String in ["lightning", "fire", "acid", "cold"]:
		out.append({"group": "lines", "name": "line_%s" % t, "kind": "line", "type": t, "from": _p("wizard"), "to": _p("ogre"), "params": {"length_ft": 45, "width_ft": 5}, "frame": [cell(8, 6), 17.0, 5.0, -40.0], "label": "line x %s (45 x 5 ft)" % t})
	for t: String in ["radiant", "necrotic", "psychic", "force", "fire"]:
		out.append({"group": "buffs", "name": "aura_%s" % t, "kind": "aura", "type": t, "from": _p("cleric"), "to": Vector3.INF, "params": {"target_node": _n("cleric")}, "frame": [_p("cleric") + Vector3(0, 0.9, 0), 5.5, 20.0, -20.0], "label": "aura x %s" % t})
	out.append({"group": "buffs", "name": "heal", "kind": "heal", "type": "", "from": _p("fighter"), "to": Vector3.INF, "params": {"target_node": _n("fighter")}, "frame": [_p("fighter") + Vector3(0, 0.9, 0), 5.5, 20.0, -20.0], "label": "heal"})
	out.append({"group": "buffs", "name": "heal_gold", "kind": "heal", "type": "", "from": _p("fighter"), "to": Vector3.INF, "params": {"target_node": _n("fighter"), "colour_override": "#ffc040"}, "frame": [_p("fighter") + Vector3(0, 0.9, 0), 5.5, 20.0, -20.0], "label": "heal, colour override #ffc040"})
	for t: String in ["force", "radiant", "fire", "cold"]:
		out.append({"group": "buffs", "name": "shield_%s" % t, "kind": "shield", "type": t, "from": _p("wizard"), "to": Vector3.INF, "params": {"target_node": _n("wizard")}, "frame": [_p("wizard") + Vector3(0, 0.9, 0), 5.5, 25.0, -20.0], "label": "shield x %s" % t})
	for t: String in ["arcane", "necrotic", "radiant"]:
		out.append({"group": "magic", "name": "summon_%s" % t, "kind": "summon", "type": t, "from": _p("wolf"), "to": Vector3.INF, "params": {"target_node": _n("wolf")}, "frame": [_p("wolf") + Vector3(0, 0.8, 0), 6.5, 20.0, -22.0], "label": "summon x %s" % t})
	for t: String in ["arcane", "psychic"]:
		out.append({"group": "magic", "name": "teleport_%s" % t, "kind": "teleport", "type": t, "from": cell(5, 7), "to": _p("wizard"), "params": {"target_node": _n("wizard")}, "frame": [cell(4, 6.5) + Vector3(0, 0.8, 0), 7.0, 0.0, -24.0], "label": "teleport x %s" % t})
	for t: String in ["poison", "psychic", "necrotic", "cold", "paralyzed"]:
		out.append({"group": "magic", "name": "condition_%s" % t, "kind": "condition_apply", "type": t, "from": _p("goblin_a"), "to": Vector3.INF, "params": {"target_node": _n("goblin_a")}, "frame": [_p("goblin_a") + Vector3(0, 0.9, 0), 5.0, 25.0, -18.0], "label": "condition_apply x %s" % t})
	for t: String in ["fire", "necrotic", "radiant", "acid"]:
		out.append({"group": "deaths", "name": "death_dissolve_%s" % t, "kind": "death_dissolve", "type": t, "from": _p("cultist"), "to": Vector3.INF, "params": {"target_node": _n("cultist")}, "frame": [_p("cultist") + Vector3(0, 0.9, 0), 5.0, 25.0, -18.0], "label": "death_dissolve x %s" % t})
	out.append({"group": "melee", "name": "crit_flash_fire", "kind": "crit_flash", "type": "fire", "from": _p("fighter"), "to": _p("orc"), "params": {"target_node": _n("orc")}, "frame": close, "label": "crit_flash x fire"})
	out.append({"group": "bolts", "name": "homebrew_teal_bolt", "kind": "spell_bolt", "type": "", "from": _p("wizard"), "to": _p("orc"), "params": {"target_node": _n("orc"), "colour_override": "#20d0b0"}, "frame": close, "label": "homebrew: spell_bolt, colour #20d0b0"})
	# Slow-motion checks of a bolt in flight (only with --only debug).
	var slow := {"body": "orb", "speed": 2.5, "arc": 0.0, "trail": "ribbon"}
	for t: String in ["fire", "cold", "necrotic"]:
		out.append({"group": "debug", "name": "debug_slow_bolt_%s" % t, "kind": "spell_bolt", "type": t, "from": _p("wizard"), "to": _p("orc"), "params": {"target_node": _n("orc"), "travel": slow}, "frame": [cell(6.5, 6) + Vector3(0, 1.0, 0), 4.0, -20.0, -15.0], "label": "debug: slow %s bolt" % t, "at": "travel"})
	return out


func _play(s: Dictionary) -> void:
	for n: Array in s.get("numbers", []):
		var tok: Node3D = _n(String(n[1]))
		match String(n[0]):
			"damage", "crit":
				var o: Dictionary = (n[4] as Dictionary).duplicate()
				o["crit"] = String(n[0]) == "crit"
				vfx.numbers.damage(tok, int(n[2]), String(n[3]), o)
			"heal":
				vfx.numbers.heal(tok, int(n[2]))
			"miss":
				vfx.numbers.miss(tok)
			"saved":
				vfx.numbers.saved(tok)
			"condition":
				vfx.numbers.condition(tok, String(n[2]))
	for sh: Array in s.get("shimmers", []):
		var lamp := OmniLight3D.new()
		lamp.light_color = Color(1.0, 0.62, 0.3)
		lamp.omni_range = 6.0
		lamp.light_energy = 1.5
		lamp.position = sh[0]
		add_child(lamp)
		var shim := VfxHeatShimmer.new(StringName(String(sh[1])))
		shim.tier_override = vfx.tier_override
		lamp.add_child(shim)
		var bead := MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = 0.05
		sphere.height = 0.1
		bead.mesh = sphere
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = Color(2.0, 1.2, 0.5)
		bead.material_override = mat
		lamp.add_child(bead)
		_temp.append(lamp)
	if s.has("shimmers"):
		return
	for rl: Array in s.get("rolls", []):
		vfx.play_roll_outcome(StringName(String(rl[0])), _n(String(rl[1])), rl[2])
	if s.has("rolls"):
		return
	if s.has("weather"):
		vfx.start_weather(Rect2(-3.0, -3.0, COLS * CELL + 6.0, ROWS * CELL + 6.0), s["weather"])
		if s.has("strike"):
			vfx.lightning_strike(s["strike"])
		return
	if s.has("numbers") and not s.has("action") and not s.has("kind"):
		return
	if s.has("fires"):
		for f: Array in s["fires"]:
			vfx.fire_at(f[0], float(f[1]))
		for b: Vector3 in s.get("bursts", []):
			vfx.fire_burst(b, &"powder_keg")
		for m: Array in s.get("marks", []):
			vfx.burn_mark(m[0], float(m[1]))
		return
	if s.has("action"):
		vfx.play_action(String(s["action"]), s["from"], s["to"], s["params"])
	elif s.has("item"):
		vfx.play_item(StringName(String(s["item"])), s["from"], s["to"], s["params"])
	else:
		vfx.play(StringName(String(s["kind"])), StringName(String(s["type"])), s["from"], s["to"], s["params"])


func _frame(f: Array) -> void:
	var target: Vector3 = f[0]
	var dist := float(f[1])
	var yaw := deg_to_rad(float(f[2]))
	var pitch := deg_to_rad(float(f[3]))
	var off := Vector3(sin(yaw) * cos(pitch), -sin(pitch), cos(yaw) * cos(pitch)) * dist
	cam.global_position = target + off
	cam.look_at(target, Vector3.UP)


func _settle(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


## Plays a shot and saves it mid-effect. Returns the file path.
func _shoot(s: Dictionary, dir: String, tier: String) -> String:
	for n: Node in _temp:
		if is_instance_valid(n):
			n.queue_free()
	_temp.clear()
	vfx.stop_all_weather(true)
	vfx.stop_all()
	vfx.stop_all_loops()
	vfx.clear_burn_marks()
	vfx.release_all_targets()
	_frame(s["frame"])
	caption.text = "%s  |  %s" % [String(s["label"]), tier.capitalize()]
	await _settle(0.12)
	_play(s)
	var r: Dictionary = vfx.last_recipe
	var wait := vfx.last_impact_s + float(r.get("peak_s", 0.2))
	if String(s.get("at", "")) == "travel":
		wait = maxf(vfx.last_impact_s * 0.55, 0.05)
	if s.has("wait"):
		wait = float(s["wait"])
	await _settle(wait)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := dir.path_join(String(s["name"]) + ".png")
	img.save_png(path)
	print("[vfx demo] %s  %s  (%dx%d, t=%.2fs)" % [tier, s["name"], img.get_width(), img.get_height(), wait])
	return path


func _contact_sheets(dir: String, files: Array[String], tier: String) -> void:
	var per := 12
	var tw := 455
	var th := 256
	var sheet_i := 0
	var i := 0
	while i < files.size():
		var sheet := Image.create(tw * 4, th * 3, false, Image.FORMAT_RGB8)
		sheet.fill(Color(0.05, 0.05, 0.06))
		for j in per:
			if i + j >= files.size():
				break
			var img := Image.load_from_file(files[i + j])
			if img == null:
				continue
			img.convert(Image.FORMAT_RGB8)
			img.resize(tw, th, Image.INTERPOLATE_LANCZOS)
			sheet.blit_rect(img, Rect2i(0, 0, tw, th), Vector2i((j % 4) * tw, int(j / 4.0) * th))
		sheet_i += 1
		sheet.save_png(dir.path_join("sheet_%s_%02d.png" % [tier, sheet_i]))
		i += per


# ------------------------------------------------------------------------------------------------ performance

## A 10-target fireball and three Lightning Bolts at once, every 1.6 s for 6.4 s; frame times with vsync off.
func _measure(tier: String) -> Dictionary:
	vfx.stop_all()
	vfx.release_all_targets()
	caption.text = "perf: 10-target fireball + 3 lightning bolts  |  %s" % tier.capitalize()
	_frame([cell(9, 6), 18.0, 15.0, -42.0])
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var cap := Engine.max_fps
	Engine.max_fps = 0
	await _settle(0.5)
	var idle := await _frames(1.5, false)
	var busy := await _frames(6.4, true)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)
	Engine.max_fps = cap
	vfx.stop_all()
	return {"idle": idle, "fireball_plus_3_bolts": busy}


func _frames(seconds: float, play: bool) -> Dictionary:
	var times: Array[float] = []
	var spikes: Array = []
	var t0 := Time.get_ticks_usec()
	var last := t0
	var next_play := 0.0
	var last_play := -10.0
	var made := vfx.pool.created
	var plays_ms: Array = []
	var ring: Array = [_n("orc"), _n("goblin_a"), _n("goblin_b"), _n("ogre"), _n("wolf"), _n("cultist"), _n("fighter"), cell(11, 6), cell(10, 4), cell(12, 8)]
	while Time.get_ticks_usec() - t0 < int(seconds * 1e6):
		var el := float(Time.get_ticks_usec() - t0) / 1e6
		var play_ms := 0.0
		if play and el >= next_play:
			next_play += 1.6
			var tp := Time.get_ticks_usec()
			vfx.play(&"sphere_burst", &"fire", _p("wizard"), cell(11, 6), {"radius_ft": 20, "targets": ring})
			for k in 3:
				vfx.play(&"line", &"lightning", cell(2, 3 + k * 3), cell(14, 3 + k * 3), {"length_ft": 60, "width_ft": 5})
			play_ms = float(Time.get_ticks_usec() - tp) / 1000.0
			plays_ms.append(snappedf(play_ms, 0.01))
			last_play = el
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		var ms := float(now - last) / 1000.0
		times.append(ms)
		if ms > 10.0:
			spikes.append([snappedf(ms, 0.1), snappedf(el - last_play, 0.01), vfx.pool.created - made, times.size()])
		made = vfx.pool.created
		last = now
	times.sort()
	var n := times.size()
	var total := 0.0
	for x: float in times:
		total += x
	return {"frames": n, "avg_ms": snappedf(total / float(maxi(n, 1)), 0.01), "p50_ms": snappedf(times[int(n * 0.5)], 0.01),
		"p95_ms": snappedf(times[mini(int(n * 0.95), n - 1)], 0.01), "p99_ms": snappedf(times[mini(int(n * 0.99), n - 1)], 0.01),
		"max_ms": snappedf(times[n - 1], 0.01), "spikes_over_10ms": spikes.slice(0, 8), "play_call_ms": plays_ms,
		"worst_spikes": _worst(spikes, 4), "spike_count": spikes.size()}


## The `n` longest frames of a list of [ms, s since the last play, new nodes, frame].
static func _worst(spikes: Array, n: int) -> Array:
	var s := spikes.duplicate()
	s.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) > float(b[0]))
	return s.slice(0, n)


func _loop() -> void:
	var i := 0
	while is_inside_tree():
		var s: Dictionary = _shots[i % _shots.size()]
		vfx.stop_all()
		vfx.stop_all_loops()
		vfx.stop_all_weather(true)
		for n: Node in _temp:
			if is_instance_valid(n):
				n.queue_free()
		_temp.clear()
		vfx.clear_burn_marks()
		vfx.release_all_targets()
		_frame(s["frame"])
		caption.text = String(s["label"]) + "   (Space: next)"
		_play(s)
		_skip = false
		var t := 0.0
		while t < 3.2 and not _skip:
			await get_tree().process_frame
			t += get_process_delta_time()
		i += 1


const BOARD_SHADER := """
shader_type spatial;
uniform float cell_m = 1.524;
varying vec3 wpos;
float h(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vn(vec2 p) { vec2 i = floor(p); vec2 f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(h(i), h(i + vec2(1, 0)), f.x), mix(h(i + vec2(0, 1)), h(i + vec2(1, 1)), f.x), f.y); }
void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec2 p = wpos.xz / (cell_m * 0.5);
	vec2 id = floor(p);
	vec2 f = fract(p);
	float slab = h(id);
	float edge = min(min(f.x, 1.0 - f.x), min(f.y, 1.0 - f.y));
	float grout = 1.0 - smoothstep(0.0, 0.05, edge);
	float n = vn(wpos.xz * 3.0) * 0.5 + vn(wpos.xz * 11.0) * 0.25;
	vec3 stone = mix(vec3(0.33, 0.31, 0.3), vec3(0.45, 0.42, 0.39), slab) * (0.8 + 0.4 * n);
	stone = mix(stone, vec3(0.12, 0.11, 0.1), grout * 0.8);
	vec2 g = fract(wpos.xz / cell_m);
	float gl = 1.0 - smoothstep(0.0, 0.012, min(min(g.x, 1.0 - g.x), min(g.y, 1.0 - g.y)));
	ALBEDO = mix(stone, vec3(0.08, 0.07, 0.06), gl * 0.6);
	ROUGHNESS = 0.85 - n * 0.2;
	NORMAL_MAP = normalize(vec3((vn(wpos.xz * 11.0 + 0.1) - 0.5) * 0.4, (vn(wpos.xz * 11.0 - 0.1) - 0.5) * 0.4, 1.0)) * 0.5 + 0.5;
}
"""
