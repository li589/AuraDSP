# 非代码改动审查 + 既往未闭项复核（2026-12-22）

范围 2e04db04..b383153f，HEAD b383153f，只读。非代码发现：高 0 / 中 4 / 低 5。未闭项 10 条：已修 5 / 部分 4 / 仍在 1。

# RV22 非代码改动审查（docs/、.ai/、AGENT.md、toolchain.json、.aoci/baseline.json、aoci.code.txt、.gitignore）

- 范围：`2e04db04..b383153f`，上述路径共 42 文件（+5337/−1906）。只读审查，未改仓库。
- 方法：逐文件 diff；对「已实施/已修复/已验证/全过」类声明抽查代码与测试是否存在；实跑 `check_doc_links.py`、`doc-paths`、`hardcoded-paths`；对本轮新增行内引用的提交哈希逐个 `git cat-file -e` 核验（60 个引用）。
- 计数：**高 0 / 中 4 / 低 5**。

## 发现

### RV22-MISC-01【中】APP 中优先级计划整表提交号悬空，且「十项」与 13 行状态表不符
**【2026-12-29 复核已完成】** 已修（提交 `0afbc4e02`；见 `low-tls-result.md`）。
- 文件：`docs/30-审查/APP中优先级修复计划-2026-12-22.md:10-27`
- 证据：状态表 13 行的提交号（`10cdc6e2`、`eed674c4`、`11742f6c`、`c5c869ac`、`78c95b95`、`67fff63f`、`a2890732`、`17dc0446`、`4705c5dd`、`51d5be23`、`42eec83a`、`bf254e71`、`f5f79319`）在仓库中**全部不存在**（`git cat-file -e` 逐个失败；实际对应提交是另一组哈希，如 WAV 闸 `d111d3c8`、EEL2 定点 `a89d44d1`，疑为 rebase 后未回填）。同类还有 `docs/10-架构/EqualizerAPO导入健壮性与多声道转换方案-2026-12-21.md:276` 的 S1–S3 提交 `9ffeabdc` 不存在（代码 `ApoChannel` 等确实在仓，`equalizer_apo_parser.dart:58`）。另 `:10` 写「十项修复均已落地……定向回归 408 项全过」，但表已扩到 13 行，408 的口径无从对应。
- 影响：本仓以「提交哈希可证」为已修口径（残留项目单 §状态口径），整表哈希失效使这 13 项的「已修复」声明不可追溯核验；后续审查只能靠重读代码。

### RV22-MISC-02【中】5.1.2 移除的批量术语替换把 dated 文档改成假陈述/病句
**【2026-12-29 复核已完成】** 已修（提交 `0afbc4e02`；见 `low-tls-result.md`）。
- 文件：`docs/10-架构/空间音效UI复核-2026-12-18.md:13,36,39,46`；`docs/10-架构/空间音效全面升级方案-2026-12-17.md:51,293,351`；`docs/30-审查/预设与记忆系统全面审查-2026-12-18.md`（P1-1/P2-2/P2-4 全文）；`docs/30-审查/review-2026-12-18/diff-engine.md`（dry 分发行）
- 证据：机械替换 `5.1.2→7.1`、`TFL/TFR→BL/BR`、`高度层→（删）` 后出现：「7.1 无高度显示 | BL/BR 与 BL/BR 同槽」；「`channelLayoutFor(8, layout:1)` 返回 BL/BR」+「新增『仅顶置』选 BL/BR（0xC0）」（与当前代码 `channel_layout.dart:47-51` layout 被忽略、恒 legacy 7.1 的事实也对不上）；「位掩码只有 FL/FR/C/LFE/SL/SR/BL/BR，**无 BL/BR**/TBL/TBR」；「Phase 2 — HRTF 数据化与 |」「HRTF 数据化与（ABI/宿主工作量大）」；预设审查里「用户选择 7.1 时 `setChannelsLayout(1)` 会强制 8ch+离散」「7.1 是 `9951e15b` 的核心交付」——把当时审查的 5.1.2 缺陷改写成了 7.1 缺陷，历史结论被篡改而非附录订正。
- 影响：违反本仓「dated 记录不原地改写」口径（`docs/README.md` §5.6/§5.7、`AGENT.md` §3.3 第 6 条扫描范围说明）；且产生与代码现状矛盾的假陈述，后来者按文档理解会误判 7.1 路径有双重断点等问题。

