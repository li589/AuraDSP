
# AuraDSP 项目长期备忘
- 项目定名 **AuraDSP**（2026-10-08，用户选定；原方案 PrismDSP/Resona 落选）。仓库主分支 main，初始提交 d1e35fa。
- **里程碑 2026-10-09：Enforcing 端到端打通**（sepolicy 9 条 + bool-read 修复后，听感确认混响/低音可闻）。设备验证默认 bass 15dB + LARGEHALL1（有意极端值，参数接线后回调）。
- source/ 为第三方只读克隆区不入库；vendor-src 子目录禁止携带嵌套 .git（已清除 8 个，含 spike/aidl-src 5 个）。
- .gitattributes 已统一 LF。构建产物 out/、venv/、.codegraph/ 均在 .gitignore。
- 写代码时优先用 codegraph 检索代码结构（项目根 .codegraph/ 索引）。
- 架构唯一真相源：docs/00-总览/项目架构与开发规范.md（命名/Git 规范/铁律都在里面）。
- **vendored libfmq 坑**：`read(T*,size_t)`/`write(const T*,size_t)` 返回 **bool** 不是元素数（MessageQueueBase.h:153/208）。永远 `if (!mq->read(...))`，禁止 `size_t n = mq->read(...)`（bool→1 静默错误，曾造成两天"read status failed"假根因，2026-10-09 才定位）。
- **build_jdsp.sh 增量缓存**：已改为 `[ ! -f out ] || [ src -nt out ]`；旧版只查存在性导致改源码不出现在产物里。鉴别手法：改过的行为在设备上没生效时，先用可观测的编译期常量（如新 MQ 容量 7680 vs 旧 3840）判定设备跑的是不是新二进制。
- **ksud sepolicy 语法**：magiskpolicy 式 `allow s t class perm`（无冒号）。9 条规则集 = Enforcing 下 FMQ memfd 跨域共享最小集（详见 .workbuddy/memory/2026-10-09.md）。
- **ksud 模块脚本变量作用域**：安装期 customize.sh 用 `MODPATH`（无 MODDIR）；运行期 post-fs-data.sh/service.sh 需自设 `MODDIR=${0%/*}`。混用会得到空变量 → 路径缺前缀 → "Read-only file system"。首装失败 ksud 自动清 modules_update，重装幂等。
- **Phase 4 已完成**：auradsp_jdsp_v0.4.0 KSU 模块已安装（soundfx 快照 22 库 + 启动挂载链），持久化验证待重启。
- 运行中手动替换 .so 后必须 `killall audiohalservice.qti` 确保 dlopen 新库（模块化部署路径 post-fs-data 启动则天然生效）。
- **品牌体系（2026-10-09 用户拍板）**：应用统一名 **AuraDSP**；引擎族 **AuraDSP Engines**，Android 拆 **(Root)** KSU 模块（HAL 全局）+ **(Rootless)** APK 内置（会话级）；UI=Flutter（多语言/多声道/可视化）；APP = Engines + UI。产品真相源：docs/00-总览/产品架构总览.md。
- **GitHub**：仓库 github.com/li589/AuraDSP（公开）；gh CLI 已登录 li589 可直接用；本地目录 JamesDSP 即该仓库。
- **git 提交纪律**：提交前 `git status --short` 全量核对；勿按子树 add 而提交信息声明树外文件（曾漏 registrar/include|src/ 靠补提交修复）。

## AuraDSP Win11 APP（2026-10-09 全链路打通）
- Flutter SDK：**C:\FreeRulesPrograms\BasicToolkits\Flutter\flutter-3.50.3**（3.50.3 stable / Dart 3.14.3，A5 2026-12-14 钉版；本机 toolchain.local.json 已指向；用户 PATH 仍为旧 3.47.9，待 owner 切换；迁移链 C:\dev\flutter → BasicToolkits\flutter（2026-10-09）→ BasicToolkits\Flutter\flutter-3.47.9（2026-12-11），已入用户 PATH，规范文档 §5.1 有环境表）；并存 3.50.3 于 Flutter\flutter-3.50.3（A5 用）；APP 工程 app/auradsp_app；引擎 DLL 产物 core/desktop/windows/out/Release/auradsp_engine.dll。
- 构建：`flutter build windows --release`（约 40s，analyze 0 error）；产物 build/windows/x64/runner/Release/（exe+DLL 随包，install 链在 windows/CMakeLists.txt，DLL 路径三级向上 `../../../core/...`）。
- 引擎 handle 独占音频 isolate（lib/engine/audio_isolate.dart，WASAPI shared 轮询推）；UI 不触 RT 路径；viz 经 ValueNotifier 30fps。
- **viz 频谱三连坑（2026-10-09 定位）**：① emit_viz 只在发射时写环形历史 → 每两块丢一块产生梳状混叠假峰（已拆 viz_write 每块写 + emit 只做 FFT）；② FFT 1024@48k 分辨率 46.9Hz，20-50Hz 对数带分不到 bin → 提到 4096；③ 直流/块不连续经汉宁窗泄漏进最低带 → FFT 前去均值。烟囱测试必须用相位连续信号（复用 240 帧块缓冲会产生 0.2 级直流假象）。
- **声场展宽上限**：libjamesdsp mix=1.0 执行 band-centre（中置全剥离，单声道→静音）。UI 0-100% 映射引擎 0-0.75（AppModel.stereoWidenMax）。
- 混响= T2 效果仅品质档：UI 点击预设自动升档（setReverbPreset）+ 守卫徽标可点。延迟读数 = 算法附加延迟（T0 效果恒 0，语义 tooltip 已加）。
- **_IconAction 教训**：透明底色的 GestureDetector 必须 `behavior: HitTestBehavior.opaque`，否则 deferToChild 下点击穿不进（曾致侧栏收起钮失灵）。
- FFI 三教训见 memory/2026-10-09.md（同文件 Edit 禁并行 / asFunction 必须显式 Dart 签名 / WASAPI vtable 按时序交错绑定）。
- **沙箱清杀子进程**：PowerShell 工具会话结束时其子进程（如启动的 GUI app）被一并杀掉，不是崩溃；验证 GUI 要在同一条 bash 命令里启动+测试。
- **扩展规划 v0.1（2026-10-09）**：docs/10-架构/APP-插件与信号图扩展规划.md。五方向：插件沙箱桥（每插件一进程，VST3 GPLv3 路线 + CLAP MIT 一等公民 + VST2 用 fst 头）/ Liveprog EEL2（vendor 已有 liveprogWrapper，加 slider regvar 即可）/ 信号图一模型两视图（graph.* 进 engine_api v2，Android 图视图只读）/ 卷积 IR（ASRC+dr_flac 已在 vendor，缺 ABI+FileGate）/ 效果两级参数卡。决策点 D1~D5 待拍板，排期 M2→M4→M3→M5→M1→M6→M7。
- **M2 Liveprog 已交付（f86a86a 已推送）**：engine_api v1.1 + vendor 补丁 P-001 + 编辑页。坑：EEL @init 空段=语法错误；NSEEL regvar 必须编译前（freevars 清注册）。下轮 M4 卷积+FileGate → M3 链视图。
- **M4 卷积+FileGate 已交付（98f037e 已推送）**：convolver.* 全暴露 + 六道门卫 + T2 守卫 + UI 卷积卡。坑：dr_* 实现 vendor 已有勿重复 define（LNK2005）。下轮 M3 链视图。
- **审查修复 R-1/R-2 + M3-a 已交付（2d687da 已推送）**：_wfopen 中文路径/IR 64M 样本上限；tube+xfeed 开关 + graph.effects 注册表 + 信号流条。坑：heredoc 写 C 转义三层损耗（用 chr(34)）；push 假 up-to-date 须 gh api 核实。真·重排序需 process 链补丁（M3.5 决策）。
- **M5-a 分带展宽已交付（34afe03 已推送）**：P-002（5 子带独立 mix）+ StereoCard 高级折叠区。坑：engine 清 band 标志必须同时调 vendor UseUnifiedMix（烟囱 mono 定量法：全带 0→0.60/全带 1→0）；build 退出码被管道 grep 吞——验证构建要单独数 BUILD OK。bass 频点细化需换算法（dbb 网格固定）；参数化混响待 D4。
- **M5-b 低频搁架已交付（fe37e7b 已推送）**：wrapper 层 RBJ low-shelf（零 vendor 改动）+ BassCard 高级折叠区。教训：①shelf f0=半增益点（RBJ 语义）②低频烟囱须跨块取全局峰（单块采不到峰）③vendor 输出限幅恒开会钳强正增益。剩：M5-c 参数化混响（D4）/ M3-b。
- **M5-c 参数化混响已交付（5a23722 已推送）**：wrapper Freeverb（8comb+4ap，链后 wet/dry）+ 03 卡四滑块。坑：damp=1=damp2(0) 反馈全灭退化态（湿尾归零合法）；heredoc>2KB 会被 bash 截断——改 Write 脚本执行，ARB 批量键丢失会在 gen-l10n+analyze 才暴露。
- **M3-b 预设系统已交付（da3e9f8 已推送）**：全参数 JSON 快照 %APPDATA%/AuraDSP/presets；行尾欠账清偿（仓库级 autocrlf=false）。规划剩 M1 插件（待 D1-D5）+ M3.5 重排序（需 ADR）。
- **M5 第二批 eq.curve 已交付（33402a7 已推送）**：multimodalEQ 轴注入（NUMPTS=15、makima/om0）；补齐必须 log 域重采样（线性采样挤掉轴点）。**source/ 审理报告已出**（docs/）：P-1 全员嵌套 .git 待剥除；P-2 RootJamesDSP README=Rootless（疑克隆错仓）待核实；lsp-plugins 源码组织待核验（src/ 无预期插件子目录）。
- **阶段收尾（70de148 已推送）**：source/ 已剥 .git+ORIGIN.md 登记（RootJamesDSP=Rootless fork 结案；lsp=元仓库，各插件独立仓；bass_enhancer 算法在 LSP 插件仓，pulseeffects 只 wrapper）；tools/ 沉淀烟囱+UI 断言 8 件套；阶段性回顾见 docs/。待拍板：D1 GPLv3→M1、M3.5 ADR。
- **算法审计+M3.5/UI 方案已出（f651607 已推送）**：全效果 1.03% CPU 无热点；docs/10-架构/UI-六页架构与M3.5重排序方案.md（六页/双击归位/VDC/3D 混响/处理链页=P-004 链表化 ADR-004 草案）。API 推送 422 时改 JSON body 三步手工（blob/tree/commit sha 逐级校验）。D1 GPLv3 已由用户拍板。
- **M3.5 重排序已交付（726d4f9 已推送）**：P-004 表驱动链（chain[16]+RebuildChain 白名单校验，双 process 函数改表遍历）+ graph.order（完整重排模型）+ 六页导航 + 处理链页 v1。**验证方法论：顺序类改动的数值验证会被 limiter 渐近底噪淹没（同序两次差 0.0043）——必须用跨非线性级饱和的强效应探针（liveprog 增益×2：钳 1.0 vs 尾置 1.3985）**。改 vendor 关键补丁优先用 Edit 工具（python replace 曾静默未落盘）。UI 点击 rail 要取带中心，先像素探测几何。
- **UI chrome 修复（fbc78d7 已推送）**：①**Flutter 图标 tree-shake 大坑**——增量构建不重新子集化 MaterialIcons，新增图标静默空白且换名无效；诊断看 `flutter_assets/fonts/MaterialIcons-Regular.otf` 大小（几 KB=子集，正常 1.65MB）；根治=构建加 `--no-tree-shake-icons`（已写入 docs §5.1 与构建命令）。②设置入口移顶栏右上角齿轮。③收起态点 logo 展开（去独立按钮）。④AnimatedDefaultTextStyle 是替换语义，漏 fontFamily 会让中文回落系统字体。⑤ValueSlider 双击归位 + 高级区箭头常亮。⑥UI 验证脚本必须阶段化：点击会污染后续坐标。
- **M5-3 已交付（cf1b402 已推送）**：P-005 卷积干湿比 + ddc.load/enable（VDC）；卷积卡改名「脉冲响应」+ 混合比例滑块 + VDC 卡。**两个 memset/返回值坑**：①P-005 scratch 必须在 JamesDSPInit **之后**绑定（内部 memset 清指针）；②DDCStringParser 返回 1=成功/0=跳过/-1=失败，按 rc!=0 判失败会误报。设置框背景=Dialog barrierColor+面板底色（原 transparent 导致无背景）。
- **脚本页三件套 + 卡死修复（6f1b462 已推送）**：Tab 捕获（Shortcuts/Actions 覆盖焦点遍历）/EEL 格式化（printDepth 与 nextDepth 分离）/语法检查（问题列表+点击跳行）。**重大教训：同一 FocusNode 同时挂外层 Focus 与 TextField = release-only 死循环**（无 assert，双核满转 8s/4s；外层拦截层必须用自建节点）。验证：GetProcessTimes 双采样 CPU（沙箱吞 keybd_event，键盘 UI 行为不可自动化，纯 Dart 逻辑走 flutter test）。
- **M3.5-c 处理链电平与旁路已交付（fe8e31e 已推送）**：P-004 链表注入 stageIdx，Process 循环常数时间 $O(1)$ 峰值采样无额外 FFT；280 字节定长 VizFrame 包含 16 声道 dBFS 电平并推 SPSC 无锁环；Dart 30fps 隔离订阅 + 节点独立旁路胶囊。验证：smoke_chain_meter PASS（直通 -10.46dBFS，Liveprog 放大 -4.44dBFS）。
- **测试基建彻底根治与目录分流（2026-10-10）**：①**血泪教训**：卡片主开关（AuraSwitch）未开启时，Flutter Slider 处于 `enabled: false`，任何拖拽和双击被框架无视！必须先 `ensure_switch_on` 激活卡片；②**像素级 Thumb 定位**：严禁盲写假坐标，通过实测 1400x900 窗口下 Thumb 圆心 `(583, 529)`、低频搁架 Thumb `(866, 715)` 真实拖拽；③**全流程差分断言**：前后截图区域像素比对，差异 < 限额坚决报错；④**目录职责明确**：全量测试入 `test/`（smoke/ui/data），开发小组件入 `tools/`；记忆入 `.ai/`，根目录建立 `AGENT.md`/`CLAUDE.md`。
- **文档导航入口 docs/README.md（2026-10-10 建）**：全文档索引。真相源仍是 `docs/00-总览/项目架构与开发规范.md`（已升 v1.2）+ `docs/00-总览/产品架构总览.md`；决策在 `docs/adr/`（ADR-001~004 已冻结，回退须新增编号不得原地改写）。
- **ADR-004 插件宿主形态（2026-10-10 定案）**：v1 **进程内双插槽 + 五级阶段插入**，取代扩展规划 v0.1 的"桥进程首选"。`kMaxPluginSlots=2` 编译期常量；`insertStage` 0=Pre-DSP/1=Pre-Vendor/2=Post-Vendor/3=Post-Reverb(默认)/4=Post-Limiter；ABI 新增 13 个 `auradsp_plugin_slot_*`，**旧单插槽符号全部保留**转发 slot 0（向后兼容无破坏）。**接受的代价：插件崩溃带崩宿主**——桥进程化是 ADR-005，前置条件是"先有插件崩溃采集口径"，无数据无法论证隔离收益。
- **新测试必须挂 test/runner.py（2026-10-10 教训）**：`smoke_multislot_and_stages.py` 与 `ui_verify_vst_and_eel.py` 写完后忘了登记，`--smoke/--ui` 跑不到——**未挂载的测试等于废测**。已补登，现为 10 项 smoke 全绿。
- **插件预设落盘分工**：引擎只做 VST3 `getState/setState` 或 CLAP `extension_data` 流序列化；路径与命名全归 Dart（`%APPDATA%/AuraDSP/plugin_presets/<插件名>/*.aurapreset`）。引擎侧不解析路径、不碰外部文件 IO。
- **用户裁定（2026-10-10）**：`docs/forensics/` 下 34MB 原始日志/tombstone **保留入库**（审计证据，勿删勿改），不清理。

