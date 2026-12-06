class_name StoryPack
extends RefCounted
## The DM's prepared campaign (D2-SYS-38): NPCs, handouts, quests, codex pages, tracks, random tables and shops
## written ahead of play as JSON in the DM's private campaign folder, imported into the open table as
## ordinary story commands, so nothing is typed by hand before a session.
##
## Where: CampaignFiles.path("story/pack.json"): the DM pack in the user folder first, then res://campaign/.
## pack.json: {"kind": "lantern.story_pack", "format": 1, "title", "include": ["npcs.json", ...]}; each included
## file (next to pack.json) holds any of the SECTIONS as lists: {"npcs": [{...}], "handouts": [...]}.
## Entries carry their own ids ("npc_...", "ho_..."), which become the ids in the table, so importing again
## updates the text and never duplicates. Re-imports never touch what the DM controls in play: who sees what
## (every imported thing starts DM only), quest status and objective ticks, track values, shop stock.
##
##   var pack := StoryPack.load_pack()                 # Result: {"title", "dir", "npcs": [...], ...}
##   var cmds := StoryPack.plan(state, pack.value, images)  # images: {"story/handouts/x.png": "asset://<sha>"}
##
## Pure apart from reading the files: plan() only reads the state. Messages never name a file or an entry
## (the names are the DM's secrets): counts only.

const MANIFEST := "story/pack.json"
const KIND := "lantern.story_pack"
const FORMAT := 1
const SECTIONS: Array[String] = ["npcs", "handouts", "quests", "codex", "tracks", "tables", "shops"]
const MAX_FILE_BYTES := 8_000_000
const MAX_ENTRIES := 2000

const NPC_KEYS: Array[String] = ["true_name", "known_as", "role", "location", "faction", "portrait", "model", "stat_block", "stat_note",
	"voice", "notes", "codex", "talking_points", "secret"]
const HANDOUT_KEYS: Array[String] = ["kind", "title", "body", "language", "image", "notes"]
const QUEST_EDIT_KEYS: Array[String] = ["title", "summary", "giver", "rewards", "notes"]
const CODEX_EDIT_KEYS: Array[String] = ["title", "aka", "tags", "links", "image", "notes"]
const TRACK_EDIT_KEYS: Array[String] = ["name", "notes", "attached", "group", "display"]
const SHOP_EDIT_KEYS: Array[String] = ["name", "kind", "keeper", "location", "about", "notes", "buy_rate", "buys"]


## Reads the pack (pack.json and its includes). `manifest` overrides where pack.json is (tests).
static func load_pack(manifest: String = "") -> Result:
	var path := manifest if not manifest.is_empty() else CampaignFiles.path(MANIFEST)
	if path.is_empty() or not FileAccess.file_exists(path):
		return Result.fail(&"no_pack", "There's no prepared campaign on this PC. Load the DM campaign pack first (Campaigns screen).")
	var head := _read_json(path)
	if not head.ok:
		return head
	var m: Dictionary = head.value
	if String(m.get("kind", "")) != KIND:
		return Result.fail(&"not_a_pack", "The prepared campaign's index isn't one Lantern reads.")
	if int(m.get("format", 0)) > FORMAT:
		return Result.fail(&"too_new", "The prepared campaign was made for a newer Lantern. Update Lantern first.")
	var dir := path.get_base_dir()
	# Pictures are named from the campaign folder ("story/handouts/map.png"): the folder above the pack's.
	var out := {"title": String(m.get("title", "")).left(120), "dir": dir, "root": dir.get_base_dir()}
	for s: String in SECTIONS:
		out[s] = []
	_merge(out, m)
	var problems := 0
	for inc: Variant in m.get("include", []):
		var rel := String(inc)
		if CampaignFiles.clean_rel(rel).is_empty():
			problems += 1
			continue
		var part := _read_json(dir.path_join(CampaignFiles.clean_rel(rel)))
		if not part.ok:
			return Result.fail(part.code, "One of the prepared campaign's files couldn't be read (%s)" % part.message.trim_suffix("."))
		_merge(out, part.value)
	out["skipped_files"] = problems
	return Result.success(out)


static func _read_json(path: String) -> Result:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return Result.fail(&"unreadable", "Lantern couldn't open a prepared campaign file.")
	if f.get_length() > MAX_FILE_BYTES:
		return Result.fail(&"too_large", "A prepared campaign file is too large.")
	var text := f.get_as_text()
	f.close()
	var parsed := JsonUtil.parse(text)
	if not parsed.ok or not (parsed.value is Dictionary):
		return Result.fail(&"bad_json", "a file isn't valid JSON")
	return Result.success(parsed.value)


