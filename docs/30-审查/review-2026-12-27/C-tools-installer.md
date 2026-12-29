# RV27 C 区审查：tools / installer / 构建打包

- 区间：`4976bc4f..662d20f5`（105 提交），分支 `feature/linux`，HEAD `662d20f5`
- 范围：`installer/`、`tools/`，重点提交 `0fcd41b0`、`da5be12a`、`0fff3e87`、`a5a25e53`、`f0653ffe`、`78c3816e`、`a6274001`、`662d20f5`、`b059b994`（tools 侧）、`1feaf15d`/`6bdd5f1b`（A3/A4 tools 侧）
- 方法：git log/diff + read 源码 + grep 全量核对（未截断）；本地跑 `installer.build.tests.test_build_unit`、`tools.tests.test_run_behaviour`、`tools.tests.test_progress_ui`（106 项 OK）、`installer/tests/test_pack_entry_unit.py`、`installer/tests/test_android_signing_priority.py`（16/16）作旁证。未改代码、未 commit。AOCI 未载入。
- 计数：**高 2 / 中 8 / 低 4，共 14 条**。

## 发现

### RV27-C-01 高 — `--config Debug` 打包会静默打旧 Release 产物（Linux/Android），Windows 混档
**【2026-12-29 复核已完成】** 已修：`--config Debug` 三端打包统一取 Debug 产物（提交 `3c8be4669`；见修复总账第四轮）。
- 位置：`installer/packkit/paths.py:57,89`、`installer/packkit/android/artifacts.py:269-274`、`installer/packkit/linux/cli.py:43-45,105`、`installer/packkit/android/cli.py:33-35,211`、`installer/packkit/windows/toolchain.py:26-63`
- 证据：Linux/Android pack 的 `--config` 只传给构建（产出 debug bundle / `app-debug.apk`），归集路径仍钉死 `release/bundle` 与 `app-*-release.apk`——有旧 Release 时静默打旧包、无旧包时报缺件；Windows 侧 staging/installer 跟随 Debug，但 ASIO/APO 资产发现恒 Release 优先（`_pick_built`/`find_built` 不看 config），产出 Debug+Release 混档且命名不变。
- 需 user 裁定：**是**——Debug 打包到底是「真 Debug 交付」还是「只许构建不许打包」，语义须先定；现状是三端同名参数三种假象。

### RV27-C-02 高 — INS-26 印章不覆盖向导数据面，旧向导可凭印章复用
**【2026-12-29 复核已完成】** 已修：INS-26 印章扩到向导全树哈希清单，旧章 fail-closed（提交 `74d3a87ce`；见修复总账）。
- 位置：`installer/packkit/windows/installer_build.py:112,132-141,162-179`
- 证据：印章只记 buildType/签名策略/指纹 + `bootstrapper.exe` 与 `wizard/auradsp_setup.exe` 两件哈希；向导的 `wizard/data/app.so`、`flutter_windows.dll`、插件与资产（Dart 改动主要落 app.so，exe 常不变）不在印章内，替换/陈旧数据面复用时逐项比对全过——正是 r56「改了向导装的还是旧向导」事故的同型残口。印章机制本身仍在且无印章拒绝复用（见核查结论），但覆盖面不够。
- 需 user 裁定：否——扩印章到 wizard 全树哈希（或至少 app.so+flutter_windows.dll）是纯工程补强。

### RV27-C-03 中 — build_windows.ps1 Step 5 顺序使干净机 dist 缺 driver/（存量，统一系列未修）
**【2026-12-29 复核已完成】** 已修：`build_windows.ps1` Step 5 调序，先 projectM 后 staging（提交 `74d3a87ce`；见修复总账）。
- 位置：`installer/build/windows/build_windows.ps1:745,767`、`installer/packkit/windows/cli.py:203`、`installer/packkit/staging.py:25-35`
- 证据：Step 5 先跑 `pack.py --mode staging` 补 driver/，后跑 projectm.py 落桥对；但 pack 入口对 staging 模式同样先 `check_staging` 要求 projectM 桥对在位，干净机 runner 副本无桥对（core 仅在 `AURADSP_PROJECTM_SDK` 环境变量在时才被 runner CMake 复制，该门控已废除）→ staging 补齐失败只警告、driver/ 不落位，随后桥对落盘也不再补 driver；直调 ps1 的 dist 不自包含，`-Package` 的 verify `--require-driver` 必失败。`pack --build` 路径靠打包时 `complete_payload_tree` 兜底，故发行路径未爆。
- 需 user 裁定：否——调换顺序（先 projectm 后 staging）或 staging 模式豁免桥对门，二选一工程修复。

