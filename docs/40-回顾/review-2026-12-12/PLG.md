# PLG 分区审查登记（engine/plugins/）

- 审查基线：分支 `feature/linux`，HEAD `f40a7451`；只读审查，未修改仓库任何文件。
- 范围：`engine/plugins/` 全部手写源文件（api/、driver/、formats/（vst2/vst3/clap/lv2）、integration/、platform/、tests/ 及分区根文件），共 75 个文件、19,407 行，逐个通读。生成文件无（本分区无生成源）。
- owner 近期（`843c9c5b..HEAD`）改动本分区 5 个文件：`api/plugin_host.h`、`driver/plugin_scanner.cpp`、`platform/posix/host/plugin_host_client_posix.cpp`、`platform/win32/host/plugin_host_client.cpp`、`platform/win32/host/plugin_host_client.h`。共同改动为预检超时分类（单项超时 2500→3000ms；`queryMetadata`/`request`/`requestLocked` 新增 `bool* timedOut`；读响应失败、杀宿主前探测宿主存活；`probePluginViaHost` 据此区分 `probe-timeout`/`probe-failed`/`host-crashed`）。接缝问题见 PLG-20。
- 校准：高=会崩/数据错/安全/音频链错误/契约破坏；中=特定条件出错或明显维护陷阱；低=卫生问题。存疑条目标「存疑」并写明缺什么证据。同根因合并一条、列全部位置。



## 高

### PLG-01 [高] Win32 泵线程启动失败时双重 stop 把挂死线程对象 delete 掉，UAF
- 位置：engine/plugins/platform/win32/module_pump.h:63-70,145-175
- 类别：内存安全/并发与RT
- 证据：`start()` 失败已调用 `stop()`，超时 detach 后返回 false；`acquire` 返回 nullptr 使 shared_ptr 归零，`PumpDeleter` 再调 `stop()`，此时 `joinable()==false` 直接返回 true 并 delete 对象，而被 detach 的挂死线程仍引用 `this`。与注释声称的「按挂死泄漏」相反——实际是释放了挂死线程仍在用的对象。
- 影响：泵线程启动挂死（插件模块初始化卡住）时，进程内留下指向已释放内存的活线程，迟早 UAF 崩溃，且崩溃点与根因无关、难定位。
- 建议：记录已 detach/已放弃状态，二次 stop 仍返回 false（deleter 据此泄漏）；或 start 失败只交 deleter 处置、不预先 stop。
- 需裁定：否

### PLG-02 [高] postTaskAndWait 把任务被丢弃报成成功；超时/投递失败的任务还会迟到执行（Win32/POSIX 同构）

**【2026-12-13 复核】** 主体已由 `939d4fc7` 修复，逐点核对在位：`postTaskAndWait` 区分 ran / threw / discarded / 超时未启动（排队超时先取消、永不执行；已开跑的等它跑完再报失败，不再迟到执行）；毒化丢弃不再报成功；CLAP save/loadPreset、VST2 savePreset、VST3 getState 超时均置 abandoned。**残留 1 处（既有设计口径，本次未改）**：CLAP/VST3 的 `scheduleBypassLifecycle` 以 `(void)` 忽略任务回执——超时或泵死时既不内联重放也不置 abandoned，生命周期切换留待泵恢复。超时是否要置 abandoned，需 owner 定。

- 位置：engine/plugins/platform/win32/module_pump.h:94-114,217-225；engine/plugins/platform/posix/module_pump_posix.h（同构 packaged_task 路径）；调用方引用捕获点：formats/clap/clap_instance.cpp:127,615,878,915,973，formats/vst2/vst2_instance.cpp:346,644,683，formats/vst3/vst3_instance.cpp:881,1159,1784,2015,2080,2134
- 类别：正确性/并发与RT/内存安全
- 证据：毒化时 `m_tasks.clear()` 销毁未执行 packaged_task，future 以 broken_promise 就绪，`wait_for()==ready` 使函数返回 true——任务根本没跑却报成功；WM_QUIT 残留队列同理。超时返回 false 后任务仍在队列，之后照常执行；调用方多处 `[&]` 捕获，迟到执行可悬垂引用。`PostThreadMessageW` 失败时任务已入队，之后仍会执行。POSIX 侧 `wait_for()==ready` 后同样不取 future 异常，表面同构。格式层全部 `postTaskAndWait([&]{...})` 引用捕获栈变量（initErr/ok/filePath/data/buf/payload），超时后任务迟到执行即读写已销毁栈帧，置 abandoned 隔离实例救不了栈变量；任务抛 C++ 异常时 future 直接 ready、调用方从不 get()，CLAP/VST3 load 因 initErr 为空报成功、实例半初始化（VST2 有 ok 标志守卫相对安全）；CLAP save/loadPreset、VST2 savePreset 超时甚至不置 abandoned。
- 影响：调用方以为编辑器关闭/参数应用已完成而实际被丢弃，状态分叉；或超时后任务在捕获对象已销毁后执行，UAF。
- 建议：区分「跑完」与「被丢弃」（取 future 异常判 broken_promise 并转为 initErr）；超时/投递失败时摘除未执行任务或加取消令牌；格式层任务捕获改值捕获/shared_ptr 状态块，超时一律置 abandoned。
- 需裁定：否

### PLG-03 [高] 弃置名单在子宿主进程内不生效（铁律违反）
- 位置：engine/plugins/driver/plugin_host_manager.cpp:1443-1470,1887；engine/plugins/api/plugin_host.h:580-583
- 类别：契约一致性/内存安全
- 证据：`destroyInstance` 的名单弃置检查整段在 `#ifndef AURADSP_HOST_INPROC` 内——子宿主（HOST_INPROC 构建）里命中名单的影子实例照常走 `closeEditor/deactivate/unload/析构` 全 teardown，与 `editorQuarantinePatternsCsv` 注释「使特殊卸载在隔离进程内同口径生效」矛盾。且 `openIsolatedEditorLocked` 只转发 quarantine 名单、不转发 isolation 名单，`setEditorQuarantine` 返回值被忽略——仅 isolation 命中的插件在子宿主内无任何保护。
- 影响：Carla 类插件影子卸载在编辑器子宿主内重演已定罪的 teardown 崩溃（虽只死子进程，但正是隔离要避免的会话丢失），与铁律「卸载弃置名单跳过 teardown」直接冲突。
- 建议：名单检查移出 `#ifndef`（仅 proxy 豁免保留条件编译）；转发时把两名单并集 CSV 经既有 op 送入（不新增 IPC op、不升协议版本）；转发失败应中止隔离打开而非继续。
- 需裁定：否

### PLG-04 [高] 隔离编辑器状态推送失败 → 同步线程用影子默认状态覆盖主实例

**【2026-12-13 复核已完成】** 已由 `b7d11ed3`（fix(plugins): PLG-04 refuse isolated editor when state push fails）修复，登记册此前未回标。
- 位置：engine/plugins/driver/plugin_host_manager.cpp:1898-1915,1963-2010
- 类别：正确性（数据错）
- 证据：打开隔离会话时先 `lastAppliedState.clear()`，`savePresetSlot` 或子宿主 `loadPreset` 失败仅「降级默认状态开窗」不拦截；随后 `editorSyncStep` 拉取影子预设，字节与空的 `lastAppliedState` 必不同，于是 `loadPresetSlot` 把影子默认状态应用回主实例。
- 影响：用户已调好的插件参数被静默重置为默认，且无任何提示。
- 建议：推送失败时置「禁止回拉」标志，或直接拒绝打开隔离编辑器（符合「隔离失败不回落」口径）；首次成功推送前 sync step 不得应用。
- 需裁定：是（拒绝打开 vs 只读开窗二选一，属产品语义）

### PLG-05 [高] reactivateSlot 的 activate 无 SEH 守卫
- 位置：engine/plugins/driver/plugin_host_manager.cpp:1165-1185（对照 :199-222 loadActivateGuarded）
- 类别：内存安全/错误处理
- 证据：格式/声道变更再激活路径 `setChannelHint/activate/getLatency/busInfo` 只有 C++ `catch(...)`，Windows 下插件在 activate 内 AV 直接杀进程；加载路同类调用有 SEH 守卫。铁律允许 SEH 用于 load/activate，此处恰是 activate 却未用。
- 影响：切采样率/声道时插件崩溃带走整个 App，且故障闩锁逻辑（catch 内 latch）根本到不了。
- 建议：抽 `activateGuarded` 无对象函数镜像 loadActivateGuarded。
- 需裁定：否



### PLG-06 [高] VST2 深扫元数据真卸载已实例化模块，违反 module_abandon 铁律
- 位置：engine/plugins/formats/vst2/vst2_metadata.cpp:126-131,152,244-248
- 类别：契约一致性/内存安全
- 证据：`TempModule` 析构无条件 `platform::module_close`；此前已 `VSTPluginMain` 实例化并 `CREATE/DESTROY`。实例层（vst2_instance.cpp:427-432）明确「已实例化禁止真卸载，dlclose 毒化宿主 GLib（Carla 定罪）」，扫描路却走 `module_close`。且 dispatcher 调用无 SEH（仅 mainProc 有 C++ try），与实例层 `safeCallDispatcher` 不一致。
- 影响：深扫 Carla/DPF 类 VST2 后宿主 GLib 状态毒化、后续崩溃；扫描期插件 AV 直接带崩宿主进程。
- 建议：改 `module_abandon`；dispatcher 调用套 SEH 守卫（与实例层同口径）。
- 需裁定：否

### PLG-07 [高] .fxp 的 FxCk/FPCh 魔数语义写反，真实预设恒误解析
- 位置：engine/plugins/formats/vst2/vst2_instance.cpp:761,778-806,832
- 类别：正确性（数据错）/契约一致性
- 证据：代码把 `FxCk` 当 chunk（@56 chunkSize、@60 数据）、`FPCh` 当参数数组。VST2 `vstfxstore.h` 规范相反：`FxCk`=参数形态（prgName 后大端 float 数组，count@24）、`FPCh`=opaque chunk（size@56+chunk@60）。仓库 smoke 测试 `test/smoke/smoke_linux_plugin_host.py:691-704` 按同一错误假设自造文件，门禁证明不了规范兼容。
- 影响：真实 chunk 型 .fxp 被当参数送 `setParameter`（chunkSize 字节当 float）；真实参数型 .fxp 被当 chunk 送 `setChunk` 或被拒。预设静默错乱。
- 建议：两分支对调；参数形态用 count@24 夹取；测试改用规范布局样例。
- 需裁定：否

