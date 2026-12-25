# 泵 isolate 同步阻塞残余 Phase 3 实施记录（2026-12-25）

> 日期：2026-12-25
> 依据：[泵 isolate 同步阻塞残余立项](../10-架构/泵isolate同步阻塞残余-立项-2026-12-25.md)、
> [Phase 1 实施记录](泵isolate同步阻塞残余-Phase1实施-2026-12-25.md)、
> [Phase 2 实施记录](泵isolate同步阻塞残余-Phase2实施-2026-12-25.md)。
> 范围：APP1-55 剩余同步路径收口——专用 WASAPI COM worker 解耦控制面队列、
> 桥启动回放与 ASIO/VAIO detect 离线程、VAIO 500 ms 格式同步离线程，以及
> 其余同步路径的逐项处置。

## 1. 结论

Phase 3 已落地并提交 `3718426d`：

- **WASAPI COM 创建不再复用控制面 worker 队列**：新增专用
  `WasapiComWorker`（`lib/engine/isolate/wasapi_com_worker.dart`），
  `WindowsCaptureController.request` 改接 `wasapiComRequest`；控制面
  `AudioControlWorker` 移除 `wasapiCreateOut`/`wasapiCreateCapture`。
  worker 请求超时（默认 8 s）后放弃当前 isolate 并在下一次请求重启，
  驱动在 `Initialize`/`GetMixFormat` 挂死时不再阻塞引擎/桥控制队列。
- **桥启动回放离线程**：抽出共享 `replayBridgeSession`（`bridge_manager.dart`），
  控制 worker 新增 `replaySession` op；VB/ASIO/VAIO 三桥启动改为
  `await replayBridgeSessionOffThread(...)`。worker 不可用/异常时显式记日志
  并回退本地桥实例同步回放，避免桥以默认参数静默运行。
- **ASIO/VAIO detect 离线程**：控制 worker 新增 `asioDetect`/`vaioDetect` op；
  `detectAsioDrivers`/`detectVaio` 改异步并保持 `asiodrivers`/`vaiodetect`
  事件字段、失败 note 与 begin/done 埋点兼容；`startAsioBridge` 零配置
  detect 同样走 worker。
- **VAIO 500 ms 格式同步离线程**：`AuraVaioBridge.syncFormatsDirect` 移到
  专用 COM worker 的 `vaioSyncFormats` op；泵循环改为异步请求 + in-flight
  守卫 + token 防旧回执，不再在泵循环同步调 COM 格式设置。
- **其余同步路径逐项处置**（见 §3.4）：桥 `start/stop/status/viz_read`、
  `applyEngineChannels` 本地 `channels.count` setValue、VAIO 同步里的本地
  `getInt`、初始 `createAudioOut`、Linux `_attachCapture` 折中均保留在
  音频 isolate，并记录保留理由与后续边界。

## 2. 提交清单

| 提交 | 内容 |
|---|---|
| `3718426d` | Phase 3 收口：新增 `wasapi_com_worker.dart`（WASAPI COM 创建 + VAIO 格式同步，8 s 超时/放弃重启）；`audio_control_worker.dart` 移除 WASAPI op，新增 `replaySession`/`asioDetect`/`vaioDetect`；`bridge_manager.dart` 抽出 `replayBridgeSession`；`audio_isolate.dart` 注入 `wasapiComRequest`、三桥回放/detect/VAIO 同步改异步；新增 `wasapi_com_worker_test.dart`/`phase3_sync_residual_test.dart`，更新 `phase2c_wasapi_handoff_test.dart`/`audio_control_worker_test.dart`/`installed_layout_tools_test.dart` 锚点；`smoke_d4b_swallow.py` 覆盖钉按 Phase 3 变更修订 |

## 3. 设计落地

### 3.1 专用 WASAPI COM worker

- 新增 `WasapiComWorker`：常驻 isolate，懒启动，按 `reqId` 串行处理
  `wasapiCreateOut`/`wasapiCreateCapture`/`vaioSyncFormats`；worker 内
  `WasapiOut`/`WasapiCapture` 调 `init` 后 `detachRaw()` 回传原始指针，
  音频 isolate 仍用 `fromRaw` 只做 `CoInitializeEx(MTA)` 与 vtable 绑定。
