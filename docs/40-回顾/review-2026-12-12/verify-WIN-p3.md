| ID | 结论 | 新定级 | 需裁定 | 工作量 | 测试接缝 | 一句理由（含关键反证或证据位置） |
|---|---|---|---|---|---|---|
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

计数：确认 24 / 误报 0 / 存疑 3；新定级高 0 / 中 9 / 低 18；需裁定 5。
