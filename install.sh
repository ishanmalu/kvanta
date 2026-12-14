#!/bin/sh
# Builds Kvanta, signs it with your Apple ID (Xcode → Settings → Accounts) and installs
# it on the iPad over the cable. Free Apple ID: re-run every 7 days (your notes are kept).
set -e
cd "$(dirname "$0")"
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer

# The team ID is the OU of the "Apple Development" certificate Xcode makes for your Apple ID.
TEAM=${TEAM:-$(security find-certificate -a -c "Apple Development" -p 2>/dev/null \
  | openssl x509 -noout -subject 2>/dev/null | sed -n 's/.*OU *= *\([A-Z0-9]\{10\}\).*/\1/p' | head -1)}
# No certificate yet? Use the team from Xcode's Accounts; the build creates the certificate.
[ -z "$TEAM" ] && TEAM=$(defaults read com.apple.dt.Xcode IDEProvisioningTeamByIdentifier 2>/dev/null | sed -n 's/.*teamID = \([A-Z0-9]*\);.*/\1/p' | head -1)
if [ -z "$TEAM" ]; then
  echo "No Apple Development certificate yet."
  echo "Open Xcode → Settings → Accounts → + → Apple ID, sign in, then select your team and"
  echo "click 'Manage Certificates…' → + → Apple Development. Then run ./install.sh again."
  exit 1
fi

# Prefer an iPad when an iPhone is plugged in too (DEVICE=<udid> to pick one yourself).
LIST=$(xcrun devicectl list devices 2>/dev/null | awk '/physical/ && / (available|connected) /')
pick() { awk '{for(i=1;i<=NF;i++) if ($i ~ /^[0-9A-F]{8}-[0-9A-F]{16}$/) print $i}' | head -1; }
DEVICE=${DEVICE:-$(echo "$LIST" | grep -i ipad | pick)}
[ -z "$DEVICE" ] && DEVICE=$(echo "$LIST" | pick)
[ -z "$DEVICE" ] && { echo "Plug in the iPad, unlock it and tap Trust."; exit 1; }

echo "Team $TEAM → device $DEVICE"
xcodegen generate >/dev/null
xcodebuild -project Kvanta.xcodeproj -scheme Kvanta -configuration Release \
  -destination "id=$DEVICE" -derivedDataPath build/device \
  -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
  DEVELOPMENT_TEAM="$TEAM" CODE_SIGN_STYLE=Automatic build 2>&1 | grep -E "error|BUILD" 
xcrun devicectl device install app --device "$DEVICE" build/device/Build/Products/Release-iphoneos/Kvanta.app
echo "Installed. It runs until $(date -v+7d '+%a %d %b') — run ./install.sh again before then."
