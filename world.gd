extends Node3D
## Open world made of square terrain zones, streamed in around the player (built on worker threads).
## Heights come from one global noise field, so adjacent zones always join seamlessly.

const Photo := preload("res://photo.gd")
const ZONE_SIZE := 128  # metres per side; 1 m grid so HeightMapShape3D needs no scaling
const WATER_LEVEL := 0.0
# The large shapes: one very slow noise field (continent()), from the oceans' floor at its lowest values to the
# snowfields at its highest, with the plains and hills in between. Over the endless world about 30 % is under
# water (lakes and rivers included) and 10 % above SNOW_LINE: tests/test_relief.gd.
const LAND_OFFSET := Vector3(192000, 12000, 0)  # a spawn on the plains, with a sea and a snowfield within a walk
const SEA_FROM := -0.07  # continent() values between which the ground sinks…
const SEA_TO := -0.42
const SEA_DEPTH := 24.0  # …by this many m
const FOOT_FROM := 0.1  # …between which the plains turn into the mountains' foothills…
const FOOT_TO := 0.25
const MOUNTAIN_FROM := 0.19  # …and between which the mountains rise…
const MOUNTAIN_TO := 0.57
const MOUNTAIN := 62.0  # …by this many m: wide enough for slopes around 15 %
const PEAKS := 0.2  # share of that rise the massifs' own crests and hollows add or take
const EROSION_FROM := 2.0  # m above the water where the erosion starts to count…
const EROSION_SHARE := 0.7  # …and the share of the height over that it may take at most
const HILLS := 18.0  # m the hills go up and down by, in their large shape only…
const HILLS_UP := 7.0  # …from ground this much higher than the plains: most of them stay above the water
const HILLS_FINE := 6.0  # …and in their details, as on the plains
# Rivers (_river): the zero line of a slow noise field, carved down below WATER_LEVEL so the lakes' water
# fills them. A line, not a slope: it winds through the plains, never stops there and crosses zones freely.
const RIVER_OFFSET := Vector3(122000, 0, 0)  # noise is 0 at its origin: elsewhere, or a river would run over the spawn
const MEANDER := 120.0  # strength of the bends (domain warp)…
const MEANDER_FREQUENCY := 0.005  # …one every ~200 m: about 12 times the width, as real rivers have
const RIVER_HALF := 8.5  # m from mid-stream to the bank on the plains…
const RIVER_WIDER := 0.3  # …this share wider through low ground, and narrower between hills…
const RIVER_SPRING := 4.0  # …and at the foot of the mountains, where rivers begin
const RIVER_DEPTH := 2.6  # m under the surface mid-stream on the plains, deep enough to swim; less in proportion where it is narrower
const RIVER_BANK := 0.28  # slope of the valley sides
const BEND := 45.0  # m: radius of a bend whose banks differ the most…
const BEND_STEP := 12.0  # …measured over this many m each way along the stream
const BEND_CUT := 8.0  # m the outer bank of such a bend is pushed in by, worn steep by the water…
const BEND_BAR := 11.0  # …and the inner one starts with a beach about this many m wide
const RIVER_RELIEF := 0.35  # share of the land's own relief left on the valley sides
const RIVER_BLEND := 5.0  # m of height over which the valley's edge rounds into the land
const RIVER_TOP := 18.0  # m: natural ground a river still cuts to its full depth on the plains (all of them) and in the hills…
const RIVER_FOOT := 4.5  # …and at the foot of the mountains…
const RIVER_CLIMB := 1.5  # …above which its bed climbs this many times as steeply as the land, to end there as a dale
const RIVER_SLOPE := 0.01  # per m: steeper than the field ever gets, so its value bounds the distance to the river
const RIVER_CURVE := 7e-5  # per m²: how fast that slope may change, for _dist()
const RIVER_FAR := (RIVER_HALF * (1.0 + RIVER_WIDER) + BEND_BAR + (RIVER_TOP + RIVER_BLEND) / RIVER_BANK) * RIVER_SLOPE  # field value past which no valley reaches
const TREE_LINE := 40.0  # m: no trees or bushes above; only conifers above 70 % of it
const SNOW_LINE := 44.0  # m: peak ground (snow) above
const BEACH := 1.5  # m above the water: sand below
const CLIFF := 0.8  # normal's y: steeper ground is rock
const VIEW_DIST := 200.0  # default view distance: zones closer than this get generated; fog is fully opaque here
# P / O step the view distance and the density (multiplier of tree/rock/flower attempts) up,
# Shift+P / Shift+O down, wrapping around at both ends.
const VIEW_STEP := 100.0
const VIEW_MAX := 2000.0  # ~840 zones
const DENSITY_STEP := 0.5
const DENSITY_MAX := 10.0
const FOG_START := 0.3  # share of the view distance where the haze begins (full at the view distance)
# Light (colours: assets/palette.json): sun, sky fill (ambient energy; a flat colour in Compatibility),
# light soft sun shadows, AgX tonemapping and grade (saturation, then per-channel curves dark/mid/light).
const SUN_ENERGY := 1.05
const AMBIENT := 0.45
# Compatibility lights in sRGB: a little sun goes a long way, the flat ambient carries the shadows.
const COMPAT_SUN := 0.3
const COMPAT_AMBIENT := 0.75
const COMPAT_AGX_CONTRAST := 1.2
const SHADOW_OPACITY := 0.95
const SHADOW_BLUR := 1.5
const AGX_CONTRAST := 1.7
const GRADE_SATURATION := 1.4  # AgX desaturates bright colours: brought back after it
const GRADE := [Color(0.03, 0.05, 0.11), Color(0.53, 0.5, 0.46), Color(1.0, 0.97, 0.9)]  # bluish darks, warm lights
const COMPAT_GRADE := 0.35  # Compatibility applies the curve far stronger: this share of its bend only
# Post. Glow: only what goes past the HDR threshold blooms (sun disc, lit lanterns, sunlit snow), softly.
# gfx.gd turns the other effects on and off: SSAO (subtle, over the baked vertex AO), sun shafts
# (volumetric fog lit by the shadowed sun, only while it is low: rays through the trees), grade…
# The morning valley mist (MIST_SHADER, both renderers) is daynight.gd's MIST.
const GLOW := 0.35
const GLOW_THRESHOLD := 1.0
const COMPAT_GLOW_THRESHOLD := 0.9
# Morning mist: a full-screen pass integrating an exponential height fog (densest at the water level,
# thinning out above) along each view ray up to the depth buffer, so it pools in valleys and over lakes,
# stays clear around the camera and hills poke out of it. daynight.gd sets its density and colours.
const MIST_SHADER := """
shader_type spatial;
render_mode unshaded, fog_disabled, depth_test_disabled, depth_draw_never, cull_disabled, shadows_disabled;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform float density = 0.0;  // extinction per m at the floor
uniform float floor_y = 0.0;
uniform float falloff = 0.3;  // per m above the floor
uniform float max_alpha = 0.85;
uniform vec3 colour;  // sRGB (no source_color: Compatibility outputs sRGB, see OUTPUT_IS_SRGB)
uniform vec3 glow;  // towards the sun (forward scattering), sRGB
uniform vec3 sun_dir = vec3(0.0, 1.0, 0.0);
void vertex() {
	POSITION = vec4(VERTEX.xy * 2.0, 0.5, 1.0);  // QuadMesh 1x1: the whole screen
}
void fragment() {
	float depth = texture(depth_tex, SCREEN_UV).x;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec3 ndc = vec3(SCREEN_UV, depth) * 2.0 - 1.0;
#else
	vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, depth);
#endif
	vec4 p = INV_PROJECTION_MATRIX * vec4(ndc, 1.0);
	vec4 o = INV_PROJECTION_MATRIX * vec4(ndc.xy, 1.0, 1.0);  // near plane: reversed z in both renderers (4.7)
	vec3 wp = (INV_VIEW_MATRIX * vec4(p.xyz / p.w, 1.0)).xyz;
	vec3 wo = (INV_VIEW_MATRIX * vec4(o.xyz / o.w, 1.0)).xyz;  // ray start (camera, or ortho plane)
	float t = length(wp - wo);
	vec3 rd = (wp - wo) / max(t, 1e-4);
	// ∫ density·exp(-falloff·(y - floor)) along the ray, clamped at the floor (no overflow under water).
	float ya = max(wo.y - floor_y, 0.0);
	float yb = max(wp.y - floor_y, 0.0);
	float ea = exp(-falloff * ya);
	float dy = yb - ya;
	float od = density * t * (abs(dy) > 0.01 ? (ea - exp(-falloff * yb)) / (falloff * dy) : ea);
	vec3 c = mix(colour, glow, pow(max(dot(rd, sun_dir), 0.0), 8.0));
	ALBEDO = OUTPUT_IS_SRGB ? c : mix(pow((c + vec3(0.055)) * (1.0 / 1.055), vec3(2.4)), c * (1.0 / 12.92), lessThan(c, vec3(0.04045)));
	ALPHA = (1.0 - exp(-od)) * max_alpha;
}
"""
# Detail by distance. FULL: everything. LIGHT (beyond NEAR_DIST): terrain, trees, houses and water only —
# no rocks, flowers or collision (nothing out there can be touched). COARSE (beyond COARSE_DIST): LIGHT
# with a COARSE_RES m terrain grid (16x fewer triangles) and skirts hiding the cracks against finer
# neighbours. Zones are rebuilt as the player moves; a zone keeps its level half a zone past the
# threshold, so walking along it doesn't thrash.
enum Detail { FULL, LIGHT, COARSE }
const NEAR_DIST := 250.0
const CLOSE_DIST := 80.0  # m within which trees are models of their own; the others are merged, one mesh per zone (_merge_trees)
const DENSE_DIST := 60.0  # m within which they may have dense branches (TreeLevel)
const CLOSE_STEP := 8.0  # m the player walks before they are dealt out again
const COARSE_DIST := 1000.0
const COARSE_RES := 4  # m between coarse terrain vertices (= map pixel size)
const SKIRT := 4.0  # m the coarse zone's edges hang down
# Baked ground shading (_shading): soft painted depth without post-processing (the web has SSAO off by default).
const SHADE_STEP := COARSE_RES  # m between samples of the broad terms: the coarse grid itself
const HOLLOW_R := 8  # m: ground lower than the ring this far round is a hollow (or a slope's foot)
const HOLLOW_DARK := 0.22  # light lost 1.5 m or more below that ring
const CREST_LIGHT := 0.06  # light gained 1.5 m or more above it
const FOREST_DARK := 0.15  # light lost on the forest floor
const FOREST_FRINGE := 0.3  # forest() band (~12 m) outside the edge where the grass already deepens
const CONTACT := 0.3  # light lost at the foot of a tree, bush, rock or house wall
const HOUSE_SHADE := 3.0  # m the shade reaches out from a house
const SHADE_MIN := 0.62  # darkest the ground gets, however many shades overlap
const TREE_ATTEMPTS := 400  # random spots tried per zone; most are rejected (water, slope, clearing)
const TREE_VARIANTS := 3  # models per species (tools/make_trees.py)
const BUSH_CLUSTERS := 150  # bush groups tried per zone; only bushes on a forest edge are kept
const BUSH_VARIANTS := 3  # models per kind (tools/make_bushes.py)
const BUSH_EDGE := 0.15  # forest() band (~6 m) outside the edge (0) where bushes grow; half as wide under the trees
const ROCK_ATTEMPTS := 40  # ~6 rocks per zone on plains, ~30 in hills
const ROCK_KINDS := 5  # tools/make_rocks.py; rock_3 is a pebble (no collision)
const FLOWER_CLUSTERS := 40  # flower beds tried per zone; about half fit their species' habitat
const VILLAGE_GRID := 280.0  # one candidate village per 280 m square, kept only on flat ground of the plains and low hills…
const VILLAGE_TRIES := 3  # spots tried per square, in the plains or the hills, never in the mountains
const VILLAGE_SPACING := 200.0  # …and this far from every other village centre (< VILLAGE_GRID)
const VILLAGE_BANK := 55.0  # m from mid-stream to the nearest village centre: its houses stay out of the valley
const HOUSE_KINDS := 6  # tools/make_houses.py: 0-2 medieval, 3-5 chalets
const HOUSE_VARIANTS := 3  # kinds per style
const LAMP_HEIGHT := 3.4  # m, bottom of the lantern
const LAMP_ARM := 0.55  # m from the pole to the lantern
const LAMP_LIGHT := Vector3(LAMP_ARM, LAMP_HEIGHT + 0.2, 0)  # lantern centre = light, in the lamp's frame
const LAMP_SHADOW_DIST := 35.0  # m from the camera within which a lamp casts shadows
const LAMP_ON_SUN := 0.05  # lamps light up once the sun is lower than this (dir.y, ~3° above the horizon)
enum Prop { BENCH, PLAIN_BENCH, PLANTER }  # village street furniture (_make_props); PLAIN = no backrest
const BENCH_RADIUS := 8.0  # m from the village centre: the edge of the dirt square, between the lamps
const PLANTER_TOP := 0.2  # m above the ground: the planter's soil, where its flowers stand
# Village clearing (_mark_village): open ground VILLAGE_EDGE m past the roofs and the square's flower
# clumps, its rim wobbling up to VILLAGE_WOBBLE m, then VILLAGE_FRINGE m over which the wild thins back in.
const VILLAGE_EDGE := 4.0
const VILLAGE_WOBBLE := 4.0
const VILLAGE_FRINGE := 10.0
const VILLAGE_REACH := 60.0  # m from a village centre its clearing can reach (roofs ≤ 17 + 2 × 9 m out, + 4 + 4 + 10)
# Village cats (tools/make_cats.py): 0-3 per village, each on its own bench, coat = MultiMesh instance
# colour (palette "cats"). The model's origin goes on the seat's front edge (_make_props' seat box).
enum CatPose { SITTING, LYING }
const MAX_CATS := 3
const SEAT_TOP := 0.48  # m above the bench's foot
const SEAT_FRONT := 0.21  # m from the bench's centre line to the seat's front edge (+Z)
const CAT_SLIDE := 0.45  # m a cat sits at most from the middle of the bench, along it
# The tail swings around Z from its pivot (UV, model space), as much as COLOR.a says (0 on the body,
# 1 at the tip); the phase comes from the cat's position, so a zone's cats are one MultiMesh and no
# script runs per frame. COLOR.rgb = baked shading × coat, sRGB like StandardMaterial3D's.
const CAT_SHADER := """
shader_type spatial;
uniform float sway = 0.35;  // rad at the tip
""" + Photo.CODE + """
void vertex() {
	photo_p = VERTEX;
	photo_n = NORMAL;
	float t = TIME * 1.4 + dot(MODEL_MATRIX[3].xz, vec2(1.3, 2.1));
	float a = COLOR.a * sway * (sin(t) + 0.3 * sin(t * 2.7 + 1.0));
	mat2 r = mat2(vec2(cos(a), sin(a)), vec2(-sin(a), cos(a)));
	VERTEX.xy = UV + r * (VERTEX.xy - UV);
	NORMAL.xy = r * NORMAL.xy;
	if (!OUTPUT_IS_SRGB) {
		COLOR.rgb = mix(pow((COLOR.rgb + vec3(0.055)) * (1.0 / 1.055), vec3(2.4)), COLOR.rgb * (1.0 / 12.92), lessThan(COLOR.rgb, vec3(0.04045)));
	}
}
void fragment() {
	ALBEDO = COLOR.rgb * photo(photo_p, photo_n);
	ROUGHNESS = 0.9;
}
"""
# Village flowers: tulips (spring) in front of one of the summer bloomers, picked per planter or clump.
const VILLAGE_FLOWERS := ["tulip", "poppy", "sunflower", "heather"]
const CABIN_KINDS := 3  # tools/make_cabins.py: fisherman's hut, log cabin, stilt cabin, each with its pier (large lakes only)
const CABIN_GRID := 256.0  # one candidate lakeside cabin per square, kept only on a gentle dry shore
const CABIN_TRIES := 16  # spots tried per square, each walked onto the nearest shoreline
const CABIN_MARGIN := 24.0  # m: shorelines kept this far inside their square, so cabins stay apart
const PIER_LAKE := float(ZONE_SIZE * ZONE_SIZE)  # m²: a cabin gets its pier only on a lake larger than one zone
const LAKE_STEP := 2.0  # m between the points a lake is measured at (large_lake): 4 already joins some neighbours
const CABIN_CLEAR := 10.0  # m kept free of trees, bushes and rocks round a cabin and along its pier
# Landmarks seen from afar (tools/make_landmarks.py): at most one per LANDMARK_GRID square: a bridge
# where a lake neck allows, else the first kind of a per-square shuffle that the terrain suits
# (_landmark_site). Shown at every detail level, collision (trimesh) in full zones only.
enum Landmark { TOWER, WINDMILL, BRIDGE, CHAPEL, STONES }
const LANDMARK_FILES := ["tower", "windmill", "bridge", "chapel", "stones"]  # Landmark order, then windmill_sails
const LANDMARK_NAMES := ["Tour en ruine", "Moulin à vent", "Pont de pierre", "Chapelle", "Pierres levées"]
const LANDMARK_GRID := 600.0
const LANDMARK_MARGIN := 60.0  # m: sites kept this far inside their square, so two are ≥ 120 m apart
const LANDMARK_CLEAR := [16.0, 20.0, 5.0, 18.0, 16.0]  # m kept free of trees, bushes and rocks, per Landmark
const LANDMARK_OPEN := -0.08  # windmills, chapels and stones stand where forest() is below this: meadows
const WINDMILL_HUB := Vector3(0, 8.3, 3.2)  # sails' axle in the windmill's frame (tools/make_landmarks.py)
const BRIDGE_END := 14.8  # m from mid-span to each ramp's end, along the bridge's X
# The sails turn about their axle (+Z) in the vertex shader, phase from the windmill's position: one
# MultiMesh per zone, no script per frame. COLOR = baked shading (sRGB, as in CAT_SHADER).
const SAILS_SHADER := """
shader_type spatial;
uniform vec3 albedo : source_color;
uniform float speed = 0.45;  // rad/s
""" + Photo.CODE + """
void vertex() {
	photo_p = vec3(UV, 0.0);  // along each lath (grain() in tools/make_houses.py)
	photo_n = vec3(0.0, 0.0, 1.0);
	float a = TIME * speed + dot(MODEL_MATRIX[3].xz, vec2(0.37, 0.51));
	mat2 r = mat2(vec2(cos(a), sin(a)), vec2(-sin(a), cos(a)));
	VERTEX.xy = r * VERTEX.xy;
	NORMAL.xy = r * NORMAL.xy;
	if (!OUTPUT_IS_SRGB) {
		COLOR.rgb = mix(pow((COLOR.rgb + vec3(0.055)) * (1.0 / 1.055), vec3(2.4)), COLOR.rgb * (1.0 / 12.92), lessThan(COLOR.rgb, vec3(0.04045)));
	}
}
void fragment() {
	ALBEDO = albedo * COLOR.rgb * photo(photo_p, photo_n);
	ROUGHNESS = 0.9;
}
"""
# Each village's particularity, at its square (_village): a well or a fountain in the middle, or a
# market of up to three stalls round it, between the roads, facing the centre.
enum Feature { WELL, FOUNTAIN, MARKET }
const FEATURE_FILES := ["well", "fountain", "stall_0", "stall_1", "stall_2"]  # model index = min(Feature, 2) + stall
const FEATURE_NAMES := ["puits", "fontaine", "marché"]
const STALL_RADIUS := 4.5  # m from the village centre to a stall's centre (its back corners ~5.6 m, benches at 8)
const PLACE_DIST := 80.0  # m from a village centre (40 from a landmark) where its name shows on the HUD
# Place names (_place_name): stem = start + vowel + consonants + ending, French/Occitan/Alpine-sounding.
const NAME_START := ["B", "Br", "C", "Ch", "D", "F", "G", "Gr", "L", "M", "P", "Pr", "R", "S", "T", "V", "Ar", "Es", "Or", "J"]
const NAME_VOWEL := ["a", "e", "i", "o", "ou", "au"]
const NAME_CONS := ["r", "s", "l", "n", "v", "t", "rn", "ss", "ch", "nt", "rb", "rd", "z", "g"]
const NAME_END := ["ac", "an", "ans", "ens", "ès", "ieu", "oux", "ols", "ade", "ière", "ille", "az", "oz", "ey", "in", "on", "ay", "eil", "ence", "ette"]
const SAINTS := ["Martin", "Jory", "Brice", "Aubin", "Amans", "Géraud", "Fiacre", "Loup", "Vincent", "Agrève", "Privat", "Ours", "Hilaire", "Côme", "Julien", "Didier", "Romain", "Bonnet"]
const ROAD_HALF := 2.0  # road half-width, metres
const ROAD_FADE := 3.0  # m either side of a road's edge where the terrain mesh tells how far it is (≤ the clearing along it)
const SQUARE_R := 7.0  # m: a village's dirt square
const ROAD_LINKS := 2  # each village gets a road to its nearest villages…
const ROAD_MAX := 900.0  # …within this distance
const ROAD_BRIDGES := 4  # most bridges on one road
const RIVER_BRIDGE_GRID := 64.0  # one possible crossing per square of a river (river_bridge)
const BRIDGE_RUN := 2.5  # m of straight road before and after a bridge
const LINK_OFFSETS: Array[Vector2i] = [  # squares searched for neighbours (5x5 minus the centre)
	Vector2i(-2, -2), Vector2i(-1, -2), Vector2i(0, -2), Vector2i(1, -2), Vector2i(2, -2),
	Vector2i(-2, -1), Vector2i(-1, -1), Vector2i(0, -1), Vector2i(1, -1), Vector2i(2, -1),
	Vector2i(-2, 0), Vector2i(-1, 0), Vector2i(1, 0), Vector2i(2, 0),
	Vector2i(-2, 1), Vector2i(-1, 1), Vector2i(0, 1), Vector2i(1, 1), Vector2i(2, 1),
	Vector2i(-2, 2), Vector2i(-1, 2), Vector2i(0, 2), Vector2i(1, 2), Vector2i(2, 2)]