static func _merge(into: Dictionary, part: Dictionary) -> void:
	for s: String in SECTIONS:
		var list: Variant = part.get(s)
		if list is Array:
			for e: Variant in list:
				if e is Dictionary and (into[s] as Array).size() < MAX_ENTRIES:
					(into[s] as Array).append(e)


## Every campaign-relative picture the pack points at (handout and codex images, NPC portraits), so the DM
## screen can put them in the table's asset store first ("asset://<sha>" is what players' PCs can fetch).
static func image_paths(pack: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	for pair: Array in [["handouts", "image"], ["codex", "image"], ["npcs", "portrait"]]:
		for e: Variant in pack.get(pair[0], []):
			var p := String((e as Dictionary).get(pair[1], "")) if e is Dictionary else ""
			if not p.is_empty() and not AssetRef.is_uri(p) and not CampaignFiles.clean_rel(p).is_empty() and not out.has(p):
				out.append(p)
	return out


## How many entries of each kind the pack holds: {"npcs": 18, ...}.
static func counts(pack: Dictionary) -> Dictionary:
	var out := {}
	for s: String in SECTIONS:
		out[s] = (pack.get(s, []) as Array).size()
	return out


# ------------------------------------------------------------------------------------------------ planning

## The commands that bring the table in line with the pack (new things created, changed text updated,
## nothing duplicated). `images` maps the pack's picture paths to asset uris; a picture without one is left
## out (the DM can add it later). Commands run in order as the DM.
static func plan(state: Dictionary, pack: Dictionary, images: Dictionary = {}) -> Array[Command]:
	var out: Array[Command] = []
	for e: Variant in pack.get("codex", []):
		_plan_codex(out, state, e, images)
	for e: Variant in pack.get("npcs", []):
		_plan_npc(out, state, e, images)
	for e: Variant in pack.get("handouts", []):
		_plan_handout(out, state, e, images)
	for e: Variant in pack.get("quests", []):
		_plan_quest(out, state, e)
	for e: Variant in pack.get("tracks", []):
		_plan_track(out, state, e)
	for e: Variant in pack.get("tables", []):
		_plan_table(out, state, e)
	for e: Variant in pack.get("shops", []):
		_plan_shop(out, state, e)
	return out


static func _id(e: Variant) -> String:
	if not (e is Dictionary):
		return ""
	var id := String((e as Dictionary).get("id", ""))
	return id if StoryUtil.is_id(id) else ""


static func _picture(raw: Variant, images: Dictionary) -> String:
	var p := String(raw) if raw != null else ""
	if p.is_empty() or AssetRef.is_uri(p):
		return p
	return String(images.get(p, ""))


## The keys of `wanted` whose values differ from `current` (compared as JSON).
static func _diff(current: Dictionary, wanted: Dictionary) -> Dictionary:
	var out := {}
	for k: String in wanted:
		if JsonUtil.stringify(current.get(k)) != JsonUtil.stringify(wanted[k]):
			out[k] = wanted[k]
	return out


static func _pick(e: Dictionary, keys: Array[String]) -> Dictionary:
	var out := {}
	for k in keys:
		if e.has(k):
			out[k] = e[k]
	return out


static func _plan_npc(out: Array[Command], state: Dictionary, e: Variant, images: Dictionary) -> void:
	var id := _id(e)
	if id.is_empty():
		return
	var d: Dictionary = e
	var fields := _pick(d, NPC_KEYS)
	for k: String in fields:
		fields[k] = String(fields[k]) if fields[k] != null else ""
	if d.has("portrait"):
		fields["portrait"] = _picture(d["portrait"], images)
	if d.get("tags") is Array:
		fields["tags"] = StoryUtil.strings(d["tags"], 32, 40)
	var have := NpcModule.npc(state, id)
	if have.is_empty():
		fields["id"] = id
		out.append(Command.create(NpcModule.CREATE, fields))
		return
	var changed := _diff(have, fields)
	if not changed.is_empty():
		changed["id"] = id
		out.append(Command.create(NpcModule.EDIT, changed))


static func _plan_handout(out: Array[Command], state: Dictionary, e: Variant, images: Dictionary) -> void:
	var id := _id(e)
	if id.is_empty():
		return
	var d: Dictionary = e
	var fields := _pick(d, HANDOUT_KEYS)
	fields["image"] = _picture(d.get("image", ""), images)
	if d.get("style") is Dictionary:
		var style := {"paper": "parchment", "seal": "none", "font": "hand"}
		style.merge(d["style"], true)
		fields["style"] = style
	var have := HandoutModule.handout(state, id)
	if have.is_empty():
		fields["id"] = id
		out.append(Command.create(HandoutModule.CREATE, fields))
		return
	var changed := _diff(have, fields)
	if not changed.is_empty():
		changed["id"] = id
		out.append(Command.create(HandoutModule.EDIT, changed))


static func _plan_quest(out: Array[Command], state: Dictionary, e: Variant) -> void:
	var id := _id(e)
	if id.is_empty():
		return
	var d: Dictionary = e
	var have := QuestModule.quest(state, id)
	if have.is_empty():
		var p := _pick(d, ["title", "summary", "scope", "giver", "rewards", "xp", "notes", "objectives", "owners", "parties"])
		p["id"] = id
		out.append(Command.create(QuestModule.CREATE, p))
		return
	var changed := _diff(have, _pick(d, QUEST_EDIT_KEYS))
	if not changed.is_empty():
		changed["id"] = id
		out.append(Command.create(QuestModule.EDIT, changed))


static func _plan_codex(out: Array[Command], state: Dictionary, e: Variant, images: Dictionary) -> void:
	var id := _id(e)
	if id.is_empty():
		return
	var d: Dictionary = e
	var sections: Dictionary = {}
	var given: Variant = d.get("sections", {})
	if given is Dictionary:
		for sid: Variant in given:
			var s: Variant = (given as Dictionary)[sid]
			if not (s is Dictionary):
				continue
			var clean := _pick(s, ["title", "body", "fields"])  # never "vis": every section starts with the DM
			sections[String(sid)] = clean
	var have := CodexModule.page(state, id)
	var top := _pick(d, CODEX_EDIT_KEYS)
	if top.has("image"):
		top["image"] = _picture(top["image"], images)
	if have.is_empty():
		var p := _pick(d, ["template", "title", "aka", "tags", "links"])
		p["id"] = id
		p["image"] = String(top.get("image", ""))
		p["sections"] = sections
		out.append(Command.create(CodexModule.CREATE, p))
		if not String(d.get("notes", "")).is_empty():
			out.append(Command.create(CodexModule.EDIT, {"id": id, "notes": d["notes"]}))
		return
	var changed := _diff(have, top)
	if not changed.is_empty():
		changed["id"] = id
		out.append(Command.create(CodexModule.EDIT, changed))
	var now: Dictionary = have.get("sections", {})
	for sid: String in sections:
		var want: Dictionary = sections[sid]
		var cur: Dictionary = now.get(sid, {})
		var diff := _diff(cur, _pick(want, ["title", "body"]))
		if want.get("fields") is Dictionary:
			var cur_fields: Dictionary = cur.get("fields", {})
			for k: Variant in want["fields"]:
				if JsonUtil.stringify(cur_fields.get(String(k))) != JsonUtil.stringify(CodexModule.clean_value((want["fields"] as Dictionary)[k])):
					diff["fields"] = want["fields"]
					break
		if not diff.is_empty():
			diff["id"] = id
			diff["section"] = sid
			out.append(Command.create(CodexModule.EDIT_SECTION, diff))


static func _plan_track(out: Array[Command], state: Dictionary, e: Variant) -> void:
	var id := _id(e)
	if id.is_empty():
		return
	var d: Dictionary = e
	var have := TrackModule.track(state, id)
	if have.is_empty():
		var p := _pick(d, ["preset", "name", "min", "max", "value", "attached", "group", "display", "notes", "tiers", "states", "alerts", "party"])
		p["id"] = id
		out.append(Command.create(TrackModule.CREATE, p))
		return
	var changed := _diff(have, _pick(d, TRACK_EDIT_KEYS))
	if not changed.is_empty():
		changed["id"] = id
		out.append(Command.create(TrackModule.EDIT, changed))


static func _plan_table(out: Array[Command], state: Dictionary, e: Variant) -> void:
	var id := _id(e)
	if id.is_empty():
		return
	var checked := RandomTables.validate(e)
	if not checked.ok:
		return
	var t: Dictionary = checked.value
	t["title"] = t["name"]
	var have := StoryUtil.dict_at(state, RandomTableModule.CUSTOM + "/" + id)
	if not have.is_empty() and _diff(have, t).is_empty():
		return
	out.append(Command.create(RandomTableModule.SAVE, {"table": e}))


static func _plan_shop(out: Array[Command], state: Dictionary, e: Variant) -> void:
	var id := _id(e)
	if id.is_empty():
		return
	var d: Dictionary = e
	var have := ShopModule.shop(state, id)
	if have.is_empty():
		var p := _pick(d, ["name", "kind", "keeper", "location", "about", "notes", "buy_rate", "buys", "stock"])
		p["id"] = id
		out.append(Command.create(ShopModule.CREATE, p))
		return
	var changed := _diff(have, _pick(d, SHOP_EDIT_KEYS))
	if not changed.is_empty():
		changed["id"] = id
		out.append(Command.create(ShopModule.EDIT, changed))
