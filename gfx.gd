extends Node
## Graphics options, one switch per effect (menu.gd's "Options graphiques" page, saved with its settings).
## `on` holds them; apply() pushes them all to the materials, the environment and the sun, so it can be
## called again at any time. What follows the hour, the season or the weather is set in _process.
## The textures are generated noise, projected in world space as the models have no UVs, or photo.gd's.

const Photo := preload("res://photo.gd")
const Water := preload("res://water.gd")
# [key, label, default in Forward+, default in Compatibility (web), needs Forward+]
const OPTIONS := [
	["waves", "Vagues et écume", true, true, false],
	["clouds", "Nuages volumétriques", false, false, false],  # doubles the frame time at 2560x1440 (M1 Pro)
	["photo", "Textures photo", false, false, false],  # replaces the next three where there is a photo
	["noise", "Bruit procédural", true, true, false],
	["normal", "Relief des surfaces (normal maps)", true, false, false],
	["roughness", "Rugosité variable", true, false, false],
	["ssao", "Occlusion ambiante", true, false, false],
	["sky", "Ciel HDR", true, true, false],
	["shadows", "Ombres douces", true, true, false],
	["planar", "Reflets sur l'eau", false, false, false],
	["sss", "Lumière à travers les feuilles (SSS)", true, true, false],
	["particles", "Pollen et lucioles", true, true, false],
	["volumetric", "Rayons de lumière (volumétrique)", true, false, true],
	["motion", "Flou de mouvement", false, false, true],
	["grade", "Étalonnage des couleurs", true, true, false],
]
# "Branches des arbres", the one option with more than two states: world.TreeLevel order.
const BRANCHES := ["Simples", "Normales", "Denses"]
const BRANCHES_DEFAULT := 1
# By the end of a model's material name: [texture repeats per metre, normal strength, roughness].
# Bark and wood are stretched along Y into grain.
const SURFACES := {
	"bark": [Vector3(1.5, 0.3, 1.5), 1.0, 0.95], "wood": [Vector3(1.6, 0.4, 1.6), 0.6, 0.85],
	"raw": [Vector3(1.6, 0.4, 1.6), 0.6, 0.85], "post": [Vector3(1.6, 0.4, 1.6), 0.6, 0.85],
	"deck": [Vector3(1.6, 0.4, 0.4), 0.6, 0.85], "crate": [Vector3(1.6, 0.4, 1.6), 0.6, 0.85],
	"stone": [Vector3.ONE * 0.8, 1.2, 0.85], "dark": [Vector3.ONE * 0.8, 1.2, 0.85],
	"trim": [Vector3.ONE * 0.8, 0.8, 0.85], "moss": [Vector3.ONE * 2.0, 0.8, 1.0],
	"wall": [Vector3.ONE * 0.6, 0.5, 1.0], "roof": [Vector3.ONE * 1.2, 0.9, 0.8],
	"leaves": [Vector3.ONE * 2.0, 0.8, 0.65], "ivy": [Vector3.ONE * 2.0, 0.8, 0.65]}
