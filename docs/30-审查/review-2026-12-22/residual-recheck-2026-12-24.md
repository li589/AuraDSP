# 12-22 完整审查残余项复核（2026-12-24）

基线：`feature/linux` HEAD `dc6f0c96`（本轮复核前）。范围：`docs/30-审查/完整代码审查-2026-12-22.md`
（132 条：高 7 / 中 51 / 低 74）及其 `review-2026-12-22/` 明细、`low-*-result.md` 登记项、
`APP中优先级修复计划-2026-12-22.md` 残余、12-18 审查既往未闭项。

口径：`已修`（当前代码/提交可证）、`部分`（主体已修、残余明确）、`登记不改`（按裁定保留现状并注明）、
`待裁定`（需 owner 拍板）、`按任务跳过`（owner 明确暂缓）。

## 一、高/中危主体

- **高 7 条全部已修**：RV22-APP-01/02（`3dc2d46d`）、RV22-ENG-01（`712756a7`）、RV22-TLS test/tools 四条
  （`1f76620d` / `462ccaaf`）。
- **中危 51 条主体已修**（`rv22-fix-app` / `rv22-fix-eng` / `rv22-fix-tls` 合并 `dc165304` 及后续
  `7406e209` / `6876d547` / `dde97326` / `0fa02532` / `e69854cd` / `bd988976` / `ecec1e30` / `d9e9566a` 等）。
  残余登记见下节。

## 二、残余登记项逐项现状

