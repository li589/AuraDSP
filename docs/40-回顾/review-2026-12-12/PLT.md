# PLT 分区审查登记（2026-12-12）

分区：`engine/platform/` 全部手写源 + `engine/tests/` + `engine/legacy/` 的 AuraDSP 补丁段 / PATCHES.md 一致性 / 集成面。
基线：`feature/linux` HEAD `f40a7451`。只读审查，未改仓库。
owner 最近 62 提交在本分区只动了 legacy 7 文件（PATCHES.md、nseel-compiler.c、polyphaseFilterbank.c/.h、liveprogWrapper.c、stereoEnhancement.c、jdsp_header.h），platform/tests 无改动；接缝已重点核。

### PLT-01 [高] liveprog/ddc/comp/reverb 影子槽发布是裸指针读写，无 acquire/release 屏障（mEQ 已做对，其余四处没跟上）
- 位置：`engine/legacy/jdsp/Effects/liveprogWrapper.c:383`（`jdsp->eel = target`）与 `:569` RT 读；`engine/legacy/jdsp/Effects/vdc.c:448,494` 写、`:461,543` 读 `ddcActive`；`engine/legacy/jdsp/Effects/dynamic.c:2185` 写、`:2144,2451,2544` 读 `compActive[ch]`；`engine/legacy/jdsp/Effects/reverb.c:1099,1148` 写 `reverbActive`。对照正确实现：`engine/legacy/jdsp/Effects/multimodalEQ.c:35-66`（P-064/P-072，`__atomic_load_n(ACQUIRE)` / `__atomic_store_n(RELEASE)`，Win32 用 Interlocked）。
- 类别：并发与RT / 契约一致性
- 证据：四处注释均以「x86-64 对齐指针存即原子」论证（如 liveprogWrapper.c:24-25、jdsp_header.h comp 段注释）。对齐指针存取在 ARM64 上同样是单拷贝原子，但**发布语义**不是：控制线程先写影子槽字段（codehandle/compileSucessfully、sosPointer/usedSOSCount、FFTCompander 全表、reverb 状态）再存指针，RT 读到新指针后读槽字段——弱序架构（Android ARM64 是正式目标）允许字段写与指针写、指针读与字段读重排，RT 可看到新指针 + 旧字段值。liveprog 旧字段含已被 `NSEEL_code_free` 的 codehandle；ddc 旧字段是已释放的 sosPointer/旧 usedSOSCount 配对。mEQ 在 P-064 已用 acquire/release 收口，证明项目口径认这条，其余四处是同范式未同步。
- 影响：Android ARM64 上换脚本/换 DDC/调 comp/换混响参数的瞬间，RT 可能执行已释放的 EEL code 或按旧 count 读已释放 SOS 数组——崩溃或音频污染；x86 TSO 下不可复现，属「桌面全绿、真机偶发」型。
- 建议：照 multimodalEQ.c 的 eq_active_load/store 惯例，给四处各加一对原子 load/store 助手（Win32 InterlockedExchangePointer / POSIX __atomic acquire/release）；eelProcCount 等 plain uint64 跨线程读写一并评估（至少注释口径改到与实现一致）。纯缺陷修复，无行为变更。
- 需裁定：否

### PLT-02 [中] stereoEnhancement 子带缓冲未对齐：WarpedPFB 指针字段落在 4 mod 8 地址（实证）
- 位置：`engine/legacy/jdsp/jdsp_header.h:480`（`char subband[2][getMemSizeWarpedPFB(5,2)]`）、`:720-721`（`int sterEnhEnabled; stereoEnhancement sterEnh;`）；`engine/legacy/jdsp/Effects/stereoEnhancement.c:7-8,72-73` 强转 `WarpedPFB*`；WarpedPFB 定义 `engine/legacy/jdsp/Effects/eel2/numericSys/FilterDesign/polyphaseFilterbank.h:6-19`（含多个指针字段，对齐要求 8）。
- 类别：内存安全 / 平台条件
- 证据：`stereoEnhancement` 成员全是 char/float，对齐仅 4；VM 上编译 offsetof 探针实测 `offsetof(JamesDSPLib, sterEnh) % 8 == 4`、`_Alignof(stereoEnhancement) == 4`。即两个 WarpedPFB 的全部指针字段都是未对齐访问，C 标准下 UB。x86 与 ARM64 用户态普通内存通常容忍，但编译器可按对齐假设生成向量化拷贝/ldp 指令，UBSan alignment 构建必报；P-002/P-080 往该结构体加字段时布局还会再漂移。
- 影响：当前桌面/Android 大概率无感；换编译器优化等级、开 sanitizer、或结构体再加字段后可能变成真崩溃，且与具体布局耦合、难定位。
- 建议：给 `subband` 加 `_Alignas(8)`（C11）/ `alignas(8)`，或把 sterEnhEnabled 移到 sterEnh 之后并加 static_assert 钉 `offsetof % 8 == 0`。内部布局变更，不触 ABI。
- 需裁定：否

