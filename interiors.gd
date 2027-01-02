extends Node3D
## The inside of the village houses (tools/make_interiors.py): the doors, the rooms and their lights.
##
## A closed house is what world.gd draws: one solid mesh among others, its door painted on, nothing behind.
## Opening its door (E, near it) makes the rest: the house's instance is hidden and replaced with the same one
## with an opening, a leaf that turns on its hinges, the furnished room, its lights, and hollow walls instead of
## the solid box. Closing it takes all that away. So a room costs nothing until its door opens.
##
## The other way round, once the player is in, the cameras only see the INSIDE layer (player.gd,
## set_indoors): nothing outside is drawn, not even the sun's shadows. Where the door stands open there is a
## halo instead of the view: bright by day, dark at night. The windows glow the same way.
##
## Doors shut by themselves: FAR m away outside, FAR_INSIDE m in the room.

const INSIDE := 16  # visual layer bit of the rooms, which the sun and the street lamps don't light
const SOLID := 2  # physics layer bit of the rooms: all the player bumps into indoors…
const FURNITURE := 4  # …and the part of it the third-person camera stays in front of
const REACH := 2.8  # m from the middle of a door to open or close it
const FAR := 7.0
const FAR_INSIDE := 3.6
const SWING := 1.75  # rad an open leaf has turned
const SWING_TIME := 0.7  # s
const WAY := 1.3  # m: narrowest opening for the player's 1 m wide body, wider than some doors
const LOOK := 1.0  # m walked between two searches for the doors around
# Of the light of a fire or a lamp: [energy, range, colour (palette), flicker 0..1].
const LIGHTS := {"lamp": [1.5, 8.0, "lamp", 0.25], "fire": [1.5, 6.5, "ember", 1.0], "stove": [1.0, 5.0, "ember", 0.8],
	"candle": [0.35, 2.5, "lamp", 0.6]}
const COMPAT_LIGHT := 0.6  # Compatibility adds lights up after the tone curve: they count for more there
const DAYLIGHT := 1.6  # energy of the light a window (or the open door) lets in at noon
const SPILL := 2.2  # …and of the room's on the doorstep at night
const AMBIENT_DAY := Color(0.62, 0.6, 0.62)
const AMBIENT_NIGHT := Color(0.3, 0.25, 0.24)
const AMBIENT_ENERGY := 0.5
const EYES := 2.5  # 1/s: how fast they get used to the room
const DAY_SHADER := """
shader_type spatial;
render_mode unshaded, shadows_disabled;
uniform vec3 light : source_color;
uniform float strength = 1.0;
uniform float halo = 0.0;  // 1: brightest in the middle
void fragment() {
	float r = length((UV - vec2(0.5, 0.55)) * vec2(1.7, 1.3));
	ALBEDO = light * strength * mix(1.0, 1.25 - 0.75 * smoothstep(0.1, 1.1, r), halo);
}
"""
const GLARE_SHADER := """
shader_type spatial;
render_mode unshaded, shadows_disabled, blend_add, depth_draw_never;
uniform vec3 light : source_color;
uniform float strength = 1.0;
void fragment() {
	float r = length(UV - 0.5) * 2.0;
	ALBEDO = light;
	ALPHA = strength * pow(max(1.0 - r, 0.0), 1.6);
}
"""

static var compat := RenderingServer.get_current_rendering_method() == "gl_compatibility"

var world  # world.gd
var rooms: Array = JSON.parse_string(FileAccess.get_file_as_string("res://assets/interiors/rooms.json"))  # per house kind, in the house's frame
var mats := {}  # surface name (SLOTS in tools/make_interiors.py) -> Material
var halo_mat := ShaderMaterial.new()
var glare_mat := ShaderMaterial.new()
var env: Environment  # the cameras' while indoors
var opened := {}  # key(house position) -> {house, kind, at: Transform3D, node, leaf, body, shut: the leaf's shape, open, angle, lights, day, spill, halo, hid}
var inside = null  # the `opened` entry the player is in
var near := []  # houses around: [world position, yaw, kind]
var near_at := Vector3.INF
var target = null  # the house whose door is within reach
var prompt := Label.new()
var creak := AudioStreamPlayer3D.new()
var crackle := AudioStreamPlayer3D.new()
var clock := 0.0
var _meshes := {}  # file -> ArrayMesh