| 条目 | 现状 | 证据/说明 |
|---|---|---|
| RV22-APP-47 comp.timeconstant 旧预设兼容 | **已关闭（owner 2026-12-24 裁定）** | 本无旧用户，不做旧预设兼容，以最新为准；App 无 `timeconstant` 迁移，出厂预设已无该键（`p2_multiband_contract_test.dart` 钉住）。 |
| RV18-APP-07 compGains 逐段权重入口 | **已关闭（owner 2026-12-24 裁定）** | 经典模式取消逐段权重调节界面和功能，以阈值/比率等为准、所有频段一致处理；不恢复 `comp_band_editor.dart` / `compEffectiveRatio`（`compressor_ui_contract.dart` 注释已回写）。零权重警告+恢复按钮保留作旧预设兜底。 |
| RV22-APP-13 插件信任 symlink TOCTOU | **已修（2026-12-25）** | 加载前重新解析并比较文件 ID：`PluginSourceIdentity`（真实路径+类型/大小/mtime/changed/mode）+ `resolveTrustedPluginSource` / `verifyTrustedPluginSource`；`state_session.dart` 自动恢复在 `pluginSlotLoad` 前复核，symlink 换目标或文件变更即拒绝。`plugin_restore_trust_test.dart` 新增 symlink 换根内/根外目标与文件变更用例；`flutter analyze` 0 issue。 |
| RV22-APP-14 同步读阻塞音频 isolate 控制路径 | **已修（2026-12-25）** | 文件效果中转与孤儿回收改走 `Isolate.run` worker（`transitFileEffectOffThread` / `collectOrphansOffThread`）；`ApoParamPublisher` 异步转换 + 异步全量 flush（按 id 序号/in-flight 复用防旧任务覆盖，flush 检测源/序号变化重跑）；`onNumeric`/`onString` 同步更新镜像；`maybeCollectApoOrphans` 离线程回收。同步 API 保留供测试/兼容。方案与验证见 `docs/20-执行/APO中转同步读移出音频isolate-立项-2026-12-25.md`。 |
| RV22-APP-24 用户目录只读锁语义 | **已关闭（owner 2026-12-25 裁定 A）** | 只读锁=不可移除但可聚合（现状），不改代码；canonical 去重已修（`1993da92`）。 |
| RV22-APP-46 桌面 golden 基线 | **已修** | `63e83ab3` 再生（home/liveprog 目检，其余三张逐字节一致）；`AURA_GOLDEN_ENFORCE` 仍未进 CI（M-13 待裁定）。 **【2026-12-25 复核已完成：见 §6.9；CI J6/J6b 已设 `AURA_GOLDEN_ENFORCE=1`，跨 runner 已于 2026-12-26 复核完成：M12 runner 实测完成，按平台分目录维护基线，J6/J6b golden 均 PASS（run 51813336754）】** |
| RV22-APP-48..54 / 39..44 / 25..38 / 19..24 / 12..18 / 01..11 | **已修** | 对应 12-22 修复批提交（`37262ac9` / `3b28143c` / `70686073` / `8f28b2c8` / `9eb67368` / `c1e44253` / `3962a5f1` / `34741a52` / `3dc2d46d` / `90987ba2` / `d3d940cc` / `359bc786` 等）；RV22-APP-47 除外。 |
| RV22-ENG A-07 limiter 中置/前瞻硬钳 | **已修（2026-12-24）** | `center_follows` 任一前置入掩码即启用；中置补偿增益对两路前置同时生效（含未选侧）；第二遍增益后加中置联合硬钳 `0.7071*(L+R)`，前瞻平滑/部分掩码下中置恒 ≤ 门限。未选侧单声道门限硬钳仍按 R-02 跳过（mask 外声道真直通）。`smoke_limiter_final_gate.py` [8] 新增部分掩码/前瞻阶跃瞬态/R-02 回归；引擎构建、limiter/MC smokes、`dsp_boundary` 17 项全 PASS。 |
| RV22-ENG B-09 deesser 默认 -26dB 漂移 | **登记不改（owner 2026-12-24 确认）** | `dsp_deesser.cpp` 注释注明 0.021dB 已知漂移，不改默认。 |
| RV22-ENG B-10 quad/6.1 边角 | **暂按 A 待定（owner 2026-12-25 裁定）** | 6.1 BC 折入/写出已修；7.1 后环绕已随 L-9 重标定（BL=(L−R)×0.5、BR=(R−L)×0.5）；quad 4ch 后环绕仍取侧向差信号（听感口径）。owner 暂按 A 保持现状，待后续听感/设计再议。 |
| RV22-ENG B-12 granularity 映射 | **已修（2026-12-25）** | P-126：`dynamic.c` 两处映射合并为单表 `kCompGranularityMap[5]`（avgBW/rateScale）：0→1.65/0.90、1→1.45/0.95、2→1.20/0.99、3→1.15/1.00、4→1.08/1.00；2 档补 0.99，3/4 档 1.00。`dsp_boundary_test compressor` 新增 `test_compressor_granularity_map`；`smoke_comp_workblock_depth` 频率改 3.4kHz 对齐 P-114 曲线轴。 |
| RV22-ENG C-08 telemetry 降级陈旧 | **已修（代码）** | `ApoEngineHost.cpp` 降级清尾+回盖版本；已部署旧 APO 无此代码属不可改残余。 |
| RV22-ENG-02/03/04/05/06/07/08/09/10/11 | **已修** | P-123 双表（`bd988976`）、ENG-03 流边界（`ecec1e30` / `d9e9566a`）、ENG-04 删源保留（`ad1a8e04`）、ENG-05 Linux ctest（`712756a7`）、ENG-06/07 deesser 掩码/NaN（`dde97326`）、ENG-08 L-9 矩阵环绕系数重标定（`e69854cd`；单声道总功率 2.5× 未单独归一，属 L-9 听感口径裁定结果）、ENG-09 P-116/118/119（`dde97326`）、ENG-10 P-117（`dde97326`）、ENG-11 P-118 六阶 scHpf（`dde97326`）。 |
| RV18-ENG 17 RT 尖峰 | **已修** | `3b20d78f`（P-124）空间音效 RT 预算收敛；实测 ch2 HRIR 164.8→96.0us、ch8 210.1→135.6us；smoke_spatial* / dsp_boundary PASS。 |
| RV18-ENG 21 layout/output 立即生效 | **已修（2026-12-25）** | 按 owner 裁定 B 实施：`channels.layout`/`spatial.output` 纳入内部 `GeometrySnapshot`（公共 `auradsp_geometry` 保持 16B 投影，generation 唯一标识完整几何）；任一字段变化经 `request_geometry_locked` 发布新 pending 代，RT 在 `process_impl` 块边界激活 `active_layout`/`active_output`；控制侧读 pending、RT 读 active；宿主（ASIO/VAIO/APO/ASIO driver/VM/Android HAL）参数应用后刷新/重钉几何代；Android HAL `reconfigure` 重放后重钉，失败恢复旧实例。方案与验证见 `docs/20-执行/几何代际纳入layout与output-立项-2026-12-25.md`。 |
| RV18-ENG 24 5.1.2 引擎层 layout=1 | **已修（2026-12-25）** | 引擎 `set_channels_layout` 只接受 0，非 0（含 1）返回 `AURADSP_E_PARAM`；移除 mode/count 的 5.1.2 交叉校验；`smoke_spatial_binaural.py` 改为拒绝断言，`dsp_boundary_test spatial_geometry` 新增拒绝检查；重生成 `param_defaults_contract.g.dart` / `ApoParamIndex.h` / `apo_param_index.dart`。 |
| RV18-ENG 30 PATCHES 登记 | **已闭合（本轮）** | P-097/P-103 补 `dynamic.c` 标记；P-006/P-046 补标准标记；P-008/P-009 补 superseded 附录（P-060 取代）；P-031/P-041/P-042/P-043/P-101..105/P-113 收录口径明示为非 legacy；反向核对无 legacy 条目缺标记；`patch_id_scan` / `smoke_d6_patch_ids` PASS。 |
| RV18-ENG 34 race 采纳断言 | **已修** | `chain_order_race_test.cpp` 有 adopted 断言；`multimodal_eq_concurrency_test.c` 有 `iirRtSet` 采纳断言。 |
| RV18-ENG 36 Dart「50 个 band 键」注释 | **已修（本轮）** | `audio_isolate_asio.dart` 与 `asio_params_payload_size_test.dart` 注释改「56 个 band 键」。 |
| RV18-ENG 19 inflight 只留痕 | **按设计关闭** | 注释已对齐（B-13）。 |
| RV22-TLS-02 strict 未启用 | **已关闭（owner 2026-12-25 裁定 C）** | 保持现状并注明：测试常会在本地跑全套，不启用 strict；冒充 SKIP 已修。 |
| RV22-TLS-12 QUARANTINED 到期转失败 | **登记跳过（待裁定）** | `QUARANTINED` 已改 dict 带复核日期 2027-01-22+跟踪标注，到期只点名不判红。 |
| RV22-TLS-15 bootstrap_apo_slots 登记 CI | **登记跳过** | 一次性工具，未进 registry/CI；文件头已明示一次性。 |
| RV22-TLS-152 计数下限量级 | **已修（2026-12-25）** | `clean_and_organize.py` 新增 `MIN_COUNT_RATIO=0.5`：旧 manifest 可读时任一类条目数低于上次 50% 即中止（`--force` 放行，`--allow-empty` 仍放行空源）；`manifest_type_counts` 按 type 统计；`test_resource_pipeline.py` 新增阈值/force/allow-empty/骤降中止用例（46 项 PASS）。 |
| RV22-TLS-38 push_via_api 残余 | **已修** | `dfda7da0`：fetch 后第二次干净复核 + ignored→tracked 预检。 |
| RV22-MISC-07 AOCI 生成物脱节 | **按任务跳过** | AOCI 按 owner 裁定只按需维护；基线混入未跟踪文件/旧路径问题未处理。 |
| APP 中优先级修复计划残余 | **接受（owner 2026-12-24 裁定）** | 两项残余接受现状：`audio_isolate_apo` 源 stamp 不检测「内容变化且 size/mtime 被手工还原」的极端替换；`PathMemory` 本地篡改仍可扩大授权来源。更优方案见 §四。 |
| 12-18 审查 M-22 多段按平台/audioMode | **已关闭（owner 2026-12-25 裁定 A）** | 保持平台门控（`supportsMultiband = !PlatformProfile.uiIsAndroid`）；Android 分频态显式退出已加。 |
| 新 bug：调试模式启动后窄屏不显示右下角调试小窗 | **已修（2026-12-25）** | `DebugTrace.enabledListenable` 订阅运行时开关，`DebugHudOverlay` 立即挂载/卸下；`DebugTraceHud` 宽度/高度按屏幕钳制，窄屏（<600）抬到底栏上方 64dp。`debug_trace_test.dart` 新增 320×640 窄屏挂载/尺寸/底栏让位/卸下用例。 |
| 12-18 审查 ENG-14 ASIO 字符串参数 | **已修（2026-12-24）** | 参数块升 v3（65536 字节，payload 区仍 64..8191/cap 8127），块尾 6 个定长字符串槽承载 `eq.curve` / `arbmag.string` / `liveprog.code` / `liveprogmc.code` / `convolver.ir.path` / `ddc.load`；Dart 发布者在 seqlock 奇数窗口写槽+有效位图+长度，驱动快照后交 loader 按槽 id 变更应用（NUL 结尾文本，未变不重发）。`smoke_asio_string_params.py` 三方契约、`smoke_asio_driver_params.py` 布局、`smoke_asio_driver.py` 端到端 `liveprog.code` 槽（增益 0.5 实测）均 PASS；`asio_string_slots_test.dart` 8 项 PASS。 |
| 12-18 审查 APP-11 / M-4 / M-6 / M-16 / APP1-12 | **已修** | 12-22 复核已确认（5.1.2 移除、telemetry v9、timeconstant 退役、VST2 真闭、ADR-016）。 |

