# RV27 B 区审查：engine/core 原生层

- 区间：`4976bc4f..662d20f5`（105 提交，分支 `feature/linux`，HEAD 实查 `662d20f5`）
- 范围：`engine/`、`core/`（含 APO host、三桥 native、ASIO 驱动、VAIO 桥 C++、Android HAL）；区间内触及该范围 26 个提交、42 文件（+2526/−574）
- 方法：`git log/diff` 逐重点提交读 diff + read 源码 + grep 全量核对（审计 grep 未用 head 截断）；只审查登记，未改代码、未 commit。AOCI_READ_MODE=NONE，未载入 AOCI。
- 发现计数：**高 0 / 中 4 / 低 6**，共 10 条。

## 发现

### RV27-B-01 [中] destroy 在途守卫未覆盖 plugin/hrtf 导出面
**【2026-12-29 复核已完成】** 已修：destroy 在途守卫覆盖 plugin/hrtf 导出面（提交 `c40c199da`；见修复总账）。
- 位置：`engine/auradsp_engine.cpp:231`（ControlCallGuard 定义）、`engine/plugins/integration/plugin_abi.cpp:157`、`engine/dsp/spatial/spatial_hrtf_import.cpp:172`
- 证据：`a27ffdb7` 的 ControlCallGuard 只装在 auradsp_engine.cpp 内 12 个入口；`auradsp_plugin_*`（约 30 个句柄入口）与 `auradsp_hrtf_load/clear/info` 无守卫、无 destroying 复检（全仓 grep `destroying` 仅 hrtf_load 一处 relaxed 读），已进入的长时 plugin_slot_load 与并发 destroy 仍可 UAF——恰是 M14 声称收口的「已进入控制调用」类。
- 需 user 裁定：否。纯工程补齐（守卫下沉共享头或 plugin_abi 入口统一加）；三桥路径已有 plugin 锁+stop try_lock 兜底，直连引擎 FFI 路径无。

### RV27-B-02 [中] ASIO quarantine abandon 重建与在途插件线程共享状态
**【2026-12-29 复核已完成】** 已修：ASIO quarantine 对齐 VAIO/VM 重试 stop 并隔离镜像/函数表（提交 `2271621a8`；见修复总账）。
- 位置：`core/desktop/windows-drivers/bridge/asio_bridge/AsioBridge.cpp:553`（start abandon）、`:804`（stop try_lock quarantine）
- 证据：VAIO/VM 的 H4 恢复是「重试 stop 清理成功才 start」，ASIO 仍走 WIN-03 的 abandon 整会话重建：插件卸载线程仍持 `g_pluginControlMutex` 操作旧引擎（泄漏不销毁，本身安全），但 `g_pluginMirror`/`g_pluginFns` 为桥级共享——旧线程在新会话 start 后写 mirror、`g_pluginFns.Resolve(新模块)` 与旧线程读函数表竞态，可污染新会话插件状态。
- 需 user 裁定：否。与 VAIO/VM 对齐为重试 stop，或 abandon 时隔离 mirror/fns 代际。

### RV27-B-03 [中] limiter A-07 中置补偿缩放 mask 外声道，与 R-02 裁定字面冲突且未见新裁定记录
**【2026-12-29 复核已完成】** 已修：limiter 中置补偿/联合硬钳只缩放 mask 内声道，未选侧按 R-02 真直通（提交 `3c8be4669`；见修复总账第四轮）。
- 位置：`engine/chain/engine_chain.cpp:2076`、`:2203`（`653f7e52`）
- 证据：R-02 owner 裁定为「前视下 mask 外声道真直通」（2026-12-09 销项）；A-07 前瞻半在 12-22 登记为「失真取舍，需裁定」，`653f7e52` 直接实施：中置补偿增益与联合硬钳同时缩放未选侧前置声道。代码注释自陈此例外，但区间文档未见 owner 对该例外的裁定记录（residual-recheck 只记「已修」）。
- 需 user 裁定：**是**。请确认「中置联合保护可缩放 mask 外前置」为例外口径，或要求改走仅压已选侧+中置回填侧限幅。

