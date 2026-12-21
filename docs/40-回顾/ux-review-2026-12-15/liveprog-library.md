# 交互设计审查 — 脚本编辑与资源库与通用控件分区

- 仓库 HEAD `3b279331`，只读审查，未改代码。触控口径以仓内 `AuraTouchTargets.min=44`（行内）/`iconButton=48`（孤立图标）为准。
- 汇总：**共 44 条（高 6 / 中 28 / 低 10）**。

## 1. 显示文字内容

- **UX-LIB-01 高** `liveprog/console/liveprog_console_panel.dart`（页面未传 MC 标志）：控制台恒读立体声 `lpStatus/lpError`，多声道目标编译失败时控制台不显示 MC 错误、可能显示立体声旧状态。影响：用户以为编译成功。修法：按当前目标传状态/错误进控制台。
- **UX-LIB-02 中** `console/liveprog_console_panel.dart:156-184`：`> Output cleared.`、`> Compiling script...`、`> [ERROR] Exit code:`、`> [OK] Script compiled successfully...`、`Sliders bound:` 全硬编码英文，中文界面里整段英文。修法：走 l10n（arb 已有 lpCompilingScript/lpCompileSuccess 可复用）。
- **UX-LIB-03 中** `ui/widgets.dart:386-390,471,796,807`：`DSP FAULT/BYPASS/ACTIVE/STANDBY`、`PDC`、`↻ 测定中`、`零算法延迟（直通 / 实时）` 硬编码未走 l10n，英/日界面显示中文或生造缩写。修法：入 arb 三语。
- **UX-LIB-04 中** `ui/resource_library_shell.dart:64,194`：分组名 `Common` 硬编码英文直接显示；保存名默认/hint 硬编码 `my-script`。修法：分组名走 l10n（如「根目录」），默认名本地化或留空用 hint。
- **UX-LIB-05 中** arb `lpBtnUnapplied`=「未应用」作按钮文案（状态词当动作，点了其实是应用）、`lpBlockedByLint`=「先修复…再应用」实际拦截的是编译。影响：用户分不清当前状态与点击后果。修法：按钮改动作词「应用」+状态徽标分离；拦截文案改「再编译」。
- **UX-LIB-06 低** arb `lpSave`=「保存到库」被当成功 toast 用（另存为也用它），读起来像按钮不是结果；`lpExpandEditor`=「展开」与全屏编辑语义混。修法：加「已保存」类结果文案；展开改「全屏编辑」。
- **UX-LIB-07 中** `ui/resource_library_shell.dart:522` 搜索框：只匹配条目 name，不匹配副标题/分组/路径；无清除按钮。影响：按来源或目录名搜不到，长词要逐字删。修法：匹配范围扩到副标题与分组；加清除叉。
- **UX-LIB-08 中** `ui/resource_library_shell.dart:208` `_reload` 异常被 swallow 后无任何错误提示，列表静默为空或停留在旧数据。影响：用户以为资源丢了。修法：失败显示错误行+重试。
- **UX-LIB-09 中** `ui/resource_library_shell.dart` 条目行：副标题只有来源（内置/用户），无修改日期/大小；名称省略号截断后触屏无 tooltip 看全名与路径。修法：副标题补日期或大小；长按/点按详情看全路径。
- **UX-LIB-10 中** `liveprog/equalizer_apo_dialog.dart`：输入框预填示例配置，用户可能误把示例当自己的预设填入编辑器；无清空按钮；解析错误只显示第一条且单行截断、不可点定位。修法：示例改 hint 或加「示例」标识+清空钮；错误行可点跳行、可展开看全部。
- **UX-LIB-11 低** `liveprog/eel_manual_panel.dart:192,391`：语言二分 isZh，日语界面手册摘要/分类回落英文。修法：至少分类名入 arb，或明示英文手册。
- **UX-LIB-12 低** arb `lpMcApoUnsupported` 含「脚本代码不入 APO 参数块」内部术语；滑块页签中文「参数/输入/输出」与英文全称信息量不对等。修法：文案改平实说法。