## 三、结论

- 12-22 完整审查 132 条中，高 7 条全部已修；中/低危主体已修。
- 2026-12-24 本轮闭合：RV22-ENG A-07（limiter 中置/前瞻硬钳完整修复）、12-18 ENG-14（ASIO 字符串槽 v3）、
  RV22-APP-47（不做旧预设兼容）、RV18-APP-07（经典模式取消逐段权重入口）、RV22-ENG B-09（登记不改）、
  APP 中优先级两项残余（接受现状，更优方案见 §四）。
- 2026-12-25 本轮闭合：APP-13（加载前文件 ID 复核）、APP-14（同步读移出音频 isolate 控制路径）、
  APP-24（裁定 A 现状）、B-12（P-126 映射统一）、ENG 24（引擎拒绝 layout=1）、
  ENG 21（layout/output 纳入几何代际与块边界切换）、TLS-02（裁定 C 保持现状）、
  TLS-152（50% 计数阈值）、M-22（裁定 A 平台门控）、窄屏调试 HUD；B-10 暂按 A 待定。
- 剩余待裁定/设计项/登记不改：ENG B-10（暂 A 待定）、TLS-12、TLS-15、MISC-07 AOCI。
- 本轮顺手闭合：RV18-ENG-30 PATCHES 反向核对（补标记/superseded/收录口径）、RV18-ENG-36 注释（50→56）。

## 四、2026-12-24 owner 决策与待定项解释

### 4.1 已拍板项

- **RV22-APP-47**：本无旧用户，不做 `comp.timeconstant` 旧预设兼容，以最新为准。
- **RV18-APP-07**：经典模式取消逐段权重调节界面和功能，以阈值/比率等为准、所有频段一致处理；
  不恢复 `comp_band_editor.dart` / `compEffectiveRatio`。零权重警告+恢复按钮保留作旧预设兜底。
- **RV22-ENG B-09**：deesser 默认 -26dB 的 0.021dB 已知漂移登记不改。
- **APP 中优先级两项残余**：接受现状。更优方案：
  1. `audio_isolate_apo` 源 stamp 极端替换：现状 size/mtime/changed 检测 + 读字节哈希复验目标；
     更优方案是发布前对源文件做内容哈希并缓存，或把中转副本作为 APO 唯一真相（APO 只读中转根，
     App 原子替换副本并记录哈希），源文件事后被替换不影响已发布副本。成本较高，接受现状。
  2. `PathMemory` 本地篡改扩大授权来源：更优方案是只接受 builtin 引用（用户每次重新选择），
     或对授权列表做 HMAC/签名（密钥放系统凭据库），或限制为文件选择器返回的短期 URI/句柄。
     接受现状。

### 4.2 待定项解释（2026-12-24 已向 owner 说明，待裁定）

- **RV22-APP-13 symlink TOCTOU**：`plugin_manager.dart` 已解析真实路径+形态白名单+根内校验；
  残余是检查通过后到实际加载前，路径被换成指向根外的 symlink，加载器跟随链接读取。触发需要
  本地同用户/可写插件目录的竞态，风险低。选项：A 接受现状；B 加载时用不跟随重解析点的句柄打开
  （Windows `FILE_FLAG_OPEN_REPARSE_POINT` + `GetFinalPathNameByHandle`）并校验最终路径，或先复制
  到受控目录再加载；C 加载前重新解析并比较文件 ID。建议 B（若插件目录可被非管理员写）。
- **RV22-APP-24 用户目录只读锁语义**：`resource_library.dart` 的 `readonlyDirs`/`_normalizeDirs`
  已 canonical 去重；问题是用户添加的目录被标记只读锁后，UI 仍聚合显示但不可移除/编辑。需产品
  明确：A 只读锁=不可移除但可聚合（现状）；B 只读锁=完全隐藏/不聚合；C 只读锁只防删除、允许移除
  引用。建议 A 或 C，需产品定。
- **RV22-ENG B-10 quad/6.1 边角**：6.1 BC 已折入/写出；7.1 BL/BR 已按 L-9 重标定；quad 4ch 后环绕
  仍取侧向差 `side=(L-R)*0.5`（4ch 布局 FL FR BL BR，上混 BL/BR 用侧向差而非独立环绕）。这是听感
  口径：quad 4ch 没有独立 SL/SR，用侧向差可避免两对环绕完全相同；独立延迟/去相关属 Phase 1 设计。
  选项：A 保持现状（听感口径）；B 为 quad 增加独立去相关/延迟；C 把 quad 后环绕改为 0.7071*L/R 或
  静音。建议 A，除非有实测听感问题。
