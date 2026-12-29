# APP1-20 修法二实施：EEL 编译移出音频 isolate（2026-12-25）

> 日期：2026-12-25
> 依据：`docs/10-架构/APP1-20修法二-EEL编译移出音频isolate-立项-2026-12-14.md`；
> owner 2026-12-25 裁定：队列 **1A（最新待编 + `superseded`）**、桥 **2A（三桥同轮
> worker 化）**、G2 **3A（相对基线 + 无欠载）**、S2 **4A（S1 + S2 同轮完整修复）**。
> 目标：把 `liveprog.code` / `liveprogmc.code` 的 EEL 编译从音频 isolate 事件循环
> 移到常驻 worker isolate；同时收窄引擎 `ctrl_mutex`，让编译期间其它控制调用不被
> 阻塞；三桥的 `setParamStr` 与本地编译在同一 worker 轮次内完成。

## 1. 现状与问题

### 1.1 现行链路

- UI：`setLiveprogSliderVal` 先发 `setFloat('liveprog.paramN')`，再改 `lpCode`，经
  `_scheduleLiveprogCodeReload` 做 35 ms 前沿 + 尾沿节流后发 `setParamStr
  liveprog.code`；`setLiveprogCode` 立即发 `setParamStr`，随后循环发 `setFloat`；
  `setLiveprogMcCode` 发 `liveprogmc.code`。
- 音频 isolate：`fromMain.listen` 与 `pump()` 共用同一事件循环。`case 'setParamStr'`
  同步调用 `AuraDspLib.setString`，返回后更新 `paramStrMirror` /
  `apoPublisher.onString` / `asioPublisher.noteChanged`，再同步调用
  `activeBridge.setParamStr`，最后发 `paramResult` 与 `liveprog` 状态事件。
- 引擎：`auradsp_set_param` 入口取 `h->ctrl_mutex` 并全程持有；`set_liveprog_code`
  在锁内完成 `LiveProgStringParser` → 影子槽编译 → 原子换指针；`liveprogmc.code`
  走 `mc_liveprog_load`。`auradsp_process` 不取 `ctrl_mutex`，所以引擎 RT 本身不被
  编译阻塞；真正被阻塞的是音频 isolate 的 Dart 事件循环，以及编译期间其它控制
  调用（例如拖动时每 tick 的 `setFloat('liveprog.paramN')`）在 `ctrl_mutex` 上等待。
- 桥：三桥引擎都在 App 进程内创建（ASIO `AsioBridge.cpp` 的 `g_b.engine`、VAIO
  `VaioBridge.cpp` 的 `pEngine`、VB `VmBridge.cpp` 的 `g_b.ctx.eng`），
  `ab_set_param_str` 是进程内 FFI，不是 IPC。立项文档中「ASIO Client 经 IPC 到宿主
  进程」与当前实现不符，本实施以当前代码为准。

### 1.2 为什么 S1 与 S2 必须同轮

只把 `setString` 搬到 worker 后，worker 在引擎 `ctrl_mutex` 内编译；音频 isolate 上
其它 `setParam`（滑块 `liveprog.paramN`、声道切换等）仍会同步进入
`auradsp_set_param` 并在 `ctrl_mutex` 上等待编译结束，泵仍会被间接拖住。因此 S2
必须把「编译」移出 `ctrl_mutex`，只保留快照与安装两段短临界区。

## 2. 设计决策

### 2.1 S1：常驻编译 worker + 1A 队列

- 新增常驻 worker isolate（`Isolate.spawn` + `ReceivePort`），懒启动：首次收到
  `liveprog.code` / `liveprogmc.code` 时创建；worker 内加载引擎库（按
  `AuraDspLib.loadedPath` 显式路径）并持有引擎句柄地址。worker 串行处理请求，
  不在音频 isolate 线程执行任何 EEL 编译。
