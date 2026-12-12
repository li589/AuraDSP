# WIN-01 至 WIN-27 对抗式复查（基线 f40a7451）

| ID | 结论 | 新定级 | 需裁定 | 工作量 | 测试接缝 | 一句理由（含关键反证或证据位置） |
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

计数：确认 23 / 误报 0 / 存疑 4；高 9 / 中 13 / 低 5；共 27 条。
