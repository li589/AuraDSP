/*
 * auradsp_engine.h — AuraDSP Engines 统一控制协议（engine_api C ABI）v1.0
 *
 * 定位：UI 层与驱动层之间的唯一边界。Android Root（经 AIDL VendorParamId
 * 透传同语义）、Android Rootless（进程内 FFI）、Desktop（DLL）三种引擎形态
 * 全部实现本 ABI 语义；UI 不感知引擎所在进程与形态。
 *
 * 线程契约：
 *   - auradsp_process()      仅 RT 音频线程调用。内部无 malloc/锁/IO/日志。
 *   - auradsp_set/get_param  控制线程调用；与 process 的同步由实现内部
 *                            （原子量/指针交换）保证，调用方无需持锁。
 *   - auradsp_viz_read()     UI 侧线程调用；SPSC 单向，引擎侧只写。
 *                            [RV22 A-11] 例外：可能同步执行一次性粘滞
 *                            重配（apply_reverb/apply_comp，毫秒~百毫秒
 *                            级），不得在 RT/硬实时线程调用；宿主须
 *                            周期调用以收敛粘滞重配。
 *
 * 参数模型：字符串 ID + POD 值。参数语义表（v1）：
 *   bass.enable      i32  0/1
 *   bass.gain        f32  dB [0,15]
 *   reverb.preset    i32  -1=off, 0..N 预设索引（SF_REVERB_PRESET_*）
 *   stereo.mix       f32  [0,1]
 *   eq.enable        i32  0/1
 *   post.gain        f32  dB [-15,15]
 *   limiter.enable   i32  0/1
 *   mode.latency     已移除（ADR-006 撤销三档延迟硬约束）。下发/回读均返回
 *                     AURADSP_E_PARAM，不静默忽略。延迟改由
 *                     auradsp_get_latency_ms() 纯测量上报 + 组件级脉冲实测徽标呈现。
 *   channels.mode    i32  0=矩阵下混（多声道先混成立体声再处理）1=离散多声道
 *                     （各声道独立处理，见 ADR-003 Phase B）。
 *                     **只接受 0/1**，其它值（含历史注释里的 2）返回
 *                     AURADSP_E_PARAM。旧版本此处注释写的是「0=stereo
 *                     1=5.1 2=7.1」，与实现完全不符（2 从未被接受，1 是
 *                     discrete 而非 5.1）——照旧注释写代码的下游会把 5.1
 *                     配成离散模式、7.1 配成非法值。
 *   liveprog.enable  i32  0/1 —— EEL2 实时可编程 DSP（v1.1 增量）
 *   liveprog.code    str  UTF-8 脚本全文（@init/@sample 两段），bytes=字节数（1..1MiB）
 *   liveprog.unload  i32  停用并清编译态
 *   liveprog.status  i32  get：0=无代码 1=编译成功 <0=语法错误码
 *   liveprog.paramN  f32  slider1..8（vendor 补丁 P-001，见 PATCHES.md）
 *   字符串回读（2026-10-17）：liveprog.code / eq.curve / arbmag.string 三 id 均支持
 *     get 回读（存下发原串副本，杜绝重序列化漂移；bytes 须 >= len+1，容量不足
 *     返回 E_PARAM，无副本回 NUL 空串）。不新增导出符号、不升 ABI 版本。
 *   convolver.enable i32  0/1 —— 卷积混响，可自由使能（ADR-006 起不再受延迟档限定）
 *   convolver.ir.path str UTF-8 文件路径（WAV/FLAC，门卫见 load_ir_file）
 *   convolver.clear  i32  清除 IR 并停用
 *   convolver.ready/ir.frames/ir.channels/ir.srcRate/ir.peak/ir.spectrum get 回读
 *
 * 引擎配置项（由 AppConfig 下发；改动即时生效，但见各条约束）：
 *   channels.count   i32  驱动层交织缓冲声道数：2=立体声 4=Quad 6=5.1 8=7.1。
 *                          >2 时 auradsp_process 的 in/out 按 frames*channels
 *                          交织解释；走哪条链由 channels.mode 决定（0=矩阵
 *                          下混，1=离散多声道独立处理）。
 *                          只接受 2/4/6/8，其它值拒绝。（旧注释写「只接受
 *                          2/6/8」，漏了实现里本就支持的 4。）
 *   gate.maxIrSeconds f32  FileGate 时长上限（秒，0.1~600）。此前写死 16M 帧。
 *   gate.maxFileMb    f32  FileGate 体积上限（MiB，1~4096）。此前写死 256MiB。
 *   viz.fftSize       i32  频谱 FFT 点数（2 的幂，1024~8192，默认 4096）。
 *                          **仅允许在产出过第一帧频谱之前修改**（窗体重建需与
 *                          RT 线程互斥）；属于启动期配置，不是实时滑块。
 */
#ifndef AURADSP_ENGINE_H
#define AURADSP_ENGINE_H

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct auradsp_handle_s* auradsp_handle;

