# APP1-01..23 对抗式复查（只读，feature/linux）

口径：先假设误报，实读所引位置及关键调用方/守卫/既有测试找反证；反证不成立判确认。统一重定级：高=崩/UAF/数据错/安全可利用/音频链错误/发行物损坏；中=特定条件运行时错误/安全面/门禁假绿/维护陷阱；低=卫生/文案/死代码/工具小瑕疵。

| ID | 结论 | 新定级 | 需裁定 | 工作量 | 测试接缝 | 一句理由（含关键反证或确认证据，带文件:行） |
|---|---|---|---|---|---|---|
| APP1-01 | 确认 | 高 | 否 | M | 需新建 | worker 只收裸地址（audio_slots.dart:14,109-111），无在途登记/取消/单飞（scan() 亦无 isScanning 守卫 plugin_manager.dart:409-410），shutdown 后 pump 收尾 destroy（audio_isolate.dart:3404-3406,4279）与 worker 步进（audio_slots.dart:34-58）竞态即 UAF，反证不成立。 |
| APP1-02 | 确认 | 高 | 否 | M | 需新建 | listen 回调 async 且 pluginSlotLoad 在预检处 await（audio_isolate.dart:1329,1341），其间 unload/shutdown 可先行、destroy 在 4279，probe 返回后仍以捕获的 l/h 继续加载（2739-2740,2859-2897），无代际复验；editor/preset 离线程同为裸地址 unawaited（3161-3194,3366-3394）。 |
| APP1-03 | 确认 | 高 | 否 | S | 现有可钉 | 两发布者采纳既有 seq 不归一奇偶（audio_isolate_apo.dart:297,1169），begin/end 仅 ±1（325-333,1181-1189），奇数采纳后奇偶永久反转；各写入跨度无 try/finally（403-405,492-507,1239-1316），_writeNumeric 的 toInt（349）遇 NaN 抛错即停奇数。 |
| APP1-04 | 确认 | 高 | 是 | M | 现有可钉 | resetConfig 只换 config+visualizerConfig+清会话（state.dart:2248-2260，部分反证成立但不够），构造期派生镜像（locale/theme 1918-1922、vb 掩码 1910-1913、pluginManager 1923-1933 等）与引擎参数不复位，且 dispose 无条件 SessionMemory.save(this)（2325-2326）把旧镜像写回，重启复活。 |
| APP1-05 | 确认 | 高 | 否 | S | 现有可钉 | params 回读采纳 convReady（state_events.dart:428）却不采纳 raw['ddcReady']（isolate 已发 audio_isolate.dart:1773），477 行自动重开条件读的 ddcReady 本地/桥模式恒假；state_core.dart:464 的镜像入口无发送方、仅 APO telemetry（1078-1079）能置位，反证不成立。 |
| APP1-06 | 确认 | 高 | 是 | M | 现有可钉 | _sendChCap 仅 cap!=null 才下发（state_audio_modes.dart:381-394），Linux 跟随默认 cap=null（state_audio_linux.dart:21,57-73）无清除通道；isolate chcap 只 updateCapabilityCh（audio_isolate.dart:2453-2457）且泵内 devCh 双写（3950），旧 2ch 钳制无撤销路径。 |
| APP1-07 | 确认 | 高 | 是 | M | 现有可钉 | 回放手写清单只有立体声 lpCode/lpEnabled/lpParams（state_session.dart:460-468）与 exciter 三项（339-342），lpMcCode/lpMcEnabled/lpMcParams（session 已存 session_memory.dart:106,302-303）与 exciterEven 全仓回放零命中；stereo.bandUsed 只发真值（279）、conv/ddc/arbmag enable 只在非空时发（449,458,471-473）。 |
| APP1-08 | 确认 | 中 | 否 | S | 现有可钉 | 会话恢复两处 File(...).existsSync()（state_session.dart:485,538-539），而 pluginPathExists 的存在理由正是 VST3 目录 bundle 对 File 恒 false（plugin_manager.dart:44-50），该路径未走统一判读。 |
| APP1-09 | 确认 | 中 | 否 | S | 现有可钉 | 内存键为 `slot\|route`（plugin_manager_ab.dart:38），_abPersist 却把 parts[1]（如 `-1`/`0`）喂只认磁盘键 `rm1`/`rN` 的 _routeFromKey（74-75,85-94），route 恒错位写盘；且 slots 只写当前 slot（83-105）覆盖同插件另一槽 meta。 |
| APP1-10 | 确认 | 高 | 否 | S | 现有可钉 | onPluginSlotLoaded 先 _restoreAbAfterLoad 后 _parseStatusJsonForSlot（plugin_manager_events.dart:83,91），恢复用 getSlotPlugin 的旧/空槽身份定预设库（plugin_manager_ab.dart:21-27,240-262），换插件可灌旧 state、冷启动空槽不恢复。 |
| APP1-11 | 确认 | 中 | 否 | M | 现有可钉 | load journal 在 loadPlugin 落盘（plugin_manager_slots.dart:39），仅 onPluginSlotLoaded 清除（plugin_manager_events.dart:51）；预检崩溃/超时中止（plugin_manager_tables.dart:299-355）不清除，正常退出下次启动被 _autoRegisterFromCrashJournal 认领为 load-crash（641-714）；编辑器 journal 关闭回执（plugin_manager_slots.dart:318-328）亦不删条目、只靠 15s sweep（tables:611-637）。 |
| APP1-12 | 确认 | 高 | 是 | M | 现有可钉 | 非 L/R 声道段（C/LFE/RL RR 等）落入 all（equalizer_apo_parser.dart:191-194，注释自认），Device/Include/Copy 等未识别指令仅记 issue 不改作用域（274-280），其后 Filter 仍按当前（多为 all）收录（241-250），静默串到 L/R。 |
| APP1-13 | 确认 | 中 | 是 | M | 现有可钉 | 正则强制 Fc+Gain+Q 全形态（equalizer_apo_parser.dart:156-159），LS/HS 无 Q、LPQ/HPQ/AP/BW 等官方形态无法解析（仅记 malformed issue 256-261）；未知类型默认 PK（227）、畸形数值默认 1000Hz/0.707（229-231）为静默伪造。 |
| APP1-14 | 确认 | 高 | 否 | S | 现有可钉 | paramMirror 存用户原值（audio_isolate.dart:1407-1410），三桥回放 replaySession 原样 setParam 全镜像（bridge_manager.dart:497-506，调用点 823/1017/1207）不经钳制；回放后无 redispatch，ASIO 的 updateCapabilityCh(asioCh) 在回放之后且同值短路（1041,599-604），钳制永不补发。 |
| APP1-15 | 确认 | 高 | 否 | M | 需新建 | runOperation 超时抛错/状态非 RUNNING 仅 unref、无 cancel 无等回调（pulse_context.dart:280-290），调用方 finally 立即 cb.close()+free doneCell（360-363 等五处）；probeAll 同 session 连续复用（490-506）后续 iterate/disconnect 可投递旧回调写已释放内存；eol!=0 一律 done（335,387,450,597）把负数错误当完成。 |
| APP1-16 | 确认 | 高 | 否 | M | 现有可钉 | ensureVirtualSink 忽略 _unloadModule 返回值（pulse_context.dart:704-706）、loadedIdx==0xFFFFFFFF 不判失败（724-728），仅以 sink 名存在定成功并记 _virtualSinkChannels=wantCh（738-744），旧宽度残留可冒充新宽度；unloadVirtualSink 失败仍清索引与宽度（669-674）。 |
| APP1-17 | 确认 | 中 | 否 | M | 现有可钉 | pluginManager commandSender 直发 _toIso?.send（state.dart:1923-1927），绕过 send() 的就绪前暂存（state_core.dart:50-76，且该暂存也只收参数类）；load/unload 已乐观置 slotBusy（plugin_manager_slots.dart:40-50）且无超时，重启/连接窗口命令丢失即槽位永久 busy。 |
| APP1-18 | 确认 | 中 | 否 | S | 现有可钉 | dispose 无条件 unloadLinuxVirtualSinkOnExit()（state.dart:2268），下游仅 Linux 平台守卫、无 _testing 守卫（linux_virtual_sink_cleanup.dart:13-16 按名卸模块），flutter test 与真 App 并行会卸掉真 App 的 auradsp_virtual。 |
| APP1-19 | 确认 | 低 | 否 | S | 现有可钉 | _measuredLatencyMs 仅写入/探测失败移除（state_events.dart:1946-1948），componentLatency 实测优先恒返回缓存（state.dart:2147-2155），参数/IR/采样率变化无任何失效点（全仓 grep 无 remove 其他调用），仅延迟显示与全链合计陈旧，故降低。 |
| APP1-20 | 存疑 | 中 | 否 | S | 现有可钉 | 代码属实：整数步进/enum 滑块每 tick _sendLiveprogCodeNow 绕过 35ms 节流（state.dart:1479-1483,1488-1512）；缺单次 EEL 编译耗时与泵 underrun 的定量证据，无法判定实际停泵程度，故存疑。 **【后续：2026-12-13 转正确认并修法一；2026-12-25 修法二已完工（`2448ed1c`）】** |
| APP1-21 | 确认 | 低 | 否 | S | 现有可钉 | 错误路由 `id == lpCode \|\| id.startsWith('liveprog.')`（state_events.dart:1026-1031）：liveprogmc.code 不命中、落通用抑制不落 lpMcError，liveprog.paramN 被拒反记立体声 lpError；仅提示错位/缺失，故降低。 |
| APP1-22 | 确认 | 中 | 否 | S | 现有可钉 | vaiostatus 自动档每帧把桥宽写回 channelsCount（state_events.dart:1559-1564），与 _sendChCap 注释定案「手动镜像保持用户上次手动值、切回手动按它恢复」（state_audio_modes.dart:399-400）直接冲突，语义已有定案、非存疑；切回手动恢复的是桥宽。 |
| APP1-23 | 确认 | 高 | 否 | M | 现有可钉 | WASAPI↔VAIO 输出轴同合成 vaio 模式走 applyPipelineChain（state_audio_pipeline.dart:658-674），捕获链分支仅 !captureActive 才下发载荷（562-567），运行中切换不重发 _captureCommand 的 outputEndpoint/mirrorEndpoint（360-421），渲染仍去旧端点、镜像不建/不拆。 |

## 计数汇总

- 确认 22：高 13（01,02,03,04,05,06,07,10,12,14,15,16,23）、中 7（08,09,11,13,17,18,22）、低 2（19,21）
- 误报 0
- 存疑 1：中 1（20，缺 EEL 编译耗时/underrun 定量证据）

注：APP1-04/13 为部分反证后仍确认（04 已清会话+同步 visualizer 但 dispose 写回旧镜像；13 畸形行有 issue 记录但未知类型/数值静默伪造）；APP1-22 原标存疑，因 state_audio_modes.dart:399-400 已有语义定案，改判确认。
