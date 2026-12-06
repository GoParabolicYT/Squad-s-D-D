extends "res://tests/framework/test_case.gd"
## GraphicsTiers: the High / Medium / Low ladder behind the slow-table "Lower graphics" offer
## (core/settings/data/graphics_tiers.json).


## A player on the High tier (the ladder's top), with `overrides` on top. The defaults are Low now.
func _defaults(overrides: Dictionary = {}) -> Dictionary:
	return SettingsSchema.defaults().merged(GraphicsTiers.values_for("high"), true).merged(overrides, true)


func test_the_defaults_are_low_with_fsr_balanced() -> void:
	var d := SettingsSchema.defaults()
	assert_eq(GraphicsTiers.current(d), "low", "the owner's defaults sit at the bottom of the ladder")
	assert_eq(d["graphics/post"], "low")
	assert_eq(d["graphics/upscaler"], "balanced")
	assert_eq(GraphicsTiers.current(_defaults()), "high", "a player who picked High is at the top")


func test_one_step_down_from_the_defaults_is_medium() -> void:
	var d := _defaults()
	assert_eq(GraphicsTiers.below(d), "medium")
	assert_eq(GraphicsTiers.next_down(d), {"graphics/quality": "medium", "graphics/post": "low", "graphics/upscaler": "balanced"})
	assert_eq(GraphicsTiers.label("medium"), "Medium")


func test_a_step_never_raises_a_setting_the_player_lowered() -> void:
	var custom := _defaults({"graphics/post": "off", "graphics/upscaler": "performance"})
	assert_eq(GraphicsTiers.next_down(custom), {"graphics/quality": "medium"}, "post stays off and FSR stays on Low")


func test_low_still_lowers_what_is_left_then_stops() -> void:
	var low_but_bright := _defaults({"graphics/quality": "low", "graphics/post": "high"})
	assert_eq(GraphicsTiers.below(low_but_bright), "low", "the lowest tier stays the lowest")
	assert_eq(GraphicsTiers.next_down(low_but_bright), {"graphics/post": "low", "graphics/upscaler": "performance"})
	var bottom := _defaults({"graphics/quality": "low", "graphics/post": "off", "graphics/upscaler": "performance"})
	assert_eq(GraphicsTiers.next_down(bottom), {}, "nothing to offer at the bottom")


func test_every_tier_value_is_a_legal_setting() -> void:
	for tier: String in ["high", "medium", "low"]:
		var values := GraphicsTiers.values_for(tier)
		assert_false(values.is_empty(), tier)
		for key: String in values:
			var checked := SettingsSchema.check(key, values[key])
			assert_true(checked.ok, "%s: %s = %s" % [tier, key, values[key]])
	for key: String in GraphicsTiers.keys():
		assert_false(SettingsSchema.entry(key).is_empty(), "%s is a setting" % key)
