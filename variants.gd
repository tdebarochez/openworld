extends RefCounted
## The numbered takes of one sound, res://assets/sounds/<name>_1.wav to <name>_<count>.wav: next() draws
## one at random, never the same twice in a row.

var streams: Array[AudioStream] = []
var last := -1


func _init(name: String, count: int) -> void:
	for i in count:
		streams.append(load("res://assets/sounds/%s_%d.wav" % [name, i + 1]))


func next() -> AudioStream:
	last = randi() % streams.size() if last < 0 else (last + 1 + randi() % (streams.size() - 1)) % streams.size()
	return streams[last]
