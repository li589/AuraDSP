# 需裁定复核 TLS+TST（2026-12-18，HEAD 62c4c6f7）

范围：TLS 29（原 30 减 12-16 已裁定 TLS-108）+ TST1 11 + TST2 4 = 44 条。
计数：已修 4 / 部分修 8 / 仍在 31 / 已失效 1。

# TLS 需裁定条目复核（A 组 13 条）— 2026-12-18

- 仓库 HEAD：`62c4c6f7`；对照基线：`docs/40-回顾/review-2026-12-12/TLS.md` + `verify-TLS.md`（定级以 verify 复查后为准，括号内为登记原级）。
- 方法：先 `git log --since=2026-12-12` 查相关文件动向，再读当前代码逐条核对。12-12 tools 治理把文件从 `tools/bin/` 拆到 `tools/gates|build|gen/`（a738c1ce/bb80ed4f，纯搬迁），下文路径均为现址。
- 结论分布：已修 0 / 部分修 2 / 仍在 10 / 已失效 1。

## TLS-04 [中] ABI 门禁只比元数不比类型，optional 桥符号元数未比，typedef 未命中静默跳过

- **结论：仍在**
- 证据：`tools/gates/abi_consistency.py:525-527` `_arity` 只数参数个数；`:585` typedef 未命中记 `arity_of.get(ctype, -1)`，`:590` 帮助函数形式 optional 恒记 -1，`:672` B3 仅 `dart_ar >= 0` 时比对——-1 路径静默跳过；optional 符号段（`:676-677` 注释）明示不再单查元数；几何检查 `:284` 仍只抓 `external int`。12-12 后该文件仅搬迁，无逻辑提交。
- 裁定点：类型级比对强度（标量类别粗比对与否）、-1 路径改显式报告还是维持跳过。

## TLS-13 [中，原登记高] run_dart_tests 任一轮 DNC 即全文件定性环境失败

- **结论：仍在**
- 证据：`tools/gates/run_dart_tests.py:441` `env_shape = env_shape or (classify_shape(out) == SHAPE_ENV)` 单调 OR 累积未改；`:443-447` 据此定性 `env_failed`（退出码 2），文案 `:444`「三次均失败，且形态为 did not complete」与实际口径（任一轮 DNC）仍不符。12-17 的 ca2adb45 只改 Flutter 解析（钉版优先），未动定性逻辑。
- 裁定点：全轮 DNC 还是多数轮次才算环境失败；任一轮明确断言失败是否直接按真失败定性。

## TLS-18 [低] run_dart_tests 退出码 2 三义混用，摘要计数不对账，超时参数无校验

- **结论：仍在**
- 证据：`tools/gates/run_dart_tests.py` 退出码 2 仍四处混用——`:379` 无匹配文件、`:409` 过滤后零执行、`:412` 无 flutter、`:484` 仅环境性失败；摘要 `:454-459` EXECUTED 含 env_failed 但分项不打印 ENV 计数，分项和与 EXECUTED 对不上；`--timeout`/`--wall-timeout`（`:362-367`）仍无范围校验（负数/0 直达 run_one）。
- 裁定点：退出码分开编码的语义契约（调用方 CI/脚本如何区分处置）。

## TLS-19 [低，原登记中] gen_report 硬编码旧叙事与动态数据混排，摘要无条件断言超界 0

- **结论：已失效**
- 证据：脚本已退役归档——c3d38cbd（2026-12-12）「P1-b 归档 5 个无调用方脚本」将其 100% 原样移入 `tools/archive/tools-retired-2026-12/gen_report.py`；`tools/registry.json` 与 `tools/README.md` 均无 gen_report 登记，仓内无调用方。硬编码 214/超界 0 文案仍在归档件内（如该文件 `:148`、`:154`），但已无现行入口，不再产出看似现行的报告。
- 裁定点：无（若将来复活该脚本，需先按原建议动态化或标注历史快照）。

## TLS-30 [低，原登记中] win_env_sanitize 无条件改写全部变量名大写、PATH 丢空段、无条件覆盖 MSBUILDDISABLENODEREUSE=1

- **结论：仍在**
- 证据：`tools/build/win_env_sanitize.py:176` `key = name.upper()` 全变量名强制大写；`:165-166` `split_path` 丢空段（重复 PATH 合并时生效，单份原样保留，与 verify 口径一致）；`:205` `env["MSBUILDDISABLENODEREUSE"] = "1"` 无条件覆盖。12-12 后仅搬迁。verify 已确认大写与 MSBUILD 覆盖为文档明示的有意行为，影响面小。
- 裁定点：是否维持现行有意口径并销项，或改为保留原名大小写/仅未设置时填默认值。

## TLS-32 [中] dist_manifest 归档校验可被重复成员覆盖、前缀外产物忽略、空清单判 OK

