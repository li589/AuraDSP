# AuraDSP 交互设计审查 — 效果器分区

- 范围：`lib/features/effects_page.dart`、`lib/features/effects/` 全部 25 文件、`lib/features/interactive_eq.dart`（app 在 `app/auradsp_app`），共 27 文件约 12064 行，逐文件通读。
- 基线：HEAD `3b279331`，只读审查，未改代码。行号为文件内行号。
- 严重度：高 = 阻断/误操作/溢出破版；中 = 明显别扭；低 = 打磨。
- 防误报说明：分区外基础控件的触摸命中已抬高，不重复报——AuraSwitch 触屏命中高 44（视觉 38×22）、AuraChip 命中盒 44（视觉 chipH 30）、AuraDropdown `touchTargetAtLeast(height)` 使 height:30 在触屏变 44、InfoBadge 触屏命中 48。以下尺寸问题均为分区内自绘/手写控件，未享受上述抬高。

---

## 1. 显示文字内容

### UX-FX-01（中）硬编码英文未走 l10n，集中在 HUD 与折叠摘要
- 证据：`spatial_card.dart:250,262,469`（`VIRTUAL 5.0 SOUNDSTAGE` / `WIDTH …% · ROOM …%` / `EQUAL-LOUDNESS CALIBRATED`）；`tube_card.dart:216,292,408`（`TRANSFER: TRIODE/PENTODE/TAPE`、`HARMONIC SPECTRUM`）；`cards_common.dart:642,648`（IR 图 `Linear`/`Log dB` 切换）、`cards_common.dart:1394,1402,1460`（`ACOUSTIC CAVITY MODEL · ACTIVE SIMULATION/STANDBY`、`VOL ~…m³ · SPREAD …%`）；`gate_card.dart:43,59` 表头 `'GATE'`、`post_card.dart:56,72` `'LIMIT'`；多卡 AdvancedSection summary 硬编码 `AGC: ON/OFF`（`bass_card.dart:81`、`gate_card.dart:72`、`comp_card.dart:140`、`eq_card.dart:56-63` 含 `FIR · Makima/PCHIP`、`tube_card.dart:74` 含 `Mix/Comp`、`arbmag_card.dart:524`、`reverb_card.dart:212`）；`dyneq_card.dart:341,377` 标签 `'$bandLabel Attack/Release'` 英文后缀；`gain_reduction_meter.dart` HqOversampleBadge 文案 `'2x HQ Oversampling'`；`pair_route_selector.dart:206` Semantics label 含硬编码 `(Selected)`。
- 影响：ja/zh 界面下这些区域恒英文，且与周边已本地化文案并排，显得未完成；`EQUAL-LOUDNESS CALIBRATED`、`ACTIVE SIMULATION` 这类宣传式 HUD 与「文案平实」口径相悖，还可能让用户误以为是实测状态。
- 建议：HUD/摘要统一入 arb（zh/en/ja 三语）；纯装饰 HUD 若保留，至少本地化或删减宣传词。

### UX-FX-02（中）数值格式口径不一致
- 证据：dB 正号时有时无——输出增益门等手写 format 带 `+`（如 `eq_card.dart` 输出门、`arbmag_card.dart` outgain），ParamSlider 默认 format 1 位小数不带 `+`（`cards_common.dart:66`），同一界面正增益两种写法；频率口径多套——filter/EQ 浮标 <1000 整数 Hz、≥1000 一位 kHz，exciter 取频点恒 kHz 一位（500 Hz 显示 0.5 kHz）；`comp_card.dart:140` summary 的 ratio 只写数字无 `:1`；GR 表刻度画正数 0/6/12/24（`gain_reduction_meter.dart` painter），读数却写 `-x.x`，符号口径相反；dyneq 锚点标签 `L · 100Hz` 无空格、`H · 8.0k` 缺 Hz（`dyneq_card.dart` drawAnchor 调用处）；convolver 时长 ≥1s 两位小数 s、<1s 整数 ms，跨界跳变。
- 影响：扫读时要逐处重新解码单位/符号；GR 刻度正号易被读成正增益。
- 建议：抽统一 formatter（dB 带符号、频率 Hz/kHz 同一阈值、ratio 带 `:1`、GR 刻度带负号），各卡共用。

