class_name StoryPackImport
extends RefCounted
## "Import prepared campaign" (D2-SYS-38) on the DM's PC: reads the DM's prepared story (StoryPack), puts its
## pictures in the table's asset store (so players' PCs can fetch a handout's map once it's theirs), and
## sends the commands that create or update everything, in order, as the DM. Everything new starts hidden.
##
##   var r := StoryPackImport.run(link)            # Result: {"sent", "refused", "counts", "pictures", "missing"}
##   Bus.toast(StoryPackImport.summary(r.value))
##
## Messages count things; they never name a file or an entry.

const LABELS := {"npcs": ["NPC", "NPCs"], "handouts": ["handout", "handouts"], "quests": ["quest", "quests"],
	"codex": ["codex page", "codex pages"], "tracks": ["track", "tracks"], "tables": ["table", "tables"], "shops": ["shop", "shops"]}


## `manifest` and `assets` override where the pack is and where pictures go (tests).
static func run(link: StoryLink, manifest: String = "", assets: AssetStore = null) -> Result:
	if link == null or not link.is_dm():
		return Result.fail(&"dm_only", "Only the DM can import the prepared campaign.")
	var loaded := StoryPack.load_pack(manifest)
	if not loaded.ok:
		return loaded
	var pack: Dictionary = loaded.value
	var images := {}
	var missing := 0
	var paths := StoryPack.image_paths(pack)
	if not paths.is_empty():
		var store := assets if assets != null else AssetStore.for_table()
		for rel: String in paths:
			var file := String(pack.get("root", "")).path_join(CampaignFiles.clean_rel(rel))
			if not FileAccess.file_exists(file):
				missing += 1
				continue
			var put := store.import_file(file, rel.get_file().get_basename().capitalize())
			if put.ok:
				images[rel] = String((put.value as Dictionary).get("uri", ""))
			else:
				missing += 1
	var sent := 0
	var refused := 0
	for cmd in StoryPack.plan(link.state(), pack, images):
		var r: Variant = link.send.call(cmd.type, cmd.payload)
		if r is Result and (r as Result).ok:
			sent += 1
		else:
			refused += 1
	return Result.success({"sent": sent, "refused": refused, "counts": StoryPack.counts(pack), "pictures": images.size(), "missing": missing,
		"title": pack.get("title", "")})


## One line for the DM: what the pack holds and what changed.
static func summary(v: Dictionary) -> String:
	var bits := PackedStringArray()
	var counts: Dictionary = v.get("counts", {})
	for key: String in StoryPack.SECTIONS:
		var n := int(counts.get(key, 0))
		if n > 0:
			bits.append("%d %s" % [n, (LABELS[key] as Array)[0 if n == 1 else 1]])
	var sent := int(v.get("sent", 0))
	var text := "Prepared campaign: %s. " % (", ".join(bits) if not bits.is_empty() else "nothing in it yet")
	text += ("Everything is up to date." if sent == 0 else "%d change%s sent; new things start hidden." % [sent, "" if sent == 1 else "s"])
	if int(v.get("refused", 0)) > 0:
		text += " %d couldn't be imported." % int(v["refused"])
	if int(v.get("missing", 0)) > 0:
		var m := int(v["missing"])
		text += " 1 picture is missing." if m == 1 else " %d pictures are missing." % m
	return text
