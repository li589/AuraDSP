# APP2 阶段二逐项复查（features/，163 条）

> **2026-12-24 注**：F-12 已把 input 卡改名「输入级 / Input Stage / 入力ステージ」；文中「输入门控」为当时旧称，原文保留。

基线 ~/workspace/AuraDSP feature/linux（登记基线 f40a7451）。对抗式复查：先假设误报、回源码找反证（调用方/守卫/编译条件/既有测试）。重定级口径：高=崩/UAF/数据错/安全可利用/音频链错误/发行物损坏；中=特定条件运行时错误、安全面、门禁假绿、维护陷阱；低=卫生/文案/死代码。

## 逐条结论

| ID | 结论 | 新定级 | 需裁定 | 工作量 | 测试接缝 | 一句理由 |
|---|---|---|---|---|---|---|
| APP2-01 | 确认 | 中 | 是 | M | 现有可钉 | DDC 无系数虚构曲线、convolver 无谱虚构轮廓与固定系数、loudness/crossfeed/tube 固定轮廓均在 compute 内且多级未计入，标题仍为「最终频响」、估算分级只看延迟（chain/chain_spectrum_analyzer.dart:1106、1131、1184、1430） |
| APP2-02 | 确认 | 中 | 否 | M | 现有可钉 | build 内同步 ensure+compute、onHover setState 整卡、父级 ListenableBuilder 全页重建，无缓存（chain/chain_spectrum_analyzer.dart:1317、1600；chain_page.dart:110） |
| APP2-03 | 确认 | 中 | 否 | S | 现有可钉 | VDC 缓存只按路径命中不含采样率，空结果因 isNotEmpty 条件每次重读文件（chain/chain_spectrum_analyzer.dart:888、893） |
| APP2-04 | 确认 | 低 | 否 | M | 现有可钉 | controlId 为空时 traceId 退回本地化 label 且注释自认兜底，带 id 时 ValueKey(traceId) 同 param 多实例无后缀（effects_page.dart:363、368） |
| APP2-05 | 确认 | 中 | 否 | S | 现有可钉 | 声道有自愈而 VB 总线 value=_selectedVbBus 无校验，总线集按 mask/edition 收缩时可不在 items 中（chain/chain_spectrum_analyzer.dart:1309、1329、1529） |
| APP2-06 | 确认 | 中 | 否 | S | 现有可钉 | 极值初值恒 0 含入范围，探针 hoverDb 由光标 y 反算且圆点画在光标处而非曲线（chain/chain_spectrum_analyzer.dart:1261、1914、1934） |
| APP2-07 | 确认 | 中 | 否 | S | 现有可钉 | shelf alpha 开方项 q 未钳制、EEL 注释 Q 直通，大 Q/负 Q 可 NaN 污染曲线；_wrapDeg 无穷挂死子项被 spatial 参数 clamp 中和（chain/chain_spectrum_analyzer.dart:125、165、591、275） |
| APP2-08 | 确认 | 中 | 否 | M | 现有可钉 | calc_biquad 按对象名去重、L/R 后缀判声道且 all 双套全量叠加、preamp 取首匹配、三分频零除可 NaN（chain/chain_spectrum_analyzer.dart:529、638、644、689） |
| APP2-09 | 确认 | 低 | 否 | M | 现有可钉 | 科幻面板与频响卡多处中文硬编码、PluginInsertStage.labelOf 返回中文，未走 l10n（chain/chain_scifi_flow_panel.dart:198、427；core/plugins/plugin_models.dart:389） |
| APP2-10 | 确认 | 中 | 否 | S | 现有可钉 | AnimatedBuilder 以脉冲动画驱动且 builder 内含 InteractiveViewer 与全节点树，展开即逐帧全量 build，展开时不查可见性（chain/chain_scifi_flow_panel.dart:107、314、366） |
| APP2-11 | 确认 | 低 | 否 | S | 现有可钉 | Limiter 描述写死 1.5ms 前瞻而 limiter.lookahead 默认关；计数与 Input Gate 重复子项不成立（输入门控与 gate 级为不同级、计数恰为除端点外节点数）（chain/chain_scifi_flow_panel.dart:128、497、597；core/param_schema.dart:1568） |
| APP2-12 | 确认 | 中 | 否 | S | 现有可钉 | 弹框期间第二请求被防重入忽略、结束后无条件 clear 清掉新请求，findScannedPlugin 为 null 时静默（plugins_page.dart:70、94、97） |
| APP2-13 | 确认 | 低 | 否 | S | 现有可钉 | 生命周期 else 分支含 detached 也重启轮询、搜索框仅 initState 同步、文件头仍写双插槽而 kMaxSlots=4（plugins_page.dart:5、58、131；core/plugins/plugin_manager.dart:54） |
| APP2-14 | 确认 | 中 | 是 | S | 现有可钉 | 旁路时节点画在 0dB 而 _hitTestNode 用真实增益，视觉与命中错位且可拖隐形节点（interactive_eq.dart:844、1263） |
| APP2-15 | 确认 | 中 | 否 | S | 现有可钉 | 画布有 onPanEnd 无 onPanCancel、Q 旋钮无 onVerticalDragCancel，命中返回首个 16px 内节点而非最近（interactive_eq.dart:511、818、846） |
| APP2-16 | 确认 | 低 | 否 | S | 现有可钉 | NaN 增益误判预设匹配、log(q) 未防非正、插值 gains[idx+1] 可越界、stripW clamp 上下界可倒置、紧凑下拉 value 未自愈且状态层直赋 eqBandsCount 无钳制（interactive_eq.dart:367、577、745、1321、208；core/state/state_events.dart:885） |
| APP2-17 | 确认 | 低 | 否 | M | 现有可钉 | painter shouldRepaint 恒 true、160 采样点与渐变每 paint 新建、Listenable.merge 每 build 新建（interactive_eq.dart:692、1194、1383） |
| APP2-18 | 确认 | 中 | 否 | S | 现有可钉 | 编译点击即标 clean、异常被 swallow 无通知且靠 5 秒 fallback 松开、500ms 防抖静默吞点击（liveprog_page.dart:579、584、595、599） |
| APP2-19 | 确认 | 中 | 是 | M | 现有可钉 | draft 为空时切目标与 initState 均回落已应用代码/模板，空草稿不可表示（liveprog_page.dart:153、285） |
| APP2-20 | 确认 | 低 | 否 | S | 现有可钉 | 全屏与底层共用同一 FocusNode/Controller 且快捷键只绑底层编辑器、全屏无 Ctrl+F/Ctrl+Enter/Tab；焦点断言子项被既有测试中和（双 TextField 无异常）（liveprog_page.dart:896、1472、1523；test/liveprog_editor_fixes_test.dart:479） |
| APP2-21 | 确认 | 低 | 否 | S | 现有可钉 | 丢弃确认只看非模板不比对已应用/已保存、另存直写非原子；库选脚本无确认子项不成立（弹窗内 dirty 时有确认）（liveprog_page.dart:640、791；liveprog/library/liveprog_library_dialog.dart:289） |
| APP2-22 | 确认 | 低 | 否 | M | 现有可钉 | 每键 lint+滑块解析+substring/split 算行列、build 内 split 全文数行、模型每次 notify 重算错误行（liveprog_page.dart:328、376、1317） |
| APP2-23 | 确认 | 低 | 是 | S | 现有可钉 | 编译胶囊第二行直显引擎 err 原文，与通知层 localizeEngineError 脱敏口径不一致且无豁免注释（liveprog_page.dart:89、1003；notice_host.dart:84） |
| APP2-24 | 确认 | 中 | 是 | S | 需新建 | 面板不监听 model 靠手动 reload、selected 只按名字匹配致同名出厂/用户双高亮、保存同名只查用户组（preset_sheet.dart:93、200、334） |
| APP2-25 | 确认 | 低 | 否 | S | 需新建 | messenger 为 null 时直接 return 不消费不排重试，积压只能等下次事件且逐条 4 秒呈现（notice_host.dart:50、114、133） |
| APP2-26 | 确认 | 低 | 否 | S | 现有可钉 | 纠偏排队捕获旧 target 且新 target 被 _pageSyncQueued 吞掉，回调无条件写回 _page/visiblePage 可覆盖帧间切页（shell.dart:188、194、216） |
| APP2-27 | 确认 | 低 | 否 | S | 现有可钉 | _pageAt 按下标 switch 且 default 落 visualizer、底栏写死 pages[0..3]、设置/预设打开无防重入（shell.dart:204、717、459、1238） |
| APP2-28 | 确认 | 低 | 否 | S | 需新建 | _StateHint 无 error 分支落入 stateIdle，与 _Hero 的 error 分支矛盾（home_page.dart:171、660） |
| APP2-29 | 确认 | 低 | 否 | S | 现有可钉 | 多处 initState 绑 model 且无 didUpdateWidget（home_page.dart:39、notice_host.dart:33），仅 _SpectrumCard 迁移（home_page.dart:384）；生产单例（main.dart:250）不触发，属潜伏不一致 |
| APP2-30 | 误报 | - | 否 | S | 现有可钉 | 生产 _notifyUi 为 microtask 合并非同步唤醒（state.dart:1804），且 setGraphOrder 入口规范化（state_chain.dart:108）后本地序经 _onModelChanged 重同步（chain_order_card.dart:72），无现行背离 |
| APP2-31 | 误报 | - | 否 | S | 现有可钉 | effectsCategory 不持久化、仅下拉写入已知值（state.dart:1183、effects_page.dart:207），未知值时 AuraDropdown 自愈到首项 front 与内容回落一致（ui/chrome.dart:1513、effects_page.dart:218），未知卡 id 无数据入口 |
| APP2-32 | 确认 | 低 | 否 | S | 现有可钉 | _cat 魔法数 0-4 与 default 静默落音频页（settings_page.dart:62、89），文件头仍称四类实际五类（settings_page.dart:4、86） |
| APP2-33 | 确认 | 低 | 否 | M | 需新建 | grep 测试目录无 shelf 异常 Q、pan cancel、probeTimeout、空草稿、全屏焦点等覆盖，chain_spectrum_analyzer_test.dart:130 仅测 vbBusMask 固定值非总线集收缩 |
| APP2-34 | 确认 | 中 | 否 | S | 现有可钉 | 三段共用 defaultValue/重置写死 2.0/120.0（dyneq_card.dart:318、348），与真值 B1=20/120、B2=10/100 不符（state_models.dart:205），ValueSlider 以此判 isCustom（effects_page.dart:304） |
| APP2-35 | 确认 | 中 | 是 | S | 现有可钉 | 卡片/setter attack 下限 0.1、midFreq 上限 8000（dyneq_card.dart:54、149），ParamSpec 为 1.0/5000（param_schema.dart:940、1049）且 spec write 会钳制（param_schema.dart:89） |
| APP2-36 | 确认 | 中 | 否 | S | 现有可钉 | 预设 chip 以当前布局子集 targetMask 整掩码覆盖（channel_routing_selector.dart:253、359），2ch 点「全部」清掉 bit2-7，isCurrent 亦全掩码相等（:356） |
| APP2-37 | 确认 | 中 | 否 | S | 现有可钉 | shelf 路由行按 vizChannelCount 渲染（bass_shaping_card.dart:112），同卡 bassmono 已明示须用 effectiveChannelCount（:201）；toggle 异或保留掩码位（:174），窄写仅无镜像值时成立 |
| APP2-38 | 确认 | 中 | 否 | S | 现有可钉 | optionLabels 以 'HQ' 测宽（exciter_card.dart:42），实际徽标为图标+'2x HQ Oversampling'（gain_reduction_meter.dart:546），LabeledChoiceRow 单行判定低估约 90px（cards_common.dart:265、295） |
| APP2-39 | 确认 | 低 | 是 | S | 现有可钉 | 控件按负 dB 判读（gain_reduction_meter.dart:446），引擎 gr_db 为正幅度（engine/dsp/dsp_gate.cpp:127），且全仓无调用方，属错误死代码无现行用户影响 |
| APP2-40 | 确认 | 中 | 是 | S | 现有可钉 | 拖动以 freeFrequency 门控频率（comp_band_editor.dart:190），双击无门控同时重置频率与增益（:211），freeFrequency 默认关（comp_card.dart:21） |
| APP2-41 | 确认 | 中 | 是 | S | 现有可钉 | 预检只数有效点、坏点原样下发（arbmag_card.dart:70、98），parseArbmagNodes 不滤越界（:255），引擎仅查有限性与节点数、999dB 可通过（engine/engine_param_table.h:620） |
| APP2-42 | 确认 | 中 | 否 | M | 需新建 | 模型值变化即整段覆盖编辑框、不查脏状态（arbmag_card.dart:36），与注释宣称相反；导入同步读上限 8MB（arbmag_card.dart:114、resource_gate.dart:50） |
| APP2-43 | 确认 | 低 | 否 | S | 需新建 | 两控件 initState 绑 listenable/model 无 didUpdateWidget（gain_reduction_meter.dart:47、comp_card.dart:428）；单例下不触发且 setState 有 mounted 守卫（comp_card.dart:552），降为潜伏泄漏 |
| APP2-44 | 确认 | 低 | 否 | S | 需新建 | 峰值保持/衰减按帧计数（gain_reduction_meter.dart:41、80），不可见停 ticker 后无可见性监听重启（:60、70），恢复可见可停在旧峰值 |
| APP2-45 | 确认 | 低 | 否 | S | 现有可钉 | _onModelChanged 与 _updateTarget 末尾双 setState（comp_card.dart:466、552），电平监听逐个触发含 graphOrder split 解析（:483） |
| APP2-46 | 误报 | - | 否 | S | 现有可钉 | vizChannelCount 全部来源经 _normCh/effectiveChannelCount 归桶 2/4/6/8（state_audio_modes.dart:460、state.dart:1213），奇数流宽进不了这五处归一化（input_card.dart:75 等），虚构声道不可达 |
| APP2-47 | 确认 | 低 | 否 | M | 现有可钉 | 未知枚举静默冒充合法项（compressor_ui_contract.dart:27、crossfeed_card.dart:74、eq_card.dart:53），部分事件入口未钳制（state_events.dart:466、887），reverb Off 徽标仍 success 绿（reverb_card.dart:124） |
| APP2-48 | 确认 | 低 | 否 | S | 现有可钉 | 时长除法无零守卫（convolver_card.dart:85），deviceRate 在 info 到达但设备率为 0 时如实回 0（state.dart:171），convPeak NaN 时 log 得 NaN（convolver_card.dart:142） |
| APP2-49 | 确认 | 低 | 否 | S | 现有可钉 | +∞ 时读数显 -∞（input_card.dart:654）、LED _norm 归零（:723），与 isClip 红灯矛盾（:653）；刻度尺 spaceBetween 与 52px LED 标度无公式对应（:617） |
| APP2-50 | 确认 | 低 | 否 | M | 现有可钉 | 硬编码英文成片属实，如 ACOUSTIC CAVITY MODEL（cards_common.dart:1445）、VIRTUAL 5.0 SOUNDSTAGE（spatial_card.dart:250）、AGC ON/OFF 摘要（eq_card.dart:56），属文案卫生降为低 |
| APP2-51 | 确认 | 低 | 否 | S | 现有可钉 | ParamSlider 发 uiControl(param.id)（cards_common.dart:69），ValueSlider 又发 uiControl(label)（effects_page.dart:386），DebugTrace 无去重（debug_trace.dart:285） |
| APP2-52 | 确认 | 低 | 否 | S | 无 | 无状态 Stateful 与不可达 !isAvail 分支属实（pair_route_selector.dart:8、86、reverb_card.dart:4），input 残留订阅 inputMeterOutL/R（input_card.dart:479）；但 typedef _BassShapingCard 实际被用（effects_page.dart:82）该子项不成立 |
| APP2-53 | 确认 | 低 | 是 | M | 需新建 | GR painter shouldRepaint 漏 maxDb（gain_reduction_meter.dart:335），dyneq 曲线不入 shelf Q/threshold（dyneq_card.dart:400），comp 曲线 clamp 到 +6dB 超出 y 标度且无 clip（comp_card.dart:672、700） |
| APP2-54 | 确认 | 低 | 否 | S | 需新建 | 旋钮仅 GestureDetector 双击+竖拖、无 Semantics 与 onVerticalDragCancel（input_card.dart:139），且为 inputGain 唯一 UI 入口（input_card.dart:25） |
| APP2-55 | 确认 | 低 | 否 | S | 现有可钉 | labels 写死 8 个按 curated 长度索引 labels[i] 无断言（reverb_card.dart:22、88、state.dart:107）；但 headAzim 关闭跟踪仍可手动调属设计，引擎恒消费（engine/dsp/dsp_spatial.cpp:10），该半条不成立 |
| APP2-56 | 确认 | 中 | 否 | S | 现有可钉 | 监听不比对文本、纯选区变化也重搜并回写选区，守卫只挡自身同步环（liveprog/find_replace_bar.dart:56,77-83,130-151） |
| APP2-57 | 确认 | 中 | 否 | M | 需新建 | 收敛只做绝对路径字符串前缀、无符号链接解析，递归枚举默认跟随链接，删/改名可落库外（liveprog/liveprog_library.dart:93,130,162-177） |
| APP2-58 | 确认 | 高 | 否 | M | 现有可钉 | 操作符规整先按 // 切分后才护字符串、等号对齐只数 = 个数，字符串内容可被静默改写（liveprog/eel_editor_support.dart:313-322,380-425） |
| APP2-59 | 确认 | 中 | 是 | S | 现有可钉 | 任一侧空 id 即仅比 path 且现有测试钉死双向通配，槽内空 id 时同包多行同亮（plugins/plugins_list.dart:106-109,284-300） |
| APP2-60 | 确认 | 中 | 否 | S | 需新建 | 错误分支要求 err 非空，st<0 且 err 为空（乃至初始 st=0）落入绿色编译成功文案（liveprog/console/liveprog_console_panel.dart:54-57,156-167） |
| APP2-61 | 确认 | 中 | 否 | S | 现有可钉 | 不区分大小写时以 toLowerCase 偏移索引原文且匹配长用 query.length，长度变化字符后错位（liveprog/find_replace_bar.dart:98-107） |
| APP2-62 | 确认 | 低 | 否 | S | 现有可钉 | $ 展开子项被反证（Dart replaceAll 不解析 $1，eel_editor_support.dart:324-325），但 replaceAll 后选区恒置 0、替换含查找词会重命中（liveprog/find_replace_bar.dart:199,216-221） |
| APP2-63 | 确认 | 中 | 否 | M | 需新建 | listDirAsync 只是 Future 回调仍在 UI isolate，逐文件 gateCheck 整读至 1MB 仅判放行（liveprog/liveprog_library.dart:40-50,117-153） |
| APP2-64 | 确认 | 中 | 否 | S | 现有可钉 | renamePath 不校验扩展名且忽略旧文件删除返回值仍报成功，改名后可从列表消失或新旧并存（liveprog/liveprog_library.dart:185-202） |
| APP2-65 | 确认 | 低 | 否 | S | 需新建 | 加载为 null、重命名/删除失败均无提示，重命名控制器不 dispose，多处 await 后未查 mounted（liveprog/library/liveprog_library_dialog.dart:319-372,404-410） |
| APP2-66 | 确认 | 中 | 否 | S | 现有可钉 | save 目标目录不存在静默回退本地库且不做收敛，名称校验漏保留名/尾随点，大写扩展名存成双扩展（liveprog/liveprog_library.dart:209-218；liveprog/library/liveprog_library_dialog.dart:251-277） |
| APP2-67 | 确认 | 高 | 否 | S | 需新建 | 枚举索引与写回完全不计 minVal，min≠0 时显示与下发引擎值整体错位一格（liveprog/sliders/liveprog_sliders_panel.dart:643-646,703-706） |
| APP2-68 | 确认 | 中 | 否 | S | 需新建 | 步长吸附以 0 为锚不以 minVal 为锚，解析器可产 Infinity 且面板未校验有限性即 round/clamp（liveprog/sliders/liveprog_sliders_panel.dart:731-735,778-784） |
| APP2-69 | 确认 | 中 | 是 | M | 现有可钉 | 引擎/解析器支持 slider1..64，但大纲正则只认 1-8、模板写 1..8、linter 注释称查越界实无此项且高亮只认 spl[01]（liveprog/code_outline_panel.dart:59；liveprog/liveprog_library.dart:228；liveprog/eel_editor_support.dart:25-28,93,602-650） |
| APP2-70 | 确认 | 低 | 否 | S | 现有可钉 | 大纲只跳过以 // 或 /* 开头的行，块注释续行假符号入选而 //slider 真声明被跳过（liveprog/code_outline_panel.dart:57-64） |
| APP2-71 | 确认 | 中 | 否 | L | 需新建 | 整包打平为单个 ListView 行且 Column 内 for 急切构建全部子项，大包懒构建与回收失效（plugins/plugins_list.dart:248-262,457-459） |
| APP2-72 | 确认 | 中 | 否 | S | 需新建 | 列表与 Hero 名称 Text 均无 Flexible/ellipsis，长名加角标时 Row 溢出（plugins/plugins_list.dart:822-833；plugins/plugins_hero.dart:759-761） |
| APP2-73 | 确认 | 中 | 是 | S | 需新建 | noRoute 时 A/B 与声道条仍以 group=-1 展示，阶段下拉与 APO 三动作未纳入 locked/isBusy 门控且 manager 无兜底（plugins/plugins_hero.dart:466-477,704-734,887-921） |
| APP2-74 | 确认 | 中 | 否 | M | 需新建 | 行 build 同步 stat、失效目录打开按钮仍启用、每次勾选立即 onRescan 且 scan 无防抖，混合态全选点击变全清（plugins/plugin_scan_dirs_section.dart:79-88,145-160,214-226） |
| APP2-75 | 确认 | 低 | 否 | M | 需新建 | 控制台/Hero/列表/脚本库多处完整英文文案硬编码未走 l10n（liveprog/console/liveprog_console_panel.dart:148-170；plugins/plugins_hero.dart:28,280,928-931；plugins/plugins_list.dart:1027） |
| APP2-76 | 确认 | 低 | 是 | M | 需新建 | isZh 二分使 ja 回落英文，分类/搜索/展开/滚动为 static 跨实例共享且展开集只增（liveprog/eel_manual_panel.dart:32-37,170-173,192,346-395） |
| APP2-77 | 确认 | 低 | 否 | S | 现有可钉 | 无 didUpdateWidget 迁移监听与高亮，现调用方 _code 为 late final 不触发但契约脆弱（liveprog/find_replace_bar.dart:52-75；liveprog_page.dart:111） |
| APP2-78 | 确认 | 低 | 否 | S | 需新建 | _checkDirsAsync 无 await 同步跑完 existsSync、加载指示来不及渲染，目录列表未去重（liveprog/library/liveprog_library_dialog.dart:143-150,198-221） |
| APP2-79 | 确认 | 低 | 是 | M | 需新建 | 复位逐个下发触发多次通知/重载，post.gain 用裸字符串 id，通道页恒 8 声道（liveprog/sliders/liveprog_sliders_panel.dart:124-160,391,524-535） |
| APP2-80 | 确认 | 低 | 否 | S | 现有可钉 | addPiece 逐字符调 _matchKindAt 线性扫描命中表，大脚本多命中时 buildTextSpan 近 O(n×m)（liveprog/eel_editor_support.dart:78-86,155-175） |
| APP2-81 | 确认 | 低 | 否 | M | 现有可钉 | compute 逐逻辑行 TextPainter layout 且文本一变缓存即失效，widthFor 钳位 90 后大行号加错误图标可溢出（liveprog/line_number_gutter.dart:38-84,128-145） |
| APP2-82 | 确认 | 低 | 否 | S | 无 | bundle 的 collapsed 参数被丢弃、slots 分支内三元恒定、listAll 生产无调用、未测耗时显 0ms、APO 对话框重复重算（plugins/plugins_list.dart:356-365；plugins/plugins_slots.dart:109-143；liveprog/console/liveprog_console_panel.dart:95） |
| APP2-83 | 确认 | 低 | 否 | M | 现有可钉 | 现有测试只钉通配正例与查找正例，未见混合 id 多行同亮、选区劫持、格式化字符串、枚举 min 偏移、改扩展名与符号链接收敛用例（plugins/plugins_list.dart:106-109；liveprog/find_replace_bar.dart:77-138） |
| APP2-84 | 确认 | 中 | 否 | S | 现有可钉 | 离线 sink 回落 '' 显「跟随默认」(sections.dart:231-234)，存量虚拟 sink 不在可选集(244-245)却被 linuxEffectiveOutputSink 原样返回(state_audio_linux.dart:39-42)且 isolate 按配置直开(audio_isolate.dart:3428)，反馈环被 UI 掩盖 |
| APP2-85 | 确认 | 中 | 否 | S | 需新建 | 四 chip onTap 均 async 无禁用(hardware_drivers.dart:720,738,846,862)，状态层 installVaioDriver 等亦无在途守卫(state_audio_pipeline.dart:1115,1606)，连点并发提权脚本 |
| APP2-86 | 确认 | 中 | 是 | S | 现有可钉 | 两 chip 单点即执行(settings_system_tab.dart:61-72)，SessionMemory.clear() 返回 bool(session_memory.dart:465)被忽略无条件报成功，resetConfig 连带清会话(state.dart:2258) |
| APP2-87 | 确认 | 中 | 否 | S | 现有可钉 | GestureDetector 无 onHorizontalDragCancel(settings_test_tab.dart:64-78)，取消时 _seeking 永不复位(372-383)进度冻结，dragEnd 用 build 捕获 v(77) |
| APP2-88 | 确认 | 中 | 否 | S | 现有可钉 | 注释明言已附加后禁用(sections.dart:1045-1047)，代码 onTap 仅 isApoOperating 时为 null(1056-1058)，setApoCompositeMode 无守卫(state_audio_pipeline.dart:1724) |
| APP2-89 | 确认 | 低 | 否 | S | 现有可钉 | as int? 强转在(hardware_drivers.dart:557,559)，但仓内生产者以 %d/%lu 产 int(AsioBridge.cpp:862)，当前不可达，仅类型漂移维护陷阱故降低 |
| APP2-90 | 确认 | 中 | 否 | M | 现有可钉 | ASIO 总闸顺序调两 setter(hardware_io_asio.dart:47-48)，各自 applyPipelineChain+落盘(state_audio_pipeline.dart:713-726)，中间组合被真实拆建；声道档同型(settings_audio_tab.dart:361-362) |
| APP2-91 | 误报 | - | 否 | S | 现有可钉 | 归一全覆盖：启动 normalize(state.dart:1868)、会话回放 normalize(session_memory.dart:200)，linux 档集仅 virtual/driver(audio_modes.dart:96)，残留 system 必归 virtual，仅两处注释过时 |
| APP2-92 | 确认 | 低 | 否 | S | 现有可钉 | locale 直读 config 无归一(state.dart:1918)、sampleRate 直读(config.dart:233)可落档外无高亮(settings_appearance_tab.dart:95、settings_audio_tab.dart:209)；channelsCount 子项已被归一(state.dart:1866)不成立 |
| APP2-93 | 确认 | 低 | 否 | S | 现有可钉 | _icons 固定 5 个(sections.dart:17-23)而循环按 labels.length 索引 _icons[i]（39,76），无断言，唯一调用方传 5 个故仅维护陷阱 |
| APP2-94 | 确认 | 低 | 否 | S | 现有可钉 | 两面板在 ListenableBuilder 前捕获快照(hardware_io_output.dart:287-296、hardware_drivers.dart:389-398)，内层重建用旧值，靠祖先全页重建掩盖 |
| APP2-95 | 确认 | 低 | 否 | S | 现有可钉 | fmtResyncs/phaseResyncs/paramsFailed 内部键名直显(hardware_io_output.dart:438,445,450)，Mono/Stereo 硬编码(hardware_io_input.dart:276-277)，均无 l10n-ignore |
| APP2-96 | 确认 | 低 | 是 | S | 现有可钉 | initState 无条件 requestEngineValues(hardware_drivers.dart:176-178)而块默认折叠(172)，展开又请求一次(190) |
| APP2-97 | 确认 | 低 | 否 | S | 现有可钉 | widget 直写 model.config.rootlessExclusiveNoticeSeen 再借 persistRoutingChange 落盘(settings_audio_tab.dart:598-599)，绕过 model setter 口径 |
| APP2-98 | 确认 | 低 | 否 | S | 现有可钉 | 钳制说明分支在 settings_audio_tab.dart:398-409，grep channelCountClampedDesc 于 test/ 无命中，仅 model 层数值有测 |
| APP2-99 | 误报 | - | 否 | S | 现有可钉 | 说明框为模态 showDialog 且 barrierDismissible:false(settings_audio_tab.dart:590-595)，barrier 挡住磁贴无法连点叠加；Shizuku chip 重复拉起仅琐碎重复 |
| APP2-100 | 确认 | 低 | 否 | S | 现有可钉 | clamp(0,bands.length-1) 在判空前(style_cyber_grid.dart:106、style_pulse_orb.dart:94)，空表必抛；但生产 spectrum 恒 32 带(viz_hub.dart:330-331,144)不可达，降为潜伏低 |
| APP2-101 | 确认 | 低 | 否 | S | 现有可钉 | 守卫 >=16 却读 bands[28] (style_pulse_orb.dart:76-79 等三处)，但生产 barCount 钉死 32/64(visualizer_types.dart:402)不可达，契约潜伏降低 |
| APP2-102 | 确认 | 中 | 否 | S | 现有可钉 | _flow 单调累积(style_tornado.dart:328)，hue 用 clamp 而非取模(575-583)，约一分钟后 _flow*0.025>1 全部粒子恒 LUT 末端峰值色 |
| APP2-103 | 确认 | 中 | 否 | S | 现有可钉 | StaticGridPainter _gridPaint 未设 stroke(visualizer_static_grid.dart:24)默认 fill，drawCircle×4(140-143)画成实心盘，内联版明确设 stroke(style_goniometer.dart:62-64) |
| APP2-104 | 确认 | 中 | 否 | S | 现有可钉 | bands/sensitivity 已上游清洗(viz_hub.dart:144、visualizer_types.dart:381)，但电平 _num 不查有限性(viz_hub.dart:123-124)，NaN 电平毒化 Waveform _smoothedAmp 永不恢复(waveform_synthesizer.dart:85-96) |
| APP2-105 | 确认 | 中 | 是 | M | 现有可钉 | CAVA _framerate=60 写死(cava_feature_engine.dart:19)、Peak hold 16 帧按 60fps 标定(peak_physics_engine.dart:22)，实际 spectrum 默认 20fps(config.dart:26)逐调用步进，物理慢约 3 倍 |
| APP2-106 | 确认 | 中 | 是 | M | 现有可钉 | bands 已在 viewport 过 CAVA sensitivity(visualizer_viewport.dart:650-653)，dispatcher 又给 gpu/tornado/milkdrop 二次传 sensitivity(visualizer_painter_dispatcher.dart:90,143,171)，其余风格只吃一次 |
| APP2-107 | 确认 | 中 | 否 | S | 现有可钉 | 三频索引写死至 28(style_pulse_orb.dart:76-79、waveform_synthesizer.dart:101-118)，64 段档下 treble 实取中频，barCount 两档见 visualizer_types.dart:402 |
| APP2-108 | 确认 | 中 | 否 | S | 现有可钉 | 旧代次 finally 无条件 _loading=null、catch 无条件 _failed=true(visualizer_sprite_atlas.dart:132-136)，release 后新代次可被清标记/永久毒化(102-108) |
| APP2-109 | 确认 | 中 | 是 | M | 现有可钉 | 图集非 Listenable 无就绪通知(visualizer_sprite_atlas.dart:60-92)，Fluid 无图集直接 return 不画底色(style_fluid.dart:919-921)且无 backdrop(visualizer_viewport.dart:606-611)，失败永久 |
| APP2-110 | 确认 | 中 | 是 | M | 现有可钉 | ensureCompiled 见 failed 永不重试(gpu_shader_service.dart:97-99)，shaderFor 失败改状态不 notify(72-85)，_shaderCache 从不 dispose(49)，isReady 与按需编译口径矛盾(51-55) |
| APP2-111 | 确认 | 中 | 否 | S | 现有可钉 | bloom 合法上限 1.0（core/visualizer_types.dart:404）时 alpha=1.05 未钳制，styles/style_fluid.dart:1044-1046 withValues 触发 debug 断言、release 靠 toARGB32 饱和 |
| APP2-112 | 确认 | 中 | 否 | S | 需新建 | 三画笔非 TimeAware（views/visualizer_viewport.dart:702 mainTime=null），包装层 shouldRepaint 只比身份（:113-117），每 build 新 Listenable.merge 不触发 markNeedsPaint（Flutter RenderCustomPaint 仅 shouldRepaint/监听通知），实际靠 10Hz ambienceTime（:501-508）顺带重绘 |
| APP2-113 | 确认 | 低 | 是 | S | 现有可钉 | animationTime 仅声明/构造/setter（styles/style_cyber_grid.dart:13,50,72），paint 全文不读；但时间轴仅有声时运行（views/visualizer_stage.dart:134-160）且地形随 bands 变，故为死字段+帧率口径问题而非静音空转 |
| APP2-114 | 确认 | 低 | 否 | M | 现有可钉 | _cutoffs 写后无人读、_eqWeights 恒 1、_framerate 恒 60（controllers/cava_feature_engine.dart:19,97-118,147-154），configure 每 build 重算（views/visualizer_viewport.dart:648），nr=1 时积分式冻结（:175-176），processedBands 外泄内部表（:31,201） |
| APP2-115 | 确认 | 低 | 否 | S | 现有可钉 | targetBands 无校验、负数 List.filled 抛错（controllers/peak_physics_engine.dart:29-46,68），gravity/decay 靠内部 clamp/max 兜底无文档（:74-75），update 返回 peaks 视图而非 renderedBands（:116）；生产 barCount 仅 32/64（core/visualizer_types.dart:402）故仅 API 面 |
| APP2-116 | 确认 | 低 | 否 | S | 现有可钉 | _phase 回收减 1e7 非 2π 整数倍（controllers/waveform_synthesizer.dart:137），与同文件注释论证（:126-132）及 fillPcm 的 2π·1e6 回收（:62）口径不一致，fillPcm 左右共用 yRaw 为双单声道（:51-58） |
| APP2-117 | 确认 | 中 | 否 | S | 现有可钉 | 螺旋模式每帧新建 Paint+3 次 Color.lerp（styles/style_milkdrop.dart:302-340），且既有守卫只扫 paint 方法体（test/visualizer_painter_guard_test.dart:116-135）、辅助方法绕过属门禁假绿，resize 时 32 阶 Shader 整套重建（style_milkdrop.dart:141-161,173-188） |
| APP2-118 | 误报 | - | 否 | S | 现有可钉 | 时间源是固定 33ms/0.032 步进定时器而非 vsync（views/visualizer_stage.dart:130-137），高刷下 dt 不会 <0.004、NaN 时间亦不可达，_consumeDelta 边界（styles/style_fluid.dart:350-362）在生产路径被中和 |
| APP2-119 | 确认 | 低 | 否 | M | 现有可钉 | 颜色表缓存键不含回退用的 primary/secondary（styles/style_fluid.dart:997-1022，生产 gradient 恒 3 色故暂不可达）、spriteScale 取 max 不顾宽高比（:931）、低染料置 _primed=false 整帧不画待重播种（:976-979）、文件头 128×72/8 次 Jacobi 文档与现行实现不符（:15-21） |
| APP2-120 | 确认 | 低 | 否 | S | 现有可钉 | _measureDistribution 每 step 全量统计仅供 debugMetrics（styles/style_tornado.dart:363,402-427）、屏幕坐标缓冲每帧填 NaN（:457-458）、投影后渲染再投影、bloom 只作 LUT 缓存键不参与生成且 palette 用 identical（:655-688） |
| APP2-121 | 确认 | 低 | 是 | S | 无 | 示例画笔全仓无 import（仅自身引用 visualizer_painter_base，故实际不进包）、所引 docs/visualizer-style-guide.md 不存在、segments<=0 时构造期 Float32List 先崩而 paint 守卫够不着（styles/visualizer_painter_example.dart:67,79） |
| APP2-122 | 确认 | 低 | 否 | S | 无 | 基类 buildPaint 默认空实现不强制子类调用（styles/visualizer_painter_base.dart:66-70）、shouldRepaint 不含数据/时间（:95-98），且基类目前仅示例画笔使用、生产风格均未接入，契约靠注释约定 |
| APP2-123 | 确认 | 低 | 否 | S | 现有可钉 | 三网格函数分别写 24/52/16 个 float 却整缓冲提交 drawRawPoints（styles/visualizer_static_grid.dart:95,128,165），StaticGridPainter 缓冲 64 float（:28）尾部退化线段每帧照提交、函数不校验最小长度 |
| APP2-124 | 确认 | 低 | 否 | S | 现有可钉 | Bars barWidth 下限 2.0 使 64 段窄窗总宽超画布被裁（styles/style_spectrum_bars.dart:104-107）、gradient 空守卫缺失（:88-93，生产恒 3 色暂不可达）、Oscilloscope 以 waveL 长度索引 waveR（styles/style_oscilloscope.dart:64-94）、Goniometer 圆点画在轨迹 Path 之前被盖住（styles/style_goniometer.dart:120-136） |
| APP2-125 | 确认 | 低 | 否 | S | 现有可钉 | statusDescription 英文硬编码且无 UI 引用（styles/style_gpu_shader.dart:50-64）、_drawFallback 的 mid 参数未用（:118）、paint 无条件 setFloat(0..13) 无 uniform 契约防护（:85-108）、time 以 float32 直传不取模（:89） |
| APP2-126 | 确认 | 低 | 是 | S | 现有可钉 | 原生帧固定 640×360 初始化（views/visualizer_viewport.dart:315）却整幅拉伸到任意画布（styles/style_projectm.dart:37-44），milkdropPresetPath 为空时 dispatcher 不走原生画笔（styles/visualizer_painter_dispatcher.dart:154-189）且默认路径无人回填 |
| APP2-127 | 确认 | 低 | 否 | M | 无 | 烘焙代码因与布局同文件被运行期 import（styles/visualizer_sprite_atlas.dart:6-8）、SpriteSlice.rect/starTiers 公开可变（styles/visualizer_atlas_bake.dart:11-13,67）、radiusAt 对 u<0 产生 NaN 且无钳制（:81） |
| APP2-128 | 确认 | 低 | 否 | S | 现有可钉 | gradient 为普通 List 却参与 ==/hash（models/visualizer_themes.dart:14,33,42），system 主题每次 resolve 新建可变表（:101-115）与 const 主题行为不一致，当前无改表调用方属潜伏契约问题 |
| APP2-129 | 确认 | 低 | 否 | S | 现有可钉 | bass/activation 入口不钳制、level 计算对 NaN 的 floor 会抛错（styles/style_atmosphere.dart:96-108）、64 微尘逐个 drawCircle 提交（:120-143）、shouldRepaint 恒 true 在单层包装下不决定重绘（:168） |
| APP2-130 | 确认 | 低 | 否 | S | 现有可钉 | buildVisualizerPainter 构造期 unawaited 触发着色器编译且失败被 service 吞掉（styles/visualizer_painter_dispatcher.dart:39-43,82-152）；builtInPresets.first 因 const 非空表（plugins/milkdrop_preset.dart:53）当前安全 |
| APP2-131 | 确认 | 中 | 否 | M | 需新建 | 既有测试无 bloom=1 流体颜色表（test/fluid_style_regression_test.dart 仅 0.5/0.9）、无空/短 bands 各画笔 paint、无 NaN 自愈、无 64 段三频与静态网格描边断言，图集测试仅覆盖在飞释放（test/atlas_release_test.dart:36-47）未覆盖旧代次 finally/失败毒化 |
| APP2-132 | 确认 | 高 | 是 | M | 现有可钉 | shell 启动即 startAutoSync（features/shell.dart:146）且 showLyrics 默认 false（core/visualizer_types.dart:311），配置变化只记录 _lyricsEnabled 从不启停（features/visualizer_page.dart:146-161），换曲无条件 _search 外发曲名/歌手（lyrics/services/media_sync_service.dart:419-461） |
| APP2-133 | 确认 | 中 | 是 | M | 现有可钉 | 契约注释明文 never feed synthesized or zero-filled audio（views/visualizer_viewport.dart:210-218），实现却在无真实 PCM 时合成波形、静音泵归零缓冲喂桥（:347-390），两套语义必有一套为错 |
| APP2-134 | 确认 | 中 | 是 | M | 需新建 | auto 为默认来源（core/visualizer_types.dart:313）且并发竞速四源（lyrics/services/online_lyrics_service.dart:76-132），网易/QQ/酷狗带伪装 UA/Referer/cookie（:261-265,315-318,367-370），每首歌曲目信息广播给四家第三方 |
| APP2-135 | 确认 | 中 | 否 | M | 需新建 | 响应体 transform(utf8.decoder).join() 无字节上限（lyrics/services/online_lyrics_service.dart:224-247 及 _getJsonList 同式），超时仅 Future.timeout 不 abort 底层请求，总超时写负命中后迟到成功被丢弃且 3 分钟不重试（:103-132） |
| APP2-136 | 确认 | 中 | 否 | M | 现有可钉 | 搜索型源均取首条候选不核对标题/歌手/时长（lyrics/services/online_lyrics_service.dart:206-221,267-287,320-341,372-409），缓存键不含时长且 force 只跳负命中、正缓存恒返回（:66-75），错歌词手动重试刷不掉 |
| APP2-137 | 确认 | 中 | 否 | S | 现有可钉 | _search 同键直接返回且落地校验不含来源代际，换源/手动重试被在途旧检索吞掉（media_sync_service.dart:333,347） |
| APP2-138 | 确认 | 中 | 否 | M | 现有可钉 | 暂停锚定 estimated 忽略拖拽、position>0 才校正、空快照不清 _isPlaying，墙钟推算亦在（media_sync_service.dart:211,387,411-413,431） |
| APP2-139 | 确认 | 中 | 否 | M | 现有可钉 | allMatches 扫全行、多时间戳共用绝对音节、plainText 只拼音节、元数据行 continue 丢同行歌词（lrc_parser.dart:49,53-77,121-145） |
| APP2-140 | 确认 | 中 | 是 | M | 现有可钉 | 前奏返回 0、间隙/曲末恒相邻行无 -1 语义，翻译 diff 用原始 startTime 未计译文 offset（lyric_models.dart:98-115；lrc_parser.dart:174-178） |
| APP2-141 | 确认 | 低 | 否 | S | 现有可钉 | docChanged 仅比行数，同行数换歌不重建键/锚点/滚动，420ms Timer 亦不保存（lyric_view.dart:66-73,200-204） |
| APP2-142 | 确认 | 低 | 否 | S | 现有可钉 | No lyrics loaded 与 HUD 直用 Builtin 常量未走 l10n，statusDescription 则无显示调用方属死文案（lyric_view.dart:252；visualizer_hud.dart:114） |
| APP2-143 | 确认 | 中 | 否 | M | 现有可钉 | _inFlight 时立即返回不共享 Future、直写目标无原子写/长度校验、existsSync 跳过截断文件（milkdrop_builtins.dart:39,70,81-84） |
| APP2-144 | 确认 | 低 | 否 | S | 现有可钉 | builtin id 直接拼接可 ../ 越根，但非 builtin 路径本就原样放行、无安全边界，仅契约卫生（milkdrop_preset.dart:218,228-235） |
| APP2-145 | 确认 | 低 | 否 | S | 现有可钉 | matchesReference stem 兜底不限 isBuiltin、builtinRelTail 只认目录段，同名用户预设可串位（milkdrop_preset.dart:164-166,200-212） |
| APP2-146 | 确认 | 低 | 否 | M | 需新建 | build 与 33ms tick 均 resolveFilePath，builtin 缺失时递归 listSync 全树扫描无缓存（visualizer_viewport.dart:404,753；milkdrop_preset.dart:247） |
| APP2-147 | 确认 | 中 | 否 | M | 现有可钉 | maxPerDir 只截单目录、扫描器逐个 parseFile 无总量帽，resolveBuiltinDir 同步 scanFolder 探活（milkdrop_library.dart:74,190-210；milkdrop_preset.dart:400；milkdrop_roots.dart:68） |
| APP2-148 | 误报 | - | 否 | S | 无 | calloc 失败抛错、原生回读按 needed 含 NUL memcpy 且缓冲不足拒绝、resize 原样设宽高不钳制（projectm_bridge.cpp:1122-1123,1403-1405；projectm_native_bridge.dart:426） |
| APP2-149 | 确认 | 中 | 是 | S | 现有可钉 | failed/timedOut 每 5s 无上限无退避自动 retry，坏文件将无限原生解析与横幅翻动（projectm_bridge_contract.dart:271,293,296-302） |
| APP2-150 | 确认 | 低 | 否 | S | 现有可钉 | 缺库时 factory 在页面 build 反复 reprobe 试开，生产无 bridge dispose 调用故单例不重建仅为潜在面（visualizer_page.dart:493；projectm_native_bridge.dart:628-661） |
| APP2-151 | 确认 | 低 | 否 | M | 需新建 | build 内 process/update 推进物理，舞台门控挡住切页但窗口隐藏时 _onSpectrumFrame 仍转发（visualizer_viewport.dart:649-667；visualizer_stage.dart:164-185） |
| APP2-152 | 确认 | 低 | 否 | S | 现有可钉 | 模型每次通知无去重直发 setActive FFI（非音频帧率，频谱为独立 notifier），原生 false 还递增 generation（visualizer_viewport.dart:260,284-292；projectm_bridge.cpp:1164-1167） |
| APP2-153 | 确认 | 中 | 否 | M | 需新建 | _loadMilkdropLibrary 无代际校验，扫描返回整体替换列表可覆盖期间导入项（visualizer_page.dart:232-271,337-346） |
| APP2-154 | 存疑 | 中 | 否 | S | 现有可钉 | handler 不查 active 且 autofocus，缺 IndexedStack 保活时焦点是否被 shell 收走的实证（visualizer_page.dart:154-169,452-470；shell.dart:368-385） |
| APP2-155 | 确认 | 低 | 否 | S | 现有可钉 | 歌词正/负缓存仅换源清、_metadataCache 永不淘汰且无 mtime 失效（online_lyrics_service.dart:38-59；milkdrop_preset.dart:89,98-107） |
| APP2-156 | 确认 | 低 | 否 | S | 现有可钉 | MediaSyncService.dispose 无守卫、startAutoSync 不查 _disposed，Mock dispose 后仍可 initialize/loadPreset（media_sync_service.dart:161,484-492；projectm_bridge_contract.dart:367-394） |
| APP2-157 | 误报 | - | 否 | S | 无 | 配置反序列化已按抽屉范围钳制全部滑杆且 barCount 归一 {32,64}，越界断言不可达（visualizer_types.dart:380,398-405,566；visualizer_drawer.dart:165-286） |
| APP2-158 | 确认 | 低 | 否 | S | 需新建 | didUpdate 与 build 各算 _milkdropGroups 全量排序、Column 全量建行、隐退仅 IgnorePointer 无 ExcludeSemantics（visualizer_hud.dart:66,102-135,208-225,232-244） |
| APP2-159 | 确认 | 低 | 否 | S | 无 | loadLocalLrcFile 全仓无调用、Mock 在生产文件、drawer 与 widgets 循环 import、_disposeDelegates 只清 delegate（media_sync_service.dart:14,464；visualizer_drawer_widgets.dart:7；visualizer_viewport.dart:526-528） |
| APP2-160 | 确认 | 低 | 是 | S | 现有可钉 | 单文件选择器只收 milk 而扫描支持 milkdrop、目录导入自动选中首项、本地 LRC 失败静默 return（visualizer_page.dart:196-200,319,392-397） |
| APP2-161 | 确认 | 低 | 否 | M | 现有可钉 | 现有测试仅覆盖配置/落盘正常路径，五项特定行为无对应关键词用例（milkdrop_builtins_test.dart:82；lyrics_subsystem_test.dart:769） |
| APP2-162 | 确认 | 低 | 否 | S | 需新建 | 折叠时 150ms Timer 照常轮询 seq、build 时 _totalControls 全量遍历注册表无缓存（debug_hud.dart:34-43,58-66,96） |
| APP2-163 | 确认 | 低 | 否 | S | 需新建 | Container width:390 写死且父级仅 Positioned right:12 无宽度钳制，窄窗溢出（debug_hud.dart:82；main.dart:358-362） |

