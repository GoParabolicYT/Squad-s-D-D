class_name Modules
extends RefCounted
## Every feature module, in one place. A module adds its commands and events to the registry and its
## starting data to a new table's state. Later phases add maps, tokens, initiative and characters here.
##
## Only the orchestrator edits this file (docs/data/ownership.json): a stream reports the lines it needs,
## and they go in when that stream's work is integrated and tested.


static func registry() -> ActionRegistry:
	var reg := ActionRegistry.new()
	CounterModule.register(reg)
	# Phase 3: chat and presence. Chat's /r rolls switch to the core/dice host when Phase 6 lands.
	ChatModule.register(reg)
	PresenceModule.register(reg)
	# Phase 9: codex, NPCs, handouts, quests, notes, tracks, calendar, random tables, session tools.
	StoryModules.register_all(reg)
	return reg


static func initial_state() -> Dictionary:
	var state := {"format": 1}
	CounterModule.initial(state)
	ChatModule.initial(state)
	PresenceModule.initial(state)
	StoryModules.initial_all(state)
	return state
