# 新增改动审查：tools/installer/test/.github（2e04db04..b383153f）

范围 156 文件（test 121 / tools 24 / installer 9 / .github 2），三分区并行审查合并，编号 RV22-TLS-* 按分区顺序：tools 区 TMP-TLS、installer 区 TMP-INS、test 区 TMP-TST（原始编号保留于正文）。计数：38 条（高 4 / 中 15 / 低 19）+ 信息 1。

总评：CI 纯新增强化（+19/+4 行，无删除、无 continue-on-error）；打包完整性三件（.cat 签名者/projectM 缺桥/payload 单一真相）未被削弱；既有断言无容差放宽凑绿，阈值变化多为变严；skip 扩大方向合规（C3 整脚本 SKIP+strict 兜底）但执行误伤成簇。

# tools/ + .github/ 审查（2e04db04..b383153f）

范围：26 文件（+2731/−56）。方法：逐文件 diff + 新门禁/生成器读全文件 + /tmp 合成反例实跑（未改仓库，`git status` 干净）。AOCI_READ_MODE: NONE。

## 实跑证据（先行）

- `python3 tools/run.py doc-paths` → rc=0（活文档 11 份 / 已入库 5523 条）；`hardcoded-paths` → rc=0（扫 1719 文件）。
- `doc_path_scan.py --self-check` rc=0；**`hardcoded_path_scan.py --self-check` rc=1（Linux）**，`tools/tests/test_path_gates.py` 26 例 1 失败（见 TMP-TLS-01）。
- 其余新测试全过：test_l10n_freshness 19、test_dart_gate_resolver 5、test_engine_artifact 5、test_run_behaviour、test_run_registry 10、test_perf_uitest 13。
- 真 flutter 跑 `l10n_freshness.py` → PASS（4 生成文件逐字节一致），rc=0，工作区零写入。
- `gen_apo_param_layout.py --check` rc=0（418 槽 / capacity 480，block 29888/32768）；`bootstrap_apo_slots.py --check` rc=0（417 active + 1 retired slot 11）。清单 418 条连续、retired 仅 `comp.timeconstant@11`。
- CI diff 核实：`.github/` 两文件**纯新增**（ci.yml +19、linux-pack.yml +4），无删除行、无 `continue-on-error`（全仓 workflows grep 亦无）。新增 J1 四步（param-contract-fresh / apo-layout-fresh / doc-paths / hardcoded-paths）+ INS-19/INS-77 单测接入，均无参走 check 口径。

## 结论性肯定

- registry 新增 4 个 gate 登记（2 生成物新鲜度带 `check_args:["--check"]`、2 扫描门禁默认即检查模式），`gate all` 与 CI J1 双通道可达；run.py `direct_args` 修复「无参直调生成器写盘永不判红」是真修复且有回归测试。
- l10n 新鲜度接线正确：stale→1、error→2、ok 才跑测试，`--no-l10n-fresh` 打印 SKIP 且**未被 CI/registry 使用**（grep 无命中），J6/J6b 无参跑 dart-tests 必经此校验。隔离重生 + 逐字节比对 + 多/缺文件判 stale，测试用替身 runner 钉住 19 例且断言真实（文件名/行号/零写入/隔离副本清单）。
- gen_apo 清单化校验大体 fail-closed：slot 越界/重复/不连续、active id 重复/不在引擎表/类型不一致、active 集与引擎数值集全等、mask/映射溢出均断言；retired 生成 `__retired_<i>`、free 为 nullptr、Dart map 只含 active。
- run_dart_tests 钉版降级改 WARN 带原因（原静默吞异常），resolver 测试走真实导入路径断言 stderr 内容，真断言。

## 发现

### TMP-TLS-01 高 — hardcoded R2a 在 POSIX/CI 上失效，且自检与单测在 Linux 实测红
**【2026-12-29 复核已完成】** 已修（提交 `462ccaaf4` / `f46f1beca` / `7406e2098` 等；见 `low-tls-result.md`）。
- 文件：`tools/gates/hardcoded_path_scan.py:243,266`；`tools/tests/test_path_gates.py:163`
- 证据：`Ctx.root_norm = _norm_win(os.path.abspath(root))`。POSIX 上 `abspath(r"D:\some\repo")` 被拼上 cwd，R2a 永不命中；生产环境 CI 是 ubuntu，仓库根为 `/home/runner/...`，写死的 Windows checkout 路径（`D:\...\tools\run.py`）与 R2a 规范化结果永不相等。实跑：`--self-check` 期望 `['R2a']` 实得 `['R2b']` rc=1；test_path_gates `test_repo_root_flagged` FAIL。且 R2a 判定还门控 `kind == "win"`，POSIX 形态的本仓根路径（`/home/runner/work/AuraDSP/AuraDSP/...`）同样不走 R2a。
- 影响：R2a 只在「作者 Windows 机上扫自己写死的 checkout 路径」时成立；CI 上实际只有 R2b 兜底（见 03 的浅层漏检）。门禁自带自检在 CI 平台上是红的却无人发现（见 02）。
- 建议：root 归一不要过 `os.path.abspath`（已是绝对路径时原样规范化，Windows 形态根在 POSIX 上按字面处理）；R2a 去掉 kind 门控、win/posix 两种根形态都比；自检/单测在 Linux 上跑通后再合入。

### TMP-TLS-02 中 — tools 单测未接 CI，新测试（含已红的 test_path_gates）CI 永不执行
**【2026-12-29 复核已完成】** 已修（提交 `462ccaaf4` / `f46f1beca` / `7406e2098` 等；见 `low-tls-result.md`）。
- 文件：`.github/workflows/ci.yml` J1（约 32–64 行）；`tools/run.py:359` `run_tool_tests`
- 证据：grep `.github/` 无 `test tools` / `tools/tests` 调用；新加的 test_path_gates / test_l10n_freshness / test_dart_gate_resolver / test_engine_artifact 及既有 tools/tests 只能靠本地 `run.py test tools` / `verify`。TMP-TLS-01 的 Linux 红因此未被 CI 拦下。
- 影响：门禁的回归测试本身不受门禁保护，规则被改弱/改坏时 CI 无感（test_path_gates 的 mutation 反向验证也随之失效）。
- 建议：J1 加一步 `python3 tools/run.py test tools`（纯标准库、秒级），或至少点名四支新测试。

### TMP-TLS-03 中 — hardcoded 浅层仓内路径与通用工具链路径可绕过
**【2026-12-29 复核已完成】** 已修（提交 `462ccaaf4` / `f46f1beca` / `7406e2098` 等；见 `low-tls-result.md`）。
- 文件：`tools/gates/hardcoded_path_scan.py:96-107`（STATIC_MARKERS）、`:266-276`（R2a/R2b）
- 证据（/tmp 反例，全部放行）：`D:\other\AuraDSP\tools\run.py`、`D:\other\AuraDSP\engine\foo.cpp`、`/home/alice/AuraDSP/tools/run.py`（R2b 需 ≥2 级已入库目录对，浅一层 `tools/run.py` 不是目录对）；`C:\Users\alice\flutter\bin\flutter.bat`、`D:\dev\Android\Sdk\ndk\27`、`C:\Program Files\Microsoft Visual Studio\18\Community\...`、`C:\Program Files\Java\jdk-21\...`（R1 只认作者机已知标记 + 本机 config 派生，CI 无 local config 时只剩静态表）。对照组深层 `...\core\desktop\windows\a.dll` 正确判 R2b。
- 影响：门禁宣称「全仓禁写死工具链/仓库绝对路径」，实际只守作者机已知落位 + 深层仓内后缀；换一台机器/换个 SDK 目录写死即可绿灯合入，正是 ENVCFG-1 要防的复发形态。bat 文件本轮改成的 `%ProgramFiles%\Microsoft Visual Studio\18\Community` 亦在此盲区（版本/版次仍写死，注释已自认）。
- 建议：R2b 放宽到「任一已入库顶层目录名作为路径段 + 其后段与仓内相对路径前缀吻合」；R1 增通用形态（盘符/`/home/<user>/` 下含 flutter/android-sdk/jdk/visual studio 等工具名段）或明确把规则口径降格写进文档，避免假绿信心。

