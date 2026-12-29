# 新增改动审查：engine/ + core/（8987dd44..62c4c6f7）

> **附录订正（2026-12-22，RV22-MISC-04）**：本文汇总表/摘要计数曾于 2026-12-21/22 随修复进度原地改写（非附录标注），与「dated 记录原文不动」口径不符；现行汇总反映改写时点状态，原始结论见 git 历史（`d43c1fc3` 版）。正文条目下方的带日期标注为合规附录。今后状态变化只追加标注、不改汇总原文。

- 范围：53 文件（dsp/plugins/chain/legacy/desktop），HEAD `62c4c6f7`，只读审查。
- 方法：三分区并行逐文件 diff + 上下文（part-dsp / part-legacy-chain /
part-plugins-core 三份原始报告同目录，本文去重合并、统一编号 RV18-ENG-*；
每条证据以原始报告为准）。整合方另行实证：APO 生成器 `--check` rc=0、
`gen_param_contract.py` 再生 fixture 零 diff（参数表/APO 布局/fixture 三方同轮
再生口径成立）、`.def`/`.map` 导出集 69 符号逐一相等、APO 参数块版本三方同为 21。
- 计数：**新发现 38 条（高 1 / 中 14 / 低 23）**。RT 铁律总评：新增 RT 代码
无分配/无锁/无系统调用；问题集中在 spatial 新功能正确性、控制↔RT 握手残余、
参数校验不对称与测试注册/断言强度。

## 1. 既有报告复核（近2日改动全面代码审查-2026-12-18，engine/core 范围）

| 项 | 结论 | 证据 |
|---|---|---|
| H-1 ASIO bandpack 丢失（声称已修） | **真修**（本条范围） | loader 表已加 `comp.bandpack` 走字符串通道，56 值与引擎要求一致，`smoke_asio_string_params` 23 项 PASS。残余盲区见 RV18-ENG-14/15 |
| H-2 HRIR staging 竞争（声称已修） | **真修**（单控制线程前提） | inflight 原子握手时序闭合、提前返回全清标志。残余见 RV18-ENG-04/26 |
| H-3 控制直写 RT 状态（声称已修） | **真修** | late/motion 改请求位、RT 块首消费。残余见 RV18-ENG-09 |
| M-1 APO 生成物漂移 | **真修** | `--check` rc=0，417 数值槽；param fixture 再生零 diff |
| M-3 Linux 导出集 66→69 | **真修** |.def/.map 69 符号相等，smoke 已钉 69 |
| M-8 HRIR 提交无消费者（声称已修） | **真修**（有音频块时） | `process_impl` 块首无条件 drain。停流残余见 RV18-ENG-07 |
| M-4 deesser 槽21 遥测截断 | **已修** | Dart 窗口 22；APO telemetry v9 尾部 `stageChLevelsDeesser[8]`（offset 1912、size 1944），既有偏移不变；host/读者/测试同步 |
| M-6 comp.timeconstant 死参 | **已修** | App 面退役 `21f5bafb`；清单槽 11 retired + capacity v22 `6d24fc2a`；引擎行删除 `e5f5b072`（count/偏移不变） |
| M-16 VST2 deactivate 取消 | **已修** | deactivate 取消保持 active+return（:563-570）；unload wasActive 补 PROCESS_END（:433-448）；activate 取消恢复 wasActive（:520-528）；`smoke_vst2_cancel_contract` 锁住 |
| L-1/L-2/L-3/L-4/L-5/L-6/L-9 | **全部仍开** | scHpf 硬门阶跃、bin_freq 回退旧口径、每样本 sqrt+log、CompressorCommit 不拒 NaN、测试门无界自旋、注释双缓冲、BUG-S02 环绕回填——现行号见 part-legacy-chain §1 |
| L-7 槽位注释矛盾 | **半修** | stage_ch 注释已改，stage_levels 仍矛盾；扩大面见 RV18-ENG-30 |
| L-8 deesser 阈值/掩码 | **部分已修** | deesser.channels 已落地（APO v20 起）；阈值仍硬编码，stereo 掩码不生效见 RV18-ENG-25 |
| L-22 双重卫士/体积哨兵 | **仍开** | 矩阵路径实际三扫；spat_late_buf 128KiB 无 static_assert |
| 测试缺口 #20 Linux 注册 | **仍开且扩大** | 见 RV18-ENG-16 |

