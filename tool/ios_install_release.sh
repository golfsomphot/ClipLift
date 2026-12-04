#!/bin/sh
# Build a signed Release app and install + launch it on the cabled iPhone.
# Usage: tool/ios_install_release.sh [device-udid]
# Without an argument it uses the first physical iPhone that is connected by cable or available over Wi-Fi.
set -e
cd "$(dirname "$0")/.."
DEVICE="${1:-$(xcrun devicectl list devices 2>/dev/null | awk '/physical/ && (/connected/ || /available/) {for (i=1;i<=NF;i++) if ($i ~ /^[0-9A-F]{8}-[0-9A-F]{16}$/) {print $i; exit}}')}"
[ -n "$DEVICE" ] || { echo "No iPhone found. Unlock it and connect the cable (or keep it on the same Wi-Fi as this Mac)."; exit 1; }
echo "Device: $DEVICE"

CACHE_DIR=build/ios_release_cache
mkdir -p "$CACHE_DIR"

pub_inputs_hash() {
  shasum -a 256 pubspec.yaml pubspec.lock packages/video_enhancer_native/pubspec.yaml | shasum -a 256 | awk '{print $1}'
}

pod_inputs_hash() {
  # Flutter rewrites date_created on every config build; it does not change the plugin list.
  plugin_hash=$(sed -E 's/"date_created":"[^"]*"/"date_created":""/' .flutter-plugins-dependencies | shasum -a 256 | awk '{print $1}')
  {
    shasum -a 256 ios/Podfile ios/Podfile.lock packages/video_enhancer_native/ios/video_enhancer_native.podspec
    printf '%s\n' "$plugin_hash"
  } | shasum -a 256 | awk '{print $1}'
}

PUB_STAMP="$CACHE_DIR/pub.sha256"
if [ ! -f .dart_tool/package_config.json ] || [ ! -f pubspec.lock ] || \
  [ ! -f "$PUB_STAMP" ] || [ "$(cat "$PUB_STAMP")" != "$(pub_inputs_hash)" ]; then
  flutter pub get
  pub_inputs_hash > "$PUB_STAMP"
else
  echo "Flutter dependencies unchanged; skipping pub get."
fi

flutter build ios --release --config-only --no-pub

POD_STAMP="$CACHE_DIR/pods.sha256"
if [ ! -f ios/Pods/Manifest.lock ] || [ ! -f ios/Podfile.lock ] || \
  ! cmp -s ios/Podfile.lock ios/Pods/Manifest.lock || [ ! -f "$POD_STAMP" ] || \
  [ "$(cat "$POD_STAMP")" != "$(pod_inputs_hash)" ]; then
  (cd ios && pod install)
  pod_inputs_hash > "$POD_STAMP"
else
  echo "iOS Pods unchanged; skipping pod install."
fi

BUILD_LOG="$CACHE_DIR/xcodebuild.log"
echo "Building Release app..."
if xcodebuild -workspace ios/Runner.xcworkspace -scheme Runner -configuration Release \
  -destination "id=$DEVICE" -allowProvisioningUpdates -derivedDataPath build/ios_device build > "$BUILD_LOG" 2>&1; then
  grep -E "BUILD SUCCEEDED" "$BUILD_LOG" || true
else
  grep -E " error:|BUILD FAILED" "$BUILD_LOG" | grep -v "NSBonjour\|NSLocalNetwork" || tail -n 40 "$BUILD_LOG"
  echo "Release build failed. See $BUILD_LOG"
  exit 1
fi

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
