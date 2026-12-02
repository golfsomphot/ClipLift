#!/bin/sh
# Build a signed Release app and install + launch it on the cabled iPhone.
# Usage: tool/ios_install_release.sh [device-udid]
# Without an argument it uses the first physical iPhone that is connected by cable or available over Wi-Fi.
set -e
cd "$(dirname "$0")/.."
DEVICE="${1:-$(xcrun devicectl list devices 2>/dev/null | awk '/physical/ && (/connected/ || /available/) {for (i=1;i<=NF;i++) if ($i ~ /^[0-9A-F]{8}-[0-9A-F]{16}$/) {print $i; exit}}')}"
[ -n "$DEVICE" ] || { echo "No iPhone found. Unlock it and connect the cable (or keep it on the same Wi-Fi as this Mac)."; exit 1; }
echo "Device: $DEVICE"

flutter pub get
flutter build ios --release --config-only
(cd ios && pod install)
xcodebuild -workspace ios/Runner.xcworkspace -scheme Runner -configuration Release \
  -destination "id=$DEVICE" -allowProvisioningUpdates -derivedDataPath build/ios_device build \
  | grep -E " error:|BUILD (SUCCEEDED|FAILED)" | grep -v "NSBonjour\|NSLocalNetwork" || true

APP=build/ios_device/Build/Products/Release-iphoneos/Runner.app
[ -d "$APP" ] || { echo "Build failed (no Runner.app)."; exit 1; }
xcrun devicectl device install app --device "$DEVICE" "$APP"
LAUNCH_LOG=$(xcrun devicectl device process launch --device "$DEVICE" com.cliplift.app 2>&1) && { echo "$LAUNCH_LOG" | tail -1; exit 0; }
echo ""
if echo "$LAUNCH_LOG" | grep -q "Locked"; then
  echo "Installed, but the iPhone is locked. Unlock it and tap the ClipLift icon."
  exit 0
fi
echo "Installed, but launch failed. On the iPhone open: Settings > General > VPN & Device Management"
echo "> Developer App > Trust, then tap the ClipLift icon."
exit 1
