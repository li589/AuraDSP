# AuraDSP 交互设计审查 — 横切面（l10n / Android 触摸与返回 / 全局缩放与滚动）

- 仓库 HEAD `3b279331`，范围 `app/auradsp_app`，只读审查，未改代码。
- 方法：arb 键集脚本比对、全仓 grep 计数、关键文件源码判读。无真机/模拟器实测，触摸尺寸按逻辑像素静态推算。

## 实测数字

- arb 键数：zh 1303 / en 1303 / ja 1302；zh↔en 键集完全一致；ja 缺 1 键；三语占位符不一致 0；空值 0。
- zh==en 同值（>3 字符）13 条，均为专名/术语（AuraDSP、ASIO Client、MilkDrop、Shizuku 等），无未译嫌疑；zh==ja 同值 16 条，其中 4 条为中文未译（见 UX-X-04）。
- lib 内（l10n 外）含中文字符串字面量 518 处（含注释剔除后口径）；其中用户可见硬编码集中在 state 层 postNotice（`postNotice('中文…')` 38 处，走 l10n 的仅 2 处）。
- PopScope 1 处（aura_choice_dialog）、WillPopScope/onPopInvoked/SystemNavigator/BackButton 均为 0；showDialog/showModalBottomSheet 共 20 处。
- GestureDetector 36 处、Listener 173 处、Tooltip 184 处、Semantics 7 处、HapticFeedback 0 处、onLongPress 1 处。
- ScrollBehavior 自定义 0 处；ScrollConfiguration 局部 copyWith 13 处，其中补 `PointerDeviceKind.mouse` 拖拽的仅 2 处；InteractiveViewer 1 处；SafeArea 9 处；textScaler 引用 8 处（均为透传/测量，无钳制）。

## 发现

### UX-X-01 [中] state 层通知文案硬编码中文，en/ja 用户收到中文通知
- 位置：`lib/core/state/state_audio_android.dart`（约 14 处，如 :179/:250/:861/:927）、`state_audio_pipeline.dart`（约 12 处，如 :144/:423/:1201）、`state_events.dart`（约 8 处，如 :1531/:1677）、`state_core.dart:1045`、`state_chain.dart:308/350` 等；`postNotice('…')` 全仓 38 处，走 l10n 的仅 2 处。另 `lib/core/plugins/plugin_manager.dart:220`、`plugin_manager_slots.dart:26` 的 `_lastError` 亦为中文硬编码。
- 现象：界面其余部分三语齐全，但运行期通知/错误（捕获失败、设备变更、APO 附加、插件隔离等关键反馈）在 state 层拼中文字符串，`postNotice(String)`（`lib/core/state.dart:1680`）无 locale 入参。
- 用户影响：英文/日文用户在最需要看懂的故障时刻看到整句中文；Android 全局模式的授权/失效通知全在此列。
- 建议：postNotice 改传 l10n 键+参数（或 notice 对象由 UI 层本地化），state 层只发结构化事件；`_lastError` 同理。

### UX-X-02 [中] AuraChoiceChip 触摸高度约 22px，低于自家 44px 标准且未接抬升器
- 位置：`lib/ui/widgets.dart:1224-1238`（padding vertical 4 + 11px 字体）；调用 8 处（`eq_card.dart:120/127/134/196/205`、`cards_common.dart:160/319`、`interactive_eq.dart:108`）。
- 现象：仓库已有 `AuraTouchTargets.min=44` 与 `AuraTouchTarget` 抬升器（`lib/core/ui_helpers.dart:176-191`，触屏把命中盒抬到 44/48、视觉不变），但 ChoiceChip 本体未包、调用处也未包（全仓 AuraTouchTarget 实际使用仅 2 处：`chain_order_card.dart:461`、`chrome.dart:1379`）。
- 用户影响：Android 上 EQ 段数/模式等高频选项命中高约 22dp，相邻 chip 间距小，易误触相邻项。
- 建议：AuraChoiceChip 内部 InkWell 外包 AuraTouchTarget(min:44)，与 InfoBadge 同口径。

