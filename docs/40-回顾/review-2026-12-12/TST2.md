# TST2 审查登记（Dart 测试 + runner）

- 仓库：`~/workspace/AuraDSP`，分支 `feature/linux`，HEAD `f40a7451`
- 范围：`app/auradsp_app/test/` 全部 Dart 测试文件 + `tools/bin/run_dart_tests.py`
- 方法：runner 与 owner 近期改动测试全文通读；其余文件逐个审假绿风险面。
- 说明：`recorded_2026_12_07_test.dart` 当前容差仍为 `0.02 rel`，未发现放宽；且已在 runner `QUARANTINED` 全平台明示隔离。

## 问题登记

### TST2-01 [高] 参数 fixture 只有行数哨兵，同行改默认值可绕过再生门禁
- 位置：app/auradsp_app/test/param_contract_test.dart:931；app/auradsp_app/test/fixtures/param_defaults_contract.g.dart:1
- 类别：契约一致性
- 证据：Part D 只比较三份引擎源码的行数与 fixture 的 `kContractLineCounts`，不比较内容哈希。只要在不增删行的前提下原地修改引擎默认值、参数范围或成员映射，行数不变，测试仍拿 spec 与旧 fixture 对账。
- 影响：引擎默认已变而 Dart spec/fixture 未同步时，门禁可假绿；这是参数单一真相契约的核心防线。
- 建议：fixture 增加三份源文件内容哈希（或至少相关声明片段哈希），行数哨兵保留作可读性辅助；再生脚本同步输出。
- 需裁定：否

### TST2-02 [高] EQ 响应测试在引擎库缺失时整组 skip，且旁路断言是测试内同义反复
- 位置：app/auradsp_app/test/eq_response_ui_test.dart:51；app/auradsp_app/test/eq_response_ui_test.dart:61；app/auradsp_app/test/eq_response_ui_test.dart:126
- 类别：测试缺口
- 证据：`AuraDspLib.load()` 失败被吞后，四条核心探针用例只 `markTestSkipped`；文件头宣称旁路时实测值不得画出，但旁路用例在测试内重写 `isBypassed ? 0.0 : sampleDbAt(...)` 后断言同一表达式，没有调用真实 painter/UI 路径。
- 影响：CI 若本应带引擎库但加载路径损坏，核心 EQ 探针不执行仍可绿；painter 旁路逻辑回归也不会被该用例发现。
- 建议：CI 环境把引擎库缺失改为失败，或由 runner 显式登记该文件的前置条件；旁路用例改为驱动真实 painter 并断言绘制输入/像素/记录画布命令。
- 需裁定：否

### TST2-03 [高] l10n CJK 守卫标题称扫描 features+ui，实现只扫描 features
- 位置：app/auradsp_app/test/l10n_cjk_guard_test.dart:56；app/auradsp_app/test/l10n_cjk_guard_test.dart:61
- 类别：契约一致性
- 证据：测试名是“lib/features + lib/ui 硬编码中文不超过基线”，实现只有 `Directory('lib/features')`。
- 影响：`lib/ui` 新增硬编码中文完全不在门禁面内，棘轮结论与标题不符。
- 建议：同时扫描 `lib/ui` 并把基线按目录拆分登记；若产品口径确实只管 features，则改标题与文档并说明 ui 豁免理由。
- 需裁定：否

### TST2-04 [中] runner 把任一轮 DNC 形态 OR 累积，真实断言失败可被误分类为环境性
- 位置：tools/bin/run_dart_tests.py:352；tools/bin/run_dart_tests.py:366；tools/bin/run_dart_tests.py:373
- 类别：契约一致性
- 证据：`env_shape = env_shape or (classify_shape(out) == SHAPE_ENV)`；只要三轮中任一轮输出含 `did not complete`，即使后续轮次是确定性断言失败，最终也记 `FAIL-ENV` 并返回 2。CI 对 2 仍判红，所以不是 CI 假绿，但分类与处置建议会误导。
- 影响：真实回归可能被当作上游引擎崩溃/环境抖动重跑，延误定罪；本地若把 2 当非红则直接假绿。
- 建议：分类以最后一轮或多数形态为准，并保存每轮形态；混合形态单独记 `FAIL-MIXED` 返回 1。
- 需裁定：否

### TST2-05 [中] runner 定向运行可零执行仍打印 ALL DART TESTS PASSED
- 位置：tools/bin/run_dart_tests.py:315；tools/bin/run_dart_tests.py:330；tools/bin/run_dart_tests.py:404
- 类别：测试缺口
- 证据：`--filter` 只命中 QUARANTINED 文件，或非 Windows 上只命中 WINDOWS_ONLY 文件时，文件在执行前被移除；循环零次后仍走成功汇总并返回 0。
- 影响：人工定向验证、脚本化子集门禁可能把“没跑”误读为“跑过且通过”。
- 建议：过滤后若实际执行数为 0，明确报错或返回非零；汇总行增加 executed 计数。
- 需裁定：否

### TST2-06 [中] runner 平台/隔离清单无存在性与 @TestOn 漂移校验
- 位置：tools/bin/run_dart_tests.py:54；tools/bin/run_dart_tests.py:79；tools/bin/run_dart_tests.py:96；tools/bin/run_dart_tests.py:119
- 类别：平台条件
- 证据：`WINDOWS_ONLY`、`QUARANTINED`、`ANDROID_ONLY` 都是手写集合，runner 不校验路径存在，也不扫描测试文件头的 `@TestOn`。当前只发现 `viz_backend_matrix_test.dart` 一个 `@TestOn('windows')` 且已登记，但新增同类文件漏登记仍会重演 Linux rc=79；清单过期路径则静默失效。
- 影响：平台门禁靠人工记忆维护，漂移时要么 CI 恒红，要么隔离/跳过悄悄失效。
- 建议：runner 启动时校验三清单路径存在，并扫描 `@TestOn` 与清单双向一致；不一致直接失败并给出文件名。
- 需裁定：否

### TST2-07 [中] ANDROID_ONLY 漏登记 android_session_state_test.dart
- 位置：tools/bin/run_dart_tests.py:96；app/auradsp_app/test/android_session_state_test.dart:1
- 类别：测试缺口
- 证据：`--android` 清单含 6 个文件，但 `android_session_state_test.dart` 明确测 Android HAL `session.state` 载荷解析、轮询语义与文案映射，未在清单中。
- 影响：改 Android 壳/端口时跑 `--android` 快速自检会漏掉会话遥测契约。
- 建议：把该文件登记进 `ANDROID_ONLY`，或在清单注释中写明故意排除的理由。
- 需裁定：否

### TST2-08 [中] DNC 形态识别只看输出尾部 400 行且用裸子串匹配
- 位置：tools/bin/run_dart_tests.py:151；tools/bin/run_dart_tests.py:164；tools/bin/run_dart_tests.py:257
- 类别：错误处理
- 证据：`run_one` 只保留尾部 `_TAIL_LIMIT = 400` 行，`classify_shape` 只判断 `DNC_MARKER in out`。DNC 标记被后续长输出挤出尾部会误判真实失败；测试名、断言差异或日志中出现同字样则会误判环境性。WER 探针只打印说明，不参与分类。
- 影响：失败分类不稳定，真实失败与环境失败的处置路径可能互换。
- 建议：保留全量输出或单独记录是否见过 DNC 标记；匹配 compact reporter 的行尾形态而非裸子串；自检样本增加长输出与同字样断言差异两类。
- 需裁定：否

