# TLS 分区审查登记：tools/ 全部手写源文件

- 范围：`feature/linux` @ `f40a7451`，`tools/` 下全部手写源文件（bin/、remote/ 含 agentd、debug/、probe/、windows/、uitest/、resource_pipeline/、calibration/ 及根脚本），只读审查，未修改仓库任何文件。
- 近期改动接缝：`git diff --name-only 843c9c5b..HEAD -- tools/` 共 14 个文件（tools/README.md、bin/dart_tester_crash_probe.py、bin/gen_report.py、bin/patch_flutter_tester_profiler.py、bin/run_dart_tests.py、probe/aoci_build_update.py、probe/aoci_e_scale_report.py、probe/aoci_efix.py、probe/aoci_entry_lint.py、probe/aoci_mcp.ps1、remote/agentd/jobctl.py、uitest/ui_case_gen.py、windows/build_windows.ps1、windows/perf_regression.py），通读时已格外注意。
- 统计：**171 条（高 25 / 中 112 / 低 34）**；需 owner 裁定 31 条。跨组同根因已合并：中文输出未钉 UTF-8（七组合一，TLS-01）、ctypes 未设 argtypes/restype（三组合一，TLS-11）。assert 当校验（TLS-43、TLS-137、TLS-164、TLS-68）与非原子写/覆盖（多处）为同类但各自带独立问题，未合并、条目内互引。
- 校准：高=会崩/数据错/安全/契约破坏；中=特定条件出错或明显维护陷阱；低=卫生问题。存疑条目标「存疑」并写明缺什么证据。

---

## A 组：bin/abi_consistency.py、bin/progress_ui.py、bin/run_dart_tests.py、bin/gen_report.py

### TLS-01 [高] 一大批工具中文状态输出未钉 UTF-8，cp1252/GBK 控制台首个中文打印即崩（七组同根因合并）
- 位置：tools/bin/abi_consistency.py:669-686；tools/bin/gen_report.py:17-18,385-387；tools/bin/progress_ui.py:711；tools/bin/dart_swallow_scan.py:312；tools/bin/dist_manifest.py:269；tools/bin/fetch_via_api.py:239；tools/bin/patch_flutter_tester_profiler.py:175；tools/bin/push_via_api.py:86；tools/bin/verify_dll_copies.py:95；tools/bin/patch_id_scan.py:168；tools/gen_apo_param_layout.py:443-475；tools/gen_param_contract.py:196-200；tools/bin/scan_engine_strings.py:167-194；tools/gen_theme.py:156-166；tools/bin/rebuild_plugin_cache.py:97-163；tools/bin/assets_untracked_scan.py:76-125；tools/bin/fix_docs_links.py:104-115；tools/bin/check_doc_links.py:77-98；tools/bin/gen_engine_map.py:77-88；tools/bin/gen_reverb_presets.py:51-74；tools/bin/debug_log_scan.py:25-54；tools/remote/sync_artifacts.py（中文 help）；tools/remote/sync_to_vm.py；tools/debug/summarize_trace.py；tools/remote/vm_exec.py；tools/windows/perf_regression.py:132-133,508-569；tools/uitest/ui_case_gen.py:437-476；tools/uitest/ui_trace_collect.py:196-253；tools/probe/aoci_efix.py（多处）；tools/probe/probe_viz_cost.py；tools/probe/mem_private_blocks.py:75；tools/probe/aoci_e_scale_report.py；tools/probe/aoci_entry_lint.py；tools/calibration/cal2vdc.py:27-36,454-580；tools/resource_pipeline/sync_milkdrop_presets.py；agentd/jobctl 回显中文路径处
- 类别：平台条件/错误处理
- 证据：以上脚本均无 `sys.stdout/stderr.reconfigure(encoding="utf-8", errors="replace")`，而同仓 run_dart_tests.py:39-40、win_env_sanitize.py:72-73 已按 2026-12-01 J6b 定罪（GH windows 机 cp1252 控制台 UnicodeEncodeError 崩 runner）钉死。calibration/resource_pipeline 另三脚本只钉 stdout、无 stderr/replace。perf_regression 还打印 GBK 不可编码的 ↳ 且先打印后写产物；rebuild_plugin_cache 要打印插件名/路径等不可控文本；fix/check_doc_links 打印中文路径。dart_tester_crash_probe.py 本身亦未钉，现靠导入 run_dart_tests 的顶层副作用兜底（见 TLS-60）。
- 影响：门禁/工具在 cp1252 或 GBK 控制台首个中文打印即崩，掩盖真实判定（一机恒红、一机假绿同类）；perf_regression 崩在写产物前会丢整轮汇总；rebuild_plugin_cache 崩在体检打印阶段会中断整个重建。
- 建议：统一在入口钉 UTF-8（抽公共片段或逐文件三行），stdout+stderr+errors="replace"，与 run_dart_tests 同口径；merge_resources 经 packkit 已钉不在列。
- 需裁定：否

### TLS-02 [中] abi_consistency 双传 --viz-only+--bridges-only 零检查假绿，未知参数静默忽略
- 位置：tools/bin/abi_consistency.py:597-660,674-677
- 类别：正确性/错误处理
- 证据：两个 only 开关同时传入时各检查段都被对方的 only 条件跳过，脚本零检查仍报通过退出 0；参数解析不识别未知参数、拼写错误静默忽略。
- 影响：调用方传错参数时 ABI 门禁假绿，无任何提示。
- 建议：改 argparse 并对未知参数报错；双 only 互斥报错或明确取并集语义。
- 需裁定：否

### TLS-03 [中] abi_consistency 词法剥离与声明解析多处误读：字符串未消费、注释内声明被登记、重复声明静默覆盖、内联函数体调用当声明
- 位置：tools/bin/abi_consistency.py:104-124,150-175,465-478
- 类别：正确性
- 证据：strip_c_comments 引号分支首轮即 break、字符串内容未消费（实证吞 `//x";...` 一类形态）；parse_header 不剥注释，注释里的声明文本被当真声明登记；同名重复声明后写静默覆盖先写；bridge 正则把内联函数体内的调用当作声明。
- 影响：ABI 对账的输入集合可多可少，假红假绿都可能，且随头文件写法漂移。
- 建议：注释/字符串剥离做成单趟状态机；重复声明报错；声明正则锚定行首与分号结尾。
- 需裁定：否

### TLS-04 [中] ABI 门禁只比元数不比类型，optional 桥符号元数未比，typedef 未命中静默跳过
- 位置：tools/bin/abi_consistency.py:104-145,227-265,481-516,582-590
- 类别：契约一致性/测试缺口
- 证据：参数比对只数个数不比类型；optional 桥符号记 -1 后无任何检查；typedef 未命中时 arity=-1 静默跳过 B3；几何检查只抓 external int 字段。
- 影响：同元数改类型（如 int→double、指针↔整数）这类 ABI 破坏门禁全绿。
- 建议：至少对标量类别（整数/浮点/指针）做粗粒度类型比对；-1 路径改为显式报告而非跳过。
- 需裁定：是（类型级比对强度属门禁口径取舍）

### TLS-05 [中] 哨兵/B5/B4 子串弱匹配，注释文本即可假绿
- 位置：tools/bin/abi_consistency.py:397-408,540-558
- 类别：契约一致性
- 证据：M3 不锚定 _Static_assert、32 位期望值不校验；B5 只查子串 auradsp_abi 出现；B4 取首个匹配。注释或字符串里出现目标子串即算通过。
- 影响：哨兵被无意文本满足，真哨兵被删也无人发现。
- 建议：正则锚定完整断言形态并校验期望值；多匹配时逐个校验或报错。
- 需裁定：否

### TLS-06 [中] VizFrame 重复镜像判据可绕过，括号配对不处理字符串内括号
- 位置：tools/bin/abi_consistency.py:268-332
- 类别：契约一致性
- 证据：`from ctypes import Structure`、动态赋值 _fields_、扫描根之外的副本都不被判为重复镜像；_bracket_region 不处理字符串字面量内的括号；load_viz_mirror 可能拿到 sys.modules 里的旧模块（存疑，未实测复现）。
- 影响：VizFrame 布局镜像可悄悄多出一份并漂移，哨兵失效。
- 建议：判据改为按类名+_fields_ 赋值形态多路检测；括号配对先剥字符串；load 前清 sys.modules 条目。
- 需裁定：否

### TLS-07 [低] abi_consistency 缺文件 traceback 崩，common 头 update 静默覆盖同名声明
- 位置：tools/bin/abi_consistency.py:227-265,519-568
- 类别：错误处理
- 证据：bridges/geometry 文件缺失时未捕获异常裸崩；common 头合并用 dict update 静默覆盖同名声明；layout_of 异常未捕获。
- 影响：定位成本高；覆盖使对账对象悄悄换人。
- 建议：缺文件给明确报错退出；同名冲突报错；layout_of 失败带上下文报告。
- 需裁定：否

### TLS-08 [中] progress_ui 文件中继 closed.flag 先于事件排空被检查，终局事件可丢失
- 位置：tools/bin/progress_ui.py:393-411,627-662
- 类别：并发与RT/正确性
- 证据：宿主仅 sleep 0.15 后落 closed.flag，查看器 tail 轮询周期 0.1s 且先查 flag 再排空事件文件，flag 落地与最后一批事件写入的竞态窗口内终局事件（done/失败摘要）可被整批丢弃。
- 影响：进度窗停在未完成态或丢失败结论，用户误判构建结果。
- 建议：查看器见 flag 后再排空一轮事件文件才退出；或宿主写完事件并 fsync 后再落 flag。
- 需裁定：否

### TLS-09 [中] progress_ui 中继启动失败不删已建计划任务/目录，任务名仅含 pid 可碰撞互删
- 位置：tools/bin/progress_ui.py:165-203,334-373
- 类别：错误处理
- 证据：启动中途失败时已创建的一次性计划任务与中继目录不清理，任务在 23:59 仍会触发；任务名只含 pid，pid 复用/并发实例可撞名互删对方任务。
- 影响：残留任务在深夜莫名拉起查看器；并发构建互相破坏进度中继。
- 建议：失败路径 finally 清理任务与目录；任务名加随机后缀或 GUID。
- 需裁定：否

### TLS-10 [中] progress_ui 查看器事件队列无界架空宿主背压，畸形事件整批推迟
- 位置：tools/bin/progress_ui.py:224-230,542-575,588-612,614-662
- 类别：性能/并发与RT
- 证据：宿主侧 512 条背压被查看器无界队列架空；_drain 全量排空冻结 Tk 主循环、取消按钮点不动；一条畸形事件使整批解析推迟。
- 影响：事件洪泛时查看器假死、取消失效；坏事件拖住后续正常事件。
- 建议：查看器队列设上限并丢弃/合并进度类事件；_drain 分片让出主循环；畸形事件单条跳过并计数。
- 需裁定：否

### TLS-11 [中] ctypes 调用普遍未设 argtypes/restype 且忽略返回值（A/E/F 三组同根因合并）
- 位置：tools/bin/progress_ui.py:94-114（会话判读）；tools/windows/perf_regression.py:45,99-125,142-230（GetForegroundWindow 等，HWND 截断风险）；tools/probe/ 多处（mem_* 探针族、find_file_holders、mc_monitor_rec 的 pa_simple 只设 restype，共十处）；tools/remote/agentd/agentd.py:66-83 的 pid_alive 一半同此（该条另有独立问题见 TLS-81）
- 类别：内存安全/平台条件
- 证据：未设 argtypes 时 ctypes 按 int 传参，64 位 HANDLE/HWND/指针靠高位恰为零侥幸；restype 未设时返回值按 int 截断；progress_ui 忽略 BOOL 返回，边缘会话误判。项目铁律明确要求 ctypes 调 ABI 传满参数、最好设 argtypes。
- 影响：句柄高位非零或返回值需 64 位时静默截断，探针结论/会话判读错误且难复现。
- 建议：逐处补 argtypes/restype 并检查返回值；探针族可抽公共签名表。
- 需裁定：否

### TLS-12 [低] ProgressUI「永不抛」不成立，_send 无锁，done 挤兑失败静默丢终局
- 位置：tools/bin/progress_ui.py:293-332,375-411
- 类别：并发与RT/错误处理
- 证据：advance/str() 转换在 try 之外，异常可穿透进构建主流程；_send 无锁，多线程并发写事件交错；队列满时 done 事件挤兑失败被静默丢弃。
- 影响：进度组件反噬构建；终局状态丢失。
- 建议：公开方法全包 try；_send 加锁；done 类事件走保底通道或挤兑时优先保留。
- 需裁定：否

### TLS-13 [高] run_dart_tests 任一轮 DNC 即全文件定性环境失败，掩盖后续真断言失败
- 位置：tools/bin/run_dart_tests.py:341-370,381-399
- 类别：契约一致性/测试缺口
- 证据：env_shape 单调累积——任一轮出现 did-not-complete，该文件即整体定性为环境失败（退出码 2 降级），后续轮次的真断言失败不再改变定性；输出文案与实际判定口径不符。B13 已定罪为上游引擎缺陷后，此降级口径的掩盖面更大。
- 影响：真回归被环境失败标签吞掉，门禁假绿/降级，恰是 B13 止 flake 后最需防的形态。
- 建议：全轮 DNC 才算环境失败、或多数轮次口径；任一轮出现明确断言失败即按真失败定性。
- 需裁定：是（全 DNC 还是多数属门禁口径取舍）

### TLS-14 [中] DNC 识别靠尾部 400 行子串 "did not complete"，双向误判
- 位置：tools/bin/run_dart_tests.py:129,142-146,235-249
- 类别：正确性
- 证据：判定只看输出尾部 400 行是否含该子串：测试自身打印含此串的日志即误判 DNC；DNC 行被后续输出顶出尾部窗口则漏判。
- 影响：与 TLS-13 叠加放大误定性概率。
- 建议：锚定 flutter test 的 DNC 行完整形态（文件路径+标记），并全量扫描而非尾部窗口。
- 需裁定：否

### TLS-15 [中] run_dart_tests 上游崩溃归因无条件断言，WER 只查首跑可误认领同期崩溃
- 位置：tools/bin/run_dart_tests.py:180-206,341-349,381-387
- 类别：契约一致性
- 证据：Linux 上也打印 flutter#191069 归因，与文件头口径矛盾；WER 事件只在首跑后查询，可把同期其它 flutter_tester 崩溃认领到本文件；三 exe 各 90s 超时叠加约 270s。
- 影响：归因结论误导 B13 类问题判读；门禁耗时被无谓拉长。
- 建议：归因文案按平台/证据分级；WER 按时间窗与本轮严格对齐；超时预算总量封顶。
- 需裁定：是（B13 结案表述口径）

### TLS-16 [中] run_one 强杀只杀 flutter 包装进程留孙进程，异常路径不清理
- 位置：tools/bin/run_dart_tests.py:224-280
- 类别：错误处理/并发与RT
- 证据：超时强杀只杀包装进程，flutter_tester 孙进程残留占锁/占端口；Popen 抛错未捕获；KeyboardInterrupt 不清理子进程；reader.join 超时后读 tail 有竞态；stdin 未设 DEVNULL。
- 影响：残留进程污染后续轮次与下一轮门禁，制造新的 flake 源。
- 建议：进程组/作业对象整树强杀；异常路径 finally 清理；stdin=DEVNULL。
- 需裁定：否

### TLS-17 [中] ANDROID_ONLY 漏登记 android_session_state_test.dart，三清单无对账自检
- 位置：tools/bin/run_dart_tests.py:53-101,300-330
- 类别：契约一致性/测试缺口
- 证据：实查 android_session_state_test.dart 未登记进 ANDROID_ONLY；WINDOWS_ONLY/ANDROID_ONLY 等三清单无存在性与 @TestOn 对账自检——2026-12-01 J6 红正是同类漏登记（@TestOn('windows') 文件漏登记 WINDOWS_ONLY）。
- 影响：平台专属测试在错误平台被跑或被跳，红/绿都失真。
- 建议：补登记；加自检：清单条目必须存在、带 @TestOn 的文件必须在对应清单。
- 需裁定：否

### TLS-18 [低] run_dart_tests 退出码 2 三义混用，摘要计数不对账，超时参数无校验
- 位置：tools/bin/run_dart_tests.py:283-330,371-403
- 类别：契约一致性
- 证据：退出码 2 同时表示环境失败/无匹配文件/无 flutter；摘要计数与逐文件结果不对账；超时参数无范围校验。
- 影响：CI/脚本调用方无法区分三种完全不同的处置。
- 建议：退出码分开编码并在头注登记；摘要加对账断言；参数校验。
- 需裁定：是（退出码语义属调用方契约）

