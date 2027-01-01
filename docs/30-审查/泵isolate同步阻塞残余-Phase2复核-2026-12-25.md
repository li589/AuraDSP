# 泵 isolate 同步阻塞残余 Phase 2 复核记录（2026-12-25）

> 日期：2026-12-25
> 复核范围：Phase 2a（`735d272f`）、Phase 2b（`baa6edd8`）、Phase 2c
> （`f86c7cdb`）及复核修复（`0b1d6a7d`）。
> 依据：[Phase 2 实施记录](../90-归档/20-执行/泵isolate同步阻塞残余-Phase2实施-2026-12-25.md)、
> [泵 isolate 同步阻塞残余立项](../10-架构/泵isolate同步阻塞残余-立项-2026-12-25.md)。

## 1. 复核结论

Phase 2 复核发现 1 个高危（异步重建窗口泵可能拿到已释放的旧 WASAPI 输出）与
2 个中危（桥/捕获模式命令在 await 窗口交错、Linux 模式/状态 PA 操作交错），
均已修复并提交 `0b1d6a7d`；其余为已登记的残余风险与真机验证项。修复后
`flutter analyze` 0 issue，定向回归 402 项 PASS。

## 2. 发现与修复

### 2.1 高危：异步 `_rebuildOutput` 窗口内泵可能使用已 dispose 的旧输出

- 位置：`app/auradsp_app/lib/engine/audio_isolate_windows.dart`
  `WindowsCaptureController._rebuildOutput`。
- 问题：Phase 2c 把 `_rebuildOutput` 改为异步后，旧输出先 `stop()` 再
  `_disposeOut(old)`，随后 `await _createOut(...)` 让出事件循环；此时
  `audioOut` 仍指向已释放 COM 的旧实例，泵循环下一轮可能调用
  `currentPadding()`/`write()`，造成 use-after-free/原生崩溃。
- 修复：在释放旧 COM 前先 `_setAudioOut(null)`，泵循环看到 `audioOut == null`
  直接跳过；新输出/回滚输出就绪后再 `_setAudioOut`。旧输出 stop 后仍释放
  COM（含 `MirrorAudioOut` 主/镜像）。

### 2.2 中危：桥/捕获模式命令在 await 窗口交错

- 位置：`app/auradsp_app/lib/engine/audio_isolate.dart`。
- 问题：`startVbBridge`/`startAsioBridge`/`startVaioBridge` 现在会
  `await windowsCapture.detach`（COM 重建走 worker）。若两条模式命令在
  await 窗口内交错，第二条命令的 `stopOtherBridges` 可能在第一条桥尚未
  `switchTo` 时执行，随后两条桥各自启动，绕过三桥互斥；`capturemode`/
  `capturerestart` 与桥命令交错也可能在桥运行时重新挂捕获链。
- 修复：新增 `runModeOp<T>` 串行队列，按到达顺序执行：
  - `capturemode`/`capturerestart`；
  - `vbmode`/`asiomode`/`asiorestart`/`vaiomode`/`vaiorestart`；
  - 泵内 `reinitOutput`；
  - `recycleDeadBridge`（并在队列内复验 `bridgeManager.isActive(backend)`，
    避免用户已切走仍被自动重启）；
  - 泵内 VAIO 自愈重试（队列内复验捕获链/桥占用）；
  - `source` 的 ASIO 多声道重启（队列内复验 ASIO 仍 active）。
- 复核后仍保留：`source` 接管时对 `windowsCapture.detach` 的调用未纳入
  `runModeOp`（source 路径本身已是异步长流程，属于既有边界，见 §3）。
  - 2026-12-25 补记：`e615d4a4` 已将 `source` 接管的 `windowsCapture.detach`
    纳入 `runModeOp`（`yieldCaptureToLocalSource`），并在文件解码提交新源前
    再次让位、重查 `reqId != sourceRequestId`，见
    [Phase 3 实施记录](../90-归档/20-执行/泵isolate同步阻塞残余-Phase3实施-2026-12-25.md) §3.5。

### 2.3 中危：Linux 模式/状态 PA 操作交错

- 位置：`app/auradsp_app/lib/engine/audio_isolate_linux.dart`
  `LinuxModeController`。
- 问题：Phase 2b 把 `applyModeAsync`/`_rebuildVirtualAsync` 改为异步后，
  两条 `linuxmode` 命令或宽度重建与模式切换可在 PA 探测/建 sink 的 await
  窗口内交错；`reportStatusAsync` 也可能在模式切换中间取快照。
