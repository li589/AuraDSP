# AuraDSP 交互设计审查 — 可视化与歌词分区

- 仓库 HEAD：`3b279331`；范围：`lib/features/visualizer_page.dart` + `lib/features/visualizer/` 全部。
- 方法：逐文件通读 UI 相关源码（舞台/HUD/抽屉/歌词/电平/视口），非 UI 文件（controllers/styles/shaders/services/parsers）扫显示字符串与手势面；三语 arb 对照。只报有源码证据者。
- 计数：高 3 / 中 13 / 低 7，共 23 条。

## 发现

### UX-VIZ-01抽屉/菜单/沉浸档均无 PopScope，返回键不逐级回退
- 位置：`visualizer_page.dart:560-582`（build 无 PopScope）、`visualizer_page.dart:543-558`（仅键盘 Esc/F11）；全分区 grep `PopScope` 零命中。
- 现象：Android 系统返回键/侧滑返回不会关参数抽屉、不会关底栏菜单、不会退出沉浸/软件全屏，而是直接交给外层路由（退页或退应用）。Esc 逐级回退只有桌面键盘能触发。
- 影响：沉浸全屏下按返回直接掉出页面/应用，是最典型的 Android 层级误操作；抽屉打开时返回同样跳过抽屉。
- 建议：页面级 PopScope 按优先级拦截：抽屉开→关抽屉；菜单开→关菜单；immersive→stage；stage→restore；都无才放行。

### UX-VIZ-02模式菜单打开后 3 秒无指针活动即随底栏一起消失
- 位置：`visualizer_stage.dart:318-327`（3s 自动隐退计时无条件武装）、`visualizer_hud.dart:64-67`（底栏隐退时菜单同步收起）；菜单打开动作不暂停计时（`visualizer_hud.dart:80-88`）。
- 现象：点开预设菜单后只要不滚动/不移动指针（触屏用户读列表正是如此），3 秒后菜单连同底栏一起隐退；长预设名还没读完菜单就没了。桌面靠 hover 续命，触屏无 hover。
- 影响：Android 上浏览 MilkDrop 分类/预设基本被迫不停滑动续命，属阻断级别扭。
- 建议：菜单打开期间暂停自动隐退（或延长到如 10s），关闭菜单后恢复 3s；抽屉打开同理已天然不受影响可作参照。

### UX-VIZ-03MilkDrop 一级分类「当前分类」高亮永远不亮
- 位置：`visualizer_hud.dart:145-158`。
- 现象：分类列表的 `isSelected: group.key == currentKey`，而 `currentKey = _milkdropGroupKey`；显示一级列表的前提正是 `_milkdropGroupKey == null`（或已失效），故恒为 false。注释宣称的「当前预设所属分类加底色」实际从未生效。
- 影响：用户在一级列表看不出当前预设在哪个分类，与二级列表的勾选高亮口径不一致。
- 建议：按 `config.milkdropPresetPath` 反查所属 group 再比对，而不是用导航状态键。

### UX-VIZ-04底栏与菜单触摸目标全面小于 44dp
- 位置：`visualizer_hud_buttons.dart:347-390`（动作按钮 18 图标+7 padding=32dp）、`:463-497`（步进按钮 30×30）、`:84-88`（原生菜单项高 34）、`:268-272`（预设项高 38）、`:195-199`（分类项高 40）、`:140-145`（分类 tab 约 28 高）、`:31-38`（下拉触发约 30 高）；`visualizer_stage.dart:782-800`（歌词头按钮 32）；`lyric_view.dart:487-491`（校准按钮 28）。
- 现象：整条底栏与菜单按桌面密度设计，Android 上相邻按钮间距仅 4–6dp（`visualizer_hud.dart:560,574`），误触相邻功能（歌词/设置/全屏）概率高。
- 建议：触摸输入模式（已有 AuraInputMode 判定）下把命中区扩到 ≥44dp（可只扩命中不扩视觉），菜单项高提到 44–48。

### UX-VIZ-05歌词「校准到这一行」仅 hover 出现，触屏不可达；点歌词行无动作却有水波纹
- 位置：`lyric_view.dart:439-500`（校准图标 opacity 由 `_hovered` 控制、IgnorePointer 同步）、`visualizer_stage.dart:496-501`（只传 onLineCalibrate，未传 onLineTap）、`lyric_view.dart:448-451`（整行 InkWell onTap 调空回调）。
- 现象：Android 上校准入口永远不可见不可点；点任意歌词行有涟漪反馈但什么都不发生，用户会以为点中了没生效。
- 建议：触屏改为长按行或点行即校准（并给提示），无动作时去掉 InkWell 水波纹。

