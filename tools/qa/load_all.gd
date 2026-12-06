extends Node
## QA: loads every script, scene, shader and resource under res:// inside the running app (so the autoloads
## exist) and prints LOADFAIL for each one that does not compile. Run through tools/qa/run_qa.ps1.

func _walk(dir: String, out: Array[String]) -> void:
	var d := DirAccess.open(dir)
	if d == null:
		return
	for f: String in d.get_files():
		if f.get_extension() in ["gd", "tscn", "gdshader", "tres"]:
			out.append(dir.path_join(f))
	for sub: String in d.get_directories():
		if sub in [".godot", ".git", "campaign", "assets"]:
			continue
		# Godot never loads a folder that holds a .gdignore file, so the check must skip it too.
		if FileAccess.file_exists(dir.path_join(sub).path_join(".gdignore")):
			continue
		_walk(dir.path_join(sub), out)


func _ready() -> void:
	var files: Array[String] = []
	_walk("res://", files)
	var bad := 0
	for f: String in files:
		var r: Resource = load(f)
		if r == null:
			bad += 1
			print("LOADFAIL ", f)
	print("LOADALL checked %d files, failures: %d" % [files.size(), bad])
	get_tree().quit(0)
