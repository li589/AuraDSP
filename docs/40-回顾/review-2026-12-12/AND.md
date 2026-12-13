# AND 分区审查登记（core/android/ + app/auradsp_app/android/）

- 审查基线：分支 feature/linux，HEAD f40a7451；只读审查，未修改仓库。
- 近期 62 提交在本分区改动 8 文件（build.gradle.kts、SourceOperationGeneration(.kt/Test)、TestSourcePlayer.kt、AuradspEngine.cpp/.h、AidlEffectBase.h/.cpp），已重点看接缝。
- AOCI_READ_MODE: NONE（直接读源码）。

### AND-01 [高] Root 守望守护进程抽象 socket 无对端认证，任意本地进程可下发 start/uids/param/stop

**【2026-12-13 复核】存疑 → 确认**：accept 后直接 serve（`WatchDaemon.java:84-107`、`:158`），全链路无对端凭据校验（全仓 Java/Kotlin 无 `getPeerCredentials`）。仓内唯一真机记录是 SELinux Permissive（`.ai/memory/2026-12-06.md`），抽象 socket 对任意本地应用同等可达。未做第三方 App 实连复现，Enforcing 设备上的可达性未取证——不影响「无对端认证」成立。未修；最小修法：`serve()` 入口校验对端 uid。取证见 `verify-doubtful-25-2026-12-13.md`。


**【2026-12-13 已修复】**新增无依赖的 `PeerAuth.java`（`parseOwnerUid` / `ownerUidValid` / `isAllowed`）；`WatchDaemon` 启动参数带所有者 uid（缺失或非法退出码 2），`serve()` 读任何输入之前先取 `LocalSocket.getPeerCredentials().getUid()`，非所有者直接返回并记日志（root / system / shell 一律拒绝）；`WatchDaemonClient` 拉起时附 `android.os.Process.myUid()`；`PROTO_VERSION` / `DAEMON_PROTO` 1 → 2，在位的旧守护进程由既有的版本失配通道替换。入库 dex 重建；新增 `smoke_android_daemon_peer_auth.py`（源码接线 8 项、dex 新鲜度代理、主机 JVM 夹具 15 个标签，含两条反向）并登记 ANDROID_SMOKES；`:app:compileDebugKotlin` 通过。真机未测。

- 位置：app/auradsp_app/android/daemon/src/com/auradsp/watch/WatchDaemon.java:61-85,119-219；app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/WatchDaemonClient.kt:25,136-161
- 类别：安全
- 证据：守护进程以 root app_process 常驻，`new LocalServerSocket("auradsp-watch")` 后 accept 即 serve，dispatch 不查 `client.getPeerCredentials()`（uid/pid），命令含 start（改 UID 名单并 attach 效果）、param（任意命名参数下发到效果实例）、stop（detach 全部并退出）。客户端注释称「抽象 socket 无需文件权限」——这恰恰意味着没有文件权限这道门。存疑：SELinux 是否阻止 untrusted_app 连接该 root 域的抽象 socket 未在代码层保证、也未见注释论证；同域/系统进程与已 root 的其它应用确定可达。
- 影响：能连上 socket 的进程可劫持效果 attach 名单、注入参数（含 liveprog 类参数）、或随时杀掉守望；这是 root 效果端口的权限面问题。
- 建议：serve 前校验 peer credentials uid == App uid（或安装期生成随机 token 经 su 通道下发并校验）；校验失败直接断开并记日志。
- 需裁定：否

### AND-02 [高] HAL 命名参数面无调用方区分：能创建 EQ 型效果的应用即可下发任意引擎参数（含脚本/文件路径类）存疑

**【2026-12-13 复核】存疑 → 确认（高，需裁定）**：命名参数除几何 id 外直达引擎（`AidlEffectBase.cpp:1299-1302`），参数表含 `liveprog.code` 与 `convolver.ir.path`；HAL 以标准 EQ type 注册（`effect/main.cpp:21`）、无任何调用方判定（`core/android/hal` 无 `getCallingUid` 类检查）。产品自己的普通 App 进程已在真机走通同一路径（`RootEffectBridge.kt:142-152`），第三方 App 与之在框架和 HAL 眼里同为普通应用。未修；待 owner 裁定 allowlist 范围（是否允许其它应用调参）。取证见 `verify-doubtful-25-2026-12-13.md`。

- 位置：core/android/hal/src/AidlEffectBase.cpp:1041-1121（applyVendorExt 全量转发）；core/android/hal/effect/AuradspEngine.cpp:459-467（setNamedParam 直达 auradsp_set_param）；core/android/hal/src/Exports.cpp:42-44（type=EQ、INSERT）
- 类别：安全
- 证据：效果以标准 EQ type UUID 注册，applyVendorExt 对 paramId=0x100 的命名参数只做长度校验便转发引擎参数面，引擎侧仅拦截 channels.count/mode 两个几何 id。参数集合包含 liveprog.code（EEL 脚本，注释见 AidlEffectBase.cpp:53）、文件路径类参数等高权限面，执行进程是 hal_audio_default/audioserver。存疑：AudioEffect 创建所需的 MODIFY_AUDIO_SETTINGS 为 normal 权限（安装即授），且 session 0 全局 attach 的实际可达性需真机验证；若可达，任意应用可让特权进程执行脚本/读文件路径。
- 影响：特权进程内的代码执行/文件访问面暴露给普通应用；即使不可达，也缺少纵深防御记录。
- 建议：真机验证普通应用创建+下发命名参数的可达性；HAL 侧对命名参数做 allowlist，脚本/路径类参数默认拒绝或要求更高门槛；结论写入 hal README。
- 需裁定：是

### AND-03 [高] command(RESET) 后工作线程忙等自旋：状态置 IDLE 但 mStop 未置位，threadLoop 无等待空转
- 位置：core/android/hal/src/AidlEffectBase.cpp:669-712（RESET 仅 `mState = State::IDLE`）；同文件:1323-1333（threadLoop 等待谓词 `mExit || !mStop`）；同文件:1347（processOnce 状态非 PROCESSING/DRAINING 立即 return）
- 类别：并发与RT
- 证据：START 置 mStop=false；RESET 把 PROCESSING→IDLE 却不置 mStop=true。threadLoop 谓词因 !mStop 为真不等待，processOnce 因 IDLE 立即返回，循环 100% CPU 自旋，直到下一次 START/STOP/close。STOP 路径（:660-668）有置 mStop，RESET 漏了。
- 影响：框架发 RESET 后（切歌/路由变化常见）HAL 进程一颗核满载，音频线程优先级下可饿死同进程其它效果与 binder。
- 建议：RESET 置 IDLE 时同步置 mStop=true（与 STOP 同口径），或 threadLoop 谓词同时要求状态为 PROCESSING/DRAINING。
- 需裁定：否

