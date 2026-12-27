extends Node
## Frame time of the web build in a browser, against the budgets below: run by tools/web_frame_budget.sh.
## First with every graphics option off, then with each option alone: its cost is the time it adds.
## Seen from a village and from a lake shore; an option is judged on the dearer of the two.
## The budgets hold for an M1 Pro at 2560x1440 and are also in README.md.

const TOTAL := 25.0  # ms, every option off: 40 frames per second
const BUDGET := {  # ms added by each option of gfx.gd
	"planar": 10.0, "clouds": 8.0, "ssao": 1.5, "photo": 1.5, "shadows": 1.5}
const OTHER_OPTION := 0.5  # ms, for each option not listed above
const ROUNDS := 5  # off / on pairs per option; the median is kept
const SETTLE := 12  # frames dropped after a change (shaders compile, the graphics card catches up)
const WINDOW := 250.0  # ms timed at least, and FRAMES frames
const FRAMES := 20

var w
var failed := false


func _ready() -> void:
	load("res://menu.gd").path = "user://frame_budget.cfg"  # not the player's settings
	w = load("res://main.tscn").instantiate()
	add_child(w)
	_run()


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


## {"off": ms, "default": ms, "all": ms, option key: ms added} at the current place.
func _measure() -> Dictionary:
	var off := []
	var res := {}
	for o in w.gfx.OPTIONS:
		if not w.gfx.available(o):
			continue
		var added := []
		for i in ROUNDS:
			_set_all(func(_o): return false)
			off.append(await _frame_ms())
			w.gfx.set_option(o[0], true)
			added.append(await _frame_ms() - off[-1])
		res[o[0]] = _median(added)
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
	print("window %s" % get_window().size)

	var village: Vector2 = _nearest(w.village_site, func(s): return s.centre).centre
	await _go(village + Vector2(11, 11), PI / 4)
	var a: Dictionary = await _measure()
	var cabin := _nearest(w.cabin_site, func(s): return Vector2(s.pier[0].x, s.pier[0].z))
	var yaw: float = cabin.pier[1]  # +Z towards the water; the camera looks along -Z
	var shore := Vector2(cabin.pier[0].x, cabin.pier[0].z)
	await _go(shore + Vector2(4, -1).rotated(-yaw), yaw + PI)
	var b: Dictionary = await _measure()

	print("%-22s %9s %9s" % ["", "village", "lake"])
	for k in a:
		print("%-22s %6.2f ms %6.2f ms" % [k, a[k], b[k]])
	print("")
	_line("no option", maxf(a.off, b.off), TOTAL)
	for o in w.gfx.OPTIONS:
		if w.gfx.available(o):
			_line(o[0], maxf(a[o[0]], b[o[0]]), BUDGET.get(o[0], OTHER_OPTION))
	print("DONE: %s" % ("OVER BUDGET" if failed else "OK"))
