# 新增改动审查：app/（8987dd44..62c4c6f7）

> **附录订正（2026-12-22，RV22-MISC-04）**：本文汇总表/摘要计数曾于 2026-12-21/22 随修复进度原地改写（非附录标注），与「dated 记录原文不动」口径不符；现行汇总反映改写时点状态，原始结论见 git 历史（`d43c1fc3` 版）。正文条目下方的带日期标注为合规附录。今后状态变化只追加标注、不改汇总原文。

基线 HEAD `62c4c6f7`，范围 `app/` 185 文件。先读既有报告
`docs/30-审查/近2日改动全面代码审查-2026-12-18.md`，以下新发现均避开其已登记项。
计数：**高 1 / 中 10 / 低 31**。

## 既有报告已修项复核（app 范围高/中）

| 项 | 结论 | 证据 |
|---|---|---|
| B-1/B-2 | 非缺陷订正成立 | Dart 允许命名后位置实参，报告已实证 |
| H-1 ASIO bandpack | 真修 | Dart 发 `comp.bandpack=`（audio_isolate_asio.dart:70），loader 字符串表含之（AuraAsioEngineLoader.h:250-252） |
| M-1 APO 生成物漂移 | 真修 | `gen_apo_param_layout.py --check` rc=0，417 数值槽 |
| M-2 E1 计数 | 部分 | 两处已改 56（e1_onmessage_split_test.dart:157,207）；但 `hrtfStatus` 仍无行为测试（test 全文零命中） |
| M-5 多段回读 | 真修 | state_events.dart:1991-2020 补 9 键回读+clamp，param_readback_comp_test 覆盖 |
| M-7 HRIR 路径/大小 | 部分 | 词法路径拒绝与 4MiB 上限已落地（hrtf_profile.dart:272-313）；symlink 逃逸、manifest 无上限等残余见 RV18-APP-22 |
| M-18 gate/filter 文案 | 真修 | 三语 gateHint/filterHint/gateHintSidechain 已按 filter→deesser→gate 改写 |
| M-19/M-20/M-21（报告列仍开） | **真修** | MB 曲线按选中段/权重 -1；传输曲线 mix 改线性幅度域（compressor_ui_contract.dart:78-104）；七段滑块已有本地化标签 |
| M-22/M-23/M-24/M-25（报告列仍开） | **已修（M-22 部分）** | M-22 加 Android 分频态显式退出（平台门控保留，按 audioMode 放开待产品裁定）；M-23 空间 outgain/autogain 入 OutputGainFrame 卡末；M-24 全屏焦点/行号目标；M-25 库对话框 dirty 可变 |
| L-30/L-32（报告列仍开） | 已修 | `0 Hz` 为有意口径；头部端口已用 `_lastPort` 同步（残余见 RV18-APP-19） |

M-3/M-8/M-9/M-10/M-11/M-16 及 H-2/H-3 的修复点不在 app/ 内，未在本分区复核。

## 高

### RV18-APP-01 OpenTrack UDP 姿态字段顺序解析错误
**【2026-12-22 复核已完成 · 当前 head_tracker.dart 已按 x/y/z/yaw/pitch/roll 读取（48B: 24/32/40；24B: 12/16/20）并做有限值/角度钳制】**
- 位置：`lib/engine/head_tracker.dart:7-15,159-183`；测试 `test/head_tracker_test.dart:21-84`
- 证据：注释与解析都按 `(yaw,pitch,roll,x,y,z)` 读 offset 0/8/16（48B）或 0/4/8（24B）；OpenTrack UDP 实际顺序为 `x,y,z,yaw,pitch,roll`，旋转 offset 应为 24/32/40（float64）或 12/16/20（float32）。测试把错误顺序写死，自证。
- 影响：真实 OpenTrack 输入时平移量（cm）被当旋转量（度）；只输出旋转的 tracker 完全无响应。6DoF 头追核心功能失效。
- 建议：按真实布局修正 offset 与注释；测试改真实布局并加 translation 非零用例。

## 中

