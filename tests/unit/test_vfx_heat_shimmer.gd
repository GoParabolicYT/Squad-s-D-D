extends TestCase
## VfxHeatShimmer (game/vfx/vfx_heat_shimmer.gd): heat distortion any light can carry.

var root: Node3D


func before_each() -> void:
	root = Node3D.new()
	tree.root.add_child(root)


func after_each() -> void:
	if is_instance_valid(root):
		root.free()


func _lamp(reach: float, colour: Color = Color(1.0, 0.6, 0.3)) -> OmniLight3D:
	var l := OmniLight3D.new()
	l.omni_range = reach
	l.light_color = colour
	l.set_meta("gfx_ignore", true)
	root.add_child(l)
	return l


func test_labels_map_to_kinds() -> void:
	assert_eq(VfxHeatShimmer.kind_for("Wall torch"), &"torch")
	assert_eq(VfxHeatShimmer.kind_for("Standing torch"), &"standing_torch")
	assert_eq(VfxHeatShimmer.kind_for("Campfire"), &"campfire")
	assert_eq(VfxHeatShimmer.kind_for("Iron brazier"), &"brazier")
	assert_eq(VfxHeatShimmer.kind_for("Candle"), &"candle")
	assert_eq(VfxHeatShimmer.kind_for("Hooded lantern"), &"lantern")
	assert_eq(VfxHeatShimmer.kind_for("Glowing chest"), &"", "magical glows give off no heat")
	assert_eq(VfxHeatShimmer.kind_for("Something warm"), &"auto")


func test_it_sizes_itself_from_the_light() -> void:
	var small := _lamp(1.5)
	var s1 := VfxHeatShimmer.new()
	small.add_child(s1)
	assert_eq(s1.resolved_kind(), &"candle")
	var big := _lamp(20.0)
	var s2 := VfxHeatShimmer.new()
	big.add_child(s2)
	assert_eq(s2.resolved_kind(), &"campfire")
	assert_true(s2.global_basis.get_scale().y > s1.global_basis.get_scale().y * 3.0, "a campfire's plume is far taller than a candle's")
	assert_true(bool(small.get_meta("no_haze", false)), "Graphics' generic haze stands aside")


func test_upright_and_unscaled_under_a_tilted_scaled_parent() -> void:
	var holder := Node3D.new()
	root.add_child(holder)
	holder.rotation = Vector3(0.6, 0.3, 0.2)
	holder.scale = Vector3(3, 3, 3)
	var l := OmniLight3D.new()
	holder.add_child(l)
	var s := VfxHeatShimmer.new(&"torch")
	l.add_child(s)
	var sc := s.global_basis.get_scale()
	assert_true(absf(sc.x - 0.34) < 0.01 and absf(sc.y - 1.0) < 0.01, "a torch plume is 0.34 x 1.0 m: %s" % [sc])
	assert_true(s.global_basis.y.normalized().dot(Vector3.UP) > 0.999, "it climbs straight up")
	assert_true(s.global_position.y > l.global_position.y, "it sits over the light")


func test_off_on_low_and_without_distortion() -> void:
	var l := _lamp(8.0)
	var s := VfxHeatShimmer.new(&"torch")
	s.tier_override = "high"
	s.distortion_override = true
	l.add_child(s)
	assert_true(s.visible)
	s.tier_override = "low"
	s.refresh()
	assert_false(s.visible, "nothing on Low")
	s.tier_override = "high"
	s.distortion_override = false
	s.refresh()
	assert_false(s.visible, "nothing with distortion off (post Off, Reduce motion)")


func test_hides_graphics_haze_while_it_lives() -> void:
	var l := _lamp(8.0)
	var other := MeshInstance3D.new()
	other.name = "HeatHaze"
	l.add_child(other)
	var s := VfxHeatShimmer.new(&"torch")
	l.add_child(s)
	assert_false(other.visible, "one shimmer per light")
	l.remove_child(s)
	s.free()
	assert_true(other.visible, "back when this one goes")


func test_cold_lights_shimmer_less() -> void:
	var warm := _lamp(8.0, Color(1.0, 0.55, 0.25))
	var cold := _lamp(8.0, Color(0.4, 0.6, 1.0))
	var a := VfxHeatShimmer.new(&"torch")
	var b := VfxHeatShimmer.new(&"torch")
	warm.add_child(a)
	cold.add_child(b)
	assert_true(float(a.get_instance_shader_parameter(&"warmth")) > float(b.get_instance_shader_parameter(&"warmth")) + 0.5)
