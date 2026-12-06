class_name TablePermissions
extends RefCounted
## Who may do what on the table. Every table command asks `check()` before it plans any events.
##
## The default rules: the DM may do anything; a player moves and turns the tokens they control, opens unlocked
## doors they know about, asks the DM to open locked ones, and pings, draws, places markers, notes and
## templates (and removes their own). Phase 3 roles (core/roles) replace the rules by setting `hook`:
##     TablePermissions.hook = func(state, ctx, action, subject) -> Result: ...
## A hook returns Result.success() to allow or a plain-English Result.fail() to refuse. Returning null
## falls back to the default rules.
##
## Who controls a hero's token comes from the lobby when there is one (TableLobby.can_control: its player
## while here, a stand-in the DM picked, the DM piloting a dropped player's hero). The host connects it once
## with `use_lobby(lobby)`; a token stands for a hero through its "hero" field (or a party model id, see
## TokenModule.hero_of). Tokens the lobby doesn't know, and tables with no lobby, go by the token's owner.

const PLAYER_ACTIONS := [
	&"token.move", &"token.turn", &"token.update_own", &"door.toggle", &"door.request",
	&"ping", &"drawing.add", &"drawing.remove_own", &"marker.add", &"marker.remove_own",
	&"note.add", &"note.remove_own", &"template.add", &"template.remove_own", &"request.withdraw",
]

static var hook: Callable = Callable()
## func(actor: String, hero_id: String) -> Variant: true or false from the lobby, or null when the lobby
## doesn't know that hero. Set by use_lobby().
static var control: Callable = Callable()


## Lets the lobby decide who controls each hero's token (pass null to go back to token owners). Takes a
## TableLobby (anything with `setup` and `can_control(actor, hero_id)`); it's untyped here so the table's
## rules never depend on the lobby and network code compiling. Held weakly, so a finished session's lobby
## isn't kept alive by the table.
static func use_lobby(lobby: RefCounted) -> void:
	if lobby == null or not lobby.has_method("can_control"):
		control = Callable()
		return
	var ref: WeakRef = weakref(lobby)
	control = func(actor: String, hero_id: String) -> Variant:
		var l: Object = ref.get_ref()
		if l == null:
			return null
		var setup: Variant = l.get("setup")
		if not (setup is Dictionary) or not knows_hero(setup as Dictionary, hero_id):
			return null
		return bool(l.call("can_control", actor, hero_id))


## True when a lobby setup has a seat for `hero_id` (seat id = hero id).
static func knows_hero(setup: Dictionary, hero_id: String) -> bool:
	for s: Variant in setup.get("seats", []):
		if s is Dictionary and String((s as Dictionary).get("id", "")) == hero_id:
			return true
	return false


## May `actor` move, turn and adjust this token? `lobby_says` is the lobby's answer for the token's hero
## (true/false), or null when there's no lobby or it doesn't know the hero: then the token's owner decides.
## The host passes control's answer (controls_token); clients pass their lobby view's "controls" list, so
## the UI and the host agree.
static func decide(tok: Dictionary, actor: String, lobby_says: Variant) -> bool:
	if lobby_says is bool:
		return lobby_says
	var owner := String(tok.get("owner", ""))
	return not owner.is_empty() and owner == actor


## The host's answer for a token: the lobby (through `control`) for heroes it knows, else the owner.
static func controls_token(tok: Dictionary, actor: String) -> bool:
	var hero := TokenModule.hero_of(tok)
	var says: Variant = null
	if not hero.is_empty() and control.is_valid():
		says = control.call(actor, hero)
	return decide(tok, actor, says)


static func check(state: Dictionary, ctx: CommandContext, action: StringName, subject: Dictionary = {}) -> Result:
	if hook.is_valid():
		var r: Variant = hook.call(state, ctx, action, subject)
		if r is Result:
			return r
	return default_rules(state, ctx, action, subject)


static func default_rules(state: Dictionary, ctx: CommandContext, action: StringName, subject: Dictionary) -> Result:
	if ctx.is_dm():
		return Result.success()
	if ctx.role == CommandContext.SPECTATOR:
		return Result.fail(&"spectator", "Spectators can watch the table but not change it.")
	if not (action in PLAYER_ACTIONS):
		return Result.fail(&"dm_only", "Only the DM can do that. Ask them at the table.")
	match action:
		&"token.move", &"token.turn", &"token.update_own":
			if not controls_token(subject, ctx.actor):
				return Result.fail(&"not_yours", "That token isn't yours to move right now. You can move the characters you play; the DM can make you a stand-in.")
		&"drawing.add":
			if not bool(TableData.setting(state, "players_draw", true)):
				return Result.fail(&"no_drawing", "The DM has turned drawing off for players.")
		&"ping":
			if not bool(TableData.setting(state, "players_ping", true)):
				return Result.fail(&"no_pings", "The DM has turned pings off for players.")
		&"drawing.remove_own", &"marker.remove_own", &"note.remove_own", &"template.remove_own", &"request.withdraw":
			if String(subject.get("by", "")) != ctx.actor:
				return Result.fail(&"not_yours", "Only the DM can remove what someone else added.")
	return Result.success()
