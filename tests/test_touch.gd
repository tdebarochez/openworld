extends SceneTree
# Run: godot --headless --path . -s tests/test_touch.gd
# The touch controls are hidden until the screen is touched; the first tap only shows them. Holding the
# d-pad's up walks the hen forward and keeps them shown; released, they fade out after HIDE_AFTER s.
# The jump button jumps, the menu button opens the pause menu.

var w


func _initialize() -> void:
	w = load("res://main.tscn").instantiate()
	root.add_child(w)
	_run()


func _frames(n: int) -> void:
	for i in n:
		await physics_frame


## Touch with finger `i` at `at` (screen pixels).
func _touch(at: Vector2, down: bool, i := 0) -> void:
	var e := InputEventScreenTouch.new()
	e.index = i
	e.position = at
	e.pressed = down
	Input.parse_input_event(e)
	Input.flush_buffered_events()


func _at(b: Node2D) -> Vector2:
	return b.get_global_transform_with_canvas().origin


func _run() -> void:
	await _frames(30)  # landed
	var t = w.touch
	var p = w.player
	assert(not t.root.visible, "touch controls shown before any touch")
	var up: TouchScreenButton = t.pad.get_child(0)
	_touch(_at(up), true)
	_touch(_at(up), false)
	await _frames(2)
	assert(t.root.visible, "a tap doesn't show the touch controls")
	assert(not Input.is_action_pressed(&"move_forward"), "the revealing tap pressed a button")

	var start: Vector3 = p.global_position
	_touch(_at(up), true)
	assert(Input.is_action_pressed(&"move_forward"), "the d-pad doesn't press move_forward")
	await create_timer(t.HIDE_AFTER + t.FADE + 0.5).timeout
	assert(t.root.visible, "touch controls hidden while held")
	var walked: float = (p.global_position - start).dot(-p.global_basis.z)
	assert(walked > 5.0, "the d-pad doesn't walk the hen: %.1f m" % walked)
	_touch(_at(up), false)
	assert(not Input.is_action_pressed(&"move_forward"), "move_forward stays pressed")

	_touch(_at(t.jump), true)
	assert(Input.is_action_pressed(&"jump"), "the jump button doesn't press jump")
	await _frames(10)
	_touch(_at(t.jump), false)
	assert(not p.is_on_floor(), "the jump button doesn't jump")

	await create_timer(t.HIDE_AFTER + t.FADE + 0.5).timeout
	assert(not t.root.visible, "touch controls still shown after %.0f s" % t.HIDE_AFTER)

	_touch(Vector2(5, 5), true)  # show them again, then the menu
	_touch(Vector2(5, 5), false)
	await _frames(2)
	_touch(_at(t.menu_button), true)
	_touch(_at(t.menu_button), false)
	await _frames(2)
	assert(w.menu.screen.visible and paused, "the menu button doesn't open the pause menu")
	print("TOUCH OK")
	quit()
