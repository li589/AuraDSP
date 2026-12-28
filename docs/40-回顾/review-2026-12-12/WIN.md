# WIN 分区代码审查登记（2026-12-12）

- 范围：`core/desktop/` 全部手写源（windows-drivers/ 含 VAIO 驱动、APO、ASIO 驱动/客户端、三桥、Voicemeeter 客户端；visualizer/；linux/；windows/ 构建面）。HEAD `f40a7451`，只读审查。
- 近期接缝：`843c9c5b..HEAD` 本分区仅 5 文件变更（projectm_bridge/CMakeLists +/utf-8、windows/CMakeLists 新增 probe_stall 夹具、ApoParamIndex.h 生成哈希、AuraAsioDriver.cpp、AuraAsioEngineLoader.h）；ASIO 接缝核查：HKCR 通道回落删除干净、引擎宽度 `m_channels` 权威一致、字符串参数列表化与桥侧 setParamStr 分工明确。
- 计数：**高 15 / 中 51 / 低 42，共 108 条**（同根因已合并：DLL 搜索、参数串截断、JSON 转义各并一条）。
- 铁律正向确认：APO 只认同目录 `auradsp_engine_apo.dll` 缺失透传、`/MT+/guard:cf+/utf-8` 双带、生产构建插件二进制加载编译期关闭、IR/DDC 词法围栏防 `..`；VAIO 声道无第二份位置表（驱动表仅数据范围+默认掩码，桥全委托 channel_map）；projectM 编排归 packkit、缺桥拒包、RUNPATH `$ORIGIN`；探针目标 /utf-8 基本齐（例外见 WIN-56）；RT 面 SilenceGate/HostGeometry/VizSilence/projectM FBO 三缓冲零分配；无第三方设备名硬编码。VAIO 崩溃断路器布防逻辑不在本分区（Dart 侧），本分区只审驱动上报信号（见 WIN-23/24）。

## 高

### WIN-01 [高] ASIO 4 声道流直通宽端点时 BL/BR 落到 C/LFE 位
- 位置：windows-drivers/04_asio_driver/AuraAsioDriver.cpp:1045-1048；AuraAsioWasapiSink.cpp:228-232
- 类别：正确性
- 证据：`sinkCh>2 && ch<=sinkCh` 时按前缀拷贝进 stride=sinkCh 的 FIFO；4 宽流序 Quad(FL FR BL BR) 写到 6/8 宽下标 2/3（C/LFE），而非 channel_map 规定的 4/5、6/7。2 宽走折叠、6→8 前缀恰对，唯 4 宽分叉；遥测峰值已用 chmap_stream_pos 修同类错位，汇路径漏改。
- 影响：4.0 协商 + 5.1/7.1 端点时后置进中置/低音炮，环绕消失、LFE 可能过载。
- 建议：该分支改 `chmap_scatter_discrete` 再以 sinkCh 推流。
- 需裁定：否

### WIN-02 [高] ASIO 驱动生命周期守卫缺失：init 重入 / createBuffers 忽略 dispose 失败可致堆溢出
- 位置：windows-drivers/04_asio_driver/AuraAsioDriver.cpp:90-98,313-320,360-388
- 类别：内存安全
- 证据：init 无条件重读注册表改 m_channels，m_active 只写不读；缓冲已分配时重 init 变大档位、start 不经 createBuffers，泵按新 ch 写旧缓冲。createBuffers 入口 disposeBuffers 在 stop 超时按设计失败关闭，返回值被丢弃仍覆写 m_bufferSize/m_callbacks 重分配，活泵踩已释放缓冲。重复 channelNum 覆盖指针泄漏。
- 影响：非常规宿主调用序下 UAF/堆损坏，崩在 DAW 内。
- 建议：init 在已分配/已启动时拒绝改档或先完整 dispose；createBuffers 检查 dispose 返回值；校验 channelNum 唯一。
- 需裁定：否

### WIN-03 [高] ASIO 桥 stop 排空超时后仍销毁引擎、卸载 DLL、释放 scratch
**【2026-12-13 复核已完成】** 已由 `381e6492`（fix(asio): WIN-03 quarantine whole session when stop drain times out）修复，登记册此前未回标。

**【2026-12-14 补修】** `asio_test_start` 此前丢弃 `FreeTestFile()` 的返回值：排空超时（回调卡住超过 3s）后换 `testFile`，RT 恢复会拿新指针配旧帧数/声道数（越界读），旧缓冲也被覆盖而没人释放。改为`if (!FreeTestFile()) return -5;`（`aurabridge.h` 已注明返回码）。`smoke_d2_rt_drain.py` 补 A1b（`decl_body` 支持任意返回类型 +「排空结果必须被接住」+ 反向自检），35 项全过（含真实驱动 30 轮）。
- 位置：windows-drivers/bridge/asio_bridge/AsioBridge.cpp:437-453,719-732；04_asio_client/AsioHost.cpp:248-275
- 类别：内存安全
- 证据：FreeTestFile 在 rtInBlock 3s 未归零时 quarantine 保留 testFile，但 asio_stop 随即 host.close() 释放 scratch + DestroyEngine 毁引擎并 FreeLibrary。RT 若仍卡在 BridgeSink→processGeometry，返回后踩已释放 scratch 与已卸载代码。注释宣称「超限保留缓冲不 free」，实现只保留 testFile。
- 影响：第三方驱动回调卡死时 stop 从可控泄漏升级为宿主崩溃。
- 建议：排空超时整会话 quarantine：跳过 close/DestroyEngine 并标记不可复用。
- 需裁定：是（quarantine 后会话是否允许再 start）

### WIN-04 [高] ASIO 驱动泵 + 桥 sink 引擎 process 无 SEH 守卫
- 位置：windows-drivers/04_asio_driver/AuraAsioDriver.cpp:949-955,986-987；bridge/asio_bridge/AsioBridge.cpp:335-336
- 类别：错误处理
- 证据：全 ASIO 分区 `__try` 零命中；APO 侧有 SEH 闩锁回透传，此处引擎（含第三方插件链）AV 直接杀 DAW/App，无旁路闩锁、无遥测标记。桥/VAIO/VM 分区同样零命中（见 WIN-37 存疑：引擎内托管边界未审）。
- 影响：插件/引擎单点故障 = 宿主进程死亡，违插件托管故障旁路口径。
- 建议：无 C++ 对象自由函数包裹 ProcessGeometry/VizRead 及控制面 setParam，__except 后置 bypass 闩锁+标记，泵转直通或静音。
- 需裁定：是（守卫范围与故障后直通 vs 静音）

### WIN-05 [高] VAIO 控制设备未钩 READ/WRITE 等 MajorFunction，IRP 落入 PortCls 分发（存疑，需真机验证）

**【2026-12-13 复核】仍存疑（高）**：只覆写五类 MajorFunction、CREATE 窗口期、控制设备扩展 0 均属实（`Driver.cpp:133,143-147`、`ControlDevice.cpp:130-141`）。缺 PortCls 对外来设备对象的行为这一外部契约。需要真机对控制设备发 `ReadFile`/`WriteFile`（建议同时开 Driver Verifier），或查 WDK 文档；防御性修法（覆写全部 MajorFunction 到统一分发，并把覆写移到创建控制设备之前）不依赖验证。取证见 `verify-doubtful-25-2026-12-13.md`。

- 位置：windows-drivers/01_vaio_driver/src/Driver.cpp:143-147；src/ControlDevice.cpp:260
- 类别：安全
- 证据：只覆写 PNP/CREATE/CLOSE/CLEANUP/DEVICE_CONTROL，其余保留 PcInitializeAdapterDriver 的 PortCls 分发；控制设备扩展大小 0、SDDL 允许 IU 打开。用户态 ReadFile/WriteFile 把外来 DEVICE_OBJECT 送进 PortCls 按其上下文解引用空扩展。且 Create 内即清 DO_DEVICE_INITIALIZING，分发覆写在 Create 返回之后，窗口期 CREATE 也走 PortCls。
- 影响：任意交互用户进程可能触发蓝屏（若 PortCls 不验设备身份）。
- 建议：覆写全部 MajorFunction 到统一分发（控制设备→INVALID_DEVICE_REQUEST，否则 PcDispatchIrp）；真机 ReadFile 验证。
- 需裁定：否

### WIN-06 [高] test_drv04_exclusive.py 的 MapResponse 结构已过期，MAP 必然 BUFFER_TOO_SMALL
- 位置：windows-drivers/01_vaio_driver/tools/test_drv04_exclusive.py:79-87；对照 common/AuraVaioIpc.h:133-146
- 类别：契约一致性
- 证据：脚本结构 x64 下 40B，驱动现行尾部追加 FormatKind/ValidBitsPerSample 共 48B，MAP 分支查 outBufLen<sizeof 即拒。格式升级一期追加字段后脚本未同步。
- 影响：DRV-04 独占回归脚本开局即失败，假阴性掩盖真回归。
- 建议：补两字段并加 sizeof 自检与 IPC 头同步。
- 需裁定：否

### WIN-07 [高] APO 参数/telemetry/心跳共享块对 IU 与全部 AppContainer 包授予 GA

**【2026-12-13 复核已完成】** 已由 `8ea2a75a`（fix(apo): WIN-07 tighten shared-block DACLs for sandbox apps）修复，登记册此前未回标。
- 位置：windows-drivers/03_system_apo/ApoShared.h:33；AuraApo.cpp:316
- 类别：安全
- 证据：SDDL 含 IU GA 与 S-1-15-2-1/2（ALL APPLICATION PACKAGES，非 audiodg 专属）。参数块含 liveprog.code/graph.order/eq.curve 字符串槽，worker 无条件 fnSetParam_ 下发，仅 IR/DDC 有围栏；telemetry 可写可抢占/释放座位、伪造 fault/ready；心跳可伪造。插件块已按同威胁模型收紧，参数块未收紧。
- 影响：任意沙箱应用/同机交互进程可向 audiodg 内引擎注入 EEL 脚本、改全部参数、置 bypass。
- 建议：telemetry/心跳对 IU/LPAC 降 GR；参数块写入收紧到 App 实际身份（capability SID 或令牌校验），LPAC 授权改 audiodg 专属 SID。
- 需裁定：是（LPAC 穿透最小授权形态需实测 audiodg 令牌）

### WIN-08 [高] APO 的 SEH 只覆盖 RT 处理，worker/控制面引擎调用无守卫且故障后继续调用
- 位置：windows-drivers/03_system_apo/ApoEngineHost.cpp:689-698,849-920,421/473/486,822-825,636-638
- 类别：错误处理
- 证据：全分区仅 ProcessGuarded 一处 SEH；worker 每 50ms 调 fnSetParam_（含 liveprog 编译、IR/DDC 加载）、ApplyPlugins、fnVizRead_、fnGetParam_ 均无守卫；fault_ 闩锁只门控 Process()，RT 崩后 worker 仍持续调用已故障引擎。TryStart/Latency/destroy 同样无守卫。
- 影响：控制面崩溃带崩 audiodg（整机无声），违「异常闩锁回透传」；二次崩溃/踩坏状态。
- 建议：worker 循环体与 TryStart/Latency/Destroy 引擎调用统一进 SEH 守卫函数（注意 C2712）；fault_ 置位后 worker 停一切引擎调用。
- 需裁定：否（故障后 worker 是否整停需确认语义）

### WIN-09 [高] VmParallelShutdown 超时后仍释放 worker 在用的 scratch 并复活 workerStop
- 位置：windows-drivers/02_voicemeeter_client/VmPumpCore.h:1398-1435
- 类别：并发与RT
- 证据：WaitForMultipleObjects 3s 返回值未检查；超时照常 CloseHandle 线程与 workerWake、清 stuck/done、InterlockedExchange(&workerStop,0)、free(scratchInG/OutG)。注释只承认销毁引擎残余风险，未覆盖主动 free 与复位 stop。
- 影响：被遗弃 worker 恢复后写已释放 scratch、等已关闭事件；下次 Init 后成僵尸与新池共同认领。UAF。
- 建议：超时 quarantine——不 free、不关 wake、不复位 stop、禁 re-init，整套池泄漏保命。
- 需裁定：否

### WIN-10 [高] VM 桥 DestroyEngines 忽略 RT 排空失败且不等待 straggler
- 位置：windows-drivers/bridge/vm_bridge/VmBridge.cpp:1014-1026（对照 :1215-1229）
- 类别：并发与RT
- 证据：WaitRtDrained 返回 bool 被丢弃，随后持 g_engineMut 销毁全部 engine，无 workStuck 等待；单组销毁有 500ms 等待+超时泄漏，但同样丢弃 WaitRtDrained 返回值。VAIO 侧与 VM :1560 是正确检查的对照。
- 影响：RT/straggler 仍在 process 内时销毁句柄 UAF；与 WIN-09 叠加必现。
- 建议：全量销毁复用单组 quarantine 协议：排空失败或 stuck 未清则泄漏句柄并写 note。
- 需裁定：否

