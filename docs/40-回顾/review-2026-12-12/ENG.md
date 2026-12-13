# ENG 分区代码审查登记（2026-12-12）

- 范围：`engine/` 根目录手写源 + `engine/chain/` + `engine/dsp/` + `engine/cmake/`，HEAD `f40a7451`，只读审查。
- 近期改动（843c9c5b..HEAD）落在本分区的 5 个文件已重点看接缝：`engine_internal.h`、`engine_param_table.h`、`dsp/dsp_mc_liveprog.cpp`、`dsp/dsp_mc_reverb.cpp`、`dsp/dsp_spatial.cpp`（R-03 autogain 复位请求、P-081 空段编译）。
- 已核对无误、不登记的铁律项：头文件/.def/.map 三处导出集一致（66 个符号，.map 多出的 `auradsp_engine` 为库名）；参数表 238 个 id 无重复；`auradsp_set_param` 通用 kFloat 与各 custom float 入口均拒绝 NaN/Inf；auradsp_core 无 platform/ 源（audiofile/debug_log 只含 port 头）；未见硬编码设备名。

### ENG-01 [高] param fixture 行数哨兵未随 R-03 改动再生，J6 必红
- 位置：`app/auradsp_app/test/fixtures/param_defaults_contract.g.dart:451`（分区外证据）；`engine/engine_param_table.h`（现 1614 行）、`engine/engine_internal.h`（现 1134 行）
- 类别：契约一致性
- 证据：fixture 记 `kContractLineCounts = 'param_table:1612;internal:1128;create:875'`，实测两文件为 1614/1134 行（R-03 提交 c4ca7370 给 internal +6 行、param_table 净 +2 行，未同轮跑 `tools/gen_param_contract.py`）。`param_contract_test.dart` Part D 用 LineSplitter 实数行数与哨兵比对，不等即失败。
- 影响：当前 HEAD 上 J6 的 param_contract 必红，与 2026-11-20 V-04 同型事故。
- 建议：重跑 `tools/gen_param_contract.py` 再生 fixture 并同轮提交；后续改三文件行数按既有规矩同轮再生。
- 需裁定：否

### ENG-02 [高] spatial 远耳低通 ax2 分母度/弧度混用，1.92° 即饱和
- 位置：`engine/dsp/dsp_spatial.cpp:339-340`、`engine/dsp/dsp_spatial.cpp:538-539`
- 类别：正确性
- 证据：`ax2 = clamp(fabsf(deg) / (110.0f * kPiF / 180.0f), 0, 1)`，deg 是度，分母 110° 却被换算成弧度 1.92。于是 |deg|>1.92° 时 ax2 恒为 1，远耳头影低通截止恒为 2500Hz；设计意图显然是到 110° 才降到 2500Hz（同函数 ax 用 /90.0f 的度口径可佐证）。立体声与双耳两条路径同病。
- 影响：所有非正前方声源的远耳高频被过度压暗，ILD 曲线与设计不符；听感类错误、恒定发生。
- 建议：分母改 `110.0f`；补一条断言 ax2 在 30°/110° 的单测或探针。
- 需裁定：否

### ENG-03 [高] arbmag 清空/池重载路径未持 jdsp_lock，与 RT 卷积竞争（存疑）
- 位置：`engine/engine_param_table.h:584-602`（清空分支）、`engine/chain/engine_chain.cpp:895-935`（arbmag_pool_reload 的 GetFilter）、对照 `engine/engine_param_table.h:578-582`
- 类别：并发与RT
- 证据：刷新主卷积的 `arbmag_refresh_vendor_conv` 明确同持 jdsp_lock（P-048，注释称 RT stage_arbmag 在同一对象上跑 FFTConvolver2x2Process）。但清空分支直接调 `ArbitraryResponseEqualizerDisable` + `EqNodesFree(&coeffGen)`，未持锁；`arbmag_pool_reload` 在锁外调 `coeffGen.GetFilter(...)`（可能重分配 eqFil）。缺的证据：Disable/EqNodesFree/GetFilter 内部是否自带锁或影子槽保护（legacy 侧不在本分区，未核）。
- 影响：若 vendor 内部无保护，播放中清空曲线或重载池可与 RT 形成释放后使用，崩溃级。
- 建议：核 legacy 三函数锁口径；无保护则清空分支与 GetFilter 一并纳入 jdsp_lock，与刷新路径同式。
- 需裁定：否

