extends TestCase
## Minis in a fight and at rest (D2-SYS-15, D3-SYS-14): blows from the combat log make the attacker strike
## and the target flinch or fall; the dead stay down; a token's "pose" picks its idle (idle when the clip is
## missing); a model's own clips (the campaign's monsters) are used by name; and "variant" looks.

const Kit := preload("res://tests/unit/test_table_kit.gd")

var holder: Node3D


func before_each() -> void:
	holder = Node3D.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(holder)


func after_each() -> void:
	holder.queue_free()


func _pawn(tok: Dictionary) -> TokenView:
	var tv := TokenView.new()
	holder.add_child(tv)
	var t := {"id": "t1", "name": "Ghoul", "x": 2.5, "y": 2.5, "size": "medium"}
	t.merge(tok, true)
	tv.setup(t, TableGrid.default_grid(), null)
	return tv


func test_a_blow_without_clips_still_reads_and_death_lays_it_down() -> void:
	var tv := _pawn({})
	assert_false(tv.act("hit"), "no clip on a pawn")
	assert_true(tv._flinch > 0.0, "so it flinches")
	assert_false(tv.act("attack", Vector3(10, 0, 3.8)))
	assert_true(tv._lunge > 0.0, "and lunges")
	tv.act("death")
	assert_true(tv.down, "dead")
	assert_almost(tv._lie_target, 1.0, 1e-6, "falls on its back")
	assert_false(tv.act("attack"), "the dead don't fight")
	tv.set_down(false, false)
	assert_false(tv.down, "healed back up")
	assert_almost(tv._lie_target, 0.0)


func test_a_token_reads_down_from_its_record() -> void:
	assert_true(TokenView.looks_down({"conditions": ["unconscious"]}))
	assert_true(TokenView.looks_down({"hp": {"cur": 0, "max": 9}}))
	assert_false(TokenView.looks_down({"hp": {"cur": 3, "max": 9}}))
	assert_false(TokenView.looks_down({"hp": {}}), "no hit points kept: not down")


func test_poses_fall_back_to_idle_and_sleep_lies_down() -> void:
	var sleeper := _pawn({"pose": "sleep"})
	assert_almost(sleeper._lie_target, 1.0, 1e-6, "asleep with no clip: lying down")
	var sitter := _pawn({"pose": "sit_idle"})
	assert_almost(sitter._lie_target, 0.0, 1e-6, "no sitting clip: stands in its idle")
	sleeper.refresh({"id": "t1", "name": "Ghoul", "x": 2.5, "y": 2.5, "pose": ""}, "", true)
	assert_almost(sleeper._lie_target, 0.0, 1e-6, "woken up")
	assert_eq(String(TokenRig.POSE_FALLBACK[String(TokenRig.POSE_FALLBACK["throne"])]), "sit_idle", "a throne pose sits (sit_throne, else sit_idle)")


func test_the_token_record_keeps_pose_variant_and_spotted() -> void:
	var s := Kit.store()
	assert_ok(Kit.blank_map(s))
	assert_ok(Kit.token(s, "guest", [2.5, 2.5], {"pose": "sleep", "variant": "innkeeper", "spotted": true}))
	var t := Kit.tok(s, "guest")
	assert_eq(String(t["pose"]), "sleep")
	assert_eq(String(t["variant"]), "innkeeper")
	assert_true(bool(t["spotted"]))
	assert_ok(Kit.token(s, "guard", [4.5, 2.5], {"variant": {"tint": "8e2b23", "hand": "spear", "junk": 1}}))
	assert_eq(Kit.tok(s, "guard")["variant"], {"tint": "8e2b23", "hand": "spear"}, "only known parts kept")
	assert_ok(Kit.run(s, TokenModule.UPDATE, {"map": "m", "id": "guest", "patch": {"pose": "sit_idle"}}))
	assert_eq(String(Kit.tok(s, "guest")["pose"]), "sit_idle", "the DM changes it live")
	assert_err(Kit.run(s, TokenModule.UPDATE, {"map": "m", "id": "guest", "patch": {"pose": "crouch"}}, "p1", Kit.PLAYER))


