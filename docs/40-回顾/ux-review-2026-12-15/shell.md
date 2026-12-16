# 交互设计审查 — 外壳与导航分区

- 仓库 HEAD：`3b279331`；范围：shell / home / chain_page + chain/ 四件 / preset_sheet / notice_host / chrome / widgets（features 下 chrome.dart、widgets.dart 为 re-export 薄壳，实际实现在 lib/ui/，一并审查）。
- 方法：逐文件通读源码，按六维清单核对；只报有源码证据者。触控目标口径：项目自定 R7（触屏行内 44、孤立图标 48，`lib/core/ui_helpers.dart:176-185`），与任务口径（≥44、Android 建议 48）一致。
- 计数：高 6 / 中 18 / 低 12，共 36 条。

---

## 1. 显示文字内容

### UX-SHELL-01频响卡与信号流面板整片硬编码中文，未走 l10n
- 位置：`lib/features/chain/chain_spectrum_analyzer.dart:1389`（「范围 … dB」）、`:1447`（模式切换 tooltip）、`:1533`（「全部」）、`:1568`（「VB 总线:」）、`:1625`（「PDC 延迟: …」）；`lib/features/chain/chain_scifi_flow_panel.dart:204`（「全局信号流顺序」）、`:238-258`（「N 活跃 / N 插件 / N 旁路」）、`:299`（「收起面板/显示全景」）、`:408`（「N% 复位」）、`:423`（手势提示）。
- 现象：同卡标题已走 l10n（`chainFinalResponseTitle`），但控件与读数文案写死中文；arb 有 en/ja 两套。
- 影响：英文/日文用户在处理链页看到中英混排，关键控件（声道选择、模式切换）不可读。
- 建议：全部抽 arb 键（数值串用 placeholder），与标题同批迁移。

### UX-SHELL-02主页状态提示硬编码「● live」，且错误态误报「空闲」
- 位置：`lib/features/home_page.dart:678-685`（`_StateHint`）。
- 现象：processing 显示英文 `● live`；error 态落入 else 显示 `l.stateIdle`（空闲），与 Hero 大字「失效」和顶栏徽标自相矛盾。
- 影响：引擎故障时频谱卡右上角说「空闲」，用户误判为只是没声音。
- 建议：四态与 `engineDisplay` 一一对应走 l10n，error 用 `stateError` + error 色。

### UX-SHELL-03顶栏宽屏状态舱硬编码英文 DSP 状态词
- 位置：`lib/ui/widgets.dart:388-393`（`DSP FAULT/BYPASS/ACTIVE/STANDBY`）；窄屏 `StateBadge`（`:518-524`）走 l10n，两处口径不一致。
- 影响：中文用户宽屏看到英文状态、窄屏看到中文，同一状态两种说法；「STANDBY」与主页「空闲」亦不一致。
- 建议：统一走 `stateProcessing/stateBypass/stateIdle/stateError`，或明确登记为工业风英文例外并两处一致。

### UX-SHELL-04插件槽标题重复格式名
- 位置：`lib/features/chain/chain_plugin_slots_card.dart:120-146`；arb `chainSlotActive` 已含 `({fmt})`，右侧又挂一枚 format 徽标。
- 影响：窄屏本就紧张，重复信息挤压插件名（单行省略）。
- 建议：标题去掉格式或去掉徽标，二选一。

### UX-SHELL-05电源开关 tooltip 只报状态不报动作
- 位置：`lib/features/shell.dart:716`（底栏）、`lib/features/home_page.dart:289`（主页）。
- 现象：tooltip/语义标签是「处理中/旁路」（当前状态），不是「点击旁路/点击开启」。
- 影响：首次使用者悬停只知状态、不知点了会发生什么；读屏用户同理。
- 建议：tooltip 改动作式（「旁路（当前处理中）」），语义标签保留状态 + toggled。

