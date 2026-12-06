class_name SheetCore
extends RefCounted
## The sheet screens' one door into core/character (the heroes stream): every command name and payload the
## party screen, the sheet and the XP dialog send, the XP maths, and who may edit what. Nothing here
## changes state by itself: it builds commands for SheetLink.send, so every edit is undoable, synced to the
## whole table and checked by core's permissions.
##
## Newer commands (XP awards, milestone grants, exhaustion, overrides, confirmations) are used when the
## table's registry has them and fall back to older ones when it doesn't, so a renamed command is a
## one-line change here and nowhere else.

# The commands, by what they do. Plain strings on purpose: if the heroes stream renames one, only this
# block changes, and the sheet still compiles.
const XP_AWARD := &"character.xp.award"          # {characters: [ids], amount, reason?, split?: "each" | "even"}
const XP_ADD := &"character.xp.add"              # fallback: {ids: [ids], amount} (no log entry, no reason)
const LEVEL_GRANT := &"character.level.grant"    # milestone: {characters: [ids], n?}
const EXHAUSTION := &"character.exhaustion.set"  # {id, level (0-6), confirm_death?, source?}
const OVERRIDE := &"character.override.set"      # {id, stat, value (null clears), reason}
const CONFIRM := &"character.confirm"            # {id, paths?: [...]}
const UNCONFIRM := &"character.unconfirm"        # {id, path, note?}
const POLICY := &"character.policy.set"          # {changes: {...}}
const GROUP_REST := &"character.rest.group"      # {ids, kind}

## The highest level on the 2014 XP table.
const MAX_LEVEL := 20
## The party's table-ring colours by lobby seat (hero id), as the lobby sets them up (core/lobby/table_setup.gd).
const SEAT_COLORS := {"greythorn": "#ffc752", "avander": "#b86bff", "itachi": "#4dbfff", "brisky": "#73eb6b", "vax": "#ff8fd0"}
## Painted portraits of the party, by seat (ui/theme/hero_portraits/<seat>.webp).
const PORTRAITS := "res://ui/theme/hero_portraits/"


# ------------------------------------------------------------------------------------------------ capabilities

## Does this table know the command? (The heroes stream adds commands while the screens are in use.)
static func can(link: SheetLink, type: StringName) -> bool:
	return link != null and link.store != null and link.store.registry != null and link.store.registry.has_command(type)


## May the person behind `link` change this character? The DM any; a player their own (core still checks
## locks, approvals and who is playing a hero right now). Spectators never.
static func may_edit(link: SheetLink, rec: Dictionary) -> bool:
	if link == null or rec.is_empty():
		return false
	if link.is_dm():
		return true
	if link.role == CommandContext.SPECTATOR:
		return false
	var owner := String(CharacterData.read(rec, "meta/owner", ""))
	return not owner.is_empty() and owner == link.actor


## Why a group of fields is locked for this viewer ("" when it isn't, and always "" for the DM).
static func lock_reason(link: SheetLink, rec: Dictionary, group_id: String) -> String:
	if link == null or link.is_dm() or group_id.is_empty():
		return ""
	return CharacterModule.lock_reason(link.state(), rec, group_id)


# ------------------------------------------------------------------------------------------------ table rules

## "xp" or "milestone": how this table levels up (the DM's policy).
static func levelling(link: SheetLink) -> String:
	return String(CharacterModule.policy(link.state()).get("levelling", "xp")) if link != null else "xp"


## "average", "roll" or "player_choice": hit points on level up.
static func level_up_hp(link: SheetLink) -> String:
	return String(CharacterModule.policy(link.state()).get("level_up_hp", "player_choice")) if link != null else "player_choice"


static func set_levelling(link: SheetLink, mode: String) -> Result:
	return link.send(POLICY, {"changes": {"levelling": mode}})


static func set_level_up_hp(link: SheetLink, rule: String) -> Result:
	return link.send(POLICY, {"changes": {"level_up_hp": rule}})


