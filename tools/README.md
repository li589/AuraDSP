# tools/ — 开发辅助工具与小组件

> **职责边界（铁律）**：
> - `tools/` = 开发调试辅助工具、生成器、诊断探针、一次性取证脚本；
> - `test/` = 全量测试套件（`test/smoke/` 引擎烟囱、`test/ui/` 置顶 UI 自动化、`test/data/` 测试数据）。
>
> **二者的判据**：有断言、能无人值守跑完、用于回归门禁 → 进 `test/` 并**必须登记 `test/runner.py`**；
> 只做观测/取证/生成、需要人工参与 → 留 `tools/`。
>
> **目录**：`bin/` 可重复运行的工程工具；`probe/` 一次性诊断探针（用完即归档）；
> `calibration/`、`resource_pipeline/` 主题工具；`windows/` Windows-only 构建/同步/远程入口
> （根级同名文件是薄转发，原命令行不变）；`remote/` VM 远程执行/同步助手（2026-11-18 r51 自根目录归入）；
> `debug/` 调试体系（自有 README）；`archive/` 过程产物（gitignored）。
>
> **根级文件口径（r51 登记）**：根级 `.ps1`/`.bat` 与 `perf_regression.py` 均为 M5 薄转发，
> 实现在 `windows/`；四个生成器（`gen_apo_param_layout.py`、`gen_param_contract.py`、
> `gen_theme.py`、`l10n_cjk_scan.py`）与 `sync_artifacts.py`（实现本体）被构建/测试/打包链
> 多处引用（7–18 处），**就地保留不迁移**，引用面收敛后再议。
>
> **构建与打包的边界（2026-12-09 登记）**：发行打包/发布编排只在
> `installer/`（packkit + `release.py`），tools/ 不产发行物；
> `windows/build_windows.ps1` 是开发循环的构建+测试+staging 同步
> 编排，与发行打包是两回事，不要再问「为什么不在 installer」。
> `Emergency_Fix_Audio.cmd` 是面向用户的音频急救工具，根级直达是
> 刻意落位（内容被 `test/smoke/smoke_remote_tooling.py` 钉住），
> 不按杂物处理。远程长任务一律走 `remote/agentd/`（见其 README）。

---

## 1. 构建与工程（`bin/`）

