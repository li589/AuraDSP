| APP2-137 | 确认 | 中 | 否 | S | 现有可钉 | _search 同键直接返回且落地校验不含来源代际，换源/手动重试被在途旧检索吞掉（media_sync_service.dart:333,347） |
| APP2-138 | 确认 | 中 | 否 | M | 现有可钉 | 暂停锚定 estimated 忽略拖拽、position>0 才校正、空快照不清 _isPlaying，墙钟推算亦在（media_sync_service.dart:211,387,411-413,431） |
| APP2-139 | 确认 | 中 | 否 | M | 现有可钉 | allMatches 扫全行、多时间戳共用绝对音节、plainText 只拼音节、元数据行 continue 丢同行歌词（lrc_parser.dart:49,53-77,121-145） |
| APP2-140 | 确认 | 中 | 是 | M | 现有可钉 | 前奏返回 0、间隙/曲末恒相邻行无 -1 语义，翻译 diff 用原始 startTime 未计译文 offset（lyric_models.dart:98-115；lrc_parser.dart:174-178） |
| APP2-141 | 确认 | 低 | 否 | S | 现有可钉 | docChanged 仅比行数，同行数换歌不重建键/锚点/滚动，420ms Timer 亦不保存（lyric_view.dart:66-73,200-204） |
| APP2-142 | 确认 | 低 | 否 | S | 现有可钉 | No lyrics loaded 与 HUD 直用 Builtin 常量未走 l10n，statusDescription 则无显示调用方属死文案（lyric_view.dart:252；visualizer_hud.dart:114） |
| APP2-143 | 确认 | 中 | 否 | M | 现有可钉 | _inFlight 时立即返回不共享 Future、直写目标无原子写/长度校验、existsSync 跳过截断文件（milkdrop_builtins.dart:39,70,81-84） |
| APP2-144 | 确认 | 低 | 否 | S | 现有可钉 | builtin id 直接拼接可 ../ 越根，但非 builtin 路径本就原样放行、无安全边界，仅契约卫生（milkdrop_preset.dart:218,228-235） |
| APP2-145 | 确认 | 低 | 否 | S | 现有可钉 | matchesReference stem 兜底不限 isBuiltin、builtinRelTail 只认目录段，同名用户预设可串位（milkdrop_preset.dart:164-166,200-212） |
| APP2-146 | 确认 | 低 | 否 | M | 需新建 | build 与 33ms tick 均 resolveFilePath，builtin 缺失时递归 listSync 全树扫描无缓存（visualizer_viewport.dart:404,753；milkdrop_preset.dart:247） |
| APP2-147 | 确认 | 中 | 否 | M | 现有可钉 | maxPerDir 只截单目录、扫描器逐个 parseFile 无总量帽，resolveBuiltinDir 同步 scanFolder 探活（milkdrop_library.dart:74,190-210；milkdrop_preset.dart:400；milkdrop_roots.dart:68） |
| APP2-148 | 误报 | - | 否 | S | 无 | calloc 失败抛错、原生回读按 needed 含 NUL memcpy 且缓冲不足拒绝、resize 原样设宽高不钳制（projectm_bridge.cpp:1122-1123,1403-1405；projectm_native_bridge.dart:426） |
| APP2-149 | 确认 | 中 | 是 | S | 现有可钉 | failed/timedOut 每 5s 无上限无退避自动 retry，坏文件将无限原生解析与横幅翻动（projectm_bridge_contract.dart:271,293,296-302） |
| APP2-150 | 确认 | 低 | 否 | S | 现有可钉 | 缺库时 factory 在页面 build 反复 reprobe 试开，生产无 bridge dispose 调用故单例不重建仅为潜在面（visualizer_page.dart:493；projectm_native_bridge.dart:628-661） |
| APP2-151 | 确认 | 低 | 否 | M | 需新建 | build 内 process/update 推进物理，舞台门控挡住切页但窗口隐藏时 _onSpectrumFrame 仍转发（visualizer_viewport.dart:649-667；visualizer_stage.dart:164-185） |
| APP2-152 | 确认 | 低 | 否 | S | 现有可钉 | 模型每次通知无去重直发 setActive FFI（非音频帧率，频谱为独立 notifier），原生 false 还递增 generation（visualizer_viewport.dart:260,284-292；projectm_bridge.cpp:1164-1167） |
| APP2-153 | 确认 | 中 | 否 | M | 需新建 | _loadMilkdropLibrary 无代际校验，扫描返回整体替换列表可覆盖期间导入项（visualizer_page.dart:232-271,337-346） |
| APP2-154 | 存疑 | 中 | 否 | S | 现有可钉 | handler 不查 active 且 autofocus，缺 IndexedStack 保活时焦点是否被 shell 收走的实证（visualizer_page.dart:154-169,452-470；shell.dart:368-385） |
| APP2-155 | 确认 | 低 | 否 | S | 现有可钉 | 歌词正/负缓存仅换源清、_metadataCache 永不淘汰且无 mtime 失效（online_lyrics_service.dart:38-59；milkdrop_preset.dart:89,98-107） |
| APP2-156 | 确认 | 低 | 否 | S | 现有可钉 | MediaSyncService.dispose 无守卫、startAutoSync 不查 _disposed，Mock dispose 后仍可 initialize/loadPreset（media_sync_service.dart:161,484-492；projectm_bridge_contract.dart:367-394） |
| APP2-157 | 误报 | - | 否 | S | 无 | 配置反序列化已按抽屉范围钳制全部滑杆且 barCount 归一 {32,64}，越界断言不可达（visualizer_types.dart:380,398-405,566；visualizer_drawer.dart:165-286） |
| APP2-158 | 确认 | 低 | 否 | S | 需新建 | didUpdate 与 build 各算 _milkdropGroups 全量排序、Column 全量建行、隐退仅 IgnorePointer 无 ExcludeSemantics（visualizer_hud.dart:66,102-135,208-225,232-244） |
| APP2-159 | 确认 | 低 | 否 | S | 无 | loadLocalLrcFile 全仓无调用、Mock 在生产文件、drawer 与 widgets 循环 import、_disposeDelegates 只清 delegate（media_sync_service.dart:14,464；visualizer_drawer_widgets.dart:7；visualizer_viewport.dart:526-528） |
| APP2-160 | 确认 | 低 | 是 | S | 现有可钉 | 单文件选择器只收 milk 而扫描支持 milkdrop、目录导入自动选中首项、本地 LRC 失败静默 return（visualizer_page.dart:196-200,319,392-397） |
| APP2-161 | 确认 | 低 | 否 | M | 现有可钉 | 现有测试仅覆盖配置/落盘正常路径，五项特定行为无对应关键词用例（milkdrop_builtins_test.dart:82；lyrics_subsystem_test.dart:769） |
| APP2-162 | 确认 | 低 | 否 | S | 需新建 | 折叠时 150ms Timer 照常轮询 seq、build 时 _totalControls 全量遍历注册表无缓存（debug_hud.dart:34-43,58-66,96） |
| APP2-163 | 确认 | 低 | 否 | S | 需新建 | Container width:390 写死且父级仅 Positioned right:12 无宽度钳制，窄窗溢出（debug_hud.dart:82；main.dart:358-362） |
