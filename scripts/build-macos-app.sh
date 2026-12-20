#!/bin/zsh
# Builds "Wrist Camera Connect.app" into dist/ from the Swift package.
# Usage: scripts/build-macos-app.sh [debug|release]   (default: release)
# Release builds are universal (Apple silicon and Intel).
set -euo pipefail

CONFIG=${1:-release}
NAME="Wrist Camera Connect"          # display name: change here and in AppInfo.name
EXECUTABLE="WristCameraConnect"
BUNDLE_ID="local.WristCameraConnect" # placeholder until there's a real identifier
ROOT=${0:A:h:h}
# The version lives in one place, shared with the Windows build: AppInfo.swift.
APPINFO="$ROOT/Sources/WristCameraConnectCore/AppInfo.swift"
VERSION=$(sed -n 's/.*static let version = "\(.*\)".*/\1/p' "$APPINFO")
BUILD=$(sed -n 's/.*static let build = \([0-9]*\).*/\1/p' "$APPINFO")

cd "$ROOT"
ARCHS=()
[[ "$CONFIG" == release ]] && ARCHS=(--arch arm64 --arch x86_64)
swift build -c "$CONFIG" "${ARCHS[@]}" --product "$EXECUTABLE"
BIN=$(swift build -c "$CONFIG" "${ARCHS[@]}" --show-bin-path)

APP="$ROOT/dist/$NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/$EXECUTABLE" "$APP/Contents/MacOS/$EXECUTABLE"
[[ -f "$ROOT/assets/AppIcon.icns" ]] && cp "$ROOT/assets/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>$NAME</string>
    <key>CFBundleDisplayName</key><string>$NAME</string>
    <key>CFBundleExecutable</key><string>$EXECUTABLE</string>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$BUILD</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.photography</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPhotoLibraryAddUsageDescription</key><string>Wrist Camera Connect adds the photos you choose from your watch to your Photos library.</string>
    <key>NSPhotoLibraryUsageDescription</key><string>Wrist Camera Connect adds the photos you choose from your watch to your Photos library.</string>
    <key>NSHumanReadableCopyright</key><string>Casio and WQV are trademarks of Casio Computer Co., Ltd. Not affiliated with Casio.</string>
</dict>
</plist>
PLIST

codesign --force --sign - --timestamp=none "$APP" >/dev/null
echo "built: $APP"