### RV27-C-04 中 — Linux 外部 projectM SDK 与 sync 落点脱钩，且绕过 vendor 同源印章
**【2026-12-29 复核已完成】** 已修：Linux 发行强制 vendor 同源 projectM SDK（提交 `3c8be4669`；见修复总账第四轮）。
- 位置：`installer/build/linux/build.py:342,372-374`、`tools/build/sync_artifacts.py:99-100`
- 证据：`da5be12a` 后 toolchain 登记的有效外部 SDK 被优先使用并跳过 INS-10 印章/vendor 重编（只验目录布局，不验版本/来源，与 PM-NORM-1「三平台同源 vendor」相悖）；同时 sync 恒从本地 `build/projectm-sdk/linux-x64/install/lib` 拷 `libprojectM-4.so.4`——只有外部 SDK 时核心库缺失被 sync 跳过（rc=2 容忍）后 bundle 门拒包，有陈旧本地 SDK 时则桥（外部）与核心（本地旧）混配进包。
- 需 user 裁定：**是**——外部 SDK 是否允许进入发行构建（同源规范例外）须裁定；若只许本地开发用，发行路径应强制 vendor 或至少 sync 跟随同一 SDK 根。

### RV27-C-05 中 — `-NoForce` 在旧入口两处不通；Force 默认关改变直调 ps1 既有流程
**【2026-12-29 复核已完成】** 已修：`-NoForce` 薄壳/转换表补齐（提交 `74d3a87ce`；见修复总账）。
- 位置：`tools/build/windows/build_windows.ps1:19`、`installer/build/params.py:246-260`（`_OLD_SWITCH_FLAGS` 无 `-noforce`）、`installer/build/windows/build_windows.ps1:38-49,383-390`
- 证据：薄壳 param 表没有 `$NoForce`，`tools/build/windows/build_windows.ps1 -NoForce` 直接参数绑定失败；统一 CLI 旧参转换也不认 `-NoForce`（实测 `convert_old_build_args(['-NoForce'])` 原样透传后 argparse exit 2），即新引入的显式关开关在两条兼容路径上都不可用。另 `662d20f5` 后直调 ps1 默认不再自动结束占用中的 `auradsp_app.exe`，改为 Write-Error 中止（`$ErrorActionPreference=Stop`）——统一 CLI 路径自 `a6274001` 起已默认 `-NoForce` 不受影响，但直调 ps1 的既有脚本/agentd 任务若依赖自动杀进程将整轮失败，须显式加 `-Force`。
- 需 user 裁定：否（补薄壳/转换表是工程修复）；默认关本身为本轮明示变更，仅登记影响面供知会。

### RV27-C-06 中 — aidl-gen 就绪判据过弱，生成替换非原子且临时目录固定名
**【2026-12-29 复核已完成】** 已修：aidl-gen 印章就绪判定、唯一 tmp 与备份回滚替换（提交 `ededc7cd5`；见修复总账 W2）。
- 位置：`installer/build/android/build.py:264-266,290-292,322-328`
- 证据：`_aidl_gen_ready` 只要求 `gen-src` 下任意一个 `.cpp`——半成品、缺 include 头、platform-src 已更新后的陈旧生成物都判「就绪」永不重生，HAL 构建随后以编译错误或旧桩暴露；生成替换是先 `rmtree(out_root)` 再 rename（非原子，rename 失败旧生成物已毁），临时目录固定 `aidl-gen.tmp`，并发构建互相 rmtree。生成物本身不入库（`.gitignore:48-49` 含 `.tmp`，`git ls-files core/android/aidl-gen` 为空）一致性无问题，分组版本与 README §2 包→版本映射一致（media 组额外含 eraser/soundtrigger 两目录，README 未登记，见 C-14）。
- 需 user 裁定：否。

