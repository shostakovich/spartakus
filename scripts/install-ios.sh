#!/bin/sh
# Builds a signed version for the connected iPhone, installs and launches it.
# Usage: scripts/install-ios.sh [device-name-or-udid]   (defaults to the first available device)
set -e
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
DERIVED=.build/iOSDevice
DEVICE="${1:-$(xcrun devicectl list devices 2>/dev/null | grep -E "available|connected" | grep -oE "[0-9A-F]{8}-[0-9A-F]{16}" | head -1)}"
[ -n "$DEVICE" ] || { echo "No iPhone found. Connect and unlock it."; exit 1; }

xcodebuild -project Spartakus.xcodeproj -scheme Spartakus -configuration Debug \
  -destination 'generic/platform=iOS' -derivedDataPath "$DERIVED" \
  -allowProvisioningUpdates -allowProvisioningDeviceRegistration build -quiet

xcrun devicectl device install app --device "$DEVICE" "$DERIVED/Build/Products/Debug-iphoneos/Spartakus.app" >/dev/null
xcrun devicectl device process launch --device "$DEVICE" de.rocu.spartakus >/dev/null
echo "Installed and launched on $DEVICE"
