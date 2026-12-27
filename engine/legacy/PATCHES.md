# engine/legacy/ 补丁登记（PATCHES.md）

> 铁律 §3.3：上游源码原则上原样整合；确需扩展时打 `[PATCHED-AuraDSP P-xxx]` 标记补丁，
> 逐条登记于本文件（位置 / 动机 / 影响面 / 上游同步冲突风险）。禁止无登记的隐式修改。
>
> **编号是唯一真相源**（D6，2026-10-24）：`P-NNN` 单调递增、永不复用，每条在下方有
> `## P-NNN` 章节。工程专项代号（`B1-c` / `D7` / `Z13` / `M3.5-c` …）一律**降级为别名**，
> 写在编号之后（如 `P-018 B1-c`），只用于和审查报告章节对照，**不再单独充当编号**。
> 收录口径（RV18-ENG-30 订正；2026-12-28 按各条「位置」全量复核）：门禁 G2 只认代码标记——
> 不论目录，代码里有 `[PATCHED-AuraDSP P-NNN]` 就必须在本册有 `## P-NNN` 章节，所以本册不只收 legacy 改动。
> **纯非 legacy 条目**（改动全在 `engine/legacy/` 之外：app/UI、参数表、预设、探针、桥、自研 DSP 链）：
> P-026～P-032、P-035、P-040～P-043、P-047、P-101、P-102、P-104、P-105、P-113、P-124、P-125——
> 历史混入本册，保留编号不迁移；其余条目都含 `engine/legacy/` 改动（不少同时改了宿主侧，不逐条区分）。
> 订正：旧口径把 P-103 记作非 legacy（`CompBandParams.kneeDb` 在 `jdsp_header.h`），并漏了
> P-030／P-035／P-124／P-125。新条目非 legacy 改动应登记到对应审查册；若代码里仍打了标记，按 G2 在本册登记。
>
> 门禁 `tools/gates/patch_id_scan.py`（随 `smoke_d6_patch_ids.py` 运行，即 `gate all` 的一环）强制六件事：
> G1 每个代码标记必须紧跟 `P-\d{3}`；G2 该编号必须在本文件有 `## P-NNN` 章节；
> G3 同一别名不得映射到两个编号；G4 本文件不得有重复的 `## P-NNN` 章节；G5 代码文件读取失败即报错；
> G6 每条登记至少要有一处以它开头的代码标记（预留编号等例外列在门禁的 `REVERSE_ALLOWLIST` 并写明理由）。
> 注意 G6 只认标记里的**第一个**编号：`[PATCHED-AuraDSP P-096/P-098/P-099]` 只给 P-096 记账，
> 其余编号要各自另起一处标记。

## P-001 liveprogWrapper.c — 宿主滑块注册（2026-10-09）

- **位置**：`jdsp/Effects/liveprogWrapper.c` `LiveProgLoadCode()`，`NSEEL_init_memRegion` 之后、编译之前。
- **动机**：为 AuraDSP engine_api 的 `liveprog.param1..8` 提供宿主变量。NSEEL 的
  `NSEEL_VM_freevars` 会在每次加载代码时清空注册表，因此滑块注册必须紧跟
  `init_memRegion` 重做——放在调用方（engine_api）无法满足"编译前"时序。
- **内容**：编译前 `NSEEL_VM_regvar("slider1".."slider8")`，初值 0。
- **行为影响**：脚本里可直接读写 `slider1..8`（EEL 变量），未引用的滑块无副作用。
- **上游同步冲突风险**：低（插入块独立，上游 `LiveProgLoadCode` 结构稳定）。

## P-002 stereoEnhancement.c + jdsp_header.h — 分带展宽（2026-10-09）

- **位置**：struct `stereoEnhancement` 加 `bandMix[5]`/`bandMixUsed`；`StereoEnhancementRefresh` 重置标志；`StereoEnhancementProcess` 分带路径；新增 `StereoEnhancementSetBandMix/UseUnifiedMix`。
- **动机**：M5 声场细化（用户诉求：iZotope Imager 式频带宽度）。上游 5 个子带共享单一 mix，无法分带调节。
- **行为影响**：`bandMixUsed=0`（默认/Refresh 后/UseUnifiedMix 后）与上游逐字节一致；宿主显式 SetBandMix 后按带取值。gain 补偿沿用统一公式（分带时不二次补偿，UI 负责提示）。
- **上游同步冲突风险**：中（改了 struct + Process 核心行；上游若重构此文件需人工合并）。

## P-003 — 保留编号：LiveProg 编译错误行列号 vendor 补丁尚未落地

- **状态**：该编号已在 `docs/UI-六页架构与M3.5重排序方案.md:66、75`
  中规划为二期工作，源码中暂无对应补丁。
- **登记目的**：避免把编号空缺误读为登记遗漏。

## P-004 jdsp_header.h + jdspController.c — 表驱动处理链（2026-10-09）

- **位置**：
  `JDSPChainItem`、`chain[16]`、`chainLen`、`JamesDSPRebuildChain`；
  12 个 stage 封装和默认处理顺序。
- **内容**：
  每个 stage 的 enabled 判断收进对应 stage 函数；
  `graph.order` 必须恰好包含全部 12 个 stage 各一次，否则拒绝并且保持原表；
  convolver/ddc/liveprog 逐段加解锁。
- **行为影响**：
  输出级和处理顺序可重建，非法顺序不会部分生效。
- **上游同步冲突风险**：中（处理主循环结构已改，合并上游改动时需要人工核对）。

## P-005 jdsp_header.h + jdspController.c — 卷积干湿比（2026-10-10）

- **位置**：struct 加 `auraConvScratch / auraConvWet / auraConvDry / auraConvMixUsed`；
  `stage_conv` 在 `auraConvMixUsed && auraConvScratch` 时改走"留干信号 → 卷积 → 按系数混合"。
- **动机**：M5-3 脉冲响应混合比例（上游卷积只能全湿输出，无法与干信号混合）。
- **scratch 归属**：由宿主提供并在 `JamesDSPInit` **之后**绑定
  （`JamesDSPInit` 内部 `memset(jdsp,0,sizeof)` 会清掉提前写入的指针——实测踩过）。
- **行为影响**：`auraConvMixUsed=0`（默认）时 `stage_conv` 与上游逐字节一致；
  仅让能且 mix<1 时启用混合路径（每块两次 memcpy 的开销）。
- **上游同步冲突风险**：低（结构体加字段 + 单函数分支）。

## P-006 jdsp_header.h + multimodalEQ.c — EQ 卷积器双缓冲（2026-10-10）

- **位置**：MultimodalEQ 新增 convB / activeConv / convProcCount / convSwapProc；
  MultimodalEqualizerConstructor 与 Destructor 增删 convB 的 Init/Free；
  MultimodalEqualizerAxisInterpolation 改为重建到非活动实例并原子换指针；
  MultimodalEqualizerProcess 改用 activeConv
- **症状**：操作 EQ 时爆音。eq.curve 经 auradsp_set_param 在驱动 WASAPI 的线程上
  调用 MultimodalEqualizerAxisInterpolation（makima + 最小相位 IR + FFT 卷积刷新，约 760µs），
  而同一线程的音频回调正在 FFTConvolver2x2Process(&mEQ.conv, ...)
- **根因**：重建与处理**操作同一个卷积器对象** ——
  刷新方覆写 _segmentsIRRe/Im、_current、_overlap，处理方读的是同一个对象。
  ctrl_mutex 明确不挡 process。
  **注意措辞更正（2026-10-10 复盘）**：这**不是跨线程数据竞争**——
  `setParamStr` 与 WASAPI 音频泵同属 `audio_isolate.dart` 的同一个 isolate
  （`case 'setParamStr'` :739 与 `pump()` :1154 同函数，:1250 由
  `unawaited(pump())` 启动），Dart isolate 单线程 ⇒ 两者同 OS 线程。
  真实成因是 ① 每次重建**阻塞音频泵**约 760µs，导致回调赶不上；
  ② 重建对象与处理对象**重叠**（同一块内存先被刷新再被处理）。
  该补丁消除了②并把①移出关键路径，价值成立；「数据竞争」的原始措辞是错的。
- **改动**：mEQ 内预分配 conv / convB 两个卷积器 + activeConv 指针。
  控制线程在非活动实例上完成 IR 构建与刷新，随后换指针；
  音频线程块首读一次指针即切到新 IR，块内不再触碰换出的实例
- **生命周期**：两实例均内嵌于 mEQ，由 MultimodalEqualizerDestructor 统一释放，
  **不存在跨线程释放**
- **在途守卫**：convProcCount 由音频线程递增，convSwapProc 记录上次换出时的快照；
  换出后需再跑满 1 块才允许把该实例重新投入重建，
  避免与换出瞬间尚未返回的那次 Process 调用竞争
- **convState 未双缓冲**：已查明 FFTConvolver2x2RefreshImpulseResponse(conv1, conv2, ...)
  中 conv1 仅用作 FFT 暂存（写 _fftBuffer、读 bit/sine），IR 段不更新；
  只有 conv2 才是真正的 IR 存储。故无需为其引入第二份
- **兼容性**：外部调用方无需改动，auradsp_set_param("eq.curve") 语义不变；
  operatingMode != 0 的 IIR 分支未触及
- **标记格式统一（2026-11-24，审查 M10）**：multimodalEQ.c 内的裸标记 `/* P-006：… */` 已改标准格式 `[PATCHED-AuraDSP P-006]`。

## P-007 multimodalEQ.c — EQ 频率轴按实际 Nyquist 收尾（2026-10-10）

- **位置**：两处 jdsp->mEQ.freq[NUMPTS + 1] = 24000.0
  （MultimodalEqualizerConstructor 与 MultimodalEqualizerAxisInterpolation）
- **症状**：采样率低于 48kHz 时，EQ 曲线最末端锚点超过 Nyquist。
  44.1kHz 下 Nyquist 为 22050Hz，硬编码的 24000 越界。
- **改动**：改为 (double)jdsp->fs * 0.5，按实际采样率取 Nyquist。
- **配套**：P-006 已把 auradsp_engine.cpp 侧 eq.curve 的频点也按
  sample_rate * 0.5 钳位，两端一致。
- **兼容性**：freq[NUMPTS]（用户最末点）已由引擎侧钳到 
yquist * 0.999，
  故 freq[NUMPTS] < fs * 0.5 恒成立，单调性不被破坏。
- **标记格式统一（2026-11-24，审查 M10）**：multimodalEQ.c 内两处裸标记 `/* P-007：… */` 已改标准格式 `[PATCHED-AuraDSP P-007]`。

## P-008 jdspController.c — 块长抖动抑制：不再无谓重建卷积器（电平抖动 / 卡顿修复，2026-10-12）

- **位置**：`jdspController.c` 的 `pfloat32Multiplexed()` 内 `if (jdsp->blockSize != n)` 分支
- **病因**：只要块长变化，就无条件调 `JamesDSPRefreshConvolutions()` →
  `Convolver1DLoadImpulseResponse(updateOld=0)` → 析构并重建全部卷积器
  （重做全 IR 的 FFT + 分段选择）。而 AuraDSP 的 WASAPI 泵传入
  `n = min(avail, max_block)`，`avail` 随 padding 逐轮抖动，于是**几乎每轮都重建**。
  实测（`tools/probe/probe_ir_stability.py`，0.5s / 48kHz IR）：

  | 块长 | 中位耗时 | 输出 RMS |
  |---|---|---|
  | 恒定 1024 | 0.160ms | 0.5607 |
  | 1024/900/700 抖动 | **4.050ms（25×）** | **0.4360（低 22%）** |
  | 1024/1023（差 1 样本） | **3.958ms（25×）** | **0.4577（低 18%）** |

  即用户反馈的「启动后播放长时间声音，会周期性声音断续或者变小或者卡顿」：
  重建既吃满 CPU 预算（卡顿），又重置卷积状态把湿信号尾巴截断（变小 / 断续）。

- **上游原意图**：组件说明里写着 "update convolution object to **maximize performance**"
  —— 所以这里的块长变化是**性能优化触发器**，不是正确性要求：
  `FFTConvolver2x2Process` 以输入 FIFO 逐块消化（`while (processed < len)`），
  任意 `len` 都输出正确 —— 所以**不重建也不会牺牲正确性**，只需消除抖动。

- **修改**：把重建条件改为**量级滞回** —— 仅当块长跨越 2 倍（`n >= old*2 || old >= n*2`，
  含 `old == 0` 首次）时才重建。`blockSize` 仍照常更新（被 `selectConvPartitions` 等读取），
  只是不再因此触发重建。

- **验收**：`test/smoke/smoke_ir_block_jitter.py`（已挂 runner）—— 抖动块长时中位耗时放大 < 3×
  且输出 RMS 偏差 < 2%；移除 P-008 后该用例报「中位耗时放大 26.7x —— 卷积器仍在重建」。

> **superseded 附录（2026-12-24）**：块长变化触发卷积器重建的逻辑已由 P-060 移除
> （所有 PCM 入口不再因块长变化调用 `JamesDSPRefreshConvolutions`，RT 不重建）；正文保留作历史。

## P-009 jdspController.c — 取消容量内块长变化的卷积器重建（P-008 的残留修复，2026-10-12）

- **位置**：`jdspController.c` 的 `pfloat32Multiplexed()` 内 `if (jdsp->blockSize != n)` 分支
- **病因**：P-008 的 2 倍量级滞回仍允许大幅可用帧变化触发重建。WASAPI 可用帧数可以从
  接近满块跌到不足一半，例如 `1024 → 512`，于是仍会周期性析构并重建全部卷积器。
  实测（0.5s / 48kHz IR，`test/smoke/smoke_ir_block_jitter.py`）：
  `1024/512` 中位耗时放大约 20 倍，输出 RMS 只剩约 0.43。
- **修改**：只在真正扩大卷积器容量（`oldBlockSizeMax < n`）或首次初始化时才重建。
  `jdsp->blockSize` 仍照常更新，但它不再是触发重建的充分条件。
- **验收**：回归用例新增 `1024/500` 与 `1024/300` 两种大幅块长变化，中位耗时放大 < 3×；
  用临时屏蔽重建触发条件的版本验证该用例仍会变红。

> **superseded 附录（2026-12-24）**：同 P-008，块长变化重建已由 P-060 移除；正文保留作历史。
## P-010 jdsp_header.h + jdspController.c — 每效果输出增益门 + 自动增益补偿（2026-10-13）

- **位置**：jdsp_header.h 的 JamesDSPLib 结构体（P-004 的 chain/stagePeak 段后）、
  jdspController.c 的 stage 封装与 setter 区。
- **功能**：为 vendor 链内的 tube/comp/bass/eq 四个效果提供
  (a) 输出增益门（fxOutGain，线性，控制线程写/RT 读，x86 对齐 float 原子），
  (b) 自动增益补偿 leveler（fxAutoGain 开关 + 平滑 RMS 比：输入/输出各 5% 每块平滑，
  补偿增益 10% 每块，±12dB 限幅），全部在对应 stage 包装器内效果处理后原位应用。
- **RT 安全**：stage_rms/stage_apply_fx_gain 纯乘加，无分配无锁；fxAG* 状态 RT 独占；
  开关切换时控制线程重置平滑状态（JamesDSPSetFxAutoGain）。
- **新增接口**：JamesDSPSetFxOutGain / JamesDSPSetFxAutoGain / JamesDSPInitFxGains
  （后者在引擎 create 的 JamesDSPInit 后调用，默认输出增益 1.0、自动补偿关）。
- **配合方**：auradsp_engine.cpp 的 bass/eq/tube/comp.outgain|autogain 参数；
  reverb 的增益/补偿在引擎侧 Freeverb（M5-c，非 vendor）实现，不占 vendor 槽。
- **验收**：test/smoke/smoke_fx_gain.py（输出增益 dB→线性倍率精确命中；自动补偿收敛到输入响度）。
## P-011 jdsp_header.h + Effects/vacuumTube.c — 电子管音色/干湿混合/输出补偿（2026-10-13）

- **位置**：jdsp_header.h 的 VacuumTube 结构体（+character/drywet/outcomp/tapeLp[2]）、
  setter 声明区；vacuumTube.c 的 VTInit/VTProcess/新 setter。
- **功能**：(a) character 0 Triode（旧行为逐位一致）/1 Pentode（谐波x1.8+trim 0.8）/
  2 Tape（谐波x0.5+湿信号一阶 HF 阻尼 coef 0.5+trim 1.05）；
  (b) drywet 干湿混合（0=干声直通，1=全湿=旧行为；in-place 别名安全，dry 取当期输入样点）；
  (c) outcomp 输出补偿 dB（±12，只作用于湿信号，块首一次 pow）。
- **RT 安全**：查表分支+乘加+自有状态，无分配无锁无 syscall；控制线程写对齐 int/float
  （与既有 pregain 同模式）；VTInit 只清 tapeLp 不碰用户值（开关不丢档）。
- **新增接口**：VacuumTubeSetCharacter / VacuumTubeSetDryWet / VacuumTubeSetOutComp。
- **配合方**：engine 的 tube.style|mix|compensation 参数（apply_tube 每次推送，create 即默认全湿 0dB）；
  默认 drywet 由引擎推送 1.0（vendor 零初始化为 0=干声直通，fail-open 安全）。
- **验收**：test/smoke/smoke_tube.py（谐波谱随 style 可测变化；mix=0约等于直通；compensation 电平精确命中；
  三档 RMS 正负1dB 内响度中性）。

## P-012 jdsp_header.h + jdspController.c — 输出限幅器总开关（2026-10-15）

- **位置**：`JamesDSPLib` 加 `int limiterEnabled`（`[PATCHED-AuraDSP P-012]`）；
  `JamesDSPInit` 内（memset 之后、JLimiterInit 之旁）置 1；
  `stage_output` 包络增益分支 gated（关时 `gR=1.0`，只做 postGain）。
- **动机**：`limiter.enable` 此前只存引擎侧标志、无任何落地——UI 开关是摆设，
  且延迟上报（engine_chain 按此 bit 加 2ms）与实际行为脱节。
- **行为影响**：默认 1，与上游逐位一致（初始化顺序：memset→置1，无 P-005 式踩踏）；
  关时跳过包络跟踪与增益衰减，postGain 照常。
- **配合方**：`auradsp_engine.cpp` 的 `limiter.enable` 分支同步写 vendor 标志。
- **上游同步冲突风险**：低（加字段 + 单函数分支；上游若重构 stage_output 需人工合并）。
- **验收**：热信号过载干湿对比（见 smoke_limiter.py，下述）。

## P-013 jdspController.c + jdsp_header.h — 上层效果器 id 列表过滤层（2026-10-16）

- **位置**：`jdspController.c` 新增 `JamesDSPFilterVendorOrder()`（`JamesDSPRebuildChain` 之后）；
  `jdsp_header.h` 对应 `extern` 声明（`[PATCHED-AuraDSP P-013]`）。
- **动机**：App 的「处理顺序」页下发的是**全量**效果器 id（19 个，含 gate/filter/dyneq/
  bassmono/haas/exciter/loudness 七个自研 stage，它们在引擎自己的 `process_stereo_chain` 上，
  不归 vendor 链管）。原调用方把这份原样喂给 `JamesDSPRebuildChain`，而后者只认
  `kAuraStages` 的 12 个 id 且要求「恰好各一次」→ 任何来自 App 的载荷都必然
  `found<0` 返回 -1：用户拖拽的顺序被**静默丢弃**，引擎永远跑默认序，
  而 UI 显示的顺序与实际执行不一致。
- **内容**：保序抽取已知 id、去重、丢弃未知 id、容忍首尾空白；`output` 位置由本函数
  钉死在末尾（输入里出现也一律跳过后再追加，否则会被吞掉、过滤结果只剩 11 个 id）。
  集合仍不完整时交由 `JamesDSPRebuildChain` 按原语义拒绝。
- **行为影响**：`ids=NULL`（默认序）路径完全不变；纯 12-id 合法列表过滤后逐字节相同；
  新增的是「含未知/重复 id 的列表也能被正确消化」这一能力。
- **配合方**：`engine/auradsp_engine.cpp` 的 `graph.order` 分支先过本函数再重建链。
- **上游同步冲突风险**：低（纯新增函数 + 一条 extern，不改任何既有逻辑）。
- **验收**：`test/smoke/smoke_graph_order.py` —— App 19-id 载荷 rc=-1→0；
  eq 移到 liveprog 之后峰值 1.0→3.198（证明重排真实生效，非纸面接受）。

## P-014 liveprogWrapper.c — 迁移后路径注释纠偏与标记补编号（2026-10-16）

- **位置**：`jdsp/Effects/liveprogWrapper.c` `LiveProgLoadCode()` 内 P-001 注释块
  （原 L46-L49）。
- **动机**：Phase 1 收编（`vendor/libjamesdsp` → `engine/legacy/`）后，注释内指引路径
  `core/desktop/vendor-src/libjamesdsp/PATCHES.md` 失效；且 P-001 原标记只有日期、
  缺 `P-xxx` 编号，不符合登记簿铁律的双要素格式。
- **内容**：注释路径改为 `engine/legacy/PATCHES.md` 并追加
  `[PATCHED-AuraDSP 2026-10-16 P-014]`；P-001 标记补编号为
  `[PATCHED-AuraDSP 2026-10-09 P-001]`。纯注释，无生成代码差异。
- **行为影响**：无（comment-only）。
- **上游同步冲突风险**：低（单注释块；上游若重写 `LiveProgLoadCode` 需人工合并）。
- **验收**：`git diff` 仅注释行；引擎重建 + `python test/runner.py --smoke` 全绿。
- **同日登记簿自维护**（随本条一并落地，不另占编号）：
  ① 铁律模板统一为双要素 `[PATCHED-AuraDSP <日期> P-xxx]`
  （消除与 `engine/AGENT.md` §4 的格式矛盾——2026-10-16 全局审查 m1 根因）；
  ② 清理 P-006/P-007/P-010 条目内历史反斜杠转义事故遗留的控制字符
  （BEL/BS/FF/TAB 共 15 字节）及 P-013 段混合行尾（20 处裸 LF），
  按源码语义复原为 `activeConv`/`auradsp_*`/`fxOutGain`/`fxAutoGain`/`fxAG*`/
  `bit/sine`/`freq[NUMPTS]`/`test/smoke/...`；
  ③ 文件标题由 `vendor/` 更正为 `engine/legacy/`。

## P-015 stereoEnhancement.c — 平滑等功率增益补偿（2026-10-17）

- **位置**：`jdsp/Effects/stereoEnhancement.c` `StereoEnhancementSetParam`。
- **动机**：原算法在 `mix=0.5` 处硬性将输出增益放大至 2.0 倍 (+6 dB)，导致用户拖动立体声展宽滑块时音量剧烈暴冲暴跌，体验失真（被误解为音量调节器）。
- **内容**：采用平滑抛物线等功率增益补偿 `1.0f + 0.75f * (x * (1.0f - x))`，在 0.5 处温和补偿约 +1.4 dB 以弥补中央直达声能量分散，两端平滑归一到 1.0。
- **行为影响**：消除 +6dB 音量突跳，立体声展宽调节过程总声能主观保持恒定。
- **上游同步冲突风险**：低（单函数 4 行修改）。
## P-016 B1 liveprogWrapper.c + jdspController.c + jdsp_header.h — liveprog 影子 VM 编译，RT 零锁等待（2026-10-24）

- **位置**：`jdsp/Effects/liveprogWrapper.c` 全文件重写（影子槽编译 + 原子换指针）；
  `jdspController.c` `stage_liveprog` enabled 判断内移 + `kAuraStages` liveprog lock 1→0；
  `jdsp_header.h` `LiveProg` 加 `retiredAt`、`JamesDSPLib` 的 `eel` 值改指针 +
  新增 `eelSlots[3]`/`eelProcCount`/`eelSwapProc`/`eelInFlight`、新增 `LiveProgUnload` 声明；
  `engine/chain/engine_chain.cpp` `lp_refresh_sliders` 适配指针；`engine/engine_param_table.h`
  `set_liveprog_unload` 改走 API（不再越层写字段）。
- **动机**（全量审查 B1/P0）：原 `LiveProgStringParser` 持 `jdsp_lock` 做
  `NSEEL_code_compile ×2`（大脚本实测 ~26ms，用户自述可达 ≥2s），而 RT 的
  `stage_liveprog` 每块取同一把锁——编译期间 RT 在 `EnterCriticalSection` 上
  无限期等待（无超时/无优先级继承）⇒ 整段音频卡死，即「加载脚本时卡顿」根因。
  Z13 修过同一把锁的数据竞争，但没修**等待时长**。
- **设计**（P-006 mEQ 双缓冲同范式）：3 个预分配 LiveProg 槽（各含独立 NSEEL VM），
  `jdsp->eel` 指向活动快照；控制线程编译进非活动影子槽后原子换指针
  （x86-64 对齐指针存即原子；RT 块首只读一次）。在途守卫双条件任一满足即可复用
  换下的槽：① `eelInFlight == 0`（RT 入口/出口原子增减，证明无在途调用持有旧
  快照——覆盖音频停流时 `eelProcCount` 冻结导致连续加载全部「引擎忙」的可用性洞）；
  ② `eelProcCount >= retiredAt`（换下后跑满 1 块）。两条件皆不满足时有界等待
  500ms 墙钟（`Sleep(1)` 实际粒度 ~5-15ms，按时间收敛而非迭代计数），仍无槽返回
  -4；绝不退化到活动槽原地编译（UAF）。
- **行为影响**：① 加载/重载脚本期间 RT 零阻塞（压测：216 个编译窗口内 RT 产出
  68k+ 块、最大块 0.3-1.5ms vs pre-B1 总产出 400 块、最大块 ~50ms）；
  ② 编译失败时**旧脚本继续运行**（原实现先清旧 code 再编译，失败即静默停效）；
  ③ `liveprog.enable=0` 期间块边界仍推进守卫计数（`stage_liveprog` 恒调用
  `LiveProgProcess`，enabled 判断内移）；④ `liveprog.unload` 语义不变
  （经 `LiveProgUnload` 置活动快照 `compileSucessfully=0`，单次 int 写 x86 原子）。
- **RT 安全论证**：RT 只读 `jdsp->eel`（块首一次）+ 快照内指针字段（换指针后不变），
  唯一可变共享量为 `*vmFs`（srate，单次对齐 float 写）与 `*input1/2`（per-sample
  输入/输出寄存器，本就无锁）——均保持原有 x86 原子级访问语义，未引入新的竞争面。
- **上游同步冲突风险**：中（`liveprogWrapper.c` 为整文件重写，上游若更新需以本版
  为基线人工合并；`LiveProg` 结构体与 `JamesDSPLib` 布局变更需同步）。
- **验收**：`test/smoke/smoke_liveprog_race.py`（新增，runner 已注册）——
  RT×UI 双线程 + 逐块计时 + 编译窗口内产出比 + 旧快照存活语义 + 停流连发加载 +
  有界等待 + 收尾健康，共 17 项断言；反向验证（临时还原 pre-B1 持锁编译）3 项核心
  断言失败（417 块 / 1.6 块每窗口 / 40.8ms 尖峰），证明测试非空转。
  `smoke_liveprog.py` 7 场景全过；全量 python 冒烟 100%；Dart 436/436（串行）；
  flutter analyze 零问题。
- **后续（B1 同法未竟项）**：comp（`CompressorSetParam(forceRefresh=1)` 全量重置，
  Z13 锁保持）与 ddc（`DDCRefresh` free+换 `sosPointer`/`usedSOSCount` 两字段非原子，
  Z14 锁保持）仍持 `jdsp_lock`——两者持锁时长亚毫秒~毫秒级（非秒级），且与
  `JamesDSPSetSampleRate` 的全效果重建共用该锁，列为 B1-b/B1-c 后续专项。

## P-017 B1-b Effects/vdc.c + jdspController.c + jdsp_header.h — ddc 影子视图 + countChars 栈溢出修复（2026-10-24）