### RV27-C-07 中 — WASAPI 埋点常开进泵循环，10s 快照在 RT 路径上排序+落盘
**【2026-12-29 复核已完成】** 已修：WASAPI 埋点仅调试开关开启，快照移出泵循环（提交 `3c8be4669`；见修复总账第四轮）。
- 位置：`app/auradsp_app/lib/engine/audio_isolate.dart:5588,5784-5794`（tools 侧消费 `tools/gen/uitest/ui_perf_report.py:202-224`）、`wasapi_pump_stats.dart` `_dist/snapshot`
- 证据：埋点无调试开关门控，WasapiOut/Mirror 每轮 poll（标称 5ms）+ 每 write 都走 Stopwatch 读数与 ListQueue 环形队列；每 10s 在泵循环内同步做两次 snapshot（`summaryLine()` 内一次 + `snapshot()` 一次，各对两个 4096 环排序）+ dbgLog 文件写 + isolate send——测量本身可制造它要测的 stall。行为面只测量不改音频路径属实（不改写入量/时序决策），tools 侧 `_clean_wasapi` 对分布 dict 内容不校验、NaN `bufferMs` 可穿过（`v < 0` 为假），`--compare` 以累计计数跨时长直接比差值易误读。
- 需 user 裁定：**是**——常开还是仅调试模式开、快照是否移出泵循环，属测量口径裁定（批 I 原口径「只测量」未含常开成本）。

### RV27-C-08 中 — release `--publish` 门禁只在构建前验，发布前不复检
**【2026-12-29 复核已完成】** 已修：release `--publish` 发布前复跑 publish_gates，git status 失败按脏处理（提交 `20311cba1`；见修复总账）。
- 位置：`installer/release.py:460-475,505-515,555`
- 证据：main/干净/tag 指向 HEAD/gh 四门在预检时验一次；其后 `--build`+打包可改动工作区（生成物、l10n、预设再生等），`publish_release` 前不复检 branch/dirty/tag，脏树产物可经已通过的门禁发布；`_git` 失败返回空串使 dirty 判为干净（git 缺失时 branch/tag 门会先 FAIL 兜底，故仅 status 单独失败时漏）。另三平台分别 `--publish` 时对同一 tag `--clobber` 追加，属既定用法但无防呆提示。
- 需 user 裁定：否——发布前复跑 publish_gates 是纯工程补强。

### RV27-C-09 中 — local.properties 的 sdk.dir 转义只在 watch-dex 解，构建/打包两处不解
**【2026-12-29 复核已完成】** 已修：`local.properties` 的 `sdk.dir` 反转义在构建/签名两处统一（提交 `ededc7cd5`；见修复总账 W2）。
- 位置：`installer/build/android/build.py:139-142`、`installer/packkit/android/signing.py:289-292`，对照 `installer/build/android/build_watch_dex.py:46-55,84-85`
- 证据：Gradle 写的 `sdk.dir=C\:\\Users\\...` 带反斜杠转义，`a6274001` 给 watch-dex 补了 `_unescape_properties`，但 HAL 构建与签名侧的同名回退直接 `Path(raw)`，Windows 上该回退恒判目录不存在——「env → toolchain → local.properties」三级回退在最需要它的 Windows 机器上第三级是死的（env/toolchain 有值时被掩盖）。
- 需 user 裁定：否。

### RV27-C-10 低 — A3 状态断言由「等于录制值」弱化为「发生变化」
**【2026-12-29 复核已完成】** 已修：A3 状态断言恢复等值断言，滑块预置初态后等值（提交 `3c8be4669`；见修复总账第四轮）。
- 位置：`tools/gen/uitest/ui_case_gen.py:425,453,537-565`（`1feaf15d` 改、`6bdd5f1b` 原版为 expectParamValue）
- 证据：回放只断言操作前后参数不同——拖错方向、过冲、点到同组另一控件只要值变了就过，M-12「点空/点错也能过」的原始病灶只堵了一半；反之拖动已在端点钳制时值不变会假红。开关初态预置假设 `valueFrom` 为点按后新值（AuraSwitch 口径），对其它 switch 类控件未逐一核实。隔离解除（my_scenario 出 QUARANTINED）与生成物入库一致性本身无问题。
- 需 user 裁定：**是**——断言强度与初态反推假设是否接受，属测试口径裁定。

