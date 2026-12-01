#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG_DIR="$HOME/Library/Application Support/WeTypeSwitch"
CONFIG="$CONFIG_DIR/WeTypeSwitch.conf"
APP="/Library/Input Methods/WeType.app"

KEY_NAMES="left_shift right_shift caps_lock left_control right_control \
left_option right_option left_command right_command fn \
f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12 f13 f14 f15 f16 f17 f18 f19 f20 \
escape tab"

usage() {
  cat <<'EOF'
用法：
  ./scripts/set-keys.sh                          查看当前配置
  ./scripts/set-keys.sh chinese=caps_lock english=f13
  ./scripts/set-keys.sh english=none              只保留中文键
  ./scripts/set-keys.sh reset                     恢复为仓库默认配置（会覆盖当前配置）

选项：
  --no-restart   只写配置，不结束微信输入法进程

键名：left_shift right_shift caps_lock left_option right_option
      left_control right_control left_command right_command fn
      f1 ... f20 escape tab
也可以直接写 keyCode（0-127），none 表示禁用。
EOF
}

is_valid_key() {
  local value="$1"
  if [[ "$value" == "none" || "$value" == "off" || "$value" == "disable" ]]; then
    return 0
  fi
  if [[ " $KEY_NAMES " == *" $value "* ]]; then
    return 0
  fi
  if [[ "$value" =~ ^[0-9]{1,3}$ ]]; then
    local number=$((10#$value))
    if (( number <= 127 )); then
      return 0
    fi
  fi
  return 1
}

show_config() {
  echo "配置文件：$CONFIG"
  if [[ -f "$CONFIG" ]]; then
    echo "---"
    grep -vE '^[[:space:]]*(#|;|$)' "$CONFIG" || true
    echo "---"
  else
    default_chinese="$(sed -nE 's/^[[:space:]]*chinese[[:space:]]*=[[:space:]]*([^#;[:space:]]+).*/\1/p' "$ROOT/config/WeTypeSwitch.conf" | tail -1)"
    default_english="$(sed -nE 's/^[[:space:]]*english[[:space:]]*=[[:space:]]*([^#;[:space:]]+).*/\1/p' "$ROOT/config/WeTypeSwitch.conf" | tail -1)"
    echo "（还不存在，将使用仓库默认：chinese = ${default_chinese:-left_shift}, english = ${default_english:-right_shift}）"
  fi
  if [[ -f "$APP/Contents/MacOS/WeTypeSwitch.dylib" ]]; then
    if [[ -f "$APP/Contents/Resources/WeTypeSwitch.conf" ]]; then
      echo "补丁状态：已安装（支持配置）"
    else
      echo "补丁状态：已安装，但版本较旧（不支持配置）"
      echo "           请先运行 ./scripts/build.sh && sudo ./scripts/install.sh"
    fi
  else
    echo "补丁状态：未安装（配置会保留，安装后生效）"
  fi
}

restart_wetype() {
  if [[ ! -f "$APP/Contents/MacOS/WeTypeSwitch.dylib" ||
        ! -f "$APP/Contents/Resources/WeTypeSwitch.conf" ]]; then
    return 0
  fi
  echo "正在结束旧的微信输入法进程..."
  pkill -x WeType.real 2>/dev/null || true
  pkill -x WeType 2>/dev/null || true
  echo "请切换一次输入法（或重新登录），让新配置生效。"
}

CHINESE=""
ENGLISH=""
RESET=0
RESTART=1

for arg in "$@"; do
  case "$arg" in
    -h|--help)
      usage
      exit 0
      ;;
    --no-restart)
      RESTART=0
      ;;
    reset)
      RESET=1
      ;;
    *=*)
      key="${arg%%=*}"
      value="${arg#*=}"
      if ! is_valid_key "$value"; then
        echo "未知按键：$value" >&2
        echo "运行 ./scripts/set-keys.sh --help 查看支持的键名" >&2
        exit 1
      fi
      case "$key" in
        chinese) CHINESE="$value" ;;
        english) ENGLISH="$value" ;;
        *)
          echo "未知配置项：$key（只支持 chinese / english）" >&2
          exit 1
          ;;
      esac
      ;;
    *)
      usage >&2
      exit 1
      ;;
  esac
done

if [[ $# -eq 0 ]]; then
  show_config
  exit 0
fi

mkdir -p "$CONFIG_DIR"

if [[ $RESET -eq 1 ]]; then
  cp "$ROOT/config/WeTypeSwitch.conf" "$CONFIG"
  current_chinese="$(sed -nE 's/^[[:space:]]*chinese[[:space:]]*=[[:space:]]*([^#;[:space:]]+).*/\1/p' "$CONFIG" | tail -1)"
  current_english="$(sed -nE 's/^[[:space:]]*english[[:space:]]*=[[:space:]]*([^#;[:space:]]+).*/\1/p' "$CONFIG" | tail -1)"
  echo "已恢复仓库默认配置：chinese = ${current_chinese:-left_shift}, english = ${current_english:-right_shift}"
elif [[ -n "$CHINESE" || -n "$ENGLISH" ]]; then
  if [[ ! -f "$CONFIG" ]]; then
    cp "$ROOT/config/WeTypeSwitch.conf" "$CONFIG"
  fi
  TMP="$(mktemp)"
  found_chinese=0
  found_english=0
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ -n "$CHINESE" && "$line" =~ ^[[:space:]]*chinese[[:space:]]*= ]]; then
      printf 'chinese = %s\n' "$CHINESE" >> "$TMP"
      found_chinese=1
      continue
    fi
    if [[ -n "$ENGLISH" && "$line" =~ ^[[:space:]]*english[[:space:]]*= ]]; then
      printf 'english = %s\n' "$ENGLISH" >> "$TMP"
      found_english=1
      continue
    fi
    printf '%s\n' "$line" >> "$TMP"
  done < "$CONFIG"
  if [[ -n "$CHINESE" && $found_chinese -eq 0 ]]; then
    printf 'chinese = %s\n' "$CHINESE" >> "$TMP"
  fi
  if [[ -n "$ENGLISH" && $found_english -eq 0 ]]; then
    printf 'english = %s\n' "$ENGLISH" >> "$TMP"
  fi
  mv "$TMP" "$CONFIG"
  echo "已更新：$CONFIG"
fi

show_config

if [[ $RESTART -eq 1 ]]; then
  restart_wetype
fi
