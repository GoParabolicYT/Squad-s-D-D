class_name TrapModule
extends RefCounted
## Traps on the battle map (D3-SYS-01): the DM hides a trap on a square (a pit, a snare, a dart plate), with
## the DCs to spot and disarm it and what it does. A trap is unseen by players until someone spots it (the DM
## marks who, after a passive Perception or a search) or it goes off. Stepping on an armed trap springs it:
## the DM's table sees it at once and confirms the damage. Traps are items in the map's "traps" collection,
## so they're saved, synced and undoable like the rest of the map.
##
## A trap: {id, x, y (cell centre), label, dc_spot, dc_disarm, fall_ft (0 = no fall), damage (dice text the DM
## rolls, e.g. "1d6"), prone (bool), armed (bool), secret (bool: unseen by players until spotted or sprung),
## spotted_by [actor ids, "*" = everyone], sprung (bool)}, plus what the host's spoiler filter reads
## (core/net/visibility.gd): "hidden" (no player gets it at all) and "vis" ({"players": [...]}: only those do).
##
##   table.trap.set      {map, trap}                       DM: place one
##   table.trap.update   {map, id, patch}                  DM: DCs, effect, armed, hidden
##   table.trap.spot     {map, id, actor}                  DM: that player now sees it ("*" = everyone)
##   table.trap.spring   {map, id, token?, damage?: int}   DM: it goes off (the token falls prone, takes damage)
##   table.trap.disarm   {map, id}                         DM: disarmed (after a thieves' tools check)
##   table.trap.delete   {map, id}                         DM

const SET := &"table.trap.set"
const UPDATE := &"table.trap.update"
const SPOT := &"table.trap.spot"
const SPRING := &"table.trap.spring"
const DISARM := &"table.trap.disarm"
const DELETE := &"table.trap.delete"
const COLL := "traps"
const NOTICE_CELLS := 2.0   # how close a hero comes before the DM is told to check passive Perception

const KINDS := {
	"pit": {"label": "Pit trap", "dc_spot": 12, "dc_disarm": 12, "fall_ft": 10, "damage": "1d6", "prone": true},
	"spiked_pit": {"label": "Spiked pit", "dc_spot": 13, "dc_disarm": 13, "fall_ft": 10, "damage": "1d6+2d10", "prone": true},
	"snare": {"label": "Snare", "dc_spot": 11, "dc_disarm": 11, "fall_ft": 0, "damage": "", "prone": true},
	"darts": {"label": "Poison darts", "dc_spot": 15, "dc_disarm": 15, "fall_ft": 0, "damage": "1d4+2d10 poison", "prone": false},
}


static func register(reg: ActionRegistry) -> void:
	reg.command(SET, _handle_set)
	reg.command(UPDATE, _handle_update)
	reg.command(SPOT, _handle_spot)
	reg.command(SPRING, _handle_spring)
	reg.command(DISARM, _handle_disarm)
	reg.command(DELETE, _handle_delete)


static func traps(map: Dictionary) -> Dictionary:
	return TableData.items(map, COLL)


## Can this viewer see the trap? The DM always; a player once it went off, the DM revealed it, or they spotted it.
static func visible_to(trap: Dictionary, actor: String, is_dm: bool) -> bool:
	if is_dm or bool(trap.get("sprung", false)) or not bool(trap.get("secret", true)):
		return true
	var by: Array = trap.get("spotted_by", [])
	return by.has(actor) or by.has("*")


## The armed traps a path steps on (cells; in the order they're reached).
static func on_path(map: Dictionary, path: Array) -> Array[String]:
	var out: Array[String] = []
	var all := traps(map)
	for v: Variant in path:
		var p: Vector2 = v if v is Vector2 else TableData.vec(v)
		for id: Variant in all:
			var t: Dictionary = all[id]
			if not bool(t.get("armed", true)) or out.has(String(id)):
				continue
			var c := Vector2(float(t.get("x", 0.0)), float(t.get("y", 0.0)))
			if absf(p.x - c.x) < 0.5 and absf(p.y - c.y) < 0.5:
				out.append(String(id))
	return out


