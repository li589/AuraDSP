# APP2 逐文件代码审查登记（features/）

基线：`~/workspace/AuraDSP` 分支 feature/linux，HEAD f40a7451。只读审查，未修改仓库任何文件。owner 近期 62 提交改动本分区 9 文件（chain_order_card、cards_common、effects_page、liveprog_page、plugins_list、plugins_page、sections、settings_audio_tab、shell），已逐一对照 diff 注意接缝（各条目内注明）。

**总计 163 条：高 7 / 中 86 / 低 70。** 编号 APP2-01..APP2-163 按子分区顺序编排（根目录+chain → effects → liveprog+plugins → settings → visualizer styles 组 → visualizer 其余 → debug）。


## 子分区：根目录+chain

### APP2-01 [中] 「最终频响」含虚构回退曲线且多级缺失，与「真实联动/测定」宣称不符
- 位置：app/auradsp_app/lib/features/chain/chain_spectrum_analyzer.dart:1-10（文件头宣称）、1082-1095（DDC 无系数时虚构耳机曲线）、1102-1125（convolver 用 spec[0] 全声道 + `specDb*0.5*mix` 任意系数、无谱时虚构轮廓）、1168-1181（loudness 固定 +4.5/+2dB 轮廓，不读响度参数量）、1184-1199（crossfeed 固定衰减）、1217-1226（tube/exciter 固定高频抬升）；compute 全程未计 gate/comp/bass_shaping/bassmono/stereo/haas/reverb/input 增益/limiter/插件频响（插件只计延迟）
- 类别：正确性/契约一致性
- 证据 / 影响：曲线是「部分真算 + 部分编造 + 部分缺失」的混合物，但 UI 标题为「最终频响」、刷新通知称「测定完成/含估算成分」（仅按延迟 estimated 分级，频响估算不参与分级）。用户据此调音会被误导；reverb 开关对曲线零影响尤其反直觉。
- 建议：要么补齐/标注每级来源（实测/模型/未计入），要么把标题与通知降级为「估算频响」并在图注列明未计入级；虚构回退曲线应改为不叠加（0dB）并提示数据缺失。
- 需裁定：是（产品语义：测量宣称口径）

### APP2-02 [中] 频响 compute 在 build 内同步全量重算，鼠标悬停即逐事件触发
- 位置：app/auradsp_app/lib/features/chain/chain_spectrum_analyzer.dart:1329-1335（build 内 ensureLiveprogResponse + compute）、1592-1602（MouseRegion onHover setState 整卡）、1990-1993（shouldRepaint 以 result 身份比较，compute 每次新对象恒重绘）；chain_page.dart:110-125（父级 ListenableBuilder(model) 任意 notify 全页重建）
- 类别：性能
- 证据 / 影响：compute = 256 点 × 十余级 biquad + spatial 每频点双耳 × 每源两次 peaking（约 7k 次三角函数）+ liveprog 回退时全脚本正则扫描/逐行解析 + VDC 文件读（见 R-03）。悬停探针移动、模型任意 notify（心跳/电平相关）都会在 UI isolate 同步重跑，链页掉帧/探针卡顿；ensureLiveprogResponse 在 build 里写 `_lpActiveSpectrumChannel` 并可能起探针，属 build 副作用。
- 建议：compute 结果按输入签名缓存（参数/声道/总线/采样率），悬停只重绘 painter（拆分 hover 状态到独立 ValueNotifier/CustomPaint repaint），ensure 移到 initState/didUpdate/选择变更处。
- 需裁定：否

### APP2-03 [中] VDC 系数缓存键不含采样率与文件版本，空结果每帧重读文件
- 位置：app/auradsp_app/lib/features/chain/chain_spectrum_analyzer.dart:58-60、881-918
- 类别：正确性/性能
- 证据 / 影响：`_cachedVdcPath` 只按路径命中，采样率切换（48k→96k）后仍用旧 SR 行系数算频响；同路径文件被外部改写永不失效。反之解析为空（文件缺失/无 SR 行）时因命中条件要求 `isNotEmpty`，每次 build 都同步 `ResourceGate.readText` 重读整文件（叠加 R-02 的悬停重算即逐事件读盘）。
- 建议：缓存键 = (path, sampleRate, mtime/size)；空结果也缓存（带失效条件），文件读移出 build。
- 需裁定：否

### APP2-04 [低] DebugTrace 接缝残留：手写滑块 id 仍随本地化漂移、ValueKey 可能同屏重复
- 位置：app/auradsp_app/lib/features/effects_page.dart:250-254、363-386；shell.dart:828-830、858-866、1108-1116、1354-1363（对照 diff 843c9c5b..HEAD）
- 类别：契约一致性
- 证据 / 影响：近期改动把 nav/topAction/bypass/chevron 的 id 收敛到稳定 key，方向正确；但 `controlId==null` 的手写 ValueSlider 仍以 `slider.<label>` 上报，label 随 locale 变，录制回放跨语言失效（注释已承认是兜底）。带 controlId 时 Slider 挂 `ValueKey(traceId)`：同一 param 若在同屏两处出现（如共享卡/空间子卡复用），自动化定位 `find.byKey` 会命中多个（非同级不崩，但定位歧义）。
- 建议：手写滑块逐步补 controlId 并在契约测试里钉死覆盖率；同 param 多实例时 id 加实例后缀。
- 需裁定：否

### APP2-05 [中] VB 总线下拉 value 不做自愈，总线集收缩时 DropdownButton 断言崩溃
- 位置：app/auradsp_app/lib/features/chain/chain_spectrum_analyzer.dart:1313-1314（声道有自愈）、1338-1347（enabledVbBuses 按 mask/edition 生成）、1529-1553（value=_selectedVbBus 无校验）
- 类别：正确性
- 证据 / 影响：选中 A3 后 VB edition 变化或 mask 收缩使该总线不在 items 中，`DropdownButton` 触发「value not in items」断言（debug 崩、release 行为未定义）。声道选择已做同类自愈，总线漏了。
- 建议：build 前若 `_selectedVbBus` 不在 enabledVbBuses 中回落到首项（0）。
- 需裁定：否

### APP2-06 [中] 频响极值范围恒含 0dB、探针读数是光标位置而非曲线值
- 位置：app/auradsp_app/lib/features/chain/chain_spectrum_analyzer.dart:1267-1275（minG/maxG 初值 0）、1345（范围胶囊）、1871-1884（hoverDb 由 y 坐标反算）、1886-1892（圆点画在光标处）
- 类别：正确性
- 证据 / 影响：全曲线 +5dB 时范围显示「+0.0 ~ +5.x」，不是真实极值；十字探针 tooltip 显示的是鼠标纵坐标对应的 dB，用户以为在读曲线，实际可任意偏离曲线读出假数。
- 建议：极值以首元素初始化；探针按 hoverFreq 在 gainsDb 上插值读曲线值，圆点吸附到曲线。
- 需裁定：否

### APP2-07 [中] shelf 滤波 q 未钳制，异常 q 产生 NaN 并污染整条曲线
- 位置：app/auradsp_app/lib/features/chain/chain_spectrum_analyzer.dart:112-176（calcLowShelfDb/calcHighShelfDb 的 alpha 开方项 `(a+1/a)*(1/q-1)+2`，q 无 clamp；对比 peaking 钳 0.3-10、notch/filter 钳 0.1-10）；调用方 578-597（EEL 注释解析的 Q 直通）、1000-1009（固定 0.707 安全）
- 类别：正确性/内存安全（数值）
- 证据 / 影响：脚本注释里 Q 写大（如 Q=20）或 Q≤0 时开方项为负/无穷 → NaN → gains 全 NaN → 曲线消失、极值比较恒假显示 0 范围、无任何报错。同类：`_wrapDeg`（214-223）入参为 Infinity 时 while 永不退出，UI 线程挂死（spatial 参数若被配置写成无穷，clamp 后仍可能传入，存疑）。
- 建议：shelf 入口对 q 做与 peaking 同口径钳制并对非有限值回退 0；`_wrapDeg` 改 fmod 实现；compute 出口对 gains 做 isFinite 兜底。
- 需裁定：否

### APP2-08 [中] liveprog 回退解析口径多处与真实脚本语义背离（存疑）
- 位置：app/auradsp_app/lib/features/chain/chain_spectrum_analyzer.dart:527-707
- 类别：正确性
- 证据 / 影响：① `calc_biquad` 按对象名去重（seenObjs），同一对象在 @init 里被二次配置只算第一次；② 对象名以 L/R 结尾判声道（`filterL` 类命名误判），且 channel='all' 时 L+R 两套全量叠加（双倍 dB），与注释滤波路径的 0.5 权重口径不一致；③ preamp 正则取首个匹配，注释掉的赋值/后写覆盖都算错；④ 三分频 fLo/fHi 为 0 或负数时除零产生 Inf/NaN；⑤ 常量乘子只认首个 `spl*=`。探针缓存就绪后走实测，此路径是首帧/无 DLL 回退，影响面有限但首帧曲线可明显错误且无标注。
- 建议：回退结果在 UI 上标注「估算」；'all' 声道按功率平均；数值入口做有限性钳制。
- 需裁定：否

### APP2-09 [中] 科幻信号流面板全量硬编码中文，绕过 l10n
- 位置：app/auradsp_app/lib/features/chain/chain_scifi_flow_panel.dart:198、230、239、249、295、407、427、489、501、585、597、612、756、846；chain_spectrum_analyzer.dart:1345、1403、1484、1525、1577；home_page.dart:674（'● live'）
- 类别：契约一致性
- 证据 / 影响：标题/统计/按钮/节点描述/提示全是中文字符串字面量，en/ja 界面下整块中文，与「UI 文案走 l10n」铁律冲突；同文件 stageLabelOf 已走 l10n，说明是漏网而非无键可用。插件插入阶段下拉同理：chain_plugin_slots_card.dart:160 调 `PluginInsertStage.labelOf` 返回硬编码中文（定义在 core，本分区消费点）。
- 建议：补 l10n 键（中英同步、ja 按现行口径），labelOf 改为传 l10n 的展示函数；加硬编码中文扫描门禁覆盖 features/chain。
- 需裁定：否

### APP2-10 [中] 科幻面板每帧重建整个 HUD 子树，展开即 60fps 全量 build
- 位置：app/auradsp_app/lib/features/chain/chain_scifi_flow_panel.dart:310-446（AnimatedBuilder 以 _circuitPulseCtrl 为 animation，builder 内含 InteractiveViewer + _buildPhysicalSignalChain 全节点树 + 浮动条）
- 类别：性能
- 证据 / 影响：脉冲动画每帧重跑 builder，约 25 个节点 widget 全量重建（仅背景 painter 需要 pulseProgress），展开期间持续占用 UI isolate；与主页活动门「静默零重绘」的治理口径相悖。另 _toggleExpand（97-108）展开时不查窗口可见性直接 repeat（可见性监听只处理变化事件，隐藏态展开仍启动）；收起时立即 stop 但 SizeTransition 反向动画期间 HUD 仍在 build。
- 建议：AnimatedBuilder 只包背景 CustomPaint，节点树移出并缓存；展开启动前查 isVisible 与 visiblePage。
- 需裁定：否

### APP2-11 [低] 科幻面板计数与节点口径可疑：limiter 描述写死「1.5ms 前瞻」、Input Gate 与 gate 级重复
- 位置：app/auradsp_app/lib/features/chain/chain_scifi_flow_panel.dart:131-155（activeCount 初值 2 + limiter + order 全级）、486-505（Audio In + Input Gate 固定节点，随后 order 内 gate 再画一次）、594-602（Limiter desc 写死 1.5ms 前瞻）
- 类别：正确性
- 证据 / 影响：`limiter.lookahead` 默认关（param_schema B-3 对齐引擎 0），面板恒宣称 1.5ms 前瞻；活跃计数把固定门控、limiter 与 order 内各级相加，gate 既算固定节点又算 order 级，数字与图上节点数对不上（存疑，需与引擎真序口径核对）。
- 建议：desc 随 limiterLookahead/limiterOn 动态生成；计数口径与节点集合统一为同一数据源。
- 需裁定：是（展示语义口径）

### APP2-12 [中] 插件预检超时弹框：新请求可被旧弹框的清理吞掉，找不到插件时静默无反馈
- 位置：app/auradsp_app/lib/features/plugins_page.dart:61-96
- 类别：正确性/错误处理
- 证据 / 影响：弹框期间到达的第二个 pendingProbeTimeout 因 `_showingProbeTimeout` 被忽略，旧弹框结束后无条件 `clearPendingProbeTimeout()` 把新请求一并清掉，该插件的「仍要尝试」机会永久丢失且无提示；用户选重试但 `findScannedPlugin` 返回 null 时静默什么都不做。另弹框 await 期间页面 dispose 后仍执行 clear/load（mounted 只在弹框前查了一次）。
- 建议：清理时按 req 身份比对（只清自己那条），清完若仍有 pending 再弹；find 失败 postNotice 说明。
- 需裁定：否

### APP2-13 [低] 插件页生命周期与状态同步小缺口
- 位置：app/auradsp_app/lib/features/plugins_page.dart:117-127（didChangeAppLifecycleState else 分支含 detached 也重启轮询）、48-58（搜索框仅 initState 同步 searchQuery）、138-151（_addCustomDirDialog await 后不查 mounted 即 add+scan）、1-10（文件头仍写双插槽/VST3·CLAP，与 kMaxSlots=4 及多格式现状不符）
- 类别：正确性/死代码与冗余
- 证据 / 影响：detached 态重启 1s 轮询与「隐藏暂停」目的相悖；外部改 searchQuery 时输入框不跟随；文件头注释误导维护者。
- 建议：else 只认 resumed；搜索框监听 manager 同步或注明单向；更新文件头。
- 需裁定：否

### APP2-14 [中] EQ 旁路时节点画在 0dB 但命中测试仍用真实增益，拖拽目标与视觉错位
**【2026-12-28 复核已完成：未改产品，属裁定点——旁路对比期间禁用画布交互，还是按 0 dB 视觉位置命中（后者节点不跟随拖动，仍所见非所抓）。原在待处理列表 §3.3 列为小修，复核后改列 §1.4；拿到口径前不动】**
- 位置：app/auradsp_app/lib/features/interactive_eq.dart:1231-1239（_drawNodes 旁路时 g=0）、881-893（_hitTestNode 用 gains[i] 原值）
- 类别：正确性
- 证据 / 影响：eqBypass 时节点视觉在 0 线上，用户点/拖视觉节点无反应，反而在原增益高度处能抓到隐形节点并改增益（旁路中改曲线无感知，取消旁路后曲线已变）。
- 建议：命中测试与绘制共用同一「展示增益」口径，或旁路时禁用拖拽只许选中。
- 需裁定：是（旁路时是否允许编辑的行为取舍）

### APP2-15 [中] EQ 画布拖拽取消不复位、命中取首个而非最近节点
- 位置：app/auradsp_app/lib/features/interactive_eq.dart:842-878（有 onPanEnd 无 onPanCancel；onPanUpdate 用 `_draggedIndex ?? _hoveredIndex`）、495-527（Q 旋钮无 onVerticalDragCancel）、881-893（_hitTestNode 返回首个 16px 内节点）
- 类别：正确性
- 证据 / 影响：手势被系统取消（弹窗/滚动抢占）后 _draggedIndex 残留，下一次 pan 若未命中节点会继续拖旧节点；31 段时节点间距可小于 32px，左侧节点恒抢命中，右侧节点在重叠区不可达。
- 建议：补 onPanCancel/onVerticalDragCancel 复位；命中改为取距离最近者。
- 需裁定：否

### APP2-16 [低] EQ 数值入口未防 NaN/越界：预设匹配、Q 旋钮、插值、窄宽 clamp
- 位置：app/auradsp_app/lib/features/interactive_eq.dart:345-361（增益 NaN 时 `(recipe-gain).abs()>0.05` 恒假，误判匹配 flat）、569-575（q≤0/NaN 时 log 产生 NaN sweep）、930-934（_qToRatio NaN 直通 Slider value）、1277-1297（gains 短于 frequencies 时 gains[idx+1] 越界；重复频率除零）、735-744（stripW clamp(20, w*0.8)，w<25 时上下界倒置抛 ArgumentError）、191-215（紧凑下拉 value=eqBandsCount 不在 [7,10,15,31] 时断言）
- 类别：正确性
- 证据 / 影响：多为配置损坏/异常数据下的防御缺口，正常路径不触发；但 eqBandsCount 若被旧配置/预设写成非标准值，窄屏进效果页即崩（宽屏 chip 形态则无恙，表现不一致）。
- 建议：入口统一做 isFinite/范围钳制；下拉 value 做自愈回落；插值按 min 长度截断。
- 需裁定：否

### APP2-17 [低] EQ painter shouldRepaint 恒 true + 每帧全量采样绘制
- 位置：app/auradsp_app/lib/features/interactive_eq.dart:1360、1145-1225（160 采样点 + 渐变 shader 每 paint 新建）、700-730（Listenable.merge 每 build 新建、eqOutputSpectrum 每帧合成）
- 类别：性能
- 证据 / 影响：频谱 30fps 订阅期间本就要重绘，恒 true 的代价主要在静默期：模型任意 notify 都触发整画布重绘（网格文字 TextPainter 逐个 layout）。属可接受但可优化项。
- 建议：painter 入参改不可变快照后做字段比较；网格层与频谱层拆 RepaintBoundary。
- 需裁定：否

### APP2-18 [中] Liveprog 编译先标 clean 后出结果，异常被吞且 5 秒假编译
- 位置：app/auradsp_app/lib/features/liveprog_page.dart:578-602
- 类别：正确性/错误处理
- 证据 / 影响：点编译即 `_lastCompiledCode=text; _isCodeDirty=false`，编译失败后编辑器仍显示「未修改」口径（靠 status 拦截应用，未酿成误应用，但脏标记语义已失真，外部代码同步逻辑 _onModelTick 以 dirty 为门，可能覆盖用户后续编辑）；setLiveprogCode 抛异常被 swallow 无通知，_compiling 靠 5 秒 fallback 才松开；500ms 防抖静默吞点击无反馈。
- 建议：dirty 只在收到成功结果后清；异常 postNotice 并立即复位 _compiling；防抖命中给轻提示或缩短窗口。
- 需裁定：否

### APP2-19 [中] Liveprog 空草稿不可表示：清空脚本会被已应用代码/模板复活
- 位置：app/auradsp_app/lib/features/liveprog_page.dart:128-160（_switchTarget draft 空回落 applied/template）、243-258（initState 同口径）
- 类别：正确性
- 证据 / 影响：用户删空编辑器（draft=''）后切目标再切回、或重启 App，旧代码/模板自动回来，无法表达「我要空白脚本」；与 _newBlankScript 写模板骨架的行为叠加更困惑。
- 建议：draft 用 null=无草稿、''=已清空的二值语义，模型侧同步。
- 需裁定：是（草稿语义变更）

### APP2-20 [中] 全屏编辑器与底层编辑器共用同一 FocusNode/Controller（存疑）
- 位置：app/auradsp_app/lib/features/liveprog_page.dart:897-925（弹窗 TextField 用 _code + _editorFocus）、1496-1522（底层 TextField 同 _code + _editorFocus，弹窗期间仍在树上）
- 类别：正确性/并发与RT
- 证据 / 影响：同一 FocusNode 同时挂两个 EditableText，Flutter 焦点系统只允许一个 attachment，后挂者抢占/断言风险；关弹窗后焦点归属与光标恢复不可靠。另弹窗内无 Ctrl+F/Ctrl+Enter/Tab 缩进快捷键（_EelTabAction 靠 findAncestorStateOfType，弹窗路由不在页面子树下，Tab 在全屏编辑器失效），与主编辑器行为不一致。
- 建议：弹窗用独立 FocusNode，关闭后把焦点交还；快捷键绑定抽共用组件两处复用。
- 需裁定：否

### APP2-21 [低] Liveprog 文件操作：丢弃确认误报、另存非原子写、库选脚本无确认
- 位置：app/auradsp_app/lib/features/liveprog_page.dart:631-660（只要非模板就弹丢弃确认，哪怕与已应用/已保存完全一致）、735-761（existsSync 同步 IO + writeAsString 直写截断）、765-776（onSelectScript 直接覆盖编辑器，本层无丢弃确认，name 参数未用）
- 类别：错误处理/正确性
- 证据 / 影响：误报确认训练用户无脑点确认，真丢弃时失去保护；另存覆盖中途崩溃/断电损坏原文件；脚本库选脚本是否确认依赖弹窗内部实现，本层契约不自洽（存疑）。
- 建议：确认条件改为「与已应用代码及草稿基线都不同」；另存走临时文件+rename；覆盖入口统一确认策略。
- 需裁定：否

### APP2-22 [低] Liveprog 编辑热路径全量 O(n) 扫描叠加整页 setState
- 位置：app/auradsp_app/lib/features/liveprog_page.dart:307-345（每键 lint+滑块解析+substring/split 算行列）、1300-1318（build 内 split 全文数行 + TextPainter layout）、276-305（_onModelTick 每次模型 notify 都 _updateErrorLines 正则+split）
- 类别：性能
- 证据 / 影响：大脚本（数千行）打字时每键多次全量扫描且整页重建（含滑块面板/大纲），输入延迟可感知；模型高频 notify（与脚本无关）也触发错误行重算。
- 建议：lint/解析防抖或增量；行列计算只数光标前换行个数（单趟）；_updateErrorLines 加输入签名短路。
- 需裁定：否