### TST2-09 [中] runner 对所有失败统一重试两次，非确定性产品缺陷可被 PASS-RETRY 掩盖
- 位置：tools/bin/run_dart_tests.py:4；tools/bin/run_dart_tests.py:352；tools/bin/run_dart_tests.py:361
- 类别：测试缺口
- 证据：runner 文档以“真实回归是确定性的”为前提；实现对断言失败也重试两次，三次中成功一次即记 `PASS-RETRY` 且不判红。
- 影响：时序型产品缺陷、竞态回归只要偶发通过一次就不会红；这是既有 B13/串扰背景下的取舍，但仍是门禁强度边界。
- 建议：至少把断言形态失败与 DNC 形态分开：断言失败只重试一次或要求连续两次通过；PASS-RETRY 在 CI 汇总中单独计数并设阈值告警。
- 需裁定：是

### TST2-10 [中] runner 墙钟超时只 kill 直接子进程，不杀进程树
- 位置：tools/bin/run_dart_tests.py:277；tools/bin/run_dart_tests.py:283
- 类别：错误处理
- 证据：超时后只 `proc.kill()`；`flutter test` 的子进程（flutter_tester、工具守护进程）可能残留。
- 影响：残留进程继续占用文件/端口/临时目录，后续文件出现串扰或 CI 作业收尾挂起。
- 建议：Windows 用 Job Object/taskkill /T，POSIX 用进程组 kill；kill 后复查子进程是否退出并记录。
- 需裁定：否

### TST2-11 [中] _ui_probe 的 pumpAuraApp 对外部传入 model 也注册 dispose
- 位置：app/auradsp_app/test/_ui_probe.dart:51
- 类别：契约一致性
- 证据：`addTearDown(m.dispose)` 无条件注册；调用方若传入自有 model 并复用或自行 dispose，会双重释放或在后续步骤拿到已释放 model。
- 影响：探针类测试出现与产品无关的 teardown 失败，或跨步骤状态被提前销毁。
- 建议：区分自建与外部传入：只有探针自建 model 才注册 dispose，外部传入由调用方负责并在文档中写明。
- 需裁定：否

### TST2-12 [中] ensureAuraTestPage 关闭设置时盲点 (2,2)，且多处 pumpAndSettle 无短超时
- 位置：app/auradsp_app/test/_ui_probe.dart:137
- 类别：测试缺口
- 证据：关闭设置靠点击左上角 `(2,2)` barrier；设置形态变化或该点落到下层控件时会误触。探针内多处 `pumpAndSettle` 未给显式短超时，持续动画时只能等默认长超时。
- 影响：UI 形态微调后探针可能点错控件或长时间挂起，失败形态与被测行为无关。
- 建议：优先用语义 finder/关闭按钮/Key 关闭设置；pumpAndSettle 给显式超时并在失败时输出当前页面状态。
- 需裁定：否

### TST2-13 [中] expectRelRect 对非法 toleranceKind 静默按 rel 处理且不校验容差
- 位置：app/auradsp_app/test/_ui_probe.dart:185；app/auradsp_app/test/_ui_probe.dart:209
- 类别：正确性
- 证据：`allowed = toleranceKind == 'px' ? tolerance : tolerance * vp.width`；拼写错误、负容差、NaN 都不会在入口被拒绝。尺寸容差固定为中心容差两倍，也只比中心与尺寸。
- 影响：生成器写错口径时回放基线被悄悄换一种容差解释，几何门禁强度不可见地变化。
- 建议：`toleranceKind` 只接受 `rel`/`px`，非法即抛；校验 tolerance 有限且非负。
- 需裁定：否

### TST2-14 [中] dragControl 注释称按起止值反推终点，实现只按方向拖到 0.9/0.1
- 位置：app/auradsp_app/test/_ui_probe.dart:253；app/auradsp_app/test/_ui_probe.dart:276
- 类别：契约一致性
- 证据：注释说用 `valueFrom/valueTo` 反推终点坐标，实现只比较大小后拖到控件宽度的 0.9 或 0.1；无值时锚点在 0.5 会任意拖向左侧。
- 影响：录制回放不忠实于原始操作，滑块终值与录制会话不同，后续几何/状态断言建立在不同状态上。
- 建议：按控件值域把 valueTo 映射到坐标；无值时明确失败或登记为近似回放，不静默任意拖动。
- 需裁定：是

### TST2-15 [中] aura_choice_dialog 未断言居中，阻塞模式也未断言 Future 未完成
- 位置：app/auradsp_app/test/aura_choice_dialog_test.dart:4；app/auradsp_app/test/aura_choice_dialog_test.dart:50；app/auradsp_app/test/aura_choice_dialog_test.dart:62
- 类别：测试缺口
- 证据：文件头把“居中弹出”列为硬要求，但用例没有几何断言；“不自动消失”只推进 2 秒 fake time；阻塞模式没有断言 Future 仍未完成、按钮仍可点。
- 影响：对话框位置漂移、阻塞语义退化为可穿透时，现有用例仍可通过。
- 建议：补中心点/对齐断言；阻塞用例用完成标志断言点击背景后 Future 未完成，再点按钮完成。
- 需裁定：否

### TST2-16 [中] backend_switch 大量源码字符串不变式可被注释/死代码满足
- 位置：app/auradsp_app/test/backend_switch_test.dart:21；app/auradsp_app/test/backend_switch_test.dart:111；app/auradsp_app/test/backend_switch_test.dart:205；app/auradsp_app/test/backend_switch_test.dart:223；app/auradsp_app/test/about_page_test.dart:32；app/auradsp_app/test/chain_true_order_test.dart:141；app/auradsp_app/test/config_and_presets_test.dart:1060；app/auradsp_app/test/config_and_presets_test.dart:2459；app/auradsp_app/test/device_scan_loading_test.dart:30；app/auradsp_app/test/comp_and_ddc_chain_test.dart:84；app/auradsp_app/test/installed_layout_tools_test.dart:30；app/auradsp_app/test/review_r7_r8_guards_test.dart:57；app/auradsp_app/test/round7_device_guard_test.dart:77；app/auradsp_app/test/plugin_limits_contract_test.dart:27；app/auradsp_app/test/nebula_style_regression_test.dart:51
- 类别：测试缺口
- 证据：用 `indexOf`、固定字符窗口、出现次数和截取函数体判断行为；注释、死代码或不可达分支中的字符串也能满足断言。`_read` 还依次尝试 `''`、`'../'`、`'../../'`，cwd 不同可能读到错误副本。
- 影响：后端切换顺序/守卫被改坏但字符串仍在时门禁假绿；反之无害重构也会误红。
- 建议：能行为化的断言改走 fake 端口/状态机；保留的源码守卫先剥注释并限定到真实函数体，路径定位失败即抛而不是多基准试读。
- 需裁定：否

