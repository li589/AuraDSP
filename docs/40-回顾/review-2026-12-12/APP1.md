# APP1 审查登记 — lib/core + lib/engine + lib/main.dart

- 仓库：li589/AuraDSP，分支 feature/linux，HEAD `f40a7451`（相对 `843c9c5b` 的 62 个提交在本分区改动 11 个文件，审查时已格外注意接缝）。
- 口径：只读审查，只登记不修复。校准：高=会崩/数据错/安全/音频链错误/契约破坏；中=特定条件出错或明显维护陷阱；低=卫生问题。存疑条目标「存疑」并写清缺什么证据。同根因已合并并列全部位置。
- 计数：**高 16、中 63、低 62，共 141 条**。编号按严重度排序：APP1-01..16 高，APP1-17..79 中，APP1-80..141 低。
- 合并说明：ParamSpec.cast 接受字符串 "NaN"（两处发现并为 APP1-32）；MilkDrop 绝对路径随预设导出（并为 APP1-99）；参数 ID 字面量绕过 ParamId 单一真相（四处发现并为 APP1-140）；chcap 能力变 null 不清除旧钳制（状态层+isolate 层并为 APP1-06）；桥 status/detect 固定缓冲无扩容（并为 APP1-141）。慢 FFI 多条机制/位置不同，保留分条并交叉引用。
- 合规面确认（无问题项）：ParamSpec 声明 208 个、26 section，sections→allParams→byId 完整，无未登记/重复登记/重复 id；160 个 spec 默认值与 engine_param_table.h 及 fixture 一致；config 47 字段均有读写；effect_registry 20 stage 与默认链同集；FFI 签名逐项对照引擎/桥头文件未发现错位，ParamId 163 个字面 id 均能在引擎参数表找到；apo_param_index 345 数值槽连续无重复、字符串槽算术闭合；audio_out 外部导入仅见于 engine/ 与 platform/system/，无 F12 越界；系统库裸 soname/DLL 名交系统搜索、未写死绝对路径；未发现实体设备名硬编码（auradsp_virtual 为自有虚拟设备名）；audio_bridge.dart 分配/释放配对与 lookup 顺序无问题；bridge_death_gate.dart 窗口边界自洽。

## 高

### APP1-01 [高] 插件扫描 worker 裸持引擎句柄地址，destroy 可致 use-after-free
- 位置：app/auradsp_app/lib/engine/audio_slots.dart:90-127
- 类别：内存安全/并发与RT
- 证据：扫描 worker 只拿到引擎句柄的裸地址，无生命周期钉住、无取消/在途登记/单飞守卫；深扫期间主侧 destroy 引擎后 worker 仍以旧地址调用扫描步进。并发两次扫描还共享引擎单例 job，互相截断结果。
- 影响：深扫中切模式/退出/重建引擎即原生 UAF 崩溃；并发扫描结果残缺。
- 建议：destroy 前 join/取消在途扫描；扫描单飞合并；句柄生命周期以引用计数或代际令牌钉住。
- 需裁定：否

### APP1-02 [高] pluginSlotLoad 预检 await 破坏命令全序，可 use-after-destroy
- 位置：app/auradsp_app/lib/engine/audio_isolate.dart:1329,1341,3404,4278
- 类别：并发与RT/内存安全
- 证据：pluginSlotLoad 在预检处 await，后续 unload/切模式/shutdown 命令先行执行；shutdown 已 destroy 引擎后 probe 返回，仍以旧 handle 继续加载。离线程 editor/preset 路径同样不等 worker 收尾。
- 影响：快速连点加载+卸载/切模式/退出可对已销毁引擎调用 FFI，原生崩溃或状态错乱。
- 建议：命令串行化（队列化 await 点），或每步复验代际/存活；shutdown drain 在途命令后再 destroy。
- 需裁定：否

### APP1-03 [高] APO seqlock 采纳既有奇数 seq 后奇偶永久反转
- 位置：app/auradsp_app/lib/engine/audio_isolate_apo.dart:297,325,1169,1181
- 类别：并发与RT/契约一致性
- 证据：写入侧采纳共享块既有 seq 时若为奇数，begin/endWrite 的奇偶语义整体反转且永不自愈；写入跨度无 try/finally，NaN toInt 抛错也停在奇数。
- 影响：audiodg 内 worker 可恒拒整块（参数永不生效）或采信撕裂快照（参数撕裂）。
- 建议：采纳时归一为偶数；写入用 try/finally 保证 endWrite；数值入块前 finite 守卫。
- 需裁定：否

### APP1-04 [高] resetConfig 只换 config 对象，派生镜像不复位且退出后旧参数复活
- 位置：app/auradsp_app/lib/core/state.dart:2248,2326
- 类别：正确性/数据错
- 证据：resetConfig 仅替换 config 对象，构造期派生的 audioMode、声道、VB mask、locale/theme、ambient、托盘、pluginManager、debugMode 等镜像不复位，引擎参数不回放；dispose 无条件 SessionMemory.save(this)，默认 autoRestoreSession=true。
- 影响：「恢复出厂」后界面/引擎仍是旧值，退出重启旧参数整体复活，等于没恢复。
- 建议：按构造派生链重同步全部镜像、bump appearanceTick、回放引擎参数；加已复位闩或保存默认快照防旧会话复活。
- 需裁定：是（立即生效还是重启生效）

### APP1-05 [高] params 回读从不采纳 ddcReady，本地/桥模式 DDC 永不真正生效
- 位置：app/auradsp_app/lib/core/state/state_events.dart:477
- 类别：正确性/音频链错误
- 证据：params 回读处理 convReady 等就绪位，唯独不采纳 ddcReady；本地/桥模式加载 VDC 后 ddcReady 恒 false，自动重开条件恒假。仅 APO telemetry 路径正常。
- 影响：非 APO 模式下 DDC 开关打开也无实际处理，用户无感知。
- 建议：按 conv 同口径采纳 ddcReady 并补单测。
- 需裁定：否

### APP1-06 [高] chcap 能力变 null 时不清除 isolate 旧钳制，「跟随默认不钳」被旧值钉死
- 位置：app/auradsp_app/lib/core/state/state_audio_modes.dart:381-394；触发点 app/auradsp_app/lib/core/state/state_audio_linux.dart:57-73；app/auradsp_app/lib/engine/audio_isolate.dart:2453,3950
- 类别：正确性/音频链错误/契约一致性
- 证据：能力解析为 null（跟随默认/未知）时状态层不下发清除，isolate 无撤销钳制通道，泵 devCh 与状态层 chcap 双写覆盖。显式选 2ch 实体 sink 后改回跟随默认，isolate 仍钳 2ch；Windows 多模式切到 cap=null 范式同理。
- 影响：7.1 链被旧 2ch 钳制静默截断，违背既定能力口径；切模式后声道数与实际不符。
- 建议：null 语义拆分（哨兵/新命令清除钳制，ASIO 预置保留单独通道）；能力真相源单点化。
- 需裁定：是（null 两种语义如何拆分）

### APP1-07 [高] 会话回放手写清单漏 LiveProg MC 与 exciterEven，重启后 UI 与引擎分裂
- 位置：app/auradsp_app/lib/core/state/state_session.dart:279-291,339-342,460-468
- 类别：正确性/契约一致性
- 证据：回放清单漏 lpMcCode/lpMcEnabled/lpMcParams 与 exciterEven；stereo.bandUsed 只发真值，conv/ddc/arbmag enable 只在非空时发。
- 影响：重启/Root attach 后多声道脚本不运行、exciterEven 回默认，界面显示与引擎实际不一致。
- 建议：回放改注册表驱动，或手写清单加契约测试逐项核对全部参数。
- 需裁定：是（注册表驱动还是清单+契约测试）

### APP1-08 [高] 插件会话恢复用 File.existsSync 判存在，VST3 目录型 bundle 永不恢复
- 位置：app/auradsp_app/lib/core/state/state_session.dart:485,538-539
- 类别：正确性/契约一致性
- 证据：恢复时以 File(path).existsSync() 判插件存在，VST3 是目录型 bundle 恒 false，违背「统一 pluginPathExists」铁律。
- 影响：保存的 VST3 槽位重启后静默不恢复，无报错。
- 建议：改 pluginPathExists()；全仓 grep 同类误用一并清。
- 需裁定：否

### APP1-09 [高] 插件 A/B meta 落盘路由键转换错位，重启后 hasState 全丢
- 位置：app/auradsp_app/lib/core/plugins/plugin_manager_ab.dart:74-105
- 类别：正确性/数据错
- 证据：内存键 `slot|route` 被喂给只认磁盘键的 _routeFromKey，写盘恒落空 meta；且只写当前 slot 会覆盖同插件另一槽的 meta。
- 影响：A/B 状态保存看似成功，重启后全部丢失；双槽同插件互相覆盖。
- 建议：直接 parse route；合并旧 meta 再写；补落盘后重读测试。
- 需裁定：否

### APP1-10 [高] 挂载成功先恢复 A/B 后解析 status，可把旧插件 state 灌入新插件
- 位置：app/auradsp_app/lib/core/plugins/plugin_manager_events.dart:79-92；app/auradsp_app/lib/core/plugins/plugin_manager_ab.dart:21-27,240-262
- 类别：正确性/数据错
- 证据：挂载成功事件处理先做 A/B 恢复、后解析 status，恢复时用的是旧插件或空槽的预设库。
- 影响：换插件时旧 state 灌入新插件（参数错乱甚至插件崩溃）；冷启动不恢复。
- 建议：先解析 status 确认插件身份，再做 A/B 恢复。
- 需裁定：否

### APP1-11 [高] 预检中止/编辑器关闭后 load journal 不清，正常退出被误登记 load-crash 隔离
- 位置：app/auradsp_app/lib/core/plugins/plugin_manager_tables.dart:299-355,466-482,641-714；app/auradsp_app/lib/core/plugins/plugin_manager_slots.dart:39
- 类别：正确性/错误处理
- 证据：预检超时/崩溃中止后 load journal 不清，正常退出下次启动被误登记 load-crash 隔离；编辑器 journal 关闭回执不删，15 秒内正常退出也被登记。
- 影响：无辜插件被隔离名单误伤，用户需手动解隔离；隔离可信度受损。
- 建议：中止/关闭/正常退出路径清 journal；登记前校验 pid/心跳与退出方式。
- 需裁定：否

### APP1-12 [高] EqualizerAPO Channel/Device 作用域泄漏，中置/环绕/麦克风滤波静默应用到 L/R
- 位置：app/auradsp_app/lib/core/liveprog/equalizer_apo_parser.dart:176-196,263-281
- 类别：正确性/音频链错误
- 证据：C/LFE/RL RR/SL SR/编号声道落入 all 作用域；Device/Include/Copy 之后的命令仍按全局收录。
- 影响：导入多声道或带设备段的 APO 配置时，中置/环绕/麦克风滤波被静默应用到左右声道，音色错误且无提示。
- 建议：作用域严格解析，非 L/R 声道段跳过或整份拒绝并提示。
- 需裁定：是（多声道 APO 只抽 L/R 还是整份拒绝）

### APP1-13 [高] EqualizerAPO 滤波器语法覆盖不全，未知类型默认 PK、畸形数值默认 1000Hz
- 位置：app/auradsp_app/lib/core/liveprog/equalizer_apo_parser.dart:154-160,217-246
- 类别：正确性/契约一致性
- 证据：正则强制 Gain+Q，LS/HS/LP/HP/NO/LPQ/HPQ/AP/PEQ/BW 等官方语法无法正确解析；未知类型默认按 PK，畸形数值默认 1000Hz 静默兜底。
- 影响：常见 APO 配置导入后滤波器类型/频率悄悄变样，转换结果不可信。
- 建议：按 APO 官方语法补全类型与参数形态；无法解析的行报错跳过而非默认伪造。
- 需裁定：是（LS/HS 无 Q、Modal、AP 的映射口径）