### TMP-TLS-04 中 — hardcoded 扫描形态与扩展名盲区
**【2026-12-29 复核已完成】** 已修（提交 `462ccaaf4` / `f46f1beca` / `7406e2098` 等；见 `low-tls-result.md`）。
- 文件：`tools/gates/hardcoded_path_scan.py:67`（CODE_EXTS）、`:73`（EXCLUDE_PREFIXES）、`:109`（MACHINE_ROOTS）、`:115`（URL_RE）
- 证据（反例全放行）：`file:///C:/FreeRulesPrograms/...`（URL 剥离含 file://，整段抹掉）；UNC `\\server\share\FreeRulesPrograms\...`；`~/flutter/...`、`%USERPROFILE%\flutter\...`；`/tmp/AuraDSP/tools/gates/a.py`、`/usr/lib/flutter/...`（机器根表无 /tmp、/usr/lib、/etc、/var）；字符串拼接 `"C:" + r"\FreeRulesPrograms\..."`（逐行扫描）。扩展名缺 `.kts/.inf/.def/.txt/.md/.psd1/.properties` 与无扩展名脚本，`docs/` 整树排除——活文档里写死机器路径两条门禁都不管（doc_path_scan 把绝对路径「归 Gate B」，Gate B 不扫 docs）。
- 影响：多种日常写法可把写死路径带进仓内；文档侧机器路径无主。
- 建议：file:// 不剥离或剥离后仍查路径部分；补 UNC/`~`/`%VAR%`/`$HOME` 起点与常用机器根；CODE_EXTS 补 .kts/.inf/.def/.txt；docs 至少对活文档清单（与 doc_path_scan 同表）跑 R1 静态标记。

### TMP-TLS-05 低 — hardcoded 读失败/配置失败只 WARN 仍 rc=0；标记前缀无边界误报
**【2026-12-29 复核已完成】** 已修（提交 `462ccaaf4` / `f46f1beca` / `7406e2098` 等；见 `low-tls-result.md`）。
- 文件：`tools/gates/hardcoded_path_scan.py:323,332-342`；`marker_for`（约 250 行）
- 证据：目标文件读失败只打印 WARN 后照常按违规数判 rc（与 doc 门禁读失败计违规、l10n error→2 的口径不一致）；toolchain 加载失败同样只 WARN 降级静态表。反例：标记 `C:\sdk` 命中 `C:\sdkfoo\bar.exe`（前缀无段边界）误报。
- 影响：扫描不完整可冒充通过；误报会训练人加豁免。
- 建议：unreadable 非空 → rc=2（未验证）；标记匹配要求段边界（标记后须为 `\` 或结尾）。

### TMP-TLS-06 中 — doc_path_scan 含 `= # ? @` 等字符的路径 token 整条跳过
**【2026-12-29 复核已完成】** 已修（提交 `462ccaaf4` / `f46f1beca` / `7406e2098` 等；见 `low-tls-result.md`）。
- 文件：`tools/gates/doc_path_scan.py:119,261`（BAD_CHARS）
- 证据（反例全放行）：`` `docs/missing.md#anchor` ``、`[x](docs/missing.md#anchor)`（带锚点的 markdown 链接是最常见引用形态）、`` `--config=tools/gates/missing.py` ``、`` `FOO=tools/gates/missing.py` ``、`` `tools/gates/missing.py?x=1` ``、`` `tools/gates/missing.py@main` ``。对照 `` `tools/gates/missing.py` `` 与带行号 `` `...missing.py:12` `` 正确判红。
- 影响：命令示例里 `VAR=路径`、`--flag=路径` 与锚点链接恰是照抄重灾区，门禁对这类失效引用无感。
- 建议：先从 token 中剥离 `键=` 前缀与 `#锚点`/`?query` 后缀再判，而不是整条丢弃；BAD_CHARS 只留真正无法解析的字符。

### TMP-TLS-07 中 — doc_path_scan 未知顶层目录与多类扩展名不查
**【2026-12-29 复核已完成】** 已修（提交 `462ccaaf4` / `f46f1beca` / `7406e2098` 等；见 `low-tls-result.md`）。
- 文件：`tools/gates/doc_path_scan.py:84-88`（SCRIPT_EXTS）、`:275`（known_top）
- 证据（反例全放行）：`` `scripts/missing.py` ``、`` `newtop/missing.py` ``（顶层目录一旦整体删除/改名，引用它的文档反而不再判红——正是 tools/ 重排事故的形态）；`` `.github/workflows/missing.yml` ``、`` `app/auradsp_app/missing.yaml` ``、`` `core/.../missing.inf` ``、`` `app/.../build.gradle.kts` ``（扩展名表无 .yml/.yaml/.json/.kts/.inf/.def，tools/ 之外即不查）。
- 影响：目录级漂移与配置文件引用漂移不在守备范围。
- 建议：known_top 失败但 token 形似仓内路径（相对路径 + 脚本扩展名）时仍判；扩展名补 .yml/.yaml/.json/.toml/.kts/.inf/.def/.arb。

### TMP-TLS-08 中 — doc_path_scan 前缀/后缀匹配无边界且大小写不敏感，截断路径也算存在
**【2026-12-29 复核已完成】** 已修（提交 `462ccaaf4` / `f46f1beca` / `7406e2098` 等；见 `low-tls-result.md`）。
- 文件：`tools/gates/doc_path_scan.py:237-250`（exists_token）
- 证据（反例全放行）：`` `tools/gates/check` ``、`` `tools/run.p` ``（前缀命中 `check_doc_links.py`/`run.py`，文件本身不存在）；`` `tools/gates/CHECK_DOC_LINKS.PY` ``（Linux 上照抄即不存在）；后缀别名使 `` `gates/check_doc_links.py` ``、`` `dsp/dsp_mc_reverb.cpp` `` 这类根目录写错的引用也通过。
- 影响：文档路径写错一截/写错大小写/写错根仍绿，削弱「照抄能跑」的契约强度（简称口径本身有意为之，但无边界前缀超出了简称需要）。
- 建议：前缀匹配要求 token 以 `/` 或 `_` 等段边界结尾（保留 `tools/tests/test_` 用例）；大小写至少在 POSIX 上按敏感判，或对大小写不一致单独 WARN。

### TMP-TLS-09 中 — doc_path_scan 活文档白名单过窄且缺失静默
**【2026-12-29 复核已完成】** 已修（提交 `462ccaaf4` / `f46f1beca` / `7406e2098` 等；见 `low-tls-result.md`）。
- 文件：`tools/gates/doc_path_scan.py:60-72,140-153`
- 证据：实扫仅 11 份。未纳入的活文档包括 `installer/README.md`、`installer/docs/01–07`（含被引为规范正文的 07）、`app/auradsp_app/AGENT.md` 与 README、`test/README.md`、`tools/remote/README.md`、`core/android/README.md` 等；`LIVE_DOC_DIRS` 只扫一层（`os.listdir` 非递归）。`live_doc_files` 对不存在的 LIVE_DOCS 条目静默跳过——/tmp 验证 8 份缺 7 份仍返回清单，main 只在清单全空时 rc=2，单份活文档被删/改名门禁无感。
- 影响：扫描范围可悄悄缩水；installer 规范等高频引用区不在守备内。
- 建议：LIVE_DOCS 缺失即 rc=2 点名；白名单扩到 installer/docs、app/test/tools 子 README 与 AGENT.md，目录递归扫描。