### PLT-03 [中] Windows fopen_utf8 不拒绝非法 UTF-8，invalid_encoding 契约基本不可达；空 mode 三平台分类与契约不符
- 位置：`engine/platform/windows/fs_win.cpp:32,42,45`；契约 `engine/platform/port/fs.h:20-21`；空 mode：`fs_win.cpp:27`、`engine/platform/linux/fs_linux.cpp:26`、`engine/platform/android/fs_android.cpp:24`（只查 `!mode` 不查 `!mode[0]`）。
- 类别：契约一致性 / 错误处理
- 证据：`MultiByteToWideChar(CP_UTF8, 0, ...)` 未带 `MB_ERR_INVALID_CHARS`，非法 UTF-8 字节被替换为 U+FFFD 而非失败——R2 设计的「UTF-8 非法 → invalid_encoding → E_PARAM」在路径侧几乎永不触发，实际变成打开一个名字被改写的文件（open_failed 或更糟：恰好存在同名替换字符文件时打开错误文件）。第二次转码（:42）返回值未查。mode 长度 ≥8 时 :45 同样报 invalid_encoding，实为参数长度问题。空 mode 字符串三平台都落 open_failed，与 port/fs.h:20「路径/模式参数为空 → invalid_path」不符（路径空串查了、mode 空串没查）。
- 影响：调用方按 FsOpenError 区分 E_PARAM/E_IO 的语义在 Windows 上失真；非法编码路径的错误文案误导排障。
- 建议：路径与 mode 转码都加 `MB_ERR_INVALID_CHARS` 并查第二次返回值；mode 超长单独归 invalid_path；三平台统一补 `!mode[0]` 检查。
- 需裁定：否

### PLT-04 [中] Android/Linux 平台实现文件不自守平台宏，误编入对方构建不会报错
- 位置：`engine/platform/android/{fs,env,log,module}_android.cpp` 与 `engine/platform/linux/{fs,env,log,module}_linux.cpp` 的守卫段（全部只有 `#ifdef _WIN32 #error`）；`engine/platform/windows/win_compat.cpp:6` 无任何守卫直接 include windows.h。
- 类别：平台条件 / 契约一致性
- 证据：clang 在 Android 同时定义 `__ANDROID__` 与 `__linux__`。android 版 fs/env/module 与 linux 版逐字同构（diff 仅注释），把 module_android.cpp 误编进 Linux 构建（或反之）都能编译通过、符号同名——靠 CMake 源表选对、且链接时若两份都在会重复符号报错才暴露；若源表写错成「只编错的那份」，log 通道会静默变成 logcat/stderr 互换。win_compat.cpp 误入非 Windows 构建会在 windows.h 处响亮失败（较好），但与其余 Windows 文件的 `#ifndef _WIN32 #error` 口径不一致。
- 影响：平台源表维护时的一次笔误可静默产出错误平台实现；与铁律「Linux 专属段守卫须排除 __ANDROID__」的精神相悖（此处是文件级守卫缺位）。
- 建议：android 文件加 `#ifndef __ANDROID__ #error`，linux 文件加 `#ifdef __ANDROID__ #error`，win_compat.cpp 补 `#ifndef _WIN32 #error`，与既有口径对齐。
- 需裁定：否