## 2. 高危

### RV18-ENG-01spatial late FDN 无音频输入，是直流发生器

- 位置：`engine/dsp/spatial/spatial_late.cpp:37-84`，调用方 `dsp_spatial.cpp:432-437,683-688`。
- 证据：`spatial_late_process(h, ctx, &lateL, &lateR)` 无输入样本；反馈每样本注入常数
`fb = H·y*0.5*0.70 + ctx.in_gain`（:76，in_gain=send*0.25）。整合方读源码复核属实。
仿真静音输入 send=1：左耳稳态 DC≈1.32。`smoke_spatial` 尾窗能量断言被常数注入骗过。
- 影响：late_send>0 即叠加与节目无关的大幅直流/隆隆声，开关砰声，无混响效果。
- 建议：加输入样本参数 `fb += in_gain*input`；补静音输入恒零 + 冲激尾衰减断言。

## 3. 中危

### RV18-ENG-02新增 custom float setter 不拒 NaN，污染 RT 状态不可自愈
`engine_param_table.h:306-390` headpitch/headroll/distance/late_send/motion_speed
只有钳制、NaN 原样存入，与通用路径 isfinite 拒绝契约不一致。motion_speed=NaN 相位
永久粘 NaN；headpitch=NaN 污染 pinna 状态；head=NaN 触发 `spat_read_delay` 的
`(int)NaN` UB。建议五处统一 isfinite 拒绝。

### RV18-ENG-03comp.bandpack 的 strtod 越过 bytes 边界读
`engine_param_table.h:1085-1143`（:1099）：不补 NUL 直接 strtod，可读界外字节拼末值
并照常接受；尾随 NUL 后垃圾被接受；bytes 无上限；locale 小数点敏感。现行 ASIO 传
NUL 结尾暂不可达，属 ABI 契约层越界读。建议有界拷贝补 NUL 或 from_chars。

### RV18-ENG-04hrtf_load/clear/info 不持 ctrl_mutex，与 destroy 并发 UAF
`spatial_hrtf_import.cpp:109-175` 全程无锁；destroy 靠 ctrl_mutex 等在途控制调用后
释放 handle，load 在途时 destroy 直接 delete、load 继续写已释放内存；双控制线程
并发 load 交错写 staging；load/clear 顺序语义可丢。建议三函数持 ctrl_mutex。

### RV18-ENG-05HRIR tap 幅度无上限/无归一化
`spatial_hrtf_import.cpp:125-138` 只验有限性；tap=1e30 合法通过致输出 Inf/NaN 全静音，
未归一化测量数据（tap≈10）即 +20dB 过载，两侧皆无幅度校验。建议归一化或拒绝超阈。

### RV18-ENG-06双耳高度声道不进 dry/monoSend，mix=0 完全丢失
`dsp_spatial.cpp:636-652` dry 分发无 tfl/tfr（wet 有）；mix<1 高度源只按 mix 出现。
确认既有报告「高度层 mix=0 待核实」成立。建议 dry 各 0.707 折入、monoSend 各 0.5。

### RV18-ENG-07停流时 HRIR load/clear 永不 drain（M-8 残余）
`auradsp_engine.cpp:415-433` 早退路径在 commit 前返回；暂停态导入返回 OK 但 info
恒 0、二次导入恒 E_STATE，与 M-8 原症状相同、触发面缩小为「无音频块」。
建议无 RT 在途时同步 drain 或头文件明示 + UI 以 info 回读为准。

### RV18-ENG-08三集选集 rtSet 陈旧窗口，EQ/chain 在途集可被改写
`multimodalEQ.c:362-385,475-483`、`jdspController.c:947-963`：RT 载入 active 后、
写 rtSet 前被抢占，控制侧连发两次更新第二次可选中 RT 正在读的集（系数/顺序撕裂）。
发布守卫只延后发布不阻止写入；测试门架在 rt_store 之后结构上测不到，P-090/P-091
验收不完整。建议 RT 先发布在途标记再载入复核，或单次原子快照；测试门前移一档。