### TMP-TLS-10 低 — doc_path_scan 豁免为整前缀永久放行
**【2026-12-29 复核已完成】** 已修（提交 `462ccaaf4` / `f46f1beca` / `7406e2098` 等；见 `low-tls-result.md`）。
- 文件：`tools/gates/doc_path_scan.py:91-110,213-218`
- 证据：`` `tools/bin/anything.py` ``、`` `tools/logs/anything.py` `` 放行——`tools/bin/` 与 GENERATED_DIRS（logs/data/archive）是前缀豁免，任意子路径永不判红，无到期/复核机制。
- 影响：新文档误写旧目录路径不会被拦（历史标注与新误写不可区分）。
- 建议：豁免收窄到已登记的具体引用或加「豁免命中计数」输出供人工复核。

### TMP-TLS-11 中 — 生成器未知参数走写盘分支：`run.py apo-layout-fresh --chek` 绿灯改文件
**【2026-12-29 复核已完成】** 已修（提交 `462ccaaf4` / `f46f1beca` / `7406e2098` 等；见 `low-tls-result.md`）。
- 文件：`tools/run.py:513-523`（direct_args）；`tools/gen/gen_apo_param_layout.py:683`；`tools/gen/bootstrap_apo_slots.py:110`
- 证据：direct_args 对 gate 工具「有任意显式参数即原样透传」；生成器以 `'--check' in sys.argv` 判模式，未知参数（如拼错的 `--chek`、任意位置参数）落入生成分支，写盘已跟踪的 ApoParamIndex.h / apo_param_index.dart 并 rc=0。`gate <name> <参数>` 单目标路径同型。CI 无参调用不受影响，但本地「跑门禁」误拼参数会把陈旧 fixture 就地重生并报绿，且污染工作区——正是本轮 direct_args 要堵的事故形态的残留口。
- 影响：门禁可被无意绕过且掩盖陈旧生成物。
- 建议：生成器用 argparse 严格解析（未知参数 rc=2）；或 run.py 对 gate 工具只放行 `--check`/显式 `--write`，其余报错。

### TMP-TLS-12 低 — QUARANTINED 新增 my_scenario（隔离扩大，但登记完整）
**【2026-12-29 复核已完成】** 已修（到期转失败/接 CI 另登记，见 `low-tls-result.md`）。
- 文件：`tools/gates/run_dart_tests.py:115-133`
- 证据：新增 `test/generated/my_scenario_test.dart` 全平台隔离，注释写明定罪数据（y 期望 451.6/实测 615.6）、恢复路径（owner 重录）、禁止手改坐标。隔离明示打印、零执行 rc=2 守卫在位。文件实存于 test/generated/。
- 影响：覆盖面净减少一个场景且恢复依赖人工重录、无期限/跟踪项，隔离有长期化风险（与既有 recorded_2026_12_07 同列）。
- 建议：给两条隔离登记加复核日期或跟踪编号，定期在汇总里点名隔离数（现汇总已有 QUARANTINE 计数）。

### TMP-TLS-13 低 — l10n_freshness 形态假设写死；非 runner 异常穿透为 traceback
**【2026-12-29 复核已完成】** 已修（提交 `462ccaaf4` / `f46f1beca` / `7406e2098` 等；见 `low-tls-result.md`）。
- 文件：`tools/gates/l10n_freshness.py:44-53,74,91-103`；`tools/gates/run_dart_tests.py:374-386`
- 证据：arb 只认 `lib/l10n/app_*.arb`、产物只认 `lib/l10n/gen/*.dart` 顶层（与现 l10n.yaml 一致；若改 output-dir/template-arb-file，隔离重生读不到产物 → error rc=2，fail-closed 但报错指向误导）。check() 中 copy2/临时目录/_dart_files 读失败等异常不捕获，`_check_l10n_freshness` 的 exec_module 亦然——以 traceback rc=1 崩出而非 error rc=2，与「未验证不混同真实失败」的口径相悖（仍判红，不假绿）。
- 建议：check() 外层兜底异常 → ERROR 带原因；arb/output 路径从 l10n.yaml 解析或在不一致时给出明确提示。

### TMP-TLS-14 低 — gen_apo 校验全靠 assert；ENGINE_ONLY/retired 登记无陈旧检查
**【2026-12-29 复核已完成】** 已修（提交 `462ccaaf4` / `f46f1beca` / `7406e2098` 等；见 `low-tls-result.md`）。
- 文件：`tools/gen/gen_apo_param_layout.py:89,261-310`（load_manifest 等，全文件 48 处 assert）
- 证据：`python3 -O` 下全部校验被剥离（实跑 -O --check 仍 rc=0；若清单被改坏，-O 会静默产出错误布局）。`ENGINE_ONLY_IDS`（现为空集）无 stale 断言（EXEMPT 有）；retired id 拼写错误不报错（仅当引擎重新引入同 id 时才被 active 集等式拦下）。capacity/slot 为 bool 时 `isinstance(True,int)` 为真，靠后续越界断言兜底。
- 影响：当前 CI 调用方式（无 -O）安全；属脆弱性而非现行漏洞。
- 建议：关键校验改显式 raise；ENGINE_ONLY_IDS 补 stale 检查；类型判断排除 bool。

### TMP-TLS-15 低 — bootstrap_apo_slots 未登记未接 CI，--check 为循环校验且有静默覆盖
**【2026-12-29 复核已完成】** 已修（到期转失败/接 CI 另登记，见 `low-tls-result.md`）。
- 文件：`tools/gen/bootstrap_apo_slots.py:87,110,117`
- 证据：registry/.github/tools README 均无此工具（grep 无命中），`--check` 从不被调用；且它校验的是「清单 vs 生成头」两者可同漂。check 内 `slots = {e['slot']: e ...}` 重复 slot 静默覆盖、不查连续性/retired 类型；写模式把 retired 的 type 覆盖为生成头里的类型码（生成器对 retired 恒写 0=float），若将来 retired 槽原类型非 float，重跑 bootstrap 会改写清单类型。未知参数同样走写盘（同 TMP-TLS-11）。
- 影响：一次性迁移工具若被当作常规校验/再生手段使用，会给出假信心或悄悄改清单。
- 建议：文件头明示「一次性、勿常规重跑」或登记进 registry 并把 --check 接入 J1；check 补重复/连续/retired 类型校验；写模式保留 retired 原 type。

### TMP-TLS-16 低 — push_via_api 新兜底只捕获 CalledProcessError
**【2026-12-29 复核已完成】** 已修（提交 `462ccaaf4` / `f46f1beca` / `7406e2098` 等；见 `low-tls-result.md`）。
- 文件：`tools/build/push_via_api.py:158-167`
- 证据：回退取 main 基线新增 try 后 rc=1 口径正确；但 sh_gh 还可抛 FileNotFoundError（gh 未装）、JSONDecodeError、KeyError（响应无 object.sha），两处查询均未捕获，仍裸 traceback（退出码非 0，不假成功）。
- 建议：统一捕获 (CalledProcessError, OSError, ValueError, KeyError) 给明确失败信息。

### TMP-TLS-17 低 — clean_and_organize 导入期 SystemExit 且异常被吞误诊
**【2026-12-29 复核已完成】** 已修（提交 `462ccaaf4` / `f46f1beca` / `7406e2098` 等；见 `low-tls-result.md`）。
- 文件：`tools/themes/resource_pipeline/clean_and_organize.py:31-54`
- 证据：`SOURCE_IMPULSE_DIR = _impulse_root()` 在模块顶层执行，未配 vars.impulse_root 时 import/--help 即 SystemExit（字符串消息 rc=1）；toolchain 导入/配置损坏的异常被 `except Exception` 吞掉后统一报「未配置」，误导排查；配置为相对路径时按 cwd 解析、不校验（存在性检查在 main 后段才有）。
- 建议：延迟到 main 内解析；异常信息带原原因；相对路径明确拒绝或锚定仓库根。