### PLG-08 [高] CLAP 指定 pluginId 未命中时静默加载第一个插件
- 位置：engine/plugins/formats/clap/clap_instance.cpp:153,159-169
- 类别：正确性（数据错）/契约一致性
- 证据：遍历未找到 `pluginId` 时 `targetDesc = get_plugin_descriptor(0)` 兜底，随后以其 id `create_plugin` 并报成功（VST2 有 id mismatch 报错、VST3 未找到报错，唯 CLAP 兜底）。同段 `std::string(d->id)` 在 `pluginId` 非空且描述符 `id==nullptr` 时 UB。
- 影响：会话恢复/多插件 bundle 选错插件且无任何报错，音色与预设全错位。
- 建议：指定 id 未命中直接失败；`d->id` 判空。
- 需裁定：否

### PLG-09 [高] CLAP 完全忽略 channelHint，主端口声道数与链宽不一致时音频错误
- 位置：engine/plugins/formats/clap/clap_instance.cpp:346-352,422-475,592,1200
- 类别：正确性（音频链错误）
- 证据：`m_channelHint` 只写不读（全文件两处）。`m_inChannels/m_outChannels` 直接取插件主端口声明（钳 1..8），不做 audio-ports-config 协商。链为立体声、插件主端口声明 8ch 时，`process` 检查 `inChannels[2..7]`：为空指针即整块返回不写输出（残留旧音频），数组本身若只有链宽则越界读。反之插件 2ch、链 7.1 时其余声道不写（见输出声道覆盖条）。
- 影响：环绕能力 CLAP 插件在立体声链上无声/残留声，或越界。
- 建议：activate 时按 hint 选 audio ports config；无匹配配置时以 hint 宽构造缓冲并做声道映射（缺声道喂零、多余丢弃），不得直接拿链指针数组按插件声道数索引。
- 需裁定：是（协商策略：选配置 vs 宿主映射）

## 中

### PLG-10 [中] IPC 通道无写/读截止时间：大 payload 写满缓冲或半包可永久阻塞控制线程与宿主
- 位置：engine/plugins/platform/win32/host/plugin_host_client.cpp:313-314；engine/plugins/platform/posix/host/plugin_host_main_posix.cpp（命令 readAll 无超时）
- 类别：并发与RT/错误处理
- 证据：Win32 侧阻塞 `writeAll` 无超时，宿主管道缓冲 1 MiB 而 `kMaxControlPayload=32MiB`；宿主卡住不读时，>1 MiB 的 Scan JSON、quarantine CSV 等写满缓冲后永久阻塞，并全程持 `m_mutex`，shutdown/析构/其它控制调用全堵。POSIX 宿主侧命令读取 `readAll` 无超时，客户端发半包可让宿主长期阻塞，父进程存活轮询也停摆（父死靠 PDEATHSIG 兜底）。
- 影响：宿主挂死时控制面整体假死，App 退出/卸载全堵在同一把锁上，只能强杀进程。
- 建议：写侧带截止时间，超时走既有杀宿主路径；宿主读命令带超时，超时退出或断开。
- 需裁定：否

### PLG-11 [中] Win32 DLL 目录引用计数按插件路径而非实例，同插件多槽/元数据查询会摘掉在用目录
- 位置：engine/plugins/platform/win32/win32_util.cpp:489,514-533；调用点：formats/clap/clap_instance.cpp:52,293，formats/vst2/vst2_instance.cpp:298,305-443,634,918，formats/vst2/vst2_metadata.cpp:150-247，formats/vst3/vst3_instance.cpp:809,1212,1767
- 类别：正确性/并发与RT
- 证据：同 `pluginKey` 的 setup 幂等不加引用，release 一次即摘目录；同插件两槽中一槽卸载会摘掉另一槽仍需的依赖目录，元数据查询 setup→release 也可误摘；VST2 深扫 setup+release 同样抽走已加载实例的目录。反之 CLAP/VST3 元数据探针根本不 setup，依赖同目录 DLL 的插件深扫 module_open 失败而加载却成功，扫描/加载结论不一致。`tests/test_dll_dirs.cpp` 只测不同插件共用父目录，未覆盖同路径多实例。
- 影响：同插件多槽时卸载一槽后，另一槽后续懒加载依赖 DLL 失败，表现为插件随机功能失效/崩溃。
- 建议：改为引用计数，计数归零才摘目录；CLAP/VST3 探针补 setup（计数后安全）；补同路径多实例测试。
- 需裁定：否

### PLG-12 [中] 毒化泵被新泵替换后同 DLL 出现两条 main 线程；acquire 持注册表锁启动线程

**【2026-12-13 复核】仍存疑**：abandoned 泵不复用是明示设计（`module_pump.h:44`）；挂死旧线程与新泵并发、持注册表锁启动（最长约 2 s）的实际影响需真实插件实测。取证见 `verify-doubtful-25-2026-12-13.md`。

- 位置：engine/plugins/platform/win32/module_pump.h:52-73
- 类别：并发与RT/契约一致性
- 证据：旧泵 abandoned 但仍有实例持有时新建泵并覆盖注册表，破坏「同模块单 main 线程」不变量；`start()` 最长数秒且在 `s_registryMutex` 内，阻塞所有模块 acquire。
- 影响：同一 DLL 两个实例的 GUI/消息分发落在两条线程，插件若假设单线程亲和性可崩；任一模块启动慢拖住全部模块加载。
- 建议：abandoned 泵仍有持有者时新 acquire 失败或等待；启动移出注册表锁。
- 需裁定：是（涉及毒化后新实例语义）

### PLG-13 [中] Win32 alive() 缓存从不置真且可长期陈旧；RT 路径含 try_lock 与系统调用（存疑）
- 位置：engine/plugins/platform/win32/host/plugin_host_client.cpp:139-148；engine/plugins/platform/win32/host/process_plugin_proxy.cpp:456 及 proxy 的 remoteFailed()
- 类别：并发与RT/契约一致性
- 证据：`m_aliveCache` 只在 `alive()` 拿到锁时更新，launch 成功后不置真；长 RPC 持锁时音频线程 try_lock 失败返回旧值，可能误报死亡。`alive()` 的 `WaitForSingleObject` 与 `submitChunk` 的 `SetEvent` 与「RT 零锁/零系统调用」字面冲突，代码以 F-6 设计例外自洽。存疑：`remoteFailed()` 误报后管理器是否据此旁路不在本分区证据内，缺管理器侧判读证据。
- 影响：宿主明明活着却被判死，远程槽被误旁路；或 RT 线程在锁竞争时抖动。
- 建议：launch/close 时更新原子缓存，RT 只读原子；F-6 例外正式写入铁律表述或消除。
- 需裁定：是（F-6 例外是否正式豁免铁律表述）

### PLG-14 [中] IPC 命名对象可预测且不验对端身份；SharedRegion::create 不查已存在映射（Win32/POSIX 同构）
- 位置：engine/plugins/platform/win32/host/plugin_host_client.cpp（命名仅 pid+serial、连上同名管道即发 Hello）；engine/plugins/platform/win32/host/plugin_shared_region.cpp（CreateFileMappingW 不查 ERROR_ALREADY_EXISTS）；engine/plugins/platform/posix/host/plugin_shared_region_posix.cpp（create 遇 EEXIST 直接 shm_unlink 重试、open 校验失败析构也 shm_unlink）
- 类别：安全/正确性
- 证据：Win32 映射已存在时返回既有对象，代码不查 `ERROR_ALREADY_EXISTS`，且只重写 magic/version/槽指针，不重置 `hostState/hostPid/editorOpen`；客户端不验服务端 pid。POSIX 侧 create 遇 EEXIST 直接 `shm_unlink` 后重试，open 校验失败时析构也会 `shm_unlink`，可能摘掉客户端仍在用的 rendezvous 名称。威胁模型限同用户本地进程。
- 影响：同用户进程预占同名对象可劫持/干扰插件宿主通道；残留映射的旧状态字段被当作新会话状态读。
- 建议：查 ALREADY_EXISTS 并全量初始化头部；连接后核对服务端 pid；POSIX unlink 前核对所有权/代际。
- 需裁定：是（涉及同用户威胁模型口径）

### PLG-15 [中] Win32 宿主 exe 定位有 MAX_PATH 截断、回落 exe 目录、`..` 候选问题
- 位置：engine/plugins/platform/win32/host/plugin_host_client.cpp:75-101
- 类别：平台条件/安全/正确性
- 证据：路径 ≥MAX_PATH 返回空使宿主永不可用；找不到引擎 DLL 时回落主 exe 目录，APO/audiodg 或改名 DLL 场景可能去 System32 找宿主；候选含父目录 `..`，同名 exe 会被执行。
- 影响：深路径安装下进程隔离整体失效且无明确报错；回落/`..` 候选使同名 exe 有被执行的可能。
- 建议：动态扩容取模块路径；回落策略与 DLL 搜索铁律（系统默认→App 同目录→同目录 driver）对齐，`..` 候选去留明确化。
- 需裁定：是（回落策略属行为变更）

### PLG-16 [中] 远程代理控制 RPC 失败被吞，本地状态与宿主分叉
- 位置：engine/plugins/platform/win32/host/process_plugin_proxy.cpp:520-568
- 类别：错误处理/正确性
- 证据：`setBypass`/`setChannelHint` 先改本地原子再发 RPC 且不看返回值；`loadPreset` 成功后 `getLatency` 失败返回 0，随即把总延迟覆写为纯传输延迟，PDC 长期少报。
- 影响：UI 显示已旁路/已换预设而宿主未生效；PDC 少报使链路相位对齐错误且无任何告警。
- 建议：RPC 失败置 failed 或回滚本地状态；区分 getLatency 失败与真 0，失败时保留旧延迟并闩锁。
- 需裁定：否