### AND-04 [高] 捕获泵持 Dart 裸引擎 handle 无所有权，停止 join 仅等 400ms 即释放设备返回
- 位置：app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/AuraForegroundService.kt（捕获泵 handle 入参、stopCaptureInternal join 超时路径）
- 类别：并发与RT
- 证据：服务侧直接使用 Dart 传来的裸 handle 调 native process，无引用计数/所有权凭证；停止时 join 泵线程只等 400ms，超时仍 releaseDevices 并返回成功。泵若卡在 native 调用或设备读写里，Dart 侧随后销毁/重建引擎即与泵并发触碰已释放 handle。
- 影响：引擎销毁/重建与泵并发时 use-after-free，App 进程崩溃；触发条件是快速开关捕获/切模式。
- 建议：handle 所有权收归服务侧或加引用计数握手；join 超时不得宣称已停，应延迟释放并阻止引擎销毁，或把销毁排队到泵真正退出后。
- 需裁定：否

### AND-05 [高] stopCaptureInternal 无同步：旧泵 finally 无条件 releaseDevices，可释放新一轮的 recorder/track
- 位置：app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/AuraForegroundService.kt（stopCaptureInternal、泵 finally、startCapture 赋值新设备处）
- 类别：并发与RT
- 证据：泵线程因 exclusive_lost/write error 自行 stop，finally 无条件 releaseDevices() 读的是服务字段而非本代设备引用；主线程/MediaProjection 回调也可并发进 stop。用户快速重启捕获后新 recorder/track 已赋值，旧泵 finally 随后释放的正是新设备。
- 影响：新一轮捕获被旧泵拆掉（无声/状态谎报），或双重 release 异常；快速开关必现窗口。
- 建议：每代捕获用独立会话对象持有设备，finally 只释放自己那代；stop 入口加锁或代际校验（参照 TestSourcePlayer 的 SourceOperationGeneration 做法）。
- 需裁定：否

### AND-06 [高] rootExec/exec 忽略退出码：su/dumpsys 失败输出被当成功解析，守护进程按「无会话」detach 全部
- 位置：app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/RootEffectBridge.kt:340-360,385-419；app/auradsp_app/android/daemon/src/com/auradsp/watch/EffectCore.java:269-275,306-351；app/auradsp_app/android/daemon/src/com/auradsp/watch/WatchDaemon.java:277-306
- 类别：正确性
- 证据：两处 exec 都 redirectErrorStream(true) 后只看超时、不查 exitValue。RootEffectBridge.sessions() 注释明确区分 null=查询失败（保持 attach）与空列表=确无会话，但 su 被拒/dumpsys 报错时输出错误文本、退出码非零，仍返回字符串，解析为空列表。守护进程 tick 同理：parsed 非 null 即按 eligible 对账，空表 → detach 全部已挂效果。
- 影响：一次 su 授权抖动或 dumpsys 失败即全量摘效果，与「未知时保持不动」的设计契约相反；App 侧同理误报无会话。
- 建议：waitFor 后查 exitValue，非零返回 null；dumpsys 输出再加特征串校验（如 Players 段头）才算成功。
- 需裁定：否

### AND-07 [中] close() 落在 open() 初始 specific 放锁窗口时把 mBypass 置 true 且无人清除，会话永久直通
- 位置：core/android/hal/src/AidlEffectBase.cpp:302-317（mOpening 放锁窗口）；同文件:350（close 无条件 `mBypass.store(true)`）；同文件:365-371（INIT 时返回 EX_ILLEGAL_STATE）
- 类别：并发与RT
- 证据：open 在下发初始 specific 时 mState 仍为 INIT 并放开 mMutex；并发 close 先无条件置 mBypass=true，再发现 INIT 返回错误。open 随后正常完成（mBypass 的清零在 :276、窗口之前），旁通闸门常开且没有重建请求会清它，session.state 却报 processing。
- 影响：竞态窗口内一次 close 即让该会话静默永久直通，遥测与实际不符。
- 建议：close 仅在确认有活跃会话（非 INIT 或 mClosing 路径）时置 bypass；或 open 完成时（状态落 IDLE 前）复位 mBypass=false。
- 需裁定：否

### AND-08 [中] open() 已打开时返回 ok 却不填 OpenEffectReturn 的三条 MQ 描述符
- 位置：core/android/hal/src/AidlEffectBase.cpp:136-139
- 类别：契约一致性
- 证据：`if (mState != State::INIT) return ok();` 直接返回，ret->statusMQ/inputDataMQ/outputDataMQ 未赋值（reopen 路径 :1312-1321 有填）。调用方拿到 ok + 空描述符，可能按无效 FMQ 继续走。
- 影响：框架重试/重复 open 时数据面建在空描述符上，表现为无声或框架侧异常，且日志只说 already open。
- 建议：已打开时按 reopen 口径填描述符再返回 ok，或返回 EX_ILLEGAL_STATE 让框架走 reopen。
- 需裁定：否

### AND-09 [中] open() 校验缺口：未知 channelMask 布局默认按 2 声道、输入/输出采样率不一致不查
- 位置：core/android/hal/src/AidlEffectBase.cpp:113-124（channelCount default 返回 2）；同文件:192-234（只用 input.sampleRate 与 inCh 分流）
- 类别：正确性
- 证据：channelCount 对 indexMask/layoutMask 之外的 tag 一律返回 2，伪造几何而非拒绝/直通；open 只比对 inCh==outCh，不比对 input/output sampleRate，异率时按输入率建引擎、produced 帧数与 consumed 相同。
- 影响：异常/新布局掩码被当成立体声处理（缓冲宽度与真实数据不符）；异率会话变调/漂移且遥测报 processing。
- 建议：未知布局走 PASS_THROUGH 或硬拒并记日志；in/out 采样率不一致同样分流直通或拒绝。
- 需裁定：否