### UX-SHELL-06底栏标签 10px + 单行省略，长语言被截
- 位置：`lib/features/shell.dart:870-889`。
- 现象：360dp 下每项约 71dp，ja「ビジュアライザー」、en「Visualizer」在 10px 下必然省略号；字号本身低于可读下限。
- 影响：日/英用户底栏最后一项只剩半截词，靠图标猜。
- 建议：标签允许缩字（FittedBox scaleDown）或为长语言备短标签键；字号至少 11。

---

## 2. 控件尺寸

### UX-SHELL-07预设删除按钮命中区约 21dp 且紧贴「点击应用」行
- 位置：`lib/features/preset_sheet.dart:237-255`（13px 图标 + 4px padding），行本体 onTap 即应用预设（`:183-191`）。
- 现象：远低于项目自定 44 触屏口径；删除与应用只隔 8dp，图标还是与关闭同形的 `close_rounded`，无 tooltip/语义。
- 影响：Android 上想删预设极易误触成应用（或反之），且删除要二次确认、应用却即时生效，误触代价不对称。
- 建议：命中盒抬到 44（AuraTouchTarget）、图标换 `delete_outline`、加 tooltip/语义「删除预设」。

### UX-SHELL-08处理链行内多个小目标：拖柄 32×40、跳转箭头约 20×24、复位 32×32
- 位置：`lib/features/chain/chain_order_card.dart:256-266`（拖柄）、`:379-398`（chevron，仅 2/4 padding）、`:156-164`（复位 IconButton 约束 32×32，触屏不放大）。
- 现象：均低于 44；整行不可点、只有小箭头能跳效果页，可发现性差。
- 影响：窄屏/Android 拖拽调序与跳转频繁误触旁路胶囊或拖错行。
- 建议：拖柄宽抬到 44、箭头命中盒 44 并给 tooltip（「打开该效果」）、复位按钮触屏走 48 口径；或整行名称区也可点跳转。

### UX-SHELL-09声道选择胶囊约 22dp 高且零间距相邻
- 位置：`lib/features/chain/chain_spectrum_analyzer.dart:1670-1695`（padding 纵 3 + 11px 字），胶囊组 `spacing: 0`（`:1523-1527`）。
- 影响：8 声道时 FL/FR/C/LFE… 紧挨，触屏必误触相邻声道。
- 建议：触屏命中高抬到 44、胶囊间留 4–8 间距（组内换行已支持）。

### UX-SHELL-10左栏导航项高 40、收起钮 28×32、品牌展开钮 32×32
- 位置：`lib/core/tokens.g.dart:83`（navItemH=40，经 `shell.dart:1187` 使用）、`shell.dart:1053-1054`（_RailToggle 28×32）、`shell.dart:953-954`（_BrandTapTarget 32×32）。
- 现象：左栏在 ≥600 出现，含 Android 平板/折叠屏触屏场景，尺寸按指针口径定死、不随 `usesTouchInput` 放大（顶栏 _IconAction 已有 48 触屏口径，左栏没有）。
- 影响：平板触屏导航误触相邻项。
- 建议：触屏时 navItemH 抬到 48、toggle/brand 命中盒 44。

### UX-SHELL-11预设行高约 34dp、保存按钮空名静默无反应
- 位置：`lib/features/preset_sheet.dart:196-198`（行 padding 纵 sm）、`:315-316`（name 为空直接 return，按钮保持启用外观）。
- 影响：行目标偏小；用户点「保存」无任何反馈，以为按钮坏了。
- 建议：行最小高 48；空名时按钮置灰或点击后提示「先输入名称」并聚焦输入框。

### UX-SHELL-12dense 分段控件 30 高不随触屏放大
- 位置：`lib/ui/chrome.dart:1105-1108`（注释明示 dense 维持 30）。
- 现象：与 R7-b 口径自相矛盾，是刻意取舍但无下限保护；窄屏密集卡片里仍是触摸目标。
- 建议：dense 触屏下限至少 36–40，或登记例外清单。

