# 泵 isolate 同步阻塞残余 Phase 1 实施记录（2026-12-25）

> 日期：2026-12-25
> 依据：[泵 isolate 同步阻塞残余立项](../../10-架构/泵isolate同步阻塞残余-立项-2026-12-25.md)、
> [S3 全控制离线程调研与方案](../../10-架构/S3全控制离线程-调研与方案-2026-12-25.md)。
> 范围：S3-A1 控制面 worker + 原生桥控制锁、APP1-70 桥插件 5 s 上界/加载 worker/
> 卸载原生 try_lock quarantine、APO/ASIO 发布者与遥测迁移、pumpState 同步及剩余
> 同步控制路径收口。

## 1. 结论

Phase 1 已按方案 A 落地：音频 isolate 只保留泵、本地输出/捕获、桥生命周期与
桥状态/viz 轮询；引擎控制 FFI、桥 setParam/setParamStr、插件控制、APO/ASIO
发布者与遥测、APO 收获/基线、编辑器名单与本地槽卸载均改由常驻控制 worker
串行执行。桥插件控制走独立常驻 worker，5 s 超时只标记槽/桥失败，不阻塞音频
isolate；原生三桥卸载路径在控制锁被占时 try_lock 失败即 quarantine，避免
卸载挂死把 stop 楔死。

## 2. 提交清单

| 提交 | 内容 |
|---|---|
| `71a7ddb0` | S3-A1a：新增 `AudioControlWorker` / `audio_control_ops.dart`；`setParam`/非 liveprog `setParamStr`/`latencyRefresh`/`bypass` 路由到 worker；原生 `aurabridge_impl.h` 新增 `g_abControlMutex` 锁定 `ab_start`/`ab_stop`/`ab_set_param`/`ab_set_param_str`/`ab_bypass`/`ab_get_param`/`ab_get_param_str`；新增 `bridge_control_lock_test.cpp` 与 `audio_control_worker_test.dart` |
| `a16daa66` | S3-A1b-1：`getParams` 提取 `readEngineParams`；worker 新增 `getParams`/`hrtfUpload`/`hrtfClear`/`streamBoundary`/`enginevalues`/`vmSetBusMask`/`vmPluginGroupEnable`/`vmPluginAutoProtect`；`state_events.dart` 忽略 `failed:true` 的 params 回执 |
| `2812db46` | APP1-70：新增 `BridgePluginWorker`（`bridge_plugin_worker.dart`）与共用 `bridge_worker_common.dart`；桥插件 load/unload/editor/preset/replay 走 worker，5 s 超时 + 迟到回执 + busy/needs-restart；原生 VM/ASIO/VAIO stop 在控制锁被占时 try_lock 失败即 quarantine 返回失败 |
| `b03af6da` | S3-A1b-2：APO `apoHarvestState`/`apoSnapshotBaseline`/`apoRestoreBaseline` 的 save/loadPreset 与临时文件 I/O 走 `_pluginFfiOffThread`；本地 `pluginGetAll`/`pluginSetPdc`/`pluginSlotSetBypass`/`pluginSlotGetStatus`/`pluginSlotSetInsertStage`/`pluginSlotSetChannels` 走控制 worker |
| `eff07e62` | 重构：`audio_isolate_apo.dart` / `audio_isolate_asio.dart` 从 `part` 抽为独立库，共享 Win32 绑定抽到 `apo_win32.dart`；`audio_isolate.dart` 保留 export 兼容测试 |
| `1cf27cc5` | S3-A1b-3：`ApoParamPublisher`/`ApoPluginPublisher`/`ApoTelemetryReader`/`AsioParamPublisher`/`AsioTelemetryReader` 迁入控制 worker；新增 `syncMirrors`/`onParamStr`/`apopublish`/`apotelemetry`/`apotarget`/`apoPluginReload`/`syncApoPlugins`/`apoPreparePluginTransit`/`apoPublishSlotState`/`apoSetBaseline`/`apoGetBaseline`/`asioControl`/`asioDeactivate`/`asioFlushAll`/`asioBumpEndpointSeq`/`asioSetRequestSeq`/`asioSetEffectiveChannels`/`asioNoteChanged`/`setEditorQuarantineList`/`setEditorIsolationList`/`unloadLocalSlots`/`pluginGetPdc` op；worker 事件经 `onEvent` 转发；`pumpState` 事件同步泵参数；`syncPluginMirrorToLocal` 与本地插件加载后处理改走 worker op |
| `8082a330` | 控制 worker 重启后经 `onStarted` 恢复镜像、APO/ASIO 激活状态并重发发布块 |

## 3. 设计落地

### 3.1 控制面 worker

- `AudioControlWorker` 常驻 isolate，懒启动；加载引擎库并持有 handle 地址；
  请求按 `reqId` 串行处理，异常/退出时在途请求以结构化错误完成，下次请求可
  重启；`close()` 关闭端口并终止 isolate。