- 生命周期：`startTimeout=5 s`、`requestTimeout=8 s`；超时后
  `_abandonWorker()` 关闭端口、kill 当前 isolate、在途请求以结构化错误完成，
  下一次请求重新启动 worker；`close()` 在音频 isolate 收尾路径调用。
- 解耦：`AudioControlWorker` 不再导入 WASAPI 实现、不再处理
  `wasapiCreateOut`/`wasapiCreateCapture`；`WindowsCaptureController`
  的 `request` 注入 `wasapiComRequest`，请求纳入 `HandleLifetime.track`。
- 真机探针（临时测试，未入库）：专用 worker 创建默认输出与 loopback 捕获，
  音频 isolate 用 `fromRaw` 重建 wrapper，`start`/`write`/`drainInto`/
  `stop`/`dispose` 全通过；默认输出仍为 Voicemeeter Input，8ch/48k/float32。

### 3.2 桥启动回放离线程

- `bridge_manager.dart` 抽出顶层 `replayBridgeSession(AudioBridgeCommon b, {required String bridgeId, ...})`：
  保留 `channels.count` 能力钳制、`liveprog.enable` 延后、`skipStringIds`
  跳过、`bridgeSetParamOk`/`bridgeSetParamStrOk` 成功判据与失败日志；
  `BridgeManager.replaySession` 委托给它（`bridgeId: _activeId ?? ''`），
  既有测试/同步调用语义不变。
- 控制 worker 新增 `replaySession` op：反序列化 `params`/`strs`/
  `skipStringIds`，`loadBridge(bridgeId)` 后调用共享 helper，回执
  `rc=Status.ok`；异常回执 `Status.eState`。
- 音频 isolate 新增 `replayBridgeSessionOffThread`：三桥 `switchTo` 后
  `await` worker 回放；worker 失败时记
  `replaySession worker failed ... falling back to audio-isolate replay`
  并回退本地桥实例同步回放（显式降级，不静默丢参数）。
- 兼容：`bridge_replay_test` 的 `skipStringIds` 三处锚点与
  `unloadLocalSlotsWhileBridged → submitLiveprogReplayToWorker` 顺序保持不变。

### 3.3 ASIO/VAIO detect 与 VAIO 格式同步

- 控制 worker 新增 `asioDetect`/`vaioDetect`：分别加载 ASIO/VAIO 桥并调用
  `detect()`；加载失败回执 `stage='load'`，detect 异常回执
  `stage='detect'`，正常回执 `drivers`/`info`（可为 null）。
- `detectAsioDrivers`/`detectVaio` 改 `Future<void>`：
  - 保留音频 isolate 侧桥加载失败短路与 `bridge-missing: ...` note；
  - 保留 `asiodetect: detect begin/done`、`vaiodetect: detect begin/done`
    `sync: true` 埋点（`installed_layout_tools_test` 取证链锚点）；
  - `asiodrivers` 的 `detect-failed`/`no-drivers`/空 note 与 `vaiodetect`
    的 `found:false`/`detect-failed: ...`/`endpoints: []` 字段保持旧版口径；
  - `startAsioBridge` 零配置 detect 改走 `asioDetect`，失败按空清单处理并
    记日志；`asiodetect`/`vaiodetect` 命令 case 改 `await`。
- VAIO 500 ms 格式同步：`syncFormatsDirect` 移到专用 COM worker 的
  `vaioSyncFormats` op（与 WASAPI COM 创建同 worker，避免 COM 格式设置挂死
  阻塞控制面队列）；泵循环用 `wasapiComRequest` 异步发起，`vaioSyncInFlight`
  防并发，`vaioSyncToken` 在 `resetVaioSync()`（桥 stop/start）时递增，
  旧回执不写回新会话；成功/失败仍走 `VaioFormatSyncState` 的提交/退避。
- 保留：VAIO 同步里的本地 `AuraDspLib.getInt(l, h, 'channels.count')` 仍在
  音频 isolate（本地引擎单次 FFI 读，不取桥/COM 锁；仅本地输出激活时每 500 ms
  一次，用于校正 `engineChCount` 影子值；移 worker 需异步影子更新，收益低）。

### 3.4 其余同步路径逐项处置

