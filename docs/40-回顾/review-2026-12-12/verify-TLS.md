# TLS 分区阶段二逐项复查（verify-TLS）

- 输入：`TLS.md` 171 条（原定级 高 25 / 中 112 / 低 34）；仓库 `feature/linux` @ `1df27390`，登记基线 `f40a7451` 后 `tools/` 无修复提交，无「已被新提交修复」项。
- 方法：六片并行对抗式复查（先假设误报，查调用方/守卫/既有测试找反证），分片原文见 `verify-TLS-part1..6.md`，证据节汇总于文末。
- 重定级口径：按用户影响；开发工具缺陷除非能让坏产物/坏代码溜过门禁或损坏仓库，否则不评高。

## 汇总

- 结论：确认 168 / 误报 2 / 存疑 1（共 171）
- 确认条目新定级：高 6 / 中 90 / 低 72
- 需裁定：30 条（TLS-04、TLS-13、TLS-18、TLS-19、TLS-30、TLS-32、TLS-33、TLS-37、TLS-38、TLS-41、TLS-43、TLS-60、TLS-67、TLS-69、TLS-78、TLS-79、TLS-83、TLS-87、TLS-89、TLS-96、TLS-102、TLS-108、TLS-109、TLS-112、TLS-116、TLS-149、TLS-152、TLS-156、TLS-165、TLS-170）
- 确认条目工作量：{'M': 43, 'S': 125}；测试接缝：{'现有可钉': 75, '需新建': 87, '无': 6}

## 确认 + 无需裁定 + 高

- TLS-34 fetch_via_api 可写入父对象缺失的不完整历史并更新 remote-tracking ref
- TLS-153 clean_and_organize 同名不同内容撞同一 relative_path 与 id 后写覆盖，manifest 实测 46 组重复
- TLS-160 build_packages 非原子出包+陈旧 zip 被重新登记进 SHA256SUMS 冒充本轮产物

## 确认 + 无需裁定 + 中

- TLS-01 一大批工具中文状态输出未钉 UTF-8，cp1252/GBK 控制台首个中文打印即崩（七组同根因合并）
- TLS-02 abi_consistency 双传 --viz-only+--bridges-only 零检查假绿，未知参数静默忽略
- TLS-03 abi_consistency 词法剥离与声明解析多处误读：字符串未消费、注释内声明被登记、重复声明静默覆盖、内联函数体调用当声明
- TLS-05 哨兵/B5/B4 子串弱匹配，注释文本即可假绿
- TLS-06 VizFrame 重复镜像判据可绕过，括号配对不处理字符串内括号
- TLS-14 DNC 识别靠尾部 400 行子串 "did not complete"，双向误判
- TLS-16 run_one 强杀只杀 flutter 包装进程留孙进程，异常路径不清理
- TLS-26 dart_swallow_scan 循环包壳判定可绕过，敷衍理由实证过 R4
- TLS-27 dart_swallow_scan 词法剥离不支持 Dart 嵌套块注释，扫描目录缺失时空集假绿
- TLS-28 win_env_sanitize 定长 memmove(65536) 越界读环境块，访问违例救不回
- TLS-29 win_env_sanitize 命令解析漏带扩展名命令，批处理转发未隔离 cmd 元字符
- TLS-31 dist_manifest is_artifact 只认 .so 结尾，漏收 libprojectM-4.so.4 必需载荷
- TLS-35 fetch_via_api origin 解析不了多种形态时静默回退 li589/AuraDSP
- TLS-36 patch_flutter_tester_profiler 验证假绿：不查 returncode、不确认 tester 启动、半打补丁仍删快照返回 0
- TLS-39 push_via_api 分叉回退先原生 git fetch，与脚本存在前提矛盾；tree 偶然相同可实质回滚远端
- TLS-44 verify_dll_copies 先覆盖后验证，缺桥/宿主仍返回 0
- TLS-46 patch_id_scan 四位编号 P-1234 被识别为 P-123 绕过登记检查
- TLS-49 param fixture 行数哨兵当前已漂移，param_contract_test Part D 必红
- TLS-50 行数哨兵对同行内容变更失明，算好的 fingerprint 未入产物
- TLS-53 APO 布局边界断言不全：mask 位宽与 v3 尾段未纳入校验
- TLS-55 gen_param_contract 解析静默丢弃/误读的几处形态
- TLS-57 scan_engine_strings 参数范围大面积错位、kLat 解析已失效、审计输出截断
- TLS-58 dart_tester_crash_probe 无效轮次被计为「未崩溃」，量测结论可假阴性
- TLS-59 dart_tester_crash_probe 与 run_dart_tests 接缝靠私有函数+导入副作用，WER 归因可被环境污染
- TLS-61 rebuild_plugin_cache 扫描失败/空结果会把好缓存覆写为空
- TLS-62 rebuild_plugin_cache 字段表落后于引擎/App 契约，剥掉四个平台判定字段
- TLS-64 assets_untracked_scan 在 CI 里 A1/A2 空转假绿，A1 口径本身不成立
- TLS-65 fix_docs_links 破坏性改写：解码替换回写、行尾翻转、导入即执行
- TLS-66 build_watch_dex 选版靠字典序、Windows 专属、产物无新鲜度门
- TLS-74 agentd 重复 job id 的 _reject 覆写原任务 status.json，wait 误报终态
- TLS-75 agentd 畸形 spec 无类型校验：毒丸堵 inbox、timeout_s 字符串楔死监视器、NaN 等于无超时
- TLS-76 jobctl submit 的 job_file id 未校验，本地+远端双向路径穿越写任意 .json
- TLS-77 jobctl job_id/root/host 全面未校验：scp 路径穿越、ssh 命令注入、host 选项注入
- TLS-81 agentd pid_alive 三处判读错误：Windows 不查 STILL_ACTIVE、POSIX PermissionError 判反、不防 pid 复用
- TLS-82 agentd 取消/超时强杀：残留子进程杀不掉、cancel 与自然退出竞态、proc.wait() 无界阻塞监视器
- TLS-84 jobctl 投递非原子 scp 直写 inbox，慢传输半截文件被误拒；重复 submit 覆写排队任务无提示
- TLS-86 jobctl 手工 -- 切分吞非 submit 尾随参数，job_file 与 cmd 并存静默丢 cmd
- TLS-94 Invoke-GuestScript 宾机失败自身仍退出 0，stderr 只留前 5 行，Tag/Script 未校验
- TLS-98 build_host_x86.bat 不查退出码靠陈旧 exe 判 SUCCESS，构建树违 test/build 规矩
- TLS-101 gpu_sampler 无终止条件/目标存活检查，计数器名写死英文中文 Windows 静默全零
- TLS-110 build_windows Skip 组合与陈旧产物无新鲜度门，build-info 把旧二进制归到当前提交
- TLS-111 build_windows Debug 可 -Package 且与 Release 同名 zip，载荷混装 Release 桥
- TLS-113 build_windows smoke 目标校验递归按文件名任意命中陈旧产物，APO 三件套对齐可静默跳过
- TLS-114 build_windows 资源「验证」只打印计数零下限，zip 产出后不复验，压缩失败留半成品
- TLS-117 perf_regression 两模式 modeCategory 写错，sysapo 实际可能测管线链
- TLS-118 perf_regression 配置备份/恢复不原子：原本不存在的文件恢复时不删、kill 不验死、restore 中途失败后续不恢复
- TLS-119 perf_regression --build 在产物不存在时先 return 2 走不到，直调 flutter build 绕根构建纪律
- TLS-120 perf_regression 固定坐标点击无落点验证，粉噪未起更易 PASS
- TLS-121 perf_regression 采样异常崩溃/泄漏 gpu 采样进程，GPU 数据缺失 strict 也假 PASS
- TLS-122 ui_case_gen 无 ValueKey 的 rawSlider/autogain 录制被生成必红测试且不预警
- TLS-123 ui_trace_collect repeat 合并丢失开关奇偶性，跨事件/跨时间点击也合并
- TLS-128 aoci_mcp.ps1 默认写死开发机仓库与 exe 路径，efix 不传 -Repo，从别的克隆运行写错仓库
- TLS-129 aoci_mcp.ps1 超时形同虚设，stderr 不排空可死锁，initialize 失败仍继续
- TLS-131 aoci_efix 不查错配报告子进程退出码，读陈旧 escale.json 继续 --apply
- TLS-132 aoci_e_scale_report 非开发机克隆必崩，未解析行静默跳过少报
- TLS-134 aoci_efix 领批后不核对候选范围盲改全部条目，无变化也提交指纹漂移
- TLS-137 mem_* 探针 VirtualQueryEx 失败以 64KB 步进爬完整段用户空间，实际挂死
- TLS-139 find_file_holders 进程名查询必失败，EnumProcesses 不查返回值固定 4096
- TLS-142 run_mc_walk.sh 无 set -e/pipefail，失败恒 WALK-DONE 退出 0，期望序列只打印不比对
- TLS-145 cal2vdc 批量同名输出静默覆盖，目录输入传 --brand/--model 全写同一文件
- TLS-148 cal2vdc 先落盘后校验 WARN 仍算成功，parse_vdc 与引擎 DDCParser 语义脱节
- TLS-154 clean_and_organize WAV 体检名实不符：FLAC 恒判损坏、坏 WAV 全放行
- TLS-155 clean_and_organize.vdc 只查 size>32 任意文本入包，分类裸子串匹配
- TLS-158 build_packages 信任 manifest 路径：绝对路径/穿越/symlink 把 assets 外文件打进 zip
- TLS-159 build_packages 包内 manifest 与实物脱节：含未登记文件、total_files≠items、.EEL 大小写漏包
- TLS-161 build_packages 不核对 manifest hash_md5/size，资产被换/损坏照常出包
- TLS-162 build_packages 空 addon 照常出空 zip，拼写错误静默落 full，异平台.clap 混入双平台包
- TLS-163 build_packages 覆盖演练假保证：只查路径存在不查内容哈希，assert 可被 -O 关闭
- TLS-166 build_android_assets 结构校验只有 plugins 一项，缺类别/dropped=0/无.vdc 照常成功
- TLS-168 sync_milkdrop 非原子镜像，删除/写入穿透 symlink 出仓，空目录全删
- TLS-169 sync_milkdrop --check 假绿：非脚本残留/超深目录/大小写碰撞/symlink 漏收都不查
- TLS-171 测试缺口：calibration/resource_pipeline 六脚本四件无任何自动化覆盖

## 逐条表