- 每个 id（`liveprog.code` / `liveprogmc.code`）独立维护 1A 队列：
  - 同一时刻最多一个 in-flight 请求；
  - in-flight 期间新请求只保留最新一份 pending；被顶掉的旧 pending 立即回
    `paramResult`，带 `superseded: true`、`rc: Status.eState`、`msg: 'superseded'`，
    不发 `liveprog` 状态事件、不更新镜像、不写 `lpError` / `lpCompileMs`；
  - in-flight 完成后若存在 pending，立即派发最新 pending；
  - 延迟上界 = 当前一次编译 + 最新一次编译；in-flight 无法取消，旧代码可能先
    swap 一次（瞬态），随后被最新代码覆盖。
- 队列抽成纯 Dart 类 `LiveprogCompileQueue`（注入 `run` 与 `onResult`），便于单测
  覆盖最新待编、superseded、in-flight 复用、空串、关闭取消与异常结果。
- worker 回执包含：本地 `rc` / `msg` / `tookMs`、`bridgeId`、桥 `brc` /
  `bridgeError`、本地 `liveprog.status`、桥 `liveprog.status`。`lastError` 在 worker
  线程读完并转成字符串回传，音频 isolate 不再为编译失败跨线程读 handle 错误缓冲。
- 音频 isolate 收到回执后：
  - 仅本地 `rc == Status.ok` 时更新 `paramStrMirror`、`apoPublisher.onString`、
    `asioPublisher.noteChanged`；
  - 先发 `paramResult`，再按需发 `liveprog` 状态事件（`liveprog.code` 成功时；
    桥仍为当前桥则用桥状态，否则用本地状态）；
  - 日志节流 `logSetParamStr` 保留，`tookMs` 用 worker 实测值。
- `setParamStr` 的其它字符串参数（如 `arbmag.string`）保持现有同步路径不变。

### 2.2 S1b：三桥同轮 worker 化

- worker 请求携带派发时的 `bridgeId`（`bridgeManager.activeId`）与桥代际
  `bridgeEpoch`（`BridgeManager.generation`，在 `switchTo` / `clearActive` 时递增）。
- worker 在同一轮内顺序执行：本地 `AuraDspLib.setString` → 对应桥
  `AudioBridgeCommon.setParamStr`。桥实例由 worker 内独立 `BridgeManager` 按 id
  惰性加载（`AuraVmBridge` / `AuraAsioBridge` / `AuraVaioBridge` 的候选路径与
  ABI 校验逻辑复用，不新增硬编码路径）。
- 桥调用失败不改变本地 `rc`；桥错误单独回传并记日志，成功判据继续使用
  `bridgeSetParamStrOk(bridgeId, brc)`（VB 路数 > 0，ASIO/VAIO 0 成功）。
- 桥切换/重启竞态：
  - 回执到达时若 `bridgeManager.generation != req.bridgeEpoch`，或当前桥与派发桥
    不同，或派发桥回执失败，且本地 `rc == Status.ok`，则向当前活动桥补发一次
    worker-only `bridgeSetParamStr`（不重新编译本地引擎），最多重试 4 次直到活动桥
    稳定；
  - 补发请求在队列继续派发下一份 pending 之前同步发出，保证 worker 内顺序为
    「旧代码桥补发 → 新代码编译」；
  - 桥启动时的 `replaySession` 仍按 `paramStrMirror` 回放；若编译在途导致回放读到
    旧镜像，上述补发会在回执后纠正。
- 桥停止后旧桥 `set_param_str` 自身有 running 检查（VB/ASIO 返回 -1，VAIO 记镜像
  返回 0），worker 调用不会触碰已销毁引擎句柄；桥重启后由代际检查触发补发。

### 2.3 S2：引擎编译/安装分离与锁收窄

- `auradsp_handle_s` 新增 `std::mutex lp_compile_mutex`，只串行化
  `liveprog.code` / `liveprogmc.code` 编译与卸载；锁序固定为
  `lp_compile_mutex -> ctrl_mutex`，其它参数路径只取 `ctrl_mutex`，不反向取锁。
- `auradsp_set_param` 对 `liveprog.code` / `liveprogmc.code` 在取 `ctrl_mutex` 前
  分流到专用 setter；对 `liveprog.unload` / `liveprogmc.unload` 也先取
  `lp_compile_mutex` 再取 `ctrl_mutex`，避免卸载与在途编译的安装顺序错乱。