### APP1-14 [高] 桥启动回放 channels.count 用未钳制用户原值，能力钳制被绕过
- 位置：app/auradsp_app/lib/engine/audio_isolate.dart:1407-1410,823,1017,1207
- 类别：正确性/音频链错误
- 证据：桥启动回放直接下发用户原值 channels.count，不经能力钳制；回放后无 redispatch，ASIO 同值能力短路使钳制永不补发。
- 影响：进桥后引擎宽超过设备能力，声道截断/错位；与 APP1-06 叠加时钳制状态更不可预测。
- 建议：回放跳过 channels.count，回放后统一 redispatch 钳制后生效值。
- 需裁定：否

### APP1-15 [高] Pulse operation 超时/取消后回调可能访问已释放的 Dart FFI 资源
- 位置：app/auradsp_app/lib/engine/audio_out/pulse_context.dart:273-291,353-363,412-420,468-476,556-564
- 类别：内存安全/错误处理
- 证据：runOperation 超时抛错或 operation 状态非 RUNNING 时仅 pa_operation_unref，未 pa_operation_cancel 也未等回调收尾；调用方随即在 finally 中 cb.close() 并释放 doneCell 等 malloc 单元。同一 _Session 被 probeAll 连续复用，下一次 mainloopIterate 或 disconnect 仍可能投递旧回调。另 eol!=0 一律置 done，负数错误 eol 也被当正常完成，残缺名单被当完整结果返回。
- 影响：回调写已释放内存、调用已关闭 NativeCallable，可致音频 isolate 原生崩溃；错误时残缺 sink/source/module 名单误判虚拟 sink/默认 sink/残留模块。
- 建议：取消 operation 并泵送至回调确认结束后再释放回调与单元，或延长单元生命周期至回调到达；区分 eol<0 错误与正常结束。
- 需裁定：否

### APP1-16 [高] ensureVirtualSink 可把旧宽度残留 sink 误报为新宽度已建成
- 位置：app/auradsp_app/lib/engine/audio_out/pulse_context.dart:658-675,688-748
- 类别：正确性/音频链错误
- 证据：卸载残留模块忽略 _unloadModule 返回值；加载后 loadedIdx==0xFFFFFFFF 不判失败；最后仅以 sink 名是否存在决定成功并无条件记 _virtualSinkChannels=wantCh。unloadVirtualSink 卸载失败仍清模块索引与宽度记账。
- 影响：旧 sink 未卸、新模块加载失败或同名后缀 sink 时，旧 2/6ch sink 在服却被记为目标 8ch，宽度跟随静默失效，采集按错误宽度解释。
- 建议：逐项检查 unload/load 结果；复查核对 sink 实际声道数与 channel map 而非只查名字；失败保留真实记账并返回失败。
- 需裁定：否

## 中

### APP1-17 [中] PluginManager 命令直发 _toIso 绕过就绪暂存，重启窗口命令静默丢失且槽位永久楔死
- 位置：app/auradsp_app/lib/core/state.dart:1924
- 类别：正确性/错误处理
- 证据：commandSender 直发 _toIso?.send，绕过 send() 的就绪前暂存；connecting/重启窗口命令静默丢失，而 load/unload 已乐观置 slotBusy 且无超时。
- 影响：isolate 重启窗口点加载，槽位永久 busy，只能重启 App。
- 建议：插件命令纳入就绪队列，或忙态超时自愈回滚。
- 需裁定：否

### APP1-18 [中] dispose 无条件卸载 Linux 虚拟 sink，flutter test 会卸掉真 App 的虚拟声卡
- 位置：app/auradsp_app/lib/core/state.dart:2268
- 类别：平台条件/正确性
- 证据：dispose 卸载 auradsp_virtual 未受 _testing 守卫。
- 影响：Kali 上真 App 与 flutter test 并行时，测试进程按名卸掉真 App 的虚拟 sink，音频链中断。
- 建议：if (!_testing) 再卸载。
- 需裁定：否

### APP1-19 [中] 实测延迟缓存永不失效，参数/采样率变化后仍报旧值并计入全链
- 位置：app/auradsp_app/lib/core/state.dart:2145,2100
- 类别：正确性
- 证据：haas/limiter/convolver 参数、IR 长度、采样率变化后实测延迟缓存不失效。
- 影响：延迟显示与全链合计错误，唇音同步判断被误导。
- 建议：相关 setter/资源/采样率变更时删缓存，或存样本数与参数签名校验。
- 需裁定：否

### APP1-20 [中][存疑] LiveProg 整数步进/enum 滑块拖动绕过 35ms 节流，每 tick 同步编译整段代码

**【2026-12-13 复核】存疑 → 确认**：`state.dart:1483-1487` 整数/enum 滑块走 `_sendLiveprogCodeNow`，绕过 35 ms 节流，isolate 内同步编译。仓内留档编译耗时 24–38 ms、大脚本更长（`smoke_liveprog_race.py`），且 `audio_out_wasapi.dart:211-216` 记录「一次超过一个周期的 isolate 停顿即爆音」。`b215d3e7`（共享缓冲 20 → 40 ms）是缓解不是修复。未修；修法二选一：同样走节流（整数/enum 滑块最多延迟 35 ms），或把 EEL 编译移出音频 isolate。取证见 `verify-doubtful-25-2026-12-13.md`。


**【2026-12-13 已修复】**按修法一：`setLiveprogSliderVal` 的整数/enum 分支改走 `_scheduleLiveprogCodeReload`，与浮点滑块同一套先发后补节流（35 ms）；`setLiveprogCode` 开头取消挂起的补发定时器，避免新代码已应用、旧代码的补发随后又到。`liveprog_slider_realtime_sync_test.dart` 新增 4 例（enum 窗口合并且补发末值；整数步进 5 tick → 2 次下发；一组离散滑块 → 2 次；应用新代码取消挂起补发），文件 10/10；三条变异（恢复旁路、去掉补发、去掉取消）各变红。残留：每次下发仍在音频 isolate 内同步编译，只是频次降到至多每 35 ms 一次；修法二（把 EEL 编译移出音频 isolate）是架构项，未做。

**【2026-12-14 修法二已立项（owner 裁定）】** 见 [APP1-20 修法二立项](../../90-归档/10-架构/APP1-20修法二-EEL编译移出音频isolate-立项-2026-12-14.md)：S1 App 编译 worker（`audio_slots.dart` 同型，handle 按地址传入）、S1b 桥模式、S2 引擎编译不持 `ctrl_mutex`（快速 setter 不再等编译）、S3 可选全控制离线程；含 G1–G5 验收判据与四项待裁定。开工待 owner 排期。

**【2026-12-25 已完工】** 修法二已按 owner 裁定 1A/2A/3A/4A 落地（提交 `2448ed1c`）：EEL 编译移出音频 isolate（常驻 worker + 1A 队列）、三桥同轮 worker 化、引擎编译/安装分离与 `ctrl_mutex` 收窄；实施记录见 [APP1-20 修法二实施](../../90-归档/20-执行/APP1-20修法二-EEL编译移出音频isolate-实施-2026-12-25.md)。真机编译窗口 3A 测量通过（2026-12-25；增量 0/0/0、p99 7.73 ms、writeGap max 19.52 ms ≤ 40 ms）。

- 位置：app/auradsp_app/lib/core/state.dart:1476,1488
- 类别：性能/并发与RT
- 证据：整数步进/enum 滑块拖动不走节流，每 tick 下发整段代码并在音频 isolate 同步编译。缺单次 EEL 编译耗时与 underrun 定量证据，故存疑。
- 影响：拖动时可能停泵爆音；程度待实测。
- 建议：代码下发防抖，param 通道保持实时；先实测编译耗时再定阈值。
- 需裁定：否

### APP1-21 [中] liveprogmc.code 编译失败不落 lpMcError，liveprog.paramN 被拒误记立体声错误
- 位置：app/auradsp_app/lib/core/state/state_events.dart:1015,1026
- 类别：错误处理/正确性
- 证据：错误路由按 startsWith 分流，liveprogmc.code 落入通用抑制不落 lpMcError；liveprog.paramN 被拒反被记为立体声脚本错误。
- 影响：MC 脚本编译失败无提示；立体声错误提示张冠李戴。
- 建议：按参数 ID 精确分流。
- 需裁定：否

### APP1-22 [中][存疑] vaiostatus 自动档每帧把桥宽写回 channelsCount 手动镜像
- 位置：app/auradsp_app/lib/core/state/state_events.dart:1559-1564
- 类别：正确性/契约一致性
- 证据：自动档每帧把桥宽写回 channelsCount 且不通知/不重派，违背「手动镜像保持用户上次手动值」口径；切回手动恢复的是桥宽而非用户手动值。缺 channelsCount 语义定案证据。
- 影响：手动声道记忆被桥宽污染。
- 建议：自动档只更新显示镜像，不写手动真源。
- 需裁定：是（channelsCount 是显示镜像还是手动真源）

### APP1-23 [中] 捕获链运行中切换 WASAPI↔VAIO 输出轴不重发载荷，渲染仍去旧端点
- 位置：app/auradsp_app/lib/core/state/state_audio_pipeline.dart:562-567,658-674
- 类别：正确性/音频链错误
- 证据：输出轴切换只改状态不重发捕获载荷，镜像不建立/不拆除。
- 影响：2×2 组合切换后实际出声端点与界面选择不一致。
- 建议：载荷变化时 capturerestart，或轴变化走设备变更路径。
- 需裁定：否

### APP1-24 [中] capture+VAIO 输出格能力仍按残留 WASAPI 输出轴解析，镜像目标匹配口径不一致
- 位置：app/auradsp_app/lib/core/state/state_audio_modes.dart:340-344；app/auradsp_app/lib/core/state/state_audio_pipeline.dart:391-414
- 类别：正确性/平台条件
- 证据：VAIO 输出格能力解析仍读残留 WASAPI 输出轴；默认端点空值不解析实际声道；镜像目标只精确匹配而字段语义为子串，匹配不到静默无镜像。
- 影响：能力钳制错误；监听镜像静默不建立。
- 建议：按当前输出轴解析能力；镜像匹配与字段语义统一并在匹配不到时提示。
- 需裁定：是（镜像声道是否入能力 min）

### APP1-25 [中] 切离 sysapo 等待 detach 超时后不复查，仍并发启动第二次卸载
- 位置：app/auradsp_app/lib/core/state/state_audio_pipeline.dart:143-175
- 类别：并发与RT/错误处理
- 证据：等待在途 detach 约 30 秒超时后不复查状态，仍启动第二次卸载。
- 影响：UAC 慢点即可触发双提权卸载与状态污染。
- 建议：超时放弃并通知，或无上限等待加代际校验。
- 需裁定：否

### APP1-26 [中] 多声道 LiveProg 重新应用时声明默认值变更不采纳
- 位置：app/auradsp_app/lib/core/state/state_chain.dart:391-418
- 类别：正确性
- 证据：MC 版重新应用无签名变更逻辑（立体声版有），脚本声明默认值改了也不采纳。
- 影响：UI/探针与引擎实际值脱节，改脚本默认值不生效。
- 建议：MC 跟随立体声口径做签名变更采纳。
- 需裁定：是（是否覆盖用户已调值）

### APP1-27 [中] SystemFx 参数签名漏 bassCutoff 与 EQ freqs，单独改动不触发同步
- 位置：app/auradsp_app/lib/core/state/state_audio_android.dart:849-880
- 类别：正确性/平台条件
- 证据：同步签名未含 bassCutoff 与 EQ freqs，两者单独变化时签名不变。
- 影响：Android SystemFx 模式下改低切/EQ 频点不下发，听感与界面不一致。
- 建议：签名对全量参数序列化。
- 需裁定：否

### APP1-28 [中] EQ 曲线去重命中时不清 pending，节流尾部把旧待发曲线发进引擎
- 位置：app/auradsp_app/lib/core/state/state_eq.dart:638-665
- 类别：正确性/并发与RT
- 证据：去重命中已测曲线时不清 pending/不取消 timer，节流尾部仍发送旧待发曲线。
- 影响：EQ 拖回原位后引擎收到中间旧曲线，UI 与引擎脱节。
- 建议：去重命中时作废待发并取消 timer。
- 需裁定：否