- **位置**：`jdsp/Effects/vdc.c` 尾部重写（`countChars` 递归改迭代 +
  `PeakingFilterResampler` 双 malloc 泄漏修复 + 影子视图化）；
  `jdspController.c` `stage_ddc` 恒调 `DDCProcess`（enabled 内移）+
  `kAuraStages` ddc lock 1→0；`jdsp_header.h` `DDC` 结构体缩为仅 `oldFile`、
  新增 `DDCView{sosPointer,usedSOSCount,retiredAt}`/`AURA_DDC_SLOTS(3)`/
  `ddcActive`/`ddcProcCount`/`ddcInFlight`；`engine/engine_param_table.h`
  `set_ddc_load`/`set_ddc_enable` 去 `jdsp_lock` + -4 独立文案；
  `engine/legacy/jamesdsp.c` cmd 1212 路径去锁（Z14 锁不再需要）。
- **动机**（B1 条目预告的 ddc 专项 + 本次新发现的 P0）：① 原
  `DDCStringParser` 持 `jdsp_lock` 解析（大文件 ~7-9ms），`stage_ddc`
  每块取同一把锁——解析期间 RT 排队卡顿（同 B1-a 根因）；② 真正的杀手：
  `countChars` 按字符**递归**计数（深度=剩余串长），VDC 文件 >~107KB 即
  栈溢出崩溃——DDC 工具导出的巨型文件加载必崩；③ `PeakingFilterResampler`
  双 malloc 泄漏（第一次分配被第二次覆盖后永不释放）。
- **设计**（B1-a 同范式）：3 个预分配视图槽，`jdsp->ddcActive` 指向活动视图；
  控制线程解析→装填非活动槽→原子换指针（x86-64 对齐指针存即原子；RT 块首
  只读一次）。在途守卫双条件任一满足即可复用换下的槽：① `ddcInFlight == 0`
  （RT 入口/出口原子增减——覆盖音频停流时 `ddcProcCount` 冻结导致连续加载
  全部「引擎忙」的可用性洞）；② `ddcProcCount >= retiredAt`（换下后跑满
  1 块）。槽内旧数组仅在复用本槽时释放（彼时守卫已保证无 RT 引用）；
  有界等待 500ms 墙钟，仍无槽返回 -4；解析失败保留旧视图（加载失败不静音
  正在生效的校正，同 B1-a）。
- **countChars 修复**：递归→迭代。1.3MB/20000 段 VDC 实测 32.6ms 解析
  不崩；`smoke_ddc_race.py` 回归线 ~260KB（>原崩溃阈值 107KB）。
- **行为影响**：① 大 VDC 解析期间 RT 零阻塞（4s 压测：~500 个解析窗口内
  RT 产出 49k+ 块、99 块/窗、最大块 0.37ms vs pre-B1-b 12.6 块/窗、最大块
  9.41ms=解析持锁时长）；② 解析窗口内旧视图持续生效、换指针后新视图恰好在
  块边界切入（during@old=3/3、after@new=32/32）；③ 音频停流时连续加载
  5 次全部成功（≤8ms/次，`ddcInFlight==0` 守卫；pre-B1 设计下第 3 次起
  计数冻结全「引擎忙」）。
- **测试时间戳归属教训**：采样时间戳若取在 `process` 返回后，「swap 前开始
  （读旧视图指针）、t1 后返回」的跨界块会被误记入 after 窗口带旧增益——
  B1-b 首跑即踩（after=[0.1..0.2] 假失败）。改为**块首时间戳**（=视图指针
  读取时刻）+ during 窗口 1ms 前向裕量（swap 贴近 t1、尾部仅 µs 级），
  两侧断言与 swap 时刻完全解耦，确定性 100%。
- **验收**：`smoke_ddc_race.py` 扩展四段全绿（大文件防崩 / RT 不阻塞 /
  旧视图存活 / 停流连发）；反向验证（临时还原 pre-B1-b 持锁解析 +
  stage lock=1）**3 项核心断言失败**：12.6 块/窗（<30）、最大块 9.41ms
  （≥6ms）、解析期块被锁挡过 swap 点（during@old=0/1）——证明测试非空转。
  阈值标定：≥30/窗（修复后 3.3× 余量；RT 迭代 ~82µs 解释器主导，跨机稳定）、
  <6ms（修复后 16× 余量，且 > CPython GIL 切换间隔 5ms，单次解释器交接
  最多污染 ~5ms 不误报）。`smoke_ddc.py` 2970 加载 0 失败；全量 python
  冒烟 100%；Dart 436/436（串行，干净重跑）；flutter analyze 零问题。
- **契约门禁**：-4 文案按 Part H reason-token 契约三方登记——新 token
  `engine busy`（`kEngineReasonTokens` + `errEngineBusy` 三语 arb +
  引擎侧字面量改为 `<subject>: <token>[ (detail)]` 合规形）；
  `gen_param_contract.py` 再生 fixture（仅哨兵行 param_table 1179→1172）。
  注意：Part H 扫描器只匹配 `set_error(h, "..."` 直接字面量，三元形式
  `set_error(h, cond ? "..." : "...")` 天然绕过扫描——本次主动合规，
  该盲区留待后续专项收口。
- **上游同步冲突风险**：中高（vdc.c 尾部重写 + `DDC` 结构体缩容，上游若
  更新需以本版为基线人工合并）。
- **后续（B1 同法未竟项）**：仅剩 comp（`CompressorSetParam(forceRefresh=1)`
  全量重置，Z13 锁保持）——B1-c。

## P-018 B1-c Effects/dynamic.c + jdspController.c + jdsp_header.h + engine/chain/engine_chain.cpp — comp 影子槽双缓冲，Z13 锁收口（2026-10-24）

- **位置**：`jdsp/Effects/dynamic.c` Compressor 段重写（`CompSlot` 选槽/
  状态携带集/`CompressorCommit` 影子提交）；`jdspController.c` `stage_comp`
  恒调 `CompressorProcess`（enabled 内移）+ `kAuraStages` comp lock 1→0；
  `jdsp_header.h` `FFTCompander comp` 单体 → `CompSlot compSlots[2]` +
  `compActive`/`compProcCount`/`compSwapProc`/`compInFlight`；
  `engine/chain/engine_chain.cpp` `apply_comp` 去 `jdsp_lock` 改单次
  `CompressorCommit`（参数+曲线一次构建一次换指针）。
- **动机**（B1 条目预告的 comp 专项）：`CompressorSetParam(forceRefresh=1)`
  持 `jdsp_lock` 做 `FFTCompanderInit` 全量重算（默认 tfres=1 CWT 为重档），
  `stage_comp` 每块取同一把锁——Z13（2026-10-23）用互斥关闭了「拖滑块即崩」
  的数据竞争，但持锁时长即重建时长：参数频调时 RT 反复阻塞在
  `EnterCriticalSection`（反向验证实测单块尖峰 **342ms**），即用户抱怨的
  「调参卡顿」。只修竞争没修等待时长，B1-c 收口。
- **设计**（B1-a/B1-b 同范式）：2 个预分配 `CompSlot`（1 活动 + 1 影子——
  控制侧构建由 ctrl_mutex 串行，单 RT 线程至多一个 comp 调用在途即至多
  持有一个槽，一个影子槽足够；3 槽只增内存不增可用性）。控制线程
  `CompressorCommit`：选槽（在途守卫双条件：`compInFlight==0` 或
  `compProcCount>=retiredAt`）→ 装载 → 构建（Init/参数/曲线）→ 原子换
  `compActive`。RT 块首只读一次指针，块内不碰换出实例。有界等待 500ms
  墙钟，仍无槽返回 -4（旧快照继续生效），绝不退化活动槽原地重建（UAF）。
- **状态携带集 + 验证重试**（B1-c 独有，B1-a/b 无需携带状态）：compander
  是**有状态滤波器**，影子必须延续 RT 演化状态（否则每次调参都可闻重启）。
  携带集 = RT 演化且构建不重写的字段：tfres>=3 平滑/斜坡/合成滤波器状态
  （`diffGain`/`interpolatedGain`/`updateIdx`/`*step`/`z1_*`/`z2_*`）、
  STFT 在途簿记 + 环形缓冲 + `oldBuf` 谱包络、`freq2`/`gains2` 曲线定义。
  拷贝正确性由验证重试保证：RT 只写活动槽，若携带期间有 comp 调用进入/
  离开（`compInFlight` 非零或 `compProcCount` 变化）则作废重拷——影子槽
  写入与 RT 零交集，重拷无副作用。Init 构建跳过 1.19MB 全量拷贝（Init 重算
  全部表/簿记，只带 ~130KB 携带集）；非 Init 构建（legacy SetGain 路径）
  才全量带入——表为 RT 只读故源稳定，scratch 撕裂无害（每帧写前必读，
  与现实现 Init 后残留上帧数据同类不变量）。
- **等待策略教训**：首版纯 `Sleep(1)` 重试（B1-a/b 同款）在 comp 上翻车——
  comp 是重档效果（默认 CWT，单块 C 段占比高），RT 块间隙窄，`Sleep(1)`
  实际粒度 5-15ms 把控制线程拖到 ~285ms/次提交。改**自旋优先**
  （`YieldProcessor` 6 万轮 ≈3ms 预算，超预算回落 Sleep），提交回到
  ~1.4ms/次。教训：有界等待的自旋/睡眠配比须按持锁方（此处为 RT 块间隙）
  的时长分布标定，不能照搬轻档效果的参数。
- **自洽性修正**：`CompressorSetParam` 包装改为 applyCurve=1——携带集不含
  `DREmult`/`headRoomdB`，若 Init 改了 `procUpTo` 而曲线不重算，换入后 RT
  将按陈旧曲线运行；原实现靠 SetParam+SetGain 同一把锁内连续执行掩盖了
  该窗口，影子方案下必须让每次提交自洽。
- **行为影响**：① RT 永不因 comp 取锁（压测：3297-3570 块/s、最大块
  1.2-1.4ms vs Z13 反向 613 块/s、最大块 342ms）；② 调参吞吐恢复
  （uiA 633 sweeps vs 首版影子 3 sweeps）；③ 参数/曲线一次构建一次换指针，
  无中间态窗口；④ comp 停用期间在途计数恒走（块边界放行影子槽复用）。
- **验收**：`smoke_comp_race.py` 扩展 RT 不阻塞两项 + 原有 Z13 竞争断言
  全绿；反向验证（临时还原 comp lock=1 + apply_comp 持锁）**两项新断言
  失败**：613 块/s（<800）、最大块 342ms（≥10ms）——证明非空转。阈值：
  ≥800 块/s（修复后 4× 余量）、<10ms（修复后 7× 余量，且远大于 CPython
  GIL 切换间隔 5ms 不误报）。`smoke_comp.py` 12 项全过；全量 python
  冒烟 100%。
- **契约门禁**：`CompressorCommit` 的 -4 复用 B1-b 已登记的 `engine busy`
  reason-token 口径（`apply_comp` void 契约不上抛，p-struct 已存新值，
  下一次任意 comp.* 变更补上——-4 需 RT 卡在 comp 内 >500ms，实测不可达）。
  `gen_param_contract.py` 指纹不覆盖 dynamic.c/jdspController.c/
  engine_chain.cpp，fixture 无需再生。
- **上游同步冲突风险**：高（`FFTCompander comp` 单体字段被替换为槽数组 +
  `Compressor*` 全段重写，上游若更新需以本版为基线人工合并）。
- **后续（B1 同法未竟项）**：无——B1 系列（liveprog/ddc/comp）全部收口。
  `JamesDSPSetSampleRate` 全效果重建仍持 `jdsp_lock`（RT 的 convolver
  stage 亦持锁），属同一把锁的剩余暴露面，列后续评估。

## P-019 B1-d Effects/dynamic.c + jdsp_header.h + engine/chain/engine_chain.cpp — comp 启动缺额，不再原声直通（2026-10-24）

- **位置**：`Effects/dynamic.c`（新增 `CompressorStartupDeficit` / `comp_process_chunk`，
  重写 `FFTCompanderProcessSamples`，`FFTCompanderInit` 增 `mOutputDeficit = -1` 与输入/
  重叠缓冲清零）；`jdsp_header.h`（`FFTCompander` 增 `mOutputDeficit`，
  `MAX_OUTPUT_BUFFERS_DRS` 2→4）；`engine/chain/engine_chain.cpp`（`compute_latency` 计入缺额）；
  `engine/engine_internal.h`（`kCompLatProfile` 注释重写）。
- **动机**（全量审查后新增专项）：原实现把「本块没产出」当「本块无需改动」——抽干循环在
  `mOutputBufferCount == 0` 时一次都不执行，而 `in == out` 原地处理意味着输出缓冲里仍是
  **未处理原声**。于是管线上电前 `ovpLen` 个样本是无压缩直通。块长与 hop 不整除时
  （441 帧块 7 次、500 帧块 2 次）还会**周期性复发**——旧实现靠上述"泄漏"意外维持
  收支平衡，任何一侧改动都会让洞露出来。
- **内容**：启动先以静音吐出 `D = ovpLen − gcd(ovpLen, 完整工作块长)` 个样本（OLA 爬升段
  本就是静音），此后 `可用输出 = D − (I mod ovpLen) ≥ 0` 恒成立；抽干不足时补静音。
  `CompressorProcess` 取消预切块，整块交给 `FFTCompanderProcessSamples`（单次至多一个 hop，
  防 FIFO 越界）。
- **行为影响**：延迟 `= (fftLen − ovpLen) + D`，块长整除 hop 时 D=0。实测 48k/tf=1：
  blk512→3584、blk256→3840、blk441→4095 帧。D 必须计入上报，否则报的比听的小。
- **验收**：`test/smoke/smoke_b1d_comp_startup.py`（82 断言五层：源码不变式 / 启动段精确静音 /
  稳态无饥饿洞 / 脉冲位移 == frames+D / 上报==实测）。反向验证（还原旧抽干逻辑重建 DLL）：
  核心断言判红 23 项。
- **上游同步冲突风险**：中高（`FFTCompanderProcessSamples` 整段重写，上游若更新需以本版为
  基线人工合并；`CompressorProcess` 的预切块已删除）。

## P-020 B4 jdsp_header.h + jdspController.c + Effects/dynamic.c + engine/chain/engine_chain.cpp — 调用级 stage 门控（RT 不再改写 vendor 开关）（2026-10-24）

- **位置**：`jdsp_header.h`（`AuraStageGates` 结构 + `JDSPStageFn` 签名 +
  `CompressorProcess` / `JamesDSPProcessMultiplexedStageSet` 声明）；
  `jdspController.c`（12 个 stage fn 增 gates 形参，tube/comp/bass/eq/arbmag/
  output 读调用级门控，其余忽略；两处链循环传 NULL）；
  `Effects/dynamic.c`（`CompressorProcess` 增 `enabled` 形参，不再读全局
  `compEnabled`）；`engine/chain/engine_chain.cpp`（MC Category B 段删 5 组
  save/写0/restore，改填 gates）。
- **动机**（审查 B4）：MC Category B 段在**音频线程**内 save→写 0→restore
  `tubeEnabled`/`limiterEnabled`/`compEnabled`/`equalizerEnabled`/
  `arbitraryMagEnabled`。这些字段由控制线程（`VacuumTubeEnable/Disable`、
  `CompressorEnable/Disable`、`MultimodalEQEnable`、`ArbitraryResponse…`）
  随时改写——用户操作落在 save 与 restore 之间就被 restore **静默回滚**
  （界面显示开着、实际关了）；且字段本身非原子。
- **为什么不只是「改传 ids」**：`ids` 只表达「跑哪些 stage」，表达不了本段
  真正需要的两件事——① tube 必须**仍参与峰值采样**（viz stage 0 电平靠它
  采样）但不执行；② comp/limiter 必须「被调用但不生效」（comp 每块必过以
  推进 B1-c 在途计数；`output` 段的 postGain 必须照跑、只跳 limiter）。
- **设计**：`AuraStageGates` 六字段 `signed char`，`-1` = 沿用全局开关。
  NULL = 全链全局开关（stereo 路径与 `JamesDSPProcess` 全部传 NULL，行为
  零变化）。RT 只读全局开关，绝不写。
- **行为等价性**：MC ch=6 全效果参与、两种 comp/eq mask 配置（覆盖 FL/FR /
  只覆盖 ch2-3）下 24 块输出的 sumsq/sumabs/maxabs/末 4 样本重构前后
  **逐位相同**。
- **验收**：新增 `test/smoke/smoke_rt_vendor_flags.py`（三层：engine/chain
  源码不变式「无 RT 侧 vendor 开关写入 / 无 save-restore 五连」+ comp FL/FR
  mask 门控接线 + 60 轮竞态）。反向验证（还原 save/写0/restore 重建）：源码
  不变式直接判红，竞态门禁 60 轮中 16 轮判红（26.7%/轮），修复版 0/60。
- **契约门禁**：`gen_param_contract.py` 指纹不覆盖本组文件，fixture 无需再生；
  `JamesDSPProcessMultiplexedStageSet` / `CompressorProcess` 均不在
  `auradsp_engine.def` 导出表（内部符号），签名变更不触 ABI。
- **上游同步冲突风险**：中高（12 个 stage fn 签名 + 两个函数声明全改，上游若
  更新需以本版为基线人工合并；改动机械、逐处可对照）。

## P-021 B5 jdspController.c + jdsp_header.h — 多声道声道对选择

- **位置**：`jdspController.c` 新增 `stage_selected(const char *ids, const char *id)` 及其在多声道
  处理路径的复用点；`jdsp_header.h` 对应声明区注释。
- **动机**：多声道链里双声道效果器（comp / eq / arbmag）需要按掩码只对**选中的声道对**独立
  处理，而不是把 8 声道整体塞进一套双声道参数。
- **内容**：以逗号分隔的 stage id 表驱动筛选；块长 / ASRC / 交织处理镜像
  `processFloatMultiplexd`，保证同一帧数据在两条路径上相位一致。
- **行为影响**：空表 = 全选（默认路径行为不变）；非空表只跑指定子集。
- **上游同步冲突风险**：低（新增静态函数 + 条件筛选，未改既有 stage 本体）。

## P-022 D7 jdspController.c — ASRC 多相 FIR 抽头数单点定义（2026-10-24）

- **位置**：`jdspController.c` 文件头 `AURADSP_ASRC_TAPS`（64），init 与热切两处调用点引用。
- **动机**（全量审查 D7）：原 init 路径 `asrc_taps = 64`、热切路径 `= 32`，两处都是函数内
  局部 `const`，谁也看不出对方。同一设备"冷启动即 96k"与"48k 起来再热切"会走**不同阶数**的
  抗镜像滤波器——过渡带与群延迟差一倍。
- **内容**：宏单点定义，取 64（init 是默认/质量优先路径；热切的 32 无任何注释，按历史遗留处理）。
- **诚实标注**：Windows 桌面引擎里热切路径不可达——`JamesDSPSetSampleRate` 只被
  `EffectDSPMainCommand`（Android AudioEffect 入口）调用，而后者不在 `.def` 导出表内。
  故本项只有源码级门禁可守。不可达 ≠ 可以不修：Android 侧同源，将来接线立刻生效。
- **验收**：`test/smoke/smoke_d7_asrc_consistency.py`。反向验证判红 46 项。
- **上游同步冲突风险**：低（一处宏 + 两处引用）。

## P-023 M3.5-c jdspController.c + jdsp_header.h — stage 输出峰值采样

- **位置**：`jdspController.c` `JamesDSPProcess` 每个 stage 处理后的采样段（两处）；
  `jdsp_header.h` `stageIdx` 字段注释（0..11 固定 stage ID）。
- **动机**：可视化需要 per-stage 电平，而 vendor 原实现只产出整链峰值。
- **内容**：每 stage 跑完后在 `tmpBuffer` 上取 `max|L|` / `max|R|`，按 `stageIdx` 归位到
  `audioPeaks[]`；`stageIdx` 是固定表，不随链序变化。
- **行为影响**：只读采样，不改音频路径；采样开销为每 stage 一次线性扫描。
- **上游同步冲突风险**：低（插入式采样，与 stage 本体无关）。

## P-024 Z13 jdspController.c — 多声道 RT 入口 honoring per-stage lock

- **位置**：`jdspController.c` 多声道 RT 路径两处（ASRC 分支与直通分支）。
- **动机**：该路径是引擎唯一的 RT 入口，却**完全忽略** `kAuraStages[i].lock`——comp /
  convolver / ddc / liveprog 的控制侧重置与 RT 处理之间零互斥，属数据竞争。
- **内容**：按 stage 的 `lock` 标志成对 `jdsp_lock` / `jdsp_unlock`，与 `JamesDSPProcess`
  的链表锁语义对齐。
- **后续**：B1 / B1-b / B1-c（P-016/017/018）把相关 stage 的 lock 置 0——不是"绕过锁"，
  而是用影子快照 + 原子换指针从根上消除了共享写。
- **上游同步冲突风险**：低（两处成对调用）。

## P-025 P2.4 jdsp_header.h + Effects/dynamic.c — comp 实时增益衰减计量

- **位置**：`jdsp_header.h` `JamesDSPLib.comp_gr` 字段；`Effects/dynamic.c` comp 处理时的
  写入点。
- **动机**：UI 需要显示压缩器当前增益衰减量（GR 表），vendor 原实现没有对外暴露。
- **内容**：`comp_gr`（dB ≥ 0），comp 每次处理时更新，经 viz 帧上报。
- **行为影响**：仅新增只读输出字段，不参与音频计算。
- **上游同步冲突风险**：低（新增字段 + 一处赋值）。

## P-026 E4 engine/chain/engine_chain.cpp — Stage 16 采样点跨模式对齐（2026-10-24）

- **位置**：`engine_chain.cpp` `process_multichannel_chain` 的 Category B 段（stereo 路径 `process_stereo_chain` 无改动）。
- **动机**（审查 E4）：同一 "BassMono" 槽（viz stage 16）两种模式量的不是
  同一链位置——MC 在 `basspsycho` **之后**采样、stereo 在**之前**。切模式时
  该柱跳变，违反「同槽同语义」；且 `auradsp_engine.h` 文档写的是「16: bassmono
  低频单声道输出电平」，采在 basspsycho 之后会把心理声学低音的增益算进
  BassMono 柱，槽名失真。
- **内容**：`sample_stage_peak_mc(h, 16, …)` 挪到 `bassmono_process` 与
  `basspsycho_process` **之间**（`[PATCHED-AuraDSP P-026 E4]` 标记处）。
  选「MC 侧对齐到 bassmono 之后」而不是「stereo 挪到 basspsycho 之后」，
  因为后者会连带改变 stereo 的既有读数语义（该柱一直是 BassMono 输出，
  `smoke_chain_meter.py` 的 20 级表也按此标定），前者只让 MC 向文档语义收敛。
- **行为影响**：MC 模式下 stage 16 读数不再含 basspsycho 增益（bass 开且
  amount>0 时读数变低——那是修掉了虚高）。音频零改动。
- **验收**：`test/smoke/smoke_e4_stage16_crossmode.py`——MC 模式下
  stage 16 读数在 basspsycho 开/关两态下必须相等（采样点在其之前），
  反向验证（还原 pre-fix）该断言判红。
- **上游同步冲突风险**：低（单行移动 + 注释）。

## P-027 E5 engine/plugins/platform/win32/win32_util.cpp — 厂商/版本提取异常路径留痕（2026-10-24）

- **位置**：`win32_util.cpp` 的 `extractVendorFromPath` /
  `extractCompanyFromVersionInfo` / `extractProductVersionFromVersionInfo` /
  `extractVendorFromLegalCopyright` 四处 `catch (...)`。
- **动机**（审查 E5）：四处把"读失败"与"字段不存在"静默合并为空串，
  "没有"与"读失败"不可分——PE 解析抛异常（缓冲分配失败等）与正常缺失
  完全不可观测。
- **内容**：异常路径加 `AURADSP_WARN_S` 留痕（Debug 构建落盘）。**兜底链
  语义刻意不变**：异常仍按缺失继续降级（CompanyName → LegalCopyright →
  上级目录 → "Unknown"）——把异常区分为独立返回态需要给 4 函数 ×3 调用点
  加状态管道，而下游没有任何消费者，P2 不值得。WARN 在 Release 按设计剥离
  （B-1 门禁：Release DLL 零调试串），面向用户的"区分"由兜底链终点
  "Unknown" 呈现。
- **行为影响**：音频与元数据零改动；Debug 构建多 4 条异常路径日志。
- **上游同步冲突风险**：低（纯 catch 体新增）。

## P-028 §7-2 三桥 ABI 协商 — 加载引擎后强校验 auradsp_abi() + *_abi() 导出（2026-10-24）

- **位置**：`core/desktop/windows-drivers/02_voicemeeter_client/VmPumpCore.h`
  （`FnEngAbi` + `kEngineAbiExpected`）、`bridge/asio_bridge/AsioBridge.cpp`、
  `bridge/vaio_bridge/VaioBridge.cpp`、`bridge/vm_bridge/VmBridge.cpp`
  （加载点校验 + `asio_abi`/`vaio_abi`/`vb_abi` 导出）、三桥 `.def`/`.h`、
  `tools/gates/abi_consistency.py`（B4/B5）、`bridge_plugin_ffi.dart`
  （`${prefix}_abi` 可选绑定 + assertBridgeAbi）、三桥 Dart load()。
- **动机**（审查 §7-2）：桥按编译期 viz 帧布局（1600B）做内存透传，引擎 DLL
  若是另一 ABI 版本，同偏移读帧全体字段静默错位；三桥原样照单全收任何
  auradsp_engine.dll，且全目录无一处 auradsp_abi 调用。Dart↔桥之间同样
  没有代际协商——旧桥 DLL 配新 App 时 viz 解析静默出错。
- **内容**：(1) 三桥 TryLoadEngine 成功后解析 auradsp_abi 并与
  kEngineAbiExpected(=2) 强比对——ASIO/VAIO 硬失败（rc -5/-3，note=
  engine-abi-mismatch: bridge=N engine=M；发生在驱动 open 之前），VM 桥
  引擎不可用降级透传（无引擎本就合法）；(2) 三桥新增 `*_abi()` 导出；
  (3) 门禁 B4（kEngineAbiExpected ↔ engine_internal.h AURADSP_ABI 联动）、
  B5（三桥 cpp 必须引用 auradsp_abi，防"清单齐了、校验没了"）；
  (4) Dart 侧 `assertBridgeAbi`：老桥无导出→跳过（协商回落），不符→抛错。
- **行为影响**：音频零改动；仅同代际引擎可过桥引擎门。viz_read 形参名
  out408/out536 更名 out1600（注释纠偏，审查顺手项）。
- **验收**：`test/smoke/smoke_g7_2_bridge_abi.py`——[C] 用 g++ 合成假引擎
  （桩 create/process/destroy，仅 auradsp_abi 可控）：ABI=999 拒绝
  （note=engine-abi-mismatch: bridge=2 engine=999）、ABI=2 放行（证明拒绝
  确由 ABI 门触发）；反向验证（还原 pre-fix 重建）C1 note 断言判红
  （假引擎穿过引擎门进到驱动 open）。
- **上游同步冲突风险**：低（三桥加载点各一小段 + 新增导出，逻辑自包含）。

## P-029 自研 DSP 链的采样率域对齐 —— 系数改用设备率（2026-10-24）

- **位置**：`engine/dsp/dsp_bassmono.cpp`、`dsp_dyneq.cpp`、`dsp_exciter.cpp`、
  `dsp_filter.cpp`、`dsp_gate.cpp`、`dsp_haas.cpp`、`dsp_loudness.cpp`、
  `dsp_psycho.cpp`、`dsp_shelf.cpp`、`dsp_spatial.cpp`（共 23 处 `h->jdsp.fs`
  → `h->sample_rate`）、`engine/chain/engine_chain.cpp`（`arbmag_pool` 的
  IR 设计率同改）。
- **动机**（多声道/采样率细审）：引擎内存在两个采样率域——设备率
  `h->sample_rate`（驱动缓冲实际速率）与工作率 `h->jdsp.fs`（ASRC 之后
  vendor 链的速率，非常见设备率时恒为 48k/44.1k）。vendor 链整体被 ASRC
  包裹（`jdspController.c:1283-1313` DoASRC_fwd → stage 循环 → DoASRC_bwd），
  因此 vendor stage 用 `jdsp->fs` 是自洽的；但**自研链在 ASRC 之外**，
  处理的是设备率样本，却用工作率算系数 → 96k 设备上 EQ 截止频率、门限
  attack/release、Haas 延迟、FDN 尾音整体错位一个采样率倍率。
