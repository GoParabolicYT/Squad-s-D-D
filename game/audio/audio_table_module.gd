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
##   audio.custom {type: "music" | "effect" | "stop", hash?, ext?, name?, volume?}   DM only. One of the DM's
##                               imported sounds (game/audio/custom_audio.gd): music loops in place of the
##                               table's, an effect plays once on top, "stop" hands the music back. The state
##                               names the file by hash ("file_hash" beside the DM's user:// copy), so every
##                               PC fetches it through the asset transfer (core/net/assets).
##
## State, under ROOT: {"picks": {space: {"ambience", "music", "combat_music"}}, "cue_n": int, "last_cue": {cue, n},
##                     "custom": {"n", "music"?: entry, "fx": [recent effect entries]}}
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
const CUSTOM := &"audio.custom"
const CUSTOM_PLAYED := &"audio.custom.played"
const AMBIENT: Array[StringName] = [CHANGED, CUED, CUSTOM_PLAYED]
## Where the DM's imported sounds live (game/audio/custom_audio.gd): <sha256>.<ext>.
const CUSTOM_DIR := "user://custom_audio/"
const CUSTOM_EXTS: Array[String] = ["ogg", "mp3", "wav"]
const CUSTOM_TYPES: Array[String] = ["music", "effect", "stop"]
const MAX_RECENT_FX := 4
const MAX_NAME := 80
const EVERYWHERE := "*"
const AUTO := "auto"
const PARTS: Array[String] = ["ambience", "music", "combat_music"]
const MAX_ID := 64

## Events here carry nothing secret: send them as they are (core/net/visibility.gd).
const EVENTS_CARRY_VIS := true


static func register(reg: ActionRegistry) -> void:
	reg.command(SET, _handle_set)
	reg.command(CUE, _handle_cue)
	reg.command(CUSTOM, _handle_custom)
	reg.event(CHANGED, _reduce_changed, _invert_changed, _describe_changed)
	reg.event(CUED, _reduce_cued, Callable(), _describe_cued)
	reg.event(CUSTOM_PLAYED, _reduce_custom, Callable(), _describe_custom)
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


## The DM's own music playing now ({"name", "file", "file_hash", "ext", "volume", "n"}), {} for none.
static func custom_music(state: Dictionary) -> Dictionary:
	var c: Variant = root(state).get("custom", {})
	var m: Variant = (c as Dictionary).get("music", {}) if c is Dictionary else {}
	return m if m is Dictionary else {}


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
	# a music pick also ends the DM's own music (custom_music), even when the pick itself doesn't change
	var stop_custom := cmd.payload.has("music") and not custom_music(state).is_empty()
	if after == before and not stop_custom:
		return Result.success([])
	var payload := {"space": space, "before": before, "after": after}
	if stop_custom:
		payload["stop_custom"] = true
	return Result.success([{"type": CHANGED, "payload": payload}])


static func _handle_cue(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM plays sounds for everyone.")
	var cue := String(cmd.payload.get("cue", "")).strip_edges()
	if cue.is_empty() or not _valid(cue, false):
		return Result.fail(&"bad_cue", "Pick a sound to play.")
	return Result.success([{"type": CUED, "payload": {"cue": cue, "n": cue_n(state) + 1}}])


static func _handle_custom(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM plays sounds for everyone.")
	var type := String(cmd.payload.get("type", ""))
	if not CUSTOM_TYPES.has(type):
		return Result.fail(&"bad_type", "Play it as music or as an effect.")
	var c: Variant = root(state).get("custom", {})
	var n := (int((c as Dictionary).get("n", 0)) if c is Dictionary else 0) + 1
	if type == "stop":
		if custom_music(state).is_empty():
			return Result.success([])
		return Result.success([{"type": CUSTOM_PLAYED, "payload": {"type": type, "n": n}}])
	var sha := String(cmd.payload.get("hash", "")).strip_edges().to_lower()
	if not AssetRef.is_hash(sha):
		return Result.fail(&"bad_sound", "That sound isn't one Lantern can share.")
	var ext := String(cmd.payload.get("ext", "")).strip_edges().to_lower()
	if not CUSTOM_EXTS.has(ext):
		return Result.fail(&"bad_sound", "Lantern plays OGG, MP3 and WAV sounds.")
	var sound_name := String(cmd.payload.get("name", "")).strip_edges().left(MAX_NAME)
	var volume := clampf(float(cmd.payload.get("volume", 1.0)), 0.0, 1.0)
	return Result.success([{"type": CUSTOM_PLAYED, "payload": {"type": type, "hash": sha, "ext": ext,
		"name": sound_name, "volume": volume, "n": n}}])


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
	if bool(e.payload.get("stop_custom", false)):
		var c: Variant = _root_mut(state).get("custom", null)
		if c is Dictionary:
			(c as Dictionary).erase("music")
	return PackedStringArray([ROOT + "/picks"])


static func _invert_changed(e: GameEvent) -> Array:
	return [{"type": CHANGED, "payload": {"space": e.payload.get("space", EVERYWHERE), "before": e.payload.get("after", {}),
		"after": e.payload.get("before", {})}}]


static func _reduce_cued(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var r := _root_mut(state)
	r["cue_n"] = maxi(int(r.get("cue_n", 0)), int(e.payload.get("n", 0)))
	r["last_cue"] = {"cue": String(e.payload.get("cue", "")), "n": int(e.payload.get("n", 0))}
	return PackedStringArray([ROOT + "/cue_n"])


static func _reduce_custom(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var c: Dictionary = _root_mut(state).get_or_add("custom", {})
	var n := int(e.payload.get("n", 0))
	c["n"] = maxi(int(c.get("n", 0)), n)
	var type := String(e.payload.get("type", ""))
	if type == "stop":
		c.erase("music")
		return PackedStringArray([ROOT + "/custom"])
	var sha := String(e.payload.get("hash", ""))
	var ext := String(e.payload.get("ext", ""))
	# "file_hash" beside the DM's own copy: the asset transfer shares it (AssetRef.find_all / find_sources)
	var entry := {"name": String(e.payload.get("name", "")), "type": type, "ext": ext, "n": n,
		"volume": float(e.payload.get("volume", 1.0)), "file": CUSTOM_DIR + sha + "." + ext, "file_hash": sha}
	if type == "music":
		c["music"] = entry
	else:
		var fx: Array = c.get_or_add("fx", [])
		fx.append(entry)
		while fx.size() > MAX_RECENT_FX:
			fx.pop_front()
	return PackedStringArray([ROOT + "/custom"])


static func _describe_custom(e: GameEvent) -> String:
	if String(e.payload.get("type", "")) == "stop":
		return "Stopped the DM's music"
	return "Played %s" % (String(e.payload.get("name", "")) if not String(e.payload.get("name", "")).is_empty() else "a sound")


static func _describe_changed(e: GameEvent) -> String:
	var after: Dictionary = e.payload.get("after", {})
	var bits: Array[String] = []
	for part: String in PARTS:
		if after.has(part):
			bits.append(String(after[part]))
	return "Changed the sound to %s" % ", ".join(bits) if not bits.is_empty() else "Set the sound back to automatic"


static func _describe_cued(e: GameEvent) -> String:
	return "Played %s" % String(e.payload.get("cue", "a sound"))
