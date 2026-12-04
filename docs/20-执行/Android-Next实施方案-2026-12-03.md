# Android Next 实施方案（M-A1 ~ M-A6 落地规划）

- 基线提交：`68dfe53e`（`feature/linux`）
- 参考文件：[Android 开发路线与目录重组及首批跨平台兼容方案](../10-架构/Android开发路线与目录重组及首批跨平台兼容方案-2026-12-02.md)
- 产品口径：[产品架构总览](../00-总览/产品架构总览.md)
- 文档定位：本文是路线文档的**执行层**。路线文档回答"做什么"，本文回答"按什么顺序做、改哪些文件、怎么验收、哪里会翻车"。

> **路径更新（2026-12-04，M-A1 已由四模式 B4 执行）**：`core/android/registrar/` → `hal/`
> （正式产物 `hal/effect/libauradsp_effect.so`）；`vendor-src/` → `platform-src/`
> （`libjamesdsp` 已删，引擎统一 `engine/` 内核）；`spike-global-effect/` → `_archive/`；
> 模块部署 → `core/android/ksu_module/`。下文涉及旧路径处按此换算；
> 实施结果见 [Android四模式与平台拆分实施方案 §9 B4](Android四模式与平台拆分实施方案-2026-12-03.md)。

---

## 一、现状基线（实查，非推定）

### 1.1 M-A0 / Batch 1 已完成并验证

| 能力 | 证据 |
|---|---|
| 引擎交叉编译 | `libauradsp_engine.so` 双 ABI（arm64-v8a / armeabi-v7a），64 导出符号与桌面一致，LOAD 段 16KB 对齐 |
| CMake 接入 | `CMakePresets.json` 的 `android-arm64` / `android-armeabi-v7a`，`ANDROID_PLATFORM=android-26` |
| 平台端口 | `engine/platform/android/{fs,env,log,module}_android.cpp` |
| Gradle 直连 NDK | `android/app/build.gradle.kts:21/31/36-38`，minSdk 26，`-DAURADSP_ENABLE_PLUGINS=OFF` |
| 平台抽象 | `lib/platform/platform_profile.dart`、`lib/platform/storage/app_storage_android.dart` |
| 存储通道 | `MainActivity.kt` 的 `com.auradsp/storage` MethodChannel |
| 模式路由 | `core/audio_modes.dart` 的 `platform` 范式 + `root`/`rootless` |
| 启动降级 | `engine/audio_isolate.dart:2766` → `localBackendState='pending-platform-service'` |
| 设置页分流 | `features/settings/settings_audio_tab.dart`、`panels/sections.dart`、`panels/vb_theme.dart` |
| 静态门禁 | `test/smoke/smoke_android_source_table.py`（CI 已接入） |
| 真机验证 | `22041216C / Android 13 / arm64`：安装、冷启、无红屏、引擎总览空闲 |

### 1.2 关键缺口（决定了后续顺序）

> **2026-12-04 状态注记**：下列 1/2/3 已随 M-A2/M-A3 首轮与 B4/M-A1 落地而过时——
> 音频 I/O 已接通（Rootless 捕获链），依赖已按需引入，HAL 双内核已删（`libjamesdsp`
> 移除、统一 `engine/` 内核，正式产物 `libauradsp_effect.so` 且数据面闭环）。
> 缺口 4（发版工程）与 5（门禁）仍成立——正是 Next-6/M-A5 的目标。
> 历史记录保留如下，供回溯。