### TST2-17 [中] 多个平台专属用例以 return/条件包裹真空通过而非显式 skip
- 位置：app/auradsp_app/test/channel_count_setting_test.dart:253；app/auradsp_app/test/chcap_mode_matrix_test.dart:76；app/auradsp_app/test/auto_effective_ch_test.dart:55；app/auradsp_app/test/autostart_ports_test.dart:108；app/auradsp_app/test/chain_spectrum_analyzer_test.dart:396；app/auradsp_app/test/mpris_provider_test.dart:95；app/auradsp_app/test/xdg_paths_test.dart:55；app/auradsp_app/test/plugin_compat_test.dart:76；app/auradsp_app/test/viz_watchdog_test.dart:67
- 类别：平台条件
- 证据：channel_count/chcap/auto_effective 在非 Windows 直接 return 或只跑恒真平台断言；autostart 的 Windows 断言体整个包在条件内，非 Windows 是零断言空测试；chain_spectrum 找不到 Windows DLL 就 return；mpris 无会话总线 return；xdg/plugin_compat/viz_watchdog 亦有同形 return。多数没有 `skip:`，也不在 runner `WINDOWS_ONLY` 中。
- 影响：Linux CI 把未执行的 Windows 能力矩阵、自动档 eff、自启注册表、LiveProg FFI、MPRIS 活体等计为通过，报告连 skip 痕迹都没有，覆盖失真。
- 建议：改显式 `skip:` 并写明平台理由，或登记进 runner `WINDOWS_ONLY` 明示 SKIP-PLATFORM；二选一保持口径一致。
- 需裁定：否

### TST2-18 [中] channel_count_setting 重复 clamp 断言可能读到旧发送记录
- 位置：app/auradsp_app/test/channel_count_setting_test.dart:85；app/auradsp_app/test/channel_count_setting_test.dart:90；app/auradsp_app/test/channel_count_setting_test.dart:96；app/auradsp_app/test/channel_count_setting_test.dart:106
- 类别：测试缺口
- 证据：多次 `setInt` 后用 `sentParamsForTesting.lastWhere(...)` 取最后一条；若后一次调用没有真正发送，仍可能取到前一次同值记录。
- 影响：clamp 后未下发或下发被去重吞掉时，断言仍可假绿。
- 建议：每次调用前记录发送列表长度，断言新增一条且值正确；或清空记录后再调用。
- 需裁定：否

### TST2-19 [中] debug_trace_geometry 的“只上报一次”只断言 isNotEmpty，shell 检查用 hits.last
- 位置：app/auradsp_app/test/debug_trace_geometry_test.dart:314；app/auradsp_app/test/debug_trace_geometry_test.dart:359；app/auradsp_app/test/debug_trace_geometry_test.dart:400
- 类别：测试缺口
- 证据：ParamSlider 用例标题称“只上报一次稳定 id”，断言只是 `expect(hits, isNotEmpty)`；shell 几何检查取 `hits.last`，没有记录点击前同 id 事件数。
- 影响：重复上报不会被发现；当前点击未产生新事件时，旧事件可冒充本次结果。
- 建议：断言事件数恰为 1 或点击前后增量恰为 1，并校验 id 与几何同源。
- 需裁定：否

### TST2-20 [中] recorded 回放合并连续点击且不断言参数/开关状态（当前已隔离）
- 位置：app/auradsp_app/test/generated/recorded_2026_12_07_test.dart:45；app/auradsp_app/test/generated/recorded_2026_12_07_test.dart:123；app/auradsp_app/test/generated/recorded_2026_12_07_test.dart:145；app/auradsp_app/test/generated/recorded_2026_12_07_test.dart:215
- 类别：契约一致性
- 证据：录制中连续点击 2/4 次的开关被合并为 1 次，净状态与录制相反；全程只断言几何与无异常，不断言参数值或开关状态。当前被 QUARANTINED，所以不是现行门禁假绿；容差未被放宽。
- 影响：未来解除隔离时，回放结论不可信：几何对了但状态轨迹已经不同。
- 建议：恢复路径中除受控重录外，生成器须保留点击次数或净状态，并补关键参数/开关状态断言；禁止以放宽容差恢复。
- 需裁定：是

### TST2-21 [中] plugin_probe_expand 未测文件头所述 64 KiB 预检扩容真根因

**【2026-12-13 已修复】** 扩容阶梯本体拆成 `probePluginWith(probe, h, path)`（探针函数作参，`probePluginPath` 成薄封装），测试可注入假引擎、按引擎契约回 buffer-too-small。新增 8 条行为用例：64 KiB 够用不重试 / 约 122 KiB 扩到 256 KiB 且 198 条完整 / 超 256 KiB 扩到 1 MiB / 恰好 4 MiB 上限成功 / 超上限 4 次后如实放弃 / host-crashed 原样透传不重试 / 畸形 JSON 降级为失败 / 非数组算零条展开；7 个变异（固定缓冲、上限缩小、起步改小、倍率改 2、非容量失败也重试、吞异常、非数组当失败）全红。列表态边界（空展开 / 畸形 / loadedId 不存在 / 前缀误匹配）上一批已补。修于 `2b2d825b`。

- 位置：app/auradsp_app/test/plugin_probe_expand_test.dart:1
- 类别：测试缺口
- 证据：文件头根因是 64 KiB 预检缓冲与按需扩容，但测试只测 PluginManager 展开状态，没有覆盖大 JSON、buffer-too-small、扩容上限或畸形/空展开结果；空展开、重复 id、loadedId 不存在、bundle 前缀误匹配等边界也未覆盖。
- 影响：预检扩容回归时，一包多插件仍可能不展开，而现有测试全绿。
- 建议：补 fake 引擎返回 buffer-too-small 后扩容成功的用例，以及超上限/畸形 JSON 的降级断言。
- 需裁定：否

### TST2-22 [中] pre_ready_param_queue 的 flush 只等 Duration.zero 且只断言 id 集合
- 位置：app/auradsp_app/test/pre_ready_param_queue_test.dart:34；app/auradsp_app/test/pre_ready_param_queue_test.dart:92；app/auradsp_app/test/pre_ready_param_queue_test.dart:97；app/auradsp_app/test/pre_ready_param_queue_test.dart:149
- 类别：并发与RT
- 证据：`flush()` 只 `Future.delayed(Duration.zero)`，ReceivePort 消息是否全部送达没有同步保证；断言只查 id 集合，不查最终值、顺序与重复发送。
- 影响：时序脆弱且补发值错误/重复补发可假绿。
- 建议：用可等待的 sink 完成信号或轮询至期望条数并设超时；断言 id→最终值映射与发送次数。
- 需裁定：否

