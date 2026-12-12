# APP1 对抗复查 part4 — APP1-72 至 APP1-95

- 范围：中 8 条（72–79）+ 低 16 条（80–95），仓库 `~/workspace/AuraDSP` 分支 feature/linux，只读核源码（行号为复查时工作树）。
- 口径：先假设误报找反证（调用方/守卫/编译条件/既有测试）；反证不成立判确认，证据不足判存疑。
- 汇总：确认 23（中 7、低 16）、存疑 1（中 1）、误报 0；高 0。定级调整：APP1-77 中→低，APP1-85 低→中。

| ID | 结论 | 新定级 | 需裁定 | 工作量 | 测试接缝 | 一句理由（含关键反证或确认证据，带文件:行） |
|---|---|---|---|---|---|---|
| APP1-72 | 确认 | 中 | 是 | M | 需新建 | 残留模块判定确为子串 `arg.contains(virtualSinkName)\|\|arg.contains(virtualSinkDescription)` 未解析 sink_name token（pulse_context.dart:608-609），`pickLoopbackSource` 首个含 loopback/snd_aloop 的 .monitor 胜出（pulse_context.dart:46-54）、卡表只查子串 Loopback（pulse_context.dart:28-29），无精确匹配守卫中和。 |
| APP1-73 | 确认 | 中 | 否 | M | 需新建 | 工厂 requestedChannels<=0 传 null 且 device 独立传入（audio_out_factory.dart:35-38），`PulseAudioOut.init` 无能力值即 `defaultSinkChannels()` 不看 device、不排除 auradsp_virtual 本人（audio_out_linux.dart:144-155、pulse_context.dart:424-437）；显式 sink 能力未知（capability null→0，state_core.dart:966）时即以默认 sink 宽度开流并上报。 |
| APP1-74 | 确认 | 中 | 是 | M | 需新建 | Pulse/ALSA write 仅等宽直拷、目标 2ch 取 FL/FR，其余分支只写前两声道补零（audio_out_linux.dart:245-282、audio_out_alsa.dart:154-198/202-246）；不等宽可达——自动档矩阵模式 want=rawCh>devCh（local_channel_policy.dart:26-28）及 Pulse 跟随默认 cap=8 而流宽为默认 sink 宽时 8→6 写出，C/LFE/环绕整组清零，WASAPI 的 wasapiInverseChannelMap（audio_out_wasapi.dart:159）Linux 两路未对齐。 |
| APP1-75 | 确认 | 中 | 否 | M | 需新建 | 两文件全文无 COM Release（vtable 索引 2）/CoUninitialize/dispose，enumerator/device/client/renderClient/captureClient 终身不释放（audio_out_wasapi.dart:240、audio_in_wasapi.dart:97）；多处 `_hr` 抛错在 malloc.free 之前（如 audio_out_wasapi.dart:416-419、499-502，audio_in_wasapi.dart:213-216、332-335），mix.raw 在 coTaskMemFree/customFmt 释放后仍保留悬垂指针（audio_out_wasapi.dart:79、476-479，现仅读标量）。 |
| APP1-76 | 确认 | 中 | 否 | S | 需新建 | GetBuffer 后逐帧写入无 try/finally，ReleaseBuffer 只在正常结束调用（audio_in_wasapi.dart:431-455）；反证部分成立——packet 容量守卫（audio_in_wasapi.dart:424）使正常路径不越界，异常仅在驱动 frames>packet 等契约外情形触发，但一旦触发包永久卡住、注释「转立体声」与全宽写出（audio_in_wasapi.dart:447-453）亦不符。 |
| APP1-77 | 确认 | 低 | 否 | S | 需新建 | set_near/get 返回值确全丢弃、gp/gb/gr 未初始化 malloc（alsa_ffi.dart:283-307），但反证削弱影响：hwParams 的 rc 已查（alsa_ffi.dart:287-291）兜住 set_near 失败，现调用方声道恒归一 {2,4,6,8} 或默认 2（audio_out_factory.dart:32、audio_in_alsa.dart:44-50），非法声道/垃圾参数仅为函数级潜伏陷阱，故降低。 |
| APP1-78 | 确认 | 中 | 否 | S | 需新建 | 两侧先 `_pcm=neg.pcm` 再 prepare、失败抛错不 close 不清 _pcm（audio_out_alsa.dart:92-113、audio_in_alsa.dart:41-64）；输出侧 init 以 `_pcm!=nullptr` 判幂等（audio_out_alsa.dart:84）同实例重试假成功，isolate 侧 init 抛错丢弃对象不 dispose（audio_isolate.dart:3425-3438）PCM 泄漏可致后续 EBUSY。 |
| APP1-79 | 存疑 | 中 | 是 | M | 现有可钉 | 代码事实成立：WavFormatEx.read 不读 dwChannelMask/validBits/blockAlign、cbSize<22 时 extensible 误判非 float（audio_out_wasapi.dart:82-101），转换仅分 float/16/其余 int32（audio_out_wasapi.dart:177-187、audio_in_wasapi.dart:397-401），24 位 packed/float64 会误读误写；存疑缺共享模式 GetMixFormat 实际给出非 float32/16/32 格式的实机证据（通常为 float32，24-in-32 按 int32 反而正确）。 |
| APP1-80 | 确认 | 低 | 否 | S | 现有可钉 | 去重只记单个 `_lastNoticeKey`（state.dart:1674-1688），A/B 交替或带变化量文案绕过 10s 窗口，`_noticeQueue` 无上限（state.dart:1664）。 |
| APP1-81 | 确认 | 低 | 否 | S | 无 | 三个 effective*Device getter 全仓零消费方（state.dart:951-978，grep 仅定义处），扫描完成前设备表为空即返回 '' 误报默认。 |
| APP1-82 | 确认 | 低 | 否 | S | 无 | 文件地图（state.dart:74-96）列了 state_audio_modes 却漏 state_audio_pipeline/state_audio_linux/state_audio_android，三文件 part 声明在 state.dart:69-71。 |
| APP1-83 | 确认 | 低 | 否 | S | 现有可钉 | apotelemetry 变化判定含 effCount 等但不含 rate/channels（state_events.dart:1129-1144），apoEngineRate/apoEngineChannels 赋值在判定块内（state_events.dart:1170-1171），单独变化不刷新面板。 |
| APP1-84 | 确认 | 低 | 否 | S | 现有可钉 | `_vizLastFrameAt` 在 VizWire.decode 之前刷新（state_events.dart:1288-1296），坏帧连发时看门狗 stale 判定（state_events.dart:61-65）永不触发、冻帧不清屏。 |
| APP1-85 | 确认 | 中 | 是 | M | 需新建 | spawn 失败仅 swallow，注释称「连接态由既有的超时/重试面处理」但全仓无 connecting 超时/自动重试（state_core.dart:968-981，grep connecting 仅枚举与置位），UI 永久停 connecting；原登记存疑的产品呈现口径不影响代码事实，定级升中。 |
| APP1-86 | 确认 | 低 | 否 | S | 现有可钉 | Android 分支 seek 后直接 return 不 `_notifyUi()`，非 Android 分支有通知（state_core.dart:1380-1388），暂停拖动进度条不更新。 |
| APP1-87 | 确认 | 低 | 否 | S | 现有可钉 | install/uninstallVaioDriver、register/unregisterAsioDriver 四入口均无在飞标志（state_audio_pipeline.dart:1115、1189、1606、1655），UI 调用方亦无 busy 禁用（hardware_drivers.dart:722-863），双击并发两轮提权操作。 |
| APP1-88 | 确认 | 低 | 否 | S | 现有可钉 | 扫描 items 为空即 return（state_audio_pipeline.dart:828-831），wasapiDevices 保留陈旧表，自激守卫/reconcileDeviceSelections/_sendChCap/通知均不跑（state_audio_pipeline.dart:832-853 在早退之后）。 |
| APP1-89 | 确认 | 低 | 否 | S | 现有可钉 | 双探针共用单 `_lpResponseTimer` 且入口先 cancel（state_chain.dart:665-693）；延迟调度一侧后被另一侧 immediate 调度取消时先发探针无补发（调用方 state.dart:1439/1452 分别调度 MC/立体声）。 |
| APP1-90 | 确认 | 低 | 否 | S | 现有可钉 | parseVdcMetadata 经 ResourceGate.readText 同步全读最高 8MiB（state_chain.dart:757-759、resource_gate.dart:50/110-126）在 UI isolate 执行，`!read.ok` 直接 return 保留旧 ddcFileName/ddcDetails 而 ddcPath 已更新（state_chain.dart:759、808-817）。 |
| APP1-91 | 确认 | 低 | 否 | S | 现有可钉 | awaitVaioDetect 合并共享 waiter，先行超时者把 vaioDetectWaiter 置 null 摘除（state_vb_asio.dart:267-289），事件侧只完成仍登记的 waiter（state_events.dart:1590-1592），后加入者丢事件误报未检出。 |
| APP1-92 | 确认 | 低 | 否 | S | 无 | viz.frame 读取容量字面量 1600（state_audio_android.dart:576）与解析侧 rootFrameMinBytes=1596（viz_hub.dart:201-202）双处维护，帧扩容时静默截断。 |
| APP1-93 | 确认 | 低 | 是 | S | 现有可钉 | setAudioMode 在同模式早退（state_audio_modes.dart:99）之前已改写 config.modeCategory/attachmentMode/pipelineInput/pipelineOutput（state_audio_modes.dart:71-98），不落盘不通知、后续任意 save 顺带写盘；重选语义待裁定。 |
| APP1-94 | 确认 | 低 | 否 | S | 现有可钉 | routingAsioBufSize/routingAsioOutPair 未声明 min/max 继承默认 [0,1]（param_schema.dart:69-70、1655-1675），通用写路径 setParamById→clamp 会把 512 钳成 1（state_core.dart:218-230、259-263；现无调用方如此写、预设路径因 sessionOnly 跳过，属潜伏陷阱）；vizBarCount 建模连续 [32,64]（param_schema.dart:1733）而持久化只认 32/64（visualizer_types.dart:402、566），48 往返漂移。 |
| APP1-95 | 确认 | 低 | 否 | S | 现有可钉 | routing 节全部 spec 为 sessionOnly，PresetLibrary.apply 先以 _isSessionOnlySection 整节跳过（presets.dart:535），customApplyOnly 的 postApply 调用点（presets.dart:569-573）对 routing 永不可达，设备存在性校验（param_schema.dart:2157-2205）为死代码。 |
