# 需裁定复核 APP1+APP3+ENG+PLT（2026-12-18，HEAD 62c4c6f7）

口径：2026-12-12 verify 表中确认且需裁定=是的 38 条（APP1 32 + APP3 3 + ENG 2 + PLT 1；APP1 另 5 条存疑+需裁定不在内）。

# 2026-12-12 审查「需裁定」条目复核（part1）

仓库 HEAD 62c4c6f7，2026-12-18 只读复核。路径均相对仓库根。

APP1-04 [高] 已修 — app/auradsp_app/lib/core/state.dart:2377,2390,2397,2442,2514 resetConfig 全量 apply 默认预设并复位 vb 掩码/locale/theme、清插件槽与会话，dispose 受 _sessionSaveSuppressed 守卫不再写回旧镜像。
APP1-06 [高] 已修 — app/auradsp_app/lib/core/state/state_audio_modes.dart:391 + app/auradsp_app/lib/engine/local_channel_policy.dart:35 cap=null 也下发 chcap=8 撤销旧钳制，且 app/auradsp_app/lib/engine/audio_isolate.dart:4490 泵内 Pulse 输出不再回喂 devCh 自锁。
APP1-07 [高] 已修 — app/auradsp_app/lib/core/state/state_session.dart:309,371,500,510,521,531 bandUsed/exciterEven/conv/ddc/arbmag 恒发含关闭态，lpMcCode/lpMcEnabled/lpMcParams 已入回放清单。
APP1-12 [高] 仍在 — app/auradsp_app/lib/core/liveprog/equalizer_apo_parser.dart:186,193,278 非 L/R 声道段仍落 all（RL RR 因含 L+R 亦然），Device/Include/Copy 等未识别指令只记 issue 不改作用域、其后 Filter 仍按 all 收录串到 L/R，裁定点：多声道段应跳过/报错而非归 all、作用域指令应切换或使后续段失效。 **【2026-12-21 复核已完成 · 批 B B1/B2 失败关闭：声道 token 集合 + 作用域阻断】** **【2026-12-22 补充完成 · eb5ed45d：显式列全 8 声道不再折叠为 all，走多声道生成】**
APP1-13 [中] 仍在 — app/auradsp_app/lib/core/liveprog/equalizer_apo_parser.dart:156,227,230 正则仍强制 Fc+Gain+Q 全形态（LS/HS 无 Q、LPQ/HPQ/AP/BW 无法解析），未知类型默认 PK、畸形数值默认 1000Hz/0.707 静默伪造，裁定点：补官方形态与未知类型/畸形数值改记 issue 跳过。 **【2026-12-21 复核已完成 · 批 B B3 按类型分形态解析，未知类型记 issue 跳过】**
APP1-24 [中] 仍在 — app/auradsp_app/lib/core/state/state_audio_modes.dart:340 capture 格仍不分输出轴恒读残留 pipelineOutputDevice（WASAPI 入+VAIO 出时 VAIO 端点声道不入 min），app/auradsp_app/lib/core/state/state_audio_pipeline.dart:415 镜像目标对子串语义的 vaioOutputEndpoint 仍只做精确匹配、匹配不到静默无镜像，裁定点：capture 能力按输出轴取端点、镜像按子串解析。
APP1-26 [中] 仍在 — app/auradsp_app/lib/core/state/state_chain.dart:409 MC slider 默认仅键不存在时采纳，无立体声版 :266 的声明签名变更逻辑，改默认值重应用不生效，裁定点：MC 是否与立体声同口径采纳新声明默认。
APP1-30 [中] 仍在 — app/auradsp_app/lib/core/param_schema.dart:1031,1140 dyneq.attack [1,100]、dyneq.mid.freq [200,5000] 与 engine/engine_param_table.h:1810,1837 引擎表 [0.1,100]/[200,8000] 仍不一致，预设应用经 spec.write（param_schema.dart:89）钳制往返丢值，裁定点：以引擎表为准放宽 ParamSpec 或收紧引擎表。
APP1-37 [中] 部分修 — app/auradsp_app/lib/core/plugins/plugin_manager_tables.dart:80,174 load 名单已小写化并去空；但 close/open 读入 :163 仍不去空/不小写（isEditorCrashKnown :224 空串 contains 恒真、大写恒假），下发 :234,238 仍逗号 join 误伤含逗号路径/插件名。
- APP1-37 → **2026-12-28 残余已修**（读入／播种／落盘统一 trim／小写／去空；含逗号模式的处置仍待裁定）。
APP1-41 [中] 仍在 — app/auradsp_app/lib/core/liveprog/equalizer_apo_parser.dart:156,233 数值正则仍放行任意长数字串、不查有限性/范围，仅 freq<=0||q<=0 记 issue 且仍收录，app/auradsp_app/lib/core/liveprog/rbj_biquad_generator.dart:194 Infinity 使 toStringAsFixed 抛错且调用方 equalizer_apo_dialog.dart:98 无 try，极大 Gain/Fc≥Nyquist 产生 Inf/NaN，裁定点：解析期有限性/范围校验与生成器兜底。 **【2026-12-21 复核已完成 · 批 B B4 解析期有限性/范围校验】**
APP1-42 [中] 仍在 — app/auradsp_app/lib/core/liveprog/eel_templates.dart:177,202 分频模板仍只处理 spl0 后 spl1=spl0，标题/描述未明示单声道，套用即右声道内容丢失，裁定点：改双声道处理或明示单声道镜像。
APP1-45 [中] 部分修 — app/auradsp_app/lib/core/presets.dart:510 saveUserPreset 返回值已查、保存失败返回 null；但导入 :491 仍只验 schemaVersion、空 params 可入列，应用 :591 _mergeDefaults 全量复写默认。
- APP1-45 → **2026-12-28 已修**（无名文件拒绝导入；空 params 为合法的「恢复默认」形态，加日志）。
APP1-46 [中] 部分修 — app/auradsp_app/lib/core/presets.dart:709 节级失败已置 presetDirty/presetPartiallyApplied 且 loadPreset 返回 skipped、面板提示；但 :699,704 仍锚定 active 并重算指纹、节内已应用不回滚，state_session.dart:652 loadPreset 仍无条件 scheduleAutoSave 固化半应用状态。
- **【2026-12-29 复核已完成】** 已修：预设应用期禁自动保存（提交 `3bf3afb65`；见待处理列表 §2）。
APP1-49 [中] 仍在 — app/auradsp_app/lib/core/eel_slider_parser.dart:165,169 replaceVariableValue 仍 replaceAllMapped 改写全部同名数值赋值（不限 @init 声明行），候选名含 displayName 首个标识符，对齐结果写入 lpCode/lpDraftCode（state.dart:1535）并自动保存，裁定点：限定声明行/候选名来源。
- APP1-49 → **2026-12-28 复核改列裁定**（displayName 候选是有意设计，9 条测试钉住；收紧改写范围未动）。