## 记忆目录统一（2026-10-11 用户裁定）
- **唯一 AI 记忆目录 = `.ai/memory/`**。曾出现第二套 `.workbuddy/memory/`（WorkBuddy 侧），已于 2026-10-11 合并后移除；`.gitignore` 中 `.workbuddy/` 由注释改为**生效忽略**，防止 IDE 侧再次生成时污染工作区。
- 其他 IDE/工具 harness 目录（`.v2c/` `.video_agent/` `.codegraph/` `.tmp/`）一律忽略，不入库。

## 高频坑速查（跨会话最先看这几条）
- `--no-tree-shake-icons`：Flutter 构建漏了它，新增 MaterialIcons 会**静默空白**。诊断看 `flutter_assets/fonts/MaterialIcons-Regular.otf` 大小（几 KB=被子集化，正常 1.65MB）。
- 新测试写完后**必须登记 `test/runner.py`**（smoke→`smoke_files`、ui→UI 默认列表），未挂载=废测。
- UI 自动化：拖滑块前先 `ensure_switch_on`（`AuraSwitch` 关闭 → Slider `enabled:false` → 拖拽被框架丢弃）；必须 `HWND_TOPMOST`+`SetForegroundWindow`；必须 `assert_images_differ` 像素差分闭环。
- `flutter test` 不沙箱化：任何会写 `%APPDATA%` 的测试必须在 `setUp` 注入 `ConfigManager.baseDirOverride` 临时目录。
- libfmq `read/write` 返回 **bool** 不是元素数；`DDCStringParser` 返回 1=成功 / 0=跳过 / -1=失败；P-005 卷积 scratch 必须在 `JamesDSPInit` **之后**绑定。
- 顺序类改动的数值验证要用**跨非线性级饱和的强探针**（limiter 会淹没差异，同序两次差 0.0043 属噪声）。
- **`GetWindowThreadProcessId(hwnd, &pid)`：返回值才是线程 ID，out 参数是进程 ID。** 搞反会得出"同线程"的假结论（2026-10-12 实际踩过，导致 CLAP 白框根因误判一轮）。
- **VST3 `kResultTrue == kResultOk == 0`**（`vendor-src/plugin-api/steinberg/vst3/base/TUID.h`）。日志里 `isPlatformTypeSupported(HWND)` 返回 `0` 表示**支持**，不是拒绝。
- **`std::thread::detach()` ≠ "安全放弃等待"**：它放弃 join 但线程仍持有 `this` 与插件对象引用。超时收尾若 detach，随后 `unload` 释放同一批对象 → `0xC0000374` 堆损坏。正确做法是**隔离（放弃释放）而不是 detach**。
- **插件 GUI 的线程契约**：宿主父窗口、插件子窗口、消息泵必须在**同一个**线程。只建父窗口在本线程、`set_parent` 在别的线程 → 子窗口收不到 `WM_PAINT`（白框）+ 拖动无响应。可用"子窗口线程 ID == 父窗口线程 ID"直接断言。
- **`plugin_cache.json` 曾无 schema 版本戳**，`loadCache()` 无条件加载 → 列表永远显示陈旧数据（曾 76/76 `vendor="Unknown"`）。2026-10-12 B1 已修：信封 `{schema:2,...}`、不符即整份丢弃、落盘前自检拒绝全 Unknown 快照。**再改缓存结构必须同步 schema 版本 + Dart 测试 + rebuild_plugin_cache.py 三处。**
- Windows 进程退出码要看**真实值**：`0xC0000374`=堆损坏、`0xC0000005`=访问越界。Git Bash 报的 127 等低位截断值会掩盖崩溃；用 `subprocess` 包装取 `returncode`。

- **C1 起泵线程按模块共享**（2026-10-12）：`ModulePumpThread`（weak_ptr registry，key=canonical+小写二进制路径）。同 DLL 多槽挂载**绝不能**每实例各建泵线程——LoadLibrary 同模块 → 两条线程互斥 JUCE MessageManager 归属 → 死锁。泵对象 stop 失败必须故意泄漏（PumpDeleter），SEH 任务守卫毒化队列实现单插件崩溃隔离。共享 `once_flag` 不能放进带参的注册函数（只有首个参数生效——2026-10-12 实际踩过，CLAP/VST3 窗口类只注册了一个）。
- **僵尸进程锁 exe 的绕法**：内核态挂死进程 taskkill/Stop-Process 均无效时，`mv` 改名被锁文件（锁随 inode/文件走），链接器即可产出新文件。LNK1104 排查先 `Get-CimInstance Win32_Process`（Get-Process 可能看不见僵尸）。
- **audiodg.exe 句柄暴涨先关 Voicemeeter 再查 APO**（2026-12-19 实测）：audiodg 每 ~6.5 秒批量重建 Event+Registry Key+WaitCompletionPacket 监听（约 350/58/32，回收大部分后净漏 ~60–90/轮、约 3.5 万/小时）；Voicemeeter 8 运行时触发，退出即走平（句柄 9,090 冻结 12s、线程 42→10、WS 155.8→43.8 MB）。`AuraAPO EFX`/CLSID/端点 FX 引用清零后仍复发，与 Aura APO 残留无关；已泄漏句柄不自还，需结束 audiodg 回收。背景是强删被占用 APO DLL 善后 + Voicemeeter 双输出端爆红的极端态，疑似 VB 自愈缺陷与 audiodg 交互；卸载 APO 必须先正规卸载再重启，不可强删被占用 DLL。
- **并行会话工作区交缠拆分提交**：`git diff` 逐 hunk 过滤（含自家标记的 hunk）→ `git apply --cached` 精确暂存 → `git checkout-index -f` 同步工作区 → 重新 gen-l10n → 提交 → 备份恢复合并态 → 再 gen-l10n → 第二笔提交。gen 产物必须与所提交的 arb 同状态，否则编译期不一致。

## 延迟档已撤销（2026-10-12，ADR-006 取代 ADR-002）
- **不存在 `mode.latency`**，也不存在 `AURADSP_E_LATENCY_GUARD` 触发的拒绝路径（枚举值 -3 仅为不破 ABI 保留）。混响/卷积/Freeverb **一律自由使能**，设置页已无「延迟模式」三档选择器。
- **撤销理由**（用户实测）：切档静默回滚 → 选项「按了没反应」；守卫方向是「先开关、后切档」→ 改了档位再开效果必然撞拒绝，选项与可用性互相锁死。
- **半成品中间态是根因**：架构侧先「废除拦截、改自动升 quality」，引擎守卫却仍在 → 用户看不出档位却在被档位支配。**教训：跨层撤销决策必须同批落地 UI+FFI+引擎+ARB+文档，停在中间态比不做更糟。**
- 延迟现在是**测量量**：`compute_latency()` 只累加上报（`get_latency_ms()`），UI 用底栏总延迟 + 组件级脉冲实测徽标呈现。`graph.effects` 的 `tier` 字段仅作文档标注，不参与判定。
- 冻结 ADR 不得原地改写：ADR-002 原文保留 + 顶部加「已被 ADR-006 取代」横幅。ADR-005 是「插件桥进程化」预留号（已被 8 处引用），故本次用 ADR-006。

## 频谱渲染两处修复（2026-10-12）
- **高频柱塌成发丝**：`bw = max(1.0, span - gap)`，而 19k~20k 带的真实对数跨度只有中频带的 ~1/4，窄画布上减完 gap 即被钳到 1px。改为 `bw = max(3.0, span - gap)` 并**带内居中**（`x = x0 + (span-bw)/2`），圆角按 `min(2, bw/2)` 自适应。
- **氛围频谱残留最后一帧**：`AmbientSpectrum` 的 repaint 只挂在 `spectrum` 上，音频一停引擎不再产帧 → 画面永久定格；而 `paint()` 若继续重采样陈旧数据，又会把最后一帧的高值**反复抬回**导致永不归零。解法：State 持有 `Ticker` 看门狗，>200ms 无新帧即置 stale，`AmbientEnvelope.decay()` 用 0.70 快速衰减且**不吃陈旧数据**；衰减干净自动停表（空闲零开销）。
- **教训**：预计算尺寸/几何时不要手工复刻布局规则——`TextPainter` 与真实渲染会在字体度量、边框、内边距任一环节不一致（实测同为 110px 约束，估 1 行 18px、实渲 2 行 36px）。tooltip 气泡改为插入后用 `GlobalKey` 读回真实尺寸回正。
- **测试红/绿纪律**：「两分支改成同一公式」后对称性变成结构性保证，此时任何参数值都对称，断言对称的测试抓不住回归——必须断言**绝对下限**（如间距 ≥14px）才能钉住「没有偏移」这个真实症状。

## C2 扫描加速 / 异步不阻塞（2026-10-12）
- **枚举与元数据必须解耦**：`enumerate()` 只做目录遍历（零 PE 读取、零 LoadLibrary），
  元数据在 `scanStep` 里小批量取。一次性 API 直接复用同一条管线
  （begin → 排空 step → end），否则会出现"一次性绕过缓存"的伪性能差异（实测 46ms vs 4ms）。
- **缓存的键粒度陷阱（真实踩坑）**：一个二进制（.vst3 / CLAP bundle）可含**多个**插件类，
  深扫会产出 N 条同 path 的元数据。缓存若按 `path → 单条` 存储，重扫命中缓存时 N 被折叠成 1，
  表现为"深扫冷 79 / 热 76，凭空少 3 个插件"。**键到值是一对多时必须存列表**，
  重建用 `push_back` 而非覆盖。已固化为断言：`deep_cold == deep_warm`。
- **缓存深度要显式建模**：`m_scanCacheDeep` 记录条目是否深扫产出，复用条件为
  "指纹一致 **且** 深度足够"——深扫结果可服务快扫，反之不可（否则快扫后深扫永远拿不到真实类别）。
- **Dart 同步消息循环 case 内不能 `await`**（`await_in_wrong_context`）：把长任务抽成独立
  async 函数 fire-and-forget，结果以事件回报。让出事件循环用
  `await Future<void>.delayed(Duration.zero)`——这是"不阻塞 UI"的实质保障，比任何动画都关键。
- **分块粒度按最坏单步定**：深扫单步 p50 8.7ms 但 max 1041.8ms（长尾在大厂 DLL），
  故深扫 batch=1；快扫 batch=8。别用平均值定粒度。
- 扫描结果**渐进 append** 到 `m_scannedPlugins`，扫描过程中 `get_all` 即返回已扫部分 → UI 边扫边长。

### C3 挂载/卸载异步化（2026-10-12）
- **"锁范围窄"不等于"可以异步"**：`processSlot` 不持 `m_hostMutex`（靠 `inFlight`/`hasActive`
  无锁握手），所以 RT 路径不被 load 阻塞；但 `loadPluginSlot` 把整个加载都放在锁下，
  意味着想异步化就必须整段搬线程——全有全无。**正确做法是先把 load/unload 拆成两段**：
  `prepareInstance`（重活，锁外：解析 bundle → LoadLibrary → createInstance → activate）
  / `commitInstanceLocked`（微秒级，锁内：把指针挂进槽位）；
  `detachInstanceLocked`（锁内短：摘出槽位 + 等 RT 退出临界区）/
  `destroyInstance`（锁外：deactivate / destroy / FreeLibrary）。拆完之后"只让重活上
  控制线程、提交留在调用方线程"才成立。
- **瓶颈是调用方线程，不是锁**：Dart isolate 内音频泵（5ms/轮推 WASAPI）与命令处理
  在**同一事件循环**，所以挂载 p50 77.6ms / max 1144.1ms 会跳过 220 轮泵 → underrun。
  修法是把重活挪到引擎控制线程（std::thread + deque + cv），提交端只做微秒级入队
  （实测 0.010–0.056ms vs 同步 61.6/91.0ms）。
- **异步任务的状态字段用原子**（`std::atomic<int> taskState`），调用方无锁轮询；
  终态码 0 无/1 进行中/2 成功/3 失败。终态**粘性保留**直到下次提交——调用方不必
  担心"读得太早"。
- **被拒的任务不发终态事件**：该槽已有任务在跑时 `submit` 返回 0，此时若还发一个
  "失败"事件，会让上层把在跑的合法任务判成失败。静默返回即可。
- **UI 侧忙态要双向兜底**：引擎回执 `pluginSlotBusy`（真值）+ `loadPlugin` 乐观置忙
  并拦截重复下发。`_slotBusy` 字段**原本就声明了但从未写入**——接线时发现的是死代码。
- **门禁坑**：`flutter test` 与 `python test/runner.py --smoke` **不要并发跑**——
  资源争用会让 Dart 测试超时（`responsive_layout_test` 报 "did not complete"），单独跑则全过。

### C4 编辑器尺寸（2026-10-12）
- **"拉大框多出空白"的根因是宿主 WndProc 里没有 `WM_SIZE` 分支**，不是布局没铺满。
  插件子窗口（VST3 由 `view->attached` 建、CLAP 由 `gui->set_parent` 建）创建后尺寸就
  固定；容器放大 → 客户区变大 → 子窗口不动 → 多出来的是容器自己的空白背景。
- **两种格式的 resize 契约相反，不能统一处理**：VST3 规范要求宿主在 `WM_SIZE` 时调
  `view->onSize(newSize)`，由**插件自己**改子窗口（子窗口句柄归插件、有自己的布局
  逻辑，宿主强行 `MoveWindow` 会打架）；CLAP 规范反过来要求宿主**直接** resize 子窗口
  到客户区。所以要在 `IPluginInstance` 上开两个虚方法（默认空实现，不破坏既有实现）
  按格式分派：`onEditorResize`（WM_SIZE 回调）、`pollEditorSize`（定时器回调）。
- **插件的布局是异步的**（iZotope RX 系列典型）：`attached`/`set_parent` 之后真实尺寸
  要几十到几百毫秒才稳定，一次性同步会拿到中间态。用短命定时器 100ms × 6 = 600ms
  反复校正，tick 计数存 `GWLP_USERDATA2`，满次数自停；`WM_CLOSE` 也要 `KillTimer`
  （关窗走这条路径，不经过定时器自停）。
- 两个 Win32 细节：`GWLP_USERDATA2`（值 -5，Vista+）在部分 SDK 配置下不随
  `<windows.h>` 暴露（需 `WINVER >= 0x0600`），**手工 `#define` 补齐**而不是抬高全局
  `WINVER`——后者会改变整个翻译单元的 API 可见性，影响面大得多；
  VST3 侧 `onSize → 插件 resize → 容器 WM_SIZE → onSize` 会**回环**，用
  `m_lastViewW/H` 记住上次尺寸，没变就不重复下发。