### APP2-23 [低] Liveprog 编译胶囊展示引擎原文第二行，与通知层脱敏口径不一致
- 位置：app/auradsp_app/lib/features/liveprog_page.dart:64-95、983-994（err 原文直显）；对比 notice_host.dart:85-88（B-2 本地化+脱敏、detail 丢弃）
- 类别：安全/契约一致性
- 证据 / 影响：引擎错误原文可能含本机路径/内部细节，通知层特意脱敏，胶囊却原样展示；若属有意给脚本作者看的诊断，应在代码注明豁免理由，否则是脱敏口径漏网。
- 建议：确认口径后或脱敏或加注释豁免。
- 需裁定：是（诊断信息暴露口径）

### APP2-24 [中] 预设面板不监听 model，高亮与列表靠手动 reload；同名出厂/用户预设双高亮
- 位置：app/auradsp_app/lib/features/preset_sheet.dart:34-55、94-100、182-186、198-208
- 类别：正确性
- 证据 / 影响：build 直接读 m.presetDirty/activePresetName 但无 ListenableBuilder，面板打开期间外部状态变化（引擎事件/快捷键/另一入口改参）高亮不刷新；selected 只按名字匹配，出厂与用户同名预设会同时高亮两行。loadPreset 无返回值，应用失败（存疑，apply 内部若部分失败）仍弹「已加载」成功通知。保存同名覆盖只查用户组，与出厂同名保存后列表出现同名两行加剧上述问题。
- 建议：面板包 ListenableBuilder(model)；高亮按 (isFactory,name) 或预设身份；与出厂同名保存时提示改名或明示并存。
- 需裁定：是（同名预设语义）

### APP2-25 [低] NoticeHost：无 ScaffoldMessenger 时事件积压且无重试触发
- 位置：app/auradsp_app/lib/features/notice_host.dart:43-52、106-114
- 类别：错误处理
- 证据 / 影响：messenger 为 null 时直接 return 不消费、也不排下一帧重试，只能等下一次 eventSeq 自增才连带消费；若此后无新事件，通知永久积压（下次事件时又可能连环弹出过期通知）。另 _drain 每帧只消费一条并 showSnackBar，积压多条时 SnackBar 队列逐条 4 秒，过期信息长时间刷屏。
- 建议：messenger 缺失时有限次延后重试或丢弃并记日志；积压超过阈值合并/丢弃旧条。
- 需裁定：否

### APP2-26 [中] Shell 页位纠偏排队捕获旧目标，可覆盖用户刚做的切页（存疑）
- 位置：app/auradsp_app/lib/features/shell.dart:187-196（_syncPageAfterFrame 排队后新 target 被 _pageSyncQueued 吞掉，回调捕获旧 target）、198-228、330-336
- 类别：正确性
- 证据 / 影响：断点变化触发纠偏排队后、帧回调执行前用户手动切页，回调仍把 _page/visiblePage 写回旧目标，用户切页被撤销一帧后靠下次 build 再纠偏（visiblePage 门控短暂错位，定时器/频谱订阅闪断）。窄屏冷启动首帧 visiblePage 与实际展示页不一致（home vs effects）同源。
- 建议：回调执行时重算 _resolvePage 而非用捕获值；_selectPage 时作废待执行纠偏（代际号）。
- 需裁定：否

### APP2-27 [低] Shell 结构性脆弱点：页索引 switch 默认落 visualizer、底栏写死四项、设置/预设可重复打开
- 位置：app/auradsp_app/lib/features/shell.dart:199-213（_pageAt 按下标 switch，default=VisualizerPage，AppPage 新增/重排静默错页）、737-758（pages[0..3] 写死）、466-502 与 1231-1236（_openSettings/showPresetSheet 无防重入，连点叠开多个弹窗）
- 类别：契约一致性/正确性
- 证据 / 影响：枚举演进时错页无编译期信号；双开设置弹窗时两份 SettingsPage 并存，APO detach 盖层/状态各一份，关一层还剩一层易误判。
- 建议：_pageAt 按 AppPage 语义 switch 穷举；弹窗打开加 in-flight 标志。
- 需裁定：否

### APP2-28 [低] Home 状态提示与 Hero 口径不一致，error 态显示 idle
- 位置：app/auradsp_app/lib/features/home_page.dart:662-686（_StateHint：error 落入 l.stateIdle 分支）、166-176（_Hero 有 error 分支）
- 类别：正确性
- 证据 / 影响：引擎错误时频谱卡右上角显示「空闲」，与 Hero 大字「错误」矛盾，用户可能忽略故障。
- 建议：_StateHint 补 error 分支与 Hero 共用映射。
- 需裁定：否

### APP2-29 [低] 多处 didUpdateWidget 不处理 model 更换，监听绑死旧 model（存疑）
- 位置：app/auradsp_app/lib/features/home_page.dart:38-49（_activity 构造时绑 model）、chain/chain_order_card.dart:43-49、notice_host.dart:28-38、plugins_page.dart:48-58、liveprog_page.dart:243-258
- 类别：正确性/内存安全
- 证据 / 影响：现行 AppModel 为单例、shell 缓存页面实例，实际不触发；但测试/嵌入场景换 model 时旧监听不摘、新 model 不订，表现为状态冻结或旧 model 泄漏引用。_SpectrumCard 做了 model 更换处理（home_page.dart:387-396），其余未做，口径不一致。
- 建议：统一在 didUpdateWidget 迁移监听，或在组件契约注明 model 不可变并加 assert。
- 需裁定：否

### APP2-30 [低] 链序卡在 setState 内下发引擎改序，模型同步 notify 时序脆弱
- 位置：app/auradsp_app/lib/features/chain/chain_order_card.dart:84-97、186-205（onReorder/reset 的 setState 回调内 _applyOrder→setGraphOrder）
- 类别：并发与RT/正确性
- 证据 / 影响：setGraphOrder 若同步 notifyListeners，_onModelChanged 靠 _lastSyncedRaw 预写挡住自家回灌（当前成立），但其他监听者在 build/setState 期间被同步唤醒的时序依赖模型实现细节；模型侧若改异步或加校验拒绝改序，本地 _order 与引擎序静默背离且无回滚。
- 建议：改序下发移出 setState，失败/拒绝时以模型 graphOrder 回滚本地序。
- 需裁定：否

### APP2-31 [低] EffectsPage 分类未知时静默回落 front，卡片未知 id 静默回落 input
- 位置：app/auradsp_app/lib/features/effects_page.dart:178-185、204-216
- 类别：错误处理
- 证据 / 影响：effectsCategory 被旧配置/预设写成未知值时页面显示 front 类但下拉 value 与之不一致（下拉无对应 item 的断言风险在 AuraDropdown 内部，存疑）；_cardFor 未知 id 渲染 input 卡冒充，掩盖注册表漂移。
- 建议：未知分类回落时同步修正 model 值；未知卡 id 渲染占位并记日志。
- 需裁定：否

### APP2-32 [低] settings_page 骨架：分类下标魔法数、part 文件群与本文件强耦合无契约标注
- 位置：app/auradsp_app/lib/features/settings_page.dart:43-54、62-99
- 类别：死代码与冗余/契约一致性
- 证据 / 影响：_cat 以 int 0-4 与 _CatBar labels 顺序隐式耦合，增删分类需多处同步且 default 静默落音频页；文件头注释称「四类分区」实际五类（外观/音频/系统/测试/关于），注释已漂移。本文件仅骨架，part 子页不在本分区，未审。
- 建议：分类改枚举；更新文件头。
- 需裁定：否

### APP2-33 [低] 测试缺口：上述交互/数值边界多无对应测试（存疑）
- 位置：全分区；已有 chain_spectrum_analyzer_test / chain_scifi_flow_panel_test / eq_compact_ui_test / liveprog_* / shell_lazy_pages_test 等
- 类别：测试缺口
- 证据 / 影响：未见覆盖：VB 总线集收缩下拉自愈、shelf 异常 Q、hover 重算次数、EQ 旁路命中、pan cancel、预检超时双请求、空草稿复活、全屏编辑器焦点、预设同名高亮。以上多为本登记条目的回归防线。
- 建议：随修复逐条补 widget/单元测试，优先 R-05/R-07/R-12/R-14。
- 需裁定：否


## 子分区：effects

### APP2-34 [中] DynEQ 每段独立 attack/release 的默认值写死 2/120ms，B1/B2 重置到错误值
- 位置：dyneq_card.dart:318,348（defaultValue 写死）、319-327,349-357（重置写死 2.0/120.0）
- 类别：契约一致性/正确性
- 证据：三段共用同一展开器，`defaultValue: 2.0` / `120.0` 不分 band；而 ParamDefaults 真值 B1=20/120、B2=10/100、B3=2/120（state_models.dart:205-211，注释称对齐引擎）。ValueSlider 以 defaultValue 判 isCustom 并作重置目标。
- 影响：B1/B2 出厂值即被标「已修改」（重置钮常亮）；点重置把 B1 attack 20→2、B2 10→2、release 100→120，静默改变引擎包络且与预设/出厂不一致。
- 建议：按 band 取 ParamDefaults.dyneqB{1,2,3}Attack/Release，或直接改 ParamSlider 绑定对应 ParamSpec。
- 需裁定：否

### APP2-35 [中] DynEQ 手写滑块范围与 ParamSpec 契约不一致（attack 下限、mid freq 上限）
- 位置：dyneq_card.dart:54（attack min 0.1）、149（mid freqMax 8000）
- 类别：契约一致性
- 证据：卡片/setter 口径 attack [0.1,100]、midFreq [200,8000]（state_effects.dart:773-779,869-873）；ParamSpec 口径 dyneqAttack min=1.0、dyneqMidFreq max=5000（param_schema.dart:937-943,1046-1049）。三处真相（卡片、setter、spec）不一致，卡片绕过 ParamSlider 使 spec 漂移无人察觉。
- 影响：滑杆可达 0.1-1.0ms / 5000-8000Hz，但经 spec 的路径（预设应用、参数导入、自动化）会被钳到 1.0/5000，同一参数两种可达域；保存-恢复往返可能改值。
- 建议：先裁定引擎真范围，再统一 spec 与卡片；卡片改 ParamSlider 绑定 spec 杜绝再漂移。
- 需裁定：是（以哪边为引擎真值为准需 owner/引擎侧确认）

### APP2-36 [中] ChannelRoutingSelector 预设 chip 覆盖当前布局外的掩码位，缩宽后切回丢路由
- 位置：channel_routing_selector.dart:252-270（预设 targetMask 为当前布局子集）、355-360（_buildPresetChip 直接 _updateMask(targetMask)）
- 类别：正确性
- 证据：单声道 chip toggle 保留全掩码（`mask ^ (1<<bit)`），但预设「全部」=channelFullMask(ch)，2ch 时为 0x03、4ch 为 0x0F，写入时把 bit2-7 清零；「立体声/环绕/无 LFE」同理。isCurrent 亦以全掩码相等判定，8ch 掩码在 2ch 下永远不亮「全部」。
- 影响：7.1 下配好逐声道路由 → 切 2.0 点一次「全部」→ 切回 7.1 时环绕/LFE 路由全灭，需重配；属用户数据静默丢失。
- 建议：预设只改当前布局位：`newMask = (mask & ~fullMask(ch)) | targetMask`；isCurrent 按布局内位比较。
- 需裁定：否

### APP2-37 [中] BassShaping 低频搁架路由按实时流宽 vizChannelCount 渲染，与同卡 bassmono 的单一真相口径冲突
- 位置：bass_shaping_card.dart:110-125（_buildShelfRoutingRow 用 vizChannelCount）；对照 196-215（bassmono 明确注释须用 effectiveChannelCount，流为立体声时 7.1 设置会被误灰）
- 类别：正确性/契约一致性
- 证据：shelf 行 `chCount = rawCount(viz) … channelsFor(chCount)`，bassmono 段刚按 user 实测修掉同一问题并写明「唯一真相 effectiveChannelCount（手动=设置值、自动=引擎回读）」，shelf 段未同步。且 shelf 默认掩码 `fullMaskFor(chCount)` 随流宽变化，toggle 时把窄掩码写回（与 APP2-36 同根）。
- 影响：设置 7.1、当前流立体声时 shelf 只显 FL/FR 两 chip，环绕/LFE 路由不可见不可改；此时 toggle 还会把掩码收窄写入。
- 建议：与 bassmono 同口径改 effectiveChannelCount；viz 监听仅作重建触发。
- 需裁定：否

### APP2-38 [中] Exciter 模式行 optionLabels 与实际控件宽度严重不符，LabeledChoiceRow 单行判定失效可溢出
- 位置：exciter_card.dart:40-52（optionLabels `['HQ','tanh']`，实际首选项为 HqOversampleBadge）；gain_reduction_meter.dart:507-558（徽标文本 `2x HQ Oversampling`+图标）；cards_common.dart:236-290（按 optionLabels 测宽决定单行/换行）
- 类别：正确性
- 证据：测宽用 'HQ'（约 15px）代替徽标实际宽（图标+`2x HQ Oversampling`，约 130px+），optionsWidth 低估约 110px；判定「能单行」后 Row 内 labelUnit+Spacer+optionUnit 实际超宽。
- 影响：中等宽度（分屏/窄窗）下 exciter 卡模式行 RenderFlex overflow（黄黑条/截断），而非设计预期的换行/横滑。
- 建议：optionLabels 传真实文本 '2x HQ Oversampling'，或给 LabeledChoiceRow 增加实测宽度入参；徽标文本同时走 l10n（见 APP2-50）。
- 需裁定：否

### APP2-39 [中] GateActivityIndicator 的 GR 符号约定与引擎相反（且当前无调用方）
- 位置：gain_reduction_meter.dart:431-470（`isOpen = gr > -3.0; isMuted = gr < -15.0`，假设 gr 为负 dB）
- 类别：正确性/死代码与冗余
- 证据：引擎 `gr_db = -20*log10(min_ga)` 为正幅度（engine/dsp/dsp_gate.cpp:126-129），同文件 GainReductionMeter/MiniGainReductionBar 均以 `.abs()` 消费；本控件按负值判读，正幅度恒 >-3 → 永远 OPEN。grep 全仓无调用方（gate_card 只用 GainReductionMeter），属未接线的错误死代码。
- 影响：现在无用户影响；一旦有人按注释「开门指示灯」接线，指示灯恒绿误报。
- 建议：删除，或改 `gr.abs()` 判读并接线到 gate 卡。
- 需裁定：是（删还是接线属产品取舍）

### APP2-40 [中] CompBandEditor 双击重置在 freeFrequency=false 时仍改频率，绕过「固定分频」门
- 位置：comp_band_editor.dart:213-223（_onDoubleTap 无条件 onFrequencyChanged+onGainChanged）；comp_card.dart:260-283（freeFrequency 开关默认关，editor 以 _freeFrequency 传入）
- 类别：正确性
- 证据：拖动路径以 `widget.freeFrequency &&` 门控频率（comp_band_editor.dart:190-193），双击路径无此门控；且重置频率经 _clampFrequency 按邻居钳制，可能落到非默认值却同时把 gain 重置，用户无感知分频点已动。
- 影响：固定分频模式下双击节点（意图只重置权重）会把用户此前自由模式调好的分频点拉回默认（或邻居钳制值），无撤销。
- 建议：freeFrequency=false 时双击只重置 gain；或双击重置前明确提示。
- 需裁定：是（双击语义属交互裁定）

### APP2-41 [中] ArbMag 预检只数有效点个数，坏点/越界点随串一起下发引擎
- 位置：arbmag_card.dart:67-82（precheckGraphicEq：无效 pair 直接 continue，只要求 ok>=2）、85-101（_applyGraphicEq 原样下发 cleaned 全串）
- 类别：错误处理/契约一致性
- 证据：注释称「防坏串进引擎」，但如 `GraphicEQ: 20 0; 1000 0; 5000 999; abc def` 两有效点即通过，999dB 点与垃圾 token 原样进 setArbmagString；parseArbmagNodes（252-269）同样不滤非有限/越界，预览曲线与引擎实际采纳点可能不一致（引擎护栏丢弃哪些点 UI 不知道）。
- 影响：导入/粘贴的 AutoEq 串含越界或坏行时，UI 显示「已应用」且曲线按全点绘制，实际听感与曲线不符，排查无据。
- 建议：预检改为任一非空 pair 无效即报错（或过滤后回写规范化串并提示丢弃数）；parseArbmagNodes 与预检共用同一校验。
- 需裁定：是（拒绝整串还是过滤坏点属产品语义）

### APP2-42 [中] ArbMag 编辑器同步会覆盖未应用编辑；导入文件同步读最大 8MB 阻塞 UI isolate
- 位置：arbmag_card.dart:28-40（didUpdateWidget：模型值变化即 `_codeCtrl.text = current`）、115-131（_importFile 内 ResourceGate.readText 同步读）
- 类别：正确性/性能
- 证据：注释称「不会覆盖用户尚未应用的编辑内容」，实际只要模型 arbmagString 变化（预设下拉、全局预设应用、复位）就整段覆盖编辑框，未应用文本丢失且光标/选区重置；readText 为 readAsStringSync，上限 8MB（resource_gate.dart:50,121），在 UI isolate 同步执行，慢盘/网络盘上整窗冻结。
- 影响：编辑长串中途被外部变更打断丢稿；导入大 txt 时界面卡顿（音频在独立 isolate 不受影响，但 UI 无响应）。
- 建议：编辑框脏时不覆盖（或合并提示）；文件读改异步（compute/Isolate 或 readAsString）。
- 需裁定：否

### APP2-43 [中] GainReductionMeter / CompressorTransferScope 无 didUpdateWidget，listenable/model 换实例后监听泄漏且读旧源
- 位置：gain_reduction_meter.dart:42-51,91-96（initState 绑 widget.grListenable，dispose 解 widget.grListenable，无 didUpdateWidget）；comp_card.dart:430-455,462-476（绑 widget.model 的 6 个 listenable + visibleListenable，同缺）
- 类别：并发与RT/内存安全
- 证据：widget 配置变更换 listenable/model 实例时，旧监听不摘、新源不绑；dispose 时对新实例 removeListener（无此监听，静默），旧实例上的 _onGrChanged/_updateTarget 仍可触发已 dispose 的 State（_onGrChanged 无 mounted 守卫先行写字段，comp 侧 _onModelChanged 有 mounted 守卫但仍泄漏）。当前 AppModel/vizHub 为长寿命单例、grListenable 身份稳定，故未爆。
- 影响：存疑——取决于上层是否 ever 换 model 实例（多窗口/测试注入/账号切换重建）；一旦换，表现为仪表冻结读旧值 + 监听泄漏 + dispose 后回调。
- 建议：补 didUpdateWidget 迁移监听（旧摘新绑），_onGrChanged 首行加 mounted 守卫。
- 需裁定：否

### APP2-44 [低] GR 仪表峰值保持/衰减按帧计数，刷新率相关；不可见恢复后不自启
- 位置：gain_reduction_meter.dart:39（kHoldFrames=25 按 60fps 注释）、53-88（每 tick 衰减 0.6dB、setState 全量重建；window 不可见时停 ticker，可见恢复无监听重启，靠下一次 GR 变化）
- 类别：性能/正确性
- 证据：120Hz 屏上保持时间减半、衰减速度翻倍；_onTick 在 current/peak>0 时每帧 setState（保持期数值未变也重建）；窗口隐藏期间 GR 变化不启动 ticker，恢复可见后若信号已静，仪表停在隐藏前的旧峰值不衰减。
- 影响：高刷屏仪表手感不一致；切回窗口瞬间读数陈旧。
- 建议：按 elapsed 时间积分衰减；可见性恢复时若 peak>0 重启 ticker（comp_card 已有 visibleListenable 先例可抄）。
- 需裁定：否

### APP2-45 [低] CompressorTransferScope 每模型通知双重 setState + 电平监听逐个 setState
- 位置：comp_card.dart:430-437（5 个电平/GR listenable + model 本体监听）、477-484（_onModelChanged 调 _updateTarget 后再 setState，而 _updateTarget 末尾已 setState，545-555）
- 类别：性能
- 证据：model 任一参数变化（拖任意滑杆）都触发本 scope 全量重建+重绘传输曲线；电平帧到达时 levelL/levelR/stageL/stageR/grComp 多个通知各 setState 一次（同帧内合并渲染，但 build 标记与 _compInputMeterIndex 的 graphOrder split/parse 每通知重跑）。
- 影响：拖滑杆时无谓重绘 130px 画布与字符串解析；低端机/窄屏下与滑杆跟手竞争。音频 isolate 不受影响。
- 建议：_onModelChanged 只在 comp 相关字段变化时 setState；_updateTarget 内合并 setState 出口；tapIndex 按 graphOrder 缓存。
- 需裁定：否