### TMP-TLS-18 低 — toolchain export_shell 新增 android 导出未转义、未验存在
**【2026-12-29 复核已完成】** 已修（提交 `462ccaaf4` / `f46f1beca` / `7406e2098` 等；见 `low-tls-result.md`）。
- 文件：`tools/lib/toolchain.py:454-460`
- 证据：`export ANDROID_NDK_ROOT="{value}"` 等四行直接拼双引号，value 含 `"`/`$()`/反引号时 eval 注入（与既有 tools/sdk/env 段同型，配置为本机文件，风险低）；路径不存在不进 broken 报告（tools 段有此机制，android 段没有），构建期才以难懂错误失败。env 已设时不覆盖的口径正确。
- 建议：统一 shell 转义（shlex.quote）；android 路径纳入 broken 检查。

### TMP-TLS-19 低 — Windows bat：PYTHON 带引号环境变量失效；vcvarsall 失败不查
**【2026-12-29 复核已完成】** 已修（提交 `462ccaaf4` / `f46f1beca` / `7406e2098` 等；见 `low-tls-result.md`）。
- 文件：`tools/build/windows/run_smoke_process.bat`、`run_smoke_relevant.bat`、`out_build_engine.bat`
- 证据：新写法 `"%PYTHON%"` 要求 PYTHON 环境变量不带引号且为单一可执行文件；旧口径 `set PYTHON="C:\...\python.exe"` 式带引号值或 `py -3` 式带参值都会拼成 `""C:\...""` 失败，且无文档说明契约变化。out_build_engine.bat 调 vcvarsall 后不查 ERRORLEVEL，VS 路径不对时继续跑 cmake，RC 只反映 cmake。
- 建议：注释写明 PYTHON 契约（无引号单路径）；vcvarsall 后 `if errorlevel 1 exit /b`。

## 计数

共 19 条：高 1（TMP-TLS-01），中 8（02、03、04、06、07、08、09、11），低 10（05、10、12–19）。

未发现：CI 削弱（纯新增、无 continue-on-error）、skip/quarantine 的无声扩大（唯一新增隔离登记完整且明示）、l10n/生成物新鲜度假绿（实跑判红路径与接线均成立）、清单与生成物当前不一致（双 --check 均绿）。

---

# installer/ 改动审查（2e04db04..b383153f）

- 范围：`git diff 2e04db04..b383153f -- installer/`，实际 **9 文件**（任务单说 10，diff 为 9：packkit/toolchain_bridge.py、packkit/windows/driver_payload.py、packkit/windows/signing.py、shared/version_resolver.py、windows/custom_installer/bootstrapper/bootstrapper.cpp、wizard/lib/src/args.dart + 3 个测试文件），+240/−18。HEAD 已核 `b383153f`。
- 方法：逐文件 diff + 关键文件全读（driver_payload、signing、toolchain_bridge、version_resolver、args.dart、bootstrapper 相关段、payload.py/modes.py 调用方）；version_resolver 用法错误实跑验证。只读，未改仓库。
- 计数：**中 2、低 4、信息 1**。无高。

## 结论先行（重点项核对）

- **.cat 签名者校验未被削弱**：本区间未触 `check_driver_payload_signed`（signing.py:161-261，验 dest 内全部 .cat、签名者+状态+随包 .cer 指纹一致，HashMismatch 等完整性状态无条件拒）；`stage_driver_files` 组装后验 dest 全貌不变（driver_payload.py:225）；warn_only 仍仅 staging（modes.py:125）与显式 `--allow-unsigned-driver`，发行/verify 路径 warn_only=False（modes.py:103）。signing.py 本轮只改 signtool 兜底根目录推导，找不到仍 `die`（signing.py:419），fail-closed。
- **projectM 缺桥拒包未被削弱**：`packkit/windows/projectm.py`、`payload.py`、`modes.py` 本区间零改动；projectm.py 的缺 SDK/缺桥/落盘核对 SystemExit 门原样。toolchain_bridge.py 本轮仅注释改字。
- **payload 单一真相未被削弱**：complete_payload_tree/stage_driver_files 组装逻辑未动，仅 devcon 的 WDK 查找来源从硬编码盘符改为 toolchain/环境变量推导（见 TMP-INS-03/05 的附带问题）。
- **L-15 主修正确**：bootstrapper 本地判卸载时无条件补 `--mode uninstall`（已有精确对才跳过）、向导卸载单调、`--mode --uninstall` 不再吞开关——任务单点名的两处分脑已闭合。残余同类路径见 TMP-INS-01/04。
- **INS-19 主修正确**：`--get`/`--check-tag` 缺值或后跟选项时明确报错 rc=1，不再 IndexError/误报未知变量。残余用法错误面见 TMP-INS-02。

---

## TMP-INS-01（中）L-15 残余分脑：尾部悬空值选项吞掉补的 `--mode`；值位置的 `--mode uninstall` 让 HasModeUninstall 误判已有
**【2026-12-29 复核已完成】** 已修（提交 `7406e2098` / `d1a91b00` 等；见 `low-tls-result.md`）。

- 位置：`installer/windows/custom_installer/bootstrapper/bootstrapper.cpp:923-932`（HasModeUninstall）、`:1172-1190`（direct 通道 tail 原样拼入、末尾补对）；`installer/windows/custom_installer/wizard/lib/src/args.dart:172-210`（值选项无条件 `i++`）。
- 证据：
  1. 悬空值选项：以 uninstall.exe 提权直启、命令行尾部是悬空值选项，如 `uninstall.exe --silent --setup-exe`。bootstrapper 判 uninstall=true（基名），cmd 拼成 `wizard --silent --setup-exe --mode uninstall --uninstall-dir "..." ...`。向导解析 `--setup-exe` 时 valueAfter 见 `--mode` 返回 null，但 case 内无条件 `i++`（args.dart:174）把 `--mode` 跳过，`uninstall` 成裸 token 被忽略 → 向导进**安装**流程（且 silent），bootstrapper 却走受保护卸载清单路径。`--payload-off/--session-dir/--uninstall-dir` 等任一值选项悬空在 tail 尾部同理。
  2. 值位置假对：`uninstall.exe --setup-exe --mode uninstall`。ParseElevationArgs 把 `--mode` 当 --setup-exe 的值跳过、`uninstall` 裸 token 忽略，本地靠基名判卸载；HasModeUninstall 只扫 token 相邻对（bootstrapper.cpp:928-930），不区分该对是否处于值位置，误判「已有」而不补；向导侧 `--setup-exe` 的 `i++` 同样吞掉 `--mode` → 安装。两条都是 L-15 声称闭合的「bootstrapper 卸载 / 向导安装」分脑，只是换了触发形状。resume 通道因 allowlist 转发不受影响，暴露面在 direct 通道（提权直启 uninstall.exe 时后果最重：静默重装代替卸载）。
- 影响：卸载入口在构造参数下执行安装；提权态下向导 validateProtectedSession 仍通过（setupExe 在受保护 session 内），无第二道门拦模式分脑。
- 建议：根修在向导侧——所有值选项 valueAfter 为 null 时不 `i++`（与本轮 --mode 修法同式，见 TMP-INS-04），两条路径同时闭合；bootstrapper 侧再把补的 `--mode uninstall` 插到 tail 之前（向导卸载单调、后置 --mode install 翻不回去），或让 HasModeUninstall 按值选项跳过语义扫描。补矩阵用例：悬空值选项、值位置假对（见 TMP-INS-06）。

## TMP-INS-02（中）version_resolver 用法错误仍 fail-open：未知选项/拼写错误静默 rc=0 打印 export
**【2026-12-29 复核已完成】** 已修（提交 `7406e2098` / `d1a91b00` 等；见 `low-tls-result.md`）。

