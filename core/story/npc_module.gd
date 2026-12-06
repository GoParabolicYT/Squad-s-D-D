class_name NpcModule
extends RefCounted
## The NPC manager (Phase 9.4): who the DM's people are, how they sound, what they think of each PC, and
## what the players know about them.
##
## state["story"]["npcs"][id] = {
##   "id", "true_name", "known_as", "role", "location", "faction", "tags": [..],
##   "portrait": "", "model": "", "stat_block": "<compendium id>", "stat_note": "", "voice": "", "notes": "",
##   "codex": "<codex page id>", "alive": true, "talking_points": "" (DM), "secret": "" (DM only, never projected),
##   "attitudes": {character_id: "friendly" | "indifferent" | "hostile"},
##   "vis":          who knows this person exists (they see "known as"),
##   "name_vis":     who knows the true name,
##   "attitude_vis": who may see the NPC's attitude toward their own character
## }
## "Spawn as token" lives on the tabletop: token_spec() is what the DM screen hands it.

const CREATE := &"story.npc.create"
const EDIT := &"story.npc.edit"
const ATTITUDE := &"story.npc.attitude"
const REVEAL := &"story.npc.reveal"
const HIDE := &"story.npc.hide"
const DELETE := &"story.npc.delete"

const CREATED := &"story.npc.created"
const CHANGED := &"story.npc.changed"
const DELETED := &"story.npc.deleted"

const ROOT := "story/npcs"
const ATTITUDES: Array[String] = ["friendly", "indifferent", "hostile"]
const REVEALABLE := {"exists": "vis", "name": "name_vis", "attitudes": "attitude_vis"}
const TEXT_FIELDS := {"true_name": 120, "known_as": 120, "role": 120, "location": 120, "faction": 48, "portrait": 300, "model": 300,
	"stat_block": 120, "stat_note": 4000, "voice": 4000, "notes": 20000, "codex": 48, "talking_points": 4000, "secret": 4000}
## The fields the DM edits in the NPC form (EDIT accepts any of TEXT_FIELDS, "tags" and "alive").
const FORM_FIELDS: Array[String] = ["true_name", "known_as", "role", "location", "faction", "voice", "talking_points", "notes", "secret",
	"stat_block", "stat_note", "portrait", "model", "codex"]


static func register(reg: ActionRegistry) -> void:
	reg.command(CREATE, _handle_create)
	reg.command(EDIT, _handle_edit)
	reg.command(ATTITUDE, _handle_attitude)
	reg.command(REVEAL, _handle_reveal)
	reg.command(HIDE, _handle_hide)
	reg.command(DELETE, _handle_delete)
	StoryUtil.register_collection(reg, CREATED, CHANGED, DELETED, ROOT, _describe)


static func initial(state: Dictionary) -> void:
	var story: Dictionary = state.get_or_add("story", {})
	story["npcs"] = {}


static func all(state: Dictionary) -> Dictionary:
	return StoryUtil.dict_at(state, ROOT)


static func npc(state: Dictionary, id: String) -> Dictionary:
	return StoryUtil.dict_at(state, ROOT + "/" + id)


## The name the table uses: the alias when there is one.
static func display_name(n: Dictionary) -> String:
	var alias := String(n.get("known_as", ""))
	return alias if not alias.is_empty() else String(n.get("true_name", "Someone"))


## What the tabletop needs to put this NPC on the map (the DM screen passes it to the spawn callable).
static func token_spec(n: Dictionary) -> Dictionary:
	return {"npc": n.get("id", ""), "name": display_name(n), "portrait": n.get("portrait", ""), "model": n.get("model", ""),
		"stat_block": n.get("stat_block", ""), "hidden": Vis.is_hidden(n.get("vis"))}


# ------------------------------------------------------------------------------------------------ commands