enum { FREE, CLEAR, ROAD }  # layout mask: CLEAR = no trees/rocks/flowers, ROAD = dirt surface too
const MAX_JOBS := 4  # zones built in parallel on worker threads
const MAP_PX := 32  # map pixels per zone side (4 m per pixel)
const LOW_SIDE := ZONE_SIZE / COARSE_RES + 1  # squares per side of a zone's `lows` (the last ones: its far edges)
signal tree_level_changed  # other crowns: birds.gd perches on them

enum TreeKind { CONIFER, OAK, BIRCH }
enum TreeLevel { SIMPLE, NORMAL, DENSE }  # how far the branches fork
enum FarLevel { FAR, SPECK }  # models of the merged trees: SPECK in coarse zones (tools/make_trees.py FAR)
enum BushKind { HAZEL, HOLLY, BRAMBLE }
# Seasons treat each BushKind like this TreeKind: hazel bare in winter, holly evergreen with snow,
# bramble keeping the odd dead leaf.
const BUSH_LEAVES := [TreeKind.BIRCH, TreeKind.CONIFER, TreeKind.OAK]

var view_dist := VIEW_DIST
# Placement attempts are drawn in a fixed order, so a higher density keeps every existing object and adds more.
var density := 1.0
var built := {}  # Vector2i -> [density, Detail] the loaded zone was built with; outdated ones are rebuilt nearest first
var zones := {}  # Vector2i -> Node3D
var zone_trees := {}  # Vector2i -> the zone's `trees` data (zone-local, per model); birds.gd perches on them
var map_tiles := {}  # Vector2i -> Image, top-down view of each generated zone
var jobs := {}  # Vector2i -> {task: int, data: Dictionary} for zones being built on a worker thread
var threaded := OS.has_feature("threads")  # false in the web export (no-threads build)
var noise := FastNoiseLite.new()
var broad := FastNoiseLite.new()  # `noise` without its fine octaves: the hills' large shape (mountains)
var land := FastNoiseLite.new()  # oceans, plains and mountains (continent)
var rivers := FastNoiseLite.new()  # its zero line is where the rivers run (_river)
var erosion := preload("res://erosion.gd").new()  # ravines in the mountains, part of height()
var ways := preload("res://roads.gd").new()  # finds the roads' ways
var seasons := preload("res://seasons.gd").new()
var terrain_mat: ShaderMaterial = seasons.terrain_mat  # colours the ground per season
var ground: Array = seasons.GROUND[seasons.Season.SUMMER]  # sand, rock, peak, grass, road: the map, and the terrain in summer
var road_color: Color = ground[4]  # dirt; seasons.gd recolours it (5th ground key)
var lamp_color := seasons.colour("lamp")
var daynight  # daynight.gd, made in _ready
var weather  # weather.gd, same
var gfx := preload("res://gfx.gd").new()  # graphics options
var water_mat = preload("res://water.gd").new()  # untyped: dynamic (_get/_set) properties
var water_grid := PackedVector3Array()  # 1 m, for the waves: the vertices of every FULL zone's water (_water_mesh)…
var water_far := PlaneMesh.new()  # …and the flat quad of the others
var mist := MeshInstance3D.new()  # full-screen morning mist (MIST_SHADER), shown by daynight.gd
var mist_mat := ShaderMaterial.new()  # its uniforms: daynight.gd sets them every frame
var species: Array[Mesh] = []  # indexed by kind * TREE_VARIANTS + variant
var tree_levels: Array = [[], species, []]  # the same trees by TreeLevel, sharing species' materials (tools/make_trees.py LEVELS)
var tree_level := TreeLevel.NORMAL  # gfx.gd's "Branches des arbres"; see _plant_trees
var far_trees: Array = [[], []]  # per FarLevel, per model: its mesh arrays, bark and leaves in one (_far_arrays)
var close_cells := {}  # Vector2i -> true: zones with some trees within CLOSE_DIST, shown as models
var _close_at := Vector3.ZERO  # where the player was when the trees close by were last dealt out (_update_close)
var bush_meshes: Array[Mesh] = []  # indexed by kind * BUSH_VARIANTS + variant
var trunk_shape := CylinderShape3D.new()
var rock_meshes: Array[Mesh] = []
var rock_shapes: Array[Shape3D] = []  # convex hull per rock kind, null for the pebble
# From assets/flowers/flowers.json (tools/make_flowers.py): name, bloom (season names), habitat, …
# plus "mesh". Surface 0 = foliage, surfaces ≥ 1 = blossom (seasons.gd hides them out of season).
var flowers: Array = []
var house_meshes: Array[Mesh] = []
var house_shapes: Array[BoxShape3D] = []  # per kind, the walls' box (eaves and balconies excluded)
var house_centres: Array[Vector3] = []  # per kind, centre of that box in the house's frame
var house_low: Array[Rect2] = []  # per kind, x/z extent of all lower than a lantern (balconies, porch, low eaves)
var house_radius: Array[float] = []  # per kind, from the origin to the farthest roof corner (x/z)
# cabin_0..2 then their piers pier_0..2 (tools/make_cabins.py); trimesh collision, so the piers' decks,
# porches and stairs are walkable.
var cabin_meshes: Array[Mesh] = []
var cabin_shapes: Array[Shape3D] = []
var cabin_boxes: Array[AABB] = []
var pier_feet: Array[Mesh] = []  # per pier, its part under the water: cabin_meshes has the rest
var landmark_meshes: Array[Mesh] = []  # LANDMARK_FILES order, then the windmill's sails
var landmark_shapes: Array[Shape3D] = []  # trimesh per Landmark
var feature_meshes: Array[Mesh] = []  # FEATURE_FILES order
var feature_shapes: Array[Shape3D] = []
var roofed_landmarks: Array[Mesh] = []  # surface 1 is a roof that snows (seasons.gd): windmill, chapel, well
# Village street lamps: dark pole + lantern (lit at night), a shadow-casting OmniLight each in full zones.
var lamp_meshes: Array[ArrayMesh] = []
var lamp_glass := StandardMaterial3D.new()
var lamp_shape := CylinderShape3D.new()
var lamps_on := false
var lamp_fade := true  # off in the iso view, whose camera is 100 m away (every lamp would fade out)
var prop_meshes: Array[ArrayMesh] = []  # per Prop
var prop_shapes: Array[BoxShape3D] = []  # per Prop, the mesh's box
var prop_centres: Array[Vector3] = []
var cat_meshes: Array[ArrayMesh] = []  # per CatPose; surface 0 = coat (cat_mat), 1 = eyes, 2 = nose
var cat_mat := ShaderMaterial.new()
var cat_coats: Array = seasons.colours(seasons.palette.cats)
var life := preload("res://life.gd").new()  # smoke, lit windows, laundry, forges, flocks
var interiors := preload("res://interiors.gd").new()  # doors and rooms of the houses
var camps := preload("res://campfires.gd").new()  # campfires in the woods, far from the villages
# Memoised village sites / villages / roads (pure functions of the seed), shared by worker threads.
var _sites := {}
var _villages := {}
var _roads := {}
var _river_bridges := {}
var _cabins := {}
var _lakes := {}
var _landmarks := {}
var _stretched := {}  # Vector2i(Landmark, scale %) -> trimesh (main thread only)
var _memo_lock := Mutex.new()
var player: CharacterBody3D
var hud := Label.new()  # top left: zones, season, hour, settings, weather; shown from the pause menu
var menu := preload("res://menu.gd").new()
var touch := preload("res://touch.gd").new()
var place := Label.new()  # top centre: the village or landmark the player is at (_update_place)
var _place_at := Vector3.INF  # where _update_place last looked
var fps := Label.new()  # bottom right: frames per second (engine's 1 s average) and visible polygons
## Over everything at start, the boot screen's colour (project.godot boot_splash/bg_color, also the web
## loading page): fades out over VEIL_FADE s once the zones around the player are built, so the world
## appears from the loading screen instead of popping in. Freed after.
var veil := ColorRect.new()
const VEIL_FADE := 1.5
const VEIL_MAX_WAIT := 10.0  # s: fades anyway if the view is still filling by then


func _init() -> void:
	interiors.world = self
	noise.seed = 1337
	noise.frequency = 0.004
	noise.fractal_octaves = 5
	broad.seed = noise.seed
	broad.frequency = noise.frequency
	broad.fractal_octaves = 2
	land.seed = noise.seed + 20
	land.frequency = 0.0003  # ~3 km from one massif or ocean to the next
	land.fractal_octaves = 3
	land.fractal_gain = 0.4
	land.offset = LAND_OFFSET
	rivers.seed = noise.seed + 10
	rivers.frequency = 0.0008
	rivers.fractal_octaves = 3
	rivers.fractal_gain = 0.4
	rivers.offset = RIVER_OFFSET
	rivers.domain_warp_enabled = true  # the meanders: the field's slow line, pushed from side to side
	rivers.domain_warp_type = FastNoiseLite.DOMAIN_WARP_SIMPLEX
	rivers.domain_warp_fractal_type = FastNoiseLite.DOMAIN_WARP_FRACTAL_NONE
	rivers.domain_warp_fractal_octaves = 1  # they would still scale the amplitude
	rivers.domain_warp_amplitude = MEANDER
	rivers.domain_warp_frequency = MEANDER_FREQUENCY
	erosion.world = self
	ways.world = self
	seasons.world = self
	add_child(seasons)
	water_mat.albedo_color = Color(seasons.colour("water"), 0.75)
	water_far.size = Vector2(ZONE_SIZE, ZONE_SIZE)
	water_far.material = water_mat
	for z in ZONE_SIZE + 1:
		for x in ZONE_SIZE + 1:
			water_grid.append(Vector3(x - ZONE_SIZE / 2, 0, z - ZONE_SIZE / 2))
	# Models from tools/make_trees.py and tools/make_rocks.py (Blender), base at origin.
	for file in ["conifer", "oak", "birch"]:  # TreeKind order
		for v in TREE_VARIANTS:
			var m := _tintable_leaves(_load_mesh("res://assets/trees/%s_%d.glb" % [file, v]))
			species.append(m)
			for level: Array in [[TreeLevel.SIMPLE, "simple"], [TreeLevel.DENSE, "dense"]]:
				var other := _load_mesh("res://assets/trees/%s_%d_%s.glb" % [file, v, level[1]])
				for s in m.get_surface_count():
					other.surface_set_material(s, m.surface_get_material(s))
				tree_levels[level[0]].append(other)
			for level: FarLevel in FarLevel.values():
				far_trees[level].append(_far_arrays(_load_mesh("res://assets/trees/%s_%d_%s.glb" % [file, v, ["far", "speck"][level]])))
	for file in ["hazel", "holly", "bramble"]:  # BushKind order
		for v in BUSH_VARIANTS:
			bush_meshes.append(_tintable_leaves(_load_mesh("res://assets/bushes/%s_%d.glb" % [file, v])))
	for r in ROCK_KINDS:
		var m := _load_mesh("res://assets/rocks/rock_%d.glb" % r)
		rock_meshes.append(m)
		rock_shapes.append(null if r == 3 else m.create_convex_shape())
	flowers = JSON.parse_string(FileAccess.get_file_as_string("res://assets/flowers/flowers.json"))
	for f: Dictionary in flowers:
		f.mesh = _load_mesh("res://assets/flowers/" + f.file)
	for k in HOUSE_KINDS:
		var m := _load_mesh("res://assets/houses/house_%d.glb" % k)
		house_meshes.append(m)
		# Collision box from the plinth top and the foot of the walls (wall and stone surfaces 0.25-1.2 m
		# up, so the eaves, jetties and balconies don't widen it), from the ground to the roof top.
		var box := AABB()
		var low := Rect2()
		for s in m.get_surface_count():
			for v: Vector3 in m.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]:
				if v.y < LAMP_HEIGHT + 0.8:
					low = low.expand(Vector2(v.x, v.z))
				if (s == 0 or s == 4) and v.y > 0.25 and v.y < 1.2:
					box = box.expand(v)
		box.end.y = m.get_aabb().end.y
		var shape := BoxShape3D.new()
		shape.size = box.size
		house_shapes.append(shape)
		house_centres.append(box.get_center())
		house_low.append(low)
		var full := m.get_aabb()
		house_radius.append(Vector2(maxf(-full.position.x, full.end.x), maxf(-full.position.z, full.end.z)).length())
	for file in ["cabin", "pier"]:
		for k in CABIN_KINDS:
			var m := _load_mesh("res://assets/cabins/%s_%d.glb" % [file, k])
			cabin_shapes.append(m.create_trimesh_shape())
			cabin_boxes.append(m.get_aabb())
			if file == "pier":  # its origin is at the water level
				pier_feet.append(_cut(m, false))
				m = _cut(m, true)
			cabin_meshes.append(m)
	for file in LANDMARK_FILES + ["windmill_sails"]:
		landmark_meshes.append(_load_mesh("res://assets/landmarks/%s.glb" % file))
	for k in Landmark.size():
		landmark_shapes.append(landmark_meshes[k].create_trimesh_shape())
	var sails := landmark_meshes[Landmark.size()]
	for s in sails.get_surface_count():
		var mat := ShaderMaterial.new()
		mat.shader = Shader.new()
		mat.shader.code = SAILS_SHADER
		mat.resource_name = sails.surface_get_material(s).resource_name
		mat.set_shader_parameter("albedo", (sails.surface_get_material(s) as StandardMaterial3D).albedo_color)
		sails.surface_set_material(s, mat)
	for file in FEATURE_FILES:
		var m := _load_mesh("res://assets/landmarks/%s.glb" % file)
		feature_meshes.append(m)
		feature_shapes.append(m.create_trimesh_shape())
	roofed_landmarks = [landmark_meshes[Landmark.WINDMILL], landmark_meshes[Landmark.CHAPEL], feature_meshes[Feature.WELL]]
	_make_lamp()
	_make_props()
	cat_mat.shader = Shader.new()
	cat_mat.shader.code = CAT_SHADER
	for pose in ["sitting", "lying"]:  # CatPose order
		var m := _load_mesh("res://assets/cats/cat_%s.glb" % pose)
		m.surface_set_material(0, cat_mat)
		for s in [1, 2]:  # eyes and nose keep their colour on any coat (COLOR carries the instance's)
			(m.surface_get_material(s) as StandardMaterial3D).vertex_color_use_as_albedo = false
		cat_meshes.append(m)
	trunk_shape.radius = 0.3
	trunk_shape.height = 2.0
	life.world = self
	life.setup()
	add_child(life)
	camps.world = self
	camps.setup()  # after life: borrows its smoke
	add_child(camps)


## Models carry their baked shading (tools/make_trees.py bake_shade) as sRGB vertex colours, which
## multiply every material's colour (and a tree's instance colour on its leaves).
func _load_mesh(path: String) -> ArrayMesh:
	var scene: Node = load(path).instantiate()
	var mesh := (scene.find_children("", "MeshInstance3D")[0] as MeshInstance3D).mesh as ArrayMesh
	scene.free()
	for s in mesh.get_surface_count():
		var mat := mesh.surface_get_material(s) as StandardMaterial3D
		mat.vertex_color_use_as_albedo = true
		mat.vertex_color_is_srgb = true
	return mesh


## The part of `mesh` above y = 0, or under it, with the same materials; open where it is cut.
func _cut(mesh: ArrayMesh, above: bool) -> ArrayMesh:
	var out := ArrayMesh.new()
	for s in mesh.get_surface_count():
		var data := MeshDataTool.new()
		data.create_from_surface(mesh, s)
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var empty := true
		for f in data.get_face_count():
			var corners := []  # of what is left of the triangle: [vertex, other vertex, how far towards it]
			for i in 3:
				var a := data.get_face_vertex(f, i)
				var b := data.get_face_vertex(f, (i + 1) % 3)
				var ya := data.get_vertex(a).y
				var yb := data.get_vertex(b).y
				if (ya >= 0.0) == above:
					corners.append([a, a, 0.0])
				if (ya >= 0.0) != (yb >= 0.0):
					corners.append([a, b, ya / (ya - yb)])
			for i in range(1, corners.size() - 1):
				for c in [corners[0], corners[i], corners[i + 1]]:
					var t: float = c[2]
					st.set_normal(data.get_vertex_normal(c[0]).lerp(data.get_vertex_normal(c[1]), t).normalized())
					st.set_tangent(data.get_vertex_tangent(c[0]))
					st.set_color(data.get_vertex_color(c[0]).lerp(data.get_vertex_color(c[1]), t))
					st.set_uv(data.get_vertex_uv(c[0]).lerp(data.get_vertex_uv(c[1]), t))
					st.add_vertex(data.get_vertex(c[0]).lerp(data.get_vertex(c[1]), t))
					empty = false
		if not empty:
			st.index()
			st.set_material(mesh.surface_get_material(s))
			st.commit(out)
	return out


func _ready() -> void:
	_setup_environment()
	player = preload("res://player.gd").new()
	player.world = self
	# Feet (1 m below the centre) 0.1 m up: landed within AIR_GRACE; from higher the hen glides off.
	player.position = Vector3(0, maxf(height(0, 0), WATER_LEVEL) + 1.1, 0)
	if get_tree().current_scene == self:  # the game, not a test's or a tool's world
		var resume := preload("res://resume.gd").new()
		resume.world = self
		resume.restore()
		add_child(resume)
	add_child(player)
	for c in missing_cells_near(player.position):  # whole view up front (~40 ms per zone)
		add_zone(c)
	seasons.setup()
	interiors.setup()
	gfx.world = self
	gfx.setup()
	daynight = preload("res://daynight.gd").new()
	daynight.world = self
	add_child(daynight)  # after seasons.setup(): applies its light for the hour
	weather = preload("res://weather.gd").new()
	weather.world = self
	add_child(weather)
	add_child(gfx)  # after daynight and weather: follows them every frame
	add_child(preload("res://birds.gd").new())  # finds the world as its parent
	add_child(preload("res://clouds.gd").new())  # same
	add_child(preload("res://ambience.gd").new())  # same
	var layer := CanvasLayer.new()
	var map := preload("res://map.gd").new()
	map.world = self
	layer.add_child(map)
	hud.position = Vector2(12, 12)
	layer.add_child(hud)
	place.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP, Control.PRESET_MODE_MINSIZE, 48)
	place.grow_horizontal = Control.GROW_DIRECTION_BOTH
	place.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	place.add_theme_font_size_override("font_size", 30)
	place.add_theme_constant_override("outline_size", 8)
	place.add_theme_color_override("font_outline_color", Color(0.24, 0.21, 0.22, 0.6))
	layer.add_child(place)
	fps.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT, Control.PRESET_MODE_MINSIZE, 12)
	fps.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	fps.grow_vertical = Control.GROW_DIRECTION_BEGIN
	fps.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	layer.add_child(fps)
	add_child(layer)
	add_child(interiors)
	menu.world = self
	add_child(menu)  # Escape: pause menu (keys, licences, overlay); after the hud: loads its visibility
	touch.world = self
	add_child(touch)  # d-pad, jump and menu buttons, shown when the screen is touched
	var top := CanvasLayer.new()
	top.layer = 100
	veil.color = ProjectSettings.get_setting("application/boot_splash/bg_color")
	veil.set_anchors_preset(Control.PRESET_FULL_RECT)
	veil.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(veil)
	add_child(top)
	_update_hud()


