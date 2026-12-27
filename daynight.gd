extends Node
## Day/night cycle. The time of day (hours, 0-24) runs on its own and is scrubbed with +/-.
## Combines with seasons.gd: `seasons.light` holds the season's noon light (keys sun, energy, top,
## haze, fog, ambient, shadow) and apply() turns it into the final sun/sky/fog/ambient for the current
## hour and weather (weather.gd's overcast, rain and lightning flash).
## seasons.set_season() stores its values there and calls apply(); nothing else writes those.
## At night the DirectionalLight3D becomes the moon (opposite the sun). The sky's sun/moon disc
## comes from a separate sky-only light: lit by the dim scene light, it showed as a dark blob in
## front of the bright winter haze at sunset.

const NOON := 13.0  # sun due south at its highest
# Real sun path at a mid-latitude: noon elevation 90° - LATITUDE + declination (67° summer, 21° winter),
# so summer days are long and winter days short. Dusk, moon, stars and disc all follow dir.y.
const LATITUDE := deg_to_rad(46.0)
const DECLINATION := [deg_to_rad(23.4), 0.0, deg_to_rad(-23.4), 0.0]  # by seasons.Season
const START := 10.0
const DAY_SECONDS := 1200.0  # real seconds per game day (20 min)
const SCRUB_SPEED := 2.0  # game hours per real second while + or - is held
const TAP := 0.25  # game hours per press
# Multipliers of the season's colours (white = the season's noon look).
const SUN_WARM := Color(1.0, 0.62, 0.38)
const MOON := Color(0.55, 0.65, 1.0)
const MOON_ENERGY := 0.35
const DUSK_HAZE := Color(1.3, 0.82, 0.6)
const NIGHT_HAZE := Color(0.1, 0.14, 0.3)
const NIGHT_TOP := Color(0.04, 0.07, 0.2)
const NIGHT_AMBIENT := Color(0.1, 0.14, 0.3)  # Compatibility renderer only (flat ambient)
const FLASH := 0.7  # sky brightening by a close lightning strike
# Grade by the hour: colour-correction curves (dark, mid, light stops, like world.GRADE, which is the
# neutral bright midday) the curve leans towards: cool dawn, golden late afternoon, pink/violet dusk,
# deep blue night. Overcast flattens them back towards midday's (not the night's).
const DAWN_GRADE := [Color(0.03, 0.06, 0.16), Color(0.5, 0.51, 0.55), Color(0.98, 0.98, 1.0)]
const GOLDEN_GRADE := [Color(0.05, 0.04, 0.08), Color(0.57, 0.5, 0.4), Color(1.0, 0.95, 0.82)]
const DUSK_GRADE := [Color(0.09, 0.03, 0.14), Color(0.56, 0.46, 0.52), Color(1.0, 0.92, 0.9)]
const NIGHT_GRADE := [Color(0.01, 0.04, 0.14), Color(0.43, 0.48, 0.62), Color(1.0, 0.95, 0.86)]  # warm lanterns
# Morning valley mist (world.MIST_SHADER): extinction per m at the water level at its peak (around
# sunrise, burnt off by mid-morning), by season, thicker after rain (weather.damp), lighter in the iso
# view (whose camera looks down through 100 m of air).
const MIST := 0.1
const MIST_FALLOFF := 0.25  # per m: halves every ~2.8 m above the water, so it pools in the low ground
const MIST_SEASON := [0.6, 1.0, 0.7, 0.8]  # by seasons.Season
const MIST_ISO := 0.35
# Sun shafts (Forward+, gfx.gd's "volumetric" option): volumetric fog density while the sun is low.
const SHAFTS := 0.012
# Milky Way: pole of its great circle (22° up towards SE, so the band arches 68° high from SW to NE),
# core longitude along it from the SW horizon (24° up in the WSW), and glow colours/strength (sRGB).
const GALAXY_POLE := Vector3(0.656, 0.375, 0.656)
const CORE_L := 0.45
const MW_WARM := Color(1.0, 0.85, 0.66)
const MW_COOL := Color(0.72, 0.82, 1.0)
const MW_STRENGTH := 0.22
const MW_GRID := 384  # glow computed at this width, then upscaled (build time ~ MW_GRID²)

var world  # world.gd
var time := START
var day := 0
var held := {}  # physical keycode -> +1/-1 while a +/- key is down
var _applied := -1  # minute of the day last applied
var disc := DirectionalLight3D.new()  # sky-only: draws the sun/moon, lights nothing
var compat := RenderingServer.get_current_rendering_method() == "gl_compatibility"


