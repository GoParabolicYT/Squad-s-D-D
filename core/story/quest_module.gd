class_name QuestModule
extends RefCounted
## Quests and objectives (Phase 9.6): shared with the party, personal to some players, or secret (the DM's
## own threads). Each objective can be hidden on its own ("a twist they haven't found yet").
##
## state["story"]["quests"][id] = {
##   "id", "title", "summary", "scope": shared | personal | secret, "owners": [player ids] (personal),
##   "parties": [party ids] (shared with only some parties; empty = everyone),
##   "status": active | done | failed | abandoned, "giver": "<npc id>", "rewards": "", "xp": 0, "notes": "" (DM),
##   "objectives": [{"id", "text", "state": open | done | failed, "hidden": bool}], "order": int
## }

const CREATE := &"story.quest.create"
const EDIT := &"story.quest.edit"
const SET_STATUS := &"story.quest.status"
const ADD_OBJECTIVE := &"story.quest.add_objective"
const SET_OBJECTIVE := &"story.quest.objective"
const DELETE := &"story.quest.delete"

const CREATED := &"story.quest.created"
const CHANGED := &"story.quest.changed"
const DELETED := &"story.quest.deleted"

const ROOT := "story/quests"
const SCOPES: Array[String] = ["shared", "personal", "secret"]
const STATUSES: Array[String] = ["active", "done", "failed", "abandoned"]
const OBJECTIVE_STATES: Array[String] = ["open", "done", "failed"]
const MAX_OBJECTIVES := 40


static func register(reg: ActionRegistry) -> void:
	reg.command(CREATE, _handle_create)
	reg.command(EDIT, _handle_edit)
	reg.command(SET_STATUS, _handle_status)
	reg.command(ADD_OBJECTIVE, _handle_add_objective)
	reg.command(SET_OBJECTIVE, _handle_objective)
	reg.command(DELETE, _handle_delete)
	StoryUtil.register_collection(reg, CREATED, CHANGED, DELETED, ROOT, _describe)


static func initial(state: Dictionary) -> void:
	var story: Dictionary = state.get_or_add("story", {})
	story["quests"] = {}


static func all(state: Dictionary) -> Dictionary:
	return StoryUtil.dict_at(state, ROOT)


static func quest(state: Dictionary, id: String) -> Dictionary:
	return StoryUtil.dict_at(state, ROOT + "/" + id)


## Who sees a quest, as a Vis rule worked out from its scope.
static func vis_of(q: Dictionary) -> Dictionary:
	match String(q.get("scope", "secret")):
		"shared":
			var parties: Array = q.get("parties", [])
			return Vis.everyone() if parties.is_empty() else Vis.party(parties)
		"personal":
			return Vis.players(q.get("owners", []))
	return Vis.dm_only()


## Quests sorted for a list: active first, then by the order they were added.
static func sorted(quests: Dictionary) -> Array:
	var list: Array = quests.values()
	list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var aa := String(a.get("status", "")) == "active"
		var ba := String(b.get("status", "")) == "active"
		if aa != ba:
			return aa
		return int(a.get("order", 0)) < int(b.get("order", 0)))
	return list


# ------------------------------------------------------------------------------------------------ commands

static func _handle_create(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "add quests")
	if not allowed.ok:
		return allowed
	var id := StoryUtil.new_id("quest_", cmd, all(state))
	if not id.ok:
		return id
	var entity := {"id": id.value, "title": "", "summary": "", "scope": "shared", "owners": [], "parties": [], "status": "active",
		"giver": "", "rewards": "", "xp": 0, "notes": "", "objectives": [], "order": all(state).size()}
	var fields := _fields(cmd.payload)
	if not fields.ok:
		return fields
	entity.merge(fields.value, true)
	if String(entity["title"]).is_empty():
		return Result.fail(&"missing", "Give the quest a title first.")
	if String(entity["scope"]) == "personal" and (entity["owners"] as Array).is_empty():
		return Result.fail(&"no_owner", "A personal quest needs at least one player.")
	var objectives: Array = []
	var raw: Variant = cmd.payload.get("objectives", [])
	if raw is Array:
		for o: Variant in raw:
			var text := String(o.get("text", "")) if o is Dictionary else String(o)
			if text.strip_edges().is_empty():
				continue
			objectives.append({"id": "o%d" % (objectives.size() + 1), "text": text.strip_edges().left(300), "state": "open",
				"hidden": bool((o as Dictionary).get("hidden", false)) if o is Dictionary else false})
	entity["objectives"] = objectives.slice(0, MAX_OBJECTIVES)
	return Result.success([StoryUtil.created_spec(CREATED, id.value, entity)])


