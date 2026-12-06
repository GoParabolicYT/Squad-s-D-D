extends TestCase
## VfxPlayer (game/vfx/vfx_player.gd): pooling, tiers, comfort settings, grounding, battle events, cleanup.

var vfx: VfxPlayer
var cam: Camera3D


func before_each() -> void:
	vfx = VfxPlayer.new()
	vfx.auto_warm_up = false
	vfx.tier_override = "high"
	vfx.sounds_enabled = false
	vfx.comfort_overrides = {"reduce_motion": false, "reduce_flashes": false}
	vfx.ground_ray_mask = 0
	tree.root.add_child(vfx)
	cam = Camera3D.new()
	cam.set_meta("gfx_ignore", true)
	tree.root.add_child(cam)
	cam.position = Vector3(0, 12, 12)
	vfx.camera = cam


func after_each() -> void:
	if is_instance_valid(vfx):
		vfx.free()
	if is_instance_valid(cam):
		cam.free()


func _run(seconds: float, step: float = 0.05) -> void:
	var t := 0.0
	while t < seconds:
		vfx.advance(step)
		t += step


func _ten_targets() -> Array:
	var out: Array = []
	for i in 10:
		var a := TAU * float(i) / 10.0
		out.append(Vector3(cos(a) * 4.0, 0.0, sin(a) * 4.0))
	return out


func test_an_effect_plays_and_cleans_up() -> void:
	vfx.play(&"sphere_burst", &"fire", Vector3(0, 0, 10), Vector3.ZERO, {"radius_ft": 20})
	assert_eq(vfx.active_effects(), 1)
	assert_true(vfx.active_tracks() + vfx.queued_parts() > 5, "a fireball has many layers")
	_run(8.0)
	assert_eq(vfx.active_effects(), 0)
	assert_eq(vfx.active_tracks(), 0)
	assert_eq(vfx.pool.in_use(), 0, "every node went back to the pool")


func test_pooling_reuses_nodes() -> void:
	vfx.play(&"sphere_burst", &"fire", Vector3(0, 0, 10), Vector3.ZERO, {"radius_ft": 20, "targets": _ten_targets()})
	_run(8.0)
	var made := vfx.pool.created
	var children := vfx.get_child_count()
	assert_true(made > 0)
	for i in 3:
		vfx.play(&"sphere_burst", &"fire", Vector3(0, 0, 10), Vector3.ZERO, {"radius_ft": 20, "targets": _ten_targets()})
		_run(8.0)
	assert_eq(vfx.pool.created, made, "the same fireball again makes no new nodes")
	assert_eq(vfx.get_child_count(), children)


func test_a_ten_target_fireball_is_one_effect_not_ten_scenes() -> void:
	vfx.play(&"sphere_burst", &"fire", Vector3(0, 0, 10), Vector3.ZERO, {"radius_ft": 20, "targets": _ten_targets()})
	assert_eq(vfx.active_effects(), 1)
	assert_true(vfx.pool.created < 90, "pooled pieces, not ten copies of the fireball (made %d)" % vfx.pool.created)


func test_warm_up_fills_the_pool_so_the_first_fireball_makes_nothing() -> void:
	await vfx.warm_up()
	assert_true(vfx.warmed)
	var made := vfx.pool.created
	assert_true(vfx.pool.free_count() > 20)
	vfx.play(&"sphere_burst", &"fire", Vector3(0, 0, 10), Vector3.ZERO, {"radius_ft": 20})
	assert_eq(vfx.pool.created, made, "the first fireball after warm-up builds no nodes")
	assert_true(vfx.assets.sprite_materials().size() >= 10, "every particle material exists before it's needed")


func test_reduced_motion_disables_shake() -> void:
	vfx.comfort_overrides = {"reduce_motion": true}
	cam.h_offset = 0.0
	vfx.play(&"sphere_burst", &"thunder", Vector3(0, 0, 10), Vector3.ZERO, {"radius_ft": 20})
	var biggest := 0.0
	for i in 40:
		vfx.advance(0.03)
		biggest = maxf(biggest, absf(cam.h_offset) + absf(cam.v_offset) + vfx.shake_level())
	assert_eq(biggest, 0.0, "no shake at all with reduced motion")


func test_reduced_motion_from_settings_disables_shake() -> void:
	vfx.comfort_overrides = {}
	var settings := tree.root.get_node_or_null("/root/Settings")
	if settings == null:
		return
	var was: Variant = settings.call("get_value", "access/reduce_motion")
	settings.call("set_value", "access/reduce_motion", true)
	vfx.add_shake(1.0)
	assert_eq(vfx.shake_level(), 0.0)
	settings.call("set_value", "access/reduce_motion", was)


