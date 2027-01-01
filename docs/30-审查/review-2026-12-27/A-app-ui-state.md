# RV27 A 区审查报告：app UI / 状态层

- 区间：`4976bc4f..662d20f5`（105 提交），分支 `feature/linux`
- 分区：`app/auradsp_app/lib` 下 UI / state / features / core，及重点提交涉及的 Dart 侧 isolate worker（`lib/engine/isolate/*`、`audio_isolate*.dart` 的 Dart 逻辑）；不含 native 桥 C++、不含 android Kotlin（L18 状态快照的 native 半未审，见结论表）
- 方法：git log/diff 逐重点提交核对 + read 源码 + grep 全量（未用 head 截断做审计结论）；`AOCI_READ_MODE=NONE`，未载入 AOCI（仓库 `AGENTS.md` 全文为 AOCI 区块，按任务要求未读其内容）
- 实跑核查：l10n 三语 arb 键集/占位符脚本比对；`python3 tools/gates/dart_swallow_scan.py` 实跑绿（lib 共 456 处 catch，A=433 B=20 C=3）
- 结果：**高 0 / 中 6 / 低 7**，共 13 条。未改任何代码，未 commit。

## 发现清单

### RV27-A-01 中｜控制 / EEL 编译 worker 无请求超时，单点 native 挂死堵死串行队列
**【2026-12-29 复核已完成】** 已修：控制 / EEL 编译 worker 请求超时与放弃口径落地（提交 `cc6638536`；见《完整代码审查-2026-12-27》修复总账）。
- 文件：`lib/engine/isolate/audio_control_worker.dart:132`、`lib/engine/isolate/liveprog_compile_worker.dart:82`
- 证据：两 worker 的 `_request` 只有启动握手超时（10 s），请求本身 `return completer.future` 无超时、无 abandon；worker 串行处理，一次桥 `setParam`/`replaySession`/`detect` 或 EEL 编译 native 挂死后，后续全部控制请求永久排队、`_pending` 无界增长（滑杆拖动持续入队），且 isolate 活着、看门狗不触发，控制面静默死亡而泵照常出声。对照同批 WASAPI COM worker（`wasapi_com_worker.dart:54`，8 s 超时 abandon+重启）与 Linux 探针 worker（`linux_probe_worker.dart:92`，10 s）已有完整口径，控制/EEL 两条最热路径反而没有。
- 需 user 裁定：否。沿用 WASAPI worker 的超时放弃口径即可；注意 kill 不能中断 native 调用，放弃后旧线程可能晚到写引擎，需与 A-02 一并设计槽位/代际隔离。

### RV27-A-02 中｜桥插件 worker 挂死 op 堵全部桥/槽，超时只结束等待不放弃 worker
**【2026-12-29 复核已完成】** 按 owner 2026-12-27 裁定保持现状（桥插件 worker abandon 取舍不改；见《完整代码审查-2026-12-27》第六轮与待处理列表 §6）。
- 文件：`lib/engine/isolate/bridge_plugin_worker.dart:174`、`lib/engine/audio_isolate.dart:1200`（`runBridgePluginOp`）
- 证据：调用方 5 s 超时后仅同槽 busy 保持到迟到回执（unload 超时另置 needs-restart），但 worker 本身永不放弃/重启：一个插件 load/editor native 挂死后，其余桥、其余槽的 load/unload/editor/preset 请求全部排在同一串行队列里逐个 5 s 超时，桥插件控制面整体不可用且无自愈路径。
- 需 user 裁定：是。放弃 worker 意味着旧 native 调用可能晚到与新 worker 同槽并发操作同一桥引擎，是否接受「abandon + 槽隔离/桥重启」需 owner 定口径（现 quarantine 口径是保守选择，但代价是全槽陪葬）。

