extends RefCounted
## Photo textures (assets/photos, made by tools/make_photos.sh) for gfx.gd's "photo" option. They are
## neutral: multiplied by GAIN they average to white, so the game's colours (palette, seasons, each
## tree's tint) still set the hue. Projected along the model's own axes, as most models have no UVs:
## tiles follow the house, fur follows the animal. Loaded when the option is first used.

# By the end of a model's material name: [texture, metres per repeat]. What isn't here (glass, water,
# embers, eyes…) keeps its plain colour.
const PARTS := {
	"bark": ["bark", 1.5], "wood": ["planks", 2.0], "raw": ["planks", 2.0], "post": ["planks", 2.0],
	"deck": ["planks", 2.0], "crate": ["planks", 1.0], "cut": ["planks", 1.0], "paint": ["planks", 1.5],
	"bench": ["boards", 2.0],  # grain along X
	"stone": ["blocks", 2.0], "dark": ["blocks", 2.0], "trim": ["rock", 2.0], "moss": ["moss", 1.0],
	"wall": ["plaster", 3.0], "roof": ["tiles", 2.5], "leaves": ["leaves", 1.6], "ivy": ["leaves", 1.0],
	"foliage": ["leaves", 0.5], "blossom": ["cloth", 0.2], "heart": ["fur", 0.15], "ash": ["rock", 1.0],
	"cloth": ["cloth", 0.6], "awning": ["cloth", 0.6], "stripe": ["cloth", 0.6], "rope": ["cloth", 0.2],
	"produce": ["leaves", 0.5], "metal": ["metal", 1.0], "bell": ["metal", 1.0], "ink": ["metal", 1.0],
	"soil": ["moss", 0.7], "hen": ["feathers", 0.84]}  # 0.84: REPEAT in tools/make_hen.py
# Laid by the model's UVs, in metres: along each beam (grain() in tools/make_houses.py), down the hen's plumage.
const BY_UV := ["planks", "feathers"]
const NATURAL := ["rock", "stones", "campfire"]  # models whose "stone" is bare rock, not masonry
const WOODEN := ["house_3", "house_4", "house_5", "cabin_0", "cabin_1", "cabin_2"]  # walls of logs or boards
const MEAN := 0.4  # linear mean of every texture
const SHARPNESS := 8.0  # of the change from one axis to the next
# For the shaders that aren't StandardMaterial3D's: set photo_p and photo_n to the model's VERTEX and NORMAL
# first thing in vertex(), then multiply the albedo by photo(photo_p, photo_n).
const CODE := """
uniform bool photo_on = false;
uniform sampler2D photo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float photo_scale = 1.0;  // repeats per metre
varying vec3 photo_p;
varying vec3 photo_n;
vec3 photo(vec3 p, vec3 n) {
	if (!photo_on) return vec3(1.0);
	p *= vec3(photo_scale, -photo_scale, photo_scale);
	vec3 w = pow(abs(n) + 1e-3, vec3(8.0));
	w /= w.x + w.y + w.z;
	return (texture(photo_tex, p.xy).rgb * w.z + texture(photo_tex, p.xz).rgb * w.y + texture(photo_tex, p.zy).rgb * w.x)
		* (OUTPUT_IS_SRGB ? 1.517 : 2.5);  // 1 / MEAN, linear
}
"""


## Its PARTS entry for a model's material, or null.
static func part(material_name: String):
	var words := material_name.split("_")
	if words[-1] == "stone" and words[0] in NATURAL:
		return ["rock", 2.0]
	if words[-1] == "wall" and material_name.trim_suffix("_wall") in WOODEN:
		return PARTS.wood
	return PARTS.get(words[-1])


static func tex(name: String) -> Texture:
	return load("res://assets/photos/%s.jpg" % name)


## What to multiply an sRGB colour by to make up for the texture's mean.
static func gain(c: Color) -> Color:
	var g := pow(MEAN, -1.0 / 2.2)
	return Color(c.r * g, c.g * g, c.b * g, c.a)


## Switches the photo on or off in a shader made with CODE.
static func put(mat: ShaderMaterial, on: bool, entry: Array) -> void:
	mat.set_shader_parameter("photo_on", on)
	mat.set_shader_parameter("photo_tex", tex(entry[0]) if on else null)
	mat.set_shader_parameter("photo_scale", 1.0 / entry[1])
