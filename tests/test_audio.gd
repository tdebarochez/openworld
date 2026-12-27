extends SceneTree
# Run: godot --headless --path . -s tests/test_audio.gd
# Footstep cadence, landing detection, splashes and swimming strokes, variants never twice in a row, the
# wind of a glide, one looping music per season and the crossfade on a switch.

var a
var frames := 0


func _initialize() -> void:
	a = load("res://audio.gd").new()
	a.seasons = load("res://seasons.gd").new()  # stands in for the world's
	root.add_child(a)


func _process(_delta: float) -> bool:
	frames += 1
	if frames == 1:  # after a's _ready
		_check_sounds()
		a.seasons.season = a.seasons.Season.WINTER  # as seasons.set_season() would
	elif frames == 3:  # a's _process has seen the switch
		assert(a.music.stream == a.MUSIC[a.seasons.Season.WINTER], "winter loop not started")
		assert(a.fading.stream == a.MUSIC[a.seasons.Season.SUMMER] and a.fading.playing, "summer not fading out")
		a.tween.custom_step(a.FADE + 0.1)  # skip to the end of the crossfade
		assert(a.music.playing and absf(a.music.volume_db - a.MUSIC_DB) < 0.01, "winter not at full volume")
		assert(not a.fading.playing, "summer still playing")
		a.seasons.free()
		print("AUDIO OK")
		quit()
	return false


func _check_sounds() -> void:
	for s: int in a.seasons.Season.values():  # each season has its own looping stream
		var wav: AudioStreamWAV = a.MUSIC[s]
		assert(wav.loop_mode == AudioStreamWAV.LOOP_FORWARD, "music does not loop")
		assert(a.MUSIC.count(wav) == 1, "two seasons share a loop")
		print("music %d: %.1f s, loop %d..%d" % [s, wav.get_length(), wav.loop_begin, wav.loop_end])
	assert(a.music.stream == a.MUSIC[a.seasons.Season.SUMMER] and a.music.playing)

	var walk := _count(8.0, true, false)
	var sprint := _count(20.0, true, false)
	print("steps per 10 s: walk ", walk, ", sprint ", sprint)
	assert(walk >= 25 and walk <= 32)
	assert(sprint > walk + 8)
	assert(_count(0.0, true, false) == 0)   # standing still
	assert(_count(8.0, false, false) == 0)  # airborne
	assert(_count(8.0, true, true) == 0)    # swimming

	for v in [a.jumps, a.lands, a.flaps, a.strokes, a.splashes] + a.steps.values():
		assert(v.streams.size() >= 3)
		var heard := {}
		var before: AudioStream = null
		for i in 200:
			var s: AudioStream = v.next()
			assert(s != null and s != before, "the same take twice in a row")
			before = s
			heard[s] = true
		assert(heard.size() == v.streams.size(), "a take never plays")
	assert(a.steps.size() == a.GROUNDS.size())

	# Into the water: one splash, louder from high up, then strokes while moving; none for a mere bob.
	a.update(1.0, true, false, 0.0)
	assert(a.update(1 / 60.0, false, true, 4.0) == &"splash")
	var wading: float = a.fx.volume_db
	assert(_count(4.0, false, true, &"stroke") in range(9, 14))
	assert(_count(10.0, false, true, &"stroke") in range(18, 23))
	assert(_count(0.0, false, true, &"stroke") == 0)
	a.update(0.1, true, false, 0.0)
	assert(a.update(1 / 60.0, false, true, 0.0) == &"", "bobbing splashes")
	a.update(1.0, false, false, 0.0)
	assert(a.update(1 / 60.0, false, true, 4.0, 12.0) == &"splash")
	assert(a.fx.volume_db > wading + 6.0, "a dive no louder than wading in")

	# Wind: louder and higher the faster the glide; stops after it.
	a.glide(14.0)
	var cruise: float = a.wind.want
	a.glide(34.0)
	assert(cruise > 0.2 and cruise < 0.8 and a.wind.want == 1.0)
	a.wind._process(1.0)
	assert(a.wind.playing() and a.wind.level == 1.0)
	var first: int = a.wind.current
	a.wind._process(a.wind.left)  # the end of one copy is the start of the next, over it
	assert(a.wind.current != first and a.wind.players[0].playing and a.wind.players[1].playing)
	a.glide(0.0)
	a.wind._process(1.0)
	assert(not a.wind.playing(), "wind after the glide")

	a.update(0.1, false, false, 0.0)  # small bump: no thud
	assert(a.update(1 / 60.0, true, false, 0.0) == &"")
	a.jump()  # landing after a jump always thuds
	assert(a.update(1 / 60.0, true, false, 8.0) == &"land")
	for i in 40:
		a.update(1 / 60.0, false, false, 0.0)
	assert(a.update(1 / 60.0, true, false, 0.0) == &"land")


func _count(speed: float, grounded: bool, swimming: bool, what := &"step") -> int:
	if not swimming:
		a.update(1 / 60.0, true, false, 0.0)  # reset: standing on the ground
	var n := 0
	for i in 600:
		n += int(a.update(1 / 60.0, grounded, swimming, speed) == what)
	return n