### RV22-MISC-03【中】《移除 5.1.2 天空声道变更总结》完成度表述超过代码现状，验证段是计划非结果
**【2026-12-29 复核已完成】** 已修（提交 `2b3d9fb27`；见 `low-tls-result.md`）。
- 文件：`docs/20-执行/移除5.1.2天空声道变更总结-2026-12-18.md:12,47-52,73-78`
- 证据：声称移除「所有高度声道相关的显示和处理逻辑」「引擎移除 5.1.2 特殊处理」「移除了所有 5.1.2 相关的测试用例」。现状：引擎仍完整接受 `channels.layout=1`（`engine/engine_param_table.h:1021-1040` `set_channels_layout` 校验并存入，`engine_internal.h:247` 注释仍为 1=5.1.2，`dsp_spatial.cpp:541` 仍消费 layout）；三语 l10n 仍向用户宣传 5.1.2/TFL/TFR（`app_zh.arb:1392,1407,1409` 及 en/ja/gen）；仓内仍有 `app/auradsp_app/test/channel_layout_retired_test.dart`。文末「验证要点」是「项目**应能**正常构建 / 所有声道模式**应**正常工作」的待验清单，无实测结果——以「变更总结」名义把未验证写成了已完成形态（App 侧归一 layout=0 的部分属实，`state_core.dart:219,675`）。
- 影响：读者会以为引擎与文案层已无 5.1.2，实际是 App 入口封堵、引擎能力与用户文案残留；后续清理立项依据被掩盖。

### RV22-MISC-04【中】多份 dated 审查文档的状态汇总被原地改写（非标题下附录标注）
**【2026-12-29 复核已完成】** 已修（提交 `2b3d9fb27`；见 `low-tls-result.md`）。
- 文件：`docs/30-审查/review-2026-12-18/diff-app.md`、`diff-engine.md`、`diff-tools.md`（汇总表行整行替换：仍开→已修/真修）；`docs/30-审查/近2日改动全面代码审查-2026-12-18.md`（+186/−88，M-4/M-6/M-9/M-11 等标题与「修复方向」段被删改）；`docs/30-审查/新增改动审查与需裁定复核-2026-12-18.md`（总册摘要计数原地改：真修 4→6、未修 5→3）；`docs/30-审查/未决问题登记-2026-11-13.md` 与 `docs/40-回顾/未完问题盘点与闭合报告-2026-12-09.md`（ENVCFG-1 原始登记段整段删除替换）。
- 证据：与 `.ai/README.md` 口径「审查条目修复或复核完成后必须在原标题正下方追加带当天日期的标注且**原文不动**」对照——正文条目大多确实是附录式标注（如 `recheck-app1.md`/`recheck-app2.md` 做法正确），但汇总表/摘要/原始登记段是原地覆盖，旧结论只能靠 git 历史找回。未完问题盘点在 `docs/README.md` 登记为「活文档」，其改写可接受；其余 dated 审查件无此豁免。
- 影响：审查基线漂移——「当时判仍开、后来修了」的证据链在文档内断裂，与 RV22-MISC-02 同属历史记录可信度问题。

### RV22-MISC-05【低】docs/README 链接登记数与实跑结果不符
**【2026-12-29 复核已完成】** 已修（提交 `2b3d9fb27`；见 `low-tls-result.md`）。
- 文件：`docs/README.md:304`
- 证据：本轮改了该行路径（`tools/bin/`→`tools/gates/`）但保留「dated 历史链接当前登记 **11 条**」；实跑 `python3 tools/gates/check_doc_links.py`：checked 999、**missing 164**（30-审查 161、10-架构 2、20-执行 1，多为 `file:///d:/temp_desktop/...` 绝对链接）。活文档（00-总览/adr/根文件）确为 0 missing，口径前半句成立；11 条与脚本输出无法对应，登记口径未说明。
- 影响：按 README 纪律手跑门禁的人看到 164 条红，无法判断是新增断链还是登记内历史项，门禁纪律的可执行性受损。