### APP1-29 [中] Root 增强 adopt/start 异步代际守卫不全，旧完成可误杀新守望
- 位置：app/auradsp_app/lib/core/state/state_audio_android.dart:315-333,366-383
- 类别：并发与RT/平台条件
- 证据：adopt 等待期切模式仍置 attached 并启动轮询；旧异步完成可误杀新守望。
- 影响：Android Root 模式快速切换后状态错乱、轮询残留或守望被误杀。
- 建议：代际与模式双查后再置状态/启动轮询。
- 需裁定：否

### APP1-30 [中] dyneq.attack/mid.freq spec 范围窄于引擎与卡片，预设往返丢值
- 位置：app/auradsp_app/lib/core/param_schema.dart:937,1046
- 类别：契约一致性/数据错
- 证据：spec min=1.0/max=5000，引擎与卡片为 0.1/8000；预设保存再应用经 spec 钳制丢值。
- 影响：dyneq 参数在预设往返后悄悄改变。
- 建议：三方范围对齐到同一真相。
- 需裁定：是（以哪边为准；旧定案称保留收窄但与现行卡片矛盾）

### APP1-31 [中] config fromJson 强转无容错，类型损坏的合法 JSON 绕过坏档隔离崩启动
- 位置：app/auradsp_app/lib/core/config.dart:219-268,531-546
- 类别：错误处理/正确性
- 证据：fromJson 对字段强转，类型损坏但 JSON 合法时抛错绕过坏档隔离，在构造期崩启动；枚举与数值范围亦无校验。
- 影响：配置档被外部改坏一字段即无法启动，且无自愈。
- 建议：安全取值逐字段回落默认，或 load 包 try 走隔离。
- 需裁定：否

### APP1-32 [中] ParamSpec.cast 非全函数：字符串 "NaN" 放行、blob/int 坏元素可抛
- 位置：app/auradsp_app/lib/core/param_schema.dart:92-133；app/auradsp_app/lib/core/presets.dart:635-657
- 类别：正确性/错误处理
- 证据：cast 对字符串 "NaN" 解析为 NaN 并穿过钳位；blob/int 坏元素转换可抛错。预设应用路径因此使指纹/会话保存抛错。
- 影响：恶意/损坏预设可使应用/保存崩溃或把 NaN 下发引擎。
- 建议：非有限值回落默认；转换包 try 逐项容错。
- 需裁定：否

### APP1-33 [中] load/unload journal 单条覆盖，多槽并发归因丢失/误删
- 位置：app/auradsp_app/lib/core/plugins/plugin_manager_tables.dart:267-288,466-523
- 类别：正确性/并发与RT
- 证据：journal 只存单条，多槽并发加载互相覆盖；完成清理不比对 path，可删掉他人条目。
- 影响：崩溃归因错位，无辜插件被隔离或真凶漏网（与 APP1-11 叠加）。
- 建议：多条目按 slot/path+id 增删。
- 需裁定：否

### APP1-34 [中] VB 未选路或 group=-2 时 A/B/编辑器入口缺合法域守卫，下发 group:-1/-2
- 位置：app/auradsp_app/lib/core/plugins/plugin_manager_ab.dart:133-216；app/auradsp_app/lib/core/plugins/plugin_manager_slots.dart:260-305
- 类别：正确性/错误处理
- 证据：selectAb/resetAb/showEditor/closeEditor 在未选路/group=-2 时仍下发 loadPresetG group:-1/-2 并落盘哨兵文件名。
- 影响：引擎收到非法 group；落盘哨兵文件污染预设库。
- 建议：入口统一 group 合法域守卫。
- 需裁定：否

### APP1-35 [中] 预检超时「仍要尝试」与隔离强制重试互锁，隔离慢插件永远装不上
- 位置：app/auradsp_app/lib/core/plugins/plugin_manager_slots.dart:19-50；app/auradsp_app/lib/core/plugins/plugin_manager_tables.dart:344-365
- 类别：正确性/错误处理
- 证据：递归重试丢 skipProbe；pending 单槽覆盖且身份不清。
- 影响：被隔离的慢插件即使用户强制重试也永远走预检超时，装不上。
- 建议：透传 skipProbe；pending 带身份清除。
- 需裁定：否

### APP1-36 [中] PluginHostStatus copyWith 丢 hasEditor、busInfo 序列化不对称
- 位置：app/auradsp_app/lib/core/plugins/plugin_models.dart:196-218,293-347
- 类别：正确性/契约一致性
- 证据：copyWith 不带 hasEditor，headless 插件变有编辑器；toJson/fromJson 的 busInfo 结构不对称，往返后总线声道复位 2/2。
- 影响：编辑器入口误显；总线声道配置往返丢失。
- 建议：补字段并同构序列化，补往返测试。
- 需裁定：否

### APP1-37 [中] 隔离名单读入不规范化：空串模式匹配一切、大写恒假、含逗号名被引擎拆分误伤
**【2026-12-28 残余已修：close／open 名单的读入、资产播种与落盘三处统一走规范化（trim／小写／去空／去重，非字符串丢弃）——空串在引擎侧匹配一切，大写或带空白的模式永不命中，此前只有保存侧去了空串、手改过的配置原样进内存。含逗号模式的处置（转义还是拒绝）仍待裁定，见待处理列表 §1.5】**
- 位置：app/auradsp_app/lib/core/plugins/plugin_manager_tables.dart:148-162,203-223,245-264
- 类别：正确性/安全
- 证据：名单读入不做规范化：空串模式匹配一切插件；大写模式恒不匹配；含逗号插件名下发被引擎按逗号拆分。
- 影响：空串一条可隔离全部插件；含逗号名误伤同名前缀插件。
- 建议：读入规范化（去空、统一大小写口径）；逗号模式转义或拒绝。
- 需裁定：是（逗号模式处置口径）

### APP1-38 [中] loadPluginTables 提前置已加载，资产失败播种空名单且永不重试
- 位置：app/auradsp_app/lib/core/plugins/plugin_manager_tables.dart:120-170
- 类别：错误处理/正确性
- 证据：函数入口即置已加载标志；资产读取失败时播种空名单并落盘，出厂隔离名单永久丢失；强转在 try 外可使整函数抛错。
- 影响：一次资产读失败即永久失去出厂隔离保护，问题插件可致崩溃。
- 建议：成功后置位；失败不播种；安全解析。
- 需裁定：否

### APP1-39 [中] 预检展开幂等早退跳过槽同步且结果不落缓存；_samePluginSource 无条件小写
- 位置：app/auradsp_app/lib/core/plugins/plugin_manager_tables.dart:422-464
- 类别：正确性/平台条件
- 证据：展开幂等早退跳过槽同步，展开结果不 saveCache；路径比较无条件小写，Linux 同名异大小写路径互吞。
- 影响：槽状态与展开结果不一致；Linux 上两个仅大小写不同的插件被当同一个。
- 建议：早退前槽同步、展开后 saveCache；大小写折叠仅 Windows。
- 需裁定：否

### APP1-40 [中] EqualizerAPO 多条 Preamp 被覆盖而非累加，转换电平偏高
- 位置：app/auradsp_app/lib/core/liveprog/equalizer_apo_parser.dart:198-215
- 类别：正确性/音频链错误
- 证据：多条 Preamp 后写覆盖先写，APO 语义为累加。
- 影响：导入配置电平偏高，可能削波。
- 建议：分声道累加 Preamp。
- 需裁定：否

### APP1-41 [中] APO 数值无有限性/范围守卫，Infinity 使生成器抛错、极大 Gain 产生 NaN 系数
- 位置：app/auradsp_app/lib/core/liveprog/equalizer_apo_parser.dart:149-160,198-246；app/auradsp_app/lib/core/liveprog/rbj_biquad_generator.dart:27-30,194-220,229-382
- 类别：正确性/错误处理
- 证据：数值解析不查有限性/范围；Infinity 可使 biquad 生成器抛错，极大 Gain 产生 NaN 系数，Fc≥Nyquist 不钳。
- 影响：畸形 APO 文件导入崩溃或生成 NaN 系数下发引擎。
- 建议：解析层有限性与范围守卫，超限钳制或报错跳过。
- 需裁定：是（产品接受范围）

### APP1-42 [中] 三频段分频 EEL 模板只处理 spl0 后 spl1=spl0，立体声塌缩为左声道
- 位置：app/auradsp_app/lib/core/liveprog/eel_templates.dart:174-203
- 类别：正确性
- 证据：模板仅对 spl0 做分频处理后把 spl1 赋为 spl0，说明未明示单声道。
- 影响：用户套用模板后右声道内容丢失，立体声变双单声道。
- 建议：双声道分别处理，或明示单声道示范。
- 需裁定：是（是否故意单声道示范）

### APP1-43 [中] MC slider9..64 与自定义变量不随会话保存，重启回落声明默认
- 位置：app/auradsp_app/lib/core/session_memory.dart:102-108,302-320
- 类别：正确性/数据错
- 证据：会话只存立体声 slider，MC slider9..64 与自定义变量不落盘。
- 影响：多声道脚本调好的参数重启全丢。
- 建议：新增 lpMcSliderValues 持久化（注意哨兵表登记）。
- 需裁定：否

### APP1-44 [中] 会话插件槽位单字段类型畸形中断其后全部参数恢复
- 位置：app/auradsp_app/lib/core/session_memory.dart:346-383,385-446,471
- 类别：错误处理/数据错
- 证据：槽位字段强转抛错中断整个恢复流程；slot/stage/channels 无范围校验。
- 影响：一处损坏使后续全部参数不恢复；越界值可下发引擎。
- 建议：逐槽容错；数值钳制到合法域。
- 需裁定：否

### APP1-45 [中] 预设导入只验版本，空预设可入列且应用时全量复写默认；保存失败仍返回成功
**【2026-12-28 已修：导入闸与列表闸同口径——源文件没有非空 `name` 的直接拒绝。此前 `fromJson` 给缺名文件补 `Unnamed`，`{"schemaVersion":4}` 会以「Unnamed」入列，点一下全量恢复默认。空 `params` 核实为合法形态（应用走 fullRewrite 合并默认，等于「恢复出厂」），保留并在导入时记一条日志；保存失败返回 null 早已如此】**
- 位置：app/auradsp_app/lib/core/presets.dart:53-65,291-330,437-463
- 类别：正确性/错误处理
- 证据：导入仅验 schemaVersion，{"schemaVersion":4} 空预设可入列，应用时全量复写默认；保存失败仍返回成功。
- 影响：误导入空文件一键清掉全部调音；保存失败用户无感知。
- 建议：校验参数非空与结构；保存失败如实返回错误。
- 需裁定：是（空参数预设是否允许）

### APP1-46 [中] 预设应用半节失败仍锚定 active 且 presetDirty=false，半应用状态被自动保存固化
- 位置：app/auradsp_app/lib/core/presets.dart:586-628
- 类别：正确性/数据错
- 证据：某 section 应用失败后仍设置 active 预设并清 dirty，自动保存把半应用状态固化。
- 影响：预设与实际参数不一致且被持久化，难以察觉。
- 建议：失败时不锚定 active、保持 dirty 并提示。
- 需裁定：是（整节回滚/整份拒绝/部分应用提示）

### APP1-47 [中] 启动链 _boot() 无分段兜底，任一步抛错永久转圈
- 位置：app/auradsp_app/lib/main.dart:214-245,288
- 类别：错误处理
- 证据：storage/preload/window 任一步抛错即停在启动画面，无 fatal 页/重试；注释称 window 失败不阻塞但代码未兑现。
- 影响：环境异常时 App 无声卡死，用户无任何提示。
- 建议：分段兜底，非关键步失败降级继续，关键步失败给 fatal 页与重试。
- 需裁定：否

