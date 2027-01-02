extends ShaderMaterial
## The lakes' surface: Gerstner waves (points circle, so crests sharpen and troughs widen) around the
## wind's direction, and foam where they fold the surface over itself: there the Jacobian of the
## horizontal displacement, 1 on flat water, falls towards 0. Everything is computed from the resting
## position in world space, so zones join. They die down in the shallows, or their troughs and crests would
## cut the shore into teeth: world.gd's near mesh tells how high the bottom is (CUSTOM0). gfx.gd sets the wind's strength and moves the waves; seasons.gd
## the colour, as on the StandardMaterial3D this replaces. WAVES is shared with gfx.gd's mirror pass,
## which has to follow the same surface.

const LENGTHS := [7.0, 5.4, 4.2, 3.3, 2.6, 2.0, 1.5, 1.1]  # m; the first SHAPED (WAVES) move the mesh
const SHARES := [0.2, 0.17, 0.15, 0.13, 0.11, 0.1, 0.08, 0.06]  # of the total steepness
const SPREAD := [0.1, -0.45, 0.6, -0.2, 0.9, -0.8, 0.35, -1.2]  # rad off the wind
const CALM := 0.5  # total steepness: 1 could fold every crest
const STORM := 0.95
const PARAMS := ["albedo_color", "roughness", "normal_enabled", "normal_scale", "normal_texture", "drift", "foam"]
const WAVES := """
uniform vec4 wave[8];  // x, z: direction × 2π / length; y: steepness (height × 2π / length); w: phase
uniform float rate[8];  // rad/s
varying vec2 rest;  // world xz of the point at rest
varying float near;  // 1 close to the camera, 0 where the waves are too small to see (and the far zones' mesh is flat), nor by the shore
varying float edge;  // 0 at the water's edge, 1 where it is no longer see-through
const int SHAPED = 4;

vec3 gerstner(vec2 p) {  // displacement
	vec3 o = vec3(0.0);
	for (int i = 0; i < SHAPED; i++) {
		float k = length(wave[i].xz);
		float f = dot(wave[i].xz, p) + wave[i].w;
		o += wave[i].y / k * vec3(wave[i].x / k * cos(f), sin(f), wave[i].z / k * cos(f));
	}
	return o;
}
// Unscaled normal of the surface, and its Jacobian `ago` seconds earlier (w).
vec4 surface(vec2 p, float ago, float detail) {
	vec3 n = vec3(0.0, 1.0, 0.0);
	vec3 j = vec3(1.0, 1.0, 0.0);
	for (int i = 0; i < 8; i++) {
		vec2 d = normalize(wave[i].xz);
		float f = dot(wave[i].xz, p) + wave[i].w + rate[i] * ago;
		float s = wave[i].y * (i < SHAPED ? near : near * detail);
		n -= s * vec3(d.x * cos(f), sin(f), d.y * cos(f));
		j -= s * sin(f) * vec3(d.x * d.x, d.y * d.y, d.x * d.y);
	}
	return vec4(n, j.x * j.y - j.z * j.z);
}
"""
const VERTEX_CODE := """
const float SHOAL = 1.5;  // m of water under which the waves die down…
const float LAP = 0.08;  // …to this share of their height at the shore
const float FILM = 0.15;  // m of water under which it clears
void vertex() {
	vec3 at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	rest = at.xz;
	near = 1.0 - smoothstep(70.0, 190.0, distance(at, CAMERA_POSITION_WORLD));  // < world.NEAR_DIST
	float depth = at.y - CUSTOM0.x;  // the far zones' mesh doesn't know it, but is past the waves
	edge = mix(1.0, smoothstep(0.0, FILM, depth), smoothstep(0.0, 0.2, near));
	near *= mix(LAP, 1.0, smoothstep(0.0, SHOAL, depth));
	VERTEX += gerstner(rest) * near;  // zones are only moved, not turned
}
"""
const FOAM_CODE := """
uniform sampler2D normal_texture : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec2 drift;  // of the ripples
uniform float foam = 1.0;
const vec2 FOLD = vec2(0.5, 0.78);  // Jacobian under which foam is full, and above which there is none
// Foam at a point: on the crests folding now, thinning out where they did a moment ago, in bubbly patches.
float foam_at(vec2 p, float jacobian, float detail) {
	float f = 1.0 - smoothstep(FOLD.x, FOLD.y, jacobian);
	f = max(f, 0.75 * (1.0 - smoothstep(FOLD.x, FOLD.y, surface(p, 0.3, detail).w)));
	f = max(f, 0.5 * (1.0 - smoothstep(FOLD.x, FOLD.y, surface(p, 0.6, detail).w)));
	float bubbles = texture(normal_texture, p * 0.35 + drift).x + 0.6 * texture(normal_texture, p.yx * 1.3).y - 0.8;
	return foam * near * f * smoothstep(-0.25, 0.25, bubbles + f - 0.5);
}
"""
const CODE := """
shader_type spatial;
uniform vec4 albedo_color : source_color;
uniform float roughness = 0.05;
uniform bool normal_enabled = false;
uniform float normal_scale = 0.35;
""" + WAVES + FOAM_CODE + VERTEX_CODE + """
void fragment() {
	float detail = 1.0 - smoothstep(25.0, 80.0, length(VERTEX));  // short waves shimmer far away
	vec4 s = surface(rest, 0.0, detail);
	vec3 n = normalize(s.xyz);
	if (normal_enabled) {
		vec2 b = texture(normal_texture, rest * 0.125 + drift).xy * 2.0 - 1.0;
		n = normalize(n + vec3(b.x, 0.0, -b.y) * normal_scale);
	}
	float white = foam_at(rest, s.w, detail);
	NORMAL = (VIEW_MATRIX * vec4(n, 0.0)).xyz;
	ALBEDO = mix(albedo_color.rgb, vec3(0.9), white);
	ALPHA = mix(albedo_color.a, 0.95, white) * edge;
	ROUGHNESS = mix(roughness, 0.8, white);
}
"""

