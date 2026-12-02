#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TARGET="${WETYPE_APP:-/Library/Input Methods/WeType.app}"
CLI_PATH="${WETYPE_CLI:-/usr/local/bin/wetype-mode}"
SOURCE="$ROOT/original/WeType.app"

run_as_original_user() {
  if [[ "${EUID:-$(id -u)}" -eq 0 && -n "${SUDO_USER:-}" ]]; then
    sudo -u "$SUDO_USER" "$@"
  else
    "$@"
  fi
}

if [[ ! -d "$SOURCE" ]]; then
  echo "缺少官方备份：$SOURCE" >&2
  exit 1
fi
if [[ ! -d "$TARGET" ]]; then
  echo "找不到已安装的微信输入法：$TARGET" >&2
  exit 1
fi
if [[ "${EUID:-$(id -u)}" -ne 0 && ! -w "$TARGET" ]]; then
  echo "没有写入权限：$TARGET" >&2
  echo "请使用：sudo ./scripts/rollback.sh" >&2
  exit 1
fi

SOURCE_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' \
  "$SOURCE/Contents/Info.plist")"
SOURCE_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' \
  "$SOURCE/Contents/Info.plist")"
TARGET_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' \
  "$TARGET/Contents/Info.plist")"
TARGET_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' \
  "$TARGET/Contents/Info.plist")"
if [[ "$SOURCE_VERSION" != "$TARGET_VERSION" ||
      "$SOURCE_BUILD" != "$TARGET_BUILD" ]]; then
  echo "版本不一致，已停止回滚，避免把当前版本降级。" >&2
  echo "  备份版本：$SOURCE_VERSION ($SOURCE_BUILD)" >&2
  echo "  当前安装：$TARGET_VERSION ($TARGET_BUILD)" >&2
  echo "当前安装的不是本仓库构建出的补丁版本" >&2
  exit 1
fi

echo "正在停止微信输入法..."
pkill -x WeType.real 2>/dev/null || true
pkill -x WeType 2>/dev/null || true
pkill -x WeTypeSettings 2>/dev/null || true
sleep 1

rm -f "$TARGET/Contents/MacOS/WeType.real"
rm -f "$TARGET/Contents/MacOS/WeTypeSwitch.dylib"
rm -f "$TARGET/Contents/Resources/WeTypeSwitch.conf"

echo "正在恢复官方版本..."
ditto "$SOURCE/" "$TARGET/"

codesign --verify --deep --strict "$TARGET"
if [[ -z "${WETYPE_APP:-}" || -n "${WETYPE_CLI:-}" ]]; then
  rm -f "$CLI_PATH"
  echo "已移除命令行工具：$CLI_PATH"
fi
if [[ -z "${WETYPE_APP:-}" ]]; then
  run_as_original_user defaults delete com.tencent.inputmethod.wetype \
    SUEnableAutomaticChecks 2>/dev/null || true
  run_as_original_user defaults delete com.tencent.inputmethod.wetype \
    SUAutomaticallyUpdate 2>/dev/null || true
  run_as_original_user defaults delete com.tencent.WeTypeSettings \
    SUEnableAutomaticChecks 2>/dev/null || true
  echo "已恢复微信输入法自动更新偏好。"
fi
echo "已回滚：$TARGET"
