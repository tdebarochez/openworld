extends Node
## Seasons, switched with keys 1-4 (physical keys, so it works on AZERTY too).
## Everything is recoloured in place, nothing is rebuilt: terrain shader uniforms, the shared
## leaf/water materials, per-tree instance colours of loaded zones, and sun/sky/fog.
## Zones attached later pick up the current season through leaf_color().

const Photo := preload("res://photo.gd")
enum Season { SUMMER, AUTUMN, WINTER, SPRING }
const NAMES := ["Été", "Automne", "Hiver", "Printemps"]

const SEASON_KEYS := ["summer", "autumn", "winter", "spring"]  # as in assets/flowers/flowers.json and palette.json
# Every colour of the game, by name (assets/palette.json, also read by tools/make_*.py).
static var palette: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/palette.json"))
# Ground colours (sRGB) per season: sand, rock, peak, grass, road. Summer = world._ground_color and
# world.road_color, as on the map.
var GROUND := SEASON_KEYS.map(func(s): return colours(palette.ground[s]))
var MEADOW := SEASON_KEYS.map(func(s): return colours(palette.meadow[s]))  # grass in dips, in light patches
var AUTUMN_LEAVES := colours(palette.autumn_leaves)
var DRY_LEAVES := colour(palette.dry_leaves)  # the odd oak keeps its dead leaves in winter
var FRESH_LEAVES := colour(palette.fresh_leaves)
var BLOSSOM := colours(palette.blossom)
# Sun colour/energy, haze (sky horizon + fog colour) target and mix, fog start relative to summer,
# shadow opacity relative to summer (winter's overcast light: softer shadows, incl. the snowflakes').
var LIGHT := SEASON_KEYS.map(func(s): return palette.light[s].merged(
	{"sun": colour(palette.light[s].sun), "haze": colour(palette.light[s].haze)}, true))
var PETALS := colours(palette.petals)  # pink reads on the sky
var ICE := colour(palette.ice)


## A palette colour by name, or a hex value.
static func colour(key: String) -> Color:
	return Color.html(palette.colours.get(key, key))


static func colours(keys: Array) -> Array:
	return keys.map(colour)

