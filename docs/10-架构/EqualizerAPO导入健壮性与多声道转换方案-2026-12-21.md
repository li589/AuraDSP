# EqualizerAPO 导入健壮性与多声道转换方案（APO-IMP-1）

> **2026-12-21 owner 裁定立项（单独大项）**。前身：2026-12-18 审查条目 APP1-12（高）/ APP1-13（中）/ APP1-41（中）
> 与 2026-12-19 批 B 的「失败关闭」实现；本方案按 owner 2026-12-21 四条裁定，**取代**批 B 中「作用域指令一律截断」
> 「多声道段整段跳过」两条口径，新增导入界面的策略选择、多声道脚本输出、数值超限提示与行内着色。
> **基线**：`feature/linux` `a45fc32b`（2026-12-21）。**性质**：施工蓝图——按 §七 分段推进，每段提交并验证。
> 决策记录：`docs/adr/ADR-016-equalizerapo-import-policy-and-multichannel.md`。

## 一、owner 裁定（2026-12-21）

1. **单独大项** —— EqualizerAPO 导入健壮性不放进残留小修批，单独立项实施。
2. **不支持的作用域指令**（`Device:` / `Include:` / `Copy:`）—— 导入界面提示该语法不受支持，并**让用户选择**处理方式：
   丢弃之后内容 / 丢弃作用域内容 / 无视限定词、后续内容继续导入。
3. **多声道** —— 脚本已支持多声道脚本（`liveprog.mc`），遇到多声道配置直接导入转换为多声道脚本。
4. **数值合法域** —— 超限内容拒收该行并弹出提示；实时显示中对 APO 超限内容行做颜色标注。

## 二、现状事实（2026-12-21 回代码核实）

### 2.1 解析器 `app/auradsp_app/lib/core/liveprog/equalizer_apo_parser.dart`

| 事实 | 位置 |
|---|---|
| 声道模型 `enum ApoTargetChannel { all, left, right }` | `:54` |
| `ApoTargetChannel.parseTargets` 只接受 ALL 或 ⊆{L,R}；含其它声道 token 返回 null | `ApoTargetChannel.parseTargets` |
| 未知声道段 → `_Scope.unsupportedChannels`，段内 Preamp / Filter 整段跳过 | `:202`, `:303` |
| `_scopeDirectives = [Device, Include, Copy]` 命中 → `_Scope.unevaluable`，**其后到文件末尾全不导入**，`Channel:` 不能解除 | `:258`, `:318` |
| 数值合法域：Fc (0, 96000] Hz、Q (0, 100]、Gain [-60, 40] dB；越界 `reject()` 拒收该行 | `:216-219`, `:479-490` |
| 未知滤波器类型 → 记 issue 并跳过（不再默认 PK） | `_parseFilter` |
| `ApoParseIssue { line, rawText, message }`：**无类别字段** | `:139` |
| `static ApoConfiguration parse(String content)`：**无选项参数** | `:271` |

### 2.2 生成器 `app/auradsp_app/lib/core/liveprog/rbj_biquad_generator.dart`

- 只输出立体声 EEL2：`spl0` / `spl1`；`@init` 建 RBJ 函数与每滤波器实例，`@sample` 逐条 `process_biquad`
  （`:179-180`、`:189`）；文件头 `desc:`；单入口 `generate(...)`（`:14`）。
- 分组：`globalFilters` / `leftFilters` / `rightFilters`（**无多声道概念**）。

### 2.3 对话框 `app/auradsp_app/lib/features/liveprog/equalizer_apo_dialog.dart`

- 入口 `EqualizerApoDialog.show(...) → Future<String?>`（`:35`）。
- 输入框是普通 `TextEditingController _inputCtrl`（`:55`）→ **无行内着色**。
- `_recompute()`（`:102`）150 ms 防抖 → `EqualizerApoParser.parse` + `RbjBiquadGenerator.generate`。
- issue 呈现：底部一行文本（`:513-544`），点击跳行（L-40）；无任何「弹出提示」通道，只有 `onReadError` 回调（`:26-45`）。