- **实测**（修复前，`test/smoke/smoke_sr_rate_alignment.py`）：
  自研 filter（LP f0=1000Hz）的 -3dB 频率在 48k/96k/192k 分别为
  1000Hz / **2000Hz（2.00x）** / **3986Hz（3.99x）**；同期 vendor EQ
  对照组在三种设备率下均为 -6.0dB（ASRC 内自洽，证明架构本身没错，
  错的只是跨域的那一侧）。
- **内容**：自研链全部系数改用 `h->sample_rate`（设备率）；保留原有
  fallback（<=0 时取 48000）。`freeverb` 与 `limiter_process_mc` 原本就用
  `h->sample_rate`，本次统一。vendor 侧（`apply_crossfeed`、
  `compute_latency` 的工作率项）**不动**——它们在 ASRC 内，用工作率正确。
- **行为影响**：44.1k/48k 设备率下 `jdsp.fs == sample_rate`，**逐字节
  无变化**；仅非常见设备率（<44.1k 或 >48k，如 32k/96k/192k）改变。
- **验收**：`test/smoke/smoke_sr_rate_alignment.py` 三段全绿（自研 filter
  -3dB 频率三档均为 1000Hz；vendor EQ 对照组不回退；eq.enable 关闭语义）。
  反向验证：还原 pre-fix 行为重建 DLL 后，该脚本的 [A] 96k/192k 与 [C]
  三条**判红**（96k 回到 2000Hz、192k 回到 3986Hz、eq.enable 关闭后仍
  -6.01dB），证明断言非空转。
- **上游同步冲突风险**：低（自研扩展链，不涉及 vendor 源码）。

## P-030 两个静默失效修复 —— eq.enable 关闭语义 + 卷积 IR 声道门卫（2026-10-24）

- **位置**：`engine/chain/engine_chain.cpp`（`apply_eq`）、
  `engine/chain/engine_convolver.cpp`（WAV/FLAC 两处 IR 声道门卫）。
- **动机**（多声道/采样率细审）：
  (1) **eq.enable 开关失效**——上游 `MultimodalEqualizerEnable` 只有
      `if (enable) equalizerEnabled = 1;`，**没有 else 分支**，标志位一旦
      置 1 就永不归零；上游另有 `MultimodalEqualizerDisable` 才做归零，
      但宿主从不调用它。结果用户关闭 EQ 后 EQ 仍在处理音频（实测 96k：
      enable=1 → -6.01dB，enable=0 → -6.01dB，完全不变）。
  (2) **多声道 IR 静默失效**——宿主门卫接受 1..8 声道 IR，但 vendor
      卷积器是立体声对实现，`Convolver1DLoadImpulseResponse` 只有
      1/2/4 声道分支（`convolver1D.c:97/115/133` 与 `:156/174/192`）。
      3/5/6/7/8 声道时分配了 IR 缓冲却无分支命中 → `conv.process` 保持
      NULL，函数仍返回 1（成功）→ 宿主置 `ir_ready=true`、UI 显示"就绪"，
      实际输出**完全没有卷积**。
- **内容**：(1) `apply_eq` 改为分支调用——开态 `MultimodalEqualizerEnable`、
  关态显式 `MultimodalEqualizerDisable`（改宿主而非上游，降低同步冲突）；
  `equalizerForceRefresh` 的消费留在 Enable 分支，关态不消费，下次打开
  时重建一次 IR。(2) IR 声道门卫收紧为 {1,2,4}，其余显式报错
  `convolver.ir: unsupported (channel count must be 1/2/4: stereo-pair
  convolver)`——`unsupported` 已是登记 token（Part H 契约），无需新增登记。
- **行为影响**：eq.enable 关闭现在真正生效（此前是确定的开关失效）；
  3/5/6/7/8 声道 IR 由"静默无效"改为"显式报错"（原本用户会看到
  "就绪"却听不到任何卷积）。
- **验收**：`test/smoke/smoke_sr_rate_alignment.py` 的 [C] 段
  （enable=0 → -0.01dB）；反向验证见 P-029 条目（还原后 [C] 判红）。
- **上游同步冲突风险**：低（仅宿主侧两处调用点与门卫条件）。

## P-031 多声道/采样率细审的 UI 一致性与诚实性修复（2026-10-24）

- **位置**：`features/effects/channel_routing_selector.dart`（pairSemantics +
  成对翻转 + 掩码规范化）、`comp_card.dart` / `eq_card.dart`（传 pairSemantics）、
  `core/state/state_events.dart`（channelsMode 回读消费）、
  `core/state/state_session.dart`（channels.mode 会话回放下发）、
  `loudness_card` 之外的 `bass_card.dart` / `haas_card.dart` /
  `spatial_card.dart` / `reverb_card.dart`（FL/FR-only 标注）、
  `features/settings_page.dart`（采样率设备实际值）、`lib/l10n/*`（三语）。
- **动机**（多声道/采样率细审的 UI 侧发现）：
  (1) comp/eq 的 `*.channels` 掩码在引擎侧是**声道对**语义
      （`(mask & (3<<p0)) == (3<<p0)`，p0=0/2/4/6 → (0,1)(2,3)(4,5)(6,7)），
      而 UI 用逐位勾选的选择器 → 用户勾单个 C 被引擎静默忽略，
      界面却显示"N/8 声道已选"（假开关）。
  (2) `channels.mode` 的镜像与引擎真值永久失联：引擎已回读
      `channelsMode`（audio_isolate.dart:931），但 `state_events.dart`
      从不消费它；且会话恢复不回放下发 → 重启后 UI 显示"离散逐声道"
      而引擎停在默认矩阵模式（多声道策略静默降级）。
  (3) bassmono/haas/spatial/freeverb 永远只作用 FL/FR，卡片无任何标注。
  (4) `spatial.binaural` 开启会完全跳过 `channels.mode`，两处开关互不告知。
  (5) 采样率下拉是**设备请求值**，设备可拒绝并回退，UI 却只高亮所选值；
      桥模式文案称"仅对进程内生效"，实际进程内也不生效。
- **内容**：comp/eq 掩码改「成对翻转 + 掩码规范化」（UI 显示集合 == 引擎
  实际生效集合，穷举 256 掩码验证）；补 `channelsMode` 回读消费与
  `channels.mode` 会话回放下发；四个 FL/FR-only 卡片加标注；binaural 与
  声道模式的互相接管写入 l10n；采样率卡片显示设备实际值；桥模式文案纠偏；
  l10n 三语同步（新增 routingPairHint / flfrOnlyHint / sampleRateDeviceActual）。
- **行为影响**：纯 UI 与文案，音频零改动。
- **验收**：flutter analyze 零；flutter test 全绿；掩码规范化逻辑穷举验证
  （256 种输入：无半选状态、规范化不会让引擎多生效任何通道对）。
- **上游同步冲突风险**：极低（Dart 侧 UI 与 l10n）。

## P-032 四项 UI 缺陷修复 —— 低音模式弹回 / 混响预设跳两次 / IR 清除关开关 / 响度说明重复（2026-10-25）

- **位置**：`app/auradsp_app/lib/core/state/state_effects.dart`
  （setBassMode / selectReverbPreset）、`state_events.dart`（params 回读）、
  `state_core.dart`（_mirror + send 测试钩子）、`state_session.dart`（会话回放）、
  `state_chain.dart`（clearConvolver）、`state.dart`（sentParamsForTesting 字段）、
  `features/effects/loudness_card.dart`、`convolver_card.dart`、
  `channel_routing_selector.dart` 之外的 `cards_common.dart`（_ResourceSlot +
  _Freeverb3DPainter.shouldRepaint）、`lib/l10n/*` 无改动；
  引擎侧：`engine/engine_internal.h`（bass_mode 字段）、
  `engine/engine_param_table.h`（bass.mode 参数 + set_convolver_clear）。
- **动机**（用户实测报告四项）：
  (1) 效果-响度补偿：卡片顶部的说明行与「补偿强度」滑块气泡内容重复。
  (2) 效果-低音增强：模式选不中——选任何项滑块会动，但模式总被弹回
      「自然低音」。根因：`bass.mode` 只是 UI 侧谐波配方宏，**从未下发引擎**
      （引擎参数表里没有它）→ 回读 getIntNullable 恒 null → isolate 兜底 0
      → params 全量回读把 UI 无条件覆盖成 0。
  (3) 效果-空间混响：点预设后参数与 3D 图跳变两次。根因：
      `selectReverbPreset` 漏发 `freeverb.roomsize` 与 `freeverb.width`
      → 引擎侧保持旧值（默认 1.2）→ 500ms 后的全量回读把 UI 改回旧值；
      roomSize 直接决定 3D 房间几何（`sizeFactor`/消失点/后墙/天花板），
      视觉上是"整个房间缩回旧尺寸"。另有两个放大因素：回读无条件覆盖把
      自定义态(-2) 也吞掉；float32 往返尾数差让 `shouldRepaint` 恒为真。
  (4) 效果-脉冲响应：点「清除 IR」会连带关掉效果器开关（卡片收起），
      而用户期望是回到"未加载"界面、效果内部直通；并希望加载后显示
      文件名（无扩展名）。
- **内容**：
  (1) 删除 loudness_card 顶部的重复说明行（文案仍由滑块气泡承载）。
  (2) 引擎新增 `bass.mode`（int 0..2，**纯状态载体**，不参与 DSP 计算），
      `setBassMode` 补 `setInt('bass.mode', mode)`；会话回放补下发
      `bass.mode`；`_mirror` 补登记；`param_contract_test` 的
      kUiOnlySpecIds 移除 'bass.mode'（它不再是 UI 专属）。
  (3) `selectReverbPreset` 补下发 `freeverb.roomsize` / `freeverb.width`；
      `_mirror` 补这两个 id 的登记；回读对本地自定义态(-2) 保持不动；
      `_Freeverb3DPainter.shouldRepaint` 改 epsilon 比较（1e-6）消除
      float32 尾数差导致的幽灵重绘。
  (4) `clearConvolver` 不再置 `convEnabled=false`；引擎 `set_convolver_clear`
      不再 `conv_enable.store(0)`——引擎侧 `apply_convolver` 在
      conv_enable=1 且 ir_ready=false 时已走 Convolver1DDisable（直通），
      语义本就正确；`_ResourceSlot` 标题改显 IR 文件名（去扩展名），
      并给标题加 Flexible+ellipsis 防长名撑破布局。
  (5) 新增 testing-only 钩子 `AppModel.sentParamsForTesting`：testing 模式
      下记录已下发的 setParam 载荷。此前 testing 模式 `_toIso` 为 null、
      send 静默丢弃，任何"漏发参数"类缺陷在单测里都测不出来。
- **行为影响**：混响预设的 roomSize/width 现在真正到达引擎（听感与 3D 图
  一致）；低音模式选择不再被回读弹回；清除 IR 不再关开关（无文件时效果
  内部直通）；引擎参数表新增 1 个 id（215 个，param_contract 哨兵已再生）。
- **验收**：`app/auradsp_app/test/ui_p032_fixes_test.dart` 7 项全绿
  （bass.mode 下发 + 回读保持 / 预设下发 roomsize+width / 回读同值不跳变 /
  自定义态不被吞 / 清除 IR 保持开关 / 响度卡片无重复行）。
  反向验证：还原 pre-fix 行为后 4 条核心断言**全部判红**。
- **上游同步冲突风险**：极低（Dart 侧为主；引擎侧仅新增一个状态参数与
  一处门卫语义放宽）。

## P-033 reverb.c + jdsp_header.h — vendor 原生参数与影子槽（已实施，WP1/WP2，2026-10-26）

- **状态**：已实施（WP1 于 2026-10-25 落地 `reverb.outgain/autogain` 至 vendor `stage_reverb`；WP2 于 2026-10-26 落地双槽影子构建、`Reverb_SetNative` 与参数映射）。
- **位置**：`jdsp/Effects/reverb.c`（新增 `Reverb_SetNative`、`ReverbConstructor`、`ReverbDestructor`、影子换槽与在途计数）、
  `jdsp/jdsp_header.h`（`AuraReverbNativeParams`、`ReverbSlot reverbSlots[AURA_REVERB_SLOTS]` +
  `sf_reverb_state_st *reverbActive`、`reverbProcCount` / `reverbSwapProc` /
  `reverbInFlight`）、
  `jdsp/jdspController.c`（`stage_reverb` 推进在途守卫计数与输出增益，`JamesDSPInit/Free` 构造/析构）。
- **动机**：立体声/矩阵/双耳路径必须使用 vendor Progenitor2；现有
  `Reverb_SetParam` 只能整预设重建，无法承接 `freeverb.*` 自定义参数，
  且重建 1MB 状态会在拖动时卡顿。`reverb.outgain/autogain` 目前只落在
  自研 Freeverb，退役后会丢功能。
- **内容**：新增 `AuraReverbNativeParams` 与 `Reverb_SetNative()`；单槽改
  双槽影子构建 + 原子换指针（与 P-018 comp 同范式）；`freeverb.*` 参数
  映射到 vendor 原生参数；`stage_reverb` 增加 reverb 输出增益/自动增益。
- **行为影响**：立体声路径自定义混响从 Freeverb 切到 vendor 原生参数；
  预设切换不再重建活动槽。默认参数下音色不变。
- **验收**：`smoke_reverb_boundary.py`、`smoke_reverb_native_params.py`。
- **上游同步冲突风险**：中（`sf_reverb_state_st` 布局与 `stage_reverb`
  调用点改动；上游 reverb.c 结构稳定，冲突集中在头文件字段）。

## P-034 compSlots / CompressorProcessChannel — comp 逐声道（已实施，WP3）

- **状态**：已实施（2026-10-25 WP3）。
- **位置**：`jdsp/jdsp_header.h`（`CompSlot compSlots[AURA_COMP_SLOTS]` (9 槽)、
  `FFTCompander *compActive[AURA_COMP_CHANNELS]` (8 槽)、`isMono` 字段、
  `CompressorProcessBlockStart` / `CompressorProcessBlockEnd` / `CompressorProcessChannel` 声明）、
  `jdsp/Effects/dynamic.c`（mono-aware CWT/STFT/Gammatone 路径、`comp_process_chunk_mono`、
  `FFTCompanderProcessSamplesMono`、`CompressorConstructor` 9 槽初始化、
  `CompressorCommit` 逐声道影子重建原子换指针）、
  `engine/chain/engine_chain.cpp`（`comp_process_mc` Mode 0 逐声道独立处理与
  Mode 1 逐对回退处理；Section 3b 双声道对复用完全清除）。
- **动机**：`comp.channels` 原为成对语义，C/LFE 被强制联动；工程要求
  8 声道各自独立检测器/包络/OLA 状态，且超预算时可降级为逐对（`comp.mode=1`）。
- **内容**：8 活动槽 + 1 影子槽；`CompressorProcessChannel()` 单声道
  FFT 优化；参数全局共享，控制线程逐声道重建；`comp.mode=1` 时按对处理，
  半选对完全不压缩（直通保证）。
- **行为影响**：MC 离散路径 comp 从 3 对双声道复用升级为 8 单声道独立实例（或 4 对降级）；
  各通道独立检测包络，零跨声道状态串扰；C/LFE 与 FL/FR 完全解绑；立体声路径零变化。
- **验收**：`smoke_mc_comp_persch.py`、`smoke_vb_8x8_budget.py`、`smoke_effects_allparams.py`。
- **上游同步冲突风险**：中（FFTCompander 内部增加 isMono，函数解耦与新增，未侵入原始算法内核）。

## P-035 EqPool — MC 路径逐声道 EQ（已实施，WP3）

- **状态**：已实施（2026-10-25 WP3）。
- **位置**：`engine/engine_internal.h`（`EqPool` 结构体：8×`FFTConvolver1x1* conv`、
  `loaded_block`、`loaded`、`ir_rate`）、
  `engine/auradsp_engine.cpp`（`auradsp_create` / `auradsp_destroy` 生命周期管理）、
  `engine/engine_param_table.h`（`set_eq_curve` 触发 `eq_pool_reload`）、
  `engine/chain/engine_chain.cpp`（`eq_pool_alloc` / `eq_pool_free` / `eq_pool_reload` /
  `eq_pool_process_strided` / `eq_process_mc` 实现；`process_multichannel_chain` Step 12 统一调用；
  旧 Section 3b 双声道循环完全删除）。
- **动机**：`eq.channels` 原为成对语义且 MC 路径复用 vendor 立体声 EQ；
  工程要求每声道独立卷积状态，IR 按设备率生成以彻底消除 96k/192k 设备率下的八度偏移（S-6）。
- **内容**：8×`FFTConvolver1x1` 专用池；`eq_pool_reload()` 采用设备率
  `(float)h->sample_rate` 生成脉冲响应并做 Nyquist 钳位与补零扩展；
  `eq_pool_process_strided()` 按 mask 提取 mono 跨步卷积；Section 3b 删除，
  立体声路径保持 vendor 原生实现不变。
- **行为影响**：MC 离散路径 EQ 8 声道完全独立；单声道掩码生效；96k 下 IR 频点对齐无漂移；
  立体声路径零变化。
- **验收**：`smoke_mc_eq_persch.py`、`smoke_eq_freq_clamp.py`、`smoke_effects_allparams.py`。
- **上游同步冲突风险**：低（全新池化实现，完全位于外围 engine 模块，无改动 legacy equalizer.c）。

## P-036 vendor 状态显式 reset（预留，WP6）

- **状态**：预留；WP6 若需要 `JamesDSPResetVendorState` 之类的显式
  vendor 状态清理入口才启用，否则本号保留不用。
- **位置**：`jdsp/jdspController.c` / `jdsp/jdsp_header.h`（待定）。
- **动机**：`reset_channel_state()` 需要保证拓扑切换时 vendor 段（comp/
  reverb/EQ 影子槽、延迟线）不残留旧布局状态。
- **内容**：待 WP6 评估；优先复用现有 `Refresh` / `Disable` 路径，避免
  新增 vendor 入口。
- **上游同步冲突风险**：低（若启用，预计为单个显式 reset 函数）。

## P-037 postGainCh — stereo/matrix/binaural 逐声道输出补偿（已实施，WP5）

- **状态**：已实施（2026-10-26 WP5）。
- **位置**：`jdsp/jdsp_header.h`（`float postGainCh[2]`）、
  `jdsp/jdspController.c`（`stage_output`）。
- **动机**：`post.gain.c0..c7` 需要逐声道补偿；MC 路径由引擎侧
  `post_gain_process_mc` 承担，立体声/矩阵/双耳路径必须在 vendor
  `stage_output` 内与主增益同级，limiter 才能看到最终电平。
- **内容**：`postGainCh[2]` 默认 1.0；新增
  `JamesDSPSetPostGainCh(jdsp, ch, dB)`（控制线程，与
  `JamesDSPSetPostGain` 同范式）；`stage_output` 改为
  `tmpBuffer[c][i] * postGain * postGainCh[c]`。MC vendor 段移除 `output`。
- **行为影响**：trim 全 0 时逐位等于旧行为。
- **验收**：`smoke_postgain_persch.py`。
- **上游同步冲突风险**：低（两个字段 + 一行乘法；上游 `stage_output`
  结构稳定）。

## P-038 LiveProg 运行环境感知与代码冗余清理（已实施，2026-10-26）

- **状态**：已实施（2026-10-26，对应细审 REM-1/REM-2/REM-3）。
- **口径注记（2026-11-25，审查 L13）**：多声道宿主
  （engine/dsp/dsp_mc_liveprog.cpp）的 dev_srate 与 srate 同值
  （恒等于引擎采样率），与本条立体声宿主 dev_srate=设备采样率
  的口径不同；已在 dsp_mc_liveprog.h 头注写明，脚本跨宿主移植
  时勿假设 dev_srate 为设备率。
- **位置**：`jdsp/jdsp_header.h`、`jdsp/Effects/liveprogWrapper.c`、
  `jdsp/jdspController.c`、`engine/engine_internal.h`、`engine/chain/engine_chain.cpp`。
- **动机**：
  1. LiveProg 脚本在 EEL 中原本仅注册 `srate`（工作率 `jdsp->fs`），脚本无法得知真实的驱动层设备采样率及当前声道数，在多声道下缺少物理环境感知（REM-1）；
  2. `ArbmagPool` 与 `EqPool` 中 `loaded_block` 写而未读，属冗余死代码（X-9 / REM-2）；
  3. `AURADSP_ASRC_TAPS` 注释中关于桌面端热切的不准确描述纠偏为桌面流重启架构说明（S-9 / REM-3）。
- **内容**：
  1. 在 `LiveProg` 虚拟机中注册 `dev_srate`、`num_ch`、`nch`，并记录环境快照 `snapFs`/`snapDevFs`/`snapNumCh`；新增 `LiveProgSetChannels` 供拓扑变更时同步；
  2. 移除 `engine_internal.h` 与 `engine_chain.cpp` 中未被读取的 `loaded_block`；
  3. `jdspController.c` 修正抽头数注释。
- **验收**：`test/smoke/smoke_liveprog.py` 新增环境感知用例，全套 smoke runner 通过。
- **上游同步冲突风险**：低。

## P-039 LiveProg 多段分段解析器支持 (@init, @slider, @block, @sample) 与 @slider 块执行（已实施，2026-10-27）

- **状态**：已实施（2026-10-27）。
- **位置**：`jdsp/jdsp_header.h`（`codehandleSlider`）、
  `jdsp/Effects/liveprogWrapper.c`（`LiveProgStringParser`、`LiveProgCompileInto`、
  `LiveProgProcess`、`LiveProgDestructor`、`LiveProgSlotInitVM`、`checkErrorCode`）。
- **动机**：
  1. 上游 `LiveProgStringParser` 仅硬编码匹配 `@init` 与 `@sample`，且直接截取两段之间的所有文本作为 `@init` 内容（附带硬编码 `-(8 + 1)` 截断）；如果脚本中包含 `@slider`（如 JSFX 常用或新建模板），NSEEL 会在编译 `@init` 时因识别到非法的 `@` 指令抛出 "Syntax error at @init section"；
  2. JSFX 规范下的 `@slider` 参数变动与初始化代码需要正确编译并在块首及初始化时触发执行，以使滑块参数计算生效；
  3. 彻底消除 Windows `\r\n` 换行符与多余空白带来的分段截断风险。
- **内容**：
  1. 重写 `LiveProgStringParser`：稳健扫描行首段标记 `@init`、`@slider`、`@block`、`@sample`；
  2. 精确切分段区间，分别送入对应编译器；
  3. `LiveProg` 增加 `codehandleSlider`；在编译成功后执行一次 `@init` 和 `@slider`，在 `LiveProgProcess` 的块开头执行一次 `@slider`；
  4. 释放与错误返回码完善（`-5`: Syntax error at @slider section）。
- **行为影响**：
  纯超集支持！带 `@slider` 的 JSFX 脚本和模板完全正常编译并执行滑块逻辑；无 `@slider` 的传统脚本完全无性能损耗。
- **验收**：`smoke_liveprog.py` 与示例模板编译测试。
- **上游同步冲突风险**：低。
## P-040 混响 3D 声学画师 shouldRepaint 浮点 epsilon（实施：2026-10-27）

- **状态**：已实施（2026-10-27）
- **位置**：`app/auradsp_app/lib/features/effects/cards_common.dart`（`_Freeverb3DPainter.shouldRepaint`）。
- **动机**：画师参数（decay/damp/roomSize/stereoWidth）由动画/旋钮连续驱动，受单精度 IEEE754 舍入影响可能产生 1e-7 级尾数抖动；直接 `!=` 比较会把「等值不同位」误判为变化，触发无谓的逐帧重绘，多个编辑器同开时放大 UI 卡顿。
- **内容**：引入 `static const double _eps = 1e-6;`，`shouldRepaint` 中四路参数比较全部带 `_eps` 容差，只有真实变化才触发重绘。
- **行为影响**：无（纯绘制刷新判定收紧，绘制结果逐位不变）。
- **验收**：D6 门禁全绿（本条目即登记）。
- **上游同步冲突风险**：无（纯 Flutter 侧逻辑，无 vendor 代码）。
## P-041 插件挂载即旁路——假旁路根治 + 编辑器无可视化闭环（实施：2026-10-28）

- **状态**：已实施（2026-10-28）
- **位置**：`engine/plugins/driver/plugin_host_manager.cpp`（`commitInstanceLocked`）
  + `app/auradsp_app/lib/core/plugin_manager.dart`（`onPluginSlotLoaded`）
  + `app/auradsp_app/lib/core/state/state_session.dart`（回放恒发 bypass）
  + `app/auradsp_app/lib/engine/audio_isolate.dart`（在途加载 bypass 暂存）
  + 9 个冒烟测试补显式解旁路。
- **动机**（用户实测两症状，同根因）：
  ① **假旁路**：UI 显示旁路但音频实际流经插件。UI 侧 2026-10-22 已有
  「挂载即旁路」策略（挂载成功后下发 bypass:true），但引擎
  `commitInstanceLocked` 出厂激活（`bypassed.store(false)`）在三处把它
  打掉：VB 后台补挂组 `LoadGroupForSlot` 的 `SlotLoad` 会用刚 commit 的
  引擎态（bypass=0）**回写镜像**，覆盖 UI 已下发的 1 → 组 1..N-1 全部
  激活；异步加载窗口内先到的 bypass 请求被 commit 的 false 抹掉；
  会话回放保存为激活的槽被 `onPluginSlotLoaded` 的无条件 mount-bypass
  下发覆盖成旁路（且旧回放只发 true 不发 false，激活槽无人解旁路）。
  ② **编辑器无可视化**：编辑器固定开在组 0（`PluginEngine()`），而组 0
  是唯一真旁路的实例（组 1..N-1 被 ① 误激活）→ 无 processBlock → 无
  表针，可听效果全部来自被误激活的组。**定性为 bug 而非策略**，无需
  「显示/不显示实时流」开关。
- **内容**：引擎挂载恒旁路（commit 存 true，单源真值，三路时序全部
  免疫）；UI 删除冗余 mount-bypass 下发（它是会话回放覆盖的根源）；
  会话回放恒发保存的 bypass 值；isolate 对在途加载窗口内的 bypass
  请求暂存、load 完成后补发（非桥异步路径竞态）；VB 桥路径 load 同步
  无竞态、镜像回写在挂载旁路语义下自洽（无需改桥）。
- **与 Z12 超预算保护的适配**：槽级 bypass 与链级 enable 正交——旁路槽
  不进音频路径（`processInterleavedN` 早退），挂载窗口内链零负载，天然
  不触发保护；用户解旁路后若重插件超预算，Z12 链级收窄照常生效（链
  掩码决定哪些组进路径，槽 bypass 决定槽是否进路径），保护退出后掩码
  重放不碰槽 bypass。加载期旁路（g_loadSuspending）同理不受影响。
- **行为影响**：① 所有模式（本地/VAIO/ASIO/APO/VB）挂载后槽一律旁路
  （UI 橙色「旁路」），用户显式打开才生效——与 UI 既有显示语义首次
  真正对齐；② 挂载瞬间重插件零音频冲击（此前出厂激活会立即吃 CPU）；
  ③ 旁路期间 F-2 真旁路把插件 deactivate（VST3 setActive(false)），
  编辑器无表针属预期；④ 优雅卸载的 bypass:true 前置（unload 流程）
  与挂载旁路衔接一致，无残留。
- **验收**：`smoke_plugin_bypass_lifecycle` 挂载断言翻转（==1）+ 5 轮
  切换稳态逐位不回归；`smoke_vm_plugin_load_fast` 新增「挂载即旁路」+
  「解旁路后 processCalls 恢复」断言；9 个旧契约冒烟补显式解旁路后
  全量 100%；flutter analyze 零问题；plugin/会话相关 Dart 测试全过。
  9 个测试文件：plugin_host / plugin_host_process（4 处 load）/ pdc /
  bus / chain_stages / channels / chain_enable / cross_mode_consistency /
  bypass_lifecycle。
- **上游同步冲突风险**：低（engine 单行语义翻转 + Dart 三处小改；
  vendor 代码零触碰）。

## P-042 插件扫描目录改版——显式目录列表 / 平台预置 / 内置目录 / 厂商分组（实施：2026-10-28）