- **RV22-ENG B-12 granularity 映射**：`dynamic.c` 两处 granularity 映射：`CompressorApplyParamTail`
  0/1/2/3/else → avgBW 1.65/1.45/1.2/1.15/1.08；另一处 0/1/3/4 → rate 0.9/0.95/1.0/1.0，2 档无缩放；
  P-114 已补记行为变化与上游原装 bug。改映射会改变压缩器时间常数/听感，属产品裁定。选项：A 保持
  现状并登记（推荐，避免无依据改听感）；B 修正 2 档映射并统一两处表；C 重写 granularity 语义。
  建议 A；若要修需先做 A/B 听感测试。
- **RV18-ENG 21 layout/output 立即生效**：`channels.layout`/`spatial.output` 参数变更目前只
  `reset_channel_state`+`compute_latency`，不走 `request_geometry_locked`；几何代际快照与立即生效
  不一致。设计项：把 layout/output 纳入几何快照，变更时请求新几何代际，RT 在块边界切换。选项：
  A 保持现状（重启/重开流生效）；B 纳入几何快照（推荐，但需改几何协议/驱动/测试）；C 参数变更时
  强制重建引擎。建议 B 单开设计项。
- **RV18-ENG 24 5.1.2 引擎层 layout=1**：UI 已移除 5.1.2；引擎仍接受 `channels.layout=1`（需 8ch+
  离散），bit8/9 掩码已删。选项：A 保持引擎接受（兼容旧会话/API，推荐）；B 引擎拒绝 layout=1（需
  确认无旧预设/宿主使用）；C 映射到 7.1 或 5.1。建议 A，除非确认无调用方。
- **RV22-TLS-02 strict 未启用**：`test/runner.py` 有 `--strict-env-skip`/`AURADSP_SMOKE_STRICT`，但
  CI J3 裸跑 `python3 test/runner.py --smoke`，`tools/run.py` verify 把全跳过 rc=2 当 SKIP 继续；
  strict 未启用导致环境缺失时测试可能全跳过仍绿。选项：A CI J3 加 `--strict-env-skip`（推荐，先
  观察是否误杀）；B 只对关键 smoke 启用 strict；C 保持现状。建议 A，并在 `tools/run.py` verify 把
  rc=2 视为失败/警告。
- **RV22-TLS-152 计数下限量级**：`tools/themes/resource_pipeline/clean_and_organize.py` 下限仅
  `<=0` 中止，`--allow-empty` 放行；残缺源个位数仍可覆盖目标。原子 copy、陈旧清理、手工条目警告
  已修。选项：A 保持现状（`--allow-empty` 显式放行，推荐）；B 加最小计数阈值（如源条目 < 目标 50%
  时中止，需 `--force`）；C 只允许空源在显式 `--allow-empty` 下。建议 B 作为更安全默认，但需确认
  资源管线正常源规模。
- **12-18 M-22 多段按平台/audioMode**：Android 分频态显式退出已加；平台门控保留
  （`supportsMultiband = !PlatformProfile.uiIsAndroid`），按 `audioMode` 放开待产品裁定。选项：
  A 保持平台门控（推荐，Android 暂不支持分频）；B 按 `audioMode` 放开（需 Android 引擎/性能验证）；
  C 完全放开。建议 A，等 Android 分频实测后再议。
- **RV22-APP-14**：按 owner 裁定，残留项完成后单开；2026-12-25 已单开实施，见 §五。


## 五、2026-12-25 owner 裁定与收尾

### 5.1 已拍板并落地

- **RV22-APP-13（选 C）**：加载前重新解析并比较文件 ID。`PluginSourceIdentity` 记录真实路径 +
  类型/大小/mtime/changed/mode；`state_session.dart` 自动恢复在 `pluginSlotLoad` 前调用
  `verifyTrustedPluginSource`，symlink 换目标或文件变更即拒绝。`plugin_restore_trust_test.dart`
  新增 symlink 换根内/根外目标与文件变更用例。
- **RV22-ENG B-12（选 B）**：修正 2 档映射并统一两处表。P-126 将 `dynamic.c` 的 avgBW 与
  tfresolution=3 rate 缩放合并为单表 `kCompGranularityMap[5]`：0→1.65/0.90、1→1.45/0.95、
  2→1.20/0.99、3→1.15/1.00、4→1.08/1.00；2 档补回 0.99，3/4 档 1.00。`dsp_boundary_test
  compressor` 新增 `test_compressor_granularity_map`；`smoke_comp_workblock_depth` 频率改 3.4kHz
  对齐 P-114 曲线轴（原 13.6kHz 依赖已删除的 ×0.25 采样）。
- **RV18-ENG 24（选 B）**：引擎拒绝 `channels.layout=1`。`set_channels_layout` 只接受 0，非 0 返回
  `AURADSP_E_PARAM`；移除 mode/count 的 5.1.2 交叉校验；`smoke_spatial_binaural.py` 改为拒绝断言，
  `dsp_boundary_test spatial_geometry` 新增拒绝检查；重生成参数契约/APO 索引。
- **RV18-ENG 21（选 B，2026-12-25 实施）**：`channels.layout`/`spatial.output` 纳入内部
  `GeometrySnapshot`（公共 `auradsp_geometry` 保持 16B 投影，generation 唯一标识完整几何）；
  任一字段变化经 `request_geometry_locked` 发布新 pending 代，RT 在 `process_impl` 块边界激活
  `active_layout`/`active_output`；控制侧读 pending、RT 读 active；ASIO/VAIO/APO/ASIO driver/VM
  在参数应用后刷新几何代，Android HAL 对 layout/output 参数重钉并在 `reconfigure` 重放后重钉
  （失败恢复旧实例）。方案与验证见 `docs/20-执行/几何代际纳入layout与output-立项-2026-12-25.md`。
