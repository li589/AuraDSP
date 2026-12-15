# 交互设计审查：设置与插件分区（2026-12-15）

- 范围：`lib/features/settings_page.dart`、`settings/` 全部（含 `panels/`）、`plugins_page.dart`、`plugins/` 全部；HEAD `3b279331`，只读源码审查，未运行真机。
- 共享控件基线（已核源码，不重复报）：`AuraSwitch` 触屏命中 44dp、`AuraChip` 包 `AuraTouchTarget` 抬到 44、`AuraSegmented`/`AuraDropdown` 触屏高 44、`AuraTouchTargets.min=44/iconButton=48`、`isCompactWidth` 为宽 <480dp，`SectionCard` 在 compact 时 trailing 默认换行到标题下方。本分区问题集中在**手写小控件未走这套抬升**、**危险操作无确认**、**窄屏单行多控件**三类。
- 文案总体平实（S2 已改一轮），后果说明多数到位（如声道填充、ALSA 专家模式）；文字维度发现以过期文案与裸诊断串为主。

## 一、显示文字内容

### UX-SET-01（低）空槽提示文案过期：只提 VST3/CLAP，漏 VST2
- 位置：`plugins/plugins_hero.dart:474`，文案 `lib/l10n/app_zh.arb` `plugMountEmptyHint`（en/ja 同步过期）。
- 现象：VST2 已解禁（筛选药丸含 VST2），空槽提示仍写「选择已安装的 VST3 / CLAP 插件」。
- 影响：只有 VST2 插件的用户会以为自己的插件不被支持。
- 建议：三语 arb 改为「VST3 / CLAP / VST2」或不列格式。

### UX-SET-02（中）裸诊断串硬编码英文、无解释
- 位置：`settings/panels/hardware_io_output.dart:436-450`（`fmtResyncs`/`phaseResyncs`/`paramsFailed`/`frames`）；`plugins/plugins_hero.dart:1007`（`proc N  in N  out N  ΔN`，10px 小字）。
- 现象：内部字段名直接上屏，未走 l10n，用户无从理解数字含义与是否异常。
- 影响：普通用户看到天书；出问题时也无法向支持者复述。
- 建议：改为平实标签（如「格式重同步次数」）走 arb，或收进「诊断详情」折叠区并加一句说明。

### UX-SET-03（中）路径尾部省略号藏掉最关键的末级目录名
- 位置：`plugins/plugin_scan_dirs_section.dart` 扫描目录行路径（尾部 ellipsis）；`plugins/plugins_hero.dart` 插件路径行；`plugins/plugins_list.dart` 列表行 `vendor • path` 单行省略。
- 现象：长路径只剩盘符与前几级，恰好截掉区分同名目录的末级名；完整路径仅靠 Tooltip（触屏长按才出）。
- 影响：多个相似目录/同名插件无法分辨，移除/载入前不敢点。
- 建议：路径用中间省略（保留末级）或双行显示末级+父级；触屏提供点按展开。

### UX-SET-04（中）测试页文件源已选不显示文件名
- 位置：`settings/settings_test_tab.dart:340-460`。
- 现象：选了音频文件后界面只有播放钮+进度条，不显示文件名；「未选择测试音频源」空状态消失后无任何已选标识。
- 影响：用户不知道当前播的是哪个文件，误以为没选上会重复选。
- 建议：播放行上方显示文件名（单行省略+Tooltip 全路径）。

### UX-SET-05（低）关于页赞助占位卡常驻正式界面
- 位置：`settings/settings_about_tab.dart:272`（`aboutDonatePlaceholder`「打赏链接与二维码尚未配置，后续将在此处展示」）。
- 现象：未完成功能的占位文案直接展示给所有用户。
- 影响：显得产品未完工。
- 建议：链接就绪前整卡隐藏。

