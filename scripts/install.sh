#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TARGET="${WETYPE_APP:-/Library/Input Methods/WeType.app}"
CLI_PATH="${WETYPE_CLI:-/usr/local/bin/wetype-mode}"
BUILD="$ROOT/build/WeType.app"

run_as_original_user() {
  if [[ "${EUID:-$(id -u)}" -eq 0 && -n "${SUDO_USER:-}" ]]; then
    sudo -u "$SUDO_USER" "$@"
  else
    "$@"
  fi
}

if [[ ! -d "$BUILD" ]]; then
  echo "缺少构建产物：$BUILD" >&2
  echo "请先运行 ./scripts/build.sh" >&2
  exit 1
fi
if [[ ! -d "$ROOT/original/WeType.app" ]]; then
  echo "缺少官方备份：$ROOT/original/WeType.app" >&2
  echo "请先运行 ./scripts/fetch.sh" >&2
  exit 1
fi
if [[ -e "$ROOT/original/WeType.app/Contents/MacOS/WeType.real" ]]; then
  echo "备份目录里的 App 已被改过，不是官方原件：$ROOT/original/WeType.app" >&2
  echo "请先回滚或重新抓取官方版本" >&2
  exit 1
fi
if [[ ! -f "$ROOT/build/entitlements.plist" ]]; then
  echo "缺少签名配置：$ROOT/build/entitlements.plist" >&2
  echo "请先运行 ./scripts/build.sh" >&2
  exit 1
fi
if [[ ! -w "$TARGET/Contents/MacOS" ||
      ( -e "$TARGET/Contents/MacOS/WeType" && ! -w "$TARGET/Contents/MacOS/WeType" ) ||
      ( -e "$TARGET/Contents/MacOS/WeType.real" && ! -w "$TARGET/Contents/MacOS/WeType.real" ) ||
      ( -e "$TARGET/Contents/MacOS/WeTypeSwitch.dylib" && ! -w "$TARGET/Contents/MacOS/WeTypeSwitch.dylib" ) ]]; then
  echo "没有写入权限：$TARGET/Contents/MacOS" >&2
  echo "请使用：sudo ./scripts/install.sh" >&2
  exit 1
fi

ORIGINAL_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' \
  "$ROOT/original/WeType.app/Contents/Info.plist")"
ORIGINAL_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' \
  "$ROOT/original/WeType.app/Contents/Info.plist")"
TARGET_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' \
  "$TARGET/Contents/Info.plist")"
TARGET_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' \
  "$TARGET/Contents/Info.plist")"
if [[ "$ORIGINAL_VERSION" != "$TARGET_VERSION" ||
      "$ORIGINAL_BUILD" != "$TARGET_BUILD" ]]; then
  echo "版本不一致，已停止安装，避免把旧补丁混进新版本。" >&2
  echo "  备份版本：$ORIGINAL_VERSION ($ORIGINAL_BUILD)" >&2
  echo "  当前安装：$TARGET_VERSION ($TARGET_BUILD)" >&2
  echo "请重新运行 fetch.sh、preflight.sh 和 build.sh" >&2
  exit 1
fi

echo "正在停止微信输入法..."
pkill -x WeType.real 2>/dev/null || true
pkill -x WeType 2>/dev/null || true
pkill -x WeTypeSettings 2>/dev/null || true
sleep 1

echo "正在复制补丁文件..."
cp "$BUILD/Contents/MacOS/WeType" "$TARGET/Contents/MacOS/WeType"
cp "$BUILD/Contents/MacOS/WeType.real" "$TARGET/Contents/MacOS/WeType.real"
cp "$BUILD/Contents/MacOS/WeTypeSwitch.dylib" \
  "$TARGET/Contents/MacOS/WeTypeSwitch.dylib"
cp "$BUILD/Contents/Resources/WeTypeSwitch.conf" \
  "$TARGET/Contents/Resources/WeTypeSwitch.conf"

echo "正在重新签名..."
SIGN_LOG="$(mktemp -t wetype-install-sign)"
if ! {
  codesign --force --options runtime --sign - \
    "$TARGET/Contents/MacOS/WeTypeSwitch.dylib"
  codesign --force --options runtime --sign - \
    --identifier com.tencent.inputmethod.wetype \
    --entitlements "$ROOT/build/entitlements.plist" \
    "$TARGET/Contents/MacOS/WeType.real"
  codesign --force --options runtime --sign - \
    "$TARGET/Contents/MacOS/WeType"
  codesign --force --options runtime --sign - \
    --entitlements "$ROOT/build/entitlements.plist" \
    "$TARGET"
  codesign --verify --deep --strict "$TARGET"
} >"$SIGN_LOG" 2>&1; then
  echo "签名失败。系统原始错误如下：" >&2
  cat "$SIGN_LOG" >&2
  rm -f "$SIGN_LOG"
  exit 1
