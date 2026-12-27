#!/usr/bin/env bash
# Weigh the game data of the web build (index.pck) and fail when a part is over its budget.
#   tools/web_budget.sh
# GODOT (default: godot) is the Godot binary. No export templates needed.
# Assets must have been imported once: godot --headless --path . --import
# The budgets, in kB (1000 bytes), are also listed in README.md.
set -euo pipefail
cd "$(dirname "$0")/.."

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
if ! "${GODOT:-godot}" --headless --path . --export-pack Web "$tmp/index.pck" >"$tmp/log" 2>&1 || [ ! -s "$tmp/index.pck" ]; then
	cat "$tmp/log"
	exit 1
fi

# Size of the imported files with one of these extensions, as they are stored in the pack.
weigh() {
	git ls-files -co --exclude-standard '*.import' | while read -r f; do
		grep '^dest_files' "$f" | { grep -oE "\.godot/imported/[^\"]+\.($1)\"" || true; } | tr -d '"'
	done | sort -u | while read -r f; do wc -c <"$f"; done | awk '{ s += $1 } END { print s + 0 }'
}

failed=0
check() { # name, bytes, budget in kB
	local verdict=OK
	if [ "$2" -gt $(($3 * 1000)) ]; then
		verdict="OVER BUDGET"
		failed=1
	fi
	printf '%-16s %6d kB / %5d kB  %s\n' "$1" $((($2 + 500) / 1000)) "$3" "$verdict"
}

textures=$(weigh 'ctex|ctexarray')
sounds=$(weigh 'sample|oggvorbisstr|mp3str')
models=$(weigh 'scn|mesh|res')
total=$(($(wc -c <"$tmp/index.pck")))
check textures "$textures" 28000
check sounds "$sounds" 12000
check models "$models" 9000
check "code and rest" $((total - textures - sounds - models)) 1000
check total "$total" 50000
exit $failed