### PLT-05 [中] biquad_snapshot_test 无条件定义 AURADSP_NO_PLUGINS 且 include engine_internal.h——BUILD-2 同型维护陷阱
- 位置：`core/desktop/linux/CMakeLists.txt:262`、`core/desktop/windows/CMakeLists.txt:254`（无条件 `AURADSP_NO_PLUGINS=1`）；`engine/tests/biquad_snapshot_test.cpp:1`（`#include "engine_internal.h"`）。对照正确写法：dsp_boundary_test 两侧 CMake 均为 `if(NOT AURADSP_ENABLE_PLUGINS)` 条件定义。
- 类别：契约一致性 / 测试缺口
- 证据：当前该测试只用头里的 VersionedBiquad、不链 core、不实例化 handle，所以无实际 ODR 后果。但它已经 include 了 handle 定义所在的头，又带着与 core 可能不一致的宏视图——下一个人往这个测试里加 handle 用法或链上 auradsp_core，就会原样复活 2026-12-01 BUILD-2 的 handle 视图不一致崩溃（0xC0000005），且注释/命名上看不出禁区。
- 影响：特定维护动作下才咬人；属于已付过学费的事故形态再埋一颗。
- 建议：改成与 dsp_boundary_test 同式的条件定义；或把 VersionedBiquad 抽到独立头、测试不再 include engine_internal.h。二选一并留注释说明。
- 需裁定：否

### PLT-06 [中] 三个测试二进制未知 mode 静默落入默认用例，传错模式名假绿
- 位置：`engine/tests/dsp_boundary_test.cpp:949`（else → RunLiveProgBoundary）；`engine/tests/legacy_mutex_test.c:246`（else → check_sample_rate_and_free）；`engine/tests/multimodal_eq_concurrency_test.c:358`（else → RunFrozenUpdate）。对照正确写法：`engine/tests/convolver_safety_test.c:398-402`（未知 case 返回 2）。
- 类别：测试缺口
- 证据：CMake/CTest 里模式名拼错、或 runner 改名未同步时，用例跑的是另一个默认场景并全绿，目标场景实际零覆盖而无人知晓。dsp_boundary 有 14 个 mode、靠字符串分发，正是最容易拼错的一类。
- 影响：门禁假绿，回归漏检；与「判读只认内容」口径相悖。
- 建议：三处 main 改为显式匹配全部 mode、未知返回 2 并打印 usage（照 convolver_safety_test）。
- 需裁定：否

### PLT-07 [中] conv_alloc_fail 在参考引擎创建失败时继续解引用空句柄/空 vector；IR fixture 用 CWD 固定文件名
- 位置：`engine/tests/dsp_boundary_test.cpp:785-787`（固定文件名 `conv_alloc_ir48.wav`/`conv_alloc_ir44.wav`）、`:835-845`（`Check(ref != nullptr)` 后无条件 `get_i(ref, ...)`；`ref_out` 为空时尾部能量循环按 `ref_out[i]` 固定下标访问）。
- 类别：测试缺口 / 内存安全
- 证据：ref 创建失败（或 IR 写失败导致 ready 不成立）时测试不提前返回：`auradsp_get_param(nullptr,...)` 是否安全取决于引擎实现，`ref_out[i]` 在空 vector 上是确定 UB——测试会在报告真实失败前先崩，掩盖原始问题。fixture 写当前工作目录固定名：ctest 并行跑同名用例、或残留文件、或工作目录只读时互相污染/误报。
- 影响：环境异常时门禁给出崩溃而非可判读失败；并行 ctest 下偶发假红。
- 建议：ref 为空或 fixture 写失败即干净失败返回；fixture 文件名带进程唯一后缀或写临时目录。
- 需裁定：否