### TST2-23 [中] l10n CJK 基线过期只 print 不判红，棘轮下调不被强制
- 位置：app/auradsp_app/test/l10n_cjk_guard_test.dart:41；app/auradsp_app/test/l10n_cjk_guard_test.dart:78
- 类别：契约一致性
- 证据：baseline 文件缺失时返回空表，无法解析的行静默跳过；实际计数低于基线时只 print 提示，不失败。文件头称基线“只允许变小”，但门禁不强制把已还清的债务写回基线。
- 影响：基线长期高于实际，后续新增硬编码中文可吃掉历史余量而不红，棘轮失效。
- 建议：过期基线判红并提示跑 `--baseline`；畸形行直接失败而不是跳过。
- 需裁定：否

### TST2-24 [中] visualizer paint bench 只对 CPU paint 平均值设门禁
- 位置：app/auradsp_app/test/visualizer_paint_bench_test.dart:87；app/auradsp_app/test/visualizer_paint_bench_test.dart:121；app/auradsp_app/test/visualizer_paint_bench_test.dart:226
- 类别：性能
- 证据：标题称 paint + raster bench，但只有 CPU recording 平均值有 33ms 上限；raster/readback 与 peak 只打印不设上限。atlas 等待最多约 1 秒后直接断言，shader 编译依赖单例状态。
- 影响：raster 成本或峰值帧回归只能靠人工看报告，门禁不会红；慢环境下 atlas 等待可能 flake。
- 建议：给 raster/combined 设宽松但明确的上限或趋势基线；atlas 等待改为带超时与诊断信息的等待。
- 需裁定：是

### TST2-25 [低] _ui_probe_self_test 有冗余恒真断言
- 位置：app/auradsp_app/test/_ui_probe_self_test.dart:193
- 类别：死代码与冗余
- 证据：`identical(model.visiblePage.value, AppPage.effects)` 对 enum 恒成立，前一行已经断言相等。
- 影响：无功能影响，只增加维护噪声。
- 建议：删除该断言。
- 需裁定：否

### TST2-26 [低] plugins_bundle_ui 临时目录未删除、AppModel 未 dispose，对齐断言过窄
- 位置：app/auradsp_app/test/plugins_bundle_ui_test.dart:59；app/auradsp_app/test/plugins_bundle_ui_test.dart:63；app/auradsp_app/test/plugins_bundle_ui_test.dart:102；app/auradsp_app/test/plugins_bundle_ui_test.dart:179
- 类别：死代码与冗余
- 证据：三处 `createTempSync` 后未见删除，AppModel 未 dispose；对齐断言只比名称左边缘，不能证明整个容器对齐。
- 影响：临时目录累积、状态串扰风险；容器右侧/内边距漂移不会被发现。
- 建议：统一 setUp/tearDown 清理；对齐断言补容器左右边缘或关键子控件矩形。
- 需裁定：否

### TST2-27 [低] chcap_mode_matrix 多个 AppModel 未 dispose
- 位置：app/auradsp_app/test/chcap_mode_matrix_test.dart:22；app/auradsp_app/test/chcap_mode_matrix_test.dart:126；app/auradsp_app/test/chcap_mode_matrix_test.dart:206；app/auradsp_app/test/chcap_mode_matrix_test.dart:277
- 类别：死代码与冗余
- 证据：多处直接 `AppModel(testing: true)` 后未见 dispose/addTearDown。
- 影响：若 testing model 持有 timer/listener，可能跨用例串扰；至少与其它文件的清理口径不一致。
- 建议：统一 addTearDown dispose，或在 helper 内注册清理。
- 需裁定：否


### TST2-28 [中] defaults_emit 生成模式只验 config 文件存在，presets/manifest 内容不验
- 位置：app/auradsp_app/test/defaults_emit_test.dart:49；app/auradsp_app/test/defaults_emit_test.dart:76；app/auradsp_app/test/defaults_emit_test.dart:90；app/auradsp_app/test/defaults_emit_test.dart:104
- 类别：契约一致性
- 证据：无环境变量且无标记文件时直接 return（普通 CI 契约跑的既定双重身份）；真正生成时唯一断言是 `config.default.json` 存在。`presets/` 为空、manifest `version` 解析失败为空串、`files` 清单与实际落盘不符都能过。打包侧只额外验 manifest.json 存在。
- 影响：默认层三件套缺件或版本为空要到用户机才暴露，打包门禁仍绿。
- 建议：生成模式下断言 presets 与资产目录逐一对账、manifest version 非空且等于 pubspec、files 清单与落盘一致；打包侧同步复验。
- 需裁定：否

### TST2-29 [中] chain_spectrum 两处 List 身份 != 是恒真断言
- 位置：app/auradsp_app/test/chain_spectrum_analyzer_test.dart:267；app/auradsp_app/test/chain_spectrum_analyzer_test.dart:287
- 类别：正确性
- 证据：`expect(resConv.gainsDb != resSpatial.gainsDb, isTrue)` 中 List 的 `!=` 是身份比较，两次 compute 返回不同 List 对象，即使逐值全等也恒真；287 行同形。
- 影响：卷积/DDC 联动频响判别实际未验，效果被整段摘掉也能过（LiveProg 处另有定量断言）。
- 建议：改逐点差值断言或 `isNot(equals(...))` 深比较，并写明预期频点变化。
- 需裁定：否

### TST2-30 [中] config_sparse_save 等价性电池 overlay 键位写错层，变体被静默丢弃
- 位置：app/auradsp_app/test/config_sparse_save_test.dart:125；app/auradsp_app/test/config_sparse_save_test.dart:132；app/auradsp_app/test/config_sparse_save_test.dart:141
- 类别：测试缺口
- 证据：`vizFps`、`customScriptDirs`、`vizFftSize`、`closeToTray` 写在顶层，而真实键位分别在 audio/paths/audio/ui 节内；`producible()` 经 fromJson 规范化后这些变体全部消失。文件上方注释刚警告过模式外键问题。
- 影响：声称的单节标量/列表与字符串/大杂烩覆盖面缩水，这几个键的稀疏往返从未被验。
- 建议：键位改到正确节内，并加“overlay 每个叶在 full 中确实生效”的前置断言。
- 需裁定：否

### TST2-31 [中] 多处跨进程契约期望值取自被测实现自身，常量漂移时测试跟随漂移
- 位置：app/auradsp_app/test/android_runtime_bridge_test.dart:18；app/auradsp_app/test/android_session_state_test.dart:27；app/auradsp_app/test/apo_mode_switch_gate_test.dart:44；app/auradsp_app/test/audio_modes_test.dart:84；app/auradsp_app/test/compressor_ui_contract_test.dart:24；app/auradsp_app/test/resource_unpacker_test.dart:15；app/auradsp_app/test/milkdrop_library_test.dart:279；app/auradsp_app/test/phase3_shaders_plugins_test.dart:483
- 类别：契约一致性
- 证据：mock 通道用生产常量建、超限用 `maxImportBytes + 1` 构造；session 载荷用生产 wireBytes/枚举常量构造又断言回同一常量；apo 目标值是 normalize 的返回值；audio_modes 多处期望是生产常量本身。
- 影响：通道名与原生侧不一致、HAL 枚举/载荷长度改错、normalize 映射改错时，测试与实现一起漂移全绿。
- 建议：跨进程/跨语言契约写死字面量（通道名、40 字节、枚举数值、目标 mode id），常量只许出现在被测侧。
- 需裁定：否

