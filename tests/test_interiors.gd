extends SceneTree
# Run: godot --headless --path . -s tests/test_interiors.gd
# The houses' doors and rooms. A closed house is one solid instance with nothing behind; its door opens with
# the interact key, makes the room, and the hen walks in and out of each of the six kinds. Indoors the
# cameras see the room only, lit by itself, and the sun is off; a halo stands in for the open door. Doors
# shut by themselves, behind the hen indoors and out, never on it, and take the room away. A zone rebuilt
# meanwhile keeps the house open. The ground stays under the floors and comes up to the doors.

var w


func _initialize() -> void:
	load("res://menu.gd").path = "user://test_interiors.cfg"
	w = load("res://main.tscn").instantiate()
	root.add_child(w)
	_run()


func _frames(n: int) -> void:
	for i in n:
		await physics_frame


func _key(code: Key, down: bool) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = code
	e.keycode = code
	e.pressed = down
	Input.parse_input_event(e)
	Input.flush_buffered_events()


func _tap(code: Key) -> void:
	_key(code, true)
	_key(code, false)
	await _frames(2)


## The closed house's instance (as zone.get_meta(&"houses") has it); the headless renderer keeps no transforms: `blind`.
func _hidden(it: Array, blind := true) -> bool:
	var t: Transform3D = it[0].get_instance_transform(it[1])
	return blind if DisplayServer.get_name() == "headless" else t.basis.get_scale().length() < 0.01


## Walks along the house's depth until `done`, at most `limit` frames.
func _walk(yaw: float, done: Callable, limit := 400) -> bool:
	w.player.rotation.y = yaw
	_key(KEY_W, true)
	for i in limit:
		await physics_frame
		if done.call():
			break
	_key(KEY_W, false)
	await _frames(2)
	return done.call()