### RV27-A-03 中｜M8 effectiveOk 掩盖单侧失败，镜像不分本地/桥两侧
**【2026-12-29 复核已完成】** 已修：参数回执分侧呈现、镜像分侧记账（提交 `cb0fb3df2`；见修复总账）。
- 文件：`lib/engine/audio_isolate.dart:2203`、`:3313`；`lib/core/state/state_events.dart:195`
- 证据：`resolveBridgeStringResult` 取 `localOk || bridgeApplied` 为 effectiveOk 并以 `rc=ok, msg=null` 回执；状态层 `_onParamResult` 只看 `rc`，新增的 `brc/bridgeApplied/localRc` 无任何消费方——本地成功桥失败时 UI 显示已生效，补发（`syncLiveprogBridgeString`/`resyncBridgeParamStr`）再失败仅 `dbgLog`；反之桥成功本地失败时 `paramStrMirror` 照样更新，退桥后本地引擎仍是旧脚本/旧字符串且无重放路径，镜像与本地真相脱钩。M8「独立应用」裁定本身无问题，问题在回执与镜像把两侧合并成一个布尔。
- 需 user 裁定：否（不改 M8 语义，只需回执分侧呈现 + 镜像分侧记账/退桥重放）。

### RV27-A-04 中｜回读 rid 租约可被无 rid 回包消费，rid 守卫被绕过
**【2026-12-29 复核已完成】** 已修：回读 rid 守卫覆盖无 rid 回包（提交 `cb0fb3df2`；见修复总账）。
- 文件：`lib/core/state/state_events.dart:1543`、`:1561`
- 证据：`_onParams` 的 rid 守卫只在 `rid is num` 时比对；仓内多处 `getParams` 不带 rid 发送（如 `state_chain.dart:865`、`state_events.dart:247`、`:604`），其回包 `rid=null` 会清掉 `_readbackPending` 租约并走 `_lastEditAt` 判定；随后真正的 rid 回包到达时 pending 已为 false，按「连接期快照不设防」全量采纳——103ed7ec 声称的「旧回包不得消费当前租约」只堵了带旧 rid 的回包，无 rid 回包仍可消费租约并放行过期快照回滚新编辑。`failed` 分支同构。
- 需 user 裁定：否。pending 期间无 rid 回包应忽略（或所有 getParams 统一带 rid）。

### RV27-A-05 中｜看门狗 ready 后崩溃无限重启，退避上限被 ready 重置绕过
**【2026-12-29 复核已完成】** 已修：看门狗 ready 后崩溃退避稳定窗口（提交 `cb0fb3df2`；见修复总账）。
- 文件：`lib/core/state/state_core.dart:1167`、`lib/core/state/state_events.dart:591`
- 证据：`ready` 到达即 `_resetConnectWatchdog()` 清零尝试计数；ready 后 isolate 退出走 `_handleConnectFailure` 按 2 s 退避重启——若崩溃发生在 ready 之后（如首帧泵/插件路径），每轮都先 ready 清零再崩溃，3 次上限永不触发，形成约 2 s 一轮的无限重启循环，永不进 fatal 屏。ready 前崩溃/超时/spawn 失败的退避与上限本身实现正确（token 代际、dispose 取消、exhausted 清理句柄均核过）。
- 需 user 裁定：否。按时间窗计崩溃次数或 ready 后短窗内崩溃不重置计数，沿用既有 3 次口径即可。

### RV27-A-06 中｜syncMirrors 快照可回滚在途 setParam，APO/ASIO 镜像撕裂
**【2026-12-29 复核已完成】** 已修：syncMirrors 序号守卫，防止旧快照回滚在途 setParam（提交 `cc6638536`；见修复总账）。
- 文件：`lib/engine/audio_isolate.dart:672`、`:4120`；`lib/engine/isolate/audio_control_worker.dart:775`
- 证据：音频 isolate 的 `paramMirror` 只在 worker ack 后更新；`syncControlMirrors()` 同步快照当前镜像发 `syncMirrors`，worker 侧先 `paramMirror.clear()` 再整表替换。若某 setParam 已入 worker 队列未 ack 时进入 sysapo（`apopublish` 先 sync 后 publish），worker 顺序为 setParam(新值) → syncMirrors(旧快照) → apopublish(旧值)：本地引擎是新值，APO 参数块被旧快照回滚，直到下一次参数变更才自愈。插件镜像同构。
- 需 user 裁定：否。syncMirrors 应带序号/只补缺失键，或快照前等在途控制请求排空。

