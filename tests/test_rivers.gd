extends SceneTree
# Run: godot --headless --path . -s tests/test_rivers.gd
# Rivers: within reach of any spot but most land stays land, the same in any order and across zone
# edges, a real swimmable channel all along the plains, no cut in the mountains nor cliff where they end.
# Villages stay dry; roads cross on bridges, each in one zone, never under water. Then the player floats
# in a river and walks over a bridge.

const R := 7  # village squares checked each way

var w
var frames := 0
var bridge: Dictionary
var along: Vector3  # unit vector down the bridge's road
var stream: Vector2


func _initialize() -> void:
	w = load("res://main.tscn").instantiate()
	root.add_child(w)


## A river, not a lake: the natural ground there is dry.
func _wet(p: Vector2) -> bool:
	return w.uncut(p.x, p.y) > w.WATER_LEVEL + 0.5 and w.bare(p.x, p.y) < w.WATER_LEVEL - 1.0


func _check_field():
	assert(w.height(0, 0) > w.WATER_LEVEL + 1.0, "spawn in the water")
	var river := 0
	var land := 0
	for x in range(-2000, 2000, 10):
		for z in range(-2000, 2000, 10):
			var u: float = w.uncut(x, z)
			var h: float = w.bare(x, z)
			assert(h <= u, "a river raised the ground at %d,%d" % [x, z])
			assert(h == u or u < (27.0 if w._uplift(x, z, w.hilliness(x, z)) > 5.0 else 45.0), "a river cuts the mountain at %d,%d" % [x, z])
			if u >= w.WATER_LEVEL:
				land += 1
				river += int(h < w.WATER_LEVEL)
			if u - h > 0.2:  # valley sides and where rivers end: steep at worst, never a wall
				var cut: Vector3 = w._normal(x, z, w.bare)
				var was: Vector3 = w._normal(x, z, w.uncut)
				assert(sqrt(1.0 / cut.y ** 2 - 1.0) < sqrt(1.0 / was.y ** 2 - 1.0) * (1.0 + w.RIVER_CLIMB) + 0.7, "wall at %d,%d: slope %.2f, was %.2f" % [x, z, sqrt(1.0 / cut.y ** 2 - 1.0), sqrt(1.0 / was.y ** 2 - 1.0)])
	print("rivers cover %.1f %% of the land" % (100.0 * river / land))
	assert(river > land * 0.01 and river < land * 0.05)
	var rng := RandomNumberGenerator.new()
	rng.seed = 1
	var dist := []
	for i in 300:
		var p := Vector2(rng.randf_range(-3000, 3000), rng.randf_range(-3000, 3000))
		var d := 10.0
		while d < 3000.0 and not range(ceili(TAU * d / 12.0)).any(func(k): return _wet(p + Vector2.from_angle(k * 12.0 / d) * d)):
			d += 20.0
		dist.append(d)
	dist.sort()
	print("nearest river from random points: median %.0f m, 90%% %.0f m, max %.0f m" % [dist[150], dist[270], dist[-1]])
	assert(dist[150] < 500.0 and dist[270] < 1000.0, "rivers too rare")
	return true


## Mid-stream nearest to `p`.
func _middle(p: Vector2) -> Vector2:
	for j in 6:
		var v: float = w.rivers.get_noise_2d(p.x, p.y)
		var d: Vector2 = w._across(p.x, p.y, v)
		p -= (d * v / maxf(d.length_squared(), 1e-9)).limit_length(30.0)
	return p


