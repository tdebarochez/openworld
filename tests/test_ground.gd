extends SceneTree
# Run: godot --headless --path . -s tests/test_ground.gd
# What footsteps are heard on (player.ground_kind()): grass, sand by the water and stone on steep slopes,
# all but the slopes snow in winter; stone on a rock; wood on a bench. Then a real walk: steps play.

var w
var p
var frames := 0
var spots := {}  # name -> Vector3 on the ground


func _initialize() -> void:
	w = load("res://main.tscn").instantiate()
	root.add_child(w)


## Terrain spots clear of anything else, nearest first in rings around the start.
func _find() -> void:
	var free := func(x: float, z: float) -> bool:
		var q := Vector2(x, z)
		return w.forest(x, z) < -0.1 and not w._near_line(q, w._roads_near(q, 30.0), 10.0)
	for r in range(0, 2000, 10):
		for i in 24:
			var q := Vector2.from_angle(TAU * i / 24.0) * r
			var h: float = w.height(q.x, q.y)
			var up: float = w._normal(q.x, q.y).y
			var kind := ""
			if h > 0.6 and h < 1.2 and up > 0.9:
				kind = "sand"
			elif h > 4.0 and h < w.SNOW_LINE - 5.0 and up > 0.95:
				kind = "grass"
			elif h > 4.0 and up < 0.7:
				kind = "stone"
			if kind and not spots.has(kind) and free.call(q.x, q.y):
				spots[kind] = Vector3(q.x, h, q.y)
		if spots.size() == 3:
			return


func _kind(at: Vector3) -> StringName:
	p.global_position = at + Vector3.UP
	return p.ground_kind()


func _physics_process(_delta: float) -> bool:
	frames += 1
	p = w.player
	if frames == 1:
		_find()
		print("spots: ", spots)
		assert(spots.size() == 3, "terrain spots missing")
		p.set_physics_process(false)
		for s in spots.values():
			w.add_zone(w.cell_of(s))
	elif frames == 4:  # the zones' collision is in the physics space
		for s in spots:
			assert(_kind(spots[s]) == StringName(s), "%s sounds like %s" % [s, _kind(spots[s])])
		w.seasons.set_season(w.seasons.Season.WINTER)
		assert(_kind(spots.grass) == &"snow" and _kind(spots.sand) == &"snow" and _kind(spots.stone) == &"stone")
		w.seasons.set_season(w.seasons.Season.SUMMER)
		assert(_kind(spots.grass + Vector3.UP * 50.0) == &"grass")  # nothing below: a default, no error
		var body := StaticBody3D.new()  # a bench and a rock, side by side in the air
		for shape in [w.prop_shapes[0], w.rock_shapes[0]]:
			var cs := CollisionShape3D.new()
			cs.shape = shape
			cs.position.x = 10.0 * body.get_child_count()
			body.add_child(cs)
		body.position = spots.grass + Vector3.UP * 60.0
		w.add_child(body)
		spots.bench = body.position
	elif frames == 7:
		assert(_kind(spots.bench) == &"wood", "bench sounds like %s" % _kind(spots.bench))
		var top: Vector3 = spots.bench + Vector3(10.0, w.rock_meshes[0].get_aabb().end.y, 0.0)
		assert(_kind(top) == &"stone", "rock sounds like %s" % _kind(top))
		p.global_position = spots.grass + Vector3.UP
		assert(p.sfx.update(1 / 60.0, true, false, 8.0) == &"step")
		var foot: AudioStreamPlayer = p.sfx.feet[p.sfx.foot]
		assert(foot.playing and foot.stream in p.sfx.steps[&"grass"].streams, "not a grass step")
		print("GROUND OK")
		quit()
	return false