const TRANSLUCENT := ["leaves", "ivy", "foliage", "blossom", "hen"]
const BACKLIGHT := Color(0.4, 0.4, 0.4)  # share of the light coming through, times the leaf's own colour
const SUN_SIZE := 0.6  # degrees (the real one is 0.53): shadows blur away from what casts them
const WATER_LAYER := 2  # visual layer bit of the water, the mist and the piers' feet, which the mirror camera doesn't see
const MIRROR_SCALE := 0.5  # of the window's resolution
# Looking for water in view (_water_in_view): rays from the camera, all around, over the terrain's lowest points.
const RAYS := 128
const RAY_STEP := 8.0  # m, or RAY_GROWTH of the distance
const RAY_GROWTH := 0.04
const RAY_FINE := 0.5  # of those steps, to look again at water found only…
const RAY_FAR := 0.8  # …past this share of the view distance: the wide steps miss crests hiding it, and in that
# fog a gap between two rays may go unseen
const RAY_BUDGET := 200  # steps per frame: about 16 frames all round at the default view distance…
const RAY_PER_M := 400.0  # …and more when moving fast (gliding): all round at least every 8 m there
const RAY_LIFT := 0.5  # m above the camera: water about to show over a crest is found ahead of time
const RAY_JUMP := 5.0  # m in a frame: a camera cut, what the rays found is void
const SHUTTER := 1.0 / 90.0  # s of movement in the motion blur, whatever the frame rate
# Second pass of the water: the scene seen from under the surface, stronger at grazing angles.
const MIRROR_SHADER := """
shader_type spatial;
render_mode unshaded, depth_draw_never, shadows_disabled;
uniform sampler2D mirror : filter_linear, repeat_disable;
uniform float ripple = 0.03;
uniform float strength = 1.0;
""" + Water.WAVES + Water.FOAM_CODE + Water.VERTEX_CODE + """
void fragment() {
	vec2 uv = rest * 0.125;
	vec2 n = texture(normal_texture, uv + drift).xy + texture(normal_texture, uv * 0.5 - drift).xy - 1.0;
	float detail = 1.0 - smoothstep(25.0, 80.0, length(VERTEX));
	vec4 s = surface(rest, 0.0, detail);
	vec3 up = (VIEW_MATRIX * vec4(normalize(s.xyz), 0.0)).xyz;
	n += s.xz * 1.5;
	vec2 at =clamp(vec2(SCREEN_UV.x, 1.0 - SCREEN_UV.y) + n * ripple, vec2(0.001), vec2(0.999));
	vec3 c = texture(mirror, at).rgb;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	ALBEDO = OUTPUT_IS_SRGB ? c : pow(c, vec3(2.2));
#else
	ALBEDO = c;
#endif
	ALPHA = edge * strength * (1.0 - foam_at(rest, s.w, detail)) * (0.06 + 0.84 * pow(1.0 - clamp(dot(up, VIEW), 0.0, 1.0), 3.0));
}
"""

static var compat := RenderingServer.get_current_rendering_method() == "gl_compatibility"

var world  # world.gd
var on := {}  # option key -> bool
var branches := BRANCHES_DEFAULT  # index in BRANCHES
var surfaces := []  # [StandardMaterial3D, its SURFACES entry or null, its own roughness and colour, its Photo.PARTS entry or null]
var photo_mats := []  # [ShaderMaterial made with Photo.CODE, its Photo.PARTS entry]
var translucent: Array[StandardMaterial3D] = []
var bumps := _noise(null)  # normal map
var stains := _noise([0.74, 1.0])  # times the albedo
var polish := _noise([0.55, 1.0])  # times the roughness
var motes: CPUParticles3D  # carried by the player: pollen by day, fireflies on warm nights
var mirror := SubViewport.new()
var mirror_cam := Camera3D.new()
var mirror_mat := ShaderMaterial.new()
var blur: CompositorEffect  # motion_blur.gd, null without a RenderingDevice
var _drift := Vector2.ZERO  # of the waves
var _seen := {}  # ray -> corners of the stretch of water it found, on the water's plane
var _ray := 0  # the next one
var _rays_known := 0  # cast since the last camera cut
var _eye := Vector3.INF  # of the last frame
var _steps: Array[Vector3] = []  # along a ray: distance of the near and far end, height of the waves there
var _fine_steps: Array[Vector3] = []  # the same, RAY_FINE
var _reach := 0.0  # m, of both


static func available(option: Array) -> bool:
	return not (compat and option[4])


static func default(option: Array) -> bool:
	return option[3] if compat else option[2]


## Tiling noise: a normal map, or greys within `greys` ([dark, light]).
static func _noise(greys) -> NoiseTexture2D:
	var t := NoiseTexture2D.new()
	var n := FastNoiseLite.new()
	n.seed = 21
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.frequency = 0.03
	n.fractal_octaves = 4
	t.width = 256
	t.height = 256
	t.seamless = true
	t.generate_mipmaps = true
	t.noise = n
	if greys == null:
		t.as_normal_map = true
		t.bump_strength = 6.0
	else:
		t.color_ramp = Gradient.new()
		t.color_ramp.colors = PackedColorArray(greys.map(func(v): return Color(v, v, v)))
	return t