### TST2-32 [中] config sentinel 混入等于默认值的键，漏读不可见
- 位置：app/auradsp_app/test/config_and_presets_test.dart:107；app/auradsp_app/test/config_and_presets_test.dart:165；app/auradsp_app/test/config_and_presets_test.dart:168；app/auradsp_app/test/config_and_presets_test.dart:214
- 类别：测试缺口
- 证据：注释要求所有 sentinel 值不同于默认值，但 `androidCaptureUids: []`、`rootlessExclusiveNoticeSeen: false`、`perStyle: {}` 恰是默认值。fromJson 漏读时回落默认，toJson 输出仍与 sentinel 相等。
- 影响：这几个持久化键的漏读/漏写回归抓不到，与测试立项目标相悖。
- 建议：换成非默认值（非空 uid 列表、true、非空 perStyle）。
- 需裁定：否

### TST2-33 [中] chain_groups/dialog/bass 的 finder 与几何/对比度断言不闭合
- 位置：app/auradsp_app/test/chain_groups_test.dart:33；app/auradsp_app/test/chain_groups_test.dart:81；app/auradsp_app/test/dialog_layout_test.dart:163；app/auradsp_app/test/bass_shaping_test.dart:331；app/auradsp_app/test/bass_shaping_test.dart:363；app/auradsp_app/test/settings_input_format_test.dart:48；app/auradsp_app/test/settings_vaio_test.dart:38；app/auradsp_app/test/settings_paradigms_test.dart:151；app/auradsp_app/test/plugins_page_layout_test.dart:25；app/auradsp_app/test/milkdrop_preset_selection_test.dart:231
- 类别：测试缺口
- 证据：分类徽标与锁图标只 `findsWidgets`（≥1 即过）；dialog 只断言 left/top≥0 且宽高≤视口，不验 right/bottom；bass 对比度是拿 palette 常量在测试里自算 ratio，卡片实际渲染颜色未查；l10n 只查 containsKey，空串/placeholder 类型错误都过。
- 影响：徽标缺失、对话框右/下溢出、主题配色用错、译文为空均可假绿。
- 建议：徽标/锁改确切计数或按行 descendant；dialog 补 right/bottom；对比度从渲染结果取色；l10n 查非空与 placeholder 元数据。
- 需裁定：否

### TST2-34 [中] atlas/apo/GR 显示靠固定 sleep 猜异步完成
- 位置：app/auradsp_app/test/atlas_release_test.dart:38；app/auradsp_app/test/apo_mode_switch_gate_test.dart:29；app/auradsp_app/test/comp_gr_display_test.dart:58；app/auradsp_app/test/comp_gr_display_test.dart:69；app/auradsp_app/test/plugin_manager_test.dart:161；app/auradsp_app/test/plugin_manager_test.dart:642；app/auradsp_app/test/plugin_editor_actions_test.dart:49
- 类别：并发与RT
- 证据：atlas 在飞释放后固定等 600ms 再断言为空，解码慢于 600ms 时代次守卫坏了也还没回填；apo settle 是轮询等待而非完成信号；GR 显示靠 pump 120ms 猜节拍。atlas 还用单例共享状态、靠手工 release 收尾。
- 影响：时序型回归在慢机/快机上结论相反，失败时单例污染后续用例。
- 建议：暴露可等待的完成信号后 await；atlas 用例间强制复位单例并 addTearDown。
- 需裁定：否

### TST2-35 [中] android_capture Fake 计数混同且含不可能状态组合
- 位置：app/auradsp_app/test/android_capture_test.dart:49；app/auradsp_app/test/android_capture_test.dart:278；app/auradsp_app/test/android_capture_test.dart:336
- 类别：测试缺口
- 证据：`canExclusive()` 与 `exclusiveOutput()` 共用 `canExclusiveCalls` 计数，断言分不清生产代码调了哪个；`status()` 恒回 idle 未被行为覆盖；一处用例在独占不可用前提下直接 push exclusive:true 状态，测的是生产中到不了的组合。
- 影响：独占前置检查被换方法、状态跟随与启动门控脱节时测试无感。
- 建议：两方法分开计数并断言具体方法；不可能场景改为先成功启动再 push 状态变化。
- 需裁定：否

### TST2-36 [低] 多个大文件 AppModel 未 dispose 且共享沙箱配置有顺序依赖
- 位置：app/auradsp_app/test/config_and_presets_test.dart:251；app/auradsp_app/test/config_and_presets_test.dart:465；app/auradsp_app/test/chain_spectrum_analyzer_test.dart:251；app/auradsp_app/test/device_reconcile_test.dart:1；app/auradsp_app/test/milkdrop_builtins_test.dart:82；app/auradsp_app/test/plugin_manager_test.dart:106；app/auradsp_app/test/param_schema_test.dart:199；app/auradsp_app/test/visualizer_per_style_test.dart:1；app/auradsp_app/test/viz_source_governance_test.dart:44；app/auradsp_app/test/lyrics_subsystem_test.dart:196；app/auradsp_app/test/head_tracker_test.dart:123
- 类别：死代码与冗余
- 证据：config_and_presets 约 108 处 `AppModel(testing: true)` 仅 2 处 dispose；构造仍读 ConfigManager 已存配置，先行用例 save 会污染默认值；固定名临时文件与沙箱根 config/session 覆写、清理多处 catch 吞错，残留可让下轮靠旧文件通过。
- 影响：结论依赖执行顺序与上轮残留，单独跑/重排/并行时可能假绿或假红。
- 建议：统一 addTearDown dispose；每文件 setUp 钉独立 baseDirOverride；临时文件用唯一目录；清理失败要判红。
- 需裁定：否

### TST2-37 [低] 若干数值/计数断言过宽（存疑，收紧目标需裁定）

**【2026-12-13 复核】仍存疑**：宽松断言原样未动。收紧目标值需 owner 给出。取证见 `verify-doubtful-25-2026-12-13.md`。

- 位置：app/auradsp_app/test/cava_feature_engine_test.dart:35；app/auradsp_app/test/chain_spectrum_analyzer_test.dart:47；app/auradsp_app/test/debug_trace_test.dart:25；app/auradsp_app/test/android_root_param_route_test.dart:97；app/auradsp_app/test/about_page_test.dart:75
- 类别：测试缺口
- 证据：CAVA 平坦比容差 ±33%；默认直通只要求每点 |g|<0.5dB、EQ 只要求 maxGain>4 不查峰位；debug 只查 any 存在与计数≥1；root 回放只查总数>20 且含 2 个 id；图标表只查 ≥5 而非与分类数相等。
- 影响：幅度/峰位/回放完整性回归可在容差内溜过。
- 建议：按物理预期收紧并写死峰位、回放 id 全集、图标数==分类数；收紧目标值需 owner 裁定。
- 需裁定：是

