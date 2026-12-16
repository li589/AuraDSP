# WIN 分区逐项复查（2026-12-12，阶段二）

基线 f40a7451（当前 HEAD 仅多登记提交，代码无差）；对抗式复查：先假设误报找反证，跨分区查 engine SEH 托管、Dart 调用串行性、packkit 清单。

## 汇总

- 结论：确认 97 / 误报 2（WIN-37、WIN-38） / 存疑 9（WIN-05、WIN-22、WIN-25、WIN-26、WIN-31、WIN-39、WIN-64、WIN-70、WIN-72，均缺真机/外部契约证据，理由栏已写明）。
- 新定级（全 108）：高 9 / 中 48 / 低 51；其中确认项高 8 / 中 43 / 低 46。原登记高15/中51/低42 → 复查后高9/中48/低51（WIN-05 为存疑高）。
- 需裁定：是 24 / 否 84；工作量 S 79 / M 29 / L 0；测试接缝 现有可钉 52 / 需新建 36 / 无 20。

## 确认 + 无需裁定 + 高（6 条）

- WIN-01 ASIO 4 声道流直通宽端点时 BL/BR 落到 C/LFE 位
- WIN-02 ASIO 驱动生命周期守卫缺失：init 重入 / createBuffers 忽略 dispose 失败可致堆溢出
- WIN-08 APO 的 SEH 只覆盖 RT 处理，worker/控制面引擎调用无守卫且故障后继续调用
- WIN-09 VmParallelShutdown 超时后仍释放 worker 在用的 scratch 并复活 workerStop
- WIN-10 VM 桥 DestroyEngines 忽略 RT 排空失败且不等待 straggler
- WIN-13 VaioSampleConvert 合法声明组合下仍有 UB 与满幅翻转

## 确认 + 无需裁定 + 中（27 条）

- WIN-06 test_drv04_exclusive.py 的 MapResponse 结构已过期，MAP 必然 BUFFER_TOO_SMALL
- WIN-11 VAIO 环/WASAPI 声道数无上界校验，scratch 按 8 声道固定分配
- WIN-12 VM 插件槽号入口未校验即移位/索引全局数组
- WIN-14 桥生命周期并发无统一串行化（VM start 无占位、stop 超时继续拆、vaio_detect 启动窗口开设备）
- WIN-16 VAIO UNMAP_SHARED_RING 不清 CaptureMuted/CaptureSource
- WIN-17 VAIO 新鲜 MAP_SHARED_RING 不重锚/不重盖共享头，前任映射者可毒化下一会话
- WIN-24 install_driver.ps1 只签 .cat 不验签名者，清理未达标仍继续安装
- WIN-28 APO telemetry 首建初始化与身份盖章无并发保护，输家也可盖章
- WIN-32 APO doctor 把普通版引擎 DLL 判为合格，与 A2 铁律矛盾
- WIN-34 APO 快照保真缺口：JSON 丢 raw/expand 类型，hadKey=0 删整键，部分快照当首份保留
- WIN-35 APO endpoint-props 校验缺失：非法 mode/fill 可冻结几何，clear 假报成功
- WIN-36 APO 注册表字符串未保证 NUL 结尾即按 C 串读，MULTI_SZ 可越界读
- WIN-42 VAIO 桥 COM 初始化/反初始化不配平
- WIN-44 VM start 失败泄漏并行池，monitor 创建失败未检
- WIN-45 VM 门控 Configure 与 RT Tick 并发写同一 SilenceGate
- WIN-46 VM StopBgThread 无限 join，插件 load 挂死则 stop/重建永久卡住
- WIN-49 ASIO 驱动 loader 无 ABI 校验且 setParam 缺失不否决装载
- WIN-50 ASIO 几何请求失败无重试：驱动侧永久静音
- WIN-53 ASIO 桥读遥测不设防：端点串未终止读越界、NaN 进 JSON
- WIN-55 ASIO WASAPI 汇指定端点激活失败不回落默认端点
- WIN-57 ASIO 客户端 WriteSample 不钳制：超幅/NaN 转换 UB
- WIN-60 vaio_multichannel_probe 按 root#media 认设备并改写声道配置、恢复写死 7.1
- WIN-86 桥插件镜像回放持 SRW 独占锁调用插件 load；路径静默截断
- WIN-87 桥参数镜像竞态与类型/截断不一致
- WIN-92 ASIO stop 超时后 start 假成功；析构强行卸载
- WIN-93 ASIO 汇 FIFO 无时钟漂移校正、格式边角未设防
- WIN-100 projectM GLX init 失败路径重复 XFreePixmap

## 逐条表