### UX-FX-03（中）小字号普遍，painter 文字不随系统文字缩放
- 证据：分区内 `size: 7–10` 出现约 42 处：电平表刻度/数值 7.5px、声道名 9px、EQ 轴标签 9px/浮标 10px、comp GR 刻度 7px、dyneq 锚点 7.5px、tube HUD 7px、spatial HUD 7.5–8px、flfrOnlyHint 10px（`bass_card.dart:63`、`haas_card.dart:67`、`spatial_card.dart:161`）、eqTapEditHint 10px（`interactive_eq.dart` compact 区）、`_StageBadge` 9.5px、声道 chip 名 10px。多为 CustomPainter 硬编码字号。
- 影响：360dp 手机上 7–8px 已接近不可读；系统文字缩放 1.3–2.0 时 painter 文字纹丝不动（无障碍设置对这些区域无效），而 Widget 文字放大后又与固定高容器挤压（见 UX-FX-31）。
- 建议：painter 字号乘 textScaler 并设下限（如 ≥9）；提示类文字（flfrOnlyHint 等）升到 caption 正常字号。

### UX-FX-04（中）ValueSlider 标签截断无补全、读数被缩小
- 证据：`effects_page.dart:442` 宽屏标签固定 140 宽、maxLines 1 ellipsis（`:339-344`），无 Tooltip 补全；读数区固定 60 宽 `FittedBox(scaleDown)`（`:445-453`）。
- 影响：长标签（ja 译文、大字号）被截且无从查看全称；大字号时读数不是换行而是被整体缩小，与标签字号脱节，越需要大字越看不清数值。
- 建议：标签截断时挂 Tooltip/长按全称；读数区改 minWidth + 允许撑宽，或 compact 阈值随 textScaler 提前触发两行布局。

### UX-FX-05（低）效果分类下拉固定宽 168
- 证据：`effects_page.dart:195` `SizedBox(width: 168)` + ellipsis。
- 影响：大字号/长译文下分类名截断，且与页面标题争宽。
- 建议：宽度随内容/字号自适应，窄屏时下移或缩为图标+短名。

### UX-FX-06（中）arbmag 三处反馈缺失
- 证据：曲线预览 painter 无任何轴标签（`arbmag_card.dart` `_ArbmagCurvePainter` 只画网格线）；预设下拉「自定义」项可选但 onChanged 为 no-op（`:225-228` default break）；粘贴时剪贴板为空直接 return 无提示（`:135`）。
- 影响：曲线只能看形状读不出频点/增益；点「自定义」毫无反应像坏了；点粘贴无反应不知是剪贴板空还是失败。
- 建议：预览补 100/1k/10k 与 ±10dB 标签；「自定义」禁用或点击时提示需在高级区编辑；空剪贴板 postNotice。

### UX-FX-07（中）「看起来可点/不可点」与实际相反
- 证据：`exciter_card.dart:44-48` 可点的 HqOversampleBadge 与纯文本 `'tanh'` 并排成「选项组」样式，tanh 不可点；HqOversampleBadge 本身是开关却做成徽标样式（`gain_reduction_meter.dart:507` 起），无选中勾/开关形态。
- 影响：用户会点 tanh 无反应、或不知道 2x HQ 是可切换开关。
- 建议：tanh 改为明确的只读标注（如「模式：tanh」）；HQ 徽标加开关语义视觉（勾选/底色差加大）。

### UX-FX-08（中）systemFx 置灰态无原因说明
- 证据：多卡开关在 systemFxBlocked 时 Opacity 0.35、显示为关、不可点（如 `dyneq_card.dart` trailing、`arbmag_card.dart` trailing、`cards_common.dart:113` ParamSwitch），卡内无文字说明为何不可用。
- 影响：用户看到自己开着的效果显示为关且点不动，易误以为设置丢失/预设被改。
- 建议：置灰卡内加一行原因提示（系统音效模式下不可用之类），或点按置灰开关时 postNotice 说明。