### RV18-APP-02 Android systemFx 新 comp 参数只进签名、DP 桥不消费
**【2026-12-29 复核已完成】** 已修：Android `SystemFxBridge` 已消费 `compAttack`/`compRelease`/`compKnee`（当前 Kotlin 读取三键；见 `state_audio_android.dart` 快照）。
- 位置：`lib/core/state/state_audio_android.dart:128-135,888-897`；`SystemFxBridge.kt:190-214`
- 证据：快照/签名新增 knee/mix/attack/release/scHpf，Kotlin 仍只读 threshold/ratio/timeconstant，attack 硬编码 20ms、knee 6dB。（2026-12-21：compTimeconstant 已从签名/快照退役，Kotlin release 缺失固定回退 0.14s，见 `21f5bafb`）
- 影响：systemFx 下改这些参数触发同步却不改变处理，UI 与系统处理静默分叉。
- 建议：桥改读新参数；无对应能力的 mix/scHpf 显式豁免并说明；加 Dart→Kotlin 契约测试。

### RV18-APP-03 HRIR 导入乐观状态在引擎拒绝/APO 时不回滚
**【2026-12-22 复核已完成 · 以 hrtfStatus 成功为提交点；f11d279b 补导入代际与 pending 上传代际】**
- 位置：`lib/core/state/state_effects.dart:411-437`；`lib/engine/audio_isolate.dart:2172-2212`；`state_events.dart:766-778`
- 证据：先持久化并置 count/name/path、开 spatialHrtf，不等 hrtfStatus；error 只设 hrtfError 不回滚；失败 catch 只清 count。replay 每次 force 重传坏 profile 反复报错。
- 影响：UI 显示已导入、实际无 profile 或仍旧 profile；坏 profile 重启复活。
- 建议：以 hrtfStatus 成功为提交点，error 回滚或区分「已保存未生效」；APO 模式禁用/明示。

### RV18-APP-04 replaySessionToEngine 中 await HRIR 恢复引入并发交错
**【2026-12-22 复核已完成 · replaySessionToEngine 已有代际 token，await 后复验；f11d279b 同区加固】**
- 位置：`lib/core/state/state_session.dart:272-273,361,618`
- 证据：spatial 段中间 await restore，调用方 fire-and-forget 无代际/互斥；`_isReplayingSession` 单 bool 并发时先结束者置 false；await 窗口内 clear/import 会被旧 profile 复活，编辑 autosave 被吞无补存。
- 建议：replay 代际 token，await 后复验；或 HRIR 恢复移出关键段串行化。

### RV18-APP-05 HeadTracker 并发 start 失败回调误关已开启头追
**【2026-12-29 复核已完成】** 已修：`HeadTracker` 增加 `_generation` 代际，旧 start 失败不再关闭后发成功实例（`head_tracker.dart:27,52,62`）。
- 位置：`lib/core/state/state_effects.dart:338-352,490-521`
- 证据：bind pending/failed 时改端口不重启/不重试；start 回调 `!ok` 无条件关 spatialHeadTrack，不校验代际，先发者被 supersede 返回 false 会关掉后发者已成功的头追。
- 建议：回调带启动代际；pending/failed 态端口变更也重启。

### RV18-APP-06 3D 环绕逆时针时声场图完全冻结
**【2026-12-29 复核已完成】** 已修：`motionSpeed != 0` 门控、时长取 `abs()`、yaw 带符号（`spatial_stage_view.dart:80-97`）。
- 位置：`lib/features/effects/spatial_stage_view.dart:76-88,216`；`spatial_card.dart:306-320`
- 证据：`_syncOrbit`/`showOrbit` 要求 `motionSpeed > 0`，负速 stop+归零；新增逆时针按钮正是置负速，状态行显示 -30°/s 图却不动。速度 0 时 chip 仍显示顺时针已选。
- 建议：以 `!= 0` 门控、时长 abs()、yaw 带符号；补负速测试。

### RV18-APP-07 经典模式频带权重编辑入口被删，零权重不可见不可修
**【2026-12-29 复核已完成】** 已闭合：owner 2026-12-24 裁定取消逐段权重入口；2026-12-27 F-04 进一步取消逐段权重功能（提交 `18d857e00`）。
**【2026-12-21 复核已完成】** 批 E18 已删孤儿 comp_band_editor / compEffectiveRatio。
- 位置：`lib/features/effects/comp_card.dart:179-231`；`effects_page.dart`（comp_band_editor 成孤儿）
- 证据：compGains 仍是真实引擎参数，但 lib 无 UI 调用 setCompGain（仅 param_schema setter）；全零警告/恢复按钮与对应测试一并删除，l10n 键成死键。出厂预设 All Effects Off 的 gain1..7 全 0，从该预设单独开压缩器经典模式静默无衰减。
- 建议：恢复权重编辑或零权重警告+恢复；或经典模式规范化权重并明示；删孤儿文件/死键。

