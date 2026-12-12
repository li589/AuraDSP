# APP1-119..141 对抗式复查

- 仓库 ~/workspace/AuraDSP，分支 feature/linux，复查时 HEAD `1df27390`（登记为 `f40a7451`，行号以当前源码为准）。
- 口径：先假设误报找反证（调用方/守卫/既有测试）；反证不成立判确认。重定级：高=崩/UAF/数据错/安全可利用/音频链错误/发行物损坏；中=特定条件运行时错误、安全面、门禁假绿、明显维护陷阱；低=卫生/文案/死代码/工具小瑕疵。

| ID | 结论 | 新定级 | 需裁定 | 工作量 | 测试接缝 | 一句理由 |
|---|---|---|---|---|---|---|
| APP1-119 | 确认 | 低 | 否 | S | 需新建 | 错误虽经 swallow 留痕（resource_picker.dart:71-73），但与取消同返 null、remember 不查 PathMemory 落盘结果（:67-88），调用方无从区分。 |
| APP1-120 | 确认 | 低 | 是 | S | 现有可钉 | subFolder 仅查空（resource_locator.dart:21-22），候选含 CWD 相对 assets 与 ../../assets（:43-46）；反证仅为现调用方传固定串（path_memory.dart:147-156），候选本身仍在。 |
| APP1-121 | 确认 | 低 | 否 | S | 需新建 | builder 内 applyLocale（main.dart:325-330，托盘侧去重只降危害）、visiblePage 匿名监听 dispose 不摘（:161-163 vs :276-290）、fps=n/首末跨度小批次高估 n/(n-1)（:117-140）。 |
| APP1-122 | 确认 | 低 | 否 | S | 现有可钉 | 桥间切换 stopOtherBridges→stop*Bridge 先 resumeWasapi（audio_isolate.dart:758）再 start*Bridge haltOld 停 WASAPI（:789-790），无谓启停；rollback 空函数有注释说明新桥未起（backend_switch.dart:46-50），危害仅启停噪声。 |
| APP1-123 | 确认 | 中 | 否 | S | 需新建 | 两处 MapView 失败置 _permFail 永不重试且 handle 不关不存（audio_isolate_apo.dart:279-283,1144-1148），瞬时失败即 APO 参数整会话不下发；ASIO 发布者已有退避重试对照（audio_isolate_asio.dart:136-149）。 |
| APP1-124 | 存疑 | 低 | 是 | S | 现有可钉 | version>4 整块拒并报 absent 属实（audio_isolate_asio.dart:334,530-534），但缺 v5 只追加承诺，无法判拒绝是缺陷还是安全口径。 |
| APP1-125 | 确认 | 低 | 否 | S | 现有可钉 | bundle 中转忽略 _ensureRoot 返回（apo_transit.dart:459；文件路 :415/:514 有查），_rootReady 置位后永不复验（:94,104），根被删/ACL 被撤后仍报就绪；生产插件入口 fail-closed 降危害（:120-130）。 |
| APP1-126 | 确认 | 中 | 是 | M | 需新建 | driver 采集 _attachCapture 默认 2ch 且调用不传宽（audio_isolate_linux.dart:233,468），ALSA 专家路亦无宽参数（:255-282），virtual 已跟随宽（:474-489）而 driver 静默钳 2ch、状态不报。 |
| APP1-127 | 确认 | 低 | 否 | S | 现有可钉 | markActive 只清 _sinceMs 不清 _sent（idle_viz_gate.dart:35-38），喂音期 vizSuspended/无帧（audio_isolate.dart:4101）后再空闲，补零帧永不发；既有测试钉的是旧语义（isolate_viz_state_test.dart:77-85）。 |
| APP1-128 | 确认 | 中 | 否 | S | 现有可钉 | fmt chunk 不验 sz/剩余长度即读字段可 RangeError（audio_wav.dart:22-32），fmtTag 非 PCM（除 float3）按 PCM 解（:42,62-65），8ch fold 只取至索引5丢后环绕（:98-107）；调用方无 try 兜底（audio_isolate.dart:2023,2148）。 |
| APP1-129 | 确认 | 低 | 否 | S | 需新建 | 触顶 16MiB 后仍返回截断串无哨兵（auradsp_ffi.dart:1289-1294），written 不钳、toDartString() 严格 UTF-8 整表抛错；原生守约 cap-1 截断使 written>cap 仅防御面。 |
| APP1-130 | 确认 | 中 | 否 | S | 需新建 | vizRead n>4 时 (buf+(n-1)).ref 堆越界读（bridge_manager.dart:257-261），pcmRead 返回不钳、调用方按 got*2 读（:292-297；audio_isolate.dart:3754）；同文件 detect/status 已有长度钳制对照（:166,187）。 |
| APP1-131 | 确认 | 中 | 否 | M | 需新建 | replaySession setParam/setBypass 返回不查、计数恒增（bridge_manager.dart:504-518），插件回放 setChannels/setInsertStage/setBypass 不查即回读覆盖镜像并报 rc=1（:531-548），桥参数可静默未生效。 |
| APP1-132 | 确认 | 低 | 否 | S | 需新建 | 深扫 batch=1、guard 20000（audio_slots.dart:19,54）小于引擎候选上限 65536（engine/plugins/plugin_limits.h:42），超限 break 不置 aborted（:40,63）静默截断；快扫 batch=8 不受影响。 |
| APP1-133 | 确认 | 低 | 否 | S | 现有可钉 | dispose 后 id() 仍分配登记、_disposed 不查（auradsp_ffi.dart:1519-1523,1529-1536），分配永不释放；现唯一调用方 finally 内 dispose 后不再用（audio_isolate.dart:1488）故仅潜在泄漏。 |
| APP1-134 | 确认 | 低 | 否 | S | 需新建 | _loadLibs 以 _simple 非空为已加载、半加载后永不补 libpulse（audio_in_linux.dart:55-63）；但「崩溃」被反证：_errorText 有 catch 回落（:65-72），实际仅错误文案降级。 |
| APP1-135 | 确认 | 低 | 否 | S | 需新建 | free_hint 只在循环正常走完后调用（alsa_ffi.dart:395），异常进 catch 后 finally 只释放 iface/hints 单元（:396-402），hint 数组泄漏。 |
| APP1-136 | 确认 | 低 | 是 | S | 现有可钉 | backend 强转非字符串抛 TypeError（viz_hub.dart:130，调用方 state_events.dart:1266 同式强转在先）、labelsFor(3/5/7) 取 8 表前缀不对称（:320-321）；publish 短 stage 越界被反证：decode _stages 补齐 32（:151-158），仅直构 VizFrame 可达。 |
| APP1-137 | 确认 | 低 | 否 | S | 需新建 | 首条非 sync 消息开文件后直接 return 不落盘（debug_log.dart:130-132），sync 首条有专门落盘对照（:133-142），每 isolate 第一条普通日志恒丢。 |
| APP1-138 | 确认 | 低 | 否 | S | 现有可钉 | socket.listen 无 onError/onDone（head_tracker.dart:49-56），出错/被关后 _socket 不清、isRunning 假阳性（:26），_syncHeadTracker 据此不再重启（state_effects.dart:288）。 |
| APP1-139 | 确认 | 低 | 是 | S | 现有可钉 | stop 置 mirror=null、start/init 只作用 primary（audio_out.dart:72-91），同实例 stop→start 镜像永久丢失；haltOld/resumeWasapi 路径可达此序（audio_isolate.dart:734-742,789-790），重建新实例的调用方不受影响。 |
| APP1-140 | 确认 | 低 | 否 | M | 现有可钉 | bass.mode/freeverb.roomsize/channels.upmix_fill/graph.order/stereo.enable 等无 ParamId 常量、字面量散布（state_effects.dart:505,1028；state_chain.dart:20-23,111；state_session.dart:254），lpParams/lpMcParams 只生成 8 个而实际下发 paramN 至 64（auradsp_ffi.dart:45-46；state.dart:1436,1449）；现字面量经 param_contract 部分覆盖、无现行错值。 |
| APP1-141 | 确认 | 低 | 否 | M | 需新建 | 三桥 status/detect/getStatus 固定 cap 无扩容（audio_vbridge.dart:70,80；audio_abridge.dart:57,93；audio_vaio_bridge.dart:56,86；bridge_plugin_ffi.dart:226-235），溢出返 null 后死亡回收因 st==null 跳过（audio_isolate.dart:3807,3865-3870）；cap 已按实测放宽，发生率低。 |

## 汇总

- 确认 22（高 0 / 中 5 / 低 17）；误报 0；存疑 1（低 1）。
- 升级至中：APP1-123（APO 参数整会话不下发）、APP1-126（driver 静默钳 2ch）、APP1-128（畸形 WAV 抛错+7.1 fold 丢声道）、APP1-130（堆越界读）、APP1-131（桥回放失败静默）。
- 确认高清单：无。