1. **零音频 I/O**：全仓 `grep AudioRecord|AAudio|AudioTrack|AudioPlaybackCapture|MediaProjection|ForegroundService` 在 `lib/` 与 `android/` 下**零命中**。APK 不出声不是缺陷，是尚未接线。（2026-12-03 起已接通 Rootless 捕获链，见 §10.6）
2. **依赖缺位**：`pubspec.yaml` 里没有 `permission_handler`、`audio_session`、`media_session`、`flutter_foreground_task` 一类依赖。M-A2/M-A3 必然要引入并复核 Android 侧权限声明。
3. **HAL 双内核仍在**：`core/android/vendor-src/`（12 MB）含 `libjamesdsp` + AOSP 头文件快照，`core/android/registrar/` 是独立效果库骨架（含 `AidlEffectBase`、FMQ 数据面、状态机）。M-A1 未动。
4. **发版工程为零**：`installer/android/` 只有 README，没有签名、split-ABI、AAB 流程；当前 APK 是 debug 签名。
5. **门禁极薄**：Android 只有 1 条源码表检查，没有真机回归脚本，M-A2 之后无法靠现有门禁防回归。

---

## 二、本轮已执行项（品牌收口，不含功能）

| 项 | 内容 | 落点 |
|---|---|---|
| 应用显示名 | `android:label` 由 `auradsp_app` 改为 `AuraDSP`（桌面端本来已是 `AuraDSP`，`MaterialApp.title` 也是） | `android/app/src/main/AndroidManifest.xml` |
| 应用图标 | 换为现有 A 字形品牌图标（`design/logo/auradsp-app-icon.svg`），minSdk 26 故直接上 adaptive icon（矢量前景 + 纯色背景），删除 Flutter 默认 PNG | `res/drawable/ic_launcher_foreground.xml`、`res/mipmap-anydpi-v26/ic_launcher{,_round}.xml` |
| 顶栏状态位 | 窄屏/移动断点下，引擎状态徽标从右对齐组内拆出、单独左对齐；宽屏 `MasterStatusConsole` 保持原样 | `features/shell.dart` 的 `_TopBar` |

**未做且需要你裁决**：`applicationId` 仍是 `com.auradsp.auradsp_app`。改包名会导致"升级安装"变成"并存新应用"、已装测试机需要卸载重装、后续 Root 模块的包名白名单也要同步改。**本轮不动**，等你确认是否在 M-A5 发版工程里一次性改。

---

## 三、文案与占位清理矩阵

现状 Android 面板里有 5 处"预留/开发中"字样（`l10n/app_zh.arb` 第 1785-1796 行区间）。它们是**能力尚未落地时的诚实占位**，必须在对应阶段落地时同步改写，否则会变成"谎报已完成"。

| key | 当前文案 | 何时必须改 | 改成什么 |
|---|---|---|---|
| `androidModeHint` | …（开发中） | **M-A3 完成后** | 说明 Rootless 已可用、Root 需装模块；删掉"开发中" |
| `androidPendingServiceHint` | 捕获与输出正在逐步接入 | **M-A3 首个可用构建** | 改为操作指引（如何授权内部音频捕获） |
| `androidRootModulePending` | 模块接口预留中（M-A2 接入） | **M-A4 完成后** | 模块状态 + 安装/检测指引 |
| `androidUsbDacReserved` | 专有输出通道预留（M-A6） | **M-A6 完成后** | 设备列表 + 采样率协商 |
| `androidEngineReadyStatus` | 仅 DSP 核心与探测可用 | **M-A3 完成后** | 改为真实运行态（处理中/空闲/错误） |

**规则**：任何阶段收尾时，逐个核对本表；文案里不允许出现内部代号（如"M-A2"）面向用户展示。

---

## 四、分阶段方案

### Next-2 = M-A2：Android 运行时底座（先做，因为 M-A3 依赖它）

**目标**：让 App 具备"持久状态 + 资源可用 + 后台可活"的地基，仍然不出声。

**现状可复用的部分**：`core/io/resource_gate.dart`、`resource_locator.dart`、`builtin_dirs.dart`、`document_store.dart` 已经是端口化的，只需补 Android 实现。

**改动清单**

