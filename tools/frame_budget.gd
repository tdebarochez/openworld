extends SceneTree
# Run: godot --path . -s tools/frame_budget.gd    (opens a window for about a minute: leave it in front)
# Frame time in a village at 2560x1440, default graphics options plus the photo textures, against the
# budgets below. An element's cost is the time saved by hiding it, or by switching its option off:
# costs overlap (a tree also casts shadows), so they don't add up to the total.
# Not run in CI, which has no graphics card. The budgets hold for an M1 Pro and are also in README.md.

const SIZE := Vector2i(2560, 1440)
const TOTAL := 16.7  # ms: 60 frames per second
const BUDGET := {  # ms
	"terrain": 3.5, "arbres": 1.8, "fleurs": 0.8, "buissons": 0.8, "maisons": 0.5, "rochers": 0.3, "eau": 0.3,
	"poule": 0.5,"autres objets": 0.5, "ombres du soleil": 3.0, "ssao": 2.2, "shadows": 2.2, "sss": 2.2,
	"photo": 0.5}
const OTHER_OPTION := 0.3  # ms, for each option not listed above
const ROUNDS := 3 # shown / hidden pairs per element; the median is kept

var w
var totals: Array[float] = []


func _initialize() -> void:
	if DisplayServer.get_name() == "headless":
		printerr("needs a window: run without --headless")
		quit(1)
		return
	load("res://menu.gd").path = "user://frame_budget.cfg"  # not the player's settings
	w = load("res://main.tscn").instantiate()
	root.add_child(w)
	_run()


func _wait(n: int) -> void:
	for i in n:
		await process_frame


func _median(a: Array) -> float:
	a.sort()
	return a[a.size() / 2]


func _frame_ms() -> float:
	await _wait(8)
	var times := []
	for i in 24:
		var t := Time.get_ticks_usec()
		await process_frame
		times.append((Time.get_ticks_usec() - t) / 1000.0)
	return _median(times)


## Prints the time saved by `toggle.call(false)`, then puts things back with `toggle.call(true)`.
func _measure(name: String, budget: float, toggle: Callable) -> void:
	var saved := []
	for i in ROUNDS:
		var shown: float = await _frame_ms()
		toggle.call(false)
		saved.append(shown - await _frame_ms())
		toggle.call(true)
		totals.append(shown)
	_line(name, _median(saved), budget)


func _line(name: String, ms: float, budget: float) -> void:
	print("%-18s %6.2f ms / %5.1f ms  %s" % [name, ms, budget, "OK" if ms <= budget else "OVER BUDGET"])


func _nearest_village() -> Vector2:
	var best := Vector2.INF
	for x in range(-3, 4):
		for z in range(-3, 4):
			var site = w.village_site(Vector2i(x, z))
			if site and site.centre.length() < best.length():
				best = site.centre
	return best


## The visible things of the world, by kind.
func _elements() -> Dictionary:
	var kinds := {"arbres": w.species, "buissons": w.bush_meshes, "rochers": w.rock_meshes,
		"maisons": w.house_meshes, "fleurs": w.flowers.map(func(f): return f.mesh)}
	var found := {"terrain": [], "eau": [], "arbres": [], "buissons": [], "fleurs": [], "maisons": [],
		"rochers": [], "poule": [w.player.avatar], "autres objets": []}
	for zone in w.zones.values():
		for m in zone.find_children("", "GeometryInstance3D", true, false):
			if not m.visible:
				continue
			var mesh = m.multimesh.mesh if m is MultiMeshInstance3D else m.mesh if m is MeshInstance3D else null
			var mats := [m.material_override]
			if mesh and mesh.get_surface_count():
				mats.append(mesh.surface_get_material(0))
			var name := "autres objets"
			if w.water_mat in mats:
				name = "eau"
			elif w.terrain_mat in mats:
				name = "terrain"
			for k in kinds:
				if mesh in kinds[k]:
					name = k
			found[name].append(m)
	return found


func _run() -> void:
	await _wait(10)
	w.veil.visible = false
	w.menu.set_process(false)
	w.menu.close()
	w.daynight.set_process(false)
	w.daynight.set_time(10.0)
	w.weather.set_preset(9)
	w.player.set_process_unhandled_input(false)
	w.player.set_physics_process(false)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var spot := _nearest_village() + Vector2(11, 11)
	w.player.global_position = Vector3(spot.x, maxf(w.height(spot.x, spot.y), 0.0) + 1.0, spot.y)
	w.player.rotation.y = PI / 4
	w.player.camera.rotation.x = 0.0
	for i in 600:
		await process_frame
		if i > 5 and w.jobs.is_empty() and w.missing_cells_near(w.player.global_position).is_empty():
			break
	root.size = SIZE
	w.gfx.set_option("photo", true)
	await _wait(60)
	if root.size != SIZE:
		print("window is %s, not %s: compare with care" % [root.size, SIZE])

	var elements := _elements()
	for name in elements:
		var nodes: Array = elements[name]
		await _measure(name, BUDGET[name], func(on): for n in nodes: n.visible = on)
	var suns: Array = w.find_children("", "DirectionalLight3D", true, false).filter(func(l): return l.shadow_enabled)
	await _measure("ombres du soleil", BUDGET["ombres du soleil"],
		func(on): for l in suns: l.shadow_enabled = on)
	for o in w.gfx.OPTIONS:
		var key: String = o[0]
		if w.gfx.on[key]:
			await _measure(key, BUDGET.get(key, OTHER_OPTION), func(on): w.gfx.set_option(key, on))
	_line("total", _median(totals), TOTAL)
	quit()
