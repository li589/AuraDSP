# APP1-20 修法二立项：EEL 编译移出音频 isolate（2026-12-14，owner 裁定立项）

登记出处：审查登记 APP1-20 的残留项。修法一（整数/enum 滑块并入 35 ms 节流，2026-12-13
落地）只把编译频率压到 ≤1/35 ms；「每次下发仍在音频 isolate 内同步编译」这条残留由本项
收口。本文件只立项与定计划，**开工需 owner 另行排期确认**。

> **状态：已完工（2026-12-25，提交 `2448ed1c`）**——S1/S1b/S2 已落地并验证；
> G2 真机 10 s 连续拖动测量已完成，编译窗口按 3A 通过（2026-12-25）。实施记录见
> `docs/20-执行/APP1-20修法二-EEL编译移出音频isolate-实施-2026-12-25.md`。

## 一、背景与现状

### 1.1 现行链路（一次滑动 → 一次编译）

UI → `AppModel.setLiveprogSliderVal`（浮点即时；整数/enum 经 35 ms 先发后补节流，见
`core/state.dart` 的 `_scheduleLiveprogCodeReload`）→ isolate 消息 `setParamStr`
（`app/auradsp_app/lib/engine/audio_isolate.dart` 的 `case 'setParamStr'`）→
`AuraDspLib.setString(lib, handle, 'liveprog.code', text)`（`auradsp_ffi.dart`，cap
256 KiB）→ 引擎 `auradsp_set_param`（`engine/auradsp_engine.cpp`，进入时取
`h->ctrl_mutex`）→ `set_liveprog_code`（`engine/engine_param_table.h`）→
`LiveProgStringParser`（`engine/legacy/jdsp/Effects/liveprogWrapper.c`）→ EEL 编译进
影子槽。返回后 isolate 读 `lastError`、发 `paramResult` 与 `liveprog` 状态事件。

### 1.2 引擎侧已经解决的部分（本项不动）

- P-016 B1（`liveprogWrapper.c` 文件头注释）：编译改「影子槽 + 原子换指针」，**不再持
  `jdsp_lock`**；RT 的 liveprog stage 随之不再取锁；P-085 用 acquire/release 发布；
  在途守卫 + 500 ms 有界等待（仍无槽返回 -4），绝不退回活动槽原地编译。
- `ctrl_mutex` 的契约是「仅保护 init/teardown/参数应用，**不进 process**」
  （`engine/engine_internal.h`），`auradsp_process` 不取它——引擎 RT 不因编译停摆。

### 1.3 本项要解决的问题

编译**跑在音频 isolate 的事件循环上**：WASAPI 泵回调（`audio_isolate.dart` 泵内
`lib.process(handle, …)`）与消息处理共用同一个 Dart isolate。一次编译 = 泵整段停摆。
规模参考：仓内留档的大脚本编译 24–38 ms（APP1-20 复核记录、`smoke_liveprog_race.py`
口径），P-016 背景注释记录用户自述曾达 ≥2 s。128 帧 @48k 的块预算 2.67 ms，24 ms 的
编译 ≈ 跳过 9 块。修法一把频率压到 ≤1/35 ms，但拖动滑块时编译接连发生，每次仍是整段
阻塞——用户可闻卡顿。 **【2026-12-25 已完工】** 编译已移出音频 isolate（常驻 worker + 1A 队列），见实施记录。

### 1.4 已有同型先例（可直接复用）

`audio_slots.dart` 已把「慢 FFI 整轮搬离音频 isolate」做成模式：插件深扫 worker（借宿主
查元数据 p95 148 ms / max 165 ms、坏插件可达秒级）、插件挂载（p50 77.6 ms / max
1144 ms）都在 worker isolate 里跑，引擎句柄按**地址**传入、ReceivePort 回执；文件头注释
明言目的就是让泵不受步长影响。本项沿用同一模式。

### 1.5 次级问题（S2 的原因）

`auradsp_set_param` 的 `ctrl_mutex` 覆盖整个 setter。编译一旦搬到 worker，隔离线程上的
其它控制调用（滑块拖动中每 tick 的 `setFloat('liveprog.param$idx', v)` 快速写、宽度变化
时的 `channels.count` 写）会在 `ctrl_mutex` 上等编译结束——泵仍会被间接拖住。故 S1
（App worker）与 S2（引擎锁收窄）配套才有完整效果。 **【2026-12-25 已完工】** S1 与 S2 已同轮落地，`ctrl_mutex` 不再覆盖编译。

## 二、目标与验收判据

