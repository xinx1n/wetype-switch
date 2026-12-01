# 微信输入法改造记录

本文记录 WeTypeSwitch 依赖的微信输入法内部结构、验证方法和版本适配思路，对应微信输入法 **3.0.0 (670)**。

## 目标

微信输入法对外只提供「使用 shift 切换中英文」这一个 toggle。我们需要：

- 左 Shift 单击 → `isASCIIMode = false`（中文）
- 右 Shift 单击 → `isASCIIMode = true`（英文）

并且保持在同一个输入法进程内，不切换系统输入源。

## App 结构

```text
/Library/Input Methods/WeType.app/Contents/
├── MacOS/
│   ├── WeType                      主程序（universal，约 160 MB）
│   ├── WeTypeAccessibilityChecker  自带的辅助功能检查器
│   ├── WeTypeRelaunch
│   ├── WeTypeSettings.app          设置窗口（Flutter）
│   └── WeTypeFeedback.app
├── Frameworks/                     Sparkle、FlutterMacOS、wcwss 等
└── Resources/
```

主程序是 Swift + Objective-C 混合的 universal binary。输入法由系统通过 IMKit 启动，进程内完成按键分发、候选窗、提示框。

## 为什么用 wrapper + dylib

直接改主二进制风险高：文件大、签名会失效、每次升级都要重新打补丁。

当前方案：

1. 把原 `WeType` 改名为 `WeType.real`（内容不动）。
2. 放一个几十 KB 的 `WeType`（`src/WeTypeWrapper.c`）作为新的 `CFBundleExecutable`。
3. wrapper 设置 `DYLD_INSERT_LIBRARIES=.../WeTypeSwitch.dylib`，然后 `execv` 原二进制。
4. dylib（`src/WeTypeSwitch.m`）在 constructor 里找到主镜像、解析符号、swizzle 方法。

这样补丁逻辑集中在 dylib，升级后只要符号没变就能重新构建，不需要改腾讯的二进制。

注入依赖两个 entitlement，所以安装时必须重签名：

- `com.apple.security.cs.allow-dyld-environment-variables`
- `com.apple.security.cs.disable-library-validation`

`build.sh` 会从官方 App 取出原 entitlements，补上这两个布尔值，再签 wrapper、`WeType.real`、dylib 和整个 App。

> 从非 `/Library/Input Methods` 位置启动 WeType 时，微信输入法会自己弹「无法从当前位置打开」，所以 `build/WeType.app` 只能用来检查，不能双击运行。

## 符号解析

微信输入法没有导出 Swift 符号，但主二进制的 `LC_SYMTAB` 里保留了本地符号。dylib 的做法：

1. 遍历 `_dyld_image_count()`，找到 `MH_EXECUTE` 的主镜像。
2. 从 `LC_SYMTAB` 取 `nlist_64` 和字符串表。
3. 用 `strcmp` / 前缀匹配拿到符号的 `n_value`，加上 slide 得到运行时地址。
4. 字段偏移（`...vpWvd`）在运行时读 4 字节得到。

不写死任何地址，所以小版本更新后通常还能用。

## 关键符号

| 符号 | 用途 |
| --- | --- |
| `_$s6WeType1GV7settingAA13GlobalSettingCvpZ` | `GlobalSetting` 单例指针 |
| `_$s6WeType13GlobalSettingC11isASCIIModeSbvpWvd` | `isASCIIMode` 字段偏移（文件初始值 `56 / 0x38`） |
| `_OBJC_CLASS_$__TtC6WeType15InputController` | 输入控制器 |
| `-[InputController handleEvent:client:]` | 键盘事件入口，补丁在这里 swizzle |
| `_$s6WeType15InputControllerC8_session...vpWvd` | `_session` 字段偏移（文件初始 `56`，本机运行时 `64`，**weak**） |
| `_$s6WeType15InputControllerC8isActiveSbvpWvd` | `isActive` 字段偏移（文件初始 `81`，本机运行时 `89`） |
| `_$s6WeType12InputSessionC9sessionIDSuvpWvd` | `sessionID` 字段偏移（`16 / 0x10`） |

> `vpWvd` 是 `__DATA` 里的一个可写全局变量，不是编译期常量。`InputController` 继承系统的 `IMKInputController`，Swift 运行时会在加载镜像时按当前系统里父类的实际大小重算这些偏移。所以文件里读到的是编译时的初始值（如 `_session=56`），进程里实际使用的是调整后的值（本机 macOS 上 `_session=64`、`isActive=89`）。
>
> 这也是本项目坚持在运行时解析字段偏移、而不是写死数字的原因。日志里的 `sessionOffset=64`、`isActiveOffset=89` 就是真实生效的值。
| `_$s6WeType5ToastC17showInputModeTips...` | 光标处的「中 / 英」提示 |
| `_$s6WeType7WindowsV10cursorRect...` | 根据 `sessionID` 取光标矩形 |

## 事件链路

- `InputController.recognizedEvents:` 返回 `0x1402`，包含 `flagsChanged`、`keyDown` 和鼠标按下。
- 原生 `_handleShiftSwitch` 不区分左右 Shift，最后走 toggle。
- 补丁在 `handleEvent` 返回后读取 `GlobalSetting.isASCIIMode`，和目标不一致时调用 `-[InputController changeInputMode]`（内部转到 `AppDelegate.changeInputMode`，读的也是 `GlobalSetting + 0x38`）。

