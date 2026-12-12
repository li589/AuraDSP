# PLG 分区逐项复查（阶段二）

- 对象：`PLG.md` 79 条（engine/plugins/）。对抗式复查：先假设误报、找反证（调用方/守卫/编译条件/既有测试/生产路径），反证不成立才确认。
- 复查基线：登记 HEAD `f40a7451`，复查时 HEAD 已推进至 `1df27390`，所引行号逐一吻合，按当前源码判定。
- 重定级口径：高=运行时崩/UAF/数据错/安全可利用/音频链错误/发行物损坏或必崩；中=特定条件运行时错误、安全面收紧、门禁假绿、明显维护陷阱；低=卫生/文案/死代码/工具小瑕疵。
- 需裁定：产品语义/架构取舍/行为变更/威胁模型=是；纯缺陷修复=否。

## 逐条结论

| ID | 结论 | 新定级 | 需裁定 | 工作量 | 测试接缝 | 一句理由 |
|---|---|---|---|---|---|---|
| PLG-01 | 确认 | 高 | 否 | S | 需新建 | `start()` 超时已 `stop()` 并 detach（win32/module_pump.h:153-175），`acquire` 返回 nullptr 使 shared_ptr 归零后 deleter 再调 `stop()`，`joinable()==false` 直接返回 true 并 delete（:63-70,133-141），挂死线程仍引用已释放的 `this`；POSIX 版同构且二次 stop 并发 join 更糟 |
| PLG-02 | 确认 | 高 | 否 | L | 需新建 | 两泵 `postTaskAndWait` 只看 `wait_for==ready` 不取 future 异常（win32/module_pump.h:94-114、posix/module_pump.h:82-96），任务被 `m_tasks.clear()` 丢弃（win32:220-225）或抛异常均报成功；超时/投递失败任务不摘除、迟到执行，调用方普遍 `[&]` 捕获栈变量（如 clap_instance.cpp:127,615,915,973），abandoned 隔离救不了栈变量 |
| PLG-03 | 确认 | 中 | 否 | S | 需新建 | 名单弃置整段在 `#ifndef AURADSP_HOST_INPROC` 内（plugin_host_manager.cpp:1445-1467），子宿主内仍走 deactivate/unload/析构（:1475-1481）；`openIsolatedEditorLocked` 只转发 quarantine 名单且忽略返回值（:1887），isolation-only 插件在子宿主无保护。降中：GUI teardown 已被名单跳过、崩溃被子进程包含 |
| PLG-04 | 确认 | 高 | 是 | M | 需新建 | 打开隔离会话先清 `lastAppliedState`、推送失败仅降级开窗不拦截（plugin_host_manager.cpp:1895-1915），随后 `editorSyncStep` 拉取的影子默认状态与空值必不同，被 `loadPresetSlot` 应用回主实例（:1992-2008），静默重置用户参数 |
| PLG-05 | 确认 | 高 | 否 | S | 现有可钉（engine/plugins/tests/plugin_control_async.cpp 的 reactivate_fail 场景） | `reactivateSlot` 的 setChannelHint/activate/getLatency/busInfo 只有 C++ `catch(...)`（plugin_host_manager.cpp:1168-1187），对照加载路 `loadActivateGuarded` 有 SEH（:196-217）；CLAP/VST3 activate 直调插件无内层守卫（VST2 经 safeCallDispatcher 有 SEH，不受影响），Windows 下 AV 直接杀 App |
| PLG-06 | 确认 | 中 | 否 | S | 需新建 | `TempModule` 析构无条件 `module_close`（vst2_metadata.cpp:126-131），此前已 `VSTPluginMain` 实例化并 CREATE/DESTROY（:175,193,246），与实例层「已实例化禁止真卸载、一律 module_abandon」（vst2_instance.cpp:427-432）矛盾；dispatcher 调用亦无 SEH。降中：D-4 铁律使毒化只发生在被复用的子宿主内 |
| PLG-07 | 确认 | 高 | 否 | S | 现有可钉（test/smoke/smoke_linux_plugin_host.py:691-722） | 代码把 `FxCk` 当 chunk（@56 chunkSize、@60 数据）、`FPCh` 当参数数组（vst2_instance.cpp:761,790-801），与 vstfxstore.h 规范（FxCk=参数形态 count@24、FPCh=chunk size@56）正好相反；smoke 测试按同一错误假设自造文件，门禁假绿 |
| PLG-08 | 确认 | 高 | 否 | S | 现有可钉（test/smoke/smoke_linux_plugin_host.py 的 CLAP 探针加载段） | 指定 pluginId 未命中时兜底取描述符 0 并以其 id 创建、报成功（clap_instance.cpp:149-169）；有扫描种子时多半报错、无种子/种子 id 为空（会话恢复未扫描）时静默加载错插件；且 `std::string(d->id)` 在 `d->id==nullptr` 时 UB（:153） |
| PLG-09 | 误报 | 低 | 是 | M | 需新建 | `m_channelHint` 确只写不读、无 audio-ports-config 协商，但管理器按插件 mainInChannels 分组并补零/铺满指针数组（plugin_host_manager.cpp:970-1071），所称无声/残留/越界不成立；残余仅不协商配置的语义次优，属协商策略裁定 |
| PLG-10 | 确认 | 低 | 否 | M | 需新建 | 机制属实：Win32 `writeAll` 无截止且全程持 `m_mutex`（plugin_host_client.cpp:16-26,313-314,360-370），POSIX 宿主 `readAll` 无超时；但客户端→宿主 payload 全为小字符串，>1MiB 写满管道几乎不可达，宿主→客户端大响应被读超时+杀宿主兜底，降低 |
| PLG-11 | 确认 | 中 | 否 | S | 现有可钉（engine/plugins/tests/test_dll_dirs.cpp） | 同 pluginKey 的 setup 幂等返回不加引用（win32_util.cpp:489），release 一次即摘目录（:515-533），同插件多槽/深扫可摘掉在用目录；CLAP/VST3 探针确无 setup，扫描/加载结论不一致 |
| PLG-12 | 存疑 | 低 | 是 | M | 需新建 | 「两条 main 线程并发」被部分反证：毒化泵退出消息循环、stop 超时置 abandoned 时已无持有者；残余仅新实例换线程的亲和性破坏（module_pump.h:44 明示有意设计）与 acquire 持注册表锁 start 最长约 2s，缺插件实测证据定罪 |
| PLG-13 | 确认 | 低 | 否 | S | 需新建 | `m_aliveCache` 只在 alive() 拿到锁时更新、launch 不置真（plugin_host_client.cpp:139-148,279-281）；但 remoteFailed() 仅进 status JSON 不触发旁路，RT 侧只决定是否发 prime 静音块，F-6 例外有明文论证，降低 |
| PLG-14 | 确认 | 中 | 是 | M | 需新建 | 命名仅 pid+serial 且 serial 自 1 起，Win32 create 不查 ERROR_ALREADY_EXISTS 且不重置 hostState/hostPid/editorOpen，POSIX create 遇 EEXIST 直接 shm_unlink 重试、open 校验失败析构亦 unlink；跨用户面已被 SO_PEERCRED/PIPE_REJECT_REMOTE_CLIENTS 收敛，残余为同 uid 威胁模型 |
| PLG-15 | 确认 | 中 | 是 | S | 需新建 | moduleDirectory 用 MAX_PATH 缓冲、≥MAX_PATH 返回空（plugin_host_client.cpp:75-85），引擎 DLL 未以该名加载时回落主 exe 目录（audiodg 场景即 System32），候选含 `..` 父目录且 exists 即执行（:91-101）；POSIX 版同样含 `../` 候选，修时双平台同口径 |
| PLG-16 | 确认 | 低 | 否 | S | 需新建 | setBypass/setChannelHint 先改本地原子且不看 RPC 返回，loadPreset 后 getLatency 失败返 0 并覆写总延迟（process_plugin_proxy.cpp:491-499,506-516,554-568）；但传输级失败会关句柄杀宿主使分叉自暴露，仅 status!=1 逻辑失败可长期分叉，降低 |
| PLG-17 | 确认 | 中 | 否 | S | 现有可钉（engine/plugins/tests/ 四文件本身） | plugin_host_direct.cpp 多处 FAIL 只打印且 main 恒 return 0，plugin_host_quarantine.cpp:154-163 在 unload 已析构 fake2 后读其计数（真 UAF），plugin_chain_consistency.cpp 硬编码 ConvologyXT 路径且缺失 return 1 无 SKIP，plugin_control_async.cpp 未知 mode 静默跑 RunBypass；且 direct/chain/quarantine 未登记 add_test，门禁假绿 |
| PLG-18 | 确认 | 低 | 是 | S | 现有可钉（engine/plugins/tests/test_dll_dirs.cpp） | 首次 setup 即 SetDefaultDllDirectories 进程级改默认搜索且不查返回值、defaultsSet 无条件置真（win32_util.cpp:480-483）；但该调用是 AddDllDirectory 生效前提且方向为安全收紧，残余仅失败不重试/无日志，降低；是否接受进程级语义需裁定 |
| PLG-19 | 确认 | 中 | 否 | S | 现有可钉（engine/plugins/tests/plugin_control_async.cpp） | prepareInstance 全程无 setChannelHint/ensureChannelScratch（plugin_host_manager.cpp:1240-1330），对照同步路 :466 与远程同步路 :390-392 均下发；实例 hint 默认 2，setChannelHint 同值 no-op 使预置 8 声道时无人补发，>2 声道异步挂载按立体声激活 |
| PLG-20 | 确认 | 中 | 否 | S | 需新建 | POSIX 崩溃路径 recv 返回 0 直接失败而不经 hostExited 回收，僵尸子进程 kill(pid,0) 仍成功、timedOut 被误置真（plugin_host_client_posix.cpp:104-115,420-432,443-451），已有 hostExited 未被判读使用；Win32 管道破裂但宿主存活亦误报 probe-timeout，后果分流到弹框/隔离名单 |
| PLG-21 | 确认 | 中 | 否 | S | 现有可钉（engine/plugins/tests/plugin_control_async.cpp） | processPendingBypass 在实例缺失/hasActive=false 时 pending 已被 exchange 清除而 bypassReady 不置（plugin_host_manager.cpp:1530-1559），reactivateSlot 成功仅恢复 hasActive 不重挂 pending，此窗口内取消旁路永不生效 |
| PLG-22 | 确认 | 中 | 否 | S | 需新建 | submitSlotUnloadAsync 与 runControlTask Unload 分支均不调 closeIsolatedEditorLocked（plugin_host_manager.cpp:1705-1712,1746-1752），对照异步加载与同步卸载均收会话；影子窗残留且 editorSyncStep 每 400ms 对空槽失败重试，Dart 侧确走异步卸载、非死路径 |
| PLG-23 | 确认 | 中 | 否 | M | 需新建 | quick meta 的 path=binaryPath 而远程深扫 path=bundle 根，缓存按 binaryPath 查却按 m.path 存且 fileStamp(目录) 必失败，bundle 深扫永不命中；深扫回退的 quick meta 被 rebuild(deep=true) 标为深扫产出，浅元数据永久冒充 |
| PLG-24 | 确认 | 中 | 否 | S | 需新建 | MultiDelayLine::process 在 m_delay==0 时直接返回不记录历史，setPdc 只存原子不置 m_rtResetPending（delay_line.h、plugin_chain_component.h:49），PDC 关→开或旁路中 latency 0→>0 后注入陈旧样本；setEnabled 重启用有复位证明口径本应一致 |
| PLG-25 | 确认 | 中 | 否 | S | 现有可钉（engine/plugins/tests/plugin_control_async.cpp） | ensureChannelScratch 的 m_scratchGenerations.push_back 无同步（plugin_host_manager.cpp:1121-1142），远程加载路 :390 不持 m_hostMutex 可与 updateFormat 并发扩容；三处均不查返回值，分配失败时静默直通而槽位显示 active |
| PLG-26 | 确认 | 中 | 否 | S | 现有可钉（engine/plugins/tests/plugin_control_async.cpp） | processSlot 无声道数参数，旁路/故障拷贝与 NaN 清洗按全局 chHint 索引调用方数组（plugin_host_manager.cpp:792-804,826-852），交错路仅传 inPtrs[1]/inPtrs[2]；外层检查后 setBypass/setChannelHint 落地即可使内层按 hint=8 读栈外指针并 memcpy |
| PLG-27 | 确认 | 中 | 否 | L | 现有可钉（engine/plugins/tests/plugin_control_async.cpp unload_lock） | scanStep 持 m_hostMutex 做单项最长 3s 查询、scanPlugins 持锁排空全程（plugin_scanner.cpp:599-610,653-740），同步 inproc load 持锁做 load/activate；期间 showEditor/savePreset/unload 全堵，RT 不受影响 |
| PLG-28 | 确认 | 中 | 是 | M | 需新建 | 深扫/预检与 process 加载共用 `m_remoteClient`（plugin_scanner.cpp:458,520,545,690），client 侧无另起进程；scan-only 无活动槽时无害，process 模式下超时杀宿主波及全部远程槽 |
| PLG-29 | 确认 | 低 | 否 | S | 需新建 | Windows 分支取首个扩展名匹配、不查 regular file/不排序（plugin_bundle.cpp:34-39），Linux 无同名时可挑辅助 .so（:56-76，排序+同名优先部分中和）；`::tolower` 传 signed char 为 UB（:14） |
| PLG-30 | 确认 | 中 | 否 | M | 需新建 | 关窗先置 `active=false` 再 `editorSyncStep`，try_lock 失败即跳过最终拉取并继续 close/unload（plugin_host_manager.cpp:1930-1942,1966-1967）；`m_editorApplyingSync` 为全局布尔（:698,2002），多槽互相误伤 |
| PLG-31 | 确认 | 中 | 否 | M | 现有可钉（engine/plugins/tests/plugin_control_async.cpp） | prepare 锁外读 `m_sampleRate/m_maxBlockSize`（plugin_host_manager.cpp:1252,1313），runControlTask 在 prepare 后以任务旧格式覆写（:1693-1695），可盖掉并发 updateFormat，实例激活格式与管理器记录不一致 |
| PLG-32 | 确认 | 低 | 否 | M | 需新建 | Map/Focus 分支持 `g_mutex` 调 sendXembed→XSendEvent/XFlush（plugin_gui_x11.cpp:616,678-688）；ready 只验 4 指针、thread_local Display 从不关、SetTimer 不验窗口在册，ABA 为理论窗口，合并降级为低 |
| PLG-33 | 确认 | 中 | 否 | M | 需新建 | 整读最高 2GiB（plugin_util_posix.cpp:120-127）；`phoff` 近 2^64 时 `po+phentsize` 回绕绕过边界检查后越界读（:168-170），dynOff+dynSize/chainOff 同类 |
| PLG-34 | 确认 | 中 | 是 | M | 需新建 | 先 unlink 传入路径、bind/listen 后才 chmod、单次 accept（plugin_host_main_posix.cpp:170-186）；SO_PEERCRED 只挡异 uid，同 uid 抢先 connect 可消耗唯一 accept 致 DoS；wake sem 无 O_EXCL。威胁模型与 PLG-14 一并裁定 |
| PLG-35 | 确认 | 低 | 否 | S | 需新建 | POSIX key 全小写（platform/posix/win32_util.h:86-92），大小写敏感 FS 上 `Foo.so`/`foo.so` 撞 key 共用泵/会话；Win32 weakly_canonical 不解 junction/8.3，同模块可得两条泵 |
| PLG-36 | 确认 | 低 | 否 | S | 需新建 | GetScanItem/GetAllScanned/GetStatus 响应体不钳制（plugin_host_command.cpp:149-165,269-278），超 32MiB 被客户端整单拒；QueryMetadata 已钳 512 条安全，GetBypass status=0 歧义属实；Scan* 已降级诊断用途、触发面小 |
| PLG-37 | 确认 | 低 | 否 | S | 需新建 | postTaskAndWait 无泵线程自调用检测、队列无上限（platform/posix/module_pump.h:84-99）；stop 自等 detach 泄漏；生产投递方有界，属防御性缺口，降级为低 |
| PLG-38 | 确认 | 中 | 否 | M | 需新建 | hasLiveSession 检查后不持引用即自行 init/deinit（clap_metadata.cpp:129-154）、InitDll/ExitDll（vst3_metadata.cpp:223-283），与实例 load/unload 竞态可毒化工厂；VST3 init 返回值不查、缺失/失败仍 ExitDll，异常跳过 release 且 outPlugins 半填充 |
| PLG-39 | 确认 | 中 | 否 | M | 需新建 | manager reactivate 已 quiesce 中和再激活竞态，但首次 activate 在调用线程、旁路切换走泵线程（clap_instance.cpp:298,569-590），且等在途 2s 超时后仍强切 deactivate/setActive；VST2 ensureScratch 调用线程 resize |
| PLG-40 | 确认 | 中 | 否 | M | 需新建 | drain 二次验 seq 后 add 再清 key，窗口内新编辑被清且 pending 被 store(false) 覆盖（vst3_instance.cpp:1498-1517），丢的恰是手势终值；flush 以 250ms 时间差代替互斥，旁路时 process 直通不 drain |
| PLG-41 | 确认 | 中 | 否 | S | 需新建 | controller 由 component QI 成功时同对象，仍双向 connect 自身（vst3_instance.cpp:965-1010），unload 双 disconnect、terminate 两次（:1159-1192）；单组件插件是常见形态，引用计数平衡不能中和 terminate 双调 |
| PLG-42 | 确认 | 中 | 否 | S | 需新建 | component/controller initialize 返回值不判（vst3_instance.cpp:943,982），坏插件假成功；`!found` 时 `m_factory=nullptr` 未 release（:923），外层清理跳过致泄漏 |
| PLG-43 | 确认 | 低 | 否 | S | 现有可钉（engine/plugins/tests/plugin_chain_consistency.cpp） | 主残留声/超块主张被生产路中和：交错分组预填 scOut 并逐组回写（plugin_host_manager.cpp:978-1072）、链层 frames>m_maxBlock 门（plugin_chain_component.cpp:79）；仅剩 VST3 mono 影子冲刷 1 元数组读 outChannels[1]（vst3_instance.cpp:1538-1544,1684-1687），降级为低、无需语义裁定 |
| PLG-44 | 确认 | 中 | 否 | M | 需新建 | request_callback/request_restart 空转、从不调 on_main_thread（clap_instance.cpp:1152-1154）；is_main_thread 对一切非音频线程返 true（:1024-1026）；重开定时器一律 20ms 丢 period（:740-748） |
| PLG-45 | 确认 | 中 | 否 | M | 需新建 | 全局 s_latestConstructing 兜底可串扰且完成无条件清零（vst2_instance.cpp:94-97,346-363）；hostCallback 先读 `_unknown_00`（:1248）；canDo 谎报事件/MIDI/IO（:1205-1217）；扫描路 GET_EFFECT_DIRECTORY 返回 1 当指针（vst2_metadata.cpp:133-136） |
| PLG-46 | 确认 | 中 | 否 | S | 需新建 | VST2 getChunk size 无顶直接 assign（vst2_instance.cpp:695-700）；VST3 stream write/seek 无界 resize（vst3_instance.cpp:88-113），savePreset 无 256MiB 顶而 load 侧有（:2122） |
| PLG-47 | 确认 | 中 | 否 | M | 需新建 | 三格式窗口已死但状态残留时直接再 create/open/attached 无旧 teardown（clap_instance.cpp:601,642-748；vst2_instance.cpp:635,1044；vst3_instance.cpp:1768,1860-1900）；CLAP set_parent 失败仍置 editorOpen 挂定时器返 false，VST2 EDITOR_OPEN 返回值不查 |
| PLG-48 | 确认 | 中 | 否 | S | 需新建 | getBusCount 无上限直接分配多组 vector（vst3_instance.cpp:1223-1260，bad_alloc 被守卫 catch 兜住不崩进程但激活失败）；主总线假定 index 0 不查 busType；activateBus 在 setActive(true) 后，顺序被拒与否缺实测；numOutBusses<=0 强改 1 |
| PLG-49 | 确认 | 中 | 否 | S | 需新建 | VST2 readEffectString 512 缓冲 `out.assign(buf)` 无界（vst2_metadata.cpp:133-141、vst2_instance.cpp:944-952）；VST3 classInfoW char16 定长数组无界读（vst3_metadata.cpp:136-157）；CLAP get_factory/get_plugin_descriptor/gui->create 不判空 |
| PLG-50 | 确认 | 中 | 是 | M | 需新建 | CLAP/VST3 process 报错只写实例 m_bypassed（clap_instance.cpp:520-524；vst3_instance.cpp:1679-1683），manager isBypassedSlot 不知情，UI/管理器状态脱节；VST2 SEH 吞错不置旁路、每块重复异常（vst2_instance.cpp:569-582） |
| PLG-51 | 确认 | 中 | 否 | S | 需新建 | VST2 unload 无 abandoned 首行守卫，先 closeEditor 向挂死泵投任务、末尾 release 目录（vst2_instance.cpp:396-443）；activate 泵未就绪（未投递）也置 abandoned 永久隔离，超时后 m_active 残留 true（:446-487） |
| PLG-52 | 确认 | 低 | 否 | S | 需新建 | isPlugInterfaceSupported 对一切 IID 返 true（vst3_instance.cpp:226-228）；restartComponent 只处理 kLatencyChanged 且裸写 m_meta.latency 与 RT 读竞态（:790-795），合并为低 |
| PLG-53 | 确认 | 低 | 否 | S | 需新建 | `win32_util.cpp:24,62` 两处 `::tolower` 直传 signed char，非 ASCII 字节为负值属 UB，实际危害限路径判读 |
| PLG-54 | 确认 | 中 | 否 | M | 需新建 | `plugin_paths.cpp:21-51` 全 ANSI API+固定缓冲，含非 ANSI 字符的 `%LOCALAPPDATA%` 等搜索目录会被腐蚀/丢弃，属特定用户运行时错误，升中 |
| PLG-55 | 确认 | 中 | 是 | M | 需新建 | `preset_io.h:17-19,44-63` 固定 `.tmp` 名同目标并发互踩、符号链接可预占写穿、无 fsync，预设可损坏，升中；耐久口径需裁定 |
| PLG-56 | 确认 | 低 | 否 | S | 无 | `plugin_gui_win32.cpp:137-150` 注册失败也入已注册集永不重试；`:11-36` 死窗口过程 WM_DESTROY 发 WM_QUIT 且无调用方；ResizeDirectChildren 拉满全部子窗口 |
| PLG-57 | 确认 | 低 | 是 | M | 需新建 | `win32_util.cpp:89,140-145` ARM64 与未知均判 64、`peIs64Bit` 未知回 true，`:161-168` RVA span 可溢出、版本串不按长度截断；ARM64 是否支持缺证据、需裁定，其余属实 |
| PLG-58 | 确认 | 低 | 否 | S | 需新建 | `plugin_ipc_protocol.h:27,80-85` Op 为 uint32 而 header.op 为 uint16 且客户端不验 requestId，`plugin_host_client.cpp:632-637` 超限扫描表静默回 `[]` |
| PLG-59 | 确认 | 低 | 否 | M | 需新建 | getBypass 负 status 读成 true（自家宿主只回 0/1 故不可达）、进度两次 RPC 可不一致、AssignProcessToJobObject 不查返回值，shutdown 默认超时 60s |
| PLG-60 | 确认 | 低 | 是 | S | 需新建 | `plugin_module.cpp:32-46` abandon 仅登记不 AddRef、`module_close` 不查名单，铁律靠调用方纪律；是否下沉强制需裁定 |
| PLG-61 | 确认 | 低 | 是 | S | 无 | `module_pump.h:232-248` 泵任务、宿主 queryMetadataGuarded、VST2 dispatcher 均有 SEH，与「SEH 仅 process 与 load/activate」字面不一致，属表述裁定 |
| PLG-62 | 确认 | 低 | 否 | M | 需新建 | `plugin_scanner.cpp:299-318` fromRemoteInfo 不设 hasEditor/binaryPlatform（默认 hasEditor=true）、format 无校验强转，seed 同样丢字段 |
| PLG-63 | 确认 | 中 | 否 | S | 需新建 | `plugin_host_manager.cpp:613-615` inRms 等 float 直流式输出，NaN/Inf 产出非法 JSON 使整段状态解析失败；`plugin_json.cpp:10-30` escape 不处理无效 UTF-8，升中 |
| PLG-64 | 确认 | 低 | 否 | S | 无 | `plugin_driver_registry.cpp:35-71` find 返回裸指针、unregister 立即析构，全仓无生产注销调用方，属潜伏 UAF 面 |
| PLG-65 | 确认 | 低 | 否 | S | 需新建 | 钳 channels 到 8 后仍按钳后值算交错步长（plugin_chain_component.cpp:83-85 等三处），当前上限 8 下不可达，防御性陷阱 |
| PLG-66 | 确认 | 低 | 否 | S | 需新建 | `plugin_host_manager.cpp:1008` 立体声分组 `base+1<channels` 使奇数声道末通道永不进插件，引擎声道集 {2,4,6,8} 下不可达 |
| PLG-67 | 确认 | 中 | 否 | S | 需新建 | `plugin_scanner.cpp:380-415` 单项 `is_directory()` 抛错被外层 catch 吞掉，整棵搜索目录剩余候选全丢且无提示，属运行时错误，升中 |
| PLG-68 | 确认 | 中 | 否 | S | 需新建 | `plugin_host_manager.cpp:1855-1870` 隔离临时文件路径仅 tempdir+PID+slot，共享 /tmp 可预置符号链接、同进程多管理器同槽互相串状态，升中 |
| PLG-69 | 确认 | 低 | 否 | S | 无 | `plugin_scanner.cpp:472` 每管理器构造覆写全局 `g_archBridgeAvailable` 且析构不复位，快扫兼容标记随最后构造者漂移 |
| PLG-70 | 确认 | 低 | 否 | M | 需新建 | `plugin_host_manager.cpp:1390-1394` 防御分支旧实例直接隔离不关编辑器，`:1704-1720` commit 成功后异常仍把 taskState 标失败并闩锁故障 |
| PLG-71 | 确认 | 中 | 否 | M | 现有可钉（engine/plugins/tests/plugin_control_async.cpp） | `plugin_scanner.cpp:575-598` 析构 join 控制/编辑器同步线程均无超时，挂死 load 任务使退出无限阻塞；停止后 submit 无守卫、taskState 恒 1，升中 |
| PLG-72 | 确认 | 低 | 否 | L | 无 | `plugin_host.h:334` 起成员全 public（含 m_slots/m_hostMutex），`module_entry_session.h:42-57` weak_ptr 表只增不删，`plugin_chain_component.h:65-66` host() 未 prepare 时空解引用 |
| PLG-73 | 确认 | 低 | 否 | S | 无 | `plugin_host_client_posix.cpp:157` unusedLegacyHostPath 无调用方，`integration/plugin_host.cpp:1-13` 文件头仍称实现 Windows 宿主、实际仅 TU 骨架 |
| PLG-74 | 确认 | 中 | 否 | S | 需新建 | `win32_compat.h:118,120` Sleep 为 no-op、GetCurrentThreadId 恒 0，而 `clap_instance.cpp:575`、`vst3_instance.cpp:1741` 旁路等待循环靠 Sleep(1) 计时，Linux 上等待实际归零、可与在途 process 并发切生命周期，升中；UTF 转换不校验非法序列亦属实 |
| PLG-75 | 误报 | 低 | 否 | S | 无 | channels=0 不可达：unpackTransportChannels 对 0 回 2，宿主再钳上限（plugin_host_main_posix.cpp:221-235）；输出环满丢弃有 outputOverflows 计数且 seq 保留，属可观测的防御丢弃 |
| PLG-76 | 确认 | 低 | 否 | S | 无 | `vst3_instance.cpp:1654-1657` process 每块 steady_clock::now()、每 512 块取系统时间，`clap_instance.cpp:423-424` 每块写 atomic thread id，与 RT 零系统调用表述冲突但危害低 |
| PLG-77 | 确认 | 低 | 是 | M | 需新建 | `vst3_instance.cpp:1626-1629` 与 `vst2_instance.cpp:1123-1140` 音乐位置恒 0 却标 valid（CLAP 侧未标 beats timeline、相对诚实），节拍同步插件相位冻结；功能优先级需裁定 |
| PLG-78 | 确认 | 低 | 否 | M | 需新建 | `vst2_metadata.cpp:208-243` bus 算完丢弃、短路致 product 恒空，位数口径 `==64` 与扫描路 `!=32` 不一致，三 driver matchesPath 不认尾随斜杠，`vst2_metadata.h:2` 注释过期 |
| PLG-79 | 确认 | 中 | 否 | M | 需新建 | `vst3_instance.cpp:2083-2160` save 只取 component getState、load 不调 controller setState，部分插件 GUI 侧状态丢失；`:1075` hasEditor 恒真为注释在案的取舍，升中 |

