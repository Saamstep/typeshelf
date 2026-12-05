#!/bin/bash
# Builds Typeshelf.app into ./build. Pass --install to copy it to /Applications.
# Environment: VERSION (default 1.0), BUILD_NUMBER (default 1), and
# UNIVERSAL=1 to build for both arm64 and x86_64 (default: this Mac only).
set -euo pipefail
cd "$(dirname "$0")/.."

APP="build/Typeshelf.app"
VERSION="${VERSION:-1.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
# Both end up in Info.plist, so reject anything that isn't a plain version.
[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+)*(-[0-9A-Za-z.-]+)?$ ]] || { echo "Bad VERSION: $VERSION" >&2; exit 1; }
[[ "$BUILD_NUMBER" =~ ^[0-9]+$ ]] || { echo "Bad BUILD_NUMBER: $BUILD_NUMBER" >&2; exit 1; }

BUILD_FLAGS=(-c release)
if [[ "${UNIVERSAL:-}" == "1" ]]; then
    BUILD_FLAGS+=(--arch arm64 --arch x86_64)
fi
swift build "${BUILD_FLAGS[@]}"
BIN="$(swift build "${BUILD_FLAGS[@]}" --show-bin-path)/Typeshelf"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Typeshelf"
# Debug symbols record the absolute paths of the source files; don't ship them.
strip -S "$APP/Contents/MacOS/Typeshelf"

ICONSET="build/AppIcon.iconset"
rm -rf "$ICONSET"
swift scripts/make-icon.swift "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Typeshelf</string>
    <key>CFBundleDisplayName</key><string>Typeshelf</string>
    <key>CFBundleIdentifier</key><string>app.typeshelf.Typeshelf</string>
    <key>CFBundleExecutable</key><string>Typeshelf</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.graphics-design</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP" >/dev/null
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
    rm -rf "/Applications/Typeshelf.app"
    cp -R "$APP" /Applications/
    echo "Installed to /Applications/Typeshelf.app"
fi