### RV27-A-07 低｜控制 worker 重启恢复不完整：插件基线与 ASIO requestSeq 丢失
**【2026-12-29 复核已完成】** 已修：控制 worker 重启恢复插件基线与 ASIO requestSeq（提交 `cc6638536`；见修复总账）。
- 文件：`lib/engine/isolate/audio_control_worker.dart:912`、`lib/engine/audio_isolate_asio.dart:242`、`lib/engine/audio_isolate.dart:4984`
- 证据：8082a330 的重启恢复只做 syncMirrors + apopublish + asioFlushAll；新 worker 内 `ApoPluginPublisher` 基线为空（`apoGetBaseline` 回空，编辑器恢复走 noBaseline），`AsioParamPublisher._requestSeq` 回 0 并经 flushAll 写回参数块，DAW 下次 init 捕获到错误声道档位代号，直到状态层重发 `asioSetRequestSeq`（仅 asiomode 命令时）。
- 需 user 裁定：否。基线/requestSeq 应由音频 isolate 持有并在 onStarted 重放。

### RV27-A-08 低｜Linux 探针 worker 超时放弃后旧副作用晚到，与新 worker 顺序反转
**【2026-12-29 复核已完成】** 已修：Linux 探针 worker 超时放弃后状态复验对账（提交 `cc6638536`；见修复总账）。
- 文件：`lib/engine/isolate/linux_probe_worker.dart:92`、`:297`
- 证据：请求 10 s 超时即 `_abandonWorker` 并允许下一次请求重启新 worker，但旧 worker 的 native PA 调用（`ensureVirtualSink`/`unloadVirtualSink`）kill 不中断，可能在新 worker 已 unload 后才完成 ensure，留下幽灵虚拟 sink 或把刚建的 sink 卸掉；WASAPI worker 对同类问题有迟到 raw 释放（`_releaseLateRaw`），Linux 侧无对应收尾/复验。
- 需 user 裁定：否。ensure/unload 超时后应安排一次状态复验对账。

### RV27-A-09 低｜编辑器自动应用在途标记无超时，回执丢失永久停发
**【2026-12-29 复核已完成】** 已修：编辑器自动应用在途超时自愈（提交 `11805b007`；见修复总账）。
- 文件：`lib/core/plugins/plugin_manager_slots.dart:207`、`:187`
- 证据：8844fca2 新增 `_editorAutoApplyInFlight` 防队列堆积，清除只靠 `apoPluginStateResult` 回执或编辑器会话重置；harvest 在控制 worker 挂死（A-01）或 isolate 重启窗口丢失时，该槽自动应用永久停发（300 ms 定时器一直跳过），无超时自愈、UI 无提示。
- 需 user 裁定：否。加在途超时（如 5 s）自动清除即可。

