# 需裁定复核 APP2+AND（2026-12-18，HEAD 62c4c6f7）

口径：APP2 需裁定 30 条 + AND 确认需裁定 4 条（AND-17/20/32/48；AND-02/15 为存疑需裁定，不在原 165 的 AND 4 内，AND-15 后已证伪、AND-02 后转正另计）。

**计数（34 条）：已修 0 / 部分修 8 / 仍在 24 / 已失效 2。仍在中无高 severity（原高 APP2-132 已结案）。**

# APP2 需裁定条目复核（A 组 11 条）

- 仓库：`~/workspace/AuraDSP`，HEAD `62c4c6f7`（实查一致），只读复核，未改代码。
- 原文：`docs/40-回顾/review-2026-12-12/verify-APP2.md`。
- 判定口径：已修 / 部分修 / 仍在 / 已失效，以当前源码为准；路径均相对仓库根，行号为当前 HEAD。
- 计数：**已修 0 / 部分修 2（APP2-23、24）/ 仍在 8（01、14、19、35、39、41、53、59）/ 已失效 1（40，生产不可达、代码残留）**。

## 逐条

### APP2-01 — 仍在（中）
最终频响仍混入虚构/固定轮廓且标题与估算分级未计入：
- DDC 无系数时虚构「默认耳机校准响应」：`app/auradsp_app/lib/features/chain/chain_spectrum_analyzer.dart:1132`（else 分支 1131–1142）。
- Convolver 无谱时虚构「典型卷积混响/箱体阻尼频响轮廓」且有谱时固定 `specDb * 0.5 * mix` 系数：同文件 `:1159`、`:1155`。
- Loudness 固定 ISO 226 模拟轮廓 `:1208`、Crossfeed 固定衰减 `:1222`、Tube/Exciter 固定高频抬升（1.0/0.4）`:1258`，均不读实际参数强度。
- 标题仍为「最终频响」：`chain_spectrum_analyzer.dart:1428` + `app/auradsp_app/lib/l10n/app_zh.arb:648`。
- 估算分级仍只看延迟成分 `componentLatency(...).estimated`：`chain_spectrum_analyzer.dart:1476-1484`，频响虚构成分不触发「部分估算」文案。
- 裁定点：虚构轮廓是删（无数据不画该级）还是保留但标题/徽标明示估算；loudness/crossfeed/tube 是否按真实参数建模。

### APP2-14 — 仍在（中）
**【2026-12-28 复核已完成：属裁定点，改列待处理列表 §1.4，未改产品】**
- 绘制：旁路时节点画在 0dB：`app/auradsp_app/lib/features/interactive_eq.dart:1531`（`g = isBypassed ? 0.0 : gains[i]`），曲线同 `:1480`；`isBypassed: !model.isEqActive` 在 `:873`。
- 命中：`_hitTestNode` 用真实增益坐标、无旁路判断：`interactive_eq.dart:1102-1112`。
- 拖拽/双击无旁路守卫，可拖/重置隐形节点：`:999-1022`（onUpdate 直接 `setEqBandGain`）、`:1030-1045`（双击归零/拉平）。
- 裁定点：旁路时是禁用节点交互，还是命中改按 0dB 视觉位置（仍可编辑但所见即所抓）。

### APP2-19 — 仍在（中）
空草稿仍不可表示：
- 切目标：`draft != null && draft.isNotEmpty` 才用草稿，否则回落已应用代码/模板：`app/auradsp_app/lib/features/liveprog_page.dart:163-170`。
- initState 同式回落：`liveprog_page.dart:317-324`。
- 草稿字段本身可存空串（`lib/core/state.dart:1448,1452` 为 `String?`），但两处读取都把空串等同无草稿；用户清空编辑器切走再切回，旧代码/模板复活。
- 裁定点：空草稿是否合法状态（改判 `draft != null`），还是产品上禁止空脚本、清空即回模板需明示。

### APP2-23 — 部分修（低）
**【2026-12-21 复核已完成】** 批 D4 失败胶囊过 scrubEngineError。
- 已修部分：胶囊主文案已走状态映射/`localizeEngineError`：`liveprog_page.dart:1267-1274`，与通知层 `lib/features/notice_host.dart:84` 口径对齐。
- 残留：第二行仍直显引擎 err 原文，未经 `localizeEngineError`/`scrubEngineError` 脱敏：`liveprog_page.dart:101-110`（`Text(err)`）、调用处 `:1275` 传 `err: err`；注释 `:75` 只说明「引擎原文第二行」，无脱敏豁免理由。含路径/内部配置名的原文可直达界面（通知层恰恰要剔除这类，见 `lib/core/engine_error_map.dart:100-107`）。
- 裁定点：原文第二行是保留作调试信息（需写豁免注释）还是同样过 scrub。