### WIN-11 [高] VAIO 环/WASAPI 声道数无上界校验，scratch 按 8 声道固定分配
- 位置：windows-drivers/bridge/vaio_bridge/VaioBridge.cpp:1102-1107,1400-1408,2240,2383-2390
- 类别：内存安全
- 证据：共享头 snapCh>0 即采纳为 ringChannels 并发几何意图，无 <=8/合法集校验；欠载/不支持路径 memset(scratchIn,0,frames*ringChannels*4)，scratch 恒 4096*8 float、frames 上限 4096——ringChannels=9 满帧即溢出。wasapiChannels 同样只判 >0。读环分支已有 <=8 守卫，未覆盖全部路径。
- 影响：驱动头异常/格式漂移时堆溢出；9–64 声道步进错位。
- 建议：start 与动态跟随统一校验声道/blockAlign/采样率合法集，非法诚实失败或整块静音不按错步进推进。
- 需裁定：否

### WIN-12 [高] VM 插件槽号入口未校验即移位/索引全局数组
- 位置：windows-drivers/bridge/vm_bridge/VmBridge.cpp:2309-2312,2355,2367-2369,2417-2424,2448,2608,2637
- 类别：内存安全
- 证据：vb_plugin_slot_* 多入口未先校验 slot∈[0,kSlots)，直接 1u<<slot（负数/≥32 UB）并写 g_pendHasPreset[g][slot]；:2685 与 :2573 有校验，入口纪律不一致。
- 影响：Dart 正常传 0..3 不触发；导出 ABI 越界即全局数组 OOB 写。
- 建议：所有 slot 入口统一前置校验。
- 需裁定：否

### WIN-13 [高] VaioSampleConvert 合法声明组合下仍有 UB 与满幅翻转
- 位置：windows-drivers/bridge/vaio_bridge/VaioSampleConvert.h:35,80-90
- 类别：正确性
- 证据：32 位容器接受任意 validBits<=32（注释称 8..32，代码放行 1..7）。validBits=32 时 scale=2^31，1.0f 经 (long) 转换在 Windows 32 位 long 上溢出得 INT_MIN 且钳位不触发，满幅正翻满幅负；clampUnit 对 NaN 比较全 false，(long)NaN 同样 INT_MIN；validBits=1 时负数左移 UB。
- 影响：处理后环满幅反相爆音；UB 优化下不可预期。
- 建议：转换前 sanitize NaN/Inf；validBits 合法集与实现一致；32 位量化用 int64/double 先钳可表示范围。
- 需裁定：否

### WIN-14 [高] 桥生命周期并发无统一串行化（VM start 无占位、stop 超时继续拆、vaio_detect 启动窗口开设备）
- 位置：windows-drivers/bridge/vm_bridge/VmBridge.cpp:1590-1592,1777-1805；bridge/vaio_bridge/VaioBridge.cpp:1642-1670（对照 vaio_start starting CAS :1875）
- 类别：并发与RT
- 证据：vb_start 只查 running（1778 才置 1），并发 start 双 memset ctx、双 login 互覆句柄——VAIO 已用 starting CAS 修同型，VM 未同步。vb_stop 等 monitor 3s 返回值未检，超时仍拆解/FreeLibrary，monitor 可能同时 CHANGE 重建。vaio_detect 只在 running==1 时避开开控制设备，starting 窗口仍开设备 IOCTL，与「旧驱动 cleanup 拆映射致 AV」防线不一致。多导出函数查 running 后读 eng[] 与 stop 销毁非全程同锁。
- 影响：并发调用或内部线程交叠时 UAF/双初始化。
- 建议：VM 补 starting/stopping 状态机；stop 超时不继续拆；detect 避开条件扩到 starting；engine 指针统一持锁或代际校验。
- 需裁定：是（Dart 是否保证桥 API 串行，影响定级不影响修法）

### WIN-15 [高] DLL 装载：系统安装目录由环境变量推导排第一、hint 优先、LoadLibrary 无搜索限制
- 位置：windows-drivers/common/DllSearch.h:92-99,108-110；02_voicemeeter_client/VmPumpCore.h:1452-1459；04_asio_driver/AuraAsioEngineLoader.h:61；bridge/asio_bridge/AsioBridge.cpp:543-545；写死兜底 bridge/vm_bridge/VmBridge.cpp:1622-1627、02_voicemeeter_client/VmAudioCallback.cpp:241-246
- 类别：安全
- 证据：①号候选 %ProgramFiles%\AuraDSP 由 GetEnvironmentVariableW 推导，与文件头「不设环境变量覆盖」自述矛盾，启动环境污染时①指向任意目录且优先于 App 同目录。TryLoadEngine 的任意 hint 排在裁定顺序之前无产品树校验；全分区 LoadLibraryW 无 LOAD_LIBRARY_SEARCH_*，依赖仍按默认序搜宿主 EXE 目录与 PATH。Voicemeeter Remote 有写死 C:\Program Files 兜底。
- 影响：利用门槛高（需控制启动环境/hint 来源），但与已裁定搜索顺序/落点口径直接冲突。
- 建议：系统目录改 SHGetKnownFolderPath(FOLDERID_ProgramFiles)；统一 LoadLibraryExW+SEARCH_DLL_LOAD_DIR|SYSTEM32；hint 只接受绝对路径并做产品树校验。
- 需裁定：是（hint 是否可信真相源、VB 写死路径是否豁免）

## 中

### WIN-16 [中] VAIO UNMAP_SHARED_RING 不清 CaptureMuted/CaptureSource
- 位置：windows-drivers/01_vaio_driver/src/ControlDevice.cpp:642-693（对照 UNMAP_PROCESSED :846-849）
- 类别：契约一致性
- 证据：渲染环 UNMAP 成功仅清映射三元组，不动共享头 CaptureMuted/CaptureSource；清零靠桥自觉+Cleanup 兜底。桥 UNMAP 后保持句柄打开或异常漏清，录制端点长期静音或读无人写的处理后环。
- 影响：回环录制被误哑/读陈旧环至句柄关闭。
- 建议：与处理后环同口径，UNMAP 成功同锁清 CaptureMuted=0、CaptureSource=LOOPBACK。
- 需裁定：否

### WIN-17 [中] VAIO 新鲜 MAP_SHARED_RING 不重锚/不重盖共享头，前任映射者可毒化下一会话
- 位置：windows-drivers/01_vaio_driver/src/ControlDevice.cpp MAP_SHARED_RING 新鲜映射分支（约 595-640）；对照 MAP_PROCESSED 锚定 :760-772
- 类别：安全
- 证据：处理后环新鲜映射做 AuraRingAnchorReadCursor，渲染环没有：游标/总量/CaptureMuted/CaptureSource/头几何全继承前任（任意 IU 进程抢先 MAP 可改写）。TotalBytesRead 写极大值使捕获读端恒判无数据永久静音不自愈；CaptureSource=2 残留读陈旧环；头几何毒化递给只读头消费方。
- 影响：跨会话语义毒化，桥重启不必然自愈。
- 建议：新鲜映射 RingLock 内重盖头几何（内核真值）、清 Muted/Source、锚定读游标。
- 需裁定：否

### WIN-18 [中] VAIO 共享头 StreamState 单字段被渲染/捕获两流共写
- 位置：windows-drivers/01_vaio_driver/src/ControlDevice.cpp OnStreamStateChange（约 935-955）；src/MiniportWaveRTStream.cpp 析构与 SetState
- 类别：契约一致性
- 证据：捕获流 PAUSE/STOP/析构把头状态写成非 RUN，即使渲染流正在 RUN，反之亦然；单字段无法表达两流独立状态，与 ActiveRenderStreams 口径互相矛盾。
- 影响：桥若以头 StreamState 判渲染在跑，捕获一停即误判（断路器布防输入）。
- 建议：头状态只由渲染流维护（Capture 直接返回，与 OnFormatChange VAIO-1 口径一致），或拆字段（需 IPC 兼容评估）。
- 需裁定：是（桥侧实际读哪个信号需确认）

### WIN-19 [中] VAIO RUN 边沿计数钳零非原子读-写，与 Interlocked 增减竞态
- 位置：windows-drivers/01_vaio_driver/src/ControlDevice.cpp OnStreamRunEdge（约 958-975）
- 类别：并发与RT
- 证据：InterlockedDecrement 后普通读/写钳零，与另一 CPU 的 InterlockedIncrement 竞态可吞进入计数；GET_STATUS 在 RingLock 内读，写方不持该锁。
- 影响：ActiveRenderStreams（vaiostatus 上升沿布防输入）长期偏低/归零，布防点漂移。
- 建议：InterlockedCompareExchange 钳零，或计数改 RingLock 内维护。
- 需裁定：否

### WIN-20 [中] VAIO 客户端 dwChannelMask 不校验即回写 resultant
- 位置：windows-drivers/01_vaio_driver/src/MiniportWaveRT.cpp:220,327-340
- 类别：契约一致性
- 证据：reqChannelMask 仅为 0 时填默认，非 0 不校验位数/位置组合是否等于固定序（FL FR C LFE SL SR BL BR）原样写入；驱动纯字节搬运，桥按 channel_map 固定序解释，异序掩码协商成功即声道错位无报错。
- 影响：独占/专业软件下环绕互换，静默数据错。
- 建议：非 0 掩码校验等于该宽度期望掩码，否则 STATUS_NO_MATCH（或回写期望掩码）。
- 需裁定：是（是否接受异序掩码属产品口径）

### WIN-21 [已修复] VAIO 捕获/渲染格式可独立协商，环回读端字节直拷无格式约束
- 位置：windows-drivers/01_vaio_driver/src/AuraVaoTables.h（捕获/渲染针共用数据范围）；src/ControlDevice.cpp ReadCaptureSamples/ReadProcessedCaptureSamples；OnFormatChange 对 Capture 直接返回
- 类别：正确性
- 证据：麦克风可协商 44.1k/2ch/16bit 而扬声器 48k/8ch/float，捕获 DMA 按自身时钟从渲染字节流取数，无重采样/声道/位深转换，也无格式相等交集约束。
- 影响：两端点格式不一致时回环变调/噪声/错位，处理后环同理。
- 建议：文档明示约束并在捕获交集或桥侧提示；或格式不一致时喂静音而非垃圾字节。
- 需裁定：是
- 修复（2026-12-13）：捕获 pin 只发布 48k/2ch 位深族（PCM16/24/32/float32，`AuraVaoTables.h`）；`DataRangeIntersection` 锁速率/声道并校验位深（`AuraCaptureFormatAllowed`）；`Init`/`SetFormat` 经 `AuraControlDevice_SetCaptureFormat` 再校验（fail-closed）；读端新增 `common/AuraCaptureConvert.h`（采样率线性插值 + 声道映射 + PCM16/24/24-in-32/float32 编解码），积压超 100 ms 时把游标贴到 20 ms。
- 验证（2026-12-13）：`smoke_vaio_formats` / `smoke_vaio_capture_lock` / `smoke_round7_vaio_fmt` 绿；本机 48k/44.1k/96k 渲染 → 48k 捕获均为 **1000.000 Hz**，40 s 无掉点、无 33.7 s 跳变；捕获设备格式落在 48k/2ch/16 PCM（Windows capture 端点策略），`GetMixFormat` 为 48k/float32；后续扩到 2/8ch、44.1/48/96k，并由 App 在采样率/声道数/声道模式/输入输出模式变化时经 `vaio_sync_formats` 自动同步（8ch 实测 1000.000 Hz）。计划书：`docs/20-执行/VAIO捕获格式锁与麦克风音质修复-实施计划-2026-12-13.md`。

### WIN-22 [中] VAIO SetFormat/SetState/FreeAudioBuffer 与 GetPosition 共享成员无锁（存疑）

**【2026-12-13 复核】仍存疑**：`SetFormat`/`SetState`/`FreeAudioBuffer` 仍在 `PositionLock` 外写共享成员，`GetPosition` 在锁内读。缺 PortCls 的串行化契约；防御性修法：成员更新纳入 `m_PositionLock`。取证见 `verify-doubtful-25-2026-12-13.md`。

- 位置：windows-drivers/01_vaio_driver/src/MiniportWaveRTStream.cpp:211-227,281,301,511,540
- 类别：并发与RT
- 证据：注释承认运行中原地换格式是真实路径；SetFormat 改 BlockAlign/BytesPerSecond、Clock.Start 与 m_KsState 写、FreeAudioBuffer 置空 m_pDmaBuffer 均在 PositionLock 外，Advance/GetPosition 在锁内读。换格式瞬间新旧几何混用；Free 与在途 GetPosition 并发为 UAF 面，靠调用序兜底。存疑点：PortCls 串行化保证未核实。
- 影响：位置/帧格错位，极端 DMA 页 UAF。
- 建议：成员更新纳入 PositionLock（临界区短，PAGE 段可接受）。
- 需裁定：否