### APP2-46 [中] 声道数归一化多处把奇数/单声道「补成偶数」，虚构不存在的声道
- 位置：input_card.dart:72-76,257-265,803-808；post_card.dart:163-168；bass_shaping_card.dart:114-118
- 类别：正确性/契约一致性
- 证据：五处复制同一归一化：`if (chCount % 2 != 0) chCount += 1`。viz 流宽为 1（单声道）→ 显示 L/R 双柱双平衡条；3/5/7 → 按 4/6/8 布局贴 BL/BR、LFE/SL/SR 标签（channelLayoutFor 对非 4/6/8 一律回 2ch 布局，channel_layout.dart:46-51，归一化后才对得上）。引擎声道集 {2,4,6,8} 下奇数只来自实时流宽，与「设置宽」混用（见 APP2-37）。
- 影响：单声道/奇数流时电平表、平衡条、post trim 出现无信号的虚构声道行，用户调的 trim/平衡作用于不存在的声道；summary 计数与实际行数口径不一。
- 建议：抽单一归一化函数并明确口径：显示按 effectiveChannelCount，流宽奇数时按实际布局映射或诚实显示单声道。
- 需裁定：是（单声道呈现形态属产品语义）

### APP2-47 [低] 非法枚举值被静默映射成某个合法选项，多卡同病
- 位置：compressor_ui_contract.dart:26-27（indexOf=-1 时 clamp 到 UI 0 → 显示「零延迟」且一拖就改写引擎值）；crossfeed_card.dart:74（未知 mode 显示 Default）；eq_card.dart:53-55（eqFilter 非 0/1 一律 IIR12、eqInterp 非 1 一律 PCHIP）；tube_card.dart:138-142（style 非 0/1 一律 TAPE）；dyneq_card.dart:112-114（band 非 0/1 一律 High）；reverb_card.dart:38-43,126-135（engine 非 0/1 显示 Off 但徽标色取 success 绿）
- 类别：错误处理/契约一致性
- 证据：预设/配置损坏或未来版本新枚举值进入时，UI 不报错、不显未知态，而是冒充一个具体选项；用户在该控件上任何操作都会把冒充值写回，原始值不可恢复。reverb Off 徽标还用绿色 success 色，与「关」语义矛盾。
- 影响：跨版本预设/坏配置下静默改义，排查时 UI 与引擎实际状态对不上。
- 建议：未知值显式呈现「未知/自定义」态且不写回，或在 state 层入口统一钳制并记录。
- 需裁定：否

### APP2-48 [低] Convolver 时长/峰值换算无零除与 NaN 防护
- 位置：convolver_card.dart:85-88（`convFrames * 1000.0 / model.deviceRate`）、142（convPeak NaN 时 log(NaN)）
- 类别：正确性
- 证据：deviceRate 为 0（设备未就绪/枚举失败）时 durMs=Infinity，显示「Infinity s」；convPeak 为 NaN 时 `<= 1e-6` 为 false，log 得 NaN，帧数行显 NaN dB。convReady 为真时通常已有设备率，故为边界存疑。
- 影响：设备切换瞬间/异常状态下卡面出现 Infinity/NaN 文案。
- 建议：deviceRate<=0 时时长显占位；peak 先 isFinite 守卫。
- 需裁定：否

### APP2-49 [低] Input 电平 LED 对 +∞ 显示为空且读数显 -∞，刻度尺与 LED 标度不对齐
- 位置：input_card.dart:645-648（dbStr：isInfinite 一律 -∞）、721-726（_norm：isInfinite 一律 0）、596-617（_MeterScaleRuler ticks 0/-6/-18/-36 以 spaceBetween 排布）
- 类别：正确性
- 证据：+∞（过载溢出）应满格红+clip，实际 LED 全灭、读数 -∞，与 isClip（db>-0.05 为真，红 LED 亮）自相矛盾；刻度尺列高由文本行高决定，与 52px LED 柱的 -60..0 线性标度无对应关系，-6/-18 刻度位置与柱面实际 dB 位置不符。
- 影响：极端过载时误读为静音；刻度仅装饰、按刻度读数会错。
- 建议：_norm/dbStr 区分 +∞/-∞；刻度按标度公式定位或移除数字刻度。
- 需裁定：否

### APP2-50 [中] 用户可见硬编码英文文案成片未走 l10n（HUD/徽标/摘要/无障碍标签）
- 位置：cards_common.dart:693,699（Linear/Log dB）、1445-1511（ACOUSTIC CAVITY MODEL/ACTIVE SIMULATION/STANDBY/RT60/DIFF/DAMP/VOL/SPREAD）；spatial_card.dart:250,262,469（VIRTUAL 5.0 SOUNDSTAGE/WIDTH/ROOM/EQUAL-LOUDNESS CALIBRATED）；tube_card.dart:216,292,408（TRANSFER/HARMONIC SPECTRUM）；dyneq_card.dart:315,345（'$bandLabel Attack/Release'）；gain_reduction_meter.dart:543（2x HQ Oversampling）；gate_card.dart:43,59,72 与 post_card.dart:56,72（GATE/LIMIT/ON/OFF）；bass_card.dart:81、eq_card.dart:56、arbmag_card.dart:510、comp_card.dart:148、gate_card.dart:72、reverb_card.dart:193、tube_card.dart:82（AGC: ON/OFF 摘要）；pair_route_selector.dart:197（语义标签 '(Selected)'）
- 类别：契约一致性
- 证据：铁律 UI 文案走 l10n；上述为完整英文词句/状态词，非单位与声道代码（Hz/dB/FL 等不在此列）。zh/ja 界面下这些 HUD 与摘要保持英文，且 DebugTrace/测试若按文案定位会随语言漂移（comp 卡已用语义 key 避开，余者未）。
- 影响：三语界面观感不一致；ja 用户尤其明显（channel_routing_selector 注释刚修过同类问题）。
- 建议：成批补 l10n 键（HUD 可用带参键）；ON/OFF、Attack/Release 优先。
- 需裁定：否

### APP2-51 [低] ParamSlider 拖动一次产生两条 uiControl 记录（label id + param id），录制几何接缝残留

**【2026-12-13 已修复】** 随「ui 事件合并为单通道」解决（owner 裁定「只留一套、不要冗余」），比本条建议走得更远：旧通道 `uiControl` 整体删除，ValueSlider 不再发以本地化 label 为 id 的值事件（不论 controlId 是否为空）；UI→DSP 链路核对改读 `control.hit` 的 `param` 字段。门禁：`ui_trace_single_channel_test.dart`（一次交互恰好一条 ui 控件事件）、`smoke_ui_trace_contract.py`「旧通道 uiControl 已删，lib 内无调用」。

- 位置：cards_common.dart:65-82（onChanged 内 uiControl(param.id)）；对照 effects_page.dart:380-389（ValueSlider.onChanged 内另 uiControl(label) + controlHit(param.id)）
- 类别：契约一致性/测试缺口
- 证据：owner 近期 diff 已把 ParamSlider 的 controlHit 移除、key 下沉到真 Slider（接缝本身正确：key/controlHit/几何同指 Slider 的 RenderBox；ParamAutoGainRow key 下沉到 AuraSwitch、ParamChoiceChips/ParamLabeledChoiceRow 改 Builder 取 chip 自身 context 均无误）。但 uiControl 双发未清：一次拖动事件流里交替出现 id=本地化 label 与 id=param.id 两条 control 事件，label 还会随语言变。
- 影响：UI 录制回放/生成测试若按 control 事件重放，同一动作被执行两次或按 label 定位失败；轨迹分析噪声翻倍。
- 建议：ValueSlider 在 controlId 非空时不再发 label 版 uiControl（与 controlHit 的 rawSlider/slider 区分同口径）。
- 需裁定：否

### APP2-52 [低] 死代码与无状态 Stateful 残留成组
- 位置：pair_route_selector.dart:11-27,103-226（Stateful 无任何 state；visiblePairs 只含可用对，_buildPairChip 的 !isAvail 分支/不可用 tooltip/语义后缀永不可达）；reverb_card.dart:6-13（Stateful 无 state）；bass_shaping_card.dart:411（typedef _BassShapingCard 无引用）；cards_common.dart:153-207（ParamChoiceChips 仅测试引用，lib 内无调用）；input_card.dart:476-477（meter matrix 订阅 inputMeterOutL/R 但从不读，输出改走 vizChannelLevels 后残留）
- 类别：死代码与冗余
- 证据：grep 全仓核对引用如上。input 的残留订阅使电平帧多触发一轮 matrix 重建（与 APP2-45 同类）。
- 影响：维护误读（以为不可用对会灰置占位，与现行 user 口径「不存在的对不渲染」矛盾）；无谓重建。
- 建议：降为 Stateless、删不可达分支与残留订阅；ParamChoiceChips 若为未来预留请在注释标明。
- 需裁定：否

### APP2-53 [低] 多个 painter 的 shouldRepaint 漏字段 / 视觉模型与参数脱节
- 位置：gain_reduction_meter.dart:335-340（漏 maxDb）；tube_card.dart:562-568（漏 styleLabel，靠 style 派生暂无碍）；dyneq_card.dart:381-718（曲线忽略 low/high shelf 的 Q 与各段 threshold，动态带恒按满 range 绘制，锚点 Y 取单段 gain 而非叠加响应）；comp_card.dart:672-679,790-800（makeup 把整曲线抬升后 clamp 到 +6dB，但 y 标度只到 0，曲线画出绘图区上方且无 clip）
- 类别：正确性
- 证据：maxDb 变更（gate 60↔limiter 24 复用同 State 时）不重绘刻度；dyneq 图示为近似模型但无「示意」标注，调 shelf Q/threshold 时图面纹丝不动，用户会以为参数无效；comp 输出增益 +6 时曲线顶部溢出卡面。
- 影响：图示与参数/听感脱节，属诚实标注类问题（与 flfrOnlyHint 的既有口径不一致）。
- 建议：补齐 shouldRepaint 字段；dyneq 曲线纳入 Q 或加示意标注；comp painter 加 clip 或扩 y 标度。
- 需裁定：是（图示近似程度属产品口径）

### APP2-54 [低] Input 总增益旋钮无无障碍/键盘通路，拖动取消不清理状态
- 位置：input_card.dart:139-160（GestureDetector 仅双击重置+竖拖；无 Semantics、无 onVerticalDragCancel）
- 类别：正确性/测试缺口
- 证据：旋钮是 input.gain 的唯一 UI 入口（无滑杆替身），读屏/键盘用户无法调节；拖动被手势竞技场取消（父级滚动抢占）时 _dragStartY/_dragStartGain 不清，下一次拖动 start 会覆盖故影响小，但属状态机不完整。窄/宽布局切换时 knob 在树中位置变化、无 key，State 重建，拖动中途跨 460px 断点会丢拖动态。
- 影响：无障碍缺口；极端布局切换时拖动中断。
- 建议：补 Semantics(slider 语义+增减动作) 与 onVerticalDragCancel 清理；knob 加稳定 key。
- 需裁定：否

### APP2-55 [低] Spatial 头部方位滑杆在 headTrack 关闭时仍可调；Reverb 预设标签与 curated 列表长度强耦合
- 位置：spatial_card.dart:119-139（headTrack 开关与 headAzim 滑杆无 enabled 联动，ParamSlider 只跟 section）；reverb_card.dart:24-32,88-94（labels 写死 8 个，循环按 kReverbCuratedPresets.length 索引 labels[i]）
- 类别：正确性
- 证据：同类联动在 gate deesser（enabled: gateOn&&deesserOn）、dyneq band、post limiter 均已做，spatial 独漏；curated 列表若增至 9 档，labels[8] 越界崩溃（当前 8 档，state.dart:107），且标签与 preset id 的对应靠位置约定、无断言。
- 影响：关头追时调方位无听感变化易误解；改 curated 列表时崩溃风险。
- 建议：headAzim enabled 跟随 headTrack；labels 改为 id→label 映射或加长度断言。
- 需裁定：否


## 子分区：liveprog+plugins

### APP2-56 [高] 查找条打开时编辑器选区被持续劫持回匹配项，无法在别处编辑/移动光标
- 位置：liveprog/find_replace_bar.dart:56,77-83,120-138
- 类别：正确性
- 证据：`codeController.addListener(_onCodeChangedExternally)`，而 `TextEditingController` 在**纯选区变化**时也通知。`_onCodeChangedExternally` 无条件 `_performSearch()`，后者按当前选区算 `foundIdx` 后 `_highlightMatch(foundIdx)` 回写选区。用户在编辑器点击别处/方向键移动光标 → 监听触发 → 选区被拽回「选区之后第一个匹配」；在别处打字同理每键重搜并跳选区。`_searching` 守卫只挡自身回写的同步环，挡不住外部选区事件。
- 影响：查找条开着时编辑器基本不可正常编辑定位；且每次光标移动全量 O(n) 重搜。
- 建议：监听里区分文本变化与选区变化（缓存上次文本比对），或搜索时不回写选区、仅在用户按上一个/下一个/输入查找词时定位。
- 需裁定：否

### APP2-57 [高] 脚本库路径收敛不解析符号链接，删除/重命名可作用到库外文件
- 位置：liveprog/liveprog_library.dart:88-105,117-145,162-205
- 类别：安全
- 证据：`_isUnderLibrary` 只做 `File(filePath).absolute.path` 字符串前缀比对，不 `resolveSymbolicLinks`。外部目录以 `listSync(recursive: true)` 枚举（默认 `followLinks: true`），库内符号链接子目录指向库外时，其下 `.eel/.txt` 会被列出且通过收敛检查，`deletePath`/`renamePath` 实际删除/改写库外目标文件。`save` 的 `targetDir` 同理可经链接写到库外（见 APP2-66）。
- 影响：用户以为只删脚本库内文件，实际可删任意被链接到的同扩展名文件；与「只允许操作本地库或已登记外部目录之下」的注释契约不符。
- 建议：收敛检查前对文件与根目录都做符号链接解析再比对；或枚举时 `followLinks: false` 并跳过链接条目。
- 需裁定：否

### APP2-58 [高] EEL 格式化器会改写字符串字面量内容（等号对齐与 `//` 切分未保护字符串）
- 位置：liveprog/eel_editor_support.dart:309-359,361-425
- 类别：正确性
- 证据：① `_alignAssignments`/`_isAlignableAssignment` 只数 `=` 个数、不排除字符串：`printf("x=1");` 与相邻赋值行构成对齐块时，按首个 `=`（在字符串内）切分插入空格，变成 `printf("x = 1");`，字符串内容被改。② `_formatOperatorsInLine` 先按 `indexOf('//')` 切注释再保护字符串：字符串内含 `//`（如 URL/路径）时切分点落在字符串中间，后续操作符规整作用于被截断的半截字符串。
- 影响：点「格式化」静默改变脚本语义（字符串内容），且格式化后若直接编译应用，错误不易察觉。
- 建议：对齐与操作符规整前先用与 `_stripNonCode` 同口径的状态机标记字符串/注释区间，区间内不切分不对齐。
- 需裁定：否

### APP2-59 [中] sameMountedPlugin 空 id 通配为双向：同包混合 id 时多行同时显示已挂载（owner 近期改动接缝）
- 位置：plugins/plugins_list.dart:98-109,284-300
- 类别：契约一致性
- 证据：新增 `sameMountedPlugin` 在 `listed.id.isEmpty || mounted.id.isEmpty` 时仅比 path。注释假设「槽状态带真实 id」，但代码对 `mounted.id` 为空也通配：若槽内插件来自快扫/旧缓存（id 空），同 path 包裹的**每一行**都判定为已挂载本槽、都出现卸载入口；反之列表中同 path 混合「一条空 id + 多条真实 id」时（重扫过渡态），空 id 行与真实行同时亮起。另：判定不比 `format`，同 path 不同格式条目空 id 时亦通配；path 为精确字符串比对，大小写/分隔符/相对-绝对写法差异时同插件判为未挂载（旧 `==` 亦然，未随本次改动收敛）。
- 影响：挂载状态展示与卸载入口与实际槽内插件不一致，用户可能对错误行执行卸载（实际卸的是槽内那一个）。
- 建议：通配只保留注释所述方向（listed 空、mounted 非空）；mounted 空时要求 listed 也空或回退 path+name 比对；path 先做平台归一化再比。
- 需裁定：是（通配语义收窄属行为变更，owner 刚落地此口径）

### APP2-60 [中] 控制台在编译错误但无错误文本时显示「编译成功」
- 位置：liveprog/console/liveprog_console_panel.dart:54-57,156-175
- 类别：正确性
- 证据：`hasErr = st < 0 || (st == 0 && err != null)`，但错误分支条件是 `hasErr && err != null`；`st < 0 && err == null` 时落入 else 分支，显示绿色 `[OK] Script compiled successfully`。`st` 为其它未定义值（如 2）同样落入 OK 分支。状态色此时为 error 色，与文案自相矛盾。
- 影响：引擎编译失败被误报成功，用户可能据此应用脚本。
- 建议：错误分支以 `hasErr` 为准，`err` 为空时显示状态码兜底文案；未知 `st` 不得归入成功。
- 需裁定：否

### APP2-61 [中] 查找不区分大小写时用 toLowerCase 偏移索引原文，Unicode 长度变化导致匹配错位
- 位置：liveprog/find_replace_bar.dart:98-112,202-222
- 类别：正确性
- 证据：`text.toLowerCase().indexOf(query.toLowerCase(), start)` 得到的偏移直接当原文偏移用。部分字符小写后长度变化（如 `İ` → `i̇` 两码元），其后全部匹配偏移错位；`replaceCurrent` 按错位区间切分原文会损坏脚本。`replaceAll` 不区分大小写走 RegExp 路径与查找路径口径也不一致。
- 影响：含此类字符的脚本（注释/字符串）查找高亮错位、单处替换改错位置。
- 建议：用大小写不敏感 RegExp 统一查找与替换，偏移始终来自原文匹配。
- 需裁定：否

### APP2-62 [低] replaceAll 不区分大小写时替换串可能被当作 $ 引用展开（存疑），且替换后选区跳回文首
- 位置：liveprog/find_replace_bar.dart:175-222
- 类别：正确性
- 证据：区分大小写走 `String.replaceAll(query, replacement)`（字面），不区分走 `replaceAll(RegExp(...), replacement)`；Dart 中 RegExp 模式下替换串的 `$n` 是否展开需实测确认（存疑，本机无 dart 可验），若展开则含 `$` 的替换文本在两种模式下结果不一致。另 `replaceAll` 后选区恒置 0（跳回文首）；`replaceCurrent` 的替换文本含查找词时，重搜会再次命中刚替换出的文本，反复按替换原地打转。
- 影响：替换结果与预期不符或视图跳动。
- 建议：统一用 `replaceAllMapped` 返回字面替换串；替换后选区落在末次替换附近。
- 需裁定：否

### APP2-63 [中] 脚本库「异步」列表实际在 UI isolate 同步全量读文件，大外部目录打开即卡顿
- 位置：liveprog/liveprog_library.dart:39-50,57-113,117-155；liveprog/library/liveprog_library_dialog.dart:169-196；liveprog/equalizer_apo_dialog.dart:109-124
- 类别：性能
- 证据：`listDirAsync` 只是 `Future(() { ... })`，回调仍在 UI isolate 执行；其中递归枚举 + 对每个 `.eel/.txt` 调 `gateCheck`，而 `gateCheck` 用 `ResourceGate.readText` **整文件读入**（上限 1MB）只为判大小/编码。外部目录文件多时整段同步阻塞 UI。`listAll` 同为同步全量读（且生产代码无调用方，仅测试使用）。EqualizerAPO 对话框 `_pickFile` 亦在 UI 线程同步 `readText`。静态 `lastSkipped` 为全局可变状态，并发/交错调用时计数归属靠调用顺序巧合。
- 影响：打开脚本库/切换目录时界面冻结，目录越大越久；与「慢 IO 不阻塞 UI」铁律相悖。
- 建议：枚举与门检移入 `Isolate.run`/compute，门检只 stat 大小 + 抽样解码或读后即弃的上限读；`lastSkipped` 随结果一并返回而非静态字段。
- 需裁定：否

### APP2-64 [中] 重命名可改掉扩展名使脚本从库中「消失」，且旧文件删除失败被忽略仍报成功
- 位置：liveprog/liveprog_library.dart:185-207；liveprog/library/liveprog_library_dialog.dart:326-374
- 类别：错误处理
- 证据：`renamePath` 只校验非法字符，不要求新名以 `.eel/.txt` 结尾；改名为无扩展名后列表过滤（仅 `.eel/.txt`）不再展示，用户感知为文件丢失。实现为「写新文件 + 删旧文件」，`DocumentStore.delete(oldPath)` 返回值被忽略，删除失败时新旧两份并存仍返回 true。且先 `gateCheck` 整读、再 `readText` 整读，重复 IO。
- 影响：脚本看似丢失或重复；重命名结果不可信。
- 建议：新名强制补/校验扩展名；删除失败回滚新文件并返回 false。
- 需裁定：否

### APP2-65 [中] 脚本库弹窗多处失败静默无反馈，重命名 TextEditingController 泄漏
- 位置：liveprog/library/liveprog_library_dialog.dart:287-324,326-415
- 类别：错误处理
- 证据：`_onSelect` 加载内容为 null（文件在列出后被删/变坏）时无任何提示，对话框停留原地；`_renameItem`/`_deleteItem` 操作返回 false 时无提示（与保存失败有 `errIoFailed` 通知的口径不一致）。`_renameItem` 每次新建 `TextEditingController` 从不 dispose。多个 async 方法在 await 后未查 `mounted` 即用 `context`/`widget.model`/调 `_loadScriptsForSelectedDir`（内含 setState）。
- 影响：用户操作无反应不知原因；控制器小量泄漏；弹窗已关时潜在 setState-after-dispose。
- 建议：失败统一 `postNotice(errIoFailed)`；controller 在对话框关闭后 dispose；await 后补 mounted 检查。
- 需裁定：否