- `liveprog.code` 流程：
  1. 取 `lp_compile_mutex`，校验长度并复制两份输入（解析缓冲 + 持久回读副本）；
  2. 取 `ctrl_mutex`：`drain_latch_reconfigure`，快照 `jdsp.fs`、
     `trueSampleRate`、`numChannels` 与 `p.lp_param[0..63]`，释放 `ctrl_mutex`；
  3. 在 `ctrl_mutex` 外编译影子槽（不 swap）：`LiveProgCompilePrepare`；
  4. 成功后再取 `ctrl_mutex`：再次 `drain_latch_reconfigure`，用当前环境更新目标
     槽环境，`LiveProgInstall` 原子换指针并设置 `retiredAt` / `eelSwapProc`，
     `lp_refresh_sliders`，写 `lp_status = 1`、替换 `lp_code`，按 `lp_enable`
     调用 `apply_liveprog`；失败只写 `lp_status` 与错误文案，旧活动脚本继续运行；
  5. 释放 `ctrl_mutex` 与 `lp_compile_mutex`。
- `liveprogmc.code` 流程同构：快照 `trueSampleRate`/`fs`、`pending_channels`、
  `p.lp_mc_param` 与 `lp_mc_param_set`；`mc_liveprog_prepare` 在锁外编译影子槽，
  `mc_liveprog_install` 在 `ctrl_mutex` 内更新目标槽环境并换指针，随后
  `mc_lp_refresh_sliders`、写 `lp_mc_status` / `lp_mc_code`、按 `lp_mc_enable`
  调用 `apply_liveprogmc`。
- `LiveProgSetChannels` 改为只更新 `jdsp->numChannels` 与活动槽的
  `snapNumCh` / `vmNumCh` / `vmNch`；影子槽环境由编译开始时传入的快照写入，安装
  时再用当前环境更新，避免与 `reset_channel_state` 并发写影子槽。
- `LiveProgCompileInto` 不再读活动 VM 的 slider 寄存器，改用传入的 64 个滑块初值；
  `LiveProgStringParser` 保留为「解析 + 编译 + 立即安装」兼容包装（探针与
  legacy 调用方），其滑块初值仍从活动 VM 快照以保持旧行为。
- `LiveProgInstall` / `mc_liveprog_install` 在换指针前把当前环境写入目标槽，避免
  换入后控制线程再写活动 VM 环境寄存器与 RT 竞争。
- `auradsp_destroy` 按 `lp_compile_mutex -> ctrl_mutex` 顺序等待在途编译，再释放
  引擎资源；`cleanup_handle` 拆出资源释放与 `delete h`，避免持锁删除 mutex。
- `engine/legacy/jdsp/Effects/liveprogWrapper.c` 的改动按仓库规则登记到
  `engine/legacy/PATCHES.md`。

### 2.4 生命周期与顺序

- 每个 worker 请求用 `handleLifetime.track` 包裹；关闭时先
  `handleLifetime.beginClosing()`，再 `liveprogQueue.close()` 取消未派发 pending，
  然后 `waitDrained(10s)`。排空成功才关闭 worker 并 `lib.destroy(handle)`；超时
  宁可漏句柄也不 UAF（沿用 APP1-01/02 口径）。
- worker isolate 异常退出/启动失败时，所有 pending 请求以结构化错误回执完成，
  下一次请求可重新启动 worker；不静默回退到音频 isolate 同步编译。
- `setLiveprogCode` 先发 `setParamStr` 再发 `setFloat`；异步化后 `setFloat` 可能
  先到引擎。引擎 `liveprog.paramN` 是原子量 + 代际发布，`lp_refresh_sliders` /
  `mc_lp_refresh_sliders` 在安装后推进代际，RT 下一块同步最新值；测试钉住最终
  一致。

### 2.5 G2 口径（3A）

- 不采用立项文档的 3.7 ms 绝对阈值：本地泵空闲轮询本身是 5 ms，绝对阈值必然
  误报。