计数：已修 3 / 部分修 3 / 仍在 8 / 已失效 0（共 14）。

# 2026-12-12 审查「需裁定」条目复核（part2）

仓库 `~/workspace/AuraDSP`，HEAD `62c4c6f7`。证据路径相对 `app/auradsp_app/lib/`。

APP1-55 [中] 仍在 — `engine/audio_isolate.dart:1498,2912,2962,3004,3233,3409,2494,2228,1018,530,4121` 命令监听与泵同 isolate，harvest/baseline save/loadPreset、桥插件 load/unload、文件解码、setParamStr、ASIO detect、四槽卸载仍同步执行，泵仍 `await Future.delayed` 轮询；裁定点为是否把这些慢操作移出泵 isolate。
- **【2026-12-29 复核已完成】** 代码侧闭合：残余 `replaySession`/`detect` 已迁控制 worker（见残留项目单 §5.2 与待处理列表 §4 真机项）。
APP1-58 [低] 仍在 — `engine/audio_isolate.dart:1342,4214,4228,1433` VAIO 启动失败恒登记 5 秒后自动重试且无计数/退避，`BridgeDeathGate` 只用于桥死亡回收，WASAPI 未恢复时可无限循环；裁定点为重试上限/退避策略。
APP1-60 [中] 仍在 — `engine/audio_isolate_apo.dart:174-175` 转换缓存仍只比 id 对应源路径文本，`engine/apo_transit.dart:76-84,519,534` 的 `isTransitPath` 不验存在/类型且 `_copied` 命中不验 dest 存在，副本被删仍可发布悬空路径；裁定点为缓存失效与存在性校验口径。 **【2026-12-22 复核完成（部分修）· bf1de5f9：源仅普通文件、64MiB 上限、目标扩展名 basename 白名单与根内二次校验】** **【2026-12-22 已修存在性：51d5be23 isTransitPath 验普通文件存在、_copied 命中验目标存在并重写】** **【2026-12-22 已修缓存失效：bf254e71 源 size/mtime/changed stamp + 目标存在性命中校验 + 复制前后复验，源覆盖/删除/目标删除均失效；仅 size 与 mtime 同时被手工还原的极端替换不覆盖】**
APP1-65 [中] 仍在 — `engine/audio_isolate_linux.dart:245,279,349,399` 捕获失败只发 capture-lost 而 `_capture` 不清空，`reportStatus/_statusEvent` 仍以 `_capture != null` 报 active，`core/state/state_audio_linux.dart:149` 系统监听周期发 `linuxstatus` 会把状态翻回已建立而源恒静音；裁定点为失效态是否入状态真值。
- APP1-65 → **2026-12-28 已修**（active 并入采集源 failed 标志；Linux 与 Windows 同口径）。
APP1-66 [中] 仍在 — `engine/audio_isolate.dart:2623,2626,4736,2237,2804` 命令/泵路径同步调用 Linux `applyMode/reportStatus`、Windows `reinitOutput`、APO `onString/flushAll`，其内含 `engine/audio_isolate_linux.dart:322,475` 的 probeAll/ensureVirtualSink、`engine/audio_isolate_windows.dart:345-349` 的 COM 输出重建、`engine/audio_isolate_apo.dart:446,513` 的中转读哈希复制；裁定点同 APP1-55 的 isolate 分工。
APP1-70 [中] 仍在 — `engine/bridge_plugin_ffi.dart:207-218` 桥插件 load/unload 仍为无超时同步 FFI，`engine/audio_isolate.dart:3233,3409` 命令路径与 `engine/bridge_manager.dart:580-588` 的 `replayPluginMirror` 均在音频 isolate 直接调用，插件挂死可楔死泵；裁定点为隔离/超时方案。
- **【2026-12-29 复核已完成】** 代码侧闭合：桥插件 worker 与超时落地（见残留项目单 §5.2；真机时序待验）。
APP1-71 [中] 仍在 — `engine/audio_wav.dart:15,127` `decodeWavFile` 仍整文件 `readAsBytesSync` 且无大小上限（MP3 对照 64MB），`engine/audio_isolate.dart:2494,2503` 多声道 fold+raw 两遍解码仍在泵 isolate 同步执行，`engine/audio_isolate.dart:3933` 的 `maxFileMb` 只喂引擎 `gate.maxFileMb`；裁定点为 WAV 上限与解码移出泵 isolate。 **【2026-12-22 复核完成 · 仍开；计划见《APP中优先级修复计划-2026-12-22》】** **【2026-12-22 已修：10cdc6e2 解码前按 maxFileSizeMb 闸大小；42eec83a 播放源 WAV/MP3 解码全部改到一次性 worker isolate，音频 isolate 仅 await 并丢弃旧 sourceReqId 结果】**
APP1-72 [中] 仍在 — `engine/audio_out/pulse_context.dart:674` 残留模块仍以 `arg.contains(virtualSinkName)||arg.contains(virtualSinkDescription)` 子串判定而未解析 `sink_name` token，`:34-53` 的 `pickLoopbackSource` 仍首个含 loopback/snd_aloop 的 `.monitor` 胜出，`:28-29` 卡表只查子串 `Loopback`，无精确匹配守卫；裁定点为匹配严格度。
APP1-74 [中] 仍在 — `engine/audio_out/audio_out_linux.dart:234-279` 与 `engine/audio_out/audio_out_alsa.dart:136-248` 的 write 仍仅等宽直拷、目标 2ch 取 FL/FR、其余不等宽只写前两声道补零，未对齐 `engine/audio_out/audio_out_wasapi.dart:159` 的 `wasapiInverseChannelMap`，不等宽时 C/LFE/环绕整组清零；裁定点为 Linux 两路是否做完整声道映射/下混。
APP1-85 [中] 仍在 — `core/state/state_core.dart:1019,1060-1062` spawn 失败仍仅 `swallow` 且注释称由超时/重试面处理，但无 connecting 超时或 spawn 失败自动重试（fatal 重试只由 fatal 事件触发），UI 可永久停 connecting；裁定点为超时时长与重试/报错口径。
APP1-93 [低] 仍在 — `core/state/state_audio_modes.dart:72-97` `setAudioMode` 仍在同模式早退（:97）之前改写 `config.modeCategory/attachmentMode/pipelineInput/pipelineOutput`，该路径不落盘不通知，后续任意 save 会顺带写盘；裁定点为早退前是否允许静默改写配置。