- 音频 isolate 通过 `controlRequest`（需要回执）与 `fireControl`（fire-and-forget，
  失败记日志）驱动 worker；所有控制请求纳入 `HandleLifetime.track`，关闭时
  `beginClosing` + `waitDrained(10s)`，超时宁可漏句柄不 destroy。
- worker 主动事件（APO/ASIO 遥测、`asioPayloadTruncated`、`pumpState`）经
  `onEvent` 回音频 isolate；`pumpState` 由音频 isolate 本地应用，其余事件经
  `send` 转发主 isolate，保持事件单一出口。
- `onStarted` 在首次启动与异常重启后触发；音频 isolate 在 APO/ASIO 激活状态下
  重新 `syncMirrors` 并重发 `apopublish`/`asioFlushAll`，恢复发布器与遥测。

### 3.2 原生桥控制锁与卸载 quarantine

- `aurabridge_impl.h` 新增 `std::mutex g_abControlMutex`，锁定
  `ab_start`/`ab_stop`/`ab_set_param`/`ab_set_param_str`/`ab_bypass`/
  `ab_get_param`/`ab_get_param_str`；`ab_status`/`ab_viz_read`/`ab_pcm_read`/
  `ab_test_*`/`ab_detect` 不取该锁，锁不进入 RT 回调。
- VM `DestroyEngines` 改 `try_lock g_engineMut`，失败即置 quarantine 并返回
  false；`vb_stop` 在 quarantine 时返回 -1。
- ASIO 新增 `g_pluginControlMutex` 锁 plugin load/unload；`asio_stop` 在
  host.stop/drain 后 try_lock 失败即 `quarantined=true` 返回 -1。
- VAIO 新增 `g_pluginControlMutex` 与 `g_vaioPluginQuarantine`；plugin load/unload
  加锁；`vaio_stop` 在 DestroyWasapi 后 try_lock 失败即 quarantine、running=0、
  返回 -7；`vaio_start` 遇 quarantine 返回 -7；干净 stop 清 flag。
- 测试：`bridge_control_lock_test`（calls=1600 overlap=0）、`vaio_geometry_test`
  （21 checks 0 failures）、`silence_gate_test`、`rt_drain_test`、
  `vm_parallel_test` 全 PASS；三桥 DLL 已用 MSVC 14.52 重新编译。

### 3.3 APP1-70 桥插件 worker

- `BridgePluginWorker` 常驻 isolate，按 `reqId` 串行；支持 `load`/`unload`/
  `setBypass`/`getStatus`/`showEditor`/`closeEditor`/`setInsertStage`/
  `setChannels`/`savePreset`/`loadPreset`/`replaySlot`；异常/退出结构化错误，
  可重启、可 `close`、测试可 `debugKillForTest`。
- 音频 isolate `runBridgePluginOp` 统一 5 s 超时：超时只标记槽/桥失败，不重启
  桥、不杀 worker；迟到回执经 `onLate` 补发事件/更新镜像；`bridgePluginBusy`
  按 `<bridgeId>:<slot>` 拒绝同槽并发 load/unload；卸载超时标记
  `bridgePluginNeedsRestart`。
- 三桥启动回放 `replayPluginMirror` 改为按槽异步 `replayBridgePluginMirror`；
  桥 stop 捕获返回码并写 `bridge-stop-quarantined: rc=...` note。

### 3.4 APO/ASIO 发布者与遥测迁移

- `audio_isolate_apo.dart` / `audio_isolate_asio.dart` 改为独立库，共享
  `apo_win32.dart`；`audio_isolate.dart` 仅保留 export 供既有测试/调用方引用。
- 控制 worker 持有 `paramMirror`/`paramStrMirror`/`bypass`/`pluginMirror` 副本与
  五个发布者/遥测对象；`setParam`/`setParamStr`/`setBypass` 在 worker 内同步更新
  镜像并驱动发布器。
- 音频 isolate 保留 `paramMirror`/`paramStrMirror`/`bypass`/`pluginMirror` 作为
  泵与桥回放的本地真相；在 `apopublish`/`apotelemetry`/`asiomode`/`asiorestart`/
  `asioendpointseq`/`asioRequestSeq` 前经 `syncMirrors` 全量同步给 worker。
- APO 插件中转准备 `apoPreparePluginTransit` 在 worker 内异步执行，不阻塞 worker
  队列；APO 收获/基线仍由音频 isolate 的 `_pluginFfiOffThread` 做 save/loadPreset
  与临时文件 I/O，字节经 worker op 发布/存取基线。
- APO 中转孤儿回收迁入 worker（`apopublish` 后 30 分钟节流）；`onTransitSettled`
  在 worker 内补同步插件块。

### 3.5 pumpState 与镜像同步