1. `lib/platform/storage/app_storage_android.dart`：区分 `filesDir`（预设/状态/缓存索引）与外部导入区；首次启动建目录树，失败要可诊断（不能静默）。
2. 新增 `lib/core/io/saf_bridge.dart` + Kotlin 侧 `SafBridge.kt`：`ACTION_OPEN_DOCUMENT` 拿 URI → 拷入应用私有缓存 → 交给 `ResourceGate` 校验扩展名/大小/哈希。
3. 随包资源释放：`assets` 里的资源包首次启动解压到 `filesDir/resources`，用版本戳避免重复解压；解压要可中断可续（避免半包状态被当成完整资源）。
4. 前台服务骨架：Kotlin `AuraForegroundService`（`foregroundServiceType="mediaPlayback"`）+ 通知渠道；此阶段**只保活空转**，不接音频。
5. 权限声明：`POST_NOTIFICATIONS`(33+)、`FOREGROUND_SERVICE`、`FOREGROUND_SERVICE_MEDIA_PLAYBACK`；`READ_MEDIA_AUDIO` 仅在需要时动态申请。
6. 依赖引入：`permission_handler`、`audio_session`（先只做配置，不接管输出）。

**验收**：真机选中 `.irs/.vdc/.eel/.aurapreset.json` 能进 `ResourceGate` 并被引擎加载；杀进程后预设与配置不丢；通知栏出现常驻通知；`flutter analyze` 零新增告警。

**风险**：SAF 的 URI 权限是"一次性授予"，拷贝策略必须落盘否则重启后失效；资源解压占空间（full 资源包约 160-180 MB），要加"仅 Wi-Fi / 剩余空间检查"。

---

### Next-3 = M-A3：App 内置 Rootless 出声（用户价值最大的一步）

**目标**：不装任何模块，纯 APK 也能处理其它应用的音频。

**参考实现**：`source/RootlessJamesDSP/app/src/main/java/me/timschneeberger/rootlessjamesdsp/service/BaseAudioProcessorService.kt`（已有源码在库，可直接对照，不需外部调研）。

**改动清单**

1. Kotlin `AudioCaptureService`：`MediaProjection` 授权 → `AudioPlaybackCaptureConfiguration`（API 29+）→ `AudioRecord` 以 48 kHz / float32 读取。
2. JNI 桥：新增 `lib/engine/android_audio_bridge.dart` + C++ `engine/platform/android/audio_pump_android.cpp`，把 `auradsp_process` 接进 RT 线程（与桌面 `audio_isolate` 的调用约定保持一致，避免两套 DSP 参数路径）。
3. 输出：`AudioTrack`（`PERFORMANCE_MODE_LOW_LATENCY`）写回；后续可切 `AAudio`，M-A3 先用 `AudioTrack` 保证兼容面。
4. 应用黑名单：按 UID/包名过滤（DRM/`ALLOW_CAPTURE_BY_NONE` 的应用拿不到数据，要给出明确提示而不是静默无声）。
5. 生命周期：服务与引擎同生共死；UI 侧 `localBackendState` 从 `pending-platform-service` 切到真实的 `processing/idle/error`。
6. 采样率对齐：Android 侧固定抓 48 kHz，引擎按现有 `rebuild for sample rate` 能力重配（避免重采样失真进链）。

**验收**：授权后播放音乐能听到处理效果；切换预设听感与桌面一致；锁屏 10 分钟不断流；黑名单应用不受影响；CPU 占用在可接受区间（需实测记录）。

**风险**：`MediaProjection` 每次冷启需要用户确认（这是系统限制，Rootless 的固有代价，必须在 UI 里讲清）；不同 OEM 的 `Fast-Offload` 路径可能抓不到数据；后台被电池优化杀掉需要 M-A2 的前台服务兜底。**这是整个 Android 线最可能翻车的一步，建议单独一批、单独回归。**

---

### Next-4 = M-A1：HAL 单核统一（需 Root 设备）

**目标**：废掉双内核，让系统级 HAL 直接链同一套 `engine/`。

