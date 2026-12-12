# APP1 对抗式复查（part2）— APP1-24 至 APP1-47

- 仓库 `~/workspace/AuraDSP`，分支 `feature/linux`，HEAD `1df27390`（审查登记提交，其父为登记所指 `f40a7451`，源码未变）。
- 方法：逐条先假设误报，打开所引位置与关键调用方/守卫/UI 锁定/既有测试找反证；反证不成立判「确认」。
- 定级口径（统一重定级）：高=运行时会崩/UAF/数据错/安全可利用/音频链错误/发行物损坏或必崩；中=特定条件运行时错误、提权/安全面收紧、门禁假绿、明显维护陷阱；低=卫生/文案/死代码/工具小瑕疵。
- 汇总：确认 24（高 0 / 中 22 / 低 2）；误报 0；存疑 0。APP1-36、APP1-39 由中降为低（理由见表内）。

| ID | 结论 | 新定级 | 需裁定 | 工作量 | 测试接缝 | 一句理由（含关键反证或确认证据，带文件:行） |
|---|---|---|---|---|---|---|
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