### ENG-04 [中] MP3 解码帧数上限只查 probe 估算，解码后不复查
- 位置：`engine/chain/engine_audiofile.cpp:69-85`
- 类别：内存安全
- 证据：`kMaxMp3Frames`（1<<25）只在 `drmp3_init_memory` 成功时用 `drmp3_get_pcm_frame_count` 估算值判；probe 初始化失败时直接继续全量解码；解码后 `total` 不再复查即按 `total*2` 遍历。输入字节有上限，但低码率长文件可把帧数放大到远超上限（文件头注释自己承认此风险）。
- 影响：恶意/异常 MP3 可触发数百 MB 级分配与长时间解码（isolate 线程，非 RT，但可 OOM 杀进程）。
- 建议：probe 失败即拒绝（或走流式分块解码并累计帧数超限中止）；解码后复查 total 超限则 free 并返回 nullptr。
- 需裁定：否

### ENG-05 [中] viz.fftSize=8192 时频谱上半段恒零（nmag 封顶 2048）
- 位置：`engine/chain/engine_viz.cpp:127`、`engine/chain/engine_viz.cpp:163-178`
- 类别：正确性
- 证据：`nmag = min(half, 2048)`，kN=8192 时 half=4096、bin_hz=fs/8192，mag 只填前 2048 个 bin（fs/4 以下）；BandBinRange 以 nmag 为界，fs/4 以上频带整带判 false 记 0。mag 数组是 `thread_local float[2048]` 的硬顶。IR 谱（engine_convolver.cpp:86）kN 固定 4096 不受影响。
- 影响：用户把 viz.fftSize 设到 8192（参数表合法值）后频谱高频半段假死，属诚实显示问题。
- 建议：mag 扩到 4096 并去掉 2048 封顶，或把 viz.fftSize 上限收回 4096（二选一，前者保功能）。
- 需裁定：否

### ENG-06 [中] 效果关闭期间 reset/autogain 复位请求不被消费，重开时旧状态先行
- 位置：`engine/dsp/dsp_mc_reverb.cpp:131`（preset=-1 早退在 clear_pending/rev_ag_reset_req 消费之前）、`engine/chain/engine_chain.cpp:1866-1868`（preset=-1 时根本不调 mc_reverb_process_mc）、`engine/dsp/dsp_spatial.cpp:451-456,656-661`（spat_ag_reset_req 仅 spatial 运行时消费）
- 类别：正确性
- 证据：R-03 的复位请求与 mc_rev 的 reset_req/clear_pending 都只在对应 process 函数内消费。混响关（preset=-1）期间切预设/关 autogain 发出的请求滞留；重新打开后第一块先按旧尾音/旧 comp 跑，再淡出清状态。spatial 关闭期间同理。
- 影响：关→开切换瞬间可闻旧混响尾巴或 autogain 增益跳变；与「切换即清」的预期不符。
- 建议：process 入口在 preset=-1 时也消费三类请求（只清状态不处理音频），或链分发在关闭时仍调一次轻量 consume。
- 需裁定：否

### ENG-07 [中] DSP 内比较式钳位挡不住 NaN，入口之外无第二道防线（存疑）
- 位置：`engine/dsp/dsp_haas.cpp:25-35`（NaN 延迟走到 `(int)delaySm` 为 UB）、`engine/dsp/dsp_shelf.cpp`（shelf_recalc 的 freq/gain NaN 会把 NaN 系数发布进 VersionedBiquad）、`engine/dsp/dsp_spatial.cpp:339` 一带（headazim NaN → itd NaN → spat_read_delay `(int)delay` UB）
- 类别：内存安全
- 证据：各 dsp 文件普遍用 `if (x<lo) x=lo; if (x>hi) x=hi;` 钳位，NaN 两比较皆 false 原样通过。当前 `auradsp_set_param` 入口已拒非有限值（已核），故经公开 ABI 不可达；存疑点是 APO 参数块等绕过 set_param 直写 Params 原子量的路径（不在本分区，未核）是否存在。
- 影响：若存在直写路径，单个 NaN 参数可致 UB/状态毒化且链尾卫士清不掉。
- 建议：核 APO 写入路径是否同口径拒 NaN；或在 haas/spatial/shelf 的危险转换点加 `isfinite` 兜底（成本可忽略）。
- 需裁定：否

