class_name CodexModule
extends RefCounted
## The lore codex (Phase 9.3): pages for people, places, factions, items and history, with links, images and
## a reveal rule on every section ("the players know the name and appearance; the rest is secret"), per party
## and per player (C1, C6). The players' codex is the same pages seen through project(): it fills in as the
## DM reveals things.
##
## state["story"]["codex"][id] = {
##   "id", "template", "title", "aka": [..], "tags": [..], "image": "", "links": [page ids], "notes": "" (DM),
##   "vis": <Vis rule: who knows the page exists>,
##   "sections": {sid: {"title", "body", "fields": {...}, "vis"}}, "order": [sid, ...]
## }
## Section bodies may link other pages by title: "[[Sample Faction]]".

const CREATE := &"story.codex.create"
const EDIT := &"story.codex.edit"
const EDIT_SECTION := &"story.codex.edit_section"
const REVEAL := &"story.codex.reveal"
const HIDE := &"story.codex.hide"
const DELETE := &"story.codex.delete"

const CREATED := &"story.codex.created"
const CHANGED := &"story.codex.changed"
const DELETED := &"story.codex.deleted"

const ROOT := "story/codex"
const MAX_TITLE := 120
const MAX_BODY := 20000
const MAX_SECTIONS := 32
const MAX_FIELD_TEXT := 2000
const MAX_TABLE_ROWS := 200
const MAX_TABLE_COLS := 12
const LINK := "\\[\\[([^\\]]{1,120})\\]\\]"

static var _link_re: RegEx = RegEx.create_from_string(LINK)


static func register(reg: ActionRegistry) -> void:
	reg.command(CREATE, _handle_create)
	reg.command(EDIT, _handle_edit)
	reg.command(EDIT_SECTION, _handle_edit_section)
	reg.command(REVEAL, _handle_reveal)
	reg.command(HIDE, _handle_hide)
	reg.command(DELETE, _handle_delete)
	StoryUtil.register_collection(reg, CREATED, CHANGED, DELETED, ROOT, _describe)


static func initial(state: Dictionary) -> void:
	var story: Dictionary = state.get_or_add("story", {})
	story["codex"] = {}


static func pages(state: Dictionary) -> Dictionary:
	return StoryUtil.dict_at(state, ROOT)


static func page(state: Dictionary, id: String) -> Dictionary:
	return StoryUtil.dict_at(state, ROOT + "/" + id)


## The id of the page with this title or alias (case-insensitive), or "".
static func find_by_title(state: Dictionary, title: String) -> String:
	var want := title.strip_edges().to_lower()
	for id: String in pages(state):
		var p: Dictionary = pages(state)[id]
		if String(p.get("title", "")).to_lower() == want:
			return id
		for a: Variant in p.get("aka", []):
			if String(a).to_lower() == want:
				return id
	return ""


## Titles linked from a text with [[Title]].
static func links_in(text: String) -> PackedStringArray:
	var out := PackedStringArray()
	for m in _link_re.search_all(text):
		out.append(m.get_string(1).strip_edges())
	return out


# ------------------------------------------------------------------------------------------------ commands

static func _handle_create(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "add codex pages")
	if not allowed.ok:
		return allowed
	var title := StoryUtil.text(cmd.payload.get("title"), MAX_TITLE, "title", true)
	if not title.ok:
		return title
	var template := String(cmd.payload.get("template", CodexTemplates.FALLBACK))
	if CodexTemplates.find(template).is_empty():
		return Result.fail(&"bad_template", "There's no \"%s\" page template. Pick one from the list." % template)
	var id := StoryUtil.new_id("page_", cmd, pages(state))
	if not id.ok:
		return id
	var blank := CodexTemplates.blank_sections(template)
	var entity := {
		"id": id.value, "template": template, "title": title.value,
		"aka": StoryUtil.strings(cmd.payload.get("aka", []), 16, MAX_TITLE),
		"tags": StoryUtil.strings(cmd.payload.get("tags", []), 32, 40),
		"image": String(cmd.payload.get("image", "")).left(300),
		"links": StoryUtil.strings(cmd.payload.get("links", []), 64, StoryUtil.MAX_ID),
		"notes": "", "vis": Vis.dm_only(),
		"sections": blank["sections"], "order": blank["order"],
	}
	var given: Variant = cmd.payload.get("sections", {})
	if given is Dictionary:
		for sid: Variant in given:
			var filled := _section_from(String(sid), (given as Dictionary)[sid], entity)
			if not filled.ok:
				return filled
	if cmd.payload.has("vis") and Vis.is_valid(cmd.payload["vis"]):
		entity["vis"] = Vis.normalize(cmd.payload["vis"])
	return Result.success([StoryUtil.created_spec(CREATED, id.value, entity)])