| ID | 结论 | 新定级 | 需裁定 | 工作量 | 测试接缝 | 一句理由 |
|---|---|---|---|---|---|---|
| WIN-01 | 确认 | 高 | 否 | S | 现有可钉（smoke_asio_driver_channel_map） | AuraAsioDriver.cpp:1033-1035 对 ch<=sinkCh 前缀直推，4 宽 Quad 的 BL/BR 落 6/8 宽下标 2/3（C/LFE），channel_map.h:11 固定序与遥测 chmap_stream_pos 修法未覆盖汇路径。 |
| WIN-02 | 确认 | 高 | 否 | S | 现有可钉（smoke_asio_driver） | init:89-98 无条件改 m_channels 且 m_active 只写不读，createBuffers:315 丢弃 disposeBuffers 失败返回值（其 stop 超时失败关闭见 :400-404）仍覆写缓冲尺寸/指针重分配，重复 channelNum 亦覆盖泄漏。 |
| WIN-03 | 确认 | 高 | 是 | M | 现有可钉（smoke_asio_stop_contract、smoke_d2_rt_drain） | FreeTestFile:436-440 排空超时仅保留 testFile，asio_stop:722-728 随即 host.close() 释放 scratch 并 DestroyEngine/FreeLibrary，RT 返回后可踩已释放内存与已卸载代码；quarantine 后会话可否再 start 属行为裁定。 |
| WIN-04 | 确认 | 中 | 是 | M | 需新建 | 插件 AV 部分被反证：engine/plugins/driver/plugin_host_manager.cpp:148-151、176-179 逐槽 SEH 闩锁旁路已在引擎内；仅剩原生 DSP/EEL 故障在 ASIO 泵/桥 sink 无 SEH 闩锁，属纵深加固而非插件托管缺失。 |
| WIN-05 | 存疑 | 高 | 否 | S | 需新建（真机 ReadFile/WriteFile 验证） | Driver.cpp:143-147 只覆写五类 MajorFunction、ControlDevice.cpp:118-127 控制设备扩展 0 且 IU 可打开属实，但 PortCls 对外来 DEVICE_OBJECT 是否验身份/蓝屏缺真机证据。 |
| WIN-06 | 确认 | 中 | 否 | S | 现有可钉（test_drv04_exclusive.py 自身加 sizeof 自检） | 脚本 MapResponse:79-87 为 40B，AuraVaioIpc.h:133-146 现行结构尾加 FormatKind/ValidBitsPerSample 共 48B，ControlDevice.cpp:561 查 outBufLen<sizeof 即拒；纯测试脚本失效故不高于中。 |
| WIN-07 | 确认 | 高 | 是 | M | 现有可钉（apo_engine_test、smoke_apo_engine） | ApoShared.h:33 参数/telemetry/心跳 SDDL 对 IU 与 S-1-15-2-1/2 全 GA，字符串槽含 liveprog.code/graph.order（ApoParamIndex.h:374-377）且 worker 无条件 fnSetParam_ 下发（ApoEngineHost.cpp:1043），沙箱应用可注入 EEL 进 audiodg；LPAC 最小授权形态需实测裁定。 |
| WIN-08 | 确认 | 高 | 否 | M | 现有可钉（apo_engine_test） | 全 APO 分区仅 ProcessGuarded:690-696 一处 SEH，WorkerLoop:849-920 的 ApplySnapshot/ApplyPlugins/fnVizRead_ 及 TryStart/destroy 引擎调用无守卫，fault_ 只门控 Process:682，RT 崩后 worker 仍持续调用故障引擎可带崩 audiodg。 |
| WIN-09 | 确认 | 高 | 否 | S | 现有可钉（smoke_vm_parallel） | VmPumpCore.h:1413 WaitForMultipleObjects 3s 返回值未检，超时仍关线程/wake 句柄、清 workStuck、复位 workerStop 并 free scratchInG/OutG（:1414-1435），被遗弃 worker 恢复即 UAF。 |
| WIN-10 | 确认 | 高 | 否 | S | 现有可钉（smoke_vm_parallel、smoke_vm_bridge） | VmBridge.cpp:1014-1026 DestroyEngines 丢弃 WaitRtDrained 返回值且不等 workStuck 即销毁全部句柄，单组路径 :1215-1229 有 500ms 等待+超时泄漏的正确对照，全量路径未复用。 |
| WIN-11 | 确认 | 中 | 否 | S | 现有可钉（smoke_round7_vaio_fmt、smoke_vaio_bridge） | 共享头 snapCh>0 即采纳（VaioBridge.cpp:1102-1107）、wasapiChannels 只判 >0（:2240）属实，但登记算术过宽：主泵帧上限 512（:1151/:1190）而非 4096，9 声道不溢出 4096×8 scratch，溢出需 >64 声道或处理后环 dstFrames 顶格 4096（:884-898）叠加宽环。 |
| WIN-12 | 确认 | 中 | 否 | S | 现有可钉（smoke_vm_bridge、smoke_plugin_channels） | vb_plugin_slot_* 多入口未校验 slot 即 1u<<slot 并写 g_pendHasPreset[g][slot]（VmBridge.cpp:2355、2367-2369、2424），Mirror/引擎层有校验但桥自身移位与索引无守卫；Dart 正常传 0..3 故降中。 |
| WIN-13 | 确认 | 高 | 否 | S | 现有可钉（smoke_vaio_formats） | VaioSampleConvert.h:35 对 32 位容器放行任意 validBits 1..32，:84-90 validBits=32 时 1.0f 经 (long) 溢出翻满幅负、clampUnit 对 NaN 不钳、validBits=1 负数左移 UB，且驱动接受客户端 wValidBitsPerSample 原值（MiniportWaveRT.cpp:217-218）故合法协商可达。 |
| WIN-14 | 确认 | 中 | 否 | M | 现有可钉（smoke_vm_bridge） | 并发 start/detect 部分被 Dart 单 isolate 调用中和（audio_vbridge.dart:5「所有调用均在 isolate 线程」、detect 与 start 同在 audio_isolate），但 vb_stop:1792-1796 等 monitor 3s 未检返回值即拆解/FreeLibrary，monitor CHANGE 重建（插件加载可超 3s）交叠仍可 UAF。 |
| WIN-15 | 确认 | 中 | 是 | M | 现有可钉（smoke_dll_search_order、smoke_dll_dirs） | DllSearch.h:92-99 以 %ProgramFiles% 环境变量推导系统目录排第一、全分区 LoadLibraryW 无 LOAD_LIBRARY_SEARCH_*、hint 优先于裁定序、VB 远程 DLL 有写死 C:\Program Files 兜底（VmBridge.cpp:1622-1627）均属实，但环境/hint 均为 2026-12-02 裁定设计且利用需控制启动环境，故降中并需威胁模型裁定。 |
| WIN-16 | 确认 | 中 | 否 | S | 现有可钉（smoke_round6_vaio_unmap、smoke_vaio_capture_mute_contract） | UNMAP_SHARED_RING:642-693 成功不清 CaptureMuted/CaptureSource，与 UNMAP_PROCESSED:846-849 同锁清源口径不一致，清零仅靠桥自觉（VaioBridge.cpp:482-483）与 Cleanup 兜底。 |
| WIN-17 | 确认 | 中 | 否 | S | 现有可钉（smoke_round6_vaio_unmap） | MAP_SHARED_RING 新鲜映射（ControlDevice.cpp:595-640）不锚定读游标/不重盖头几何/不清 Muted/Source，处理后环 :760-772 已做 AuraRingAnchorReadCursor；前任 IU 映射者毒化的 TotalBytesRead/CaptureSource/头几何可跨会话残留（桥 start 覆写 Muted/Source 只部分中和）。 |
| WIN-18 | 确认 | 低 | 否 | S | 需新建 | OnStreamStateChange:927-951 不分方向共写单字段 StreamState 属实，但全仓无消费方读该字段（桥状态走 GET_STATUS 的 ActiveRenderStreams，VaioBridge.cpp:1841），当前无用户影响。 |
| WIN-19 | 确认 | 低 | 否 | S | 需新建 | OnStreamRunEdge:958-975 Interlocked 增减后普通读/写钳零属实，但吞计数需先出现负计数（边沿不平衡）再于窄窗内两次进入，GET_STATUS 读侧持 RingLock 而写侧不持仅为形式竞态。 |
| WIN-20 | 确认 | 中 | 是 | S | 需新建 | MiniportWaveRT.cpp:327-340 非零 dwChannelMask 不校验即回写 resultant，异序掩码（如 5.1 后置 BL/BR）协商成功后桥按 channel_map 固定序（SL/SR）解释致环绕错位；拒绝异序还是重映射属产品口径。 |
| WIN-21 | 确认 | 中 | 是 | M | 需新建 | 捕获/渲染针共用数据范围独立协商、OnFormatChange 对 Capture 直接返回（ControlDevice.cpp:992），ReadCaptureSamples/ReadProcessedCaptureSamples 字节直拷无格式相等约束，两端点格式不一致时回环变调/噪声。 |
| WIN-22 | 存疑 | 中 | 否 | S | 需新建（真机/PortCls 串行化证据） | SetFormat:211-227、SetState、FreeAudioBuffer:511-540 在 PositionLock 外改 BlockAlign/BytesPerSecond/m_KsState/m_pDmaBuffer，而 GetPosition:388-406 在锁内读用属实，但 PortCls 是否串行化 SetFormat/Free 与 GetPosition 缺外部契约证据。 |
| WIN-23 | 确认 | 低 | 否 | S | 现有可钉（smoke_ins4_package_signature_gate） | sign_drivers.ps1:38-41 目标缺失静默跳过、证书不符仅警告属实，但发行侧 packkit/windows/signing.py:82 起 check_driver_payload_signed 硬验 .cat 签名者已中和假绿，证书警告亦为双证书同受信任的明示设计。 |
| WIN-24 | 确认 | 中 | 否 | S | 需新建 | install_driver.ps1 的 Show-Status 只报 .cat 存在/大小、Invoke-Install 清理未达标（Invoke-Cleanup 仅黄字警告）仍继续 pnputil /add-driver，同版本先未签名后补签被 DriverStore 判已存在的已知陷阱在此路径无拦截。 |
| WIN-25 | 存疑 | 中 | 否 | S | 需新建（真机强制卸载验证） | AuraControlDevice_Destroy:275-345 在 DriverUnload 上下文直接 MmUnmapLockedPages 并释放环/MDL 属实，但映射存活意味着句柄未关、驱动通常不可卸载，触发面是否可达缺真机证据。 |
| WIN-26 | 存疑 | 低 | 是 | S | 需新建（Win7 真机验映射页保护） | legacy 轨 NonPagedPool（NewDelete.h:47-53）+ MdlMappingNoExecute（ControlDevice.cpp:601、742）在 Win7 语义未交代属实，但 legacy 驱动不进发行包（installer/packkit/windows/driver.py:39），且是否仍在支持矩阵需裁定。 |
| WIN-27 | 确认 | 低 | 否 | S | 现有可钉（apo_engine_test） | ReleaseResources:650-662 无条件清 convReady/ddcReady/enginePathHash/stopStatus 不判 seatOwner_（ReleaseSeat:238-243 判了），非座位实例 Unlock/析构清胜者字段；但 conv/ddc 由胜者 worker 每轮 ReadbackEffective 重发（:1199-1206），仅 enginePathHash 丢失至重启。 |
| WIN-28 | 确认 | 中 | 否 | M | 现有可钉 | ApoEngineHost.cpp:185-213 首建 memset/盖章在 ClaimSeat CAS(:219) 前且无锁，后到者可在胜者 CAS 后 memset 清 seatState，endpointId[80] 截断与全串 wcscmp 碰撞误判亦在；apo_engine_test 可加并发首开用例。 |
| WIN-29 | 确认 | 中 | 是 | M | 现有可钉 | ApoEngineHost.cpp:754-780,793/800/815 过渡恒静音、process/GetActive 返回值丢弃且无超时/fault 闩锁，引擎正常协议一两块激活（engine/auradsp_engine.cpp process_impl pending 激活）故非必现，但代际被顶替时可永久静音；apo_engine_test 可钉。 |
| WIN-30 | 确认 | 低 | 否 | S | 现有可钉 | AuraApo.cpp:179-208,231-251 IsFloat32Type 不查 bits、CheckFormat 可回非 float 对侧、Lock 不验 float/in-out 一致，正常 Windows 协商恒 float32 故仅纵深缺失；apo_engine_test 可加。 |
| WIN-31 | 存疑 | 中 | 是 | M | 现有可钉 | ApoEngineHost.cpp:51-79 围栏确为词法 GetFullPathNameW 不解析 reparse，App 侧 apo_transit.dart/windows_system_tools.dart:282 只给 LocalService 读、未见普通用户写授权，缺真机中转根继承 ACL 与 junction 可建性证据；smoke_apo_transit_contract.py 可扩。 |
| WIN-32 | 确认 | 中 | 否 | S | 现有可钉 | apo_config.cpp:2448-2465 纪律版缺失时普通版存在即 ok=true 且查 ModuleDir() 非 FindDll() 目录，与 A2 只认 auradsp_engine_apo.dll 矛盾成 doctor 假绿；smoke_apo_doctor.py 可钉。 |
| WIN-33 | 确认 | 中 | 是 | M | 现有可钉 | apo_config.cpp:2786 Association 写空 GUID、2872-2905 ProcessingModes 缺默认模式整表替换、2845-2871 composite REG_SZ 现值丢弃且判重大小写敏感，厂商模式/复合共存被破坏；apo_plan_test/smoke_apo_plan.py 可钉。 |
| WIN-34 | 确认 | 中 | 否 | M | 现有可钉 | apo_config.cpp:595-631 ToJson 丢 raw/REG_EXPAND_SZ 类型、1405-1424 快照键存在即保留首份（半写残缺不补）、1629-1630 hadKey=0 整键 RegDeleteKeyW，注册表快照虽保真但 JSON/残缺/整删三路仍丢厂商值；smoke_apo_config_acl_props.py 可扩。 |
| WIN-35 | 确认 | 中 | 否 | S | 现有可钉 | apo_config.cpp:1828-1874 mode/fill _wtoi 不验值域、clearAll 忽略删除结果恒 0，AuraApo.cpp:141-175 原样读入，非法 mode 经 ApoEngineHost ApplyEngChResolution 请求恒失败连带 channels.count 冻结；smoke_apo_config_acl_props.py 可钉。 |
| WIN-36 | 确认 | 中 | 否 | S | 现有可钉 | ApoInspector.cpp:24-35,143-159 忽略返回 len 按 C 串读且友好名不查 type/vt，apo_config.cpp:663-672,779-786 MULTI_SZ std::wstring(cur) 无剩余长度界，填满无 NUL 即越界读；smoke_apo_inspect.py 可钉。 |
| WIN-37 | 误报 | 低 | 否 | S | 现有可钉 | 反证：packkit installer/packkit/windows/driver_payload.py:181-190 与 toolchain.py:99-105 按显式清单逐件拷贝 find_built("AuraApo.dll") 精确名，无 out/ 目录 glob 收集，AuraApoTrustedTest.dll 无出货路径；installer/windows/tests/test_pack_fixture.py 可加排除断言防回归。 |
| WIN-38 | 误报 | 低 | 否 | S | 现有可钉 | 反证：引擎内已有逐槽 SEH——engine/plugins/driver/plugin_host_manager.cpp:144-215 processSlotGuarded/processInterleavedGuarded/loadActivateGuarded __try 包裹插件 process/load 并故障旁路，桥层无 SEH 不等于无隔离；apo_engine_test crash fixture 可钉。 |
| WIN-39 | 存疑 | 中 | 否 | S | 现有可钉 | VmPumpCore.h:1021,1030-1031 nbo>=2 即入、ng 强制 1 后访问组内 8 槽（725-728,756-758 空守卫），槽在 r[128]/w[128] 内不越界，风险取决于 VB 契约是否保证 nbi/nbo 为 8 倍数且未用槽清零，源码无此契约证据需 VB 文档/真机；vm_parallel_test 可加 nbo<8 用例。 |
| WIN-40 | 确认 | 中 | 是 | M | 现有可钉 | VmPumpCore.h:1054-1059,1221-1226 fan-in 超时回调返回后 straggler 仍读写旧 ab->r/w，VB 复用 buffer 时旧音频写回新块，冻结组只防引擎重入；vm_parallel_test straggler Rig 可扩 buffer 复用场景。 |
| WIN-41 | 确认 | 中 | 是 | S | 现有可钉 | VaioBridge.cpp:2122,2154-2201 指定端点无匹配静默回落默认/首个非 AuraVAIO，status 虽回 outputEndpoint 实名(:2565)但无回落标记，音频可送未选设备；smoke_vaio_bridge.py 可钉。 |
| WIN-42 | 确认 | 中 | 否 | S | 现有可钉 | VaioBridge.cpp:1674,1721 vaio_detect 忽略 CoInitializeEx 结果无条件 CoUninitialize、:474 DestroyWasapi 无条件 CoUninitialize，对照 :1810 正确 SUCCEEDED 配平，STA 线程/跨线程 stop 可打乱宿主 COM 计数；smoke_vaio_bridge.py 可钉。 |
| WIN-43 | 确认 | 低 | 否 | S | 现有可钉 | VaioBridge.cpp:1045,1169 泵自判死清 running 后 vaio_start(:1879) 不查残留直接复位覆盖未拆资源，但 Dart audio_isolate.dart:1114-1126 start 前已 status 判死并 stopVaioBridge 回收，实际路径被中和仅 ABI 面残留；smoke_vaio_bridge.py 可钉。 |
| WIN-44 | 确认 | 中 | 否 | S | 现有可钉 | VmBridge.cpp:1767 VmParallelInit 后 start 失败只 DestroyEngines+LeaveCtl 未 VmParallelShutdown，下次 memset ctx 丢句柄而旧 worker 仍持 &g_b.ctx；:1777-1778 monitor CreateThread 失败未检仍置 running；smoke_vm_bridge.py 可钉。 |
| WIN-45 | 确认 | 中 | 否 | M | 现有可钉 | VmBridge.cpp:1038-1048,1446 monitor 采样率变化直接 ConfigureGates 写各组 SilenceGate（bridge/common/SilenceGate.h:78-112 普通 struct 无原子/锁），与 RT Tick/NoteOutput 并发数据竞争；silence_gate_test 可扩。 |
| WIN-46 | 确认 | 中 | 否 | M | 现有可钉 | VmBridge.cpp:596-607 StopBgThread g_bgThread.join() 无超时，插件 load 本身无上界时 stop/CHANGE 重建永久卡住，注释自认上界约一个实例加载时长；smoke_vm_bridge.py 可钉。 |
| WIN-47 | 确认 | 低 | 否 | M | 现有可钉 | VmBridge.cpp:1365、AsioBridge.cpp:359-405 char buf[4096] strncpy 静默截断且 atoi 空值/超长 UB 面在，但 Dart 两桥 start 均传空参后逐条 set_param 回放（audio_isolate.dart:803,1003-1015）实际不可达、VM 镜像亦由 vb_set_param 写入；smoke_vm_bridge.py/smoke_asio_bridge.py 可加源码契约。 |
| WIN-48 | 确认 | 中 | 是 | S | 现有可钉 | VmPumpCore.h:920-933 outSilent 只看 FL/FR（gate 已全声道 outPeak），环绕混响尾音可被 idle 直通截断；:843-850 bypass 写回 inL/inR 而非测试信号与注释「测试信号同样直通」不符；vm_pump_test/vm_parallel_test 可钉。 |
| WIN-49 | 确认 | 中 | 否 | S | 现有可钉 | AuraAsioEngineLoader.h:61-92 不校验 auradsp_abi 且 fnSetParam 缺失不否决装载（对照 AsioBridge.cpp:561-575 桥侧强校验 ABI），系统安装旧引擎优先命中时参数永不下发无信号；smoke_asio_driver.py 可钉。 |
| WIN-50 | 确认 | 中 | 否 | S | 现有可钉 | AuraAsioDriver.cpp:653-672 PullParamsFromBlock seq 未变即返回、:713 几何请求失败不重试，RequestEngineGeometry(:214) 失败后泵 geometryReady 恒假逐块静音直至 App 改参；smoke_asio_driver_params.py 可钉。 |
| WIN-51 | 确认 | 低 | 否 | M | 现有可钉 | AsioBridge.cpp:509-545 start 前半程在调用线程无占位/互斥、enumerate 在 AsioHost.cpp:73-79 跑 SDK COM，但 Dart 单音频 isolate 同步串行调用（audio_isolate.dart startAsioBridge）实际不并发，仅 ABI/多 isolate 面残留；smoke_asio_bridge.py 可钉。 |
| WIN-52 | 确认 | 中 | 是 | M | 现有可钉 | AuraAsioDriver.cpp:559-598 遥测块 SDDL IU GA、Dart audio_isolate_asio.dart:43 参数块同为 IU+OW，接管只验 magic/version(:625-632)，同会话任意进程可注入参数串/预创建伪造遥测；smoke_asio_driver_params.py 可钉。 |
| WIN-53 | 确认 | 中 | 否 | S | 现有可钉 | AsioBridge.cpp:784-820 WideCharToMultiByte(...,sinkEndpointId,-1,...) 假设 96 wchar 内有 NUL、peak/sr 未验有限性，抢占/陈旧块可读穿视图或 NaN 经 %.6f 使 status JSON 非法，静态 view/hMap 无锁；smoke_asio_bridge.py 可钉。 |
| WIN-54 | 确认 | 中 | 是 | M | 无 | AuraAsioDriver.cpp:875-882 汇重开在 MMCSS 泵线程做 COM/Initialize（注释自认数十 ms dropout）、:1041-1061 每块 WASAPI 排水、:1159-1163 自旋逐次 WaitForSingleObject(0) syscall，RT 阻塞属实且为已记录取舍；时序验证需真机无现成接缝。 |
| WIN-55 | 确认 | 中 | 否 | S | 需新建 | AuraAsioWasapiSink.cpp:36-115 仅 GetDevice 失败回落默认，Activate/GetMixFormat/Initialize/GetService 失败均 Close 返回，无重试默认路径。 |
| WIN-56 | 确认 | 中 | 是 | M | 需新建 | Sink Open 只读 nChannels 不读 dwChannelMask（AuraAsioWasapiSink.cpp:88-98），5.1 后置掩码按侧置下标直推；奇宽 chmap_fold_frame 无表组合顺序截断（engine/chain/channel_map.h）。 |
| WIN-57 | 确认 | 中 | 否 | S | 需新建 | AsioHost.cpp:398-412 WriteSample 整数型直接 lrintf(v*满幅) 无钳制/NaN 处理，tone 写出同病（:687-721），超幅/NaN 转换 UB。 |
| WIN-58 | 确认 | 低 | 否 | S | 需新建 | asio_probe/asio_tone 用 char* argv 与 UTF-8 nameUtf8 匹配（中文 GBK 字节永不命中），caps.driverName 原始 ANSI 直进 JSON，info.name/errorMessage 未强制终止即按 C 串读（AsioHost.cpp:175,183）；纯探针工具降为低。 |
| WIN-59 | 确认 | 中 | 是 | M | 需新建 | AsioBridge.cpp:56-103 asioctl::Run INFINITE 等待、无同线程重入直执行、job 异常穿透 ThreadMain，第三方驱动挂死即拖死 App 调用线程。 |
| WIN-60 | 确认 | 中 | 否 | S | 无 | vaio_multichannel_probe.cpp:43 仅凭 root#media 认设备即 SET Quad、恢复无条件写 7.1 不回读原值，可改错设备或覆盖用户配置。 |
| WIN-61 | 确认 | 中 | 是 | S | 无 | linux/CMakeLists.txt:465-470 注释称默认 OFF 而 option 为 ON，packkit/CI 均显式 -D=ON（installer/packkit/linux/build.py:127），无 multilib 干净机默认构建链接失败。 |
| WIN-62 | 确认 | 低 | 否 | S | 无 | windows/CMakeLists.txt 两 wincompat 目标无 /utf-8 且无全局 add_compile_options 兜底，win_compat.cpp 无 BOM 含 171 非 ASCII 字节，GBK 代码页误读风险属实但当前字节未触发。 |
| WIN-63 | 确认 | 中 | 是 | M | 需新建 | projectm_bridge render_pixels 无容量参数、need 按当前 width/height 算（projectm_bridge.cpp:1463-1475），resize 写宽高在 frames 锁外；Dart 现行单 isolate 串行未触发，但 ABI 并发宿主可堆溢出。 |
| WIN-64 | 存疑 | 中 | 否 | S | 需新建 | EglContext 每实例 eglInitialize/eglTerminate 同一 EGL_DEFAULT_DISPLAY 无引用计数（projectm_bridge.cpp:200-285）属实；缺证据：现 App 是否多实例并存、eglTerminate 后既有 context 在目标 Android 驱动上的实际失效程度，需真机双实例验证。 |
| WIN-65 | 确认 | 低 | 否 | S | 无 | vaio_bridge_loopback_check.cpp useCapture=(mode!="playonly") 使 chopplay 走 6s 录制分支与头注 120s 不符，未知 mode 不报错，fopen/GetMixFormat/Activate 等多处未判空，aged 先 Start 空转 90s 不排空；纯取证工具降为低。 |
| WIN-66 | 确认 | 低 | 否 | S | 现有可钉（vaio_bridge_test 本身加断言） | vaio_bridge_test.cpp abi_version 只打印不比对、set_param/test/bypass/stop 返回值全丢弃、仅以 running:false 判 SUCCESS，且未进 CMake/CI 门禁，假阳性属实。 |
| WIN-67 | 确认 | 低 | 否 | S | 无 | ControlDevice.cpp:875-905 GET_DEBUG_LOG 持有者校验在 MappingMutex 内、释放后才 DebugLock 拷贝清零，TOCTOU 窗口属实。 |
| WIN-68 | 确认 | 低 | 否 | S | 无 | ControlDevice.cpp MAP 同进程二次返回既有 VA 不更新 g_pMappedFileObject，首句柄 Cleanup 即拆映射；UNMAP 只认进程不认文件对象。 |
| WIN-69 | 确认 | 低 | 否 | S | 无 | ControlDevice.cpp:30-53 三个 PEPROCESS/PFILE_OBJECT 裸指针无 ObReferenceObject，句柄被复制到他进程等情形下 ABA 误判理论面存在。 |
| WIN-70 | 存疑 | 低 | 否 | S | 无 | Init/SetFormat 仅查 nBlockAlign/nAvgBytesPerSec 非零即发布共享头属实（MiniportWaveRTStream.cpp:140-215），但 DataRangeIntersection 已校验声道/位深/采样率范围；缺证据：PortCls 是否保证只递协商格式（FormatSize 谎报/异序 Pin 的可达性），需 WDK 契约或真机注入验证。 |
| WIN-71 | 确认 | 低 | 否 | S | 需新建 | VirtualClock.cpp Advance 返回 (ULONG)BytesAdvanced 截断而 PlayOffset 全量推进，AdvanceAndCopyLocked 以截断值算窗口起点；重复 RUN 时 Clock.Start 无条件重锚丢流逝段。 |
| WIN-72 | 存疑 | 低 | 否 | S | 无 | Driver.cpp PnpHandler 对 STOP 与 REMOVE/SURPRISE 同走 Cleanup+Release 属实；缺证据：STOP/START 后 PcRegisterSubdevice 同名重复注册在真机 disable/enable 下是否失败或双份，需真机验证。 |
| WIN-73 | 确认 | 低 | 否 | S | 无 | MiniportWaveRTStream.cpp FreeAudioBuffer 不存/不比对 MDL 身份、仅以 m_pDmaBuffer 非空防重复，析构只有 ASSERT 不释放，异常调用序下错放/泄漏属实。 |
| WIN-74 | 确认 | 低 | 否 | S | 无 | Topology.cpp ChannelConfig SET 接受任意 ULONG 原样存回 GET，不校验已知布局、不约束数据范围、无持久化注释。 |
| WIN-75 | 确认 | 低 | 否 | S | 无 | legacy 硬编码 D:\temp_desktop 临时 cmd、build_probe 失败不传播退出码、legacy 子脚本 exit 连带宿主、Find-Devcon 硬编码 E:\ 与递归拾取首个 devcon 管理员运行、vaio_probe 信任共享头几何（dataSize=0 取模崩）、dlog_perm 负秒巨额 Sleep 均属实。 |
| WIN-76 | 确认 | 低 | 否 | S | 无 | DEVINTERFACE_GUID 只定义不注册、RequestedSize 注释 64KB 与实际 1MiB 不符且驱动忽略、IOCTL 全 FILE_ANY_ACCESS、legacy DriverVer 固定、AuraVaoTables.h 被 4 TU include、头注释 render only 过期、DriverBuildNumber 无赋值恒 0 均属实。 |
| WIN-77 | 确认 | 低 | 否 | S | 无 | ApoEngineHost.cpp ApplyPlugins 每 50ms 整槽 memcpy 4×stride（块 2105344B）复核 seqlock 且逐槽 fnSlotStatus_ 拉 8KB JSON，生产构建插件加载已禁用仍全量执行。 |
| WIN-78 | 确认 | 低 | 否 | M | 现有可钉（apo_engine_test） | CreateSharedMapping 不查 ERROR_ALREADY_EXISTS（ApoEngineHost.cpp:81-105），命中既有对象时 DACL/大小被忽略、MapView 失败静默透传；Global 预创建需特权故影响面窄。 |
| WIN-79 | 确认 | 低 | 否 | S | 现有可钉（apo_engine_test/apo_selftest） | 两测试 HasGlobalPrivilege 缓冲仅容 1 个 LUID_AND_ATTRIBUTES，真实令牌特权数远超 1 使 GetTokenInformation 恒失败、判定恒假，生产 Global 名路径从未被测。 |
| WIN-80 | 确认 | 中 | 是 | M | 现有可钉（apo_plan_test 部分） | apo_config 未知 --mode 按 sfx-efx 回退、--timeout 负数/NaN 截止溢出、testenv 写不查结果、RestartAudio 依赖名不剥 \r 且只以 Audiosrv 定成败、uninstall 子串多命中全卸且空台账提前返回不清 testenv、JSON 递归无深度上限且不验尾随、WriteFileUtf8 不查写满、SnapshotVersionOf 用 stoi 可绕过、DACL 评估不分 ACE 顺序、RunCmd 裸名经搜索序、--result-file 提权进程 CREATE_ALWAYS 截断任意路径，逐项核实属实。 |
| WIN-81 | 确认 | 低 | 否 | S | 现有可钉（apo_selftest/apo_engine_test 部分） | tone_play 假定 float32 按 frames*ch 写 float 且失败恒 return 0、apo_inspect JsonEscape 不转义控制字符、apo_selftest 裸名 LoadLibraryW 先行且透传逐位断言、apo_engine_test 运行中改名已加载引擎 DLL 且多处 wcscpy 拼 MAX_PATH、comact_probe 无 CMake 目标、set_default_endpoint role 未校验 cast ERole 均属实。 |
| WIN-82 | 确认 | 低 | 是 | S | 现有可钉（apo_plan_test） | ApoShared.h:68 已 v8 而注释止于 v7、ApoInspector.h:8/AuraApo.h:1 文案过期属实；composite post 仅 multiIdx{7} 使槽 8 恒入 foreignIdx（apo_install_plan.h:66-88），与 InferInstallState 把 cE 计入 oursPost（:144）语义待裁定，sfx-only 带 --only pre 仍写 procModePos{5,6,7}（:69-72）。 |
| WIN-83 | 确认 | 低 | 否 | S | 需新建 | EscapeJsonA cap==0 时 put 全跳过但仍 out[0]=0（JsonEscape.h:18-31，现有调用方均传 sizeof 故仅理论面）；Vaio/Asio PathForJson wchar 截 char 且只换反斜杠（VaioBridge.cpp:46-62、AsioBridge.cpp:110-127），asio_detect 的 dll/clsid 未转义直拼（AsioBridge.cpp:484-499）。 |
| WIN-84 | 确认 | 低 | 否 | S | 需新建 | aurabridge.h:140 注释称超长写默认值，StrInto:151-156 实为静默截断；Find:122-138 逐字扫描不跳字符串值内部的 "key":，且仅处理 \\\\、\\"、\\/ 三种转义，VAIO endpoint 经此解析（VaioBridge.cpp:2969）。 |
| WIN-85 | 确认 | 低 | 否 | S | 需新建 | Tier1 不验 type/不展开环境变量、vlen==sizeof(val) 时 outDir=val 可能无 NUL 越界读（VmRemoteLoader.cpp:45-65）；目录失效仍 found=true（:181-197），login 返回值被弃（:115）；反证修正：Tier2/DefaultDir 已按 _WIN64 选 DLL（:101-106,184-190），唯 :181 的 64 位文件名检查未分位宽，环境变量缺失写死 C:\Program Files (x86)（:159）。 |
| WIN-86 | 确认 | 中 | 否 | M | 需新建 | Replay/ReplaySlot 持 SRW 独占锁调用 fns.load/setChannels 等（PluginBridge.h:226-269），插件 load 已知耗时 2-4s（VmBridge.cpp:643 注释）且 SRW 不可递归、回调镜像即死锁；path/id 1024/256 静默截断（PluginBridge.h:144-145,154-155），VM 回读仅 512/128（VmBridge.cpp:624-625,682-683）致身份永不匹配反复补挂。 |
| WIN-87 | 确认 | 中 | 否 | M | 需新建 | VM 数值/字符串镜像全无锁（VmBridge.cpp:725-749,934-972），Dart 线程 vb_set_param 与 monitor 线程 MirrorReplay（:1433,1503）可并发竞态；更新已有条目不写 isFloat（:732-738）、id 超长截断与 :728 注释「直接丢」矛盾；VAIO 镜像 CS 以普通 bool 懒初始化竞态、字符串镜像无上限且先写镜像后转发（VaioBridge.cpp:114-165,2698,2760），VM 数值镜像亦先于引擎确认（VmBridge.cpp:2022）。 |
| WIN-88 | 确认 | 低 | 是 | M | 现有可钉（silence_gate_test、vm_parallel_test） | 各小项均在：DllSearch.h:103-120 不验 fileName 分隔符（调用方传常量）、SilenceGate.h:104-110 只认首字符 0、geometry worker 1ms 轮询且 Start 不查已有句柄（VaioBridge.cpp:404-421,630-634）、VmPumpCore.h:875 dL<0 时忽略 dR 低报 maxDiff、fan-in 预算 <200µs 时 deadlineTotalUs 为负即误冻（:1184-1210）；VAIO kind3 强制 ch==2（VaioBridge.cpp:2841）与 VM 1..8（VmBridge.cpp:2195-2196）契约不一致需裁定。 |
| WIN-89 | 确认 | 低 | 否 | S | 需新建 | PullParamsFromBlock 的 bypass/mute/载荷在 writeSeq 复核内，reserved1[0] 端点序号在复核通过后才读（AuraAsioDriver.cpp:680-710），可拼下一轮序号提前触发汇重开，后果限一次 dropout。 |
| WIN-90 | 确认 | 低 | 否 | S | 需新建 | 反证修正：geometryReady 时 m_engineCh 发布在旁路判断之前（AuraAsioDriver.cpp:905-912），已激活几何不受影响；但零输入激活仅在非 mute 非 bypass 分支（:930-955），旁路/静音期间新几何不激活、m_engineCh 停旧值致逐声道峰值按旧宽度（:1086-1102），解除旁路首块静音激活。 |
| WIN-91 | 确认 | 低 | 否 | S | 需新建 | setSampleRate 不判同率、引擎在位即销毁重建（AuraAsioDriver.cpp:238-249；引擎仅 createBuffers 后存在 :356，故危害限宿主建缓冲后再调同率）；CreateEngine 失败仍改 m_sampleRate、发 sampleRateDidChange 并返回 ASE_OK 转直通无信号。 |
| WIN-92 | 确认 | 中 | 否 | S | 需新建 | stop 超时保留 m_started=true 且停事件已置位（AuraAsioDriver.cpp:782-797），此时 start() 直接 ASE_OK（:742-743），泵随后退出即静默无声；析构 stop/dispose 失败后仍无条件 m_engineLoader.Unload()（:51-56），活线程可执行已卸载代码。 |
| WIN-93 | 确认 | 中 | 否 | M | 需新建 | 汇 FIFO 16384 帧仅满丢新帧、无漂移校正（AuraAsioWasapiSink.cpp:188-368、.h:70），泵标称率与端点真实时钟差长会话必然累积至延迟爬升/周期丢块；m_isFloat 不验位深（:88-95），Float64 混音格式按 float32 写半缓冲、8 位整数落静音兜底（:288-368），漂移策略需裁定。 **【2026-12-16 复核已完成 · 业主裁定：保守伺服方向 OK，以后出问题再改】** |
| WIN-94 | 确认 | 低 | 否 | S | 需新建 | doubleBufferIndex 未验直接索引 outBufs_/inBufs_（AsioHost.cpp:663,739 process/process_io），劣质驱动传非 0/1 即越界；set_process_sink 非原子对改写（:419-422）且头文件称 start 前后都可设（AsioHost.h:118），反证：现唯一调用方在 start 前设置（AsioBridge.cpp:693），sampleRateDidChange 裸读 buffers_（AsioHost.cpp:616）。 |
| WIN-95 | 确认 | 低 | 否 | S | 需新建 | NegotiateBufSize 不钳 mn/mx/gran 合理域，gran=-1 且 mx 近 LONG_MAX 时 p2 左移溢出、gran>0 时 k*gran 可溢出（AsioHost.cpp:265-281）；create_io 对 pref>kMaxNbs(4096) 直接失败不向下协商（:446-455），mn 合法的大缓冲驱动桥启动失败。 |
| WIN-96 | 确认 | 低 | 否 | S | 需新建 | tone 双声道共用 phase_ 续写致 L/R 相位差一个块长（AsioHost.cpp:663-729）；asio_tone --seconds/--amp 无域校验、switches=0 仍 rc=0（asio_tone.cpp:66-76,141-169），asio_probe count 为枚举总数非过滤后数（asio_probe.cpp:64 起）。 |
| WIN-97 | 确认 | 低 | 是 | S | 需新建 | GetModuleFileNameW 不查截断（AuraAsioDriverMain.cpp:82-86）；HKLM 失败仍写 HKCU 回退键再返回失败（:118-130），反注册删 HKCU 键但不纳入裁定核验（:151-180）；反证修正：聚合已半守卫（pUnkOuter 且 riid≠IID_IUnknown 拒，AuraAsioClassFactory.cpp:43），但 riid==IID_IUnknown 时仍返非委托对象违聚合契约，LockServer 多解锁计数为负致 DllCanUnloadNow 永假（:55-58）；HKCU 回退去留需裁定。 |
| WIN-98 | 确认 | 低 | 否 | S | 需新建 | bufferSwitchTimeInfo 的 samplePosition 已先 +=m_bufferSize 为块尾、systemTime 用上一轮等待结束的 qpcNow（AuraAsioDriver.cpp:883,1120-1142），宿主对齐差一块；future 诊断无同步拷贝 m_proc（:521-537），与泵写/dispose 释放并发可 UAF，靠宿主不并发调用假设。 |
| WIN-99 | 确认 | 低 | 否 | S | 无 | register_driver.ps1 status 打印 FAIL/未注册后仍 exit 0（:38-68），提权重启后原进程 exit 0 不等结果，自动化无法以退出码判读。 |
| WIN-100 | 确认 | 中 | 否 | S | 需新建 | glXCreatePixmap 失败分支 XFreePixmap(x_pixmap) 未清零（projectm_bridge.cpp:379-385），随后 destroy() 对同一 Pixmap 二次 XFreePixmap（:425-432），X 默认错误处理可终止进程，create 本应干净返回 nullptr。 |
| WIN-101 | 确认 | 低 | 否 | S | 现有可钉（projectm_native_bridge_test.dart 仅 Dart 侧，桥内钳制需新建） | create 尺寸仅 <=0 给默认、任意大值直达 FBO/缓冲，fps 未钳存 ctx（projectm_bridge.cpp:1004-1031），渲染周期用未钳 fps（:855-862）极大 fps 忙转；反证：现 Dart 调用方传固定 1280×720/60 默认值，危害限宿主传错参数。 |
| WIN-102 | 确认 | 低 | 否 | S | 需新建 | 同步 load_preset 把内部 -4（被取代）/-2（不可用）一律映射 -3（projectm_bridge.cpp:1445-1452），与头文件 read 接口 -3/-4/-2 语义（projectm_bridge_api.h:88-102）不符且与同步接口自身 -4=超时（:67-72）混淆；1ms 忙轮询最长 10s。 |
| WIN-103 | 确认 | 低 | 否 | S | 无 | find_library 带 HINTS 无 NO_DEFAULT_PATH（projectm_bridge/CMakeLists.txt:27-32），ROOT 缺库可命中系统 libprojectM 与 vendor 头 skew，packkit 前置检查使发行路径不触发；FboGl 静态单例共用首个 context 的 WGL 函数指针（projectm_bridge.cpp:528-575），同驱动通常无碍、跨像素格式理论存疑。 |
| WIN-104 | 确认 | 低 | 否 | S | 无 | GLX 层已实现（projectm_bridge.cpp:373 起）且 Linux 已收口，头注仍称仅 Windows/Android、其它平台不可用（projectm_bridge_api.h:14-16、projectm_bridge.cpp:20-23），has_current_gl_context 注释漏 GLX，宿主按文档门控会误关 Linux。 |
| WIN-105 | 确认 | 低 | 是 | M | 无 | ①legacy_mutex/multimodal_eq/dsp_boundary 三测试未设 MSVC_RUNTIME_LIBRARY（windows/CMakeLists.txt:233,264,298）Debug 默认 /MDd 与 core /MD 混链；②选项 CACHE FORCE 关停后改回 ON 时 REMOTE 仍钉 OFF（:8-22）；③probe_stall/test_latency 非 EXCLUDE_FROM_ALL 且 .clap 落 out/<Config>（:635-660），packkit 仅资源包路径过滤 .clap、staging 清单未见排除证据；④apo_engine_test 依赖不含生产 AuraApo（windows-drivers/CMakeLists.txt:306-307）；⑤auraasio_driver /MD 无 /guard:cf（:433-448）与 APO 纪律不同口径；⑥NDEBUG 无条件定义 Debug 亦关 assert，⑤⑥需裁定。 |
| WIN-106 | 确认 | 低 | 否 | S | 无 | windows/build_engine.sh:21 头注「47 symbols」过时（现 57），:36-40 以 grep CMakeCache 的 BOOL=OFF 决定 target 集、缓存类型非 BOOL 时误加不存在 target；linux/build_engine.sh:11-14 不校验产物存在即 echo 路径且 preset 全量构建。 |
| WIN-107 | 确认 | 低 | 否 | S | 现有可钉（ring_cursor_test.cpp） | ci_check/CMakeLists.txt 无 enable_testing/add_test，两测试靠 CI 手工跑（已核 .github/workflows/ci.yml:242-248 确有手工调用，故非假绿、仅本地 ctest 零发现）；ring_cursor_test 仅一例正常锚定，无回绕/WriteIndex<ReadOffset/计数倒挂用例。 |
| WIN-108 | 确认 | 低 | 否 | S | 需新建 | 工具小项均在：vaio_fmt_probe Enum 失败后 col 空解引用、子串窄转宽（vaio_fmt_probe.cpp:57,67-70）；vaio_set_format 非 set 一律当 show、_wtoi 无校验直达 SetDeviceFormat（vaio_set_format.cpp:93,153-173）；vaio_dlog_dump 信任驱动 Count 且不核 ret（vaio_dlog_dump.cpp:28-37）；vaio_multichannel_probe 未查 vt==VT_LPWSTR 即 wcsstr、InBufSize 误印 FormatSize（:245,336-339）；analyze.py raw 长度非 4 倍数 struct.error、--ch 0 除零（vaio_bridge_loopback_analyze.py:57-67），均不进发行包。 |
