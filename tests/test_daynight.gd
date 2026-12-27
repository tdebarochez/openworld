extends SceneTree
# Run: godot --headless --path . -s tests/test_daynight.gd
# Time wraps and is moved by +/-, the sun sets at night, the sun path follows the season (46°N),
# a season's tint survives the hour, and the night sky has a Milky Way; the grade follows the hour,
# the morning mist, bloom, and (Forward+) SSAO and low-sun shafts are on.

var w
var frames := 0


func _initialize() -> void:
	preload("res://menu.gd").path = "user://test_daynight.cfg"  # the default options, not the player's
	w = load("res://main.tscn").instantiate()
	root.add_child(w)


func _physics_process(_delta: float) -> bool:
	frames += 1
	if frames == 1:
		if _check():  # a failed assert() returns null from _check without stopping the run
			print("DAYNIGHT OK")
			quit()
		else:
			quit(1)
	return false


func _key(keycode: Key, unicode: int, pressed: bool, physical := KEY_NONE) -> InputEventKey:
	var e := InputEventKey.new()
	e.keycode = keycode
	e.physical_keycode = physical
	e.unicode = unicode
	e.pressed = pressed
	return e


## [sunrise, sunset] hours where the sun crosses the horizon, found by stepping the minutes.
func _rise_set(d, decl: float) -> Array:
	var out := [-1.0, -1.0]
	for m in 24 * 60:
		var y0: float = d.sun_dir(m / 60.0, decl).y
		var y1: float = d.sun_dir((m + 1) / 60.0, decl).y
		if y0 < 0.0 and y1 >= 0.0:
			out[0] = (m + 0.5) / 60.0
		elif y0 >= 0.0 and y1 < 0.0:
			out[1] = (m + 0.5) / 60.0
	return out


func _hm(h: float) -> String:
	var m := roundi(h * 60.0)
	return "%02d:%02d" % [m / 60, m % 60]


