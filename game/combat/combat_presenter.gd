class_name CombatPresenter
extends Node
## The fight's sound and the hook for its effects (Phase 8). It watches the table's events and:
##   - plays the moments: turn.initiative, turn.round, turn.yours, combat.hit / miss / crit / down,
##     damage.<type>, spell.heal, spell.concentration_lost, encounter.victory;
##   - switches the music to "combat" when a fight starts and back to what played before when it ends;
##   - emits `combat_fx` for every visible blow, heal or save, for Phase 10's effects (sparks, numbers
##     over tokens, camera shake) to hook into. Presentation only: it never changes the state.
##
##   var p := CombatPresenter.new()
##   add_child(p)
##   p.bind(store, viewer)        # viewer: {"id", "role"}; players get no fx for hidden steps
##
## Undo and redo don't replay sounds or effects.

## kind: "hit", "crit", "miss", "heal", "save", "down", "death_save", "concentration_lost"...
## target: the combatant id; amount: damage dealt (or healed), after defences.
signal combat_fx(kind: StringName, target: String, damage_type: String, amount: int)
## It's now the turn of a combatant this viewer plays.
signal your_turn(combatant_id: String)
signal round_started(round_number: int)

var store: StateStore
var viewer: Dictionary = {"id": "dm", "role": "dm"}
## Tests set this to hear what would play: func(what: String) -> void (music changes come as "music.combat" and
## "music.after"). Otherwise the Audio autoload plays it.
var play_cue: Callable = Callable()
var cues: PackedStringArray = []

var _music_before: StringName = &""
var _turn_key := ""
var _round := 0


func bind(source: StateStore, who: Dictionary = {"id": "dm", "role": "dm"}) -> void:
	if store != null and store.events_applied.is_connected(_on_applied):
		store.events_applied.disconnect(_on_applied)
	store = source
	viewer = who
	store.events_applied.connect(_on_applied)
	_remember_turn()


func _exit_tree() -> void:
	if store != null and store.events_applied.is_connected(_on_applied):
		store.events_applied.disconnect(_on_applied)


func _on_applied(events: Array[GameEvent]) -> void:
	var replay := false
	for e: GameEvent in events:
		if e.is_undo() or e.is_redo():
			replay = true
			continue
		if e.type == CombatModule.LOGGED:
			_on_line(e.payload.get("entry", {}))
	if replay:
		_remember_turn()
		return
	_check_turn()


func _on_line(raw: Variant) -> void:
	if not (raw is Dictionary):
		return
	var entry: Dictionary = raw
	var dm := CombatView.is_dm(viewer)
	if bool(entry.get("secret", false)) and not dm:
		return
	var kind := String(entry.get("kind", ""))
	match kind:
		"start":
			_cue("turn.initiative")
			_start_music()
		"end":
			_end_music()
			if _party_won():
				_cue("encounter.victory")
			elif _party_lost():
				_cue("encounter.defeat")
		"reveal":
			# Hidden monsters break cover (an ambush wave): the ambush sting, else the initiative moment.
			_cue_first(["encounter.ambush", "turn.initiative"])
	var fx: Variant = entry.get("fx")
	if not (fx is Dictionary):
		return
	var f: Dictionary = fx
	var fx_kind := String(f.get("kind", ""))
	var dtype := String(f.get("damage_type", ""))
	var amount := int(f.get("amount", 0))
	var targets: Array = f.get("targets", [f.get("target", "")])
	for t: Variant in targets:
		combat_fx.emit(StringName(fx_kind), String(t), dtype, amount)
	match fx_kind:
		"hit":
			_cue("combat.hit")
			if not dtype.is_empty():
				_cue("damage." + dtype)
		"crit":
			_cue("combat.crit")
			if not dtype.is_empty():
				_cue("damage." + dtype)
		"miss":
			_cue("combat.miss")
		"heal":
			_cue("spell.heal")
		"save":
			if not dtype.is_empty():
				_cue("damage." + dtype)
		"concentration_lost":
			_cue("spell.concentration_lost")
	if String(entry.get("text", "")).contains(" drops") or String(entry.get("text", "")).contains(" dies"):
		combat_fx.emit(&"down", String(f.get("target", "")), "", 0)
		_cue("combat.down")