- **结论：仍在**
- 证据：`tools/gates/dist_manifest.py:203`（zip）/`:214`（tar）成员以 dict 收纳，重复成员后写覆盖先写；`:248-250` 前缀外成员 `continue` 忽略不报；`:246-254` recorded 与 current 均空时相等判 OK（空清单归档假绿）；`:242`/`:245` 清单 `decode("utf-8")` 非 UTF-8 未捕获、反斜杠归一后按归一名为回读键的崩溃路径仍在。12-17 的 91a50896 只加归档类型魔数嗅探，未动上述校验。
- 裁定点：归档结构口径——重复/前缀外/空清单是否一律判失败。

## TLS-33 [低，原登记中] dist_manifest --check 不校验 version/commit/branch/platform，git 失败记 dirty=no

- **结论：仍在**
- 证据：`tools/gates/dist_manifest.py:294-310` `--check` 仍只比文件集/哈希，不核清单登记的 version/commit/branch/platform；`:133` `dirty = "yes" if git("status", "--porcelain") else "no"`，git 失败（`git()` 返回空串，`:82-90`）仍记 dirty=no，commit/branch 记 unknown（`:143-145`）照常写清单。verify 口径：文件集一致性是其登记用途，真瑕疵为 git 失败误记。
- 裁定点：校验强度——是否加四字段对账、git 失败是否拒绝写清单。

## TLS-37 [中，原登记高] patch_flutter_tester_profiler 备份不绑定 SDK 版本，--restore 可把旧源码覆盖回新 SDK

- **结论：仍在**
- 证据：`tools/build/patch_flutter_tester_profiler.py` 备份仍为裸 `.auradsp-bak` 副本（`:238-241` 写入、`:208-212` 还原），不记录 SDK 版本/哈希，restore 前不校验；无备份时 restore 循环无动作仍打印「还原完成」返回 0（`:205-219`）；版本只打印不判定——`:196` 取 ver、`:202` --status 直接返回，全文无与 3.50.3/3.48 的比较，退役检测未实现（仅 `:41`、`:70`、`:270` 文案提示）；--status 仍先经 `sdk_version()`（`:95-103`）跑 flutter.bat，可能触发快照重建。12-12 后仅搬迁。A5 已升 3.50.3，退役时点已到。
- 裁定点：直接退役该补丁脚本，还是保留并补版本绑定/退役检测/--status 纯只读。

## TLS-38 [高] push_via_api 不校验显式分支与当前 HEAD 关系，reset --hard 可覆盖 fetch 期间的新修改

- **结论：部分修**
- 已修：fdfab7bb（2026-12-12）「TLS-38 免裁定修复」——`tools/build/push_via_api.py:87-99` `guard_branch` 强制目标分支等于当前检出分支（`:111-115` 不符中止返回 2）；`:102-104` `self_heal_allowed` 在自愈前复核分支未变且工作区干净（`:283-287` 不满足跳过 reset）；有单测 `tools/tests/test_push_via_api.py:22-48` 钉住两函数。
- 剩余：干净复核在 fetch **之前**（`:283-285` 查 porcelain → `:293` fetch/API 拉取 → `:305` `reset --hard`，reset 前不再复查），长 fetch 窗口内新产生的未提交修改仍可被覆盖；porcelain 默认不含 ignored 文件，ignored→tracked 冲突仍无预检，reset 可直接覆盖本地 ignored 内容。
- 裁定点：是否把复核移到 fetch 后、reset 前最后一刻，并加 ignored→tracked 预检（属数据损失面，建议优先）。

## TLS-41 [低，原登记中] push_via_api 声称 sha 逐字一致实则时区转 UTC、消息 strip 丢尾换行

- **结论：部分修**
- 已修部分：运行时口径诚实——`:251-254` 打印 SHA 差异、`:309` 终局行明说「树/内容逐字一致；SHA 因 GitHub 归一化 message 尾部换行而不同」；`tools/README.md`/`tools/registry.json:250-254` 已无「sha 逐字一致」说法（registry 描述为中性「组装 blob/tree/commit」）。
- 剩余：文件头 `:3` 仍称「单提交，sha 逐字一致」，`:11` 称时区换算成提交自身时区，与实现矛盾——`ident()` 仍转 UTC（`:78`）；`sh()` 仍 `.strip()`（`:44`），`msg = raw.split(...)`（`:243`）拿到的消息尾换行已被 strip 丢掉，`:241-242`「保留尾部换行」注释与实际不符。保真（原始时区+消息字节）未做。
- 裁定点：保真还是改口径——若改口径，只剩文件头两处文案待同步。

## TLS-43 [中] verify_dll_copies 把二进制写进源码 runner 目录，与现行布局脱节

- **结论：仍在**
- 证据：`tools/build/verify_dll_copies.py:38-43` 分发目标仍含源码树 `app/auradsp_app/windows/runner/`（引擎 `:115`、plugin_host_x64 `:130-132`、VB 桥 `:172-181`、ASIO 桥 `:217-226` 均 copyfile 写入）；只分发 plugin_host_x64，不含 plugin_host_x86 与 auravaio_bridge（现行 CMake 两者都直拷：`app/auradsp_app/windows/runner/CMakeLists.txt:58,70`）；`tools/registry.json:83-86` 描述「DLL 三处同哈希单向校验」与实现（实际写文件、且不比哈希）仍矛盾。仅测试副本路径随 7ddc2fb1 更新为 `test/binaries/windows/`，本质未变。
- 裁定点：退役分发职责只留校验，还是对齐现行 staging/安装布局与完整载荷清单。