### RV22-MISC-06【低】.gitignore certs 收窄留密码文件漏网面；test/vst2 全忽略含 README
**【2026-12-29 复核已完成】** 已修（提交 `2b3d9fb27`；见 `low-tls-result.md`）。
- 文件：`.gitignore:84-90,150-152`
- 证据：`certs/*.txt` 收窄为 `*password*/*passwd*/*passphrase*/*pwd*/*secret*.txt`（L-17，理由成立），但 `git check-ignore` 实测 `certs/credentials.txt`、`certs/key.txt` 不再被忽略，且规则大小写敏感（`Password.txt` 在 Linux 侧不匹配）。`test/vst2/*` 无 `!test/vst2/README.md` 放行（与 `test/binaries/*`+`!README.md` 的既有口径不一致），将来放说明文件会被静默忽略。仓内现无此类文件被误纳（`git ls-files certs test/vst2` 仅 3 张 .cer）。
- 影响：明文密码文件若命名不含关键词即可被 `git add .` 带入；属安全边界放宽，虽有注释登记，仍建议补 `credentials/key/token` 词或大小写双写。

### RV22-MISC-07【低】AOCI 生成物与 HEAD 脱节且含未跟踪文件条目、旧路径残留
**【2026-12-29 复核已完成】** 已修：AOCI baseline 清理与索引残留收敛（提交 `872a02196`；见 RV27-F-05）。
- 文件：`.aoci/baseline.json`、`aoci.code.txt:3,5,2189`
- 证据：baseline `updated_at=2026-12-21`，落后 HEAD 的 12-22 全部改动（去齿音/矩阵/APP 中优先等）；3144 条目中有 **475 条不在 git 跟踪内**（如 `app/auradsp_app/assets/milkdrop/**/*.milk`，系生成机本地文件被纳入基线）；`aoci.code.txt` 头部写死生成机绝对路径 `D:/temp_desktop/Proj/JamesDSP/`，且仍有 3 处已删除的 `tools/bin/` 引用（`assets_untracked_scan.py`、`gen_engine_map.py`、`run_dart_tests.py`）与「期望值当前为 69 符号」（现状 .def 70 个导出）。AOCI 按 owner 裁定只按需维护，滞后本身合规；问题在基线混入未跟踪文件与旧路径会误导下一次维护/载入。
- 影响：以 baseline 做漂移判定时 475 条恒报缺失/变化；索引里的旧工具路径与 AGENT.md 本轮刚修的文档漂移同型。

### RV22-MISC-08【低】未完问题盘点 ENVCFG-1 条目内自相矛盾
**【2026-12-29 复核已完成】** 已修（提交 `2b3d9fb27`；见 `low-tls-result.md`）。
- 文件：`docs/40-回顾/未完问题盘点与闭合报告-2026-12-09.md:909` 与其后销项附记
- 证据：同一条目先写「剩余缺口（未销项）：**没有**『全仓禁写死 SDK 绝对路径』的扫描门禁」，紧接着附记「剩余缺口已销项，两条门禁均已落地」；`AGENT.md` 对齐行也已声明 ENVCFG-1 销项。实查门禁存在且通过（见下）。属活文档内新旧段落未收敛。
- 影响：只读前半段会误判仍有缺口；与 RV22-MISC-04 的整段替换叠加，条目可读性差。

