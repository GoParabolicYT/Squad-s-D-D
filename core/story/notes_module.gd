class_name NotesModule
extends RefCounted
## The DM's session notes (Phase 9.2 "notes" panel) and per-player secret notes (campaign feature C11): a note
## tied to one character stays DM-only unless the DM shares it with exactly that player.
##
## state["story"]["notes"][id] = {"id", "title", "text", "about": "<player id>" | "", "pinned": bool,
##                                "vis": <Vis rule, dm_only by default>, "order": int}

const CREATE := &"story.note.create"
const EDIT := &"story.note.edit"
const SHARE := &"story.note.share"
const DELETE := &"story.note.delete"

const CREATED := &"story.note.created"
const CHANGED := &"story.note.changed"
const DELETED := &"story.note.deleted"

const ROOT := "story/notes"


static func register(reg: ActionRegistry) -> void:
	reg.command(CREATE, _handle_create)
	reg.command(EDIT, _handle_edit)
	reg.command(SHARE, _handle_share)
	reg.command(DELETE, _handle_delete)
	StoryUtil.register_collection(reg, CREATED, CHANGED, DELETED, ROOT, _describe)


static func initial(state: Dictionary) -> void:
	var story: Dictionary = state.get_or_add("story", {})
	story["notes"] = {}


static func all(state: Dictionary) -> Dictionary:
	return StoryUtil.dict_at(state, ROOT)


static func _handle_create(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "write DM notes")
	if not allowed.ok:
		return allowed
	var id := StoryUtil.new_id("note_", cmd, all(state))
	if not id.ok:
		return id
	var title := StoryUtil.text(cmd.payload.get("title", "Note"), 120, "title", true)
	if not title.ok:
		return title
	var text := StoryUtil.text(cmd.payload.get("text", ""), 20000, "note")
	if not text.ok:
		return text
	var about := String(cmd.payload.get("about", ""))
	if not about.is_empty() and not StoryUtil.is_id(about):
		return Result.fail(&"bad_player", "Choose which player this note is about.")
	var entity := {"id": id.value, "title": title.value, "text": text.value, "about": about, "pinned": bool(cmd.payload.get("pinned", false)),
		"vis": Vis.dm_only(), "order": all(state).size()}
	return Result.success([StoryUtil.created_spec(CREATED, id.value, entity)])


static func _handle_edit(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "edit DM notes")
	if not allowed.ok:
		return allowed
	var n := StoryUtil.dict_at(state, ROOT + "/" + String(cmd.payload.get("id", "")))
	if n.is_empty():
		return Result.fail(&"not_found", "That note doesn't exist any more.")
	var changes := {}
	for key: String in ["title", "text"]:
		if cmd.payload.has(key):
			var t := StoryUtil.text(cmd.payload[key], 120 if key == "title" else 20000, key, key == "title")
			if not t.ok:
				return t
			changes[key] = t.value
	if cmd.payload.has("pinned"):
		changes["pinned"] = bool(cmd.payload["pinned"])
	var specs := StoryUtil.changed_specs(CHANGED, n["id"], n, changes)
	return Result.success(specs) if not specs.is_empty() else Result.fail(&"no_change", "Nothing changed.")


## Shares a note about one player with that player alone ({"id", "shared": bool}).
static func _handle_share(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "share notes")
	if not allowed.ok:
		return allowed
	var n := StoryUtil.dict_at(state, ROOT + "/" + String(cmd.payload.get("id", "")))
	if n.is_empty():
		return Result.fail(&"not_found", "That note doesn't exist any more.")
	var about := String(n.get("about", ""))
	if about.is_empty():
		return Result.fail(&"not_personal", "Only a note about one player can be shared, and only with them.")
	var shared := bool(cmd.payload.get("shared", true))
	var specs := StoryUtil.changed_specs(CHANGED, n["id"], n, {"vis": Vis.players([about]) if shared else Vis.dm_only()})
	return Result.success(specs) if not specs.is_empty() else Result.fail(&"no_change", "Nothing changed.")


static func _handle_delete(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "delete DM notes")
	if not allowed.ok:
		return allowed
	var n := StoryUtil.dict_at(state, ROOT + "/" + String(cmd.payload.get("id", "")))
	if n.is_empty():
		return Result.fail(&"not_found", "That note doesn't exist any more.")
	return Result.success([StoryUtil.deleted_spec(DELETED, n["id"], n.duplicate(true))])


static func _describe(e: GameEvent) -> String:
	var title := StoryUtil.name_in(e)
	match e.type:
		CREATED:
			return "Wrote the note \"%s\"" % title
		DELETED:
			return "Deleted the note \"%s\"" % title
	return "Edited the note \"%s\"" % title


static func project(state: Dictionary, viewer: Dictionary) -> Dictionary:
	var everything := all(state)
	if Vis.is_dm(viewer):
		return everything.duplicate(true)
	var out := {}
	for id: String in everything:
		var n: Dictionary = everything[id]
		if Vis.can_see(n.get("vis"), viewer, state):
			out[id] = {"id": id, "title": n.get("title", ""), "text": n.get("text", "")}
	return out