### RV27-A-10 低｜插件信任身份复核与 native load 之间仍有 TOCTOU 窗口，目录型插件只验目录元数据
**【2026-12-28 已修复】** native 按句柄锁定加载：Windows 用共享读句柄 + `GetFileInformationByHandle` 校验后持句柄 `LoadLibraryExW`；POSIX 用 `open`+`fstat` 校验后优先 `dlopen("/proc/self/fd/N")`，`$ORIGIN` 依赖解析失败时复核 `fstat` 回退原路径；目录型 `.vst3` bundle 同时校验目录与内层二进制（Dart/native 同口径解析）。新增 C ABI `auradsp_plugin_probe_trusted`/`auradsp_plugin_slot_load[_async]_trusted`、宿主 IPC v6 `LoadTrusted`/`QueryMetadataTrusted`、Dart trusted payload 二进制字段与加载侧复核。提交 `04a616a7e`；验证：`test_plugin_direct --trust-test` 20 项 PASS（含句柄锁定期间写入/重命名/删除被拒）、`plugin_trusted_load_test` 2 项 + 既有 trust/probe 测试 PASS、Windows 引擎/宿主/测试目标构建通过、WSL Linux 可信加载与 `$ORIGIN` 回退 PASS、`flutter analyze --no-pub` 0 issue、`python tools/run.py gate all` 13/13。残余：POSIX 回退仍为路径 `dlopen`（复核 `fstat` 后，窗口极小），Android 真机 linker 未验。
**【2026-12-28 进一步收紧】** POSIX 可信加载在 `/proc/self/fd/N` 因 `$ORIGIN` 依赖失败时，改为解析已校验二进制的 ELF `DT_NEEDED`/`DT_RUNPATH`/`DT_RPATH`，按 `$ORIGIN` 展开预加载直接依赖（`RTLD_NOLOAD` 跳过已加载；`LD_LIBRARY_PATH` 非空且 RUNPATH 时保守跳过），再重试 `dlopen("/proc/self/fd/N")`；成功则主二进制仍按句柄锁定、不再回退原路径。仅无 SONAME 依赖、运行时 `$ORIGIN` 访问、`$LIB`/`$PLATFORM` 等 token、解析失败或 Android linker 拒绝 `/proc/self/fd` 时保留原路径回退（复核 `fstat` 后，窗口极小）；依赖本身仍按路径加载。提交 `c36ee528`；验证：WSL Debian `$ORIGIN` 与 `$ORIGIN/../lib` 预加载后 `/proc/self/fd` 重试成功（`LD_PRELOAD` 拦截 `dlopen` 确认无原路径回退）、无 SONAME 回退仍可加载、`LD_LIBRARY_PATH` 路径正常；Linux `auradsp_engine`/`plugin_host_x64` 构建通过；Android NDK arm64 `module_android.cpp` 编译通过；`smoke_platform_isolation.py` PLT-21 PASS；`test_plugin_control_async` pump/bypass PASS；`python tools/run.py gate all` 13/13。
- 文件：`lib/core/plugins/plugin_manager.dart:421`、`lib/engine/audio_isolate.dart:3401`、`:4287`
- 证据：8f384dba/36804684 的身份复核（resolvedPath+size/mtime/changed/mode）在 probe/load 的 await 之前执行，复核通过到 native 真正打开文件之间仍可被换 symlink/替换文件；bundle 目录型插件身份只含目录自身 stat，目录内文件替换不改变身份。提交信息已自述「缩小窗口」，与实际一致，属已知残余而非虚假声称。
- 需 user 裁定：否（若要根除需 native 侧按句柄加载，属另立项）。

### RV27-A-11 低｜c5415fc1 静默异常「消除」为标记化而非留痕化，且区间内曾复发
**【2026-12-29 复核已完成】** 已修：`swallow` 门禁接入 CI J1，回退的 `catch (_)` 已修（提交 `18d857e00`；见修复总账第五轮）。
- 文件：`lib/core/milkdrop_path_policy.dart:53` 等 14 处；`lib/engine/audio_isolate.dart:298`（8844fca2 引入、6525bcd5 修复）
- 证据：c5415fc1 的 15 处中 14 处只是 `catch (_)` 改 `catch (e)` + `// swallow: 理由`，运行时仍完全静默（仅延迟探针一处改 `swallowThrottled` 真留痕）；这符合门禁 R1「留痕或标记二选一」的既定设计、各处兜底均为 fail-closed（返回 false/null/空表），语义无误，但提交标题「消除静默异常门禁违规」准确、不能读作「消除静默」。另 8844fca2 在门禁落地后又引入 3 处 `catch (_) {}`，同日 6525bcd5 才修复——门禁在 smoke runner 内但提交时未跑。本次实跑扫描绿（A=433 B=20 C=3），区间新增 `// swallow:` 标记 29 处、`catch (_)` 新增 0 处（净值）。
- 需 user 裁定：否。建议提交前跑 swallow 扫描或入 CI 必跑集。