### TLS-19 [中] gen_report 硬编码旧叙事与动态数据混排，摘要无条件断言超界 0
- 位置：tools/bin/gen_report.py:128-365
- 类别：契约一致性
- 证据：报告内硬编码 2026-10-19 时点叙事、参数 214 条（实为 238）、别名组 24 等旧数字，与实时解析数据混排；摘要无条件断言「超界 0」不看实际计算。
- 影响：报告看似现行实则半旧，数字互相矛盾，误导判读。
- 建议：硬编码叙事改为动态生成或明确标注历史快照日期；摘要断言改为实际计算结果。
- 需裁定：是（该报告是历史快照还是活文档）

### TLS-20 [中] gen_report 数据源为无新鲜度校验的 _scan_cache.json 与实时解析混拼
- 位置：tools/bin/gen_report.py:32-43,90-107
- 类别：契约一致性/错误处理
- 证据：读 _scan_cache.json（当前仓库不存在该目录，缓存缺失即 traceback）且不校验其生成时点/源码哈希，与实时解析结果混拼成同一报告；reverb 数据为空时 IndexError；存在除零路径。缓存本身另有数据错误（见 TLS-58）。
- 影响：报告可由任意陈旧缓存生成且无标记；缺缓存直接崩。
- 建议：缓存带源码指纹并校验，不符即重扫或报错；空数据/除零防御。
- 需裁定：否

### TLS-21 [中] gen_report 参数解析靠全行数值 token 顺序，跨行 PARAM 静默漏登
- 位置：tools/bin/gen_report.py:45-77
- 类别：正确性
- 证据：按行内数值 token 出现顺序猜 min/max/default，宏、科学计数法、表达式即错位；跨行 PARAM 宏静默漏登且无总数对账。
- 影响：报告参数表错位/缺行无任何报错。
- 建议：复用 gen_param_contract 的锚定正则；解析行数与表内 PARAM 总数对账。
- 需裁定：否

### TLS-22 [低] gen_report git_anchor 不查 returncode 未钉编码，git 失败误报「工作区洁净」
- 位置：tools/bin/gen_report.py:20-30
- 类别：错误处理
- 证据：subprocess 不查退出码、未钉 encoding，git 失败时空输出被判为工作区洁净写入报告。
- 影响：报告锚点信息假绿。
- 建议：查 returncode 并钉 utf-8，失败时明示未知。
- 需裁定：否

### TLS-23 [低] gen_report 错误串分类子串误判，Markdown 未转义
- 位置：tools/bin/gen_report.py:109-117,185-194,280-285
- 类别：正确性
- 证据：分类用子串匹配，"ir" 命中 first/direct 等无关词；写入 Markdown 的内容未转义，含 |/反引号即破表。
- 影响：报告分类错位、表格损坏。
- 建议：词边界匹配；Markdown 单元格转义。
- 需裁定：否

### TLS-24 [低] gen_report 顶层执行无 main 守卫，未知参数忽略，非原子覆写毁旧报告
- 位置：tools/bin/gen_report.py:8-18,32-39,384-387
- 类别：错误处理/死代码与冗余
- 证据：模块顶层直接执行生成，import 即触发；未知参数静默忽略；覆写非原子，中途崩溃毁掉旧报告；有死变量。
- 影响：误引即改写报告；崩溃留半成品。
- 建议：main 守卫+argparse；临时文件+rename 原子写；删死变量。
- 需裁定：否

### TLS-25 [低] progress_ui 环境开关三套口径不一致，--serve-file 缺参 IndexError，--demo 被禁用时空跑假绿
- 位置：tools/bin/progress_ui.py:67-81,142-144,684-711
- 类别：契约一致性
- 证据：NESTED 认任意非空、PROGRESS_UI 只认 "1"、NO_UI 认四种真值，三套口径并存；--serve-file 缺参裸 IndexError；--demo 在进度被禁用时空跑仍退出 0；keep_open 事后勾选无效。
- 影响：开关行为不可预测，排障时误判。
- 建议：统一真值口径并登记；参数校验；demo 被禁用时明示并非零退出或明确说明。
- 需裁定：否


---

## B 组：bin/dart_swallow_scan.py、bin/win_env_sanitize.py、bin/dist_manifest.py、bin/fetch_via_api.py、bin/patch_flutter_tester_profiler.py、bin/push_via_api.py、bin/verify_dll_copies.py、bin/patch_id_scan.py

（凭据面结论：fetch/push_via_api 走已登录 gh CLI，无 Authorization 头拼装、无凭据入日志问题。）

### TLS-26 [高] dart_swallow_scan 循环包壳判定可绕过，敷衍理由实证过 R4
- 位置：tools/bin/dart_swallow_scan.py:187-209,227-268
- 类别：契约一致性/测试缺口
- 证据：in_loop 只看 catch 后下一 token 是否 continue，隐式下一轮、finally 路径不要求 swallowThrottled；has_marker 搜整个 catch 体，`// swallow: ok` 式敷衍理由实证可过 R4；留痕子串匹配，xswallow 也算标记。
- 影响：吞异常纪律门禁可被形式合规绕过，真吞错无留痕。
- 建议：循环判定按 AST/块结构而非下一 token；marker 锚定注释形态并要求理由长度/关键词；子串改词边界。
- 需裁定：否

### TLS-27 [中] dart_swallow_scan 词法剥离不支持 Dart 嵌套块注释，扫描目录缺失时空集假绿
- 位置：tools/bin/dart_swallow_scan.py:69-128,212-218,279-311
- 类别：正确性
- 证据：Dart 块注释可嵌套，剥离器按首个 */ 结束，实证误报；扫描目录不存在时得到空集并判通过。
- 影响：误报侵蚀门禁可信度；路径写错时门禁假绿。
- 建议：嵌套计数剥离；目录缺失/文件数为 0 时报错而非通过。
- 需裁定：否

### TLS-28 [高] win_env_sanitize 定长 memmove(65536) 越界读环境块，访问违例救不回
- 位置：tools/bin/win_env_sanitize.py:125-168
- 类别：内存安全
- 证据：对环境块定长 memmove 65536 字节，不以实际块长为界；注释声称「越界折半」但实现无此逻辑；越界读触发访问违例（非 OSError），Python 层 try/except 救不回，进程直接崩。
- 影响：环境块较小时工具崩溃，且崩在净化子进程环境的关键路径上。
- 建议：先查环境块实际长度再按长拷贝；或改走 GetEnvironmentStringsW 逐串读取。
- 需裁定：否

### TLS-29 [中] win_env_sanitize 命令解析漏带扩展名命令，批处理转发未隔离 cmd 元字符
- 位置：tools/bin/win_env_sanitize.py:232-283
- 类别：正确性/安全
- 证据：cmake.exe/flutter.bat 等带扩展名命令不在 PATH 查找原名；带目录的 .bat 判 is_batch=False；批处理转发未隔离 %VAR%/&/^ 等 cmd 元字符，参数含这些字符即被 cmd 重新解释。
- 影响：命令找不到或参数被篡改执行，属注入面。
- 建议：按 PATHEXT 展开查找；批处理判定看扩展名不看目录；转发参数做 cmd 转义或改走 CreateProcess 直调。
- 需裁定：否

### TLS-30 [中] win_env_sanitize 无条件改写全部变量名大写、PATH 丢空段、无条件覆盖 MSBUILDDISABLENODEREUSE=1
- 位置：tools/bin/win_env_sanitize.py:161-208
- 类别：契约一致性
- 证据：净化时把所有环境变量名强制大写（改变大小写敏感的工具行为）、PATH 空段被丢弃（空段在部分语义下代表当前目录）、MSBUILDDISABLENODEREUSE 无条件覆盖为 1 不尊重调用方设置。
- 影响：净化后的环境与调用方预期悄悄不同，构建行为漂移难定位。
- 建议：保留原名大小写仅去重；PATH 空段保留或明示；覆盖项改为仅在未设置时填默认值。
- 需裁定：是（环境改写口径属行为取舍）

### TLS-31 [高] dist_manifest is_artifact 只认 .so 结尾，漏收 libprojectM-4.so.4 必需载荷
- 位置：tools/bin/dist_manifest.py:91-113
- 类别：契约一致性
- 证据：is_artifact 以 .so 结尾判定，libprojectM-4.so.4 实证返回 False——而 projectM 是三平台发行必需、缺桥拒包；反之 plugin_host_notes.txt 被收录进清单。
- 影响：清单与 check-archive 对必需载荷失明，缺 projectM 的包可过清单校验。
- 建议：后缀判定认 .so.<版本> 形态；收录规则按载荷白名单而非扩展名猜测。
- 需裁定：否

### TLS-32 [中] dist_manifest 归档校验可被重复成员覆盖、前缀外产物忽略、空清单判 OK
- 位置：tools/bin/dist_manifest.py:143-224
- 类别：契约一致性
- 证据：归档成员用 dict 收纳，重复成员后写覆盖先写；清单前缀之外的产物被忽略不报；空清单判 OK 绕过校验；反斜杠成员归一后回读 KeyError 裸崩；清单非 UTF-8 未捕获。
- 影响：归档结构异常（重复/多余/空）全可假绿。
- 建议：重复成员报错；前缀外成员报错或明示；空清单判失败；编码错误给明确报错。
- 需裁定：是（归档结构口径）

### TLS-33 [中] dist_manifest --check 不校验 version/commit/branch/platform，git 失败记 dirty=no
- 位置：tools/bin/dist_manifest.py:65-88,116-140,255-278
- 类别：契约一致性
- 证据：--check 只比文件集/哈希，不核清单登记的 version/commit/branch/platform 与当前构建是否一致；git 查询失败时 dirty 记 no 仍写清单；--dist-dir 指向仓库外时仍取本仓版本登记。
- 影响：旧包清单可冒充本轮产物通过校验，版本归属错误。
- 建议：--check 增加四字段与当前 HEAD/平台对账；git 失败拒绝写清单；dist-dir 与仓库关系校验。
- 需裁定：是（校验强度口径）

### TLS-34 [高] fetch_via_api 可写入父对象缺失的不完整历史并更新 remote-tracking ref
- 位置：tools/bin/fetch_via_api.py:168-230,255-268
- 类别：正确性/数据安全
- 证据：合并提交第二父链、单次 >1000 提交、本地对象不完整三种情形下，只补 tree 不补 parents、撞到本地已有对象即停，随后仍 update-ref 更新 remote-tracking ref——仓库里留下父缺失的历史且 ref 指向它。
- 影响：本地仓库历史损坏，后续 merge/fsck 才暴露，修复成本高；且该工具正是在网络受限时用的兜底通道。
- 建议：写入前校验父链闭包完整性，不完整即拒绝更新 ref 并报告缺口；>1000 提交分段拉取。
- 需裁定：否

### TLS-35 [中] fetch_via_api origin 解析不了多种形态时静默回退 li589/AuraDSP
- 位置：tools/bin/fetch_via_api.py:80-94,205-215,261-267
- 类别：正确性/安全
- 证据：ssh:// 形态、host alias、带端口的 origin 解析失败时静默回退写死 li589/AuraDSP；.git 子串删除可误删路径中段；分支名未 URL 编码；update-ref 无 CAS（旧值校验）。
- 影响：fork/改名仓库被悄悄拉错上游；并发更新 ref 无保护。
- 建议：解析失败报错而非回退；分支名 quote；update-ref 带旧值做 CAS。
- 需裁定：否

### TLS-36 [高] patch_flutter_tester_profiler 验证假绿：不查 returncode、不确认 tester 启动、半打补丁仍删快照返回 0
- 位置：tools/bin/patch_flutter_tester_profiler.py:75-112,129-158,196-237
- 类别：契约一致性
- 证据：verify 不查子进程 returncode、不确认 tester 真启动；2 个文件只打上 1 个时仅 WARN，仍删除快照并返回 0；rebuild 不查退出码且返回值被调用方忽略。
- 影响：补丁半生效被报成功，B13 类量测在错误前提下进行。
- 建议：verify 必须确认 tester 启动并查退出码；半打即失败且保留快照；rebuild 失败向上传播。
- 需裁定：否

### TLS-37 [高] patch_flutter_tester_profiler 备份不绑定 SDK 版本，--restore 可把旧源码覆盖回新 SDK
- 位置：tools/bin/patch_flutter_tester_profiler.py:89-112,160-195,205-226
- 类别：数据安全/契约一致性
- 证据：备份不记录 SDK 版本，SDK 升级后 --restore 把旧版 flutter_tools 源码覆盖回新 SDK；无备份但有 MARK 时仍报还原完成；不执行 3.50.3 退役检测；--status 会跑 flutter.bat，可能触发快照重建（只读命令带副作用）。
- 影响：SDK 被静默降级混装，后续构建/测试行为不可信。
- 建议：备份绑定 SDK 版本+文件哈希，restore 前校验；无备份明示失败；--status 纯只读。
- 需裁定：是（退役检测与 A5 升级时点相关）

### TLS-38 [高] push_via_api 不校验显式分支与当前 HEAD 关系，reset --hard 可覆盖 fetch 期间的新修改
- 位置：tools/bin/push_via_api.py:76-88,188-224
- 类别：数据安全
- 证据：内容恒取当前 HEAD 却可指定任意分支名推送，成功后对当前分支 reset --hard；工作区干净检查在 fetch 之前，长 fetch 期间产生的新修改会被 reset 覆盖；ignored 文件变 tracked 不受保护。
- 影响：推错分支内容、丢失未提交修改，都是不可逆数据损失面。
- 建议：显式分支必须等于当前分支或校验 HEAD 归属；reset 前重查干净状态；ignored→tracked 冲突预检。
- 需裁定：是（推送语义属行为取舍，但数据损失面建议优先修）

### TLS-39 [中] push_via_api 分叉回退先原生 git fetch，与脚本存在前提矛盾；tree 偶然相同可实质回滚远端
- 位置：tools/bin/push_via_api.py:88-133
- 类别：正确性
- 证据：分叉回退路径先跑原生 git fetch，而本脚本存在前提正是 443 不通；不区分「本地落后」与「真分叉」；tree 偶然相同时可重放旧提交、实质回滚远端而不报错。
- 影响：回退路径在目标环境必失败；极端情形远端被静默回滚。
- 建议：回退走同一 API 通道；落后/分叉分开处置；重放前校验远端头未被回退。
- 需裁定：否

### TLS-40 [中] push_via_api diff 重放漏 rename/copy/typechange/gitlink，合并提交被压成单父
- 位置：tools/bin/push_via_api.py:134-174
- 类别：正确性
- 证据：diff 重放不处理 rename/copy/typechange/子模块 gitlink；文件名按行拆未解 C 引用转义；ls-tree 路径当 pathspec 用；合并提交重放后变单父。
- 影响：含上述形态的提交经 API 推送后内容/历史与本地不一致且不报错。
- 建议：不支持的形态显式报错拒绝推送，而非静默变形。
- 需裁定：否

### TLS-41 [中] push_via_api 声称 sha 逐字一致实则时区转 UTC、消息 strip 丢尾换行
- 位置：tools/bin/push_via_api.py:1-18,58-73,175-186
- 类别：契约一致性
- 证据：提交时间时区被转 UTC、消息 strip 丢尾换行，生成的提交 sha 与本地并不逐字一致，README 同错。
- 影响：以 sha 对账的流程（bundle 基点、哈希抽验）在此通道上系统性对不上。
- 建议：保留原始时区与消息字节；或修正文档口径并在输出中明示新 sha。
- 需裁定：是（保真还是改口径）

### TLS-42 [中] push_via_api 完整性校验全用 assert，python -O 下失效
- 位置：tools/bin/push_via_api.py:140-168
- 类别：正确性
- 证据：树/对象完整性校验全是 assert，-O 运行时整段消失，可推送错误树。同类：TLS-68、TLS-137、TLS-164。
- 影响：校验形同虚设的运行形态下推坏远端。
- 建议：改显式 if+raise。
- 需裁定：否

### TLS-43 [中] verify_dll_copies 把二进制写进源码 runner 目录，与现行布局脱节
- 位置：tools/bin/verify_dll_copies.py:1-27,94-114,134-220
- 类别：契约一致性
- 证据：分发目标是源码树 runner 目录，与现行 staging/安装布局脱节；不分发 plugin_host_x86/auravaio_bridge；README 称「仅校验」与实现实际写文件矛盾。
- 影响：往源码树塞二进制污染工作区；校验覆盖面小于现行载荷集。
- 建议：对齐现行布局与载荷清单，或退役分发职责只留校验并改 README。
- 需裁定：是（退役分发职责与否）

