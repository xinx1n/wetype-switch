#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

SRC_APP="${1:-$ROOT/original/WeType.app}"
BUILD="$ROOT/build"
APP="$BUILD/WeType.app"

if [[ ! -d "$SRC_APP" ]]; then
  echo "找不到 $SRC_APP，请先运行 ./scripts/fetch.sh" >&2
  exit 1
fi
if [[ -e "$SRC_APP/Contents/MacOS/WeType.real" ]]; then
  echo "$SRC_APP 已经打过补丁，请换一份未修改的官方 App" >&2
  exit 1
fi

"$ROOT/scripts/preflight.sh" "$SRC_APP"

rm -rf "$BUILD"
mkdir -p "$BUILD"
ditto "$SRC_APP" "$APP"

echo "正在编译 wrapper 和 dylib..."
clang -arch arm64 -arch x86_64 -O2 -fobjc-arc -dynamiclib \
  -Wl,-install_name,@executable_path/WeTypeSwitch.dylib \
  -framework Cocoa \
  -o "$BUILD/WeTypeSwitch.dylib" "$ROOT/src/WeTypeSwitch.m"
clang -arch arm64 -arch x86_64 -O2 \
  -o "$BUILD/WeType" "$ROOT/src/WeTypeWrapper.c"

MACOS="$APP/Contents/MacOS"
mv "$MACOS/WeType" "$MACOS/WeType.real"
cp "$BUILD/WeType" "$MACOS/WeType"
cp "$BUILD/WeTypeSwitch.dylib" "$MACOS/WeTypeSwitch.dylib"
mkdir -p "$APP/Contents/Resources"
cp "$ROOT/config/WeTypeSwitch.conf" "$APP/Contents/Resources/WeTypeSwitch.conf"

codesign -d --entitlements :- "$SRC_APP" 2>/dev/null \
  | sed -n '/^<?xml/,/^<\/plist>/p' > "$BUILD/entitlements.plist"
if [[ ! -s "$BUILD/entitlements.plist" ]]; then
  cat > "$BUILD/entitlements.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict/></plist>
PLIST
fi

add_bool() {
  local key="$1"
  /usr/libexec/PlistBuddy -c "Delete :$key" "$BUILD/entitlements.plist" 2>/dev/null || true
  /usr/libexec/PlistBuddy -c "Add :$key bool true" "$BUILD/entitlements.plist"
}
add_bool "com.apple.security.cs.allow-dyld-environment-variables"
add_bool "com.apple.security.cs.disable-library-validation"

echo "正在签名..."
codesign --force --options runtime --sign - "$MACOS/WeTypeSwitch.dylib"
codesign --force --options runtime --sign - \
  --identifier com.tencent.inputmethod.wetype \
  --entitlements "$BUILD/entitlements.plist" "$MACOS/WeType.real"
codesign --force --options runtime --sign - "$MACOS/WeType"
codesign --force --options runtime --sign - \
  --entitlements "$BUILD/entitlements.plist" "$APP"

codesign --verify --deep --strict --verbose=2 "$APP"

echo
echo "构建完成：$APP"
echo "  wrapper: $MACOS/WeType"
echo "  real:    $MACOS/WeType.real"
echo "  dylib:   $MACOS/WeTypeSwitch.dylib"
echo "  配置:    $APP/Contents/Resources/WeTypeSwitch.conf"