- **自报尺寸要有合理性下限**（100×80）：低于此值视为"尚未布局完成"，不采信，
  否则会把容器缩成一个不可见的小方块。
- **反向验证手法（通用，值得复用）**：让探针支持 `AURADSP_DLL` 环境变量指定被测 DLL，
  用**未含本次修复的旧产物**跑同一套断言。C4 用它 3/3 FAIL 精确复现了用户报障
  （RX De-hum 容器 1136x897 而子窗口仍 560x540），新产物 3/3 PASS——
  这才能证明探针不是空跑，下次谁删掉 `WM_SIZE` 分支门禁会红。
- **尺寸类测试的目标值必须相对被测对象的当前值**（当前外框 ×2，上限取
  `SystemParametersInfoW(SPI_GETWORKAREA)` − 24px 防被系统 clamp）。用绝对常量
  （如固定 900×600）会踩坑：KV-Element-FX 自报 1230×730，初始就比目标大，
  "拉大"退化成"缩小"，断言误报 FAIL。
- **遗留 → C5**：`show_editor` 仍是同步调用，RX 169~568ms / KV 258~276ms /
  PatchWork 115ms，全耗在音频 isolate 事件循环上（568ms ≈ 跳过 100 多轮 5ms 泵）。
  C3 只异步化了 load/unload；"打开插件卡一下"很可能一半在 load、一半在这里，
  两者都要按 C3 同构模式异步化才算彻底。


- **P3a (2026-10-13)**: core/desktop/engine_api -> engine/, core/desktop/vendor-src -> vendor/ (git mv, R状态). 并行改动插件/host/crossfeed/arbmag请用新路径, 内容零改行可自动跟随.

## 10-19 → 10-24 精炼状态（2026-10-24 自 .workbuddy/memory 合并；详见各日期日志）

- **当前状态**：分支 `dev` 与 origin/dev 同步（Z13 三修 + Z14 于 419ce89 全部推送）。未决清单 A~R 全组关闭、实质清零；仅存 #94 多声道电平 = ADR-003 Phase B 工作量（2026-10-24 夜动工）。
- **Z13（079dbc7）**：compander 控制线程 `CompressorSetParam(forceRefresh=1)` 全量重置与 RT 消耗循环无互斥 → count 减成 -1 → `mOutputBuffer[-1]` 空写崩溃（minidump 实证）。修法 = kAuraStages comp lock=1 + `JamesDSPProcessMultiplexedStageSet` 两分支 honoring lock（此前 RT 唯一入口完全忽略该标志）+ `apply_comp` 控制侧同锁。门禁 `smoke_comp_race.py`。
- **Z14（419ce89）**：DDC 控制路径同型收口（set_ddc_enable/set_ddc_load + jamesdsp.c cmd 1212 的 DDCEnable/DDCDisable 补 jdsp_lock）。定界事实：ctrl_mutex 排除控制-控制竞争；ddcForceRefresh 无人置位（唯一调用方传 0）→ 危险刷新路径不可达；残余为形式数据竞争，修法结构性关闭。门禁 `smoke_ddc_race.py`（重锁竞争下零死锁 + 样本级生效）。
- **UI 三阶段重构收官**：P0（IndexedStack 保活 + hbTick 心跳 + RepaintBoundary + _notifyUi 合并）/ P1（settings 拆分 2509→父+6 part、设计系统迁 lib/ui、layering_guard）/ P2（aura.tokens.json→gen_theme.py→tokens.g.dart，parity 85 项；l10n 棘轮 218→0，三语 835+ key）。报告 `docs/30-审查/全天改动全面审查报告-2026-10-23.md`。
- **VB 桥按路插件 + Z12 超预算保护**：每 8 声道一组建独立引擎，插件按路勾选/旁路；保护激活时收窄到监听总线（vizStick），EMA<50%×6s 恢复，手动改掩码让位 + 60s 冷却。Dart 侧 vbAutoProtect 配置 + 设置页读数行。
- **E15 确定性流水深 v2**：深度 = ceil(回调帧/128)（1..16 自适应），传输延迟恒为 1 回调 = N×128；getLatencySlot 进程外槽改实时值。F-7 +2 块口径作废。
- **channelsMode 真值对齐（430849f）**：引擎仅 0=矩阵下混/1=离散逐声道；UI 原三档「立体声/5.1/7.1」选 7.1 恒被拒且镜像不回滚——已改两档真值 + 三语 hint + clamp。
- **部署核对铁律**：① DLL 导出用 ASCII `strings`（`-el` UTF-16 恒得 0）；② 一致性判源 mtime vs 构建时间，非 commit time；③ 本机 `flutter test` 全量并发 isolate 超时抖动（"did not complete" 逐轮漂移、单跑全过）= 环境性。
- **记忆目录裁定（2026-10-11，10-24 重申）**：唯一 AI 记忆目录 = `.ai/memory/`；`.workbuddy/memory/` 已再次合并并入本目录并移除。

## Liveprog 脚本 IDE 升级与引擎 P-039 闭环（2026-10-27）

- **Liveprog IDE 全景落地**：IDE 双栏布局（左侧编辑+快捷工具栏，右侧参数控制器+日志终端）、顶栏状态条与集成打开文件功能、EqualizerAPO Clean-Room 极简 EEL2 转换器、预置 6 类官方模板与脚本库。
- **Clean-Room EqualizerAPO 转换器决策**：针对纯 Preamp 配置采用极简 EEL2 生成（20 行干净 EEL2 vs 350 行通用库），150ms 编辑防抖与语法错误捕获，极大提升脚本加载速度与纯净度。
- **状态互锁安全决策**：① 脚本已应用状态下（`lpEnabled == true`），禁止点击 Compile（防止编译运行中的并发状态紊乱）；② 代码脏（未编译/编辑修改中）状态下，禁止点击 Apply，但**允许随时点击以取消应用退出**（`lpEnabled = false`），确保用户在写错脚本时能够无阻碍关停 DSP。
- **脚本库异步与防御式改造**：
  - 目录切换采用单选圆点（Radio）；
  - 失效目录以警告感叹号在最右侧操作组居左并列排布；
  - `<系统初始>` 目录受系统级保护（不可删除），且缺失时能自动重建内置模板；
  - 路径记忆：引入 `slotLiveprogSelectedDir` 持久化记忆最后打开的脚本目录；
  - **Flutter 测试大坑与教训**：在 Widget 测试中，`listDirAsync` 若使用 `Stream` 异步流遍历与 `CircularProgressIndicator` 结合，会导致 `pumpAndSettle` 持续等待流微任务而超时（10 分钟死循环）；改用 `Future(() { return listSync(); })` 配合 `isScanning` 状态指示，非阻塞且测试立即稳定 settle。
- **引擎补丁 P-039（libjamesdsp & engine_chain）**：
  - ① `LiveProgStringParser` 采用严格四段状态机扫描（`@init`, `@slider`, `@block`, `@sample`），`@slider` 独立编译并挂接到 block 首部执行，解决官方模板 5/6 报错；
  - ② 修复 `engine_chain.cpp` 中编译被拒绝（格式/语法错误）时未重置缓存导致下次正确代码因“同因抑制”被静默丢弃触发 5 秒超时的严重缺陷。
- **测试全绿与交付**：47 个 Flutter 测试套件 100% 通过；9 项 Python 冒烟测试 100% 通过；`l10n_cjk_guard_test.dart` 0 债务通过；`flutter analyze` 0 警告 0 报错；`build_windows.ps1` 全栈构建与产物同步完毕。

---

## 10-24 → 10-28 精炼状态（2026-10-28 自 .workbuddy/memory 合并；详见各日期日志）

> 搬迁自平台工作记忆 `.workbuddy/memory/MEMORY.md`（该目录不进 git、跨智能体不可见）。
> 覆盖 10-24 之后沉淀的范式：影子快照/在途守卫、三桥清单、延迟口径、补丁编号、静默异常出口、
> 插件 DLL 搜索目录、viz 帧 Python 镜像单源、预设系统边界与基线门禁、测试与环境坑。
> **此后 Windows 引擎/桥/插件/预设的既定范式以本节为准**；新增内容直接写在这里，
> `.workbuddy/memory/MEMORY.md` 仅作平台工作副本，改动须同步回本节。

仓库 D:\temp_desktop\Proj\JamesDSP，分支 dev。引擎 C（legacy/jdsp）+ Flutter
前端（app/auradsp_app）。事实源 DLL：core/desktop/windows/out/Release，
core/desktop/windows/build_engine.sh（**不在仓库根**）构建后自动调
tools/build/windows/sync_artifacts.ps1 分发 test/ 等三处。

### 既定范式
- RT/控制互斥：影子快照 + 块边界原子换指针（P-006 mEQ → B1-a liveprog →
  B1-b ddc）。控制线程在非活动槽构建，成功后原子换活动指针；RT 块首读一次
  指针，块内不碰换出实例。
- 在途守卫双条件：inFlight==0（RT 入口/出口原子增减，覆盖音频停流计数冻结）
  或 procCount >= retiredAt（换下后跑满 1 块）。有界等待按 GetTickCount64
  墙钟（Sleep(1) 实际粒度 5-15ms）。无槽返回 -4，绝不退化到活动槽原地写。
- 加载失败保留旧快照（不静音生效中的效果）。
- 插件 DLL 搜索目录（F1）：不识别厂商名，规则=插件目录 + 父目录 +
  win64/Cores/bin/x64/lib/lib64（相对两者各扫）+ AURADSP_PLUGIN_DLL_DIRS；
  cookie 必须记账 + 引用计数 + RemoveDllDirectory（否则搜索路径单调增长 →
  同名依赖绑到别人私有副本 → ABI 崩溃，边界 P0）。卸载侧成对 release。
- 审查 §8 路线 **9/9 完成**：B1-c b50e27f / B2 cc9f03d / B3 8705adf /
  B4 4446b1d / F1 bfce6e1 / D2 15531b3 / D1 b7819fe / D5 90b15dc / D7 c76f9bd。
  其后追加：B1-d af54ead / D4-a 91c6e4a / D3 0fc65b1 / D4-b 5e1f3e7 /
  D6 d8f380f / §7-1 ABI 镜像 778ead1 / §7-5 三桥 .def 扩面 07dc569 /
  E4 stage16 跨模式 ca3526b / E5+E6 27f5722 / G1 销账 f253981 /
  §7-2 桥 ABI 协商（P-028）f4638ec。余项仅剩：E1 _onMessage 拆分（大重构，
  建议单独立项）；E2/E3 已随审查轮落地核实。
- **viz 帧 Python 镜像单源（§7-1 定论）**：ctypes 镜像只在
  `tools/lib/viz_frame.py`（导入即跑 sizeof 哨兵 + FIELD_OFFSETS），其余一律
  `from viz_frame import VizFrame`；门禁 `abi_consistency.py` 三项：M1 全仓
  不许第二份字段表（判据=方括号区域内含 stage_ch_levels 元组）/ M2 解析头文件
  按 名称/偏移/尺寸 逐字段比（只查 sizeof 会放行「顺序错但总长凑巧」）/
  M3 sizeof 哨兵 + AURADSP_ABI 联动。消费方路径解析**向上找仓库根**，
  不写 '..' 深度算术。冒烟合成片段必须用字符串拼接，否则 M1 自己命中自己。
- **三桥清单（§7-5 定论）**：asio/vaio/vb 各有 .def ↔ 头文件 ↔ Dart lookup
  三处清单；门禁 `abi_consistency.py --bridges-only`：B1 双向 1:1 / B2 Dart
  硬绑定符号必须真导出（必需=直接 lookupFunction，可选=`X?` 字段 + `_lookup`
  helper 即 _g 系列 6 个）/ B3 Dart typedef 元数 vs C 声明。**活体层不可省**
  （.def 改了忘重建，纯清单门禁照样绿）。桥重建：cmake --build
  core/desktop/windows-drivers/out --target auravm/auraasio/auravaio_bridge。
- **补丁编号（D6 定论）**：`P-NNN` 是唯一权威标识，单调递增永不复用，登记在
  `engine/legacy/PATCHES.md`（P-001..P-025）。工程专项代号（B1-c/D7/Z13/M3.5-c…）
  **降级为别名**写在编号后（`P-018 B1-c`），只用于对照审查报告章节。
  门禁 `tools/gates/patch_id_scan.py` 四规则：编号必须紧跟标记 / 必须已登记 /
  别名不得映射两个编号 / 登记表不得重复。
- **静默异常（D4-b 定论）**：出口在 `lib/core/error_sink.dart`——`swallow(e,st)`
  冷路径、`swallowThrottled(e,st,tag)` 热路径（head 20 + every 500，先判后建）。
  门禁 `tools/gates/dart_swallow_scan.py` 四规则：R1 空块必留痕或标记 / R2 循环
  包壳必 throttled（不接受标记豁免）/ R3 禁 `catch (_)` / R4 理由不得敷衍。
- **延迟口径（D1→D7→B1-d 定论，别再翻车）**：结构性帧数属**工作采样率域**
  （jdsp.fs），不是设备率——96k 下引擎先 ASRC 到 48k 再跑 DSP。
  **comp 延迟 = (fftLen − ovpLen) + D**，`D = ovpLen − gcd(ovpLen, 完整工作
  块长)`；块长整除 hop 时 D=0。实测 48k tf=1：blk512→3584、blk256→3840、
  blk441→4095。fftLen 随 tfresolution（tf0 1792 / tf1 默认 3584 / tf2 2048 /
  tf3 0）。D7 曾断言「块长 < ovpLen(512) 时整块直通 = 0ms」——**已被 B1-d
  推翻**：那是启动缺额没吐导致的直通 bug，不是设计。limiter 默认 lookahead=0 → 0ms，
  =1 才 (la_len−1)/fs≈1.5ms（原表写死 2.0 是虚报）。ASRC 自身 <0.03ms，
  只计环形缓冲 ceil(inFs/fs)。
- comp 启动段直通（B1-d）：根因是「把本块没产出当成本块无需改动」——抽干循环
  在 OutputBufferCount==0 时一次都不跑 → 输出缓冲仍是未处理原声；且块长与 hop
  不整除时周期性复发（441 帧块 7 次、500 帧 2 次）。修法 = 启动吐 D 个静音
  （OLA 爬升段本就静音），此后 可用输出 = D − (I mod ovpLen) ≥ 0 恒成立。
  代价是延迟 +D，必须计入上报。MAX_OUTPUT_BUFFERS_DRS 2→4（旧值压在越界边界）。
- 桥的 RT 排空（D2）：三处 FreeTestFile + VmBridge 重建序列统一用
  `VmPumpCore.h` 的 `RtInBlockGuard`（RAII 成对）+ `WaitRtDrained`（墙钟 3s）。
  禁止固定 Sleep 等 RT；超限保留不 free（可控泄漏换不可控崩溃）。
