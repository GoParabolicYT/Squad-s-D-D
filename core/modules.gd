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
	# Phase 7: maps, tokens, walls, doors, lights, props (TableModule registers Token/Wall/Prop too).
	TableModule.register(reg)
	# Interiors: places, portals (doors, stairs, trapdoors), where each hero is, follow-the-turn and DM focus.
	# It sets the table's active map and views, so it registers after TableModule.
	InteriorModule.register(reg)
	# Phase 5: characters (sheets, inventory, HP, level-up, rests; DM catch-up and start-over).
	CharacterModule.register(reg)
	# Phase 8: the battle (initiative, attacks, saves, conditions, death, rewind). It uses Table and
	# Character commands, so it registers after them. Players see it through CombatModule.project.
	CombatModule.register(reg)
	# Phase 7 world + Phase 9 overland travel: the party on the overland map (travel, pace, pings, DM reveals of places and routes).
	OverlandModule.register(reg)
	# DM powers: live world effects (synced casts), weather, time of day and the sky cycles, hazard zones, the enemy
	# spawner. It acts on maps, tokens and combatants, so it registers last.
	PowersModule.register(reg)
	# The table's sound for everyone (the DM's soundboard picks and one-shot cues; game/audio).
	AudioTableModule.register(reg)
	# The sealed campaign models every player's PC fetches in the background (core/release, ModelShare).
	ModelPrefetchModule.register(reg)
	return reg


static func initial_state() -> Dictionary:
	var state := {"format": 1}
	CounterModule.initial(state)
	ChatModule.initial(state)
	PresenceModule.initial(state)
	StoryModules.initial_all(state)
	TableModule.initial(state)
	InteriorModule.initial(state)
	CharacterModule.initial(state)
	CombatModule.initial(state)
	OverlandModule.initial(state)
	PowersModule.initial(state)
	AudioTableModule.initial(state)
	ModelPrefetchModule.initial(state)
	return state
