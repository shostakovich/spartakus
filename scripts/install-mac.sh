#!/bin/sh
# Builds a signed Release version for this Mac (team from the project, profiles created automatically)
# and installs it to /Applications.
set -e
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
DERIVED=.build/InstallMac

xcodebuild -project Spartakus.xcodeproj -scheme Spartakus -configuration Release \
  -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$DERIVED" \
  -allowProvisioningUpdates build -quiet

APP="$DERIVED/Build/Products/Release/Spartakus.app"
codesign --verify --strict "$APP"
pkill -x Spartakus 2>/dev/null || true
rm -rf /Applications/Spartakus.app
ditto "$APP" /Applications/Spartakus.app
echo "Installed /Applications/Spartakus.app"
