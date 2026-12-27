extends RefCounted
## Hydraulic erosion of the mountains: rain runs down the raised relief, gathers into streams, and the
## streams cut ravines and valleys between ridges (stream power law, incision = K · drainage^M · slope,
## solved downstream to upstream like FastScape: Braun & Willett 2013), with a little soil creep.
## The world is endless, so it is simulated one TILE at a time, over the tile and MARGIN m round it, and
## neighbouring tiles' results are cross-faded over their overlap: same ground, same water, so the
## ravines meet. Pure function of the seed, thread-safe (world._memo). world.height() adds at().

const TILE := 256  # m
const STEP := 4  # m between simulated points
const MARGIN := 64  # m
const N := (TILE + 2 * MARGIN) / STEP + 1  # points per side of a simulated square
const ROUNDS := 5  # rain, then erosion, again on the new relief
const STRENGTH := 0.16 # K·dt per round
const M := 0.55
const SPRING := 5.0  # points of drainage before a stream cuts: ridges and summits keep their height
const CREEP := 0.2 # share of the way to the neighbours' mean each round: rounds off the V-shaped beds
const FINE := 2  # m between the points of a finished tile
const PAD := 3  # simulated points kept round a finished tile, for the cubic interpolation
const SIDE := TILE / FINE + 2  # points per side of a finished tile
const KEPT := 512  # finished tiles in memory (~35 MB), then all are dropped and made again as needed

var world  # world.gd
var _sims := {}  # tile -> metres added at its N x N points (negative: carved), empty without mountains
var _tiles := {}  # tile -> the same cross-faded with its neighbours, SIDE x SIDE, or empty


## Metres erosion adds to the ground at world x, z.
func at(x: float, z: float) -> float:
	var t := Vector2i(floori(x / TILE), floori(z / TILE))
	var d: PackedFloat32Array = world._memo(_tiles, t, _tile.bind(t))
	if d.is_empty():
		return 0.0
	var fx := (x - t.x * TILE) / FINE
	var fz := (z - t.y * TILE) / FINE
	var ix := int(fx)
	var iz := int(fz)
	fx -= ix
	fz -= iz
	var i := iz * SIDE + ix
	return lerpf(lerpf(d[i], d[i + 1], fx), lerpf(d[i + SIDE], d[i + SIDE + 1], fx), fz)


## Runs at most one of the simulations the square of half-side `half` round `p` still needs; false when
## none is missing. Lets the web build, which has no threads, spread them over frames.
func warm(p: Vector2, half: float) -> bool:
	var lo := Vector2i(((p - Vector2.ONE * half) / TILE).floor()) - Vector2i.ONE
	var hi := Vector2i(((p + Vector2.ONE * half) / TILE).floor()) + Vector2i.ONE
	for z in range(lo.y, hi.y + 1):
		for x in range(lo.x, hi.x + 1):
			var t := Vector2i(x, z)
			if not _sims.has(t):
				world._memo(_sims, t, _simulate.bind(t))
				return true
	return false


func _tile(t: Vector2i) -> PackedFloat32Array:
	world._memo_lock.lock()
	if _tiles.size() >= KEPT:
		_tiles.clear()
		_sims.clear()
	world._memo_lock.unlock()
	var n := TILE / STEP + 1 + 2 * PAD
	var sum := PackedFloat32Array()
	sum.resize(n * n)
	var any := false
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var s: PackedFloat32Array = world._memo(_sims, t + Vector2i(dx, dz), _simulate.bind(t + Vector2i(dx, dz)))
			if s.is_empty():
				continue
			any = true
			# Index in the simulated square of the finished tile's first point, then the overlap of both.
			var ox := (MARGIN - dx * TILE) / STEP - PAD
			var oz := (MARGIN - dz * TILE) / STEP - PAD
			for z in range(maxi(0, -oz), mini(n, N - oz)):
				var wz := _weight(z + oz)
				for x in range(maxi(0, -ox), mini(n, N - ox)):
					sum[z * n + x] += s[(z + oz) * N + x + ox] * wz * _weight(x + ox)
	if not any:
		return PackedFloat32Array()
	# 4 m to 2 m, smoothly (native). Image centres its pixels, so every tile is off by the same metre,
	# which nobody can see.
	var k := STEP / FINE
	var img := Image.create_from_data(n, n, false, Image.FORMAT_RF, sum.to_byte_array())
	img.resize(n * k, n * k, Image.INTERPOLATE_CUBIC)
	return img.get_region(Rect2i(PAD * k, PAD * k, SIDE, SIDE)).get_data().to_float32_array()


## Share of a simulated square in the result at its i-th point along an axis: 0 at its edge, 1 from
## MARGIN m inside the tile; two neighbours' always add up to 1.
static func _weight(i: int) -> float:
	const W := 2.0 * MARGIN / STEP
	return smoothstep(0.0, W, i) * smoothstep(0.0, W, N - 1 - i)


func _simulate(t: Vector2i) -> PackedFloat32Array:
	var h := PackedFloat32Array()
	h.resize(N * N)
	var x0 := t.x * TILE - MARGIN
	var z0 := t.y * TILE - MARGIN
	var any := false
	for z in N:
		for x in N:
			var wx := x0 + x * STEP
			var wz := z0 + z * STEP
			any = any or world._uplift(wx, wz, world.hilliness(wx, wz)) > 0.0
			h[z * N + x] = world.bare(wx, wz)
	if not any:
		return PackedFloat32Array()
	var before := h.duplicate()
	var around := PackedInt32Array([-1, 1, -N, N, -N - 1, -N + 1, N - 1, N + 1])
	var down := PackedInt32Array()  # where each point's water goes; itself in a hollow
	down.resize(N * N)
	var water := PackedFloat32Array()
	water.resize(N * N)
	for r in ROUNDS:
		# Points from the lowest to the highest: millimetres and index packed into one sortable integer.
		var order := PackedInt64Array()
		for z in range(1, N - 1):
			for x in range(1, N - 1):
				var i := z * N + x
				var here := h[i]
				var best := 0.0
				var to := i
				for k in 8:
					var s := here - h[i + around[k]]
					if k > 3:
						s *= 0.7071
					if s > best:
						best = s
						to = i + around[k]
				down[i] = to
				order.append((int(here * 1000.0) + 1000000) << 20 | i)
		order.sort()
		water.fill(1.0)
		for k in range(order.size() - 1, -1, -1):
			var i := order[k] & 0xFFFFF
			if down[i] != i:
				water[down[i]] += water[i]
		for v in order:  # downstream first: each point sinks towards the new height of the next one
			var i := v & 0xFFFFF
			var to := down[i]
			if to != i and water[i] > SPRING:
				var f := STRENGTH * pow(water[i] - SPRING, M)
				h[i] = (h[i] + f * h[to]) / (1.0 + f)
		_spread(h, CREEP)
	for i in h.size():
		h[i] -= before[i]
	_spread(h, 0.5)  # one-point pits and the grid's staircase
	return h


## Moves every inner point `share` of the way to its four neighbours' mean.
static func _spread(h: PackedFloat32Array, share: float) -> void:
	var was := h.duplicate()
	for z in range(1, N - 1):
		for x in range(1, N - 1):
			var i := z * N + x
			h[i] = lerpf(was[i], (was[i - 1] + was[i + 1] + was[i - N] + was[i + N]) * 0.25, share)