补丁的按键判定：

| 情况 | 行为 |
| --- | --- |
| 绑定键按下后原样松开 | 触发 |
| 按住绑定键时按了其它键 / 点了鼠标 | 本次不触发 |
| 按住绑定键时又加了 Command / Control / Option | 本次不触发 |
| 绑定键是 Caps Lock | 每次 `flagsChanged` 触发一次 |
| 绑定键不是修饰键（如 F13） | `keyDown` 触发，忽略 auto-repeat |

## 提示框

原生链路在 `InputController.switchInputMode(isCapsLockOn:)` 里：

```swift
let sessionID = session.sessionID
Toast.showInputModeTips(sessionID, type: 0, isASCIIMode: newValue)
```

`Toast.showInputModeTips` 内部：

1. `Windows.cursorRect(sessionID)` 取光标矩形。
2. 如果原点是 `(0,0)`，直接 return（只写一条日志）。
3. 根据 `type` / `isASCIIMode` 选图片：`input_simplified`、`input_english`、`input_traditional`、`input_full_width`、`input_half_width`。
4. `ToastWindow.show(view, position:shouldFlip:)` 显示。

### type 取值

| type | 含义 | 备注 |
| --- | --- | --- |
| 0 | 普通中英切换 | 原生 `switchInputMode` 用的值，**不检查设置** |
| 1 | Shift 热键触发 | 内部检查 `settingfunction_inputModeHotKey`，关闭后不显示 |
| 2 | 默认分支 | |
| 3 | 简繁切换 | |
| 4 | 全角 | |
| 5 | 半角 | |

补丁固定传 `0`，所以关闭「使用 shift 切换中英文」不会影响提示。

### `_session` 是 weak 引用

`InputController._session` 是 Swift 的 weak 字段。字段里存的是 weak 旁表（side table）指针，不是 `InputSession` 对象本身。

如果直接解引用：

1. 读出的 `sessionID` 是垃圾值；
2. `Windows.cursorRect` 里的 `InputSessionCache.getSession(by:)` 查不到；
3. `Toast.showInputModeTips` 在 `cursor == (0,0)` 时提前返回；
4. 表现为「切换正常、日志 `shown=1`，但没有提示框」。

正确做法与原生一致：用 `swift_weakLoadStrong(storage)` 取强引用，读 `[session + 0x10]`，再 `swift_release`。

## 配置

dylib 启动时按顺序找配置：

1. 环境变量 `WETYPESWITCH_CONFIG`
2. `~/Library/Application Support/WeTypeSwitch/WeTypeSwitch.conf`
3. App 内 `Contents/Resources/WeTypeSwitch.conf`

格式是 `键 = 值`，`#` 或 `;` 之后是注释。值支持键名和 0–127 的 keyCode，`none` 表示禁用。

安装后的改键入口是 `scripts/set-keys.sh`：它写入用户配置、结束旧的微信输入法进程，配置在下次启动时生效。

## 诊断日志

每次有效按键：

```text
key key=56 target=0 before=1 after=1 toggled=1 final=0
tipdiag storage=0x... raw=0x... session=0x... sessionID=123456 active=1 cursor=(812.0,438.0,1.0,18.0)
tip key=56 ascii=0 shown=1
```

- `raw` 是 weak 字段里的旁表指针，`session` 是 `swift_weakLoadStrong` 之后的真实对象。
- `cursor` 为 `(0,0,0,0)`：`sessionID` 不在缓存里，或 `active=0`。
- `cursor` 正常但没有提示框：继续查 `ToastWindow.show`（窗口层级、节流）。

日志超过 4 MB 时在进程内轮转：当前文件改名为 `WeTypeSwitch.log.1`，再重新打开新文件，因此最多保留两份。

## 版本适配

微信输入法升级后：

```bash
./scripts/fetch.sh
./scripts/preflight.sh
```

`preflight.sh` 会检查类、方法、符号、字段偏移和 `handleEvent:client:` 是否还在。`build/symcheck` 会打印解析到的偏移，确认和补丁假设一致。

如果 preflight 失败，用 Xcode 的 `lldb` 静态反汇编确认新结构：

```bash
lldb -b \
  -o 'target create --arch arm64 "original/WeType.app/Contents/MacOS/WeType"' \
  -o 'disassemble --start-address 0x100147c9c --count 60'
```

要看的点：

1. `switchInputMode(isCapsLockOn:)` 里怎么取 `sessionID`（是否仍走 `swift_weakLoadStrong`）。
2. `Toast.showInputModeTips` 的参数顺序和 `type` 分支。
3. `GlobalSetting.isASCIIMode` 的字段偏移有没有变。

## 测试宿主

`scripts/smoke.sh` 编译一个纯 Objective-C 的 mock 宿主：

- 用汇编别名模拟补丁需要的 Swift 符号（`GlobalSetting`、`InputSession`、`Toast`、`cursorRect`）。
- 用 `swift_weakLoadStrong` / `swift_release` 的 mock 代替 Swift 运行时。
- 覆盖 10 个场景：左/右 Shift、重复按键、原生 toggle 同时开启、Shift+按键、Shift+点击、Shift+Command、自定义按键、非修饰键触发。
- 还会走一遍 `wrapper → WeType.real → dylib` 的真实启动形态。

这是 mock 测试，只验证补丁逻辑和符号接线，不代表真实 WeType 的 Toast 一定上屏；真机验证仍需安装后看日志。