### APP2-66 [中] save 目标目录不存在时静默改存本地库，保存名校验不完整
- 位置：liveprog/liveprog_library.dart:209-222；liveprog/library/liveprog_library_dialog.dart:245-285
- 类别：正确性
- 证据：`save(name, text, targetDir)` 在 `targetDir` 不存在时静默回退本地库目录，弹窗的重名覆盖检查却查的是原目标路径——用户以为存进了所选外部目录（且未被问覆盖），实际落到本地库并收到成功通知。`save` 也不做 `_isUnderLibrary` 收敛，任意 `targetDir` 均可写。名称校验只挡路径分隔符/`..`：空名、纯空格、Windows 保留名（CON/PRN 等）、尾随点/空格均放行到落盘层才失败；弹窗侧 `X.EEL` 大写扩展名不识别，会存成 `X.EEL.eel`。
- 影响：文件落点与用户预期不符，可能覆盖本地库同名文件而未确认。
- 建议：目标目录无效时返回失败而非回退；保存前统一做名称归一化（扩展名大小写、保留名、首尾空白）。
- 需裁定：否

### APP2-67 [中] 枚举滑块忽略声明 minVal，选项索引与引擎值错位
- 位置：liveprog/sliders/liveprog_sliders_panel.dart:639-714
- 类别：契约一致性
- 证据：枚举下拉以 `currentVal.round().clamp(0, len-1)` 为选中索引、选中后写回 `newIdx.toDouble()`，完全不计 `meta.minVal`。声明如 `slider1:1<1,4,1{A,B,C,D}>` 时引擎值域 1..4，UI 显示/写回 0..3，整体错位一格；默认值 1 会显示为第二项而非第一项。
- 影响：枚举参数实际下发值与用户所选选项不符，音频效果错误且不易察觉。
- 建议：索引 = round(val - minVal)，写回 = minVal + idx，并校验选项数与 (max-min)/step 一致性。
- 需裁定：否

### APP2-68 [中] 滑块步长吸附不以 minVal 为锚，极端声明范围未做有限性校验（存疑崩溃）
- 位置：liveprog/sliders/liveprog_sliders_panel.dart:613-637,716-737,785-800
- 类别：正确性
- 证据：吸附 `(raw / step).round() * step` 以 0 为锚：`min=0.05, step=0.1` 时可达值落在 0.0/0.1… 而非声明网格 0.05/0.15…，且 `divisions` 由 `(max-min)/step` 推导与吸附网格不一致。`min>max` 时静默交换 min/max 但默认值/写回语义未同步。声明数字极大时解析器 `double.tryParse` 可得 Infinity，面板未校验有限性即喂给 `Slider`/`clamp`/`round`（`totalSteps` 对 Infinity 取 round 会抛），存疑可致面板构建异常。
- 影响：参数值偏离脚本声明网格；恶意/误写脚本声明可能让滑块面板报错。
- 建议：吸附以 minVal 为锚；meta 进入面板前统一校验有限、min<max、step>0，异常时降级展示。
- 需裁定：否

### APP2-69 [中] slider 契约三处不一致：引擎 1..64，大纲/模板只认 1..8，linter 注释称查越界实则未查
- 位置：liveprog/code_outline_panel.dart:57-59；liveprog/liveprog_library.dart:225-240；liveprog/eel_editor_support.dart:25-28,93,602-650
- 类别：契约一致性
- 证据：引擎与解析器支持 slider1..64（`core/eel_slider_parser.dart` isHost 1..64、state 下发 `liveprog.param1..64`），滑块面板会展示 9..64；但大纲正则 `^(slider[1-8]):` 使 slider9..64 声明不进大纲，模板注释仍写「slider1..8 = 页面滑块」。`_structuralChecks` 注释称含「slider 越界」检查，实现中并无此项：slider65+/slider0 声明既不警告也永远收不到值（`EelLintIssue` 文档还以 slider9+ 为警告示例，与现行 1..64 契约矛盾）。语法高亮变量正则只认 `spl[01]`，多声道脚本的 spl2..spl7 不高亮；`nch` 别名亦未含。linter 只读赋值只查 `srate/num_ch`，不含 `nch`。
- 影响：用户按大纲/模板/linter 得到的契约认知与引擎实际能力不一致，越界声明静默失效。
- 建议：大纲、模板、linter、高亮统一到 1..64 与 spl0..spl7 口径；linter 补 slider0/65+ 警告或删注释。
- 需裁定：是（以哪一档为对外契约需确认；引擎侧已是 1..64）

### APP2-70 [中] 代码大纲把块注释内的段/函数/滑块当真实符号，漏掉 `//slider` 声明
- 位置：liveprog/code_outline_panel.dart:50-98
- 类别：正确性
- 证据：`extractOutline` 逐行正则，只跳过以 `//` 或 `/*` **开头**的行；多行块注释的后续行若以 `@init`/`function f()`/`slider1:` 开头会被收进大纲并可点击跳转。反之 JSFX 式 `//slider1:...` 声明（解析器明确支持）因整行以 `//` 开头被跳过，大纲缺失。滑块描述截断 `substring(0,25)` 可切断代理对产生乱码字符。
- 影响：大纲出现假符号、缺真声明，导航误导。
- 建议：先用与 linter 相同的剥注释/字符串状态机处理再提取，并单独识别 `//sliderN:` 声明行。
- 需裁定：否

### APP2-71 [中] 包裹块在 ListView 单行内急切构建全部子项，大包使懒构建失效

**【2026-12-13 复核】** 问题属实、未修：包裹块仍是 ListView 的单个条目，`Column` 内急切构建全部子项。登记册建议的「子项打平为独立行」会动 2026-12-07 业主定的「整包一个圆角容器」样式；可保留样式的替代是包内分页（先建前 N 行 +「显示其余 X 项」）。两条路都改交互或外观，需 owner 选用哪条。

- 位置：plugins/plugins_list.dart:182-272,438-466
- 类别：性能
- 证据：列表注释称「保持 ListView 懒构建」，但一个包裹被打平为**一行** `_BundleBlock`，其 `Column` 内 `for` 循环急切构建全部子插件行（注释自述一包可达 198 个）。展开大包时单帧构建上百行、且滚动时整包作为一个 item 无法回收。每次 build 还全量重打平 groups/byPath。
- 影响：展开/滚动大包裹时掉帧，低端机明显。
- 建议：包裹子项也打平为独立行（带包裹归属标记画容器边框），或对大包做分页/虚拟化。
- 需裁定：否

### APP2-72 [中] 插件名行未做弹性截断，长名称加角标时 Row 溢出
- 位置：plugins/plugins_list.dart:818-935；plugins/plugins_hero.dart:760-800
- 类别：正确性
- 证据：列表项名称行 `Row[Text(plugin.name), 角标...]` 中名称 Text 无 `Flexible`/ellipsis，Hero 名称行同理；插件名很长且带不兼容/挂载角标时必然 RenderFlex overflow（黄黑条/截断错位）。Hero 标题 trailing 区（忙态文案+打开界面+路由下拉+旁路+卸载）为固定 Row，窄宽下同样无 Wrap/收缩策略（存疑程度取决于 SectionCard 是否处理）。
- 影响：长名插件（常见于厂商全称）列表与 Hero 布局报错。
- 建议：名称 Text 包 Flexible + ellipsis；trailing 区窄宽时折行或收起次要按钮。
- 需裁定：否

### APP2-73 [中] Hero 无有效路时 A/B 与声道条仍展示 group=-1 的状态；插入阶段下拉不受锁定/忙态约束
- 位置：plugins/plugins_hero.dart:460-490,695-735,845-930
- 类别：契约一致性
- 证据：VB 无有效路（noRoute）时 A/B 条以 `group: editorGroup`（=-1）查询并展示（注释自述 group=-1 会落到 eng[0]），声道条 mask 同样取 group=-1 的记忆值——按钮虽锁定，展示的是另一路的状态，与「无可操作路」自相矛盾。插入阶段下拉 `onChanged` 未受 `locked`（编辑器打开）/`isBusy` 约束，与 A/B、声道条、路由下拉的锁定口径不一致；APO 三动作（立即应用/自动应用/恢复）在 `isBusy` 时亦未禁用，可能对正在卸载的实例下发。A/B 继承菜单只枚举前 8 路（`r < 8`），路由数超过 8 时静默截断。
- 影响：状态展示误导；编辑器打开/卸载中改插入阶段的后果依赖 manager 层是否兜底（本分区未见防护）。
- 建议：noRoute 时 A/B 与声道条展示空态而非 group=-1 数据；阶段下拉与 APO 动作纳入同一 locked/busy 门控。
- 需裁定：是（阶段切换在编辑器打开时是否应锁定属产品语义）

### APP2-74 [中] 扫描目录行在 build 中同步 stat、失效目录仍可点打开、每次勾选立即全量重扫
- 位置：plugins/plugin_scan_dirs_section.dart:70-185,195-300
- 类别：性能
- 证据：`_ScanDirRow.build` 调 `ResourceGate.directoryExists(entry.path)` 同步 stat，父级每次重建对每行重复执行；路径在网络盘/失效挂载上时可阻塞 UI。目录不存在时「打开文件夹」按钮仍启用。勾选/全选/清除/移除每一次点击都立即 `onRescan()`，无防抖，连续勾选触发多次全量扫描（扫描本身在 manager 层，但触发频率由本分区决定）。全选三态框在混合态（value=null）点击按 Flutter tristate 循环变为 false（全清）而非全选，与「全选」标签预期相反。条目以 path 为身份，配置中若有重复 path 行，勾选/移除会同时作用于多行。
- 影响：重建卡顿、扫描风暴、全选交互反直觉。
- 建议：存在性结果缓存并异步刷新；失效目录禁用打开；重扫加防抖/合并；混合态点击先全选。
- 需裁定：否

### APP2-75 [低] 多处用户可见硬编码英文字符串未走 l10n
- 位置：liveprog/console/liveprog_console_panel.dart:84-175；plugins/plugins_hero.dart:28,279,785-793,915-930；plugins/plugins_list.dart:1005-1020；liveprog/liveprog_library.dart:81；liveprog/library/liveprog_library_dialog.dart:96-98,771
- 类别：契约一致性
- 证据：控制台 `> Output cleared.`/`> Compiling script...`/`[ERROR] Exit code`/`[OK] Script compiled...`/`Sliders bound`/`VM: EEL2/NSEEL` 全硬编码；Hero 的 `Ch`、`Main`/`R$route`、`Fx`、`proc/in/out/Δ`、`spl/ms`；列表 `_platformLabel` 的 `Unknown`；脚本库 folderName `Local`、保存名默认值/hint `my-script`。同文件其余文案均走 l10n，属漏网。
- 影响：zh/ja 界面混排英文，违反 UI 文案走 l10n 铁律。
- 建议：补 l10n 键（控制台类可保留终端风格但文案入 arb）。
- 需裁定：否

### APP2-76 [低] 手册面板 ja 语言回落英文，静态记忆跨实例共享
- 位置：liveprog/eel_manual_panel.dart:36-45,180-185,320-330
- 类别：平台条件
- 证据：`isZh` 二分，ja  locale 显示英文条目（注册表只有 zh/en 数据）；分类/搜索/展开/滚动位置为 static 字段，多个面板实例（弹窗与内嵌）共享且永不释放，展开集只增不减。`_selectCategory` 连续两次 setState（自身 + `_onSearchChanged`）。分类计数每 build 对每类全表 where。
- 影响：ja 用户手册非母语；静态状态在测试间串扰。
- 建议：确认 ja 回落口径并登记；静态记忆改为页面级状态持有。
- 需裁定：是（ja 手册是否需本地化属产品取舍）

### APP2-77 [低] 查找条未处理 codeController 更换，监听泄漏且高亮残留旧控制器
- 位置：liveprog/find_replace_bar.dart:50-75
- 类别：内存安全
- 证据：无 `didUpdateWidget`：父级若换传新的 `codeController`，监听仍挂在旧控制器上，dispose 时却对新控制器 `removeListener`/`clearSearchHighlights`，旧控制器监听与搜索高亮永不清理。dispose 中 `clearSearchHighlights()` 会 notifyListeners，若父级监听者在卸载期 setState 可能报错（存疑，取决于调用方）。
- 影响：控制器可变场景下泄漏与高亮残留；当前调用方控制器若恒定则不触发。
- 建议：补 didUpdateWidget 迁移监听与高亮。
- 需裁定：否

### APP2-78 [低] 脚本库目录存在性「异步检测」实为同步执行，加载指示永不出现
- 位置：liveprog/library/liveprog_library_dialog.dart:106-127,141-166,198-220,455-470
- 类别：死代码与冗余
- 证据：`_checkDirsAsync` 标 async 但函数体内无 await，`existsSync` 循环同步跑完，`_checkingDirs` 的 CircularProgressIndicator 永远来不及渲染；`_dirExistence[d] ?? true` 使未检测目录默认显示有效。`_allScriptDirs` 未去重：外部目录与本地/安装内置相同时出现重复行，重复行可被「移除」且选中态互相干扰。`_loadScriptsForSelectedDir` 在 initState 调用链中同步 setState（冗余）。
- 影响：失效目录短暂显示有效；重复目录行 confusing。
- 建议：要么真异步（isolate/await exists）要么删加载态；目录列表去重。
- 需裁定：否

### APP2-79 [低] 滑块面板复位逐个下发触发多次通知/重载，post.gain 用裸字符串 id，通道页恒 8 声道
- 位置：liveprog/sliders/liveprog_sliders_panel.dart:115-175,380-410,500-600
- 类别：性能
- 证据：脚本滑块「全部复位」逐个 `setLiveprogSliderVal`，每个都触发 notify+probe+autosave，立体声侧还逐个做代码文本对齐与重载调度；输入/输出复位同样逐参数下发。输出增益用裸字符串 `'post.gain'`/`'post.gain.c$c'` 而非 `ParamRegistry.postGain`（输入侧用了注册表），id 改名时此处静默失效。输入/输出通道页恒展示 8 声道，与当前链实际声道数无关，死通道可调可存。
- 影响：复位时多次重载抖动；契约漂移风险；死控件误导。
- 建议：批量下发接口或合并通知；统一走 ParamRegistry；通道页按实际声道数裁剪或标注。
- 需裁定：是（恒 8 声道是否为统一架构定案）

### APP2-80 [低] 语法高亮每字符线性扫描全部查找命中，大脚本输入卡顿
- 位置：liveprog/eel_editor_support.dart:37-45,78-86,155-195
- 类别：性能
- 证据：`addPiece` 对每个字符调 `_matchKindAt`，后者线性扫描 `_searchMatches`；内层切段循环每前进一字符再扫一遍。脚本接近 1MB 上限且查找命中多时，`buildTextSpan` 为 O(文本长 × 命中数)，每次击键/选区变化都重跑。`errorLines` setter 用 Set 身份比较，调用方传新 Set 即使内容相同也 notify 全量重绘。
- 影响：大脚本编辑掉帧。
- 建议：命中区间二分查找或预计算逐字符标记数组；errorLines 做内容比较。
- 需裁定：否

### APP2-81 [低] 行号栏几何逐行 TextPainter 全量测量，宽度钳位后大行号溢出（存疑）
- 位置：liveprog/line_number_gutter.dart:41-95,128-145
- 类别：性能
- 证据：`EditorLineMetrics.compute` 对每一逻辑行单独 layout 一次，调用频率由父页面决定（若每次击键全量重算，大文件 O(n) 排版在 UI 线程）。行高取首可视行高度乘可视行数，含大字形/emoji 的行实际高度可能不一致导致行号漂移（存疑）。`widthFor` 钳位上限 90，行数达 7 位时行号加错误图标可能溢出栏宽。
- 影响：大脚本编辑性能与行号对齐精度。
- 建议：增量重算变更行；宽度上限按位数放宽。
- 需裁定：否

### APP2-82 [低] 死代码与误导性残留若干
- 位置：plugins/plugins_list.dart:340-375；plugins/plugins_slots.dart:95-160,274；liveprog/liveprog_library.dart:57-113；liveprog/console/liveprog_console_panel.dart:84-88；liveprog/equalizer_apo_dialog.dart:87-124
- 类别：死代码与冗余
- 证据：`_PluginRow.bundle` 的 `collapsed` 参数传入后被丢弃（工厂未存字段），调用方仍传值，易误读为行级折叠状态源。`plugins_slots.dart` 紧凑/非紧凑分支内 `compact ? 34 : 28` 等三元恒定，文件尾有孤儿注释「自定义插件目录管理卡片」。`LiveprogLibrary.listAll` 生产无调用方（仅测试）。控制台编译耗时为负时显示 `0ms` 掩盖未测状态。EqualizerAPO 对话框 `_pickFile` 设文本触发防抖重算后又立即 `_recompute`，且开关切换 setState 后再 setState 重算，均重复计算。
- 影响：维护误读；无功能损害。
- 建议：删死参数/恒定三元/孤儿注释；listAll 标注测试专用或删除；未测耗时显示占位符。
- 需裁定：否

### APP2-83 [低] 关键接缝缺测试：通配挂载、查找选区、格式化字符串、枚举 min 偏移
- 位置：plugins/plugins_list.dart:98-109；liveprog/find_replace_bar.dart:77-138；liveprog/eel_editor_support.dart:361-425；liveprog/sliders/liveprog_sliders_panel.dart:639-714
- 类别：测试缺口
- 证据：现有测试覆盖插件包裹 UI、EEL 编辑器、滑块同步等，但未见针对以下接缝的用例：① `sameMountedPlugin` 空 id 通配在同包混合 id / mounted 空 id 时的多行同亮；② 查找条打开时外部选区变化不被劫持；③ 格式化含 `=` 的字符串字面量与含 `//` 的字符串不被改写；④ 枚举滑块 minVal≠0 时索引/写回映射；⑤ 重命名改扩展名与符号链接目录删除收敛。
- 影响：上述问题均可在无测试拦截下回归。
- 建议：按条补最小单元/组件测试。
- 需裁定：否


## 子分区：settings

### APP2-84 [中] Linux 输出 sink 下拉把离线/虚拟 sink 配置掩盖成「跟随系统默认」
- 位置：app/auradsp_app/lib/features/settings/panels/sections.dart:231-261
- 类别：正确性
- 证据：`value` 在配置 sink 不在 `model.linuxSinks` 时回落 `''`，可选集又排除 `linuxVirtualSinkName`（:244-245）；AuraDropdown 对不在 items 中的 value 静默显示第一项（`''`=跟随默认）。于是：①已选 sink 离线/被拔时界面显示「跟随默认」，但配置仍保留旧 sink，与 Windows 各选择器的离线兜底项口径不一致，用户无从得知也无从清除；②配置若为虚拟 sink 本人（旧配置/手改 config），界面同样显示「跟随默认」，而状态层 `linuxEffectiveOutputSink` 在其仍在 `linuxSinks` 时返回虚拟 sink 本人——反馈环配置被 UI 掩盖、无任何告警。`setLinuxOutputSink` 的拒绝只挡新写入，挡不住存量值。
- 影响：输出路由真实状态与界面不一致；虚拟 sink 存量配置可形成反馈环且不可见。
- 建议：与 Windows 面板同口径加离线兜底项；配置等于虚拟 sink 时显式告警并提供改回默认的入口（状态层有效 sink 计算亦应排除虚拟 sink，属跨分区接缝）。
- 需裁定：否

### APP2-85 [中] 驱动安装/卸载/注册/注销四个提权动作无防重入
- 位置：app/auradsp_app/lib/features/settings/panels/hardware_drivers.dart:720-735、738-753、846-860、862-876
- 类别：并发与RT
- 证据：四个 AuraChip 的 `onTap` 均为 async 且点击后不置灰、无在途旗标；状态层 `installVaioDriver`/`registerAsioDriver` 等亦无重入守卫（已核 state_audio_pipeline.dart 对应实现）。连点即并发启动两个提权脚本（两次 UAC），且共享的 `vaioActionUnverified`/`lastVaioError`/`lastAsioError` 被后完成者覆盖，两条完成通知可互相矛盾。
- 影响：驱动包并发安装/卸载竞态、状态与通知失真。
- 建议：动作在途时禁用同组 chip（或状态层加 in-flight 守卫并由 UI 读），与 APO 附加/卸载的 `isApoOperating` 口径对齐。
- 需裁定：否

### APP2-86 [中] 「清除会话记忆 / 恢复默认设置」单点即执行、无确认，且清除失败仍报成功
- 位置：app/auradsp_app/lib/features/settings/settings_system_tab.dart:58-74
- 类别：错误处理
- 证据：两个 chip 相邻排布、点击即执行；`SessionMemory.clear()` 返回 bool（失败为 false）被忽略，无条件 `postNotice(l.memCleared)`；`model.resetConfig()` 连带清会话记忆（状态层实现），误触即丢全部配置与会话，无撤销、无确认。
- 影响：误触数据丢失；清除失败时用户被告知已清除，下次启动旧会话仍被恢复。
- 建议：至少恢复默认加确认对话框；清除按返回值报成功/失败。
- 需裁定：是（是否加确认属产品行为取舍）

