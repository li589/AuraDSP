# Android Root HAL 多声道与多采样率计划书

> 日期：2026-12-06 | 状态：**调研完成，方案待拍板（未动代码）**
> 定位：Android 端格式能力的第一个正式台阶——只做 **Root HAL（`libauradsp_effect.so`）** 的多声道与多采样率；同时把"与桌面端看齐"的远期路线写死，避免后续各形态各自为政。
> 关联：[Android 四模式与平台拆分实施方案](Android四模式与平台拆分实施方案-2026-12-03.md)、[Android-Next 实施方案](Android-Next实施方案-2026-12-03.md)、[多声道与采样率细审-2026-10-24](../30-审查/多声道与采样率细审-2026-10-24.md)、[M0-Android 音频政策专项调研](../10-架构/M0-Android音频政策专项调研.md)

---

## 0. 结论速览

1. **引擎不是瓶颈**：C ABI 已支持 8k–192k、2/4/6/8 声道、矩阵/离散双模式（`engine/auradsp_engine.cpp:190-193`、`:100-110`）。缺口全部在 HAL 外壳的三处"钉死"。
2. **三处钉死**：① `open()` 后几何恒 `mode=0`（`AuradspEngine.cpp:216-229`）；② `setParameter(common)` 换率/换宽只更新回读值（`AidlEffectBase.cpp:344-358`）；③ `channels.count/mode` 被参数面拒绝（`AuradspEngine.cpp:44-46`）。
3. **换率必须重建**（C ABI 无 `set_sample_rate`，桌面 S-2 架构取舍）。但重建≠断音：采用**旁通 → 重建线程 → 块边界原子交换**（新实例在锁外建好并重放参数，音频线程只做一次 O(1) 指针交换），可把可听影响压到一个旁通窗口；失败保持直通，绝不回旧率引擎。
4. **声道宽与帧数不能同会话切换**：FMQ 容量在 `open()` 时按 `inFloats/outFloats` 分配，无法热改。宽度变化只能**直通 + `reopen_required`**，不得按新宽度处理（否则越界/错声道）。
5. **模式切换是廉价操作**：`channels.mode` 走 `request_geometry_locked`，只需在块边界重钉，不需要重建引擎。
6. **open 全面 fail-open**：只有"数据面物理不可解释"（非 float32、帧数越界）才硬拒；1/3/5/7ch、异宽、rate 越界、create 失败一律"挂上但直通"并上报 `session.state`，不得让框架摘链、用户零提示。
7. **远期目标已定**：全模式与桌面端能力一致；USB DAC / HDMI / 蓝牙为后期任务，本次只留接口与路线，不排期。

---

## 1. 目标与边界

### 1.1 决策记录（owner 2026-12-06）

| 项 | 决策 |
|---|---|
| 远期目标 | 所有形态（Rootless / Shizuku / Root 经典 / Root 增强 / system_fx）与桌面端能力口径一致：全声道模式、多采样率切换 |
| 当下范围 | **仅 Root HAL**（AIDL effect，系统级注入）的多声道 + 多采样率 |
| 换率策略 | **换率 = 引擎重建 + 短断音**，不要求无缝；实现上优先"短旁通"而非真断音 |
| 后期任务 | USB HiFi DAC（M-A6）、HDMI、蓝牙——本次只写路线与前置条件 |

### 1.1b 二次拍板（owner 2026-12-06 21:00）

| # | 事项 | 拍板结果 |
|---|---|---|
| 1 | 多声道音源 / 物理出口 | 音源在 `test/data/`（5.1 6ch/48k/24bit、7.1 8ch/48k/24bit、立体声 96k/24bit）；**暂无 HDMI 接收设备与多声道 USB 声卡** → 6/8ch 真机验收降级为"主机夹具 + open 契约"，见 §6.3 |
| 2 | `mode` 默认值 | **全局一份**，与桌面一致 |
| 3 | 不支持宽度（1/3/5/7） | **暂不做补零/上混**，保持 PASS_THROUGH |
| 4 | 采样率 UI | 在"实际可调"之前 **UI 钉死**：选项置灰/不可调，**视觉样式不动**；其余信息保持诚实（显示系统会话实际值） |
| 5 | 断音口径 | 属**用户可预料**行为：写进验收（AC-07），**不写进 UI 文案** |
| 6 | P2 验收环境 | 接受"主机夹具 + P-029 引擎证据"替代真 44.1k/96k 流 |

### 1.2 Root HAL 目标能力

| 维度 | 目标 | 依据 |
|---|---|---|
| 采样率 | 跟随框架下发，8k–192k 全段可用；变化时自动重建 | 引擎 `auradsp_create` 校验区间 |
| 声道 | 2 / 4 / 6 / 8 全部可用，按 `channelMask` 识别 | HAL `open()` 已接受，缺验证 |
| 声道模式 | `mode=0` 矩阵 / `mode=1` 离散，用户可切且真实生效 | 引擎已支持，HAL 钉死 |
| 遥测 | 8 声道逐声道电平、`channel_count` 如实上报 | `auradsp_viz_frame` 已有 `channel_levels[8]` |
| 失败行为 | 任何不支持/失败 → 原声直通 + 明确状态，不得静音、不得崩溃 | 与"诚实标注"规范一致 |

### 1.3 非目标（本轮明确不做）

- Rootless / Shizuku 的多声道与多采样率（系统捕获面本身是 48k/立体声，见 §8）。
- 无缝换率（交叉淡化、双引擎并行推流）。
- USB DAC / HDMI / 蓝牙的专属传输与协商。
- 桌面端行为变更（桌面仍是流重启/驱动重建模型）。

---

## 2. 现状基线（源码实查，非推定）

### 2.1 引擎（能力已就绪）

| 事实 | 位置 |
|---|---|
| `auradsp_create` 接受 8000–192000 Hz、max_block ≤16384 | `engine/auradsp_engine.cpp:190-193` |
| 几何仅 2/4/6/8，mode 仅 0/1 | `engine/auradsp_engine.cpp:100-110` |
| `channels.mode` / `channels.count` setter 均走 `request_geometry_locked`（pending 代，块边界激活） | `engine/engine_param_table.h:764-784` |
| 多声道离散链入口 `process_multichannel_chain` | `engine/chain/engine_chain.cpp:1709` |
| 双采样率域：设备率（RT 链）与工作率（ASRC 后 vendor 链，非常见率恒 48k/44.1k） | 多声道与采样率细审 §1.1 |
| 无 `set_sample_rate` 导出 | 细审 S-2（架构取舍） |

### 2.2 HAL 外壳（三处钉死）

| 事实 | 位置 |
|---|---|
| `open()` 校验 float32、拒绝异宽、拒绝单声道；按 HAL `sampleRate` 建引擎 | `AidlEffectBase.cpp:107-149` |
| 引擎只接受 2/4/6/8；建句柄后 `pinGeometryLocked(channels)` **恒 mode=0** | `AuradspEngine.cpp:83-99`、`:216-229` |
| `channels.count` / `channels.mode` 经 `isPinnedGeometryId` 拒绝 | `AuradspEngine.cpp:44-46`、`:342-345` |
| `setParameter(Parameter::common)` 换率/换宽只更新回读，日志告警 | `AidlEffectBase.cpp:344-358` |
| 数据面宽度 `mChannels` 在 `open()` 定死 | `AidlEffectBase.h:123-126` |
| 每块读-处理-写受 `mDataMutex` 保护，RESET 借此互斥重建 | `AidlEffectBase.cpp:828-864` |
| 重建能力已存在：`reset()` 销毁重建 + 参数影子重放 | `AuradspEngine.cpp:171-197` |
| **但 `reset()` 用旧 `mRate` 重建**（`auradsp_create(mRate, mBlock)`），不能直接当换率入口 | `AuradspEngine.cpp:178-179` |

### 2.3 数据面限额