func test_shake_happens_without_reduced_motion_and_settles() -> void:
	vfx.play(&"sphere_burst", &"thunder", Vector3(0, 0, 10), Vector3.ZERO, {"radius_ft": 20})
	var biggest := 0.0
	for i in 30:
		vfx.advance(0.03)
		biggest = maxf(biggest, absf(cam.h_offset) + absf(cam.v_offset))
	assert_true(biggest > 0.0, "the camera shook")
	_run(6.0)
	assert_eq(cam.h_offset, 0.0, "the camera is put back")
	assert_eq(cam.v_offset, 0.0)


func test_low_tier_has_no_lights_and_no_refraction() -> void:
	vfx.tier_override = "low"
	for t: String in ["fire", "lightning", "radiant", "thunder", "necrotic"]:
		vfx.play(&"sphere_burst", StringName(t), Vector3(0, 0, 10), Vector3.ZERO, {"radius_ft": 20})
		vfx.play(&"spell_bolt", StringName(t), Vector3(0, 0, 10), Vector3(2, 0, 0))
	var lights := 0
	var refraction := 0
	for i in 60:
		vfx.advance(0.05)
		lights = maxi(lights, vfx.lights_active())
		for c in vfx.get_children():
			if c is OmniLight3D and (c as OmniLight3D).visible:
				lights = maxi(lights, 1)
			var m := c as MeshInstance3D
			if m != null and m.visible and m.material_override != null and (m.material_override as ShaderMaterial) != null \
					and (m.material_override as ShaderMaterial).shader == VfxAssets.SHADER_DISTORT:
				refraction += 1
	assert_eq(lights, 0, "Low has no effect lights")
	assert_eq(refraction, 0, "Low has no screen refraction")


func test_high_tier_lights_the_scene_and_caps_lights() -> void:
	vfx.play(&"sphere_burst", &"fire", Vector3(0, 0, 10), Vector3.ZERO, {"radius_ft": 20})
	var most := 0
	for i in 20:
		vfx.advance(0.03)
		most = maxi(most, vfx.lights_active())
	assert_true(most >= 1, "a fireball flashes a light")
	for i in 30:
		vfx.play(&"spell_bolt", &"lightning", Vector3(0, 0, 3), Vector3(1, 0, 0))
	for i in 20:
		vfx.advance(0.03)
		assert_true(vfx.lights_active() <= int(vfx.tier_info()["max_lights"]), "never more lights than the tier allows")


func test_every_kind_and_damage_type_plays_cleanly() -> void:
	var target := Node3D.new()
	tree.root.add_child(target)
	var mesh := MeshInstance3D.new()
	var capsule := CapsuleMesh.new()
	mesh.mesh = capsule
	mesh.position = Vector3(0, 0.9, 0)
	target.add_child(mesh)
	for kind: String in vfx.library.kinds():
		for t: String in vfx.library.damage_types():
			vfx.play(StringName(kind), StringName(t), Vector3(0, 0, 6), Vector3(0, 0, 0), {"target_node": target, "crit": kind == "melee_hit"})
		_run(0.6, 0.1)
		vfx.stop_all()
	assert_eq(vfx.pool.in_use(), 0)
	assert_eq(mesh.transparency, 0.0, "dissolves put the target back")
	assert_null(mesh.material_overlay)
	target.free()


func test_death_dissolve_restores_the_token_or_holds_it_hidden() -> void:
	var target := Node3D.new()
	tree.root.add_child(target)
	var mesh := MeshInstance3D.new()
	mesh.mesh = BoxMesh.new()
	mesh.position = Vector3(0, 0.5, 0)
	target.add_child(mesh)
	vfx.play(&"death_dissolve", &"necrotic", Vector3.ZERO, Vector3.INF, {"target_node": target})
	_run(1.6)
	assert_not_null(mesh.material_overlay, "the dissolve band is on")
	assert_true(mesh.transparency > 0.0, "fading away")
	_run(3.0)
	assert_null(mesh.material_overlay)
	assert_eq(mesh.transparency, 0.0)
	vfx.play(&"death_dissolve", &"fire", Vector3.ZERO, Vector3.INF, {"target_node": target, "hold": true})
	_run(4.0)
	assert_eq(mesh.transparency, 1.0, "held hidden for the table to remove")
	vfx.release_all_targets()
	assert_eq(mesh.transparency, 0.0)
	target.free()


func test_ground_layers_sit_on_the_surface() -> void:
	vfx.ground_height = func(_x: float, _z: float) -> float: return 2.0
	vfx.play(&"sphere_burst", &"cold", Vector3(0, 2, 10), Vector3(0, 2, 0), {"radius_ft": 15})
	vfx.play(&"aura", &"radiant", Vector3(3, 2, 0))
	_run(0.85)
	var checked := 0
	for c in vfx.get_children():
		var m := c as MeshInstance3D
		if m == null or not m.visible or m.mesh != vfx.assets.ground:
			continue
		checked += 1
		assert_true(m.global_position.y >= 2.0 and m.global_position.y <= 2.03, "ground layer at y %.3f, surface 2.0" % m.global_position.y)
	assert_true(checked >= 2, "rings and frost sit on the ground (checked %d)" % checked)