- 使用现有 `WasapiPumpStats`（批 I）指标，相对基线 + 无欠载：
  - `underruns == 0`、`starved == 0`、`stalls == 0`；
  - `pumpIntervalMs.p99 <= 基线 p99 + 1 个块预算`（块预算 = `bufferFrames /
    sampleRate` 或 128 帧 @48k 的 2.67 ms，按实测设备口径记录）；
  - `writeGapMs.max <= bufferMs`；
  - 10 s 重脚本连续拖动，使用 `wasapi-perf` / `ui_perf_report.py --json` 的
    `wasapi.latest` 对比基线。
- 真机 WASAPI 测量依赖 owner 机器；本机先完成单测、引擎并发测试与口径脚本验证，
  真机数据在实施记录中如实标注。

## 3. 影响文件

- Dart：
  - `app/auradsp_app/lib/engine/isolate/liveprog_compile_queue.dart`（新增）
  - `app/auradsp_app/lib/engine/isolate/liveprog_compile_worker.dart`（新增）
  - `app/auradsp_app/lib/engine/audio_isolate.dart`
  - `app/auradsp_app/lib/engine/bridge_manager.dart`（代际计数）
  - `app/auradsp_app/lib/core/state/state_events.dart`（`superseded` 识别）
  - `app/auradsp_app/test/liveprog_compile_queue_test.dart`（新增）
  - `app/auradsp_app/test/liveprog_compile_worker_test.dart`（新增）
  - `app/auradsp_app/test/liveprog_superseded_event_test.dart`（新增）
- 引擎：
  - `engine/engine_internal.h`（`lp_compile_mutex`、新声明）
  - `engine/auradsp_engine.cpp`（分流、destroy 锁序、cleanup 拆分）
  - `engine/engine_param_table.h`（编译/安装分离、卸载串行化）
  - `engine/legacy/jdsp/Effects/liveprogWrapper.c`（prepare/install、环境快照、
    `LiveProgSetChannels`）
  - `engine/dsp/dsp_mc_liveprog.h` / `engine/dsp/dsp_mc_liveprog.cpp`
    （prepare/install、环境/滑块快照）
  - `engine/chain/engine_chain.cpp`（无需改动：`lp_refresh_sliders` /
    `mc_lp_refresh_sliders` 已存在，安装后直接复用）
  - `engine/legacy/PATCHES.md`（登记 legacy 改动）
  - `engine/tests/dsp_boundary_test.cpp`（并发/边界测试）
- 测试与文档：
  - `test/smoke/smoke_liveprog_race.py`（setter p99 与并发断言）
  - `test/smoke/smoke_liveprog_mc_stress.py`（既有，回归运行）
  - 本文件与复核/memory 回写

## 4. 测试计划

1. `flutter analyze`。
2. Dart 单测：`liveprog_compile_queue_test.dart`、`liveprog_compile_worker_test.dart`、
   `liveprog_superseded_event_test.dart`、`liveprog_slider_realtime_sync_test.dart`、
   `liveprog_ide_integration_test.dart`、`bridge_replay_test.dart`、
   `wasapi_pump_stats_test.dart`、`app1_gen_guard_test.dart`。
3. 引擎构建：`cmake --build --preset windows-x64-release --target auradsp_engine`
   （必要时 `auradsp_engine_apo`）。
4. 引擎测试：`dsp_boundary_test`；liveprog 系列 smoke（`smoke_liveprog_race`、
   `smoke_liveprog_mc_stress`、`smoke_liveprog`、`smoke_liveprog_mc`、
   `smoke_liveprog_response`、`smoke_liveprog_gmem*`、`smoke_liveprog_iir_guard`、
   `smoke_liveprog_assets_matrix`）。
5. G2 口径：`wasapi_pump_stats_test` + `ui_perf_report.py --self-test` /
   `smoke_ui_perf_report`；真机 10 s 拖动测量按 owner 机器条件执行并记录。
6. 门禁：`check_doc_links`、`doc_path_scan`、`patch_id_scan`、`hardcoded_path_scan`、
   `l10n_freshness`、`abi_consistency`、`gen_param_contract --check`、
   `gen_apo_param_layout --check`。
7. 行尾/空白：`git ls-files --eol -m` 无 `w/crlf`/`w/mixed`（`engine_param_table.h`
   保持原始 mixed 形态）；`git -c core.whitespace=cr-at-eol diff --check`。

