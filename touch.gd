extends CanvasLayer
## Touch controls: a d-pad bottom left, a jump button bottom right, a door button over it when one is within
## reach, a menu button top right. Hidden
## until the screen is touched, they fade out HIDE_AFTER s after the last touch (never while held).
## TouchScreenButton presses the InputMap actions itself, so the player reads them like the keys.
## The first tap only shows them (an invisible TouchScreenButton ignores touches).

const HIDE_AFTER := 4.0
const FADE := 0.4
const PAD := 72.0  # d-pad button side, before the screen scale
const JUMP_R := 56.0
const DOOR_R := 42.0
const MARGIN := 32.0
const ALPHA := 0.55

var world  # world.gd
var root := Node2D.new()  # scaled to the screen's pixel ratio (a phone's canvas has 2-3 px per CSS px)
var pad := Node2D.new()
var jump: TouchScreenButton
var door: TouchScreenButton
var menu_button: TouchScreenButton
var buttons: Array[TouchScreenButton] = []
var idle := 0.0  # s since the last touch


func _ready() -> void:
	layer = 40  # under the pause menu (50)
	add_child(root)
	root.visible = false
	root.add_child(pad)
	var ink := world.seasons.colour("ink") as Color
	var cream := Color(0.949, 0.914, 0.855, ALPHA)
	# d-pad: up, down, left, right; passby so a finger can slide from one to the next.
	for d in [[&"move_forward", Vector2(0, -1)], [&"move_back", Vector2(0, 1)],
			[&"move_left", Vector2(-1, 0)], [&"move_right", Vector2(1, 0)]]:
		var b := _button(d[0], RectangleShape2D.new())
		b.shape.size = Vector2(PAD, PAD)
		b.passby_press = true
		b.position = d[1] * PAD
		var tip: Vector2 = d[1] * PAD * 0.3
		var side: Vector2 = Vector2(-d[1].y, d[1].x) * PAD * 0.22
		b.add_child(_poly(_rect(PAD), cream))
		b.add_child(_poly(PackedVector2Array([tip, -tip * 0.5 + side, -tip * 0.5 - side]), ink))
		pad.add_child(b)
	jump = _button(&"jump", CircleShape2D.new())
	jump.shape.radius = JUMP_R
	jump.add_child(_poly(_circle(JUMP_R), cream))
	jump.add_child(_poly(PackedVector2Array([Vector2(0, -22), Vector2(20, 12), Vector2(-20, 12)]), ink))
	root.add_child(jump)
	door = _button(&"interact", CircleShape2D.new())
	door.shape.radius = DOOR_R
	door.add_child(_poly(_circle(DOOR_R), cream))
	door.add_child(_poly(_rect(26, 42), ink))
	door.add_child(_poly(_rect(5, 5, Vector2(7, 2)), cream))
	door.visible = false
	root.add_child(door)
	menu_button = _button(&"", RectangleShape2D.new())
	menu_button.shape.size = Vector2(56, 56)
	menu_button.add_child(_poly(_rect(56), cream))
	for y in [-12, 0, 12]:
		menu_button.add_child(_poly(_rect(30, 4, Vector2(0, y)), ink))
	menu_button.released.connect(func(): world.menu.open())  # on release: the menu takes the next touches
	root.add_child(menu_button)
	get_viewport().size_changed.connect(_layout)
	_layout()


func _button(action: StringName, shape: Shape2D) -> TouchScreenButton:
	var b := TouchScreenButton.new()
	b.action = action
	b.shape = shape
	b.pressed.connect(func(): b.modulate.a = 1.6)  # brighter while held
	b.released.connect(func(): b.modulate.a = 1.0)
	buttons.append(b)
	return b


func _poly(points: PackedVector2Array, c: Color) -> Polygon2D:
	var p := Polygon2D.new()
	p.polygon = points
	p.color = c
	return p


func _rect(w: float, h := -1.0, at := Vector2.ZERO) -> PackedVector2Array:
	var s := Vector2(w, w if h < 0.0 else h) / 2.0
	return PackedVector2Array([at - s, at + Vector2(s.x, -s.y), at + s, at + Vector2(-s.x, s.y)])


func _circle(r: float) -> PackedVector2Array:
	var p := PackedVector2Array()
	for i in 32:
		p.append(Vector2.from_angle(TAU * i / 32.0) * r)
	return p


func _layout() -> void:
	var k := DisplayServer.screen_get_scale()
	var size := get_viewport().get_visible_rect().size / k
	root.scale = Vector2(k, k)
	pad.position = Vector2(MARGIN + PAD * 1.5, size.y - MARGIN - PAD * 1.5)
	jump.position = Vector2(size.x - MARGIN - JUMP_R * 1.4, size.y - MARGIN - JUMP_R * 1.4)
	door.position = jump.position - Vector2(0, JUMP_R + DOOR_R + 24)
	menu_button.position = Vector2(size.x - MARGIN - 28, MARGIN + 28)


func _input(e: InputEvent) -> void:
	if e is InputEventScreenTouch or e is InputEventScreenDrag:
		idle = 0.0
		root.visible = true
		root.modulate.a = 1.0


func _process(delta: float) -> void:
	door.visible = world.interiors.target != null
	jump.visible = not world.player.indoors
	if not root.visible or buttons.any(func(b): return b.is_pressed()):
		return
	idle += delta
	root.modulate.a = clampf((HIDE_AFTER + FADE - idle) / FADE, 0.0, 1.0)
	root.visible = idle < HIDE_AFTER + FADE