# What the ground is made of is worked out per pixel (materials()), by the rules of world._ground_color:
# height and slope, both continuous, so the edges are smooth curves instead of following the 1 m grid.
# Roads come from the mesh: COLOR.a = distance to their edge (world._build_zone).
# UV = world._build_zone's baked shading: x = meadow patch
# (-1 deep green dip .. 1 light yellow-green patch, on the grass only; ±6 % value elsewhere),
# y = light multiplier (hollows, crests, forest floor, contact shade under trees, bushes, rocks, houses).
# Painted relief for eye level, computed here so zones don't cost more to build:
# - slopes facing the sun (sun_dir, set by daynight.gd) warmer and lighter, slopes away cooler and
#   darker, strongly amplified so the gentle plains show their swells (and the same in both renderers:
#   Compatibility's light is mostly ambient);
# - small world-space grass patches (~16 m and ~5 m) towards the meadow pair: a texture gradient that
#   makes a flat field read as ground receding. Each scale fades once a pixel covers it (fwidth), so
#   grazing angles don't shimmer; the baked ~30-120 m patches carry on beyond.
const TERRAIN_SHADER := """
shader_type spatial;
uniform vec3 to[5];   // this season's colours (sRGB): sand, rock, peak, grass, road
// world.gd's limits, set in setup(): heights of the water, of the top of the beaches and of the snow,
// slope (normal's y) of the cliffs, m of distance to the road over COLOR.a's range.
uniform float water_level = 0.0;
uniform float beach_top = 1.5;
uniform float snow_line = 44.0;
uniform float cliff = 0.8;
uniform float road_range = 6.0;
const float EDGE = 0.45;  // m either side of an edge over which the two materials blend
uniform vec3 meadow[2];  // this season's grass in dips and in light patches (sRGB)
uniform vec3 sun_dir = vec3(0.4, 0.8, 0.4);  // towards the sun (or moon)
const float SLOPE_GAIN = 8.0;  // horizontal normal × this = full warm/cool shift (plains slope ≤ ~0.15)
const vec3 SUNNY = vec3(1.12, 1.06, 0.9);
const vec3 SHADY = vec3(0.76, 0.84, 1.0);
const float PATCHES = 0.6;  // how far the small patches go towards the meadow pair
// gfx.gd's options: grass patches and fine grain, bumps, roughness (tiling noise textures).
uniform bool noise_on = true;
uniform bool normal_on = false;
uniform bool roughness_on = false;
uniform sampler2D bumps : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D stains : filter_linear_mipmap_anisotropic, repeat_enable;
// gfx.gd's "photo" option (photo.gd): layers grass, sand, rock, snow; x, y of the normal and roughness.
uniform bool photo_on = false;
uniform bool winter = false;
uniform sampler2DArray photos : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray photo_bumps : filter_linear_mipmap_anisotropic, repeat_enable;
varying vec3 at;  // world
varying vec3 wn;  // world normal
varying vec3 tint;  // light on the ground, times any colour (sRGB)
varying vec3 col;  // the grass, lit
varying vec3 lo;  // the meadow pair, lit like col
varying vec3 hi;
varying vec2 wxz;
vec3 linear(vec3 c) {  // same conversion as StandardMaterial3D's vertex_color_is_srgb
	return OUTPUT_IS_SRGB ? c : mix(pow((c + vec3(0.055)) * (1.0 / 1.055), vec3(2.4)), c * (1.0 / 12.92), lessThan(c, vec3(0.04045)));
}
float hash(vec2 p) {  // integer hash (Dave Hoskins'): 0..1, exact at any world coordinate
	uvec2 q = uvec2(ivec2(p)) * uvec2(1597334673u, 3812015801u);
	return float((q.x ^ q.y) * 1597334673u) * (1.0 / 4294967295.0);
}
float value_noise(vec2 p) {  // -1..1
	vec2 i = floor(p);
	vec2 f = p - i;
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y) * 2.0 - 1.0;
}
float octave(vec2 p) {  // faded out as one pixel spans a noise cell
	return value_noise(p) * clamp(1.5 - 1.5 * length(fwidth(p)), 0.0, 1.0);
}
void vertex() {
	vec2 s = sun_dir.xz;
	float facing = clamp(dot(NORMAL.xz, s) * inversesqrt(dot(s, s) + 1e-4) * SLOPE_GAIN, -1.0, 1.0);
	tint = UV.y * mix(vec3(1.0), facing > 0.0 ? SUNNY : SHADY, abs(facing));
	col = linear(mix(to[3], meadow[UV.x > 0.0 ? 1 : 0], abs(UV.x)) * tint);
	lo = linear(meadow[0] * tint);
	hi = linear(meadow[1] * tint);
	at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wxz = at.xz;
	wn = NORMAL;
}
float past(float d, float w) {  // 0..1 as `d` goes from -w to w
	return smoothstep(-w, w, d);
}
// Shares of sand, rock, peak and road; the rest is grass. `road`: m past the road's edge.
vec4 materials(float road) {
	vec3 n = normalize(wn);
	float per_m = n.y / max(length(n.xz), 0.08);  // m along the ground for one of height (bounded: flats)
	float px = length(fwidth(wxz));  // far away, blend over a pixel at least
	float wobble = 0.0;  // m: edges wander a little, rather than following the contour lines
	if (noise_on) wobble = 0.5 * octave(wxz * 0.45 + 11.0) + 0.25 * octave(wxz * 1.7 + 5.0);
	float sand = past((beach_top - at.y) * per_m + wobble, EDGE + px);
	float rock = past(cliff - n.y + 0.04 * wobble, 0.03 + fwidth(n.y));
	float peak = past((at.y - snow_line) * per_m + 2.0 * wobble, 1.5 * EDGE + px);
	float way = past(0.6 * wobble - road, EDGE + px) * smoothstep(0.0, 0.2, at.y - water_level);
	rock *= 1.0 - sand;
	peak *= (1.0 - sand) * (1.0 - rock);
	return vec4(vec3(sand, rock, peak) * (1.0 - way), way);
}
// Adds `share` of a layer seen along one axis: its colour, its bumps (`right`, `up`: the picture's axes
// in the world) and its roughness. Explicit gradients: the calls are behind conditions.
void lay(float layer, vec2 uv, vec2 dx, vec2 dy, float share, vec3 right, vec3 up, inout vec3 c, inout vec3 bump, inout float rough) {
	vec3 b = textureGrad(photo_bumps, vec3(uv, layer), dx, dy).xyz;
	c += textureGrad(photos, vec3(uv, layer), dx, dy).rgb * share;
	bump += (right * (b.x * 2.0 - 1.0) + up * (b.y * 2.0 - 1.0)) * share;
	rough += b.z * share;
}
void ground_photo(vec4 layers, inout vec3 albedo, inout vec3 normal, inout float rough, mat4 view) {
	vec3 c = vec3(0.0);
	vec3 bump = vec3(0.0);
	float r = 0.0;
	vec3 dx = dFdx(at);
	vec3 dy = dFdy(at);
	const vec3 X = vec3(1.0, 0.0, 0.0);
	const vec3 Y = vec3(0.0, 1.0, 0.0);
	const vec3 Z = vec3(0.0, 0.0, 1.0);
	for (int i = 0; i < 4; i++) {
		if (layers[i] < 0.01) continue;
		if (i == 2) {  // rock: cliffs too, so seen along the three axes
			const float K = 1.0 / 6.0;
			vec3 w = pow(abs(wn), vec3(4.0));
			w *= layers[i] / (w.x + w.y + w.z);
			vec3 p = at * vec3(K, -K, K);
			vec3 px = dx * vec3(K, -K, K);
			vec3 py = dy * vec3(K, -K, K);
			if (w.y > 0.01) lay(2.0, p.xz, px.xz, py.xz, w.y, X, -Z, c, bump, r);
			if (w.x > 0.01) lay(2.0, p.zy, px.zy, py.zy, w.x, Z, Y, c, bump, r);
			if (w.z > 0.01) lay(2.0, p.xy, px.xy, py.xy, w.z, X, Y, c, bump, r);
		} else {  // two sizes that never line up, so the repeats don't show
			const float K = 1.0 / 2.5;
			const float L = 1.0 / 9.7;
			lay(float(i), wxz * K, dx.xz * K, dy.xz * K, layers[i] * 0.65, X, -Z, c, bump, r);
			lay(float(i), wxz.yx * L, dx.zx * L, dy.zx * L, layers[i] * 0.35, Z, -X, c, bump, r);
		}
	}
	albedo *= c * (OUTPUT_IS_SRGB ? 1.517 : 2.5);  // 1 / photo.gd's MEAN
	normal = normalize(normal + (view * vec4(bump, 0.0)).xyz);
	rough = r;
}
void fragment() {
	vec4 m = materials((0.5 - COLOR.a) * road_range);
	float rock = m.y;
	float grass = clamp(1.0 - m.x - m.y - m.z - m.w, 0.0, 1.0);
	vec3 base = col;
	if (grass < 0.999) {
		vec3 bare = (to[0] * m.x + to[1] * m.y + to[2] * m.z + to[4] * m.w) / max(1.0 - grass, 1e-3);
		base = mix(linear(bare * (1.0 + 0.06 * UV.x) * tint), col, grass);
	}
	ALBEDO = base;
	if (noise_on) {
		float n = 0.55 * octave(wxz * (1.0 / 10.0)) + 0.45 * octave(wxz * (1.0 / 3.0) + 37.0);
		n = smoothstep(-0.45, 0.45, n) * 2.0 - 1.0;  // soft-edged dabs rather than a mushy gradient
		ALBEDO = mix(base, n > 0.0 ? hi : lo, abs(n) * PATCHES * grass) * (1.0 + 0.05 * n * grass);
		if (!photo_on) ALBEDO *= 1.0 + 0.1 * octave(wxz * 2.0) + 0.12 * octave(wxz * 9.0);  // clods, then blades and grit
	}
	if (photo_on) {
		vec3 c = ALBEDO;
		vec3 n = NORMAL;
		float r = 1.0;
		vec4 layers = winter ? vec4(0.0, m.w, m.y, grass + m.x + m.z) : vec4(grass, m.x + m.w, m.y, m.z);
		ground_photo(layers, c, n, r, VIEW_MATRIX);
		ALBEDO = c;
		NORMAL = n;
		ROUGHNESS = 0.75 + 0.25 * r;  // the blades' own gloss, over a whole field, reads as wet
	} else if (normal_on) {  // two scales that never line up, so the tiling doesn't show
		vec2 b = texture(bumps, wxz * (1.0 / 2.5)).xy + texture(bumps, wxz.yx * (1.0 / 11.0)).xy - 1.0;
		NORMAL = normalize(NORMAL + (VIEW_MATRIX * vec4(b.x, 0.0, b.y, 0.0)).xyz * (0.6 + 0.7 * rock));
	}
	if (roughness_on && !photo_on) {
		ROUGHNESS = mix(0.95, 0.75, rock) - 0.9 * (1.0 - texture(stains, wxz * (1.0 / 4.0)).r);
	}
}
"""
# Winter conifers (and roofs): needles darkened by the instance colour and baked shading, white on
# upward-facing faces.
const SNOWY_LEAVES_SHADER := """
shader_type spatial;
render_mode cull_disabled;
uniform vec3 leaf : source_color;
uniform vec3 snow : source_color;
varying float up;
""" + Photo.CODE + """
void vertex() {
	photo_p = VERTEX;
	photo_n = NORMAL;
	up = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz).y;
	if (!OUTPUT_IS_SRGB) {  // baked shading × instance colour, sRGB like StandardMaterial3D's
		COLOR.rgb = mix(pow((COLOR.rgb + vec3(0.055)) * (1.0 / 1.055), vec3(2.4)), COLOR.rgb * (1.0 / 12.92), lessThan(COLOR.rgb, vec3(0.04045)));
	}
}
void fragment() {
	ALBEDO = mix(leaf * COLOR.rgb * photo(photo_p, photo_n), snow, smoothstep(0.3, 0.7, up));
	ROUGHNESS = 0.9;
}
"""
# The merged distant trees of a zone (world._merge_trees: what COLOR, UV and UV2 hold). `tints` has a texel
# per tree: its leaves' colour, and in alpha 0 = bare, 0.5 = snow on the upward faces, 1 = plain.
const FOREST_SHADER := """
shader_type spatial;
render_mode cull_disabled;
uniform sampler2D tints : filter_nearest;
uniform vec3 snow : source_color;
uniform vec2 close_at;  // trees within close_dist of it are left out: drawn as models
uniform float close_dist = -1.0;
uniform vec3 backlight = vec3(0.0);  // gfx.gd: light coming through the leaves
varying float leafy;
varying float snowy;
void vertex() {
	int rank = int(UV2.x + 0.5);
	vec4 tint = texelFetch(tints, ivec2(rank % TINTS_SIDE, rank / TINTS_SIDE), 0);
	bool leaf = COLOR.a > 0.5;
	leafy = leaf ? 1.0 : 0.0;
	snowy = leaf && tint.a < 0.75 ? 1.0 : 0.0;
	if (distance(UV, close_at) <= close_dist || (leaf && tint.a < 0.25)) {
		VERTEX = vec3(UV.x, UV2.y, UV.y);  // no area: nothing drawn, no shadow
	}
	if (leaf) COLOR.rgb *= tint.rgb;
	if (!OUTPUT_IS_SRGB) {
		COLOR.rgb = mix(pow((COLOR.rgb + vec3(0.055)) * (1.0 / 1.055), vec3(2.4)), COLOR.rgb * (1.0 / 12.92), lessThan(COLOR.rgb, vec3(0.04045)));
	}
}
void fragment() {
	vec3 n = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)));  // flat faces, as on the trees close by
	NORMAL = dot(n, VIEW) < 0.0 ? -n : n;
	float up = (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).y;
	ALBEDO = mix(COLOR.rgb, snow, snowy * 0.8 * smoothstep(-0.2, 0.6, up));  // steeper than the boughs they stand for: white sooner
	BACKLIGHT = backlight * leafy * (1.0 - snowy);
	ROUGHNESS = 0.9;
}
"""
const TINTS_SIDE := 64  # texels per row