### UX-SHELL-13信号流面板复位钮约 24dp 高、展开条语义缺失
- 位置：`lib/features/chain/chain_scifi_flow_panel.dart:383-416`（padding 纵 4 + 10.5 字）、`:167`（展开 InkWell 无 Semantics expanded）。
- 建议：命中盒抬高；展开条加 `Semantics(button:true, expanded:...)`。

---

## 3. 符号图标

### UX-SHELL-14自定义控件普遍无语义/键盘可达性
- 位置：`AuraSwitch`（`lib/ui/chrome.dart:1007`）、`AuraSegmented`（`:1148`）、`AuraChip`（`:1359`）、左栏 `_NavItem`（`shell.dart:1162`）、主页 `_PowerButton`（`home_page.dart:290`）、顶栏 `_IconAction`（`shell.dart:1389`）均为裸 GestureDetector，无 Semantics(button/toggled/selected)、无 Focus/快捷键激活。
- 现象：底栏项与底栏电源已做语义（`shell.dart:716-721`、`:843-846`），但左栏导航、开关、分段、芯片、顶栏图标没有；读屏无法识别为可操作控件，桌面键盘 Tab/Enter/Space 完全走不通。
- 影响：读屏与纯键盘用户在外壳层即被阻断（开关状态、当前页、选中段都读不到）。
- 建议：控件层统一补 Semantics + FocusableActionDetector（或改 InkWell 并显式语义），一次修全站。

### UX-SHELL-15收起态左栏纯图标导航无 tooltip
- 位置：`shell.dart:1187-1195`（collapsed 只画图标）；对比品牌钮有 tip（`:545-549`）。
- 影响：收起后六个图标（尤其 chain 的 swap_vert、liveprog 的 code）只能猜；触屏无 hover 更无从得知。
- 建议：collapsed 时给每个 NavItem 加 Tooltip（label）+ 语义标签。

### UX-SHELL-16钉死级锁形图标无解释，离散 MC 下复位按钮是假动作
- 位置：`chain_order_card.dart:247-253`（lock 图标无 tooltip）、`:96-101`（`_resetToDefault` 在 `_discreteMc` 时只改本地 `_order` 不下发引擎）。
- 现象：用户不知为何有的行不能拖；MC 模式点「恢复默认」列表变了、引擎没变，下次模型变更又弹回——显示与实际不一致。
- 建议：锁图标加 tooltip「位置由引擎固定」；MC 下隐藏/置灰复位并说明，或真正下发。

### UX-SHELL-17顶栏状态舱整块可点切旁路但外观是只读读数
- 位置：`lib/ui/widgets.dart:407-451`（左半点击 togglePower）、`:456-492`（右半点击重测延迟），高仅 28（`:396`）。
- 现象：无按钮外观、无按压态区分（InkWell 水波纹之外），靠 tooltip 才知道能点；误触即全局旁路/静音。
- 影响：想看延迟误触旁路，声音突然没了且不易联想到刚才的点击。
- 建议：加可点暗示（边框/图标）或把旁路动作移出读数区；至少触屏命中高抬到 44。

### UX-SHELL-18导航图标选中态区分弱（plugins/chain 两态同图）
- 位置：`shell.dart:639-648`：plugins、chain 的 icon 与 active 同为实心图，仅靠颜色 + 底色区分；其余四项有描边→实心变化。
- 影响：色弱用户/强光下当前页辨识弱于其他项。
- 建议：plugins 用 extension_outlined、chain 找描边变体，六项统一两态。

### UX-SHELL-19主题快切无当前主题指示
- 位置：`shell.dart:1263-1271`、`:490-494`（循环切换，无名称反馈）。
- 影响：连点数次后不知当前是哪套配色，只能凭观感。
- 建议：tooltip 带当前主题名，或切换时发一条 notice。