### APP2-24 — 部分修（中）
**【2026-12-21 复核已完成】** 批 D3 面板监听 model + （名字+阵营）高亮。
- 已修部分（同名制造路径已堵）：保存时与出厂同名自动改名 `(2)/(3)`：`lib/core/presets.dart:266-288`（`_uniqueUserName` 出厂名占命名空间、`resolveSaveName`），`lib/core/state/state_session.dart:626-633` 落盘用 resolved 名，面板 `:480-483` 提示实际保存名；导入同样走 `_uniqueUserName`（`presets.dart:502`）。面板内同名覆盖确认只查用户组（`preset_sheet.dart:441-442`）因此不再能制造出厂/用户同名。
- 残留 1：高亮仍只按名字：`preset_sheet.dart:308`（`activePresetName == item.name`，不含 isFactory）；存量/手工拷入用户目录的同名文件（`listAll` 按目录强制阵营 `presets.dart:292-337`，不去重同名）仍双高亮。
- 残留 2：面板不监听 model：`preset_sheet.dart:98-114` 仅 initState `_reload()`，删除后手动 `_reload()`（`:409`），全文无 `model.addListener`/`ListenableBuilder(model)`（仅 `_saveNameCtrl` 的 ValueListenableBuilder `:157,514`）；打开期间 presetDirty/activePresetName 变化（异步恢复等）不刷新。
- 裁定点：活跃身份是否升级为（名字+阵营）；面板是否监听 model。

### APP2-35 — 仍在（中）
**【2026-12-21 复核已完成】** 批 D1 DynEQ attack 0.1 / midFreq 8000 对齐引擎表。
范围三方不一致，ParamSpec 为离群方（引擎表与卡片/setter 一致）：
- 全局 attack：卡片 min 0.1（`lib/features/effects/dyneq_card.dart:75`）、setter 钳 [0.1,100]（`lib/core/state/state_effects.dart:1093`）、引擎表 [0.1,100]（`engine/engine_param_table.h:1810`）；但 ParamSpec min 1.0（`lib/core/param_schema.dart:1030-1033`）。经 spec.write（`param_schema.dart:89` 先 clamp）恢复预设/会话时 0.1–1.0 被抬到 1.0。注：三段 band attack 的 spec 已是 0.1（`param_schema.dart:1049,1063,1077`），仅全局 attack 未对齐。
- midFreq：卡片上限 8000（`dyneq_card.dart:238`）、setter 钳 [200,8000]（`state_effects.dart:1189`）、引擎表 [200,8000]（`engine_param_table.h:1837`）；ParamSpec max 5000（`param_schema.dart:1139-1142`），spec 路径把 5000–8000 钳回 5000。
- 裁定点：以引擎表为准改 spec（attack min 0.1、midFreq max 8000），还是收紧卡片/setter/引擎——证据显示前者。

### APP2-39 — 仍在（低，死代码）
**【2026-12-21 复核已完成】** 批 D6 删除孤儿 GateActivityIndicator。
- `GateActivityIndicator` 仍按负 dB 判读：`lib/features/effects/gain_reduction_meter.dart:450-452`（`isOpen = gr > -3.0`、`isMuted = gr < -15.0`）。
- 引擎 `gr_db` 为正幅度：`engine/dsp/dsp_gate.cpp:97-101`（`-20*log10(min_ga)` ≥0）；同文件其它 GR 表已用 `.abs()` 正幅度口径（`gain_reduction_meter.dart:48,54,373`），唯此控件相反——若接线将恒显 OPEN。
- 全仓无调用方：grep `GateActivityIndicator` 仅定义处 `gain_reduction_meter.dart:436,439`（lib+test）。
- 裁定点：删死代码，还是修正符号后接入门控卡。

### APP2-40 — 已失效（生产不可达；代码与测试残留）
- 生产入口已消失：`CompBandEditor` 全仓 lib 内无实例化（grep 仅 `comp_band_editor.dart:124-148` 定义与 `test/comp_band_editor_test.dart:4` 导入）；`comp_card.dart` 现为滑杆式频段编辑（如 `:328-331` ParamSlider），原「freeFrequency 默认关（comp_card.dart:21）」状态已不存在，`compFreeFrequency` 文案仅剩 l10n 残留。
- 代码残留：拖动仍以 freeFrequency 门控频率（`comp_band_editor.dart:207`），双击仍无门控同时重置频率+增益（`:228-241`）；测试仍钉死两种 freeFrequency 下双击都重置频率（`test/comp_band_editor_test.dart:118-148`）。
- 结论：用户面已失效；若将来重新接线编辑器，裁定点（双击是否受 freeFrequency 门控）随之复活，建议接线前先裁定或删孤儿编辑器+测试。