## Fills section `sid` of `entity` from a {"title", "body", "fields", "vis"} payload (in place: entity is new).
static func _section_from(sid: String, raw: Variant, entity: Dictionary) -> Result:
	if not StoryUtil.is_id(sid) or not (raw is Dictionary):
		return Result.fail(&"bad_section", "A section's details couldn't be read.")
	var d: Dictionary = raw
	var sections: Dictionary = entity["sections"]
	if not sections.has(sid):
		if sections.size() >= MAX_SECTIONS:
			return Result.fail(&"too_many", "A page can have at most %d sections." % MAX_SECTIONS)
		sections[sid] = {"title": sid.capitalize(), "body": "", "fields": {}, "vis": Vis.dm_only()}
		(entity["order"] as Array).append(sid)
	var s: Dictionary = sections[sid]
	if d.has("title"):
		var t := StoryUtil.text(d["title"], MAX_TITLE, "section title", true)
		if not t.ok:
			return t
		s["title"] = t.value
	if d.has("body"):
		var b := StoryUtil.text(d["body"], MAX_BODY, "text")
		if not b.ok:
			return b
		s["body"] = b.value
	if d.get("fields") is Dictionary:
		var fields: Dictionary = s.get("fields", {})
		for k: Variant in d["fields"]:
			fields[String(k).left(40)] = clean_value((d["fields"] as Dictionary)[k])
		s["fields"] = fields
	if d.has("vis") and Vis.is_valid(d["vis"]):
		s["vis"] = Vis.normalize(d["vis"])
	return Result.success()


static func _handle_edit(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "edit codex pages")
	if not allowed.ok:
		return allowed
	var p := page(state, String(cmd.payload.get("id", "")))
	if p.is_empty():
		return Result.fail(&"not_found", "That codex page doesn't exist any more.")
	var changes := {}
	if cmd.payload.has("title"):
		var t := StoryUtil.text(cmd.payload["title"], MAX_TITLE, "title", true)
		if not t.ok:
			return t
		changes["title"] = t.value
	for key: String in ["aka", "tags", "links"]:
		if cmd.payload.has(key):
			changes[key] = StoryUtil.strings(cmd.payload[key], 64, MAX_TITLE)
	for key: String in ["image", "notes"]:
		if cmd.payload.has(key):
			var t := StoryUtil.text(cmd.payload[key], 300 if key == "image" else MAX_BODY, key)
			if not t.ok:
				return t
			changes[key] = t.value
	if cmd.payload.has("template"):
		var template := String(cmd.payload["template"])
		if CodexTemplates.find(template).is_empty():
			return Result.fail(&"bad_template", "There's no \"%s\" page template." % template)
		changes["template"] = template
	var specs := StoryUtil.changed_specs(CHANGED, p["id"], p, changes)
	if specs.is_empty():
		return Result.fail(&"no_change", "Nothing changed.")
	return Result.success(specs)


static func _handle_edit_section(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "edit codex pages")
	if not allowed.ok:
		return allowed
	var p := page(state, String(cmd.payload.get("id", "")))
	if p.is_empty():
		return Result.fail(&"not_found", "That codex page doesn't exist any more.")
	var sid := String(cmd.payload.get("section", ""))
	# Work on a copy so the handler never touches the state; then diff it into one "changed" event.
	var copy: Dictionary = {"sections": (p.get("sections", {}) as Dictionary).duplicate(true), "order": (p.get("order", []) as Array).duplicate()}
	var filled := _section_from(sid, cmd.payload, copy)
	if not filled.ok:
		return filled
	var changes := {"sections/" + sid: copy["sections"][sid]}
	if (copy["order"] as Array).size() != (p.get("order", []) as Array).size():
		changes["order"] = copy["order"]
	var specs := StoryUtil.changed_specs(CHANGED, p["id"], p, changes)
	if specs.is_empty():
		return Result.fail(&"no_change", "Nothing changed.")
	return Result.success(specs)


