# 几何代际纳入 layout / output（RV18-ENG 21）立项与实施记录

> 日期：2026-12-25
> 依据：`docs/30-审查/review-2026-12-22/residual-recheck-2026-12-24.md` §四/§五，
> owner 2026-12-25 裁定 **B**：把 `channels.layout` / `spatial.output` 纳入几何快照，
> 变更时请求新几何代际，RT 在块边界切换；单独立项实施。

## 1. 现状问题

- `channels.layout` 与 `spatial.output` 目前是普通参数：setter 直接写
  `h->p.channels_layout` / `h->p.spatial_output`，随后在控制线程立即
  `reset_channel_state` + `compute_latency`（`spatial.output` 还立即 `apply_comp`）。
- 它们不进入 `engine/geometry_snapshot.h` 的 pending/active 代际协议：
  - 没有新 `generation`，宿主 `auradsp_process_geometry` 的 `expected` 无法感知变化；
  - RT 在 `process_impl` / `dsp_spatial.cpp` 直接读 `h->p.*`，与控制线程写入并发，
    且切换瞬间控制侧已按新值重配、RT 仍按旧值处理，口径混跑；
  - 宿主（ASIO/VAIO/APO/VM/Android HAL）没有机会在块边界采纳新几何。
- `channels.layout=1` 已由 RV18-ENG-24 在引擎层拒绝，当前 layout 恒 0；但协议上仍需
  为未来布局预留同一几何通道，避免再次出现“参数直写、代际外挂”。

## 2. 设计决策

### 2.1 公共 ABI：保持 16 字节宿主可见投影

`auradsp_geometry` 继续为 `{generation, channels, mode}`（16 字节，ABI 仍为 2）：

- 宿主准备交织缓冲只需要 `channels`/`mode`；`layout`/`output` 不改变缓冲宽度。
- `layout`/`output` 纳入**引擎内部** `GeometrySnapshot`；任何几何字段变化都递增
  `generation`。`generation` 唯一标识完整几何（含 layout/output），因此宿主用
  `generation` 即可感知完整变化，不需要在公共结构体里重复字段。
- 避免 ABI 版本升级与全部驱动/FFI/ctypes 镜像的结构体迁移；`auradsp_engine.h`
  注释明确 `auradsp_geometry` 是宿主可见投影，layout/output 由 generation 覆盖。

### 2.2 内部快照与 pending/active 字段

`engine/geometry_snapshot.h`：

```cpp
struct GeometrySnapshot {
    uint64_t generation = 0;
    int32_t channels = 0;
    int32_t mode = 0;
    int32_t layout = 0;
    int32_t output = 0;
};
```

- `load_*_geometry_snapshot` / `publish_*_geometry_snapshot` 同步扩展 layout/output
  原子量，仍保持 generation=0 哨兵 + seq_cst 双读协议。
- `engine_internal.h` 的 `Params::channels_layout` / `Params::spatial_output` 作为
  **pending/requested** 值（参数 getter 立即返回请求值，与 `channels.mode/count`
  的 getter 口径一致）；新增 handle 字段 `active_layout` / `active_output` 作为
  **RT active** 值，只在块边界激活 pending 时更新。
- 控制侧延迟/压缩/混响路径继续读 pending（与 `pending_channels`/`pending_mode`
  既有口径一致）；RT 路径改读 active。

### 2.3 请求协议

`request_geometry_locked(h, channels, mode, layout, output, generation)`：

- 校验：channels ∈ {2,4,6,8}，mode ∈ {0,1}，layout == 0（ENG-24），output ∈ [0,2]。
- 与当前 pending 完整四元组相同 → 不制造新代，返回当前 pending generation。
- 任一字段变化 → `begin_geometry_publication` → 写 pending channels/mode 与
  `p.channels_layout`/`p.spatial_output` → channels 变化时更新 dyneq/exciter 默认
  掩码与 plugin hint → `compute_latency`、`reset_channel_state(h, next)`、已启用
  comp 则 `apply_comp` → `finish_geometry_publication`。
- `set_spatial_output` / `set_channels_layout` 改为调用该路径，不再直接写参数后
  立即重置；`hook_spatial_output` 删除。
- `set_channels_mode/count` 与公共 `auradsp_request_geometry` 传入当前 pending
  layout/output。公共 `auradsp_request_geometry` 在 channels/mode 与当前 pending
  相同时返回当前 pending generation（含 layout/output 变更），作为宿主参数应用后
  的刷新入口。