### AND-10 [中] setParameter(common) 收到非法采样率（0/负数/>192k）触发换率重建并可永久卡在旁通
- 位置：core/android/hal/src/AidlEffectBase.cpp:728-791；同文件:458-482（requestRebuildLocked 不校验 rate）；同文件:536（退避到期 `mPendingRate == 0` 直接 continue）
- 类别：正确性
- 证据：newRate 只与目标率比对，0/负数/超界都进 requestRebuildLocked 置旁通；引擎 reconfigure 对越界率返回 false 走 60s 退避。rate=0 时 mPendingRate=0 与「无待定」哨兵冲突，退避到期分支 continue 后再无重试，旁通永久化。
- 影响：框架一次异常 common 下发即可让会话长期直通/degraded，需重开会话恢复。
- 建议：common 入口先校验 rate∈[8000,192000]，越界只更新回读值并告警，不置旁通；待定率哨兵与合法值域分离。
- 需裁定：否

### AND-11 [中] 锁模型自相矛盾：engine open/close/invalidateViz 在 mMutex 内调用，open 还在锁内 join 工作线程
- 位置：core/android/hal/include/registrar/AidlEffectBase.h:124-141（声明持 mMutex 不调引擎）；core/android/hal/src/AidlEffectBase.cpp:234（锁内 mEngine->open）、:325（锁内 mThread.join）、:442（releaseResourcesLocked 内 mEngine->close）、:463,766（锁内 invalidateViz）
- 类别：并发与RT
- 证据：头文件锁模型写明「持它期间不调引擎、不 join 工作线程」，实现三处违反。引擎 create/destroy 是慢调用（重建注释自述上百毫秒），期间 status/参数/close 全堵在 mMutex 上；:325 的 join 若工作线程正等 mMutex（processOnce 快照）即死锁——当前靠 close 已先 join 才不可达，属脆弱不变量。
- 影响：binder 线程长阻塞可能触发 audioserver TimeCheck；不变量被后续改动打破时直接死锁。
- 建议：engine open/close 移到锁外（用 mOpening/mClosing 窗口保护），join 一律锁外；invalidateViz 改为只置原子失效标志、排空移到锁外。
- 需裁定：否

### AND-12 [中] HAL binder 入口无异常屏障：bad_alloc/线程创建失败等 C++ 异常穿透到 audioserver
- 位置：core/android/hal/src/AidlEffectBase.cpp:250-252,266,328,478（make_shared/vector resize/std::thread）；core/android/hal/src/Exports.cpp:59（createEffect 内 make）
- 类别：错误处理
- 证据：open/createEffect/requestRebuildLocked 全程无 try/catch，-fexceptions 构建下 std::bad_alloc、std::system_error（线程创建）会穿过 extern "C"/binder 边界。requestRebuildLocked 抛异常时 mBypass 已置位、状态已标 rebuilding，无人收尾。
- 影响：OOM/资源紧张时不是返回错误码而是拖崩 HAL 进程，连带系统音频重启。
- 建议：三个导出与 IEffect 入口加顶层 try/catch 转 EX_ILLEGAL_STATE/EX_UNSUPPORTED_OPERATION；requestRebuildLocked 失败时回滚旁通与状态。
- 需裁定：否

### AND-13 [中] 几何命名参数无会话代际校验：快照与应用之间 close/open 可把 mode 打到新会话
- 位置：core/android/hal/src/AidlEffectBase.cpp:1129-1198（applyGeometryNamedParam）
- 类别：并发与RT
- 证据：函数先在 mMutex 下快照 openedChannels/passThrough，放锁后取 mDataMutex 调 setGeometryMode，期间会话可被 close 并以不同宽度重开；无 sessionGeneration 复核（RESET 路径有，几何路径没有），mModeIntent 也按旧会话结论更新。
- 影响：旧会话的 channels.mode 落到新会话引擎上，模式与 UI 意图不一致；宽度不同时还可能触发引擎侧几何错误。
- 建议：快照时捕获 mSessionGeneration，取 mDataMutex 后、应用前复核，不符即拒绝。
- 需裁定：否

### AND-14 [中] RT 路径常驻诊断：每 100 周期 ALOGW + RMS 全扫描，引擎每秒峰值扫描 + ALOGI
- 位置：core/android/hal/src/AidlEffectBase.cpp:1381-1386,1427-1451,1470-1479；core/android/hal/effect/AuradspEngine.cpp:161-178
- 类别：并发与RT
- 证据：processOnce 的 dbg 每 100 周期在工作线程打 ALOGW 并对整块做两次平方和扫描；AuradspEngine::process 每块全扫描 in/out 求峰值、约 1s 在 RT 线程 ALOGI。且 in==out 同址时 pIn 在处理后读取，in 峰值恒等于 out 峰值，诊断本身失真。
- 影响：RT 线程周期性日志 syscall + O(frames) 额外扫描，xrun 风险与日志噪音常驻正式构建；rmsDiff/in-out 峰值证据不可信。
- 建议：诊断改编译期开关（默认关）或只累加原子计数、日志移控制线程；峰值扫描与处理融合或抽样，in 峰值在处理前取。
- 需裁定：否

### AND-15 [中] 描述符声明 Volume::CTRL 但 volumeStereo 只记录不路由，音量控制契约存疑

**【2026-12-13 复核】存疑 → 误报（证伪）**：复查行说「未见」的实测记录在仓内——`.ai/memory/2026-10-09.md`：未路由时框架仍外施音量（用户音量正常）。AOSP 默认软件效果同为 `CTRL` + 只存不施加（`EqualizerSw.cpp:95`、`BassBoostSw.cpp:74`、`EffectContext.cpp:155-161`）。不需要改 Flags，也不需要路由。取证见 `verify-doubtful-25-2026-12-13.md`。

- 位置：core/android/hal/src/Exports.cpp:44；core/android/hal/src/AidlEffectBase.cpp:803-809（"accepted, not routed"）
- 类别：契约一致性
- 证据：flags.volume=CTRL 表示效果接管音量，框架把 volumeStereo 下发给效果并期望其施加；实现仅存回读值。存疑：该 ROM/AudioFlinger 是否仍在效果外施加音量未见验证记录。
- 影响：若框架因此不再外施音量，Root 模式下音量键对被处理流失效或双重衰减。
- 建议：真机验证 CTRL 下音量行为；不接管就改 Flags::Volume::NONE，接管就在 process 内施加左右增益。
- 需裁定：是