### 2.4 调用方 `app/auradsp_app/lib/features/liveprog_page.dart`

- `_openApoConverter`（`:854`）：确认丢弃 → 开对话框 → `_code.text = generated`（写入**当前**编辑目标，与生成内容无关）。
- 双目标 `_mc` / `_switchTarget(bool mc)`（`:155`）；`modeCaps.mcScript` 能力门控：sysapo 下 MC 不可用（通知 `lpMcApoUnsupported`）。
- 编辑器错误行着色先例：`EelSyntaxTextEditingController.errorLines`（`eel_editor_support.dart` 的 `errorDecoration` `:146`，
  `buildTextSpan` 内逐行套红底 + 波浪下划线）。

### 2.5 多声道脚本能力（已有，可直接用）

- 引擎宿主 `engine/dsp/dsp_mc_liveprog.cpp`：`spl0..spl7`（`kMcChannels=8` `:28`）、`srate` / `dev_srate` / `num_ch` / `nch`（`:110-113`）、`slider1..64`。
- 缓冲序声道映射（`docs/10-架构/EEL多声道脚本级实施方案-2026-11-09.md:60-61`）：
  2ch FL/FR；4ch FL/FR/BL/BR；6ch FL/FR/C/LFE/SL/SR；8ch FL/FR/C/LFE/SL/SR/BL/BR。
- 越界声道（`c >= num_ch`）每采样读 0、写丢弃（同文 `:63-64`）→ 脚本可无条件写满 8 路，也可用 `num_ch` 分支。
- EEL2 支持三段式条件语句 `(cond) ? ( ...; )`：现仓内脚本 `assets/liveprog/distortion_lofi/lofiDistortionMangler.eel:209` 有先例。
- 界面既有提示：多声道脚本生效条件（声道数 > 2）见实施方案 `:212`。

### 2.6 既有测试（批 B）

- `app/auradsp_app/test/equalizer_apo_parser_hardening_test.dart`：4 组 27 例（B1 声道跳过、B2 作用域阻断、B3 形态、B4 数值域）。
- `app/auradsp_app/test/equalizer_apo_dialog_test.dart`（L-40 跳转）、`equalizer_apo_converter_test.dart`、
  `liveprog_components_test.dart`、`liveprog_ide_integration_test.dart`（对话框文案与流程）。
- 本方案将**改写 B1/B2 相关断言**（见 §五）。

## 三、目标口径（G1–G5）

| # | 输入 | 期望行为 |
|---|---|---|
| G1 | `Device:` / `Include:` / `Copy:` 出现 | 导入界面列出行号 + 原文并提示不受支持；提供三选一策略；默认「丢弃之后内容」；切换选项预览实时更新 |
| G2 | `Channel:` 出现多声道标识符（C / LFE / RL / RR / SL / SR） | 直接生成多声道脚本（liveprog.mc 目标）；界面显示输出目标；填入时切到多声道编辑目标 |
| G3 | 数值越界（Fc / Q / Gain） | 拒收该行（不进脚本、记 issue、底部 issue 行照旧）+ 弹出提示 |
| G4 | 实时输入 | 输入框内对超限 / 拒收行进行颜色标注（红底 + 波浪下划线，同 EEL 编辑器 errorLines 样式） |
| G5 | 其它异常（未知类型 / 畸形 / 未知指令 / 未知声道 token / 数字声道号） | 沿用现有 issue + 跳过口径，不变 |

## 四、详细设计

### 4.1 声道模型：`ApoChannel`

```dart
enum ApoChannel { left, right, center, lfe, rearLeft, rearRight, sideLeft, sideRight }
```

Token → 通道（大小写不敏感；沿用 `LEFT` / `RIGHT` 别名）：