## 汇总

- 总计 163：确认 154（高 3 / 中 67 / 低 84）、误报 8、存疑 1。
- 确认条需裁定：是 30 / 否 124；工作量 S 107 / M 46 / L 1；测试接缝 现有可钉 114 / 需新建 34 / 无 6。
- 误报：APP2-30、APP2-31、APP2-46、APP2-91、APP2-99、APP2-118、APP2-148、APP2-157（反证见逐条理由）。
- 存疑：APP2-154（键盘监听不判页面激活，保活页可能在其它页面响应 F11/Esc（存疑））。

## 确认 + 无需裁定 + 高（2 条）

- APP2-58 EEL 格式化器会改写字符串字面量内容（等号对齐与 `//` 切分未保护字符串）（M/现有可钉）
- APP2-67 枚举滑块忽略声明 minVal，选项索引与引擎值错位（S/需新建）

## 确认 + 无需裁定 + 中（48 条）

- APP2-02 频响 compute 在 build 内同步全量重算，鼠标悬停即逐事件触发（M/现有可钉）
- APP2-03 VDC 系数缓存键不含采样率与文件版本，空结果每帧重读文件（S/现有可钉）
- APP2-05 VB 总线下拉 value 不做自愈，总线集收缩时 DropdownButton 断言崩溃（S/现有可钉）
- APP2-06 频响极值范围恒含 0dB、探针读数是光标位置而非曲线值（S/现有可钉）
- APP2-07 shelf 滤波 q 未钳制，异常 q 产生 NaN 并污染整条曲线（S/现有可钉）
- APP2-08 liveprog 回退解析口径多处与真实脚本语义背离（存疑）（M/现有可钉）
- APP2-10 科幻面板每帧重建整个 HUD 子树，展开即 60fps 全量 build（S/现有可钉）
- APP2-12 插件预检超时弹框：新请求可被旧弹框的清理吞掉，找不到插件时静默无反馈（S/现有可钉）
- APP2-15 EQ 画布拖拽取消不复位、命中取首个而非最近节点（S/现有可钉）
- APP2-18 Liveprog 编译先标 clean 后出结果，异常被吞且 5 秒假编译（S/现有可钉）
- APP2-34 DynEQ 每段独立 attack/release 的默认值写死 2/120ms，B1/B2 重置到错误值（S/现有可钉）
- APP2-36 ChannelRoutingSelector 预设 chip 覆盖当前布局外的掩码位，缩宽后切回丢路由（S/现有可钉）
- APP2-37 BassShaping 低频搁架路由按实时流宽 vizChannelCount 渲染，与同卡 bassmono 的单一真相口径冲突（S/现有可钉）
- APP2-38 Exciter 模式行 optionLabels 与实际控件宽度严重不符，LabeledChoiceRow 单行判定失效可溢出（S/现有可钉）
- APP2-42 ArbMag 编辑器同步会覆盖未应用编辑；导入文件同步读最大 8MB 阻塞 UI isolate（M/需新建）
- APP2-56 查找条打开时编辑器选区被持续劫持回匹配项，无法在别处编辑/移动光标（S/现有可钉）
- APP2-57 脚本库路径收敛不解析符号链接，删除/重命名可作用到库外文件（M/需新建）
- APP2-60 控制台在编译错误但无错误文本时显示「编译成功」（S/需新建）
- APP2-61 查找不区分大小写时用 toLowerCase 偏移索引原文，Unicode 长度变化导致匹配错位（S/现有可钉）
- APP2-63 脚本库「异步」列表实际在 UI isolate 同步全量读文件，大外部目录打开即卡顿（M/需新建）
- APP2-64 重命名可改掉扩展名使脚本从库中「消失」，且旧文件删除失败被忽略仍报成功（S/现有可钉）
- APP2-66 save 目标目录不存在时静默改存本地库，保存名校验不完整（S/现有可钉）
- APP2-68 滑块步长吸附不以 minVal 为锚，极端声明范围未做有限性校验（存疑崩溃）（S/需新建）
- APP2-71 包裹块在 ListView 单行内急切构建全部子项，大包使懒构建失效（L/需新建）
- APP2-72 插件名行未做弹性截断，长名称加角标时 Row 溢出（S/需新建）
- APP2-74 扫描目录行在 build 中同步 stat、失效目录仍可点打开、每次勾选立即全量重扫（M/需新建）
- APP2-84 Linux 输出 sink 下拉把离线/虚拟 sink 配置掩盖成「跟随系统默认」（S/现有可钉）
- APP2-85 驱动安装/卸载/注册/注销四个提权动作无防重入（S/需新建）
- APP2-87 _TestSlider 无拖动取消处理，文件进度可卡死在拖动态（S/现有可钉）
- APP2-88 APO 复合槽 chip 在已附加后仍可点，与注释声明的禁用口径矛盾（假交互）（S/现有可钉）
- APP2-90 单个开关顺序调用两个状态 setter，中间态被真实应用两次（M/现有可钉）
- APP2-102 Tornado 色相用 clamp 而非取模，约一分钟后全部粒子饱和成峰值色（S/现有可钉）
- APP2-103 StaticGridPainter 极坐标网格用填充 Paint 画同心圆，网格变实心盘（S/现有可钉）
- APP2-104 NaN/Infinity 输入永久毒化 CAVA/Peak/Waveform 状态，无自愈（S/现有可钉）
- APP2-107 三频/频段索引写死 32 段布局，64 段档下 bass/mid/treble 全部错位（S/现有可钉）
- APP2-108 图集 release 与解码竞态：旧代次 finally 清掉新代次 _loading、旧失败永久毒化（S/现有可钉）
- APP2-111 Fluid 颜色表 alpha 在 bloom>0.5 时超过 1.0（S/现有可钉）
- APP2-112 Bars/Oscilloscope/Goniometer 无时间轴无 repaint listenable，shouldRepaint=true 在单层包装下失效（存疑）（S/需新建）
- APP2-117 Milkdrop 螺旋模式逐帧分配 Paint 与 Color.lerp，与本文件零分配纪律矛盾（S/现有可钉）
- APP2-131 测试缺口：本轮多条缺陷均无覆盖（空/短 bands、bloom=1、长时运行、release 竞态、静态网格填充）（M/需新建）
- APP2-135 在线响应体无大小上限，超时不取消底层请求，迟到成功反被记负命中（M/需新建）
- APP2-136 搜索型源取首条结果不核对曲名/歌手/时长，错歌词会被缓存且手动重试不绕过（M/现有可钉）
- APP2-137 在途检索与换源/手动重试竞态：旧源结果照样落地，新源重试被吞（S/现有可钉）
- APP2-138 媒体时钟多处语义缺口：暂停拖拽不跟随、seek 到 0 被忽略、空快照后状态与 ticker 不收尾（M/现有可钉）
- APP2-139 LRC 解析丢文本：音节标签前文本、多时间戳重复行的音节绝对时间、行内时间戳（M/现有可钉）
- APP2-143 内置预设落盘并发调用提前返回 + 非原子写，截断文件会被当完好永久跳过（M/现有可钉）
- APP2-147 MilkDrop 扫描无总量上限且同步段在 UI 线程：超大目录可拖垮菜单与启动（M/现有可钉）
- APP2-153 库扫描完成会覆盖扫描期间用户导入的预设列表（M/需新建）