## 汇总计数与分布

- 总数 79：**确认 76 / 误报 2（PLG-09、PLG-75）/ 存疑 1（PLG-12，缺插件实测证据）**。
- 新定级分布（全 79 条）：**高 6 / 中 41 / 低 32**。确认条目内：高 6 / 中 41 / 低 29。
- 与原登记（高 9 / 中 43 / 低 27）差异：PLG-03、PLG-06 由高降中（崩溃被子进程包含）；PLG-09 误报（管理器分组补零中和）；PLG-10、13、16、18、29、32、35、36、37、43、52 由中降低（触发面被调用面/生产路收窄）；PLG-54、55、63、67、68、71、74、79 由低升中（实为特定条件运行时错误）；PLG-12 中→存疑低、PLG-75 低→误报。
- 需裁定（确认条目内）：是 12 条（PLG-04、14、15、18、28、34、50、55、57、60、61、77），否 64 条；另存疑 PLG-12 与误报 PLG-09 的残余亦属裁定。
- 工作量分布（确认条目）：S 46 / M 27 / L 3（L 为 PLG-02、PLG-27、PLG-72）。
- 测试接缝：现有可钉 14 条（PLG-05、07、08、11、17、18、19、21、25、26、27、31、43、71），需新建 55 条，无接缝 7 条（PLG-56、61、64、69、72、73、76）。