func height(x: float, z: float) -> float:
	var e := land.get_noise_2d(x, z)  # once for all: this runs ~25,000 times per zone
	var hill := _hilliness(x, z, e)
	var up := _rise(x, z, e)
	var h := _hills(x, z, hill, e) + up
	var v := rivers.get_noise_2d(x, z)
	if v < RIVER_FAR and v > -RIVER_FAR:
		h = _river(x, z, h, _foot(e), v)
	# Eroded mountains; it only moves what was raised, so everything below them stays as it was, and never
	# the ground close to the water: shores are where bare() has them, and roads found with it stay dry.
	var most := minf(up, (h - WATER_LEVEL - EROSION_FROM) * EROSION_SHARE)
	return h + clampf(erosion.at(x, z), -most, most) if most > 0.0 else h


## height() without the erosion: the same outside the mountains (shores included). For the searches that
## reach far (roads, landmarks), which would otherwise wait for the erosion of kilometres of mountains.
func bare(x: float, z: float) -> float:
	var e := land.get_noise_2d(x, z)
	return _river(x, z, _hills(x, z, _hilliness(x, z, e), e) + _rise(x, z, e), _foot(e), rivers.get_noise_2d(x, z))


## bare() before the rivers were carved: where it is under WATER_LEVEL there is a lake or a sea, not a river.
func uncut(x: float, z: float) -> float:
	var e := land.get_noise_2d(x, z)
	return _hills(x, z, _hilliness(x, z, e), e) + _rise(x, z, e)


## Natural ground `h` (`foot`: _foot() there) with the river valley through it: a rounded bed under the water,
## then banks climbing at RIVER_BANK until they blend into the land. Only ever lowers it. `v`: the
## rivers' field there; past ±RIVER_FAR the ground is always `h`.
func _river(x: float, z: float, h: float, foot: float, v: float) -> float:
	var half := lerpf(RIVER_HALF, RIVER_SPRING, foot) * (1.0 + RIVER_WIDER * (1.0 - 2.0 * smoothstep(1.0, 9.0, h)))
	var base := WATER_LEVEL + RIVER_CLIMB * maxf(h - lerpf(RIVER_TOP, RIVER_FOOT, foot), 0.0)
	var reach := half + BEND_BAR + (h + RIVER_BLEND - base) / RIVER_BANK  # m from mid-stream past which the land is as it was
	if absf(v) >= reach * RIVER_SLOPE:
		return h
	var a := _across(x, z, v)
	var d := _dist(v, a.length())
	if d >= reach:
		return h
	var bed := base
	if d <= half:
		bed += RIVER_DEPTH / RIVER_HALF * (d * d / half - half)
	else:
		var out := d - half  # m from the water's edge
		var bend := _bend(x, z, v, a)
		# Only by the water: further out both sides climb alike, whatever the bend.
		out += (BEND_CUT if bend > 0.0 else BEND_BAR * 0.7) * bend * out / (out + BEND_BAR)
		bed += RIVER_BANK * out
		bed += maxf(h - base, 0.0) * RIVER_RELIEF * smoothstep(0.0, 50.0, out)
	var k := maxf(RIVER_BLEND - absf(h - bed), 0.0)
	return minf(h, bed) - k * k / (4.0 * RIVER_BLEND)  # smooth minimum


## Slope of the rivers' field at x, z, where it is `v`: across the stream, towards higher values.
func _across(x: float, z: float, v: float) -> Vector2:
	return Vector2(rivers.get_noise_2d(x + 2.0, z) - v, rivers.get_noise_2d(x, z + 2.0) - v) * 0.5


## How the stream bends beside x, z, seen from there: 1 on the outer bank of a sharp bend, -1 on its inner
## bank, 0 along a straight reach. `a`: _across() there.
func _bend(x: float, z: float, v: float, a: Vector2) -> float:
	var g := a.length()
	if g < 1e-6:
		return 0.0
	var t := Vector2(-a.y, a.x) * (BEND_STEP / g)
	var turn := (rivers.get_noise_2d(x + t.x, z + t.y) + rivers.get_noise_2d(x - t.x, z - t.y) - 2.0 * v) / (g * BEND_STEP * BEND_STEP)
	return clampf(turn * signf(v) * BEND, -1.0, 1.0)


## Metres from x, z to mid-stream, from the field's value `v` there and its slope. The curvature term
## keeps it sound where the slope vanishes (two bends nearly touching: they meet in a pool).
func _stream_dist(x: float, z: float, v: float) -> float:
	return _dist(v, _across(x, z, v).length())


## The same from the length `g` of _across().
static func _dist(v: float, g: float) -> float:
	return 2.0 * absf(v) / (g + sqrt(g * g + RIVER_CURVE * absf(v)) + 1e-9)


## Ground without the mountains, `e`: continent() there. Plains (-1..9 m) → hills (±15 m, gentle: their
## large shape makes most of their height), all sinking under the oceans.
func _hills(x: float, z: float, hill: float, e: float) -> float:
	var h := noise.get_noise_2d(x, z) * HILLS_FINE + 4.0
	if hill > 0.0:
		h += (broad.get_noise_2d(x, z) * HILLS + HILLS_UP) * hill
	return h - SEA_DEPTH * smoothstep(SEA_FROM, SEA_TO, e)


## Metres the mountains raise the ground by: 0 wherever hilliness ≤ 0.2 (plains, villages).
func _uplift(x: float, z: float, hill: float) -> float:
	return _rise(x, z, land.get_noise_2d(x, z)) if hill > 0.2 else 0.0


## _uplift() from continent()'s value `e`. Whole massifs rise over hundreds of metres, so their flanks
## stay gentle and their heights are wide snowfields; the crests on them are the hills' own.
func _rise(x: float, z: float, e: float) -> float:
	if e <= MOUNTAIN_FROM:
		return 0.0
	return MOUNTAIN * smoothstep(MOUNTAIN_FROM, MOUNTAIN_TO, e) * (1.0 + PEAKS * broad.get_noise_2d(x, z))


## Where x, z is between the bottom of the oceans (< SEA_TO) and the heart of the mountains (> MOUNTAIN_TO).
func continent(x: float, z: float) -> float:
	return land.get_noise_2d(x, z)


## 0 = plain, 1 = hills. Very low frequency (regions of ~1 km), sampled far from the height noise; always
## hills at the foot of the mountains.
func hilliness(x: float, z: float) -> float:
	return _hilliness(x, z, land.get_noise_2d(x, z))


## 0 on the plains and hills, 1 in the mountains, from continent()'s value `e`.
func _foot(e: float) -> float:
	return smoothstep(FOOT_FROM, FOOT_TO, e)


func _hilliness(x: float, z: float, e: float) -> float:
	if e >= FOOT_TO:
		return 1.0
	return maxf(smoothstep(-0.15, 0.15, noise.get_noise_2d(x * 0.3 + 20000.0, z * 0.3)), _foot(e))


## Normal from the global field (not the mesh) so lighting matches across zone edges.
func _normal(x: float, z: float, ground: Callable = height) -> Vector3:
	return Vector3(ground.call(x - 1, z) - ground.call(x + 1, z), 2.0, ground.call(x, z - 1) - ground.call(x, z + 1)).normalized()


## Tree placements in zone-local coords (origin on the ground), deterministic per seed + cell.
## Returns one Array[Transform3D] per TreeKind. `only`: keep just the trees in this world x/z rect
## (cheap: the others are dropped before any noise is sampled).
func tree_transforms(cell: Vector2i, mask := PackedByteArray(), only := Rect2()) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(Vector3i(noise.seed, cell.x, cell.y))
	var half := ZONE_SIZE / 2.0
	var out := []
	for k in TreeKind.size() * TREE_VARIANTS:
		out.append([] as Array[Transform3D])
	for i in roundi(TREE_ATTEMPTS * density):
		# Draw every value up front so the sequence never depends on which spots get rejected.
		var lx := rng.randf_range(-half, half)
		var lz := rng.randf_range(-half, half)
		var s := rng.randf_range(0.7, 1.4)
		var rot := rng.randf() * TAU
		var wx := cell.x * ZONE_SIZE + lx
		var wz := cell.y * ZONE_SIZE + lz
		if only.has_area() and not only.has_point(Vector2(wx, wz)):
			continue
		var h := height(wx, wz)
		if h < WATER_LEVEL + 2.0 or h > TREE_LINE or _normal(wx, wz).y < 0.85 or _blocked(mask, lx, lz):
			continue
		if forest(wx, wz) < 0.0:  # forests vs clearings
			continue
		# Species in groves: conifers up high, oak/birch patches below.
		var v := noise.get_noise_2d(wx * 2.0 - 7000.0, wz * 2.0)
		var kind := TreeKind.CONIFER if h > TREE_LINE * 0.7 or v < -0.1 else (TreeKind.OAK if v < 0.1 else TreeKind.BIRCH)
		# Variant from position, not the RNG, so adding variants never moved existing trees.
		var variant := hash(Vector3i(roundi(wx * 10.0), roundi(wz * 10.0), 7)) % TREE_VARIANTS
		out[kind * TREE_VARIANTS + variant].append(Transform3D(Basis(Vector3.UP, rot).scaled(Vector3.ONE * s), Vector3(lx, h, lz)))
	return out


## Forest field: trees grow where it is ≥ 0, clearings below; forest edges are where it crosses 0.
func forest(x: float, z: float) -> float:
	return noise.get_noise_2d(x * 4.0 + 5000.0, z * 4.0)


## Bush placements per model (zone-local), in groups of one kind along forest edges: a band of
## forest() on both sides of 0, densest right at the edge and half as wide under the outer trees.
## Deterministic per seed + cell.
func bush_transforms(cell: Vector2i, mask := PackedByteArray()) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(Vector3i(noise.seed + 5, cell.x, cell.y))
	var half := ZONE_SIZE / 2.0
	var out := []
	for k in BushKind.size() * BUSH_VARIANTS:
		out.append([] as Array[Transform3D])
	for c in roundi(BUSH_CLUSTERS * density):
		var cx := rng.randf_range(-half, half)
		var cz := rng.randf_range(-half, half)
		var kind := rng.randi() % BushKind.size()
		var spots := []  # all drawn before any rejection, so the RNG sequence stays fixed
		for i in rng.randi_range(2, 6):
			spots.append([rng.randfn(0.0, 3.0), rng.randfn(0.0, 3.0), rng.randf(), rng.randf_range(0.8, 1.25), rng.randf() * TAU])
		for sp in spots:
			var lx := clampf(cx + sp[0], -half, half - 0.01)
			var lz := clampf(cz + sp[1], -half, half - 0.01)
			var wx := cell.x * ZONE_SIZE + lx
			var wz := cell.y * ZONE_SIZE + lz
			var e := forest(wx, wz)
			if sp[2] >= 1.0 - absf(e) / (BUSH_EDGE if e < 0.0 else BUSH_EDGE * 0.5):  # 1 at the edge → 0 at the band's end
				continue
			var h := height(wx, wz)
			if h < WATER_LEVEL + 1.0 or h > TREE_LINE or _normal(wx, wz).y < 0.85 or _blocked(mask, lx, lz):
				continue
			var variant := hash(Vector3i(roundi(wx * 10.0), roundi(wz * 10.0), 8)) % BUSH_VARIANTS
			out[kind * BUSH_VARIANTS + variant].append(Transform3D(Basis(Vector3.UP, sp[4]).scaled(Vector3.ONE * sp[3]), Vector3(lx, h, lz)))
	return out


## Rock placements per rock kind (zone-local, origin on the ground, tilted to the slope).
## Deterministic per seed + cell; denser in hills than on plains.
## Flower placements per flower kind (zone-local), grouped in beds of one species (6-20 plants
## within a few metres), each bed in its species' habitat. Deterministic per seed + cell.
func flower_transforms(cell: Vector2i, mask := PackedByteArray()) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(Vector3i(noise.seed + 2, cell.x, cell.y))
	var half := ZONE_SIZE / 2.0
	var out := []
	for k in flowers.size():
		out.append([] as Array[Transform3D])
	for c in roundi(FLOWER_CLUSTERS * density):
		var cx := rng.randf_range(-half, half)
		var cz := rng.randf_range(-half, half)
		var kind := rng.randi() % flowers.size()
		var count := rng.randi_range(6, 20)
		var spots := []  # drawn even if the bed is rejected, so the RNG sequence stays fixed
		for i in count:
			spots.append([rng.randfn(0.0, 1.8), rng.randfn(0.0, 1.8), rng.randf_range(0.8, 1.3), rng.randf() * TAU])
		var h0 := height(cell.x * ZONE_SIZE + cx, cell.y * ZONE_SIZE + cz)
		var hill := hilliness(cell.x * ZONE_SIZE + cx, cell.y * ZONE_SIZE + cz)
		var ok: bool
		match flowers[kind].habitat:
			"plain": ok = hill < 0.5
			"hills": ok = hill > 0.5
			"near_water": ok = h0 < WATER_LEVEL + 3.0
			_: ok = true
		if not ok:
			continue
		for sp in spots:
			var lx := clampf(cx + sp[0], -half, half - 0.01)
			var lz := clampf(cz + sp[1], -half, half - 0.01)
			var wx := cell.x * ZONE_SIZE + lx
			var wz := cell.y * ZONE_SIZE + lz
			var h := height(wx, wz)
			if h < WATER_LEVEL + 0.2 or _normal(wx, wz).y < 0.8 or _blocked(mask, lx, lz):
				continue
			var s: float = sp[2] * (1.6 if flowers[kind].name == "snowdrop" else 1.0)  # true size vanishes
			out[kind].append(Transform3D(Basis(Vector3.UP, sp[3]).scaled(Vector3.ONE * s), Vector3(lx, h, lz)))
	return out


## Centre of the village in the VILLAGE_GRID square `g`, or {} when its spot isn't a dry flat plain
## (or the dice say no, or it crowds a neighbour). Pure function of the seed: every zone computes the same villages and roads.
func village_site(g: Vector2i) -> Dictionary:
	return _memo(_sites, g, _village_site.bind(g))


func _village_site(g: Vector2i) -> Dictionary:
	var s := _village_spot(g)
	if s.is_empty():
		return s
	# Too close to a neighbour's spot (only the 8 squares around can be, VILLAGE_SPACING < VILLAGE_GRID):
	# the lower seed keeps its village. Even a spot that loses elsewhere still clears this one, so
	# every pair of villages is VILLAGE_SPACING apart whatever the order zones ask for them.
	for d in [Vector2i(-1, -1), Vector2i(0, -1), Vector2i(1, -1), Vector2i(-1, 0), Vector2i(1, 0), Vector2i(-1, 1), Vector2i(0, 1), Vector2i(1, 1)]:
		var o := _village_spot(g + d)
		if not o.is_empty() and o.centre.distance_to(s.centre) < VILLAGE_SPACING and o.seed < s.seed:
			return {}
	return s


## The candidate spot of square `g` before spacing: {} unless the dice say yes and it's dry flat ground out of the mountains.
func _village_spot(g: Vector2i) -> Dictionary:
	var h := hash(Vector3i(noise.seed + 3, g.x, g.y))
	if h % 10 >= 7:
		return {}
	for i in VILLAGE_TRIES:
		var o := h if i == 0 else hash(Vector4i(noise.seed + 3, g.x, g.y, i))
		var c := (Vector2(g) + Vector2(0.1 + 0.8 * float((o >> 8) & 0xFF) / 255.0,
			0.1 + 0.8 * float((o >> 16) & 0xFF) / 255.0)) * VILLAGE_GRID
		# On this bank of a river too close by, else on the other one, never out of the square
		# (_village_site's spacing counts on it).
		var side := 1.0 if rivers.get_noise_2d(c.x, c.y) >= 0.0 else -1.0
		for bank: float in [side, -side]:
			var q := _off_river(c, bank)
			if q.is_finite() and Vector2i((q / VILLAGE_GRID).floor()) == g and continent(q.x, q.y) <= MOUNTAIN_FROM \
					and height(q.x, q.y) >= WATER_LEVEL + 1.5 and _normal(q.x, q.y).y >= 0.95:
				return {"centre": q, "seed": h}
	return {}


## `c` itself, or moved straight away from the river until VILLAGE_BANK m from mid-stream, on the `bank`
## side (the sign of the rivers' field); Vector2.INF if it can't be.
func _off_river(c: Vector2, bank: float) -> Vector2:
	for i in 5:
		var v := rivers.get_noise_2d(c.x, c.y) * bank
		var d := _stream_dist(c.x, c.y, v * bank) * signf(v)
		if d >= VILLAGE_BANK:
			return c
		if d < -VILLAGE_BANK:
			break  # already well clear on the other side: that bank's turn
		c += _across(c.x, c.y, v * bank).normalized() * bank * (VILLAGE_BANK + 1.0 - d)
	return Vector2.INF


## Village site plus its houses, placed around the square and kept off the village's roads.
func village(g: Vector2i) -> Dictionary:
	return _memo(_villages, g, _village.bind(g))


