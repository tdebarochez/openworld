extends SceneTree
# Run: godot --headless --path . -s tests/test_roads.gd
# Roads follow the relief and go round the forests: against the straight lines between the same
# villages, far fewer metres under the trees and a gentler way, for a reasonable detour. Most
# neighbours are joined, and no road goes through another village.

const R := 7  # village squares checked each way

var w


## [metres, metres in the woods, metres climbed or descended, metres steeper than 15 %] along `line`, off `bridges`
## and out of the two villages' clearings, at its ends.
func _measure(line: PackedVector2Array, bridges: Array) -> Array:
	var out := [0.0, 0.0, 0.0, 0.0]
	for i in line.size() - 1:
		var n := ceili(line[i].distance_to(line[i + 1]) / 4.0)
		for k in n:
			var p := line[i].lerp(line[i + 1], float(k) / n)
			var q := line[i].lerp(line[i + 1], float(k + 1) / n)
			if bridges.any(func(b): return Vector2(b.pos.x, b.pos.z).distance_to(p) < w.BRIDGE_END * b.scale + 4.0):
				continue
			if minf(p.distance_to(line[0]), p.distance_to(line[-1])) < w.ways.HOME:
				continue
			var d := p.distance_to(q)
			var h: float = w.bare(p.x, p.y)
			var up: float = absf(w.bare(q.x, q.y) - h)
			out[0] += d
			out[1] += d if h > 2.0 and w.forest(p.x, p.y) > 0.0 else 0.0
			out[2] += up
			out[3] += d if up > d * 0.15 else 0.0
	return out


func _check() -> bool:
	var pairs := 0
	var slowest := 0
	var roads := [0.0, 0.0, 0.0, 0.0]
	var direct := [0.0, 0.0, 0.0, 0.0]
	var found := 0
	for gx in range(-R, R):
		for gz in range(-R, R):
			var g := Vector2i(gx, gz)
			if w.village_site(g).is_empty():
				continue
			for d in w.LINK_OFFSETS:
				var o: Vector2i = g + d
				if d.x < 0 or (d.x == 0 and d.y < 0) or w.village_site(o).is_empty():
					continue
				if not (o in w._nearest_villages(g) or g in w._nearest_villages(o)):
					assert(w.road(g, o).is_empty(), "road between villages that aren't neighbours")
					continue
				pairs += 1
				var t := Time.get_ticks_msec()
				var line: PackedVector2Array = w.road(g, o)
				slowest = maxi(slowest, Time.get_ticks_msec() - t)
				if line.is_empty():
					continue
				found += 1
				var a: Vector2 = w.village_site(g).centre
				var b: Vector2 = w.village_site(o).centre
				assert(w.road(o, g) == line and a in [line[0], line[-1]] and b in [line[0], line[-1]], "a road's ends")
				var bounds: Rect2 = w.road_bounds(a, b).grow(0.1)
				var bridges: Array = w.road_bridges(g, o)
				for i in line.size():
					assert(bounds.has_point(line[i]), "a road out of its bounds")
					assert(i == 0 or line[i].distance_to(line[i - 1]) < 45.0, "a gap in a road")
				for x in range(-3, 4):
					for z in range(-3, 4):
						var s: Dictionary = w.village_site(g + Vector2i(x, z))
						assert(s.is_empty() or s.centre in [a, b] or not w._near_line(s.centre, [line], w.VILLAGE_REACH - 10.0), "road through a village")
				var m := _measure(line, bridges)
				var n := _measure(PackedVector2Array([a, b]), bridges)
				for k in 4:
					roads[k] += m[k]
					direct[k] += n[k]
	print("%d of %d pairs joined, slowest %d ms" % [found, pairs, slowest])
	print("roads: %.0f %% in the woods, %.1f m up or down per 100 m, %.1f %% steeper than 15 %%; straight: %.0f %%, %.1f m, %.1f %%; detour x%.2f" % [
		100 * roads[1] / roads[0], 100 * roads[2] / roads[0], 100 * roads[3] / roads[0],
		100 * direct[1] / direct[0], 100 * direct[2] / direct[0], 100 * direct[3] / direct[0], roads[0] / direct[0]])
	assert(found > pairs * 0.5, "villages left without a road")  # water may part the others
	assert(roads[1] / roads[0] < 0.4 * direct[1] / direct[0], "roads through the woods")
	assert(roads[2] < direct[2] and roads[3] < direct[3], "roads don't follow the relief")
	assert(roads[0] < direct[0] * 1.35, "long detours")
	return true


func _initialize() -> void:
	w = load("res://world.gd").new()
	if _check():  # a failed assert() returns null
		print("ROADS OK")
	w.free()
	quit()