### APP2-87 [中] _TestSlider 无拖动取消处理，文件进度可卡死在拖动态
- 位置：app/auradsp_app/lib/features/settings/settings_test_tab.dart:66-82、372-384
- 类别：正确性
- 证据：GestureDetector 只接 `onTapDown/onHorizontalDragUpdate/onHorizontalDragEnd`，无 `onHorizontalDragCancel`。指针被系统取消（手势竞争、窗口失焦等）时 `_seeking` 永不复位，进度条冻结在 `_seekRatio` 且 seek 永不发出，直到下一次成功拖动；`onHorizontalDragEnd` 又用 build 时捕获的 `v` 而非拖动终点位置，末帧 update 未及重建时落点偏差一帧。
- 影响：测试页文件进度显示与实际播放位置脱节、定位丢失。
- 建议：补 `onHorizontalDragCancel` 复位 `_seeking`；dragEnd 用手势 details 的落点比率。
- 需裁定：否

### APP2-88 [中] APO 复合槽 chip 在已附加后仍可点，与注释声明的禁用口径矛盾（假交互）
- 位置：app/auradsp_app/lib/features/settings/panels/sections.dart:1040-1060
- 类别：契约一致性
- 证据：注释明言「附加中/已附加后点选是假交互——禁用（与附加/卸载同口径）」，但代码 `onTap` 仅在 `model.isApoOperating` 时为 null；已附加且不在操作中时仍可切换，状态层 `setApoCompositeMode` 亦无守卫。切换只影响下一次附加，用户会误以为对当前附加即时生效。
- 影响：设置与实际 APO 槽位形态不一致且无提示。
- 建议：`apoAnyAttached` 时一并禁用（按注释口径），或改注释并在气泡中明示下次附加生效——二选一须与原裁定对齐。
- 需裁定：否（注释已载明裁定，代码未跟上）

### APP2-89 [中] 桥/遥测 info map 多处强转，类型漂移即整页 build 抛错
- 位置：app/auradsp_app/lib/features/settings/panels/hardware_drivers.dart:557、559；panels/vb_theme.dart:157、165；panels/hardware_io_asio.dart:143-146、171
- 类别：错误处理
- 证据：`info['dropouts'] as int?`、`info['latenciesChanged'] as int?` 在 JSON 数字以 double 到达时抛 TypeError（同文件其余字段均用 `as num?`）；VB `peakGrp/routeState` 元素 `(e as num?)`、ASIO `dawSinkEndpoint as String?` 同型。数据来自桥/isolate 的动态 map，无 schema 保证，任一字段类型漂移即设置页整页红屏，而非单行降级。
- 影响：桥版本/字段演进时设置页不可用。
- 建议：统一走安全转换（`is num`/`is String` 判型或共用 helper），与 vaioInfo 的 `is String/is num` 判型口径对齐。
- 需裁定：否

### APP2-90 [中] 单个开关顺序调用两个状态 setter，中间态被真实应用两次

**【2026-12-13 已修复】** 状态层新增两个原子组合 setter：`setAsioChainEnabled`（输入/输出两枚使能一次落地，一次 applyPipelineChain + 一次落盘 + 一次通知）与`setManualChannelsCount`（手动档位 + 数值一次落地，不再按存量旧手动值重派）；ASIO 总闸与声道卡改单次调用，总闸挂录制 key `settings.asioChain`。验证：新增 `atomic_composite_setters_test.dart` 6 例（修前红：声道卡点 7.1 时引擎实收 `[2, 8]`），4 个变异全红；相关既有用例 81 例全绿，analyze 0。修于 `798251f5`。

**【2026-12-13 CI 补记】** 推送后 J6（Linux）上该文件「自动档派发过统一生效值后切手动」一例必现失败（三次重试一致）：用例把 Windows 的声道能力回落（端点未选/未扫到 → 8）当成了通用前提，而 Linux 只有显式选定的实体 sink 提供能力、跟随默认为 null，自动档不派发统一生效值。已在该用例里显式设定 `linuxOutputSink` / `linuxSinkChannels`，并加纯函数断言 `linuxOutputCapabilityCh(...) == 8`（与平台无关，Windows 上即可算出 Linux 分支的结果）；被测断言未动。验证：本机把产品代码的 Linux 分支强制打开后，旧用例复现同一失败（`134:7`），修后 6/6；顺序双 setter 变异仍判红；analyze 0。Linux 真机结果以推送后的 J6 为准。

- 位置：app/auradsp_app/lib/features/settings/panels/hardware_io_asio.dart:47-50；settings_audio_tab.dart:356-364
- 类别：并发与RT
- 证据：ASIO 总闸依次 `setPipelineInputEnabled(v)`、`setPipelineOutputEnabled(v)`，每个 setter 都立即 `applyPipelineChain()`+落盘+通知——开闸时先以「输入开/输出关」的中间组合拆建一次链，再以全开组合再建一次。声道卡同型：`setChannelsCountMode(1)` 先按存量旧手动值重派工作宽，随后 `setChannelsCount(v)` 再派新值，中间宽度被真实下发。
- 影响：链路双重重建（可闻断续/双倍落盘与通知）、中间声道宽短暂生效。
- 建议：状态层提供原子组合 setter（ASIO 总闸、手动声道档位+值），UI 单次调用。
- 需裁定：否

### APP2-91 [中]（存疑）Linux 模式分段与引擎信息行对残留 `system` 等越界值无防御
- 位置：app/auradsp_app/lib/features/settings/settings_audio_tab.dart:487-494；panels/vb_theme.dart:9、24-30
- 类别：平台条件
- 证据：Linux 已只剩 virtual/driver 两档，但分段控件 `selected: model.audioMode` 未做归一，`_EngineInfo._modeLabel` 对未知值原样回显裸字符串（如残留 `system`）；两处注释仍写「直选三模式」（settings_audio_tab.dart:15、vb_theme.dart:9）与两档现状矛盾。若配置归一（system→virtual）在某条恢复路径（会话回放/手改 config）漏过，界面呈无选中态且模式名裸露，提示决策 `linuxModeHintId` 亦收到越界 mode。归一是否全覆盖属状态层，本分区无法证伪，故标存疑。
- 影响：残留旧配置下模式选择不可见、状态行裸露内部标识。
- 建议：UI 侧对越界值归一显示（或断言），注释改两档；状态层归一覆盖面另行核。
- 需裁定：否

### APP2-92 [低] 多处 AuraSegmented 的 selected 可落在档位集之外，呈无选中态
- 位置：app/auradsp_app/lib/features/settings/settings_appearance_tab.dart:84-96；settings_audio_tab.dart:205-211、354、419、232（settings_test_tab.dart）
- 类别：正确性
- 证据：语言仅 zh/en/ja 三档，`model.locale.languageCode` 为其它值时无高亮；非钉死采样率 `config.sampleRate` 不在 {44100,48000,96000}（手改/未来档位）时无高亮；手动声道 `channelsCount` 不在 {2,4,6,8} 时无高亮（`shownMode.clamp(0,1)` 只钳了模式档、未钳数量档）；波形 `waveShape` 越界同型。AuraSegmented 对未命中只隐藏滑块、不报错，用户看不出当前值。
- 影响：存量/手改配置下当前值不可见，易误判设置未生效。
- 建议：各调用点对 selected 做就近归一或补越界档，与采样率钉死态已有的回落口径对齐。
- 需裁定：否

### APP2-93 [低] _CatBar 的 labels 与 _icons 长度强耦合、无断言
- 位置：app/auradsp_app/lib/features/settings/panels/sections.dart:16-22、40、76
- 类别：契约一致性
- 证据：`_icons` 固定 5 个，build 按 `labels.length` 循环并索引 `_icons[i]`；调用方传 6 个标签即 RangeError，传少于 5 个则图标静默错位。当前唯一调用方传 5 个，故仅为维护陷阱。
- 影响：新增设置分类时崩溃或图标错位。
- 建议：图标随标签一并传入，或加长度断言。
- 需裁定：否

### APP2-94 [低] 两处面板在 ListenableBuilder 之前捕获 model 快照，靠祖先全页重建掩盖
- 位置：app/auradsp_app/lib/features/settings/panels/hardware_io_output.dart:287-296；panels/hardware_drivers.dart:389-398
- 类别：死代码与冗余
- 证据：`_VaioOutputSubpanel`/`_AsioClientDriverRow` 先在 build 里读 `vaioInfo/endpoints/curEndpoint`（resp. `asioDrivers/names/curDriver/note/info`），再套 ListenableBuilder，builder 内用的是捕获值——该 ListenableBuilder 本身重建时数据不刷新。目前靠设置页顶层 ListenableBuilder 每次通知全页重建、及 HbBuilder 重建子面板才不 stale；一旦祖先做重建优化或面板被复用到别处，立即变陈旧数据，且 builder 内混读新鲜值（`model.vaioActive` 等）更易误判。
- 影响：维护陷阱，潜在陈旧显示。
- 建议：把快照读取移入 builder 内（与测试页各面板口径一致），或去掉内层 ListenableBuilder 并注明依赖祖先重建。
- 需裁定：否

### APP2-95 [低] 诊断行硬编码内部键名与英文单位，未走 l10n 且无豁免标记
- 位置：app/auradsp_app/lib/features/settings/panels/hardware_io_output.dart:250、438、445、450；panels/hardware_io_asio.dart:171；panels/hardware_drivers.dart:483、556；panels/hardware_io_input.dart:276-277、349
- 类别：契约一致性
- 证据：`fmtResyncs/phaseResyncs/paramsFailed` 为内部字段名直显，`frames/ch/bit` 单位与 `Mono/Stereo`、`AuraDSP Virtual ASIO Client Stream` 均硬编码且无 `l10n-ignore` 标记（语言自称、设备名匹配关键词等处则有标记，口径不一致）。专名类（ASIO/WASAPI/AuraDSP/GPL）不计。
- 影响：非中文 locale 下诊断行中英混杂；l10n 门禁口径被稀释。
- 建议：诊断键名走 l10n 或统一加豁免标记并注明诊断口径。
- 需裁定：否

### APP2-96 [低] _EngineEffectiveBlock 折叠态构建即请求引擎回读
**【2026-12-28 复核已完成：按设计保留，不改——收起态标题行的指示灯「绿＝主引擎有回读」是第三十七轮业主裁定，依赖 initState 这一次回读；改成「展开才请求」会让指示灯在展开前永远不亮。代价是每进一次设置页向音频 isolate 发一条 enginevalues，收起期间不轮询。待处理列表改列 §6】**
- 位置：app/auradsp_app/lib/features/settings/panels/hardware_drivers.dart:176-178、186-198
- 类别：性能
- 证据：`initState` 无条件 `requestEngineValues()`（向 isolate 发 `enginevalues` 命令），而该块默认折叠、仅调试模式显示；打开音频页即触发一次回读往返，展开时又请求一次。注释自承「首次构建时单发一次」，属有意但与「展开才轮询」的其余口径不一致。
- 影响：无谓 isolate 往返与回填通知（指示灯靠它点亮，属功能取舍）。
- 建议：若指示灯不要求即时，改为首次展开时请求；保留则注释明示指示灯依赖。
- 需裁定：是（指示灯即时性取舍）

### APP2-97 [低] Android 模式卡 UI 直写共享 config 字段、绕过 model setter
- 位置：app/auradsp_app/lib/features/settings/settings_audio_tab.dart:597-600
- 类别：契约一致性
- 证据：`model.config.rootlessExclusiveNoticeSeen = true; model.persistRoutingChange();` 由 widget 直接改共享 ConfigManager 托管的 config 对象再借 model 落盘，与本分区其余设置一律经 model setter 的口径不一致；config 对象被 resetConfig 替换时此类直写引用亦易踩空。
- 影响：状态耦合、落盘口径分散，后续迁移/审计易漏。
- 建议：收进 model 方法（如 `markRootlessExclusiveNoticeSeen()`）。
- 需裁定：否

### APP2-98 [低] 近期新增的声道钳制说明行无 widget 测试覆盖
- 位置：app/auradsp_app/lib/features/settings/settings_audio_tab.dart:398-409
- 类别：测试缺口
- 证据：`843c9c5b..HEAD` 新增手动档钳制说明分支（pinned/auto/manual 三分支优先级 + `effectiveManualChannelCount < channelsCount` 条件），仓库内仅 `test/chcap_mode_matrix_test.dart` 测了 model 层 `effectiveManualChannelCount` 数值，未见断言该说明行出现/不出现的 widget 测试（grep `channelCountClampedDesc` 于 test/ 无命中）。同期 CatBar 几何改动则有 `test/debug_trace_geometry_test.dart` 覆盖。
- 影响：分支优先级回归（自动档误显钳制行等）无门禁拦截。
- 建议：补声道卡三分支 widget 测试（已有 `buildChannelCardForTest` 入口）。
- 需裁定：否

### APP2-99 [低] Android 独占模式说明框与 Shizuku 入口可连点叠加
- 位置：app/auradsp_app/lib/features/settings/settings_audio_tab.dart:583-603、671、776-786
- 类别：并发与RT
- 证据：`_pickMode` 为 async 且磁贴点击无在途禁用，快速连点 rootless 磁贴可叠出多个说明对话框，逐个确认后重复 `setAudioMode`；Shizuku「打开」chip 同型，连点重复拉起外部 App 并重复延迟刷新。后果轻于 APP2-85（无提权），故低。
- 影响：对话框叠加、重复模式切换与探测刷新。
- 建议：`_pickMode` 加在途旗标；chip 动作期间禁用。
- 需裁定：否


## 子分区：visualizer styles/controllers/models/shaders

### APP2-100 [高] CyberGrid/PulseOrb 在 bands 为空时 paint 内崩溃（clamp 下限>上限）
- 位置：styles/style_cyber_grid.dart:106；styles/style_pulse_orb.dart:94
- 类别：正确性
- 证据：两处都先算 `(u * (bands.length - 1)).round().clamp(0, bands.length - 1)`，空表时即 `clamp(0, -1)`，Dart `num.clamp` 在 lower>upper 时抛 ArgumentError；`bands.isNotEmpty ? ... : 0.0` 的守卫写在 clamp 之后，救不回来。校准：viewport 中 spectrum 为空时 cava `process` 返回 `const []`、peak `update` 返回 `const []`，renderedBands 即空表——启动/无音频帧切到这两风格即在 paint 抛错。
- 影响：绘制线程异常，画面中断/红屏（debug）。
- 建议：先判空再算索引，或 `clamp(0, math.max(0, bands.length - 1))`；补空表 paint 测试。
- 需裁定：否

### APP2-101 [中] 三频提取守卫 `>=16` 却访问 bands[28]，16~28 段输入越界崩溃
- 位置：styles/style_pulse_orb.dart:76-79；styles/style_gpu_shader.dart:75-78；styles/style_milkdrop.dart:117-124
- 类别：正确性/契约一致性
- 证据：三处均为 `if (bands.length >= 16)` 后读 `bands[20]/[24]/[28]`。当前 config 把 barCount 钉死 32/64（core/visualizer_types.dart:402）故生产暂不触发，但 CavaFeatureEngine 自称支持 16~128 段（controllers/cava_feature_engine.dart:7,57 clamp(16,128)），画笔公开 API 也不声明最小长度；任一调用方按引擎契约喂 16 段即 RangeError。
- 影响：契约不一致的潜伏崩溃，改 barCount 档位即引爆。
- 建议：守卫改 `>=29`，或按比例取段（见 APP2-107 一并修）。
- 需裁定：否

### APP2-102 [高] Tornado 色相用 clamp 而非取模，约一分钟后全部粒子饱和成峰值色

**【2026-12-13 复核已完成】** 修复在 `0ce9135d`（色相取模）与 `03de232c`（高度主导的有序色环，`66103db0` 同主题在先）：`tornadoHueIndex` 沿闭合色环取模，`_flow` 不再让色相饱和到 LUT 末端。遗留的黄金图基线也已于同日恢复：`e45068ab` 因基线过期把 `tornado_fixed_time` 单用例 skip 隔离，现已在开发机再生 PNG 并解除 skip。先复现红（11.29%，17346 像素不一致），新旧对比确认不是渲染损坏——亮度图相关系数 0.995、亮区重心偏移不到 2 像素、左右远端背景逐像素零差异、99% 的差异像素在漏斗区内；变化只在粒子配色（有颜色的粒子像素 306 → 1130，色带沿高度绕环 0.36 → 0.74 圈），即本条修复的预期效果。两遍再生逐字节一致，色带宽度与顶部淡出两条变异均判红，该文件 18/18 全绿。提交号见本行 blame。

- 位置：styles/style_tornado.dart:575-585（hue 计算）、346（`_flow` 累积）
- 类别：正确性
- 证据：`hue = ((colorPhase + u*0.32 + _flow*0.025 + colorShift + colorPulse) * 255).round().clamp(0, 255)`。`_flow` 单调累积（约 0.5·speedFactor/s），`_flow*0.025` 约 60~80 秒后单独即 >1，此后所有粒子 hue 恒 255 = LUT 末端 peak 近白色，注释宣称的「色环随音频流动」永久失效；且 colorPhase∈[0,1)、u·0.32、colorShift 叠加使相当一部分粒子从首帧起就已饱和。`_flow` 仅在 time 回退 `_reset()` 时清零，正常播放不回退。
- 影响：长播后龙卷风变纯白/峰值色，与主题脱钩，属数据错级视觉缺陷。
- 建议：色相先 `% 1.0` 再映射 0~255（LUT 本已按闭合色环设计，657-688 行注释）。
- 需裁定：否

### APP2-103 [中] StaticGridPainter 极坐标网格用填充 Paint 画同心圆，网格变实心盘
- 位置：styles/visualizer_static_grid.dart:24,31（`_gridPaint` 未设 style，默认 fill）、140-143（drawCircle×4）
- 类别：正确性
- 证据：动态版 GoniometerPainter 构造时明确 `_gridPaint..style = PaintingStyle.stroke`（style_goniometer.dart:58-60），静态版漏设。drawCircle+fill 画出 4 个实心盘（半径递增、后画覆盖先画），最终是一整盘 palette.grid 色（alpha≈0x1A）盖住中心区，而非 4 条参考圈。文件头注释称「与内联网格像素一致」，实际不一致；`_axisPaint` 颜色也与内联版不同（grid alpha 0.4 vs primary alpha 0.18，static_grid:32 vs goniometer:61-63）。
- 影响：相位仪静态网格层（生产路径，dispatcher 传 showGrid:false 走此层）画面多一层色盘、参考圈不可见。
- 建议：`_gridPaint` 设 stroke；轴色与内联版对齐或删像素一致注释。
- 需裁定：否

### APP2-104 [中] NaN/Infinity 输入永久毒化 CAVA/Peak/Waveform 状态，无自愈
- 位置：controllers/cava_feature_engine.dart:154-187；controllers/peak_physics_engine.dart:77-113；controllers/waveform_synthesizer.dart:85-118；styles/style_milkdrop.dart:143-151,166-168；styles/style_atmosphere.dart:106-110；styles/style_tornado.dart:308-317
- 类别：正确性/错误处理
- 证据：CAVA 的 `_cavaMem/_cavaPeak/_prevOut` 一旦写入 NaN（或 Infinity 进 `_cavaMem`），后续有限输入也算不出有限值（NaN 参与的比较恒假、积分恒 NaN），输出恒 NaN 直至 reset，而分区外无 reset 调用方；Peak 的 `_peaks` 变 NaN 后 `t >= _peaks[i]` 恒假、永不恢复，`_renderedBands` 同理；Waveform 的 `_smoothed*` 被 NaN 电平/频段/sensitivity 毒化后波形恒 NaN（`clamp` 对 NaN 返回 NaN）；Milkdrop `_smoothedBass` NaN 后 `bgStep` 的 `.round()` 在 paint 内抛 UnsupportedError；Atmosphere bass NaN 时 `level` 的 floor/clamp 链同样产出 NaN 索引风险；Tornado 只清洗 bands 不清洗 sensitivity，NaN sensitivity 毒化全部平滑量与粒子位置。对照组：Fluid/Tornado 对 bands 做了 isFinite 清洗（style_fluid.dart:413,520-524），说明本层预期输入不可信，但 controllers 三件套未做。
- 影响：引擎侧一帧坏数据（DSP 异常/电平 NaN）即可让可视化永久冻结/消失，重启 App 才恢复。
- 建议：入口统一清洗（非有限→0），或状态写回前 isFinite 守卫；sensitivity/level 参数同样清洗。
- 需裁定：否

