#!/usr/bin/env bash
# Plays the game headless with SHOTS=1, then renders every snapshot as the player would see it.
#   tools/screenshots/run.sh                 # play + render all shots into tools/headless/out/screens
#   tools/screenshots/run.sh --render-only 08-wave5-warlord   # re-render chosen shots
# Needs Docker (for the harness), Blender (BLENDER=...) and Pillow (PYTHON=...).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BLENDER="${BLENDER:-$HOME/Developer/tools/blender/blender}"
PYTHON="${PYTHON:-$HOME/Developer/tools/usd-venv/bin/python}"
export ROOT
SHOTS="$ROOT/tools/headless/out/shots"
OUT="$ROOT/tools/headless/out/screens"
if [ "${1:-}" = "--render-only" ]; then shift; else
  rm -rf "$SHOTS"
  SHOTS=1 BALANCE_ONLY=0 RUNS=1 "$ROOT/tools/headless/build.sh" | grep -E "📸|✗|ALL CHECKS|FAILED" || true
fi
mkdir -p "$OUT"
names=("$@")
[ ${#names[@]} -eq 0 ] && names=($(cd "$SHOTS" && ls *.json | sed 's/\.json$//'))
for n in "${names[@]}"; do "$PYTHON" "$ROOT/tools/screenshots/hud_mock.py" "$SHOTS/$n.json" "$OUT/hud_$n.png"; done
"$BLENDER" -b --factory-startup -noaudio --python "$ROOT/tools/screenshots/render_shot.py" -- \
  "$ROOT/Palmkeep/Resources/Models" "$SHOTS" "$OUT" "${names[@]}" 2>&1 | grep -E "SHOT|Error|Traceback|line [0-9]+" || true
