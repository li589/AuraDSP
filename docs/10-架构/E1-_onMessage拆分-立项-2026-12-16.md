# E1 立项：`_onMessage` 拆分（2026-12-16，owner 裁定立项）

登记出处：`docs/30-审查/全量代码审查与硬置入特判排查-2026-10-24.md` 的 E1 条；
归属 2026-12-16 经业主确认（= Dart 侧 `_onMessage`，非 C++ 组同号项）后立项。

> **状态：已实施完成（2026-12-16，TDD）**——`_onMessage` 从 1891 行降到 65 行，
> 8 个事件族方法齐备，12 项 E1 契约测试全绿（`test/e1_onmessage_split_test.dart`）。
> 实施提交：`86a0d4ad`(S1) · `6a823f47`(S2) · `0acd19b2`(S3) · `39b3c599`(S4)
> · `4c875dda`(源码扫描测试适配)。详见 §八「实施记录」。
>
> ~~本文件只立项与定计划。开工需 owner 另行排期确认；不建议与其他重构同轮。~~（已开工）

---

## 一、背景与现状

### 1.1 现状实测（2026-12-16）

`app/auradsp_app/lib/core/state/state_events.dart` 内 `extension StateEvents on AppModel`
的 `_onMessage`：

| 项 | 值 |
|---|---|
| 文件总行数 | 2158 |
| `_onMessage` 起止 | L78 .. L1968（**≈1891 行**） |
| case 数 | **55**（`_onMessage` 的 switch 内；全文件 57 = 此 55 + 另一 switch 的 `convolver`/`ddc` 两个） |
| 2026-10-24 审查时 | 980 行 / 35 case（**两个月涨了 1.9 倍**） |

### 1.2 case 按事件族分布（实测）

| 事件族 | case 数 | 行数合计 | 说明 |
|---|---|---|---|
| **params** | 1 | **590** | 引擎参数回读全量应用到 AppModel 字段（`raw['xxx']` → `xxx = ...`）|
| **vb/asio** | 11 | 413 | `vbstatus` / `asiostatus` / `capturestatus` / `vaiostatus` / `vaiodetect` / `asiodrivers` / `wasapiLost` / `wasapiError` / `outRecovering` / `outRecovered` / `asioPayloadTruncated` |
| **iso/lifecycle** | 10 | 322 | `isoReady` / `ready` / `linuxstatus` / `state` / `playing` / `sourceStartFailed` / `sourcepos` / `fatal` / `localBackendState` / `error` |
| **plugin** | 27 | 281 | `pluginScanProgress` / `pluginScanned` / `pluginList` / `pluginLoaded` / … / `pluginSlotStatus` / `apoPluginStatus` … |
| **telemetry** | 2 | 184 | `apotelemetry`（164 行）/ `enginevalues` |
| **viz** | 1 | 166 | 帧数据 + 代际校验 + 拒绝计数 |
| **paramResult** | 1 | 65 | 参数回执 |
| **liveprog/arbmag** | 2 | 22 | |
| **convolver/ddc** | 2 | 3 | |

**归属**：`_onMessage` 在 `extension StateEvents on AppModel` 里（P3 拆分产物，`
state.dart` 的 part 文件）。

### 1.3 为什么要拆（问题陈述）

1. **方法级失控**：1891 行 / 55 case 的单方法，任何修改都要在 2000 行里定位；
2. **单方法内跨 9 个事件族**：改 viz 要读 vb/asio 的注释才知道为什么；改 plugin
   要在 281 行的 plugin 区跳来跳去；
3. **每次改动风险面大**：switch 里几十个 `break`；漏一个 `break` 会 fall through
   到下一 case；`return` vs `break` 语义混用（`case 'params'` 里有 `break`，而
   部分 case 用 `return` 提前退出）—— 重构时极易引入细微行为差异；
4. **测试难以针对性覆盖**：想测「apoPluginStatus 处理」必须从 `_onMessage` 全量入口
   进 → 每个单测都跑一遍大 switch 的顶部（disposed 检查、switch）。

### 1.4 已有同型先例（可直接复用）

`state.dart` 的 **P1–P7 拆分**（`docs/20-执行/state-dart拆分方案-2026-10-22.md`）已把
```
state.dart（4368 行）→ state_models / state_core / state_events / state_session /
state_chain / state_effects / state_eq / state_audio_modes / state_audio_pipeline /
state_audio_linux ...
```
全部机械搬运零逻辑改动，且**每一批有验证**（analyze 0 + flutter test 全量）。
**注意**：P3 只把 `_onMessage` 从 AppModel 类体搬进 part，没有拆它的内部——**本项
是 P3 的延续（拆 `_onMessage` 的方法体）**。

---

## 二、拆分设计

### 2.1 目标结构（按事件族分方法）

`state_events.dart` 内的 `_onMessage` 变成**分发器**（~40 行），各事件族分到**私有方法**：