### APP2-41 — 仍在（中）
- 预检只数有效点、坏点不拦截：`lib/features/effects/arbmag_card.dart:84-99`（越界/非有限点 `continue` 跳过，≥2 个有效即通过）。
- 下发的是未清洗原文：`arbmag_card.dart:116`（`setArbmagString(cleaned)`，cleaned 仅补 GraphicEQ 前缀 `:73-80`）；如 `20 0; 1000 0; 500 999` 可通过预检整串下发。
- `parseArbmagNodes` 不滤越界：`arbmag_card.dart:285-302`（仅 tryParse 成功即入表，含负频/999dB/NaN? NaN 可 parse 成功入表）。
- 引擎仅查有限性与节点数：`engine/engine_param_table.h:800-805`（non-finite token 拒绝）、`:811`（nodes 2..65536），999dB 有限值可通过进 FIR。
- 裁定点：坏点是整串拒绝、剔除后下发，还是钳制到 [-64,64]/频率范围；引擎侧是否加增益上限护栏。

### APP2-53 — 仍在（低，三子项全在）
**【2026-12-21 复核已完成】** 批 D2 GR painter maxDb + DynEQ 曲线 + Comp clipRect。
- GR painter shouldRepaint 漏 maxDb：`gain_reduction_meter.dart:339-345`（比 currentGr/peakGr/palette/horizontal/textScale，无 maxDb；maxDb 变化而其余不变时不重绘）。
- DynEQ 曲线不入 shelf Q 与 threshold：painter 入参仅 low/mid/high 的 On/Freq/Gain/Range + midQ（`dyneq_card.dart:575-595` 构造、`:610-640` 字段），lowQ/highQ 与三段 threshold（卡片可调，`:198-354`）不影响曲线。
- Comp 曲线 clamp 到 +6dB 超出 y 标度且无 clip：`lib/features/effects/comp_card.dart:916`（`clamp(-48.0, 6.0)`），y 映射为 -48..0（`:939-940`），paint 全文无 clipRect（grep 无命中），makeup 大时曲线/填充/小球画出绘图区上沿。
- 裁定点：三处均为「所见非所调/画出界」——补字段与 clip 即可，无产品语义分歧（为何需裁定疑为曲线保真度口径）。

### APP2-59 — 仍在（中）
- 任一侧空 id 即仅比 path（双向通配）：`lib/features/plugins/plugins_list.dart:241-244`（`listed.id.isEmpty || mounted.id.isEmpty || mounted.id == listed.id`）；注释 `:235-240` 现明示通配理由（快扫条目 id 空、保挂载显示），但 mounted 侧空 id 时同包多行（同 path 不同 id）仍全部判同源。
- 消费处：`plugins_list.dart:430,436`（本槽/他槽高亮判定）。
- 测试钉死双向通配：`test/plugins_bundle_ui_test.dart:168-177`（quick↔loadedA 双向 isTrue）。
- 裁定点：通配是否只允许 listed 侧空 id（快扫场景），mounted 侧空 id 时同包多行如何消歧（不高亮/只亮首行/按名字）。

## 仍在一句话清单
- APP2-01：最终频响仍含 DDC/convolver 虚构轮廓与 loudness/crossfeed/tube 固定轮廓，标题「最终频响」与估算分级（只看延迟）均未计入。
- APP2-14：EQ 旁路节点画在 0dB 但命中/拖拽用真实增益，可拖隐形节点。
- APP2-19：Liveprog 空草稿切目标/init 均回落已应用代码或模板，空草稿不可表示。
- APP2-35：DynEQ 全局 attack 与 midFreq 的 ParamSpec 范围（1.0 / 5000）与卡片/setter/引擎表（0.1 / 8000）不一致，spec 路径会钳值。
- APP2-39：GateActivityIndicator 按负 dB 判读与引擎正幅度 gr_db 相反且无调用方，属错误死代码。
- APP2-41：ArbMag 预检只数有效点、坏点原样下发，引擎只查有限性与节点数，999dB 可通过。
- APP2-53：GR shouldRepaint 漏 maxDb、DynEQ 曲线不入 shelf Q/threshold、Comp 曲线 clamp +6dB 超标度无 clip，三子项全在。
- APP2-59：插件同源判定任一侧空 id 双向通配且测试钉死，槽内空 id 时同包多行同亮。

# APP2 需裁定条目复核（B 组 12 条）

- 仓库：`~/workspace/AuraDSP`，HEAD `62c4c6f7`（2026-12-18 实查）
- 原文：`docs/40-回顾/review-2026-12-12/verify-APP2.md` 对应行
- 口径：只读对照当前源码，grep 全量不截断；路径均相对 `app/auradsp_app/lib/`（另注者除外）
- 计数：**已修 0 / 部分修 5 / 仍在 7 / 已失效 0**

## APP2-69 — 部分修

原文：引擎支持 slider1..64，但大纲正则只认 1-8、模板写 1..8、linter 注释称查越界实无此项、高亮只认 spl[01]。

