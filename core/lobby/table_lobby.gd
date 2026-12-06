class_name TableLobby
extends RefCounted
## The lobby on the DM's PC: who is here, who waits at the door, seats, ready checks, roles, the session
## phase, the table setup and the safety tools. Pure rules with no network: HostSession feeds it and sends
## out what it says, so every rule can be tested on its own.
##
## People are known by a private client id (their install's identity, which only the host and that person
## know) and shown to others by a public actor id. Views for players never contain client ids, resume
## tokens, the join code, DM-only setup fields, the waiting list or the X-card count (view_for).

signal changed
## `to` is a client id, or "all", "dm" (the DM and co-DMs) or "players" (everyone else who is in).
signal notice(to: String, text: String, kind: StringName)
## Someone was let in from the door: HostSession welcomes them.
signal admitted(client_id: String)
## Someone was removed (kick, ban, refused at the door): HostSession tells them and hangs up.
signal removed(client_id: String, message: String)
## The DM chose "Start over": HostSession resets every seated hero's character (core/character).
signal start_over_requested
## The DM removed a hero's seat (HostSession unlinks its character; the table removes its token).
signal seat_removed(hero_id: String)

const ROLE_DM := &"dm"
const ROLE_CO_DM := &"co_dm"
const ROLE_PLAYER := &"player"
const ROLE_SPECTATOR := &"spectator"

const PHASE_LOBBY := &"lobby"
const PHASE_PLAYING := &"playing"
const PHASE_BREAK := &"break"
## The DM is building the scene: players wait at the table with the map hidden, and can still talk, read
## their sheets and sort their inventory.
const PHASE_PREP := &"prep"

const HERE := &"here"
const WAITING := &"waiting"   # at the door until the DM lets them in
const AWAY := &"away"         # disconnected or stepped out; their seat is kept

const DM_CLIENT := "dm_local"
## Notice kinds, the same words as the toast kinds in services/bus.gd.
const INFO := &"info"
const SUCCESS := &"success"
const WARNING := &"warning"
const MAX_NAME := 32
const PING_STEP_MS := 25      # pings are shown rounded, so tiny changes don't resend the whole lobby

var setup: Dictionary = TableSetup.defaults()
var phase: StringName = PHASE_LOBBY
var break_until_ms := 0
var started_at_ms := 0
## What players read while the DM sets the scene ("Setting up the harbour, two minutes!").
var scene_note := ""
## The join secret. Empty: anyone who reaches the table may join (the in-process demo table).
var secret := PackedByteArray()
var code_text := ""
## The DM's connection status, for the DM's view only: {"state", "headline", "detail", "address"}.
var reach: Dictionary = {}
var clock: Callable = func() -> int: return int(Time.get_unix_time_from_system() * 1000.0)

## Public cards of the heroes (LobbyHeroes.cards: name, summary, level, character id), keyed by hero id =
## seat id. Set by HostSession from the characters in the game state; the lobby never holds a sheet.
var hero_cards: Dictionary = {}
## Who plays a hero tonight while its own player is away: seat id -> an actor, "dm", or absent (the
## table's "seats/absent" rule applies). Set by the DM ("set_stand_in").
var stand_ins: Dictionary[String, String] = {}

var _people: Dictionary[String, Dictionary] = {}
var _order: Array[String] = []
var _banned: Dictionary[String, String] = {}
var _xcards := 0


# ------------------------------------------------------------------------------------------------ arriving

## The DM's own seat (proved by the in-process DM key, see HostSession).
func add_dm(display_name: String) -> Dictionary:
	var name_to_use := _clean_name(display_name)
	if name_to_use.is_empty():
		name_to_use = String(setup.get("table/dm_name", "DM"))
	var p := _new_person(DM_CLIENT, HostSession.DM_ACTOR, name_to_use, ROLE_DM)
	p["color"] = "#f6d9a2"
	_add(p)
	changed.emit()
	return p