### PLG-17 [中] 测试假绿与测试内 UAF
- 位置：engine/plugins/tests/plugin_host_direct.cpp:175 及全文件；engine/plugins/tests/plugin_host_quarantine.cpp（场景 2）；engine/plugins/tests/plugin_chain_consistency.cpp；engine/plugins/tests/plugin_control_async.cpp
- 类别：测试缺口/内存安全
- 证据：`plugin_host_direct.cpp` 的 FAIL 只打印、插件缺失也 0 退出；`plugin_host_quarantine.cpp` 场景 2 在 `unloadPluginSlot` 已析构 `fake2` 后仍读其计数，UAF 靠内存未覆写蒙混；`plugin_chain_consistency.cpp` 硬编码 `C:\...ConvologyXT_64.vst3` 且无缺失跳过；`plugin_control_async.cpp` 未知 mode 静默跑 bypass、queue_stats 硬阈值易 flaky。
- 影响：门禁绿不代表行为对；测试内 UAF 在不同构建下可随机崩或假绿，掩盖真回归。
- 建议：失败计数决定退出码；缺失显式 SKIP；fake 计数走全局原子；未知 mode 报错退出。
- 需裁定：否

### PLG-18 [中] setupPluginDllDirectories 进程级改默认 DLL 搜索且失败也记成功
- 位置：engine/plugins/platform/win32/win32_util.cpp:480-483
- 类别：契约一致性/错误处理
- 证据：首次 setup 即 `SetDefaultDllDirectories(...|USER_DIRS)`，改变整个宿主进程后续默认 LoadLibrary 语义；返回值不查，`defaultsSet` 无条件置真，失败永不重试。
- 影响：App 内其它组件的 DLL 加载行为被插件子系统悄悄改变；设置失败时插件依赖加载持续失败且无重试、无日志线索。
- 建议：确认是否为有意安全收紧并记录；查返回值，失败不置位并记日志。
- 需裁定：是（确认是否为有意安全收紧）

### PLG-19 [中] 异步加载不下发 channelHint，>2 声道时插件按立体声激活
- 位置：engine/plugins/driver/plugin_host_manager.cpp:1240-1320（prepareInstance 全程无 setChannelHint/ensureChannelScratch）；对照同步路 :466、远程路 :391
- 类别：正确性（音频链错误）
- 证据：格式实例 `m_channelHint` 默认 2（clap/vst3 实例头已核）；`setChannelHint` 同值 no-op（:757-777），故 hint 预先为 8 时异步挂载后无人补发。
- 影响：7.1 会话异步挂载的插件以立体声总线激活，声道映射/处理错误直至下次 hint 变化。
- 建议：prepareInstance 在 load 前 `setChannelHint(m_channelHint)` 并 ensureChannelScratch，与同步路同口径。
- 需裁定：否

### PLG-20 [中] owner 新改的 timedOut 判别有误报窗口（Win32/POSIX 同构，POSIX 另有僵尸竞态）
- 位置：engine/plugins/platform/win32/host/plugin_host_client.cpp:319-356（body 分支 344-354 另缺 killHostOnTimeout，靠上层 request() 关句柄兜底）；engine/plugins/platform/posix/host/plugin_host_client_posix.cpp（读失败后 kill(pid,0) 判存活）
- 类别：错误处理/正确性
- 证据：`readAllTimeout` 对截止超时、管道破裂、宿主已死一律返回 false，事后仅以进程存活推断超时；管道破裂但宿主存活会误报 `probe-timeout`，宿主在截止后、探测前崩溃会误报崩溃。POSIX 侧已崩溃但尚未被 waitpid 回收的子进程是僵尸，`kill(pid,0)` 仍成功，可能把崩溃误报为 `probe-timeout`；文件内已有 `hostExited()` 用 `waitpid(WNOHANG)`，新代码未用它。写失败、协议头非法、ensureHost 失败等路径的 timedOut 语义亦未统一。
- 影响：误报 probe-timeout 时 Dart 侧弹框询问是否仍尝试、且不登记崩溃隔离名单，崩溃插件被反复尝试；误报崩溃时慢插件被登记隔离、用户被迫手动解除。
- 建议：read 返回三态（超时/破裂/完成）；POSIX 存活判读改用 hostExited()；各失败路径 timedOut 语义统一并注释。
- 需裁定：否

### PLG-21 [中] bypassReady 可永久卡死（pending 被清而 ready 不置）
- 位置：engine/plugins/driver/plugin_host_manager.cpp:1520-1565,1146-1195
- 类别：正确性（音频链错误）
- 证据：`processPendingBypass` 在实例不存在或 `hasActive=false`（reactivate 窗口/故障后）时清掉 `bypassSyncPending` 且不置 `bypassReady`；reactivate 成功只恢复 `hasActive`、不重新挂 pending。
- 影响：此窗口内下发的取消旁路永不生效，槽位恒判旁路（`isBypassedSlot:541`），用户只能重载插件。
- 建议：无实例/inactive 时保留 pending，或 reactivate 成功后重新置 pending+notify。
- 需裁定：否

### PLG-22 [中] 异步卸载不收隔离编辑器会话
- 位置：engine/plugins/driver/plugin_host_manager.cpp:1746-1752,1708-1713；对照同步卸载 :347-362、异步加载 :1728-1735
- 类别：正确性（生命周期）
- 证据：`submitSlotUnloadAsync` 与 runControlTask Unload 分支都不调 `closeIsolatedEditorLocked`。
- 影响：插件已卸载而影子编辑器窗口仍开着，同步线程每 400ms 对空槽 `loadPresetSlot` 失败重试，用户在影子里的编辑静默丢失。
- 建议：与 submitSlotLoadAsync 同口径，提交卸载前先收会话（或在 runControlTask 内收）。
- 需裁定：否

### PLG-23 [中] 扫描缓存键与 bundle 路径身份不一致 + 临时回退被固化为深扫结果
- 位置：engine/plugins/driver/plugin_scanner.cpp:183,193,204,435,702,714,736（quick meta 以 c.binaryPath 为 path）、:653-740（缓存按 c.binaryPath 查）、:771-785（按 m.path 存、fileStamp(m.path)）
- 类别：正确性（数据错）/性能
- 证据：①bundle 快扫条目 path=内层二进制、深扫 path=bundle 根，同一插件两种身份，种子匹配（按 path）与会话恢复对不上；②深扫 bundle 结果以 bundle 目录为键存缓存且 `fileStamp(目录)` 失败，缓存永不命中，每次重扫都重新载入模块；③深扫超时/宿主无返回时回退的 quick meta 被 `rebuildScanCacheFromResults(deep=true)` 标为深扫产出，文件不变则浅元数据永久冒充深扫。
- 影响：会话恢复找不到已扫插件、重复深扫拖慢启动；浅元数据冒充深扫使 hasEditor/参数等信息长期缺失且不自愈。
- 建议：quick meta path 统一用 `c.path`（binaryPath 另存或仅作探测输入）；缓存键统一 binaryPath；`fromQuickScan`/errorMessage 非空条目不得标 deep。
- 需裁定：否

### PLG-24 [中] PDC 延迟线历史可注入陈旧音频
- 位置：engine/plugins/driver/delay_line.h:76；engine/plugins/driver/plugin_chain_component.h:49；engine/plugins/driver/plugin_chain_component.cpp:104-118
- 类别：正确性（音频链错误）
- 证据：`process()` 在 `m_delay==0` 时直接返回不记录历史；`setPdc` 开关不置 `m_rtResetPending`；latency 变化只 `setDelay` 不复位。
- 影响：PDC 关→开、或旁路中 latency 0→>0（换预设）后，延迟线读出的是开关前/更早的陈旧样本注入链路，听感为一记旧音频回声。
- 建议：`process` 即使 delay=0 也 push；setPdc(true) 与 latency 变化时走 RT 复位通道。
- 需裁定：否

### PLG-25 [中] ensureChannelScratch 无锁且失败被忽略
- 位置：engine/plugins/driver/plugin_host_manager.cpp:1121-1142，调用点 :390,430,1203
- 类别：并发与RT/错误处理
- 证据：注释称「只在控制线程调用，代际表无需加锁」，但 `updateFormat`（调用方线程）、同步 load、链 prepare 均可并发进入，`m_scratchGenerations.push_back` 无同步；三处调用均不查返回值，分配失败时 `processSlotInterleaved` 静默直通而槽位显示 active。
- 影响：并发扩容时 vector 数据竞争；OOM 时插件假激活（显示在处理、实际直通）。
- 建议：加互斥或原子发布+锁；失败时闩锁故障/拒绝加载。
- 需裁定：否

### PLG-26 [中] processSlot 用全局 channelHint 索引调用方数组，竞态下越界读
- 位置：engine/plugins/driver/plugin_host_manager.cpp:819-895,985-1010
- 类别：内存安全/并发与RT
- 证据：`processSlot` 无声道数参数，旁路/崩溃拷贝与 NaN 清洗循环按 `chHint`（钳到 64）索引 `inChannels[ch]/outChannels[ch]`；交错路调用方只传 `inPtrs[1]`/`inPtrs[2]`。外层已查 bypassReady 后、内层复查前若 `setBypass(true)`/`setChannelHint` 落地，内层走拷贝分支按 hint=8 读 `inPtrs[2..7]` 栈外指针并 memcpy。
- 影响：小概率崩溃/内存破坏，且发生在 RT 线程，崩溃签名与根因无关。
- 建议：processSlot 增加 channels 参数并以此为界。
- 需裁定：否

### PLG-27 [中] 长耗时持 m_hostMutex：扫描步、同步加载
- 位置：engine/plugins/driver/plugin_scanner.cpp:600-610,653-740；engine/plugins/driver/plugin_host_manager.cpp:425-500
- 类别：并发与RT（维护陷阱/卡顿）
- 证据：`scanStep` 持锁做单项最长 3s 的宿主查询/进程内深扫，`scanPlugins` 持锁排空全程；同步 inproc load 持锁做 LoadLibrary+activate。期间 unload/showEditor/savePreset/再次 scan 全部阻塞（status 有 try_lock 回退，其余没有）。RT 不受影响。
- 影响：深扫期间 UI 操作（卸载/开编辑器/存预设）长时间无响应，易被误判为假死。
- 建议：扫描步锁外查询、锁内提交（候选与 cursor 需防 scanBegin 并发替换）；同步 load 改走 prepare/commit 两段。
- 需裁定：否