- 已修：大纲正则已扩到 1-64（`features/liveprog/code_outline_panel.dart:59-60`，注释标 UX-LIB-28）；显式声明解析 `isHost = idx >= 1 && idx <= 64`（`core/eel_slider_parser.dart:79`），下发 `liveprog.param$idx` 亦 1..64（`core/state.dart` setLiveprogSliderVal 内）。
- 仍在：新建模板仍写 `slider1..8 = 页面滑块`（`features/liveprog/liveprog_library.dart:280`）；未声明引用扫描仍只扫 slider1..8（`core/eel_slider_parser.dart:118-119`），slider9..64 裸引用不生成滑块元数据；linter `_structuralChecks` 注释仍称查「slider 越界」（`features/liveprog/eel_editor_support.dart:706`）但函数体只有段存在性/空段/只读赋值，无 slider 检查；同文件 `:29` 注释「slider9+ 永远收不到滑块值」已与现状矛盾（9..64 可经 paramN 写入，手册 `core/liveprog/eel_manual_registry.dart:188-189` 已如实说明）；高亮仍 `spl[01]`（`eel_editor_support.dart:94`，此点与引擎只处理 spl0/spl1 的真相一致，可视为无害）。
- 裁定点：模板/未声明扫描口径是否统一到 64，linter 是否补 slider>64 越界警告（或改注释）。

## APP2-73 — 部分修

原文：noRoute 时 A/B 与声道条仍以 group=-1 展示，阶段下拉与 APO 三动作未纳入 locked/isBusy 门控且 manager 无兜底。

- 已修：`locked = isSlotEditorOpen || noRoute`（`features/plugins/plugins_hero.dart:519-521`），A/B 条 `locked: locked || isBusy`（`:1022`），声道条 `chInteractive` 在 locked/isBusy 时为 0（`:524-526,1055`）；manager 侧兜底已加：`selectAb`/`resetAb` 对 `group < 0 && _vbMultiBus` 直接 return（`core/plugins/plugin_manager_ab.dart:163-167,223-227`），`setSlotChannels` 同口径（`core/plugins/plugin_manager_slots.dart:407-415`）。
- 仍在：阶段下拉 `onChanged` 无条件执行（`plugins_hero.dart:1003-1008`），不看 locked/isBusy；APO 三动作同样无门控——立即应用（`:778-789`）、自动应用开关（`:800-803`）、恢复仅看 baseline 就绪（`:808-816`）；manager 的 `setInsertStage`（`plugin_manager_slots.dart:393-405`）、`applyEditorStateNow`（`:145-148`）、`setEditorAutoApply`（`:155-163`）均无 busy/editor-open 兜底。
- 裁定点：阶段切换与 APO 三动作在编辑器打开/busy 时应否禁用（APO 三动作本就是编辑器打开时才显示，门控语义需单独定）。

## APP2-76 — 部分修

原文：isZh 二分使 ja 回落英文，分类/搜索/展开/滚动为 static 跨实例共享且展开集只增。

- 已修：分类名走 l10n 三语（`features/liveprog/eel_manual_panel.dart:204-214`），ja 界面有英文正文提示（`:248-252` `libManualEnglishNote`）；展开集折叠时同步从 static 集移除（`:184-192`），不再只增。
- 仍在：正文摘要/说明仍 isZh 二分、ja 读英文（`:201,428-431`）；分类/搜索/展开/滚动仍为 static 跨实例共享（`:34-38`，注释自述为「静态记忆」）。
- 裁定点：手册正文是否做 ja 全译（80+ 条），static 记忆是保留为特性还是改实例级。

## APP2-79 — 部分修

原文：复位逐个下发触发多次通知/重载，post.gain 用裸字符串 id，通道页恒 8 声道。

- 已缓解：脚本滑块复位引发的代码重载已由 35ms 前沿+尾沿节流合并（`core/state.dart` setLiveprogSliderVal 内 APP1-20 注释与 `_scheduleLiveprogCodeReload`），不再逐个编译。
- 仍在：三类复位仍逐个下发、逐个 `_notifyUi()`+`send`+`scheduleAutoSave`（`features/liveprog/sliders/liveprog_sliders_panel.dart:175-215`；`setFloat` 本体 `core/state/state_core.dart:181-187`，无批量 API，`setParam` 的 `notify:false` 选项复位处未用）；`post.gain`/`post.gain.c$c` 仍裸字符串（`liveprog_sliders_panel.dart:209,211,610,676`，尽管已有 `ParamId.postGain/postGainCh` 与 `ParamRegistry.postGain`）；通道页恒 8 声道（`_channels8` `:83`，循环 `c < 8` 于 `:199,210,471,616`），不随实际声道数收窄。
- 裁定点：是否加批量下发/静默通知入口，通道页按实际声道数还是恒 8 展示。

## APP2-86 — 部分修

原文：两 chip 单点即执行，SessionMemory.clear() 返回 bool 被忽略无条件报成功，resetConfig 连带清会话。

