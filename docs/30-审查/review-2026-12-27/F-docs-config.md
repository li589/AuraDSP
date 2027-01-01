# F 区审查：docs / 配置 / 资源（2026-12-27）

- 区间：`4976bc4f..662d20f5`（105 提交），分支 `feature/linux`，HEAD `662d20f5`。
- 范围：`docs/`、`AGENT.md`、`README.md`、`.ai/`、`aoci.code.txt` / `.aoci/`、`assets/`、`promo-site/`、`.gitignore` / `.gitattributes`。区间内 F 区共 89 文件（21 新增 / 68 修改），其中 docs 75 文件。
- 方法：`git log/diff` 全量盘点 + 文档 read + grep 全量核对（未用 head 截断审计输出）；实跑 `check_doc_links.py`、`doc_path_scan.py`、promo-site `node --test`（56/56 PASS）。AOCI_READ_MODE=NONE，未载入 AOCI（仅按普通文件 diff 审查 `aoci.code.txt` / baseline）。
- 只登记、不改代码。

## 发现汇总

高 0 / 中 5 / 低 4，共 9 条。

| 编号 | 严重度 | 一句话 |
|---|---|---|
| RV27-F-01 | 中 | 官网称 v0.1.0「正式发行/已发布」，与 README/docs 同轮改的「筹备中」矛盾且无 v0.1.0 tag |
| RV27-F-02 | 中 | docs/README 称 doc-links「missing 0 已清零」，干净克隆实跑 missing 164（开发机本地路径依赖） |
| RV27-F-03 | 中 | S3 文档与索引称「未启用、无需实施」，但 S3-A1 控制面 worker 同日已落地（Phase 1–3） |
| RV27-F-04 | 中 | APP-07 回写称逐段权重「界面和功能」取消、所有频段一致，引擎/UI 仍保留 comp.gain1..7 非均匀权重通道 |
| RV27-F-05 | 中 | AOCI 在 docs(ci) 提交里被整批维护，baseline 仍含 481 个未跟踪路径并新增已删除的临时 workflow，MISC-07 未清 |
| RV27-F-06 | 低 | 多份 dated 记录被原地改写原文（非附录/非纯追加标注），与 AGENT §3.10「原文一字不动」不符 |
| RV27-F-07 | 低 | 构建规范称 D1–D9「均按推荐项 A」，D2 实际裁定与推荐 A 相反 |
| RV27-F-08 | 低 | docs/README 索引漏登记 Phase1/Phase2 复核两份新文档 |
| RV27-F-09 | 低 | `.ai/memory/2026-12-24.md` 混入 12-25 全天追加，无 12-25/12-26 日记文件 |

## 逐条发现

### RV27-F-01（中）官网发行状态冒充已发布
**【2026-12-29 复核已完成】** 已修：官网 v0.1.0 发行状态改为「即将发布」（提交 `3c8be4669`；见修复总账第四轮）。

- 位置：`promo-site/index.html:82,94,97-98,494-497,670-682`；`promo-site/assets/js/docs-extra.js:698-703`；对照 `README.md:16`、`docs/00-总览/产品架构总览.md:3,57,134`。
- 证据：官网写「Windows 与 Linux 正式发行」「已发布」且自带定义「『已发布』指当前可从 Releases 获取」；同区间 README 与产品总览已改口 v0.1.0「筹备中（驱动正式签名、tag 发行流水线待收尾）」，仓内 tag 只有 `resources-v0.0.1`、无 v0.1.0，下载按钮只指向 Releases 总页。AGENT.md 12-26 条称「官网口径同步」，实际只同步了 24 单元与 Android 双形态，漏了发行状态。
- 需 user 裁定：是。官网对外文案改「筹备中」还是等发行时再改，属对外口径决定；但现状与仓内真相源矛盾这一事实本身无需裁定。

### RV27-F-02（中）doc-links「清零」只在开发机成立
**【2026-12-29 复核已完成】** 已修：doc-links missing 分类报告，干净克隆可复现（提交 `fdd5ddd31`、`d85e96855`；见修复总账）。

