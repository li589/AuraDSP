# APP1 阶段二逐项复查（对抗式）

- 输入：APP1.md 141 条（登记基线 f40a7451；复查时 HEAD 1df27390 为登记提交，源码一致，个别行号以复查时实际为准）。方法：先假设误报，打开所引位置与调用方/守卫/既有测试找反证；反证不成立才确认。
- 重定级口径：高=运行时会崩/UAF/数据错/安全可利用/音频链错误/发行物损坏或必崩；中=特定条件运行时错误、提权/安全面收紧、门禁假绿、明显维护陷阱；低=卫生/文案/死代码/工具小瑕疵。

## 汇总计数

| 结论 | 高 | 中 | 低 | 合计 |
|---|---|---|---|---|
| 确认 | 13 | 59 | 62 | 134 |
| 误报 | 0 | 0 | 1 | 1 |
| 存疑 | 0 | 2 | 4 | 6 |
| 合计 | 13 | 61 | 67 | 141 |

- 需裁定 37 条（产品语义/架构/行为/威胁模型取舍）；其余纯缺陷修复。
- 确认条目工作量分布：S 90、M 41、L 3。测试接缝：现有可钉 93、需新建 38、无 3。
- 唯一误报 APP1-115（Android 未知存量模式回退：无生产调用方且回退口径有注释+测试钉死）。存疑 6 条：APP1-20（缺 EEL 编译耗时定量）、APP1-52（缺登记文件信任边界定案）、APP1-64（缺 ASIO 载荷实际大小分布）、APP1-79（缺共享模式非 float32/16/32 格式实机证据）、APP1-99（缺预设携带 MilkDrop 选择定案）、APP1-124（缺 ASIO telemetry v5 只追加承诺）。
- 显著重定级：APP1-23 中→高（输出端点错误=音频链错误）；APP1-08/09/11/13 高→中；APP1-85/98/123/126/128/130/131 低→中；APP1-19/21/36/39/48/50/58/59/61/77 中→低。多条找到部分反证但核心成立，已在理由中注明中和范围。

## 确认+无需裁定+高（9 条）

- APP1-01 插件扫描 worker 裸持引擎句柄地址，destroy 可致 use-after-free
- APP1-02 pluginSlotLoad 预检 await 破坏命令全序，可 use-after-destroy
- APP1-03 APO seqlock 采纳既有奇数 seq 后奇偶永久反转
- APP1-05 params 回读从不采纳 ddcReady，本地/桥模式 DDC 永不真正生效
- APP1-10 挂载成功先恢复 A/B 后解析 status，可把旧插件 state 灌入新插件
- APP1-14 桥启动回放 channels.count 用未钳制用户原值，能力钳制被绕过
- APP1-15 Pulse operation 超时/取消后回调可能访问已释放的 Dart FFI 资源
- APP1-16 ensureVirtualSink 可把旧宽度残留 sink 误报为新宽度已建成
- APP1-23 捕获链运行中切换 WASAPI↔VAIO 输出轴不重发载荷，渲染仍去旧端点

## 确认+无需裁定+中（38 条）

