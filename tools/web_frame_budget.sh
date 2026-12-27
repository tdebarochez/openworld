#!/usr/bin/env bash
# Time the frames of the web build in Chrome, with every graphics option off then with each one alone,
# and fail when a budget (tools/web_frame_budget.gd, README.md) is exceeded.
#   tools/web_frame_budget.sh    # opens a Chrome window for a few minutes: leave it in front
# GODOT (default: godot) is the Godot binary, with its web export templates; CHROME the browser;
# SIZE (default: 2560x1440) the pixels rendered; CHROME_FLAGS more flags for the browser.
# Assets must have been imported once: godot --headless --path . --import
# Chrome runs with an empty profile and no frame rate limit: a 60 or 120 Hz screen would round the times up.
set -euo pipefail
cd "$(dirname "$0")/.."

chrome=${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}
size=${SIZE:-2560x1440}
tmp=$(mktemp -d)
pids=()
cleanup() {
	for p in ${pids[@]+"${pids[@]}"}; do kill "$p" 2>/dev/null && wait "$p" 2>/dev/null || true; done
	sleep 1  # Chrome still writes its profile while it quits
	rm -rf "$tmp"
}
trap cleanup EXIT

# A copy of the project whose main scene is the measure, exported like the real one.
mkdir "$tmp/project" "$tmp/web"
git ls-files -co --exclude-standard -z | tar --null -T - -cf - | tar -xf - -C "$tmp/project"
cp -R .godot "$tmp/project/"
(
	cd "$tmp/project"
	cp tools/web_frame_budget.gd measure.gd
	printf '[gd_scene format=3]\n[ext_resource type="Script" path="res://measure.gd" id="1"]\n[node name="Measure" type="Node"]\nscript = ExtResource("1")\n' >measure.tscn
	sed -i.bak 's|^run/main_scene=.*|run/main_scene="res://measure.tscn"|' project.godot
	# A canvas of a fixed size, whatever the window's and the screen's.
	printf '\n[display]\n\nwindow/size/viewport_width=%s\nwindow/size/viewport_height=%s\n' "${size%x*}" "${size#*x}" >>project.godot
	sed -i.bak 's|^variant/thread_support=false|&\nhtml/canvas_resize_policy=1|' export_presets.cfg
)
if ! "${GODOT:-godot}" --headless --path "$tmp/project" --export-release Web "$tmp/web/index.html" >"$tmp/log" 2>&1 || [ ! -s "$tmp/web/index.pck" ]; then
	cat "$tmp/log"
	exit 1
fi

port=${PORT:-8061}
python3 -m http.server "$port" --bind 127.0.0.1 -d "$tmp/web" >/dev/null 2>&1 &
pids+=($!)
sleep 1
"$chrome" --user-data-dir="$tmp/profile" --no-first-run --no-default-browser-check --disable-extensions \
	--disable-gpu-vsync --disable-frame-rate-limit --disable-background-timer-throttling \
	--disable-renderer-backgrounding --disable-backgrounding-occluded-windows \
	--autoplay-policy=no-user-gesture-required --mute-audio --window-size=1600,1000 \
	--enable-logging=stderr ${CHROME_FLAGS:-} "http://127.0.0.1:$port/index.html" >"$tmp/chrome" 2>&1 &
pids+=($!)

# The game prints to the browser's console, which Chrome logs as: [...CONSOLE...] "text", source: ...
said() { sed -nE 's/^\[.*CONSOLE.*\] "(.*)", source: .*/\1/p' "$tmp/chrome"; }
for ((i = 0; i < ${LIMIT:-1200}; i++)); do
	if said | grep -q '^DONE' || ! kill -0 "${pids[1]}" 2>/dev/null; then break; fi
	sleep 1
done
said
said | grep -q '^DONE: OK'
