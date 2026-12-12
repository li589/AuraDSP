# TLS 阶段二逐项复查（part5：TLS-115 ~ TLS-142）

- 范围：`feature/linux` @ `1df27390`（登记后仅审查登记提交，`git diff f40a7451..HEAD -- tools/` 为空，无条目被新提交修复）。只读复查，未改仓库文件；最小复现在 /tmp 跑（uitest 三项）。
- 口径：对抗式——先假设误报找反证（调用方/守卫/既有测试/生产口径纠正），反证不成立才确认。重定级按用户影响：开发工具缺陷除非能让坏产物/坏代码溜过门禁或损坏仓库，一般不评高。
- 结果：**确认 28（高 0 / 中 15 / 低 13），误报 0，存疑 0**。原高 3 条（TLS-117/118/128）全部降中，理由见文末。

| ID | 结论 | 新定级 | 需裁定 | 工作量 | 测试接缝 | 一句理由 |
|---|---|---|---|---|---|---|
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