### UX-SET-06（中）关于页参考项目 URL 呈链接色但不可点
- 位置：`settings/settings_about_tab.dart` `_refRow`（约 190-230）。
- 现象：URL 文本用 accent 色（与上方整行可点的链接行同色），实际只有右侧小图标钮可点，点 URL 无反应；URL 本身无省略号，长 URL 在窄屏/大字号下挤压行高。
- 影响：用户点 URL 没反应，以为坏了。
- 建议：整行可点与链接行统一；URL 加 ellipsis。

## 二、控件尺寸与误触

### UX-SET-07（高）「恢复默认配置/清除会话记忆」无确认、两 chip 相邻
- 位置：`settings/settings_system_tab.dart:59-73`。
- 现象：两个 chip 并排（间距 xs），点按立即执行并仅事后 toast；无确认对话框、无撤销。文案也不说明后果范围（恢复默认会清掉哪些设置）。
- 影响：误触即丢全部配置，不可逆；触屏上两 chip 命中区相邻更易点错。
- 建议：恢复默认加确认框并写明后果；两钮拉开距离或把危险项单独成行。

### UX-SET-08（高）APO 附加/一键卸载相邻无确认；三态复选命中 30×28
- 位置：`settings/panels/sections.dart:1148`（端点列表）、`:1189`（`_ApoTriBox` 30×28）、附加/卸载 chip 行（约 1030-1055）。
- 现象：端点行高约 32dp，三态框 30×28 远低于 44；「一键卸载」danger chip 与「附加」相邻，点按无确认。
- 影响：误触卸载 APO 导致系统音效消失且需重装附加；小框在触屏上难精准点中目标端点。
- 建议：行高抬到 44、三态框命中扩张；卸载加确认或与附加分行。

### UX-SET-09（中）驱动卸载/注销与重新检测相邻、无应用内确认
- 位置：`settings/panels/hardware_drivers.dart`（约 741-795、865-910）。
- 现象：danger chip 与普通操作同行相邻；唯一确认是提权 UAC 弹窗（用户可能习惯性点「是」）。
- 影响：误触卸载驱动，恢复成本高。
- 建议：应用内先弹确认说明后果，再走提权。

### UX-SET-10（中）测试页滑杆高 28、圆钮 14；播放钮 32×32
- 位置：`settings/settings_test_tab.dart:100`（`_TestSlider`）、`:197` 及文件播放钮（约 366-387）。
- 现象：手写滑杆无触控抬升，拖动命中带仅 28dp；波形/文件播放钮 32×32，均低于 44。
- 影响：Android 上调频率易误拖/点不中，扫频时更明显。
- 建议：命中带抬到 44（视觉可保持细），播放钮包 `AuraTouchTarget`。

### UX-SET-11（中）VB 按路 MiniToggle 30×18 与复选框 30×28 相邻
- 位置：`settings/panels/vb_theme.dart:401`（Checkbox shrinkWrap）、`:474-510`（`_MiniToggle`）。
- 现象：两个小控件间距 xs 并排，语义还不同（插件开关 vs 路由开关），无命中扩张。
- 影响：触屏极易点错开关，改错路由自己还不知道。
- 建议：两者命中抬到 44 并拉开间距，或合并为一行一开关+文字标签。

### UX-SET-12（中）插件列表/ Hero 多个手写小控件低于 44
- 位置：`plugins/plugins_list.dart:1171`（包裹内载入钮 34×28）；`plugins/plugins_hero.dart:66-133`（声道 chip 约 24 高）、约 299-341（A/B 钮 26×22、复原钮 32）；`plugins/plugins_list.dart:24-115`（筛选药丸约 28 高）。
- 现象：均未走 `AuraTouchTarget` 抬升；A/B 对比是高频操作却最小。
- 影响：Android 点按失败率高，A/B 切换易点到相邻槽。
- 建议：统一包命中扩张到 44（视觉尺寸可不变）。

### UX-SET-13（中）扫描目录行打开/移除图标钮 28 且相邻，移除无确认/无撤销
- 位置：`plugins/plugin_scan_dirs_section.dart`（约 330-390）。
- 现象：文件夹钮与垃圾桶钮同为 28、间距小；移除立即生效，无确认、无撤销 toast。
- 影响：误触删掉自定义扫描目录，下次扫描插件「消失」难排查。
- 建议：命中抬到 44、两钮拉开；移除给撤销入口。

