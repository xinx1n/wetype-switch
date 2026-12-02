#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DYLIB="$ROOT/build/WeType.app/Contents/MacOS/WeTypeSwitch.dylib"
TMP="$ROOT/build/smoke"

if [[ ! -f "$DYLIB" ]]; then
  echo "找不到 $DYLIB，请先运行 ./scripts/build.sh" >&2
  exit 1
fi

mkdir -p "$TMP"
LOG="$TMP/WeTypeSwitch.log"
rm -f "$LOG"
clang -O2 -fobjc-arc -framework Cocoa \
  -o "$TMP/host" "$ROOT/tools/test_host.m"

DEFAULT_CONF="$TMP/default.conf"
CUSTOM_CONF="$TMP/custom.conf"
KEYDOWN_CONF="$TMP/keydown.conf"
cp "$ROOT/config/WeTypeSwitch.conf" "$DEFAULT_CONF"
printf 'chinese = left_shift\nenglish = right_option\n' > "$CUSTOM_CONF"
printf 'chinese = left_shift\nenglish = f13\n' > "$KEYDOWN_CONF"

cat > "$TMP/entitlements.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>com.apple.security.cs.allow-dyld-environment-variables</key><true/>
  <key>com.apple.security.cs.disable-library-validation</key><true/>
</dict>
</plist>
PLIST

codesign --force --options runtime --sign - \
  --entitlements "$TMP/entitlements.plist" "$TMP/host"

echo "正在把 dylib 加载到测试宿主..."
WETYPESWITCH_CONFIG="$DEFAULT_CONF" WETYPESWITCH_LOG="$LOG" \
  DYLD_INSERT_LIBRARIES="$DYLIB" "$TMP/host" default
WETYPESWITCH_CONFIG="$CUSTOM_CONF" WETYPESWITCH_LOG="$TMP/custom.log" \
  DYLD_INSERT_LIBRARIES="$DYLIB" "$TMP/host" custom
WETYPESWITCH_CONFIG="$KEYDOWN_CONF" WETYPESWITCH_LOG="$TMP/keydown.log" \
  DYLD_INSERT_LIBRARIES="$DYLIB" "$TMP/host" keydown
CMD_HOME="$TMP/cmdhome"
rm -rf "$CMD_HOME"
mkdir -p "$CMD_HOME"
HOME="$CMD_HOME" WETYPESWITCH_CONFIG="$DEFAULT_CONF" \
  WETYPESWITCH_LOG="$TMP/command.log" \
  DYLD_INSERT_LIBRARIES="$DYLIB" "$TMP/host" command
STATUS_OUT="$(HOME="$CMD_HOME" WETYPE_SKIP_PGREP=1 "$ROOT/scripts/wetype-mode" status)"
if [[ "$STATUS_OUT" != "chinese" ]]; then
  echo "FAIL wetype-mode status: expected chinese, got '$STATUS_OUT'" >&2
  exit 1
fi
echo "ok wetype-mode status: $STATUS_OUT"
EMPTY_HOME="$TMP/emptyhome"
rm -rf "$EMPTY_HOME"
mkdir -p "$EMPTY_HOME"
UNKNOWN_OUT="$(HOME="$EMPTY_HOME" WETYPE_SKIP_PGREP=1 "$ROOT/scripts/wetype-mode" status || true)"
if [[ "$UNKNOWN_OUT" != "unknown" ]]; then
  echo "FAIL wetype-mode status (missing): expected unknown, got '$UNKNOWN_OUT'" >&2
  exit 1
fi
echo "ok wetype-mode status (missing): $UNKNOWN_OUT"

echo
echo "--- WeTypeSwitch.log（末尾）---"
if [[ ! -s "$LOG" ]]; then
  echo "dylib 没有写日志，初始化失败" >&2
  exit 1
fi
tail -20 "$LOG"
grep -q "WeTypeSwitch load" "$LOG"
grep -q "swizzled _TtC6WeType15InputController" "$LOG"

echo
echo "正在测试 wrapper -> WeType.real -> dylib..."
WRAP="$TMP/wrapper"
WRAP_LOG="$TMP/wrapper.log"
rm -rf "$WRAP"
rm -f "$WRAP_LOG"
mkdir -p "$WRAP"
cp "$TMP/host" "$WRAP/WeType.real"
cp "$ROOT/build/WeType" "$WRAP/WeType"
cp "$DYLIB" "$WRAP/WeTypeSwitch.dylib"

codesign --force --options runtime --sign - \
  "$WRAP/WeTypeSwitch.dylib"
codesign --force --options runtime --sign - \
  --identifier com.tencent.inputmethod.wetype \
  --entitlements "$TMP/entitlements.plist" "$WRAP/WeType.real"
codesign --force --options runtime --sign - "$WRAP/WeType"

WETYPESWITCH_CONFIG="$DEFAULT_CONF" WETYPESWITCH_LOG="$WRAP_LOG" "$WRAP/WeType"
if [[ ! -s "$WRAP_LOG" ]]; then
  echo "wrapper 没有产生日志" >&2
  exit 1
fi
grep -q "swizzled _TtC6WeType15InputController" "$WRAP_LOG"
echo "wrapper 冒烟：OK"
echo "smoke：OK"