/* 宿主可见几何投影（16B ABI）：generation 唯一标识完整几何，channels/mode
 * 是宿主准备交织缓冲所需的宽度/路由。引擎内部完整几何还包含 layout/output
 * （channels.layout / spatial.output），任一字段变化都会推进 generation；
 * 因此宿主用 generation 即可感知完整变化，不需要在公共结构体里重复字段。
 * active 快照只在 auradsp_process 块边界切换，宿主不得拼接不同代的字段。 */
typedef struct auradsp_geometry {
    uint64_t generation;
    int32_t channels;
    int32_t mode;
} auradsp_geometry;
typedef char auradsp_geometry_size_must_be_16[
    (sizeof(auradsp_geometry) == 16) ? 1 : -1];

typedef enum auradsp_status {
    AURADSP_OK = 0,
    AURADSP_E_PARAM = -1,          /* 参数 ID 未知或值越界 */
    AURADSP_E_UNSUPPORTED = -2,    /* 当前形态不支持该能力 */
    AURADSP_E_LATENCY_GUARD = -3,  /* 已废弃（ADR-006）：延迟不再有任何准入判定。
                                    *   保留枚举值仅为不破坏既有 ABI 编号，新代码不应返回它。 */
    AURADSP_E_STATE = -4,          /* 状态机拒绝（如未 open） */
    AURADSP_E_IO = -5,
} auradsp_status;

typedef enum auradsp_state {
    AURADSP_STATE_BYPASS = 0,      /* 旁路（直通） */
    AURADSP_STATE_PROCESSING = 1,  /* 处理中 */
    AURADSP_STATE_ERROR = 2,       /* 失效（原因经 auradsp_last_error） */
} auradsp_state;

/* 可视化帧：引擎 RT 线程每处理块写入 SPSC ring，UI 拉取。
 * spectrum 为 32 段对数频带归一化幅度 [0,1]，levels 为 dBFS。 */
#define AURADSP_VIZ_BANDS 32
#define AURADSP_STAGE_MAX 32   /* ABI 容量：per-stage 电平数组的物理长度（预留 32 槽） */
/* 实际在用的 vendor 处理链节点数（graph.order 的合法集合大小）。
 * AURADSP_STAGE_MAX 是 ABI 容量，本值是真实 stage 数——两者不要混用。
 * 改动 vendor 链长度会改变 VizFrame 的 stage 槽位分配（0..11 vendor、
 * 12/13 gate、14..20 自研、24..29 GR）：除本宏与 kAuraStages 外，须同步
 * engine/chain/engine_viz.cpp 的槽位映射与 Dart 侧 kVizStageTelemetry/注释。
 * Dart 的 kEngineStageCount 是 ABI 容量 32，不得改为 vendor 链长。 */
#define AURADSP_VENDOR_STAGES 12
#if AURADSP_VENDOR_STAGES > AURADSP_STAGE_MAX
#error "AURADSP_VENDOR_STAGES exceeds AURADSP_STAGE_MAX (ABI capacity)"
#endif
/* [Phase B 多声道电平] per-channel 电平数组的物理长度。8 与全引擎声道 clamp
 * 一致（vst3/clap/plugin_host_manager/delay_line/plugin_chain_component 均
 * channels > 8 → 8）。stage_ch_levels/channel_levels 按本长度定长，未用声道
 * 恒 -120.0f。 */