- **状态**：已实施（2026-10-28）
- **位置**：新增 `app/auradsp_app/lib/core/plugin_scan_dirs.dart`（模型 +
  平台目录发现）与 `lib/features/plugins/plugin_scan_dirs.dart`（独立 UI 文件，
  原 `plugins_dirs.dart` 的 part 文件删除）；`lib/core/config.dart`
  （`customPluginDirs` → `pluginScanDirs` 条目 + `pluginScanDirsSeeded` 迁移）、
  `lib/core/text_collation.dart`（新增）、`lib/core/state/state_session.dart`
  （目录操作 API + 内置目录归一 + 首次播种）、`lib/core/plugin_manager.dart`
  （`setScanDirs` / `pluginGroups` / 预留格式计数）、
  `lib/features/plugins/plugins_list.dart`（厂商分组 + 扫描占位 + 格式药丸）、
  `lib/features/plugins_page.dart`（挂载新 section、移除右上角打开文件夹）、
  三语 arb + gen-l10n。
- **动机**（用户定案）：① 「自定义插件检索目录」名不副实——实际依赖引擎隐式
  默认目录，用户移除/取消勾选在引擎侧不生效；② 目录管理展示形态差（Chip 墙，
  无勾选、无逐条打开）；③ 插件列表无分组，百级条目难找。
- **内容**：
  · 目录即真值：`pluginScanDirs` 条目含 path/enabled/builtin；UI 多选列表
    （左复选框、右「打开文件夹」「移除该条」），列表左上全选（三态）+ 清除；
    「添加目录」保留在卡片头；插件库卡片右上角打开文件夹按钮删除。
  · 平台预置：仅首次播种（`pluginScanDirsSeeded`），且目录必须真实存在——
    Windows：CommonProgramFiles/LOCALAPPDATA 的 VST3/CLAP 与 VST2 常见目录 +
    HKLM/HKCU\SOFTWARE\VST 的 VSTPluginsPath（reg.exe best-effort）；
    macOS：/Library 与 ~/Library/Audio/Plug-Ins 下 VST3/CLAP/VST/Components；
    Linux：/usr/lib、/usr/local/lib 与 ~/.{vst3,clap,lv2,vst}。
  · 内置目录：`<配置根>/plugins` 自动创建、恒启用、不可移除（UI 禁用移除按钮
    并标注「内置」），为未来自带插件预留。
  · 引擎只扫传入目录：`collectSearchPathsLocked` 有显式目录时不再叠加默认目录
    （空输入保留默认兜底，兼容脚本/冒烟）。
  · 列表按厂商分组：厂商字典序（大小写/变音符号折叠 + 数字自然序；非拉丁按
    码位稳定排序，明确不做拼音序），组内插件同名序，未知厂商沉底。
  · 预留格式：FilterPills 增加 VST2 / AU / LV2（灰显不可点 + 悬停「后续版本
    支持」）；`PluginFormat` 已能解析三种格式，驱动实现后即刻可用。
- **附带修复**（本轮门禁暴露的历史欠款）：① `liveprog_page.dart` 字号恢复
  提示硬编码中文 → `liveprogFontReset` 三语词条（CJK 棘轮归零）；②
  `setLiveprogParam` 未同步 `lpSliderValues` → 同签名重应用会复活声明默认值，
  用户旋钮值被覆盖（10-27 滑块重构遗留，`config_and_presets` Liveprog v2 用例
  抓到）；③ `eel_editor_test` 断言串与 10-27 改版后的 `eelEmptyInit` 文案漂移
  → 改为匹配 @init 语义（保持定位/blocking/行号意图）。
- **验收**：新增 `test/plugin_scan_dirs_test.dart` 11 项（排序/迁移/目录过滤/
  分组）全过；`flutter analyze` 零问题；`config_and_presets` 86 项全过；
  全量 Dart 串行 559 项中仅剩环境型 loading/did-not-complete（被点名文件单跑
  全过）；`runner.py --smoke` 100%。
- **上游同步冲突风险**：低（全部为 Dart 侧与 UI；引擎仅一处目录收集策略）。

## P-043 深扫挂死防护——单项超时 / 宿主 IPC 超时 / 前端中断保列表（实施：2026-10-28）

- **状态**：已实施（2026-10-28）
- **位置**：`engine/plugins/driver/plugin_scanner.cpp`（单项元数据查询超时守卫）、
  `engine/plugins/api/plugin_host.h`（ScanJob 诊断计数）、
  `engine/plugins/host/plugin_host_client.{h,cpp}`（带超时的 IPC 读 + 超时杀宿主）、
  `app/auradsp_app/lib/engine/audio_slots.dart`（中断判定）、
  `lib/core/plugin_manager.dart` + `lib/core/state/state_events.dart`（aborted
  语义：保留上次结果 + 提示）。
- **动机**（用户实测）：深扫需 LoadLibrary/实例化插件，个别插件在现场卡死
  （甚至弹出自己的 UI），整条扫描链路永久阻塞，UI 停在「正在扫描」，只能重启
  应用；且一次失败会把整份插件列表清空。
- **内容**：
  · 进程内深扫：每个候选的元数据查询放 detached worker，主扫描线程最多等
    2500ms；超时 → 放弃该候选并回退「快速信息」条目（标注「深度扫描超时」，
    仍可正常尝试挂载——挂载路径有独立的异步超时保护），扫描继续推进。放弃
    线程无法安全回收，设上限 4（`kScanAbandonLimit`），超过即停止深扫（后续
    候选降级快扫）。硬隔离仍建议 `AURA_PLUGIN_HOST_MODE=process`（进程外宿主）。
  · 进程外宿主：`readAllTimeout`（PeekNamedPipe 轮询 2ms + 进程存活检查），
    扫描类操作 8s、其余 60s；超时 = 杀宿主进程 + 标记管道失效，下次操作自动
    重启干净宿主。
  · 前端：`_scanChunked` 区分「正常扫完」与「中途中断」（stepped==0 且
    processed<total）→ `pluginScanned.aborted`；管理器收到 aborted 时**保留
    上次成功列表**并提示「扫描中断…」，绝不用残缺/空表覆盖。
- **验收**：`runner.py --smoke` 100%（含 plugin_host_process / plugin_bus 等
  深扫相关）；引擎构建零警告；Dart 侧 aborted 语义由既有用例回归。
- **上游同步冲突风险**：低-中（scanner 的扫描循环改写为守卫形态；宿主客户端
  请求签名增可选参数，调用点默认值兼容）。

## P-044 pchip 初始化报警静默化（实施：2026-10-30）

- **状态**：已实施（2026-10-30）
- **位置**：`engine/legacy/jdsp/generalDSP/interpolation.c`
  （`cubic_hermite_init`）。
- **动机**（全量审查 E-01）：原 vendor 对非严格递增横坐标逐点 `printf`。
  用户拖动 comp 频带滑块造成频点交叉时，控制线程同步 IO 实测刷出
  **5008 行 / 389 KB** 日志；且报警后并不中止，`upper_bound` 仍会在无序
  数组上取段，导致压缩曲线失真。
- **内容**：删除 `n < 4` 与单调性检查的 `printf`，改为 `assert`（Release
  `/DNDEBUG` 下零开销零输出，Debug 仍能在开发期发现新的违规调用方）。
  合法性由引擎侧 `apply_comp` 保证：7 组 `freqN/gainN` 先按频率成对排序，
  再以 1 Hz 最小间隔拉开并回压到 20000 Hz 上限（见 `engine/chain/
  engine_chain.cpp` 的 `sort_comp_bands`）。
- **验收**：`smoke_comp_band_order.py`（交叉/等值/全 20000 三组频带，
  输出有限性 + 参数回读 + 子进程日志零报警）；`runner.py --smoke` 全绿。
- **上游同步冲突风险**：低（仅删除两处输出，函数签名与数值行为不变）。

## P-045 eel2/nseel-compiler.c + liveprogWrapper.c + Effects/aura_eel_ram.c — gmem 按需物理提交（2026-10-31）

- **状态**：已实施（2026-10-31）
- **位置**：`engine/legacy/jdsp/Effects/eel2/nseel-compiler.c`
  （`NSEEL_VM_getram` / `NSEEL_VM_free`）、`engine/legacy/jdsp/Effects/liveprogWrapper.c`
  （`LiveProgCompileInto`）、新增 `engine/legacy/jdsp/Effects/aura_eel_ram.{h,c}`。
- **动机**（内存审查）：EEL2 的 gmem 是 `1<<24` 个 float（64MB）。VB 回调模式下
  一个进程创建 8 个总线引擎（+1 软件引擎），每个引擎编译同一份 liveprog 脚本；
  脚本一旦引用 gmem（`x[y]` / tds / IIR 分频等），每个 VM 实打实 `calloc(64MB)`；
  且 `LiveProgCompileInto` 每次编译还 `memset` 整块 64MB（把所有页都触碰一遍）。
  实测 9 个 VM = 576MB 常驻，叠加每 handle ~25MB 的 vendor 结构后进程约 1.4GB。
- **内容**：
  - 新增 `aura_eel_ram_*` 分配器：Windows 走 `VirtualAlloc(MEM_RESERVE, PAGE_NOACCESS)`
    + 预提交 1MB + VEH（`AddVectoredExceptionHandler`）按 64KB 页提交；POSIX 继续
    `calloc`（本身惰性零页）。已提交前缀由 SRW 锁保护的登记表记录。
  - 编译前清零改为 `aura_eel_ram_clear()`：只 memset 已提交前缀；未提交页天然为 0，
    与旧「整块 memset」语义一致。
  - `NSEEL_VM_free` 改走 `aura_eel_ram_free()`（`VirtualFree(MEM_RELEASE)`）。
- **验收**：`smoke_liveprog_gmem.py` 新增 [E] 单句柄增长 < 60MB（旧 ~89MB）、
  [F] 8 并发引擎总增长 < 320MB（旧 ~700MB）、[G] 深层 `gmem[3000000]` 页提交
  读写正确；`smoke_liveprog` / `smoke_liveprog_race` / `smoke_chain_meter` 全绿。
- **风险**：Windows 下首次触碰未提交页会走一次 VEH + `VirtualAlloc(64KB)`。
  预提交 1MB 覆盖绝大多数脚本的低地址用法；只有深层/大延迟线脚本会在运行期
  偶发按页提交（每 64KB 一次），不在音频块热路径的常规节奏内。
- **上游同步冲突风险**：中（`nseel-compiler.c` 两处函数体 + 头文件声明；
  逻辑替换，签名与 ABI 不变）。
- **标记格式统一（2026-11-24，审查 M10）**：五处 `[AuraDSP … P-045]` 已改标准格式 `[PATCHED-AuraDSP P-045 …]`；补丁点另含 ns-eel-int.h 一处（gmem 惰性物理提交声明）。

## P-046 jdsp_header.h — comp 槽位按 P-034 设计收回 9 槽（2026-10-31）

- **状态**：已实施（2026-10-31）
- **位置**：`engine/legacy/jdsp/jdsp_header.h`（`AURA_COMP_SLOTS`）。
- **动机**（内存审查）：P-034 文档与 `CompressorCommit` 注释都写「8 活动槽 +
  1 影子槽」，但宏实际是 `AURA_COMP_CHANNELS * 2 = 16`。每个 `FFTCompander`
  ～1.5MB，每引擎因此白占 ~10.8MB；VB 回调的 8 总线 + 1 软件引擎共 9 份，
  进程多出约 100MB。
- **内容**：`AURA_COMP_SLOTS` 改为 `AURA_COMP_CHANNELS + 1`（9）。提交路径
  本就是「逐声道选非活动槽 → 换指针 → 退休槽满足 `compInFlight==0` 或
  `compProcCount>=retiredAt` 后复用」，9 槽语义与 P-034 完全一致；
  8 通道逐次重建时最多多等几个音频块边界，仍受 `kCompSlotWaitMs=500ms` 上界。
- **验收**：`smoke_liveprog_race.py`（RT max 2.49ms < 5ms，168 次编译无卡顿）、
  `smoke_b1d_comp_startup.py`(82)、`smoke_comp_band_order.py`、
  `smoke_chain_meter.py` 全绿；9 空引擎进程增量 327.7MB → 250.7MB。
- **上游同步冲突风险**：低（单宏值 + 注释）。
- **标记格式统一（2026-11-24，审查 M10）**：jdsp_header.h 的 `[AuraDSP P-046 2026-10-31]` 已改标准格式 `[PATCHED-AuraDSP P-046 2026-10-31]`。

## P-047 engine/engine_internal.h + engine/chain/engine_chain.cpp + engine/auradsp_engine.cpp + engine/engine_param_table.h + engine/dsp/dsp_spatial.cpp — 逐声道池双槽化 + 拓扑重置改请求位（L-01 / L-02，2026-10-31）

- **状态**：已实施（2026-10-31）
- **依据**：`docs/adr/ADR-011-no-shared-mutable-dsp-state.md`；
  `docs/30-审查/未决任务复核-2026-10-31.md` §3.1（L-01）/ §3.2（L-03 池部分）/ §3.3（L-02）
- **位置**：
  - `engine/engine_internal.h`：新增嵌套结构 `auradsp_handle_s::PoolBank`；
    `ArbmagPool` / `EqPool` 由「8 个裸指针 + 裸 int loaded」改为「2 个 bank +
    `active` / `proc_count` / `in_flight` 三个原子量」；新增 `reset_req` 原子标志与
    RT 独占快照字段 `eq_pool_bank` / `arbmag_pool_bank`。
  - `engine/chain/engine_chain.cpp`：新增影子槽基础设施（`pool_now_ms` /
    `pool_yield` / `pool_sleep_ms` / `pool_pick_shadow` / `pool_publish`）；
    `arbmag_pool_alloc/free/reload` 与 `eq_pool_alloc/free/reload` 改走影子槽；
    新增 `arbmag_pool_disable`；`arbmag_pool_process_strided` /
    `eq_pool_process_strided` / `eq_process_mc` 改读块首快照；
    `process_multichannel_chain` 入口取快照并维护守卫计数、出口释放在途计数；
    `reset_channel_state` 拆为控制侧 + 新增 RT 侧 `reset_channel_state_rt`。
  - `engine/auradsp_engine.cpp`：`auradsp_process` 入口消费 `reset_req`。
  - `engine/engine_param_table.h`：`arbmag_pool_disable` 取代直写 `loaded`；
    新增 `arbmag_refresh_vendor_conv`（与 P-048 配套的锁）。
  - `engine/dsp/dsp_spatial.cpp`：`spatial_reset` 的调用方由控制线程迁至 RT 线程
    （只做 memset + 标量写，RT 安全）。
- **动机**：控制线程对池内共享 `FFTConvolver1x1` 调 `LoadImpulseResponse`，而该函数
  首步即 `FFTConvolver1x1Free`（free 掉 `_fftBuffer` / `_overlap` / `_inputBuffer` /
  `_segments*`），RT 此刻可能正在同一实例上跑 `FFTConvolver1x1Process`
  ⇒ **释放后使用（UAF）**，崩溃级。`EqPool.loaded` / `ArbmagPool.loaded` 还是跨线程
  读写的裸 `int`。另：`reset_channel_state` 直清 RT 正在使用的非原子状态
  （gate / filter / shelf / dyneq / tube / limiter / haas / spatial …）⇒ 数据竞争。
- **内容**：
  1. **双槽化（L-01 / L-03 池）**：每个池 2 个 bank（活动槽 + 影子槽），每 bank 持有
     `kMxMaxChannels` 个卷积器。控制线程只在影子 bank 上重建 IR，成功后原子发布
     `active`；RT 在 `process_multichannel_chain` 入口取一次快照，块内不碰换出的 bank。
     `loaded` 标志下沉到 bank 内（不再是跨线程裸 `int`）。
  2. **在途守卫**（与 comp B1-c 同式）：复用已退役 bank 前须满足 (a) `in_flight == 0`
     或 (b) `proc_count >= retired_at`；皆不满足时控制侧有界等待 500ms 墙钟
     （自旋 60000 次优先），仍不可用则放弃本次重载（旧 IR 继续生效），
     **绝不原地重建活动槽**。
  3. **请求位（L-02）**：`reset_channel_state` 只做控制侧工作并置位 `reset_req`；
     RT 在 `auradsp_process` 入口消费后执行 `reset_channel_state_rt`。
- **验收**：`test/smoke/smoke_pool_race.py`（已挂 `runner.py`）。反向验证（脚本化，
  `python tools/probe/prefix_toggle.py revert` → 重建）四阶段全部转红：
  阶段① RT 第 12 块访问违例、阶段② RT 第 11 块访问违例、阶段③ 撕裂 1342.7%
  （阈值 700%）、阶段④ RT 第 225 块访问违例；`restore` + 重建后 43 项全绿。
- **上游同步冲突风险**：无（不涉及 vendor 代码；`engine/` 为自研层）。
  内存代价：两池卷积器数量各翻倍，合计约 **+2.3MB**。

## P-048 jdspController.c — arbmag stage 取 jdsp_lock（L-03 主卷积原位刷新竞态，2026-10-31）

- **状态**：已实施（2026-10-31）
- **位置**：`engine/legacy/jdsp/jdspController.c`（`kAuraStages[]` 表项 `arbmag`）。
- **动机**（`docs/30-审查/未决任务复核-2026-10-31.md` L-03，ADR-011）：
  vendor 的 `ArbitraryResponseEqualizerStringParser`（`Effects/arbEqConv.c`）对
  `jdsp->arbMag.conv` 做**原位** `FFTConvolver2x2RefreshImpulseResponse`
  —— 逐段改写 IR 的频域段（`_segmentsLL/RRIRRe/Im`）。而 RT 的 `stage_arbmag`
  正在**同一个对象**上跑 `FFTConvolver2x2Process`（`arbEqConv.c:53`），
  两者无任何互斥 ⇒ RT 可能读到「一半新、一半旧」的 IR，滤波器响应既不是
  曲线 A 也不是曲线 B（撕裂）。实测（`tools/probe/probe_arbmag_tear.py`）：
  无锁时块间最大相对偏离 2397% / 1002% / 3794% / 50810%；加锁后稳定在
  341.52% / 341.47% / 341.66% / 341.5%（合法瞬态，两分布完全不重叠）。
- **内容**：`kAuraStages[]` 的 `arbmag` 项 `lock` 由 `0` 改为 `1`，RT 在该 stage
  取 `jdsp_lock`；控制侧（`engine/engine_param_table.h` 的
  `arbmag_refresh_vendor_conv`）刷新主卷积前同持 `jdsp_lock`。符合 CLAUDE.md
  既有铁律「控制侧结构变更路径必须同持 jdsp_lock」。
- **为何不用影子槽**：主卷积是 vendor 的 `FFTConvolver2x2`，双缓冲需侵入
  `ArbEqConv` / `arbitraryMagnitude` 结构体（新增 convB + activeConv + 守卫计数），
  而刷新本身只是 IR 段重写、无全量重算，耗时亚毫秒级 —— 锁的持有时长可控。
  对比：comp/ddc/liveprog 当年改影子槽，正是因为它们持锁时长 = 全量重算时长
  （comp 实测单块尖峰 342ms）。逐声道池（eq / arbmag 池）走的是影子槽路线，
  见 `engine/engine_internal.h` 的 `PoolBank` 与 ADR-011。
- **影响面**：离散多声道路径不走 vendor 链的 arbmag（改用逐声道池，见
  `process_multichannel_chain` 的 `g.arbmag = 0`），该锁只影响立体声 / 矩阵 /
  双耳三条路径。刷新期间 RT 在 arbmag stage 阻塞一次（实测单块尖峰
  1.08~1.79ms，无可闻卡顿）。
- **附带说明**：`arbMag` 的 Free+Load 崩溃级路径
  （`ArbitraryResponseEqualizerEnable(forceRefresh)`）在 Windows 桌面端**不可达**
  —— `JamesDSPSetSampleRate` 仅由 Android AudioEffect 入口 `EffectDSPMainCommand`
  调用，不在 `.def` 导出表内（与 P-022 的「热切路径仅供 Android」同源）。
  该路径仅 Android 侧同源存在，加锁改造同样覆盖之。
- **验收**：`test/smoke/smoke_pool_race.py` 阶段③（撕裂检测）反向验证转红
  （max_dev 1342.7% > 阈值 700%），还原后全绿。
- **上游同步冲突风险**：低（`kAuraStages[]` 表项单字符 `0`→`1` + 注释）。

## P-049 44.1k/20k 跨采样率塌陷三根因：电子管过采样截止、混响 dry 双注入、EQ 目标曲线/探针轴（A-06，2026-11-01）

- **状态**：已实施（2026-11-01）
- **位置**：
  - `engine/legacy/jdsp/Effects/vacuumTube.c`（2x 过采样分支）
  - `engine/legacy/jdsp/generalDSP/digitalFilters.c` / `.h`（`oversample_makeSmpCutoff`）
  - `engine/legacy/jdsp/Effects/reverb.c`、`jdsp_header.h`（`sf_reverb_state_st.dry2`）
  - `app/auradsp_app/lib/core/state/state_eq.dart`（`eqWorkingRateFor`、目标曲线、响应探针）
  - `tools/probe/audio_quality_eval.py`（工作率/参考率/整数样本测量窗）
- **现象**：同一预设 44.1k 下 20 kHz 比 48k 低 12~23 dB；V-Shape/Pop 在
  44.1/48/96/192k 的 20k 频响不一致。1 kHz/100 Hz 早已一致，问题只在高频。
- **根因 1（主因，-10.6 dB）**：立体声链走 vendor `VacuumTubeProcess`，2x
  过采样分支用固定的 `0.89 * 输入Nyquist` 作为 16 阶 Butterworth 抗混叠截止。
  44.1k 时截止 19.6k，20 kHz 落在过渡带；48k 时截止 21.4k，同频仅 -0.46 dB。
  修法：改为**固定绝对截止 21 kHz**（`cutoffRatio = 21000/(fs/2)`，低采样率
  钳到 0.95 防越界）。实测 20k：44.1k -0.94 dB / 48k -0.96 dB（差 0.02 dB）；
  首个镜像 24.1k/28k 仍有 -62/-129 dB 抑制。`oversample_makeSmp()` 保留
  0.89 默认，dbb 等旧调用方行为不变。
- **根因 2（混响，-5.7~-10.7 dB 且随率变化）**：自定义混响路径（`preset=-2`）
  把 dry 注入两次：一次经 `inpdelay` 进入过采样环，一次在环外直接相加。
  `delay_make` 把 `predelay=0` 的 `inpdelay` 钳到 1 样本，于是 dry 变成
  `dry*(1+z^-1)` 两抽头梳状：DC +6 dB、44.1k/20k -10.7 dB、48k/20k -5.7 dB。
  修法：`sf_reverb_state_st` 新增 `dry2`；预设路径保持 `dry2=dry`（音色不变），
  `Reverb_SetNative` 的自定义路径置 `dry2=0`，只保留环外一次无延迟 dry。
  实测 `wet=0,dry=1` 在 44.1/48/96/192k 全频段 0.00 dB；Pop 混响段跨率
  20k 差 ≤0.25 dB。
- **根因 3（EQ 曲线/探针轴）**：`eq.curve` 目标曲线与 UI 响应探针原先按
  **设备率**生成。96k/192k 设备上 vendor 实际在 48k 工作域执行，RBJ 钟形
  的 `f/fs` 归一化让带宽随设备率变化（实测 V-Shape 20k 差 9 dB、Pop 10k
  差 9.5 dB）；探针还按设备率标定 FFT 轴，96k/192k 的曲线被拉伸 2×/4×。
  修法：新增 `eqWorkingRateFor()`，严格镜像 `jdspController.c` 的
  `JamesDSPInit` 判定（44.1/48 原生；96/192/32k→48k；88.2/176.4/22.05k→44.1k）；
  频率轴/Nyquist 与响应探针按工作率，探针上限再与设备 Nyquist 取小；
  钟形目标曲线固定按 **48k 共享参考率**（`eqTargetReferenceRate`）计算，
  使 44.1/48/96/192k 下发同一条绝对曲线，同时保持 48k 现有音色不变。
  Python 探针同步实现 `eq_working_rate()`/`EQ_TARGET_REFERENCE_RATE`，并把
  测量窗改为整数样本（`nm=round(meas_s*sr)`）消除 44.1k 的 scalloping。
- **验收**：
  - 全链稳态（-24 dBFS 基波）20k：V-Shape 44.1/48/96/192 =
    -1.25/-1.25/-1.25/-1.66 dB；Pop = -1.76/-2.01/-2.00/-2.41 dB。
    1k/10k/16k/18k 跨率差均 ≤0.4 dB（原 44.1/20k -12~-23 dB）。
  - `smoke_tube.py` 新增 20k 通带断言：44.1k/48k 均 >-1.5 dB 且差 <0.3 dB。
  - `smoke_reverb_native_params.py` 新增干声第 1 帧断言，锁定无 `1+z^-1` 梳状。
  - `flutter analyze` 无问题；`eq_working_rate_test.dart` 等 EQ 测试全绿；
    `test/runner.py --smoke` 127 PASS / 0 SKIP / 0 FAIL（D6 编号门禁在本节登记后复跑）。
- **影响面**：仅 44.1k 工作域的高频（20k 附近）与 96k/192k 设备的 EQ 显示/
  曲线；44.1k 之外的所有频段、所有预设的低频/中频行为不变。预设路径混响
  保持 `dry2=dry`，A/B 音色不跳变。

## P-050 jdsp/Effects/vdc.c — PeakingFilterResampler 跳节错位修复（V-02，2026-11-20）

- **问题**：重采样第一遍按原下标 `i` 把每节的（增益， 中心频， 带宽）存入
  `cell[*][i]`（含被跳过的节），第二遍按 `0..outSOSCount-1` 读取设计输出
  滤波器。被跳过的节（`centreFreq >= outFs`）不在尾部时，输出集合错位：
  含被跳节、丢末尾保留节——曲线错误，无崩溃表象。2026-10-12 体检报告
  V-02 提出、2026-11-20 复核报告确认代码形态仍在，本轮定罪修复。
- **修法**：按保留序压紧写入——仅在保留判据成立时把三元组写入
  `cell[*][outSOSCount]` 后再递增计数，读写下标一致。保留判据
  （`centreFreq < outFs - DBL_EPSILON`）与设计公式一字未动；全保留或
  尾部跳节时输出与原实现逐位一致。
- **影响面**：仅非 44.1/48k 采样率下加载 DDC 且存在中段跳节时
  （`outFs` 不高于约 24k，如 22050/16000 Hz 设备率）。常规 44.1/48k
  直采路径与高采样率全保留路径不变。
- **验收**：`test/smoke/smoke_ddc_parser_guard.py` 在 22050 Hz 下以
  1000/23000/5000 Hz 三节构造 DDC，断言 5000 Hz 的 −12 dB 保留节生效
  （修复前该节被丢弃、衰减不出现）。

## P-051 jdsp/Effects/vdc.c — DDCParser 边界与非有限值加固（V-03，2026-11-20）

- **问题**：① `get_doubleVDC` 用 strtod 解析，"nan"/"inf" 文本被当作
  有效数字（不置 ERANGE），非有限系数进入 SOS 链毒化输出；
  ② `DDCParser` 两节共用一个由 SR_48000 起数到串尾的数字个数：44.1 节
  偏短时扫描越节串入 48k 节数字，极端时越过结尾 NUL 越界读；个数非
  5 的倍数时尾组写出 `df[sosCount]` 造成堆溢出。
- **修法**：`get_doubleVDC` 增加 `isfinite` 拒绝；解析拆为按节辅助
  `DDCParseSection`（扫描严格限制在本节 `[start, end)` 内、读满本节
  个数才成功）与 `DDCCountNumbers`（节内逗号计数）；两节个数必须相等
  且为 5 的倍数，否则整份拒绝（`DDCParser` 返回 0，上层保持旧视图、
  报解析失败）。分配失败亦走拒绝路径。
- **影响面**：合法文件（两节等长、全有限数、无尾随逗号）解析结果与
  原实现一致；畸形文件由「静默错位/越界」改为「明确拒绝」。
  `jamesdsp.c` 的 stringEq 路径共用同一解析器，同等受益。
- **验收**：`test/smoke/smoke_ddc_parser_guard.py` 覆盖 nan/inf 标记、
  44.1 节截断、两节个数不等、个数非 5 倍数四类畸形输入均被拒绝
  （set_param 非零且 ddc.ready=0），合法文件对照组正常加载。

