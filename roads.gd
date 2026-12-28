extends RefCounted
## Finds the way of a dirt road between two villages: the cheapest path over a STEP m lattice, where
## climbing and woods cost extra metres. So it follows the valleys and the contours, goes round the
## forests from clearing to clearing, round lakes and other villages, and over rivers by their bridges.
## A pure function of the seed, called from worker threads (world._route memoises it).

const STEP := 8.0  # m between lattice points; the lattice is the world's, so roads that meet run together
const DRY := WATER + 0.9  # m: lowest ground a road takes
const SHORE := 1.0  # m above DRY over which the ground still costs more, up to SHORE_COST: roads leave the beaches
const SHORE_COST := 0.6
const GRADE := 0.07  # slope along the road that doubles its cost; it grows with the square
const STEEP := 0.85  # normal.y below which there is no way
const WOODS := 7.0  # a metre under the trees costs this many more
const VERGE := -0.12  # forest() from which they start to count: trees stand from 0 on, ~5 m further
const TREES_FROM := 1.5  # m: no tree grows on lower ground (world.tree_transforms)
const HOME := 40.0  # m from the two villages' centres where their clearing makes the woods free
const BRIDGE_COST := 60.0  # m a bridge costs on top of its length
const TURN := 0.35  # cos of the sharpest turn off a bridge
const SMOOTH := 4  # passes rounding the lattice's corners
const TRIES := 6  # ways tried when the ground between the lattice points proves unfit
const WATER := 0.0  # world.WATER_LEVEL
# Half of the 16 directions a road may take from a lattice point: the links work both ways.
const WAYS: Array[Vector2i] = [Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1), Vector2i(-1, 1),
	Vector2i(2, 1), Vector2i(1, 2), Vector2i(-2, 1), Vector2i(-1, 2)]

var world: Node3D


class Lattice extends AStar2D:
	var at := PackedVector2Array()
	var heights := PackedFloat32Array()
	var extra := PackedFloat32Array()  # cost of a metre there, over the 1 of flat open ground
	var decks := {}  # id of a bridge's end -> id of the other

	func add(id: int, p: Vector2, h: float, more: float) -> void:
		at[id] = p
		heights[id] = h
		extra[id] = more
		add_point(id, p)

	func _compute_cost(a: int, b: int) -> float:
		var d := at[a].distance_to(at[b])
		if decks.get(a, -1) == b:
			return d + BRIDGE_COST
		var grade := (heights[a] - heights[b]) / (d * GRADE)
		return d * (1.0 + grade * grade + (extra[a] + extra[b]) * 0.5)