### PLG-28 [中] 深扫/预检借用正在承载活动槽的宿主进程（存疑）
- 位置：engine/plugins/driver/plugin_scanner.cpp:454-472,525-575,685-705
- 类别：契约一致性（隔离性）
- 证据：`m_remoteClient` 同时是 process 模式加载宿主与深扫/预检宿主；probe 注释自承超时会杀宿主。存疑：缺 client 侧证据确认 queryMetadata 是否另起进程。
- 影响：若确为同进程，一次深扫查询崩溃/超时杀掉宿主，全部活动远程槽陪葬——与「预检崩了只有宿主死」的隔离叙事不符（死的是共享宿主）。
- 建议：先核 client 侧；若同进程，扫描/预检用独立 client 实例。
- 需裁定：是（是否接受共享宿主代价）
- **【2026-12-17 已完成 T8/A】** 扫描/预检改走独立 `ensureScanClient`
  （`m_scanClient`/`m_scanClientX86`，懒创建、按位数复用、死亡重建）；扫描超时只杀扫描宿主，
  已挂槽宿主不受影响。源码契约 `smoke_plugin_scan_host_isolation` 钉住分派。残余：
  无挂起插件夹具，未做真实“超时杀扫描宿主”行为注入。

### PLG-29 [中] bundle 内二进制挑选不确定/可挑错
- 位置：engine/plugins/driver/plugin_bundle.cpp:13-17,28-41,43-80；engine/plugins/driver/plugin_bundle.h:8-10（注释仍只写 Windows 目录）
- 类别：正确性（数据错）/内存安全
- 证据：Windows 分支取目录迭代首个扩展名匹配（不排序、不查 regular file、不优先同名），Linux 分支接受任意 `.so`（辅助库可被选中，仅同名优先缓解）；`extensionEqualsCI` 对 signed char 调 `::tolower` 为 UB（非 ASCII 扩展名字节）。
- 影响：多文件 bundle 可能加载错误二进制或目录条目，表现为 load_failed/错插件，且随文件系统迭代顺序漂移、难复现。
- 建议：Windows 与 Linux 同口径（regular file+排序+同名优先）；tolower 前转 unsigned char。
- 需裁定：否

### PLG-30 [中] 隔离同步并发面：关窗最终拉取可被跳过、applying 标志跨槽误伤
- 位置：engine/plugins/driver/plugin_host_manager.cpp:1925-2010
- 类别：正确性（数据错）/并发与RT
- 证据：`closeIsolatedEditorLocked` 先置 `active=false` 再调 `editorSyncStep`，若同步线程正持 `m_editorStepMutex`，最终拉取 try_lock 失败被跳过，随即 closeEditor/unload 与在途 savePreset/loadPreset 并发同槽；`m_editorApplyingSync` 为全局布尔，A 槽同步应用期间 B 槽外部换预设的回推被误跳过，B 影子旧状态随后盖回。
- 影响：关窗前最后的编辑丢失或与卸载并发；多槽隔离编辑时状态互相覆盖。
- 建议：关窗路径等 step 锁或持锁执行最终拉取；applying 改 per-slot。
- 需裁定：否

### PLG-31 [中] 异步任务格式竞态：prepare 读无锁 m_sampleRate，提交格式事后覆盖新格式
- 位置：engine/plugins/driver/plugin_host_manager.cpp:1240-1320,1677-1695
- 类别：并发与RT（数据竞争）
- 证据：prepareInstance 锁外读 `m_sampleRate/m_maxBlockSize`（写方在 hostMutex 下）；runControlTask 在 prepare 后把 `t.sampleRate` 写回，覆盖 prepare 期间 updateFormat 写入的新格式，实例激活格式与管理器记录不一致。
- 影响：切采样率与异步加载并发时插件按旧采样率激活，音高/延迟错误直至下次格式变更。
- 建议：任务格式在 prepare 前写入并全程以任务值为准，或 prepare 接收格式参数。
- 需裁定：否

### PLG-32 [中] X11 分发持锁调用 sendXembed；deferred 回调 ABA 窗口；api().ready 只校验部分函数指针
- 位置：engine/plugins/platform/posix/plugin_gui_x11.cpp（Map/Focus 分支持 g_mutex 调 sendXembed；deferred 复验；api().ready；thread_local Display；SetTimer；CreateWindowExW 的 WM_DELETE atom；ResizeDirectChildren）
- 类别：并发与RT/内存安全
- 证据：分发已改两段式、插件回调在锁外，但 Map/Focus 分支在持 `g_mutex` 时调用 `sendXembed`，内含 XSendEvent/XFlush，与其它 Xlib 调用可能形成等待。Deferred 回调只以窗口仍在册且 userData 指针值未变复验，存在实例销毁后同地址复用、窗口 XID 复用的 ABA/UAF 理论窗口。`api().ready` 只校验 4 个函数指针，其余 X 函数指针可能为空却被直接调用。thread_local Display 从不关闭，泵线程反复创建/销毁时连接泄漏。`SetTimer` 不验窗口存在。`CreateWindowExW` 若 WM_DELETE atom intern 失败则不设协议，WM 关闭可能直接销毁窗口而不通知实例。`ResizeDirectChildren` 依赖子窗口链表推进，插件子窗口变化时有循环/漏改风险。
- 影响：编辑器窗口事件分发偶发卡死/崩溃；X 连接泄漏随编辑器开关次数累积。
- 建议：sendXembed 移出锁（快照后锁外发）；deferred 复验加代际令牌；ready 校验全部用到的指针；Display 随泵线程退出关闭。
- 需裁定：否

### PLG-33 [中] ELF 入口解析整读最高 2 GiB 文件且多处 offset/size 运算溢出面未封
- 位置：engine/plugins/platform/posix/plugin_util_posix.cpp（peHasVst2Entry 及程序头/dynamic/GNU hash 解析）
- 类别：内存安全/性能
- 证据：`peHasVst2Entry` 把最高 2 GiB 文件整读入内存，恶意/异常大文件可造成内存压力；程序头 offset、dynamic segment、GNU hash chain 等多处 offset/size 运算需逐项核对 32/64 位溢出与越界读，尤其 `phoff + i*phentsize`、`dynOff+dynSize`、chainOff 下溢、`v2o()` 返回 0 与合法 offset 0 混淆。
- 影响：扫描目录中放一个畸形大文件即可让扫描进程 OOM 或越界读崩溃；深扫在子宿主时死宿主，进程内判读时死 App。
- 建议：只读头部与所需段（mmap 或分段读）；所有 offset/size 运算做溢出与边界检查；v2o 失败用哨兵值区分。
- 需裁定：否

### PLG-34 [中] POSIX 宿主 socket 接受竞态：先 unlink 传入路径、bind 后才 chmod、只 accept 一条
- 位置：engine/plugins/platform/posix/host/plugin_host_main_posix.cpp（accept 前 unlink、bind/listen 后 chmod 0600、单次 accept）；wake semaphore sem_open(O_CREAT) 无 O_EXCL
- 类别：安全/正确性
- 证据：宿主 `accept` 前先 unlink 传入路径、bind/listen 后才 chmod 0600，存在抢先 connect、路径预占、删除既有文件/符号链接目标的竞态；只 accept 一条连接，同 uid 抢先连接可使真客户端失败。wake semaphore 用 `sem_open(O_CREAT)` 无 O_EXCL，残留计数或预创建对象会影响唤醒/清理。
- 影响：同用户进程可抢占宿主通道使隔离整体失效；残留信号量使音频唤醒计数漂移。
- 建议：路径放私有目录并以 O_EXCL 语义创建；bind 前设 umask/目录权限而非事后 chmod；accept 后核对对端凭据（SO_PEERCRED）；信号量名加随机后缀或 O_EXCL+清理。
- 需裁定：否（威胁模型口径与 PLG-14 一并裁定后按同口径修）

### PLG-35 [中] 模块 key 规范化不足：POSIX 全小写撞 key，Win32 不解 junction/8.3
- 位置：engine/plugins/platform/posix/plugin_util_posix.cpp（normalizeModuleKey 全小写）；engine/plugins/platform/win32/win32_util.h:45-55（weakly_canonical 不绝对化、不解 junction/8.3、仅 ASCII 折叠）
- 类别：正确性/平台条件
- 证据：Linux 路径全小写，大小写敏感文件系统上不同模块（如 `Foo.so` 与 `foo.so`）撞 key，进而共用泵/入口会话；Win32 同一 DLL 不同写法（junction、8.3 短名、相对路径）可得两条泵。
- 影响：两个不同插件被当同一模块，入口 init/deinit 引用计数与泵线程串话；或同一模块两条 main 线程破坏单线程不变量（同 PLG-12）。
- 建议：POSIX 不折叠大小写（或仅在大小写不敏感文件系统上折叠）；Win32 用 GetFinalPathNameByHandle 规范化。
- 需裁定：否

### PLG-36 [中] 宿主命令响应体未在宿主侧钳制到 kMaxControlPayload
- 位置：engine/plugins/integration/plugin_host_command.cpp（GetScanItem/GetAllScanned/GetStatus 直接把 JSON 放进 body；QueryMetadata 已钳 count）
- 类别：契约一致性/错误处理
- 证据：宿主侧不钳制响应体大小，客户端见超限响应判协议失败；QueryMetadata 已钳 count，但仍需核对 `512 * sizeof(RemotePluginInfo)` 与上限关系。GetBypass 的 status=0 同时表示未旁路与非法槽，靠客户端预先验槽消歧；未知 op 返回 status=0 但保持连接。
- 影响：插件库很大时 GetAllScanned 超限，整表扫描结果被客户端整单拒绝而非截断/分页。
- 建议：宿主侧超限时截断并标记或分片；status 语义消歧（非法槽用负值）。
- 需裁定：否