### UX-SHELL-20帮助问号徽标在触屏静止时不可见
- 位置：`lib/core/ui_helpers.dart:268-278`（触屏仅滚动中及停后 2.6s 显示），经 SectionTitle/AdvancedSection 使用（`lib/ui/widgets.dart:319-322`、`:655-658`）。
- 现象：静止阅读时帮助入口消失，滚动时出现却难以准确点中；新用户根本不知道有说明。
- 建议：触屏常驻低透明度显示，或首次进入时闪现一次教学。

---

## 4. 缩放与滚动控制

### UX-SHELL-21处理链内嵌列表与整页滚动嵌套打架
- 位置：`chain_order_card.dart:170-179`（高度 clamp 到屏高 60% 的 ReorderableListView + ScrollTrap），外层 PageScaffold 整页滚动（`lib/ui/chrome.dart:161-175`）。
- 现象：手指落在列表区只能滚列表、滚不到页面下方插件卡；桌面滚轮被 ScrollTrap 独占（设计如此）但列表滚到底后余量不串页，用户需把指针移出卡片才能继续滚页。
- 影响：长链（19 级）在手机上形成「滚动陷阱」，下方内容难到达。
- 建议：触屏下列表不设内滚（全高展开随页滚）或加明确的滚动条/边缘提示；桌面允许滚到底后串页。

### UX-SHELL-22信号流面板平移手势吞掉页面滚动且可把内容拖丢
- 位置：`chain_scifi_flow_panel.dart:345-372`（InteractiveViewer，boundaryMargin 横 2400/纵 150，minScale 0.3）。
- 现象：展开后在面板上竖滑是平移画布而非滚页；内容可被拖到完全出屏，只剩右上角小复位钮（见 UX-SHELL-13）；滚轮被 Listener 独占消费（`:348-355`），与提示文案「滚轮独立缩放」（`:423`）是否真缩放取决于与 InteractiveViewer 内部 resolver 的注册顺序，源码层面不可靠。
- 影响：Android 用户展开面板后容易「卡住」滚不动页、找不到信号链。
- 建议：限制 boundaryMargin 到内容尺寸、双击复位、竖直手势让给页面（或面板默认收起且展开后给明确关闭区）；滚轮缩放实测后修正文案或实现。

### UX-SHELL-23页面主滚动无可见滚动条
- 位置：`lib/ui/chrome.dart:161-175`（SingleChildScrollView 未包 Scrollbar）；左栏导航滚动亦关滚动条（`shell.dart:586-589`，注释明示）。
- 影响：桌面长页无位置指示、无拖拽滚动条快跳；左栏大字号溢出时无「还能滚」暗示。
- 建议：桌面指针环境显示细滚动条（thumbVisibility 按输入模式）。

### UX-SHELL-24底栏自动收起后无手势唤回
- 位置：`shell.dart:262-300`（仅上滚/回顶/重选当前页唤回；收起时导航不可见不可点）。
- 现象：用户停在页面中段想切页，必须先上滚一段；无底部上滑/点按边缘唤回。
- 建议：屏幕底边加透明上滑/点按唤回区，或收起时保留一线把手。

---

## 5. 窄屏适配与内容溢出

### UX-SHELL-25插件槽行在 360dp 下固定件挤爆、名称被压没
- 位置：`chain_plugin_slots_card.dart:75-215`：32 徽章 + Expanded 详情 + 插入阶段下拉（固有宽，英文标签如 Post-Limiter）+ compact IconButton + AuraChip，全部同行不换行。
- 现象：360 宽扣除页边距/卡片内边距后可用约 272dp，固定件合计已接近或超过，Expanded 详情被压到只剩省略号，状态行逐字换行；文字缩放 1.3 倍必溢出。
- 影响：手机/窄窗下看不清挂了什么插件、什么状态。
- 建议：窄屏改为两行布局（详情一行、控件一行）或下拉改短标签 + 芯片下沉。