```
extension StateEvents on AppModel {
  void _onMessage(dynamic raw) {          // 分发器（保留 switch）
    if (_disposed || raw is! Map) return;
    switch (raw['evt'] as String?) {
      case 'isoReady': ... _handleIsoLifecycle(raw); break;
      ...
    }
  }

  // 按事件族拆出的私有方法（都在同一个 extension 内，零新文件）
  void _onIsoLifecycle(Map raw) { ... }    // isoReady/ready/linuxstatus/state/playing/...
  void _onParams(Map raw) { ... }          // params（590 行）
  void _onParamResult(Map raw) { ... }
  void _onViz(Map raw) { ... }             // viz（166 行）
  void _onTelemetry(Map raw) { ... }       // apotelemetry / enginevalues
  void _onPluginEvent(Map raw) { ... }     // 27 个 plugin case
  void _onBackendStatus(Map raw) { ... }   // vbstatus / asiostatus / capturestatus / ...
  void _onMiscEvent(Map raw) { ... }       // liveprog / arbmag / convolver / ddc
}
```

**核心约束：逐字搬运（不重命名、不改注释、不加空行）。** 保持与 P1–P7 一致的做法：

- 原来 `case 'xxx':` 里的每一条语句**逐字**搬入对应方法；
- 分发器里每个 `case` → 一个方法调用 + `break;`
- **保留原有注释**（如 P-032、P-031、B4 对账等）—— 它们在 case 内，随代码搬走。

### 2.2 分桶（按实测行数）

| 方法 | case | 行数 | 优先级 |
|---|---|---|---|
| `_onParams(raw)` | `params` | 590 | **P0（最大单一 case）** |
| `_onPluginEvent(raw)` | 27 个 plugin case | 281 | P1 |
| `_onViz(raw)` | `viz` | 166 | P1 |
| `_onTelemetry(raw)` | `apotelemetry` + `enginevalues` | 184 | P2 |
| `_onBackendStatus(raw)` | 11 个 vb/asio case | 413 | P1 |
| `_onIsoLifecycle(raw)` | 10 个 lifecycle | 322 | P2 |
| `_onParamResult(raw)` | `paramResult` | 65 | P3 |
| `_onMiscEvent(raw)` | `arbmag`/`liveprog`/`convolver`/`ddc` | 25 | P3 |

### 2.3 分阶段（每阶段可独立提交）

| 阶段 | 内容 | 门禁 |
|---|---|---|
| **S1** | `_onViz` + `_onParams`（两块最大，且无跨 case 共享局部变量） | `flutter analyze` 0 + `flutter test test/` 全量 + 决策相关单测 |
| **S2** | `_onPluginEvent` + `_onBackendStatus`（plugin 27 个 case 挨得近，一起拆） | 同上 |
| **S3** | `_onIsoLifecycle` + `_onTelemetry` | 同上 |
| **S4** | `_onParamResult` + `_onMiscEvent` + 分发器瘦身到 < 80 行 | 同上 + `_onMessage` 行数断言（可选，防回升） |

### 2.4 注意事项（读代码得出）

1. **`case 'params'` 的 `break` 前缀**：有 `if (rootEffectAttached) break;` —— 搬入
   `_onParams(raw)` 后 `break` 变成 `return`（方法体内不再 switch），语义等价。
   **每一处 case 内的 `break`（早退）都要改成 `return`** —— 这是拆方法的高风险点。
2. **不要在分发器里加 `if`**：保持 switch 与现在完全一致（省去"改造"的风险）。
3. **`_onMessage` 顶部 `if (_disposed || raw is! Map) return;`** 留在分发器；
   各 `_onXxx` 方法内**不再重复检查**（调用方已保证）。
4. **变量作用域**：case 内声明的局部变量在拆成方法后自然成为局部变量，**不跨 case
   共享**（需在 S1 前的机械检查确认无共享——2026-12-16 粗看无共享；实施时先跑一次
   `dart analyze`，若 `unused_local_variable` 报错说明有）。

---

## 三、验收标准

1. `flutter analyze lib` **0 issue**；
2. `flutter test test/` 全量通过（与改动前一致）；
3. 分发器内 switch 的 case 数量 = 55（与拆分前一致；全文件 57 含另一 switch 2 个）；
4. `_onMessage` 本体 ≤ 120 行（拆分前 1891 行；实际做到 65 行）；
5. 行为不变：不新增逻辑、不改注释、不改字段状态。

---

## 八、实施记录（2026-12-16，TDD 完成）

### 8.1 提交

| 阶段 | 提交 | 内容 |
|---|---|---|
| S1 | `86a0d4ad` | `_onParams` + `_onViz`；新建 `test/e1_onmessage_split_test.dart` |
| S2 | `6a823f47` | `_onPluginEvent`（27 case）+ `_onBackendStatus`（11 case），内层 switch |
| S3 | `0acd19b2` | `_onIsoLifecycle`（10 case）+ `_onTelemetry`（2 case） |
| S4 | `39b3c599` | `_onParamResult` + `_onMiscEvent`（arbmag/liveprog）；分发器压成单行 65 行 |
| 测试适配 | `4c875dda` | 2 处源码扫描测试改看新位置（V-01 ready / APP1-18 vaio 窗口） |

