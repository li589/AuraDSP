# D 区审查：CI / test 门禁（RV27-D）

- 区间：`4976bc4f..662d20f5`（105 提交），分支 `feature/linux`
- 分区：`.github/`、`test/`、`app/auradsp_app/test/` 的门禁与基线改动
  （100 文件，+5572/−500）；旁及 `tools/gates/run_dart_tests.py` 的
  QUARANTINED/WINDOWS_ONLY 与 `tools/gates/check_doc_links.py`（167beec7）。
- 方法：逐提交 diff + 源码/grep 全量核对（审计 grep 未截断）；重点提交
  6525bcd5、56d4ca1d、46d6df3d、b2a015a0、4368c5b2、6bdd5f1b、5160848f、
  ee184f6a、aac50206、167beec7 逐一读 diff；本地实跑
  `gen_param_contract.py --check`、`gen_apo_param_layout.py --check`、
  `smoke_ci_workflow.py`、`smoke_skip_contract.py`、runner 用法错误退出码。
  golden 本地复跑因 VM 缺 GTK/Xi 开发包（cnativeapi 钩子 pkg-config 失败）
  未能执行，像素结论以代码逻辑 + CI enforce 接线为准，未实测当前基线绿。
- 总判：**未发现为凑绿而放宽既有门禁的改动**。容差无一放宽、skip/
  QUARANTINED/WINDOWS_ONLY 无新增隔离（反而移出一项）、strict 与
  FAILURE_LIMIT 未被触碰。发现 5 条：高 0 / 中 1 / 低 4，均为覆盖
  盲区或门禁之门缺失，非既有断言弱化（D-03、D-05 为局部口径变化，
  分别有同区间加强与异处门禁补偿，见条内说明）。

## 发现

### RV27-D-01（中）新 worker 集成测试在 CI 双 job 大面积恒 skip，桥用例 CI 永不执行
**【2026-12-29 复核已完成】** 已修：worker 集成测试引擎查找认 Linux/CI 产物，J6b 桥产物接线真执行（提交 `220f24caf`、`badfa85f0`；见修复总账）。

- 文件：`app/auradsp_app/test/audio_control_worker_test.dart:9-20,41`
  （10 用例 9 个 skip 门）、`bridge_plugin_worker_test.dart:7-19,26`
  （4/4）、`liveprog_compile_worker_test.dart:9-20,41`（4/4）；
  `.github/workflows/ci.yml:302-305`（J6 只下 Linux `.so` 到
  `core/desktop/linux/out/Release`）、`:360-363`（J6b 只下引擎 artifact）。
- 证据：三文件 `_findEngineDll` 只找 Windows 路径
  `core/desktop/windows/out/Release/auradsp_engine.dll`，桥 DLL 只找
  本机构建/dist 路径；J6（Linux）17 个用例全 skip，J6b（Windows）引擎
  用例可跑但 8 个桥用例（audio_control 3 + bridge_plugin 4 +
  liveprog_compile 1）因 CI 不提供桥 DLL 恒 skip；且 skip 不看
  `AURADSP_REQUIRE_ENGINE_LIB=1`（既有先例 `eq_response_ui_test.dart:87-98`
  缺库判红），`run_dart_tests.py` 只统计 SKIP-PLATFORM 文件数、用例级
  skip 不进汇总——文件计 PASS，覆盖是假的。
- 需 user 裁定：否（纯工程补强）。修法方向：引擎查找补 Linux `.so`
  候选并在 REQUIRE 时缺失判红；桥用例要么 J6b 下载 J5b 桥产物实跑，
  要么明示登记为本机专属（WINDOWS_ONLY 同口径），不得以 PASS 形态
  长期 skip。

### RV27-D-02（低）golden enforce 环境变量未被 smoke_ci_workflow 钉住，删之即静默回 skip
**【2026-12-29 复核已完成】** 已修：`smoke_ci_workflow` 钉住 `AURA_GOLDEN_ENFORCE`（提交 `badfa85f0`；见修复总账）。

- 文件：`.github/workflows/ci.yml:349,388`（J6/J6b 设
  `AURA_GOLDEN_ENFORCE: '1'`）；`test/smoke/smoke_ci_workflow.py:70-78`
  只断言 `AURADSP_REQUIRE_ENGINE_LIB`/`AURADSP_CI`/artifact，未断言
  golden enforce；`desktop_golden_baseline_test.dart:193-205` 未设
  enforce 且在 CI 时整组 `markTestSkipped`。