### PLT-08 [中] POSIX aura_eel_ram_clear 全量 memset 64MB，惰性提交在 Linux/Android 上被清零动作击穿
- 位置：`engine/legacy/jdsp/Effects/aura_eel_ram.c:144-146`（POSIX 分支 `memset(base, 0, AURA_RAM_BYTES)`）；对照 Windows 分支 `:102-114` 只清已提交前缀；调用点 `engine/legacy/jdsp/Effects/liveprogWrapper.c:241-242` 每次编译前清零。头注释 `aura_eel_ram.h:16-17` 声称「重新编译前的清零只清已提交前缀」——POSIX 实现与注释不符。
- 类别：性能 / 契约一致性
- 证据：POSIX 靠 calloc 零页惰性提交，但首次编译前的 clear 就把 64MB 全部摸一遍物理提交，且每次重编译再 memset 64MB。P-045 的动机（9 实例 × 64MB 常驻）在 Linux/Android 上因此基本落空，还给每次脚本加载加一次 64MB memset 延迟。
- 影响：Linux/Android 多引擎实例内存常驻与脚本加载延迟；与设计文档口径不符，易误判已优化。
- 建议：POSIX 改 mmap(MAP_NORESERVE) + clear 时 madvise(MADV_DONTNEED) 整段回收（语义同清零且恢复惰性）；或跟踪已触达前缀只清前缀。注意 madvise 后页重读为零，与 gmem 语义等价。
- 需裁定：否

### PLT-09 [中]（存疑）Windows gmem VEH 区域表上限 64，超限后 VM 分配静默失败

**【2026-12-13 复核】仍存疑，更正复查行口径**：每引擎 VM 上限是 6 而非 3——产品引擎每台都建 MC 宿主（`auradsp_engine.cpp:319`、`dsp_mc_liveprog.cpp:27` 3 槽），复查行「MC 宿主产品路径从不 load」与源码不符。满载阈值是同进程 ≥ 11 台引擎且每台 6 槽都编译过 gmem 脚本；audiodg 内引擎数随装了 APO 的端点数，仓内无常量上界。需要的测量：`aura_eel_ram_alloc` 加峰值计数。取证见 `verify-doubtful-25-2026-12-13.md`。


**【2026-12-13 已修复】**（P-087 + P-088；实测把本条的两处结论改了）① 容量口径：每台引擎立体声、多声道各最多 2 个区，不是 6——编译只在两个非活动槽之间轮换；且不碰 gmem 的脚本同样占区（P-075 在编译开头无条件分配）。`smoke_gmem_region_table.py` 实测：只载一次 64 台、载两次 32 台、双脚本 16 台即满，不载代码不占区。② 满表的真实表现不是「静默失败」而是**宿主进程访问违例**：第 65 台引擎加载含 `gmem[0] = 1` 的脚本，`@init` 一执行就对空基址寻址（cdb：`mov dword ptr [r15],eax`，r15 = 0）——`x[y]` 的下标 lowered 不看分配结果。P-088 在 `nseel_createMemoryAccess` 补检查，拿不到区即编译失败。P-087 给分配器加 `limit` / `current` / `peak` / `failed` 只读账目，引擎两个 `liveprog.code` setter 在编译失败时于原错误码后追加确切原因（例：`Syntax error at @init section; gmem region unavailable: per-process region table full (limit 64, live 64); every compiled Liveprog VM holds one region`）。验收见 `engine/legacy/PATCHES.md`。未做：上限 64 是否上调——App 的 VB 回调模式一个进程 9 台引擎 × 4 区 = 36，未触顶；audiodg 内引擎数随装了 APO 的端点数，仓内没有常量上界。

- 位置：`engine/legacy/jdsp/Effects/aura_eel_ram.c:23`（`AURA_RAM_MAX_REGIONS 64`）、`:90-95`（超限 VirtualFree 后返回 NULL）。
- 类别：正确性 / 错误处理
- 证据：每引擎 stereo 3 槽 VM + MC liveprog 3 槽 VM（`AURA_LIVEPROG_SLOTS 3`、`dsp_mc_liveprog.cpp` kMcSlots=3），gmem 在编译期分配（P-075）。VB 模式 9 引擎同进程时若 stereo+MC 都编译过脚本即 54 区，再加 APO 影子/插件宿主同进程实例可逼近或超过 64；超限表现为 aura_eel_ram_alloc 返回 NULL → NSEEL_VM_alloc 失败 → 该槽 liveprog 不可用，诊断面只有「脚本加载失败」。缺证据：未实测单进程实际 VM/gmem 区峰值计数（MC 宿主是否每引擎一份、9 引擎是否都建 MC 宿主需引擎侧确认）。
- 影响：多实例场景下 liveprog 静默失效，且与脚本内容无关、难排障。
- 建议：先加计数日志/断言确认峰值；上限改动态扩容（realloc 区域表）或至少超限时留可诊断错误。VEH 内持 SRWLOCK 的既有设计在扩容时需保持。
- 需裁定：否

