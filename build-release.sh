#!/bin/zsh

set -euo pipefail

PROJECT_DIR=${0:A:h}
BUILD_DIR="$PROJECT_DIR/build"
DOWNLOAD_DIR="$BUILD_DIR/downloads"
EXTRACT_DIR="$BUILD_DIR/extracted"
APP_DIR="$BUILD_DIR/Galaxy Wireless Mirror.app"
STAGING_DIR="$BUILD_DIR/dmg"
RELEASE_DIR="$PROJECT_DIR/release"
OUTPUT_DMG="$RELEASE_DIR/Galaxy-Wireless-Mirror-v1.1.0.dmg"

SCRCPY_VERSION="4.1"
ARM_ARCHIVE="scrcpy-macos-aarch64-v${SCRCPY_VERSION}.tar.gz"
INTEL_ARCHIVE="scrcpy-macos-x86_64-v${SCRCPY_VERSION}.tar.gz"
ARM_SHA256="20fd47c9014dd5e0fa77091f3cb7adbda8445a360c4584aeaa0150b5b3988ff3"
INTEL_SHA256="ee2a7223bc8dbdc4f482db1134bcf441178dafb833492b71ca4c22090c58ce72"
RELEASE_BASE="https://github.com/Genymobile/scrcpy/releases/download/v${SCRCPY_VERSION}"

for tool in curl tar shasum hdiutil codesign; do
  command -v "$tool" >/dev/null || { print -u2 "필수 도구가 없습니다: $tool"; exit 1; }
done

/bin/mkdir -p "$DOWNLOAD_DIR" "$EXTRACT_DIR" "$RELEASE_DIR"

download_if_needed() {
  local archive=$1
  local checksum=$2
  local target="$DOWNLOAD_DIR/$archive"
  if [[ ! -f "$target" ]] || ! print "$checksum  $target" | /usr/bin/shasum -a 256 -c - >/dev/null 2>&1; then
    /usr/bin/curl -fL "$RELEASE_BASE/$archive" -o "$target"
  fi
  print "$checksum  $target" | /usr/bin/shasum -a 256 -c -
}

download_if_needed "$ARM_ARCHIVE" "$ARM_SHA256"
download_if_needed "$INTEL_ARCHIVE" "$INTEL_SHA256"

/bin/rm -rf "$EXTRACT_DIR" "$STAGING_DIR"
/bin/mkdir -p "$EXTRACT_DIR" "$STAGING_DIR"
/usr/bin/tar -xzf "$DOWNLOAD_DIR/$ARM_ARCHIVE" -C "$EXTRACT_DIR"
/usr/bin/tar -xzf "$DOWNLOAD_DIR/$INTEL_ARCHIVE" -C "$EXTRACT_DIR"

"$PROJECT_DIR/build-app.sh" >/dev/null
/bin/mkdir -p "$APP_DIR/Contents/Resources/Runtime/arm64" "$APP_DIR/Contents/Resources/Runtime/x86_64"
/usr/bin/ditto --norsrc --noextattr "$EXTRACT_DIR/scrcpy-macos-aarch64-v${SCRCPY_VERSION}" "$APP_DIR/Contents/Resources/Runtime/arm64"
/usr/bin/ditto --norsrc --noextattr "$EXTRACT_DIR/scrcpy-macos-x86_64-v${SCRCPY_VERSION}" "$APP_DIR/Contents/Resources/Runtime/x86_64"
/usr/bin/codesign --force --deep --sign - "$APP_DIR"

/usr/bin/ditto "$APP_DIR" "$STAGING_DIR/Galaxy Wireless Mirror.app"
/bin/cp "$PROJECT_DIR/Distribution/Install.command" "$STAGING_DIR/간편 설치.command"
/bin/chmod 755 "$STAGING_DIR/간편 설치.command"
/bin/ln -s /Applications "$STAGING_DIR/Applications"

/bin/rm -f "$OUTPUT_DMG"
/usr/bin/hdiutil create -volname "Galaxy Wireless Mirror" -srcfolder "$STAGING_DIR" -ov -format UDZO "$OUTPUT_DMG" >/dev/null
/usr/bin/shasum -a 256 "$OUTPUT_DMG" > "$OUTPUT_DMG.sha256"
print "$OUTPUT_DMG"