- **RV22-TLS-152（选 B）**：加最小计数阈值。`clean_and_organize.py` 新增 `MIN_COUNT_RATIO=0.5`：
  旧 manifest 可读时任一类条目数低于上次 50% 即中止（`--force` 放行，`--allow-empty` 仍放行空源）；
  `manifest_type_counts` 按 type 统计；`test_resource_pipeline.py` 新增阈值/force/allow-empty/骤降中止用例。
- **RV22-APP-14（残留项单开，2026-12-25 实施）**：音频 isolate 控制路径不再执行同步文件 I/O。
  `ApoTransit` 新增 `transitFileEffectOffThread` / `collectOrphansOffThread`（`Isolate.run` worker；
  源戳前后复验、缓存提示、`rootPrepared` 缓存、worker 日志抑制）；`ApoParamPublisher` 改为异步
  转换 + 异步全量 flush（按 id 序号/in-flight 复用防旧任务覆盖，flush 检测源/序号变化重跑）；
  `onNumeric`/`onString` 同步更新镜像；`maybeCollectApoOrphans` 离线程回收。同步 API 保留供
  测试/兼容。方案与验证见 `docs/20-执行/APO中转同步读移出音频isolate-立项-2026-12-25.md`。
- **新 bug：调试模式启动后窄屏不显示右下角调试小窗**：`DebugTrace.enabledListenable` 订阅运行时开关，
  `DebugHudOverlay` 立即挂载/卸下；`DebugTraceHud` 宽度/高度按屏幕钳制，窄屏（<600）抬到底栏上方 64dp；
  `debug_trace_test.dart` 新增 320×640 窄屏挂载/尺寸/底栏让位/卸下用例。

### 5.2 已拍板仅回写/登记

- **RV22-APP-24（选 A）**：只读锁=不可移除但可聚合（现状），不改代码。
- **RV22-ENG B-10（暂按 A）**：保持现状，待后续听感/设计再议。
- **RV22-TLS-02（选 C）**：保持现状并注明（测试常会在本地跑全套），不启用 strict。
- **12-18 M-22（选 A）**：保持平台门控（Android 暂不支持分频）。

### 5.3 验证

- 引擎构建 OK；`dsp_boundary_test compressor` / `spatial_geometry` PASS；`smoke_spatial_binaural` /
  `smoke_comp` / `smoke_comp_workblock_depth` / `smoke_debug_policy` PASS。
- RV18-ENG 21：`geometry_atomic_test` 213 checks / 0 failures；`dsp_boundary_test spatial_geometry`
  PASS；`smoke_spatial_binaural`（含 output geometry 15 项）、`smoke_spatial`、
  `smoke_config_and_matrix`、`smoke_geometry_pin`、`smoke_vb_bridge_contract`、
  `smoke_vb_geometry_convergence`、`smoke_asio_driver_params`、`smoke_asio_driver_channel_map`、
  `smoke_apo_param_layout`、`smoke_apo_engch_truncate`、`smoke_apo_loadengine_clear`、
  `smoke_spatial_style_custom`、`smoke_android_hal_contract`、`smoke_android_jni_geometry` PASS；
  `vaio_geometry_test` 21 checks / 0 failures；`vm_parallel_test` `allOk:true, geoOk:true, geoRan:true`。
  既有失败：`smoke_android_hal_engine_host` W6/W7 三项（2026-12-22 L-9 真多声道粘滞路由导致四声道
  全 0.25 走离散直通链，HEAD 同样失败）；`smoke_spatial_fdn_removed` APO 序号表 417/418（HEAD 既有）。
- Flutter `analyze` 0 issue；`debug_trace_test` / `plugin_restore_trust_test` / `channel_layout_retired_test` /
  `param_contract_test` / `session_replay_coverage_test` / `pre_ready_param_queue_test` /
  `apo_multi_endpoint_test` PASS。
- `pytest tools/tests/test_resource_pipeline.py` 46 PASS；`patch_id_scan` / `check_doc_links` /
  `doc_path_scan` / `hardcoded_path_scan` / `l10n_freshness` / `abi_consistency` /
  `gen_param_contract --check` / `gen_apo_param_layout --check` PASS。
- RV22-APP-14：`flutter analyze` 0 issue；`apo_file_effect_cache_test` / `apo_transit_gc_test` /
  `app1_ffi_resource_test` / `ui_event_dedup_test` 53 项 PASS；`smoke_apo_param_layout` /
  `smoke_apo_engch_truncate` PASS；`smoke_android_hal_engine_host` / `smoke_spatial_fdn_removed`
  回归 PASS；`check_doc_links` / `doc_path_scan` / `patch_id_scan` / `hardcoded_path_scan` /
  `l10n_freshness` / `abi_consistency` / `gen_param_contract --check` /
  `gen_apo_param_layout --check` PASS。
- 提交：`8f384dba`（代码/测试/生成物/PATCHES）；本文档与 memory 回写随后提交。
- RV18-ENG 21 提交：`dd7ea592`（代码/测试/生成物/方案文档）；`7124d99b`（Android HAL 钉死几何
  快照 seqlock，避免 `setNamedParam` 重钉与 `process` 并发撕裂）；本文档与 memory 回写随后提交。
- RV22-APP-14 提交：`87afaa58`（代码/测试/方案文档）；本文档与 memory 回写随后提交。


## 六、2026-12-25 APP1-20 修法二：EEL 编译移出音频 isolate（已完工 2026-12-25）

### 6.1 owner 裁定

- 队列策略 **1A**：每 id 最多一个 in-flight，pending 只留最新；被顶掉的 pending
  立即回 `paramResult`（`superseded: true`、`rc: Status.eState`、`msg: 'superseded'`），
  不写 `lpError` / `lpCompileMs`、不触发 `getParams`。
- 桥 **2A**：三桥 `setParamStr` 与本地编译同轮在 worker 内完成；桥切换/重启用
  `BridgeManager.generation` 代际 + worker-only 补发纠正。
- G2 **3A**：相对基线 + 无欠载（`underruns/starved/stalls == 0`，
  `pumpIntervalMs.p99 <= 基线 p99 + 1 块预算`，`writeGapMs.max <= bufferMs`）。