### AND-16 [中] AuradspEngine close 不复位 postGain/钉死几何/率宽，下一会话继承上一会话增益
- 位置：core/android/hal/effect/AuradspEngine.cpp:290-304（closeLocked）；同文件:434-439（mPostGain 写入）
- 类别：正确性
- 证据：closeLocked 只销毁句柄、清影子与 viz，不复位 mPostGain、mPinned、mRate、mChannels、mBlock。open 不重设 postGain，新会话首块即带旧 post gain；getPinnedGeometry 在无句柄时返回 false 尚可，但 mChannels 残留会影响 setMode 的宽度判断路径。
- 影响：跨会话增益串扰（突然变响/变轻），与「新会话出厂态」注释不一致。
- 建议：closeLocked 一并复位 mPostGain=1、mPinned={}、mRate/mChannels/mBlock=0。
- 需裁定：否

### AND-17 [中] reconfigure 参数影子部分重放失败仍返回成功，HAL 清旁通按 processing 发布
- 位置：core/android/hal/effect/AuradspEngine.cpp:243-251；core/android/hal/src/AidlEffectBase.cpp:583-600
- 类别：契约一致性
- 证据：replayParamsLocked 失败条数只记 mLastReplayFailed，reconfigureLocked 恒 return true；HAL 成功分支清旁通、state=processing，仅 session.state 的 replay_failed 字段留痕。reset 路径同理。
- 影响：换率/RESET 后部分参数回出厂态但状态面显示健康，用户听感变化无提示；存疑是否属既定「部分可用优于旁通」取舍。
- 建议：重放失败时至少把 session.state 标 degraded（reason 区分），或按失败参数重要性决定是否保持旁通；取舍写入计划文档。
- 需裁定：是

### AND-18 [中] 参数通道无上限与未捕获异常：name>255 抛错使 MethodChannel 结果悬挂，capacity/缓存可被撑爆
- 位置：app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/RootEffectBridge.kt:259-298,308-318；app/auradsp_app/android/daemon/src/com/auradsp/watch/EffectCore.java:169-207；app/auradsp_app/android/daemon/src/com/auradsp/watch/WatchDaemon.java:196-213
- 类别：错误处理
- 证据：setParam 先把任意 name/value 存入 lastSetParams（无条数/总字节上限、永不淘汰）再 buildParamArea，name 超 255 字节时 require 抛 IllegalArgumentException，穿过 MainActivity 的 rootExecutor 任务，result 永不回传；getParam capacity 无上限直接 ByteArray(capacity)，守护进程侧同型且 capacity 来自 socket JSON。
- 影响：Dart 侧一次异常参数即 Future 悬挂；大 capacity 在 App/root 守护进程 OOM；参数缓存长期膨胀且新会话全量回放陈旧值。
- 建议：入口校验 name 长度与 capacity 上限（如 ≤4MiB，与 HAL vsize 上限对齐）；缓存设条数/字节上限；executor 任务统一 try/catch 回 error。
- 需裁定：否

### AND-19 [中] packageMap 在桥/核心锁内 exec pm 最长 4s，参数与 attach 全被堵
- 位置：app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/RootEffectBridge.kt:365-382（@Synchronized 内 rootExec）；app/auradsp_app/android/daemon/src/com/auradsp/watch/EffectCore.java:276-303（synchronized 内 exec）
- 类别：性能
- 证据：packageMap 与 attach/setParam/getParam 共用同一把对象锁，缓存过期时在锁内跑 `pm list packages -U`，rootExec 超时 4s。会话轮询触发刷新时，参数下发与遥测回读整段排队。
- 影响：每 60s 一次的参数通道卡顿（viz 轮询冻结、调参延迟），pm 异常时达 4s。
- 建议：包名映射刷新移到锁外（双检缓存），或用独立锁；锁内只做 map 交换。
- 需裁定：否

### AND-20 [中] 守护进程会话枚举 selfUid=0：空名单=全部时把 AuraDSP 自身与系统会话也 attach
- 位置：app/auradsp_app/android/daemon/src/com/auradsp/watch/EffectCore.java:269-275（parse 传 Process.myUid()=0）；app/auradsp_app/android/daemon/src/com/auradsp/watch/WatchDaemon.java:288-292（allowed 为空全放行）
- 类别：正确性
- 证据：App 侧 RootEffectBridge.sessions() 传 App uid 排除自身，守护进程传 0 只排除 root 会话。空名单语义为处理全部（Dart 侧已确认），于是 AuraDSP 自己的测试源/MediaPlayer 会话、system uid 会话都会被挂效果。
- 影响：自处理回路（测试源被 DSP 再处理）、系统提示音被处理，与 App 侧口径不一致。
- 建议：守护进程启动时由 App 下发自身 uid 并在 parse 时排除；或 tick 显式跳过 App uid 与 system uid。
- 需裁定：否

### AND-21 [中] 守护进程客户端面无界：每连接一线程、readLine 无长度上限、无 socket 超时
**【2026-12-13 补记】**本条的守护进程侧修复（`e3a9293e`，12-11）当时没有重建入库的 `watch_daemon.dex`——dex 自 12-07（`949ad5b3`）起就是旧的，修复从未随包发出；旧 dex 的协议号 0 与客户端的 1 不等，每次拉起都走「停旧起新」的替换路径。2026-12-13 随 AND-01 重建 dex（23,516 → 26,112 字节）后才一并入库。`smoke_android_daemon_peer_auth.py` 以源码日志串做新鲜度代理，防再漏。

- 位置：app/auradsp_app/android/daemon/src/com/auradsp/watch/WatchDaemon.java:72-85,119-147
- 类别：安全
- 证据：accept 后无条件起新线程，serve 里 BufferedReader.readLine 无上限、无 soTimeout，单连接可发超长行撑内存或慢速占用线程；param 的 base64 value 同样无上限（与 AND-18 叠加）。
- 影响：root 守护进程可被本地进程以连接/长行耗尽线程与内存，守望失效且无自愈。
- 建议：连接数上限 + 线程池、行长上限（如 8MiB）、读超时；超限断开。
- 需裁定：否

### AND-22 [中] WatchDaemonClient 拉起路径 readText 等 EOF 使 6s 超时不可达；旧守护进程版本无更新通道
- 位置：app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/WatchDaemonClient.kt:44-53,88-132
- 类别：错误处理
- 证据：spawnDaemon 先 `process.inputStream.readText()` 等 EOF 再 waitFor(6s)，su 挂死/不关 stdout 时 readText 永不返回，超时形同虚设（ShizukuBridge.exec 同型，见 AND-24）。另外 ensureAndStart 只 ping：旧版守护进程在位即直接 start，App 升级后 dex 永不更新，协议变更时新旧错配且无版本字段可判。
- 影响：拉起挂死堵住 rootExecutor 单线程，后续 root 通道全堵；升级后守护进程行为与 App 预期漂移。
- 建议：读输出改读线程+waitFor 超时（参照 RootEffectBridge.rootExec）；ping 回包加协议版本，不符则 stop 后重拉新 dex。
- 需裁定：否