### PLG-37 [中] POSIX 泵自调用死等与队列无上限
- 位置：engine/plugins/platform/posix/module_pump_posix.h（postTaskAndWait/stop）
- 类别：并发与RT
- 证据：`postTaskAndWait` 若从泵线程自身调用会等到超时；`stop()` 若由泵线程触发的 deleter 调用会自等、detach 并泄漏；任务队列无上限，投递方失控时内存无界增长。
- 影响：插件回调里触发的同步操作卡满超时时长；队列积压时编辑器响应迟滞且内存涨。
- 建议：泵线程内调用直接内联执行或立即返回失败；队列设上限并对超限投递报错。
- 需裁定：否



### PLG-38 [中] 元数据探针与入口会话的竞态 + VST3 ExitDll 无配对调用
- 位置：engine/plugins/formats/clap/clap_metadata.cpp:129-154；engine/plugins/formats/vst3/vst3_metadata.cpp:223-283
- 类别：并发与RT/契约一致性
- 证据：`hasLiveSession` 检查后不持会话锁即自行 init/deinit（CLAP）或 InitDll/ExitDll（VST3）。深扫在 detached worker 线程执行，与同进程实例 load/unload 并发时：探针判无会话→init，实例随后 acquire 并再 init，探针 deinit 毒化存活实例工厂；或探针判有会话、实例随即归零 deinit，探针再读已毒化工厂。另 VST3 探针忽略 `initDll()` 返回值，且 InitDll 缺失/失败时仍调 `exitDll()`（无配对 exit）；异常路径跳过 ExitDll/factory release 且 `outPlugins` 已部分填充却返回 false。
- 影响：同模块后续加载全灭（正是入口会话要防的毒化），偶发难复现。
- 建议：探针 acquire 会话引用（refs+1）期间只读、释放时按归零规则 deinit；Init/Exit 严格配对并查返回值；异常时回滚 `outPlugins` 新增项。
- 需裁定：否

### PLG-39 [中] activate/deactivate 线程亲和不一致且在途 process 等待超时后仍强切（存疑）
- 位置：engine/plugins/formats/clap/clap_instance.cpp:298-411,569-590；engine/plugins/formats/vst3/vst3_instance.cpp:1216-1448,1735-1755；engine/plugins/formats/vst2/vst2_instance.cpp:396-504,452
- 类别：并发与RT/契约一致性
- 证据：CLAP/VST3 首次 activate/deactivate 在调用线程直调插件（CLAP 还重建全部总线 vector），旁路切换却走泵线程——同一插件生命周期调用落在两条线程。旁路 `applyBypassLifecycle` 等在途 process 上限 2s，超时后照样 deactivate/setActive，与注释「等退出再切」矛盾。VST2 deactivate/unload/activate 根本不等 `m_inProcess`，`ensureScratch` 还可能在音频线程读 scratch 时 resize。存疑：缺 manager 在 activate/unload 前是否已停链的证据，unload 有 inFlight 握手，activate 路径未核实。
- 影响：与 process 并发的生命周期调用可致插件内部竞态崩溃/撕裂块。
- 建议：activate/deactivate 统一泵线程；等待超时应放弃切换并保持直通，而非强切；VST2 补在途等待。先补 manager 时序证据定级。
- 需裁定：否

### PLG-40 [中] VST3 performEdit 回灌表竞态可丢最后一笔编辑；影子冲刷不互斥
- 位置：engine/plugins/formats/vst3/vst3_instance.cpp:1454-1544
- 类别：契约一致性/并发与RT
- 证据：`drainGuiEdits` 二次验 seq 后 `add()` 再清 key，清 key 前窗口内同 id 新编辑落槽会被一并清掉，且 writer 置的 `m_guiEditsPending=true` 可被 drain 末尾的 `store(false)` 覆盖——手势最后一笔值丢失。`flushGuiEditsIfIdle` 以「>250ms 未驱动」代替互斥，音频流恢复瞬间可与真 process 并发调同一实例 process；旁路/未激活时 process 直通不 drain，`savePreset` 存的仍是旧状态。
- 影响：旋钮终值偶发不生效、影子回同步听感不变（正是 2026-12-09 修的那类问题残留窗口）。
- 建议：清槽改 CAS/seq 复验后清除，pending 用 exchange 语义；冲刷与 process 共用在途标志互斥；旁路时也 drain 或直接冲刷。
- 需裁定：否

### PLG-41 [中] VST3 单组件插件（controller 与 component 同对象）双 terminate/自连接
- 位置：engine/plugins/formats/vst3/vst3_instance.cpp:965-1010,1159-1192
- 类别：正确性（生命周期）
- 证据：`queryInterface(IEditController)` 在 component 上成功时 controller 与 component 为同一对象；load 仍对 compCP/ctrlCP（同一对象）双向 `connect` 自身，unload 双 `disconnect`、`terminate` 两次（controller 一次、component 一次）。引用计数平衡，但 terminate 双调对单组件插件是未定义行为。
- 影响：单组件 VST3 卸载时断言/崩溃。
- 建议：记录 `controllerIsComponent`，同对象时跳过连接与第二次 terminate。
- 需裁定：否

### PLG-42 [中] VST3 load 忽略 initialize 返回值；未找到类时泄漏 factory 引用
- 位置：engine/plugins/formats/vst3/vst3_instance.cpp:923,943,982
- 类别：错误处理
- 证据：`m_component->initialize` 与分离 controller 的 `initialize` 返回值不判（后者存了 `initRes` 只打日志），初始化失败仍继续建链报成功。`!found` 分支 `m_factory=nullptr` 未 `release()`，外层清理因指针已空跳过——factory 引用泄漏，随后 entry session 归零调 ExitDll 时 factory 对象仍存活。
- 影响：坏插件假成功；失败加载泄漏且 ExitDll 时序风险。
- 建议：initialize 失败走清理路径；`!found` 前先 release factory。
- 需裁定：否

### PLG-43 [中] 输出声道覆盖不全 + numFrames 超 maxBlock 无门（CLAP/VST3）
- 位置：engine/plugins/formats/clap/clap_instance.cpp:422-527；engine/plugins/formats/vst3/vst3_instance.cpp:1546-1687；engine/plugins/formats/vst2/vst2_instance.cpp:584-606
- 类别：正确性（音频链错误）/内存安全
- 证据：插件输出声道 < 链宽时（立体声插件进 7.1 链），超出部分三格式都不写（VST2 仅 mono 铺满，stereo 进多声道同样残留），下游拿到上一块残留音频。CLAP/VST3 process 不查 `numFrames > m_maxBlockSize`，aux 缓冲按 maxBlock 分配却把更大帧数告诉插件（VST2 有硬门直通，vst2_instance.cpp:529-533，可作对照）。mono 铺右声道无条件读 `outChannels[1]`，链宽为 1 或影子冲刷构造的 1 元指针数组时越界读。
- 影响：多声道链残留声、超块时插件越界写 aux 缓冲。
- 建议：process 入口统一：超块直通或分块；未覆盖输出声道清零或直通；mono 铺展以 hint 宽为界。
- 需裁定：是（未覆盖声道清零 vs 直通的语义）

### PLG-44 [中] CLAP 宿主契约缺口：request_callback/restart 空转、is_main_thread 误报
- 位置：engine/plugins/formats/clap/clap_instance.cpp:1024-1026,1148-1150,720-748,1036-1070
- 类别：契约一致性
- 证据：`request_callback` 为空且从不调 `plugin->on_main_thread`（CLAP 规范要求宿主尽快回调），依赖它的插件参数/GUI 更新停滞；`request_restart` 空转，延迟/端口变更请求被吞。`hostThreadCheckIsMain` 对一切非音频线程返回 true（`m_mainThreadId` 只写不读），插件在控制线程自认主线程做 GUI 操作与泵线程竞态。编辑器重开时已注册定时器一律以 20ms 重挂，丢失插件注册的 period；`SetTimer` 失败仍报注册成功。
- 影响：部分 CLAP 插件 GUI 不刷新/参数不生效、线程亲和误判。
- 建议：request_callback 投递泵任务调 on_main_thread；is_main_thread 比对泵线程 id；定时器保存 period。
- 需裁定：否

### PLG-45 [中] VST2 宿主回调身份串扰与 canDo 谎报
- 位置：engine/plugins/formats/vst2/vst2_instance.cpp:94-97,346-363,1165-1217；engine/plugins/formats/vst2/vst2_metadata.cpp:115-118
- 类别：契约一致性/并发与RT
- 证据：构造期回调靠全局原子 `s_latestConstructing` 兜底，两模块并发 load 时后者覆盖、任一完成又无条件清零，插件后台线程回调可落到另一实例（采样率/目录/编辑器窗口串扰）。`hostCallback` 在宿主写入前就读 `effect->_unknown_00`，插件未清零该保留字段时是野指针。canDo 谎报 `sendVstEvents/receiveVstMidiEvent/acceptIOChanges` 等，实际 process 不送事件、`IO_MODIFIED` 只更新延迟不重建总线。扫描路 `GET_EFFECT_DIRECTORY` 把 1 当 `char*` 返回（实例层已按规范返回指针，扫描路未同步），插件解引用地址 1 即崩。
- 影响：并发加载串扰、乐器类插件等不到 MIDI、IO 变更后总线信息过期、扫描崩溃。
- 建议：构造期身份改 per-module 泵线程 thread_local 并核对 effect；canDo 只报真支持；扫描路目录回调与实例层对齐。
- 需裁定：否

### PLG-46 [中] 预设保存侧无分配上限（插件可驱动无界分配）
- 位置：engine/plugins/formats/vst2/vst2_instance.cpp:683-714；engine/plugins/formats/vst3/vst3_instance.cpp:53-113,2075-2105
- 类别：内存安全/错误处理
- 证据：VST2 `getChunk` 返回的 size 不设顶直接 `payload.assign(chunk, chunk+size)`，插件谎报大 size 即 OOM/越界读（SEH 只护 dispatch 本身）。VST3 `Vst3MemoryStream::write` 按 `m_pos+numBytes` 无界 resize，`seek` 允许跳到任意大位置后写一字节触发天文分配抛异常穿插件边界；savePreset 全量拷贝无 256MiB 顶（load 侧有）。
- 影响：坏插件保存预设时宿主 OOM/崩溃。
- 建议：两侧统一 256MiB 硬顶，超限报错。
- 需裁定：否