| 路径 | 处置 | 理由 / 后续 |
|---|---|---|
| 桥 `start/stop` | 保留音频 isolate | 原生 `ab_start`/`ab_stop` 取 `g_abControlMutex`，stop 已有 try_lock quarantine；若迁到控制 worker 会把驱动初始化/停止放到与控制请求同一队列，重现队列阻塞问题；独立生命周期 worker 仍会与控制 worker 争同一原生锁，需 S3-A2 另评估 |
| 桥 `status/viz_read` | 保留音频 isolate | 原生明确不取 `g_abControlMutex`（锁不进 RT/轮询），泵每 10–50 ms 拉取；迁 worker 会增加异步往返与队列积压风险 |
| `applyEngineChannels` 本地 `channels.count` setValue | 保留同步 | 泵内自动宽变化需要立即更新 `engineChCount` 并让调用方按返回值决定多声道路径；本地引擎单次 setValue，不涉及桥/COM 阻塞 |
| VAIO 同步 `getInt` | 保留同步 | 见 §3.3；本地引擎读，非桥/COM 调用 |
| 初始 `createAudioOut` | 保留同步 | 发生在泵启动前，音频 isolate 尚未处理命令；改异步需重构启动顺序与命令门控，对泵无收益；后续如需缩短首帧等待可复用专用 COM worker |
| Linux `_attachCapture` | 保留立项折中 | 采集源对象被泵 `fill` 直接使用，跨 isolate 需共享缓冲/句柄；用户主动切模式、非热路径；owner 尚未追加确认该折中 |

## 4. 验证记录

- `flutter analyze --no-pub`：0 issue。
- 定向回归 451 项 PASS：Phase 2 基线 402 项 + `wasapi_com_worker_test`、
  `phase3_sync_residual_test`、`installed_layout_tools_test`、
  `app1_state_batch_test`、`settings_asio_test`、
  `bridge_transport_state_test`；含 `audio_control_worker_test` 新增
  `replaySession/asioDetect/vaioDetect` 真实桥测试。
- 专用 WASAPI COM worker 真机探针（临时测试，未入库）：默认输出/loopback
  捕获创建、`fromRaw` 重建、`start/write/drainInto/stop/dispose` 全通过。
- `smoke_d4b_swallow.py`：31 checks PASS。因 VAIO `syncFormatsDirect` 移出
  泵循环同步 catch，覆盖钉按实际构成修订：C 类 4→3、热路径限流出口 16→15
  （注释已记录 2026-12-25 Phase 3 修订原因）。
- `smoke_ui_perf_report.py`：PASS。
- 文档门禁：`check_doc_links` / `doc_path_scan` / `patch_id_scan` /
  `hardcoded_path_scan` 全 PASS。
- 行尾：修改/新增 tracked 文件均 LF；`git diff --check` 无输出。

## 5. 未验证与边界

- `Isolate.kill` 不能中断正在执行的 native FFI 调用：若 WASAPI 驱动或
  `vaio_sync_formats` 真正挂死，专用 worker 的旧 native 线程可能残留；
  控制面与音频 isolate 不再被其阻塞，下一次请求会启动新 worker。
- 控制 worker 的 `replaySession`/`asioDetect`/`vaioDetect` 仍无请求超时：
  若桥原生调用或 detect 挂死，控制面队列会阻塞（泵仍运行）；detect 属用户
  触发路径，后续如真机出现挂死可迁入专用 worker 或加超时。
- 桥 `start/stop` 仍在音频 isolate 同步执行；原生锁与 try_lock quarantine
  已限制插件卸载持锁场景，但驱动初始化/停止本身仍可能短暂停泵，登记为
  S3-A2 后续评估项。
- Windows 真机 GUI 的 `capturemode`/`capturerestart`/`reinitOutput` 端到端
  状态转换、Linux 真机回归、Phase 1 原生 try_lock quarantine 时序与 APO/ASIO
  端到端仍待 owner 验证。
- Linux `_attachCapture` 折中仍待 owner 确认。

## 6. 回退

- 回退 `3718426d` 可恢复 Phase 2 末状态：WASAPI COM 创建回到控制 worker、
  三桥回放与 detect 回到音频 isolate 同步、VAIO 格式同步回到泵循环同步。
- `replayBridgeSession` 为新增顶层 helper，`BridgeManager.replaySession`
  仍保留委托；回退时一并移除即可。
- `smoke_d4b_swallow.py` 的 C 类/限流出口覆盖钉与 `3718426d` 绑定，回退代码
  时需同步回退覆盖钉。
- 未 push、未开 PR。