# ------------------------------------------------------------------------------------------------ XP

## Where a character stands on the 2014 XP track: {"xp", "level", "floor" (XP the level needed), "next" (XP
## the next level needs; 0 at level 20), "into" (XP past the floor), "span" (floor to next), "to_next",
## "ratio" (0..1 along this level), "reaches" (the level this XP is worth), "ready" (enough for a level up),
## "max" (level 20)}. Pure: tests check it at every threshold.
static func xp_track(xp: int, level: int) -> Dictionary:
	var lvl := clampi(level, 1, MAX_LEVEL)
	var x := maxi(0, xp)
	var lo := CharacterData.xp_for_level(lvl)
	var hi := CharacterData.xp_for_level(lvl + 1) if lvl < MAX_LEVEL else 0
	var span := maxi(1, hi - lo)
	var reaches := CharacterData.level_for_xp(x)
	var out := {"xp": x, "level": lvl, "floor": lo, "next": hi, "into": x - lo, "span": span if lvl < MAX_LEVEL else 0,
		"to_next": maxi(0, hi - x) if lvl < MAX_LEVEL else 0, "reaches": reaches, "max": lvl >= MAX_LEVEL}
	out["ratio"] = 1.0 if lvl >= MAX_LEVEL else clampf(float(x - lo) / float(span), 0.0, 1.0)
	out["ready"] = lvl < MAX_LEVEL and reaches > lvl
	return out


## The XP track for a record, with the table's levelling mode and milestone grants folded in: "ready" means
## "this hero may level up now" (enough XP, or a milestone level the DM granted).
static func progress(link: SheetLink, rec: Dictionary) -> Dictionary:
	var sheet: Dictionary = rec.get("sheet", {})
	var lvl := maxi(1, CharacterData.total_level(sheet))
	var t := xp_track(int(sheet.get("xp", 0)), lvl)
	var mode := levelling(link)
	var grants := int(CharacterData.read(rec, "meta/level_grants", 0))
	t["levelling"] = mode
	t["grants"] = grants
	var log := xp_log(rec)
	t["last_award"] = log[0] if not log.is_empty() else {}
	if mode == "milestone":
		t["ready"] = grants > 0 and lvl < MAX_LEVEL
	return t


