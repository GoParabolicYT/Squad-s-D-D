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
## Built from allow-lists (the *_FIELDS constants): a new field stays hidden from players until it is named.
## The net firewall (core/net/visibility.gd) finds it as CombatModule.project(); CombatModule.project_event()
## passes public log lines through and turns everything else into a placeholder plus a fresh projection.

const ROOTS: Array[String] = [CombatState.ROOT]

# Allow-lists: a player gets only the fields named here, so a field added later stays hidden until it is
# named. Anything else (a stat block, uses, the initiative roll's breakdown, the DM's intent) never leaves.
const ROOT_FIELDS: Array[String] = ["active", "ended", "id", "name", "round", "settings"]
## Any visible combatant (the initiative number only when monsters' rolls aren't hidden).
const PUBLIC_FIELDS: Array[String] = ["id", "kind", "name", "group", "delayed", "dead", "lair", "token", "character", "owner", "surprised",
	"object", "out", "ally", "phase", "form", "rides", "ridden_by", "controlled"]  # "object": a door or crate to break (D3-SYS-05); "out": yielded or rung out of a bout (D4-SYS-17);
#   "ally": a monster or NPC on the heroes' side (D6-SYS-03); "phase": a boss's phase, announced when it changes (D7-SYS-08);
#   "form": the shape it has taken (D7-SYS-23), announced when it changes; "rides" / "ridden_by" / "controlled":
#   who's mounted on what (D7-SYS-09)
## A PC, or a creature the viewer plays: theirs (or the party's) to know.
const OWN_FIELDS: Array[String] = ["init", "init_text", "tiebreak", "dex", "ac", "ac_text", "speed", "hp", "hp_visible", "economy", "ready",
	"concentration", "stats", "monster", "stat", "uses", "legendary", "legendary_resist", "knock_out"]
const LOG_FIELDS: Array[String] = ["id", "kind", "text", "round", "tx", "detail"]  # "detail": the public breakdown (never "dm_detail")
const LOG_REFS: Array[String] = ["actor", "target"]
const FX_FIELDS: Array[String] = ["kind", "damage_type", "amount", "condition", "action_id", "ranged", "spell", "vfx", "radius_ft", "length_ft", "width_ft",
	"crit", "resisted", "immune", "vulnerable", "parts", "absorbed"]  # "amounts" {id: n} is filtered by who's visible
const PROMPT_FIELDS: Array[String] = ["id", "kind", "target", "dc", "text", "timer"]
const TIMER_FIELDS: Array[String] = ["id", "target", "condition", "kind", "rounds", "save", "skip", "source"]


static func is_dm(viewer: Dictionary) -> bool:
	return String(viewer.get("role", "player")) in ["dm", "co_dm"]


static func project(state: Dictionary, viewer: Dictionary) -> Dictionary:
	var root := CombatState.root(state)
	if is_dm(viewer):
		return root.duplicate(true)
	var me := String(viewer.get("id", ""))
	var out := _pick(root, ROOT_FIELDS)
	var all := CombatState.combatants(state)
	var visible := {}
	for id: Variant in all:
		if not bool((all[id] as Dictionary).get("hidden", false)):
			visible[String(id)] = true
	var shown := {}
	var rolls_hidden := bool(CombatState.setting(state, "hide_monster_rolls"))
	for id: Variant in all:
		if visible.has(String(id)):
			shown[String(id)] = _combatant_for(state, all[id] as Dictionary, me, rolls_hidden)
	out["combatants"] = shown
	var order: Array = []
	for id: Variant in CombatState.order(state):
		if visible.has(String(id)):
			order.append(String(id))
	out["order"] = order
	var cur := CombatState.current_id(state)
	out["current"] = cur if visible.has(cur) else ""
	out["turn"] = order.find(cur) if visible.has(cur) else -1
	var log: Array = []
	for e: Variant in CombatState.log_entries(state):
		var line := log_line_for(e, visible)
		if not line.is_empty():
			log.append(line)
	out["log"] = log
	var prompts := {}
	var all_prompts := CombatState.prompts(state)
	for pid: Variant in all_prompts:
		var p: Dictionary = all_prompts[pid]
		var target := String(p.get("target", ""))
		if visible.has(target) and not me.is_empty() and String((all[target] as Dictionary).get("owner", "")) == me:
			prompts[String(pid)] = _pick(p, PROMPT_FIELDS)
	out["prompts"] = prompts
	var timers := {}
	var all_timers: Variant = root.get("timers", {})
	if all_timers is Dictionary:
		for tid: Variant in all_timers:
			var t: Dictionary = (all_timers as Dictionary)[tid]
			if not visible.has(String(t.get("target", ""))):
				continue
			var tt := _pick(t, TIMER_FIELDS)
			if visible.has(String(t.get("who", ""))):
				tt["who"] = String(t["who"])
			timers[String(tid)] = tt
	out["timers"] = timers
	out["chase"] = _chase_for(state, visible, me)
	return out