## P-052 jdsp/Effects/eel2 — gmem 索引掩码回绕（审查 H2，2026-11-24）

- **问题**：gmem 寻址两条路径不钳位：① 解释器 `EEL_BC_MEGABUF`
  （glue_port.h）索引只转 uint32 相加，负索引回绕、≥2^24 落 64MB
  池外堆内存；② `__NSEEL_RAMAlloc`（ns-eel-int.h）基址原样相加，
  eel_matrix 内建族与 MemSet/MemCpy 的基址同样可落池外（后者的
  分块长度按块内位置计算、基址却没掩码）。脚本一行 `gmem[-1]=x`
  即可在 RT 线程堆外读写/崩溃。
- **修法**：两处统一按 `& (NSEEL_RAM_ITEMSPERBLOCK - 1)` 掩码回绕
  进 2^24 单块池，与上游 EEL2 原生后端的块内寻址语义一致（上游
  多块时高位选块，本仓单块池取模回绕）。合法索引（0 ≤ i < 2^24）
  行为不变。
- **残留**：eel_matrix 内建的跨度（rows×cols 等脚本给定的维度）
  未逐函数钳制——基址已关进池内，但「合法基址 + 超大跨度」仍可
  读出池尾之后；逐函数钳制属独立加固项，登记于全量审查报告
  （2026-11-24）批 D 候选，未在本号内处理。
- **验收**：`test/smoke/smoke_liveprog_gmem.py` 新增 [H] 越界回绕
  用例（gmem[2^24] 回绕落池头、gmem[-1] 读写自洽、进程存活；
  负索引具体落点随平台浮点→整数转换细节，不钉死）；既有
  [A]–[G] 不变。

## P-053 jdsp/Effects/eel2 + 两宿主 — EEL 执行预算与阻塞内建拒绝（审查 H1，2026-11-24）

- **问题**：脚本执行无任何时间/指令预算：`while` 上限 2^24、
  `loop(n)` 计数不钳（`loop(2000000000)` 近乎永久挂起），单个样本
  内即可把 RT 线程事实挂死；`sleep()` 无条件注册（上限 3e7 ms），
  两宿主从未调 `NSEEL_VM_SetFunctionValidator`。
- **修法**：① 解释器 `GLUE_CALL_CODE`（glue_port.h）加单次 execute
  循环迭代总预算 4,000,000：LOOP_END/WHILE_END 每迭代扣减，耗尽
  即按自然退出路径离环（栈清理同口径）——嵌套循环共享同一预算，
  恶意脚本最坏把单块拖慢数十毫秒级而非挂死，合法脚本（逐样本小
  循环、@init 数百万级表初始化）不受影响；② eel2 提供默认校验器
  `NSEEL_aura_default_validator`（nseel-compiler.c / ns-eel.h），
  编译期拒绝 `sleep`；立体声宿主（liveprogWrapper.c）与 MC 宿主
  （engine/dsp/dsp_mc_liveprog.cpp，非 legacy 侧只加注册一行）
  在 VM 创建后统一注册。
- **残留**：内建函数内部的长循环（如 memset 超大 len 的分块拷贝）
  不经解释器预算，属带宽型消耗而非挂死，未在本号处理；EEL 编译
  详细错误宿主仍未读取（P-003 既有欠账），sleep 拒绝在宿主侧
  表现为编译失败（status≠1）。
- **验收**：`test/smoke/smoke_liveprog.py` 新增第 10 节：sleep
  编译拒绝、@sample 中 loop(2000000000) 被截断且 process 迅速
  返回通路存活、@init 300 万次循环在预算内完整执行。
- **修订（2026-11-24 晚，批A 门禁实测后）**：单次 execute 口径被
  @sample 逐帧执行逐帧重置——loop(2e9) 每帧各烧 400 万次，
  3 块（480 帧/块）实测 43.7 秒，等于没有上限。预算改为双口径：
  未布防句柄维持单次 execute 预算（其他 EEL 消费者行为不变）；
  LiveProg 双宿主经 `NSEEL_aura_budget_arm`（nseel-compiler.c /
  ns-eel.h，句柄字段在 ns-eel-int.h）把 init/slider/process 句柄
  置托管模式——init 编译后布防一次，slider/process 每处理块开头
  各补满 400 万次，块内逐帧共享。@init 300 万次仍在单次布防内
  完整执行（验收 10c 不变）。

## P-054 eel2（ns-eel-int.h / ns-eel.h / nseel-compiler.c）— gmem 区惰性分配（2026-10-30 改动，2026-11-24 补登记）

- **位置**：`NSEEL_VM_getram` 访问器与 `ramPtr` 改指针（ns-eel-int.h
  两处、ns-eel.h 一处）；编译期内存访问构造 `nseel_createMemoryAccess`
  与 gmem 指针嵌入点 `NSEEL_PProc_RAM`（nseel-compiler.c 两处）。
- **改动**：gmem 区原为 VM 结构体内嵌 `float[1<<24]`（64MB），每个
  VM 一建就吃满（三槽 × 多 handle 让空闲进程白占约 1.5GB）；改为
  首次真正用到 RAM（x[y]/gmem/tds 等）时才 calloc 64MB（仍全零，
  语义不变），未用 RAM 的脚本零占用；编译期确保已分配再嵌入指针，
  否则 ramPtr 为 NULL 首访即 AV。
- **与 P-045 的关系**：P-045（2026-10-31）是在本号惰性分配之上的
  进一步优化——64MB 只保留地址空间、首次访问按页物理提交（VEH）。
  两号独立成立：无 P-045 时本号是 calloc 一次到位。
- **补登记缘由（审查 M10，2026-11-24）**：本改动原只有
  `[AuraDSP 2026-10-30]` 日期标记、无编号无登记，补丁门禁
  （patch_id_scan）不可见；本次统一改标准格式
  `[PATCHED-AuraDSP P-054 2026-10-30]` 并补本条。同轮一并统一：
  P-045 五处、P-046 一处缺 `PATCHED-` 前缀的标记，P-006/P-007 在
  multimodalEQ.c 的三处裸标记，全部改为标准格式（各条目下有
  一行 dated 注记）。

## P-055 convolver1D（jdsp/Effects/convolver1D.c）— finalImpulse 空指针检查顺序（2026-11-25，审查 L1）

- **位置**：`Convolver1DLoadImpulseResponse` 的 finalImpulse 分配处
  与 `bufDeleteAndUnlock` 失败路径清理处（共两处标记）。
- **改动**：finalImpulse 的 NULL 检查原写在 memset 之后——OOM 时
  先对空指针 memset 直接崩溃，走不到失败路径；检查前移到
  memset 之前。失败路径逐声道释放循环同样在 finalImpulse 为空
  时解引用它，补 `if (finalImpulse)` 守卫（其余到达该路径的
  调用点行为不变）。

## P-056 jdsp/Effects/eel2/glue_port.h — 解释器栈 PUSH 饱和 + MOVE_STACK 钳制（2026-11-25，审查 L15）

- **问题**：字节码解释器 `GLUE_CALL_CODE` 的帧内栈（32KB 局部
  数组）无任何溢出检查（上游自带 TODO）：`EEL_BC_STACK_PUSH` 只
  递减 stackptr，深递归/深嵌套脚本可把 stackptr 推过数组底、写坏
  RT 线程栈；`EEL_BC_MOVE_STACK` 的帧调整量同样无钳制。
- **修法**：① PUSH 改饱和语义：stackptr 已到栈底时不再递减、写
  入栈底槽并置 `aura_stack_overflow` 标志（宏保持表达式形态，
  LOOP 计数等以 PUSH 返回值判读的调用点语义不变）；② MOVE_STACK
  执行后越界即钳回栈内并置同一标志；③ 派发循环头检查标志，置
  位即中止本次 execute。合法脚本的嵌套/调用深度远小于 4096 槽，
  行为不变；病理脚本只损失本次执行，不再内存破坏。
- **残留**：饱和后本次 execute 的中间结果不可信（栈底槽被覆写），
  属预期——目标是内存安全而非为病理脚本保结果；VM 的 fp 栈为
  独立结构，不在本号范围。
- **验收**：开发机门禁全量 smoke（smoke_liveprog 系列含预算用例
  10a/10b/10c 不回归）。

## P-057 jdsp/Effects/eel2/eel_matrix.h — 内建矩阵族跨度守卫（2026-11-25，审查 P-052 残留）

- **问题**：eel_matrix 内建族（determinant/rank/transpose/pinv/
  cholesky/mldivide/quadprog/lsqlin/roots/firls/zp2sos 等 19 个
  函数）的 rows/cols/长度全部来自脚本：基址已由 P-052 掩码进
  池，但跨度未钳——「合法基址 + 超大跨度」索引读出池尾，且
  rows*cols 在 int32 里先行溢出（malloc 尺寸与循环界随之失真）。
- **修法**：新增 `_eel_span_fits(offs, span)`：掩码后基址 + 元素
  跨度（int64 计算）必须整段落在池块内，与 nseel-compiler.c 的
  MemCpy 守卫同口径；19 个函数在首次 malloc/池访问前逐一校验
  其全部输入/输出跨度（含求解器输出 info 的 2 元跨度、zp2sos/
  tf2sos 按根数上界估算的 SOS 输出跨度），任一不合即整次调用
  拒绝（按各函数既有错误口径返回 -1/0），负维度/负长度同样拒绝。
- **残留**：求解器内部计算量（如大矩阵 determinant 的 CPU 时间）
  属带宽型消耗，不在本号范围（同 P-053 残留口径）。
- **验收**：开发机门禁全量 smoke（smoke_liveprog_gmem [A]–[H2]
  与内置脚本编译/运行不回归）。

## P-058 jdsp/Effects/eel2 矩阵形状、分配与求解失败契约（2026-11-25，审查 C1）

- **位置**：`eel_matrix.h` 全部矩阵包装器及其直接分配点；
  `numericSys/SolveLinearSystem/{inv,mldivide,mrdivide}.c` 的入口和工作缓冲分配。
- **问题**：P-057 的池跨度检查仍以 `rows*cols` 的乘积作为输入，未先拒绝负/零
  形状；负维度乘积可为正而穿透守卫，随后转置负索引读、求逆堆损坏。
  `mldivide`/`mrdivide` 维度不匹配时未写 `Y_size`，包装器按未初始化尺寸复制；
  多处分配结果未检查即解引用。
- **修法**：新增 `eel_matrix_shape_valid(rows,cols,span)`，统一在偏移、分配和
  数值调用前拒绝非正形状并计算 `int64_t` 跨度；求解器入口及所有失败路径发布
  `{0,0}` 输出维度，包装器仅在正输出尺寸且乘积不超过已验证容量时复制。
  所有本补丁范围内分配均检查 NULL，释放已得资源后按原函数错误口径返回；
  工作缓冲尺寸改以 `size_t` 计算。合法输入的数值算法与输出布局不变。
- **验收**：`test/smoke/smoke_eel_matrix_safety.py` 以独立子进程覆盖负转置、
  负求逆、维度不匹配、零 rank 与失败尺寸回读；修复前负转置读访问违例、
  负求逆 `0xC0000374`，修复后全部存活且输出有限。

## P-059 jdsp/Effects/eel2 — 矩阵原生函数 RT 入口守卫（2026-11-25，Task 5 / H3）

- **位置**：`engine/legacy/jdsp/Effects/eel2/ns-eel.h` 的 RT guard API 与 C++ RAII 边界；
  `nseel-compiler.c` 的线程局部 guard 与矩阵类内建入口；
  `eel_matrix.h` 全部 19 个包装器；`liveprogWrapper.c` 立体声 RT 块边界；
  `dsp_mc_liveprog.cpp` 多声道 RT 块边界；两处编译路径的初跑 `@slider`；
  `auradsp_engine.cpp` 公共 RT 处理入口。
- **问题**：矩阵求解/滤波器设计内建会在音频线程分配堆内存并执行无界数值
  循环；`linspace` / `peakFinder` 也分别包含长循环与堆分配。此前仅靠脚本
  迭代预算无法约束单个 native 调用，违反 RT 零分配与有界计算纪律。
- **修法**：新增单一 C 链接的 `aura_eel_rt_guard` 线程局部深度及饱和一次的
  矩阵拒绝诊断；公共 process、立体声 LiveProg 块与 MC LiveProg 块均进入
  可嵌套 guard，退出时恢复先前深度。所有矩阵类包装器在读取参数、分配或
  进入数值层之前检查 guard，命中即返回 `EEL_MATRIX_RT_FORBIDDEN`，不写日志、
  不做 IO。`@init` 编译/执行路径不进入 guard，合法预计算保持不变；编译路径
  额外初跑的 `@slider` 也进入 guard，避免绕过严格的 `@init`-only 契约。
- **验收**：矩阵安全 smoke 增加 stereo/MC 的 `@sample` / `@block` 拒绝、
  编译初跑 `@slider` 拒绝、固定墙钟上限、几何入口、guard 退出恢复与合法
  `@init` 预计算；原有 P-057/P-058 失败契约用例移到合法 `@init` 后继续执行。

## P-060 jdspController.c + polyphaseASRC + jdsp_header.h + auradsp_engine.cpp — ASRC 长度、分配与失败安全（2026-11-28，Batch 1 C-01/E-01）

- **问题**：三处 ASRC 缓冲布局按输入块长 `B` 分配 `tmpBuffer[0..3]`，但
  `DoASRC_fwd/bwd` 会写工作域长度 `D=ceil(B*fs/trueFs)`；低采样率下
  `tmpBuffer[2/3]` 稳定越界（8k/11.025k 实测堆损坏终止）。原布局还在替换前
  释放旧基址、失败后保留悬空内指针。近邻大约分频比进入最小相位 FHT 时，
  `num_taps*100` 的临时工作区可达约 192 MiB（48,048→48k 实测峰值 227 MiB）；
  `psrc_generate/clone` 不检查分配，失败会继续 `memcpy/memset`。
- **修法**：新增唯一 checked layout：`B=blockSizeMax`、
  `D=ceil(B*fs/trueSampleRate)`、`I=ceil(D/ratio)`、
  `scratch=max(B,D,I)`、`ring=next_pow_2(I)`；`tmpBuffer[0..3]` 四个分区均按
  `scratch` 分配，`[4/5]` 仍按 `ring` 分配。所有乘法/加法/FHT 长度先做
  `size_t` 与整数上界检查。替换缓冲先分配成功再释放旧基址；失败时清空所有
  内指针并发布不可用容量，`JamesDSPFree` 释放后清空六指针。
- **失败契约**：`JamesDSPReallocateBlock`/`JamesDSPInit` 返回状态；
  `JamesDSPInit` 的初始 ASRC/缓冲失败会清理过滤器、缓冲与 mutex 并返回 0，
  `auradsp_create` 据此返回 NULL。十个 PCM 处理入口及 StageSet 在存储/过滤器
  不可用时输出数字零并返回；`DoASRC_fwd/bwd` 再校验过滤器与长度，不调用
  未完成的 `SRCResampler`。`JamesDSPSetSampleRate` 先构建替换过滤器与缓冲，
  全部成功后才提交，失败保留旧状态。
- **E-01 最小相位上限**：约分后的 `num>256` 时强制线性相位。147/160 的
  44.1/48、88.2/96、176.4/192 常见路径保持原最小相位行为；1000/1001 或互质
  近邻率改用线性相位，避免数百 MiB FHT。`sample_ratio` 改欧几里得 GCD。
- **psrc 分配契约**：`psrc_generate/clone` 返回状态，仅在全部缓冲区与系数
  生成成功后发布过滤器；任一失败释放已得资源并清零。`psrc_free` 清零，
  `psrc_filt/stereo` 拒绝无效过滤器/缓冲，零长 history 不解引用。
- **RT 纪律**：Process/DoASRC 路径不新增分配、锁或 IO；块长超过控制侧预备容量时
  直接输出数字零，不在 RT 内调用 `JamesDSPReallocateBlock`。所有 PCM 入口不再因
  块长变化调用 `JamesDSPRefreshConvolutions`，避免卷积器重建引入分配与锁；零长度
  调用同样安全早退。新增分配只在 init、显式 reallocation、SetSampleRate 与 psrc
  构造路径。
- **采样率与 blob 事务性**：公共 ABI、Init 与 SetSampleRate 拒绝 NaN/Inf 和小数
  采样率，确保 float 布局与整数 ASRC 比率同源。`JamesDSPRefreshBlob` 改为先完整
  分配、解码、重采样到临时 bank，全部成功后才替换旧 bank；失败保留旧状态。
  SetSampleRate 的过滤器、存储与 blob 准备均在 `jdsp_lock` 外完成，仅在最终
  提交与效果刷新阶段持锁，避免重采样准备期间阻塞 RT。Init 失败调用已构造效果器
  析构，create 失败经统一 `cleanup_handle` 回收全部分配，不再只 `delete h`。
- **E-01 最小相位上限**：约分后的 `num` 或 `denom` 任一 >256 时强制线性相位，
  避免 191808Hz 这类分子未超限、插值分母 999 仍触发约 192 MiB FHT 的旁路。
  147/160 的 44.1/48、88.2/96、176.4/192 常见路径保持原最小相位行为；1000/1001
  或互质近邻率改用线性相位。`sample_ratio` 改欧几里得 GCD。
- **验收增量**：`smoke_asrc_safety.py` 覆盖 8k–32k、44.1/48、88.2/96、176.4/192、
  47952/47999/48048 与 191808Hz，以及 NaN/Inf/小数率拒绝、8k 块长 1、RT 固定容量
  源码不变式；内存上限 160 MiB。
- **上游同步冲突风险**：高（改 legacy 结构布局、Init 返回类型、blob 重建和 ASRC
  构造链；升级时需逐函数核对三处 layout、所有 PCM 入口和事务提交点）。

## P-061 FFTConvolver + convolver1D.c — 初始化、块长、几何与 OOM 守卫（2026-11-28，Batch 1 E-02）

- **问题**：四种 `FFTConvolver` 的 Init 只清部分字段，Free 也不发布明确的
  未初始化状态；Load 前 Process 会调用空函数指针/野指针。Load 不拒 NULL、
  非有限 IR 或 `blockSize>524288`，Refresh 不校验几何，分配失败直接
  `memset/memcpy`。`convolver1D.c` 的交织 IR 存储在 malloc 后立即 memcpy。
- **修法**：四个结构体新增 `_initialized` 与 `_irLength`；Init 全量 memset，
  Free 清理全部分配后全量 memset，只有 Load 完成才发布 initialized。
  Load 在触碰旧状态前验证 NULL、非零/最大块长、IR 长度、全部 IR 样本有限性
  与分配尺寸；Refresh 验证两侧 initialized、块/段几何与 IR 长度完全兼容。
  所有段表和段缓冲使用 calloc 并逐项检查，失败统一走 Free，支持部分分配清理。
- **Process 契约**：未初始化、已 Free 或关键指针/几何无效时，将请求的输出
  清零后返回，不读输入、不调用 FFT。正常 1x1/2x2 卷积算法与缓冲布局不变。
- **convolver1D**：交叠 IR 字节数与通道指针数组先做溢出检查；仅接受 1/2/4ch，
  在触碰旧状态前扫描全部 IR 样本的有限性；updateOld 的替代 IR 先 malloc/判空
  再复制，成功后才释放旧 IR，保留 P-055 的 finalImpulse 判空顺序与失败清理守卫。
- **验收**：`engine/tests/convolver_safety_test.c` 由 Windows/Linux CMake 各注册
  五个 CTest（uninitialized、oversized、invalid、refresh、normal）。修复前
  uninitialized/invalid/refresh 实测 segfault，oversized 四项守卫失败；
  修复后五项全绿，normal 的 1x1/2x2 与原地处理保持精确。
- **上游同步冲突风险**：高（四种结构体布局、Load/Free/Refresh 和 Process
  入口均改；升级时需保持 initialized 发布点与部分分配清理语义）。

## P-062 cpthread.h + jdspController.c — POSIX 递归锁与 Free 解锁序（2026-11-28，Batch 1 C-02）

- **问题**：非 Windows 使用默认 `PTHREAD_MUTEX_NORMAL`，`JamesDSPSetSampleRate`
  持锁调用 `ArbitraryResponseEqualizerEnable` 等同锁 setters 时必现自死锁；
  `JamesDSPFree` 在持锁状态销毁 mutex 后又调用 `jdsp_unlock`，属于 UB。
- **修法**：新增 `aura_mutex_init_recursive`，POSIX 在系统头前启用 `_GNU_SOURCE`
  并显式设置 `PTHREAD_MUTEX_RECURSIVE`（该常量是枚举，不能用 `#ifdef` 探测），
  Windows 沿用本就可递归的 CriticalSection；`JamesDSPInit` 改走该初始化。
  `JamesDSPFree` 先完成资源释放，再解锁，最后销毁 mutex 并清零
  `isMutexSuccess`，不再解锁已销毁对象。
- **验收**：`engine/tests/legacy_mutex_test.c` 在 Windows/Linux CTest 分别运行
  同线程二次加锁与 `Init→SetSampleRate(forceRefresh=1)→Free` 两个真实用例；
  Linux 修复前 recursive 用例 2 秒超时。
- **上游同步冲突风险**：中（改 mutex 初始化入口与 Free 尾部顺序；上游若变更
  锁生命周期需重新核对递归语义和解锁/销毁序）。

## P-063 multimodalEQ.c — 最后一个 EQ 轴点纳入增益钳位（2026-11-28，Batch 1 E-03）

- **问题**：`MultimodalEqualizerAxisInterpolation` 复制 15 个轴点后只遍历
  `gain[0..14]`，漏掉 `gain[15]`；后续 Nyquist 端点又直接继承该未钳位值。
  绕过 ABI 的直调可把 ±100 dB 送入滤波器设计。
- **修法**：仅钳位实际复制的输入区间 `gain[1..15]`，再由既有逻辑把
  `gain[0]` 与 `gain[16]` 分别继承首末钳位值，避免读取尚未初始化的端点。
- **验收**：`engine/tests/dsp_boundary_test.cpp multimodal_eq` 在 Windows/
  Linux CTest 验证首点 -100 dB、末点 +100 dB 均钳到 ±64 dB，且 Nyquist
  端点继承 +64 dB；修复前末点与端点两项判红。
- **上游同步冲突风险**：低（单处循环边界与注释，无结构或 ABI 变化）。

## P-064 multimodalEQ.c + jdsp_header.h — 影子刷新与在途排空（2026-11-28，Batch 1 C-06）

- **问题**：`MultimodalEqualizerEnable(forceRefresh)` 直接 `Free` 活动
  `mEQ.conv` 后重载，RT 可能同时持有其 IR/overlap 指针；原有换槽守卫只看
  `convProcCount`，音频停流时第二次更新会因计数冻结被静默丢弃。
- **修法**：复用 `conv/convB` 双槽，控制线程只刷新非活动槽并以原子发布
  `activeConv`；新增 RT 入口/出口原子在途计数，复用退役槽的条件改为
  `convInFlight==0 || convProcCount-convSwapProc>=1`。刷新未获槽时保留
  `equalizerForceRefresh`，后续控制调用继续重试。
- **验收**：`multimodal_eq_frozen_update` 证明无块推进时连续两次刷新均换入；
  `multimodal_eq_refresh_race` 验证刷新/处理并发不崩且输出有限；
  `smoke_eq_response.py` 新增禁止直接 Free 活动卷积器的源码不变性。
- **上游同步冲突风险**：中（改 MultimodalEQ 结构、活动指针发布和 Process
  生命周期；升级时需同时核对双槽复用条件与在途计数配对）。

## P-065 jdspController.c + jdsp_header.h — 块缓冲热替换 RT 排空（2026-11-28，Batch 1 复审）

- **问题**：`jdsp_install_block_storage` 直接替换六个 `tmpBuffer` 指针并
  `free(oldStorage)`；`JamesDSPReallocateBlock` / `JamesDSPSetSampleRate` 与
  PCM、StageSet、峰值扫描并发时，RT 可能继续读写已释放旧块。
- **修法**：新增 RT 块在途计数和交换 pending 原子门。RT 先增计数再检查
  pending，只做原子操作且不锁不等待；pending 拒绝路径不二次减计数。控制侧
  先置 pending、有界排空，再替换指针，超时保留旧存储并返回失败；采样率
  标量与刷新全部发布后才清 pending。`JamesDSPFree` 使用无超时排空，确保
  返回时不存在仍在访问块的 RT 线程。所有 PCM/StageSet/处理链入口与正常/
  早退出口成对计数。
- **验收**：`legacy_mutex_block_swap` / `legacy_mutex_rate_swap` 用真实
  `pfloat32` 与 `processInternal` 阻塞回调，证明控制侧在 RT 块退出前不完成
  替换、旧指针在块内保持不变、pending 拒绝块输出零且不破坏在途计数、计数
  归零；修复前两项均判红。
- **上游同步冲突风险**：中（改 JamesDSPLib 布局与全部 RT 入口/出口；升级时
  必须同步核对新增计数配对、pending 顺序和 Free 排空路径）。

## P-066 dynamic.c + jdsp_header.h — MC 压限声道对共享检测器（2026-11-28，Batch 2 H-05）

- **问题**：`comp.mode=1` 在 MC 路径仍对两个声道分别运行单声道包络，邻声道
  能量不能改变本声道增益；半选对与无完整配对的奇数声道还会被整体跳过。
- **修法**：参数化既有立体声 Gammatone 内核并新增 `CompressorProcessChannelPair`，
  以声道对首槽的立体声状态共享 L/R 检测器；半选对按选中声道走单声道兜底，
  奇数声道同样可独立处理。复用统一 GR 测量，MC 块尾发布真实 `gr.comp`。
- **验收**：`smoke_mc_comp_persch.py` 增加同对邻声道能量联动、半选/奇数掩码、
  真实 GR 断言；修复前四项判红。立体声 comp 回归继续复用原 FFT 路径。
- **上游同步冲突风险**：中（新增公开 legacy 入口并参数化 Gammatone 内核；升级时
  须核对声道对状态槽、isMono 与 GR 计量口径）。

## P-067 jdsp/Effects/vacuumTube.c + jdsp_header.h — 平方谐波支路 DC blocker（2026-11-29，Batch 3 B3b）

- **问题**：`band^2` 平方谐波天然含直流分量，高驱动方波会在输出中积累非零均值；
  该直流随后参与干湿混合与输出补偿。
- **修法**：在平方谐波求和后、与干声及全通支路混合前串接 20Hz 一阶 DC blocker；
  过采样分支按过采样后的速率更新时间常数，非过采样分支按设备率更新。每声道
  状态随 `VTInit` 清零，不改变干声、全通支路或既有延时对齐。
- **验收**：`smoke_tube.py` 与 `dsp_boundary_tube_dc` 新增 100Hz/0dBFS 方波、
  +12dB 驱动下稳态均值 `<0.01` 与谐波输出非零断言；修复前均值 `0.02354` 判红，
  修复后通过；既有三档音色、20k 通带和混响回归不变。
- **上游同步冲突风险**：中（改 `VacuumTube` 布局与两条处理分支；升级时须同步核对
  `harmonicDcLp` 初始化、过采样率时间常数和仅作用于平方谐波项的边界）。

## P-068 reverb.c + jdsp_header.h — 物理时基调谐与 192k/osf2 固定容量（2026-11-29，Batch 3 B3e）

- **问题**：`totfactor = osrate / 34125` 整数截断使 44.1k/48k 的扩散与梳状延迟
  发生约 8.8% 物理时基漂移；早期反射、交叉/低音延迟、全通与 comb 固定数组在
  高采样率/osf=2 下被静默截断；100ms 预延迟在 192k/osf2 超过原 `SF_REVERB_DS`。
- **修法**：调谐统一改为 `lroundf(base * osrate / 34125.0f)`；长延迟使用独立
  `SF_REVERB_DSL=40000` 槽，短延迟保持 3000；APS/AP2/AP3/APMS/comb 按
  192k/osf2 最大请求扩容。所有容量仍为编译期固定数组，RT 零分配。
- **验收**：`dsp_boundary_reverb_state` 检查 44.1k/48k 物理延迟差 `<1%`、预设
  15..18 在 192k/osf2 的早期反射/全通/comb/交叉延迟不截断且尾音有限非空、
  100ms 预延迟相对 0ms 基线精确增加 4800 样本、单槽小于 8MiB；四组混响 SMOKE
  与既有 Vendor/MC 拓扑门禁全部通过。