- 位置：`installer/shared/version_resolver.py:74-92`（main 分派）。
- 证据：实跑验证（HEAD b383153f）：
  - `version_resolver.py --chek-tag v0.0.0` → 打印四行 export，**rc=0**（拼写错误的 --check-tag 被当作无参模式，标签校验根本没跑）；
  - `version_resolver.py --json --get` → rc=0（--json 分支优先，--get 缺值不报错）；
  - `version_resolver.py --get AURADSP_TAG extra-junk` → rc=0，多余位置参数被忽略。
  本轮 INS-19 只修了「已知 flag 缺值」；未知 flag、互斥组合、多余参数仍不设防。该脚本自述为「发行门禁的一部分」（version_resolver.py:17），门禁脚本对拼写错误 fail-open 是最不该有的方向——CI/打包脚本里 `--check-tag` 一旦打错，标签与 pubspec 不一致也照样放行且日志看似正常。
- 影响：发行标签校验可被一字之差静默绕过（非攻击面，是事故面）；与 INS-19 的修复意图（用法错误必须明确报错）未闭合。
- 建议：main 改严格分派：argv 为空→export；恰为 `[--json]` / `[--get, key]` / `[--check-tag, tag]` 三种形状，其余一律 `error: 未知参数/用法` rc=1。测试补未知 flag、组合、多余参数三例。

## TMP-INS-03（低）driver_payload 的 Kits 目录推导无回落链、且与 signing 的根目录语义不一致
**【2026-12-29 复核已完成】** 已修（提交 `7406e2098` / `d1a91b00` 等；见 `low-tls-result.md`）。

- 位置：`installer/packkit/windows/driver_payload.py:105-128`（_windows_kits_tools_dir）；对照 `installer/packkit/windows/signing.py:391-419`（_resolve_signtool 第 3 步）。
- 证据：
  1. 无回落链：toolchain 登记了 windows_sdk_root 就直接 `return Path(sdk_root)/"Tools"`（:115-118），不验存在性；登记过期/指错时 find_wdk_devcon 返回 None、调用方 die，哪怕 %ProgramFiles(x86)% 默认位置明明有 devcon。signing 侧是把 toolchain/env/pf86 三根**累积**逐个试（signing.py:392-418），一处坏不堵死。WindowsSdkDir 环境变量同理遮蔽 pf86 兜底（:120-122）。
  2. 根语义不一致：signing 对根做 `root if root.name=="10" else root/"10"` 归一（:415），即登记 `...\Windows Kits` 或 `...\Windows Kits\10` 都能用；driver_payload 假设登记必含 `10`（直接拼 Tools）。同一份 toolchain 登记若写 `...\Windows Kits`，signtool 找得到、devcon 找不到（去 `Windows Kits\Tools` 而非 `Windows Kits\10\Tools`）→ 打包 die。toolchain.json 里 windows_sdk_root 现为空、无示例钉死形式，歧义真实存在。（注：tc.sdk() 本身已回落 WindowsSdkDir 环境变量，:120-122 的 env 分支实际冗余，无害。）
- 影响：fail-closed（die 不出包），不产坏包；代价是换机/登记漂移时打包无谓中断，且报错不提示「登记路径下无 Tools、默认位置有」。
- 建议：与 signing 同式：候选根列表累积 + `10` 归一，逐个验 `Tools` 目录存在再返回；或抽共用 helper 消除双份推导。

## TMP-INS-04（低）wizard 参数解析：L-15 修法只修了 --mode，其余值选项仍吞开关；`--mode /silent` 吞静默开关
**【2026-12-29 复核已完成】** 已修（提交 `7406e2098` / `d1a91b00` 等；见 `low-tls-result.md`）。

- 位置：`installer/windows/custom_installer/wizard/lib/src/args.dart:152-155`（valueAfter 只拒 `--` 前缀）、`:172-210`（八个值选项 case 无条件 `i++`）。
- 证据：`--session-dir --silent`、`--payload-off --uninstall` 等：valueAfter 返回 null 但仍 `i++` 跳过下一 token，开关被吞（与旧 --mode 吞 --uninstall 同一 bug 类，本轮只修了 --mode 一处）。另 valueAfter 不拒 `/` 前缀：`--mode /silent` 把 /silent 当 mode 值消费，静默丢失（bootstrapper resume 通道不转发 --mode install、/silent 单独转发，故仅 direct 通道暴露）；`--setup-exe /S` 同理把 /S 当路径（后置权威 --setup-exe 覆盖，无实害）。
- 影响：多数被吞的是 silent/keep-data 类开关，后果为交互行为偏差；吞 --uninstall/--auto-uninstall 时与 TMP-INS-01 叠加成分脑。bootstrapper 后置追加的权威参数（setup-exe/payload/session/protected）因 last-wins 不受影响，这点设计是对的。
- 建议：八个值选项统一「valueAfter 为 null 不跳 token」；valueAfter 同时拒 `/silent`、`/S` 形态（或拒以 `/` 开头且命中已知开关表的值）。

## TMP-INS-05（低）devcon/signtool 来源改为环境/配置推导后仍无 Authenticode 核验
**【2026-12-29 复核已完成】** 已修（提交 `7406e2098` / `d1a91b00` 等；见 `low-tls-result.md`）。

- 位置：`installer/packkit/windows/driver_payload.py:92-148`（find_wdk_devcon/_ensure_devcon 直接 copy2 进载荷）；`installer/packkit/windows/signing.py:402-419`（pf86 环境推导兜底）、`:505-540`（sign_file 只认 signtool rc=0）。
- 证据：随包 devcon.exe 在装机时以管理员权限运行（install_vaio 创建设备节点），但打包全程不验其签名——.cat 签名门只覆盖驱动目录文件，devcon 不在 .cat 内。此前来源是硬编码 Kits 路径或驱动构建目录；本轮新增 toolchain 登记（仓库内 toolchain.json 可改）/WindowsSdkDir/ProgramFiles(x86) 环境变量三条可配置来源，任一被指向可写目录即可把任意 exe 塞进发行包的 driver/。同理 signtool 可由环境推导命中，sign_file 签完不复验产物签名者，假 signtool 返回 0 即「签名成功」。
- 影响：需先能控制构建机环境/仓库配置才可利用，属供应链纵深问题而非现行漏洞；但与 .cat 门的严格程度不对称——驱动本体验到指纹级，随包提权工具零核验。
- 建议：devcon 拷入前用现成 authenticode_info 验 Status=Valid（或签名者为 Microsoft）；sign_file 成功后对产物做一次 authenticode_info 复验签名者指纹与 pin 一致。成本低、都在现有函数面上。

## TMP-INS-06（低）本轮测试的判读口径留有同类盲区
**【2026-12-29 复核已完成】** 已修（提交 `7406e2098` / `d1a91b00` 等；见 `low-tls-result.md`）。

- 位置：`installer/tests/test_setup_elevation_integrity.py` 本轮矩阵（`r.stdout.count("--mode uninstall") == 1`）；`installer/tests/test_version_resolver_unit.py`（全文件）；`wizard/test/wizard_logic_test.dart` 本轮新增两例。
- 证据：① 卸载矩阵用子串计数判「向导侧同一结论」，不实际喂向导解析器——TMP-INS-01 的悬空/值位置两形状子串计数都为 1、会假绿，矩阵也未含这两形状；② version_resolver 测试未含未知 flag/组合/多余参数（TMP-INS-02 正是漏网形状）；③ wizard 测试未含其它值选项吞开关、`--mode /silent`（TMP-INS-04）。
- 影响：三处修复的回归网都只罩住已修形状，同类残余无网。
- 建议：矩阵增悬空值选项与值位置假对两例，并把 harness 输出的命令行 token 喂 SetupArgs.parse 断言 mode（或等价的跨侧一致性断言）；version_resolver/wizard 按 TMP-INS-02/04 补例。

## TMP-INS-07（信息）ENVCFG-1 口径与实现仍有距离，注释信息量被削
**【2026-12-29 复核已完成】** 信息项，无需代码改动；注释口径已随文档订正。

