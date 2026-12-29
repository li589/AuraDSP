# 泵 isolate 同步阻塞残余 Phase 1 复核记录（2026-12-25）

> 日期：2026-12-25
> 复核范围：Phase 1 提交 `71a7ddb0`..`8082a330`（S3-A1 控制面 worker、原生桥
> 控制锁、APP1-70 桥插件 worker/超时/quarantine、APO/ASIO 发布者与遥测迁移、
> pumpState 同步、控制 worker 重启恢复）。
> 依据：[Phase 1 实施记录](../90-归档/20-执行/泵isolate同步阻塞残余-Phase1实施-2026-12-25.md)、
> [泵 isolate 同步阻塞残余立项](../10-架构/泵isolate同步阻塞残余-立项-2026-12-25.md)。

## 1. 复核结论

Phase 1 复核通过，未发现阻断性缺陷；控制面 worker、原生桥控制锁、桥插件
worker 与 APO/ASIO 发布者迁移的边界与立项口径一致。Phase 2a/2b/2c 可在该
基础上继续推进。

## 2. 复核要点

### 2.1 控制面 worker 生命周期

- `AudioControlWorker._request` 先 `_ensureStarted`，再按递增 `reqId` 发送；
  worker 串行处理并回执；`_failAll` 在异常/退出时以结构化错误完成全部在途
  请求，下一次请求可重启 worker。
- `close()` 先标记 `_closed`、完成等待中的 ready、发送 `close` 后 kill isolate，
  并把在途请求以 `worker closed` 完成；音频 isolate 关闭路径先
  `beginClosing` + `waitDrained(10s)` 再 close，未发现 UAF 路径。
- `onStarted` 在首次启动与异常重启后触发；音频 isolate 在 APO/ASIO 激活时
  重新 `syncMirrors` 并重发 `apopublish`/`asioFlushAll`，重启恢复逻辑在位。

### 2.2 原生桥控制锁与 quarantine

- `aurabridge_impl.h` 的 `g_abControlMutex` 覆盖 `ab_start`/`ab_stop`/
  `ab_set_param`/`ab_set_param_str`/`ab_get_param`/`ab_get_param_str`/
  `ab_bypass`；`ab_status`/`ab_viz_read`/`ab_pcm_read`/`ab_test_*`/
  `ab_detect` 不取锁，RT 回调不取锁。
- VM `DestroyEngines` 用 `try_lock`，失败置 quarantine 返回 false；ASIO/VAIO
  stop 在控制锁被占时 `try_lock` 失败即 quarantine 返回失败；VAIO start 遇
  quarantine 返回 -7。`bridge_control_lock_test` 实测 calls=1600 overlap=0。
- 复核未发现锁进入 RT 回调或 stop 在持锁插件卸载时无限等待的路径。

### 2.3 APP1-70 桥插件 worker 与超时

- `BridgePluginWorker` 常驻 isolate，按 `reqId` 串行；`runBridgePluginOp` 统一
  5 s 超时：超时只标记槽/桥失败，不杀 worker、不重启桥；迟到回执经 `onLate`
  补发事件/更新镜像。
- `bridgePluginBusy` 按 `<bridgeId>:<slot>` 拒绝同槽并发 load/unload；卸载超时
  标记 `bridgePluginNeedsRestart`，后续操作直接报 `bridge needs restart`。
- 观察：若原生永不返回，`bridgePluginBusy` 会保持到迟到回执到达；这与立项
  「插件控制面保持 busy」一致，但 UI 需能提示用户切换输出/重启应用。

### 2.4 APO/ASIO 发布者与 pumpState

- 五个发布者/遥测对象迁入控制 worker；音频 isolate 保留本地镜像作为泵与桥
  回放真相，激活/重发前经 `syncMirrors` 全量同步。
- `pumpState` 事件只含 5 个泵参数 + bypass，由音频 isolate 本地应用，不转发
  主 isolate；其余 worker 事件经 `onEvent` 单一出口转发。
- APO 中转孤儿回收在 worker 内 30 分钟节流；`onTransitSettled` 补同步插件块。

### 2.5 剩余同步路径

- 按 Phase 1 实施记录 §3.6：`applyEngineChannels` 本地 `channels.count`
  setValue、VAIO 500 ms 格式同步中的 `getInt`/`syncFormatsDirect`、桥
  `start/stop/detect/status/viz_read` 与 `replaySession` 仍留在音频 isolate；
  属于 S3-A1 明确保留范围，未发现超出立项的同步阻塞回归。

## 3. 验证复核

- `flutter analyze --no-pub`：0 issue。
- 定向回归 402 项 PASS（含 `audio_control_worker_test` 9 项、
  `bridge_plugin_worker_test` 4 项、`linux_probe_worker_test` 5 项、
  `stream_boundary_wiring_test`、`system_monitor_test`、
  `config_and_presets_test`、`review_r7_r8_guards_test`、
  `app1_gen_guard_test`、`bridge_replay_test`、APO/ASIO 系列、liveprog 系列、
  `wasapi_pump_stats_test` 等）。
- 原生：`bridge_control_lock_test`（calls=1600 overlap=0）、
  `vaio_geometry_test`（21 checks 0 failures）、`silence_gate_test`、
  `rt_drain_test`（pass 10 fail 0）、`vm_parallel_test`（allOk true）PASS。
- `smoke_d4b_swallow.py` 31 checks PASS；`smoke_ui_perf_report.py` PASS；
  文档门禁全 PASS。

## 4. 未验证与后续

- 原生 try_lock quarantine 在真实插件卸载持锁时的 stop 时序尚未真机验证。
- APO/ASIO 共享块与遥测在真实 APO/DAW 会话中的端到端表现尚未真机验证。
- G2 编译窗口 3A 已通过（2026-12-25 owner 机器真机测量，见
  [残留项目单](../40-回顾/残留项目单-2026-12-19.md) 2026-12-25 回写）；另一次
  heavy 应用后继续拖到编译结束后的 128 ms 停顿不在编译窗口内，作为独立观察保留。
- APP1-55 原始表口径下仍有两项未离线程：桥启动 `replaySession` 数值/字符串回放
  仍在音频 isolate（仅 liveprog 编译已旁路）；ASIO/VAIO `detect()` 仍在音频
  isolate（含 `startAsioBridge` 零配置 detect）。Phase 1 实施记录 §3.6 将其
  登记为 S3-A1 保留范围，若按 APP1-55 表口径需后续 S3-A2 或补 worker op。
  - 2026-12-25 补记：Phase 3（`3718426d`）已把 `replaySession` 与 ASIO/VAIO
    `detect()` 迁到控制 worker，见 [Phase 3 实施记录](../90-归档/20-执行/泵isolate同步阻塞残余-Phase3实施-2026-12-25.md)。
- 上述项不阻断 Phase 2；Phase 2 实施见
  [Phase 2 实施记录](../90-归档/20-执行/泵isolate同步阻塞残余-Phase2实施-2026-12-25.md)。
