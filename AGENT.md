# AGENT.md — AuraDSP 智能体协作总纲与工程指南

> 版本：v1.0（2027-01-01 按真相源规范补录版本头；纪律演进见各 dated 裁定条目）
> **本文件是项目自有信息与规范的单一真相源**（owner 裁定 2026-12-09）：
> `AGENTS.md` 只含 AOCI 机器生成的认知区块（文末有注明），`CLAUDE.md`
> 只是 Claude Code 的入口指针——两处都不再维护自有内容，智能体在本仓
> 的一切自有规矩、教训与速查都以本文件为准、都只往本文件写。
> 本文档专为 AI 编码智能体（Antigravity、Codex、Cursor、Claude、AutoDev 等）编写，旨在帮助智能体秒级熟悉项目全貌、架构铁律、目录规范与工作流。
> **最近对齐**：**2026-12-26**（**M12 桌面 golden 按平台基线落地 + J6/J6b Dart 测试修复 + 文档/官网口径同步**：
> M12 按平台分目录维护桌面像素基线（Linux/Windows 各自生成与校验，2026-12-26 实测通过）；
> J6/J6b 既有 Dart 测试失败已修（4 项共同失败 + 3 项 Windows-only 换行/builtin 路径问题）；CI Linux Dart job 由 `dart-tests` 改名为 `dart-tests-linux`（显示名 `J6 dart-tests-linux`，命令 `tools/run.py dart-tests` 不变）；
> 官网与 README 效果单元口径同步为 24（齿音消除独立），Android Root/Rootless 双形态全模式可用口径统一。
> 详见 [docs/30-审查/12-25全天修改复审-2026-12-25.md](docs/30-审查/12-25全天修改复审-2026-12-25.md) 与 [docs/40-回顾/12-25全天修改复审修复回顾-2026-12-25.md](docs/40-回顾/12-25全天修改复审修复回顾-2026-12-25.md)。）；**2026-12-21**（**tools 目录重构后的文档漂移修复 + ENVCFG-1 销项**：
> `tools/bin/` 已于 12-12 拆为 `tools/gates/`（门禁）/ `tools/build/`（构建发布）/ `tools/gen/`（生成器），
> 同日清除 `bin/` 兼容层；清除时**只改了代码引用**，文档侧引用成片失效（AGENT.md 7 处、MEMORY.md 4 处，
> 其中包括 §3.3 第 4 条铁律里的命令——照抄会直接跑不通），本轮已逐一改到新路径，并补上
> `tools/lib/viz_frame.py`、`tools/archive/tools-retired-2026-12/dart_tester_crash_probe.py` 两处。
> **ENVCFG-1（owner 12-11 提出的「环境信息单一真相源单文件」）已实现，销项**：仓库根
> `toolchain.json`（模板，入库）+ `toolchain.local.json`（本机覆盖，不入库）深合并，统一读取器
> `tools/lib/toolchain.py`，自检 `python tools/run.py check-toolchain --probe`；已接入构建脚本、packkit 签名、
> Dart 门禁与 `test/runner.py` 等 34 个文件。**剩余缺口**：尚无「全仓禁写死 SDK 绝对路径」的扫描门禁。（2026-12-21 已由 `tools/gates/hardcoded_path_scan.py` / `hardcoded-paths` 门禁补齐，见 MEMORY.md）
> **注**：文档里的脚本路径**不是**链接，门禁 `check_doc_links` 只查 markdown 相对链接，查不出来——
> 工具搬家后须人工同步活文档（AGENT.md / MEMORY.md）。）；**2026-12-11**（**B13 根因定论 + SDK 目录重整 + 文档链接门禁纪律 + 插件门禁旁路就绪纪律**：B13 根因归口**上游 Flutter 引擎缺陷 flutter/flutter#191069**（Windows 版 flutter_tester 被工具以 `--enable-dart-profiling` 启动 → Dart VM 采样分析器与 lazy deopt 竞态 → 访问冲突 0xC0000005 → 进程静默死亡 → 工具在 Windows 上忽略其退出码 → package:test 把仍 active 的用例统一判 `did not complete`）；已用**开发机 SDK 补丁** `tools/probes/patch_flutter_tester_profiler.py` 消除暴露（实测崩溃率 8/42 → 0/80），A5 升 3.50.3 后退役；门禁 `tools/gates/run_dart_tests.py` 增上游崩溃自动归因 + `--self-check` 离线自检；**Flutter SDK 目录重整**：旧 `C:\FreeRulesPrograms\BasicToolkits\flutter` → `BasicToolkits\Flutter\flutter-3.47.9`，3.50.3 并存 `Flutter\flutter-3.50.3`，用户 PATH 与仓内引用同步；**`check_doc_links.py` 不进 CI**（owner 裁定），但**大量文档/报告更新后必须手跑**）；**2026-11-04**（**插件扫描归属重构 + 崩溃隔离**：扫描不再整轮委托宿主——快扫本地、深扫按候选位数借「能加载它的那个宿主」做：64 位→懒启动 `plugin_host_x64`（可仅扫描用途）、32 位→`plugin_host_x86` 位桥，`AURA_PLUGIN_DEEP_SCAN=inproc` 回退引擎内深扫；协议 v4→v5，`Op::QueryMetadata` 一次返回 count + N × RemotePluginInfo（VST3 一包多插件完整返回），宿主改 `driver->queryMetadata` 直出；32 位条目 `isCompatible`/文案按位桥可用性判定，不再写死「请装 64 位版本」；宿主深扫加 SEH 兜底，AV 只废单候选不丢整轮；进程内/外扫描结果一致，VST2 冒烟 81 断言双模式全绿 → docs/20-执行/插件扫描归属重构与崩溃隔离-2026-11-04.md）；**2026-11-03**（**Windows VST2 64/32 位适配落地**：收编 Xaymar 净室 `vst.h`（BSD-3-Clause）到 `vendor/plugin-api/vst2/`，退役仓库内非净室 LSP 三头；新增 `VST2` 格式驱动/实例/元数据；64 位走进程内、32 位走 `plugin_host_x86` 位桥；32 位深扫新增 IPC `Op::QueryMetadata` 由桥宿主代查真实元数据；VST2 编辑器 `effEditIdle` 30ms 心跳、`AUR2`/`.fxp` 预设；自建探针 + `smoke_plugin_vst2.py` 77 项断言 × 进程内/外双路径全绿（142 项冒烟）。**安全策略**：64 位 VST2 进程内扫描只做 PE 快扫，绝不在引擎进程 `LoadLibrary` 未知厂商 VST2（实测 Blue Cat/FabFilter 深扫 AV 崩溃），真实元数据由加载路补齐 → [ADR-013](docs/adr/ADR-013-vst2-support-and-clean-room-header.md)、[实施计划](docs/20-执行/VST2插件适配实施计划-2026-11-03.md)）；**2026-11-02**（**Windows 32位位桥与双宿主实装全链跑通**：已完成 `plugin_host_x64.exe` 与 32 位位桥 `plugin_host_x86.exe` 编译分发与门禁落地；跨架构统一 VizFrame 守护 `1600 || 1596` 杜绝 ABI 静默漂移；攻克 32 位 VST3 `InitDll()`/`ExitDll()` 规范生命周期与模块初始化机制，真实 32 位 VST3 与 CLAP 插件加载、元数据解析与跨位数无锁环实时音频处理全链跑通；`smoke_win32_plugin_host.py` 19 项全绿通过；UI 插件搜索框已展长填满；**插件双宿主架构定案**：原 uradsp_plugin_host 明确重命名为 plugin_host_x64 并规划 32 位位桥宿主 plugin_host_x86，扩展名随平台自适应；Win 平台支持 VST3/CLAP/VST2，明确排除 AU 并在 UI 隐藏，LV2 暂缓；UI 插件列表搜索条自动展长占满、分类按钮紧凑靠右无空位 → docs/10-架构/插件双宿主架构与跨格式扩展方案-2026-11-02.md；**高危并发遗留对账**：L-01/02/03 早已于 10-31 晚由 ADR-011+P-047/P-048 彻底闭环，当前仅在册遗留为 L-04 混响参数平滑）；**2026-11-01**（**Linux 适配方案已出稿**：三轴全面取证（引擎 C++ / APP / 构建测试门禁）→ `docs/90-归档/10-架构/Linux适配方案-2026-11-01.md`；**同日 owner 裁定 Linux 三项产品语义**（D-5 追求功能对等 / D-6 PulseAudio simple API 优先 / D-7 首期只做插件消费者并隐藏 Linux 插件目录 UI）→ [ADR-012](docs/adr/ADR-012-linux-platform-rulings-and-branch-policy.md)；**分支策略：`feature/linux → dev → main`**（单向；Linux 代码全在 `feature/linux`，验证通过后合 dev，**dev 决定是否合 main**）；台账：销账 13 项 / 仍在册 4 项 / 待裁定 1 项（仅 D-4））；2026-10-31（D-1 裁定：限幅器是内置信号链最后一道门，ADR-010 + 门禁 `smoke_limiter_final_gate.py`；D-2 `assets` 大二进制已闭环——`filter-repo` 重写全部历史并 force-push，本地 `.git` 203.6MB → 50.6MB，分支/标签历史中 `.irs`/`.vdc` 条目为 0，回归门禁 `tools/gates/assets_untracked_scan.py`；D-3 dev→main 已合并（PR #15））；2026-10-28（复核 Freeverb 退役、链页 20 级、VizFrame 1600B（ABI v2）；2026-10-19 已同步引擎尖端 Phase 1~3、多声道 Phase 1~3、空间音效 L1 + Phase A/B1/B2a/B2b/B2c/B3a/B3b/B3c（头跟踪/仰角/mix/OpenTrack、6/8ch 双耳虚拟环绕、VM 8ch、本地多声道入引擎、ASIO 双线 2/4/6/8 档多声道传输、FDN、全通散射、镜像源早期反射）、VizFrame 536B/21 节点电平、`graph.effects` 21 项、VAIO 4.0/5.1/7.1 与四模式驱动实况、`.irs`/`.vdc` 跟踪实况）。

