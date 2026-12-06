class_name AiControl
extends RefCounted
## The DM's say over the monster AI for the fight (D2-AI-01, D2-AI-06): who it plays and how, per creature,
## per group, per kind of monster, or for the whole battle: "auto" (the AI plays it), "suggest" (the AI proposes,
## the DM runs, changes or skips it) or "manual" (no AI: the DM does everything). The battle default is Suggest.
## Plus the pause switch, a profile override per creature, and the morale saves already made this round.
## Heroes are never played by the AI.
##
## DM-only and local (the DM's screen keeps it): it changes nothing in the shared state, so nothing about the
## AI ever reaches a player. to_dict() / load_dict() let a campaign save keep it; store() / restore() keep it
## per fight on the DM's PC (the AI panel does, so a restart mid-fight keeps the modes).

const AUTO := "auto"
const SUGGEST := "suggest"
const MANUAL := "manual"

## "c:<combatant id>" | "g:<group>" | "m:<monster id>" | "all" -> mode
var modes: Dictionary = {}
## combatant id -> profile id the DM picked
var profiles: Dictionary = {}
## combatant id -> {"round": n, "state": "fight" | "flee" | "surrender" | "fade"}
var morale: Dictionary = {}
var paused := false
## End the monster's turn when its plan is done (AI runs it).
var auto_end_turn := true
var step_delay_ms := 900
## Groups whose turn the DM approved this round: "<group>@<round>" -> true
var approved: Dictionary = {}


func _init() -> void:
	step_delay_ms = AiProfiles.step_delay_ms()


## The battle-wide mode (what "all" is set to, else the data's default: Suggest).
func battle_mode() -> String:
	return String(modes.get("all", AiProfiles.default_mode()))


## The mode for a combatant: its own setting, else its group's, else its kind's, else everyone's, else the
## data's default. Player characters are always manual.
func mode_for(c: Dictionary) -> String:
	if c.is_empty() or String(c.get("kind", "")) == "pc" or bool(c.get("lair", false)):
		return MANUAL
	var id := String(c.get("id", ""))
	if modes.has("c:" + id):
		return String(modes["c:" + id])
	var g := String(c.get("group", ""))
	if not g.is_empty() and modes.has("g:" + g):
		return String(modes["g:" + g])
	var mid := AiProfiles.monster_id_of(c)
	if not mid.is_empty() and modes.has("m:" + mid):
		return String(modes["m:" + mid])
	if modes.has("all"):
		return String(modes["all"])
	return AiProfiles.default_mode()


## Sets a mode: `scope` is "c:<id>", "g:<group>", "m:<monster>" or "all" (the battle). The narrowest set
## one wins, so a creature the DM switched by hand keeps its own mode when the battle's changes.
func set_mode(scope: String, new_mode: String) -> Result:
	var mode := MANUAL if new_mode == "off" else new_mode
	if not mode in [AUTO, SUGGEST, MANUAL]:
		return Result.fail(&"bad_mode", "The AI can run a creature, suggest its turn, or leave it to the DM.")
	if scope != "all" and not (scope.begins_with("c:") or scope.begins_with("g:") or scope.begins_with("m:")):
		return Result.fail(&"bad_scope", "Pick a creature, a group, a kind of monster, or all of them.")
	modes[scope] = mode
	return Result.success(mode)


## Drops a narrower setting, so the creature (or group, or kind) follows the battle's mode again.
func clear_mode(scope: String) -> void:
	modes.erase(scope)


## Where `c`'s mode comes from: "creature", "group", "kind" or "battle".
func mode_source(c: Dictionary) -> String:
	if modes.has("c:" + String(c.get("id", ""))):
		return "creature"
	var g := String(c.get("group", ""))
	if not g.is_empty() and modes.has("g:" + g):
		return "group"
	var mid := AiProfiles.monster_id_of(c)
	if not mid.is_empty() and modes.has("m:" + mid):
		return "kind"
	return "battle"


