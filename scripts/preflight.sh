#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="${1:-$ROOT/original/WeType.app}"
BIN="$APP/Contents/MacOS/WeType"

if [[ ! -f "$BIN" ]]; then
  echo "找不到主程序：$BIN" >&2
  exit 1
fi
if [[ -e "$APP/Contents/MacOS/WeType.real" ]]; then
  echo "这个 App 已经打过补丁，preflight 需要未修改的官方版本" >&2
  exit 1
fi

echo "版本：$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
echo "构建：$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")"
echo

SETTING_LINE="$(nm -arch arm64 "$BIN" | grep -F '_$s6WeType1GV7settingAA13GlobalSettingCvpZ' || true)"
OFFSET_LINE="$(nm -arch arm64 "$BIN" | grep -F '_$s6WeType13GlobalSettingC11isASCIIModeSbvpWvd' || true)"
CONTROLLER_LINE="$(nm -arch arm64 "$BIN" | grep -F '_OBJC_CLASS_$__TtC6WeType15InputController' || true)"
CONTROLLER_CHANGE_LINE="$(nm -arch arm64 "$BIN" | grep -F '_$s6WeType15InputControllerC06changeC4ModeyyFTo' || true)"
CHANGE_MODE_LINE="$(nm -arch arm64 "$BIN" | grep -F '_$s6WeType11AppDelegateC15changeInputModeyyFTo' || true)"
SESSION_OFFSET_LINE="$(nm -arch arm64 "$BIN" | grep -F '_$s6WeType15InputControllerC8_session' | head -1 || true)"
SESSION_ID_OFFSET_LINE="$(nm -arch arm64 "$BIN" | grep -F '_$s6WeType12InputSessionC9sessionIDSuvpWvd' | head -1 || true)"
TIP_LINE="$(nm -arch arm64 "$BIN" | grep -F '_$s6WeType5ToastC17showInputModeTips' | head -1 || true)"
CURSOR_LINE="$(nm -arch arm64 "$BIN" | grep -F '_$s6WeType7WindowsV10cursorRect' | head -1 || true)"
ACTIVE_LINE="$(nm -arch arm64 "$BIN" | grep -F '_$s6WeType15InputControllerC8isActiveSbvpWvd' | head -1 || true)"

if [[ -z "$SETTING_LINE" ]]; then
  echo "缺少符号：GlobalSetting 单例" >&2
  exit 1
fi
if [[ -z "$OFFSET_LINE" ]]; then
  echo "缺少符号：GlobalSetting.isASCIIMode 字段偏移" >&2
  exit 1
fi
if [[ -z "$CONTROLLER_LINE" ]]; then
  echo "缺少类：InputController" >&2
  exit 1
fi
if [[ -z "$CONTROLLER_CHANGE_LINE" ]]; then
  echo "缺少方法：-[InputController changeInputMode]" >&2
  exit 1
fi
if [[ -z "$CHANGE_MODE_LINE" ]]; then
  echo "缺少方法：-[AppDelegate changeInputMode]" >&2
  exit 1
fi
if [[ -z "$SESSION_OFFSET_LINE" ]]; then
  echo "缺少字段偏移：InputController._session" >&2
  exit 1
fi
if [[ -z "$SESSION_ID_OFFSET_LINE" ]]; then
  echo "缺少字段偏移：InputSession.sessionID" >&2
  exit 1
fi
if [[ -z "$TIP_LINE" ]]; then
  echo "缺少方法：Toast.showInputModeTips" >&2
  exit 1
fi

echo "符号：$SETTING_LINE"
echo "符号：$OFFSET_LINE"
echo "类：  $CONTROLLER_LINE"
echo "字段：$SESSION_OFFSET_LINE"
echo "字段：$SESSION_ID_OFFSET_LINE"
echo "方法：$CONTROLLER_CHANGE_LINE"
echo "方法：$CHANGE_MODE_LINE"
echo "方法：$TIP_LINE"
echo "诊断：${CURSOR_LINE:-（未找到 Windows.cursorRect，仅影响诊断日志）}"
echo "诊断：${ACTIVE_LINE:-（未找到 InputController.isActive，仅影响诊断日志）}"

if ! otool -oV -arch arm64 "$BIN" | grep 'handleEvent:client:' >/dev/null; then
  echo "缺少方法：-[InputController handleEvent:client:]" >&2
  exit 1
fi

echo "方法：-[InputController handleEvent:client:]"

echo
mkdir -p "$ROOT/build"
clang -O2 -o "$ROOT/build/symcheck" "$ROOT/tools/symcheck.c"
"$ROOT/build/symcheck" "$BIN"

echo "preflight：OK"