| 工具 | 用途 |
|---|---|
| `bin/run_tests.py` | 统一测试执行入口桥接（转发 `test/runner.py`） |
| `bin/push_via_api.py` | GitHub REST API 离线/受限网络推送兜底（自行组装 blob/tree/commit，sha 逐字一致） |
| `bin/fetch_via_api.py` | `push_via_api.py` 的对偶：`github.com:443` 不通、`git fetch` 挂死时，用 Git Data API 把远端提交**逐字重建**进本地对象库（只下载真正新增的 blob/tree，重建后断言 SHA 与远端一致，对不上即中止；时区未知时按候选表试算并校验） |
| `bin/win_env_sanitize.py` | Windows 环境变量大小写重复键归一化器：宿主（沙箱/CI 包装器）会让 `PATH`/`path`/`Path` 并存、每个变量存两份，而 .NET Framework 的 `ProcessStartInfo.EnvironmentVariables` 大小写敏感 → 第二个 "path" 撞键抛 `ArgumentException('path')`，MSBuild 的 CL.exe 根本没被拉起、编译静默产出陈旧二进制。本脚本读原生块按大小写合并（PATH 取并集、其余留首次值）后启动子进程；顺带支持 PATHEXT 解析与 `.bat` 垫片转发（`flutter` 是 .bat）、`MSBUILDDISABLENODEREUSE=1`、编译日志原始字节直写 |
| `bin/verify_dll_copies.py` | DLL 三处同哈希单向校验（仅校验；**分发**已改由 `sync_artifacts.ps1` 负责） |
| `windows/sync_artifacts.ps1` | 薄转发（S4）：实现已移至跨平台 `tools/sync_artifacts.py`（见 §1b），本件只转发 `-WhatIf`/`-PackZip` 保旧命令行不变 |
| `windows/build_windows.ps1` | Windows 全栈构建/产物整理/资源打包流水线（根 CMake preset → 引擎/桥/Flutter → dist；根级 `tools/build_windows.ps1` 薄转发，命令不变） |
| `windows/remote_win10.ps1` | Win10 虚拟机远程命令（ssh 封装；根级同名薄转发） |
| `windows/*.bat` | 增量引擎构建与两组 smoke 快捷批处理（根级同名薄转发；内容仍为历史硬编码入口）：`out_build_engine.bat`（增量引擎构建）、`run_smoke_process.bat`、`run_smoke_relevant.bat`（两组 smoke 快捷跑）、`build_host_x86.bat`（32 位位桥宿主 plugin_host_x86 构建，无根级转发） |
| `bin/abi_consistency.py` | .def/engine.h/ffi.dart 56 符号一致性（`smoke_abi_consistency.py` 调它） |
| `bin/dart_swallow_scan.py` | Dart 静默异常门禁（D4-b）：R1 空 catch 块必留痕或标记 / R2 循环体包壳必 `swallowThrottled` / R3 禁 `catch (_)` 丢弃异常 / R4 标记理由不得敷衍。词法级剥离注释与字符串，注释里的 `catch (_)` 不误判（`smoke_d4b_swallow.py` 调它，`--json` 可机器读） |
| `bin/patch_id_scan.py` | 补丁编号门禁（D6/§7-4）：每个 `PATCHED-AuraDSP` 标记必须紧跟已登记的 `P-NNN`（编号写在说明文字里、日期在编号前都判红——这两种按行 grep 都看着"有编号"）；同一专项代号别名不得映射到两个编号；登记表不得重复编号（`smoke_d6_patch_ids.py` 调它） |
| `bin/rebuild_plugin_cache.py` | 用引擎真实扫描结果重建 `%APPDATA%\AuraDSP\plugins\plugin_cache.json` |
| `bin/fix_docs_links.py` | docs 搬迁后改链（P0 沉淀，可复用） |
| `bin/scan_engine_strings.py` | 引擎内置字符串/预设数值扫描器（参数表/默认值/混响/kLat/字面量分类，缓存产 `tools/archive/_scan_cache.json`） |
| `bin/gen_report.py` | 由扫描缓存生成《引擎内置字符串与预设数值扫描汇报》（头部带 git 锚点；报告已存在须 `--force` 才覆写） |
| `bin/assets_untracked_scan.py` | D-2 回归门禁：`.irs`/`.vdc` 大二进制不得回到 git 跟踪 |
| `bin/check_doc_links.py` | 文档相对链接检查（范围与规则见脚本头注；docs 增删/移动后必跑，见 docs/README §5.6）。**owner 裁定 2026-12-11：不进 CI**（CI 环境不具备同等条件，硬接只会制造假红）；**大量文档 / 报告更新后必须手跑**，未跑不得声称该轮文档工作已完成 |
| `bin/dist_manifest.py` | 发行产物清单（build-info.txt）生成与校验 |
| `bin/gen_engine_map.py` | 由 .def 同源生成 Linux version script（S2，2026-11-01） |
| `bin/gen_reverb_presets.py` | 混响预设矩阵 JSON 生成器 |
| `bin/run_dart_tests.py` | T-03 Dart 测试门禁：按文件串行 + 失败单文件重试两次 |
| `bin/debug_log_scan.py` | 调试打印规范门禁（业务代码禁直接 print/debugPrint） |
| `bin/viz_frame.py` | `auradsp_viz_frame` 的唯一 Python ctypes 镜像（§7-1） |
| `bin/progress_ui.py` | 打包/发布/测试进度小窗（release.py、packkit、test/runner.py 共用）：默认打开，`--no-progress-ui` 或 `AURADSP_NO_UI=1` 关闭；独立子进程显示步进/日志/取消，UI 失败永不带崩宿主，非交互会话自动走文件中继到活动桌面会话 |

