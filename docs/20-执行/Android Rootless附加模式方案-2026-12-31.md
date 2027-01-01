# Android Rootless 附加模式方案（第 4 种 Rootless 模式）

> 日期：2026-12-31
> 状态：**已实现（主机侧 Kotlin/Dart 编译与测试通过）；真机验收待第 8 轮包安装确认**
> 关联：[Android 四模式与平台拆分实施方案](Android四模式与平台拆分实施方案-2026-12-03.md)（§15 增量）、[产品架构总览](../00-总览/产品架构总览.md) §4.2、[UI 设计规范](../../.ai/rules/ui_design_spec.md) §9。

---

## 1. 背景与 owner 第 8 轮反馈

第 8 轮真机反馈（Android Rootless）：

1. 现有「普通独占」界面描述不准确，应为「利用通知或闹铃通道独占输出」；连接耳机时该通道（尤其闹铃通道）仍从手机扬声器外放，需要在说明弹框中重点强调。
2. Shizuku 模式仍存在双音频（原声 + 处理声叠加）。
3. RootlessJamesDSP 无需 Shizuku 即可处理音频，与现有 Rootless 模式不同；它仅使用现有 Android 权限即可操作（代价是可能丢失音频或部分 App 不支持），应作为**第 4 种 Rootless 模式**。
4. Shizuku 的定位是「单独应用附加」（按应用白名单处理）；两者通常都不应出现双音频，部分不适配 App 仍可能有问题。

## 2. 四种 Rootless 模式定位

Android Rootless 现为四种模式（`AndroidProcessingMode.modesOf('rootless')` 顺序）：

| 模式 | id | 处理范围 | 原声处理 | 处理声输出 | 前置依赖 | 主要边界 |
|---|---|---|---|---|---|---|
| 普通独占 | `rootless` | 全部可捕获媒体/游戏 | 媒体流音量压零 | 通知流或闹铃流 | `MODIFY_AUDIO_SETTINGS` + 通知/闹铃流可用 | 耳机/蓝牙时闹铃通道通常外放；不可捕获的导航音会被一并压掉 |
| 附加 | `rootless_attach` | 全部可捕获媒体/游戏 | 逐会话静音原声（系统内置静音 AudioEffect） | 普通媒体流（耳机/蓝牙正常） | 无需 Root/Shizuku；建议一次性授予 DUMP 会话权限 | 无 DUMP 时只能靠控制会话广播，部分应用可能双音频；禁止捕获/拒绝效果的 App 可能无声或残留原声 |
| Shizuku | `rootless_shizuku` | 仅勾选 UID（空名单 = 全部） | 逐会话静音原声（仅目标 UID） | 普通媒体流 | Shizuku App 运行 + 授权（并自动授予自身 DUMP） | Shizuku 未就绪时回退「附加」；仅用于按应用附加与授权自动化 |
| 系统全局 | `system_fx` | 系统 session 0 就地处理 | 无副本（原位处理） | 系统混音 | 无需 Root/Shizuku | 仅支持内置 DynamicsProcessing 近似能力，效果器白名单受限 |

产品口径：**附加**是「免 Shizuku、抓全部应用、逐会话静音原声」的通用 Rootless 路径；**Shizuku**是「按应用选择 + 逐会话静音原声」的增强路径，不再以「无 per-app 静音能力」为由放任重叠；**普通独占**仅保留给需要流级压零、不介意通知/闹铃通道行为的场景。

## 3. 附加模式设计

### 3.1 数据流

```
其它 app 播放（STREAM_MUSIC / USAGE_MEDIA|GAME|UNKNOWN）
   ├─ AudioPlaybackCapture（MediaProjection，excludeUid 自身）
   │      → AudioRecord 48k float → JNI auradsp_process → AudioTrack
   │        （USAGE_MEDIA，ALLOW_CAPTURE_BY_NONE，普通媒体流）
   └─ 原声：SessionMuteManager 给每个活跃播放会话挂系统内置静音效果
            （DynamicsProcessing 输入增益 -200 dB；回退隐藏 Volume UUID）
```

- 不修改媒体/通知/闹钟音量，不占用通知/闹钟流。
- 输出走普通媒体流，因此耳机/蓝牙耳机正常；不再出现普通独占「处理声走闹铃从扬声器外放」的问题。
- 处理声输出使用 `ALLOW_CAPTURE_BY_NONE`，避免被自己的捕获再次抓取。

### 3.2 会话表与权限

逐会话静音需要知道活跃播放会话（session id / uid / usage）。来源按优先级：