### TST2-38 [高] param_contract 静态链解析是宽口径存在性检查，不可达分支也可满足
- 位置：app/auradsp_app/test/param_contract_test.dart:410；app/auradsp_app/test/param_contract_test.dart:415；app/auradsp_app/test/param_contract_test.dart:474；app/auradsp_app/test/param_contract_test.dart:548
- 类别：测试缺口
- 证据：注释自承 `_chainIds` 第 2/3 层是宽口径，只做存在性断言；`_stripComments` 用正则剥注释会误伤字符串内的 `//`/`/*`，括号配对不识别字符串/注释，同名方法后写覆盖先写，setter 正则取到块尾。不可达分支、死代码或同名旧方法中的 id 都可能满足链检查。
- 影响：setter 实际不再下发引擎参数但 id 字样仍在可达文本中时，Part B 可假绿；反之字符串含括号/注释形态变化会假红。
- 建议：保留宽口径作召回层，同时对关键 setter 增加运行时发送记录断言；解析器至少识别字符串与注释后再做括号配对，同名方法冲突直接报错。
- 需裁定：否

### TST2-39 [中] preset_defaults 展平比较会吞空 Map 与嵌套列表细节，工厂非 comp 值只验键集
- 位置：app/auradsp_app/test/preset_defaults_contract_test.dart:154；app/auradsp_app/test/preset_defaults_contract_test.dart:251；app/auradsp_app/test/preset_defaults_contract_test.dart:302
- 类别：测试缺口
- 证据：`_flatten` 遇到空 Map 不产生叶键，空节增删不可见；列表内嵌 Map 只比长度描述；每个出厂预设只与 defaults 比键集，除 comp 与少数指定项外，其余段的值漂移不验。
- 影响：出厂预设非 comp 参数被改错、空节结构变化时契约仍绿。
- 建议：展平保留空 Map 哨兵并深比列表元素；工厂预设增加关键段值契约或与生成器 extra 覆盖表对账。
- 需裁定：否

### TST2-40 [中] zz_gen_factory_presets 的 extra 覆盖在剪枝之后应用，可复活孤儿键
- 位置：app/auradsp_app/test/zz_gen_factory_presets.dart:34；app/auradsp_app/test/zz_gen_factory_presets.dart:538；app/auradsp_app/test/zz_gen_factory_presets.dart:543
- 类别：契约一致性
- 证据：`_pruneToBaseline` 先剪掉 existing 的孤儿键，随后 `factory.extra` 深合并进 merged 且不再剪枝；extra 写错键名或带入已删除键时生成物直接含孤儿键，只能靠事后契约测试抓。生成器本身不在 runner 门禁内，写资产后只断言文件集合。
- 影响：生成步骤 rc=0 但产物不合法，若漏跑契约测试就可能把坏预设带进打包。
- 建议：extra 合并后再次剪枝并对剪掉的键 fail；生成后自检每个预设键集等于基线。
- 需裁定：否

### TST2-41 [中] mpris 活体测试清理不在 finally，失败时泄漏总线名与 provider
- 位置：app/auradsp_app/test/mpris_provider_test.dart:95；app/auradsp_app/test/mpris_provider_test.dart:182
- 类别：错误处理
- 证据：无会话总线时 return 计为通过（见 TST2-17）；有总线时注册固定名 `org.mpris.MediaPlayer2.fakeplayer`，清理 `sub.cancel/provider.dispose/server.close` 在用例末尾顺序执行，任一断言失败都不执行。初始 position 还断言恰为 42 秒，外推时序下可能 flake。
- 影响：失败重试可能因名字占用/残留 provider 连环失败；本地桌面会话被假播放器污染。
- 建议：清理放 addTearDown/finally；名字加唯一后缀；初始位置断言改区间。
- 需裁定：否

### TST2-42 [中] layering_guard 只查相对 ui 路径，package: 形式可绕过
- 位置：app/auradsp_app/test/layering_guard_test.dart:23；app/auradsp_app/test/layering_guard_test.dart:40；app/auradsp_app/test/layering_guard_test.dart:52
- 类别：契约一致性
- 证据：engine/core 守卫只匹配 `features/` 与 `'../ui/'`，`package:auradsp_app/ui/...` 不命中；只看以 import/export 开头的行，条件导入的续行 URI 也漏检。
- 影响：分层倒挂可用 package 导入形式绕过门禁。
- 建议：按解析后的 URI 段判断层级，同时覆盖相对与 package 形式及条件导入续行。
- 需裁定：否

### TST2-43 [高] EQ 预设重映射与工作率测试在测试内复刻被测算法
- 位置：app/auradsp_app/test/eq_preset_curve_test.dart:15；app/auradsp_app/test/eq_working_rate_test.dart:18；app/auradsp_app/test/eq_working_rate_test.dart:68
- 类别：测试缺口
- 证据：`remap()` 是测试内重写的最近邻重映射，全文件从不调用生产 applyEqCurve/预设应用路径；`eqAxisFor` 是 `_pushEqCurve` 频率轴的本地副本，探针上限在测试内做 math.min 组合，不穿透真实下发路径。与 TST2-02 的 eq_response 副本同根因。
- 影响：C4/A-06 已定罪缺陷的回归门只钉住测试副本，生产退回按下标灌增益或按设备率生成曲线仍全绿。
- 建议：改为穿透生产入口：预设 snapshot/apply 后断言 eqGains；经 AppModel 下发后断言 sentStrParamsForTesting 中 eq.curve 内容；删除本地副本。
- 需裁定：否

### TST2-44 [高] 多处恒真/自证式用例断言测试自己构造的逻辑
- 位置：app/auradsp_app/test/editor_engine_enhancements_test.dart:37；app/auradsp_app/test/liveprog_editor_fixes_test.dart:549；app/auradsp_app/test/mc_channel_levels_test.dart:119；app/auradsp_app/test/effects_acoustic_fixes_test.dart:10；app/auradsp_app/test/spectrum_rendering_test.dart:11；app/auradsp_app/test/phase3_shaders_plugins_test.dart:54
- 类别：测试缺口
- 证据：editor 用例在 Builder 里手写 isDirty/runningOld 拼接后断言拼出的文本，真实组件未泵入；liveprog_editor 标题称验行号 Y 坐标，实际只断言算术恒等式；mc 末组在测试内展开再断言等于自身；effects 首条只验 Dart round/toInt 语义；spectrum 柱宽是测试内自抄公式的恒真式；phase3 有枚举 contains、非空类型 isNotNull 等构造恒真断言，dispatcher 全回落同一 fallback 也绿。
- 影响：这些用例对被测行为零约束力，却在覆盖清单上占位，易误判已覆盖。
- 建议：分别改为泵真实组件、读 gutter 几何、调用生产裁剪/格式化/painter 类型断言；无生产入口可达的删除并登记缺口。
- 需裁定：否