func _ready() -> void:
	world.seasons.sun.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	disc.sky_mode = DirectionalLight3D.SKY_MODE_SKY_ONLY
	add_child(disc)
	world.seasons.sky.sky_cover = _stars()
	apply()


## +1 for '+' (time_forward: by default also the unshifted '=' key on QWERTY and the keypad), -1 for
## '-' (time_back), else 0.
static func key_dir(e: InputEventKey) -> int:
	return int(e.is_action(&"time_forward")) - int(e.is_action(&"time_back"))


func _unhandled_input(e: InputEvent) -> void:
	if not e is InputEventKey or e.echo:
		return
	if not e.pressed:  # release events carry no unicode, so match the press by physical key
		held.erase(e.physical_keycode)
		return
	var d := key_dir(e)
	if d:
		held[e.physical_keycode] = d
		set_time(time + d * TAP)


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_PAUSED:
		held.clear()  # the release would be missed (paused: _unhandled_input doesn't run)


func _process(delta: float) -> void:
	var scrub := 0
	for d in held.values():
		scrub += d
	set_time(time + delta * (24.0 / DAY_SECONDS + SCRUB_SPEED * clampi(scrub, -1, 1)))


## Applied every frame: stepping the light once per game minute made every shadow jump 0.25°.
func set_time(h: float) -> void:
	day += floori(h / 24.0)  # past midnight either way
	time = fposmod(h, 24.0)
	apply()


## Game hours since day 0 at midnight: the clock the weather and the cloud drift follow.
func hours() -> float:
	return day * 24.0 + time


func clock() -> String:
	var m := floori(time * 60.0)
	return "%02d:%02d" % [m / 60, m % 60]


## Unit vector towards the sun (+X east, +Y up, +Z south) for a solar declination: rises in the east
## (north of it in summer, south in winter), due south at NOON, sets in the west.
static func sun_dir(h: float, decl := 0.0) -> Vector3:
	var a := (h - NOON) / 24.0 * TAU  # hour angle
	return Vector3(-cos(decl) * sin(a),
		sin(LATITUDE) * sin(decl) + cos(LATITUDE) * cos(decl) * cos(a),
		sin(LATITUDE) * cos(decl) * cos(a) - cos(LATITUDE) * sin(decl))