## The award history, newest first: [{"amount", "reason", "by", "at"}]. Reads sheet/xp_log (written by
## character.xp.award); a table without it gets the XP changes from the audit trail instead, so the history
## is never empty when XP was given.
static func xp_log(rec: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var log: Variant = CharacterData.read(rec, "sheet/xp_log")
	if log is Array and not (log as Array).is_empty():
		for v: Variant in log:
			if v is Dictionary:
				out.append(_log_entry(v as Dictionary))
		out.reverse()
		return out
	for v: Variant in CharacterData.read(rec, "meta/audit", []):
		var a: Dictionary = v if v is Dictionary else {}
		for cv: Variant in a.get("changes", []):
			var c: Dictionary = cv if cv is Dictionary else {}
			if String(c.get("p", "")) == "sheet/xp" and c.has("add"):
				out.append({"amount": int(c["add"]), "reason": String(a.get("what", "")), "by": String(a.get("actor", "")), "at": int(a.get("at", 0))})
	out.reverse()
	return out


## One log entry in one shape, whatever the names the heroes stream settles on.
static func _log_entry(e: Dictionary) -> Dictionary:
	return {
		"amount": int(e.get("amount", e.get("xp", 0))),
		"reason": String(e.get("reason", e.get("why", e.get("note", "")))),
		"by": String(e.get("by", e.get("actor", ""))),
		"at": int(e.get("at", e.get("at_ms", 0))),
	}


## The payload for an award. `split`: "each" (everyone gets `amount`) or "even" (`amount` is shared out).
static func award_payload(ids: Array[String], amount: int, reason: String, split: String = "each") -> Dictionary:
	var p := {"characters": ids.duplicate(), "amount": amount, "split": split}
	if not reason.strip_edges().is_empty():
		p["reason"] = reason.strip_edges().left(120)
	return p


## Awards XP (the DM). Uses character.xp.award when the table has it; otherwise the older plain XP change
## (shared out here when `split` is "even").
static func award_xp(link: SheetLink, ids: Array[String], amount: int, reason: String, split: String = "each") -> Result:
	if ids.is_empty():
		return Result.fail(&"nobody", "Choose who gets the XP.")
	if amount == 0:
		return Result.fail(&"no_change", "Enter an amount of XP.")
	if can(link, XP_AWARD):
		return link.send(XP_AWARD, award_payload(ids, amount, reason, split))
	var each := amount if split != "even" else int(floor(float(amount) / ids.size()))
	return link.send(XP_ADD, {"ids": ids.duplicate(), "amount": each})


## What each hero gets from an award: {id: amount}. "even" shares it out, rounding down (as core does).
static func shares(ids: Array[String], amount: int, split: String) -> Dictionary:
	var out := {}
	if ids.is_empty():
		return out
	var each := amount if split != "even" else int(floor(float(amount) / ids.size()))
	for i: String in ids:
		out[i] = each
	return out


## Milestone levelling: the DM lets these heroes level up once.
static func grant_level(link: SheetLink, ids: Array[String]) -> Result:
	if can(link, LEVEL_GRANT):
		return link.send(LEVEL_GRANT, {"characters": ids.duplicate(), "n": 1})
	return Result.fail(&"unknown_command", "This table can't grant milestone levels yet.")


# ------------------------------------------------------------------------------------------------ exhaustion

## The current exhaustion level (0-6).
static func exhaustion(rec: Dictionary) -> int:
	for cv: Variant in CharacterData.read(rec, "sheet/conditions", []):
		if cv is Dictionary and String((cv as Dictionary).get("id", "")) == "exhaustion":
			return clampi(int((cv as Dictionary).get("level", 1)), 0, 6)
	return 0


## What each exhaustion level does (2014 rules unless the table plays the 2024 track): [{"level", "text"}].
static func exhaustion_levels() -> Array[Dictionary]:
	var e := RulesAdapter.entry("condition", "exhaustion")
	var key := "levels"
	if String(RulesAdapter.rule("exhaustion", "")) == "minus_2024" and e.has("levels_2024"):
		key = "levels_2024"
	var out: Array[Dictionary] = []
	for v: Variant in e.get(key, []):
		if v is Dictionary:
			out.append({"level": int((v as Dictionary).get("level", 0)), "text": String((v as Dictionary).get("text", ""))})
	if out.is_empty():
		var fallback := ["Disadvantage on ability checks", "Speed halved", "Disadvantage on attack rolls and saving throws",
			"Hit point maximum halved", "Speed reduced to 0", "Death"]
		for i in range(6):
			out.append({"level": i + 1, "text": fallback[i]})
	return out


## Sets exhaustion to `level` (0 clears it). Level 6 is death: the caller asks first and passes
## `confirm_death`.
static func set_exhaustion(link: SheetLink, id: String, level: int, confirm_death: bool = false) -> Result:
	var lvl := clampi(level, 0, 6)
	if can(link, EXHAUSTION):
		var p := {"id": id, "level": lvl}
		if lvl >= 6:
			p["confirm_death"] = confirm_death
		return link.send(EXHAUSTION, p)
	var now := exhaustion(link.record(id))
	if lvl > now:
		return link.send(CharacterModule.CONDITION_ADD, {"id": id, "condition": "exhaustion", "level": lvl})
	if lvl == now:
		return Result.fail(&"no_change", "That's the exhaustion level already.")
	var r := Result.success()
	for i in range(now - lvl):
		r = link.send(CharacterModule.CONDITION_REMOVE, {"id": id, "condition": "exhaustion"})
		if not r.ok:
			break
	return r


# ------------------------------------------------------------------------------------------------ overrides

## Is this derived number set by the DM? `stat` is CharacterRules' id ("ac", "save.dex", "skill.stealth").
static func override_of(rec: Dictionary, stat: String) -> Dictionary:
	var all: Variant = CharacterData.read(rec, "sheet/overrides")
	if all is Dictionary and (all as Dictionary).get(stat) is Dictionary:
		return (all as Dictionary)[stat]
	return {}


## The DM sets (or, with `clear`, removes) an override on a derived number.
static func set_override(link: SheetLink, id: String, stat: String, value: int, reason: String, clear: bool = false) -> Result:
	var why := reason.strip_edges() if not reason.strip_edges().is_empty() else "set on the sheet"
	if can(link, OVERRIDE):
		return link.send(OVERRIDE, {"id": id, "stat": stat, "value": null if clear else value, "reason": why})
	var v: Variant = null if clear else {"value": value, "reason": why, "by": link.actor}
	return link.send(CharacterModule.DM_EDIT, {"id": id, "changes": {"sheet/overrides/" + stat: v}, "reason": ("clear %s override" if clear else "override %s") % stat})


# ------------------------------------------------------------------------------------------------ "to confirm" marks

## Values the DM drafted that the player hasn't confirmed yet: {path: note}.
static func unconfirmed(rec: Dictionary) -> Dictionary:
	var m: Variant = CharacterData.read(rec, "meta/unconfirmed")
	return (m as Dictionary).duplicate() if m is Dictionary else {}


## The note on the mark covering `path` ("" when it's confirmed). A mark on "sheet/abilities" covers
## "sheet/abilities/str", and one on "sheet/abilities/str" shows on the abilities card.
static func unconfirmed_note(rec: Dictionary, path: String) -> Variant:
	var marks := unconfirmed(rec)
	for k: Variant in marks:
		var mark := String(k)
		if path == mark or path.begins_with(mark + "/") or mark.begins_with(path + "/"):
			return String(marks[k]) if marks[k] is String else ""
	return null


static func confirm(link: SheetLink, id: String, paths: Array[String] = []) -> Result:
	var p := {"id": id}
	if not paths.is_empty():
		p["paths"] = paths.duplicate()
	return link.send(CONFIRM, p)


# ------------------------------------------------------------------------------------------------ party

## Every hero this viewer sees on the party screen, in table order (seat, then name), at most `limit`.
static func party(link: SheetLink, limit: int = 6) -> Array[Dictionary]:
	var all := CharacterModule.characters(link.state())
	all.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var sa := String(CharacterData.read(a, "meta/seat", "~"))
		var sb := String(CharacterData.read(b, "meta/seat", "~"))
		if sa != sb:
			return sa < sb
		return CharacterOps.name_of(a) < CharacterOps.name_of(b))
	var out: Array[Dictionary] = []
	for r: Dictionary in all:
		if out.size() >= limit:
			break
		out.append(r)
	return out


