class_name AiHints
extends RefCounted
## Tactics hints for every trait, reaction and on-hit rider of a creature in the fight (D2-AI-09), on top of
## CombatTactics' hand-written ones (never repeated here): how the AI plays it (its profile and morale), then
## one line per trait, reaction and rider its stat block has, so nothing a creature can do goes unmentioned.
## DM-only and never binding. Pure: reads the combatant and the AI data.
##
##   var tips := CombatTactics.hints(state, c)
##   tips.append_array(AiHints.hints(state, c))

const MAX_LEN := 150


static func hints(state: Dictionary, c: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	if c.is_empty() or String(c.get("kind", "")) == "pc" or bool(c.get("lair", false)):
		return out
	var st := AiProfiles.stat_for(c)
	var prof := AiProfiles.profile_for(c)
	var pid := String(prof.get("profile", ""))
	var label := String(AiProfiles.base_profile(pid).get("label", pid.capitalize()))
	var note := String(prof.get("note", "")) if prof.get("note") is String else ""
	out.append("AI plays it as a %s%s" % [label.to_lower(), (": " + note) if not note.is_empty() else "."])
	var morale := _morale_line(prof)
	if not morale.is_empty():
		out.append(morale)
	if st.is_empty():
		return out
	var mid := AiProfiles.monster_id_of(c)
	for t: Variant in st.get("traits", []):
		var td: Dictionary = t
		var tn := String(td.get("name", ""))
		if tn.is_empty() or _covered(tn):
			continue
		out.append("%s: %s" % [tn, _short(String(td.get("text", td.get("desc", ""))))])
	for a: Dictionary in MonsterStats.all_actions(st):
		var an := String(a.get("name", ""))
		if String(a.get("list", "")) == "reactions":
			out.append("Reaction, %s: %s" % [an, _short(String(a.get("text", a.get("desc", ""))))])
			continue
		var cr := CombatRiders.of(a) if a.get("attack") is Dictionary else {}
		if not cr.is_empty():
			out.append("%s: %s" % [an, CombatRiders.describe(cr)])
			continue
		var r := MonsterBrain.rider_of(mid, a)
		if not r.is_empty() and not bool(r.get("battle", false)) and a.get("attack") is Dictionary:
			var how := "automatically" if bool(r.get("automatic", false)) else "on a failed DC %d %s save" % [int((r.get("save", {}) as Dictionary).get("dc", 10)), String((r.get("save", {}) as Dictionary).get("ability", "con")).capitalize()]
			out.append("%s: on a hit the target is %s %s (the AI applies it)." % [an, r.get("condition", ""), how])
	for x: Dictionary in AiProfiles.extra_actions(c):
		out.append("Spell, %s: %s" % [x.get("name", ""), _extra_words(x)])
	return out


## "Never flees." / "Flees below half HP; wavers when its leader falls (Wis save)."
static func _morale_line(prof: Dictionary) -> String:
	var m: Dictionary = prof.get("morale", {}) if prof.get("morale") is Dictionary else {}
	if m.is_empty():
		return ""
	if bool(m.get("never", false)):
		return "Morale: never flees or gives up."
	var bits := PackedStringArray()
	var on_break := String(m.get("on_break", "flee"))
	var verb := {"flee": "flees", "surrender": "surrenders", "fade": "fades into cover"}.get(on_break, "flees") as String
	if float(m.get("flee_below", 0.0)) > 0.0:
		bits.append("%s below %d%% HP" % [verb, roundi(float(m["flee_below"]) * 100.0)])
	if int(m.get("flee_hp", 0)) > 0:
		bits.append("%s at %d HP or less" % [verb, int(m["flee_hp"])])
	var checks := PackedStringArray()
	if bool(m.get("leader_down", false)):
		checks.append("its leader falls")
	if bool(m.get("half_strength", false)):
		checks.append("half its side is down")
	if float(m.get("outnumbered", 0.0)) > 0.0:
		checks.append("it's outnumbered %s to 1" % str(m["outnumbered"]))
	if not checks.is_empty():
		bits.append("makes a DC 10 Wis morale save when %s" % " or ".join(checks))
	if bits.is_empty():
		return ""
	return "Morale: " + "; ".join(bits) + "."


## Does CombatTactics already have a hint for this trait?
static func _covered(trait_name: String) -> bool:
	var tn := trait_name.to_lower()
	for k: String in CombatTactics.TRAIT_HINTS:
		if tn.begins_with(k):
			return true
	return false


## The first sentence of a rules text, kept short.
static func _short(text: String) -> String:
	var t := text.strip_edges().replace("\n", " ")
	if t.is_empty():
		return "see its stat block."
	var dot := t.find(". ")
	if dot > 0 and dot < MAX_LEN:
		t = t.substr(0, dot + 1)
	if t.length() > MAX_LEN:
		t = t.substr(0, MAX_LEN - 1).strip_edges() + "…"
	return t


static func _extra_words(x: Dictionary) -> String:
	var sv: Dictionary = x.get("save", {}) if x.get("save") is Dictionary else {}
	var bits := PackedStringArray()
	if not sv.is_empty():
		bits.append("DC %d %s save" % [int(sv.get("dc", 10)), String(sv.get("ability", "")).capitalize()])
	for cv: Variant in x.get("conditions", []):
		bits.append("or %s" % String((cv as Dictionary).get("condition", "")))
	if x.get("attack") is Dictionary:
		bits.append("%+d to hit" % int((x["attack"] as Dictionary).get("bonus", 0)))
	if not String(x.get("concentration", "")).is_empty():
		bits.append("concentration")
	if int(x.get("per_fight", 0)) > 0:
		bits.append("%d per fight" % int(x["per_fight"]))
	return (", ".join(bits) if not bits.is_empty() else "see its stat block") + "."