1. **本应用持有 `android.permission.DUMP`**：`SessionDump.dumpDirect()` 通过隐藏 API 豁免反射 `ServiceManager.getService("media.audio_policy")` + `IBinder.dumpAsync`，写管道读回后按既有两代格式解析（无需 Shizuku 服务运行）。
2. **Shizuku 已运行且已授权**：经 `ShizukuBridge.dumpAudioPolicy()` 取同一份 dump。
3. **控制会话广播兜底**：始终监听 `AudioEffect.ACTION_OPEN_AUDIO_EFFECT_CONTROL_SESSION` / `ACTION_CLOSE_AUDIO_EFFECT_CONTROL_SESSION`；没有 DUMP 时，主动广播会话的应用仍可被静音。

DUMP 获取方式（与 RootlessJamesDSP 同路径，**无需 Root**）：

- 一次性 ADB：`adb shell pm grant com.auradsp.app android.permission.DUMP`；
- 或借已授权 Shizuku 调用 `ShizukuBridge.grantSelf()` 自动授予（授予后附加模式不需要 Shizuku 继续运行）。

Manifest 声明 `android.permission.DUMP`（`tools:ignore="ProtectedPermissions"`），`ModeProbeResult.dumpGranted` 由原生探测回传，UI 据此显示就绪/警告与授权入口。

### 3.3 逐会话静音实现（`SessionMuteManager`）

- 监听 `AudioManager.registerAudioPlaybackCallback` 唤醒 + 700ms 轮询，对比当前可捕获 usage（MEDIA/GAME/UNKNOWN）会话表。
- 目标 UID：附加模式为空（全部可捕获会话）；Shizuku 模式为白名单 UID 集合。
- 对每个目标会话优先创建 `DynamicsProcessing(Int.MAX_VALUE, sid, null)` 并 `setInputGainAllChannelsTo(-200f)`；失败回退隐藏 Volume 效果 UUID `09e8ede0-ddde-11db-b4f6-0002a5d5c51b`（`setParameter(2, 1)` / `setParameter(0, -96)`，经 `HiddenApiExempt` 反射）。
- 监听启用/控制状态，效果被关闭或被其他应用夺权时尝试恢复；失败记录日志并释放。
- 会话消失、停止捕获、泵异常、服务销毁时统一释放；释放放到单独 reaper 线程避免阻塞主线程。
- 失败/不兼容只跳过该会话并记录，不中断捕获泵；`lastError` / `attachedCount` 供诊断。

### 3.4 捕获服务与状态机

- `AudioCapturePort.start(... muteSessions:)` 新参数透传到 `AuraForegroundService.EXTRA_MUTE_SESSIONS`。
- 服务在非独占输出时启动 `SessionMuteManager.start(this, uids.isEmpty ? null : uids.toSet())`；停止/异常/销毁路径全部调用 `stop()`。
- Dart `togglePower()`：
  - `rootless_attach`：若 Shizuku 已授权且尚未持有 DUMP，先尝试一次性 `grantSelf()` 并刷新探测；输出 `music`、`muteMedia=false`、`muteSessions=true`、空 UID。未取得 DUMP 时仍允许启动，但弹出警告提示（`noticeAttachNoDump`）。
  - `rootless_shizuku`：就绪时按 `config.androidCaptureUids` 传 UID 且 `muteSessions=true`；未就绪时回退全量附加（空 UID + `muteSessions=true`）并提示 `noticeExclusiveFallbackShizuku`。
  - 切离捕获类模式（进入 Root/系统全局）时自动停止捕获，避免后台残留静音效果。

### 3.5 Shizuku 定位调整

- 设置页 Rootless 分组顺序：普通独占 → 附加 → Shizuku → 系统全局。
- Shizuku 模式仍负责：按应用白名单捕获 + 自动授权（DUMP/RECORD_AUDIO）+ 当前出声应用列表。
- 白名单变更在下次开启处理时生效（UI 明示）；Shizuku 未就绪时回退附加模式，不再静默退回「无原声静音的全量捕获」。

## 4. UI 与文案

- 普通独占副标题改为「利用通知或闹铃通道独占输出」；说明弹框在闹铃行后新增耳机警告行：连接耳机/蓝牙耳机时闹铃通道通常仍从手机扬声器外放，需要耳机输出请改用「附加」或「Shizuku」。
- 附加磁贴副标题：「抓全部应用并逐会话静音原声（免 Shizuku）」。
- 附加模式底部状态块：
  - 已授予 DUMP → 绿色「原声静音已就绪（已授予 DUMP 会话权限）」；
  - 未授予且 Shizuku 就绪 → 警告 + 「通过 Shizuku 授权会话权限」按钮；
  - 未授予且 Shizuku 未就绪 → 警告 + 可复制的 ADB 命令。
- Shizuku 文案明确「只处理勾选的应用并静音原声」「勾选应用会逐会话静音原声」，不再出现「重叠/无 per-app 静音」的旧口径。
- 三语 arb（zh/en/ja）同步新增/修改上述键并重新生成 gen 文件。

## 5. 代码落点