### TST2-45 [高] shell 惰性页断言被 offstage 掩盖，急切实例化测不出来
- 位置：app/auradsp_app/test/shell_lazy_pages_test.dart:40；app/auradsp_app/test/shell_lazy_pages_test.dart:67
- 类别：测试缺口
- 证据：启动后对五页用默认 `find.byType`（skipOffstage:true）断言 findsNothing；生产外壳是 IndexedStack，非当前页即使已实例化也处于 offstage，finder 照样找不到。仅 Visualizer 一处用了 skipOffstage:false。保活断言比 widget identical，不等于 State 未重建。
- 影响：该文件唯一使命（守启动峰值内存/CPU 的惰性实例化）对五页中的四页无判别力。
- 建议：五页全部改 skipOffstage:false；保活断言改比 tester.state identical。
- 需裁定：否

### TST2-46 [中] engine_session_port 只测 Null 实现与测试内 Fake，无真实实现受测
- 位置：app/auradsp_app/test/engine_session_port_test.dart:13；app/auradsp_app/test/engine_session_port_test.dart:72
- 类别：测试缺口
- 证据：`_FakeSession` 在测试内实现全部语义，用例断言的正是 Fake 自己的行为；生产实现仅 NullEngineSession。文件头标注先测后写，但现状对未来实现零约束。
- 影响：端口契约看似已钉，真实实现落地时无门可守，Fake 语义可能被误当契约。
- 建议：真实实现落地时改为参数化契约套件对每个实现跑；在此之前文件头明示仅 Null+Fake 自证。
- 需裁定：是

### TST2-47 [中] 禁用态点击 warnIfMissed:false，finder 落空也判未触发；编译用例手工模拟完成
- 位置：app/auradsp_app/test/liveprog_components_test.dart:255；app/auradsp_app/test/liveprog_components_test.dart:397；app/auradsp_app/test/liveprog_ide_integration_test.dart:372
- 类别：测试缺口
- 证据：四处 warnIfMissed:false 点击后断言回调未触发，按钮移位/被遮挡/finder 失效时点击为空操作也通过。IDE 编译用例点击后手工 `model.lpStatus = 1` 模拟完成，Compile 按钮即使无接线也绿。
- 影响：工具栏互锁与编译接线回归门可假绿。
- 建议：点击前 ensureVisible 并断言命中点在按钮矩形内，或断言 onPressed==null；编译用例先断言下发记录出现编译命令再注入状态。
- 需裁定：否

### TST2-48 [中] 枚举下拉与错误高亮只验存在/字段，不验下发与渲染
- 位置：app/auradsp_app/test/editor_engine_enhancements_test.dart:76；app/auradsp_app/test/eel_editor_test.dart:291
- 类别：测试缺口
- 证据：下拉用例标题称精确下发整型，实际只断言存在 DropdownButton 与文本，从不展开选择、不读参数值；错误行用例标题称红色背景与波浪线，实际只断言 errorLines 集合，不读 buildTextSpan 样式。
- 影响：下发值错误、高亮渲染失效均不红。
- 建议：补选择动作与参数断言、补 span 背景/波浪线断言，或删除弱化重复并指向强用例。
- 需裁定：否

### TST2-49 [中] EQ 旁路/滤波切换只断言有 eq.curve 下发，不验曲线内容
- 位置：app/auradsp_app/test/eq_spectrum_test.dart:367
- 类别：测试缺口
- 证据：三处断言均为 `any((e) => e['id'] == 'eq.curve')`，不查值；等待为固定 80ms 对 50ms 节流。
- 影响：旁路曲线未压平、编码前缀错误、发旧曲线全部通过；负载下还可能假红。
- 建议：断言最后一条 eq.curve 的前缀与数值；等待改条件轮询带超时。
- 需裁定：否

### TST2-50 [中] fold51 对称输入测不出声道错位，固定临时文件名可串扰
- 位置：app/auradsp_app/test/fold51_test.dart:43；app/auradsp_app/test/fold51_test.dart:50
- 类别：测试缺口
- 证据：5.1 六声道全取同值、quad 对称取值，C/LS/RS 互换与左右镜像在期望值上不可见；容差 0.002 约为 16-bit 量化步长的 65 倍；临时文件名为固定名写系统 temp 且不清理。
- 影响：声道映射回归在此文件基本无检出率；并行跑可互相覆盖。
- 建议：每声道取互异值逐项解系数；容差收至量化量级；临时文件用唯一目录并清理。
- 需裁定：否

### TST2-51 [中] lyrics/slider/head_tracker/error_sink 固定 sleep 加弱断言
- 位置：app/auradsp_app/test/lyrics_subsystem_test.dart:275；app/auradsp_app/test/liveprog_slider_realtime_sync_test.dart:161；app/auradsp_app/test/head_tracker_test.dart:8；app/auradsp_app/test/error_sink_test.dart:26
- 类别：并发与RT
- 证据：lyrics 真实等待 1.1–1.3s 后仅断言 activeLineIndex≥1，跳到末行也过；slider 节流等 50ms 后只断言发送计数变大，不验末值；head_tracker 的 _until 超时静默 return 且多处无终断言；error_sink 写真实共享 TEMP 日志并固定等 260ms。
- 影响：假绿与假红并存，CI 竞争下易被放宽腐蚀。
- 建议：等待改条件轮询加超时判红；下界改精确行号/末值；_until 超时抛错；error_sink 注入临时日志路径。
- 需裁定：否

### TST2-52 [中] Android 钉死态生产接线断言是恒真式
- 位置：app/auradsp_app/test/settings_android_mode_test.dart:164；app/auradsp_app/test/settings_android_mode_test.dart:291；app/auradsp_app/test/settings_android_mode_test.dart:66
- 类别：测试缺口
- 证据：卡片测试直接传 pinned:true/false 绕过生产判据；所谓接线测试只断言宿主 isAndroid==false，不读生产传参。生产写成 pinned:!isAndroid 或写死 true 都绿。点经典后只断言 audioMode!='rootless'，落到任意错误模式也过。
- 影响：Android 采样率/声道钉死可在真机失效而 CI 全绿。
- 建议：源码审计传参表达式或给判据留可注入接缝并断言两态；模式断言改精确值。
- 需裁定：否

### TST2-53 [中] 插件缓存 bundle 测试只验落盘不验读回，且在 Linux 污染 cwd
- 位置：app/auradsp_app/test/plugin_cache_bundles_test.dart:31；app/auradsp_app/test/plugin_cache_bundles_test.dart:48
- 类别：测试缺口
- 证据：文件头称钉住缓存往返不丢包内条目，用例只 saveCache 后读 JSON，从未新建 manager loadCache 回读。setUp 对字面量 Windows 路径建文件，Linux 下在 cwd 建同名字面量文件且不清理；建文件失败被 catch 吞掉。
- 影响：读盘侧去重回归测不到；工作区被测试产物污染。
- 建议：补 save→新 manager→loadCache 全往返；占位文件建在 tempDir 内。
- 需裁定：否

### TST2-54 [中] param_schema 的 100% 往返从不回读，写成空操作也通过
- 位置：app/auradsp_app/test/param_schema_test.dart:199
- 类别：测试缺口
- 证据：只断言 spec.read 非空、spec.write(defaultValue) 不抛错；从不写非默认值、从不回读比对。新模型本就处于默认态。
- 影响：标题宣称的往返覆盖不存在，与 Part A 真闭环重复计数。
- 建议：写探针值→回读相等→还原，或删除并明确由 Part A 覆盖。
- 需裁定：否