### APP2-105 [中] 帧率假设三处写死 60fps，与实际 33ms 时间轴（约 30fps）不符，物理速度减半
- 位置：controllers/cava_feature_engine.dart:19,147（`_framerate=60` final，framerateMod 恒 1）；controllers/peak_physics_engine.dart:22,96（hold 16 帧注释称 260ms）；controllers/waveform_synthesizer.dart:94-118,129（平滑 alpha 与相位增量均按调用计）；styles/style_fluid.dart:272-274（haze 速度注入不乘 dt）；styles/style_tornado.dart:280-297（trail 历史按帧移位）
- 类别：正确性/契约一致性
- 证据：stage 时间轴周期 33ms（views/visualizer_stage.dart:130，校准引用），spectrum 亦按此节奏。CAVA 重力/积分/AGC、Peak 悬停与下落、Waveform 相位与平滑全部按「每调用一帧、60fps」调参，实际步进率一半，跌落/悬停时长翻倍（Peak 注释 260ms 实为约 533ms）。Fluid 主体 dt 化但 `_injectHaze` 的 `_v/_u` 注入每步定量，Tornado 拖尾间距随帧率变化（120Hz 与 30Hz 拖尾长度差 4 倍）。Fluid/Milkdrop/Tornado 主体已 dt 化，证明正确口径在本仓存在。
- 影响：手感参数与注释/调参预期系统性偏差；换刷新率设备观感再变。
- 建议：process/update 接收 dt（或真实 framerate），物理量按秒标定。
- 需裁定：是（改标定会改变现有观感，需确认以哪档为准）

### APP2-106 [中] sensitivity 被二次叠加且各风格配置字段覆盖不一致
- 位置：styles/visualizer_painter_dispatcher.dart:84-188
- 类别：契约一致性
- 证据：viewport 已用 `manualSensitivity: config.sensitivity` 过 CAVA、WaveformSynthesizer.update 也吃 sensitivity（校准引用 viewport build），dispatcher 又把 config.sensitivity 传给 GpuShader/Milkdrop/Tornado/ProjectM-fallback 二次乘入——这四风格灵敏度实际是平方关系，其余风格（bars/cyber/pulse/osc/gonio/fluid）只吃一次。反之 bloom 对 gpu/milkdrop/projectM 完全无效，lineWidth 对 bars/fluid/tornado/gpu 无效，showGrid 对 cyber/pulse 无效，fluid 连 sensitivity 入参都没有。UI 上同一滑杆在不同风格下效果量级/有无不一致。
- 影响：用户调参预期被破坏；后续加风格易继续复制不一致。
- 建议：明确每字段的唯一作用层（数据层或画笔层），dispatcher 注释登记每风格支持矩阵。
- 需裁定：是（产品语义：滑杆在各风格应否等效）

### APP2-107 [中] 三频/频段索引写死 32 段布局，64 段档下 bass/mid/treble 全部错位
- 位置：controllers/waveform_synthesizer.dart:101-118（索引 1-3/10-14/22-26）；styles/style_pulse_orb.dart:76-79；styles/style_gpu_shader.dart:75-78；styles/style_milkdrop.dart:117-124（索引至 28）
- 类别：契约一致性/正确性
- 证据：barCount 有 32/64 两档（drawer SegmentedButton，校准引用）。64 段时上述固定索引只覆盖低半区，「treble」实际取中频，波形合成的泛音配比、光环/着色器/星芒的高频响应全部偏低；16 段时 Waveform `_bandAt` 把 mid/treble 全钳到最后一档，三频同源。对照组 Atmosphere（n~/8）、Fluid/Tornado（比例分段）已按比例取。
- 影响：64 档下多风格高频不跟音乐，与 bars 风格观感脱节。
- 建议：按 bands.length 比例分段取均值。
- 需裁定：否

### APP2-108 [中] 图集 release 与解码竞态：旧代次 finally 清掉新代次 _loading、旧失败永久毒化
- 位置：styles/visualizer_sprite_atlas.dart:94-137
- 类别：并发与RT/错误处理
- 证据：`releaseImage()` 把 `_loading=null` 并代次+1；此后 `ensureImage()` 可启动新代次解码，旧代次 `_loadAsset` 的 `finally { _loading = null; }`（133-135）无条件执行，会清掉新代次的在飞标记，下一次 paint 又启动第三份并发解码。旧代次若抛错，catch 无条件 `_failed=true`（132），即使新代次已成功/在飞，精灵层仍被永久关闭（ensureImage 见 _failed 直接返回），且 releaseImage 文档明说不动失败标记，无恢复路径。另 `codec.dispose()`（121）只在 getNextFrame 成功后执行，getNextFrame 抛错时 codec 不释放。
- 影响：窗口隐藏/恢复（main.dart:272 调用 release，校准引用）与解码时序叠加时，fluid/tornado 精灵层可能本进程永久消失或重复解码。
- 建议：finally/catch 只在代次仍为当前时写状态；codec 用 try/finally 释放。
- 需裁定：否

### APP2-109 [中] 图集就绪无通知、Fluid/Tornado 无图集时整屏空白且失败永久
- 位置：styles/visualizer_sprite_atlas.dart:60-92（非 Listenable）；styles/style_fluid.dart:918-921；styles/style_tornado.dart:436-439
- 类别：错误处理/契约一致性
- 证据：`VisualizerSpriteAtlas` 不是 ChangeNotifier，解码完成不触发重绘，靠下一帧时间 tick 顺带画出；暂停/静态帧下图集到了也不上屏。Fluid paint 在 atlas 为 null 时直接 return 且不画 backgroundColor（该参数只进颜色表），viewport 又不给 fluid 配 backdrop/ambience（校准引用），解码期/失败后整屏空白；Tornado 同理（仅剩 backdrop）。`_failed` 置位后本进程永不重试（文档明示），一次资产损坏=两风格永久空白，无降级绘制。对照组 GpuShader 有 fallback 渐变+notify。
- 影响：首帧闪空、资产异常时风格「死了」且无提示。
- 建议：图集做 Listenable 或由视口订阅；两风格加廉价 fallback（底色/渐变）。
- 需裁定：是（永久关闭是否为既定产品口径）

### APP2-110 [中] GPU 着色器失败永久不重试，shaderFor 有副作用且不通知，缓存 shader 从不 dispose
- 位置：shaders/gpu_shader_service.dart:49,65-85,87-134；styles/style_gpu_shader.dart:45-47
- 类别：错误处理/内存安全
- 证据：`ensureCompiled` 见 failed 直接返回 false，`initialize` 失败后 `_initialized=true` 再调只回 isReady，无任何重试入口——一次瞬时失败（资产/驱动）本进程永久 fallback。`shaderFor` 是看似纯读的 getter 式方法，却会创建 FragmentShader、失败时改状态写 _errors 且不 notifyListeners；`rendererKind` getter 调用它，读属性即产生原生对象。`_shaderCache` 的 FragmentShader 与 service 本身（ChangeNotifier 单例）从无 dispose 路径，test 工厂实例同样泄漏。`isReady` 要求四类全 compiled，与「按需只编一类」的 ensureCompiled 口径互相矛盾，initialize 后若只编过一类 isReady 恒假。
- 影响：着色器风格可能永久降级且无恢复；状态观察者收不到 shaderFor 失败通知。
- 建议：失败可重试（或显式 reset）；shaderFor 副作用与通知对齐；补 dispose。
- 需裁定：是（永久降级口径）

### APP2-111 [中] Fluid 颜色表 alpha 在 bloom>0.5 时超过 1.0
- 位置：styles/style_fluid.dart:1043-1046
- 类别：正确性
- 证据：`alpha = pow(rampSpanT, exp) * (0.95 + bloom * 0.1)`，rampSpanT 在 t 接近 1 时为 1，bloom 合法范围 0~1（core 配置 clamp，校准引用），bloom=1 时 alpha=1.05，`base.withValues(alpha: 1.05)` 在 debug 触发 Color alpha 断言（paint 路径崩溃），release 靠 toARGB32 钳制侥幸。同文件其他 alpha 均有 clamp，此处漏。
- 影响：辉光拉满+切流体，debug 必崩；release 核心浓度 alpha 饱和与设计曲线不符。
- 建议：alpha clamp(0,1)。
- 需裁定：否

### APP2-112 [中] Bars/Oscilloscope/Goniometer 无时间轴无 repaint listenable，shouldRepaint=true 在单层包装下失效（存疑）
- 位置：styles/style_spectrum_bars.dart:163；styles/style_oscilloscope.dart:115；styles/style_goniometer.dart:150（均 shouldRepaint=>true 且不实现 VisualizerTimeAware、未传 super(repaint:)）
- 类别：契约一致性/性能
- 证据：viewport 单层包装 `_SingleLayerPainter.shouldRepaint` 只比 main/backdrop/ambience/grid 身份，mainTime 仅当 delegate is VisualizerTimeAware 时才传（校准引用 viewport:702）。这三画笔身份被缓存复用、数据列表原地更新，spectrum 新帧只触发 ListenableBuilder 重建，包装层 shouldRepaint 为假，实际重绘靠 ambienceTime 的 10Hz tick 顺带驱动——即数据驱动风格被氛围节流封顶约 10fps，shouldRepaint=>true 给人「每帧重绘」的错觉。存疑点：RenderCustomPaint 对 repaint listenable 身份变化（每 build 新 Listenable.merge）是否额外 markNeedsPaint 未实测，若是则本条降为卫生问题。
- 影响：柱状/示波/相位三风格帧率可能只有氛围的 10Hz，瞬态跟随迟钝。
- 建议：实测确认；三画笔实现 TimeAware 或给包装层传 spectrum listenable。
- 需裁定：否

### APP2-113 [中] CyberGrid 的 animationTime 从未被 paint 读取，却因 TimeAware 每帧全屏重绘
**【2026-12-28 已修复：CyberGridPainter 删除 animationTime 字段／构造参数／setVisualizerTime，不再实现 VisualizerTimeAware（视口不再为它挂时间轴），dispatcher 不再传 time；测试 visualizer_refactor_test「cyberGrid is data-driven」，变异（重新接上协议）判红】**
- 位置：styles/style_cyber_grid.dart:9-72（字段与 setter）、74-160（paint 全文无 animationTime 引用）
- 类别：性能/死代码与冗余
- 证据：grep 确认 animationTime 仅出现在声明/构造/setter。实现 VisualizerTimeAware 使 viewport 为其挂时间轴（基类文档第 5 条明说纯数据驱动不要实现，否则按帧率空转重绘），静音/暂停数据不变时仍每 tick 重算 14×65 网格+贝塞尔全屏重绘。地形本身只随 bands 变。
- 影响：无谓 CPU/GPU 占用，与本仓内存/帧率纪律相悖。
- 建议：要么让地形真正用时间（滚动相位），要么去掉 TimeAware。
- 需裁定：是（是否要时间动画属视觉设计）

### APP2-114 [低] CAVA 死计算与参数卫生：cutoffs/eqWeights/framerate 恒定、nr=1 冻结、内部表可变外泄
- 位置：controllers/cava_feature_engine.dart:19,27-31,48-66,97-120,134-147
- 类别：死代码与冗余/契约一致性
- 证据：`_cutoffs` 算完从不读（lowCutOff/highCutOff 参数因此无效，非法值如 low>=high 产生 NaN 也无人发现）；`_eqWeights` 恒 1.0 仍逐帧乘；`_framerate` final 60 使 framerateMod/gravityMod/integralMod 全为常量表达式。viewport 每 build 调 `configure(barCount:)`，每次重跑 `_computeLogBands` 的 33 次 pow（校准引用）。`noiseReduction=1.0` 在 clamp 允许范围内，但积分式 `mem*1 + val*0` 使输出永久冻结在初值。`processedBands` 与 process 返回值都是内部 `_cavaOut` 本体，调用方可改写/长期持有别名（对照 Peak 的 UnmodifiableListView）；空输入返回 `const []` 与正常长度契约不一致。manualSensitivity 负值/NaN 不清洗（与 APP2-104 同源）；autosens 的 silence 判定在增益前，quiet-but-not-silent 时 _sens 一路涨到 50，爆音来时以 2%/帧缓慢回落。
- 影响：维护误导（以为分频边界在生效）、小额逐帧浪费、API 易误用。
- 建议：删死表或让其真正生效；configure 仅在参数变化时重算；nr 上限 <1；返回只读视图。
- 需裁定：否

### APP2-115 [低] PeakPhysicsEngine 参数未校验：targetBands<=0 崩、gravity/decay 越界行为怪异、返回值名实不符
- 位置：controllers/peak_physics_engine.dart:42-58,60-119
- 类别：正确性/契约一致性
- 证据：`targetBands` 负数时 `List.filled(负数)` 抛 RangeError，0 时返回空 peaks 但 renderedBands 亦被清零；gravity/decay 不 clamp（decay>2.2 时 falloffBase 靠 max 兜底、gravity 负值靠 clamp 兜底，均无文档）。`update` 返回的是 peaks 视图而非 renderedBands，调用方须另读 getter，易误用。`_ensureSize` 以 `_peaks.length` 为准判等，其余四表若被外部经 debug/别名改长则不一致（当前无此路径，存疑）。
- 影响：API 误用即崩或静默错位。
- 建议：入口 assert/clamp；返回值改名或文档明示。
- 需裁定：否

### APP2-116 [低] WaveformSynthesizer 相位回收 1e7 非 2π 整数倍，注释称无跳变实则跳变
- 位置：controllers/waveform_synthesizer.dart:121-137
- 类别：正确性
- 证据：注释刚论证完「非整数倍相位因子使归零跳变」，回收却写 `if (_phase > 1e7) _phase -= 1e7;`，1e7 不是 2π 整数倍，基波与 1.3/1.8 倍谐波同时跳相；按 0.06 rad/帧、30fps 约 64 天连续播放触发一次。fillPcm 的回收用了 `2π*1e6` 是对的，两处口径不一致。另 fillPcm 左右声道共用同一 yRaw 仅幅度不同（无 phaseDiff），projectM 收到的是双单声道；静音判定用平滑量精确等于 0，衰减尾巴永不精确归零时持续合成极小信号。
- 影响：极长会话一次可见跳变；PCM 立体声宽度为零。
- 建议：回收量取 2π 整数倍；fillPcm 加左右相位差（若需）。
- 需裁定：否

### APP2-117 [中] Milkdrop 螺旋模式逐帧分配 Paint 与 Color.lerp，与本文件零分配纪律矛盾
- 位置：styles/style_milkdrop.dart:291-344（`final glow = Paint()` 在 paint 路径、每臂 Color.lerp+withValues）、148-190（尺寸变化时一次建 32+1 个 Shader）、337-344
- 类别：性能
- 证据：文件头与多处注释强调零逐帧分配、颜色预计算，`_paintPolarSpiral` 却每帧新建 Paint 并做 3 次 Color.lerp；窗口拖拽 resize 时背景 32 阶 Shader+shimmer 每尺寸重建一整套（glow 32 阶在半径变化>1 时重建，拖拽中近乎每帧），正是基类文档警告的 Skia 原生对象 churn。shimmer 的 Rect.fromCenter 每帧新建（187-190）与「全屏矩形按尺寸缓存」注释矛盾。dt 平滑状态在 paint 内推进且 dt 下限钳 0.001，同一时刻重复 paint（如截图/重排）也会推进平滑，绘制非幂等。
- 影响：螺旋模式（waveMode=1 的预设）持续原生分配；resize 拖拽卡顿。
- 建议：glow Paint 字段化、臂色预计算三色表；Shader 阶数或重建节流。
- 需裁定：否

### APP2-118 [低] Fluid 时间步进边界：>250Hz 永不推进、144Hz 超速、NaN 时间照常推进
- 位置：styles/style_fluid.dart:389-401（_consumeDelta）、211-216
- 类别：正确性
- 证据：`raw < 0.004` 返回 0 且已更新 `_lastTime`，刷新率高于 250Hz 时每帧 dt 都被丢弃、模拟永冻；144Hz 时 raw≈0.0069 被 clamp 下限抬到 0.008，模拟快约 15%；首帧 time=NaN 时 `_lastTime=NaN` 并返回 1/60，此后每帧都走首帧分支以 1/60 推进（时间源坏了画面照动）；首帧 time=Infinity 后 raw 恒 NaN、模拟永冻。paint 内 step 使绘制有副作用（同 timestamp 已守卫，异 timestamp 的额外 paint 推进模拟）。
- 影响：高刷设备流体速度偏差/冻结。
- 建议：累积不足一帧的 dt 而非丢弃；非有限 time 直接返回 0。
- 需裁定：否

### APP2-119 [低] Fluid 颜色表缓存键缺 primary/secondary、精灵缩放不顾宽高比、低染料重播种
- 位置：styles/style_fluid.dart:918-1057
- 类别：正确性/死代码与冗余
- 证据：缓存键只比 bloom/peak/background/gradient，gradient 为空或单色时回退用的 primary/secondary 变化不会使表失效，旧色残留。spriteScale 取 max(cellW,cellH)，32×18 固定网格在极端宽高比下单轴过度重叠、另一轴留缝。`total` 过低时置 `_primed=false` 并整帧不画，下一 step 重新播种（rng 继续推进），静音/低能量时可能周期性闪烁重撒。文档头仍写「128×72 像素解码、72KB、8 次 Jacobi」，与现行精灵渲染+自适应 5~12 次迭代不符；`_project` 实为原地 Gauss-Seidel 而非注释的 Jacobi；pressureIterations 测试入参不 clamp，传大值可让 paint 长时间阻塞（仅测试缝）。
- 影响：换主题偶发旧色、异形窗口观感、文档误导维护。
- 建议：缓存键纳入回退色；文档同步；测试缝 clamp。
- 需裁定：否

### APP2-120 [低] Tornado 每帧为 debug 指标做全量统计与 NaN 填充、双重投影、bloom 触发无谓 LUT 重建
- 位置：styles/style_tornado.dart:363,402-427（_measureDistribution 每 step 全量）、457-458（head/trail 屏幕坐标每帧填 NaN）、460-490（先投影一遍再在 _renderParticle 重投影）、655-688（_lutBloom 只作缓存键、bloom 不参与 LUT 生成）、657（palette 用 identical 而非 ==）
- 类别：性能/死代码与冗余
- 证据：900 粒子的 mirrorBins/质心统计仅供 debugMetrics，生产每帧照算；两块屏幕坐标缓冲每帧填 NaN 仅供测试读；深度排序前投影一遍、渲染时同粒子再投影。bloom 滑杆拖动时每 tick 重建 256 项 LUT 但结果与 bloom 无关（bloom 对粒子本体实际无效，仅 backdrop 用）。palette 值相等但非同一实例时也重建 LUT。
- 影响：逐帧 CPU 浪费，与零分配/高性能定位相悖；bloom 对龙卷风本体无效属 APP2-106 的一例。
- 建议：debug 统计按需计算（getter 内或 kDebugMode）；LUT 缓存键去掉 bloom、palette 用 ==。
- 需裁定：否

### APP2-121 [低] 示例画笔 RingSpectrumPainter 随生产代码出货且自身契约不完整
- 位置：styles/visualizer_painter_example.dart:1-119
- 类别：死代码与冗余
- 证据：全仓无引用（grep lib+test 仅自身），未接入枚举，属模板/示例代码混入生产包。且示例本身有坑：segments<=0 时构造期 `Float32List(segments*2)` 先崩、paint 里的守卫够不着；继承基类 shouldRepaint 不比 bands/time/segments/radiusScale，照抄接入普通 CustomPaint 会画面冻结（见 APP2-122）；颜色只在 onCanvasSizeChanged 设置，palette 变化靠视口重建实例这一外部约定未在示例中明示。
- 影响：包体积与维护面；后来者照抄踩坑。
- 建议：移至 docs/tool 或加测试真正接入；至少修示例守卫与 shouldRepaint。
- 需裁定：是（保留为模板的去留）

### APP2-122 [低] VisualizerPainterBase 契约靠外部约定：buildPaint 不强制、shouldRepaint 不含数据/时间
- 位置：styles/visualizer_painter_base.dart:39-111
- 类别：契约一致性
- 证据：基类不调 buildPaint（子类忘调则 late 字段未初始化、首帧 LateInitializationError），无 assert 兜底；shouldRepaint 只比 palette/bloom/sensitivity，数据列表与 time 原地更新时恒假——在 viewport 单层包装+时间轴下成立，但任何人按普通 CustomPainter 用法（每帧新实例）即冻结，基类文档未把「必须有外部 repaint 驱动」写成硬性前提。onCanvasSizeChanged 仅在 paint 内尺寸变化时触发，零尺寸帧不触发。
- 影响：新风格接入易踩冻结/未初始化坑。
- 建议：文档明示前提或基类提供 repaint listenable 注入点。
- 需裁定：否

### APP2-123 [低] 静态网格绘制函数的缓冲长度契约未声明，超长缓冲画残留线段
- 位置：styles/visualizer_static_grid.dart:27,71-169；styles/style_goniometer.dart:46,141-151
- 类别：契约一致性
- 证据：paintBarsGrid 写 24 个 float、paintOscilloscopeGrid 写 52、paintPolarGrid 写 16，但都把整个传入缓冲提交 drawRawPoints；StaticGridPainter 缓冲 64 float、Goniometer 32 float，尾部零线段（退化、不可见）每帧照提交。若同一缓冲先后喂不同函数（如先示波 52 后柱状 24），尾部残留旧线段会被画出。函数不校验缓冲最小长度，传短了直接 RangeError。
- 影响：当前生产路径仅浪费提交；复用方式变化即出残影。
- 建议：按实际写入长度 sublistView 提交或清零尾部；文档标注最小长度。
- 需裁定：否