- 位置：`docs/README.md` §5.6（文末链接检查条）；`tools/gates/check_doc_links.py:73-82`。
- 证据：docs/README 称「2026-12-26 实跑 checked 1125、missing 0（169 条历史 missing 本轮已清零）」；本机（干净克隆、无 `source/` 克隆、无 D: 盘）实跑为 checked 1143、missing 164，其中 162 条是 dated 文档内 `file:///d:/temp_desktop/...` 绝对链接、2 条指向未跟踪的 `source/RootlessJamesDSP/...`。门禁对 `file:///` 按本地路径判存在，故只在开发机上 PASS；多份文档的「check_doc_links PASS」验证记录同理不可复现。167beec7 修掉的 2 条真断链（已删高度层文档链接改纯文本）+ 行内代码示例豁免本身属实，F 区 89 个变更文件内 missing 为 0，新增文档链接抽查有效——问题只在「清零」表述与门禁的机器依赖。
- 需 user 裁定：否（修法明确：活文档登记改回如实口径——活文档 0 missing、dated 历史链接在干净克隆下 164 条；或让门禁对 file:/// 历史链接按登记豁免）。注：AGENT §3.3 已裁定该门禁不进 CI，本条不重议此事。

### RV27-F-03（中）S3 状态文档与落地事实脱节
**【2026-12-29 复核已完成】** 已修：S3 文档补附录订正，与 Phase 1 落地事实对齐（提交 `d85e96855`；见修复总账）。

- 位置：`docs/10-架构/S3全控制离线程-调研与方案-2026-12-25.md:4-9`；`docs/30-审查/review-2026-12-22/residual-recheck-2026-12-24.md` §6.5/§6.7；`docs/README.md` S3 索引条；对照 `docs/20-执行/泵isolate同步阻塞残余-Phase1实施-2026-12-25.md:5-6,23-28`。
- 证据：S3 调研文档状态行写「调研完成，方案待 owner 裁定；未实施」「S3 未启用、无需实施」，residual §6.7 与 docs 索引同口径；但同日 Phase 1 实施记录明写范围即「S3-A1 控制面 worker + 原生桥控制锁」，提交 `71a7ddb0`（S3-A1a）、`a16daa66`/`b03af6da`/`1cf27cc5`（S3-A1b-1/2/3）已落地，Phase 2/3 继续推进。S3 文档无后续附录订正，读者按索引会以为控制面 worker 不存在。两条线（APP1-20 的 S3 可选与泵残余立项）同日合并推进但回写只更新了后者。
- 需 user 裁定：否。给 S3 文档补附录订正（S3-A1 已随泵残余立项实施、S3-A2/B 仍未启用）即可。

### RV27-F-04（中）APP-07 裁定回写夸大为「功能取消」
**【2026-12-29 复核已完成】** 已修：按 owner「功能一并取消」落地，引擎侧取消逐段权重（提交 `18d857e00`；见修复总账第五轮）。

- 位置：`docs/30-审查/review-2026-12-22/residual-recheck-2026-12-24.md:19,58,83-84`；对照 `app/auradsp_app/lib/features/effects/compressor_ui_contract.dart:30-34`、`engine/engine_param_table.h:1840-1846`、`app/auradsp_app/lib/core/state/state_session.dart:539`。
- 证据：回写称经典模式「取消逐段权重调节界面和功能，以阈值/比率等为准、所有频段一致处理」；代码侧只删了编辑器入口（`comp_band_editor.dart`/`compEffectiveRatio` 确已不存在，零权重警告+恢复保留属实），但 `comp.gain1..7` 参数、引擎逐段权重、会话/预设下发通道全部保留，旧预设或会话仍可产生非均匀逐段权重，并非「所有频段一致」。代码注释口径（「入口已取消，comp.gain1..7 仍由引擎读取」）比登记册准确。
- 需 user 裁定：是。需确认裁定本意是「只取消入口、保留隐藏逐段权重」还是「功能一并取消（引擎侧钳为均匀）」；前者改登记册表述，后者是未落地的代码工作。

### RV27-F-05（中）AOCI 整批维护混入 docs(ci) 提交且 baseline 未清旧病
**【2026-12-29 复核已完成】** 已修：AOCI baseline 清理与索引残留收敛（提交 `872a02196`；见修复总账第六轮）。