static func _fields(payload: Dictionary) -> Result:
	var out := {}
	for key: String in ["title", "summary", "rewards", "notes", "giver"]:
		if payload.has(key):
			var t := StoryUtil.text(payload[key], 120 if key == "title" else (48 if key == "giver" else 8000), key, key == "title")
			if not t.ok:
				return t
			out[key] = t.value
	if payload.has("scope"):
		var s := StoryUtil.one_of(payload["scope"], SCOPES, "scope")
		if not s.ok:
			return s
		out["scope"] = s.value
	if payload.has("owners"):
		out["owners"] = StoryUtil.strings(payload["owners"], 16, StoryUtil.MAX_ID)
	if payload.has("parties"):
		out["parties"] = StoryUtil.strings(payload["parties"], 16, StoryUtil.MAX_ID)
	if payload.has("xp"):
		var xp := StoryUtil.whole(payload["xp"], "XP", 0, 1000000)
		if not xp.ok:
			return xp
		out["xp"] = xp.value
	return Result.success(out)


static func _find(state: Dictionary, cmd: Command) -> Dictionary:
	return quest(state, String(cmd.payload.get("id", "")))


static func _handle_edit(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "edit quests")
	if not allowed.ok:
		return allowed
	var q := _find(state, cmd)
	if q.is_empty():
		return Result.fail(&"not_found", "That quest doesn't exist any more.")
	var fields := _fields(cmd.payload)
	if not fields.ok:
		return fields
	var specs := StoryUtil.changed_specs(CHANGED, q["id"], q, fields.value)
	return Result.success(specs) if not specs.is_empty() else Result.fail(&"no_change", "Nothing changed.")


static func _handle_status(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "change a quest's status")
	if not allowed.ok:
		return allowed
	var q := _find(state, cmd)
	if q.is_empty():
		return Result.fail(&"not_found", "That quest doesn't exist any more.")
	var s := StoryUtil.one_of(cmd.payload.get("status"), STATUSES, "status")
	if not s.ok:
		return s
	var specs := StoryUtil.changed_specs(CHANGED, q["id"], q, {"status": s.value})
	if specs.is_empty():
		return Result.fail(&"no_change", "The quest is already %s." % s.value)
	(specs[0]["payload"] as Dictionary)["status"] = s.value
	return Result.success(specs)


static func _handle_add_objective(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "add objectives")
	if not allowed.ok:
		return allowed
	var q := _find(state, cmd)
	if q.is_empty():
		return Result.fail(&"not_found", "That quest doesn't exist any more.")
	var t := StoryUtil.text(cmd.payload.get("text"), 300, "objective", true)
	if not t.ok:
		return t
	var list: Array = (q.get("objectives", []) as Array).duplicate(true)
	if list.size() >= MAX_OBJECTIVES:
		return Result.fail(&"too_many", "A quest can have at most %d objectives." % MAX_OBJECTIVES)
	var n := list.size() + 1
	var taken := list.map(func(o: Dictionary) -> String: return String(o.get("id", "")))
	while taken.has("o%d" % n):
		n += 1
	list.append({"id": "o%d" % n, "text": t.value, "state": "open", "hidden": bool(cmd.payload.get("hidden", false))})
	var specs := StoryUtil.changed_specs(CHANGED, q["id"], q, {"objectives": list})
	(specs[0]["payload"] as Dictionary)["objective"] = {"text": t.value, "state": "added"}
	return Result.success(specs)