var world  # world.gd, set before any zone is attached
var season := Season.SUMMER
var terrain_mat := ShaderMaterial.new()
var leaf_mats: Array[StandardMaterial3D] = []  # per tree model then bush model, the tintable leaves material
var leaf_albedo: Array[Color] = []  # its summer colour
var snowy_mats: Array[ShaderMaterial] = []  # same indices, winter leaves (used for conifers and holly)
var roof_mats: Array[Material] = []  # per _roofed() mesh, the roof (surface 1, tools/make_houses.py, make_cabins.py, make_landmarks.py)
var snowy_roofs: Array[ShaderMaterial] = []  # same snowy shader: white on the slopes, roof colour below
var env: Environment
var sky  # world.SkyMaterial: ProceduralSkyMaterial's colour properties, set dynamically
var sun: DirectionalLight3D
var base := {}  # summer light values
var forest_shader := Shader.new()  # FOREST_SHADER
var forest_backlight := Color.BLACK
var flower_mats := []  # per flower kind: its original material per surface
var hidden_mat := StandardMaterial3D.new()  # alpha-scissored away, shadows included
var light := {}  # this season's noon light (keys of base); daynight.gd applies it for the hour
var snow: CPUParticles3D  # made in setup(), carried by the player; weather.gd turns it on
var leaves: CPUParticles3D  # autumn: dead leaves drifting down
var petals: CPUParticles3D  # spring: blossom petals floating


