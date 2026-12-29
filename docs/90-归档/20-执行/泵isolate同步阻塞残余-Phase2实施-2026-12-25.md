# 泵 isolate 同步阻塞残余 Phase 2 实施记录（2026-12-25）

> 日期：2026-12-25
> 依据：[泵 isolate 同步阻塞残余立项](../../10-架构/泵isolate同步阻塞残余-立项-2026-12-25.md)、
> [泵 isolate 同步阻塞残余 Phase 1 实施记录](泵isolate同步阻塞残余-Phase1实施-2026-12-25.md)。
> 范围：APP1-66 三阶段——Phase 2a Linux `linuxstatus` 周期探针离线程、
> Phase 2b Linux `linuxmode`/宽度重建 PA 探测离线程、Phase 2c Windows
> `capturemode`/`capturerestart`/`reinitOutput` COM 创建离线程。

## 1. 结论

Phase 2a/2b/2c 均已落地：

- Linux 5 s 周期 `linuxstatus` 不再在音频 isolate 调 `probeAll()`/
  `asoundLoopbackLoaded()`，改由常驻探针 worker 串行执行；`linuxmode` 与
  引擎宽度变化重建的 PA 探测/建 sink/拆 sink 也走探针 worker，`_attachCapture`
  按立项折中留在音频 isolate。
- Windows `capturemode`/`capturerestart`/`reinitOutput` 的 WASAPI COM 创建
  改由控制面 worker 执行；音频 isolate 只做 `CoInitializeEx(MTA)` 与 vtable
  绑定，通过 `WasapiOut.fromRaw`/`WasapiCapture.fromRaw` 使用 worker 回传的
  原始指针。控制器 `attach`/`detach`/`reinitOutput` 串行异步排队，泵事件
  循环不再被 COM 创建阻塞。
- Phase 2c 技术验证已在当前 Windows 机器通过：MTA worker 创建的
  `IAudioClient`/`IAudioRenderClient`/`IAudioCaptureClient` 在另一 isolate
  中调用 `GetBufferSize`/`GetCurrentPadding`/`GetBuffer`/`ReleaseBuffer`/
  `Start`/`Stop`/`GetNextPacketSize` 全部返回 `S_OK`；真实音频流写入
  9600 帧、loopback 捕获 11520 帧。

## 2. 提交清单

| 提交 | 内容 |
|---|---|
| `735d272f` | Phase 2a：新增 `linux_probe_worker.dart`；`linuxstatus` 改 `reportStatusAsync()`；`LinuxModeController` 用常驻探针 worker 串行执行 `probeAll`/`asoundLoopbackLoaded`，保留同步 `reportStatus()` |
| `baa6edd8` | Phase 2b：`linuxmode` 改 `applyModeAsync()`；PA 探测/`ensureVirtualSink`/`unloadVirtualSink`/`defaultSinkName`/`findLoopbackSource`/`asoundLoopbackLoaded` 走探针 worker；`onEngineChannelsChanged` 改异步 `_rebuildVirtualAsync()`；`_attachCapture` 留在音频 isolate；同步 `applyMode()`/`_applyModeInner()` 保留；`stream_boundary_wiring_test.dart` 锚点改为 `linuxModes.applyModeAsync(` |
| `f86c7cdb` | Phase 2c：`WasapiOut`/`WasapiCapture` 新增 `detachRaw()`/`fromRaw()`，`WavFormatEx.fromFields`；控制 worker 新增 `wasapiCreateOut`/`wasapiCreateCapture` op；`WindowsCaptureController` 的 `attach`/`detach`/`reinitOutput` 改异步串行队列并走 worker 创建 COM；`audio_isolate.dart` 注入 `windowsCapture.request = controlRequest` 并 await 捕获/桥/重建调用；新增 `phase2c_wasapi_handoff_test.dart`；`backend_switch_test.dart`/`bridge_replay_test.dart` 源码锚点适配异步桥启动签名 |
| `0b1d6a7d` | Phase 2 复核修复：`_rebuildOutput` 释放旧 COM 前先摘除 `audioOut`；新增 `runModeOp` 串行化桥/捕获模式命令、`reinitOutput`、`recycleDeadBridge`、VAIO 重试与 source ASIO 重启；Linux `LinuxModeController` 新增 `_serializeMode` 串行化 `applyModeAsync`/`_rebuildVirtualAsync`/`reportStatusAsync` 并补 `_disposed` 检查；`WavFormatEx.cloneWithRate` 空指针守卫；复核见 [Phase 2 复核记录](../../30-审查/泵isolate同步阻塞残余-Phase2复核-2026-12-25.md) |

## 3. 设计落地

### 3.1 Phase 2a：Linux `linuxstatus` 周期探针离线程

- 新增 `app/auradsp_app/lib/engine/isolate/linux_probe_worker.dart`：常驻
  isolate，按 `reqId` 串行执行 `probeAll`/`asoundLoopbackLoaded` 等 PA 探测，
  返回可序列化快照；异常/退出结构化错误，可重启、可关闭。