### RV18-APP-08 MB 段频率滑块线性刻度，低段不可调
**【2026-12-29 复核已完成】** 已修：`comp.freq1..7` 的 ParamSpec 已补 `unit: 'Hz'`（`param_schema.dart:1885-1937`）。
- 位置：`comp_card.dart:327-332`；`param_schema.dart:1815-1875`；`effects_page.dart:336-339`
- 证据：compFreqs unit 为空，ValueSlider 不走对数；95Hz 在轨道前 0.4%，拖 1px 跳约 60Hz；数值编辑标题显示 `Frequency ()`。
- 建议：spec 补 unit Hz 或 ParamSlider 加 logScale 透传。

### RV18-APP-09 撤销通知被同文去重吞掉，过期撤销可覆盖后续编辑
**【2026-12-29 复核已完成】** 已修：带 `onAction` 的通知绕过去重，撤销回调判 `mounted`（`state.dart:1910-1922`、`find_replace_bar.dart:258-267`）。
- 位置：`lib/features/liveprog/find_replace_bar.dart:249-258`；`liveprog_page.dart:1223-1236`；`lib/core/state.dart:1745-1762`
- 证据：postNotice 以 (level|text) 10 秒去重，不考虑 onAction；两次同文替换第二次撤销被丢，剩下的撤销指向第一次 prevValue。撤销闭包不校验当前文本；查找栏关闭后回调还会对已释放 State 调 _performSearch（setState/disposed controller）。
- 影响：一次撤销回退两次编辑、覆盖新编辑或抛 FlutterError。
- 建议：带 onAction 的通知绕过去重；撤销前校验快照；回调判 mounted。

### RV18-APP-10 Android 守护进程 pm 巡检连续失败 3 次自杀，读线程封顶制造超时
- 位置：`android/daemon/src/com/auradsp/watch/PackageWatch.java:21,78-104`；`WatchDaemon.java:146,170,182-196`
- 证据：FAILURE_LIMIT=3，60s 一轮约 3 分钟即 stopAllAndExit；读线程 64KiB 封顶停读不排空，pm 输出超限时管道填满必然超时计失败。重装后 60s 内新 App ping 被旧守护按 uid 拒绝且无重试。
- 影响：包管理器短暂不可用即杀 root 守护、后台效果静默停止；重装后立即启用 root 模式失败一次。
- 建议：放宽上限或与客户端活跃度挂钩；封顶后继续排空；ping 被拒短暂重试 spawn。

### RV18-APP-11 自动声道档选 7.1 静默切手动 8 声道
**【2026-12-29 复核已完成】** 已修：5.1.2 布局整体移除，自动档不再静默切手动（`d0d8dae2`；见 `residual-recheck-2026-12-24.md`）。
- 位置：`lib/features/settings/settings_audio_tab.dart:421-441`；`state_core.dart:1571-1584`
- 证据：布局控件只看 effectiveChannelCount==8；自动档点击调用 setChannelsLayout(1) 内部 setManualChannelsCount(8)，静默改模式；存量手动值恰为 8 时又保留自动档，与 setChannelsCountMode(0) 清布局口径不一致。
- 建议：布局仅手动 8 时出现，或选择前明示将锁定手动；统一自动档布局保留口径。

## 低

- **RV18-APP-12** 延迟徽标自动探针并发启动且部分状态永不重试：`lib/ui/widgets.dart:796-845`，每徽标独立 400ms 触发，绕开模型串行队列；probing 相撞/measured 变假/onRefresh 变非空不重排。建议收敛模型侧串行队列。 **【2026-12-21 复核已完成 · 批 E6 模型侧串行队列 + 徽标相撞/失败重排】**
- **RV18-APP-13** 新增控件绕过 44dp 与选中语义：`comp_card.dart:84-110,243-252,382-410,546-575`、`dyneq_card.dart:121-175` 裸用 SegmentedButton/ChoiceChip/InkWell，solo/mute/方向选中态读屏不可感知。建议套 AuraTouchTarget 并补 Semantics。 **【2026-12-21 复核已完成 · 批 E7 AuraTouchTarget + Semantics(selected)】**
- **RV18-APP-14** comp 声道路由行日语窄屏溢出：`comp_card.dart:375-410` 标题无 Flexible+Spacer+SegmentedButton，ja 合计超 360dp 卡内宽；模式行大字号、dyneq 页签 ja+1.6 字号同理。建议 Flexible+ellipsis 或 LabeledChoiceRow。 **【2026-12-21 复核已完成 · 批 E8 标题 Flexible + ellipsis】**
- **RV18-APP-15** dyneq 图表点选只看 x 距离、节点与曲线不重合：`dyneq_card.dart:542-575,821`，架型节点悬在曲线上方、关闭时节点仍在 gain 处。建议节点取曲线值或去图表点选。 **【2026-12-21 复核已完成 · 批 E9 二维命中（节点画在 (freq, gain)）】**
- **RV18-APP-16** HRIR 移除按钮未受 busy 门控：`spatial_card.dart:152-162`，导入中清除会被导入完成复活。建议同门控或代次校验。
  **【2026-12-22 已修复 · f11d279b 导入代际隔离：清除/新导入/dispose 作废旧续体，pending 绑定 uploadGen】**