### UX-VIZ-06舞台双击切全屏与底栏按钮、歌词行双击互相串扰
- 位置：`visualizer_stage.dart:631-633`（整舞台 GestureDetector onTap+onDoubleTap，HUD 与歌词层都在其子树内）。
- 现象：快速连点底栏按钮（如连切歌词开关、连点步进）或双击歌词行时，父级双击同时触发舞台档位切换；单击唤回底栏也要等双击判定窗，体感迟滞。
- 建议：双击只挂在空白视口层，HUD/歌词层用 HitTestBehavior 隔离；或双击改三击/长按。

### UX-VIZ-07底栏无 SafeArea，沉浸档可能压到 Android 手势条
- 位置：`visualizer_stage.dart:606-610`（bottom padding 固定 16/20）、`visualizer_page.dart:524-533`（沉浸档 edgeToEdge/immersiveSticky）。
- 现象：手势导航机型上底栏贴近屏幕底边，与系统手势条重叠区相邻，向上滑唤回/点底栏易误触发回桌面手势。
- 建议：底栏 padding 叠加 `MediaQuery.paddingOf(context).bottom`。

### UX-VIZ-08模式菜单点外部不关闭
- 位置：`visualizer_hud.dart:80-92`（只有触发按钮 toggle、选中、底栏其他按钮、自动隐退能关）；舞台点击只唤回底栏（`visualizer_stage.dart:632`）。
- 现象：菜单打开后点舞台空白处菜单不收，与所有平台下拉菜单的肌肉记忆相悖；加上 UX-VIZ-02，用户只能等它自己消失或再点触发钮。
- 建议：菜单打开时舞台空白点击先关菜单。

### UX-VIZ-09固定高度行在大字体缩放下裁字
- 位置：菜单项高 34/38/40（`visualizer_hud_buttons.dart:87,199,271`）、歌词来源下拉高 38（`visualizer_drawer_widgets.dart:161-167`）、抽屉分段按钮 compact+shrinkWrap（`visualizer_drawer.dart:104-107,285-288`）、开关 scale 0.86+shrinkWrap（`visualizer_drawer_widgets.dart:121-130`）。
- 现象：系统字体放大到 1.3–2.0 时行高不随字高增长，预设名/作者双行（12+10）在 38 高内被裁；分段标签省略号化。
- 建议：行高改 minHeight 约束允许撑高；触摸模式下 segmented/chip/switch 恢复标准密度。

### UX-VIZ-10横屏下菜单与歌词可用区被固定比例挤压
- 位置：`visualizer_hud.dart:240-243`（菜单 maxHeight=屏高 44%）、`lyric_view.dart:288-289`（歌词上下 padding 35%+45%）。
- 现象：横屏高约 360dp 时菜单上限约 158dp，扣 tab 与底部操作栏后列表只剩约 1–2 行；歌词可视行数同样被 80% padding 吃掉，当前行居中但上下文几乎看不见。
- 建议：横屏/矮屏改比例：菜单上限提到 70% 或按可用高计算；歌词 padding 设上限 dp。

### UX-VIZ-11多处硬编码英文绕过 l10n，日文缺一键回退中文
- 位置：`milkdrop_roots.dart:49`（分类名 `Builtin`，arb 已有 `visualizerMilkdropPresetBuiltin`=内置精选却未用）、`milkdrop_preset.dart:31`（`Common`）、`:121,127,130,286`（`Unknown Preset`）、`lyric_view.dart:272`（`No lyrics loaded`）；`app_ja.arb` 缺 `visualizerPresetLoadFailed`，gen 回退中文原文（`app_localizations_ja.dart:2059`）。
- 现象：中文界面分类列表出现 Builtin/Common 英文；日文界面预设加载失败横幅显示中文。
- 建议：分类显示名走 l10n（内部键与显示名分离）；补 ja 键并重生成。

### UX-VIZ-12预设库为空时文案指错方向
- 位置：arb `visualizerMilkdropPresetEmpty`=「点击上方按钮导入…」，但打开/导入按钮在菜单底部操作栏（`visualizer_hud.dart:372-465`），在空态文案下方。
- 现象：用户按文案往上找按钮，实际在下面。
- 建议：文案改「点击下方按钮…」三语同步。

