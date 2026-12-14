#!/bin/sh
# Builds an unsigned Kvanta.ipa for AltStore (it re-signs on install).
set -e
cd "$(dirname "$0")"
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodegen generate >/dev/null
xcodebuild -project Kvanta.xcodeproj -scheme Kvanta -configuration Release -sdk iphoneos -derivedDataPath build CODE_SIGNING_ALLOWED=NO build | grep -E "error|BUILD"
rm -rf Payload Kvanta.ipa && mkdir Payload
cp -R build/Build/Products/Release-iphoneos/Kvanta.app Payload/
zip -qr Kvanta.ipa Payload && rm -rf Payload
ls -lh Kvanta.ipa