func _check_stream():
	# Down the river near the spawn and others, 4 m at a time: one deep channel, 14-27 m wide for the most part, through zone edges.
	var steps := 0
	var widths := []
	var cells := {}
	for start in [Vector2(103, -64), Vector2(1331, 896), Vector2(-1534, -1383), Vector2(1258, -1349)]:
		for way in [1.0, -1.0]:
			var p := _middle(start)
			for i in 120:
				var n: Vector2 = w._across(p.x, p.y, w.rivers.get_noise_2d(p.x, p.y)).normalized()
				p = _middle(p + n.orthogonal() * way * 4.0)
				if w.uncut(p.x, p.y) < w.WATER_LEVEL + 1.5 or w.hilliness(p.x, p.y) > 0.2:
					break  # a lake, or the hills where it may end
				assert(w.height(p.x, p.y) < w.WATER_LEVEL - 2.0, "the river breaks at %s" % p)
				steps += 1
				cells[w.cell_of(Vector3(p.x, 0, p.y))] = true
				if w.uncut(p.x, p.y) < 2.5:
					continue  # low ground: its banks may be a lake's
				var wide := 0.0
				for side in [1.0, -1.0]:
					var d := 0.0
					while d < 40.0 and w.height(p.x + n.x * d * side, p.y + n.y * d * side) < w.WATER_LEVEL:
						d += 0.25
					wide += d
				widths.append(wide)
	widths.sort()
	print("followed %d m of river through %d zones, %.0f to %.0f m wide" % [steps * 4, cells.size(), widths[0], widths[-1]])
	assert(steps > 100 and cells.size() > 6)
	assert(widths[0] > 7.0 and widths[widths.size() * 9 / 10] < 30.0, "unlikely width")
	# Zones on each side of an edge a river crosses share its bed.
	var n: int = w.ZONE_SIZE + 1
	var crossed := 0
	for cell: Vector2i in cells:
		if crossed >= 3 or not cells.has(cell + Vector2i(1, 0)):
			continue
		var a: PackedFloat32Array = w._build_zone(cell).heights
		var b: PackedFloat32Array = w._build_zone(cell + Vector2i(1, 0)).heights
		var x: float = (cell.x + 0.5) * w.ZONE_SIZE
		for z in n:
			assert(a[z * n + n - 1] == b[z * n], "seam in the river")
			crossed += int(_wet(Vector2(x, (cell.y - 0.5) * w.ZONE_SIZE + z)))
	assert(crossed > 0, "no river crosses the edges checked")
	return true


func _check_order():
	# Everything derived from the rivers, then again from nothing in the opposite order.
	var squares := []
	for gx in range(-4, 5):
		for gz in range(-4, 5):
			squares.append(Vector2i(gx, gz))
	var all := func(g: Vector2i) -> Array:
		var out := [w.cabin_site(g), w.village_site(g), w.river_bridge(g * 3), w.height(g.x * 97.0, g.y * 89.0)]
		for d in w.LINK_OFFSETS:
			out.append_array([w.road(g, g + d), w.road_bridges(g + d, g)])
		return out
	var first := squares.map(all)
	for memo: Dictionary in [w._sites, w._villages, w._roads, w._river_bridges, w._cabins, w._lakes]:
		memo.clear()
	squares.reverse()
	var again := squares.map(all)
	again.reverse()
	assert(first == again, "depends on the order things are asked in")
	return true


