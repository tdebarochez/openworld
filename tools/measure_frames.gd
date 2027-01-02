extends Node
## Frame time against the budgets below, on the desktop (tools/frame_budget.gd) and in a browser
## (tools/web_frame_budget.sh). First with every graphics option off, then with each option alone: its cost
## is the time it adds. Seen from a village and from a lake shore; an option is judged on the dearer of the two.
## On the desktop, also what each kind of object costs in the village, every option off: the time saved by
## hiding it. Costs overlap (a tree also casts shadows), so they don't add up to the total.
## The budgets hold for an M1 Pro at 2560x1440 and are also in README.md.

signal finished(ok: bool)

const TOTAL := 16.7  # ms, every option off: 60 frames per second
const BUDGET := {  # ms added by each option of gfx.gd
	"clouds": 12.0, "planar": 9.0, "motion": 5.5, "shadows": 4.5, "sss": 4.0, "ssao": 3.0, "volumetric": 1.5, "branches": 1.5,
	"noise": 1.5, "normal": 1.5}
const OTHER_OPTION := 1.0  # ms, for each option not listed above
const WEB_TOTAL := 25.0  # 40 frames per second
const WEB_BUDGET := {"planar": 10.0, "clouds": 8.0, "ssao": 1.5, "photo": 1.5, "shadows": 1.5, "branches": 3.0}
const WEB_OTHER_OPTION := 0.5
const ELEMENTS := {  # ms
	"terrain": 3.5, "arbres": 2.5, "fleurs": 1.5, "buissons": 1.5, "maisons": 0.8, "rochers": 0.5, "eau": 0.8,
	"poule": 0.5, "autres objets": 0.5, "ombres du soleil": 3.0}
const HOUR := 10.0
const SHAFTS_HOUR := 19.0  # the sun shafts only show while the sun is low
const SQUARE := 15.5  # m from the middle of the village
const TURN := 0.02  # rad per frame, back and forth: the motion blur has nothing to do in a still view
const ROUNDS := 5  # off / on pairs per option; the median is kept
const SETTLE := 12  # frames dropped after a change (shaders compile, the graphics card catches up)
const WINDOW := 250.0  # ms timed at least, and FRAMES frames
const FRAMES := 20

var w
var web := OS.has_feature("web")
var size := Vector2i.ZERO  # of the window, set by hand if not zero
var turning := false
var turn := TURN
var failed := false


func _ready() -> void:
	load("res://menu.gd").path = "user://frame_budget.cfg"  # not the player's settings
	w = load("res://main.tscn").instantiate()
	add_child(w)
	_run()


func _process(_delta: float) -> void:
	if turning:
		w.player.rotation.y += turn
		turn = -turn