### TLS-44 [中] verify_dll_copies 先覆盖后验证，缺桥/宿主仍返回 0
- 位置：tools/bin/verify_dll_copies.py:88-133,134-222
- 类别：正确性
- 证据：paths 在分发前 glob，新副本不在验证列表内；旧真相源先覆盖运行副本再验证，验的是自己刚写的；缺桥/宿主时仍返回 0；任意角落的陈旧 DLL 又会造成假红。
- 影响：验证结论与实际载荷脱钩，假绿假红并存。
- 建议：分发后重新枚举再验证；必需载荷缺失判失败；扫描范围限定登记目录。
- 需裁定：是（必需载荷口径）

### TLS-45 [中] verify_dll_copies 功能断言忽略 set_param 结果，异常路径裸崩中断整轮
- 位置：tools/bin/verify_dll_copies.py:49-86,116-133,154-218
- 类别：错误处理
- 证据：set_param 返回值不查；CDLL 加载失败/缺导出/version 返回 NULL/viz 越界均裸崩中断整轮校验；ctypes 签名不全（同 TLS-11 类）；导出表实际 17 项却打印 18/18。
- 影响：一处坏载荷拖垮整轮且无汇总；计数文案误导。
- 建议：逐项捕获并汇总报告；查返回值；计数以实际枚举为准。
- 需裁定：否

### TLS-46 [中] patch_id_scan 四位编号 P-1234 被识别为 P-123 绕过登记检查
- 位置：tools/bin/patch_id_scan.py:49-61,83-148
- 类别：契约一致性
- 证据：编号正则不锚定尾界，P-1234 实证被识别为 P-123；别名带标点可绕 G3；只认六种扩展名；读不到文件静默跳过。
- 影响：legacy 补丁登记纪律可被编号形态绕过。
- 建议：正则加词边界/负向后顾；扩展名清单与仓库实际对齐；读失败报错计数。
- 需裁定：否

### TLS-47 [低] fetch/push_via_api 无子进程超时，push stderr 被吞，远端标题未剥终端控制序列
- 位置：tools/bin/fetch_via_api.py:50-78；tools/bin/push_via_api.py:33-55,188-212
- 类别：错误处理/安全
- 证据：子进程无超时可无限挂；push 的 stderr 被吞，失败无诊断；临时 JSON 强杀残留；自愈 fetch 失败非零退出诱发重复推送；远端返回标题未剥终端控制序列直接打印。
- 影响：挂死无界、失败不可诊、终端注入面。
- 建议：加超时；stderr 透传；打印前剥控制序列。
- 需裁定：否

### TLS-48 [低] 扫描器二次方行号计算；dist_manifest 清单非原子写且 stat/哈希可异版
- 位置：tools/bin/dart_swallow_scan.py:146-147；tools/bin/patch_id_scan.py:123-148；tools/bin/dist_manifest.py:103-113,274-278
- 类别：性能/正确性
- 证据：行号靠逐次 count 前缀，二次方复杂度；dist_manifest 先 stat 后哈希，两步之间文件被换则 size/digest 异版；清单直接覆写非原子。
- 影响：大文件扫描慢；清单可自相矛盾或半成品。
- 建议：单趟累计行号；哈希时同读 size；临时文件+rename。
- 需裁定：否


---

## C 组：gen_apo_param_layout.py、gen_param_contract.py、gen_theme.py、l10n_cjk_scan.py、bin/scan_engine_strings.py、bin/dart_tester_crash_probe.py、bin/rebuild_plugin_cache.py、bin/assets_untracked_scan.py、bin/fix_docs_links.py、bin/build_watch_dex.py、bin/check_doc_links.py、bin/gen_engine_map.py、bin/viz_frame.py、bin/gen_reverb_presets.py、bin/debug_log_scan.py、bin/run_tests.py

（实测：gen_apo_param_layout/gen_theme/gen_engine_map 三 --check 通过，APO 345 槽、block used 29156/32768、.map 66 符号；gen_param_contract/gen_reverb_presets 在 /tmp 副本重生比对，前者仅哨兵行不同、后者逐字节一致。）

### TLS-49 [高] param fixture 行数哨兵当前已漂移，param_contract_test Part D 必红
- 位置：tools/gen_param_contract.py:252-256（产物 app/auradsp_app/test/fixtures/param_defaults_contract.g.dart:451）
- 类别：契约一致性
- 证据：仓内 fixture 哨兵为 `param_table:1612;internal:1128;create:875`，三源文件实际行数为 1614/1134/875（Python 计数与 wc -l 一致）。/tmp 副本重跑生成器 diff 仅哨兵一行，198 default rows / 40 custom-only / 147 range rows 与仓内完全一致——引擎文件加了行（近期 c4ca7370 等）但 fixture 未再生，内容本身无漂移。
- 影响：Part D 行数断言当前必然失败、J6 红；且内容无变化易被误判「哨兵误报」而顺手放宽断言。
- 建议：重跑 tools/gen_param_contract.py 再生 fixture 并提交；判读先确认 diff 只有哨兵行。
- 需裁定：否

### TLS-50 [中] 行数哨兵对同行内容变更失明，算好的 fingerprint 未入产物
- 位置：tools/gen_param_contract.py:150,252-256,265
- 类别：契约一致性/测试缺口
- 证据：fingerprint（sha16 拼接）只打印到 stdout 不写入 fixture；fixture 唯一新鲜度证据是三文件行数。改默认值/range/member 而不增删行时哨兵不变，fixture 静默陈旧，Part D/F 拿旧快照对账仍可全绿——恰是该 fixture 要防的漂移形态。反之纯加注释/空行必红（TLS-49 即此类噪声成本）。
- 影响：引擎默认值同行修改+忘记再生=契约门假绿；哨兵误报漏报两头占。
- 建议：fingerprint 写入 fixture，测试重算三源 sha16（已有 CRLF 归一化）比对；行数哨兵保留作可读提示或退役。
- 需裁定：否

### TLS-51 [中] 三个生成器 --check 不归一化行尾，Windows CRLF 检出必报假 DRIFT
- 位置：tools/gen_apo_param_layout.py:454-462；tools/gen_theme.py:157-163；tools/bin/gen_engine_map.py:70-82
- 类别：契约一致性/平台条件
- 证据：三者以生成文本（LF）与磁盘原文直接!= 比较。.gitattributes 为 `* text=auto` 且产物 eol 未钉死，Windows autocrlf 检出即 CRLF——sha16 注释已实证此事并做了摘要归一化，但 --check 比较没做。smoke_apo_param_layout 在开发机跑 --check 会对未漂移产物报 DRIFT。
- 影响：假红诱导「重跑生成器」把产物改成 LF，与检出口径反复横跳、制造无意义 diff。
- 建议：比较前磁盘内容做 \r\n→\n 归一化（与 sha16 同口径），或产物在.gitattributes 钉 eol=lf。
- 需裁定：否

### TLS-52 [低] 生成器参数解析宽松：--check 拼错即写盘，未知参数静默忽略，l10n 基线可上调
- 位置：tools/gen_apo_param_layout.py:444；tools/gen_theme.py:156；tools/bin/gen_engine_map.py:67；tools/l10n_cjk_scan.py:68-76
- 类别：错误处理/契约一致性
- 证据：均为 `'--check' in sys.argv` 式判断，无 argparse。--chek、--check=true 等拼写错误不报错，直接进写盘分支覆盖产物；多余参数被忽略。l10n_cjk_scan --baseline 无条件重写基线，棘轮「只许变小」全靠自觉，债务增加后跑一次即把新增硬编码合法化。
- 影响：手误把校验变写入；棘轮一次命令绕过且 diff 像正常再生。
- 建议：argparse 并对未知参数报错；--baseline 写前与旧基线比对，任一条目增大须显式 --allow-increase。
- 需裁定：否

### TLS-53 [中] APO 布局边界断言不全：mask 位宽与 v3 尾段未纳入校验
- 位置：tools/gen_apo_param_layout.py:93-95,302-312,315-316,387-388
- 类别：正确性/契约一致性
- 证据：layout() 只断言 total <= MAPPING_BYTES，但产物 APO_BLOCK_USED_BYTES = total + 8*24（v3 覆写表），尾段 192B 不在断言内；MASK_BYTES=64 即 512 位，数值槽+字符串槽当前 351，不断言 len(params)+len(STRING_SLOTS) <= 512。参数继续追加时先越界的是 mask（位写入 values 区）或 USED 超映射，生成器仍产出「合法」产物。
- 影响：布局演进到临界点时静默生成越界布局，APO worker 按错位偏移读写共享块。
- 建议：layout() 内断言 mask 位宽与 total+192 <= MAPPING_BYTES；8/24 提为常量与 gen_c/gen_dart 共用。
- 需裁定：否

### TLS-54 [低] gen_apo 解析范围不设界，CUSTOM_NUMERIC 无陈旧校验
- 位置：tools/gen_apo_param_layout.py:139-143,180-216
- 类别：正确性/死代码与冗余
- 证据：body = src[i:] 取到文件尾，表后注释/函数里出现 PARAM_xxx("...") 字样即被当参数（分类断言会红，属假红故低）；CUSTOM_NUMERIC 白名单只查「在表内者入块」，不查白名单 id 是否仍存在（EXEMPT 有 stale 断言:214-215，白名单没有），id 改名后白名单静默失效、靠未分类断言兜底但定位误导。
- 影响：维护期假红/误导性报错；当前产物 --check 实测无漂移。
- 建议：body 截到表结束 \n};（与 gen_param_contract 同口径）；CUSTOM_NUMERIC 加 stale 断言。
- 需裁定：否

### TLS-55 [中] gen_param_contract 解析静默丢弃/误读的几处形态
- 位置：tools/gen_param_contract.py:54-73,93-122,125-128,152-155
- 类别：正确性/契约一致性
- 证据：① range 正则 -?[\d.]+f? 不认科学计数法，PARAM_FLOAT(...,1e-4f,...) 使 rng 变 None、整行 range 静默缺席（无「FLOAT/INT 必须有 range」断言），Part F 少一行不自知；② parse_create_overrides 的 loop_n 只赋值不清零，后续无循环的 [i] store 借用上一个 for 的次数展开；store 表达式 [^)]+ 遇嵌套括号截断；const 数组尾逗号产生空元素；③ parse_create_scalar_overrides() 恒返回 {}、:153-155 array_defaults 空转循环，均为死代码，标量覆盖实际无人处理且无警告。
- 影响：引擎源码出现上述形态时 fixture 静默错/缺，契约门假绿；死代码让维护者误以为标量覆盖已覆盖。
- 建议：range 解析失败对 FLOAT/INT 直接 problem 报错；loop_n 按作用域重置；删死代码或实现标量覆盖并加断言。
- 需裁定：否

### TLS-56 [中]动态 id 只登记 param1..8，与引擎 1..64 口径不一致
- 位置：tools/gen_param_contract.py:37-42
- 类别：契约一致性
- 证据：DYNAMIC_IDS 中 liveprog/liveprogmc 只到 8，而引擎注册 slider1..64、APO 生成器扩到 64 并在注释明说「与 gen_param_contract 口径一致并扩到 64」。fixture 的 kEngineDynamicParamIds 缺 param9..64 共 112 个引擎可写 id，param_contract_test 的 engineAllIds 集合不完整。UI 滑块只生成 1..8 可能是有意口径，但生成器注释未声明此截断是有意的。缺证据：owner 对该口径的裁定记录。
- 影响：Dart 侧未来注册 param9..64 的 spec 时契约对账发现不了对应关系；若属有意，后人「补齐」会大面积红。
- 建议：owner 确认口径后，或扩到 64，或在注释登记截断理由。
- 需裁定：是

### TLS-57 [中] scan_engine_strings 参数范围大面积错位、kLat 解析已失效、审计输出截断
- 位置：tools/bin/scan_engine_strings.py:14-36,82-90,97-123,139-162,181-193
- 类别：正确性/死代码与冗余
- 证据：实测 parse_param_table 对 id/member 含数字的行把 id 里的数字当 min/max：comp.freq1 得 min=1/max=0、dyneq.b1.attack 得 min='1.'/max='1'、post.gain.c0..c7 全错，共 36 行范围垃圾写入 _scan_cache.json 供 gen_report 消费（见 TLS-20）。parse_klat 正则要求 {stages, ms} 两元组，现行 LatencyItem{tier,frames,ms} 三元组，实测返回空表——报告延迟常数整节静默消失。:139-162 三段 placeholder 死循环；错误字符串只打印前 60 条、version 样本封顶 40，违反「审计类禁止 head 截断下结论」；裸 except: 吞一切；:193 json.dump 未指定 encoding/newline 且文件不关闭，Windows 写出 GBK/CRLF 缓存，gen_report 以 utf-8 读可能崩。
- 影响：汇报文档数据错误且无报错；缓存编码随机器漂移。
- 建议：范围解析锚定 member 之后两数值（参考 gen_param_contract 正则）；kLat 按三元组重写或删节明示；删死代码；截断处打印总数；dump 钉 utf-8/LF 并用 with。
- 需裁定：否

### TLS-58 [中] dart_tester_crash_probe 无效轮次被计为「未崩溃」，量测结论可假阴性
- 位置：tools/bin/dart_tester_crash_probe.py:106-124,127-175
- 类别：正确性/测试缺口
- 证据：判定只看输出含 did not complete。测试文件路径写错/加载失败/编译错误时每轮快速 rc≠0 且无 DNC 标记，统计为「崩溃 0/N」——正是 docstring 警告要避免的假反证。--reps 0/负数不校验，输出「崩溃 0/0」且 rc=0。超时分支丢弃 TimeoutExpired 已捕获的 partial output，超时前已出现的 DNC 被抹掉计为未崩。flutter 不存在时 FileNotFoundError 裸 traceback。main 恒 return 0，脚本化调用无法区分量测是否有效。
- 影响：B13 类根因量测给出假阴性结论，误导补丁有效性判断。
- 建议：每轮校验「确有测试执行」证据（compact reporter +N 计数或终局行），无效轮单独计数并使总 rc 非零；reps 下限校验；超时保留 partial output 参与判定。
- 需裁定：否

### TLS-59 [中] dart_tester_crash_probe 与 run_dart_tests 接缝靠私有函数+导入副作用，WER 归因可被环境污染
- 位置：tools/bin/dart_tester_crash_probe.py:96-103,135-136,163-166
- 类别：契约一致性
- 证据：_load_wer_helper 以 importlib 执行整个 run_dart_tests.py 后取私有 _wer_flutter_tester_crashes；本工具中文打印未钉 UTF-8（TLS-01），靠被执行模块顶层 reconfigure 副作用兜底——对方把钉法移入 main() 或改名私有函数，本工具即静默失去编码保护或 AttributeError，且无测试覆盖此接缝。WER 归因以「本轮开始后任意 flutter_tester 崩溃事件」计数，并行跑的其它 flutter test/上一轮迟到事件都记到本轮头上，upstream 可虚高。
- 影响：owner 近期新增工具的量测归因可被环境污染；跨文件私有耦合易在重构时断裂。
- 建议：WER 探针抽共享模块或本文件内复制并注明；本文件自带 UTF-8 钉；归因记录事件时间与本轮窗口严格对齐、注明并行干扰。
- 需裁定：否

### TLS-60 [中] gen_theme 静默丢弃未登记令牌，颜色/曲线值不校验
- 位置：tools/gen_theme.py:29-56,66-82,85-150
- 类别：正确性/契约一致性
- 证据：生成由硬编码键表驱动，JSON 新增令牌不登记即静默不生成——现行 JSON 的 size/hero-h:156px 与 typography 字体族不在产物中（UI 里 156.0 是手写字面量），tokens_parity_test 同样只查登记键，双双失明。hex_color 不校验长度/字符：8 位 ARGB 输入产出 0xFF+8 位错误常量，非法字符直达 Dart 编译错误；curve_expr 不校验 cubic-bezier 参数个数。缺键 KeyError 裸 traceback 无令牌路径上下文。
- 影响：「JSON 为真相源」名义下未登记令牌长期漂移；坏值以远端编译错误形式暴露。
- 建议：生成时对 JSON 全键与登记表做差集断言（未登记即报错或显式豁免清单）；hex/curve 入口校验并报令牌名。
- 需裁定：否（hero-h 是否应入产物顺带请 owner 确认）

### TLS-61 [中] rebuild_plugin_cache 扫描失败/空结果会把好缓存覆写为空
- 位置：tools/bin/rebuild_plugin_cache.py:46-83,97-163
- 类别：错误处理/数据安全
- 证据：auradsp_plugin_scan 返回值不查（:66），count 为负/零时 valid 为空；vendor 自检只在 valid 非空时触发（:112），空结果一路绿灯写回 plugins: [] 信封并 return 0（仅靠.bak 可恢复）。get_item 失败/JSON 解析失败/条目超 64K 缓冲均静默 continue（:72-77），条目丢失无计数无警告，写回缓存可系统性缺项。
- 影响：DLL 陈旧、扫描环境异常时一次运行清空用户插件缓存且自称成功；缺项缓存被 App 当真相源。
- 建议：scan rc 非零或 valid 为空时拒绝写回（--force 才允许）；get_item 失败计数，非零时警告/拒绝。
- 需裁定：否