### RV27-B-04 [低] limiter 中置「恒 ≤ 门限」保证仅样本域，真峰域不成立
**【2026-12-29 复核已完成】** 已修：limiter 中置真峰口径订正（提交 `37c1a9c33`；见修复总账）。
- 位置：`engine/chain/engine_chain.cpp:2201`
- 证据：联合硬钳按样本值 `0.7071*(L+R)` 缩放；检波侧 step_peaks 是 4x ISP 真峰，但前瞻平滑滞后时硬钳只保证样本中置 ≤ 门限，样本间中置真峰仍可越限，注释「保证任何模式下上混中置都不超过门限」过述。
- 需 user 裁定：否。改注释口径或硬钳改按真峰上界缩放（二选一，工程取舍）。

### RV27-B-05 [中] ASIO v3 字符串槽超限静默截断，ENG-14「超限 UI 明示」残余未闭
**【2026-12-29 复核已完成】** 已修：ASIO 参数块升 v4 并扩字符串槽，ENG-14 超限明示残余闭合（提交 `3c8be4669`；见修复总账第四轮）。
- 位置：`app/auradsp_app/lib/engine/audio_isolate_asio.dart:184`（packAsioStringSlot）、`core/desktop/windows-drivers/04_asio_driver/AsioDriverShared.h`（槽容量表）
- 证据：liveprog.code/liveprogmc.code 引擎上限 256KiB、槽仅 16384B，超限在 UTF-8 边界静默截断后下发（驱动侧编译大概率失败且不记 applied、每轮重试），无 payload 路径 APP1-64 那样的 dropped 点名/界面上报；ENG-14 原待裁定三项（支持面/编码/超限明示）前两项已落地，明示未落地。
- 需 user 裁定：**是**（明示方式与槽容量取舍属产品口径：扩槽 / 界面提示 / 拒绝下发）。

### RV27-B-06 [低] param fixture 哨兵在区间中段被打破、后段才补
**【2026-12-29 复核已完成】** 已修：param fixture 哨兵随三引擎文件同轮再生（提交 `c40c199da`；见修复总账）。
- 位置：`a27ffdb7`、`8b83f67f`（改三哨兵文件未同轮再生 fixture）；`6525bcd5` 补再生
- 证据：逐提交核行数：a27ffdb7 改 engine_internal.h/auradsp_engine.cpp 行数、8b83f67f 改 engine_param_table.h 行数，均未带 fixture，param_contract/J1 在该窗口必红；6525bcd5 已补，当前 `gen_param_contract.py --check` 与 `gen_apo_param_layout.py --check` 均 OK、哨兵值 2150/1318/1165 与实文件一致。
- 需 user 裁定：否。流程项：改三文件同轮再生（AGENTS 既有教训复发一次）。

### RV27-B-07 [低] destroy 等待 ctrl_in_flight 无上界 + 生产路径含测试门自旋
**【2026-12-29 复核已完成】** 已修：destroy 等待 ctrl_in_flight 有界，测试门改编译期开关（提交 `c40c199da`；见修复总账）。
- 位置：`engine/auradsp_engine.cpp:42`、`:458`
- 证据：RT 排空有 2s 上界，控制调用等待却无界——任一已进入控制调用楔死（文件型 setter IO、插件相关 set_param）即 destroy 永久挂起；且 ControlCallGuard 内含 test-only 全局门 `g_auradspCtrlTestGate` 的无界自旋，生产二进制常驻该分支（每控制调用一次 atomic 读）。
- 需 user 裁定：否。建议等待加界+超时泄漏保命（与 RT 排空同口径），测试门改编译期开关。

### RV27-B-08 [低] L18 status 快照保护只覆盖 host 指标，普通字段仍竞态读
**【2026-12-29 复核已完成】** 已修：ASIO/VAIO status 快照扩覆盖普通字段，VAIO forensics 原子化（提交 `58acefa3b`、`18d857e00`；见修复总账第五轮）。
- 位置：`core/desktop/windows-drivers/bridge/asio_bridge/AsioBridge.cpp:917`、`core/desktop/windows-drivers/bridge/vaio_bridge/VaioBridge.cpp:2637`
- 证据：ccb7a978 后 ASIO status 的 host 指标走 try_lock+原子快照、VAIO forensics 回读走 try_lock，但两桥 status 仍裸读 `note/enginePath/outEndpointName/paramsApplied/sr/nbs` 等普通字段，与持生命周期锁的 start/stop 写竞态（owner 裁定 B 的范围外残余，形式上仍是数据竞态）。
- 需 user 裁定：否（裁定 B 已定范围；此为残余登记，扩围需再裁定）。

