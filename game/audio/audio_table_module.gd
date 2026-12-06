class_name AudioTableModule
extends RefCounted
## The table's sound, the same on every PC: the DM's soundboard picks (the music and ambience for a place)
## and one-shot cues (a ghoul's shriek, a thunder clap). Same shape as the core modules: the host checks the
## commands, the reducers are pure, and every PC's AudioDirector (game/audio/audio_director.gd) follows the
## result, so everyone hears the same thing at the same moment.
##
##   audio.set  {space?: map id | "overland" | "*", ambience?: scene | "auto", music?: state | "auto",
##              combat?: bool}   DM only. Picks what plays at `space` ("*": everywhere without a pick of
##                               its own). combat: true picks the music for fights there (the Boss button).
##                               "auto" (or "") hands that part back to the automatic choice (AudioPlace).
##   audio.cue  {cue}            DM only. Plays a sound id, a game moment or a soundboard cue once, for all.
##
## State, under ROOT: {"picks": {space: {"ambience", "music", "combat_music"}}, "cue_n": int, "last_cue": {cue, n}}
## Both events are chatter (ActionRegistry.ambient): Undo and Redo step over them, so Ctrl+Z after "move a
## token, then change the music" undoes the move, and a cue never plays again on undo. Everyone hears the
## result anyway, so the state and the events are public (EVENTS_CARRY_VIS).
##
## Wire it in core/modules.gd:   AudioTableModule.register(reg)   and   AudioTableModule.initial(state)

const ROOT := "audio"
const SET := &"audio.set"
const CUE := &"audio.cue"
const CHANGED := &"audio.changed"
const CUED := &"audio.cue.played"
const AMBIENT: Array[StringName] = [CHANGED, CUED]
const EVERYWHERE := "*"
const AUTO := "auto"
const PARTS: Array[String] = ["ambience", "music", "combat_music"]
const MAX_ID := 64

## Events here carry nothing secret: send them as they are (core/net/visibility.gd).
const EVENTS_CARRY_VIS := true


static func register(reg: ActionRegistry) -> void:
	reg.command(SET, _handle_set)
	reg.command(CUE, _handle_cue)
	reg.event(CHANGED, _reduce_changed, _invert_changed, _describe_changed)
	reg.event(CUED, _reduce_cued, Callable(), _describe_cued)
	reg.ambient(AMBIENT)


static func initial(state: Dictionary) -> void:
	state[ROOT] = fresh()


static func fresh() -> Dictionary:
	return {"picks": {}, "cue_n": 0, "last_cue": {}}


static func root(state: Dictionary) -> Dictionary:
	var r: Variant = state.get(ROOT, null)
	return r if r is Dictionary else fresh()


## Everyone hears the same thing: the projection is the whole subtree.
static func project(state: Dictionary, _viewer: Dictionary) -> Dictionary:
	return root(state).duplicate(true)


## The DM's pick for `space` (or the everywhere pick): {"ambience", "music", "combat_music"}, "" = automatic.
static func pick(state: Dictionary, space: String) -> Dictionary:
	var picks: Dictionary = root(state).get("picks", {})
	var here: Dictionary = picks.get(space, {}) if picks.get(space) is Dictionary else {}
	var all: Dictionary = picks.get(EVERYWHERE, {}) if picks.get(EVERYWHERE) is Dictionary else {}
	var out := {}
	for part: String in PARTS:
		var v := String(here.get(part, ""))
		out[part] = v if not v.is_empty() else String(all.get(part, ""))
	return out


static func cue_n(state: Dictionary) -> int:
	return int(root(state).get("cue_n", 0))


# ------------------------------------------------------------------------------------------------ commands

static func _handle_set(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM changes the table's music and ambience.")
	var space := String(cmd.payload.get("space", EVERYWHERE)).strip_edges()
	if space.is_empty():
		space = EVERYWHERE
	if not _valid(space, true):
		return Result.fail(&"bad_space", "That place isn't one Lantern knows.")
	var picks: Dictionary = root(state).get("picks", {})
	var before: Dictionary = (picks.get(space, {}) as Dictionary).duplicate() if picks.get(space) is Dictionary else {}
	var after := before.duplicate()
	var any := false
	for key: String in ["ambience", "music"]:
		if not cmd.payload.has(key):
			continue
		any = true
		var v := String(cmd.payload[key]).strip_edges()
		if v == AUTO:
			v = ""
		if not v.is_empty() and not _valid(v, false):
			return Result.fail(&"bad_" + key, "\"%s\" isn't a %s Lantern knows." % [v, key])
		var part := "combat_music" if key == "music" and bool(cmd.payload.get("combat", false)) else key
		if v.is_empty():
			after.erase(part)
		else:
			after[part] = v
	if not any:
		return Result.fail(&"nothing", "Pick some music or an ambience.")
	if after == before:
		return Result.success([])
	return Result.success([{"type": CHANGED, "payload": {"space": space, "before": before, "after": after}}])


static func _handle_cue(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM plays sounds for everyone.")
	var cue := String(cmd.payload.get("cue", "")).strip_edges()
	if cue.is_empty() or not _valid(cue, false):
		return Result.fail(&"bad_cue", "Pick a sound to play.")
	return Result.success([{"type": CUED, "payload": {"cue": cue, "n": cue_n(state) + 1}}])


static func _valid(id: String, allow_star: bool) -> bool:
	if id.length() > MAX_ID:
		return false
	if allow_star and id == EVERYWHERE:
		return true
	for ch: String in id:
		if not (ch.is_valid_identifier() or ch.is_valid_int() or ch in [".", "_", "-"]):
			return false
	return true


# ------------------------------------------------------------------------------------------------ events

static func _root_mut(state: Dictionary) -> Dictionary:
	var r: Variant = state.get(ROOT, null)
	if not (r is Dictionary):
		state[ROOT] = fresh()
	return state[ROOT]


static func _reduce_changed(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var picks: Dictionary = _root_mut(state).get_or_add("picks", {})
	var space := String(e.payload.get("space", EVERYWHERE))
	var after: Dictionary = e.payload.get("after", {})
	if after.is_empty():
		picks.erase(space)
	else:
		picks[space] = after.duplicate()
	return PackedStringArray([ROOT + "/picks"])


static func _invert_changed(e: GameEvent) -> Array:
	return [{"type": CHANGED, "payload": {"space": e.payload.get("space", EVERYWHERE), "before": e.payload.get("after", {}),
		"after": e.payload.get("before", {})}}]


static func _reduce_cued(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var r := _root_mut(state)
	r["cue_n"] = maxi(int(r.get("cue_n", 0)), int(e.payload.get("n", 0)))
	r["last_cue"] = {"cue": String(e.payload.get("cue", "")), "n": int(e.payload.get("n", 0))}
	return PackedStringArray([ROOT + "/cue_n"])


static func _describe_changed(e: GameEvent) -> String:
	var after: Dictionary = e.payload.get("after", {})
	var bits: Array[String] = []
	for part: String in PARTS:
		if after.has(part):
			bits.append(String(after[part]))
	return "Changed the sound to %s" % ", ".join(bits) if not bits.is_empty() else "Set the sound back to automatic"


static func _describe_cued(e: GameEvent) -> String:
	return "Played %s" % String(e.payload.get("cue", "a sound"))
