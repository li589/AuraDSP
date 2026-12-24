> **2026-12-24 注**：F-12 已把 input 卡改名「输入级 / Input Stage / 入力ステージ」；文中「输入门控」为当时旧称，原文保留。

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