### UX-FX-09（低）comp 频带系数读数无单位无含义
- 证据：`comp_band_editor.dart` `_NodeReadout` 显示 `B1 · 95 Hz · -0.35`，纵轴标签 +1.2/0.0/-1.2 均无单位说明。
- 影响：系数不是 dB 也不是倍数，首次使用者无从理解拖动改变的是什么。
- 建议：读数/轴旁加「权重」字样或在 InfoBadge 中点明量纲。

### UX-FX-10（低）EQ 插值行置灰无原因
- 证据：`eq_card.dart` 插值行在非 FIR 时 Opacity 0.45 且禁用，无说明文字。
- 影响：用户不知为何选不了 Makima/PCHIP。
- 建议：置灰时附「仅 FIR 模式」小字，或并入 InfoBadge。

---

## 2. 控件尺寸

### UX-FX-11（高）ParamSlider 不用 ParamSpec.step，全部连续无吸附、读数精度造假
- 证据：`cards_common.dart:54-79` 构造 ValueSlider 时不传 divisions；全分区 grep `.step` 零消费，而 `lib/core/param_schema.dart:51` 明写 step「用于 Slider/微调」且各参数都声明了 step（如 0.1 dB、1 Hz）。分区内带 divisions 的滑杆仅 3 处手写：input 平衡 200、comp granularity 4、tfresolution 3。
- 影响：所有参数滑杆拖到任意精度（如阈值 -23.437 显示 -23.4），触摸几乎调不到整值/常用值，显示与实际值不一致，复现他人参数、双声道对齐都困难。
- 建议：ParamSlider 按 (max-min)/step 换算 divisions 传入（或在 onChanged 里吸附到 step），读数与实际值一致。

### UX-FX-12（高）频率/时间滑杆线性刻度，低端不可调
- 证据：ValueSlider 无对数映射（分区 grep logScale 仅 IR 图显示切换）；`dyneq_card.dart` 中频 200–8000 Hz、高频 2000–20000 Hz、attack 0.1–100 ms、release 10–1000 ms 全线性。
- 影响：中频滑杆前 10% 行程覆盖 200–980 Hz，常用低中频段挤在最左一小段，手指一动跳几百 Hz；attack 0.1–5 ms 区间只占约 5% 行程，基本调不准。
- 建议：频率/时间类参数加 log 映射（ValueSlider 增加 scale 选项），或至少 dyneq 四个滑杆改对数。

### UX-FX-13（高）重置按钮命中远低于 44dp 且紧贴读数
- 证据：`effects_page.dart:347-361` ValueSlider 重置 Icon 14 + padding 6 = 26dp；`input_card.dart:960` 平衡行重置 Icon 13 + padding 2 = 17dp。两者都紧贴读数右侧，无 Semantics label（仅 Tooltip，触屏长按才出）。
- 影响：Android 上极易误触——想看读数/拖滑杆末端却把参数重置，且无确认无撤销；17dp 目标本身也很难点中。
- 影响补充：重置是破坏性动作却给了全分区最小的命中区。
- 建议：命中区扩到 ≥44（视觉图标可不变，Padding/InkWell 扩热区），或改长按读数重置；补 Semantics label。

### UX-FX-14（中）声道 chip 群尺寸参差且普遍 <44、间距小易误触相邻
- 证据：`channel_routing_selector.dart:325` 声道 chip 纵 padding 5 + 11px 字 ≈ 23dp 高；`:174` preset chip 纵 padding 2 + 10px ≈ 16dp；shelf 声道 chip 固定高 24；pair chip 高 chipH=30；相邻间距 6。声道 chip 无 Semantics（pair chip 有，`:206` pair_route_selector）。
- 影响：8 声道一排时手指很容易点到相邻声道，改错路由而不自知；preset chip 16dp 在触屏上几乎点不准。
- 建议：触屏时 chip 命中高抬到 44（可借 AuraChip 的 touchTarget 机制），间距加大；声道 chip 补 Semantics（声道名+选中态）。