`DataPlaneLimits.h`：帧数 ≤16384、声道 1..8、工作缓冲 = 2×max(in,out)、单次调用不超过引擎单块。**FMQ 容量在 open() 按 `inFloats/outFloats` 分配，运行期不可改**——这是宽度不能热切的根因。

### 2.4 UI 现状（诚实性缺口）

| 事实 | 位置 |
|---|---|
| 采样率卡固定 44.1/48/96，Android 未门控 | `settings_audio_tab.dart:139-175` |
| 声道卡（2/4/6/8 + 矩阵/离散）Android 未门控 | `settings_audio_tab.dart:181-268` |
| Android 有效采样率恒回 48k | `state.dart:174`、`:189` |
| Rootless 泵固定 48k/2ch | `platform_profile.dart:18`、`AuraForegroundService.kt:591/627`、`audio_pump_android.cpp:73` |

### 2.5 两种 Root 形态的影响面

| 形态 | 会话模型 | 本次收益 |
|---|---|---|
| Root 经典 | 单实例 attach session 0（全局后混音） | 6/8 声道输出、96k/192k 设备全部受益 |
| Root 增强 | 守护进程 per-session 实例（`docs/20-执行/…四模式…§14`） | 每个 app 各自格式独立 `open()`，天然按会话适配；参数回放 160/161（`channels.mode` 目前被拒） |

### 2.6 设备实测基线（D2 PLR110 / Android 16 / API 36 / `canoe`，2026-12-06 实抓）

> 证据命令：`adb shell dumpsys media.audio_policy`、`dumpsys media.audio_flinger`、`getprop`。以下为原始输出归纳，非推断。

| 项 | 实测结果 | 结论 |
|---|---|---|
| 系统版本 | PLR110 / Android 16 / SDK 36 | AIDL HAL（`Config source: AIDL HAL`） |
| 可用输出设备 | earpiece（48k **单声道** 0x1）、speaker（48k **立体声** 0x3）、telephony_tx（8k/16k，0x1/0x3）、fm_out（48k）、bt_a2dp（动态格式/动态率 + 48k 0x3 档） | **无 HDMI / USB 输出；无 5.1/7.1 掩码（无 0x3F/0x63F）** |
| 输出线程 | 全部 MIXER 线程 `Sample rate: 48000 Hz`、`Channel mask: 0x00000003`；另有 DIRECT 8k 单声道、OFFLOAD 8k 单声道、SPATIALIZER 48k 立体声 | 手机 mixer **恒 48k/2ch**；非 48k 源被 AF 重采样 |
| 效果挂载 | 仅 `AudioOut_1D` 有 1 条 Effect Chain（session 0，2 effects：`OplusAudioX` + `AuraDSP Engine`）；DIRECT/OFFLOAD/SPATIALIZER 线程 **0 Effect Chains** | 系统级效果只在主混音线程生效；offload/direct 天然绕过 |
| AuraDSP 效果实例 | `open` 配置：1920 帧 / 48000 Hz / mask 0x3 / float32；UUID `a1c9d2e4-…`，type `0bed4300-…`（标准 EQ 型），apiVersion `00020000` | 与 HAL 契约一致，2ch/48k 基线成立 |
| 单声道路径 | earpiece 48k **1ch**、telephony_tx 8k/16k 1ch | 验证 fail-open 的真实场景（引擎无 1ch 几何） |

**由此确定的两条硬事实**：

1. **本机 6/8ch 与 96k 均不可达**（无对应物理出口，mixer 恒 48k）→ P1 的 6/8ch、P2 的 44.1/96k 只能靠主机夹具与引擎证据；真机验证改为"契约正确 + 无回归"。
2. **非 48k 的真实入口只剩蓝牙 A2DP 的动态率档**（LDAC/aptX Adaptive 等），但它是否走同一 Effect Chain 尚未验证 → 列入 §9.2。

---

## 3. 能力矩阵：现状 vs 目标

| 能力 | 现状 | 目标（本轮） | 差距类型 |
|---|---|---|---|
| open 6/8ch | 接受但恒矩阵 | 接受且 mode 可选 | 模式钉死 |
| 6/8ch 逐声道 DSP | 不可达（矩阵下混） | 离散链生效 | 模式钉死 + 未验证 |
| 换率（同会话） | 只回读，不重建 | 检测→重建 | 无重建路径 |
| 44.1/96/192k 系数正确性 | 桌面已修（P-029），Android 未测 | 实测对齐 | 未验证 |
| 声道宽同会话变化 | 只回读（宽度不变） | 直通等待重开 | 契约需明确 |
| 8ch 遥测/UI | 引擎有、UI 动态列有 | 真机验证 | 未验证 |
| 失败降级 | 拒绝 open（框架不挂载） | 直通 + 状态可读 | 语义待改 |
| 采样率/声道 UI | 可点但无效 | 跟随实际值 + 模式可切 | 假控件 |

---

## 4. 设计

### 4.1 术语

- **pin**：`open()` 时确定的处理几何 `{generation, channels, mode}`，RT 只按它处理。
- **reconfig**：运行期格式变化后的重新配置，分两类：**重钉**（mode 变化，廉价）与**重建**（采样率变化，贵）。
- **passthrough**：不调引擎、输入原样写回输出，用于不支持/失败/重配窗口。

### 4.2 open 契约（单一真源：SessionProfile）

| 输入条件 | 决策 | 理由 |
|---|---|---|
| `pcm != FLOAT_32_BIT` | 拒绝 `EX_ILLEGAL_ARGUMENT` | 数据面无法解释字节，直通也需正确 stride |
| `frameCount ≤0` 或 `>16384` | 拒绝 | 越界分配无意义（`DataPlaneLimits.h`） |
| 声道数 0 | 拒绝 | 无定义 |
| `inCh == outCh ∈ {2,4,6,8}` 且 rate ∈[8000,192000] | **处理会话** | 引擎几何齐全 |
| `inCh != outCh` | **拒绝** `EX_ILLEGAL_ARGUMENT` | 直通无法满足输出宽度：in/out 两条 FMQ 的元素数不同，原样回写会破坏框架的 consumed/produced 记账。异宽是"要求变声道"，只能靠 remap，不在本轮 |
| 1/3/5/7 声道（in==out） | **PASS_THROUGH 会话** | 同宽可安全原样回写；引擎无该几何 |
| rate 越界 | **PASS_THROUGH 会话** | 同上 |
| 引擎 create 失败（含 OOM） | PASS_THROUGH 会话 + `degraded` | 绝不 crash、绝不静音 |

- PASS_THROUGH 会话 = open 返回 ok、MQ/工作缓冲照常按 open 宽度建、工作线程整块 `in→out` 原样回写、不建引擎（或建为 bypass 态）。
- 默认模式：`mode` 初值取 App 持久化配置，缺省 0（矩阵），与桌面默认一致。
- 保留硬拒的只有"数据面物理不可解释"的两项（格式、帧数越界），其余一律 fail-open。

### 4.3 多声道语义

| 模式 | 行为 | 适用 | 边界 |
|---|---|---|---|
| `mode=0` 矩阵 | M→2 下混 → 立体声链 → 2→M 上混 | 兼容旧听感、CPU 最省 | 逐声道 EQ/延时不可用；环绕信息被折叠 |
| `mode=1` 离散 | `process_multichannel_chain` 逐声道 | 家庭影院、多声道校准 | Category B（haas/spatial/stereo/crossfeed）仍只作用 FL/FR；FDN 混响支持 8ch |

- LFE 语义：`dyneq/exciter` 的 no-LFE 默认掩码随 `channels.count` 平移（引擎 `request_geometry_locked` 内已处理）。
- 上混/下混矩阵沿用引擎既有表，不在 HAL 另建一套（避免第二真相源）。
- 遥测：`channel_levels[8]` 与 `stage_ch_levels[32][8]` 原样透出；UI 按 `channel_count` 自适应列数（规范 §6.4 已约定）。

### 4.4 换率：检测与重建