func _init() -> void:
	terrain_mat.shader = Shader.new()
	terrain_mat.shader.code = TERRAIN_SHADER
	forest_shader.code = FOREST_SHADER.replace("TINTS_SIDE", str(TINTS_SIDE))
	_set_ground()


## After world._ready made the environment, sun and player.
func setup() -> void:
	for p in [["water_level", world.WATER_LEVEL], ["beach_top", world.WATER_LEVEL + world.BEACH], ["snow_line", world.SNOW_LINE],
			["cliff", world.CLIFF], ["road_range", 2.0 * world.ROAD_FADE]]:
		terrain_mat.set_shader_parameter(p[0], p[1])
	env = (world.find_children("", "WorldEnvironment", false, false)[0] as WorldEnvironment).environment
	sky = env.sky.sky_material
	sun = world.find_children("", "DirectionalLight3D", false, false)[0]
	base = {"sun": sun.light_color, "energy": sun.light_energy, "top": sky.sky_top_color,
		"haze": sky.sky_horizon_color, "fog": env.fog_depth_begin, "ambient": env.ambient_light_color,
		"water": world.water_mat.albedo_color, "water_rough": world.water_mat.roughness,
		"shadow": sun.shadow_opacity, "ambient_energy": env.ambient_light_energy}
	light = base
	var shader := Shader.new()
	shader.code = SNOWY_LEAVES_SHADER
	for mesh: Mesh in world.species + world.bush_meshes:  # bushes follow their trees' seasons
		var mat := mesh.surface_get_material(1) as StandardMaterial3D
		leaf_mats.append(mat)
		leaf_albedo.append(mat.albedo_color)
		var snowy := ShaderMaterial.new()
		snowy.shader = shader
		snowy.set_shader_parameter("leaf", mat.albedo_color)
		snowy.set_shader_parameter("snow", colour("snow"))
		snowy_mats.append(snowy)
	for m: Mesh in _roofed():
		var roof := m.surface_get_material(1) as StandardMaterial3D
		roof_mats.append(roof)
		var snowy := ShaderMaterial.new()
		snowy.shader = shader
		snowy.set_shader_parameter("leaf", roof.albedo_color)
		snowy.set_shader_parameter("snow", colour("snow"))
		snowy_roofs.append(snowy)
	hidden_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	hidden_mat.albedo_color = Color(1, 1, 1, 0)
	for f in world.flowers:
		var mats := []
		for i in f.mesh.get_surface_count():
			mats.append(f.mesh.surface_get_material(i))
		flower_mats.append(mats)
	_setup_snow()
	leaves = _drifting(AUTUMN_LEAVES, Vector2(0.24, 0.15), 320, 9.0, Vector3(0.5, -0.7, 0.25))
	petals = _drifting(PETALS, Vector2(0.11, 0.09), 400, 10.0, Vector3(0.35, -0.3, 0.15))
	for p in [snow, leaves, petals]:
		world.player.add_child(p)