> **最近变更**：**2026-12-27**（**UI 细节统一 + 超大脚本性能优化 + 构建验证**：主页频谱 32 等宽槽位统一柱间距；声道路由去提示并按立体声/矩阵/双耳置灰与显示真实状态；滑块统一显示/隐藏粒度刻度；效果器下拉抽出 `AuraMenuDropdown` 通用基类（效果页右上分类下拉按用户反馈保留原 `AuraDropdown`）；编辑器 `buildTextSpan` 缓存/快路径与超长单行分块测量、可视化页 `_active` 门控；Android AIDL 目录替换加 Windows 瞬时占用重试。同日第二轮性能优化：歌词 ticker 释放与在线歌词 LRU 缓存、可视化视口单层画笔复用/静态布局隔离、离屏页与效果器动画 TickerMode/可见性门控、Viz 数据面零分配与处理链频响系数/三角表缓存；Windows golden 6/6 与相关测试通过。同日第三轮歌词/全屏交互修复：仅右侧定位圆标触发校准、圆标贴右缘、滚动条仅用户滚动显示、末尾当前行居中、Android 圆标自动隐藏、PC 全屏光标自动隐藏、Win/Linux Esc 退出全屏。同日第四轮真机复测反馈修复：全屏 Esc/返回直接回还原档、全屏光标仅鼠标移动恢复、预设面板移除顶部把手保留关闭按钮、脚本页编译失败胶囊/状态栏右对齐、行号与代码行对齐（visualDensity standard）、编辑器滚动条独立右槽不遮代码；Windows golden liveprog 已更新。同日第五轮真机复测反馈修复：VDC/卷积资源库目录单选过滤与大列表虚拟化、脚本页状态栏指标左/状态右、超大脚本切页零整页重建（TickerMode 零尺寸探针 + lint 缓存）、歌词翻译（网易云搜索接口修复 + auto 迟到译文原地升级 + 空译文过滤）、全屏光标隐藏（歌词行/定位圆标光标 defer + 隐藏期关闭 hover）；18 项真机复测通过项已登记关闭。同日第六轮真机复测 5 项新反馈修复：滑块悬停滚轮独占只改值不滚页（ValueSlider/EQ 旋钮/EQ 图/输入级主增益）、空间效果等带 step 滑块显式对比色刻度与轨道对比回退、超大脚本（>32KB）首次进入跳过逐 token 高亮仅保留错误行/查找分段、资源库底部关闭按钮右对齐其余左对齐、可视化浮岛上一/下一预设按钮改窄长圆角矩形。同日第七轮配色系统重做：浅色主题修正 panelRaised 倒置与完整 ColorScheme 映射、新增晨雾/纸墨/北境/东京夜/玫瑰松 5 套主题（共 8 套）、外观页配色方案标题行右对齐“+”配色方案库、统一选中态字重（不再因选中加粗），并新增架构文档 [配色方案与主题系统架构-2026-12-27.md](docs/10-架构/配色方案与主题系统架构-2026-12-27.md)。详见 [docs/20-执行/UI统一与脚本性能优化-2026-12-27.md](docs/20-执行/UI统一与脚本性能优化-2026-12-27.md)）；**2026-12-26**（**M12 按平台基线 + J6/J6b 修复 + CI job 改名 + 文档/官网口径同步**：桌面 golden 按平台分目录维护，Linux/Windows runner 实测通过；J6/J6b 既有 Dart 测试失败修复（含 Windows 生成物换行与 `builtin:` 路径解析）；CI Linux Dart job 改名 `dart-tests-linux`；README、docs 与官网效果单元口径同步为 24（齿音消除独立），Android Root/Rootless 双形态全模式可用口径统一）；**2026-12-18**（**前置整形重排 + 齿音消除独立化**：owner 裁定 filter 前移至噪声门之前、deesser 从 gate 拆为独立效果器并置于 filter 之后；双链序统一为 `filter → deesser → gate → …`；新增 `engine/dsp/dsp_deesser.cpp`、viz 槽 21、`graph.effects` 22 项；UI 前置卡顺序 `input → filter → deesser → gate → bass_shaping`（序号 1..5），链页 20 级。执行记录见 [docs/20-执行/前置整形重排与齿音独立化-2026-12-18.md](docs/20-执行/前置整形重排与齿音独立化-2026-12-18.md)）；**2026-12-18 后续**：补齐 `deesser.channels`（APO v20 / 尾槽 409，见 [docs/20-执行/齿音消除声道掩码-2026-12-18.md](docs/20-执行/齿音消除声道掩码-2026-12-18.md)）。
 
