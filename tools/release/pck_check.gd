extends SceneTree
## The release build's leak check (tools/release/build.ps1): lists every file inside an exported .pck and
## fails on anything a player's build must never hold (ReleaseCheck: campaign/, world/reference/, tests/,
## tools/, docs/, raw .fbx/.blend files, imported files whose source was left out), on any imported resource
## whose imported file is missing, and when a required clip didn't ship as an imported animation.
##
##   Godot --headless --path <private mirror> --script res://tools/release/pck_check.gd -- --pck=<abs path>
##         [--require-dir=res://showcase/mixamo_local/]   every .fbx there must ship imported
##         [--list=<abs path>]                             on a pass, writes every path in the pack
##
## Last line: "PCK CHECK: PASS files=<n> ..." (exit 0) or "PCK CHECK: FAIL ..." (exit 1). Paths under the DM's
## private folders are never printed or written: only how many there are.

const SOURCE_EXTS := ["fbx", "blend"]


func _initialize() -> void:
	var pck := ""
	var list_out := ""
	var require_dirs := PackedStringArray()
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--pck="):
			pck = arg.substr("--pck=".length())
		elif arg.begins_with("--require-dir="):
			require_dirs.append(arg.substr("--require-dir=".length()))
		elif arg.begins_with("--list="):
			list_out = arg.substr("--list=".length())
	if pck.is_empty():
		print("PCK CHECK: FAIL no --pck=<path> given")
		quit(2)
		return
	var required := PackedStringArray()
	for dir in require_dirs:
		var d := dir if dir.ends_with("/") else dir + "/"
		if not DirAccess.dir_exists_absolute(d):
			print("PCK CHECK: FAIL the required folder %s isn't in the project" % d)
			quit(1)
			return
		for f: String in DirAccess.get_files_at(d):
			if SOURCE_EXTS.has(f.get_extension().to_lower()):
				required.append((d + f).trim_prefix("res://"))
	var r := ReleaseCheck.check_pack(pck, required)
	if not r.ok:
		print("PCK CHECK: FAIL %s" % r.message)
		quit(1)
		return
	var v: Dictionary = r.value
	var index := PckIndex.read(pck)
	var paths := PckIndex.paths(index.value as Dictionary)
	print("Pack: Godot %s, pack format %d, %d files." % [String(v["engine"]), int(v["format"]), int(v["files"])])
	if not bool(v["ok"]):
		for line in ReleaseCheck.report(v):
			print(line)
		print("PCK CHECK: FAIL files=%d problems=%d" % [int(v["files"]), _problems(v)])
		quit(1)
		return
	var tops := {}
	for p in paths:
		var top := p.get_slice("/", 0) if p.contains("/") else "(top level)"
		tops[top] = int(tops.get(top, 0)) + 1
	var keys: Array = tops.keys()
	keys.sort()
	for k: Variant in keys:
		print("  %-14s %6d" % [String(k), int(tops[k])])
	print("  required imported clips: %d of %d shipped" % [required.size(), required.size()])
	if not list_out.is_empty():
		var f := FileAccess.open(list_out, FileAccess.WRITE)
		if f != null:
			for p in paths:
				f.store_line(p)
			f.close()
	print("PCK CHECK: PASS files=%d forbidden=0 required=%d" % [int(v["files"]), required.size()])
	quit(0)


func _problems(v: Dictionary) -> int:
	var n := 0
	for k: String in (v["counts"] as Dictionary):
		n += int((v["counts"] as Dictionary)[k])
	return n + (v["broken_remaps"] as Array).size() + (v["missing_required"] as Array).size()