#define AURADSP_CH_MAX 8
typedef struct auradsp_viz_frame {
    uint64_t seq;
    double   timestamp_ms;
    float    spectrum[AURADSP_VIZ_BANDS];
    /* [EQ tap] vendor 链入口（即均衡器输入）的同规格 32 段频谱。
     *
     * spectrum 取的是**整条链的最终输出**（EQ 之后的 vendor 混响/MC FDN/
     * 卷积/插件全都算在内），所以拿它当均衡器面板的背景柱是错的：面板上看到的
     * 频谱并不是均衡器输出的东西，调整 EQ 时背景柱几乎不动。
     *
     * EQ 位于 libjamesdsp 的单体链内部（processFloatMultiplexd 一次跑完
     * 全链），拿不到它的输出——但按 LTI 性质有 |Y(f)| = |X(f)|·|H_eq(f)|，
     * 而 |H_eq| 可由 auradsp_probe_eq_response 精确测得。因此这里下发
     * **EQ 输入**谱，输出谱由 UI 用实测响应合成。
     * 语义与 spectrum 完全相同（同一 kBandEdges、同一 [0,1] 归一化）。 */
    float    eq_in_spectrum[AURADSP_VIZ_BANDS];
    float    level_l_dbfs;
    float    level_r_dbfs;
    /* [M3.5-c / 全量电平补齐] 处理链各阶段实时双声道峰值 (dBFS)：
     * 0..11: vendor 12 级链 (tube..output)
     * 12: 输入级 IN 电平 (input_lvl_in)
     * 13: 输入级 OUT / 噪声门级输出电平 (input_lvl_out / gate stage output)
     * 14: dyneq 动态均衡输出电平
     * 13: 输入级 OUT / 噪声门级输出 / 12: 输入级 IN（见上）
     * 15: filter 独立滤波输出电平
     * 16: bassmono 低频单声道输出电平
     * 17: haas 哈斯环绕输出电平
     * 18: exciter 高频激励输出电平
     * 19: loudness 响度补偿输出电平
     * 20: spatial 空间音效输出电平
     * 21: deesser 齿音消除输出电平（2026-12-18 独立）
     * 22..23、30..31: 分频压缩逐段 GR 对（P-103：22=L0/R1，23=L2/R3，
     *                 30=L4/R5，31=L6）
     * 24..29: 单值 GR 计量（24 limiter / 25 comp / 26 gate /
     *          27..29 dyneq low/mid/high）；两列同值
     * 本表 0..31 已全部占用，无预留槽 */
    float    stage_levels_l[AURADSP_STAGE_MAX];
    float    stage_levels_r[AURADSP_STAGE_MAX];
    /* [Phase B 多声道电平 / ADR-003] 追加式扩展（2026-10-24，ABI 1→2）。
     * 前 536 B 布局零变化：按旧 sizeof 读取的老消费者逐位兼容；新消费者
     * （Dart Struct 定长读）必须与引擎同 ABI 版本，加载时经 auradsp_abi() 强校验。
     *
     * channel_count：本帧来源块的声道数（2/6/8）；0 = 无有效帧（UI 回退 L/R）。
     *
     * channel_levels：auradsp_process 最终输出 per-channel 峰值 dBFS。
     *   未用声道 -120.0f。
     *   **限定**：[0]/[1] 与 level_l/r_dbfs 恒等**仅在立体声路径成立**
     *   （viz_write 同一趟扫描同源）。离散多声道（channels.mode=1）下
     *   level_l/r 仍按立体声 stride 取 out[i*2]（既存近似，见设计文档遗留项），
     *   此时请以 channel_levels 为准、不要假设两者相等。
     *   矩阵模式（mode=0）的 per-channel 值取自 mx_upmix 之后的 out 实测
     *   （spectrum 仍取 mx_stereo 下混，两者口径不同是刻意的）。
     *
     * stage_ch_levels[stage][ch]（stage-major）：
     *   0..11 vendor：仅 [0]/[1] 有效（= stage_levels_l/r；离散 MC 下 vendor
     *        段只作用于 FL/FR 对，ADR-003 Category B 设计语义），[2..7] 恒 -120；
     *        **例外**：comp/eq 在离散 MC 下还会按声道对 (2,3)/(4,5)/(6,7)
     *        处理（engine_chain.cpp:919），但这些声道对的 per-channel 电平
     *        未按对回填，[2..7] 仍恒 -120 —— 已知遗留项；ADR-003 的
     *        「vendor 段只作用 FL/FR」诚实性约束对 comp/eq 并不成立；
     *   12 输入级 IN / 13 输入级 OUT（噪声门级输出）：**两模式下 [0..ch-1] 均有效**
     *        （第四十七轮 S5 起）——这两级的逐声道峰值在处理入口
     *        按原始输入全宽采集（增益前/后、下混之前），是链首
     *        计量而非链内计量，有效宽 = 本块声道数；
     *   14 dyneq / 15 filter / 21 deesser / 18 exciter / 19 loudness：
     *        **离散模式（channels.mode=1）** 下 [0..ch-1] 有效；
     *        矩阵模式（mode=0）走的是立体声链，仅 [0]/[1] 有效；
     *   16 bassmono / 17 haas / 20 spatial（Category B 仅作用于前置对）：
     *        仅 [0]/[1] 有效，[2..7] 恒 -120；
     *   22..23、30..31（分频压缩 GR 对）：仅 [0]/[1] 列与 stage_levels_l/r
     *        同源（承载 L/R 两个 band 的 GR），[2..7] 恒 -120；
     *   24..29（单值 GR）：全 -120（per-channel 无意义，GR 仍读
     *        stage_levels_l/r 的 L 列）。
     *   即：stereo 模式下 [0]/[1] 与 stage_levels_l/r 逐位一致、[2..7] 恒 -120，
     *        MC 模式下诚实反映各效果器的真实作用域，不复制假装全声道。 */
    uint32_t channel_count;
    float    channel_levels[AURADSP_CH_MAX];
    float    stage_ch_levels[AURADSP_STAGE_MAX][AURADSP_CH_MAX];
} auradsp_viz_frame;

/* ABI 尺寸哨兵：536B（v1）→ 1600B（v2）。变更即编译失败，杜绝静默漂移。
 * Dart 侧对应断言见 test/（sizeOf<VizFrame>() == 1600）。
 * 1600 = 536 + 4(channel_count) + 32(channel_levels) + 1024(stage_ch_levels)
 *        + 4 尾填充（struct 含 uint64/double，sizeof 须为 8 的倍数）。
 * 用 typedef 数组而非 _Static_assert：本头是公共 ABI 头，C89 消费者亦须通吃。
 * 32 位附注（二期双宿主阶段五，2026-11-02）：i386 下 uint64/double 对齐
 * 为 4，尾填充为 0，sizeof 为 1596——全部字段偏移与 64 位逐位一致，
 * 仅尾填充差 4B。32 位侧唯一消费者是 plugin_host_x86（桥宿主），
 * viz 帧不经 IPC 跨界，故哨兵按指针宽度取本架构的期望尺寸。 */
typedef char auradsp_viz_frame_abi_size_check[
    (sizeof(auradsp_viz_frame) == 1600 ||
     sizeof(auradsp_viz_frame) == 1596) ? 1 : -1];