| token | 通道 | 备注 |
|---|---|---|
| `L` / `LEFT` | left | |
| `R` / `RIGHT` | right | |
| `C` | center | |
| `LFE` | lfe | `SUB` 不是 APO 官方标识，按未知 token 处理 |
| `RL` | rearLeft | 引擎 8ch 槽 6；4ch 槽 2（= BL） |
| `RR` | rearRight | 引擎 8ch 槽 7；4ch 槽 3（= BR） |
| `SL` | sideLeft | 6ch / 8ch 槽 4 |
| `SR` | sideRight | 6ch / 8ch 槽 5 |
| `RC` | — | 引擎布局无后中置 → 不支持，记 issue |
| 数字 `1..8` | — | APO 数字序随布局变（5.1 有两种、7.1 数字序与引擎不同）→ 本期不支持，记 issue 提示改用标识符 |
| `all` | 全部 | `ApoChannel.values.toSet()` |

- `Channel: L C` → {left, center}；`Channel: L R` → {left, right}（**仅 L/R，不再等同 all**——多声道下只有 `all` 才覆盖全部声道；立体声输出路径下两者等价）；空值 → `Malformed channel syntax`（保持）。
- 含不认识的 token（RC / 数字 / SUB 等）→ **该段整段跳过**并记 issue（保留批 B 失败关闭原则：拿不准的段落不得当成 all 串到 L/R）。
- `ApoFilter.channels: Set<ApoChannel>`；`ApoConfiguration`：`globalPreamp`（all 的 dB 和）+ `channelPreamp: Map<ApoChannel, double>`（各声道 dB 和）。
- 兼容 getter 保留：`leftPreamp` / `rightPreamp`、`globalFilters` / `leftFilters` / `rightFilters`（由新模型派生）。
- 新增 `bool get requiresMultichannel`：任一 filter 的 channels 含 {center, lfe, rearLeft, rearRight, sideLeft, sideRight}，或这些声道的 channelPreamp 非零。
- `ApoParseIssue` 增 `kind`（malformed / outOfRange / unknownFilterType / unknownParameter / unsupportedChannel / unsupportedDirective / skippedByPolicy / unknownDirective 等），`message` 文案保留。

### 4.2 作用域指令三策略

```dart
enum ApoDirectivePolicy { dropAfter, dropScope, ignore }
EqualizerApoParser.parse(content, {ApoDirectivePolicy directivePolicy = ApoDirectivePolicy.dropAfter})
```

| 指令 | dropAfter 丢弃之后内容 | dropScope 丢弃作用域内容 | ignore 无视限定词 |
|---|---|---|---|
| `Device:` | 该行起至文件末尾全部不导入（现状） | 该行起至**下一条 `Device:` 行之前**的全部行不导入；下一条 `Device:` 起照常重新按策略处理 | 该行忽略；后续行按当前 `Channel:` 继续导入 |
| `Include:` | 该行起至文件末尾不导入 | 被引用文件内容不可得（不读磁盘）→ 仅丢弃该行，后续照常导入 | 同 dropScope（该行忽略，后续照常） |
| `Copy:` | 该行起至文件末尾不导入 | 丢弃该行拷贝运算，后续照常导入 | 同 dropScope（该行忽略，后续照常） |

- **指令扫描**：`EqualizerApoParser.scanDirectives(content) → List<ApoDirectiveHit> { line, name, rawText }`——不管当前策略如何，界面都能列出全部指令行（否则 dropAfter 之后的指令看不见）。
- **状态机**：`_Scope.unevaluable` 拆成 dropRest / dropDeviceScope 两态；`_Scope.unsupportedChannels` 由 4.1 的多声道支持取代（未知 token 仍走「跳过该段」）。
- 每条指令的处置记入 `issues`（kind 用 `unsupportedDirective` / `skippedByPolicy`），供底部 issue 行与行内着色使用。

### 4.3 数值合法域（不变）+ 行内着色 + 弹出提示