### WIN-23 [中] sign_drivers.ps1 目标缺失静默跳过、证书不符仅警告，仍成功退出
- 位置：windows-drivers/01_vaio_driver/sign_drivers.ps1:38-41,59-62,65-73
- 类别：错误处理
- 证据：Sign-Target 对不存在路径跳过 return，四目标全缺失也打印「全部目标签名完成」exit 0；路径硬编码 Release，Debug 签名全跳过无感；证书指纹不符只 Write-Warning。与 r52 无签名裸 .cat 事故同型缺口。
- 影响：调用方误判已签名，Code 52 复发面。
- 建议：缺失即 exit 1（或 -AllowMissing 显式开关）；指纹不符升级失败。
- 需裁定：否

### WIN-24 [中] install_driver.ps1 只签 .cat 不验签名者，清理未达标仍继续安装
- 位置：windows-drivers/01_vaio_driver/install_driver.ps1（New-TestSignature、Invoke-Install、Invoke-Cleanup）
- 类别：错误处理
- 证据：Status 只报 .cat 存在与大小不报签名者，install 前不做在位校验；清理后旧包残留仍 pnputil /add-driver——同版本先未签名后补签被 DriverStore 判已存在跳过暂存的已知陷阱在此路径无拦截。复用同主题证书可能选中 KeyUsage 为空者致签名随机失败（存疑）。
- 影响：装上旧未签名包 Code 52，脚本报成功流程。
- 建议：install 前验 .cat 签名者非空；清理未清零中止并明示。
- 需裁定：否

### WIN-25 [中] VAIO DriverUnload 在任意进程上下文 MmUnmapLockedPages 并释放环（存疑）

**【2026-12-13 复核】仍存疑**：Destroy 仍无条件 `MmUnmapLockedPages`（`ControlDevice.cpp:305,325`）。仓内没有任何强制卸载的实测记录；需要真机保持映射存活时尝试卸载。取证见 `verify-doubtful-25-2026-12-13.md`。

- 位置：windows-drivers/01_vaio_driver/src/ControlDevice.cpp:275-345；src/Driver.cpp DriverUnload
- 类别：内存安全
- 证据：Destroy 发现映射仍在直接 MmUnmapLockedPages，用户态映射解映射要求映射进程上下文，Unload 通常 System 上下文，__try 兜不住；随后释放环/MDL，读写路径只查全局指针非空无引用计数同步。通常句柄未关不卸载、Cleanup 先行，触发面窄。
- 影响：极端拆解时序蓝屏。
- 建议：映射非空只记账不解映射（进程退出 MM 回收），或 KeStackAttachProcess 到持有者；环释放前置空全局指针并与 RingLock 同步。
- 需裁定：否

### WIN-26 [中] VAIO legacy 轨 NonPagedPool 可执行池 + MdlMappingNoExecute 在 Win7 语义（存疑）

**【2026-12-13 复核】存疑 → 误报（证伪，发行包口径）**：packkit 明确排除 legacy 驱动（`installer/packkit/windows/driver.py:38-39`），发行产物恒为 modern 轨（NX 池）。若 legacy 轨入发行包则复活。遗留一处文档不一致待 owner：`Windows通用底层音频驱动与四模式架构方案-2026-10-13.md` 的目标系统仍列 Windows 7 SP1，需二选一（明确不支持 / 入包前 Win7 实测）。取证见 `verify-doubtful-25-2026-12-13.md`。

- 位置：windows-drivers/01_vaio_driver/src/NewDelete.h:47-53；src/ControlDevice.cpp:601,742
- 类别：安全
- 证据：legacy 用 NonPagedPool（Win7 可执行）分配环并映射用户态；MdlMappingNoExecute 为 Win8+ 标志，Win7 未知位语义未交代，若被忽略用户映射为 RWX 内核池页。
- 影响：legacy 轨本地提权面扩大。
- 建议：Win7 实测映射页保护；或文档明示接受。
- 需裁定：是（legacy 轨是否仍在支持矩阵）

### WIN-27 [中] APO 非座位实例 Stop/析构清掉座位实例 telemetry 字段
- 位置：windows-drivers/03_system_apo/ApoEngineHost.cpp:650-662,584-604
- 类别：契约一致性
- 证据：ReleaseResources 无条件清 convReady/ddcReady/enginePathHash/stopStatus，不判 seatOwner_（ReleaseSeat 本身判了）。抢座失败实例保留 tele_ 视图，其 Unlock/析构清零胜者发布值；LoadEngine 失败释放座位后他人接管时同理。
- 影响：App 误报 IR/DDC 未就绪、路径哈希消失，违「仅胜者发布 telemetry」。
- 建议：清理仅 seatOwner_ 时执行；非胜者只 unmap/关句柄。
- 需裁定：否

### WIN-28 [中] APO telemetry 首建初始化与身份盖章无并发保护，输家也可盖章
- 位置：windows-drivers/03_system_apo/ApoEngineHost.cpp:184-213
- 类别：并发与RT
- 证据：OpenTelemetry 在抢座前执行：magic 不符整块 memset、版本旧清尾段、带令牌写 endpointHash/Id，全无原子/锁。并发首开后到者可能在先到者 CAS 抢座后 memset 清掉 seatState；输家同样盖章。endpointId[80] 截断后与全串 wcscmp，令牌超 79 字符恒判碰撞（现行 id 约 42 字符未触发）。
- 影响：座位被清致双引擎/无引擎；身份撕裂读。
- 建议：仅创建者初始化；盖章移到抢座成功后；碰撞按截断口径比对或存哈希+长度。
- 需裁定：否

### WIN-29 [中] APO 几何过渡期恒静音无超时回落，引擎错误状态被吞
- 位置：windows-drivers/03_system_apo/ApoEngineHost.cpp:752-780,793/800/815
- 类别：正确性
- 证据：active≠requested 整块清零静音推进，pending 永不激活则每块恒静音、fault_ 不置位不回落透传；fnGetActiveGeometry_ 失败同样清零报成功；三处 fnProcessGeometry_ 返回值丢弃，dst 未写/半写仍报成功；active 几何未 ValidGeometry 校验即步进（存疑依赖引擎自律）。
- 影响：一次几何异常持续静音而非透传，面板仍显处理中。
- 建议：过渡静音设上限超限闩锁透传报 fault；process 非 OK 回落透传拷贝；active 先校验。
- 需裁定：是（过渡静音容忍上限）

### WIN-30 [中] APO LockForProcess 不校验格式，CheckFormat 可返回非 float 对侧格式
- 位置：windows-drivers/03_system_apo/AuraApo.cpp:179-208,231-251
- 类别：契约一致性
- 证据：IsFloat32Type 只看 format tag 不查 bits/container/声道/率；CheckFormat 对侧不一致直接返回对侧不验 float32；Lock 只取 in 格式 channels/rate/blockAlign 不验 float32 与 in/out 一致即按 float 步进起引擎。
- 影响：宿主异常给出 PCM16 或 in/out 不一致时按 frames*ch*4 读写越界。正常协商不可达，属纵深缺失。
- 建议：Lock 断言 float32/bits=32/in-out 一致，不符 APOERR_INVALID_CONNECTION_FORMAT；CheckFormat 返回对侧前同验。
- 需裁定：否

### WIN-31 [中] APO 中转围栏只做词法检查，不防 junction/symlink 与中转根 ACL 漂移（存疑）

**【2026-12-13 复核】存疑 → 确认（需裁定）**：围栏只做词法规范化（`ApoEngineHost.cpp:67-78`，`GetFullPathNameW` 不碰文件系统）；中转根由 App 以当前用户身份新建、未加固 DACL（`apo_transit.dart:86-98`，只给 LocalService 加读）。参数块写方（同一用户的进程）正是围栏自述威胁模型里「写方被劫持」的主体，可在根内植 junction，词法围栏照过。跨用户可写性仍需真机 `icacls` 取证后再定中/低。未修；修法：建根后加固 DACL + APO 侧按最终路径复核。取证见 `verify-doubtful-25-2026-12-13.md`。

- 位置：windows-drivers/03_system_apo/ApoEngineHost.cpp:51-79；apo_config.cpp:2559-2587
- 类别：安全
- 证据：IsUnderTransitRoot 用 GetFullPathNameW 词法规范化不解析 reparse point，apo-assets 内/本身 junction 指向外部时前缀检查仍过；doctor 只保证根存在且 LocalService 可读，不校验普通用户写权；App 侧 icacls 授权不在本分区未核实。
- 影响：围栏对链接路径失效；中转文件可被同机进程替换时 audiodg 文件解析面暴露。
- 建议：GetFinalPathNameByHandleW 或逐级 reparse 复核真实路径；doctor 加写权审计。
- 需裁定：是（先核 App 侧 icacls 实际授权再定级）

### WIN-32 [中] APO doctor 把普通版引擎 DLL 判为合格，与 A2 铁律矛盾
- 位置：windows-drivers/03_system_apo/apo_config.cpp:2448-2465
- 类别：契约一致性
- 证据：engine_dll 检查在纪律版缺失时普通版存在即 ok，但 APO 只认纪律版缺失透传，普通版在位无作用；检查目录取 ModuleDir() 而非 FindDll() 目录，AuraApo 在候选子目录时查错目录。
- 影响：doctor 全绿但 APO 恒透传，排障误导（假绿同类）。
- 建议：仅纪律版判 ok，普通版作 detail 注记；目录与 FindDll 对齐。
- 需裁定：否

### WIN-33 [中] APO install 覆盖厂商 Association/ProcessingModes，composite 丢弃 SZ 形厂商值
- 位置：windows-drivers/03_system_apo/apo_config.cpp:2786,2872-2905,2845-2871
- 类别：正确性
- 证据：Association 无条件写空 GUID；ProcessingModes 不含默认模式时整表替换仅 {kDefaultMode}，厂商 raw/communications 模式挂载期间失效；composite 现值 REG_SZ 时 list 从空开始，厂商 CLSID 不保留；present 判重大小写敏感，小写我方 CLSID 重复追加。
- 影响：挂载期间厂商音效/复合共存被破坏，与 composite 定位相悖。
- 建议：ProcessingModes 追加而非替换；composite 读 SZ 并入列表；判重用 GuidEq。
- 需裁定：是（Association 写空 GUID 是否既定语义）

### WIN-34 [中] APO 快照保真缺口：JSON 丢 raw/expand 类型，hadKey=0 删整键，部分快照当首份保留
- 位置：windows-drivers/03_system_apo/apo_config.cpp:595-631,1405-1424,1629-1630
- 类别：正确性
- 证据：ToJson 对 REG_BINARY 等 raw 与 REG_EXPAND_SZ 输出空串/普通串，JSON 还原丢数据或改类型；快照存在即保留首份，首份若崩溃写一半残缺后续永不补全；HadFxPropertiesKey=0 还原 RegDeleteKeyW 整键，挂载后厂商/系统写入的非受管值一并丢失。
- 影响：卸载还原不精确，极端丢厂商 FX 配置。
- 建议：JSON 带类型标记+raw 十六进制；快照完整性校验后才算首份；删整键前确认仅剩我方值否则逐值删。
- 需裁定：否

### WIN-35 [中] APO endpoint-props 校验缺失：非法 mode/fill 可冻结几何，clear 假报成功
- 位置：windows-drivers/03_system_apo/apo_config.cpp:1828-1874,3371-3384；AuraApo.cpp:141-175
- 类别：正确性
- 证据：mode/fill 不校验取值域，_wtoi 任意整数写入置 flags；APO 原样读入，非法 mode 使几何请求恒失败连带 channels.count 冻结。flags 现值读取不查类型/长度；clearAll 忽略全部 RegDeleteValueW 结果恒返回 0。参数块覆写表 mode 同样无值域校验。
- 影响：一次误传参端点几何永久卡死无报错；分离后令牌残留。
- 建议：写侧只接受 0/1/keep/clear；读侧值域钳制/拒绝；clear 汇总删除结果（NOT_FOUND 视为成功）。
- 需裁定：否

### WIN-36 [中] APO 注册表字符串未保证 NUL 结尾即按 C 串读，MULTI_SZ 可越界读
- 位置：windows-drivers/03_system_apo/ApoInspector.cpp:24-35,143-159；apo_config.cpp:663-672,779-786
- 类别：内存安全
- 证据：Inspector 忽略返回 len 直接 WideToUtf8(buf)，值填满 256 wchar 或无 NUL 时越界读，友好名不查 type；apo_config MULTI_SZ 以 std::wstring(cur) 找串尾，末串无 NUL 越过 cb 读；FriendlyName PROPVARIANT 未查 vt 即读 pwszVal（AuraApo 侧查了）。
- 影响：厂商/异常注册表值使 apo_config（提权进程）与 inspector 崩溃。
- 建议：按返回字节数构造 wstring 截断；MULTI_SZ 逐串以剩余长度为界；先查 vt。
- 需裁定：否