### TLS-62 [中] rebuild_plugin_cache 字段表落后于引擎/App 契约，剥掉四个平台判定字段
- 位置：tools/bin/rebuild_plugin_cache.py:42-43,77
- 类别：契约一致性
- 证据：JSON_FIELDS 只有 11 字段，引擎 plugin_json.cpp 现输出、App PluginMetadata.toJson 现含 is64Bit/binaryPlatform/fromQuickScan/hasEditor 四字段，本工具按白名单重组时全部剥掉。写回后 App fromJson 取默认值：32 位插件 is64Bit=true、异平台 binaryPlatform=''（isForeignPlatform 恒假）、hasEditor=true。
- 影响：经本工具重建的缓存把不可加载插件标成正常，与 2026-12-07 一包多插件/平台判定修复口径相悖。
- 建议：字段表与 plugin_models.dart toJson 对齐并注释指向单一真相；或透传 raw 全部字段。
- 需裁定：否

### TLS-63 [低] rebuild_plugin_cache 路径与旧缓存读取健壮性
- 位置：tools/bin/rebuild_plugin_cache.py:33-37,86-94,118-136
- 类别：平台条件/错误处理
- 证据：APPDATA 未设置时 CACHE 退化为相对路径 AuraDSP/plugins/...，在当前目录建目录写缓存而非报错；DLL 路径写死构建产物位置、无 env 覆盖、无新鲜度校验，陈旧 DLL 扫出的元数据直接写回正式缓存（与「关键路径先断言」铁律相悖）；read_cache_entries 只捕 ValueError，条目非 dict 时 x.get AttributeError、path 非字符串时 os.path.exists 抛错，均裸崩；备份名秒级时间戳同秒重跑互覆；tmp 名固定，并发两实例互踩。
- 影响：非常规环境下写错位置/用旧引擎/裸崩。
- 建议：APPDATA 缺失即报错退出；DLL 支持 env 覆盖并打印 mtime；旧缓存条目类型防御。
- 需裁定：否

### TLS-64 [高] assets_untracked_scan 在 CI 里 A1/A2 空转假绿，A1 口径本身不成立
- 位置：tools/bin/assets_untracked_scan.py:61-73,76-90（CI 调用.github/workflows/ci.yml:340 J7）
- 类别：测试缺口/契约一致性
- 证据：A1/A2 都以 git for-each-ref refs/heads 的本地分支为枚举源；actions/checkout 为 detached HEAD、无本地分支，CI 中 branches 为空，两断言以「0 个分支」真空通过——J7 实际只剩 A3/A4/A5，而这正是该门禁存在的理由（防.irs/.vdc 大二进制回流）。本地运行时 A1 也不成立：git ls-files 只是当前索引，却在每个分支循环里重复执行并把同一结果记到各分支名下（:66-71），且只查 assets 路径，仓库其它位置暂存的.irs/.vdc 预提交阶段查不到（A2 提交后才查全树）。
- 影响：241MB 大二进制回流的回归门在 CI 形同虚设，本地输出还给出「N 个分支已查」的假象。
- 建议：枚举源改 HEAD 树+索引（CI 语义），本地再附加各分支树；branches 为空时断言失败而非通过；A1 去掉按分支重复、扩大到全仓或明示仅 assets。
- 需裁定：否

### TLS-65 [中] fix_docs_links 破坏性改写：解码替换回写、行尾翻转、导入即执行
- 位置：tools/bin/fix_docs_links.py:49-115
- 类别：正确性/数据安全
- 证据：以 errors='replace' 读入（:53），只要文件有任一链接被改，整文件以替换字符回写，非 UTF-8 字节永久损坏；写出未设 newline=''，Windows 上全文件 LF→CRLF。无 main 守卫，:104 起顶层直接遍历改写 docs——任何 import 即触发全仓文档改写。链接正则只认](...) 且要求 target 以.md 结尾：带锚点 x.md#节、带 title、URL 编码中文文件名全部跳过；存在性级联（:85-95）可能把链接改指向同名但语义错误的文件；:68-76 整段重复 stripped 计算与未用变量 moved，docstring 规则与实际级联不一致。
- 影响：一次性搬迁工具若被误跑/误引，可批量污染文档且不易察觉；锚点链接长期不修。
- 建议：main 守卫与 --dry-run；严格 utf-8 解码失败即跳过报错；写出钉 LF；锚点/title/编码形态纳入处理或明示不支持。
- 需裁定：否

### TLS-66 [中] build_watch_dex 选版靠字典序、Windows 专属、产物无新鲜度门
- 位置：tools/bin/build_watch_dex.py:36-56,59-103
- 类别：平台条件/正确性/契约一致性
- 证据：sorted(glob(...))[-1] 选 android.jar 与 d8：字典序下 android-9 > android-34、build-tools/9.0.0 > 35.0.0，装有旧版组件的机器选到最旧者。d8 只找 d8.bat 且经 cmd /c 调用，Linux/macOS（Kali 侧）不可用；SDK 兜底写死个人路径 D:\myPrograms\...。用最新 android.jar 编译而 MIN_API=26，d8 不查 API 级别引用，误用高 API 时旧设备运行时才崩。产物 watch_daemon.dex 已入库为 asset 但无 --check/哈希门，Java 源改了忘重跑无红灯（smoke 只查存在）；sources glob 未排序、jar 含时间戳，产物不可复现。
- 影响：换机/装旧组件即编错版或编不出；dex 与源码静默漂移随包发布。
- 建议：版本号数值排序选版（或钉 compileSdk 对应 platform）；d8 按平台选可执行名；加 --check 比对源哈希清单；删个人路径兜底。
- 需裁定：否

### TLS-67 [中] check_doc_links 机器绝对路径淹没真实断链，读失败仍判绿
- 位置：tools/bin/check_doc_links.py:25-32,37-45,59-98
- 类别：正确性/平台条件/测试缺口
- 证据：本机实测 checked 861、missing 164，其中 162 条是 file:///C:/...、file:///d:/temp_desktop/... 机器绝对路径，非原机器恒 missing，真实相对断链仅 2 条（source/RootlessJamesDSP）被淹没——owner 已裁定不进 CI、手跑为准，但手跑在 Kali/VM 上同样全是噪声。READFAIL 只打印不计入 missing（:83-85），文件读不了仍可 exit 0；UnicodeDecodeError 不在捕获内（只捕 OSError）裸崩；EXTRA 文件不存在时静默跳过（:37-39），README 改名后检查范围悄悄缩小；行内代码段示例链接不剔除（只剔 fenced）、reference 式与带 title 链接不查，假阳假阴并存。
- 影响：文档收尾手跑该门时无法区分真断链与环境噪声，容易整表忽略。
- 建议：file:// 绝对路径单列一类（默认只警告不判红，或仓库相对化后校验）；READFAIL 计入失败；EXTRA 缺失报错；补行内代码剔除。
- 需裁定：是（file:// 链接判红口径属文档规范取舍）

### TLS-68 [低] gen_engine_map.def 解析不识别段与别名，重复符号静默去重
- 位置：tools/bin/gen_engine_map.py:26-43
- 类别：正确性
- 证据：EXPORTS 之后所有行首 token 都当符号，后续 LIBRARY/SECTIONS 等段、= 别名、@序号、PRIVATE 标记均未处理，出现即生成错误.map 或把段名当符号；重复符号以 if sym not in symbols 静默去重，掩盖.def 本身的重复错误；符号不做合法性校验。当前.def 形态简单、--check 实测一致（66 符号），属演进陷阱。
- 建议：遇新段关键字停读；别名/序号显式处理或报错；重复符号报错。
- 需裁定：否

### TLS-69 [中] l10n_cjk_scan 与守卫测试扫描范围不一致，lib/ui 实际无人守
- 位置：tools/l10n_cjk_scan.py:8-16,24-26,50-62
- 类别：契约一致性/测试缺口
- 证据：脚本头声明与 l10n_cjk_guard_test.dart「完全一致」且 SCAN_DIRS 含 features+ui，基线含 lib/ui/widgets.dart 2；但守卫测试实际只遍历 lib/features，ui 新增硬编码中文不判红，基线 ui 条目也永不 stale。计数正则另有盲区：三引号多行字符串、转义引号、U+4E00–U+9FFF 之外 CJK（扩展 A、日文假名、全角）不计；块注释正则会误删字符串内的 /* */。--baseline 可上调见 TLS-52。
- 影响：棘轮对 ui 目录失效，「完全一致」声明误导维护者。
- 建议：二选一对齐范围（守卫补 ui 或脚本与基线去掉 ui 并注明），修正头注释；盲区形态在注释登记。
- 需裁定：是（ui 是否纳入棘轮属范围取舍）

### TLS-70 [低] viz_frame 尺寸断言与 C 侧 32 位口径冲突且可被 -O 关闭
- 位置：tools/bin/viz_frame.py:36-41,68-73
- 类别：平台条件/契约一致性
- 证据：C 头哨兵允许 sizeof 1600（64 位）或 1596（i386，尾填充差 4B、字段偏移一致），本文件无条件断言 ==1600，32 位 Python 下 import 即 AssertionError，与 C 侧「按指针宽度取期望」口径相悖。断言用裸 assert，python -O 下整段消失——本文件存在的首要理由就是防缓冲尺寸漂移。
- 影响：32 位探针场景误杀；-O 场景静默失去哨兵（当前消费方均未用 -O）。
- 建议：按 ctypes.sizeof(c_void_p) 分档期望值；改显式 if+raise。
- 需裁定：否

### TLS-71 [低] gen_reverb_presets 名称缺失静默兜底、列序无校验、无 --check
- 位置：tools/bin/gen_reverb_presets.py:19-21,26-48,51-74
- 类别：契约一致性/错误处理
- 证据：CASE 枚举缺某 index 时以 PRESET{i} 兜底写出（:61）不报错，Part L 三方契约可能拿假名对账；COLS 列名顺序硬编码，与 reverb.c 结构体字段序无交叉校验，源结构体重排即整表错标；parse_rows 正则不匹配时 m.group AttributeError 裸崩；NUMBER 不认科学计数法（1e-3 被拆成两个数，靠计数≠17 报错兜底）；写出未钉 newline、无尾换行、无 --check，新鲜度全靠 Part L 间接发现。当前产物 /tmp 重生逐字节一致。
- 影响：源演进时静默错标或定位困难的崩溃。
- 建议：名称缺失即报错；加 --check；写出钉 LF+尾换行。
- 需裁定：否