var phases := PackedFloat32Array()


func _init() -> void:
	shader = Shader.new()
	shader.code = CODE
	var rates := PackedFloat32Array()
	for l: float in LENGTHS:
		phases.append(rates.size() * 2.4)
		rates.append(sqrt(9.8 * TAU / l))  # deep water: long waves run faster
	set_shader_parameter("rate", rates)
	self.normal_scale = 0.35
	self.roughness = 0.05


## Highest a crest of the shaped waves can rise `dist` m from the camera (WAVES and VERTEX_CODE, in a storm).
static func crest(dist: float) -> float:
	var h := 0.0
	for i in 4:
		h += STORM * SHARES[i] * LENGTHS[i] / TAU
	return h * (1.0 - smoothstep(70.0, 190.0, dist))


## Runs the waves for `delta` s; `strength`: 0 flat, 1 CALM … 2 STORM. Returns the shader's `wave`.
func flow(delta: float, wind: Vector2, strength: float) -> PackedVector4Array:
	var steep := CALM * strength if strength < 1.0 else lerpf(CALM, STORM, strength - 1.0)
	var out := PackedVector4Array()
	for i in LENGTHS.size():
		var k := TAU / float(LENGTHS[i])
		phases[i] = fposmod(phases[i] - sqrt(9.8 * k) * delta, TAU)  # wrapped here: 32-bit in the shader
		var d := wind.rotated(SPREAD[i]) * k
		out.append(Vector4(d.x, steep * SHARES[i], d.y, phases[i]))
	set_shader_parameter("wave", out)
	return out


func _set(p: StringName, v: Variant) -> bool:
	if p in PARAMS:
		set_shader_parameter(p, v)
		return true
	return false


func _get(p: StringName) -> Variant:
	return get_shader_parameter(p) if p in PARAMS else null