### UX-SHELL-26Android 上仍整卡展示插件槽与 PDC（平台无插件宿主）
- 位置：`chain_page.dart:116` 无条件挂 `ChainPluginSlotsCard`；对比 shell 左栏/顶栏按 `PlatformProfile.supportsPlugins` 隐藏插件页（`shell.dart:165-172`、`:1263` 附近）。
- 现象：Android 处理链页底部有四格「未挂载插件」+ PDC 开关，永远用不了。
- 影响：无意义占屏、误导用户以为能挂插件。
- 建议：与导航同口径，`!supportsPlugins` 时整卡不渲染（或折叠为一行说明）。

### UX-SHELL-27预设面板宽屏全宽拉伸、无最大宽
- 位置：`preset_sheet.dart:21-27`（showModalBottomSheet 无 constraints）、`:104-114`（仅 maxHeight 72%）。
- 现象：桌面超宽屏下面板横贯整窗，预设名与删除钮相距上千像素，保存行输入框无限拉长。
- 建议：constraints maxWidth 560 居中（Material 3 bottom sheet 规范）。

### UX-SHELL-28固定高徽标/读数在文字缩放 1.3–2.0 下裁字
- 位置：`StateBadge`/`MasterStatusConsole`/`LatencyBadge` 高 28 写死（`lib/ui/widgets.dart:396`、`:525`、`:573`）；主页声道标签宽 22 写死无省略（`home_page.dart:561-568`，9px 字）；dB 纵轴宽 26（`home_page.dart:634-651`）。
- 现象：系统字体放大后徽标文字被上下裁切，FL/LFE 标签溢出格子。
- 影响：大字体用户（无障碍刚需）状态读数不可读。
- 建议：徽标改 minHeight + 允许增高；标签格宽随 textScaler 或允许省略。

### UX-SHELL-29360dp 下处理链行名称被电平表与胶囊挤到只剩几字
- 位置：`chain_order_card.dart:240-398`：拖柄 32 + 序号 24 + 旁路胶囊 + 8 声道电平表（约 55）+ 箭头，`hideRowMeters` 阈值 <340（`:140`），360 仍全显。
- 现象：名称区只剩约 60dp，中文效果名（12.5px）截断到 4–5 字；分类徽标已在 <380 隐藏（`:307`）但电平表没让位。
- 建议：360 档隐藏或缩窄电平表（只留 L/R 两柱），优先保名称。

### UX-SHELL-30Hero 大状态字 40px 单行省略
- 位置：`home_page.dart:198-205`。
- 现象：窄屏 + 大字体下「Processing」类长词被省略号截断，主状态反而读不全。
- 建议：允许缩字 FittedBox 或两行。

### UX-SHELL-31设置对话框横屏手机高度受限无内边距适配
- 位置：`shell.dart:459-488`（maxHeight 640、insetPadding 窄屏 md）。
- 现象：横屏高约 360 时对话框贴满，SettingsPage 内部滚动承担；关闭入口依赖设置页自身（本分区外），外壳未给显式关闭钮。
- 建议：对话框右上角加关闭钮，横屏 inset 减小。

---

## 6. Android 触摸与返回键

### UX-SHELL-32Android 返回键在任意页直接退出应用
- 位置：`shell.dart:319-456`（Scaffold 无 PopScope）；全仓仅 `lib/ui/aura_choice_dialog.dart:64` 有 PopScope。
- 现象：从效果/脚本/处理链/可视化页按系统返回（手势或按键）直接退到桌面，不回默认页；预测性返回动画亦呈「退出」。
- 影响：与 Android 导航惯例相悖，误滑返回即丢现场（虽引擎可能驻留，界面重进要重走）。
- 建议：根部 PopScope：非默认页先回效果页（窄屏默认），默认页才放行退出；底栏收起时返回先唤回底栏。