### APP1-48 [中] path_memory 读失败后整档覆盖其余槽位，写失败后同值调用永不补写
- 位置：app/auradsp_app/lib/core/path_memory.dart:73-82,108-116
- 类别：数据错/错误处理
- 证据：读失败后 _dirs={}，下一次 setDir 整档覆盖其余槽位；写失败后内存已是新值，同值调用因去重永不补写。
- 影响：一次读失败丢全部路径记忆；写失败永久不落盘。
- 建议：损坏隔离/禁覆盖；写失败置 dirty 下次重试。
- 需裁定：否

### APP1-49 [中] EEL 对齐改写全部同名赋值且把 displayName 当变量名，可能静默改脚本语义并落盘
**【2026-12-28 复核改列裁定：「把 displayName 当变量名」是有意设计——脚本约定 `slider1:0<0,18,1{…}>dPreset` 配 `@init` 里的 `dPreset = 18;`，宿主据此把滑块值写回脚本变量（`liveprog_slider_realtime_sync_test` 9 条用例钉住，删掉候选即全红）。「只改写 @init」会改变存量脚本语义，未动，见待处理列表 §1.5】**
- 位置：app/auradsp_app/lib/core/eel_slider_parser.dart:162-197
- 类别：正确性/数据错
- 证据：对齐逻辑改写脚本中全部同名赋值，并以 displayName 作为变量名匹配。
- 影响：用户脚本语义被静默改写并持久化，难以回溯。
- 建议：改写范围收紧到声明行/确切变量，改写前备份或提示。
- 需裁定：是（收紧范围是否破坏存量脚本）

### APP1-50 [中] 错误脱敏只认 Windows 盘符路径，Unix/UNC 路径直达 UI
- 位置：app/auradsp_app/lib/core/engine_error_map.dart:98-116
- 类别：安全
- 证据：scrub 只处理 Windows 盘符路径，Unix/UNC/正斜杠盘符与 subject 中绝对路径未脱敏。
- 影响：错误提示/截图分享时泄漏本地目录结构与用户名。
- 建议：补全各形态绝对路径 scrub。
- 需裁定：否

### APP1-51 [中] VAIO 断路器标记删不掉时返回 false，本会话仍自动起桥
- 位置：app/auradsp_app/lib/core/vaio_boot_guard.dart:33-44
- 类别：正确性/错误处理
- 证据：标记存在但删除失败时函数返回 false（视为未布防），自动起桥照常进行。
- 影响：崩溃循环防护在标记删不掉时失效，正是防护最需要的场景。
- 建议：标记存在即跳过自动起桥，删除失败只记日志。
- 需裁定：否

### APP1-52 [中][存疑] builtin_dirs rel 未做穿越校验，../ 可把插件扫描目录指到安装根外

**【2026-12-13 复核】存疑 → 误报（证伪）**：登记文件只从安装目录读（`builtin_dirs.dart:37-44`），`rel` 由打包器固定生成；能改写它的人已具备安装目录写权限。而「扫描目录在安装根之外」本就是用户经 UI 可做的既有能力（`state_session.dart:108-119`）。没有被绕过的信任边界；`../` 校验至多是加固项。取证见 `verify-doubtful-25-2026-12-13.md`。

- 位置：app/auradsp_app/lib/core/io/builtin_dirs.dart:39-69
- 类别：安全/正确性
- 证据：rel 未校验穿越，../ 可越出安装根；空 rel 登记根身；首根损坏/空表遮蔽后续候选根。缺登记文件信任边界定案，故存疑。
- 影响：登记文件被篡改时扫描目录可被引导到任意位置加载插件。
- 建议：rel 规范化后校验位于安装根内；候选根逐个尝试。
- 需裁定：是（登记目录是否必须位于安装根内）

### APP1-53 [中] ASIO 桥死亡回收把 io 声道数重置为 2，未快照 asioCh
- 位置：app/auradsp_app/lib/engine/audio_isolate.dart:1296,1025
- 类别：正确性
- 证据：回收时 source 已 null，asioCh 未快照，io 声道数回落 2。
- 影响：ASIO 桥死亡后声道数错误，多声道链被压成立体声且状态误报。
- 建议：桥启动时快照 asioCh，回收用快照恢复。
- 需裁定：否

### APP1-54 [中] 插件镜像异步同步无代际守卫，桥停同步与再进桥/新加载互相踩踏
- 位置：app/auradsp_app/lib/engine/audio_isolate.dart:759,466-493,912,1106,2877-2895
- 类别：并发与RT/正确性
- 证据：镜像同步异步完成无代际校验；被拒 load 清镜像毁配置。
- 影响：快速进出桥/连点加载时镜像与实际插件状态不一致，配置丢失。
- 建议：代际号守卫；区分 not-accepted 与真失败，后者才清镜像。
- 需裁定：否

### APP1-55 [中] 多处慢同步 FFI/解码仍在音频 isolate 执行停泵
- 位置：app/auradsp_app/lib/engine/audio_isolate.dart:440,974,1460,1951,2023,2148,2505,2562,2595,2823,2977,3107,3151,3267,3339
- 类别：并发与RT/性能
- 证据：APO save/loadPreset、桥插件命令、文件解码、getParams、setParamStr 编译、ASIO detect、四槽同步卸载等慢操作在音频 isolate 同步执行，违背「慢 FFI 离线程」铁律。交叉引用 APP1-66、APP1-70。
- 影响：操作期间泵停摆，爆音/断流；插件挂死时全链冻结。
- 建议：本地路径离线程化；桥路径按优先级排期。
- 需裁定：是（桥路径离线程优先级）

### APP1-56 [中] Linux Pulse 流宽跟随只挂两条命令路径，自动档泵内改宽与 linuxreopen 漏跟
- 位置：app/auradsp_app/lib/engine/audio_isolate.dart:613,1403,2246,2461,3995
- 类别：正确性/音频链错误
- 证据：宽度跟随只在两条命令路径触发；自动档泵内改宽、linuxreopen 不触发 follow。
- 影响：7.1 出口可被截成 FL/FR，宽度跟随在自动档下失效。
- 建议：引擎宽变化统一收口触发 follow。
- 需裁定：否

### APP1-57 [中] setParam 失败仍写镜像并向 APO/桥派发，失败声道变更仍触发 sink/流重建
- 位置：app/auradsp_app/lib/engine/audio_isolate.dart:1407-1433,1395-1404
- 类别：正确性/错误处理
- 证据：setParam 返回失败后镜像照写、派发照发；与 setParamStr 口径不一致。
- 影响：镜像与引擎实际分裂，后续回放/派发以错误值为准；无谓重建音频流。
- 建议：成功才记镜像/发布/跟随。
- 需裁定：否

### APP1-58 [中] VAIO 自愈重试在 WASAPI 也起不来时无限 5 秒循环，绕过 BridgeDeathGate
- 位置：app/auradsp_app/lib/engine/audio_isolate.dart:1187-1192
- 类别：错误处理/性能
- 证据：自愈重试无上限/退避，且不经 BridgeDeathGate 计数。
- 影响：设备环境持续异常时无限重试耗电耗 CPU，日志刷屏。
- 建议：重试上限与指数退避，纳入死亡门计数。
- 需裁定：是（重试上限/退避参数）

### APP1-59 [中] APO 文件效果发布序号由字符串槽总数推导，追加新槽即错位
- 位置：app/auradsp_app/lib/engine/audio_isolate_apo.dart:365
- 类别：契约一致性/维护陷阱
- 证据：发布序号 = 字符串槽总数推导值，参数块追加新字符串槽时序号整体错位，长度字段写错位置。
- 影响：下次参数块扩展即静默写坏文件效果发布，APO 侧读到错位长度。
- 建议：生成表钉死 id→序号槽映射。
- 需裁定：否

### APP1-60 [中] APO 中转两级缓存不失效，同路径换内容不更新、副本被删仍发布悬空路径
- 位置：app/auradsp_app/lib/engine/audio_isolate_apo.dart:171-173；app/auradsp_app/lib/engine/apo_transit.dart:430,534,564-595
- 类别：正确性/数据错
- 证据：中转缓存以路径为键不校验内容/存在性；同路径文件换内容不更新，副本被 GC/外部删除仍发布旧路径。
- 影响：APO 侧加载旧 IR/VDC 或悬空路径回退透传，用户无感知。
- 建议：发布前校验副本存在性；内容哈希参与缓存键。
- 需裁定：是（同路径热更新要求；存在性部分为纯 bug）

### APP1-61 [中] apo_transit 扩展名取全路径最后一个点，目录带点生成嵌套 dest
- 位置：app/auradsp_app/lib/engine/apo_transit.dart:76-83,416,425-429,519,529-533
- 类别：正确性
- 证据：扩展名从全路径最后一个点取，目录名带点时 dest 变嵌套路径；isTransitPath 不验存在性/目录。
- 影响：中转文件落错位置或发布目录路径，APO 加载失败。
- 建议：basename 白名单取扩展名；isTransitPath 验存在性与文件类型。
- 需裁定：否

### APP1-62 [中] Windows 捕获重采样 ratio>1 且 FIFO 浅时 drop 超过在仓帧数，深度可为负
- 位置：app/auradsp_app/lib/engine/audio_isolate_windows.dart:106-137,182-200
- 类别：正确性/音频链错误
- 证据：drop 数量未按 FIFO 在仓帧数钳制，深度可为负并覆盖未读帧。
- 影响：捕获音频错位/重复/丢失，环形缓冲状态污染。
- 建议：drop 钳制到在仓帧数。
- 需裁定：否

### APP1-63 [中] 捕获块上限 4096 与 maxBlockFrames 上限 8192 不对齐，每块尾部静音并积压丢帧
- 位置：app/auradsp_app/lib/engine/audio_isolate_windows.dart:31,92；app/auradsp_app/lib/engine/audio_isolate.dart:214-218
- 类别：正确性/契约一致性
- 证据：捕获缓冲按 4096 建，配置 maxBlockFrames>4096 时超出部分每块尾部静音并积压丢帧。
- 影响：大块配置下捕获音频周期性静音缺口。
- 建议：按 max 建缓冲或分段消费。
- 需裁定：否

### APP1-64 [中][存疑] ASIO 参数载荷 8127B 按字母序截断丢尾，graph.order 恒最先丢

**【2026-12-13 复核】仍存疑**：截断机制属实（`audio_isolate_asio.dart:47-74`、`:222-234`）；静态估算全量载荷 7.0–11.3 KB，跨过 8127 上限，取决于真实镜像的浮点文本长度。需要实测截断前的 `bytes.length` 分布。取证见 `verify-doubtful-25-2026-12-13.md`。


**【2026-12-13 复核】转正（低）**：写了宿主侧测量 `asio_params_payload_size_test.dart`（镜像取自真实 `replaySessionToEngine` 下发清单与 13 份出厂预设，序列化走真实 `serializeAsioParamPayload`）。cap = 8127：出厂会话回放 155 条 / 2876 字节（float32 展开 3104）；出厂预设最大 3657 字节（展开 3971）；出厂预设并集 193 条 / 3878 字节，叠加两套脚本各 56 个滑块 7556 字节、各 64 个滑块 8132 字节（超 5）；出厂预设叠加各 64 个滑块最大 8225 字节，13 份里 2 份超限；上界 331 条 / 9026 字节，丢 38 条且 `graph.order` 恒在其中。结论：日常配置远低于上限，触发条件是「两套 Liveprog 脚本同时用满 64 个滑块且会话较满」——极端但可达。修法三选一待裁定：载荷里把 `graph.order` 放首位、超限改显式报错、扩块（驱动契约变更）。

**【2026-12-14 已修复（只改 App 侧，owner 裁定）】** 驱动契约未动。`serializeAsioParamPayload` 把 `graph.order` 提到载荷首位（此前排末尾、超限必丢）；新增 `packAsioParamPayload`（cap 内最后一个 `;` 处截断并报出被丢 id，写入字节与旧规则逐字节一致）与 `AsioTruncationRun`（每段超限只在段首报一次）；`flushAll` 截断时点名进日志，段首经`asioPayloadTruncated` 事件由状态层 `postNotice` 提示。`asio_params_payload_size_test.dart` 7 例的上界为 9026 字节、丢 41 条（shelf/spatial/stereo/tube/visualizer，不含 `graph.order`）；`smoke_asio_string_params.py` 补 4 条源码接线 + 2 条反向自检；7 条变异各变红。

