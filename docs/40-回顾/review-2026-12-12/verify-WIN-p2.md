# WIN-28..54 复查（基线 f40a7451，对抗式）

| ID | 结论 | 新定级 | 需裁定 | 工作量 | 测试接缝 | 一句理由（含关键反证或证据位置） |
|---|---|---|---|---|---|---|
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

计数：确认 23 / 误报 2 / 存疑 2，共 27；新定级高 0 / 中 20 / 低 7。
