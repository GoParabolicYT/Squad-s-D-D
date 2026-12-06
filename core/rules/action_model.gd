class_name ActionModel
extends RefCounted
## The action model (Phase 4.7): the action economy of a turn, the standard actions of each ruleset, and
## limited uses that recharge (short rest, long rest, dawn, a turn, or a d6 roll like "Recharge 5-6").
##
## Everything is plain Dictionaries in and out (no hidden state), so it fits the event-sourced Store: a
## reducer keeps the returned Dictionary. Functions that can be refused return a Result whose value is the
## new Dictionary, and whose message says why in plain English.
##
##   var turn := ActionModel.new_turn(30)
##   var r := ActionModel.spend(turn, "bonus_action")   # r.value: the turn with the bonus action used
##   var surge := ActionModel.make_uses(1, "short_rest")
##   surge = ActionModel.use(surge).value
##   surge = ActionModel.rest(surge, "short_rest")       # back to 1
##   ActionModel.uses_for_feature(feature, refs)        # {max, used, recharge}; "unlimited": true at Rages "unlimited"

const ECONOMY := ["action", "bonus_action", "reaction", "movement", "object_interaction"]
const ECONOMY_LABELS := {"action": "action", "bonus_action": "bonus action", "reaction": "reaction", "movement": "movement", "object_interaction": "free object interaction"}
const UNLIMITED := 999  ## remaining() of an "unlimited" resource
const RECHARGES: Array[String] = ["short_rest", "long_rest", "dawn", "turn", "round", "recharge_roll", "never"]

const ACTIONS_2014: Array[Dictionary] = [
	{"id": "attack", "name": "Attack", "summary": "Make one melee or ranged attack (more with Extra Attack)."},
	{"id": "cast_a_spell", "name": "Cast a Spell", "summary": "Cast a spell with a casting time of 1 action."},
	{"id": "dash", "name": "Dash", "summary": "Gain extra movement equal to your speed this turn."},
	{"id": "disengage", "name": "Disengage", "summary": "Your movement doesn't provoke opportunity attacks this turn."},
	{"id": "dodge", "name": "Dodge", "summary": "Until your next turn, attacks against you have disadvantage (if you can see the attacker) and you make Dex saves with advantage."},
	{"id": "help", "name": "Help", "summary": "Give an ally advantage on their next ability check, or on their next attack against a creature within 5 feet of you."},
	{"id": "hide", "name": "Hide", "summary": "Make a Dexterity (Stealth) check to hide."},
	{"id": "ready", "name": "Ready", "summary": "Choose a trigger and an action (or spell) to take as a reaction when it happens."},
	{"id": "search", "name": "Search", "summary": "Devote your attention to finding something: a Wisdom (Perception) or Intelligence (Investigation) check."},
	{"id": "use_an_object", "name": "Use an Object", "summary": "Interact with a second object, or use one that takes an action."},
]
const ACTIONS_2024: Array[Dictionary] = [
	{"id": "attack", "name": "Attack", "summary": "Attack with a weapon or an Unarmed Strike."},
	{"id": "dash", "name": "Dash", "summary": "For the rest of the turn, gain extra movement equal to your speed."},
	{"id": "disengage", "name": "Disengage", "summary": "Your movement doesn't provoke opportunity attacks for the rest of the turn."},
	{"id": "dodge", "name": "Dodge", "summary": "Until your next turn, attacks against you have disadvantage and you have advantage on Dex saves."},
	{"id": "help", "name": "Help", "summary": "Help another creature's ability check or attack roll, or administer first aid."},
	{"id": "hide", "name": "Hide", "summary": "Make a DC 15 Dexterity (Stealth) check; on a success you have the Invisible condition."},
	{"id": "influence", "name": "Influence", "summary": "Urge a monster to do something with a Charisma or Wisdom (Animal Handling) check."},
	{"id": "magic", "name": "Magic", "summary": "Cast a spell, use a magic item, or use a magical feature."},
	{"id": "ready", "name": "Ready", "summary": "Prepare to take an action in response to a trigger you define."},
	{"id": "search", "name": "Search", "summary": "Make a Wisdom check to discern something that isn't obvious."},
	{"id": "study", "name": "Study", "summary": "Make an Intelligence check to study your memory, a book, a clue or another source of knowledge."},
	{"id": "utilize", "name": "Utilize", "summary": "Use a nonmagical object."},
]


# ------------------------------------------------------------------------------------------------ turns

## A fresh turn: one action, one bonus action, one reaction, `speed` feet of movement, one free object
## interaction. `extra` adds to any of them (Action Surge: {"action": 1}).
static func new_turn(speed: int, extra: Dictionary = {}) -> Dictionary:
	var t := {"action": 1, "bonus_action": 1, "reaction": 1, "movement": speed, "object_interaction": 1, "attacks_left": 0}
	for k: Variant in extra:
		t[String(k)] = int(t.get(String(k), 0)) + int(extra[k])
	return t


## Spends part of the turn. Refused, with the reason, when it's already used up.
static func spend(turn: Dictionary, what: String, amount: int = 1) -> Result:
	if not turn.has(what):
		return Result.fail(&"unknown", "There's no '%s' in a turn." % what)
	var left := int(turn[what])
	if left < amount:
		if what == "movement":
			return Result.fail(&"no_movement", "You only have %d feet of movement left this turn." % left)
		return Result.fail(&"used", "You've already used your %s this turn." % ECONOMY_LABELS.get(what, what))
	var out := turn.duplicate()
	out[what] = left - amount
	return Result.success(out)


## Takes the Attack action: spends the action and leaves `attacks_per_action` attacks to make.
static func take_attack_action(turn: Dictionary, attacks_per_action: int) -> Result:
	var r := spend(turn, "action")
	if not r.ok:
		return r
	var out: Dictionary = r.value
	out["attacks_left"] = int(out.get("attacks_left", 0)) + attacks_per_action
	return Result.success(out)