static func ids_of(records: Array[Dictionary]) -> Array[String]:
	var out: Array[String] = []
	for r: Dictionary in records:
		out.append(String(r.get("id", "")))
	return out


# ------------------------------------------------------------------------------------------------ text

## "2,350": thousands with commas, as XP reads on a paper sheet.
static func grouped(n: int) -> String:
	var s := str(absi(n))
	var out := ""
	while s.length() > 3:
		out = "," + s.right(3) + out
		s = s.left(s.length() - 3)
	return ("-" if n < 0 else "") + s + out


## The latest award as one line: "+500 XP: Escorted the envoy home safely (21 Nov)", or "".
static func award_line(award: Dictionary) -> String:
	if award.is_empty():
		return ""
	var amt := int(award.get("amount", 0))
	var why := String(award.get("reason", "")).strip_edges()
	var when := when_text(int(award.get("at", 0)))
	return "%s%s XP%s%s" % ["+" if amt >= 0 else "", grouped(amt), (": " + why) if not why.is_empty() else "", (" (%s)" % when) if not when.is_empty() else ""]


## Who made a change, for the award and change histories: "You", "DM" or the actor id (core has no
## display names for actors yet: NEEDS_FROM_CORE.md 1).
static func actor_label(link: SheetLink, actor: String) -> String:
	if actor.is_empty():
		return "—"
	if link != null and actor == link.actor:
		return "You"
	if actor in ["dm", "host", String(CommandContext.DM)]:
		return "DM"
	return actor