## TLS-60 [中] gen_theme 静默丢弃未登记令牌，颜色/曲线值不校验

- **结论：仍在**
- 证据：`tools/gen/gen_theme.py` 仍由硬编码键表驱动（`SIZE_KEYS` `:48-54` 无 hero-h、`TYPE_KEYS` `:61-62` 只取 typography.scale），`build()` 无 JSON 全键与登记表差集断言；JSON `size.hero-h: 156px`（`app/auradsp_app/design/tokens/aura.tokens.json:242-243`）与 typography 字体族（display/body/mono）仍不入产物，UI 手写 `height: 156.0`（`app/auradsp_app/lib/features/effects/post_card.dart:73`）与之并存；`hex_color`（`:74-78`）不校验长度/字符，8 位输入产出 `0xFF`+8 位；`curve_expr`（`:81-92`）不校验 cubic-bezier 参数个数。12-14 的 3f54ff26 只改 material 导入。
- 裁定点：hero-h/字体族令牌应入产物还是显式豁免；差集断言与 hex/curve 入口校验是否随裁定一并落地。

## TLS-67 [中] check_doc_links 机器绝对路径淹没真实断链，读失败仍判绿

- **结论：仍在**
- 证据：`tools/gates/check_doc_links.py:71-77` file:/// 绝对路径仍按本地路径计入 missing 与相对断链混排；本机实跑（2026-12-18）`checked 981 / missing 164`，其中 162 条为 file:/// 机器绝对路径、真相对断链仍为 2 条 source/RootlessJamesDSP，与登记时基本一致；READFAIL 只打印不计入（`:91-93`，`:106` 只看 missing），UnicodeDecodeError 不在捕获内（只捕 OSError）；EXTRA 文件不存在静默跳过（`:45-47`）；只剔 fenced 代码块（`:55-64`），行内代码段示例链接不剔除。
- 裁定点：file:// 链接判红口径（单列警告/仓库相对化/维持判红）；READFAIL 与 EXTRA 缺失是否计入失败。

## 计数

| 结论 | 条数 | 编号 |
|---|---|---|
| 已修 | 0 | — |
| 部分修 | 2 | TLS-38（高）、TLS-41（低） |
| 仍在 | 10 | TLS-04、13、18、30、32、33、37、43、60、67 |
| 已失效 | 1 | TLS-19 |
| 合计 | 13 | |

仍在条目中无高 severity（唯一高 severity 为 TLS-38，状态为部分修，残余为 fetch 窗口竞态与 ignored→tracked 未预检）。

# TLS 需裁定条目复核（B 组 16 条）— 2026-12-18

- 仓库：`~/workspace/AuraDSP`，HEAD `62c4c6f7`（只读复核，未改代码）
- 依据：`docs/40-回顾/review-2026-12-12/TLS.md` 对应小节、`verify-TLS.md` 表格行与证据节，对照当前代码
- severity 取 verify-TLS.md 复查后口径。注：tools 目录已重组，多条登记路径已迁移，下文证据用当前路径。

## 逐条结论

### TLS-69 [中] l10n_cjk 守卫范围不一致 — 仍在
- 脚本 `tools/gen/l10n_cjk_scan.py:32-33` SCAN_DIRS 仍含 features+ui，头注 :9 仍称与守卫「完全一致」。
- 守卫 `app/auradsp_app/test/l10n_cjk_guard_test.dart:73` 仍只 `Directory('lib/features')`；:85-87 注释明说 lib/ui 在扫描面外、计数核验待扩围。测试名 :68 已改称「lib/features + lib/ui」，与实际遍历不符，误导面反而加大。
- 基线现状：`l10n_cjk_baseline.txt` 已无 lib/ui 条目（扫描实跑 TOTAL 9 strings / 1 file，ui 现为 0），故旧「ui 基线永不 stale」子项已消失；但 ui 新增硬编码中文仍不判红，棘轮对 ui 失效的核心未变。
- 裁定点：ui 是否纳入棘轮（扩守卫遍历，或脚本/头注去掉 ui 并注明不守）。

### TLS-78 [中] Restore-DriverCertTrust 前置 Valid 矛盾 — 仍在
- `tools/remote/Restore-DriverCertTrust.ps1:26` 仍 `if ($sig.Status -ne 'Valid') { throw ... }`，UnknownError 事故态下修复分支仍不可达；信任锚 ExpectedThumbprint/ExpectedSubject 在 :29-30、位于该守卫之后。
- 导入后 :38-40 只记录状态并恒写 DONE，无状态复验、无非零退出。
- `test/smoke/smoke_remote_security.py:45` 起仍钉该守卫顺序（verify 证据节所指反向钉住未改）。
- 裁定点：改以 thumbprint/subject 为信任锚放行 UnknownError 并同步改 smoke，属安全口径取舍。

