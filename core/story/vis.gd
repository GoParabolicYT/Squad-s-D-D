class_name Vis
extends RefCounted
## Who may see a piece of story state: the visibility rule every codex section, NPC, handout, quest, track
## and calendar event carries (docs/MASTER_PLAN.md 4.5, campaign feature C1).
##
## A rule is a JSON Dictionary:
##   {"rule": "dm_only"}                                   the DM only (the default for anything new)
##   {"rule": "everyone"}                                  every player at the table
##   {"rule": "party", "parties": ["party_a"]}             players in those parties (C6: more than one party)
##   {"rule": "players", "players": ["avander"]}           those players
##   {"rule": "if_known", "page": "<codex page id>"}       whoever knows that codex page
## "party" and "players" may both carry both lists: the rule then matches either (a reveal to party A plus one
## guest from party B). Anything unreadable counts as dm_only, so a mistake hides rather than leaks.
##
## A viewer is {"id": "avander", "role": "player", "party": "party_a", "languages": ["common"]}. The DM
## (role "dm") sees everything.

const DM_ONLY := "dm_only"
const EVERYONE := "everyone"
const PARTY := "party"
const PLAYERS := "players"
const IF_KNOWN := "if_known"
const RULES: Array[String] = [DM_ONLY, EVERYONE, PARTY, PLAYERS, IF_KNOWN]
const MAX_DEPTH := 4  # if_known chains (a page known through a page known through...) stop here
const MAX_IDS := 64


static func dm_only() -> Dictionary:
	return {"rule": DM_ONLY}


static func everyone() -> Dictionary:
	return {"rule": EVERYONE}


static func party(ids: Array) -> Dictionary:
	return {"rule": PARTY, "parties": _ids(ids), "players": []}


static func players(ids: Array) -> Dictionary:
	return {"rule": PLAYERS, "parties": [], "players": _ids(ids)}


static func if_known(page_id: String) -> Dictionary:
	return {"rule": IF_KNOWN, "page": page_id}


## A clean rule from anything (network data, old saves, shorthand strings). Unknown means dm_only.
static func normalize(raw: Variant) -> Dictionary:
	if raw is String or raw is StringName:
		var s := String(raw)
		if s == EVERYONE or s == "all":
			return everyone()
		return dm_only()
	if not (raw is Dictionary):
		return dm_only()
	var d: Dictionary = raw
	var rule := String(d.get("rule", DM_ONLY))
	match rule:
		EVERYONE:
			return everyone()
		PARTY, PLAYERS:
			var p: Array = _ids(d.get("parties", []))
			var who: Array = _ids(d.get("players", []))
			if p.is_empty() and who.is_empty():
				return dm_only()
			return {"rule": PLAYERS if p.is_empty() else PARTY, "parties": p, "players": who}
		IF_KNOWN:
			var page := String(d.get("page", ""))
			return if_known(page) if not page.is_empty() else dm_only()
	return dm_only()


## Is `rule` something a command may send? (normalize() would quietly turn nonsense into dm_only.)
static func is_valid(raw: Variant) -> bool:
	if raw is String:
		return raw == DM_ONLY or raw == EVERYONE
	if not (raw is Dictionary):
		return false
	return RULES.has(String((raw as Dictionary).get("rule", "")))


## Who a player is to these rules, from the story roster (state["session"]["roster"], keyed by the same id
## the table uses for them: the lobby actor id): {"id", "role": "player", "party", "character",
## "languages"}. "dm" gives the DM. The net layer's Visibility.viewer() and StoryModules.viewer_for use it.
static func viewer_for(state: Dictionary, player_id: String) -> Dictionary:
	if player_id == "dm":
		return {"id": "dm", "role": "dm", "party": "", "character": "", "languages": []}
	var session: Variant = state.get("session", {})
	var roster: Variant = (session as Dictionary).get("roster", {}) if session is Dictionary else {}
	var r: Variant = (roster as Dictionary).get(player_id, {}) if roster is Dictionary else {}
	var entry: Dictionary = r if r is Dictionary else {}
	var langs: Variant = entry.get("languages", [])
	return {"id": player_id, "role": "player", "party": String(entry.get("party", "")), "character": String(entry.get("character", player_id)),
		"languages": (langs as Array).duplicate() if langs is Array else []}