- S2 **4A**：S1 + S2 同轮完整修复（编译/安装分离、`ctrl_mutex` 收窄）。

### 6.2 落地

- Dart：新增 `liveprog_compile_queue.dart`（1A 队列）、`liveprog_compile_worker.dart`
  （常驻 worker isolate，加载引擎库与桥 DLL）；`audio_isolate.dart` 对
  `liveprog.code` / `liveprogmc.code` 入队并统一处理回执；`bridge_manager.dart`
  新增 `generation`；`state_events.dart` 识别 `superseded`。
- 引擎：`auradsp_handle_s` 新增 `lp_compile_mutex`（锁序
  `lp_compile_mutex -> ctrl_mutex`）；`liveprog.code` / `liveprogmc.code` 在
  `ctrl_mutex` 外编译影子槽，快照与安装两段短临界区；`liveprog.unload` /
  `liveprogmc.unload` 同锁序；`auradsp_destroy` 先等在途编译再释放资源；
  `LiveProgCompilePrepare` / `LiveProgInstall` 与 `mc_liveprog_prepare` /
  `mc_liveprog_install` 落地；legacy 改动登记 `engine/legacy/PATCHES.md` P-127。
- 方案与实施记录：`docs/20-执行/APP1-20修法二-EEL编译移出音频isolate-实施-2026-12-25.md`。

### 6.3 验证

- `flutter analyze` 0 issue；新增 `liveprog_compile_queue_test`（6）、
  `liveprog_compile_worker_test`（1，真实加载 `auradsp_engine.dll`）、
  `liveprog_superseded_event_test`（1）PASS；APP1-20 相关 8 文件 43 项 PASS；
  回归 11 文件 82 项 PASS。
- 引擎构建 `auradsp_engine` + `dsp_boundary_test` OK；`dsp_boundary_test liveprog`
  PASS（含新增编译锁边界并发测试）；liveprog 系列 smoke 10 项 PASS；
  `smoke_gmem_region_table` PASS。
- G2：`wasapi_pump_stats_test` 5 项 PASS；`ui_perf_report.py --self-test` PASS；
  `smoke_ui_perf_report` PASS；**真机 10 s 重脚本连续拖动 WASAPI 测量未执行**
  （需 owner 机器），真机 `wasapi.latest` 相对基线数据待补。
- 门禁：`check_doc_links` / `doc_path_scan` / `patch_id_scan` /
  `hardcoded_path_scan` / `l10n_freshness` / `abi_consistency` /
  `gen_param_contract --check` / `gen_apo_param_layout --check` 全 PASS。
- 行尾：已修改 tracked 文件除 `engine/engine_param_table.h` 保持原始 mixed
  （仅 1 行 LF）外均为 LF；新增文件均 LF；`git -c core.whitespace=cr-at-eol diff --check`
  无输出。

### 6.4 既有失败与未验证边界

- **既有失败（非本项引入）**：`e1_onmessage_split_test.dart` 两项结构断言期望
  `_onMessage` 56 个 case，但 HEAD `state_events.dart` 已有 58 个
  （`b059b994` / `24edb166` 新增 `wasapiPerf` / `asioPayloadTruncated` 未同步测试）；
  本项未改 `_onMessage` 分发器，未修改该测试掩盖。
- 三桥 worker 路径未用真实桥 DLL 做集成测试（仅代码路径与本地引擎 worker 测试；
  桥 DLL 可能未构建）；桥回执判读由 `bridge_replay_test` 覆盖。
- `LiveProgCompileInto` 立体声滑块初值改为 host `p.lp_param` 快照（旧为活动 VM
  快照）；现有 liveprog smokes 全绿，语义差异已记录。
- 提交：`2448ed1c`（代码/测试/生成物/PATCHES/方案文档）；本复核记录与 memory
  回写随后提交。

### 6.5 2026-12-25 复核收口（APP1-20 残余）

- **既有失败已修**：`e1_onmessage_split_test.dart` 结构断言更新为 58 个 case，
  单 case 族跳过表补 `_onLatencyTable` / `_onWasapiPerf`；新增 `wasapiPerf` 写
  `DebugTrace perf/wasapi.stats` 与 `asioPayloadTruncated` 投递警告通知两项行为
  契约；16/16 PASS。原 §6.4 的「既有失败」项关闭。
- **三桥真实桥 DLL 集成已补**：`LiveprogCompileWorker` 新增可选 `bridgePaths`；
  三桥绑定类新增 `openPath`；`liveprog_compile_worker_test.dart` 新增真实
  `auravm_bridge.dll` / `auraasio_bridge.dll` / `auravaio_bridge.dll` 用例，
  覆盖 `compile(bridgeId: 'vaio')` 与 `bridgeSetParamStr`（vm/asio）；2/2 PASS。
  原 §6.4 的「未用真实桥 DLL 做集成测试」项关闭。
- **本机压测**：200,066 字节重脚本编译 wall 10.303 s，编译窗口内 RT 96,845 块、
  单块最大 0.404 ms；setter p99 0.202 ms、max 0.84 ms；输出 0.1 → 0.2；
  `liveprog.status=1`；RESULT PASS。
- **全量冒烟已闭合**：`PASS 275 | SKIP 10 | FAIL 0`（rc=0；9 平台跳过 +
  `smoke_vm_protect.py` 环境跳过）。首轮 9 项失败已逐项 triage：1 项为 APP1-20
  自身 `liveprog_compile_worker.dart` `catch (_)`（已修），其余 8 项为近期提交后的
  既有测试过期/测试代码编码缺口（L-9 真多声道自动离散、RV22-APP-14 异步中转、
  F-12 术语、`pluginCacheKey(e)`、`comp.channels` 强制重建后 GR 建立时间、
  `test_push_via_api.py` 子进程编码），已按当前行为修正断言/补覆盖，未放宽门禁。
- **仍未闭合**：G2 真机 10 s 重脚本连续拖动 WASAPI 测量（需 owner 机器，
  `wasapi.latest` 相对基线数据待补）。
