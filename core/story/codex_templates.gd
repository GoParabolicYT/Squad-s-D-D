class_name CodexTemplates
extends RefCounted
## The codex page templates (campaign feature C2) from core/story/data/codex_templates.json: NPC profile,
## faction (colours, sigil, motto, allies and rivals), settlement (population, notable sites), creature
## (rarity, suggested CR, abilities), artifact, reference tables, and plain pages. The DM can edit the file;
## a template the file doesn't know falls back to a blank page.

const FILE := "res://core/story/data/codex_templates.json"
const FALLBACK := "page"

static var _cache: Array = []


static func all() -> Array:
	if _cache.is_empty():
		var r := JsonUtil.read_file(FILE)
		if r.ok and r.value is Dictionary:
			var list: Variant = (r.value as Dictionary).get("templates", [])
			if list is Array:
				_cache = list
		if _cache.is_empty():
			_cache = [{"id": FALLBACK, "name": "Blank page", "icon": "page", "category": "Notes", "sections": [{"id": "body", "title": "Text", "reveal_first": true}]}]
	return _cache


static func ids() -> PackedStringArray:
	var out := PackedStringArray()
	for t: Variant in all():
		out.append(String((t as Dictionary).get("id", "")))
	return out


static func find(template_id: String) -> Dictionary:
	for t: Variant in all():
		if String((t as Dictionary).get("id", "")) == template_id:
			return t
	return {}


static func name_of(template_id: String) -> String:
	return String(find(template_id).get("name", "Page"))


static func category_of(template_id: String) -> String:
	return String(find(template_id).get("category", "Notes"))


## The field definitions of one section ([] for free text only).
static func fields_of(template_id: String, section_id: String) -> Array:
	for s: Variant in find(template_id).get("sections", []):
		if String((s as Dictionary).get("id", "")) == section_id:
			return (s as Dictionary).get("fields", [])
	return []


## A new page's sections from its template: every section hidden, in the template's order.
static func blank_sections(template_id: String) -> Dictionary:
	var t := find(template_id)
	if t.is_empty():
		t = find(FALLBACK)
	var sections := {}
	var order: Array = []
	for s: Variant in t.get("sections", []):
		var sd: Dictionary = s
		var sid := String(sd.get("id", ""))
		if sid.is_empty() or sections.has(sid):
			continue
		var fields := {}
		for f: Variant in sd.get("fields", []):
			var fd: Dictionary = f
			fields[String(fd.get("key", ""))] = _empty_value(String(fd.get("type", "text")))
		sections[sid] = {"title": String(sd.get("title", sid.capitalize())), "body": "", "fields": fields, "vis": Vis.dm_only()}
		order.append(sid)
	return {"sections": sections, "order": order}


## Sections the template marks as the usual first reveal ("the name and appearance").
static func first_reveal(template_id: String) -> Array:
	var out: Array = []
	for s: Variant in find(template_id).get("sections", []):
		if bool((s as Dictionary).get("reveal_first", false)):
			out.append(String((s as Dictionary).get("id", "")))
	return out


static func _empty_value(type: String) -> Variant:
	match type:
		"number":
			return 0
		"list", "refs", "colors":
			return []
		"table":
			return {"columns": [], "rows": []}
	return ""