func _unhandled_input(e: InputEvent) -> void:
	for s in Season.size():
		if e.is_action_pressed(StringName("season_%d" % (s + 1))):
			set_season(s as Season)


func set_season(s: Season) -> void:
	season = s
	_set_ground()
	var winter := s == Season.WINTER
	world.water_mat.albedo_color = ICE if winter else base.water
	world.water_mat.roughness = 0.4 if winter else base.water_rough
	var roofed := _roofed()
	for k in roofed.size():  # snow on the roofs (shared meshes: every zone at once)
		roofed[k].surface_set_material(1, snowy_roofs[k] if winter else roof_mats[k])
	var meshes: Array = world.species + world.bush_meshes  # same order as leaf_mats
	for model in meshes.size():
		if leaf_kind(meshes[model]) == world.TreeKind.CONIFER:
			var mat: Material = snowy_mats[model] if winter else leaf_mats[model]
			meshes[model].surface_set_material(1, mat)
			if model < world.species.size():
				for level: Array in world.tree_levels:
					level[model].surface_set_material(1, mat)
		else:  # deciduous: instance colour carries the whole colour (and alpha = leafless in winter)
			leaf_mats[model].transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR if winter \
				else BaseMaterial3D.TRANSPARENCY_DISABLED
	tint_leaves()
	for zone: Node3D in world.zones.values():
		for mmi in zone.get_children():
			for key in ["trees", "bushes"]:
				if mmi.has_meta(key):
					_recolour(mmi.multimesh, mmi.get_meta(key), zone.position)
			if mmi.has_meta("forest"):
				tint_forest(mmi, zone.position)
	var l: Dictionary = LIGHT[s]
	light = {"sun": base.sun * l.sun, "energy": base.energy * l.energy, "haze": base.haze.lerp(l.haze, l.mix),
		"top": base.top.lerp(l.haze, l.mix * 0.5), "fog": base.fog * l.fog,
		"ambient": base.ambient.lerp(l.haze, l.mix) * l.sun, "shadow": base.shadow * l.shadow}  # ambient: only used by the Compatibility renderer
	world.daynight.apply()  # final sun/sky/fog = this season's light × time of day × weather
	_set_flowers()
	for pair in [[leaves, Season.AUTUMN], [petals, Season.SPRING]]:  # snow: weather.gd (winter precipitation)
		pair[0].emitting = s == pair[1]
		pair[0].visible = s == pair[1]
	world._update_hud()


