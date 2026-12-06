class_name CombatReactions
extends RefCounted
## Phase 6.7 in battle, on the DM's PC: when a token's move lets a HERO make an opportunity attack, whoever
## controls that hero right now (its player, a stand-in, or the DM piloting it: TableLobby.controllers_of)
## gets a reaction prompt (TurnDesk.ask_reaction). "Use it" makes the attack through the combat runner,
## spending the reaction, with the table's one dice host. Monsters' opportunity attacks stay with the DM
## (the combat screen's toast).
##
## Kept for the table's lifetime next to the HostSession (NetService). Everything it connects is a method
## Callable, so it makes no reference cycle with the store, the desk or the lobby.

const SECONDS := 20

var store: StateStore
var desk: TurnDesk
var lobby: TableLobby
var runner: CombatRunner
## The battle's dice on the DM's PC (the table's one dice host): NetService logs every roll they make.
var dice: CombatDice
var clock: Callable = func() -> int: return int(Time.get_unix_time_from_system() * 1000.0)

var _pending: Dictionary = {}  # reaction prompt id -> {"attacker", "target", "text"}


func _init(source: StateStore, turn_desk: TurnDesk, table_lobby: TableLobby, dice_host: DiceHost) -> void:
	store = source
	desk = turn_desk
	lobby = table_lobby
	dice = CombatDice.new(dice_host)
	runner = CombatRunner.new(dice, _read, _send)
	store.events_applied.connect(_on_events)
	desk.reaction_answered.connect(_on_answered)


## The opportunity attacks a move provokes from heroes, each offered to the hero's controller.
## Returns the prompt ids (tests).
func offer_for_move(payload: Dictionary) -> PackedStringArray:
	var ids := PackedStringArray()
	var state := store.state
	for op: Dictionary in CombatReach.for_move_event(state, payload):
		var a := CombatState.combatant(state, String(op["attacker"]))
		var chr := str(a.get("character", ""))
		if chr.is_empty():
			continue  # a monster or an NPC: the DM's toast handles it
		var hero := CharacterModule.hero_seat(CharacterModule.record(state, chr))
		var actor := _controller(hero)
		var id := desk.ask_reaction(actor, "opportunity_attack", {"attacker": op["attacker"], "target": op["target"], "hero": hero,
			"text": String(op["text"]).get_slice(":", 0) + ": opportunity attack?"}, SECONDS)
		if not id.is_empty():
			_pending[id] = op
			ids.append(id)
	return ids


func _on_events(events: Array[GameEvent]) -> void:
	if not CombatState.is_active(store.state):
		return
	for e in events:
		if e.type == TokenModule.MOVED and not e.is_undo() and not e.is_redo():
			offer_for_move(e.payload)


func _on_answered(prompt_id: String, _actor: String, choice: StringName, _trigger: Dictionary) -> void:
	if not _pending.has(prompt_id):
		return
	var op: Dictionary = _pending[prompt_id]
	_pending.erase(prompt_id)
	if choice != &"use":
		return
	var state := store.state
	var a := CombatState.combatant(state, String(op["attacker"]))
	for act: Dictionary in CombatRunner.actions_for(state, a):
		var atk: Dictionary = act.get("attack", {})
		if not atk.is_empty() and String(atk.get("kind", "melee")).begins_with("melee"):
			runner.attack(String(op["attacker"]), String(op["target"]), act, {"spend": "reaction"})
			return


## Who answers for a hero: its player or stand-in when there is one, otherwise the DM (piloting it).
func _controller(hero: String) -> String:
	if hero.is_empty():
		return HostSession.DM_ACTOR
	for actor in lobby.controllers_of(hero):
		if actor != HostSession.DM_ACTOR and not TableLobby.is_dm_role(lobby.person(_client_of(actor)).get("role", "")):
			return actor
	return HostSession.DM_ACTOR


func _client_of(actor: String) -> String:
	for p in lobby.people():
		if String(p["actor"]) == actor:
			return String(p["client_id"])
	return ""


func _read() -> Dictionary:
	return store.state


func _send(type: StringName, payload: Dictionary) -> Result:
	return store.dispatch(Command.create(type, payload), CommandContext.new(HostSession.DM_ACTOR, CommandContext.DM, int(clock.call())))