### PLG-47 [中] 编辑器窗口已死时重开不做旧 teardown；失败态仍标记打开
- 位置：engine/plugins/formats/clap/clap_instance.cpp:601,708-748；engine/plugins/formats/vst2/vst2_instance.cpp:635,1044；engine/plugins/formats/vst3/vst3_instance.cpp:1768,1860-1900
- 类别：正确性（编辑器生命周期）
- 证据：三格式 showEditor 仅在 `IsWindow` 时复用，窗口已死但 `m_editorOpen/guiCreated/m_view` 残留时直接再 create/open/attached，旧 GUI/view 未 destroy/removed（VST3 `m_view` 被覆盖泄漏）。CLAP `set_parent` 失败仍置 editorOpen 并挂定时器、返回 false，后续 showEditor 只置顶死窗口永不重试；VST2 `EDITOR_OPEN` 返回值不查；VST3 attached 失败路径不清除 `m_hostApp.m_runLoop/m_plugFrame.m_hwnd`。
- 影响：编辑器打不开只能卸载重载；插件 GUI 对象泄漏/双开。
- 建议：重开前若旧状态残留先走 closeEditorOnPumpThread 收尾；失败路径回滚全部状态位。
- 需裁定：否

### PLG-48 [中] VST3 activate 总线数无上限、主总线假定 index 0、activateBus 时序存疑
- 位置：engine/plugins/formats/vst3/vst3_instance.cpp:1223-1326
- 类别：内存安全/契约一致性
- 证据：`getBusCount` 返回值不设顶直接按其分配多组 vector（CLAP 钳 32），插件谎报大值即 bad_alloc 穿 activate。主总线假定 index 0，不查 `BusInfo.busType==kMain`（CLAP 查 IS_MAIN 标志）。`activateBus` 在 `setActive(true)` 之后调用，与 Steinberg 推荐顺序（先 activateBus 后 setActive）相反——存疑：缺插件实测证据表明现序被拒，`r!=kResultOk` 时主总线被标 inactive、process 送 0 声道。`numOutBusses<=0` 强行改 1，虚构输出总线。
- 影响：坏插件 activate 崩溃；主/辅总线错位；个别插件无输入。
- 建议：总线数钳上限（如 32）；按 busType 选主总线；activateBus 提前并核实顺序。
- 需裁定：否（activateBus 顺序需实测证据）

### PLG-49 [中] 插件返回字符串/函数指针的无界读与空解引用（扫描路为主）
- 位置：engine/plugins/formats/vst2/vst2_metadata.cpp:133-141；engine/plugins/formats/vst2/vst2_instance.cpp:944-952；engine/plugins/formats/vst3/vst3_metadata.cpp:136-157；engine/plugins/formats/clap/clap_metadata.cpp:133-137；engine/plugins/formats/clap/clap_instance.cpp:642
- 类别：内存安全
- 证据：VST2 `readEffectString` 512 字节缓冲后 `out.assign(buf)`，插件填满不写 NUL 即越界读。VST3 `classInfoW` 的 char16 定长数组直接 `wideToUtf8/char16ToUtf8` 读到 NUL 为止，boundedField 只护了 char8 字段。CLAP 探针不查 `entry->get_factory/factory->get_plugin_descriptor` 空指针；实例层 `gui->create` 不查空（其余 gui 指针都查了）。
- 影响：畸形/损坏插件在扫描或开编辑器时崩宿主。
- 建议：字符串一律按数组上限截断拷贝；函数指针逐一判空。
- 需裁定：否

### PLG-50 [中] process 报错后的旁路状态与 UI/管理器脱节；VST2 反复 SEH
- 位置：engine/plugins/formats/clap/clap_instance.cpp:520-524；engine/plugins/formats/vst3/vst3_instance.cpp:1679-1683；engine/plugins/formats/vst2/vst2_instance.cpp:569-582
- 类别：契约一致性/正确性
- 证据：CLAP/VST3 process 报错只写实例内 `m_bypassed=true`，管理器/UI 的旁路态不知情；用户切旁路再取消时 `applyBypassLifecycle` 因 lifecycle 态未变早返回、仅清请求态，报错插件被直接恢复。VST2 process SEH 吞错后不置任何旁路，每块重复触发异常（RT 抖动）且输出为半成品。
- 影响：界面显示未旁路但实际直通；恢复路径绕过生命周期重建。
- 建议：报错经统一故障闩锁上报管理器（与 processSlotGuarded 的 fault 口径对齐），实例内不再私设旁路态。
- 需裁定：是（故障闩锁归属）

### PLG-51 [中] VST2 unload 不先判 abandoned；activate 超时误标 abandoned 且激活态残留
- 位置：engine/plugins/formats/vst2/vst2_instance.cpp:396-443,446-487
- 类别：正确性（生命周期）/契约一致性
- 证据：CLAP/VST3 unload 首行 abandoned 守卫跳过全部 teardown，VST2 先 `closeEditor()` 向已挂死泵再投任务（多等 3s 且任务捕获 this 后续执行），末尾还 `releasePluginDllDirectories`。activate 中泵未就绪（任务根本没投递）也置 `m_threadAbandoned=true` 永久隔离；wasActive 时任务超时在停用序列中途，`m_active` 仍为 true，process 继续调已 suspend 的插件。
- 影响：隔离语义不一致；误隔离可恢复实例；挂起态被 process。
- 建议：unload 首行 abandoned 守卫与另两格式对齐；区分「未投递」与「投递超时」；超时后清 `m_active`。
- 需裁定：否

### PLG-52 [中] VST3 宿主接口谎报与 restartComponent 只处理延迟
- 位置：engine/plugins/formats/vst3/vst3_instance.cpp:226-228,790-795
- 类别：契约一致性/并发与RT
- 证据：`isPlugInterfaceSupported` 对一切 IID 返回 true，插件据此假设宿主支持某接口后 QI 失败或走未实现路径。`restartComponent` 只处理 `kLatencyChanged`（且在 GUI 线程裸写 `m_meta.latency` 与 RT 读竞态），`kIoChanged/kParamValuesChanged` 被吞。
- 影响：插件走错宿主能力分支；IO/参数变更后宿主状态过期。
- 建议：只报真支持的接口；restart 标志逐项处理或明确拒绝，latency 改原子。
- 需裁定：否

## 低

### PLG-53 [低] ::tolower 传 signed char 为 UB
- 位置：engine/plugins/platform/win32/win32_util.cpp:24,62（bundle 侧同类问题见 PLG-29）
- 类别：内存安全
- 证据：非 ASCII 路径字节以 signed char 传入 `::tolower`，负值（除 EOF）为未定义行为。
- 影响：含非 ASCII 字符的插件路径判读可能崩或误判。
- 建议：转 unsigned char 后再调。
- 需裁定：否

### PLG-54 [低] Win32 插件搜索路径全 ANSI + 固定缓冲截断
- 位置：engine/plugins/platform/win32/plugin_paths.cpp（envValue/readVst2RegistryPath，MAX_PATH*2 缓冲）
- 类别：平台条件/正确性
- 证据：非 ANSI 代码页字符路径会被腐蚀或整条丢弃，`ExpandEnvironmentStringsA` 截断不查。
- 影响：中文用户名/路径下插件搜索目录静默丢失。
- 建议：改 W API 后转 UTF-8；截断时报错而非静默。
- 需裁定：否

### PLG-55 [低] 预设原子写有固定 .tmp 名、无 fsync、符号链接可预占
- 位置：engine/plugins/platform/preset_io.h:15-63
- 类别：正确性/安全
- 证据：同目标并发保存互相踩 tmp；tmp 被预置为符号链接时截断写穿目标；无文件/目录 fsync，断电耐久只成立一半；rename 瞬时失败删 tmp 可丢保存数据。
- 影响：并发存预设互相损坏；断电后预设文件可能为空/旧版。
- 建议：tmp 名加随机后缀并 O_EXCL 创建；写后 fsync 文件、rename 后 fsync 目录（耐久口径待裁定）。
- 需裁定：是（涉及耐久口径）

### PLG-56 [低] Win32 编辑器窗口类注册失败被缓存；死代码窗口过程会 PostQuitMessage
- 位置：engine/plugins/platform/win32/plugin_gui_win32.cpp:23-36,137-150
- 类别：死代码与冗余/错误处理
- 证据：非「已存在」的 RegisterClassExW 失败也插入已注册集合永不重试；hInstance 取 exe 而非 DLL；`EnsureWindowClassRegistered/PluginWindowProc` 无调用方，其 WM_DESTROY 发 WM_QUIT，是陷阱；`ResizeDirectChildren` 把全部直接子窗口拉满客户区，多子窗口会互相覆盖。
- 影响：一次注册失败后编辑器窗口永久打不开；死代码被误接线时会杀消息循环。
- 建议：仅成功/已存在才缓存；删死代码或明确标注；ResizeDirectChildren 只动主子窗口。
- 需裁定：否

### PLG-57 [低] Win32 位数/PE 判读边角（ARM64 项存疑）
**【2026-12-28 复核＋清理：位数路由早已走 `pluginBinaryBitness` 三态（未知＝0，`smoke_plugin_bitness_truth` 钉住），`peIs64Bit` 全仓零调用方——它的「未知回 true」不进任何决策，已连 POSIX 对应物一并删除（Win32／POSIX 各一处实现与声明）。其余各项（`peHasVst2Entry` 的可选头跨度、版本串按长度字段截断）不在待处理列表这一行的范围里，本次未动。ARM64 判 64 位后的路由属支持口径裁定，见待处理列表 §1.2】**
- 位置：engine/plugins/platform/win32/plugin_util_win32.cpp（peIs64Bit/peHasVst2Entry/版本字符串）
- 类别：平台条件/内存安全
- 证据：ARM64 判 64 后可能路由到 x64 宿主（ARM64 是否支持缺证据，存疑）；`peIs64Bit` 未知回 true；`peHasVst2Entry` 不验 `SizeOfOptionalHeader`、RVA span 可溢出；版本字符串不尊重长度字段，畸形资源可越界读；产品版本不走 Translation 表。
- 影响：畸形 PE 使判读越界读；未知位数默认 64 使 32 位插件被送错宿主。
- 建议：未知回「未知」而非 true；补 SizeOfOptionalHeader 与 span 溢出检查；版本字符串按长度字段截断。
- 需裁定：是（仅 ARM64 支持口径；其余否）

