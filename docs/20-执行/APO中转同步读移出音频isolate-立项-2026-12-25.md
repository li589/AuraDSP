# APO 中转同步读移出音频 isolate（RV22-APP-14）立项与实施记录

> 日期：2026-12-25
> 依据：`docs/30-审查/review-2026-12-22/residual-recheck-2026-12-24.md` §二/§四，
> owner 2026-12-24 裁定：RV22-APP-14 残留项完成后单开。
> 前置：`34741a52` 已修 symlink 源解析、未知扩展名结构化拒绝、有界读防大小 TOCTOU；
> 本项处理残留的「同步读阻塞音频 isolate 控制路径」。

## 1. 现状问题

- 音频 isolate 控制路径上，`ApoParamPublisher.onString` 对 `convIrPath` / `ddcLoad`
  直接调用同步 `_convertFileEffect` → `ApoTransit.transitFileEffect`；后者在音频
  isolate 线程内执行 `statSync`、`openSync`/`readSync`、SHA-256、`writeAsBytesSync`、
  `renameSync` 等同步文件 I/O。
- `flushAll` 在 `apopublish` / 映射新建时同步转换镜像中的全部文件效果；`onString`
  每次换 IR/DDC 也同步转换。文件效果上限 64 MiB，大文件复制/哈希可阻塞音频 isolate
  事件循环数百毫秒，期间 WASAPI 泵无法按时运行，存在 underrun 与参数下发延迟。
- `maybeCollectApoOrphans` 在 `apopublish` 后调用同步 `ApoTransit.collectOrphans`，
  目录枚举、`statSync`、删除同样在音频 isolate 控制路径上执行。
- 现有 `_fileEffectConvertCache` 与 `ApoTransit._copiedMtimeUs` 都在音频 isolate
  进程内；把中转移到 worker 后必须保留「源未变/目标未变不重复复制」的缓存语义，
  同时不能把同步 `stat`/哈希校验留在音频 isolate。

## 2. 设计决策

### 2.1 文件效果中转离线程

- `ApoTransit.transitFileEffectOffThread` 用 `Isolate.run` 启动一次性 worker
  `_transitFileEffectWorker`，在 worker 内执行 `_transitFileEffectImpl(log: false)`；
  音频 isolate 只等待 Future，事件循环让给音频泵。
- worker 在转换前后各取一次 `sourceStamp`，最多尝试 2 次；源在复制期间变化时
  不把旧字节副本绑定到新身份，仍不稳定则返回 `source changed during transit`。
- 缓存提示：调用方把上次成功的 `effective` 路径与源身份戳（size/modifiedUs/
  changedUs）传给 worker；worker 先校验源戳一致、`size <= maxBytes`，再调用
  `verifyTransitCopy`（普通文件 + 哈希名 + size + mtime/哈希复验）确认目标副本
  仍可信，命中则直接返回，不重复复制。源覆盖、目标删除/截断/同尺寸覆写都会
  落到重新中转自愈。
- `rootPrepared` 缓存：首次 worker 完成 `_ensureRoot`（含 LocalService ACL 授予）
  后回传 `rootPrepared: true`，发布者缓存；后续 worker 跳过 icacls。若中转根
  目录被外部删除后重建，`_ensureRoot` 检测到目录原本不存在，仍重新授予 ACL。
- worker 内 `log: false` 关闭 `dbgLog`，避免多个 isolate 同时写同一调试日志文件
  破坏单写者行完整性；成功/失败由音频 isolate 侧汇总记一条日志。
- 同步 `transitFileEffect` / `transitPathFor` 保留给测试与兼容调用；生产音频
  isolate 控制路径改走 `transitFileEffectOffThread`。

### 2.2 发布者异步转换与全量 flush

- `ApoParamPublisher` 新增 `_transitRootPrepared`、`_flushRunning`/`_flushPending`、
  `_fileEffectSeq`、`_fileEffectInFlight`。
- `_convertFileEffectAsync(id, text)`：
  - 空串：递增该 id 序号、清掉该 id 在途任务、清缓存/引用/错误，返回 `''`；
  - 非空：同一 `(id, text)` 且序号仍为当前值时复用 in-flight Future；否则递增
    序号启动新任务；
  - 任务完成时只有序号仍为当前值才更新 `_fileEffectConvertCache`、
    `_fileEffectTransit`、`_fileEffectErrors`；旧任务晚到不得覆盖新状态；
  - worker 抛错也转为结构化失败（清缓存/引用、记错误、返回 null），不产生
    未处理异步异常。
- `onString`：先更新 `_strMirror`；文件效果异步转换，完成后检查序号、`_ensure`，
  若 flush 在途则跳过直接写（由 flush 全量快照写最新镜像），否则在 `_writeSpan`
  内写本槽；非文件字符串仍同步写块。
- `onNumeric`：先按 `kApoNumParamTypes` 更新 `_mirror`，再 `_ensure`/写块，保证
  `redispatchChannels` 等未经过调用方镜像更新的路径也能被后续 flush 快照覆盖。
- `flushAll`：调度异步 `_runFlushLoop`；循环内先离线程转换文件效果，再检查
  `_strMirror` 文本与该 id 序号是否在转换期间变化（stale 则置 `_flushPending`
  重跑），最后在一个 `_writeSpan` 内写全量快照并置 `_hasFlushed`；异常记日志，
  `finally` 重置运行态并在仍有 pending 时重调度。