func _init() -> void:
	for r: Dictionary in rooms:
		r.box = AABB(_v(r.room[0]), _v(r.room[1]) - _v(r.room[0]))


static func _v(a: Array) -> Vector3:
	return Vector3(a[0], a[1], a[2])


static func key(p: Vector3) -> Vector2i:
	return Vector2i((Vector2(p.x, p.z) * 4.0).round())


## Before gfx.setup(), which gives the materials their textures.
func setup() -> void:
	var s = world.seasons
	var colours := {"wall": s.colour("cream"), "logs": s.colour("ochre"), "wood": s.colour("bark"),
		"floor": s.colour("bark").lerp(s.colour("ochre"), 0.6), "stone": s.colour("stone"), "cloth": s.colour("terracotta"),
		"linen": s.colour("cream"), "metal": s.colour("soot"), "clay": s.colour("terracotta").lerp(s.colour("limestone"), 0.5),
		"straw": s.colour("gold"), "flame": s.colour("flame"), "ember": s.colour("ember")}
	# The names photo.gd and gfx.gd know the surfaces by.
	var names := {"logs": "raw", "floor": "deck", "linen": "cloth"}
	for k in colours:
		var m := StandardMaterial3D.new()
		m.resource_name = "room_" + names.get(k, k)
		m.albedo_color = colours[k]
		m.roughness = 0.45 if k == "metal" else 0.9
		m.vertex_color_use_as_albedo = true
		m.vertex_color_is_srgb = true
		if k in ["flame", "ember"]:
			m.emission_enabled = true
			m.emission = colours[k]
			m.emission_energy_multiplier = 2.5 if k == "flame" else 1.2
		mats[k] = m
	for p in [["day", DAY_SHADER], ["halo", DAY_SHADER], ["glare", GLARE_SHADER]]:
		var m: ShaderMaterial = {"halo": halo_mat, "glare": glare_mat}.get(p[0], ShaderMaterial.new())
		m.shader = Shader.new()
		m.shader.code = p[1]
		if p[0] == "day":
			mats.day = m
	halo_mat.set_shader_parameter("halo", 1.0)
	var out: Environment = s.env
	env = out.duplicate()  # shallow: same colour grading
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.02, 0.018, 0.022)
	env.fog_enabled = false
	env.volumetric_fog_enabled = false
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	for light: Light3D in [s.sun]:
		light.light_cull_mask &= ~INSIDE
	creak.unit_size = 5.0
	crackle.stream = preload("res://assets/sounds/campfire.wav")
	crackle.unit_size = 3.0
	crackle.max_distance = 14.0
	add_child(creak)
	add_child(crackle)


func _ready() -> void:
	prompt.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, 90)
	prompt.grow_horizontal = Control.GROW_DIRECTION_BOTH
	prompt.add_theme_font_size_override("font_size", 22)
	prompt.add_theme_constant_override("outline_size", 7)
	prompt.add_theme_color_override("font_outline_color", Color(0.24, 0.21, 0.22, 0.7))
	prompt.visible = false
	var layer := CanvasLayer.new()
	layer.add_child(prompt)
	add_child(layer)


func _unhandled_input(e: InputEvent) -> void:
	if e.is_action_pressed(&"interact") and target:
		toggle(target)


## House [position, yaw, kind]'s frame in the world, and the middle of its door's sill.
static func frame(house: Array) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, house[1]), house[0])


func sill(house: Array) -> Vector3:
	var d: Dictionary = rooms[house[2]].door
	return frame(house) * Vector3((d.x[0] + d.x[1]) / 2.0, rooms[house[2]].box.position.y, d.z)


func is_open(house: Array) -> bool:
	return opened.has(key(house[0])) and opened[key(house[0])].open


