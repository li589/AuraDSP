# APP1 对抗式复查 part5（APP1-96 ~ APP1-118）

- 范围：APP1.md 中 APP1-96 至 APP1-118（原登记全低，含存疑 98/99/109）。
- 方法：只读源码（仓库 ~/workspace/AuraDSP，分支 feature/linux，HEAD 1df27390；登记基线 f40a7451，个别行号略有漂移，以现行源码为准）。先假设误报，查调用方/守卫/既有测试是否已中和。
- 定级口径：高=运行时会崩/UAF/数据错/安全可利用/音频链错误/发行物损坏或必崩；中=特定条件运行时错误、提权/安全面收紧、门禁假绿、明显维护陷阱；低=卫生/文案/死代码/工具小瑕疵。
- 计数：确认 21（中 1、低 20）、误报 1（低）、存疑 1（低）；高 0。确认高清单：无。唯一升级：APP1-98 低→中。

| ID | 结论 | 新定级 | 需裁定 | 工作量 | 测试接缝 | 一句理由（含关键反证或确认证据，带文件:行） |
|---|---|---|---|---|---|---|
| APP1-96 | 确认 | 低 | 否 | S | 现有可钉 | 5 个哨兵确等于默认值：test/config_and_presets_test.dart:161,163,186,191,239 对 lib/core/config.dart:143,144,162,167 及 perStyle 空表，漏读回落默认测不出，违背同文件:148 自述口径；门禁假绿面窄（仅这 5 键）故仍低。 |
| APP1-97 | 确认 | 低 | 否 | S | 现有可钉 | lib/core/audio_modes.dart:131 无平台门控把 voicemeeter_api 映射为 vbcallback，Linux/Android/macOS 存量该值即得非法模式（调用方 state.dart:1868、session_memory.dart:200 均直用）；categoryForMode:136-156 无 system 分支，macOS 默认 system 落 default=pipeline 而非 platform；触发需跨平台搬配置，故低。 |
| APP1-98 | 确认 | 中（升级） | 是 | S | 现有可钉 | lib/core/param_schema.dart:1458 getter=arbmagOn&&arbmagReady，快照/指纹随就绪态漂移：on 但未 ready 时存预设写 enable=false、再应用即丢开启意图，就绪翻转还假脏；属特定条件数据/意图丢失，故由低升中；enable 存意图还是生效态需裁定。 |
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