## The leaves materials' own colour: white out of summer for deciduous models (see set_season), brighter
## under gfx.gd's photo textures.
func tint_leaves() -> void:
	var meshes: Array = world.species + world.bush_meshes
	for k in leaf_mats.size():
		var kept: bool = season == Season.SUMMER or leaf_kind(meshes[k]) == world.TreeKind.CONIFER
		var c := leaf_albedo[k] if kept else Color.WHITE
		leaf_mats[k].albedo_color = Photo.gain(c) if world.gfx.on.get("photo") else c


## Meshes whose surface 1 is a roof that snows: houses, then cabins (not their piers), then landmarks.
func _roofed() -> Array:
	return world.house_meshes + world.cabin_meshes.slice(0, world.CABIN_KINDS) + world.roofed_landmarks


## Instance colour for a tree's leaves (sRGB, multiplied by its leaves material and baked shading).
## Deterministic from position.
func leaf_color(kind: int, p: Vector3) -> Color:
	var tint: Color = world.leaf_tint(p)
	if season == Season.SUMMER:
		return tint
	if kind == world.TreeKind.CONIFER:
		return tint.darkened(0.3) if season == Season.WINTER else tint
	var pick := hash(Vector2i(roundi(p.x * 10.0), roundi(p.z * 10.0))) >> 16  # bits leaf_tint doesn't use
	var c: Color
	match season:
		Season.AUTUMN:
			c = AUTUMN_LEAVES[pick % AUTUMN_LEAVES.size()]
		Season.WINTER:
			if kind != world.TreeKind.OAK or pick % 5 != 0:
				return Color(1, 1, 1, 0)  # bare: alpha-scissored away
			c = DRY_LEAVES
		Season.SPRING:
			c = BLOSSOM[pick % 2] if pick % 4 == 0 else FRESH_LEAVES
	return Color(c.r * tint.g, c.g * tint.g, c.b * tint.g)  # tint.g = per-tree brightness