func toggle(house: Array) -> void:
	if is_open(house):
		shut(house)
	else:
		open(house)


func open(house: Array) -> void:
	var k := key(house[0])
	if not opened.has(k):
		opened[k] = _build(house)
		_replace(k, true)
	var o: Dictionary = opened[k]
	if not o.open:
		o.open = true
		o.shut.disabled = true
		_creak(o, preload("res://assets/sounds/door_open.wav"))


## Nobody in the way: a door never shuts on the player.
func shut(house: Array) -> void:
	var o = opened.get(key(house[0]))
	if o and o.open and not _in_doorway(o):
		o.open = false
		o.shut.disabled = false
		_creak(o, preload("res://assets/sounds/door_close.wav"))


func _creak(o: Dictionary, sound: AudioStream) -> void:
	creak.global_position = sill(o.house) + Vector3.UP
	creak.stream = sound
	creak.pitch_scale = randf_range(0.92, 1.08)
	creak.play()


func _local(o: Dictionary) -> Vector3:
	return o.at.affine_inverse() * world.player.global_position


func _in_doorway(o: Dictionary) -> bool:
	var p := _local(o)
	var d: Dictionary = rooms[o.kind].door
	return p.x > d.x[0] - 0.5 and p.x < d.x[1] + 0.5 and absf(p.z - d.z + 0.1) < 0.9 and absf(p.y - 1.0) < 2.5


## Past the door's plane, between the walls. Leaving takes a few cm more than entering: no flicker in between.
func _is_in(o: Dictionary) -> bool:
	var p := _local(o)
	var b: AABB = rooms[o.kind].box
	var door: float = rooms[o.kind].door.z
	return p.x > b.position.x - 0.2 and p.x < b.end.x + 0.2 and p.y > b.position.y - 0.5 and p.y < b.end.y + 0.5 \
		and p.z > b.position.z - 0.3 and p.z < door - (0.1 if inside == o else 0.3)


func _physics_process(_delta: float) -> void:
	var p: Vector3 = world.player.global_position
	if p.distance_to(near_at) > LOOK:
		near_at = p
		near.clear()
		var g := Vector2i((Vector2(p.x, p.z) / world.VILLAGE_GRID).floor())
		for dx in range(-1, 2):
			for dz in range(-1, 2):
				var site: Dictionary = world.village_site(g + Vector2i(dx, dz))
				if not site.is_empty() and site.centre.distance_to(Vector2(p.x, p.z)) < world.VILLAGE_REACH:
					near.append_array(world.village(g + Vector2i(dx, dz)).houses.filter(
						func(h): return h[0].distance_to(p) < 20.0))
	target = null
	var best := REACH
	for h in [inside.house] if inside else near:
		var s := sill(h)
		var d := Vector2(s.x - p.x, s.z - p.z).length()
		if d < best and absf(s.y + 1.0 - p.y) < 1.8 and world.is_solid(world.cell_of(h[0])):
			best = d
			target = h
	for o in opened.values():
		var away := sill(o.house).distance_to(p)
		if o.open and away > (FAR_INSIDE if inside == o else FAR):
			shut(o.house)
	var room = null
	for o in opened.values():
		if _is_in(o):
			room = o
	if room != inside:
		inside = room
		world.player.set_indoors(room != null)
		world.set_lamps(world.lamps_on)
		world.seasons.sun.visible = room == null
		if room:  # the eyes are still used to the light outside
			env.ambient_light_energy = AMBIENT_ENERGY * 1.8


