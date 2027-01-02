extends SceneTree
# Run: godot --headless --path . -s tests/test_resume.gd
# The game starts again where it was left: position and gaze are saved while playing (without waiting
# for the end) and on leaving, and the world is built round that place. An unreadable file means the usual
# start, a spot under the ground or inside a house is left upwards, and a test's own world neither reads nor
# writes the file.

const Resume := preload("res://resume.gd")

var w


func _initialize() -> void:
	Resume.path = "user://test_resume.cfg"  # not the player's
	_remove()
	_run()


func _remove() -> void:
	DirAccess.remove_absolute(ProjectSettings.globalize_path(Resume.path))


func _frames(n: int) -> void:
	for i in n:
		await physics_frame


## Starts the game as its main scene (the previous one, if any, is left first).
func _start() -> void:
	if current_scene:
		unload_current_scene()
		await _frames(2)
	change_scene_to_file("res://main.tscn")
	await scene_changed
	w = current_scene


func _write(p) -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("player", "position", p)
	cfg.save(Resume.path)


## Dry, flat and open ground several zones away from the origin.
func _meadow() -> Vector3:
	for x in range(600, 1500, 10):
		for z in range(-700, 700, 10):
			if w.height(x, z) > 3.0 and w.forest(x, z) < -0.3 and range(8).all(func(i):
					return absf(w.height(x + 5.0 * cos(i * TAU / 8.0), z + 5.0 * sin(i * TAU / 8.0)) - w.height(x, z)) < 0.3):
				return Vector3(x, w.height(x, z) + 1.1, z)
	assert(false, "no meadow")
	return Vector3.ZERO


func _flat(p: Vector3) -> Vector2:
	return Vector2(p.x, p.z)


func _run() -> void:
	await _start()
	assert(_flat(w.player.position).length() < 0.1, "first start away from the origin")

	# Saved while playing.
	var spot := _meadow()
	w.add_zone(w.cell_of(spot))
	w.player.position = spot
	w.player.velocity = Vector3.ZERO
	w.player.rotation.y = 1.2
	w.player.camera.rotation.x = -0.4
	await _frames(70)
	var cfg := ConfigFile.new()
	assert(cfg.load(Resume.path) == OK, "nothing saved while playing")
	assert(_flat(cfg.get_value("player", "position")).distance_to(_flat(spot)) < 1.0)

	# Left right after a last move: that one counts too.
	w.player.position.x += 3.0
	var left: Vector3 = w.player.position
	await _start()
	print("left at %s, back at %s" % [left, w.player.position])
	assert(w.player.position.distance_to(left) < 0.3, "not back where the game was left")
	assert(is_equal_approx(w.player.rotation.y, 1.2) and is_equal_approx(w.player.camera.rotation.x, -0.4), "gaze lost")
	assert(w.is_solid(w.cell_of(left)) and not w.built.has(Vector2i.ZERO), "world not built round the saved place")
	await _frames(40)
	assert(w.player.is_on_floor() and w.player.position.distance_to(left) < 0.5, "the hen doesn't stay there")

	# Under the ground, inside a house (the world changed since): out, upwards.
	var v: Dictionary = w.village(Vector2i((Vector2(52.6, 82.5) / w.VILLAGE_GRID).floor()))
	var at := _flat(v.houses[0][0])
	print("house at ", at)
	unload_current_scene()
	await _frames(2)
	_write(Vector3(at.x, -50.0, at.y))
	await _start()
	await _frames(40)
	print("out of the house at %s, ground %.1f" % [w.player.position, w.height(at.x, at.y)])
	assert(w.player.position.y > w.height(at.x, at.y) + 3.0, "stuck in a house")

	# Unreadable: the usual start.
	for bad in ["here", Vector3(NAN, 0, 0)]:
		unload_current_scene()
		await _frames(2)
		_write(bad)
		await _start()
		assert(_flat(w.player.position).length() < 0.1, "bad file not ignored")

	# Not the game itself: the origin, and the file is left alone.
	unload_current_scene()
	await _frames(2)
	_write(spot)
	var before := FileAccess.get_file_as_string(Resume.path)
	w = load("res://main.tscn").instantiate()
	root.add_child(w)
	await _frames(70)
	assert(_flat(w.player.position).length() < 0.5, "a test's world started at the saved place")
	w.free()
	assert(FileAccess.get_file_as_string(Resume.path) == before, "a test's world wrote the file")
	_remove()
	print("RESUME OK")
	quit()