## One per zone: each has its own trees' colours.
func forest_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = forest_shader
	mat.set_shader_parameter("snow", colour("snow"))
	mat.set_shader_parameter("backlight", forest_backlight)
	return mat


func set_forest_backlight(c: Color) -> void:
	forest_backlight = c
	for zone: Node3D in world.zones.values():
		for node in zone.get_children():
			if node.has_meta("forest"):
				node.mesh.surface_get_material(0).set_shader_parameter("backlight", c)


## Gives a zone's merged trees (world._merge_trees) this season's colours, those of the same trees close by.
func tint_forest(forest: MeshInstance3D, origin: Vector3) -> void:
	var texels := PackedByteArray()
	var trees: Array = forest.get_meta("forest")
	for model in trees.size():
		var kind: int = model / world.TREE_VARIANTS
		var conifer: bool = kind == world.TreeKind.CONIFER
		var own := summer_leaves(model) if season == Season.SUMMER or conifer else Color.WHITE
		for t: Transform3D in trees[model]:
			var c := leaf_color(kind, origin + t.origin) * own
			texels.append_array([roundi(minf(c.r, 1.0) * 255.0), roundi(minf(c.g, 1.0) * 255.0), roundi(minf(c.b, 1.0) * 255.0),
				128 if conifer and season == Season.WINTER else roundi(c.a * 255.0)])
	var rows := ceili(texels.size() / 4.0 / TINTS_SIDE)
	texels.resize(rows * TINTS_SIDE * 4)
	(forest.mesh.surface_get_material(0) as ShaderMaterial).set_shader_parameter("tints",
		ImageTexture.create_from_image(Image.create_from_data(TINTS_SIDE, rows, false, Image.FORMAT_RGBA8, texels)))


## The leaves' own colour in summer. Zones are attached before setup() lists them in leaf_albedo.
func summer_leaves(model: int) -> Color:
	return leaf_albedo[model] if leaf_albedo else (world.species[model].surface_get_material(1) as StandardMaterial3D).albedo_color


## TreeKind whose seasons a tree or bush model follows (world.BUSH_LEAVES for bushes).
func leaf_kind(mesh: Mesh) -> int:
	var m: int = world.tree_model(mesh)
	return m / world.TREE_VARIANTS if m >= 0 else world.BUSH_LEAVES[world.bush_meshes.find(mesh) / world.BUSH_VARIANTS]


## Rewrites a tree MultiMesh in one buffer upload (3x4 row-major transform + colour per instance),
## from the zone's placements rather than reading the GPU buffer back.
func _recolour(mm: MultiMesh, trees: Array, origin: Vector3) -> void:
	var kind := leaf_kind(mm.mesh)
	var buf := PackedFloat32Array()
	for t: Transform3D in trees:
		var b := t.basis
		var c := leaf_color(kind, origin + t.origin)
		buf.append_array(PackedFloat32Array([b.x.x, b.y.x, b.z.x, t.origin.x, b.x.y, b.y.y, b.z.y, t.origin.y,
			b.x.z, b.y.z, b.z.z, t.origin.z, c.r, c.g, c.b, c.a]))
	mm.buffer = buf