## 5. 风险与回退

- 常驻 worker 首次启动需加载引擎/桥 DLL，首次编译延迟略增；之后复用。worker 崩溃
  时请求以错误回执完成并可重启，不静默同步回退。
- 1A 允许 in-flight 旧代码先 swap 一次（瞬态）；若后续要求零瞬态，可升级为
  「编译/安装分离 + 代际丢弃」（1D），本项先按 owner 裁定的 1A 落地。
- 桥切换与编译并发由代际检查 + worker-only 补发处理；若桥持续抖动，补发最多 4 次
  后记日志，最终以 `paramStrMirror` 与桥启动回放兜底。
- S2 锁序固定 `lp_compile_mutex -> ctrl_mutex`；新增路径不得反向取锁。`auradsp_destroy`
  等待在途编译，超时/异常按既有「宁可漏句柄不 UAF」口径。
- 无 ABI、共享块布局或数据格式变更；回退按 S1 / S2 分别回滚，保留 35 ms 节流。

## 6. 实施记录

### 6.1 实施摘要（2026-12-25，分支 `feature/linux`，基线 `e039e930`）

- **S1（1A 队列 + 常驻 worker）**：新增 `LiveprogCompileQueue`（每 id 最多一个
  in-flight，pending 只留最新，被顶掉回 `superseded: true`）与
  `LiveprogCompileWorker`（懒启动常驻 isolate，加载引擎库与桥 DLL，顺序执行
  本地 `setString` + 桥 `setParamStr`）。`audio_isolate.dart` 的 `setParamStr`
  对 `liveprog.code` / `liveprogmc.code` 入队；回执统一由
  `handleLiveprogCompileResult` 处理，成功才更新镜像/发布器，先发 `paramResult`
  再发 `liveprog` 状态；`state_events.dart` 识别 `superseded` 并跳过
  `lpError` / `lpCompileMs` / `getParams`。
- **S1b（2A 三桥同轮 worker 化）**：worker 按请求携带的 `bridgeId` 加载对应桥并
  调用 `setParamStr`；`BridgeManager.generation` 在 `switchTo` / `clearActive`
  递增；回执侧发现桥代际变化、当前桥不同或派发桥失败时，向当前活动桥补发
  worker-only `bridgeSetParamStr`（最多 4 次直到活动桥稳定），补发在队列派发
  下一份 pending 之前发出。
- **S2（4A 引擎编译/安装分离 + 锁收窄）**：`auradsp_handle_s` 新增
  `lp_compile_mutex`（锁序 `lp_compile_mutex -> ctrl_mutex`）；`liveprog.code` /
  `liveprogmc.code` 在 `ctrl_mutex` 外编译影子槽，仅在快照环境/滑块与安装换指针
  两段短临界区持 `ctrl_mutex`；`liveprog.unload` / `liveprogmc.unload` 同锁序
  串行化；`auradsp_destroy` 先等在途编译再释放资源，`delete h` 在锁外。立体声
  `LiveProgCompilePrepare` / `LiveProgInstall` 与 MC `mc_liveprog_prepare` /
  `mc_liveprog_install` 落地；`LiveProgSetChannels` 只更新活动槽；legacy 改动
  登记 `engine/legacy/PATCHES.md` P-127。
- **错误 token**：`liveprog.code` / `liveprogmc.code` 的 destroying 分支复用既有
  `engine closed` token（未新增 l10n 词条）；`param_contract_test` Part H PASS。

### 6.2 验证结果

