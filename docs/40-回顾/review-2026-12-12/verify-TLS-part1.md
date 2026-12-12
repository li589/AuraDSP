# TLS-01～TLS-28 对抗式复查（阶段二）

- 范围：`~/workspace/review-2026-12-12/TLS.md` 的 TLS-01 到 TLS-28（含）。
- 基线：仓库 `feature/linux` @ `1df27390`；登记基线 `f40a7451` 之后仅有审查登记提交，`tools/` 无修复提交，故无「已被新提交修复」项。
- 方法：逐条先假设误报，打开所引源码与调用方/守卫/既有测试找反证；高/中条目逐条核源码，低条目逐条核位置与陈述。双 `--only` 假绿已实跑复现（见降级证据 TLS-02 附注）。
- 定级口径：按任务统一口径（用户影响）。开发工具缺陷除非能让坏产物/坏代码溜过门禁或损坏仓库，一般不评高——多条原「高」因此降中，多条原「中」因影响限于进度窗/一次性报告/诊断文案降低。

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
| TLS-23 | 确认 | 低 | 否 | S | 需新建 | 错误串分类子串匹配（"ir" 命中 first/direct 等），Markdown 内容未转义含 \|/反引号即破表。 |
| TLS-24 | 确认 | 低 | 否 | S | 需新建 | 顶层执行无 main 守卫、未知参数忽略、非原子覆写中途崩溃毁旧报告。 |
| TLS-25 | 确认 | 低 | 否 | S | 现有可钉 | 环境开关三套真值口径不一致，--serve-file 缺参裸 IndexError，--demo 被禁用时空跑 12s 仍退出 0，keep_open 事后勾选无效。 |
| TLS-26 | 确认 | 中 | 否 | M | 现有可钉 | in_loop 只看 catch 后下一 token 是否 continue（隐式下一轮/finally 不要求 swallowThrottled），marker 搜整个 catch 体使敷衍理由可过 R4，xswallow( 也算留痕；门禁可形式合规绕过，由高降中。 |
| TLS-27 | 确认 | 中 | 否 | S | 现有可钉 | 剥离器不支持 Dart 嵌套块注释（首个 */ 即结束）可误报，扫描目录缺失时空集判通过假绿。 |
| TLS-28 | 确认 | 中 | 否 | S | 现有可钉 | 定长 memmove(65536) 读环境块不以实际块长为界，注释称「越界折半」但只捕 OSError、访问违例救不回；崩溃是构建假红而非坏产物放行，故由高降中。 |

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