func _village(g: Vector2i) -> Dictionary:
	var site := village_site(g)
	if site.is_empty():
		return {}
	var c: Vector2 = site.centre
	var roads := []
	for d in LINK_OFFSETS:
		roads.append(road(g, g + d))
	var rng := RandomNumberGenerator.new()
	rng.seed = site.seed
	var houses := []  # [world position, yaw, kind]; doors (+Z) face the village square
	# One style per village, chalets likelier on less flat sites, and the odd house of the other style.
	var chalets := rng.randf() < 0.4 + 3.0 * hilliness(c.x, c.y)
	var count := rng.randi_range(4, 9)
	for i in count:
		var a := TAU * i / count + rng.randf_range(-0.25, 0.25)
		var kind := (int(chalets) ^ int(rng.randf() < 0.12)) * HOUSE_VARIANTS + rng.randi() % HOUSE_VARIANTS
		var rad := house_radius[kind]
		var r := rng.randf_range(9.0, 17.0) + rad  # roof clear of the square and its lamps
		var p := c + Vector2(cos(a), sin(a)) * r
		var ph := height(p.x, p.y)
		if ph < WATER_LEVEL + 1.0 or _normal(p.x, p.y).y < 0.9 or _near_line(p, roads, rad + ROAD_HALF) \
				or houses.any(func(o): return Vector2(o[0].x, o[0].z).distance_to(p) < rad + house_radius[o[2]]):
			continue
		var to_square := c - p
		houses.append([Vector3(p.x, ph - 0.1, p.y), atan2(to_square.x, to_square.y), kind])
	# Street lamps: five round the square (inside its clearing) and one beside each front door, in
	# front of the balcony or porch; none on a road or in a house.
	var spots: Array[Vector2] = []
	for i in 5:
		spots.append(c + Vector2.from_angle(TAU * i / 5.0 + 0.3) * 8.3)
	for hs in houses:
		var front: Vector3 = Basis(Vector3.UP, hs[1]) * Vector3(2.4, 0, house_low[hs[2]].end.y + 0.8)  # doors face +Z
		spots.append(Vector2(hs[0].x + front.x, hs[0].z + front.z))
	var lamps := []  # [world position on the ground, yaw]: the arm (+X) reaches towards the square
	for p in spots:
		if not _near_line(p, roads, ROAD_HALF + 1.0) and height(p.x, p.y) > WATER_LEVEL + 0.5 and not in_house(p, houses):
			var to_square := c - p
			lamps.append([Vector3(p.x, yard(p.x, p.y, houses), p.y), atan2(-to_square.y, to_square.x)])
	# Benches between the square's lamps, facing its centre, each with a flower clump behind; a planter
	# against each house's front wall at both corners (doors sit nearer the middle). Nothing on a road,
	# in a house or against a lamp. Every value is drawn even for rejected spots.
	var props := []  # [world position on the ground, yaw, Prop]: benches face +Z, planters run along X
	var plants := []  # [world position, yaw, flower kind, scale]
	var fk: Array = VILLAGE_FLOWERS.map(func(n): return flowers.find_custom(func(f): return f.name == n))
	for i in 5:
		var a := TAU * (i + 0.5) / 5.0 + 0.3
		var kind := rng.randi() % 2  # BENCH or PLAIN_BENCH
		var p := c + Vector2.from_angle(a) * BENCH_RADIUS
		if not _near_line(p, roads, ROAD_HALF + 1.0) and not in_house(p, houses, 1.0) and _far_from(p, lamps + props, 1.5):
			props.append([Vector3(p.x, yard(p.x, p.y, houses), p.y), atan2(c.x - p.x, c.y - p.y), kind])
		var pair := [fk[0], fk[rng.randi_range(1, fk.size() - 1)]]
		for j in 7:  # a ring of six round a seventh
			var q := c + Vector2.from_angle(a) * (BENCH_RADIUS + 1.8)
			q += Vector2.ZERO if j == 6 else Vector2.from_angle(TAU * j / 6.0) * rng.randf_range(0.35, 0.45)
			var yaw := rng.randf() * TAU
			var s := rng.randf_range(0.8, 1.15)
			if not _near_line(q, roads, ROAD_HALF + 0.5) and not in_house(q, houses, 0.2) and _far_from(q, lamps + props, 1.0):
				plants.append([Vector3(q.x, yard(q.x, q.y, houses), q.y), yaw, pair[j % 2], s])
	for hs in houses:
		var pair := [fk[rng.randi_range(1, fk.size() - 1)], fk[0]]  # back row, front row (tulips)
		var size: Vector3 = house_shapes[hs[2]].size
		var hc: Vector3 = house_centres[hs[2]]
		var rot := Basis(Vector3.UP, hs[1])
		for side in [1, -1]:
			# Planter centre at a front corner, just clear of the walls and of anything low out front
			# (house_low: balcony posts, porch, gallery).
			var lp := Vector3(hc.x + side * (size.x / 2.0 - 0.8), 0, house_low[hs[2]].end.y + 0.45)
			var w: Vector3 = hs[0] + rot * lp
			var p := Vector2(w.x, w.z)
			var top := yard(p.x, p.y, houses) + PLANTER_TOP
			var bed := []
			for j in 8:  # two rows of four
				var l: Vector3 = hs[0] + rot * (lp + Vector3((j % 4 - 1.5) * 0.3 + rng.randfn(0, 0.03), 0, (j / 4 - 0.5) * 0.28))
				bed.append([Vector3(l.x, top, l.z), rng.randf() * TAU, pair[j / 4], rng.randf_range(0.8, 1.15)])
			if not _near_line(p, roads, ROAD_HALF + 1.0) and _far_from(p, lamps + props, 1.0) \
					and bed.all(func(b): return not in_house(Vector2(b[0].x, b[0].z), houses, 0.1) and _far_from(Vector2(b[0].x, b[0].z), lamps, 0.6)):
				props.append([Vector3(p.x, top - PLANTER_TOP, p.y), hs[1], Prop.PLANTER])
				plants.append_array(bed)
	# Cats from their own dice, so changes above never move them: each on a different bench.
	var cat_rng := RandomNumberGenerator.new()
	cat_rng.seed = hash(site.seed + 6)
	var free_benches := props.filter(func(o): return o[2] != Prop.PLANTER)
	var cats := []  # [bench position, bench yaw, CatPose, coat (cat_coats index), m along the seat]
	for i in mini(cat_rng.randi_range(0, MAX_CATS), free_benches.size()):
		var b: Array = free_benches.pop_at(cat_rng.randi() % free_benches.size())
		cats.append([b[0], b[1], cat_rng.randi() % CatPose.size(), cat_rng.randi() % cat_coats.size(),
			cat_rng.randf_range(-CAT_SLIDE, CAT_SLIDE)])
	# Particularity, from its own dice too: a well or fountain in the middle of the square (where the
	# roads end), or market stalls between the roads, all three colours before any repeats.
	var feature := hash(site.seed + 7) % Feature.size()
	var square := []  # [world position on the ground, yaw, FEATURE_FILES index]
	if feature == Feature.MARKET:
		var first := hash(site.seed + 8) % 8
		for i in 8:
			var a := TAU * (first + i * 3) / 8.0  # every eighth, in a scattered order
			var p := c + Vector2.from_angle(a) * STALL_RADIUS
			if square.size() < 3 and not _near_line(p, roads, ROAD_HALF + 0.9) and _far_from(p, square, 3.6):
				square.append([Vector3(p.x, height(p.x, p.y), p.y), atan2(c.x - p.x, c.y - p.y), 2 + square.size()])
	else:
		square.append([Vector3(c.x, height(c.x, c.y) - 0.05, c.y), TAU * (hash(site.seed + 8) % 8) / 8.0, feature])
	var lake := false  # water within ~200 m: the name may end in "-sur-Lac"
	for i in 16:
		var q := c + Vector2.from_angle(TAU * i / 16.0) * (120.0 if i % 2 else 200.0)
		lake = lake or uncut(q.x, q.y) < WATER_LEVEL
	return {"centre": c, "houses": houses, "lamps": lamps, "props": props, "flowers": plants, "cats": cats,
		"feature": feature, "square": square, "name": _place_name(site.seed, lake)}


## A village name from `seed`: a stem (start, vowel, consonants, ending) alone, or "Saint-…", "Le Puy-…",
## "Val-…", "Mont…", "…-le-Haut", "La …" (feminine endings) or "…-sur-Lac" when `lake`.
func _place_name(seed: int, lake := false) -> String:
	var h := hash(seed + 11)
	var stem := _stem(h)
	match (h >> 20) % 10:
		0: return "Saint-%s-%s" % [SAINTS[(h >> 24) % SAINTS.size()], ["d'en-Haut", "le-Vieux", "des-Prés", "du-Bois"][(h >> 28) % 4]]
		1: return "%s-sur-Lac" % stem if lake else "Le Puy-%s" % stem
		2: return "Val-%s" % stem
		3: return "Mont" + stem.to_lower()
		4: return "%s-le-%s" % [stem, "Haut" if (h >> 24) % 2 else "Bas"]
		5: return ("La " + stem) if stem.ends_with("e") else stem
	return stem


## Stem of a place name from the low bits of `h`.
static func _stem(h: int) -> String:
	return NAME_START[h % NAME_START.size()] + NAME_VOWEL[(h >> 5) % NAME_VOWEL.size()] \
		+ NAME_CONS[(h >> 8) % NAME_CONS.size()] + NAME_END[(h >> 12) % NAME_END.size()]


## "de X" with French elision and contraction: "d'Arnac", "du Puy-…", "de la …".
static func _of(n: String) -> String:
	if n.begins_with("Le "):
		return "du " + n.substr(3)
	if n.begins_with("La "):
		return "de la " + n.substr(3)
	return ("d'" if n[0] in "AEIOUÉ" else "de ") + n


## True if `p` (world x/z) is at least `r` from every [world position, …] of `things`.
static func _far_from(p: Vector2, things: Array, r: float) -> bool:
	return things.all(func(o): return Vector2(o[0].x, o[0].z).distance_to(p) >= r)


## table[key], computing it with `fn` on first use. Thread-safe; two threads may compute the same
## entry concurrently, which is harmless since `fn` is pure.
func _memo(table: Dictionary, key: Variant, fn: Callable) -> Variant:
	_memo_lock.lock()
	var hit: bool = table.has(key)
	var v: Variant = table.get(key)
	_memo_lock.unlock()
	if hit:
		return v
	v = fn.call()
	_memo_lock.lock()
	table[key] = v
	_memo_lock.unlock()
	return v


## height() as the village's `houses` have it: the ground is levelled under them and at their doors.
func yard(x: float, z: float, houses: Array) -> float:
	return interiors.levelled(height(x, z), Vector2(x, z), houses)


## True when world x/z point `p` is within `margin` of one of `houses` ([position, yaw, kind]) or of
## anything of it lower than a lantern (house_low: balconies, porch, low eaves).
func in_house(p: Vector2, houses: Array, margin := 0.5) -> bool:
	for hs in houses:
		var l: Vector3 = Basis(Vector3.UP, -hs[1]) * Vector3(p.x - hs[0].x, 0, p.y - hs[0].z)
		if house_low[hs[2]].grow(margin).has_point(Vector2(l.x, l.z)):
			return true
	return false


static func _near_line(p: Vector2, lines: Array, r: float) -> bool:
	for line: PackedVector2Array in lines:
		for i in line.size() - 1:
			if p.distance_to(Geometry2D.get_closest_point_to_segment(p, line[i], line[i + 1])) < r:
				return true
	return false


## Dirt road between neighbouring villages a and b as a polyline (world x/z), following the relief and
## going round the forests (roads.gd); empty when either village is missing or there is no way round the
## lakes and steep slopes, or over the rivers. road(a, b) == road(b, a).
func road(a: Vector2i, b: Vector2i) -> PackedVector2Array:
	return _route(a, b).line


## The bridges road(a, b) crosses rivers by (river_bridge sites): the road runs straight along each.
func road_bridges(a: Vector2i, b: Vector2i) -> Array:
	return _route(a, b).bridges


func _route(a: Vector2i, b: Vector2i) -> Dictionary:
	if b.x < a.x or (b.x == a.x and b.y < a.y):
		var t := a
		a = b
		b = t
	return _memo(_roads, Vector4i(a.x, a.y, b.x, b.y), _road.bind(a, b))


## The (up to) ROAD_LINKS nearest villages within ROAD_MAX of village `g`'s square.
func _nearest_villages(g: Vector2i) -> Array:
	var c: Vector2 = village_site(g).centre
	var near := []
	for d in LINK_OFFSETS:
		var s := village_site(g + d)
		if not s.is_empty() and c.distance_to(s.centre) <= ROAD_MAX:
			near.append([c.distance_to(s.centre), g + d])
	near.sort()
	return near.slice(0, ROAD_LINKS).map(func(e): return e[1])


func _road(a: Vector2i, b: Vector2i) -> Dictionary:
	var va := village_site(a)
	var vb := village_site(b)
	if va.is_empty() or vb.is_empty() or not (b in _nearest_villages(a) or a in _nearest_villages(b)):
		return {"line": PackedVector2Array(), "bridges": []}
	var bounds := road_bounds(va.centre, vb.centre)
	var others := []
	var around := bounds.grow(VILLAGE_REACH)
	var lo := Vector2i((around.position / VILLAGE_GRID).floor())
	var hi := Vector2i((around.end / VILLAGE_GRID).floor())
	for gx in range(lo.x, hi.x + 1):
		for gz in range(lo.y, hi.y + 1):
			var g := Vector2i(gx, gz)
			if g != a and g != b and not village_site(g).is_empty():
				others.append(village_site(g).centre)
	return ways.find(va.centre, vb.centre, bounds, others, ROAD_BRIDGES)


## Where the road between villages centred at `a` and `b` may go. Everyone looking for the roads around
## looks this far from the villages (layout, _roads_near).
static func road_bounds(a: Vector2, b: Vector2) -> Rect2:
	return Rect2(a, Vector2.ZERO).expand(b).grow(a.distance_to(b) * 0.25)


## The one place roads may cross a river in the RIVER_BRIDGE_GRID square `g`: a stone bridge square to the
## stream, {"pos", "yaw", "scale"} (landmark_transform), or {} without a river or fit banks there. Roads
## crossing near each other share it. Pure function of the seed, like village_site.
func river_bridge(g: Vector2i) -> Dictionary:
	return _memo(_river_bridges, g, _river_bridge.bind(g))


func _river_bridge(g: Vector2i) -> Dictionary:
	var square := Rect2(Vector2(g) * RIVER_BRIDGE_GRID, Vector2.ONE * RIVER_BRIDGE_GRID)
	var inner := square.grow(-6.0)  # two bridges are about 12 m apart at least
	for o in [Vector2(0.5, 0.5), Vector2(0.25, 0.25), Vector2(0.75, 0.75), Vector2(0.25, 0.75), Vector2(0.75, 0.25)]:
		var p: Vector2 = square.position + o * RIVER_BRIDGE_GRID
		var d := Vector2.ZERO
		for j in 5:  # Newton steps to mid-stream
			var v := rivers.get_noise_2d(p.x, p.y)
			d = _across(p.x, p.y, v)
			p -= (d * v / maxf(d.length_squared(), 1e-9)).limit_length(40.0)
		if not inner.has_point(p) or bare(p.x, p.y) > WATER_LEVEL - 1.0 or uncut(p.x, p.y) < WATER_LEVEL + 1.0:
			continue
		d = d.normalized()
		var bank := [0.0, 0.0]  # m to the water's edge on each side
		for i in 2:
			while bank[i] < 16.0 and bare(p.x + d.x * bank[i] * (i * 2 - 1), p.y + d.y * bank[i] * (i * 2 - 1)) < WATER_LEVEL:
				bank[i] += 0.5
		var c: Vector2 = p + d * (bank[1] - bank[0]) / 2.0
		var sx := 0.6
		while sx < 1.21:  # the shortest that rests on both banks
			var b := _bridge_fit(c, d, sx, bare) if 13.0 * sx > (bank[0] + bank[1]) / 2.0 else {}
			if not b.is_empty():
				# bare() is the ground to within its rise (height()): not among the mountains, then.
				var ends := [c - d * BRIDGE_END * sx, c + d * BRIDGE_END * sx]
				return b if ends.all(func(q): return _uplift(q.x, q.y, hilliness(q.x, q.y)) < 0.05) else {}
			sx += 0.05
	return {}


## Lakeside cabin in the CABIN_GRID square `g`, or {} when no try found a gentle shore clear of
## villages and roads: {"kind": 0..CABIN_KINDS-1, "cabin": [world position, yaw], "pier": [world
## position, yaw]}. The cabin stands on dry ground facing the water (+Z), its pier starts on the
## shoreline at the water level and reaches out over the lake; "pier" is [] on lakes no larger than a
## zone, and in a river's channel. Pure function of the seed, like village_site.
func cabin_site(g: Vector2i) -> Dictionary:
	return _memo(_cabins, g, _cabin_site.bind(g))


func _cabin_site(g: Vector2i) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(Vector3i(noise.seed + 6, g.x, g.y))
	var first := rng.randi()
	var inner := Rect2(Vector2(g) * CABIN_GRID, Vector2.ONE * CABIN_GRID).grow(-CABIN_MARGIN)
	for i in CABIN_TRIES:
		var kind := (first + i * CABIN_KINDS / CABIN_TRIES) % CABIN_KINDS  # all kinds in turn: the big ones fit fewer shores
		var cb := cabin_boxes[kind]
		var pb := cabin_boxes[CABIN_KINDS + kind]
		var s := inner.position + Vector2(rng.randf(), rng.randf()) * inner.size
		var gap := rng.randf_range(3.0, 6.0)  # m of shore between the cabin's front and the water
		# Newton steps onto the lakes' shoreline (uncut: not a river's bank; height = WATER_LEVEL) along the slope.
		var grad := Vector2.ZERO
		for j in 6:
			grad = Vector2(uncut(s.x + 0.5, s.y) - uncut(s.x - 0.5, s.y), uncut(s.x, s.y + 0.5) - uncut(s.x, s.y - 0.5))
			if grad.length_squared() < 1e-4:
				break
			s -= (grad * (uncut(s.x, s.y) - WATER_LEVEL) / grad.length_squared()).limit_length(40.0)
		if absf(uncut(s.x, s.y) - WATER_LEVEL) > 0.05 or grad.length_squared() < 1e-4 or not inner.has_point(s):
			continue
		var f := -grad.normalized()  # downhill, towards the water: the cabin's and pier's +Z
		var r := Vector2(f.y, -f.x)  # their +X
		var at := func(o: Vector2, x: float, z: float) -> float:
			var q: Vector2 = o + r * x + f * z
			return height(q.x, q.y) - WATER_LEVEL
		var lake := func(x: float, z: float) -> float:  # the same from the shore, without the rivers
			var q: Vector2 = s + r * x + f * z
			return uncut(q.x, q.y) - WATER_LEVEL
		# Room for a pier, even where the lake is too small to get one: a gentle bank under its shore end,
		# its far corners over water deep enough for the posts, no land under the walkway.
		var ok: bool = lake.call(0.0, -1.0) < 0.35 and lake.call(pb.position.x, pb.end.z) < -0.5 \
			and lake.call(pb.end.x, pb.end.z) < -0.5
		var channel := false  # a river runs under it
		for z in range(0, ceili(pb.end.z) + 1):
			ok = ok and (z == 0 or z >= pb.end.z or lake.call(0.0, z) < 0.0)
			for x in [pb.position.x, 0.0, pb.end.x]:
				channel = channel or lake.call(x, z) - at.call(s, x, z) > 0.05
		# Cabin: every footprint corner dry, at most 0.4 m above the centre (the floor is ~0.5 m up) and
		# 0.75 m below it (posts, steps and stone go down further).
		var c := s - f * (cb.end.z + gap)
		var hc := height(c.x, c.y) - WATER_LEVEL
		for x in [cb.position.x, cb.end.x]:
			for z in [cb.position.z, cb.end.z]:
				var hq: float = at.call(c, x, z)
				ok = ok and hq > 0.35 and hq - hc < 0.4 and hc - hq < 0.75
		if not ok:
			continue
		var vg := Vector2i((c / VILLAGE_GRID).floor())
		var far := true  # from every village square (its houses reach ~35 m out)
		for dx in range(-1, 2):
			for dz in range(-1, 2):
				var v := village_site(vg + Vector2i(dx, dz))
				far = far and (v.is_empty() or v.centre.distance_to(c) > 70.0)
		var roads := _roads_near(c, 30.0)
		if not far or _near_line(c, roads, CABIN_CLEAR + ROAD_HALF) or _near_line(s, roads, CABIN_CLEAR + ROAD_HALF):
			continue
		var yaw := atan2(f.x, f.y)
		return {"kind": kind, "cabin": [Vector3(c.x, WATER_LEVEL + hc - 0.1, c.y), yaw],
			"pier": [Vector3(s.x, WATER_LEVEL, s.y), yaw] if not channel and large_lake(s + f * pb.end.z) else []}
	return {}


## Whether the lake at world x/z `p` covers more than PIER_LAKE m². Flood fill of the natural ground below
## the water (uncut: a river neither counts nor joins two lakes) on a LAKE_STEP m world lattice, over as
## soon as the area is passed. Memoised per lattice point; pure function of the seed, thread-safe.
func large_lake(p: Vector2) -> bool:
	var first := Vector2i((p / LAKE_STEP).round())
	return _memo(_lakes, first, _large_lake.bind(first))


func _large_lake(first: Vector2i) -> bool:
	if uncut(first.x * LAKE_STEP, first.y * LAKE_STEP) >= WATER_LEVEL:
		return false
	var seen := {first: true}
	var todo: Array[Vector2i] = [first]
	var area := 0.0
	while not todo.is_empty():
		var c: Vector2i = todo.pop_back()
		area += LAKE_STEP * LAKE_STEP
		if area > PIER_LAKE:
			return true
		for d in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
			var q: Vector2i = c + d
			if not seen.has(q):
				seen[q] = true
				if uncut(q.x * LAKE_STEP, q.y * LAKE_STEP) < WATER_LEVEL:
					todo.append(q)
	return false


## Roads (polylines) that may pass within `r` m of world x/z point `p`.
func _roads_near(p: Vector2, r: float) -> Array:
	var out := []
	var reach := ROAD_MAX + VILLAGE_GRID
	var lo := Vector2i(((p - Vector2.ONE * reach) / VILLAGE_GRID).floor())
	var hi := Vector2i(((p + Vector2.ONE * reach) / VILLAGE_GRID).floor())
	for gx in range(lo.x, hi.x + 1):
		for gz in range(lo.y, hi.y + 1):
			var g := Vector2i(gx, gz)
			var sa := village_site(g)
			if sa.is_empty():
				continue
			for d in LINK_OFFSETS:
				var sb := village_site(g + d)
				if d.x < 0 or (d.x == 0 and d.y < 0) or sb.is_empty():
					continue  # each pair once
				if road_bounds(sa.centre, sb.centre).grow(r).has_point(p):
					out.append(road(g, g + d))
	return out


