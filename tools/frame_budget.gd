extends SceneTree
# Run: godot --path . -s tools/frame_budget.gd    (opens a window for a few minutes: leave it in front)
# Frame time on the desktop at 2560x1440, against the budgets of tools/measure_frames.gd: every graphics
# option off, then each one alone. tools/web_frame_budget.sh does the same in a browser.
# Not run in CI, which has no graphics card.

const SIZE := Vector2i(2560, 1440)


func _initialize() -> void:
	if DisplayServer.get_name() == "headless":
		printerr("needs a window: run without --headless")
		quit(1)
		return
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var measure = load("res://tools/measure_frames.gd").new()
	measure.size = SIZE
	measure.finished.connect(func(ok): quit(0 if ok else 1))
	root.add_child(measure)