- APP1-08 插件会话恢复用 File.existsSync 判存在，VST3 目录型 bundle 永不恢复
- APP1-09 插件 A/B meta 落盘路由键转换错位，重启后 hasState 全丢
- APP1-11 预检中止/编辑器关闭后 load journal 不清，正常退出被误登记 load-crash 隔离
- APP1-17 PluginManager 命令直发 _toIso 绕过就绪暂存，重启窗口命令静默丢失且槽位永久楔死
- APP1-18 dispose 无条件卸载 Linux 虚拟 sink，flutter test 会卸掉真 App 的虚拟声卡
- APP1-22 vaiostatus 自动档每帧把桥宽写回 channelsCount 手动镜像
- APP1-25 切离 sysapo 等待 detach 超时后不复查，仍并发启动第二次卸载
- APP1-27 SystemFx 参数签名漏 bassCutoff 与 EQ freqs，单独改动不触发同步
- APP1-28 EQ 曲线去重命中时不清 pending，节流尾部把旧待发曲线发进引擎
- APP1-29 Root 增强 adopt/start 异步代际守卫不全，旧完成可误杀新守望
- APP1-31 config fromJson 强转无容错，类型损坏的合法 JSON 绕过坏档隔离崩启动
- APP1-32 ParamSpec.cast 非全函数：字符串 "NaN" 放行、blob/int 坏元素可抛
- APP1-33 load/unload journal 单条覆盖，多槽并发归因丢失/误删
- APP1-34 VB 未选路或 group=-2 时 A/B/编辑器入口缺合法域守卫，下发 group:-1/-2
- APP1-35 预检超时「仍要尝试」与隔离强制重试互锁，隔离慢插件永远装不上
- APP1-38 loadPluginTables 提前置已加载，资产失败播种空名单且永不重试
- APP1-40 EqualizerAPO 多条 Preamp 被覆盖而非累加，转换电平偏高
- APP1-43 MC slider9..64 与自定义变量不随会话保存，重启回落声明默认
- APP1-44 会话插件槽位单字段类型畸形中断其后全部参数恢复
- APP1-47 启动链 _boot() 无分段兜底，任一步抛错永久转圈
- APP1-51 VAIO 断路器标记删不掉时返回 false，本会话仍自动起桥
- APP1-53 ASIO 桥死亡回收把 io 声道数重置为 2，未快照 asioCh
- APP1-54 插件镜像异步同步无代际守卫，桥停同步与再进桥/新加载互相踩踏
- APP1-56 Linux Pulse 流宽跟随只挂两条命令路径，自动档泵内改宽与 linuxreopen 漏跟
- APP1-57 setParam 失败仍写镜像并向 APO/桥派发，失败声道变更仍触发 sink/流重建
- APP1-62 Windows 捕获重采样 ratio>1 且 FIFO 浅时 drop 超过在仓帧数，深度可为负
- APP1-63 捕获块上限 4096 与 maxBlockFrames 上限 8192 不对齐，每块尾部静音并积压丢帧
- APP1-67 槽任务超时兜底同步 unload 在音频 isolate 无上界等待 lifecycle mutex
- APP1-68 空字符串清除语义在 VB/ASIO 桥被 bytes<=0 拒绝，IR/VDC/ArbMag 清除不生效
- APP1-69 三桥 load 在 ABI 校验前写缓存，校验失败后缓存毒化无法进程内恢复
- APP1-73 Pulse 输出宽度回退探测默认 sink，违反「能力只认显式实体 sink」
- APP1-75 WASAPI 进/出 COM 对象从不 Release，init 失败路径泄漏 malloc 与已取得接口
- APP1-76 WASAPI 捕获 drainInto 转换异常时不 ReleaseBuffer，包永久卡住
- APP1-78 ALSA prepare 失败后 PCM 不释放，输出侧重试 init 假成功
- APP1-123 APO MapView 失败永久放弃且泄漏句柄，未跟进 ASIO 发布者退避重试
- APP1-128 WAV 解析对畸形/空文件不设防可 RangeError，非 PCM 被当 PCM，7.1 fold 丢后环绕
- APP1-130 vizRead/pcmRead 返回值未按缓冲容量钳制，桥/引擎回归时可堆越界读
- APP1-131 桥回放不查各命令返回码，失败静默且镜像被默认值覆盖或销毁

## 逐条复查表