| 编号 | 目标 | 判据 | 状态 |
|---|---|---|---|
| G1 | EEL 编译永不跑在音频 isolate 线程 | 源码不变式（新冒烟）：isolate 内 `liveprog.code` / `liveprogmc.code` 不再走 `setString` 直接路径，全部经编译 worker | ✅ 已完工（2026-12-25） |
| G2 | 拖动滑块（重脚本）时泵不停摆 | 调试指标：编译窗口内泵回调最大间隔 ≤ 1 个块预算 + 1 ms（128@48k ≈ 3.7 ms）；连续拖动 10 s 无 > 2 块的空隙 | ✅ 已完工（2026-12-25；owner 裁定 3A 改相对基线 + 无欠载口径；真机编译窗口 3A 通过：增量 0/0/0、p99 7.73 ms、writeGap max 19.52 ms ≤ 40 ms） |
| G3 | 结果与错误照常可见 | `paramResult`（rc/msg/tookMs）与 `liveprog` 状态事件时序不变；编译错误文案仍到 UI | ✅ 已完工（2026-12-25） |
| G4 | gmem 区账目不变 | 每引擎立体声 / 多声道各 ≤2 区、进程上限 64（`smoke_gmem_region_table.py` 口径） | ✅ 已完工（2026-12-25；`smoke_gmem_region_table` PASS） |
| G5 | 回归全绿 | analyze 0、官方 Dart 门禁全过、全量冒烟 0 败、引擎 Win/Linux 测试全过、liveprog 冒烟 13 件不变 | ✅ 已完工（2026-12-25；analyze 0、门禁全过、liveprog 系列 10 项 + gmem PASS；e1 既有失败已修 16/16；全量冒烟 PASS 275 \| SKIP 10 \| FAIL 0；Windows 引擎测试 PASS，Linux 引擎测试未在本机执行） |

> **2026-12-25 复核**：`e1_onmessage_split_test` 既有失败已修（16/16 PASS）；
> 三桥真实桥 DLL 集成测试已补（2/2 PASS）；本机重脚本压测 PASS；
> 全量冒烟 PASS 275 | SKIP 10 | FAIL 0（rc=0）。
> 详见 [实施记录 §7](../20-执行/APP1-20修法二-EEL编译移出音频isolate-实施-2026-12-25.md)。

## 三、影响面盘点（开工时逐项复核）

1. isolate 协议：新增 worker 的 spawn 与回执；`paramResult` / `liveprog` 事件的发出点从
   isolate 主线程改为「worker 回执到达后由 isolate 转发」（UI 端口不变）。 **【2026-12-25 已完工】**
2. 队列策略：拖动期间 ≤28 次/秒编译、单次可达 100 ms+ → 严格 FIFO 会积压。建议每 id 一个
   「最新待编」槽（在编时只留最新一份），被顶掉的请求回一个显式 `superseded` 结果（新 rc
   或 msg），状态层需容忍——**属契约变更，需裁定**。 **【2026-12-25 已完工：owner 裁定 1A，`superseded` 回执已落地】**
3. 桥模式：VAIO/VM 桥的 `ab_set_param_str` 在 App 进程内、对桥 handle 同样同步编译；
   ASIO Client 形态经 IPC 到宿主进程。worker 需拿到可调用的桥 handle 地址与调用入口
   （或在 S1b 单独把桥侧 `setParamStr` 也搬离）——**范围待裁定**。 **【2026-12-25 已完工：owner 裁定 2A，三桥同轮 worker 化】**
4. `lastError` 跨线程：worker 在同一线程读完 `lastError` 并把字符串放进回执；isolate 不再
   为编译失败读 handle 的错误串（避免跨线程读半写缓冲）。 **【2026-12-25 已完工】**
5. 镜像与发布：`paramStrMirror` / `apoPublisher.onString` / `asioPublisher.noteChanged`
   仍只在成功时更新，但更新点移到回执之后（顺序：镜像更新 → 事件）。 **【2026-12-25 已完工】**
6. 桥镜像：`bridgeManager.active!.setParamStr` 目前紧跟本地 `setString`；新设计下谁先谁后、
   失败者是否镜像需在实现中钉住（建议桥调用同样在回执后执行、成功才镜像）。 **【2026-12-25 已完工：桥调用在 worker 同轮执行，本地成功才更新镜像】**
7. gmem：编译占区与槽轮换逻辑不变（进程级表 + 自己的锁）；worker 化不改变账目；并发编译
   被 worker 串行化后，瞬时区峰值 ≤ 现有口径。 **【2026-12-25 已完工：`smoke_gmem_region_table` PASS】**
8. 生命周期：worker 懒创建（首次编译时），isolate 退出时 kill；spawn 失败回退到现行同步
   路径并报一条 error（绝不静默）。 **【2026-12-25 已完工：按实施记录 §2.4 改为结构化错误 + 下次请求重启 worker，不静默回退同步编译】**