static func is_dm(viewer: Dictionary) -> bool:
	return String(viewer.get("role", "")) == "dm"


## May `viewer` see something with this rule? `state` resolves if_known through the codex.
static func can_see(raw: Variant, viewer: Dictionary, state: Dictionary = {}, depth: int = 0) -> bool:
	if is_dm(viewer):
		return true
	var v := normalize(raw)
	match String(v["rule"]):
		EVERYONE:
			return true
		PARTY, PLAYERS:
			var who: Array = v.get("players", [])
			var parties: Array = v.get("parties", [])
			var party_id := String(viewer.get("party", ""))
			return who.has(String(viewer.get("id", ""))) or (not party_id.is_empty() and parties.has(party_id))
		IF_KNOWN:
			if depth >= MAX_DEPTH:
				return false
			var page: Variant = StateStore.read(state, "story/codex/" + String(v["page"]))
			if not (page is Dictionary):
				return false
			return can_see((page as Dictionary).get("vis"), viewer, state, depth + 1)
	return false


static func is_public(raw: Variant) -> bool:
	return String(normalize(raw)["rule"]) == EVERYONE


static func is_hidden(raw: Variant) -> bool:
	return String(normalize(raw)["rule"]) == DM_ONLY


## The rule after also showing it to `add`'s audience (reveals only ever add people).
static func widen(current: Variant, add: Variant) -> Dictionary:
	var a := normalize(current)
	var b := normalize(add)
	var ra := String(a["rule"])
	var rb := String(b["rule"])
	if ra == EVERYONE or rb == EVERYONE:
		return everyone()
	if rb == DM_ONLY:
		return a
	if ra == DM_ONLY:
		return b
	if ra == IF_KNOWN or rb == IF_KNOWN:
		return b if rb != IF_KNOWN else a  # a concrete audience beats "whoever knows"
	var p: Array = _ids((a["parties"] as Array) + (b["parties"] as Array))
	var who: Array = _ids((a["players"] as Array) + (b["players"] as Array))
	return {"rule": PLAYERS if p.is_empty() else PARTY, "parties": p, "players": who}


## The rule after hiding it from `remove`'s audience. Hiding from everyone (or dm_only) hides it fully.
static func narrow(current: Variant, remove: Variant) -> Dictionary:
	var a := normalize(current)
	var b := normalize(remove)
	var rb := String(b["rule"])
	if rb == EVERYONE or rb == DM_ONLY or rb == IF_KNOWN:
		return dm_only()
	if String(a["rule"]) in [EVERYONE, IF_KNOWN, DM_ONLY]:
		return a  # one person can't be taken out of "everyone" without a roster: the UI lists people instead
	var p: Array = (a["parties"] as Array).filter(func(x: Variant) -> bool: return not (b["parties"] as Array).has(x))
	var who: Array = (a["players"] as Array).filter(func(x: Variant) -> bool: return not (b["players"] as Array).has(x))
	if p.is_empty() and who.is_empty():
		return dm_only()
	return {"rule": PLAYERS if p.is_empty() else PARTY, "parties": p, "players": who}


## Plain English for the DM: "Everyone", "DM only", "Avander, Party B". `names` maps ids to display names.
static func describe(raw: Variant, names: Dictionary = {}) -> String:
	var v := normalize(raw)
	match String(v["rule"]):
		EVERYONE:
			return "Everyone"
		DM_ONLY:
			return "DM only"
		IF_KNOWN:
			return "Whoever knows %s" % String(names.get(v["page"], "that page"))
	var parts: PackedStringArray = []
	for p: Variant in v["parties"]:
		parts.append(String(names.get(p, p)))
	for p: Variant in v["players"]:
		parts.append(String(names.get(p, p)))
	return ", ".join(parts)


## Sorted, unique, non-empty string ids, capped.
static func _ids(raw: Variant) -> Array:
	var out: Array = []
	if not (raw is Array):
		return out
	for item: Variant in raw:
		var s := String(item) if (item is String or item is StringName) else ""
		if not s.is_empty() and not out.has(s) and s.length() <= 64:
			out.append(s)
	out.sort()
	return out.slice(0, MAX_IDS)