**现状**：`core/android/vendor-src/libjamesdsp` 是旧 DSP 实现，`core/android/registrar/` 已经是 AIDL 效果库骨架。两者尚未归一。

**改动清单**

1. `core/android/registrar/src/` 接入 `engine/` 的 C ABI（`auradsp_engine.h`），删除对 `vendor-src/libjamesdsp` 的依赖。
2. 打通完整 `VendorExtension` 参数集（21 级链：EQ / Convolver / DDC / Liveprog / Spatial / BassMono / Limiter）+ 状态回读。
3. 输出库改名对齐：`libauradsp_effect.so`（保留 `libjdsp.so` 兼容输出一版）。
4. Magisk/KSU 模块脚本：`/vendor/etc`、`/odm/etc`、`/system/etc` 三种 `audio_effects_config.xml` 探测。
5. 从 `vendor-src` 中移除已无用部分（12 MB），只保留必要的 AOSP 头文件快照。

**验收**：Android 14/16 Enforcing 真机上，标准通道 + `vendorExtension` 通道都能控制 21 级内置链，听感与桌面一致；模块离线时 App 无感回落 Rootless。

**风险**：这是唯一会碰系统分区、可能 bootloop 的阶段，必须有"防砖守卫 + 一键卸载"；没有真机就别开工。

---

### Next-5 = M-A4：Root 控制增强与双形态无感切换

**改动清单**：Kotlin `AudioEffect` attach 调度（`core/android/registrar/examples/.../MiniAttach2.java` 已有验证样例）；Root/Rootless 自动探测；模块安装状态检测；失败降级路径必须"无声中断"而非崩溃。

**验收**：装模块 → 自动接管系统全局；关模块 → 无感回退；两种形态切换不需要重启 App。

---

### Next-6 = M-A5：发版工程化

**改动清单**：`installer/android/pack.py` + `installer/packkit/android/`（build/signing/artifacts/cli/release_plan）落地 split-ABI APK、universal APK、AAB、可选 KSU 模块；release 签名走 `AURADSP_KEYSTORE*` 四环境变量（缺省回退 debug，不入库）；`release.py --platform android` 单档位；CI J9 构建 release 三形态并跑 `pack.py` 验签/结构校验。

**验收**：CI 产出 `arm64-v8a` / `armeabi-v7a` / `universal` APK 与 AAB；`pack.py` 校验 ABI、三个自家 `.so`、16KB 页对齐、KSU zip 结构与版本；签名损坏即失败，缺密钥只告警；`applicationId` 已在此前阶段一次性改为 `com.auradsp.app`（见 §11.2）。真机安装/播放验收按 2026-12-04 裁定暂不接入 CI。

---

### M-A6：HiFi USB DAC 直通（远期，本轮不排期）

预留点已在 `audio_out_factory` 与设置页留好。真正实现要 `UsbManager` + UAC1/UAC2 异步传输或 `AAudio` Exclusive，并需要引擎支持动态采样率重建。**只有前五个阶段稳定后再评估。**

---

## 五、执行顺序与依赖

```
Next-1（本轮，已完成）  品牌收口：label / icon / 顶栏左对齐
        │
Next-2  M-A2 底座（已完成）──┬──► Next-3  M-A3 Rootless 出声（首轮已完成） ──► Next-5  M-A4 双形态
   （存储/SAF/资源/前台）     │        （MediaProjection + AudioTrack）
                          └──► Next-4  M-A1 HAL 单核（已完成，B4 数据面闭环）
                                                    │
                                            Next-6  M-A5 发版工程化
                                                    │
                                                  M-A6 USB DAC
```

**实际节奏（2026-12-04 回填）**：M-A2 → M-A3 首轮 → M-A1（B4），当前进入 Next-5
（B5c attach 基础设施 + M-A4 产品化），之后 Next-6（M-A5 发版工程化）。