func _wait(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _median(a: Array) -> float:
	a.sort()
	return a[a.size() / 2]


## Mean over a window: the graphics card works a few frames behind, a single frame's time means little.
func _frame_ms() -> float:
	await _wait(SETTLE)
	var from := Time.get_ticks_usec()
	var n := 0
	while n < FRAMES or Time.get_ticks_usec() - from < WINDOW * 1000.0:
		await get_tree().process_frame
		n += 1
	return (Time.get_ticks_usec() - from) / 1000.0 / n


func _set_all(value: Callable) -> void:
	for o in w.gfx.OPTIONS:
		w.gfx.on[o[0]] = value.call(o)
	w.gfx.apply()


func _line(name: String, ms: float, budget: float) -> void:
	failed = failed or ms > budget
	print("%-22s %6.2f ms / %5.1f ms  %s" % [name, ms, budget, "OK" if ms <= budget else "OVER BUDGET"])


func _go(at: Vector2, yaw: float) -> void:
	w.player.global_position = Vector3(at.x, maxf(w.height(at.x, at.y), 0.0) + 1.0, at.y)
	w.player.rotation.y = yaw
	w.player.camera.rotation.x = 0.0
	await _wait(5)
	while not w.missing_cells_near(w.player.global_position).is_empty():
		await get_tree().process_frame
	await _wait(60)


func _nearest(site: Callable, centre: Callable) -> Dictionary:
	var best := {}
	for x in range(-3, 4):
		for z in range(-3, 4):
			var s: Dictionary = site.call(Vector2i(x, z))
			if s and (best.is_empty() or centre.call(s).length() < centre.call(best).length()):
				best = s
	return best


## The heading, seen from SQUARE m out, with no house on the way to the middle of the village: a fixed spot
## ends up inside one when the villages change.
func _clear_side(village: Dictionary) -> float:
	for i in 16:
		var yaw := PI / 4 + TAU * i / 16
		var clear := true
		for r in int(SQUARE) + 1:
			clear = clear and not w.in_house(village.centre + r * Vector2(sin(yaw), cos(yaw)), village.houses, 1.5)
		if clear:
			return yaw
	return PI / 4


## {"off": ms, "default": ms, "all": ms, option key: ms added} at the current place.
func _measure() -> Dictionary:
	var off := []
	var res := {}
	for o in w.gfx.OPTIONS:
		if not w.gfx.available(o):
			continue
		var added := []
		turning = o[0] == "motion"
		if o[0] == "volumetric":
			w.daynight.set_time(SHAFTS_HOUR)
		for i in ROUNDS:
			_set_all(func(_o): return false)
			var without: float = await _frame_ms()
			if o[0] != "volumetric":  # another hour, another light
				off.append(without)
			w.gfx.set_option(o[0], true)
			added.append(await _frame_ms() - without)
		res[o[0]] = _median(added)
		if o[0] == "volumetric":
			w.daynight.set_time(HOUR)
		if turning and turn < 0.0:  # back to the first heading
			await get_tree().process_frame
		turning = false
	var added := []  # dense branches, against the normal ones
	for i in ROUNDS:
		_set_all(func(_o): return false)
		var without: float = await _frame_ms()
		w.gfx.set_branches(w.TreeLevel.DENSE)
		added.append(await _frame_ms() - without)
		w.gfx.set_branches(w.gfx.BRANCHES_DEFAULT)
	res.branches = _median(added)
	res.off = _median(off)
	var defaults := []
	var all := []
	for i in ROUNDS:
		_set_all(w.gfx.default)
		defaults.append(await _frame_ms())
		_set_all(func(_o): return true)
		all.append(await _frame_ms())
	res.default = _median(defaults)
	res.all = _median(all)
	return res


## The visible things of the world, by kind.
func _elements() -> Dictionary:
	var kinds := {"arbres": w.tree_levels[0] + w.tree_levels[1] + w.tree_levels[2], "buissons": w.bush_meshes, "rochers": w.rock_meshes,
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
			if m.has_meta("forest"):
				name = "arbres"
			found[name].append(m)
	return found


## {element: ms saved without it}
func _measure_elements() -> Dictionary:
	var toggles := {}
	var found := _elements()
	for name in found:
		toggles[name] = func(on): for n in found[name]: n.visible = on
	var suns: Array = w.find_children("", "DirectionalLight3D", true, false).filter(func(l): return l.shadow_enabled)
	toggles["ombres du soleil"] = func(on): for l in suns: l.shadow_enabled = on
	var res := {}
	for name in toggles:
		var saved := []
		for i in ROUNDS:
			var shown: float = await _frame_ms()
			toggles[name].call(false)
			saved.append(shown - await _frame_ms())
			toggles[name].call(true)
		res[name] = _median(saved)
	return res


func _run() -> void:
	await _wait(10)
	w.veil.visible = false
	w.menu.set_process(false)
	w.menu.close()
	w.daynight.set_process(false)
	w.daynight.set_time(HOUR)
	w.weather.set_preset(9)
	w.player.set_process_unhandled_input(false)
	w.player.set_physics_process(false)
	if size:
		get_window().size = size
	_set_all(func(_o): return false)
	await _wait(10)
	print("window %s" % get_window().size)

	var village := _nearest(w.village, func(s): return s.centre)
	var yaw := _clear_side(village)
	await _go(village.centre + SQUARE * Vector2(sin(yaw), cos(yaw)), yaw)
	var elements := {}
	if not web:
		elements = await _measure_elements()
	var a: Dictionary = await _measure()
	var cabin := _nearest(w.cabin_site, func(s): return Vector2(s.pier[0].x, s.pier[0].z) if s.pier else Vector2.INF)
	yaw = cabin.pier[1]  # +Z towards the water; the camera looks along -Z
	var shore := Vector2(cabin.pier[0].x, cabin.pier[0].z)
	await _go(shore + Vector2(4, -1).rotated(-yaw), yaw + PI)
	var b: Dictionary = await _measure()

	print("%-22s %9s %9s" % ["", "village", "lake"])
	for k in a:
		print("%-22s %6.2f ms %6.2f ms" % [k, a[k], b[k]])
	print("")
	for k in elements:
		_line(k, elements[k], ELEMENTS[k])
	_line("no option", maxf(a.off, b.off), WEB_TOTAL if web else TOTAL)
	var budget: Dictionary = WEB_BUDGET if web else BUDGET
	for o in w.gfx.OPTIONS:
		if w.gfx.available(o):
			_line(o[0], maxf(a[o[0]], b[o[0]]), budget.get(o[0], WEB_OTHER_OPTION if web else OTHER_OPTION))
	_line("branches", maxf(a.branches, b.branches), budget.branches)
	print("DONE: %s" % ("OVER BUDGET" if failed else "OK"))
	finished.emit(not failed)