- **RV18-APP-17** 输入增益旋钮删可见复位后只剩双击：`input_card.dart:140-205`，键盘/读屏无复位路径。建议恢复复位钮或 Semantics 自定义动作。 **【2026-12-21 复核已完成 · 批 E9 输入增益可见复位钮（双击保留）】**
- **RV18-APP-18** comp 选中段折叠高级区后不可见、曲线静默换口径：`comp_card.dart:20,115-119,145-162`，曲线按选中（甚至 mute）段绘制无段号。建议标注段号或折叠回落宽带。
- **RV18-APP-19** comp 输出增益与自动补偿拆开且不在卡末：`comp_card.dart:138-141,164-172`，与 M-23 同类新违例。建议合并 OutputGainFrame 置卡末或登记例外。
- **RV18-APP-20** 声场图标题无截断、矩阵文案矛盾：`spatial_stage_view.dart:147-158,270-282,420-422`，title 无 maxWidth 被裁；矩阵写 FL/FR only 与卡提示不一致；C 源染环绕色。 **【2026-12-21 复核已完成 · 批 E8 标题 maxWidth/ellipsis、矩阵文案对齐、C 源独立色】**
- **RV18-APP-21** 头部端口外部变更覆盖正在编辑内容：`spatial_card.dart:409-421`，didUpdateWidget 无条件写 controller 不查焦点，无效输入失焦静默回滚。建议聚焦跳过同步、无效给提示。 **【2026-12-21 复核已完成 · 批 E10 聚焦时跳过端口同步 + 无效输入提示】**
- **RV18-APP-22** HRIR 解析残余：`hrtf_profile.dart:68,83-86,143-151,272-290`，symlink 逃逸、manifest 全量读无上限、name 类型裸 TypeError、右声道更长静默截断、零帧接受、rate/NaN 不校验。建议逐项封口。 **【2026-12-21 复核已完成 · 批 D12 symlink/根内校验、NaN/采样率/name 兜底】** **【2026-12-22 补充复核：目录导入已封口；`hrtf_profile.bin` restore 仍整文件读，计划见《APP中优先级修复计划-2026-12-22》】** **【2026-12-22 已修恢复路径：67fff63f restore 前 length 上限 + 采样率/NaN/Inf/角度校验；pending 期间不恢复旧档】**
- **RV18-APP-23** 关闭 autoRestore 后会话仍被 autosave/dispose 写回：`state_session.dart:181-219,716-730`、`state.dart:2508-2517`，clear 形同虚设。建议统一 gate 或改文案口径。
- **RV18-APP-24** ResourceLibrary fallback 全候选目录当只读源扫描：`resource_library.dart:409-428`、`resource_locator.dart:21-68`，同物理目录重复条目、用户目录被锁。建议只取首个未登记候选、canonical 去重。
- **RV18-APP-25** 预设身份扫描可误删/覆盖非预设 JSON：`presets.dart:234-248,454-475`，只按顶层 name 匹配，delete 删全部匹配、save 覆盖第一个。建议要求 preset 形态/schema。 **【2026-12-21 复核已完成 · 批 D9 预设形态判定（name + 非空 params）】**
- **RV18-APP-26** 预设 apply 坏值实际部分应用：`presets.dart:578-760`，节级 catch 前已应用不回滚，与「整节跳过」注释不符。建议整节先校验或改提示。 **【2026-12-21 复核已完成 · 批 D10 节级失败回滚（含标量 Q 同步）】**
- **RV18-APP-27** session layout 一致性与 quarantine 失败路径：`session_memory.dart:168-196,226-228`，layout=1 不校验 count/mode；隔离 rename 失败被吞后默认 save 可覆盖未来版本原件。建议归一+失败抑制 save。 **【2026-12-21 复核已完成 · 批 D11 会话隔离失败时抑制启动默认保存】**
- **RV18-APP-28** MilkDrop 内置引用可越根且同名分类被历史预设劫持：`milkdrop_preset.dart:370-435`，`builtin:../` 不拒绝；任意分类同名 cosmic_warp 被解析到内置。建议规范化校验在根内、历史迁移只限裸 id。 **【2026-12-21 复核已完成 · 批 D18（越根部分）：`builtin:` 越根引用不解析；同名劫持迁移语义另列裁定】**
- **RV18-APP-29** Android 模式探测并发乱序回写：`settings_audio_tab.dart:552-612`、`state_audio_android.dart:957-968`，无代际守卫。建议代际号只采纳最新。 **【2026-12-21 复核已完成 · 批 D14 Android 模式探测代际守卫】**
- **RV18-APP-30** 频响声道下拉触摸高退化约 28dp：`chain_spectrum_analyzer.dart:1505-1610`，isDense 无 touchTargetAtLeast，VB 标签只剩 Tooltip。建议 minHeight 抬升+可见标签。 **【2026-12-21 复核已完成 · 批 E8 下拉容器触屏最小高度】**
- **RV18-APP-31** EqualizerAPO 开关触屏图标贴顶错位：`equalizer_apo_dialog.dart:155-179`，容器撑 44dp 后 Row 贴顶。建议恢复 alignment center。
- **RV18-APP-32** ASIO 重新检测无条件提示已重发：`hardware_io_asio.dart:285-318`，模型 void 且可能提前返回。建议返回派发结果按实提示。 **【2026-12-21 复核已完成 · 批 E10 recheckAsioVirtualChannels 返回是否派发，UI 按实提示】**
- **RV18-APP-33** 页面滚动录制漏记回顶部且共用 key：`lib/ui/chrome.dart:163-180`，offset 0 不记录、所有 PageScaffold 同 key page.scroll。建议记录 0 并纳页面标识。 **【2026-12-21 复核已完成 · 批 E11 滚动录制 key 含 pageId、offset 0 也记录】**
- **RV18-APP-34** Windows runner 环境变量超长未校验：`windows/runner/main.cpp:24-36`，≥128 时缓冲未定义仍构造 wstring；非法互斥名静默绕过单实例。建议长度+字符集校验、CreateMutex 失败显式处理。 **【2026-12-21 复核已完成 · 批 D19 runner 标记长度/字符集校验 + CreateMutexW 失败显式处理】**
- **RV18-APP-35** 测试假绿/覆盖删除一组：Android MB 门控测试断言恒真（comp_card_test.dart:53-65）；SES-4 chainOrder 规范化用例被删（config_and_presets_test）；出厂预设 repro 自引用（zz_gen_factory_presets.dart:534,547,591）；ASIO bandpack 只数个数（asio_params_payload_size_test.dart:113-115）；param_contract 对 56 段参数整组过滤、setter→引擎 id 无覆盖（param_contract_test.dart:300,1220,1226,1608）。
- **RV18-APP-36** l10n 新增 11 死键含口径错误文案：compChannelMode、compQuickHintMultiband（称 knee 全局与现状矛盾）等零引用，全仓未使用键 104 个无门禁。建议删/接线并加未使用键断言。
- **RV18-APP-37** 卫生项：compEffectiveRatio 与 comp_band_editor.dart 孤儿；spatialStageWrapDeg 对 Infinity 无限循环；_compBandPack 不查 finite；viz_hub grCompBands 每帧新 List 恒通知重建；clearHrtfProfile 删文件失败静默吞、resetConfig 不清 HRIR 资源；HeadTracker recenter 后旧 pending pose 仍派发、改端口清 offset 跳变、只绑 loopback 文案未说明。 **【2026-12-21 复核已完成 · 批 D17 合集（七项卫生点）】**

## 覆盖说明

四面并行逐 diff：core/engine、effects、shell/visualizer/liveprog/settings/plugins/ui、android/windows/assets/l10n/test。资产核实：defaults+13 出厂预设 270 叶键一致、数值在 spec 范围；l10n 三语 1670 键集/占位符一致、gen 无陈旧；Android proto/dex 与源码一致。未运行构建/测试（静态审查+只读 --check）。