## Landmark of the LANDMARK_GRID square `g`, or {} when no kind fits its terrain: {"kind": Landmark,
## "pos": world position (foot), "yaw", "name"}. Pure function of the seed, like village_site.
func landmark_site(g: Vector2i) -> Dictionary:
	return _memo(_landmarks, g, _landmark_site.bind(g))


func _landmark_site(g: Vector2i) -> Dictionary:
	var h := hash(Vector3i(noise.seed + 8, g.x, g.y))
	var inner := Rect2(Vector2(g) * LANDMARK_GRID, Vector2.ONE * LANDMARK_GRID).grow(-LANDMARK_MARGIN)
	var roads := _roads_near(inner.get_center(), LANDMARK_GRID * 0.75)
	var finders := [_tower_site, _windmill_site, _bridge_site, _chapel_site, _stones_site]  # Landmark order
	# A lake neck is rare enough to always get its bridge; the other kinds in a shuffled order per square.
	var order := [Landmark.TOWER, Landmark.WINDMILL, Landmark.CHAPEL, Landmark.STONES]
	order.sort_custom(func(a, b): return hash(h + a * 7919) < hash(h + b * 7919))
	for kind: int in [Landmark.BRIDGE] + order:
		var rng := RandomNumberGenerator.new()
		rng.seed = hash(h + kind)
		var site: Dictionary = finders[kind].call(inner, rng, roads)
		if site.is_empty():
			continue
		site.kind = kind
		var stem := _stem(hash(h + 12))
		match kind:
			Landmark.TOWER: site.name = "Tour " + _of(stem)
			Landmark.WINDMILL: site.name = "Moulin " + _of(village(site.village).name)
			Landmark.BRIDGE: site.name = "Pont " + _of(stem)
			Landmark.CHAPEL: site.name = "Chapelle Saint-" + SAINTS[(h >> 8) % SAINTS.size()]
			Landmark.STONES: site.name = "Pierres " + _of(stem)
		return site
	return {}


## Lowest (x) and highest (y) ground at `p` and at 8 points `r` m round it.
func _ground_range(p: Vector2, r: float) -> Vector2:
	var lo := height(p.x, p.y)
	var hi := lo
	for i in 8:
		var q := p + Vector2.from_angle(TAU * i / 8.0) * r
		var h := height(q.x, q.y)
		lo = minf(lo, h)
		hi = maxf(hi, h)
	return Vector2(lo, hi)


## Yaw turning a model's front (+Z) downhill at `p` (any yaw on flat ground).
func _downhill_yaw(p: Vector2) -> float:
	var f := Vector2(height(p.x - 2.0, p.y) - height(p.x + 2.0, p.y), height(p.x, p.y - 2.0) - height(p.x, p.y + 2.0))
	return atan2(f.x, f.y)


## True when nothing man-made is within `r` m of `p`: roads (from `roads`), cabins, and village centres
## within `gap` m.
func _landmark_clear(p: Vector2, r: float, roads: Array, gap: float) -> bool:
	if _near_line(p, roads, r + ROAD_HALF + 2.0):
		return false
	for gx in range(floori((p.x - gap) / VILLAGE_GRID), floori((p.x + gap) / VILLAGE_GRID) + 1):
		for gz in range(floori((p.y - gap) / VILLAGE_GRID), floori((p.y + gap) / VILLAGE_GRID) + 1):
			var v := village_site(Vector2i(gx, gz))
			if not v.is_empty() and v.centre.distance_to(p) < gap:
				return false
	var reach := r + CABIN_CLEAR + 20.0  # a pier reaches ~12 m from its origin
	for gx in range(floori((p.x - reach) / CABIN_GRID), floori((p.x + reach) / CABIN_GRID) + 1):
		for gz in range(floori((p.y - reach) / CABIN_GRID), floori((p.y + reach) / CABIN_GRID) + 1):
			var cs := cabin_site(Vector2i(gx, gz))
			if not cs.is_empty() and (Vector2(cs.cabin[0].x, cs.cabin[0].z).distance_to(p) < reach
					or not cs.pier.is_empty() and Vector2(cs.pier[0].x, cs.pier[0].z).distance_to(p) < reach):
				return false
	return true


## Ruined tower: on the highest ground of the square (hills or mountains), climbed to its local top,
## where the ground within 9 m stays close to the foot (its fallen blocks lie there).
func _tower_site(inner: Rect2, _rng: RandomNumberGenerator, roads: Array) -> Dictionary:
	var cands := []
	for i in 14:
		for j in 14:
			var p := inner.position + (Vector2(i, j) + Vector2.ONE * 0.5) / 14.0 * inner.size
			cands.append([bare(p.x, p.y), p])
	cands.sort()
	cands.reverse()
	for cand in cands.slice(0, 24):
		var p: Vector2 = cand[1]
		if cand[0] < 14.0 or hilliness(p.x, p.y) < 0.3:
			break
		for k in 8:  # climb in 6 m steps
			var top := p
			for d in 8:
				var q := p + Vector2.from_angle(TAU * d / 8.0) * 6.0
				if height(q.x, q.y) > height(top.x, top.y):
					top = q
			if top == p:
				break
			p = top
		# Foot at the lowest of its ring; the summit inside it may stand up to 3 m higher (the foot and the
		# wall stub go 3 m down, the ground inside a ruin is rubble anyway).
		var near := _ground_range(p, 4.5)
		var y := near.x - 0.2
		if not inner.has_point(p) or near.y - y > 3.0 or _ground_range(p, 7.2).x < y - 2.0 \
				or not _landmark_clear(p, LANDMARK_CLEAR[Landmark.TOWER], roads, VILLAGE_REACH + 12.0):
			continue
		# Fallen stones further out: rocks lying on the ground, tilted to it (added to full zones' rocks).
		var rubble := []  # [world position, yaw, rock kind, scale]
		var rr := RandomNumberGenerator.new()
		rr.seed = hash(Vector2i(roundi(p.x), roundi(p.y)))
		for i in 12:
			var q := p + Vector2.from_angle(rr.randf() * TAU) * rr.randf_range(5.8, 11.0)
			var yaw := rr.randf() * TAU
			var kind: int = [0, 1, 4, 1][rr.randi() % 4]  # boulder, slab, cluster
			var s := rr.randf_range(0.45, 0.85)
			if height(q.x, q.y) > WATER_LEVEL + 0.3:
				rubble.append([Vector3(q.x, height(q.x, q.y), q.y), yaw, kind, s])
		return {"pos": Vector3(p.x, y, p.y), "yaw": _downhill_yaw(p), "rubble": rubble}
	return {}


## Windmill: on the highest of a few flat dry meadow spots 80-130 m from a village (outside its
## clearing, off its roads), sails facing the village.
func _windmill_site(inner: Rect2, rng: RandomNumberGenerator, roads: Array) -> Dictionary:
	var best := {}
	var best_h := -INF
	for gx in range(floori((inner.position.x - 130.0) / VILLAGE_GRID), floori((inner.end.x + 130.0) / VILLAGE_GRID) + 1):
		for gz in range(floori((inner.position.y - 130.0) / VILLAGE_GRID), floori((inner.end.y + 130.0) / VILLAGE_GRID) + 1):
			var v := village_site(Vector2i(gx, gz))
			if v.is_empty():
				continue
			for i in 16:
				var p: Vector2 = v.centre + Vector2.from_angle(rng.randf() * TAU) * rng.randf_range(80.0, 130.0)
				var r := _ground_range(p, 4.0)
				var h := height(p.x, p.y)
				if not inner.has_point(p) or r.x < WATER_LEVEL + 1.0 or r.y - r.x > 0.9 or h <= best_h or forest(p.x, p.y) > LANDMARK_OPEN \
						or not _landmark_clear(p, LANDMARK_CLEAR[Landmark.WINDMILL], roads, VILLAGE_REACH + 9.0):
					continue
				var to_v: Vector2 = v.centre - p
				best = {"pos": Vector3(p.x, r.x - 0.1, p.y), "yaw": atan2(to_v.x, to_v.y), "village": Vector2i(gx, gz)}
				best_h = h
	return best


## Top of the bridge's deck `s` m from mid-span along its X (tools/make_landmarks.py deck()).
static func bridge_deck(s: float) -> float:
	if absf(s) <= 13.0:
		return 0.6 + 2.5 * (1.0 - (s / 13.0) ** 2)
	return 0.6 - 0.8 * (absf(s) - 13.0) / (BRIDGE_END - 13.0)


## Stone bridge across a lake neck: from a shoreline point, straight out across the water to the
## opposite bank within 28 m; its middle over water with water on both sides (a channel, not a bay),
## both ramps ending on the banks, the ground everywhere below the deck. Lakes only (uncut()): the
## rivers' bridges are where roads cross them (river_bridge), one there would lead nowhere.
func _bridge_site(inner: Rect2, rng: RandomNumberGenerator, roads: Array) -> Dictionary:
	for i in 96:
		var p := inner.position + Vector2(rng.randf(), rng.randf()) * inner.size
		var grad := Vector2.ZERO
		for j in 6:  # Newton steps onto the shoreline, as in _cabin_site
			grad = Vector2(uncut(p.x + 0.5, p.y) - uncut(p.x - 0.5, p.y), uncut(p.x, p.y + 0.5) - uncut(p.x, p.y - 0.5))
			if grad.length_squared() < 1e-4:
				break
			p -= (grad * (uncut(p.x, p.y) - WATER_LEVEL) / grad.length_squared()).limit_length(40.0)
		if absf(uncut(p.x, p.y) - WATER_LEVEL) > 0.1 or grad.length_squared() < 1e-4:
			continue
		var d := -grad.normalized()  # out over the water
		var b := 2.0
		while b < 28.0 and height(p.x + d.x * b, p.y + d.y * b) < WATER_LEVEL + 0.3:
			b += 2.0
		if b < 6.0 or b >= 28.0:
			continue
		# Stretched or squeezed along its length so the deck's ends (±13 m) rest ~2.5 m onto the banks.
		var c := p + d * (b / 2.0)
		var sx := snappedf(clampf((b / 2.0 + 2.5) / 13.0, 0.6, 1.2), 0.05)
		if not inner.has_point(c) or uncut(c.x, c.y) > WATER_LEVEL - 0.1:
			continue
		var site := _bridge_fit(c, d, sx)
		if not site.is_empty() and _landmark_clear(c, BRIDGE_END * sx + 2.0, roads, VILLAGE_REACH + BRIDGE_END):
			return site
	return {}


## The stone bridge centred on `c` over the water along the unit vector `d`, stretched by `sx`: {"pos",
## "yaw", "scale"}, or {} unless both its ramps meet the banks. `level`: height(), or bare().
func _bridge_fit(c: Vector2, d: Vector2, sx: float, level: Callable = height) -> Dictionary:
	var at := func(s: float, w: float) -> float:
		var q: Vector2 = c + d * s * sx + d.orthogonal() * w
		return level.call(q.x, q.y) - WATER_LEVEL
	if at.call(0.0, 0.0) > -0.1 or at.call(0.0, 6.0) > -0.1 or at.call(0.0, -6.0) > -0.1:
		return {}
	# Foot above the water (e): on the lower bank, raised until the deck clears the ground by 0.35 m.
	var e := minf(at.call(-14.5, 0.0), at.call(14.5, 0.0)) - 0.15
	for s in range(-12, 13, 2):
		for w in [-1.7, 0.0, 1.7]:
			e = maxf(e, at.call(s, w) - bridge_deck(s) + 0.35)
	# Ramps on the banks: at most 0.8 m above the ground, buried at most 0.4 m (parapets: 0.74 m).
	var ok: bool = e >= 0.0 and e < 2.0 and at.call(-13.5, 0.0) > 0.1 and at.call(13.5, 0.0) > 0.1
	for s in [-14.5, -13.0, 13.0, 14.5]:
		for w in [-1.6, 1.6]:
			var g: float = at.call(s, w) - e
			ok = ok and g > bridge_deck(s) - 0.8 and g < bridge_deck(s) + 0.4
	return {"pos": Vector3(c.x, WATER_LEVEL + e, c.y), "yaw": atan2(-d.y, d.x), "scale": sx} if ok else {}


## The landmark's transform (world): turned by its yaw, a bridge stretched along its X by its scale.
static func landmark_transform(ls: Dictionary) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, ls.yaw) * Basis.from_scale(Vector3(ls.get("scale", 1.0), 1.0, 1.0)), ls.pos)


## Trimesh of landmark `kind` stretched by `sx` along X (bridges; physics shapes can't take a
## non-uniform scale), made once per scale.
func _stretched_shape(kind: int, sx: float) -> Shape3D:
	var key := Vector2i(kind, roundi(sx * 100.0))
	if not _stretched.has(key):
		var faces: PackedVector3Array = (landmark_shapes[kind] as ConcavePolygonShape3D).get_faces()
		for i in faces.size():
			faces[i].x *= sx
		var shape := ConcavePolygonShape3D.new()
		shape.set_faces(faces)
		_stretched[key] = shape
	return _stretched[key]


## Isolated chapel: the highest of a few flat dry spots 250 m or more from every village, door downhill.
func _chapel_site(inner: Rect2, rng: RandomNumberGenerator, roads: Array) -> Dictionary:
	return _highest_flat(inner, rng, roads, Landmark.CHAPEL, 6.0, 1.0, 250.0)


## Standing stones: the highest of a few flat dry spots (the ring and its outlier, 9.5 m), away from villages.
func _stones_site(inner: Rect2, rng: RandomNumberGenerator, roads: Array) -> Dictionary:
	return _highest_flat(inner, rng, roads, Landmark.STONES, 9.5, 0.8, VILLAGE_REACH + 12.0)


## The highest of 40 random spots in `inner`, in a meadow, whose ground within `r` m is dry and varies
## by at most `dh` m, clear of roads, cabins and village centres within `gap` m. Front downhill.
func _highest_flat(inner: Rect2, rng: RandomNumberGenerator, roads: Array, kind: Landmark, r: float, dh: float, gap: float) -> Dictionary:
	var best := {}
	var best_h := -INF
	for i in 40:
		var p := inner.position + Vector2(rng.randf(), rng.randf()) * inner.size
		var h := bare(p.x, p.y)
		if h <= best_h or h < WATER_LEVEL + 1.5 or forest(p.x, p.y) > LANDMARK_OPEN:
			continue
		var g := _ground_range(p, r)
		if g.x < WATER_LEVEL + 1.0 or g.y - g.x > dh or not _landmark_clear(p, LANDMARK_CLEAR[kind], roads, gap):
			continue
		best = {"pos": Vector3(p.x, g.x - 0.1, p.y), "yaw": _downhill_yaw(p)}
		best_h = h
	return best


## Everything man-made touching zone `cell`: the roads/houses mask (per terrain vertex: FREE, CLEAR,
## ROAD), how far each vertex is past the edge of the nearest road or village square (m, < 0 on it, at most
## ROAD_FADE), the zone's houses per kind (zone-local transforms) and the houses near it. Thread-safe.
func layout(cell: Vector2i) -> Dictionary:
	var n := ZONE_SIZE + 1
	var half := ZONE_SIZE / 2.0
	var origin := Vector2(cell) * ZONE_SIZE
	var mask := PackedByteArray()
	mask.resize(n * n)
	var edge := PackedFloat32Array()
	edge.resize(n * n)
	edge.fill(ROAD_FADE)
	var houses := []
	for k in HOUSE_KINDS:
		houses.append([] as Array[Transform3D])
	var lamps: Array[Transform3D] = []
	var props := []  # per Prop
	for k in Prop.size():
		props.append([] as Array[Transform3D])
	var plants := []  # per flower kind
	for k in flowers.size():
		plants.append([] as Array[Transform3D])
	var cats := []  # per CatPose: [transforms, coat colours]
	for k in CatPose.size():
		cats.append([[] as Array[Transform3D], []])
	var features := []  # per FEATURE_FILES model
	for k in FEATURE_FILES.size():
		features.append([] as Array[Transform3D])
	var bridges := {}  # position -> river_bridge the roads cross here
	var near := []  # every house of the villages around, even across the edge: [world position, yaw, kind]
	var reach := half + ROAD_MAX + VILLAGE_GRID  # a road touching this zone starts within this range
	var lo := Vector2i(((origin - Vector2.ONE * reach) / VILLAGE_GRID).floor())
	var hi := Vector2i(((origin + Vector2.ONE * reach) / VILLAGE_GRID).floor())
	var rect := Rect2(origin - Vector2.ONE * (half + ROAD_HALF + 3.0), Vector2.ONE * (ZONE_SIZE + 2 * (ROAD_HALF + 3.0)))
	for gx in range(lo.x, hi.x + 1):
		for gz in range(lo.y, hi.y + 1):
			var g := Vector2i(gx, gz)
			var sa := village_site(g)
			if sa.is_empty():
				continue
			for d in LINK_OFFSETS:
				if d.x < 0 or (d.x == 0 and d.y < 0):
					continue  # each pair once
				var sb := village_site(g + d)
				if sb.is_empty():
					continue
				if not road_bounds(sa.centre, sb.centre).intersects(rect):
					continue  # can't reach this zone, skip before sampling the road
				var line := road(g, g + d)
				for b in road_bridges(g, g + d):
					if cell_of(b.pos) == cell:
						bridges[b.pos] = b  # once, however many roads share it
				for i in line.size() - 1:
					_mark_segment(mask, line[i] - origin, line[i + 1] - origin, ROAD_HALF, ROAD_HALF + 3.0, edge)
	for gx in range(lo.x, hi.x + 1):
		for gz in range(lo.y, hi.y + 1):
			var g := Vector2i(gx, gz)
			var site := village_site(g)  # its houses only once it is known to be near
			if site.is_empty() or (site.centre - origin).abs().x > half + VILLAGE_REACH or (site.centre - origin).abs().y > half + VILLAGE_REACH:
				continue
			var v := village(g)
			_mark_village(mask, v, origin, edge)
			near.append_array(v.houses)
			for hs in v.houses:
				var lp := Vector2(hs[0].x, hs[0].z) - origin
				_mark_segment(mask, lp, lp, 0.0, house_radius[hs[2]] + 1.0)
				if absf(lp.x) < half and absf(lp.y) < half:
					houses[hs[2]].append(Transform3D(Basis(Vector3.UP, hs[1]), Vector3(lp.x, hs[0].y, lp.y)))
			for lamp in v.lamps:
				var ll: Vector3 = lamp[0] - Vector3(origin.x, 0, origin.y)
				if absf(ll.x) < half and absf(ll.z) < half:
					lamps.append(Transform3D(Basis(Vector3.UP, lamp[1]), ll))
			for pr in v.props:
				var pl: Vector3 = pr[0] - Vector3(origin.x, 0, origin.y)
				if absf(pl.x) < half and absf(pl.z) < half:
					props[pr[2]].append(Transform3D(Basis(Vector3.UP, pr[1]), pl))
			for f in v.flowers:  # own data, so the CLEAR mask doesn't drop them
				var fl: Vector3 = f[0] - Vector3(origin.x, 0, origin.y)
				if absf(fl.x) < half and absf(fl.z) < half:
					plants[f[2]].append(Transform3D(Basis(Vector3.UP, f[1]).scaled(Vector3.ONE * f[3]), fl))
			for cat in v.cats:  # in the zone of its bench
				var bl: Vector3 = cat[0] - Vector3(origin.x, 0, origin.y)
				if absf(bl.x) < half and absf(bl.z) < half:
					var rot := Basis(Vector3.UP, cat[1])
					cats[cat[2]][0].append(Transform3D(rot, bl + rot * Vector3(cat[4], SEAT_TOP, SEAT_FRONT)))
					cats[cat[2]][1].append(cat_coats[cat[3]])
			for it in v.square:  # in the zone holding its origin
				if cell_of(it[0]) == cell:
					features[it[2]].append(Transform3D(Basis(Vector3.UP, it[1]), it[0] - Vector3(origin.x, 0, origin.y)))
	var cabins := []  # per cabin_meshes entry (cabins, then piers), zone-local; each in the zone holding its origin
	for k in CABIN_KINDS * 2:
		cabins.append([] as Array[Transform3D])
	var reach_c := half + 40.0  # a cabin's clearing reaches ~30 m from its origin
	for gx in range(floori((origin.x - reach_c) / CABIN_GRID), floori((origin.x + reach_c) / CABIN_GRID) + 1):
		for gz in range(floori((origin.y - reach_c) / CABIN_GRID), floori((origin.y + reach_c) / CABIN_GRID) + 1):
			var cs := cabin_site(Vector2i(gx, gz))
			if cs.is_empty():
				continue
			var a: Vector3 = cs.cabin[0]
			var b: Vector3 = a if cs.pier.is_empty() else cs.pier[0] + Basis(Vector3.UP, cs.pier[1]) * Vector3(0, 0, cabin_boxes[CABIN_KINDS + cs.kind].end.z)
			_mark_segment(mask, Vector2(a.x, a.z) - origin, Vector2(b.x, b.z) - origin, -1.0, CABIN_CLEAR)
			for j in 2:
				var it: Array = cs.cabin if j == 0 else cs.pier
				if not it.is_empty() and cell_of(it[0]) == cell:
					cabins[j * CABIN_KINDS + cs.kind].append(Transform3D(Basis(Vector3.UP, it[1]), it[0] - Vector3(origin.x, 0, origin.y)))
	var marks := []  # per landmark_meshes entry (the windmill's sails last), zone-local; in the zone holding the origin
	for k in landmark_meshes.size():
		marks.append([] as Array[Transform3D])
	for b: Dictionary in bridges.values():
		marks[Landmark.BRIDGE].append(landmark_transform(b).translated(-Vector3(origin.x, 0, origin.y)))
	var rubble := []  # per rock kind: the towers' fallen stones (full zones add them to their rocks)
	for k in ROCK_KINDS:
		rubble.append([] as Array[Transform3D])
	var reach_l := half + BRIDGE_END + 4.0  # the farthest a landmark's clearing reaches from its origin
	for gx in range(floori((origin.x - reach_l) / LANDMARK_GRID), floori((origin.x + reach_l) / LANDMARK_GRID) + 1):
		for gz in range(floori((origin.y - reach_l) / LANDMARK_GRID), floori((origin.y + reach_l) / LANDMARK_GRID) + 1):
			var ls := landmark_site(Vector2i(gx, gz))
			if ls.is_empty():
				continue
			var lp := Vector2(ls.pos.x, ls.pos.z) - origin
			var along: Vector2 = Vector2(cos(ls.yaw), -sin(ls.yaw)) * (BRIDGE_END * ls.scale if ls.kind == Landmark.BRIDGE else 0.0)
			_mark_segment(mask, lp - along, lp + along, -1.0, LANDMARK_CLEAR[ls.kind])
			if cell_of(ls.pos) == cell:
				var t := landmark_transform(ls).translated(-Vector3(origin.x, 0, origin.y))
				marks[ls.kind].append(t)
				if ls.kind == Landmark.WINDMILL:
					marks[Landmark.size()].append(t.translated_local(WINDMILL_HUB))
			for r in ls.get("rubble", []):
				if cell_of(r[0]) == cell:
					var tilt := Basis(Quaternion(Vector3.UP, _normal(r[0].x, r[0].z)))
					rubble[r[2]].append(Transform3D((tilt * Basis(Vector3.UP, r[1])).scaled(Vector3.ONE * r[3]), r[0] - Vector3(origin.x, 0, origin.y)))
	return {"mask": mask, "road_edge": edge, "houses": houses, "lamps": lamps, "props": props, "flowers": plants, "cats": cats, "near_houses": near,
		"cabins": cabins, "landmarks": marks, "features": features, "rubble": rubble, "life": life.zone_layout(cell, mask),
		"camps": camps.zone_layout(cell, mask)}