**与 Dir-P 目录重组的关系**：Batch 1 已经完成 `core/android/engine` 与 `engine/platform/android` 的收口，剩余目录搬迁（`vendor-src` 清理）并入 Next-4，不单独开一批，避免"为了搬目录而搬目录"。

---

## 六、门禁与验收矩阵（当前最大短板）

| 层级 | 现状 | Next 需要补 |
|---|---|---|
| 源码契约 | 仅 `smoke_android_source_table.py` | 增加：Android 端口文件存在性、minSdk/abiFilters 断言、平台隔离（禁桌面专有 API 进 Android 路径） |
| 构建 | 手工 `flutter build apk` | CI job：双 ABI 构建 + `.so` 64 符号 + 16KB 对齐断言 |
| 真机 | 人工点检 | 脚本化：`adb install` → 冷启 → 抓 logcat 无 FATAL → 截图 → 三个页面导航。可复用现有 adb 通道 |
| 音频质量 | 无 | Next-3 起需要：固定测试音频 → 抓输出 → 与桌面同参数比对（可复用 `test/smoke` 的 WAV 资产） |

---

## 七、风险登记

| 风险 | 影响 | 处置 |
|---|---|---|
| `MediaProjection` 冷启弹窗 | 用户体验硬伤，Rootless 固有 | UI 明示 + 提供"保持服务不断"的引导；Root 形态才是根治 |
| OEM 抓不到音频（Fast-Offload / 专有音效） | 部分设备无声 | 黑名单 + 明确提示；不做"看起来支持其实静默"的假象 |
| 资源解压体积（full 约 160-180 MB） | 存储压力 | 首启检查剩余空间、仅 Wi-Fi 提示、可只装精简资源 |
| HAL 改动 bootloop | 变砖 | 防砖守卫 + 一键卸载脚本 + 只在测试机操作 |
| 包名变更 | 升级路径断裂 | 只在 M-A5 一次性做，附迁移说明 |
| 依赖引入（权限/服务/音频包） | 可能污染桌面端构建 | 新依赖必须在 `PlatformProfile` 门控下使用，禁止无条件初始化 |

---

## 八、待你裁决的开放问题

1. **包名**：`com.auradsp.auradsp_app` 是否在 M-A5 改为 `com.auradsp.app`？（影响升级与 Root 白名单）
2. **顺序**：是否接受"M-A2 → M-A3 先出声，M-A1 延后/并行"这个重排？路线文档原表是按 M-A1 先行写的，我判断先出声的用户价值更高、且 M-A3 不依赖 M-A1。
3. **真机条件**：Next-4 需要一台可刷 Magisk/KSU 的测试机，是否有？
4. **上架计划**：是否要 Google Play（决定 AAB、512 图标、隐私政策、`MediaProjection` 前台服务类型申报的投入）。
5. **资源包策略**：首装是否内置 full 资源，还是首启按需下载？

---

## 九、本文档的维护规则

- 每个 Next 批次开工前，把对应小节补成"可勾选任务清单"，收尾时回填实际提交号与验收结果。
- 文案占位矩阵（第三节）是**硬约束**：功能落地而未改文案，视为该批次未完成。
- 阶段顺序若调整，必须同时更新第五节依赖图与路线文档的阶段表，避免两份文档打架。
---

## 十、M-A2 实施记录（2026-12-03）

### 10.1 六项清单的落地状态

| # | 清单项 | 状态 | 落点 |
|---|---|---|---|
| 1 | Android 存储端口（filesDir 派生 config/data/builtin） | ✅ 本批之前已完成 | `lib/platform/storage/app_storage_android.dart` |
| 2 | SAF 资源导入（选文件 → 私有目录 → 过 ResourceGate） | ✅ 本批 | `SafBridge.kt` + `lib/platform/dialogs/android_saf_dialog.dart` |
| 3 | 随包资源释放（版本戳短路） | ✅ 上一批 | `lib/core/io/resource_unpacker.dart` + `ResourceBridge.kt` |
| 4 | 前台服务骨架（空转保活） | ✅ 本批 | `AuraForegroundService.kt` + `lib/platform/service/foreground_service_android.dart` |
| 5 | 权限声明 | ✅ 声明齐 / ⏸ 申请时机后移 | `AndroidManifest.xml`（FOREGROUND_SERVICE、FOREGROUND_SERVICE_MEDIA_PLAYBACK、POST_NOTIFICATIONS） |
| 6 | 依赖引入（permission_handler / audio_session） | ⏸ 本批不引入 | 见 10.3 第 3 条 |