### AND-23 [中] MainActivity 待决结果与监听器不随 Activity 销毁收尾，MediaProjection 同意框不可取消
- 位置：app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/MainActivity.kt:514-588,645-700（pendingShizuku、Shizuku listener、MediaProjection pending、executor shutdownNow）
- 类别：并发与RT
- 证据：pendingShizuku 在 Activity 销毁时未完成、Shizuku listener 从不移除且闭包捕获 Activity；MediaProjection 等待同意期间 Dart 调 stop 无取消 pending 的路径，用户随后同意仍启动捕获；三个 executor shutdownNow 后在途任务仍可能向已销毁的 Result 回调。参数类型靠泛型擦除转换，Dart 传错类型时在 executor 内抛 ClassCast 且无 error 回传。
- 影响：Activity 重建累积 listener/泄漏旧实例；用户已停却开始捕获；Future 悬挂或回调已销毁引擎。
- 建议：onDestroy 完成/取消全部 pending 并移除 listener；stop 路径取消 MediaProjection pending；executor 任务统一 try/catch 并校验 Result 存活。
- 需裁定：否

### AND-24 [中] ShizukuBridge exec 无超时/无输出上限、stderr 不排空；grantSelf 无条件报成功
- 位置：app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/ShizukuBridge.kt:48-74,93-133
- 类别：错误处理
- 证据：exec 用 readText() 等 EOF 后才 waitFor(5s)，挂死命令永不超时；stderr 未合并/排空，命令大量写 stderr 时管道阻塞；输出无上限。grantSelf 以分号串联两条 pm grant 后无条件 echo granted，授权失败也返回 true。
- 影响：Shizuku 通道单线程被一条挂死命令堵死；授权状态谎报，后续功能按已授权走而实际无权限。
- 建议：读线程+waitFor 超时+输出上限、stderr 合并或单独排空；grantSelf 逐条查退出码/回读权限再报成功。
- 需裁定：否

### AND-25 [中] ResourceBridge 推广新资源先删正式目录再 rename，失败即新旧全失；目录条目无上限
- 位置：app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/ResourceBridge.kt:44-82,108-114
- 类别：正确性
- 证据：条目数/体积上限只约束文件条目，目录条目可无限创建 inode；重复文件条目覆盖并重复计数。推广时先删除正式目录再 rename tmp，rename 失败或进程被杀时旧资源已删、新资源未就位，与「半包不当完整资源」的注释不完全等价。固定 `<dest>.tmp` 同目标并发 unpack 互相删除（Dart 调用方当前单点首启调用，暂未并发）。
- 影响：解包中断后资源目录缺失，首启功能降级且可能反复重试；异常 zip 撑爆 inode。
- 建议：推广改 rename 旧目录为备份→rename 新目录→删备份；目录条目计入上限；tmp 目录名带随机后缀并加同目标串行锁。
- 需裁定：否

### AND-26 [中] SystemFxBridge 更新失败销毁原有效果；参数 NaN/重复频点未清洗
- 位置：app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/SystemFxBridge.kt（attachOrUpdate、buildStages、worker 队列）
- 类别：错误处理
- 证据：更新已有 effect 时任一 setter 抛错，catch 中 release 并清空 effect，一次坏更新摧毁原本可用的系统效果；创建时先 setEnabled(true) 后查 hasControl。buildStages 对 NaN/Infinity、重复频率、非正 bassCutoff 未清洗，插值除零/log2 非正数产生 NaN 下发。worker 队列无界，高频更新积压过期配置并延迟 detach。
- 影响：调参一次异常即系统效果整体掉线；NaN 参数进原生效果行为未定；参数洪泛时 detach 被过期配置堵住。
- 建议：更新失败保留旧 effect 只报错误；参数入口有限性/范围清洗与频点去重；worker 改最新值合并（conflated）队列。
- 需裁定：否

### AND-27 [中] ExclusiveAudio 恢复失败仍清标记，媒体音量可永久停在 0
- 位置：app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/ExclusiveAudio.kt（mute/restore/maintain）
- 类别：错误处理
- 证据：restore 即使 setStreamVolume 失败也在 finally 清除 prefs 标记，下次启动无恢复依据；mute 中 prefs commit() 返回值被忽略，落盘失败后进程被杀无法恢复；mute 在 active 已为 true 时直接返回 true，不核对 output 是否一致；maintain 捕获所有异常后返回 true，持续异常被长期掩盖。
- 影响：独占模式异常退出后系统媒体音量停在 0 且自愈链断裂，用户感知为「没声音」。
- 建议：恢复成功才清标记、commit 失败回滚 mute；active 复用时校验 output；maintain 异常计数并在连续失败时上报。
- 需裁定：否

### AND-28 [中] 捕获泵参数未校验与短写不续写：frames/采样率直达分配与设备构建，AudioTrack 短写丢字节
- 位置：app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/AuraForegroundService.kt（startCapture 参数、泵 read/write 循环、publishState）
- 类别：正确性
- 证据：frames/sampleRate 服务侧不校验范围，异常 frames 可致 blockBytes 溢出或巨额 direct buffer 分配；只校验声道数=2，不校验采样率与引擎几何一致。泵按整帧截断丢弃尾字节，AudioTrack.write 正数短写时不续写剩余字节。publishState(true) 在首块数据前发出，启动成功语义早于真实数据通路。per-app UID 白名单未过滤自身/重复/非法 UID。
- 影响：异常参数崩溃或 OOM；短写丢音频/漂移；状态面报处理中但实际无数据；自身声音可能被抓回。
- 建议：入口校验 frames/采样率并与引擎几何对齐；write 循环续写至写完或出错；首块成功后再 publish running；白名单过滤自身与非法 UID。
- 需裁定：否