## The chase (D2-SYS-61) as a player sees it: the rows of the creatures they can see, each with its distance
## and side; Dashes used only for the heroes and whatever they play. {} when there's no chase.
static func _chase_for(state: Dictionary, visible: Dictionary, me: String) -> Dictionary:
	var rows: Variant = CombatChase.chase(state).get("rows")
	if not (rows is Dictionary) or (rows as Dictionary).is_empty():
		return {}
	var out := {}
	var all := CombatState.combatants(state)
	for id: Variant in rows:
		if not visible.has(String(id)) or not ((rows as Dictionary)[id] is Dictionary):
			continue
		var r: Dictionary = (rows as Dictionary)[id]
		var c: Dictionary = all.get(id, {})
		var row := {"ft": int(r.get("ft", 0)), "side": String(r.get("side", ""))}
		if String(c.get("kind", "")) == "pc" or (not me.is_empty() and String(c.get("owner", "")) == me):
			row["dashes"] = int(r.get("dashes", 0))
		out[String(id)] = row
	return {"rows": out} if not out.is_empty() else {}


## A state change's rows ([path, before, after], as CombatModule.CHANGED carries them) as `viewer` may receive
## them: the same allow-lists as project(), sent as a small delta instead of a fresh snapshot (a turn change
## used to resync every player). Each row becomes the viewer's projection of what it touched: the combatant
## (or null when it just went into hiding), their prompts, the timers; every change also carries the root's
## small fields (round, order, whose turn) as the viewer sees them. Befores are never sent. null when the
## whole fight is replaced (starting one, or undoing that): the viewer then needs a snapshot.
static func project_rows(state: Dictionary, viewer: Dictionary, rows: Array) -> Variant:
	var me := String(viewer.get("id", ""))
	var all := CombatState.combatants(state)
	var visible := {}
	for id: Variant in all:
		if not bool((all[id] as Dictionary).get("hidden", false)):
			visible[String(id)] = true
	var rolls_hidden := bool(CombatState.setting(state, "hide_monster_rolls"))
	var out: Array = []
	var seen := {}
	for r: Variant in rows:
		if not (r is Array) or (r as Array).size() < 3:
			continue
		var path := str((r as Array)[0])
		if path.is_empty():
			return null
		var keys := path.split("/", false)
		var head := keys[0]
		match head:
			"combatants":
				if keys.size() < 2:
					return null
				var cid := keys[1]
				if seen.has("c:" + cid):
					continue
				seen["c:" + cid] = true
				if visible.has(cid):
					out.append(["combatants/" + cid, null, _combatant_for(state, all[cid] as Dictionary, me, rolls_hidden)])
				elif keys.size() == 2 or (keys.size() == 3 and keys[2] == "hidden"):
					out.append(["combatants/" + cid, null, null])  # it left the fight or went into hiding
			"prompts", "timers", "log", "chase":
				seen[head] = true
	var root := CombatState.root(state)
	if seen.has("prompts"):
		var prompts := {}
		var all_prompts := CombatState.prompts(state)
		for pid: Variant in all_prompts:
			var p: Dictionary = all_prompts[pid]
			var target := String(p.get("target", ""))
			if visible.has(target) and not me.is_empty() and String((all[target] as Dictionary).get("owner", "")) == me:
				prompts[String(pid)] = _pick(p, PROMPT_FIELDS)
		out.append(["prompts", null, prompts])
	if seen.has("timers"):
		var timers := {}
		var all_timers: Variant = root.get("timers", {})
		if all_timers is Dictionary:
			for tid: Variant in all_timers:
				var t: Dictionary = (all_timers as Dictionary)[tid]
				if not visible.has(String(t.get("target", ""))):
					continue
				var tt := _pick(t, TIMER_FIELDS)
				if visible.has(String(t.get("who", ""))):
					tt["who"] = String(t["who"])
				timers[String(tid)] = tt
		out.append(["timers", null, timers])
	if seen.has("log"):
		var log: Array = []
		for e: Variant in CombatState.log_entries(state):
			var line := log_line_for(e, visible)
			if not line.is_empty():
				log.append(line)
		out.append(["log", null, log])
	if seen.has("chase"):
		out.append(["chase", null, _chase_for(state, visible, me)])
	# The root's small fields, as project() makes them.
	for k: String in ROOT_FIELDS:
		if root.has(k):
			out.append([k, null, _copy(root[k])])
	var order: Array = []
	for id: Variant in CombatState.order(state):
		if visible.has(String(id)):
			order.append(String(id))
	out.append(["order", null, order])
	var cur := CombatState.current_id(state)
	out.append(["current", null, cur if visible.has(cur) else ""])
	out.append(["turn", null, order.find(cur) if visible.has(cur) else -1])
	return out