### 10.2 关键设计（与计划书的偏差都要能自证）

- **不用 `file_selector` 的 Android 通道**：它在 Android 上回的是 `content://` URI，而引擎与 `ResourceGate` 只认真实路径。`PlatformAdapters` 在 `os == 'android'` 时改装配 `AndroidSafDialog`，业务侧（`AuraPathPickerDialog` 等）零改动。
- **先拷进 `cacheDir/imports/` 而不是直接落 `filesDir`**：cache 由系统回收，导入失败或用户放弃不会在正式目录留垃圾；文件名加时间戳前缀防同名覆盖，非法字符替换为 `_`、去前导点，堵住 `../` 穿越。
- **64 MiB 上限两端同值**（`SafBridge.MAX_BYTES` 与 `AndroidSafDialog.maxImportBytes`），超限时原生先删半截文件再报错——半截文件比没有文件更糟（会被当成坏包）。
- **目录选择在 Android 明确不支持**：SAF 目录树拿不到可用真实路径（`DocumentFile` 不能当 `File` 用），Dart 侧直接回 `null`，不白调原生、不假装成功。
- **前台服务只做骨架**：`foregroundServiceType="mediaPlayback"`、`IMPORTANCE_LOW` 常驻通知、`START_NOT_STICKY`；触发时机是 App 离开前台（`paused` 起、`resumed` 停）。M-A3 接捕获后改为「确实在处理音频」才起，端口契约不变。

### 10.3 三处被现实验证推翻的初版写法

1. **POST_NOTIFICATIONS 不能在 `start` 里申请**：`start` 由 `paused` 触发，Activity 已不在前台，权限对话框弹不出来，系统直接按拒绝处理（真机实测 `AppSettings importance=NONE`，通知不可见）。改为只声明权限，申请时机挪到 M-A3 用户点「开始处理」那一步，与 MediaProjection 授权一次讲清。
2. **`values-zh` 不覆盖 `zh-Hant-TW`**：D2 一加系统语言是 `zh-Hant-TW`，Android 7+ 对带 script 的 locale 按 `b+zh+Hant` 精确匹配，只给 `values-zh` 会落到默认英文。补 `res/values-b+zh+Hant/strings.xml` 后通知变「閒置 · 音訊引擎待命」。
3. **本批不引入 `permission_handler` / `audio_session`**：`flutter doctor` 报 `maven.google.com` 超时，新增 Gradle 依赖有构建风险；骨架阶段也用不到（权限走系统 API、会话配置 M-A3 再说）。留到 M-A3 一次引入并复核。

### 10.4 验证证据（D2 一加 PLR110 / Android 16）

| 项 | 证据 |
|---|---|
| 清单落地 | `aapt2 dump permissions` 出三条权限；`aapt2 dump xmltree` 显示 service `foregroundServiceType=0x2`（mediaPlayback）、`exported=false` |
| 前台服务 | 退到桌面后 `dumpsys activity services`：`isForeground=true foregroundId=1001 types=0x00000002` |
| 通知 | 下拉通知栏实拍：标题 AuraDSP、正文「閒置 · 音訊引擎待命」（zh-Hant 资源命中） |
| SAF 端到端 | 设置→测试→打开音频→浏览 → 系统 DocumentsUI 拉起 → 选 `半世风霜.mp3` → `cache/imports/1796282112209_袁娅维TIA_RAY_-_半世风霜.mp3`（10,513,259 B，名字已净化）→ 路径回填对话框 → 点「加载音频」后引擎开始处理（顶栏徽标由「空闲」变「处理中」并出现进度条） |
| Dart 契约 | `test/android_runtime_bridge_test.dart` 12/12（成功/取消/异常/超限/空路径/目录不支持/服务 start-stop-status） |
| 静态门禁 | `test/smoke/smoke_android_runtime_base.py` 全 PASS（权限、服务注册、通道两端一致、64 MiB 两端同值、穿越防护、组合根装配、生命周期接线） |