### TLS-79 [中] sync_to_vm.py local_base 少一层 — 仍在
- `tools/remote/sync_to_vm.py:84` `local_base = dirname(dirname(abspath(__file__)))`，文件在 tools/remote/ 下，结果仍指向 tools/ 而非仓库根（需三层）。
- 清单 48 件中仅 README.md 在 tools/ 下存在（会把 tools/README.md 覆盖到远端根 README）；其余源路径不存在。清单另有一件已不存在于仓库：`docs/40-回顾/插件健壮性治理与多通道拓扑优化-2026-11-05.md`（:23）。
- `tools/remote/README.md:39,47` 仍登记为历史保留工具。
- 裁定点：修路径+更新清单，还是退役摘除。

### TLS-83 [中] agentd 排队不可取消/orphaned 终态/README 漏 rejected — 仍在
- 排队任务仍无 runs 目录：`tools/remote/agentd/agentd.py:361-367` 满并行时 inbox spec 原地等待，runs 目录到 `_start_one` :397 才建；`jobctl.py:286` cancel 仍 scp 到 `runs/<id>/cancel`，排队期目标目录不存在必失败。
- orphaned 仍在两端 TERMINAL：`agentd.py:92`、`jobctl.py:35`；重启 reconcile `agentd.py:292-313` 标 orphaned 后无超时/取消跟踪（_reap 只管 self.running）。
- `tools/remote/agentd/README.md:28` 状态机仍漏 rejected（agentd.py:27-28 头注已含）。
- 子项修正维持 verify 口径：inbox 排队 spec 重启后会被重新 intake，非丢失；判 failed 的仅已建 run_dir 的瞬态 queued。
- 裁定点：排队取消落点与 orphaned 语义（保留跟踪还是接受终态）。

### TLS-87 [中] jobctl 退出码与头注不符、wait 未知 id 干等 — 仍在
- 头注 `tools/remote/agentd/jobctl.py:19-20` 仍「0 ok/job done；1 job ended not-done」；`cmd_status` :226-227 仍 TERMINAL（含 failed）返 0、queued 返 1，与头注相反。
- `cmd_wait` :258-276 未知 id（read_status 恒 None）无存在性判定、无周期输出，干等至默认 1800s（:408）才返 2。
- 附带子项亦未动：`fetch_text` :101-109 传输失败与不存在同返 None；`cmd_log` :252-253 --tail 负数/0 语义未修；`_run` timeout=60 的 TimeoutExpired 未被 main :442-447 捕获（traceback）。
- 裁定点：退出码契约以头注为准还是以实现为准（调用方契约）。

### TLS-89 [中] sync_artifacts manifest 失败退 0、--pack-zip 残缺照打 — 仍在
- 现路径 `tools/build/sync_artifacts.py`。`refresh_dist_manifest` :116-126 失败只 warn、不计 skipped，main :228-231 退出码只看 skipped，manifest 刷新失败仍可退 0。
- Windows 专用拷贝 :195-204 源/目标缺失时静默跳过、不计数。
- `--pack-zip` :212-224 不查 skipped/完整性，先 `zip_path.unlink()` 删旧 zip 再打残缺 dist；copy_one :161 copy2 非原子无哈希核对。
- 裁定点：残缺拒打口径（skipped>0 或 manifest 失败时是否禁 pack-zip/非零退出）。

### TLS-96 [中] Invoke-DevTask 一次性任务不删除 — 仍在
- `tools/remote/Invoke-DevTask.ps1:20-24` 未变：`/SC ONCE /ST 23:59 /F` 创建后立即 /Run，无删除/自删，当日 23:59 前投递必再跑一遍；同名 /F 静默覆写；$Script 拼入 $tr 未引号；无 RunLevel 参数。
- 裁定点：删任务时机（自删 vs 调用方清）与任务名唯一化。

### TLS-102 [低] Emergency_Fix_Audio.cmd 进程名单/依赖服务 — 仍在
- 现路径 `tools/recovery/Emergency_Fix_Audio.cmd:29` 仍 taskkill auravm_bridge.exe；`core/desktop/windows-drivers/CMakeLists.txt:349` 仍 `add_library(auravm_bridge SHARED`，无此 exe 进程，恒空转。
- :22 `net stop audiosrv /y` 连带停依赖服务，:32 只 `net start audiosrv`，不记录/恢复被连带停掉的依赖项。
- :17-18 choice 后 errorlevel 既非 2 也非 1 时仍落穿到 :restart_audio，无兜底 exit。
- 裁定点：面向用户急救工具的行为面（进程名单、依赖恢复）。

### TLS-109 [中] build_windows 原生命令失败降级 — 部分修
- 已修子项：dist_manifest 失败改 throw（`tools/build/windows/build_windows.ps1:779-782`）；build_packages 失败改 throw（:811-814）；projectM 失败 throw（:766-769）；-Package 签名门 verify 失败 throw（:829-832）；zip 先打 tmp 过 --check-archive 才替换（:837-846）。
- 未修子项：MilkDrop 同步失败仍只警告继续（:605-608）；staging 补齐（pack.py --mode staging）失败仍降级警告（:744-747），无 python 时跳过 build-info 只警告（:801-803）；成功横幅 :851-859 与退出码仍不以全步通过为前提。
- 裁定点：MilkDrop 同步/staging 补齐是否允许降级（尤其 -Package 时）。

