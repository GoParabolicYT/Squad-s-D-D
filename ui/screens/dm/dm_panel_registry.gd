class_name DmPanelRegistry
extends RefCounted
## Every panel the DM command center can show, by id. The Storyteller's own are built in; other phases
## register theirs (DmPanel explains how). The reserved SLOTS show a placeholder until their phase plugs
## a real panel in, so layouts can already place them.

const SLOTS := {
	&"intent_queue": ["Intent queue", "Players' declared actions wait here for your ruling (Phase 6: Declare, Rule, Roll, Resolve)."],
	&"initiative": ["Initiative", "The turn order, with HP and conditions at a glance (Phase 8: The Battle)."],
	&"roll_log": ["Roll log", "Every roll at the table with its breakdown and receipt (Phase 6: Dice)."],
}

static var _entries: Dictionary = {}   # id -> {"title", "factory": Callable}
static var _order: Array[StringName] = []
static var _builtins_done := false


## Adds (or replaces) a panel. `factory` is func() -> DmPanel.
static func register(id: StringName, title: String, factory: Callable) -> void:
	_ensure_builtins()
	_put(id, title, factory)


static func _put(id: StringName, title: String, factory: Callable) -> void:
	if not _entries.has(id):
		_order.append(id)
	_entries[id] = {"title": title, "factory": factory}


static func ids() -> Array[StringName]:
	_ensure_builtins()
	return _order.duplicate()


static func has(id: StringName) -> bool:
	_ensure_builtins()
	return _entries.has(id)


static func title_of(id: StringName) -> String:
	_ensure_builtins()
	return String((_entries.get(id, {}) as Dictionary).get("title", String(id).capitalize()))


static func is_placeholder(id: StringName) -> bool:
	_ensure_builtins()
	return SLOTS.has(id) and bool((_entries.get(id, {}) as Dictionary).get("slot", false))


## A new panel for `id` (null when nothing is registered under it).
static func make(id: StringName) -> DmPanel:
	_ensure_builtins()
	var e: Dictionary = _entries.get(id, {})
	if e.is_empty():
		return null
	var p: Variant = (e["factory"] as Callable).call()
	if not (p is DmPanel):
		return null
	var panel: DmPanel = p
	panel.panel_id = id
	panel.title = String(e["title"])
	return panel


static func _ensure_builtins() -> void:
	if _builtins_done:
		return
	_builtins_done = true
	_put(&"session", "Session", func() -> DmPanel: return SessionPanel.new())
	_put(&"vitals", "Party", func() -> DmPanel: return VitalsPanel.new())
	_put(&"notes", "Notes", func() -> DmPanel: return NotesPanel.new())
	_put(&"npcs", "NPCs", func() -> DmPanel: return NpcPanel.new())
	_put(&"codex", "Codex", func() -> DmPanel: return CodexPanel.new())
	_put(&"quests", "Quests", func() -> DmPanel: return QuestsPanel.new())
	_put(&"handouts", "Handouts", func() -> DmPanel: return HandoutsPanel.new())
	_put(&"shops", "Shops", func() -> DmPanel: return ShopsPanel.new())
	_put(&"influence", "Influence", func() -> DmPanel: return InfluencePanel.new())
	_put(&"clocks", "Clocks", func() -> DmPanel: return ClocksPanel.new())
	_put(&"web", "Faction web", func() -> DmPanel: return FactionWebPanel.new())
	_put(&"calendar", "Calendar", func() -> DmPanel: return CalendarPanel.new())
	_put(&"tables", "Random tables", func() -> DmPanel: return TablesPanel.new())
	_put(&"soundboard", "Soundboard", func() -> DmPanel: return SoundboardPanel.new())
	_put(&"dj", "DJ station", func() -> DmPanel: return DjStationPanel.new())  # mood fader, calm to boss
	_put(&"sfx", "Sound effects", func() -> DmPanel: return SoundEffectsPanel.new())  # doors, swords, arrows...
	_put(&"mysounds", "My sounds", func() -> DmPanel: return CustomSoundsPanel.new())  # the DM's imported sounds
	_put(&"safety", "Safety", func() -> DmPanel: return SafetyPanel.new())
	for id: StringName in SLOTS:
		var info: Array = SLOTS[id]
		_put(id, String(info[0]), func() -> DmPanel: return SlotPanel.new(String(info[0]), String(info[1])))
		(_entries[id] as Dictionary)["slot"] = true
	# Phases that have landed their real panel replace the slot here (same id, so saved layouts keep it).
	_put(&"roll_log", "Roll log", func() -> DmPanel: return RollLogPanel.new())  # Phase 6: dice (D2-SYS-32)