### 10.5 M-A3 起跑前必须记住的三件事

1. `MediaProjection` 每次冷启都要用户确认，UI 必须讲清「这不是缺陷」；通知权限申请与它放在同一处。
2. 捕获固定 48 kHz / float32，引擎按现有 `rebuild for sample rate` 重配，不要自研重采样串在链前。
3. 黑名单（DRM / `ALLOW_CAPTURE_BY_NONE`）拿不到数据时必须给明确提示，不能表现为「无声」。

### 10.6 M-A3 首轮收口记录（2026-12-03）

- **实现状态**：Rootless 捕获链已接通 `MediaProjection → AudioRecord(48kHz/float32) → Native DSP handle → AudioTrack`；捕获服务以 `mediaPlayback` 前台服务运行，原生排除自身 UID，避免输出回授。
- **Dart 契约**：`AndroidAudioCapture` 通过 `com.auradsp/capture` 发起/停止/查询和接收原生状态；`AppModel.togglePower()` 在 Android 上以捕获态驱动旁路，授权拒绝、服务异常、投射撤销均回到旁路。
- **用户文案**：三语 `androidModeHint`、`androidPendingServiceHint`、`androidEngineReadyStatus` 已改为真实 Rootless 可用口径；Root 模块仍明确为后续系统级能力，不向用户谎报已完成。
- **自动验证**：`test/android_capture_test.dart` 12/12；`test/settings_android_mode_test.dart` 包含 Android 状态文案断言；`flutter analyze` 无问题。
- **真机证据**：D1 Redmi Note 11T Pro 已完成授权、捕获前台服务、AudioRecord、AudioTrack 泵运行和停止回旁路验证；当时无外部播放源，`in=0.0/out=0.0`，非零峰值与回授专项仍待播放真实音源复测。
- **本轮自动回归（2026-12-03）**：首次运行设置文案测试出现稳定断言失败，原因是测试夹具没有注入 `EngineInfo`，面板按设计显示“引擎加载中”；为夹具补入就绪状态后 `test/settings_android_mode_test.dart` 串行 3/3 通过，`flutter analyze` 无问题。文案本身无需修改。
- **D2 安装/冷启复核（2026-12-03）**：OnePlus ACE 6T（`3B65CC01SWN00000`）在线；arm64 debug APK 构建、`adb install -r` 和 `monkey` 冷启动成功，`pidof com.auradsp.app` 返回 PID `13678`，最近 2500 条 `AndroidRuntime:E` 无崩溃输出。未启动捕获，也未播放音源，因此不构成 M-A3 音频验收。
- **未完成的 M-A3 验收**：D1 本轮离线；D2 在线但当前没有已知外部音源正在播放。非零 `in/out` 峰值、锁屏连续性、干声与处理声是否并行导致回声，仍需有声源时真机专项确认。原始播放旁路未静音，不能把当前链路描述成系统级独占处理。
- **本轮提交**：待提交；AOCI 不在本批范围内。

---

## 十一、M-A1 完成记录（B4 执行）与全案偏差核对（2026-12-04）

### 11.1 M-A1（Next-4）落地状态：已完成

