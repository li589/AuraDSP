| APP2-56 | 确认 | 中 | 否 | S | 现有可钉 | 监听不比对文本、纯选区变化也重搜并回写选区，守卫只挡自身同步环（liveprog/find_replace_bar.dart:56,77-83,130-151） |
| APP2-57 | 确认 | 中 | 否 | M | 需新建 | 收敛只做绝对路径字符串前缀、无符号链接解析，递归枚举默认跟随链接，删/改名可落库外（liveprog/liveprog_library.dart:93,130,162-177） |
| APP2-58 | 确认 | 高 | 否 | M | 现有可钉 | 操作符规整先按 // 切分后才护字符串、等号对齐只数 = 个数，字符串内容可被静默改写（liveprog/eel_editor_support.dart:313-322,380-425） |
| APP2-59 | 确认 | 中 | 是 | S | 现有可钉 | 任一侧空 id 即仅比 path 且现有测试钉死双向通配，槽内空 id 时同包多行同亮（plugins/plugins_list.dart:106-109,284-300） |
| APP2-60 | 确认 | 中 | 否 | S | 需新建 | 错误分支要求 err 非空，st<0 且 err 为空（乃至初始 st=0）落入绿色编译成功文案（liveprog/console/liveprog_console_panel.dart:54-57,156-167） |
| APP2-61 | 确认 | 中 | 否 | S | 现有可钉 | 不区分大小写时以 toLowerCase 偏移索引原文且匹配长用 query.length，长度变化字符后错位（liveprog/find_replace_bar.dart:98-107） |
| APP2-62 | 确认 | 低 | 否 | S | 现有可钉 | $ 展开子项被反证（Dart replaceAll 不解析 $1，eel_editor_support.dart:324-325），但 replaceAll 后选区恒置 0、替换含查找词会重命中（liveprog/find_replace_bar.dart:199,216-221） |
| APP2-63 | 确认 | 中 | 否 | M | 需新建 | listDirAsync 只是 Future 回调仍在 UI isolate，逐文件 gateCheck 整读至 1MB 仅判放行（liveprog/liveprog_library.dart:40-50,117-153） |
| APP2-64 | 确认 | 中 | 否 | S | 现有可钉 | renamePath 不校验扩展名且忽略旧文件删除返回值仍报成功，改名后可从列表消失或新旧并存（liveprog/liveprog_library.dart:185-202） |
| APP2-65 | 确认 | 低 | 否 | S | 需新建 | 加载为 null、重命名/删除失败均无提示，重命名控制器不 dispose，多处 await 后未查 mounted（liveprog/library/liveprog_library_dialog.dart:319-372,404-410） |
| APP2-66 | 确认 | 中 | 否 | S | 现有可钉 | save 目标目录不存在静默回退本地库且不做收敛，名称校验漏保留名/尾随点，大写扩展名存成双扩展（liveprog/liveprog_library.dart:209-218；liveprog/library/liveprog_library_dialog.dart:251-277） |
| APP2-67 | 确认 | 高 | 否 | S | 需新建 | 枚举索引与写回完全不计 minVal，min≠0 时显示与下发引擎值整体错位一格（liveprog/sliders/liveprog_sliders_panel.dart:643-646,703-706） |
| APP2-68 | 确认 | 中 | 否 | S | 需新建 | 步长吸附以 0 为锚不以 minVal 为锚，解析器可产 Infinity 且面板未校验有限性即 round/clamp（liveprog/sliders/liveprog_sliders_panel.dart:731-735,778-784） |
| APP2-69 | 确认 | 中 | 是 | M | 现有可钉 | 引擎/解析器支持 slider1..64，但大纲正则只认 1-8、模板写 1..8、linter 注释称查越界实无此项且高亮只认 spl[01]（liveprog/code_outline_panel.dart:59；liveprog/liveprog_library.dart:228；liveprog/eel_editor_support.dart:25-28,93,602-650） |
| APP2-70 | 确认 | 低 | 否 | S | 现有可钉 | 大纲只跳过以 // 或 /* 开头的行，块注释续行假符号入选而 //slider 真声明被跳过（liveprog/code_outline_panel.dart:57-64） |
| APP2-71 | 确认 | 中 | 否 | L | 需新建 | 整包打平为单个 ListView 行且 Column 内 for 急切构建全部子项，大包懒构建与回收失效（plugins/plugins_list.dart:248-262,457-459） |
| APP2-72 | 确认 | 中 | 否 | S | 需新建 | 列表与 Hero 名称 Text 均无 Flexible/ellipsis，长名加角标时 Row 溢出（plugins/plugins_list.dart:822-833；plugins/plugins_hero.dart:759-761） |
| APP2-73 | 确认 | 中 | 是 | S | 需新建 | noRoute 时 A/B 与声道条仍以 group=-1 展示，阶段下拉与 APO 三动作未纳入 locked/isBusy 门控且 manager 无兜底（plugins/plugins_hero.dart:466-477,704-734,887-921） |
| APP2-74 | 确认 | 中 | 否 | M | 需新建 | 行 build 同步 stat、失效目录打开按钮仍启用、每次勾选立即 onRescan 且 scan 无防抖，混合态全选点击变全清（plugins/plugin_scan_dirs_section.dart:79-88,145-160,214-226） |
| APP2-75 | 确认 | 低 | 否 | M | 需新建 | 控制台/Hero/列表/脚本库多处完整英文文案硬编码未走 l10n（liveprog/console/liveprog_console_panel.dart:148-170；plugins/plugins_hero.dart:28,280,928-931；plugins/plugins_list.dart:1027） |
| APP2-76 | 确认 | 低 | 是 | M | 需新建 | isZh 二分使 ja 回落英文，分类/搜索/展开/滚动为 static 跨实例共享且展开集只增（liveprog/eel_manual_panel.dart:32-37,170-173,192,346-395） |
| APP2-77 | 确认 | 低 | 否 | S | 现有可钉 | 无 didUpdateWidget 迁移监听与高亮，现调用方 _code 为 late final 不触发但契约脆弱（liveprog/find_replace_bar.dart:52-75；liveprog_page.dart:111） |
| APP2-78 | 确认 | 低 | 否 | S | 需新建 | _checkDirsAsync 无 await 同步跑完 existsSync、加载指示来不及渲染，目录列表未去重（liveprog/library/liveprog_library_dialog.dart:143-150,198-221） |
| APP2-79 | 确认 | 低 | 是 | M | 需新建 | 复位逐个下发触发多次通知/重载，post.gain 用裸字符串 id，通道页恒 8 声道（liveprog/sliders/liveprog_sliders_panel.dart:124-160,391,524-535） |
| APP2-80 | 确认 | 低 | 否 | S | 现有可钉 | addPiece 逐字符调 _matchKindAt 线性扫描命中表，大脚本多命中时 buildTextSpan 近 O(n×m)（liveprog/eel_editor_support.dart:78-86,155-175） |
| APP2-81 | 确认 | 低 | 否 | M | 现有可钉 | compute 逐逻辑行 TextPainter layout 且文本一变缓存即失效，widthFor 钳位 90 后大行号加错误图标可溢出（liveprog/line_number_gutter.dart:38-84,128-145） |
| APP2-82 | 确认 | 低 | 否 | S | 无 | bundle 的 collapsed 参数被丢弃、slots 分支内三元恒定、listAll 生产无调用、未测耗时显 0ms、APO 对话框重复重算（plugins/plugins_list.dart:356-365；plugins/plugins_slots.dart:109-143；liveprog/console/liveprog_console_panel.dart:95） |
| APP2-83 | 确认 | 低 | 否 | M | 现有可钉 | 现有测试只钉通配正例与查找正例，未见混合 id 多行同亮、选区劫持、格式化字符串、枚举 min 偏移、改扩展名与符号链接收敛用例（plugins/plugins_list.dart:106-109；liveprog/find_replace_bar.dart:77-138） |