- **预设系统边界（2026-10-28 定论，commit 8486e11）**：`sessionOnly` 标志的语义
  是「只随会话记忆、不入预设」——routing 全节（设备端点/ASIO/模式镜像 14 项）
  必须靠它排除，否则载入预设会清空用户设备并即时落盘。`snapshot`/`apply` 双侧
  都要过滤（节级 `_isSessionOnlySection` + spec 级），漏一侧即单向失效。
  `defaults.json` 是 fullRewrite 的基线，**与 ParamRegistry 的一致性必须常驻门禁**
  （生成器 zz_gen 是一次性工具，不跑就漂）；出厂预设键集须与基线完全相同
  （多=孤儿键、缺=取不到基线）。指纹=f(快照)，快照里放「apply 不回写」的镜像参数
  → 只切模式就误标「自定义（未保存）」。会话 payload 版本随指纹算法变更抬位，
  旧锚点按版本丢弃。

### 测试 SOP
- 反向验证必须做：临时还原 pre-fix 行为重建 DLL，核心断言须失败（非空转证明）。
- 测试时间戳取块首（=视图指针读取时刻），取返回后会误归跨界块假失败（B1-b 踩）。
- 断言阈值须用反向验证实测数据标定；时序阈值要避开 CPython GIL 切换间隔 5ms。
- race 测试压测须防引擎同内容去重早退（交替不同输入）。
- flutter test 全量并发有 isolate 超时抖动（失败文件逐轮漂移、单跑全过）。
  **治本法：`--concurrency=1 --timeout=90s`**。**不要为"清残留"杀 dart.exe**——
  杀了再跑会抖出 `Connection closed before test suite loaded`；直接重跑即全绿。
  `did not complete` 会**连挂两轮同一文件**（D4-b 轮 settings_asio 连挂两轮、
  第三轮才全绿）。判据是「单跑全过」；别因为连着两轮同一文件就去改代码。
- 批量改写 SOP：先 dry-run 打印每文件处数 → **倒序**替换（行号不漂）→
  **先改块体、后补 import**（import 在文件头会平移后面所有行号）→ 映射表键的
  路径前缀必须与传入的 rel 完全一致（D4-b 踩：表里 `engine/...`、传的是
  `lib/engine/...`，22 个 tag 静默失效且门禁照样绿——因为它只查有留痕）。
- 计时口径：`GetTickCount64` 分辨率 15.6ms，量不了亚毫秒；`Sleep(n)` 只保证
  「至少 n」，本机实测 `Sleep(1)` 真耗时 10~15.9ms。精确计时一律 QPC +
  自旋到点（`SwitchToThread`），并加同机 `Sleep(1)` 基线对照，断言写成
  「事件唤醒 < 基线 − 5ms」，结论不依赖机器定时器分辨率（D3 踩）。
- 门禁四件套：runner.py --smoke 100% / flutter test --concurrency=1 全绿 /
  flutter analyze 零 / build_engine.sh 重建同步。
- **不重建产物的反向验证**（2026-12-05 P0 用法）：被测物是可独立编译的薄包装层
  （如 `core/android/hal/effect/AuradspEngine.cpp`）时，用 `git show <修复前提交>:<源码>`
  取出旧源码，让同一份黑盒夹具分别对新旧源码编译运行，旧的须变红。比在仓库里
  临时还原行为干净；挂死类场景按场景分进程、靠超时判定。当场查出两处「修复前也
  通过」的无效断言。
- **包装层增益会掩盖宽度断言**（2026-12-05 踩）：HAL 包装层把 post gain 乘到整段
  `frames × channels`，引擎只处理前一半时后一半也被改成「已变化」。判断引擎是否
  按全宽处理，测试里增益必须是 1，或改用「有无外来请求逐位相同」的差分断言。
- **Android App UI 自动化的三个坑**（2026-12-06 实踩）：①每次 `input tap` 前先确认
  `dumpsys window | grep mCurrentFocus` 是目标包（曾被 SaltPlayer 前台误导，点击全落错应用，
  还把「点了没反应」误判成功能故障）；②底部电源开关短按会被 Flutter 手势吞掉，需
  `input swipe x y x y 150` 长按；③Rootless「普通独占」切换会弹 3 秒阅读解锁的说明框，
  BACK 等于取消，必须等 3 秒后点「确认」。
- **并发夹具的观察窗要用「探针 + 闸门」，不能靠睡眠**（2026-12-05 T5 踩）：Windows
  定时器粒度约 15.6 ms，`sleep_for(4ms)` 实测 15 ms；被测线程是否真在忙碌点上，
  睡多久都保证不了。做法：假引擎/假 MQ 提供把被测线程按住的闸门，主线程确认探针
  为真后再发调用，检查完放行；放行带超时兜底，修复前源码才不会把进程拖死。
  「等某事发生」一律自旋探针，不用 `sleep(n)` 估（S6 曾用 `sleep(20)` 假定 close
  线程已翻状态，线程启动慢了就撞上「已打开」分支，测不到目标路径）。
- **计数窗要由被测路径自己取数**（2026-12-05 踩）：量「慢调用期间处理了多少块」时，
  主线程在调用前后各读一次计数是错的——修复前工作线程连等事件都握着锁，参数线程
  排在它后面很多块才拿得到锁；调用返回后、主线程从 join 醒来前还在走块。两头都会
  把窗外的块算进来，对修复前源码给出过 43 块的假通过。让假引擎在慢调用的入口和
  出口自己记计数。

### 契约门禁坑
- Part H reason-token：set_error 字面量须匹配 `<subject>: <token>[ (detail)]`，
  新 token 三方登记（engine_error_map.dart kEngineReasonTokens + arb zh/en/ja
  errXxx + 引擎字面量）。扫描器不匹配三元写法（盲区）。
- 引擎行数变化后 param_contract fixture 哨兵过期：python tools/gen/gen_param_contract.py
  再生，确认仅哨兵行变化。
- dart analyze/编辑后 gen 文件（l10n gen 在 lib/l10n/gen，受 l10n.yaml 指向）。
- **判标记绝不能按行 grep**（D6 踩）：`grep -v 'P-[0-9]\{3\}'` 会漏掉
  「编号写在说明文字里」和「日期在编号前」两种形态（同一行别的 P-NNN 把整行
  过滤掉了），15 处全部漏网。正解=按标记结构解析（`[PATCHED-AuraDSP <tail>]`
  再判 tail 是否以 P-NNN 开头）。同理扫 `catch (_)` 要先剥注释与字符串。
- **文件名从名称推导的落盘物（预设）**：保存/删除都不能再靠推导，必须回读内容
  对账（归一化会碰撞：`My Song` 与 `My_Song` → 同一个 `my_song.json`）；冲突副本
  加 FNV-1a 短哈希。导入必须版本闸门（`> schemaVersionCurrent` 拒绝）+ 同名改名
  `Name (2)`（纯数字后缀，语言无关）。
- **插件表匹配（F3 定论）**：禁裸子串、禁依赖 JSON 键序。规则=名称整体前缀 /
  切词后词首前缀 / 路径目录段前缀，多键同时命中取最长（等长按字典序）。
  `hive ⊂ archive`、`element ⊂ Elements` 这类误归只能靠前缀+最长消掉。
  匹配逻辑做成**纯函数**（`matchVendorIn`）才可单测——私有方法验不了。
- **设备列表禁伪造占位项**：空枚举就返回空，面板本就有「默认设备」+「已失效」项。
  另注意语义：输入侧**允许环回**，`isRender=true` 的端点本就该出现在输入列表里。
- **路径兜底禁写死盘符**（F1 反模式）：Program Files 系列一律由 `SystemDrive`
  派生（→ `SystemRoot` → null 不猜）。宁可少一个候选目录，不去猜别人的路径。
- **runner 平台判定顺序 ANY → WINDOWS → LINUX**（`required_platform`，2026-12-05
  实测）：冒烟同时登记在 WINDOWS 与 LINUX 会被判成 Windows 专属，在 Linux 上
  静默 SKIP，`smoke_runner_registry.py` 也查不出。跨平台冒烟必须进 `PLATFORM_ANY`。

### 环境
- 沙箱拦 git stash/npm install/rm（部分场景），bash 工具 cd 前缀可能被剥
  （用 bash -c 'cd ... && ...' 包装）；长 heredoc 可能被 shell 破坏（改 Write+拼接）。
- MSYS 路径转换会破坏 /开头的 Windows 路径参数（脚本内用原始字符串）。
- **md 大文档禁用 Edit/Write**：保存时会跑格式化器，把「引用块内含裸 `|` 的段落」
  误判成表格 → 插入伪造行 `| - | - |` / `| --- | --- |` 并重排既有表格空格，
  表现为整段"被吞"+ 上百行假删除。正解=python 脚本字节级替换
  （`git show HEAD:file` 取底稿 → 精确插入 → 写回），内容里避免裸 `|`。
  校验三件套：`git diff HEAD --numstat`（不是 `git diff --numstat`，后者比暂存区）
  + `grep -cE '^\|( *\|)+ *$'` 须为 0 + 标题集合 diff 无漂移。
- `dart.exe language-server`（VS Code LSP）不可杀；只清非 language-server 的残留。
- **WSL Debian 可做 Linux 侧验证**（2026-12-05 实测）：`wsl.exe -d Debian -- bash -lc
  "cd /mnt/d/<仓库> && …"`，内有 g++ 14.2 / Python 3.13。Git Bash 调用前设
  `MSYS_NO_PATHCONV=1`，否则 `/mnt/d/...` 被改写成 Git 安装目录下的路径。
  Linux 引擎产物在 `core/desktop/linux/out/Release/libauradsp_engine.so`。
  **WSL2 上跑 ThreadSanitizer 要 `setarch <架构> -R`**（2026-12-05 实测）：高熵 ASLR
  与 TSan 不兼容，直接跑报 `FATAL: ThreadSanitizer: unexpected memory mapping`、
  退出码 66。libtsan 已随 g++ 14 装好。`smoke_android_hal_lock_model.py` 在 Linux 上
  默认追加一轮 TSan 并自动识别重试。
- **主机编译 HAL 薄包装层**（2026-12-05）：`AuradspEngine.cpp` 只依赖标准库、
  引擎 C 头和 `<android/log.h>`，垫片日志头即可用 g++ 编译并直连引擎产物
  （MinGW 的 `-lauradsp_engine` 解析到导入库；垫片的 format 属性要写
  `gnu_printf`，`printf` 方言不认 `%zu`）。运行时把引擎目录放进 PATH。
  常驻门禁见 `test/smoke/smoke_android_hal_engine_host.py`。
- **registrar（`AidlEffectBase.cpp`）也能在主机上编译运行**（2026-12-05）：它只依赖
  AIDL 生成头、libfmq、ndk binder，三样都能用垫片头替掉——`test/smoke/
  smoke_android_hal_lock_model.py` 内嵌 23 个垫片头与驱动，真实源码一字不改，
  反向对照在运行时用 `git show 8088d9ca:…` 取修复前源码编第二份。写垫片要照真实
  源码的语义，不能凭印象：`EventFlag::wait` 一进入就清掉等待位
  （`atomic_fetch_and(~mask)`），我先按「不清位」写了一版，核对 vendored
  `EventFlag.cpp` 才改对。AOSP 框架侧的同步流程见计划 §8 T5 小节的事实 2。
- **在 Android 16 上用 root `app_process` 跑探针**（2026-12-06 实测）：正确形式是
  `CLASSPATH=<dex> app_process /system/bin <Class> <args>`（dex 用 d8 `--min-api 26` 生成）；
  写成 `app_process -cp …` 会在 `AndroidRuntime::startReg` 的 `FindClass` 待处理异常处
  abort（tombstone 里是 `ClassNotFoundException: <Class>`，别误判成 SELinux/ART 限制）。
  探针可反射 hidden `AudioEffect(UUID,UUID,priority,session)`：对同一 type/impl/session
  建**第二个句柄**会共享同一效果模块，`setEnabled(false)` 能让框架走
  `disable→STOPPED→EFFECT_CMD_RESET`——这是真机验证「reset 后重放参数」的可复用触发法
  （HAL 侧应出现 `command: 2` 与 `reset: engine recreated, replayed N/N params`）。

- **插件扫描目录（P-042 定论）**：目录单源 = `config.pluginScanDirs`
  （path/enabled/builtin）+ `pluginScanDirsSeeded` 一次性播种平台目录
  （Win 注册表 HKCU/HKLM\SOFTWARE\VST + 标准目录 / macOS Audio/Plug-Ins /
  Linux 标准路径，仅收真实存在）；内置目录 `<配置根>/plugins` 自动建、不可移除；
  引擎 `collectSearchPathsLocked` 有显式目录时只扫传入项（空输入才默认兜底）。
  列表排序 `core/text_collation`（大小写/变音折叠 + 数字自然序 + 非拉丁码位
  稳定序，明确不做拼音）；厂商分组未知沉底。
- **深扫挂死（P-043 定论）**：进程内单项元数据查询 ≤2500ms（detached worker +
  CV，放弃线程上限 4 → 之后降级快扫）；进程外宿主 IPC 读超时（scan 8s /
  其它 60s，超时杀宿主下次自动重启）；Dart 侧 aborted 保留上次列表。
- **构建坑**：`tools/build/windows/build_windows.ps1` 第 5 步会 `Remove-Item -Recurse` 整个
  dist 目录（1588 文件）→ 被安全闸门拦；正确做法 = 先 `build_engine.sh`
  （sync_artifacts 含 dist），再 `Copy-Item runner\Release\* → dist` 增量覆盖。
  App 运行时 dist/test 副本会被锁 → 必须先关 App。

- **core/plugins 结构（2026-10-28 重构）**：插件域全部在 `lib/core/plugins/`——
  `plugin_models.dart`（纯数据）、`plugin_manager.dart`（库入口 + export models）、
  part 扩展 slots/tables/events/cache/ab、`plugin_scan_dirs.dart`、
  `text_collation.dart`。拆分范式：extension part + 类内 `_notify()` 代理；
  extension 内类静态成员须 `PluginManager.xxx` 限定，实例字段留类体。

- **列表滚轮隔离（2026-10-28 定论）**：列表 `physics: NeverScrollableScrollPhysics`
  + `AuraWheelScrollScope(controller)`（ui/wheel_scroll.dart）；可滚动才注册
  PointerSignalResolver（首注册者胜）、不可滚动放行页面。直接给 ListView
  默认 physics 会让它的 Scrollable 先吃掉滚轮（短列表也挡住页面）。

- **滚轮隔离与滚动条（2026-10-28 修正定论）**：不要用 NeverScrollableScrollPhysics
  做滚轮隔离——Scrollbar 拖拽同样受 physics.shouldAcceptUserOffset 门控
  （scrollbar.dart handleThumbPressUpdate），会连带拖不动。正解 = 自定义
  ScrollPhysics，`shouldAcceptUserOffset => maxScrollExtent>minScrollExtent`
  （ui/wheel_scroll.dart AuraListScrollPhysics）。
- **扫描目录空表契约**：UI 恒发 dirs；空表 → isolate 发 ';' 显式空哨兵，
  引擎按 ';' 拆零路径、不回落默认目录（'' 仍保留给旧脚本兼容）。

## 10-31 未决任务复核（2026-10-31）

- **未决任务三分类台账（2026-10-31 定案）**：在册遗留一律按「已闭环 / 仍在册 / 待裁定」维护。
  台账落点 `docs/30-审查/未决任务复核-2026-10-31.md`，真相源入口 `docs/00-总览/项目架构与开发规范.md` §9。
  复核纪律=**逐项回代码/产物/分支取证，不采信历史文档口径**；凡称「已闭环」须给出可复核取证位置
  （文件行号 / 产物时间戳 / 测试名）。当前状态：销账 8 项、仍在册 5 项、待裁定 3 项。