### UX-SET-14（中）复选框标签文字不可点（深度扫描/全选/目录勾选）
- 位置：`plugins/plugins_page.dart:221-235`（深度扫描）；`plugins/plugin_scan_dirs_section.dart` 全选行与目录行。
- 现象：Checkbox shrinkWrap 后命中约 30，旁边标签是纯 Text，点文字无反应——与系统习惯（整行可点）相反。
- 影响：用户点文字以为没生效，反复点。
- 建议：整行 InkWell 切换勾选。

### UX-SET-15（中）插件搜索框高 38、清除图标 16 无命中扩张
- 位置：`plugins/plugins_page.dart:341` 及清除钮（约 350-367）。
- 现象：搜索框低于 44，清除 × 仅 16px 无 padding/semantics。
- 影响：触屏难点中清除，易误触键盘区。
- 建议：框高 44、清除钮命中 44 并加 semantics 标签。

### UX-SET-16（低）错误条/通知关闭钮过小
- 位置：`settings/panels/sections.dart`（约 1010，图标 14）；`settings/panels/hardware_drivers.dart`（约 619-628）；`plugins/plugins_page.dart` 通知关闭钮 24×24。
- 现象：关闭命中远低于 44。
- 影响：想关错误条点不中，反复误触条身。
- 建议：命中扩张到 44。

## 三、符号图标与状态区分

### UX-SET-17（中）APO 三态仅靠勾的亮暗+粗细区分，无图例/tooltip/semantics
- 位置：`settings/panels/sections.dart:1189-1311`（空/亮勾排队/暗勾已附加/亮叉）。
- 现象：四种状态靠同一勾形的明暗与文字粗细区分，色弱/强光下难辨；无图例、无 semantics，读屏完全无信息。
- 影响：用户分不清「已排队」与「已生效」，重启后音效没来也不知为何。
- 建议：加形状或文字徽标区分（如「排队中」小字），并补 semantics。

### UX-SET-18（中）help/shield 仅 Tooltip 图标（14-15px），触屏不可发现
- 位置：`settings/panels/sections.dart`（约 766-778、1078-1086）。
- 现象：关键说明（APO 原理/权限）只挂在悬停 Tooltip 上，图标本身不可点；触屏无悬停，长按才出且无任何暗示。
- 影响：Android 用户永远看不到这些说明。
- 建议：改点按弹出说明（复用 InfoBadge 的点按行为）。

### UX-SET-19（低）状态色硬编码不随主题
- 位置：`settings/panels/sections.dart` 心跳徽标 `Colors.green/orange`；`plugins/plugins_list.dart` 格式徽章/活跃-旁路色（`0xFF0072FF`、`0xFF67C23A`、`0xFFE6A23C`）。
- 现象：浅色主题下对比度未经校准，活跃绿/旁路橙与主题 warning/success 不一致。
- 影响：浅色模式下状态字可能看不清；同义颜色多套。
- 建议：收敛到 palette 语义色。

### UX-SET-20（低）槽位 tab 窄宽时只剩圈号，状态信息全丢
- 位置：`plugins/plugins_slots.dart:63-110`（compact 形态 <150dp）。
- 现象：窄宽下插件名、旁路/生效文字、状态点全部隐藏，只剩序号圈。
- 影响：320dp 级设备/分屏时看不出哪个槽在工作、哪个被旁路。
- 建议：至少保留状态点与旁路斜杠标记。

### UX-SET-21（低）主题卡/模式磁贴选中态仅边框+颜色
- 位置：`settings/panels/vb_theme.dart:558-615`（主题卡）；`settings/settings_audio_tab.dart:696-743`（Android 模式磁贴）。
- 现象：选中无勾选图标、无 semantics；磁贴禁用仅降透明度，点按无反应且磁贴上不说明不可用原因，副标题 2 行省略后更看不懂。
- 影响：色弱用户难辨选中；点禁用磁贴以为 App 卡死。
- 建议：选中加勾标；禁用磁贴点按弹一句原因（如「此模式需要 Root」）。

