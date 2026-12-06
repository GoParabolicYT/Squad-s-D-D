class_name LobbyHeroes
extends RefCounted
## Lobby-flow glue between the lobby's seats (TableLobby: who sits where) and the characters (core/character:
## the one character model, owned by the heroes stream). Nothing here stores a sheet:
##
## - Hosting: every seat gets its character in the game state: the one already linked to it (a continued
##   campaign), or a new one from the party's starter file (content/characters/party/<hero>.json). With
##   "Start over", linked characters are reset to their starter (the old version goes to the archive).
## - Picking a hero in the lobby makes the player the character's owner (character.claim, by the DM).
## - The DM's "catch up" is character.dm.edit and "start over" is character.reset, from the sheet screen.
## - Rolls take their bonuses from the character's derived numbers (skills and saves, with breakdowns).
##
## All of these are commands for StateStore, so they're saved by the Vault, undoable, and projected per
## player by CharacterModule.project (a player's PC never holds another's private sheet details).

const CREATE := &"character.create"
const CLAIM := &"character.claim"
const RESET := &"character.reset"


## hero id (seat id) -> character id, for every character linked to a seat.
static func linked(state: Dictionary) -> Dictionary:
	var out := {}
	for rec in CharacterModule.characters(state):
		var seat := CharacterModule.hero_seat(rec)
		if not seat.is_empty():
			out[seat] = String(rec["id"])
	return out


## The commands that give every seat its character (run by the DM's seat when hosting starts).
## `fresh`: "Start over": reset linked characters to their starter file.
static func setup_commands(state: Dictionary, seat_ids: PackedStringArray, fresh: bool, seat_names: Dictionary = {}, starting_level: int = 1) -> Array[Command]:
	var out: Array[Command] = []
	var have := linked(state)
	for hero in seat_ids:
		var starter := CharacterIO.load_starter(hero)
		# No starter file (a generic seat until the owner supplies a hero): a named human placeholder.
		var record: Dictionary = starter.value if starter.ok else {"sheet": {"name": _seat_name(hero, seat_names), "species": "human"}}
		record = at_level(record, starting_level)  # only used below for new or started-over heroes
		if have.has(hero):
			if fresh or CharacterIO.should_refresh(CharacterModule.record(state, String(have[hero])), record):
				out.append(Command.create(RESET, {"id": have[hero], "record": record}))
			continue
		var id := Ids.make("chr_")
		out.append(Command.create(CREATE, {"record": record, "new_id": id, "source": "starter:" + hero}))
		out.append(Command.create(CLAIM, {"id": id, "owner": "", "seat": hero}))  # linked to the seat, nobody's yet
	return out


## A new hero's record at the table's starting level (D2-SYS-68; the setup says "for new characters"): its
## first class gains the missing levels (HP refills to the new maximum when it's created); a hero with no
## class yet keeps none and carries meta "target_level" for whoever finishes it in the builder.
static func at_level(record: Dictionary, level: int) -> Dictionary:
	var out := record.duplicate(true)
	if level <= 1:
		return out
	if not out.get("sheet") is Dictionary:
		out["sheet"] = {}
	var sheet: Dictionary = out["sheet"]
	var classes: Array = sheet.get("classes", []) if sheet.get("classes") is Array else []
	if classes.is_empty() or not classes[0] is Dictionary:
		if not out.get("meta") is Dictionary:
			out["meta"] = {}
		(out["meta"] as Dictionary)["target_level"] = level
		return out
	var have := CharacterData.total_level(sheet)
	if have >= level:
		return out
	var first: Dictionary = classes[0]
	first["level"] = int(first.get("level", 1)) + level - have
	if sheet.get("hp") is Dictionary:
		(sheet["hp"] as Dictionary).erase("current")  # filled in at the new maximum on creation
	return out


## The table's levelling rule (milestone or XP) as the campaign's character policy. Null if the setup has none.
static func policy_command(setup: Dictionary) -> Command:
	var lv := String(setup.get("rules/levelling", ""))
	if not lv in ["milestone", "xp"]:
		return null
	return Command.create(CharacterModule.POLICY, {"changes": {"levelling": lv}})