- 证据：与 T15 先例（REQUIRE_ENGINE_LIB 由 smoke_ci_workflow 钉住防
  静默 skip）不对称——enforce 行被删/改名时 CI 仍全绿、像素比对
  无声停摆，基线对应性用例（见 D-04）也照常通过。
- 需 user 裁定：否。给 smoke_ci_workflow 两 job 各加一条
  `AURA_GOLDEN_ENFORCE: '1'` 断言即可。

### RV27-D-03（低）录制回放参数断言由「等于录制值」降为「发生变化」（同区间内口径回退）
**【2026-12-29 复核已完成】** 已修：录制回放参数断言恢复等值口径（提交 `3c8be4669`；见修复总账第四轮）。

- 文件：`app/auradsp_app/test/_ui_probe.dart:280-288`
  `expectParamChanged` 只断言 `after != before`；6bdd5f1b 同日先加的
  `expectParamValue`（closeTo 录制值 1e-6）被 1feaf15d 替换，
  `tools/gen/uitest/ui_case_gen.py` 同步改生成口径。
- 证据：拖错方向/错量、开关被连点两次外的错误终值都能过；理由
  （回放初态与录制不同）对开关已被同提交的「首次命中反推前态预置」
  大部消除，滑块类仍无初态预置。相对区间基线（4976bc4f 时无参数
  断言、且 my_scenario 在 QUARANTINED）仍是净加强：重录 17 步、
  容差 `tolerance: 0.02` 不变、移出隔离——不是凑绿，是加强幅度
  小于同日初版。
- 需 user 裁定：否（可选加强：开关类恢复等值断言、滑块预置初态后
  等值）。不阻塞。

### RV27-D-04（低）golden 基线对应性用例容忍整组缺失（0 张），非 win/linux 平台无基线也绿
**【2026-12-29 复核已完成】** 已修：golden 对应性用例按平台收紧（提交 `47657c443`；见修复总账）。

- 文件：`app/auradsp_app/test/desktop_golden_baseline_test.dart:63-75`
  （平台目录 windows/linux/macos/other）、`:198-205`（skip 判定）、
  `:251` `expect(present.length, anyOf(0, _pages.length))`。
- 证据：macos/other 目录不存在时整组显式 skip（带原因）且对应性
  用例以 0 张通过——当前无 macOS CI job，无实际假绿；win/linux
  两目录各 5 张齐全，enforce 时缺基线 `matchesGoldenFile` 直接判红
  （`:198` enforce 时 skipReason 为 null），不静默。残余风险仅
  「整组删基线 + 删 enforce」组合，D-02 修后即封死。
- 需 user 裁定：否。

### RV27-D-05（低）APO 序号表断言过滤 retired 后只钉 2 个别名绝对槽位（异处门禁补偿）
**【2026-12-29 复核已完成】** 已修：APO 序号表补全量绝对槽位比对（提交 `900eeb668`；见修复总账）。

- 文件：`test/smoke/smoke_spatial_fdn_removed.py:293-303`
  （5160848f：全序相等 → active 序列相等 + spatial.fdn/late 槽位）。
- 证据：单看本文件，retired 槽移位导致其余 active id 绝对槽号漂移
  不再被本断言捕获（Dart 侧槽号在 `_pairs` 里现成，未全量比对）；
  但 `smoke_apo_param_layout.py:276-278` 跑生成器 `--check` 把
  Dart/C 两产物钉回 manifest，槽位漂移在该门判红——系统级未放宽。
- 需 user 裁定：否。可选把本处补成全量槽号比对，消除对异处门的
  隐性依赖。

## 门禁放宽核查结论（无发现项）

- **容差/阈值**：区间内 test/ 与 app test 的数值断言 diff 全量扫过，
  无一处容差放大；my_scenario 重录容差仍 0.02（19→17 步为重录
  会话本身）；smoke_mc_channel_levels 的矩阵公式断言拆为
  [8a] 自动离散全 8 路等值 + [8b] 纯 FL/FR 门控 -120 + [8c]
  upmix_fill 回填系数，是 L-9 语义变更后的等强/更强覆盖，非弱化；
  smoke_post_trim_scope [B] 同理拆 [B]/[B2] 双向断言。