- 位置：app/auradsp_app/lib/engine/audio_isolate_asio.dart:49-72,228-235
- 类别：契约一致性/数据错
- 证据：载荷超限按字母序截断，graph.order 追加最后恒最先被丢，状态层无感知。缺载荷实际大小分布证据，故存疑。
- 影响：ASIO 模式下链顺序不下发，处理顺序与界面不一致且无提示。
- 建议：扩块或分片；至少截断时报错并优先保留 graph.order。
- 需裁定：是（扩块/分片契约版本）

### APP1-65 [中] 捕获失效后 active 仍按 _capture!=null 报 true，UI 显示已建立但恒静音
**【2026-12-28 已修：`active` 判据并入采集源自己的 `failed` 标志（两种采集源都是先置位再回调 onFailed）——Linux `_statusEvent` 与 Windows `active` 取值器同口径；失效后 `reportStatus`（设置页打开／isolate 就绪）不再翻回「已建立」。自动恢复未做（现有口径：capture-lost 提示用户重选模式），见待处理列表 §1.5】**
- 位置：app/auradsp_app/lib/engine/audio_isolate_linux.dart:349,399-401；app/auradsp_app/lib/engine/audio_isolate_windows.dart:297-300
- 类别：错误处理/正确性
- 证据：捕获 failed 后 active 判据不含 failed 标志。
- 影响：用户看到「已建立」却恒静音，排查方向被误导。
- 建议：active 判据加 failed；失效时上报并尝试恢复。
- 需裁定：是（自动恢复策略）

### APP1-66 [中] Linux PA probe/applyMode、Windows reinitOutput、APO 文件中转同步阻塞泵 isolate
- 位置：app/auradsp_app/lib/engine/audio_isolate_linux.dart:307-356,399-401,440-475；app/auradsp_app/lib/engine/audio_isolate_windows.dart:340-355；app/auradsp_app/lib/engine/audio_isolate_apo.dart:421,488
- 类别：并发与RT/性能
- 证据：平台 isolate 内多处同步阻塞调用在泵线程执行。交叉引用 APP1-55。
- 影响：探测/模式切换/中转期间爆音断流。
- 建议：缓存 TTL、异步化探测、异步中转。
- 需裁定：是（架构取舍）

### APP1-67 [中] 槽任务超时兜底同步 unload 在音频 isolate 无上界等待 lifecycle mutex
- 位置：app/auradsp_app/lib/engine/audio_slots.dart:221-245
- 类别：并发与RT
- 证据：超时兜底在音频 isolate 同步 unload，等待同一 lifecycle mutex 无上界；插件挂死时 timedOut 事件都发不出。
- 影响：插件挂死即泵停摆，超时机制失效。
- 建议：worker 执行兜底或 try-lock 强制收口。
- 需裁定：否

### APP1-68 [中] 空字符串清除语义在 VB/ASIO 桥被 bytes<=0 拒绝，IR/VDC/ArbMag 清除不生效

**【2026-12-13 已修复】** VB 桥入口 `vb_set_param_str` 与字符串镜像 `StrMirrorSet`、ASIO 桥入口 `asio_set_param_str` 把 `bytes<=0` 放宽为 `bytes<0`：空串（bytes==0）作为显式清除透传给引擎，负长度与空指针仍拒；isolate `setParamStr` 派发点的桥回执判读改走 `bridgeSetParamStrOk`（原先把 ASIO/VAIO 的成功回执也当异常打日志）；`aurabridge.h` 契约注释同步。Dart 侧计数判读此前已由 APP1-131 修掉。验证：`smoke_vm_bridge` / `smoke_asio_bridge` / `smoke_vaio_bridge` 新增空串清除断言（修前红：回 -2、IR 仍挂着；只放开入口不放镜像时，VB 一次 CHANGE 重建后 IR 复活），修后三桥全绿；`bridge_replay_test` 新增派发点守卫。修于 `3bf471cc`。

- 位置：app/auradsp_app/lib/engine/bridge_manager.dart:318-326,509
- 类别：正确性/契约一致性
- 证据：桥侧以 bytes<=0 判失败，空字符串清除被拒；回放计数混淆 VB 0=失败与 ASIO/VAIO 0=成功。
- 影响：桥模式下清除文件效果不生效且镜像分裂；回放成功计数失真。
- 建议：桥侧放行 bytes==0 为清除；计数按桥分别判读。
- 需裁定：否

### APP1-69 [中] 三桥 load 在 ABI 校验前写缓存，校验失败后缓存毒化无法进程内恢复
- 位置：app/auradsp_app/lib/engine/audio_vaio_bridge.dart:36-46；app/auradsp_app/lib/engine/audio_vbridge.dart:54-64；app/auradsp_app/lib/engine/audio_abridge.dart:36-46
- 类别：错误处理/正确性
- 证据：load 先写缓存后校验 ABI，校验失败缓存已毒化；且不验核心符号在场。
- 影响：换正确 DLL 也无法在进程内恢复，必须重启 App。
- 建议：校验后写缓存；失败清缓存试下一候选；校验核心符号。
- 需裁定：否

### APP1-70 [中] 桥模式插件 load/unload 与镜像回放同步慢 FFI 无超时
- 位置：app/auradsp_app/lib/engine/bridge_plugin_ffi.dart:207-222；app/auradsp_app/lib/engine/bridge_manager.dart:523-574
- 类别：并发与RT
- 证据：桥插件命令与回放在音频 isolate 同步执行无超时。交叉引用 APP1-55。
- 影响：插件挂死楔死音频 isolate，全链冻结。
- 建议：worker 隔离或桥 async ABI。
- 需裁定：是（worker 隔离还是桥 async ABI）

### APP1-71 [中] WAV 同步整文件读入无大小上限，多声道解两遍停泵
- 位置：app/auradsp_app/lib/engine/audio_wav.dart:14-46
- 类别：性能/并发与RT
- 证据：整文件同步读入无上限，多声道解码两遍，峰值内存高。
- 影响：大 WAV 文件源加载时停泵爆音，极端情况 OOM。
- 建议：大小上限与离线程解码。
- 需裁定：是（大小上限）

### APP1-72 [中] 残留虚拟模块与 loopback 源按子串识别，可能误卸/误选他人设备
- 位置：app/auradsp_app/lib/engine/audio_out/pulse_context.dart:27-54,588-627,754-756
- 类别：正确性/平台条件
- 证据：残留模块判定为 arg.contains(virtualSinkName)||arg.contains(virtualSinkDescription)，未解析 sink_name= 完整 token；loopback 源判定为名字含 loopback/snd_aloop 且首个 .monitor 胜出，/proc/asound/cards 只查子串 Loopback。
- 影响：auradsp_virtual2 或描述偶含该词的他人 module-null-sink 可能被卸载；无关 loopback 源抢选为 driver 采集源，串音/静音/破坏他人虚拟设备。
- 建议：解析模块参数精确比较 sink_name token；loopback 源结合卡身份配对筛选，多候选不按枚举顺序取首个。
- 需裁定：是（多张 Loopback 卡并存时选择口径）

### APP1-73 [中] Pulse 输出宽度回退探测默认 sink，违反「能力只认显式实体 sink」
- 位置：app/auradsp_app/lib/engine/audio_out/audio_out_factory.dart:19-42；app/auradsp_app/lib/engine/audio_out/audio_out_linux.dart:140-155；app/auradsp_app/lib/engine/audio_out/pulse_context.dart:424-437
- 类别：正确性/平台条件/契约一致性
- 证据：工厂 requestedChannels<=0 时传 null，PulseAudioOut.init 随即调用 defaultSinkChannels()，不看已显式选定的 device；探测不排除默认 sink 就是 auradsp_virtual 本人。
- 影响：显式选 2ch 实体 sink、默认 8ch 虚拟 sink 时输出按 8ch 开并上报 channels=8 污染钳制；反之显式 8ch 被默认 2ch 压成立体声；跟随默认且默认即虚拟 sink 等于量自己宽度。
- 建议：显式 sink 只查该 sink 宽度；跟随默认不以默认 sink 宽度作能力；探测排除虚拟 sink 本人。
- 需裁定：否

### APP1-74 [中] Pulse/ALSA 不等宽写出未做显式声道映射，多声道内容整组清零
- 位置：app/auradsp_app/lib/engine/audio_out/audio_out_linux.dart:245-282；app/auradsp_app/lib/engine/audio_out/audio_out_alsa.dart:154-198,202-246
- 类别：正确性/音频链错误
- 证据：两实现仅处理等宽直拷、目标 2ch 取 FL/FR，其余落入「源为立体声」分支只写前两声道补零：8→6 清掉 C/LFE/SL/SR，6→4 清掉应落后置对的 SL/SR，4→6/8 的 BL/BR 不落位。WASAPI 侧已有 wasapiInverseChannelMap，Linux 两路未对齐。
- 影响：源宽与设备宽不一致且目标非 2ch 时环绕/中置/LFE 静默丢失。
- 建议：抽共享引擎序散射/下混表覆盖 2/4/6/8 全部组合，ALSA 8ch SL/SR↔BL/BR 置换并入同一表并补组合测试。
- 需裁定：是（6→4 时 SL/SR 是否等同 BL/BR、8→6 是否丢 BL/BR 的下混口径）

### APP1-75 [中] WASAPI 进/出 COM 对象从不 Release，init 失败路径泄漏 malloc 与已取得接口
- 位置：app/auradsp_app/lib/engine/audio_out/audio_out_wasapi.dart:240,289-318,414-428,476-502；app/auradsp_app/lib/engine/audio_out/audio_in_wasapi.dart:97,137-187,211-229,299-335
- 类别：内存安全/错误处理
- 证据：两文件无 COM Release（vtable 索引 2）与 CoUninitialize，也无 dispose；enumerator/device/client/renderClient/captureClient 终身不释放。多处 _hr 抛错点位于 malloc.free 之前，失败泄漏指针单元及已取得 COM 接口。mix.raw 在源格式内存释放后仍保留悬垂指针（当前仅读标量，潜在 UAF 面）。
- 影响：端点失效重建、捕获链反复 attach/detach、回滚重试逐次泄漏 COM 引用与小块内存。
- 建议：补幂等 dispose 逆序 Release；init 全程 try/finally 配对；WavFormatEx 复制标量后不保留 raw。
- 需裁定：否

### APP1-76 [中] WASAPI 捕获 drainInto 转换异常时不 ReleaseBuffer，包永久卡住
- 位置：app/auradsp_app/lib/engine/audio_out/audio_in_wasapi.dart:411-463
- 类别：错误处理/正确性
- 证据：GetBuffer 成功后逐帧写入无 try/finally，releaseBufferFn 只在正常结束调用；frames>packet 或 out 容量不足抛错时缓冲不交还。注释称「转立体声」实际按 mix.channels 全宽写出，契约表述与实现不一致。
- 影响：一次异常后后续 GetBuffer 持续 AUDCLNT_E_OUT_OF_ORDER，只能重建恢复；注释误导放大越界概率。
- 建议：try/finally 无条件 Release；写入前校验 frames 与 out 容量；修正注释为全宽 raw 契约。
- 需裁定：否

### APP1-77 [中] ALSA 协商忽略 set_near/get 返回值且声道数未归一，可返回未初始化参数
- 位置：app/auradsp_app/lib/engine/audio_out/alsa_ffi.dart:252-307
- 类别：错误处理/正确性
- 证据：hwParamsSetRateNear/PeriodNear/BufferNear 与 GetPeriod/GetBuffer/GetRate 返回值全部丢弃，gp/gb/gr 为未初始化 malloc，get 失败把垃圾值作为 period/buffer/rate 返回。requestedChannels 未归一到 {2,4,6,8}，1/3/5/7 或 >8 可原样上报，7 失败回退直跳 2。
- 影响：采样率/缓冲帧数可为 0 或随机值污染泵节拍与建链；非法声道数进入钳制与映射后行为不可预测。
- 建议：检查每个 set/get 返回值，失败关 PCM 抛错；输出单元先清零；声道归一合法集，回退逐级 8→6→4→2。
- 需裁定：否