## {"id", "objective": "o2", "state"?: open | done | failed, "hidden"?: bool, "text"?: ""}
static func _handle_objective(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "update objectives")
	if not allowed.ok:
		return allowed
	var q := _find(state, cmd)
	if q.is_empty():
		return Result.fail(&"not_found", "That quest doesn't exist any more.")
	var list: Array = (q.get("objectives", []) as Array).duplicate(true)
	var oid := String(cmd.payload.get("objective", ""))
	var target: Dictionary = {}
	for o: Variant in list:
		if String((o as Dictionary).get("id", "")) == oid:
			target = o
	if target.is_empty():
		return Result.fail(&"not_found", "That objective isn't on this quest.")
	if cmd.payload.has("state"):
		var s := StoryUtil.one_of(cmd.payload["state"], OBJECTIVE_STATES, "objective state")
		if not s.ok:
			return s
		target["state"] = s.value
	if cmd.payload.has("hidden"):
		target["hidden"] = bool(cmd.payload["hidden"])
	if cmd.payload.has("text"):
		var t := StoryUtil.text(cmd.payload["text"], 300, "objective", true)
		if not t.ok:
			return t
		target["text"] = t.value
	var specs := StoryUtil.changed_specs(CHANGED, q["id"], q, {"objectives": list})
	if specs.is_empty():
		return Result.fail(&"no_change", "Nothing changed.")
	(specs[0]["payload"] as Dictionary)["objective"] = {"text": target["text"], "state": target["state"], "hidden": target["hidden"]}
	return Result.success(specs)


static func _handle_delete(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "delete quests")
	if not allowed.ok:
		return allowed
	var q := _find(state, cmd)
	if q.is_empty():
		return Result.fail(&"not_found", "That quest doesn't exist any more.")
	return Result.success([StoryUtil.deleted_spec(DELETED, q["id"], q.duplicate(true))])


# ------------------------------------------------------------------------------------------------ reading

static func _describe(e: GameEvent) -> String:
	var title := StoryUtil.name_in(e)
	match e.type:
		CREATED:
			return "New quest: %s" % title
		DELETED:
			return "Deleted the quest \"%s\"" % title
	if e.payload.has("status"):
		var words := {"active": "Reopened", "done": "Completed", "failed": "Failed", "abandoned": "Abandoned"}
		return "%s the quest \"%s\"" % [words.get(String(e.payload["status"]), "Updated"), title]
	if e.payload.has("objective"):
		var o: Dictionary = e.payload["objective"]
		match String(o.get("state", "")):
			"done":
				return "%s: done: %s" % [title, o.get("text", "")]
			"failed":
				return "%s: failed: %s" % [title, o.get("text", "")]
			"added":
				return "%s: new objective: %s" % [title, o.get("text", "")]
		return "%s: updated an objective" % title
	return "Edited the quest \"%s\"" % title


## The quests `viewer` may see: shared ones, their own personal ones, never secret ones; hidden objectives
## and DM notes stripped.
static func project(state: Dictionary, viewer: Dictionary) -> Dictionary:
	var everything := all(state)
	if Vis.is_dm(viewer):
		return everything.duplicate(true)
	var out := {}
	for id: String in everything:
		var q: Dictionary = everything[id]
		if not Vis.can_see(vis_of(q), viewer, state):
			continue
		var copy := q.duplicate(true)
		copy.erase("notes")
		copy["objectives"] = (q.get("objectives", []) as Array).filter(func(o: Dictionary) -> bool: return not bool(o.get("hidden", false))).map(
			func(o: Dictionary) -> Dictionary:
				var c := o.duplicate()
				c.erase("hidden")
				return c)
		out[id] = copy
	return out