# ------------------------------------------------------------------------------------------------ turns

func _turn_now() -> Dictionary:
	var s := store.state if CombatView.is_dm(viewer) else CombatView.state_for(store.state, viewer)
	var cur := CombatState.current(s)
	return {"active": CombatState.is_active(s), "round": CombatState.round_number(s), "id": String(cur.get("id", "")), "owner": String(cur.get("owner", ""))}


func _remember_turn() -> void:
	if store == null:
		return
	var t := _turn_now()
	_turn_key = "%d:%s" % [t["round"], t["id"]]
	_round = int(t["round"])


func _check_turn() -> void:
	var t := _turn_now()
	var key := "%d:%s" % [t["round"], t["id"]]
	if key == _turn_key or not bool(t["active"]):
		_turn_key = key
		_round = int(t["round"])
		return
	_turn_key = key
	if int(t["round"]) > _round and _round > 0:
		round_started.emit(int(t["round"]))
		_cue("turn.round")
	_round = int(t["round"])
	if not String(t["id"]).is_empty() and String(t["owner"]) == String(viewer.get("id", "")) and not CombatView.is_dm(viewer):
		your_turn.emit(String(t["id"]))
		_cue("turn.yours")


func _party_won() -> bool:
	for c: Dictionary in CombatState.in_order(store.state):
		if String(c.get("kind", "")) != "pc" and not bool(c.get("ally", false)) and not CombatState.is_defeated(store.state, c):
			return false
	return true


## Everyone in the party is down (dying, dead or knocked out) and someone else is still up.
func _party_lost() -> bool:
	var pcs := 0
	for c: Dictionary in CombatState.in_order(store.state):
		if String(c.get("kind", "")) != "pc":
			continue
		pcs += 1
		if not CombatState.is_defeated(store.state, c) and int(CombatState.hp(store.state, c)["cur"]) > 0:
			return false
	return pcs > 0


# ------------------------------------------------------------------------------------------------ audio

## The first of `whats` the audio set has (tests hear the first one).
func _cue_first(whats: Array[String]) -> void:
	if play_cue.is_valid():
		_cue(whats[0])
		return
	var audio := get_node_or_null("/root/Audio")
	if audio == null or not audio.has_method("resolve"):
		return
	for w: String in whats:
		var ids: Variant = audio.call("resolve", w)
		if ids is PackedStringArray and not (ids as PackedStringArray).is_empty():
			_cue(w)
			return


func _cue(what: String) -> void:
	cues.append(what)
	if play_cue.is_valid():
		play_cue.call(what)
		return
	var audio := get_node_or_null("/root/Audio")
	if audio == null or not audio.has_method("play"):
		return
	var ids: Variant = audio.call("resolve", what)
	if ids is PackedStringArray and not (ids as PackedStringArray).is_empty():
		audio.call("play", what)


func _start_music() -> void:
	if play_cue.is_valid():
		_cue("music.combat")
		return
	var audio := get_node_or_null("/root/Audio")
	if audio == null or not audio.has_method("set_music"):
		return
	if audio.has_method("is_following") and bool(audio.call("is_following")):
		return  # at a table the Audio director picks the fight's music itself (D2-SYS-72: one writer)
	var now: Variant = audio.get("music_state")
	if now is StringName and now != &"combat" and now != &"boss":
		_music_before = now
	audio.call("set_music", &"combat")


func _end_music() -> void:
	if play_cue.is_valid():
		_cue("music.after")
		return
	var audio := get_node_or_null("/root/Audio")
	if audio == null or not audio.has_method("set_music"):
		return
	if audio.has_method("is_following") and bool(audio.call("is_following")):
		return  # the Audio director gives the place its music back
	audio.call("set_music", _music_before if _music_before != &"" else &"explore")
	_music_before = &""
