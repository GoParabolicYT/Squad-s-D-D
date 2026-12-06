extends SceneTree
## Loads the scripts named after "--" and quits, so Godot's exit report shows whether loading them alone
## leaks (ADR 0006: a script that type-checks against its own class keeps itself, and the scripts compiled
## with it, alive at exit). Used by tools/dev/leak_scan.sh; run it on a private mirror, never the shared
## folder:
##   godot --headless --path <mirror> --script res://tools/dev/leak_probe.gd -- res://core/x.gd [...]


func _init() -> void:
	for path: String in OS.get_cmdline_user_args():
		var res: Resource = load(path)
		if res == null:
			printerr("leak_probe: could not load ", path)
	quit()
