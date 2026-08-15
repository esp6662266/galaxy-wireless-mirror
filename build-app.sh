#!/bin/zsh

set -euo pipefail

PROJECT_DIR="${0:A:h}"
BUILD_DIR="$PROJECT_DIR/build"
APP_DIR="$BUILD_DIR/Galaxy Wireless Mirror.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
ICON_SOURCE="$PROJECT_DIR/Assets/AppIcon-1024.png"
ICONSET_DIR="$BUILD_DIR/AppIcon.iconset"

/bin/mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$ICONSET_DIR"
/bin/cp "$PROJECT_DIR/AppInfo.plist" "$CONTENTS_DIR/Info.plist"

/usr/bin/sips -z 16 16 "$ICON_SOURCE" --out "$ICONSET_DIR/icon_16x16.png" >/dev/null
/usr/bin/sips -z 32 32 "$ICON_SOURCE" --out "$ICONSET_DIR/icon_16x16@2x.png" >/dev/null
/usr/bin/sips -z 32 32 "$ICON_SOURCE" --out "$ICONSET_DIR/icon_32x32.png" >/dev/null
/usr/bin/sips -z 64 64 "$ICON_SOURCE" --out "$ICONSET_DIR/icon_32x32@2x.png" >/dev/null
/usr/bin/sips -z 128 128 "$ICON_SOURCE" --out "$ICONSET_DIR/icon_128x128.png" >/dev/null
/usr/bin/sips -z 256 256 "$ICON_SOURCE" --out "$ICONSET_DIR/icon_128x128@2x.png" >/dev/null
/usr/bin/sips -z 256 256 "$ICON_SOURCE" --out "$ICONSET_DIR/icon_256x256.png" >/dev/null
/usr/bin/sips -z 512 512 "$ICON_SOURCE" --out "$ICONSET_DIR/icon_256x256@2x.png" >/dev/null
/usr/bin/sips -z 512 512 "$ICON_SOURCE" --out "$ICONSET_DIR/icon_512x512.png" >/dev/null
/bin/cp "$ICON_SOURCE" "$ICONSET_DIR/icon_512x512@2x.png"
/usr/bin/iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns"

/usr/bin/swiftc -O -target arm64-apple-macos13.0 -framework AppKit \
  "$PROJECT_DIR/Sources/main.swift" -o "$BUILD_DIR/GalaxyWirelessMirror-arm64"
/usr/bin/swiftc -O -target x86_64-apple-macos13.0 -framework AppKit \
  "$PROJECT_DIR/Sources/main.swift" -o "$BUILD_DIR/GalaxyWirelessMirror-x86_64"
/usr/bin/lipo -create \
  "$BUILD_DIR/GalaxyWirelessMirror-arm64" \
  "$BUILD_DIR/GalaxyWirelessMirror-x86_64" \
  -output "$MACOS_DIR/GalaxyWirelessMirror"

/usr/bin/codesign --force --sign - "$APP_DIR"

echo "$APP_DIR"