### 2.4 RT 块边界切换

`process_impl`：

- 加载完整 active/pending 快照（含 layout/output）。
- `expected` 匹配 active 或 pending 时比较 generation/channels/mode；由于 generation
  覆盖 layout/output，匹配 generation 即匹配完整几何。
- 匹配 pending 且不匹配 active 时激活 pending：更新 `channel_count`、
  `p.channels_mode`、`active_layout`、`active_output`，发布完整 active 快照；
  `claim_geometry_reset` 绑定新 generation，块首消费 `reset_channel_state_rt`。
- 无 expected 时，pending 与 active 任一字段不同即激活（本地 Dart 引擎走
  `auradsp_process`，下一块自动生效）。
- 宿主停留在旧 active 时，`expected == active` 保留旧代（ENG-24 契约）；layout/output
  变化同样要等宿主采纳新 generation 后才切换。

### 2.5 消费者口径

- RT：`process_impl` 的 binaural 判定读 `active_output`；`dsp_spatial.cpp` 读
  `active_layout`。
- 控制侧：`compute_latency`、`component_latency_ms`、`reverb_path_kind`、
  `apply_comp`、`engine_probe` 读 pending（`p.spatial_output` / `p.channels_layout`
  与 `pending_channels`/`pending_mode`）；tube 延迟分支中残留的
  `h->channel_count` 改 `h->pending_channels`，统一 pending 口径。

### 2.6 驱动/宿主刷新

参数面（`set_param`）变更 layout/output 后，引擎 pending generation 前进，但宿主
`requestedGeometry` 仍停在旧代。各宿主在参数应用后重新调用几何请求 helper，获取
当前 pending generation 并发布；helper 对“同代同 channels/mode”幂等返回成功：

- `AsioBridge`：`RequestBridgeGeometryLocked` 去掉同 channels/mode 早退；
  `asio_set_param` 成功后刷新；`ApplyParamsString` 末尾已有刷新。
- `VaioBridge`：`SetEngineGeometryLocked` 去掉早退；新增 `RefreshEngineGeometry`，
  在 `vaio_set_param` 非几何分支、`ApplyParamsString` 末尾、`ReplayMirroredParams`
  末尾调用。
- `ApoEngineHost`：`ApplyEngChResolution` 去掉早退，始终向引擎确认当前 pending 代；
  同代不重复计 applied。
- `AuraAsioDriver`：`RequestEngineGeometry` 去掉早退；`PullParamsFromBlock` /
  `FinishEngineSetup` 末尾已有刷新。
- `VmBridge`：`ApplyParamsString` 末尾与 `vb_set_param` 非几何分支调用
  `ApplyWorkGeometry(RequestedWorkChannels(), RequestedWorkMode())` 刷新各组代号。
- Android HAL：`setEngineParam` 对 `spatial.output` / `channels.layout` 成功后重钉
  `mPinned`；`reconfigureLocked` 重放参数后重钉，失败则保留旧实例。由于参数面转发
  不持数据面锁，`mPinned` 的 RT 读取走 seqlock 原子快照（`7124d99b`），避免重钉与
  `process` 并发撕裂。
- 本地 Dart 引擎走 `auradsp_process`（无 expected），下一块自动激活，无需改 FFI。

## 3. 影响文件

- 引擎：`engine/geometry_snapshot.h`、`engine/engine_internal.h`、
  `engine/auradsp_engine.cpp`、`engine/auradsp_engine.h`、
  `engine/engine_param_table.h`、`engine/chain/engine_chain.cpp`、
  `engine/dsp/dsp_spatial.cpp`。
- 宿主：`core/desktop/windows-drivers/bridge/asio_bridge/AsioBridge.cpp`、
  `core/desktop/windows-drivers/bridge/vaio_bridge/VaioBridge.cpp`、
  `core/desktop/windows-drivers/03_system_apo/ApoEngineHost.cpp`、
  `core/desktop/windows-drivers/04_asio_driver/AuraAsioDriver.cpp`、
  `core/desktop/windows-drivers/bridge/vm_bridge/VmBridge.cpp`、
  `core/android/hal/effect/AuradspEngine.cpp`。
- 测试：`engine/tests/geometry_atomic_test.cpp`、`engine/tests/dsp_boundary_test.cpp`、
  `test/smoke/smoke_spatial_binaural.py`；重生成
  `app/auradsp_app/test/fixtures/param_defaults_contract.g.dart`、
  `core/desktop/windows-drivers/03_system_apo/ApoParamIndex.h`、
  `app/auradsp_app/lib/engine/apo_param_index.dart`。

