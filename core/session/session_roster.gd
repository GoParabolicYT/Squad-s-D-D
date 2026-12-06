class_name SessionRoster
extends RefCounted
## The story roster from the lobby's seats (D2-SYS-37): when players take their seats, each becomes a roster
## entry (player name, hero, character, colour, languages), so "give to..." menus list each player, the
## spoiler firewall knows who reads which language, and the Party panel finds each hero's sheet.
##
##   for cmd in SessionRoster.commands(store.state, lobby.view_for(TableLobby.DM_CLIENT)):
##       store.dispatch(cmd, dm_context)
##
## Pure: reads the state and a lobby view (TableLobby.view_for, the DM's), returns SessionModule commands
## for what changed. Players who leave keep their entry (the DM removes it in the Session panel), so a
## dropped connection never takes a handout away.

## {actor: {"name", "character", "hero", "chr", "color", "languages"}} for everyone seated as a player.
static func from_lobby(state: Dictionary, lobby_view: Dictionary) -> Dictionary:
	var out := {}
	var seats := {}
	for s: Variant in lobby_view.get("seats", []):
		if s is Dictionary:
			seats[String((s as Dictionary).get("id", ""))] = s
	var heroes: Variant = lobby_view.get("heroes", {})
	var linked := LobbyHeroes.linked(state)
	for p: Variant in lobby_view.get("people", []):
		if not (p is Dictionary):
			continue
		var pd: Dictionary = p
		var actor := String(pd.get("actor", ""))
		if actor.is_empty() or actor == "dm" or String(pd.get("role", "")) != "player":
			continue
		var seat_id := String(pd.get("seat", ""))
		if seat_id.is_empty() or not seats.has(seat_id):
			continue
		var seat: Dictionary = seats[seat_id]
		var chr := String(linked.get(seat_id, ""))
		var rec := CharacterModule.record(state, chr) if not chr.is_empty() else {}
		var hero_name := ""
		if heroes is Dictionary and (heroes as Dictionary).get(seat_id) is Dictionary:
			hero_name = String(((heroes as Dictionary)[seat_id] as Dictionary).get("name", ""))
		if hero_name.is_empty() and not rec.is_empty():
			hero_name = CharacterOps.name_of(rec)
		if hero_name.is_empty():
			hero_name = String(seat.get("character", ""))
		if hero_name.is_empty():
			hero_name = String(pd.get("name", actor))
		out[actor] = {"name": String(pd.get("name", actor)).left(80), "character": hero_name.left(80), "hero": seat_id.left(80),
			"chr": chr.left(80), "color": String(pd.get("color", seat.get("color", ""))).left(16), "languages": languages_of(rec)}
	return out


## The SessionModule commands that bring the roster in line with the lobby (only what differs).
static func commands(state: Dictionary, lobby_view: Dictionary) -> Array[Command]:
	var out: Array[Command] = []
	var now := SessionModule.roster(state)
	var want := from_lobby(state, lobby_view)
	for actor: String in want:
		var w: Dictionary = want[actor]
		var have: Dictionary = now.get(actor, {})
		var payload := {"player": actor}
		for key: String in ["name", "character", "hero", "chr", "color"]:
			if String(have.get(key, "")) != String(w[key]) and not (String(w[key]).is_empty() and have.has(key)):
				payload[key] = w[key]
		# Languages only grow from the sheet: a language the DM added by hand stays.
		var langs: Array = (have.get("languages", []) as Array).duplicate()
		var grew := false
		for l: Variant in w["languages"]:
			if not langs.has(l):
				langs.append(l)
				grew = true
		if grew or have.is_empty():
			payload["languages"] = langs
		if payload.size() > 1:
			out.append(Command.create(SessionModule.SET_PLAYER, payload))
	return out


## Brings the host's roster in line with its lobby, as the DM (NetService calls it whenever the lobby
## changes while hosting). Value: how many players changed.
static func sync(store: StateStore, lobby: TableLobby) -> int:
	if store == null or lobby == null:
		return 0
	var n := 0
	var ctx := CommandContext.new(HostSession.DM_ACTOR, CommandContext.DM, int(Time.get_unix_time_from_system() * 1000.0))
	for cmd in commands(store.state, lobby.view_for(TableLobby.DM_CLIENT)):
		if store.dispatch(cmd, ctx).ok:
			n += 1
	return n


## The languages a sheet reads, lower-case ("common" always).
static func languages_of(rec: Dictionary) -> Array:
	var out: Array = ["common"]
	if rec.is_empty():
		return out
	var sheet: Dictionary = rec.get("sheet", {})
	var extra: Variant = StateStore.read(sheet, "proficiencies/languages", [])
	var race_langs: Variant = RulesAdapter.entry("race", String(sheet.get("race", ""))).get("languages", [])
	for list: Variant in [extra, race_langs]:
		if not (list is Array):
			continue
		for l: Variant in list:
			var s := String(l).strip_edges().to_lower()
			if not s.is_empty() and s.length() <= 40 and not out.has(s):
				out.append(s)
	return out


## Each roster player's hero at a glance, from the sheets in the state: {player: {"hp", "max_hp", "temp_hp",
## "ac", "conditions": [..], "exhaustion", "name"}}. Players without a sheet are left out.
static func vitals(state: Dictionary) -> Dictionary:
	var out := {}
	var roster := SessionModule.roster(state)
	for pid: String in roster:
		var r: Dictionary = roster[pid]
		var rec := CharacterModule.record(state, String(r.get("chr", "")))
		if rec.is_empty():
			var owned := CharacterModule.owned_by(state, pid)
			rec = owned[0] if not owned.is_empty() else {}
		if rec.is_empty():
			continue
		out[pid] = vitals_of(rec)
	return out


static func vitals_of(rec: Dictionary) -> Dictionary:
	var sheet: Dictionary = rec.get("sheet", {})
	var d := RulesAdapter.derive(sheet)
	var ac: Variant = d.get("ac")
	var conds: Array = []
	var exhaustion := CharacterOps.exhaustion_of(rec)
	for c: Variant in sheet.get("conditions", []):
		var cid := String((c as Dictionary).get("id", "")) if c is Dictionary else String(c)
		if cid.is_empty() or cid == "exhaustion":
			continue
		conds.append(cid.capitalize())
	if exhaustion > 0:
		conds.append("Exhaustion %d" % exhaustion)
	return {"name": CharacterOps.name_of(rec), "hp": CharacterOps.hp_current(rec, d), "max_hp": CharacterOps.hp_max(d),
		"temp_hp": CharacterOps.hp_temp(rec), "ac": (ac as Breakdown).total() if ac is Breakdown else 10, "conditions": conds,
		"exhaustion": exhaustion}