| ID | 结论 | 新定级 | 需裁定 | 工作量 | 测试接缝 | 一句理由 |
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
| APP1-24 | 确认 | 中 | 是 | M | 现有可钉 | capture 格不分输出轴、恒读残留 `pipelineOutputDevice` 作输出能力（state_audio_modes.dart:340-344），而 WASAPI 入+VAIO 出同属 capture 且主输出是 VAIO 端点（audio_modes.dart:210-225、state_audio_pipeline.dart:365-376），VAIO 端点声道从不入 min；镜像目标对子串语义字段（config.dart:94）只做精确匹配（state_audio_pipeline.dart:400-405），匹配不到静默无镜像。 |
| APP1-25 | 确认 | 中 | 否 | S | 需新建 | 等待循环 60×500ms 超时后不复查 `isApoOperating` 即调 `detachSystemApo()`（state_audio_pipeline.dart:149-157），在途 detach 未落定时并发第二次提权卸载成立，无代际/放弃分支中和。 |
| APP1-26 | 确认 | 中 | 是 | S | 现有可钉 | MC 版仅在键不存在时采纳声明默认（state_chain.dart:401-412），注释自称「声明变化时采纳」却无立体声版的签名变更逻辑（state_chain.dart:259-275），改默认值重应用不生效。 |
| APP1-27 | 确认 | 中 | 否 | S | 现有可钉 | `_systemFxParams` 含 `freqs`/`bassCutoff`（state_audio_android.dart:856、861），签名串唯独漏这两项（state_audio_android.dart:877-880），单独改动签名不变、700ms 同步不下发。 |
| APP1-28 | 确认 | 中 | 否 | S | 现有可钉 | 去重命中 `curve == eqResponseCurve` 时直接 return，不清 `_pendingEqCurve`/不取消 timer（state_eq.dart:638-641）；节流窗内拖回原位后 timer 仍把中间旧 pending 发进引擎（state_eq.dart:664-669）。 |
| APP1-29 | 确认 | 中 | 否 | M | 现有可钉 | adopt 等待后只查 `_disposed`、不查模式/代际即置 attached 并起轮询（state_audio_android.dart:366-383）；`_startRootEnhanced` 旧完成无条件 `stopWatcher()`（state_audio_android.dart:324-327），新守望已起时会被旧完成误杀。 |
| APP1-30 | 确认 | 中 | 是 | S | 现有可钉 | spec 为 attack [1,100]、mid.freq [200,5000]（param_schema.dart:940、1049），引擎表与 setter 为 [0.1,100]/[200,8000]（engine_param_table.h:1418、1445；state_effects.dart:774、870），预设应用经 `spec.write` 钳制（presets.dart:645）往返丢值。 |
| APP1-31 | 确认 | 中 | 否 | M | 现有可钉 | `fromJson` 全字段强转（config.dart:220-268），`load()` 在坏档隔离分支之前直接调用且无 try（config.dart:531-546、562-570），类型损坏的合法 JSON 在 AppModel 构造期（state.dart:1845）抛错崩启动。 |
| APP1-32 | 确认 | 中 | 否 | S | 现有可钉 | `cast` 对字符串 `"NaN"` 经 `double.tryParse` 放行（param_schema.dart:96-99）且 `clamp` 对 NaN 不收敛（param_schema.dart:126-128）；blob 坏元素 `(e as num)`、int 型 NaN/Infinity `toInt()` 均可抛（param_schema.dart:101、118），预设路径仅节级隔离、NaN 本身仍下发。 |
| APP1-33 | 确认 | 中 | 否 | M | 现有可钉 | load/unload journal 各只写单条 `[entry]` 覆盖（plugin_manager_tables.dart:283、501），完成清理不比对 path、整文件删除（plugin_manager_tables.dart:468-478，`path` 参数未用）；忙态守卫只 per-slot（plugin_manager_slots.dart:10），多槽并发归因丢失成立。 |
| APP1-34 | 确认 | 中 | 否 | S | 现有可钉 | UI 层部分中和（VB 无路时 A/B 锁定、插件页编辑器禁用，plugins_hero.dart:470-472、527），但入口本身无合法域守卫：`selectAb`/`resetAb`/`showEditor`/`closeEditor` 对 group=-1（VB 多总线）/-2 仍下发并落哨兵文件名（plugin_manager_ab.dart:161-216、219-233；plugin_manager_slots.dart:260-305），且链页编辑器按钮在 VB 下仍以默认 group=-1 调用（chain_plugin_slots_card.dart:197-203），对比 `setSlotChannels` 已有双守卫（plugin_manager_slots.dart:406-408）。 |
| APP1-35 | 确认 | 中 | 否 | S | 现有可钉 | 「仍要尝试」以 `skipProbe:true` 重发（plugins_page.dart:100），但隔离拦截的递归重试只传 `force:true`、丢 `skipProbe`（plugin_manager_slots.dart:19-23），隔离慢插件永远再走预检超时；`pendingProbeTimeout` 单槽覆盖且无身份（plugin_manager_tables.dart:344-348）。 |
| APP1-36 | 确认 | 低 | 否 | S | 现有可钉 | `PluginMetadata.copyWith` 不带 `hasEditor`、回落默认 true（plugin_models.dart:104、196-217），厂商归一两处调用即触发（plugin_manager_tables.dart:404、plugin_manager_events.dart:273）；`toJson` 把 bus 通道写顶层而 `fromJson` 只读 `busInfo` 子表（plugin_models.dart:320-321、344-345），往返复位 2/2——但 mainIn/Out 无 UI 消费方、仅编辑器入口误显，故降为低。 |
| APP1-37 | 确认 | 中 | 是 | S | 现有可钉 | 名单读入不去空/不小写（plugin_manager_tables.dart:148-154），空串使 `contains('')` 恒真匹配一切、大写模式对小写化 name/path 恒假（plugin_manager_tables.dart:204-211）；下发以逗号 join（plugin_manager_tables.dart:214-222），含逗号的路径/插件名（自动登记取小写路径，plugin_manager_tables.dart:748-754）被引擎拆分误伤。 |
| APP1-38 | 确认 | 中 | 否 | S | 现有可钉 | 入口即置 `_tablesLoaded=true`（plugin_manager_tables.dart:121-122），资产失败 `defaults=null` 后仍播种空名单落盘（plugin_manager_tables.dart:124-146），出厂隔离（zebra2）永久丢失且永不重试；133-145 行强转在 try 外可使整函数抛错，调用方未 await/兜底（state_events.dart:201）。 |
| APP1-39 | 确认 | 低 | 否 | S | 现有可钉 | 展开幂等早退跳过槽元数据同步（plugin_manager_tables.dart:429-433 vs 442-457），展开路径全程不 `saveCache`（对比扫描完成 plugin_manager_events.dart:34），重启回退单条；`_samePluginSource` 无条件小写（plugin_manager_tables.dart:895-897），Linux 同名异大小写互吞——影响限于列表/缓存展示与极端路径，故降为低。 |
| APP1-40 | 确认 | 中 | 否 | S | 现有可钉 | 多条 Preamp 后写覆盖先写（equalizer_apo_parser.dart:202-212），APO 顺序执行语义为累加，导入电平偏高无提示。 |
| APP1-41 | 确认 | 中 | 是 | S | 现有可钉 | 数值正则放行任意长数字串、解析不查有限性/范围，仅 `freq<=0||q<=0` 记 issue 且仍收录（equalizer_apo_parser.dart:149-159、229-250）；Infinity 使生成器 `toStringAsFixed` 抛错（rbj_biquad_generator.dart:27、194-199），调用方无 try（equalizer_apo_dialog.dart:93-106），极大 Gain/Fc≥Nyquist 在 EEL 系数里产生 Inf/NaN。 |
| APP1-42 | 确认 | 中 | 是 | S | 现有可钉 | 模板只处理 spl0 后 `spl1 = spl0`（eel_templates.dart:197-203），标题/描述未明示单声道（eel_templates.dart:177-180），套用即右声道内容丢失。 |
| APP1-43 | 确认 | 中 | 否 | S | 现有可钉 | 会话只存立体声 `lpSliderValues`、不存 `lpMcSliderValues`（session_memory.dart:104-108、302-319），参数快照仅含 MC 前 8 路（param_schema.dart:2089-2106），slider9..64 与自定义变量（state.dart:1430-1437 写入）重启回落声明默认。 |
| APP1-44 | 确认 | 中 | 否 | S | 现有可钉 | 槽位字段强转抛错只被最外层 catch 吞（session_memory.dart:351-361、461），其后 parameters 应用整体跳过（session_memory.dart:384-444）；slot/stage/channels 无范围校验即下发（state_session.dart:490-534）。 |
| APP1-45 | 确认 | 中 | 是 | S | 现有可钉 | 导入只验 schemaVersion（presets.dart:437-457），`{"schemaVersion":4}` 空 params 可入列（用户目录扫描同样只验版本，presets.dart:284-297；根目录的非空守卫 presets.dart:327-332 不覆盖此路），应用时 `_mergeDefaults` 全量复写默认（presets.dart:529-530）；`saveUserPreset` 返回值被丢弃、保存失败仍返回成功（presets.dart:456-457）。 |
| APP1-46 | 确认 | 中 | 是 | M | 现有可钉 | 节级失败只计数 `skippedSections`（presets.dart:606-611），末尾仍锚定 active、重算指纹并清 dirty（presets.dart:619-628），节内已应用的 spec 也不回滚；`loadPreset` 丢弃返回值并触发自动保存（state_session.dart:580-584），半应用状态被固化。 |
| APP1-47 | 确认 | 中 | 否 | M | 需新建 | `_boot()` 无分段 try（main.dart:214-263），storage/preload/window/AppModel 任一步抛错 `_model` 永不赋值、恒转圈（main.dart:296-300），全局 handler 只记日志不给 fatal 页/重试（main.dart:37-50）；注释称托盘失败不阻塞（main.dart:237）但 `window.init` 未兑现。 |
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
| APP1-96 | 确认 | 低 | 否 | S | 现有可钉 | 5 个哨兵确等于默认值：test/config_and_presets_test.dart:161,163,186,191,239 对 lib/core/config.dart:143,144,162,167 及 perStyle 空表，漏读回落默认测不出，违背同文件:148 自述口径；门禁假绿面窄（仅这 5 键）故仍低。 |
| APP1-97 | 确认 | 低 | 否 | S | 现有可钉 | lib/core/audio_modes.dart:131 无平台门控把 voicemeeter_api 映射为 vbcallback，Linux/Android/macOS 存量该值即得非法模式（调用方 state.dart:1868、session_memory.dart:200 均直用）；categoryForMode:136-156 无 system 分支，macOS 默认 system 落 default=pipeline 而非 platform；触发需跨平台搬配置，故低。 |
| APP1-98 | 确认 | 中 | 是 | S | 现有可钉 | lib/core/param_schema.dart:1458 getter=arbmagOn&&arbmagReady，快照/指纹随就绪态漂移：on 但未 ready 时存预设写 enable=false、再应用即丢开启意图，就绪翻转还假脏；属特定条件数据/意图丢失，故由低升中；enable 存意图还是生效态需裁定。 |
| APP1-99 | 存疑 | 低 | 是 | M | 现有可钉 | 内置半已被中和：选择时转 builtin: 可移植引用（lib/features/visualizer_page.dart:598-611，portableRefFor 见 milkdrop_preset.dart:184），存量死路径有自愈（visualizer_page.dart:285-310）；余用户文件绝对路径经 param_schema.dart:1805-1813 随预设导出、跨机失效——是否应携带及形态无定案证据，故存疑待裁定。 |
| APP1-100 | 确认 | 低 | 否 | M | 现有可钉 | lib/core/plugins/plugin_manager_slots.dart:61 卸载只 autoSaveAb 编辑器当前路，VB 其余路不逐路落盘（对照切模式 plugin_manager_slots.dart:360-375 有逐路存）；:80 的 150ms Timer 不存句柄，dispose（plugin_manager.dart:460-472）取消不了，切模式/销毁后仍发 pluginSlotUnload。 |
| APP1-101 | 确认 | 低 | 否 | S | 现有可钉 | 多个公开入口无 slot 域守卫：unloadPlugin/showEditor 索引 _editorRoute[s]（plugin_manager_slots.dart:61,288）、setInsertStage 索引 _slotStages[s]（:389-390）、onApoRestoreResult 索引 _editorBaselineReady[slot]（:187）越界即 RangeError；部分入口因 Map 存储不崩（loadPlugin:10），且现行 UI 调用方传值有界，故低。 |
| APP1-102 | 确认 | 低 | 否 | M | 现有可钉 | onPluginScanned 无条件 saveCache（plugin_manager_events.dart:33-34），_parsePluginsJson 失败只记日志保留旧表（:258-278），旧缓存被以新 scannedAt 回写（plugin_manager_cache.dart:140-145）；单条坏数据使整表 map 抛错全丢（events:269-274、cache:75-78）；loadCache 不恢复 deep（cache:55-91），下次回写 deep 被写成默认 false。 |
| APP1-103 | 确认 | 低 | 否 | M | 现有可钉 | A/B 库键=_fnv1a(path\|name) 不含 id（plugin_manager_ab.dart:18-23），同包同名异 id 串库、改名成孤儿；32 位哈希且 meta 无身份校验（:74-105 落盘不验归属）。 |
| APP1-104 | 确认 | 低 | 否 | S | 现有可钉 | 折叠表只含小写变音字母（text_collation.dart:122-147），大写变音经 :59 toLowerCase 只变小写变音、不折 ASCII，排序与小写形不一致；vendorKey:167-173 返回原大小写，厂商分组键大小写敏感（plugin_manager.dart:326）。仅展示，故低。 |
| APP1-105 | 确认 | 低 | 否 | S | 现有可钉 | _normalize 剥尾分隔符破坏根目录：/ 变空串被跳过、C:\ 变 C:（plugin_scan_dirs.dart:83）；filteredPlugins 只过滤 vst3/clap/vst2，au/lv2 不过滤（plugin_manager.dart:348-356）；无筛选时 return _plugins 内部表引用（:349,367）可被外部改。 |
| APP1-106 | 确认 | 低 | 否 | S | 现有可钉 | stftGetWindowPower 签名 2 参而 snippet 只传 1 参（eel_manual_registry.dart 中该条目 signature/snippet 不一致）；Passthrough 模板说明称含采样率安全保护，代码无此保护（eel_templates.dart:29-42）；eel_manual_test.dart 只查 snippet 非空/@init 合法，不校验参数个数。 |
| APP1-107 | 确认 | 低 | 否 | S | 现有可钉 | isFactory 由文件内容决定（presets.dart:61），listAll 读 factory/user 两目录均不按来源覆写（:265-330），用户目录文件标 factory 即删不掉（deletePreset:409）且跳过 visualizer 应用（:548）；导入路径已中和（importFromFile:453 强制 false），余手工放置面，故低。 |
| APP1-108 | 确认 | 低 | 否 | S | 现有可钉 | VisualizerStyleOverride.fromJson 非法 colorTheme 经 fromId 回落 system 而非 null（visualizer_types.dart:560-562、171-175），非法 barCount 数值固化 32（:566），覆盖表从此压住全局设置；与同函数其它字段非法回 null 口径不一致。 |
| APP1-109 | 确认 | 低 | 是 | M | 现有可钉 | 机制属实非存疑：SessionMemory.save 无大小检查（session_memory.dart:60-125，lp/lpDraft/lpMc/lpMcDraft 四份脚本全文入档），读回经 DocumentStore 4MiB 门（resource_gate.dart:53、document_store.dart:13），超限整档隔离全丢且无提示；触发需脚本总量超约 1MiB 级，故低；预算与降级策略需裁定。 |
| APP1-110 | 确认 | 低 | 否 | M | 现有可钉 | InfoBadge 气泡高度不钳制：_place 只选上下朝向不做高度上限（ui_helpers.dart:420-435），infoBubble 为普通 Text 无滚动（:621-645 附近），长文案上下均放不下时溢出屏幕且不可滚动；现行文案多为短 hint，故低。 |
| APP1-111 | 确认 | 低 | 是 | M | 现有可钉 | DefaultsLayer 三处 readAsStringSync 无大小上限且不走 ResourceGate（defaults_layer.dart:44-71），manifest 的 version/defaultsVersion 只存不用、无兼容门校验（:46-50）；builtin_dirs.json 同样无上限直读（builtin_dirs.dart:46），但其 version==1 有校验（:47）——登记「版本从不校验」仅对 defaults manifest 成立；来源为安装目录可信面，故低。 |
| APP1-112 | 确认 | 低 | 否 | S | 现有可钉 | alreadyCurrent 判定=版本戳+missingKinds 为空（resource_unpacker.dart:167-172），missingKinds 只查各 kind 目录存在/非空（:119-130 起），不查 builtin_dirs.json 存在性；登记文件被删/损坏后永不自愈，BuiltinDirs 回退空登记。 |
| APP1-113 | 确认 | 低 | 否 | S | 现有可钉 | DocumentStore.writeText 临时名固定 $path.tmp（document_store.dart:45-67）：跨进程/多 isolate 并发写同一目标互踩；tmp 为符号链接时 writeAsStringSync 跟随写入链接目标、再 rename 链接本身覆盖目标，可写到目标外；同 isolate 内同步写不交错，故低。 |
| APP1-114 | 确认 | 低 | 否 | M | 现有可钉 | 序列化兜底行手工拼 JSON、$err 未转义含引号即非法（debug_trace.dart:265-274）；_sanitize 只截断顶层字符串、嵌套 Map/List 不递归脱敏截断（:609-621）；flush 失败清 pending 且警告只发一次（:571-590，后续 flush 仍重试，故「永久静默」仅指警告）；字节计数用 chunk.length 字符数非字节数。 |
| APP1-115 | 误报 | 低 | 否 | S | 现有可钉 | 反证成立：resolve 无生产调用方（lib 内仅 availability 被用，state_audio_android.dart:268,318），回退独占是注释明示的 intentional 口径（android_processing_mode.dart:136「不可用/未知→回退独占」），且有测试钉死未知值回退与 fallbackFrom=null（test/android_processing_mode_test.dart:122-125）；「与注释矛盾」不成立，至多是死代码卫生。 |
| APP1-116 | 确认 | 低 | 否 | S | 现有可钉 | 自定义变量索引从 101 起分配不避开已占用（eel_slider_parser.dart:51,75-86），slider101+ 声明与自定义变量碰撞互相覆盖；slider0 以 idx=0 入表（:78-80 无域校验），重复声明 result[idx]= 静默覆盖（:101 起）。 |
| APP1-117 | 确认 | 低 | 否 | S | 现有可钉 | checkExtension 取全路径最后一个点（resource_gate.dart:99-106），目录名含点、文件名无扩展名时误判；readText 对目录因 File.existsSync 为 false 报 missing 而非 notFile（:112-120，未先 checkPath）；length 检查与读取间有 TOCTOU。 |
| APP1-118 | 确认 | 低 | 否 | S | 现有可钉 | paletteOf 强解包 extension<_Aura>()! 无回落（design.dart:203-204），withAuraExtension 以 extensions:[_Aura(p)] 抹掉其它 ThemeExtension（:199-200）；生产面被中和：main.dart:206 恒注入、buildAuraTheme（theme.dart:133 起）不带其它 extension，故仅组件脱离该 Theme 时可崩，低。 |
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
