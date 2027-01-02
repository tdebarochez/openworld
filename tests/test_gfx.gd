extends SceneTree
# Run: godot --headless --path . -s tests/test_gfx.gd
# Every graphics option has a switch in the pause menu that turns its effect on and off, is saved and
# loaded again, and so is the choice of the trees' branches; "Rétablir par défaut" restores them all. The
# mirror camera is the player's reflected in the water, and only runs with water in view: not for a lake
# under the ground or behind a hill.

const Menu := preload("res://menu.gd")

var w


func _initialize() -> void:
	Menu.path = "user://test_gfx.cfg"  # not the player's settings
	DirAccess.remove_absolute(ProjectSettings.globalize_path(Menu.path))
	w = load("res://main.tscn").instantiate()
	root.add_child(w)
	_run()


func _run() -> void:
	for i in 10:
		await process_frame
	var g = w.gfx
	var m = w.menu
	var env: Environment = w.seasons.env
	var sun: DirectionalLight3D = w.seasons.sun
	var bark: StandardMaterial3D = w.species[0].surface_get_material(0)
	var leaves: StandardMaterial3D = w.species[0].surface_get_material(1)
	var ground := func(p: String) -> bool: return w.terrain_mat.get_shader_parameter(p) == true
	w.weather.set_preset(1)  # cirrus: no rain, clear light
	w.daynight.set_time(18.8)  # low sun: the hour of the volumetric light
	var clouds: ShaderMaterial = w.find_children("", "MeshInstance3D", false, false).filter(
		func(n): return n.get_script() == preload("res://clouds.gd"))[0].material_override
	var steep := func() -> float:  # total steepness of the waves
		return Array(w.water_mat.get_shader_parameter("wave")).reduce(func(s, v): return s + v.y, 0.0)
	var seen := {  # option -> whether its effect shows
		"waves": func(): return steep.call() > 0.4 and steep.call() < 1.0,  # 1: the surface could loop over itself
		"clouds": func(): return clouds.get_shader_parameter("march") and clouds.get_shader_parameter("lobes_tex") != null,
		"photo": func(): return ground.call("photo_on") and bark.albedo_texture == g.Photo.tex("bark") \
			and w.cat_mat.get_shader_parameter("photo_on"),
		"noise": func(): return ground.call("noise_on") and bark.albedo_texture != null,
		"normal": func(): return ground.call("normal_on") and bark.normal_enabled and w.water_mat.normal_enabled,
		"roughness": func(): return ground.call("roughness_on") and bark.roughness_texture != null,
		"ssao": func(): return env.ssao_enabled,
		"sky": func(): return w.seasons.sky.get_shader_parameter("hdr") > 0.5,
		"shadows": func(): return sun.shadow_blur > 0.0 and sun.light_angular_distance > 0.0,
		"planar": func(): return w.water_mat.next_pass == g.mirror_mat,
		"sss": func(): return leaves.backlight_enabled and leaves.subsurf_scatter_enabled,
		"particles": func(): return g.motes.emitting,
		"volumetric": func(): return env.volumetric_fog_enabled,
		"motion": func(): return g.on.motion and (g.blur == null or g.blur.enabled),  # no RenderingDevice headless
		"grade": func(): return env.adjustment_enabled}
	assert(seen.size() == g.OPTIONS.size() and m.gfx_switches.size() == g.OPTIONS.size())
	for o in g.OPTIONS:
		var b: CheckButton = m.gfx_switches[o[0]]
		assert(b.button_pressed == g.default(o), "%s: switch not at its default" % o[0])
		for v in [not b.button_pressed, b.button_pressed]:
			b.button_pressed = v  # as a click: emits toggled
			await process_frame
			await process_frame
			assert(seen[o[0]].call() == v, "%s %s: no effect" % [o[0], v])

	# Branches: another mesh on the trees close by, dense ones only right by the player; the birds perch on the
	# new crowns. Each tree is either a model (within CLOSE_DIST) or left to its zone's merged forest.
	var levels := func() -> Array:  # [levels of the trees by the player, of those farther out]
		var found := [{}, {}]
		var count := 0
		var expected := 0
		for cell: Vector2i in w.zones:
			var origin: Vector3 = w.zones[cell].position
			var away := func(t: Transform3D) -> float:
				return Vector2(origin.x + t.origin.x - w._close_at.x, origin.z + t.origin.z - w._close_at.z).length()
			for list: Array in w.zone_trees[cell]:
				expected += list.filter(func(t): return away.call(t) <= w.CLOSE_DIST).size()
			for mmi in w.zones[cell].get_children():
				if mmi.has_meta("forest"):
					var mat: ShaderMaterial = mmi.mesh.surface_get_material(0)
					assert(mat.get_shader_parameter("backlight") == (g.BACKLIGHT if g.on.sss else Color.BLACK))
					var reach: float = mat.get_shader_parameter("close_dist")
					assert(reach == (w.CLOSE_DIST if w.dist_to_cell(w._close_at, cell) <= w.CLOSE_DIST else -1.0))
					var at: Vector2 = mat.get_shader_parameter("close_at")
					assert(reach < 0.0 or at.is_equal_approx(Vector2(w._close_at.x - origin.x, w._close_at.z - origin.z)), "drawn twice or not at all")
				if mmi.has_meta("trees"):
					var trees: Array = mmi.get_meta("trees")
					assert(w.tree_model(mmi.multimesh.mesh) >= 0 and mmi.multimesh.instance_count == trees.size())
					count += trees.size()
					for tree: Transform3D in trees:
						assert(away.call(tree) <= w.CLOSE_DIST)
						for l in 3:
							if mmi.multimesh.mesh in w.tree_levels[l]:
								found[0 if away.call(tree) <= w.DENSE_DIST else 1][l] = true
		assert(count == expected, "%d trees shown as models, not %d" % [count, expected])
		return found.map(func(f): return f.keys())
	w.player.set_physics_process(false)
	var stood: Vector3 = w.player.global_position
	for cell: Vector2i in w.zones:  # in the woods
		for list: Array in w.zone_trees[cell]:
			if not list.is_empty() and w.built[cell][1] == w.Detail.FULL:
				w.player.global_position = w.zones[cell].position + list[0].origin
	w._update_close()
	assert(m.branches.selected == 1 and levels.call() == [[1], [1]])
	for case in [[2, [2], [1]], [0, [0], [0]], [2, [2], [1]], [1, [1], [1]]]:
		m.branches.item_selected.emit(case[0])
		assert(levels.call() == [case[1], case[2]], "branches %d: %s" % [case[0], levels.call()])
	m.branches.item_selected.emit(2)
	w.player.global_position = stood  # they follow the player
	w._update_close()
	assert(levels.call()[0] in [[2], []] and levels.call()[1] in [[1], []], "dense branches stay behind")
	m.branches.item_selected.emit(1)
	w.player.set_physics_process(true)
	var winter_mat: Material = w.seasons.snowy_mats[0]
	w.seasons.set_season(w.seasons.Season.WINTER)
	assert(w.tree_levels.all(func(l): return l[0].surface_get_material(1) == winter_mat), "a level without snow")
	w.seasons.set_season(w.seasons.Season.SUMMER)
	assert(w.tree_levels.all(func(l): return l[0].surface_get_material(1) == leaves))

	# Photos: on every model's materials but the ones left plain on purpose; colours back as they were after.
	var plain := ["glass", "water", "ember", "hole", "eyes", "nose"]
	for m2: Mesh in w.species + w.bush_meshes + w.rock_meshes + w.house_meshes + w.cabin_meshes + w.landmark_meshes \
			+ w.feature_meshes + w.camps.meshes + w.flowers.map(func(f): return f.mesh) \
			+ w.player.avatar.find_children("", "MeshInstance3D").map(func(mi): return mi.mesh):
		for i in m2.get_surface_count():
			var mat := m2.surface_get_material(i)
			if mat != w.seasons.hidden_mat:
				var part := mat.resource_name.get_slice("_", mat.resource_name.get_slice_count("_") - 1)
				var photo = g.Photo.part(mat.resource_name)
				assert((photo != null) != (part in plain), "no photo for " + mat.resource_name)
				if photo and photo[0] in g.Photo.BY_UV:
					assert(m2.surface_get_format(i) & Mesh.ARRAY_FORMAT_TEX_UV, "no UVs to lay the photo by: " + mat.resource_name)
	var was: Color = leaves.albedo_color
	g.set_option("photo", true)
	assert(leaves.albedo_color.r > was.r and leaves.albedo_color.a == was.a)
	w.seasons.set_season(w.seasons.Season.AUTUMN)
	w.seasons.set_season(w.seasons.Season.SUMMER)
	g.set_option("photo", false)
	assert(leaves.albedo_color == was and not w.cat_mat.get_shader_parameter("photo_on"))

	# Waves: steeper in the rain (foam), still under the winter ice, moving, and the same in the mirror's pass.
	var calm: float = steep.call()
	var moved: PackedVector4Array = w.water_mat.get_shader_parameter("wave")
	await process_frame
	assert(w.water_mat.get_shader_parameter("wave") != moved, "waves don't move")
	assert(g.mirror_mat.get_shader_parameter("wave") == w.water_mat.get_shader_parameter("wave"))
	w.weather.set_preset(6)  # nimbostratus
	await process_frame
	await process_frame
	assert(steep.call() > calm * 1.2 and steep.call() < 1.0, "rain: steepness %f, calm %f" % [steep.call(), calm])
	w.seasons.set_season(w.seasons.Season.WINTER)
	await process_frame
	await process_frame
	assert(steep.call() == 0.0, "waves in the ice")
	w.seasons.set_season(w.seasons.Season.SUMMER)
	w.weather.set_preset(1)

	# Saved, and loaded again as on the next start; then back to the defaults.
	m.gfx_switches.planar.button_pressed = true
	m.gfx_switches.grade.button_pressed = false
	m.branches.item_selected.emit(2)
	g.set_branches(1)
	g.on.planar = false
	g.on.grade = true
	m.load_settings()
	assert(g.branches == 2 and m.branches.selected == 2 and w.tree_level == 2, "branches not reloaded")
	assert(g.on.planar and not g.on.grade and m.gfx_switches.planar.button_pressed, "options not reloaded")
	m.open()
	m._show(m.graphics)
	assert(m.graphics.visible and not m.main.visible)
	m.reset_graphics()
	for o in g.OPTIONS:
		assert(g.on[o[0]] == g.default(o) and m.gfx_switches[o[0]].button_pressed == g.default(o))
	assert(g.branches == 1 and m.branches.selected == 1)
	assert(not m.cfg.has_section("graphics"))
	m.close()

	# Mirror: over a lake looking at it, the reflected camera; looking at the sky, no second render.
	g.set_option("planar", true)
	w.player.set_physics_process(false)
	var water: Node3D = get_nodes_in_group(&"water")[0]
	var over := water.global_position  # the middle of its water: most of the zone may be dry
	for i in 1024:
		var q := water.global_position + Vector3(i % 32 * 4 - 62, 0, i / 32 * 4 - 62)
		if w.height(q.x, q.z) < w.height(over.x, over.z):
			over = q
	w.player.global_position = over + Vector3(0, 5, 0)
	var cam: Camera3D = w.player.camera
	cam.rotation.x = -0.3
	var shown := func() -> bool:  # once the rays looking for water went all round from here
		g._rays_known = 0
		while g._rays_known < g.RAYS:
			g._mirror(false)
		return g.mirror.render_target_update_mode == SubViewport.UPDATE_ALWAYS
	assert(shown.call())
	var p := Vector3(3, 2, -20)  # in front, above the water, in the view's frame
	var at: Vector3 = cam.global_transform * p
	var under: Vector3 = g.mirror_cam.global_transform.affine_inverse() * Vector3(at.x, -at.y, at.z)
	assert(under.is_equal_approx(Vector3(p.x, -p.y, p.z)), "mirror camera: %s" % under)
	assert(is_equal_approx(g.mirror_cam.global_basis.determinant(), 1.0))
	cam.rotation.x = PI / 2.0  # straight up
	assert(not shown.call(), "mirror rendered without water in view")
	w.player.global_position.y += 100.0  # a jump: true until the rays have been cast again
	assert(g._water_in_view(cam), "reflections missing after a camera cut")
	w.player.set_view(w.player.View.ISO)
	w.player.global_position = over + Vector3(0, 1, 0)
	w.player._follow()
	assert(shown.call(), "no reflections in the iso view")
	w.player.set_view(w.player.View.FIRST)

	# At the village nearest the origin, lakes around: none shows from the ground, behind the terrain…
	var village: Vector2 = w.village_site(Vector2i.ZERO).centre + Vector2(11, 11)
	w.player.global_position = Vector3(village.x, w.height(village.x, village.y) + 1.0, village.y)
	cam.rotation.x = 0.0
	while not w.missing_cells_near(w.player.global_position).is_empty() or not w.jobs.is_empty():
		await process_frame
	assert(get_nodes_in_group(&"water").any(func(n): return n.global_position.distance_to(w.player.global_position) < 200.0))
	for yaw in [PI / 4.0, 4.0]:
		w.player.rotation.y = yaw
		assert(not shown.call(), "mirror rendered for hidden water, yaw %f" % yaw)
	# … but one does from above, looking the same way.
	w.player.global_position.y += 60.0
	cam.rotation.x = -0.3
	assert(shown.call(), "no reflections on the lake seen over the ground")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(Menu.path))
	print("GFX OK")
	quit()