- 拒收不变：Fc (0, 96000] Hz、Q (0, 100]、Gain [-60, 40] dB，越界 `reject(...)`，该行不进 `filters`；`kind = outOfRange`。
- **行内着色**：新增 `ApoInputEditingController extends TextEditingController`：
  - `Set<int> errorLines`（1-based）—— 被拒收行（越界 / 畸形 / 未知类型）；
  - 可选 `Set<int> skippedLines` —— 被策略跳过的行（琥珀底色，用于 G1 的反馈）；
  - 覆写 `buildTextSpan` 逐行分段上色：红底 + 波浪下划线（样式对照 `eel_editor_support.dart:146` 的 `errorDecoration`）。
  - 对话框 `_inputCtrl` 从 `TextEditingController` 换成该子类；`_recompute()` 后写入行号集合。
- **弹出提示**：对话框加回调参数 `void Function(String message, NoticeLevel level)? onNotice`（同现有 `onReadError` 的接线口径），
  调用方传 `(msg, level) => widget.model.postNotice(msg, level: level)` → 走 `NoticeHost`（app 唯一瞬时通知呈现点；
  `notice_host.dart:10` 契约：投递方禁止再自行 `ScaffoldMessenger.showSnackBar`）。
  - 触发时机：`_recompute` 后当「越界 issue 行号集合」相对上次有变化时发一次；文案带参数（如 `已拒收 2 行数值超限内容（第 2、5 行）`）；
    输入框内红底 + 底部 issue 行仍持续可见。

### 4.4 多声道脚本生成（`RbjBiquadGenerator`）

**输出选择**：`requiresMultichannel == true` → 生成多声道脚本（`liveprog.mc`）；否则保持现有立体声脚本（零回归）。
界面状态条显示输出目标徽标「多声道脚本（liveprog.mc）」/「立体声脚本」。

**声道槽映射（按 `num_ch`，`spl0..spl7`）**：

| APO 通道 | 2ch | 4ch | 6ch | 8ch |
|---|---|---|---|---|
| left | spl0 | spl0 | spl0 | spl0 |
| right | spl1 | spl1 | spl1 | spl1 |
| center | — | — | spl2 | spl2 |
| lfe | — | — | spl3 | spl3 |
| sideLeft | — | — | spl4 | spl4 |
| sideRight | — | — | spl5 | spl5 |
| rearLeft | — | spl2 | — | spl6 |
| rearRight | — | spl3 | — | spl7 |

**生成规则**：

- left / right：无条件写 spl0 / spl1。
- center / lfe / sideLeft / sideRight：`num_ch >= 6` 门控，写成 `(num_ch >= 6) ? ( spl2 = f_c.process_biquad(spl2); );` 形态
  （6ch 与 8ch 的前 6 槽同名同序）。
- rearLeft / rearRight：`num_ch == 8` → spl6 / spl7；`num_ch == 4` → spl2 / spl3；`num_ch == 6` → 不适用（跳过）。
  两个布局各用一个实例（状态不共用）。
- `all`：无条件写满 8 路（越界声道读 0、写丢弃 ⇒ 无害；依据 MC 实施方案 `:63-64`）。
- 同一槽上的滤波器**按解析顺序（文件顺序）**串接：`all` 与单声道段交错时不得重排
  （现行立体声生成器按 global → left → right 分组，`all` 与 L 交错时会改变顺序；**多声道路径必须按序**，立体声路径本轮不动，差异登记为已知限制）。
- **Preamp**：`all` 预级乘全部 8 路；单声道预级按上表门控（含 RL/RR 的布局分支）。立体现有「global + 声道」dB 和换算线性增益语义保持。
- 逐声道实例命名（例：`f3_c` / `f3_rl8` / `f3_rl4`）在 `@init` 调 `calc_*` 算系数，`@sample` 中按序 `process_biquad`。
- `channelSwap` 在 MC 下仍只交换 spl0 / spl1；`invertPolarity` 对全部 8 路取反（写满 8 路安全）。
- 头注记 `desc:` 与 `/* ... */` 元信息沿用（含 `Multichannel ...` 说明）；RBJ 函数体与 `srate` 语义不变（MC 宿主暴露 `srate`）。

