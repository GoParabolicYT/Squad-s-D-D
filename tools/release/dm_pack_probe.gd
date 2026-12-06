extends SceneTree
## Proves, inside an installed build, that a DM pack loads and its models appear: unpacks the pack into a
## throw-away profile exactly as "Load DM campaign pack…" does (DmPack.install into CampaignFiles.user_dir()),
## then loads every .glb/.gltf in it with CampaignAssets, puts each into the scene tree and measures it.
##
##   Godot --headless --main-pack <install folder>\Lantern.pck -s <this file> -- --profile=<name> --pack=<file>
##
## The installed Lantern.pck is the game; this script is not in it (tools/ never ships). It prints counts only,
## never a file name: "PROBE: PASS files=<n> models=<m> loaded=<m> meshes=<k>" (exit 0), or "PROBE: FAIL ..."
## (exit 1). The caller deletes the profile afterwards.


func _initialize() -> void:
	var pack := ""
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--pack="):
			pack = arg.substr("--pack=".length())
	if pack.is_empty() or not FileAccess.file_exists(pack):
		print("PROBE: FAIL no --pack=<file.lanterndm> given, or it doesn't exist")
		quit(1)
		return
	var r := DmPack.install(pack, CampaignFiles.user_dir())
	if not r.ok:
		print("PROBE: FAIL the pack didn't load: %s" % r.message)
		quit(1)
		return
	print("Pack loaded like the DM's button does: %s" % DmPack.describe(r.value as Dictionary))
	var models := PackedStringArray()
	_collect(CampaignFiles.user_dir(), "", models)
	var loaded := 0
	var meshes := 0
	var empty := 0
	var holder := Node3D.new()
	root.add_child(holder)
	for rel in models:
		var n := CampaignAssets.load_glb(rel)
		if n == null:
			continue
		holder.add_child(n)
		var found := n.find_children("*", "MeshInstance3D", true, false)
		var visible_size := 0.0
		for m: Node in found:
			var mi := m as MeshInstance3D
			if mi.mesh != null and mi.is_visible_in_tree():
				visible_size = maxf(visible_size, mi.get_aabb().size.length())
		if found.is_empty() or visible_size <= 0.0:
			empty += 1
		else:
			loaded += 1
			meshes += found.size()
		n.queue_free()
	holder.queue_free()
	CampaignAssets.clear_cache()
	var ok := models.size() > 0 and loaded == models.size()
	print("PROBE: %s files=%d models=%d loaded=%d meshes=%d empty=%d" % ["PASS" if ok else "FAIL",
		int((r.value as Dictionary)["files"]), models.size(), loaded, meshes, empty])
	quit(0 if ok else 1)


func _collect(dir: String, rel: String, out: PackedStringArray) -> void:
	for sub: String in DirAccess.get_directories_at(dir + rel):
		_collect(dir, rel + sub + "/", out)
	for f: String in DirAccess.get_files_at(dir + rel):
		if CampaignAssets.MODEL_EXTS.has(f.get_extension().to_lower()):
			out.append(rel + f)