## 2. 控件尺寸

- **UX-LIB-13 高** `ui/resource_library_shell.dart`：关闭叉 IconButton padding 0+空 constraints ≈16dp；目录行「移除/打开目录」按钮约 26dp 且相邻，移除无确认。影响：触屏极易误触移除目录。修法：命中区抬到 44（视觉可小）；移除加确认或撤销。
- **UX-LIB-14 中** `ui/resource_library_shell.dart`：条目行高约 34dp、分组头约 25dp、目录行约 34dp，均低于 44。修法：触屏下行高抬升（已有 touchTargetAtLeast 可用）。
- **UX-LIB-15 中** `liveprog/toolbar/liveprog_ide_toolbar.dart` compact 图标按钮约 40dp；`liveprog/find_replace_bar.dart` 按钮明示 28×30、关闭 40×30。修法：触屏密度下抬到 44。
- **UX-LIB-16 中** `console/liveprog_console_panel.dart`：清空/关闭为 13dp 图标空 constraints；issue 行可点高约 15dp。修法：命中区扩到 44/整行。
- **UX-LIB-17 中** `liveprog/sliders/liveprog_sliders_panel.dart`：重置/折叠图标按钮 14/16dp 空 constraints 且相邻，「全部复位」无确认；页签 pill 高约 22dp。影响：误触丢全部滑块值。修法：扩命中区并拉开间距；全部复位加确认/撤销。
- **UX-LIB-18 中** `ui/chrome.dart:1068` AuraSegmented dense 高 30 触屏不放大；`ui/widgets.dart` MasterStatusConsole 高 28 两半可点、AdvancedSection 折叠头高约 20、AuraChoiceChip 高约 23。修法：触屏统一抬升至 44。
- **UX-LIB-19 中** `liveprog/code_outline_panel.dart` 行高约 26；`liveprog/line_number_gutter.dart` 行号可点高=行高约 18.75dp；`liveprog_page.dart` 状态徽标可点高约 17、目标切换 pill 28、字号重置 chip 22。修法：整行/整块扩命中区。
- **UX-LIB-20 低** `liveprog/equalizer_apo_dialog.dart` 声道互换/极性反转勾选行高约 19dp、关闭叉 16dp。修法：同 UX-LIB-13。

## 3. 符号图标与语义

- **UX-LIB-21 中** `ui/chrome.dart:976,1068,1233` AuraSwitch/AuraSegmented/AuraChip 均 GestureDetector 无 Semantics，开关与选中态读屏不可见。修法：包 Semantics(button/toggled/selected)。
- **UX-LIB-22 中** `ui/widgets.dart` AdvancedSection 折叠头无 button 语义与展开态播报；`eel_manual_panel.dart` 分类滚动箭头 24×32 无 tooltip/semantics。修法：补语义与 tooltip。
- **UX-LIB-23 中** `toolbar/liveprog_ide_toolbar.dart`：禁用态应用/编译按钮用 IgnorePointer+Opacity，禁用原因只在 Tooltip 里，触屏长按也难发现；移动端 bottom sheet 菜单无 checked 勾选态（桌面菜单有），且 `_showActionMenu` 的 title 参数未用、无标题头。修法：禁用时点按给原因提示；移动菜单补勾选态与标题。
- **UX-LIB-24 中** `ui/chrome.dart:1516` AuraDropdown 的 value 不在 items 时静默回落显示首项，显示值与真实值不符。修法：显示占位「请选择」或真实值文本，不冒充首项。
- **UX-LIB-25 低** 资源库 locked 图标（内置）与条目可选中并存、语义不清；滑块声道码 FL/FR 等无全称 tooltip；工具栏 checked 用勾选与空白方框混排。修法：统一图标语义并补 tooltip。