### UX-VIZ-13本地 LRC 读失败、导入目录 0 预设均静默无反馈
- 位置：`visualizer_page.dart:297-302`（read 失败或解析为空直接 return）、`:466`（presets 为空直接 return）。
- 现象：选了坏文件/空目录后界面毫无变化，用户无法区分「没点上」与「文件有问题」。
- 建议：走现有 notice/snackbar 给一句失败原因。

### UX-VIZ-14全屏档位按钮图标与 tooltip 表达当前态而非将要执行的动作
- 位置：`visualizer_hud.dart:592-619`、`core/visualizer_types.dart:225-237`（restore=close_fullscreen 图标等）。
- 现象：还原档显示「退出全屏」图标，点它却进入软件全屏；tooltip 说的是当前档位。单按钮三态循环本身已不可预期，图标语义再反着来更易误操作；Android 无 hover 看不到 tooltip，只能靠猜。
- 建议：图标/tooltip 改表下一档动作（如「进入软件全屏」），或加档位小字/圆点指示。

### UX-VIZ-15底栏与菜单缺 Semantics
- 位置：`visualizer_hud_buttons.dart:347-390`（动作按钮仅 Tooltip，无 Semantics label/button/selected）、菜单项 InkWell 无 selected 语义（`:84-124,268-318`）、下拉触发无 expanded 语义（`:31-78`）；全分区仅视口错误横幅一处 Semantics（`visualizer_viewport.dart:766`）。
- 现象：TalkBack 读屏下底栏按钮无名、选中态不可知、菜单展开态不可知。
- 建议：补 Semantics(button/label/selected/expanded)，tooltip 文案可直接复用。

### UX-VIZ-16上/下预设步进只在 MilkDrop tab 出现，原生风格无步进入口
- 位置：`visualizer_hud.dart:372-465`（步进按钮在 `if (_categoryTab == 1)` 的底部栏内）；原生 tab 只有列表（`:342-360`）。
- 现象：`_prevPreset/_nextPreset` 已实现原生循环，但 UI 上原生用户想连切风格必须每次重开菜单逐项点；且步进按钮藏在菜单里，关菜单后无法连切预设（MilkDrop 亦然）。
- 建议：步进按钮提到常驻底栏（◀ ▶ 夹下拉钮），菜单内可保留。

### UX-VIZ-17滚动歌词/抽屉列表会反复唤回底栏遮挡底部内容
- 位置：`visualizer_stage.dart:575-583`（任何 ScrollNotification 都唤回）、抽屉 ListView 在舞台子树外但通知仍冒泡到页面级监听（`visualizer_page.dart:572-578` 为另一监听）；歌词手动滚动后 900ms 自动归位（`lyric_view.dart:238-246`）。
- 现象：沉浸档读歌词时每次滑动底栏都弹出压住底部歌词行；想停在某段歌词细看，900ms 后被拉回当前行（当前行不可见时），无「暂停跟随」开关。
- 建议：歌词层滚动不唤回底栏（只唤回歌词头）；手动滚远后给「回到当前行」按钮代替自动拉回，或延长归位延迟。

### UX-VIZ-18长预设名只有省略号，无查看全名途径
- 位置：`visualizer_hud_buttons.dart:56-68`（下拉钮 maxWidth 180 省略）、`:290-315`（菜单项名/作者省略），均无 Tooltip/长按。
- 现象：MilkDrop 预设名普遍很长且同前缀多，截断后无法区分同名近似预设。
- 建议：长按/hover tooltip 显示全名+作者。

### UX-VIZ-19抽屉开关行标签不可点、复位无确认无撤销
- 位置：`visualizer_drawer_widgets.dart:101-133`（只有 Switch 本体可点）、`visualizer_drawer.dart:363-392`（恢复出厂/恢复跟随全局一键生效）。
- 现象：点标签文字无反应（与系统设置习惯相悖）；误触复位即丢全部调谐/当前风格覆盖，无确认无 undo。
- 建议：整行 InkWell 切换；复位加确认或 snackbar 撤销。

### UX-VIZ-20歌词来源选择器在歌词关闭时仍可用
- 位置：`visualizer_drawer.dart:330-352`（双语翻译已按 showLyrics 置灰，来源 picker 未置灰）。
- 现象：两个依赖歌词的控件一个置灰一个不置灰，用户困惑改来源为何没效果。
- 建议：同口径置灰或注明「开启歌词后生效」。