func _process(delta: float) -> void:
	clock += delta
	prompt.visible = target != null and not world.touch.root.visible
	if prompt.visible:
		var keys := InputMap.action_get_events(&"interact")
		var hint: String = "[%s]  " % world.menu.key_name(keys[0]) if keys else ""
		prompt.text = hint + ("Fermer la porte" if is_open(target) else "Ouvrir la porte")
	if opened.is_empty():
		return
	var dn = world.daynight
	var up: float = dn.sun_dir(dn.time, dn.DECLINATION[world.seasons.season]).y
	var day := smoothstep(-0.15, 0.2, up)
	var grey: float = 1.0 - 0.4 * world.weather.overcast
	var sky: Color = world.seasons.sky.sky_horizon_color
	var light := sky.lerp(Color.WHITE, 0.35 * day)
	mats.day.set_shader_parameter("light", light)
	mats.day.set_shader_parameter("strength", lerpf(0.35, 1.1, day))
	halo_mat.set_shader_parameter("light", light)
	halo_mat.set_shader_parameter("strength", lerpf(0.3, 1.9, day))
	glare_mat.set_shader_parameter("light", light)
	glare_mat.set_shader_parameter("strength", 0.55 * day * grey)
	for k in opened.keys():
		var o: Dictionary = opened[k]
		o.angle = move_toward(o.angle, SWING if o.open else 0.0, SWING * delta / SWING_TIME)
		var turned: float = smoothstep(0.0, 1.0, o.angle / SWING)
		o.leaf.rotation.y = turned * SWING
		if not o.open and o.angle == 0.0 and inside != o:
			_replace(k, false)
			o.node.queue_free()
			opened.erase(k)
			continue
		if o.house_mesh.surface_get_material(1) != world.house_meshes[o.kind].surface_get_material(1):  # snow on the roof, or gone
			_dress(o)
		for l in o.lights:
			l[0].light_energy = l[1] * lerpf(1.0, world.camps.flicker(clock, l[3]), l[2])
		for l in o.day:
			l.light_color = light
			l.light_energy = DAYLIGHT * (COMPAT_LIGHT if compat else 1.0) * day * grey * (turned if l == o.door_light else 1.0)
		o.spill.light_energy = SPILL * (COMPAT_LIGHT if compat else 1.0) * turned * (1.0 - day)
		o.spill.visible = inside != o and o.spill.light_energy > 0.01
		o.beams.visible = inside != o or world.player.view == world.player.View.FIRST
		o.halo.visible = inside == o and o.angle > 0.0
		o.halo.get_child(1).visible = world.player.view != world.player.View.ISO  # its glare would float beside the wall
	if inside:
		var out: Environment = world.seasons.env
		for p in [&"adjustment_enabled", &"adjustment_saturation", &"ssao_enabled"]:
			env.set(p, out.get(p))
		env.ambient_light_color = AMBIENT_NIGHT.lerp(AMBIENT_DAY, day * grey)
		env.ambient_light_energy = lerpf(env.ambient_light_energy, AMBIENT_ENERGY, 1.0 - exp(-EYES * delta))
	var fire = null  # the nearest hearth of an open house
	for o in opened.values():
		if inside == null or inside == o:
			fire = o.hearth
	if fire == null:
		crackle.stop()
	else:
		crackle.global_position = fire
		crackle.volume_db = 2.0
		if not crackle.playing:
			crackle.play()


func _mesh(file: String) -> ArrayMesh:
	if not _meshes.has(file):
		_meshes[file] = world._load_mesh("res://assets/interiors/%s.glb" % file)
	return _meshes[file]


## Gives the opened house the closed one's materials (slot by slot: seasons, photos and lit windows follow).
func _dress(o: Dictionary) -> void:
	for i in o.house_mesh.get_surface_count():
		o.house_mesh.surface_set_material(i, world.house_meshes[o.kind].surface_get_material(i))


