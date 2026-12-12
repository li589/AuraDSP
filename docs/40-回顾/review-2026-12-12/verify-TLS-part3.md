# TLS-57 ~ TLS-85 对抗式复查（阶段二）

- 范围：TLS-57 至 TLS-85（含）共 29 条。仓库 `feature/linux` @ `1df27390`（登记基线 `f40a7451` 之上仅审查登记提交，无修复提交）。
- 方法：逐条假设误报，打开所引源码与调用方/守卫/既有测试找反证；关键处在 /tmp 语义下以只读导入实测（scan_engine_strings 解析、agentd Job fd 计数、check_doc_links 实跑、sync_to_vm 清单比对）。未改仓库文件，未用 AOCI。
- 定级口径：按任务统一口径（用户影响）。开发工具缺陷除非能让坏产物/坏代码溜过门禁或损坏仓库，一般不评高——本片原「高」8 条因此大面积降级（见证据节）。
- 计数：确认 29（高 0 / 中 21 / 低 8）；误报 0；存疑 0。确认高清单：无。

| ID | 结论 | 新定级 | 需裁定 | 工作量 | 测试接缝 | 一句理由 |
|---|---|---|---|---|---|---|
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