## Someone says hello. Ok: {"status": HERE or WAITING, "person": {...}}. Fails with a plain reason.
func admit(client_id: String, display_name: String, secret_hex: String, resume: String) -> Result:
	if client_id.is_empty() or client_id.length() > 64 or client_id == DM_CLIENT:
		return Result.fail(&"bad_hello", "Lantern couldn't identify this install. Restart Lantern and try again.")
	if _banned.has(client_id):
		return Result.fail(&"banned", "The DM has removed you from this table.")
	if _people.has(client_id):
		var back := _people[client_id]
		if resume != String(back["resume"]) and not secret_ok(secret_hex):
			return Result.fail(&"bad_code", "That join code isn't current any more: the DM made a new one. Ask the DM for the new code.")
		if back["status"] != WAITING:
			back["status"] = HERE
			notice.emit("dm", "%s is back." % back["name"], INFO)
		changed.emit()
		return Result.success({"status": back["status"], "person": back})
	if not secret_ok(secret_hex):
		return Result.fail(&"bad_code", "That join code isn't current any more: the DM made a new one. Ask the DM for the new code.")
	var role := ROLE_PLAYER
	var full_note := ""
	if _count_players() >= int(setup.get("table/max_players", 6)):
		if not bool(setup.get("table/spectators", false)):
			return Result.fail(&"full", "The table is full (%d players). Ask the DM to add a seat." % int(setup.get("table/max_players", 6)))
		role = ROLE_SPECTATOR
		full_note = "The table is full, so you're watching as a spectator. The DM can give you a seat."
	var p := _new_person(client_id, _new_actor(client_id), _unique_name(_clean_name(display_name)), role)
	var late := phase != PHASE_LOBBY and not bool(setup.get("table/late_join", true))
	p["status"] = WAITING if bool(setup.get("table/approve_joins", false)) or late else HERE
	if role == ROLE_PLAYER:
		_auto_seat(p)
	_add(p)
	if p["status"] == WAITING:
		notice.emit("dm", "%s is at the door. Let them in from the lobby." % p["name"], INFO)
	else:
		notice.emit("dm", "%s joined." % p["name"], INFO)
	if not full_note.is_empty():
		notice.emit(client_id, full_note, INFO)
	changed.emit()
	return Result.success({"status": p["status"], "person": p})


func secret_ok(secret_hex: String) -> bool:
	return secret.is_empty() or secret_hex.to_lower() == secret.hex_encode()


## Their connection dropped (or they left). A waiting guest is forgotten; anyone else keeps their seat.
func disconnected(client_id: String, deliberately: bool = false) -> void:
	if not _people.has(client_id):
		return
	var p := _people[client_id]
	if p["status"] == WAITING:
		_remove(client_id)
	else:
		p["status"] = AWAY
		p["ready"] = false
		p["hand"] = false
		if client_id != DM_CLIENT:
			notice.emit("dm", ("%s left. Their seat is kept." if deliberately else "%s lost their connection. Their seat is kept until they're back.") % p["name"], INFO)
			var seat_id := String(p["seat"])
			if not seat_id.is_empty() and phase != PHASE_LOBBY:
				var who_now := effective_stand_in(seat_id)
				if who_now == "dm":
					notice.emit("dm", "You're playing %s until %s is back." % [_seat_label(_seat_by_id(seat_id)), p["name"]], INFO)
				elif not who_now.is_empty():
					notice.emit("all", "%s is playing %s until %s is back." % [_by_actor(who_now).get("name", "Someone"), _seat_label(_seat_by_id(seat_id)), p["name"]], INFO)
	changed.emit()


# ------------------------------------------------------------------------------------------------ asking