fi
rm -f "$SIGN_LOG"
echo "签名校验通过。"

xattr -dr com.apple.quarantine "$TARGET" 2>/dev/null || true

if [[ -z "${WETYPE_APP:-}" || -n "${WETYPE_CLI:-}" ]]; then
  echo "正在安装命令行工具..."
  mkdir -p "$(dirname "$CLI_PATH")"
  install -m 755 "$ROOT/scripts/wetype-mode" "$CLI_PATH"
fi

USER_HOME="$(run_as_original_user printenv HOME 2>/dev/null || true)"
if [[ -n "$USER_HOME" ]]; then
  CONFIG_DIR="$USER_HOME/Library/Application Support/WeTypeSwitch"
  CONFIG_FILE="$CONFIG_DIR/WeTypeSwitch.conf"
  if [[ ! -f "$CONFIG_FILE" ]]; then
    run_as_original_user mkdir -p "$CONFIG_DIR"
    run_as_original_user cp "$ROOT/config/WeTypeSwitch.conf" "$CONFIG_FILE"
    echo "已写入默认快捷键配置：$CONFIG_FILE"
  else
    echo "保留已有快捷键配置：$CONFIG_FILE"
  fi

  read_binding() {
    sed -nE "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*([^#;[:space:]]+).*/\\1/p" \
      "$CONFIG_FILE" 2>/dev/null | tail -1
  }
  CURRENT_CHINESE="$(read_binding chinese)"
  CURRENT_ENGLISH="$(read_binding english)"
fi

echo "正在关闭微信输入法自动更新..."
run_as_original_user defaults write com.tencent.inputmethod.wetype \
  SUEnableAutomaticChecks -bool false
run_as_original_user defaults write com.tencent.inputmethod.wetype \
  SUAutomaticallyUpdate -bool false
run_as_original_user defaults write com.tencent.WeTypeSettings \
  SUEnableAutomaticChecks -bool false

echo
echo "安装完成。"
echo
echo "安装位置：$TARGET"
echo "版本：$TARGET_VERSION ($TARGET_BUILD)"
if [[ -z "${WETYPE_APP:-}" || -n "${WETYPE_CLI:-}" ]]; then
  echo "命令行工具：$CLI_PATH"
  echo "            （用法：$(basename "$CLI_PATH") chinese|english）"
fi
if [[ -n "${CONFIG_FILE:-}" ]]; then
  echo "快捷键配置：$CONFIG_FILE"
  echo "当前快捷键：chinese = ${CURRENT_CHINESE:-left_shift}, english = ${CURRENT_ENGLISH:-right_shift}"
  echo "修改快捷键：./scripts/set-keys.sh chinese=caps_lock english=f13"
  echo "            （重装不会覆盖已存在的配置）"
fi

cat <<'EOF'

接下来请按顺序操作：

1. 如果你之前用 Karabiner / Hammerspoon / im-select 之类的方案切换输入法，
   请先关掉对应规则，避免两套方案同时生效。
2. 打开微信输入法设置，关闭「使用 shift 切换中英文」。
   如果你的快捷键不是左右 Shift，这一步同样要关，
   否则原生 Shift 还会再 toggle 一次（补丁会纠正，但可能闪一下）。
3. 切到微信输入法（必要时注销重新登录一次），测试：
   - 左 Shift -> 中文，并显示「中」提示
   - 右 Shift -> 英文，并显示「英」提示

   提示框显示在文字光标附近，请在有输入框的 App 里测试。

4. 查看运行日志：
   tail -f ~/Library/Logs/WeTypeSwitch.log

   每次按键应看到三行：
   key key=... target=... before=... after=... final=...
   tipdiag ... sessionID=... active=1 cursor=(x,y,w,h)
   tip key=... ascii=... shown=1

   如果 cursor=(0.0,0.0,0.0,0.0)，说明系统没有返回光标位置，
   把这三行日志发出来即可定位。

5. 想换快捷键（重装不会覆盖你的配置）：
   ./scripts/set-keys.sh                     查看当前配置
   ./scripts/set-keys.sh chinese=caps_lock english=f13
   ./scripts/set-keys.sh reset               恢复仓库默认配置（当前是左右 Shift）

   也可以直接编辑上面打印的 WeTypeSwitch.conf，保存后切换一次输入法。

6. 其他工具想直接指定中/英文（例如切到终端自动英文）：
   wetype-mode english
   wetype-mode chinese
   wetype-mode status   查询当前状态

   install.sh 已把它装到 /usr/local/bin，与仓库位置无关；
   不需要命令行工具的工具也可以直接写命令文件，详见 README。

回滚命令：
   sudo ./scripts/rollback.sh

注意：补丁会重新签名；如果系统弹出相关提示，直接关闭即可。
EOF