## Marks mask vertices within `road` of segment a-b (zone-local x/z) as ROAD, within `clear` as CLEAR,
## and lowers `edge` (if any) to their distance past the road's edge.
func _mark_segment(mask: PackedByteArray, a: Vector2, b: Vector2, road_r: float, clear_r: float, edge := PackedFloat32Array()) -> void:
	var n := ZONE_SIZE + 1
	var half := ZONE_SIZE / 2
	var x0 := maxi(floori(minf(a.x, b.x) - clear_r) + half, 0)
	var x1 := mini(ceili(maxf(a.x, b.x) + clear_r) + half, n - 1)
	var z0 := maxi(floori(minf(a.y, b.y) - clear_r) + half, 0)
	var z1 := mini(ceili(maxf(a.y, b.y) + clear_r) + half, n - 1)
	for z in range(z0, z1 + 1):
		for x in range(x0, x1 + 1):
			var p := Vector2(x - half, z - half)
			var d := p.distance_to(Geometry2D.get_closest_point_to_segment(p, a, b))
			var i := z * n + x
			if edge:
				edge[i] = minf(edge[i], d - road_r)
			if d <= road_r:
				mask[i] = ROAD
			elif d <= clear_r and mask[i] == FREE:
				mask[i] = CLEAR


## Marks village `v`'s dirt square (7 m) as ROAD and its clearing as CLEAR (zone-local mask, zone centre
## `origin`). The clearing's rim runs from house to house by angle, VILLAGE_EDGE past each roof, so the
## gaps between houses, the square's furniture and the doorsteps are all open ground; noise makes it
## wobble, and past it a share of the vertices growing over VILLAGE_FRINGE m stays FREE (world-hashed,
## so neighbouring zones agree): the woods thin in instead of stopping at a wall.
func _mark_village(mask: PackedByteArray, v: Dictionary, origin: Vector2, edge: PackedFloat32Array) -> void:
	var c: Vector2 = v.centre
	var floor_r := BENCH_RADIUS + 2.5 + VILLAGE_EDGE  # the bench flower clumps reach ~2.3 m past the benches
	var rim := []  # [angle, distance] of each house's farthest roof edge from the centre, sorted by angle
	for hs in v.houses:
		var d := Vector2(hs[0].x, hs[0].z) - c
		rim.append([d.angle(), maxf(d.length() + house_radius[hs[2]] + VILLAGE_EDGE, floor_r)])
	rim.sort()
	var reach: float = rim.reduce(func(m, e): return maxf(m, e[1]), floor_r) + VILLAGE_WOBBLE + VILLAGE_FRINGE
	var n := ZONE_SIZE + 1
	var half := ZONE_SIZE / 2
	var lc := c - origin
	for z in range(maxi(floori(lc.y - reach) + half, 0), mini(ceili(lc.y + reach) + half, n - 1) + 1):
		for x in range(maxi(floori(lc.x - reach) + half, 0), mini(ceili(lc.x + reach) + half, n - 1) + 1):
			var i := z * n + x
			var off := Vector2(x - half, z - half) - lc
			var d := off.length()
			edge[i] = minf(edge[i], d - SQUARE_R)
			if d <= SQUARE_R:
				mask[i] = ROAD
				continue
			if mask[i] != FREE or d > reach:
				continue
			var r := floor_r
			if not rim.is_empty():  # interpolate between the houses on either side of this angle
				var a := off.angle()
				var k := 0
				while k < rim.size() and rim[k][0] < a:
					k += 1
				var p: Array = rim[k - 1]  # k = 0 wraps to the last house
				var q: Array = rim[k % rim.size()]
				var span := wrapf(q[0] - p[0], 0.0, TAU)
				r = lerpf(p[1], q[1], wrapf(a - p[0], 0.0, TAU) / span if span > 0.0 else 0.0)
			if d < r - VILLAGE_WOBBLE:
				mask[i] = CLEAR
				continue
			var wx := x - half + origin.x
			var wz := z - half + origin.y
			var e := d - r - VILLAGE_WOBBLE * noise.get_noise_2d(wx * 8.0 - 11000.0, wz * 8.0)  # m past the rim
			if e < 0.0 or (e < VILLAGE_FRINGE and float(hash(Vector2i(roundi(wx), roundi(wz))) & 0xFFFF) / 65536.0 * VILLAGE_FRINGE > e):
				mask[i] = CLEAR


## True where the layout keeps the ground clear (zone-local x/z; empty mask = nothing blocked).
func _blocked(mask: PackedByteArray, lx: float, lz: float) -> bool:
	if mask.is_empty():
		return false
	var half := ZONE_SIZE / 2
	return mask[clampi(roundi(lz) + half, 0, ZONE_SIZE) * (ZONE_SIZE + 1) + clampi(roundi(lx) + half, 0, ZONE_SIZE)] != FREE


func rock_transforms(cell: Vector2i, mask := PackedByteArray()) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(Vector3i(noise.seed + 1, cell.x, cell.y))
	var half := ZONE_SIZE / 2.0
	var out := []
	for k in ROCK_KINDS:
		out.append([] as Array[Transform3D])
	for i in roundi(ROCK_ATTEMPTS * density):
		var lx := rng.randf_range(-half, half)
		var lz := rng.randf_range(-half, half)
		var keep := rng.randf()
		var kind := rng.randi() % ROCK_KINDS
		var s := rng.randf_range(0.6, 1.3)
		var rot := rng.randf() * TAU
		var wx := cell.x * ZONE_SIZE + lx
		var wz := cell.y * ZONE_SIZE + lz
		var h := height(wx, wz)
		if h < WATER_LEVEL + 0.3 or keep > 0.15 + 0.6 * hilliness(wx, wz) or _blocked(mask, lx, lz):
			continue
		var tilt := Basis(Quaternion(Vector3.UP, _normal(wx, wz)))
		out[kind].append(Transform3D((tilt * Basis(Vector3.UP, rot)).scaled(Vector3.ONE * s), Vector3(lx, h, lz)))
	return out


func cell_of(p: Vector3) -> Vector2i:
	return Vector2i(floori((p.x + ZONE_SIZE / 2.0) / ZONE_SIZE), floori((p.z + ZONE_SIZE / 2.0) / ZONE_SIZE))


## Horizontal distance from `p` to the nearest point of a cell's square (0 when inside).
func dist_to_cell(p: Vector3, cell: Vector2i) -> float:
	var d := (Vector2(p.x, p.z) - Vector2(cell) * ZONE_SIZE).abs() - Vector2.ONE * (ZONE_SIZE / 2.0)
	return d.max(Vector2.ZERO).length()


## The Detail the zone at `cell` should have, seen from `p` (with half a zone of hysteresis).
func wants_detail(p: Vector3, cell: Vector2i) -> Detail:
	var d := dist_to_cell(p, cell)
	var was: int = built[cell][1] if built.has(cell) else -1
	var pad := ZONE_SIZE * 0.5
	if d <= NEAR_DIST + (pad if was == Detail.FULL else 0.0):
		return Detail.FULL
	if d > COARSE_DIST - (pad if was == Detail.COARSE else 0.0):
		return Detail.COARSE
	return Detail.LIGHT


## The player can only walk on fully built zones (the others have no collision).
func is_solid(cell: Vector2i) -> bool:
	return built.has(cell) and built[cell][1] == Detail.FULL


func _outdated(p: Vector3, cell: Vector2i) -> bool:
	return not built.has(cell) or built[cell] != [density, wants_detail(p, cell)]


## Cells within view_dist of `p` that are not generated yet or need a rebuild (density or detail), nearest first.
func missing_cells_near(p: Vector3) -> Array[Vector2i]:
	var c := cell_of(p)
	var r := ceili(view_dist / ZONE_SIZE) + 1
	var out: Array[Vector2i] = []
	for dx in range(-r, r + 1):
		for dz in range(-r, r + 1):
			var cell := c + Vector2i(dx, dz)
			if not jobs.has(cell) and dist_to_cell(p, cell) <= view_dist and _outdated(p, cell):
				out.append(cell)
	out.sort_custom(func(a, b): return dist_to_cell(p, a) < dist_to_cell(p, b))
	return out


## Street lamp model: lamp_meshes[0] = pole and cap (dark metal), [1] = lantern (`lamp_glass`).
func _make_lamp() -> void:
	var metal := StandardMaterial3D.new()
	metal.resource_name = "metal"
	metal.albedo_color = seasons.colour("ink")
	metal.roughness = 0.6
	lamp_glass.albedo_color = seasons.colour("cream")
	lamp_glass.emission_enabled = true
	lamp_glass.emission = lamp_color
	lamp_glass.emission_energy_multiplier = 0.0  # set_lamps() turns it up at night
	# Bracket lamp: the lantern hangs from an arm, so the pole isn't under its own light (right below
	# the light, even a thin pole top throws a metre-wide disc of shadow on the ground).
	var pole := CylinderMesh.new()
	pole.top_radius = 0.05
	pole.bottom_radius = 0.08
	pole.height = LAMP_HEIGHT + 0.6
	pole.radial_segments = 6
	pole.rings = 1
	var arm := BoxMesh.new()
	arm.size = Vector3(LAMP_ARM + 0.1, 0.06, 0.06)
	var cap := CylinderMesh.new()
	cap.top_radius = 0.03
	cap.bottom_radius = 0.25
	cap.height = 0.2
	cap.radial_segments = 6
	cap.rings = 1
	var glass := BoxMesh.new()
	glass.size = Vector3(0.3, 0.4, 0.3)
	var top := LAMP_HEIGHT + 0.57
	# Two meshes: the post casts shadows, the lantern can't (its own light sits inside it).
	for part in [[[pole, Vector3(0, (LAMP_HEIGHT + 0.6) / 2.0, 0)], [arm, Vector3(LAMP_ARM / 2.0, top, 0)],
			[cap, Vector3(LAMP_ARM, LAMP_HEIGHT + 0.5, 0)]], [[glass, LAMP_LIGHT]]]:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for piece in part:
			st.append_from(piece[0], 0, Transform3D(Basis(), piece[1]))
		lamp_meshes.append(st.commit())
	lamp_meshes[0].surface_set_material(0, metal)
	lamp_meshes[1].surface_set_material(0, lamp_glass)
	lamp_shape.radius = 0.1
	lamp_shape.height = LAMP_HEIGHT + 0.6


## Village props (per Prop), base on the ground: benches (seat facing +Z, wooden boards on stone legs),
## with or without a two-board backrest, and a stone planter filled with soil up to PLANTER_TOP.
## Stone parts are sunk 0.1-0.15 m for uneven ground.
func _make_props() -> void:
	var mats := []
	for c in ["bark", "stone", "ink"]:  # wood, stone, soil
		var m := StandardMaterial3D.new()
		m.resource_name = {"bark": "bench", "stone": "trim", "ink": "soil"}[c]  # photo.gd's PARTS
		m.albedo_color = seasons.colour(c)
		m.roughness = 0.9
		mats.append(m)
	# [size, centre] of each box, metres
	var seat := [[Vector3(1.6, 0.06, 0.42), Vector3(0, 0.45, 0)]]
	var back := [[Vector3(1.6, 0.12, 0.03), Vector3(0, 0.66, -0.2)], [Vector3(1.6, 0.12, 0.03), Vector3(0, 0.84, -0.2)],
		[Vector3(0.06, 0.48, 0.05), Vector3(-0.6, 0.66, -0.24)], [Vector3(0.06, 0.48, 0.05), Vector3(0.6, 0.66, -0.24)]]
	var legs := [[Vector3(0.14, 0.57, 0.5), Vector3(-0.6, 0.135, -0.04)], [Vector3(0.14, 0.57, 0.5), Vector3(0.6, 0.135, -0.04)]]
	var planter := [[Vector3(1.3, PLANTER_TOP + 0.1, 0.6), Vector3(0, (PLANTER_TOP - 0.1) / 2.0, 0)]]
	var soil := [[Vector3(1.16, 0.02, 0.46), Vector3(0, PLANTER_TOP, 0)]]
	for parts in [[[seat + back, mats[0]], [legs, mats[1]]], [[seat, mats[0]], [legs, mats[1]]],  # Prop order
			[[planter, mats[1]], [soil, mats[2]]]]:
		var mesh: ArrayMesh = null
		for part in parts:
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			for b in part[0]:
				var box := BoxMesh.new()
				box.size = b[0]
				st.append_from(box, 0, Transform3D(Basis(), b[1]))
			st.set_material(part[1])
			mesh = st.commit(mesh)
		prop_meshes.append(mesh)
		var shape := BoxShape3D.new()
		shape.size = mesh.get_aabb().size
		prop_shapes.append(shape)
		prop_centres.append(mesh.get_aabb().get_center())


## Lanterns glow and their lights shine from dusk to dawn.
func set_lamps(on: bool) -> void:
	lamps_on = on
	lamp_glass.emission_energy_multiplier = 3.0 if on else 0.0
	for light in get_tree().get_nodes_in_group("lamp_light"):
		light.visible = on and not interiors.inside


func set_lamp_fade(on: bool) -> void:
	lamp_fade = on
	for light in get_tree().get_nodes_in_group("lamp_light"):
		light.distance_fade_enabled = on


func _process(_delta: float) -> void:
	var night: bool = daynight.sun_dir(daynight.time, daynight.DECLINATION[seasons.season]).y < LAMP_ON_SUN
	if night != lamps_on:
		set_lamps(night)
	var f := Engine.get_frames_per_second()
	# Triangles drawn by the camera pass (shadow passes excluded).
	var tris := get_viewport().get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE, Viewport.RENDER_INFO_PRIMITIVES_IN_FRAME)
	fps.text = "%d FPS · %.1f ms · %.2f M polygones" % [f, 1000.0 / maxf(f, 1.0), tris / 1e6]
	_update_place()
	_update_close()
	if is_instance_valid(veil) and veil.modulate.a == 1.0 and (Time.get_ticks_msec() > VEIL_MAX_WAIT * 1000.0 \
			or jobs.is_empty() and missing_cells_near(player.global_position).is_empty()):
		veil.modulate.a = 0.999  # started: not again next frame
		var t := create_tween()
		t.tween_property(veil, "modulate:a", 0.0, VEIL_FADE).set_trans(Tween.TRANS_SINE)
		t.tween_callback(veil.get_parent().queue_free)


## Top-centre title: the landmark within PLACE_DIST / 2 of the player, else the nearest village
## (name, particularity) within PLACE_DIST. Looked up again every 4 m walked.
func _update_place() -> void:
	var p := player.global_position
	if p.distance_to(_place_at) < 4.0:
		return
	_place_at = p
	var q := Vector2(p.x, p.z)
	# A landmark within PLACE_DIST / 2 (< LANDMARK_MARGIN) is always in the player's own square.
	var ls := landmark_site(Vector2i((q / LANDMARK_GRID).floor()))
	if not ls.is_empty() and Vector2(ls.pos.x, ls.pos.z).distance_to(q) < PLACE_DIST / 2.0:
		place.text = "%s\n%s" % [ls.name, LANDMARK_NAMES[ls.kind].to_lower()]
		return
	var text := ""
	var best := PLACE_DIST
	var vg := Vector2i((q / VILLAGE_GRID).floor())
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			var s := village_site(vg + Vector2i(dx, dz))
			if not s.is_empty() and s.centre.distance_to(q) < best:
				best = s.centre.distance_to(q)
				var v := village(vg + Vector2i(dx, dz))
				text = "%s\nvillage · %s" % [v.name, FEATURE_NAMES[v.feature]]
	place.text = text


func _physics_process(_delta: float) -> void:
	# Attach zones whose worker finished (node creation must happen on the main thread).
	for cell in jobs.keys():
		var job: Dictionary = jobs[cell]
		if WorkerThreadPool.is_task_completed(job.task):
			WorkerThreadPool.wait_for_task_completion(job.task)
			jobs.erase(cell)
			_attach_zone(job.data)
			_update_hud()
	# Start building the nearest missing zones.
	var p := player.global_position
	for cell in missing_cells_near(p):
		var detail := wants_detail(p, cell)
		if not threaded:  # no threads (web): one synchronous zone per frame
			if not erosion.warm(Vector2(cell) * ZONE_SIZE, ZONE_SIZE * 0.6):  # one simulation per frame first
				add_zone(cell, detail)
				_update_hud()
			break
		if jobs.size() >= MAX_JOBS:
			break
		var job := {"task": -1, "data": {}}
		job.task = WorkerThreadPool.add_task(func(): job.data = _build_zone(cell, detail))
		jobs[cell] = job


func _exit_tree() -> void:
	for job in jobs.values():
		WorkerThreadPool.wait_for_task_completion(job.task)