func _check():
	var d = w.daynight
	var sun: DirectionalLight3D = w.seasons.sun
	d.set_time(25.5)
	assert(is_equal_approx(d.time, 1.5) and d.clock() == "01:30")
	assert(w.hud.text.contains("Heure : 01:30"))
	d.set_time(-1.0)
	assert(is_equal_approx(d.time, 23.0))

	# '+' typed on AZERTY (Shift+'=' key), '=' on QWERTY, keypad; '-' anywhere.
	assert(d.key_dir(_key(KEY_EQUAL, 43, true)) == 1)
	assert(d.key_dir(_key(KEY_EQUAL, 61, true)) == 1)
	assert(d.key_dir(_key(KEY_KP_ADD, 43, true)) == 1)
	assert(d.key_dir(_key(KEY_MINUS, 45, true)) == -1)
	assert(d.key_dir(_key(KEY_KP_SUBTRACT, 45, true)) == -1)
	assert(d.key_dir(_key(KEY_1, 38, true)) == 0)
	d.set_time(12.0)
	d._unhandled_input(_key(KEY_EQUAL, 43, true, KEY_EQUAL))  # tap
	assert(is_equal_approx(d.time, 12.0 + d.TAP))
	d._process(1.0)  # held: scrubs forward
	assert(is_equal_approx(d.time, 12.0 + d.TAP + d.SCRUB_SPEED + 24.0 / d.DAY_SECONDS))
	d._unhandled_input(_key(KEY_EQUAL, 0, false, KEY_EQUAL))  # release (no unicode)
	assert(d.held.is_empty())
	d.set_time(0.1)
	d._unhandled_input(_key(KEY_MINUS, 45, true, KEY_6))  # AZERTY '-' is the 6 key
	d._process(0.5)
	d._unhandled_input(_key(KEY_MINUS, 0, false, KEY_6))
	assert(is_equal_approx(d.time, 24.0 + 0.1 - d.TAP - 1.0 + 0.5 * 24.0 / d.DAY_SECONDS))

	# Sun, moon and sky disc move every frame (not once per game minute, which made shadows jump 0.25°):
	# at 60 fps ~0.005° per frame at normal speed, ~0.5° at most while scrubbing.
	for case in [[0, 1e-4, 0.01], [1, 0.1, 0.51]]:  # [scrub, min step °, max step °]
		d.held = {KEY_EQUAL: 1} if case[0] else {}
		for start in [9.0, 18.5, 0.5]:  # sun, low sun, moon
			d.set_time(start)
			var prev := sun.global_basis.z
			for i in 30:
				d._process(1.0 / 60.0)
				var step := rad_to_deg(prev.angle_to(sun.global_basis.z))
				assert(step > case[1] and step < case[2], "step %.4f° at %.3f h" % [step, d.time])
				assert(d.disc.global_basis.is_equal_approx(sun.global_basis))
				prev = sun.global_basis.z
	d.held = {}
	d.set_time(10.5)
	assert(w.hud.text.contains("Heure : 10:30"))

	# Sun high at noon, rising east, setting west, below the horizon at night (light = moon above).
	assert(d.sun_dir(d.NOON).y > 0.65)  # equinox: 44°
	assert(d.sun_dir(0.0).y < -0.5)
	assert(d.sun_dir(8.0).x > 0.5 and d.sun_dir(18.0).x < -0.5)
	d.set_time(d.NOON)
	var noon_energy := sun.light_energy
	var noon_haze: Color = w.seasons.sky.sky_horizon_color
	assert(sun.global_basis.z.y > 0.7)  # light shines along -Z: downwards
	d.set_time(18.5)  # the terrain's warm/cool slopes follow the sun
	assert(w.terrain_mat.get_shader_parameter("sun_dir").is_equal_approx(sun.global_basis.z), "terrain sun_dir stale")
	d.set_time(0.0)
	assert(sun.global_basis.z.y > 0.3, "moonlight from above")
	assert(sun.light_energy < noon_energy * 0.5 and sun.light_energy > 0.0)
	assert(sun.light_color.b > sun.light_color.r, "cool moonlight")
	var night_haze: Color = w.seasons.sky.sky_horizon_color
	assert(night_haze.v < noon_haze.v * 0.4)
	assert(w.seasons.env.fog_light_color == night_haze)
	var summer_set: float = _rise_set(d, d.DECLINATION[w.seasons.season])[1]
	d.set_time(summer_set - 0.25)
	assert(sun.light_color.r > sun.light_color.b * 1.5, "warm sunset light")
	assert(w.seasons.sky.sky_horizon_color.r > w.seasons.sky.sky_horizon_color.b)
	d.set_time(18.75)  # summer: the sun is still well up
	assert(sun.light_color.is_equal_approx(w.seasons.light.sun))

	# Season sun path at 46°N: noon elevation 90 - 46 + declination, longer days in summer.
	var noon_deg := [67.4, 44.0, 20.6, 44.0]  # by Season
	var day_len := []
	for s in 4:
		var decl: float = d.DECLINATION[s]
		assert(absf(rad_to_deg(asin(d.sun_dir(d.NOON, decl).y)) - noon_deg[s]) < 0.1)
		var rs := _rise_set(d, decl)
		print("%s: sunrise %s, sunset %s, noon %.1f°" % [w.seasons.NAMES[s], _hm(rs[0]), _hm(rs[1]), noon_deg[s]])
		assert(absf(rs[0] + rs[1] - 2.0 * d.NOON) < 0.05, "symmetric around solar noon")
		for h in [rs[0] - 0.25, rs[1] + 0.25, fposmod(d.NOON + 12.0, 24.0)]:
			assert(d.sun_dir(h, decl).y < 0.0, "night")
		assert(d.sun_dir(rs[0] + 0.25, decl).y > 0.0 and d.sun_dir(rs[1] - 0.25, decl).y > 0.0)
		day_len.append(rs[1] - rs[0])
	var S = w.seasons.Season
	assert(day_len[S.SUMMER] > 15.0 and day_len[S.WINTER] < 9.0)
	assert(absf(day_len[S.AUTUMN] - 12.0) < 0.1 and absf(day_len[S.SPRING] - 12.0) < 0.1)
	# apply() follows the season: low winter sun at noon, already down at 18:00 in winter.
	var hour: float = d.time
	w.seasons.set_season(S.WINTER)
	d.set_time(d.NOON)
	assert(absf(rad_to_deg(asin(sun.global_basis.z.y)) - noon_deg[S.WINTER]) < 0.2)
	d.set_time(18.0)
	assert(sun.light_color.is_equal_approx(w.seasons.light.sun * d.MOON), "winter: moon by 18:00")
	w.seasons.set_season(S.SUMMER)
	d.set_time(hour)

	# Season × hour: winter at noon dimmer than summer at noon; switching hours keeps the winter tint.
	w.seasons.set_season(S.WINTER)
	assert(is_equal_approx(d.time, 18.75), "season switch must not move the clock")
	d.set_time(d.NOON)
	assert(is_equal_approx(sun.light_energy, noon_energy * w.seasons.LIGHT[S.WINTER].energy))
	assert(sun.light_color.is_equal_approx(w.seasons.light.sun))
	assert(w.seasons.sky.sky_horizon_color.is_equal_approx(w.seasons.light.haze))
	# The sky's own shader (not ProceduralSkyMaterial, whose glow stops dead at the horizon): the colours
	# reach its uniforms, and the sun/moon glow is computed outside the above-the-horizon branch.
	var code: String = w.seasons.sky.shader.code
	assert(w.seasons.sky.get_shader_parameter("sky_horizon_color") == w.seasons.light.haze)
	assert(code.find("if (LIGHT0_ENABLED)") > code.find("} else {"), "glow only above the horizon")
	assert(w.seasons.env.fog_depth_begin == w.seasons.light.fog)
	d.set_time(0.0)
	assert(sun.light_color.is_equal_approx(w.seasons.light.sun * d.MOON))
	w.seasons.set_season(S.SUMMER)
	assert(sun.light_color.is_equal_approx(w.seasons.base.sun * d.MOON), "season switch at night stays night")

	# Night sky cover: stars + Milky Way, shown at night only, brighter along the band's great circle
	# (well above the horizon) than 50° off it, high in the sky, and the same on every build.
	var sky = w.seasons.sky
	var img: Image = sky.sky_cover.get_image()
	assert(img.get_size() == Vector2i(2048, 1024))
	d.set_time(0.0)
	assert(sky.sky_cover_modulate.a == 1.0)
	d.set_time(d.NOON)
	assert(sky.sky_cover_modulate.a == 0.0)
	var e: Array = d._galaxy_axes()
	var top := 0.0
	var on := [0.0, 0]
	var off := [0.0, 0]
	for i in 720:
		var l := i / 720.0 * TAU
		var p: Vector3 = e[0] * cos(l) + e[1] * sin(l)
		top = maxf(top, p.y)
		for b in [-0.1, 0.0, 0.1, -0.87, 0.87]:  # sin of the galactic latitude
			var v: Vector3 = p * sqrt(1.0 - b * b) + e[2] * b
			if v.y < 0.35:  # 20° up, clear of the extinction near the horizon
				continue
			var acc: Array = on if absf(b) < 0.5 else off
			acc[0] += img.get_pixel(int(fposmod(atan2(v.x, -v.z) / TAU, 1.0) * 2048.0) % 2048,
				int(acos(v.y) / PI * 1024.0)).get_luminance()
			acc[1] += 1
	print("milky way: arch top %.0f°, mean on band %.3f, off %.3f" % [rad_to_deg(asin(top)), on[0] / on[1], off[0] / off[1]])
	assert(top > sin(deg_to_rad(60.0)), "the band arches high")
	assert(on[0] / on[1] > 4.0 * off[0] / off[1] and on[0] / on[1] > 0.05)
	assert(d._stars().get_image().get_data() == img.get_data(), "deterministic")
	# Village street lamps: on from dusk to dawn (lanterns glow, lights shown), off by day.
	var lv: Dictionary = w.layout(w.cell_of(Vector3(52.6, 0, 82.5)))  # the village nearest the spawn
	assert(not lv.lamps.is_empty())
	w.seasons.set_season(w.seasons.Season.SUMMER)
	for case in [[0.0, true], [13.0, false], [21.5, true], [6.0, false]]:  # summer: sunset 20:46, sunrise 5:14
		d.set_time(case[0])
		w._process(0.0)
		assert(w.lamps_on == case[1], "lamps at %s h" % case[0])
		assert((w.lamp_glass.emission_energy_multiplier > 0.0) == case[1])
		assert(w.get_tree().get_nodes_in_group("lamp_light").all(func(l): return l.visible == case[1]))
	# Lamp lights cast shadows; their distance fade is off in the iso view (camera 100 m away).
	var lights: Array = w.get_tree().get_nodes_in_group("lamp_light")
	assert(not lights.is_empty() and lights.all(func(l): return l.shadow_enabled and l.distance_fade_enabled))
	w.player.set_view(w.player.View.ISO)
	assert(lights.all(func(l): return not l.distance_fade_enabled))
	w.player.set_view(w.player.View.FIRST)
	assert(lights.all(func(l): return l.distance_fade_enabled))
	return _check_post(d)