func _build(house: Array) -> Dictionary:
	var kind: int = house[2]
	var r: Dictionary = rooms[kind]
	var d: Dictionary = r.door
	var b: AABB = r.box
	var node := Node3D.new()
	node.transform = frame(house)
	add_child(node)
	var o := {"house": house, "kind": kind, "at": node.transform, "node": node, "open": false, "angle": 0.0, "lights": [], "day": [],
		"hearth": null, "door_light": null, "house_mesh": _mesh("open_%d" % kind)}
	if not o.house_mesh.has_meta(&"tagged"):
		o.house_mesh.set_meta(&"tagged", true)
		world.life._tag_windows(o.house_mesh)
	_dress(o)
	var at := [Transform3D(Basis(), Vector3.ZERO)] as Array[Transform3D]
	node.add_child(world._multimesh(o.house_mesh, at, PackedColorArray(), world.life.house_dice(Vector3.ZERO, [node.transform] as Array[Transform3D])))

	# The leaf turns inwards about its left edge (seen from the street).
	var leaf := MeshInstance3D.new()
	leaf.mesh = _mesh("leaf_%d" % kind)
	leaf.mesh.surface_set_material(0, world.house_meshes[kind].surface_get_material(2))
	leaf.layers = 1 | INSIDE
	var hinge := Vector3(d.x[0], 0, d.z)
	leaf.position = -hinge
	o.leaf = Node3D.new()
	o.leaf.position = hinge
	o.leaf.add_child(leaf)
	node.add_child(o.leaf)

	var room := MeshInstance3D.new()
	room.mesh = _mesh("room_%d" % kind)
	for i in room.mesh.get_surface_count():
		if not room.mesh.has_meta(&"dressed"):
			room.mesh.surface_set_material(i, mats[room.mesh.surface_get_material(i).resource_name.get_slice("_", 2)])
	room.mesh.set_meta(&"dressed", true)
	room.layers = INSIDE
	node.add_child(room)
	o.beams = MeshInstance3D.new()
	o.beams.mesh = _mesh("beams_%d" % kind)
	o.beams.mesh.surface_set_material(0, mats.wood)
	o.beams.layers = INSIDE
	node.add_child(o.beams)
	_light(o, r)

	# Halo: where the street would show, and its glare on this side of it. Both face the room.
	o.halo = Node3D.new()
	var centre := Vector3((d.x[0] + d.x[1]) / 2.0, (b.position.y + d.top) / 2.0, d.z)
	for part in [[halo_mat, Vector2(d.x[1] - d.x[0] + 0.1, d.top - b.position.y + 0.1), 0.06], [glare_mat, Vector2(3.4, 3.8), -0.3]]:
		var q := MeshInstance3D.new()
		q.mesh = QuadMesh.new()
		q.mesh.size = part[1]
		q.mesh.material = part[0]
		q.position = centre + Vector3(0, 0, part[2])
		q.rotation.y = PI
		q.layers = INSIDE
		q.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		o.halo.add_child(q)
	o.halo.visible = false
	node.add_child(o.halo)
	_wall_in(o, r)
	return o


func _light(o: Dictionary, r: Dictionary) -> void:
	var node: Node3D = o.node
	var k := COMPAT_LIGHT if compat else 1.0
	var shaded := false
	for l: Dictionary in r.lights:
		var spec: Array = LIGHTS[l.kind]
		var light := OmniLight3D.new()
		light.position = _v(l.at) + (Vector3.UP * 0.25 if l.kind == "fire" else Vector3.ZERO)
		light.light_color = world.seasons.colour(spec[2])
		light.omni_range = spec[1]
		light.omni_attenuation = 1.1
		light.light_specular = 0.3
		light.layers = INSIDE  # a camera only gets the lights of the layers it sees
		light.light_cull_mask = INSIDE
		light.shadow_caster_mask = INSIDE
		if l.kind == "lamp" and not shaded:  # one light with shadows is enough to seat the furniture
			shaded = true
			light.shadow_enabled = true
			light.shadow_blur = 2.0
			light.shadow_opacity = 0.75
		node.add_child(light)
		o.lights.append([light, spec[0] * k, spec[3], o.lights.size() * 2.1])
		if l.kind in ["fire", "stove"]:
			o.hearth = node.transform * _v(l.at)
		if l.kind == "fire":
			var fire: MultiMeshInstance3D = world._multimesh(world.camps.flame_mesh,
				[Transform3D(Basis.from_scale(Vector3.ONE * 0.6), _v(l.at) + Vector3(0, -0.3, 0))] as Array[Transform3D])
			fire.layers = INSIDE
			fire.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			node.add_child(fire)
	var d: Dictionary = r.door
	var door := {"at": [(d.x[0] + d.x[1]) / 2.0, r.box.position.y + 1.3, d.z], "out": [0, 0, 1]}
	for w: Dictionary in r.windows + [door]:
		var light := SpotLight3D.new()
		var out := _v(w.out)
		light.position = _v(w.at) + out * 0.1
		light.basis = Basis.looking_at(-out + Vector3.DOWN * 0.45)
		light.spot_range = 6.5
		light.spot_angle = 58.0
		light.spot_attenuation = 1.0
		light.light_specular = 0.2
		light.layers = INSIDE  # a camera only gets the lights of the layers it sees
		light.light_cull_mask = INSIDE
		node.add_child(light)
		o.day.append(light)
		if w == door:
			o.door_light = light
	o.spill = SpotLight3D.new()
	o.spill.position = Vector3(door.at[0], r.box.position.y + 1.7, d.z - 0.9)
	o.spill.basis = Basis.looking_at(Vector3(0, -0.45, 1))
	o.spill.light_color = world.seasons.colour("lamp")
	o.spill.spot_range = 8.0
	o.spill.spot_angle = 38.0
	o.spill.light_cull_mask = ~INSIDE & 0xFFFFF
	node.add_child(o.spill)


