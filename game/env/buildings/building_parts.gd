class_name BuildingParts
extends RefCounted
## What a generator makes for one building, before it becomes nodes: three levels of detail and the moving
## parts. BuildingNode turns this into MeshInstance3Ds with visibility ranges (Field Manual "visibility
## ranges / HLOD"), a collision box, an occluder and door anchors. Kept as plain data so the same parts are
## cached and shared by every copy of a building with the same recipe and seed.
##   body   - walls, roof, frames: the silhouette, drawn near and mid distance
##   detail - shutters, muntins, hinges, finials, pots: small things, dropped beyond `detail_end` metres,
##            and never casting shadows (FM: omit tiny shadow casters)
##   far    - a few dozen triangles standing in for the whole building beyond `far_begin` metres

var body: BuildingMesh
var detail: BuildingMesh
var far: BuildingMesh
var rng := RandomNumberGenerator.new()
## Door leaves: {"mesh": BuildingMesh, "hinge": Transform3D, "open": float (0..1), "swing": float (deg at open=1),
## "id": String, "side": String, "center": Vector3, "width": float}
var doors: Array[Dictionary] = []
## Where a door meets the outside, for portals: {"id", "side", "at": Vector3 (ground, just outside), "width"}
var anchors: Array[Dictionary] = []
## Optional extra nodes the generator wants (smoke spots, banner cloth): {"kind", "at": Vector3}
var extras: Array[Dictionary] = []
## Box the collision and the occluder use, in building space (AABB).
var solid := AABB()
var occluder := AABB()
var height := 0.0
var footprint := Vector2.ZERO
var char_amount := 0.0
var weather := 0.5
var detail_end := 60.0
var far_begin := 140.0
var meta: Dictionary = {}


func _init(seed_value: int) -> void:
	rng.seed = seed_value
	body = BuildingMesh.new(seed_value)
	detail = BuildingMesh.new(seed_value + 7919)
	far = BuildingMesh.new(seed_value + 104729)


## Picks one of the values with the seed.
func pick(values: Array) -> Variant:
	if values.is_empty():
		return null
	return values[rng.randi_range(0, values.size() - 1)]


## A material key with a seeded tint ("plaster#3"), unless the key already names one.
func tinted(set_id: String) -> String:
	if set_id.contains("#"):
		return set_id
	var n := BuildingMaterials.tint_count(set_id)
	return "%s#%d" % [set_id, rng.randi_range(0, n - 1)] if n > 1 else set_id


func triangle_count() -> int:
	var n := body.triangle_count() + detail.triangle_count()
	for d: Dictionary in doors:
		n += (d["mesh"] as BuildingMesh).triangle_count()
	return n