static func _seat_name(hero: String, seat_names: Dictionary) -> String:
	return str(seat_names.get(hero, hero.capitalize()))


## The DM's command making `owner` (an actor id, "" for nobody) play the character linked to `hero`.
static func claim_command(state: Dictionary, hero: String, owner: String) -> Command:
	var chr := String(linked(state).get(hero, ""))
	if chr.is_empty():
		return null
	return Command.create(CLAIM, {"id": chr, "owner": owner, "seat": hero})


## A card per hero for the lobby: {"character_id", "name", "summary", "level", "owner"}. Public facts only
## (what the hero picker shows); the full sheet is read from the store, which is projected per player.
static func cards(state: Dictionary, seat_ids: PackedStringArray) -> Dictionary:
	var out := {}
	var have := linked(state)
	for hero in seat_ids:
		if not have.has(hero):
			continue
		var rec := CharacterModule.record(state, String(have[hero]))
		if rec.is_empty():
			continue
		var sheet: Dictionary = rec.get("sheet", {})
		out[hero] = {"character_id": rec["id"], "name": CharacterOps.name_of(rec), "summary": CharacterIO.summary_line(rec),
			"level": CharacterData.total_level(sheet), "owner": String((rec["meta"] as Dictionary).get("owner", ""))}
	return out


## The roller's bonuses for a check named like "Stealth", "Dexterity check" or "Wisdom save", from the
## character's derived numbers: [{"label", "value"}]. Empty when the check or the character is unknown.
static func check_modifiers(state: Dictionary, character_id: String, check: String) -> Array:
	var rec := CharacterModule.record(state, character_id)
	if rec.is_empty():
		return []
	var derived := RulesAdapter.derive(rec.get("sheet", {}) as Dictionary)
	var key := check.to_lower().strip_edges()
	var b: Variant = null
	var skill_id := key.replace(" ", "_").replace("'", "")
	if (derived.get("skills", {}) as Dictionary).has(skill_id):
		b = (derived["skills"] as Dictionary)[skill_id]
	else:
		for ab: String in ["str", "dex", "con", "int", "wis", "cha"]:
			var full := String({"str": "strength", "dex": "dexterity", "con": "constitution", "int": "intelligence", "wis": "wisdom", "cha": "charisma"}[ab])
			if key.begins_with(full) or key.begins_with(ab + " "):
				if key.contains("save"):
					b = (derived.get("saves", {}) as Dictionary).get(ab)
				else:
					var mod := int(((derived.get("abilities", {}) as Dictionary).get(ab, {}) as Dictionary).get("mod", 0))
					return [{"label": full.capitalize(), "value": mod}]
	if not (b is Breakdown):
		return []
	var out: Array = []
	for part: Dictionary in (b as Breakdown).parts:
		out.append({"label": str(part.get("label", "")), "value": int(part.get("value", 0))})
	return out


## The DM's command pointing the interiors' "turn" camera at whoever's turn it is: their seat (hero id),
## or "" for nobody's (the DM's creatures). `actor` is the spotlight (TurnDesk).
static func turn_command(lobby: TableLobby, actor: String) -> Command:
	var hero := ""
	for p in lobby.people():
		if String(p["actor"]) == actor:
			hero = String(p["seat"])
	return Command.create(InteriorModule.TURN, {"hero": hero})


## Cards straight from the seats, for screens and tests without a game state (previews, UI tests):
## {"character_id": "", "name": the seat's character, "summary": "", "level": 1, "owner": ""}.
##   lobby.hero_cards = LobbyHeroes.cards_from_seats(lobby.setup["seats"])
static func cards_from_seats(seats: Array) -> Dictionary:
	var out := {}
	for s: Variant in seats:
		if not (s is Dictionary):
			continue
		var seat := s as Dictionary
		var id := str(seat.get("id", ""))
		if id.is_empty():
			continue
		out[id] = {"character_id": "", "name": str(seat.get("character", id)), "summary": "", "level": 1, "owner": ""}
	return out
