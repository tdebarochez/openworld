extends SceneTree
# Run: godot --headless --path . -s tests/test_seasons.gd
# Season switching recolours already attached zones in place and summer restores today's look.

var w
var frames := 0


func _initialize() -> void:
	w = load("res://main.tscn").instantiate()
	root.add_child(w)


func _physics_process(_delta: float) -> bool:
	frames += 1
	if frames == 1:
		# A failed assert() aborts _check (returning null) without stopping the run, so check the result.
		if _check():
			print("SEASONS OK")
			quit()
		else:
			quit(1)
	return false


## All tree (or bush) MultiMeshes of loaded zones: [{mm, kind (seasonal TreeKind), pos: Array[Vector3]}].
func _trees(key := "trees") -> Array:
	var out := []
	for zone in w.zones.values():
		for mmi in zone.get_children():
			if mmi.has_meta(key):
				var pos := []
				for t in mmi.get_meta(key):
					pos.append(zone.position + t.origin)
				out.append({"mm": mmi.multimesh, "kind": w.seasons.leaf_kind(mmi.multimesh.mesh), "pos": pos})
	return out


## Instance colour as uploaded (the headless renderer only keeps whole buffers, not set_instance_color).
func _colour(mm: MultiMesh, i: int) -> Color:
	var b := mm.buffer
	return Color(b[i * 16 + 12], b[i * 16 + 13], b[i * 16 + 14], b[i * 16 + 15])


