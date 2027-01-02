extends Node
## Where the hen is and where she looks, saved all along the game and taken up again at the next start.
## Written every SAVE_EVERY s rather than only on leaving: a closed browser tab, a crash or the editor's
## stop button gives no warning. Only for the game itself: a world made by a test or a tool starts at the origin.

const SAVE_EVERY := 1.0  # s
const LIFT_MAX := 60  # m

static var path := "user://position.cfg"  # tests point it elsewhere

var world  # world.gd
var wait := SAVE_EVERY
var restored := false
var frames := 0  # physics frames since a restored start
var _saved := []  # what the file holds


## Puts the player where the file says, before the zones around are built; false if there is none (or it is unreadable).
func restore() -> bool:
	var cfg := ConfigFile.new()
	if cfg.load(path) != OK:
		return false
	var p = cfg.get_value("player", "position", null)
	var yaw = cfg.get_value("player", "yaw", 0.0)
	var pitch = cfg.get_value("player", "pitch", 0.0)
	if not (p is Vector3 and p.is_finite() and yaw is float and is_finite(yaw) and pitch is float and is_finite(pitch)):
		return false
	p.y = maxf(p.y, world.height(p.x, p.z) + 1.1)  # the relief may have changed with the game's version
	world.player.position = p
	world.player.rotation.y = yaw
	world.player.camera.rotation.x = clampf(pitch, -1.5, 1.5)
	restored = true
	return true


func save() -> void:
	var p = world.player
	var now := [p.position, p.rotation.y, p.camera.rotation.x]
	if now == _saved:
		return
	var cfg := ConfigFile.new()
	cfg.set_value("player", "position", now[0])
	cfg.set_value("player", "yaw", now[1])
	cfg.set_value("player", "pitch", now[2])
	# Through a second file: the game killed while writing leaves the last good one.
	if cfg.save(path + ".tmp") == OK and DirAccess.rename_absolute(path + ".tmp", path) == OK:
		_saved = now


func _physics_process(delta: float) -> void:
	frames += 1
	if restored and frames == 2:  # the zones' collision shapes are in by now
		_lift_out()
	wait -= delta
	if wait <= 0.0:
		wait = SAVE_EVERY
		save()


func _exit_tree() -> void:
	save()


## A newer version of the game may have put a house or a rock right there: up onto it, or the hen
## would be stuck in it at every start.
func _lift_out() -> void:
	var body := CapsuleShape3D.new()  # the player's, a little thinner: touching a wall is fine
	body.radius = 0.4
	body.height = 1.8
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = body
	q.exclude = [world.player.get_rid()]
	for i in LIFT_MAX:
		q.transform.origin = world.player.position
		if world.get_world_3d().direct_space_state.intersect_shape(q, 1).is_empty():
			return
		world.player.position.y += 1.0