- **上游同步冲突风险**：高（改 `sf_reverb_state_st` 布局、全部长延迟调用点与容量
  常量；升级时须同步核对 192k/osf2 容量表、浮点调谐和双影子槽内存预算）。

## P-069 dynamic.c + jdsp_header.h — 真实 compressor threshold/ratio 与共享增益律（2026-11-29，动态压缩器重构 Task 1）

- **问题**：旧压限器只对瞬时谱升沿使用 `DREmult`，没有真实全局阈值与压缩比；
  `comp.threshold` / `comp.ratio` 仅存在于宿主侧，无法进入共享检波增益律。
- **修法**：`FFTCompander` 增加 `thresholdDb` / `ratio`，新增共享
  `CompressorDetectorGainDb()`，线性与 dB 路径都根据平滑检波值计算
  `min(max(detectorDb-thresholdDb,0)*(1-1/ratio)*DREmult[idx],headRoomdB)`；
  初始化将 `oldBuf` 设为 -100dB，shadow commit 同步发布两个新标量且不触发
  `FFTCompanderInit`。不增加旧算法开关、迁移分支或 RT 分配/锁/IO。
- **行为影响**：`ratio=1` 时动态增益恒为 0；正频段系数仍可扩展；阈值以下保持
  单位增益；七段 `gainN` 继续独立表达频段系数，不再被阈值宏改写。
- **验收**：`dsp_boundary_compressor` 覆盖 -3.15dB 压缩、阈值以下、ratio=1、
  正频段扩展与 -100dB 启动态；comp SMOKE 覆盖 roundtrip/clamp/非有限输入、
  七段不变与 Stereo/MC 路径；并发 SMOKE  hammer threshold/ratio。
- **上游同步冲突风险**：中（改 `FFTCompander` 布局、检波增益公式、初始化与
  shadow commit 签名；升级时须核对全部处理路径使用同一 helper 及状态复位语义）。

## P-070 dynamic.c + jdsp_header.h — CompressorCommit 频段表构建率显式化（2026-11-30，ENG-1 / C-04 残留）

- **问题**：离散多声道链 `comp_process_mc` 在设备采样率上逐声道直跑
  FFTCompander，但 `CompressorCommit` 的频段表（FFTCompanderInit /
  CompressorApplyParamTail / CompressorApplyCurve）一律以 `jdsp->fs`
  （ASRC 工作率，恒 48000）构建：设备率 96k/192k 时整张频段图按率比
  错位。探针实测（仅 gain6=-0.9 扫频）：48k 作用中心 13600 Hz，96k
  整体上移 2 倍到 27200 Hz、13600 只剩裙边。eq/arbmag 已在 a879ed8c
  改用设备率，comp 为同批 C-04 唯一残留。
- **修法**：`CompressorCommit` 新增 `tableFs` 参数，三处建表调用改用
  它；legacy 内部调用方（CompressorEnable / CompressorSetParam /
  CompressorSetGain）传 `jdsp->fs`（立体声语义不变）；宿主
  `apply_comp`（engine/chain/engine_chain.cpp，非 legacy）按路径传率：
  离散 MC 传设备率 `h->sample_rate`、其余传 `jdsp->fs`，并以新增字段
  `JamesDSPLib::compTableFs` 记录已提交表率，路径率变化时强制全量
  刷新使表自动收敛。路径判读用 pending 拓扑（`pending_mode`）而非
  active：提交在控制线程发生，active 要等 RT 消费 pending 几何后才
  更新，按 active 判读会让「先设几何、再设参数」的宿主序列永远按旧
  模式建表且无重提交触发点（首版修复实测无效后定罪改判）。不增加
  RT 分配/锁/IO，提交仍走影子槽换指针。
- **行为影响**：立体声/矩阵路径建表率不变（恒 jdsp->fs），声音不变；
  离散 MC 在 48k 设备率下与旧行为一致（表率同为 48000），仅 96k/192k
  离散场景的频段落点回到与 48k 一致的位置。
- **验收**：`smoke_mc_comp_rate`（48k/96k/192k 三档、13600 Hz 热正弦、
  仅 gain6=-0.9：48k/96k 峰值 < 0.35 且相对差 < 30%，192k 落点回归
  峰值 < 0.20——其深度与 48k 的约五成相对差属 legacy CWT 网格率
  相关性，另登记 ENG-6 观察）；既有 comp 系列 SMOKE（smoke_comp /
  smoke_mc_comp_persch / smoke_comp_band_order / smoke_comp_race /
  smoke_b1d_comp_startup）回归。
- **上游同步冲突风险**：中（改 `CompressorCommit` 签名与 `JamesDSPLib`
  布局；升级时须核对全部提交调用点都显式传构建率，且宿主侧路径率
  选择与 compTableFs 收敛逻辑同步移植）。

## P-071 jdspController.c + jdsp_header.h — 立体声 vendor 混响 freeverb.width 真加宽（2026-11-30，ENG-2 / H-06① 残留，用户裁定）

- **问题**：`freeverb.width` 语义域 [0.2, 2.0]，MC FDN 路径全域兑现
  （湿声 side×width）；立体声 vendor（Progenitor2）路径的原生 width
  域只有 0..1，宿主 `apply_reverb` 把 >1 饱和为 1.0、仅 erefwidth
  公式部分补偿——同一参数在两条路径下行为不一致。
- **修法**：vendor 仍按 width=1.0 渲染（原生参数与既有音色不动）。
  `JamesDSPLib` 新增 `auraFvWidth`（真实宽度，宿主 apply_reverb 在
  自定义路径写入、预设路径复位 1.0）与 `auraWidthSnap[2]` 快照——
  快照空间由 `jdsp_create_block_storage` 在块存储内追加两分区
  （ASRC 时各 scratch、否则各 blockSizeMax），经
  `jdsp_install_block_storage` 与 tmpBuffer 同步安装/回收，容量记
  `auraWidthSnapCap`。`stage_reverb` 在 enabled 分支：width>1 且
  快照可用时先快照 tmpBuffer[0/1]，`ReverbProcess` 后以差值（混响
  贡献量）做 M/S 分解，侧分量按真实 width 放大、中分量不动再写回；
  fx gain 在加宽之后施加。width<=1 或快照不可用时逐样本不变。
- **行为影响**：仅立体声/矩阵/双耳路径 + 自定义混响 + width>1 时
  尾音变宽（干声与中分量不动）；其余场景与旧行为逐样本一致。RT
  路径只多两次块内 memcpy 与逐样本乘加，无分配/锁/IO。
- **验收**：`smoke_freeverb_width_widen`（双声道矩阵、wet=1/dry=0、
  单声道噪声突发后晚期尾音：width=2 side 能量 >2.2 倍于 width=1、
  mid 能量比 [0.6, 1.6]）；`smoke_freeverb_width_contract` 钉双路径
  口径与 P-071 在位。
- **上游同步冲突风险**：中（改 `JamesDSPLib` 布局、块存储切分与
  stage_reverb；升级时须同步移植快照分区与差值加宽，且核对
  jdsp_create/install_block_storage 的全部调用点）。

## P-072 multimodalEQ.c + jdsp_header.h — IIR 系数影子双缓冲（2026-12-01，R-C06）

- **问题**：`operatingMode>0` 的 IIR 路径无发布纪律——控制线程
  `MultimodalEqualizerAxisInterpolation` 直接改写 `mEQ.c1/c2/d0/d1/
  sec/nSec/overallGain`，RT `MultimodalEqualizerProcess` 逐样本读
  同一组数组：改写中途 nSec（步长）与 sec（段数）已变而系数未齐，
  撕裂的极点组合可瞬时不稳定。原生 hammer（race_iir：双 zigzag
  ±24 dB/段设计以 order 6 对刷 + 有界信号处理线程）在修复前实测
  输出非有限/越界（rc=1）。
- **修法**：与 P-064 FIR 双缓冲同范式。`MultimodalEQ` 新增 B 集
  （`c1S/c2S/d0S/d1S/secS/nSecS/overallGainS`），A 集即原生字段；
  控制线程只写非活动集，写满置 `iirPending`，由 `eq_publish_iir`
  在 P-064 同款守卫（RT 在途且自上次发布未跑满 1 块则延后）下
  原子翻转 `iirActive` 发布，延后者由下一次 AxisInterpolation /
  Enable 重试。RT 在块首一次性载入活动集指针/步长/段数/总增益，
  块内只读；z1/z2 状态两集共享（换代不清状态，与既有更新语义
  一致）。RT 路径零分配、零锁、零 IO（仅多一次原子载入）。
- **行为影响**：稳态系数与旧实现逐样本一致；并发更新下由「可能
  撕裂」变为「块边界整集切换」。模式在 FIR/IIR 间切换的口径不变。
- **验收**：源码契约 `smoke_iir_shadow_contract.py` 钉住影子发布
  结构——修复前源码 11 项 FAIL、修复后全 PASS；原生
  `multimodal_eq_concurrency_test race_iir`（ctest
  `multimodal_eq_iir_race`，Win/Linux 双注册）温和设计 soak
  （±3 dB zigzag + operatingMode 1↔3 交替、界 24、单线程对照
  `iir_st` 峰值 1.237）修复后绿，终局提交可闻；既有 frozen/
  race、dsp_boundary 与 EQ 系列 smoke 回归全绿。注记：极端
  设计（±12 dB zigzag）运行时不可判别撕裂——单线程块边界切换
  峰值已达 153（4 块翻转）/ 4280（1 块翻转），并发翻转下修复
  前后输出均达 ~1e5..1e6 且全有限，量级被共享 z 状态泵激瞬态
  主导，故判别落在源码契约，不设极端运行时界。
- **上游同步冲突风险**：中（改 `MultimodalEQ` 布局与 IIR 设计/
  处理路径；升级时须同步移植影子集与发布守卫）。


## P-073 jdspController.c — POSIX/Android 显式包含 <unistd.h>（2026-12-03，Batch 1 B1-T1）

- **位置**：`engine/legacy/jdsp/jdspController.c` 头文件包含段（`#ifndef _WIN32` 包含 `<unistd.h>`）。
- **动机**：`convBench` / `jdsp_begin_block_swap` / `jdsp_drain_rt_for_free` 在非 Windows 路径调用 `usleep()`，此前未包含 `<unistd.h>`，Android NDK Clang（无 `-Wno-implicit-function-declaration` 时）按 C11/C99 严格报错。
- **行为影响**：仅补充 POSIX 函数原型声明，零运行时行为改变，Windows 编译不受影响。
- **上游同步冲突风险**：极低（单块标准系统头保护）。

## P-074 jdsp/Effects/eel2/nseel-compiler.c — IIRBandSplitter varparm 参数门卫（2026-12-04）

- **位置**：`_eel_iirBandSplitterInit` / `_eel_iirBandSplitterProcess` 入口。
- **症状**：脚本页用「三频段 Linkwitz-Riley 分频」模板新建并启用后整机卡死闪退；
  Windows 事件日志 `auradsp_app.exe` 0xC0000005，出错模块 `auradsp_engine.dll`。
  ctypes 复现：`liveprog.code` 载入该模板 + `liveprog.enable=1` 后首个
  `auradsp_process` 即 access violation（读 `0xFFFFFFFFFFFFFFFF`）。
- **根因**：两个内建都是 `BIF_TAKES_VARPARM`。`Process` 按频段数向
  `parms[2..N+1]` 写回输出，模板只传 `(mem, in)` 两个参数时写的是调用方
  parms 数组之外的野指针；`Init` 在参数不足 3 个时先解引用 `parms[1]`
  （模板把 250 当 srate、3500 当分频点，实际应为 `(mem, srate, f1, f2)`）。
- **改动**：`Init` 参数 <3 或 >9 直接 `return -1` 并拒绝非正/NaN 采样率；
  `Process` 参数 <4、频段数不在 2..8、或参数不足 `bands+2` 时 `return 0`
  （不写任何输出）。
- **行为影响**：合法调用（参考 `tests/eel` 与修正后的模板）逐字节不变；
  非法调用不再崩溃，退化为返回错误值/不写输出。
- **上游同步冲突风险**：低（两个函数入口各一块守卫，函数体未改）。

## 关联的 UI 模板修正（非 engine/legacy 变更）

- `app/auradsp_app/lib/core/liveprog/eel_templates.dart` 的 `splitter` 模板改为
  正确用法：`IIRBandSplitterInit(sp_mem, srate, 250, 3500)`（4 参数 = 三频段）
  与 `IIRBandSplitterProcess(sp_mem, spl0, low, mid, high)`（5 参数）。

## P-075 jdsp/Effects/eel2/nseel-compiler.c — EEL gmem 跨度/索引/参数守卫与编译期 gmem（2026-12-06，五域审查 T11/T12/T13）

- **位置**：`_eel_iirBandSplitterInit` / `_eel_iirBandSplitterClearState` /
  `_eel_iirBandSplitterProcess`、`_eel_initfftconv1d` /
  `_eel_processfftconv1d`、`NSEEL_code_compile_ex` 入口。
- **动机**（五域审查 G1-1、G1-2、G1-3、N-1）：liveprog `.eel` 是用户可导入的
  外部脚本，`__NSEEL_RAMAlloc` 只掩码起点、不校验跨度；`bands` 读自脚本可写
  的 gmem，可伪造；FFTConv1d 族对 IR 指针不校验 `irLen` 跨度、
  `memRegion[idx]` 不校验索引、`num_param` 无下限；七处 `malloc` 不判空；
  `fs` 判定放行 `+Inf`。另 gmem 在「仅以普通变量传偏移」的脚本上首次分配
  落在音频线程（RT 分配）。
- **改动**：
  - 新增文件内助手 `_eel_gmem_offs`（偏移有限且 < 2^24 才转换）、
    `_eel_bandsplitter_bytes`（bands → 结构体大小）、
    `_eel_bandsplitter_fits`（复用 `_eel_span_fits`，1 浮点头 + 结构体整段落池）。
  - IIRBandSplitter：Init/ClearState/Process 入口 `blocks == NULL` 即拒绝；
    Init 写回前校验跨度与 `isfinite(fs)`；ClearState/Process 先按 `bands`
    反查结构大小并校验跨度，再解引用结构体；Init 的七处 `malloc` 全部判空。
  - FFTConv1d：Init 校验 `latency/irLen` 有限且落池、每个 IR 指针按 `irLen`
    校验跨度、三处 `malloc` 判空；Process 校验 `num_param` 下限、`idx` 对
    region 表（`slot`/空槽）的范围、`convType` 合法性、`x` 缓冲按
    `conv->_blockSize` 的跨度。
  - `NSEEL_code_compile_ex` 入口无条件 `(void)EEL_RAM(ctx)`：gmem 在编译期
    分配（P-054 的惰性分配此前只对含 `x[y]` 语法的脚本生效）。
- **行为影响**：合法脚本（`tests/eel` 与修正后的 UI 模板）行为不变；非法
  偏移/索引/长度退化为返回错误码或不写输出，不再越界读写；编译期多一次
  64MB 地址空间预留（P-045 惰性物理提交，成本可忽略）。
- **上游同步冲突风险**：中（五个内建函数体加守卫与判空，函数语义未改；
  上游升级时需同步移植守卫块）。

## P-076 jdsp/Effects/eel2/nseel-compiler.c — EEL gmem 直接偏移/跨度全量钳位（2026-12-10）

- **位置**：`fft_func`、`eel_max/min/mean/median`、`__NSEEL_circshift`、
  `vectorize*`、`getCosineWindows` / `getAsymmetricCosine`、
  `importFLTFromStr`、`fractionalDelayLine*`、`FIR*`、`InitPinkNoise` /
  `GeneratePinkNoise`、`xfrexp` / `xsfmod`（输出段）、WAV 导出/解码族、
  `linspace` / `lerpAt` / `peakFinder`、`dataSectionToRamDisk`。
- **动机**：`__NSEEL_RAMAlloc` 仅掩码起点、不校验跨度；以上内建的
  gmem 偏移/长度/通道数/帧数全部来自用户脚本。`fft` 原检查用 int32
  除法判定跨度，负偏移经截断可绕过；`circshift` 的 `n=0` 会 `k%0`；
  FDL/FIR/moving/Hilbert 等处理入口先读结构体头部字段、后验跨度，
  池尾结构体的头部字段本身就落在池外；解码 `frameCount` 在
  `base >= 池长` 时由 `(池长-base)` 无符号下溢成巨量。
- **改动**：新增文件级助手 `_eel_gmem_offs` / `_eel_gmem_len` /
  `_eel_gmem_field_i32` / `_eel_gmem_fits`（全 64 位域，含
  `+NSEEL_CLOSEFACTOR` 口径与池尾检查）。直接段内建统一「先验跨度、
  后解引用」：非法偏移/长度整次拒绝或按池尾钳位（向量统计钳位，
  其余拒绝）；FFT 系改为 64 位元素跨度检查；circshift 先归一化
  `k=fmod(shift,n)` 且 n≥1；FDL/FIR/解码等入口在读取脚本可写的
  头部字段前先验头部跨度，写指针/读指针越界回零并按环绕回；
  解码限制通道 ≤64、fs>0、重采样比与目标帧数有限且有界。
- **行为影响**：合法脚本与出厂预设行为不变（池尾钳位只改变原本
  越界的调用）；非法调用返回 0/-1 或不写输出，不再越界读写。
- **验收**：`test/smoke/smoke_liveprog_gmem_guards.py` G1–G6、G13–G16
  覆盖池尾/负偏移/超大长度/伪造字段；既有 `smoke_liveprog_gmem.py`
  [A]–[H2] 与 factory preset smoke 全绿。
- **上游同步冲突风险**：中（约二十个内建入口加守卫；函数语义未改，
  升级时需同步移植）。

## P-077 jdsp/Effects/eel2/nseel-compiler.c — gmem 内有状态结构体去指针化/布局重算（2026-12-10）

- **位置**：`IIRHilbert`、`runningMinMax`、`runningMedian`、`arburg`。
- **动机**：这些结构体整体位于 gmem，脚本可改写其中的原生指针、
  函数指针、容量/级数/窗口字段。原实现直接信任 `path/z/items/
  data/pos/heap/process` 等存储值，可造成任意地址解引用或池外读写；
  `runningMinMax` 甚至把 C 函数指针存进 gmem。
- **改动**：
  - Hilbert：删除对 `path/z` 的信任，按 `stages` 从结构体尾部重算；
    `stages` 上限 65536，入口先验结构头部跨度再读 `stages`，按
    `sizeof(IIRHilbert)+stages*6*sizeof(double)` 验整段；init 校验
    transition∈(0,0.5)。
  - movingMinMax：移除 gmem 内函数指针，改为按 `cnt/windowSize`
    分派；满栈丢弃、空栈不递减，处理入口按窗口重算 items/capacity
    并把 top/cnt 钳进窗口。
  - movingMedian：新增 reset；堆比较/交换逐次校验索引与值范围；
    insert 校验 idx/ct/pos 并在状态损坏时重置；入口按 N 重算
    data/pos/heap 并验整段。
  - arburg：系数数上限 4096；Check/Train/Predict 校验系数、状态、
    from/to 与 xn 可用跨度；Train 要求 `to>=coeff` 且
    `from+to < 可用`；Predict 先验头部再读布局。
- **行为影响**：合法调用逐样本结果不变；被伪造的结构体退化为
  返回错误值/不写输出；`runningMinMax` 结构布局因去掉函数指针
  而变化（仅 gmem 内部格式，脚本不感知）。
- **验收**：guard smoke G7–G9 覆盖大级数/大窗口/伪造字段；
  `smoke_liveprog_iir_guard.py` 仍全绿。
- **上游同步冲突风险**：高（四个结构体实现与处理路径重写；
  上游升级需整块移植）。

## P-078 jdsp/Effects/eel2/nseel-compiler.c — STFT indexer 与 WarpedPFB 布局守卫（2026-12-10）

- **位置**：`stft*` 五入口、`_eel_pfb_*` 与 `PolyphaseFilterbank*` 八入口。
- **动机**：STFT 的 `fftLen/ovp/hop/shift/pos` 与 WarpedPFB 的
  `N/m/L` 及全部数组指针都在 gmem 内，脚本可改写。STFT 字段伪造会
  让 buffer/ptr 跨度失真（池外读写）；WarpedPFB 指针伪造会直接
  解引用任意地址。
- **改动**：
  - STFT：新增 `_eel_stft_fields`，要求 n∈[16,32768] 且 2 的幂、
    ovp∈[2,n]、`hop==n/ovp`、`shift==n-2*hop`，pos 越界归一为 0；
    按字段反查 `bufFloats=7n+2hop` 与 `ptrFloats=max(n+2,hop)`，
    五个入口先验 indexer 头部（6 浮点）与 struct/ptr 跨度再处理。
    因 `fft.h` 在本文件较后才包含，n 限用本地字面量
    `EEL_STFT_MIN/MAX_FFT`（与 1<<4 / 1<<15 一致）。
  - WarpedPFB：新增 `_eel_pfb_shape`（64 位总字节，N≤8192/m≤64）、
    `_eel_pfb_ptrs_ok`（每个字段指针必须精确命中布局位置，
    slave 模式只校验处理缓冲指针）、`_eel_pfb_get` /
    `_eel_pfb_get_slave`；Init/ChangeWarping/Get* /Analysis/
    Synthesis 全部先验形状与指针再调用，并在入口归一 N2/L。
    `InitPolyphaseFilterbank` 的第二个 pfb 由
    `assignPtrWarpedPFB` 只赋缓冲指针、标量/静态表取自 master，
    因此 slave 校验只钉它实际持有的字段（修复首版误拒合法
    stereo 预设的回归）。
- **行为影响**：合法 STFT/多相预设（stft-filter、pfb 等）行为不变；
  伪造字段/池尾偏移整次拒绝；slave pfb 不再要求未写入的静态表。
- **验收**：guard smoke G10、G12/G12b/G12c（含 pfb 预设同构
  stereo 全流程）；factory preset smoke 全绿。
- **上游同步冲突风险**：中高（STFT 五入口与 PFB 八入口加守卫，
  含 pfb slave 语义；升级时需同步移植）。

## P-079 jdsp/Effects/eel2/nseel-compiler.c — region 句柄索引/类型守卫（2026-12-10）

- **位置**：`GetStringForIndex`、`DeleteSlot`、HPF `x*` 族、
  `ThreadCreate/Join`、`%{var}F` 格式、base64 源串。
- **动机**：region 表句柄以脚本浮点传递，可伪造为任意值；原实现
  直接 `memRegion[idx]` 取物，越界/非字符串/非 xpr 槽会被当作
  `s_str`/`xpr`/线程对象解引用，造成崩溃或任意读写；写入路径还会
  对野槽 `*wr = ...`。
- **改动**：`GetStringForIndex` 校验 idx∈[0,slot) 与 type==0，
  非法读取返回静态空串、非法写入返回 NULL；`DeleteSlot` 校验
  索引范围并防 `inuse` 下溢；新增 `_eel_region_obj(st,val,type)`
  统一按类型（4=线程、5=xpr）取物，HPF 宏/`xF2f32`/`xF2str`/
  `xqfmod`/`%{var}F` 与线程入口全部改走该助手；`match` 两处
  无条件写回补 `if (wr)`；base64 源串判空；`GetStringForIndex`
  返回值在格式串处判空。
- **行为影响**：合法字符串/HPF/线程调用不变；伪造句柄退化为
  空串/0/不执行，不再解引用野槽；`listSystemVariable` 对非字符串
  值显示 "Is not string"（语义更准确）。
- **验收**：guard smoke G17（`strlen/xAdd/xF2f32/ThreadCreate/
  ThreadJoin` 越界 + 合法 `xFloatF` 算术）；factory preset smoke
  全绿。
- **上游同步冲突风险**：中（中心助手与约十个调用点；升级需同步）。

## P-080 jdsp/Effects/eel2 — VM/region、解码缓冲与 PFB 初始化 OOM 判空（2026-12-10）

- **位置**：`nseel-compiler.c` 的 region 分配链（`getEmptyRegion`/
  `AddData`/`InitRegion_context`/`addStringCallback`/`_eel_initthread`）、
  HPF `x*` 族与 `createHPFloat*` 的 xpr 分配、离线解码重采样
  `tmpBuf`、base64 文件缓冲；`polyphaseFilterbank.c` 的
  `initWarpedPFB`/`changeWarpingFactorWarpedPFB`；
  `stereoEnhancement.c` 与 `jdsp_header.h` 的 `ready` 状态。
- **动机**：P-076–P-079 之后仍有一批 malloc/realloc 未判空：VM 初始化、
  字符串/HPF/线程句柄登记、离线解码重采样缓冲、文件 base64 缓冲，
  以及立体声增强与 EEL 多相滤波器组的初始化工作缓冲。OOM 时分别
  造成空指针解引用、`buffer[length]` 空写、PFB 半初始化后被处理。
- **改动**：
  - region 表：`getEmptyRegion` 扩容两步分别判空，失败返回 -1 且不
    更新 slot（旧表保持自洽）；`AddData` 失败时释放调用方移交对象；
    `InitRegion_context` 改为返回 int，任一步失败回滚已建槽并置空表；
    `NSEEL_init_memRegion`/`NSEEL_VM_alloc` 在槽表建不起来时丢弃 VM
    （返回 NULL，宿主 `liveprogWrapper.c` 已判空）。
  - 句柄对象：`addStringCallback` malloc 判空、realloc 收缩失败保留
    原块；HPF 宏与 `createHPFloatFromFloat32`/`createHPFloatToString`/
    `HPFfrexp`/`HPFsfmod` 的 xpr 分配判空，失败写 -1 无效句柄；
    `_eel_initthread` 对象分配失败释放刚编译代码，槽位登记失败走
    新增 `_eel_thread_destroy`（与 `DeleteSlot` type 4 共用的停线程
    回收序列）。
  - 离线解码：flac/wav × file/memory 四处重采样 `tmpBuf` 判空。
  - base64 文件路径：ftell 失败按空文件；`buffer[length]='\0'` 移入
    分配成功分支；encode/decode 输出判空后才 fwrite。
  - PFB：`initWarpedPFB`/`changeWarpingFactorWarpedPFB` 返回 int，
    `h_opt`/`f_def` 判空；change 失败不写 alpha 与频带表。EEL
    `PolyphaseFilterbankInit/ChangeWarpingFactor` 按返回值拒绝；
    `StereoEnhancementRefresh` 失败置 `sterEnh.ready=0` 并关闭舞台，
    `StereoEnhancementEnable` 要求 ready（`stereoEnhancement` 新增
    `char ready`）。
- **行为影响**：正常路径逐样本不变；OOM 时相关调用返回 -1/0 或关闭
  立体声增强舞台，不再空指针解引用。`stereoEnhancement` 仅新增 1 字节
  内部状态字段，公共 API 不变。
- **验收**：guard smoke G1–G17、`smoke_liveprog_gmem.py` [A]–[H2]、
  `smoke_liveprog_mc.py`、factory preset smoke 全绿。
- **上游同步冲突风险**：中（region 分配链与 PFB 签名；升级需同步移植）。

## P-081 jdsp/Effects/liveprogWrapper.c + dsp/dsp_mc_liveprog.cpp — 空 @init/@slider/@sample 段按 no-op 接受（2026-12-10）

- **位置**：`LiveProgCompileInto` 与 `mc_compile_into`（两套并行编译路径）。
- **动机**：`assets/liveprog/utility/hpfloat.eel` 只有 `@init` 演算/打印，
  `@sample` 段为空；原实现对空段调用 `NSEEL_code_compile("")` 返回
  NULL，整脚本以 `Syntax error at @sample section` 被拒。同理，空
  `@init` 的纯 `@sample` 脚本（含多声道路径）也会被误拒。
- **改动**：两侧各新增「段体是否含有效代码」判定（空格/制表/换行视为空）；
  空 `@init`/`@slider`/`@sample` 段改为编译 `"0;"` no-op，其余段行为不变。
- **行为影响**：只改变原本被拒绝的空段脚本；含代码段逐句不变。
- **验收**：`smoke_liveprog_assets_matrix.py` 47 资产 ×4 采样率全部
  编译通过（hpfloat 在 44.1/48/96/192 kHz 均 status=1，多声道 6ch
  空 `@init` 探针同样通过）；既有 liveprog 系列 smoke 全绿。
