class_name CombatDeskLink
extends RefCounted
## Keeps the turn declarations (core/turns/turn_desk.gd) in step with the battle's turn engine: when a turn
## starts, the desk's spotlight moves to that combatant's player (the DM's own creatures: "" = nobody's), and
## "in combat" follows whether a fight is on. Uses only TurnDesk's public set_spotlight().
##
## On the DM's PC, next to the HostSession:  link = CombatDeskLink.new(host.store, host.turns)

var store: StateStore
var desk: TurnDesk
var _last := "(none)"


func _init(source: StateStore, turn_desk: TurnDesk) -> void:
	store = source
	desk = turn_desk
	store.changed.connect(_on_changed)  # a method callable: no reference cycle with the store
	sync()


func _on_changed(path: String) -> void:
	if StateStore.touches(path, CombatState.ROOT):
		sync()


## Moves the spotlight if the turn changed. Returns true when it did.
func sync() -> bool:
	var active := CombatState.is_active(store.state)
	var cur := CombatState.current(store.state)
	var who := String(cur.get("owner", "")) if active else ""
	var key := "%s|%s" % [who, active]
	if key == _last:
		return false
	_last = key
	desk.set_spotlight(who, active)
	return true