## After world loaded its models and seasons.setup() found the sun and the environment.
func setup() -> void:
	for o in OPTIONS:
		on[o[0]] = default(o)
	var meshes: Array = world.species + world.bush_meshes + world.rock_meshes + world.house_meshes \
		+ world.cabin_meshes + world.landmark_meshes + world.feature_meshes + world.camps.meshes \
		+ world.flowers.map(func(f): return f.mesh)
	for mi: MeshInstance3D in world.player.avatar.find_children("", "MeshInstance3D"):
		meshes.append(mi.mesh)
	var mats: Array = world.interiors.mats.values()
	for m: Mesh in meshes:
		mats.append_array(range(m.get_surface_count()).map(m.surface_get_material))
	for any: Material in mats:
		var mat := any as StandardMaterial3D
		if mat:
			var part := mat.resource_name.get_slice("_", mat.resource_name.get_slice_count("_") - 1)
			var photo = Photo.part(mat.resource_name)
			if part in SURFACES or photo:
				surfaces.append([mat, SURFACES.get(part), mat.roughness, mat.albedo_color, photo])
			if part in TRANSLUCENT:
				translucent.append(mat)
	# What the scripts build: photos only, no noise.
	for m: Mesh in world.prop_meshes + [world.lamp_meshes[0], world.life.laundry_mesh, world.life.forge_mesh]:
		for i in m.get_surface_count():
			var mat := m.surface_get_material(i) as StandardMaterial3D
			var photo = Photo.part(mat.resource_name)
			if photo:
				surfaces.append([mat, null, mat.roughness, mat.albedo_color, photo])
	for mat in world.seasons.snowy_mats:
		add_photo(mat, Photo.PARTS.leaves)
	for mat in world.seasons.snowy_roofs:
		add_photo(mat, Photo.PARTS.roof)
	for m: Mesh in world.life.animal_meshes:
		for i in m.get_surface_count():
			add_photo(m.surface_get_material(i), ["fur", 0.8])
	var sails: Mesh = world.landmark_meshes[-1]
	for i in sails.get_surface_count():
		add_photo(sails.surface_get_material(i), Photo.part(sails.surface_get_material(i).resource_name))
	add_photo(world.cat_mat, ["fur", 0.4])
	add_photo(world.life.cloth_mat, Photo.PARTS.cloth)
	world.terrain_mat.set_shader_parameter("bumps", bumps)
	world.terrain_mat.set_shader_parameter("stains", stains)
	world.water_mat.normal_texture = bumps

	motes = world.seasons._drifting([Color(1.0, 0.95, 0.7)], Vector2(0.025, 0.025), 220, 9.0, Vector3(0.06, 0.02, 0.03))
	motes.position.y = 1.5
	(motes.mesh.surface_get_material(0) as StandardMaterial3D).shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	world.player.add_child(motes)

	mirror.render_target_update_mode = SubViewport.UPDATE_DISABLED
	mirror.use_hdr_2d = not compat  # linear, untonemapped: the main view does that
	mirror.positional_shadow_atlas_size = 0
	mirror.mesh_lod_threshold = 4.0
	mirror_cam.cull_mask &= ~WATER_LAYER
	mirror_cam.compositor = Compositor.new()  # no motion blur in there
	mirror.add_child(mirror_cam)
	add_child(mirror)
	world.mist.layers = WATER_LAYER
	mirror_mat.shader = Shader.new()
	mirror_mat.shader.code = MIRROR_SHADER
	mirror_mat.render_priority = 1  # over the water itself
	mirror_mat.set_shader_parameter("mirror", mirror.get_texture())
	mirror_mat.set_shader_parameter("normal_texture", bumps)
	mirror_mat.set_shader_parameter("rate", world.water_mat.get_shader_parameter("rate"))

	if RenderingServer.get_rendering_device():
		blur = preload("res://motion_blur.gd").new()
		var we: WorldEnvironment = world.find_children("", "WorldEnvironment", false, false)[0]
		we.compositor = Compositor.new()
		we.compositor.compositor_effects = [blur]
	apply()