## A request from someone in the lobby. Players may change themselves; the DM and co-DMs run the table.
func handle(client_id: String, op: String, args: Dictionary) -> Result:
	if not _people.has(client_id):
		return Result.fail(&"not_here", "You're not at this table.")
	var me := _people[client_id]
	if me["status"] == WAITING:
		return Result.fail(&"waiting", "Wait for the DM to let you in first.")
	match op:
		"set_name":
			var n := _clean_name(str(args.get("name", "")))
			if n.is_empty():
				return Result.fail(&"bad_name", "Type a name first.")
			if n != me["name"]:
				me["name"] = _unique_name(n, client_id)
		"set_color":
			var c := str(args.get("color", ""))
			if not Color.html_is_valid(c):
				return Result.fail(&"bad_color", "That isn't a color.")
			me["color"] = "#" + Color.html(c).to_html(false)
		"claim_seat":
			if not bool(setup.get("seats/claim", true)) and not is_dm_role(me["role"]):
				return Result.fail(&"dm_assigns", "At this table the DM assigns the seats.")
			if me["role"] == ROLE_SPECTATOR:
				return Result.fail(&"spectator", "Spectators don't take a seat. Ask the DM for one.")
			var r := _seat(me, str(args.get("seat", "")))
			if not r.ok:
				return r
		"ready":
			me["ready"] = bool(args.get("ready", false))
		"hand":
			me["hand"] = bool(args.get("up", false))
			if me["hand"]:
				notice.emit("dm", "%s raised a hand." % me["name"], INFO)
		"x_card":
			if not bool(setup.get("safety/x_card", true)):
				return Result.fail(&"off", "The X-card isn't used at this table. Talk to the DM privately instead.")
			_xcards += 1
			# Never who: not in the notice, not in a log, not in a count per person.
			notice.emit("dm", "Someone tapped the X-card. Skip, rewind or fade out the current content. No questions asked.", WARNING)
			notice.emit("players", "The X-card was tapped. The DM will adjust the scene.", INFO)
			return Result.success()
		"request_seat":
			# Where players pick their own hero this is just a pick; where the DM casts, it's a request.
			var wanted := str(args.get("seat", ""))
			if _seat_by_id(wanted).is_empty():
				return Result.fail(&"no_seat", "That hero isn't at this table.")
			if bool(setup.get("seats/claim", true)) and me["role"] == ROLE_PLAYER:
				var claimed := _seat(me, wanted)
				if not claimed.ok:
					return claimed
			else:
				me["wants"] = wanted
				notice.emit("dm", "%s would like to play %s." % [me["name"], _seat_label(_seat_by_id(wanted))], INFO)
		"edit_hero":
			return Result.fail(&"use_sheet", "Change your character on its sheet: Open my sheet.")
		"step_away":
			me["status"] = AWAY if bool(args.get("away", true)) else HERE
			me["ready"] = false
		_:
			if not is_dm_role(me["role"]):
				return Result.fail(&"dm_only", "Only the DM can do that.")
			var r := _dm_op(me, op, args)
			if not r.ok:
				return r
	changed.emit()
	return Result.success()