### AND-29 [中] SessionDump/SessionParser 跨行 tempered regex 无规模保护，大 dumpsys 输出复杂度失控
- 位置：app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/SessionDump.kt:30-77；app/auradsp_app/android/daemon/src/com/auradsp/watch/SessionParser.java:40-82
- 类别：性能
- 证据：两处同型跨行正则 `(?:(?!\n\s*Session I[Dd]:)[\s\S])*?` 在整段 dump 上扫描，无输入规模上限与超时；会话块多/格式异常（缺 Attributes）时回溯放大。allowPlaybackCapture 只认字面量 true、packageName=(\S+) 可吞尾随标点；同 session id 后到覆盖先到。守护进程每 2s 跑一次，App 侧轮询同跑。
- 影响：大 dump 或厂商格式变化时解析耗时飙升，堵住 root 通道/守望 tick，表现为 attach 迟滞。
- 建议：按行状态机解析替代跨行正则，或先按会话块切分再逐块匹配；加输入规模上限；两处实现共用同一份测试向量防漂移。
- 需裁定：否

### AND-30 [中] TestSourcePlayer 代际只护资源不护参数：迟到 startTone/updateTone 覆盖新会话音调参数
- 位置：app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/TestSourcePlayer.kt:41-130,207-239,354-356
- 类别：并发与RT
- 证据：shape/freq/sweep 是全局 volatile 字段，startTone 在代际校验前就写入，迟到的旧 startTone 可覆盖新会话参数；updateTone 只查 toneRunning 后写字段，与 stop/start 竞态时可作用到下一代。freq NaN 经 coerceIn 仍为 NaN，相位变 NaN 后输出恒 0。toneLoop write 短写不续写、written==0 时忙循环。pause/resume/seek 不走代际，读到 mediaPlayer 后可与 stop 的 release 竞态（靠异常兜底）。
- 影响：快速切换测试源时音调参数串话；NaN 频率静音无报错；短写丢块。
- 建议：音调参数随会话令牌打包传递，updateTone 校验代际；freq 有限性校验；write 续写/零写让步。
- 需裁定：否

### AND-31 [中] release 签名环境变量缺一即静默回退 debug 签名，构建不失败
- 位置：app/auradsp_app/android/app/build.gradle.kts:82-100
- 类别：安全
- 证据：hasReleaseSigning 不全时 release buildType 直接用 debug signingConfig，注释称发布产物必须带齐但构建本身成功。产物外观与正式包无异。
- 影响：环境变量漏配时产出 debug 签名「release」包，可能被误发或覆盖安装失败才发现。
- 建议：区分本地与发布构建：发布任务（assembleRelease/bundleRelease 带发布开关）缺签名直接 fail；或至少在产物名/日志显著标记 debug-signed。
- 需裁定：是

### AND-32 [中] KSU sepolicy 规则过宽：hal/audioserver 对 tmpfs/unlabeled 文件的读写映射面远超 memfd 需求
- 位置：core/android/ksu_module/sepolicy.rule:7-19
- 类别：安全
- 证据：规则给 hal_audio_default 对 self/tmpfs/unlabeled file 的 create/open/read/write/map，给 audioserver 对 tmpfs/unlabeled file 的 read/write/map/ioctl/lock。unlabeled 是兜底标签，授权面覆盖所有未打标文件而非仅 FMQ memfd。
- 影响：削弱 SELinux 对音频特权进程的隔离，效果库或 audioserver 被攻破时横向面扩大。
- 建议：收窄到 memfd 实际需要的类型/权限，逐条验证删减（真机 AVC 驱动），unlabeled 相关规则单独论证保留理由。
- 需裁定：否

### AND-33 [中] KSU post-fs-data 还原用 glob 拷贝：子目录/隐藏文件/符号链接丢失，chmod 644 剥目录执行位
- 位置：core/android/ksu_module/post-fs-data.sh:43-60；core/android/ksu_module/customize.sh:28-34（快照 cp -a 保结构）
- 类别：正确性
- 证据：快照时 cp -a 保留子目录与符号链接，还原时 `cp "$MODDIR/soundfx_orig/"*` 不匹配隐藏文件、子目录内容拷不全、符号链接被解引用成副本；`rm -f "$SFX"/*` 同样不清子目录/隐藏；`chmod 644 "$SFX"/*` 对目录剥掉 x 位。tmpfs 已被他人挂载时也会 rm 其内容。
- 影响：stock soundfx 结构非平坦的机型上原厂效果库缺失/不可加载，系统音频效果面损坏且 boot.log 只报文件数。
- 建议：还原改 cp -a 源/. 目标/ 并逐项 chcon；chmod 只作用文件、目录 755；挂载前校验 tmpfs 确为本模块所挂（或内容标记）。
- 需裁定：否

### AND-34 [中] KSU stock 快照无版本绑定：OTA/厂商更新后旧快照覆盖新 vendor soundfx
- 位置：core/android/ksu_module/customize.sh:18-34；core/android/ksu_module/post-fs-data.sh:43-60
- 类别：正确性
- 证据：快照在安装时采集，模块跨 OTA 存续时 post-fs-data 仍用旧快照还原 soundfx，无 build fingerprint/文件哈希校验。vendor 更新后的新库被旧版覆盖，ABI 不匹配可致 HAL 加载失败。
- 影响：系统更新后音频效果面回退旧版或整体不可用，且不易联想到模块快照。
- 建议：快照时记录 fingerprint 与清单哈希，boot 时比对，不符则跳过 overlay 并提示重装模块刷新快照。
- 需裁定：否

### AND-35 [中] build_module.py 不验证 .so 新鲜度/ABI/导出集，strip 缺失也照常打包
- 位置：core/android/ksu_module/build_module.py:102-142
- 类别：契约一致性
- 证据：只查 hal/effect/build/libauradsp_effect.so 存在，不查构建时间与源码关系、目标 ABI、导出符号是否恰为三导出；llvm-strip 找不到时警告后打包未 strip 的 .so（体积与符号面都变）。version 从 module.prop 未清洗直接拼 zip 文件名。NDK 目录版本排序为字典序（9.x 会排在 30.x 前）。
- 影响：陈旧/错 ABI/spike 产物可被打成正式模块包，装机才暴露；与项目「交付认哈希与内容」口径不一致。
- 建议：打包前校验 ELF machine、导出集、与最近构建记录的哈希；strip 缺失直接失败；version 做白名单清洗。
- 需裁定：否