func _run() -> void:
	await _frames(20)
	var ins = w.interiors
	var p = w.player
	assert(ins.rooms.size() == w.HOUSE_KINDS)

	# The ground around every house of a few villages: under the floor inside, near the sill at the door.
	var houses := {}  # kind -> the nearest house
	for gx in range(-3, 4):
		for gz in range(-3, 4):
			var all: Array = w.village(Vector2i(gx, gz)).get("houses", [])
			for h in all:
				if not houses.has(h[2]) or h[0].length() < houses[h[2]][0].length():
					houses[h[2]] = h
				var b: AABB = ins.rooms[h[2]].box
				var top: float = h[0].y + b.position.y
				for i in 25:
					var q: Vector3 = ins.frame(h) * (b.position + b.size * Vector3((i % 5) / 4.0, 0, (i / 5) / 4.0))
					assert(w.yard(q.x, q.z, all) < top - 0.1, "ground through the floor")
				var front: Vector3 = ins.sill(h) + Basis(Vector3.UP, h[1]) * Vector3(0, 0, ins.rooms[h[2]].door.porch * 1.9 + 0.5)
				assert(absf(w.yard(front.x, front.z, all) - (top if ins.rooms[h[2]].door.porch == 0.0 else h[0].y)) < 0.45, "no way up to a door")
	assert(houses.size() == 6, "not every kind of house around: %s" % [houses.keys()])

	for kind in 6:
		var h: Array = houses[kind]
		var sill: Vector3 = ins.sill(h)
		var out: Vector3 = ins.frame(h).basis.z
		var porch: float = ins.rooms[kind].door.porch
		var at: Vector3 = sill + out * (2.0 if porch == 0.0 else 1.0)
		at.y = (sill.y if porch > 0.0 else w.yard(at.x, at.z, [h])) + 1.1  # close to the ground: from higher the hen glides off
		p.global_position = at
		p.velocity = Vector3.ZERO
		for c in w.missing_cells_near(p.global_position):
			if w.dist_to_cell(p.global_position, c) < 20.0:
				w.add_zone(c)
		await _frames(40)
		assert(ins.opened.is_empty() and ins.target == h, "house %d: its door isn't offered %s" % [kind, ins.frame(h).affine_inverse() * p.global_position])
		var zone: Node3D = w.zones[w.cell_of(h[0])]
		var it: Array = zone.get_meta(&"houses")[ins.key(h[0])]
		assert(not it[3].disabled and ins.find_children("", "MeshInstance3D", true, false).is_empty(), "a closed house has a room")

		# Shut: solid. Open: the hen walks in.
		assert(not await _walk(h[1], func(): return ins.inside != null, 40), "walked through a closed door")
		await _tap(KEY_E)
		assert(ins.is_open(h) and it[3].disabled and _hidden(it))
		assert(await _walk(h[1], func(): return ins.inside != null), "house %d: can't get in, at %s" % [kind, ins.frame(h).affine_inverse() * p.global_position])
		var o: Dictionary = ins.inside
		assert(p.indoors and not w.seasons.sun.visible, "the outside still lit")
		for cam in [p.camera, p.tp_cam, p.iso_cam]:
			assert(cam.cull_mask == ins.INSIDE and cam.environment == ins.env)
		for mi in o.node.find_children("", "VisualInstance3D", true, false):
			assert(mi.layers & ins.INSIDE or mi == o.spill or mi is MultiMeshInstance3D, "%s not seen from inside" % mi)
		for l in w.get_tree().get_nodes_in_group("lamp_light"):
			assert(not l.visible)
		await process_frame
		await process_frame
		assert(o.halo.visible, "no halo in the open door")
		assert(p.global_position.y > sill.y + 0.8, "fell through the floor")
		assert(p.ground_kind() == &"wood" or p.ground_kind() == &"stone")

		# No jumping indoors: neither the key nor the touch button.
		await _frames(10)
		var y: float = p.global_position.y
		_key(KEY_SPACE, true)
		for i in 20:
			await physics_frame
			assert(p.global_position.y < y + 0.05, "jumped indoors")
		_key(KEY_SPACE, false)
		w.touch.root.visible = true
		await process_frame
		await process_frame
		assert(not w.touch.jump.visible and w.touch.door.visible)
		w.touch.root.visible = false

		if kind == 0:  # a rebuilt zone: the house stays open
			w._attach_zone(w._build_zone(w.cell_of(h[0])))
			it = w.zones[w.cell_of(h[0])].get_meta(&"houses")[ins.key(h[0])]
			await _frames(2)
			assert(it[3].disabled and _hidden(it), "closed house over an open one")
			# In the doorway, the door does not shut, even by hand.
			p.global_position = sill + Vector3.UP * 1.05
			await _frames(2)
			ins.shut(h)
			assert(ins.is_open(h), "shut on the hen")
		# Far in the room, it shuts; the room stays, without its halo.
		var back: AABB = ins.rooms[kind].box
		p.global_position = ins.frame(h) * Vector3((ins.rooms[kind].door.x[0] + ins.rooms[kind].door.x[1]) / 2.0, back.position.y + 1.05, back.end.z - 4.0)
		await create_timer(1.2).timeout
		assert(ins.inside == o and not o.open and not o.halo.visible, "house %d: the door stays open behind the hen" % kind)

		# Out again: open, walk, shut by itself, all gone.
		p.global_position = sill - out * 1.3 + Vector3.UP * 1.05
		await _frames(3)
		await _tap(KEY_E)
		assert(ins.is_open(h))
		assert(await _walk(h[1] + PI, func(): return ins.inside == null), "house %d: can't get out" % kind)
		assert(not p.indoors and w.seasons.sun.visible and p.camera.cull_mask == 0xFFFFF and p.camera.environment == null and p.collision_mask == 1)
		p.global_position = sill + out * 9.0 + Vector3.UP * 2.0
		await create_timer(1.2).timeout
		assert(ins.opened.is_empty() and not it[3].disabled and not _hidden(it, false), "house %d: not put back" % kind)
		await process_frame
		assert(ins.find_children("", "MeshInstance3D", true, false).is_empty(), "room left behind")
		print("house %d: in, out, shut" % kind)
	print("INTERIORS OK")
	quit()
