#!/bin/bash
# Builds Palmkeep with the real visionOS SDK, no signing: the simulator app (for showcase.sh) and an
# unsigned device .ipa that sideloading tools (iloader) sign themselves. Used by codemagic.yaml.
set -euo pipefail
cd "$(dirname "$0")/../.."
xcodebuild -version
xcodebuild -showsdks | grep -qi xros || xcodebuild -downloadPlatform visionOS
command -v xcodegen >/dev/null || brew install xcodegen
xcodegen generate

build() {  # destination, configuration, log
  set +e
  xcodebuild -project Palmkeep.xcodeproj -scheme Palmkeep -destination "$1" -configuration "$2" \
    -derivedDataPath build CODE_SIGNING_ALLOWED=NO build > "$3" 2>&1
  set -e
  grep -E "error:|BUILD (SUCCEEDED|FAILED)" "$3" || true
  grep -q "BUILD SUCCEEDED" "$3"
}
[ "${SKIP_SIMULATOR:-0}" = 1 ] || build 'generic/platform=visionOS Simulator' Debug build.log
build 'generic/platform=visionOS' Release device.log

app=$(find build/Build/Products -name Palmkeep.app -path "*Release-xros/*" | head -1)
rm -rf Payload && mkdir Payload && cp -R "$app" Payload/
zip -qry Palmkeep-unsigned.ipa Payload && ls -la Palmkeep-unsigned.ipa