func _check():
	var s = w.seasons
	var S = s.Season
	# Summer palette = the colours world draws on the map.
	assert(s.GROUND[S.SUMMER] == [w._ground_color(0, 1), w._ground_color(5, 0.5), w._ground_color(w.SNOW_LINE + 1.0, 1), w._ground_color(5, 1), w.road_color])
	var trees := _trees()
	var kinds := {}
	for t in trees:
		kinds[t.kind] = true
	assert(kinds.size() == 3, "expected all species around the spawn")
	assert(w.house_meshes.size() == 6)
	for m: Mesh in w.house_meshes:  # tools/make_houses.py: slot 1 is the roof on every house
		assert(m.get_surface_count() == 5 and m.surface_get_material(1).resource_name.ends_with("_roof"), "roof not in slot 1")
	var bushes := _trees("bushes")
	var holly: Mesh = w.bush_meshes[w.BushKind.HOLLY * w.BUSH_VARIANTS]
	var hazel_mat: StandardMaterial3D = s.leaf_mats[w.species.size() + w.BushKind.HAZEL * w.BUSH_VARIANTS]
	assert(bushes.any(func(b): return b.mm.mesh == holly) and bushes.any(func(b): return b.kind == w.TreeKind.BIRCH))
	var sun_energy: float = w.seasons.sun.light_energy
	var water: Color = w.water_mat.albedo_color

	for season in [S.AUTUMN, S.WINTER, S.SPRING, S.SUMMER]:
		s.set_season(season)
		assert(w.hud.text.contains(s.NAMES[season]))
		var bare := 0
		var deciduous := 0
		for t in trees:
			for i in t.pos.size():
				var c := _colour(t.mm, i)
				assert(c.is_equal_approx(s.leaf_color(t.kind, t.pos[i])), "stale colour on a loaded zone: season %d kind %d %s vs %s" % [season, t.kind, c, s.leaf_color(t.kind, t.pos[i])])
				if season == S.SUMMER:
					assert(c.is_equal_approx(w.leaf_tint(t.pos[i])))
				if t.kind != w.TreeKind.CONIFER:
					deciduous += 1
					bare += int(c.a == 0.0)
					if season == S.AUTUMN:
						assert(c.r > c.g and c.g >= c.b, "autumn leaves should be warm, got %s" % c)
				elif season != S.WINTER:
					assert(c.is_equal_approx(w.leaf_tint(t.pos[i])), "conifers stay green")
		# Bushes follow their trees: hazel bare in winter, holly green under snow, warm autumn leaves.
		for t in bushes:
			for i in t.pos.size():
				var c := _colour(t.mm, i)
				assert(c.is_equal_approx(s.leaf_color(t.kind, t.pos[i])), "stale bush colour: season %d" % season)
				if season == S.WINTER and t.kind == w.TreeKind.BIRCH:
					assert(c.a == 0.0, "hazel should be bare in winter")
				if season == S.AUTUMN and t.kind != w.TreeKind.CONIFER:
					assert(c.r > c.g and c.g >= c.b, "autumn bush leaves should be warm, got %s" % c)
		assert((holly.surface_get_material(1) is ShaderMaterial) == (season == S.WINTER), "snow on the holly")
		assert((hazel_mat.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR) == (season == S.WINTER))
		var conifer_mat: Material = w.species[0].surface_get_material(1)
		var oak_mat: StandardMaterial3D = s.leaf_mats[w.TreeKind.OAK * w.TREE_VARIANTS]
		match season:
			S.WINTER:
				assert(bare > deciduous * 0.8, "deciduous trees should be (nearly) bare: %d/%d" % [bare, deciduous])
				assert(conifer_mat is ShaderMaterial)
				assert(oak_mat.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR)
				assert(w.water_mat.albedo_color == s.ICE)
				assert(w.house_meshes.all(func(m): return m.surface_get_material(1) is ShaderMaterial), "snow on the roofs")
				for m: Mesh in w.house_meshes:  # walls, wood (balconies), glass and stone stay bare
					for i in [0, 2, 3, 4]:
						assert(m.surface_get_material(i) is StandardMaterial3D, "snow off the roof")
				assert(w.seasons.sun.light_energy < sun_energy)
				# Snow follows the weather: none in fair weather, falling under nimbostratus (not rain).
				assert(not s.snow.emitting)
				w.weather.set_preset(w.weather.G.NS + 1)
				assert(s.snow.emitting and s.snow.visible and not w.weather.rain_fx.emitting)
				w.weather.set_preset(0)
				assert(not s.snow.emitting and not s.snow.visible)
			S.SUMMER:
				assert(bare == 0)
				assert(conifer_mat == s.leaf_mats[0])
				assert(oak_mat.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED)
				assert(oak_mat.albedo_color == s.leaf_albedo[w.TreeKind.OAK * w.TREE_VARIANTS])
				assert(w.water_mat.albedo_color == water)
				for k in w.house_meshes.size():
					assert(w.house_meshes[k].surface_get_material(1) == s.roof_mats[k], "summer roofs")
				assert(w.seasons.sun.light_energy == sun_energy)
				assert(not s.snow.emitting)
			_:
				assert(bare == 0)
		var to: PackedVector3Array = w.terrain_mat.get_shader_parameter("to")
		var grass: Color = s.GROUND[season][3]
		assert(to[3].is_equal_approx(Vector3(grass.r, grass.g, grass.b)))
		# One drifting effect per season (none in summer); softer shadows only in winter.
		assert(s.leaves.emitting == (season == S.AUTUMN) and s.petals.emitting == (season == S.SPRING))
		assert((s.sun.shadow_opacity < s.base.shadow) == (season == S.WINTER))
		# Flowers: blossom only in their season; in winter only winter bloomers are above the snow.
		for k in w.flowers.size():
			var m: Mesh = w.flowers[k].mesh
			var blooming: bool = s.is_blooming(k)
			assert((m.surface_get_material(1) != s.hidden_mat) == blooming, "%s blossom in season %d" % [w.flowers[k].name, season])
			assert((m.surface_get_material(0) == s.hidden_mat) == (season == S.WINTER and not blooming))
		# Birds are silent in winter.
		var birds = w.find_children("", "Node3D", false, false).filter(func(n): return n.has_method("flock_goal"))[0]
		if birds.flock.is_empty():
			birds._spawn_flock(w.player.global_position)
		var before: int = birds.chirps
		birds._call(birds.flock[0], w.player.global_position)
		assert((birds.chirps == before) == (season == S.WINTER), "bird calls in season %d" % season)

	# Rewritten buffers keep each tree's transform (3x4 row-major layout).
	var shown := []
	for zone in w.zones.values():
		shown += zone.get_children().filter(func(n): return n.has_meta("trees"))
	var t0: Transform3D = shown[0].get_meta("trees")[0]
	var b: PackedFloat32Array = trees[0].mm.buffer
	var back := Transform3D(Vector3(b[0], b[4], b[8]), Vector3(b[1], b[5], b[9]), Vector3(b[2], b[6], b[10]), Vector3(b[3], b[7], b[11]))
	assert(back.is_equal_approx(t0), "transform mangled: %s vs %s" % [back, t0])

	# A zone attached later (here in autumn) is recoloured by the next switch too.
	s.set_season(S.AUTUMN)
	var far := Vector2i(20, 20)
	w.add_zone(far)
	s.set_season(S.WINTER)
	var found := false
	for mmi in w.zones[far].get_children():
		assert(not mmi.has_meta("trees"), "a distant tree shown as a model")
		if mmi.has_meta("forest"):  # merged trees: a texel each, in order
			var tints: Image = mmi.mesh.surface_get_material(0).get_shader_parameter("tints").get_image()
			var rank := 0
			for model in mmi.get_meta("forest").size():
				for t: Transform3D in mmi.get_meta("forest")[model]:
					var kind: int = model / w.TREE_VARIANTS
					var c: Color = s.leaf_color(kind, w.zones[far].position + t.origin)
					var texel := tints.get_pixel(rank % s.TINTS_SIDE, rank / s.TINTS_SIDE)
					assert(absf(texel.a - (0.5 if kind == w.TreeKind.CONIFER else c.a)) < 0.01, "bare, snowy or neither")
					assert(kind == w.TreeKind.CONIFER or absf(texel.g - c.g) < 0.01)
					rank += 1
			found = rank > 0
	assert(found, "no trees in the far zone")
	s.set_season(S.SUMMER)
	return true