- 修复：新增 `_serializeMode<T>` 串行队列，`applyModeAsync`、
  `_rebuildVirtualAsync`、`reportStatusAsync` 均经队列执行；`_applyModeInnerAsync`
  在每个 worker await 后补 `if (_disposed) return;`，避免 dispose 后继续
  `_attachCapture`。`_rebuildInFlight`/`_rebuildPending` 合并语义保留。
  - 2026-12-25 补记：`e615d4a4` 已将 `userSourceStarted`/`userSourceStopped`
    纳入 `_serializeMode`，`_sendStatusWithProbe` 在队列内执行并捕获探针异常；
    `_applyModeInnerAsync` 的 `!ensured`/catch 分支 unload await 后补
    `_disposed` 检查。

### 2.4 低危：`WavFormatEx.cloneWithRate` 在 worker handoff 后可能解引用空指针

- 位置：`app/auradsp_app/lib/engine/audio_out/audio_out_wasapi.dart`。
- 问题：`WavFormatEx.fromFields` 的 `raw` 为 `nullptr`；若后续误调
  `cloneWithRate` 会读地址 0。
- 修复：`cloneWithRate` 入口检查 `raw == nullptr` 并抛 `StateError`。

## 3. 未闭合/残余风险

- **Windows 真机 GUI 验证**：`capturemode`/`capturerestart`/`reinitOutput`
  端到端状态转换尚未由 owner 手动复测；本轮只验证 COM handoff、wrapper 调用、
  真实音频流与单测/源码守卫。
- **Linux 真机回归**：`linuxstatus` 事件字段、5 s 周期不再在音频 isolate 调
  `probeAll`、`linuxmode`/宽度重建不长时间停泵、`linux_system_monitor` 回归
  尚未在 Linux 机器执行。
- **Phase 1 真机项**：原生 try_lock quarantine 在真实插件卸载持锁时的 stop
  时序；APO/ASIO 共享块与遥测在真实 APO/DAW 会话中的端到端表现。G2 编译窗口
  3A 已通过（见 [残留项目单](../40-回顾/残留项目单-2026-12-19.md) 2026-12-25
  回写）；另一次 heavy 应用后继续拖到编译结束后的 128 ms 停顿不在编译窗口内，
  作为独立观察保留。
- **控制 worker 队列**：WASAPI COM 创建复用控制面 worker；若驱动在
  `Initialize`/`GetMixFormat` 长时间阻塞，会阻塞后续控制请求（泵仍运行）。
  本轮未加超时或独立 WASAPI worker。
  - 2026-12-25 补记：Phase 3（`3718426d`）已拆专用 `WasapiComWorker` 并加
    8 s 超时/放弃重启，见 [Phase 3 实施记录](../90-归档/20-执行/泵isolate同步阻塞残余-Phase3实施-2026-12-25.md)。
- **Linux 探针 worker 超时**：`LinuxProbeWorker._request` 超时只返回错误，
  不重启 worker；若 PA 探测挂死，后续请求会排队并超时（音频 isolate 不阻塞，
  状态回退缓存）。未做 worker 重启/PA 上下文清理。
- **初始启动输出创建**：`createAudioOut` 仍在音频 isolate 同步执行（发生在
  泵启动前，不在 Phase 2c 范围）。
- **Linux `_attachCapture`**：按立项折中仍留在音频 isolate（用户主动切模式，
  非热路径）；owner 尚未追加确认该折中。
- **`source` 接管**：Windows `source` 路径的 `windowsCapture.detach` 未纳入
  `runModeOp`；与桥模式命令的极端交错仍属既有异步 source 边界。
  - 2026-12-25 补记：Windows detach 与解码后采集源泄漏已由 `e615d4a4` 收口；
    `source` 命令之间的极端并发与文件解码期间桥模式启动仍属既有边界。
- **Phase 1 剩余同步路径**：`applyEngineChannels` 本地 `channels.count`
  setValue、VAIO 500 ms 格式同步 `getInt`/`syncFormatsDirect`、桥
  `start/stop/detect/status/viz_read` 与 `replaySession` 仍留在音频 isolate
  （S3-A1 明确保留范围）。

## 4. 验证

- `flutter analyze --no-pub`：0 issue。
- 定向回归 402 项 PASS（含 `phase2c_wasapi_handoff_test`、
  `linux_probe_worker_test`、`stream_boundary_wiring_test`、
  `backend_switch_test`、`bridge_replay_test`、`audio_control_worker_test` 等）。
- `smoke_d4b_swallow.py` 31 checks PASS；`smoke_ui_perf_report.py` PASS；
  文档门禁全 PASS；修改文件均 LF。
- 2026-12-25 补记（`e615d4a4`）：`flutter analyze --no-pub` 0 issue；定向回归
  452 项 PASS（451 项基线 + 1 项复核契约测试）；`smoke_d4b_swallow.py`
  31 checks PASS（catch 437：A=422/B=12/C=3，C 类与限流出口覆盖钉未变）；
  `smoke_ui_perf_report.py` PASS；文档门禁全 PASS。