### APP1-78 [中] ALSA prepare 失败后 PCM 不释放，输出侧重试 init 假成功
- 位置：app/auradsp_app/lib/engine/audio_out/audio_out_alsa.dart:92-113；app/auradsp_app/lib/engine/audio_out/audio_in_alsa.dart:41-64
- 类别：错误处理/内存安全
- 证据：两侧先 _pcm=neg.pcm 再 prepare，失败直接抛错不 close 不清 _pcm。输出侧 init 以 _pcm!=nullptr 判幂等，同实例重试直接返回仿佛成功，但从未 prepare 成功；采集侧实例被丢弃则泄漏。
- 影响：设备句柄泄漏致后续 EBUSY；输出侧假成功后 start/write 在未 prepare 的 PCM 上运行。
- 建议：prepare 失败关闭 PCM 并清状态再抛错；幂等判据改为完整 init 成功标志。
- 需裁定：否

### APP1-79 [中][存疑] WASAPI 格式解析不校验位深/声道掩码，非 float32/16/32 格式被按 int32 误读误写

**【2026-12-13 复核】仍存疑**：解析与转换未变（`audio_out_wasapi.dart:82-102`、`:177-188`）；仓内只有一条捕获端点 `GetMixFormat` = float32 的留档。需要多机采集共享模式 `GetMixFormat` 的位深与 SubFormat 分布。取证见 `verify-doubtful-25-2026-12-13.md`。

- 位置：app/auradsp_app/lib/engine/audio_out/audio_out_wasapi.dart:82-101,177-187；app/auradsp_app/lib/engine/audio_out/audio_in_wasapi.dart:397-401
- 类别：正确性/平台条件
- 证据：WavFormatEx.read 只取 tag/ch/rate/bits 与 SubFormat 是否 float，不读 dwChannelMask/validBits/blockAlign，不校验 cbSize。转换仅区分 float、16 位、其余一律 int32：24 位 packed、8 位、float64 被以 4 字节步长误处理；6ch 后置对掩码无从分辨。共享模式通常 float32，现网概率低，故存疑。
- 影响：一旦驱动给出其他格式，写出可越界写设备缓冲、捕获读出垃圾值、声道错位。
- 建议：init 显式校验可支持格式集合，不支持明确失败或请求可支持格式；解析 channel mask 生成映射。
- 需裁定：是（是否正式支持 24 位等格式）

## 低

### APP1-80 [低] postNotice 去重只记最后一个键且队列无界，可刷屏
- 位置：app/auradsp_app/lib/core/state.dart:1674
- 类别：死代码与冗余/性能
- 证据：去重只记最后一个键，A/B 交替或带变化量文案绕过去重；队列无上限。
- 影响：通知刷屏，极端情况内存增长。
- 建议：窗口键集合去重与队列上限。
- 需裁定：否

### APP1-81 [低] 三个 effective*Device getter 零消费方，扫描前语义误报默认
- 位置：app/auradsp_app/lib/core/state.dart:951
- 类别：死代码与冗余
- 证据：getter 无消费方；扫描完成前返回默认设备语义误报，若误接写回会丢设备记忆。
- 建议：删除或注明仅展示。
- 需裁定：否

### APP1-82 [低] state.dart 文件地图漏列三个 state_audio_* 文件，职责描述脱节
- 位置：app/auradsp_app/lib/core/state.dart:80,61-72
- 类别：死代码与冗余
- 证据：文件头地图漏 state_audio_pipeline.dart、state_audio_linux.dart、state_audio_android.dart。
- 影响：维护者按地图找代码落空。
- 建议：补齐地图。
- 需裁定：否

### APP1-83 [低] apotelemetry 变化判定漏 rate/channels，面板显示陈旧采样率/声道
- 位置：app/auradsp_app/lib/core/state/state_events.dart:1145-1186
- 类别：正确性
- 证据：变化判定未含 rate/channels，单独变化不触发通知。
- 影响：APO 面板采样率/声道显示陈旧。
- 建议：纳入判定。
- 需裁定：否

### APP1-84 [低] viz 解码失败帧仍刷新看门狗存活时刻，坏帧连发时冻帧不清屏
- 位置：app/auradsp_app/lib/core/state/state_events.dart:1288-1303
- 类别：错误处理
- 证据：decode 失败帧也刷新存活时刻。
- 影响：坏帧连发时冻帧不清屏，误以为可视化正常。
- 建议：decode 成功后才刷新。
- 需裁定：否

### APP1-85 [低][存疑] isolate spawn 失败只 swallow，无 connecting 超时或自动重试
- 位置：app/auradsp_app/lib/core/state/state_core.dart:978-981
- 类别：错误处理
- 证据：注释称有超时/重试面，全仓无 connecting 超时或自动重试实现。缺产品对 spawn 失败呈现口径，故存疑。
- 影响：UI 可永久停在 connecting。
- 建议：fatal 呈现或实现重试，二选一落地。
- 需裁定：是

### APP1-86 [低] Android 测试源 seek 不通知 UI，进度条脱节
- 位置：app/auradsp_app/lib/core/state/state_core.dart:1380-1388
- 类别：正确性/平台条件
- 证据：seek 后未 _notifyUi()，暂停拖动后进度条不更新。
- 建议：补 _notifyUi()。
- 需裁定：否

### APP1-87 [低] VAIO/ASIO 驱动运维四入口无在飞守卫，双击并发两轮提权操作
- 位置：app/auradsp_app/lib/core/state/state_audio_pipeline.dart:1115,1189,1606,1655
- 类别：并发与RT/错误处理
- 证据：四入口无共用在飞标志，双击并发两轮 UAC/pnputil/regsvr32。
- 影响：驱动状态竞态，提权弹窗叠加。
- 建议：共用在飞标志与 UI busy。
- 需裁定：否

### APP1-88 [低] 设备扫描空集早退，保留陈旧设备表且不跑自激守卫/调和
- 位置：app/auradsp_app/lib/core/state/state_audio_pipeline.dart:795-837
- 类别：正确性
- 证据：扫描结果为空时早退，不失效设备表、不跑自激守卫/调和/通知。
- 影响：设备全拔后界面仍显示旧设备，守卫不复核。
- 建议：空集失效化设备表并照常复核。
- 需裁定：否

### APP1-89 [低] LiveProg 立体声/MC 响应探针共用单 timer，后发取消先发且无补发
- 位置：app/auradsp_app/lib/core/state/state_chain.dart:665-693
- 类别：正确性
- 证据：双探针共用 timer，后调度取消先调度。
- 影响：先发探针结果永不回读，响应显示缺失。
- 建议：双 timer 或合并待探集合。
- 需裁定：否

### APP1-90 [低] VDC 元数据在 UI isolate 同步全读最高 8MiB，读失败保留旧文件名
- 位置：app/auradsp_app/lib/core/state/state_chain.dart:757-791,808-817
- 类别：性能/正确性
- 证据：同步全读文件取元数据；读失败保留上一文件名/详情而新路径已下发。
- 影响：UI 卡顿；界面文件名与实际下发不一致。
- 建议：只读文件头或离线程；失败先更新 basename。
- 需裁定：否

### APP1-91 [低] awaitVaioDetect 合并等待时先行超时者摘除共享 waiter
- 位置：app/auradsp_app/lib/core/state/state_vb_asio.dart:267-289
- 类别：并发与RT
- 证据：合并等待的先行超时者摘除共享 waiter，后加入者丢事件误报未检出。
- 建议：引用计数或超时不摘除。
- 需裁定：否

### APP1-92 [低] viz.frame 读取容量写死 1600，与解析侧 rootFrameMinBytes=1596 双处维护
- 位置：app/auradsp_app/lib/core/state/state_audio_android.dart:576
- 类别：契约一致性/维护陷阱
- 证据：容量字面量与帧长常量双处维护，帧扩容时静默截断。
- 建议：引用帧长常量。
- 需裁定：否

### APP1-93 [低][存疑] setAudioMode 同模式早退前已改 config 字段但不落盘不通知
- 位置：app/auradsp_app/lib/core/state/state_audio_modes.dart:83-100
- 类别：正确性
- 证据：早退前已写 config 字段，后续任意 save 可顺带写盘。缺重选当前模式语义定案，故存疑。
- 建议：早退前不改字段，或完整重申并落盘通知。
- 需裁定：是（重选当前模式是完整重申还是纯 no-op）

### APP1-94 [低] routing 整数 spec 无范围继承 [0,1] 被钳成 1；vizBarCount 离散域建模为连续
- 位置：app/auradsp_app/lib/core/param_schema.dart:69-70,89,1655-1675,1733
- 类别：契约一致性
- 证据：routing 整数 spec 未声明真实范围，通用写路径按 [0,1] 钳制；vizBarCount 48 重载吸附 32。
- 影响：通用写路径写 routing 值被钳错；柱数设置往返漂移。
- 建议：补真实范围与 setter 吸附。
- 需裁定：否

### APP1-95 [低] routing section postApply 为死代码，设备存在性校验从不执行
- 位置：app/auradsp_app/lib/core/param_schema.dart:1576-1619,2148-2205
- 类别：死代码与冗余
- 证据：postApply 无执行路径，注释仍称会清空失效设备。
- 影响：失效设备不被清空，注释误导维护者。
- 建议：删除或迁到真正执行处。
- 需裁定：否

### APP1-96 [低] config 哨兵表 5 个值与默认值相同，漏读不可检出
- 位置：app/auradsp_app/test/config_and_presets_test.dart:161,163,186,191,239
- 类别：测试缺口
- 证据：哨兵值等于默认值时，字段漏读回落默认也测不出。
- 建议：改非默认值。
- 需裁定：否

### APP1-97 [低] audio_modes normalize 跨平台别名泄漏，categoryForMode 缺 system
- 位置：app/auradsp_app/lib/core/audio_modes.dart:127-156
- 类别：平台条件/正确性
- 证据：Linux/Android/macOS 上 voicemeeter_api 仍映射非法 vbcallback；categoryForMode('system') 缺失。
- 建议：平台门控别名映射；补 system 分类。
- 需裁定：否

### APP1-98 [低][存疑] arbmagEnable getter 与 ready 耦合，快照/指纹随就绪态漂移
- 位置：app/auradsp_app/lib/core/param_schema.dart:1454-1460
- 类别：契约一致性
- 证据：getter 返回 enable&&ready，快照随就绪态变化，可能丢开启意图并假脏。缺 enable 语义定案，故存疑。
- 建议：enable 存意图、生效态另行派生。
- 需裁定：是（enable 存意图还是生效态）

### APP1-99 [低][存疑] MilkDrop 用户/内置绝对路径随预设导出，未统一转 builtin: 可移植引用

**【2026-12-13 复核】仍存疑**：内置半已转 `builtin:`，用户文件绝对路径仍随预设导出（`param_schema.dart:1811-1819`）。需要 owner 给产品口径：预设是否携带 MilkDrop 选择、携带时取什么形态。取证见 `verify-doubtful-25-2026-12-13.md`。

- 位置：app/auradsp_app/lib/core/param_schema.dart:1805-1813,2140-2146；app/auradsp_app/lib/core/visualizer_types.dart:356-411；app/auradsp_app/lib/core/session_memory.dart:119；app/auradsp_app/lib/core/presets.dart:547-551
- 类别：契约一致性/数据错
- 证据：预设/会话边界未统一把 MilkDrop 路径转 builtin:<分类/文件> 可移植引用，用户文件绝对路径随预设导出到他机失效。缺预设携带 MilkDrop 选择的口径定案，故存疑。
- 影响：跨机导入预设 MilkDrop 选择失效或指向不存在路径。
- 建议：边界统一转可移植引用；用户文件只存文件名并提示重选。
- 需裁定：是（预设是否携带 MilkDrop 选择及其形态）