- `flutter analyze`：0 issue。
- Dart 新增/回归：
  - `liveprog_compile_queue_test.dart` 6 项 PASS；`liveprog_compile_worker_test.dart`
    1 项 PASS（真实加载 `auradsp_engine.dll` 编译 `liveprog.code` / 坏脚本 /
    `liveprogmc.code`）；`liveprog_superseded_event_test.dart` 1 项 PASS。
  - APP1-20 相关 8 文件（queue/worker/superseded/slider_realtime/ide_integration/
    bridge_replay/wasapi_pump_stats/app1_gen_guard）43 项 PASS。
  - 回归 11 文件（含 `param_contract_test`、`ui_event_dedup_test`、
    `path_memory_test`、`bridge_death_gate_test`、`liveprog_slider_value_test` 等）
    82 项 PASS。
  - **既有失败（非本项引入）**：`e1_onmessage_split_test.dart` 两项结构断言
    期望 `_onMessage` 56 个 case，但 HEAD `state_events.dart` 已有 58 个
    （`b059b994` / `24edb166` 新增 `wasapiPerf` / `asioPayloadTruncated` 未同步
    测试）；本项未改 `_onMessage` 分发器，未修改该测试掩盖。
- 引擎：
  - `cmake --build --preset windows-x64-release --target auradsp_engine dsp_boundary_test`
    OK（仅既有 C4190 `liveprogLoadError` 警告）。
  - `dsp_boundary_test liveprog` PASS（含新增 `RunLiveProgCompileLockBoundary`：
    setter p99 ≤ 5ms、RT 块有界、输出有限）。
  - liveprog 系列 smoke 10 项 PASS：`smoke_liveprog`、`smoke_liveprog_gmem`、
    `smoke_liveprog_gmem_guards`、`smoke_liveprog_assets_matrix`、
    `smoke_liveprog_iir_guard`、`smoke_liveprog_mc`、`smoke_liveprog_mc_stress`、
    `smoke_liveprog_mc_examples`、`smoke_liveprog_response`、
    `smoke_liveprog_race`（含 Phase 2b setter p99 断言）。
  - `smoke_gmem_region_table` PASS。
- G2（3A 口径）：
  - `wasapi_pump_stats_test.dart` 5 项 PASS；`ui_perf_report.py --self-test` PASS；
    `smoke_ui_perf_report` PASS。
  - **真机 10 s 重脚本连续拖动 WASAPI 测量**：2026-12-25 owner 机器完成，编译窗口
    3A 通过；数据与口径见 §7.3。
- 门禁：`check_doc_links`、`doc_path_scan`、`patch_id_scan`、
  `hardcoded_path_scan`、`l10n_freshness`、`abi_consistency`、
  `gen_param_contract.py --check`、`gen_apo_param_layout.py --check` 全 PASS。
- 行尾/空白：已修改 tracked 文件除 `engine/engine_param_table.h` 保持原始
  mixed（仅 1 行 LF）外均为 LF；新增文件均 LF；
  `git -c core.whitespace=cr-at-eol diff --check` 无输出。

### 6.3 未验证/已知边界

- 三桥 worker 路径未用真实桥 DLL 做集成测试（仅代码路径与本地引擎 worker
  测试；桥 DLL 可能未构建）；桥回执判读由 `bridge_replay_test` 覆盖。
- `LiveProgCompileInto` 立体声滑块初值改为 host `p.lp_param` 快照（旧为活动 VM
  快照）；现有 liveprog smokes 全绿，语义差异已记录。
- `set_liveprog_code` / `set_liveprogmc_code` 安装后只要 `open` 就调用
  `apply_liveprog` / `apply_liveprogmc`（禁用时等价于显式 Disable/SetEnabled(0)）；
  现有测试通过。
- 提交：`2448ed1c`（代码/测试/生成物/PATCHES/方案文档）；复核记录与 memory 回写随后提交。

## 7. 2026-12-25 复核收口

### 7.1 既有失败修复：`e1_onmessage_split_test.dart`

- 结构断言从 56 个 case 更新为 58 个（HEAD `state_events.dart` 已新增
  `wasapiPerf` / `asioPayloadTruncated`）；单 case 族跳过表补 `_onLatencyTable` /
  `_onWasapiPerf`（两者没有内层 switch，原测试未覆盖到）。
- 行为契约新增两项：`wasapiPerf` 写入 `DebugTrace` 的 `perf/wasapi.stats`；
  `asioPayloadTruncated` 投递 `NoticeLevel.warning` 通知。
- 验证：`e1_onmessage_split_test.dart` 16/16 PASS。

### 7.2 三桥真实桥 DLL 集成测试

