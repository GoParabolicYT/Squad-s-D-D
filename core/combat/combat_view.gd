class_name CombatView
extends RefCounted
## What each person may see of the battle (the spoiler firewall's part for Phase 8), and the after-fight
## summary.
##
## project(state, viewer) is state["combat"] as `viewer` ({"id": actor, "role": "dm" | "co_dm" | "player" |
## "spectator"}) may see it. The DM gets everything. A player never gets:
##   - combatants the DM hasn't revealed (they vanish from the order too, and their turn shows as "someone");
##   - a monster's AC when it is hidden, its HP unless its hp_visible allows, its stat block, limited uses,
##     legendary counters, initiative roll, concentration, or the DM's "knock out" intent;
##   - hidden log lines, or the DM's version of any line (the hidden rolls, ACs and HP live there);
##   - prompts that aren't about their own characters.
## Players' copies of the raw combat events must be replaced by this projection (CombatModule.is_combat_event).

const ROOTS: Array[String] = [CombatState.ROOT]
const MONSTER_SECRETS: Array[String] = ["stat", "uses", "legendary", "legendary_resist", "init_text", "concentration", "knock_out", "monster"]


static func is_dm(viewer: Dictionary) -> bool:
	return String(viewer.get("role", "player")) in ["dm", "co_dm"]


static func project(state: Dictionary, viewer: Dictionary) -> Dictionary:
	var root := CombatState.root(state)
	if is_dm(viewer):
		return root.duplicate(true)
	var me := String(viewer.get("id", ""))
	var out := {}
	for k: Variant in root:
		if not (String(k) in ["combatants", "order", "turn", "log", "prompts", "timers"]):
			out[k] = _copy(root[k])
	var shown := {}
	var hidden_ids := {}
	var all := CombatState.combatants(state)
	for id: Variant in all:
		var c: Dictionary = all[id]
		if bool(c.get("hidden", false)):
			hidden_ids[String(id)] = true
			continue
		shown[id] = _combatant_for(c, me)
	out["combatants"] = shown
	var order: Array = []
	for id: Variant in CombatState.order(state):
		if not hidden_ids.has(String(id)):
			order.append(String(id))
	out["order"] = order
	var cur := CombatState.current_id(state)
	out["current"] = cur if not hidden_ids.has(cur) else ""
	out["turn"] = order.find(cur) if not cur.is_empty() else -1
	var log: Array = []
	for e: Variant in CombatState.log_entries(state):
		var ed: Dictionary = e
		if bool(ed.get("secret", false)) or String(ed.get("text", "")).is_empty():
			continue
		var copy := {}
		for k: Variant in ed:
			if not (String(k) in ["dm", "hidden_roll"]):
				copy[k] = _copy(ed[k])
		log.append(copy)
	out["log"] = log
	var prompts := {}
	var all_prompts := CombatState.prompts(state)
	for pid: Variant in all_prompts:
		var p: Dictionary = all_prompts[pid]
		var target: Dictionary = all.get(String(p.get("target", "")), {})
		if not target.is_empty() and not bool(target.get("hidden", false)) and not me.is_empty() and String(target.get("owner", "")) == me:
			prompts[pid] = p.duplicate(true)
	out["prompts"] = prompts
	var timers := {}
	var all_timers: Variant = CombatState.root(state).get("timers", {})
	if all_timers is Dictionary:
		for tid: Variant in all_timers:
			var t: Dictionary = (all_timers as Dictionary)[tid]
			if not hidden_ids.has(String(t.get("target", ""))):
				timers[tid] = t.duplicate(true)
	out["timers"] = timers
	return out


static func _combatant_for(c: Dictionary, me: String) -> Dictionary:
	var out := c.duplicate(true)
	var pc := String(c.get("kind", "")) == "pc"
	var mine := not me.is_empty() and String(c.get("owner", "")) == me
	if pc or mine:
		return out
	for k: String in MONSTER_SECRETS:
		out.erase(k)
	if bool(c.get("ac_hidden", false)):
		out.erase("ac")
		out.erase("ac_text")
	var vis := String(c.get("hp_visible", "dm"))
	if not (vis == "all" or vis == "party"):
		out.erase("hp")
	var st: Dictionary = c.get("stat", {})
	if not st.is_empty():
		out["look"] = {"size": String(st.get("size", "")), "creature_type": String(st.get("creature_type", ""))}
	return out


static func _copy(v: Variant) -> Variant:
	if v is Dictionary:
		return (v as Dictionary).duplicate(true)
	if v is Array:
		return (v as Array).duplicate(true)
	return v


## The table state with state["combat"] replaced by the viewer's projection (other roots untouched).
static func state_for(state: Dictionary, viewer: Dictionary) -> Dictionary:
	if is_dm(viewer):
		return state
	var out := state.duplicate(false)
	out[CombatState.ROOT] = project(state, viewer)
	return out


# ------------------------------------------------------------------------------------------------ summary

## The after-fight summary: rounds, XP for the monsters beaten (2014: shared by the party), and per combatant
## the damage dealt and taken, critical hits and creatures downed.
## {"rounds", "xp", "xp_each", "party_size", "rows": [{"id", "name", "kind", "dealt", "taken", "crits", "downed", "defeated"}]}
static func summary(state: Dictionary) -> Dictionary:
	var rows: Array[Dictionary] = []
	var xp := 0
	var party := 0
	for c: Dictionary in CombatState.in_order(state):
		var st: Dictionary = c.get("stats", {})
		var beaten := CombatState.is_defeated(state, c)
		if String(c.get("kind", "")) == "pc":
			party += 1
		elif beaten and c.get("stat") is Dictionary:
			xp += MonsterStats.xp(c["stat"])
		rows.append({"id": String(c["id"]), "name": String(c.get("name", "")), "kind": String(c.get("kind", "")),
			"dealt": int(st.get("dealt", 0)), "taken": int(st.get("taken", 0)), "crits": int(st.get("crits", 0)),
			"downed": int(st.get("downed", 0)), "defeated": beaten})
	return {"rounds": CombatState.round_number(state), "xp": xp, "party_size": party, "xp_each": floori(xp / float(maxi(party, 1))), "rows": rows}