> **2026-12-21 延迟口径修复**：总延迟拆为「设备缓冲路径 + 引擎核心 + 插件」，
> 总延迟改用引擎单源、旁路归零；新增 `auradsp_get_component_latency_ms`（ABI 70）
> 经音频 isolate 下发组件表，卡片读引擎单源，脉冲探针退居校验；参数/资源变化清
> measured 并自动重测（见 [docs/20-执行/延迟口径修复-2026-12-21.md](docs/20-执行/延迟口径修复-2026-12-21.md)）。

---

## 1. 项目定位与架构总览

**AuraDSP** 是一款面向跨平台（Windows 11 / Linux / Android）的下一代高品质音频 DSP 引擎与现代控制台套件。

### 工具链配置（新设备部署只看这一节）

**仓库根 `toolchain.json` 是本项目全部工具链配置的模板**（读取实现在
`tools/lib/toolchain.py`，由 tools 统一管理）。本机路径写在
`toolchain.local.json`（**不入库**），两者深合并。

**新设备部署**：在仓库根新建 `toolchain.local.json`（只写要改的键）
→ `python tools/run.py check-toolchain --probe`。

它是三合一：

1. **工具自动加载**：Python、CMake、Ninja、Git、Flutter/Dart、Gradle、Java、
   AOCI、PowerShell/pwsh/bash、clang/gcc/OpenSSL、signtool/Inf2Cat、WinDbg/cdb
   的位置，`tools/run.py` 调用子进程时自动叠加到环境。
2. **测试与编译自动加载**：`test/runner.py` 与构建脚本经同一份配置取工具路径。
3. **第三方 SDK 登记区**：VST3/ASIO/Voicemeeter/projectM/JUCE/Windows SDK/WDK/
   MSVC/Android/Vulkan/OpenCL 的位置记录。多数只登记、不自动进编译路径——
   编译路径仍由 `CMakePresets.json` 与各 `CMakeLists.txt` 决定。例外（2026-12-24）：
   Android 构建/打包直接读 `android` 段（`sdk_root`/`ndk_root`/`java_home`）与
   `signing.android`（签名兜底），Linux 构建读 `sdk.projectm_linux_x64`；
   显式环境变量仍最高优先。

```bash
python tools/run.py check-toolchain --probe   # 探测工具并打印版本 + SDK 登记
```

- 解析优先级：显式路径 → `search_dirs` → `PATH`；显式路径即使不存在也
  原样返回（不让静默换版本）。
- `GIT_CONFIG_*` **不要**写进 `env` 段——`tools/run.py` 已有「三者齐备才
  保留」的智能处理，写死 `null` 会连正常配置一起删。
- 新脚本请直接用，**禁止再硬编码工具路径**。
- 详见 [`docs/20-执行/toolchain配置说明-2026-12-12.md`](docs/20-执行/toolchain配置说明-2026-12-12.md)。

### 技术栈与分层

| 层次 | 路径 | 核心技术 | 职责与契约 |
|---|---|---|---|
| **核心引擎** | `engine/` | C++20, MSVC/CMake | **P3a 后由 `core/desktop/engine_api` 上移至顶层**：`auradsp_engine.{h,cpp,def}`（ABI 契约）+ `engine_internal.h`（私有符号单一入口）+ `chain/`（`engine_{chain,convolver,viz,probe,audiofile}.cpp` 链与 IO）+ `dsp/` 12 个自研效果 TU（含 `dsp_dyneq.cpp`、`dsp_spatial.cpp`、`dsp_deesser.cpp`）+ `plugins/` 插件宿主（**2026-10-20 P1 迁移**：`api/` + `driver/` + `formats/` + `platform/win32/` + `integration/` + `tests/`）+ `legacy/`（**2026-10-16 由 `vendor/libjamesdsp/` 收编**的 JamesDSP C 算法核：12 级经典音效 + EEL2 + libsamplerate，补丁登记见 `engine/legacy/PATCHES.md`）。严格遵循 **RT-Safe（音频线程零锁、零内存分配、零系统调用）** |
| **平台适配器** | `core/desktop/windows/` | CMake + MSVC + WASAPI | 桌面 DLL 构建脚本与 Windows 音频适配；产物 `out/Release/auradsp_engine.dll` 为 DLL 真相源 |
| **Windows 驱动套件** | `core/desktop/windows-drivers/` | Windows SDK（用户态）+ WDK（内核态，待） | 与 `engine/` 彻底解耦的传输/格式层：`02_voicemeeter_client/`（VM 回调泵）、`03_system_apo/`（自研 APO `AuraApo.dll` + Configurator/selftest/tone_play/诊断探针）、`bridge/`（无编号 FFI 桥：`common/PluginBridge.h` + `vm_bridge/` VB 桥 + `asio_bridge/` ASIO 桥 + `vaio_bridge/` VAIO 桥）。规则与现状见该目录 README |
| **第三方源码** | `vendor/` | C / C++ | **只读**：仅剩 `plugin-api/{clap,steinberg}`（行业接口标准）。原 `libjamesdsp/` 已于 2026-10-16 收编至 `engine/legacy/`（见下「核心引擎」行与 `engine/legacy/PATCHES.md`）；补丁仍须 `[PATCHED-AuraDSP P-xxx]` 标注并登记 `engine/legacy/PATCHES.md` |
| **运行资源** | `assets/` | IR / VDC / EEL | **P3b 后由 `resource/` 改名**：`convolver/`、`ddc/`、`liveprog/` + `manifest.json`。本地约 242.9MB（2501 文件）；`.irs`/`.vdc` **已彻底不在 git 中**（D-2，2026-10-31 夜：`filter-repo` 重写全部历史 + force-push，本地 `.git` 203.6MB → 50.6MB；重写前为 2443 个 / 241.6MB），走 release 附件（资源包已迁移到独立版本线 `resources-v*`：`resources-v0.0.1` / `v0.0.2`，见 `installer/docs/01` §2.4；`dist/AuraDSP-Windows-x64.zip` 内嵌 `resources/`）；`manifest.json` + `README.md` 仍在版本控制内作台账；门禁 `tools/gates/assets_untracked_scan.py` 常驻守卫，**不得 `git add -f`** |
| **应用前端** | `app/auradsp_app/` | Flutter 3.50.3（Dart 3.14.3），Dart FFI | 现代暗黑精致音频工作站 UI；6 页导航体系（主页/效果/脚本/插件/处理链/可视化）；高频可视化与状态隔离。A5（2026-12-14）钉版，旧 3.47.9 仅作回退；两工程 `pubspec.yaml` 钉 `sdk: ^3.14.0`、CI 五处钉 3.50.3 |
| **无锁桥接** | `engine/auradsp_engine.h/.cpp` | SPSC 无锁环形缓冲区 | 引擎以 30fps 向 UI 单向推送 1600 字节定长 `VizFrame`（ABI v2；前 536B 与 v1 兼容；含 32 带输出频谱 + 32 带 EQ 输入频谱、总峰值及 21 节点 per-stage 电平/GR 槽位及 per-channel 电平；`sizeof == 1600` 断言守护 ABI，改动须同步全部 ctypes 镜像） |
| **参考源码** | `source/` | C/C++/Java/Kotlin | 第三方参考代码库（只读，严禁嵌套 `.git`，严禁在此写代码） |

