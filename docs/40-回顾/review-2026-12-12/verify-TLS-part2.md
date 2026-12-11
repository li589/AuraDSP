# TLS-29 ~ TLS-56 对抗式复查（阶段二）

- 范围：TLS.md 中 TLS-29 至 TLS-56（含），共 28 条。仓库 `feature/linux` @ `1df27390`（登记基线 `f40a7451` 之后仅审查登记提交，无修复提交）。
- 方法：逐条打开所引源码与调用方/既有测试找反证；关键形态在 /tmp 最小复现（is_artifact、merge_entries、resolve_command、patch_id evaluate、fixture 哨兵行数、git rename/ignored-reset、CRLF 文本读）。
- 定级口径：按任务统一口径（用户影响）；开发工具缺陷除非能让坏产物/坏代码溜过门禁或损坏仓库，否则不评高。
- 计数：确认 26（高 2 / 中 14 / 低 10）；误报 2（低 2）；存疑 0。

| ID | 结论 | 新定级 | 需裁定 | 工作量 | 测试接缝 | 一句理由 |
|---|---|---|---|---|---|---|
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