| 计划项 | 实际结果 |
|---|---|
| `registrar/src/` 接入 `engine/` C ABI、删 `libjamesdsp` 依赖 | ✅ 目录重组 `registrar/`→`hal/`，`vendor-src/`→`platform-src/`，`libjamesdsp` 已删；正式库单核链接 `engine/` |
| `vendorExtension` 21 级全参数 | ⏸ 未做——当前 AIDL 参数面为 bassBoost/EQ band0/presetReverb/volume 映射子集；全量 `vendorExtension` 编解码留待 B5c/M-A4 参数通道一并设计 |
| 输出库改名 `libauradsp_effect.so` | ✅ 唯一产物，version_script 仅 3 导出 |
| 三路径 xml 探测 | ⏸ 设备实测 `/odm/etc/audio_effects_config.xml` 为唯一生效路径，探测留待多机型适配时再做 |
| 移除 vendor-src 无用部分 | ✅ 已删 12 MB 旧内核 |

**B4 验收**（ACE6T，2026-12-04）：HAL 注册 10 nonProxyEffects；attach 生命周期全通过；
**数据面闭环**——`dataPlane: in=3840 outW=7680`、`engine 1s: in=0.252 out=0.252` 稳态、
STOP/close 干净；重启后（boot 期 ksud 自动 sepolicy + tmpfs/bind 重建）复验通过。
曾误判「设备不喂 track」，真因是 sepolicy 规则未生效（详见四模式计划 §9）。

### 11.2 与本文原计划的偏差（自证）

1. **顺序**：实际为 M-A2 → M-A3 首轮 → M-A1（B4），与 §八-Q2 的推荐一致（先出声，M-A1 并行/延后）。§五依赖图按此更新。
2. **包名**：`applicationId` 已于 2026-12 改为 `com.auradsp.app`（§八-Q1 已决），App 名 AuraDSP；本文旧提法 `com.auradsp.auradsp_app` 作废。
3. **依赖策略**：`permission_handler`/`audio_session` 截至目前仍未引入；捕获链用平台原生通道实现，未阻塞 M-A3 首轮。M-A4/M-A5 如需再评估。
4. **M-A4 定义收窄**：Root 控制增强与 B5c（root 经典）共用一条 attach 基础设施（su + app_process helper + 参数通道），B5c 先落机制、M-A4 落产品化（探测/降级/切换）。见四模式计划 §2.4–2.7。
5. **文案矩阵**：`androidModeHint`/`androidPendingServiceHint`/`androidEngineReadyStatus` 已按 M-A3 口径改真；`androidRootModulePending` 待 B5c/M-A4 落地后改；`androidUsbDacReserved` 仍占位（M-A6 未排期）。

### 11.3 剩余批次

- **Next-5 = M-A4 + B5c**：✅ 机制、产品化与真机验收落地（2026-12-04）——App 进程内 AudioEffect
  attach（hidden API 豁免 + 反射构造）、`com.auradsp/root_effect` 通道、RootEffectPort、
  电源开关 attach/detach 语义、模式切换自动释放/停捕获、模块探测改 lib 在位判据、
  设置页两层模式卡。真机验收已补：ACE6T 上 KSU 预授权 → attach
  （`createEffect → open: sr=48000 → open: OK, effect attached`）→ 断电 detach
  （`close: OK`）→ 切模式自动释放全链路通过；两级模式卡目检不拥挤。详见四模式计划 §10。
- **Next-6 = M-A5**：✅ 发版工程化（2026-12-04）——`installer/android/pack.py`
  + `installer/packkit/android/`（split/universal/AAB + 可选 KSU，验签、
  ABI/`.so`/16KB 页对齐、命名归集、SHA256 清单）；release 签名走
  `AURADSP_KEYSTORE*` 环境变量（缺省回退 debug，发布须带齐四项，脚本只告警）；
  `release.py --platform android` 单档位；CI J9 构建 release 三形态并跑
  `pack.py` 校验后上传 artifacts（`retention-days: 7`）；真机验收按 2026-12-04
  裁定暂不接入。`installer/android/README.md`、01/04 号规格已同步。