- `LinuxModeController` 持有探针 worker；`reportStatusAsync()` 请求快照后更新
  `_last*` 字段并 `_send(_statusEvent(...))`，事件字段与旧同步版一致。
- `audio_isolate.dart` 的 `linuxstatus` 命令改 await `reportStatusAsync()`；
  `_sendCaptureLost` 继续只用缓存，不开 PA 会话。
- 同步 `reportStatus()` 保留供测试/兼容；探针 worker 串行化避免并发 PA 会话。

### 3.2 Phase 2b：Linux `linuxmode`/宽度重建

- `LinuxModeController.applyModeAsync()` 把 PA 探测、`ensureVirtualSink`、
  `unloadVirtualSink`、`defaultSinkName`、`findLoopbackSource`、
  `asoundLoopbackLoaded` 放到探针 worker；回执后更新模式状态并回推事件。
- `onEngineChannelsChanged` 改异步 `_rebuildVirtualAsync()`，宽度变化时至少把
  `probeAll`/`ensureVirtualSink` 的阻塞段移出音频 isolate。
- `_attachCapture` 仍留在音频 isolate（立项折中：用户主动切模式，非热路径；
  采集源对象被泵 `fill` 直接使用，跨 isolate 需共享缓冲/句柄，成本高）。
- 同步 `applyMode()`/`_applyModeInner()` 保留；`stream_boundary_wiring_test.dart`
  的流边界锚点迁移到 `linuxModes.applyModeAsync(`，保留原断言意图。

### 3.3 Phase 2c：Windows COM 重建

#### 3.3.1 技术验证

- 探针 1（临时测试，未入库）：worker isolate 调 `CoInitializeEx(0, 0)` 创建
  `IMMDeviceEnumerator`/`IMMDevice`/`IAudioClient`/`IAudioRenderClient` 与
  loopback `IAudioCaptureClient`，把原始指针、mix 格式、`bufferFrames` 发给
  另一 isolate；消费 isolate 调 `CoInitializeEx(0, 0)` 后执行
  `GetBufferSize`/`GetCurrentPadding`/`GetBuffer`/`ReleaseBuffer`/`Start`/
  `Stop`/`GetNextPacketSize`，全部返回 `0x0`；创建 isolate 退出后消费侧仍
  可用。
- 探针 2（临时测试，未入库）：用真实 `AudioControlWorker`（加载
  `dist/AuraDSP-Windows-x64/auradsp_engine.dll`）执行 `wasapiCreateOut`/
  `wasapiCreateCapture`，消费 isolate 用 `WasapiOut.fromRaw`/
  `WasapiCapture.fromRaw` 重建 wrapper；输出 `start`/`currentPadding`/`write`/
  `stop`/`dispose` 与捕获 `start`/`drainInto`/`stop`/`dispose` 均成功。
- 探针 3（临时测试，未入库）：真实音频流循环 20 轮，输出写入 9600 帧，loopback
  捕获 `drainInto` 得到 11520 帧，验证跨 isolate COM 对象在真实数据路径可用。
- 结论：当前 Windows 上 MTA worker 创建、音频 isolate 使用可行。Microsoft 文档
  关于 Windows 8 首次使用 `IAudioClient` 应在 STA 线程的注记仍作为平台风险
  记录；现有代码此前已用 MTA 且 owner 机器工作，本轮 handoff 验证通过。

#### 3.3.2 实现

- `WasapiOut`/`WasapiCapture` 新增 `detachRaw()`：把 `init` 取得的 COM 接口
  所有权交给调用方（清空 `_comHeld`，不 Release）；新增 `fromRaw()`：在音频
  isolate 侧只做 `CoInitializeEx(MTA)` 与 vtable 绑定，不创建 COM 对象。
- `WavFormatEx.fromFields` 从 worker 回传字段重建格式对象（`raw` 仅在 init
  协商期使用，握手后不再需要）。
- `audio_control_worker.dart` 新增 `wasapiCreateOut`/`wasapiCreateCapture`：
  在 worker isolate 内实例化 `WasapiOut`/`WasapiCapture`，调用 `init` 后
  `detachRaw()` 回传原始指针与格式。
- `WindowsCaptureController`：
  - 新增 `request` 回调（生产注入 `controlRequest`；null 时保留同步创建
    供测试/无 worker 场景）；
  - `_createOut`/`_createCapture` 优先走 worker op，失败抛错由调用方回滚；
  - `attach`/`detach`/`reinitOutput` 改 `Future`，经 `_serialize` 串行排队；
    `_pendingAttach`/`activeOrPending` 让 `capturerestart`、测试源接管、VAIO
    自愈重试在 attach 在途时正确排队/让位；
  - `_rebuildOutput` 异步创建主输出/镜像/回滚候选；旧输出 stop 后
    `_disposeOut` 释放 COM 接口（含 `MirrorAudioOut` 主/镜像）。