- 位置：`installer/packkit/toolchain_bridge.py:10`、`installer/packkit/windows/signing.py:368`（注释把硬编码路径改成「Windows Kits 安装目录」）；`driver_payload.py:108-109` 注释称「不写死盘符与版本目录」，实现仍拼 `"Windows Kits"/"10"/"Tools"`（:125），signing 同（:408）。
- 证据：本轮改动实质是「盘符改由环境变量推导」，`Windows Kits\10` 段仍写死——对当前 SDK 布局合理，但注释「工具链信息只在 toolchain.json」与保留的 pf86 兜底推导不完全相符；两处历史注释把具体旧路径抹成泛称，后人查 r52 类事故时少一分线索。
- 影响：无功能影响；文档口径小漂移。
- 建议：注释改述为「盘符不再写死，Kits\10 段为默认布局兜底」即可，不必动代码。

---

## 未发现问题（已核）

- bootstrapper 提权/完整性链本轮未动且复核无恙：resume 要求提权+双 SHA256 pin+发布者 pin 验签、受保护 session、allowlist 转发、manifest/resume 状态拷入受保护区并复算摘要，均 fail-closed；HasModeUninstall 本身无内存/句柄问题（CommandLineToArgvW 失败返回 false → 补对，方向安全）。
- wizard 提权校验（validateProtectedSession，args.dart:83-140）未被本轮改动削弱：令牌提权态为准、setupExe/resume 必须在受保护 session 内、owner/DACL/finalPath 三重核对原样。
- signing pf86 兜底顺序（toolchain → env → pf86）与版本目录取最高版的既有语义一致；ProgramFiles 兜底在 64 位机指错目录时只是找不到→die，不会误取。
- version_resolver option_value 对以 `-` 开头值的拒绝无误伤：变量名与 vXX.XX.X 标签均不以 `-` 开头。

---

# test/ 改动审查（2e04db04..b383153f）

- 范围：`test/` 121 文件（118 改 + 3 新增），+1535/−240。HEAD `b383153f`，只读审查，未实跑 smoke（无引擎产物实测，结论为 diff 全量 + 源码静态推导）。
- 方法：全量 diff（3606 行）落盘后分批 grep（skip/SKIP、tolerance/epsilon/abs、assert/check 删除行、比较运算符与阈值数字变化），删除行逐条清点（除 resolve→require 机械替换外全部逐条核），非平凡文件（>4 行变更，33 个）逐个看 hunk；88 个平凡文件为 resolve→require 一行替换，另做模式分类全量核（见 TMP-TST-02/03）。新钉值回引擎源码/commit 核依据。
- 计数：**13 条（高 3 / 中 5 / 低 5）**。

## 总评（先说结论）

- **容差放宽：未发现既有断言容差被放宽凑绿。** 全部阈值变化均为语义换钉且多数变严（见文末「已核无问题」）；新增断言里有几处判据偏松（TMP-TST-06/07/11），属新断言强度问题，非旧断言弱化。
- **skip 扩大：有，且是本轮最大面。** C3 把 106 个脚本的引擎缺失从崩溃/FAIL 改为整脚本 SKIP(rc=2)，方向与 `_skip.py` 约定一致、且有 `--strict-env-skip` 兜底；但 blanket 替换误伤三类：断言之后才 require（失败被 SKIP 吞，TMP-TST-02）、`os.environ.get` 急切求值使显式覆盖失效（31 文件，TMP-TST-03）、仓内夹具/源码缺失也 SKIP（TMP-TST-06）。
- **契约同步：大部真实**（矩阵系数、reverb 2ch 路径、comp 频率轴 13600→3400、timeconstant 退役、telemetry v9、APO v22 均有引擎依据）；**两处未跟上 Phase 0 真多声道粘滞路由**（TMP-TST-01/09），其中 limiter 一处静态推导为 HEAD 必红。

## 发现

### TMP-TST-01 [高] limiter 中置保持窗用例与 Phase 0 粘滞路由冲突，静态推导 HEAD 必红
**【2026-12-29 复核已完成】** 已修（提交 `7406e2098` / `1f76620d0` / `f46f1beca` 等；见 `low-tls-result.md`）。
- 文件：`test/smoke/smoke_limiter_final_gate.py:277,383-384`（[7] 段 b1e52f82 加入，早于 12-22 Phase 0）
- 证据：`CENTER_ON=[0.5,0.5,0.5,0,0,0]`（FL/FR/C 有源）喂 mode=0 6ch。Phase 0 后 `mx_has_true_multichannel`（`engine/chain/engine_chain.cpp:1744`，FL/FR 外任一声道 >1e-4）检出真多声道并粘滞（`engine/auradsp_engine.cpp:661-664`），整流走离散链。随后 CENTER_OFF 块粘滞保持离散，中置输出恒 0——而 `:383-384` 断言「保持窗内前 20 块中置仍在回填 `all(v>0)`」，必假。b383153f 改了 config/reverb/wp0/mc_comp_rate 的 Phase 0 同步，未动本文件。
- 影响：该 smoke 在 HEAD 上应为红（或从未在 Phase 0 后实跑）；且 P1「中置有源」组实际测的是离散链限幅，不再是注释声称的矩阵上混感知检波（`center_follows`），fill=1 组才是真矩阵覆盖。门禁要么红着被忽略、要么绿着测错对象。
- 建议：实跑确认；保持窗/瞬态序列改用纯立体声源 + upmix_fill 构造回填，或明确改钉离散语义并把矩阵 P1 只留 fill=1 与立体声源回填路径；注释同步 Phase 0。

### TMP-TST-02 [高] 3 个脚本 require_engine_lib 在断言之后，引擎缺失时已发生的 FAIL 被 SKIP(rc=2) 吞掉
**【2026-12-29 复核已完成】** 已修（提交 `7406e2098` / `1f76620d0` / `f46f1beca` 等；见 `low-tls-result.md`）。
- 文件：`test/smoke/smoke_g7_2_bridge_abi.py:86-87`（[A] abi_consistency 断言在 :76 先行）、`test/smoke/smoke_vaio_channel_mode.py:177,179`（桥活体约 20 条 check 在 :123-171 先行，注释自称「活体段缺失时自 SKIP」为部分跳过）、`test/smoke/smoke_d2_rt_drain.py:271`（[A]/[B] 断言先行，require 在 [C] 段内）
- 证据：`require_engine_lib()` 缺失即 `SystemExit(2)`（`test/engine_artifact.py:196-213`）；runner 把 rc=2 计 SKIPPED。前段 check 已记入 FAIL 列表但进程以 2 退出，失败永不落到 exit 1。全量核：require 在首条 check 之后的仅此 3 个。
- 影响：引擎未构建 + 前段真失败 = 报告 SKIPPED，假绿面虽窄但正是 skip 契约要防的形态；`smoke_skip_contract.py` 本轮新增检查未覆盖此形态（TMP-TST-12）。
- 建议：这 3 个恢复 `resolve_engine_lib()` + 段内部分跳过（engine_artifact docstring 本就如此要求：「需要自己处理缺失（部分段落跳过）的脚本继续用 resolve」），或 require 前先结算 FAIL 列表。

