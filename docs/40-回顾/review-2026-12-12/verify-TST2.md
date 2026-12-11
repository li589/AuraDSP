# TST2 逐项复查（阶段二）

- 输入：`TST2.md` 58 条；复查时仓库 HEAD `1df27390`（登记 `f40a7451`，所引位置均仍命中）。
- 方法：对抗式复查——假设误报，打开所引源码与上下文，查 runner/CI 接线、被测代码、其它测试/smoke 是否已中和；反证不成立才确认。
- 重定级口径（用户影响）：高=运行时崩/UAF/数据错/安全/发行物损坏或必崩；中=特定条件运行时错误、门禁假绿、明显维护陷阱；低=卫生/工具小瑕疵。**本分区全部为测试/runner 问题，无一条能证明对应产品缺陷必发且无其它防线，故原 7 条「高」全部降为中/低，无高。**

| ID | 结论 | 新定级 | 需裁定 | 工作量 | 测试接缝 | 一句理由 |
|---|---|---|---|---|---|---|
| TST2-01 | 确认 | 中 | 否 | S | 现有可钉 | Part D 仅比三文件行数、默认值对旧 fixture 对账，同行改默认/范围不增删行即绕过（`param_contract_test.dart:931`），CI 无再生对账中和。 |
| TST2-02 | 确认 | 中 | 否 | M | 需新建 | 四条探针用例库缺失即 skip（`eq_response_ui_test.dart:61`），旁路用例测试内重写三元式自证、未驱动 painter（`:135`，生产 `interactive_eq.dart:1210`）。 |
| TST2-03 | 确认 | 低 | 否 | S | 现有可钉 | 标题称 features+ui、实现只扫 `lib/features`（`l10n_cjk_guard_test.dart:56,61`），基线 `lib/ui/widgets.dart 2` 永不生效，仅 i18n 卫生门禁漏面。 |
| TST2-04 | 确认 | 低 | 否 | S | 现有可钉 | `env_shape` OR 累积使混合形态记 FAIL-ENV（`run_dart_tests.py:359`），但退出码 2 在 CI 仍判红，只是分类误导。 |
| TST2-05 | 确认 | 中 | 否 | S | 现有可钉 | 过滤后被隔离/平台跳过移除时零执行仍打印 ALL PASSED 返回 0（`run_dart_tests.py:401`），可被脚本误读为通过。 |
| TST2-06 | 确认 | 低 | 否 | S | 现有可钉 | 三清单手写且无存在性/@TestOn 校验（`run_dart_tests.py:53,93`）；当前路径全存在、唯一 @TestOn 已登记，只是未来漂移陷阱。 |
| TST2-07 | 确认 | 低 | 否 | S | 现有可钉 | `ANDROID_ONLY` 不含 `android_session_state_test.dart`（`run_dart_tests.py:93`），但全量 runner 仍跑它，仅 `--android` 子集漏检。 |
| TST2-08 | 确认 | 低 | 否 | S | 现有可钉 | 只留尾部 400 行且裸子串判 DNC（`run_dart_tests.py:129,144`），误判只互换分类、退出码仍非零。 |
| TST2-09 | 确认 | 中 | 是 | M | 现有可钉 | 所有失败统一重试两次、一次通过即 PASS-RETRY 不判红（`run_dart_tests.py:349`），时序型产品缺陷可被掩盖，属门禁强度取舍。 |
| TST2-10 | 确认 | 低 | 否 | M | 需新建 | 超时只 kill 直接子进程（`run_dart_tests.py:258`），但 1800s 上限使触发极罕见。 |
| TST2-11 | 确认 | 低 | 否 | S | 现有可钉 | `pumpAuraApp` 对外部传入 model 也注册 dispose（`_ui_probe.dart:51`）；当前无调用方传 model，潜伏 API 陷阱。 |
| TST2-12 | 确认 | 低 | 否 | S | 现有可钉 | 关闭设置盲点 `(2,2)`（`_ui_probe.dart:137`），但随后断言 SettingsPage 消失，误触响亮失败非假绿。 |
| TST2-13 | 确认 | 低 | 否 | S | 现有可钉 | 非 `px` 一律按 rel（`_ui_probe.dart:209`）；负/NaN 使断言必失败，仅拼写错误悄悄换口径。 |
| TST2-14 | 确认 | 中 | 是 | M | 需新建 | 注释称按值域反推、实现只按方向拖 0.9/0.1（`_ui_probe.dart:253,279`），回放终值与录制不符。 |
| TST2-15 | 确认 | 低 | 否 | S | 现有可钉 | 居中无几何断言、阻塞未断言 Future 未完成（`aura_choice_dialog_test.dart:4,59`），居中靠 AlertDialog 默认。 |
| TST2-16 | 确认 | 中 | 否 | L | 需新建 | backend Part B 靠 indexOf/窗口/计数判行为（`backend_switch_test.dart:114,145`），注释/死代码可满足；Part A 只中和 runHandover 本体。 |
| TST2-17 | 确认 | 中 | 否 | M | 现有可钉 | 多文件非目标平台 return/恒真、无 `skip:`（`channel_count_setting_test.dart:253`、`autostart_ports_test.dart:106`、`mpris_provider_test.dart:95`），Linux 计通过无痕迹。 |
| TST2-18 | 确认 | 低 | 否 | S | 现有可钉 | 重复 clamp 用 `lastWhere` 可取旧记录（`channel_count_setting_test.dart:85,90`），但状态断言与首次发送已证明钳制。 |
| TST2-19 | 确认 | 低 | 否 | S | 现有可钉 | 「只上报一次」仅断言 isNotEmpty、shell 取 hits.last（`debug_trace_geometry_test.dart:314,359`），调试轨迹弱断言。 |
| TST2-20 | 确认 | 低 | 是 | M | 需新建 | 连续点击合并且只断言几何（`recorded_2026_12_07_test.dart:44,144`），但已 QUARANTINED（`run_dart_tests.py:86`），非现行假绿。 |
| TST2-21 | 确认 | 中 | 否 | M | 需新建 | 扩容逻辑（`lib/engine/audio_isolate.dart:130`）无行为用例，smoke 仅静态查字样（`smoke_plugin_probe_api.py:151`）。 |
| TST2-22 | 确认 | 中 | 否 | S | 现有可钉 | `flush()` 仅 Duration.zero 且只断言 id 集合（`pre_ready_param_queue_test.dart:34,99`），最终值错/重复不可见。 |
| TST2-23 | 确认 | 中 | 否 | S | 现有可钉 | 基线过期只 print 不判红（`l10n_cjk_guard_test.dart:77`），历史余量可被新增硬编码吃掉。 |
| TST2-24 | 确认 | 低 | 是 | M | 现有可钉 | 唯一性能门禁 CPU 平均 <33ms（`visualizer_paint_bench_test.dart:230`），raster/peak 只进报告且注释自承诊断路径。 |
| TST2-25 | 确认 | 低 | 否 | S | 现有可钉 | enum identical 恒真且与前行重复（`_ui_probe_self_test.dart:193`）。 |
| TST2-26 | 确认 | 低 | 否 | S | 现有可钉 | 临时目录未删、model 未 dispose（`plugins_bundle_ui_test.dart:59`），对齐只比左边缘与文件头定义一致。 |
| TST2-27 | 确认 | 低 | 否 | S | 现有可钉 | 多处 AppModel 无 dispose（`chcap_mode_matrix_test.dart:22`），testing 模式跳过 isolate/看门狗，仅口径不一致。 |
| TST2-28 | 确认 | 中 | 否 | S | 现有可钉 | 生成模式唯一断言 config 存在（`defaults_emit_test.dart:105`），打包侧只验 manifest 存在（`installer/packkit/defaults.py:66`），presets 空/version 空可出厂。 |
| TST2-29 | 确认 | 中 | 否 | S | 现有可钉 | 两处 List `!=` 身份比较恒真（`chain_spectrum_analyzer_test.dart:267,287`），卷积联动实际未验。 |
| TST2-30 | 确认 | 低 | 否 | S | 现有可钉 | 四键写顶层、真实键位在节内（`config_sparse_save_test.dart:127`、`lib/core/config.dart:264`），变体被静默丢弃。 |
| TST2-31 | 误报 | 低 | 否 | S | 现有可钉 | 跨进程项已被 smoke 字面量对冲：通道名/上限双侧钉死（`smoke_android_runtime_base.py:78,95`）、HAL 40B/枚举有 C++ 断言（`smoke_android_hal_contract.py:974`），余项为进程内常量。 |
| TST2-32 | 确认 | 低 | 否 | S | 现有可钉 | sentinel 三键恰为默认值（`config_and_presets_test.dart:161`），漏读回落默认不可见。 |
| TST2-33 | 确认 | 低 | 否 | M | 现有可钉 | 徽标只 findsWidgets、dialog 不验 right/bottom、对比度自算、l10n 只查 containsKey（`chain_groups_test.dart:33`、`dialog_layout_test.dart:163`、`bass_shaping_test.dart:363`）。 |
| TST2-34 | 确认 | 低 | 否 | M | 需新建 | atlas 固定等 600ms、插件轮询猜节拍（`atlas_release_test.dart:41`、`plugin_manager_test.dart:174`），慢机结论可反转。 |
| TST2-35 | 确认 | 低 | 否 | S | 现有可钉 | Fake 两方法共用计数（`android_capture_test.dart:49`），生产只调 exclusiveOutput，含不可能组合（`:336`）。 |
| TST2-36 | 确认 | 低 | 否 | M | 现有可钉 | 约 108 处 AppModel 仅 2 处 dispose、构造读共享沙箱配置（`lib/core/state.dart:1845`），顺序/残留依赖。 |
| TST2-37 | 存疑 | 低 | 是 | M | 现有可钉 | 容差确实宽（`cava_feature_engine_test.dart:35`），但多处与注释预期量级一致；缺 owner 收紧目标值，无法判缺陷还是有意量级。 |
| TST2-38 | 确认 | 中 | 否 | M | 现有可钉 | `_chainIds` 宽口径存在性检查（`param_contract_test.dart:548`），不可达分支 id 可满足 Part B，Part A 不验下发记录。 |
| TST2-39 | 确认 | 低 | 否 | M | 现有可钉 | `_flatten` 空 Map 不产叶键、出厂预设除 comp 只比键集（`preset_defaults_contract_test.dart:154,302`）。 |
| TST2-40 | 确认 | 低 | 否 | S | 现有可钉 | extra 深合并在剪枝之后不再剪枝（`zz_gen_factory_presets.dart:538`），写错键可复活孤儿键。 |
| TST2-41 | 确认 | 低 | 否 | S | 现有可钉 | mpris 清理在断言后顺序执行无 finally、固定总线名（`mpris_provider_test.dart:101,182`）。 |
| TST2-42 | 确认 | 中 | 否 | S | 现有可钉 | layering 守卫只匹配相对路径，package: 形式与条件导入续行可绕过（`layering_guard_test.dart:23,44`）。 |
| TST2-43 | 确认 | 中 | 否 | M | 现有可钉 | `remap()`/`eqAxisFor()` 测试内副本未穿透生产 applyEqCurve/_pushEqCurve（`eq_preset_curve_test.dart:15`、`eq_working_rate_test.dart:18`）。 |
| TST2-44 | 确认 | 中 | 否 | M | 现有可钉 | 多例自证式断言未约束生产组件（`editor_engine_enhancements_test.dart:40`、`liveprog_editor_fixes_test.dart:558`、`mc_channel_levels_test.dart:120`）。 |
| TST2-45 | 确认 | 中 | 否 | S | 现有可钉 | 五页断言未用 skipOffstage:false，IndexedStack 离屏页被默认 finder 掩盖（`shell_lazy_pages_test.dart:40`、`lib/features/shell.dart:368`）。 |
| TST2-46 | 确认 | 低 | 否 | S | 无 | 生产仅 NullEngineSession、余例断言测试内 Fake 自身（`engine_session_port_test.dart:13,72`、`lib/platform/port/engine_session.dart:52`）；改文件头明示无需裁定。 |
| TST2-47 | 确认 | 中 | 否 | S | 现有可钉 | warnIfMissed:false 点击后只断言未触发、编译完成手工写 lpStatus（`liveprog_components_test.dart:397`、`liveprog_ide_integration_test.dart:372`）。 |
| TST2-48 | 确认 | 低 | 否 | S | 现有可钉 | 下拉只验存在（下发已被其它测试中和）、错误高亮渲染未验（`editor_engine_enhancements_test.dart:76`、`eel_editor_test.dart:291`）。 |
| TST2-49 | 确认 | 中 | 否 | S | 现有可钉 | 三处只断言 eq.curve 存在不查内容、固定等 80ms（`eq_spectrum_test.dart:374,383,399`）。 |
| TST2-50 | 确认 | 中 | 否 | S | 现有可钉 | 5.1 六声道同值使互换不可见、固定临时文件名不清理（`fold51_test.dart:43,52`）。 |
| TST2-51 | 确认 | 中 | 否 | M | 需新建 | 固定等待+下界断言、_until 超时静默、error_sink 写共享 TEMP（`lyrics_subsystem_test.dart:420`、`head_tracker_test.dart:8`、`error_sink_test.dart:26`）。 |
| TST2-52 | 确认 | 中 | 否 | S | 需新建 | 卡片直传 pinned、接线用例只断言 isAndroid==false 未读生产传参（`settings_android_mode_test.dart:176,291`、`settings_audio_tab.dart:141`）。 |
| TST2-53 | 误报 | 低 | 否 | S | 现有可钉 | 读回侧已被 plugin_manager_test loadCache 全往返覆盖（`plugin_manager_test.dart:520,559`）；仅剩 Linux 字面量路径污染 cwd 卫生问题。 |
| TST2-54 | 误报 | 低 | 否 | S | 现有可钉 | 本例虽弱，但 param_contract Part A 已全量探针写后回读还原（`param_contract_test.dart:697,727`），空操作会被抓。 |
| TST2-55 | 确认 | 中 | 否 | M | 现有可钉 | VizFrame 只断言总大小、VizBands 只验单调性，未对 C 偏移/钉死频带边界（`viz_frame_layout_test.dart:11`、`viz_bands_test.dart:18`）。 |
| TST2-56 | 确认 | 低 | 否 | S | 现有可钉 | firstMatch 只扫第一个 paint、两生产 paint 未扫，文件头自承保守漏报（`visualizer_painter_guard_test.dart:12,87`）。 |
| TST2-57 | 确认 | 低 | 否 | M | 现有可钉 | 弱断言簇大体属实，个别子项已被邻近断言部分中和（`live_spectrum_gate_test.dart:26`、`wave_source_test.dart:26`）。 |
| TST2-58 | 确认 | 低 | 否 | M | 现有可钉 | 多处下限与负断言属实，删减/方向错误可溜过（`param_schema_test.dart:19`、`milkdrop_builtins_test.dart:94`）。 |