## A log line as a player may see it ({} when they may not see it at all). `visible`: ids of the
## combatants they can see.
static func log_line_for(e: Variant, visible: Dictionary) -> Dictionary:
	if not (e is Dictionary):
		return {}
	var ed: Dictionary = e
	if bool(ed.get("secret", false)) or String(ed.get("text", "")).is_empty():
		return {}
	var out := _pick(ed, LOG_FIELDS)
	for k: String in LOG_REFS:
		if visible.has(String(ed.get(k, ""))):
			out[k] = String(ed[k])
	var fx: Variant = ed.get("fx")
	if fx is Dictionary:
		var f := _pick(fx as Dictionary, FX_FIELDS)
		for k: String in ["target", "attacker"]:
			if visible.has(String((fx as Dictionary).get(k, ""))):
				f[k] = String((fx as Dictionary)[k])
		var ts: Variant = (fx as Dictionary).get("targets")
		if ts is Array:
			var keep: Array = []
			for t: Variant in ts:
				if visible.has(String(t)):
					keep.append(String(t))
			f["targets"] = keep
		var am: Variant = (fx as Dictionary).get("amounts")
		if am is Dictionary:
			var shown := {}
			for k: Variant in am:
				if visible.has(String(k)):
					shown[String(k)] = int((am as Dictionary)[k])
			f["amounts"] = shown
		out["fx"] = f
	return out


## A combatant as a player sees it: theirs (or a PC) in full; anyone else's public fields, plus its AC and
## HP when the DM shows them, its look (size and type) and whether it has fallen.
static func _combatant_for(state: Dictionary, c: Dictionary, me: String, rolls_hidden: bool) -> Dictionary:
	var out := _pick(c, PUBLIC_FIELDS)
	# Turn states (dodging, disengaged, helped, hidden) by name only: never a Stealth total.
	if c.get("states") is Dictionary and not (c["states"] as Dictionary).is_empty():
		var sts := {}
		for k: Variant in c["states"]:
			sts[String(k)] = {}
		out["states"] = sts
	var pc := String(c.get("kind", "")) == "pc"
	var mine := not me.is_empty() and String(c.get("owner", "")) == me
	if pc or mine:
		out.merge(_pick(c, OWN_FIELDS), true)
		# Who holds it (its Escape button needs the grappler or the escape DC), unless that grappler is hidden.
		var by: Variant = c.get("grappled_by")
		if by is Dictionary and not bool(CombatState.combatant(state, String((by as Dictionary).get("id", ""))).get("hidden", false)):
			out["grappled_by"] = _copy(by)
		return out
	if not rolls_hidden:
		out["init"] = int(c.get("init", 0))
	if not bool(c.get("ac_hidden", false)) and c.has("ac"):
		out["ac"] = int(c["ac"])
	var vis := String(c.get("hp_visible", "dm"))
	if vis == "all" or vis == "party":
		out["hp_visible"] = vis
		if c.has("hp"):
			out["hp"] = _copy(c["hp"])
	var st: Variant = c.get("stat", {})
	if st is Dictionary and not (st as Dictionary).is_empty():
		out["look"] = {"size": String((st as Dictionary).get("size", "")), "creature_type": String((st as Dictionary).get("creature_type", ""))}
	if CombatState.is_defeated(state, c):
		out["down"] = true  # the table saw it fall, even when its HP is hidden
	return out


static func _pick(d: Dictionary, fields: Array[String]) -> Dictionary:
	var out := {}
	for k: String in fields:
		if d.has(k):
			out[k] = _copy(d[k])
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
		elif beaten and c.get("stat") is Dictionary and not bool(c.get("ally", false)):
			xp += MonsterStats.xp(c["stat"])
		rows.append({"id": String(c["id"]), "name": String(c.get("name", "")), "kind": String(c.get("kind", "")),
			"dealt": int(st.get("dealt", 0)), "taken": int(st.get("taken", 0)), "crits": int(st.get("crits", 0)),
			"downed": int(st.get("downed", 0)), "defeated": beaten})
	return {"rounds": CombatState.round_number(state), "xp": xp, "party_size": party, "xp_each": floori(xp / float(maxi(party, 1))), "rows": rows}