- `_writeString` 的字符串发布序号只在真正写槽时递增；flush 在途时抑制 `onString`
  的重复写，避免同一字符串重复推进序号。

### 2.3 孤儿回收离线程

- `ApoTransit.collectOrphansOffThread` 用 `Isolate.run` 启动 `_collectOrphansWorker`，
  worker 内调用 `collectOrphans(log: false)`；完成后清空音频 isolate 的
  `_copiedMtimeUs` 账本（worker 可能已删除副本，后续校验必须重新 stat/哈希）。
- `audio_isolate.dart` 的 `maybeCollectApoOrphans` 改为 `unawaited` 调用离线程
  回收，成功删除数 > 0 或 worker 失败时各记一条日志；`hasFlushed` keep-set
  守卫与 30 分钟节流不变。

### 2.4 测试与兼容

- 同步 API 保留；新增测试覆盖：
  - 异步发布者转换：源覆盖、目标删除、目标同尺寸覆写、源删除；同一 `(id, text)`
    在途复用；旧转换晚到不覆盖新状态；空串清除使在途转换失效；
  - 离线程中转：symlink 源、未知扩展名结构化拒绝；
  - 离线程孤儿回收：删除旧无引用条目、保留引用条目。
- 测试夹具修正（非掩盖生产失败）：
  - `apo_transit_gc_test.dart` 的 `_DelegatingFile` 补 `openSync` 委托：既有异步
    发布测试在 Windows 上因 `_readBoundedSync` 调用 `openSync` 而失败，属于测试
    夹具未实现 `File` 方法；
  - `apo_file_effect_cache_test.dart` 根内源断言改用 `Platform.pathSeparator`，
    修正 Windows 路径分隔符期望；
  - `apo_transit_gc_test.dart` 扩展名用例改用 `payload.wav` 验证目录点/`..` 不
    越根，并新增无扩展名 `payload` 被结构化拒绝的断言，对齐 `34741a52` 的
    「未知扩展名不剥除」口径。

## 3. 影响文件

- `app/auradsp_app/lib/engine/apo_transit.dart`
- `app/auradsp_app/lib/engine/audio_isolate_apo.dart`
- `app/auradsp_app/lib/engine/audio_isolate.dart`
- `app/auradsp_app/test/apo_file_effect_cache_test.dart`
- `app/auradsp_app/test/apo_transit_gc_test.dart`

## 4. 测试计划

1. `flutter analyze`。
2. `flutter test test/apo_file_effect_cache_test.dart test/apo_transit_gc_test.dart
   test/app1_ffi_resource_test.dart test/ui_event_dedup_test.dart`。
3. 相关 smoke：`smoke_apo_param_layout`、`smoke_apo_engch_truncate`；以及上一轮
   修复的 `smoke_android_hal_engine_host`、`smoke_spatial_fdn_removed` 回归。
4. 门禁：`check_doc_links`、`doc_path_scan`、`patch_id_scan`、`hardcoded_path_scan`、
   `l10n_freshness`、`abi_consistency`、`gen_param_contract --check`、
   `gen_apo_param_layout --check`。
5. 行尾/空白：`git ls-files --eol -m` 无 `w/crlf`/`w/mixed`；
   `git -c core.whitespace=cr-at-eol diff --check`。

## 5. 风险与回退

- 每次转换启动一次性 worker isolate，有 isolate 启动开销；缓存提示避免源未变时
  重复复制，worker 仍会校验目标副本（离线程）。若 `Isolate.run` 基础设施失败，
  发布者按失败关闭写空串并上报 `transitFileError`，下一次参数变更重试。
- 异步顺序由每 id 序号、in-flight 复用与 flush stale 检查共同保证：旧任务晚到
  不覆盖新引用/错误；flush 在转换期间发现文本或序号变化会重跑，最终快照写最新
  镜像。
- `rootPrepared` 只跳过已确认存在的根的 ACL 授予；根被删除重建时重新授予。
- 无 ABI、共享块布局或数据格式变更；回退只需回滚本项提交。

## 6. 验证结果（2026-12-25）

- `flutter analyze`：No issues found。
- `flutter test test/apo_file_effect_cache_test.dart test/apo_transit_gc_test.dart
  test/app1_ffi_resource_test.dart test/ui_event_dedup_test.dart`：53 项全部 PASS。
- `python test/runner.py --smoke --only smoke_apo_param_layout,smoke_apo_engch_truncate
  --no-progress-ui`：PASS 2 / FAIL 0。
- 上一轮修复回归：`smoke_android_hal_engine_host`、`smoke_spatial_fdn_removed`
  PASS（`5160848f`）。
- 门禁：`check_doc_links`（1013 链接/0 缺失）、`doc_path_scan`、`patch_id_scan`、
  `hardcoded_path_scan`、`l10n_freshness`、`abi_consistency`、
  `gen_param_contract --check`、`gen_apo_param_layout --check` 全部 PASS。
- 行尾/空白：`git ls-files --eol -m` 全部 `w/lf`；`git -c core.whitespace=cr-at-eol
  diff --check` 无输出。
- 提交：`87afaa58`（代码/测试/方案文档）；复核记录与 memory 回写随后提交。