### 1b. 根级生成器与远程助手

| 工具 | 用途 |
|---|---|
| `gen_apo_param_layout.py` | System APO 共享参数块索引布局生成器（参数块 ABI 单一真相的生成端；被构建链引用，就地保留） |
| `gen_param_contract.py` | 从引擎 C++ 源码生成 Dart 侧参数契约 fixture（被测试链多处引用，就地保留） |
| `gen_theme.py` | 设计令牌生成器（tokens → 主题代码） |
| `l10n_cjk_scan.py` | 硬编码中文扫描/基线生成 |
| `sync_artifacts.py` | 产物一键同步/覆盖的跨平台实现本体：把引擎 DLL / 宿主 EXE / 三个桥从真相源覆盖分发到 `test/`、`app build runner`、`dist` 三处（端点缺失或单文件失败仅告警跳过；`-WhatIf` 预演、`-PackZip` 重打包发行 zip）；根级与 `windows/` 两件 `.ps1` 均薄转发至此 |
| `remote/vm_exec.py` | 经 paramiko 向 VM 宾机执行命令的远程助手（早期 vm 通道，现行通道以 Tailscale SSH 为主，本件留作备选） |
| `remote/sync_to_vm.py` | 向 VM 同步文件的助手（同上，备选） |
| `debug/` | 调试体系：`run_debug.ps1` 启动 + `summarize_trace.py` 汇总 DebugTrace JSONL，详见 `debug/README.md` 与 docs/20-执行《调试体系与控件实测》 |

## 2. 引擎诊断探针（`probe/`，C++ / ctypes，只读不改引擎）

> **2026-12-09 治理（B2）**：10–11 月的一次性探针 29 件已删出
> 工作树（引擎诊断 16 件 + UI 取证 13 件，含 bench_*/ui_verify
> 族/prefix_toggle 等），git 历史可完整找回；此后探针仍按
> 「用完即归档」纪律——归档方式就是删除，结论沉淀进对应
> 审查/取证文档，不再长期堆在 probe/。现存仅下列在用件：

| 工具 | 用途 |
|---|---|
| `probe/probe_viz_cost.py` | 量化引擎侧 viz（FFT + 32 带）真实开销，定位背景频谱降本点；其手抄 VizFrame 镜像被 `smoke_g7_1_viz_mirror.py` 的 KNOWN_IMPORTERS 清单钉住校验，删它先改清单 |
| `probe/mem_*.py`（7 件） | 2026-12-08 内存调查探针族（mapped/private/regions/gui/churn/content/quick），仍在用 |
| `probe/find_file_holders.py` | 查谁持有指定文件句柄（2026-12-08） |
| `probe/mc_monitor_rec.py` | 多声道 monitor 录制分析（2026-12-09）：经 libpulse-simple FFI 以引擎声道序显式开 8 声道录制流，逐秒输出每声道 RMS 与最响声道；无 7.1 硬件时多声道路由的数字判读靠它。用法 `mc_monitor_rec.py <source> <秒数>` |
| `probe/run_mc_walk.sh` | 逐声道走带验证（2026-12-09）：把 `test/data/chwalk_7.1.wav`（每声道单独响 1 秒、频率递增，文件序 FL FR FC LFE BL BR SL SR）经 pw-play 打进 8 声道 sink 并录其 monitor 判读走带序（引擎序期望 `[0,1,2,3,6,7,4,5]`）；无参=自建门 sink 自测，给 sink 名=测现成 sink（如 App 运行中的 `auradsp_virtual`）。走带文件由 ffmpeg aevalsrc 生成（每声道表达式 `0.5*sin(2*PI*<440+110c>*t)*between(t\,c.05\,c+1.95)`，逗号须转义） |