### UX-SHELL-33频响图探针只有鼠标 hover，触屏无读数
- 位置：`chain_spectrum_analyzer.dart:1642-1644`（MouseRegion.onHover/onExit，无 GestureDetector/Listener 触摸处理）。
- 现象：十字准星与悬浮数值（painter `:1942` 起）只响应鼠标；Android 点按/拖动图表无任何反馈。
- 影响：手机上无法读某频率点的增益，图表只剩看个形状。
- 建议：加 onTapDown/onPanUpdate 写同一 `_hoverPos`，抬手保留或延时消失。

### UX-SHELL-34预设面板通知被面板遮住、4 秒后过期
- 位置：`preset_sheet.dart:183-191`（应用后 postNotice 且不关面板）、`:243-252`（删除）、`:323-332`（保存）；通知呈现 `notice_host.dart:119-135`（SnackBar 4 秒、默认 fixed 行为）。
- 现象：SnackBar 在 Scaffold 层、模态面板在其上，应用/保存/删除的反馈用户看不见，等关面板已过期；同名覆盖更是事后通知（`:319-332`，无事前确认）。
- 影响：用户点预设后无可见确认（仅高亮变化），覆盖旧预设无预警。
- 建议：应用后关面板再发通知，或面板内嵌反馈；同名覆盖改事前确认对话框。

### UX-SHELL-35通知条固定 4 秒、遮挡底栏电源开关、长错误读不完
- 位置：`notice_host.dart:119-135`（duration 恒 4s、showCloseIcon、无 action、默认 fixed 贴底）。
- 现象：窄屏 SnackBar 盖住底栏中心电源开关与导航；引擎错误长文 4 秒读不完且队列逐条各占 4 秒；桌面宽屏则横贯整窗底部。
- 建议：error 级延长/常驻至手动关闭；floating 行为 + 底边距避开底栏（或限宽居中）；重要通知带动作（如「查看」）。

### UX-SHELL-36预设面板下滑关闭与列表滚动、输入丢失
- 位置：`preset_sheet.dart:21-27`（无 drag handle）、`:137-160`（ListView）、`:308-313`（保存名输入框无 textInputAction/提交）。
- 现象：无拖拽把手暗示可下滑关；已输入保存名时下滑/返回直接丢弃无提示；键盘回车不能保存。
- 建议：加 drag handle；输入非空时拦截关闭确认；TextField 加 onSubmitted=保存。

---

## 附：覆盖文件清单

| 文件 | 行数 | 审查方式 |
|---|---|---|
| lib/features/shell.dart | 1440 | 全文通读 |
| lib/features/home_page.dart | 701 | 全文通读 |
| lib/features/chain_page.dart | 128 | 全文通读 |
| lib/features/chain/chain_order_card.dart | 734 | 通读交互部分（1–610），电平绘制细节略 |
| lib/features/chain/chain_plugin_slots_card.dart | 275 | 全文通读 |
| lib/features/chain/chain_scifi_flow_panel.dart | 1041 | 通读交互部分（130–460），节点绘制细节略 |
| lib/features/chain/chain_spectrum_analyzer.dart | 2054 | 通读 UI 构建部分（1380–1760），传递函数计算略 |
| lib/features/preset_sheet.dart | 353 | 全文通读 |
| lib/features/notice_host.dart | 139 | 全文通读 |
| lib/features/chrome.dart / widgets.dart | 3 / 3 | re-export 薄壳，追至实现 |
| lib/ui/chrome.dart | 1670 | 通读骨架与控件部分（1–330、976–1670），氛围绘制略 |
| lib/ui/widgets.dart | 1461 | 通读 1–700（卡片/徽标/折叠区），频谱绘制略 |
| 旁证 | — | lib/core/tokens.g.dart（尺寸）、lib/core/ui_helpers.dart（触控口径/InfoBadge）、lib/l10n/*.arb（文案抽查）、lib/platform/platform_profile.dart（supportsPlugins） |

未覆盖（非本分区）：effects/liveprog/plugins/settings/visualizer 各页内部、aura_dialog 等对话框组件、引擎与状态层。