### RV18-ENG-09front_state_reset 消费晚于双耳处理；旁路/门控路径不消费；store(0) 可吞请求位
`auradsp_engine.cpp:630-631` 双耳先 spatial 后立体声链，kResetSpatLate/Motion 清理
恒晚一块；旁路/静音门控/下混失败不消费、位累积；`engine_chain.cpp:452`
`store(0,relaxed)` 可吞并发 fetch_or 的位。建议上提到 process_impl 块首统一消费。

### RV18-ENG-10limiter 前瞻 T1 可被 enable 切换绕过，env/prev 未清
`engine_chain.cpp:1621-1655`：la_active 只在 limiter 启用时更新，disable→enable
不清延迟线，旧样本重放 1.5ms（T1 缺陷换触发开关）；上升沿清理漏 env/la_env/prev。
建议 enable 关时置 la_active=false，清理补三项。

### RV18-ENG-11检波包络存 scHpf 衰减后 dB，切换 scHpf 后恢复被 attack/release 绑架
`dynamic.c:294-305` 及各调用点：oldBuf 存衰减值，关 scHpf 后低频包络以 attack
速度爬回（最长 0.5s 欠触发），开则以 release 多触发。建议包络存真实电平、
衰减只作用于读数，或 scHpf 变更时校正 oldBuf。

### RV18-ENG-12VST2 activate 取消路径状态谎报（M-16 同族；后续已修）
`vst2_instance.cpp` 原在已激活实例再 activate 时泵任务被取消，插件仍在 processing
却置 `m_active=false`；此后 deactivate 早退、unload 跳 PROCESS_END 直接 DESTROY、
重试 activate 不发停序列——DPF/Carla 断言触发面。
后续：取消分支恢复 `wasActive`（`:520-528`），`deactivate` 取消保持 active+return
（`:563-570`），`unload` 在 wasActive 时补停序列（`:433-448`）；
`smoke_vst2_cancel_contract` 已锁住三处不变量。

### RV18-ENG-13扫描宿主绕过 AURA_PLUGIN_DEEP_SCAN=inproc 退出口径
`plugin_scanner.cpp:546-556` ensureScanClient 恒 start(true)，不读
deepScanHostEnabled()；用户显式 inproc 后深扫/预检仍拉起扫描宿主，旧注释已不符。
建议 64 位传开关值 + 补契约 smoke。

### RV18-ENG-14ASIO 字符串参数集不完整：6 个参数从不进载荷静默失效
`audio_isolate_asio.dart:55-92` 只发 graph.order + bandpack；eq.curve、arbmag.string、
liveprog.code、liveprogmc.code、convolver.ir.path、ddc.load 在虚拟 ASIO 下恒跑默认
无提示。值含 `;`/`=` 与载荷格式冲突、liveprog.code 超参数块上限，不能简单加表：
须先裁定支持面做编码，装不下的 UI 明示；smoke 契约扩为「引擎字符串集 ⊆ loader 表
∪ 显式排除清单」。

### RV18-ENG-15CMake 测试注册两端不对称扩大（#20 续）
Windows 有 Linux 无：multimodal_eq_iir_set、chain_order_race、
dsp_boundary_hrtf_staging_handshake、plugin_control_async_applied/outcome 等；
POSIX 泵/HRIR 握手/链序/IIR 三集的 Linux 分支无 ctest 覆盖。建议可移植用例两端
同注册 + 差集契约 smoke。

## 4. 低危

