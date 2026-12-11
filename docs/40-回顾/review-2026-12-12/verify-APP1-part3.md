# APP1 对抗式复查 part3（APP1-48 至 APP1-71）

- 范围：登记中 24 条（原定级全中）。逐条先假设误报，打开所引源码与关键调用方/守卫/原生侧核对；部分反证成立但核心机制仍在的，判确认并在理由中注明反证范围。
- 仓库：`~/workspace/AuraDSP`，分支 `feature/linux`，复查时 HEAD `1df27390`（登记基线 `f40a7451`，所引行号有漂移，表中行号为复查时实际行号）。
- 汇总：确认 22（高 0 / 中 17 / 低 7，含存疑 2 条的低定级）、误报 0、存疑 2（APP1-52、APP1-64，均低）。无确认高。

| ID | 结论 | 新定级 | 需裁定 | 工作量 | 测试接缝 | 一句理由（含关键反证或确认证据，带文件:行） |
|---|---|---|---|---|---|---|
| APP1-48 | 确认 | 低 | 否 | S | 现有可钉 | 读失败置 `_dirs={}` 且 `_loaded=true` 后 setDir 整档写回覆盖其余槽，写失败后内存已更新、同值调用在去重处直接 return 永不补写（path_memory.dart:73-82,110-116,167-170）；影响仅路径记忆丢失，故降低。 |
| APP1-49 | 确认 | 中 | 是 | M | 现有可钉 | `replaceVariableValue` 用 replaceAllMapped 改写全部同名数值赋值（不限 @init 声明行），候选名还含 displayName 首个标识符，对齐结果写入 lpCode/lpDraftCode 并自动保存（eel_slider_parser.dart:162-197；state_chain.dart:279-282）；现有测试只钉 @init 场景。 |
| APP1-50 | 确认 | 低 | 否 | S | 现有可钉 | scrub 正则只认盘符反斜杠路径，Unix/UNC/正斜杠盘符不处理，token 命中时 subject 亦原样拼回（engine_error_map.dart:98-116）；仅本地路径进 UI 的信息泄漏面，降低。 |
| APP1-51 | 确认 | 中 | 否 | S | 现有可钉 | consume 中 existsSync 后 deleteSync 抛错被 catch 吞掉并 return false，调用方据此不置 vaioBootGuardTripped、自动起桥照常（vaio_boot_guard.dart:33-43；state.dart:1899-1900），崩溃循环防护在删不掉时失效。 |
| APP1-52 | 存疑 | 低 | 是 | S | 现有可钉 | rel 未校验直接拼 `baseRoot/rel`，`../`/空 rel 确可越界/登记根身，首个根文件存在即 return 不再试次根（builtin_dirs.dart:43-62）；但登记文件位于安装目录、能改它者多半已能换 DLL/插件，缺信任边界定案故存疑并降级。 |
| APP1-53 | 确认 | 中 | 否 | S | 需新建 | 桥死亡回收快照了 drv/bs/op 却用 asioChannelsFromSource() 取声道，而 ASIO 启动时已 `source=null`，该函数无 FileSource 恒回 2，未用已记录的 asioCh（audio_isolate.dart:887-895,1013,1037-1038,1286-1297）。 |
| APP1-54 | 确认 | 中 | 否 | M | 需新建 | syncPluginMirrorToLocal 逐槽 await 加载且无代际/后端校验，桥停同步与再进桥 unloadLocalSlotsWhileBridged、新 load 可互相踩踏；预检崩溃/超时与桥 load 失败又无条件清镜像（audio_isolate.dart:489-512,759,2786,2804,2845）。 |
| APP1-55 | 确认 | 中 | 是 | L | 需新建 | 部分反证：本地 save/loadPreset、probe、editor 已离线程（audio_isolate.dart:149-203,3313-3390）；但 APO harvest/baseline 同步 save/loadPreset、桥插件命令、文件解码、setParamStr 编译、ASIO detect、四槽同步卸载仍在与泵同 isolate 的命令处理里同步执行（audio_isolate.dart:483,864-883,1919-1950,2022-2030,2507-2620），泵为同 isolate 的 await 轮询（:3660）。 |
| APP1-56 | 确认 | 中 | 否 | M | 需新建 | followPulseOutputWidth 只在 setParam channels.count 与 chcap 两条命令路径调用，泵内自动档 applyEngineChannels 改宽不触发，linuxreopen 按 sinkCh 重开且事件路径在 chcap 之后执行可覆盖跟随结果（audio_isolate.dart:613-624,1400-1403,2246-2262,2459-2461,3984-4000；state_events.dart:140-156）。 |
| APP1-57 | 确认 | 中 | 否 | S | 需新建 | setParam rc 失败后仍无条件触发 sink/流跟随、写 paramMirror、向 APO 与活动桥派发，与 setParamStr 成功才记镜像的口径不一致（audio_isolate.dart:1395-1433 对比 1932-1937）；channels.count 镜像存用户原值是有意口径，不在此列。 |
| APP1-58 | 确认 | 低 | 是 | S | 现有可钉 | VAIO 启动失败恒登记 5 秒后重试、无次数上限/退避且不经 BridgeDeathGate，仅 WASAPI 在跑时 defer；WASAPI 也起不来时无限循环尝试（audio_isolate.dart:1146-1156,1187-1192,3685-3695）；5 秒节拍危害有限，降低。 |
| APP1-59 | 确认 | 低 | 否 | S | 现有可钉 | 发布序号由 `slot-(caps.length-2)` 推导、长度写 `_u32[5+slot]`，隐含 conv/ddc 恒为最后两字符串槽（audio_isolate_apo.dart:360-381；apo_param_index.dart:370-379 现序正确）；当前无错、属扩展时静默错位的维护陷阱，降低。 |
| APP1-60 | 确认 | 中 | 是 | M | 现有可钉 | 转换缓存只以 id+源路径文本为键，同路径换内容命中旧副本；transitFileEffect 的 `_copied` 命中不验 dest 存在、isTransitPath 不验存在/文件类型，副本被删仍发布悬空路径（audio_isolate_apo.dart:171-189；apo_transit.dart:76-83,534-595）。 |
| APP1-61 | 确认 | 低 | 否 | S | 现有可钉 | 扩展名取全路径最后一个点，目录带点且文件无扩展名时 ext 含路径分隔符、dest 变嵌套路径且父目录不存在致复制失败（apo_transit.dart:416-429,519-533 同式两处）；触发面窄，降低。 |
| APP1-62 | 确认 | 中 | 否 | S | 需新建 | ratio>1 时 avail 公式可使 produce 插值读到仓外帧且 drop 超过 _n（如 _n=3、ratio=2、produce=2、drop=4），深度为负，两处 fill/fillRaw 同病（audio_isolate_windows.dart:106-137,182-200）。 |
| APP1-63 | 确认 | 中 | 否 | S | 需新建 | _lastBlock 固定 4096 帧、actualFrames 钳到 4096 且尾部补零，而 maxBlockFrames 配置上限 8192（默认 1024），大块配置下每块尾部静音且 FIFO 积压（audio_isolate_windows.dart:31-35,92-94；audio_isolate.dart:214-218）。 |
| APP1-64 | 存疑 | 低 | 是 | M | 现有可钉 | 载荷按字母序拼、graph.order 追加最后、超 8127B 在分号处截断且仅记日志，机制属实（audio_isolate_asio.dart:47-72,226-234）；但 208 个 spec id 合计约 3.2KB、镜像仅数值参数，粗估全量约 4.6-6.9KB 未超限，缺真实镜像载荷分布证据故存疑降级。 |
| APP1-65 | 确认 | 中 | 是 | S | 需新建 | 部分反证：失效瞬间 onFailed 会推 active:false（audio_isolate_linux.dart:245,279,381-401；audio_isolate_windows.dart:436,542-545）；但 Linux _statusEvent/reportStatus 仍以 `_capture!=null` 报 active 且系统监听周期性发 linuxstatus，失效后状态会被周期查询翻回「已建立」而恒静音（audio_isolate_linux.dart:349,404-406；state_audio_linux.dart:149）。 |
| APP1-66 | 确认 | 中 | 是 | L | 需新建 | linuxstatus/applyMode 在泵 isolate 同步跑 probeAll/ensureVirtualSink 等 PA 会话（且监听周期触发）、Windows reinitOutput 同步重建 COM 输出、APO onString/flushAll 同步读哈希复制中转文件（audio_isolate_linux.dart:307-356,433-500；audio_isolate_windows.dart:340-355；audio_isolate_apo.dart:421,488），与 APP1-55 同根。 |
| APP1-67 | 确认 | 中 | 否 | M | 需新建 | 超时兜底在音频 isolate 同步调 pluginSlotUnloadWrap，原生 unload 先等同一 slot lifecycle mutex，而卡死的异步任务在 runControlTask 内正持有该锁，无上界等待且 finally 的 busy 事件发不出（audio_slots.dart:221-245；plugin_host_manager.cpp:345-362,1673）。 |
| APP1-68 | 确认 | 中 | 否 | M | 需新建 | 部分反证：VAIO 桥已放行 bytes==0（VaioBridge.cpp:2758-2766）；但 VB/ASIO 桥仍 `bytes<=0` 拒绝，空串清除 IR/VDC/ArbMag 在这两桥不生效，replaySession 以 `>=0` 计成功又把 VB 的 0（无引擎成功）计入（VmBridge.cpp:2035-2037；AsioBridge.cpp:907-909；bridge_manager.dart:318-326,509）。 |
| APP1-69 | 确认 | 中 | 否 | S | 需新建 | 三桥 load 均先写 `_cached` 再 assertBridgeAbi，校验抛错在 try 外、缓存已毒化，下次 load 直接返回毒化实例不再校验也不试下一候选，核心符号亦为 lazy lookup 未在 load 时验（audio_vaio_bridge.dart:36-46；audio_vbridge.dart:54-64；audio_abridge.dart:36-46）。 |
| APP1-70 | 确认 | 中 | 是 | L | 需新建 | 桥插件 load/unload 为同步 FFI 且无超时，命令路径与 replayPluginMirror 均在音频 isolate 直接调用，插件挂死即楔死泵（bridge_plugin_ffi.dart:207-222；bridge_manager.dart:523-574；audio_isolate.dart:2820-2822）。 |
| APP1-71 | 确认 | 中 | 是 | M | 现有可钉 | decodeWavFile 整文件 readAsBytesSync 无大小上限（MP3 路径有 64MB 上限作对照），多声道时 fold+raw 两遍解码且都在泵 isolate 同步执行（audio_wav.dart:14-46；audio_isolate.dart:2137-2165）；maxFileMb 只喂引擎 gate、不管测试源 WAV。 |
