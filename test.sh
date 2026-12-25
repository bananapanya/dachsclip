#!/bin/bash
# Builds the app, then runs the parts of its self-check side by side. The timed part runs alone.
set -euo pipefail
cd "$(dirname "$0")"
build="${1:-$PWD/build}"
bash build.sh "$build"
app="$build/DachsClip.app/Contents/MacOS/DachsClip"
jobs=()
for part in search reading vault history pasting keys typing watching words writing using update; do
  "$app" --check "$part" & jobs+=($!)
done
failed=0
for job in "${jobs[@]}"; do wait "$job" || failed=1; done
"$app" --check speed || failed=1
exit $failed