计数：已修 0 / 部分修 0 / 仍在 11 / 已失效 0（共 11）。

# 2026-12-12 审查「需裁定」条目复核（part3）

仓库 HEAD 62c4c6f7，只读复核。

APP1-98 [中] 仍在 — app/auradsp_app/lib/core/param_schema.dart:2010 getter 仍为 `m.arbmagOn && m.arbmagReady`，快照/指纹仍随就绪态漂移，enable 存意图还是生效态待裁定。
APP1-109 [低] 仍在 — app/auradsp_app/lib/core/session_memory.dart:132-135 四份脚本全文入档、:155 直接 writeJsonFile 无大小检查，读回 :163 经 DocumentStore 4MiB 门（resource_gate.dart:53），超限整档隔离（:168）且无用户提示，待裁定超限策略（截断草稿/分档/提示）。
APP1-111 [低] 仍在 — app/auradsp_app/lib/core/defaults/defaults_layer.dart:56,64,73 三处 readAsStringSync 无上限不走 ResourceGate，defaultsVersion/appVersion（:58-59）只存不用、无兼容门；builtin_dirs.dart:46 同样无上限直读（version==1 校验在 :47），待裁定是否纳入 ResourceGate 与版本门。
- APP1-111 → **2026-12-28 已修**（默认层与 builtin_dirs 走 ResourceGate；版本兼容门仍待裁定）。
APP1-120 [低] 仍在 — app/auradsp_app/lib/core/io/resource_locator.dart:22 subFolder 仅查空，:44-45 候选仍含 CWD 相对 assets 与 ../../assets（非移动端），现调用方 path_memory.dart:170-179 传固定串，待裁定是否删开发期相对候选/校验 subFolder。
- APP1-120 → **2026-12-28 已修**（subFolder 校验；CWD 相对候选并入开发期开关）。
APP1-126 [中] 仍在 — app/auradsp_app/lib/engine/audio_isolate_linux.dart:233 _attachCapture 默认 2ch、driver 调用 :468 不传宽（virtual :488-489 传 width），ALSA 专家路 _attachAlsaCapture :254-272 及 audio_in_alsa.dart:42 open 均无宽参数（帧长写死立体声 :38），driver 静默钳 2ch 且状态不报，待裁定 driver 是否跟随引擎宽。
APP1-136 [低] 仍在 — app/auradsp_app/lib/engine/viz/viz_hub.dart:130 与 state_events.dart:1332 backend 仍 `as String?` 强转、非字符串抛 TypeError；viz_hub.dart:310-325 labelsFor 仅特判 4ch，3/5/7 仍取 8 表前缀（与 4ch Quad 口径不对称），待裁定奇数声道标签口径。
- APP1-136 → **2026-12-28 已修**（两处 backend 类型检查；奇数声道标签仍待裁定）。
APP1-139 [低] 仍在 — app/auradsp_app/lib/engine/audio_out/audio_out.dart:77,73-74 start/init 只作用 primary、:80-82 stop 置 mirror=null，同实例 stop→start 镜像永久丢失，audio_isolate.dart:935/1121/1313 haltOld→:879-881 resumeWasapi 路径仍可达此序（仅重新 attach 时 audio_isolate_windows.dart:384-393 比对 mirror 端点可重建），待裁定 stop 语义（保留待重启还是终局）。
APP3-06 [低] 仍在 — app/auradsp_app/lib/ui/aura_choice_dialog.dart:64-67 恒 showDialog 模态，blocking=false 仅 barrierDismissible=true、背景仍不可交互，与 :10-12 文档「不拦背景、可先去看别处」不符；且生产现已有 6 处 blocking:false 调用（如 settings_page.dart:66、plugins_list.dart:120），非阻塞已非仅测试，待裁定改真非模态还是改文档/删参数。
APP3-12 [中] 仍在 — 原文定位四文件现仍直引实现：app/auradsp_app/lib/platform/port/audio_devices.dart:11、linux_audio.dart:8、system_monitor.dart:7-8、windows_system.dart:8 均 import ../system/ 具体实现（工厂/转发在契约层），未抽 composition/adapters、文件头亦未登记例外边界，待裁定分层例外是否接受。
APP3-31 [中] 部分修 — app/auradsp_app/lib/ui/chrome.dart:1673-1679 UX-LIB-24 已改：value 不在 items 时 effectiveValue=null 显示占位（:1697-1703 hint），不再静默冒充首项；但仍不回调 onChanged，设备消失时界面占位与引擎实际设备仍分叉、靠调用方自查，待裁定是否需失效回调/自动回落。
ENG-12 [中] 仍在 — engine/dsp/dsp_dyneq.cpp:358 dyneq_process_mc 仍按 pair+=2 标准对链接、包络共享（:383-385 env[c1]=env[c0]），纳入 LFE 时 C(2)/LFE(3) 共享包络；默认掩码 engine_internal.h:449 为 kChMaskNoLfe 排除 LFE 故默认不触发，待裁定 C/LFE 是否应拆链/独立包络。
ENG-13 [中] 仍在 — engine/chain/engine_chain.cpp:1683-1686 limiter_process_mc 零延迟模式掩码外声道 continue 直通、:1701-1705 前瞻模式掩码外仅延迟对齐后 continue，均跳过 :1761 门限硬钳（仅链尾 final_sample_guard ±10 兜底），即已知 R-02，待裁定掩码外是否施加硬钳。
PLT-21 [低] 仍在 — engine/platform/{linux,android}/{env,fs,log,module}_*.cpp 四对文件仍并存，diff 仍仅注释与 log 通道（log_android.cpp 另含 android/log.h），无 posix 共享实现、亦未见一致性门禁，待裁定抽共享还是加 diff 白名单 smoke。

## 计数

共 13 条：已修 0、部分修 1（APP3-31）、仍在 12、已失效 0。
未全修的 [中] 共 6 条：仍在的 APP1-98、APP1-126、APP3-12、ENG-12、ENG-13，及部分修的 APP3-31；无 [高] 条目。

## 总计数

共 38 条：已修 3（APP1-04/06/07）/ 部分修 4（APP1-37/45/46、APP3-31）/ 仍在 31 / 已失效 0。仍在的高 severity 仅 APP1-12。