| ID | 结论 | 新定级 | 需裁定 | 工作量 | 测试接缝 | 一句理由 |
|---|---|---|---|---|---|---|
| TLS-01 | 确认 | 中 | 否 | M | 现有可钉 | 所列脚本普遍无 stdout/stderr UTF-8 钉（全仓仅 run_dart_tests/win_env_sanitize 等少数钉了），cp1252 控制台首个中文打印即崩；但崩溃是假红/掩盖判定而非假绿放行，故由高降中。 |
| TLS-02 | 确认 | 中 | 否 | S | 现有可钉 | 双 only 时三段检查全被跳过仍报 PASS 退出 0（实跑复现），未知参数静默忽略，ABI 门禁可假绿。 |
| TLS-03 | 确认 | 中 | 否 | M | 现有可钉 | strip_c_comments 引号分支首字符即 break 不消费字符串、parse_header 不剥注释、重复声明静默覆盖、桥正则把函数体内调用当声明，对账集合可多可少。 |
| TLS-04 | 确认 | 中 | 是 | M | 现有可钉 | 只比元数不比类型、optional/typedef 未命中以 -1 静默跳过 B3，同元数改类型（int→double、指针↔整数）门禁全绿。 |
| TLS-05 | 确认 | 中 | 否 | S | 现有可钉 | M3 不锚定 _Static_assert 且 32 位期望值 `\d+` 不校验、B5 只查子串、B4 取首个匹配，注释文本即可满足哨兵。 |
| TLS-06 | 确认 | 中 | 否 | S | 现有可钉 | 重复镜像判据要求字面 `ctypes.Structure`+`_fields_=[...stage_ch_levels...]` 且只扫 tools/test，`from ctypes import Structure`、动态赋值、扫描根外副本均可绕过；括号配对不处理字符串内括号。 |
| TLS-07 | 确认 | 低 | 否 | S | 现有可钉 | INTERNAL_H/DART_PATH 缺失等路径裸 traceback，common 头 `header.update` 静默覆盖同名声明，layout_of 在 check_viz 未捕获。 |
| TLS-08 | 确认 | 低 | 否 | S | 现有可钉 | 查看器 tail 先查 closed.flag 再读事件，宿主无 done 直接退出（atexit）时终局/末批事件可整批丢失；影响限于进度窗显示，故由中降低。 |
| TLS-09 | 确认 | 低 | 否 | S | 现有可钉 | 中继启动中途失败（如 /Run 失败）不删已建一次性计划任务与目录，残留任务 23:59 仍触发；影响限于深夜误拉查看器与目录泄漏，故降低。 |
| TLS-10 | 确认 | 低 | 否 | M | 现有可钉 | 查看器事件队列无界、_drain 全量排空冻结 Tk 主循环、畸形事件使整批推迟一轮；宿主构建不受影响，故降低。 |
| TLS-11 | 确认 | 低 | 否 | M | 需新建 | 多处 ctypes 未设 argtypes/restype 且忽略 BOOL 返回属实，但 Windows HANDLE/HWND 实际为 32 位有效值，截断风险近乎理论，故由中降低。 |
| TLS-12 | 确认 | 低 | 否 | S | 现有可钉 | step/log/done 的 str() 与 advance 算术在 try 之外可穿透宿主，_send 无锁，done 挤兑失败被静默吞掉，「永不抛」不成立。 |
| TLS-13 | 确认 | 中 | 是 | S | 需新建 | env_shape 单调 OR 累积，任一轮 DNC 即整文件定性环境失败，后续轮真断言失败被吞；但退出码 2 在 CI 仍是红、非假绿放行，故由高降中。 |
| TLS-14 | 确认 | 中 | 否 | S | 现有可钉 | DNC 只看尾部 400 行子串，测试自打印该串误判、DNC 行被顶出窗口漏判，与 TLS-13 叠加放大误定性。 |
| TLS-15 | 确认 | 低 | 否 | S | 需新建 | Linux 上也无条件打印上游 flutter#191069 归因，WER 只在首跑后无结束界查询可误认领同期崩溃；属诊断误导而非门禁放行，故降低。 |
| TLS-16 | 确认 | 中 | 否 | M | 需新建 | 超时强杀只杀 flutter 包装进程留 flutter_tester 孙进程，Popen 抛错/KeyboardInterrupt 不清理，残留污染后续轮次制造新 flake。 |
| TLS-17 | 确认 | 低 | 否 | S | 现有可钉 | android_session_state_test.dart 未登记 ANDROID_ONLY、三清单无对账自检属实；但全量运行仍跑该文件，仅 `--android` 子集漏跑，故降低。 |
| TLS-18 | 确认 | 低 | 是 | S | 现有可钉 | 退出码 2 三义混用（环境失败/无匹配/无 flutter），摘要行不计 env_failed，超时参数无范围校验。 |
| TLS-19 | 确认 | 低 | 是 | M | 需新建 | 硬编码 2026-10-19 叙事与 214 条/24 组旧数字与动态计数（实测参数表 238 条）混排，摘要无条件断言超界 0；属一次性报告工具，故降低。 |
| TLS-20 | 确认 | 低 | 否 | S | 需新建 | 读无新鲜度校验的 _scan_cache.json（仓内 tools/archive 当前不存在，缺缓存即 traceback）与实时解析混拼，reverb 为空 IndexError、cache total 为 0 除零；报告面问题故降低。 |
| TLS-21 | 确认 | 低 | 否 | S | 需新建 | 按行内数值 token 顺序取 min/max，科学计数法/宏/表达式即错位，跨行 PARAM 静默漏登且无总数对账；当前参数表形态尚无此例，属报告面隐患故降低。 |
| TLS-22 | 确认 | 低 | 否 | S | 需新建 | git_anchor 不查 returncode、未钉 encoding，git 失败时空输出被判「工作区洁净」写入报告。 |
| TLS-23 | 确认 | 低 | 否 | S | 需新建 | 错误串分类子串匹配（"ir" 命中 first/direct 等），Markdown 内容未转义含 \ | /反引号即破表。 |
| TLS-24 | 确认 | 低 | 否 | S | 需新建 | 顶层执行无 main 守卫、未知参数忽略、非原子覆写中途崩溃毁旧报告。 |
| TLS-25 | 确认 | 低 | 否 | S | 现有可钉 | 环境开关三套真值口径不一致，--serve-file 缺参裸 IndexError，--demo 被禁用时空跑 12s 仍退出 0，keep_open 事后勾选无效。 |
| TLS-26 | 确认 | 中 | 否 | M | 现有可钉 | in_loop 只看 catch 后下一 token 是否 continue（隐式下一轮/finally 不要求 swallowThrottled），marker 搜整个 catch 体使敷衍理由可过 R4，xswallow( 也算留痕；门禁可形式合规绕过，由高降中。 |
| TLS-27 | 确认 | 中 | 否 | S | 现有可钉 | 剥离器不支持 Dart 嵌套块注释（首个 */ 即结束）可误报，扫描目录缺失时空集判通过假绿。 |
| TLS-28 | 确认 | 中 | 否 | S | 现有可钉 | 定长 memmove(65536) 读环境块不以实际块长为界，注释称「越界折半」但只捕 OSError、访问违例救不回；崩溃是构建假红而非坏产物放行，故由高降中。 |
| TLS-29 | 确认 | 中 | 否 | M | 现有可钉 | 带扩展名 .bat 解析不到、cmd 转发不隔离 %VAR%/&/^ 属实（.exe 靠 CreateProcess 搜索大概率可达，.bat 必断） |
| TLS-30 | 确认 | 低 | 是 | S | 现有可钉 | 全大写与 MSBUILD 覆盖属实且有文档明示为有意；PATH 空段仅在重复合并时丢，单份原样保留 |
| TLS-31 | 确认 | 中 | 否 | S | 现有可钉 | is_artifact('libprojectM-4.so.4')=False、plugin_host_notes.txt=True 实测属实；但 packkit 必需清单另有拦截，清单失明不等于缺桥能出包 |
| TLS-32 | 确认 | 中 | 是 | S | 现有可钉 | 重复成员 dict 覆盖、前缀外忽略、空清单判 OK、反斜杠回读崩、非 UTF-8 未捕获均属实 |
| TLS-33 | 确认 | 低 | 是 | S | 现有可钉 | --check 只比文件集属实，但其登记用途即文件一致性；git 失败 dirty=no/commit=unknown 是真瑕疵 |
| TLS-34 | 确认 | 高 | 否 | M | 需新建 | >1000 提交截断/合并第二父链漏收/本地对象不完整时仍写父缺失提交并 update-ref，可损坏本地仓库历史 |
| TLS-35 | 确认 | 中 | 否 | S | 需新建 | ssh:// 形态静默回退 li589/AuraDSP、.git 子串误删、分支未编码、update-ref 无 CAS 属实（host alias/带端口 https 实际可解析） |
| TLS-36 | 确认 | 中 | 否 | S | 需新建 | verify 不查 returncode/不确认 tester 启动、半打补丁仍删快照返回 0、rebuild 结果被忽略均属实 |
| TLS-37 | 确认 | 中 | 是 | S | 需新建 | 备份不绑 SDK 版本、无备份有 MARK 仍报还原完成、退役检测未实现、--status 跑 flutter.bat 属实 |
| TLS-38 | 确认 | 高 | 是 | M | 需新建 | 显式分支≠当前分支时内容取 HEAD 却 reset 当前分支；干净检查后 fetch 窗口内新修改可被 reset --hard 覆盖（/tmp 实证 ignored→tracked 亦被覆盖） |
| TLS-39 | 确认 | 中 | 否 | S | 需新建 | 分叉回退先原生 fetch 与存在前提矛盾属实；tree 偶然相同重放可实质回滚远端 revert |
| TLS-40 | 确认 | 低 | 否 | S | 需新建 | rename/copy/typechange/gitlink/合并形态不处理属实，但 tree sha assert 是后盾会中止，不会静默变形（除非 -O，见 TLS-42） |
| TLS-41 | 确认 | 低 | 是 | S | 需新建 | 时区转 UTC、sh() strip 丢尾换行属实；但运行时已明示 SHA 差异，仅 docstring/README「逐字一致」口径未改 |
| TLS-42 | 确认 | 低 | 否 | S | 需新建 | 完整性校验全 assert、-O 下失效属实；需显式 -O 才触发，故低 |
| TLS-43 | 确认 | 中 | 是 | M | 需新建 | 写二进制进源码 runner 目录、漏 plugin_host_x86/auravaio_bridge、README 称仅校验与实现矛盾均属实；现行构建从真相源直拷，该目录副本已无消费方 |
| TLS-44 | 确认 | 中 | 否 | S | 需新建 | paths 分发前 glob、先覆盖后验证、缺桥/宿主仍返回 0、任意角落陈旧 DLL 假红均属实 |
| TLS-45 | 确认 | 低 | 否 | S | 需新建 | set_param 不查返回值、多处裸崩中断整轮、导出表实 17 项打印 18/18 均属实 |
| TLS-46 | 确认 | 中 | 否 | S | 现有可钉 | P-1234 被识别为 P-123 实测属实；别名带标点 G3 失效、只认六扩展名、读失败静默跳过属实 |
| TLS-47 | 确认 | 低 | 否 | S | 需新建 | 无子进程超时、push stderr 被吞、临时 JSON 强杀残留、自愈失败非零、远端标题未剥控制序列属实 |
| TLS-48 | 确认 | 低 | 否 | S | 现有可钉 | 二次方行号、stat/哈希可异版、清单非原子写属实 |
| TLS-49 | 确认 | 中 | 否 | S | 现有可钉 | fixture 哨兵 1612/1128/875 vs 实际 1614/1134/875 实测属实，Part D 当前必红；属门禁假红而非产品崩溃，故中 |
| TLS-50 | 确认 | 中 | 否 | S | 现有可钉 | fingerprint 只打印不入产物、同行改默认值/range 哨兵失明属实，契约门可假绿 |
| TLS-51 | 误报 | 低 | 否 | S | 现有可钉 | 三生成器均以 Python 文本模式读磁盘产物，通用换行把 CRLF 归一为 LF 后再比较，CRLF 检出不会报假 DRIFT |
| TLS-52 | 确认 | 低 | 否 | S | 现有可钉 | '--check' in argv 式解析、拼错即写盘、l10n --baseline 无条件上调均属实 |
| TLS-53 | 确认 | 中 | 否 | S | 现有可钉 | layout() 只断言 total≤32768，v3 尾段 192B 与 mask 512 位宽均未纳入；当前 351 位/余量充足，属演进临界静默越界 |
| TLS-54 | 确认 | 低 | 否 | S | 现有可钉 | body 取到文件尾、CUSTOM_NUMERIC 无 stale 校验属实；分类断言兜底，故低 |
| TLS-55 | 确认 | 中 | 否 | S | 现有可钉 | range 正则不认科学计数法静默缺行、loop_n 不清零、嵌套括号截断、标量覆盖死代码均属实（当前表内无此形态） |
| TLS-56 | 误报 | 低 | 否 | S | 现有可钉 | param1..8 是与 UI 滑块口径一致的有意截断且有文档明示；未来注册 param9..64 spec 会触发 Part C uiOnly 红，不会静默漏检 |
| TLS-57 | 确认 | 中 | 否 | S | 需新建 | 实测 comp.freq1 得 min=1/max=0、post.gain.c0..c7 全错，kLat 三元组下解析为空表，垃圾范围进缓存供 gen_report 消费 |
| TLS-58 | 确认 | 中 | 否 | S | 需新建 | 判定只看 DNC 子串，无效轮次（路径错/编译错）计为「崩溃 0/N」且 main 恒 return 0，量测可假阴性 |
| TLS-59 | 确认 | 中 | 否 | M | 需新建 | exec 整个 run_dart_tests 取私有函数、本工具 UTF-8 靠对方顶层副作用、WER 以窗口内任意 flutter_tester 崩溃归因 |
| TLS-60 | 确认 | 中 | 是 | S | 现有可钉 | 硬编码键表驱动，size.hero-h:156px 与字体族令牌静默不生成，tokens_parity 同样只查登记键；hex/curve 不校验 |
| TLS-61 | 确认 | 中 | 否 | S | 需新建 | scan 返回值不查、vendor 自检仅 valid 非空时触发，空结果写回 plugins:[] 并 return 0；get_item 失败静默丢项 |
| TLS-62 | 确认 | 中 | 否 | S | 需新建 | JSON_FIELDS 11 字段剥掉 is64Bit/binaryPlatform/fromQuickScan/hasEditor，App fromJson 回落默认值误标可加载 |
| TLS-63 | 确认 | 低 | 否 | S | 需新建 | APPDATA 缺失退化相对路径、DLL 写死无新鲜度、旧缓存条目非 dict/ path 非字符串裸崩、备份秒级互覆 |
| TLS-64 | 确认 | 中 | 否 | S | 需新建 | PR 触发时 checkout 为 detached HEAD 无本地分支，A1/A2 真空通过；A1 只查 assets 且按分支重复同一索引（push 路径有效，故降级，见证据节） |
| TLS-65 | 确认 | 中 | 否 | S | 需新建 | errors='replace' 读入后整文件回写可永久损坏非 UTF-8 字节、无 main 守卫 import 即改写 docs、锚点/title 链接跳过 |
| TLS-66 | 确认 | 中 | 否 | M | 现有可钉 | android.jar/d8 字典序选版（android-9 > android-34）、d8.bat+cmd Windows 专属、dex 资产无新鲜度门仅查存在与魔数 |
| TLS-67 | 确认 | 中 | 是 | S | 需新建 | 实跑 checked 862 / missing 164，绝大多数为 file:/// 机器绝对路径淹没 2 条真断链；READFAIL 不计失败仍可 exit 0 |
| TLS-68 | 确认 | 低 | 否 | S | 现有可钉 | .def 解析不识别后续段/别名/@序号/PRIVATE，重复符号静默去重；当前 .def 形态简单未触发 |
| TLS-69 | 确认 | 中 | 是 | S | 现有可钉 | 脚本 SCAN_DIRS 含 features+ui、基线含 lib/ui/widgets.dart 2，但守卫测试只遍历 lib/features，ui 棘轮失效 |
| TLS-70 | 确认 | 低 | 否 | S | 现有可钉 | C 哨兵允许 1600/1596 双值，本文件无条件 assert ==1600 且裸 assert 可被 -O 关闭 |
| TLS-71 | 确认 | 低 | 否 | S | 现有可钉 | CASE 缺名以 PRESET{i} 兜底不报错、COLS 列序无交叉校验、无 --check、写出未钉 newline |
| TLS-72 | 确认 | 低 | 否 | S | 现有可钉 | ALLOW 按 basename 豁免任意目录同名文件、注释/字符串/obj.print( 误报、命中只列前 20、OSError 裸崩 |
| TLS-73 | 确认 | 低 | 否 | S | 需新建 | 子进程信号死 returncode 为负，sys.exit(负数) 在 POSIX 变 256-信号号；runner 不存在裸 traceback |
| TLS-74 | 确认 | 中 | 否 | S | 需新建 | 重复 id 走 _reject(job_id=原 id)，覆写原任务 status.json 为 rejected 并把新 spec 塞进原 run_dir，wait 误报终态 |
| TLS-75 | 确认 | 中 | 否 | M | 需新建 | spec 非 dict 抛错留 inbox 堵后续、timeout_s="abc" 每 tick 在 _reap 抛错楔死、NaN 等于无超时、pid 字符串启动即崩 |
| TLS-76 | 确认 | 中 | 否 | S | 需新建 | job_file 的 id 未校验直接拼本地与远端路径，../ 可穿越写任意 .json；spec 非 dict 裸 traceback |
| TLS-77 | 确认 | 中 | 否 | M | 需新建 | job_id 未校验可 scp 穿越读/写、root 拼进 ssh 命令串可注入、host 以 - 开头可被 ssh 当选项（-oProxyCommand） |
| TLS-78 | 确认 | 中 | 是 | S | 现有可钉 | 前置要求 .cat 先 Valid，与它要修的 UnknownError 事故状态矛盾，修复分支不可达；导入后不验状态恒 DONE exit 0（登记路径应为 tools/remote/） |
| TLS-79 | 确认 | 中 | 是 | S | 现有可钉 | local_base 少一层 dirname 指向 tools/，清单除 README 外全取不到源且会把 tools/README.md 覆盖到远端根 README；清单另有一件已不存在 |
| TLS-80 | 确认 | 低 | 否 | S | 现有可钉 | 目标 auradsp_plugin_host 不存在（实际 plugin_host_x64/x86），bat 恒失败但退出码如实传播、失败可见，故降为低 |
| TLS-81 | 确认 | 中 | 否 | S | 需新建 | Windows pid_alive 不查 STILL_ACTIVE、POSIX PermissionError 判反（存在判不存在）、不防 pid 复用 |
| TLS-82 | 确认 | 中 | 否 | M | 需新建 | 主进程已退时残留子进程因 pgid 未预记杀不掉、cancel 先于 poll 检查抢终态、kill 后 proc.wait() 无界阻塞监视器 |
| TLS-83 | 确认 | 中 | 是 | M | 需新建 | inbox 排队任务无 runs 目录不可取消、orphaned 为终态后超时/取消永久失效、README 状态机漏 rejected（重启丢 queued 一项仅限瞬态，见证据节） |
| TLS-84 | 确认 | 中 | 否 | S | 需新建 | scp 直写 inbox 非原子，传输停顿 >3s 即被误拒移走；重复 submit 同 id 覆写排队任务无提示（「超 3 秒误拒」表述需修正，见证据节） |
| TLS-85 | 确认 | 低 | 否 | S | 需新建 | stdin 继承、cmd 全文入 agentd.log 与 status.json 属实；但「泄漏 2 fd/任务」不成立（实测 fd 数恒定），故降为低 |
| TLS-86 | 确认 | 中 | 否 | S | 需新建 | jobctl.py:269-275 无条件切分吞非 submit 尾参，92-98 job_file 与 cmd 并存静默丢 cmd/tag/cwd，可跑错任务 |
| TLS-87 | 确认 | 中 | 是 | S | 需新建 | status failed 返 0、queued 返 1 与头注 19-20 相反（139-140）；wait 未知 id 默等至 1800s 上限（166-181） |
| TLS-88 | 确认 | 低 | 否 | S | 需新建 | Windows 重部署末个 mkdir 必失败触发 TransportError（196-198）；POSIX 已在跑仍报 started+旧 pid（211-216）；无哈希回读 |
| TLS-89 | 确认 | 中 | 是 | M | 现有可钉 | manifest 刷新失败只 warn 且不计 skipped（102-112）；--pack-zip 先删旧 zip 再打残缺 dist（190-204），专用拷贝缺失静默不计数（173-182） |
| TLS-90 | 确认 | 低 | 否 | S | 现有可钉 | 头注宿主名/Linux 清单与实现（58-88）不符、README 写 PS 参数；dist/lib 重定向 160 行不分平台（注释称 Linux） |
| TLS-91 | 确认 | 低 | 否 | S | 需新建 | 空 trace 判 PASS 返 0（58,78-79）；坏行静默吞（34-37）；非 dict 行在 39 行裸崩；截断不报数 |
| TLS-92 | 确认 | 低 | 否 | S | 需新建 | 不校验 magic/version、heartbeat 从不读、README 写 Global\ 实为 Local\；但偏移未错位（见证据节），故降级 |
| TLS-93 | 确认 | 低 | 否 | S | 现有可钉 | 三探针失败形态均退出 0；peakInCh 标记靠搜二进制字段名字符串恒 False 误导；整 DLL 入内存不关句柄 |
| TLS-94 | 确认 | 中 | 否 | S | 现有可钉 | 宾机 rc 只记日志不传播、恒退出 0（48-52）；stderr 只留前 5 行截掉 traceback 尾；Tag/Script 未校验 |
| TLS-95 | 确认 | 低 | 否 | S | 现有可钉 | 两次 scp 不查 rc、guestPath 未引号拼 ssh（30-35）；但末尾哈希门中和主风险，故降级 |
| TLS-96 | 确认 | 中 | 是 | S | 现有可钉 | /SC ONCE /ST 23:59 任务不删除，当日 23:59 前投递必再跑一遍（21-24）；/F 同名静默覆写、路径未引号 |
| TLS-97 | 确认 | 低 | 否 | M | 需新建 | vm_exec 串行读 stdout→stderr 可死锁、无 exec 超时、无 finally（35-40）；sync_to_vm mkdir 不等完成（95）；均为历史备选通道故降级 |
| TLS-98 | 确认 | 中 | 否 | S | 需新建 | configure/build 不查退出码、以陈旧 exe 存在判 SUCCESS（8-19），x86 宿主是发行必需件；构建树违 test/build 规矩 |
| TLS-99 | 确认 | 低 | 否 | S | 需新建 | 硬编码开发机路径/Python312/VS18、cd 失败不查、未设 PYTHONIOENCODING；README 已登记为历史硬编码入口故降级 |
| TLS-100 | 确认 | 低 | 否 | S | 需新建 | 已有实例只警告仍启动采错会话（19-33）、旧 trace 追加合并；但「-Tail 截断」指控不成立（见证据节）故降级 |
| TLS-101 | 确认 | 中 | 否 | S | 需新建 | while($true) 无存活检查、计数器英文名+SilentlyContinue 使中文 Windows 静默全零喂 perf 门禁假绿；IntervalSec 无校验 |
| TLS-102 | 确认 | 低 | 是 | S | 现有可钉 | auravm_bridge 是 SHARED DLL 无此 exe 进程（CMakeLists:349），taskkill 恒空转；net stop 连带依赖服务不恢复；choice errorlevel 0 落穿 |
| TLS-103 | 确认 | 低 | 否 | S | 现有可钉 | 目录模式不递归（7）；UTF-16LE BOM 合法文件因 >0x7F 字节判 FAIL（27-43） |
| TLS-104 | 确认 | 低 | 否 | S | 现有可钉 | sync_artifacts.ps1 优先 python3 可命中 Store stub 且不回落（18-23）；remote_win10 ssh 退出码不传播、无主机校验选项 |
| TLS-105 | 确认 | 低 | 否 | M | 需新建 | pidfile check-then-write 无锁、OSError 不捕、退出不删；--max-parallel<=0 任务永不启动、--poll-s 负数崩监视器；JOB_ID_RE 放行保留名/尾点 |
| TLS-106 | 确认 | 低 | 否 | S | 无 | remote/README 前段计划任务口径与后段 agentd 默认通道矛盾；状态机漏 rejected、示例缺 --cwd、vm 两件口径不一 |
| TLS-107 | 确认 | 低 | 否 | M | 需新建 | 全仓 test/ 与 tools/bin/ 无 agentd/jobctl 引用（grep 实查），状态机/切分/超时/orphaned 无回归网 |
| TLS-108 | 确认 | 高 | 是 | M | 现有可钉 | -Package 时 staging 失败降级 warn（588-591）、verify 缺 driver/ 直接跳过签名门放行（modes.py:90-93），无驱动 zip 照常产出报成功 |
| TLS-109 | 确认 | 中 | 是 | M | 现有可钉 | MilkDrop 同步失败降级（457-461）、dist_manifest 不查 rc（622-627）、build_packages 不查 rc（635），成功横幅与退出码脱钩 |
| TLS-110 | 确认 | 中 | 否 | M | 需新建 | Assert-Fresh 只查存在、时戳仅提示（171-186）；Skip 组合陈旧产物进包而 build-info 登记当前提交（dist_manifest.py:129）；app.so 无标志串门 |
| TLS-111 | 确认 | 中 | 否 | S | 需新建 | Debug 可 -Package 且 zip/dist 同名（23-26,652）；packkit find_built/find_engine_apo 恒优先 Release（toolchain.py:41,58），Debug App 混装 Release 桥/APO |
| TLS-112 | 确认 | 中 | 是 | M | 现有可钉 | ASIO/三桥/x86 缺失只警告继续（339-346,377-394）；下游 staging 的 die 被 589-591 降级 warn、verify 再跳过；x86 目录永不重 configure（332） |
| TLS-113 | 确认 | 中 | 否 | S | 现有可钉 | smoke 目标在 core/desktop 递归按文件名任意命中陈旧产物（428-435）；APO 三件套对齐缺源/目标静默跳过无 else（443-448）；SkipDrivers 时 3b 无提示跳过 |
| TLS-114 | 确认 | 中 | 否 | S | 现有可钉 | 资源验证只打印计数零下限、0 也绿字通过（573-578）；zip 先删旧件再压、产出后不复验（652-660） |
| TLS-115 | 确认 | 低 | 否 | S | 现有可钉 | EnvSanitizer/sync_milkdrop/pack.py/projectm/manifest/build_packages 均未先 Test-Path，python 只查 Get-Command 不验 Store stub |
| TLS-116 | 确认 | 低 | 是 | S | 现有可钉 | `$Force=$true` 默认按名强杀全机 auradsp_app、>5min mspdbsrv 不按路径过滤，杀后只睡 600ms 不验死 |
| TLS-117 | 确认 | 中 | 否 | S | 需新建 | sysapo 写 `pipeline`、VB 写 `attach`，生产口径两者皆 `attachment`，且启动/会话恢复不纠正，测错链路 |
| TLS-118 | 确认 | 中 | 否 | M | 需新建 | patch 在 try 外、原本不存在的配置恢复时不删、kill 不验死、restore 逐项无容错，用户配置可被污染残留 |
| TLS-119 | 确认 | 中 | 否 | S | 需新建 | 产物不存在先 return 2 使 --build 不可达；可达时直调 flutter build 测新 App+旧引擎组合 |
| TLS-120 | 确认 | 中 | 否 | M | 无 | 固定坐标点击无落点/前台/尺寸达标验证，粉噪未起负载更低更易 PASS，截图只供人看不判读 |
| TLS-121 | 确认 | 中 | 否 | S | 需新建 | sample_stage 无 finally 回收 gpu 采样进程，GPU 缺失时 gate 跳过判 PASS（strict 亦然），空样本除零 |
| TLS-122 | 确认 | 中 | 否 | M | 现有可钉 | rawSlider 与手写 autogain 行无 ValueKey，生成器照常产出 find.byKey 必红测试且不预警 |
| TLS-123 | 确认 | 中 | 否 | M | 现有可钉 | repeat 合并后生成器只 tap 一次（实测 repeat=3 产 1 次 tapControl），奇偶性丢失；未知 kind 静默按 tap |
| TLS-124 | 确认 | 低 | 否 | S | 现有可钉 | NaN/负尺寸/bool 写出非法 JSON spec（实测），坏行静默丢；下游生成器会拒，故降级 |
| TLS-125 | 确认 | 低 | 否 | S | 现有可钉 | 会话内视口变更不校验、默认会话取首次出现序末位未必最近；header 无效下游会拒，故降级 |
| TLS-126 | 确认 | 低 | 否 | S | 现有可钉 | 未知 section 静默落 front/effects，bassmono/shelf/deesser 缺登记靠默认恰好对 |
| TLS-127 | 确认 | 低 | 否 | S | 现有可钉 | 生成物写死 `import '../_ui_probe.dart'` 与 --out 位置无关不警告，rel/anchor 范围未校验，写盘非原子 |
| TLS-128 | 确认 | 中 | 否 | S | 需新建 | aoci_mcp.ps1 默认写死开发机仓库/exe，efix 调用不传 -Repo，异克隆运行写错仓库且无 Test-Path |
| TLS-129 | 确认 | 中 | 否 | M | 需新建 | ReadLine 阻塞使超时形同虚设，stderr 重定向不排空可死锁，initialize 结果丢弃失败仍继续 |
| TLS-130 | 确认 | 低 | 否 | S | 需新建 | 未设 StandardInputEncoding，payload 字符串拼接，多行 pretty JSON 破坏行分隔协议 |
| TLS-131 | 确认 | 中 | 否 | S | 需新建 | 错配报告子进程 rc 不查，失败时读陈旧 escale.json 继续 --apply 批量改条目 |
| TLS-132 | 确认 | 中 | 否 | S | 需新建 | 卷头绝对路径 relative_to(ROOT) 非开发机克隆抛 ValueError 必崩，未解析行静默跳过少报 |
| TLS-133 | 确认 | 低 | 否 | S | 需新建 | LIMITS/S_LIMIT/tokens 死代码且分档与实际不一致，R 配额注释按项实际按整段，stdin 未钉 UTF-8 |
| TLS-134 | 确认 | 中 | 否 | M | 需新建 | 领批后不核对候选 ⊆ 请求 refs 盲改全部，无变化也提交，alignment 提交不查 status |
| TLS-135 | 确认 | 低 | 否 | S | 需新建 | efix_req/b/receipt/update 固定名无锁并发互覆，park 的 session 文件永不恢复/清理 |
| TLS-136 | 确认 | 低 | 否 | S | 需新建 | 哈希长度靠 assert（-O 剥除），entries/candidates 仅按序 zip 不核文件名，键缺失裸 KeyError |
| TLS-137 | 确认 | 中 | 否 | M | 无 | VirtualQueryEx 持续失败时 64KB 步进爬向 0x7FFFFFFFFFFF（约 2^31 步），七处同形态实际挂死 |
| TLS-138 | 确认 | 低 | 否 | M | 无 | Protect 精确等于 PAGE_READWRITE 才计数，GUARD/WRITECOPY/EXECUTE_RW 系统性漏报 |
| TLS-139 | 确认 | 中 | 否 | S | 无 | 进程名查询窄缓冲+size 初值 0 必失败，EnumProcesses 不查返回值固定 4096，dist 过滤写死、截断不标注 |
| TLS-140 | 确认 | 低 | 否 | S | 无 | GetProcessHeaps 无进程参数统计的是探针自身堆，GetGuiResources 失败与真 0 不可分 |
| TLS-141 | 确认 | 低 | 否 | S | 需新建 | create NULL/set_param 返回值不查，viz_read 实际帧数 got 忽略，量测结论可整体无效看不出来 |
| TLS-142 | 确认 | 中 | 否 | M | 需新建 | 仅 set -u 无 -e/pipefail，任一步失败恒打印 WALK-DONE 退出 0，期望序列只打印不比对 |
| TLS-143 | 确认 | 低 | 否 | S | 需新建 | 参数无校验/静音序列误导属实，但 rms 行本身可分辨、失败不 free 仅进程退出回收 |
| TLS-144 | 确认 | 低 | 否 | S | 需新建 | 7 件顶层 WinDLL 无守卫、部分返回值不查属实，探针工具小瑕疵 |
| TLS-145 | 确认 | 中 | 否 | S | 需新建 | /tmp 实测目录+--brand/--model 两文件同写一处、计数成功 2、报告只剩 1 条 |
| TLS-146 | 确认 | 低 | 否 | S | 需新建 | ../../ 穿越被斜杠替换中和（见证据），仅品牌恰为 `..` 逃一层+空型号 `.vdc`+保留名未拦 |
| TLS-147 | 确认 | 低 | 否 | S | 需新建 | 参数无校验属实，但 sections 0 在拟合期崩、未写空 VDC（见证据），且 rc=1 |
| TLS-148 | 确认 | 中 | 否 | S | 需新建 | parse_vdc 放行不等长/nan/inf/空段而引擎 DDCParser 全拒，WARN 仍计成功 |
| TLS-149 | 存疑 | 低 | 是 | S | 需新建 | 48k 系数逐采样率重算非复用，偏差量级未证显著（见证据实测） |
| TLS-150 | 确认 | 低 | 否 | S | 需新建 | 报告非原子覆写、旧 CSV 缺 file 列在转换后 KeyError、公式注入面均属实 |
| TLS-151 | 确认 | 低 | 否 | S | 需新建 | 源路径写死、缺失 return 后退出 0、未知参数被吞；无调用方故不升中 |
| TLS-152 | 确认 | 高 | 是 | M | 需新建 | --execute 无计数下限/原子性，空源可把 manifest 清空且 .irs/.vdc 被 gitignore 不可 git 恢复，坏包可续产 |
| TLS-153 | 确认 | 高 | 否 | M | 现有可钉 | manifest 实测 2584 条/46 组重复/86 冗余，28 组同路径不同 hash，内容静默丢失已在现行清单 |
| TLS-154 | 确认 | 中 | 否 | S | 需新建 | FLAC 恒判损坏、无 fmt 的 RIFF 编造元数据放行、奇数 chunk 填充未处理均实测 |
| TLS-155 | 确认 | 中 | 否 | M | 需新建 | .vdc 只查 >32B；car 命中 Cardioid、lg 命中 algorithm 实测 |
| TLS-156 | 确认 | 低 | 是 | S | 需新建 | core 选取 tie 序/DDC 先到 10 依赖 walk 序、build_date 写死；单机个人管线影响有限 |
| TLS-157 | 确认 | 低 | 否 | S | 需新建 | 单文件异常拖垮扫描、walk 错误被吞、symlink 口径不一致属实 |
| TLS-158 | 确认 | 中 | 否 | S | 现有可钉 | /tmp 实测 ../secret.txt 被打进 zip；manifest 为可信输入故不升高 |
| TLS-159 | 确认 | 中 | 否 | M | 现有可钉 | 磁盘实扫文件集与 manifest items 脱节、total_files≠items、.EEL 漏包、超深 milkdrop 照打包 |
| TLS-160 | 确认 | 高 | 否 | M | 现有可钉 | 非原子出包+SHA256SUMS glob 重登记陈旧 zip，陈旧 addon 还会被 packkit glob 合并且哈希背书 |
| TLS-161 | 确认 | 中 | 否 | S | 现有可钉 | manifest hash_md5/size 打包时零核对（插件 synthetic 条目反而实算） |
| TLS-162 | 确认 | 中 | 否 | S | 现有可钉 | 空 addon 出空 zip、枚举拼写静默落 full/漏 addon；异平台 .clap 双带是 LSP-3 裁定形态（见证据） |
| TLS-163 | 确认 | 中 | 否 | S | 现有可钉 | 演练只查路径存在、user_data 断言恒真、addon 不演练、assert 可被 -O 关闭 |
| TLS-164 | 确认 | 低 | 否 | S | 现有可钉 | set 序+mtime 入包不可复现、calculate_md5_bytes 死代码、docstring 体积过期 |
| TLS-165 | 确认 | 中 | 是 | M | 现有可钉 | 双包先后 replace 中途失败新旧混搭，kResourceBundleVersion +1 只靠打印 |
| TLS-166 | 确认 | 中 | 否 | S | 现有可钉 | 结构校验仅 plugins 一项，缺类别/dropped=0/无 .vdc 照常成功（下游 smoke 未接 CI） |
| TLS-167 | 确认 | 低 | 否 | S | 现有可钉 | tmp 同名残留可进 APK、全量入内存属实；可复现子陈述不成立（见证据） |
| TLS-168 | 确认 | 中 | 否 | M | 需新建 | 非原子镜像、DST symlink 写穿、unlink 竞态属实；空源全删已被守卫中和（见证据） |
| TLS-169 | 确认 | 中 | 否 | S | 需新建 | --check 不查非脚本残留/超深/大小写碰撞/symlink 漏收，镜像漂移假绿 |
| TLS-170 | 确认 | 中 | 是 | S | 现有可钉 | 仓内已无调用方、staging 无守卫、合并记录被丢弃、docstring 过期 |
| TLS-171 | 确认 | 中 | 否 | M | 需新建 | cal2vdc/clean/sync/merge 四件确无自动化覆盖（build_packages 有 3 smoke、android 有产物 smoke） |

## 分片证据节（误报/存疑/降级关键证据）

### part1

## 误报/存疑/降级关键证据

本片无误报、无存疑（28 条核心陈述均在源码中成立）。以下为降级条目的文件:行号级依据，及个别子陈述的弱化说明。

### 高 → 中（开发工具缺陷不直接放行坏产物/坏代码）

- **TLS-01**：全仓 `grep reconfigure tools/` 仅命中 `tools/bin/run_dart_tests.py:39-40`、`tools/bin/win_env_sanitize.py:72-73` 与 resource_pipeline 三脚本（只钉 stdout）；所列其余脚本均含中文且无钉，核心成立。降级理由：cp1252 下崩溃使门禁/工具变红并掩盖判定，不会让坏代码假绿溜过；GBK 控制台中文可编码，仅 ↳ 等特殊字符触发。附注：登记所列 `tools/remote/sync_artifacts.py`、`tools/resource_pipeline/sync_milkdrop_presets.py` 在当前树不存在（后者现名 `sync_milkdrop_assets.py`），jobctl.py 本身无中文——清单有两处路径过期，不影响主体结论。
- **TLS-13**：`tools/bin/run_dart_tests.py:359` `env_shape = env_shape or (classify_shape(out) == SHAPE_ENV)` 单调累积，`:362-365` 据此定性 env_failed，文案「三次均失败，且形态为 did not complete」与实际口径不符。降级理由：env_failed 退出码 2（`:397-400`），CI（`.github/workflows/ci.yml:304,331` 直接跑该脚本）非零即红，不构成假绿放行；危害是真失败被贴环境标签、人工可能 dismiss。
- **TLS-26**：`tools/bin/dart_swallow_scan.py:242` in_loop 仅 `next_token == 'continue'`；`:187-196` has_marker 搜整个 catch 体，`:198-209` marker_reason_ok 取标记后全部尾文本计长，后跟任意代码即过 8 字符；`:238` logged 为子串匹配。降级理由：绕过需作者主动写敷衍标记/异形循环，属门禁强度问题（中），非运行时崩溃/数据错（高）。
- **TLS-28**：`tools/bin/win_env_sanitize.py:145-160` size=65536 起 `ctypes.memmove(raw, ptr, size)`，仅 `except OSError` 折半；环境块无公开长度，块尾跨页时 memmove 触发访问违例直接杀进程，Python 层救不回；env 更大时 size 翻倍读得更远。降级理由：崩在构建启动路径是响亮的假红，不产出坏产物（该工具存在正是防陈旧二进制静默产出，见文件头），按统一口径评中。修法提示：逐串 `wstring_at(ptr+offset)` 读到空串为止可完全避开越界读。

### 中 → 低（影响限于进度窗 / 诊断 / 一次性报告 / 子集漏跑）

- **TLS-08**：`tools/bin/progress_ui.py:627-633` _tail 先查 closed_flag 再读文件；`done()` 路径有 `time.sleep(0.15)`（`:408`）大于 0.1s 轮询，正常 done 大概率送达，竞态主要在无 done 的 atexit 路径（`:334-373` 立即落 flag）。后果仅进度窗停在未完成/「进程已结束」，构建结论以控制台为准。
- **TLS-09**：`tools/bin/progress_ui.py:165-203` except 分支只关 fh、清字段，不删已建任务/目录。子陈述弱化：任务名仅含 pid（`:177`）的并发碰撞基本不成立——同机活进程 pid 唯一，碰撞仅剩「残留任务 + pid 复用」且 /F 覆盖；主体（残留 23:59 任务）成立。
- **TLS-10**：`tools/bin/progress_ui.py:592,622` 查看器队列无界（`queue.Queue()`），_drain（`:542-575`） `while True` 全量排空，畸形事件（如 prog.done 非数字）抛错被外层 except 吞、余批推迟 80ms。宿主侧 512 背压（`:224-230`）只护管道模式；后果限于查看器假死/取消点不动。
- **TLS-11**：未设签名属实（`tools/bin/progress_ui.py:94-114` 忽略 ProcessIdToSessionId 的 BOOL；`tools/windows/perf_regression.py:178,183-191` GetForegroundWindow/ShowWindow 等无 restype/argtypes；probe 族 OpenProcess 多处无 restype；agentd.py:72-76 同）。降级理由：Windows HANDLE/HWND 为 32 位有效值（符号扩展），int 截断在实践中不丢信息；perf 工具已给关键函数设 argtypes（`:118-125`），mc_monitor_rec 的 pa_simple_new 已设 restype=c_void_p。属卫生/防御性问题。
- **TLS-15**：`tools/bin/run_dart_tests.py:341-349` WER 仅首跑后查且无结束时间界；`:387-396` 摘要无条件打印上游归因，Linux 上 WER 恒 (0,"") 仍打印。属归因文案误导 + 最坏三 exe 各 90s 超时叠加，不改变门禁红绿。需裁定改否：纯文案/证据分级修复，无产品语义取舍。
- **TLS-17**：`tools/bin/run_dart_tests.py:93-101` ANDROID_ONLY 无 android_session_state_test.dart（文件实存，Android HAL session.state 遥测测试）；但 discover() 全量枚举包含它，CI 全量门禁照跑，仅 `--android` 快速子集漏掉。三清单条目当前均存在（已逐一核），无对账自检属维护陷阱而非现行假绿。
- **TLS-19/20/21**：gen_report 为带 `--force` 覆写保护的一次性汇报生成器（`tools/bin/gen_report.py:15-18`），不进门禁、不产发行物。硬编码 214（`:140,178,225,351,365`）与动态 len(rows) 混排、实测参数表 238 条；摘要 `:146` 与 B3 `:275` 无条件断言超界 0（range_issues 实际混含超界与缺省）；缓存 `tools/archive/_scan_cache.json` 当前不存在、`:32` 直接 json.load 裸崩；解析 `:63-71` 按行内数值顺序取 min/max，当前参数表无科学计数法/跨行形态（已核 238 行全匹配单行形态），隐患未触发。故三条均降低。

### 子陈述弱化（不影响主结论）

- **TLS-04**：几何检查子项偏弱——Dart 字段改 `external double` 时正则（abi_consistency.py:259-260）匹配不到，dart_fields 与期望不等仍判 FAIL，非静默放行。主体（元数-only、-1 跳过 B3 `:587`、optional 恒 -1 `:515`）成立。
- **TLS-06**：load_viz_mirror 拿 sys.modules 旧模块一节存疑——`tools/bin/abi_consistency.py:268-275` 插 sys.path 后 `import viz_frame`，新进程无旧模块，仅同进程先导入过同名模块时才成立；主体判据绕过（`:298-332`）成立。
- **TLS-02 附注**：实跑 `python3 tools/bin/abi_consistency.py --viz-only --bridges-only` 输出 `[PASS] 三座桥 ABI 一致：0 个导出…` rc=0；`--bogus --viz-only` 亦 rc=0 且打印 0 符号的假 PASS 行。CI 现行调用为无参全量（ci.yml:142），假绿需调用方传错参数。

## 计数

- 确认 28 / 误报 0 / 存疑 0。
- 确认中定级：高 0 / 中 12 / 低 16。
- 确认高清单：无。

### part2

## 误报/存疑/降级关键证据

### 误报

- **TLS-51**：`tools/gen_apo_param_layout.py:454-462` 用 `open(path, encoding='utf-8').read()`、`tools/gen_theme.py:157` 用 `io.open(OUT, encoding="utf-8").read()`、`tools/bin/gen_engine_map.py:75` 用 `open(MAP_PATH, "r", encoding="utf-8")`——三者均为文本模式，Python 通用换行在读入时把 CRLF/CR 归一为 LF（/tmp 实证：写入 `a\r\nb\r\n`，文本读回 `'a\nb\n'`）。生成文本为 LF，故 Windows CRLF 检出比较相等，不报假 DRIFT。登记所称「与磁盘原文直接 != 比较」忽略了文本模式换行翻译。仅当产物含孤立 CR 或生成文本本身含 CRLF 时才有差异，现行生成器写盘均钉 `newline='\n'`。
- **TLS-56**：截断为有意口径且有三处明示——`app/auradsp_app/lib/core/liveprog/eel_manual_registry.dart:188-189` 明说 UI 滑块只生成 slider1..8、引擎注册 1..64；`app/auradsp_app/lib/engine/auradsp_ffi.dart:45-46` lpParams/lpMcParams 只生成 1..8；`tools/gen_apo_param_layout.py:23-25` 注释明说 APO 侧「扩到 64」是与 gen_param_contract 口径的差异点。影响面亦不成立：`param_contract_test.dart:897-898` Part C 以 engineAllIds 做双向差集，未来 Dart 注册 param9..64 的 spec 时该 id 落入 uiOnly 与白名单不等、测试变红，强制更新 fixture，不会「发现不了」。剩余仅是 gen_param_contract 注释未登记截断理由的卫生问题。

### 降级（原定级 → 新定级）

- **TLS-31 高→中**：`tools/bin/dist_manifest.py:91-100` is_artifact 漏 `.so.4`、误收 `plugin_host_notes.txt` 实测属实；但缺 projectM 并非无拦截——`installer/packkit/linux/bundle.py:37-38` 与 `installer/packkit/paths.py:76` 的必需载荷清单含 `lib/libprojectM-4.so.4`，缺失拒包。失明的是清单/check-archive 这一层，属门禁假绿（中），非发行物必坏（高）。
- **TLS-36/37 高→中**：`patch_flutter_tester_profiler.py:140-157,196-237`（verify 不查 returncode、半打返回 0）与 `:182-194,213-216`（备份不绑版本、无备份报还原完成）均属实，但作用域是开发机本地 SDK 与 B13 量测前提，不损坏仓库/发行物，按口径中。
- **TLS-49 高→中**：哨兵漂移实测属实（fixture `param_table:1612;internal:1128;create:875` vs 实际 1614/1134/875），`param_contract_test.dart:932-937` Part D 必红；是门禁假红阻塞而非产品运行时问题，故中。修法仍为重跑生成器再生 fixture。
- **TLS-30 中→低**：全大写（`win_env_sanitize.py:178`）与 MSBUILDDISABLENODEREUSE 覆盖（`:207`）属实，但后者在代码注释与 tools/README.md:37 明示为有意行为；PATH 空段仅在重复 PATH 合并时经 split_path（`:167-168`）丢弃，单份 PATH 原样保留（/tmp 实测 `C:\a;;C:\b` 不变）。Windows 环境查找大小写不敏感，实际影响面小。
- **TLS-33 中→低**：`dist_manifest.py:255-273` --check 只比文件集与其登记用途（文件头 :9-10「校验清单与文件是否仍然一致」）一致；文件集哈希相同则产物等价，旧清单冒充不产生错误产物。真瑕疵是 git 失败时 `dirty=no`（:119，git() 失败返回空串 :73-80）与 commit/branch 记 unknown 仍写清单。
- **TLS-40 中→低**：`push_via_api.py:146,158` 只重放 AM/D，rename 实测 `--diff-filter=AM` 输出为空（/tmp git 复现，name-status 为 R100），但 `:167-168` tree sha assert 会在建 commit 前中止，不产生静默不一致的远端历史；危害是报错形态晦涩与已上传的孤儿 blob/tree 对象。合并提交在 i>1 时被 `:142` 父链 assert 拦下。静默变形仅在 -O 下（TLS-42）成立。
- **TLS-41 中→低**：`push_via_api.py:71-73` 时区转 UTC、`:37` sh() strip 丢尾换行属实，但运行时已诚实明示——`:180-183` 打印 SHA 差异、`:222` 终局行明说 SHA 不同。仅文件头 :3 与 tools/README.md:35「sha 逐字一致」文案未同步，属文档口径问题。
- **TLS-42 中→低**：assert 校验（`push_via_api.py:142,154,167`）在 python -O 下消失属实，但正常调用形态不带 -O；且 tree/blob sha 校验失效的前提是操作者显式 -O。
- **TLS-45 中→低**：`verify_dll_copies.py:69-70` set_param 不查、`:50,83,82` 裸崩点、导出表两处实 17 项打印 18/18（:158-167、:200-212）属实；属诊断工具健壮性与计数文案，不产生假绿（崩溃即非零退出）。

### 确认高（保留原定级）证据要点

- **TLS-34 高**：`fetch_via_api.py:205-229` fetch_commits 上限 10 页×100，截断后 `write_commit`（:168-202）对父未落库的提交照常 ensure_tree 并写 commit 对象（父引用指向缺失对象），`main:261-262` 无条件 update-ref。合并提交第二父链在撞到首个本地对象即 break（:221-227）时可漏收；ensure_tree/ensure_blob 对已存在对象直接 skip（:100-102,120-122），本地对象不完整时不补。结果是 ref 指向父缺失历史，仓库损坏且 merge/fsck 才暴露。
- **TLS-38 高**：`push_via_api.py:77` 分支可任意指定、内容恒取 HEAD（:84），自愈段对**当前分支** `reset --hard refs/remotes/origin/<branch>`（:218），分支不一致即把当前分支重置到他人 tip；干净检查在 :198、其后 fetch（:206-212）窗口内产生的新修改被 reset 覆盖；/tmp 实证 ignored 文件在目标提交变 tracked 时 reset --hard 直接覆盖本地 ignored 内容（rc=0）。

### 其余确认条目位置核对（摘要）

- TLS-29：`win_env_sanitize.py:243-254` 有目录/存在即原样返回且 is_batch=False，PATHEXT 展开只对无扩展名命令有效（`flutter.bat` 拼成 `flutter.bat.EXE` 等永不命中）；`:266-267` list2cmdline 不隔离无空格的 `&`/`^`，`%VAR%` 在引号内仍被 cmd 展开。
- TLS-32：`dist_manifest.py:154-176` dict 覆盖重复成员；`:211` 前缀外成员 continue；`:208-224` recorded/current 均空判 OK；`:165` 反斜杠归一后 `:204/:207` 按归一名为回读键，zip KeyError / tar extractfile 返回 None 崩；`:204` decode 非 UTF-8 未捕获（try 只包 :187-191）。
- TLS-35：`fetch_via_api.py:80-93` ssh:// 落到 OWNER_REPO_FALLBACK 且无警告；`:85` replace(".git","") 误删中段（`my.git.repo`→`my.repo` 实测）；`:215` 分支名未 quote；`:262` update-ref 无旧值 CAS。反证部分：host alias（git@alias:owner/repo）与带端口 https 实际可解析，不在影响面。
- TLS-39：`push_via_api.py:101` 分叉回退原生 fetch，与文件头存在前提（443 不通）矛盾；`:104-109` tree 相同即认交汇点，本地落后且远端已 revert 到祖先 tree 时重放会把 revert 掉的内容推回去。
- TLS-43/44：`verify_dll_copies.py:26-30,96-114,137-186` 分发目标为源码 runner 目录与 test/，不含 plugin_host_x86/auravaio_bridge；现行 `app/auradsp_app/windows/runner/CMakeLists.txt:47-80` 与 windows/CMakeLists.txt:80-115 均从真相源直拷，源码 runner 副本无消费方；tools/README.md:38 称「仅校验」。`:88-89` paths 分发前 glob；`:106,145,188` 缺宿主/桥静默跳过且 allgood 不受影响，终局 `:222` 返回 0。
- TLS-46：`patch_id_scan.py:50,88,111` 正则无尾界，/tmp 实测 evaluate(' P-1234', {'P-123'}) 返回 ('P-123','',[])；alias_of :96 全匹配失败即无别名（`B1-c,` 实测 alias=''）；:43 六扩展名；:130-131 读失败 continue。
- TLS-47：fetch/push 子进程均无 timeout（fetch_via_api.py:52,73；push_via_api.py:36,50,54）；push stderr 入 PIPE 后 CalledProcessError 未透传；自愈 fetch 失败 check_call（:209-212）在 ref 已更新后抛错致非零退出；fetch :196,253 打印远端提交标题未剥控制序列。
- TLS-48：`patch_id_scan.py:134` 逐标记 count 前缀；`dist_manifest.py:110-112` 先 stat 后 sha256、`:275` 直接 write_text 覆写。
- TLS-50：`gen_param_contract.py:150` fingerprint 仅 :265 打印，fixture 唯一新鲜度证据是 :252-256 行数哨兵；同行改默认值/range 不改行数时 Part D/F（param_contract_test.dart:930,1056）拿旧快照对账全绿。
- TLS-52：`gen_apo_param_layout.py:444`、`gen_theme.py:156`、`gen_engine_map.py:67` 均为 `'--check' in sys.argv`；`l10n_cjk_scan.py:68-76` --baseline 无条件重写。
- TLS-53：`gen_apo_param_layout.py` layout() 断言 total≤MAPPING_BYTES，gen_c/gen_dart 中 USED=total+8*24 尾段在断言外；MASK_BYTES=64（512 位）对当前数值槽 345+字符串槽 6=351 位无断言，参数再增 ~161 个先越 mask 位写入 values 区（消费端 ApoEngineHost.cpp:955,983 按 bit/8 索引 mask）。
- TLS-54：`gen_apo_param_layout.py:191` body=src[i:] 到文件尾；CUSTOM_NUMERIC（:135 白名单）无 stale 断言，EXEMPT 有（:262-263 stale 检查）。
- TLS-55：`gen_param_contract.py:65` range 正则 `-?[\d.]+f?` 不认科学计数法且无 FLOAT/INT 必须有 range 的 problem 断言（:72-73 rng=None 静默）；:107-121 loop_n 只赋值不清零、store 表达式 `[^)]+` 嵌套括号截断、:104 尾逗号空元素；:125-128 parse_create_scalar_overrides 恒 {}、:153-155 空转循环。当前表内 FLOAT/INT 全部有 range（实测 238 行无缺失），属形态触发型。

### part3

## 误报/存疑/降级关键证据

本片无整条误报、无存疑；以下为降级与子项反证/修正，逐条给文件:行号。

- **TLS-64（高→中）**：`.github/workflows/ci.yml:19-22` 触发为 push（feature/linux、dev）+ pull_request。push 时 actions/checkout 以 `-B <branch>` 建本地分支，A2 树查对推送树有效；仅 PR 时 detached HEAD 使 `tools/bin/assets_untracked_scan.py:65` 的 branches 为空、A1/A2（:84-90）真空通过。且 A3/A4/A5 仍在跑。故是「PR 路径门禁假绿」而非 CI 全程形同虚设，评中。A1 口径问题属实：:70 在每分支循环里重复执行同一 `git ls-files -- assets`。
- **TLS-74/75/76/77/78/79（高→中）**：均为开发工具/远程通道缺陷，不直接产生坏发行物：TLS-74 覆写 status（`tools/remote/agentd/agentd.py:294-298` → `_reject` :321-333）破坏状态契约但不损坏仓库；TLS-75 毒丸楔死监视器（:286 `spec.get` 非 dict 抛错、:250-252 `float(timeout)`、:208 pid 字符串）是通道停摆非产物损坏；TLS-76/77 注入面（`tools/remote/agentd/jobctl.py:107-110`、:50-70、:143-145、:196-215）的输入由操作者/agent 自供，无远程攻击者入口，属安全面收紧；TLS-78 急救脚本不可达（`tools/remote/Restore-DriverCertTrust.ps1:26`，登记误写 tools/windows/）但打包签名门仍会拒未验签 .cat，坏包溜不过；TLS-79（`tools/remote/sync_to_vm.py:76` local_base=tools/）失败时 exit 1 明示，仅 tools/README.md 一件会被误同步覆盖远端根 README。
- **TLS-80（高→低）**：`tools/windows/out_build_engine.bat:6` 目标名确不存在（`core/desktop/windows/CMakeLists.txt:499-504` 实际为 plugin_host_x86/x64），但 :7-9 如实传播 ERRORLEVEL，照文档操作是可见失败而非假绿，属工具小瑕疵。
- **TLS-85（中→低，fd 子项反证）**：`tools/remote/agentd/agentd.py:126-139` 的 out/err 为 start() 局部变量，Popen 不持有引用，函数返回后 CPython 引用计数即关闭。实测连续启动 5 个 Job，`/proc/self/fd` 数恒为 4，无泄漏。stdin 继承（:136-139 未设 stdin）与 cmd 全文落盘（:113 status、:318-319 log）属实，保留确认、降为低。
- **TLS-84（表述修正，维持中）**：agentd 有 mtime 稳定守卫（`agentd.py:276-284`，age<3.0 不拒），age 是距最后写入而非传输总时长，故「传输超约 3 秒误拒」不准确；真实窗口是传输中途停顿 >3s 时半截文件被 `_reject` 移走、scp 后续写入落进 job.json.bad。重复 submit 覆写 inbox 同名文件（`jobctl.py:110`）无提示属实。
- **TLS-83（子项修正，维持中）**：inbox 中排队的 spec 文件在监视器重启后仍在、会被重新 intake，并非「queued 判 failed 丢失」；判 failed 的只是已建 run_dir 的瞬态 queued（`agentd.py:205-216`，spawn 前窗口）。不可取消属实：排队任务无 runs 目录，`jobctl.py:188` 的 cancel scp 目标目录不存在必失败。orphaned 在两端 TERMINAL 集合内（`agentd.py:52`、`jobctl.py:33`），之后无超时/取消跟踪属实；`tools/remote/agentd/README.md:28` 状态机漏 rejected 属实。
- **TLS-62（部分缓解，维持中）**：`app/auradsp_app/lib/core/plugins/plugin_models.dart:119-127` 的 fromJson 对 is64Bit 有 errorMessage 含 '32' 的回落判定，32 位误标被部分中和；但 binaryPlatform 回落 '' 使 isForeignPlatform（:165-166）恒假、hasEditor 回落 true、fromQuickScan 回落 false 均无缓解。引擎侧四字段确有输出（`engine/plugins/driver/plugin_json.cpp:49-55`）。
- **TLS-78（既有测试反向钉住）**：`test/smoke/smoke_remote_security.py:45-66` 现把「$sig.Status -ne 'Valid' 守卫在 Import-Certificate 之前」钉为安全门。修复须改以 ExpectedThumbprint/ExpectedSubject 为信任锚（脚本 :29-30 已有）并同步改该 smoke，属安全口径取舍，故需裁定=是。
- **TLS-60（需裁定理由）**：size.hero-h 与 typography 字体族是「应入产物」还是「显式豁免」属产品/架构取舍；`app/auradsp_app/lib/features/effects/post_card.dart:73` 的手写 156.0 与 JSON 156px 并存，漂移已实际发生。hex_color（`tools/gen_theme.py:66-70`）8 位输入产出 0xFF+8 位、curve_expr（:73-77）不查参数个数属纯缺陷部分。
- **TLS-57（实测）**：导入 parse_param_table 对现行 `engine/engine_param_table.h` 实测 comp.freq1→min='1'/max='0'（真值 20/20000，:1325）、dyneq.b1.attack→'1.'/'1'（:1420）、post.gain.c0..c7→min=max=序号（:1549 起）；parse_klat 返回 []，因 `engine/engine_internal.h:490-508` LatencyItem 为 {tier,frames,ms} 三元组而正则（`tools/bin/scan_engine_strings.py:86`）只认两元组。缓存落点为 tools/archive/_scan_cache.json（:9,193），json.dump 未钉 encoding/newline 且文件不关闭属实。
- **TLS-67（实测）**：本机实跑 `check_doc_links.py` 得 checked 862 / missing 164，与登记（861/164）基本一致，前两条真断链为 source/RootlessJamesDSP，其余以 file:/// 机器绝对路径为主。READFAIL 只打印不计入（:83-85,98）属实。

### part4

## 误报/存疑/降级关键证据

本片无整条误报、无存疑；以下为降级条目与局部指控被反证之处（文件:行号）：

- **TLS-88 降中→低**：投递本身 scp 查 rc（jobctl.py:50-54），缺哈希回读是完整性证据弱而非静默损坏；重部署假失败/假 started 只误导操作者、无坏产物溜过门禁。Windows mkdir 链以 `&` 连接，ssh 退出码取末个 mkdir，runs 已存在必非零→TransportError，属实。
- **TLS-90 降中→低**：文档不一致属实（sync_artifacts.py:9-25 头注 auradsp_plugin_host.exe vs 实现 plugin_host_x64/x86:60-61；Linux 头注漏两宿主；tools/README.md:68 写 -WhatIf/-PackZip）。dist/lib 重定向（160-161）不分平台属实，但 Windows dist 为平铺布局（build_windows.ps1:564-565 直接 Copy runner），lib/ 子目录正常不存在时不触发，属潜伏而非现行错位。
- **TLS-91 降中→低**：空 PASS/坏行吞/非 dict 裸崩均属实，但这是手工调试汇总工具、非门禁；rejected 同时列 MISSING（54-58）语义可辩护（确无成功 ack），ack_without_ui 多减 param_ids（59）与头注/打印文案小不一致。
- **TLS-92 降中→低（核心指控被反证）**：驱动已 v4 属实（AsioDriverShared.h:40 VERSION 4），但 v4 为尾加 requestSeq、旧偏移不动，static_assert 钉死 peakInCh@520/peakOutCh@552（:137-140），探针下标 130/138（guest_telemetry.py:30）恰正确，读数不错位；映射 1024 字节大于结构体 592 字节（:146），非「小于块 4096」之害。残余真缺陷：不校验 magic/version（打印 version 但不判）、heartbeat 从不读（非登记所称「只读一次」）、tools/remote/README.md:30 写 Global\ 与实际 Local\（guest_telemetry.py:25）不符。
- **TLS-93 降中→低**：恒退出 0 属实（guest_file_info.py:41-48、asio_registration_probe.py:31-55、guest_reaper_state.py:15-40），但三者头注定位为人工判读探针、输出文本本身如实（NOT FOUND/ERR/候选清单），假绿只在脚本化按退出码判读时成立。peakInCh 标记（asio_registration_probe.py:51-52）搜字段名字符串，字段名不进二进制，恒 False 属实误导。
- **TLS-95 降中→低（主风险被中和）**：scp 不查 rc 属实，但 Send-ToGuest.ps1:37-42 末尾宾机哈希比对 throw 兜底，文件没落地/截断必被抓；残余为探针旧副本、guestPath 含空格/特殊字符拼 ssh 命令（35）与 Key 未 Test-Path。
- **TLS-97 降中→低**：死锁/无超时/无 finally 属实，但两件已登记为历史保留、不再新增引用（tools/remote/README.md 通道分工节），且 connect 有 10s 超时、主机密钥 RejectPolicy 守卫在位（vm_exec.py:14-35）。
- **TLS-99 降中→低**：硬编码属实，但 tools/README.md:42 已明文登记「内容仍为历史硬编码入口」；cd 失败后相对路径 test\smoke\... 大概率直接报错非零，不易假绿（run_smoke_relevant.bat:13-14 传播退出码）。
- **TLS-100 降中→低（截断指控误报）**：run_debug.ps1:36-38 New-Item -Force 仅在日志**不存在**时执行，不截断既有日志，无与 App 写日志的截断竞争。残余属实部分：已有实例仅警告仍 Start-Process（19-33，单实例聚焦不带 --debug）；App 以 FileMode.append 打开 trace（debug_trace.dart:135），旧会话不清理、多会话合并，summarize 取 rows[0] 的 session。
- **TLS-101 维持中**：调用方 perf_regression.py:365 正常路径 terminate 采样器，但 sample_stage 无 try/finally，screenshot 等异常即泄漏永久后台进程；全零行喂 gate_result 判 GPU 门禁，属门禁假绿。
- **TLS-104 局部存疑已收窄**：根级转发「throw 后 $LASTEXITCODE 陈旧变 0」未成立为主要风险——内层 throw 在 ErrorActionPreference=Stop 下终止转发脚本并以非零退出，exit 行根本不到达；确认依据收窄为 python3 Store stub 优先选择（windows/sync_artifacts.ps1:18-19，Get-Command 命中 stub 后运行失败不回落）与 windows/remote_win10.ps1:7 ssh 退出码不传播、无 -i/known_hosts。
- **TLS-108 维持高**：反证尝试失败——pack.py staging 的 complete_payload_tree 缺 ASIO/driver 确实 die（payload.py），但 build_windows.ps1:589-591 把其失败降级为警告继续；verify 模式缺 driver/ 明确 log 后 return 放行（installer/packkit/windows/modes.py:90-93，注释自认「警告后通过」）；随后 652-660 照常删旧 zip、压缩、打成功横幅。-SkipDrivers -Package 或驱动资产缺失时，无驱动/未验签 zip 以正式产物姿态产出，恰是 r52 后签名红线所防。
- **TLS-112 与 108 同链**：桥/x86 缺失警告后，runner 拷贝（565）可能带入陈旧副本或缺件，staging die 又被降级，整链无一处硬停。
- **TLS-110 反证部分成立但不足降级**：非 Skip 路径有 Invoke-Clean 退出码硬门（122-161），陈旧风险主要在 Skip 组合与 Flutter app.so（只查 exe 存在 484-488）；build-info 登记当前 HEAD（dist_manifest.py:129）与载荷实际来源脱钩属实。

### part5

## 误报/存疑/降级关键证据

无误报、无存疑。以下为降级条目与「反证尝试后仍确认」的关键判别链（文件:行号）。

### 降级：原高 → 中（3 条）

- **TLS-117（高→中）**：反证尝试——生产侧是否在启动时按 audioMode 纠正 modeCategory？查 `app/auradsp_app/lib/core/audio_modes.dart:136-155` categoryForMode：sysapo/vbcallback/voicemeeter_api 皆 `attachment`；`tools/windows/perf_regression.py:252-266` patch_config 对 sysapo 写 `pipeline`、VB 写 `attach`（attach 不是任何合法类别）。纠正路径不存在：`config.dart:227,245` rawCategory 原样入构造（migrateParadigm 只提升 ASIO 形态）；`state.dart:1869-1878` 启动归一只在 normalizedCat 为 platform 时改写类别；`session_memory.dart:202` 先按 audioMode 推导 attachment，随即 `:222-224` 被 session 里的 modeCategory 字符串覆盖回错误值。故 sysapo 实测管线链、VB 类别非法，确认。降级理由：性能回归工具测错对象属门禁假绿（中），非产品运行时崩/音频链错误，不评高。
- **TLS-118（高→中）**：`perf_regression.py:252-287` patch_config 对不存在文件 `continue` 不登记，App 运行期新建的 config/session_state 在 restore_config（:282-287）时不删；`run()` :444-446 kill_app+patch_config 在 try（:449）之前，patch 第二个文件 JSON 损坏时第一个已改写且无恢复；kill_app :140-143 taskkill 后只睡 1s 不验死，finally 里 restore 后残活进程退出写盘可覆盖恢复结果；restore 逐项无 try，一项失败后续不恢复。确认。降级理由：污染的是开发机用户配置、特定条件触发，属中档数据面问题，非发行物/产品运行时损坏。
- **TLS-128（高→中）**：`tools/probe/aoci_mcp.ps1:19-20` 默认 exe 与 Repo 写死开发机路径，`aoci_efix.py:35-38` mcp() 调用不传 -Repo/-AociExe，ps1 全程无 Test-Path。反证尝试——在 Kali/VM 上 pwsh+Windows exe 不存在会先失败、写不了错仓库；但在另一 Windows 克隆上 exe 与开发机仓库都存在时，更新确实写进开发机克隆而非当前仓库。确认。降级理由：损坏面是 AOCI 索引（仓库认知层）而非产品代码/发行物，且需异克隆 Windows 环境触发，评中。

### 降级：原中 → 低（8 条）

- **TLS-124**：/tmp 实测 `norm_rect({'x':nan,'w':-5},100x100)` 返回含 nan 与负 w，`json.dumps` 写出 `{"x": NaN}` 非法 JSON；bool 视口被当 1.0；`ui_trace_collect.py:33-48` 坏行 continue 不计数。但下游 `ui_case_gen.py:126-152` _number 拒 bool/NaN/Inf、rel_literal 拒 w/h≤0，坏 spec 在生成段被明确拒绝而非静默产出坏测试，故降级。
- **TLS-125**：`ui_trace_collect.py:51-74` 默认会话取 OrderedDict 首次出现序末位、会话内 viewport 变更不校验属实；但每步 rel 按该步自身 viewport 归一化（:137），header 无效时 `ui_case_gen.py:388-405` 缺 logicalSize 明确拒绝生成，危害限于坐标基准混杂的生成质量，降级。
- **TLS-130**：`aoci_mcp.ps1:28-40` 未设 StandardInputEncoding、:66 payload 拼接属实；但主调用方 efix 以 ensure_ascii=True 写请求（aoci_efix.py:34），中文路径日常靠转义绕行，触发面限于直调 ps1 传多行/中文 ArgsJson，降级。
- **TLS-133**：`aoci_entry_lint.py:6-13,31-32` LIMITS/S_LIMIT/tokens 全文件无引用（死代码），S_LIMIT 分档 {7:200} 与实际 :78-83（c≥4→200）不一致，R 注释「字/项」实际 :66-68 按整段长度，stdin :92 未钉编码（efix 以 encoding=utf-8 管道喂入，Windows GBK locale 下中文条目长度判读失真）。lint 只是提交前 advisory、服务端做最终判定，降级。
- **TLS-135**：`aoci_efix.py:32,91-95` 四个固定临时名无锁属实，park 文件（:48-54，pid 后缀）永不恢复/清理；但并发互覆的批次受 candidate_id/source_sha256 服务端绑定校验兜底，最坏是提交被拒而非静默写错，降级。
- **TLS-138**：五处 `Protect == PAGE_READWRITE`（mem_regions.py:81、mem_private_blocks.py:54、mem_quick.py:65、mem_block_churn.py:52、mem_block_content.py:90）漏 GUARD/WRITECOPY/EXECUTE_RW 属实；但各探针标题本就声明统计「PRIVATE RW」口径，属口径偏窄而非张冠李戴，且 mem_regions 的 PRIVATE_RW 计数算了不打印。降级。
- **TLS-140**：`mem_gui_resources.py:37-40` GetProcessHeaps(64, arr) 无进程句柄参数，按 Win32 语义只能统计调用进程自身堆，标题「PROCESS HEAPS」误导属实；:27-31 GetGuiResources 返回 0 不查 last error。单探针一行误导，降级。
- **TLS-141**：`probe_viz_cost.py:57-59,81-82` create/set_param 返回值不查、:92 got 忽略属实；但四档 fftSize（1024~8192）与 i32 类型均在引擎合法域内（engine_param_table.h:891 范围校验、auradsp_engine.h:54），且 set 在首帧前下发，现行参数不会被拒——是潜伏缺陷而非现行假结论，降级。

### 反证尝试后仍确认（关键判别点）

- **TLS-122**：autogain 一半曾疑被 ValueKey 中和——ParamAutoGainRow 确有 `ValueKey('param.<id>')`（cards_common.dart:408-409,504），但 arbmag/eq/reverb 三卡用手写 _AutoGainRow 且不传 traceId（arbmag_card.dart:623、eq_card.dart:209、reverb_card.dart:300），key 为 null、录制 id 为 `autogain.<label>`，生成器再加 `param.` 前缀（ui_case_gen.py:286）必然找不到；rawSlider 明确 key=null（effects_page.dart:368-381），/tmp 实测生成 `ValueKey('slider.Foo')` 无对应控件。确认。
- **TLS-123**：/tmp 实测 repeat=3 的 step 生成代码只含 1 次 tapControl（ui_case_gen.py:309-345 只写注释「合并为一次操作」），开关开-关-开被压成开；collect 合并判据（ui_trace_collect.py:164-187）只看 last_id 与 anchor，无时间间隔、中间隔着被跳过事件仍合并；gen 对 kind 非 drag 一律 tap（实测 kind=swipe 产 tapControl）。确认。
- **TLS-131/132 联动**：aoci_efix.py:115-119 子进程 rc 不查、直接读 escale.json，且 .tmp/aoci 未先 mkdir（report 写文件 :76-79 亦不建父目录，首跑即崩→读陈旧文件或 FileNotFound）；aoci_e_scale_report.py:46 `Path(cur_dir).relative_to(ROOT)` 在卷头为开发机绝对路径、当前 ROOT 不同时抛 ValueError，131 的陈旧读路径因此是常态触发而非假设。两条确认。
- **TLS-134**：aoci_efix.py:136-153 refs 只发 7 条 picks，但 entries 对返回的全部 cands 盲改、无 `cands ⊆ refs` 核对；exp 与现 E 位相同时 new==old 仍走 lint+submit（指纹漂移）；alignment 分支 :81-82 _submit(quiet=True) 返回值丢弃不查 status。确认。
- **TLS-137**：七处同形态（mem_regions.py:66-72、mem_private_blocks.py:48-51、mem_quick.py:59-62、mem_mapped_all.py:46-49、mem_block_churn.py:46-49、mem_block_content.py:84-87、find_file_holders.py:50-53）：失败步进 0x10000、上限 0x7FFFFFFFFFFF，目标进程中途退出后每次查询恒失败，需约 2^31 步才到顶，实际挂死；mem_regions:92 与 mem_private_blocks:61 的 RegionSize==0 break 在失败分支 continue 之后不可达。确认。
- **TLS-139**：find_file_holders.py:64-67 `create_string_buffer(512)`（窄字符）传给 QueryFullProcessImageNameW 且 q 初值 0——API 要求 *lpdwSize 入参为缓冲字符数，0 必失败，进程名恒空；:29-35 EnumProcesses 返回值不查，need 超缓冲时 range(need//4) 越过 4096 触发 ctypes IndexError、失败时 need=0 静默无结果；:60 写死 `'dist' in nm`、:68 `[:5]` 截断不标注。确认。
- **TLS-142**：run_mc_walk.sh:24 仅 `set -u`，pw-play（:47）/wait（:48）失败后仍 echo 期望序列与 WALK-DONE，脚本退出码为末条 echo 的 0；期望序列（:49）只打印不与 mc_monitor_rec 输出比对；自测模式 :36-38 无条件卸载同名 auradsp_gate8 模块、无 trap 清理。7.1 走带验证假绿确认。
- **TLS-115/116**：build_windows.ps1 全文 Test-Path 仅用于产物/目录判定，关键脚本调用点（:143 EnvSanitizer、:457 sync_milkdrop_assets、:588 pack.py、:610 projectm.py、:623 dist_manifest、:635 build_packages）均无路径断言，python 仅 Get-Command 存在性检查（:586,607,622,644）不验 Store stub；:36 `$Force=$true`、:254-266 按名强杀 auradsp_app 后睡 600ms 即宣布锁释放、:111-115 mspdbsrv 按存活时长全机清理。两条确认，116 的默认强杀行为面需裁定。
- **TLS-119/120/121**：perf_regression.py:415-431 产物缺失 return 2 在 --build 分支之前；:456-490 点击序列无落点断言、ensure_window_size 返回值被丢弃（:456）、粉噪启动无确认；sample_stage :306-412 gpu_proc terminate 在采样循环之后无 finally，gate_result :398-412 对缺失 GPU 值 notes 后 continue 保持 ok=True，seconds≤0 或进程秒退时 use 为空 :372 除零。三条确认。
- **TLS-126/127**：ui_case_gen.py:66-86 CARD_CATEGORY 缺 bassmono/shelf/deesser，category_of 查不到返回 None 后 :264,415 静默落 front（现行三者恰在 front：effects_page.dart:118-119 别名复用 bass_shaping、deesser 在 gate 卡内），page_of :191-193 默认 effects；HEADER :45 写死相对 import 与 --out 位置无关，rel x/y 与 anchor 无范围校验（:196-220），:468 write_text 直覆非原子。两条确认。
- **TLS-129**：aoci_mcp.ps1:49-59 deadline 只在 ReadLine 返回后检查，服务端不回包即无限阻塞（TimeoutSec 形同虚设）；:33 RedirectStandardError 后全程不读，stderr 写满管道死锁；:63 initialize 结果 [void] 丢弃；:76 Kill 后不 WaitForExit。确认。
- **TLS-136**：aoci_build_update.py:37-38 assert 校验哈希长度（-O 剥除）、:36 zip 按序配对不核 cand path 与 entry 名（文件头 :8 把顺序一致写成调用方义务，手工直调错位即张冠李戴且服务端 candidate 绑定是唯一兜底）、:27,33 键缺失裸 KeyError、:45 输出父目录不建。确认（低）。

### part6

## 误报/存疑/降级关键证据

- **TLS-143（部分夸大）**：`mc_monitor_rec.py:87-91` 每秒行打印 rms 数组，全静音为一串 0、与 FL 真信号（rms[0]>0）可区分，误导主要在末行 walk sequence 全 0；`seconds<=0` 空序列返回 0（:69,91-93）、argv 缺失/非整数裸崩（:43-44）、read 失败 return 1 不 free（:76-78，进程随即退出）、RMS 3 位小数（:87）属实。
- **TLS-144**：`mem_*.py` 7 件均顶层 `ctypes.WinDLL`（如 mem_quick.py:8-9），Linux 上 AttributeError；但多处 VirtualQuery 已查 `if not r`（如 mem_regions.py:68），「打印全零冒充」主要在 GetGuiResources 等（mem_gui_resources.py:27-30）；mem_quick.py:6 `import os` 死导入（全文 os. 0 处）。
- **TLS-146（主陈述被反证，降级低）**：品牌/型号经 `re.sub(r'[\\/:*?"<>|\t\r\n]'," ",…)`（cal2vdc.py:402-403，guess_names :376 同），/tmp 实测 `--brand ../../evil` 落到 `ddc/.. .. evil/X.vdc` 未穿越；残余：品牌恰为 `..` 时 safe_b=`..`，dst_dir=outdir/ddc/.. 逃一层；`--model ' '` 实测生成 `ddc/B/.vdc`；CON/尾随点/超长名在 Windows 仅 open 失败计 FAIL，不写出界。
- **TLS-147（半成品陈述被反证，降级低）**：/tmp 实测 `--sections 0` 在 fit_peaks 的 least_squares（cal2vdc.py:264）抛 zero-size、convert_one 尚未写盘，输出目录无文件，main 计 FAIL 返回 1；负 sections 在 geomspace（:253）崩。残余仅参数无前置校验、报错晦涩、--smooth 负值静默当 0（:390）、超大 sections/max-gain 无上限。
- **TLS-148（5 倍数子陈述不实）**：parse_vdc 已查 %5（cal2vdc.py:300-301）；但 /tmp 实测不等长（44k 1 节/48k 2 节）、nan/inf、空段均被 parse_vdc 放行，而引擎 `engine/legacy/jdsp/Effects/vdc.c:111-152` DDCParser 对两节不等长/非 5 倍数/空/非有限（get_doubleVDC isfinite）整份拒绝。WARN 仍成功：convert_one :414-424 只拼 check 字符串照常返回 row，main 计 ok。
- **TLS-149（存疑）**：build_vdc_text（cal2vdc.py:269-280）对 TARGET_RATES 逐采样率以同一 (gain,fc,q) 重算 peaking 系数，48k 并非复用 44.1k 系数；拟合/回读校验只在 44.1k（:398-399,411-413）属实。/tmp 合成曲线实测两采样率响应差 ≤10kHz 最大 0.11dB、16kHz 0.40dB、20kHz 0.81dB（双线性翘曲固有量级）；assets 内无 .vdc 可测真实库偏差。缺：真实校准曲线在 48k 的偏差量级与可接受阈值裁定，故存疑不确认中。
- **TLS-151（降级低）**：SOURCE_IMPULSE_DIR 写死（clean_and_organize.py:29）、缺失 print 后 return（:240-242）、`__main__` 只认 --execute 其余参数全吞且退出 0（:507-509）属实；全仓 grep 无自动化调用方，假绿不传导门禁。
- **TLS-152**：--execute 落盘段 clean_and_organize.py:398-498 无计数下限（liveprog_found=0 仅打印 :462）、copy2 原地覆盖、manifest 直接覆写（:492-494）、无陈旧清理、手工条目重跑全抹（.ai/memory/2026-10-12.md:455 亦载 manifest 手工追加刻意不重跑）；.gitignore:83-84 忽略 /assets/**/*.irs|vdc，覆盖后 git 不可恢复二进制资产。源缺失有守卫（:240）但源存在而空/残缺无守卫。
- **TLS-153**：本机实测 assets/manifest.json 2584 条，relative_path 与 id 均唯一 2498、46 组重复、86 条冗余；其中 28 组同路径 hash_md5 不同（如 DTS Headphone-X - 7.1ch.irs 两条 size 7244/193148），18 组同 hash。成因：id/relative_path 只由 clean_name 派生（clean_and_organize.py:335-336,379-381），liveprog 按文件名派生（:450-451）同名不同目录内容撞车；落盘后写覆盖（:420-435）。
- **TLS-154**：/tmp 实测 fLaC 头文件 inspect_wav_header 返回 None（恒判损坏，clean_and_organize.py:101-143 只认 RIFF/WAVE）；无 fmt chunk 的 RIFF 返回 valid 且 channels/rate/bits 为编造默认 2/44100/16；fmt 前奇数字节 chunk 未跳 pad 字节致 fmt 找不到仍 valid。
- **TLS-155**：.vdc 入选仅 size>32（clean_and_organize.py:280-286）；/tmp 实测 classify_ir('Cardioid Mic')=03_acoustic_spaces（car 子串，:64）、extract_brand_for_ddc 对 algorithm 路径返回 LG（:216-225 裸子串）。
- **TLS-156（降级低）**：IR core 按 score 排序 tie 时保持 ir_groups 插入序即 os.walk 序（:340-352），DDC core 为品牌内先到 10 个（:377，brand_counts 随 ddc_groups 遍历序）；build_date 写死 2026-10-11（:473）且 manifest 无资源版本号，与 resources-v{version} 版本线脱钩属实。
- **TLS-158**：/tmp 实测 build_zip({'../secret.txt'}, assets) 把 assets 外文件以 arcname `../secret.txt` 打入 zip（build_packages.py:72-105 无 resolve 校验；绝对路径时 root/rel 直接指向绝对处）；重复 arcname 被 set 中和、大小写互覆在 Windows 解压侧发生。manifest 为本机可信输入，故中不升。
- **TLS-159**：core/full 文件集含 liveprog/milkdrop/plugins 磁盘实扫（build_packages.py:196-214）而包内 items 仅 manifest 条目+plugin_items（:228,239），total_files=len(路径集) 与 items 数必不一致（叠加 TLS-153 重复条目）；liveprog 扫描 `f.endswith(".eel")` 大小写敏感（:199）漏 .EEL，milkdrop 任意深度照收（:208-214）与选择器 ≤2 级口径脱节。
- **TLS-160（缺文件子陈述已被 LSP-4 中和）**：build_zip 写前全量预检缺失抛 PackagingError（build_packages.py:72-82），「写循环缺文件静默跳过」不成立；但先 unlink 旧包再原地写（:83-95）非原子、SHA256SUMS 以 `DIST_DIR.glob("auradsp-*.zip")` 收集（:359-366）陈旧 zip 被新鲜哈希重登记属实，且 packkit addons 档 glob auradsp-addon-*.zip 合并（installer/packkit/resources.py resource_pack_paths）使陈旧 addon 能带背书哈希进交付。
- **TLS-162（异平台子陈述为裁定形态）**：core/full 双带 win+linux .clap 是 LSP-3 owner 裁定（build_packages.py:241-248 注释、独立分平台包另出），合并侧 packkit 按平台过滤异平台份（resources.py _is_foreign_platform_clap），不算缺陷；空 addon 出空 zip（/tmp 实测 build_zip(set()) 产 0 条目 zip，:269-272 三 addon 无下限）、tier/type/category 拼写错误静默（:185-195，full 无条件收全部）属实。
- **TLS-165/166**：build_android_assets.py:134-161 先 derive core replace、再 normalize ddc，中途失败混搭；版本戳仅 print 提醒（:157-158），kResourceBundleVersion 在 resource_unpacker.dart:27。结构校验仅 plugins 非空（:89-93），dropped=0/缺类别/无 .vdc 不拦；下游 smoke_android_resource_pack 查必备类别但 grep .github/workflows 无接线。manifest 剔除按 relative_path 精确匹配（:76-78），反斜杠写法条目残留、重复条目原样保留。
- **TLS-167（可复现子陈述不成立）**：固定时间戳+external_attr（build_android_assets.py:43,98-104），同一输入字节确定，docstring 承诺成立；仅条目序随源包。tmp 为 dst.with_suffix(".tmp") 同名（:96,117），崩溃残留在 android assets 目录会被 AGP 打进 APK；kept/entries 全量 bytes 入内存（:58,111）属实。
- **TLS-168（空源子陈述被中和）**：sync_milkdrop_assets.py:51-53 源为空/不存在直接 return 1，不会全删目标；非原子逐文件 copy2 后删 removed（:77-88）、collect 后外部删除使 unlink 崩（:84）、DST 文件 symlink 时 copy2 写穿目标、目录 symlink rglob 漏收（:30-40）属实。唯一接线 build_windows.ps1:457。
- **TLS-169**：collect 只收 .milk/.milkdrop（sync_milkdrop_assets.py:30-40），DST 非脚本残留不进 dst 集故 --check 不报；超深目录两侧同收同绿；大小写碰撞 dict 键大小写敏感无 casefold 检测；源目录 symlink 漏收时 src/dst 同缺亦绿。
- **TLS-170**：merge_resources.py 全仓 grep 无调用方（installer/linux/pack.sh 已改 packkit 进程内 apply_resources，installer/packkit/linux/bundle.py:76）；--staging 无守卫，apply_resources 对 full/light rmtree resources 下五子目录、none rmtree 整个 resources（installer/packkit/resources.py _clear_tier_content/apply_resources）；不传 platform 异平台 .clap 全保留；返回值 records 被丢弃（merge_resources.py:44）；docstring 称 pack.sh 经本脚本已过期。
- **TLS-171**：grep 实证 build_packages 有 smoke_lsp4/lsp125/lsp68 三件、build_android 有 smoke_android_resource_pack（查产物非脚本逻辑）；cal2vdc/clean_and_organize/sync_milkdrop_assets/merge_resources 无任何测试引用。