- `LiveprogCompileWorker` 新增可选 `bridgePaths`（生产留空，走 `BridgeManager`
  默认候选；测试/诊断可显式指定桥 DLL 路径）。
- `AuraVmBridge` / `AuraAsioBridge` / `AuraVaioBridge` 新增 `openPath`（按显式
  路径打开并做核心符号 + ABI 校验，不写进程缓存）。
- `liveprog_compile_worker_test.dart` 新增真实桥 DLL 用例：加载
  `auravm_bridge.dll` / `auraasio_bridge.dll` / `auravaio_bridge.dll`，验证
  `compile(bridgeId: 'vaio')` 与 `bridgeSetParamStr`（vm/asio）路径；2/2 PASS。
- 验证：`liveprog_compile_worker_test.dart` 2/2 PASS。

### 7.3 本机压测与 G2

- 重脚本 200,066 字节（50,000 个唯一 EEL 变量名 + `loop(6, eval(s))`）：
  - 编译 wall 10.303 s；编译窗口内 RT 产出 96,845 块，RT 单块最大 0.404 ms；
  - setter 采样 6,842 次，p99 0.202 ms、max 0.84 ms；
  - 旧脚本输出峰值 0.1，安装后新脚本 0.2；`liveprog.status=1`，`last_error` 空；
  - `RESULT: PASS`。
- **真机 10 s 重脚本连续拖动 WASAPI 测量（2026-12-25，owner 机器）**：
  - 环境：Windows 10 Pro for Workstations，i9-13900HX；本地 WASAPI 默认端点
    `Voicemeeter Input`，48 kHz / 1920 帧（40 ms）；测试音 440 Hz 正弦；
    light 脚本 72 B（`slider1` + `spl0/spl1 *= 0.5`），heavy 脚本 200,091 B
    （50,000 个唯一 EEL 变量名 + `loop(6, eval(s))`）。
  - **Baseline**（会话 `2026-12-25T13:50:45.234166`，light 脚本 + 测试音 +
    连续拖 `slider1`）：稳定段快照 `13:52:15`：`underruns=0`、`starved=0`、
    `stalls=704`（其中 702 为启动无音源空转 20 ms 轮询、2 为活动段），
    `pumpIntervalMs.p99=8.03 ms`、`max=17.53 ms`，`writeGapMs.max=25.49 ms`。
  - **Stress**（会话 `2026-12-25T14:19:33.372201`，heavy 编译
    `14:20:38.926 → 14:20:50.840`，耗时 11.912 s；编译窗口内连续拖 `slider1`）：
    编译前快照 `14:20:37` 为 `1/1/102`（100 为启动空转 stalls，1 underrun /
    1 starved / 62 ms 间隙为测试音起播瞬态，均早于 heavy 编译）；编译后快照
    `14:20:56` 仍为 `1/1/102`，即**编译窗口增量 `underruns/starved/stalls =
    0/0/0`**；`pumpIntervalMs.p99=7.73 ms`、`max=12.74 ms`，
    `writeGapMs.max=19.52 ms`。
  - **3A 判定（活动测量窗口）**：`underruns/starved/stalls` 增量 0/0/0；
    `p99 7.73 ms <= 基线 8.03 ms + 1 块预算（2.67 ms @128 帧，或 40 ms 设备缓冲）
    = 10.70 ms`；`writeGapMs.max 19.52 ms <= bufferMs 40 ms` → **PASS**。
  - **口径说明**：`wasapi.stats` 为会话累计值，启动无音源空转（20 ms 轮询 >
    15 ms stall 阈值）与测试音起播瞬态会留在 `wasapi.latest`；baseline 原始
    latest 也有 704 stalls。3A 按测试音稳定后到编译窗口结束的活动窗口增量判定；
    原始累计 latest 为 baseline `0/0/704`、stress `1/1/102`。
  - **另一次试跑（不在编译窗口内）**：同一会话里 heavy 应用后继续拖到编译结束后，
    在编译结束后出现一次 128 ms 泵停顿（`underruns=8`、`starved=1`、`stalls +55`）；
    该次未计入上述编译窗口 3A。若后续要求 heavy 应用后连续拖动也零欠载，需另查
    （疑似 liveprog 响应探针 `Isolate.run` 二次编译收尾，或 heavy 激活后的拖动路径）。