### APP2-124 [低] 小画笔守卫缺口：Bars 窄宽溢出/空渐变、Oscilloscope 假定双声道等长、Goniometer 圆点被轨迹盖住
- 位置：styles/style_spectrum_bars.dart:88-111；styles/style_oscilloscope.dart:64-95；styles/style_goniometer.dart:108-138
- 类别：正确性
- 证据：Bars 的 barWidth 下限 2.0，barCount 大/窗口窄时 actualTotalSpan>width，leftOffset 为负、两端柱子画出画布外被裁（64 段窄窗可见）；palette.gradient 为空时 LinearGradient 断言崩（Fluid/Tornado/Nebula 都做了空守卫，Bars 没有）；height<4 时 h 为负靠 h>0.5 守卫侥幸不画。Oscilloscope 只取 n=waveL.length 就索引 waveR，waveR 更短即越界（合成器恒 384 等长，属 API 契约未声明）。Goniometer 采样圆点在轨迹 Path 绘制之前逐个 drawCircle，随后 glow+trace 两遍盖住，圆点基本不可见且逐点提交。
- 影响：极端尺寸/自定义 palette 下崩或裁切；无谓绘制。
- 建议：barWidth 允许 <2 或按宽钳制段数；gradient 空回退；n 取双声道 min；圆点后画或删。
- 需裁定：否