func _dm_op(me: Dictionary, op: String, args: Dictionary) -> Result:
	var who := _by_actor(str(args.get("who", "")))
	match op:
		"set_setup":
			var key := str(args.get("key", ""))
			if key.begins_with("connection/") and me["role"] != ROLE_DM:
				return Result.fail(&"dm_only", "Only the DM can change the connection.")
			var r := TableSetup.validate(key, args.get("value"))
			if not r.ok:
				return r
			setup[key] = r.value
			if key == "seats":
				_drop_missing_seats()
		"replace_setup":
			var raw: Variant = args.get("setup", {})
			var problems := PackedStringArray()
			var cleaned := TableSetup.clean(raw as Dictionary if raw is Dictionary else {}, problems)
			for k: String in cleaned:
				if k.begins_with("connection/") and me["role"] != ROLE_DM:
					cleaned[k] = setup[k]
			setup = cleaned
			_drop_missing_seats()
			if not problems.is_empty():
				notice.emit(str(me["client_id"]), "Some settings were reset: %s" % " ".join(problems), WARNING)
		"let_in":
			if who.is_empty() or who["status"] != WAITING:
				return Result.fail(&"not_waiting", "Nobody by that name is at the door.")
			who["status"] = HERE
			notice.emit("dm", "%s is in." % who["name"], SUCCESS)
			admitted.emit(str(who["client_id"]))
		"turn_away":
			if who.is_empty() or who["status"] != WAITING:
				return Result.fail(&"not_waiting", "Nobody by that name is at the door.")
			var id := str(who["client_id"])
			_remove(id)
			removed.emit(id, "The DM didn't let you in this time.")
		"kick", "ban":
			if who.is_empty():
				return Result.fail(&"no_one", "That person isn't at the table any more.")
			if who["role"] == ROLE_DM or (who["role"] == ROLE_CO_DM and me["role"] != ROLE_DM):
				return Result.fail(&"not_allowed", "You can't remove the DM.")
			var id := str(who["client_id"])
			if op == "ban":
				_banned[id] = String(who["name"])
			_remove(id)
			notice.emit("dm", "%s was removed%s." % [who["name"], " and can't come back this session" if op == "ban" else ""], INFO)
			removed.emit(id, "The DM removed you from the table." if op == "kick" else "The DM removed you from this table, and you can't rejoin this session.")
		"set_role":
			if who.is_empty() or who["role"] == ROLE_DM:
				return Result.fail(&"not_allowed", "That role can't be changed.")
			var role := StringName(str(args.get("role", "")))
			if not (role in [ROLE_CO_DM, ROLE_PLAYER, ROLE_SPECTATOR]):
				return Result.fail(&"bad_role", "That isn't a role.")
			if role == ROLE_CO_DM and me["role"] != ROLE_DM:
				return Result.fail(&"dm_only", "Only the DM can make a co-DM.")
			if role == ROLE_PLAYER and who["role"] != ROLE_PLAYER and _count_players() >= int(setup.get("table/max_players", 6)):
				return Result.fail(&"full", "Every player seat is taken. Add a seat under Table first.")
			who["role"] = role
			if role != ROLE_PLAYER:
				who["seat"] = ""
			notice.emit(str(who["client_id"]), "The DM made you %s." % role_name(role).to_lower(), INFO)
		"assign_seat":
			# The DM casts: a hero someone else holds is taken from them (or, with "swap", they trade).
			if who.is_empty():
				return Result.fail(&"no_one", "That person isn't at the table any more.")
			var seat_id := str(args.get("seat", ""))
			if not seat_id.is_empty() and _seat_by_id(seat_id).is_empty():
				return Result.fail(&"no_seat", "That hero isn't at this table.")
			var holder := _by_actor(_seat_holder(seat_id)) if not seat_id.is_empty() else {}
			var old_seat := String(who["seat"])
			if not holder.is_empty() and holder != who:
				holder["seat"] = old_seat if bool(args.get("swap", false)) else ""
				notice.emit(str(holder["client_id"]), "The DM gave %s to %s%s." % [_seat_label(_seat_by_id(seat_id)), who["name"],
					(", and you now play " + _seat_label(_seat_by_id(old_seat))) if bool(args.get("swap", false)) and not old_seat.is_empty() else ""], INFO)
			who["seat"] = ""
			var r := _seat(who, seat_id)
			if not r.ok:
				return r
			who["wants"] = ""
			if not seat_id.is_empty():
				notice.emit(str(who["client_id"]), "The DM cast you as %s." % _seat_label(_seat_by_id(seat_id)), SUCCESS)
		"deal_seats":
			for id in _order:
				var p := _people[id]
				if p["role"] != ROLE_PLAYER or p["status"] == WAITING or not String(p["seat"]).is_empty():
					continue
				for s: Variant in setup.get("seats", []):
					var sid := String((s as Dictionary)["id"])
					if _seat_holder(sid).is_empty():
						_seat(p, sid)
						p["wants"] = ""
						notice.emit(id, "The DM dealt you %s." % _seat_label(s as Dictionary), SUCCESS)
						break
		"clear_seats":
			for id in _order:
				if _people[id]["role"] == ROLE_PLAYER:
					_people[id]["seat"] = ""
			notice.emit("players", "The DM cleared every seat: pick (or wait for) your hero again.", INFO)
		"remove_seat":
			# The DM removes a character from the table: the seat and its card go, its player stands up.
			var gone := str(args.get("seat", ""))
			if _seat_by_id(gone).is_empty():
				return Result.fail(&"no_seat", "That hero isn't at this table.")
			var label := _seat_label(_seat_by_id(gone))
			var kept: Array = []
			for s: Variant in setup.get("seats", []):
				if String((s as Dictionary).get("id", "")) != gone:
					kept.append(s)
			setup["seats"] = kept
			stand_ins.erase(gone)
			hero_cards.erase(gone)
			for id in _order:
				if String(_people[id]["seat"]) == gone:
					_people[id]["seat"] = ""
					notice.emit(id, "The DM took %s off the table. Pick another hero, or wait for the DM." % label, INFO)
			notice.emit("dm", "%s is off the table. Their sheet is kept with the campaign (Characters)." % label, INFO)
			seat_removed.emit(gone)
		"set_stand_in":
			var sid := str(args.get("seat", ""))
			if _seat_by_id(sid).is_empty():
				return Result.fail(&"no_seat", "That hero isn't at this table.")
			var by := str(args.get("who", ""))
			if by.is_empty():
				stand_ins.erase(sid)
			elif by == "dm" or not _by_actor(by).is_empty():
				stand_ins[sid] = by
			else:
				return Result.fail(&"no_one", "That person isn't at the table any more.")
		"start":
			phase = PHASE_PLAYING
			break_until_ms = 0
			if started_at_ms == 0:
				started_at_ms = int(clock.call())
			notice.emit("all", "The session is starting!", SUCCESS)
		"take_break":
			var minutes := clampi(int(args.get("minutes", 10)), 1, 120)
			phase = PHASE_BREAK
			break_until_ms = int(clock.call()) + minutes * 60000
			notice.emit("all", "Break: back in %d minutes." % minutes, INFO)
		"end_break":
			phase = PHASE_PLAYING
			break_until_ms = 0
			notice.emit("all", "Break's over: back to the table.", INFO)
		"set_hero":
			return Result.fail(&"use_sheet", "Catch a hero up on their character sheet (Edit sheet).")
		"reset_heroes":
			start_over_requested.emit()
			notice.emit("players", "The DM started the heroes over with fresh sheets.", INFO)
		"set_scene":
			phase = PHASE_PREP
			scene_note = str(args.get("note", "")).strip_edges().left(140)
			if started_at_ms == 0:
				started_at_ms = int(clock.call())
			notice.emit("players", "The DM is setting the scene%s" % (": " + scene_note if not scene_note.is_empty() else ". Hang tight!"), INFO)
		"reveal_scene":
			phase = PHASE_PLAYING
			scene_note = ""
			notice.emit("all", "The scene is ready!", SUCCESS)
		"back_to_lobby":
			phase = PHASE_LOBBY
			break_until_ms = 0
		"ready_check":
			for id in _order:
				_people[id]["ready"] = _people[id]["role"] == ROLE_DM
			notice.emit("players", "The DM asks: are you ready? Press Ready in the lobby.", INFO)
		"announce":
			var text := str(args.get("text", "")).strip_edges().left(200)
			if text.is_empty():
				return Result.fail(&"empty", "Type a message first.")
			notice.emit("all", "%s: %s" % [me["name"], text], INFO)
		"lower_hands":
			for id in _order:
				_people[id]["hand"] = false
		_:
			return Result.fail(&"unknown", "Lantern doesn't know how to do \"%s\"." % op)
	return Result.success()