### 4.5 导入对话框 UI（`equalizer_apo_dialog.dart`）

1. **状态条**：现有项（滤波器数、Preamp、声道互换、极性反转）不变，增加输出目标徽标。
2. **不支持指令卡**（`scanDirectives` 非空时显示，位置：状态条下方 / 输入与预览上方）：
   - 标题：`发现不受支持的指令：Device:（第 3 行）、Include:（第 10 行）`；
   - 每条一行：行号 + 原文（截断）；
   - 三个单选按钮（整份文件统一策略）：`丢弃之后内容`（默认）/ `丢弃作用域内容` / `无视限定词，继续导入`；
   - 选中时显示后果摘要（如 `将丢弃第 3–12 行` / `将跳过第 3 行`）；切换即重算预览与着色。
3. **输入区着色**：见 4.3。
4. **底部 issue 行**：沿用（首条 + 计数 + 点开全部 + 点击跳行）。
5. **返回值**：`EqualizerApoDialog.show` 从 `Future<String?>` 改为 `Future<ApoDialogResult?>`；
   `class ApoDialogResult { final String code; final bool multichannel; }`。
6. **能力门控**：新增参数 `bool allowMultichannel`（调用方传 `widget.model.modeCaps.mcScript`）：
   - `requiresMultichannel && !allowMultichannel` → 显示警告「当前模式下多声道脚本不可用」，禁用「填入编辑器」并说明原因；
   - 否则不受影响。
7. **多声道提示**：徽标旁附一行说明「已检测到多声道配置，将生成多声道脚本（liveprog.mc）」。

### 4.6 调用方接线（`liveprog_page.dart`）

- `_openApoConverter` 取 `ApoDialogResult?`：
  - `null` → 返回；
  - `result.multichannel` 且当前 `_mc == false`：若 `modeCaps.mcScript` 为假 → `postNotice(lpMcApoUnsupported, level: warning)` 并中止；否则 `_switchTarget(true)` 后写码；
  - `!result.multichannel` 且当前 `_mc == true`：`_switchTarget(false)` 后写码；
  - 写码同现行：`_code.text = result.code; _pristineCode = result.code; _onCodeChanged(result.code);`。
- **未保存保护**：目标与当前不同时，目标目标的草稿（`lpMcDraftCode` / `lpDraftCode`）可能被覆盖 → 切换后复用现有丢弃确认
  （`_confirmDiscardUnsavedIfNeeded` 的文案 / 按钮）或先询问，确认后才覆盖。
- `_switchTarget` 现为 `void`：若需区分能力拦截，改返回 `bool` 或调用前先判 `modeCaps.mcScript`（实现时择一）。

### 4.7 l10n

新增键必须同时写入 `app_en.arb` / `app_zh.arb` / `app_ja.arb` 并重生 gen（门禁 `tools/gates/l10n_freshness.py`：gen 成员集 == arb 非 @ 键集）。建议键名：
`lpApoUnsupportedDirectiveTitle` / `lpApoUnsupportedDirectiveHint`、`lpApoPolicyDropAfter` / `lpApoPolicyDropScope` / `lpApoPolicyIgnore`（含后果摘要模板）、
`lpApoTargetMultichannel` / `lpApoTargetStereo`、`lpApoMultichannelDetectedHint`、`lpApoOutOfRangeNotice`（带 count + 行号列表）。

## 五、测试与门禁清单

### 5.1 Dart 单测（`app/auradsp_app/test/`）

