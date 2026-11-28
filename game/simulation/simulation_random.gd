class_name SimulationRandom
extends RefCounted

var generator: RandomNumberGenerator = RandomNumberGenerator.new()
var seed_value: int = 0
var draw_count: int = 0


func configure(seed: int) -> void:
	seed_value = seed
	draw_count = 0
	generator.seed = seed


func value() -> float:
	draw_count += 1
	return generator.randf()


func range_float(minimum: float, maximum: float) -> float:
	draw_count += 1
	return generator.randf_range(minimum, maximum)


func choose_index(count: int) -> int:
	if count <= 1:
		return 0
	draw_count += 1
	return generator.randi_range(0, count - 1)


func weighted_index(weights: Array[float]) -> int:
	var total = 0.0
	for weight in weights:
		total += maxf(weight, 0.0)
	if total <= 0.0:
		return choose_index(weights.size())
	var roll = value() * total
	for index in range(weights.size()):
		roll -= maxf(weights[index], 0.0)
		if roll <= 0.0:
			return index
	return weights.size() - 1