### PLT-10 [低] module 错误状态在空参/关闭失败时陈旧，三平台一致地误导诊断
- 位置：`engine/platform/linux/module_linux.cpp:71-82`、`engine/platform/android/module_android.cpp:63-74`（`module_symbol(nullptr/空名)` 直接 return nullptr 不清快照；`module_close` 忽略 dlclose 返回值）；Windows `engine/plugins/platform/win32/plugin_module.cpp` module_symbol/module_close 同型（空参不 SetLastError、FreeLibrary 失败不留痕）。
- 类别：错误处理
- 证据：调用方在空参失败后读 module_last_error_text()，拿到的是上一次无关失败的文本；dlclose/FreeLibrary 真失败（引用计数异常等）完全不可见。port/module.h 契约只说「最近一次失败的可读文本」，空参也是一次失败。
- 影响：插件加载排障时错误文案张冠李戴；仅诊断面，不影响音频。
- 建议：空参分支写明确错误（EINVAL + 文本）；close 失败快照 dlerror/GetLastError。
- 需裁定：否

### PLT-11 [低]（存疑）module_abandon 的 vector::push_back 可抛 bad_alloc；函数内静态在退出期被再入的风险未论证
- 位置：`engine/platform/linux/module_linux.cpp:84-96`、`engine/platform/android/module_android.cpp:76-86`、`engine/plugins/platform/win32/plugin_module.cpp` module_abandon（三平台同构：static mutex + static vector + push_back）。
- 类别：内存安全 / 错误处理
- 证据：登记去重、永不真卸载的语义三平台一致（已核），主体正确。残余：push_back 分配失败抛异常，若调用栈上有 noexcept 边界（插件卸载路径多层）即 terminate；函数内静态 mutex/vector 在进程退出静态析构期若被插件 atexit/静态析构路径再次调用 module_abandon，是析构后使用。缺证据：未追全调用栈的 noexcept 标注与退出期可达性。
- 影响：OOM 或退出期极端路径下崩溃；概率低但与「保命泄漏」的定位相悖。
- 建议：登记表改不抛分配的实现（如固定容量数组或侵入式链表），或 try/catch 吞掉后仍不卸载（泄漏语义不依赖登记成功）；静态对象改 intentionally leaked 指针。
- 需裁定：否

### PLT-12 [低] Windows get_env 失败后不重写 NUL，契约「buf 恒以 NUL 结尾」靠 API 行为兜底；cap 强转 DWORD 截断
- 位置：`engine/platform/windows/env_win.cpp:14-20`；契约 `engine/platform/port/env.h:4`。
- 类别：契约一致性
- 证据：先写 `buf[0]='\0'`，但 GetEnvironmentVariableA 在缓冲太小时会改写缓冲内容，失败返回后未再写 NUL——buf 是否仍 NUL 结尾取决于 API 具体行为而非本函数保证。`cap` 直接 `(DWORD)cap`，size_t 超 4GB 时截断（实际调用方容量都很小）。
- 影响：调用方按契约直接把 buf 当 C 串读时，理论上有读越界窗口；实际风险低。
- 建议：失败分支统一 `buf[0]='\0'` 再返回 false；cap 超 DWORD_MAX 时钳制。
- 需裁定：否

### PLT-13 [低] 日志级别 atoi 解析与 640 字节静默截断三平台口径未写进契约
- 位置：`engine/platform/linux/log_linux.cpp:30-53`、`engine/platform/android/log_android.cpp:29-52`、`engine/platform/windows/log_win.cpp:27-51`。
- 类别：契约一致性 / 死代码与冗余
- 证据：`AURADSP_LOG=abc` → atoi=0 静默全关，`2junk` → 2；首次并发调用 relaxed 缓存可能重复读环境变量（结果相同，无害）；Linux/Windows 单行固定 640 字节 snprintf 静默截断、Linux 多线程 fputs(stderr) 可交错。日志仅限控制线程，影响有限，但 port/log.h 未写明这些语义，后人改一处易三平台漂移。
- 影响：排障时日志莫名全关/被截断；无功能影响。
- 建议：解析改严格数字校验、非法回默认 2；截断时留省略标记；语义写进 port/log.h 注释。
- 需裁定：否