**检测**：`setParameter(Parameter::common)` 中比较 `sampleRate` 与当前 `mRate`：

- 相同 → 仅更新回读（现状行为）。
- 不同 → 标记 `mReconfigPending`，由控制线程执行重建；回读值立即更新为框架值（App 看到的是"目标值"），处理值在交换完成后才变。

**重建时序（旁通 → 重建线程 → 块边界交换 → 回收）**：

铁律：**检测到 rate 变化的那一块起，输出必须是原声直通**，直到新实例就绪。任何"用旧率引擎继续处理新率样本"的窗口都是不可接受的（错率 = 音调错误，比断音更难察觉）。

| 步 | 线程 | 动作 | RT 约束 |
|---|---|---|---|
| T0 | binder（`setParameter(common)`） | 比对 SessionProfile：全等 → no-op；否则写不可变 `RebuildPlan{rate,ch,mode,frames}` 入队 + 原子置 `bypassReason=rate_change`，**立即返回 ok** | 不做 create/destroy |
| T1 | 音频线程（下一块边界） | 见 bypass 标志 → 整块 `memcpy`（同址天然直通）+ 状态回写照常 | O(1) 原子读，无锁无分配 |
| T2 | 重建线程（registrar 自建，1 条） | `auradsp_create(newRate, blockFrames)` → `request_geometry(newCh, newMode)` → 影子全量重放 → IR/DDC 兼容性复核 → 关键参数回读比对（记被钳制清单） | 允许分配/慢调用 |
| T3 | 音频线程（块边界） | `mActive` 原子交换到新 slot、清 bypass；首块即激活新几何 | 一次 acquire + 若干原子写 |
| T4 | 重建线程 | 旧 slot 引用计数归零后 `auradsp_destroy` + 释放旧 workBuffer | 绝不阻塞音频线程 |
| T5 | 任一失败 | 保持直通（**绝不回旧率引擎**）、`session.state=degraded`、60s 退避内不再重试 | 无 |

- **为什么不复用 `command(RESET)` 式原地重建**：它让音频线程在块内阻塞 100–600 ms，2× MQ slack 不足 → 溢出/xrun，与 2026-10-08 audioserver TimeCheck 重启同类风险。RESET 仅作最后兜底，不作主路径。
- **slot 化**：`EngineSlot{handle, rate, channels, mode, generation, workBuffer, refcount}`；`mActive` 为原子指针，几何与句柄同生命周期、同一次发布——RT 只做一次 acquire 读，天然无撕裂（AOCI 登记的"`mPinned` 换句柄与重钉非原子"风险由此关闭）。
- **最小可行退路**：若 P2 工期紧，可先在 `mDataMutex` 内做"预热点交换"（只交换指针，≤1 块），再在 P3/P4 升级为 slot；两条路径的验收口径相同。
- **每块自检**：每块读一次 `mActive.rate/ch` 与最近一次 `common` 比对，不一致立即旁通——防止任何通道漏检。
- **不能直接复用 `reset()`**：它用旧 `mRate` 重建（`AuradspEngine.cpp:178-179`），换率必须新增带目标率的入口（如 `reconfigure(rate, channels, mode)`）。
- **失败模式的严重性**：若换率只更新回读而不重建，96k 样本按 48k 配置处理 = 变调 + 时长压缩 2×。同一失效模式在 App 侧已有契约条款（`smoke_android_capture.py` 第 6 条"抓 48k 喂 96k 引擎会整体变调"），不是假想风险。
- **参数一致性**：影子只存"用户意图原值"，率相关系数由引擎按新 `sample_rate` 重算（P-029 已保证自研链用设备率）。重放后回读比对 `eq.curve`/`arbmag`/`dyneq`/`filter` 等频率参数，被新率上界 `min(24k, 0.495*fs)` 钳制的项进 `clamped_param_count` 并上报，**不得静默**。
- **IR/DDC 重载**：IR 以设备率设计，换率后按新率重放；若 IR 声道 > 会话宽度（引擎门卫 {1,2,4}）或元数据率不可用 → 标记 `ir_unsupported` 并旁通该 stage，不得"显示就绪却不出声"。
- **内存守卫**：预热期间两套引擎并存，IR/DDC 可能翻倍；预热前按 `gate.maxFileMb` 估算，超预算改走"停车重建"。
- **viz**：交换后 `mHasViz=false`，避免上一代帧冒充当前数据（已有约定 `:193-194`）；UI 在旁通窗口显示"旁通/重建中"而非"无信号"。

### 4.5 声道宽 / 帧数变化

| 场景 | 行为 | 理由 |
|---|---|---|
| 掩码变、popcount 不变（布局变化/掩码细化） | no-op，仅更新回读与遥测 | 数据面宽度不变，行为正确 |
| popcount 变（2→6 等） | 立即旁通 + `reopen_required`，等框架 close/open | MQ desc 在 open 时已交付框架，HAL 无"请框架重开"的通道；用旧宽解释新宽字节流会错声道/爆音 |
| 帧数增长 | 旁通 + `reopen_required` | MQ 容量按 `frameCount` 分配，不可热改 |
| 帧数缩小 | 正常处理（安全） | 不超容量 |

> `reopen()` 换宽（HAL 重建 MQ 后由框架取新 desc）技术可行，但**框架是否在换宽时调用 reopen 未验证**，列为开放项，P4 后按真机日志决定，不先实现（避免高风险投机）。

### 4.6 模式切换（几何代，不重建）

| 输入 | 决策 |
|---|---|
| `channels.mode ∈{0,1}` 且 `channels.count == open 宽度` | `request_geometry(openCh, newMode)` → 下块激活；回读确认后存 `GeometryIntent`（不入参数影子） |
| `channels.count == open 宽度`（重复请求） | no-op + ok（引擎不制造新代） |
| `channels.count != open 宽度` | 拒绝 + `reason=geometry.mismatch` + `reopen_required` |
| 重建窗口内到达的几何请求 | 合并进 `RebuildPlan`，一次重建同时生效，避免二次断音 |

- **竞争消除**：几何快照收进 `EngineSlot`（与句柄同生命周期、同一次原子发布），RT 只做一次 acquire 读；slot 内的 mode 变更走定长 seqlock（24 字节、偶数/奇数版本号、有界重试 ≤2，失败本块直通），零锁零分配、可证无撕裂。
- `channels.count/mode` 从"恒拒"（`AuradspEngine.cpp:44-46`）升级为路由到 GeometryCoordinator；不进参数影子，改存 `GeometryIntent`，保证换率重建后用户模式偏好不丢。

### 4.7 失败与降级矩阵

| 场景 | 行为 | 用户可见 | 遥测 |
|---|---|---|---|
| 声道 1/3/5/7（同宽） | open 成功，PASS_THROUGH | "该输出格式暂不支持" | `pass_through / unsupported_width` |
| 输入/输出异宽 | open 拒绝（无法安全直通） | 该会话无效果，原声正常 | 日志 `asym_width` |
| rate 越界 | 同上 | 同上 | `pass_through / rate_out_of_range` |
| 引擎 create 失败（OOM） | PASS_THROUGH | "效果未生效" | `degraded / oom` |
| 重建失败 | 保持直通 + 60s 退避 | "换率重建失败，已旁通" | `degraded / rebuild_fail` |
| 参数重放部分失败 | 继续处理 + 逐条告警 | 个别参数回出厂态 | `replay_failed=N` |
| 频率被新率钳制 | 继续处理 | 提示一次"部分频点被限制" | `clamped_param_count` |
| 会话 close/重开竞态 | 沿用 `mClosing` 拒绝 | 无感，框架重试 | 日志 |
| mode 重钉失败 | 保留旧 mode | 设置回弹 | `geometry.mismatch` |
| 框架不消费 statusMQ | 已有 50 ms 有界写 + 丢状态 | 无 | `status write TIMEOUT` |

