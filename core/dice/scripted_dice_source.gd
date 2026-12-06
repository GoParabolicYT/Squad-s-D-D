class_name ScriptedDiceSource
extends DiceSource
## Dice that show exactly the values given, in order: for tests ("the next d20 shows 17"). Values are clamped
## to the die; once they run out, every die shows 1 and `exhausted` is set.

var values: Array[int] = []
var exhausted := false
var _next := 0


func _init(script_values: Array[int] = []) -> void:
	values = script_values


func _draw(sides: int) -> int:
	if _next >= values.size():
		exhausted = true
		return 1
	var v := values[_next]
	_next += 1
	return clampi(v, 1, sides)