### TLS-112 [中] build_windows 必需载荷缺失只警告 — 部分修
- 下游部分收紧：-Package 路径 verify 传 --require-driver（build_windows.ps1:829），缺 driver/ 硬失败（`installer/packkit/windows/modes.py:95-100`，TLS-108 修复）；staging 的 complete_payload_tree 缺 ASIO/VAIO 产物会 die（`installer/packkit/windows/payload.py:31-36`）。
- 未修：构建步本身 ASIO 缺失（build_windows.ps1:509-511）、三桥缺失（:519-521）、x86 宿主缺失（:472-474）仍只警告继续组装；staging die 被 :745-747 降级 warn 吞掉；verify 只查 driver/ 存在与 .cat 签名（modes.py:95-104），不查三桥/x86/ASIO 本体，缺桥/缺 x86 的 zip 仍可产出；x86 目录仍仅不存在时 configure（:460-463），永不重 configure。
- 裁定点：必需清单口径（哪些缺失在构建步/打包步硬失败）。

### TLS-116 [低] build_windows 默认强杀同名 App/mspdbsrv — 仍在
- `tools/build/windows/build_windows.ps1:46-48` 未显式传 -Force 时仍默认 $Force=$true；:379 按名枚举全机 auradsp_app 不分路径，:384 全杀，:385 只睡 600ms 不验死即报「文件锁已成功释放」。
- `Stop-StaleBuildProcesses` :236-240 仍按名+启动超 5 分钟杀 mspdbsrv，不按路径/工程过滤。
- 裁定点：默认强杀行为面（按可执行路径过滤本克隆进程、杀后验死）。

### TLS-149 [低，存疑] cal2vdc 48k 未核对 — 已修
- 方案 B 已落地：`tools/themes/calibration/cal2vdc.py:467-477` 对 TARGET_RATES 每采样率各自 build_target+fit_peaks，build_vdc_text 收 {fs: params}；:511-518 逐段序列化回读（漂移 >0.01dB 判失败不落盘）并登记 48k 偏差列（:550-554）。
- `test/smoke/smoke_cal2vdc_48k_readback.py` 钉住该行为。TLS.md 小节内亦有 2026-12-13/14 复核与修复记录，与当前代码一致。
- 残留仅「可接受阈值」未设（偏差只登记不设阈，:509 注释明示），属原存疑项的阈值裁定，不再是核对缺口。

### TLS-152 [高] clean_and_organize --execute 无下限/无原子性 — 部分修
- 已修子项：空源下限守卫 `tools/themes/resource_pipeline/clean_and_organize.py:442-462`（三类源任一为 0 即中止，--allow-empty 显式放行），落盘前调用 :714-716；manifest 改临时文件+os.replace 原子写（:465-477，调用 :776）。
- 未修子项：下限仅 >0，残缺源（每类仅剩个位数）仍可覆盖；.irs/.vdc/.eel 仍 copy2 原地覆盖非原子（:727,736,523）；无陈旧文件清理；manifest 仍全量重建（:745-776），手工追加条目重跑全抹且无合并/警告。
- 裁定点：手工条目保留策略、计数下限量级、陈旧清理口径。severity 高，核心空源清仓风险已堵，残余为残缺源与手工条目面。

### TLS-156 [低] clean_and_organize core 选取不确定/build_date 写死 — 仍在
- IR core：`clean_and_organize.py:650` 只按 score 降序，tie 保持 ir_groups 插入序即 os.walk 序，无次级排序键。
- DDC core：:663-671 品牌内先到 10 个，取决于 ddc_groups 遍历序。
- build_date 仍写死 `2026-10-11T16:30:00Z`（:757）；manifest 只有 schema_version，无资源版本号，与 resources-v{version} 版本线仍脱钩。
- 裁定点：版本字段口径（build_date/版本号注入方式）与选取确定化。

### TLS-165 [中] build_android_assets 双包非原子/版本戳靠打印 — 仍在
- `tools/themes/resource_pipeline/build_android_assets.py:183` 先 derive core 并 replace 落盘，:192 再 normalize ddc，中途失败仍新旧混搭（单包内 tmp+replace 在 :127-135、:155-163，但双包无一起替换）。
- kResourceBundleVersion +1 仍只靠 :200-201 打印提醒，无自动递增/校验。
- 裁定点：版本递增自动化口径与双包原子替换。

### TLS-170 [中] merge_resources 无 staging 守卫/疑似无调用方 — 仍在
- `tools/themes/resource_pipeline/merge_resources.py:35-44` --staging 无任何守卫（标记文件/路径形态校验皆无），直接 apply_resources 原地加工；`installer/packkit/resources.py:173-186` none 档 rmtree 整个 resources、full/light 清 tier 内容，指错目录即删真实数据。
- 不传 platform（merge_resources.py:43），异平台 .clap 全保留；apply_resources 返回的合并记录被丢弃。
- docstring :6-8 仍称「Linux 的 pack.sh 经本脚本调同一实现」，但仓内无调用方（grep 仅 registry 登记与历史文档；Linux 线走 packkit 进程内 apply_resources，`installer/packkit/linux/bundle.py:108`）。
- 裁定点：保留修复（加守卫）还是退役删除。