- **上游同步冲突风险**：低。

## P-082 jdsp/Effects/liveprogWrapper.c — 立体声 LiveProg 输出非有限/超幅钳位（2026-12-10）

- **位置**：`LiveProgProcess` 每样本写回。
- **动机**：多声道路径（审查 M2）与链尾 limiter 卫士都对 NaN/Inf 归零并
  钳 ±10，立体声 LiveProg 写回此前未做。脚本输出 NaN 或 1e18 会进入
  常开级（去直流/增益平滑等），NaN 状态永久滞留：停用脚本后仍长时间
  失真，实测 12 块（约 0.12 s）内未回到稳态旁路。
- **改动**：写回前在 float 域判 `isfinite` → 0，有限值钳 ±10（与 M2
  及链尾卫士完全同口径）。
- **行为影响**：输出在 ±10 内且有限的脚本逐样本不变；越界/非有限输出
  被钳位，不再污染后续各级状态。
- **验收**：`smoke_liveprog_assets_matrix.py` [Y] 组（除零、1e18、
  `sqrt(-1)`/`log(0)`、fft 误用）停用后回到稳态旁路；assets 矩阵与
  factory presets 全绿。
- **上游同步冲突风险**：低。

## P-083 jdsp/jdsp_header.h — stereoEnhancement 子带缓冲对齐（2026-12-12）

- **位置**：`stereoEnhancement.subband` 声明 + 文件头 `AURA_ALIGNAS` 宏。
- **动机**：`subband` 被强转为 `WarpedPFB*`（含指针字段，对齐要求 8），
  但结构体成员全是 char/float、对齐仅 4，且在 `JamesDSPLib` 中偏移
  4 mod 8（审查 PLT-02 实测）——全部 PFB 指针访问都是未对齐 UB，
  UBSan alignment 必报，布局再漂移可能变真崩溃。
- **改动**：`subband` 加 `AURA_ALIGNAS(8)`（C 用 `_Alignas`、C++ 用
  `alignas` 的可移植宏，本头双语言包含）。结构体对齐随之升到 8，
  `sterEnh` 偏移自动对齐。内部布局变更，不触 ABI。
- **行为影响**：无（仅填充字节位置变化）。
- **验收**：`dsp_boundary_test` 编译期 static_assert 钉
  `alignof(stereoEnhancement) >= alignof(void*)` 与
  `offsetof(JamesDSPLib, sterEnh) % alignof(void*) == 0`（修复前双红）。
- **上游同步冲突风险**：低。

## P-084 jdsp/Effects/aura_eel_ram.c — POSIX gmem 惰性提交真落地（2026-12-12）

- **位置**：非 Windows 分支 alloc/clear/free + 头注释。
- **动机**：P-045 的惰性提交在 POSIX 侧被 clear 的全量 `memset(64MB)`
  击穿（审查 PLT-08）：首次重编译即把 64MB 全部物理提交，每次脚本
  加载再摸一遍，与头注释「只清已提交前缀」不符。
- **改动**：`mmap(MAP_PRIVATE|MAP_ANONYMOUS|MAP_NORESERVE)` 保留地址
  空间；clear 用 `madvise(MADV_DONTNEED)` 整段回收（重读为零，与
  gmem 清零语义等价）；free 用 `munmap`。Windows 分支不变。
- **行为影响**：语义不变；Linux/Android 多实例常驻与脚本加载延迟下降。
- **验收**：`dsp_boundary_test` RSS 钉子（touch 一页+clear 后常驻增长
  <16MB，修复前 +64MB 判红）+ 清零/可写回读断言。
- **上游同步冲突风险**：无（AuraDSP 自有文件）。

## P-085 jdsp/Effects/{liveprogWrapper,vdc,dynamic,reverb}.c + jdsp_header.h — 影子槽指针 acquire/release 发布（2026-12-12）

- **位置**：`jdsp_header.h` 新增 `aura_ptr_load_acquire` /
  `aura_ptr_store_release`；四文件各加类型化 load/store 包装，
  活动指针（`eel` / `ddcActive` / `compActive[]` / `reverbActive`）
  全部读写改经助手；`engine_chain.cpp` 的 eel 读取同口径。
- **动机**：四处注释以「x86-64 对齐指针存即原子」论证裸指针发布
  （审查 PLT-01）。单拷贝原子不是发布语义：弱序架构（Android
  ARM64 为正式目标）允许影子槽字段写与指针写重排，RT 可见新指针
  + 旧字段（已释放 codehandle / sosPointer 配旧 count）。mEQ 已在
  P-064 用 acquire/release 收口，其余四处同范式未同步。
- **改动**：Win32 `_InterlockedCompareExchangePointer` /
  `_InterlockedExchangePointer`，POSIX `__atomic_load_n(ACQUIRE)` /
  `__atomic_store_n(RELEASE)`，与 P-064 逐字同惯例。初始化/拆除
  写入一并走 store 助手，无裸读写残留。纯发布语义修复，无行为变更。
- **验收**：`test/smoke/smoke_shadow_publish_contract.py` 源码契约
  （助手在位、四指针无裸读写、P-085 登记）；引擎全量构建 +
  dsp_boundary liveprog/conv_alloc_fail 等模式回归。
- **上游同步冲突风险**：中（四文件多点机械替换）。

## P-086 jdsp/Effects/eel2/nseel-compiler.c — STFT tf_res 先钳后量化（2026-12-13）

- **位置**：`STFT_DynConstructor` 里 `indexFw[5]` 量化前的一段钳位。
- **动机**：`stftCheckMemoryRequirement` 入口只拦 `|tf_res| > 1e6`，而
  `(int32_t)(tf_res * 32767)` 在 `tf_res >= 65536` 时超出 int32 可表示
  范围，是 C 的未定义行为。实测（Windows 引擎）：x86 得 INT_MIN，下游按
  -65536 处理，分析窗发散，STFT 往返输出塌成 0。ARM64 上按指令语义
  （`fcvtzs` 饱和）会得 INT_MAX，再被下游钳成 9、一切正常——这一半是
  推断，未在 ARM 实机实测。同一段参数两平台行为分叉，Windows 一侧是
  坏的。随包预置（`stftFilter`、`stftDenoise` 等 6 个脚本）只用 1～2，
  日常踩不到。
- **改动**：`tf_res > 9` 先钳到 9 再量化——下游 `getAsymmetricWindow`
  本就把大于 9 的钳成 9，所以 `9 < tf_res < 65536` 这一段量化值逐位
  不变；负值侧没有下游钳位，在 int32 可量化下界 -65535 饱和。原有有
  定义的输入全部不变；只有原先的未定义段取得确定值：`[65536, 1e6]`
  按 9，`[-1e6, -65536]` 按 -65535（与 x86 原先的实际表现同为退化，
  仅去掉未定义性）。负值仍不赋予设计语义。
- **行为影响**：Windows 上 `tf_res >= 65536` 的脚本由「输出塌成 0」变为
  「按 9 处理」；合法预设逐样本不变。
- **验收**：`smoke_liveprog_gmem_guards.py` 新增 [G18a–e]。修前红：
  `tf_res=100000` 与 `1e6` 往返 peak=0（旧 DLL 实测）；修后与 `tf_res=9`
  一致。回归：guard smoke 25/25；`smoke_liveprog_assets_matrix` 223/223
  （含 `stftFilter`、`stftDenoise` 等 STFT 预置的多采样率处理）；
  `smoke_liveprog_gmem`、`smoke_liveprog_mc`、`smoke_liveprog_response`、
  `smoke_liveprog_iir_guard` 全绿。
- **上游同步冲突风险**：低（单点数行，无签名变化）。

## P-087 jdsp/Effects/aura_eel_ram.{c,h} — gmem 区表账目与失败可诊断（2026-12-13）

- **位置**：Windows 分支 alloc 的三条失败出口与成功路径 + 新增
  `aura_eel_ram_stats`；POSIX 分支同口径记账；`AURA_RAM_MAX_REGIONS`
  改为可被测试覆盖。引擎侧 `engine_param_table.h` 的两个 liveprog.code
  setter 读账目报错（AuraDSP 自有代码，不在本表登记）。
- **动机**：审查登记 PLT-09。Windows 的 VEH 方案有一张固定 64 行的区表，
  表满后 `aura_eel_ram_alloc` 静默返回 NULL，调用方只能当「内存不足」，
  看不出是表满。而且 P-075 之后每个编译过的 VM 都占一个区（编译开头
  无条件分配，与脚本是否用到 gmem 无关），同进程 64 个编译过的 VM 即
  满。编译只在两个非活动槽之间轮换，每台引擎立体声、多声道各最多 2
  个区：16 台双脚本引擎，或 64 台只载一次脚本的引擎（P-087 实测）。
- **改动**：在册区数峰值 `peak` 与 alloc 失败次数 `failed` 两个只增不减
  的计数，连同 `limit` / `current` 经 `aura_eel_ram_stats` 只读暴露。
  读取不加锁（RT 线程的缺页由 VEH 在同进程内取同一把锁，持锁读会
  自锁），三个计数各自是单次对齐读；`failed` 的递增用原子（两条早退
  路径在锁外）。
- **行为影响**：分配、提交、清零、释放语义不变，只多了计数。引擎在
  `liveprog.code` / `liveprogmc.code` 编译失败且期间有分配失败时，
  `auradsp_last_error` 在原错误码后面追加确切原因，例如
  `Syntax error at @init section; gmem region unavailable:
  per-process region table full (limit 64, live 64); every compiled
  Liveprog VM holds one region`。原错误码保留：编译开头那次分配是
  无条件的，表满时连语法错误的脚本也会在窗口内失败一次，替换掉原
  错误码会把真正的语法错误盖掉。非 gmem 脚本在表满时照常编译（VM
  没有 gmem 区），既有行为，本补丁不改。
- **验收**：`smoke_gmem_region_table.py`（Windows 与 Linux 实跑）。主机夹具
  直接驱动真实分配器：Windows 以 `-DAURA_RAM_MAX_REGIONS=4` 走满表路径，
  9 项全绿，「去掉峰值更新」「满表路径不计失败」两个变异副本各自变红；
  Linux 走无上限分支，8 项全绿，「去掉峰值更新」变异变红。引擎级耗尽
  测量（Windows 引擎产物，子进程）实测每台引擎立体声、多声道各最多 2
  个区：只载一次 64 台、载两次 32 台、双脚本 16 台即满；非 gmem 脚本
  同样占区，不载代码不占区。回归：liveprog 系列冒烟 13 件、
  `dsp_boundary_test`（含 P-084 的常驻内存钉子）、`patch_id_scan`、
  `smoke_d6_patch_ids`。
- **上游同步冲突风险**：无（AuraDSP 自有文件）。

## P-088 jdsp/Effects/eel2/nseel-compiler.c — gmem 区拿不到时 x[y] 访问让编译失败（2026-12-13）

- **位置**：`nseel_createMemoryAccess` 开头（`x[y]` 与 `x[]` 两条语法规则
  的唯一汇合点；`FN_MEMORY` 只在这里产生）。
- **动机**：做 PLT-09 实测时发现——Windows 区表满后（64 个区在册），第
  65 台引擎加载含 `gmem[0] = 1` 的脚本，引擎不是报编译错误，而是
  `@init` 一执行就对空基址寻址，宿主进程访问违例（cdb：
  `mov dword ptr [r15],eax`，r15 = 0，调用栈
  `auradsp_set_param → LiveProgStringParser → LiveProgCompileInto →
  NSEEL_code_execute`）。原因：`x[y]` 在运行时拿 `handle->ramPtr`
  （= `ctx->ram_state`）做基址，P-054 的注释写明「编译期必须确保 gmem
  区已分配，否则第一次读写就 AV」，但 P-075 在编译开头的无条件分配与
  本函数里的 `EEL_RAM(ctx)` 都不看结果。内建函数那条路
  （`NSEEL_PProc_RAM`）一直有检查，直接下标没有。
- **改动**：`EEL_RAM(ctx)` 返回 NULL 时置 `errVar`（偏移取当前读入位置，
  错误定位落在出错的 `x[y]` 上）、追加错误串 `gmem region unavailable`，
  并返回一个占位常量节点——不往语法树里塞空节点；`errVar` 已置，这棵树
  不会被编译。编译以 NULL 返回，包装层按原有错误码口径报
  `Syntax error at @init/@sample section`，确切原因由 P-087 的引擎侧
  报文追加。
- **行为影响**：只在「区分配失败」这条此前必崩的路径上有变化：由宿主
  进程访问违例变为编译失败、活动快照不变（B1 的既有语义）。区分配成功
  时逐位不变；非 gmem 脚本不受影响。
- **验收**：`smoke_gmem_region_table.py` [E2–E5]。修前红（DLL 只含
  P-087 时实测）：第 65 台引擎加载 gmem 脚本，子进程访问违例退出，cdb
  栈见上。修后：编译失败，`auradsp_last_error` 为
  `Syntax error at @init section; gmem region unavailable: per-process
  region table full (limit 64, live 64); every compiled Liveprog VM holds
  one region`（liveprog 与 liveprogmc 两条 setter 均如此）；表满时语法
  错误的原错误码仍在；非 gmem 脚本照常编译；销毁引擎后区归还。
- **上游同步冲突风险**：低（单点十余行，无签名变化）。

## 已知残余（本轮未改，非 gmem 主面）

- FilterDesign 数值库（`cos_fib_paraunitary.c`、`firls.c`、
  `eqnerror.c`、`generalFdesign.c`）内部仍有未判空 malloc：它们是
  EEL 设计函数的下层实现，OOM 时仍可能空指针解引用。本轮只钉住
  入口工作缓冲（`h_opt`/`f_def`）与 PFB 生命周期，完整加固需逐算法
  改造，留作后续专项。
  - **【2026-12-13 细审，未开工】** 实测范围：四个文件 83 个函数、96 处分配、仅 8 处判空；接口全部是不回状态的 `void`，结果经出参写出。只有 `generalFdesign.c` 被 EEL 内建直接调用（`nseel-compiler.c` 22 处），其余三个是它的下层。判定它不属于「修法明确的小修」：(a) 失败要经 `void` 接口逐层传回内建层，得先定「返回 int」的统一约定并改完全部调用点；(b) 现有守卫冒烟全是「非法输入拒绝」路径，没有分配失败注入手段，逐处加判空也无法用执行验证，得先给数值库建一个测试期分配器接缝。建议单独立项：先做 (b)，再逐算法加固。下条 HPFloat 同属此专项。
- HPFloat 深层转换（`atox`/`xpr_asprint` 内部数组）同属数值库，
  `xpr_asprint` 返回 NULL 已在调用点处理，但其内部中途 OOM 未逐个
  加固。
  - **【2026-12-13 细审，未开工】** 并入上条专项（数值库 OOM 加固），理由同上。
- `arburgTrainModel` 的 `to` 仍只受池长约束，最坏 CPU 量约
  `coeff × to`；属计算预算问题，非内存越界，本轮未加迭代上限。
  - **【2026-12-13 细审，未开工】** 加迭代上限会静默截断训练区间、改变模型结果，上限取多少是语义决策，需 owner 定；未动。
- `stftCheckMemoryRequirement` 的 `tf_res` 上限 1e6 超出
  `(int32_t)(tf_res*32767)` 的安全量化范围，超大值会出现
  实现定义的整数转换（该字段随后被 clamp 到 9，非内存安全问题）。
  - **【2026-12-13 已修复】** P-086：先钳后量化。两点更正本条原判：该转换在 C 里是**未定义行为**而非「实现定义」；Windows 上实测得 INT_MIN、按 -65536 处理，输出塌成 0，并非「随后被 clamp 到 9」。
- `dataSectionToRamDisk` 当前无调用方，已加参数守卫仅作防御。
- 本构建无 JIT/原生后端，守卫只覆盖字节码解释器路径；如未来接入
  JIT，需在代码生成层复用同一跨度契约。

## P-089 jdsp/Effects/convolver1D.c — IR 重建期失败错误码区分（2026-12-17）

**动机**（T3，owner 裁定 A）：`Convolver1DLoadImpulseResponse` 只返回 `-2`，
但 `-2` 同时代表「存储副本预分配失败（旧卷积器未触碰）」和「旧卷积器已
销毁后的重建失败（finalImpulse/分通道/FFT 装载 OOM）」。引擎把 `-2` 当
未触碰而保留 `ir_ready`/元数据，后一种情况实际已无卷积可用却仍显示就绪。

**改动**：
- `Convolver1DDestructor` 之后所有 `goto bufDeleteAndUnlock` 失败路径统一
  返回 **-3**；Destructor 之前的校验/`replacementImpulse` 分配仍返回 **-2**。
- `engine_convolver.cpp` 对 `-3` 走既有 `rc != 1` 诚实清零并返回
  `AURADSP_E_STATE`；`-2` 仍按存储副本 OOM 保留旧 IR（`ir_load_failed_oom`）。
- 测试钩子 `auraConvolverTestFailAfterDestructor`：在 finalImpulse 清空后
  one-shot 失败，供 `dsp_boundary_test` 注入重建期 OOM；生产恒 0。

**验收**：`dsp_boundary_test` 的 post-destructor 用例断言 `E_STATE`、
`convolver.ready/ir.frames/ir.channels` 清零、输出有限；旧 arm 1–3 用例
（未触碰保留）继续全绿。

## P-090 jdsp/Effects/multimodalEQ.c + jdsp_header.h — IIR 系数三集与安全选集（2026-12-17）

**动机**（T9，owner 裁定 B）：P-072 的双集发布在同一音频块内连续两次改曲线时，
第二次写侧按 `1 - active` 选目标，可能命中 RT 正在读的退役集——系数撕裂/瞬态
尖峰。单靠「发布后跑满 1 块」的时间守卫无法覆盖同块内两次写。

**改动**：
- `MultimodalEQ` 扩为三套 IIR 系数集（A 原生 / B `*S` / T `*T`），新增
  `iirPendingSet`（写侧显式待发布集）与 `iirRtSet`（RT 块首记录的实载集）。
- 写侧选集排除活动集；`convInFlight != 0` 时再排除 `iirRtSet`。三集至多排除
  两个，必有安全目标；写满后 `iirPendingSet=target` 并 `iirPending=1`。
- `eq_publish_iir` 发布 `iirPendingSet`（不再由 `1-active` 推断）。
- RT 块首一次性载入活动集并记录 `iirRtSet`，块内只读。
- 测试门 `auraEqTestGate`/`auraEqTestGateEntered`（生产恒 0）供确定性回归：
  持住已载入集的 RT 块，连续两次控制更新，断言在途集字节未变。

**验收**：`multimodal_eq_concurrency_test race_iir_set` 全绿；既有
frozen/race/race_iir/iir_st 全绿；`smoke_iir_shadow_contract` 三集契约全绿。

## P-091 jdsp/jdspController.c + jdsp_header.h — 链顺序三缓冲与原子发布（2026-12-17）

**动机**（T10，owner 裁定 B）：`graph.order` 重建此前逐项写 `JDSPChainItem`
（16B 的 `{fn,lock,stageIdx}`），RT 同时在锁外逐项读；播放中重排会出现
「新 fn + 旧 lock」组合，窄窗口可让主卷积在无 `jdsp_lock` 下与控制侧原位刷新
竞争（重开 L-03 UAF 面）。

**改动**：
- 链只存 `kAuraStages` 下标：`chainOrder[3][16]` + `chainLen[3]`；fn/lock/stageIdx
  改由 RT 从不可变表解析，{fn,lock} 不再可能撕裂。
- 新增 `chainActive`（0..2）与 `chainRtSet`（RT 块首实载集）；控制侧重排排除
  活动集与 RT 在途集后写安全集，release 发布；RT 块首 acquire 读一次活动集。
- 4 个 RT 入口/循环（`JamesDSPProcess`、benchmark 路径、多声道 ASRC 两分支）
  全部改为块首一致读取；`stagePeak` 仍用 stageIdx。
- 测试门 `auraChainTestGate`/`auraChainTestGateEntered`（生产恒 0）供
  `chain_order_race_test` 确定性回归：持住已载入集的 RT 块后连续两次重排，
  断言在途集顺序未变。

**验收**：`chain_order_race_test` 全绿；`smoke_graph_order` 全绿；
`smoke_chain_order_atomic` 源码契约全绿。

## P-092 jdsp/Effects/dynamic.c + jdsp_header.h — 压缩器软拐点（2026-12-17）

**动机**（压缩器 P1a）：阈值附近从硬拐点直接进入斜率变化，听感突兀；
主流压缩器普遍提供 Knee（软拐点）。P1a 保持 knee=0 时旧声音逐值不变，
只增加可选软过渡。

**改动**：
- `FFTCompander` 新增 `kneeDb`；`CompressorCommit` 增加 `kneeDb` 参数，
  `CompressorSetParam/Gain` 调用沿用活动快照的 knee；构造默认 0。
- `CompressorDetectorGainDb`：knee=0 走原 `overDb * (1 - 1/ratio) * DREmult`；
  knee>0 在 `[thr-knee/2, thr+knee/2]` 用
  `(over + knee/2)^2 / (2*knee) * (1 - 1/ratio)`，外侧与硬斜率连续。
- 引擎参数 `comp.knee`（0–18 dB，默认 0），`apply_comp` 提交；
  APO 数值槽追加为 345（v9），旧 0..344 不移位。

**验收**：`dsp_boundary_compressor`（knee=0 旧值、knee=6 边界/阈值/外侧）
全绿；`smoke_comp` 默认/roundtrip/clamp/NaN 全绿；`smoke_apo_param_layout`
v9/346 槽全绿；`apo_engine_test` PASS。

## P-093 jdsp/Effects/dynamic.c + jdsp_header.h — 压缩器干湿比（2026-12-17）

**动机**（压缩器 P1b）：主流压缩器提供 Dry/Wet，用于并行压缩。当前
只有全湿输出，降低压缩量只能靠频带权重或 ratio。

**改动**：
- `FFTCompander` 新增 `mix`（0..1，1=全湿）；`CompressorCommit` 携带并夹紧。
- 在 FFT 掩模层混合：`mask = (1-mix) + mix * wetMask`；`processfftCompdB`
  同理（mix=1 直接返回旧 dB，mix=0 返回 0 dB）。选择频域混合而非未延迟
  干声叠加，避免 STFT 延迟导致梳状/相位错位。
- 引擎参数 `comp.mix`（0–1，默认 1），`apply_comp` 提交；APO 数值槽
  追加为 346（v10），旧 0..345 不移位。

**验收**：`dsp_boundary_compressor`（mix 布局/提交）、`smoke_comp`
（默认/roundtrip/clamp/NaN、mix=0 干声）、`smoke_apo_param_layout` v10/
347 槽、`apo_engine_test` PASS。

## P-094 jdsp/Effects/dynamic.c + jdsp_header.h — 压缩器 Attack/Release 分离（2026-12-17）

**动机**（压缩器 P1c）：单一 `fgt_facT` 同时控制包络上升/下降，用户无法
分别设置起效与释放；主流压缩器 Attack/Release 分离。

**改动**：
- `FFTCompander` 的 `fgt_fac/fgt_facT` 改为
  `attack_fac/release_fac/attackT/releaseT`；9 处检波包络平滑统一走
  `comp_env_step`（上升 attack、下降 release），Attack=Release 时与旧式等价。
- `CompressorCommit` 改携带 attack/release；`CompressorApplyParamTail`
  按工作率/设备率分别计算两个系数；legacy `CompressorSetParam(fgt_facT)`
  仍把单一值复制到两者，保持旧 API 行为。
- 引擎参数 `comp.attack`（0.001–0.5s，默认 0.14）/`comp.release`
  （0.02–0.5s，默认 0.14）；APO 数值槽追加 347/348（v11），旧 0..346 不移位。

**验收**：`dsp_boundary_compressor`（布局/提交/双系数方向）、`smoke_comp`
（默认/roundtrip/clamp/NaN 与既有音频断言）、`smoke_apo_param_layout`
v11/349 槽、`apo_engine_test` PASS。

## P-095 jdsp/Effects/dynamic.c + jdsp_header.h — 压缩器检波侧链高通（2026-12-17）

**动机**（压缩器 P1d）：低频持续声（低音/房间噪声）不应持续触发压缩；
主流压缩器提供 detector-only Sidechain HPF，主音频路径不变。

**改动**：
- `FFTCompander` 新增 `scHpf`（Hz，0=off）；`CompressorCommit` 携带并夹紧。
- `comp_detector_db` 对检波输入做一阶幅频高通
  `|H|=f/sqrt(f²+fc²)`：FFT 路径按 bin 间隔换算，Gammatone 路径用
  `gmtFreq[]` 实际中心频率；只修改检波电平，不改增益/干湿/主音频。
- 引擎参数 `comp.sc_hpf`（0–1000 Hz，默认 0）；UI Expert 内滑块；
  APO 数值槽追加 349（v12），旧 0..348 不移位。

**边界（已登记）**：这是频域检波加权近似，不是时域侧链滤波；强低频
经分析窗泄漏到高频带时仍可能有限触发，未加入低/高频行为断言。

> **superseded 附录（2026-12-28）**：本条的「一阶幅频加权 `|H|=f/sqrt(f²+fc²)`」
> 已被 P-100（低于截止的 bin 硬门）再被 P-118（连续六阶）取代；参数 `comp.sc_hpf`
> 与「只衰减检波、主音频路径不变」的口径不变。正文保留作历史。

**验收**：`dsp_boundary_compressor`（布局/提交）、`smoke_comp` 默认/
roundtrip/clamp/NaN、`smoke_apo_param_layout` v12/350 槽、`apo_engine_test` PASS。

> **superseded 附录（2026-12-22）**：一阶幅频公式已被 P-118 六阶连续
> 曲线推翻，正文保留作历史。

## P-096 jdsp/Effects/dynamic.c — 7 段频带映射（P2 起步，2026-12-17）

**动机**（P2 真多段）：逐段 threshold/ratio/attack/release 需要先把
FFT bin 或 Gammatone 频带稳定映射到 7 段之一。

**改动**：新增 `CompressorBandIndex(cm, idx)`，以 `freq2[1..7]` 升序上
边界划分 band0..6；FFT 路径用 `idx * spectralRate`，Gammatone 路径用
`gmtFreq[idx]`（tfresolution>=3）。先只做只读映射，不改变现有单段声音。

**验收**：`dsp_boundary_compressor` 新增 DC/100/200/300/7500Hz 映射断言。

> **superseded 附录（2026-12-22）**：`idx*spectralRate` 频率换算已被
> P-098/P-099 的 comp_bin_freq 推翻，正文保留作历史。

## P-097 jdsp/Effects/dynamic.c + jdsp_header.h — 7 段独立参数（P2 第二阶段，2026-12-17）

**动机**（P2 真多段）：仅映射还不够，需要每段自己的 threshold/ratio/
attack/release/enable/solo/mute。

**改动**：
- 新增 `CompBandParams`；`FFTCompander` 加 `mbEnabled/bandAnySolo/bands[7]`。
- `CompressorCommit` 携带 7 段参数并计算每段 attack/release 系数；
  `CompressorDetectorGainDb` 在 MB 模式按段 threshold/ratio、`-1` 标准压制，
  mute/disable/非 solo 段返回 1；`comp_env_step_for` 按段选包络系数。
- 引擎参数 `comp.mb_enable` + 7×7 band 参数；APO 编号 350..399、版本 13；
  旧 0..349 不移位。
- 默认 mb=0，旧声音不变；UI/Dart 已接入开关+7 段滑块，完整 APO/会话镜像
  与逐段行为 smoke 仍属 P2 后续。

**验收**：`dsp_boundary_compressor` 逐段 threshold/ratio、mute/disable/solo
断言；`smoke_comp` MB 默认/roundtrip；`smoke_apo_param_layout` v13/400；
`param_contract` 25 项全绿。

**残留风险（已修复）**：真实音频 smoke 发现 CWT 的 `idx` 是
octaveSmooth 的归一化网格位置，不是 `idx*spectralRate`；按线性率换算会
把 60Hz 映射到 1.7kHz、整段错位。已由 P-098 修复，60Hz/1kHz 分带 smoke
通过。