func apply() -> void:
	var s: Dictionary = world.seasons.light
	var sun: DirectionalLight3D = world.seasons.sun
	var sky = world.seasons.sky
	var env: Environment = world.seasons.env
	var dir := sun_dir(time, DECLINATION[world.seasons.season])
	var day := smoothstep(-0.15, 0.2, dir.y)
	# Peaks at sunrise/sunset, gone by ~11° so the low winter sun (10:00 ≈ 9.5°) doesn't paint a dawn sky.
	var warm := 1.0 - smoothstep(0.0, 0.2, absf(dir.y - 0.02))
	if dir.y >= 0.0:
		sun.basis = Basis.looking_at(-dir)
		sun.light_color = s.sun * Color.WHITE.lerp(SUN_WARM, warm)
		sun.light_energy = s.energy * smoothstep(0.0, 0.1, dir.y)
	else:  # both lights are 0 at the horizon, so the swap doesn't show
		sun.basis = Basis.looking_at(dir)
		sun.light_color = s.sun * MOON
		sun.light_energy = s.energy * MOON_ENERGY * smoothstep(0.0, 0.15, -dir.y)
	disc.basis = sun.basis
	world.terrain_mat.set_shader_parameter("sun_dir", sun.basis.z)  # warm/cool slopes (seasons.TERRAIN_SHADER)
	disc.light_color = sun.light_color
	disc.light_energy = (1.0 + warm) * smoothstep(0.0, 0.05, dir.y) if dir.y >= 0.0 \
		else 0.6 * smoothstep(0.0, 0.05, -dir.y)
	# Weather: overcast dims the sun and its shadows and greys the sky, rain shortens the view,
	# lightning flashes the sky and the ambient light.
	var wx = world.weather
	var dim: float = wx.overcast if wx else 0.0
	var flash: Color = Color(1, 1, 1, 0) * (wx.flash * FLASH if wx else 0.0)
	sun.light_energy *= 1.0 - 0.75 * dim
	sun.shadow_opacity = s.shadow * (1.0 - 0.85 * dim)
	var haze: Color = _grey(s.haze * NIGHT_HAZE.lerp(Color.WHITE, day).lerp(DUSK_HAZE, warm), dim) + flash
	sky.sky_horizon_color = haze
	sky.ground_horizon_color = haze
	sky.ground_bottom_color = haze
	sky.sky_top_color = _grey(s.top * NIGHT_TOP.lerp(Color.WHITE, day), dim) + flash
	# Stars once the sun is down, hidden by overcast (sheet clouds aren't quite opaque, stars are bright).
	sky.sky_cover_modulate = Color(1, 1, 1, (1.0 - smoothstep(-0.25, -0.05, dir.y)) * (1.0 - dim))
	env.fog_light_color = haze
	env.fog_depth_begin = s.fog * (1.0 - 0.6 * (wx.rain if wx else 0.0))
	env.ambient_light_color = s.ambient * NIGHT_AMBIENT.lerp(Color.WHITE, day) * (1.0 - 0.3 * dim)
	env.ambient_light_energy = world.seasons.base.ambient_energy * (1.0 + 6.0 * flash.r)
	# The grade's saturation boost is for clear daylight: softer under overcast, in the low warm sun, at night.
	env.adjustment_saturation = world.GRADE_SATURATION * (1.0 - 0.45 * dim - 0.25 * warm - 0.2 * (1.0 - day))
	var curve: Gradient = env.adjustment_color_correction.gradient
	var stops: Array = world.grade_stops(grade(dir, dim), compat)
	for i in 3:
		curve.set_color(i, stops[i])
	# Mist: hazy colour, brighter and warmer towards the sun. Lighter in iso (its view turns the depth fog off).
	var m: float = MIST * MIST_SEASON[world.seasons.season] * mist_amount(time, DECLINATION[world.seasons.season]) \
		* (1.0 + (wx.damp if wx else 0.0)) * (1.0 if env.fog_enabled else MIST_ISO)
	world.mist.visible = m > 0.0
	world.mist_mat.set_shader_parameter("density", m)
	world.mist_mat.set_shader_parameter("falloff", MIST_FALLOFF)
	world.mist_mat.set_shader_parameter("colour", haze.lerp(Color.WHITE, 0.15 * day))
	world.mist_mat.set_shader_parameter("glow", haze.lerp(sun.light_color, 0.6 * day))
	world.mist_mat.set_shader_parameter("sun_dir", dir)
	# Shafts while the sun is low and up, in clear air, not in iso (volumetric fog there: everything).
	var shafts := SHAFTS * (1.0 - smoothstep(0.15, 0.55, dir.y)) * smoothstep(0.03, 0.15, dir.y) * (1.0 - dim)
	env.volumetric_fog_enabled = world.gfx.on.volumetric and env.fog_enabled and shafts > 1e-4
	env.volumetric_fog_density = shafts
	if floori(time * 60.0) != _applied:  # the clock only shows minutes: don't relayout the HUD every frame
		_applied = floori(time * 60.0)
		world._update_hud()


## Colour-correction stops for a sun direction and overcast: midday's world.GRADE leaning towards dawn
## (sun in the east) or golden (west) as the sun gets low, dusk's violet around the horizon in the
## evening, then the night's blue.
func grade(dir: Vector3, dim: float) -> Array:
	var morning := smoothstep(-0.2, 0.2, dir.x)
	var low := (1.0 - smoothstep(0.08, 0.45, dir.y)) * (1.0 - 0.8 * dim)
	var twilight := (1.0 - smoothstep(-0.06, 0.08, dir.y)) * (1.0 - 0.8 * dim)
	var night := 1.0 - smoothstep(-0.3, -0.08, dir.y)
	var out := []
	for i in 3:
		var c: Color = world.GRADE[i].lerp(GOLDEN_GRADE[i].lerp(DAWN_GRADE[i], morning), low)
		c = c.lerp(DUSK_GRADE[i].lerp(DAWN_GRADE[i], morning), twilight)
		out.append(c.lerp(NIGHT_GRADE[i], night))
	return out


## 0..1 morning mist by the hour: gathers in the second half of the night, thickest from an hour
## before to an hour after sunrise, burnt off ~3.5 h after it.
static func mist_amount(h: float, decl: float) -> float:
	var rise := NOON - acos(clampf(-tan(LATITUDE) * tan(decl), -1.0, 1.0)) / TAU * 24.0
	var t := fposmod(h - rise + 12.0, 24.0) - 12.0  # hours from sunrise
	return smoothstep(-6.0, -1.0, t) * (1.0 - smoothstep(1.0, 3.5, t))


## Overcast sky: towards its own grey, darker.
static func _grey(c: Color, dim: float) -> Color:
	var l := c.get_luminance()
	return c.lerp(Color(l, l, l * 1.05), minf(dim * 1.1, 1.0)) * (1.0 - 0.45 * dim)