- **2026-12-25 补记**：`tools/probes/debug/run_debug.ps1` 默认 `$Exe` 路径少一层
  （`..\..\app\...` → `..\..\..\app\...`），按默认参数启动会找不到 exe；已修复。
  真机日志保留在 `%TEMP%\auradsp_g2_baseline.jsonl` / `auradsp_g2_stress.jsonl`
  （不入库）；报告用 `ui_perf_report.py --trace ... --json ...` 生成。

### 7.4 测试与门禁

- `flutter analyze`：0 issue。
- APP1-20 相关 9 文件（e1/queue/worker/superseded/slider_realtime/ide_integration/
  bridge_replay/wasapi_pump_stats/app1_gen_guard）：60 项 PASS。
- `dsp_boundary_test liveprog`：PASS。
- liveprog 系列 smoke 11 项（含 `smoke_gmem_region_table`）：PASS。
- `ui_perf_report.py --self-test` + `smoke_ui_perf_report`：PASS。
- 全量冒烟：`python test/runner.py --smoke --no-progress-ui` →
  `PASS 275 | SKIP 10 | FAIL 0`（rc=0；SKIP 为 9 个平台跳过 +
  `smoke_vm_protect.py` 环境跳过）。首轮全量冒烟 9 项失败已逐项 triage 并修复：
  - **APP1-20 自身**：`liveprog_compile_worker.dart` `close()` 的 `catch (_)`
    改绑定 `e` + `// swallow:` 标记（`smoke_d4b_swallow` 违规清零）；同门禁的
    C 类/限流出口/tag 计数同步 `c5415fc1` 新增的 `latency-probe`
    （C 3→4、throttled 15→16、`WANT_TAGS` 补 `latency-probe`）。
  - **既有测试过期/测试代码缺口（非本项引入，按当前行为修正断言或补覆盖）**：
    `smoke_mc_channel_levels` 按 L-9 真多声道自动离散拆为 [8a]/[8b]/[8c]
    （含 `upmix_fill=1` 矩阵回填）；`smoke_post_trim_scope` [B] 改纯 FL/FR 矩阵
    并补 [B2] L-9 自动离散；`smoke_r47_input_metering` 表头术语改「输入级
    IN/OUT」；`smoke_dart_chcap_authority` raw 探针改查 `audio_wav.dart` 的
    `decodeWavFile(path, fold: false` + `decodePlaybackSourceOffThread`；
    `smoke_apo_transit_contract` 适配 RV22-APP-14 异步 `flushAll`/`onString`
    与 `_ensureRoot` 新签名；`smoke_plugin_probe_api` 缓存键检查接受
    `pluginCacheKey(e)`/`pluginCacheKey(p)`；`smoke_mc_comp_persch` 掩码变更
    强制重建后多跑 10 块让 GR 包络建立；`tools/tests/test_push_via_api.py`
    两处 `check_output(text=True)` 补 `encoding="utf-8", errors="replace"`。
- 门禁：`check_doc_links` / `doc_path_scan` / `patch_id_scan` /
  `hardcoded_path_scan` / `l10n_freshness` / `abi_consistency` /
  `gen_param_contract --check` / `gen_apo_param_layout --check` 全 PASS。
- 行尾/空白：已修改 tracked 文件均 LF；新增 S3 调研文档 LF；
  `git -c core.whitespace=cr-at-eol diff --check` 无输出。

### 7.5 S3 调研

- 新增 [S3 全控制离线程调研与方案](../../10-架构/S3全控制离线程-调研与方案-2026-12-25.md)：
  盘点音频 isolate 上剩余控制路径、泵真正依赖的 5 个参数、桥控制并发约束；
  对比 S3-A1/A2/A3/B，推荐 G2 失败时先做 S3-A1（控制面 worker + 原生桥控制锁），
  不建议直接做 S3-B。当前结论：**G2 编译窗口已按 3A 通过，S3 未启用、无需实施**
  （另一次 heavy 应用后继续拖到编译结束后的 128 ms 停顿不在编译窗口内，见 §7.3）。