## In bloom: whole plant. Out of season: foliage only (surface 0). Winter: under the snow, unless
## it blooms in winter. Swaps materials on the shared meshes, so every zone follows at once.
func _set_flowers() -> void:
	for k in world.flowers.size():
		var f: Dictionary = world.flowers[k]
		var blooming: bool = SEASON_KEYS[season] in f.bloom
		var buried := season == Season.WINTER and not blooming
		for i in f.mesh.get_surface_count():
			var show: bool = blooming or (i == 0 and not buried)
			f.mesh.surface_set_material(i, flower_mats[k][i] if show else hidden_mat)


func is_blooming(kind: int) -> bool:
	return SEASON_KEYS[season] in world.flowers[kind].bloom


func _set_ground() -> void:
	terrain_mat.set_shader_parameter("winter", season == Season.WINTER)
	for p in [["to", GROUND], ["meadow", MEADOW]]:
		var v := PackedVector3Array()
		for c: Color in p[1][season]:
			v.append(Vector3(c.r, c.g, c.b))
		terrain_mat.set_shader_parameter(p[0], v)


## Snowfall around the player (CPU particles: the web build has no GPU particles).
func _setup_snow() -> void:
	snow = CPUParticles3D.new()
	snow.amount = 2000
	snow.lifetime = 8.0
	snow.preprocess = 4.0  # sky already half full on the switch; a full 8 s costs ~60 ms
	snow.local_coords = false  # flakes stay put in the world while the player moves
	snow.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	snow.emission_box_extents = Vector3(30, 1, 30)
	snow.position.y = 14.0
	snow.direction = Vector3.DOWN
	snow.spread = 20.0
	snow.gravity = Vector3(0, -0.3, 0)
	snow.initial_velocity_min = 1.2
	snow.initial_velocity_max = 2.2
	var flake := SphereMesh.new()  # tiny low-poly ball: round up close, no billboard needed
	flake.radius = 0.05
	flake.height = 0.1
	flake.radial_segments = 6
	flake.rings = 3
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = colour("snow")
	flake.material = mat
	snow.mesh = flake
	snow.emitting = false
	snow.visible = false


## Small flat quads (leaves, petals) drifting down and twirling around the player, each with a
## random colour from `colours`. Wind = the sideways part of `gravity`. No shadows (just specks).
func _drifting(colours: Array, size: Vector2, amount: int, lifetime: float, gravity: Vector3) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.amount = amount
	p.lifetime = lifetime
	p.preprocess = lifetime * 0.5  # already drifting when the season switches
	p.local_coords = false
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	p.emission_box_extents = Vector3(14, 2.5, 14)  # close to the camera, where specks read as leaves
	p.position.y = 6.0
	p.direction = Vector3.DOWN
	p.spread = 60.0
	p.gravity = gravity
	p.initial_velocity_min = 0.2
	p.initial_velocity_max = 0.8
	p.particle_flag_rotate_y = true  # spin around the vertical…
	p.angle_min = 0.0
	p.angle_max = 360.0
	p.angular_velocity_min = -220.0
	p.angular_velocity_max = 220.0
	p.scale_amount_min = 0.7
	p.scale_amount_max = 1.4
	var ramp := Gradient.new()  # colour_initial_ramp picks a random point per particle
	ramp.interpolation_mode = Gradient.GRADIENT_INTERPOLATE_CONSTANT
	ramp.offsets = PackedFloat32Array(range(colours.size()).map(func(i): return float(i) / colours.size()))
	ramp.colors = PackedColorArray(colours)
	p.color_initial_ramp = ramp
	var quad := QuadMesh.new()
	quad.size = size
	quad.center_offset = Vector3(size.x * 0.4, 0, 0)  # off-centre, so the spin reads as a flutter
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	quad.material = mat
	# …and tilt the quad so it shows its face, then its edge, as it spins.
	var mesh := ArrayMesh.new()
	var arrays := quad.get_mesh_arrays()
	var tilt := Basis(Vector3.RIGHT, deg_to_rad(55.0))
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	for i in verts.size():
		verts[i] = tilt * verts[i]
		normals[i] = tilt * normals[i]
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, mat)
	p.mesh = mesh
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.emitting = false
	p.visible = false
	return p