## 计数

- 已修：1（TLS-149）
- 部分修：3（TLS-109、TLS-112、TLS-152）
- 仍在：12（TLS-69、78、79、83、87、89、96、102、116、156、165、170）
- 已失效：0
- 合计：16
- 仍在/部分修中的高 severity：TLS-152（高，部分修；空源下限与 manifest 原子写已落地，残余为残缺源下限量级、copy2 非原子、无陈旧清理、手工条目全抹）。其余 15 条 verify 口径均为中/低。

# TST 需裁定条目复核（2026-12-18）

- 仓库：`~/workspace/AuraDSP`，HEAD `62c4c6f7`，只读复核。
- 范围：TST1-02、03、16、22、23、25、32、37、46、72、73；TST2-09、14、20、24（共 15 条）。
- severity 口径：下表「verify」为 `verify-TST1.md` / `verify-TST2.md` 表格行 severity；「原登记」为 `TST1.md` / `TST2.md` 小节标题 severity。两者不一致处（TST1-02/03/22/23/25 原登记高、verify 中）如实并列，不自行改判。
- 判定口径：已修 = 条目核心陈述在当前代码已不成立；部分修 = 子项已修但核心裁定点仍在；仍在 = 核心陈述当前仍成立；已失效 = 对象已不存在/前提消失。

## 逐条结论

### TST1-02（verify 中 / 原登记高）— 已修

整脚本 SKIP 已与 PASS 分离：`test/smoke/_skip.py:5-14` 定义 0=主契约全跑通过、2=整脚本未执行主契约；`test/runner.py:1466-1482` rc=2 计 SKIPPED（平台/环境分列，`:1501-1514` 汇总单列且混合时不写 `[100%]`），全跳过 runner 返回 2（`:1525-1527`）；严格模式已落地：`--strict-env-skip` / `AURADSP_SMOKE_STRICT=1`（`test/runner.py:1653-1656,1670-1671`）把 rc=2 判 FAIL。旧「跳过文案 + rc=0」形态由契约门禁全目录扫描封堵，仅 5 个带理由的「主契约已跑、仅夹具段跳过」放行项（`test/smoke/smoke_skip_contract.py:37-48,128-141`）。残余仅政策选择：CI 未启用 strict、5 个部分段跳过放行项仍计 PASS——均已明示登记，非静默假绿。

### TST1-03（verify 中 / 原登记高）— 已修

三点均已落地：①登记 `PLATFORM_WINDOWS`（`test/runner.py:543-549`，含 milkdrop_render），非 Windows 由 runner 明示 SKIP 单列；②自动定位产物：runner 启动按 `toolchain.json` artifacts 注入环境（`test/runner.py:38-60`，`toolchain.json:185-190` 登记 projectm_bridge 的 env 与默认路径），脚本自身也回退 `toolchain.resolve_artifact`（`test/smoke/smoke_projectm_bridge_runtime.py:143-155`）；③缺失时 `return 2` 计 SKIPPED 不再计 PASS（同文件 `:154-155`），strict 模式下判 FAIL。全仓仍无脚本硬设 `AURADSP_PM_BRIDGE_DLL`，但已由 toolchain 自动解析取代手工设变量。

### TST1-16（verify 高 / 原登记高）— 已修

登记册注（`TST1.md:129`，`2356675a`）与代码现状一致：撞既有块先验 magic/version，不符拒绝并还原（`test/smoke/smoke_asio_driver.py:443-450`）；seq 奇数等落偶（`:451-461`）；观察窗内 seq 变化判活跃外部写者、拒绝认领（`:462-472`，错误码 -4 见 `:603-604`）；参数块与注册表档位均快照 + finally 还原（`:167-176,200-213,1165-1167`），段末复位含 `channels.upmix_fill=0`（`:983`），稀疏项残留已堵。

### TST1-22（verify 中 / 原登记高）— 部分修

已修部分：全 skip 不再称 PASSED——`test/smoke/smoke_plugin_metadata.py:167-169` checked==0 返回 2；`test/smoke/test_editor_size_c4.py:311-315` 有 skip 即整脚本 SKIPPED exit 2；`test/smoke/test_cross_system_verify.py:106,125,165` load/unload 失败为 assert 硬失败，缺夹具/引擎走 `skip()` exit 2（`:185-200`）；`smoke_multislot_and_stages.py:105-114` 无插件时只验空槽 stage 断言后返回、不打印 ALL TESTS PASSED，load 失败 assert（`:118-122`）。
仍在部分：已安装插件 load/editor 失败仍降级 SKIP、与未安装不可区分——`test/smoke/smoke_plugin_host_priority.py:100-108` 未安装与加载失败同为 return 2（文案可分、退出码与汇总不可分）；`test/smoke/test_editor_size_c4.py:239-241` load rc≠1 skip、`:253-258` show_editor rc≠1 skip（插件文件存在才走到这两步）。裁定点：已安装但失败是否改 FAIL（授权/依赖缺失的商业插件如何豁免）。