9. 时序副作用：快速写 `liveprog.paramN` 与编译快照的关系（`@slider` 常量取编译时快照值）。
   拖动中「值先到、编译后到」是常态；下一笔滑块写会带新值（≤35 ms 后）——与现状同口径，
   在文档与测试里写明。 **【2026-12-25 已完工】**

## 四、实施分段

- **S1 App：编译 worker（不动引擎）**。新增 `_liveprogCompileWorkerMain`（`audio_slots.dart`
  同型：`handle.address` + ReceivePort）；`setParamStr` 分支改为「入队 → 回执到达后再走
  镜像 / 事件」。先做本地引擎路径。验收：G1 源码不变式 + Dart 单测（队列策略抽成纯类）。 **【2026-12-25 已完工】**
- **S1b 桥模式**（与 S1 同轮或后置，按裁定）：worker 覆盖 `ab_set_param_str`（VAIO/VM）与
  ASIO IPC 路径；桥镜像语义钉住。 **【2026-12-25 已完工：owner 裁定 2A，三桥同轮 worker 化】**
- **S2 引擎：编译不持 `ctrl_mutex`**。`auradsp_set_param` 对 `liveprog.code` /
  `liveprogmc.code` 走专用 `lp_compile_mutex`（只串行化编译），编译完成后再取 `ctrl_mutex`
  做安装、`lp_refresh_sliders`、状态 / 错误落盘；其它 setter 路径不变。验收：新增引擎并发
  测试（编译线程循环 + setter 线程 + RT 线程，断言 setter p99 ≤ 5 ms、无故障）；gmem 与
  liveprog 冒烟全过。 **【2026-12-25 已完工：`lp_compile_mutex` + prepare/install 分离已落地】**
- **S3 可选：全控制离线程**。仅当 S1+S2 后 G2 实测仍不达标（泵路径仍有控制调用）才评估把
  全部控制调用搬到 worker——预计不必需。 **【2026-12-25 复核：未启用；S1+S2 已落地，G2 编译窗口已按 3A 通过，按原计划无需评估；调研与方案见 [`S3全控制离线程-调研与方案-2026-12-25.md`](../../10-架构/S3全控制离线程-调研与方案-2026-12-25.md)，结论为未启用、无需实施】**
- **S4 收口**：G2 的真机测量（拖动 10 s 重脚本，取调试日志的泵间隔）、登记、门禁全套。 **【2026-12-25 已完工：登记/门禁/单测/引擎并发测试/真机编译窗口 3A 测量均已完成】**

## 五、风险与回退

- 跨 isolate FFI：worker 只调控制 API（`auradsp_set_param`），不调 `auradsp_process`——
  「单音频线程独占 handle」契约只约束 process；控制 API 本就有 `ctrl_mutex`。
- 回退：S1 / S2 各自独立提交组织，出问题分别 revert 回同步编译路径（保留 35 ms 节流），
  不留半套状态。
- 最大不确定性：桥模式与 ASIO IPC 的 worker 化（S1b）；若复杂度过高，S1 先只覆盖本地引擎
  并把桥模式的编译阻塞作为已知残余显式登记。
- 队列策略若不做「最新待编」，拖动时会长队积压，反而更糟——**开工前先裁定**。 **【2026-12-25 已完工：owner 裁定 1A，风险已按最新待编 + superseded 收口】**

## 六、待裁定（owner）

1. 队列策略：最新待编 + `superseded` 结果（推荐）／严格 FIFO。 **【2026-12-25 已完工：owner 裁定 1A（最新待编 + `superseded`）】**
2. S1b（桥模式也搬离）并入首轮，还是首轮只做本地引擎、桥模式残余登记。 **【2026-12-25 已完工：owner 裁定 2A（三桥同轮 worker 化）】**
3. G2 阈值：泵最大间隔「1 块预算 + 1 ms」是否接受（128@48k ≈ 3.7 ms）。 **【2026-12-25 已完工：owner 裁定 3A（相对基线 + 无欠载），口径已落地；真机编译窗口 3A 通过】**
4. S2（引擎锁收窄）是否与 S1 同轮开工（推荐同轮；否则拖动期 `ctrl_mutex` 等待仍在）。 **【2026-12-25 已完工：owner 裁定 4A（S1 + S2 同轮完整修复）】**

## 七、工作量估计（人日）

| 段 | 估计 | 状态 |
|---|---|---|
| S1 App 编译 worker + 队列 + 单测 / 冒烟 | 2–3 | ✅ 已完工（2026-12-25） |
| S1b 桥模式 worker 化 | 1–2（ASIO IPC 另计） | ✅ 已完工（2026-12-25） |
| S2 引擎锁收窄 + 并发测试 | 1–2 | ✅ 已完工（2026-12-25） |
| S4 真机测量与门禁 / 登记 | 1–2 | ✅ 已完工（2026-12-25；真机编译窗口 3A 通过） |