- **S3 调研**：新增
  [`docs/10-架构/S3全控制离线程-调研与方案-2026-12-25.md`](../../10-架构/S3全控制离线程-调研与方案-2026-12-25.md)；
  结论为暂不启动，G2 失败时推荐 S3-A1（控制面 worker + 原生桥控制锁）。
- 验证：`flutter analyze` 0 issue；APP1-20 相关 9 文件 60 项 PASS；
  `dsp_boundary_test liveprog` PASS；liveprog 系列 smoke 11 项 PASS；
  `ui_perf_report.py --self-test` + `smoke_ui_perf_report` PASS；
  全量冒烟 PASS 275 | SKIP 10 | FAIL 0；门禁全套 PASS。

### 6.6 2026-12-25 补记（A3 M-12 / A4 M-13）

- **M-12**：`ui_trace_collect.py` 保留 `control.hit` 的 `param`；`ui_case_gen.py`
  对带 `param` 且有录制值的步骤生成 `expectParamValue`（`_ui_probe.dart` 新增
  辅助）；`my_scenario.json` 补回 12 个 `param.gate.enable` 的 `param` 字段
  （未改坐标）；`my_scenario_test.dart` 重生成后含 12 条状态断言。直接运行仍在
  步骤 2 坐标断言失败（差 163.8px，12-18 前置卡重排导致录制过期）；隔离登记
  待 owner 确认，恢复路径仍为 debug 模式重录。
- **M-13**：`AURA_GOLDEN_ENFORCE=1` 唯一失败 `effects.png`（0.03%，282px）差异
  仅为 F-12 `Input Gate` → `Input Stage`（`ce593d7f`）；`--update-goldens` 再生后
  enforce 6/6 PASS，其余四张逐字节未变。CI J6/J6b 已设
  `AURA_GOLDEN_ENFORCE=1`；首次 CI 运行验证 runner 像素一致性。 **【2026-12-26 复核已完成：M12 runner 实测完成，按平台分目录维护基线，J6/J6b golden 均 PASS（run 51813336754）】**

### 6.7 2026-12-25 补记（A3 M-12 重录闭合 / G2 启动器修复）

- **M-12 已闭合**：owner 选择重录，debug 会话 `2026-12-25T13:18:57.539728`
  （17 步，locale `en`，Windows）替换 `test/ui/uispec/my_scenario.json` 并重生成
  `my_scenario_test.dart`。生成器改为「操作前后模型值必须变化」断言
  （`readParamValue` / `setParamValue` / `expectParamChanged`），开关首次命中
  反推前态预置，`repeat > 1` 循环内逐次断言；`ui_trace_collect.py` 保留 `param`。
- **回放同态根因**：`pumpAuraApp` 原用 `ThemeData.dark()`（滑块高 48px），应用
  实际用 `buildAuraTheme(AuraThemeId.auraDark)`（滑块高 44px）；deesser 卡 3 个
  滑块共差 12px，把 gate 开关中心推到视口外导致点按落空。改用应用主题后
  gate top 832.0（录制 830.6），17 步全过；另按 `env.os` 生成 `targetPlatform`、
  按 `env.locale` 生成 `locale`。
- **验证**：`my_scenario_test.dart` 1/1 PASS；`test_perf_uitest.py` 23 项 OK；
  `smoke_ui_trace_contract.py` PASS；`flutter analyze --no-pub` 0 issue；
  `_ui_probe_self_test` / `ui_trace_single_channel_test` / `ui_trace_s2_test` /
  `debug_trace_test` / `debug_trace_geometry_test` 52 项 PASS；门禁全套 PASS。
  `run_dart_tests.py` 的 `QUARANTINED` 已移除 `my_scenario_test.dart`。
- **G2 已闭合（编译窗口 3A 通过）**：`tools/probes/debug/run_debug.ps1` 默认
  `$Exe` 路径少一层（`..\..\app\...` → `..\..\..\app\...`）已修。2026-12-25
  owner 机器真机测量：baseline（light + 测试音 + 拖 `slider1`）稳定段
  `underruns=0/starved=0/stalls=704`（702 启动空转 + 2 活动），`p99=8.03 ms`、
  `writeGapMs.max=25.49 ms`；stress（heavy 200,091 B 编译 11.912 s，编译窗口内
  连续拖 `slider1`）编译窗口增量 `underruns/starved/stalls=0/0/0`，`p99=7.73 ms`
  （≤ 基线 8.03 + 1 块预算 2.67 ms），`writeGapMs.max=19.52 ms <= bufferMs 40 ms`。
  原始累计 latest 为 `1/1/102`（100 启动空转 stalls + 1/1/62 ms 测试音起播瞬态，
  早于 heavy 编译）；另一次 heavy 应用后继续拖到编译结束后的 128 ms 停顿不在
  编译窗口内，见实施记录 §7.3。S3 按立项口径未启用、无需实施。

### 6.8 2026-12-25 补记（M10 插件恢复 TOCTOU 口径订正）

- 前文 §RV22-APP-13「已修（2026-12-25）」的「堵住」口径下调：UI 侧
  `resolveTrustedPluginSource`/`verifyTrustedPluginSource` 与本次新增的
  「会话恢复发送 `trusted.resolvedPath` + 音频 isolate 加载前复核身份」
  只缩小了 verify 到 native load 之间的窗口；音频 isolate 复核后到原生
  加载器打开文件之间仍存在 symlink/重解析点替换窗口，彻底闭合需原生
  句柄不跟随重解析点打开（M10 选项 C（owner 2026-12-25 裁定 A：接受现状，残余窗口登记待定））。
- 当前已落地：`state_session.dart` 恢复发送 `trusted.resolvedPath` 与
  `trusted` 身份（resolvedPath/isDirectory/size/modifiedUs/changedUs/mode）；
  `audio_isolate.dart` 在 probe/加载前用 `verifyTrustedPluginLoadIdentity`
  复核路径、形态、真实路径与元数据，不匹配即拒绝并回
  `trusted-source-changed`。