## 4. 缩放与滚动控制

- **UX-LIB-26 高** `liveprog_page.dart` 编辑器：无捏合缩放、无缩放按钮，仅桌面 Ctrl+滚轮改字号，且字号不持久化。影响：Android 上代码字号完全调不了（重置 chip 也只有 22dp）。修法：加 A-/A+ 按钮或捏合手势，字号落盘。
- **UX-LIB-27 中** `liveprog_page.dart` `_gotoLine` 与 `find_replace_bar.dart` 跳匹配只设选区+聚焦、不滚动编辑器，目标行在屏外时看不到跳转结果（大纲/控制台/状态徽标跳转同病）。修法：跳转后 ensureVisible/滚动到目标行。
- **UX-LIB-28 中** `line_number_gutter.dart` 在行号栏拖动不能滚动编辑器（只有 tap 跳行）；`code_outline_panel.dart` slider 正则只认 slider1–8，引擎支持 64 个，slider9+ 不进大纲。修法：gutter 转发拖动滚动；大纲识别 slider1–64（或注明上限）。
- **UX-LIB-29 中** `ui/resource_library_shell.dart` 条目/目录长列表无 Scrollbar，分组不可折叠，长库只能盲滚。修法：加滚动条与分组折叠。
- **UX-LIB-30 中** `sliders/liveprog_sliders_panel.dart` 页签用 FittedBox scaleDown，窄屏+大字体时等比缩小文字与触控区；滑块无数值输入/双击复位，宽范围无 divisions 时触屏精调困难。修法：页签改横滚；滑块补点按输入数值。
- **UX-LIB-31 低** `liveprog_page.dart` 全屏编辑器无行号、无缩放，`Ln/Col` 硬编码英文，与内嵌编辑器共用同一 FocusNode 有抢焦点风险。修法：全屏补行号/字号，文案走 l10n，独立 FocusNode。

## 5. 窄屏适配与内容溢出

- **UX-LIB-32 高** `liveprog/new_script_wizard_dialog.dart:71-80`：对话框宽 `(w-64).clamp(320,800)` 且左栏固定 280dp，360dp 宽下内容区被撑爆、右侧代码预览被挤到近乎为零。修法：窄屏改上下布局（列表在上、预览在下），去掉 320 下限，改用 aura_dialog 约束。
- **UX-LIB-33 高** `new_script_wizard_dialog.dart:72` 与 `equalizer_apo_dialog.dart:179-182`：高 `(h-120).clamp(360,520)`，横屏矮高（约 360）时对话框本身溢出屏幕；APO 状态行靠横向滚动藏「声道互换/极性反转」开关，无滚动暗示。修法：高度下限随屏高收缩；开关行改 Wrap 两行。
- **UX-LIB-34 中** `ui/resource_library_shell.dart` 底栏 Row（保存 chip+导入目录 min110+Spacer+关闭 84）无 Wrap，360dp 宽（内容约 304）可能溢出；横屏矮高+键盘弹出时固定子件（目录盒 max124+搜索+保存框+底栏）挤压列表区。修法：底栏窄屏改两行/Wrap；键盘时折叠目录盒。
- **UX-LIB-35 中** `liveprog_page.dart` 大纲固定 200dp+行号栏，360dp 宽下编辑区仅约 110dp；编辑器高固定 420（展开 620），横屏靠整页滚动找光标。修法：窄屏大纲改覆盖式抽屉；编辑器高按屏高比例。
- **UX-LIB-36 中** `eel_manual_panel.dart` 条目头 name+分类 chip 的 Row 无 Flexible，长函数名窄屏溢出；`sliders` 枚举行固定 150 标签+50 序号，窄屏下拉仅约 80dp 且无 compact 布局（数值行有）。修法：名称 Flexible 省略；枚举行补窄屏布局。
- **UX-LIB-37 中** `ui/chrome.dart` PageHeader bare 模式（默认六页）直接丢弃 trailing 不渲染，调用方传的操作按钮静默消失。修法：bare 模式也渲染 trailing 或在 API 上禁止传入。
- **UX-LIB-38 中** `liveprog/eel_editor_support.dart:116-138` 语法高亮为固定深色配色（浅蓝字符串/灰注释等），不随主题切换；应用有浅色主题（`core/theme.dart:108`），浅色下注释/字符串对比度不足。修法：按 palette.isDark 选两套配色。