> ⚠️ **路径易错点（P3a/P3b 后务必核对）**：本仓已走向"顶层扁平化"，旧路径一律失效——引擎在 `engine/`（**不是** `core/desktop/engine_api`），第三方在 `vendor/`（**不是** `core/desktop/vendor-src`），资源在 `assets/`（**不是** `resource/`）。写任何文档或脚本前先按此核对，避免制造新的漂移。

---

## 2. 目录规范与职责划分

| 目录 | 职责范围 | 规则与约束 |
|---|---|---|
| `engine/` | **桌面引擎源码**：ABI 契约 (`auradsp_engine.*`)、`engine_internal.h`（私有符号单一入口）、`chain/`（`engine_{chain,convolver,viz,probe,audiofile}.cpp`）、`dsp/`（每效果一文件）、`plugins/`（`api/` 公共头、`driver/` 扫描与槽位、`formats/` VST3/CLAP/VST2 实例、`platform/win32/` GUI/工具、`integration/` 引擎胶水、`tests/` 宿主直调测试）、`legacy/`（2026-10-16 收编的 JamesDSP C 算法核 + `PATCHES.md`） | 修改任何音频路径必须保证 RT-Safe；新增自研效果请落 `engine/dsp/` 并登记 `CMakeLists.txt`；**P1 后插件宿主文件在 `engine/plugins/` 下，勿再按 `engine/host/` 旧路径引用**；`legacy/` 视同 vendor 只读，补丁须登记 `engine/legacy/PATCHES.md`，engine 侧引用其头必须写 `legacy/jdsp/...` |
| `core/` | **平台壳**：`core/desktop/windows/`（CMake + WASAPI，DLL 真相源在 `out/Release/`）、`core/desktop/windows-drivers/`（Windows 底层驱动套件：VM 泵 / 自研 APO / VB 桥，独立 CMake 不进引擎构建）、`core/android/`（registrar / spike / stubs / 独立 vendor-src） | 构建脚本集中于此；纯算法改动应在 `engine/` 内进行，不要动这里的文件清单 |
| `vendor/` | **行业接口标准只读源码**：`plugin-api/`（CLAP / Steinberg VST3 官方头 / **VST2 Xaymar 净室 `vst.h`**）。原 `libjamesdsp/` 已于 2026-10-16 迁至 `engine/legacy/`（`a81dc04`） | 补丁必须 `[PATCHED-AuraDSP P-xxx]` + `engine/legacy/PATCHES.md` 登记；升级即重新提取覆盖。**VST2 编译只认 `vst2/vst.h`（BSD-3-Clause）；Steinberg 官方 2.4 归档仅 `source/` 只读，严禁入 vendor/Release** |
| `assets/` | **运行资源**：`convolver/`、`ddc/`、`liveprog/` + `manifest.json`（本地 242.9MB，原 `resource/`，P3b 改名） | 打包与盘点走 `tools/themes/resource_pipeline/`；勿把 python 脚本或日志混进资源树；`.irs`/`.vdc` **已不在 git 中**（D-2，2026-10-31 夜 `filter-repo` 重写全部历史 + force-push；重写前为 2443 个 / 241.6MB），门禁 `tools/gates/assets_untracked_scan.py` 守卫，**勿 `git add -f`** |
| `app/` | Flutter 前端工程、L10n、各功能页、FFI 绑定 | 构建命令必须带 `--no-tree-shake-icons` |
| `test/` | **全量测试套件**：`smoke/` C++ 引擎单测 · `ui/` UI 自动化 · `uispec/` 录制场景 · `data/` 测试数据 · `fixtures/` 微型插件源码 · `prebuilt/` 第三方预置库 · `vm/` 虚拟机执行器 · `date/` 日期任务归档 · `build/` 编译验证临时树 · `binaries/<platform>/` **测试二进制集中区**（不入库）· `vst2/` **VST2 探针插件构建产物**（x64/x86/bad，不入库）· `archive/` **下载物归档**（不入库）· `engine_artifact.py` **二进制路径唯一解析器** | 唯一入口 `python test/runner.py`（`--list` 看清单、`--only` 定向、`--platform` 覆盖平台）。**测试二进制一律经 `engine_artifact` 定位，禁止拼字面路径**；新增 smoke 必须在 `runner.py` 登记 `smoke_files` 与平台集合。详见 `test/README.md` |
| `test/date/` | **日期任务归档区**：`test/date/2026-XX-XX/<task>/`（如 `perf-baseline`、`perf-final`）；每个任务固定 `work/`（原始采样、临时构建、对照截图）+ `outputs/`（结论文档、机器可读总表） | **根目录不再新建日期目录**：所有按日期组织的任务产物一律落 `test/date/2026-XX-XX/<task>/`；`work/` 由 `.gitignore`（`test/date/**/work/`）忽略、不入库，`outputs/` 正常跟踪；跨目录引用必须写全 `test/date/...` 路径 |
| `tools/` | **开发辅助工具**：`run.py` 唯一入口 + `registry.json` 注册表；`gates/` 门禁 · `build/` 构建同步 · `gen/` 生成器 · `lib/` 共享模块 · `probes/` 诊断探针 · `themes/` 主题工具（calibration + resource_pipeline）· `remote/` 远程任务 · `recovery/` 恢复急救 · `tests/` 工具自身测试 | **调用一律走 `python tools/run.py <name>`**；新增工具必须先在 `registry.json` 登记否则调不到（注册即真相）。有断言能无人值守跑完的进 `test/` 并登记 `test/runner.py`；只观测取证留 `tools/` 并注册。运行产物落 `tools/logs/`、`tools/data/`，临时产物只落 `.tmp/`。详见 `tools/README.md` |
| `docs/` | 架构方案、UI 设计规范、决策记录 (ADR)、阶段报告；含 `参考技术手册/`（第三方 PDF 手册本地只读区，约 220MB，仅 README 清单入库） | 方案先行，设计更新后必须同步文档；参考手册区只读，禁改禁搬，规则见 `docs/参考技术手册/README.md` |
| `.ai/` | **AI 自治沉淀区**：`.ai/memory/`（**项目记忆唯一入库真相源**：`MEMORY.md` 长期范式 + `YYYY-MM-DD.md` 当日过程）、`.ai/rules/`（硬规则与 UI 设计规范） | 各类智能体共享知识，无需人工介入。**注意**：`.workbuddy/memory/` 被 `.gitignore` 忽略、跨智能体不可见，只能当热副本，阶段结束必须搬迁合并到 `.ai/memory/`（规则见 `.ai/README.md` 记忆分工） |
| `.tmp/` | **临时与缓存工作区**：构建日志、一次性脚本输出、调试采样，以及**非项目主线任务**的草稿与中间产物；子目录按需自建（如 `irtest/`） | **会不时整体清理**——内容随时可丢，禁止存放唯一副本或需要入库的成果；已由 `.gitignore`（`.tmp/`）忽略。**不得在仓库内另建其它缓存/临时目录**（`tmp/`、`cache/`、`scratch/` 等一律不收）；**不得把文件、代码或临时目录放到桌面、用户主目录或仓库外**。所有临时产物只落 `.tmp/`；需要留档的结论走 `test/date/<日期>/<task>/outputs/`（`work/` 放过程产物，已被忽略） |

