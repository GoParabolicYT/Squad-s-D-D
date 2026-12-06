extends TestCase
## The design tokens and theme (ui/theme/). Contrast is checked with the WCAG formula, so a colour tweak
## that makes text hard to read fails here instead of at the table.

const SURFACES := ["bg", "surface_sunken", "surface", "surface_raised"]


func test_every_variation_is_registered_on_its_base_type() -> void:
	var t := ThemeFactory.build()
	for variation: String in ThemeFactory.VARIATIONS:
		assert_eq(t.get_type_variation_base(variation), StringName(ThemeFactory.VARIATIONS[variation]), variation)


func test_both_palettes_have_every_role() -> void:
	var normal := UiTokens.palette(false)
	var hc := UiTokens.palette(true)
	assert_eq(hc.keys(), normal.keys())
	assert_ne(hc["text"], normal["text"])


func test_text_is_readable_on_every_surface() -> void:
	for high_contrast: bool in [false, true]:
		var p := UiTokens.palette(high_contrast)
		for surface: String in SURFACES:
			var where := "%s on %s%s" % ["%s", surface, " (high contrast)" if high_contrast else ""]
			assert_true(contrast(p["text"], p[surface]) >= 7.0, where % "text")  # WCAG AAA
			for role: String in ["text_muted", "text_faint", "danger", "success", "warning", "info", "accent"]:
				assert_true(contrast(p[role], p[surface]) >= 4.5, where % role)  # WCAG AA, small text
		assert_true(contrast(p["on_accent"], p["accent"]) >= 4.5, "text on the gold buttons")


func test_high_contrast_really_is_higher() -> void:
	var normal := UiTokens.palette(false)
	var hc := UiTokens.palette(true)
	for role: String in ["text", "text_muted", "text_faint", "border"]:
		assert_true(contrast(hc[role], hc["surface"]) > contrast(normal[role], normal["surface"]), role)


func test_status_colours_match_toast_kinds() -> void:
	assert_eq(UiTokens.status_color(Bus.ERROR), UiTokens.DANGER)
	assert_eq(UiTokens.status_color(Bus.WARNING), UiTokens.WARNING)
	assert_eq(UiTokens.status_color(Bus.SUCCESS), UiTokens.SUCCESS)
	assert_eq(UiTokens.status_color(Bus.INFO), UiTokens.INFO)


func test_reduced_motion_makes_every_animation_instant() -> void:
	var was: Variant = Settings.get_value("access/reduce_motion")
	Settings.set_value("access/reduce_motion", true)
	assert_eq(UiTokens.dur(UiTokens.DUR_SLOW), 0.0)
	Settings.set_value("access/reduce_motion", false)
	assert_eq(UiTokens.dur(UiTokens.DUR_SLOW), UiTokens.DUR_SLOW)
	Settings.set_value("access/reduce_motion", was)


func test_click_targets_and_text_are_big_enough() -> void:
	assert_true(UiTokens.TARGET_MIN >= 40, "Fitts's law: frequent targets are big")
	assert_true(UiTokens.SIZE_BODY >= 16, "body text readable on a laptop")
	assert_true(UiTokens.SIZE_CAPTION >= 12)


## WCAG 2 contrast ratio, 1 to 21.
static func contrast(a: Color, b: Color) -> float:
	var la := _luminance(a)
	var lb := _luminance(b)
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)


static func _luminance(c: Color) -> float:
	return 0.2126 * _linear(c.r) + 0.7152 * _linear(c.g) + 0.0722 * _linear(c.b)


static func _linear(v: float) -> float:
	return v / 12.92 if v <= 0.03928 else pow((v + 0.055) / 1.055, 2.4)