### PLT-14 [低] cpu_relax 在 ARM64 上只是编译器屏障，自旋等待满核空转
- 位置：`engine/platform/port/time.h:46-56`；唯一调用方 `engine/plugins/driver/plugin_host_manager.cpp:270`（控制线程等待）。
- 类别：性能 / 平台条件
- 证据：x86 有 pause，ARM64/Android 落到 `atomic_signal_fence`——不产生 yield 指令，等待循环在移动设备上满核自旋、抢占同簇 RT 线程预算。
- 影响：Android 上插件宿主等待期间功耗与调度干扰；等待时长有界，影响小。
- 建议：ARM64 加 `__asm__ volatile("yield")` 分支（GCC/clang 与 MSVC ARM64 分别处理）。
- 需裁定：否

### PLT-15 [低]（存疑）Android 音频泵原地处理失败时输出可能是半处理数据；容量完全信任 Kotlin 侧
- 位置：`engine/platform/android/audio_pump_android.cpp:58-79`（不校验 DirectBuffer 容量，注释明示责任在 Kotlin；`!processed && out != in` 才 memcpy 直通恢复）。
- 类别：正确性 / 契约一致性
- 证据：input==output 原地调用且 auradsp_process_geometry 部分写入后返回失败时，不做直通恢复，输出为半处理数据。缺证据：未核 process_geometry 失败路径是否保证不写输出（几何不符类失败大概率在写之前返回）。容量不校验是注释明示的契约取舍，不单独定罪，仅记录。
- 影响：若引擎存在写后失败路径，Android 泵输出一帧损坏音频；否则无影响。
- 建议：核 process_geometry 失败语义并把结论写进泵注释；若不能保证，原地失败时至少清零输出。
- 需裁定：否

### PLT-16 [低] win_compat CreateFile2 回退在 dwSize 过小时仍读 lpSecurityAttributes/hTemplateFile
- 位置：`engine/platform/windows/win_compat.cpp:32-39`。
- 类别：内存安全
- 证据：flags 三字段有 `dwSize >= sizeof(SHIM)` 守卫，但 :37/:39 的 lpSecurityAttributes、hTemplateFile 无条件读——调用方传小 dwSize 的旧版结构体时读越界。实际调用方是 MSVC STL，传完整结构体，故仅理论风险；守卫口径不一致本身是维护陷阱。
- 影响：Win7 回退路径的理论越界读；现实不可达概率高。
- 建议：两个指针字段纳入同一 dwSize 守卫，不足时传 NULL。
- 需裁定：否

### PLT-17 [低] initWarpedPFB 失败注释称「不保留半初始化状态」，实际已写 N/m/L/alpha 等字段
- 位置：`engine/legacy/jdsp/Effects/eel2/numericSys/FilterDesign/polyphaseFilterbank.c:56-58` 注释与函数体（malloc 判空在字段写入之后）；`changeWarpingFactorWarpedPFB` 同文件（`for (i=1; i<pfb->N-1; ...)` 在 N=0 时无符号下溢，靠调用方 _eel_pfb_shape 守卫）。
- 类别：契约一致性 / 错误处理
- 证据：P-080 新增的返回码与判空本身正确，两个调用方（stereoEnhancement.c:11 ready 门、nseel-compiler.c:3912）都查返回值。但注释承诺强于实现：h_opt 分配失败时 pfb->N/m/L 已更新、指针字段仍是旧布局——后续若有人按注释假设「失败后 pfb 原样可用」直接 Process，就会按新 N 读旧表。
- 影响：当前调用方均安全；注释误导后续维护者。
- 建议：注释改实话（失败后 pfb 不可处理、须重新 init），或把字段写入移到两次 malloc 成功之后。
- 需裁定：否

