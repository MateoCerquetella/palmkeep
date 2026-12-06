#!/bin/bash
# Runs the simulator build (from build.sh) in an Apple Vision Pro simulator: the -demo autopilot for a
# smoke test, then -demo showcase for App Store screenshots (3840 x 2160) in shots/appstore.
set -uo pipefail
cd "$(dirname "$0")/../.."
mkdir -p shots/appstore
runtime() { xcrun simctl list runtimes -j | python3 -c 'import json,sys; r=[x for x in json.load(sys.stdin)["runtimes"] if ("visionOS" in x.get("name","") or "xrOS" in x.get("identifier","")) and x.get("isAvailable")]; print(r[-1]["identifier"] if r else "")'; }
rt=$(runtime)
if [ -z "$rt" ]; then xcodebuild -downloadPlatform visionOS; rt=$(runtime); fi
[ -n "$rt" ] || { xcrun simctl list runtimes; exit 1; }
dev=$(xcrun simctl create palmkeep "Apple Vision Pro" "$rt")
xcrun simctl boot "$dev"
xcrun simctl bootstatus "$dev" -b
app=$(find build/Build/Products -name Palmkeep.app -path "*xrsimulator*" | head -1)
xcrun simctl install "$dev" "$app"

# Smoke test: the autopilot plays a wave; the app must still be running after 70 s.
xcrun simctl launch --console-pty "$dev" dev.palmkeep.app -demo > shots/console.log 2>&1 &
sleep 70
xcrun simctl io "$dev" screenshot shots/demo.png || true
grep -E "models loaded|clips [0-9]+/|has no animation" shots/console.log || true
if ! xcrun simctl spawn "$dev" launchctl list | grep -qi palmkeep; then echo "APP NOT RUNNING"; tail -40 shots/console.log; exit 1; fi

# Showcase: the app freezes each moment and prints PALMKEEP_SHOT <name>; capture it, then move on.
xcrun simctl terminate "$dev" dev.palmkeep.app || true
sleep 2
xcrun simctl launch --console-pty "$dev" dev.palmkeep.app -demo showcase > shots/showcase.log 2>&1 &
taken=""
for i in $(seq 1 1200); do
  sleep 0.5
  name=$(grep -o "PALMKEEP_SHOT [a-z0-9-]*" shots/showcase.log | awk '{print $2}' | tail -1)
  [ -z "$name" ] && continue
  [ "$name" = "done" ] && break
  case " $taken " in *" $name "*) continue;; esac
  sleep 0.6
  xcrun simctl io "$dev" screenshot "shots/appstore/$name.png" || true
  taken="$taken $name"
done
echo "taken:$taken"
[ -n "$taken" ]