- **已销账（勿再当未完成）**：① 32 位插件挂载——PE 头判定 → `isCompatible=false` → 三道拦截
  （列表灰显角标 / Dart `loadPlugin` / 引擎侧拒绝）+ 三语文案 + `plugin_manager_test.dart` D2 两例
  + `smoke_plugin_arch_detect.py`；② dist zip 重打包（`dist/AuraDSP-Windows-x64.zip`
  136,050,921 B @ 2026-10-31 12:10:09）；③ P-045 / P-046 内存专项（`eb95d8f` / `b5d0b41`）。
- **~~仍在册高危（本仓唯一一组）~~ → 已销账（2026-10-31 晚 P0 双池专项）**：L-01 / L-02 / L-03
  三项高危并发已闭环，通用契约落 **ADR-011**（`docs/adr/ADR-011-no-shared-mutable-dsp-state.md`）：
  **控制线程与 RT 线程不得共享可变 DSP 状态**，三选一——影子槽 + 原子发布 / 请求位 + RT 消费 /
  同持 `jdsp_lock`。落地：eq 与 arbmag 两池改 **2 bank（活动槽 + 影子槽）**，控制侧只在影子
  bank 重建 IR 后原子发布 `active`，RT 在 `process_multichannel_chain` 入口取一次快照；
  `loaded` 下沉到 bank 内（不再是跨线程裸 `int`）；在途守卫与 comp B1-c 同式
  （`in_flight==0` 或 `proc_count>=retired_at`），有界等待 500ms 墙钟，仍不可用则放弃本次重载。
  L-03 主 conv 走 `kAuraStages` 的 `arbmag` stage `lock 0→1` + 控制侧同持 `jdsp_lock`；
  L-02 拆为 `reset_channel_state`（控制侧置 `reset_req`）+ `reset_channel_state_rt`（RT 消费）。
  登记 PATCHES.md **P-047 / P-048**；门禁 `test/smoke/smoke_pool_race.py`（已挂 runner.py，
  四阶段）；反向验证脚本化可复现：`python tools/probe/prefix_toggle.py revert|restore`
  ——**该脚本已于 2026-12-09 随 `c8be7a45` 删除且无替代品**，此步现不可直接执行（登记本身有效）。
  **教训：池的 `LoadImpulseResponse` 首步即 `Free` ⇒ 与 RT 的 `Process` 并发是 UAF（崩溃级），
  不是听感问题；「原位刷新」是撕裂级；两者都无锁。**
- **L-04 收窄**：淡出机制**早就存在**（`engine/dsp/dsp_mc_reverb.cpp:110-112` 置 request 位、
  `:214-218` RT 侧消费 → 5ms 淡出 → `mc_clear_state` → 重新起尾），真实缺口只是
  「参数/预设切换路径未触发该请求位」。改法应为「淡出后清」而非「直接清」，
  比 10-31 复核时记录的估计便宜得多；仍需 5.1 实机试听确认爆音条件。
- **E1 编号归属存疑**：` _onMessage` 全仓唯一实现在 **Dart 侧**
  `app/auradsp_app/lib/core/state/state_events.dart:16`（isolate 事件路由全量 case 分发），
  却在 10-28 记忆中挂在「Windows 引擎/桥」条目组之下（该组其余条目均为 C++ 侧）。
  **立项前先确认 E1 的原始定义**，避免拆错对象。
- **VST2 / AU / LV2**（**VST2 已于 2026-11-03 落地，见「VST2 支持」节**）：引擎侧只有 `engine/plugins/formats/{clap,vst3}`，无驱动；Dart 侧
  `PluginFormat` 枚举已含三种，但注释明确其定位是「引擎产出这些格式时角标/筛选即刻可用」的预留，
  **不是挂载支持**。补驱动前需先做授权与 ABI 取舍（VST2 需 `fst` 头 / AU 仅 macOS / LV2 与 CLAP 有 ABI 冲突面）。
- **VB 总线掩码裁剪引擎（内存后续项，~180MB）**：`VmBridge.cpp:605 RebuildEngines(groups, sr)`
  按 VM 版型应建数建引擎（上限 `PumpCtx::kMaxGroups`），**不看 `busMask`**；`vb_set_bus_mask` 只让
  未启用总线直通，不减少引擎实例数。旧记忆写「固定建 8 个引擎」不准确，实为「按版型建 N 个」。

### 文档口径纪律（2026-10-31 补充）
- **`assets/` 跟踪实况（2026-10-31 夜已闭环，旧口径「2214 个 / 73MB」「2443 个仍在跟踪」均已作废）**：
  重写前曾跟踪 **2443 个** `.irs`/`.vdc` = **241.6MB**（2002 `.irs` 241.2MB + 441 `.vdc` 0.4MB），
  测量命令 `git -c core.quotepath=false ls-tree -r -l HEAD -- assets`。D-2 已按 owner 裁定执行：
  `git filter-repo --force --invert-paths --path-glob 'assets/*.irs' --path-glob 'assets/*.vdc'
  --path-glob 'resource/*.irs' --path-glob 'resource/*.vdc'`（**必须带 `resource/**` 前缀**——P3b 改名
  前的旧路径也在历史里，全历史共 4428 条相关路径），随后 force-push 全部 ref。现在分支与标签
  历史中 `.irs`/`.vdc` 条目为 **0**，本地 `.git` 203.6MB → 50.6MB（`size-pack` 200.45 → 45.01 MiB），
  工作区 `assets/` 2501 文件 / 242.9MB 保持不变。**资源走 release 附件**（Release v0.5.0 挂 5 个包，
  含 `auradsp-resource-full.zip` 全量），`manifest.json` + `README.md` 仍在版本控制内作台账。
  回归门禁 `tools/gates/assets_untracked_scan.py`（索引层/树层/忽略规则/台账保留/反向自检 5 项断言）。
  **GitHub 侧未清**：隐藏命名空间 `refs/pull/*`（PR #7–#15 的头提交）仍钉着含大二进制的树，
  推送删除被拒（`deny updating a hidden ref`），故远端 `diskUsage` 不降；清理需删旧 PR 或申请
  GitHub Support purge——**未 owner 确认不得擅动**。
- **登记类数字必须标「测量日期 + 测量命令」**：文件数/体积这类统计会随资源持续补入而失真
  （本次 2214 → 2443 即为实例）。口径变更时在文档里显式标注旧值作废。
- **改 md 大文档走 python 字节级替换**，绕开 md 格式化器（它会把「引用块内含裸 `|` 的段落」误判成表格，
  插入伪造行并「吞掉」整段，表现为上百行假删除）。校验三件套：`git diff HEAD --numstat`
  + `grep -cE '^\|( *\|)+ *$'` 须为 0 + 标题集合 diff 无漂移。
- **python 字节替换脚本四个坑（2026-10-31 实测）**：① 校验了命中却忘了真正 `replace`——文件 mtime 变了
  但内容没变，极易误判为「已生效」；② 同文件多条编辑若各自基于原文快照写回会互相覆盖 → 按文件分组、
  在上一条结果上继续应用；③ 残留检查「旧串必须消失」在**新串以旧串开头**时必然误判 → 改为
  「旧串**不是**新串前缀时才要求旧串消失」；④ 多行新串须按文件实际换行风格转换（本仓 4 个目标文档均为纯 CRLF）。
- **PowerShell here-string 会破坏反斜杠与引号**：`` ` `` 是转义符（`assets/` 里的反引号被吞），
  中文在 `python -c` 传参时也被控制台编码破坏（表现为诊断脚本匹配不到目标行）。
  **正解**：诊断/替换脚本一律 Write 成 `.py` 文件再 `python file.py` 执行，不走 `-c` 与 here-string。
  与既有纪律「带反斜杠的代码一律用 Write/Edit，不用 heredoc」同源。
- **git 统计非 ASCII 路径必须关 quotepath**：`git ls-files` 默认对非 ASCII 路径加引号转义，
  `Get-Item` 收到的是带引号的转义串 → 报「路径不存在」，误判成「文件丢了」。
  正解：`git -c core.quotepath=false ls-tree -r -l HEAD -- <path>`（按大小）或 `-z`（NUL 分隔）。

### D-1 限幅器链尾语义（2026-10-31 当日裁定 · ADR-010）

- **裁定**：限幅器是内置信号链**最后一道门** —— 总输出增益 `post.gain`、逐声道 trim `post.gain.cN`、
  响度补偿全部排在限幅器之前，其后不得再有增益级。推论：限幅开启时上推 post gain 表现为 GR 上升
  而非电平上升；限幅关闭时 post gain 才是纯输出增益。
- **L-05 前提是错的（改判误报）**：10-31 全量复核记「`post_gain_process_mc` 是限幅之后（step 15）」。
  实测四路全部合规 —— 立体声/矩阵/双耳的 post gain 在 vendor `stage_output` 内（`postGain × postGainCh`，
  其后才是 vendor 限幅与链尾 wrapper 前瞻限幅）；离散多声道的 `post_gain_process_mc` 在 step 15，
  限幅器在链尾。**复核遗留项时必须先回代码逐行核对前提，不能直接采信报告描述。**
- **真问题在「契约无门禁」**：这条链序此前只写在注释里，无任何测试执行 —— 与 10-28 预设复检的
  P1「契约写在标志/注释里但无人执行」同型。裁定必须配门禁，否则下次重构照样改坏。
- **落地**：[ADR-010](../adr/ADR-010-limiter-as-final-gate.md)（含四项例外：插件 stage 4 Post-Limiter、
  `limiter.channels` 掩码、样本安全卫士 ±10 钳位、vendor 内部 0 dBFS 限幅器）+ 新门禁
  `test/smoke/smoke_limiter_final_gate.py`（四路径 × 限幅开/关反向对照，已挂 `runner.py`）
  + 引擎四处 `[ADR-010]` 注释 + `postHintGain` 三语文案（说明该参数作用于限幅器之前）。
- **反向验证范式（可复用）**：把 post gain 临时移到限幅器之后重建引擎 → 多声道路径 3 项断言精确转红
  （peak 0.796 > 门限 0.501、gr.limiter = 0、LFE trim 1.589 > 门限），而走 vendor 实现的立体声/矩阵/双耳
  **仍全绿** —— 一并证明门禁覆盖了**两套不同的 post gain 实现**，不是单点断言。

### 环境坑（2026-10-31 实踩）

- **本机 `bash` 是 WSL 不是 Git Bash**：`C:\WINDOWS\system32\bash.exe` 解析优先，Git Bash 在
  `C:\FreeRulesPrograms\BasicToolkits\Git\bin\bash.exe`。`build_engine.sh` 依赖 MSYS 专有的
  `pwd -W`，在 WSL bash 下**第 13 行即失败**（`pwd: -W: invalid option`）。
- **管道吞退出码**：构建命令被 `| tail` / `| Select-Object` 包裹时，脚本 `set -e` 保护不到外层，
  失败也显示「成功」。必须显式检查 `$LASTEXITCODE` 或直接核对 `BUILD OK` 标记 + DLL mtime。
- **产物分发可能被运行中的 App 锁住**：`sync_artifacts.ps1` 对 `app/.../runner/Release` 的副本会报
  「being used by another process」并跳过（`test/` 与 `dist/` 正常）。本轮仅注释变更故无影响；
  有行为变更时须先关 App 再重建。

### VST2 支持（2026-11-03 定稿 · ADR-013）

- **编译头唯一源**：`vendor/plugin-api/vst2/vst.h`（Xaymar 净室，BSD-3-Clause）。
  原 `vendor/plugin-api/steinberg/vst2.{h,main.h,_keytable.h}` 已删除——其注释与官方
  `aeffect.h` 逐字相同，不是净室。Steinberg 官方 2.4 归档只留在
  `source/vst2sdk/vstsdk2.4/`，严禁入 vendor / Release。
- **32 位回调 ABI 坑**：Xaymar `vst_host_callback_t` 把 `p_int2` 声明成 `int64_t`；
  32 位插件的 `VstIntPtr` 是 4 字节，宿主必须自定义 `intptr_t` 签名，否则
  `p_str` / `p_float` 整体错位 4 字节。
- **路由**：64 位 VST2 进程内；32 位强制 `plugin_host_x86` 位桥（`remoteClientFor` 已有逻辑）。
- **扫描安全铁律**：绝不在引擎进程内 `LoadLibrary` 未知厂商 VST2。实测
  `C:\Program Files\VstPlugins` 的 Blue Cat PatchWork / FabFilter 在
  `VSTPluginMain` / `effOpen` 直接 0xC0000005。64 位进程内只做 PE 快扫
  （`peHasVst2Entry` 导出表判定），真实元数据由加载路补齐；32 位深扫走
  IPC `Op::QueryMetadata`（协议 v4，复用 `RemotePluginInfo`），崩溃隔离在桥宿主；
  深扫只在进程外宿主内允许。
- **扫描枚举通用修正**：`enumerate` 对文件候选也必须走 `driver->resolveBinary`，
  否则 VST2 的 PE 导出表过滤只在目录分支生效，依赖 DLL 会混进列表。
- **编辑器**：VST2 靠 30ms `WM_TIMER` → `IPluginInstance::onEditorIdle()` →
  `effEditIdle`；容器窗固定尺寸，不做拉伸。
- **预设**：写 `AUR2`（20B 头 + chunk/参数数组），读兼容 `.fxp`（`CcnK`，偏移 20 取 chunk）。
- **探针**：`test/fixtures/vst2_gain/gain_vst2.cpp`（增益 0.5、chunk、editor）+
  `bad_vst2.cpp`（坏 magic）；CMake target `test_vst2_fixture` /
  `test_vst2_bad_fixture`，x64 → `test/vst2/x64/`，x86 → `test/vst2/x86/`，
  坏 magic → `test/vst2/bad/`；
  门禁 `smoke_plugin_vst2.py`（77 断言）+ `smoke_plugin_vst2_process.py`
  （同套断言强制进程外）。
- **进程外重载必须清共享环**（2026-11-03 实测）：同一槽第二次 load 起持续直通，
  根因是上一会话未被消费的输出块被新代理当成流水基线（`m_outSynced` 建立后
  seq 全不匹配）。`ProcessPluginProxy::load` 在拿到 ring 后把
  `inputRead=inputWrite`、`outputRead=outputWrite`。这是**所有格式**的进程外
  重载问题，不只 VST2。
- **`extractVendorFromPath` 必须跳过 `.dll/.so/.vst`**：否则 VST2 快扫在无 PE
  版本资源时会把 DLL 文件名当厂商名（`AuraTestVST2.dll`）。
- **扫描归属（2026-11-04 定论，《插件扫描归属重构与崩溃隔离》）**：
  - **快扫本地、深扫按位数进宿主**：引擎 `scan*` 全家不再整轮委托（9 处
    `if (m_remoteMode) return client->...` 已删）；`remoteScanClientFor(binaryPath)`
    按位数选宿主（32→x86 桥、64→x64、未知→nullptr），VST2 无宿主时退快扫，
    VST3/CLAP 回退引擎内深扫（`AURA_PLUGIN_DEEP_SCAN=inproc` 强制全回退）。
  - **`AURA_PLUGIN_HOST_MODE` 只管加载**：x64 客户端 `start(allowScanHost)` 支持
    「仅扫描」懒启动，`processMode()` 仍如实返回；**`setChannelHint` 的 x64 转发
    必须 gate 在 `m_remoteMode`**，否则仅扫描客户端会被加载期消息拉起（懒启动失效）。
  - **协议 v5**：`Op::QueryMetadata` 响应 = `u32 count + count × RemotePluginInfo`
    （上限 512）。宿主用 `driver->queryMetadata` 直出（VST3 一包多插件完整返回），
    不再 createInstance；失败一律 status=0，引擎回退快扫。**混版本被 Hello 拦截**
    ——改协议必须同时重建 `plugin_host_x86`（独立构建树 `build-x86`，
    `build_engine.sh` 不建它！），否则 32 位全挂（深扫回快扫 + 桥加载 rc=0）。
  - **errorMessage 只描述「不兼容」，不描述「元数据深浅」**：深扫回退的快扫条目
    保持空文案——快扫条目本可正常挂载，塞告警会污染数据（UI 只在 isUnsupported
    时展示，但数据层先错、守卫后到就是定时炸弹）。
  - **32 位标记按位桥可用性**（`PluginScanner::setArchBridgeAvailable`，manager
    构造时写入）：桥在位 → `isCompatible=true`；缺 → false + 「需要
    plugin_host_x86」。Dart `isSupported` 逻辑不变，注释已修正（桥不要求 process 模式）。
  - **快扫全格式零执行（11-04 二次修正）**：`supportsQuickMetadata` 接口已删，
    CLAP 快扫不再载入模块；快扫列表显示文件名（与 VST3/VST2 口径一致）。
  - **快扫种子不进加载路（D-8）**：`PluginMetadata::fromQuickScan` 由
    `makeQuickMeta`/`fill32BitIncompatible` 置位；三实例 load 遇快扫种子跳过
    `seedMetadataFromScan` 走纯描述符路径。否则快扫猜测值（vendor=Unknown）
    经 `fillMetadataIfEmpty` 只补空语义**压死描述符真值**（实测 KV-Element）。
    深扫种子维持 B1「种子为准」。
  - **宿主 SEH 兜底**：`queryMetadataGuarded`（POD 局部量 + `__try/__except`）调
    `__declspec(noinline) queryMetadataImpl`——MSVC 禁止在需对象展开的函数里用
    `__try`（C2712）；AV 后临时对象/模块句柄按隔离区语义泄漏不 FreeLibrary。
    POSIX 无 SEH，靠客户端超时杀宿主（`killHostOnTimeout`，10-28 已有）。
- **宿主矩阵（2026-11-03 核实，2026-11-04 扫描归属重构后更新）**：加载口径——默认
  （`AURA_PLUGIN_HOST_MODE` 未设）64 位进程内；`=process` 转 `plugin_host_x64`；32 位
  两平台永远走 `plugin_host_x86` 位桥（在位即启用，`disabled/off/none` 才关）。格式：
  Windows = VST3 / CLAP / VST2，Linux = VST3 / CLAP（VST2 驱动 `#if defined(_WIN32)` 注册）。
  扫描口径（11-04 起）——快扫本地、深扫按位数进对应宿主，**进程内/外结果一致**；
  `AURA_PLUGIN_DEEP_SCAN=inproc` 回退引擎内深扫（此时 VST2 仍只快扫，安全铁律）。
  AU 未规划，LV2 暂缓。