- 测试：`plugin_restore_trust_test.dart` 扩展会话恢复载荷与 isolate 复核
  用例；`smoke_spatial_binaural.py` 恢复 HRIR 合成 IR/延迟替换/方向选择/
  clear 回退/非法 taps 覆盖并检查 `hrtf_legacy_choice` 的 `load_hrir` 返回。

### 6.9 2026-12-25 补记（L22 文档状态/覆盖口径订正）

- §6.5「RV22-APP-46 桌面 golden 基线」行内“`AURA_GOLDEN_ENFORCE` 仍未进 CI
  （M-13 待裁定）”已过时：`.github/workflows/ci.yml` 的 J6/J6b 已设
  `AURA_GOLDEN_ENFORCE=1`；本机 enforce 6/6 PASS。跨 runner（Linux/Windows）
  像素一致性仍未实测，属 12-25 复审 M12 的 owner 裁定项，不把“本机通过”
  表述为“CI 已验证”。
- §6.6/§6.7 的 M-12/M-13“已闭合/已修”口径限定为：本机生成器断言与
  `my_scenario_test.dart` 回放通过、本机 golden enforce 通过；CI runner 上的
  首次实跑与像素一致性仍待验证。
- §6.5「RV22-APP-13 插件信任 symlink TOCTOU」的“已修”口径以 §6.8 为准：
  UI 侧与音频 isolate 复核已落地，但 isolate 复核后到 native 加载器打开文件
  之间仍有重解析点替换窗口（M10 选项 C（owner 2026-12-25 裁定 A：接受现状，残余窗口登记待定））。
- 12-25 复审低项 L1–L22 的逐项状态以
  [12-25 全天修改复审](../12-25全天修改复审-2026-12-25.md) 与
  [修复计划](../../90-归档/20-执行/12-25全天修改复审修复计划-2026-12-25.md) 为准；
  本文件历史段落保留当时口径，不再回改。

### 6.10 2026-12-25 补记（12-25 复审 owner 裁定落实）

- **M10 残余（owner 裁定 A：接受现状）**：保留“UI verify + 音频 isolate 复核”的缩小窗口方案；native 加载器在复核后仍跟随重解析点的残余窗口登记待定，本轮不改加载器。
- **M12（owner 裁定 A：先在 Linux/Windows runner 实测再定）**：CI J6/J6b 已配置 `AURA_GOLDEN_ENFORCE=1`；本机 enforce 6/6 PASS，跨 runner 像素一致性仍未实测，待 runner 结果决定是否按平台维护基线。 **【2026-12-26 复核已完成：M12 runner 实测完成，按平台分目录维护基线，J6/J6b golden 均 PASS（run 51813336754）】**
- **M8/L12/L14/L18**：M8 桥模式独立应用、L12 接受 2 档 0.99 并订正注释/文档、L14 接受 host 快照语义并补文档、L18 VAIO forensics 加锁/快照 + ASIO host 指标快照降级，均已落实；详见 [12-25 全天修改复审](../12-25全天修改复审-2026-12-25.md) 与 [修复计划](../../90-归档/20-执行/12-25全天修改复审修复计划-2026-12-25.md)。

### 6.11 2026-12-26 补记（M12 runner 实测与按平台基线）

- 2026-12-25 CI run `51805386577`：J6b Windows `desktop_golden_baseline_test.dart` 6/6 PASS；J6 Linux 五页均失败（0.81%–2.19% 差异）。
- 按 owner 裁定 A 实测后采用 B：`desktop_golden_baseline_test.dart` 按平台选择 `goldens/desktop_1200x900/{windows,linux}/`；Linux 基线由 run `51811975627` 生成。
- 2026-12-25 CI run `51813336754`：J6/J6b `desktop_golden_baseline_test.dart` 均 PASS；J6/J6b 仍有 4/6 项与 golden 无关的既有 Dart 测试失败。2026-12-26 已修（`56d4ca1d`、`0ba02545`）；run `51881609081` 中 J6 PASS、J6b 仍有 3 项 Windows-only 失败，`0ba02545` 后 run `51887329322` 中 J6/J6b 均 PASS。

### 6.12 2026-12-27 补记（RV27-F-03 / RV27-F-04 订正注）

- **S3 状态订正（RV27-F-03）**：§6.5「S3 调研结论为暂不启动」与 §6.7「S3 按
  立项口径未启用、无需实施」为 APP1-20 口径下的当时结论，原文保留不改。其后
  同日泵 isolate 同步阻塞残余立项已把 S3-A1（控制面 worker + 原生桥控制锁）
  纳入 Phase 1 并落地（`71a7ddb0` / `a16daa66` / `b03af6da` / `1cf27cc5`，
  Phase 2/3 继续推进）；S3-A2/A3/B 仍未启用。详见
  [S3 调研文档附录订正](../../10-架构/S3全控制离线程-调研与方案-2026-12-25.md)。
- **APP-07 表述订正注（RV27-F-04）**：前文表格行与 §三「经典模式取消逐段权重
  调节界面和功能、所有频段一致处理」的表述夸大了现状，原文保留不改、现状以
  本注为准：实际只删除了逐段权重编辑入口（`comp_band_editor.dart` /
  `compEffectiveRatio` 已不存在，零权重警告+恢复保留）；`comp.gain1..7`
  参数、引擎逐段权重与会话/预设下发通道仍保留，旧预设或会话仍可产生非均匀
  逐段权重，并非所有频段必然一致。裁定本意是「只取消入口、保留隐藏通道」
  还是「功能一并取消（引擎侧钳为均匀）」仍待 owner 裁定，本注不预判。


## RV27-F-04 裁定补记（2026-12-27）

- owner 裁定「功能一并取消」：引擎侧取消逐段权重，经典/多段统一按标准压制 `-1.0` 处理；`comp.gain1..7` 仅保留参数/预设/会话兼容，不再参与增益律。
- UI 移除零权重警告与恢复按钮，传输曲线固定使用 `kCompUniformBandWeight = -1.0`；`compBandWeightAverage` 已删除。
- 引擎/UI/冒烟测试已同步；详见 `docs/30-审查/完整代码审查-2026-12-27.md` 本轮处置记录。