func test_a_models_own_clips_are_used_by_name() -> void:
	var tv := TokenView.new()
	holder.add_child(tv)
	var ap := AnimationPlayer.new()
	var lib := AnimationLibrary.new()
	for n: String in ["idle_loop", "walk_loop", "attack", "death"]:
		var a := Animation.new()
		a.length = 0.5
		lib.add_animation(StringName(n), a)
	ap.add_animation_library(&"", lib)
	tv.add_child(ap)
	assert_true(tv._use_own_clips(ap, "res://nowhere/model.glb"))
	tv.player = ap
	tv.animated = true
	assert_eq(tv.clip_for("idle"), &"idle_loop")
	assert_eq(tv.clip_for("run"), &"walk_loop", "a walk stands in for a missing run")
	assert_eq(tv.clip_for("attack"), &"attack")
	assert_eq(tv.clip_for("cast"), &"", "nothing for a clip it doesn't have")
	assert_true(tv.act("attack"), "the attack plays")
	assert_eq(tv._acting, "attack")


func test_variants_resolve_by_name_words_or_fields_and_unknown_is_plain() -> void:
	var a := TokenVariant.spec("innkeeper")
	assert_eq(String(a["hand"]), "mug")
	assert_true(a.has("tint"))
	var b := TokenVariant.spec("red+lantern")
	assert_eq(String(b["hand"]), "lantern")
	assert_eq(b["tint"], TokenVariant.colour("red"))
	assert_true(TokenVariant.spec("no_such_look").is_empty(), "unknown: the plain model")
	assert_true(TokenVariant.spec({"tint": "nonsense"}).is_empty())
	assert_true(TokenVariant.hand_prop("spear").get_child(0).get_child_count() >= 2, "a spear has a shaft and a head")


func test_a_tint_goes_on_the_outfit_and_comes_off_again() -> void:
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	var outfit := StandardMaterial3D.new()
	outfit.resource_name = "Outfit"
	outfit.albedo_color = Color(0.5, 0.5, 0.5)
	box.material = outfit
	mi.mesh = box
	holder.add_child(mi)
	var meshes: Array[GeometryInstance3D] = [mi]
	var undo := TokenVariant.apply({"tint": Color(0.6, 0.1, 0.1)}, meshes, null, 1.0)
	var now := mi.get_active_material(0) as StandardMaterial3D
	assert_ne(now, outfit, "the outfit got its own tinted copy")
	assert_true(now.albedo_color.r > now.albedo_color.b, "reddened")
	TokenVariant.clear(undo)
	assert_eq(mi.get_active_material(0), outfit, "and back to plain")


func test_the_combat_log_drives_the_minis() -> void:
	var s := Kit.store()
	assert_ok(Kit.blank_map(s))
	assert_ok(Kit.token(s, "hero", [2.5, 2.5], {"owner": "p1"}))
	assert_ok(Kit.token(s, "ghoul", [3.5, 2.5]))
	var view := TableView.new()
	holder.add_child(view)
	view.bind(TableLink.local(s, "dm", CommandContext.DM))
	var hero: TokenView = view.tokens["hero"]
	var ghoul: TokenView = view.tokens["ghoul"]
	view.combat_moment({"kind": "attack", "actor": "hero", "target": "ghoul", "fx": {"kind": "miss", "target": "ghoul", "attacker": "hero"}})
	assert_true(hero._lunge > 0.0, "the hero swings")
	assert_true(absf(angle_difference(hero._facing_yaw, atan2(1.0, 0.0))) < 0.01, "facing the ghoul")
	view.combat_moment({"kind": "damage", "target": "ghoul", "fx": {"kind": "hit", "target": "ghoul", "amount": 4}})
	assert_true(ghoul._flinch > 0.0, "the ghoul flinches")
	view.combat_moment({"kind": "attack", "actor": "ghoul", "target": "hero", "secret": true, "fx": {"kind": "hit", "target": "hero"}})
	assert_ok(Kit.run(s, TokenModule.UPDATE, {"map": "m", "id": "ghoul", "patch": {"hp": {"cur": 0, "max": 22}}}))
	view._sync()
	await (Engine.get_main_loop() as SceneTree).create_timer(0.45).timeout
	assert_true(ghoul.down, "at 0 hit points it falls and stays down")
	view.unbind()