### WIN-37 [中] APO 可信测试 DLL 与生产 DLL 同目录产出，分发排除无证据（存疑）
- 位置：windows-drivers/CMakeLists.txt:287-307；03_system_apo/ApoEngineHost.cpp:1331-1396
- 类别：安全
- 证据：AuraApoTrustedTest.dll 虽 EXCLUDE_FROM_ALL，但 apo_engine_test 依赖它，产物与生产 AuraApo.dll 同落 out/；含插件任意路径加载（仅中转围栏）与 telemetry reserved 字触发的阻塞/busy/等待失败钩子。本分区及 installer/tools/.github 内未检索到分发排除规则（打包在分区外未核实）。
- 影响：打包按目录 glob 收集时测试后门随发行包出货。
- 建议：打包清单显式排除并断言 dist 不含 TrustedTest；或测试 DLL 独立目录产出。
- 需裁定：是（需打包侧确认排除证据后销项）

### WIN-38 [中] 桥/VM/VAIO RT 路径无 SEH 包裹引擎/插件 process（存疑）
- 位置：windows-drivers/02_voicemeeter_client/VmPumpCore.h processGeometry 直调处；bridge/vaio_bridge/VaioBridge.cpp fnProcessGeometry 直调处
- 类别：错误处理
- 证据：全分区 grep __try/__except/SetUnhandledExceptionFilter 零命中；引擎内部托管边界不在本分区未审，不能断言全系统无隔离（与 WIN-04 同根，分区不同）。
- 影响：若引擎内无逐槽 SEH，插件 RT 内 AV 直接杀 App。
- 建议：确认引擎侧托管边界；若无，桥层 RT 调用点加 SEH 旁路。
- 需裁定：是（引擎内是否已有逐槽 SEH 托管）

### WIN-39 [中] VB 回调 nbi/nbo<8 时仍访问组内 8 个指针槽（存疑）

**【2026-12-13 复核】仍存疑**：`nbi`/`nbo` 小于 8 时强制 `ng=1` 后访问组内 8 槽属实（`VmPumpCore.h:1031-1032`、`:726-728`）。缺 Voicemeeter 契约，仓内只见 8 组（Potato）记录。取证见 `verify-doubtful-25-2026-12-13.md`。

- 位置：windows-drivers/02_voicemeeter_client/VmPumpCore.h:1021,1030-1031,725-728,756-758
- 类别：内存安全
- 证据：入口只要求 nbo>=2，ng=min(nbi,nbo)/8 为 0 时强制 ng=1；随后预拷贝/清零 base+2..base+7 的 r/w（有空守卫）。槽在结构体数组内，风险取决于 VB 是否清零未用槽——注释称未路由总线可给空指针，槽内容不可全信。
- 影响：VB 留非空垃圾指针时 memcpy/memset 到任意地址。
- 建议：不足 8 不强制 ng=1，或组内访问按 min(8,nbi,nbo) 钳制。
- 需裁定：是（VB 契约是否保证 8 倍数且未用槽清零）

### WIN-40 [中] VM 并行 straggler 超时后仍写旧 VB buffer 并与下一块归约竞态
- 位置：windows-drivers/02_voicemeeter_client/VmPumpCore.h:1054-1059,1221-1226,724
- 类别：并发与RT
- 证据：fan-in 超时回调返回，worker 仍读旧 ab->r/写旧 ab->w，VB 下一块可能复用同一 buffer；下一块清归约槽，straggler 结束又写。冻结组防引擎重入防不了 VB 回收 buffer；vm_parallel_test straggler 场景用独立 Rig buffer 未覆盖复用。
- 影响：旧音频写回新块（爆音/串话）。
- 建议：至少文档化残余；评估 straggler 输出改写 scratch 后丢弃。
- 需裁定：是（是否接受为已知残余）

### WIN-41 [中] VAIO 指定端点找不到时静默回落默认/第一个非 AuraVAIO 端点
- 位置：windows-drivers/bridge/vaio_bridge/VaioBridge.cpp:2122,2154-2201
- 类别：契约一致性
- 证据：output_endpoint_substr 无匹配或只匹配 AuraVAIO 时改用系统默认渲染端点，默认也是 AuraVAIO 时选第一个非 AuraVAIO；note 未明示回落；子串匹配同名设备取第一台。
- 影响：音频送到未选择设备无提示。
- 建议：回落写 note/状态明示；或指定缺失诚实失败。
- 需裁定：是（是否允许回落）

### WIN-42 [中] VAIO 桥 COM 初始化/反初始化不配平
- 位置：windows-drivers/bridge/vaio_bridge/VaioBridge.cpp:1674,1721,474
- 类别：正确性
- 证据：vaio_detect 忽略 CoInitializeEx 结果无条件 CoUninitialize，线程已 STA 返回 RPC_E_CHANGED_MODE 时反初始化宿主已有 COM；DestroyWasapi 无条件 CoUninitialize，未走 WASAPI 分支的失败路径也可能多反一次。对照 :1810 正确检查 SUCCEEDED。
- 影响：宿主 COM 引用计数打乱，后续 COM 调用随机失败。
- 建议：全路径按 SUCCEEDED(hr) 配平。
- 需裁定：否

### WIN-43 [中] VAIO 泵自判端点死亡清 running 后直接 start 覆盖未拆资源
- 位置：windows-drivers/bridge/vaio_bridge/VaioBridge.cpp:1045,1169,1612,1879-1882
- 类别：错误处理
- 证据：泵退出后 WASAPI/引擎/环映射/线程句柄仍在；vaio_stop 已专门处理此态，vaio_start 不查残留直接 memset tc 复位。
- 影响：未先 stop 就 start 时句柄覆盖、双映射、旧资源失联。
- 建议：start 检测残留先走 stop 拆解或返回明确错误码。
- 需裁定：是（桥契约是否要求调用方先 stop）

### WIN-44 [中] VM start 失败泄漏并行池，monitor 创建失败未检
- 位置：windows-drivers/bridge/vm_bridge/VmBridge.cpp:1767,1770-1778,1592
- 类别：错误处理
- 证据：VmParallelInit 后 start 失败只 DestroyEngines+LeaveCtl 未 VmParallelShutdown；下次 start memset ctx 丢弃句柄，旧 worker 仍持 &g_b.ctx。CreateThread(MonitorProc) 失败未检仍置 running，CHANGE 重建与采样率跟随永久缺失。
- 影响：僵尸 worker 认领新代任务；或桥「在跑」无 monitor。
- 建议：失败路径补 shutdown；monitor 失败视为 start 失败。
- 需裁定：否

### WIN-45 [中] VM 门控 Configure 与 RT Tick 并发写同一 SilenceGate
- 位置：windows-drivers/bridge/vm_bridge/VmBridge.cpp:1038-1048,1182,1346,1446
- 类别：并发与RT
- 证据：monitor 采样率变化时直接写每组 gate enabled/阈值并 Reset，RT 可能正对其它组 Tick/NoteOutput；SilenceGate 普通 struct 无原子/锁。Gate 本身 RT 面零分配零锁无问题，问题在控制面写入时机。
- 影响：门控误判，极端阈值/hold 撕裂。
- 建议：Configure 改 RT 侧代际发布或仅回调停顿时执行。
- 需裁定：否

### WIN-46 [中] VM StopBgThread 无限 join，插件 load 挂死则 stop/重建永久卡住
- 位置：windows-drivers/bridge/vm_bridge/VmBridge.cpp:596-607
- 类别：错误处理
- 证据：g_bgThread.join() 无超时，注释称上界约一个实例加载时长但 load 本身无上界；LoadGroupForSlot 持 g_engineMut 做秒级 load 同理阻塞关路/卸载。
- 影响：单个坏插件使 stop 与 CHANGE 重建永久挂死。
- 建议：有界等待+超时 quarantine，或 load 移出引擎锁。
- 需裁定：否

### WIN-47 [中] 参数串固定缓冲静默截断（VM 桥 4096 / ASIO 桥 4096），与 VAIO 已修口径不一致
- 位置：windows-drivers/bridge/vm_bridge/VmBridge.cpp:1365；bridge/asio_bridge/AsioBridge.cpp:359-405；04_asio_driver/AuraAsioEngineLoader.h:188-224；AuraAsioDriver.cpp:16-31
- 类别：正确性
- 证据：VM/ASIO 桥 char buf[4096] strncpy 截断，超长尾部参数静默丢失不计 paramsFailed（VAIO 已动态分配+>64KB 整串拒绝，驱动侧已按 payload cap 修正，桥侧未跟）。另 id= 空值 atoi 得 0 真实下发清零增益类参数；超长数字 atoi UB；值含 e/E 的整数被误判 float 靠引擎拒收。VM ApplyParamsString 未写 channels 镜像，CHANGE 后几何可能回落（存疑 Dart 是否另行补发）。
- 影响：参数静默丢失/被改写无信号，重建后声道回落。
- 建议：同步 VAIO 动态分配+超限整串拒绝；空值跳过、strtol/strtof 范围钳制、截断计数上报；镜像写入与引擎确认绑定。
- 需裁定：是（Dart 是否 start 后补发 set_param）

### WIN-48 [中] VM idle 判定只看 FL/FR 输出可能截断环绕尾音；旁路下测试信号未真正输出
**【2026-12-28 前半已修：引擎生效路径 idle 判定的「输出残量」改看全部 procCh 槽（首个非零样本即停），主对静音而环绕有混响尾音时不再提前转 idle 切尾音；`smoke_r47_vb_channel_discipline` 增契约检查。后半（旁路＋测试信号时听到的是主输入而非测试信号）属预期行为裁定，未动，见待处理列表 §1.2。真机听感归 owner】**
- 位置：windows-drivers/02_voicemeeter_client/VmPumpCore.h:920-928,932-933
- 类别：正确性
- 证据：outSilent 只由主对决定，输入进料集已扩全部 feed slots 而输出残量未扩；FL/FR 零、环绕有混响尾音且输入精确静音满 idle 后进 idle 直通切尾音，与 SilenceGate 全声道 outPeak 口径不一致。旁路写回原始 inL/inR 而非 scratch 测试信号，与注释预期不符。
- 影响：尾音截断；bypass+test 听到的仍是主输入。
- 建议：idle 输出残量扩全部 procCh 槽；旁路+test 写回测试信号或修正契约。
- 需裁定：是（bypass+test 预期行为）

### WIN-49 [中] ASIO 驱动 loader 无 ABI 校验且 setParam 缺失不否决装载
- 位置：windows-drivers/04_asio_driver/AuraAsioEngineLoader.h:61-92
- 类别：契约一致性
- 证据：桥侧加载强校验 auradsp_abi()，驱动侧不查；候选序系统安装优先，便携驱动可能先命中旧版已装引擎，只要 geometry 三符号存在即装载，帧/几何布局代际不一致静默错读。fnSetParam 缺失不否决，ApplyParamsString 恒 -1 参数永不下发无可见错误（viz 缺失有可选注释，setParam 无）。
- 影响：升级/混装参数失效或遥测错位无信号。
- 建议：与桥同口径校验 abi 不符试下一候选；setParam 列必需符号。
- 需裁定：否

### WIN-50 [中] ASIO 几何请求失败无重试：驱动侧永久静音
- 位置：windows-drivers/04_asio_driver/AuraAsioDriver.cpp:214,713,828-832
- 类别：正确性
- 证据：RequestEngineGeometry 失败后 requestedGeometry 不发布，泵 geometryReady 恒假逐块静音；ControlLoop 仅参数 seq 变化时再 Pull，无失败重试。一次瞬时失败直到 App 下次改参前 DAW 全程无声，遥测 running/heartbeat 正常表面像在跑。
- 影响：静默无声故障难定位。
- 建议：ControlLoop 对未就绪几何低频重试或保留待重试标记。
- 需裁定：否

### WIN-51 [中] ASIO 桥 start 前半程未串行化，enumerate 在调用线程跑 COM
- 位置：windows-drivers/bridge/asio_bridge/AsioBridge.cpp:509-545；04_asio_client/AsioHost.cpp:73-79
- 类别：并发与RT
- 证据：头文件宣称 start/stop 经 STA 控制线程串行，实际只有步骤 3-8 进 asioctl；前半程在 Dart 调用线程：并发 start 双双通过 running 检查、ResetSession memset 踩运行中 RT；start 进行中 stop 因 running=0 幂等返回随后 start 置 1，stop 被吞。enumerate 的 SDK 列表任意套间 CoInitialize/析构 CoUninitialize，MTA 调用线程可能解掉调用方初始化计数（存疑）。status/set_param 查 running 后用 engine 与 stop DestroyEngine 无锁，靠单线程假设。
- 影响：多 isolate 并发竞态崩溃；COM 计数失衡。
- 建议：start 全程进 asioctl 或加桥级互斥；文档化单调用线程契约。
- 需裁定：是（调用方是否保证单线程串行）

