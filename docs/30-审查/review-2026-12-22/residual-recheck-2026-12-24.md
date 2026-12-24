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
| RV22-APP-13 插件信任 symlink TOCTOU | **待裁定（2026-12-24 已解释）** | `plugin_manager.dart` 已解析真实路径+形态白名单+根内校验；残余为检查后到加载前 symlink 被换的 TOCTOU 窗口。已向 owner 解释，待定。 |
| RV22-APP-14 同步读阻塞音频 isolate 控制路径 | **仍开（架构项，owner 2026-12-24 裁定残留项完成后单开）** | `apo_transit.dart` 仍 `readAsBytesSync`（有界读/哈希复验）；同步读未移出音频 isolate。 |
| RV22-APP-24 用户目录只读锁语义 | **待裁定（2026-12-24 已解释）** | canonical 去重已修（`1993da92`）；用户目录被只读锁的语义（聚合但可移除）未改。已向 owner 解释，待定。 |
| RV22-APP-46 桌面 golden 基线 | **已修** | `63e83ab3` 再生（home/liveprog 目检，其余三张逐字节一致）；`AURA_GOLDEN_ENFORCE` 仍未进 CI（M-13 待裁定）。 |
| RV22-APP-48..54 / 39..44 / 25..38 / 19..24 / 12..18 / 01..11 | **已修** | 对应 12-22 修复批提交（`37262ac9` / `3b28143c` / `70686073` / `8f28b2c8` / `9eb67368` / `c1e44253` / `3962a5f1` / `34741a52` / `3dc2d46d` / `90987ba2` / `d3d940cc` / `359bc786` 等）；RV22-APP-47 除外。 |
| RV22-ENG A-07 limiter 中置/前瞻硬钳 | **已修（2026-12-24）** | `center_follows` 任一前置入掩码即启用；中置补偿增益对两路前置同时生效（含未选侧）；第二遍增益后加中置联合硬钳 `0.7071*(L+R)`，前瞻平滑/部分掩码下中置恒 ≤ 门限。未选侧单声道门限硬钳仍按 R-02 跳过（mask 外声道真直通）。`smoke_limiter_final_gate.py` [8] 新增部分掩码/前瞻阶跃瞬态/R-02 回归；引擎构建、limiter/MC smokes、`dsp_boundary` 17 项全 PASS。 |
| RV22-ENG B-09 deesser 默认 -26dB 漂移 | **登记不改（owner 2026-12-24 确认）** | `dsp_deesser.cpp` 注释注明 0.021dB 已知漂移，不改默认。 |
| RV22-ENG B-10 quad/6.1 边角 | **待裁定（2026-12-24 已解释）** | 6.1 BC 折入/写出已修；7.1 后环绕已随 L-9 重标定（BL=(L−R)×0.5、BR=(R−L)×0.5）；quad 4ch 后环绕仍取侧向差信号（听感口径，未单独改）。已向 owner 解释，待定。 |
| RV22-ENG B-12 granularity 映射 | **登记不改（待裁定，2026-12-24 已解释）** | P-114 已补记行为变化与上游原装 bug；改映射属裁定。已向 owner 解释，待定。 |
| RV22-ENG C-08 telemetry 降级陈旧 | **已修（代码）** | `ApoEngineHost.cpp` 降级清尾+回盖版本；已部署旧 APO 无此代码属不可改残余。 |
| RV22-ENG-02/03/04/05/06/07/08/09/10/11 | **已修** | P-123 双表（`bd988976`）、ENG-03 流边界（`ecec1e30` / `d9e9566a`）、ENG-04 删源保留（`ad1a8e04`）、ENG-05 Linux ctest（`712756a7`）、ENG-06/07 deesser 掩码/NaN（`dde97326`）、ENG-08 L-9 矩阵环绕系数重标定（`e69854cd`；单声道总功率 2.5× 未单独归一，属 L-9 听感口径裁定结果）、ENG-09 P-116/118/119（`dde97326`）、ENG-10 P-117（`dde97326`）、ENG-11 P-118 六阶 scHpf（`dde97326`）。 |
| RV18-ENG 17 RT 尖峰 | **已修** | `3b20d78f`（P-124）空间音效 RT 预算收敛；实测 ch2 HRIR 164.8→96.0us、ch8 210.1→135.6us；smoke_spatial* / dsp_boundary PASS。 |
| RV18-ENG 21 layout/output 立即生效 | **待裁定（设计项，2026-12-24 已解释）** | layout 死读已删；`channels.layout` / `spatial.output` 立即生效与几何代际绑定不一致仍属设计项（并入几何快照），登记跳过。已向 owner 解释，待定。 |
| RV18-ENG 24 5.1.2 引擎层 layout=1 | **待裁定（2026-12-24 已解释）** | bit8/9 无引用掩码已删；引擎仍接受 `channels.layout=1`（`engine_param_table.h:1019-1040`，需 8ch+离散）；UI 已移除 5.1.2。是否移除引擎接受待裁定。 |
| RV18-ENG 30 PATCHES 登记 | **已闭合（本轮）** | P-097/P-103 补 `dynamic.c` 标记；P-006/P-046 补标准标记；P-008/P-009 补 superseded 附录（P-060 取代）；P-031/P-041/P-042/P-043/P-101..105/P-113 收录口径明示为非 legacy；反向核对无 legacy 条目缺标记；`patch_id_scan` / `smoke_d6_patch_ids` PASS。 |
| RV18-ENG 34 race 采纳断言 | **已修** | `chain_order_race_test.cpp` 有 adopted 断言；`multimodal_eq_concurrency_test.c` 有 `iirRtSet` 采纳断言。 |
| RV18-ENG 36 Dart「50 个 band 键」注释 | **已修（本轮）** | `audio_isolate_asio.dart` 与 `asio_params_payload_size_test.dart` 注释改「56 个 band 键」。 |
| RV18-ENG 19 inflight 只留痕 | **按设计关闭** | 注释已对齐（B-13）。 |
| RV22-TLS-02 strict 未启用 | **待裁定（2026-12-24 已解释）** | 冒充 SKIP 已修；CI J3 仍裸 `python3 test/runner.py --smoke`，`tools/run.py` verify 仍把全跳过 rc=2 当 SKIP 继续；strict 未启用。已向 owner 解释，待定。 |
| RV22-TLS-12 QUARANTINED 到期转失败 | **登记跳过（待裁定）** | `QUARANTINED` 已改 dict 带复核日期 2027-01-22+跟踪标注，到期只点名不判红。 |
| RV22-TLS-15 bootstrap_apo_slots 登记 CI | **登记跳过** | 一次性工具，未进 registry/CI；文件头已明示一次性。 |
| RV22-TLS-152 计数下限量级 | **待裁定（2026-12-24 已解释）** | 原子 copy、陈旧清理、手工条目警告已修（`dfda7da0`）；下限仍仅 >0（残缺源个位数仍可覆盖），`--allow-empty` 可放行。已向 owner 解释，待定。 |
| RV22-TLS-38 push_via_api 残余 | **已修** | `dfda7da0`：fetch 后第二次干净复核 + ignored→tracked 预检。 |
| RV22-MISC-07 AOCI 生成物脱节 | **按任务跳过** | AOCI 按 owner 裁定只按需维护；基线混入未跟踪文件/旧路径问题未处理。 |
| APP 中优先级修复计划残余 | **接受（owner 2026-12-24 裁定）** | 两项残余接受现状：`audio_isolate_apo` 源 stamp 不检测「内容变化且 size/mtime 被手工还原」的极端替换；`PathMemory` 本地篡改仍可扩大授权来源。更优方案见 §四。 |
| 12-18 审查 M-22 多段按平台/audioMode | **待裁定（2026-12-24 已解释）** | Android 分频态显式退出已加；平台门控保留，按 `audioMode` 放开待产品裁定。已向 owner 解释，待定。 |
| 12-18 审查 ENG-14 ASIO 字符串参数 | **已修（2026-12-24）** | 参数块升 v3（65536 字节，payload 区仍 64..8191/cap 8127），块尾 6 个定长字符串槽承载 `eq.curve` / `arbmag.string` / `liveprog.code` / `liveprogmc.code` / `convolver.ir.path` / `ddc.load`；Dart 发布者在 seqlock 奇数窗口写槽+有效位图+长度，驱动快照后交 loader 按槽 id 变更应用（NUL 结尾文本，未变不重发）。`smoke_asio_string_params.py` 三方契约、`smoke_asio_driver_params.py` 布局、`smoke_asio_driver.py` 端到端 `liveprog.code` 槽（增益 0.5 实测）均 PASS；`asio_string_slots_test.dart` 8 项 PASS。 |
| 12-18 审查 APP-11 / M-4 / M-6 / M-16 / APP1-12 | **已修** | 12-22 复核已确认（5.1.2 移除、telemetry v9、timeconstant 退役、VST2 真闭、ADR-016）。 |

## 三、结论

- 12-22 完整审查 132 条中，高 7 条全部已修；中/低危主体已修。
- 2026-12-24 本轮闭合：RV22-ENG A-07（limiter 中置/前瞻硬钳完整修复）、12-18 ENG-14（ASIO 字符串槽 v3）、
  RV22-APP-47（不做旧预设兼容）、RV18-APP-07（经典模式取消逐段权重入口）、RV22-ENG B-09（登记不改）、
  APP 中优先级两项残余（接受现状，更优方案见 §四）。
- 剩余待裁定/设计项/登记不改：APP-13、APP-24、ENG B-10、ENG B-12、ENG 21、ENG 24、TLS-02、TLS-12、TLS-15、
  TLS-152、MISC-07 AOCI、M-22；APP-14 按 owner 裁定留待残留项完成后单开。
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
- **RV22-APP-14**：按 owner 裁定，残留项完成后单开；本轮不动。