---

## 3. 智能体工程开发铁律

### 3.1 引擎与音频契约（RT-Safe）
1. **音频主线程绝对禁区**：禁止 `malloc/free/new/delete`，禁止 `std::mutex/jdsp_lock` 竞态，禁止 IO/打印/系统调用。
2. **控制/RT 互斥层级（Z13/Z14 后铁律）**：`auradsp_set_param/get_param` 全程持 `h->ctrl_mutex` → 控制-控制竞争结构上被排除；控制侧真正需防的是 vs RT——RT 入口（`JamesDSPProcessMultiplexedStageSet` 两分支 / `JamesDSPProcess`）按 `kAuraStages[i].lock` 取 `jdsp_lock`（**当前 arbmag/convolver=1，comp/ddc/liveprog=0**，见 `engine/legacy/jdsp/jdspController.c` 锁表；2026-12-17 复核订正旧口径），**故控制侧任何结构变更路径必须按同一锁表同持 `jdsp_lock`**（例：`apply_comp`、`set_ddc_enable`/`set_ddc_load`）。`jdsp_lock` **非递归**：已内部自锁的函数（`DDCStringParser`）不可再包。修法模板：RT lock=1 + 控制侧同锁 + 同型竞争门禁（`smoke_comp_race.py`/`smoke_ddc_race.py`）。
   - **前置效果器状态清理（F-03，2026-12-18）**：`enable`/`*.channels` 变化不得由控制线程直清 RT 状态（P-047/ADR-011）；控制线程只置 `front_state_reset_req` 位，RT 两条链块首消费，只清被请求节点（gate/filter/shelf/deesser/psycho）。shelf 在 `gain==0` 时仍恒处理（单位滤波）以保持状态；bassmono 走既有 `bm_reinit` 首样本初始化。门禁 `smoke_front_state_reset.py`。
2. **表驱动处理链（P-004）**：12 效果节点顺序经由 `graph.order` 完整重排序，非法集合必须白名单全拒；每个 stage 的峰值采样必须是 $O(1)$ 常数时间。
3. **文件门卫（FileGate）**：加载 IR 脉冲文件或 VDC 文件必须经由六道门卫校验（magic、尺寸、NaN/Inf 检测、重采样），防崩溃与内存溢出。
4. **"12 级"只指 vendor 链，不等于效果总数**（易错点）：
   - `AURADSP_VENDOR_STAGES = 12` **专指** `libjamesdsp` 内部那一条链（`JamesDSPRebuildChain` 校验 12 个恰好一次），`graph.order` 也只接受这 12 个 id；
   - 但**链路实际不止 12 个节点**：`graph.effects` 注册表共 **22** 条 = vendor 12 级（注册表中 `post`/`limiter` 分列故占 13 条）+ 自研 9 个（gate、filter、deesser、bassmono、haas、exciter、loudness、dyneq、spatial；deesser 于 2026-12-18 从 gate 拆出，见 `chain/engine_chain.cpp` 的 `process_stereo_chain`）。
     ✅ **dyneq 已登记**（`e1375b0`，2026-10-13）：三段全参数动态 EQ（`1631b52` 新增）现已进注册表（`tier:1, exposed:true`）并接入链路，早期"未登记"警告已作废。新增效果请按下面第 5 条一并登记注册表并同步计数注释（`91ea9d2` 教训：e1375b0 补条目时漏改说明段计数）。
   - 改 vendor 链长度会改变 VizFrame 的 stage 槽位分配（0..11 vendor、12/13 gate in/out、14..20 自研、21 deesser（2026-12-18）、24..29 GR），必须同步 C 侧 `AURADSP_VENDOR_STAGES`、`kAuraStages`、`engine/chain/engine_viz.cpp` 槽位映射，以及 Dart 侧 `kVizStageTelemetry` 与相关注释；**Dart 的 `kEngineStageCount` 是 ABI 槽位容量 32，不得改成 vendor 链长**（改它会越界访问 GR/输入电平槽，2026-12-17 复核订正）。**改自研模块则另说**，不要把两者混为一谈。
5. **新增自研效果落地清单（6 步，缺一不可）**：`engine/dsp/dsp_xxx.cpp` 实现 → `engine_internal.h` 声明 + `Params` 字段 → `process_stereo_chain` 插入 → `CMakeLists.txt` 源文件表登记（漏登记会**静默不参与编译**）→ `graph.effects` 注册表登记（漏登记则**处理链页不显示该节点**，见上条 dyneq 教训）→ `test/smoke/smoke_xxx.py` 并挂入 `runner.py`。

### 3.2 UI 与交互规范
1. **高频渲染与状态隔离**：30fps 的电平与频谱可视化通过独立 `ValueNotifier` 驱动局部重绘，严禁触发根级 `notifyListeners`。
2. **出厂归位**：所有参数滑块都必须提供复位入口（当前为读数行 ↻ 图标；历史“整行双击”已由 `ddf2237b` 收编为同一入口），恢复 `ParamDefaults` 出厂默认值；声场展宽复位时必须联动清空 5 个子带并退出分带覆盖（`resetStereoWiden`）。
3. **构建必带参数**：`flutter build windows --release --no-tree-shake-icons`，严禁遗漏 `--no-tree-shake-icons`（避免 Material 图标子集化静默丢失）。