### TST1-23（verify 中 / 原登记高）— 部分修

已修部分：让路退出码由 0 改 2（`test/smoke/smoke_vm_bridge.py:88-96`、`smoke_vm_plugin_load_fast.py:135` 一带）；`smoke_vm_protect.py:195-197`、`smoke_vm_plugin_load_fast.py:235-241`、`smoke_vaio_channel_mode.py:246-250` 已有 finally stop/还原。
仍在部分：①掩码恢复仍写死 0xFF 而非快照原值——`smoke_vm_bridge.py:338-340` 断言默认 0x03，`:369-375` 恢复写 0xFF；bus_mask 同样恢复 0xFF（`:317-320`，未先快照）；`smoke_vm_protect.py:122,172,184,193`、`smoke_vm_plugin_load_fast.py:186,240` 亦写死 0xFF。②`smoke_vm_bridge.py` 无外层 finally，stop 只在正常路径末尾（`:459-460`），中途异常即占槽；改过的 `tube.gain`（`:124`）、`liveprog.code`（`:220`）不恢复。③`register-failed` 仍与 slot-busy 同等让路（`:93-96`），只是由 exit 0 变 exit 2。裁定点：快照+finally 全恢复的范围、register-failed 是否判 FAIL。

### TST1-25（verify 中 / 原登记高）— 仍在

文件原样未动：DLL 硬编码开发机路径（`test/smoke/test_iem_and_fabfilter.py:8`）；`auradsp_create(48000.0, 2)` max_block=2 后 process 256 帧（`:102,59-64`）；`test_plugin` 返回值被忽略（`:108-120`），bypass/editor/unload rc 只打印（`:70-96`）；三插件都不存在仍打印 `ALL TEST PLUGINS COMPLETED SUCCESSFULLY!` 且退出 0（`:122-123`）。唯一变化是登记完整性门禁明示豁免并标注待裁定（`test/smoke/smoke_runner_registry.py:46-51`），不再是静默漏登。裁定点：登记+PLATFORM_WINDOWS 改造，还是删除。

### TST1-32（verify 中）— 仍在

三点原样：JSON 解析 `except Exception: pass`（`test/smoke/bench_load_async_c3.py:53`），条目全坏变 SKIP（现 exit 2，`:56`，不再冒充 PASS 是唯一改善）；同步基线 `rs` 不断言、unload rc 不查（`:75-76`）；扫描性能承诺只 WARN 不影响 ok（`test/smoke/bench_scan_c2.py:144-147` 两处 WARN）。裁定点：解析失败/基线失败改 FAIL、WARN 改 FAIL 或 bench 移出门禁。

### TST1-37（verify 中）— 仍在

`smoke_vm_detect.py:5-9` 文件头仍承诺「本机期望 edition==3 且 tierReached>=2」，实现只有自洽性检查、found=false 也绿（`:50-60`），无 sniff/环境钉死；`smoke_vm_parallel.py:123-124` ran=false 只打 NOTE 后照常 `VMPARALLEL ALL PASSED` exit 0；`smoke_vm_pump.py:5,46-47,81-82,102-103` 三轮 ran=false 均只打 NOTE、末尾 all checks passed。启动失败与无 VM 仍不可区分（均不转 exit 2，strict 模式也救不了）。裁定点：ran=false 转 SKIP(exit 2)/strict FAIL 的口径、detect 本机期望如何钉（env 声明期望 edition）。

### TST1-46（verify 中）— 仍在

仍只有 4 频点（100/1k/5k/10k）RMS/peak ±1%（`test/smoke/smoke_default_chain_flat.py:40,128-147`），无样本级比对、无冲激响应/相位/延迟断言；文件头仍宣称「must not change the signal at all - unity gain and no colouring」（`:8-10`）。纯延迟/allpass 仍可穿过（TST1-18 的双声道不同电平已在 `:96-99`，与本条无关）。裁定点：是否补样本级/冲激断言，或把宣称收窄为幅频平直。

### TST1-72（verify 低）— 仍在

容差未收紧：相对差 <30%（`test/smoke/smoke_mc_comp_rate.py:130-132`）、<35% 三处（`test/smoke/smoke_mc_comp_binaural_rate.py:174-192`；登记的 `smoke_mc_binaural.py` 确不存在，实为此文件）、±10%（`test/smoke/smoke_loudness.py:131`）、±0.35 dB 窗（`test/smoke/smoke_liveprog_response.py:159-160`）。非空转下限兜底仍在（如 comp_rate `:125-129` 峰值 <0.35 且真实压缩）。裁定点：owner 定回归灵敏度目标后按历史方差收紧。

### TST1-73（verify 低）— 部分修

