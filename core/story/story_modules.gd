class_name StoryModules
extends RefCounted
## Phase 9, The Storyteller, in one place for core/modules.gd: the codex, NPCs, handouts, quests, notes, shops,
## Tracks, the calendar, random tables and the session lifecycle.
##
##   Modules.registry():      StoryModules.register_all(reg)
##   Modules.initial_state(): StoryModules.initial_all(state)
##
## The spoiler firewall (core/net/visibility.gd) uses project(): the state subtrees listed in ROOTS as one
## player may see them. Story events themselves are DM-only: send players the re-projected subtree when a
## path under ROOTS changes instead of the raw event (see is_story_event).

const ROOTS: Array[String] = ["story", "tracks", "calendar", "tables", "session"]
const EVENT_PREFIXES: Array[String] = ["story.", "tracks.", "calendar.", "tables.", "session."]


static func register_all(reg: ActionRegistry) -> void:
	CodexModule.register(reg)
	NpcModule.register(reg)
	HandoutModule.register(reg)
	QuestModule.register(reg)
	NotesModule.register(reg)
	ShopModule.register(reg)
	TrackModule.register(reg)
	CalendarModule.register(reg)
	RandomTableModule.register(reg)
	SessionModule.register(reg)


static func initial_all(state: Dictionary) -> void:
	CodexModule.initial(state)
	NpcModule.initial(state)
	HandoutModule.initial(state)
	QuestModule.initial(state)
	NotesModule.initial(state)
	ShopModule.initial(state)
	TrackModule.initial(state)
	CalendarModule.initial(state)
	RandomTableModule.initial(state)
	SessionModule.initial(state)


## Is this one of the Storyteller's events (whose raw payload may hold secrets)?
static func is_story_event(e: GameEvent) -> bool:
	var t := String(e.type)
	for p in EVENT_PREFIXES:
		if t.begins_with(p):
			return true
	return false


## Who a player is at the table, from the session roster: {"id", "role", "party", "character", "languages"}.
static func viewer_for(state: Dictionary, player_id: String) -> Dictionary:
	return Vis.viewer_for(state, player_id)


## The Storyteller's part of the state as `viewer` may see it. The DM gets a copy of everything; a player
## gets only what has been revealed to them (no DM notes, secret sections, hidden tracks, true names...).
static func project(state: Dictionary, viewer: Dictionary) -> Dictionary:
	if Vis.is_dm(viewer):
		var all := {}
		for root in ROOTS:
			if state.has(root):
				all[root] = (state[root] as Dictionary).duplicate(true) if state[root] is Dictionary else state[root]
		return all
	return {
		"story": {
			"codex": CodexModule.project(state, viewer),
			"npcs": NpcModule.project(state, viewer),
			"handouts": HandoutModule.project(state, viewer),
			"quests": QuestModule.project(state, viewer),
			"notes": NotesModule.project(state, viewer),
			"shops": ShopModule.project(state, viewer),
		},
		"tracks": TrackModule.project(state, viewer),
		"calendar": CalendarModule.project(state, viewer),
		"tables": RandomTableModule.project(state, viewer),
		"session": SessionModule.project(state, viewer),
	}
