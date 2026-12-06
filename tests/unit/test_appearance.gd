extends TestCase
## Character figures (Phase 5.6): the catalog always has the neutral figure, a figure stands on y = 0 at the
## character's height (Brisky 0.914 m), the look goes through shader parameters, and equipped gear goes in
## the hands of a figure that can hold it.


func test_catalog_has_the_neutral_figure_first() -> void:
	var models := AppearanceCatalog.models()
	assert_true(models.size() >= 1)
	assert_eq(String(models[0]["id"]), "neutral")
	assert_eq(String(AppearanceCatalog.model("no_such_model")["id"]), "neutral", "unknown ids fall back")


func test_party_models_come_from_the_roster_when_installed() -> void:
	if not FileAccess.file_exists("res://assets/characters/party_roster.json"):
		return  # assets aren't mirrored by default
	var b := AppearanceCatalog.model("brisky")
	assert_eq(String(b["id"]), "brisky")
	assert_almost(float(b["height_m"]), 0.914, 0.001)


func test_neutral_figure_stands_at_its_height() -> void:
	var fig := CharacterFigure.new()
	fig.setup({"model": "neutral", "height_m": 0.914})
	tree.root.add_child(fig)
	await wait_frames(1)
	assert_true(fig.is_neutral())
	var box := fig.bounds()
	assert_almost(box.size.y, 0.914, 0.01, "Brisky-sized")
	assert_almost(box.position.y, 0.0, 0.01, "feet on the board")
	fig.queue_free()
	await wait_frames(1)


func test_height_falls_back_to_the_model() -> void:
	var m := AppearanceCatalog.model("neutral")
	assert_almost(AppearanceCatalog.height_for({}, m), float(m["height_m"]), 0.001)
	assert_almost(AppearanceCatalog.height_for({}, m, "small"), 0.95, 0.001, "a small neutral figure")
	assert_almost(AppearanceCatalog.height_for({"height_m": 2.0}, m, "small"), 2.0, 0.001, "the player's own height wins")


func test_look_goes_through_shader_parameters() -> void:
	var fig := CharacterFigure.new()
	fig.setup({"model": "neutral", "tint": "#ff0000", "tint_strength": 0.5, "hue_shift": 0.2})
	var mats: Array[ShaderMaterial] = []
	for n: Node in fig.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		var m := mi.get_surface_override_material(0)
		if m is ShaderMaterial:
			mats.append(m as ShaderMaterial)
	assert_true(mats.size() > 0, "the figure wears the tint shader")
	var c: Color = mats[0].get_shader_parameter(&"tint")
	assert_almost(c.r, 1.0, 0.01)
	assert_almost(float(mats[0].get_shader_parameter(&"tint_strength")), 0.5, 0.001)
	fig.set_look(Color.BLUE, 0.25, 0.0)
	assert_almost(float(mats[0].get_shader_parameter(&"tint_strength")), 0.25, 0.001)
	fig.free()


func test_equipped_weapon_and_shield_go_in_the_hands() -> void:
	var fig := CharacterFigure.new()
	fig.setup({"model": "neutral"}, [{"uid": "a", "item": "longsword", "equipped": true}, {"uid": "b", "item": "shield", "equipped": true},
		{"uid": "c", "item": "dagger", "qty": 2}])
	assert_eq(fig.gear.size(), 2, "sword and shield, not the carried daggers")
	var hands: Array[String] = []
	for g: Dictionary in fig.gear:
		hands.append(String(g["hand"]))
	assert_has(hands, "main")
	assert_has(hands, "off")
	fig.free()


func test_portrait_path_is_per_character() -> void:
	assert_eq(AppearanceCatalog.portrait_path("chr_01ABC"), "user://portraits/chr_01ABC.png")