# ------------------------------------------------------------------------------------------------ reading

## What `client_id` may see. The DM and co-DMs get everything; players get the player view only.
func view_for(client_id: String) -> Dictionary:
	var me: Dictionary = _people.get(client_id, {})
	var dm := not me.is_empty() and is_dm_role(me["role"])
	var people: Array = []
	var waiting: Array = []
	for id in _order:
		var p := _people[id]
		if p["status"] == WAITING:
			if dm:
				waiting.append(public(p))
		else:
			people.append(public(p))
	var seats: Array = []
	for s: Variant in setup.get("seats", []):
		var seat := (s as Dictionary).duplicate()
		seat["taken_by"] = _seat_holder(String(seat["id"]))
		seat["stand_in"] = stand_ins.get(String(seat["id"]), "")
		seat["controller"] = effective_stand_in(String(seat["id"]))
		seats.append(seat)
	var v := {
		"phase": String(phase),
		"scene_note": scene_note,
		"break_until_ms": break_until_ms,
		"started_at_ms": started_at_ms,
		"setup": setup.duplicate(true) if dm else TableSetup.player_view(setup),
		"people": people,
		"seats": seats,
		"you": (public(me).merged({"controls": heroes_controlled_by(String(me["actor"]))})) if not me.is_empty() else {},
		"heroes": hero_cards.duplicate(true),
	}
	if dm:
		v["waiting"] = waiting
		v["code"] = code_text
		v["reach"] = reach.duplicate()
		v["x_cards"] = _xcards
	return v