- 已修：两 chip 均先弹危险确认并写明后果（`features/settings/settings_system_tab.dart:63-69,79-85`，12-15 交互轮）。
- 仍在：`clearSessionMemory()` 为 void 且丢弃 `SessionMemory.clear()` 的 bool 返回（`core/state/state_session.dart:210-215`；`clear()` 本体 `core/session_memory.dart:490` 返回 bool），UI 仍无条件 `postNotice(l.memCleared)`（`settings_system_tab.dart:70-71`）；`resetConfig()` 末尾仍连带 `SessionMemory.clear()`（`core/state.dart:2442`），且确认文案（`lib/l10n/app_zh.arb` `setUxConfirmResetBody`）未提清会话。
- 裁定点：清会话失败是否报 error 通知；reset 连带清会话是否写入确认文案或拆开。

## APP2-96 — 仍在
**【2026-12-28 复核已完成：按设计保留（收起态指示灯依赖这次回读），改列待处理列表 §6】**

原文：initState 无条件 requestEngineValues 而块默认折叠，展开又请求一次。

- 证据：`_expanded = false`（`features/settings/panels/hardware_drivers.dart:184`），`initState` 无条件 `requestEngineValues()`（`:188-190`），`_toggle` 展开时再请求并起 2 秒轮询（`:199-205`）。类注释自述「首次构建时单发一次请求回读」供收起态指示灯用，行为与原文一致未改。
- 裁定点：收起态指示灯是否值得每次进设置页发一次引擎回读请求，还是改展开才请求。

## APP2-105 — 仍在

原文：CAVA _framerate=60 写死、Peak hold 16 帧按 60fps 标定，spectrum 默认 20fps 逐调用步进，物理慢约 3 倍。

- 证据：`final double _framerate = 60.0`（`features/visualizer/controllers/cava_feature_engine.dart:19`），`framerateMod = 60.0 / _framerate` 恒为 1（`:147`），`process()` 无 dt/帧率参数，视口逐 spectrum 帧调用（`features/visualizer/views/visualizer_viewport.dart:647-650`）；Peak hold `_defaultHoldFrames = 16` 注释自述按 60fps≈260ms（`features/visualizer/controllers/peak_physics_engine.dart:21-22,102`），20fps 下实际约 800ms；默认帧率 `defaultVizFps = 20`（`core/config.dart:37`）。
- 裁定点：物理步进改按实际帧间隔（dt）归一，还是接受 20fps 下的慢动作观感并重新标定常数。

## APP2-106 — 仍在

原文：bands 已在 viewport 过 CAVA sensitivity，dispatcher 又给 gpu/tornado/milkdrop 二次传 sensitivity，其余风格只吃一次。

- 证据：视口 CAVA 已乘 `manualSensitivity: widget.config.sensitivity`（`visualizer_viewport.dart:649`），peak 层已改传 1.0（`:655`）；但 dispatcher 仍二次传 `sensitivity: config.sensitivity` 给 aurora/tunnel/harmonicWarp（`features/visualizer/styles/visualizer_painter_dispatcher.dart:90,101,112`）、tornado（`:141`）、nebula（`:151`）、milkdrop/projectM 回落（`:175,185`）；视口 tornado 复用分支亦传（`visualizer_viewport.dart:549`），waveformSynth 亦吃一次 sensitivity（`:664`，示波器/相位仪路径）；bars/fluid/cyberGrid/pulseOrb 不传，只吃 CAVA 一次。
- 裁定点：sensitivity 单点化（只在 CAVA 乘）还是各风格保留二次增益并改名区分。

## APP2-109 — 仍在
**【2026-12-29 复核已完成】** 已修：图集 ChangeNotifier + Fluid 兜底渐变（提交 `3bf3afb65`；见待处理列表 §2）。

原文：图集非 Listenable 无就绪通知，Fluid 无图集直接 return 不画底色且无 backdrop，失败永久。

- 证据：`class VisualizerSpriteAtlas` 为普通类、无 Listenable/notify（`features/visualizer/styles/visualizer_sprite_atlas.dart:52`，全文件无通知机制）；`ensureImage()` 见 `_failed` 直接返回（`:90-91`），解码失败置 `_failed = true` 后本进程永不重试（`:133`，注释自述「精灵层永久关闭」）；Fluid `paint` 图集未就绪直接 return、不画底色（`features/visualizer/styles/style_fluid.dart:919-921`）；视口 backdrop 仅 tornado/nebulaFlow（`visualizer_viewport.dart:604-611`），fluid 无。
- 裁定点：图集失败是否允许重试/给 fluid 静态底色兜底，还是接受永久降级（需至少有可见提示）。

## APP2-110 — 仍在
**【2026-12-29 复核已完成】** 已修：shader 失败可重试/释放/dispose（提交 `3bf3afb65`；见待处理列表 §2）。

原文：ensureCompiled 见 failed 永不重试，shaderFor 失败改状态不 notify，_shaderCache 从不 dispose，isReady 与按需编译口径矛盾。