> **superseded 附录（2026-12-28）**：正文「7×7 band 参数」已被 P-103 的每段 knee
> 扩为 7×8（`CompBandParams.kneeDb`、`comp.bandN.knee`）；「完整 APO/会话镜像与逐段
> 行为 smoke 仍属 P2 后续」已由 P-103～P-105 及 P-114「压缩器 P2 收口」落实。此后对提交
> 与增益律的修正见 P-109（拒绝非有限）、P-112（影子槽 FIFO／attack 重建）、P-121（范围
> 钳制）、P-123（路径率双表）。正文保留作历史。

## P-098 jdsp/Effects/dynamic.c — CWT/STFT 段映射频率修复（2026-12-17）

**位置**：`jdsp/Effects/dynamic.c` — `comp_bin_freq`（公式本体，代码标记 `P-098`／`P-099`）
与 `CompressorBandIndex`（消费方，标记 `P-096/P-098/P-099`）。

**根因**：CWT/STFT（tfresolution 0..2）的 `CompressorBandIndex` /
`comp_detector_db` 把 smallGrid `idx` 当成 `idx*spectralRate`；实际
`smallGridSize` 来自 `ShrinkGridSpectralInterpolator`，其 `lv1[]` 是
归一化 FFT bin 位置。60Hz 在 CWT 的 idx≈19，线性换算成 ~1.7kHz，
band0 参数不生效；1kHz/60Hz 都落入错误段。

**修复**：`comp_bin_freq` 优先用 `octaveSmooth` 的
`lv1[idx] * procUpTo * fs / fftLen`（`fs = spectralRate * fftLen / ovpCount`），
Gammatone 用 `gmtFreq`；`noGridDownsampling` 时回退 `idx*spectralRate/32`。
P1d scHpf 与 P2 段映射共用该函数。

**验收**：`dsp_boundary_compressor`（线性回退映射/活动快照）、
`smoke_comp` 真实音频“60Hz 压缩、1kHz 通过”通过。

## P-099 jdsp/Effects/dynamic.c — CWT 96k 段映射修正（2026-12-17）

**位置**：`jdsp/Effects/dynamic.c` — `comp_bin_freq` 的 CWT/STFT 分支
（`lv1 * procUpTo * fs / fftLen`，代码标记 `P-098`／`P-099`）。

**根因**：`lv1[]` 按 `xLim=procUpTo` 归一化，不是按 `fs/2`。48k 下
`procUpTo≈halfLen` 时原公式近似成立，96k 下 `procUpTo` 只有约一半，
`lv1*fs/2` 会把 60Hz/1kHz 映射到一半频率，7 段整体错位。

**修复**：`comp_bin_freq` 改为 `lv1*procUpTo*fs/fftLen`；新增 96k API
音频回归（60Hz 压缩 / 1kHz 通过）。

## P-100 jdsp/Effects/dynamic.c + test/smoke/smoke_comp.py — Sidechain HPF 硬门与音频断言（2026-12-17）

**位置**：`jdsp/Effects/dynamic.c` — 检波侧链高通（`comp_detector_db`）；
`test/smoke/smoke_comp.py`（200 Hz 截止下的真实音频断言）。

> **superseded 附录（2026-12-28）**：本条的「低于 cutoff 的 bin 硬门」实现已被
> P-118（连续六阶 + 预计算衰减表 `scHpfDb[]`）取代，代码里不再有硬门可锚；函数头
> 保留 `P-095/P-100` 标记作历史。门禁反向检查据此豁免（见 `patch_id_scan.py`
> 的 `REVERSE_ALLOWLIST`）。正文保留作历史。

**改动**：检波侧链高通从一阶幅频权重改为“低于 cutoff 的 bin 硬门 +
高于 cutoff 一阶权重”，仍只作用检波；`smoke_comp` 新增 200Hz 截止下
60Hz 通过、1kHz 仍压缩的真实音频断言。

**边界**：分析窗泄漏到高频 bin 的能量仍是已知近似边界；硬门不是
时域滤波，主音频路径不变。

## P-101 engine_param_table.h — ASIO comp.bandpack（2026-12-17）

**根因**：MB 开启且 50 段全部非默认时，逐键 ASIO 载荷会超过固定 cap。

**改动**：新增 set-only `comp.bandpack`，单条
`thr,ratio,attack,release,enable,solo,mute` ×7 传输；引擎解析并钳制，
APO 仍使用 49 个标准槽（生成器 EXEMPT），UI/会话不变。新增
“MB 全非默认无损装下”ASIO 测试。

> **superseded 附录（2026-12-22）**：50 段/49 槽已被 P-103 的 56 值
> （含每段 knee）推翻，正文保留作历史。

## P-102 出厂预设 attack/release 迁移（2026-12-17）

**根因**：factory 生成器只写旧 `timeconstant`，深合并默认基线带入
0.14 覆盖各预设 0.12/0.22/0.30。

**修复**：`_compOverride` 同步写 `attack/release = timeconstant`，重生
13 个 factory；P2 契约增加迁移断言。

## P-103 压缩器经典/分频 UI 与每段 knee/GR（2026-12-18）

**改动**：UI 改为“经典/分频”模式；高级区内组卡统一承载经典全局
Threshold/Ratio/Knee/Attack/Release 与分频 1–7 段（每段 enable/solo/mute
及五项参数），自动增益、路由（含 comp.mode）、颗粒度/时频分辨率归入
高级；普通卡保留总开关、Mix、Sidechain HPF、输出增益。分频单听/静音
为开关左侧点击选项，顶部图形跟随选中段。

**引擎**：`CompBandParams.kneeDb` + `comp.bandN.knee`（0–18 dB，7 个新
参数，APO v21 追加 410..416，ASIO bandpack 扩为 56 值）；每段真实 GR
由 `CompressorMeasureGr` 按频带计算，经预留 stage 槽 22/23/30/31 发布
到 VizHub，经典继续使用全局 GR。出厂预设重生成含每段 knee=0。

## P-104 压缩器 UI 二次整理 + 全效果器真实延迟自测（2026-12-18）

**UI**：模式改为“模式”左字 + 右侧紧凑经典/分频；高级区移除“全局”与
冗余启用开关，分频首行“频段”左对齐 + 1–7 右对齐，每段新增频率滑块
（复用 `comp.freqN`）；移除经典频带权重编辑器及全零权重警告；静态
提示收进模式/参数小问号，移除粒度/时频下的重复说明；路由卡移至
高级最底部；分频组背景改主题中性。

**延迟**：`ComponentLatencyBadge` 在效果器启用后约 400ms 自动调用
真实引擎探针（每个启用周期一次，重启用重新测量）；`componentLatency`
未实测统一返回“未测量”，不再把已启用组件显示为 0.0ms 假零延迟。

## P-105 动态均衡器图示与频段选项卡（2026-12-18）

**UI**：`dyneq_card.dart` 改为深色主题频响图：20Hz–20kHz 对数网格、
±12dB 标注、总静态曲线、动态衰减带、三段贡献曲线与可点选节点；点击
图中节点/频段选中并高亮对应段。图下由三段平铺改为低/中/高选项卡，
只显示当前段参数；切换选项卡或点击图示都会同步选中段。未改引擎参数。

## P-106 三集选集 rtSet 陈旧窗口修复（2026-12-18，RV18-ENG-08）

**根因**：multimodalEQ IIR 三集与 chain 顺序三集的 RT 侧先载入活动集、
再发布 rtSet；两步之间被抢占时，控制侧连发两次更新，第二次可选入
RT 正要读的集并改写（系数/顺序撕裂）。发布守卫只延后发布、不阻止写入。

**修复**：RT 改为载入→发布 rtSet→复核活动集的循环，复核失败改读新集
重发；相关原子 POSIX 侧升 seq_cst（Windows Interlocked 本即全序），
构成 Dekker 保证：复核通过后控制侧选集必排除 active 与 rtSet 两集。

## P-107 检波包络存真实电平（2026-12-18，RV18-ENG-11）

**根因**：dynamic.c 九处把 scHpf 衰减后的 dB 写进包络 oldBuf；切换
scHpf 后低频包络以 attack 速度爬回（欠触发）或以 release 多触发。

**修复**：oldBuf 存真实电平，comp_detector_db 移到 processfftComp/
processfftCompdB 读数入口。恒定衰减下轨迹与旧写法逐值一致。
## P-108 压缩器停用不再由控制线程写 GR 计量（2026-12-21，RV18-ENG-29）

**位置**：`jdsp/Effects/dynamic.c` — `CompressorDisable`。

**上游同步冲突风险**：低。只删两行控制侧对 `comp_gr` / `comp_gr_band` 的写入，
函数其余行为不变；上游合并时若原样保留，仅恢复数据竞争的旧病。

**动机**：`comp_gr` / `comp_gr_band` 是 RT 逐块改写的计量（`CompressorProcessBlockStart`
清零、处理中取 max），控制线程直写是数据竞争；关闭后的归零由引擎遥测在
`compOn ? … : 0` 发布承担，重开时 RT 块首先清零。

**内容**：`CompressorDisable` 只保留 `jdsp->compEnabled = 0`。

## P-109 压缩器提交拒绝非有限参数、频段字段回落宏参数（2026-12-21，L-4）

**位置**：`jdsp/Effects/dynamic.c` — `CompressorCommit` 入口与频段循环。

**上游同步冲突风险**：低。只在入口加有限性闸与逐字段回落，正常分支逐值不变。

**动机**：导出 API 绕过引擎参数层（参数层已拒 NaN）时，NaN 的 `< >` 比较全为假
原样穿透：`scHpf=NaN` 使检波 `<= 0` 判假，包络被 NaN 永久粘住。`bands[]` 完全
未经校验，NaN 时间常数让 `comp_time_fac` 产出 NaN fac。

**内容**：宏参数 / `tableFs` / `freq[]` / `gains[]` 任一非有限 → 返回 -1（与
`AURADSP_E_PARAM` 同值，调用方按失败处理、不新启用压限器）；`bands[b]` 各非有限
字段回落到同批宏参数（已保证有限）。

## P-110 测试门有界自旋并随实例复位（2026-12-21，L-5）

**位置**：`jdsp/jdspController.c`（`auraChainTestGate` 4 处自旋 + `JamesDSPInit`）、
`jdsp/Effects/multimodalEQ.c`（`auraEqTestGate` 1 处自旋 + 构造器）。

**上游同步冲突风险**：低。只替换测试专用自旋循环并加 `#define` 上界；生产恒 0
时与原实现同为单分支。

**动机**：旧实现是无界 RT 自旋且全局不随实例复位：测试异常退出 / 同进程重建引擎
后门残留 1，音频线程永久停摆，且全局变量不随实例复位。

**内容**：自旋改为 `aura_*_test_gate_wait()`：volatile 写自旋，上界
`1 << 25` 次（约数十 ms 量级，非旧文「pause 约数秒」，RV22 B-11 订正）；
超时视为卡死，清门放行（自愈而非停摆），协议（entered 置 1）不变；
`JamesDSPInit` 与 `MultimodalEqualizerConstructor` 入口清零两枚全局门
（L-5 契约；entered=1 无法区分残留与在途，多实例并发构造会放行在途门，
竞态测试须单实例串行——RV22 B-11 明示假设）。


## P-111 链顺序三缓冲注释与孤儿类型注记（2026-12-21，L-6）

**位置**：`jdsp/jdsp_header.h` — chainOrder/chainLen/chainActive 注释块与
`JDSPChainItem` 类型声明。

**上游同步冲突风险**：无（纯注释；上游合并覆盖后请重贴）。

**动机**：旧注释写「链顺序双缓冲」，实际 chainOrder[3]/chainLen[3]/chainActive 0..2
是三缓冲（PATCHES.md:2112 亦写三缓冲）；`JDSPChainItem` 已无使用方（当前实现以
kAuraStages 表 + 下标驱动），保留但需注明以免后来者误用。

**内容**：两处注释更正/注记，无代码变更。

## P-112 压缩器影子槽 FIFO/attack 重建/几何重提交修复（2026-12-21）

**P1-1**：非 Init 影子提交复制 `mOutputBuffer` 指针后按恒等序重绑，丢失 hop
置换；新增按活动快照块号映射的 `CompressorCarryOutputOrder`。

**P1-2**：attack/release 从 `initWillRun` 拆出，只更新时间常数系数；不再
每次拖滑块重建 FFT/OLA、清空 FIFO、插入启动静音。

**P1-3/4**：几何切换后对启用中的 comp 重提交频段表；路径判读统一为
`mode=1 && ch>2 && !binaural_fold`（2ch/mode=1 和 mode=0 的矩阵折叠均回到
立体声工作率，2ch reverb 回到 vendor 路径）。

**测试**：`dsp_boundary_test compressor` 新增 dry-mix 连续音频的 ratio/attack
提交断言；`smoke_mc_comp_rate.py` 增加 96k 8ch mode0→1、2ch/mode=1 用例。

## P-113 延迟实测恢复/Android 系统 FX 门控/数值弹窗单位（2026-12-21）

**注**：本项无 legacy 代码改动（改动在 app 与 `engine/chain/engine_probe.cpp`），故无 `[PATCHED-AuraDSP P-113]` 代码标记；登记于此仅为编号连续（RV22-ENG-09 核实）。

**P1-5**：`componentLatency` 实测优先于引擎表，探测中优先于表；刷新/全量刷新
真的跑脉冲探针；comp 探针注入当前 tfresolution，并把阈值/比率/权重调到探针
可观测的压缩区间（tf=3 也不再把能量不变误报为 -3）；采样率/延迟参数变化清除
实测并由徽标自动重测；estimated 显示 `≈`；PDC 文案与实际刷新一致。

**P1-6**：Android 系统全局模式下，压缩卡 Mix/HPF/输出/AutoGain/路由/颗粒度/
时频分辨率禁用并显示系统侧映射原因。

**P1-7**：数值输入弹窗新增显示单位换算（attack/release ms、分频 kHz）。

## P-114 压缩器 P2 收口（2026-12-22）

- 经典 7 段曲线轴去掉 0.25，与真实 FFT bin 对齐；smoke 作用中心改钉 3400Hz。
- `comp.mode`/`comp.channels` 切换置 forceRefresh 并重提交；MC autogain 按选中声道
  块 RMS 复刻立体声状态机。
- `FFTCompanderInit` 返回 int，malloc 逐项失败检查；`CompressorCommit` 失败返回 -4。
- 恢复默认频带同时恢复频率；GR 饱和显示 `-≥18.0`；solo 仅对 enabled 段生效；
  granularity 重复分支修复。

## P-116 压缩器 GR 单位与切段残留修复（2026-12-21，原误登记为 P-106，与三集选集 rtSet 修复重号，2026-12-22 RV22-ENG-09 改号）

**根因**：`CompressorMeasureGr` 的 tfresolution=3 分支把
`interpolatedGain`（dB）当线性幅度，乘 `overallGain` 后按 `0<g<1`
过滤；压缩的负 dB 被过滤成 0，扩展的小正 dB 反而被算成压缩。

**修复**：tfresolution=3 直接取 `-interpolatedGain` 作为 GR；
不把滤波器组输出 `overallGain` 计入压缩 GR。tfresolution<3 同样
改为按幅度换 dB 后取每段最大值。UI `_CompressorTransferScope` 在
切段、经典/分频切换、压缩器关闭/重启时重置 `_smoothGr`，避免上一段
衰减尾巴串到新段。

**测试**：`dsp_boundary_test compressor` 增加 tf3 压缩、tf3 扩展、
低于阈值稳态三条断言；`comp_card_test` 增加切段后 GR 归零回归。

## P-115 压缩器剩余项收口（2026-12-22）

- 补 `FFTCompanderSetavgBW` 声明，恢复引擎测试构建。
- `compProcCount` 改用 `aura_u64_load/store/increment` 原子 helper。
- `FFTCompanderInit` 临时分配改为 arena，失败时统一释放；成功路径保留原 free。
- 离散 MC 的 comp 掩码与声道不相交时，总延迟/组件延迟都不计 comp。

## P-117 CompressorCarryOutputOrder 竞态残留修复（2026-12-22，RV22-ENG-10）

**位置**：`jdsp/Effects/dynamic.c` — `CompressorCopyActive`、
`CompressorCarryOutputOrder`、`CompressorProcessBlockStart`。

**根因**：`CompressorCopyActive` 先复核 pc/inFlight、后在验证窗外读 RT
旋转的 `mOutputBuffer` 指针数组，复核与读取间 RT 开新块旋转即撕裂置换
（重复/丢失 hop），是 P-112 要修问题的残留窗口。且旧序
（compProcCount 先于 inFlight 递增）下 seqlock 本身不 sound：控制侧可读到
inFlight==0 且 pc 已是新值，整块在拷贝期间跑完后 pc 不变、inFlight 回 0，
撕裂拷贝被误验收。

**修复**：carry 读取（及 identity 重绑）移入 seqlock 验证窗内、复核之前，
窗内 RT 开过块或仍在途整份作废走既有有界重试（spin→sleep→deadline 返回
-4），控制侧不取锁、不阻塞 RT；`CompressorProcessBlockStart` 对调两个既有
原子顺序（inFlight 先于 compProcCount 递增），RT 零新增成本。

**测试**：竞态不可单测钉住；`dsp_boundary_test compressor` 既有断言全过。

## P-118 scHpf 检波连续六阶 + 预计算衰减表（2026-12-22，L-1/L-3；RV22-ENG-09 补登记）

**位置**：`jdsp/Effects/dynamic.c` — `comp_detector_db`、`comp_rebuild_sc_hpf_table`；
`jdsp/jdsp_header.h` — `FFTCompander.scHpfDb[HALFWNDLEN_DRS]`（bands 后追加，append-only）。

**上游同步冲突风险**：低。`scHpf` 本身为 AuraDSP 新增字段（P-095），上游无对应代码。

**动机**：L-1 旧硬门在 fc 下 w=0、经 `mag2db` 隐式 -100 dB、fc 上紧邻约 -3 dB，
跨 fc 约 97 dB 阶跃；L-3 `scHpf>0` 时每 band/每样本重算 `sqrtf+log10f`。

**内容**：连续六阶权重 `q=f²/(f²+fc²); w=q³`（fc 处 -18 dB，无硬门阶跃）；
逐 bin 衰减 dB 在 `CompressorCommit` 时预计算进 `scHpfDb`，RT 只查表。
验证见 `docs/30-审查/L类A组独立验证-2026-12-21.md` 实施记录（smoke_comp PASS）。

## P-119 comp_bin_freq noGrid 回退口径验证保留（2026-12-22，L-2；RV22-ENG-09 补登记）

**位置**：`jdsp/Effects/dynamic.c` — `comp_bin_freq` 回退分支（仅注释标记，无逻辑改动）。

**内容**：L-2 经验证保留：`noGridDownsampling`（`FFTCompanderSetavgBW` 的
`fcLen==0` 触发，生产可达）时回退 `idx*spectralRate/32` 与 `DREmultUniform`
线性网格同式，不改公式；`dsp_boundary_test` 新增 187.5 Hz 缩放与真实
`fcLen==0` 触发用例。本号仅登记「验证保留」结论与注释标记。

## P-120 自动增益 RMS 非有限防护（2026-12-22，RV22 A-08）

**位置**：`jdsp/jdspController.c` stage_rms / stage_apply_fx_gain。
非有限样本跳过平方累加；fxAGIn/Out/Comp 非有限时清零/复位 1 自愈，
不再永久毒化。MC 路径同口径在 engine_chain.cpp（非 legacy）。

## P-121 CompressorCommit 范围钳制（2026-12-22，RV22 B-14）

**位置**：`jdsp/Effects/dynamic.c` CompressorCommit。
P-109 只查有限性；ratio<1 直达增益律 k=1-1/ratio 除零/反向放大。
宏参数与逐段 threshold 钳 [-60,0]、ratio 钳 [1,20]，与参数层对齐。

## P-122 bin→段号查表（2026-12-22，RV18-ENG-23）

**位置**：`jdsp/jdsp_header.h` FFTCompander 追加 bandIndex 表；
`jdsp/Effects/dynamic.c` comp_rebuild_sc_hpf_table 同批预计算、
CompressorBandIndex 查表优先。Commit 在 freq2 定稿后重建；
未建表/越界回落现算，行为逐值不变，RT 免逐样本扫 7 边界。

## P-123 comp 路径率双表预置（2026-12-22，ENG-02）

**位置**：`jdsp/jdsp_header.h`（AURA_COMP_DUAL_TABLE/AURA_COMP_RATE_SETS、
compActive[2][8]、compTableFs[2]、槽 9→17）；`jdsp/Effects/dynamic.c`
（comp_active_load/store 加 rateIdx、PickSlot 扫描两集活动指针、
CompressorCommit 加 rateIdx、CompressorAliasDeviceSet 同率别名、
legacy Enable/SetParam/SetGain 双提交、RT 立体声读工作集/MC 读设备集）；
宿主侧 `engine/chain/engine_chain.cpp` apply_comp 双提交。
粘滞翻转当块 RT 按路由选集，频段表率恒对，错率窗口归零，不再依赖
控制入口 drain（纯 process 宿主永不收敛的旧窗口关闭）。同率短路单
提交+设备集别名工作集（PickSlot 双集扫描保护别名槽退休守卫）。
内存 +8 槽 ≈ +9.5-12MB/引擎（owner 知情接受）；宏置 0 回滚单表。

## P-124 空间音效 RT 预算尖峰收敛（2026-12-24，RV18-ENG-17）

**位置**：`dsp/spatial/spatial_hrtf_import.cpp`（linear_tap 步长预计算）、
`dsp/spatial/spatial_late.cpp`（reset 只清有效延迟长度）、
`dsp/dsp_spatial.cpp`（rollTilt/airA/airG/全通长度/HRIR taps 块首外提；
HRIR 卷积拆不回绕+回绕两段去逐 tap while）。非 legacy 条目，按门禁
G2 仍在本册登记编号。行为基本不变、仅去 RT 热路径重复除法/超越
函数与回绕分支；订正（RV27-B-09）：linear_tap 步长预计算
（n*step 代替 n*(src-1)/(dst-1)）使重采样 tap 末位可与旧式差
1 ulp 量级，「逐值不变」不成立（听感无关）。其余求和顺序与
系数同式。RV27-B-09 起 HRIR 重采样整体移到控制线程 load，
RT commit 只做整行拷贝。

## P-125 采样率相关兜底（2026-12-24，RV18-F-08）

**位置**：`dsp/dsp_shelf.cpp` shelf_recalc（采样率未就绪回落 48k、w0 钳
0.99π，与 filter_recalc 同兜底）；`dsp/dsp_filter.cpp` filter_recalc
（截止频率按采样率钳到 ≤0.49·fs，低采样率不再静默搬移）。非 legacy
条目，按门禁 G2 在本册登记编号。48k/96k 下行为不变。

## P-126 压缩器 granularity 映射统一（2026-12-25，RV22-ENG B-12）

**位置**：`jdsp/Effects/dynamic.c` — `CompressorApplyParamTail`、
`CompressorApplyCurve`。

**根因**：基线 `tfresolution>=3` 的 rate 缩放分支只写了 `granularity`
0/1/3/4，2 档没有分支（落到 1.0）；`tfresolution<3` 的 avgBW 表与 rate
缩放表各自手写，档位覆盖不一致。

**修复**：两处映射合并为单表 `kCompGranularityMap[5]`（avgBW / rateScale）：
0→1.65/0.90、1→1.45/0.95、2→1.20/0.99、3→1.15/1.00、4→1.08/1.00；
索引经 `CompressorGranularityIndex` 钳到 0..4。avgBW 0..4 数值不变。

**行为变更**：合法 0..4 档中仅 `tfresolution>=3` 且 `granularity==2` 的
rateScale 由 1.00 改为 0.99（alpha 约 -1%）；3/4 档保持 1.00。owner
2026-12-25 裁定 A：接受该变更并修正注释/文档（不回退 2 档 1.0）。

**测试**：`dsp_boundary_test compressor` 新增 `test_compressor_granularity_map`
（tfresolution=3 下 0..4 档 alpha 相对 3 档为 0.90/0.95/0.99/1.00/1.00）。

## P-127 LiveProg 编译/安装分离与环境快照（2026-12-25，APP1-20 修法二）

**位置**：`jdsp/Effects/liveprogWrapper.c` — `LiveProgCompileInto`、
`LiveProgCompilePrepared`、`LiveProgCompilePrepare`、`LiveProgInstall`、
`LiveProgSetChannels`、`LiveProgStringParser`；`dsp/dsp_mc_liveprog.cpp` —
`mc_compile_into`、`mc_liveprog_prepare`、`mc_liveprog_install`、
`mc_liveprog_load`（非 legacy 条目，按门禁 G2 在本册登记编号）。

**动机**：APP1-20 修法二把 EEL 编译移到音频 isolate 外的 worker，但
`auradsp_set_param` 原先全程持有 `ctrl_mutex`，编译期间其它控制调用仍会
阻塞。需要把编译移出 `ctrl_mutex`，只保留快照与安装两段短临界区。

**内容**：
- 立体声：`LiveProgCompileInto` 改为接收调用方在 `ctrl_mutex` 内快照的
  `fs` / `devFs` / `numCh` 与 64 个滑块初值，不再在锁外读 `jdsp` 可变字段
  或活动 VM 寄存器；新增 `LiveProgCompilePrepare`（解析 + 选影子槽 + 编译，
  不换指针）与 `LiveProgInstall`（写目标槽环境后原子换指针并设置
  `retiredAt` / `eelSwapProc`）。`LiveProgStringParser` 保留为
  「解析 + 快照 + 编译 + 立即安装」兼容包装（探针 / legacy 调用方）。
- `LiveProgSetChannels` 只更新 `jdsp->numChannels` 与活动槽环境，不再遍历
  写影子槽；影子槽环境由编译快照与安装前刷新写入，避免与
  `reset_channel_state` 并发写同一影子槽。
- 多声道：`mc_compile_into` 改为接收快照的采样率/声道数与滑块初值；
  新增 `mc_liveprog_prepare` / `mc_liveprog_install`，`mc_liveprog_load`
  保留为「快照 + prepare + install」兼容包装。
- L14（owner 2026-12-25 裁定 A）：立体声引擎 API 路径 `set_liveprog_code`
  的滑块初值取宿主镜像 `h->p.lp_param`（最近一次 `liveprog.paramN` 写入值，
  默认 0），不读取活动 VM 寄存器；脚本在 `@init`/`@slider` 内自改的 slider
  值不跨重编译保留，重编译后由宿主镜像值覆盖。`LiveProgStringParser`
  兼容包装仍快照活动 VM 滑块。
- 引擎侧 `auradsp_set_param` 对 `liveprog.code` / `liveprogmc.code` 走
  `lp_compile_mutex -> ctrl_mutex` 锁序，编译在 `ctrl_mutex` 外进行；
  `liveprog.unload` / `liveprogmc.unload` 同锁序串行化；`auradsp_destroy`
  先等在途编译再释放资源。

**测试**：`dsp_boundary_test liveprog` 新增编译线程 + setter 线程 + RT 线程
并发断言（setter p99 ≤ 5ms、RT 块有界、输出有限）；`smoke_liveprog_race.py`
新增 Phase 2b setter p99 断言；liveprog 系列 smoke 全绿。

## P-128 stereoEnhancement.c — 真展宽：保留中置、只放大侧向分量（2026-12-27）

- **位置**：`jdsp/Effects/stereoEnhancement.c` `StereoEnhancementSetParam`、`StereoEnhancementProcess`。
- **动机**：旧算法把 `mix` 当作 center/side 交叉淡化：`out = side*mix + centre*(1-mix)`，在 `mix=0.5` 输出恰为原信号一半（-6 dB），`mix=1` 把纯中置信号完全消掉；用户反馈“立体声扩展打开后声音随扩展强度变小、开大损伤音质”。P-015 的 +1.4 dB 补偿无法抵消该电平跌落。
- **内容**：`mix` 改为侧向增益：`out = centre + (band - centre) * (1 + mix)`；`mix=0` 为原信号，`mix=1` 侧向分量 2×，中置不变；`gain` 固定 1.0，不再做 center/side 交叉淡化。分带路径同样按 `bandMix[j]` 放大侧向分量。
- **行为影响**：单声道/中置内容不再随扩展度衰减；高扩展度不再剥离中置人声；侧向分量增强，整体响度不降。`smoke_stereo.py` 增加单声道电平保持与中置保持断言。
- **上游同步冲突风险**：低（单文件两处函数内修改）。
