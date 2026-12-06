extends SceneTree
## Spoiler-safe check of the DM view's story data: how many routes and hidden places WorldSecrets reads from
## campaign/iknoxia_secrets.json, i.e. what the world draws in the DM view. Prints counts only, never ids,
## names or positions. Run it where campaign/ exists, e.g.
##   godot --headless --path <project or mirror> --script res://tools/world/count_routes.gd


func _initialize() -> void:
	var data := WorldData.new()
	if not data.load_world():
		print("world data failed to load")
		quit(1)
		return
	var doc := WorldSecrets.read()
	var raw: Variant = doc.get("routes", [])
	var listed := (raw as Array).size() if raw is Array else 0
	var dm := WorldSecrets.routes(doc, data, true)
	var players := WorldSecrets.routes(doc, data, false)
	var points := 0
	for r: Dictionary in dm:
		points += (r["px"] as PackedVector2Array).size()
	print("secrets file: %s" % ("found" if not doc.is_empty() else "missing"))
	print("routes listed %d, drawn in the DM view %d (%d points), revealed to players %d" % [listed, dm.size(), points, players.size()])
	print("hidden places with a position %d, revealed %d" % [WorldSecrets.places(doc, true).size(), WorldSecrets.places(doc, false).size()])
	quit()