### TMP-TST-03 [高] 31 个脚本 `os.environ.get("AURADSP_DLL", EA.require_engine_lib())` 急切求值，显式覆盖被绕过
**【2026-12-29 复核已完成】** 已修（提交 `7406e2098` / `1f76620d0` / `f46f1beca` 等；见 `low-tls-result.md`）。
- 文件：31 个（`smoke_config_and_matrix.py:27`、`smoke_mc_comp_rate.py:40`、`smoke_limiter_final_gate.py:48`、`smoke_reverb_boundary.py:29` 等，全量清单见审查记录；含 3 个多行写法 e4/mc_channel_levels/rt_vendor_flags）
- 证据：Python 先求值默认参再调 `get`，故即使 `AURADSP_DLL` 已指向有效产物，`require_engine_lib()` 仍执行：构建真相源缺失 → SKIP(2) 退出，覆盖永不生效；`AURADSP_ENGINE_DLL`（require 的默认 env 名，与脚本的 `AURADSP_DLL` 不同名）错位 → FAIL(1) 退出。附带：`smoke_config_and_matrix.py:28-30`、`smoke_multichannel_discrete.py:33-35`、`smoke_filter.py:23-24` 的 `C:/AuraDSP` 回退分支成死代码；artifact announce 日志也会打印未被采用的路径，误导判读。
- 影响：用 env 指定产物跑 smoke 的既有工作流（宾机/交付目录）在真相源缺失时整批 SKIP——正是「测了个寂寞还报跳过」；与 C3 意图（缺失才跳）相悖。
- 建议：统一改 `os.environ.get("AURADSP_DLL") or EA.require_engine_lib()`（test_editor_size_c4 已是此式）；删死回退或恢复其可达性；skip_contract 加一条模式扫描防复发。

### TMP-TST-04 [中] 新增 smoke_latency_components 未走 C3 口径且覆盖面虚标
**【2026-12-29 复核已完成】** 已修（提交 `7406e2098` / `1f76620d0` / `f46f1beca` 等；见 `low-tls-result.md`）。
- 文件：`test/smoke/smoke_latency_components.py:19,24-31,40`；登记 `test/runner.py:387`（PLATFORM_WINDOWS）
- 证据：① 用 `resolve_engine_lib()` 而非 require：缺失时 DLL=None，`ctypes.CDLL(None)` 在 Linux 加载主程序、随后取导出 AttributeError 崩溃判红——与本轮 C3 统一口径相悖（新文件反而漏改）。② 登记 WINDOWS-only，但被测 API 跨平台，Linux CI 永不跑。③ `NONZERO` 12 项中 convolver/ddc/crossfeed/arbmag/spatial/tube 在 `make()` 里全关，实际只验 rc=0 且值为 0；真正钉死的只有 comp/limiter/haas 三个值，bass/reverb/exciter 只靠 sum==aggregate（两边同源常量，错值同错不露馅）。④ `ZERO` 11 项多在关闭态下测「已知零」，未验启用态仍为零。
- 影响：分组件延迟的交叉校验强度远低于文件头宣称（「12 个非零组件之和」）；Linux 侧零覆盖。
- 建议：改 require + 移 PLATFORM_ANY；crossfeed/arbmag/spatial/tube 逐个启用钉非零值，ZERO 组启用态复测。

### TMP-TST-05 [中] 新增 smoke_vst2_cancel_contract 登记平台与扫描强度双弱
**【2026-12-29 复核已完成】** 已修（提交 `7406e2098` / `1f76620d0` / `f46f1beca` 等；见 `low-tls-result.md`）。
- 文件：`test/smoke/smoke_vst2_cancel_contract.py:11,34,50-52,65-76`；登记 `test/runner.py:404`（PLATFORM_WINDOWS）
- 证据：① 文件头自称「纯源码扫描，任意平台可跑」，却登记 WINDOWS-only，Linux CI 不跑——与 runner 注释「纯源码门应入 PLATFORM_ANY」相悖。② activate 不变量只查全文件子串 `m_active.store(wasActive`，不定位 activate 的 CancelledBeforeStart 分支（该串出现在任何函数都算过）。③ unload 只查 PROCESS_END，文件头承诺的 SUSPEND_RESUME(0) 未查。④ 反向自检只破坏 activate/unload 两条，deactivate 取消 return 无反向样本。
- 影响：M-16/RV18-ENG-12 的常驻门禁在主 CI 平台缺席，且扫描器对三条不变量中两条半是弱定位。
- 建议：移 PLATFORM_ANY；activate 限定函数体切片、unload 补 SUSPEND_RESUME、deactivate 补反向自检。

### TMP-TST-06 [中] 新增 smoke_apo_multichannel：仓内夹具缺失判 SKIP + 容差偏松
**【2026-12-29 复核已完成】** 已修（提交 `7406e2098` / `1f76620d0` / `f46f1beca` 等；见 `low-tls-result.md`）。
- 文件：`test/smoke/smoke_apo_multichannel.py:31-33,133,138-156`
- 证据：① 夹具 `app/auradsp_app/test/fixtures/apo_multichannel_generated.eel` 是仓内已提交文件，缺失属仓库损坏，却 `sys.exit(2)` 计 SKIPPED（同型：smoke_vst2_cancel_contract 源码缺失 SKIP）。② 相对增益容差 ±1.0 dB、绝对电平 ±15%：夹具是 1kHz 中心 peaking、稳态 RMS，理论误差应 ≪0.1 dB；±1 dB 放行如 C 段 −5 dB（增益误差约 12%）的生成器回归。③ 绝对电平只查 8ch，6ch/4ch 只查相对值——切声道后 all 段整体丢失、只剩 C/RL 相对差时仍绿。
- 影响：生成器/槽位映射回归的检出灵敏度被容差吃掉大半；夹具被误删时门禁静默跳过。
- 建议：夹具缺失改 FAIL(1)；容差收至 ±0.25 dB / ±5% 并说明依据；6ch/4ch 补绝对电平。

### TMP-TST-07 [中] smoke_mc_comp_rate 新增判据两处 70% 相对差 + autogain 无绝对下限
**【2026-12-29 复核已完成】** 已修（提交 `7406e2098` / `1f76620d0` / `f46f1beca` 等；见 `low-tls-result.md`）。
- 文件：`test/smoke/smoke_mc_comp_rate.py:265,358,380`
- 证据：2ch mode=1 与 mode0→1 切换两条新断言相对差判据 `<0.70`，同文件其余率一致性判据为 `<0.30`，无注释说明为何放宽一倍多（p48≈0.1 时 p96 到 0.17 仍过；靠 `<0.35` 绝对门兜底才不至于放行旧错位 0.465）。autogain 只查 `auto_on > auto_off*1.5`，无绝对电平下限，off 近零时微小噪声级 on 也能过。
- 影响：新覆盖（2ch 工作率、模式切换重提交、MC autogain）的判别力弱于同文件既有标准。
- 建议：70% 改 30% 或注释实测离散度依据；autogain 补 on 的绝对区间。

### TMP-TST-08 [低] smoke_apo_param_layout 变异夹具的 layout 等式近乎同义反复
**【2026-12-29 复核已完成】** 已修（提交 `7406e2098` / `1f76620d0` / `f46f1beca` 等；见 `low-tls-result.md`）。
- 文件：`test/smoke/smoke_apo_param_layout.py:184-233`（`check_manifest_slot_mutations`）
- 证据：`generator.layout(capacity)` 只依赖 capacity（`tools/gen/gen_apo_param_layout.py:508-527`），而 capacity 不变已在前一条 check 钉死，故 `:208,232` 两条「偏移不变」不提供新信息；真正该验的「其余既有槽号/生成物偏移全不变」只抽查 415/416/418 三槽，未比对全表或生成产物。另硬编码 416/417/418/480，下一个参数追加即需改测试（属钉值，可接受但应注释）。
- 影响：B2 稳定槽位契约的变异覆盖比宣称薄；槽位整体平移类回归靠生成器 --check 漂移门兜底，非本夹具。
- 建议：变异前后全槽 `(slot,id,state)` 逐项比对，或对生成 C/Dart 文本做偏移行 diff。