已修子项：`smoke_three_key_plugins.py` 文件头已无 BOM（首字节为 `"""`）；bundle/gmem 的整脚本 SKIP 已改 exit 2（`test/smoke/smoke_linux_bundle_layout.py:36-38`、`test/smoke/smoke_liveprog_gmem.py:42-44`）。
仍在子项：psutil 缺失时内存断言整段降级为 None（`smoke_liveprog_gmem.py:55-66`）；scan 弱断言 `rc >= 0`（`test/smoke/smoke_plugin_arch_detect.py:136`）；bundle 只查 `os.path.exists`、空文件/空目录可过（`smoke_linux_bundle_layout.py:39-58`）；apo_inspect 空端点记 note 即 PASS、for-else 与 `all()` 真空真（`test/smoke/smoke_apo_inspect.py:5,54-72`）；清理失败只 WARN 到 stderr、不进任何汇总（`test/smoke/_tmpcleanup.py:44-47`）。裁定点：逐项收紧（isfile+size、空端点转 SKIP、告警进汇总）是否值得做。

### TST2-09（verify 中）— 仍在

所有失败仍统一重试两次、一次通过即 PASS-RETRY 不判红（`tools/gates/run_dart_tests.py:429-441`），断言形态与 did-not-complete 形态只用于打印与最终 env/真失败分列（`:427-428,442-450`），重试次数不按形态区分。改善仅在汇总单独计数 RETRY-PASS 并列出文件名（`:456-465`），无阈值告警、不影响退出码（`:481-488`）。文件头前提「真实回归是确定性的，不会被重试掩盖」未改（`:2-9`）。裁定点：断言失败是否只重试一次/要求连续两次通过、PASS-RETRY 是否设阈值。

### TST2-14（verify 中）— 仍在

注释仍称按值域反推终点（`app/auradsp_app/test/_ui_probe.dart:309-313`），实现仍只按方向拖到 0.9/0.1（`:332-336`，注释 `:333-334` 自承没给值域）；无值时锚点 0.5 走 `anchor.dx < 0.5 ? 1.0 : 0.0` 拖到最左（`:331`）。回放终值与录制不符的问题原样。裁定点：生成器是否补录值域（min/max）以便真反推，或登记为近似回放并改注释。

### TST2-20（verify 低）— 仍在（仍隔离，非现行假绿）

生成文件未变：连续点击 4/4/2 次合并为一次（`app/auradsp_app/test/generated/recorded_2026_12_07_test.dart:44,122,144,236,258`），全程只有几何 `expectRelRect` 与无异常断言、无参数/开关状态断言。仍在 QUARANTINED 全平台隔离（`tools/gates/run_dart_tests.py:104-113,388-391`），恢复路径注释仍为受控重录、禁止放宽容差。裁定点：恢复时生成器保留点击次数/净状态 + 补状态断言（与 TST2-14 同属回放忠实度课题）。

### TST2-24（verify 低）— 仍在

唯一性能门禁仍是 CPU recording 平均 <33ms（`app/auradsp_app/test/visualizer_paint_bench_test.dart:226-235`，注释自承 raster 为诊断路径、只报告）；rasterAvg/rasterPeak/combined 只进报告表（`:216-225`），cpuPeak 亦无上限；atlas 等待仍是 200×5ms 轮询后直接 `expect(isNotNull)`（`:90-93`），无超时诊断信息。裁定点：raster/combined/peak 是否设宽松上限或趋势基线。

## 计数

| 判定 | 条数 | 编号 |
|---|---|---|
| 已修 | 3 | TST1-02、TST1-03、TST1-16 |
| 部分修 | 3 | TST1-22、TST1-23、TST1-73 |
| 仍在 | 9 | TST1-25、TST1-32、TST1-37、TST1-46、TST1-72、TST2-09、TST2-14、TST2-20、TST2-24 |
| 已失效 | 0 | — |
| 合计 | 15 | |

仍在/部分修中的高 severity：按 verify 口径无（唯一 verify 高 TST1-16 已修）；按原登记标题口径，TST1-22、TST1-23（部分修）与 TST1-25（仍在）为高。

---

> **2026-12-26 路径/命令口径更新**：`tools/build/{fetch_via_api,push_via_api,download_release}.py` → `tools/remote/`；`tools/build/{patch_flutter_tester_profiler,scan_engine_strings}.py` → `tools/probes/`；`tools/build/build_watch_dex.py` → `installer/build/android/build_watch_dex.py`；`tools/themes/resource_pipeline/build_packages.py` → `installer/build/resources/build_packages.py`（旧路径保留薄壳转发）；`sync_artifacts.py`、`verify_dll_copies.py`、`win_env_sanitize.py`、`progress_ui.py` 四个共享 helper 保留在 `tools/build/`。三端命令统一为 `build --platform <p>` / `pack --platform <p>`（`build-<p>` / `pack-<p>` 为等价别名），一键构建并打包统一 `pack --platform <p> --build`；`--config` 三端同名同义；Android HAL 由构建层自动构建；`build-windows --package` 仅遗留兼容。详见 `docs/10-架构/三端构建命令统一与README口径规范-2026-12-26.md` 与 `docs/10-架构/构建打包命令与参数总表-2026-12-26.md`。本文原文保留作历史记录。