## 6. Android 触摸与返回键

- **UX-LIB-39 高** 全分区 TextField（`liveprog_page.dart:908,1535` 编辑器、`find_replace_bar.dart:301,408`、`equalizer_apo_dialog.dart:341`、`ui/path_picker_dialog.dart:246`、资源库搜索/保存框）均未关 autocorrect/enableSuggestions（全分区 grep 零命中）。影响：Android 输入法自动纠正/首字母大写会改写 EEL 代码与路径，编译报错还难定位。修法：代码/路径类输入统一关 autocorrect 与 suggestions。
- **UX-LIB-40 中** `liveprog_page.dart:163` 丢弃确认以 isCodeDirty（与已编译代码比对）为口径：已编译但未保存到库的修改，从脚本库选另一脚本/新建时无确认即被覆盖（草稿同步被覆盖）；反之未改动的已加载脚本反而弹「放弃未保存修改」。修法：以「与库中/文件内容是否一致」判脏。
- **UX-LIB-41 中** `find_replace_bar.dart` 全部替换无确认、无撤销提示且选区跳回开头；`eel_manual_panel.dart:612-633` 插入片段直接替换当前选区、无确认并关闭对话框。影响：误触丢代码且不知可撤销。修法：替换/插入后给撤销入口（SnackBar）或确认。
- **UX-LIB-42 中** `ui/path_picker_dialog.dart:246` 路径输入无 keyboardType/textInputAction、无 autofocus；浏览失败一律报「文件不存在」，权限/格式问题被误导。修法：设路径友好键盘与完成键；错误按因分类文案。
- **UX-LIB-43 低** `ui/aura_choice_dialog.dart` 长 label 多按钮在窄屏 actions 区有溢出风险；blocking 时返回键被拦但无任何提示。修法：actions 窄屏改竖排；拦截时给轻提示。
- **UX-LIB-44 低** `liveprog_page.dart` 编译胶囊含 `Ctrl+Enter` 提示，Android 无物理键盘时无意义；空文本点编译静默无反馈。修法：触屏隐藏快捷键提示；空脚本给提示文案。

已核无发现项：编辑态草稿自动保存，返回键离开不丢内容；资源库选脚本在 isCodeDirty 时有丢弃确认（口径问题见 UX-LIB-40）；`aura_dialog.dart` 约束设计（窄屏 inset 12、键盘 viewInsets 计入）无问题；`wheel_scroll.dart` 滚轮转发无发现。

## 覆盖文件清单

- `lib/features/liveprog_page.dart`（全文）
- `lib/features/liveprog/`：code_outline_panel、console/liveprog_console_panel、eel_editor_support、eel_manual_panel（尾部约 700–794 行结构核对）、equalizer_apo_dialog、find_replace_bar、library/liveprog_library_dialog、line_number_gutter、liveprog_library、new_script_wizard_dialog、sliders/liveprog_sliders_panel、toolbar/liveprog_ide_toolbar
- `lib/features/eel_editor_support.dart`（6 行 re-export）
- `lib/ui/`：widgets、chrome（331–959 氛围层仅结构核对，无交互控件）、wheel_scroll、resource_library_shell、resource_library_dialog、aura_dialog、aura_choice_dialog、path_picker_dialog
- 旁证：`lib/l10n/app_zh/en/ja.arb` 相关键、`lib/core/ui_helpers.dart` 触控口径、`lib/core/theme.dart` 浅色主题存在性