### WIN-52 [中] ASIO 共享块信任边界：IU 全权 + 预创建抢占
- 位置：windows-drivers/04_asio_driver/AuraAsioDriver.cpp:559-598；AsioDriverShared.h:42,64
- 类别：安全
- 证据：参数块/遥测块同会话任意进程可写：注入参数串（增益拉满、graph.order、mute/bypass、端点序号触发汇重开 DoS）或预创建遥测伪造 DAW 在场/电平；驱动接管预存块只验 magic 不验写者。Dart 注释自认此面（APO 侧 N1 已关、ASIO 未关）。
- 影响：同会话恶意/误写进程可控 DAW 内引擎参数与 App 显示。
- 建议：SDDL 收紧 OW（同用户本就同 OW，IU 段可删）；接管校验 version 与字段合理域。
- 需裁定：是（是否接受同会话信任边界）

### WIN-53 [中] ASIO 桥读遥测不设防：端点串未终止读越界、NaN 进 JSON
- 位置：windows-drivers/bridge/asio_bridge/AsioBridge.cpp:784-820,857-892
- 类别：内存安全
- 证据：WideCharToMultiByte(...,sinkEndpointId,-1,...) 假设 96 wchar 内必有 NUL，抢占/陈旧块填满无 NUL 读穿 592B 视图可能 AV。peak/sr 未验有限性，NaN 经 %.6f 输出 nan 使 JSON 非法 Dart 解析失败整段状态丢失。静态 view/hMap 无锁，status 并发可 unmap 后使用。
- 影响：异常块崩 App 或状态面整体失效。
- 建议：定长转换+强制终止；浮点有限性钳制；映射访问加锁或明示单线程契约。
- 需裁定：否

### WIN-54 [中] ASIO RT 泵内阻塞：汇重开 COM、WASAPI 排水、自旋 syscall
- 位置：windows-drivers/04_asio_driver/AuraAsioDriver.cpp:875-882,1041-1061,1159-1163
- 类别：并发与RT
- 证据：端点切换泵线程做 COM 创建/Initialize/注册表读（注释自认数十 ms dropout），且在 MMCSS Pro Audio+TIME_CRITICAL 线程；每块 Drain 走 GetCurrentPadding/GetBuffer/ReleaseBuffer；尾部自旋逐次 WaitForSingleObject(0) 系统调用，烧满至多 1ms/块与同核 DAW 线程争抢。WASAPI 排水属设计内，汇重开与自旋可移出。
- 影响：掉音、抖动、功耗，违零锁/零系统调用口径。
- 建议：汇重开移控制线程双缓冲交接或降优先级；自旋改 YieldProcessor+QPC 检查。
- 需裁定：是（汇重开 dropout 是否可接受为现状）

### WIN-55 [中] ASIO WASAPI 汇指定端点激活失败不回落默认端点
- 位置：windows-drivers/04_asio_driver/AuraAsioWasapiSink.cpp:36-62,72-115
- 类别：错误处理
- 证据：注释口径失效回落默认，实现只在 GetDevice 失败时回落；端点存在但禁用/占用时 Activate/Initialize 失败直接 Close，遥测 sinkOpen=0 DAW 全程无声不试默认。
- 影响：拔掉/禁用所选设备后 ASIO 静默无声须手动改设置。
- 建议：指定端点任一步失败清状态重试默认，遥测如实标记回落。
- 需裁定：否

### WIN-56 [中] ASIO 汇声道掩码未读：端点布局假设与流序一致
- 位置：windows-drivers/04_asio_driver/AuraAsioWasapiSink.cpp:88-98；AuraAsioDriver.cpp:1041-1061
- 类别：正确性
- 证据：只取 nChannels 不读 dwChannelMask；6 声道端点掩码可能是 5.1 后置（BL/BR）而非侧置（SL/SR），按下标直推环绕错位；sinkCh 3/5/7 奇数时 chmap_fold_frame 无表组合回落顺序截断，环绕内容丢失。
- 影响：特定端点布局声场错位/丢声道无提示。
- 建议：Open 读掩码按位置映射（至少识别 5.1 后置/侧置）；奇数宽度明确折叠规则或回落立体声。
- 需裁定：是（奇数端点是否在支持范围）

### WIN-57 [中] ASIO 客户端 WriteSample 不钳制：超幅/NaN 转换 UB
- 位置：windows-drivers/04_asio_client/AsioHost.cpp:398-412,687,704,721
- 类别：正确性
- 证据：Int32/24/16 写出直接 lrintf(v*满幅)，引擎输出可超 1.0、NaN/Inf 可达；lrintf 溢出 UB，实际可能回绕反相满幅爆音。Float 超幅直通。
- 影响：大增益/异常信号爆音而非限幅。
- 建议：写出前钳 [-1,1] 且 NaN→0（与汇侧整数转换口径一致，汇侧已钳）。
- 需裁定：否

### WIN-58 [中] ASIO 探针/tone 参数编码：argv ACP 与 UTF-8 匹配键不一致
- 位置：windows-drivers/04_asio_client/asio_probe.cpp:47,74,90；asio_tone.cpp:99-107；AsioHost.cpp:172,180
- 类别：契约一致性
- 证据：编译 /utf-8 已齐，但 main(char* argv[]) 中文 Windows 为 GBK 字节，与 UTF-8 nameUtf8 永不匹配，中文驱动名无法 --only/--driver 选中。caps.driverName 驱动自报 ANSI 原始字节直进 JSON 输出非法 UTF-8；info.name/errorMessage 填满不终止时赋值与 %s 越界读。
- 影响：中文名驱动探针不可选、JSON 损坏；劣质驱动越界读。
- 建议：wmain/GetCommandLineW 转 UTF-8 匹配；driverName 经 ansi_to_utf8；定长拷贝强制终止。
- 需裁定：否

### WIN-59 [中] ASIO asioctl 同步等待无超时、重入死锁、异常穿透
- 位置：windows-drivers/bridge/asio_bridge/AsioBridge.cpp:56-103
- 类别：错误处理
- 证据：Run 对 done 事件 INFINITE 等待，第三方驱动 open/start/stop 挂死即 App 调用线程永久挂死（探针侧已有 3s 超时口径桥侧无）；job 内回调反入桥 API 再次 Run 投递自身线程自等死锁；job 抛异常穿透 ThreadMain 杀进程且调用方永等。
- 影响：劣质驱动一次挂死拖死 App 音频面。
- 建议：等待超时并标记控制线程毒化；同线程重入直执行；job 包 try/catch 转错误码。
- 需裁定：是（超时后会话处置口径）

### WIN-60 [中] vaio_multichannel_probe 按 root#media 认设备并改写声道配置、恢复写死 7.1
- 位置：windows-drivers/tools/vaio_multichannel_probe.cpp:43,119-145
- 类别：正确性
- 证据：拓扑设备仅以路径含 root#media 判定 AuraVAIO（其它 root-enumerated 虚拟音频设备同样命中），随后 SET ChannelConfig=Quad，恢复无条件写 7.1 不回读原值；中途被杀停在 Quad。
- 影响：改错设备或把用户立体声/5.1 配置改成 7.1 不自知。
- 建议：硬件 ID/友好名确证；SET 前保存 GET 原值原样恢复；或 --mutate 显式开关。
- 需裁定：否

### WIN-61 [中] Linux plugin_host_x86 注释称默认 OFF、代码默认 ON
- 位置：linux/CMakeLists.txt:468-470
- 类别：契约一致性
- 证据：注释「需要 multilib，故默认 OFF」，option(... ON)；packkit linux/build.py 又显式 -DAURADSP_BUILD_HOST_X86=ON。
- 影响：无 multilib 干净机跑 build_engine.sh preset 全量构建直接链接失败；注释与行为相反误导判读。
- 建议：二选一对齐（改 OFF 保留 packkit 显式 ON，或改注释并 configure 期探测 multilib 降级）。
- 需裁定：是（默认开/关属发行口径）

### WIN-62 [中] auradsp_wincompat / auradsp_wincompat_apo 缺 /utf-8，源含中文无 BOM
- 位置：windows/CMakeLists.txt:177-181,434-438
- 类别：契约一致性
- 证据：engine/platform/windows/win_compat.cpp 无 BOM 含中文注释（nonascii 171 字节）；两目标只设 CXX_STANDARD/CRT（apo 版另 /guard:cf）无 /utf-8。同文件其余目标及新修 projectM 桥均已带。probe_topology_test（:288-292）亦缺但源纯 ASCII 仅一致性问题。
- 影响：GBK 代码页 MSVC 误读注释吞行风险——wincompat 是 Win7 CreateFile2 回退，apo 版进 audiodg 纪律引擎；当前字节组合未触发属侥幸。
- 建议：两目标补 /utf-8（顺带 probe_topology_test）。
- 需裁定：否

### WIN-63 [中] projectM render_pixels 无输出缓冲容量参数，resize 竞态可越界写
- 位置：visualizer/projectm_bridge/projectm_bridge_api.h:180-181；projectm_bridge.cpp:1463-1475,1103-1112
- 类别：内存安全
- 证据：API 只收裸指针，need 按当前 width/height 算并与 front 比对后 memcpy；调用方按先前尺寸分配后并发 resize 变大，front 与新 need 一致时 memcpy 超调用方分配。width/height 分两次写，渲染线程可读新旧混合尺寸。
- 影响：多线程宿主堆溢出；当前 Dart 单线程串行未触发。
- 建议：ABI 加 out_capacity，或文档钉死 resize 与 render_pixels 不得并发由宿主保证。
- 需裁定：是（ABI 变更）

### WIN-64 [中] projectM Android EGL：destroy 一实例 eglTerminate 共享 display 波及其它实例

**【2026-12-13 复核】存疑 → 误报（证伪，现 App 口径）**：库层每实例 `eglTerminate` 无引用计数属实，但 Dart 侧 `ProjectMBridgeFactory` 是进程级单例且同时只持一个 native 句柄（`projectm_native_bridge.dart:625-638`、`:229-232`），「多实例并存、销毁其一」在现 App 不可达。可选加固：`EglContext` 对 display 做进程级引用计数。取证见 `verify-doubtful-25-2026-12-13.md`。

- 位置：visualizer/projectm_bridge/projectm_bridge.cpp:265-285,200-207
- 类别：错误处理
- 证据：每实例独立 init/terminate 同一 EGL_DEFAULT_DISPLAY 无引用计数；多实例并存销毁其一使其它 context/surface 失效。WGL/GLX 无此问题。存疑：现 App 是否单实例。
- 影响：Android 双实例时一毁全毁、渲染静默停帧。
- 建议：display 级引用计数，或进程级单例只 init 一次不 terminate。
- 需裁定：否（先确认实例数）

### WIN-65 [中] vaio_bridge_loopback_check：chopplay 模式与文档不符 + 多处空指针直用
- 位置：windows-drivers/tools/vaio_bridge_loopback_check.cpp:221,330-331,378,223,245-253,268-284,312-321
- 类别：正确性
- 证据：头注 chopplay=只灌音 120s 桥外部驱动，但 useCapture=(mode!="playonly") 使其走录制分支时长默认 6s 即停；未知 mode 不报错静默录 6s。fopen/GetMixFormat/Initialize/GetService/Activate/GetProcAddress 结果未判空即解引用/调用；aged 模式 capClient 先 Start 空转 90s 不排空，1s 环溢出录制头段陈旧/断续。
- 影响：取证工具异常时崩溃或产出误导录音，判读失真。
- 建议：mode 白名单校验；chopplay 归非录制；关键返回值判空退出；aged 刺激前再 Start。
- 需裁定：否

### WIN-66 [中] vaio_bridge_test 假阳性：关键 rc 全忽略仍报 SUCCESS
- 位置：windows-drivers/tools/vaio_bridge_test.cpp:105,142-180,186-193
- 类别：测试缺口
- 证据：ab_abi_version 只打印不与期望 1 比对；set_param/test_start/bypass/test_stop/stop 返回值全丢弃；最终仅以 status 含 "running":false 判成功。viz 帧长 1600/电平偏移 272 写死不 include 契约头；buf 以 %s 打印未保证 NUL 结尾，桥写满 4096 时越界读。
- 影响：冒烟绿不代表参数/测试音通路正常。
- 建议：逐项断言 rc 与 ABI 版本；帧布局 include 头或 static_assert。
- 需裁定：否

## 低