### RV22-MISC-09【低】新增文档大半未入 docs/README 索引；残留项目单证据指向不入库的 .tmp
**【2026-12-29 复核已完成】** 已修（提交 `2b3d9fb27`；见 `low-tls-result.md`）。
- 文件：`docs/README.md`；`docs/40-回顾/残留项目单-2026-12-19.md` 附录
- 证据：本轮新增 13 份 docs 中仅 3 份（EqualizerAPO 方案、残留项目单、ADR-016）进了 README 索引，APO 槽位方案、延迟口径、去齿音/矩阵立项、压缩器/延迟审查、L 类验证、APP 高危/中优先等 10 份未索引（README 索引是否要求全量未明示，故低）。残留项目单附录的复核明细指向 `.tmp/residual_survey_1219_{app,tools}.md`（不入库），结论不可复核。
- 影响：文档可发现性与证据可追溯性打折。

## 核过无问题（抽查一致）

- **AGENT.md 规则变更属实**：新增 §3.3 第 6/7 条两条路径门禁脚本存在（`tools/gates/doc_path_scan.py`、`hardcoded_path_scan.py`），已登记 `tools/registry.json:92,99` 并进 CI J1（`.github/workflows/ci.yml:50,52`）；实跑 `doc-paths`（活文档 11 份、失效 0）与 `hardcoded-paths`（1719 文件、违规 0）均通过。`tools/bin/`→`gates/build/gen` 的路径修正逐处可定位；延迟口径段「ABI 70」与 `engine/auradsp_engine.def` 70 个导出、`auradsp_get_component_latency_ms` 三处声明一致。单测数文档写 25 例、实有 26 个 `def test`，属无害漂移。
- **toolchain.json**：仅新增 `vars.impulse_root: ""`（:171）；消费方 `test/smoke/smoke_latency_real_resource.py:52,109` 与 `tools/themes/resource_pipeline/clean_and_organize.py:32` 在空值时 SKIP/报错，不写死机器路径，模板入库无个人路径泄漏。
- **删除文档无断链残留**：`高度层5.1.2-core与ABI-v2-2026-12-17.md` 全仓仅剩移除总结 :56 一处提及（非链接）；`check_doc_links` 的 164 条 missing 中无一指向它；原引用它的两份架构文档链接已摘除（内容改写问题见 RV22-MISC-02）。
- **关键完成声明抽查一致**：APO 槽位方案「B1+B2+B3 已实施、B4 未启动」↔ `tools/gen/apo_numeric_slots.json`（capacity 480）、`kApoParamBlockVersion=22`；去齿音立项「已实施」↔ `deesser.threshold` 引擎/App/APO 槽 417/测试齐全，且默认 -26 与旧 0.05 非逐位相同的近似已在实施结果中如实订正；矩阵立项 Phase 0+系数 Phase ↔ `mx_has_true_multichannel`/`mx_upmix` 与 `test_matrix_coeffs` 存在（正文「待实施」段与文末实施结果并存，靠状态行区分）；延迟口径修复 ↔ 组件延迟导出与 `smoke_latency_components.py`；ADR-014/015/016 文件存在，README 索引状态与 ADR 正文一致；EqualizerAPO 方案明确标「施工蓝图/分段推进」未把计划写成完成（S1–S6 实施状态段代码可证，仅哈希悬空见 RV22-MISC-01）。
- **.ai/memory**：新增三日日志与 MEMORY.md 的路径修正（docs 分目录、tools 新路径）可定位；MEMORY.md 中 ENVCFG-1/门禁条目与代码现状一致。
- **docs/README 其余新增索引**（ADR-014/015/016、EqualizerAPO 方案、残留项目单）链接目标存在；`audio_quality_eval.py` 已删除的注记属实方向（脚本不在仓）。

---

# 既往未闭项复核（HEAD b383153f，2026-12-22）

- 仓库：`~/workspace/AuraDSP`，HEAD `b383153f`（工作区干净），只读复核，未改仓库。
- 依据：`docs/30-审查/新增改动审查与需裁定复核-2026-12-18.md`、`docs/30-审查/review-2026-12-18/` 明细（含 12-21/12-22 回填标注，标注只作线索、结论以当前代码为准）；`2e04db04..b383153f` 共 99 个新提交。
- 判定口径：已修 = 核心陈述在当前代码已不成立；部分 = 核心危害已堵或子项已修，但原陈述仍有残余；仍在 = 核心陈述当前仍成立。
- 汇总：**已修 5 / 部分 4 / 仍在 1**。99 个新提交确实闭掉了大半（5.1.2 移除、M-4/M-6/M-16、APP1-12 多声道化）；真正原地不动的是 ENG-14 与 TLS-38/152 的残余面，TLS-02 的 strict 仍未在 CI/verify 启用。

