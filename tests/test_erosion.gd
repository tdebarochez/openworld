extends SceneTree
# Run: godot --headless --path . -s tests/test_erosion.gd
# Hydraulic erosion: carves real ravines into the mountains but leaves the summits and everything that
# isn't a mountain; the same whatever order the tiles are made in; no step across tile edges; and the
# roads' and landmarks' far searches don't wait for it.

const World := preload("res://world.gd")


func _initialize() -> void:
	if _check():  # a failed assert() returns null without stopping the run
		print("EROSION OK")
		quit()
	else:
		quit(1)


func _check():
	var w = World.new()
	var e = w.erosion
	var T: int = e.TILE
	var top := Vector3(0, -INF, 0)
	for x in range(-2000, 2000, 32):
		for z in range(-2000, 2000, 32):
			if w.bare(x, z) > top.y:
				top = Vector3(x, w.bare(x, z), z)
	assert(e._sims.is_empty(), "bare() runs the erosion")

	var c := Vector2i(floori(top.x / T), floori(top.z / T))
	var deepest := 0.0
	var summit := -INF
	var n := 0
	for x in range(c.x * T, (c.x + 1) * T, 3):
		for z in range(c.y * T, (c.y + 1) * T, 3):
			var up: float = w._uplift(x, z, w.hilliness(x, z))
			var d: float = w.height(x, z) - w.bare(x, z)
			assert(absf(d) <= up + 1e-6, "eroded where there is no mountain, or below its foot")
			deepest = minf(deepest, d)
			summit = maxf(summit, w.height(x, z))
			n += int(d < -1.0)
	for x in range(-2000, 2000, 10):  # shores and roads are looked for with bare(): the erosion floods nothing
		for z in range(-2000, 2000, 10):
			var b: float = w.bare(x, z)
			if b < 6.0 and w._uplift(x, z, 1.0) > 0.0:
				var h: float = w.height(x, z)
				assert(h == b if b < w.WATER_LEVEL + 2.0 else h >= w.WATER_LEVEL + 2.0, "eroded down to the water at %d,%d" % [x, z])
	print("deepest cut %.1f m, summit %.1f m (was %.1f), %d of %d points cut by over 1 m" % [deepest, summit, top.y, n, 86 * 86])
	assert(deepest < -3.0 and n > 300, "no ravines")
	assert(summit > top.y - 2.0, "summit worn down")

	# No step across the tile's edges: the ground there moves no more in 2 cm than its slope allows.
	for i in range(0, T, 2):
		for p in [[Vector2(c.x * T, c.y * T + i), Vector2(0.01, 0)], [Vector2(c.x * T + i, c.y * T), Vector2(0, 0.01)]]:
			var a: Vector2 = p[0] - p[1]
			var b: Vector2 = p[0] + p[1]
			assert(absf(w.height(a.x, a.y) - w.height(b.x, b.y)) < 0.08, "step at %s" % p[0])

	# Made again, reaching the same place from a neighbouring tile first, one step at a time (web).
	var e2 = preload("res://erosion.gd").new()
	e2.world = w
	var centre := (Vector2(c) + Vector2.ONE * 0.5) * T
	e2.at(centre.x + T, centre.y + T)
	var steps := 0
	while e2.warm(centre, 10.0):
		steps += 1
		assert(steps <= 9, "warm() never ends")
	var before: int = e2._sims.size()
	for i in 200:
		var p := centre + Vector2.from_angle(i) * i * 0.6
		assert(e.at(p.x, p.y) == e2.at(p.x, p.y), "depends on the order at %s" % p)
	assert(steps > 0 and e2._sims.size() == before, "warm() left simulations for later")
	w.free()
	return true