## 汇总

- 结论分布：确认 54 / 误报 3（TST2-31、53、54）/ 存疑 1（TST2-37，缺收紧目标裁定）。
- 新定级分布（全部 58）：高 0 / 中 23 / 低 35。确认项中：中 23 / 低 31。
- 需裁定（确认项）：5 条——TST2-09（重试口径）、14（回放忠实度）、20（recorded 恢复）、24（性能门禁上限）、37（存疑，容差目标）。
- 工作量（确认项）：S 为主，M 约 15 条，L 1 条（TST2-16 源码字符串不变式行为化）。

## 确认 + 无需裁定 + 高

（无——本分区无高。）

## 确认 + 无需裁定 + 中（21 条）

- TST2-01 参数 fixture 只有行数哨兵，同行改默认值可绕过再生门禁
- TST2-02 EQ 响应测试引擎库缺失整组 skip，旁路断言同义反复
- TST2-05 runner 定向运行可零执行仍打印 ALL PASSED
- TST2-16 backend_switch 等源码字符串不变式可被注释/死代码满足
- TST2-17 多个平台专属用例 return/条件包裹真空通过
- TST2-21 plugin_probe_expand 未测 64 KiB 预检扩容真根因
- TST2-22 pre_ready_param_queue flush 只等 Duration.zero 且只断言 id 集合
- TST2-23 l10n CJK 基线过期只 print 不判红，棘轮失效
- TST2-28 defaults_emit 生成模式只验 config 存在
- TST2-29 chain_spectrum 两处 List 身份 != 恒真断言
- TST2-38 param_contract 静态链解析宽口径存在性检查
- TST2-42 layering_guard 只查相对 ui 路径，package: 可绕过
- TST2-43 EQ 预设重映射与工作率测试复刻被测算法
- TST2-44 多处恒真/自证式用例
- TST2-45 shell 惰性页断言被 offstage 掩盖
- TST2-47 禁用态点击 warnIfMissed:false，编译用例手工模拟完成
- TST2-49 EQ 旁路/滤波切换只断言 eq.curve 下发不验内容
- TST2-50 fold51 对称输入测不出声道错位
- TST2-51 lyrics/slider/head_tracker/error_sink 固定 sleep 加弱断言
- TST2-52 Android 钉死态生产接线断言恒真式
- TST2-55 viz 帧布局与频带表只验内部不变量不验 C 侧一致性