### ENG-08 [中] channel_peaks / last_error 跨线程读非原子字段
- 位置：`engine/auradsp_engine.cpp:835-856`；字段定义 `engine/engine_internal.h`（gate_active、last_block_ch、ch_out_peak、last_error 均为普通字段）
- 类别：并发与RT
- 证据：`auradsp_channel_peaks` 在控制/UI 线程读 `h->gate_active`、`h->last_block_ch`、`h->ch_out_peak[]`，三者由 RT 每块写；`auradsp_last_error` 返回 `h->last_error` 裸指针，控制线程 set_error 可并发改写。形式上是 C++ 数据竞争（UB），x86 上实际多为读到撕裂/陈旧值。
- 影响：电平读数偶发陈旧或跨块混合；last_error 字符串可能读到半写内容。TSan 构建必报。
- 建议：gate_active/last_block_ch 改 atomic，ch_out_peak 改 atomic 数组或走 viz ring 同源；last_error 改为持 ctrl_mutex 拷贝或原子快照。
- 需裁定：否

### ENG-09 [中] liveprog.param 控制线程直写 VM slider 寄存器，与 RT 脚本执行竞争
- 位置：`engine/engine_param_table.h:1177-1178`、`engine/chain/engine_chain.cpp:1245-1265`（lp_refresh_sliders 同式）
- 类别：并发与RT
- 证据：立体声 LiveProg 的 slider 值由控制线程直接 `*h->lp_slider_ptr[idx] = v`，而 RT 每块在同一 VM 上执行 @slider/@sample 读写同一 float。MC 版已改走原子 sliders+代号（dsp_mc_liveprog.cpp），立体声版仍是直写。注释（M11）只解决了「控制线程 execute @slider」，未解决寄存器本身的并发读写。
- 影响：形式数据竞争；实际为 slider 值偶发撕裂一帧，听感可忽略，但与 MC 版口径不一致、TSan 必报。
- 建议：立体声版对齐 MC 版的原子+代号发布，RT 块首同步进寄存器。
- 需裁定：否

### ENG-10 [中] destroy 与 process 无在途排空，头文件契约未声明（存疑）
- 位置：`engine/auradsp_engine.cpp:353-365`、`engine/dsp/dsp_mc_liveprog.cpp`（mc_liveprog_destroy 直接 free 全部槽 VM）、`engine/auradsp_engine.h:197-199`
- 类别：并发与RT
- 证据：destroy 只持 ctrl_mutex 就 JamesDSPFree + cleanup_handle（含 mc_liveprog_destroy），process 不持 ctrl_mutex、无 in-flight 计数可等。头文件线程契约只说 destroy 属控制线程，未写「调用前必须停 RT」。缺的证据：各宿主（App/APO/桥）是否都保证先停流再 destroy。
- 影响：若某宿主在音频回调仍可能进入时 destroy，即 UAF 崩溃。
- 建议：头文件契约明文写死停流前置条件；或 destroy 内加 in-flight 计数有界等待（与影子槽守卫同式）。
- 需裁定：否

### ENG-11 [中] compute_latency 未计双耳折叠，离散+双耳时 comp/arbmag 延迟率口径与 apply_comp 不一致
- 位置：`engine/chain/engine_chain.cpp:23-25,82,92-98`；对照 `engine/chain/engine_chain.cpp:740-760`（apply_comp 的 binaural_fold 判读，R-C04-A）
- 类别：契约一致性
- 证据：apply_comp 已认定离散+双耳时 comp 在工作率 jdsp.fs 消费并据此建表；compute_latency 的 mcIndependent 只看 pending_mode==1，双耳折叠时仍按设备率 sr 换算 comp 帧数与 arbmag 块长。96k 设备率下上报延迟低估约一倍（comp 项）。
- 影响：延迟上报与真实链延迟不一致，UI/宿主据此做补偿时会错位。
- 建议：compute_latency 复用 apply_comp 的 binaural_fold 判读（pending 声道>=4 && spatial 双开）决定 compLatSr/compBlockRatio。
- 需裁定：否

### ENG-12 [中] dyneq MC 检波按标准对链接，C 与 LFE 成对共享包络（存疑）
- 位置：`engine/dsp/dsp_dyneq.cpp:350-389`
- 类别：正确性
- 证据：MC 版按 (0,1)(2,3)(4,5)(6,7) 标准对链接检波 env，6/8ch 时第 2 对是 C/LFE——LFE 的低频能量会驱动 C 声道的动态衰减，反之亦然。缺的证据：文档/参数语义是否声明 dyneq 对 C/LFE 的预期行为（dyneq_channels 默认排除 LFE 掩码时 LFE 不参与、问题不触发；用户把 LFE 纳入掩码后触发）。
- 影响：纳入 LFE 时中置声道被低频内容泵动，属可闻副作用。
- 建议：确认语义后决定：或 LFE 恒独立检波，或文档明示成对链接含 C/LFE。
- 需裁定：是