## The room's collision: walls as thick as the house's box, with the doorway, floor, ceiling, furniture and
## the closed leaf.
func _wall_in(o: Dictionary, r: Dictionary) -> void:
	var b: AABB = r.box
	var d: Dictionary = r.door
	var shape: BoxShape3D = world.house_shapes[o.kind]
	var lo: Vector3 = world.house_centres[o.kind] - shape.size / 2.0
	var hi: Vector3 = lo + shape.size
	var y0 := b.position.y
	var middle: float = (d.x[0] + d.x[1]) / 2.0
	var half := maxf(d.x[1] - d.x[0], WAY) / 2.0
	var walls := StaticBody3D.new()
	walls.collision_layer = 1 | SOLID
	var boxes := [
		[Vector3(lo.x, lo.y, lo.z), Vector3(b.position.x, hi.y, hi.z)], [Vector3(b.end.x, lo.y, lo.z), Vector3(hi.x, hi.y, hi.z)],
		[Vector3(lo.x, lo.y, lo.z), Vector3(hi.x, hi.y, b.position.z)],
		[Vector3(lo.x, lo.y, b.end.z), Vector3(middle - half, hi.y, hi.z)], [Vector3(middle + half, lo.y, b.end.z), Vector3(hi.x, hi.y, hi.z)],
		[Vector3(middle - half, maxf(d.top, y0 + 2.1), b.end.z), Vector3(middle + half, hi.y, hi.z)],
		[Vector3(lo.x, maxf(b.end.y, y0 + 2.15), lo.z), Vector3(hi.x, hi.y, hi.z)]]
	for c in boxes:
		_box(walls, c[0], c[1])
	_box(walls, Vector3(lo.x, y0 - 0.5, lo.z), Vector3(hi.x, y0, hi.z)).shape.set_meta(&"wood", true)
	o.shut = _box(walls, Vector3(middle - half, y0, d.z - 0.15), Vector3(middle + half, y0 + 2.2, d.z + 0.1))
	o.node.add_child(walls)
	var things := StaticBody3D.new()
	things.collision_layer = 1 | SOLID | FURNITURE
	for c: Array in r.boxes:
		_box(things, _v(c[0]), _v(c[1])).shape.set_meta(&"wood", true)
	o.node.add_child(things)
	o.body = walls


static func _box(body: StaticBody3D, lo: Vector3, hi: Vector3) -> CollisionShape3D:
	var cs := CollisionShape3D.new()
	cs.shape = BoxShape3D.new()
	cs.shape.size = (hi - lo).max(Vector3.ONE * 0.01)
	cs.position = (lo + hi) / 2.0
	body.add_child(cs)
	return cs


