extends Node
## A continuous background sound (rain, wind) whose loudness follows `want`, 0..1; silent and stopped at 0.
## Its WAV fades in and out over OVERLAP s (tools/make_sounds.py, bed()): two players take turns, each
## starting as the other fades out. Not a looping WAV, because the web build plays samples and restarts
## a loop from script, with a gap that shows in a steady sound.

const OVERLAP := 1.5  # s

var db := 0.0  # volume at level 1
var ease_time := 1.0  # s from silence to full
var want := 0.0
var level := 0.0  # current loudness, easing towards `want`
var pitch := 1.0
var players: Array[AudioStreamPlayer] = [AudioStreamPlayer.new(), AudioStreamPlayer.new()]
var current := 0
var left := 0.0  # s of sound before the other player takes over


func _init(stream: AudioStream, db_: float, ease_time_: float) -> void:
	db = db_
	ease_time = ease_time_
	for p in players:
		p.stream = stream
		add_child(p)


func _process(delta: float) -> void:
	var was := level
	level = move_toward(level, want, delta / ease_time)
	if level <= 0.0:
		if was > 0.0:
			for p in players:
				p.stop()
		return
	left -= delta * pitch
	if was <= 0.0:
		_start(OVERLAP)  # past the WAV's own fade-in: `level` does it
	elif left <= 0.0:
		current = 1 - current
		_start(0.0)
	for p in players:
		p.volume_db = db + linear_to_db(level)
		p.pitch_scale = pitch


func _start(from: float) -> void:
	players[current].play(from)
	left = players[current].stream.get_length() - OVERLAP - from


func playing() -> bool:
	return players[0].playing or players[1].playing