### ENG-13 [中] limiter 掩码外声道绕过门限硬钳（已知 R-02，登记备查）
- 位置：`engine/chain/engine_chain.cpp:1513-1560` 一带（use_la 时未入掩码声道走延迟环直通并 continue、跳过硬钳；零延迟模式未入掩码直接 continue）
- 类别：正确性
- 证据：硬防护 `if (fabs(final_s) > threshold)` 只对入掩码声道执行。limiter_channels 默认全开时不触发；用户收窄掩码后，掩码外声道可超门限直达输出，与「限幅器是最后一道门」（ADR-010）口径有张力。此即待裁定项 R-02，本条仅登记现状、不重复立项。
- 影响：收窄掩码 + 大电平时掩码外声道削波。
- 需裁定：是（R-02 既有待裁定）

### ENG-14 [中] 文件尺寸走 long/ftell，Windows 上 >2GB 文件与 gate.maxFileMb 上限不可达
- 位置：`engine/chain/engine_convolver.cpp:55,185`；`engine/engine_param_table.h`（gate.maxFileMb 钳到 [1,4096]）
- 类别：平台条件
- 证据：read_text_file 与 load_ir_file 均 fseek+ftell 取尺寸，Windows long 为 32 位，>2GB 文件 ftell 溢出为负 → 判「too small/empty」拒绝。gate.maxFileMb 允许设到 4096，但 2GB 以上在 Windows 永远打不开，配置静默失效；read_text_file 还未查 fseek 返回值。
- 影响：大 IR/DDC 文件在 Windows 上误报损坏；与配置口径不一致。
- 建议：改 _fseeki64/_ftelli64（或 port/fs 提供 64 位尺寸），fseek 失败显式 E_IO。
- 需裁定：否

### ENG-15 [中] 延迟探针基线与目标趟共用同一 handle，状态跨趟残留；采样率口径不一致
- 位置：`engine/chain/engine_probe.cpp:230-290`（probe_component_impl）、`engine/chain/engine_probe.cpp:190-205`（fs 处理）
- 类别：测试缺口
- 证据：基线趟与目标趟在同一探针 handle 上先后跑，probe_isolate 只关开关不清状态（混响尾、limiter 包络、gate 状态等跨趟残留），能量差判据可能被残留污染。另 sample_rate 非整数或 >192000 时 auradsp_create 返回 nullptr → 探针报 -2，而 eq/liveprog 响应探针接受到 384000，两组探针口径不一。
- 影响：个别组件延迟实测偶发误判 -3 或偏差；高采样率设备上组件探针不可用。
- 建议：两趟之间做 reset_channel_state 或换新 handle；fs 先取整并钳到 create 合法域、超限明确报错码区分。
- 需裁定：否

### ENG-16 [中] 内部函数对 ch 的防御不一致：stride 误钳与移位 UB 面
- 位置：`engine/chain/engine_chain.cpp:996-1010`（sample_stage_peak_mc 先把 ch 钳到 8 再用钳后值作行 stride）、`engine/dsp/dsp_filter.cpp:68`、`engine/dsp/dsp_shelf.cpp:61`、`engine/chain/engine_chain.cpp:1423`（`(1u << ch)` 在钳 max_c 之前，ch>=32 移位 UB）
- 类别：内存安全
- 证据：当前调用方保证 ch∈{2,4,6,8}，故不可达；但 sample_stage_peak_mc 的钳法本身是错的（ch>8 时按 stride=8 读交织缓冲，读错位），其余多处 `(1u<<ch)` 无前置钳。属维护陷阱：将来放宽声道数或新增调用方即踩。
- 影响：当前无实际触发；放宽契约时静默读错/UB。
- 建议：入口统一 `if (ch<0||ch>8) return;` 或先存 stride 再钳列数；掩码表达式改用钳后值。
- 需裁定：否

### ENG-17 [低] freeverb.enable / spatial.fdn 回读为别名存储值，与 reverb.preset 实际状态可脱节
- 位置：`engine/engine_param_table.h`（PARAM_CUSTOM_SET_STANDARD_GET 两条别名；set_reverb_preset 不回写 fv_enable/spatial_fdn）
- 类别：契约一致性
- 证据：写 freeverb.enable=1 后再写 reverb.preset=-1，get freeverb.enable 仍回 1。别名写路径维护了 preset，反向不维护别名存储。
- 影响：旧会话迁移/回读口径偶发不一致，仅显示与状态同步层。
- 建议：get 改 custom 按 preset 派生，或 set_reverb_preset 同步回写两别名。
- 需裁定：否

