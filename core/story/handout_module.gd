class_name HandoutModule
extends RefCounted
## Handouts (Phase 9.5): images, styled letters (parchment, a wax seal), maps and items, revealed to everyone
## or to chosen players, who keep them in a gallery. Language-aware: a handout written in a language shows
## its text only to characters who read it. Everyone else gets glyphs made from a hash, so the real words
## never reach their PC.
##
## state["story"]["handouts"][id] = {
##   "id", "kind": letter | image | map | item, "title", "body", "language": "" (anyone can read it) | "elvish",
##   "style": {"paper": parchment | vellum | scroll | plain, "seal": none | red | black | gold | green | blue,
##             "font": hand | print}, "image": "", "notes": "" (DM), "vis": <Vis rule>, "order": int
## }

const CREATE := &"story.handout.create"
const EDIT := &"story.handout.edit"
const REVEAL := &"story.handout.reveal"
const HIDE := &"story.handout.hide"
const DELETE := &"story.handout.delete"

const CREATED := &"story.handout.created"
const CHANGED := &"story.handout.changed"
const DELETED := &"story.handout.deleted"

const ROOT := "story/handouts"
const KINDS: Array[String] = ["letter", "image", "map", "item"]
const PAPERS: Array[String] = ["parchment", "vellum", "scroll", "plain"]
const SEALS: Array[String] = ["none", "red", "black", "gold", "green", "blue"]
const FONTS: Array[String] = ["hand", "print"]
const SCRIPTS_FILE := "res://core/story/data/scripts.json"
const MAX_BODY := 20000

static var _scripts: Dictionary = {}


static func register(reg: ActionRegistry) -> void:
	reg.command(CREATE, _handle_create)
	reg.command(EDIT, _handle_edit)
	reg.command(REVEAL, _handle_reveal)
	reg.command(HIDE, _handle_hide)
	reg.command(DELETE, _handle_delete)
	StoryUtil.register_collection(reg, CREATED, CHANGED, DELETED, ROOT, _describe)


static func initial(state: Dictionary) -> void:
	var story: Dictionary = state.get_or_add("story", {})
	story["handouts"] = {}


static func all(state: Dictionary) -> Dictionary:
	return StoryUtil.dict_at(state, ROOT)


static func handout(state: Dictionary, id: String) -> Dictionary:
	return StoryUtil.dict_at(state, ROOT + "/" + id)


# ------------------------------------------------------------------------------------------------ commands

static func _handle_create(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "make handouts")
	if not allowed.ok:
		return allowed
	var id := StoryUtil.new_id("ho_", cmd, all(state))
	if not id.ok:
		return id
	var entity := {"id": id.value, "kind": "letter", "title": "", "body": "", "language": "", "image": "", "notes": "",
		"style": {"paper": "parchment", "seal": "none", "font": "hand"}, "vis": Vis.dm_only(), "order": all(state).size()}
	var fields := _fields(cmd.payload, entity)
	if not fields.ok:
		return fields
	entity.merge(fields.value, true)
	if String(entity["title"]).is_empty():
		return Result.fail(&"missing", "Give the handout a title first.")
	return Result.success([StoryUtil.created_spec(CREATED, id.value, entity)])


static func _fields(payload: Dictionary, current: Dictionary) -> Result:
	var out := {}
	if payload.has("kind"):
		var k := StoryUtil.one_of(payload["kind"], KINDS, "kind")
		if not k.ok:
			return k
		out["kind"] = k.value
	for key: String in ["title", "body", "image", "notes"]:
		if payload.has(key):
			var limit := 120 if key == "title" else (300 if key == "image" else MAX_BODY)
			var t := StoryUtil.text(payload[key], limit, key, key == "title")
			if not t.ok:
				return t
			out[key] = t.value
	if payload.has("language"):
		var lang := String(payload["language"]).strip_edges().to_lower()
		if not lang.is_empty() and not StoryUtil.is_id(lang):
			return Result.fail(&"bad_language", "A language is one word, like elvish or common.")
		out["language"] = "" if lang == "common" else lang
	if payload.get("style") is Dictionary:
		var style: Dictionary = (current.get("style", {}) as Dictionary).duplicate()
		var given: Dictionary = payload["style"]
		for pair: Array in [["paper", PAPERS], ["seal", SEALS], ["font", FONTS]]:
			var key: String = pair[0]
			if given.has(key):
				var v := StoryUtil.one_of(given[key], pair[1], key)
				if not v.ok:
					return v
				style[key] = v.value
		out["style"] = style
	return Result.success(out)