### AND-36 [中] stubs 语义偏差：native_handle_close 关 fd 0、ashmem_set_prot_region 假成功、LOG(FATAL) 不 abort
- 位置：core/android/stubs/stub_impl.cpp:44-52,198-203；core/android/stubs/include/android-base/logging.h:45-91；core/android/stubs/include/android-base/unique_fd.h:18-21
- 类别：正确性
- 证据：native_handle_create 把 data 区清零，未填 fd 的槽位是 0，close 会 close(0) 关掉 stdin。ashmem_set_prot_region 无条件 return 0，调用方以为已收紧保护、实际共享内存仍可写。LOG(FATAL) 只打日志不 abort，与 libbase 语义不符；CHECK 失败则在 vendor 进程 abort。unique_fd 自移动赋值泄漏 fd。
- 影响：平台替代层与上游语义漂移，libfmq 等第三方源码按上游契约使用时出现隐蔽故障。
- 建议：close 跳过负 fd 且 create 初始化为 -1；prot 无法实现时返回错误而非假成功；LOG(FATAL)/CHECK 语义与上游对齐并注明；unique_fd 自移动防护。
- 需裁定：否

### AND-37 [低] SafBridge 拷贝异常留半截 cache 文件，pending 结果在 Activity 重建时悬挂
- 位置：app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/SafBridge.kt:38-41,72-113,137-187
- 类别：错误处理
- 证据：除超限/空文件外拷贝异常不删半截文件；同毫秒同名导入可覆盖。pending 无同步/易失标记，Activity 重建或进程死亡时 Dart 结果悬挂；单线程 executor 永不关闭。注释称拿可长期读授权但未 takePersistableUriPermission（因立即拷贝，实际只是注释不实）。文件名清洗把中文等非 ASCII 字母换成下划线，展示名保真度差。
- 影响：cache 残留半截文件被后续当完整文件用；导入 Future 悬挂。
- 建议：异常路径统一删目标文件；pending 完成/取消与 Activity 生命周期绑定；注释与实现对齐。
- 需裁定：否

### AND-38 [低] MediaSession 播放位置外推不钳制，通知使用权只比包名
- 位置：app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/MediaSessionBridge.kt:54-80
- 类别：正确性
- 证据：position 按 elapsed 外推后未按 duration 钳制，duration=-1（未知）时也参与计算；通知监听授权判断只比包名不比具体组件。
- 影响：进度显示越界/跳变；同包多组件时授权判断偏宽。
- 建议：duration>0 时钳制到 [0,duration]，未知时只报原始位置；授权比对完整 ComponentName。
- 需裁定：否

### AND-39 [低] RootEffectBridge/EffectCore 创建失败泄漏句柄且不查 hasControl，effectLibPresent 只认 lib64
- 位置：app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/RootEffectBridge.kt:69-73,175-193；app/auradsp_app/android/daemon/src/com/auradsp/watch/EffectCore.java:93-112
- 类别：错误处理
- 证据：createAndEnable 中 e.enabled=true 抛错时句柄未入表也未 release；attach 成功不查 hasControl，可能挂上无控制权实例仍报 attached。effectLibPresent 只 stat /vendor/lib64/soundfx，32 位进程/仅 lib 部署时误报 no_module（存疑，当前模块只部署 lib64）。
- 影响：句柄泄漏占效果实例；状态面报已挂但实际无控制。
- 建议：失败路径 release 局部句柄；attach 后查 hasControl 并如实上报；探测路径与模块部署口径对齐并注明。
- 需裁定：否

### AND-40 [低] 守护进程 watcher 线程死亡后永不重启，status 仍报 watching=true；包巡检瞬时失败即退出
- 位置：app/auradsp_app/android/daemon/src/com/auradsp/watch/WatchDaemon.java:87-115,177-195,235-267
- 类别：错误处理
- 证据：startWatcher 以 watcherThread!=null 为已启动判据，线程因中断退出后引用不清除，后续 start 全 no-op，status 的 watching 也只看引用非空。packageWatchdog 中 pm path 一次读不到 package: 行（瞬时失败/多用户场景）即 stopAllAndExit，且 readLine/waitFor 无超时。
- 影响：守望静默失效但状态面健康；守护进程被一次巡检抖动误杀。
- 建议：watcher 退出时清引用（或 status 查 isAlive）；包巡检连续多次失败才退出并加超时。
- 需裁定：否

### AND-41 [低] vendor 包解析边角：name 内嵌 NUL 截断、GET 不支持 legacy id、回包 status 字段为请求垃圾值
- 位置：core/android/hal/src/AidlEffectBase.cpp:1105-1119,1238-1310
- 类别：契约一致性
- 证据：name 以 std::string 构造后用 c_str() 路由，内嵌 NUL 使 "channels.mode\0junk" 被当几何参数、普通参数名被截断；nameLen=0 也放行到引擎。GET 方向只认 kNamedParam，legacy 1..6 只能写不能读，与 SET 不对称。回包整包复制请求，status 字段未清零，valueCap=0 时返回 ok 且值区未动。
- 影响：参数名伪装/截断的边角不一致；客户端若校验 status 会读到垃圾值。
- 建议：name 校验拒绝 NUL 与空名；回包 status 清零；GET legacy id 或明确文档化不支持。
- 需裁定：否

### AND-42 [低] 标准参数映射不钳制且吞返回值：BassBoost/EQ band0 超范围直达引擎，恒报 ok
- 位置：core/android/hal/src/AidlEffectBase.cpp:844-914,969-995
- 类别：正确性
- 证据：strengthPm 不钳 0..1000 直接换算 dB；EQ band0 levelMb 不钳制且负增益也开 bass boost；未知 PresetReverb 枚举落 -1 静默关混响；setVendorParam 返回值全忽略恒 ok。getBassBoost 对 NaN db 做 lround 行为未定。
- 影响：第三方应用经标准 API 下发异常值时引擎收到超范围参数，状态面无从察觉。
- 建议：入口钳制到协议范围、未知枚举返回错误、转发失败如实返回状态码。
- 需裁定：否

### AND-43 [低] 参数影子无条数上限且线性查找，文件路径类参数随 reset 重放
- 位置：core/android/hal/effect/AuradspEngine.cpp:353-395
- 类别：性能
- 证据：影子只限总字节 1MiB，distinct id 条数不限，record 线性扫描、replay 全量顺序重放；id 字符串字节不计入上限。路径类参数（IR/DDC）被记录后每次 reset/reconfigure 在 vendor 进程重读文件。
- 影响：异常参数集下 reset 变慢；文件被替换/删除时重放结果漂移且无提示（与 AND-17 叠加）。
- 建议：条数上限 + id 字节计入；路径类参数重放前校验文件存在性并记录结果。
- 需裁定：否