统一原则：**任何不确定都不处理样本（fail-open）**；不存在 HAL 主动置零流量的路径。

### 4.8 遥测契约：`session.state`

`getNamedParam("session.state")` 返回定长结构：

```
{ state: processing | pass_through | degraded | rebuilding,
  reason: enum, rate, channels, mode, pinned_gen, clamped_param_count, replay_failed }
```

- App 与日志同源，UI 只许照抄，不许自行推断（杜绝"显示处理中实则直通"）。
- 与 `viz.frame` 的 `channel_count` 交叉校验：两者不一致即判缺陷。

> **2026-12-29 AND-17 补记**：`reason` 新增 `replay_failed=5`；换率/RESET 后
> `replay_failed>0` 时发布 `state=degraded`、`reason=replay_failed`（bypass 仍清，
> 引擎继续处理）；`degraded(replay_failed)` 不算旁通，UI 显示「部分参数未恢复」+
> 条数提示。详见 [AND-17 执行记录](AND-17-重放失败降级状态-2026-12-29.md)。

---

## 5. 分期落地

| 期 | 内容 | 改动文件（文件级） | 验收 |
|---|---|---|---|
| **P1 多声道** ✅ | open fail-open + 处理/直通会话分流；放开 mode 0/1；几何 slot 化第一步；`session.state` 遥测；8ch 逐声道电平（实施记录见 §11） | `core/android/hal/src/AidlEffectBase.{cpp,h}`、`core/android/hal/effect/AuradspEngine.{cpp,h}`、`core/android/hal/include/registrar/Engine.h`、`DataPlaneLimits.h`（仅补 1ch 直通断言）。**`engine/**` 零改动** | 6ch open 日志；`channel_levels[0..5]` 非 -120 且 `[6..7]`=-120；mode=1 单声道激励下其余声道 < -60 dBFS；2ch 会话下发 `channels.count=8` 被拒且音频不断 |
| **P2 多采样率** ✅ | 换率检测→旁通→重建线程→块边界重建；影子重放 + `replay_failed` 上报；失败 60s 退避（实施记录见 §13） | `AidlEffectBase.{cpp,h}`、`AuradspEngine.{cpp,h}`、`Engine.h` | 换率后 `replayed N==M`；旁通窗口无错率音频；注入 create 失败 → 保持旁通 + `degraded` + 60s 内不重试；重建中 close 可安全退出 |
| **P3 UI 与诚实化** ✅ | Root 模式采样率卡改只读会话画像；声道卡显示会话实际宽度；`session.state` 接入（真实率/宽度/旁通原因/回放失败）；关电源·切模式·换率·静默四场景可视化归零（实施记录见 §14） | `settings_audio_tab.dart`、`panels/sections.dart`、`state.dart`、`state_audio_android.dart`、`state_events.dart`、l10n 三语 arb | 无"可操作但无效"控件；三语文案同步；`flutter analyze` 0；窄屏不溢出 |
| **P4 门禁与文档** | 主机侧契约夹具 + 真机矩阵 + 四模式/Next 文档回填 | `test/smoke/smoke_android_hal_contract.py`（扩）、新增 `smoke_hal_geometry.py` / `smoke_hal_rate_switch.py`、`test/runner.py`、`docs/20-执行/*` | 8ch×96k 连续 10 min xrun=0、RSS <6 MB/实例；摘模块 xml 重启后系统音频正常无 bootloop；反向验证判红 |

依赖：P2 依赖 P1（slot/几何快照改造）；P3 依赖 P1/P2 的 `session.state` 与 `channel_levels`；P4 随各期增量。**不建议在 P1 前动 `engine/**`**：几何代、`reset_channel_state`、延迟重算、8ch 电平都已具备，任何引擎侧改动都在扩大回归面。

---

## 6. 验收与取证

### 6.1 主机侧（可进 CI）

| 门禁 | 现状/新增 | 覆盖 |
|---|---|---|
| `smoke_android_hal_contract.py` | 已有，扩展 | 源码契约：`setParameter` 只回读、无人读 output MQ、几何只走 `DataPlaneLimits.h`、锁模型 8 条 |
| `smoke_android_hal_engine_host.py` | 已有 W1–W12，**新增 W13** | W1 非几何档宽度拒绝、W3 几何参数拒收、W4 外来 pending 不激活、W6 4ch 全宽、W7 reset 后重钉、W11 影子重放；**W13 = `open(48000)`→`open(96000)` 重建后 EQ -3dB 仍 1000Hz、影子条数不变（唯一能自动抓住"换率变调"的门禁）** |
| `smoke_android_hal_reconfig.py` | 新增 | fake engine 驱动状态机：rate 变化重建一次、width 变化不重建且直通、mode 变化只重钉、失败路径直通 |
| `smoke_android_hal_lock_model.py` | 已有，扩展 | S1–S9 并发；新增重建路径不得自调 `close()` 的断言 |
| `smoke_sr_rate_alignment.py` | 已有，扩展 [E][F][J] | [E] 换率后上报延迟差 ≤0.2 ms；[F] ASRC 边界（44100/46000/48000 必须判"无 ASRC"）；[J] 44.1k 逐字节不变 |

### 6.2 框架行为：已由 AOSP 源码定案（android16-release）

> 证据：按需拉取的 `frameworks/av`（`source/Android/aosp-frameworks-av`，partial clone，不入库）——
> `services/audioflinger/Threads.cpp`、`services/audioflinger/AudioFlinger.cpp`。

| # | 源码事实 | 位置 | 推论 |
|---|---|---|---|
| F1 | 输出线程采样率在构造时定型：`mSampleRate = audioConfig.sample_rate`，此后无 setter | `Threads.cpp:3202` | 线程内采样率**不可变** |
| F2 | Track 的 `sampleRate/format/channelMask` 与线程不一致时走重采样/拒绝，不改效果参数 | `Threads.cpp:2650-2691` | 非 48k 源被 AF 重采样，**效果看不到** |
| F3 | 每次 `openOutput_l` 都新建线程（mmap/bit-perfect/spatializer/offload/direct/mixer 六类） | `AudioFlinger.cpp:3063-3138` | 换格式/换设备 = 换输出 = 换线程 |
| F4 | `createEffect` 挂到**指定 io 的输出线程**（`checkPlaybackThread_l(io)`），不是所有线程 | `AudioFlinger.cpp:4536-4574` | session 0 效果**不会**自动跟随新开的输出；App 必须对新 io 重新 attach |

**定案结论**：

1. **H1 成立**（框架层面）：格式变化表现为"新输出线程 + 新效果实例 + 新 `open()`"，不存在"同线程改率"。
2. 因此 `setParameter(common)` 的换率重建是**防御性实现**（防客户端误用 / 未来 `reopen` 路径 / 厂商定制），不是当前活跃缺陷。
3. **多声道的真正入口不是"改 HAL 宽度"，而是"新的多声道输出线程 + App 对新 io 重新 attach"**。HAL 侧只需保证 `open()` 接受 6/8ch 并按宽度处理；attach 侧（`RootEffectBridge`/守护进程）必须按输出句柄枚举，而不是只认 session 0 的默认 io。此点写入 §8 与 §9.2。
4. 真机 `logcat` 计数法仍保留，作为"厂商 ROM 是否偏离 AOSP"的旁证，但不再是 P2 的前置门禁。

<details>
<summary>原真机判别法（保留，作为 ROM 偏离旁证）</summary>

这是唯一可能推翻设计分支的未知项，**P2 开工前必须定案**。

```bash
adb logcat -c
adb logcat -v usec -s JDSP_Registrar AuradspEngine | tee /tmp/hal_sr.log
```