- `audio_isolate.dart`：
  - 在 `controlRequest` 定义后注入 `windowsCapture.request = controlRequest`；
  - `capturemode`/`capturerestart`/`source` 接管/`reinitOutput` 均 await；
  - `startVbBridge`/`startAsioBridge`/`startVaioBridge` 改 `Future<void>` 并
    await `windowsCapture.detach`；`recycleDeadBridge` 改 async；命令处理与泵
    循环中的桥启动/回收调用同步 await；
  - 泵内 `reinitOutput` 在 catch 中 await，重建期间泵暂停（输出已失效），
    但事件循环仍可处理命令，不阻塞 isolate。
- 初始启动的 `createAudioOut` 仍在音频 isolate 同步执行（发生在泵启动前，
  不在 Phase 2c 范围）；`_attachCapture` 仍留在音频 isolate。

## 4. 验证记录

- `flutter analyze --no-pub`：0 issue。
- 定向回归 402 项 PASS：`audio_control_worker_test`、`bridge_plugin_worker_test`、
  `linux_probe_worker_test`、`stream_boundary_wiring_test`、`system_monitor_test`、
  `config_and_presets_test`、`review_r7_r8_guards_test`、`app1_gen_guard_test`、
  `bridge_replay_test`、`app1_connect_watchdog_test`、`plugin_manager_test`、
  `plugin_probe_expand_test`、`plugin_restore_trust_test`、`app1_slot_wasapi_test`、
  `ui_event_dedup_test`、`apo_file_effect_cache_test`、`apo_multi_endpoint_test`、
  `apo_plugin_publisher_test`、`asio_params_payload_size_test`、
  `asio_string_slots_test`、`asio_virtual_channels_test`、`chcap_mode_matrix_test`、
  `liveprog_compile_worker_test`、`liveprog_compile_queue_test`、
  `liveprog_superseded_event_test`、`wasapi_pump_stats_test`、
  `backend_switch_test`、`pipeline_device_exclusion_test`、
  `app1_session_capture_test`、`phase2c_wasapi_handoff_test`。
- Phase 2c 真机探针（临时测试，未入库）：见 §3.3.1；当前默认输出为
  `Voicemeeter Input (VB-Audio Voicemeeter VAIO)`，mix 为 8ch/48k/float32，
  `bufferFrames=1920`。
- `smoke_d4b_swallow.py`：31 checks PASS；`smoke_ui_perf_report.py`：PASS。
- 文档门禁：`check_doc_links` / `doc_path_scan` / `patch_id_scan` /
  `hardcoded_path_scan` 全 PASS。
- 行尾：已修改 tracked 文件与新增测试均为 LF；`git diff --check` 无输出。

## 5. 未验证与边界

- Windows 真机 GUI 的 `capturemode`/`capturerestart`/`reinitOutput` 端到端
  状态转换尚未由 owner 手动复测；本轮验证覆盖 COM handoff、wrapper 调用与
  真实音频流，不覆盖 UI 状态层交互。
- Linux 真机回归尚未做（当前机器为 Windows）：`linuxstatus` 事件字段与旧版
  一致、5 s 周期不再在音频 isolate 调 `probeAll`、`linuxmode`/宽度重建不长时间
  停泵、`linux_system_monitor` 回归。
- Phase 1 真机项仍待验证：原生 try_lock quarantine 在真实插件卸载持锁时的 stop
  时序；APO/ASIO 共享块与遥测在真实 APO/DAW 会话中的端到端表现。G2 编译窗口 3A
  已通过（见 [残留项目单](../../40-回顾/残留项目单-2026-12-19.md) 2026-12-25 回写）；
  另一次 heavy 应用后继续拖到编译结束后的 128 ms 停顿不在编译窗口内，作为独立
  观察保留。
- `reinitOutput` 异步化后，泵在重建期间暂停等待；这是输出已失效时的恢复路径，
  不阻塞事件循环，但恢复耗时取决于 worker 创建 COM 的时间。
- WASAPI COM 创建复用控制面 worker 队列：若驱动在 `Initialize`/`GetMixFormat`
  长时间阻塞，会阻塞后续控制请求（泵仍运行）；本轮未加超时或独立 WASAPI worker，
  后续如需彻底隔离可拆独立 worker。
  - 2026-12-25 补记：Phase 3（`3718426d`）已拆专用 `WasapiComWorker` 并加
    8 s 超时/放弃重启，见 [Phase 3 实施记录](泵isolate同步阻塞残余-Phase3实施-2026-12-25.md)。

## 6. 回退

- Phase 2a/2b/2c 各自独立提交，可按阶段回退。
- 回退 `f86c7cdb` 可恢复同步 COM 创建与同步控制器；但 `audio_isolate.dart`
  的 `windowsCapture.request = controlRequest` 依赖 Phase 1 控制 worker，若同时
  回退 Phase 1 需一并回退 Phase 2c。
- 回退 `baa6edd8`/`735d272f` 可恢复 Linux 同步探针/模式路径；同步
  `reportStatus()`/`applyMode()` 仍保留。
- 未 push、未开 PR。