### AND-44 [低] KSU service/uninstall 无条件 killall 音频服务，日志目录缺失时静默无日志
- 位置：core/android/ksu_module/service.sh:11-34；core/android/ksu_module/uninstall.sh:9-17
- 类别：错误处理
- 证据：service.sh 自愈失败（post-fs-data 非零）仍 killall audioserver 与厂商专属 audiohalservice.qti；整段重定向到 $LOG，LOGDIR 不存在时静默失败无任何日志。uninstall 不论 umount 成败都 killall，且可能卸掉他人挂载。boot.log 只追加不轮转。
- 影响：自愈失败时额外打断系统音频；排查时无日志；日志无限增长。
- 建议：仅在挂载确已修复/移除后重启服务；service.sh 先 mkdir -p 日志目录；boot.log 加大小轮转；厂商服务名改为探测。
- 需裁定：否

### AND-45 [低] build_spike_legacy.sh 复用陈旧 .o 且吞编译失败，路径含空格即破
- 位置：core/android/hal/build_spike_legacy.sh:54-91
- 类别：死代码与冗余
- 证据：stage1 以 `[ -f "$out" ]` 跳过已存在对象，头文件/源码变更不重编；xargs 失败被 `|| true` 吞掉，只靠对象数 <130 的魔数阈值兜底；CXXFLAGS 未加引号展开，路径含空格破裂。产物为遗留 spike（已明确标注非正式），影响限于示例构建可信度。
- 影响：示例库可能由陈旧对象拼成，验证结论失真。
- 建议：对象复用加时间戳/依赖检查或默认全量重编；失败即退出；变量展开加引号。
- 需裁定：否

### AND-46 [低] SessionDump/SessionParser 与守护进程无单元测试，注释宣称的冒烟覆盖不存在
- 位置：app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/SessionDump.kt（注释称 API 29/33 格式有冒烟单测）；app/auradsp_app/android/app/src/test/kotlin/com/auradsp/app/SourceOperationGenerationTest.kt（分区内唯一 Kotlin 测试）
- 类别：测试缺口
- 证据：全仓 grep SessionDump 只有调用方与 daemon 对照实现，无测试文件；SessionParser.java、WatchDaemon、EffectCore 同样无测试。两代 dumpsys 格式的解析规则靠真机冒烟，厂商格式漂移无回归网。
- 影响：格式变化时静默解析为空（与 AND-06 叠加即全量 detach），无 CI 信号。
- 建议：为两处解析器加共享测试向量（API 29/33 样例 dump），守护进程命令分发加主机侧单测。
- 需裁定：否

### AND-47 [低] 文档与资产卫生：README 结论互相矛盾、ja 通知文案缺失、.bak 残留与产物名拼写
- 位置：core/android/README.md:66-70 与 core/android/hal/README.md:56-64；app/auradsp_app/android/app/src/main/res/（有 values-zh、values-b+zh+Hant，无 values-ja）；core/android/ksu_module/module.prop.bak-t5；core/android/ksu_module/build_module.py:134（AuaraDSP_Engine）
- 类别：死代码与冗余
- 证据：core README §5 称显式 attach 后 track 不入链、Root 路线需重估，hal README 称该判断已推翻、数据面闭环，活文档互相矛盾。App 支持 ja 但通知字符串无 ja 资源，落英文。module.prop.bak-t5 为过期备份残留（描述与现行 module.prop 不一致）。模块 zip 名 AuaraDSP 拼写与产品名不一致（README 同步沿用）。
- 影响：后续维护者按错结论排期；日文用户通知英文；备份文件误导版本判断。
- 建议：core README §5 按 hal README 结论订正（带日期附录）；补 values-ja 或注明不做；删 .bak；产物名拼写统一并同步 README。
- 需裁定：否

### AND-48 [低] Manifest 未声明 allowBackup/数据提取规则，备份面靠平台默认
- 位置：app/auradsp_app/android/app/src/main/AndroidManifest.xml
- 类别：安全
- 证据：清单无 android:allowBackup、dataExtractionRules/fullBackupContent 声明，应用数据（配置、导入文件 cache、资源目录）备份范围由 targetSdk 默认决定，未见产品层面的明确取舍记录。存疑：是否符合预期需 owner 确认。
- 影响：换机/云备份可能带走或漏带关键配置，行为随平台版本漂移。
- 建议：显式声明 allowBackup 与提取规则，注明哪些数据可备份。
- 需裁定：是

## 覆盖清单

- 第一方通读：约 80 个文件、约 9735 行文本。
  - app/auradsp_app/android/：45 文件，其中二进制资产 3（resources 两个 zip、watch_daemon.dex，只登记规模不逐字节审）、生成文件 GeneratedPluginRegistrant.java（未跟踪）、空 local.properties（未跟踪）；其余 40 文件通读（Kotlin 桥/Activity/服务、daemon Java 三件、Gradle/Manifest、res XML 13 件、唯一 Kotlin 测试）。
  - core/android/ 第一方：40 文件、4506 行全通读（hal 核心与 effect、engine/visualizer CMake 与版本脚本、ksu_module 9 件、stubs 9 件、README）。
- 排除（第三方/归档，未逐文件深审）：
  - core/android/_archive/：955 文件、约 7.8 MB，历史 spike 与 AIDL 平台源码归档。
  - core/android/platform-src/：786 文件、约 6.2 MB，上游平台头文件/第三方源码（libfmq、binder NDK 头、system_media、AIDL 接口）。
  - core/android/aidl-gen/：构建时生成物，.gitignore 排除，仓库内不存在；hal/effect 构建依赖它（CMake 已做缺失硬失败）。
- 工具链钉版核对（A5 未开始，仅查现行自洽）：AGP 9.1.0、Kotlin 2.4.0（settings.gradle.kts），Gradle wrapper 9.3.1；分区外 pubspec Dart SDK ^3.13.5、nativeapi 约束 ^0.5.2（lock 实钉 0.5.10）。注意 ^0.5.2 允许 <0.6.0，pub upgrade 可静默引入 0.5.11 而无代码变更记录——A5 升级时建议先收紧约束再升级（pubspec 在分区外，仅备注不登记）。
- 发行口径：分区内文档未见把 Android 夸大为正式发行；ksu_module/module.prop 描述与独立版本线一致。Android 平台宏陷阱（__ANDROID__/__linux__ 同定义）在本分区第一方代码中未见误用点（引擎内核在分区外）。
- 计数：高 6（AND-01..06），中 30（AND-07..36），低 12（AND-37..48），共 48 条。
