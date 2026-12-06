#!/usr/bin/env bash
# Run ON A MAC (or via: ssh <mac> 'bash -s' < tools/mac-build.sh after copying the repo).
# Generates the Xcode project and builds Palmkeep for the visionOS simulator with the real SDK,
# so compile errors show up without needing the headset or a signing team.
#   tools/mac-build.sh            # simulator build (no signing)
#   tools/mac-build.sh device     # device build (needs DEVELOPMENT_TEAM set in project.yml or Xcode)
set -euo pipefail
cd "$(dirname "$0")/.."
command -v xcodebuild >/dev/null || { echo "Xcode is not installed"; exit 1; }
xcodebuild -version
if ! command -v xcodegen >/dev/null; then
  if command -v brew >/dev/null; then brew install xcodegen; else echo "Install XcodeGen (brew install xcodegen)"; exit 1; fi
fi
xcodegen generate
if [ "${1:-sim}" = "device" ]; then
  xcodebuild -project Palmkeep.xcodeproj -scheme Palmkeep -destination 'generic/platform=visionOS' -configuration Debug build | tail -40
else
  xcodebuild -project Palmkeep.xcodeproj -scheme Palmkeep -destination 'generic/platform=visionOS Simulator' \
    -configuration Debug CODE_SIGNING_ALLOWED=NO build 2>&1 | grep -E "error:|warning:|BUILD (SUCCEEDED|FAILED)" | sort -u | head -80
fi
