extends RefCounted
## Shared setup for the battle tests (not a test itself): a table with the map, character and combat modules,
## sample characters, SRD monsters only, and scripted dice.

const DM := CommandContext.DM
const PLAYER := CommandContext.PLAYER


static func registry() -> ActionRegistry:
	var reg := ActionRegistry.new()
	TableModule.register(reg)
	CharacterModule.register(reg)
	CombatModule.register(reg)
	return reg


static func store() -> StateStore:
	var state := {"format": 1}
	TableModule.initial(state)
	CharacterModule.initial(state)
	CombatModule.initial(state)
	return StateStore.new(registry(), state)


static func run(s: StateStore, type: StringName, payload: Dictionary = {}, actor: String = "dm", role: StringName = DM) -> Result:
	return s.dispatch(Command.create(type, payload, actor), CommandContext.new(actor, role, 1000))


static func undo(s: StateStore) -> Result:
	return run(s, StateStore.UNDO)


## A fighter 3 (AC 16 in chain mail, 28 HP, Dex 12) owned by `owner`. Returns the character id.
static func pc(s: StateStore, char_name: String = "Test Fighter", owner: String = "p1", extra: Dictionary = {}) -> String:
	var sheet := {
		"name": char_name, "species": "human", "background": "acolyte",
		"abilities": {"str": 16, "dex": 12, "con": 14, "int": 10, "wis": 12, "cha": 8},
		"classes": [{"id": "fighter", "level": 3}],
		"proficiencies": {"skills": ["athletics", "perception"]},
		"inventory": [{"uid": "itm_a", "item": "chain_mail", "equipped": true}, {"uid": "itm_b", "item": "longsword", "equipped": true}],
		"currency": {"gp": 10},
	}
	sheet.merge(extra, true)
	var id := Ids.make("chr_")
	var r := run(s, CharacterModule.CREATE, {"record": {"sheet": sheet}, "new_id": id, "owner": owner})
	assert(r.ok, "creating a test character failed: %s" % r.message)
	return id


static func map(s: StateStore) -> void:
	var r := run(s, TableModule.MAP_CREATE, {"id": "m", "name": "Test map", "cols": 12, "rows": 12, "ambient": "bright"})
	assert(r.ok, r.message)


static func token(s: StateStore, id: String, at: Array, extra: Dictionary = {}) -> void:
	var t := {"id": id, "name": id.capitalize(), "at": at}
	t.merge(extra, true)
	var r := run(s, TokenModule.CREATE, {"map": "m", "token": t})
	assert(r.ok, r.message)


## Starts a fight with fixed initiatives (no dice). `specs` as CombatModule.START takes them.
static func start(s: StateStore, specs: Array) -> Result:
	return run(s, CombatModule.START, {"combatants": specs})


static func runner(s: StateStore, faces: Array[int] = []) -> CombatRunner:
	var send := func(type: StringName, payload: Dictionary) -> Result: return run(s, type, payload)
	var read := func() -> Dictionary: return s.state
	return CombatRunner.new(CombatDice.scripted(faces), read, send)


## The combatant called `combatant_name` ({} when none).
static func named(s: StateStore, combatant_name: String) -> Dictionary:
	for c: Variant in CombatState.combatants(s.state).values():
		if String((c as Dictionary).get("name", "")) == combatant_name:
			return c
	return {}


static func id_of(s: StateStore, combatant_name: String) -> String:
	return String(named(s, combatant_name).get("id", ""))


static func hp(s: StateStore, combatant_name: String) -> Dictionary:
	return CombatState.hp(s.state, named(s, combatant_name))


static func current_name(s: StateStore) -> String:
	return String(CombatState.current(s.state).get("name", ""))


static func last_log(s: StateStore) -> Dictionary:
	var l := CombatState.log_entries(s.state)
	return l.back() if not l.is_empty() else {}


## Every log line of a kind, oldest first.
static func log_of(s: StateStore, kind: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e: Variant in CombatState.log_entries(s.state):
		if String((e as Dictionary).get("kind", "")) == kind:
			out.append(e)
	return out


## A roll as the DM's screen would send it, without dice: a d20 attack or save showing `natural` + `bonus`.
static func d20(natural: int, bonus: int = 0, source: StringName = &"attack", crit_from: int = 20) -> Dictionary:
	var req := RollRequest.new(source, "test", "1d20")
	req.add_modifier("bonus", bonus)
	req.crit_range = crit_from
	return (RollResult.resolve(req, ScriptedDiceSource.new([natural])).value as RollResult).to_dict()


## A damage roll of `formula` showing `faces`, of `type`, optionally as a critical hit.
static func damage(formula: String, faces: Array[int], type: String, critical: bool = false) -> Dictionary:
	var req := RollRequest.new(&"damage", "test damage", formula)
	req.damage_type = type
	req.critical = critical
	return (RollResult.resolve(req, ScriptedDiceSource.new(faces)).value as RollResult).to_dict()
