class_name TablePermissions
extends RefCounted
## Who may do what on the table. Every table command asks `check()` before it plans any events.
##
## The default rules: the DM may do anything; a player moves and turns their own tokens, opens unlocked
## doors they know about, asks the DM to open locked ones, and pings, draws, places markers, notes and
## templates (and removes their own). Phase 3 roles (core/roles) replace the rules by setting `hook`:
##     TablePermissions.hook = func(state, ctx, action, subject) -> Result: ...
## A hook returns Result.success() to allow or a plain-English Result.fail() to refuse. Returning null
## falls back to the default rules.

const PLAYER_ACTIONS := [
	&"token.move", &"token.turn", &"token.update_own", &"door.toggle", &"door.request",
	&"ping", &"drawing.add", &"drawing.remove_own", &"marker.add", &"marker.remove_own",
	&"note.add", &"note.remove_own", &"template.add", &"template.remove_own", &"request.withdraw",
]

static var hook: Callable = Callable()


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
			if String(subject.get("owner", "")) != ctx.actor:
				return Result.fail(&"not_yours", "That isn't your token. You can move your own character.")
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