- 证据：`ensureCompiled` 见 failed 直接 `Future.value(false)`（`features/visualizer/shaders/gpu_shader_service.dart:91-93`）；`shaderFor` catch 里改 `_compileStatus`/`_errors` 后 return、无 `notifyListeners()`（`:77-82`）；全文件无 `dispose`，`_shaderCache`（`:49`）从不释放，`_compile` 失败时仅 `remove` 不 dispose（`:116`）；`isReady` 要求 `_initialized` 且全部 compiled（`:51-55`），而生产路径是 dispatcher 按需 `ensureCompiled` 单个（`visualizer_painter_dispatcher.dart:40-43`），`initialize()` 全仓无生产调用方，isReady 恒 false 口径未变。
- 裁定点：failed 是否可重试（切风格/重进页面时），isReady 改按需口径还是删除。

## APP2-113 — 仍在
**【2026-12-28 已修复：删死字段并摘掉 VisualizerTimeAware，见 APP2.md 同条】**

原文：animationTime 仅声明/构造/setter，paint 全文不读；时间轴仅有声时运行、地形随 bands 变，为死字段+帧率口径问题。

- 证据：`animationTime` 仅三处——字段（`features/visualizer/styles/style_cyber_grid.dart:13`）、构造参数（`:50`）、`setVisualizerTime`（`:72`），`paint`（`:75-160`）全文不读，地形只随 bands；时间轴门控仍为 active+playing+audible+windowVisible 才产帧（`features/visualizer/views/visualizer_stage.dart` `_syncTimeline`/`_onTimelineTick`）。
- 裁定点：删死字段（连带 dispatcher 传参），还是让地形真正随时间滚动。

## APP2-121 — 仍在
**【2026-12-21 复核已完成】** 批 D8 示例画笔文档指针 + segments 钳制。

原文：示例画笔全仓无 import、所引 docs/visualizer-style-guide.md 不存在、segments<=0 时构造期 Float32List 先崩而 paint 守卫够不着。

- 证据：`grep -rn "import.*visualizer_painter_example" lib test` 无命中（不进包）；`docs/visualizer-style-guide.md` 不存在，示例与基类注释仍指向它（`features/visualizer/styles/visualizer_painter_example.dart:11`、`visualizer_painter_base.dart:38`）——实际规范已在 `docs/10-架构/原生可视化画笔创建规范-2026-12-08.md` 且引用该示例，属指针过期；`_points = Float32List(segments * 2)` 在构造期 buildPaint 执行（`visualizer_painter_example.dart:67`），segments<0 时先抛 RangeError，`segments <= 0` 守卫在 paint（`:79`）够不着（segments=0 时 Float32List(0) 不崩、守卫可达）。
- 裁定点：示例保留为模板则修文档指针+构造期钳制 segments，或删除示例文件。

# 2026-12-12 审查需裁定条目复核（APP2-C 组）

- 仓库：`~/workspace/AuraDSP`，HEAD `62c4c6f7`，复核日 2026-12-18，只读。
- 原文：`docs/40-回顾/review-2026-12-12/verify-APP2.md` / `verify-AND.md` 对应行。
- 判定口径：已修 / 部分修 / 仍在 / 已失效（结案）。路径相对仓库根，行号为当前 HEAD。

## 汇总

| 条目 | 判定 |
|---|---|
| APP2-126 | 仍在 |
| APP2-132 | 已失效（owner 裁定设计需求结案） |
| APP2-133 | 仍在 |
| APP2-134 | 仍在 |
| APP2-140 | 仍在 |
| APP2-149 | 仍在 |
| APP2-160 | 部分修 |
| AND-17 | 仍在 |
| AND-20 | 仍在 |
| AND-32 | 仍在 |
| AND-48 | 仍在 |

计数：已修 0 / 部分修 1 / 仍在 9 / 已失效 1。

## 逐条

### APP2-126 仍在（低）
原生帧固定 640×360 初始化、整幅拉伸、空路径不走原生画笔且默认路径无人回填，三子项全在。
- `app/auradsp_app/lib/features/visualizer/views/visualizer_viewport.dart:313`：`.initialize(width: 640, height: 360, fps: 30)`，无随画布尺寸重初始化逻辑。
- `app/auradsp_app/lib/features/visualizer/styles/style_projectm.dart:37-44`：`dst = Offset.zero & size` 整幅 `drawImageRect` 拉伸（非等比/裁剪）。
- `app/auradsp_app/lib/features/visualizer/styles/visualizer_painter_dispatcher.dart:158-189`：`milkdropPresetPath` 为 null/空时 `preset` 回落 `builtInPresets.first` 仅供程序化 `MilkdropPainter`，原生 `ProjectMPainter` 分支要求路径非空（:166-167）；视口侧 `_pmLoadCurrentPreset` 空路径直接 clear 返回（visualizer_viewport.dart:393-398）。
- 全量 grep `milkdropPresetPath` 写入点：仅用户选预设（visualizer_page.dart:194、474、528）、存量死路径愈合（:419-430，空路径 :421 直接 return）、参数面透传（core/state.dart、param_schema.dart），无「空路径回填默认内置预设」逻辑。
- 裁定点：原生帧分辨率策略（固定 640×360 拉伸 vs 随画布/等比）+ 空路径是否应默认走原生内置预设。