### RV27-B-09 [低] P-124「行为逐值不变」过述；HRIR 提交整表重采样仍在 RT 块首
**【2026-12-29 复核已完成】** 已修：P-124 措辞订正，HRIR 重采样移控制线程（提交 `37c1a9c33`；见修复总账）。
- 位置：`engine/dsp/spatial/spatial_hrtf_import.cpp:22`、`:103`（spatial_hrtf_commit_pending）
- 证据：linear_tap 改 `n*step` 预计算步长与旧 `n*(src-1)/(dst-1)` 浮点舍入不同，tap 值末位可差（听感无关、逐值声明不成立）；且 commit 仍由 RT 块首整表重采样+清尾（O(方向×taps)），P-124 只去逐 tap 除法，尖峰收敛而非消除。
- 需 user 裁定：否。改 PATCHES 措辞即可；commit 移控制线程属另立项。

### RV27-B-10 [低] VM 插件 load 全程持 g_engineMut，与 ASIO/VAIO 锁粒度不对称
**【2026-12-29 复核已完成】** 已修：VM 插件锁分层（`PluginOpGuard`，提交 `3bf3afb65`；见待处理列表 §2 与 12-28 记录）。
- 位置：`core/desktop/windows-drivers/bridge/vm_bridge/VmBridge.cpp:2652`
- 证据：f7015a3d 后 vb_plugin_slot_load/unload 全程持 g_engineMut（旧实现仅同步段持锁），期间 vb_set_param、几何看门狗、ApplyWorkGeometry 全部阻塞（秒级）；ASIO/VAIO 插件操作只持独立 plugin 锁、不阻塞 set_param。stop 侧 try_lock→-2 重试设计自洽，但控制面可用性不对称。
- 需 user 裁定：否。登记观察；若控制 worker 化后无感可不改。

## 声称修复核查结论