### PLG-58 [低] IPC 协议层维护陷阱
- 位置：engine/plugins/platform/host/plugin_ipc_protocol.h；engine/plugins/platform/win32/host/plugin_host_client.cpp（getAllScannedJson）
- 类别：契约一致性/死代码与冗余
- 证据：`Op` 为 uint32 而 `MsgHeader.op` 为 uint16，未来 op>65535 静默截断；客户端不校验响应 requestId；改 `kMaxSlots/kBusChannels` 即改 SharedAudio 布局但无版本联动提醒；`Writer::str` 长度截断为 u32；`getAllScannedJson` 超 32 MiB 静默回 `[]`。
- 影响：协议演进时静默错位；超大扫描表被当作空表，UI 显示无插件。
- 建议：op 类型统一或加 static_assert；校验 requestId；布局常量变更处加版本联动注释/assert；超限回错误而非空表。
- 需裁定：否

### PLG-59 [低] Win32 客户端杂项状态语义含糊
- 位置：engine/plugins/platform/win32/host/plugin_host_client.cpp（getBypass/scanProcessed/scanTotal/queryMetadata/shutdown/ConnectNamedPipe/AssignProcessToJobObject）
- 类别：错误处理/契约一致性
- 证据：`getBypass` 可能把负 status 读成 true（存疑）；`scanProcessed/scanTotal` 两次独立 RPC，配对读数可不一致；`queryMetadata` count=0 判失败、尾随多余字节放行；`shutdown()` 持锁最长等 60s；宿主 `ConnectNamedPipe` 无父进程死亡检测，`AssignProcessToJobObject` 返回值未查，极端情况下宿主成孤儿。
- 影响：状态读数偶发不一致；退出路径最长卡 60s；孤儿宿主残留占资源。
- 建议：status 负值判失败；进度改单次 RPC 返回配对值；shutdown 缩短等待并查 job 赋值返回值。
- 需裁定：否

### PLG-60 [低] module_abandon 只是登记、无强制力
**【2026-12-28 复核：`module_close` 不查登记表是有意的——同一映像之后被元数据扫描再次 LoadLibrary／dlopen 时引用计数 +1，那次扫描结束必须照常 close 还回自己这一份；close 见登记句柄就拒绝会让每次扫描多留一份引用。纪律本身新增 `test/smoke/smoke_module_abandon_contract.py` 钉成可机检契约（VST2 实例层零 module_close、扫描只在未实例化分支 close、各平台 abandon 体内无 dlclose／FreeLibrary）。是否改成 port 层强制属裁定，见待处理列表 §1.2。另：本条「位置」写的 `plugins/platform/plugin_module.cpp`不存在，Win32 实现在 `plugins/platform/win32/plugin_module.cpp`】**
- 位置：engine/plugins/platform/plugin_module.cpp:32-46
- 类别：契约一致性
- 证据：不 AddRef，`module_close` 不查弃置名单；「已实例化 VST2 永不真卸载」靠调用方纪律，任一路径对同一引用再 close 即真卸载。静态登记表注释称泄漏实为普通 static，退出时析构。
- 影响：未来新增调用方漏用 abandon 即重演 dlclose 毒化，且无任何断言拦截。
- 建议：把铁律下沉到 port 层强制（close 查名单并拒绝/转 abandon）。
- 需裁定：是（是否下沉强制）

### PLG-61 [低] 泵 SEH 覆盖面与铁律表述不一致（存疑）
**【2026-12-28 复核已完成：活文档里没有「SEH 仅 process 与 load/activate」的表述，窄口径只存在于本审查的转述，无需改铁律。为防维护者按窄口径删守卫，已把全部守卫点（逐槽 process、load/activate/reactivate、泵任务、深扫元数据、VST2 实例与元数据、VST3 连接点与编辑器 teardown、CLAP 编辑器 teardown）登记到 `engine/AGENT.md` §5，并约定新增守卫须补表】**

- 位置：engine/plugins/platform/win32/module_pump.h:232-248；宿主 queryMetadataGuarded；formats/vst2/vst2_instance.cpp:109-158,924（dispatcher/get/setParameter 全 opcode SEH）；formats/clap/clap_instance.cpp（gui hide/destroy SEH）；formats/vst3/vst3_instance.cpp（detachView SEH）
- 类别：契约一致性
- 证据：铁律称 SEH 仅 process 与 load/activate，但泵任务和元数据查询均有 SEH 守卫；设计理由是毒化隔离/编辑器 teardown 实测需要，但与铁律字面不一致。
- 影响：后续维护者按铁律删守卫会打开崩溃面，或按现状扩守卫掩盖真故障。
- 建议：更新铁律表述承认泵/元数据守卫，或收窄守卫并说明。
- 需裁定：是

### PLG-62 [低] 元数据字段跨 IPC/种子丢失
- 位置：engine/plugins/driver/plugin_scanner.cpp:299-318；engine/plugins/api/plugin_metadata_util.h:19-35
- 类别：契约一致性
- 证据：fromRemoteInfo 不设 hasEditor/binaryPlatform/fromQuickScan（RemotePluginInfo 无此字段，宿主深扫的 hasEditor=false 到引擎变 true）；seed 不搬 binaryPlatform/hasEditor；format 由 IPC uint32 无校验强转。
- 影响：无编辑器插件被显示为有编辑器，打开时才失败；种子恢复后平台标记丢失。
- 建议：IPC 尾部追加字段（不升协议版本）；format 强转前校验范围。
- 需裁定：否

### PLG-63 [低] JSON 合法性：非有限浮点与无效 UTF-8 直出
- 位置：engine/plugins/driver/plugin_host_manager.cpp:596-620；engine/plugins/driver/plugin_json.cpp:10-30
- 类别：正确性/契约一致性
- 证据：状态 JSON 直接流式输出 float，inRms 为 NaN/Inf 时产出 `nan/inf` 非法 JSON；escape 不处理无效 UTF-8 字节，插件自报字符串含 Latin-1 字节时 Dart jsonDecode 失败。
- 影响：电平异常或插件名含非 UTF-8 时整段状态/扫描 JSON 解析失败，UI 空白。
- 建议：非有限值钳 0；非法字节替换为 U+FFFD。
- 需裁定：否

### PLG-64 [低] 注册表驱动指针生命周期
- 位置：engine/plugins/driver/plugin_driver_registry.cpp:35-71；engine/plugins/api/plugin_format_driver.h:37-44
- 类别：并发与RT/契约一致性
- 证据：find 返回裸指针，unregister 立即析构，与在途 queryMetadata/createInstance 并发即 UAF；接口未声明驱动方法线程安全。现仅测试用 unregister。
- 影响：若未来生产路径注销驱动，与在途调用并发即崩。
- 建议：shared_ptr 或注明仅静态期注销；接口注明线程安全要求。
- 需裁定：否

### PLG-65 [低] channels>8 钳制改步长
- 位置：engine/plugins/driver/plugin_chain_component.cpp:83-85；engine/plugins/driver/plugin_host_manager.cpp:859-861；engine/plugins/driver/delay_line.h:58,74
- 类别：正确性
- 证据：把 channels 钳到 8 后仍按钳后值算交错步长，>8 声道输入会被错位读写而非直通。当前总线上限 8 不可达，属防御性陷阱。
- 影响：未来扩声道上限时静默错位处理。
- 建议：超限直接 return（直通）并 assert。
- 需裁定：否

### PLG-66 [低] 奇数声道末通道不处理
- 位置：engine/plugins/driver/plugin_host_manager.cpp:994-1010
- 类别：正确性
- 证据：立体声插件分组 `base+1<channels`，3/5/7 声道时末通道永不进插件。引擎声道集 {2,4,6,8} 下不可达。
- 影响：未来引入奇数声道布局时末通道静默旁路。
- 建议：末通道单声道处理或明确注释不可达并 assert。
- 需裁定：否

### PLG-67 [低] 枚举单点异常放弃整目录
- 位置：engine/plugins/driver/plugin_scanner.cpp:380-415
- 类别：错误处理
- 证据：`entry.is_directory()`/`fs::exists` 抛错被外层 catch 吞掉后整棵搜索目录剩余候选全部丢失。
- 影响：一个权限异常条目使整目录插件扫不到，且无提示。
- 建议：逐项 error_code 版，单项失败跳过并计数。
- 需裁定：否

### PLG-68 [低] 隔离临时文件可预测且跨管理器共享
- 位置：engine/plugins/driver/plugin_host_manager.cpp:1855-1870
- 类别：安全/正确性
- 证据：路径 = tempdir+PID+slot，Linux 共享 /tmp 下可被预置符号链接；同进程多 handle（VB 多总线）同槽共用同一文件互相串状态。
- 影响：状态文件被预置链接写穿；多总线隔离编辑互相覆盖状态。
- 建议：加随机后缀/管理器实例 id 并以 O_EXCL 创建。
- 需裁定：否

### PLG-69 [低] 全局位桥标志被各管理器覆写且析构不复位
- 位置：engine/plugins/driver/plugin_scanner.cpp:472
- 类别：正确性
- 证据：多管理器/宿主进程构造都会改 `g_archBridgeAvailable`，快扫兼容性标记随最后构造者漂移。
- 影响：32 位插件兼容性标记随构造顺序变化，扫描结果不稳定。
- 建议：标志改为进程级一次性探测或按管理器实例持有。
- 需裁定：否

### PLG-70 [低] commit 防御分支旧实例直接隔离不关编辑器；runControlTask 异常把成功标失败
- 位置：engine/plugins/driver/plugin_host_manager.cpp:1339-1395,1704-1720
- 类别：正确性/错误处理
- 证据：槽上残留旧实例时整实例泄漏且编辑器窗口/内部线程不收尾（正常流 detach 先行，不可达性高）；runControlTask 异常发生在 commit 后会把成功加载标失败并闩锁故障。
- 影响：防御分支一旦可达即泄漏窗口/线程；成功加载被误报失败。
- 建议：防御分支先关编辑器再隔离；commit 成功后异常不再改判失败。
- 需裁定：否