### RV27-C-11 低 — BOM：主 ps1 保留，但 dot-source 的 toolchain.ps1 无 BOM 含中文
**【2026-12-29 复核已完成】** 已修：`toolchain.ps1` 补 BOM（提交 `74d3a87ce`；见修复总账）。
- 位置：`installer/build/windows/build_windows.ps1:1`（BOM 在）、`tools/build/toolchain.ps1:3,73,311`（无 BOM、中文含字符串字面量）、`installer/build/windows/build_windows.ps1:93-95`（dot-source）
- 证据：迁移后权威 ps1 首字节仍为 EF BB BF，薄壳/gpu_sampler/remote_win10 薄壳为纯 ASCII 无 BOM 无碍，installer 侧 gpu_sampler 纯 ASCII、remote_win10 带 BOM；但主脚本 dot-source 的 `tools/build/toolchain.ps1` 无 BOM 且含中文字符串，PS 5.1 按系统 ANSI（GBK）解码有乱码/解析风险（存量，非本区间引入；统一入口默认走 pwsh 时不暴露，5.1 直调时暴露）。
- 需 user 裁定：否——补 BOM 与既有三脚本同规。

### RV27-C-12 低 — Android 签名 env 合成：空值不能覆盖、密码被 trim、password_cmd 重复执行
**【2026-12-29 复核已完成】** 已修：Android 签名 env 空值禁用、密码不 trim、`password_cmd` 进程内缓存（提交 `ededc7cd5`；见修复总账 W2）。
- 位置：`installer/packkit/android/signing.py:123-124,150-190,242-260`
- 证据：显式设空 env 想禁用 toolchain 签名会被当未配置回退 toolchain；四变量一律 `.strip()`，首尾带空格的密码被改义；`signing_env_detail` 内 effective+status 各算一遍、child env 再算，`*_password_cmd`（shell=True 执行 toolchain 配置命令）在一次 pack 预检中可被重复执行多次（慢命令/交互式取密时放大）。优先级 env > toolchain 本身实现属实且有单测钉住。
- 需 user 裁定：否。

### RV27-C-13 低 — `run.py build all` / `pack all` 分组语义仍是脚枪
**【2026-12-29 复核已完成】** 已修：取消 `run.py build all` / `pack all`，新增显式平台目标（提交 `18d857e00`；见修复总账第五轮与文末补记）。
- 位置：`tools/run.py:309-318,502-515`、`tools/registry.json` build/pack 组
- 证据：同名分派本身正确（无参/选项走统一入口、排除同名工具防自调用），但 `build all` 会把 build 组全部成员顺序跑一遍（Linux 上含 sync-artifacts、build-linux、build-android、build-watch-dex 等；Windows 上含 gpu-sampler/perf-regression 等需参工具必失败），`pack all` 在 Windows 上连 pack-android 一起打。文档已明示「不是统一构建」，属保留语义，仅登记误用成本。
- 需 user 裁定：**是**——是否给 build 组批量执行加护栏/改名，属入口口径裁定。

### RV27-C-14 低 — 文档/注释与实现多处脱节
**【2026-12-29 复核已完成】** 已修：文档/注释脱节项订正（提交 `74d3a87ce`、`ededc7cd5`；见修复总账）。
- 位置：`installer/packkit/windows/installer_build.py:199`（称 ps1「无 BOM」，实际有）、`installer/windows/pack.py:26`（称 staging「根 ASIO」，与 2026-12-02 布局裁定相反）、`installer/packkit/android/signing.py:78`（称 password_cmd 取 stdout 末行，实现与 toolchain.json 均首行）、`installer/packkit/linux/bundle.py:36-39`（缺桥提示仍写 `pack.sh --build`）、`core/android/README.md:23-30`（aidl 分组未登记 eraser/soundtrigger）
- 证据：均为文案层脱节，不影响执行，但会误导排障（尤其 BOM 与根 ASIO 两处与既有事故口径直接相关）。
- 需 user 裁定：否。