## Star field and Milky Way for the sky cover (equirectangular, row 0 = zenith), faded in at night.
func _stars() -> ImageTexture:
	var glow := _milky_way()
	glow.resize(2048, 512, Image.INTERPOLATE_BILINEAR)  # the glow is soft: a coarse grid is enough
	var img := Image.create(2048, 1024, false, Image.FORMAT_RGB8)
	img.blit_rect(glow, Rect2i(0, 0, 2048, 512), Vector2i.ZERO)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for i in 2500:  # uniform over the upper hemisphere
		var row := int(acos(rng.randf()) / PI * 1024.0)
		img.set_pixel(rng.randi() % 2048, row, Color.WHITE * rng.randf_range(0.3, 1.0))
	var e := _galaxy_axes()
	for i in 4000:  # faint stars crowding along the band, most around the core
		var l := rng.randf() * TAU
		var core := _core(l)
		var b := rng.randfn(0.0, 0.05 + 0.07 * core)
		var d: Vector3 = (e[0] * cos(l) + e[1] * sin(l)) * cos(b) + e[2] * sin(b)
		if d.y <= 0.0 or rng.randf() > 0.35 + 0.65 * core:
			continue
		var px := Vector2i(int(fposmod(atan2(d.x, -d.z) / TAU, 1.0) * 2048.0) % 2048, int(acos(d.y) / PI * 1024.0))
		img.set_pixelv(px, img.get_pixelv(px) + Color.WHITE * rng.randf_range(0.08, 0.3))
	return ImageTexture.create_from_image(img)


## [e1, e2, pole] of the Milky Way's great circle: e1 on the horizon (south-west), e2 its top.
func _galaxy_axes() -> Array:
	var n := GALAXY_POLE.normalized()
	var e1 := n.cross(Vector3.UP).normalized()
	return [e1, e1.cross(n), n]


## 1 at the galactic core (longitude CORE_L along the band), 0 far from it.
func _core(l: float) -> float:
	return exp(-pow(angle_difference(l, CORE_L) / 0.6, 2.0))


## Milky Way glow on a coarse MW_GRID x MW_GRID/4 grid, the sky half of an equirectangular map (~1° per
## texel): a soft band around the great circle, wider, brighter and warmer at the core, split by dust
## lanes, dimmed near the horizon. Noise is sampled at the 3D direction: no seam, no zenith stretching.
func _milky_way() -> Image:
	var gw := MW_GRID
	var gh := MW_GRID / 4
	var img := Image.create(gw, gh, false, Image.FORMAT_RGB8)
	var e := _galaxy_axes()
	var e1: Vector3 = e[0]
	var e2: Vector3 = e[1]
	var n: Vector3 = e[2]
	var clumps := FastNoiseLite.new()
	clumps.seed = 3
	clumps.frequency = 2.0  # per unit of direction: ~30° clouds
	clumps.fractal_octaves = 3
	var dust := FastNoiseLite.new()
	dust.seed = 5
	dust.frequency = 6.0
	dust.fractal_octaves = 4
	var sp := PackedFloat32Array()
	var cp := PackedFloat32Array()
	for x in gw:
		sp.append(sin((x + 0.5) / gw * TAU))
		cp.append(cos((x + 0.5) / gw * TAU))
	for y in gh:
		var st := sin((y + 0.5) / (2 * gh) * PI)
		var ct := cos((y + 0.5) / (2 * gh) * PI)
		var fade := smoothstep(0.0, 0.3, ct)  # extinction near the horizon
		for x in gw:
			var d := Vector3(st * sp[x], ct, -st * cp[x])
			var b := d.dot(n)  # sine of the galactic latitude
			if absf(b) > 0.6:
				continue
			var core := _core(atan2(d.dot(e2), d.dot(e1)))
			var c := clumps.get_noise_3dv(d)
			var w := (0.1 + 0.1 * core) * (1.0 + 0.35 * c)
			var r := b / w
			var k := dust.get_noise_3dv(d)
			var rift := (b - 0.04 * c) / (0.3 * w)
			var glow := (exp(-r * r) * (0.6 + 0.4 * core) * (0.8 + 0.4 * c) + 0.15 * exp(-r * r / 3.24)) \
				* (1.0 - 0.7 * exp(-rift * rift) * smoothstep(-0.3, 0.2, k)) \
				* (1.0 - 0.4 * smoothstep(0.0, 0.5, k)) * fade  # rift along the plane, patchy dust
			img.set_pixel(x, y, MW_COOL.lerp(MW_WARM, clampf(core + 0.3 * c, 0.0, 1.0)) * (glow * MW_STRENGTH))
	return img
