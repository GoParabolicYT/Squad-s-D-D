extends TestCase
## tools/interiors/interior_tour.tscn (the screenshot tour of an interiors pack for QA's area walks) still
## compiles against the table it drives, so it works on the day it's needed.


func test_the_pack_tour_compiles_and_has_its_scene() -> void:
	var script := load("res://tools/interiors/interior_tour.gd") as GDScript
	assert_not_null(script, "the tour script loads")
	assert_true(script != null and script.can_instantiate(), "and compiles")
	var scene := load("res://tools/interiors/interior_tour.tscn") as PackedScene
	assert_not_null(scene, "its scene loads")