/* ---- 生命周期（控制线程） ---- */
auradsp_handle auradsp_create(float sample_rate, int max_block_frames);
/* ENG-10 停流前置契约：调用 destroy 前宿主必须先停流——即保证不再
 * 发起任何新的 auradsp_* 调用（process/set/get/viz_read 皆然），且
 * 已返回的调用不再触碰 handle。destroy 内部会拒绝新进入的 RT 块
 * 并有界等待已在途的 process 块排空，但它无法防住 destroy 开始后
 * 才发起的调用（handle 释放后即悬垂）。destroy 返回后 handle 失效。 */
void           auradsp_destroy(auradsp_handle h);

/* ---- RT 音频（仅音频线程；stereo 或多声道交织，按 channels.count 解释） ---- */
void auradsp_process(auradsp_handle h, const float* in, float* out, int frames);

/* [ENG-03 2026-12-22] 新流开始（切歌/切源/切设备/切模式）：清流级
 * 粘滞判定与源活动保持窗，下一音频块重新判定矩阵/离散路由，恢复
 * 立体声内容的矩阵上混。控制线程调用（与 set_param 同级，可与
 * process 并发）；RT 块首消费请求位后生效，不阻塞、不分配。
 * 禁止在 RT 线程内调用；destroy 并发同 set_param 口径（调用方
 * 保证 handle 存活）。不清逐声道 DSP 状态（同几何内容切换，
 * 清状态会造成可闻断续）。返回 AURADSP_OK / AURADSP_E_PARAM。
 * 附加导出：auradsp_abi() 不变，旧宿主可不解析本符号。 */
auradsp_status auradsp_stream_boundary(auradsp_handle h);

/* ---- 用户 HRIR 导入（Phase 2；控制线程）----
 * dirs: count×2 [az_deg,elev_deg]；left/right: count×taps 单声道 IR。
 * 要求 1≤count≤32、8≤taps≤128、8k≤sample_rate≤192k；引擎在音频块边界
 * 按当前采样率线性重采样后换入 active。返回 0 成功；E_STATE 表示上一次
 * 提交尚未被音频线程消费；E_PARAM 表示数据不合法。不内置第三方数据。 */
int      auradsp_hrtf_load(auradsp_handle h, const float* dirs,
                           const float* left, const float* right,
                           int count, int taps, int sample_rate);
int      auradsp_hrtf_clear(auradsp_handle h);
int      auradsp_hrtf_info(auradsp_handle h, int* count, int* taps,
                           int* sample_rate);
 
/* 流宽 ↔ 引擎宽交织重映射，统一委托 engine/chain/channel_map.h。
 * mode=0：收窄用 chmap_fold，扩展按 chmap_stream_pos 目标槽散布；
 * mode=1：chmap_gather_discrete 保持离散声道身份。
 * src/dst 不得重叠；frames 可为 0，声道宽须为 1..8。RT 定常时间、零分配/
 * 锁/IO。供本地 WASAPI 等 Dart 宿主复用同一映射表，禁止另抄 Dart 表。 */
auradsp_status auradsp_remap_channels(
    const float* src, int32_t src_channels, float* dst, int32_t dst_channels,
    int32_t frames, int32_t mode);

/* 带期望几何的块入口：调用方必须按 expected->channels 准备精确交织缓冲。
 * 引擎只处理 expected：它等于 active 时保留该代（即使期间到达新 pending），
 * 或等于 pending 时先激活该代。两者皆不符返回 AURADSP_E_STATE，且不触碰
 * 输入/输出或推进状态；因此宿主无需赢得查询/process 竞态。expected 为空、
 * generation=0 或非法 channels/mode 返回 E_PARAM。generation 覆盖内部
 * layout/output，匹配 generation 即匹配完整几何。RT 定常时间、零分配/锁/IO/等待。 */
auradsp_status auradsp_process_geometry(
    auradsp_handle h, const float* in, float* out, int frames,
    const auradsp_geometry* expected);

/* ENG-24 契约（审查登记 2026-12-12）：宿主**可以**停留在旧代，但停留有代价。
 * expected == active 时引擎无限期保留该代，即使新 pending 已经发布——这是
 * 合法且受支持的用法（宿主仍持有旧宽度的精确缓冲）。代价是：request 之后、
 * 宿主采纳新代之前，参数钩子发起的非几何重置（engine_param_table.h 的
 * hook_spatial_enable / hook_spatial_binaural → reset_channel_state）会绑定到
 * pending 代，而 RT 只消费 active 代的重置。这类重置被**推迟**而不是丢失：
 * 控制侧的池重载、混响重建、liveprog 声道通知照常立即执行；RT 独占的逐声道/
 * 逐块状态清理要等宿主采纳新代，在该块内执行。几何请求自带的重置绑定它
 * 请求的那一代，采纳时同块消费，不受影响。
 * 因此 request 之后宿主应在下一块以 expected == pending 或 expected == NULL
 * 处理（NULL 入口在下一块直接采纳 pending）。长期停留旧代不会破坏引擎状态，
 * 但期间切换空间/双耳时 RT 独占状态会一直保持旧值，直到采纳新代。
 * 参数面变更 channels.layout / spatial.output 同样会发布新 pending 代；宿主
 * 在参数应用后应重新调用 auradsp_request_geometry（相同 channels/mode 返回
 * 当前 pending 代）并发布，否则旧 expected 会一直保留旧 layout/output。 */