### WIN-67 [低] VAIO GET_DEBUG_LOG 持有者校验与读清之间 TOCTOU 窗口
- 位置：windows-drivers/01_vaio_driver/src/ControlDevice.cpp:875-905
- 类别：并发与RT
- 证据：校验在 MappingMutex 内、释放后才 DebugLock 内拷贝清零；窗口内他人 MAP 成持有者后非持有者读清仍执行。锁序 MappingMutex→DebugLock 与现有 MappingMutex→RingLock 不冲突，可持锁完成。
- 影响：诊断日志被非持有者读走清掉（窄窗口）。
- 建议：校验与拷贝清零同持 MappingMutex。
- 需裁定：否

### WIN-68 [低] VAIO 同进程二次 MAP 不更新文件对象归属，首句柄关闭即拆映射
- 位置：windows-drivers/01_vaio_driver/src/ControlDevice.cpp MAP 两分支「已映射同进程返回既有 VA」路径
- 类别：契约一致性
- 证据：二次 MAP 返回既有地址但 g_pMappedFileObject 仍指首个文件对象；首句柄 Cleanup 即解映射，第二句柄持有者无感知。UNMAP 只认进程不认文件对象，同进程任意句柄可拆桥映射。
- 影响：同进程探测/工具句柄误拆在用映射。
- 建议：映射引用计数或文件对象集合；或文档明示进程级独占语义。
- 需裁定：否

### WIN-69 [低] VAIO PEPROCESS/PFILE_OBJECT 裸指针比对无引用，ABA 面
- 位置：windows-drivers/01_vaio_driver/src/ControlDevice.cpp:38-52
- 类别：内存安全
- 证据：g_pMappedProcess/g_pDebugLogHolder/g_pMappedFileObject 均不 ObReferenceObject，仅靠 Cleanup 清除；对象地址复用后指针相等误判理论面存在。
- 影响：极低概率权限误判。
- 建议：存 PID+创建时间或 ObReferenceObject 配对释放。
- 需裁定：否

### WIN-70 [低] VAIO DataRangeIntersection/Init/SetFormat 格式字段防御校验不足（存疑）

**【2026-12-13 复核】仍存疑，范围收窄**：捕获半已由 `e37bebdb`（WIN-21）改为校验后失败关闭（`MiniportWaveRTStream.cpp:161-176`、`ControlDevice.cpp:1080-1118`）。渲染半未修：`MiniportWaveRTStream.cpp:141` 只查 `nBlockAlign`/`nAvgBytesPerSec` 非零即发布共享头，`ControlDevice.cpp:1029-1078` 不校验。仍缺 PortCls 是否只递协商格式的契约证据。取证见 `verify-doubtful-25-2026-12-13.md`。

- 位置：windows-drivers/01_vaio_driver/src/MiniportWaveRT.cpp:146,209；src/MiniportWaveRTStream.cpp:140-150,205-215
- 类别：正确性
- 证据：仅凭 FormatSize 声明读 WAVEFORMATEXTENSIBLE 字段；Init/SetFormat 不校验声道∈{2,4,6,8}/位深/采样率，也不校验 nBlockAlign/nAvgBytesPerSec 自洽即发布共享头；NewStream 不校验 Pin 与 Capture 方向一致。PortCls 通常只递协商格式，故存疑。
- 影响：异常格式下桥按错几何读环。
- 建议：发布前自洽性校验，不符 STATUS_INVALID_PARAMETER。
- 需裁定：否

### WIN-71 [低] VAIO VirtualClock 长间隙 Advance 返回值 ULONG 截断、重复 RUN 丢流逝时间
- 位置：windows-drivers/01_vaio_driver/src/VirtualClock.cpp:103-128；src/MiniportWaveRTStream.cpp:281
- 类别：正确性
- 证据：BytesAdvanced 为 ULONGLONG 返回 (ULONG) 截断，PlayOffset 按全量推进，间隙超约 1.5 小时（768KB/s 时 4GB）拷贝窗口与播放位置错位（帧格因 2^32 可被 BlockAlign 整除保住）。已 RUN 重复 SetState(RUN) 无条件重锚 LastQpc，上次 GetPosition 以来流逝段丢弃非刷入环。
- 影响：长停滞/重复 RUN 后音频段丢失、位置跳变。
- 建议：Advance 钳制到缓冲量级或返回 ULONGLONG；RUN 重入先 AdvanceAndCopy 再 Start。
- 需裁定：否

### WIN-72 [低] VAIO PnpHandler 对 STOP 也释放 AdapterCommon，重启重复注册子设备（存疑）

**【2026-12-13 复核】仍存疑**：STOP 仍与 REMOVE/SURPRISE 同走 Cleanup+Release（`Driver.cpp:433-444`）。仓内没有禁用/启用真机记录。取证见 `verify-doubtful-25-2026-12-13.md`。

- 位置：windows-drivers/01_vaio_driver/src/Driver.cpp:434-448
- 类别：错误处理
- 证据：REMOVE/SURPRISE/STOP 同处理 Cleanup+Release；STOP 后 START 再次 InstallSubdevice→PcRegisterSubdevice 同名注册，PortCls 无注销 API、子设备通常只在 Remove 回收。WDK 示例只在 Remove 清理。禁用/启用、资源再平衡走 STOP/START 可能注册失败或双份子设备。
- 影响：设备重启后端点消失/启动失败（需真机 disable/enable 验证）。
- 建议：STOP 只保存状态，Cleanup 限 REMOVE/SURPRISE；或真机验证后注释钉死。
- 需裁定：否

### WIN-73 [低] VAIO FreeAudioBuffer 不保存/比对 MDL 身份，析构只 ASSERT 不释放
- 位置：windows-drivers/01_vaio_driver/src/MiniportWaveRTStream.cpp:46,500-545
- 类别：内存安全
- 证据：流不存 pBufferMdl，Free 对传入 MDL 直接 Unmap+FreePages，仅以 m_pDmaBuffer==NULL 防重复；传入异流 MDL 错放。析构注释称防御性处理实际只有 ASSERT，Release 下缓冲泄漏。
- 影响：异常调用序页泄漏/错放（正常序不触发）。
- 建议：保存 MDL 指针比对；析构仍持有走释放路径。
- 需裁定：否

### WIN-74 [低] VAIO Topology 通道配置 SET 不校验掩码、与数据范围脱节、不持久化
- 位置：windows-drivers/01_vaio_driver/src/Topology.cpp:22,249-260
- 类别：契约一致性
- 证据：默认 7.1 掩码，SET 接受任意 ULONG 原样存回 GET；不约束 DataRangeIntersection 声道数，驱动重启回 7.1 靠 Windows 音频引擎重下发，代码无注释交代。
- 影响：端点配置显示与实际协商不一致困惑面。
- 建议：校验掩码为已知布局之一；注释明示持久化责任方。
- 需裁定：否

### WIN-75 [低] VAIO 脚本与工具卫生一批
- 位置：windows-drivers/01_vaio_driver/legacy/build_legacy.ps1:56；tools/build_probe.ps1:18-24；build_drivers.ps1:69-70；install_driver.ps1 Find-Devcon；tools/vaio_probe.cpp:241-242,297-298,312；tools/dlog_perm_test.cpp:109,112
- 类别：死代码与冗余
- 证据：legacy 硬编码 D:\temp_desktop\... 临时 cmd 路径换机不可用；build_probe 失败只 Write-Error 不传播退出码、依赖 CWD；legacy 子脚本 exit 连带退出调用方会话；Find-Devcon 硬编码 E:\ 候选+递归拾取首个 devcon.exe 管理员运行（植入面）；vaio_probe --read/--feed 信任共享头几何，dataSize=0 取模崩溃、24bit 电平恒 0 误导；dlog_perm 负秒转 DWORD 巨额 Sleep。
- 影响：换机/误用假成功或工具崩溃。
- 建议：临时文件走 $env:TEMP、退出码传播、devcon 白名单、探针几何钳制到 MAP 应答真值。
- 需裁定：否

### WIN-76 [低] VAIO IPC 头与 INF 陈旧/死契约
- 位置：windows-drivers/common/AuraVaioIpc.h:40,129；01_vaio_driver/src/AuraVaioDriver.inf:54 及 legacy 同；legacy INF DriverVer；src/AuraVaoTables.h；AuraVaio.h/Topology.h 头注释
- 类别：死代码与冗余
- 证据：DEVINTERFACE_GUID 定义但驱动从不注册设备接口；RequestedSize 注释仍 64KB 实际 1MiB 且驱动忽略 MAP_REQUEST；IOCTL 全 FILE_ANY_ACCESS（只读句柄亦可 MAP，靠 DACL 兜底）；FDO SDDL 给 WD 全权限 KS 针面宽于控制设备；legacy DriverVer=10/16/2026,1.0.0.0 固定不递增（DriverStore 排名/替换面）；AuraVaoTables.h 被 4 TU include 产生 4 份静态表且头不自包含；头注释仍称 render only/无节点与现状不符；GET_VERSION DriverBuildNumber 恒 0。
- 影响：维护者误判接口面。
- 建议：注释与死定义清理；legacy DriverVer 随构建盖戳或递增纪律明示。
- 需裁定：否

### WIN-77 [低] APO worker 每 50ms 全量拷贝 2MB 插件块并逐槽取状态 JSON
- 位置：windows-drivers/03_system_apo/ApoEngineHost.cpp:1299-1306,1318-1450
- 类别：性能
- 证据：ApplyPlugins 每轮 memcpy 全部 4 槽（约 2.1MB）复核 seqlock，无论代次变化；每槽每轮 fnSlotStatus_ 填 8KB JSON 解析。生产构建插件加载已禁用纯属浪费；多端点倍增，发生在 audiodg 内。
- 影响：约 40MB/s/端点内存带宽与周期 CPU 尖峰。
- 建议：先比对头+槽头代次无变化跳过整槽拷贝与状态拉取（状态降频）；生产构建整段短路。
- 需裁定：否

### WIN-78 [低] APO 共享映射预建抢占不校验：命中既有对象时 DACL/大小被忽略
- 位置：windows-drivers/03_system_apo/ApoEngineHost.cpp:81-105,166-183,494-520；AuraApo.cpp:335-345
- 类别：安全
- 证据：CreateSharedMapping 不查 ERROR_ALREADY_EXISTS，既有同名映射 DACL 与大小原样沿用；MapView 失败静默透传。apo_engine_test 以默认 DACL 预建映射正是利用此行为——若在生产机以 Global 名运行会抢占生产通道发布测试参数（与 WIN-79 判定 bug 叠加）。
- 影响：同名抢占降级 DACL 或 APO 恒透传；测试/生产隔离靠环境变量自觉。
- 建议：命中既有校验大小与 DACL 不符拒绝并报 loadStage；测试强制 Local 名。
- 需裁定：否

### WIN-79 [低] APO 测试 HasGlobalPrivilege 缓冲只容 1 个特权，判定恒假，Global 路径从未被测
- 位置：windows-drivers/03_system_apo/apo_engine_test.cpp:71-94；apo_selftest.cpp:45-73
- 类别：测试缺口
- 证据：TokenPrivileges 缓冲仅 1 个 LUID_AND_ATTRIBUTES，真实令牌特权远超 1，GetTokenInformation 恒缓冲区不足失败 found 恒 false。两测试恒走 Local 名，生产 Global 名+DACL 路径无覆盖；一旦修好判定，WIN-78 的 Global 抢占即被激活。
- 影响：测试结论对生产通道命名空间无证明力。
- 建议：先查所需大小再分配；同时按 WIN-78 把测试钉死 Local。
- 需裁定：否

### WIN-80 [低] apo_config 若干契约与健壮性缺口（打包一条）
- 位置：windows-drivers/03_system_apo/apo_config.cpp 多处；apo_install_plan.h:71,200-210
- 类别：正确性
- 证据：①未知 --mode 不报错按 sfx-efx 回退安装；②--timeout 负数/NaN cast 变巨大截止近乎无限挂起；③testenv-on/off 与 install 内 testenv 写不查结果恒报 ok；④RestartAudio 依赖名未剥 \r、起停同序、只以 Audiosrv 定成败；⑤uninstall 目标子串可命中多端点全卸，且不清除 endpoint-props 令牌/COM 注册，台账与现值皆空提前返回不清 testenv；⑥JSON 解析器递归无深度上限、尾随垃圾不校验、\u 代理对与非法 hex 不处理，16MB 嵌套备份可栈溢出提权进程；⑦WriteFileUtf8 不查写满，备份截断仍报成功；⑧SnapshotVersionOf 对 2abc/-5/超大数字判读可绕过过新快照拒绝；⑨DACL 评估不分 ACE 顺序、任一读位判可读，null DACL 判不可读后 Grant 以新 DACL 替换收紧权限；⑩RunCmd 裸名 sc/reg/regsvr32 经 CreateProcess 搜索序执行，提权进程应 System32 绝对路径；⑪--result-file 提权进程内 CREATE_ALWAYS 截断任意指定路径，UAC 界面不展示该参数。
- 影响：单项多为误报/挂起/还原不净，叠加 CLI 裁定可信度下降。
- 建议：参数值域校验、超时钳制、写结果必查、卸载唯一性与残留清理、JSON 深度/尾随校验、绝对路径子进程。
- 需裁定：是（⑤卸载是否连带清 COM 注册与 testenv）

