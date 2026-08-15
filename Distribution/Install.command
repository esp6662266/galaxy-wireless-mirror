#!/bin/zsh

set -euo pipefail

SCRIPT_DIR=${0:A:h}
SOURCE_APP="$SCRIPT_DIR/Galaxy Wireless Mirror.app"
SYSTEM_TARGET="/Applications/Galaxy Wireless Mirror.app"
USER_TARGET="$HOME/Applications/Galaxy Wireless Mirror.app"

if [[ ! -d "$SOURCE_APP" ]]; then
  print -u2 "같은 폴더에서 Galaxy Wireless Mirror.app을 찾지 못했습니다."
  read "?Enter를 눌러 닫으세요."
  exit 1
fi

TARGET_APP="$SYSTEM_TARGET"
if [[ ! -w /Applications ]]; then
  /bin/mkdir -p "$HOME/Applications"
  TARGET_APP="$USER_TARGET"
fi

print "Galaxy Wireless Mirror를 설치합니다..."
/usr/bin/ditto "$SOURCE_APP" "$TARGET_APP"
/usr/bin/xattr -dr com.apple.quarantine "$TARGET_APP" 2>/dev/null || true
/usr/bin/codesign --force --deep --sign - "$TARGET_APP"
/usr/bin/open "$TARGET_APP"

print ""
print "설치 완료: $TARGET_APP"
print "Galaxy 개발자 옵션에서 무선 디버깅을 켜고 페어링하세요."
read "?Enter를 눌러 닫으세요."