/* 请求只发布 pending；成功时 generation 非空则返回新代号。下一 RT 块开始
 * 才激活完整几何。layout/output 由参数面（channels.layout / spatial.output）
 * 维护并随 pending 保留；本入口只改 channels/mode，不重置它们。
 * 若 channels/mode 与当前 pending 相同，返回当前 pending 代号（不制造新代）——
 * 宿主在参数面变更 layout/output 后可调用本入口刷新并采纳新代号；否则
 * expected 旧代将按 ENG-24 契约保留旧 active，layout/output 不会切换。
 * active 查询为定常时间、无分配/无锁，可在块边界调用；发布中的瞬时状态
 * 返回 AURADSP_E_STATE，调用方须保留上一份完整快照。 */
auradsp_status auradsp_request_geometry(auradsp_handle h, int32_t channels,
                                        int32_t mode, uint64_t* generation);
auradsp_status auradsp_get_active_geometry(auradsp_handle h,
                                           auradsp_geometry* out);

/* ---- 参数与状态（控制线程） ---- */
auradsp_status auradsp_set_param(auradsp_handle h, const char* id,
                                 const void* value, uint32_t bytes);
auradsp_status auradsp_get_param(auradsp_handle h, const char* id,
                                 void* out_value, uint32_t bytes);
auradsp_state  auradsp_get_state(auradsp_handle h);
/* 当前链上各效果引入的附加延迟（毫秒）。纯测量上报，不参与任何准入判定
 * （ADR-006 已撤销延迟档硬约束）。
 *
 * D1（2026-10-24）：返回值**随采样率与块长变化**——结构性延迟按帧数换算，
 * 不再是把帧数手算成毫秒后写死进常量。
 * D7（2026-10-24）更正口径：
 *   · 结构性帧数一律属于**工作采样率域**。非常见采样率（96k/192k/88.2k…）
 *     下引擎先 ASRC 到 48k/44.1k 再跑 DSP，故 comp/arbmag 的延迟**不随
 *     设备采样率变**（96k 与 48k 报同一个毫秒数）。
 *   · comp 的延迟随 tfresolution 变，且受块长门槛约束：
 *       tf=0 → 37.33ms / tf=1（默认）→ 74.67ms / tf=2 → 42.67ms /
 *       tf=3（Gammatone 时域）→ 0ms；
 *     且当「一块的工作域长度 < ovpLen」时 comp 整块直通（攒不满一帧），
 *     此时如实报 0 —— 报 74.67ms 而实际没处理是更糟的谎。
 *   · arbmag = 单块帧数（分块 FFT 卷积，随驱动块长变），块长为 0 时回落
 *     创建时的 max_block。
 *   · ASRC 启用时另计中转环形缓冲的 ceil(inFs/fs) 个输入样本（96k→48k
 *     ≈ 0.021ms）；多相 FIR 群延迟经实测落在 ±0.03ms 噪声内，按 0 计。
 *   · limiter 分两种模式：limiter.lookahead=0（默认）→ 0ms；
 *     =1 → 前瞻缓冲实占 (la_len−1)/fs ≈ 1.5ms（la_len 按 fs 缩放，故时间
 *     恒定）。原表的固定"2ms"在默认配置下高估了 2ms。
 *   · 其余项为听感名义毫秒值（reverb 30 / crossfeed 3 / spatial 1 / ddc 6 /
 *     convolver 10 下限），不随采样率变。
 * 该函数在控制线程读参数快照，无锁、无 RT 依赖，可在任意控制线程调用。 */
double         auradsp_get_latency_ms(auradsp_handle h);

/* 2026-12-21（A 路线）：单组件延迟（ms），与 auradsp_get_latency_ms 同源
 * （同一组常量/条件）。用于 UI 组件徽标与总延迟对账；不参与任何准入判定。
 * component 支持：bass/limiter/reverb/convolver/crossfeed/ddc/comp/arbmag/
 * haas/spatial/exciter/tube，以及已知零延迟 id：filter/deesser/gate/
 * bassmono/shelf/dyneq/eq/stereo/loudness/liveprog/output。
 * 返回 0 成功；-1 未知组件/空参。控制线程调用；内部读参数快照。
 * [RV22 A-10] 组件和不含 ASRC 环形延迟项（量级约 0.02ms，仅总延迟
 * auradsp_get_latency_ms 计入），对账差即该项。 */
int            auradsp_get_component_latency_ms(auradsp_handle h,
                                                const char* component,
                                                double* out_ms);
const char*    auradsp_last_error(auradsp_handle h);

/* ---- 可视化（UI 线程；返回实际读取帧数） ---- */
uint32_t auradsp_viz_read(auradsp_handle h, auradsp_viz_frame* out, uint32_t max_frames);

