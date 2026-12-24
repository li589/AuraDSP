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
| RV22-APP-47 comp.timeconstant 旧预设兼容 | **待裁定** | App 无 `timeconstant` 迁移；出厂预设已无该键（`p2_multiband_contract_test.dart` 钉住）；旧用户预设仅含该键时 attack/release 回落默认。建议发行说明注明或恢复只读迁移。 |
| RV18-APP-07 compGains 逐段权重入口 | **部分** | 零权重警告+恢复按钮已落地（`comp_card.dart`）；逐段权重编辑入口未恢复，`compressor_ui_contract.dart` 注释明示另列裁定。 |
| RV22-APP-13 插件信任 symlink TOCTOU | **登记存疑** | `plugin_manager.dart` 已解析真实路径+形态白名单+根内校验；symlink TOCTOU 未展开。 |
| RV22-APP-14 同步读阻塞音频 isolate 控制路径 | **仍开（架构项）** | `apo_transit.dart` 仍 `readAsBytesSync`（有界读/哈希复验）；同步读未移出音频 isolate。 |
| RV22-APP-24 用户目录只读锁语义 | **待裁定** | canonical 去重已修（`1993da92`）；用户目录被只读锁的语义（聚合但可移除）未改。 |
| RV22-APP-46 桌面 golden 基线 | **已修** | `63e83ab3` 再生（home/liveprog 目检，其余三张逐字节一致）；`AURA_GOLDEN_ENFORCE` 仍未进 CI（M-13 待裁定）。 |
| RV22-APP-48..54 / 39..44 / 25..38 / 19..24 / 12..18 / 01..11 | **已修** | 对应 12-22 修复批提交（`37262ac9` / `3b28143c` / `70686073` / `8f28b2c8` / `9eb67368` / `c1e44253` / `3962a5f1` / `34741a52` / `3dc2d46d` / `90987ba2` / `d3d940cc` / `359bc786` 等）；RV22-APP-47 除外。 |
| RV22-ENG A-07 limiter 中置/前瞻硬钳 | **部分** | `center_follows` 已加（任一前置入掩码即中置检波，未选侧 g=1 计入）；前瞻模式掩码外声道延迟对齐后 `continue` 跳过门限硬钳；未选侧单独超限压不动属已知边界（失真取舍待裁定）。 |
| RV22-ENG B-09 deesser 默认 -26dB 漂移 | **登记不改** | `dsp_deesser.cpp` 注释注明 0.021dB 已知漂移，不改默认。 |
| RV22-ENG B-10 quad/6.1 边角 | **部分** | 6.1 BC 折入/写出已修；7.1 后环绕已随 L-9 重标定（BL=(L−R)×0.5、BR=(R−L)×0.5）；quad 4ch 后环绕仍取侧向差信号（听感口径，未单独改）。 |
| RV22-ENG B-12 granularity 映射 | **登记不改（待裁定）** | P-114 已补记行为变化与上游原装 bug；改映射属裁定。 |
| RV22-ENG C-08 telemetry 降级陈旧 | **已修（代码）** | `ApoEngineHost.cpp` 降级清尾+回盖版本；已部署旧 APO 无此代码属不可改残余。 |
| RV22-ENG-02/03/04/05/06/07/08/09/10/11 | **已修** | P-123 双表（`bd988976`）、ENG-03 流边界（`ecec1e30` / `d9e9566a`）、ENG-04 删源保留（`ad1a8e04`）、ENG-05 Linux ctest（`712756a7`）、ENG-06/07 deesser 掩码/NaN（`dde97326`）、ENG-08 L-9 矩阵环绕系数重标定（`e69854cd`；单声道总功率 2.5× 未单独归一，属 L-9 听感口径裁定结果）、ENG-09 P-116/118/119（`dde97326`）、ENG-10 P-117（`dde97326`）、ENG-11 P-118 六阶 scHpf（`dde97326`）。 |
| RV18-ENG 17 RT 尖峰 | **已修** | `3b20d78f`（P-124）空间音效 RT 预算收敛；实测 ch2 HRIR 164.8→96.0us、ch8 210.1→135.6us；smoke_spatial* / dsp_boundary PASS。 |
| RV18-ENG 21 layout/output 立即生效 | **部分（设计项）** | layout 死读已删；`channels.layout` / `spatial.output` 立即生效与几何代际绑定不一致仍属设计项（并入几何快照），登记跳过。 |
| RV18-ENG 24 5.1.2 引擎层 layout=1 | **部分（待裁定）** | bit8/9 无引用掩码已删；引擎仍接受 `channels.layout=1`（`engine_param_table.h:1019-1040`，需 8ch+离散）；是否移除待裁定。 |
| RV18-ENG 30 PATCHES 登记 | **已闭合（本轮）** | P-097/P-103 补 `dynamic.c` 标记；P-006/P-046 补标准标记；P-008/P-009 补 superseded 附录（P-060 取代）；P-031/P-041/P-042/P-043/P-101..105/P-113 收录口径明示为非 legacy；反向核对无 legacy 条目缺标记；`patch_id_scan` / `smoke_d6_patch_ids` PASS。 |
| RV18-ENG 34 race 采纳断言 | **已修** | `chain_order_race_test.cpp` 有 adopted 断言；`multimodal_eq_concurrency_test.c` 有 `iirRtSet` 采纳断言。 |
| RV18-ENG 36 Dart「50 个 band 键」注释 | **已修（本轮）** | `audio_isolate_asio.dart` 与 `asio_params_payload_size_test.dart` 注释改「56 个 band 键」。 |
| RV18-ENG 19 inflight 只留痕 | **按设计关闭** | 注释已对齐（B-13）。 |
| RV22-TLS-02 strict 未启用 | **部分（待裁定）** | 冒充 SKIP 已修；CI J3 仍裸 `python3 test/runner.py --smoke`，`tools/run.py` verify 仍把全跳过 rc=2 当 SKIP 继续；strict 未启用。 |
| RV22-TLS-12 QUARANTINED 到期转失败 | **登记跳过（待裁定）** | `QUARANTINED` 已改 dict 带复核日期 2027-01-22+跟踪标注，到期只点名不判红。 |
| RV22-TLS-15 bootstrap_apo_slots 登记 CI | **登记跳过** | 一次性工具，未进 registry/CI；文件头已明示一次性。 |
| RV22-TLS-152 计数下限量级 | **部分（待裁定）** | 原子 copy、陈旧清理、手工条目警告已修（`dfda7da0`）；下限仍仅 >0（残缺源个位数仍可覆盖）。 |
| RV22-TLS-38 push_via_api 残余 | **已修** | `dfda7da0`：fetch 后第二次干净复核 + ignored→tracked 预检。 |
| RV22-MISC-07 AOCI 生成物脱节 | **按任务跳过** | AOCI 按 owner 裁定只按需维护；基线混入未跟踪文件/旧路径问题未处理。 |
| APP 中优先级修复计划残余 | **仍开（已登记）** | `audio_isolate_apo` 源 stamp 不检测「内容变化且 size/mtime 被手工还原」的极端替换；`PathMemory` 本地篡改仍可扩大授权来源（若需彻底不信任本地持久化来源，应改为只接受 builtin 引用并要求用户每次重新选择）。 |
| 12-18 审查 M-22 多段按平台/audioMode | **部分（待裁定）** | Android 分频态显式退出已加；平台门控保留，按 `audioMode` 放开待产品裁定。 |
| 12-18 审查 ENG-14 ASIO 字符串参数 | **仍在** | Dart 载荷仍只发 `graph.order` + `comp.bandpack`；`eq.curve` / `arbmag.string` / `liveprog.code` / `liveprogmc.code` / `convolver.ir.path` / `ddc.load` 六项在虚拟 ASIO 下恒跑默认；无 UI 明示；契约 smoke 仍只验子集方向。 |
| 12-18 审查 APP-11 / M-4 / M-6 / M-16 / APP1-12 | **已修** | 12-22 复核已确认（5.1.2 移除、telemetry v9、timeconstant 退役、VST2 真闭、ADR-016）。 |

## 三、结论

- 12-22 完整审查 132 条中，高 7 条全部已修；中/低危主体已修，剩余为**少量待裁定/设计项/登记不改**：
  APP-47、APP-24、ENG A-07 前瞻硬钳、ENG B-10 quad、ENG B-12、ENG 21、ENG 24、TLS-02、TLS-12、TLS-15、
  TLS-152 下限量级、MISC-07 AOCI、M-22、ENG-14、APP-07 逐段入口、APP-13 symlink TOCTOU、APP-14 同步读、
  APP 中优先级两项残余。
- 本轮顺手闭合：RV18-ENG-30 PATCHES 反向核对（补标记/superseded/收录口径）、RV18-ENG-36 注释（50→56）。