## A shader made with Photo.CODE follows the "photo" option from now on.
func add_photo(mat: ShaderMaterial, entry: Array) -> void:
	photo_mats.append([mat, entry])
	Photo.put(mat, on.get("photo", false), entry)  # before setup(): off


func set_option(key: String, value: bool) -> void:
	on[key] = value
	apply()


func set_branches(value: int) -> void:
	branches = value
	apply()


func apply() -> void:
	world.set_tree_level(branches)
	for o in OPTIONS:
		on[o[0]] = on[o[0]] and available(o)
	for s in surfaces:
		var mat: StandardMaterial3D = s[0]
		var photo = s[4] if on.photo else null
		var own: bool = s[1] != null and not photo  # the noise
		mat.uv1_world_triplanar = own and (on.noise or on.normal or on.roughness)
		mat.uv1_triplanar = photo and photo[0] not in Photo.BY_UV or mat.uv1_world_triplanar
		mat.uv1_triplanar_sharpness = Photo.SHARPNESS if photo else 1.0
		mat.uv1_scale = Vector3.ONE / photo[1] if photo else (s[1][0] if own else Vector3.ONE)
		mat.albedo_color = Photo.gain(s[3]) if photo else s[3]
		mat.albedo_texture = Photo.tex(photo[0]) if photo else (stains if own and on.noise else null)
		mat.normal_enabled = photo or own and on.normal
		mat.normal_texture = Photo.tex(photo[0] + "_n") if photo else (bumps if own and on.normal else null)
		mat.normal_scale = s[1][1] if own else 1.0
		mat.roughness_texture = mat.normal_texture if photo else (polish if own and on.roughness else null)
		mat.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_BLUE if photo else BaseMaterial3D.TEXTURE_CHANNEL_RED
		mat.roughness = 1.0 if photo else (s[1][2] if own and on.roughness else s[2])
	for m in photo_mats:
		Photo.put(m[0], on.photo, m[1])
	world.seasons.tint_leaves()
	world.terrain_mat.set_shader_parameter("photo_on", on.photo)
	world.terrain_mat.set_shader_parameter("photos", Photo.tex("ground") if on.photo else null)
	world.terrain_mat.set_shader_parameter("photo_bumps", Photo.tex("ground_n") if on.photo else null)
	for mat in translucent:
		mat.backlight_enabled = on.sss
		mat.backlight = BACKLIGHT
		mat.subsurf_scatter_enabled = on.sss and not compat
		mat.subsurf_scatter_strength = 0.25
	world.seasons.set_forest_backlight(BACKLIGHT if on.sss else Color.BLACK)
	for key in ["noise", "normal", "roughness"]:
		world.terrain_mat.set_shader_parameter(key + "_on", on[key])
	world.water_mat.normal_enabled = on.normal
	var env: Environment = world.seasons.env
	env.ssao_enabled = on.ssao
	env.adjustment_enabled = on.grade
	var sun: DirectionalLight3D = world.seasons.sun
	sun.light_angular_distance = SUN_SIZE if on.shadows and not compat else 0.0
	sun.shadow_blur = world.SHADOW_BLUR if on.shadows else 0.0
	var q := RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM if on.shadows else RenderingServer.SHADOW_QUALITY_HARD
	RenderingServer.directional_soft_shadow_filter_set_quality(q)
	RenderingServer.positional_soft_shadow_filter_set_quality(q)
	world.water_mat.next_pass = mirror_mat if on.planar else null
	if blur:
		blur.enabled = on.motion
	if world.daynight:  # the volumetric light comes and goes with the hour
		world.daynight.apply()


func _process(delta: float) -> void:
	var wx = world.weather
	var winter: bool = wx.winter()
	world.seasons.sky.set_shader_parameter("hdr", (1.0 - wx.overcast) if on.sky else 0.0)
	# Waves: the wind's, still under the ice.
	if not winter:
		_drift = (_drift + wx.wind * delta * 0.02).posmod(2.0)  # 2: a whole repeat of the half-scale waves too
	var strength: float = 1.0 + minf(maxf(wx.rain * 2.0, wx.overcast * 0.5), 1.0) if on.waves and not winter else 0.0
	mirror_mat.set_shader_parameter("wave", world.water_mat.flow(delta, wx.wind, strength))
	world.water_mat.drift = _drift
	world.water_mat.normal_scale = 0.1 if winter else 0.35 + 0.4 * wx.rain
	if blur:
		blur.strength = minf(SHUTTER / maxf(delta, 1e-4), 1.0)
	_float_motes(wx, winter)
	_mirror(winter)