### UX-X-03 [中] Android 返回键：非主页 tab 与沉浸视效下直接退出 App
- 位置：全仓 PopScope 仅 `lib/ui/aura_choice_dialog.dart:64`（blocking 对话框）；shell 为 IndexedStack 单路由（`lib/features/shell.dart:367` 起），无根级 PopScope；视效沉浸 `lib/features/visualizer_page.dart:509-544`（immersiveSticky）无返回拦截；AndroidManifest 无 `enableOnBackInvokedCallback`（预测返回未启用）。
- 现象：对话框/底单是独立路由，返回正常关闭（无发现）；但停在效果/插件/视效等非主页 tab、或视效沉浸全屏时按系统返回，直接退出 App，而非回主页/退沉浸。
- 用户影响：Android 肌肉记忆「返回=上一层」被打破，沉浸看视效时误触返回即杀进程（音频处理随之停，取决于前台服务）；重进需重新走授权/接管流程的模式代价更高。
- 建议：shell 根加 PopScope：沉浸时先退沉浸，非主页先回主页，主页再放行退出；顺带启用预测返回回调。

### UX-X-04 [中] ja 缺 1 键 + 4 条未译，日文界面出现中文
- 位置：`lib/l10n/app_ja.arb` 缺 `visualizerPresetLoadFailed`（zh「这个预设没能加载出来，先用备用效果显示，换个预设试试」），gen 回退中文（`lib/l10n/gen/app_localizations_ja.dart:2059`）；未译同值：`testWaveTitle`「波形生成」、`linuxAlsaDeviceUnset`「default（未指定）」、`eqBands`「{n}段」、`fxCatFront`「前置整形」。
- 用户影响：日文用户在预设加载失败时看到整句中文；其余 4 条为短标签，汉字可猜但显未完成。
- 建议：补 ja 译文并再生 gen；加一条 arb 键集一致性测试防再漂移（现 zh/en 已齐，缺口只在 ja）。

### UX-X-05 [中] 全局未开鼠标拖拽滚动，横向选项条溢出时桌面鼠标拖不动
- 位置：`lib/main.dart:352` MaterialApp 无 `scrollBehavior`（默认 dragDevices 不含 mouse）；局部补 mouse 的仅 `eel_manual_panel.dart:312`、`plugins_page.dart:393`；横向溢出选项条 `lib/features/effects/cards_common.dart:272-281` 明确 `scrollbars:false` 且未补 dragDevices。
- 现象：纵向页面靠滚轮/滚动条无碍；但窄窗下 LabeledChoiceRow 选项超宽变横向滚动条后，无滚动条、鼠标拖不动，只剩 Shift+滚轮/触摸板横滑（不易发现）。
- 用户影响：桌面窄窗用户可能以为右侧选项不存在/点不到。
- 建议：MaterialApp 设全局 ScrollBehavior 加入 mouse（桌面形态），或至少给该横向条补 dragDevices 并保留细滚动条/边缘渐隐提示。

### UX-X-06 [低] 启动失败页硬编码中文
- 位置：`lib/main.dart:326`「AuraDSP 启动失败」、`:338`「重试」（bootError 正文亦为中文拼接，见 :330）。
- 现象：l10n 尚未就绪的兜底页可理解，但 en/ja 用户启动失败时全中文。
- 建议：按 platformDispatcher locale 在三语间选硬编码兜底串，成本低。

### UX-X-07 [低] 零星控件文案未走 l10n
- 位置：`lib/features/chain/chain_spectrum_analyzer.dart:1446`（tooltip「切换至几何折线/平滑曲线模式」）、`:1527`（label「全部」）、`:1568`（Text「VB 总线:」）。
- 建议：补 arb 键；其余 Text/label/title/hintText/tooltip 硬编码中文 grep 无其他命中（aura_choice_dialog 注释示例除外）。

### UX-X-08 [低] 两处二分/回退式本地化
- 位置：`lib/core/param_schema.dart` 9 处 `options:` 中文选项（:209/:398/:475/:685/:749/:1164/:1428/:1490 等），仅经 `ParamChoiceChips` 的 `labels ?? param.options` 回退（`cards_common.dart:151`），该组件生产代码无调用（仅测试），实际卡片均传 l10n labels——当前无用户影响，属埋雷；EEL 手册 `eel_manual_panel.dart:346/392` 以 isZh 二分 zh/en，ja 用户看英文手册（内容量大，可接受，但与三语口径不一致）。
- 建议：param.options 改为键或删除回退；手册 ja 明确标注英文或补译分类名。

