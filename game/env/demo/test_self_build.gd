extends Node3D
## Test fixture for EnvLibrary's env_build hook (tests/unit/test_env_library.gd): a scene that builds itself
## from the params, as env_buildings' BuildingNode does.


func env_build(params: Dictionary, _seed: int) -> void:
	var h := float(params.get("height", 3.0))
	var box := BoxMesh.new()
	box.size = Vector3(2.0, h, 2.0)
	var mi := MeshInstance3D.new()
	mi.mesh = box
	mi.position.y = h * 0.5 + 0.25
	add_child(mi)
