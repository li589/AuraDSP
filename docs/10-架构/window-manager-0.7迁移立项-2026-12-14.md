# window_manager 0.5.2 → 0.7.2 迁移立项（2026-12-14，owner 裁定立项后开工）

登记出处：A5 准备文档 §七-3（「window_manager 先不升 0.7.x，只保证 0.5.2 在 3.50.3
上可编可跑；0.7.x 迁移另立项」）。owner 2026-12-14 指示：**立项后开始**。A5 已落地
Flutter 3.50.3 / Dart 3.14.3 / nativeapi 0.6.3，满足 0.7.x 的门槛
（`sdk: ^3.14.0, flutter >=3.50.0`）。

## 一、背景与现状

- 依赖：app `window_manager: ^0.5.2`（lock 0.5.2）；向导 `^0.5.1`（lock 0.5.2）。
- 上游 0.6.0 是**重写**：窗口核心迁到 nativeapi（每平台插件代码删除，一个 C++ 核驱动
  macOS/Windows/Linux）；0.5.x API 原样移到 `package:window_manager/legacy.dart`，全部标
  `@Deprecated`，后续版本会删除；0.7.0 要求 Flutter 3.50 / Dart 3.14 + nativeapi 0.6.0；
  0.7.2 要求 nativeapi / nativeapi_flutter ≥ 0.6.3（本仓 A5 后正好 0.6.3）。
- 现行用法收口在两处（全部经 `WindowPort`，实现只有 `TrayService`）：
  - **app `platform/tray/tray_service.dart`（10 处）**：`ensureInitialized`、
    `setPreventClose(true)`、`addListener(_WindowCloseListener)`、
    `hide/show/focus/restore/setFullScreen/destroy`。`_WindowCloseListener`：
    `onWindowClose` → `handleWindowClose()`（关窗到托盘隐藏，或退出）；
    `onWindowMinimize` → `setWindowVisible(false)`（**只改应用层可见性 notifier，
    窗口仍最小化在任务栏**）；`onWindowRestore/Maximize/Unmaximize` →
    `setWindowVisible(true)`。
  - **向导 `main.dart`**：`ensureInitialized`、`WindowOptions(size 920×600, center,
    title, windowButtonVisibility:false, titleBarStyle:hidden)`、
    `waitUntilReadyToShow`、`setAsFrameless`、`setResizable(false)`、`show`、`focus`；
    **`src/app.dart`**：`close`、`minimize`、`DragToMoveArea`（自绘 44px 标题栏）。
- 迁移必须保持的行为契约：关窗按钮 = 隐藏到托盘（音乐继续），托盘「退出」才真退；
  最小化 = 窗口进任务栏 + 应用层可见性 false（泵降频）；恢复/最大化/取消最大化 =
  可见性 true；托盘恢复 = restore+show+focus；全屏切换；无边框 + 拖拽区（向导）；
  开机自启静默启动（`startInTray`）。
- 升级收益（0.6/0.7 CHANGELOG）：Windows 关闭/任务栏/Snap 布局修复、隐藏启动窗口的
  resolve/bind、透明阴影、多窗口与原生标题栏能力，以及摆脱即将删除的 legacy 桥。

## 二、目标

| 编号 | 目标 | 判据 |
|---|---|---|
| G1 | 行为契约不变 | §一 逐条真机手验（Windows + Linux；向导含关闭/最小化/拖拽） |
| G2 | 升到 `window_manager: ^0.7.2`，**不用 legacy 桥** | 两个 pubspec 均 ^0.7.2；`rg 'legacy.dart'` 为空；analyze 0（legacy 全 @Deprecated，零告警口径不允许用它过渡） |
| G3 | 门禁全绿 | analyze 0、官方 Dart 门禁 199/199、全量冒烟 259/9/0、Windows 应用与向导构建成功 |

## 三、API 映射（0.5.2 → 0.7.2 native API）

| 0.5.2 | 0.7.2 |
|---|---|
| `WindowManager.instance.ensureInitialized()` | 不需要（native 核自管理；实测后删） |
| `WindowManager.instance.setPreventClose(true)` | `window.addListener` 收到 `WindowCloseRequestedEvent` 时按策略 `event.request.cancel()` |
| `addListener(WindowListener)` + `onWindowClose` | 同上；`onWindowMinimize/Restore/Maximize/Unmaximize` → `WindowMinimizedEvent` / `WindowRestoredEvent` / `WindowMaximizedEvent` |
| `WindowManager.instance.hide/show/focus/restore` | `window.hide()/show()/focus()/restore()` |
| `WindowManager.instance.setFullScreen(enabled)` | `window.isFullScreen = enabled` |
| `WindowManager.instance.destroy()` | `Application.instance.quit(0)`（`window.close()` 会走关闭请求与拦截，托盘「退出」要绕过） |
| `WindowOptions(size, center, title, windowButtonVisibility, titleBarStyle)` | `WindowManager.instance.getCurrent()!` 后逐项：`setSize(...)`、`center()`、`title=`、`isWindowControlButtonsVisible=false`、`titleBarStyle=TitleBarStyle.hidden` |
| `waitUntilReadyToShow(options, cb)` | 无同名 API：启动即 `window.hide()`，首帧后 `show()/focus()`（防白屏），或 nativeapi 的 show 钩子（实现时按实测选） |
| `setAsFrameless()` / `setResizable(false)` | `window.setFrameless(true)` / `window.isResizable = false` |
| `DragToMoveArea(child:)` | 同名（nativeapi_flutter 导出，可显式传 `window:`） |

## 四、实施分段

- **S1 依赖**：两份 pubspec → `^0.7.2`；`flutter pub get`；analyze 先列出破点（预期只在
  上述两处文件）。
- **S2 托盘服务**（`tray_service.dart`）：取 `Window`（`WindowManager.instance.getCurrent()!`）；
  事件改 `window.addListener`（关闭请求 → `handleWindowClose()` 后按结果 cancel；最小化 /
  恢复 / 最大化只改 `setWindowVisible`）；hide/show/focus/restore/isFullScreen 换窗口对象；
  退出 `Application.instance.quit(0)`；删 `ensureInitialized`。
- **S3 向导**（`main.dart` + `src/app.dart`）：Window 属性替代 `WindowOptions`；frameless /
  resizable / size / center / show / focus；`close()` / `minimize()`；`DragToMoveArea` 保留；
  启动防白屏。
- **S4 验证与收口**：analyze 0、Dart 门禁、全量冒烟、Windows 应用 + 向导构建、真机手验
  （关窗到托盘 / 托盘退出 / 最小化与恢复 / 最大化 / 全屏 / 自启静默托盘启动 / 向导关闭 /
  无边框拖拽与双击）/ Linux 托盘；登记与记忆。

## 五、风险与回退

- **关闭语义**：从「setPreventClose + WindowListener」改为「close 请求 + cancel」。cancel
  时机错会表现为「关窗不隐藏也不退出」或「退出被拦」——手验必做。初始化失败路径
  （托盘不可用）要保持「关窗直接退出」。
- **事件合并**：0.7 的 resize/move 每变化一次只发一条事件（不再是流 + 终值），
  本仓未用 resize/move 监听，无影响。
- **向导启动**：没有 `waitUntilReadyToShow`；隐藏/显示时序不当会闪白（手验）。
- **回退**：依赖 + 2~3 个文件单点改动，独立提交组织；出问题 revert 回 0.5.2。

## 六、工作量

约 1–2 人日（2 个文件约 18 处调用）+ 真机手验。