- **skip / QUARANTINED / WINDOWS_ONLY**：QUARANTINED 只减不增
  （my_scenario 重录后移出，仅剩 recorded_2026_12_07，复核日期
  2027-01-22 不变）；WINDOWS_ONLY 未动，`@TestOn('windows')` 全仓
  仅 viz_backend_matrix 一处且已登记；新 smoke 三件
  （bridge_plugin_slot_lock / bridge_stop_quarantine_recovery /
  review_12_25_low_contract）均双登记 PLATFORM_ANY + 执行清单，
  282 个 smoke 文件无一漏登记；新增 markTestSkipped 除 D-01 外为
  symlink 不可用（环境性、带原因）。plugin_editor_actions 等待
  700ms→2s 条件轮询是时序去抖，断言（≥2 轮）不变且补了回执模拟。
- **golden 平台分目录与 enforce**：目录选择按 `Platform.isWindows/
  isLinux/isMacOS`，CI J6/J6b 均设 `AURA_GOLDEN_ENFORCE=1` 真比对；
  enforce 时基线缺失判红不 skip；updateMode 优先不 skip（可再生）；
  Linux 基线由临时 golden-linux 工作流在 ubuntu runner 生成后工作流
  已删（b2a015a0/4368c5b2），Windows 基线为原基线迁移 + effects
  再生（d8deb6d0）。注：966978ef（UI 卡顿/动画修复）在基线再生
  之后未再生基线，静态像素是否变化本地未能复跑（VM 缺 GTK），
  若有差 CI enforce 会判红——属门禁正常工作，非放宽；建议以
  662d20f5 的 J6/J6b 结果为准确认。
- **J1 参数契约新鲜度（6525bcd5）**：真再生——fixture 仅行数哨兵
  （2146/1307/1096→2150/1318/1165）与三源哈希变化，参数行不变
  （源改动不在参数表）；本地 `--check` 两生成器均 OK，哈希与行数
  独立重算一致；6525bcd5 后三源文件再无改动，HEAD 仍新鲜。J3 六项
  smoke 修复均为契约跟随 control worker 迁移/签名演进
  （flushAll 返回型、GC 触发点迁 worker、ASIO 路由改 op 转发、
  vaio_stop 段界改函数界），断言强度不降（多处由单文件 contains
  变为跨文件转发+落点双断言）。
- **J6/J6b 四项（56d4ca1d）**：l10n 文案断言跟随文案平实化
  （精确文案仍 findsOneWidget）；APO EEL 夹具再生补 Step 0 清历史；
  visualizer 改用 builtin 路径是跟随 MilkdropPathPolicy，拒绝路径
  由 milkdrop_path_policy_test 另行覆盖。均为真修复。
- **smoke skip 语义**：runner.py 区间改动只有三件新 smoke 登记与
  perf 路径迁移，rc=2 环境跳过 / strict 判失败 / 全跳过返回 2 /
  用法错误退 1 全部保持；本地实跑 smoke_skip_contract 全过、
  `--only` 无匹配退 1。
- **recorded 基线**：recorded_2026_12_07 未动、未放宽，仍隔离待
  重录；my_scenario 为受控重录（非手改坐标），生成器新增 param
  断言与主题/locale/platform 对齐（D-03 为其幅度注记）。
- **既往待裁定边界**：strict（`--strict-env-skip`/
  `AURADSP_SMOKE_STRICT`）未在 CI 启用、机制未动——未越过裁定
  擅自启用，也未削弱；`FAILURE_LIMIT=3`
  （PackageWatch.java:21）未动；QUARANTINED 到期转失败未擅自
  实施（仍只点名）。CI 新增门禁均为加法：J1 加 build/pack 单测、
  linux-pack/windows-installer 触发路径与单测扩围、J6 改名
  dart-tests-linux 并由 smoke_ci_workflow 钉显示名；无
  continue-on-error 新增。
- **其余重点提交**：ee184f6a 签名正则放宽到 Future<void>|void 是
  跟随异步化、窗口断言不变；aac50206 纯新增掩码断言（离散逐声道
  + 立体声忽略掩码现状钉住）；167beec7 doc-links 行内代码剥离只
  排除渲染上非链接的示例且有单测，签名单测 mock 隔离本机
  toolchain 配置、断言原样保留；5160848f HAL W6 改 input.gain
  +6dB 证明全宽（changed_count 全槽断言不变），APO 部分见 D-05；
  param_contract 移除 input.balance.3..8 的 engine-only 豁免是
  UI 规格补齐后的加强。