static func _handle_create(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "add NPCs")
	if not allowed.ok:
		return allowed
	if String(cmd.payload.get("true_name", "")).strip_edges().is_empty() and String(cmd.payload.get("known_as", "")).strip_edges().is_empty():
		return Result.fail(&"missing", "Give the NPC a name first.")
	var id := StoryUtil.new_id("npc_", cmd, all(state))
	if not id.ok:
		return id
	var entity := {"id": id.value, "true_name": "", "known_as": "", "role": "", "location": "", "faction": "", "tags": [],
		"portrait": "", "model": "", "stat_block": "", "stat_note": "", "voice": "", "notes": "", "codex": "", "alive": true,
		"talking_points": "", "secret": "", "attitudes": {}, "vis": Vis.dm_only(), "name_vis": Vis.dm_only(), "attitude_vis": Vis.dm_only()}
	var fields := _fields(cmd.payload)
	if not fields.ok:
		return fields
	entity.merge(fields.value, true)
	# One name means the table knows them by their real name; the DM sets "known as" for a disguise or alias.
	if String(entity["true_name"]).is_empty():
		entity["true_name"] = entity["known_as"]
	if String(entity["known_as"]).is_empty():
		entity["known_as"] = entity["true_name"]
	return Result.success([StoryUtil.created_spec(CREATED, id.value, entity)])


static func _fields(payload: Dictionary) -> Result:
	var out := {}
	for key: String in TEXT_FIELDS:
		if payload.has(key):
			var t := StoryUtil.text(payload[key], int(TEXT_FIELDS[key]), key.replace("_", " "))
			if not t.ok:
				return t
			out[key] = t.value
	if payload.has("tags"):
		out["tags"] = StoryUtil.strings(payload["tags"], 32, 40)
	if payload.has("alive"):
		out["alive"] = bool(payload["alive"])
	return Result.success(out)


static func _handle_edit(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "edit NPCs")
	if not allowed.ok:
		return allowed
	var n := npc(state, String(cmd.payload.get("id", "")))
	if n.is_empty():
		return Result.fail(&"not_found", "That NPC doesn't exist any more.")
	var fields := _fields(cmd.payload)
	if not fields.ok:
		return fields
	var specs := StoryUtil.changed_specs(CHANGED, n["id"], n, fields.value, display_name(n))
	return Result.success(specs) if not specs.is_empty() else Result.fail(&"no_change", "Nothing changed.")


## {"id", "character", "attitude": friendly | indifferent | hostile | "" (clear)}
static func _handle_attitude(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "change an NPC's attitude")
	if not allowed.ok:
		return allowed
	var n := npc(state, String(cmd.payload.get("id", "")))
	if n.is_empty():
		return Result.fail(&"not_found", "That NPC doesn't exist any more.")
	var who := String(cmd.payload.get("character", ""))
	if not StoryUtil.is_id(who):
		return Result.fail(&"bad_character", "Choose which character this attitude is toward.")
	var attitude := String(cmd.payload.get("attitude", ""))
	if not attitude.is_empty() and not ATTITUDES.has(attitude):
		return Result.fail(&"bad_attitude", "An attitude is friendly, indifferent or hostile.")
	var specs := StoryUtil.changed_specs(CHANGED, n["id"], n, {"attitudes/" + who: attitude if not attitude.is_empty() else null}, display_name(n))
	if specs.is_empty():
		return Result.fail(&"no_change", "That's already their attitude.")
	(specs[0]["payload"] as Dictionary)["attitude"] = {"character": who, "to": attitude}
	return Result.success(specs)