| 日志指纹 | 出处 | 含义 |
|---|---|---|
| `createEffect: instance … created` | `Exports.cpp:60` | 新实例诞生 |
| `destroyEffect: releasing effect instance` | `Exports.cpp:69` | 旧实例销毁 |
| `open: sr=%d inF=%zu(ch%d) outF=%zu(ch%d)` | `AidlEffectBase.cpp:122` | 框架给的流速率与几何 |
| `setParameter: common sr=%d frameCount=%lld` | 同上 `:347` | **H2（只下发参数）的直接指纹** |
| `close: OK` | 同上 `:237` | 销毁路径 |

三种判别（任两条一致即可定案）：

| 证据 | 做法 | 判读 |
|---|---|---|
| ① 日志计数 | 做 4 次换率（48→96→44.1→192→48），统计 `create/open/close/setParameter` 增量 | `create/open/close` 各 +4、`setParameter` +0 → **H1 天然重建**；三者 +0、`setParameter` +4 → **H2**；`create` 增量 < `close` 增量 → 实例泄漏 |
| ② `dumpsys media.audio_flinger` | 看 Output thread 段与 Effect Chains 段 | 出现新 thread 且 rate 不同 → H1；同 thread 内 rate 被改写、Effect Chain 仍一条 → H2；AuraDSP 出现两次 → 双 attach 缺陷 |
| ③ 听感+时长 | 1 kHz 片源换率后测时长比 | 时长压缩/拉伸 ≈ 2× → 按旧率处理，即 H2 且当前实现有缺陷 |

三种走向：

- **H1（框架天然重建）**：HAL 代码零改动，只补"重建后参数回放 + 断音测量"；把"`setParameter(common)` 只回读"写成源码契约，并在检测到 sr 与 open 值不一致时升级为显式 `ALOGW "sr drift"`。
- **H2（只下发参数）**：必须自建重建路径。硬约束四条：① 只在 `mDataMutex` 内重建，不得持 `mMutex`（否则慢建卡死 binder，重演 audioserver TimeCheck 重启）；② **禁止 self-call `close()`/`open()`**（`open()` 持 `mMutex` 且非递归，`mClosing` 窗口会直接拒掉）；③ 失败保留旧实例并返回错误码，不得 `ok`；④ 重建后必须重放参数影子并打条数日志。
- **H3（混合，最可能）**：换宽由框架重建、换率由我方重建；额外要求 App 在换宽后重下 `*.channels` 类 per-channel 参数（8ch→2ch 后掩码残留会误静音，细审 X-6）。

> 关键补充假设：手机 deep buffer 线程通常恒 48 kHz，任何非 48k 片源先被 AF 重采样——**真机上"换率"可能永不可达**。若 4 次换率日志零变化 ≥2 次，即证明该假设成立，H2 降级为防御性实现（为 direct/offload、USB/HDMI、厂商定制线程兜底），但仍不得留成"变调地雷"。此时唯一可控手段是用 `AudioTrack(96000, FLOAT, STEREO)` 探针直推一次，验证 policy 是否放行。

</details>

### 6.3 多声道真机可行性（已实测，2026-12-06）

- **实测结论**：D2 输出设备仅 earpiece（48k/1ch）、speaker（48k/2ch）、telephony_tx（8k/16k）、fm_out、bt_a2dp；**无 0x3F/0x63F 掩码，无 HDMI/USB 输出** → 6/8ch 在本机不可达（证据见 §2.6）。
- 因此 6/8ch 验收降级为：① 主机夹具 `smoke_android_hal_engine_host.py` W6（4ch 全宽）/W1（1/3/5/7/9ch）/W3（参数面拒收）；② 引擎侧 `test/data/5.1 测试文件.wav`（6ch/48k/24bit）与 `7.1 测试文件.wav`（8ch/48k/24bit）直接喂引擎做逐声道断言（不经 HAL）。
- 真机仍需记录：**单声道 earpiece 路径**（48k/1ch）——现设计为"open 成功 + PASS_THROUGH"，断言 `session.state=pass_through / unsupported_width` 且原声不断。这是本机唯一能真实触发的 fail-open 场景。
- 未来插入 HDMI/USB 设备后，本节验收自动升级为真实 6/8ch 端到端。

### 6.4 断音测量（三层，按可信度排序）

| 层 | 方法 | 误差/用途 |
|---|---|---|
| ① 外部回采（裁决） | 3.5mm/USB 输出接 PC line-in，播 1 kHz/-12 dBFS 20 s，切 3 次录 48k/24bit | RMS < -60 dBFS 且 ≥4 ms 记为一次断音；line-in 底噪 < -80 dBFS 时可检出 ≥2 ms 空洞 |
| ② 日志时间戳差（上界） | `setParameter`/`close` 到下一条 `open`/`engine 1s` 的差 | logcat 抖动 ±10–20 ms，**只能作上界，不能证明"没断音"** |
| ③ 框架计数（旁证） | `dumpsys media.audio_flinger` underrun + `dataPlane: backlog` | 与基线（2026-12-05：非零 underrun 0 条）对比增量 |

上界建议：框架 close+open ≤ **100 ms**（实测 close 仅 7–8 ms，余量给框架 void 缓冲）；我方重建 ≤ **120 ms**；稳态 0 次；单次 >150 ms 或连续 3 次中 ≥2 次 >100 ms 判缺陷。

### 6.5 96k+ 双率域

- 设备率 96k/192k 时 vendor 链经 ASRC 到 48k/44.1k，自研链按设备率——两侧系数域不同，**必须分别验证**（细审 P-029 已修，Android 未实测）。
- ASRC 门控：`sr ∈ [44100,48000]` 不启用 ASRC（`jdspController.c:2312-2326`）→ **44.1↔48 切换"看起来什么都没发生"**，判据必须看 `open:`/`setParameter:` 日志，不能只看听感。
- VDC 内置系数仅 44.1/48k 原生，其余有损重拟合 → 96k/192k 下 DDC 开启需显式质量提示（偏差 >3 dB 即标注"重拟合"）。
- `smoke_sr_rate_alignment.py` 是 ctypes 直驱 Windows DLL，**不能**在 Android 跑；其 [A][B][C] 断言跨平台有效，可作为"内核同源"的 CI 代理证据，报告须注明产物非 Android。

### 6.6 验收标准（AC 清单，交给 android-test）

| 编号 | 断言 | 测量方法 |
|---|---|---|
| AC-01 | 6ch open 成功且进入处理态 | logcat `open: sr=… inF=…(ch6)` + `dataPlane: engine rmsDiff` 非 0 dB；`session.state=processing` |
| AC-02 | 6ch 逐声道电平诚实 | 各声道馈不同频段：`channel_levels[0..5]` 全 >-120，`[6..7]` ==-120；`channel_count==6` |
| AC-03 | mode=1 为逐声道独立处理 | 仅 FL 加 1 kHz 激励，其余声道 < -60 dBFS；mode=0 时出现下混/上混填充（对照差异） |
| AC-04 | 宽度不可原地变 | 2ch 会话下发 `channels.count=8` → 拒绝 + `geometry.mismatch`；音频不中断、不掉样本 |
| AC-05 | 多采样率频率一致性 | 同一 EQ 曲线（1 kHz -6 dB）在 44.1/48/96k 的 -6 dB 频点差 <5%（沿用 `smoke_sr_rate_alignment.py` 口径）；**主机侧证据为正式依据**（裁定 6，本机 mixer 恒 48k） |
| AC-06 | 换率重放完整 | `replayed N/M`：N==M==影子条数；`eq.curve` 回读与换率前逐字节一致（或进 `clamped_param_count` 并上报） |
| AC-07 | 断音上界 + 无错率音频 | 48k/2ch 换率窗口 ≤300 ms；8ch/96k ≤600 ms；窗口内 1 kHz 激励**不得出现 2 kHz 分量**（错率检测）。断音属用户可预料行为，**只作验收、不写 UI**（裁定 5） |
| AC-08 | 换率失败 fail-open | 注入 create 失败：输出仍为原声、`state=degraded`、60 s 内无重复重建、无 crash/无声 |
| AC-09 | UI 无假控件 | Root 模式采样率卡不可操作、显示系统会话实际值；声道卡显示实际宽度；与 `dumpsys` 一致 |
| AC-10 | 性能 | 8ch/96k 连续 10 min：xrun/underrun=0，RSS 增量 <6 MB/实例，CPU ≤ 中端机单核 40% |
| AC-11 | 静态门禁 | `flutter analyze` 0；`test/runner.py --smoke` 全绿；补丁编号门禁通过 |
| AC-12 | 回滚有效 | 摘掉模块 `audio_effects_config.xml` 条目 → 重启 → `dumpsys` 无本库、系统音频正常、无 bootloop |