func _float_motes(wx, winter: bool) -> void:
	var up: float = world.daynight.sun_dir(world.daynight.time, world.daynight.DECLINATION[world.seasons.season]).y
	var night := up < -0.05
	var season: int = world.seasons.season
	var S = world.seasons.Season
	var show: bool = on.particles and not winter and wx.rain < 0.05 and (season in [S.SUMMER, S.SPRING] if night else up > 0.05)
	if motes.emitting != show:
		motes.emitting = show
		motes.visible = show
	motes.scale_amount_min = 2.0 if night else 0.7
	motes.scale_amount_max = 3.5 if night else 1.4
	var mat: StandardMaterial3D = motes.mesh.surface_get_material(0)
	mat.albedo_color = Color(2.2, 2.6, 0.7) if night else Color(1.0, 1.0, 1.0)  # past the glow threshold


## The mirror camera is the current one reflected in the water's plane. Its Y axis is flipped back to
## keep a proper rotation, so MIRROR_SHADER reads the picture upside down. There is no clip plane:
## the lake beds and banks are seen from below, where they are culled, and the piers' feet are on
## WATER_LAYER.
func _mirror(winter: bool) -> void:
	var cam := get_viewport().get_camera_3d()
	var shown: bool = on.planar and not world.interiors.inside and cam and cam.global_position.y > world.WATER_LEVEL + 0.02 and _water_in_view(cam)
	mirror.render_target_update_mode = SubViewport.UPDATE_ALWAYS if shown else SubViewport.UPDATE_DISABLED
	mirror_mat.set_shader_parameter("strength", (0.6 if winter else 1.0) if shown else 0.0)
	if not shown:
		return
	mirror_mat.set_shader_parameter("drift", _drift)
	mirror_mat.set_shader_parameter("ripple", 0.004 if winter else 0.03)
	var size := Vector2i(get_viewport().get_visible_rect().size * MIRROR_SCALE).maxi(2)
	if mirror.size != size:
		mirror.size = size
	var b := cam.global_basis.orthonormalized()
	var m := Vector3(1, -1, 1)
	var at := cam.global_position
	mirror_cam.global_transform = Transform3D(Basis(b.x * m, -b.y * m, b.z * m), Vector3(at.x, 2.0 * world.WATER_LEVEL - at.y, at.z))
	mirror_cam.projection = cam.projection
	mirror_cam.fov = cam.fov
	mirror_cam.size = cam.size
	mirror_cam.near = cam.near
	mirror_cam.far = cam.far
	# The scene's light and fog, without the post effects (the main view applies them to the result).
	var env: Environment = world.seasons.env
	if not mirror_cam.environment:
		mirror_cam.environment = env.duplicate()  # shallow: same sky
		mirror_cam.environment.glow_enabled = false
		mirror_cam.environment.ssao_enabled = false
		mirror_cam.environment.volumetric_fog_enabled = false
		mirror_cam.environment.adjustment_enabled = false
		mirror_cam.environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	for p in [&"fog_enabled", &"fog_light_color", &"fog_depth_begin", &"fog_depth_end", &"ambient_light_color", &"ambient_light_energy"]:
		mirror_cam.environment.set(p, env.get(p))