## 核查结论（无发现项）

1. **fixture 签名门（662d20f5）真验 .cat 签名者**：`installer/windows/tests/test_pack_fixture.py:96-111,198-207` 在 Windows 复制系统已签名二进制作 devcon，使流程越过 devcon 门（`driver_payload.py:151-179`，Valid+签名者）走到 .cat 门；断言要求输出含「签名门」，与 devcon 失败文案可区分，不是假绿。门本体 `signing.py:162-261` 逐只 .cat 验 Authenticode 状态+签名者指纹、HashMismatch 等完整性状态不放行、UnknownError/NotTrusted 须随包 .cer 指纹背书，非 Windows 正式打包直接拒绝——本区间未削弱。残余风险仅 fixture 依赖 `where.exe/cmd.exe` 在目标机签名状态为 Valid（常规成立）。
2. **packkit payload 单一真相基本成立**：portable/setup/staging 共用 `complete_payload_tree`（`payload.py:25-52`），driver/ 组装共用 `stage_driver_files` 且验最终 dest 全貌；ASIO 只进 driver/、根副本清理在位。例外见 C-03（ps1 Step 5 时序）与 driver/ 子目录陈旧件不清理（`driver_payload.py` 注释明示保留，顶层全清）。
3. **projectM 缺桥拒包未削弱**：Windows `check_staging` 桥对门、release_plan 复验、Linux bundle 必需件、Android artifacts 桥 .so 要求均在；ps1 Step 5 桥构建失败 throw、无降级。削弱面仅 C-04 的外部 SDK 来源。
4. **INS-26 印章仍在**：无印章/印章不可读/策略错配一律拒绝复用并要求 `--build-installer`（`installer_build.py:162-179`），`a6274001` 还补了 buildType 入印章与 `_installer_built` 防重复构建；覆盖面不足见 C-02。
5. **旧命令兼容大体为真**：`build-<p>`/`pack-<p>` 注册表别名、`build/pack --platform` 同名分派、旧 PS 参数（-BuildType/-Skip*/-Force/-Package/-BuildAddons 含 `:$false`）转换、tools 薄壳（ps1/bat/py）转发、pack.sh 转发、KSU zip 改名三处同步（build_module/artifacts/构建层）均核实；已删参数（pack-windows `--clean`、build `--verbose` 等）文档明示。例外见 C-05、C-13。
6. **DLL 落点/搜索顺序**：本区间新增代码未见写死系统目录落 DLL；桥/引擎落 App 同目录、驱动与 ASIO/APO 四件落 driver/、projectM 桥对落 staging 根，与裁定一致；`test_pack_fixture` 复制 System32 已签名件仅作测试夹具、不进发行载荷。资产发现为显式参数 > 标准输出目录 > 递归最新（config 维度问题见 C-01）。
7. **宿主校验与 PATH 分隔符**：`host_supports` 三端限制在构建层与 pack 入口均生效，`--help` 豁免宿主校验；`78c3816e` 把 Windows PATH 合并分隔符钉死 `;` 属实。Android HAL 前置（NDK toolchain/CMake/Ninja/aidl/CMakeLists）与 `HalUnavailable` 分级（auto 跳过、require/显式 hal 失败、编译失败不吞）实现属实，pack 预检与 release build-fixable 门接线属实；aidl-gen 生成物不入库一致（问题见 C-06）。
8. **A4 golden enforce（tools 侧）**：`6bdd5f1b` tools 侧仅 param 透传与生成器断言（见 C-10），golden 本体在 app/test 区，不在本区重复登记。


## RV27-C-13 处置补记（2026-12-27）

- 按 owner 裁定取消 `run.py build all` / `pack all`（返回 2，不再顺序跑组内全部工具）。
- 新增显式平台目标：`run.py build windows|linux|android` 与 `run.py pack windows|linux|android`，等价于 `--platform <p>`；分组保留单目标 `build <工具>` / `pack <工具>`。
- `tools/tests/test_run_behaviour.py` 已更新为拒绝 `all` + 平台目标分派回归；`README.md`、`tools/README.md` 与相关架构文档已同步。
