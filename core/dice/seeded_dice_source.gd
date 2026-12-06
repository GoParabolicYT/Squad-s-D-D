class_name SeededDiceSource
extends DiceSource
## Repeatable dice from a seed: tests, previews and cosmetic throws. Never for real rolls at the table (those
## come from the host's FairDiceSource).

var rng := RandomNumberGenerator.new()


func _init(seed_value: int = 0) -> void:
	if seed_value == 0:
		rng.randomize()
	else:
		rng.seed = seed_value


func _draw(sides: int) -> int:
	return rng.randi_range(1, sides)