### PLT-18 [低] LiveProgStringParser 段头识别不避注释/字符串，重复段静默合并；eelCode 空指针直接 strlen
- 位置：`engine/legacy/jdsp/Effects/liveprogWrapper.c:393-418`（find_sec_hdr 行首匹配）、`:434-436`（strlen 无判空）。
- 类别：正确性 / 错误处理
- 证据：脚本注释行首出现 `@sample` 字样会被当段头截断真实段体；同名段出现两次时只认第一处、第二处段体并入前一段（多半编译报错而非明确诊断）。eelCode=NULL 时 strlen 崩溃，靠调用方保证非空（param 层传入）。
- 影响：用户脚本含此类注释时加载失败且错误信息指向语法而非段识别；属可用性问题。
- 建议：段头匹配跳过注释行（EEL `//` 与 `/* */`）；重复段返回明确错误码；入口加空指针守卫。
- 需裁定：否

### PLT-19 [低] PATCHES.md 中 P-006/P-008/P-009 已无代码标记且未注被取代；P-019/P-020 标记覆盖不全
- 位置：`engine/legacy/PATCHES.md` P-006/P-008/P-009 条目（无「已被 P-064/P-065 取代」注记）；P-019 标记仅在 jdsp_header.h、dynamic.c 的 FFTCompanderProcessSamples 重写无标记；P-020 标记在 jdspController.c/jdsp_header.h、dynamic.c 的 CompressorProcess 签名变更无标记。
- 类别：契约一致性 / 死代码与冗余
- 证据：全仓机械核查：PATCHES.md 82 条编号 P-001..P-082 连续无缺号无重号；engine/ 内 418 处 `[PATCHED-AuraDSP ...]` 标记全部带编号且编号全部有登记（门禁 patch_id_scan 守的两个方向都干净）。反方向有 11 条无 engine 内标记：P-003/P-036 是明示保留，P-028/P-031/P-040..043 标记在 bridge/app 侧（合法），只剩 P-006（mEQ 双缓冲，已被 P-064 影子刷新取代）、P-008/P-009（块长滞回，已被 P-065 块缓冲热替换取代）三条既无标记又无取代注记，读登记者会以为仍在生效。P-019/P-020 的 dynamic.c 改动段无标记，上游同步时漏合并风险。
- 影响：登记簿作为唯一真相源的可信度；上游合并时漏段。
- 建议：三条旧条目加带日期的取代注记（不重写原文）；dynamic.c 两处补标记；patch_id_scan 可考虑加「登记无标记须有保留/取代注记」的反向检查。
- 需裁定：否

### PLT-20 [低] 平台 README 与注释的导出符号数/实现状态过期
- 位置：`engine/platform/android/README.md:1-4`（标题「占位」、状态「占位，无实现代码」，实际已有 fs/env/log/module + audio_pump 实现）；`engine/platform/linux/README.md:62,77,83`（三处「56 符号」）；`engine/platform/android/audio_pump_android.cpp:16`（「.def 的 64 个符号」）。实查 `engine/auradsp_engine.def` 与 `.map` 当前均为 66 个导出。
- 类别：契约一致性
- 证据：文档数字与现状不符，且 .def/.map 两处一致为 66，说明是文档漂移而非导出不一致。
- 影响：新人按 README 判断 Android 接入状态与 ABI 面会误判；无运行时影响。
- 建议：更新三处数字与 Android README 状态段；符号数这类易漂移数字改为指向 .def 的引用式表述。
- 需裁定：否

### PLT-21 [低] Linux/Android 平台实现四文件逐字重复，改一处漏一处无门禁兜底
- 位置：`engine/platform/linux/{env,fs,log,module}_linux.cpp` vs `engine/platform/android/{env,fs,log,module}_android.cpp`（diff 仅注释与 log 通道）。
- 类别：死代码与冗余 / 契约一致性
- 证据：env/fs/module 三对除注释外逐字相同，log 仅输出通道不同。本次 PLT-04/PLT-10/PLT-13 的修法都要双份同步，正是该重复的维护成本实例；目前无一致性门禁（如 diff 白名单 smoke）守两份不漂移。
- 影响：平台语义悄悄分叉，排障时「Linux 修了 Android 没修」。
- 建议：抽 posix 共享实现、平台文件只留差异（log 通道），或加一致性 smoke 钉两份 diff 只许注释/通道行。涉及目录结构取舍，故标需裁定。
- 需裁定：是

