#!/usr/bin/env bash
# Compiles Palmkeep's real game + tracking code on Linux against framework stubs, then
# (unless --typecheck-only) builds and runs the headless bot that plays a full game.
# Needs Docker; uses the official swift:6.1 image.
#   tools/headless/build.sh                 # build + play
#   tools/headless/build.sh --typecheck-only   # type-check ALL app code, SwiftUI included
#   FRAMES=1 tools/headless/build.sh        # also write top-down frames of wave 5
#   BALANCE_ONLY=1 RUNS=8 tools/headless/build.sh  # just the balance report
#   ONLY=placement,float tools/headless/build.sh   # just those checks
#   DOCKER_ARGS="--cpus=4" tools/headless/build.sh  # on part of the machine
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
MODE="${1:-run}"
docker run --rm ${DOCKER_ARGS:-} -e BALANCE_ONLY="${BALANCE_ONLY:-0}" -e RUNS="${RUNS:-6}" -e NO_ART="${NO_ART:-0}" -e SHOTS="${SHOTS:-0}" -e SHOT_SET="${SHOT_SET:-}" -e BATTLE_LOG="${BATTLE_LOG:-0}" -e ONLY="${ONLY:-}" -v "$ROOT":/src -w /src swift:6.1-noble bash -euo pipefail -c '
OUT=/tmp/headless; mkdir -p $OUT/mods; cd /src
S=tools/headless/Stubs
FLAGS="-swift-version 5 -O -D DEBUG"
lib() { swiftc $FLAGS -parse-as-library -emit-library -emit-module -module-name "$1" -emit-module-path $OUT/mods/$1.swiftmodule -I $OUT/mods -L $OUT/mods -o $OUT/mods/lib$1.so "${@:2}"; }
lib UIKit $S/UIKit.swift
lib RealityKit $S/RealityKit.swift -lUIKit
for m in ARKit simd QuartzCore; do lib $m $S/$m.swift -lRealityKit -lUIKit; done
GAME=$(ls Palmkeep/Game/*.swift Palmkeep/Tracking/*.swift)
LIBS="-lRealityKit -lARKit -lsimd -lUIKit -lQuartzCore -lSwiftUI"
if [ "'"$MODE"'" = "--typecheck-only" ]; then
  # Everything, including the SwiftUI app/HUD files, against the stubs.
  lib SwiftUI $S/SwiftUI.swift -lRealityKit -lUIKit
  swiftc $FLAGS -parse-as-library -typecheck -I $OUT/mods $(ls Palmkeep/*/*.swift) && echo TYPECHECK_OK
  exit 0
fi
lib SwiftUI $S/SwiftUIGame.swift -lRealityKit -lUIKit
swiftc $FLAGS -I $OUT/mods -L $OUT/mods $LIBS -o $OUT/palmkeep-headless $GAME tools/headless/Harness/*.swift
echo BUILD_OK
cd /src
set +e
LD_LIBRARY_PATH=$OUT/mods $OUT/palmkeep-headless
status=$?
chown -R $(stat -c %u:%g /src) /src/tools/headless/out 2>/dev/null
exit $status
'