| 文件 | 覆盖 |
|---|---|
| `equalizer_apo_parser_hardening_test.dart`（按新口径重写 B1/B2，保留 B3/B4） | 声道 token 解析（L/R/C/LFE/RL/RR/SL/SR/all）、未知 token（RC / 数字 / SUB）跳过并记 issue；三策略 × 三指令语义；`Device:` 多条时 dropScope 的切分；`scanDirectives` 全量列出 |
| `equalizer_apo_converter_test.dart`（扩） | 立体声输出零回归；多声道输出文本（spl 映射、num_ch 门控、按解析序串接、preamp 分声道）；`requiresMultichannel` 判定 |
| `equalizer_apo_dialog_test.dart`（扩） | 策略卡出现 / 三选项切换 / 默认丢弃之后；输出目标徽标；越界行着色（controller 的 errorLines 与样式）；`onNotice` 触发；`ApoDialogResult.multichannel` 返回；`allowMultichannel=false` 禁用应用 |
| `liveprog_ide_integration_test.dart`（扩） | 导入多声道 APO → 自动切到多声道目标并载入代码 |

### 5.2 引擎实测 smoke（`test/smoke/`）

- 新增 `smoke_apo_multichannel.py`（名字实现时定）：把多声道 APO 转换出的脚本示例加载 `liveprogmc.code`（独立 `auradsp_create` 实例，写法参 `smoke_liveprog_mc_examples.py`）：
  - 8ch：`Channel: C` 只改 spl2；`Channel: RL` 只改 spl6；`all` 改全部 8 路；
  - 4ch：同一脚本 `Channel: RL` 改 spl2（BL）；`Channel: C` 不得改 spl2（门控生效）；
  - 6ch：`Channel: C` 改 spl2；`Channel: RL` 不生效；
  - 断言 `auradsp_process` 前后各声道输出值。
- 登记：`test/runner.py` 的 `PLATFORM_WINDOWS` 与 `smoke_files` **两处都加**（纪律）。

### 5.3 验证纪律

- 修前先复现红（行为类）/ 写静态证据（契约类）；修后绿 + 变异反向验证（例如把门控 `num_ch >= 6` 改成恒真必须让 4ch 用例红）。
- 门禁：`python tools/run.py gate all`、`python tools/run.py test tools`、受影响 Dart 测试单跑（须用 `toolchain.local.json` 的 Flutter 3.50.3 SDK 全路径；本机 PATH 的 3.47.9 不满足 `^3.14.0`）。

## 六、边界与不做

- 数字声道号（`Channel: 1 2 3`）：本期不支持（issue + 提示用标识符）。
- `RC`（后中置）：引擎布局没有 → 不支持。
- `Include:` 不读磁盘（粘贴文本无路径上下文，不为导入去读本地文件）。
- `Stage:` / `Eval:` / `If:` / `Filter: IIR` / `GraphicEQ` / `Convolution` / `Delay` 等其它未支持指令：保持现状（记 issue、跳过该行）；是否仿照 Device 做策略留给后续。
- 不改 MC 宿主（`dsp_mc_liveprog.*`）与立体声 liveprog 宿主；不改立体声生成器的现有分组顺序。

## 七、分段实施计划

| 段 | 内容 | 验收 |
|---|---|---|
| S1 | `ApoChannel` 声道模型 + `Channel:` 多声道 token 解析 + `ApoConfiguration` 声道化 + `requiresMultichannel` | 新用例全绿；立体声既有用例不变 |
| S2 | `ApoDirectivePolicy` 三策略 + 状态机 + `scanDirectives` | 三指令 × 三策略矩阵全绿；默认 dropAfter 与旧行为逐字一致 |
| S3 | `RbjBiquadGenerator` 多声道输出（映射表 + num_ch 门控 + 分声道 preamp + 按序串接）+ 引擎 smoke | Dart 断言 + `smoke_apo_multichannel` 实测全绿（8/6/4ch） |
| S4 | 对话框 UI：策略卡、目标徽标、`ApoInputEditingController` 行内着色、`onNotice` 弹窗、`ApoDialogResult`、`allowMultichannel` | widget 测试全绿（策略切换 / 着色 / 回调解抖） |
| S5 | `liveprog_page._openApoConverter` 接线：目标切换、能力门控、未保存保护 | integration 测试全绿 |
| S6 | l10n 三语言 + 文档（ADR-016、索引、残留项目单注记）+ 门禁 / 全量受影响测试 | 所有门禁绿 |

