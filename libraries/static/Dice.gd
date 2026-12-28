class_name Dice
extends RefCounted


static func roll(settings: Dictionary) -> DiceResult:
	var min_val: int = int(settings.get("min", 1))
	var max_val: int = int(settings.get("max", 20))
	var die_string: String
	if min_val == 1:
		die_string = "d%d" % max_val
	else:
		die_string = "%d⋯%d" % [min_val, max_val]
	return DiceResult.new(randi_range(min_val, max_val), die_string)