## projectM 可视化桥（2026-11-22 阶段状态）
- projectM 是可选能力，`AURADSP_BUILD_PROJECTM_BRIDGE` 默认关闭；无 native frame 时必须保留 `MilkdropPainter` fallback。
- 安全 PCM 只能取自本地 `Source.fill()` 原始交错双声道样本，不能从桥接 telemetry、频谱或电平反推。消息快照上限 512 stereo frames；Dart 与 native ABI 均校验通道数、偶数样本、帧上限、finite 与 [-1,1] 范围，非法整批拒绝。
- portable OpenGL `glGetString(GL_VERSION)` 只能证明当前线程存在某个 GL context，不能证明它与 Flutter/Skia 或创建时 context 相同。Native bridge 调用须保持创建线程及同一已验证 context；宿主未提供 context identity verifier 时禁止初始化，继续 fallback。
- Flutter viewport 预留可选 bridge/PCM 注入点，但应用组合根尚未注入 native bridge；widget/build/render 路径不直接调用 FFI。没有经验证的 Flutter context provider 时生产路径继续使用 MilkDrop。真实 SDK/context 下的 native 构建和运行验证仍待完成。
- **2026-11-24 更新**：PCM 来源已扩展到 ASIO Client——`ab_pcm_read` 入公共桥契约（14→15 项），ASIO 桥绑引擎 `auradsp_pcm_read` 抽处理后立体声，VM/VAIO 诚实返回 0；state 层 `pcmSource=='engine'` 不限后端接纳、`'source'` 仍只 local。projectM 随 r2 起进入发行包（`AURADSP_PROJECTM_SDK=build/projectm-sdk/windows-x64-msvc/install` 必须设置）。原生渲染的真实 Flutter context 仍由业主真机复测确认。详见 `.ai/memory/2026-11-24.md`。

## ASIO 声道契约（2026-11-24 闭环，勿回退）
- **流宽 ≠ 引擎宽**：驱动不得把引擎 `channels.count` 钉成 DAW 协商流宽。App 经参数块下发用户档位，驱动按 `m_engineCh`/`m_channelMode` 影子在泵内适配：离散用 `chmap_gather_discrete`/`scatter_discrete`，矩阵收窄/扩张用 `chmap_fold`。遥测逐声道峰值须经 `chmap_stream_pos` 按引擎声道序上报，UI 的 N 槽标签才与数据一一对应——4.0 的 BL/BR 在 8 宽流里位于第 7/8 位，直接裁前 N 位会把 C/LFE 当 BL/BR。
- **参数块是奇偶 seqlock**：`AsioDriverParamsBlock` v2 的 `writeSeq` 奇=写入中、偶=稳定；写者置奇→写载荷→置偶，读者必须偶数且前后两次相同。版本全等校验隔离旧块。与 APO 同口径，勿退回「写毕递增 seq + 稳定性复核」的弱版本。
- **逐声道峰值 vs 折叠单值**：主页 2.0 两柱取 `chLevels[0]/[1]`（v3 遥测），不能用折叠单值 `peakOut`——矩阵 2.0 下 L/R 物理独立，单值会恒同亮。v2 旧块才回落单值。
- **端点热切换**：参数块 `reserved1[0]` 作 endpointSeq，App 切端点递增、驱动泵块边界 Close/Open 汇并刷新遥测，免重开 DAW。
- **set_channels_count 幂等**：仅宽度真变化时 `reset_channel_state`；参数块每轮重放整镜像，无条件重置会周期性清零全模块状态（爆音）。

## Android Root HAL 多声道/多采样率（2026-12-06 范式，勿回退）

- **open fail-open 契约**：硬拒仅三项——非 float32、帧数 ≤0 或 >16384、输入输出异宽（两条 FMQ 元素数不同，直通破坏 consumed/produced 记账）；1/3/5/7ch（同宽）、率越界、引擎拒绝一律 PASS_THROUGH 会话（open 成功、MQ 照建、整块原样回写）。`frameCount<=0` 硬拒依据：AOSP `EffectContext::updateIOFrameSize` 对 frameCount 不做校验，0 容量 MQ 属框架异常。
- **`session.state` ABI（跨进程，40 字节小端，勿改）**：`state(0)/reason(4)/rate(8)/channels(12)/mode(16)/pinnedGeneration(24)/clampedParamCount(32)/replayFailed(36)`；state=processing0/pass_through1/degraded2/rebuilding3。两侧 `static_assert` 尺寸 40 与偏移 24 钉死。
- **换率（P2）**：`setParameter(common)` 率变化 → 原子旁通 + 重建线程（等一个块 → 持块锁 → **先建新句柄重放影子再销毁旧句柄**），失败保持旁通 + 60s 退避；绝不回旧率引擎。依据：AOSP android16-release 中线程采样率不可变（`Threads.cpp:3202`）、track 率不一致走重采样（:2650-2691）、每次 `openOutput_l` 新建线程（`AudioFlinger.cpp:3063-3138`）——同会话换率在框架层不存在，此路径是防御性的。
- **多声道真正前置**：HAL 接受 6/8ch 之外，还须挂到正确输出——session 0 的 io 由 `getOutputForEffect()` 决定（主输出）；HDMI/USB 阶段应走设备级效果（`AUDIO_SESSION_DEVICE` → `DeviceEffectManager`）或按 io 重新 attach。
- **Enforcing tmpfs（D2 实测，P0 级）**：`mount -t tmpfs -o context=vendor_file` 会让 HAL 对 soundfx **所有**库 `fstatfs` EACCES（连高通原厂库一起），工厂 10→3。修复：默认 tmpfs 挂载 + 拷完逐文件/目录 `chcon u:object_r:vendor_file:s0`，`sepolicy.rule` 加 `allow hal_audio_default tmpfs filesystem getattr`。D2 已不是 Permissive，任何模块脚本改动必须在 Enforcing 下验证。
- **模块覆盖安装顺序**：卸载 → 重启回 stock → 安装 → 重启（`ksud module install` 要求包内含 stock 快照）。设备侧操作一律走 `installer/android/deploy.py`（`--status/--install-app/--flash-module/--uninstall-module/--reboot/--unlock`），命令速查见 `docs/20-执行/Android构建部署速查-2026-12-06.md`。
- **解锁**：`isKeyguardShowing=true` 是"能不能 am start"的权威——FBE 息屏只重锁 Keyguard，用户态可仍 `RUNNING_UNLOCKED`。图案注入在 D2（ColorOS）未生效（事件未达图案盘），指纹无法注入；换数字 PIN 可验证注入链路。凭据只走 `AURADSP_UNLOCK_*` 环境变量/仓库外文件，图案序列不入库。
- **真机音频路径**：`test/data/` 有 5.1/7.1/96k/冒烟源（清单见速查 §10）；本机无 6/8ch 物理出口与 96k mixer，6/8ch 与 AC-05/AC-07 靠主机夹具 + 引擎直喂。

## 审查条目的完成标注（2026-12-13 owner 裁定，勿漏）

- **规则**：审查文档里的问题条目，修好之后必须在**该条标题正下方**紧贴补
  `**【YYYY-MM-DD 已修复】** <怎么修的> <提交号> <验证>`；复核时发现某条早已
  完成却没标注，补 `**【YYYY-MM-DD 复核已完成】** <依据>`，日期写复核当天。
  原文一字不动；这是追加完成事实，**与「不修改历史」不冲突**（owner 明确）。
  细则见 `AGENT.md` §3.10。
- **为什么**：12-12 的审查登记里 WIN-07 / TST1-16 当天就修了（`8ea2a75a` /
  `2356675a`），TLS-108 / WIN-03 / PLG-04 / INS-24 也是（`477cc39c` /
  `381e6492` / `b7d11ed3` / `73eee09b`），登记册却没回标。次日的多个代理据此
  把它们当成仍开放的高危重新盘点，计数口径全部对不上。只改汇总数字、不在
  原条目处标注，下一轮读登记册的人照样会被误导。
- **怎么落盘**：标题行不要手抄——中文终端输出是乱码，照着抄必错（2026-12-13
  实测 6 条里 5 条抄错，靠写盘前的「恰好一次」校验拦住）。按行首 `### <编号> `
  锚定、程序读出整行再插入，全部校验通过才写盘；标注幂等（已有「已完成」
  标注的条目跳过）。
- **写标注前先核验**：`git log -1 <提交号>` 确认提交存在且主题行对得上；
  对不上就写「待核验」，不写「已完成」。

## 待开工债清理批（2026-12-13，多条勿回退）

- **桥字符串参数：`bytes==0` 是显式清除**（APP1-68）：`ab_set_param_str(id, utf8, bytes)`
  只拒 `bytes<0` 与空指针；空串透传给引擎去清 IR / DDC / ARBMAG。VB 的字符串
  镜像必须同样记录清除，否则一次 CHANGE 重建后旧 IR 会复活。isolate 派发点的
  回执判读走 `bridgeSetParamStrOk`（VB 回存活引擎数，>0 为成功；ASIO/VAIO 回
  状态码，0 为成功），不要拿同一种比较去套三座桥。
- **ASIO 总闸与手动声道数走原子 setter**（APP2-90）：UI 一律调
  `setAsioChainEnabled(bool)` / `setManualChannelsCount(int)`，不要分别翻
  `pipelineInputEnabled` / `pipelineOutputEnabled`，也不要先置档位再设数值——
  分两步落会让引擎收到中间态（实测点 7.1 时引擎实收 `[2, 8]`）。
- **audioMode 散点只进 ModeCaps**：判定某个模式的能力用
  `AudioModes.capsFor(mode)`（pluginProcessing / routeSelector / fileEffects /
  mcScript），不要再手写 `audioMode == '…'` 字面量比较。
  `test/mode_caps_ratchet_test.dart` 是只减不增的棘轮：新增散点必须迁走，或进
  带理由的残留白名单。
- **桌面像素基线**（P4-b）：`test/desktop_golden_baseline_test.dart` 钉住
  1200×900 五页。动过桌面布局后必跑；再生（`--update-goldens`）之后**逐张
  目检**再提交 PNG。CI J6/J6b 已设 `AURA_GOLDEN_ENFORCE=1` 强制比对
  （2026-12-25 A4/M-13）；未设该变量的 CI 仍跳过。基线以开发机 + Flutter
  3.50.3 为准，升级后须重生成。细则见 `.ai/rules/ui_design_spec.md` §7 与
  窄屏立项 §9.3 补记。
- **龙卷风黄金图**：`tornado_style_regression_test.dart` 的 `tornado_fixed_time` 是
  固定时刻（0.75s 起 30fps 走 91 帧）的 480×320 精确像素比对，2026-12-13 再生恢复
  （此前因 APP2-102 色相取模后基线过期被单用例 skip）。动过 `style_tornado.dart`
  的渲染路径后必跑。再生前先看新旧差异图并确认变化可解释——这次是用「亮度图
  相关 0.995、背景逐像素不变、色带沿高度绕环 0.36 → 0.74 圈」证明是配色变化
  而非渲染损坏；只看「测试绿了」不算目检。
- **PE 纪律门禁覆盖三个二进制**：`smoke_apo_engine_binary.py` 审 engine、
  AuraApo.dll 与 control——x64、导出齐全、无动态 CRT、导入表走白名单 ∪
  `api-ms-win-*` / `ext-ms-*`、Load Config + GuardFlags 0x100 + CF 数 >0。
  新增 Win32 导入先改 `ALLOWED_IMPORTS`；CI J5b 在 J5 的构建产物上跑。
- **legacy 数值库的 OOM 加固是专项，别当小修接**：FilterDesign 四个文件 83 个
  函数、96 处分配，接口全是不回状态的 `void`；现有守卫冒烟都是「非法输入
  拒绝」路径，没有分配失败注入手段，逐处加判空也无法用执行验证。前置条件是
  先给数值库建一个测试期分配器接缝，再定「返回 int」的统一约定，逐算法改。
  登记在 `engine/legacy/PATCHES.md`「已知残余」。