## 状态表

| # | 项 | 状态 | 证据（文件:行号）与判读 |
|---|---|---|---|
| 1 | RV18-APP-07 compGains 经典模式入口被删 | **部分**（核心危害已闭） | 零权重已可见可修：`app/auradsp_app/lib/features/effects/comp_card.dart:32` `_bandsFlat` 判定、`:178-198` 非 MB 且 comp 开且全零时显示警告行 + 恢复按钮、`:34-43` `_restoreDefaultBands` 逐段 `setCompGain` 回默认并复位频点；回归测试 `app/auradsp_app/test/comp_card_test.dart:333-360`（全零→警告→点恢复→`compGains == kCompDefaultGains`）。孤儿 `comp_band_editor.dart` 已删（effects 目录无此文件）。残余：逐段权重编辑入口未恢复——非全零的任意权重仍不可见不可改，`compressor_ui_contract.dart:30-32` 明示「是否恢复逐段权重入口另列裁定」。原建议三选一中「零权重警告+恢复」已落地，故核心静默无衰减已闭；按标题「编辑入口被删」字面仍缺一半，判部分。 |
| 2 | RV18-APP-11 自动档选 5.1.2 静默切手动 | **已修**（对象移除） | 5.1.2 已整体移除（`d0d8dae2`）：布局选择器不存在，`settings_audio_tab.dart:346-365` 只剩自动/2.0/4.0/5.1/7.1 声道数分段，`selected` 以 `channelsCountMode == 0 ? 0 : channelsCount` 区分自动档（`:354`），点 7.1 是显式选手动 8 声道、选中态随之变化，不再静默。状态层兜底：`state_core.dart:1625-1631` `setChannelsLayout` 忽略实参恒置 0（legacy 7.1），`:219-222` 任何入口写入非 0 都会被压回，`state_events.dart:1778-1780` 旧引擎回报 layout=1 不拉回 UI。原「自动档点布局静默切手动且口径不一致」路径已不存在。 |
| 3 | RV18-ENG-14 ASIO 字符串参数集不完整 | **仍在** | Dart 载荷仍只发两个字符串 id：`app/auradsp_app/lib/engine/audio_isolate_asio.dart:61-70`（`graph.order` + MB 开时 `comp.bandpack`），`:297-299` 注释自认「字符串型参数只携带 graph.order……脚本代码/文件路径类不经本块，属 S4 已知约束」。驱动侧表同样只有两项：`core/desktop/windows-drivers/04_asio_driver/AuraAsioEngineLoader.h:250-253`。`eq.curve`、`arbmag.string`、`liveprog.code`、`liveprogmc.code`、`convolver.ir.path`、`ddc.load` 六项在虚拟 ASIO 下仍恒跑默认；未见 UI 明示（lib 内无对应提示文案），契约 smoke 仍只验子集方向 `loader ⊇ app ⊆ engine`（`test/smoke/smoke_asio_string_params.py:120-139` 的 `violations`），未扩为「引擎字符串集 ⊆ loader 表 ∪ 显式排除清单」。99 提交未触此面，裁定（支持面/编码/UI 明示）仍待。 |
| 4 | RV18-TLS-02 rc=2 strict 未启用（CI J3/verify） | **部分** | 冒充 SKIP 的具体缺陷已修：`test/smoke/smoke_asrc_safety.py:209,216,223` worker 异常 return 1，`test/smoke/_skip.py:23-24` `SmokeArgumentParser` 把 argparse 用法错误改退 1，`test/smoke/smoke_skip_contract.py:120-129` 钉住两点；runner strict 机制在位（`test/runner.py:1478-1492` rc=2 在 strict 下判 FAIL，`:1665-1683` `--strict-env-skip`/`AURADSP_SMOKE_STRICT`）。残余：strict 仍未启用——CI J3 `.github/workflows/ci.yml:152` 仍是裸 `python3 test/runner.py --smoke`（无 flag、无 env）；`tools/run.py:470-478` `_run_smoke_suite` 只注入 `AURADSP_NO_UI`，且 `:436-439` verify 仍把 smoke 全跳过 rc=2 当 SKIP 继续、可全绿。全仓（除 docs/aoci 索引）无任何调用方传 strict。 |
| 5 | M-4 deesser 槽 21 遥测截断（stageChLevels[21][8]） | **已修** | telemetry v9 尾行贯通三端：`core/desktop/windows-drivers/03_system_apo/ApoShared.h:192-194,284-286` 尾部追加 `stageChLevelsDeesser[8]`（既有 21 行与偏移不变），`:303-306` static_assert offset 1912 / 总 1944B；生产者 `ApoEngineHost.cpp:1025-1032` 21 行照旧拷贝 + deesser 行单独 memcpy `f.stage_ch_levels[21]`；Dart 读者 `audio_isolate_apo.dart:1026,1033-1042` version>=9 时取尾行拼 22×chCount，v8 旧块回退 -120；进程内帧 `auradsp_ffi.dart:283` `kVizStageTelemetry = 22`、`:488-499` 发 0..21。提交 `be81cefc`。 |
| 6 | M-6 comp.timeconstant 死参 | **已修** | App 面与引擎行均已删：`engine/engine_param_table.h` 与 `app/auradsp_app/lib/core/param_schema.dart` 中 `comp.timeconstant` 零命中；APO 槽 11 为 retired 占位 `core/desktop/windows-drivers/03_system_apo/ApoParamIndex.h:27`（`__retired_11`，偏移/count 不变）；出厂预设不再带该键，`app/auradsp_app/test/p2_multiband_contract_test.dart:83-91` 钉住；Android 桥 `SystemFxBridge.kt:195-196` 注释明示已退役、release 缺失回退 0.14s。仓内仅剩 `engine/legacy/jamesdsp.c:641-660` 内部 DSP 局部变量同名，与参数面无关。提交 `21f5bafb`/`e5f5b072`/`5de925d7`。 |
| 7 | M-16 VST2 deactivate 取消状态（含 RV18-ENG-12） | **已修**（真闭） | 三处不变量当前代码均成立：activate 取消恢复真值 `engine/plugins/formats/vst2/vst2_instance.cpp:520-528`（`m_active.store(wasActive)` 后 return）；deactivate 取消保持 active 并在置 false 前 return（`:564-572`，`m_active.store(false)` 在 `:572` 之后）；unload wasActive 时补停序列（`:433-448`，`if (wasActive)` 内 PROCESS_END + SUSPEND_RESUME(0) 后才 DESTROY）。源码契约 `test/smoke/smoke_vst2_cancel_contract.py:1-11,32-58` 锁三处且带反向自检（破坏任一不变量必报红），提交 `81f42b84`。非仅报告标注，代码实查闭合。 |
| 8 | APP1-12 EqualizerAPO 非 L/R 声道段落入 all | **已修**（ADR-016 已落地） | 声道模型已多声道化：`app/auradsp_app/lib/core/liveprog/equalizer_apo_parser.dart:58-108` `ApoChannel` 八声道精确 token 解析（RL/RR 不再含 L/R 误判，RC 无槽位返回 null）；未知声道段整段跳过（`:502-513` 置 `_Scope.unsupportedChannels`，段内 Preamp/Filter 在 `:590,618` 被拦）；显式列全 8 声道不折叠为 all（`:726-729` 只有显式 ALL token 才 `allChannels`，提交 `eb5ed45d`）；非 L/R 段触发多声道生成（`:291-303` `requiresMultichannel`，`rbj_biquad_generator.dart:54-55,293-304` 按 num_ch 门控生成 spl0..spl7 的 liveprog.mc，RL/RR 8ch/4ch 双目标）；作用域指令三策略（parser `:110-127` 枚举、默认 dropAfter `:438-440`，对话框 `equalizer_apo_dialog.dart:95,144,662-674` 可选，`liveprog_page.dart:870-881` 多声道结果落 MC 编辑目标、sysapo 下禁用）。方案文档 `docs/10-架构/EqualizerAPO导入健壮性与多声道转换方案-2026-12-21.md` 与 ADR-016 均有对应代码，非仅文档。 |
| 9 | TLS-38 push_via_api 残余（fetch 窗口竞态、ignored→tracked 覆盖预检） | **部分**（残余原样） | 已修部分在位：`tools/build/push_via_api.py:109-122` `guard_branch` 强制目标=当前分支，`:124-126` `self_heal_allowed` 复核分支+干净。残余未动：干净复核仍在 fetch **之前**（`:338-340` 查 porcelain → `:348` fetch / `:354` API 拉取 → `:360` `reset --hard`，reset 前仅 `:357-359` 核对远端 ref、无第二次干净复核），长 fetch 窗口内新产生的未提交修改仍可被覆盖；porcelain 不含 ignored，全文无 `ls-files`/`check-ignore`/`--ignored` 预检，ignored→tracked 冲突仍可被 reset 直接覆盖。99 提交未触此文件残余面。 |
| 10 | TLS-152 clean_and_organize --execute 计数下限/原子性残余 | **部分**（残余原样） | 已修部分在位：空源下限 `tools/themes/resource_pipeline/clean_and_organize.py:466-486`（三类任一 ≤0 中止、`--allow-empty` 放行，落盘前 `:738-740` 调用），manifest 原子写 `:489-501`（临时文件 + `os.replace`，调用 `:800`）。残余未动：下限仍仅 >0，残缺源（每类个位数）仍可覆盖；.eel/.irs/.vdc 仍 `shutil.copy2` 原地覆盖非原子（`:547,751,760`）；无陈旧文件清理（全文仅 `:499` 删 manifest 临时文件，无 unlink/rmtree 清理旧产物）；manifest 全量重建不读旧清单（`:769-800` 从零组装，手工追加条目重跑全抹、无合并/警告）。 |