### UX-FX-15（中）多处手写小按钮 <44dp
- 证据：`arbmag_card.dart:561` 工具栏四按钮高 30 且 shrinkWrap；`comp_card.dart:92`「恢复默认频带」TextButton 高 24；`dyneq_card.dart:324-334` 独立时序展开行 padding 纵 4 + icon 16 ≈ 24dp；HqOversampleBadge 纵 padding 3 + 10px 字 ≈ 19dp；`cards_common.dart:642-650` IR `Linear/Log dB` chip 纵 padding 3 + 10px ≈ 20dp；`interactive_eq.dart:354` 起 `_PresetDropdown` 触发器纵 padding 4 + 11px 字 ≈ 24dp（菜单项本身正常）。
- 影响：这些都是 Android 上要实际点按的控件，24dp 上下很容易点空/点错，尤其展开行与预设下拉是高频入口。
- 建议：统一走 AuraChip/AuraDropdown 的触屏命中抬高，或手写处补 minHeight 44 热区。

### UX-FX-16（中）旋钮竖拖行程长、双击复位不可发现
- 证据：`interactive_eq.dart:499` 起 `_RotaryQKnob` 仅竖拖（dy/50 线性映射 Q 0.3–10，全程约 485px）+ 双击复位（`:528`）；`input_card.dart:109` 起输入增益旋钮同型（0.1 dB/px，已吸附 0.1，双击复位）。复位提示只在 Tooltip 里，触屏无 hover 不可达；caption 9px。
- 影响：手机上一次拖动行程不够要分多次抬手（每次抬手都可能跳变）；双击复位在触屏上无任何可见线索，等于不存在。
- 建议：旋钮支持滚轮/横拖微调、长按或旁置小重置键；拖动灵敏度按控件尺寸自适应或加速度曲线。

### UX-FX-17（低）类别型参数用滑杆选择
- 证据：`comp_card.dart:165,201` granularity/tfresolution 用 divisions 滑杆，拖动经过的中间档即时生效；当前档说明只在 Tooltip 里。
- 影响：从「低」拖到「高」会依次触发中间档（可能伴随重算/延迟变化），且各档含义触屏上看不到。
- 建议：改 chip 组或下拉；档位说明放 InfoBadge。

### UX-FX-18（中）读数不可点按输入数值
- 证据：ValueSlider 读数是纯 Text（`effects_page.dart:337-341`），全分区无数值输入入口。
- 影响：结合 UX-FX-11/12，精确设值（如阈值 -18.0、频点 250 Hz）在触屏上没有可靠路径，只能反复微拖。
- 建议：点读数弹出数值输入（带单位与范围校验），桌面端同时支持滚轮微调。

---

## 3. 符号图标

### UX-FX-19（高）开关无 Semantics、标签行不可点
- 证据：AuraSwitch 为 GestureDetector 实现、无 Semantics（分区外 `lib/ui/chrome.dart`，但分区内全部 ParamSwitch/卡片总开关受影响）；分区内多处开关行是「标签 + InfoBadge + Spacer + 开关」（gate Deesser、post 前瞻/联动、reverb LFE、bass_shaping 模块、spatial 三行 `spatial_card.dart:111-160`），点标签不切换。分区内 Semantics 仅 1 处（`pair_route_selector.dart:206`）。
- 影响：读屏用户无法识别开关名称与开/关状态，效果器页基本不可用；普通用户点标签（自然落点）无反应，要精确点 40 宽的开关本体。
- 建议：AuraSwitch 补 Semantics(toggled + label)；开关行整行可点切换（InfoBadge 除外）。

### UX-FX-20（中）纯图标按钮只有 Tooltip，触屏不可达
- 证据：重置（UX-FX-13）、comp 重置频点 IconButton（`comp_card.dart` compResetFrequenciesButton，有 tooltip）、旋钮双击复位等，说明全靠 Tooltip；Android 上长按才出且与拖动手势冲突。
- 影响：图标含义在触屏上不可发现，用户只能试错。
- 建议：关键图标按钮补 Semantics label + 首次/长按说明，或图标旁加小字标签。