## Synchronous build + attach (startup, web and tests); skipped if already built that way.
func add_zone(cell: Vector2i, detail := Detail.FULL) -> void:
	if built.get(cell) != [density, detail]:
		_attach_zone(_build_zone(cell, detail))


## Heavy part, thread-safe: only reads the noise and returns plain data. See Detail for the levels.
func _build_zone(cell: Vector2i, detail := Detail.FULL) -> Dictionary:
	var dens := density  # read first: if it changes mid-build, the zone is tagged old and rebuilt
	var full := detail == Detail.FULL
	var res := COARSE_RES if detail == Detail.COARSE else 1  # metres between terrain vertices
	var origin := Vector2(cell) * ZONE_SIZE
	var cells := ZONE_SIZE / res
	var n := cells + 1
	var half := ZONE_SIZE / 2
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var heights := PackedFloat32Array()
	var lows := PackedFloat32Array()  # lowest ground of each COARSE_RES m square: what gfx.gd sees the water over
	lows.resize(LOW_SIDE * LOW_SIDE)
	lows.fill(INF)
	var min_h := INF
	var lay := layout(cell)
	var mask: PackedByteArray = lay.mask
	# Heights with a 1-vertex border, so normals reuse them instead of re-sampling the noise
	# (same formula as _normal, ~5x fewer noise calls).
	var g := n + 2
	var grid := PackedFloat32Array()
	grid.resize(g * g)
	for z in g:
		for x in g:
			grid[z * g + x] = height(origin.x + (x - 1) * res - half, origin.y + (z - 1) * res - half)
	for hs in lay.near_houses if res == 1 else []:  # the yards of the houses, edges included: neighbours agree
		var c := Vector2i(((Vector2(hs[0].x, hs[0].z) - origin) + Vector2.ONE * (half + 1)).round())
		for z in range(maxi(c.y - 15, 0), mini(c.y + 16, g)):
			for x in range(maxi(c.x - 15, 0), mini(c.x + 16, g)):
				grid[z * g + x] = interiors.levelled(grid[z * g + x], origin + Vector2(x - 1 - half, z - 1 - half), [hs])
	var mn := ZONE_SIZE + 1  # the layout mask is always 1 m
	for z in n:
		for x in n:
			var i := (z + 1) * g + x + 1
			var h := grid[i]
			var nrm := Vector3(grid[i - 1] - grid[i + 1], 2.0 * res, grid[i - g] - grid[i + g]).normalized()
			verts.append(Vector3(x * res - half, h, z * res - half))
			normals.append(nrm)
			var j := z * res * mn + x * res
			var c := road_color if mask[j] == ROAD and h > WATER_LEVEL + 0.1 else _ground_color(h, nrm.y)  # for the map
			c.a = 0.5 - lay.road_edge[j] / (2.0 * ROAD_FADE)  # for the terrain shader
			colors.append(c)
			heights.append(h)
			min_h = minf(min_h, h)
			var sq := z * res / COARSE_RES * LOW_SIDE + x * res / COARSE_RES
			lows[sq] = minf(lows[sq], h)
	var trees := tree_transforms(cell, mask)
	var rocks := rock_transforms(cell, mask) if full else []
	for k in rocks.size():
		rocks[k].append_array(lay.rubble[k])
	var bushes := bush_transforms(cell, mask) if full else []
	# Tree shade across zone edges (~1 ms): not worth it on the coarse 4 m grid, a kilometre away.
	var tree_shade := [trees, 2.8] if detail == Detail.COARSE else [trees + [_edge_trees(cell, mask)], 2.8, true]
	var uvs := _shading(cell, res, mask, [tree_shade, [bushes, 1.4], [rocks, 1.3]], lay.near_houses)

	var idx := PackedInt32Array()
	for z in cells:
		for x in cells:
			var i := z * n + x
			idx.append_array([i, i + 1, i + n, i + 1, i + n + 1, i + n])
	if detail == Detail.COARSE:
		# Skirts: each edge repeated SKIRT m lower and joined to it, so the 4 m edge never shows a gap
		# against a finer neighbour's 1 m edge (the terrain material is double-sided).
		for edge in [range(0, n), range(n * (n - 1), n * n), range(0, n * n, n), range(n - 1, n * n, n)]:
			var base := verts.size()
			for i: int in edge:
				verts.append(verts[i] - Vector3(0, SKIRT, 0))
				normals.append(normals[i])
				colors.append(colors[i])
				uvs.append(uvs[i])
			for k in n - 1:
				idx.append_array([edge[k], edge[k + 1], base + k, edge[k + 1], base + k + 1, base + k])

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = idx
	var flw := flower_transforms(cell, mask) if full else []
	for k in flw.size():
		flw[k].append_array(lay.flowers[k])  # village beds share the wild flowers' MultiMesh
	var merged := _merge_trees(trees, far_trees[FarLevel.SPECK if detail == Detail.COARSE else FarLevel.FAR])
	return {"cell": cell, "merged": merged, "density": dens, "detail": detail, "arrays": arrays, "heights": heights, "min_h": min_h, "lows": lows, "trees": trees,
		"rocks": rocks, "flowers": flw, "houses": lay.houses, "cabins": lay.cabins,
		"bushes": bushes, "landmarks": lay.landmarks, "features": lay.features,
		"lamps": lay.lamps if full else ([] as Array[Transform3D]), "props": lay.props if full else [],
		"cats": lay.cats if full else [], "life": lay.life if full else {}, "camps": lay.camps,
		"map": _map_tile(heights, colors, normals, trees, rocks, lay.houses + lay.cabins.slice(0, CABIN_KINDS), mask, res)}


## Top-down MAP_PX² image of a zone (1 px = 4 m): ground colours, hill shading, water, trees, rocks.
## `res`: metres between the given terrain samples (1, or COARSE_RES); `mask` is always 1 m.
func _map_tile(heights: PackedFloat32Array, colors: PackedColorArray, normals: PackedVector3Array, trees: Array, rocks: Array, houses := [], mask := PackedByteArray(), res := 1) -> Image:
	var n := ZONE_SIZE / res + 1
	var step := ZONE_SIZE / MAP_PX
	var light := Vector3(-1, 1.5, -1).normalized()  # from the north-west, like paper maps
	var tile := Image.create(MAP_PX, MAP_PX, false, Image.FORMAT_RGB8)
	for py in MAP_PX:
		for px in MAP_PX:
			var j := (py * n + px) * step / res
			var c := Color(0.2, 0.45, 0.7) if heights[j] < WATER_LEVEL else colors[j]
			tile.set_pixel(px, py, c * clampf(0.55 + 0.6 * normals[j].dot(light), 0.4, 1.2))
			if not mask.is_empty() and _block_has_road(mask, px * step, py * step, step):
				tile.set_pixel(px, py, Color(0.48, 0.35, 0.2))  # whole road, not just sampled vertices
	for group in [[trees, Color(0.08, 0.25, 0.1), 1], [rocks, Color(0.6, 0.6, 0.6), 1], [houses, Color(0.6, 0.18, 0.12), 2]]:
		for list in group[0]:
			for t: Transform3D in list:
				var p := Vector2i((Vector2(t.origin.x, t.origin.z) + Vector2.ONE * (ZONE_SIZE / 2.0)) / step)
				tile.fill_rect(Rect2i(p.clampi(0, MAP_PX - group[2]), Vector2i.ONE * group[2]), group[1])
	return tile


static func _block_has_road(mask: PackedByteArray, x0: int, z0: int, size: int) -> bool:
	var n := ZONE_SIZE + 1
	for z in range(z0, z0 + size):
		for x in range(x0, x0 + size):
			if mask[z * n + x] == ROAD:
				return true
	return false


## The water of a FULL zone: the terrain's own grid, flat, with the ground's height for water.gd to calm the
## waves by the shore.
func _water_mesh(d: Dictionary) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = water_grid
	arrays[Mesh.ARRAY_CUSTOM0] = d.heights
	arrays[Mesh.ARRAY_INDEX] = d.arrays[Mesh.ARRAY_INDEX]
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, Mesh.ARRAY_CUSTOM_R_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	mesh.surface_set_material(0, water_mat)
	return mesh


## Light part, main thread: turn built data into nodes.
func _attach_zone(d: Dictionary) -> void:
	var cell: Vector2i = d.cell
	var n := ZONE_SIZE + 1
	var zone := Node3D.new()
	zone.name = "Zone_%d_%d" % [cell.x, cell.y]
	zone.position = Vector3(cell.x, 0, cell.y) * ZONE_SIZE
	map_tiles[cell] = d.map
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, d.arrays)
	mesh.surface_set_material(0, terrain_mat)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	zone.add_child(mi)

	var body: StaticBody3D = null  # light and coarse (far) zones have no collision at all
	if d.detail == Detail.FULL:
		var shape := HeightMapShape3D.new()
		shape.map_width = n
		shape.map_depth = n
		shape.map_data = d.heights
		var cs := CollisionShape3D.new()
		cs.shape = shape
		body = StaticBody3D.new()
		body.add_child(cs)
		zone.add_child(body)

	var all_trees: Array = d.trees
	for model in all_trees.size():
		var trees: Array[Transform3D] = all_trees[model]
		if trees.is_empty():
			continue
		for t in trees if body else []:  # trunk collision only; crowns are above head height
			var tcs := CollisionShape3D.new()
			tcs.shape = trunk_shape
			tcs.position = t.origin + Vector3.UP
			body.add_child(tcs)

	if d.merged:
		var forest := MeshInstance3D.new()
		forest.mesh = ArrayMesh.new()
		forest.mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, d.merged)
		forest.mesh.surface_set_material(0, seasons.forest_material())
		forest.set_meta("forest", all_trees)  # seasons.gd colours them from these
		seasons.tint_forest(forest, zone.position)
		zone.add_child(forest)

	var all_bushes: Array = d.bushes  # no collision: the player walks through them
	for model in all_bushes.size():
		var list: Array[Transform3D] = all_bushes[model]
		if list.is_empty():
			continue
		var tints := PackedColorArray()
		for t in list:
			tints.append(seasons.leaf_color(BUSH_LEAVES[model / BUSH_VARIANTS], zone.position + t.origin))
		var mmi := _multimesh(bush_meshes[model], list, tints)
		mmi.set_meta("bushes", list)  # seasons.gd recolours them like trees
		zone.add_child(mmi)

	var all_rocks: Array = d.rocks
	for kind in all_rocks.size():
		var rocks: Array[Transform3D] = all_rocks[kind]
		if rocks.is_empty():
			continue
		zone.add_child(_multimesh(rock_meshes[kind], rocks))
		if rock_shapes[kind]:
			for t in rocks:
				var rcs := CollisionShape3D.new()
				rcs.shape = rock_shapes[kind]
				rcs.transform = t  # uniform scale only, which Godot supports on shapes
				body.add_child(rcs)

	var all_houses: Array = d.houses
	var doors := {}  # interiors.key() -> [MultiMesh, instance, its transform, its collision]: what an open house hides
	for kind in all_houses.size():
		var list: Array[Transform3D] = all_houses[kind]
		if list.is_empty():
			continue
		var hmm := _multimesh(house_meshes[kind], list, PackedColorArray(), life.house_dice(zone.position, list))
		zone.add_child(hmm)
		for i in list.size():
			var hcs: CollisionShape3D = null
			if body:
				hcs = CollisionShape3D.new()
				hcs.shape = house_shapes[kind]
				hcs.transform = list[i] * Transform3D(Basis(), house_centres[kind])
				body.add_child(hcs)
				interiors.add_steps(body, list[i], kind)
			doors[interiors.key(zone.position + list[i].origin)] = [hmm.multimesh, i, list[i], hcs]
	zone.set_meta(&"houses", doors)
	life.attach(zone, d, body)  # chimney smoke; laundry, forges and flocks in full zones
	camps.attach(zone, d, body)  # flames and smoke; the camp, its collision and light in full zones

	var all_cabins: Array = d.cabins  # cabins, then piers (collision: their trimesh)
	for k in all_cabins.size():
		var list: Array[Transform3D] = all_cabins[k]
		if list.is_empty():
			continue
		zone.add_child(_multimesh(cabin_meshes[k], list))
		if k >= CABIN_KINDS:
			var feet := _multimesh(pier_feet[k - CABIN_KINDS], list)
			feet.layers = gfx.WATER_LAYER  # the mirror camera, under water too, would see them in front of the reflections
			zone.add_child(feet)
		for t in list if body else []:
			var ccs := CollisionShape3D.new()
			ccs.shape = cabin_shapes[k]
			ccs.transform = t
			body.add_child(ccs)

	# Landmarks and the squares' features: every detail level (seen from afar), trimesh collision in
	# full zones; the sails turn in their shader and have none.
	for group in [[d.landmarks, landmark_meshes, landmark_shapes], [d.features, feature_meshes, feature_shapes]]:
		for k in group[0].size():
			var list: Array[Transform3D] = group[0][k]
			if list.is_empty():
				continue
			zone.add_child(_multimesh(group[1][k], list))
			for t in list if body and k < group[2].size() else []:
				var lcs := CollisionShape3D.new()
				var sx := t.basis.x.length()  # bridges are stretched along X
				lcs.shape = group[2][k] if is_equal_approx(sx, 1.0) else _stretched_shape(k, sx)
				lcs.transform = t.orthonormalized()
				body.add_child(lcs)

	var lamps: Array[Transform3D] = d.lamps
	if not lamps.is_empty():
		zone.add_child(_multimesh(lamp_meshes[0], lamps))
		var lanterns := _multimesh(lamp_meshes[1], lamps)
		lanterns.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		zone.add_child(lanterns)
		for t in lamps:
			var light := OmniLight3D.new()
			light.position = t * LAMP_LIGHT
			light.light_color = lamp_color
			light.light_energy = 1.6
			light.omni_range = 11.0
			light.omni_attenuation = 1.4
			# Shadows on houses, trees, posts and the player; only near the camera (cube maps cost
			# six renders each), and the whole light fades out past where its pool is a speck.
			light.shadow_enabled = true
			light.distance_fade_enabled = lamp_fade
			light.distance_fade_begin = 80.0
			light.distance_fade_length = 20.0
			light.distance_fade_shadow = LAMP_SHADOW_DIST
			light.visible = lamps_on and not interiors.inside
			light.add_to_group("lamp_light")
			zone.add_child(light)
			var lcs := CollisionShape3D.new()
			lcs.shape = lamp_shape
			lcs.position = t.origin + Vector3.UP * ((LAMP_HEIGHT + 0.6) / 2.0)
			body.add_child(lcs)  # lamps only exist in full zones, which have a body

	var all_props: Array = d.props  # full zones only, like the lamps
	for kind in all_props.size():
		var list: Array[Transform3D] = all_props[kind]
		if list.is_empty():
			continue
		zone.add_child(_multimesh(prop_meshes[kind], list))
		for t in list:
			var pcs := CollisionShape3D.new()
			pcs.shape = prop_shapes[kind]
			pcs.transform = t * Transform3D(Basis(), prop_centres[kind])
			body.add_child(pcs)

	var all_cats: Array = d.cats  # full zones only, on the benches; no collision (the bench has it)
	for pose in all_cats.size():
		if not all_cats[pose][0].is_empty():
			zone.add_child(_multimesh(cat_meshes[pose], all_cats[pose][0], PackedColorArray(all_cats[pose][1])))

	var all_flowers: Array = d.flowers
	for kind in all_flowers.size():
		var list: Array[Transform3D] = all_flowers[kind]
		if not list.is_empty():
			var mmi := _multimesh(flowers[kind].mesh, list)
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF  # hundreds of tiny plants
			zone.add_child(mmi)

	zone.set_meta(&"lows", d.lows)
	if d.min_h < WATER_LEVEL:
		zone.set_meta(&"wet", true)
		var water := MeshInstance3D.new()
		water.mesh = _water_mesh(d) if d.detail == Detail.FULL else water_far
		water.extra_cull_margin = 1.0  # the waves
		water.position.y = WATER_LEVEL
		water.layers = gfx.WATER_LAYER
		water.add_to_group(&"water")
		zone.add_child(water)

	if zones.has(cell):  # rebuilt (density or detail): the old zone stays until this one is ready
		zones[cell].free()
	built[cell] = [d.density, d.detail]
	zone_trees[cell] = d.trees
	zones[cell] = zone
	_plant_trees(cell)
	add_child(zone)
	interiors.zone_attached(cell)


## O: more or fewer trees, rocks and flowers. Loaded zones are rebuilt in the background, nearest first.
func set_density(d: float) -> void:
	density = d  # every built zone is now outdated (see _outdated)
	_update_hud()


## P: how far zones are generated and the fog ends (the fog start keeps each season's proportion).
func set_view_dist(d: float) -> void:
	view_dist = d
	seasons.env.fog_depth_end = d
	seasons.base.fog = d * FOG_START
	seasons.set_season(seasons.season)  # re-derives the season's fog start and re-applies the hour
	for cam in [player.camera, player.tp_cam]:
		cam.far = d + 50.0
	_update_hud()


func _unhandled_input(e: InputEvent) -> void:
	if e is InputEventKey:
		var dir := -1 if e.shift_pressed else 1
		if e.is_action_pressed(&"density"):
			set_density(_step(density, DENSITY_STEP * dir, DENSITY_STEP, DENSITY_MAX))
		elif e.is_action_pressed(&"view_distance"):
			set_view_dist(_step(view_dist, VIEW_STEP * dir, VIEW_DIST, VIEW_MAX))


## `v + step`, wrapped into [lo, hi] (past one end → the other end).
static func _step(v: float, step: float, lo: float, hi: float) -> float:
	var n := snappedf(v + step, absf(step))
	return lo if n > hi + 0.001 else (hi if n < lo - 0.001 else n)