### RV27-A-12 低｜折叠卡首次展开前内容不在树上：语义/调试登记缺席、展开瞬间构建尖峰
**【2026-12-29 复核已完成】** 按取舍保留：折叠卡首次展开前不构建内容，控件不进 Semantics/DebugTrace；已登记为可接受取舍（见待处理列表 §6）。
- 文件：`lib/ui/widgets.dart:192`
- 证据：966978ef 的 `_CollapsibleCardContent` 在首次展开前不构建子内容，换页/首屏成本确实下降；代价是折叠卡内控件不在 Semantics 树与 DebugTrace 控件登记中（ValueSlider 构建期登记），自动化定位/无障碍遍历找不到折叠区控件，且首次展开点击要同步构建整卡内容（动画同时进行），大卡（如 comp/dyneq）展开帧可能掉帧。回访页入场动画重播已由删除 `_PageTransitionChild` 真修复（AnimatedOpacity/Slide 每次 active 翻转重播即原病灶），离屏冻结 MediaQuery/尺寸 + 包装器复用逻辑核过无状态撕裂：切回同帧按当前 MQ/尺寸重建，继承依赖（主题/l10n）经 InheritedWidget 通知照常穿透 identical 包装器。
- 需 user 裁定：否。属可接受取舍，登记备查；若自动化依赖折叠区控件登记需另议。

### RV27-A-13 低｜d8deb6d0 下拉字体声称覆盖面过宽
**【2026-12-29 复核已完成】** 已修：下拉字体覆盖补齐（提交 `11805b007`；见修复总账）。
- 文件：`lib/core/design.dart:134`；`lib/features/settings/panels/sections.dart:420`、`lib/features/visualizer/views/visualizer_drawer_widgets.dart:221`
- 证据：修复只给 `labelOf` 补 `AuraDisplay + kBodyCjkFallback`，AuraDropdown 与使用 labelOf 的直接 DropdownButton 确实受益；但设置页 ALSA 设备下拉、歌词源下拉仍是裸 `TextStyle(fontSize:…)` 无 fontFamily，靠主题 ambient 字体兜底，菜单路由下是否与品牌字体一致未经该提交的测试覆盖（测试只验 AuraDropdown）。`responsiveCardPad` 删除核过确为零调用。
- 需 user 裁定：否。裸 TextStyle 下拉统一走 labelOf/monoOf 即可。

## 声称修复核查结论（逐重点提交）