> **多声道测量陷阱（2026-12-09 Kali 实测定罪）**：paplay/parecord 在
> PipeWire 的 Pulse 服务上会把自开流的非 FL/FR 声道音量置零，用它们测
> 7.1 恒得全零或只有立体声，与被测对象无关。多声道播放一律 pw-play、
> 录制一律 `mc_monitor_rec.py`（与 App 同为 pa_simple 且显式传声道图）。

## 3. UI 取证探针（已清空，2026-12-09）

> UI 取证探针族（probe_controls / probe_effects_geometry /
> shot_effects / ui_verify 族等 13 件）已按 B2 删除，git 历史
> 可找回。它们留下的纪律仍在：UI 自动化严禁盲写假坐标——
> 先实测像素再写坐标（AGENT.md §3.3）；现行 UI 验证走 `test/ui/`。

## 4. 资源流水线

`resource_pipeline/` — 对应 [`docs/10-架构/音频资产盘点与资源包构建实施方案-2026-10-11.md`](../docs/10-架构/音频资产盘点与资源包构建实施方案-2026-10-11.md)：

| 工具 | 用途 |
|---|---|
| `resource_pipeline/clean_and_organize.py` | 声学资源盘点、哈希去重与清洗 |
| `resource_pipeline/build_packages.py` | 按声学功能分类的四级分发资源包构建 |
| `resource_pipeline/merge_resources.py` | 资源合并（多来源资源树并入发行资源集） |

`calibration/` — 声学校准换算：

| 工具 | 用途 |
|---|---|
| `calibration/cal2vdc.py` | 校准数据 → VDC（耳机校正）文件换算 |

---

## 5. 性能回归（Windows，需前台桌面会话）

| 工具 | 用途 |
|---|---|
| `windows/perf_regression.py` | 四场景（启动空载 / 可视化静默 / 播放态 / 最小化）内存·CPU·GPU 采集，输出 JSON + CSV + 截图，路径全部由脚本自身推导 |
| `windows/gpu_sampler.ps1` | 按 PID 采 `\GPU Engine(*)\Utilization Percentage` 与 `\GPU Process Memory(*)`（tab 分隔 CSV） |
| `perf_regression.py` | 根级薄转发，命令行不变 |

```bash
flutter build windows --release --no-tree-shake-icons   # 先出 release
python tools/perf_regression.py                        # 四场景 sysapo
python tools/perf_regression.py --mode voicemeeter_api # VB attach
python tools/perf_regression.py --scenario play --strict
# 编排入口（同样转发到 tools/windows/）：
python test/runner.py --perf --perf-strict
python test/runner.py --perf viz --perf-mode voicemeeter_api
```

**不属于 `--smoke` 常驻门禁**：会移动鼠标、最小化窗口，必须有真实桌面会话。
产物默认在 `<repo>/.tmp/perf-regression/<时间戳>/`（gitignore）：`summary.json` 是
机器可读总表，`stages.csv` 是一行一场景的对照表，`proc_<scene>.json` 是逐秒原始样本，
`stage_<scene>.png` 用来确认点击落点。阈值是“本机最终值 ≈1.3–1.5 倍”的软门禁，
不加 `--strict` 只打印 WARN；VB 的 CPU 由 8 路引擎泵送主导，阈值刻意放宽。
详见 `test/date/2026-11-06/perf-final/outputs/perf-final-report.md`。

---

## 6. 运行方式

```bash
python tools/bin/run_tests.py --smoke     # 转发 test/runner.py --smoke
python tools/bin/run_tests.py --ui        # 转发 test/runner.py --ui
# 或直接用原生入口：
python test/runner.py --smoke
python test/runner.py --ui
python test/runner.py --perf              # Windows 性能回归（四场景）
```

受限网络下推送：

```bash
python tools/bin/push_via_api.py main
```