## One draw call for every instance of `mesh` in a zone; `colors` (optional) tints each instance,
## `custom` (optional) is its INSTANCE_CUSTOM in shaders.
func _multimesh(mesh: Mesh, transforms: Array[Transform3D], colors := PackedColorArray(), custom := PackedColorArray()) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	# Compatibility reads custom data without colours as a black instance colour: white ones go with it.
	mm.use_colors = not colors.is_empty() or not custom.is_empty()
	mm.use_custom_data = not custom.is_empty()
	mm.mesh = mesh
	mm.instance_count = transforms.size()
	for i in transforms.size():
		mm.set_instance_transform(i, transforms[i])
		if mm.use_colors:
			mm.set_instance_color(i, colors[i] if not colors.is_empty() else Color.WHITE)
		if mm.use_custom_data:
			mm.set_instance_custom_data(i, custom[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	return mmi


## Leaves (surface 1) get their own material, recoloured by seasons.gd; COLOR = baked shading ×
## MultiMesh instance colour (sRGB). Bark keeps its colour.
func _tintable_leaves(mesh: ArrayMesh) -> ArrayMesh:
	mesh.surface_set_material(1, mesh.surface_get_material(1).duplicate())
	return mesh


## Index in `species` of a tree mesh of any level, -1 for any other mesh.
func tree_model(mesh: Mesh) -> int:
	for meshes: Array in tree_levels:
		if mesh in meshes:
			return meshes.find(mesh)
	return -1


func set_tree_level(level: TreeLevel) -> void:
	if level == tree_level:
		return
	tree_level = level
	for cell: Vector2i in close_cells.keys():
		_plant_trees(cell)
	tree_level_changed.emit()


## (Re)makes the trees of a zone that stand within CLOSE_DIST of `_close_at`, one MultiMesh per model and
## level; the forest's shader leaves the same ones out of the zone's merged trees.
func _plant_trees(cell: Vector2i) -> void:
	var zone: Node3D = zones[cell]
	var forest: MeshInstance3D = null
	for node in zone.get_children():
		if node.has_meta("trees"):
			node.free()
		elif node.has_meta("forest"):
			forest = node
	if not forest:
		return
	var at := Vector2(_close_at.x - zone.position.x, _close_at.z - zone.position.z)
	var near := dist_to_cell(_close_at, cell) <= CLOSE_DIST
	var mat: ShaderMaterial = forest.mesh.surface_get_material(0)
	mat.set_shader_parameter("close_at", at)
	mat.set_shader_parameter("close_dist", CLOSE_DIST if near else -1.0)
	close_cells.erase(cell)
	if not near:
		return
	close_cells[cell] = true
	for model in zone_trees[cell].size():
		var by_level := {}
		for t: Transform3D in zone_trees[cell][model]:
			var d := at.distance_to(Vector2(t.origin.x, t.origin.z))
			if d > CLOSE_DIST:
				continue
			var level := mini(tree_level, TreeLevel.NORMAL) if d > DENSE_DIST else tree_level
			if not by_level.has(level):
				by_level[level] = [] as Array[Transform3D]
			by_level[level].append(t)
		for level: int in by_level:
			var trees: Array[Transform3D] = by_level[level]
			var tints := PackedColorArray()
			for t in trees:
				tints.append(seasons.leaf_color(model / TREE_VARIANTS, zone.position + t.origin))
			var mmi := _multimesh(tree_levels[level][model], trees, tints)
			mmi.set_meta("trees", trees)  # seasons.gd rebuilds the leaf colours from these
			zone.add_child(mmi)


## The trees shown as models follow the player, every CLOSE_STEP m.
func _update_close() -> void:
	var p := player.global_position
	if Vector2(p.x - _close_at.x, p.z - _close_at.z).length() < CLOSE_STEP:
		return
	_close_at = p
	var cells := close_cells.duplicate()
	for x in range(-1, 2):
		for z in range(-1, 2):
			var cell := cell_of(p) + Vector2i(x, z)
			if zones.has(cell) and dist_to_cell(p, cell) <= CLOSE_DIST:
				cells[cell] = true
	for cell: Vector2i in cells:
		_plant_trees(cell)


## A distant tree's bark and leaves as one surface: [vertices, normals, colours, indices]. Colour: the baked
## shading, times the bark's colour where alpha is 0; the leaves' colour comes per tree (seasons.gd FOREST_SHADER).
func _far_arrays(mesh: ArrayMesh) -> Array:
	var out := [PackedVector3Array(), PackedVector3Array(), PackedColorArray(), PackedInt32Array()]
	for s in mesh.get_surface_count():
		var a := mesh.surface_get_arrays(s)
		var bark: Color = mesh.surface_get_material(s).albedo_color if s == 0 else Color.WHITE
		for i: int in a[Mesh.ARRAY_INDEX]:
			out[3].append(out[0].size() + i)
		out[0].append_array(a[Mesh.ARRAY_VERTEX])
		out[1].append_array(a[Mesh.ARRAY_NORMAL])
		for c: Color in a[Mesh.ARRAY_COLOR]:
			out[2].append(Color(c.r * bark.r, c.g * bark.g, c.b * bark.b, float(s)))
	return out


## All the trees of a zone as one surface (thread-safe), from the arrays of one FarLevel; [] without trees.
## UV: the foot of the vertex's tree (x, z); UV2: its rank among the zone's trees, then the foot's y.
func _merge_trees(trees: Array, models: Array) -> Array:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var feet := PackedVector2Array()
	var ranks := PackedVector2Array()
	var idx := PackedInt32Array()
	var foot := PackedVector2Array()
	var rank := PackedVector2Array()
	var n := 0
	for model in trees.size():
		var part: Array = models[model]
		foot.resize(part[0].size())
		rank.resize(part[0].size())
		for t: Transform3D in trees[model]:
			var base := verts.size()
			for i: int in part[3]:
				idx.append(base + i)
			verts.append_array(t * (part[0] as PackedVector3Array))
			normals.append_array(Transform3D(t.basis.orthonormalized(), Vector3.ZERO) * (part[1] as PackedVector3Array))
			colors.append_array(part[2])
			foot.fill(Vector2(t.origin.x, t.origin.z))
			feet.append_array(foot)
			rank.fill(Vector2(n, t.origin.y))
			ranks.append_array(rank)
			n += 1
	if n == 0:
		return []
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_TEX_UV] = feet
	arrays[Mesh.ARRAY_TEX_UV2] = ranks
	arrays[Mesh.ARRAY_INDEX] = idx
	return arrays


## Slight per-tree leaf colour shift: brightness ±15 %, yellower or bluer. Deterministic from position.
func leaf_tint(p: Vector3) -> Color:
	var h := hash(Vector2i(roundi(p.x * 10.0), roundi(p.z * 10.0)))
	var b := 0.85 + 0.3 * float(h & 0xFF) / 255.0
	var w := -0.08 + 0.18 * float((h >> 8) & 0xFF) / 255.0
	return Color(b * (1.0 + w), b, b * (1.0 - w))


## The ground's material away from roads, as its summer colour: for the map. seasons.TERRAIN_SHADER draws
## the same limits, softened.
func _ground_color(h: float, up: float) -> Color:
	if h < WATER_LEVEL + BEACH:
		return ground[0]  # sand / lakebed
	if up < CLIFF:
		return ground[1]  # steep = rock
	if h > SNOW_LINE:
		return ground[2]  # peaks
	return ground[3]  # grass


## The 8 neighbouring zones' trees whose contact shade reaches into `cell` (zone-local coords), so
## a tree's shade carries on across the edge. Their own layout masks aren't built (too slow): the
## zone's mask at the nearest edge point stands in for them.
## ponytail: may differ where a road or village clearing crosses the edge right there (a stray or
## missing half shade); build the neighbours' masks if that ever shows.
func _edge_trees(cell: Vector2i, mask: PackedByteArray) -> Array[Transform3D]:
	var r := 2.8 * 1.4  # largest tree shade (_build_zone's radius × the largest tree scale)
	var origin := Vector2(cell) * ZONE_SIZE
	var only := Rect2(origin - Vector2.ONE * (ZONE_SIZE / 2.0 + r), Vector2.ONE * (ZONE_SIZE + 2.0 * r))
	var out: Array[Transform3D] = []
	for d in [Vector2i(-1, -1), Vector2i(0, -1), Vector2i(1, -1), Vector2i(-1, 0), Vector2i(1, 0), Vector2i(-1, 1), Vector2i(0, 1), Vector2i(1, 1)]:
		var shift := Vector3(d.x, 0, d.y) * ZONE_SIZE
		for list in tree_transforms(cell + d, PackedByteArray(), only):
			for t: Transform3D in list:
				var l := t.translated(shift)
				if not _blocked(mask, l.origin.x, l.origin.z):
					out.append(l)
	return out


## Baked terrain shading per vertex (`res` m grid), read by seasons.TERRAIN_SHADER as UV:
## x = meadow patch (-1 deep green dip .. 1 light yellow-green patch), y = light multiplier: hollows
## and slope feet darker, crests lighter, forest floor darker, and a soft contact shade round each of
## `objects` ([per-model transform lists, radius m at scale 1]) and `houses` (layout's near_houses).
## The broad terms are sampled on a SHADE_STEP m lattice in world coordinates and interpolated, so
## every detail level gets the same values at shared points. Deterministic, thread-safe.
func _shading(cell: Vector2i, res: int, mask: PackedByteArray, objects: Array, houses: Array) -> PackedVector2Array:
	var origin := Vector2(cell) * ZONE_SIZE
	var half := ZONE_SIZE / 2
	var m := ZONE_SIZE / SHADE_STEP + 1
	var b := HOLLOW_R / SHADE_STEP
	var g := m + 2 * b
	var lh := PackedFloat32Array()  # lattice heights with a HOLLOW_R border
	lh.resize(g * g)
	for z in g:
		for x in g:
			lh[z * g + x] = height(origin.x + (x - b) * SHADE_STEP - half, origin.y + (z - b) * SHADE_STEP - half)
	var light := PackedFloat32Array()
	var patch := PackedFloat32Array()
	for z in m:
		for x in m:
			var wx := origin.x + x * SHADE_STEP - half
			var wz := origin.y + z * SHADE_STEP - half
			var i := (z + b) * g + x + b
			var around := 0.0  # mean height of the 8 points HOLLOW_R away (square ring)
			for d in [-b, b]:
				around += lh[i + d] + lh[i + d * g] + lh[i + d * (g + 1)] + lh[i + d * (g - 1)]
			var hollow := around / 8.0 - lh[i]  # > 0 in a hollow or at the foot of a slope, < 0 on a crest
			var l := 1.0 - HOLLOW_DARK * smoothstep(0.0, 1.5, hollow) + CREST_LIGHT * smoothstep(0.0, 1.5, -hollow)
			var f := 0.0  # forest floor: where trees grow (tree_transforms' tests, bar the slope), and its fringe
			if lh[i] > WATER_LEVEL + 2.0 and lh[i] < TREE_LINE and mask[z * SHADE_STEP * (ZONE_SIZE + 1) + x * SHADE_STEP] == FREE:
				f = smoothstep(-FOREST_FRINGE, 0.3, forest(wx, wz))
			light.append(l * (1.0 - FOREST_DARK * f))
			# Meadow patches ~120 m wide, broken up by smaller ones (~30 m); deep green under the trees.
			var p := noise.get_noise_2d(wx * 2.0 + 9000.0, wz * 2.0) * 1.6 + noise.get_noise_2d(wx * 8.0 - 3000.0, wz * 8.0) * 1.0
			patch.append(lerpf(clampf(p, -1.0, 1.0), -1.0, 0.85 * f))
	var n := ZONE_SIZE / res + 1
	var contact := PackedFloat32Array()
	contact.resize(n * n)
	contact.fill(1.0)
	for group in objects:  # [lists, radius, true when the neighbours' objects near the edge are included]
		var across: bool = group.size() > 2 and group[2]
		for list in group[0]:
			for t: Transform3D in list:
				var r: float = group[1] * t.basis.x.length()
				# Bushes and rocks only exist in FULL zones: no shade crossing the edge (half a blob would
				# show against a LIGHT neighbour). Trees exist at every level: see _edge_trees.
				if not across and (absf(t.origin.x) > half - r or absf(t.origin.z) > half - r):
					continue
				var c := Vector2(t.origin.x, t.origin.z)
				for z in range(maxi(ceili((c.y - r + half) / res), 0), mini(floori((c.y + r + half) / res), n - 1) + 1):
					for x in range(maxi(ceili((c.x - r + half) / res), 0), mini(floori((c.x + r + half) / res), n - 1) + 1):
						var d2 := Vector2(x * res - half, z * res - half).distance_squared_to(c) / (r * r)
						if d2 < 1.0:
							contact[z * n + x] *= 1.0 - CONTACT * (1.0 - d2) * (1.0 - d2)
	for hs in houses:  # from the walls, balconies and porch (house_low) out to HOUSE_SHADE m
		var low: Rect2 = house_low[hs[2]]
		var rot := Basis(Vector3.UP, -hs[1])
		var c := Vector2(hs[0].x, hs[0].z) - origin
		var r: float = house_radius[hs[2]] + HOUSE_SHADE
		for z in range(maxi(ceili((c.y - r + half) / res), 0), mini(floori((c.y + r + half) / res), n - 1) + 1):
			for x in range(maxi(ceili((c.x - r + half) / res), 0), mini(floori((c.x + r + half) / res), n - 1) + 1):
				var l: Vector3 = rot * Vector3(x * res - half - c.x, 0, z * res - half - c.y)
				var q := Vector2(l.x, l.z)
				var d := 1.0 - minf(q.distance_to(q.clamp(low.position, low.end)) / HOUSE_SHADE, 1.0)
				contact[z * n + x] *= 1.0 - CONTACT * d * d
	var uvs := PackedVector2Array()
	var k := SHADE_STEP / res
	for z in n:
		var z0 := mini(z / k, m - 2)
		var fz := float(z - z0 * k) / k
		for x in n:
			var x0 := mini(x / k, m - 2)
			var fx := float(x - x0 * k) / k
			var i := z0 * m + x0
			var p := lerpf(lerpf(patch[i], patch[i + 1], fx), lerpf(patch[i + m], patch[i + m + 1], fx), fz)
			var l := lerpf(lerpf(light[i], light[i + 1], fx), lerpf(light[i + m], light[i + m + 1], fx), fz)
			uvs.append(Vector2(p, maxf(l * contact[z * n + x], SHADE_MIN)))
	return uvs


func _update_hud() -> void:
	hud.text = "Zones : %d · Saison : %s · Heure : %s · Objets ×%s · Portée : %d m\n%s" % [
		zones.size(), seasons.NAMES[seasons.season], daynight.clock(), density, view_dist, weather.label if weather else ""]


## ProceduralSkyMaterial's sky (same curves, same property names, so callers set colours as before),
## except that the sun/moon glow also lights the ground half — seen from a summit past the end of the
## terrain, below the horizon — and never darkens the sky (a dim low sun or moon used to paint a dark
## blob on the bright dusk haze).
class SkyMaterial extends ShaderMaterial:
	const PARAMS := ["sky_top_color", "sky_horizon_color", "ground_horizon_color", "ground_bottom_color",
		"sky_cover", "sky_cover_modulate"]
	const CODE := """
shader_type sky;
uniform vec3 sky_top_color : source_color;
uniform vec3 sky_horizon_color : source_color;
uniform vec3 ground_horizon_color : source_color;
uniform vec3 ground_bottom_color : source_color;
uniform sampler2D sky_cover : filter_linear, source_color, hint_default_black;
uniform vec4 sky_cover_modulate : source_color = vec4(1.0);
uniform float hdr = 0.0;  // 0..1 (gfx.gd): light scattered around the sun, and a disc far brighter than white
const float SKY_CURVE = 0.15;  // ProceduralSkyMaterial's defaults
const float GROUND_CURVE = 0.02;
const float GLOW_ANGLE = 0.5236;  // 30°
const float GLOW_CURVE = 0.15;

void sky() {
	float v = acos(clamp(EYEDIR.y, -1.0, 1.0));
	vec3 col;
	if (EYEDIR.y >= 0.0) {
		col = mix(sky_horizon_color, sky_top_color, clamp(1.0 - pow(1.0 - (1.0 - v / (PI * 0.5)), 1.0 / SKY_CURVE), 0.0, 1.0));
		vec4 stars = texture(sky_cover, SKY_COORDS);
		col += stars.rgb * sky_cover_modulate.rgb * stars.a * sky_cover_modulate.a;
	} else {
		col = mix(ground_horizon_color, ground_bottom_color, clamp(1.0 - pow(1.0 - (v / (PI * 0.5) - 1.0), 1.0 / GROUND_CURVE), 0.0, 1.0));
	}
	if (LIGHT0_ENABLED) {  // daynight's disc: sky-only sun or moon
		float a = acos(clamp(dot(LIGHT0_DIRECTION, EYEDIR), -1.0, 1.0));
		vec3 light = LIGHT0_COLOR * LIGHT0_ENERGY;
		if (hdr > 0.0) {  // air (Rayleigh) and haze (Henyey-Greenstein, g = 0.76) scattering
			float mu = cos(a);
			col *= mix(1.0, 0.72 + 0.28 * mu * mu, hdr * clamp(EYEDIR.y * 4.0, 0.0, 1.0));  // not at the horizon: the fog's colour
			col += light * hdr * 0.02 * 0.4224 / pow(1.5776 - 1.52 * mu, 1.5);
		}
		if (a < LIGHT0_SIZE) {
			col = max(col, light * (AT_CUBEMAP_PASS ? 1.0 : 1.0 + 15.0 * hdr));  // no fireflies in the reflections
		} else if (a < GLOW_ANGLE) {
			float t = (a - LIGHT0_SIZE) / (GLOW_ANGLE - LIGHT0_SIZE);
			col = max(col, mix(light, col, clamp(1.0 - pow(1.0 - t, 1.0 / GLOW_CURVE), 0.0, 1.0)));
		}
	}
	COLOR = col;
}
"""

	func _init() -> void:
		shader = Shader.new()
		shader.code = CODE

	func _set(p: StringName, v: Variant) -> bool:
		if p in PARAMS:
			set_shader_parameter(p, v)
			return true
		return false

	func _get(p: StringName) -> Variant:
		return get_shader_parameter(p) if p in PARAMS else null


## Colour-correction curve stops (dark, mid, light) for the renderer: Compatibility gets COMPAT_GRADE
## of their bend away from the identity curve.
static func grade_stops(stops: Array, compat: bool) -> Array:
	var k := COMPAT_GRADE if compat else 1.0
	return [0, 1, 2].map(func(i): return Color(i * 0.5, i * 0.5, i * 0.5).lerp(stops[i], k))


func _setup_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = Sky.new()
	var sky_mat = SkyMaterial.new()  # untyped: its colours are dynamic (_get/_set) properties
	# Haze = sky horizon colour; the ground half of the sky matches it so nothing shows past the fog.
	sky_mat.sky_top_color = seasons.colour("sky")
	sky_mat.sky_horizon_color = seasons.colour("haze")
	var haze: Color = sky_mat.sky_horizon_color
	sky_mat.ground_horizon_color = haze
	sky_mat.ground_bottom_color = haze
	env.sky.sky_material = sky_mat
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_DEPTH
	env.fog_density = 1.0  # depth mode: opacity reached at fog_depth_end
	env.fog_light_color = haze
	env.fog_depth_begin = VIEW_DIST * FOG_START
	env.fog_depth_end = VIEW_DIST
	env.fog_sky_affect = 0.0
	# Soft light from the whole sky: shadows stay light and bluish, never black.
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = AMBIENT
	var compat := RenderingServer.get_current_rendering_method() == "gl_compatibility"
	if compat:
		# Web/WebGL2 renderer over-brightens sky ambient and reflections; use a flat ambient of the
		# haze tinted by the sky (with COMPAT_SUN, matched by eye and by pixel to Forward+).
		# ponytail: hand-tuned against Forward+ screenshots, retune if lighting changes.
		env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		env.ambient_light_color = haze.lerp(sky_mat.sky_top_color, 0.35)
		env.ambient_light_energy = COMPAT_AMBIENT
		env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	# Filmic look: AgX keeps bright warm light from going flat yellow, then a gentle grade lifts the
	# shadows towards blue and warms the highlights (per-channel curves). daynight.gd re-tints the curve
	# by the hour (grade()); Compatibility applies it far stronger, so it gets a share of the bend only.
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_agx_contrast = COMPAT_AGX_CONTRAST if compat else AGX_CONTRAST
	env.adjustment_enabled = true
	env.adjustment_saturation = GRADE_SATURATION
	var curve := Gradient.new()
	curve.offsets = PackedFloat32Array([0.0, 0.5, 1.0])
	curve.colors = PackedColorArray(grade_stops(GRADE, compat))
	env.adjustment_color_correction = GradientTexture1D.new()
	env.adjustment_color_correction.gradient = curve
	env.glow_enabled = true
	env.glow_intensity = GLOW
	env.glow_bloom = 0.0
	env.glow_hdr_threshold = COMPAT_GLOW_THRESHOLD if compat else GLOW_THRESHOLD
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
	for i in 7:  # wide, soft halo rather than a tight bright rim
		env.set_glow_level(i, [0.0, 0.0, 1.0, 1.0, 0.6, 0.0, 0.0][i])
	if not compat:
		env.ssao_radius = 1.5
		env.ssao_intensity = 1.2
		env.ssao_power = 1.5
		env.volumetric_fog_density = 0.0  # daynight.gd turns it on while the sun is low
		env.volumetric_fog_anisotropy = 0.7  # light scattered forwards: shafts read looking towards the sun
		env.volumetric_fog_length = 80.0
		env.volumetric_fog_ambient_inject = 0.0  # sunlight only, so the canopy's shadows carve the shafts
		env.volumetric_fog_sky_affect = 0.0
		# Cheaper than the defaults (medium SSAO, 64³ froxels): both stay soft by design.
		RenderingServer.environment_set_ssao_quality(RenderingServer.ENV_SSAO_QUALITY_LOW, true, 0.5, 2, 50.0, 300.0)
		RenderingServer.environment_set_volumetric_fog_volume_size(48, 48)
	mist.mesh = QuadMesh.new()
	mist_mat.shader = Shader.new()
	mist_mat.shader.code = MIST_SHADER
	mist_mat.render_priority = 100  # over water and particles
	mist.material_override = mist_mat
	mist.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mist.extra_cull_margin = 16384.0  # never culled: the vertex shader puts it on the whole screen
	add_child(mist)
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 30, 0)
	sun.light_color = seasons.colour("sun")
	sun.light_energy = COMPAT_SUN if compat else SUN_ENERGY
	sun.shadow_enabled = true
	sun.shadow_opacity = SHADOW_OPACITY
	add_child(sun)