## Hides the closed house (`open`), or puts it back: its instance in its zone's MultiMesh, and its solid box.
func _replace(k: Vector2i, open: bool) -> void:
	var o: Dictionary = opened[k]
	var zone = world.zones.get(world.cell_of(o.house[0]))
	var it = zone.get_meta(&"houses").get(k) if zone else null
	if it:
		it[0].set_instance_transform(it[1], Transform3D(Basis.from_scale(Vector3.ZERO), it[2].origin) if open else it[2])
		if it[3]:
			it[3].set_deferred(&"disabled", open)


## From world._attach_zone: a rebuilt zone comes with its houses closed.
func zone_attached(cell: Vector2i) -> void:
	for k in opened:
		if world.cell_of(opened[k].house[0]) == cell:
			_replace(k, true)


## From the ground up to the floor in front of the door (and the mazot's porch, which had none): added to
## the zone's `body`, so it is there whether the door is open or not.
func add_steps(body: StaticBody3D, at: Transform3D, kind: int) -> void:
	var r: Dictionary = rooms[kind]
	var d: Dictionary = r.door
	var y: float = r.box.position.y
	var z: float = d.z + d.porch
	var half := maxf(d.x[1] - d.x[0], WAY) / 2.0
	var middle: float = (d.x[0] + d.x[1]) / 2.0
	var ramp := ConvexPolygonShape3D.new()
	var run := 1.3 if d.porch > 0.0 else 1.1
	var points := PackedVector3Array()
	for x in [middle - half, middle + half]:
		for p in [Vector2(y, z), Vector2(y, z + (0.0 if d.porch > 0.0 else 0.17)), Vector2(y - run * 0.72, z + run), Vector2(y - 1.5, z + run), Vector2(y - 1.5, z)]:
			points.append(Vector3(x, p.x, p.y))
	ramp.points = points
	ramp.set_meta(&"stone" if d.porch == 0.0 else &"wood", true)
	var cs := CollisionShape3D.new()
	cs.shape = ramp
	cs.transform = at
	body.add_child(cs)
	if d.porch > 0.0:
		var low: Rect2 = world.house_low[kind]
		var deck := CollisionShape3D.new()
		deck.shape = BoxShape3D.new()
		deck.shape.size = Vector3(low.size.x - 1.0, 0.2, d.porch)
		deck.shape.set_meta(&"wood", true)
		deck.transform = at * Transform3D(Basis(), Vector3(0, y - 0.1, d.z + d.porch / 2.0))
		body.add_child(deck)


## Ground height `h` at world x/z `p`, dug or filled so that it stays under the floors of `houses`, off
## their walls, and comes up (or down) gently to their doors. Thread-safe.
func levelled(h: float, p: Vector2, houses: Array) -> float:
	for hs in houses:
		var l := Vector2(p.x - hs[0].x, p.y - hs[0].z)
		if l.length_squared() > 225.0:
			continue
		l = l.rotated(hs[1])
		var r: Dictionary = rooms[hs[2]]
		var d: Dictionary = r.door
		var floor_y: float = hs[0].y + r.box.position.y
		var size: Vector3 = world.house_shapes[hs[2]].size
		var foot := Rect2(world.house_centres[hs[2]].x - size.x / 2.0, world.house_centres[hs[2]].z - size.z / 2.0, size.x, size.z + d.porch)
		h = minf(h, floor_y - 0.2 + maxf(_away(l, foot) - 0.8, 0.0) * 0.9)
		var step := Rect2(d.x[0] - 0.8, foot.end.y - 0.5, d.x[1] - d.x[0] + 1.6, 1.2 if d.porch == 0.0 else 1.9)
		var slack := maxf(_away(l, step) - 0.3, 0.0)
		var doorstep: float = floor_y - 0.22 if d.porch == 0.0 else hs[0].y + 0.04
		h = clampf(h, doorstep - slack * 0.32, doorstep + slack * 0.5)
	return h


static func _away(p: Vector2, r: Rect2) -> float:
	return (p - p.clamp(r.position, r.end)).length()