## Whether `cam` may see water: the second render is skipped otherwise. A zone's water lies mostly under
## its ground, and hills hide the rest, so rays look for it all around the camera, a few per frame; what
## they found is then only checked against the view's sides. When in doubt, true: a needless render costs
## time, missing reflections show.
func _water_in_view(cam: Camera3D) -> bool:
	var env: Environment = world.seasons.env
	var reach := minf(env.fog_depth_end, cam.far) if env.fog_enabled else cam.far  # the fog hides all past its end
	if reach != _reach:
		_reach = reach
		_steps = _split(reach, 1.0)
		_fine_steps = _split(reach, RAY_FINE)
		_rays_known = 0
	var eye := cam.global_position + Vector3.UP * RAY_LIFT
	if cam.projection == Camera3D.PROJECTION_ORTHOGONAL:  # iso: from right above the middle of the picture, nothing hides
		var back := cam.global_basis.z
		eye -= back * (eye.y - world.WATER_LEVEL) / maxf(back.y, 0.1)
		eye.y = 1e5
	var moved := eye.distance_to(_eye)
	if moved > RAY_JUMP:
		_rays_known = 0
		moved = 0.0
	_eye = eye
	var budget := maxi(RAY_BUDGET, int(moved * RAY_PER_M))
	while budget > 0:
		budget -= _cast(_ray, eye)
		_ray = (_ray + 49) % RAYS  # spread around, so the first rays already find any wide water
		_rays_known += 1
	if _rays_known < RAYS:
		return true
	var planes := cam.get_frustum()  # facing outwards
	for at: PackedVector3Array in _seen.values():
		var out := false
		for p in planes:  # out of view: its four corners all past one side of the view, and the waves' crests too
			if p.distance_to(at[0]) > 1.0 and p.distance_to(at[1]) > 1.0 and p.distance_to(at[2]) > 1.0 and p.distance_to(at[3]) > 1.0:
				out = true
				break
		if not out:
			return true
	return false


static func _split(reach: float, scale: float) -> Array[Vector3]:
	var steps: Array[Vector3] = []
	var near := 0.0
	while near < reach:
		var far := minf(near + maxf(RAY_STEP, near * RAY_GROWTH) * scale, reach)
		steps.append(Vector3(near, far, Water.crest(near)))
		near = far
	return steps


## Looks for water from `eye` along ray `i`: it shows where the slope down to it is above the slopes to
## all the ground before. Returns the number of steps taken.
func _cast(i: int, eye: Vector3, steps := _steps) -> int:
	var dir := Vector2.from_angle(TAU * i / RAYS)
	var size: float = world.ZONE_SIZE
	var square: float = world.COARSE_RES
	var side: int = world.LOW_SIDE
	var from := Vector2(eye.x, eye.z) + Vector2.ONE * size / 2.0
	var h: float = eye.y - world.WATER_LEVEL
	var last := (steps[0].z - h) / _reach  # no water can show above this slope
	var slope := -INF  # the steepest up to here
	var cell := Vector2i.MAX
	var lows: PackedFloat32Array
	var wet := false
	var first := INF
	var end := 0.0
	var n := 0
	var share := 0.25 if i % 2 else 0.75  # of a step: every other ray looks between its neighbours' points
	for s in steps:
		n += 1
		var p := from + dir * lerpf(s.x, s.y, share)
		var c := Vector2i((p / size).floor())
		if c != cell:
			cell = c
			var zone = world.zones.get(c)
			lows = zone.get_meta(&"lows") if zone else PackedFloat32Array()
			wet = zone and zone.has_meta(&"wet")
		if lows.is_empty():
			continue
		var low: float = lows[int((p.y - c.y * size) / square) * side + int((p.x - c.x * size) / square)] - world.WATER_LEVEL
		if wet and low < s.z and (s.z - h) / s.y >= slope:
			first = minf(first, s.x)
			end = s.y
		slope = maxf(slope, (low - h) / (maxf(s.x, 1.0) if low < h else s.y))
		if slope > last:
			break
	if end > 0.0 and first > RAY_FAR * _reach and is_same(steps, _steps):
		return n + _cast(i, eye, _fine_steps)
	if end > 0.0:
		var o := Vector3(eye.x, world.WATER_LEVEL, eye.z)
		var a := dir.rotated(-PI / RAYS)
		var b := dir.rotated(PI / RAYS)
		_seen[i] = PackedVector3Array([o + Vector3(a.x, 0, a.y) * first, o + Vector3(b.x, 0, b.y) * first,
			o + Vector3(a.x, 0, a.y) * end, o + Vector3(b.x, 0, b.y) * end])
	else:
		_seen.erase(i)
	return n