断音口径分级（两套数字都保留，实测后收敛）：

| 场景 | 目标值 | 可接受上界 | 判缺陷 |
|---|---|---|---|
| 我方重建，48k/2ch | ≤120 ms | ≤300 ms | 单次 >300 ms 或连续 3 次切换中 ≥2 次 >150 ms |
| 我方重建，8ch/96k | 实测 | ≤600 ms | 同左按比例 |
| 框架 close+open | ≤100 ms | — | 实测 close 基线 7–8 ms，余量给框架 void 缓冲 |

---

## 7. 风险与回滚

| 风险 | 等级 | 处置 |
|---|---|---|
| 框架实际只发 `setParameter(common)`，自建重建引入卡顿 | 高 | §6.2 先取证；旁通-重建-交换兜底；失败直通 |
| 音频线程被慢调用阻塞 → audioserver watchdog 重启 / bootloop | 高 | 慢活只在重建线程；音频线程仅 O(1) 原子交换；失败 60 s 退避且每会话只允许一次重建 |
| 系统无声（引擎处理态输出零 / 错宽解释字节） | 高 | fail-open 兜底；每块校验 active rate/ch 与 common 一致；模块 xml 只注册 lib 不注册默认链 |
| 预热双引擎导致内存翻倍（大 IR） | 中 | 预热前按 `gate.maxFileMb` 估算，超预算走停车重建 |
| 8ch×96k 吞吐与预算 | 中 | 吞吐 8×（768 kSa/s vs 96 kSa/s）；数据面约 370 KiB/实例，引擎侧含 ASRC/卷积器按 ~3 MB/实例估；Root 增强模式限制并发实例数；CPU 预算实测后定档 |
| 参数被新率钳制（96k→44.1k 后 20k 以上频点不可表示） | 中 | `clamped_param_count` 上报 + UI 提示一次，不得静默 |
| 厂商 ROM 差异（mixer 率、6ch 不进 effect 链、ColorOS 冻结） | 高 | 只按框架下发值适配，不做白名单死适配；一律以 `session.state` 如实上报 |
| `mPinned`/几何竞争回归 | 中 | slot 化 + 原子发布；门禁断言"几何只在块边界发布"；源码复核为准 |
| UI 假控件未清理 | 中 | P3 为硬约束：功能未落地不得显示可点选项 |

**三级回滚开关**：

1. **模块级**：摘掉 `audio_effects_config.xml` 条目即恢复原声，无需重刷。
2. **编译级**：`AURADSP_HAL_MC` 关闭 → 回到 2ch / mode0 钉死的当前行为。
3. **运行级**：named param `hal.multichannel=0` 强制 PASS_THROUGH，用于现场救火。

引擎零改动是本轮红线；UI 改动独立可回退。

---

## 8. 远期路线：全模式与桌面端看齐

| 形态 | 多声道天花板 | 多采样率天花板 | 与桌面对齐的前置 |
|---|---|---|---|
| Rootless（独占/Shizuku/系统全局） | **2ch**：AudioPlaybackCapture 是系统混音面，且 Kotlin 泵固定 `CHANNEL_*_STEREO` | **48k**：捕获面只有这一档可靠 | 需绕开捕获（USB/AAudio 直通）或系统级注入；短期只能"诚实标注" |
| Root 经典 | 8ch（本轮） | 8k–192k（本轮） | 本轮完成即对齐 |
| Root 增强 | 8ch，per-session 各自格式 | 同上 | 本轮 + 守护进程参数回放放行 `channels.mode` |
| system_fx | 立体声（DynamicsProcessing） | 固定 | 仅 EQ 类能力，不追求对齐 |
| USB HiFi DAC（M-A6） | 视 DAC 能力（2–8ch） | 需 UAC2 + AAudio Exclusive + 动态率 | 引擎重建能力（本轮 P2）是前置 |
| HDMI | 6/8ch | 48/96/192k | 依赖本轮 HAL 多声道 |
| 蓝牙 | A2DP 2ch；SCO 单声道 | 44.1/48k；SCO 8/16k | 单声道走直通（引擎无 1ch 几何） |

结论：**本轮是"全模式对齐"的地基**——HAL 侧的重建与几何能力一旦成立，HDMI/增强模式直接复用；Rootless 的天花板由 Android 捕获 API 决定，只能靠能力边界诚实化，不靠改 HAL。

> **多声道的隐藏前置（AOSP 源码已证，§6.2 F4）**：`createEffect` 把效果挂在**指定输出 io 的线程**上；session 0 的 io 由 `AudioSystem::getOutputForEffect()` 决定（`AudioFlinger.cpp:4419-4424`），实际就是主输出。因此"支持 6/8ch"= HAL 接受宽度 **+ 挂到正确的输出**：HDMI/USB 阶段应优先走 **设备级效果**（`AUDIO_SESSION_DEVICE` → `DeviceEffectManager`，`AudioFlinger.cpp:4430-4445`），其次才是按 io 重新 attach。否则会出现"HAL 支持了但没挂上"的假象。

---

## 9. 开放项与未验证项

### 9.1 待拍板（已全部裁定，2026-12-06 21:00）

| # | 问题 | 裁定 |
|---|---|---|
| 1 | 6/8ch 物理出口 | 无 HDMI/USB 多声道设备 → 主机夹具 + 引擎直喂（`test/data` 的 5.1/7.1 文件）为准 |
| 2 | `mode` 默认值 | 全局一份，与桌面一致 |
| 3 | 1/3/5/7ch 是否补零 | 不做，保持 PASS_THROUGH |
| 4 | 采样率是否 UI 可选 | 不可选：置灰/禁用但**样式不动**，显示系统会话实际值 |
| 5 | 断音是否写进 UI | 不写；只写进验收 AC-07 |
| 6 | P2 验收环境 | 接受主机夹具 + P-029 引擎证据 |

### 9.2 未验证项（不得当作已成立）

1. ~~框架在改率/改宽/改帧数时的真实调用序列~~ **已由 AOSP android16-release 源码定案（§6.2）：线程采样率不可变、换格式=换输出=换线程；H2 降级为防御性实现**。
2. 手机内置输出上 44.1k/96k 是否可达（mixer 率通常恒 48k）——**已实测：不可达**（§2.6，speaker/earpiece 仅 48k）。
3. 框架是否把 6/8ch 真实送进 effect 链——**未验证**，需 `dumpsys media.audio_flinger` + 6ch 输出设备；且按 F4 还需 App 对新 io 重新 attach。
4. `reopen()` 换宽是否被框架调用——**未验证**，故不实现。
5. `dumpsys` 中 underrun 字段拼写与语义（Android 16 与文档可能不一致）——**未验证**，取证时现场核对。
6. 蓝牙 A2DP 的动态率档（LDAC/aptX Adaptive）是否走同一 Effect Chain——**未验证**，是本机唯一可能的非 48k 入口。

---

## 10. 维护规则

- 每期开工前把 §5 对应行补成可勾选清单，收尾回填提交号与真机证据路径（`test/date/YYYY-MM-DD/…`）。
- §6.2 的取证结果必须写回本文，假设与实测分开标注；框架行为一旦证实与假设不符，先改设计再动代码。
- 本文与四模式方案、Android-Next 的阶段表冲突时，以本文为准并同步修正另两份，避免三份文档打架。

---

## 11. P1 实施记录（2026-12-06）

