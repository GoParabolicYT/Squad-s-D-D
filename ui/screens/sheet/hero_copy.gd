class_name HeroCopy
extends RefCounted
## A player's own copy of their hero on their PC (Phase 14: saves are never lost). The hero's sheet and the
## player's notes (bio, private notes, appearance) go into user://characters/<id>/ through the Vault's
## CharacterLibrary, which keeps the 20 versions before it in history/. HeroCopyKeeper refreshes the copy
## after every change at the table; "Keep a copy" on the sheet does it at once; "Restore my hero" sends the
## copy back to the table.
##
##   HeroCopy.keep(link.record(id))                 # Result; value: the saved library record
##   HeroCopy.latest(id)                            # {} or {"record", "version", "updated"}
##   HeroCopy.differences(copy, link.record(id))    # [{"path", "local", "host"}]
##   HeroCopy.restore(link, id)                     # sends the copy back (DM: at once; player: as edits)

## core's restore command when it exists (NEEDS_FROM_CORE.md 5): {id, record, saved_at}.
const RESTORE := &"character.copy.restore"
## Never taken from a player's copy: the DM decides these.
const DM_ONLY: Array[String] = ["sheet/xp", "sheet/xp_log", "meta/level_grants", "sheet/overrides"]
## The player's own parts of meta that travel with the copy.
const META_KEPT: Array[String] = ["notes", "bio", "appearance"]


## The library id for a hero: its own when it's a chr_ id, else a stable one made from it.
static func library_id(id: String) -> String:
	if Ids.is_valid(id, "chr_"):
		return id
	var hex := id.sha256_text()
	var body := ""
	for i in range(Ids.BODY_LENGTH):
		body += Ids.ALPHABET[hex.substr(i * 2, 2).hex_to_int() % Ids.ALPHABET.length()]
	return "chr_" + body


## What a copy holds: {id, sheet, meta: {owner, notes, bio, appearance}}.
static func record_of(rec: Dictionary) -> Dictionary:
	var meta: Dictionary = rec.get("meta", {}) if rec.get("meta") is Dictionary else {}
	var keep_meta := {"owner": meta.get("owner", "")}
	for k: String in META_KEPT:
		if meta.has(k):
			keep_meta[k] = meta[k]
	var sheet: Dictionary = rec.get("sheet", {}) if rec.get("sheet") is Dictionary else {}
	return {"id": String(rec.get("id", "")), "sheet": sheet.duplicate(true), "meta": keep_meta.duplicate(true)}


## Saves a copy of the hero as a new version. now_ms -1: the clock.
static func keep(rec: Dictionary, now_ms: int = -1) -> Result:
	var id := String(rec.get("id", ""))
	if id.is_empty() or not (rec.get("sheet") is Dictionary):
		return Result.fail(&"no_character", "There's no hero to keep a copy of.")
	var now := now_ms if now_ms >= 0 else int(Time.get_unix_time_from_system() * 1000.0)
	return HeroLinks.library().save(library_id(id), CharacterOps.name_of(rec), record_of(rec), now)


## The newest copy on this PC: {"record" (as record_of), "version", "updated"}, or {} when there is none.
static func latest(id: String) -> Dictionary:
	if id.is_empty():
		return {}
	var r := HeroLinks.library().load_character(library_id(id))
	if not r.ok:
		return {}
	var d: Dictionary = r.value
	var data: Dictionary = d.get("data", {})
	if not (data.get("sheet") is Dictionary):
		return {}
	return {"record": data, "version": int(d.get("version", 0)), "updated": int(d.get("updated", 0))}


## Every difference between a copy and the table's hero, value by value: [{"path", "local", "host"}].
static func differences(copy: Dictionary, host_rec: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var a := record_of(copy)
	var b := record_of(host_rec)
	a.erase("id")
	b.erase("id")
	CharacterLibrary.diff(a, b, "", out)
	return out


## The changes that put the copy back, one per top-level part ("sheet/inventory", "meta/notes"...), so core
## checks each against its locks. A player's restore leaves out what only the DM sets.
static func restore_changes(copy: Dictionary, host_rec: Dictionary, as_dm: bool) -> Dictionary:
	var a := record_of(copy)
	var b := record_of(host_rec)
	var changes := {}
	for part: String in ["sheet", "meta"]:
		var da: Dictionary = a[part]
		var db: Dictionary = b[part]
		var keys := {}
		for k: Variant in da:
			keys[k] = true
		for k: Variant in db:
			keys[k] = true
		for k: Variant in keys:
			var path := "%s/%s" % [part, k]
			if part == "meta" and String(k) == "owner":
				continue
			if not as_dm and DM_ONLY.has(path):
				continue
			if da.get(k) == db.get(k) or not da.has(k):
				continue
			changes[path] = da[k]
	return changes


## Sends the newest copy back to the table. core's restore command when it exists; until then the DM's edit
## (one undoable step), or, for a player, one edit per part (core applies what this player may change and
## says what it refused). Value: {"restored": [paths], "refused": [paths]}.
static func restore(link: SheetLink, id: String) -> Result:
	var copy := latest(id)
	if copy.is_empty():
		return Result.fail(&"no_copy", "There's no copy of this hero on this PC yet. Use Keep a copy first.")
	var host := link.record(id)
	var rec: Dictionary = copy["record"]
	if SheetCore.can(link, RESTORE):
		var r := link.send(RESTORE, {"id": id, "record": rec, "saved_at": int(copy["updated"])})
		return Result.success({"restored": ["all"], "refused": []}) if r.ok else r
	var changes := restore_changes(rec, host, link.is_dm())
	if changes.is_empty():
		return Result.fail(&"no_change", "The table already matches your copy.")
	var when := SheetCore.when_text(int(copy["updated"]))
	if link.is_dm():
		var r2 := link.send(CharacterModule.DM_EDIT, {"id": id, "changes": changes, "reason": "restored from the copy kept %s" % when})
		return Result.success({"restored": changes.keys(), "refused": []}) if r2.ok else r2
	var done: Array[String] = []
	var refused: Array[String] = []
	for path: Variant in changes:
		var r3: Result = null
		if link.sender.is_valid():
			r3 = link.sender.call(CharacterModule.EDIT, {"id": id, "changes": {String(path): changes[path]}, "reason": "restored from my copy kept %s" % when}) as Result
		if r3 != null and r3.ok:
			done.append(String(path))
		elif r3 == null or r3.code != &"no_change":
			refused.append(String(path))
	if done.is_empty():
		return Result.fail(&"refused", "Nothing could be restored: those parts are locked or only the DM sets them (%s)." % ", ".join(refused))
	return Result.success({"restored": done, "refused": refused})


## The heroes this actor owns at the table.
static func mine(state: Dictionary, actor: String) -> Array[String]:
	var out: Array[String] = []
	if actor.is_empty():
		return out
	for r: Dictionary in CharacterModule.characters(state):
		if String(CharacterData.read(r, "meta/owner", "")) == actor:
			out.append(String(r["id"]))
	return out
