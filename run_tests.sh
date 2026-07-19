#!/usr/bin/env bash
# Run the Cuboria test suite headless.
#
# The --import pass is not optional: Godot resolves `class_name` globals from
# its import cache, so a newly added core script is invisible to the test
# runner (tests silently don't run) until the project is reimported.

set -euo pipefail

GODOT="${GODOT:-$HOME/.local/bin/godot4}"
cd "$(dirname "$0")"

"$GODOT" --headless --import >/dev/null 2>&1 || true

exec "$GODOT" --headless \
	-s addons/gut/gut_cmdln.gd \
	-gdir=res://test \
	-ginclude_subdirs \
	-gexit \
	"$@"
