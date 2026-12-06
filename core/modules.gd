class_name Modules
extends RefCounted
## Every feature module, in one place. A module adds its commands and events to the registry and its
## starting data to a new table's state. Later phases add maps, tokens, initiative and characters here.


static func registry() -> ActionRegistry:
	var reg := ActionRegistry.new()
	CounterModule.register(reg)
	return reg


static func initial_state() -> Dictionary:
	var state := {"format": 1}
	CounterModule.initial(state)
	return state