### 3.3 自动化测试铁律（血泪教训）
1. **测试与开发工具严格分流**：测试脚本一律放在 `test/smoke/` 或 `test/ui/`，开发小工具放在 `tools/`。
2. **新测试必须挂载 `test/runner.py`**：新增 `test/smoke/*.py` 须登记进 `smoke_files` 列表，新增 `test/ui/*.py` 须登记进 UI 默认列表——未挂载的测试不会被 `--smoke`/`--ui` 执行，等同废测。
3. **UI 自动化测试三要素**：
   - **强制前置置顶**：必须调用 `HWND_TOPMOST` + `SetForegroundWindow`，并在 `WinSta0\Default` 物理活动桌面上交互。
   - **状态先行保障**：在拖动任何滑块前，**必须先检测并确保卡片主开关处于打开激活状态**；开关关闭时滑块处于 disabled 状态，任何点击拖拽均为无效操作！
   - **像素级几何命中**：通过窗口矩形归一化与实际组件像素推导 Thumb 圆心位置，严禁盲目写死假坐标。
   - **视觉差分闭环断言**：每步操作前后必须比对截图区域像素差异（`assert_images_differ`），确保动作真正生效，杜绝假测试。
4. **文档链接门禁 `tools/gates/check_doc_links.py`（owner 裁定 2026-12-11；2026-12-21 补路径）**：
   - **不进 CI**：链接检查依赖仓内文档树与本地路径约定，CI 环境不具备同等条件，硬接只会制造假红；**不得**再当作待定事项反复重议。
   - **但必须手跑**：凡**大量文档 / 报告更新**（批量改写、增删章节、跨文档引用调整、路径搬迁）之后，**必须**执行 `python tools/gates/check_doc_links.py` 复核链接可达（活文档须 0 missing）；未跑不得声称该轮文档工作已完成。
   - 现行口径与豁免清单见 `docs/README.md` §5.6，脚本自身范围与规则见脚本头注。
5. **插件门禁解旁路必须等就绪（2026-12-11 owner 裁定：逐个实证后修并写进铁律）**：
   - **事实**：`auradsp_plugin_slot_set_bypass(h, slot, 0)` 是**异步发布**——它只置 `bypassReady=false`
     并唤醒控制线程 worker；真正的 `instance->setBypass()` 与 `bypassReady=true` 都在 worker 里做
     （`engine/plugins/driver/plugin_host_manager.cpp:1375`、`:1531–1559`）。就绪前 `isBypassedSlot()`
     恒返回 true（`:530–545`），`processSlot` 走直通早退且**不递增 `processCalls`**（`:790–808`）。
     `status["bypassed"]` 字段就是这个判据（`:600`）。
   - **纪律**：凡「解旁路后断言处理 / 延迟 / 电平 / `processCalls`」的门禁，**必须**先**有界轮询**
     `status["bypassed"] == false` 再断言；超时（建议上限 2s）仍未就绪 → **判红**，不得无限等、
     也不得用固定 `sleep` 冒充就绪。
   - **依据与非空性**：C++ 侧同样先等——`engine/plugins/tests/plugin_chain_consistency.cpp:19`
     的 `WaitBypassSettled()`（500ms 轮询）；`smoke_plugin_bypass_lifecycle.py` 用 `SETTLE_MS`。
     反例：`smoke_plugin_chain_stages.py` 曾漏等，实测 **~2/13 假红**（跑 3 个微秒级块即断言，
     而 worker 需约 2ms 发布）；补等待后 **20/20 全绿**，且「不解旁路必须判红」的负向对照成立。
6. **文档内脚本路径存在性门禁 `tools/gates/doc_path_scan.py`（ENVCFG-1 剩余缺口 ①，2026-12-21 立）**：
   - **为什么**：`check_doc_links` 只查 markdown 相对链接，**查不出行内代码 / 正文散文里的路径**。
     2026-12-12 `tools/bin/` 拆分并清除兼容层时只改代码引用，文档侧成片失效（AGENT.md 7 处、
     MEMORY.md 4 处，含第 4 条铁律里的命令，照抄即「文件不存在」）；立门禁当天又查出 7 处真实漂移
     （目录表里的旧资源管线路径、docs 重组前的扁平文档路径等——具体实例见 MEMORY.md 的长期记忆）。
   - **纪律**：改活文档（根 `AGENT.md`/`CLAUDE.md`/`README.md`、`docs/README.md`、`tools/README.md`、
     `engine/AGENT.md`、`.ai/memory/MEMORY.md`、`docs/00-总览/`）后必须跑
     `python tools/run.py doc-paths`；**新增或移动脚本后必须同步活文档里的路径引用**。
   - **口径**：dated 记录（ADR / 20-执行 / 30-审查 / 40-回顾 / 日期日记）**不在扫描范围**——
     按「dated 记录不原地改写」，门禁不得逼着改历史；确需保留的历史引用按脚本内 `EXEMPTIONS`
     豁免表逐条登记理由（理由本身就是漂移登记处）。
7. **禁写死工具链/仓库绝对路径门禁 `tools/gates/hardcoded_path_scan.py`（ENVCFG-1 剩余缺口 ②，
   即 ENVCFG-1 原落地要求第 4 条，2026-12-21 立）**：
   - **纪律**：代码与脚本里的工具 / SDK / 仓库路径**只能**从仓库根 `toolchain.json`（+ 本机
     `toolchain.local.json`）取，**不得写死某台机器的绝对路径**；改完必须跑
     `python tools/run.py hardcoded-paths`。
   - **两条规则**：R1 = 指向工具链自有根（配置登记区 + 静态标记表）的绝对路径；R2 = 指向本仓目录的
     绝对路径（仓库根开头，或后缀落在已入库目录树上）。
   - **例外是有意为之**：平台约定路径（`C:\Program Files\…` 下的插件扫描目录、Voicemeeter 默认
     安装位等）**不判红**——那不是「工具链自有根」，也不是作者机路径；POSIX 下以仓内顶级目录名
     开头的斜杠写法（`/core/…`）也不算机器路径。

### 3.5 UI 设计系统与跨端交互铁律（详见 `.ai/rules/ui_design_spec.md`）
1. **统一问号徽标（`InfoBadge` 强制铁律）**：
   - 严禁手写 `Tooltip(child: Icon(Icons.help_outline_rounded))`。凡提示气泡一律统一调用 `InfoBadge(message: ...)`。
   - **电脑端**：持续常驻显示，hover 300ms 弹出，点击可切换锁定/关闭。
   - **移动端**：不滑动时持续隐藏保持极简；滑动页面时唤醒显示，停止滑动后延迟 2.6s 平滑淡出；支持触屏直接点击气泡展开/收起（3.5s 自动淡出防遮挡）。
   - 页面根骨架 `PageScaffold` 已内置 `HelpVisibilityScope`，自动监听滚动。
2. **效果器卡片布局与输出增益外框（`OutputGainFrame`）**：
   - 卡片严禁无意义术语与冗余后缀（去重去杂词，如禁用“链头处理”、“DBB”、“Shelf”等）。
   - 常用参数主卡展示，深度进阶参数统一收纳于 `AdvancedSection` 折叠框。
   - 凡带有输出增益/补偿门/声像的效果器，**必须使用 `OutputGainFrame` 包裹并固定置于卡片最末尾**，形成清晰视觉区隔；且必须配置 `defaultValue: 0.0` 及 `onResetToDefault` 出厂复位能力。