### WIN-81 [低] APO 探针与测试内存/契约小疵（打包一条）
- 位置：windows-drivers/03_system_apo/tone_play.cpp:158-169；apo_inspect.cpp:10-17；apo_selftest.cpp:100-106,216-229；apo_engine_test.cpp:861-888；comact_probe.cpp；set_default_endpoint.cpp:45,62
- 类别：正确性
- 证据：tone_play 假定 mix format float32 按 frames*ch 写 float，PCM 格式越界写 WASAPI 缓冲；freq 无值域校验；多义/失败退出码与头注（2）不符恒 0；JSON 不转义端点名。apo_inspect JsonEscape 不转义控制字符。apo_selftest 先裸名 LoadLibraryW 走搜索序，透传逐位断言引擎真处理时必然失败。apo_engine_test 运行中改名已加载引擎 DLL，进程被杀留缺失 DLL；多处 wcscpy 拼 MAX_PATH 无长度校验。comact_probe 无 CMake 目标 /utf-8 无从保证；ases/auditses/classfact 硬编码 System32 路径；set_default_endpoint role 未校验 cast ERole 入未文档化 vtbl。
- 影响：探针非典型机器崩溃/误报；测试中断污染构建目录。
- 建议：tone_play 先验 float；JSON 转义补全；selftest 只按 exe 目录绝对路径加载；改名测试加崩溃恢复/改副本；comact_probe 补目标或删除。
- 需裁定：否

### WIN-82 [低] APO 文档与注释漂移
- 位置：windows-drivers/03_system_apo/ApoShared.h:52-68；ApoInspector.h:8；AuraApo.h:1,64；apo_install_plan.h:64-70
- 类别：死代码与冗余
- 证据：参数块版本注释停 v7 实际 v8（exciter.even 槽 344）；ApoInspector.h 称自家 APO 尚不存在已过期；AuraApo.h 头注仍称 v1 透传；composite 计划 post 只写 CompMFX（槽 7）而 CompEFX（槽 8）恒入 foreign 清理集，注释与 InferInstallState 口径不一致语义存疑；sfx-only 带 --only pre 仍写全部 ProcModes 位置。
- 影响：维护者按注释误判契约。
- 建议：同步注释；composite EFX 槽语义确认后写明。
- 需裁定：是（composite CompEFX 语义需确认）

### WIN-83 [低] 桥 JSON 转义与路径上报不完整（ASIO detect 同病合并）
- 位置：windows-drivers/bridge/common/JsonEscape.h:18-31；bridge/vaio_bridge/VaioBridge.cpp PathForJson 与 vaio_detect endpoint 拼接；bridge/asio_bridge/AsioBridge.cpp:109-124,466-503
- 类别：正确性
- 证据：JsonEscape cap==0 仍写 out[0]；wchar 直接截 char 非 ASCII 路径乱码；只换反斜杠，路径含引号/控制字符 JSON 损坏。ASIO detect name 已转义但 dll 仅换斜杠、clsid 原样拼入，注册表第三方条目含引号/控制字符即损坏 JSON；PathForJson wchar 截 char 中文用户目录 engine 路径乱码（注释自认）。
- 影响：状态 JSON 解析失败/乱码被上层吞掉误报无驱动。
- 建议：统一走 JsonEscape 处理 cap==0 与控制字符；dll/clsid 同转义；路径 WideCharToMultiByte UTF-8。
- 需裁定：否

### WIN-84 [低] 桥 config_json 最小解析器与注释不一致
- 位置：windows-drivers/bridge/common/aurabridge.h:140-157
- 类别：契约一致性
- 证据：注释称超长写默认值实际静默截断；Find 会匹配字符串值内部的 "key":；只处理 \\、\"、\/ 不处理 \n、\uXXXX。VAIO endpoint 名截断 511 字节后可能匹配错设备。
- 影响：配置误读/错选设备。
- 建议：超长整值拒绝或明示截断；至少跳过字符串内匹配。
- 需裁定：否

### WIN-85 [低] Voicemeeter 检测注册表与默认路径问题
- 位置：windows-drivers/02_voicemeeter_client/VmRemoteLoader.cpp:45-65,155-164,181
- 类别：正确性
- 证据：未校验注册表值类型、未展开环境变量，vlen==sizeof(val) 时字符串可能无 NUL 越界读；Tier1 命中但目录失效仍报 found；32 位构建仍查 VoicemeeterRemote64.dll；Tier2 忽略 login 返回值；环境变量缺失写死 C:\Program Files (x86)。
- 影响：陈旧卸载残留误报已安装；极端越界读。
- 建议：校验类型与 NUL、目录失效降级、login 失败不继续。
- 需裁定：否

### WIN-86 [低] 桥插件镜像回放持 SRW 独占锁调用插件 load；路径静默截断
- 位置：windows-drivers/bridge/common/PluginBridge.h:226-269；bridge/vm_bridge/VmBridge.cpp:624-634,682-698 附近
- 类别：并发与RT
- 证据：Replay 持锁调用 load/setChannels，插件 load 可能耗时/弹 UI/回调宿主，SRW 不可递归。镜像 path/id 固定 1024/256 静默截断，VM 多处回读只给 512/128，长路径截断后加载错文件或身份永不匹配反复补挂。
- 影响：控制面长时间阻塞/死锁；长路径插件补挂失败。
- 建议：锁内快照锁外调用；截断改整条拒绝。
- 需裁定：否

### WIN-87 [低] 桥参数镜像竞态与类型/截断不一致
- 位置：windows-drivers/bridge/vm_bridge/VmBridge.cpp:725-749；bridge/vaio_bridge/VaioBridge.cpp:114-124,149-165
- 类别：并发与RT
- 证据：VM 镜像无锁，Dart 线程 MirrorSet 与 monitor MirrorReplay 可并发；id 超长截断可碰撞；已有条目更新不更新 isFloat，回放按旧类型解释 union。VAIO 镜像临界区初始化普通 bool 竞态；字符串镜像无上限（VM 有 256KB 上限）。参数引擎确认成功前先写镜像，失败值重建仍回放。
- 影响：重建后参数错值/错类型偶发。
- 建议：镜像统一加锁、成功后落镜像、类型随更新。
- 需裁定：否

### WIN-88 [低] 桥/VM/VAIO 其它小项（合并）
- 位置：windows-drivers/common/DllSearch.h:103-120；bridge/common/SilenceGate.h:104-110；bridge/vaio_bridge/VaioBridge.cpp geometry worker；02_voicemeeter_client/VmPumpCore.h maxDiff；fan-in 截止计算
- 类别：契约一致性
- 证据：DllSearch 未校验 fileName 不含分隔符（当前调用方传常量）；SilenceGate 只认 AURADSP_GATE 首字符 0；VAIO geometry worker 1ms 轮询空转、重复 Start 覆盖句柄泄漏；vb_status/vaio_status 读 RT 写的普通 double/bool 遥测撕裂；02 泵 maxDiff 在 dL<0 时忽略 dR 低报；VAIO ab_test_start kind3 强制 ch==2 与 VM 1..8 不一致（契约存疑）；fan-in 截止在预算无效/小于 margin 时可为 0 或负，组反复冻结/解冻。
- 影响：低烈度；fan-in 截止在小缓冲/高采样率下持续误冻。
- 建议：fan-in 截止钳最小正值；其余随手修。
- 需裁定：是（VAIO 测试文件多声道是否属统一桥契约）

### WIN-89 [低] ASIO PullParams 端点序号在 seqlock 外读取
- 位置：windows-drivers/04_asio_driver/AuraAsioDriver.cpp:676-710
- 类别：并发与RT
- 证据：bypass/mute/载荷在 writeSeq 复核内，reserved1[0] 端点序号复核通过后才读，可能采下一轮新序号与本轮快照拼合提前触发汇重开；32 位对齐读不撕裂，后果限一次提前重开。
- 影响：偶发多余 dropout。
- 建议：epSeq 移入复核前同批拷贝。
- 需裁定：否

### WIN-90 [低] ASIO 旁路/静音期间几何不激活，遥测逐声道峰值按旧宽度
- 位置：windows-drivers/04_asio_driver/AuraAsioDriver.cpp:925-935,1086-1102
- 类别：正确性
- 证据：geometryReady 发布与零输入激活都在非旁路非静音分支内；bypass/mute 期间 m_engineCh 停旧值（初值 2），8 宽流逐声道峰值只报前 2 声道；解除旁路首块走一遍静音激活块。
- 影响：旁路时电平格数与协商宽度不符；解除旁路一块静音。
- 建议：旁路/静音仍发布 requested 几何到遥测口径，或泵内照常零输入激活。
- 需裁定：否

### WIN-91 [低] ASIO setSampleRate 同率重建引擎、失败静默直通
- 位置：windows-drivers/04_asio_driver/AuraAsioDriver.cpp:238-254
- 类别：正确性
- 证据：不判同率，宿主 createBuffers 后例行 setSampleRate 即销毁重建引擎，插件槽等引擎内状态丢失靠参数串重放恢复数值参数；CreateEngine 失败仍改 m_sampleRate、发 sampleRateDidChange 返回 ASE_OK，引擎缺席转直通无信号。
- 影响：可闻断续/状态丢失；失败被掩盖。
- 建议：同率且引擎在位跳过重建；重建失败返回错误码或保留旧引擎。
- 需裁定：否

### WIN-92 [低] ASIO stop 超时后 start 假成功；析构强行卸载
- 位置：windows-drivers/04_asio_driver/AuraAsioDriver.cpp:742-746,782-797,51-56
- 类别：契约一致性
- 证据：stop 超时保留 m_started=true 且停事件已置位，此时 start() 直接 ASE_OK，宿主以为已重启泵实际退出中；析构 stop/dispose 失败后仍 Unload 引擎 DLL，活线程可能执行已卸载代码。
- 影响：静默无声或释放时崩溃。
- 建议：stop 超时置毒化标记 start 返回错误直至线程确认退出；析构失败路径泄漏模块句柄保命。
- 需裁定：否

### WIN-93 [低] ASIO 汇 FIFO 无时钟漂移校正、格式边角未设防
**【2026-12-16 复核已完成】** 实现已在 `381e6492` 批次先行落地（`AuraAsioWasapiSink.cpp:193-203` 的 `TrimFifoDrift()`：
`m_fifoCount > kFifoCapacity * 3 / 4` 时丢最旧帧回落到 `kFifoCapacity / 2`——保守伺服；`m_isFloat && m_bitsPerSample != 32`
降整数路径；`m_validBitsPerSample` 按 ValidBits 处理）。**2026-12-16 业主确认：`WIN-21 §6` 遗留的「重采样那件事」即指本项 WIN-93
（APP1-62 / 驱动侧 A4 已做，非第三件事），本项登记闭合。**
- 位置：windows-drivers/04_asio_driver/AuraAsioWasapiSink.cpp:190-368
- 类别：正确性
- 证据：泵按标称率推流、端点真实时钟消费，FIFO（16384 帧≈341ms）只丢新帧不做漂移校正，长运行延迟单调爬升至满后周期丢块；m_isFloat 不验位深，Float64 混音格式按 float32 写半个缓冲余半未初始化；8 位整数落静音兜底。
- 影响：长会话延迟/丢音；异常格式垃圾声或无声。
- 建议：按 padding/FIFO 水位微调重采样或丢/补帧；格式判定加位深校验不支持明确回落。
- 需裁定：是（漂移策略）— **已裁定 2026-12-16：保守伺服方向 OK，以后出问题再改**

### WIN-94 [低] ASIO 客户端 RT 信任面：doubleBufferIndex 未验、sink 热换竞态
- 位置：windows-drivers/04_asio_client/AsioHost.cpp:419-422,630-640,663-672；AsioHost.h:118
- 类别：内存安全
- 证据：回调下标直接索引 outBufs_[ch][idx]，驱动传非 0/1 越界读写；set_process_sink 运行中改写 sink_/sinkCtx_ 非原子对，RT 可能读新函数+旧 ctx（注释称 start 前后都可设）；sampleRateDidChange 读 buffers_ 跨线程裸读。
- 影响：劣质驱动/热换 sink 崩溃或错上下文处理。
- 建议：下标钳制校验；sink 对原子打包或限定 start 前设置并改注释。
- 需裁定：否