## 八、风险与注意

- **批 B 测试冲突**：`equalizer_apo_parser_hardening_test.dart` 的 B1「`Channel: RL RR` 不再判成 all，段内滤波器整段跳过」与 B2「`Device:` 之后内容不导入」在新口径下按新行为改写——**保留其防护内核**
  （不得把非 L/R 段当 all 串到 L/R；不支持指令不得静默导入）。
- **环境**：本机 PATH 的 Flutter 3.47.9 / Dart 3.13.7 不满足 `^3.14.0`；跑 Dart 测试须用 `toolchain.local.json` 的 3.50.3。
- **`num_ch` 语义**：它是当前链路声道数，布局切换不重编译脚本（`McLiveProgSetChannels` 只同步变量）→ 用运行时条件，不能用编译期常量。
- **性能**：8 路 × 每路串接实例数会随滤波器数线性增长；仍逐个生成，暂不做循环 / 查表优化（NSEEL 无数组化 instance 方案）。
- **l10n 门禁**：新键未写入三语 arb 或未重生 gen，`l10n_freshness` 会红。

## 九、业主确认（2026-12-21）

**【2026-12-21 owner 确认：按本方案口径实施】** 以下三处细节按 §四 / §七 定稿，不再改动：

1. 「丢弃作用域内容」的边界：`Device:` = 到**下一条 `Device:` 行之前**；`Include:` / `Copy:` 的作用域只剩该行
   （被引用文件不可得）→ 等同「跳过该行，后续继续导入」。
2. 策略卡片对整份文件**统一**三选一（不逐条单独选）。
3. 「弹出提示」按 app 既有口径走 `NoticeHost`（`postNotice`）而非独立模态窗口。

> 补充说明（实施时写进 UI 文案）：APO 的 `Device:` 作用域一路延伸到下一条 `Device:`（或文件末尾），
> 故含 `Device:` 的文件在「丢弃作用域内容」下与「丢弃之后内容」效果相同；两者的差别体现在
> `Include:` / `Copy:` 之后的内容是否继续导入。策略卡的后果摘要按**实际受影响行区间**显示。

## 十、实施状态

- **2026-12-21**：方案与 ADR-016 落地，owner 确认口径；S1–S6 按 §七 分段推进，每段提交并验证。
- **S1–S3（`fdda7c2e`）**：声道模型（`ApoChannel`）+ 作用域指令三策略 + 多声道脚本生成；
  引擎实测 smoke（`test/smoke/smoke_apo_multichannel.py`）在 8ch / 6ch / 4ch 下断言槽位映射
  与 APO 语义一致（C→spl2、RL→8ch spl6 / 4ch spl2、6ch 无后环绕），生成器与夹具的逐字
  一致性由 Dart 用例守住（`AURA_APO_FIXTURE_WRITE=1` 可重写夹具）。
- **S4–S6（本次提交）**：导入界面策略卡（三选一）+ 输出目标徽标 + 超限行行内着色 +
  超限弹提示（经 `NoticeHost`）+ 多声道返回与能力门控 + 页面按结果切换编辑目标 +
  三语 l10n 新键与 gen 重生。

### 实施中确认的两个事实（与 §四 的假设有出入，已按实测落地）

1. **Windows 默认模式 `sysapo` 的 `modeCaps.mcScript` 为 false** → 多声道配置在默认模式下
   **不能导入**（对话框禁用「填入编辑器」并说明原因）。这是既有能力位口径（MC 脚本不入
   APO 参数块），不是本次新增的限制；APO-IMP-1 让多声道配置**有路可走**，但仍受既有
   能力门控约束。
2. **`Channel: all` 单独出现时仍走立体声脚本**——「all」= 当前布局的全部声道，立体声下
   就是 L/R；只有当配置里另有 C / LFE / RL / RR / SL / SR 时整体走多声道脚本，此时 all 段
   覆盖全部 8 槽。