- 位置：提交 `f0ca8a55`（docs(ci): 回写 J6/J6b 结果并改名 dart-tests-linux）；`.aoci/baseline.json`（updated_at 2026-12-25T16:33:53Z）；`aoci.code.txt`（292 行变更）；对照 residual-recheck `:47,64` 的 RV22-MISC-07。
- 证据：区间内 AOCI 只动这一次，但标题未提 AOCI，baseline 变更 2388 行、aoci.code.txt 292 行混在文档口径同步提交里；维护后 baseline 共 3243 条、新增 99、删除 0，仍含 481 个未被 git 跟踪的路径（source/ 211、app 89、assets 87、tools 76、test 17、.github 1），其中新增的 `.github/workflows/golden-linux.yml` 是区间内为生成 Linux 基线临时加、随后已删（46d6df3d 加、b2a015a0/4368c5b2 删）的文件，`comp_band_editor.dart` 等已删文件也仍在 baseline。登记册同时写 MISC-07「按任务跳过、基线混入未跟踪文件/旧路径问题未处理」——即一边登记跳过、一边做了整批维护且未清该问题。aoci.code.txt 语义条目本身抽查与现状基本一致（新文件有条目、installer/build 放行已回写），但仍有 `tools/bin/` 旧路径引用残留（:5,2251,2687）。
- 需 user 裁定：是。按既有规矩 AOCI 只按需维护、不设必做收尾——这次维护是否经 user 要求，git 记录无法证明，请 user 确认；baseline 未跟踪路径清理是否立项也待定。

### RV27-F-06（低）dated 记录原地改写原文多处
**【2026-12-29 复核已完成】** 已修：dated 文档原地改写处按追加/订正口径处理（提交 `d85e96855`；见修复总账）。

- 位置：`docs/10-架构/窄屏适配研究与立项-2026-11-20.md`（状态行、响应式尺寸表行、「顺带发现（未改，待 owner）」改「2026-12-26 已修」、2026-12-13 日志行尾改写）；`docs/40-回顾/残留项目单-2026-12-19.md`（18 行删除，含表格行与状态句改写）；`docs/30-审查/近2日改动全面代码审查-2026-12-18.md`（M-12/M-13 标题与汇总表行原地改状态）；`docs/10-架构/空间音效UI复核-2026-12-18.md` / `空间音效全面升级方案-2026-12-17.md`（2026-12-22 附录订正原文被 12-24 原地再改，且附录「引擎仍接受 channels.layout=1」在 12-25 拒绝 layout=1 后已过时、无新附录）；`AGENT.md` 2026-12-11 历史段内路径原地替换；residual-recheck §6.9 称「历史段落保留当时口径，不再回改」，但其表格行与 §6.6/§6.10 已被内插【2026-12-26…】括号（内容属实，形式与自述不符）。
- 证据：对照 AGENT.md §3.10（完成标注须追加、原文一字不动）与 §3.3 第 6 条（dated 记录不原地改写）。多数旧文档处理合规（文末附录/文首注记、+2/+4 行纯追加，如 ADR-003 附录订正、90-归档注记、APP1-20 立项的【已完工】追加标注），上述为例外；改写内容经抽查均属实，未发现借改写掩盖事实。
- 需 user 裁定：否。属纪律执行问题，后续按附录/追加标注办；已改写处不建议回滚（内容为真），空间音效两份附录的 layout=1 过时句建议补一条新附录。

### RV27-F-07（低）D2 裁定与「均按推荐项 A」矛盾
**【2026-12-29 复核已完成】** 已修：D2 裁定表述订正（提交 `d85e96855`；见修复总账）。

- 位置：`docs/10-架构/三端构建命令统一与README口径规范-2026-12-26.md:3,201`。
- 证据：文首称「D1–D9 均按推荐项 A 落地」，但 D2 推荐 A 是「不增加 pack --platform」，实际裁定为新增 `pack --platform` 为主入口（即选项 B 方向，:25 与代码 `tools/run.py list` 均证实已实现）。落地本身无误，只是汇总表述不实。
- 需 user 裁定：否，改文首一句即可。

### RV27-F-08（低）docs 索引漏登记两份复核文档
**【2026-12-29 复核已完成】** 已修：docs 索引补登记 Phase1/Phase2 复核文档（提交 `d85e96855`；见修复总账）。

- 位置：`docs/README.md` §3.12；`docs/30-审查/泵isolate同步阻塞残余-Phase1复核-2026-12-25.md`、`泵isolate同步阻塞残余-Phase2复核-2026-12-25.md`。
- 证据：区间新增 docs 20 份，索引收录 18 份，上述两份复核未入索引（其余含 S3、构建四件套、Phase1–3 实施均已登记且链接有效）。
- 需 user 裁定：否。