3. **视觉一致性与字体排版**：
   - 参数标签统一使用 `labelOf(p)` 字体风格，严禁私自缩小字体或改为细体破坏视觉层级。
   - 滑块已有 `unit` 属性时，`format` 格式化严禁追加单位，杜绝出现 `1000ms s`、`0.0dB dB` 重复单位。
4. **处理链与效果器名称严格对齐**：
   - `chain_page.dart` 的 `stageLabelOf(l, id)` 与 `effects_page.dart` 卡片标题和 Arb 词条必须 100% 对应，严禁同名异义或同义异词。

---

## 3.6 分支策略（2026-11-01 owner 裁定，ADR-012）

```
feature/linux  ──(实现代码，验证通过)──▶  dev  ──(dev 验证合并后，dev 决定)──▶  main
```

- **Linux 代码全部在 `feature/linux`**（从 `dev` 切出）；验证通过后合入 `dev`；`main` 的合并**由 `dev` 决定**，非自动。
- **单向合并**：`feature/linux → dev → main`；`feature/linux` **不得直连 `main`**。
- **决策记录（ADR / 方案文档 / 台账）走 `dev → main` 常规 PR 路径**，不属于代码；它们不应阻塞 Linux 开发。
- 分支命名：`feature/<主题>`。

## 3.7 疑难问题与开源借用（2026-11-14 owner 裁定）

- **触发条件**：一个大问题持续无法解决（多轮定罪未果、机理超出仓内既有知识）时，不必困守仓内。
- **允许动作**：可以进行**网络搜索**，并参考**开源社区方案**（官方文档、开源实现、社区讨论与已知问题记录）作为定罪与修复的依据来源；引用结论时注明出处与证据等级，不把社区说法直接当定论。
- **借用代码**：若确认必须借用代码，将目标仓库 **clone 到 `source/` 文件夹**，并按项目规范处理与归档：
  1. 剥除嵌套 `.git`（`source/` 铁律：只读快照，数量复核为 0）；
  2. 在 `source/ORIGIN.md` 登记：origin、剥离时 HEAD、许可证、实测占用、用途与状态备注，并更新相关 md（本文件、`docs/00-总览/项目架构与开发规范.md` §3、审理报告如需）；
  3. **许可红线先行**：与 GPL-3.0 不兼容者（如 MS-PL、All Rights Reserved、无 LICENSE）只许阅读参考、严禁并入主库，登记时明示；可并入者从 `source/` 提取整合，禁止预编译包（见开发规范 §3 整合铁律）。
- **先例**：2026-11-14 VAIO 驱动 0x7A 定罪期间登记 Virtual-Audio-Driver 与 SynchronousAudioRouter 两仓（`8092bed6`）即按本条执行。

## 3.8 代码认知工具使用规矩（2026-11-21 立规，2026-11-23 扩为双工具）

- **工具优先级（业主裁定 2026-11-23；读取范围 2026-11-25 修订；2026-12-09 再修订）**：理解与定位代码时**优先用 AOCI-Code 与 CodeGraph**，分工互补：AOCI 管系统全貌与约束，但局部任务默认用 `aoci_search` / `aoci_get_entries` 按范围读取，不默认全篇 Overview；CodeGraph 管同语言内的精确导航（符号定位、调用链追踪、成员速览、影响面的静态直调部分——Dart 与 C/C++ 各自语言内实测准确，行号抽查全中）。完整 Overview 只在用户明确要求全部载入时才做（含上下文压缩恢复场景，不再自动整链重载）。
- **载入与维护口径（业主裁定 2026-12-09，覆盖 AGENTS.md 内 AOCI 机器区块的强制口径）**：AOCI 只按需载入需要的内容（SCOPED）；AOCI 更新（`aoci_maintain` / `aoci_update_entry`）**不设为任务收尾的必做工作**，仅在用户明确要求时执行。与机器区块冲突时以本条为准。
- **最终确认铁律（业主裁定 2026-11-23）**：AOCI 条目与 CodeGraph 图谱都是索引层证据，**不作最终依据**。凡要据以改代码、下定罪结论或评估影响面的事实，必须回到源文件以 **read 通读相关段落 + grep 全量核对引用面**后才算确认——索引可能过期、图谱有盲区（见下）、条目是模型转述。索引与源码冲突时以源码为准，并顺手修正索引。
- **盲区（缺边且不报警）**：三类跨界接线在图中**完全不存在**，查询为空不代表无调用方：①宿主以 `GetProcAddress` 按字符串名动态加载的引擎/桥导出符号；②Dart↔C 的 FFI 按名绑定（`lookupFunction`）；③共享内存块名等字符串契约。这三类恰是本仓主干接线。
- **铁律**：凡评估引擎/桥 ABI 导出符号的改动影响面，**禁止**以 CodeGraph 的 callers/impact 为依据；必须另行按符号字符串名 grep 宿主侧全部 `GetProcAddress` / `lookupFunction` 加载点逐个核对（实测先例：`auradsp_set_param` 的真实宿主调用方图中一条未抓到，impact 仅给出引擎内部符号）。
- **索引归属**：索引是本地状态（`.codegraph/`，已被 `.gitignore` 忽略），不入仓、不作交付证据；换机或换克隆后按需重建。
- **委派边界（2026-11-25 owner 裁定）**：主代理派发子代理必须显式声明 `AOCI_READ_MODE: NONE | SCOPED | FULL`、精确范围与 CodeGraph 范围；缺省 `NONE`。子代理不得自行调用普通 `aoci_overview` 或维护 AOCI，主代理统一负责完整认知和最终维护。统一合同见 `.ai/rules/code_cognition_read_scope.md`。
- **CodeGraph 使用顺序**：主代理先确认索引状态，局部任务用 `codegraph context` / `query` / `node` 获取相关符号与代码块，再按需读取 AOCI Entry；子代理不得自行全量重建索引。

## 3.9 门禁宿主与远程长任务教训

### 门禁宿主 Start-Process 挂死（2026-11-25 fixC/fixD 两连踩；2026-12-09 自 AGENTS.md 迁入）

- schtasks 宿主脚本里用 `Start-Process -Wait -PassThru
  -RedirectStandardOutput/-RedirectStandardError` 跑
  `tools\build_windows.ps1`：构建本体已完成（日志尾有收尾
  横幅、产物齐全）后宿主仍挂 12+ 分钟不返回、「build rc=」
  永不落盘（fixC、fixD 两轮复现；同形态的 fixB 曾正常）。
  机理未定罪（疑似子孙进程持有重定向句柄），不凭猜修工具。
- 此后门禁一律：构建输出重定向由被调脚本自理或用日志轮询
  判完成（看收尾横幅 + 产物时间戳），不在宿主里
  Start-Process -Wait 带重定向等构建；判读完成以子任务
  自身日志为准（与「宿主残留」老规矩同源）。恢复手法：杀
  宿主 powershell（按命令行匹配脚本名），剩余步骤另起
  无 Start-Process 的直跑任务。