### ENG-18 [低] mx_downmix 失败回落 memcpy 原始输入，NaN 绕过清洗；旁路路径遥测陈旧
- 位置：`engine/auradsp_engine.cpp:601`、同文件非 PROCESSING 早退分支
- 类别：错误处理
- 证据：矩阵下混失败时 `memcpy(out, in, ...)` 原样拷贝（含 NaN/Inf），与其它直通分支的 isfinite 清洗口径不一致（该分支实际仅 mx_scratch 为空时触发，create 已保证分配成功，近乎不可达）。另非处理态早退不更新 viz/峰值，channel_levels 停留在上一块。
- 影响：理论上的 NaN 直达 DAC；旁路时电平表冻结。
- 建议：回落拷贝改逐样本清洗；旁路分支至少清 ch_out_peak。
- 需裁定：否

### ENG-19 [低] headazim 平滑跨 ±180° 走长路
- 位置：`engine/dsp/dsp_spatial.cpp:310-320,520-530`（head 线性平滑后 srcDeg 才 wrap）
- 类别：正确性
- 证据：headTarget 从 179° 跳到 -179° 时，块级平滑让 head 穿过 0° 扫过去（约 15ms 时间常数下声像绕一圈），而非走 2° 短路。
- 影响：头跟踪转头过正后方时声像短暂乱转。
- 建议：平滑前把 target 折到与当前 head 差最小的等价角。
- 需裁定：否

### ENG-20 [低] loudness/psycho/exciter 状态清理口径跨模式不一致
- 位置：`engine/dsp/dsp_loudness.cpp:14-27,67-80`（立体声 amount=0 只清 2 声道状态、MC 版清 8 声道）、`engine/dsp/dsp_psycho.cpp:25-37` 与 `engine/dsp/dsp_exciter.cpp:19-31,88-100`（zero_active 立体声/MC 共用一标志）
- 类别：正确性
- 证据：模式切换（矩阵↔离散）后，另一模式留下的 one-pole/oversampler 状态可能被 zero_active 误判为「已清」而保留，或反之重复清。reset_channel_state_rt 有全量清兜底，拓扑不变的模式内切换才暴露。
- 影响：切换后首块轻微瞬态/抽吸，量级小。
- 建议：zero_active 按模式分开或 amount=0 时两版都清全 8 声道。
- 需裁定：否

### ENG-21 [低] 注释编码损坏（mojibake）
- 位置：`engine/dsp/dsp_spatial.cpp:477-481`（整段注释变 `?`）、`engine/chain/engine_probe.cpp`（LCG 注释一处替换字符）
- 类别：死代码与冗余
- 证据：spatial_binaural_process 头注释中文已全部丢失为问号，函数契约（与 spatial_process 共用状态、须 spatial_reset）不可读。
- 影响：维护者失去双耳路径的状态共用契约说明，易误改。
- 建议：按函数实际行为重写该段注释（勿凭猜测还原原文，写现行契约）。
- 需裁定：否

### ENG-22 [低] 环境变量与索引参数解析的宽松面
- 位置：`engine/auradsp_engine.cpp`（AURADSP_GATE_DB 用 atof，`nan` 使阈值 NaN、门控永不进入）、`engine/engine_param_table.h`（liveprog.paramN 用 strtol，接受 `+1`/`01`/前导空格等别名写法）
- 类别：错误处理
- 证据：atof("nan")=NaN 后 `<-140/>0` 钳位全 false，gate_peak_thresh=NaN；strtol 别名使同一参数有多种 id 拼写，与参数表单一真相口径不完全一致。
- 影响：本地环境变量误配时静音门控静默失效；id 别名仅契约卫生问题。
- 建议：atof 后 isfinite 校验回落默认；索引解析拒绝非纯数字后缀。
- 需裁定：否

### ENG-23 [低] MC liveprog 声道数未钳、脚本预算按块封顶大块静默截断
- 位置：`engine/dsp/dsp_mc_liveprog.cpp`（mc_liveprog_set_channels 原样存储、process 内才钳 nch；codehandleProcess 预算每块 400 万次、逐帧 execute 共用）
- 类别：契约一致性
- 证据：set_channels(>8) 后脚本内 num_ch/nch 报告 >8，但实际只处理 8 声道，脚本按 num_ch 分支会误判。预算按块补给而非按帧：frames 很大（如 16384）时脚本可能块中途预算耗尽静默停跑，后半块直通且无状态提示。
- 影响：脚本语义与实际处理不一致；大块长下脚本效果半块消失。
- 建议：set_channels 钳到 [1,8]；预算按 frames 缩放或在文档/状态里明示封顶。
- 需裁定：否