## {"id", "sections": [sid] (empty = the page only; ["*"] = every section), "to": <Vis rule>}
static func _handle_reveal(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	return _change_vis(state, cmd, ctx, true)


static func _handle_hide(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	return _change_vis(state, cmd, ctx, false)


static func _change_vis(state: Dictionary, cmd: Command, ctx: CommandContext, reveal: bool) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "reveal or hide lore")
	if not allowed.ok:
		return allowed
	var p := page(state, String(cmd.payload.get("id", "")))
	if p.is_empty():
		return Result.fail(&"not_found", "That codex page doesn't exist any more.")
	var who: Variant = cmd.payload.get("to", cmd.payload.get("from", Vis.everyone()))
	if not Vis.is_valid(who):
		return Result.fail(&"bad_audience", "Choose who should see it: everyone, a party, or chosen players.")
	var wanted: Array = StoryUtil.strings(cmd.payload.get("sections", []), MAX_SECTIONS, 40)
	var sections: Dictionary = p.get("sections", {})
	if wanted.has("*"):
		wanted = sections.keys()
	var changes := {}
	for sid: Variant in wanted:
		if not sections.has(sid):
			return Result.fail(&"no_section", "That page has no \"%s\" section." % sid)
		var before: Variant = (sections[sid] as Dictionary).get("vis")
		changes["sections/%s/vis" % sid] = Vis.widen(before, who) if reveal else Vis.narrow(before, who)
	# Knowing a section means knowing the page; hiding the whole page (no sections named) hides it all.
	if reveal:
		changes["vis"] = Vis.widen(p.get("vis"), who)
	elif wanted.is_empty():
		changes["vis"] = Vis.narrow(p.get("vis"), who)
	var specs := StoryUtil.changed_specs(CHANGED, p["id"], p, changes)
	if specs.is_empty():
		return Result.fail(&"no_change", "They can already see that." if reveal else "They already can't see that.")
	(specs[0]["payload"] as Dictionary)["reveal"] = reveal
	return Result.success(specs)


static func _handle_delete(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "delete codex pages")
	if not allowed.ok:
		return allowed
	var p := page(state, String(cmd.payload.get("id", "")))
	if p.is_empty():
		return Result.fail(&"not_found", "That codex page doesn't exist any more.")
	return Result.success([StoryUtil.deleted_spec(DELETED, p["id"], p.duplicate(true))])


## Field values are plain JSON: text, numbers, lists of text, or a {"columns", "rows"} table.
static func clean_value(v: Variant) -> Variant:
	if v is String or v is StringName:
		return String(v).left(MAX_FIELD_TEXT)
	if v is int or v is float or v is bool:
		return v
	if v is Array:
		return StoryUtil.strings(v, 64, 200)
	if v is Dictionary:
		var d: Dictionary = v
		var cols: Array = StoryUtil.strings(d.get("columns", []), MAX_TABLE_COLS, 60)
		var rows: Array = []
		var raw_rows: Variant = d.get("rows", [])
		if raw_rows is Array:
			for r: Variant in raw_rows:
				if r is Array:
					var row: Array = []
					for cell: Variant in (r as Array).slice(0, MAX_TABLE_COLS):
						row.append(str(cell).left(200))
					rows.append(row)
				if rows.size() >= MAX_TABLE_ROWS:
					break
		return {"columns": cols, "rows": rows}
	return ""


# ------------------------------------------------------------------------------------------------ reading

static func _describe(e: GameEvent) -> String:
	var title := StoryUtil.name_in(e)
	match e.type:
		CREATED:
			return "Added \"%s\" to the codex" % title
		DELETED:
			return "Deleted the codex page \"%s\"" % title
	if e.payload.has("reveal"):
		return ("Revealed lore: \"%s\"" if bool(e.payload["reveal"]) else "Hid lore: \"%s\"") % title
	return "Edited the codex page \"%s\"" % title


## The codex as `viewer` may see it: unknown pages and hidden sections are gone, DM notes are stripped,
## links to unknown pages are dropped. The DM gets everything.
static func project(state: Dictionary, viewer: Dictionary) -> Dictionary:
	var out := {}
	var all := pages(state)
	if Vis.is_dm(viewer):
		return all.duplicate(true)
	for id: String in all:
		var p: Dictionary = all[id]
		if not Vis.can_see(p.get("vis"), viewer, state):
			continue
		var copy := {"id": id, "template": p.get("template", "page"), "title": p.get("title", ""), "aka": (p.get("aka", []) as Array).duplicate(),
			"tags": (p.get("tags", []) as Array).duplicate(), "image": p.get("image", ""), "sections": {}, "order": []}
		var sections: Dictionary = p.get("sections", {})
		for sid: Variant in p.get("order", []):
			var s: Variant = sections.get(sid)
			if s is Dictionary and Vis.can_see((s as Dictionary).get("vis"), viewer, state):
				var sc: Dictionary = (s as Dictionary).duplicate(true)
				sc.erase("vis")
				var fields: Dictionary = sc.get("fields", {})
				for k: Variant in fields:
					if fields[k] is Array:  # refs to pages they don't know become invisible too
						fields[k] = (fields[k] as Array).filter(func(x: Variant) -> bool:
							var target: Variant = all.get(x)
							return not (target is Dictionary) or Vis.can_see((target as Dictionary).get("vis"), viewer, state))
				(copy["sections"] as Dictionary)[sid] = sc
				(copy["order"] as Array).append(sid)
		var links: Array = []
		for l: Variant in p.get("links", []):
			var target: Variant = all.get(l)
			if target is Dictionary and Vis.can_see((target as Dictionary).get("vis"), viewer, state):
				links.append(l)
		copy["links"] = links
		out[id] = copy
	return out