/* [跨组声道电平] 只读最近一块的逐声道输出峰值（线性幅度，非 dBFS）。
 *
 * VB 桥把 Voicemeeter 的每条输出总线当作独立引擎组，viz 帧只能来自
 * "最热的一组"——多总线分发时其余声道的电平就永远看不见。桥用本函数
 * 逐组取峰值再做跨组最大合并，UI 才能得到"系统全声道"电平。
 *
 * 不加锁、不分配、不改状态：只读 RT 侧已发布的 ch_out_peak 遥测。
 * 返回写入的声道数（0 = 无句柄/无有效块），调用方按返回值决定合并宽度。 */
int32_t auradsp_channel_peaks(auradsp_handle h, float* out, int32_t count);

/* [PCM tap]（2026-11-23 W2）：读最近 frames 帧的处理后立体声
 * PCM（L/R 交织 float，out 容量 frames*2）。供 projectM 等波形
 * 消费者喂入——viz 频谱是仪表数据、不可当 PCM 用。SPSC：写侧
 * 在 RT 的 viz_write 内旁路记录，读侧（UI 线程）按累计帧计数
 * 做一致性校验，拷贝期间被写端绕圈（数据已覆写）时返回 0，
 * 调用方下一 tick 重试。附加导出：auradsp_abi() 不变，宿主以
 * GetProcAddress 在场性判可用（旧引擎无此符号即不可用）。 */
uint32_t auradsp_pcm_read(auradsp_handle h, float* out, uint32_t frames);

/* ---- 测试放音用的音频文件解码（isolate 线程；允许分配，非 RT 路径） ----
 * MP3（dr_mp3，vendor 自带头单实例化）。WAV 仍走 Dart 自解码，此处只做 MP3。
 * 成功返回 stereo interleave float32 缓冲（调用方 ownership），附采样率与总帧数；
 * 失败返回 nullptr。用 auradsp_free_audio_buffer 释放（配对 free）。 */
float*   auradsp_decode_audio_file(const char* utf8path, int* out_rate, uint64_t* out_frames);
void     auradsp_free_audio_buffer(void* p);

/* ---- 元信息 ---- */
const char* auradsp_version(void);      /* 引擎版本；实际值以 AURADSP_VERSION（engine_internal.h）为准 */
uint32_t    auradsp_abi(void);          /* ABI 序号，加载时校验 */

/* ---- 组件延迟实测（控制线程；不触碰调用方正在使用的 handle） ---- */
/* 真实响应测量，而非查表：函数内部自建一次性探针 handle，只启用目标组件，
 * 注入宽带噪声，检测首个非零输出样本的位置（2026-12-21 文档订正）。
 *   component: bass|reverb|eq|tube|crossfeed|limiter|convolver|ddc|shelf|post
 *   out_samples: 输出算法延迟（样本数）；纯零相位 IIR 返回 0
 *   返回 0 成功；-1 组件名未知；-2 探针创建失败。
 * 代价：每次调用建/毁一个 handle 并跑一段静音，耗时约数毫秒，
 * 因此只应在用户显式请求时调用，绝不要放进音频路径。 */
int auradsp_probe_component(const char* component, double sample_rate,
                            uint32_t* out_samples);

/* 同上，但为需要外部资源的组件（convolver / ddc）提供资源路径，
 * 使其能在探针内就绪并被真实测量。
 *
 * resource_path: IR (.wav) 或 VDC (.vdc) 文件路径；其它组件可传 NULL。
 * 返回 0 表示测得，-1 组件未知，-2 探针创建失败，
 * -3 探针未能使该组件生效（含资源加载失败）。
 *
 * 保留原 auradsp_probe_component 是为了不破坏既有 ABI：对 convolver/ddc 它仍
 * 返回 -1，调用方需显式改用本函数才是「实测」而非「不可测」。
 * liveprog 不在探针支持集：EEL2 脚本零延迟，`compute_latency` 也不计它。 */
int auradsp_probe_component_with_resource(const char* component,
                                          const char* resource_path,
                                          double sample_rate,
                                          uint32_t* out_samples);

/* 同上，但携带「当前配置」实参：arg 仅 haas 使用——传入用户当前的
 * haas.delay_ms，使实测值等于引擎 compute_latency 的动态口径（0..25ms）；
 * 其它组件忽略 arg（传 0 即可）。haas / spatial 已入探针支持集：
 * 逐声道首非零取最大后，haas 测出延迟值，spatial 测出 0ms（链上无前瞻，
 * ITD 是耳间差而非链延迟）。 */
int auradsp_probe_component_current(const char* component, double arg,
                                    double sample_rate,
                                    uint32_t* out_samples);

/* Batch 2 H-06：按当前声道拓扑实测，覆盖离散 MC 的双 ASRC/全声道链延迟。
 * channels=4/6/8，mode=0 矩阵、1 离散；binaural!=0 时启用双耳渲染。
 * resource_path 可为 NULL；arg 仅 haas 使用。 */
int auradsp_probe_component_topology(const char* component,
                                     const char* resource_path, double arg,
                                     double sample_rate, int channels, int mode,
                                     int binaural, uint32_t* out_samples);