### 11.1 落地清单

| 文件 | 改动 |
|---|---|
| `core/android/hal/include/registrar/GeometryIntent.h`（新增） | 几何命名参数纯规则：`geometryParamKind` / `geometryPayloadOk` / `geometryModeAllowed`，供主机夹具直接编译断言 |
| `core/android/hal/include/registrar/Engine.h` | `session.state` 常量与 `SessionStateFrame`（40 B，`static_assert` 尺寸与 `pinnedGeneration` 偏移）；`IAudioEngine::setGeometryMode/getPinnedGeometry` 带默认实现的虚函数（不破坏其它实现） |
| `core/android/hal/include/registrar/AidlEffectBase.h` | `mPassThrough / mSessionState / mSessionReason / mOpenedRate / mModeIntent`；锁模型注释补"几何重钉只在 `mDataMutex` 内" |
| `core/android/hal/src/AidlEffectBase.cpp` | open 分流（硬拒仅格式/帧数/异宽；1·3·5·7ch、率越界、引擎拒绝 → PASS_THROUGH）；直通数据面不调引擎；几何参数拦截（count 幂等、mode 重钉）；`session.state` 回读；`frameCount≤0` 硬拒并打实际值 |
| `core/android/hal/effect/AuradspEngine.{h,cpp}` | `pinGeometryLocked(channels, mode)`；`setMode`（块锁内重钉）；`getPinnedGeometry`；**reset 保留用户 mode**（修复 RESET 静默回 0） |
| `test/smoke/smoke_android_hal_contract.py` | 新增 A11（12 条源码契约）+ 反向自检 + 1/3/7ch 数据面与 `session.state` ABI 断言 |
| `test/smoke/smoke_android_hal_engine_host.py` | 新增 W13（mode 重钉/重复请求/非法值/重钉后 reset 保留）、W14（`session.state` ABI） |
| `test/smoke/smoke_android_hal_lock_model.py` | S9 按新契约改写；新增 S10（fail-open / 重钉 / 遥测，36 项断言）+ 反向对照 |

### 11.2 验证（lead 独立复跑，非仅采信成员报告）

| 项 | 结果 |
|---|---|
| HAL 构建（NDK r30 / android-34 / arm64-v8a / Release） | rc=0，`libauradsp_effect.so` 36,687,952 B；导出集仍为 `createEffect/queryEffect/destroyEffect` |
| `smoke_android_hal_contract.py` | rc=0，PASS=97，FAIL=0 |
| `smoke_android_hal_engine_host.py` | rc=0，PASS=94，FAIL=0（真实源码 + 真实引擎产物） |
| `smoke_android_hal_lock_model.py` | rc=0，PASS=21，FAIL=0（10 场景全绿；反向 6 判别变红、4 保持通过） |
| UI（`flutter analyze` + `settings_android_mode_test`） | 0 issue；9/9 通过；另跑 settings/l10n/channel 三组 Dart 测试全绿 |

### 11.3 本轮拍板

1. **异宽（in≠out）保持硬拒**：直通无法满足两条 FMQ 的元素数记账，属"要求变声道"，不在本轮。
2. **`frameCount ≤ 0` 硬拒**（不再静默默认 1024）：AOSP `EffectContext::updateIOFrameSize` 对 frameCount 不做校验，0 会得到 0 容量 MQ，属框架异常值；硬拒比默认值更诚实。
3. **`channels.count` 幂等**：同宽 → ok + no-op（App 会话回放每次都带它）；异宽 → 拒绝 + `geometry_mismatch`。
4. **RESET 保留 mode**：mode 不进参数影子、只活在 `mPinned`，重建时按 `mPinned.mode` 重钉。

### 11.4 未做 / 已知边界

- P2 未做：`setParameter(common)` 仍只更新回读（遥测改报 `mOpenedRate`，不报漂移值）；`rebuilding`、`clamped_param_count`、`replay_failed` 恒 0。
- PASS_THROUGH 会话的参数面返回错误（引擎无句柄）；App 是否在直通态缓存参数属 P3。
- UI 钉死态的真机灰态对比度未目检。

---

## 12. P1 真机部署记录（2026-12-06，D2 PLR110 / A16 / **SELinux Enforcing**）

### 12.1 部署结果

| 项 | 结果 |
|---|---|
| 模块 | `auradsp_jdsp` **v0.2.1-p1 (code 15)**，`core/android/ksu_module/out/auradsp_effect_v0.2.1-p1_code15.zip` |
| 挂载 | `/vendor/lib64/soundfx` tmpfs（**不带 context=**）+ 逐文件 `chcon vendor_file`；`/odm/etc/audio_effects_config.xml` bind 成功 |
| HAL | `audiohalservice.qti` 已映射 `libauradsp_effect.so`（`/proc/<pid>/maps` 4 段），工厂 `10 nonProxyEffects`（9 stock + 1 本库），无 `openEffectLibrary` 错误 |
| 待完成 | App attach 与音频路径验证：设备重启后处于 `RUNNING_LOCKED`，无法拉起 App，需解锁后继续 |

### 12.2 部署中发现并修复的两个阻断问题

**① 安装前置：stock 快照**
`ksud module install` 在 soundfx 已是本模块 tmpfs 时会拒绝（`customize.sh` 要求 `$MODPATH/soundfx_orig` 存在，而新包内没有该目录）。正确顺序：**卸载旧模块 → 重启回 stock → 安装新包 → 再重启**。直接覆盖安装必失败。

**② Enforcing 下 tmpfs `context=` 挂载让所有 soundfx 库加载失败（严重）**
- 现象：`AHAL_EffectFactoryQti: openEffectLibrary: dlopen failed, err: dlopen failed: unable to fstatfs file for the library ".../libreverbaidl.so": Permission denied` —— **连高通原厂库也一起失败**，工厂从 10 掉到 3，等于把整机音效打掉。
- 根因：`mount -t tmpfs -o context=u:object_r:vendor_file:s0` 在 Enforcing 下使该文件系统的 fs context 变成 `vendor_file`；HAL（`hal_audio_default`）对库文件 `fstatfs` 需要 `tmpfs filesystem getattr`，缺规则即 EACCES。此前记录 D2 为 Permissive，所以历史上未暴露。
- 修复：① `post-fs-data.sh` 改为**默认 tmpfs 挂载**，拷完后逐文件 + 目录 `chcon vendor_file`（原本已有）；② `sepolicy.rule` 增加 `allow hal_audio_default tmpfs filesystem getattr`。
- 验证：Enforcing 下重挂后 HAL 重新映射本库、工厂恢复 10 nonProxyEffects、无 dlopen 错误。

### 12.3 教训（写进维护规则）

1. **D2 已不是 Permissive**：任何模块脚本改动必须在 `getenforce=Enforcing` 下验证，Permissive 通过不等于可用。
2. 部署前先确认 `/data/adb/modules/auradsp_jdsp/remove` 与 soundfx 挂载状态；覆盖安装不可行。
3. 任何"挂载后所有库都失败"的现象，先 `umount` 恢复原厂，再查 avc/`fstatfs`，不要在挂载态反复重启 HAL。

### 12.4 解锁后真机验收（2026-12-06 21:47）

| 项 | 结果 | 证据 |
|---|---|---|
| 模块版本 | v0.2.1-p1 (code 15) | `/data/adb/modules/auradsp_jdsp/module.prop` |
| 效果挂载 | 成功，经典模式 session 0 | `open: sr=48000 inF=1920(ch2) outF=1920(ch2)`；`open: OK, effect attached (session=processing reason=0 2ch/48000Hz)`（P1 新日志格式） |
| 参数回放 | 正常，逐条 `setParameter: named …` | logcat `JDSP_Registrar` |
| 数据面 | `dataPlane: in=3840 outW=7680`；`engine 1s: in=0.196 out=0.196` | 3840 = 1920×2，符合 2ch/1920 帧 |
| underrun | 活跃线程 `underruns=0`（overruns=3 为静音期常态） | `dumpsys media.audio_flinger` |
| 崩溃 | 无 tombstone、无 FATAL | logcat |