### PLT-22 [低] 测试层若干弱断言/假绿面（合并登记）
- 位置：`engine/tests/dsp_boundary_test.cpp:304-322`（spat_image_taps 返回 count 未钳制即填 `actual[12]` 并 sort，count>12 时测试自身栈溢出、count<0 时 sort UB）；`engine/tests/probe_topology_test.cpp:10`（只断言 rc==0 && samples>0，数量级回归测不出）；`engine/tests/biquad_snapshot_test.cpp:41-100`（writer/reader 无重叠屏障，极端调度下近串行假绿，且不验版本推进）；`engine/tests/convolver_safety_test.c` test_normal（1x2/2x4x2 只 load 不 process 校验）；`engine/tests/multimodal_eq_concurrency_test.c:117,259`（sched_yield 未 include <sched.h>，靠 glibc 间接声明与 gnu 扩展）；`engine/tests/legacy_mutex_test.c` check_block_swap 清理路径（setup 失败时 free(lib) 不走 JamesDSPFree、WaitBlockFlag 500/1000ms 超时在高负载 runner 上可假红）。
- 类别：测试缺口
- 证据：均为「被测对象真回归时测试可能先崩/假绿/测不出」的形态，单项影响小，合并登记避免凑数。
- 影响：门禁判读质量；无产品代码影响。
- 建议：spatial 先断言 0<=count<=12；probe 钉期望样本数或区间；biquad 加起跑屏障与版本推进断言；convolver normal 补 1x2/2x4x2 输出校验；multimodal 补 sched.h；legacy_mutex 清理走完整 Free、超时放宽并区分 setup 失败与断言失败。
- 需裁定：否

## 覆盖清单

- `engine/platform/`：20 文件通读全文（port 5 头、linux 4 源 + README、windows 4 源、android 5 源 + README），含 README 共 1,031 行。跨目录只读核对 Windows module 实现 `engine/plugins/platform/win32/plugin_module.cpp` 与三平台 CMake 源表（linux/windows/android engine + hal/effect）：core 零 platform/ 源、fs/env/log 直编 engine、dsp_boundary_test 自带端口副本且 NO_PLUGINS 条件定义同式，均确认无误（biquad 一处例外见 PLT-05）。
- `engine/tests/`：7 文件通读全文，2,725 行（dsp_boundary 953、geometry_atomic 635、convolver_safety 416、multimodal_eq 359、legacy_mutex 254、biquad_snapshot 92、probe_topology 16）。
- platform + tests 合计 27 文件、3,756 行（与 wc 实测一致）。
- `engine/legacy/`：PATCHES.md 1,924 行通读（82 条编号机械核查：连续、无重号；engine 内 418 处标记全部有编号有登记）。含标记文件 29 个、标记 360 处（legacy 内）；逐文件提取标记上下文核对登记文件一致性。全文通读 Aura 重写/自有件：liveprogWrapper.c（619 行）、stereoEnhancement.c（110 行）、aura_eel_ram.c/.h（190 行）、cpthread.h（67 行）；最近改动接缝精读：polyphaseFilterbank.c/.h 与 jdsp_header.h 的 P-080 diff、liveprogWrapper P-081/P-082 diff、nseel-compiler.c 74 个 diff hunk 的函数分布与 gmem 守卫助手（_eel_gmem_*）原文、jdspController 块交换守卫与链锁表、multimodalEQ 原子发布助手。sterEnh 对齐用 offsetof 探针实测（/tmp 临时件，未入仓）。
- 跳过：JamesDSP 上游原码逐行审查（按任务口径，只审补丁段与集成面）；nseel-compiler.c 9,541 行中非补丁段的解释器本体；生成文件；legacy 中 dr_flac/stb 等第三方大头文件本体（仅核其被补丁段引用的接口面）。
- 未做：构建/运行测试复现（只读审查口径）；PLT-09/PLT-11/PLT-15 已标存疑并写明缺的证据。