### ENG-24 [低] geometry reset 请求在代际竞态下可被丢弃（存疑）

**【2026-12-13 复核】存疑 → 确认（机制修正）**：原登记的「CAS 放回失败丢旧请求」本身无害——被丢弃的旧值已被更新的请求取代。真正的缺口是确定性的：`auradsp_engine.h:218-222` 的契约允许宿主停留在旧代，此时非几何重置被绑到 pending 代（`engine_chain.cpp:316-321`），而 RT 只消费 active 代（`auradsp_engine.cpp:461-462`），该重置在宿主采纳新代前永不执行。现网宿主都在下一块采纳（暴露窗口 ≤ 1 块），缺陷在引擎对外契约层。未修；修法：(a) 把现行为写成契约，或 (b) 非几何重置不分代立即消费（不能简单改绑 active，会冲掉 pending 代的几何重置）。取证见 `verify-doubtful-25-2026-12-13.md`。


**【2026-12-13 已修复】**按修法 (a)：把「宿主可停留旧代」写成契约。`auradsp_engine.h`（`auradsp_process_geometry` 之后新增契约段）、`geometry_snapshot.h`（`claim_geometry_reset`：宿主停留旧代期间绑定 pending 代的重置每块原样放回）、`engine_chain.cpp`（步骤 5 与后果）、`engine_internal.h`（`reset_channel_state` 的 `target_generation=0` 语义）四处注释成文；`geometry_atomic_test.cpp` 新增 `TestHostMayStayOnOldGenerationDefersPendingBoundReset`（旧代 1000 块不消费、不丢失；采纳新代那一块消费且只消费一次）。Windows 与 Linux 均 178 checks / 0 failures（基线 175）。反向核对：把 `claim_geometry_reset` 改成「非当前代直接丢弃」后 3 条断言变红、退出码 1，还原后转绿。修法 (b)（非几何重置不分代立即消费）属行为变更，未做。

- 位置：`engine/geometry_snapshot.h:109-122`
- 类别：并发与RT
- 证据：claim 先 exchange 取走请求，若 claimed≠active 再 CAS 放回；放回窗口内控制侧写入更新代 reset 时 CAS 失败、旧 claimed 被丢弃（注释称有意不覆盖新 reset）。若宿主此后长期以 expected=旧代 process（不激活新代），旧代的 reset 永不执行、RT 状态不清。缺的证据：宿主是否保证新代请求后必然激活新代。
- 影响：特定宿主序列下拓扑状态残留。
- 建议：确认宿主契约后或在注释/头文件写明，或 claim 改为只在匹配时取走（CAS 循环）。
- 需裁定：否

## 覆盖清单

- 审过文件：34 个，11914 行，逐文件通读全文：
  - engine/ 根（11）：auradsp_engine.cpp/.h/.def/.map、engine_internal.h、engine_param_table.h、geometry_snapshot.h、debug_log.h、auradsp_gcc_shim.h、auradsp_msvc_shim.h、core_sources.cmake
  - engine/cmake/（1）：auradsp_engine_core.cmake
  - engine/chain/（7）：channel_map.h、speaker_layout.h、engine_audiofile.cpp、engine_chain.cpp、engine_convolver.cpp、engine_probe.cpp、engine_viz.cpp
  - engine/dsp/（15）：dsp_bassmono.cpp、dsp_dyneq.cpp、dsp_exciter.cpp、dsp_filter.cpp、dsp_gate.cpp、dsp_haas.cpp、dsp_lookahead_limiter.h、dsp_loudness.cpp、dsp_mc_liveprog.cpp/.h、dsp_mc_reverb.cpp、dsp_oversample.h、dsp_psycho.cpp、dsp_shelf.cpp、dsp_spatial.cpp
- 跳过：无生成文件在本分区（auradsp_engine.map 虽为脚本产物已通读并与 .def/头文件做集合比对）；engine/legacy、engine/plugins、engine/platform 不在本分区，涉及处仅标注存疑并写明缺的证据。
- 计数：高 3 / 中 13 / 低 8，共 24 条（ENG-13 为已知 R-02 备查）。
