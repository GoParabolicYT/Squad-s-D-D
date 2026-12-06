class_name CombatDice
extends RefCounted
## The battle's dice: every combat roll goes through the host's DiceHost (commit-reveal fairness receipts),
## and `rolled` tells the 3D dice tray and the roll log about it. Presentation never changes a result.
## Hidden rolls are flagged, so a tray on a player's screen can leave them out.
##
## Tests use scripted(): dice that show exactly the given faces, in order.

signal rolled(result: RollResult, hidden: bool)

var host: DiceHost
## Set for tests and previews: rolls come from here instead of the host's fair dice.
var source: DiceSource = null
var count := 0


func _init(dice_host: DiceHost = null) -> void:
	host = dice_host if dice_host != null else DiceHost.new()


## Dice that show these faces in order (tests).
static func scripted(faces: Array[int]) -> CombatDice:
	var d := CombatDice.new()
	d.source = ScriptedDiceSource.new(faces)
	return d


## Rolls a request. Value: a RollResult.
func roll(req: RollRequest, hidden: bool = false) -> Result:
	var r: Result
	if source != null:
		r = RollResult.resolve(req, source)
	else:
		r = host.roll_now(req)
	if r.ok:
		count += 1
		rolled.emit(r.value, hidden)
	return r
