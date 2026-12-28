extends SceneTree
# Run: godot --headless --path . -s tests/test_relief.gd
# The large shapes of the world: 60 % of plains and hills, 30 % of water, 10 % of snowfields, whatever the
# seed; flanks one can walk up; wide oceans and snowfields, both within a walk of the spawn; villages on
# dry ground out of the mountains.

const SPAN := 32000  # m each way the shares are measured over: they only hold over many oceans
const STEP := 200
const NEAR := 2400  # m each way round the spawn
const NEAR_STEP := 20

const World := preload("res://world.gd")


func _initialize() -> void:
	if _check():  # a failed assert() returns null without stopping the run
		print("RELIEF OK")
		quit()
	else:
		quit(1)


func _check():
	var w = World.new()
	var seed0: int = w.noise.seed
	for s in [1, 2, seed0]:  # the world's own seed last: used below
		w.noise.seed = s
		w.broad.seed = s
		w.rivers.seed = s + 10
		w.land.seed = s + 20
		var count := [0, 0, 0]  # water, plains and hills, snow
		for x in range(-SPAN, SPAN, STEP):
			for z in range(-SPAN, SPAN, STEP):
				count[_domain(w, w.bare(x, z))] += 1
		var share := count.map(func(c): return 100.0 * c * STEP * STEP / (4.0 * SPAN * SPAN))
		print("seed %d: %.1f %% water, %.1f %% plains and hills, %.1f %% snow" % ([s] + share))
		assert(absf(share[0] - 30.0) < 2.0 and absf(share[1] - 60.0) < 2.0 and absf(share[2] - 10.0) < 2.0, "the shares drifted")

	# Round the spawn, erosion included: slopes, and the widest ocean and snowfield.
	var n := 2 * NEAR / NEAR_STEP
	var domain := PackedByteArray()
	var slopes := []  # of the mountains
	var nearest := [INF, INF, INF]
	for z in n:
		for x in n:
			var p := Vector2(x, z) * NEAR_STEP - Vector2.ONE * NEAR
			var d := _domain(w, w.height(p.x, p.y))
			domain.append(d)
			if w._uplift(p.x, p.y, w.hilliness(p.x, p.y)) > 3.0:
				slopes.append(sqrt(1.0 / w._normal(p.x, p.y).y ** 2 - 1.0))
	slopes.sort()
	print("mountain slopes: median %.2f, 90 %% under %.2f" % [slopes[slopes.size() / 2], slopes[slopes.size() * 9 / 10]])
	assert(slopes[slopes.size() / 2] < 0.45 and slopes[slopes.size() * 9 / 10] < 0.75, "walls instead of slopes")
	for d in [0, 2]:
		var best := 0
		var seen := domain.duplicate()
		for i in seen.size():
			if seen[i] != d:
				continue
			var area := 0
			var dist := INF
			var todo := [i]
			seen[i] = 9
			while not todo.is_empty():
				var j: int = todo.pop_back()
				area += 1
				dist = minf(dist, (Vector2(j % n, j / n) * NEAR_STEP - Vector2.ONE * NEAR).length())
				for k in [j - 1 if j % n > 0 else j, j + 1 if j % n < n - 1 else j, j - n, j + n]:
					if k >= 0 and k < seen.size() and seen[k] == d:
						seen[k] = 9
						todo.append(k)
			if area > best:
				best = area
				nearest[d] = dist
		var km2 := best * NEAR_STEP * NEAR_STEP / 1e6
		print("widest %s round the spawn: %.2f km², %.0f m away" % ["water" if d == 0 else "snowfield", km2, nearest[d]])
		assert(km2 > 1.0 and nearest[d] < 1000.0, "no ocean or snowfield near the spawn")

	var villages := 0
	for gx in range(-9, 9):
		for gz in range(-9, 9):
			var v: Dictionary = w.village_site(Vector2i(gx, gz))
			if v.is_empty():
				continue
			villages += 1
			var h: float = w.height(v.centre.x, v.centre.y)
			assert(h >= w.WATER_LEVEL + 1.5 and h < w.TREE_LINE and w._uplift(v.centre.x, v.centre.y, 1.0) == 0.0, "village in the mountains or the water")
	print("%d villages over 5 x 5 km" % villages)
	assert(villages > 30)
	w.free()
	return true


func _domain(w, h: float) -> int:
	return 0 if h < w.WATER_LEVEL else (2 if h > w.SNOW_LINE else 1)