- **RV18-ENG-16** dyneq shelf alpha 钳零致 a2=1 临界稳定极点，冲激不衰减（dsp_dyneq.cpp:56-75）。钳 S 合法域。 **【2026-12-21 复核已完成 · 批 F 防御档：搁架 S 钳回合法域（Jury 稳定）】**
- **RV18-ENG-17** RT 预算尖峰：commit 块首整表重采样（每 tap 一次除法）、late reset 清 32K、逐样本 sinf/expf、HRIR 卷积 2048 MAC/样本。无铁律违规，小块长易 xrun。 **【2026-12-24 已修复 · 批 F 结构档：P-124 空间音效 RT 预算收敛（linear_tap 步长预计算、late reset 只清有效延迟长度、rollTilt/airA/airG/全通长度/HRIR taps 块首外提、HRIR 卷积拆不回绕+回绕两段）；实测 ch2 HRIR 164.8→96.0us、ch8 HRIR 210.1→135.6us；smoke_spatial / smoke_spatial_binaural / smoke_front_state_reset / smoke_channel_switch_reset + dsp_boundary 17/17 PASS；提交 3b20d78f】**
- **RV18-ENG-18** deesser stereo 忽略 channels 掩码（与 gate 口径一致，属新参数口径问题）；stereo 只写 env[0]。 **【2026-12-29 复核已完成】** 已修：deesser stereo 掩码（提交 `dde973262`）。
- **RV18-ENG-19** hrtf_info 三元组非原子快照可读混合值；inflight 卡死无自愈出口。 **【2026-12-21 复核已完成 · 批 F 防御档：hrtf_info 原子三元组 + inflight 自愈出口】**
- **RV18-ENG-20** enable/掩码 hook 同值重写也清状态，预设/会话回放无谓瞬态（param_table:62-102；通用 setter 不比旧值）。 **【2026-12-21 复核已完成 · 批 F 防御档：同值 enable/掩码重写不请求 RT 重置】**
- **RV18-ENG-21** channels.layout/spatial.output 立即生效与几何代际绑定不一致，切换瞬间口径混跑。 **【2026-12-29 复核已完成】** 已修：layout/output 纳入几何代际与块边界切换（提交 `dd7ea592f`、`7124d99b`）。
- **RV18-ENG-22** spatial_math 纯函数非有限输入不设防：clampf NaN 透传、wrap(Inf) 死循环、read_delay 无钳制即 (int) 转换。 **【2026-12-21 复核已完成 · 批 F 防御档：spatial_math 非有限设防（clampf/wrap/read_delay）】**
- **RV18-ENG-23** RT 热路径 band 映射三处重复算 + comp_bin_freq 每次除法，MB tf=3 逐样本约 6.1M 次/秒（8ch 48k）；Commit 时可缓存查表。 **【2026-12-24 已修复 · 批 F 结构档：P-122 bandIndex 查表（提交 4fed7136）】**
- **RV18-ENG-24** 5.1.2 单一真相未贯通：仅 spatial 认 TFL/TFR，bassmono/mc_reverb 仍按 BL/BR 处理高度对（期望语义未登记）；kChMaskTFL/TFR=bit8/9 与 8 位掩码体系冲突且无引用。 **【2026-12-29 复核已完成】** 已修：引擎拒绝 `channels.layout=1`（提交 `8f384dbac`）。
- **RV18-ENG-25** 槽遥测文档失真：22/23/30/31 per-channel 列实际承载 GR 对，头文件仍称预留恒 -120（engine_viz.cpp:261-368、auradsp_engine.h:145,185）。 **【2026-12-21 复核已完成 · 批 F 文档档：auradsp_engine.h 槽遥测注释更正（GR 对/单值 GR）】**
- **RV18-ENG-26** front gate reset 不清 gate_ag_* 自动增益状态，与拓扑复位口径不一致。 **【2026-12-21 复核已完成 · 批 F 防御档：front gate reset 一并清 gate_ag_*】**
- **RV18-ENG-27** shelf gain=0 恒处理扩大 NaN 粘滞面：插件一块 Inf/NaN 污染 z1/z2 后永不自愈。建议块末有限性检查清零。 **【2026-12-21 复核已完成 · 批 F 防御档：shelf 块末非有限状态清零】**
- **RV18-ENG-28** convolver 刷新路径忽略 -3，ir_ready 元数据仍称就绪（jdspController.c:588-594；现唯一调用方 benchmark）。 **【2026-12-24 已修复 · 批 F 行为档：刷新路径返回 convRc（提交 4fed7136）】**
- **RV18-ENG-29** CompressorDisable 控制线程直写 comp_gr_band[7] 与 RT 数据竞争（dynamic.c:2422-2426；实际后果限 GR 读数混合）。 **【2026-12-21 复核已完成 · 批 F 防御档：CompressorDisable 不再跨线程写 GR 计量（P-108）】**
- **RV18-ENG-30** PATCHES 登记核对 4 条：P-097..P-100/P-103 核心代码无 [PATCHED-AuraDSP] 标记（尤其 comp_bin_freq 公式无锚点）；P-095/096/097/101 正文已被后续推翻未标 superseded；P-101..P-105 非 legacy 条目混入 legacy 登记册；反向核对残余（格式/实现细节）。详见 part-legacy-chain §3。 **【2026-12-29 复核已完成】** 已修：PATCHES 反向核对收尾（提交 `152ffd2d8`、`819d91991`）。
  - **2026-12-28 残余闭合**：`PATCHES.md` 头部「收录口径」按 128 条「位置」全量复核重写（纯非 legacy 20 条；订正 P-103 误列、补漏 P-030／P-035／P-124／P-125）；`comp_bin_freq` 补 P-098／P-099 代码锚点并移出 G6 豁免表，P-100 的豁免理由订正为「实现已被 P-118 取代、无存留代码可锚」；P-095／P-097／P-100 补 superseded 附注。
