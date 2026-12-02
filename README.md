<div align="center">

# WeTypeSwitch

**为 macOS 微信输入法注入「绝对」中英切换键**

左 Shift 固定切中文，右 Shift 固定切英文 —— 告别盲猜状态的 Toggle，告别切换系统输入源的卡顿。

*An unofficial runtime patch for WeType (macOS) that replaces the Shift toggle with dedicated Chinese / English keys — directly inside the input method process, with zero input-source switching.*

![macOS](https://img.shields.io/badge/macOS-10.15%2B-black?logo=apple)
![Arch](https://img.shields.io/badge/Arch-arm64%20%7C%20x86__64-blue)
![WeType](https://img.shields.io/badge/WeType-3.0.0%20%28670%29-07C160)
![License](https://img.shields.io/badge/License-MIT-green)

[快速开始](#快速开始) · [自定义快捷键](#自定义快捷键) · [命令行与外部联动](#命令行与外部联动) · [改动与安全](#改动与安全) · [工作原理](#工作原理) · [回滚与卸载](#回滚与卸载) · [升级](#微信输入法升级后) · [排错](#排错指南)

</div>

> [!NOTE]
> 本仓库所有内容均由 Codex 生成，底层由「大肥鱼」（DeepSeek 4.1 Flash）驱动。
> 哈基米宣布已插手此项目。

---

## 为什么用它？

| 方案                             | 切换语义       | 额外依赖                    | 局限                    |
| ------------------------------ | ---------- | ----------------------- | --------------------- |
| 微信输入法原生 Shift                  | 翻转（Toggle） | 无                       | 盲打需先确认当前状态，容易切反       |
| 双输入源 + Karabiner / `im-select` | 绝对切换       | 第三方工具、系统权限（输入监控 / 辅助功能） | 切输入源有延迟，部分 App 可能会吞首字 |
| **WeTypeSwitch**               | **绝对切换**   | 无（dylib 注入微信输入法进程）      | 微信输入法大版本更新后需重新适配      |

几乎没有切换延迟，日常使用中的细节也已覆盖：

- **状态不翻转**：当前已是目标模式时，再次按键不会翻转，但仍会触发微信输入法原生的「中 / 英」光标提示框（非外挂浮层）。
- **不干扰组合键**：修饰键仅在单击松开时生效，`Shift + 字母 / 快捷键 / 鼠标点击` 照常使用。
- **自由改键**：支持绑定 Caps Lock、Option、Command、F1–F20 等键位，也支持仅启用单侧切换。
- **外部脚本联动**：提供 `wetype-mode` 命令行工具与命令文件接口，可配合 Hammerspoon、编辑器或终端在切换应用时自动切中英文。

---

## 快速开始

### 环境要求

- **系统**：macOS 10.15 或更高（微信输入法自身要求；本补丁在 macOS 27.2.1 实测；产物为 `arm64` + `x86_64` 通用二进制）
- **输入法**：官方微信输入法 3.0.x（基于 `3.0.0 / build 670` 实测适配；其他版本构建时会校验符号存在性，不保证行为完全兼容）
- **工具链**：Xcode Command Line Tools（提供 `clang`、`codesign`、`otool`、`nm`）

### 安装步骤

```bash
git clone https://github.com/xinx1n/wetype-switch.git
cd wetype-switch

./scripts/fetch.sh          # 备份本机官方 WeType.app 到 original/
./scripts/build.sh          # 符号预检 → 编译 → 注入 → ad-hoc 重签名到 build/
./scripts/smoke.sh          # （可选）在 mock 宿主环境中运行行为测试
sudo ./scripts/install.sh   # 安装到 /Library/Input Methods/WeType.app 与 /usr/local/bin/wetype-mode
```

### 安装后必做

1. **关闭冲突规则**：停用此前通过 Karabiner / Hammerspoon / `im-select` 配置的输入法切换规则。
2. **关闭原生 Shift 切换**：打开微信输入法设置，取消勾选「使用 shift 切换中英文」（即使改绑了其他键也建议关闭）。
3. **重载输入法**：切换一次输入法（或注销重新登录），在任意输入框测试左右 Shift。

> [!CAUTION]
> 请勿直接双击运行 `build/WeType.app`。输入法必须从 `/Library/Input Methods/` 启动，否则系统会提示「无法从当前位置打开微信输入法」。

---

## 自定义快捷键

推荐直接使用内置脚本修改，写完后会自动结束旧进程，切换一次输入法即生效：

```bash
./scripts/set-keys.sh                               # 查看当前配置
./scripts/set-keys.sh chinese=caps_lock english=f13 # 自定义键位
./scripts/set-keys.sh english=none                  # 仅保留中文键，禁用英文键
./scripts/set-keys.sh reset                         # 恢复默认（会覆盖当前配置）
```

> 加上 `--no-restart` 参数可只修改配置、不重启进程。

也可以直接编辑用户配置文件（升级或重装均不会被覆盖）：

```ini
# ~/Library/Application Support/WeTypeSwitch/WeTypeSwitch.conf
chinese = left_shift
english = right_shift
```

支持填写 **键名** 或 **macOS keyCode（0–127）**：

| 类别 | 支持的键名 |
| --- | --- |
| 修饰键 | `left_shift` `right_shift` `caps_lock` `left_control` `right_control` `left_option` `right_option` `left_command` `right_command` `fn` |
| 功能键 | `f1` – `f20` |
| 其他 | `escape` `tab` / `none`（禁用） |

**键位行为说明：**
- **修饰键**（除 `caps_lock`）在**松开**时触发，因此按住 Shift 配合其他按键不会误触。
- **`caps_lock`** 无松开事件，每次**按下**触发，且仍会保留系统原本的大写锁定行为。
- **非修饰键**（如 `f13`）在**按下**时触发，长按不会连发；不建议绑定 `tab` / `escape` 等高频键，会影响其原有功能。
- 键名拼写错误时会自动回退到默认值，并在日志中输出 `config: unknown key`。

---

## 命令行与外部联动

除键盘快捷键外，WeTypeSwitch 也提供外部绝对切换接口，适合与自动化工具联动（如切到终端 / IDE 自动切英文、Vim 退出插入模式切英文、切回聊天软件切中文），全程不切换系统输入源、不模拟按键。

### 方式一：`wetype-mode` 命令行工具

`sudo ./scripts/install.sh` 会自动安装到 `/usr/local/bin/wetype-mode`（独立于仓库目录，回滚时自动移除）：

```bash
wetype-mode english   # 切到英文（支持 english / en / 1）
wetype-mode chinese   # 切到中文（支持 chinese / zh / cn / 0）
wetype-mode status    # 查询当前状态（输出 english / chinese / unknown）
```

`status` 会校验补丁版微信输入法进程（`WeType.real`）存活并读取状态文件；补丁未加载、已回滚、微信输入法尚未启动，或刚启动还没产生过按键事件时，向标准输出打印 `unknown` 并返回退出码 `1`。

> [!TIP]
> Hammerspoon、Karabiner、Raycast 等 GUI 工具默认的 `PATH` 通常不包含 `/usr/local/bin`，在外部工具中调用时请使用完整路径 `/usr/local/bin/wetype-mode`。如需自定义安装路径，可在执行 `install.sh` / `rollback.sh` 时传入 `WETYPE_CLI=/path/to/wetype-mode`。

<details>
<summary>示例：在 Hammerspoon 中按应用自动切换中英文</summary>

```lua
local englishApps = {
  ["com.googlecode.iterm2"] = true,
  ["com.apple.Terminal"] = true,
  ["com.microsoft.VSCode"] = true,
}

hs.application.watcher.new(function(_, eventType, app)
  if eventType == hs.application.watcher.activated and app then
    local mode = englishApps[app:bundleID()] and "english" or "chinese"
    hs.task.new("/usr/local/bin/wetype-mode", nil, { mode }):start()
  end
end):start()
```

</details>

### 方式二：直接写入命令文件

对于不希望派生子进程的工具，可直接写入命令文件触发切换：

```text
~/Library/Application Support/WeTypeSwitch/command
```

- **支持内容**（不区分大小写，忽略首尾空白）：
  - 英文：`english`、`en`、`1`
  - 中文：`chinese`、`zh`、`0`
- **原子写入**：补丁监听的是 `WeTypeSwitch` 目录的 vnode 事件。直接写文件时，请先把内容写进同一卷的临时文件（例如 `state/.command.$$`，不要放在被监听的目录里），再 `mv` / rename 覆盖 `command`；这样既不会读到半截内容，也不会因为临时文件出现而提前触发一次旧命令。

**行为与边界：**
- **幂等**：当前已是目标模式时不执行切换。
- **静默**：外部命令触发时不会弹出光标处的「中 / 英」提示框，避免切换窗口时频繁弹窗干扰。
- **进程前提**：需微信输入法进程已运行（登录后至少激活过一次）；进程未启动前写入的命令不会在后续启动时补执行。

---

## 改动与安全

**安全边界**：补丁本身完全离线，无任何网络代码或跨进程端口；不读写用户词典、词库、输入历史或任何数据库（`fetch.sh` 仅复制 `WeType.app` 本体）；命令文件监听仅解析 `chinese` / `english` 等模式关键字，不执行任何外部命令；本地日志不记录输入文字；无需关闭 SIP，也无需「辅助功能」或「输入监控」权限。

**系统改动清单（版本一致时可一键回滚）：**

| 路径 | 改动说明 | 清理 / 回滚 |
| --- | --- | --- |
| `/Library/Input Methods/WeType.app/Contents/MacOS/WeType` | 替换为约 70 KB 的 launcher wrapper | `sudo ./scripts/rollback.sh` |
| `/Library/Input Methods/WeType.app/Contents/MacOS/WeType.real` | 官方原二进制重命名保留，未修改 | 同上 |
| `/Library/Input Methods/WeType.app/Contents/MacOS/WeTypeSwitch.dylib` | 注入的核心动态库 | 同上 |
| `/Library/Input Methods/WeType.app/Contents/Resources/WeTypeSwitch.conf` | 内置兜底配置（用户配置不存在时生效） | 同上 |
| `/usr/local/bin/wetype-mode` | 命令行切换工具（`install.sh` 安装） | 同上 |
| `WeType.app` 整体 | 本地 ad-hoc 重签名 | 同上 |
| `com.tencent.inputmethod.wetype` / `com.tencent.WeTypeSettings` 偏好 | `install.sh` 通过 `defaults write` 关闭 Sparkle 自动更新（`SUEnableAutomaticChecks` / `SUAutomaticallyUpdate`），防止补丁被静默覆盖 | 同上（`defaults delete` 恢复默认） |
| `~/Library/Application Support/WeTypeSwitch/WeTypeSwitch.conf` | 你的个人键位配置（已存在则不覆盖） | 手动删除 |
| `~/Library/Application Support/WeTypeSwitch/command` | 外部联动命令文件（使用 `wetype-mode` 或外部写入时生成） | 手动删除 |
| `~/Library/Application Support/WeTypeSwitch/state/mode` | 当前中/英状态（dylib 自动维护，供 `wetype-mode status` 读取） | 手动删除 |
| `~/Library/Logs/WeTypeSwitch.log*` | 运行调试日志 | 手动删除 |

---

## 工作原理

```text
系统键盘事件 ──▶ WeType (wrapper, ~70 KB)
                    │  设置 DYLD_INSERT_LIBRARIES 后 exec
                    ▼
                WeType.real (腾讯官方原二进制)
                    │  加载 WeTypeSwitch.dylib
                    ├─ Swizzle -[InputController handleEvent:client:]
                    │   ├─ 识别绑定键单击
                    │   ├─ 读取 GlobalSetting.isASCIIMode
                    │   ├─ 状态不符 ──▶ 调用原生 changeInputMode
                    │   └─ 调用原生 Toast.showInputModeTips 显示「中 / 英」
                    └─ 监听 ~/Library/Application Support/WeTypeSwitch/command
                        └─ 收到 wetype-mode / 外部写入 ──▶ 状态不符时调用原生 changeInputMode
```

- **无硬编码地址**：符号与字段偏移均在运行时从主二进制 `LC_SYMTAB` 动态解析。
- **调用原生链路**：不粗暴修改内存野值，全部走微信输入法自身的状态切换与提示方法。
- **符号预检**：`preflight.sh` 会在构建前校验关键符号、方法与字段是否存在，若新版结构变化则直接中止。

完整逆向笔记与新版本适配方法见 [docs/REVERSE-ENGINEERING.md](docs/REVERSE-ENGINEERING.md)。

---

## 回滚与卸载

### 回滚到官方版本

在 `original/` 备份与当前安装版本一致时，可执行一键回滚：

```bash
sudo ./scripts/rollback.sh
```

脚本会清理注入文件、移除 `/usr/local/bin/wetype-mode`、恢复自动更新偏好，并用 `original/` 中的官方备份覆盖还原。

### 彻底卸载

在执行 `sudo ./scripts/rollback.sh` 后，手动删除个人配置与日志即可：

```bash
rm -rf ~/Library/Application\ Support/WeTypeSwitch
rm -f ~/Library/Logs/WeTypeSwitch.log*
```

---

## 微信输入法升级后

官方升级会覆盖整个 App，按以下流程重新打补丁即可（个人配置不会丢失）：

```bash
sudo ./scripts/rollback.sh   # 若升级因重签名受阻，先回滚
# 执行微信输入法官方升级
./scripts/fetch.sh
./scripts/build.sh
sudo ./scripts/install.sh
```

---

## 排错指南

实时查看运行日志：

```bash
tail -f ~/Library/Logs/WeTypeSwitch.log
```

日志按大小轮转：超过 **4 MB** 时改名为 `WeTypeSwitch.log.1`（覆盖上一份）并新建日志，总占用上限约 **8 MB**。单次有效按键固定写入 3 行（约 **271 B**），按每天 1000 次计约 **0.27 MB/天**。

| 现象 | 排查方向 |
| --- | --- |
| 按键无反应 | 检查日志是否有 `key key=`；若无，说明按键未进入微信输入法，排查其他按键拦截工具（如 Karabiner）或键名拼写 |
| 按一下切两次 / 闪烁 | 微信输入法设置里的「使用 shift 切换中英文」未关闭 |
| 切换正常但无提示框 | 检查日志中 `cursor` 是否为 `(0,0,0,0)`；若是，说明系统未返回光标坐标，欢迎附三行日志提 Issue |
| `wetype-mode` / 命令文件无反应 | 检查日志是否有 `command: watching` 与 `command:` 记录；确认微信输入法进程已运行；若直接写文件，确认采用原子替换（先写临时文件再 `mv`） |
| 升级后失效 | 官方升级覆盖了 App，重新执行 `fetch` → `build` → `install` |
| `preflight.sh` 报错 | 新版微信输入法变更了内部符号，需参考 `docs/REVERSE-ENGINEERING.md` 适配 |

<details>
<summary>查看日志格式与字段说明</summary>

每次有效触发输出三行日志：

```text
key key=60 target=1 before=0 after=0 toggled=1 final=1
tipdiag storage=0x... raw=0x... session=0x... sessionID=123456 active=1 cursor=(812.0,438.0,1.0,18.0)
tip key=60 ascii=1 shown=1
```

| 字段 | 含义 |
| --- | --- |
| `key` | 触发的 macOS keyCode |
| `target` | 目标模式（`1` = 英文，`0` = 中文） |
| `before` / `after` | 微信输入法原生处理前后的模式 |
| `toggled=1` | 补丁执行了一次状态纠正 |
| `active` | 输入法当时是否处于激活状态 |
| `cursor` | 系统返回的光标矩形，用于定位提示框 |

外部命令触发时会输出 `command:` 日志：

```text
command: watching /Users/<you>/Library/Application Support/WeTypeSwitch/command
command: target=1 toggled=1 final=1
command: already english
```

| 日志 | 含义 |
| --- | --- |
| `command: watching ...` | 补丁启动时成功建立目录监听（失败时会记录 `command: watch unavailable`） |
| `command: target=1 toggled=1 final=1` | 执行了一次外部模式切换（`toggled=0` 表示当前无可用 `InputController` / `NSApp.delegate`） |
| `command: already english` / `chinese` | 当前已是目标模式，跳过切换 |
| `command: unknown "..."` | 命令文件内容无法识别 |

</details>

<details>
<summary>查看仓库目录结构</summary>

```text
config/WeTypeSwitch.conf     默认快捷键配置
docs/REVERSE-ENGINEERING.md  逆向记录与版本适配指南
src/WeTypeWrapper.c          替换 CFBundleExecutable 的 launcher wrapper
src/WeTypeSwitch.m           核心注入 dylib（按键拦截、模式纠正、原生提示）
scripts/fetch.sh             备份本机官方 App 到 original/
scripts/preflight.sh         符号 / 方法 / 字段存在性预检
scripts/build.sh             universal 构建 + ad-hoc 重签名到 build/
scripts/smoke.sh             mock 宿主环境行为测试
scripts/install.sh           安装到 /Library/Input Methods 与 /usr/local/bin/wetype-mode
scripts/set-keys.sh          安装后修改快捷键
scripts/wetype-mode          外部命令行中英切换工具
scripts/rollback.sh          恢复官方 App 并移除 wetype-mode
tools/                       符号检查与测试辅助源码
```

> `original/` 与 `build/` 已加入 `.gitignore`，不会被提交。

</details>

---

## 已知限制

- 快捷键仅在微信输入法为当前激活输入法时生效，切到其他输入法后不会拦截按键；`wetype-mode` / 命令文件需微信输入法进程已运行，且为静默切换（不弹提示框）。
- 依赖微信输入法内部符号与字段偏移，大版本更新可能失效。
- 采用本地 ad-hoc 重签名，代码签名身份与官方不同。
- 仅处理中/英文模式切换，不涉及简繁、全半角等其他状态。

---

## 免责声明

本项目为非官方技术实验工具，与腾讯公司及微信输入法团队无任何关联。通过运行时注入修改软件行为可能违反原软件许可协议，亦可能在系统或应用更新后失效或引发异常，请在充分了解风险的前提下自行使用。

本仓库不包含任何微信输入法二进制文件；`original/` 中的文件均由 `fetch.sh` 从你本机复制生成，不会提交至 Git。

本项目自身源码以 [MIT License](LICENSE) 开源。