### UX-FX-21（低）EQ 旁路用 eye/eye-off 图标
- 证据：`interactive_eq.dart:131-139,272-280` 旁路 chip 图标 visibility/visibility_off，虽有文字标签与旁路状态行（eqBypassOn）缓解。
- 影响：眼睛图标第一联想是「显示/隐藏曲线」，与「旁路对比听」语义错位。
- 建议：换 bypass 语义图标（如 swap/compare）或只保留文字。

### 无发现（维度 3 其余）
- 启用/旁路/选中区分：卡片 collapsed + 总开关、EQ 旁路有警告色状态行、chip 选中态、gate 状态灯有文字（OPEN/HOLD/CLOSED 本地化）+ 颜色双通道，未发现仅靠颜色区分状态的控件。图标风格整体统一（rounded 系）。

---

## 4. 缩放与滚动控制

### UX-FX-22（高）EQ/压缩频带画布 pan 吞掉页面纵向滚动
- 证据：`interactive_eq.dart:851` 起 `_EqCanvas` GestureDetector onPan 全画布（宽屏高 220、弹窗内 Expanded）；`comp_band_editor.dart` 编辑器高 240 同样全域 onPan。两者都嵌在页面纵向滚动列表中。
- 影响：手指从画布起手纵拖想滚页面时被 pan 吞掉，页面滚不动，还可能顺手改了节点增益；画布占屏比例大时「滚动死区」明显。
- 建议：pan 只在命中节点（或节点附近）时接管，空白处纵拖让给页面滚动；或拖动方向锁定（横/纵判定后才认领）。

### UX-FX-23（中）EQ 悬停节点后从空白处拖动也会改该节点
- 证据：`interactive_eq.dart:852` `final idx = _draggedIndex ?? _hoveredIndex;`——鼠标悬停某节点后，在画布空白处按下拖动，改的是悬停节点增益。
- 影响：桌面端想拖空白（或误以为能平移视图）却悄悄改了参数，无视觉提示正在改哪个节点。
- 建议：拖动只认按下时命中的节点；空白拖动不改参数。

### UX-FX-24（中）EQ 画布无缩放/平移/滚轮/键盘微调
- 证据：`interactive_eq.dart` 全文无 pinch、无滚轮调 Q/增益、无 Focus/键盘处理（分区 grep Focus/Shortcuts 零命中，Slider 本体键盘可达不在此列）；节点无 Semantics；选中后只有 Q 旋钮，增益无滑杆替代。
- 影响：31 段时节点密集（见 UX-FX-33），没有放大视图也没有键盘/滑杆微调，精确调整只能靠手指在重叠命中圈里猜；桌面用户滚轮调参的习惯路径不存在。
- 建议：至少补滚轮调选中节点增益（Ctrl+滚轮调 Q）、方向键微调、选中节点增益滑杆；pinch 缩放频率轴为加分项。

### UX-FX-25（中）LabeledChoiceRow 横滑无可滑指示
- 证据：`cards_common.dart:274-275` 选项超宽时横向 SingleChildScrollView 且 `scrollbars: false`，无渐隐/箭头提示。
- 影响：Android 上易误以为选项只有可见部分，藏起来的选项等于不存在；与页面纵滚嵌套时横滑需先横向起手，斜拖会被纵滚抢走。
- 建议：右端渐隐或「›」指示；或超宽时自动换行（已有测宽逻辑，可放宽换行阈值）。

### UX-FX-26（中）Slider 点轨道跳变、无滚轮调参
- 证据：`effects_page.dart:381` 起直接用 Material Slider，默认 tap-to-position；无 Listener 滚轮处理。
- 影响：触屏点滑杆轨道附近（想抓 thumb）会让参数瞬间跳到点按位置，音量类参数可能造成听感冲击；桌面端悬停滚轮调参不可用。
- 建议：触屏时禁用/弱化轨道跳变（只认 thumb 附近拖动）；桌面加滚轮步进（配合 UX-FX-11 的 step）。

---

## 5. 窄屏适配与内容溢出