## 4. 测试计划

1. `geometry_atomic_test`：快照读写覆盖 layout/output；`spatial.output` 变化推进
   pending generation、active 在块边界才切换；宿主刷新调用返回新代；同值不制造新代；
   `channels.layout=1` 拒绝且不消耗代号；`expected` 旧代保留旧 active、新代激活。
2. `dsp_boundary_test spatial_geometry`：直接句柄检查 `active_output`/`active_layout`
   在块边界更新、pending 值立即回读、generation 递增。
3. `smoke_spatial_binaural.py`：6ch 双耳折叠下 `spatial.output` 0→2 的块边界切换；
   `expected` 旧代保留旧输出、新代激活新输出；同值/拒绝 layout 不推进代号。
4. 回归：引擎构建；`dsp_boundary_test` 相关模式；`smoke_spatial_binaural`、
   `smoke_spatial`、`smoke_config_and_matrix`、`smoke_geometry_pin`、
   `smoke_android_hal_engine_host`（若可构建）、驱动源码契约 smoke；Flutter
   `analyze` / 相关测试；生成器 `--check` 与门禁。

## 5. 风险与回退

- 公共 ABI 不变，驱动/FFI 结构体无需迁移；风险集中在宿主刷新遗漏导致旧代停留。
  各宿主刷新点均放在参数应用之后，且 helper 对同代幂等；Android HAL 重钉失败保留
  旧实例。
- 控制侧仍按 pending 口径准备延迟/comp/reverb，RT 按 active 口径处理；过渡窗口
  与既有 channels/mode 切换一致（宿主采纳新代前保留旧 active）。
- 回退：删除本项提交即可；无数据格式/ABI 变更。

## 6. 验证结果（2026-12-25）

- 引擎构建：`cmake --build --preset windows-x64-release --target auradsp_engine` OK。
- 引擎单测：`geometry_atomic_test` → `213 checks, 0 failures`；
  `dsp_boundary_test spatial_geometry` → `all checks passed`。
- 冒烟：`smoke_spatial_binaural`（含新增 output geometry 15 项）、`smoke_spatial`、
  `smoke_config_and_matrix`、`smoke_geometry_pin`、`smoke_vb_bridge_contract`、
  `smoke_vb_geometry_convergence`、`smoke_asio_driver_params`、
  `smoke_asio_driver_channel_map`、`smoke_apo_param_layout`、
  `smoke_apo_engch_truncate`、`smoke_apo_loadengine_clear`、
  `smoke_spatial_style_custom`、`smoke_android_hal_contract`、
  `smoke_android_jni_geometry` 全部 PASS。
- 驱动/桥单测：`vaio_geometry_test` → `21 checks, 0 failures`；
  `vm_parallel_test` → `allOk:true, geoOk:true, geoRan:true`。
- Android HAL 包装层：临时主机夹具验证 `spatial.output=2` 后 `mPinned` 换新代、
  下一块激活、`channels.layout=1` 拒绝不改钉、`reconfigure(96k)` 重放并重钉成功。
- Flutter：`flutter analyze` 0 issue；`param_contract_test`、`apo_multi_endpoint_test`、
  `channel_layout_retired_test`、`session_replay_coverage_test`、
  `pre_ready_param_queue_test` 全部 PASS。
- 门禁：`patch_id_scan`、`check_doc_links`、`doc_path_scan`、`hardcoded_path_scan`、
  `l10n_freshness`、`abi_consistency`、`gen_param_contract --check`、
  `gen_apo_param_layout --check` 全部 PASS。
- 既有失败（非本项引入）：`smoke_android_hal_engine_host` 的 W6/W7 三项
  （`W6 quad processed at full width`、`W6 last quad sample processed under foreign pending`、
  `W7 quad processed at full width after reset`）。原因：2026-12-22 `b383153f` 的
  L-9 真多声道粘滞路由把「四声道全 0.25」判为真多声道并走离散链，默认链直通，
  `changed_count` 为 0；本项未改该路由，HEAD 同样失败。
  `smoke_spatial_fdn_removed` 的 APO 序号表 417/418 失败亦为 HEAD 既有
  （Dart 表只含 active id，C 表含 `__retired_11`），本项仅重生哈希未改表内容。
- 提交：`dd7ea592`（代码/测试/生成物/方案文档）；`7124d99b`（Android HAL seqlock）；
  复核记录与 memory 回写随后提交。