- Kotlin：`HiddenApiExempt.kt`、`SessionDump.kt`（DUMP 探测/直读/usage 判定）、`SessionMuteManager.kt`、`AuraForegroundService.kt`、`MainActivity.kt`、`RootEffectBridge.kt`（改用统一隐藏 API 豁免）、`AndroidManifest.xml`。
- Dart：`core/android_processing_mode.dart`、`core/audio_modes.dart`、`core/state/state_audio_android.dart`、`core/state/state_audio_modes.dart`、`platform/port/{audio_capture,shizuku}.dart`、`platform/capture/android_audio_capture.dart`、`platform/android/shizuku_port_impl.dart`、`features/settings/{settings_audio_tab.dart,panels/sections.dart}`、`l10n/app_{zh,en,ja}.arb`。
- 测试：`test/android_capture_test.dart`、`test/android_processing_mode_test.dart`、`test/audio_modes_test.dart`、`test/settings_android_mode_test.dart` 等。

## 6. 失败边界与用户预期

| 场景 | 行为 |
|---|---|
| 未授予 DUMP 且 Shizuku 不可用 | 捕获仍可启动；仅控制会话广播可静音；UI/启动提示可能双音频，给出 ADB 命令 |
| 应用禁止 AudioPlaybackCapture（DRM/ALLOW_CAPTURE_BY_NONE） | 捕获不到该应用；不会产生处理声；原声正常 |
| 应用拒绝静音效果 / 效果被夺权 | 记录日志并跳过；该应用可能残留原声（双音频） |
| 部分应用不广播控制会话 | 无 DUMP 时无法发现会话，可能双音频；有 DUMP 时可正常发现并静音 |
| Shizuku 未就绪 | Shizuku 模式回退附加（全量捕获 + 逐会话静音），提示用户 |
| 停止/异常/进程被杀 | 服务停止路径释放全部效果；进程被杀时系统随进程回收效果，音量未被修改，无残留静音风险 |

## 7. 验证

- 主机侧：Android release 打包 `python tools/run.py pack --platform android --build --ksu require --no-progress-ui` 通过（含 Kotlin release 编译；首次编译暴露 `SessionMuteManager` 唤醒锁误用 `Any()` 无 `wait/notifyAll`，改为 `ReentrantLock/Condition` 后重打通过）；`flutter analyze` 干净；`flutter test test/android_capture_test.dart test/android_processing_mode_test.dart test/audio_modes_test.dart test/settings_android_mode_test.dart test/android_mode_probe_race_test.dart test/android_root_effect_test.dart` 全通过；`python test/smoke/smoke_android_capture.py` ALL PASS（含 §14 附加模式/DUMP/SessionMuteManager/三语/UI 规范检查）；`python tools/run.py gate all` 13/13。
- 真机验收（待第 8 轮 Android 包安装）：授予 DUMP 后附加模式 logcat `session mute attached` 且 `dumpsys media.audio_flinger` 出现对应会话的 DynamicsProcessing/Volume 效果；耳机输出正常；停止后效果释放；Shizuku 模式只静音勾选 UID 会话；未授予 DUMP 时出现警告且不崩溃。

## 8. 第 9 轮反馈更新（2027-01-01）

- **Android 13 会话发现修复（双音频根因）**：API 33 的 `dumpsys media.audio_policy` 不再输出播放器段，活跃会话只在 `dumpsys audio` 的 `PlaybackActivityMonitor` `players:` 行（`AudioPlaybackConfiguration`）出现。`SessionDump.kt` 改为合并两份 dump：`dumpDirect()` 取 `media.audio_policy`，新增 `dumpAudioDirect()` 取 `audio`；`dumpAsync` 反射参数修正为 `FileDescriptor`；新增 `AudioPlaybackConfiguration` 行解析与 `parseMerged()`（policy 白名单 + audio 活跃播放器按 sessionId 去重），`SessionMuteManager` 同时取两份 dump 并解析，附加/Shizuku 在 Android 13 真机可发现会话并逐会话静音原声；daemon `SessionParser.java` 同步解析并重建 `watch_daemon.dex`（30,544 B）。
- **磁贴顺序**：Rootless 分组顺序改为 **附加 → 普通独占 → Shizuku → 系统全局**（`AndroidProcessingMode.modesOf` / `AudioModes.android` 同步）。
- **切模式自动关闭引擎**：切换 Android 处理模式（含同族内切）时自动解除旧模式 attached 状态、旁路并关闭电源，停止捕获链；不再沿用旧 attached 状态导致电源/效果残留。
- **验证**：`flutter analyze` 无问题；全量 `flutter test` 2669 通过、5 skipped；`python test/smoke/smoke_android_capture.py` ALL PASS；Android release 打包通过（见 [文档全面复核与三端全量包-2026-12-29.md](文档全面复核与三端全量包-2026-12-29.md) §17）。
