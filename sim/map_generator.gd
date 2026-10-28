extends RefCounted
## Random road networks in the same format as data/maps/*.json (without houses).
## A small jittered grid: a random connected set of roads between the grid points, and an exit
## road leaving the map from the outer sides. Houses are scattered later by World.

const SPACING := 32.0
const JITTER := 4.0
const STUB_LENGTH := 26.4
const MIN_EXITS := 6
const SIDES := [Vector2i(1, 0), Vector2i(0, 1)]


static func generate(seed_value: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var cols := rng.randi_range(2, 3)
	var rows := 2 if cols == 3 else rng.randi_range(2, 3)
	if rng.randf() < 0.5:
		var t := cols
		cols = rows
		rows = t

	var nodes: Array = []
	for y in rows:
		for x in cols:
			nodes.append({"id": "n%d_%d" % [x, y], "pos": [
				snappedf(x * SPACING + rng.randf_range(-JITTER, JITTER), 0.1),
				snappedf(y * SPACING + rng.randf_range(-JITTER, JITTER), 0.1)]})

	var edges: Array = []
	for y in rows:
		for x in cols:
			for s in SIDES:
				if x + s.x < cols and y + s.y < rows:
					edges.append([y * cols + x, (y + s.y) * cols + x + s.x])
	_shuffle(edges, rng)

	# a random spanning tree keeps the map connected; extra roads make loops
	var parent: Array = range(nodes.size())
	var chosen: Array = []
	var spare: Array = []
	for e in edges:
		var ra := _find(parent, e[0])
		var rb := _find(parent, e[1])
		if ra != rb:
			parent[ra] = rb
			chosen.append(e)
		else:
			spare.append(e)
	for e in spare:
		if rng.randf() < 0.6:
			chosen.append(e)

	var degree: Array = []
	degree.resize(nodes.size())
	degree.fill(0)
	for e in chosen:
		degree[e[0]] += 1
		degree[e[1]] += 1

	var exits: Array = [] # [node, angle]
	for y in rows:
		for x in cols:
			var i := y * cols + x
			if x == 0:
				exits.append([i, 180])
			if x == cols - 1:
				exits.append([i, 0])
			if y == 0:
				exits.append([i, -90])
			if y == rows - 1:
				exits.append([i, 90])
	_shuffle(exits, rng)
	var keep: Array = exits.duplicate()
	for e in exits:
		if keep.size() > MIN_EXITS and degree[e[0]] + _exits_at(keep, e[0]) > 3 and rng.randf() < 0.3:
			keep.erase(e)

	# every junction needs at least three roads
	for i in nodes.size():
		var x := i % cols
		var y := i / cols
		for s in SIDES:
			for sign in [1, -1]:
				if degree[i] + _exits_at(keep, i) >= 3:
					break
				var nx: int = x + s.x * sign
				var ny: int = y + s.y * sign
				if nx < 0 or ny < 0 or nx >= cols or ny >= rows:
					continue
				var j := ny * cols + nx
				var e := [mini(i, j), maxi(i, j)]
				if not chosen.has(e):
					chosen.append(e)
					degree[i] += 1
					degree[j] += 1

	var roads: Array = []
	for e in chosen:
		roads.append({"a": nodes[e[0]].id, "b": nodes[e[1]].id})
	for e in keep:
		roads.append({"a": nodes[e[0]].id, "angle": e[1], "length": STUB_LENGTH})

	var houses := 2 * nodes.size() + 2
	return {"name": "Random %d" % seed_value, "nodes": nodes, "roads": roads, "houses": [], "scatter_houses": houses}


static func _exits_at(list: Array, node: int) -> int:
	var n := 0
	for e in list:
		if e[0] == node:
			n += 1
	return n


static func _find(parent: Array, i: int) -> int:
	while parent[i] != i:
		i = parent[i]
	return i


static func _shuffle(a: Array, rng: RandomNumberGenerator) -> void:
	for i in range(a.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var t = a[i]
		a[i] = a[j]
		a[j] = t