## Who stands in for a hero right now: the DM's explicit choice (an actor or "dm"); otherwise, when its
## player is away or the seat is empty during play, "dm" if the table's rule is that the DM plays absent
## heroes; otherwise "" (nobody: its own player, or the hero waits in the background).
func effective_stand_in(hero_id: String) -> String:
	if stand_ins.has(hero_id):
		return stand_ins[hero_id]
	var holder := _by_actor(_seat_holder(hero_id))
	var missing: bool = holder.is_empty() or holder["status"] == AWAY
	if missing and phase != PHASE_LOBBY and String(setup.get("seats/absent", "background")) == "dm_pilots":
		return "dm"
	return ""


## Everyone who may act for a hero right now (actor ids): its player while here, its stand-in, and always
## the DM and co-DMs (who can take over any hero: someone is AFK, can't make it, or needs a hand).
## The table, sheets and turns all ask this one function, so the rule is the same everywhere.
func controllers_of(hero_id: String) -> PackedStringArray:
	var out := PackedStringArray()
	var holder := _by_actor(_seat_holder(hero_id))
	if not holder.is_empty() and holder["status"] == HERE:
		out.append(String(holder["actor"]))
	var stand := effective_stand_in(hero_id)
	if not stand.is_empty() and stand != "dm" and not out.has(stand):
		out.append(stand)
	for id in _order:
		var p := _people[id]
		if is_dm_role(p["role"]) and not out.has(String(p["actor"])):
			out.append(String(p["actor"]))
	return out


## A hero's name: from their sheet, else the seat's character name.
func hero_name(hero_id: String) -> String:
	if hero_cards.has(hero_id) and not str((hero_cards[hero_id] as Dictionary).get("name", "")).is_empty():
		return str((hero_cards[hero_id] as Dictionary)["name"])
	return _seat_label(_seat_by_id(hero_id)) if not _seat_by_id(hero_id).is_empty() else hero_id


func can_control(actor: String, hero_id: String) -> bool:
	return not _seat_by_id(hero_id).is_empty() and controllers_of(hero_id).has(actor)


## The heroes `actor` may act for: their own, any they stand in for, and every hero for the DM.
func heroes_controlled_by(actor: String) -> PackedStringArray:
	var out := PackedStringArray()
	for s: Variant in setup.get("seats", []):
		var hid := String((s as Dictionary)["id"])
		if can_control(actor, hid):
			out.append(hid)
	return out


static func public(p: Dictionary) -> Dictionary:
	return {"actor": p["actor"], "name": p["name"], "role": String(p["role"]), "seat": p["seat"], "color": p["color"],
		"ready": p["ready"], "status": String(p["status"]), "ping": p["ping"], "hand": p["hand"], "wants": p.get("wants", "")}


func person(client_id: String) -> Dictionary:
	return _people.get(client_id, {})


func people() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id in _order:
		out.append(_people[id])
	return out


func is_banned(client_id: String) -> bool:
	return _banned.has(client_id)


func x_card_count() -> int:
	return _xcards


## Rounded pings in; true when anything someone would see changed.
func update_pings(pings: Dictionary) -> bool:
	var any := false
	for id: String in pings:
		if not _people.has(id):
			continue
		var shown := int(round(float(pings[id]) / PING_STEP_MS)) * PING_STEP_MS
		if int(_people[id]["ping"]) != shown:
			_people[id]["ping"] = shown
			any = true
	if any:
		changed.emit()
	return any


func ready_count() -> Vector2i:
	var ready := 0
	var total := 0
	for id in _order:
		var p := _people[id]
		if p["role"] == ROLE_PLAYER and p["status"] == HERE:
			total += 1
			if p["ready"]:
				ready += 1
	return Vector2i(ready, total)


static func is_dm_role(role: Variant) -> bool:
	return StringName(str(role)) in [ROLE_DM, ROLE_CO_DM]


static func role_name(role: Variant) -> String:
	match StringName(str(role)):
		ROLE_DM: return "DM"
		ROLE_CO_DM: return "Co-DM"
		ROLE_SPECTATOR: return "Spectator"
	return "Player"


## The game-rules role for commands: co-DMs act as the DM.
static func command_role(role: Variant) -> StringName:
	match StringName(str(role)):
		ROLE_DM, ROLE_CO_DM: return CommandContext.DM
		ROLE_SPECTATOR: return CommandContext.SPECTATOR
	return CommandContext.PLAYER


# ------------------------------------------------------------------------------------------------ inside

