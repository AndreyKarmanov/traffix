extends RefCounted
## Validates the 8-way grid procedural starter generator across 40 consecutive
## seeds (all 4 motifs, 2 tappable lights, 6 grid buildings, exact 45-degree arms).

const CityExpander = preload("res://sim/city_expander.gd")
const CityGrid = preload("res://sim/city_grid.gd")
const MapBuilder = preload("res://sim/map_builder.gd")
const World = preload("res://sim/world.gd")
const Tuning = preload("res://sim/tuning.gd")

var a


func test_generated_maps_are_playable() -> void:
	for seed_value in 40:
		var m: Dictionary = CityExpander.initial_map(seed_value)
		var w = World.new(Tuning.load_default(), seed_value, m)
		var net := {"intersections": w.intersections, "lanes": w.lanes, "houses": w.houses}
		a.eq(MapBuilder.validate(net), [], "seed %d (%s) validates" % [seed_value, m.name])
		a.eq(CityExpander.tappable_count(w), 2, "seed %d (%s) has 2 tappable lights" % [seed_value, m.name])
		a.eq(w.houses.size(), 6, "seed %d (%s) has 6 buildings" % [seed_value, m.name])
		for n in w.intersections:
			for arm in n.arms:
				a.is_true(CityGrid.is_8way_dir(arm.dir, 1.5), "seed %d (%s) node %s arm %d is 8-way (dir=%s)" % [seed_value, m.name, n.name, arm.index, str(arm.dir)])
		for e in w._entries:
			a.is_true(not w._reachable_exits(e).is_empty(), "seed %d entry %d reaches exit" % [seed_value, e.id])
		for h in w.houses:
			var info: Dictionary = w._routes_from(h.lane)
			a.is_true(w._exits.any(func(ex): return info.dist.has(ex.id)), "seed %d house %d exits" % [seed_value, h.id])
		w.spawning_enabled = true
		w.flow = true
		w.tuning.red_light_limit = 1000.0
		w.tuning.max_backlog = 100
		for n in w.intersections:
			if n.is_tappable() and not n.is_link_secondary:
				n.auto_interval = 2.8
		for i in 450:
			w.tick(0.1)
			if i % 30 == 0:
				for n in w.intersections:
					if n.is_tappable() and not n.is_link_secondary and n.linked_partner != null:
						w.tap_light(n.id)
		a.is_true(w.stats.completed > 0, "seed %d (%s) moves cars (completed=%d)" % [seed_value, m.name, w.stats.completed])


func test_same_seed_same_map() -> void:
	a.eq(CityExpander.initial_map(5), CityExpander.initial_map(5))
	a.is_true(CityExpander.initial_map(5) != CityExpander.initial_map(6))