### TMP-TST-09 [中] smoke_liveprog 8b 前提被 Phase 0 改写，期望值仍按矩阵上混公式钉
**【2026-12-29 复核已完成】** 已修（提交 `7406e2098` / `1f76620d0` / `f46f1beca` 等；见 `low-tls-result.md`）。
- 文件：`test/smoke/smoke_liveprog.py:157-173`
- 证据：6ch 全声道喂 0.3、mode 默认 0，Phase 0 后属真多声道走离散链；注释与期望 `c6 == 0.85*sqrt(2)` 明确来自矩阵上混 `C=0.7071*(L+R)` 回填。离散链下 liveprog 只改 spl0/spl1 时 C 应为脚本外直通/他值，与 1.202 无关。本轮 b383 未同步此文件（改动在 b1e52f82）。
- 影响：与 TMP-TST-01 同型：要么 HEAD 红、要么 MC liveprog 语义恰好凑出该值而注释前提已假。静态无法定罪 MC 脚本 spl2 语义，故列中。
- 建议：实跑确认；改喂纯 FL/FR 立体声源保矩阵前提，或按离散语义重钉 C 期望并改注释。

### TMP-TST-10 [低] smoke_plugin_scan_host_isolation 放行 start(allowScanOnly) 但不钉其赋值语义
**【2026-12-29 复核已完成】** 已修（提交 `7406e2098` / `1f76620d0` / `f46f1beca` 等；见 `low-tls-result.md`）。
- 文件：`test/smoke/smoke_plugin_scan_host_isolation.py:73-78`
- 证据：旧钉 `start(true)` 改为 `start(true) or start(allowScanOnly)`，但不查 `allowScanOnly = (bits==32) || deepScanHostEnabled()`（`engine/plugins/driver/plugin_scanner.cpp:555`）。赋值被改成恒 false 时扫描 client 永不拉起，本门禁仍绿。反向自检的改进（真判别器）本身是好的。
- 影响：ENG-13 语义只钉了变量名。
- 建议：补查赋值表达式子串或 bits==32 分支。

### TMP-TST-11 [低] smoke_comp 新增 scHpf 连续性判据偏松
**【2026-12-29 复核已完成】** 已修（提交 `7406e2098` / `1f76620d0` / `f46f1beca` 等；见 `low-tls-result.md`）。
- 文件：`test/smoke/smoke_comp.py:259-264`
- 证据：190/210Hz 峰值差 `<0.25`（输入幅值 0.5，即容忍 50% 阶跃）、下限 `>0.02`。目的是防硬门 97dB 阶跃，该判据能抓极端阶跃，但中度不连续（如一侧多压 6dB）可过。属新增断言，非旧断言弱化。
- 建议：按实测值收紧至差 `<0.1` 量级并记录实测。

### TMP-TST-12 [低] smoke_skip_contract 新增检查为子串计数，未覆盖本轮新 skip 形态
**【2026-12-29 复核已完成】** 已修（提交 `7406e2098` / `1f76620d0` / `f46f1beca` 等；见 `low-tls-result.md`）。
- 文件：`test/smoke/smoke_skip_contract.py:119-128`
- 证据：ASRC 检查数 `return 1  # RV18-TLS-02` 注释串 ≥3，注释保留而逻辑回退时仍绿；未扫描 TMP-TST-02（require 在断言后）、TMP-TST-03（env.get 急切求值）、仓内文件缺失 SKIP 三种本轮实际出现的形态。
- 建议：三形态各加一条模式扫描 + 反向自检（与本文件既有风格一致）。

### TMP-TST-13 [低] runner 缩进破坏与过期标签（可读性/判读误导）
**【2026-12-29 复核已完成】** 已修（提交 `7406e2098` / `1f76620d0` / `f46f1beca` 等；见 `low-tls-result.md`）。
- 文件：`test/runner.py:892-893`（两行清单项丢缩进，语法合法但与上下文不一致，易在后续编辑中误判层级）；`test/smoke/smoke_asio_driver_channel_map.py:204-205` 标签仍称「incl. LFE passthrough」而矩阵用例 LFE 已喂 0（LFE 直通实际由 :210-214 离散用例精确覆盖，标签误导）；`smoke_g7_2_bridge_abi.py:85-88` 与 vaio 同型重复 require 两次、候选列表成摆设。
- 建议：顺手修缩进与标签；候选列表去重。

## 已核无问题（容差/删除/换钉逐条结论）

- **既有容差放宽：无。** 全部比较式变化清点后，变松的只有语义换钉：config_and_matrix 的 SL/SR 由「>1e-4 非零 + FL 折入」改为「精确 0.5±1e-5 + FL 严格静音」（变严，Phase 0 依据 `engine_chain.cpp:1739-1752`）；asio_driver SL 由折入区间改为 SL 0.05±0.005 且 FL<0.005（变严）；cross_system `lat>=0`（c_uint32 恒真）改 ≤65536/声明值精确比对（上限与 `delay_line.h:12 kMaxDelay` 一致，变严）；iir_shadow 由「载入次数==1」改位置判别 + 三条反向自检（P-106 复核循环使次数恒为 2，位置才是契约，合理）；spatial_fdn 子串改整词 + 反向自检（防 late_send 误报，合理）；plugin_scan/chain_order 反向自检由字面量自比改真判别器（变严）。
- **断言删除：无裸删。** 删除行全量清点：LFE 逐样本直通在 config_and_matrix 同文件 :321/:504 仍覆盖、asio channel_map 离散用例精确覆盖；comp.timeconstant set/get 改「set 必须拒绝」（参数表已无此 id，e5f5b072 退役，真实）；comp_race/rt_vendor_flags 移除 timeconstant/gain 交替设置有注释实测依据（-5.7% vs 10% 判据），判据本身未动；convolver/plugin_arch/plugin_host 的「缺失 FAIL」改 SKIP 属 C3 口径（见总评，strict 兜底）。
- **新钉值依据：** 矩阵系数 C=(L+R)k、BL/BR=(L−R)×0.5 与 e69854cd 引擎实现逐项一致；reverb/wp0 2ch→vendor 与 `reverb_path_kind`（count≤2 返回 0）及 process_impl `multichannel=ch>2` 一致；comp 作用中心 13600→3400 与 c7b01eda 频率轴去 0.25 一致（binaural 文件头注未同步更新，小瑕疵）；chain_meter 22/23/30/31 由 −120 改 0.0 与 P-103 逐段 GR 槽一致（`engine_viz.cpp:263-288`）；telemetry v8→v9/1912→1944、APO 块 v22/容量 480/deesser.threshold@417 均有对应引擎/生成器改动且双侧交叉断言；deesser.threshold 默认 −26/钳位 −48..−6/NaN·Inf 拒绝为新增真实覆盖；limiter [7] 的 P2 与 fill=1 组判据扎实（0.05dB 同路比对），问题仅在 P1 前提（TMP-TST-01）。
- **新增 3 文件总评：** apo_multichannel 槽位语义覆盖真实但容差松（TMP-TST-06）；latency_components 交叉校验方向对但启用面不足（TMP-TST-04）；vst2_cancel_contract 反向自检意识好但平台登记与定位弱（TMP-TST-05）。三者均已登记进 runner 清单（无「写了不跑」），apo_multichannel 登记 PLATFORM_ANY 正确。

---

> **2026-12-26 路径/命令口径更新**：`tools/build/{fetch_via_api,push_via_api,download_release}.py` → `tools/remote/`；`tools/build/{patch_flutter_tester_profiler,scan_engine_strings}.py` → `tools/probes/`；`tools/build/build_watch_dex.py` → `installer/build/android/build_watch_dex.py`；`tools/themes/resource_pipeline/build_packages.py` → `installer/build/resources/build_packages.py`（旧路径保留薄壳转发）；`sync_artifacts.py`、`verify_dll_copies.py`、`win_env_sanitize.py`、`progress_ui.py` 四个共享 helper 保留在 `tools/build/`。三端命令统一为 `build --platform <p>` / `pack --platform <p>`（`build-<p>` / `pack-<p>` 为等价别名），一键构建并打包统一 `pack --platform <p> --build`；`--config` 三端同名同义；Android HAL 由构建层自动构建；`build-windows --package` 仅遗留兼容。详见 `docs/10-架构/三端构建命令统一与README口径规范-2026-12-26.md` 与 `docs/10-架构/构建打包命令与参数总表-2026-12-26.md`。本文原文保留作历史记录。
