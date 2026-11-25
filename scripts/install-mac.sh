#!/bin/sh
# Builds a Release version for this Mac, signs it ad hoc (no developer certificate needed) and installs it
# to /Applications. HealthKit is left out: macOS refuses to launch ad hoc builds with that entitlement.
set -e
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
DERIVED=.build/InstallMac

xcodebuild -project Spartakus.xcodeproj -scheme Spartakus -configuration Release \
  -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$DERIVED" \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= \
  CODE_SIGN_ENTITLEMENTS=Config/Spartakus-macOS-local.entitlements \
  build -quiet

APP="$DERIVED/Build/Products/Release/Spartakus.app"
codesign --verify --strict "$APP"
pkill -x Spartakus 2>/dev/null || true
rm -rf /Applications/Spartakus.app
ditto "$APP" /Applications/Spartakus.app
echo "Installed /Applications/Spartakus.app"