func _new_person(client_id: String, actor: String, display_name: String, role: StringName) -> Dictionary:
	return {"client_id": client_id, "actor": actor, "name": display_name, "role": role, "seat": "", "color": _free_color(),
		"ready": role == ROLE_DM, "status": HERE, "ping": 0, "hand": false, "wants": "", "resume": Crypto.new().generate_random_bytes(16).hex_encode()}


## A public id for a newcomer: from a hash of their whole (private) client id, and never one already in use,
## so two people can never be mistaken for each other (whose turn, whose seat, whose secret).
func _new_actor(client_id: String) -> String:
	var actor := "p_" + client_id.sha256_text().left(12)
	while not _by_actor(actor).is_empty():
		actor += "x"
	return actor


func _add(p: Dictionary) -> void:
	var id := String(p["client_id"])
	_people[id] = p
	if not _order.has(id):
		_order.append(id)


func _remove(client_id: String) -> void:
	_people.erase(client_id)
	_order.erase(client_id)


func _by_actor(actor: String) -> Dictionary:
	if actor.is_empty():
		return {}
	for id in _order:
		if String(_people[id]["actor"]) == actor:
			return _people[id]
	return {}


func _count_players() -> int:
	var n := 0
	for id in _order:
		if _people[id]["role"] == ROLE_PLAYER and _people[id]["status"] != WAITING:
			n += 1
	return n


func _seat(p: Dictionary, seat_id: String) -> Result:
	if seat_id.is_empty():
		p["seat"] = ""
		return Result.success()
	var seat := _seat_by_id(seat_id)
	if seat.is_empty():
		return Result.fail(&"no_seat", "That seat isn't at this table any more.")
	var holder := _seat_holder(seat_id)
	if not holder.is_empty() and holder != String(p["actor"]):
		return Result.fail(&"taken", "%s is already taken." % _seat_label(seat))
	p["seat"] = seat_id
	p["color"] = String(seat.get("color", p["color"]))
	return Result.success()


## A newcomer whose name matches a seat's player gets that seat straight away.
func _auto_seat(p: Dictionary) -> void:
	for s: Variant in setup.get("seats", []):
		var seat := s as Dictionary
		var player := String(seat.get("player", ""))
		if not player.is_empty() and player.to_lower() == String(p["name"]).to_lower() and _seat_holder(String(seat["id"])).is_empty():
			p["seat"] = seat["id"]
			p["color"] = String(seat.get("color", p["color"]))
			return


func _seat_by_id(seat_id: String) -> Dictionary:
	for s: Variant in setup.get("seats", []):
		if String((s as Dictionary).get("id", "")) == seat_id:
			return s as Dictionary
	return {}


func _seat_holder(seat_id: String) -> String:
	for id in _order:
		if String(_people[id]["seat"]) == seat_id and _people[id]["status"] != WAITING:
			return String(_people[id]["actor"])
	return ""


static func _seat_label(seat: Dictionary) -> String:
	var c := String(seat.get("character", ""))
	return c if not c.is_empty() else "%s's seat" % String(seat.get("player", "That"))


func _drop_missing_seats() -> void:
	for id in _order:
		var s := String(_people[id]["seat"])
		if not s.is_empty() and _seat_by_id(s).is_empty():
			_people[id]["seat"] = ""


func _free_color() -> String:
	var used: Array[String] = []
	for id in _order:
		used.append(String(_people[id]["color"]))
	for c in TableSetup.SEAT_COLORS:
		if not used.has(c):
			return c
	return TableSetup.SEAT_COLORS[_order.size() % TableSetup.SEAT_COLORS.size()]


static func _clean_name(raw: String) -> String:
	var out := ""
	for ch: String in raw.strip_edges():
		if ch.unicode_at(0) >= 32:
			out += ch
	return out.strip_edges().left(MAX_NAME)


func _unique_name(wanted: String, except_client: String = "") -> String:
	var base := wanted if not wanted.is_empty() else "Player"
	var candidate := base
	var n := 2
	while _name_taken(candidate, except_client):
		candidate = "%s (%d)" % [base, n]
		n += 1
	return candidate


func _name_taken(candidate: String, except_client: String) -> bool:
	for id in _order:
		if id != except_client and String(_people[id]["name"]).to_lower() == candidate.to_lower():
			return true
	return false