### PLG-71 [低] 析构可被挂死任务无限阻塞

**【2026-12-13 复核】** `d3ef202f` 修了「控制线程停止后 submit 永远报 queued」。**析构无界 join 仍在**：`plugin_scanner.cpp` 的 `~PluginHostManager` 对编辑器同步线程与控制线程各一处 `join()` 无超时，插件挂死时退出无限阻塞。修它需要「挂死即 detach 并泄漏管理器」的隔离设计（泵线程 PLG-01 的同款做法），不是小改，未动，待立项。

- 位置：engine/plugins/driver/plugin_scanner.cpp:585-598
- 类别：并发与RT/错误处理
- 证据：控制线程 join 前会先执行队列中挂死的 load 任务，编辑器同步线程 join 无超时；管理器停止后 submit 的任务 taskState 恒为 1。
- 影响：插件挂死时 App 退出无限阻塞；停止后提交的任务状态永不终结，等待方假死。
- 建议：join 带超时并走弃置路径；停止后 submit 直接置失败终态。
- 需裁定：否

### PLG-72 [低] 卫生：管理器成员 public、入口会话表只增不删、host() 空解引用
- 位置：engine/plugins/api/plugin_host.h:440-575；engine/plugins/driver/module_entry_session.h:42-57；engine/plugins/driver/plugin_chain_component.h:65-66
- 类别：死代码与冗余/契约一致性
- 证据：PluginHostManager 大量成员（含 m_slots/m_hostMutex）实际为 public，靠约定维持不变量；weak_ptr 表只增不删、存活会话 entryPoint 不同仍复用（缺格式层证据判断可达性，存疑）；host() 未 prepare 时解引用空指针。
- 影响：不变量易被新代码无意破坏；会话表随扫描次数增长。
- 建议：成员收回 private 并提供访问器；会话表定期清理过期项；host() 未 prepare 时返回空并由调用方判。
- 需裁定：否

### PLG-73 [低] POSIX 死代码与陈旧注释
- 位置：engine/plugins/platform/posix/host/plugin_host_client_posix.cpp（unusedLegacyHostPath 无调用方）；engine/plugins/integration/plugin_host.cpp（文件头仍称实现 Windows x64 VST3/CLAP 进程内宿主，实际只剩 TU 骨架）
- 类别：死代码与冗余
- 证据：unusedLegacyHostPath 无任何调用方；plugin_host.cpp 注释与现状不符，易误导维护者以为实现在此。
- 影响：维护者找错实现位置；死代码掩盖真路径。
- 建议：删死代码；注释改为骨架说明并指向真实现。
- 需裁定：否

### PLG-74 [低] POSIX 路径/字符串垫片语义不严（存疑）
- 位置：engine/plugins/platform/posix/plugin_util_posix.cpp（UTF-8↔wide 转换）；engine/plugins/platform/posix/win32_shim.h（Sleep no-op、GetCurrentThreadId 恒 0）
- 类别：平台条件/正确性
- 证据：UTF 转换不严格校验非法序列、代理项和超范围码点；`Sleep` 是 no-op，`GetCurrentThreadId` 恒 0。存疑：格式层是否依赖其语义未在本分区证据内确认。
- 影响：若格式层依赖 Sleep 做退避等待将忙等；依赖线程 id 判亲和性将误判。
- 建议：核格式层用法；Sleep 映射 nanosleep、线程 id 映射 pthread_self 哈希。
- 需裁定：否

### PLG-75 [低] POSIX 宿主音频环边角（存疑）
- 位置：engine/plugins/platform/posix/host/plugin_host_main_posix.cpp（音频环处理）
- 类别：正确性
- 证据：channels 可为 0 时仍以 frames>0 调 `processSlotInterleaved`；输出环满时丢弃输出但推进 inputRead。存疑：是否只是防御性行为需结合代理侧契约判断。
- 影响：0 声道调用可能触发格式层断言；丢弃推进使输入输出时间轴漂移。
- 建议：channels=0 直接跳过；丢弃时同步推进输出时间戳或计数告警。
- 需裁定：否

### PLG-76 [低] RT 系统调用：VST3 process 每块取时钟、CLAP 每块写 thread id
- 位置：engine/plugins/formats/vst3/vst3_instance.cpp:1635-1657；engine/plugins/formats/clap/clap_instance.cpp:423-424
- 类别：并发与RT
- 证据：process 内每块 `steady_clock::now()`、每 512 块 `GetSystemTimeAsFileTime`，与 RT 零系统调用铁律相悖（vDSO 为主，危害低）；CLAP 每块存 `atomic<thread::id>` 亦属无谓 RT 写。
- 影响：RT 路径无谓开销与铁律表述冲突。
- 建议：时间戳由链层块计数推导；thread id 只在 activate 时记录。
- 需裁定：否

### PLG-77 [低] 传输位置恒零却标 valid
- 位置：engine/plugins/formats/vst3/vst3_instance.cpp:1629；formats/clap/clap_instance.cpp（transport）；formats/vst2/vst2_instance.cpp（TimeInfo）
- 类别：契约一致性
- 证据：CLAP transport、VST2 TimeInfo、VST3 ProcessContext 的 `projectTimeMusic/barPosition` 恒 0 却标 valid，tempo 同步类插件相位冻结。
- 影响：节拍同步类插件（延迟/门限）相位永远停在小节头。
- 建议：至少推进 projectTime，或撤 valid 标志。
- 需裁定：是（功能优先级）

### PLG-78 [低] formats 卫生：死字段、位数口径不一致、过期注释、matchesPath 尾斜杠
- 位置：engine/plugins/formats/vst2/vst2_metadata.cpp:208-209,237-243；engine/plugins/formats/vst2/vst2_instance.cpp:1002-1003,1259,1274-1275；engine/plugins/formats/clap/clap_instance.cpp:1169；engine/plugins/formats/vst2/vst2_metadata.h:2；三格式 driver 的 matchesPath
- 类别：死代码与冗余/正确性
- 证据：bus 算完丢弃；短路致 product 恒空、description 丢失；m_busIn/m_busOut/m_moduleKey/m_mainThreadId 只写不读；CLAP/VST3 load 的 `is64Bit=(binBitness==64)` 与扫描路 `!=32` 口径不一致，未知位数加载成功却标 32 位；vst2_metadata.h「只在 Windows 编译」注释已过期（Linux .so 在用）；三 driver `matchesPath` 对尾随斜杠 bundle 路径不匹配，VST2 `resolveBinary` 不回填 arch。
- 影响：元数据字段静默缺失；位数标记误导宿主选择；尾斜杠路径插件扫不到。
- 建议：删死字段或接线；位数口径统一；注释更新；matchesPath 规范化尾斜杠。
- 需裁定：否

### PLG-79 [低] VST3 预设不存 controller 状态；hasEditor 恒真
- 位置：engine/plugins/formats/vst3/vst3_instance.cpp:2075-2160
- 类别：契约一致性
- 证据：save 只取 component `getState`、load 不调 controller `setState`，部分插件 GUI 侧状态丢失（标准 .vstpreset 含两段）。另 `hasEditor=true` 恒真为已知取舍（注释在案），无编辑器插件 UI 误报。
- 影响：部分插件预设恢复后 GUI 侧状态与音频侧不一致。
- 建议：预设文件加 controller 段（向后兼容旧文件）；hasEditor 按 controller 查询结果填。
- 需裁定：否

## 覆盖清单

- 审过文件：**75 个手写源文件、19,407 行**，逐个通读全文。分批构成：
  - `api/` + `driver/`：17 个文件、4,327 行
  - `formats/`（clap/vst2/vst3/lv2）：16 个文件、5,768 行
  - `integration/` + `platform/host/` + `platform/posix/`：19 个文件、4,059 行
  - `platform/win32/` + 分区根文件 + `tests/`：23 个文件、5,253 行
- 跳过：无。本分区无生成源文件；第三方 SDK 头文件不在分区内、未审（格式层对 SDK 规范的判读以代码内注释与公开规范为准，如 .fxp 魔数条）。
- 问题计数：**共 79 条 —— 高 9 / 中 43 / 低 27**；其中标「需裁定：是」15 条，标「存疑」并写明缺证据的条目散见各严重度（PLG-13、PLG-28、PLG-39、PLG-48、PLG-57、PLG-61、PLG-74、PLG-75 等）。
- 明确无问题的文件（通读后无候选）：`driver/inflight_guard.h`、`driver/plugin_thread.h`、`driver/plugin_thread.cpp`、`driver/plugin_json.h`、`platform/win32/plugin_gui_apo_stub.cpp`、`platform/win32/host/plugin_shared_region.h`（实现问题另列）、`plugin_limits.h`（布局版本联动问题归协议头条）、`tests/test_dll_dirs.cpp`（覆盖缺口另列）、`tests/test_latency_plugin_clap.cpp`、`formats/clap/clap_instance.h`、`formats/clap/clap_metadata.h`、`formats/vst2/vst2_instance.h`、`formats/vst3/vst3_instance.h`、`formats/vst3/vst3_metadata.h`、`formats/vst3/vst3_query.h`。
- 附带核实（非问题）：`auradsp_plugin_set_editor_quarantine_list` / `auradsp_plugin_set_editor_isolation_list` 真实定义在 `driver/plugin_host_manager.cpp:97,118`，与 `integration/plugin_abi_stub.cpp:234,239` 裁剪构建 stub 一致，导出面无缺失。
- 铁律对照总览：VST2 实例层 module_abandon、activate/deactivate 激活门、VST3 performEdit 记账回灌与 outputParameterChanges 非空、CLAP/VST3 入口会话引用计数、判位数前 resolveBinary、IPC 新 op 尾部追加（SetEditorQuarantine=28 未升 kProtocolVersion=5）——主体在位；踩线条目为 PLG-03（弃置名单子宿主不生效）、PLG-06（VST2 深扫真卸载）、PLG-05（reactivate 无 SEH）、PLG-13/PLG-76（RT 锁/系统调用例外）、PLG-61（SEH 覆盖面超铁律表述）。