### APP2-132 已失效（结案）
owner 已裁定为设计需求，代码口径与裁定一致。
- 登记册 `docs/40-回顾/代码审查登记-2026-12-12.md:130-132`（阶段五）：「歌词关闭但通知权限已授予时，启动/换曲仍自动联网检索」属设计需求；未授权不外发保持不变；不再作为缺陷。
- 代码核对：shell 启动即 `startAutoSync`（`app/auradsp_app/lib/features/shell.dart:140-147`，Windows/Linux）；`showLyrics` 默认 false（`lib/core/visualizer_types.dart:311`）；配置变化只记录 `_lyricsEnabled` 不启停（`lib/features/visualizer_page.dart:149-159`）；换曲 `_search(manual:false)`（`lib/features/visualizer/lyrics/services/media_sync_service.dart:541`）。未授权门在 media_sync_service.dart:418-425：需通知权限且未授予时自动检索直接返回不外发，授权翻转后补检索（:179-205）。与裁定口径吻合，标已失效/结案。

### APP2-133 仍在（中）
契约注释与实现语义仍互相矛盾。
- `visualizer_viewport.dart:210-216` 注释明文：激活需真实 PCM，「never feed synthesized or zero-filled audio here」，无 PCM 应回落程序化渲染。
- 实现相反：`_projectmShouldRun`（:262-273）不含 PCM 条件；无真实 PCM 且有电平时合成波形喂桥（:360-376，`_synthesizePcmFromWaveform` :236-248），转静音时泵一帧归零缓冲（:377-387）。:342-344 注释已改口为「合成兜底保证任何模式可渲染」，但 :210-216 旧契约未同步。
- 裁定点：合成/归零喂桥是否为正式语义（是则改契约注释与激活三条件表述；否则恢复无 PCM 回落程序化）。

### APP2-134 仍在（中）
auto 默认 + 四源并发竞速 + 伪装头，全在。
- `lib/core/visualizer_types.dart:313` 默认 `LyricsSource.auto`；autoOrder 四源 lrclib/网易/QQ/酷狗（:212-217）。
- `lib/features/visualizer/lyrics/services/online_lyrics_service.dart:138-168`：auto 时对四源同时发起并发竞速（每源 5s 预算 :46-49），曲名/歌手同时发往四家。
- 伪装头：网易 `Mozilla/5.0` + Referer + cookie `os=pc; appver=2.0.3`（:405-409）；QQ `Mozilla/5.0` + Referer（:475-478）；酷狗 `Mozilla/5.0` + Referer（:518-521）。仅 lrclib 用诚实 UA `AuraDSP-Lyrics-Client/1.0`（:35-36、:318-320）。
- 裁定点：默认源策略（auto 全广播 vs 单源/串行回退/首次征询）与伪装 UA/Referer/cookie 的合规取舍。

### APP2-140 仍在（中）
**【2026-12-21 复核已完成】** 批 D5 LRC 译文对齐计入 offset。
行定位无 -1 语义、翻译 diff 未计译文 offset，均未改。
- `lib/features/visualizer/lyrics/models/lyric_models.dart:95-116`：空文档才 -1（:96）；前奏（早于首行）返回 0（:98）；间隙/曲末二分落空返回 `(low-1).clamp(...)` 相邻行（:115），无「无当前行」语义。测试亦钉前奏=0（test/lyrics_subsystem_test.dart:150）。
- `lib/features/visualizer/lyrics/parsers/lrc_parser.dart:201-215`：`_mergeTranslation` 用 `transDoc.findLineIndex(orig.startTime)`（:207，内部叠加译文 offset）找候选，但 diff 用原始 `tLine.startTime - orig.startTime`（:210）未计译文 offset、亦未计原文 offset，350ms 阈值判定与定位口径不一致。
- 裁定点：前奏/间隙/曲末是否引入 -1（影响高亮与滚动 UI）+ 翻译对齐 offset 口径。

### APP2-149 仍在（中）
failed/timedOut 每 5s 无上限无退避自动 retry，未改。
- `lib/features/visualizer/plugins/projectm_bridge_contract.dart:127-128`：timeout 与 retryCooldown 均 5s；`_complete`/`_completeError` 失败即 `_scheduleRetry`（:265、:292）；`_scheduleRetry`（:296-302）固定 cooldown 后 `retry()`，无次数上限、无指数退避、无同路径失败记忆。坏文件在页面停留期间将无限原生解析、状态横幅周期翻动（select 同路径失败态仅靠 retryTimer 在途去重 :147-150）。
- 裁定点：重试上限/退避曲线/失败后停自动重试仅手动。