- **float→int32 越界转换是未定义行为，不是「实现定义」**（P-086 教训）：
  `(int32_t)(x * 32767)` 在 `x >= 65536` 时越界；x86 实测得 INT_MIN，ARM64 按
  指令语义饱和——同一输入两平台结果不同。量化前先按下游有效范围钳位。
  残留清单原先把它写成「实现定义的整数转换…非内存安全问题」，低估了：
  Windows 上 STFT 往返输出会直接塌成 0（旧 DLL 实测）。
- **测试里的临时文件用专属子目录，不用时间戳拼名**：`DateTime.now().microsecondsSinceEpoch` 在 CI 虚拟机上会重号（时钟刻度粗），同一用例连写两份就互相覆盖——`preset_files_test` 在 J6b 两次偶发「4.5 应被拒却导入成功」，实为拿到了后写的 4.0 那份。一律 `Directory.systemTemp.createTempSync(...)`，唯一性交给操作系统。
- **新增 Dart 用例要按 J6（Linux）想一遍前置条件**：本机全绿不等于 J6 绿。前置落在设备事实 / 平台分支上的（声道能力、端点、驱动、sink），要么在用例里把两平台的输入都补齐，要么显式 `skip` 并写原因。声道能力两平台来源不同：Windows 的 vaio 链端点未知回落 8；Linux 只有**显式选定**的实体 sink 提供能力，跟随默认恒 null。
- **本机复现只在 Linux 才走到的分支**：把产品代码里的 `PlatformProfile.isLinux` 判断临时改成 `true` 跑一遍，跑完还原；配套的纯函数（如 `linuxOutputCapabilityCh`）与平台无关，可直接在用例里断言。全量门禁运行期间要单跑文件，用隔离 worktree（`git worktree add --detach .tmp/<新名> HEAD` 后 `git diff HEAD` 套上去），同目录并发会抢 `build/unit_test_assets`。
- **D4-b 冒烟钉的是精确清单**：改过 catch 出口必跑 `smoke_d4b_swallow.py` 并同步清单（C 类数、限流出口数、tag 集合）。`87ed4b7f` 之后的口径：C 类 3、限流出口 14、tag 多一个 `vaio-sync`（泵循环里的捕获端点格式跟随）。泵循环内的 catch 即使已经 `swallow(` 留痕也算违规（R2），必须 `swallowThrottled(`。
- **gmem 区按「编译过的 VM」占，不按「用到 gmem 的脚本」占**：P-075 在编译开头无条件分配，不碰 gmem 的脚本也各占一个区。Windows 区表上限 64；每台引擎立体声、多声道各最多 2 个区（编译只在两个非活动槽之间轮换）。16 台双脚本引擎、或 64 台只载一次脚本的引擎即满，`smoke_gmem_region_table.py` 实测钉死。App 的 VB 回调模式一个进程 9 台引擎 × 4 区 = 36，未触顶；audiodg 内引擎数随装了 APO 的端点数，仓内没有常量上界。
- **gmem 区拿不到时 `x[y]` 曾是空基址寻址（宿主进程访问违例），不是编译错误**：P-088 在 `nseel_createMemoryAccess` 补了检查。只读代码推「失败表现」不可靠，耗尽类路径必须真跑到上限去测。表满后的报文由 P-087 在原错误码后追加确切原因——不能替换原错误码：编译开头那次分配是无条件的，表满时连语法错误的脚本也会在窗口内失败一次，替换会把真正的语法错误盖掉。
- **改 `engine/engine_param_table.h` 的任何字节都要重跑 `python tools/gen/gen_apo_param_layout.py`**：生成头记着源码哈希，否则 `smoke_apo_param_layout` 报漂移；`ApoParamIndex.h` 与 `apo_param_index.dart` 要随引擎改动一起提交。
- **校准换算器现在对 48k 也回读并登记偏差**（TLS-149）：`conversion_report.csv` 多了 `rms_48k_db` / `data_rms_48k_db` / `data_max_48k_db` 三列，由 `rate_deviation_stats` 产出。数据区随采样率变——源数据高于 21.6 kHz 的部分只进 48k 列，与 44.1k 列比较时要注意。库内 8 条曲线 48k 数据区 RMS 0.06–0.38 dB（稀疏的 StudioSixDigital 约 2.5 dB，两采样率都差）。
- **守护进程的 Java 源改了必须重建 dex**：`python tools/run.py build-watch-dex`（`--check` 看新鲜度）。入库 dex 曾自 12-07 起就是旧的，`e3a9293e` 的 AND-21 / AND-22 守护进程侧修复一直没发出去；`smoke_android_daemon_peer_auth.py` 现在拿源码日志串做新鲜度代理。
- **冒烟规则会随合法重构过时，别把规则过时当产品回归**（2026-12-14 查清）：本机那 5 件红全部在测试侧——`smoke_d2_rt_drain` 规则钉死 `void FreeTestFile()`（WIN-03 起返回 bool）、`smoke_dll_dirs` 规则钉死 `unload()` 里逐字调回收（PLG-11 起挪进每实例 helper）、`smoke_win32_plugin_host` 现场编译漏 `/utf-8`（CP936 把下一行吞进注释）、`smoke_three_key_plugins` / `smoke_plugin_bus` 的断言超出夹具契约（快扫条目不填 id、第三方插件默认不直通）。修的是冒烟；引擎/桥侧保证（`inRms`、`processCalls`、旁路就绪）已补成硬断言。
- **WSL 里取退出码要写脚本文件**：`wsl -- bash -lc '…$?…'` 的 `$?` 会被外层 shell 提前展开成 0。写成 `.sh` 后 `MSYS_NO_PATHCONV=1 wsl -d Debian -- bash -l /mnt/d/.../x.sh`（`-l` 让登录配置里的 cmake 进 PATH；`MSYS_NO_PATHCONV` 防止 Git Bash 改写 `/mnt/d` 参数）。
- **`.vdc` 不在 git 里**（`.gitignore` 忽略 `/assets/**/*.vdc`）：改 VDC 资产必须同步 `assets/manifest.json` 的 `hash_md5` / `size_bytes`（`build_packages.py` 入包前逐文件核对，不一致直接拒绝出包）；没有 git 历史可回退，旧版本只在 `Downloads\assets.zip` 与 `校准\Output`。
- **cal2vdc 现在每个采样率各自拟合**（TLS-149 方案 B，2026-12-14）：`SR_44100` 与 `SR_48000` 段互不相同；48k 段也是引擎对 96k / 192k 等非 44.1k 家族采样率的重采样来源（`vdc.c:430-449`）。报告列 `rms_48k_db` 等只登记、不拦截。
- **变异校验脚本还原要按文件只取一次原件**：同一文件多处替换时若按单处替换取「原件」，第二次会把第一次替换后的内容记成原件——还原后文件停在半改状态（2026-12-13 实测把 `serializeAsioParamPayload` 还原成`graph.order` 缺失）。
- **直接 `flutter test` 全量会跑 QUARANTINED 的 `recorded_2026_12_07_test.dart`（恒红）**：官方 Dart 门禁是 `tools/gates/run_dart_tests.py`（逐文件串行、隔离该文件、失败单文件重试两次）。录制基线是 Windows 真机几何与 flutter_test 渲染不等价，不是回归。`my_scenario_test.dart` 已于 2026-12-25 重录（17 步）并移出隔离，直接运行通过；生成式回放必须用 `buildAuraTheme(AuraThemeId.auraDark)`（`ThemeData.dark()` 滑块高 48 vs 应用 44，3 个滑块把下方卡片推低 12px），并按录制 OS 设 `targetPlatform`、按 `env.locale` 设 `locale`。
- **Flutter 3.50 把 Material 拆到 pub 包**（A5，2026-12-14）：新 Dart 文件一律 `import 'package:material_ui/material_ui.dart';`——`package:flutter/material.dart` 已弃用，`flutter analyze` 会红；生成器模板（uitest / theme）也要同步，否则「生成样例再 analyze」的门禁会红。
- **A5 后的钉版口径**：Flutter 3.50.3 / Dart 3.14.3 / nativeapi 0.6.3；CI 五处钉版（ci.yml 的 J6/J6b/J8/J9 + windows-installer.yml）与 `toolchain.local.json` 的 flutter+dart 同切；Android 最低 AGP **9.1.1**（Gradle wrapper 9.3.1）。
- **环境信息单一真相源（ENVCFG-1，2026-12-12 落地）**：仓库根 `toolchain.json`（模板，入库）+ `toolchain.local.json`（本机覆盖，`.gitignore` 忽略）**深合并**；统一读取器 `tools/lib/toolchain.py`，构建接缝 `tools/build/toolchain.ps1`，自检 `python tools/run.py check-toolchain --probe`（带 `[local]` 来源标记、缺工具 WARN 不阻断）。解析优先级＝显式路径 → `search_dirs` → PATH。**换机器只改 local，不改模板**。
- **tools/ 目录已于 2026-12-12 重排**：`tools/bin/` 拆为 `gates/`（门禁）/ `build/`（构建发布）/ `gen/`（生成器）/ `lib/`（库）/ `probes/` / `tests/` / `recovery/`，**兼容层同日清除**（`bb80ed4f`）——清除时只改了代码引用，**文档侧引用成片失效**（AGENT.md 7 处 + MEMORY.md 4 处，含 §3.3 铁律里的命令），2026-12-21 已手工改正。**教训：搬脚本后必须同步活文档**——`check_doc_links` 只查 markdown 相对链接，查不出行内代码里的路径，靠它防不住。
- **两条路径门禁已立（ENVCFG-1 剩余缺口①②，2026-12-21）**：`tools/gates/doc_path_scan.py`（登记名 `doc-paths`）查活文档里的脚本路径是否还能定位；`tools/gates/hardcoded_path_scan.py`（登记名 `hardcoded-paths`）查代码/脚本里有没有写死工具链或仓库绝对路径。两者都进 `gate all` 与 CI 的 J1 静态门禁，单测 `tools/tests/test_path_gates.py`（25 例，含变异反向验证）。立门禁当场查出并修掉 **7 处文档漂移 + 21 处写死路径**（Windows Kits 族、作者机的 gcc / 脉冲库 / 仓库路径、三个 .bat 的写死仓库根与 Python 路径）。**教训补强**：行内代码与正文散文里的路径只有 `doc-paths` 能查；工具路径只能经 `toolchain.json`（`tools.gcc` / `vars.impulse_root` / `android.ndk_root` / `sdk.windows_sdk_root`），CI 无本机覆盖时靠静态标记表兜底。
- **`smoke_vm_parallel` 的 geometry 前置对负载敏感**（要求 worker 在 2 ms fan-in 窗口内认领 g7）：单跑常过、全量套件内可偶发红。已改为整只 exe 最多重试 3 次，只在前置未满足时重跑（retention 断言不放宽）。
- **Dart 门禁在 3.50 下的异常类型口径**：`ChangeNotifier`/`ValueNotifier` dispose 后抛 `StateError`（3.47 及以前是 AssertionError）；断言「用已释放对象必抛」时按新类型写。
- **window_manager 0.7.2 走 nativeapi 窗口核（2026-12-14 迁移）**：`WindowManager.instance.getCurrent()` 是平台「当前（焦点）窗口」，启动瞬间失焦或隐藏到托盘后可解析为 null——主窗口要解析一次并缓存（`getAll()` 兜底）；关窗拦截 = 监听 `WindowCloseRequestedEvent` 后 `event.request.cancel()`（不是 setPreventClose）；托盘退出用 `Application.instance.quit(0)`（`window.close()` 会走关窗请求被拦截）；0.7 无每平台插件（生成注册表里无条目）；向导没有 `waitUntilReadyToShow`，启动先 hide、首帧后 show+focus。
- **歌词行指针的单调时钟不能被「冻结的 SMTC 快照」拨回**（2026-12-14 owner 实测「定在第一行、手动滚来跳去」）：部分播放器 `Position` 恒为 0（与上一帧完全相同）；旧实现只比「快照 vs 单调时钟」，每 3s 把时钟拨回 0 → 行指针永远到不了第二行。`MediaSyncService.resolveSnapshotAnchor` 现在只在「前跳 >400ms」或「快照之间真实后退 >500ms（回拖/单曲循环）」时重锚，与上一帧完全相同的快照判未刷新、一律保持时钟；手动滚动后 900ms 归位只在当前行离开可视区时才动作，拖拽中绝不插动画。
- **E13/L-19 教训：milkdrop 负缓存要带目录哑印**（2026-12-21）：`_findUniqueCurrentMigration`/stem 兜底缓存 null 结果后，测试「空目录先解析 → 落盘新文件 → 再解析」会命中旧 null（`milkdrop_builtins_test` 红）；改为缓存条目附带根目录 mtime 微秒戳，mtime 变化即重查（`_cachedLookup`）。
- **同根路由两个 PopScope 会一起收到 didPop=false**（2026-12-21）：Flutter 的 `_popEntries` 按注册顺序（祖先先）全部回调——壳与可视化页各自「逐级回退」会同时动作；页面须把「仍有内层可退」用 ValueNotifier 暴露给壳，壳只在 false 时接管（`AppModel.visualizerInnerBack`）。
- **l10n 文案棘轮**（2026-12-21）：清掉 features 里的硬编码中文后必须跑 `python tools/gen/l10n_cjk_scan.py --baseline`下调 `test/l10n_cjk_baseline.txt`，否则 `l10n_cjk_guard_test` 报「基线已过期」。
- **Flutter widget 测菜单/把手下滑**：`showModalBottomSheet` 默认 `enableDrag: true` 时下滑由 BottomSheet 直接 pop，绕过 PopScope 的丢弃确认——需要确认的模态要 `enableDrag: false` 并在页面内做可见关闭入口。
- **引擎测试门不要无界自旋**（2026-12-21，L-5）：`while (volatile gate)` 在 RT 线程里一旦门未清就永久停摆；有界自旋（`1<<25` 次 `_mm_pause` ≈1.7s）+ 超时清门自愈 + 初始化复位全局门。
- **`param_contract_test` 静态解析按 `static final x = ParamSpec<T>(` 匹配**（2026-12-24）：循环生成的 spec 列表会漏检 Part B/D/F，并让 Part E 差集断言红。新增隐藏 spec 要逐条显式声明，再在列表里引用；新增隐藏 spec 后必须重生成 `defaults.json` 与出厂预设（`flutter test test/zz_gen_factory_presets.dart`）。
- **改 `engine_internal.h` 行数/内容后要重跑 `python tools/gen/gen_param_contract.py`**（2026-12-24，F-14 改签名触发）：fixture 带源码行数与哈希哨兵，不重生 `param_contract_test` Part D 直接红。
- **smoke 里测正弦 RMS 的测量窗要取整数周期或高频**（2026-12-24）：4 块 × 512 样本对 30Hz 只有 1.28 周期，RMS 偏差可达 ~7%；通带声道用 1kHz（42.67 周期）或取整数周期，阻带声道才用 30Hz。
- **WASAPI 泵诊断埋点口径（批 I，2026-12-24）**：只测量不修复。`WasapiPumpStats` 记录欠载（有音源且已写入后 padding==0）、饿死（写入间隔 > 缓冲时长）、泵迟到（轮询间隔 > 15ms）、间隔分布与缓冲水位；每 10s 落 `wasapi-perf:` dbgLog（iso 日志）并经 `wasapiPerf` → `DebugTrace.wasapiStats` → `perf/wasapi.stats`，`ui_perf_report.py` 有「WASAPI 泵诊断」段。新增 perf action 要同步 `smoke_ui_perf_report.py` 的 `ACTION_*` 精确集合、`EMITTERS` 与自检 needles。
- **G2 真机 3A 测量口径（2026-12-25）**：`wasapi.stats` 是会话累计值；启动无音源空转（20ms 轮询 > 15ms stall 阈值）会先攒下大量 `stalls`，测试音起播也可能有 1 次瞬态。3A 必须按「测试音稳定后 → 编译窗口结束」的活动窗口增量判定，不能直接拿 `wasapi.latest` 原始累计值。2026-12-25 实测：baseline 稳定段 `0/0/704`（702 启动空转 + 2 活动）、p99 8.03ms；stress heavy 200,091B 编译 11.912s、编译窗口内拖 slider1，增量 `0/0/0`、p99 7.73ms、writeGap max 19.52ms ≤ bufferMs 40ms，3A 通过。另一次 heavy 应用后继续拖到编译结束后的 128ms 停顿不在编译窗口内（疑似 liveprog 响应探针 `Isolate.run` 二次编译收尾）。
- **本机 Python 文本模式写文件会落 CRLF**（2026-12-24）：仓库 `.gitattributes` 统一 LF，脚本改完用 `git ls-files --eol -m` 查 `w/crlf` 并归一化，避免提交噪声。
- **2026-12-26 构建/打包脚本归位与三端命令统一**：直接构建/打包脚本迁入 `installer/`（`build_watch_dex.py` → `installer/build/android/`，`build_packages.py` → `installer/build/resources/`，旧 `tools/` 路径保留薄壳转发）；三端统一为 `build --platform <p>` / `pack --platform <p>`（`build-<p>` / `pack-<p>` 为等价别名），一键构建并打包用 `pack --platform <p> --build`；Android HAL 由构建层自动构建，`aidl-gen` 缺失时自动用 SDK build-tools 的 `aidl` 生成；构建层按 README 宿主限制校验（Windows 仅 Windows、Linux 仅 Linux、Android Windows/Linux）。
- **脚本页编译状态只认本次请求的回执（2026-12-27，勿回退）**：编译完成与否由带 `reqSeq` 的 `paramResult` 回执经 `LiveprogCompileTracker`（`app/auradsp_app/lib/core/liveprog/compile_tracker.dart`）认领，不得再拿全局 `lpStatus`（新代码还在 worker 里时它回报的是上一份代码的状态）或定时器兜底推断。回执拿不到（30 秒看门狗到期、音频 isolate 重启）必须 `markLost` 记「未载入」（`lpCompileTimeout`／`lpCompileInterrupted`），**不能留 null**——null 会让页面退回看全局状态而显示成功。两个配套坑：`isoReady` 只动确有在途的追踪器（空闲时 `markLost` 会把「从未编译」写成「编译失败」，启动即红）；`isoReady` 分支末尾没有统一 `_notifyUi()`，判丢失后必须显式通知，否则胶囊停在「编译中」。成功胶囊不再显示编译耗时。
- **新增或改动基础控件必须同步 `test/smoke/smoke_ui_trace_contract.py` 的计数**（2026-12-27）：它钉死 `lib/ui/chrome.dart` 里 `baseControlHit(`／`baseControlTraceId(`／`DebugTrace.instance.tap(` 的个数（现为 5／5／4，含 `AuraMenuDropdown`）。`3d479336` 加控件没改它，J3 与本机冒烟自那时起一直红；「Windows 全量包校验」不含冒烟与 CI，**改基础控件后要单跑这条冒烟**。
- **`ResourceLibrary.scan` 必须排序**（2026-12-27）：`listSync` 的目录枚举顺序是平台事实（NTFS 按名、ext4 哈希序）；不排序时 Windows 上看着有序、Linux 上资源库条目乱序，J6 `resource_library_dialog_test` 因此必红。测试与产品都不得默认文件系统枚举顺序。
- **大脚本编辑器（2026-12-27）**：TextSpan 一变整段重排（200 KB 单行脚本每敲一键约 1.2 s）——查找高亮改走绘制层（`app/auradsp_app/lib/features/liveprog/editor_search_overlay.dart`），不进 Span；行号几何取自真实段落（`getLocalRectForCaret`）并以 `!debugNeedsLayout` 把门，行号用 `ValueNotifier` 单独刷新，**不可在 post-frame 整页 setState**（与 layout 互相触发成无限重建）；高亮按加权预算三档（字体效果 run 记 4、纯颜色记 1，预算 240–4200 token）；字号连击 280 ms 窗口合并、停稳 120 ms 后一次应用。残余：单行超长脚本首帧与缩放约 0.9 s 是 TextField 对单行断行的固有成本，根治需分段段落编辑器架构。
- **测试临时文件用 `Directory.systemTemp.createTempSync` 一次性目录**（2026-12-27 再次发生）：微秒时间戳文件名在同一时钟刻度相撞（Windows 系统时钟刻度粗），先结束的用例删掉文件后另一条的 teardown 报 PathNotFoundException，全量门禁表现为偶发 RETRY。另：源码扫描型测试不要钉调用形状（参数名字面量），钉行为——`ui_engine_error_i18n_test` 曾用正则钉死胶囊第 4 个参数是 `t`。
- **Linux 侧只有 CI 能验**（2026-12-27）：桌面金样按平台分目录（`test/goldens/desktop_1200x900/{windows,linux}/`），UI 改动后 Windows 金样本地重生，Linux 金样必须在 Linux 上 `flutter test --update-goldens test/desktop_golden_baseline_test.dart`（J6 失败时不上传 diff 图）；本机 WSL 没有 Flutter SDK。提交前查一次 `gh run list`：HEAD `0eee8d8a` 时 CI 已红（trace 冒烟计数、scan 未排序、Linux 金样过期三项），而 Windows 全量包校验是绿的。
- **阻塞弹框的关闭有两道闸（2026-12-28）**：屏障点击走 `barrierDismissible`，系统返回键／ESC 走 `PopScope.canPop`（拦截回调 `onBlockedPop`）。只测屏障时，阻塞模式下放开 `canPop` 不会被任何测试抓到（`aura_choice_dialog_test` 实测 NOT-BIT）——两道闸各要一条断言，回调也要单独变异。另：把 `barrierDismissible` 改 true 是等价变异（阻塞模式有 `canPop: false` 兜着），变异验证要先想清楚哪条语句真的把关。
- **flutter_test 默认平台是 Android（2026-12-28）**：`PlatformProfile.uiIsAndroid` 门控的控件（如 comp 多段总开关）在裸 `pumpAuraApp` 下是禁用的，点击"没反应"其实是门控不是上报缺失；要传 `targetPlatform: TargetPlatform.windows`（UI 回放生成器本就按录制 OS 覆写）。另：点击后新出现的控件会各发一条 `control.register`（构建期登记），单通道测试的「一次交互恰好一条」过滤要把它与根级 `pointer` 一起排除，只数交互事件。
- **Material SegmentedButton 接录制的口径（2026-12-28，L-38 残余）**：不在自报基础控件之列，要自己接——每段一枚 id（`<控件 key>#<序号>`）、构建期 `registerBaseControl`、命中带参数 id 与操作后的值；几何取各段标签的内层 Builder context（整条控件中心落在两段交界，录整条回放会点错段）；已选中段无回调就不上报（模型值没变，对账里不该出现命中）。范例：`comp_card.dart` 的 `compModeSelector` + `ui_trace_single_channel_test.dart`。
- **登记册的收录口径要按「位置」逐条核，不能照转述清单补（2026-12-28，ENG-30 残余）**：待处理列表里「补全 P-026～029／P-032／P-040／P-047／P-127」是转述清单——P-127 含 legacy 改动、P-103 被误记成非 legacy（`CompBandParams.kneeDb` 在 `jdsp_header.h`），还漏了 P-030／P-035／P-124／P-125。改 `engine/legacy/PATCHES.md` 的收录口径前，先把每条的「位置」字段读一遍再分类；门禁 G2 只认代码标记，所以该册不只收 legacy 改动（纯非 legacy 现为 20 条）。
- **`patch_id_scan` 的 `evaluate()` 只认标记里第一个编号（2026-12-28）**：`[PATCHED-AuraDSP P-096/P-098/P-099]` 只给 P-096 记账，G6 反向检查对后两个仍判「无标记」，它们此前靠 `REVERSE_ALLOWLIST` 过门。一个编号要「有锚」就得有一处以它开头的标记（合并写法里排在后面的不算）；豁免表每一条都写真实理由——实现已被取代的写被谁取代（如 P-100 → P-118），不写笼统的「标记缺失」。
- **配置类自检要逐项核对生效行，不能查子串（2026-12-28，INS-03）**：`release_plan.post_check` 原判据 `"options snd-aloop" in conf` 在配置漏 `index=2` 时照样放行，驱动包与 App 提示（`modprobe snd-aloop index=2 enable=1`）漂移了四周才被审查抓到。写发布自检：去注释 → 取生效行的选项 → 逐项核对必需项；放行样本用产品自己生成的内容（`driver_deb.MODPROBE_CONF`），拒绝样本逐项缺一个。脚本类自检把环境入口参数化（`auradsp-loopback-check` 的 `$AURA_PROC_ASOUND`），才能在 Windows 上用合成目录实跑断言。
- **插件宿主守卫覆盖面表在 `engine/AGENT.md` §5（2026-12-28，PLG-61）**：SEH／`try/catch(...)` 守卫按调用面逐处设防（逐槽 process、load/activate/reactivate、泵任务、深扫元数据、VST2 实例与元数据、VST3 连接点与编辑器 teardown、CLAP 编辑器 teardown），不是「只在 process 与 load/activate」；不要按窄口径删守卫，新增守卫补表一行（调用面／位置／理由）。审查条目里引号的「铁律表述」要先回活文档核对原文——PLG-61 的窄口径只存在于审查自己的转述。
- **liveprog 滑块的 displayName 首词候选是有意设计（2026-12-28，APP1-49 复核）**：脚本约定 `slider1:0<0,18,1{…}>dPreset` 配 `@init` 里的 `dPreset = 18;`，宿主据此把滑块值写回脚本变量（`EelSliderParser.candidateVarNames`），`liveprog_slider_realtime_sync_test` 9 条用例钉住——不要把它当「把标签当变量名」的缺陷删掉；「只改写 @init」属裁定（待处理列表 §1.5）。
- **导入无名预设会以 `Unnamed` 入列（2026-12-28，APP1-45）**：`AuraPreset.fromJson` 给缺名文件补 `'Unnamed'`，保存侧的空名检查拦不住它；导入闸现已要求源文件带非空 `name`。另：空 `params` 是合法的「恢复默认」形态（应用走 fullRewrite 合并默认），不是坏文件。
- **登记文件 `builtin_dirs.json` 的读取根就是 `builtinResourcesDir` 本身（2026-12-28）**，不是它下面的 `resources/`；写测试夹具时放错目录会得到「永远空登记」的空转断言——配一条「同内容不超限必须读得出来」的对照断言。
- **默认层文件走 ResourceGate 时要显式给 JSON 上限（2026-12-28，APP1-111）**：`ResourceGate.readText` 的默认上限是文本的 8 MiB，JSON 文件要传 `maxBytes: ResourceGate.maxJsonBytes`（4 MiB）；`readJson` 才是默认 4 MiB。
- **开发期 CWD 相对候选的总开关是 `PlatformProfile.devCandidatesEnabled`（2026-12-28）**：flutter test 或 `AURADSP_DEV_LIBRARY_CANDIDATES=1` 为真；库候选（APP3-01）与资源候选（APP1-120）共用。正式包候选一律锚定 exe 目录；`flutter run` 想看到仓库 `assets/` 的改动需设该环境变量。
- **CJK 棘轮盖 `lib/core` 与 `lib/main.dart`（基线 361 串/19 文件）**：那里新增面向用户的中文文案要走 l10n（三份 arb + `flutter gen-l10n`），`lastVaioError` 一类旧硬编码串不要再加。
- **已实例化 VST2 模块只 abandon 不 close 的纪律有机检门禁了（2026-12-28，PLG-60）**：`test/smoke/smoke_module_abandon_contract.py` 钉住「VST2 实例层零 `module_close`、元数据扫描只在未实例化分支 close、各平台 `module_abandon` 体内无 dlclose/FreeLibrary」。`module_close` 不查登记表是有意的：同一映像被扫描再次 LoadLibrary 后要照常 close 还回引用计数。
- **`install_vaio.ps1` 退出码 9 = 卸载时 DriverStore 包没删掉（2026-12-28，INS-38）**：退出码 4 只属 install（卸载不依赖随包 .inf/.cat/.sys）；App 卸载侧按 2／9 给 l10n 文案，向导回滚路径对非零码记 warning。契约检查在 `test_packkit_unit.py::test_install_vaio_contract`，换回旧脚本三项全红。
- **本机 MSVC 语法检查的调法（2026-12-28）**：先在 cmd 里 call VS 2022 BuildTools 的 `vcvars64.bat`（在 VS 安装目录的 VC 工具目录下，按文件名搜得到；路径不写进文档，`doc-paths` 门禁不放行），再 `cl /nologo /Zs /EHsc /utf-8 /std:c++20` 加各 include 目录。**必须带 `/utf-8`**——不带时中文注释被按 GBK 解码、吞掉行尾的 `{`，报出`win32_util.h(22): 语法错误 return` 这类假错误。标准是 C++20。把命令写进 `.cmd` 文件（用写文件工具落盘）再 `cmd //c` 跑，别在 heredoc 里拼反斜杠。
- **已实例化 VST2 模块只 abandon 不 close 的纪律有机检门禁（2026-12-28，PLG-60）**：`test/smoke/smoke_module_abandon_contract.py`。`module_close` 不查 abandon 登记表是有意的——同一映像被元数据扫描再次 LoadLibrary/dlopen 后，那次扫描要照常 close 还回引用计数；改成拒绝会让每次扫描多留一份。
- **文档写作规范体系（2027-01-01 建立）**：四份元规范在 `docs/00-总览/`——《文档真相源规范》（真相源四条件、L0–L4 登记册、单一真相六铁律、版本头与漂移处理）、《ADR与方案文档规范》v1.1（分流三信号；ADR 编号单调递增，下一号 017；立项/调研/实施三类与状态机；存量 ADR 段落形态豁免 §3.5）、《审查与回顾文档规范》（分轮审查五要素；`RV<YY><区>-NN` 编号；复核标注三形态原地追加）、《真机测试项目单规范》（批次命名；`W/L/A-NN` 批内唯一、跨批带日期；四件套；owner 反馈五状态）。智能体侧操作摘要与 `.ai/rules`、`.ai/memory` 维护规范在 `.ai/rules/doc_memory_norms.md`（本文件权威不变）。
- **文档纪律硬要求（2027-01-01 起）**：新建真相源/ADR/元规范同轮登记 `docs/README.md`；真相源文首版本头（快照/归档区豁免）；dated 记录只追加不改写；`check_doc_links.py` 活文档 0 missing 与 `doc_path_scan.py` 0 违规是人工硬门禁（不进 CI），大量文档更新后必跑，未跑不得声称完成。存量整改先例：版本头补录只加头部行不改正文结论；根 README 版本由徽章承载、CLAUDE.md 为指针文件豁免。