## 确认 + 无需裁定 + 高（5 条）

- PLG-01 Win32 泵线程启动失败时双重 stop 把挂死线程对象 delete 掉，UAF
- PLG-02 postTaskAndWait 把任务被丢弃报成成功；超时/投递失败的任务还会迟到执行（Win32/POSIX 同构）
- PLG-05 reactivateSlot 的 activate 无 SEH 守卫
- PLG-07 .fxp 的 FxCk/FPCh 魔数语义写反，真实预设恒误解析
- PLG-08 CLAP 指定 pluginId 未命中时静默加载第一个插件

## 确认 + 无需裁定 + 中（35 条）

- PLG-03 弃置名单在子宿主进程内不生效（铁律违反）
- PLG-06 VST2 深扫元数据真卸载已实例化模块，违反 module_abandon 铁律
- PLG-11 Win32 DLL 目录引用计数按插件路径而非实例，同插件多槽/元数据查询会摘掉在用目录
- PLG-17 测试假绿与测试内 UAF
- PLG-19 异步加载不下发 channelHint，>2 声道时插件按立体声激活
- PLG-20 owner 新改的 timedOut 判别有误报窗口（Win32/POSIX 同构，POSIX 另有僵尸竞态）
- PLG-21 bypassReady 可永久卡死（pending 被清而 ready 不置）
- PLG-22 异步卸载不收隔离编辑器会话
- PLG-23 扫描缓存键与 bundle 路径身份不一致 + 临时回退被固化为深扫结果
- PLG-24 PDC 延迟线历史可注入陈旧音频
- PLG-25 ensureChannelScratch 无锁且失败被忽略
- PLG-26 processSlot 用全局 channelHint 索引调用方数组，竞态下越界读
- PLG-27 长耗时持 m_hostMutex：扫描步、同步加载
- PLG-30 隔离同步并发面：关窗最终拉取可被跳过、applying 标志跨槽误伤
- PLG-31 异步任务格式竞态：prepare 读无锁 m_sampleRate，提交格式事后覆盖新格式
- PLG-33 ELF 入口解析整读最高 2 GiB 文件且多处 offset/size 运算溢出面未封
- PLG-38 元数据探针与入口会话的竞态 + VST3 ExitDll 无配对调用
- PLG-39 activate/deactivate 线程亲和不一致且在途 process 等待超时后仍强切
- PLG-40 VST3 performEdit 回灌表竞态可丢最后一笔编辑；影子冲刷不互斥
- PLG-41 VST3 单组件插件（controller 与 component 同对象）双 terminate/自连接
- PLG-42 VST3 load 忽略 initialize 返回值；未找到类时泄漏 factory 引用
- PLG-44 CLAP 宿主契约缺口：request_callback/restart 空转、is_main_thread 误报
- PLG-45 VST2 宿主回调身份串扰与 canDo 谎报
- PLG-46 预设保存侧无分配上限（插件可驱动无界分配）
- PLG-47 编辑器窗口已死时重开不做旧 teardown；失败态仍标记打开
- PLG-48 VST3 activate 总线数无上限、主总线假定 index 0、activateBus 时序存疑
- PLG-49 插件返回字符串/函数指针的无界读与空解引用（扫描路为主）
- PLG-51 VST2 unload 不先判 abandoned；activate 超时误标 abandoned 且激活态残留
- PLG-54 Win32 插件搜索路径全 ANSI + 固定缓冲截断
- PLG-63 JSON 合法性：非有限浮点与无效 UTF-8 直出
- PLG-67 枚举单点异常放弃整目录
- PLG-68 隔离临时文件可预测且跨管理器共享
- PLG-71 析构可被挂死任务无限阻塞
- PLG-74 POSIX 路径/字符串垫片语义不严（Sleep no-op 使旁路等待归零）
- PLG-79 VST3 预设不存 controller 状态；hasEditor 恒真