### 远程长任务默认通道（2026-12-09）

- 一切远程长任务（构建/打包/门禁）一律走 `tools/remote/agentd/`
  的文件投递式监视程序（jobctl submit/status/wait，有界轮询），
  不再临时拼 nohup/计划任务 + sleep 轮询；计划任务通道退为兜底。
  分工登记见 `tools/remote/README.md`。

## 3.10 审查条目的完成标注（2026-12-13 owner 裁定）

审查文档（`docs/40-回顾/review-*/*.md`、`docs/30-审查/`、各登记册）里的
每一条问题，完成之后**必须在原条目处留下带日期的完成记录**：

- **修好某一条**：在该条标题的**正下方**紧贴补一行
  `**【YYYY-MM-DD 已修复】** <怎么修的> <提交号> <门禁/验证>`；
  原条目的证据、影响、建议原文一字不动。
- **复核时发现某条其实早已完成、但没标注**：同样在标题正下方补
  `**【YYYY-MM-DD 复核已完成】** <依据：提交号/代码位置>`；日期写
  **复核的日期**，不回填成修复当天的日期。
- 只写已核验的事实：提交号须 `git log` 确认存在、主题行对得上；代码位置须
  当下成立。核验不了就写「待核验」，不写「已完成」。
- **这与「不修改历史」不冲突**（owner 2026-12-13 明确）：不改写的是条目
  原文与当时的判断；标注是**追加**的完成事实，让读者不必翻 git 就知道
  哪条还开着。只改汇总表里的数字、不在原条目处标注，算不到位。
- 汇总口径（高危/需裁定计数、闭合报告的桶）随标注同步更新，并写明
  「截至 YYYY-MM-DD」。
- 落盘方式沿用大文档规矩：按「行首 `### <编号> `」锚定，程序读出
  整行再插入；不凭终端输出手抄标题（终端是乱码，抄必错）。

## 4. 常用命令速查

```powershell
# 0. tools 统一入口（2026-12-12 重构）：所有脚本经注册表调用
python tools/run.py list                  # 列出全部工具
python tools/run.py gate all              # 跑全部门禁（skip manual_only / 缺前置）
python tools/run.py test tools            # 跑工具自身测试
python tools/run.py <name> [args...]      # 调任意已注册工具

# 0b. 构建与打包（2026-12-26 统一：installer/build/ 构建层 + installer/pack.py + packkit）
python tools/run.py build --platform windows --verify   # 环境探测（linux/android 同）
python tools/run.py build --platform windows --config Release   # 仅构建（build-<p> 为等价别名）
python tools/run.py pack --platform windows --build --mode all --signature-mode test --sha256sums
python tools/run.py pack --platform linux --build       # Linux 一键构建 + 打包（仅 Linux 宿主）
python tools/run.py pack --platform android --build --ksu require  # Android 一键构建 + 打包（含 HAL）
#     pack-<p> 为等价别名；--config Release|Debug 三端同名同义（Windows --build-type 兼容别名）
#     build-windows --package 仅遗留兼容（只出便携 zip），完整打包用 pack --platform windows --build
#     体系口径：docs/10-架构/三端构建命令统一与README口径规范-2026-12-26.md
#     SDK 默认读 toolchain*.json（android 段 / signing.android / sdk.projectm_linux_x64）

# 1. 运行底层 C++ 引擎全量单测 (100% PASS 门禁)
python test/runner.py --smoke
#    等价于：python tools/run.py smoke --smoke

# 2. 运行 UI 自动化前置置顶测试
python test/runner.py --ui

# 3. 前端静态代码分析
cd app/auradsp_app; flutter analyze

# 4. 构建 Release 版本应用
cd app/auradsp_app; flutter build windows --release --no-tree-shake-icons

# 4b. 构建 C++ 引擎并自动同步产物到 test/app-runner/dist
#     入口 = 根 preset（windows-x64 → windows-x64-release，构建树 build/windows/x64，
#     产物 core/desktop/windows/out/Release）；成功后自动分发三处消费端
bash core/desktop/windows/build_engine.sh

# 4c. 仅同步已构建产物（不重新编译）：把真相源覆盖分发到 test/app-runner/dist
#     任意端点缺失或单文件失败仅告警跳过；-WhatIf 预演，-PackZip 重打包发行 zip
powershell -ExecutionPolicy Bypass -File tools/build/windows/sync_artifacts.ps1

# 4d. 发行包清单：dist/<产品>-<平台>/build-info.txt（版本/提交/DLL SHA256）
python tools/gates/dist_manifest.py --check

# 4d. 设计令牌：改 app/auradsp_app/design/tokens/aura.tokens.json 后重生成（tokens.g.dart 勿手改）
python tools/gen/gen_theme.py            # --check 只校验不写盘
python tools/gen/l10n_cjk_scan.py        # 硬编码中文扫描；--baseline 降基线（棘轮）

# 4e. 文档相对链接检查（**不进 CI**：大量文档/报告更新后必须手跑）
python tools/gates/check_doc_links.py

# 4g. 两条路径扫描门禁（ENVCFG-1 剩余缺口，2026-12-21 立；已进 CI 的 J1 静态门禁）
#     doc-paths       活文档里的脚本路径必须能在仓内定位（防文档漂移复发）
#     hardcoded-paths 代码/脚本里不得写死工具链或仓库绝对路径
python tools/run.py doc-paths
python tools/run.py hardcoded-paths

# 4f. UI 录制回放链路（2026-12-16 打通；排查记录见 docs/20-执行/UI录制回放排查记录-127px错位-2026-12-16.md）
#     --debug 启动 App 操作 → ui-collect 转场景 → ui-gen 生成测试 → flutter test
python tools/run.py ui-collect --trace $env:TEMP\auradsp_debug_trace.jsonl --out test/ui/uispec/my_scenario.json
python tools/run.py ui-gen --spec test/ui/uispec/my_scenario.json --out app/auradsp_app/test/generated/my_scenario_test.dart
#     ⚠ 生成测试必须放 test/generated/；collect 后必须 gen（否则跑旧测试）
#     ⚠ flutter 用 3.50.3 全路径（PATH 里的旧版 Dart 3.13.7 不满足 ^3.14.0）

# 4g. MilkDrop 预设测试器（tkinter GUI + CLI，零第三方依赖）
python tools/run.py milkdrop-preview                 # GUI（左分类/中预设/右画面）
python tools/probes/milkdrop/preview_tk.py --scan    # CLI 全量扫描（110 预设）
python tools/probes/milkdrop/preview_tk.py --shot 01_flow/deep_currents   # 截图
#     改 Dart 后要重建才生效：python tools/run.py build-windows
#     （Dart 改动编进 dist/.../data/app.so，不是 exe —— 看 app.so 时间戳）

# 5. 受限网络或 API 推送代码到远端
python tools/remote/push_via_api.py main
```