- worker 在 `setParam`/`setParamStr`/`setBypass`/`syncMirrors` 成功后发送紧凑
  `pumpState` 事件：`channels.mode`/`channels.countMode`/`spatial.enable`/
  `spatial.binaural`/`spatial.output` + `bypass`。
- 音频 isolate 在 `onEvent` 中本地应用 `pumpState`，不转发主 isolate；泵在下一轮
  事件循环使用新值，最多滞后一个控制回执周期。
- 音频 isolate 仍在 `handleSetParam`/`handleSetParamStr`/`handleBypass` 回执后
  更新完整本地镜像，供桥启动回放与泵使用；worker 镜像由 `syncMirrors` 与增量
  op 保持一致。

### 3.6 剩余同步路径与边界

- 仍留在音频 isolate 的控制调用：
  - `applyEngineChannels` 的本地 `channels.count` setValue（泵内自动宽变化需要
    同步更新 `engineChCount`，仅在宽度变化时触发）；
  - VAIO 格式同步 500 ms 节流中的 `AuraDspLib.getInt('channels.count')` 与
    `AuraVaioBridge.syncFormatsDirect`（桥生命周期/格式同步，按 S3-A1 范围保留）；
  - 桥 `start/stop/detect/status/viz_read` 与 `replaySession`（S3-A1 明确保留在
    音频 isolate；S3-A2 再评估）；
  - `_slotLoadAsync`/`_slotUnloadAsync` 的引擎异步任务轮询（本身异步，不阻塞
    事件循环）；`syncPluginMirrorToLocal` 的状态读取/通道/阶段/旁路设置已改走
    worker op。
- 未做真机验证：原生 try_lock quarantine 在真实插件卸载持锁时的 stop 时序；
  APO/ASIO 共享块与遥测在真实 APO/DAW 会话中的端到端表现；G2 10 s 重脚本连续
  拖动真机复测（本轮只跑本机单测/原生测试/性能报告 smoke）。
- 2026-12-25 补记：G2 编译窗口 3A 已由 owner 机器真机测量通过（见
  [残留项目单](../../40-回顾/残留项目单-2026-12-19.md) 2026-12-25 回写）；另一次
  heavy 应用后继续拖到编译结束后的 128 ms 停顿不在编译窗口内，作为独立观察保留。
- 2026-12-25 补记：Phase 3（`3718426d`）已把 `replaySession` 与 ASIO/VAIO
  `detect()` 迁到控制 worker、VAIO `syncFormatsDirect` 迁专用 COM worker；
  其余同步路径逐项处置见
  [Phase 3 实施记录](泵isolate同步阻塞残余-Phase3实施-2026-12-25.md) §3.4。

## 4. 验证记录

- `flutter analyze --no-pub`：0 issue。
- `audio_control_worker_test.dart`：9 项 PASS（含真实引擎 setParam/setParamStr/
  getParams/hrtf/enginevalues、真实 VAIO/VM 桥 DLL、并发串行、退出重启、
  新 op 集、pumpState 事件、onStarted 重启回调、启动失败/关闭回执）。
- `bridge_plugin_worker_test.dart`：4 项 PASS。
- 定向回归 358 项 PASS：`plugin_manager_test`、`plugin_probe_expand_test`、
  `plugin_restore_trust_test`、`app1_slot_wasapi_test`、`ui_event_dedup_test`、
  `config_and_presets_test`、`review_r7_r8_guards_test`、`app1_gen_guard_test`、
  `bridge_replay_test`、`plugin_editor_actions_test`、`apo_file_effect_cache_test`、
  `apo_multi_endpoint_test`、`apo_plugin_publisher_test`、
  `asio_params_payload_size_test`、`asio_string_slots_test`、
  `asio_virtual_channels_test`、`chcap_mode_matrix_test`、
  `hrtf_isolate_payload_test`、`stream_boundary_wiring_test`、
  `app1_connect_watchdog_test`、`liveprog_compile_worker_test`、
  `liveprog_compile_queue_test`、`liveprog_superseded_event_test`。
- `wasapi_pump_stats_test.dart` PASS；`smoke_ui_perf_report.py` PASS。
- 原生：`bridge_control_lock_test`（calls=1600 overlap=0）、`vaio_geometry_test`
  （21 checks 0 failures）、`silence_gate_test`、`rt_drain_test`、
  `vm_parallel_test` 全 PASS。

## 5. 回退

- 控制 worker 与原生桥控制锁可分别回退：回退 `71a7ddb0` 可恢复音频 isolate
  同步控制路径；回退 `2812db46` 可恢复桥插件同步路径与原生 stop 行为。
- APO/ASIO 发布者迁移（`eff07e62` + `1cf27cc5`）依赖独立库抽取；回退时需同时
  回退两提交，避免 `part`/独立库混用。
- 每个阶段独立提交，未 push、未开 PR。