## 备注

- 第 1 条判「部分」是按原标题两分句计：零权重不可见不可修已闭，逐段编辑入口仍缺且代码注释明示另列裁定；若按「核心危害」口径可记已修。
- 第 2 条原登记标题为「自动声道档选 7.1 静默切手动 8 声道」，任务表述为 5.1.2；两者同根（布局选择器），5.1.2 移除后整面消失。
- 第 3/9/10 条的残余均属待裁定面（支持面与编码、复核时点与预检、下限量级与手工条目策略），本轮只判状态、未动代码。
- 本轮为静态代码复核，未运行构建/测试；测试证据引用仓内既有回归用例与契约 smoke 的存在与断言内容。

---

> **2026-12-26 路径/命令口径更新**：`tools/build/{fetch_via_api,push_via_api,download_release}.py` → `tools/remote/`；`tools/build/{patch_flutter_tester_profiler,scan_engine_strings}.py` → `tools/probes/`；`tools/build/build_watch_dex.py` → `installer/build/android/build_watch_dex.py`；`tools/themes/resource_pipeline/build_packages.py` → `installer/build/resources/build_packages.py`（旧路径保留薄壳转发）；`sync_artifacts.py`、`verify_dll_copies.py`、`win_env_sanitize.py`、`progress_ui.py` 四个共享 helper 保留在 `tools/build/`。三端命令统一为 `build --platform <p>` / `pack --platform <p>`（`build-<p>` / `pack-<p>` 为等价别名），一键构建并打包统一 `pack --platform <p> --build`；`--config` 三端同名同义；Android HAL 由构建层自动构建；`build-windows --package` 仅遗留兼容。详见 `docs/10-架构/三端构建命令统一与README口径规范-2026-12-26.md` 与 `docs/10-架构/构建打包命令与参数总表-2026-12-26.md`。本文原文保留作历史记录。