### WIN-95 [低] ASIO NegotiateBufSize 边界与 pref 超上限直接失败
- 位置：windows-drivers/04_asio_client/AsioHost.cpp:283-300,446-455
- 类别：正确性
- 证据：驱动回报 mn>mx、mn≤0、gran=-1 且 mx 接近 LONG_MAX 时 p2 左移溢出 UB，gran>0 时 k*gran 可溢出；pref>kMaxNbs(4096) 而 mn 合法时 create_io 直接失败不向下协商。
- 影响：异常驱动回报 UB；大缓冲驱动桥启动失败本可降档。
- 建议：入口钳制 mn/mx/gran 合理域；请求先钳 kMaxNbs 再协商。
- 需裁定：否

### WIN-96 [低] ASIO tone 双声道相位错开、参数未设防、零回调仍报成功
- 位置：windows-drivers/04_asio_client/AsioHost.cpp:675-729；asio_tone.cpp:66-76,141-144；asio_probe.cpp:64
- 类别：正确性
- 证据：process 按声道循环共用 phase_，右声道从左声道结束相位续写，L/R 相位差一个块长非同相正弦；--seconds 负数/NaN/Inf 转换 UB 或长睡，--amp>1 不钳；switches=0 仍 rc=0 冒烟假阳性；probe count 为枚举总数非过滤后数。
- 影响：探针测量结论失真。
- 建议：每块保存起始相位双声道同相写；参数域校验；switches=0 返回非零。
- 需裁定：否

### WIN-97 [低] ASIO 注册面边角：MAX_PATH 截断、失败仍留 HKCU 注册、聚合与 LockServer
- 位置：windows-drivers/04_asio_driver/AuraAsioDriverMain.cpp:82-86,118-130；AuraAsioClassFactory.cpp:38-58
- 类别：契约一致性
- 证据：GetModuleFileNameW 路径≥MAX_PATH 注册截断路径；HKLM 写失败仍写 HKCU 回退键再返回失败，HKCU Classes 影子注册残留反注册不纳入裁定（DllUnregisterServer 只验 HKLM/HKCR）；CreateInstance 对聚合请求返回非委托对象违 COM 聚合契约；LockServer 多解锁计数为负 DllCanUnloadNow 永假。
- 影响：深路径安装注册失效；卸载后仍可 COM 激活；类厂契约边角。
- 建议：路径长度校验；回退注册与返回值口径统一、反注册验 HKCU；聚合 CLASS_E_NOAGGREGATION，LockServer 计数钳 0。
- 需裁定：是（HKCU 回退注册去留）

### WIN-98 [低] ASIO 采样位置/时间戳口径与诊断 future 竞态
- 位置：windows-drivers/04_asio_driver/AuraAsioDriver.cpp:883,1120-1142,529-545
- 类别：正确性
- 证据：bufferSwitchTimeInfo 报告 samplePosition 为块尾非块首、systemTime 为上一轮等待结束时刻，宿主对齐差一块；future 诊断拷贝与泵写 m_proc、dispose 释放 m_proc 无同步，后者可 UAF（靠宿主不并发调用假设）。
- 影响：DAW 位置对齐偏差；诊断面并发调用风险。
- 建议：位置/时间戳回调点现取对齐块首语义；诊断拷贝加代际/引用保护或明示仅停机可用。
- 需裁定：否

### WIN-99 [低] register_driver.ps1 status 失败仍退出 0
- 位置：windows-drivers/04_asio_driver/register_driver.ps1:38-68
- 类别：错误处理
- 证据：DLL 不存在/未注册打印 FAIL 后 exit 0，调用方无法以退出码判读；提权重启后原进程 exit 0 不等结果。
- 影响：自动化体检假阳性。
- 建议：status 按检查结果返回非零；提权路径注明结果另查。
- 需裁定：否

### WIN-100 [低] projectM GLX init 失败路径重复 XFreePixmap
- 位置：visualizer/projectm_bridge/projectm_bridge.cpp:373-380,425-432
- 类别：内存安全
- 证据：glXCreatePixmap 失败分支先 XFreePixmap(x_pixmap) 未清零，再 destroy() 二次释放同一 Pixmap（同分支 vi/fbc 已正确处理）。
- 影响：仅该失败路径 X 协议错误/潜在崩溃，create 本应干净返回 nullptr。
- 建议：释放后 x_pixmap=0。
- 需裁定：否

### WIN-101 [低] projectM create 尺寸/fps 无上界
- 位置：visualizer/projectm_bridge/projectm_bridge.cpp:1004-1006,1028-1031,839-850
- 类别：性能
- 证据：width/height 仅 <=0 给默认，任意大值直达 FBO 纹理与 w*h*4 缓冲；fps 只在 projectm_set_fps 钳 1000，渲染循环周期用未钳 fps，极大 fps period≈0 渲染线程忙转。
- 影响：宿主传错参数 OOM/烧 CPU 无优雅失败。
- 建议：尺寸钳如 8192、fps 钳 [1,240] 后存 ctx。
- 需裁定：否

### WIN-102 [低] projectM 同步 load_preset 状态映射失真
- 位置：visualizer/projectm_bridge/projectm_bridge.cpp:1422-1452
- 类别：契约一致性
- 证据：内部状态 -4（被取代）/-2（不可用）一律映射 -3「加载失败」，与头文件 -3/-4 语义不符；1ms 忙轮询最长 10s。
- 影响：调用方无法区分被取代与真失败。
- 建议：透传 -4/-2 或头文件注明映射。
- 需裁定：否

### WIN-103 [低] projectM 桥 CMake find_library 可回落系统 libprojectM；FBO 函数指针跨 context 共用（存疑）
- 位置：visualizer/projectm_bridge/CMakeLists.txt:27-32；projectm_bridge.cpp:528-575
- 类别：契约一致性
- 证据：find_library 带 HINTS 无 NO_DEFAULT_PATH，ROOT 缺库可能命中系统 projectM（头文件回落 vendor 版本可 skew）；packkit 前置检查使发行路径不触发。FboGl 静态单例，WGL 函数指针理论 context 相关，多实例/不同像素格式共用首个 context 指针。
- 影响：手工构建悄悄链非 vendor 库违三平台同源；后者同驱动通常无碍。
- 建议：ROOT 给定时 NO_DEFAULT_PATH 并校验头/库同根；FBO 指针按 context 缓存或注明假设。
- 需裁定：否

### WIN-104 [低] projectM 桥文档与实现脱节：Linux 已支持仍称不可用
- 位置：visualizer/projectm_bridge/projectm_bridge_api.h:83-85；projectm_bridge.cpp:20-23
- 类别：死代码与冗余
- 证据：GLX 层已实现且 PM-LNX-1 已收口，头注仍写「Windows/Android，其它平台报不可用」；has_current_gl_context 注释漏 GLX。
- 影响：宿主按文档平台门控误关 Linux。
- 建议：更新平台支持表述。
- 需裁定：否

### WIN-105 [低] Windows CMake 若干一致性缺口
- 位置：windows/CMakeLists.txt:10-22,275-286,646-660；windows-drivers/CMakeLists.txt:205-213,437-456
- 类别：契约一致性
- 证据：①legacy_mutex_test/multimodal_eq_concurrency_test/dsp_boundary_test 未设 MSVC_RUNTIME_LIBRARY，Debug 默认 /MDd 与 core /MD 混链；②选项 CACHE FORCE 关停（非 WIN32/插件 OFF），改回 ON 时 REMOTE 仍钉 OFF；③probe_stall/test_latency 非 EXCLUDE_FROM_ALL 产物落 out/<Config> 与引擎同目录靠打包清单排除（存疑未见 staging 扫 .clap 证据）；④apo_engine_test add_dependencies 不含生产 AuraApo，单独构建该目标时 AuraApo.dll 可缺失/陈旧；⑤auraasio_driver（COM in-proc 驱动 DLL）/MD 且无 /guard:cf，与 APO 纪律不同口径（DAW 宿主 CFG 存疑）；⑥NDEBUG 无条件定义，Debug 亦关 assert。
- 影响：边缘配置/流程风险，默认 Release 全量构建不受影响。
- 建议：逐项补齐或注释钉明口径。
- 需裁定：是（⑤⑥需裁定，其余否）

### WIN-106 [低] build_engine.sh 两处陈旧/脆弱
- 位置：windows/build_engine.sh:21,36-40；linux/build_engine.sh:11-14
- 类别：死代码与冗余
- 证据：Windows 头注「47 symbols」过时（现 57）；以 grep CMakeCache 的 AURADSP_PLUGIN_HOST_REMOTE:BOOL=OFF 决定 target 集，缓存类型非 BOOL 时误加不存在 target。Linux 版不校验产物存在即 echo 路径，preset 全量含全部测试与 x86 宿主（与 WIN-61 叠加）。
- 影响：误导判读/干净机失败面扩大。
- 建议：更新注释；target 集正规读取 cache；Linux 版加产物存在断言。
- 需裁定：否

### WIN-107 [低] ci_check 未注册 CTest、ring_cursor_test 覆盖单薄
- 位置：windows-drivers/ci_check/CMakeLists.txt:29-32；ring_cursor_test.cpp:4-30
- 类别：测试缺口
- 证据：无 enable_testing/add_test，两测试靠 CI 脚本手工跑（存疑未核 CI 调用方）；ring 测试仅一例正常锚定，无回绕/WriteIndex<ReadOffset/计数倒挂用例。ci_check 目标未设 MSVC_RUNTIME_LIBRARY（默认 /MD，Release 无碍）。
- 影响：本地 ctest 零发现；锚定逻辑边界回归无门禁。
- 建议：add_test 注册+补边界用例。
- 需裁定：否

### WIN-108 [低] windows-drivers/tools 其余小项（打包一条）
- 位置：windows-drivers/tools/vaio_fmt_probe.cpp:67-70；vaio_set_format.cpp:93,153-172；vaio_dlog_dump.cpp:28-37；vaio_multichannel_probe.cpp:245,336-339；vaio_bridge_loopback_analyze.py:458-462
- 类别：正确性
- 证据：fmt_probe Enum 失败后 col 空解引用、端点子串 ASCII 窄转宽非 ASCII 名匹配不了；set_format 非 "set" 一律当 show、参数 _wtoi 无校验（声道/位深垃圾值直达 SetDeviceFormat、类型非 float 即 pcm）；dlog_dump 信任驱动 Count（>32 重复回放、ret 字节未核）；multichannel_probe 未查 vt==VT_LPWSTR 即 wcsstr pwszVal、InBufSize 误印 FormatSize 两次；analyze.py raw 长度非 4 倍数 struct.error 崩、--ch 0 除零。
- 影响：开发工具异常输入崩溃或误报，不进发行包。
- 建议：顺手修判空/校验；set_format 加参数域校验防误改端点格式。
- 需裁定：否

## 覆盖清单

- 通读手写源 **117 文件、约 34,316 行**（五子分区合计；含 .cpp/.h/.hpp/.c/.inf/.ps1/.def/.py 工具与 CMakeLists/build 脚本）：
  - 01_vaio_driver + common/AuraVaioIpc.h：31 文件 7,532 行
  - 03_system_apo：28 文件 10,346 行（其中生成文件 ApoParamIndex.h 401 行以脚本全量解析核对 id/类型/序号/哈希，未逐行目读）
  - 04_asio_driver + 04_asio_client + bridge/asio_bridge：20 文件 5,221 行
  - 02_voicemeeter_client + bridge/common+vaio_bridge+vm_bridge + common 三头：31 文件 11,768 行
  - visualizer + linux/windows 构建面 + windows-drivers/CMakeLists + ci_check + windows-drivers/tools：17 文件 4,899 行（与上行合计因分区口径重叠 CMakeLists 一处，总数以子分区清单为准）
- 跳过：`linux/out/Release/` 3 个二进制（未被 git 跟踪）；`01_vaio_driver/modern|legacy/*.vcxproj`、`AuraDSP_TestSign.cer`（276 行；驱动编译选项若只在 vcxproj 内未覆盖）；Steinberg ASIO SDK 外部源码；README.md 三份未逐行审（文档面）。
- 对照读（不计覆盖）：engine/chain/channel_map.h、engine/engine_param_table.h 哈希、packkit projectM 编排、CMakePresets、Dart feed_pcm/断路器侧（断路器不在本分区）。
- 测试覆盖缺口汇总：vm_parallel_test 未覆盖 shutdown 超时遗弃 worker、nbi/nbo<8、slot 越界、buffer 复用 straggler；apo 两测试恒走 Local 名（WIN-79）；ring_cursor 边界单薄（WIN-107）；vaio_bridge_test 假阳性（WIN-66）。
- 未修改仓库任何文件；未构建、未运行（VM 为 Linux，Windows 真机验证项已逐条标注存疑）。