**结论**：P1 在 2ch/48k 基线路径上无回归，`session.state` 新日志与几何一致。

**UI 真机目检（重新构建并安装 debug APK 后，2026-12-06 21:51）**：

- 设备原装 APK 是改动前构建（versionCode 2001），直接装 debug 包报 `INSTALL_FAILED_VERSION_DOWNGRADE`，用 `adb install -r -d` 覆盖（保留数据）。
- 采样率卡：44.1K/48K/96K **三档全部置灰**（选中 48K 为暗色高亮），说明行「系统会话实际：48000 Hz · 由系统会话决定，暂不可调」；布局、字号、标签与改动前一致。
- 声道卡：数量（自动/2.0/4.0/5.1/7.1）与模式（矩阵下混/离散逐声道）**全部置灰**，说明行「宽度由系统会话决定（当前 2 声道）」「系统级多声道支持落地后，声道模式才可调整」；填充开关保留可用。
- 顶栏状态「处理中」，与 HAL attach 状态一致（无"显示处理中实则直通"）。

**未完成**：
- earpiece 48k/1ch 的 fail-open 未做真机触发（需要通话路由），当前依赖主机夹具 S10 覆盖。
- `channels.mode=1` 的真机逐声道验证需 6/8ch 输出，本机不可达（§6.3）。
- 设备当前装的是 **debug APK（versionCode 1）**，后续正式包需用 release 构建覆盖。

---

## 13. P2 实施记录（2026-12-06）

### 13.1 实现形态（按 AOSP 定案收敛为防御性路径）

| 步 | 线程 | 行为 |
|---|---|---|
| T0 | binder `setParameter(common)` | 率相同 → 仅回读；不同 → 原子置 `mBypass` + 记录 `mPendingRate` + 唤醒重建线程，**立即返回 ok**（不做 create/destroy） |
| T1 | 音频线程（下一块） | 见旁通 → 整块原样回写，`consumed==produced`，不调引擎 |
| T2 | 重建线程 | 等一个块（`mBypassBlocks` 前进，上限 250 ms）→ 取 `mDataMutex` → `AuradspEngine::reconfigure(newRate)` |
| T3 | 重建成功 | 更新 `mOpenedRate`、清旁通、`state=processing`、`mHasViz=false` |
| T4 | 重建失败 | 保持旁通、`state=degraded/engine_reject`、该率 60 s 内不重试；**绝不回旧率引擎** |

- `reconfigureLocked`：**先建新句柄并钉住 → 重放参数影子 → 再销毁旧句柄**（保证 `reset()` 失败仍保留原实例）；重放条数经 `replayTotalCount/ReplayedCount/FailedCount` 暴露，`session.state.replay_failed` 如实上报。
- `reset()` 改为 `reconfigureLocked(mRate)` 薄封装，行为不变。
- 生命周期：`open()` 拒绝残留重建线程（close/open 竞态不双开）；`close()` 先置旁通 → 翻 INIT → join 重建线程（不持 `mMutex`）。

### 13.2 验证（lead 独立复跑）

| 项 | 结果 |
|---|---|
| HAL 构建 | rc=0，`libauradsp_effect.so` 36,718,384 B，导出仍 3 个 |
| `smoke_android_hal_contract.py` | PASS 107 / FAIL 0（新增 A12 九条） |
| `smoke_android_hal_engine_host.py` | PASS 124 / FAIL 0（W15：96k/44.1k 重建、mode 保留、影子重放） |
| `smoke_android_hal_lock_model.py` | 11 场景全绿（S11 45 项）；反向 7 判别变红 |

### 13.3 取舍与已知边界

1. **不做 slot / 无锁双引擎**：AOSP 已证同会话不会换率，按"旁通 + 短断音"实现（owner 已授权）。
2. 重建失败时旧句柄保留但**永久旁通**，到 close 才销毁（等价"停车"，避免在失败路径碰句柄）。
3. `clamped_param_count` 仍为 0（新率频率钳制分析留 P3），代码内已注明。
4. `rebuilding` 窗口 `reason=none`（跨进程 ABI 无 reconfig 枚举，未新增值）。
5. TSan 未跑（Windows 主机）；建议 CI Linux 侧跑 `JDSP_LOCK_MODEL_TSAN=1`。
6. AC-07 的断音上界（≤300/600 ms）仍只有夹具证据，真机取证待 6/8ch 或 USB/HDMI 场景。

---

## 14. P3 实施记录（2026-12-06）

### 14.1 会话遥测接入（`session.state`）

- **通道**：复用既有通用命名参数读取（`rootEffect.getParam('session.state', 40)`），**不改 Kotlin、不新增 MethodChannel 协议**。
- **解析**：`state_audio_android.dart` 内 `AndroidSessionState.parse`，40 字节小端，字段与 HAL `SessionStateFrame` 逐字节对齐；坏帧/短帧保持上一次值（不清空）。
- **节流**：搭在 40 ms 的 viz 轮询上，每 12 tick（≈480 ms）读一次；只有显示相关字段变化才 `_notifyUi()`。
- **真值优先**：`engineRate` / `displayChannelCount` 在 Root 且会话值 >0 时用会话值，否则回落常量；Rootless 行为不变。

### 14.2 UI 诚实化

| 场景 | 文案/表现 |
|---|---|
| processing | 系统会话实际：{rate} Hz · 由系统会话决定，暂不可调 |
| rebuilding | 正在按新采样率重建会话…（{rate} Hz） |
| pass_through / degraded | 已旁通（原因）· 会话 {rate} Hz；原因映射：宽度不支持 / 采样率超范围 / 引擎未就绪 / 宽度不可原地改 |
| replayFailed > 0 | 采样率卡下增一行「{n} 项参数未回放成功」 |

### 14.3 可视化归零（owner 2026-12-06 追加）

统一走 `_clearVizState()`（`vizHub.clear()`，电平回地板、频谱全零），不另造实现、不改 3 s 静默阈值：

| 触发 | 实现 |
|---|---|
| 关电源 / 停用 | `_stopRootEnhancedWatcher()`、`_detachSystemFxQuiet()`、`_startRootEnhanced` 作废分支各清一次（`_detachRootEffectQuiet` 经前者覆盖，不重复清） |
| 切模式 | 既有 `_syncVizSourceOnSwitch()` |
| 换率 / 换宽 | `_applyRootSessionTelemetry` 边沿：`rate`/`channels` 变化清一次 |
| 进入非处理态 | 同上：`processing → pass_through/degraded/rebuilding` 清一次；同态持续与首帧不清 |
| 长时间无声 | 既有 3 s 看门狗；已确认 HAL 帧走 `_onMessage` 更新 `_vizLastFrameAt`/`_vizSilentSince` |

### 14.4 验证

| 项 | 结果 |
|---|---|
| `flutter analyze` | 0 issue |
| `android_session_state_test.dart` | 25 项全过（含 4 项边沿清屏用例） |
| `settings_android_mode_test.dart` | 12 项全过 |
| 真机（D2，P3 APK） | 播放中电平有值、状态「处理中」；关电源后状态「旁路」、电平条全空；可视化页显示「空闲 — 无音频流经引擎」，L/R = **-INF dBFS** |
| 全量冒烟（提交前） | PASS 234 / SKIP 8 / FAIL 0 |

### 14.5 未覆盖

1. `_detachSystemFxQuiet()` 的清屏无单测（夹具只注入了 RootEffectPort，注入 SystemFx 端口要改 AppModel 构造签名，超出本轮范围）。
2. `_startRootEnhanced` 作废分支的清屏无单测（fake 端口 `startWatcher` 即时返回，纯 Dart 卡不住该竞态）。
3. `clamped_param_count` 仍恒 0，频率钳制分析未做。
