extends TestCase
## A preset group's colour "variant" (or a lone "tint") rides on the spawned token, the same field the scenes'
## tokens carry, so TokenView tints the model; a group without one spawns exactly as before.

var s: StateStore


func before_each() -> void:
	s = StateStore.new(Modules.registry(), Modules.initial_state())
	var r := s.dispatch(Command.create(TableModule.MAP_CREATE, {"id": "m", "name": "Test map", "cols": 20, "rows": 20}, "dm"), CommandContext.new("dm", CommandContext.DM, 1000))
	assert_ok(r)


func after_each() -> void:
	s = null


func _spawn(group: Dictionary) -> Dictionary:
	var cmds := EnemySpawner.spawn_commands(s.state, "m", [group], Vector2(5, 5))
	assert_eq(cmds.size(), 1)
	assert_ok(s.dispatch(cmds[0], CommandContext.new("dm", CommandContext.DM, 1000)))
	var toks: Dictionary = StateStore.read(s.state, "table/maps/m/tokens", {})
	for t: Variant in toks.values():
		if String((t as Dictionary)["name"]) == String(group["name"]):
			return t
	return {}


func test_spawn_a_preset_with_a_variant_carries_it() -> void:
	var tok := _spawn({"monster": "owlbear", "name": "Forest owlbear", "count": 1, "variant": "forest"})
	assert_eq(String(tok.get("variant", "")), "forest", "the preset's variant reaches the token")
	assert_false(TokenVariant.spec(tok["variant"]).is_empty(), "and TokenVariant reads it as a tint")


func test_spawn_a_lone_tint_becomes_the_variant() -> void:
	var tok := _spawn({"monster": "ghoul", "name": "Pale ghoul", "count": 1, "tint": "#d8d2c4"})
	assert_eq(String(tok.get("variant", "")), "#d8d2c4")


func test_spawn_without_a_variant_is_unchanged() -> void:
	var group := {"monster": "ghoul", "name": "Ghoul", "count": 1}
	assert_false(EnemySpawner.token_for(group, "Ghoul", Vector2(5.5, 5.5), false).has("variant"), "no variant field on the command")
	var tok := _spawn(group)
	assert_eq(String(tok.get("variant", "")), "", "the plain model")


## The story's own stat blocks (campaign/homebrew, DM only) load cleanly and the day 7 legends spawn with them.
func test_spawn_the_day_7_legends_use_their_own_blocks() -> void:
	if CampaignFiles.find("homebrew/manifest.json").is_empty():
		return  # a PC without the campaign pack: the presets fall back to their stand-in
	var lib := ContentLibrary.new()
	lib.load_dirs(ContentLibrary.builtin_dirs())
	for e: Dictionary in lib.errors:
		assert_ne(String(e.get("pack", "")), "greenhaven_campaign", "campaign pack error: %s" % e.get("message", ""))
	# The pack's own creatures and hit points, read from the pack (no story names in public code).
	var hp := {}
	var pack := JsonUtil.read_file(CampaignFiles.find("homebrew/monsters.json"))
	if pack.ok and pack.value is Dictionary:
		for m: Variant in (pack.value as Dictionary).get("entries", (pack.value as Dictionary).get("monsters", [])):
			if m is Dictionary and (m as Dictionary).has("id"):
				var raw: Variant = (m as Dictionary).get("hp", (m as Dictionary).get("hit_points", 0))
				var n := int((raw as Dictionary).get("average", (raw as Dictionary).get("max", 0))) if raw is Dictionary else int(raw)
				if n > 100:  # the legends, not the SRD extras
					hp[String((m as Dictionary)["id"])] = n
	assert_true(hp.size() >= 2, "the pack holds its legends")
	for id: String in hp:
		assert_false(lib.get_entry("monster", id).is_empty(), id + " is in the library")
	for id: String in hp:
		var tok := EnemySpawner.token_for({"monster": id, "stand_in": "gladiator"}, id, Vector2(5.5, 5.5), true)
		assert_eq(int((tok["hp"] as Dictionary)["max"]), int(hp[id]), id + "'s own hit points, not the gladiator's")