### TLS-72 [低] debug_log_scan 白名单按 basename、注释/字符串误报、命中列表截断
- 位置：tools/bin/debug_log_scan.py:21,25-47
- 类别：正确性/测试缺口
- 证据：ALLOW 以文件名匹配，任意目录下新建 debug_log.dart/debug_trace.dart 即自动豁免 print；正则逐行匹配，注释与字符串字面量里的 print(、方法调用 obj.print( 均误报（当前全仓恰无此类形态，实测 PASS）；命中只列前 20 条（:42），与审计不截断口径相悖（虽有总数）；只捕 UnicodeDecodeError，OSError 裸崩。
- 影响：豁免面可被无意扩大；误报出现时门禁可信度受损。
- 建议：白名单改完整相对路径；跳过注释行；命中全量输出或明示截断。
- 需裁定：否

### TLS-73 [低] run_tests 信号退出码被压扁、runner 路径不校验
- 位置：tools/bin/run_tests.py:9-12
- 类别：错误处理/平台条件
- 证据：子进程被信号杀死时 returncode 为负，sys.exit(负数) 在 POSIX 变成 256-信号号，与正常失败码混淆；RUNNER 不存在时裸 traceback；KeyboardInterrupt 时子进程可能残留。
- 影响：便捷包装的退出码语义失真。
- 建议：负 returncode 映射为 128+信号号；启动前断言 runner 存在。
- 需裁定：否


---

## D 组：remote/（含 agentd）、debug/、根脚本、windows/ 小件、4 件 README

### TLS-74 [高] agentd 重复 job id 的 _reject 覆写原任务 status.json，wait 误报终态
- 位置：tools/remote/agentd/agentd.py:294-298,321-333
- 类别：契约一致性/数据安全
- 证据：收到与已有任务同 id 的 spec 时走 _reject，把原任务的 status.json 覆写为 rejected。原任务可能正在运行或已 done，wait 方读到 rejected 即当终态返回。
- 影响：直接破坏「交付只认 status 终态」契约——真任务还在跑，等待方已被告知拒绝/结束，后续按错误结论行动。
- 建议：重复 id 只拒绝新 spec（移走/记录到独立文件），绝不触碰已有任务的 status；或 id 冲突时给新任务生成后缀 id 并明示。
- 需裁定：否

### TLS-75 [高] agentd 畸形 spec 无类型校验：毒丸堵 inbox、timeout_s 字符串楔死监视器、NaN 等于无超时
- 位置：tools/remote/agentd/agentd.py:272-293,248-259,232-234
- 类别：错误处理/正确性
- 证据：spec 非 dict 时处理路径抛错且文件留在 inbox，其后任务永不进；timeout_s="abc" 时每 tick 比较抛错，监视器被单个坏任务楔死；timeout_s=NaN 时超时比较恒假、等于无超时；pid 为字符串时启动即崩。
- 影响：一个畸形投递即可让长任务默认通道整体停摆，且无自愈。
- 建议：spec 入口做类型/范围校验，畸形文件移入 rejected 区并继续处理后续；timeout 必须为有限正数。
- 需裁定：否

### TLS-76 [高] jobctl submit 的 job_file id 未校验，本地+远端双向路径穿越写任意 .json
- 位置：tools/remote/agentd/jobctl.py:91-110
- 类别：安全
- 证据：job_file 里的 id 直接拼进本地与远端路径，含 ../ 即可穿越写任意位置的 .json；spec 非 dict 时 traceback 裸崩。
- 影响：投递文件可写出 inbox 之外，覆盖其它 json 状态文件。
- 建议：id 过 JOB_ID_RE 校验（与 agentd 同口径）后才拼路径；spec 类型校验。
- 需裁定：否

### TLS-77 [高] jobctl job_id/root/host 全面未校验：scp 路径穿越、ssh 命令注入、host 选项注入
- 位置：tools/remote/agentd/jobctl.py:36-70,81-88,132-150,153-163,184-190,193-220
- 类别：安全
- 证据：job_id 未校验可经 scp 路径穿越读任意文件；root 直接拼进 ssh 命令串可注入；host 以 - 开头时被 ssh 当选项解析，-oProxyCommand 可致本地命令执行。
- 影响：参数注入面覆盖本地执行、远端命令、任意文件读三类。
- 建议：job_id 过正则；host/root 做白名单形态校验并以 -- 分隔选项；命令拼装改参数数组/shlex.quote。
- 需裁定：否

### TLS-78 [高] Restore-DriverCertTrust 要求 .cat 先 Valid，与它要修的事故状态矛盾，修复路径永远走不到
- 位置：tools/windows/Restore-DriverCertTrust.ps1:25-26,38-41
- 类别：正确性
- 证据：脚本前置条件要求 .cat 签名状态先为 Valid，而它要修复的正是 UnknownError（未签名/不受信任）事故状态——事故发生时前置条件必不成立，修复分支不可达；且导入证书后不验状态恒打印 DONE 退出 0。
- 影响：驱动信任事故时急救脚本帮不上忙还报成功，误导排障方向（与 r52 .cat 无签名事故同域）。
- 建议：前置条件改为接受 UnknownError 并走导入；导入后复验签名状态，失败非零退出。
- 需裁定：否

### TLS-79 [高] sync_to_vm.py local_base 少算一层 dirname，全部文件从 tools/ 取源实际不可用
- 位置：tools/remote/sync_to_vm.py:76
- 类别：正确性
- 证据：local_base 少算一层 dirname，清单文件全部从 tools/ 下取源、实际路径不存在；清单中一件文件已不存在于仓库。
- 影响：脚本整体不可用，且 README 仍登记为备选通道（口径不一致见 TLS-106）。
- 建议：修路径计算并更新清单；或退役并从 README 摘除。
- 需裁定：是（修复还是退役）

### TLS-80 [高] out_build_engine.bat 调不存在的 CMake 目标 auradsp_plugin_host，恒失败
- 位置：tools/windows/out_build_engine.bat:6
- 类别：正确性
- 证据：目标名写 auradsp_plugin_host，实际目标为 plugin_host_x64/x86，该 bat 恒失败；README 仍登记在用。
- 影响：照文档操作必失败，且失败形态易被误判为构建环境问题。
- 建议：改目标名并实跑验证；或退役并改 README。
- 需裁定：否

### TLS-81 [中] agentd pid_alive 三处判读错误：Windows 不查 STILL_ACTIVE、POSIX PermissionError 判反、不防 pid 复用
- 位置：tools/remote/agentd/agentd.py:66-83,185-195,197-218
- 类别：正确性
- 证据：Windows 分支 ctypes 无 argtypes/restype（同 TLS-11）且不查 STILL_ACTIVE，进程已退出但句柄未关时判活；POSIX 分支 PermissionError（进程存在但无权发信号）被判为不存在，方向反了；不防 pid 复用，旧 pid 被新进程占用时误判原任务仍活。
- 影响：orphaned 对账与 pidfile 兜底（TLS-105）都建立在此判读上，误判直接传导为任务状态错误。
- 建议：Windows 查 GetExitCodeProcess==STILL_ACTIVE；PermissionError 判存在；记录进程启动时间防复用。
- 需裁定：否

### TLS-82 [中] agentd 取消/超时强杀：残留子进程杀不掉、cancel 与自然退出竞态、proc.wait() 无界阻塞监视器
- 位置：tools/remote/agentd/agentd.py:86-99,241-258
- 类别：并发与RT/错误处理
- 证据：主进程已退出时其残留子进程因 pgid 未预记而杀不掉；cancel 与自然退出竞态时终态记 cancelled 而非实际结果；proc.wait() 无超时，单个不退进程阻塞整个监视器 tick。
- 影响：超时/取消后仍有进程占用资源跑任务；状态记录与事实不符；监视器可被单任务挂死。
- 建议：启动时预记 pgid/进程树；终态以实际退出为准、cancel 只作意图标记；wait 带超时分片。
- 需裁定：否

### TLS-83 [中] agentd 排队任务不可取消、重启 queued 判 failed 丢失、orphaned 后超时/取消永久失效
- 位置：tools/remote/agentd/agentd.py:197-218,264-270；tools/remote/agentd/jobctl.py:184-190
- 类别：契约一致性
- 证据：queued 任务无 runs 目录，cancel 无落点；监视器重启后 queued 任务被判 failed 而非重新排队；orphaned 任务之后超时与取消永久失效；agentd README 状态机漏 rejected 态。
- 影响：状态机与文档/直觉不符，排队任务只能等它跑起来才能取消，重启丢任务。
- 建议：queued 任务建 runs 目录承载 cancel 标记；重启恢复 queued；orphaned 保留超时/取消语义；README 补 rejected。
- 需裁定：是（重启恢复语义属行为取舍）

### TLS-84 [中] jobctl 投递非原子 scp 直写 inbox，慢传输半截文件被误拒；重复 submit 覆写排队任务无提示
- 位置：tools/remote/agentd/jobctl.py:106-110；tools/remote/agentd/agentd.py:272-285
- 类别：并发与RT/正确性
- 证据：scp 直接写 inbox 目标文件，传输超约 3 秒时 agentd 读到半截 JSON 误拒并移走；重复 submit 同 id 覆写排队中任务且无任何提示（与 TLS-74 叠加）。
- 影响：大 spec/慢链路投递随机失败；任务被悄悄换内容。
- 建议：先传临时名再远端 rename 入 inbox；submit 前查同 id 是否存在并报错或明示覆盖。
- 需裁定：否

### TLS-85 [中] agentd Job.start 泄漏 2 fd/任务、stdin 继承、cmd 全文入日志与 status.json
- 位置：tools/remote/agentd/agentd.py:125-146,317-319
- 类别：性能/安全
- 证据：每任务泄漏 2 个 fd 不关；子进程 stdin 继承监视器；cmd 全文写入 agentd.log 与 status.json——命令里若带凭据/令牌即落盘（凭据不入日志铁律的暴露面）。
- 影响：长驻监视器 fd 耗尽；凭据落盘面扩大。
- 建议：fd 用完即关；stdin=DEVNULL；日志/status 只记 argv 摘要或对敏感形态打码。
- 需裁定：否

### TLS-86 [中] jobctl 手工 -- 切分吞非 submit 尾随参数，job_file 与 cmd 并存静默丢 cmd
- 位置：tools/remote/agentd/jobctl.py:269-275,91-98
- 类别：正确性
- 证据：-- 切分逻辑对非 submit 子命令也生效，尾随参数被吞；同时给 job_file 与 cmd 时静默丢弃 cmd 不报错。
- 影响：参数丢失无提示，行为与命令行表面不一致。
- 建议：切分只对 submit 生效；job_file/cmd 互斥报错。
- 需裁定：否

### TLS-87 [中] jobctl 退出码与头注契约不符，wait 未知 id 干等 1800s 无输出
- 位置：tools/remote/agentd/jobctl.py:19-20,132-150,153-163,166-181,46-64
- 类别：契约一致性
- 证据：status 为 failed 时退出码 0、queued 时 1，与头注契约相反；wait 未知 id 干等满 1800s 无任何输出；log 全量拉回内存、--tail 负数/0 语义怪；TimeoutExpired 未捕获 traceback；fetch_text 把传输失败与文件不存在折叠成同一结果。
- 影响：脚本调用方按退出码判读必反；未知 id 场景长时间假死。
- 建议：退出码与头注对齐并登记；wait 先查存在性、周期输出进度；传输失败与不存在分开报告。
- 需裁定：是（退出码语义属调用方契约）

### TLS-88 [中] jobctl deploy：Windows 重部署 mkdir 必失败、POSIX 已在跑假报 started、投递无哈希回读
- 位置：tools/remote/agentd/jobctl.py:193-220
- 类别：正确性
- 证据：Windows 重部署时 mkdir 已存在目录 errorlevel 必失败；POSIX 上 agentd 已在跑时仍报 started 并给旧 pid；部署文件投递无哈希回读校验；打印路径无条件带 ~/ 前缀。
- 影响：重部署假失败/假成功两种误导；部署内容无完整性证据（与交付认哈希口径相悖）。
- 建议：mkdir 容忍已存在；先探活再报状态；投递后回读哈希比对。
- 需裁定：否

### TLS-89 [中] sync_artifacts.py manifest 刷新失败仍退出 0，--pack-zip 残缺 dist 照打且先删旧 zip
- 位置：tools/remote/sync_artifacts.py:102-112,171-208
- 类别：错误处理/契约一致性
- 证据：manifest 刷新失败仍退出 0；Windows 专用拷贝缺失静默；--pack-zip 对残缺 dist 照常打包且先删旧 zip；copy2 非原子无哈希核对。
- 影响：残缺产物以成功姿态交付，旧完好 zip 还被先删。
- 建议：刷新失败非零退出；打包前完整性预检、通过后才替换旧 zip；拷贝后哈希核对。
- 需裁定：是（残缺拒打口径）

### TLS-90 [中] sync_artifacts 文档与实现不一致，dist/lib 重定向不分平台
- 位置：tools/remote/sync_artifacts.py:8-25,58-88；tools/README.md:68
- 类别：契约一致性
- 证据：宿主文件名、Linux 源清单、PS 风格参数写法三处文档与实现不一致；dist/lib 重定向不分平台（存疑：Windows dist 是否有 lib/ 未实查）。
- 影响：照文档操作对不上实现；平台路径可能同步错位。
- 建议：文档与实现对齐；lib 重定向按平台分支并实查 Windows dist 结构后定稿。
- 需裁定：否

### TLS-91 [中] summarize_trace 空 trace 判 PASS，坏行静默吞，ack_without_ui 语义与头注不符
- 位置：tools/debug/summarize_trace.py:28-59,70-79
- 类别：正确性
- 证据：空 trace 判 PASS；坏行静默吞不计数；非 dict 行裸崩；rejected 同时列 MISSING；ack_without_ui 判定语义与头注描述不符；截断不报数。
- 影响：调试结论假绿，恰在排障时误导。
- 建议：空 trace 判无数据而非 PASS；坏行计数报告；语义与头注对齐。
- 需裁定：否

### TLS-92 [中] guest_telemetry 不校验 magic/version，驱动已 v4 仍按 v3 读偏移
- 位置：tools/debug/guest_telemetry.py:4,27-30,46-50,66-74
- 类别：契约一致性
- 证据：不校验共享块 magic/version，注释称 v3 而驱动遥测已 v4，照旧偏移读；映射 1024 字节小于块 4096；heartbeat 只读一次；README 写 Global\ 实为 Local\。
- 影响：宾机遥测读数系统性错位，排障结论不可信。
- 建议：校验 magic/version 并按现行布局读；映射整块；README 更正命名空间。
- 需裁定：否

### TLS-93 [中] 宾机探针恒退出 0，peakInCh 标记恒 False，整 DLL 入内存不关句柄
- 位置：tools/debug/guest_file_info.py:41-48；tools/debug/asio_registration_probe.py:31-55；tools/debug/guest_reaper_state.py:15-40
- 类别：错误处理
- 证据：guest_file_info NOT FOUND、asio 探针全 ERR、reaper 零候选时均退出 0；peakInCh 标记恒 False 误导判读；整 DLL 读入内存且句柄不关；WOW64 位宽不报。
- 影响：脚本化判读恒绿，探针结论靠人肉读输出。
- 建议：失败形态非零退出；标记按实测填；句柄 with 关闭；报位宽。
- 需裁定：否

### TLS-94 [中] Invoke-GuestScript 宾机失败自身仍退出 0，stderr 只留前 5 行，Tag/Script 未校验
- 位置：tools/remote/Invoke-GuestScript.ps1:28-52
- 类别：错误处理/安全
- 证据：宾机脚本失败时本脚本仍退出 0；stderr 只留前 5 行，traceback 尾部（关键行）被截；编码全程 ANSI 乱码；Tag/Script 参数未校验可路径穿越/任意执行；无总超时。
- 影响：宾机验证假绿；失败诊断信息被截断在最关键处。
- 建议：传播宾机退出码；stderr 全量或留尾部；参数白名单校验；加总超时。
- 需裁定：否

### TLS-95 [中] Send-ToGuest 两次 scp 退出码不查，guestPath 未引号拼 ssh 命令
- 位置：tools/remote/Send-ToGuest.ps1:23-42
- 类别：错误处理/安全
- 证据：两次 scp 退出码均不查，探针旧副本风险（宾机跑的是旧探针还以为新）；guestPath 未加引号拼进 ssh 命令可注入；$out 为空时空引用错误；无 ServerAlive；Key 未 Test-Path 断言。
- 影响：宾机验证对象可能不是刚传的文件，结论无效。
- 建议：查 scp 退出码并回读哈希；路径引号/转义；Key 先 Test-Path。
- 需裁定：否

### TLS-96 [中] Invoke-DevTask 一次性计划任务不删除 23:59 再跑一遍，同名 /F 静默覆写
- 位置：tools/remote/Invoke-DevTask.ps1:19-25
- 类别：正确性
- 证据：创建的一次性计划任务执行后不删除，23:59 会再触发一遍；同名任务 /F 静默覆写；脚本路径未引号；无 RunLevel 参数。
- 影响：长任务深夜重复执行（构建/打包类有副作用）；并发投递互覆。
- 建议：任务自删或执行后清理；任务名加唯一后缀；路径引号。
- 需裁定：是（删任务时机：自删还是调用方清）

### TLS-97 [中] vm_exec/sync_to_vm exec 无超时、stdout/stderr 串行读死锁，连接无 finally 关闭
- 位置：tools/remote/vm_exec.py:35-45；tools/remote/sync_to_vm.py:95
- 类别：并发与RT/错误处理
- 证据：exec 无超时；先读完 stdout 再读 stderr，stderr 管道填满即死锁；mkdir 不等完成即 sftp.put；密钥不可用不回落；连接无 finally 关闭。
- 影响：远程命令可无限挂死且无诊断。
- 建议：双流并发读或合并；加超时；finally 关连接。
- 需裁定：否

### TLS-98 [中] build_host_x86.bat 不查退出码靠陈旧 exe 判 SUCCESS，构建树违 test/build 规矩
- 位置：tools/windows/build_host_x86.bat:6-19
- 类别：契约一致性
- 证据：configure/build 退出码均不查，以陈旧 exe 存在判 SUCCESS；构建树建在 core/desktop/windows/build-x86，违反编译验证树一律 test/build/<name>/ 的规矩；生成器写死 VS18 2026。
- 影响：构建失败被旧产物掩盖假绿；构建树散落。
- 建议：查每步退出码并验产物新鲜度；构建树迁 test/build/；生成器探测而非写死。
- 需裁定：否

### TLS-99 [中] run_smoke_*.bat/out_build_engine.bat 硬编码开发机路径与 Python312/VS18 路径
- 位置：tools/windows/run_smoke_relevant.bat:2-3 等
- 类别：平台条件
- 证据：硬编码开发机绝对路径、Python312、VS18 路径；cd 失败不查继续跑；未设 PYTHONIOENCODING（同 TLS-01 类）。
- 影响：换机/升级即失效或在错误目录跑出假结论。
- 建议：路径相对仓库根推导或环境变量；cd 后断言；设 PYTHONIOENCODING=utf-8。
- 需裁定：否

### TLS-100 [中] run_debug.ps1 -Tail 在启动 App 后截断日志竞争，已有实例仍启动采错会话
- 位置：tools/windows/run_debug.ps1:19-40
- 类别：并发与RT
- 证据：-Tail 模式在 App 启动后 New-Item -Force 截断日志，与 App 写日志竞争；已有实例运行时仍启动新实例，采到错会话；不带 -Tail 时旧 trace 不清理，多会话合并判读。
- 影响：调试日志丢段/串话，排障结论不可信。
- 建议：启动前清理/轮转日志；已有实例时报错或附着；trace 按会话分文件。
- 需裁定：否

### TLS-101 [中] gpu_sampler 无终止条件/目标存活检查，计数器名写死英文中文 Windows 静默全零
- 位置：tools/windows/gpu_sampler.ps1:17-50
- 类别：错误处理/平台条件
- 证据：while($true) 无退出条件，不查 TargetPid 存活，调用方（perf_regression）异常退出时采样器永久后台运行、OutFile 无界增长。计数器路径写死英文名，中文 Windows 性能计数器名本地化，Get-Counter 静默失败（SilentlyContinue+空 catch）恒输出全零行，与注释声称「区分无 GPU 活动与采样器没启动」恰好相反。IntervalSec<=0 无校验（0 时忙循环）。F2 格式化受区域小数点影响。
- 影响：性能回归数据整段假零且留后台进程（与 TLS-121 叠加）。
- 建议：目标 pid 消失即退出并写尾行标记；计数器先探测可用性，失败写明确错误行退出；校验 IntervalSec>=1。
- 需裁定：否

### TLS-102 [低] Emergency_Fix_Audio.cmd taskkill 的 auravm_bridge.exe 不存在此进程，依赖服务不恢复
- 位置：tools/Emergency_Fix_Audio.cmd:22-36
- 类别：正确性
- 证据：auravm_bridge 是 DLL（CMakeLists add_library SHARED），无 auravm_bridge.exe 进程，这行 taskkill 恒无操作；真正占音频的桥宿主进程未在名单内。net stop audiosrv /y 连带停依赖服务，net start 不恢复被连带停掉的依赖项。choice 分支 errorlevel 既非 2 也非 1 时落穿到 :restart_audio 直接执行（防御缺口）。smoke_remote_tooling 只钉管理员/确认/验活三项，未钉进程名单。
- 影响：急救脚本可能没杀掉真正卡住的进程、或留下被停的依赖服务。
- 建议：核对现行桥进程名更新名单；记录并恢复依赖服务状态；choice 后加兜底 exit。
- 需裁定：是（面向用户工具行为面）

### TLS-103 [低] parse_check 只查顶层 .ps1 不递归，UTF-16 BOM 合法文件判 FAIL
- 位置：tools/remote/parse_check.ps1:6-7,27-46
- 类别：正确性
- 证据：目录模式 Get-ChildItem -Filter *.ps1 不递归，子目录脚本漏检（remote/README 登记未注明不递归）；编码检查只认 UTF-8 BOM 或纯 ASCII，UTF-16LE BOM 文件（PS5.1 可正常读）因含 >0x7F 字节判 FAIL。
- 影响：门禁覆盖面小于登记口径；合法文件假红。
- 建议：加 -Recurse 或默认递归并改 README；识别 UTF-16 BOM 放行。
- 需裁定：否

### TLS-104 [低] 薄转发层退出码与解释器选择陷阱
- 位置：tools/windows/sync_artifacts.ps1:18-28；tools/sync_artifacts.ps1:5-6；tools/build_windows.ps1:4-5；tools/remote_win10.ps1:4-5；tools/windows/remote_win10.ps1:7
- 类别：平台条件
- 证据：sync_artifacts.ps1 优先选 python3，Windows 上 python3 常是 Microsoft Store 占位 stub，Get-Command 能找到、运行却不开解释器，且不回落 python/py。根级三件 PS 转发靠 exit $LASTEXITCODE，内层脚本以 throw 结束且未跑过原生命令时 $LASTEXITCODE 为 $null/陈旧值，退出码可能变 0（存疑：取决于内层脚本是否自带 exit，未逐件实查）。windows/remote_win10.ps1 直接调用时 ssh 退出码不传播；ssh 无 -i/known_hosts 选项，与其它宾机脚本严格主机校验口径不一致，主机/用户写死。
- 影响：转发层在特定机器状态下假绿或选错解释器。
- 建议：python3 探测加实际运行验证；转发层显式传播退出码；remote_win10 补 exit 与主机校验选项。
- 需裁定：否

### TLS-105 [低] agentd 杂项：pidfile 竞态与残留、参数无校验、日志/运行目录无清理、Windows 保留名 id
- 位置：tools/remote/agentd/agentd.py:51,185-195,339-356
- 类别：错误处理/性能
- 证据：_claim_pidfile 是 check-then-write 无锁，两实例同时启动可双双通过；pidfile 读取只捕 ValueError，OSError 直接崩；正常退出不删 pidfile（靠 pid_alive 兜底，与 TLS-81 误判叠加）。--max-parallel<=0 时任务永不启动且无报错，--poll-s 负数使 time.sleep 抛 ValueError 在 try 之外崩掉监视器，0 则忙循环。agentd.log 与 runs/ 无轮转清理。JOB_ID_RE 放行 Windows 保留名（CON/PRN/AUX/NUL）与尾点 id（a. 在 Windows 被剥成 a 与已有任务撞目录）。
- 影响：边界条件下监视器起不来/假死/磁盘涨。
- 建议：参数范围校验；pidfile 用 O_EXCL 或文件锁；id 拒保留名与尾点；日志轮转与 runs 保留策略。
- 需裁定：否

### TLS-106 [低] 文档契约杂项不一致（汇总）
- 位置：tools/remote/README.md:15-18,42-47；tools/remote/agentd/README.md:28,37,47-48；tools/README.md:69-70；tools/debug/summarize_trace.py:11
- 类别：契约一致性
- 证据：remote/README 前段仍称长任务「一律用开发机计划任务承载」，与后段 agentd 默认通道登记矛盾；agentd/README 状态机漏 rejected（TLS-83）、部署示例主机名写 kavl（实际节点 kavl-4s88og，是否别名未注明）、日常用法示例 submit 未给 --cwd 而 cmd 是相对路径 bash installer/linux/pack.sh，照抄在 agentd 的 cwd 下大概率找不到文件；tools/README 称 vm_exec/sync_to_vm 为「备选」，remote/README 称「历史保留，不再新增引用」，口径不一（且 sync_to_vm 实际已坏，TLS-79）。
- 影响：文档引导与现行纪律/实现脱节。
- 建议：按现行口径统一三处登记，示例补 --cwd。
- 需裁定：否

### TLS-107 [低] 测试缺口：agentd/jobctl 无自动化测试钉状态机与切分纪律
- 位置：tools/remote/agentd/agentd.py（全文）；tools/remote/agentd/jobctl.py:269-275
- 类别：测试缺口
- 证据：全仓 test/ 与 tools/bin/ 实查无 agentd/jobctl 引用。-- 切分、超时强杀、orphaned 对账、四态状态机只有 2026-12-09 Kali 手工验收记录；TLS-74/75/82 类缺陷无回归网。remote 工具中仅 parse_check 与 Emergency_Fix_Audio 被 smoke_remote_tooling 钉住。
- 影响：长任务默认通道改动无门禁保护。
- 建议：加本地回环测试（临时 root+本地 Transport 替身或直接测 Agentd 类）：submit→done、timeout、cancel、重启 orphaned、重复 id、畸形 spec、-- 切分。
- 需裁定：否


---

## E 组：windows/build_windows.ps1、windows/perf_regression.py、uitest/ui_case_gen.py、uitest/ui_trace_collect.py

### TLS-108 [高] build_windows -Package 无 driver/ 时签名门被跳过仍出无驱动 zip

**【2026-12-13 复核已完成】** 已由 `477cc39c`（fix(installer): TLS-108 require driver/ for packaging verify gate）修复，登记册此前未回标。
- 位置：tools/windows/build_windows.ps1:587-591,647-658
- 类别：契约一致性
- 证据：-Package 时 driver/ 缺失只警告、staging 失败降级，verify 跳过签名门，最终仍产出无驱动 zip 并报成功——与脚本注释承诺（发行必需、缺件拒包）相悖。驱动 .cat 签名正是 r52 事故后「出包前必在位验签名者」的红线。
- 影响：无驱动/未验签的包以正式产物姿态产出，哈希与上轮不同也看不出缺件。
- 建议：-Package 时 driver/ 缺失或签名门未执行即硬失败；如确需无驱动包，显式开关并在产物名/清单标注。
- 需裁定：是（SkipDrivers+Package 是否允许存在）

### TLS-109 [中] build_windows 多个原生命令失败降级/未查退出码，成功横幅与退出码脱钩
- 位置：tools/windows/build_windows.ps1:455-460,621-626,631-635,663-681
- 类别：错误处理
- 证据：MilkDrop 同步、dist_manifest、build_packages 等原生命令失败被降级为警告或未查 $LASTEXITCODE；成功横幅照打、退出码 0；旧 manifest 残留冒充本轮。
- 影响：打包链中段失败被吞，交付物缺件/旧件而全绿（与 AGENTS.md 多轮打包教训同域）。
- 建议：每步原生命令查 rc 并硬失败；横幅与退出码以全步通过为前提；manifest 生成前删旧。
- 需裁定：是（哪些步允许降级属口径）

### TLS-110 [中] build_windows Skip 组合与陈旧产物无新鲜度门，build-info 把旧二进制归到当前提交
- 位置：tools/windows/build_windows.ps1:171-185,274-354,463-493,565
- 类别：契约一致性
- 证据：Assert-Fresh 只查文件存在不查时戳/哈希；Flutter 步不查 app.so 哈希/标志串（AGENTS.md 明文要求打包前验暂存 app.so 含本轮标志）；各种 Skip 组合下陈旧产物直接进包，build-info 却登记当前提交。
- 影响：旧二进制以新提交名义交付，哈希抽验若只比「与上轮不同」也可能漏（换了别的旧件）。
- 建议：新鲜度门查 mtime+标志串/哈希；build-info 登记各载荷实际哈希；Skip 组合在产物清单明示。
- 需裁定：否

### TLS-111 [中] build_windows Debug 可 -Package 且与 Release 同名 zip，载荷混装 Release 桥
- 位置：tools/windows/build_windows.ps1:24-36,598-615,652-660
- 类别：契约一致性
- 证据：Debug 配置允许 -Package，产物 zip 与 Release 同名；包内桥等载荷取自 Release 构建，Debug App+Release 桥混装。
- 影响：同名产物内容不可辨，误发 Debug 包或混装包。
- 建议：Debug 禁 -Package 或产物名带配置后缀；载荷按配置一致性校验。
- 需裁定：否

### TLS-112 [中] build_windows ASIO/三桥/x86 宿主「发行必需」缺失只警告继续组装
- 位置：tools/windows/build_windows.ps1:329-346,374-393
- 类别：契约一致性
- 证据：注释登记为发行必需的 ASIO 驱动、三桥、x86 宿主缺失时只警告、继续组装出包；x86 构建目录永不重 configure，CMake 缓存陈旧也照用。
- 影响：与 TLS-108 同类：必需载荷缺失的包静默产出。
- 建议：必需清单缺失硬失败（与 PM-NORM-1 缺桥拒包同口径）；x86 目录定期/按需重 configure。
- 需裁定：是（必需清单口径）

### TLS-113 [中] build_windows smoke 目标校验递归按文件名任意命中陈旧产物，APO 三件套对齐可静默跳过
- 位置：tools/windows/build_windows.ps1:410-447
- 类别：契约一致性
- 证据：smoke 目标校验在构建树递归按文件名找，任意旧产物命中即算过；APO 三件套对齐步骤可静默跳过；SkipDrivers 跳过 Step 3b 无提示。
- 影响：防冻结对齐（apo_engine_test 入 3b）被陈旧命中架空。
- 建议：校验限定本轮输出目录并查新鲜度；对齐跳过必须明示警告。
- 需裁定：否

### TLS-114 [中] build_windows 资源「验证」只打印计数零下限，zip 产出后不复验，压缩失败留半成品
- 位置：tools/windows/build_windows.ps1:568-578,652-660
- 类别：契约一致性/错误处理
- 证据：资源验证只打印计数、无下限断言（0 也过）；zip 产出后不做 check-archive/清单复验；压缩失败时旧 zip 已删、留半成品。
- 影响：空资源/坏 zip 以成功交付。
- 建议：计数下限断言；出包后跑 check-archive 复验；先写临时 zip 成功后替换。
- 需裁定：否

### TLS-115 [低] build_windows 关键脚本路径未 Test-Path 断言，python 是否 Store stub 未校验
- 位置：tools/windows/build_windows.ps1:87,455-460,586-591,610,621-626,635
- 类别：错误处理
- 证据：多处关键脚本路径直接调用不先 Test-Path（AGENTS.md 明文：远程脚本关键路径先断言，pack.py 路径凭记忆写错曾致四包全灭）；python 可能是 Store stub 未校验（同 TLS-104 类）。
- 影响：缺文件误诊为业务失败，排障绕远。
- 建议：入口集中断言全部关键路径；python 做实际运行探测。
- 需裁定：否

### TLS-116 [低] build_windows 默认强杀全机同名 App 与 >5 分钟 mspdbsrv 不按路径过滤
- 位置：tools/windows/build_windows.ps1:36,109-119,254-266
- 类别：正确性
- 证据：默认按进程名强杀全机同名 App（不分安装目录/克隆）与运行超 5 分钟的 mspdbsrv；杀后只睡 600ms 不验死即继续。
- 影响：误杀用户正在用的另一份 App/其它工程的 PDB 服务；未死透又引发文件占用假失败。
- 建议：按可执行路径过滤本克隆/本安装目录进程；杀后轮询验死。
- 需裁定：是（默认强杀行为面）

### TLS-117 [高] perf_regression 两模式 modeCategory 写错，sysapo 实际可能测管线链
- 位置：tools/windows/perf_regression.py:252-266
- 类别：正确性
- 证据：sysapo 模式 modeCategory 写 pipeline、VB 写 attach，而生产口径同为 attachment；session 恢复覆盖推导、链路分发以 category 为准，sysapo 实际可能测的是管线链而非 APO 链。
- 影响：性能回归数字测错对象，APO 链性能退化测不出来、管线数字被记到 APO 头上。
- 建议：modeCategory 与生产口径对齐；分发前断言实际链路与模式一致。
- 需裁定：否

### TLS-118 [高] perf_regression 配置备份/恢复不原子：原本不存在的文件恢复时不删、kill 不验死、restore 中途失败后续不恢复
- 位置：tools/windows/perf_regression.py:252-287,444-446,499-505
- 类别：数据安全
- 证据：patch 在 try 之外；原本不存在的配置文件被测试创建后，恢复时不删除、残留改写；kill_app 不验死即落盘，可覆盖恢复结果；restore 中途失败后后续文件不再恢复。
- 影响：性能测试污染用户真实配置且不自愈，后续手动使用行为被悄悄改变。
- 建议：备份/恢复全程 try/finally；记录「原本不存在」并恢复时删除；kill 验死；restore 逐项容错并汇总。
- 需裁定：否

### TLS-119 [中] perf_regression --build 在产物不存在时先 return 2 走不到，直调 flutter build 绕根构建纪律
- 位置：tools/windows/perf_regression.py:415-431
- 类别：正确性/契约一致性
- 证据：产物不存在时先 return 2，--build 分支不可达；且直调 flutter build 而非根包装脚本 tools\build_windows.ps1，测的是新 App+旧引擎组合（AGENTS.md：构建一律走根包装脚本，嵌套调用曾静默无产出）。
- 影响：--build 形同虚设；测的组合与交付组合不一致。
- 建议：--build 判断前置；构建走根包装脚本或明示仅 App 层。
- 需裁定：否

### TLS-120 [中] perf_regression 固定坐标点击无落点验证，粉噪未起更易 PASS
- 位置：tools/windows/perf_regression.py:174-224,456-490
- 类别：测试缺口/正确性
- 证据：固定坐标点击不验证落点控件；窗口尺寸未达标继续测；前台窗口不复核 hwnd；粉噪未成功启动时负载更低、更易 PASS。
- 影响：性能结论可在错误界面/无负载下假绿。
- 建议：点击后校验目标状态；尺寸/前台不达标即中止；粉噪启动确认作为前置断言。
- 需裁定：否

### TLS-121 [中] perf_regression 采样异常崩溃/泄漏 gpu 采样进程，GPU 数据缺失 strict 也假 PASS
- 位置：tools/windows/perf_regression.py:306-412,572-586
- 类别：错误处理
- 证据：采样异常时崩溃且泄漏 gpu_sampler 子进程（与 TLS-101 叠加成永久后台）；GPU 数据缺失时 strict 模式也判 PASS；参数无范围校验；空样本除零。
- 影响：性能门假绿+后台进程残留。
- 建议：采样进程 finally 回收；数据缺失 strict 判失败；参数/空样本防御。
- 需裁定：否

### TLS-122 [中] ui_case_gen 无 ValueKey 的 rawSlider/autogain 录制被生成必红测试且不预警
- 位置：tools/uitest/ui_case_gen.py:249-303；tools/uitest/ui_trace_collect.py:110-145
- 类别：正确性/测试缺口
- 证据：录制事件落在无 ValueKey 的 rawSlider/autogain 控件时，生成器照常生成定位不到控件的测试，必红且生成时不预警。
- 影响：生成物一跑就红，录制者不知是录制问题还是回归。
- 建议：生成时对无 key 目标报错/警告并指明控件；或给这两类控件补 ValueKey。
- 需裁定：否

### TLS-123 [中] ui_trace_collect repeat 合并丢失开关奇偶性，跨事件/跨时间点击也合并
- 位置：tools/uitest/ui_trace_collect.py:110-187；tools/uitest/ui_case_gen.py:309-345
- 类别：正确性
- 证据：repeat 合并把多次开关点击压成一次，丢失奇偶性（开-关-开 变开）；跨事件、跨时间的点击也被合并；未知 kind 静默按 tap 处理。
- 影响：生成的 UI 测试与真实操作语义不符，开关类用例假绿/假红。
- 建议：合并只限同控件短间隔的重复 tap 且保留次数；未知 kind 报错。
- 需裁定：否

### TLS-124 [中] ui_trace_collect 输入校验不足：NaN/负尺寸写出非法 JSON spec
- 位置：tools/uitest/ui_trace_collect.py:33-108,110-145,244
- 类别：正确性
- 证据：NaN/负尺寸实测写出非法 JSON spec；bool 当 1.0 接受；畸形事件 traceback；坏行静默丢不计数。
- 影响：spec 文件下游解析崩或语义错，坏数据无计数。
- 建议：数值有限性/范围校验；坏行计数报告；畸形事件带行号报错。
- 需裁定：否

### TLS-125 [中] uitest 会话/视口一致性不校验，默认会话取序未必最近
- 位置：tools/uitest/ui_trace_collect.py:51-74,217-244；tools/uitest/ui_case_gen.py:388-405
- 类别：正确性
- 证据：录制中途改窗口尺寸混基准不校验；默认会话取首次出现序的最后一个、未必最近一次；header 结构无效不报错。
- 影响：坐标基准混杂，生成测试在目标视口落点错位。
- 建议：会话内视口变更即分段或报错；默认会话按时间戳取最近；header 结构校验。
- 需裁定：否

### TLS-126 [低] ui_case_gen 分类/页面映射手写表+默认兜底，未知 section 静默落 front/effects
- 位置：tools/uitest/ui_case_gen.py:66-193,264,415
- 类别：契约一致性
- 证据：分类/页面映射为手写表，未知 section 静默落默认 front/effects；bassmono/shelf/deesser 缺登记靠默认恰好对；注释与表不一致。
- 影响：新增 section 时生成测试悄悄归错页。
- 建议：未知 section 报错；补齐缺登记项；注释与表对齐。
- 需裁定：否

### TLS-127 [低] ui_case_gen 输出路径假设 ../_ui_probe.dart 不警告，写盘非原子毁旧生成物
- 位置：tools/uitest/ui_case_gen.py:196-246,388-405,437-476
- 类别：错误处理
- 证据：输出路径假设相对位置 ../_ui_probe.dart 不校验不警告；rel/anchor/视口数值范围未校验；写盘直接覆写非原子，中途失败毁旧生成物。
- 影响：写错位置或留半成品生成物。
- 建议：输出路径显式参数或断言；数值范围校验；临时文件+rename。
- 需裁定：否


---

## F 组：probe/ 全部 16 文件

### TLS-128 [高] aoci_mcp.ps1 默认写死开发机仓库与 exe 路径，efix 不传 -Repo，从别的克隆运行写错仓库
- 位置：tools/probe/aoci_mcp.ps1:19-20；tools/probe/aoci_efix.py:35-38
- 类别：正确性/数据安全
- 证据：aoci_mcp.ps1 默认仓库写死 D:\temp_desktop\Proj\JamesDSP、exe 路径写死；aoci_efix 调用时不传 -Repo，从别的克隆（Kali/VM/宾机）运行会把 AOCI 更新写进开发机克隆而非当前仓库；ps1 未 Test-Path 断言路径存在（远程脚本关键路径先断言铁律）。
- 影响：AOCI 索引更新写错仓库，当前仓库索引悄悄陈旧、开发机克隆被意外改动。
- 建议：仓库路径由调用方显式传入或按脚本位置推导；入口 Test-Path 断言。
- 需裁定：否

### TLS-129 [中] aoci_mcp.ps1 超时形同虚设，stderr 不排空可死锁，initialize 失败仍继续
- 位置：tools/probe/aoci_mcp.ps1:31-36,49-59,75-77
- 类别：并发与RT/错误处理
- 证据：ReadLine 阻塞无超时，deadline 只在两次读之间检查，服务端不回包即无限挂；stderr 不排空，服务端写满管道即死锁；initialize 结果丢弃，失败仍继续发后续请求；Kill 后不 WaitForExit（落盘时序存疑）。
- 影响：AOCI 工具链可无限挂死且无诊断。
- 建议：异步读+真超时；stderr 独立排空或重定向文件；initialize 失败即中止。
- 需裁定：否

### TLS-130 [中] aoci_mcp.ps1 未设 StandardInputEncoding，payload 字符串拼接未转义
- 位置：tools/probe/aoci_mcp.ps1:24-26,28-40,66-67
- 类别：平台条件/正确性
- 证据：未设 StandardInputEncoding，中文路径经 GBK 乱码（现靠 ensure_ascii 绕行）；payload 字符串拼接未转义，多行 pretty JSON 破坏行分隔协议。
- 影响：含中文路径/特殊字符的请求乱码或协议错位。
- 建议：钉 UTF-8 输入编码；payload 用 JSON 序列化器生成单行。
- 需裁定：否

### TLS-131 [中] aoci_efix 不查错配报告子进程退出码，读陈旧 escale.json 继续 --apply
- 位置：tools/probe/aoci_efix.py:115-119
- 类别：错误处理
- 证据：生成错配报告的子进程退出码不查，失败时读上次的陈旧 escale.json 继续 --apply；.tmp/aoci 目录未先 mkdir。
- 影响：按陈旧错配清单批量改 AOCI 条目，改错对象。
- 建议：查子进程 rc 并校验报告新鲜度（mtime/指纹）；先建目录。
- 需裁定：否

### TLS-132 [中] aoci_e_scale_report 非开发机克隆必崩，未解析行静默跳过少报
- 位置：tools/probe/aoci_e_scale_report.py:31-48
- 类别：正确性/平台条件
- 证据：卷头绝对路径 relative_to(ROOT) 在非开发机克隆抛 ValueError，本 VM 实跑复现必崩；未解析行静默跳过，报告少报不提示；行数口径存疑。
- 影响：该报告只能在开发机克隆跑，换机即崩；少报无标记。
- 建议：路径相对化容错；未解析行计数报告。
- 需裁定：否

### TLS-133 [中] aoci_entry_lint 配额口径自相矛盾，死代码分档不一致，stdin 未钉 UTF-8
- 位置：tools/probe/aoci_entry_lint.py:6-13,31-32,63-85,92
- 类别：契约一致性
- 证据：注释称配额按每项、实际按整段；LIMITS/S_LIMIT/tokens 为死代码且分档数值与实际不一致；A 段分号虚增项数；stdin 未钉 UTF-8，中文条目校验不可信（同 TLS-01 类）。
- 影响：lint 结论与登记口径不符，条目合规性误判。
- 建议：口径统一并删死代码；stdin 钉 utf-8。
- 需裁定：否

### TLS-134 [中] aoci_efix 领批后不核对候选范围盲改全部条目，无变化也提交指纹漂移
- 位置：tools/probe/aoci_efix.py:136-153,81-86
- 类别：正确性
- 证据：领批后不核对候选范围，对全部条目盲改；无实际变化也提交，造成指纹漂移；E 位手术靠 index/rindex 脆弱定位；alignment 提交不查 status。
- 影响：AOCI 条目被超范围改动、指纹无谓漂移，后续对账噪声。
- 建议：改动前核对候选集；无变化不提交；提交后查 status。
- 需裁定：否

### TLS-135 [中] probe 固定临时文件名无锁并发互覆，session 文件 park 后永不恢复/清理
- 位置：tools/probe/aoci_efix.py:32,48-54,91-95
- 类别：并发与RT
- 证据：固定临时文件名无锁，两实例并发互覆；session 文件被 park 移走后永不恢复/清理，残留累积。
- 影响：并发跑 efix 互相破坏；残留文件干扰后续判读。
- 建议：临时名加 pid/随机后缀；park 文件登记并在结束时恢复或清理。
- 需裁定：否

### TLS-136 [低] aoci_build_update 靠 assert 校验哈希，entries 与 candidates 仅按顺序 zip
- 位置：tools/probe/aoci_build_update.py:27-44
- 类别：正确性
- 证据：哈希校验用 assert，-O 剥除（同 TLS-42 类）；entries 与 candidates 仅按顺序 zip 不核文件名，错位即张冠李戴；键缺失裸 KeyError；输出父目录不建。
- 影响：更新包条目错配无报错。
- 建议：显式校验；zip 前按文件名对齐断言；建父目录。
- 需裁定：否

### TLS-137 [中] mem_* 探针 VirtualQueryEx 失败以 64KB 步进爬完整段用户空间，实际挂死
- 位置：tools/probe/mem_regions.py:64-72 等七处（mem_private_blocks/find_file_holders 同形态）
- 类别：性能/正确性
- 证据：VirtualQueryEx 失败时以 64KB 步进继续，上限 0x7FFFFFFFFFFF，失败区段大时实际挂死；无地址单调性检查；三处 break 不可达。
- 影响：内存探针在目标进程异常时挂死，排障工具本身成问题。
- 建议：失败即停或步进上限+总时长封顶；地址单调性断言。
- 需裁定：否

### TLS-138 [中] mem 探针 Protect 精确等于 PAGE_READWRITE 才计数，系统性漏报
- 位置：tools/probe/mem_regions.py:81 等五处
- 类别：正确性
- 证据：只认 Protect==PAGE_READWRITE，GUARD/WRITECOPY/EXECUTE_RW 等形态漏报；MB 四舍五入分桶阈值口径不符；标题与实现不符；死条目/算了不打印。
- 影响：私有内存统计系统性偏低，内存问题判读误导。
- 建议：按保护位掩码分类计数；口径与标题对齐。
- 需裁定：否

### TLS-139 [中] find_file_holders 进程名查询必失败，EnumProcesses 不查返回值固定 4096
- 位置：tools/probe/find_file_holders.py:29-35,60-69
- 类别：正确性/内存安全
- 证据：进程名查询用窄字符缓冲且 size 初值 0，必失败；EnumProcesses 不查返回值、固定 4096 容量，进程多时越界/假阴性；只认映射段且路径写死含 dist；截断 [:5] 不标注。
- 影响：文件占用者探针结论不可靠，恰在查 DLL 占用时误导。
- 建议：宽字符缓冲+正确 size；EnumProcesses 按返回字节数扩容重试；截断标注。
- 需裁定：否

### TLS-140 [中] mem_gui_resources「进程堆」统计的是探针自身，GetGuiResources 失败与 0 不可分
- 位置：tools/probe/mem_gui_resources.py:33-40
- 类别：正确性
- 证据：GetProcessHeaps 无进程参数，统计的是探针自身堆而非目标进程；GetGuiResources 失败返回与真 0 不可区分。
- 影响：GUI 资源判读张冠李戴。
- 建议：堆统计改用目标进程可查的口径或明示不可查；失败与 0 分开报告。
- 需裁定：否

### TLS-141 [中] probe_viz_cost 不查 create NULL/set_param 返回值，fftSize 被拒时四档测同一默认值
- 位置：tools/probe/probe_viz_cost.py:56-59,75,79-96
- 类别：正确性/测试缺口
- 证据：auradsp_create 返回 NULL、set_param 返回值均不查，fftSize 被引擎拒绝时四档测的都是同一默认值，产出假结论；bench_read 帧数参数忽略，测的是空读成本；单轮无中位数。
- 影响：viz 成本量测结论可整体无效且看不出来。
- 建议：查全部返回值并回读生效参数；帧数真正参与；多轮取中位数。
- 需裁定：否

### TLS-142 [中] run_mc_walk.sh 无 set -e/pipefail，失败恒 WALK-DONE 退出 0，期望序列只打印不比对
- 位置：tools/probe/run_mc_walk.sh:24,36-52
- 类别：错误处理/测试缺口
- 证据：无 set -e/pipefail，任一步失败仍打印 WALK-DONE 退出 0；期望声道序列只打印不与实测比对；无 trap 清理；无条件卸载同名模块；sleep 对齐时序脆弱。
- 影响：7.1 走带验证假绿，声道错位测不出来。
- 建议：set -euo pipefail；期望与实测自动比对判红；trap 清理。
- 需裁定：否

### TLS-143 [低] mc_monitor_rec 参数无校验，全静音 walk 显示一串 0 误导
- 位置：tools/probe/mc_monitor_rec.py:42-44,60-62,69-93
- 类别：错误处理
- 证据：参数无校验，seconds<=0 空序列返回 0；失败路径不 free；全静音 walk 显示一串 0 与真信号不可区分；RMS 3 位小数精度不足以分辨低电平。
- 影响：多声道判读误把无信号当信号。
- 建议：参数校验；全静音明示警告；提高显示精度。
- 需裁定：否

### TLS-144 [低] mem 探针族共性：顶层 WinDLL 无平台守卫、返回值不查打印全零冒充实测
- 位置：tools/probe/mem_*.py 多处
- 类别：平台条件/错误处理
- 证据：顶层 WinDLL 加载无平台守卫，Linux 上 import 即崩且报错不友好；API 返回值不查，失败时打印全零冒充实测；死导入；截断不标注；部分读不提示。
- 影响：探针结论真假难分。
- 建议：平台守卫+明确报错；返回值检查、失败明示；截断/部分读标注。
- 需裁定：否


---

## G 组：calibration/cal2vdc.py、resource_pipeline/ 五件

### TLS-145 [中] cal2vdc 批量同名输出静默覆盖，目录输入传 --brand/--model 全写同一文件
- 位置：tools/calibration/cal2vdc.py:353-408,483-545
- 类别：数据安全
- 证据：批量转换同名输出静默覆盖先写；目录输入时传 --brand/--model 使全部文件写同一输出名，仍逐个计数 ok。
- 影响：批量校准文件互相覆盖只剩最后一个，计数还显示全成功。
- 建议：输出名冲突报错；目录模式禁用单文件命名参数或按源名派生。
- 需裁定：否

### TLS-146 [中] cal2vdc 品牌名../. 穿越输出目录，空型号生成.vdc，保留名未拦截
- 位置：tools/calibration/cal2vdc.py:353-380,400-408
- 类别：安全/正确性
- 证据：品牌名含../ 可穿越输出目录写任意位置；空型号生成名为.vdc 的文件；CON 等 Windows 保留名、尾随点、超长名未拦截。
- 影响：写出目标目录之外；生成不可用/不可见文件。
- 建议：品牌/型号做文件名白名单校验；空值报错。
- 需裁定：否

### TLS-147 [中] cal2vdc 参数无校验：--sections 0 先写空 VDC 再崩留半成品
- 位置：tools/calibration/cal2vdc.py:229-272,382-450,483-512
- 类别：错误处理
- 证据：--sections 0 先写出空 VDC 再崩溃留半成品；负值/超大值无上限；--smooth 负值静默当 0。
- 影响：坏参数产出坏文件且污染输出目录。
- 建议：参数范围校验前置；写盘前完成全部计算校验。
- 需裁定：否

### TLS-148 [中] cal2vdc 先落盘后校验 WARN 仍算成功，parse_vdc 与引擎 DDCParser 语义脱节
- 位置：tools/calibration/cal2vdc.py:282-326,405-450,454-480
- 类别：契约一致性
- 证据：文件先落盘后校验，校验 WARN 仍计成功退出 0；parse_vdc 不查等长/5 倍数/有限/非空，与引擎 DDCParser 语义脱节，inspect 假正常；有过期注释。
- 影响：引擎会拒绝或误读的 VDC 被工具判正常交付。
- 建议：校验前置且 WARN 分级（结构性问题判失败）；parse_vdc 与 DDCParser 校验口径对齐。
- 需裁定：否

### TLS-149 [中]cal2vdc 只在 44.1k 拟合校验，48k 响应从未核对

**【2026-12-13 复核】仍存疑**：拟合与回读校验仍只在 44.1k（`tools/themes/calibration/cal2vdc.py:429-453`），`conversion_report.csv` 没有 48k 偏差列。需要纯计算的 48k 偏差测量加 owner 的可接受阈值。取证见 `verify-doubtful-25-2026-12-13.md`。


**【2026-12-13 复核】影响假设证伪；核对缺口已补**：对 8 条真实库曲线做了纯计算测量（源文件在本机仓外；用它们重算 44.1k 的两项统计量与报告逐位一致，配对无误）。两采样率共同频段（≤21.6 kHz）的数据区 RMS：44.1k 0.012–0.306 dB，48k 0.062–0.379 dB（稀疏 8 点的 StudioSixDigital 两采样率都约 2.5 dB）。大的最大偏差两个采样率下一样、都在 10 kHz 以下，是 8 节拟合对低频陡降的极限，与采样率无关（ECM8000 LUOLAN-2 1.92 / 1.92 dB，StudioSixDigital 10.0 / 10.4 dB）。采样率本身带来的响应差 RMS 0.03–0.22 dB（稀疏的 StudioSixDigital 0.49 dB），主要在 10 kHz 以上。「48k 下系统性不准」不成立；相对退化明显的是 3 条——ECM8000 D1303397118 最大 0.18 → 0.51 dB、GENERIC EXAMPLE 0.28 → 0.90 dB、MM1 BEYERFACTORY RMS 0.084 → 0.153 dB，此前无人可见。缺口照建议的前半补上（无需裁定）：换算器对第二个采样率也做序列化回读（48k 段与同一组参数的 48k 级联响应不一致即判失败、不落盘）并把偏差写进报告——`conversion_report.csv` 新增 `rms_48k_db` / `data_rms_48k_db` / `data_max_48k_db` 三列；`smoke_cal2vdc_48k_readback.py` 钉住（含三条反向）。注意 48k 列的数据区延伸到 23.5 kHz（GENERIC EXAMPLE 的源数据有到 30 kHz 的点，其 48k 最大偏差 2.49 dB 落在 21.6–23.5 kHz）。待裁定：可接受阈值，以及是否改双采样率拟合——实测 48k 原生拟合能把 48k 数据区 RMS 压回 44.1k 水平（如 ECM8000 LUOLAN-2 0.379 → 0.144、D1303397118 0.142 → 0.034），收益主要在 10 kHz 以上。

**【2026-12-14 已修复（方案 B：每采样率各自拟合）】** `cal2vdc.py` 对每个采样率各做一次`build_target`+`fit_peaks`，`build_vdc_text` 收 `{fs: params}`；回读逐段与该采样率自己的参数比对（>0.01 dB 判失败、不落盘）。库内 8 个 VDC 重转并原地覆盖：`SR_44100` 段逐字节不变，仅 `SR_48000` 段变；`assets/manifest.json` 的 md5/大小与 `build_date` 同步。48k 数据区 RMS（≤21.6 kHz）：LUOLAN-2 0.379→0.144、D1303397118 0.143→0.034、GENERIC 0.176→0.013、ISEMCON 0.062→0.026，MM1 BEYERFACTORY 0.153→0.127（最大偏差 0.47→0.55）。`smoke_cal2vdc_48k_readback.py` 9 项含两个变异副本。

- 位置：tools/calibration/cal2vdc.py:382-450
- 类别：正确性
- 证据：拟合与校验只在 44.1kHz 做，48kHz（更常见播放采样率）下响应偏差从未核对；缺证据：48k 偏差量级实测数据。
- 影响：若偏差显著，校准在主流采样率下系统性不准。
- 建议：补 48k 响应核对并登记偏差量级，再定是否双采样率拟合。
- 需裁定：是（拟合口径）

### TLS-150 [低] cal2vdc 报告合并非原子、旧 CSV 缺列 KeyError 在转换完成后、公式注入面
- 位置：tools/calibration/cal2vdc.py:547-580
- 类别：错误处理/安全
- 证据：报告合并直接覆写非原子；旧 CSV 缺列时 KeyError 发生在全部转换完成之后，前功尽弃；CSV 单元格未防公式注入（= 开头）。
- 影响：崩溃毁旧报告；报告被表格软件打开时公式注入面。
- 建议：合并前校验列；原子写；公式前缀转义。
- 需裁定：否

### TLS-151 [中] clean_and_organize 源路径写死个人目录无 CLI 覆盖，缺失退出 0，未知参数被吞
- 位置：tools/resource_pipeline/clean_and_organize_resources.py:29,240-250,506-509
- 类别：平台条件/错误处理
- 证据：源路径写死 D:\myPrograms\AudioEffect\Impulse 无 CLI 覆盖；源缺失退出 0；未知参数被吞不报错。
- 影响：换机不可用且假绿；拼错参数无提示。
- 建议：源路径参数化；缺失非零退出；argparse 严格模式。
- 需裁定：否

### TLS-152 [高] clean_and_organize --execute 原地覆盖 assets 与 manifest 无原子性/无陈旧清理/无计数下限
- 位置：tools/resource_pipeline/clean_and_organize_resources.py:398-498
- 类别：数据安全
- 证据：--execute 原地覆盖 assets 与 manifest，无原子性、无陈旧文件清理、无计数下限（liveprog_found=0 也写 manifest 报成功）；手工追加的 manifest 条目重跑被抹除且无合并警告。
- 影响：一次误跑可把资源清单清空/抹掉手工登记且自称成功，恢复靠 git。
- 建议：计数下限断言；临时文件+rename；手工条目保留策略明示并警告。
- 需裁定：是（手工条目保留策略）

### TLS-153 [高] clean_and_organize 同名不同内容撞同一 relative_path 与 id 后写覆盖，manifest 实测 46 组重复
- 位置：tools/resource_pipeline/clean_and_organize_resources.py:305-365,368-395,420-465
- 类别：数据安全/契约一致性
- 证据：同名不同内容文件映射到同一 relative_path 与 id，后写覆盖先写；现行 manifest 实测 2584 条、唯一 rel/id 各 2498、46 组重复共 86 条冗余。
- 影响：资源包内容与 manifest 登记不一致，部分资源静默丢失/串名，随资源包发布。
- 建议：冲突检测报错或按内容哈希消歧；现行 manifest 去重并复核 46 组。
- 需裁定：否

### TLS-154 [中] clean_and_organize WAV 体检名实不符：FLAC 恒判损坏、坏 WAV 全放行
- 位置：tools/resource_pipeline/clean_and_organize_resources.py:101-143,258-295
- 类别：正确性
- 证据：FLAC 文件恒判损坏；坏 WAV（无 fmt 块用默认编造元数据、不查 data 块/格式/零字段、奇数字节填充未处理）全放行。
- 影响：好资源被误杀、坏资源入包，体检结论不可信。
- 建议：按实际格式分派校验；无 fmt 直接判坏；查 data 块与字段合法性。
- 需裁定：否

### TLS-155 [中] clean_and_organize.vdc 只查 size>32 任意文本入包，分类裸子串匹配
- 位置：tools/resource_pipeline/clean_and_organize_resources.py:216-238,258-295,368-395
- 类别：正确性
- 证据：.vdc 只查大小 >32 字节，任意文本文件可入包；分类/品牌裸子串匹配，car 命中 Cardioid、lg 命中 algorithm。
- 影响：垃圾文件入资源包；分类系统性错位。
- 建议：.vdc 做结构校验（同 TLS-148 口径）；子串改词边界/分段匹配。
- 需裁定：否

### TLS-156 [中] clean_and_organize core 包选取顺序不确定，build_date 写死与版本线脱钩
- 位置：tools/resource_pipeline/clean_and_organize_resources.py:340-395,466-498
- 类别：契约一致性
- 证据：core 包选取按遍历顺序先到 10 个，文件系统顺序不同则选集不同；build_date 写死 2026-10-11、无资源版本号，与资源独立版本线（resources-v{version}）脱钩。
- 影响：同输入不同机器产出不同 core 包；版本登记失真。
- 建议：选取排序确定化；build_date/版本号由参数或版本线注入。
- 需裁定：是（版本字段口径）

### TLS-157 [低] clean_and_organize 扫描单文件异常拖垮全程，os.walk 错误被吞，symlink 口径不一致
- 位置：tools/resource_pipeline/clean_and_organize_resources.py:258-295
- 类别：错误处理
- 证据：单文件异常中断全程扫描；os.walk 错误被吞不报告；symlink 跟随口径前后不一致。
- 影响：扫描结果完整性不可知。
- 建议：单文件异常计数继续；walk 错误报告；symlink 口径统一登记。
- 需裁定：否

### TLS-158 [中] build_packages 信任 manifest 路径：绝对路径/穿越/symlink 把 assets 外文件打进 zip
- 位置：tools/resource_pipeline/build_packages.py:72-105,133-152,185-222
- 类别：安全
- 证据：manifest 路径不校验，绝对路径/../穿越/symlink 可把 assets 之外文件打进 zip；重复 arcname 不报错；大小写互覆（Windows 上同名不同大小写互相覆盖）。
- 影响：资源包可夹带任意本机文件发布；包内文件静默互覆。
- 建议：路径必须落在 assets 根内（resolve 后校验）；arcname 唯一性与大小写冲突检测。
- 需裁定：否

### TLS-159 [中] build_packages 包内 manifest 与实物脱节：含未登记文件、total_files≠items、.EEL 大小写漏包
- 位置：tools/resource_pipeline/build_packages.py:185-265
- 类别：契约一致性
- 证据：包内文件集含磁盘现扫的未登记文件，manifest 与实物不一致；total_files 与 items 数对不上；.EEL 大写扩展名漏包；milkdrop 超深目录照打包。
- 影响：包内容与清单对账必错，消费方按 manifest 取文件会缺/多。
- 建议：文件集以 manifest 为准单源；计数对账断言；扩展名大小写不敏感。
- 需裁定：否

### TLS-160 [高] build_packages 非原子出包+陈旧 zip 被重新登记进 SHA256SUMS 冒充本轮产物
- 位置：tools/resource_pipeline/build_packages.py:72-105,240-312,359-372
- 类别：数据安全/契约一致性
- 证据：先 unlink 旧包再原地写新包，写循环缺文件静默跳过；SHA256SUMS 以 glob 收集目录内全部 zip，陈旧 zip 被以新鲜哈希重新登记、冒充本轮产物。
- 影响：残缺包+陈旧包混在本轮交付清单里，哈希抽验反而给陈旧包背书——直接破坏「交付认哈希」口径。
- 建议：临时文件写完校验后 rename；SHA256SUMS 只登记本轮产出清单；缺文件硬失败。
- 需裁定：否

### TLS-161 [中] build_packages 不核对 manifest hash_md5/size，资产被换/损坏照常出包
- 位置：tools/resource_pipeline/build_packages.py:107-152,185-265
- 类别：契约一致性
- 证据：打包时不核对 manifest 登记的 hash_md5/size，资产文件被替换或损坏照常入包。
- 影响：资源完整性登记形同虚设。
- 建议：入包前逐文件核 size+哈希，不符报错。
- 需裁定：否

### TLS-162 [中] build_packages 空 addon 照常出空 zip，拼写错误静默落 full，异平台.clap 混入双平台包
- 位置：tools/resource_pipeline/build_packages.py:133-152,185-204,269-312
- 类别：正确性
- 证据：空 addon 照常出空 zip；tier/type/category 拼写错误静默落入 full 包；任意平台标签.clap 混入双平台包。
- 影响：空包/错包/异平台插件随包发布，消费方才发现。
- 建议：空包报错；枚举值严格校验；平台标签与包平台对账。
- 需裁定：否

### TLS-163 [中] build_packages 覆盖演练假保证：只查路径存在不查内容哈希，assert 可被 -O 关闭
- 位置：tools/resource_pipeline/build_packages.py:314-357
- 类别：测试缺口
- 证据：覆盖演练只查路径存在不查内容哈希；user_data 断言恒真；addon 不演练；assert 可被 -O 关闭（同 TLS-42 类）。
- 影响：演练通过不代表覆盖安装正确。
- 建议：演练比对内容哈希；断言改显式检查；addon 纳入演练。
- 需裁定：否

### TLS-164 [低] build_packages 产物不可复现，死代码，docstring 体积过期
- 位置：tools/resource_pipeline/build_packages.py:47-49,72-105
- 类别：死代码与冗余
- 证据：set 迭代序+mtime 入包，哈希必变、产物不可复现；有死代码；docstring 体积数字过期。
- 影响：同输入两次打包哈希不同，哈希对账噪声。
- 建议：排序+固定时间戳；删死代码；docstring 更新。
- 需裁定：否

### TLS-165 [中] build_android_assets 双包非原子更新混搭，版本戳 +1 只靠打印提醒
- 位置：tools/resource_pipeline/build_android_assets.py:134-161
- 类别：数据安全/契约一致性
- 证据：两个资产包先后原地更新，中途失败留新旧混搭；版本戳递增只靠打印提醒人工改，不核对。
- 影响：Android 资产新旧混搭发布；版本戳漏改致消费方缓存不刷新。
- 建议：双包临时写齐后一起替换；版本戳自动递增或校验已递增。
- 需裁定：是（版本递增自动化口径）

### TLS-166 [中] build_android_assets 结构校验只有 plugins 一项，缺类别/dropped=0/无.vdc 照常成功
- 位置：tools/resource_pipeline/build_android_assets.py:52-128
- 类别：契约一致性
- 证据：结构校验只查 plugins 存在；缺类别、dropped=0、无.vdc 均照常成功；条目剔除路径写法不一致有残留；重复条目原样保留。
- 影响：残缺 Android 资产包假绿交付。
- 建议：类别/计数下限校验；剔除路径归一；重复条目去重或报错。
- 需裁定：否

### TLS-167 [低] build_android_assets 可复现承诺不成立，tmp 同名残留进 APK，全量入内存
- 位置：tools/resource_pipeline/build_android_assets.py:57-128
- 类别：正确性/性能
- 证据：保留源 zip 条目序，可复现承诺不成立；tmp 同名残留可进 APK；全量读入内存。
- 影响：哈希不可复现；残留文件夹带。
- 建议：条目排序+固定时间戳；tmp 唯一命名并清理；流式处理。
- 需裁定：否

### TLS-168 [中] sync_milkdrop 非原子镜像，删除/写入穿透 symlink 出仓，空目录全删
- 位置：tools/resource_pipeline/sync_milkdrop_presets.py:30-93
- 类别：数据安全
- 证据：镜像同步非原子（登记项 RES-1 未修）；删除/写入跟随 symlink 可穿透出仓库；collect 后外部删除文件使 unlink 崩（RES-2）；源为空目录时目标全删。
- 影响：同步中断留半镜像；symlink 指向仓外时误删/误写仓外文件；源路径写错即清空目标。
- 建议：临时目录镜像后 rename 切换；symlink 不跟随或校验落点在仓内；源为空/计数下限拒绝执行。
- 需裁定：否

### TLS-169 [中] sync_milkdrop --check 假绿：非脚本残留/超深目录/大小写碰撞/symlink 漏收都不查
- 位置：tools/resource_pipeline/sync_milkdrop_presets.py:30-93
- 类别：测试缺口
- 证据：--check 不查非脚本残留文件、超深目录、大小写碰撞、symlink 漏收四类形态。
- 影响：镜像漂移 --check 全绿。
- 建议：--check 覆盖四类形态并与同步口径同源。
- 需裁定：否

### TLS-170 [中] merge_resources 无 staging 守卫指错目录即 rmtree 删真实数据，疑似已无调用方
- 位置：tools/resource_pipeline/merge_resources.py:1-48
- 类别：数据安全
- 证据：无 staging 目录守卫，目标目录指错即 rmtree 删除真实数据；不传 platform 时异平台混包；合并记录被吞；疑似已无调用方、docstring 过期（merge_resources 经 packkit 已钉 UTF-8 不在 TLS-01 列）。
- 影响：误跑即删数据；死代码留危险入口。
- 建议：目标目录守卫（标记文件/路径形态校验）；确认无调用方则退役删除。
- 需裁定：是（保留修复还是退役）

### TLS-171 [中] 测试缺口：calibration/resource_pipeline 六脚本四件无任何自动化覆盖
- 位置：tools/calibration/cal2vdc.py；tools/resource_pipeline/clean_and_organize_resources.py；tools/resource_pipeline/sync_milkdrop_presets.py；tools/resource_pipeline/merge_resources.py
- 类别：测试缺口
- 证据：六脚本中四件无任何自动化测试覆盖，TLS-145..170 类缺陷无回归网；资源包是独立版本线发行物。
- 影响：资源管线改动无门禁保护。
- 建议：至少给冲突检测、计数下限、路径守卫、--check 四类加单测。
- 需裁定：否

---

## 覆盖清单

- 通读手写源文件 **85 件 / 13,708 行**：A 组 4 件 2,196 行（bin/abi_consistency、progress_ui、run_dart_tests、gen_report）；B 组 8 件 2,119 行；C 组 16 件 2,310 行；D 组 31 件 1,830 行；E 组 4 件 2,010 行（windows/build_windows.ps1、windows/perf_regression.py、uitest 两件）；F 组 16 件 1,468 行（probe/ 全部）；G 组 6 件 1,775 行（calibration+resource_pipeline）。
- 通读 README 4 件 / 353 行：tools/README.md（161）、tools/remote/README.md（56）、tools/remote/agentd/README.md（63）、tools/debug/README.md（73）。
- 跳过：3 件 __pycache__/*.pyc（生成/二进制文件）。tools/ 共 92 文件 = 85 源 + 4 README + 3 pyc，无遗漏。
- 实证方式：逐文件全文通读；多处只读实跑/探针复现（如 gen_apo/gen_theme/gen_engine_map --check、gen_param_contract/gen_reverb_presets /tmp 重生 diff、assets_untracked_scan/debug_log_scan/check_doc_links/l10n_cjk_scan 本机实跑、scan_engine_strings 解析探针、dart_swallow_scan 敷衍理由过 R4、patch_id_scan P-1234 绕过、dist_manifest libprojectM-4.so.4 漏收、aoci_e_scale_report 本 VM 必崩、manifest 46 组重复实测）。未实测项已在条目内标注存疑（TLS-06 旧模块、TLS-56 动态 id 口径、TLS-90 Windows dist/lib、TLS-104 内层脚本 exit、TLS-129 Kill 落盘、TLS-149 48k 偏差量级）；Windows 真机行为（计划任务、WER、计数器本地化等）为静态判读，未在开发机复跑。
- 统计：171 条（高 25 / 中 112 / 低 34）；需 owner 裁定 31 条；存疑 6 条（TLS-06、56、90、104、129、149，其中 56/149 同时需裁定）。

---

> **2026-12-26 路径/命令口径更新**：`tools/build/{fetch_via_api,push_via_api,download_release}.py` → `tools/remote/`；`tools/build/{patch_flutter_tester_profiler,scan_engine_strings}.py` → `tools/probes/`；`tools/build/build_watch_dex.py` → `installer/build/android/build_watch_dex.py`；`tools/themes/resource_pipeline/build_packages.py` → `installer/build/resources/build_packages.py`（旧路径保留薄壳转发）；`sync_artifacts.py`、`verify_dll_copies.py`、`win_env_sanitize.py`、`progress_ui.py` 四个共享 helper 保留在 `tools/build/`。三端命令统一为 `build --platform <p>` / `pack --platform <p>`（`build-<p>` / `pack-<p>` 为等价别名），一键构建并打包统一 `pack --platform <p> --build`；`--config` 三端同名同义；Android HAL 由构建层自动构建；`build-windows --package` 仅遗留兼容。详见 `docs/10-架构/三端构建命令统一与README口径规范-2026-12-26.md` 与 `docs/10-架构/构建打包命令与参数总表-2026-12-26.md`。本文原文保留作历史记录。