## The narrowest scope that applies to `c` ("g:<group>" for grouped monsters, else "c:<id>").
static func scope_for(c: Dictionary) -> String:
	var g := String(c.get("group", ""))
	return ("g:" + g) if not g.is_empty() else ("c:" + String(c.get("id", "")))


func profile_override(id: String) -> String:
	return String(profiles.get(id, ""))


func set_profile(id: String, profile_id: String) -> void:
	if profile_id.is_empty():
		profiles.erase(id)
	else:
		profiles[id] = profile_id


## The morale outcome already rolled for `id` this round ("" when none).
func morale_for(id: String, round_no: int) -> String:
	var m: Dictionary = morale.get(id, {})
	if int(m.get("round", -1)) != round_no:
		return ""
	return String(m.get("state", ""))


func set_morale(id: String, round_no: int, outcome: String) -> void:
	morale[id] = {"round": round_no, "state": outcome}


## Members of `c`'s group still in the fight, in initiative order (just `c` when it has no group).
static func group_of(state: Dictionary, c: Dictionary) -> Array[String]:
	var out: Array[String] = []
	var g := String(c.get("group", ""))
	if g.is_empty():
		out.append(String(c.get("id", "")))
		return out
	for m: Dictionary in CombatState.in_order(state):
		if String(m.get("group", "")) == g and not CombatState.is_defeated(state, m):
			out.append(String(m["id"]))
	return out


func approve_group(group: String, round_no: int) -> void:
	approved["%s@%d" % [group, round_no]] = true


func group_approved(group: String, round_no: int) -> bool:
	return not group.is_empty() and approved.has("%s@%d" % [group, round_no])


## A stable seed for one creature's turn: the fight, the round and the creature (so a re-plan of the same
## turn gives the same plan, and "Another idea" adds `nudge`).
static func seed_for(state: Dictionary, id: String, nudge: int = 0) -> int:
	var root := CombatState.root(state)
	return absi(("%s|%d|%s|%d" % [root.get("id", ""), CombatState.round_number(state), id, nudge]).hash())


func to_dict() -> Dictionary:
	return {"modes": modes.duplicate(), "profiles": profiles.duplicate(), "auto_end_turn": auto_end_turn, "step_delay_ms": step_delay_ms}


## How many fights the DM's PC remembers the AI settings of (newest kept).
const KEEP_FIGHTS := 8


## Keeps these settings for fight `fight_id` in the JSON file at `path` (the DM's PC: a restart mid-fight
## brings them back with restore()). Players never get the file.
func store(path: String, fight_id: String) -> void:
	if path.is_empty() or fight_id.is_empty():
		return
	var doc := _read_json(path)
	var fights: Dictionary = doc.get("fights", {}) if doc.get("fights") is Dictionary else {}
	var order: Array = doc.get("order", []) if doc.get("order") is Array else []
	fights[fight_id] = to_dict()
	order.erase(fight_id)
	order.append(fight_id)
	while order.size() > KEEP_FIGHTS:
		fights.erase(order.pop_front())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"fights": fights, "order": order}, "\t"))
		f.close()


## Loads what store() kept for fight `fight_id`. False (and nothing changes) when there's nothing for it.
func restore(path: String, fight_id: String) -> bool:
	if path.is_empty() or fight_id.is_empty():
		return false
	var fights: Variant = _read_json(path).get("fights", {})
	if not (fights is Dictionary) or not ((fights as Dictionary).get(fight_id) is Dictionary):
		return false
	load_dict((fights as Dictionary)[fight_id])
	return true


static func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var v: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return v if v is Dictionary else {}


func load_dict(d: Dictionary) -> void:
	modes = (d.get("modes", {}) as Dictionary).duplicate() if d.get("modes") is Dictionary else {}
	profiles = (d.get("profiles", {}) as Dictionary).duplicate() if d.get("profiles") is Dictionary else {}
	auto_end_turn = bool(d.get("auto_end_turn", true))
	step_delay_ms = clampi(int(d.get("step_delay_ms", step_delay_ms)), 0, 10000)