### RV27-F-09（低）日记文件日期混杂
**【2026-12-29 复核已完成】** 已修：日记文件日期混杂登记/整理（提交 `d85e96855`；见修复总账）。

- 位置：`.ai/memory/2026-12-24.md:80,114,148,182,230,259,284`。
- 证据：文件名为 12-24，后半部全是「追加（2026-12-25）」段落，12-25 全天工作（APP-13/ENG21/APP1-20/M-12/G2）记在 12-24 日记里；`.ai/memory/` 无 2026-12-25/26 日记。内容本身与提交记录对得上，仅归档日期失真，后续按日期检索会漏。
- 需 user 裁定：否。

## 核查项结论（无发现部分）

1. **owner 裁定回写一致性（抽查）**：ENG-14 属实（参数块 v3、65536 字节、6 字符串槽，`AsioDriverShared.h:56-66,81` 与 Dart 侧一致，提交 18a06768）；layout=1 属实（`set_channels_layout` 非 0 返回 E_PARAM，`engine_param_table.h:1007-1020`，提交 8f384dba；L17「request_geometry_locked 不可达」登记不改与代码一致）；limiter A-07 属实（`center_follows` + 中置联合硬钳 `engine_chain.cpp:2035,2201-2203`，R-02 mask 外直通保留口径一致，提交 653f7e52）；strict 属实（裁定 C 保持现状，CI 未加 `--strict-env-skip`，`test/runner.py:1690,1707` 开关保留）；APP-07 见 RV27-F-04。12-25 六项裁定（M8/M10/M12/L12/L14/L18）回写与提交对得上：M8/L18 代码在 ccb7a978，L12 的 0.99 在 `dynamic.c:2305-2316` 与 PATCHES P-126 一致，M12 按平台基线与 CI `AURA_GOLDEN_ENFORCE=1`（ci.yml:349,388）一致，M10 接受现状的口径下调（§6.8）如实。构建 D1–D9 除 RV27-F-07 表述外，命令矩阵与 `tools/run.py list` 实查一致（build/pack --platform 与别名均在）。
2. **闭合标注抽查**：12-25 复审 H/M/L 标注抽查属实——L11 P-127 代码标记已补（liveprogWrapper.c:9、dsp_mc_liveprog.cpp:25），M11 HRIR smoke 覆盖已恢复（smoke_spatial_binaural.py:385-525），M-12 已移出 QUARANTINED（run_dart_tests.py 隔离表只剩 recorded_2026_12_07，带 2027-01-22 复核日期，与 TLS-12 登记一致），APP-46/M-13 golden enforce 已进 CI。未发现假闭合；两处「已修」口径被主动下调登记（M10、APP-13）属诚实标注。S3 的反向脱节见 RV27-F-03。
3. **dated 记录**：主体合规（附录/追加标注），例外见 RV27-F-06。
4. **doc-links**：167beec7 修复属实；F 区变更文件内 0 断链，新增文档链接有效；「清零」表述问题见 RV27-F-02。`doc_path_scan.py` 实跑通过（活文档 17 份失效引用 0）。
5. **AOCI**：见 RV27-F-05。区间内仅 f0ca8a55 一次维护，无逐提交必做收尾迹象。
6. **配置变更**：`.gitattributes` 新增三条 eol=lf（apo_multichannel_generated.eel、defaults.json、factory/*.json）均为字节比对生成物，`git ls-files --eol` 实查 i/lf w/lf，影响面正确且最小；其余生成物（param fixture、ApoParamIndex）仍 text=auto，未见因此判红的证据。`.gitignore` 新增 `!installer/build/`（实测 installer/build 下新文件不再被 **/build/ 误忽略，嵌套 build/ 仍忽略）与 `core/android/aidl-gen.tmp/`，均合理。`assets/README.md` 工具路径更新与实际位置一致。
7. **promo-site**：区间 diff 无密钥/令牌/本机路径/私人标识；24 单元口径三语同步且测试 56/56 PASS；问题仅发行状态表述（RV27-F-01）。README 数字抽查属实：288 已登记冒烟（runner.py smoke_files 实数 288）、主 CI 12 job（ci.yml 11 + windows-installer 1）。