### APP1-100 [低] VB 卸载不逐路落盘调音；150ms unload Timer 不可取消
- 位置：app/auradsp_app/lib/core/plugins/plugin_manager_slots.dart:54-83
- 类别：正确性/并发与RT
- 证据：VB 卸载未逐路 autoSave；Timer 无取消，dispose/切模式后仍发命令。
- 建议：逐路 autoSave；timer 代次/取消。
- 需裁定：否

### APP1-101 [低] 插件多个公开入口缺 slot 越界守卫，可 RangeError
- 位置：app/auradsp_app/lib/core/plugins/plugin_manager_slots.dart:6,54,89,122,184-193,260,387
- 类别：错误处理
- 证据：入口不校验 slot 范围直接索引。
- 建议：统一早退守卫。
- 需裁定：否

### APP1-102 [低] 扫描解析失败仍以新时间戳回写旧缓存；单条坏数据丢整表
- 位置：app/auradsp_app/lib/core/plugins/plugin_manager_events.dart:22-41,258-331；app/auradsp_app/lib/core/plugins/plugin_manager_cache.dart:54-92
- 类别：错误处理/数据错
- 证据：解析失败回写旧缓存并刷新时间戳，掩盖陈旧；单条坏数据整表丢弃；loadCache 不恢复 deep 且读侧不自检。
- 建议：解析成败门控回写；逐条容错。
- 需裁定：否

### APP1-103 [低] A/B 预设库键用 path|name 而非 path|id，同包同名异 id 串库
- 位置：app/auradsp_app/lib/core/plugins/plugin_manager_ab.dart:12-33
- 类别：正确性
- 证据：键含 name 不含 id，改名成孤儿；32 位哈希无身份校验。
- 建议：path|id 键与 meta 身份校验。
- 需裁定：否

### APP1-104 [低] 排序折叠对大写变音字母失效，厂商分组大小写敏感
- 位置：app/auradsp_app/lib/core/plugins/text_collation.dart:48-67,122-173；app/auradsp_app/lib/core/plugins/plugin_manager.dart:323-345
- 类别：正确性
- 证据：折叠表只覆盖小写变音字母；厂商分组键大小写敏感。仅展示问题。
- 建议：折叠前统一大小写；分组键规范化。
- 需裁定：否

### APP1-105 [低] 扫描目录规范化破坏根目录；au/lv2 筛选不过滤；无筛选返回内部表引用
- 位置：app/auradsp_app/lib/core/plugins/plugin_scan_dirs.dart:83；app/auradsp_app/lib/core/plugins/plugin_manager.dart:347-368
- 类别：正确性
- 证据：规范化破坏 / 与 C:\；au/lv2 筛选实际不过滤；返回内部表引用可被外部改。
- 建议：根路径特判；筛选全覆盖；返回不可变副本。
- 需裁定：否

### APP1-106 [低] EEL 手册 snippet 与签名不一致，Passthrough 说明与代码不符
- 位置：app/auradsp_app/lib/core/liveprog/eel_manual_registry.dart:650-658,760-768,903-911；app/auradsp_app/lib/core/liveprog/eel_templates.dart:29-42
- 类别：契约一致性/测试缺口
- 证据：snippet 参数个数与签名不一致，门禁未覆盖。
- 建议：修正 snippet/说明并加门禁校验参数个数。
- 需裁定：否

### APP1-107 [低] isFactory 信任文件内容而非所在目录
- 位置：app/auradsp_app/lib/core/presets.dart:53-65,270-330,386-420,547-551
- 类别：正确性
- 证据：isFactory 由文件内容字段决定，用户预设可标 factory 变删不掉，出厂预设可被改标行为漂移。
- 建议：按来源目录覆写 isFactory。
- 需裁定：否

### APP1-108 [低] Visualizer 覆盖表把非法 colorTheme/barCount 固化为 system/32
- 位置：app/auradsp_app/lib/core/visualizer_types.dart:553-578
- 类别：正确性
- 证据：非法值不回落 null 而固化具体值，之后全局设置对该风格失效。
- 建议：非法值回落 null（跟随全局）。
- 需裁定：否

### APP1-109 [低][存疑] 会话写入无大小上限，读回受 4MiB 门禁整档隔离
- 位置：app/auradsp_app/lib/core/session_memory.dart:60-145
- 类别：数据错/错误处理
- 证据：写入不查大小，大脚本可保存成功；读回超 4MiB 整档隔离。缺大小预算定案，故存疑。
- 影响：重启后会话全丢且无提示。
- 建议：写入侧预算检查与降级策略，超限提示。
- 需裁定：是（大小预算与降级策略）

### APP1-110 [低] InfoBadge 长文案上下均放不下时溢出且不可滚动
- 位置：app/auradsp_app/lib/core/ui_helpers.dart:415-435,473-500,621-645
- 类别：正确性
- 证据：弹层高度未钳制，长文案溢出屏幕且无滚动。
- 建议：钳高并内部滚动。
- 需裁定：否

### APP1-111 [低] 默认层/登记文件绕过 ResourceGate 无上限读，manifest 版本从不校验
**【2026-12-28 已修：默认层的 manifest／config／presets 与 `builtin_dirs.json` 一律经 ResourceGate 读（JSON 上限 4 MiB，此前 readAsStringSync 无上限）；配置或任一预设被闸门拒收 → 整层作废（与坏 JSON 同口径）。`manifest.json` 的 defaultsVersion／appVersion 是否作兼容门仍待裁定（`builtin_dirs.json` 的 version 本就校验），见待处理列表 §1.5】**
- 位置：app/auradsp_app/lib/core/defaults/defaults_layer.dart:39-71；app/auradsp_app/lib/core/io/builtin_dirs.dart:46
- 类别：安全/性能
- 证据：读取无大小上限；manifest 版本字段从不校验。
- 建议：走 ResourceGate；版本作兼容门校验。
- 需裁定：是（版本是否作兼容门）

### APP1-112 [低] 资源包已最新时不校验 builtin_dirs.json 存在性，登记损坏永不自愈
- 位置：app/auradsp_app/lib/core/io/resource_unpacker.dart:167-172
- 类别：错误处理
- 证据：最新判定不含登记文件存在性。
- 建议：加入判定或幂等重写。
- 需裁定：否

### APP1-113 [低] document_store 固定 $path.tmp 并发互踩且跟随符号链接
- 位置：app/auradsp_app/lib/core/io/document_store.dart:45-67
- 类别：并发与RT/安全
- 证据：临时名固定，并发写互踩；跟随符号链接可写到目标外。
- 建议：随机后缀与链接检查。
- 需裁定：否

### APP1-114 [低] debug_trace 序列化兜底行非法 JSON、嵌套数据未脱敏截断、flush 失败永久静默
- 位置：app/auradsp_app/lib/core/debug/debug_trace.dart:265-274,571-590,609-621
- 类别：错误处理/安全
- 证据：兜底行非合法 JSON；嵌套数据未递归脱敏截断；flush 失败后永久静默；字节计数不准。
- 建议：jsonEncode 构造与递归 sanitize；flush 失败可恢复。
- 需裁定：否

### APP1-115 [低] Android 未知存量模式静默回退 rootlessExclusive 且不提示
- 位置：app/auradsp_app/lib/core/android_processing_mode.dart:137-146
- 类别：平台条件/正确性
- 证据：未知模式回退独占模式，与注释所述回退目标矛盾，无提示。
- 建议：回退目标与注释统一并提示用户。
- 需裁定：是（回退独占还是 systemFx）

### APP1-116 [低] slider101+ 与自定义变量索引碰撞，slider0/重复声明静默覆盖
- 位置：app/auradsp_app/lib/core/eel_slider_parser.dart:51,75-86
- 类别：正确性
- 证据：索引分配不避开已占用；slider0 与重复声明静默覆盖。
- 建议：分配避开已占用索引；重复声明报错。
- 需裁定：否

### APP1-117 [低] resource_gate 扩展名判定误伤目录名含点，readText 对目录报 missing
- 位置：app/auradsp_app/lib/core/io/resource_gate.dart:99-126
- 类别：正确性
- 证据：扩展名取全路径；目录读报 missing 而非类型错误；长度检查有 TOCTOU。
- 建议：只看 basename 并先 checkPath。
- 需裁定：否

### APP1-118 [低] design paletteOf 强解包可崩，withAuraExtension 抹掉其它 ThemeExtension
- 位置：app/auradsp_app/lib/core/design.dart:198-204
- 类别：错误处理
- 证据：paletteOf 强解包无回落；withAuraExtension 替换全部 extension。
- 建议：回落默认 palette；合并 extension。
- 需裁定：否

### APP1-119 [低] resource_picker browse 吞对话框错误与取消不可区分
- 位置：app/auradsp_app/lib/core/selection/resource_picker.dart:54-92
- 类别：错误处理
- 证据：对话框错误与用户取消同路返回；remember 忽略落盘失败。
- 建议：区分错误并留痕。
- 需裁定：否

### APP1-120 [低][存疑] resource_locator subFolder 未校验且含 CWD 相对候选
**【2026-12-28 已修：`subFolder` 只收单段目录名（分隔符／盘符冒号／控制字符／`.`／`..` 一律拒绝，返回空候选）；CWD 相对的工程 assets 与仓库 assets 两项并入开发期开关 `PlatformProfile.devCandidatesEnabled`（flutter test 或 `AURADSP_DEV_LIBRARY_CANDIDATES=1` 才追加，口径同库候选 APP3-01），正式包候选全为绝对路径。仓库 assets 候选是否仍有必要（存疑项）保持现状，见待处理列表 §1.5】**
- 位置：app/auradsp_app/lib/core/io/resource_locator.dart:21-47
- 类别：安全
- 证据：subFolder 未校验穿越；候选含 CWD 相对路径，初始目录可被伪造 assets 引导。缺工程 assets 候选必要性定案，故存疑。
- 建议：校验 subFolder；工程 assets 候选仅开发期启用。
- 需裁定：是

### APP1-121 [低] main.dart builder 内 applyLocale 副作用、visiblePage 监听不摘除、fps 公式高估
- 位置：app/auradsp_app/lib/main.dart:155-176,325-331
- 类别：正确性/死代码与冗余
- 证据：builder 内副作用调用；监听 dispose 不摘除；fps 小批次高估。
- 建议：移监听、dispose 摘除、修正公式。
- 需裁定：否

### APP1-122 [低][存疑] 桥间切换先 resumeWasapi 再 haltOld，rollback 为空函数
- 位置：app/auradsp_app/lib/engine/audio_isolate.dart:1244；app/auradsp_app/lib/engine/backend_switch.dart:52
- 类别：正确性
- 证据：切换路径无谓 start/stop 与误导 note；handover 假设 stop 原子，rollback 空实现。缺切换失败实际发生率证据，故存疑。
- 建议：切换路径不 resume；实查 started 后再决定回滚。
- 需裁定：否

### APP1-123 [低] APO MapView 失败永久放弃且泄漏句柄，未跟进 ASIO 发布者退避重试
- 位置：app/auradsp_app/lib/engine/audio_isolate_apo.dart:276-283,1141-1148；app/auradsp_app/lib/engine/audio_isolate_asio.dart:452-457
- 类别：错误处理/内存安全
- 证据：MapView 失败后句柄不关、永不重试。
- 建议：关句柄并退避重试。
- 需裁定：否

### APP1-124 [低][存疑] ASIO telemetry version>4 整块拒绝并报 absent

**【2026-12-13 复核】仍存疑**：读方对 `version > 4` 整块拒绝（`audio_isolate_asio.dart:332-336`）；v2→v3→v4 确为尾部追加，但仓内没有「v5 只追加、读方向前兼容」的成文承诺。需要 owner 确认 telemetry 版本契约。取证见 `verify-doubtful-25-2026-12-13.md`。

- 位置：app/auradsp_app/lib/engine/audio_isolate_asio.dart:334,520-535
- 类别：契约一致性
- 证据：版本高于已知即整块拒绝，新驱动旧 App 时误报 DAW 缺席。缺 v5 只追加承诺，故存疑。
- 建议：版本兼容策略明确化，只追加时按已知字段解析。
- 需裁定：是（v5 是否承诺只追加）

