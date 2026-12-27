extends CompositorEffect
## Motion blur (Forward+ only: compute shader), along the engine's motion vectors: what moves with the
## camera, like the hen in third person, stays sharp. The sky has no motion vector; its movement is
## worked out from the camera's rotation since the last frame. gfx.gd turns it on and sets `strength`.

const SHADER := """#version 450
layout(local_size_x = 8, local_size_y = 8) in;
layout(rgba16f, set = 0, binding = 0) uniform writeonly image2D dst;
layout(set = 0, binding = 1) uniform sampler2D src;
layout(set = 0, binding = 2) uniform sampler2D velocity_tex;
layout(set = 0, binding = 3) uniform sampler2D depth_tex;
layout(push_constant, std430) uniform Params {
	vec4 turn[3];  // columns: current view space -> last frame's
	vec2 focal;  // projection's x and y scale
	float strength;
	float copy;  // 1: plain copy back into the colour buffer
} pc;
const int SAMPLES = 12;
const float LONGEST = 0.06;  // of the screen
vec2 velocity(vec2 uv, float depth) {
	if (depth > 0.0) return textureLod(velocity_tex, uv, 0.0).xy;
	vec3 d = vec3((uv.x * 2.0 - 1.0) / pc.focal.x, (1.0 - uv.y * 2.0) / pc.focal.y, -1.0);
	vec3 p = mat3(pc.turn[0].xyz, pc.turn[1].xyz, pc.turn[2].xyz) * d;
	if (p.z > -0.01) return vec2(0.0);
	vec2 ndc = p.xy / -p.z * pc.focal;
	return vec2(ndc.x * 0.5 + 0.5, 0.5 - ndc.y * 0.5) - uv;
}
void main() {
	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
	ivec2 size = imageSize(dst);
	if (px.x >= size.x || px.y >= size.y) return;
	vec2 uv = (vec2(px) + 0.5) / vec2(size);
	vec4 c = textureLod(src, uv, 0.0);
	if (pc.copy < 0.5) {
		float depth = textureLod(depth_tex, uv, 0.0).r;
		vec2 v = velocity(uv, depth) * pc.strength;
		float l = length(v);
		if (l * float(size.y) > 1.0) {
			v *= min(1.0, LONGEST / l);
			float noise = fract(52.9829189 * fract(dot(vec2(px), vec2(0.06711056, 0.00583715))));
			vec4 sum = c;
			float n = 1.0;
			for (int i = 0; i < SAMPLES; i++) {
				vec2 at = uv + v * ((float(i) + noise) / float(SAMPLES) - 0.5);
				if (any(lessThan(at, vec2(0.0))) || any(greaterThan(at, vec2(1.0)))) continue;
				float d = textureLod(depth_tex, at, 0.0).r;  // reversed: nearer is larger
				// Something nearer and still (the hen) doesn't smear onto what moves behind it.
				if (d > depth * 1.1 && length(velocity(at, d)) * pc.strength < l * 0.5) continue;
				sum += textureLod(src, at, 0.0);
				n += 1.0;
			}
			c = sum / n;
		}
	}
	imageStore(dst, px, c);
}
"""

var strength := 1.0  # share of the last frame's movement the shutter stays open for
var rd: RenderingDevice
var shader: RID
var pipeline: RID
var sampler: RID
var last_basis := Basis()


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	needs_motion_vectors = true
	enabled = false
	rd = RenderingServer.get_rendering_device()
	RenderingServer.call_on_render_thread(_compile)


func _compile() -> void:
	var source := RDShaderSource.new()
	source.source_compute = SHADER
	var spirv := rd.shader_compile_spirv_from_source(source)
	if spirv.compile_error_compute:
		push_error(spirv.compile_error_compute)
		return
	shader = rd.shader_create_from_spirv(spirv)
	pipeline = rd.compute_pipeline_create(shader)
	var state := RDSamplerState.new()
	state.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	state.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	sampler = rd.sampler_create(state)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		for rid in [shader, sampler]:  # the pipeline goes with its shader
			if rid.is_valid():
				rd.free_rid(rid)


func _render_callback(_type: int, data: RenderData) -> void:
	var buffers := data.get_render_scene_buffers() as RenderSceneBuffersRD
	var scene := data.get_render_scene_data()
	if not pipeline.is_valid() or not buffers or not scene:
		return
	var size := buffers.get_internal_size()
	if size.x == 0 or size.y == 0:
		return
	var now := scene.get_cam_transform().basis.orthonormalized()
	var turn := last_basis.inverse() * now
	last_basis = now
	var focal := scene.get_cam_projection()
	if not buffers.has_texture(&"motion_blur", &"temp"):
		buffers.create_texture(&"motion_blur", &"temp", RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT,
			RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT,
			RenderingDevice.TEXTURE_SAMPLES_1, size, 1, 1, true, false)
	var colour := buffers.get_color_layer(0)
	var temp := buffers.get_texture(&"motion_blur", &"temp")
	for step in [[temp, colour, 0.0], [colour, temp, 1.0]]:
		var push := PackedFloat32Array([turn.x.x, turn.x.y, turn.x.z, 0.0, turn.y.x, turn.y.y, turn.y.z, 0.0,
			turn.z.x, turn.z.y, turn.z.z, 0.0, absf(focal.x.x), absf(focal.y.y), strength, step[2]]).to_byte_array()
		var uniforms := [_uniform(0, RenderingDevice.UNIFORM_TYPE_IMAGE, [step[0]])]
		for t in [[1, step[1]], [2, buffers.get_velocity_layer(0)], [3, buffers.get_depth_layer(0)]]:
			uniforms.append(_uniform(t[0], RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, [sampler, t[1]]))
		var list := rd.compute_list_begin()
		rd.compute_list_bind_compute_pipeline(list, pipeline)
		rd.compute_list_bind_uniform_set(list, UniformSetCacheRD.get_cache(shader, 0, uniforms), 0)
		rd.compute_list_set_push_constant(list, push, push.size())
		rd.compute_list_dispatch(list, ceili(size.x / 8.0), ceili(size.y / 8.0), 1)
		rd.compute_list_end()


static func _uniform(binding: int, type: int, ids: Array) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = type as RenderingDevice.UniformType
	u.binding = binding
	for id in ids:
		u.add_id(id)
	return u