/* ---- C2：EQ 实际频率响应实测 ----
 *
 * 传入 eq.curve 同格式字符串（"f:g;f:g;..."），在 [f_min, f_max] 上按
 * **对数等分**取 n_points 个点，把引擎真实产生的幅度响应（dB）写入 out_db。
 *
 * 用途：UI 画的是 log-f 上的 smoothstep 插值，而引擎走 makima + 最小相位 IR
 * + FFT 卷积，两者本就不一致（最小相位化会带来过冲与频带间相互影响）。
 * 本接口给出地面真值，让 UI 不必再用自己的近似去猜引擎行为。
 *
 * 解析与重采样与实时 eq.curve 下发**共用同一段代码**，因此结果就是设备
 * 实际会产生的响应，而不是「另一套实现的自我印证」。
 *
 * 不接受 handle：内部构造私有 jdsp 实例，避免与音频线程争同一个卷积器历史。
 * 纯函数，可在任意线程调用。curve 非法或点数 <2 返回 AURADSP_E_PARAM。
 */
int auradsp_probe_eq_response(int sample_rate, const char* curve, int n_points,
                              double f_max, float* out_db);
int auradsp_probe_liveprog_response(int sample_rate, const char* code,
                                    const float* params, int n_params,
                                    int channel, int multichannel,
                                    int n_points, double f_max, float* out_db);

/* ---- 第三方插件宿主（M1：VST3 / CLAP 64位） ---- */
/* A-10（2026-12-28）：可信插件身份（Dart 信任判定产出，经 C ABI 传入）。
 * 非空时 native 加载器按句柄锁定并复核身份：Windows 用共享读句柄 +
 * GetFileInformationByHandle 校验后持句柄 LoadLibraryExW；POSIX 用 open+fstat
 * 校验后优先 dlopen("/proc/self/fd/N")，依赖解析失败时复核 fstat 回退原路径。
 * 目录型 .vst3 bundle 同时校验目录与内层二进制。 */
typedef struct auradsp_plugin_trusted_identity {
    const char* resolved_path;
    const char* binary_path;
    int32_t is_directory;
    int32_t reserved;
    uint64_t size;
    uint64_t modified_us;
    uint64_t changed_us;
    uint32_t mode;
    uint32_t reserved2;
    uint64_t binary_size;
    uint64_t binary_modified_us;
    uint64_t binary_changed_us;
    uint32_t binary_mode;
    uint32_t reserved3;
} auradsp_plugin_trusted_identity;

int      auradsp_plugin_scan(auradsp_handle h, const char* extra_dirs_json, int deep_scan);
/* C2 分块扫描：把「枚举 + 取元数据」拆成可让出的小步，调用方在步间让出
 * 线程，扫描不再是一记长时间阻塞 FFI。结果渐进可见（scan_step 期间
 * auradsp_plugin_get_all 即返回已扫到的部分）。
 *   scan_begin → 返回候选总数（>0 表示有活）；
 *   scan_step  → 处理至多 max_items 个候选，返回本步处理数（<=0 = 全部完成）；
 *   scan_progress → 返回已处理数；out_total 非空时写入候选总数；无任务返回 -1；
 *   scan_end   → 收尾并刷新元数据缓存，返回最终插件数。
 * 未调用 scan_end 直接开始下一次 scan_begin 等价于放弃上一次任务。 */
int      auradsp_plugin_scan_begin(auradsp_handle h, const char* extra_dirs_json, int deep_scan);
int      auradsp_plugin_scan_step(auradsp_handle h, int max_items);
int      auradsp_plugin_scan_progress(auradsp_handle h, int* out_total);
int      auradsp_plugin_scan_end(auradsp_handle h);
int      auradsp_plugin_get_count(auradsp_handle h);
int      auradsp_plugin_get_item(auradsp_handle h, int index, char* out_json, int max_len);
int      auradsp_plugin_get_all(auradsp_handle h, char* out_json, int max_len);

/* 多插槽控制 (slot: 0..kMaxPluginSlots-1，当前为 0..3，以 get_num_slots 为准) */
int      auradsp_plugin_get_num_slots(auradsp_handle h);

/* 挂载前预检（P1，2026-12-07）：强制经外部宿主解析目标元数据，不建实例、
 * 不占槽、不在本进程加载。用于挂载前确认插件真实身份与数量（一包多插件），
 * 并把「探测中崩溃」与「插件拒绝」区分开——前者进加载隔离名单，后者只是
 * 元数据读不到。
 *
 * 返回 1 = 成功（out_json 收到 JSON 数组，元素同 PluginMetadata::toJson）；
 *      0 = 失败（err_out 收到原因）。err_out 取值：
 *          host-unavailable  宿主不可用/位数未知 → 调用方降级为不预检直接加载
 *          host-crashed      宿主在探测中死亡 → 应登记隔离名单并阻止本次加载
 *          probe-failed      宿主存活但查询失败（插件拒绝/坏文件/超时）
 *          empty-result      宿主返回 0 条
 *          buffer-too-small  out_json 容量不足（按需扩容后重试）
 *          invalid-arg       path 为空
 * 调用方负责给足缓冲：建议 64 KiB（32 条 × 单条 ~2 KiB 量级）。 */
int      auradsp_plugin_probe(auradsp_handle h, const char* path,
                              char* out_json, int out_cap,
                              char* err_out, int err_cap);
