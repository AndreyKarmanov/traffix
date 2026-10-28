extends RefCounted

const MapGenerator = preload("res://sim/map_generator.gd")
const World = preload("res://sim/world.gd")
const Tuning = preload("res://sim/tuning.gd")

var a


func test_generated_maps_are_playable() -> void:
	for seed_value in 40:
		var w = World.new(Tuning.new(), seed_value, MapGenerator.generate(seed_value))
		a.is_true(w.intersections.size() >= 4, "seed %d has junctions" % seed_value)
		a.is_true(w.houses.size() >= 5, "seed %d has houses (%d)" % [seed_value, w.houses.size()])
		for n in w.intersections:
			a.is_true(n.arms.size() >= 3, "seed %d junction has 3+ arms" % seed_value)
		w.spawning_enabled = true
		w.flow = true
		for n in w.intersections:
			n.auto_interval = 3.0
		for i in 600:
			w.tick(0.1)
		a.is_true(w.stats.completed > 0, "seed %d moves cars" % seed_value)


func test_same_seed_same_map() -> void:
	a.eq(MapGenerator.generate(5), MapGenerator.generate(5))
	a.is_true(MapGenerator.generate(5) != MapGenerator.generate(6))
