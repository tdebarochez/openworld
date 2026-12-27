extends Node
## Background music (one loop per season, crossfaded on a switch) and player sounds (all from
## tools/make_sounds.py). The player calls jump() and flap() as they happen, glide() and update() every
## physics frame; update() decides on steps (by ground, see player.gd's ground_kind), landings, splashes
## and swimming strokes.

const Variants := preload("res://variants.gd")
const Bed := preload("res://bed.gd")

const MUSIC: Array[AudioStream] = [  # indexed by seasons.gd's Season; loop via the WAVs' smpl chunk
	preload("res://assets/sounds/music_summer.wav"), preload("res://assets/sounds/music_autumn.wav"),
	preload("res://assets/sounds/music_winter.wav"), preload("res://assets/sounds/music_spring.wav")]
const MUSIC_DB := -10.0
const FADE := 2.5  # s, season crossfade
const GROUNDS: Array[StringName] = [&"grass", &"snow", &"sand", &"wood", &"stone"]
const LAND_AIR_TIME := 0.35  # s off the ground before touching down thuds (ignores small bumps)
const DRY_TIME := 0.5  # s out of the water before going back in splashes (ignores bobbing on the shore)
const WIND_DB := -7.0  # at the fastest glide
const WIND_SPEED := Vector2(4.0, 34.0)  # m/s: from silent to full

var music := AudioStreamPlayer.new()  # the current season's loop
var fading := AudioStreamPlayer.new()  # the previous season's, fading out
var seasons  # seasons.gd, through the player's world (tests set it themselves)
var season := 0  # whose loop `music` plays
var tween: Tween
var feet: Array[AudioStreamPlayer] = [AudioStreamPlayer.new(), AudioStreamPlayer.new()]  # in turn: a step may outlast the stride
var foot := 0
var fx := AudioStreamPlayer.new()  # jump / land / flap / splash
var wind := Bed.new(preload("res://assets/sounds/wind.wav"), WIND_DB, 0.6)
var steps := {}  # ground -> Variants
var strokes := Variants.new("stroke", 5)
var jumps := Variants.new("jump", 3)
var lands := Variants.new("land", 3)
var flaps := Variants.new("flap", 4)
var splashes := Variants.new("splash", 3)
var stride_left := 0.0  # metres until the next footstep or stroke
var air_time := 0.0
var dry_time := INF  # s since last in the water


func _ready() -> void:
	if "world" in get_parent():
		seasons = get_parent().world.seasons
	music.stream = MUSIC[season]
	music.volume_db = MUSIC_DB
	music.autoplay = true  # web: Godot resumes the browser's AudioContext on the first click/key
	music.process_mode = PROCESS_MODE_ALWAYS  # plays on in the pause menu (steps and fx pause)
	fading.process_mode = PROCESS_MODE_ALWAYS
	for g in GROUNDS:
		steps[g] = Variants.new("step_" + g, 6)
	for p in [music, fading, fx, wind] + feet:
		add_child(p)


func _process(_delta: float) -> void:
	if seasons and seasons.season != season:
		crossfade(seasons.season)


## Swaps the two music players: the new loop fades in from its start while the old one fades out.
func crossfade(s: int) -> void:
	season = s
	var old := music
	music = fading
	fading = old
	music.stream = MUSIC[s]
	music.volume_linear = 0.0
	music.play()
	if tween:
		tween.kill()  # mid-fade switch: the old loop fades on from where it is
	tween = create_tween().set_parallel()
	tween.tween_property(music, "volume_linear", db_to_linear(MUSIC_DB), FADE)
	tween.tween_property(fading, "volume_linear", 0.0, FADE)
	tween.chain().tween_callback(fading.stop)


## Metres per footstep: longer strides at speed, so cadence goes ~2.8 steps/s walking → ~4.2 sprinting.
static func stride(speed: float) -> float:
	return 1.6 + 0.16 * speed


## Metres per swimming stroke: one every 0.9 s, 0.5 s when sprinting.
static func reach(speed: float) -> float:
	return 2.7 + 0.22 * speed


## `speed`: horizontal; `fall`: downwards (m/s). Returns &"step", &"land", &"splash", &"stroke" or &""
## (for tests).
func update(delta: float, grounded: bool, swimming: bool, speed: float, fall := 0.0) -> StringName:
	if swimming:
		var dived := dry_time > DRY_TIME
		dry_time = 0.0
		air_time = 0.0
		if dived:
			stride_left = reach(speed)
			var hit := clampf((fall + 0.2 * speed) / 10.0, 0.0, 1.0)  # wading in … dropping from the sky
			_play(fx, splashes.next(), lerpf(-17.0, -3.0, hit))
			return &"splash"
		if speed < 0.5:
			stride_left = 0.0
			return &""
		stride_left -= speed * delta
		if stride_left > 0.0:
			return &""
		stride_left += reach(speed)
		_step(strokes.next(), randf_range(-12.0, -9.0))
		return &"stroke"
	if dry_time == 0.0:
		stride_left = 0.0  # out of the water
	dry_time += delta
	if not grounded:
		air_time += delta
		return &""
	var landed := air_time > LAND_AIR_TIME
	air_time = 0.0
	if landed:
		stride_left = stride(speed)
		_play(fx, lands.next(), -4.0)
		_step(steps[_ground()].next(), -6.0)
		return &"land"
	if speed < 0.5:
		stride_left = 0.0  # the first step after standing still comes right away
		return &""
	stride_left -= speed * delta
	if stride_left > 0.0:
		return &""
	stride_left += stride(speed)
	_step(steps[_ground()].next(), randf_range(-9.0, -6.0))
	return &"step"


func jump() -> void:
	air_time = LAND_AIR_TIME + 0.01  # a jump always ends with a landing thud, even onto a ledge
	_play(fx, jumps.next(), -6.0)


func flap() -> void:
	_play(fx, flaps.next(), -8.0)


## The air rushing past while gliding at `speed` m/s; 0 = not gliding.
func glide(speed: float) -> void:
	var k := clampf(inverse_lerp(WIND_SPEED.x, WIND_SPEED.y, speed), 0.0, 1.0)
	wind.want = pow(k, 0.7)
	if speed > 0.0:  # keeps its pitch while it dies away
		wind.pitch = 0.85 + 0.5 * k


func _ground() -> StringName:
	var walker := get_parent()
	return walker.ground_kind() if walker.has_method(&"ground_kind") else &"grass"


func _step(s: AudioStream, db: float) -> void:
	foot = 1 - foot
	_play(feet[foot], s, db)


func _play(p: AudioStreamPlayer, s: AudioStream, db: float) -> void:
	p.stream = s
	p.volume_db = db
	p.pitch_scale = randf_range(0.9, 1.1)
	p.play()
