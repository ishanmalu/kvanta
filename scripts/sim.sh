#!/bin/sh
# Build for the iPad mini simulator, install, launch with debug flags, screenshot.
# usage: scripts/sim.sh out.png [launch flags...]
set -e
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
DEV=985CCB65-51D3-4634-BFC6-54E641D1BE94
OUT=$1; shift
if [ -z "$NOBUILD" ]; then
  xcodegen generate >/dev/null
  xcodebuild -project Kvanta.xcodeproj -scheme Kvanta -configuration Debug -sdk iphonesimulator -destination "id=$DEV" -derivedDataPath build/sim build 2>&1 | grep -E "error:|BUILD" | head -30
fi
xcrun simctl boot $DEV 2>/dev/null || true
xcrun simctl install $DEV build/sim/Build/Products/Debug-iphonesimulator/Kvanta.app
xcrun simctl terminate $DEV dev.ishanmalu.kvanta 2>/dev/null || true
xcrun simctl launch $DEV dev.ishanmalu.kvanta "$@" >/dev/null
sleep ${WAIT:-4}
xcrun simctl io $DEV screenshot "$OUT" >/dev/null 2>&1
echo "shot $OUT"
