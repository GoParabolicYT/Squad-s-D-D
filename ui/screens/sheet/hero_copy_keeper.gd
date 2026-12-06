class_name HeroCopyKeeper
extends Node
## Keeps this PC's copy of the player's own heroes fresh while they sit at a table (Phase 14): 1.5 s after
## the last change to one of their heroes (sheet, notes, bio), and once more when the seat closes, the hero
## is saved through HeroCopy (user://characters/<id>/, 20 versions kept). The host's autosaves cover the DM.
##
##   Store.add_child(HeroCopyKeeper.new(Store.seat.store, Store.seat.actor))   # on taking a player seat
##   keeper.queue_free()                                                        # on leaving the table

signal kept(character_id: String, version: int)
## An award reached one of this player's heroes: the toast says so even when no sheet is open.
signal awarded(character_id: String, amount: int, reason: String)

## Seconds of quiet after a change before the copy is written.
const DELAY := 1.5

var store: StateStore
var actor := ""
var last_error := ""
## Toast the DM's XP awards to this player's heroes (on by default).
var announce_awards := true
var _xp_seen: Dictionary = {}  # character id -> XP last seen
var _dirty: Dictionary = {}  # character id -> true
var _wait := 0.0


func _init(s: StateStore = null, who: String = "") -> void:
	store = s
	actor = who
	name = "HeroCopyKeeper"


func _ready() -> void:
	set_process(false)
	if store == null:
		return
	if not store.changed.is_connected(_on_changed):
		store.changed.connect(_on_changed)
	for cid: String in HeroCopy.mine(store.state, actor):
		_dirty[cid] = true  # a first copy as soon as the seat is taken
		_xp_seen[cid] = int(CharacterData.read(CharacterModule.record(store.state, cid), "sheet/xp", 0))
	if not _dirty.is_empty():
		_arm()


func _exit_tree() -> void:
	if store != null:
		if not _dirty.is_empty():
			_flush()
		if store.changed.is_connected(_on_changed):
			store.changed.disconnect(_on_changed)


func _on_changed(path: String) -> void:
	if store == null:
		return
	var mine := HeroCopy.mine(store.state, actor)
	if path.begins_with("heroes/characters/"):
		var cid := path.get_slice("/", 2)
		if not mine.has(cid):
			return
		_dirty[cid] = true
		_check_award(cid)
	elif path.is_empty() or path == "heroes" or path == "heroes/characters":
		for cid: String in mine:
			_dirty[cid] = true
	else:
		return
	if not _dirty.is_empty():
		_arm()


func _check_award(cid: String) -> void:
	var rec := CharacterModule.record(store.state, cid)
	var xp := int(CharacterData.read(rec, "sheet/xp", 0))
	var before := int(_xp_seen.get(cid, xp))
	_xp_seen[cid] = xp
	if xp <= before:
		return
	var log := SheetCore.xp_log(rec)
	var reason := String((log[0] as Dictionary).get("reason", "")) if not log.is_empty() else ""
	awarded.emit(cid, xp - before, reason)
	if announce_awards:
		Bus.toast("The DM awarded %s %s XP%s." % [CharacterOps.name_of(rec), SheetCore.grouped(xp - before), (": " + reason) if not reason.is_empty() else ""], Bus.SUCCESS)


func _arm() -> void:
	_wait = DELAY
	set_process(true)


func _process(delta: float) -> void:
	_wait -= delta
	if _wait <= 0.0:
		set_process(false)
		_flush()


func _flush() -> void:
	var ids: Array = _dirty.keys()
	_dirty.clear()
	for cid: Variant in ids:
		keep_now(String(cid))


## Saves a copy now: one hero, or every hero of this actor (""). The last result.
func keep_now(character_id: String = "") -> Result:
	if store == null:
		return Result.fail(&"no_table", "Not at a table.")
	var ids: Array[String] = []
	if character_id.is_empty():
		ids = HeroCopy.mine(store.state, actor)
	else:
		ids.append(character_id)
	var last := Result.fail(&"nothing", "No hero of yours to keep.")
	for cid: String in ids:
		var rec := CharacterModule.record(store.state, cid)
		if rec.is_empty():
			continue
		last = HeroCopy.keep(rec)
		if last.ok:
			last_error = ""
			kept.emit(cid, int((last.value as Dictionary).get("version", 0)))
		else:
			last_error = last.message
			Log.warn("Couldn't keep a copy of %s: %s" % [cid, last.message])
	return last