| 提交 | 声称 | 核查结论 |
|---|---|---|
| 966978ef 换页卡顿 | 删整页过渡动画、离屏冻结、折叠懒构建、compact 作用域 | 真修：重播病灶即 `_PageTransitionChild`，删除后回访零重播；离屏冻结/包装器复用无撕裂（见 A-12）；compact 改以卡片内容宽判定，现仓 ParamSlider 均为整行列布局、无子列误判实例，阈值口径与旧自身宽近似等价 |
| d8deb6d0 下拉字体 | labelOf 补品牌字体、删 responsiveCardPad | 基本真修，覆盖面声称过宽（A-13）；删除项确零调用 |
| 71a7ddb0..e615d4a4 泵 isolate 离线程 | 控制/桥插件/APO/ASIO 发布/Linux 探针/WASAPI COM 全离线程 | 结构真落地：泵 isolate 不再同步执行上述 FFI；代际/串行化（modeOpChain、Linux _serializeMode、source reqId 复验、桥 epoch 补发）逐处核过基本闭合；残余为无超时（A-01/A-02）、快照撕裂（A-06）、重启恢复不全（A-07）、放弃副作用（A-08） |
| 2448ed1c EEL 编译移出 | 编译 worker + 每 id 1A 队列 | 真修：队列 superseded/pending 语义、worker 懒启动/失败重启/关闭完成 pending 均核过；残余为编译无超时（并入 A-01）与 shutdown 排空超时后 kill 中途 native 编译、靠漏句柄防 UAF（既定口径，桥侧可能晚到应用旧脚本，概率低） |
| 87afaa58 文件中转离线程 | 中转/GC 移出控制路径、序号防旧覆盖 | 真修：`_convertFileEffectAsync` 序号/in-flight 复用、flush stale 重跑、GC 7 天龄 + 在途避让（M18）核过闭合；空文本清 in-flight 登记但旧任务仍在跑，靠序号作废 + GC 年龄垫兜底，无实际危害 |
| f5e0e00b 看门狗 | 10 s 超时、2/4/8 s 退避 3 次、spawn 失败重试 | ready 前路径真修；ready 后崩溃无限重启（A-05） |
| ccb7a978 M8/L18 | 桥模式独立应用、状态快照保护 | M8 Dart 半真落地但回执/镜像合并两侧（A-03）；L18 为 native 桥改动，不在本区，未审 |
| 103ed7ec 镜像钳制/HRTF/rid | channels.count 钳制同步、HRTF 错误回传、回读 rid | 钳制与 HRTF 错误真修（HRTF rc 非 ok 不再误报成功）；rid 只堵带旧 rid 回包（A-04） |
| 批 F app 改动 | F-04~F-19 等 | 逐项核过：F-06 平衡 3..8 spec 登记入 section、回放/回读/预设往返闭合；F-07 system_fx 整组禁用+提示真落地；F-08 filter 上限随采样率钳制、滑块值超上限时 `_toSlider` 钳 thumb 而读数显真值；F-10/F-11 量程与路由位置真改；F-12 改名三语同步；F-17 声道口径统一 effectiveChannelCount；F-19 subfreq/cutoff 联动钳制闭合（cutoff 下限 30 时 sub 压至 29 仍 < cutoff）；F-05 直通提示真落地；F-04 注入点后由 4c1d953c 统一、提示已撤，无残留矛盾 |
| c5415fc1 静默异常 | 15 处消除门禁违规 | 门禁口径真消除、运行时静默未消除（A-11）；本次实跑扫描绿 |
| 8844fca2/36804684 APO 临时文件/插件恢复 | 唯一临时文件、槽串行、身份复核 | 真修：临时文件唯一化+finally 删除、serializeApoSlot 串行、恢复路径传 resolvedPath+身份复核；残余 A-09/A-10 |

## 其余核查项结论（无发现）

- **l10n 三语对齐**：en/zh/ja 各 1630 键，键集两两差集为空，占位符集合逐键一致；区间新增 `inputSystemFxBalanceHint` 三语 + gen 四件同步，F-12 改名三语同步。无发现。
- **APP-07 compGains 入口**：区间内未被动过——`comp_card.dart` 无区间提交，compGains 仅随控制 worker 搬移（`audio_control_ops.dart:542`）；`compressor_ui_contract.dart` 注释更新为 owner 2026-12-24 裁定不恢复逐段入口，零权重警告+恢复按钮在场（`comp_card.dart:213`）。既往待裁定项已按裁定关闭，无需再裁定。
- **离线程生命周期**：各 worker 懒启动单飞（`_starting` 复用）、启动失败/异常退出完成全部 pending 并可下次重启、close 完成 pending 且 spawn 在途时 kill、shutdown 先 `handleLifetime.waitDrained(10 s)` 再关 worker 后 destroy（超时漏句柄不 UAF）——逐 worker 核过，无 isolate 泄漏路径发现（WASAPI/Linux 的 abandon 残留 native 线程为已注明取舍）。
- **source 命令代际**：51c3813e/e615d4a4 的 reqId 复验点（解码后、ASIO 热切后、让位后、二次让位后）齐全，旧命令 return/break 时 pendingTransport 已被新命令 reset，无残留意图串扰发现。
- **UI 缓存失效**：shell 页面/包装器缓存以 AppPage 枚举定长数组实现，无键碰撞；模型实例不换（widget.model 恒定）前提下无陈旧页面问题。