### TST2-55 [中] viz 帧布局与频带表只验内部不变量，不验与 C 侧一致性
- 位置：app/auradsp_app/test/viz_frame_layout_test.dart:11；app/auradsp_app/test/viz_bands_test.dart:18
- 类别：契约一致性
- 证据：VizFrame 文件头称与 C 头逐位一致，实际只断言总大小 1600，字段重排/等宽互换而总长不变时全绿。VizBands 用例名称与引擎 kBandEdges 一致，实际只查 Dart 侧首尾与单调性；`expect(bars, 72)` 是对本地常量的恒真断言。
- 影响：ABI/频带表漂移正是电平有值频谱全空类隐性故障，现有断言拦不住。
- 建议：逐字段写哨兵值后按 C 偏移读字节比对；频带钉死 33 个边界字面量。
- 需裁定：否

### TST2-56 [中] painter 守卫只扫每文件第一个 paint，两个生产 paint 从未被扫
- 位置：app/auradsp_app/test/visualizer_painter_guard_test.dart:87；app/auradsp_app/test/visualizer_painter_guard_test.dart:116
- 类别：测试缺口
- 证据：`_paintBody` 用 firstMatch 只取第一个 paint；style_tornado 的 backdrop paint 与 style_fluid 的多参 paint 签名不匹配正则，均未被扫。helper 方法内构造 Paint/Path 也不在扫描面，token 为精确子串可绕。
- 影响：paint 内不得构造原生对象的硬约束对两条实际绘制路径无覆盖。
- 建议：allMatches 逐个 paint 体扫描并放宽签名正则，或明确登记豁免清单。
- 需裁定：否

### TST2-57 [低] 覆盖面与标题不符的弱断言成簇（合并）
- 位置：app/auradsp_app/test/live_spectrum_gate_test.dart:26；app/auradsp_app/test/l10n_stage_labels_test.dart:43；app/auradsp_app/test/eel_manual_test.dart:13；app/auradsp_app/test/equalizer_apo_converter_test.dart:80；app/auradsp_app/test/milkdrop_builtin_dir_test.dart:34；app/auradsp_app/test/eq_grid_samplerate_test.dart:72；app/auradsp_app/test/tokens_parity_test.dart:35；app/auradsp_app/test/wave_source_test.dart:26；app/auradsp_app/test/visualizer_refactor_test.dart:539；app/auradsp_app/test/wheel_gate_test.dart:17
- 类别：测试缺口
- 证据：liveSpectrum 只验两路信号、五路无断言；stage 标签只验首键互异；eel_manual 条目数只要求≥80、搜索只要求非空；APO 生成器只断言函数名子串；milkdrop fallback 从未胜出且 fake 路径分隔符与 Windows 真实契约可能漂移；eq_grid 只查 >Nyquist 不查等号；tokens 手写清单漏 entrance 与 typography 六档；wave 方波只验幅值恒定、直流也绿；backdrop 零错误绘制无 expect 且不光栅化；wheel_gate 是测试内复制组装。
- 影响：单项危害低，合起来是标题承诺大于实际断言的系统性落差。
- 建议：逐项补齐信号枚举、逐键互异、精确计数与结果集、系数数值、fallback 胜出、>=判据、令牌双向差集、符号翻转、光栅化断言、真实组装。
- 需裁定：否

### TST2-58 [低] 覆盖度下限棘轮过松且多处负断言代替精确值
- 位置：app/auradsp_app/test/param_schema_test.dart:18；app/auradsp_app/test/phase3_shaders_plugins_test.dart:157；app/auradsp_app/test/milkdrop_builtins_test.dart:94；app/auradsp_app/test/projectm_native_bridge_test.dart:66；app/auradsp_app/test/ui_engine_error_i18n_test.dart:43；app/auradsp_app/test/path_memory_test.dart:55；app/auradsp_app/test/plugin_scan_dirs_test.dart:33；app/auradsp_app/test/milkdrop_library_test.dart:200；app/auradsp_app/test/milkdrop_preset_selection_test.dart:1066
- 类别：测试缺口
- 证据：多处只设下限（sections≥23、内置预设≥3、assets≥87 等），删减到下限之上不红；projectM 迟到成功只断言 currentPreset!=A；i18n 只测 zh/en 且只断言译文≠原文长度>3；PathMemory 不重复写盘靠 mtime 相等；collation 只验 isNot(0) 不验方向；isolate 可发送性用空载荷验证；Fake 桥自带被测语义。
- 影响：功能悄悄减少或动错方向时门禁不响。
- 建议：能精确的改精确计数/集合/期望值；下限仅作解析失败哨兵并注明；Fake 只记录回放原始结果。
- 需裁定：否

## 覆盖清单

- 范围总量：`app/auradsp_app/test/` 共 171 个文件，其中 Dart 169 个、合计 41,314 行；非 Dart 2 个（`test/goldens/tornado_fixed_time.png`、`test/l10n_cjk_baseline.txt`）。`tools/bin/run_dart_tests.py` 407 行。
- 全文通读：runner 407 行；owner 近期改动 11 个测试文件共 2,772 行（`_ui_probe.dart`、`_ui_probe_self_test.dart`、`aura_choice_dialog_test.dart`、`backend_switch_test.dart`、`channel_count_setting_test.dart`、`chcap_mode_matrix_test.dart`、`debug_trace_geometry_test.dart`、`generated/recorded_2026_12_07_test.dart`、`plugin_probe_expand_test.dart`、`plugins_bundle_ui_test.dart`、`pre_ready_param_queue_test.dart`）；另全文通读 8 个文件共 3,779 行（`eq_response_ui_test.dart`、`l10n_cjk_guard_test.dart`、`visualizer_paint_bench_test.dart`、`param_contract_test.dart`、`fixtures/param_defaults_contract.g.dart`、`preset_defaults_contract_test.dart`、`mpris_provider_test.dart`、`zz_gen_factory_presets.dart`）。Dart 全文通读合计 19 个文件、6,551 行，外加 runner 407 行。
- 假绿面审：其余 150 个 Dart 文件逐个打开审断言强度、finder、容差、skip/平台 return、异步等待、mock/fake 契约、源码字符串断言、状态污染与基线棘轮；分区审查之间有重叠覆盖，问题已去重合并。
- 非 Dart 文件：golden PNG 只核实消费方 `matchesGoldenFile` 且无自定义 comparator 放宽容差，未审图像内容本身；l10n baseline 随守卫测试一并核对，发现 `lib/ui` 条目永不生效（TST2-03）。
- 跳过项及理由：无文件跳过。未运行任何测试（只读审查；且 `zz_gen_factory_presets.dart` 运行即写资产、MPRIS 活体需会话总线）。fixture 的 238 个默认值未逐行与引擎源码对账，只审结构与行数哨兵机制；`recorded_2026_12_07` 容差未放宽、仍 QUARANTINED，未建议放宽；`reverb_presets.json` 基准未动。
- 问题计数：高 7 / 中 44 / 低 7，共 58 条。