## Grade by the hour, morning mist, bloom, Forward+ SSAO and sun shafts (summer, clear sky).
func _check_post(d) -> bool:
	var env: Environment = w.seasons.env
	var S = w.seasons.Season
	w.seasons.set_season(S.SUMMER)
	w.weather.set_preset(1)  # cirrus: no dimming
	var decl: float = d.DECLINATION[S.SUMMER]
	var rs := _rise_set(d, decl)
	var curve: Gradient = env.adjustment_color_correction.gradient
	var compat: bool = d.compat
	# The curve follows the hour: neutral midday = world.GRADE (Compatibility: a share of its bend).
	d.set_time(d.NOON)
	var noon: Array = w.grade_stops(w.GRADE, compat)
	for i in 3:
		assert(curve.get_color(i).is_equal_approx(noon[i]), "midday grade")
	var mid := func(h: float) -> Color:  # the mid stop of the raw (uncompressed) grade at an hour
		return d.grade(d.sun_dir(h, decl), 0.0)[1]
	var n: Color = mid.call(d.NOON)
	var dawn: Color = mid.call(rs[0] + 0.3)
	var golden: Color = mid.call(rs[1] - 1.5)
	var dusk: Color = d.grade(d.sun_dir(rs[1] + 0.3, decl), 0.0)[0]  # sun just under the horizon: darks
	var night: Color = mid.call(fposmod(d.NOON + 12.0, 24.0))
	assert(dawn.b - dawn.r > n.b - n.r + 0.03, "cool dawn")
	assert(golden.r - golden.b > n.r - n.b + 0.04, "golden late afternoon")
	assert(dusk.r > w.GRADE[0].r + 0.03 and dusk.b > w.GRADE[0].b, "violet dusk")
	assert(night.b > n.b + 0.05 and night.r < n.r - 0.05, "blue night")
	var flat: Color = d.grade(d.sun_dir(rs[1] - 1.5, decl), 1.0)[1]
	var off := func(c: Color) -> float: return absf(c.r - n.r) + absf(c.g - n.g) + absf(c.b - n.b)
	assert(off.call(flat) < off.call(golden) * 0.5, "overcast flattens the grade towards midday's")
	d.set_time(rs[1] - 1.5)
	assert(not curve.get_color(1).is_equal_approx(noon[1]), "apply() writes the hour's grade")

	# Morning mist: thickest around sunrise, gone by noon and in the evening; thicker in autumn and
	# after rain, lighter in iso. The pass reads the depth buffer (pools in low ground, clear nearby).
	assert(is_equal_approx(d.mist_amount(rs[0], decl), 1.0) and d.mist_amount(d.NOON, decl) == 0.0)
	assert(d.mist_amount(rs[0] + 4.0, decl) == 0.0 and d.mist_amount(rs[1], decl) == 0.0)
	assert(w.mist_mat.shader.code.contains("hint_depth_texture"))
	d.set_time(rs[0] + 0.5)
	var summer_mist: float = w.mist_mat.get_shader_parameter("density")
	assert(w.mist.visible and summer_mist > 0.0)
	w.player.set_view(w.player.View.ISO)
	d.apply()
	assert(w.mist_mat.get_shader_parameter("density") < summer_mist * 0.5, "iso: lighter mist")
	w.player.set_view(w.player.View.FIRST)
	w.seasons.set_season(S.AUTUMN)
	d.set_time(_rise_set(d, d.DECLINATION[S.AUTUMN])[0] + 0.5)
	var autumn_mist: float = w.mist_mat.get_shader_parameter("density")
	assert(autumn_mist > summer_mist, "autumn mist")
	w.weather.damp = 1.0
	d.apply()
	assert(w.mist_mat.get_shader_parameter("density") > autumn_mist * 1.5, "after rain")
	w.seasons.set_season(S.SUMMER)
	w.weather.set_preset(1)
	d.set_time(d.NOON)
	assert(not w.mist.visible)

	# Bloom: on, soft, high threshold, and the lit lanterns go past it (the grass doesn't).
	assert(env.glow_enabled and env.glow_intensity <= 0.5 and env.glow_bloom == 0.0)
	assert(env.glow_hdr_threshold >= 0.9)
	w.set_lamps(true)
	var lamp: Color = w.lamp_color * w.lamp_glass.emission_energy_multiplier
	assert(maxf(lamp.r, maxf(lamp.g, lamp.b)) > env.glow_hdr_threshold, "lanterns bloom")
	w.set_lamps(false)

	# Forward+: SSAO on by default (gfx.gd), sun shafts (volumetric fog) only while the sun is low, never in iso.
	if not compat:
		assert(env.ssao_enabled)
		d.set_time(rs[1] - 1.5)
		assert(env.volumetric_fog_enabled and env.volumetric_fog_density > 0.0)
		w.player.set_view(w.player.View.ISO)
		d.apply()
		assert(not env.volumetric_fog_enabled)
		w.player.set_view(w.player.View.FIRST)
		d.set_time(d.NOON)
		assert(not env.volumetric_fog_enabled, "no shafts at noon")
	return true
