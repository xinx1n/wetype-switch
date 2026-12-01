#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${WETYPE_APP:-/Library/Input Methods/WeType.app}"
TMP="$ROOT/.original.tmp"
DST="$TMP/WeType.app"

if [[ "${EUID:-$(id -u)}" -eq 0 ]]; then
  echo "请用普通用户运行 fetch.sh，不要加 sudo。" >&2
  exit 1
fi

if [[ ! -d "$SRC" ]]; then
  echo "找不到微信输入法：$SRC" >&2
  echo "如果安装在别处，可以这样指定：" >&2
  echo "  WETYPE_APP=\"/path/to/WeType.app\" ./scripts/fetch.sh" >&2
  exit 1
fi

if [[ -e "$SRC/Contents/MacOS/WeType.real" ||
      -e "$SRC/Contents/MacOS/WeTypeSwitch.dylib" ]]; then
  echo "当前安装的微信输入法已经打过补丁。" >&2
  echo "请先回滚官方版本（sudo ./scripts/rollback.sh），再重新 fetch。" >&2
  exit 1
fi

rm -rf "$TMP"
mkdir -p "$TMP"

echo "正在复制微信输入法（约 600 MB）..."
ditto "$SRC" "$DST"

rm -rf "$ROOT/original"
mv "$TMP" "$ROOT/original"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' \
  "$ROOT/original/WeType.app/Contents/Info.plist")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' \
  "$ROOT/original/WeType.app/Contents/Info.plist")"

cat > "$ROOT/original/VERSION" <<EOF
version=$VERSION
build=$BUILD
source=$SRC
fetched=$(date '+%Y-%m-%d %H:%M:%S')
EOF

echo
echo "已备份官方 App：$ROOT/original/WeType.app"
echo "版本：$VERSION ($BUILD)"
echo "只复制了 App 本体，没有复制用户词典、数据库或输入历史。"