## The road from `from` to `to` staying within `bounds`, off the villages centred at `others`: {"line":
## polyline (world x/z), "bridges": the river_bridges it takes, running straight along each}. Empty
## without a way, or without one over at most `most` bridges.
func find(from: Vector2, to: Vector2, bounds: Rect2, others: Array, most: int) -> Dictionary:
	var none := {"line": PackedVector2Array(), "bridges": []}
	var lo := Vector2i((bounds.position / STEP).ceil())
	var size := Vector2i((bounds.end / STEP).floor()) - lo + Vector2i.ONE
	var count := size.x * size.y
	var field := PackedFloat32Array()  # the rivers' (world.rivers): a river runs where its sign changes
	field.resize(count)
	var ground := PackedFloat32Array()
	ground.resize(count)
	var wet := {}  # river_bridge squares with a river
	for i in count:
		var p := Vector2(lo + Vector2i(i % size.x, i / size.x)) * STEP
		field[i] = world.rivers.get_noise_2d(p.x, p.y)
		ground[i] = world.bare(p.x, p.y)
		if absf(field[i]) < world.RIVER_SLOPE * STEP and ground[i] < DRY + 2.0:
			wet[Vector2i((p / world.RIVER_BRIDGE_GRID).floor())] = true
	var bridges := []
	for g: Vector2i in wet:
		var b: Dictionary = world.river_bridge(g)
		if b.is_empty():
			continue
		var c := Vector2(b.pos.x, b.pos.z)
		var half: Vector2 = Vector2(cos(b.yaw), -sin(b.yaw)) * (world.BRIDGE_END * b.scale + world.BRIDGE_RUN)
		if bounds.has_point(c - half) and bounds.has_point(c + half):
			bridges.append([b, c - half, c + half])

	var net := Lattice.new()
	var total := count + 2 + bridges.size() * 2  # the lattice, the two villages, the bridges' ends
	net.reserve_space(total)
	net.at.resize(total)
	net.heights.resize(total)
	net.extra.resize(total)
	var open := PackedByteArray()  # 1 where a road may pass
	open.resize(count)
	for i in count:
		var h := ground[i]
		if h < DRY:
			continue
		var p := Vector2(lo + Vector2i(i % size.x, i / size.x)) * STEP
		var clear := true
		for o: Vector2 in others:
			clear = clear and p.distance_to(o) > world.VILLAGE_REACH
		for b: Array in bridges:
			clear = clear and p.distance_to(Geometry2D.get_closest_point_to_segment(p, b[1], b[2])) > STEP * 0.7
		if not clear:
			continue
		var more := SHORE_COST * clampf((DRY + SHORE - h) / SHORE, 0.0, 1.0)
		if h > TREES_FROM and minf(p.distance_to(from), p.distance_to(to)) > HOME:
			more += WOODS * smoothstep(VERGE, 0.0, world.forest(p.x, p.y))
		net.add(i, p, h, more)
		open[i] = 1
	for way: Vector2i in WAYS:
		var j := way.y * size.x + way.x
		# The lattice points a slanted link passes between: both open, or it would cut a corner over water.
		var a := 0
		var b := 0
		if way.x != 0 and way.y != 0:
			a = signi(way.x) if absi(way.x) >= way.y else size.x
			b = size.x if absi(way.x) == way.y else size.x + signi(way.x)
		for z in size.y - way.y:
			for i in range(z * size.x + maxi(-way.x, 0), (z + 1) * size.x - maxi(way.x, 0)):
				if not (open[i] and open[i + j] and open[i + a] and open[i + b]):
					continue
				if field[i] * field[i + j] < 0.0:  # a stream too narrow for the lattice?
					var p := net.at[i].lerp(net.at[i + j], field[i] / (field[i] - field[i + j]))
					if world.bare(p.x, p.y) < DRY:
						continue
				net.connect_points(i, i + j)
	var start := count  # id of the next point off the lattice
	for p: Vector2 in [from, to]:
		net.add(start, p, world.bare(p.x, p.y), 0.0)
		_join(net, start, lo, size, Vector2.ZERO)
		start += 1
	for b in bridges:
		for k in 2:
			var p: Vector2 = b[1 + k]
			net.add(start + k, p, world.bare(p.x, p.y), 0.0)
			_join(net, start + k, lo, size, (p - b[2 - k]).normalized())
			net.decks[start + k] = start + 1 - k
		net.connect_points(start, start + 1)
		start += 2

	for i in TRIES:
		var path := net.get_id_path(count, count + 1)
		if path.is_empty():
			return none
		var line := PackedVector2Array()
		var over := []
		var bad := []  # lattice points beside unfit ground
		var stretch := PackedVector2Array()  # since the last bridge
		for k in path.size():
			stretch.append(net.at[path[k]])
			var deck: bool = k + 1 < path.size() and net.decks.get(path[k], -1) == path[k + 1]
			if not deck and k + 1 < path.size():
				continue
			stretch = _smooth(stretch)
			for q in _unfit(stretch):
				var near := net.get_closest_point(q)
				if near < count and near not in bad:
					bad.append(near)
				elif near >= count:  # too close to a village or a bridge for a detour
					return none
			line.append_array(stretch)
			stretch.clear()
			if deck:
				over.append(bridges[(path[k] - count - 2) / 2][0])
		if bad.is_empty():
			return {"line": line, "bridges": over} if over.size() <= most else none
		for id: int in bad:
			net.set_point_disabled(id)
	return none


## Links point `id` to the lattice points round it, only those `ahead` of it when that isn't zero.
func _join(net: Lattice, id: int, lo: Vector2i, size: Vector2i, ahead: Vector2) -> void:
	var p := net.at[id]
	var c := Vector2i((p / STEP).round()) - lo
	for dz in range(-2, 3):
		for dx in range(-2, 3):
			var q := c + Vector2i(dx, dz)
			if q.x < 0 or q.y < 0 or q.x >= size.x or q.y >= size.y or not net.has_point(q.y * size.x + q.x):
				continue
			var d := net.at[q.y * size.x + q.x] - p
			if d.length() < STEP * 2.0 and (ahead == Vector2.ZERO or d.normalized().dot(ahead) > TURN):
				net.connect_points(id, q.y * size.x + q.x)


## `line` with its corners rounded, its ends where they were; no point moves into water or deeper into woods.
func _smooth(line: PackedVector2Array) -> PackedVector2Array:
	for i in SMOOTH:
		for k in range(1, line.size() - 1):
			var p := line[k]
			var q := (line[k - 1] + p * 2.0 + line[k + 1]) / 4.0
			if world.bare(q.x, q.y) >= DRY and world.forest(q.x, q.y) <= maxf(world.forest(p.x, p.y), VERGE * 0.5):
				line[k] = q
	return line


## Places along `line`, 2 m apart, under water or on too steep a slope.
func _unfit(line: PackedVector2Array) -> Array:
	var out := []
	for i in line.size() - 1:
		var n := ceili(line[i].distance_to(line[i + 1]) / 2.0)
		for k in n:
			var p := line[i].lerp(line[i + 1], float(k) / n)
			if world.bare(p.x, p.y) < WATER + 0.5 or k == 0 and world._normal(p.x, p.y, world.bare).y < STEEP:
				out.append(p)
	return out