### APP1-125 [低] apo_transit bundle 中转忽略 _ensureRoot 失败，根就绪标志永不复验
- 位置：app/auradsp_app/lib/engine/apo_transit.dart:95-118,459
- 类别：错误处理
- 证据：忽略根目录建立失败返回值；就绪标志置位后永不复验，可能跳过 ACL 仍报成功。
- 建议：查返回值并廉价复验。
- 需裁定：否

### APP1-126 [低][存疑] Linux driver 采集恒立体声，多声道能力静默钳制且状态不报告
- 位置：app/auradsp_app/lib/engine/audio_isolate_linux.dart:468
- 类别：平台条件/正确性
- 证据：driver 采集固定 2ch，状态不报告钳制。缺多声道 loopback 支持定案，故存疑。
- 建议：支持多声道或在状态中明示钳制。
- 需裁定：是（是否支持多声道 loopback）

### APP1-127 [低][存疑] idle_viz_gate _sent 只由真帧复位，无帧喂音后空闲补零帧可能永不发出
- 位置：app/auradsp_app/lib/engine/isolate/idle_viz_gate.dart:28-39
- 类别：正确性
- 证据：_sent 复位依赖真帧到达；markActive 不清 _sent。缺调用方保证证据，故存疑。
- 建议：markActive 清 _sent 或钉死调用保证并加断言。
- 需裁定：否

### APP1-128 [低] WAV 解析对畸形/空文件不设防可 RangeError，非 PCM 被当 PCM，7.1 fold 丢后环绕
- 位置：app/auradsp_app/lib/engine/audio_wav.dart:18-46,87-110；app/auradsp_app/lib/engine/audio_sources.dart:127-151
- 类别：错误处理/正确性
- 证据：长度/frames/fmtTag 未校验；非 PCM 按 PCM 解；7.1 fold 丢 BL/BR。
- 建议：校验并报错；fold 补齐后环绕。
- 需裁定：否

### APP1-129 [低][存疑] _readGrowingJson 触顶返回截断 JSON，不钳 written>cap，严格 UTF-8 整表作废
- 位置：app/auradsp_app/lib/engine/auradsp_ffi.dart:1277-1299
- 类别：错误处理/契约一致性
- 证据：触顶返回截断 JSON 无哨兵；written>cap 未钳；非 UTF-8 插件元数据使整表解析失败。缺触顶实际发生证据，故存疑。
- 建议：触顶哨兵、钳制 written、allowMalformed 解码。
- 需裁定：否

### APP1-130 [低] vizRead/pcmRead 返回值未按缓冲容量钳制，桥/引擎回归时可堆越界读
- 位置：app/auradsp_app/lib/engine/bridge_manager.dart:256-310
- 类别：内存安全
- 证据：返回值直接用作读取长度，未与容量比对。
- 建议：超限按失败处理。
- 需裁定：否

### APP1-131 [低] 桥回放不查各命令返回码，失败静默且镜像被默认值覆盖或销毁
- 位置：app/auradsp_app/lib/engine/bridge_manager.dart:490-574
- 类别：错误处理/数据错
- 证据：setParam/setChannels/setInsertStage/setBypass/load 返回码不查；日志计数失真。
- 建议：统计失败并保留镜像，失败上报。
- 需裁定：否

### APP1-132 [低] 深扫 guard 20000 步与引擎候选上限 65536 不一致，超限静默截断
- 位置：app/auradsp_app/lib/engine/audio_slots.dart:31,54
- 类别：契约一致性
- 证据：guard 步数小于引擎候选上限，超限无 aborted 标记静默截断。
- 建议：按 candidateTotal 推导 guard 并标记截断。
- 需裁定：否

### APP1-133 [低][存疑] NativeIdArena dispose 后再分配静默泄漏
- 位置：app/auradsp_app/lib/engine/auradsp_ffi.dart:1510-1540
- 类别：内存安全
- 证据：dispose 后分配不报错直接泄漏；现无此用法，故存疑。
- 建议：抛 StateError。
- 需裁定：否

### APP1-134 [低] Pulse 采集库半加载后状态误记已加载，重试在错误文案处崩溃
- 位置：app/auradsp_app/lib/engine/audio_out/audio_in_linux.dart:25-40,55-63
- 类别：错误处理/平台条件
- 证据：_loadLibs 以 _simple!=null 为已加载判据；libpulse 打开失败时 _simple 已赋值，下次直接返回，_pulse 恒 null，首次 _strerror 时 late 解引用 null 崩溃掩盖原始错误。
- 建议：两库都成功再提交状态，或判据含 _pulse 并允许重试补齐。
- 需裁定：否

### APP1-135 [低] ALSA 设备枚举异常路径漏 snd_device_name_free_hint
- 位置：app/auradsp_app/lib/engine/audio_out/alsa_ffi.dart:340-404
- 类别：内存安全
- 证据：free_hint 只在循环正常走完后调用；异常被 catch 吞后 finally 只释放 iface/hints 单元，hint 数组未释放。
- 影响：反复刷新设备列表且枚举持续异常时逐次泄漏。
- 建议：hint 数组指针在 finally 统一 free_hint。
- 需裁定：否

### APP1-136 [低] Viz 解码/发布对畸形帧不设防，奇数声道标签给出错误布局
**【2026-12-28 已修：`VizWire.decode` 与状态层 `_onViz` 两处 `backend` 改为类型检查，非字符串按 local 处理（此前抛 TypeError，分发器兜底把整帧丢弃）；publish 越界一项核实为已被定长补齐挡住（`_stages` 恒 32 槽）。奇数声道（3／5／7）标签是否属合法显示形态仍待裁定，见待处理列表 §1.5】**
- 位置：app/auradsp_app/lib/engine/viz/viz_hub.dart:102-133,310-322,390-407
- 类别：错误处理/契约一致性
- 证据：decode 中 raw['backend'] as String? 非字符串时抛 TypeError 而非返回 null；labelsFor(3/5/7) 返回 8 表前缀如 5ch=FL/FR/C/LFE/SL 不对称布局；publish 仅凭 hasGr 索引 stageL[24..29]，短 stage 帧可越界。
- 建议：backend is String 守卫；奇数声道标签口径明确或归一合法集；publish 前校验 stage 长度。
- 需裁定：是（3/5/7 声道是否属合法显示形态）

### APP1-137 [低] 调试日志首条非 sync 消息被静默丢弃
- 位置：app/auradsp_app/lib/engine/debug_log.dart:128-143
- 类别：错误处理
- 证据：_dbgF==null 打开文件后 sync=false 直接 return，本次 msg 不落盘；每个 isolate 第一条普通日志恒丢失。
- 建议：打开后落入常规写路径，sync 仅控制 flush。
- 需裁定：否

### APP1-138 [低][存疑] HeadTracker socket 错误无处理，isRunning 长期假阳性
- 位置：app/auradsp_app/lib/engine/head_tracker.dart:26,43-63
- 类别：错误处理
- 证据：socket.listen 未传 onError/onDone；socket 被系统关闭/出错时 _socket 不清，isRunning 仍 true，异步错误可能未捕获。世代号竞态处理本身成立。缺实际断流发生证据，故存疑。
- 建议：补 onError/onDone 清理并上报；isRunning 以真实监听状态为准。
- 需裁定：否

### APP1-139 [低][存疑] MirrorAudioOut stop 后镜像被永久摘除，同实例重启不再镜像
- 位置：app/auradsp_app/lib/engine/audio_out/audio_out.dart:72-91
- 类别：契约一致性
- 证据：init/start 只作用于 primary，镜像须外部预先 init/start；stop 置 mirror=null 后再 start 不恢复。当前调用方每次重建新实例，未必触发，故存疑。
- 建议：stop/start 对称管理镜像，或契约明示一次性。
- 需裁定：是（该类是否定为一次性对象）

### APP1-140 [低] 参数 ID 字面量绕过 ParamId 单一真相，多 ID 无常量且散布各层
- 位置：app/auradsp_app/lib/core/state.dart:1436,1449；app/auradsp_app/lib/core/state/state_core.dart:11,324,844-868；app/auradsp_app/lib/core/state/state_events.dart（多处）；app/auradsp_app/lib/core/state/state_effects.dart:35,501-506,563,586,1007,1028,1144；app/auradsp_app/lib/core/state/state_chain.dart:20-38,111,190,214,216,230,240,288,386,431；app/auradsp_app/lib/core/state/state_session.dart:253-466；app/auradsp_app/lib/core/state/state_audio_modes.dart:406；app/auradsp_app/lib/core/state/state_eq.dart:663
- 类别：契约一致性/维护陷阱
- 证据：liveprog/liveprogmc 以字符串拼接生成 ID，ParamId 助手只生成 8 个而实际下发 64 个；bass.mode、freeverb.roomsize、freeverb.width、channels.upmix_fill、stereo.enable、graph.order 等无 ParamId 常量，字面量散布状态层各文件。参数 ID 单一真相为 engine_param_table.h，字面量绕过编译期核对。
- 影响：引擎改名/拼写错误只能运行时发现；新增参数易漏登记（与 APP1-07 同类风险）。
- 建议：补齐缺失 ParamId 常量与 liveprog 64 槽助手；字面量全量替换并加 grep 门禁。
- 需裁定：否

### APP1-141 [低][存疑] 桥 status/detect/getStatus 固定容量无扩容阶梯，溢出整份丢失或截断非法 JSON
- 位置：app/auradsp_app/lib/engine/audio_isolate.dart:3807,3868；app/auradsp_app/lib/engine/audio_vbridge.dart:70,80；app/auradsp_app/lib/engine/audio_abridge.dart:57,93；app/auradsp_app/lib/engine/audio_vaio_bridge.dart:56,86；app/auradsp_app/lib/engine/bridge_plugin_ffi.dart:226-235
- 类别：契约一致性/错误处理
- 证据：桥 JSON 读取用固定缓冲，违背「JSON 读取扩容阶梯不写死缓冲」铁律；超限返回 null 时死亡回收盲区，截断时非法 JSON。缺实际超限发生证据，故存疑。
- 建议：扩容阶梯读取，超限哨兵与日志。
- 需裁定：否

## 覆盖清单

- 分区共 97 个 Dart 文件：手写 96 个、45,674 行（wc -l 口径）全部通读；生成文件 1 个跳过。
- 跳过：app/auradsp_app/lib/core/tokens.g.dart（132 行，.g.dart 生成文件，按任务要求跳过）。
- 覆盖构成（12 组通读）：core/state.dart 1 文件 2,408 行；state_core+state_events 2 文件 3,564 行；state_audio_pipeline/effects/chain 3 文件 4,172 行；state 其余 7 文件 3,715 行；param_schema/config/audio_modes/effect_registry 4 文件 3,728 行；core/plugins 9 文件 3,274 行；liveprog/presets/session/ui/visualizer 8 文件 4,484 行；core 其余+main.dart 23 文件 3,723 行；audio_isolate/backend_switch/bridge/gate 4 文件 4,446 行；平台 isolate/APO 9 文件 4,196 行；FFI/bridge/slots/sources/wav 9 文件 3,424 行；audio_out 12 文件+debug_log/head_tracker/local_channel_policy/native_library_loader/viz_hub 17 文件 4,540 行。合计 96 文件、45,674 行，与分区总量吻合。
- owner 最近 62 个提交在本分区改动的 11 个文件（plugin_manager 三件、state_audio_modes、state_core、state_events、apo_param_index、audio_isolate、audio_isolate_apo、backend_switch、main.dart）已在通读时格外注意接缝，相关问题见 APP1-02、APP1-03、APP1-06、APP1-09..11、APP1-14、APP1-22、APP1-33..39、APP1-47、APP1-53..58、APP1-59、APP1-93、APP1-100..105、APP1-121、APP1-122、APP1-140。
- 本登记未修改仓库任何文件；测试文件仅在 APP1-96 作为证据引用，未纳入分区覆盖计数。