func _check_villages():
	var villages := 0
	var linked := 0
	var roads := 0
	var bridges := {}
	var road_of := {}
	for gx in range(-R, R):
		for gz in range(-R, R):
			var g := Vector2i(gx, gz)
			var v: Dictionary = w.village(g)
			if v.is_empty():
				continue
			villages += 1
			for i in 40:  # the square, dry and out of the valley's water
				var p: Vector2 = v.centre + Vector2.from_angle(i) * i
				assert(not _wet(p), "river in village %s" % v.name)
			for hs in v.houses:
				for c in 4:
					var q: Vector2 = Vector2(hs[0].x, hs[0].z) + Vector2.from_angle(TAU * c / 4.0) * w.house_radius[hs[2]]
					assert(not _wet(q), "river in a house of %s" % v.name)
				assert(w.height(hs[0].x, hs[0].z) > w.WATER_LEVEL + 0.9, "flooded house in %s" % v.name)
			var any := false
			for d in w.LINK_OFFSETS:
				var line: PackedVector2Array = w.road(g, g + d)
				var over: Array = w.road_bridges(g, g + d)
				assert(over.size() <= w.ROAD_BRIDGES and (over.is_empty() or not line.is_empty()))
				if line.is_empty():
					continue
				any = true
				if d.x < 0 or (d.x == 0 and d.y < 0):
					continue
				roads += 1
				for b in over:
					bridges[b.pos] = b
					road_of[b.pos] = line
					assert(w._near_line(Vector2(b.pos.x, b.pos.z), [line], 0.1), "bridge beside its road")
				for i in line.size() - 1:
					for k in ceili(line[i].distance_to(line[i + 1])):
						var p := line[i].move_toward(line[i + 1], k)
						if w.height(p.x, p.y) < w.WATER_LEVEL + 0.1:
							assert(over.any(func(b): return Vector2(b.pos.x, b.pos.z).distance_to(p) < w.BRIDGE_END * b.scale), "road under water at %s" % p)
			linked += int(any)
	print("%d villages, %d with a road, %d roads, %d bridges" % [villages, linked, roads, bridges.size()])
	assert(linked > villages * 0.8 and roads > villages * 0.7, "rivers cut the road network")
	assert(bridges.size() >= 5, "no road crosses a river")
	for b: Dictionary in bridges.values():
		var t: Transform3D = w.landmark_transform(b)
		var mid := Vector2(b.pos.x, b.pos.z)
		assert(_wet(mid), "bridge over dry land")
		for s in [-14.5, 14.5]:  # both ramps on the ground, the deck clear of it in between
			var q: Vector3 = t * Vector3(s, 0, 0)
			var gap: float = b.pos.y + w.bridge_deck(s) - w.height(q.x, q.z)
			assert(gap < 0.8 and gap > -0.4, "bridge ramp %.2f m off the bank" % gap)
		for s in range(-12, 13):
			var q: Vector3 = t * Vector3(s, 0, 0)
			assert(w.height(q.x, q.z) < b.pos.y + w.bridge_deck(s) - 0.2, "ground through the bridge")
		for o: Dictionary in bridges.values():
			assert(o == b or o.pos.distance_to(b.pos) > 11.0, "two bridges in one another")
		var seen := 0
		var home: Vector2i = w.cell_of(b.pos)
		for dx in range(-1, 2):
			for dz in range(-1, 2):
				var cell: Vector2i = home + Vector2i(dx, dz)
				for lt: Transform3D in w.layout(cell).landmarks[w.Landmark.BRIDGE]:
					seen += int((lt.origin + Vector3(cell.x, 0, cell.y) * w.ZONE_SIZE).distance_to(b.pos) < 0.01)
		assert(seen == 1, "bridge listed %d times" % seen)
	bridge = bridges.values()[0]
	along = w.landmark_transform(bridge).basis.x.normalized()
	return true


func _key(down: bool) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = KEY_W
	e.pressed = down
	Input.parse_input_event(e)
	Input.flush_buffered_events()


func _drop(p: Vector2, y: float) -> void:
	var spot := Vector3(p.x, y, p.y)
	for cell in w.missing_cells_near(spot):
		w.add_zone(cell, w.wants_detail(spot, cell))
	w.player.position = spot
	w.player.velocity = Vector3.ZERO


func _physics_process(_delta: float) -> bool:
	frames += 1
	if frames == 1:
		if not (_check_field() and _check_stream() and _check_order() and _check_villages()):  # a failed assert() returns null
			quit(1)
			return true
		stream = _middle(Vector2(bridge.pos.x, bridge.pos.z) + Vector2(along.z, -along.x) * 25.0)
		_drop(stream, 1.0)
	if frames == 200:
		assert(w.player.move_state == &"swim" and absf(w.player.global_position.y - (w.WATER_LEVEL - 0.3)) < 0.15,
			"not afloat in the river, y=%f" % w.player.global_position.y)
		# On the road, 20 m before the middle of the bridge, facing it.
		var from: Vector3 = bridge.pos - along * (w.BRIDGE_END * bridge.scale + 2.0)
		_drop(Vector2(from.x, from.z), w.height(from.x, from.z) + 1.1)
		w.player.rotation.y = atan2(-along.x, -along.z)
	if frames == 230:
		_key(true)
	if frames > 230:
		var s: float = (w.player.global_position - bridge.pos).dot(along)
		assert(w.player.move_state != &"swim", "fell off the bridge")
		if absf(s) < 1.0:
			assert(w.player.global_position.y - 1.0 > bridge.pos.y + 2.5, "not on the deck, y=%f" % w.player.global_position.y)
		if s > w.BRIDGE_END * bridge.scale + 1.0:
			_key(false)
			print("RIVERS OK (floated, then walked over the bridge in %d frames)" % (frames - 230))
			quit()
	if frames == 1200:
		assert(false, "never got across the bridge")
		quit(1)
	return false