## 四、缩放与滚动控制

### UX-SET-22（中）三处内嵌定高列表与整页滚动嵌套，触屏易被吞
- 位置：`settings/panels/sections.dart:1148`（APO 端点限高 164）；`plugins/plugin_scan_dirs_section.dart:196`（限高 220）；`plugins/plugins_list.dart:262`（插件列表限高 460）。
- 现象：列表近乎满宽，手指落在列表上滑动只滚内层，整页不动；APO 列表 164 高只露约 5 行，端点多时反复内滚。滚轮陷阱（ScrollTrap）只解决鼠标，触摸拖拽仍被内层捕获。
- 影响：Android 上想滑到页面下方常被列表「黏住」，以为页面到底了。
- 建议：窄屏下列表改为随页展开（不设限高）或加明显滚动条/渐隐提示可内滚。

### UX-SET-23（中）设置无搜索、长音频页无定位锚点
- 位置：`settings_page.dart`（168 行，分类栏+整页滚动）；`settings/settings_audio_tab.dart`（1203 行单页）。
- 现象：音频页含模式/声道/设备/APO/驱动等大量卡片，只能逐屏滑找；切分类后滚动位置不保留（分类为本地状态、列表重建）。
- 影响：找「声道数」要滑很久；切走再回来从头滑。
- 建议：分类内加锚点跳转或设置搜索；保留各分类滚动位置。

### UX-SET-24（低）分类药丸横向滚动无渐隐/指示
- 位置：`plugins/plugins_page.dart` 筛选药丸行（`_FilterPills` 横滚）。
- 现象：窄屏下 LV2/AU 药丸被截在屏外，无边缘渐隐或箭头暗示可横滑；AU/LV2「即将推出」说明仅 Tooltip，触屏点不动也看不到原因（IgnorePointer+灰显）。
- 影响：用户不知道还有更多格式筛选，也不知道灰药丸为何点不动。
- 建议：加边缘渐隐；灰药丸点按弹一句说明。

## 五、窄屏适配与内容溢出

### UX-SET-25（高）插件 Hero 操作行 360dp 下溢出风险
- 位置：`plugins/plugins_hero.dart:505-688`（trailing：打开界面+路由下拉 108+旁路 chip+卸载）。
- 现象：compact 时 trailing 虽换行到标题下，但单行总宽（打开界面约 110 + VB 路由下拉 108 + 旁路约 80 + 卸载约 90 + 间距）超过 360dp 卡片内宽（约 296），Row 无 Wrap/Flexible。
- 影响：VB 路由场景窄屏直接黄黑溢出条/截断卸载钮。
- 建议：trailing 改 Wrap，或窄屏隐藏路由下拉文字只留图标。

### UX-SET-26（中）多处单行多控件窄屏/大字号溢出
- 位置：`settings/panels/vb_theme.dart:237-318`（`_VbProtectRow` 标签+徽标+预算胶囊+开关单 Row 无 Expanded）；`plugins/plugins_hero.dart:930-982`（插入阶段标签+下拉+Spacer+A/B 条）、约 735-820（APO 编辑三动作行）；`settings/settings_system_tab.dart:36-45、89-126` 及 appearance/test/audio 多处「标签+开关」Row 无 Expanded。
- 现象：360dp 或文字缩放 1.3-2.0 时标签与控件互挤，轻则省略重则溢出。
- 影响：大字号用户（无障碍刚需）界面破版。
- 建议：标签 Expanded+省略、控件组 Wrap，或 compact 时改上下布局。

### UX-SET-27（中）设备行固定标签宽挤压下拉，设备名严重省略
- 位置：`settings/panels/hardware_io_input.dart:116-226`、`hardware_io_output.dart`、`hardware_io_asio.dart` 同型行（104dp 标签+下拉+带文字刷新 chip）；`vb_theme.dart` `_InfoRow` 标签固定 104（驱动紧凑 76）。
- 现象：360dp 下下拉只剩约 150dp，设备名（常带厂商+型号）截到无法分辨；无 compact 适配。文字缩放 2.0 时固定宽标签自身换行撑高、值区更窄。
- 影响：多声卡用户选设备靠猜。
- 建议：compact 时标签移到下拉上方、刷新 chip 只留图标。