- **RV18-ENG-31** ASIO 契约 smoke 抽取面仍可被动态 id 绕过（strMirror.entries/插值 id 盲视）。 **【2026-12-29 复核已完成】** 已修：ASIO smoke 负向检查禁动态 `strMirror` 访问（提交 `4fed7136f`）。
- **RV18-ENG-32** ensureScanClient 复用判据与 alive() 初态矛盾，锁内析构最长阻塞 ~2.5s；析构未显式关停扫描宿主。 **【2026-12-29 复核已完成】** 已修：`ensureScanClient` 复用与显式关停（提交 `4fed7136f`）。
- **RV18-ENG-33** 新测试断言强度：applied 首段竞态自证、outcome 未测取消/迟到两态（注释声称三态）。 **【2026-12-29 复核已完成】** 已修：applied/outcome 断言补齐（提交 `4fed7136f`）。
- **RV18-ENG-34** chain_order_race/iir_set 只证在途集未改写、不证新集被采纳；POSIX 等待空转可能误报。 **【2026-12-29 复核已完成】** 已修：race 采纳断言补齐（提交 `4fed7136f`）。
- **RV18-ENG-35** APO 版本史注释停在 v7 而值已 21（三方值一致、布局自洽）；生成器打印 used 少报 192B。 **【2026-12-21 复核已完成 · 批 F 文档档：APO 版本摘要补 v8..v21；used 打印含 192B 尾段】**
- **RV18-ENG-36** 注释陈旧小集：loader「49 段」实 56、Dart「50 个 band 键」、CMake pump 注释、scanner 注释、outcome 头注释。 **【2026-12-21 复核已完成 · 批 F 文档档：loader「49 段」→ 56 段（其余注释小集未逐条核）】** **【2026-12-29 复核已完成】** 已修：Dart「50 个 band 键」注释改 56（提交 `9d780222b`）。
- **RV18-ENG-37** module_pump 毒化清空时 packaged_task broken_promise 报 Threw 而非 CancelledBeforeStart（保守方向，语义与注释不符，未来按「未执行可恢复」分支会误判）。 **【2026-12-29 复核已完成】** 已修：`broken_promise` 判 `CancelledBeforeStart`（提交 `4fed7136f`）。
- **RV18-ENG-38** APO OwnerDestroy 最坏总等待 9s 注释只提两段（audiodg 拆卸时延可接受，补注释）。 **【2026-12-21 复核已完成 · 批 F 文档档：OwnerDestroy 最坏等待注释补全】**

## 5. 已审无发现面（摘要）

VST2 永不真卸载纪律保持（abandon 全路径）；module_pump 三态 CAS 仲裁完整；
bypassApplied 语义无迟到窗口；core_sources 三端同步无 platform 源混入；
chain 双链前置同序、槽采样一致；band 索引/数组下标全有界；参数层 NaN/范围
校验完整（残余在 custom setter 与导出 API）；probe 192k 门与失败回收正确；
convolver -3 goto 前提逐条成立。详见三份原始报告各自「无发现」节。