### UX-FX-27（中）_ResourceSlot 窄屏挤压文件名
- 证据：`cards_common.dart:471` 起标题 + detail + trailingInfo + actions 同行，actions 的 Wrap 在 Row 内不换行到下一行。
- 影响：360dp 下「打开+清除」两个 chip 挤压标题至省略，IR/DDC 文件名看不全，无法确认加载的是哪个文件。
- 建议：窄屏时 actions 换到第二行，或文件名允许两行/点按看全路径。

### UX-FX-28（中）channel_routing 标题行溢出风险
- 证据：`channel_routing_selector.dart` 标题行 InkWell 纵 padding 8 + 12px 字 ≈ 34dp 高；标题 Text 无 Flexible/ellipsis，summary badge 与标题靠 Spacer 分隔、无弹性下限保护。窄屏隐藏 preset 快捷组（user 裁定）后声道 chip 只剩英文缩写、无中文名。
- 影响：360dp + 大字号下标题与 badge 可能溢出/挤压；英文缩写对不熟悉声道命名者不友好。
- 建议：标题加 Flexible + ellipsis；chip 补 Semantics 中文声道名（见 UX-FX-14）。

### UX-FX-29（中）EQ 窄屏弹窗横屏矮屏接近溢出
- 证据：`interactive_eq.dart:969-970` content 宽 `(w-96).clamp(220,520)`、高 `(h*0.5).clamp(200,460)`，insetPadding 横 12 纵 24；弹窗内 Q 滑杆容器高 36、thumb 半径 7/overlay 14。
- 影响：横屏矮屏（高约 360）时 content 最小 200 + 标题/actions 接近溢出；Q 滑杆命中高 36 < 44。
- 建议：高度下限随可用高收敛或内容可滚动；Q 滑杆热区抬到 44。注：弹窗返回键/点外部/取消回滚、完成保留——此点做得对。

### UX-FX-30（中）文字缩放 1.3–2.0 破版面
- 证据：painter 固定字号不放大（UX-FX-03）；读数 FittedBox 缩小（UX-FX-04）；固定高容器多处（EQ 画布 220/200、comp 编辑器 240、spatial 160、tube 114、dyneq 124、arbmag 120）内文字放大后与图形挤压；标签固定 140 宽截断。
- 影响：开大字号的用户（恰是最需要可读性的人群）在效果器页得到的是截断、缩小与挤压的组合。
- 建议：以 textScaler 1.3/2.0 各跑一轮 360dp 截图回归；compact 断点考虑 textScaler。

### UX-FX-31（低）EQ 悬停浮标边缘被裁切
- 证据：`interactive_eq.dart:1340,1370` `_drawTooltipBadge` 以节点上方 24 为中心绘制，不做边缘钳制。
- 影响：最左/最右频点、+18dB 顶部节点的浮标被画布裁掉一半，读数看不全。
- 建议：浮标位置 clamp 到画布内（comp 编辑器 `_NodeReadout` 已做钳制，可照搬）。

### 无发现（维度 5 其余）
- ValueSlider compact（<380）两行布局、LabeledChoiceRow 测宽含 textScaler、convolver 帧数行窄屏换行、EQ 窄屏纯展示+弹窗编辑、spatial HUD 窄屏让位逻辑，均已做适配，未发现 360dp 下整行横向溢出的参数行。

---

## 6. Android 触摸与返回键

### UX-FX-32（高）EQ 双击破坏性操作无确认无撤销
- 证据：`interactive_eq.dart:827-856` 双击节点归零、双击空白 `flattenEq()` 拉平整条曲线；「平直」chip 一击拉平（`:128,269`）。窄屏弹窗内有回滚保护，宽屏（平板横屏/Android 大屏走宽布局）无。
- 影响：Android 上双击极易误触（想点选节点连点两下、或滚动时误触），整条 EQ 曲线瞬间拉平且不可撤销，调了半天的曲线丢失。
- 建议：拉平/归零加确认或 Snackbar 撤销；至少双击空白拉平改为长按+确认，或与「平直」chip 合并为同一带撤销路径。