## Hidden armed traps within NOTICE_CELLS of a token that its owner hasn't spotted (for the DM's passive
## Perception prompt).
static func near(map: Dictionary, tok: Dictionary) -> Array[String]:
	var out: Array[String] = []
	var p := TableData.token_pos(tok)
	var owner := String(tok.get("owner", ""))
	var all := traps(map)
	for id: Variant in all:
		var t: Dictionary = all[id]
		if not bool(t.get("armed", true)) or visible_to(t, owner, false):
			continue
		if p.distance_to(Vector2(float(t.get("x", 0.0)), float(t.get("y", 0.0)))) <= NOTICE_CELLS + 0.01:
			out.append(String(id))
	out.sort()
	return out


## The trap on a square ("" when none).
static func at(map: Dictionary, p: Vector2) -> String:
	var all := traps(map)
	for id: Variant in all:
		var t: Dictionary = all[id]
		if absf(p.x - float(t.get("x", 0.0))) < 0.5 and absf(p.y - float(t.get("y", 0.0))) < 0.5:
			return String(id)
	return ""


## What the trap does, for the DM: "falls 10 ft: 1d6, prone".
static func effect_text(t: Dictionary) -> String:
	var bits := PackedStringArray()
	if int(t.get("fall_ft", 0)) > 0:
		bits.append("falls %d ft" % int(t["fall_ft"]))
	if not String(t.get("damage", "")).is_empty():
		bits.append(String(t["damage"]))
	if bool(t.get("prone", false)):
		bits.append("prone")
	return ", ".join(bits) if not bits.is_empty() else "no effect set"


static func sanitize(raw: Dictionary, id: String, map: Dictionary) -> Result:
	var kind: Dictionary = KINDS.get(String(raw.get("kind", "pit")), KINDS["pit"])
	var p := TableModule.point(raw.get("at", [raw.get("x"), raw.get("y")]))
	if not TableModule.on_map(map, p, 0.0):
		return Result.fail(&"off_map", "Put the trap on the map.")
	p = Vector2(floorf(p.x) + 0.5, floorf(p.y) + 0.5)
	var by: Array = []
	if raw.get("spotted_by") is Array:
		for a: Variant in raw["spotted_by"]:
			var s := TableModule.text(a, 64)
			if not s.is_empty() and not by.has(s):
				by.append(s)
	var out := {"id": id, "x": p.x, "y": p.y, "label": TableModule.text(raw.get("label"), 64, String(kind["label"])),
		"dc_spot": int(TableModule.number(raw.get("dc_spot"), float(kind["dc_spot"]), 1.0, 40.0)),
		"dc_disarm": int(TableModule.number(raw.get("dc_disarm"), float(kind["dc_disarm"]), 1.0, 40.0)),
		"fall_ft": int(TableModule.number(raw.get("fall_ft"), float(kind["fall_ft"]), 0.0, 500.0)),
		"damage": TableModule.text(raw.get("damage"), 48, String(kind["damage"])),
		"prone": bool(raw.get("prone", kind["prone"])), "armed": bool(raw.get("armed", true)),
		"secret": bool(raw.get("secret", true)), "spotted_by": by, "sprung": bool(raw.get("sprung", false))}
	return Result.success(with_reach(out))


## Sets the fields the host's spoiler filter reads from who may know about the trap: a secret, unspotted trap
## never leaves the DM's PC ("hidden"); a spotted one goes only to its spotters ("vis").
static func with_reach(t: Dictionary) -> Dictionary:
	var out := t.duplicate(true)
	var by: Array = out.get("spotted_by", [])
	var open := bool(out.get("sprung", false)) or not bool(out.get("secret", true)) or by.has("*")
	out["hidden"] = not open and by.is_empty()
	if open or by.is_empty():
		out.erase("vis")
	else:
		out["vis"] = {"players": by.duplicate()}
	return out


# ------------------------------------------------------------------------------------------------ handlers