### UX-VIZ-21原生 tab 含「MilkDrop」风格与 MilkDrop 预设 tab 同名混淆
- 位置：arb `visualizerStyleMilkdrop`=MilkDrop（原生着色器风格，`visualizer_hud.dart:342-360` 列表内）vs `visualizerCategoryMilkdrop`=MilkDrop 预设。
- 现象：两个 tab 里都有 MilkDrop，用户分不清着色器模拟与 projectM 真预设的区别，选错后底栏标题也只显示预设名更难分辨。
- 建议：原生项改名如「MilkDrop（模拟）」或加副标题说明。

### UX-VIZ-22歌词滚动条仅 hover 右侧 14px 才出现，Android 无位置指示
- 位置：`lyric_view.dart:296-330`（thumb 透明、interactive 仅 hover）。
- 现象：触屏滚歌词时没有任何进度/位置反馈，长歌词不知道滚到哪；BouncingScrollPhysics 在 Android 上也是 iOS 手感。
- 建议：触摸模式滚动时短暂显示 thumb；physics 按平台选。

### UX-VIZ-23无音频占位只有一行状态文案，无下一步引导
- 位置：`visualizer_viewport.dart:825-844` + arb `noAudio`=「空闲 — 无音频流经引擎」。
- 现象：新用户看到空舞台不知道要先开引擎/播放音乐，也没有可点入口。
- 建议：占位加一句引导（或按钮跳主页开引擎）。

## 各维度小结

1. 显示文字：l10n 覆盖总体好（110 个相关键三语基本齐），问题集中在硬编码分类名、ja 缺键、空态文案指错方向与静默失败（UX-VIZ-11/12/13/21/23）。
2. 控件尺寸：桌面密度全面偏小，触摸目标无一达 44dp（UX-VIZ-04/09）。
3. 符号图标：图标本身语义清楚，但选中高亮有真 bug、全屏图标表当前态、Semantics 缺失（UX-VIZ-03/14/15）。
4. 缩放与滚动：无捏合缩放（视效本身不需要，可接受）；滚动唤回与菜单自动隐退、歌词归位互相打架（UX-VIZ-02/06/16/17/22）。
5. 窄屏与溢出：360dp 有 Wrap 折行与菜单宽度钳制、无硬溢出；问题在横屏比例与大字体裁字（UX-VIZ-07/09/10）。
6. Android 触摸与返回键：最弱一维——返回键不逐级回退、校准 hover-only、菜单 3s 消失（UX-VIZ-01/02/05）。

## 覆盖文件清单

UI 逐行通读：
- lib/features/visualizer_page.dart
- lib/features/visualizer/views/visualizer_stage.dart
- lib/features/visualizer/views/visualizer_hud.dart
- lib/features/visualizer/views/visualizer_hud_buttons.dart
- lib/features/visualizer/views/visualizer_drawer.dart
- lib/features/visualizer/views/visualizer_drawer_widgets.dart
- lib/features/visualizer/views/visualizer_meters.dart
- lib/features/visualizer/views/visualizer_viewport.dart（显示/错误横幅/空占位段）
- lib/features/visualizer/views/visualizer_db_scale.dart（扫读）
- lib/features/visualizer/lyrics/views/lyric_view.dart
- lib/l10n/app_zh.arb / app_en.arb / app_ja.arb（visualizer/lyrics 相关 110 键）

扫读（显示字符串/手势面）：
- lib/features/visualizer/controllers/cava_feature_engine.dart
- lib/features/visualizer/controllers/peak_physics_engine.dart
- lib/features/visualizer/controllers/waveform_synthesizer.dart
- lib/features/visualizer/lyrics/models/lyric_models.dart
- lib/features/visualizer/lyrics/parsers/lrc_parser.dart
- lib/features/visualizer/lyrics/services/media_sync_service.dart
- lib/features/visualizer/lyrics/services/online_lyrics_service.dart
- lib/features/visualizer/models/visualizer_themes.dart
- lib/features/visualizer/models/visualizer_types.dart
- lib/features/visualizer/plugins/milkdrop_builtins.dart
- lib/features/visualizer/plugins/milkdrop_library.dart
- lib/features/visualizer/plugins/milkdrop_preset.dart
- lib/features/visualizer/plugins/milkdrop_roots.dart
- lib/features/visualizer/plugins/projectm_bridge_contract.dart
- lib/features/visualizer/plugins/projectm_native_bridge.dart
- lib/features/visualizer/shaders/gpu_shader_service.dart
- lib/features/visualizer/styles/ 全部 20 文件（style_*.dart、visualizer_painter_*.dart、visualizer_atlas_bake.dart、visualizer_sprite_atlas.dart、visualizer_static_grid.dart、visualizer_time_aware.dart）