static func _handle_edit(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "edit handouts")
	if not allowed.ok:
		return allowed
	var h := handout(state, String(cmd.payload.get("id", "")))
	if h.is_empty():
		return Result.fail(&"not_found", "That handout doesn't exist any more.")
	var fields := _fields(cmd.payload, h)
	if not fields.ok:
		return fields
	var specs := StoryUtil.changed_specs(CHANGED, h["id"], h, fields.value)
	return Result.success(specs) if not specs.is_empty() else Result.fail(&"no_change", "Nothing changed.")


## {"id", "to": <Vis rule>} (default: everyone)
static func _handle_reveal(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	return _change_vis(state, cmd, ctx, true)


static func _handle_hide(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	return _change_vis(state, cmd, ctx, false)


static func _change_vis(state: Dictionary, cmd: Command, ctx: CommandContext, reveal: bool) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "show or take back handouts")
	if not allowed.ok:
		return allowed
	var h := handout(state, String(cmd.payload.get("id", "")))
	if h.is_empty():
		return Result.fail(&"not_found", "That handout doesn't exist any more.")
	var who: Variant = cmd.payload.get("to", cmd.payload.get("from", Vis.everyone()))
	if not Vis.is_valid(who):
		return Result.fail(&"bad_audience", "Choose who gets it: everyone, a party, or chosen players.")
	var after := Vis.widen(h.get("vis"), who) if reveal else Vis.narrow(h.get("vis"), who)
	var specs := StoryUtil.changed_specs(CHANGED, h["id"], h, {"vis": after})
	if specs.is_empty():
		return Result.fail(&"no_change", "They already have it." if reveal else "They don't have it.")
	(specs[0]["payload"] as Dictionary)["reveal"] = reveal
	return Result.success(specs)


static func _handle_delete(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "delete handouts")
	if not allowed.ok:
		return allowed
	var h := handout(state, String(cmd.payload.get("id", "")))
	if h.is_empty():
		return Result.fail(&"not_found", "That handout doesn't exist any more.")
	return Result.success([StoryUtil.deleted_spec(DELETED, h["id"], h.duplicate(true))])


# ------------------------------------------------------------------------------------------------ reading

static func _describe(e: GameEvent) -> String:
	var title := StoryUtil.name_in(e)
	match e.type:
		CREATED:
			return "Made the handout \"%s\"" % title
		DELETED:
			return "Deleted the handout \"%s\"" % title
	if e.payload.has("reveal"):
		return ("Showed the handout \"%s\"" if bool(e.payload["reveal"]) else "Took back the handout \"%s\"") % title
	return "Edited the handout \"%s\"" % title


## Can this viewer read text written in `language`? ("" is plain text anyone reads.)
static func can_read(language: String, viewer: Dictionary) -> bool:
	if language.is_empty() or Vis.is_dm(viewer):
		return true
	for l: Variant in viewer.get("languages", []):
		if String(l).to_lower() == language:
			return true
	return false


## The handouts this viewer has (their gallery), oldest first. Text in a language they can't read is
## replaced by glyphs; DM notes are stripped.
static func project(state: Dictionary, viewer: Dictionary) -> Dictionary:
	var everything := all(state)
	if Vis.is_dm(viewer):
		return everything.duplicate(true)
	var out := {}
	for id: String in everything:
		var h: Dictionary = everything[id]
		if not Vis.can_see(h.get("vis"), viewer, state):
			continue
		var copy := h.duplicate(true)
		copy.erase("notes")
		copy.erase("vis")
		var lang := String(h.get("language", ""))
		if not can_read(lang, viewer):
			copy["body"] = glyphs(String(h.get("body", "")), lang, id)
			copy["unreadable"] = true
		out[id] = copy
	return out


## Text-shaped glyphs that carry none of the text: each word becomes the same number of glyphs from the
## language's script, picked by a hash of the handout and the word's position, never of the word itself.
static func glyphs(text: String, language: String, salt: String) -> String:
	var alphabet := _alphabet(language)
	var out := ""
	var word := 0
	var in_word := false
	var i := 0
	for ch: String in text:
		var letter := ch.to_lower() != ch.to_upper() or (ch >= "0" and ch <= "9")
		if letter:
			if not in_word:
				word += 1
				in_word = true
			var h := hash("%s|%d|%d" % [salt, word, i])
			out += alphabet[absi(h) % alphabet.length()]
		else:
			in_word = false
			out += ch
		i += 1
	return out


static func _alphabet(language: String) -> String:
	if _scripts.is_empty():
		var r := JsonUtil.read_file(SCRIPTS_FILE)
		if r.ok and r.value is Dictionary and (r.value as Dictionary).get("scripts") is Dictionary:
			_scripts = (r.value as Dictionary)["scripts"]
		if _scripts.is_empty():
			_scripts = {"default": "#*+=~^%&"}
	var a := String(_scripts.get(language, _scripts.get("default", "#*+=~^%&")))
	return a if not a.is_empty() else "#*+=~^%&"
