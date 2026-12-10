# 全面代码审查报告（2026-12-05，HEAD `a883f077`）

> 审查范围：`68dfe53e..HEAD`（含工作区已提交的 `673ba8e9` / `244ae184`，以及随后落库的 `8088d9ca` / `39e9a857` / `a883f077`）。纯只读静态走查 + 本地可执行测试/门禁实跑，未改动源码。

---

## 1. 仓库状态与验证基线（`HEAD` = `a883f077`，分支 `feature/linux`）

### 1.1 工作区与提交状态
- 原工作区改动已按约定完成提交（`673ba8e9` MilkDrop 分类库/UI/资源包，`244ae184` AOCI 基线对齐）。
- 审查期间 `HEAD` 已推进至 `a883f077`（`8088d9ca` 完成 HAL P0 的 T1/T2/T3(1~4)/T4/T7(1)，`a883f077` 完成 T5 锁模型拆分；相关历史复核台账在 [五域审查复核与修复计划-2026-12-05.md](file:///d:/temp_desktop/Proj/JamesDSP/docs/20-执行/五域审查复核与修复计划-2026-12-05.md)）。
- 当前工作树仍有两项本地未提交变动：已修改的 [module.prop](file:///d:/temp_desktop/Proj/JamesDSP/core/android/ksu_module/module.prop)（版本号已改至 `v0.1.1` / `versionCode=2`）与未追踪备份 `core/android/ksu_module/module.prop.bak-t5`。

### 1.2 实跑测试与门禁结果（基于当前 `HEAD`）
- `flutter analyze lib/ test/`（`app/auradsp_app`）：**通过**（`No issues found!`）。
- **确定性 CI 红灯（Windows 本机复现与 CI J6/J6b 吻合）**：
  - [master_status_console_test.dart](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/test/master_status_console_test.dart#L129-L133)：`Expected: <1.5> Actual: <0.0>`（L131）。
  - [ui_helpers_test.dart](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/test/ui_helpers_test.dart#L357-L363)：`Expected: within <0.01> of <10.0> Actual: <18.0>`（L359，「翻上/翻下间距不对称」）。
  - 注：直接全量并发运行 `flutter test` 会因官方已知的全局资源/isolate 并发串扰触发 `Connection closed` / `did not complete`（见 [run_dart_tests.py](file:///d:/temp_desktop/Proj/JamesDSP/tools/bin/run_dart_tests.py#L4-L10)）；串行复跑 `comp_and_ddc_chain_test.dart`、`milkdrop_builtins_test.dart`、`milkdrop_library_test.dart`、`milkdrop_library_dialog_test.dart`、`nebula_style_regression_test.dart`、`shell_layout_test.dart` 共 **58/58 通过**；`python tools/bin/run_dart_tests.py --android` **6/6 文件全通过**。
- **通过的 Python / Node 门禁与单测**：
  - `python test/runner.py --android`：**PASS 8 | SKIP 0 | FAIL 0**（含 P0 新增的 `smoke_android_hal_contract.py` 57 项、`smoke_android_hal_engine_host.py`、`smoke_android_hal_lock_model.py`；Windows 本机未跑 `ThreadSanitizer`）。
  - `python tools/bin/abi_consistency.py`：**PASS**（64 引擎符号 + 107 桥导出 + 1600B viz 布局对齐）。
  - `python test/smoke/smoke_liveprog_iir_guard.py`、`smoke_ci_workflow.py`、`smoke_runner_registry.py`、`smoke_android_installer_contract.py`、`smoke_android_resource_pack.py`、`python installer/tests/test_android_pack_unit.py`：**全通过**。
  - `node --test promo-site/tests/product-content.test.mjs`：**17/17 通过**。

---

## 2. 本轮新发现的关键缺陷（`68dfe53e..HEAD`，未纳入现有 T1–T19 台账）

> 以下按风险严重度（Critical / High / Medium / Low）排列；所有路径与行号均已在当前源码核实。

### Critical

1. **System Global（`system_fx`）电源状态与顶栏状态分裂：开启后不清除 `bypass`，宽屏顶栏恒显错态并调错开关**
   - **位置**：[state_audio_android.dart](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/core/state/state_audio_android.dart#L382-L416)、[shell.dart](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/features/shell.dart#L1235-L1255)、[widgets.dart](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/ui/widgets.dart#L380-L391)、[state.dart](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/core/state.dart#L218-L243)
   - **根因**：
     - `_toggleSystemFx()` 关闭时调用 `_setBypass(true)`（L388），但 `r.ok` 挂载成功（L402-L406）未像 Root/Capture 路径那样调用 `_setBypass(false)`。
     - `e65916e8` 只修了窄屏 `StateBadge`（[shell.dart#L1241-L1242](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/features/shell.dart#L1241-L1242)、[widgets.dart#L515-L522](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/ui/widgets.dart#L515-L522)），漏改同处的宽屏 `MasterStatusConsole`（[shell.dart#L1247-L1254](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/features/shell.dart#L1247-L1254)）：传入了未融合 `systemFxAttached` 的 `model.bypass` 与 `model.liveSpectrum`，点击回调仍绑定 `model.toggleBypass()`（在 Android 上不控制 `systemFx`/`rootEffect`/`capture`）。
     - 且 `MasterStatusConsole.build`（[widgets.dart#L385-L390](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/ui/widgets.dart#L385-L390)）把 `0 => ('DSP STANDBY', ...)` 放在 `_ when live` 之前，Android 平板/横屏（`>=600px`）上本地引擎 `engineState == 0`，导致顶栏始终显示 `DSP STANDBY` 或 `DSP BYPASS`。
   - **建议修复**：`_toggleSystemFx()` 成功分支补 `_setBypass(false)`；`MasterStatusConsole` 将 `_ when live` 提前到 `0` 之前并消费统一的 `engineDisplay` / `togglePower()`。

2. **`AuraForegroundService.kt`：早期校验失败未调 `startForeground()` / `stopSelf()` 触发系统崩溃，失败后通知锁死「处理中」，Android 14+ 回退可能崩溃**
   - **位置**：[AuraForegroundService.kt](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/AuraForegroundService.kt#L149-L205) 与 [L285-L342](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/AuraForegroundService.kt#L285-L342) 与 [L706-L716](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/AuraForegroundService.kt#L706-L716)
   - **根因**：
     - `startCapture()` 通过 `startForegroundService()` 启动服务。若首次启动在 `bad_args`（L313-316）、`unsupported_api`（L317-320）、`mic_denied`（L323-328）提前返回，**既未先调 `promoteForeground()` 也未调 `stopSelf()`**，Android 8+/12+ 会抛 `ForegroundServiceDidNotStartInTimeException` 崩溃。
     - `promoteForeground(true)`（L331）之后的失败路径（L336、340、365、377、393、401）进入 `fail(..., keepForeground = false)`，但 `running` 直到 L203（`startCaptureInternal` 返回后）才置 `true`，导致 `if (running)`（L714）恒假——服务继续以 `mediaProjection` +「处理中」通知常驻前台。
     - `promoteForeground()` 的 `catch` 兜底（L288-291）调用两参 `startForeground(id, notification)`，Android 14+ 会继承 Manifest 全部类型（含 `mediaProjection`），在未拿授权时仍会抛 `SecurityException` 被静默吞掉。
   - **建议修复**：`onStartCommand` 处理 `startForegroundService` 意图时立即 `promoteForeground(false)` 兜底；在 `startCaptureInternal` 前置位 `running = true`；两参回退在 API 29+ 显式传 `FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK`；预启动失败分支调 `stopSelf()`。

3. **`projectm_bridge.cpp`：`post_restoration` 与 `auradsp_projectm_destroy` 在渲染队列存在 Use-After-Free**
   - **位置**：[projectm_bridge.cpp](file:///d:/temp_desktop/JamesDSP/core/desktop/visualizer/projectm_bridge/projectm_bridge.cpp#L580-L586)、[L781-L804](file:///d:/temp_desktop/JamesDSP/core/desktop/visualizer/projectm_bridge/projectm_bridge.cpp#L781-L804)、[L914-L922](file:///d:/temp_desktop/JamesDSP/core/desktop/visualizer/projectm_bridge/projectm_bridge.cpp#L914-L922)、[L973-L975](file:///d:/temp_desktop/JamesDSP/core/desktop/visualizer/projectm_bridge/projectm_bridge.cpp#L973-L975)
   - **根因**：`RenderThread::loop()` 一次 `tasks.swap(queue_)` 后顺序执行（L582-585）。若队列同一批里 `T1`（预设加载失败）在销毁任务 `T2`（`destroy` 的 `run_sync`）之前执行，`T1` 调用 `post_restoration(ctx, ...)` 向 `queue_` 追加持有裸指针 `ctx` 的任务 `T3`（此时 `gl_ready` 仍为 `true`）；随后 `T2` 执行完，调用方 `delete ctx;`（L802）；下一轮循环执行 `T3` 即解引用已释放 `ctx`。
   - **建议修复**：任务闭包与 `contexts_` 改用 `std::shared_ptr<auradsp_projectm_context>`，或在 `destroy()` 入队前原子置位 `destroying` 拒绝 `post_restoration`/新请求并清空关联恢复任务。

---

### High

#### A. CI 确定性失败项
4. **`master_status_console_test.dart`：Limiter 前瞻口径更新遗漏 + `estimated` 字段矛盾**
   - **位置**：[master_status_console_test.dart](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/test/master_status_console_test.dart#L129-L133)、[state.dart](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/core/state.dart#L1987-L1998)
   - **根因**：`e6de5265` 把 `limiter` 估算延迟改为 `final ms = limiterLookahead ? 1.5 : 0.0;`，而 `limiterLookahead` 默认为 `false`（L1991）。测试仅置 `model.limiterOn = true;` 即断言 `1.5`（L131），实得 `0.0`（且 L133 期望 `LatencyMode.estimated` 也会失败）。另外 [state.dart#L1995](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/core/state.dart#L1995) 在 `LatencyMode.zero` 时仍返回 `estimated: true`，与 L2004（`estimated: false`）口径自相矛盾。
   - **修复**：L1995 改 `estimated: limiterLookahead`；单测分别覆盖 `limiterLookahead=false`（`0.0 / zero / estimated=false`）与 `true`（`1.5 / estimated / estimated=true`）。

5. **`ui_helpers_test.dart`：`InfoBadge` 非触屏 `_badgeTop`/`_badgeBottom` 计算错位 8px，导致翻上/翻下间距不对称**
   - **位置**：[ui_helpers.dart](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/core/ui_helpers.dart#L371-L379)、[L491-L493](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/core/ui_helpers.dart#L491-L493)、[L558-L565](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/core/ui_helpers.dart#L558-L565)、[ui_helpers_test.dart](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/test/ui_helpers_test.dart#L345-L363)
   - **根因**：`InfoBadge.build` 在桌面指针下将命中盒设为 `23.0`（`15 + 4*2`），并用 `Alignment.center` 把 `15×15` 圆点居中在 `dy = +4..+19`。但 `_show()` 在 `!touch` 时置 `_badgeTop = _origin.dy + 0`、` _badgeBottom = _badgeTop + 15.0`（丢掉上下各 4px 内缩）。导致向上弹出 `badge.top - bubble.bottom = 11 + 7 = 18.0`，向下弹出 `bubble.top - badge.bottom = (15 + 11 + 7) - 23 = 10.0`（既不对称又小于 L361 的 `14.0` 下限）。
   - **修复**：[ui_helpers.dart#L377-L379](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/core/ui_helpers.dart#L377-L379) 统一按 `(box.size.height - widget.size) / 2` 计算 `_badgeTop`（双向均得对称 `14.0`）。

#### B. Android Kotlin / Native 桥接与服务层
6. **`AuraForegroundService.kt`：投影回调串代、无锁释放设备、忽略 `AudioTrack.write` 错误及 `stopCapture` 状态破坏**
   - **位置**：[AuraForegroundService.kt#L152-L157](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/AuraForegroundService.kt#L152-L157)、[L185-L205](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/AuraForegroundService.kt#L185-L205)、[L345-L351](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/AuraForegroundService.kt#L345-L351)、[L435-L441](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/AuraForegroundService.kt#L435-L441)、[L500-L511](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/AuraForegroundService.kt#L500-L511)、[L644-L651](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/AuraForegroundService.kt#L644-L651)
   - **问题**：
     1. `MediaProjection.Callback.onStop`（L345-351）只检查全局 `internalStop` 而非当前 `mp` / `myGen`：重开捕获时旧 `mpOld.stop()` 异步投递的 `onStop` 在 `internalStop = false` 后到达主线程，会误杀新一轮捕获并报 `projection_stopped`。
     2. `stopCaptureInternal` 仅 `join(400)`（L647）后就无锁执行 `releaseDevices()`（L651），与仍在 `write(WRITE_BLOCKING)` / `nativeProcess` 中的捕获线程（L500、L510）并发释放 `AudioRecord`/`AudioTrack`。
     3. `out.write(...)` 返回 `< 0`（如 `ERROR_DEAD_OBJECT`）未检查（L500），输出设备失效时会 100% 空转。
     4. `exclusive_lost` 分支（L438-439）连发两次失败状态；`ACTION_STOP` 在 `capturing` 时降级 `promoteForeground(false)`（L190）却仍保留 `MediaProjection` 捕获（而 `!capturing && engaged` 时甚至 `stopSelf()`）；`stopCapture()`（L156）未判 `!running` 即调用 `startService`，App 在后台时抛 `IllegalStateException`，在前台时则拉起未进前台的僵尸服务（L203 置 `running = true`）。
     5. **句柄/资源泄漏**：`startCaptureInternal` L343 赋值 `projection` 后，L365/377/393/401 失败未清理 `projection`；L385 建好 `record` 后若 `buildTrack`（L386）抛异常或 L399 `ExclusiveAudio.mute` 返回 `false`，局部变量 `record`/`out` 均未释放（因 L408 才挂到成员字段）。

7. **`ExclusiveAudio.kt`：DND 竞态、未判 `targetVolume <= 0`、音量键单向棘轮上升、回滚漏恢复**
   - **位置**：[ExclusiveAudio.kt](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/ExclusiveAudio.kt#L116-L171)、[L227-L271](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/ExclusiveAudio.kt#L227-L271)、[AuraForegroundService.kt#L372-L379](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/AuraForegroundService.kt#L372-L379)
   - **问题**：
     1. 授权弹窗期间若开启勿扰（DND），服务只复核 `canExclusive()`（因闹钟流可用仍返回 `true`），随后仍以旧 `"notification"` 创建 `AudioTrack` 并进入 `mute("notification")`（未检 `dndBlocksNotification`），约 1 秒后被 `maintain()` 以 `exclusive_lost` 掐断。
     2. `maintain()`（L240-242）只判 `isStreamMute(target)` 而未判 `getStreamVolume(target) <= 0`（通知/闹钟音量被手动滑到 0 时，媒体仍被按在 0，双流皆静音）。
     3. 通知流路径下，`STREAM_MUSIC` 每次都被压回 0，按音量 **−** 时 `media == 0` 被完全忽略（音量无法调低），按音量 **+** 则 `getStreamVolume(NOTIFICATION) + media` 不断单向累加直至顶格，且有最多 1s 的双音频窗。
     4. `mute()` 修改通知音量后（L129-131）若后续 `setStreamVolume(STREAM_MUSIC, 0, 0)`（L152）抛异常，`catch`（L167-170）未恢复 `origNotif`；`apply()` 为异步写盘且方法间缺同步锁。

8. **`MainActivity.kt`：连续请求通知与录音权限必触发 `mic_denied`；`SystemFxBridge` 回调在后台线程调 `Result.success`**
   - **位置**：[MainActivity.kt#L219-L231](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/MainActivity.kt#L219-L231)、[L495-L505](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/MainActivity.kt#L495-L505)、[L526-L554](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/MainActivity.kt#L526-L554)、[SystemFxBridge.kt#L40-L49](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/SystemFxBridge.kt#L40-L49)
   - **根因**：
     1. `startCaptureWithConsent` 同步连续发起 `REQ_NOTIFICATION` 和 `REQ_RECORD_AUDIO` 两次 `requestPermissions`，Android 框架拒绝并发权限请求并给后者回空 `grantResults`，L528-535 直接报 `mic_denied`（Android 13+ 首装首次捕获必中）。应合并为单次数组申请或串联回调。
     2. `SystemFxBridge.run` 在 `"auradsp-systemfx"` 线程直接执行 `done(result)`，而 `MainActivity` 未切回 `runOnUiThread` 即调 `result.success(it)`，违反 `@UiThread` 契约。

9. **`RootEffectBridge.kt` + `ShizukuBridge.kt` + `MainActivity.ioExecutor`：隐藏 API 豁免局限、`su` 阻塞队头与单线程共享池死锁**
   - **位置**：[RootEffectBridge.kt#L39-L43](file:///d:/temp_desktop/JamesDSP/app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/RootEffectBridge.kt#L39-L43)、[L73-L91](file:///d:/temp_desktop/JamesDSP/app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/RootEffectBridge.kt#L73-L91)、[ShizukuBridge.kt#L47-L64](file:///d:/temp_desktop/JamesDSP/app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/ShizukuBridge.kt#L47-L64)、[MainActivity.kt#L18](file:///d:/temp_desktop/JamesDSP/app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/MainActivity.kt#L18)
   - **问题**：
     1. `RootEffectBridge.createEffect()` 直接反射 `VMRuntime.getDeclaredMethod("setHiddenApiExemptions", ...)` 在 Android 10–15 高 targetSdk 下自身即受 hidden-API 拦截（需元反射或 `HiddenApiBypass`）。
     2. `ShizukuBridge.rootAvailable()` 先阻塞读尽 `p.inputStream.readText()` 再 `waitFor(2s)` 且超时不 `destroy()`，若 `su` 挂起将永久卡死 `MainActivity.ioExecutor`。该线程池仅 **单线程**，却与解包、Shizuku/MediaSession 1Hz 轮询及 Root 经典 25Hz `viz.frame`（L350）共用，任何一条阻塞会连带拖死其余全部通道。
     3. `effectLibPresent()` / `moduleInstalled()` 硬编码 `/vendor/lib64/soundfx/`，若启用 32 位 `armeabi-v7a` 会误判缺模块（见下节“决策项”）。

#### C. 原生 `projectm_bridge`
10. **`projectm_bridge.cpp`：销毁期 GL 上下文缺失 / 误删它人对象、无条件 `eglTerminate`、ABI 并发 UAF 与 500Hz 空转耗电**
    - **位置**：[projectm_bridge.cpp#L211-L274](file:///d:/temp_desktop/JamesDSP/core/desktop/visualizer/projectm_bridge/projectm_bridge.cpp#L211-L274)、[L579-L609](file:///d:/temp_desktop/JamesDSP/core/desktop/visualizer/projectm_bridge/projectm_bridge.cpp#L579-L609)、[L753-L804](file:///d:/temp_desktop/JamesDSP/core/desktop/visualizer/projectm_bridge/projectm_bridge.cpp#L753-L804)
    - **问题**：
      1. **销毁无 `PlatformGlContextScope`**：`auradsp_projectm_destroy`（L782-797）和 `create` 失败清理（L754-764）未绑定 `ctx->gl`，而 `EglContextScope` 每次任务结束都会解绑（L287），导致 GL 对象未释放；若存在第二个实例 `B`（`init()` 留有 `eglMakeCurrent`），销毁 `A` 甚至会把 `A` 的纹理/FBO 编号从 **`B` 的上下文**里删掉。
      2. **误 `eglTerminate(EGL_DEFAULT_DISPLAY)`**：`eglGetDisplay` 成功而 `eglInitialize` 失败时（L212-217），`destroy()` 对共享 `EGL_DEFAULT_DISPLAY` 调 `eglTerminate`（L268），可能破坏 Flutter Skia/GLES 渲染。需加 `initialized` 标志位保护。
      3. **500Hz 常驻空转**：`RenderThread::loop()` 恒定 `cv_.wait_for(lock, 2ms, ...)`（L580），即使 `contexts_` 为空或全部 `active == false` 也永久 500Hz 唤醒，明显消耗 Android 电量。
      4. **导出 API 非线程安全**：头注释承诺线程安全，但 `render_pixels`/`feed_pcm`/`load_preset` 均裸解引用 `ctx`，与 `auradsp_projectm_destroy` 并发会 UAF。此外 `projectm_destroy` 抛异常返回 `-3` 时虽重注册 `ctx`（L799），但未置 `gl_ready = false`，渲染线程会继续操作半销毁句柄。

#### D. Dart 状态、模式切换、Isolate 与持久化
11. **`main.dart`：`AndroidTestSource` 已构造但漏注入 `AppModel`**
    - **位置**：[main.dart#L145-L155](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/main.dart#L145-L155)、[adapters.dart#L180-L181](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/platform/adapters.dart#L180-L181)
    - **根因**：`AppModel(...)` 构造未传 `testSource: adapters.testSource`，退回 `NullTestSource`（`supported == false`），导致 [TestSourcePlayer.kt](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/TestSourcePlayer.kt) 在生产构建中被旁路。

12. **Android 开关/模式切换异步竞态与 `dispose()` 泄漏**
    - **位置**：[state_audio_android.dart#L148-L162](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/core/state/state_audio_android.dart#L148-L162)、[L192-L199](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/core/state/state_audio_android.dart#L192-L199)、[L292-L301](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/core/state/state_audio_android.dart#L292-L301)、[L382-L416](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/core/state/state_audio_android.dart#L382-L416)、[state_audio_modes.dart#L37-L45](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/core/state/state_audio_modes.dart#L37-L45)、[state.dart#L2061-L2115](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/core/state.dart#L2061-L2115)
    - **问题**：
      - `_toggleSystemFx` / `_toggleRootEffect` 在 `await` 之后无条件写 attached 标志并启动 `Timer.periodic`，未校验 `_disposed` 与当前 `audioMode`。
      - `setAudioMode` `unawaited(_detach*Quiet())` 与紧接着的再切回+开启竞态，先前的 `detach` 完成回调会关掉新会话的状态位和 `bypass`。
      - `_onCaptureStatus` 把 `_setBypass(true)` 错放在 `if (s.error != null)` 内（L295-298），正常从通知栏停捕获时 `bypass` 未回置 `true`。
      - `AppModel.dispose()` 未释放活跃的 `systemFx`/`rootEffect`/`audioCapture` 端口。
      - 另注：在 `rootless_shizuku` 模式下若 Shizuku 未就绪或 `androidCaptureUids` 为空（[state_audio_android.dart#L75-L83](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/core/state/state_audio_android.dart#L75-L83)），仍走 `output = 'music', mute = false` 的混音捕获（若追求严格禁止双重音频需明确策略）。

13. **`system_fx` 白名单在链页/LiveProg/预设处可被绕过，且签名漏掉 `bassCutoff` 与 `freqs`**
    - **位置**：[state_audio_android.dart#L337-L379](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/core/state/state_audio_android.dart#L337-L379)、[L449-L458](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/core/state/state_audio_android.dart#L449-L458)、[chain_order_card.dart#L341-L344](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/features/chain/chain_order_card.dart#L341-L344)、[liveprog_page.dart#L604-L635](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/features/liveprog_page.dart#L604-L635)、[presets.dart#L529-L610](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/core/presets.dart#L529-L610)
    - **根因**：`_systemFxSignatureOf()` 漏了 `bassCutoff` 与 `freqs`，调整低音截止频或 EQ 采样率重排时不会同步到 `DynamicsProcessing`。`chain_order_card.dart` 与 `liveprog_page.dart`（且 `_systemFxBlockedStages` 漏列 `liveprog`/`liveprogmc`）、`PresetLibrary.apply` 均未拦住 `system_fx` 下禁用效果器的重新开启；此外 `convolver_card` / `ddc_card` / `reverb_card` 的 `collapsed` 直接读底层 bool 而未并入 `!blocked`，被置灰但原值仍为 `true` 时会呈「开关灰关、卡片展开」状态。

14. **桌面 `PipelineChain.capture` 在 `setSampleRate()` / `ENG-2` 中被误当 VAIO 桥跳过；Android 改采样率误杀正在运行的捕获**
    - **位置**：[state_session.dart#L641-L656](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/core/state/state_session.dart#L641-L656)、[state_audio_modes.dart#L216-L221](file:///d:/temp_desktop/JamesDSP/app/auradsp_app/lib/core/state/state_audio_modes.dart#L216-L221)、[state_audio_pipeline.dart#L316-L325](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/core/state/state_audio_pipeline.dart#L316-L325)、[audio_isolate.dart](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/engine/audio_isolate.dart#L2770)
    - **根因**：Windows 管线组合为「WASAPI 输入 + WASAPI/VAIO 输出」时 `audioMode == 'vaio'` 但 `expectedVizBackend == 'local'`（进程内 isolate），两处判断仅查 `audioMode == 'vaio'` 导致采样率改动永不重启引擎。而 Android 引擎硬锁 `48000`，`setSampleRate` 却仍调 `_restartIsolate()`（[state_core.dart#L910](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/core/state/state_core.dart#L910)），直接中断正在跑的 MediaProjection 捕获。

15. **Isolate 重启/重试缺乏 `_disposed` 保护（僵尸 isolate 与 `ReceivePort` 泄漏）**
    - **位置**：[state_core.dart#L851-L989](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/core/state/state_core.dart#L851-L989)
    - **根因**：`_restartIsolateAsync` 在 `await audioCapture.stop()` 与 `_stopAudioIsolate()` 之后未检查 `_disposed`；`_spawn` 在 `Isolate.spawn().then` 未检查 `_disposed || port != _fromIso`；`_scheduleFatalRetry` 2 秒延迟后未检查 `_disposed`；`AppModel.dispose()`（[state.dart#L2061](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/core/state.dart#L2061)）未递增 `_restartToken`。

#### E. Flutter UI / MilkDrop / Android 控件细节
16. **Windows 下 `MilkdropLibrary.scanFolder` 混用 `/` 路径分隔符，导致预设选不中、下拉重复合成与 HUD 高亮丢失**
    - **位置**：[milkdrop_library.dart#L174-L200](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/features/visualizer/plugins/milkdrop_library.dart#L174-L200)、[visualizer_drawer.dart#L76-L85](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/features/visualizer/views/visualizer_drawer.dart#L76-L85)、[visualizer_hud.dart#L134-L138](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/features/visualizer/views/visualizer_hud.dart#L134-L138)
    - **根因**：`scanFolder` 用 `'$root/${item.name}'` 硬拼 `/`，在 Windows 下生成如 `C:\...\milkdrop/01_cosmic/cosmic_warp.milk`，与 `MilkdropPresetScanner.scanDirectory` 生成的反斜杠 `filePath` 逐串不等。

17. **`MilkdropLibraryDialog` 选中预设以未解析默认参数（`waveMode: 0`）覆盖元数据缓存，且增删目录不刷新主列表**
    - **位置**：[visualizer_drawer.dart#L590-L619](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/features/visualizer/views/visualizer_drawer.dart#L590-L619)、[L680-L686](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/features/visualizer/views/visualizer_drawer.dart#L680-L686)、[visualizer_page.dart#L205-L235](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/features/visualizer_page.dart#L205-L235)、[L601-L611](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/features/visualizer_page.dart#L601-L611)
    - **根因**：`_loadMilkdropLibrary()` 在 `Isolate.run` 内扫描，`MilkdropPreset.remember` 缓存仅存在于子 isolate；主线程从目录弹窗选入时又用 `MilkdropPreset(name: ..., filePath: ...)`（全默认参数）调用 `remember(preset)`，在 Fallback 画笔渲染时丢失预设 `wave_mode`/`decay`/`zoom`。同时 `onUserDirsChanged: PathMemory.setMilkdropDirs` 未触发重新扫描，`MilkdropLibraryDialog` 也漏含 `ConfigManager.path('milkdrop')`。

18. **`_ArbmagCardState.didUpdateWidget` 在同一可变 `AppModel` 实例上对比新旧属性（恒假）**
    - **位置**：[arbmag_card.dart#L14-L32](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/features/effects/arbmag_card.dart#L14-L32)、[L196-L216](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/features/effects/arbmag_card.dart#L196-L216)
    - **根因**：`oldWidget.model.arbmagString != widget.model.arbmagString` 指向同一对象，恒为 `false`。`_codeSynced` 置 `true` 后切换预设或复位参数均无法刷新源码编辑框；此前首次重建则会把用户已输入内容覆写掉。此外下拉项 `'custom'` 可点击但无动作。

19. **`LabeledChoiceRow` 低估 `InfoBadge` 触屏宽度（按 20px 而非 48px）且忽略系统字号缩放，窄屏/触屏易 `RenderFlex` 溢出**
    - **位置**：[cards_common.dart#L206-L274](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/features/effects/cards_common.dart#L206-L274)、[ui_helpers.dart#L491-L493](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/core/ui_helpers.dart#L491-L493)
    - **根因**：`InfoBadge` 在 `usesTouchInput == true` 时占位 `AuraTouchTargets.iconButton`（`48.0`），指针态也为 `23.0`；`LabeledChoiceRow` 仍按 `20` 算且未向 `TextPainter` 传 `textScaler`，在边界宽度误走单行 `Row` 分支触发溢出。建议按实际 `hit` 与 `textScaler` 测量，并为 `labelUnit` 加 `Flexible`。

---

### Medium

- **Android 设置页 `_AndroidIoPanel` 漏 `systemFx` 分支**（[sections.dart#L388-L407](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/features/settings/panels/sections.dart#L388-L407)）：`system_fx` 时状态行回退显示 `"Rootless"`，且底部无条件显示捕获服务提示。另见 `_AndroidModeCardState`（[settings_audio_tab.dart#L351-L361](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/features/settings/settings_audio_tab.dart#L351-L361)、[L451](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/features/settings/settings_audio_tab.dart#L451)）未在 `didUpdateWidget` 同步跨分组的外部模式切换，且 `tileW` 缺 `math.max(0.0, ...)`。
- **Android `auradsp-resource-core.zip` 体积冗余与 MilkDrop 双重打包**（[auradsp-resource-core.zip](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/android/app/src/main/assets/resources/auradsp-resource-core.zip) / [pubspec.yaml](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/pubspec.yaml)）：实查 zip 总计 225 条 / 未压 33.43 MB / 压缩 12.05 MB，其中 `plugins/` 占 **29.75 MB**（压缩 **9.74 MB**），包含 Android 已禁用的桌面二进制 `lsp-plugins-clap-linux.clap`（14.65 MB）与 `lsp-plugins-clap-win.clap`（15.02 MB）；同时 87 个 `.milk` 在全平台既随 Flutter assets 解包一次、又打进资源包解包一次。
- **压缩器 GR 表接自 `tube` 输出（`stageLevels[0]`）且阈值以下强制抹零**（[comp_card.dart#L402-L419](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/features/effects/comp_card.dart#L402-L419)、[L731-L755](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/features/effects/comp_card.dart#L731-L755)）：链排序变动后 `stageLevels[0]` 非压缩器真实输入，且多频段场景下宽带低于阈值时真实 GR 会被清零；同时范围钳制用 `24.0` dB 而刻度按 `18.0` dB 绘制。
- **HUD MilkDrop 菜单细节与级联折叠**（[visualizer_hud.dart#L115-L138](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/features/visualizer/views/visualizer_hud.dart#L115-L138)、[L293-L296](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/features/visualizer/views/visualizer_hud.dart#L293-L296)、[milkdrop_cascade_menu.dart#L63-L69](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/features/visualizer/views/milkdrop_cascade_menu.dart#L63-L69)）：`defaults.json` 存 `""` 时 HUD（L137 只判 `== null`）不高亮首项；分类标题在居中 `Column` 中居中而非左对齐；`MilkdropCascadeMenu.didUpdateWidget` 在父级任意重建时无条件清空已选子目录。
- **Android 其他 Kotlin/持久化细节**：
  - `MainActivity.onDestroy` 未注销 Shizuku listener、未清 `pendingShizuku` / `SafBridge.pending`；`SafBridge.sanitize()`（[SafBridge.kt#L138-L144](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/SafBridge.kt#L138-L144)）直接 `.take(96)` 会截断长文件名后缀；导入文件留在 `cacheDir/imports` 未转存 `filesDir`。
  - `TestSourcePlayer`（[TestSourcePlayer.kt#L162-L199](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/TestSourcePlayer.kt#L162-L199)）的 `status()`/`pause()` 等主线程调用与后台 `startFile`（同步 `prepare()`）共用 `@Synchronized` 锁存在 ANR 风险；`stopLocked()` 用 `pause();flush()` 而非 `stop()` 且不 `join` 波形线程。
  - `SessionDump.parse()`（[SessionDump.kt#L47-L48](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/SessionDump.kt#L47-L48)）优先 `sessionRegex` 非空即丢弃全部 API 33+ 条目，且非贪婪跨行正则无块边界。
  - `ResourceBridge.unpack()`（[ResourceBridge.kt#L109-L114](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/ResourceBridge.kt#L109-L114)）先删旧目录再重命名；`ResourceUnpacker.ensureUnpacked()`（[resource_unpacker.dart#L166-L171](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/core/io/resource_unpacker.dart#L166-L171)）未校验 `builtin_dirs.json` 存在性。
  - `audio_isolate` `IdleVizGate` 在窗口最小化暂停期（`vizSuspended`）仍累计空闲，恢复窗口瞬间可能闪出一帧零帧（[audio_isolate.dart#L2906-L2916](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/engine/audio_isolate.dart#L2906-L2916)、[L3165-L3171](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/engine/audio_isolate.dart#L3165-L3171)）。
  - `VizWire.decode` 标量电平 `l`/`r`/`inputIn*`/`inputOut*` 未过滤 `NaN`/`Infinity`（[viz_hub.dart#L111-L126](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/engine/viz/viz_hub.dart#L111-L126)、[L188-L189](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/engine/viz/viz_hub.dart#L188-L189)）。
  - `alsa_ffi.dart` 读非 UTF-8 ALSA 设备 hint 抛 `FormatException` 时 `deviceNameFreeHint` 在内层 `finally` 之外会导致原生内存泄漏，且 `hwParamsGet*` 未判返回值（[alsa_ffi.dart#L270-L272](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/engine/audio_out/alsa_ffi.dart#L270-L272)、[L344-L374](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/engine/audio_out/alsa_ffi.dart#L344-L374)）。
  - `signing.find_android_sdk()`（[signing.py#L79-L91](file:///d:/temp_desktop/Proj/JamesDSP/installer/packkit/android/signing.py#L79-L91)）未反转义 Windows `local.properties`（`C\:\\...`）；`artifacts.check_ksu_zip()`（[artifacts.py#L212-L215](file:///d:/temp_desktop/Proj/JamesDSP/installer/packkit/android/artifacts.py#L212-L215)）在 `module.prop` 缺失 `version`/`versionCode` 时静默放行。
  - `promo-site`（[site.js#L504-L506](file:///d:/temp_desktop/Proj/JamesDSP/promo-site/assets/js/site.js#L504-L506)、[L940-L1035](file:///d:/temp_desktop/Proj/JamesDSP/promo-site/assets/js/site.js#L940-L1035)）：`DOCUMENTS.quickstart` 仍写 *"Rootless 开发中"*，与首页已发布的说明矛盾；日文翻译缺 24 个近期新增键且 `en`/`ja` 表均存在重复键覆写。

### Low
- **HAL 锁模型微瑕与 T5 状态注记**：在 [AidlEffectBase.cpp#L290-L297](file:///d:/temp_desktop/Proj/JamesDSP/core/android/hal/src/AidlEffectBase.cpp#L290-L297) 中，`command(STOP)` 更新 `mStop = true` 时未持有 `mThreadMutex`（尽管 `mStop` 为 `std::atomic<bool>`，与 `threadLoop` 的 `mCv.wait(l, ...)` 存在「predicate 修改与 notify 未同锁」的经典形态；此处 `STOP` 仅作暂停尚可接受，但统一加锁更规整）；[AuradspEngine.cpp#L188-L194](file:///d:/temp_desktop/Proj/JamesDSP/core/android/hal/effect/AuradspEngine.cpp#L188-L194) `closeLocked()` 未清空 `mPinned`/`mChannels`/`mRate`/`mBlock`。
- **`projectm_bridge.cpp`**：[L722](file:///d:/temp_desktop/Proj/JamesDSP/core/desktop/visualizer/projectm_bridge/projectm_bridge.cpp#L722) `fps` 仅判 `<= 0`（未防 `NaN`/`+Inf`）；[L643](file:///d:/temp_desktop/Proj/JamesDSP/core/desktop/visualizer/projectm_bridge/projectm_bridge.cpp#L643) `while (glGetError() != GL_NO_ERROR)` 无上限保护。
- **UI/工具小项**：[settings_about_tab.dart#L209-L220](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/features/settings/settings_about_tab.dart#L209-L220) 参考项目外链按钮命中区仅约 `22×22`（低于 R7 的 48px 触控标准）；[milkdrop_preset.dart#L102-L114](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/features/visualizer/plugins/milkdrop_preset.dart#L102-L114) `presetStem` 在非 Windows 上不拆 `\`，且 `prettyFolderLabel` 对 UTF-16 非 BMP 字符首字母大写会拆断代理对。

---

## 3. 原五域台账内尚待完成的既有项（已在 `HEAD` 确认仍未修复）

对照 [五域审查复核与修复计划-2026-12-05.md](file:///d:/temp_desktop/Proj/JamesDSP/docs/20-执行/五域审查复核与修复计划-2026-12-05.md)，以下已登记项在当前 `HEAD` 仍未实施：
1. **T3 第 5 步**（[state_session.dart#L253-L258](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/core/state/state_session.dart#L253-L258) / [state_core.dart#L83-L100](file:///d:/temp_desktop/Proj/JamesDSP/app/auradsp_app/lib/core/state/state_core.dart#L83-L100)）：Dart Root 经典参数路由仍发 `channels.mode`/`channels.count`，HAL 每次回放会打两次拒绝告警。
2. **T6 & T8**（[AuradspEngine.cpp#L157-L181](file:///d:/temp_desktop/Proj/JamesDSP/core/android/hal/effect/AuradspEngine.cpp#L157-L181)、[AuradspEngine.h#L74-L76](file:///d:/temp_desktop/Proj/JamesDSP/core/android/hal/effect/AuradspEngine.h#L74-L76)）：`reset()` 重建句柄仍清空全部参数；`mIdleViz` 构造未初始化地板值、`close()`/`reset()` 未清 `mHasViz`。
3. **T7 第 2 步**（[AidlEffectBase.cpp#L755-L756](file:///d:/temp_desktop/Proj/JamesDSP/core/android/hal/src/AidlEffectBase.cpp#L755-L756)）：`processOnce` 仍每周期读 `mCommon` 声道数（现由 `AuradspEngine::process` 静默直通兜底，缺显式告警）。
4. **T9（JNI 泵）**（[audio_pump_android.cpp#L50-L59](file:///d:/temp_desktop/JamesDSP/engine/platform/android/audio_pump_android.cpp#L50-L59)）：`nativeProcess` 仍调无期望几何的 `auradsp_process` 且未按帧检宽度/容量。
5. **T10（stub 失败关闭）**（[stub_impl.cpp#L143-L177](file:///d:/temp_desktop/Proj/JamesDSP/core/android/stubs/stub_impl.cpp#L143-L177)）：`size == 0` 下溢，memfd 失败仍回退文件后备。
6. **T11–T14（EEL2 与探针）**：IIRBandSplitter / FFTConv1d gmem 跨度校验、`malloc` 判空、`+Inf` 采样率（[nseel-compiler.c#L3300-L3385](file:///d:/temp_desktop/Proj/JamesDSP/engine/legacy/jdsp/Effects/eel2/nseel-compiler.c#L3300-L3385)）与 `spatial` 双耳探针（[engine_probe.cpp](file:///d:/temp_desktop/Proj/JamesDSP/engine/chain/engine_probe.cpp)）。**附记（2026-12-10）**：点名三函数与其紧邻族已在 2026-12-05/06 批次闭环；本轮补做「其余 gmem 内建」全量加固（P-076..P-082）并新增 `smoke_liveprog_gmem_guards.py` / `smoke_liveprog_assets_matrix.py` 两道门禁，详见五域计划 §7 第 6 条附记。
7. **T15（KSU 脚本与构建）**：`post-fs-data.sh` 自截断风险、tmpfs 失败残留、目录 `chcon`、`customize.sh` 升级快照叠层（[customize.sh#L18-L22](file:///d:/temp_desktop/Proj/JamesDSP/core/android/ksu_module/customize.sh#L18-L22)）、`uninstall.sh` 未卸载直接 `killall`（[uninstall.sh#L8-L10](file:///d:/temp_desktop/Proj/JamesDSP/core/android/ksu_module/uninstall.sh#L8-L10)）、`build_module.py`（[build_module.py#L34-L39](file:///d:/temp_desktop/Proj/JamesDSP/core/android/ksu_module/build_module.py#L34-L39)）Windows 路径未反转义。
8. **T16–T17（VAIO 桥）**：`EngineGeometryPathStopped()` 启动并发窗口与失败清影子问题。
9. **T18–T19（可见性 & 32 位封包）**：`auradsp_audio` / `auradsp_projectm_bridge` 隐式全局导出 `c++_static`；32 位 `size_t` `paddedPsize` 边界顺序。

---

## 4. 建议修复优先级

1. **P0（先让 CI 变绿 + 止住进程崩溃/UAF）**：
   - 修复 CI 两处确定性失败（#4 `master_status_console_test.dart` / `state.dart:1995`；#5 `ui_helpers.dart:377-379`）。
   - 修复 #2 `AuraForegroundService.kt`（FGS `startForeground`/`stopSelf` 保底 + 锁/回调代际/资源清理）与 #3/#10 `projectm_bridge.cpp`（`post_restoration` UAF、销毁绑定 GL 上下文、`eglTerminate` 门控、停止 500Hz 空转）。
   - 修复 #8/#9 `MainActivity` 权限串联、`SystemFxBridge` 回主线程、`ioExecutor` 与 25Hz `viz.frame` 线程池拆分。
2. **P1（核心功能正确性）**：
   - #1/#12/#13 修复 `SystemFx` 顶栏状态与 `_bypass` 同步、效果白名单防绕过及异步模式切换竞态；#14 修复 `setSampleRate` 对 Windows 捕获与 Android 48k 的误判；#15 `AppModel.dispose` / `_restartIsolateAsync` 守卫。
   - 接续原计划 T6、T9、T11–T13、T15、T18。
3. **P2（Android UI 体验、MilkDrop 与包体瘦身）**：
   - #11 补传 `testSource` 到 `AppModel`；#16/#17 统一 MilkDrop Windows 路径分隔符、缓存和刷新链路；#18 `_ArbmagCardState`；#19 `LabeledChoiceRow` 触屏宽度与字体缩放；瘦身 `auradsp-resource-core.zip`（裁剪 ~29.7MB 桌面 `.clap`）。