## "today 14:05", "yesterday", "3 Dec": when an award was given, from the host's milliseconds.
static func when_text(at_ms: int, now_ms: int = -1) -> String:
	if at_ms <= 0:
		return ""
	var now := now_ms if now_ms >= 0 else int(Time.get_unix_time_from_system() * 1000.0)
	var bias := int(Time.get_time_zone_from_system().get("bias", 0)) * 60  # minutes east of UTC
	var t := Time.get_datetime_dict_from_unix_time(int(at_ms / 1000.0) + bias)
	var days := int((now - at_ms) / 86400000.0)
	if days <= 0:
		return "today %02d:%02d" % [int(t["hour"]), int(t["minute"])]
	if days == 1:
		return "yesterday"
	var months := ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
	return "%d %s" % [int(t["day"]), months[clampi(int(t["month"]) - 1, 0, 11)]]


## "Level 3 Bard (College of Lore)" / "Fighter 3 · Wizard 1": the class line.
static func class_line(sheet: Dictionary) -> String:
	var classes: Array = sheet.get("classes", [])
	var bits: Array[String] = []
	for cv: Variant in classes:
		var cd: Dictionary = cv if cv is Dictionary else {}
		var nm := RulesAdapter.name_of("class", String(cd.get("id", "")))
		var sub := ""
		if not String(cd.get("subclass", "")).is_empty():
			sub = RulesAdapter.name_of("subclass", String(cd["subclass"]))
		if classes.size() > 1:
			bits.append("%s %d%s" % [nm, int(cd.get("level", 1)), (" (%s)" % sub) if not sub.is_empty() else ""])
		else:
			bits.append("%s%s" % [nm, (" (%s)" % sub) if not sub.is_empty() else ""])
	if bits.is_empty():
		return "No class yet"
	return " · ".join(bits)


## "Lightfoot Halfling", "Hill Dwarf", "Human".
static func species_line(sheet: Dictionary) -> String:
	if not String(sheet.get("subspecies", "")).is_empty():
		return RulesAdapter.name_of("subrace", String(sheet["subspecies"]))
	if not String(sheet.get("species", "")).is_empty():
		return RulesAdapter.name_of("race", String(sheet["species"]))
	return ""


## A colour for a hero: the seat colour when the record has one (meta/appearance/color or the party's
## table ring), else one picked from its name, so a crest and a card always agree.
static func hero_color(rec: Dictionary) -> Color:
	var c := String(CharacterData.read(rec, "meta/appearance/color", ""))
	if c.is_valid_html_color():
		return Color.html(c)
	var seat := String(CharacterData.read(rec, "meta/seat", ""))
	if SEAT_COLORS.has(seat):
		return Color.html(String(SEAT_COLORS[seat]))
	var palette := [Color("c9a25e"), Color("7f9fe0"), Color("86c48f"), Color("c8564b"), Color("b48ad8"), Color("e39a5c"), Color("5fb7b0"), Color("ff8fd0")]
	var n := String(CharacterData.read(rec, "sheet/name", "?"))
	var h := 0
	for i in range(n.length()):
		h = (h * 31 + n.unicode_at(i)) % 9973
	return palette[h % palette.size()]