### UX-X-09 [低] 小命中区：DSP 状态丸与 shrinkWrap 开关
- 位置：`lib/ui/widgets.dart:396` 状态丸高 28 且左半可点切换全局旁路（误触代价高：直接旁路全部效果）；`arbmag_card.dart:577-617`、`comp_card.dart:94`、`post_card.dart:208` 共 6 处 Switch `tapTargetSize: shrinkWrap`；主题 slider thumb 半径 6（`theme.dart:218`，overlay 16）。
- 建议：状态丸触屏抬升至 44；shrinkWrap 开关外包 AuraTouchTarget；slider 视觉可保留、确认拖拽命中高不低于 40。

### UX-X-10 [低] 旋钮纵拖与页面滚动同轴、双击重置不可发现、无触觉反馈
- 位置：`input_card.dart:139-156`（68px 增益旋钮）、`interactive_eq.dart:527-550`（60px Q 旋钮）：onVerticalDrag 与页面纵向滚动抢手势（从旋钮起手滑页面会改参数）；onDoubleTap 重置仅靠 Tooltip 说明（触摸无 hover）；全仓 HapticFeedback 0 处。
- 建议：旋钮拖动加轻触觉/吸附刻度反馈；重置入口在触摸端给可见提示或长按菜单；或拖动前需短按住（与滚动区分）。

### UX-X-11 [低] 信号链 InteractiveViewer：滚轮被吞、无滚轮缩放
- 位置：`lib/features/chain/chain_scifi_flow_panel.dart:340-375`：Listener 独占消费 PointerScrollEvent 后不做缩放（只防外层滚动），minScale 0.3/maxScale 2.5 靠双指/触摸板捏合与浮动条按钮；面板高 240（:318），触摸 pan 与页面纵滚同区竞争。
- 用户影响：桌面用户滚轮在该面板上既不滚页也不缩放，像「卡住」。
- 建议：滚轮映射为以指针为中心的缩放（Ctrl+滚轮或直接滚轮），或至少不吞事件让页面滚动。

### UX-X-12 [低] 术语与长文案密度
- 位置：`channelBalanceHint` 同句混用「每个声道…单通道控制」；全仓 zh「声道」77 处 vs「通道」10 处（多为 ASIO/系统通道语境，基本可分）；最长文案 `linuxAlsaExpertHint` 186 字、`linuxAlsaLoopbackWarning` 135 字，专家提示信息密度高（内容本身平实、无「您」、术语「插件/预设/采样率」全仓一致，无发现项）。
- 建议：channelBalanceHint 统一「声道」；超长专家提示拆「一句话结论+展开详情」。

## 无发现（明确核过）
- arb 占位符三语一致（0 不一致）、空值 0、zh/en 键集全等；中文文案平实度抽查合格（S2 平实化成果保持，长文案为专家向说明）。
- textScaler 未被钳制（8 处引用均为透传测量），系统大字体可生效；主题未全局压缩 visualDensity，底栏高 64，IconButton 默认命中区未被主题缩小。
- SafeArea：shell 根（`shell.dart:319`，避状态栏/手势条）、对话框约束含 padding/viewInsets（`aura_dialog.dart:42-44`，键盘避让）、底单/抽屉多处 SafeArea。
- blocking 对话框 barrierDismissible=false + PopScope canPop=!blocking（`aura_choice_dialog.dart:61-66`），误触/返回不能跳过决策；其余对话框返回关闭行为正常。
- Scrollbar 主题：厚 8、hover 加深（`theme.dart:285-296`）；歌词页滚动条常显且 hover 才可拖（`lyric_view.dart:323-324`）。

## 覆盖清单
- (a) l10n：三语键集/占位符/同值/空值脚本比对 ✓；中文平实与术语抽查（插件/预设/声道/采样率等词频+长文案）✓；硬编码中文全仓 grep 并分类（postNotice/控件/注释/日志/手册）✓。
- (b) Android：PopScope/WillPopScope/onPopInvoked/SystemNavigator/BackButton 全仓 grep ✓；对话框路由与 barrierDismissible ✓；GestureDetector 36 处手势面判读 ✓；主题密度/触摸目标（theme.dart 全读）✓；textScaler ✓；SafeArea/沉浸/手势区 ✓；AndroidManifest 返回与软键盘 ✓。
- (c) 缩放滚动：MaterialApp scrollBehavior ✓；ScrollConfiguration 13 处逐处 ✓；Scrollbar 主题 ✓；InteractiveViewer 唯一使用处 ✓；横向滚动条 5 文件 ✓。
- 未覆盖：真机触摸实测、TalkBack/无障碍语义逐控件、字体缩放 1.3x+ 下的实际溢出（属各页面分区）、ja 译文质量通读。