### UX-SET-28（中）Hero 延迟盒+logo 挤压插件名/路径
- 位置：`plugins/plugins_hero.dart:822-925`。
- 现象：窄屏下固定宽延迟盒与 logo 占位后，名称/路径可用宽很小，长名省略到只剩几个字。
- 影响：确认当前槽挂的是哪个插件要靠猜。
- 建议：compact 时延迟盒移到第二行。

## 六、Android 触摸与返回键

### UX-SET-29（中）设置分类/插件搜索无返回键处理
- 位置：分区内无 `PopScope`（grep 核实）；`settings_page.dart` 分类为本地状态非路由。
- 现象：在设置「关于/测试」分类或插件页已输入搜索词时按返回键，直接退出页面（或 App），而不是先回音频分类/清空搜索。
- 影响：与 Android 用户肌肉记忆相悖，易误退丢上下文。
- 建议：非首分类/搜索非空时拦截返回先回退一层。

### UX-SET-30（中）Shizuku/Root 会话勾选行过矮且只显包名
- 位置：`settings/settings_audio_tab.dart:834-868、908-935`（Checkbox compact+行纵 padding 2，行高约 36）。
- 现象：行高低于 44；列表只显包名（如 `com.example.player`）无应用名/图标；选中态仅边框+颜色。
- 影响：用户认不出哪个包是自己的播放器，易勾错会话。
- 建议：行高抬到 44，显示应用名+图标（包名作副行）。

### UX-SET-31（低）全分区无长按菜单
- 位置：插件列表行、扫描目录行、路径文本均无 `onLongPress`。
- 现象：复制路径、打开所在文件夹、查看详情等次级操作无入口，只能靠小图标钮。
- 影响：排查问题时复制路径给支持者很困难。
- 建议：插件行/目录行长按出菜单（复制路径/打开文件夹）。

### UX-SET-32（低）独占说明框 barrierDismissible:false 但返回键可绕过
- 位置：`settings/settings_audio_tab.dart` Rootless 独占说明对话框。
- 现象：点框外不关（强制阅读意图），但 Android 返回键可直接 pop 按取消处理——意图与实现不一致。后果仅为取消开启，可接受。
- 影响：无实际危害；仅设计意图未贯彻。
- 建议：要么允许点外关闭，要么返回键也拦截并提示先读完。

## 覆盖文件清单

- `lib/features/settings_page.dart`（168 行）
- `lib/features/settings/settings_appearance_tab.dart`（100）
- `lib/features/settings/settings_system_tab.dart`（132）
- `lib/features/settings/settings_about_tab.dart`（294）
- `lib/features/settings/settings_test_tab.dart`（488）
- `lib/features/settings/settings_audio_tab.dart`（1203）
- `lib/features/settings/panels/sections.dart`（1311）
- `lib/features/settings/panels/vb_theme.dart`（615）
- `lib/features/settings/panels/hardware_io_input.dart`（356）
- `lib/features/settings/panels/hardware_io_output.dart`（523）
- `lib/features/settings/panels/hardware_io_asio.dart`（277）
- `lib/features/settings/panels/hardware_drivers.dart`（978）
- `lib/features/plugins_page.dart`（583）
- `lib/features/plugins/plugins_slots.dart`（279）
- `lib/features/plugins/plugin_scan_dirs_section.dart`（394）
- `lib/features/plugins/plugins_hero.dart`（1022）
- `lib/features/plugins/plugins_list.dart`（1258）
- `lib/features/plugins/plugins_trace.dart`（17）
- 旁证：`lib/l10n/app_zh.arb`（抽查键）、`lib/core/ui_helpers.dart`、`lib/ui/chrome.dart`、`lib/ui/wheel_scroll.dart`（共享控件基线）
