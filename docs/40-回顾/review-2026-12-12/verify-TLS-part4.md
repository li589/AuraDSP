# TLS-86..114 对抗式复查（阶段二）

口径：先假设误报、找反证（调用方/守卫/既有测试/下游硬门）；反证不成立才确认。定级按用户影响统一口径，开发工具缺陷除非能让坏产物/坏代码溜过门禁或损坏仓库不评高。登记后无新提交修复本片（HEAD 1df27390 即登记提交本身）。

| ID | 结论 | 新定级 | 需裁定 | 工作量 | 测试接缝 | 一句理由 |
|---|---|---|---|---|---|---|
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