func test_battle_hits_pick_melee_or_ranged() -> void:
	var where := {"orc": Vector3(0, 0, 0), "fighter": Vector3(0, 0, 1.4), "archer": Vector3(0, 0, 12)}
	vfx.resolver = func(id: String) -> Variant: return where.get(id)
	vfx.play_from_event({"kind": "hit", "target": "orc", "attacker": "fighter", "damage_type": "slashing", "amount": 7})
	assert_eq(String(vfx.last_recipe["kind"]), "melee_hit")
	vfx.play_from_event({"kind": "hit", "target": "orc", "attacker": "archer", "damage_type": "piercing", "amount": 5})
	assert_eq(String(vfx.last_recipe["kind"]), "projectile")
	vfx.play_from_event({"kind": "crit", "target": "orc", "attacker": "archer", "damage_type": "fire", "amount": 12})
	assert_eq(String(vfx.last_recipe["kind"]), "crit_flash", "a crit adds the crit flash after the bolt")
	vfx.play_from_event({"kind": "miss", "target": "orc", "attacker": "fighter", "damage_type": "slashing"})
	assert_eq(String(vfx.last_recipe["kind"]), "miss_whiff")
	vfx.play_from_event({"kind": "heal", "target": "fighter", "amount": 8})
	assert_eq(String(vfx.last_recipe["kind"]), "heal")
	vfx.play_from_event({"kind": "down", "target": "orc"})
	assert_eq(String(vfx.last_recipe["kind"]), "condition_apply")
	vfx.play_from_event({"kind": "death", "target": "orc", "damage_type": "fire"})
	assert_eq(String(vfx.last_recipe["kind"]), "death_dissolve")


func test_a_save_against_many_targets_is_one_burst() -> void:
	var where := {}
	var ids: Array = []
	for i in 10:
		where["m%d" % i] = Vector3(float(i % 4) * 1.5, 0, float(i / 4) * 1.5)
		ids.append("m%d" % i)
	where["wizard"] = Vector3(0, 0, 15)
	vfx.resolver = func(id: String) -> Variant: return where.get(id)
	vfx.play_from_event({"kind": "save", "targets": ids, "actor": "wizard", "attacker": "wizard", "damage_type": "fire"})
	assert_eq(vfx.active_effects(), 1)
	assert_eq(String(vfx.last_recipe["kind"]), "sphere_burst")


func test_combat_fx_signal_calls_are_gathered_per_frame() -> void:
	var where := {}
	for i in 10:
		where["m%d" % i] = Vector3(float(i), 0, 0)
	vfx.resolver = func(id: String) -> Variant: return where.get(id)
	for i in 10:
		vfx.on_combat_fx(&"save", "m%d" % i, "cold", 9)
	await tree.process_frame
	assert_eq(vfx.active_effects(), 1, "ten per-target signals -> one cone of cold / burst")
	assert_eq(String(vfx.last_recipe["kind"]), "sphere_burst")


func test_events_dedupe_by_id() -> void:
	vfx.play(&"spell_bolt", &"fire", Vector3(0, 0, 5), Vector3.ZERO, {"id": "e1"})
	vfx.play(&"spell_bolt", &"fire", Vector3(0, 0, 5), Vector3.ZERO, {"id": "e1"})
	assert_eq(vfx.active_effects(), 1)


func test_explosive_items_play() -> void:
	vfx.play_item(&"alchemists_fire", Vector3(0, 0, 8), Vector3.ZERO)
	assert_true(float(vfx.last_recipe["explosion"]) > 0.0)
	vfx.play_item(&"powder_keg", Vector3(3, 0, 3))
	assert_true(float(vfx.last_recipe["explosion"]) > 1.0)
	vfx.play_from_event({"kind": "hit", "item": "bomb", "point": [1.0, 0.0, 1.0], "attacker": Vector3(0, 0, 9), "damage_type": "fire"})
	assert_eq(String(vfx.last_recipe["kind"]), "sphere_burst")
	_run(6.0)
	assert_eq(vfx.active_effects(), 0)


func test_free_leaves_no_orphans() -> void:
	var before := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var nodes_before := int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	var v := VfxPlayer.new()
	v.auto_warm_up = false
	v.tier_override = "ultra"
	v.sounds_enabled = false
	v.ground_ray_mask = 0
	tree.root.add_child(v)
	await v.warm_up()
	for kind: String in v.library.kinds():
		v.play(StringName(kind), &"fire", Vector3(0, 0, 6), Vector3.ZERO, {"radius_ft": 15})
	for i in 10:
		v.advance(0.1)
	v.play_item(&"bomb", Vector3(0, 0, 6), Vector3.ZERO)
	v.advance(0.2)
	v.queue_free()
	await tree.process_frame
	await tree.process_frame
	assert_eq(int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)), before, "no orphan nodes")
	assert_eq(int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)), nodes_before, "every pooled node went with the player")