### UX-FX-33（高）EQ 节点命中半径 16dp，31 段时命中圈重叠
- 证据：`interactive_eq.dart:31-32` `nearestEqNodeIndex(radius = 16)`，节点视觉半径 5/7.5；31 段在 360dp 宽画布上节点间距约 10dp。
- 影响：触摸选错段概率高，拖动改的是相邻段增益而不自知；无放大/微调替代（UX-FX-24）。
- 建议：命中半径放大并在按下时高亮将选中的节点（抬手前可滑移修正）；或选中后提供增益滑杆/步进按钮。

### UX-FX-34（中）comp 频带编辑器同型问题
- 证据：`comp_band_editor.dart:13` `_kHitRadius = 16`；双击节点重置频率+系数无确认；全域 onPan 吞纵滚（UX-FX-22）；无 Semantics/键盘。
- 影响：7 节点间距较大故选错概率低于 EQ，但双击误触重置、滚动死区同样存在。
- 建议：与 EQ 共用一套节点编辑手势规范（命中放大、空白让滚、重置可撤销）。

### UX-FX-35（中）arbmag 未应用编辑稿切分类即丢失
- 证据：编辑稿只存在于卡片 State 的 `_codeCtrl`（`arbmag_card.dart:15-45`，已有防覆盖丢稿逻辑）；`effects_page.dart:215-232` 只构建当前分类的卡片，切分类即 dispose 该卡。
- 影响：在高级区编辑 GraphicEQ 代码未点应用，切去别的分类再回来，编辑稿无声消失且无提示。
- 建议：编辑稿上提到 model 层暂存，或切分类/返回时对 dirty 编辑稿提示。

### UX-FX-36（低）AuraSegmented dense 模式触屏维持 30 高
- 证据：分区外 chrome 的 dense 模式明确不随触屏放大（注释称 user 口径「避免触屏 44 高显得笨重」），bassmono 合并行在用。
- 影响：30dp 低于 44 建议值，但属刻意取舍，仅记录；若日后误触反馈出现再议。
- 建议：维持现状，留意反馈。

### 无发现（维度 6 其余）
- 返回键：EQ 编辑弹窗返回/点外部/取消回滚、完成保留（`interactive_eq.dart:337-352`），表现正确；对话框类（文件选择等）走标准路由返回。长按：分区内无长按专属功能与拖动冲突的实证（Tooltip 长按问题已记 UX-FX-20）。

---

## 肯定项（已做对、不必改）

- 窄屏 EQ 纯展示 + 弹窗编辑 + 回滚；LabeledChoiceRow 自适应换行测宽含 textScaler；ValueSlider compact 两行布局。
- bassmono 警告行（未选/被忽略/LFE）齐全；ddc/convolver 空状态有说明文字；comp 频带全零时有警告 + 恢复默认入口。
- pair chip 有 Semantics 与 C/LFE 警告色；comp 节点读数浮标做了边缘钳制；spatial HUD 窄屏主动让位防重叠。
- 基础控件（开关/chip/下拉/InfoBadge）触屏命中已系统性抬高（见卷首说明）。

## 覆盖文件清单（27）

- `lib/features/effects_page.dart`（472 行）
- `lib/features/interactive_eq.dart`（1463 行）
- `lib/features/effects/`：arbmag_card.dart、bass_card.dart、bass_shaping_card.dart、cards_common.dart、channel_routing_selector.dart、comp_band_editor.dart、comp_card.dart、compressor_ui_contract.dart、convolver_card.dart、crossfeed_card.dart、ddc_card.dart、dyneq_card.dart、eq_card.dart、exciter_card.dart、filter_card.dart、gain_reduction_meter.dart、gate_card.dart、haas_card.dart、input_card.dart、loudness_card.dart、pair_route_selector.dart、post_card.dart、reverb_card.dart、spatial_card.dart、stereo_card.dart、tube_card.dart（25 文件）
- 旁证核查（分区外，仅用于防误报）：`lib/ui/chrome.dart`、`lib/core/ui_helpers.dart`、`lib/core/tokens.g.dart`、`lib/core/param_schema.dart`