static func _dm_map(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM handles traps.")
	return TableModule.map_or_fail(state, cmd.payload)


static func _trap(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var found := _dm_map(state, cmd, ctx)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var it := TableModule.item_or_fail(m, COLL, String(cmd.payload.get("id", "")))
	if not it.ok:
		return it
	return Result.success({"map": m, "trap": it.value})


static func _handle_set(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var found := _dm_map(state, cmd, ctx)
	if not found.ok:
		return found
	var m: Dictionary = found.value
	var raw: Dictionary = cmd.payload.get("trap", {}) if cmd.payload.get("trap") is Dictionary else {}
	var clean := sanitize(raw, TableModule.new_id("trap_", cmd, 0, raw.get("id"), traps(m)), m)
	if not clean.ok:
		return clean
	return Result.success([TableModule.added(String(m["id"]), COLL, clean.value)])


static func _change(state: Dictionary, cmd: Command, ctx: CommandContext, after: Dictionary, nothing: String) -> Result:
	var r := _trap(state, cmd, ctx)
	if not r.ok:
		return r
	var m: Dictionary = r.value["map"]
	var t: Dictionary = r.value["trap"]
	var spec := TableModule.changed(String(m["id"]), COLL, t, after)
	if spec.is_empty():
		return Result.fail(&"no_change", nothing)
	return Result.success([spec])


static func _handle_update(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var r := _trap(state, cmd, ctx)
	if not r.ok:
		return r
	var m: Dictionary = r.value["map"]
	var merged := (r.value["trap"] as Dictionary).duplicate(true)
	merged.merge(cmd.payload.get("patch", {}) if cmd.payload.get("patch") is Dictionary else {}, true)
	var clean := sanitize(merged, String(merged["id"]), m)
	if not clean.ok:
		return clean
	var after: Dictionary = clean.value
	if not after.has("vis"):
		after["vis"] = null
	return _change(state, cmd, ctx, after, "Nothing about the trap would change.")


static func _handle_spot(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var r := _trap(state, cmd, ctx)
	if not r.ok:
		return r
	var who := TableModule.text(cmd.payload.get("actor"), 64, "*")
	var t: Dictionary = (r.value["trap"] as Dictionary).duplicate(true)
	var by: Array = (t.get("spotted_by", []) as Array).duplicate()
	if not by.has(who):
		by.append(who)
	t["spotted_by"] = by
	return _change(state, cmd, ctx, _reach_fields(with_reach(t)), "They've already spotted it.")


static func _handle_spring(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var r := _trap(state, cmd, ctx)
	if not r.ok:
		return r
	var m: Dictionary = r.value["map"]
	var t: Dictionary = r.value["trap"]
	var mid := String(m["id"])
	var specs: Array = []
	var sprung := t.duplicate(true)
	sprung["sprung"] = true
	sprung["armed"] = false
	var ch := TableModule.changed(mid, COLL, t, _reach_fields(with_reach(sprung)))
	if not ch.is_empty():
		specs.append(ch)
	var tid := String(cmd.payload.get("token", ""))
	if not tid.is_empty():
		var tok := TableData.item(m, "tokens", tid)
		if tok.is_empty():
			return Result.fail(&"not_found", "That token isn't on this map.")
		var after := {}
		if bool(t.get("prone", false)):
			var conds: Array = (tok.get("conditions", []) as Array).duplicate()
			if not conds.has("prone"):
				conds.append("prone")
				after["conditions"] = conds
		var dmg := int(TableModule.number(cmd.payload.get("damage"), 0.0, 0.0, 9999.0))
		var hp: Dictionary = tok.get("hp", {}) if tok.get("hp") is Dictionary else {}
		if dmg > 0 and int(hp.get("max", 0)) > 0:
			var h := hp.duplicate()
			var temp := int(h.get("temp", 0))
			var through := maxi(dmg - temp, 0)
			h["temp"] = maxi(temp - dmg, 0)
			h["cur"] = maxi(int(h.get("cur", 0)) - through, 0)
			after["hp"] = h
		var tch := TableModule.changed(mid, "tokens", tok, after)
		if not tch.is_empty():
			specs.append(tch)
	if specs.is_empty():
		return Result.fail(&"no_change", "It has already gone off.")
	return Result.success(specs)


## The fields a change touches: the trap's own plus its reach fields ("vis" set to null when it's dropped).
static func _reach_fields(t: Dictionary) -> Dictionary:
	var out := {}
	for k: String in ["spotted_by", "sprung", "armed", "secret", "hidden"]:
		if t.has(k):
			out[k] = t[k]
	out["vis"] = t.get("vis", null)
	return out


static func _handle_disarm(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	return _change(state, cmd, ctx, {"armed": false}, "It's already disarmed.")


static func _handle_delete(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var r := _trap(state, cmd, ctx)
	if not r.ok:
		return r
	return Result.success([TableModule.removed(String((r.value["map"] as Dictionary)["id"]), COLL, r.value["trap"])])