### APP2-125 [低] GpuShaderPainter 死代码与 uniform 契约无防护
- 位置：styles/style_gpu_shader.dart:45-64,72-148
- 类别：死代码与冗余/错误处理/平台条件
- 证据：`statusDescription` 英文硬编码字符串全仓无 UI 引用（仅 rendererKind 被测试引用），若将来上 UI 违反 l10n 铁律；`_drawFallback` 的 mid 参数从未使用；paint 无条件 setFloat(0..13)，与四份 .frag 当前 uniform 布局一致（已核 shaders/*.frag），但任一 frag 改 uniform 数/顺序时 setFloat 越界在 paint 内抛错且无捕获、无契约测试在本分区内；time 以 float32 uniform 传入，长会话（数小时）后精度退化、sin 抖动。
- 影响：维护陷阱；着色器改版即崩。
- 建议：删 statusDescription 或走 l10n；setFloat 包守卫或加 uniform 契约测试；time 取模后传入。
- 需裁定：否

### APP2-126 [低] ProjectMPainter 拉伸帧不顾宽高比、dispatcher 空路径永不走原生（存疑）
- 位置：styles/style_projectm.dart:27-51；styles/visualizer_painter_dispatcher.dart:154-189
- 类别：正确性/契约一致性
- 证据：drawImageRect 把原生帧整幅拉伸到画布，帧与画布宽高比不同即变形（bridge 是否恒按画布尺寸出帧在本分区外，未核，存疑）；paint 无零尺寸守卫。dispatcher 中 milkdropPresetPath 为空时 preset 取 builtInPresets.first（空表则 .first 崩）且即使 bridge 已加载也不走 ProjectMPainter——默认路径下原生 projectM 是否永不启用取决于分区外是否总回填路径，存疑。fallback 在原生帧期间不更新平滑状态，切回时 dt 被钳 0.1 尚可接受。
- 影响：可能的画面拉伸/原生路径闲置。
- 建议：按宽高比 letterbox 或确认 bridge 出帧尺寸契约；空路径分支加注释说明。
- 需裁定：是（默认预设走原生还是程序化属产品口径）

### APP2-127 [低] 图集烘焙代码随运行期出货、静态切片可变、母线函数 NaN 域未声明
- 位置：styles/visualizer_atlas_bake.dart:1-372；styles/visualizer_sprite_atlas.dart:8,54-83
- 类别：死代码与冗余/内存安全
- 证据：paintVizAtlas 及全部 _bake* 仅离线生成器使用，却因与布局同文件被运行期 import（release 靠 tree-shaking 剔除，debug 全量在包）。SpriteSlice.rect 是公开可变 Float32List、starTiers 是公开可变 List，任一调用方改写即污染全局图集布局。radiusAt(u) 在 u<0 时 pow(负数,1.06)=NaN，u>1 外推无钳制，契约未声明。_bakeBlob 三个 blob 共用种子 424242，内部斑纹同构缩放，近看可辨重复；strength 参数恒传 1.0 为死 generality。图集 1024² 实际占用仅至 y=832、x=800，常驻纹理预算注释按整图计无误但布局浪费约三成。
- 影响：维护面与误改风险；视觉重复纹理。
- 建议：布局与烘焙拆文件；rect/starTiers 不可变包装；radiusAt 钳 u。
- 需裁定：否

### APP2-128 [低] VisualizerPalette.gradient 可变列表参与 ==/hash，外部改写破坏缓存键
- 位置：models/visualizer_themes.dart:8-115；models/visualizer_types.dart:1-6
- 类别：契约一致性
- 证据：palette 的 ==/hashCode 依赖 gradient 内容，但字段是普通 List，system 主题每次 resolve 新建可变表；调用方若原地改表，hash 变化使 viewport 的 delegate/backdrop 缓存键（校准引用）与 Tornado identical 判断、Fluid 颜色表比对全部失真。const 主题的 gradient 是 const 列表不可改，两类主题行为不一致。visualizer_types.dart 仅 re-export 的迁移壳仍在，属可接受但应在登记中可见（无问题，仅覆盖说明）。
- 影响：潜伏的缓存失效/旧色问题，当前无改表调用方。
- 建议：构造时 List.unmodifiable 包装（const 构造需取舍）或文档声明不可变。
- 需裁定：否

### APP2-129 [低] Atmosphere 能量未钳制、逐点 drawCircle 提交
- 位置：styles/style_atmosphere.dart:92-163
- 类别：性能/正确性
- 证据：bass/activation 不 clamp，bands>1（CAVA 输出已钳 1，属上游保证）时 horizon strokeWidth 与 alpha 查表靠各自 clamp 兜底，level 计算 `(activation*8).floor().clamp(0,8)` 在 activation 为 NaN 时抛错（并入 APP2-104）。64 个微尘逐个 drawCircle 提交，未用 drawRawPoints 批量（半径逐点不同是原因，但可按半径分档如 PulseOrb 分组）；当前 10Hz 节流下成本可接受。shouldRepaint=>true 在单层包装下同样不决定重绘（见 APP2-112），属误导性声明，多画笔同此（cyber/pulse/fluid/tornado/milkdrop/gpu 均恒 true，靠时间轴驱动时无害、数据不变时靠包装层身份比较挡住）。
- 影响：小额性能与可读性。
- 建议：入口钳 bass；shouldRepaint 口径在各画笔注释统一说明。
- 需裁定：否

### APP2-130 [低] Dispatcher 在构造画笔时触发着色器编译副作用，ProjectM 预设取 .first 无空守卫
- 位置：styles/visualizer_painter_dispatcher.dart:39-43,82-152,154-162
- 类别：错误处理/契约一致性
- 证据：buildVisualizerPainter 名义上是纯构造，却 unawaited 触发 ensureShader 编译，调用方在 build 期调用即产生异步副作用且失败被 service 内部吞掉（swallow+状态位），dispatcher 层无从知晓；同一风格每次重建 delegate 都重复调用（service 内幂等，成本低）。builtInPresets.first 无空表守卫（见 APP2-126）。
- 影响：副作用位置隐蔽，测试需注入 service 才能隔离（已有注入点，尚可）。
- 建议：编译触发移至视口/风格切换处，或文档明示。
- 需裁定：否

### APP2-131 [中] 测试缺口：本轮多条缺陷均无覆盖（空/短 bands、bloom=1、长时运行、release 竞态、静态网格填充）
- 位置：全分区（对照 test/ 下既有 visualizer_*、fluid/tornado/cava/atlas 测试文件清单）
- 类别：测试缺口
- 证据：既有测试覆盖面不薄（paint bench、per-style、fluid/tornado regression、atlas release、cava 等），但以下均无用例：bands 为空/16 段时各画笔 paint 不崩（APP2-100/02）；bloom=1 时 Fluid 颜色表（APP2-111）；Tornado 模拟 _flow 推进数分钟后 hue 分布（APP2-102）；图集 release 与解码交错时序（APP2-108，atlas_release_test 存在但未覆盖旧代次 finally/失败毒化）；StaticGridPainter 极坐标为描边而非填充（APP2-103）；NaN 输入后状态自愈（APP2-104）；64 段下三频提取（APP2-107）。
- 影响：同类回归无门禁拦截。
- 建议：按上述清单补最小用例，优先 01/03/04/12。
- 需裁定：否


## 子分区：visualizer lyrics/plugins/views+page

### APP2-132 [高] 歌词未开启也常驻监听媒体会话并自动联网检索歌词
- 位置：app/auradsp_app/lib/features/visualizer_page.dart:108-121,146-161；app/auradsp_app/lib/features/visualizer/lyrics/services/media_sync_service.dart:180-212,419-461
- 类别：安全
- 证据 / 影响 / 建议 / 需裁定：是。页面 initState 无条件 `startAutoSync()`，`_onVisualizerConfigChanged` 只记录 `_lyricsEnabled`、从不 start/stop（与 _toggleLyrics 注释「由 _onVisualizerConfigChanged 统一响应」不符）；showLyrics 默认 false 时，换曲仍触发 `_search` 把曲名/歌手发往在线源。用户未启用歌词功能即产生隐私外发与后台轮询。建议以 showLyrics 为门控启停监听与检索，或明确裁定「常驻预取」并在设置文案明示。

### APP2-133 [高] 无真实 PCM 时合成/归零 PCM 喂 projectM，与同文件契约注释正面冲突
- 位置：app/auradsp_app/lib/features/visualizer/views/visualizer_viewport.dart:210-218,347-390
- 类别：契约一致性
- 证据 / 影响 / 建议 / 需裁定：是。210-218 行明文「APO/virtual ASIO 无 PCM 保持程序化回落 — never feed synthesized or zero-filled audio」，347 行起却在无真实 PCM 时用 WaveformSynthesizer 合成波形、静音时泵归零缓冲喂桥。两套语义必有一套是错的：若合成兜底是新裁定，注释与「本地 PCM 在流才激活」的既有口径需同步改写并登记 ASIO/APO 覆盖变化；若旧契约仍有效，此为契约破坏（假音频驱动 MilkDrop）。需 user 裁定后二选一收口。

### APP2-134 [中] auto 模式并发把曲名/歌手同时广播给四个第三方源
- 位置：app/auradsp_app/lib/features/visualizer/lyrics/services/online_lyrics_service.dart:76-132,193-437
- 类别：安全
- 证据 / 影响 / 建议 / 需裁定：是。auto 并发竞速使 LrcLib（曲名+歌手+时长）、网易云、QQ、酷狗（曲名+歌手拼 keyword）每首歌全收到查询，即使首源本可命中；网易/QQ/酷狗还带伪装 UA/Referer/cookie（261-265、315-318、367-370 行）。隐私面与各源 ToS 风险大于串行回退。建议裁定：串行回退、或仅并发用户已同意的源、或在歌词来源设置文案明示 auto 会向四家发送曲目信息。

### APP2-135 [中] 在线响应体无大小上限，超时不取消底层请求，迟到成功反被记负命中
- 位置：app/auradsp_app/lib/features/visualizer/lyrics/services/online_lyrics_service.dart:28-29,103-132,168-191,224-247
- 类别：内存安全
- 证据 / 影响 / 建议 / 需裁定：否。`_getJson/_getJsonList` 对响应体 `transform(utf8.decoder).join()` 无字节上限，异常/被劫持的源可灌入任意大 body 占内存；每阶段 2s 超时是 Future.timeout，不 abort 请求/不取消流订阅，单源 5s 预算与总 7s 预算只是放弃等待，酷狗三段顺序请求仍在后台继续；总超时后写负命中缓存（128-131 行），其后迟到成功的源结果被丢弃且 3 分钟内不再重试。建议流式限长读取、超时 abort、迟到成功回填缓存并清负命中。

### APP2-136 [中] 搜索型源取首条结果不核对曲名/歌手/时长，错歌词会被缓存且手动重试不绕过
- 位置：app/auradsp_app/lib/features/visualizer/lyrics/services/online_lyrics_service.dart:66-75,206-221,267-287,320-341,372-409
- 类别：正确性
- 证据 / 影响 / 建议 / 需裁定：否。LrcLib search、网易、QQ、酷狗均取候选首条，不比对返回的标题/歌手，`duration` 只传给 LrcLib exact、其余源完全不用（酷狗用的是候选自身时长）；同名不同曲/翻唱/Live 版易串歌词。缓存键不含时长，且 `force` 只跳负命中、正缓存恒返回（70-75 行），错结果靠手动重试也刷不掉。建议候选打分（标题/歌手/时长容差）+ 缓存键含时长桶 + force 绕正缓存。

### APP2-137 [中] 在途检索与换源/手动重试竞态：旧源结果照样落地，新源重试被吞
- 位置：app/auradsp_app/lib/features/visualizer/lyrics/services/media_sync_service.dart:131-139,300-342
- 类别：并发与RT
- 证据 / 影响 / 建议 / 需裁定：否。`_search` 以 `_inflightKey` 同键直接 return：检索中切换歌词来源时 `setLyricsSource` 清缓存后 `retryLyrics` 被在途旧检索吞掉，旧源结果回来时校验只看 trackKey/manual/disposed、不看来源代际，照样置 ready；手动 retry（force）同理被吞。建议检索代际号（含来源）参与落地校验，换源/手动时作废在途。

### APP2-138 [中] 媒体时钟多处语义缺口：暂停拖拽不跟随、seek 到 0 被忽略、空快照后状态与 ticker 不收尾
- 位置：app/auradsp_app/lib/features/visualizer/lyrics/services/media_sync_service.dart:344-417
- 类别：正确性
- 证据 / 影响 / 建议 / 需裁定：否。①同曲暂停时无条件 `_anchorClock(estimated)`，暂停状态下拖动进度不反映（小幅回退恢复后还被滞后逻辑吞）。②播放中 `track.position > Duration.zero` 才校正，seek/循环回绕到恰好 0 不接受，要等位置涨过阈值才大回退校正，歌词滞后数秒。③空快照过宽限后清曲目却不置 `_isPlaying=false`，`_syncTicker` 按旧值继续 20Hz 空转；且宽限判定只在收到空快照时执行，provider 停发后旧曲目/歌词永久驻留。另 `_estimatedPosition` 用墙钟 DateTime.now，系统改时/校时会跳变，建议单调时钟。

### APP2-139 [中] LRC 解析丢文本：音节标签前文本、多时间戳重复行的音节绝对时间、行内时间戳
- 位置：app/auradsp_app/lib/features/visualizer/lyrics/parsers/lrc_parser.dart:48-72,121-148
- 类别：正确性
- 证据 / 影响 / 建议 / 需裁定：否。①增强 LRC 中首个 `<mm:ss>` 之前的文本被丢弃，plainText 只拼音节。②一行多时间戳（副歌重复）共用同一组绝对音节时间，第二遍卡拉OK进度全错。③`_timeRegex.allMatches` 扫全行，歌词正文里出现的 `[00:12]` 形态会被当时间戳且其前文本被截掉。④元数据行后跟时间戳同行时整行 continue 丢歌词。建议只解析行首连续时间戳、音节按行首偏移归一、重复行克隆并平移音节。

### APP2-140 [中] findLineIndex 在前奏/间奏间隙/曲末恒返回相邻行，高亮语义与翻译对齐被污染
- 位置：app/auradsp_app/lib/features/visualizer/lyrics/models/lyric_models.dart:91-112；app/auradsp_app/lib/features/visualizer/lyrics/parsers/lrc_parser.dart:85-118,177-194
- 类别：正确性
- 证据 / 影响 / 建议 / 需裁定：是。位置早于首行返回 0（前奏即高亮首行）、落在 >8s 间隙返回上一行、曲末后恒最后一行——「当前行」无 -1 语义，UI 无法区分未开始/间奏/已结束。翻译合并复用同一函数且不处理翻译文档自身 offset，带 offset 的译文对齐偏移。是否接受现高亮语义需裁定；至少翻译对齐应独立实现并计入 offset。

### APP2-141 [中] LyricView 只以行数判文档变化，同行数换歌不重建键/锚点/滚动
- 位置：app/auradsp_app/lib/features/visualizer/lyrics/views/lyric_view.dart:63-82
- 类别：正确性
- 证据 / 影响 / 建议 / 需裁定：否。`docChanged = lines.length != _lineKeys.length`：新歌与旧歌行数相同且 activeIndex 相同（如都为 0）时不重建 GlobalKey、不清 _knownOffsets、不滚动归位，旧锚点估算与旧滚动位置串到新文档。建议以文档身份（identical 或内容键）判变化。附带：`_ensureActiveVisible` 的 420ms Timer 不保存不取消（190-196 行），重复估算滚动可叠多个定时器（靠 mounted 兜底，低危）。

### APP2-142 [低] 多处用户可见文案硬编码英文，未走 l10n
- 位置：app/auradsp_app/lib/features/visualizer/lyrics/views/lyric_view.dart:237-249；app/auradsp_app/lib/features/visualizer/plugins/milkdrop_roots.dart:48-49；app/auradsp_app/lib/features/visualizer/views/visualizer_hud.dart:107-116；app/auradsp_app/lib/features/visualizer/plugins/projectm_native_bridge.dart:191-194,644-661；app/auradsp_app/lib/features/visualizer/plugins/projectm_bridge_contract.dart:343-346
- 类别：契约一致性
- 证据 / 影响 / 建议 / 需裁定：否。「No lyrics loaded」（且舞台层已拦截空文档、此分支实际不可达）、分类名「Builtin」（注释称 UI 传 l10n，HUD 实际直用常量）、桥 statusDescription/Mock 描述均为英文直出。建议补 l10n 键或删除不可达分支；语言中立兜底（Unnamed 等）不在此列。

### APP2-143 [中] 内置预设落盘并发调用提前返回 + 非原子写，截断文件会被当完好永久跳过
- 位置：app/auradsp_app/lib/features/visualizer/plugins/milkdrop_builtins.dart:38-112
- 类别：并发与RT
- 证据 / 影响 / 建议 / 需裁定：否。①`_inFlight` 时后续 `ensureStaged()` 立即 return 而非等待同一 Future：页面 `_loadMilkdropLibrary` 若撞上视口先触发的落盘，会在文件写完前扫描，分类库缺项/回落声明项且无补扫。②文件直写目标路径、无临时文件+rename、无大小/哈希校验：非 stale 时崩溃留下的截断文件下次启动因 existsSync 被跳过，损坏预设永久驻留。③`_done` 闩锁后外部删文件本会话不补。建议共享 in-flight Future、原子写、按资产长度校验。

### APP2-144 [中] builtin: 引用未做目录围栏，`../` 可解析到内置根外任意 .milk
- 位置：app/auradsp_app/lib/features/visualizer/plugins/milkdrop_preset.dart:214-258
- 类别：安全
- 证据 / 影响 / 建议 / 需裁定：否。`resolveFilePath` 把 id 直接拼进落盘根：`builtin:../../x.milk` 的 direct 探活可命中根外文件并交给原生桥加载；flat 拼接同理。持久化配置/导入数据可借此指向任意路径的预设脚本，突破「可移植引用只指内置库」契约。建议规范化后校验结果仍在 builtinDir 内，含 `..` 段直接拒绝。

### APP2-145 [中] 预设身份匹配过宽：同 stem 用户文件/同尾段目录会被认作内置预设
- 位置：app/auradsp_app/lib/features/visualizer/plugins/milkdrop_preset.dart:167-212；app/auradsp_app/lib/features/visualizer/plugins/milkdrop_library.dart:104-119
- 类别：正确性
- 证据 / 影响 / 建议 / 需裁定：否。`matchesReference` 对 builtin 引用有 stem 兜底：任意同名 stem 的用户预设都「命中」`builtin:cosmic_warp`，HUD 选中态/显示名可串位；`builtinRelTail` 只认路径含 `/resources/milkdrop/` 或 `/milkdrop_builtins/` 段，用户自建同名目录结构也会被当内置尾段愈合。建议 stem 兜底只限 isBuiltin 预设、尾段匹配结合已知根校验。

### APP2-146 [中] 同步文件 IO 进 build 与 33ms tick：resolveFilePath/existsSync 高频调用，缺失时递归扫盘
- 位置：app/auradsp_app/lib/features/visualizer/views/visualizer_viewport.dart:392-457,768-782；app/auradsp_app/lib/features/visualizer/plugins/milkdrop_preset.dart:214-258；app/auradsp_app/lib/features/visualizer/views/visualizer_hud.dart:82-96
- 类别：性能
- 证据 / 影响 / 建议 / 需裁定：否。视口 build（频谱帧率）每次 `resolveFilePath(requested)`，`_pmTick` 每 33ms 再 resolve+existsSync；目标文件不存在时 resolveFilePath 走 `listSync(recursive:true)` 全树扫描——即每帧/每 tick 一次递归列目录，UI 线程卡顿。HUD 的 labelFor 线性匹配中也含 resolveFilePath。建议解析结果按 (path, builtinDir) 缓存、存在性只在选择/失败重试时查、build 内零 IO。

### APP2-147 [中] MilkDrop 扫描无总量上限且同步段在 UI 线程：超大目录可拖垮菜单与启动
- 位置：app/auradsp_app/lib/features/visualizer/plugins/milkdrop_library.dart:72-75,144-219；app/auradsp_app/lib/features/visualizer/plugins/milkdrop_preset.dart:361-505,517-570；app/auradsp_app/lib/features/visualizer/plugins/milkdrop_roots.dart:53-77
- 类别：性能
- 证据 / 影响 / 建议 / 需裁定：否。`maxPerDir=200` 只截单目录预设数，文件夹数与总预设数无上限；preset 扫描器逐个 parseFile 全文读入，无总量帽；`resolveBuiltinDir` 在页面 async 函数里同步 scanFolder 探活候选根（UI 线程），候选指向大目录时启动卡顿。建议总量帽+截断提示、根探活移入 isolate 或只探首层存在性。

### APP2-148 [中] FFI 缓冲未查分配失败、回读字符串无 NUL 边界、resize 无尺寸回读（存疑）
- 位置：app/auradsp_app/lib/features/visualizer/plugins/projectm_native_bridge.dart:340-346,410-490,493-570
- 类别：内存安全
- 证据 / 影响 / 建议 / 需裁定：否。calloc 结果（回读缓冲/PCM/像素）未判 nullptr 即写入/传原生，OOM 时空指针写；`current.cast<Utf8>().toDartString()` 依赖原生必写 NUL，原生若填满 32768 无终止符将越界读；`resize` 成功后直接采信请求宽高作像素缓冲尺寸，未 getWidth/Height 回读，原生若钳制尺寸，render 写入量与 Dart 缓冲不一致可溢出。后两项取决于原生契约是否保证，登记存疑，建议 Dart 侧防御性校验（限长读、回读尺寸、分配判空）。

### APP2-149 [中] 预设加载失败无限自动重试，无上限无退避增长
- 位置：app/auradsp_app/lib/features/visualizer/plugins/projectm_bridge_contract.dart:106-132,230-315
- 类别：错误处理
- 证据 / 影响 / 建议 / 需裁定：是。failed/timedOut 后每 5s 冷却自动 retry，永久坏文件/桥故障将无限循环原生解析、状态在 loading/failed 间翻动、失败横幅反复出现。建议重试次数上限或指数退避+上限，耗尽后停在 failed 等用户动作；上限值需裁定。

### APP2-150 [中] 桥工厂在 build 中反复探活失败库，且已 dispose 的单例永不重建
- 位置：app/auradsp_app/lib/features/visualizer/plugins/projectm_native_bridge.dart:622-664；app/auradsp_app/lib/features/visualizer_page.dart:522-526
- 类别：性能
- 证据 / 影响 / 建议 / 需裁定：否。`ProjectMBridgeFactory.instance` 在页面 build 里取；缺库时 reprobeOnAccess 使每次 build 都 openFirst 试开+swallow 留痕，抽屉拖滑杆等高频 config 重建会放大为反复 dlopen 尝试与日志噪声。反之原生桥一旦被 dispose，工厂仍恒返同一已销毁实例，initialize 恒 false 无自愈。建议探活节流/缓存失败时刻、工厂感知 disposed 重建。

### APP2-151 [中] 视口 build 内推进物理/合成状态，且页面不可见/窗口隐藏时仍随频谱重建
- 位置：app/auradsp_app/lib/features/visualizer/views/visualizer_viewport.dart:660-700；app/auradsp_app/lib/features/visualizer/views/visualizer_stage.dart:155-230
- 类别：性能
- 证据 / 影响 / 建议 / 需裁定：否。ListenableBuilder builder 里直接 `_cavaEngine.process`、`peakEngine.update`、`waveformSynth.update`：无关重建（配置/主题/选择状态）会额外推进衰减与 AGC，同帧多次 build 多步推进，物理与帧率耦合在 build 次数上。舞台时间轴已做 active/playing/窗口可见门控，但视口直接听 spectrum，页面切走（IndexedStack 保活）/窗口隐藏时 builder 仍逐帧执行上述计算。建议状态推进移出 build 并统一受舞台门控。

### APP2-152 [中] 模型每次通知都向原生桥发 setActive FFI，无变化去重
- 位置：app/auradsp_app/lib/features/visualizer/views/visualizer_viewport.dart:249-300
- 类别：性能
- 证据 / 影响 / 建议 / 需裁定：否。`_bindProjectmModel` 监听 model 本体（音频帧率 notify），每次 `_syncProjectmSession` 都 `_setProjectmActive(true/false)` 直达 FFI；didUpdateWidget、visiblePage、window 可见性监听又叠加同一入口。桥侧虽可能幂等，UI 线程仍逐帧跨 FFI。建议缓存上次 active 值、仅翻转时下发，模型监听改听选择性信号。

### APP2-153 [中] 库扫描完成会覆盖扫描期间用户导入的预设列表
- 位置：app/auradsp_app/lib/features/visualizer_page.dart:196-262,314-402
- 类别：并发与RT
- 证据 / 影响 / 建议 / 需裁定：否。`_loadMilkdropLibrary` 无代际校验，`_milkdropPickGeneration` 只防 pick 之间竞态：启动扫描在途时用户导入文件/目录，扫描返回后 `setState(_milkdropPresets = presets)` 整体替换，用户刚导入项从列表消失（登记已持久化，重启才回来），`_healStaleBuiltinPresetPath` 还可能改写其刚选的配置。建议扫描与 pick 共用代际或扫描结果与当前列表合并。

### APP2-154 [中] 键盘监听不判页面激活，保活页可能在其它页面响应 F11/Esc（存疑）

**【2026-12-13 复核】存疑 → 误报（证伪）**：所钉 Flutter 3.47.9 的 `IndexedStack` 对未选中子项包 `ExcludeFocus(excluding: !isSelected)`（`indexed_stack.dart:104-110`），切页即解除后代焦点，被排除期间 `autofocus` 也取不到焦点；可视化页唯一宿主就是 `shell.dart:367-384` 的 `IndexedStack`。若将来把页面移出 `IndexedStack`（如改 Navigator 路由）需重新评估。取证见 `verify-doubtful-25-2026-12-13.md`。

- 位置：app/auradsp_app/lib/features/visualizer_page.dart:472-486,528-537
- 类别：正确性
- 证据 / 影响 / 建议 / 需裁定：否。KeyboardListener autofocus:true 且 `_handleKeyEvent` 不查 visiblePage/active；页面在 IndexedStack 保活时若焦点未被 shell 收走，在其它页按 F11/Esc 会切换可视化显示档/关抽屉。是否实际发生取决于 shell 焦点管理，登记存疑；建议 handler 内加 active 门控、非激活时不 autofocus。

### APP2-155 [低] 多处缓存无上限/不失效：歌词正负缓存、预设元数据缓存
- 位置：app/auradsp_app/lib/features/visualizer/lyrics/services/online_lyrics_service.dart:35-45；app/auradsp_app/lib/features/visualizer/plugins/milkdrop_preset.dart:95,111-124
- 类别：内存安全
- 证据 / 影响 / 建议 / 需裁定：否。歌词 `_cache/_missCache` 只在换源时清，长会话逐曲累积整份 LyricDocument；`_metadataCache` remember 后永不淘汰，文件被改/删后 lightweight 仍返旧元数据（含旧 category/isBuiltin 语境）。建议 LRU 上限与基于 mtime 的失效。

### APP2-156 [低] dispose 不幂等、dispose 后 start 可复活监听
- 位置：app/auradsp_app/lib/features/visualizer/lyrics/services/media_sync_service.dart:180-212,482-497；app/auradsp_app/lib/features/visualizer/plugins/projectm_bridge_contract.dart:333-395
- 类别：错误处理
- 证据 / 影响 / 建议 / 需裁定：否。MediaSyncService.dispose 无 _disposed 守卫，二次 dispose 对 ValueNotifier 重复 dispose 抛错；dispose 后 startAutoSync 不查 _disposed，可重新 provider.start+订阅并写已 dispose 的 notifier。MockProjectMBridge 同样 dispose 后 initialize 仍返 true、loadPreset 仍置位。建议统一 disposed 守卫与幂等 dispose。

### APP2-157 [低] 抽屉对持久化配置值无防御，越界值可触发控件断言（存疑）
- 位置：app/auradsp_app/lib/features/visualizer/views/visualizer_drawer.dart:148-260
- 类别：正确性
- 证据 / 影响 / 建议 / 需裁定：否。barCount SegmentedButton 仅 {32,64}，config 若为其它值（旧版/损坏持久化）selected 不在 segments 内触发断言；各 ValueSlider value 若越 min/max 同理。配置层是否已钳制不在本分区，登记存疑；建议抽屉入口钳制或配置反序列化保证。附带：每个滑杆 onChanged 与 onChangedEnd 重复下发同一 config，拖动结束多一次全量应用/持久化。

### APP2-158 [低] HUD 每 build 重算分类分组排序、菜单全量建行、隐退后仍在语义树
- 位置：app/auradsp_app/lib/features/visualizer/views/visualizer_hud.dart:55-64,99-129,190-197,255-360
- 类别：性能
- 证据 / 影响 / 建议 / 需裁定：否。didUpdateWidget 与 build 各调一次 `_milkdropGroups()`（分组+双层排序），菜单关闭/原生页签也照算；二级列表 SingleChildScrollView+Column 全量建行（预设数无上限，见 W-16）；visible=false 仅 IgnorePointer+透明度，按钮仍可被语义/焦点到达。建议分组 memo 化、ListView.builder、隐退时 ExcludeSemantics/Focus。

### APP2-159 [低] 死代码与卫生：未用入口、生产文件含测试 Mock、循环 import
- 位置：app/auradsp_app/lib/features/visualizer/lyrics/services/media_sync_service.dart:13-33,463-480；app/auradsp_app/lib/features/visualizer/views/visualizer_drawer_widgets.dart:7；app/auradsp_app/lib/features/visualizer/views/visualizer_viewport.dart:578-580
- 类别：死代码与冗余
- 证据 / 影响 / 建议 / 需裁定：否。`loadLocalLrcFile` 全仓无调用（且 lastIndexOf('.') 对目录名带点、无扩展名路径推导错误）；MockMediaSessionProvider 位于生产服务文件；drawer_widgets 与 drawer 循环 import；`_disposeDelegates` 只清 delegate 不清 ambience/grid/backdrop。建议删除或移入测试支持库、拆循环依赖。

### APP2-160 [低] 导入入口语义不一致：单文件只收 .milk、目录导入自动选中首项、本地 LRC 失败无反馈
- 位置：app/auradsp_app/lib/features/visualizer_page.dart:168-194,314-402
- 类别：正确性
- 证据 / 影响 / 建议 / 需裁定：是。扫描/库支持 .milkdrop，但单文件选择器 allowedExtensions 只有 milk；目录导入后自动切 projectM 并选中排序首项（用户可能只想登记库）；本地 LRC 读取失败/解析为空静默 return 无任何提示。建议扩展名对齐、失败给 l10n 提示；「导入即播放首项」是否保留需裁定。

### APP2-161 [低] 特定行为缺测试覆盖：隐私门控、合成 PCM、落盘并发、引用围栏、同行数换歌
- 位置：app/auradsp_app/lib/features/visualizer_page.dart:108-121；app/auradsp_app/lib/features/visualizer/views/visualizer_viewport.dart:347-390；app/auradsp_app/lib/features/visualizer/plugins/milkdrop_builtins.dart:38-45；app/auradsp_app/lib/features/visualizer/plugins/milkdrop_preset.dart:214-258；app/auradsp_app/lib/features/visualizer/lyrics/views/lyric_view.dart:63-82
- 类别：测试缺口
- 证据 / 影响 / 建议 / 需裁定：否。现有 lyrics/milkdrop/projectm 测试文件不少，但上述五点（showLyrics=false 不联网、无 PCM 不喂合成、ensureStaged 并发等待、builtin:../ 拒绝、同行数换文档重滚）在测试中无对应关键词用例，均为本轮新登记问题的回归防线。建议随修复补齐。


## 子分区：debug

### APP2-162 [低] Debug HUD 折叠时仍 150ms 轮询且每次 build 全量数参数注册表
- 位置：app/auradsp_app/lib/features/debug/debug_hud.dart:34-43,58-66,96
- 类别：性能
- 证据：Timer.periodic(150ms) 在 _expanded=false 时照常轮询；_totalControls getter 每次 build 遍历 ParamRegistry.sections 全部 specs 计数，无缓存。
- 影响：仅 --debug 面板开启时的小额常驻开销；注册表规模大时与事件流 setState 叠加可放大调试态卡顿，干扰被测性能判读。
- 建议：_totalControls 惰性缓存一次；折叠时停表或降频。
- 需裁定：否

### APP2-163 [低] Debug HUD 固定 390px 宽，窄窗/小屏溢出
- 位置：app/auradsp_app/lib/features/debug/debug_hud.dart:82-84
- 类别：正确性
- 证据：Container width:390 写死，无 LayoutBuilder/MediaQuery 钳制。
- 影响：窗口宽 <390+边距（窄窗、手机竖屏调试）时面板溢出屏幕、右侧折叠按钮可能点不到。
- 建议：width 取 min(390, 可用宽-边距)。
- 需裁定：否


## 覆盖清单

审过 **116 个文件、49272 行**（features/ 全部手写 .dart），无跳过；分区内无 .g.dart 生成文件（find 核实 0 个）。子分区覆盖明细：


### 根目录+chain
| 文件 | 行数 |
|---|---|
| features/chain_page.dart | 128 |
| features/chrome.dart | 3 |
| features/eel_editor_support.dart | 6 |
| features/effects_page.dart | 458 |
| features/home_page.dart | 701 |
| features/interactive_eq.dart | 1426 |
| features/liveprog_page.dart | 1671 |
| features/notice_host.dart | 139 |
| features/plugins_page.dart | 553 |
| features/preset_sheet.dart | 353 |
| features/settings_page.dart | 168 |
| features/shell.dart | 1401 |
| features/widgets.dart | 3 |
| features/chain/chain_order_card.dart | 734 |
| features/chain/chain_plugin_slots_card.dart | 275 |
| features/chain/chain_scifi_flow_panel.dart | 1040 |
| features/chain/chain_spectrum_analyzer.dart | 1994 |
| **合计 17 文件** | **11053** |

- 跳过项：`features/visualizer_page.dart`（归另一组，按任务排除）；各 part 子文件（effects/、settings/、plugins/、liveprog/ 等子目录）不在本分区范围，仅在接缝处引用其接口契约，未通读。
- 方法：逐文件通读全文；跨文件契约（effect_registry 真序/pinned、viz_hub 声道表、channel_layout、plugin_models 阶段标签、state 预设/探针接口）以 grep/sed 核对源码，未用 AOCI。


### effects
- 文件：26/26 全部通读（arbmag 658、bass 134、bass_shaping 411、cards_common 1534、channel_routing_selector 379、comp_band_editor 606、comp 956、compressor_ui_contract 31、convolver 196、crossfeed 99、ddc 93、dyneq 718、eq 244、exciter 84、filter 70、gain_reduction_meter 558、gate 183、haas 74、input 995、loudness 53、pair_route_selector 226、post 241、reverb 330、spatial 484、stereo 80、tube 569）。
- 总行数：10006 行。
- 跳过项：无。跨文件核对（param_schema/state/engine 符号、effects_page 的 ValueSlider）仅作证据引用，未登记范围外问题（APP2-E-02 的 spec 侧漂移除外，已注明）。
- 铁律核查结论：无 features 直连 audio_out 原生后端（F12 无违例）；无 Linux system 模式残留（systemFx 为 Android 系统全局模式，非 Linux system）；无输出选择器（VAIO/虚拟 sink 排除不在本分区）；生效宽 min{设置,能力} 不在本分区（本分区仅消费 effectiveChannelCount，问题见 APP2-E-04/13）；dispose 主路径齐全（arbmag controller、GR ticker、comp scope 监听均有 dispose，缺口在换实例迁移 APP2-E-10）。


### liveprog+plugins
- 文件数：16（liveprog 12 + plugins 4），总行数：8413（`wc -l`）。
- 逐文件行数：code_outline_panel 277、console/liveprog_console_panel 208、eel_editor_support 650、eel_manual_panel 794、equalizer_apo_dialog 478、find_replace_bar 476、library/liveprog_library_dialog 819、line_number_gutter 252、liveprog_library 240、new_script_wizard_dialog 196、sliders/liveprog_sliders_panel 825、toolbar/liveprog_ide_toolbar 554、plugin_scan_dirs_section 300、plugins_hero 943、plugins_list 1127、plugins_slots 274。
- 跳过项：无。全部文件通读全文；交叉核对了 `core/eel_slider_parser.dart`（slider 契约）、`core/state.dart` 滑块下发、`core/plugins/plugin_models.dart` 相等性、`plugin_manager.dart` 的 `isSlotActive` 不变量（据此未登记 slots 的 `plugin!` 强解引用）、`liveprog_page.dart` 的 activeSliders 来源（仅接口核对，该文件归另一组）。
- 未做：运行测试/构建（只读登记任务）；Dart `replaceAll` 的 `$` 展开行为本机无 dart 未能实测，已在 APP2-L-07 标存疑。


### settings
- 文件数：11（settings/ 下 5 + panels/ 下 6），全部逐行通读，无跳过。
  - settings_about_tab.dart（300 行）、settings_appearance_tab.dart（100）、settings_audio_tab.dart（1203）、settings_system_tab.dart（132）、settings_test_tab.dart（466）
  - panels/hardware_drivers.dart（955）、panels/hardware_io_asio.dart（275）、panels/hardware_io_input.dart（356）、panels/hardware_io_output.dart（523）、panels/sections.dart（1285）、panels/vb_theme.dart（615）
- 总行数：6210。
- 跳过项：无。分区外仅为核对接缝抽查了 AuraDropdown/AuraSegmented 实现、状态层相关 getter/setter 与测试目录，未作全量审查。
- 铁律核对结论（未登记为问题的部分）：分区内无 `audio_out` 直连（ALSA 枚举经 model→platform/port）；输出选择器在 UI 层排除虚拟 sink 本人（残留问题见 APP2-S-01）、VAIO/物理端点集由状态层供数；build 内未见 IO/FFI/状态写（副作用集中在 initState/事件回调，见 APP2-S-13）；dispose/订阅：_AndroidModeCard、_ApoEndpointList、_ProcessedFramesRow、独占说明框的 listener/controller/timer 均有对应释放，未见 setState-after-dispose 路径（_FileSourcePanel 的 seek setState 除外风险已并入 APP2-S-04 语境）；设备名无硬编码（图标匹配关键词有 l10n-ignore 标记）；生效宽手动=min{设置,能力} 的显示口径与新增钳制行一致。
- 计数：高 0 / 中 8 / 低 8，共 16 条。


### visualizer styles/controllers/models/shaders
- 文件数：25（controllers 3、models 2、shaders 1、styles 19）
- 总行数：5438（wc -l 全量）
- 逐文件行数：cava_feature_engine 221、peak_physics_engine 142、waveform_synthesizer 178、visualizer_themes 115、visualizer_types 6、gpu_shader_service 134、style_atmosphere 163、style_cyber_grid 163、style_fluid 1082、style_goniometer 151、style_gpu_shader 148、style_milkdrop 477、style_nebula_flow 55、style_oscilloscope 116、style_projectm 51、style_pulse_orb 158、style_spectrum_bars 164、style_tornado 802、visualizer_atlas_bake 372、visualizer_painter_base 111、visualizer_painter_dispatcher 189、visualizer_painter_example 119、visualizer_sprite_atlas 143、visualizer_static_grid 169、visualizer_time_aware 9
- 跳过项：无。分区内全部 .dart 已通读全文。分区外仅校准引用：views/visualizer_viewport.dart、views/visualizer_stage.dart、views/visualizer_drawer.dart、core/visualizer_types.dart、shaders/*.frag、main.dart（图集 release 调用点）、test/ 文件清单——未对其登记问题。
- 未发现：UI 文案直写（除 APP2-V-26 的死代码英文串）；随机数不可复现问题（各处 Random 均固定种子：atmosphere 1987、fluid 0x5F3A21、tornado 0x70A0D、atlas bake 固定种子，画面可复现）；Timer 泄漏（分区内无 Timer）；声道数 2/4/6/8 相关索引（本分区只吃频段与 L/R 电平，无多声道索引）。


### visualizer lyrics/plugins/views+page
- 文件数：20（lyrics 5 + plugins 6 + views 8 + visualizer_page.dart 1）
- 总行数：8004（wc -l 合计，逐文件通读全文）
- 跳过项：无。分区外文件（models/controllers/styles、core、platform、原生桥 C ABI、测试）仅在核对契约时 grep 引用，未通读、不登记其问题。
- 计数：高 2 / 中 20 / 低 8，共 30 条。


### debug
- debug/debug_hud.dart 1 文件 148 行通读（汇总时补审）；英文文案为文件头明示的调试面板刻意选择，不登记为 l10n 违例。


铁律面总核：features/ 内无 audio_out 原生后端直连（F12 干净）；无 Linux `system` 模式残留引用（settings 子分区 S 组另登记一处存量值防御存疑，见正文）；输出选择器排除 VAIO/虚拟 sink 的实现面问题见 settings 条目。