| 提交/声称 | 结论 |
|---|---|
| `653f7e52` limiter A-07 硬钳 | 主体真修（单侧掩码检波、双路补偿、样本域联合硬钳、R-02 单声道钳跳过保留）；残余 RV27-B-03/B-04 |
| `3b20d78f` P-124 RT 预算 | 真修：块首外提、卷积两段拆分求和序不变、late reset 只清有效长（sample_rate 创建后不变，`auradsp_engine.cpp:285` 唯一赋值，安全）；HRIR taps 恒 ≤kHrtfMaxTaps（commit 钳制）两段拆分无 OOB；措辞残余 B-09 |
| `7c4a8e7d` P-125 采样率兜底 | 真修：shelf 回落 48k+w0 钳、filter f0≤0.49fs 与 UI customMax 同口径 |
| `dd7ea592`+`7124d99b` 几何代际+seqlock | 真修：layout/output 入完整快照、pending 存 Params/active 块边界切换、宿主刷新路径三桥+APO（每快照 ApplyEngChResolution 幂等确认）+ASIO 驱动（ApplyParamsString 后 RequestEngineGeometry）+Android 重钉全覆盖；引擎 seqlock 为 generation=0 哨兵+seq_cst 双读、RT 不重试（冲突块保留旧 active/E_STATE），Android 读侧有界 8 次重试后直通降级，均真非阻塞。注：pending layout/output 唯一写者为 request_geometry_locked（全仓 grep 确认），无旁路写 |
| `18a06768` ENG-14 ASIO v3 | 主体真修：6 槽三方契约（Dart/驱动/smoke）一致、seqlock 窗口内写槽、未变不重发、失败重试；兼容性为版本全等拒绝（v2 旧组合安全降级默认参数，非向后兼容——块 8K→64K，旧小映射下新驱动 MapView 失败走 600 块重试，降级安全）；残余 B-05 |
| `8f384dba` ENG-24 拒绝 layout=1 | 真修：setter 拒非 0、request_geometry_locked 拒 layout≠0、交叉校验删除干净；spatial layout_v2_for 保留为不可达兼容实现（注释已明示） |
| `d4a4f35c` 桥控制锁拆分 | 真修：shared_mutex 生命周期（start/stop 独占）+数值/字符串写互斥分离，EEL 编译不阻塞 get_param；锁序无反序（VM g_engineMut→g_geomMut 全仓单向） |
| `f7015a3d` 三桥插件槽/stop 互斥 | 真修：三桥全部插件槽导出持锁后复检 running，stop try_lock 失败 quarantine 不销毁；DestroyEngine 清 plugin 函数表 |
| `7f1f1065` quarantine 恢复 | VAIO/VM 真修：start 先重试 stop、瞬态锁忙（-2/engineBusy）与永久 quarantine 分离、重试路径资源幂等（DestroyWasapi/Unmap 指针判空、LeaveCtl 清函数指针）；ASIO 未对齐，见 B-02 |
| `a27ffdb7` destroy/几何并发 | 主体真修：ControlCallGuard 先计数后复检 destroying 的 Dekker 序正确、VM 几何事务锁序固定；覆盖面残余 B-01、无界等待 B-07 |
| `4c1d953c` bassmono 注入点 | 真修：MC 链 bassmono/basspsycho 前移至 gate 后与 stereo 同序，Stage16 采样随移，旧位置删除干净 |
| `2448ed1c` EEL 编译移出 ctrl_mutex（P-127） | 真修：快照（ctrl 内）→编译（锁外，lp_compile_mutex 串行）→安装（ctrl 内复检 destroying+环境刷新）；影子槽放弃安装不泄漏（槽为内嵌数组）；锁序 lp_compile→ctrl 全仓一致、无 ctrl 内反调 setter 路径 |
| `152ffd2d` PATCHES 反向核对 | 真修：`patch_id_scan.py` 实跑通过（524 标记/127 登记） |

## 纪律核查（无发现项结论）

- **RT 零分配/零锁/零系统调用**：区间新增锁/分配/睡眠全量 grep 判读，全部位于控制面（桥控制导出、destroy、set_param 编译路径、测试文件）；RT 路径新增仅原子读（active_layout/output、hrtf taps 块首取一次）与纯算术。try_lock quarantine 均在 stop（控制线程），真非阻塞；seqlock 读路径见上表。
- **导出纪律**：导出数仍 **71**，`.def`/`.map`/公共头/Dart FFI 四方逐名一致（脚本比对 + `gen_engine_map.py --check` PASS）；区间头文件改动仅注释，FFI 改动仅 catch 注释。
- **APO 参数块**：仍 **v22**，区间内 ApoParamIndex.h 仅源哈希行变化（槽位布局未变、只追加纪律未被触碰），生成器 --check OK（418 数值参/容量 480）。ASIO 块 v3 见上表（版本全等降级，非追加兼容，已在头注释明示）。
- **legacy 补丁登记**：P-124/P-125/P-126/P-127 均登记 PATCHES.md、编号单调无重（标题全量核对 P-001..P-127 连续、116/115 顺序互换为历史既有），代码标记与登记双向门禁实跑通过。P-126 行为变更（granularity=2 rateScale 1.00→0.99）有 owner 2026-12-25 裁定 A 记录。
- **既往待裁定**：ENG-08 响度归一、ENG-11 scHpf 标签区间内未触碰（diff grep 无 loudness/scHpf 标签改动），无越界；ENG-14 按全支持面落地（残余 B-05）；layout=1 按 2026-12-25 裁定拒绝落地。L14 滑块初值、L18 范围 B、L12 P-126 均有 owner 裁定记录并按裁定实施。
- **DLL 落点/设备名**：区间新增行全量 grep 无 System32/Program Files/AppData/LoadLibrary 新路径、无硬编码设备名（仅注释提及 Voicemeeter）。