### 8.2 数字

| 项 | 拆前 | 拆后 |
|---|---|---|
| `_onMessage` 方法体 | 1891 行 | **65 行** |
| 事件族方法 | 0 | 8（`_onParams`/`_onViz`/`_onPluginEvent`/`_onBackendStatus`/`_onIsoLifecycle`/`_onTelemetry`/`_onParamResult`/`_onMiscEvent`） |
| 分发器 case 数 | 55 | 55（不变） |
| `state_events.dart` 总行数 | 2158 | 2212（多了 8 个方法壳与内层 switch 壳；2026-12-17 复核订正：原 2718 有误，E1 六个提交实测 2168/2260/2300/2212/2212/2212，从未出现 2718） |

### 8.3 关键决定（实施中发现）

1. **多 case 的族方法必须带内层 switch**：第一版把 27 个 plugin case 体平铺
   进一个方法 → 第一个 case 的 `return;` 后就返回，后面的 case 根本不执行
   （`ui_event_dedup_test` 的 `pluginPdcSync` 立刻报 Null cast 抓住）。v2 改
   `switch (raw['evt'] as String)` 内层分发。
2. **break 处置是作用域感知的**：每个 case 末尾的终结 `break;` 被删除（Dart 3
   非空 case 隐式 break，不落穿）；早退 `break;` 改 `return;`（共 17 处，全部
   在 switch/if 层），`for/while` 循环体内的 `break;` 保持（viz 的 PCM 校验循环
   里有 2 处）。2026-12-17 复核订正。
3. **单 case 族**：`_onParams`/`_onViz` 直接搬运为方法体（**没有**内层 switch）；
   只有 `_onParamResult` 保留 switch 壳（历史批次差异，2026-12-17 复核订正）。
4. **分发器压单行**：`case 'x': _onX(raw); break;` 一行——否则 55 × 3 行
   会超过 160 行目标。

### 8.4 验证

- `flutter analyze lib`：No issues
- `test/e1_onmessage_split_test.dart`：**12 pass / 0 skip**
  （结构契约：`_onMessage` ≤160 行、8 族方法齐备、case 数 55；
  行为契约：params / viz / pluginPdcSync / vbstatus / playing / enginevalues / 未知 evt）
- 全量 dart 测试 205 文件逐文件跑：**201 pass，4 fail 均为 pre-existing**
  （`desktop_golden_baseline_test`、`narrow_pages_test`、`installed_layout_tools_test`
  的 showSnackBar 项、`generated/recorded_2026_12_07_test`（已知 QUARANTINED））——
  已用 pre-E1 worktree `3cfe43b9` 复核同样失败。

### 8.5 遗留

- 8 个事件族方法内部仍是搬运的原代码（未进一步拆子逻辑）——本项只做「_onMessage
  变成分发器」的既定目标。

---

## 四、风险

| 风险 | 影响 | 缓解 |
|---|---|---|
| `break` 误留（没改成 `return`）→ 变语法错误（在方法体内） | 编译失败 | analyze 立即报 |
| case 间 fall-through（原本故意不写 break 落到下一个 case） | **关键** | 先做一次「每个 case 末尾是否 break/return」的机械统计，若有 fall-through 则保留原样 |
| extension 成员访问 | 无 | 同一 extension 内，成员都在作用域 |
| 漏规则 | 回归 | 用现有测试全量做回归（当前 400+ dart 测试） |

---

## 五、不做

- 不改分发器结构（仍 switch）
- 不做事件对象化/策略模式等大架构翻新（那是另一项）
- 不新增文件（全部留在 `state_events.dart` 内）
- 不填新测试（除非发现真的覆盖缺口，另记）

---

## 六、工作量

| 阶段 | 估时 |
|---|---|
| S1（viz + params） | 0.5 天 |
| S2（plugin + backendStatus） | 0.7 天 |
| S3（isoLifecycle + telemetry） | 0.5 天 |
| S4（paramResult + misc + 分发器） | 0.3 天 |
| **合计** | **约 2 天** |

---

## 七、关联

- `docs/20-执行/state-dart拆分方案-2026-10-22.md`（P1–P7，本项是其 P3 的延续）
- `docs/30-审查/全量代码审查与硬置入特判排查-2026-10-24.md`（E1 原始登记）
- `docs/30-审查/未决任务复核-2026-10-31.md`（§3.7 归属存疑；2026-12-16 已确认归属）
- `docs/40-回顾/未完任务回顾记录-2026-12-13.md`（§二 E1 行已标注「2026-12-16 立项」）
