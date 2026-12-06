class_name DiceSource
extends RefCounted
## Where dice values come from (Phase 6.1/6.2). DiceRoller asks a source for one die at a time, so the same
## roll logic runs on the host's fair source, on a seeded source in tests and previews, or on fixed values.
##
## Every die drawn is logged in `draws` as [sides, value]: that log is what a fairness receipt records.

var draws: Array = []  # [[sides, value], ...] in the order they were drawn


## One die: a value from 1 to `sides`.
func roll(sides: int) -> int:
	var v := 1 if sides <= 1 else _draw(sides)
	draws.append([sides, v])
	return v


## Override: a value from 1 to `sides` (sides is at least 2).
func _draw(_sides: int) -> int:
	return 1
