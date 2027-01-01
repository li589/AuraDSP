# ADR-016 — EqualizerAPO 导入：作用域指令三策略、多声道转换与数值超限提示

- 状态：**接受**（2026-12-21，业主裁定）
- 依据：业主 2026-12-21 对「EqualizerAPO 导入健壮性」的原始裁定 —— 该问题应作为单独大项解决；
  `Device:` / `Include:` / `Copy:` 语法不受支持时在导入界面提示并由用户选择（丢弃之后内容 / 丢弃作用域内容 / 无视限定词继续导入）；
  遇到多声道的直接导入转换为多声道脚本；数值合法域问题拒收该行并弹出提示；实时显示中对 APO 超限内容行颜色标注。
- 相关：方案 [EqualizerAPO 导入健壮性与多声道转换方案（APO-IMP-1）](../90-归档/10-架构/EqualizerAPO导入健壮性与多声道转换方案-2026-12-21.md)；
  审查条目 APP1-12 / APP1-13 / APP1-41（`docs/30-审查/review-2026-12-18/recheck-app1.md`）；
  前史：2026-12-19 批 B 的失败关闭实现（`equalizer_apo_parser.dart` 与 `equalizer_apo_parser_hardening_test.dart`）
- 关联 ADR：无（产品口径，不冲突既有 ADR）

## 1. 决策

1. **单独大项**：EqualizerAPO 导入健壮性（APO-IMP-1）独立立项实施，不放进残留小修批；
   批 B 的两条口径被本 ADR 取代：① `Device:` / `Include:` / `Copy:` 命中后一律截断到文件末尾；② 多声道段整段跳过。
2. **作用域指令由用户选三选一**：导入界面列出 `Device:` / `Include:` / `Copy:` 出现位置（行号 + 原文）并提示不受支持，
   由用户选择「丢弃之后内容」/「丢弃作用域内容」/「无视限定词，后续内容继续导入」；默认「丢弃之后内容」（保持失败关闭）。
   语义：`Device:` 的作用域 = 该行到下一条 `Device:` 行之前；`Include:` / `Copy:` 的「作用域内容」只剩该行本身（被引用文件不可得）→ 等同跳过该行、后续照常导入。
3. **多声道配置直接转换多声道脚本**：`Channel:` 出现 C / LFE / RL / RR / SL / SR 任一标识符时，生成多声道 EEL2 脚本（`liveprog.mc` 目标，`spl0..spl7`），
   按 `num_ch` 做布局门控（4ch / 6ch / 8ch 的槽位映射不同：RL/RR 在 4ch 是 spl2/spl3、8ch 是 spl6/spl7；C/LFE/SL/SR 仅 `num_ch >= 6` 生效）。
   仅含 L / R / all 的配置仍走既有立体声脚本（零回归）。
4. **数值合法域**：Fc (0, 96000] Hz、Q (0, 100]、Gain [-60, 40] dB 越界 → 拒收该行（进 issue，不进脚本）**并弹出提示**（走 `AppModel.postNotice` → `NoticeHost`）；
   输入框实时对超限 / 拒收行做颜色标注（红底 + 波浪下划线，同 `EelSyntaxTextEditingController.errorLines` 样式）。
5. **防护内核不变**：未知声道 token（RC / 数字声道号 / SUB 等）仍整段跳过并记 issue——不得把拿不准的段落当作 all 串到 L/R；未知滤波器类型、畸形语法仍拒收。

## 2. 落地

- 方案与分段计划：`docs/10-架构/EqualizerAPO导入健壮性与多声道转换方案-2026-12-21.md`（S1–S6）。
- 涉及：`app/auradsp_app/lib/core/liveprog/equalizer_apo_parser.dart`、`rbj_biquad_generator.dart`、
  `app/auradsp_app/lib/features/liveprog/equalizer_apo_dialog.dart`、`app/auradsp_app/lib/features/liveprog_page.dart`、三语 `lib/l10n/app_{en,zh,ja}.arb`。
- 门禁 / 测试：Dart 单测（解析器 / 生成器 / 对话框 / 页面接线）+ 新增多声道实测 smoke（`test/smoke/`，登记 `test/runner.py` 两处）。
- 落地顺序：S1 声道模型 → S2 指令三策略 → S3 多声道生成 → S4 对话框 UI → S5 页面接线 → S6 文档与全量验证。