## One attack of an Attack action already taken.
static func make_attack(turn: Dictionary) -> Result:
	if int(turn.get("attacks_left", 0)) <= 0:
		return Result.fail(&"no_attacks", "You have no attacks left: take the Attack action first.")
	var out := turn.duplicate()
	out["attacks_left"] = int(out["attacks_left"]) - 1
	return Result.success(out)


## The standard actions everyone has, for the ruleset's action list.
static func standard_actions(ruleset: Ruleset = null) -> Array[Dictionary]:
	if ruleset != null and String(ruleset.value("action_list")) == "2024":
		return ACTIONS_2024
	return ACTIONS_2014


# ------------------------------------------------------------------------------------------------ limited uses

## A limited-use resource: {"max", "used", "recharge"} (+ "recharge_on" for d6 recharges: 5 means "5-6").
static func make_uses(max_uses: int, recharge: String, recharge_on: int = 0) -> Dictionary:
	var r := {"max": maxi(0, max_uses), "used": 0, "recharge": recharge if RECHARGES.has(recharge) else "long_rest"}
	if recharge == "recharge_roll":
		r["recharge_on"] = clampi(recharge_on, 1, 6)
	return r


## The resource for a monster action's "recharge" text ("5-6", "6", "short_rest") or "uses" ({count, per}).
static func uses_for_action(action: Dictionary) -> Dictionary:
	if action.has("recharge"):
		var text := String(action["recharge"])
		if text == "short_rest" or text == "long_rest":
			return make_uses(1, text)
		return make_uses(1, "recharge_roll", int(text.get_slice("-", 0)))
	if action.has("uses"):
		var u: Dictionary = action["uses"]
		var per := String(u.get("per", "day"))
		return make_uses(int(u.get("count", 1)), "dawn" if per == "day" else per)
	return {}


## The resource for a class feature with "uses" ({"count": 1 or "@cha.mod", "recharge": "short_rest"}).
## `refs` are the character's formula references (CharacterRules' "refs").
static func uses_for_feature(feature: Dictionary, refs: Dictionary) -> Dictionary:
	if not feature.has("uses"):
		return {}
	var u: Dictionary = feature["uses"]
	var count: Variant = u.get("count", 1)
	var n := 1
	if typeof(count) == TYPE_STRING:
		if _is_unlimited(String(count), refs):
			var free := make_uses(0, String(u.get("recharge", "long_rest")))
			free["unlimited"] = true  # e.g. a 20th-level barbarian's Rages column
			return free
		var r := Formula.evaluate(String(count), refs)
		n = int(r.value) if r.ok else 1
	else:
		n = int(count)
	return make_uses(maxi(1, n), String(u.get("recharge", "long_rest")))


## True for "unlimited", or a reference like "@barbarian.rages" whose value is "unlimited".
static func _is_unlimited(text: String, refs: Dictionary) -> bool:
	var t := text.strip_edges()
	if t.to_lower() == "unlimited":
		return true
	if not t.begins_with("@"):
		return false
	var node: Variant = refs
	for part: String in t.substr(1).split("."):
		if not (node is Dictionary and (node as Dictionary).has(part)):
			return false
		node = (node as Dictionary)[part]
	return node is String and String(node).to_lower() == "unlimited"


## Uses left; UNLIMITED for a resource marked "unlimited".
static func remaining(res: Dictionary) -> int:
	if bool(res.get("unlimited", false)):
		return UNLIMITED
	return maxi(0, int(res.get("max", 0)) - int(res.get("used", 0)))


static func use(res: Dictionary, n: int = 1) -> Result:
	var left := remaining(res)
	if left < n:
		var why := "It recharges on a %s." % _recharge_words(res)
		return Result.fail(&"no_uses", ("No uses left. %s" % why) if left == 0 else ("Only %d use%s left. %s" % [left, "" if left == 1 else "s", why]))
	var out := res.duplicate()
	out["used"] = int(res.get("used", 0)) + n
	return Result.success(out)


## After a rest or time passing: "short_rest", "long_rest", "dawn", "turn" (start of the creature's turn) or
## "round". A long rest also restores short-rest uses; a new turn also restores per-round ones.
static func rest(res: Dictionary, kind: String) -> Dictionary:
	var recharge := String(res.get("recharge", ""))
	var restores := false
	match kind:
		"short_rest":
			restores = recharge == "short_rest"
		"long_rest":
			restores = recharge == "short_rest" or recharge == "long_rest"
		"dawn":
			restores = recharge == "dawn"
		"turn":
			restores = recharge == "turn" or recharge == "round"
		"round":
			restores = recharge == "round"
	if not restores:
		return res
	var out := res.duplicate()
	out["used"] = 0
	return out


## A recharge roll at the start of the monster's turn: a d6 of at least "recharge_on" restores it.
static func recharge_roll(res: Dictionary, d6: int) -> Dictionary:
	if String(res.get("recharge", "")) != "recharge_roll" or remaining(res) > 0:
		return res
	if d6 >= int(res.get("recharge_on", 6)):
		var out := res.duplicate()
		out["used"] = 0
		return out
	return res


static func _recharge_words(res: Dictionary) -> String:
	match String(res.get("recharge", "")):
		"short_rest":
			return "short or long rest"
		"long_rest":
			return "long rest"
		"dawn":
			return "new dawn"
		"turn":
			return "new turn"
		"round":
			return "new round"
		"recharge_roll":
			var on := int(res.get("recharge_on", 6))
			return "d6 roll of %s" % ("6" if on >= 6 else "%d-6" % on)
	return "rest"