/* A-10：带可信身份的预检/加载。trusted 为空或身份不匹配时失败关闭。 */
int      auradsp_plugin_probe_trusted(auradsp_handle h, const char* path,
                                      const auradsp_plugin_trusted_identity* trusted,
                                      char* out_json, int out_cap,
                                      char* err_out, int err_cap);
int      auradsp_plugin_slot_load(auradsp_handle h, int slot, const char* path, const char* plugin_id);
int      auradsp_plugin_slot_load_trusted(auradsp_handle h, int slot, const char* path,
                                          const char* plugin_id,
                                          const auradsp_plugin_trusted_identity* trusted);
int      auradsp_plugin_slot_unload(auradsp_handle h, int slot);

/* ---- C3 异步挂载/卸载（2026-10-12）----
 * 提交后立即返回（非阻塞），调用方轮询 auradsp_plugin_slot_task_state 直到终态。
 * task_state: 0=无任务 1=进行中 2=成功 3=失败 */
int      auradsp_plugin_slot_load_async(auradsp_handle h, int slot, const char* path, const char* plugin_id);
int      auradsp_plugin_slot_load_async_trusted(auradsp_handle h, int slot, const char* path,
                                                const char* plugin_id,
                                                const auradsp_plugin_trusted_identity* trusted);
int      auradsp_plugin_slot_unload_async(auradsp_handle h, int slot);
int      auradsp_plugin_slot_task_state(auradsp_handle h, int slot);
int      auradsp_plugin_slot_set_bypass(auradsp_handle h, int slot, int bypass);
int      auradsp_plugin_slot_get_bypass(auradsp_handle h, int slot);
uint32_t auradsp_plugin_slot_get_latency(auradsp_handle h, int slot);
int      auradsp_plugin_slot_get_status(auradsp_handle h, int slot, char* out_json, int max_len);

/* 界面与预设 */
/* show_editor 的 title：窗口标题，可传 NULL（退化为插件自报名）。
 * E1 修正：Dart FFI 早年即传 title，但 C ABI 仅 2 参，标题被静默丢弃。 */
int      auradsp_plugin_slot_show_editor(auradsp_handle h, int slot, const char* title);
int      auradsp_plugin_slot_close_editor(auradsp_handle h, int slot);
int      auradsp_plugin_slot_is_editor_open(auradsp_handle h, int slot);
int      auradsp_plugin_slot_save_preset(auradsp_handle h, int slot, const char* path);
int      auradsp_plugin_slot_load_preset(auradsp_handle h, int slot, const char* path);

/* 插件编辑器隔离名单（预设系统数据，UI/预设层维护，引擎不硬编码插件名）。
 * patterns: 逗号分隔的小写子串（匹配插件 name/path），如 "zebra2,ozone"；
 * NULL 或空串清空名单。命中名单的插件关闭编辑器时跳过 removed()/release()
 * （防插件自身 teardown fail-fast 崩溃，宿主不因插件缺陷陪葬）。
 * 2026-10-19：从引擎内硬编码迁移为运行时数据。 */
int      auradsp_plugin_set_editor_quarantine_list(const char* patterns);

/* PLUG-ISO-1 编辑器隔离名单：语义同上（逗号分隔小写子串），命中插件
 * 的编辑器改在子宿主进程内打开，插件 GUI 崩溃不带走 App。
 * Dart 侧推送 open∪close 两名单的并集。 */
int      auradsp_plugin_set_editor_isolation_list(const char* patterns);

/* 处理链插入阶段 (0=Pre-DSP, 1=Pre-Vendor, 2=Post-Vendor, 3=Post-Reverb, 4=Post-Limiter) */
int      auradsp_plugin_slot_set_insert_stage(auradsp_handle h, int slot, int stage);
int      auradsp_plugin_slot_get_insert_stage(auradsp_handle h, int slot);

int      auradsp_plugin_slot_set_channels(auradsp_handle h, int slot, int mask);
int      auradsp_plugin_slot_get_channels(auradsp_handle h, int slot);

/* 兼容旧版单插槽（映射至 slot 0） */
int      auradsp_plugin_load(auradsp_handle h, const char* path, const char* plugin_id);
int      auradsp_plugin_unload(auradsp_handle h);
int      auradsp_plugin_set_bypass(auradsp_handle h, int bypass);
int      auradsp_plugin_get_bypass(auradsp_handle h);
uint32_t auradsp_plugin_get_latency(auradsp_handle h);
int      auradsp_plugin_get_status(auradsp_handle h, char* out_json, int max_len);

/* PDC 路径与设备侧延迟上报（见下文 latency 段） */
int      auradsp_plugin_set_pdc(auradsp_handle h, int enable);
int      auradsp_plugin_get_pdc(auradsp_handle h);
uint32_t auradsp_plugin_get_total_latency(auradsp_handle h);

/* plugin chain enable switch (VB multi-bus per-bus plugin processing):
 * disabled = plugins (incl. PDC) bypassed on this handle; slot mounts and
 * vendor DSP unaffected. Enabled by default. */
int      auradsp_plugin_chain_set_enabled(auradsp_handle h, int enabled);
int      auradsp_plugin_chain_get_enabled(auradsp_handle h);

#ifdef __cplusplus
} /* extern "C" */
#endif

#endif /* AURADSP_ENGINE_H */