## {"id", "what": "exists" | "name" | "attitudes", "to": <Vis rule>}. Revealing the true name also reveals
## that the person exists.
static func _handle_reveal(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	return _change_vis(state, cmd, ctx, true)


static func _handle_hide(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	return _change_vis(state, cmd, ctx, false)


static func _change_vis(state: Dictionary, cmd: Command, ctx: CommandContext, reveal: bool) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "reveal or hide NPCs")
	if not allowed.ok:
		return allowed
	var n := npc(state, String(cmd.payload.get("id", "")))
	if n.is_empty():
		return Result.fail(&"not_found", "That NPC doesn't exist any more.")
	var what := String(cmd.payload.get("what", "exists"))
	if not REVEALABLE.has(what):
		return Result.fail(&"bad_choice", "Choose what to reveal: that they exist, their true name, or their attitudes.")
	var who: Variant = cmd.payload.get("to", cmd.payload.get("from", Vis.everyone()))
	if not Vis.is_valid(who):
		return Result.fail(&"bad_audience", "Choose who should see it: everyone, a party, or chosen players.")
	var key: String = REVEALABLE[what]
	var changes := {key: Vis.widen(n.get(key), who) if reveal else Vis.narrow(n.get(key), who)}
	if reveal and key != "vis":
		changes["vis"] = Vis.widen(n.get("vis"), who)
	elif not reveal and key == "vis":
		for other: String in ["name_vis", "attitude_vis"]:
			changes[other] = Vis.narrow(n.get(other), who)
	var specs := StoryUtil.changed_specs(CHANGED, n["id"], n, changes, display_name(n))
	if specs.is_empty():
		return Result.fail(&"no_change", "They can already see that." if reveal else "They already can't see that.")
	(specs[0]["payload"] as Dictionary)["reveal"] = reveal
	(specs[0]["payload"] as Dictionary)["what"] = what
	return Result.success(specs)


static func _handle_delete(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "delete NPCs")
	if not allowed.ok:
		return allowed
	var n := npc(state, String(cmd.payload.get("id", "")))
	if n.is_empty():
		return Result.fail(&"not_found", "That NPC doesn't exist any more.")
	var payload := n.duplicate(true)
	payload["title"] = display_name(n)
	return Result.success([StoryUtil.deleted_spec(DELETED, n["id"], payload)])


# ------------------------------------------------------------------------------------------------ reading

static func _describe(e: GameEvent) -> String:
	var entity: Variant = e.payload.get("entity")
	var who := display_name(entity) if entity is Dictionary else String(e.payload.get("name", "an NPC"))
	match e.type:
		CREATED:
			return "Added the NPC %s" % who
		DELETED:
			return "Removed the NPC %s" % who
	if e.payload.has("attitude"):
		var a: Dictionary = e.payload["attitude"]
		var to := String(a.get("to", ""))
		return ("%s is now %s toward %s" % [who, to, a.get("character", "")]) if not to.is_empty() else "Cleared %s's attitude" % who
	if e.payload.has("reveal"):
		var what := String(e.payload.get("what", "exists"))
		var noun := {"exists": "", "name": "'s true name", "attitudes": "'s attitudes"}.get(what, "") as String
		return ("Revealed %s%s" if bool(e.payload["reveal"]) else "Hid %s%s") % [who, noun]
	return "Edited the NPC %s" % who


## NPCs as `viewer` may see them: only people they know of, under the name they know, with no stat block,
## voice or DM notes, and only the attitude toward their own character (when the DM has shown attitudes).
static func project(state: Dictionary, viewer: Dictionary) -> Dictionary:
	var everyone := all(state)
	if Vis.is_dm(viewer):
		return everyone.duplicate(true)
	var out := {}
	var mine := String(viewer.get("character", viewer.get("id", "")))
	for id: String in everyone:
		var n: Dictionary = everyone[id]
		if not Vis.can_see(n.get("vis"), viewer, state):
			continue
		var knows_name := Vis.can_see(n.get("name_vis"), viewer, state)
		var shown := {"id": id, "known_as": n.get("known_as", ""), "role": n.get("role", ""), "portrait": n.get("portrait", ""),
			"model": n.get("model", ""), "alive": n.get("alive", true)}
		var alias := String(n.get("known_as", ""))
		if knows_name:
			shown["name"] = String(n.get("true_name", ""))
			shown["true_name"] = n.get("true_name", "")
		else:
			shown["name"] = alias if not alias.is_empty() else "Unknown person"
		var page := String(n.get("codex", ""))
		if not page.is_empty() and Vis.can_see(Vis.if_known(page), viewer, state):
			shown["codex"] = page
		if Vis.can_see(n.get("attitude_vis"), viewer, state):
			var att: Dictionary = n.get("attitudes", {})
			var me := String(viewer.get("id", ""))
			if att.has(me):
				shown["attitude"] = att[me]  # the DM screen keys attitudes by roster player
			elif att.has(mine):
				shown["attitude"] = att[mine]
		out[id] = shown
	return out