### APP2-160 部分修（低）
**【2026-12-21 复核已完成】** 批 D7 单文件选择器放行 .milkdrop（① 部分）。
三子项修一：本地 LRC 失败已不再静默；单文件选择器扩展名与目录导入自动选中仍在。
- 已修：`lib/features/visualizer_page.dart:302-314` `_pickLocalLrc` 读失败与解析为空均 `postNotice(l.vizLrcLoadFailed, warning)`（UX-VIZ-13）；目录导入 0 预设亦有提示（:504-508）。
- 仍在①：单文件选择器 `allowedExtensions: const ['milk']`（:445），而扫描支持 `.milkdrop`（`lib/features/visualizer/plugins/milkdrop_preset.dart:601`、`milkdrop_library.dart:68` extensions 含 `.milkdrop`），单选 `.milkdrop` 文件仍被拒。
- 仍在②：目录导入自动选中首项 `milkdropPresetPath: presets.first.filePath`（visualizer_page.dart:525-529），导入即切换当前预设。
- 裁定点：选择器是否放行 milkdrop；目录导入是否只登记不切换（或切到首项为预期）。

### AND-17 仍在（低）
**【2026-12-29 复核已完成】** 已修：HAL 重放部分失败发布 `degraded(replay_failed)`（提交 `bd1c7fe6a`；见待处理列表 §1.3）。
部分重放失败仍报 processing + 提示，degraded 语义未裁定。
- `core/android/hal/effect/AuradspEngine.cpp:244-255`：reconfigure 记录 `mLastReplayFailed = total - replayed` 后无条件 `return true`（部分失败不算失败）。
- `core/android/hal/src/AidlEffectBase.cpp:747-769`：ok 分支清旁通、置 `kProcessing`（:757），仅把 replayFailed 计数发布（:750-752），不因部分失败降 degraded；RESET 路径同（:860-891）。
- 「无提示」仍被反证：`app/auradsp_app/lib/features/settings/settings_audio_tab.dart:224-228` replayFailed>0 显示 `sessionReplayFailedHint`。
- 裁定点：部分重放失败时会话状态报 processing（现状+提示）还是 degraded。

### AND-20 仍在（中）
**【2026-12-29 复核已完成】** 已修：守护进程排除 ownerUid 与 audioserver（提交 `149046361`；见待处理列表 §1.3）。
daemon 排除范围与 App 侧不一致、空名单全放行，未改。
- `app/auradsp_app/android/daemon/src/com/auradsp/watch/EffectCore.java:315` 传 `Process.myUid()`（daemon 为 root，即 0）；`SessionParser.java:73` 仅排除 `uid == selfUid`，即只排除 root 会话。AuraDSP App 自身 uid 与 system（1000）会话不排除。
- `WatchDaemon.java:434-439`：`allowedUids` 为空时不做名单过滤（空=全部，已定语义），eligible 全量 attach（:448-453）。
- App 侧对照：`RootEffectBridge.kt:357-358` 传 App 自身 uid 排除自身；daemon 启动参数已带 App uid 作所有者校验（WatchDaemonClient.kt:124-130，AND-01），但该 uid 未用于会话排除。
- 裁定点：daemon 是否应排除 App 自身 + system 会话（用所有者 uid），空名单语义维持不变。

### AND-32 仍在（中）
sepolicy 宽授权未收窄（且多一条）。
- `core/android/ksu_module/sepolicy.rule:7-15`：hal 对 self/tmpfs/unlabeled file 全套 `{create open read write getattr setattr lock map}`；audioserver 对 hal/tmpfs/unlabeled file `{read write map getattr ioctl lock}` + fd use。远超 memfd 映射所需（unlabeled 全域可写可映射）。
- :19 新增 `allow hal_audio_default tmpfs filesystem getattr`（2026-12-06 D2 真机定罪所需，有注释依据）。
- 裁定点：威胁模型取舍——收窄需真机 AVC 逐条验证（memfd 实际标签、ioctl/lock/setattr 是否必需），无真机证据前维持现状或排期验证。

### AND-48 仍在（低）
**【2026-12-29 复核已完成】** 已修：Manifest 备份白名单与契约门禁（提交 `b6f0e86c7`；见待处理列表 §1.3）。
备份面仍无产品取舍记录。
- `app/auradsp_app/android/app/src/main/AndroidManifest.xml:20-24` application 无 `allowBackup`/`dataExtractionRules`/`fullBackupContent`；全量 grep `allowBackup|dataExtractionRules|fullBackupContent` 于 `app/auradsp_app/android` 与 `core/android` 零命中（debug/profile manifest 亦无）。
- 备份范围由平台默认决定（Auto Backup 默认开，含 shared_prefs/文件，视 targetSdk 与设备而定）。
- 裁定点：是否显式声明备份策略（全关/白名单排除凭据与缓存类数据）并留记录。
