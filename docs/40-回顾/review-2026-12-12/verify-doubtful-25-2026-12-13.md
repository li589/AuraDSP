# 存疑 25 条复核审计（2026-12-13）


> **主代理复核（2026-12-13）**：本报告由只读子代理生成。主代理对改判的 11 条（转正 5、证伪 5、降级保留 1）以及 PLT-09、WIN-70 两处更正，逐条打开了所引源码行核对，并复跑了三项全文检索（守护进程无 `getPeerCredentials`、HAL 无调用方 uid 判定、真机留档为 SELinux Permissive），全部属实。25 条的结论已回写到各分区文件该条标题正下方。报告内行号取自 HEAD `f5ab89ac`。
- 审计对象：`docs/40-回顾/review-2026-12-12/verify-*.md` 中结论为「存疑」的条目（先读合并表，分片表 `verify-<PART>-partN.md` / `-pN.md` 仅用于交叉核对）。
- 源码基线：HEAD = `f5ab89ac`（分支 feature/linux），审查登记基线 `f40a7451`，其间 245 个提交。
- **枚举计数：共 25 个不同的存疑 ID**（12 个合并表合计：确认 980 / 误报 26 / 存疑 25 = 1031，与登记总数一致）。
- **判定分布：转正 5 / 证伪 6 / 已修复 0 / 仍存疑 14**。
- 枚举差异：无。
  - 7 个 ID 只出现在合并表（AND-01、AND-02、AND-15、ENG-24、PLG-12、PLT-09、TST2-37），原因是其分区（AND/ENG/PLG/PLT/TST2）没有分片文件；其余 18 个在分片文件中重复出现，结论与新定级同合并表一致。
  - 没有「只在分片表存疑、合并表不存疑」的 ID，也没有定级冲突。
- 级别口径：标题 `[级别]` 用复查行「新定级」（高 2 / 中 11 / 低 12）；原登记级别在条目内注明。
- 证据口径：所有 file:line 均取自 HEAD blob（工作树有他人未提交改动，含 `APP1.md`/`APP2.md`/`PLG.md`/`TST2.md` 等审查文件，未采信；原条目行号按 HEAD）。证据类别在条目内标明：① 源码；② 仓内留档的真机实测记录（`.ai/memory/*.md`、docs）；③ 固定版本 SDK 的源码或文档契约（Flutter 3.47.9 / Dart SDK 3.13.7）。
- 路径迁移：复查行写的 `windows-drivers/…` 现为 `core/desktop/windows-drivers/…`；`tools/calibration/cal2vdc.py` 现为 `tools/themes/calibration/cal2vdc.py`（`cfbcab6d`）。
- 边界：未运行任何构建、测试、驱动或需要硬件/GUI 的东西；凡需真机或外部契约才能定案的条目保留「仍存疑」并写明所需测量或裁决。没有提交信息提及这 25 个 ID 中的任何一个。

---

## AND-01 [中] Root 守望守护进程抽象 socket 无对端认证，任意本地进程可下发 start/uids/param/stop

- **【2026-12-13 已修复】**对端 uid 鉴权已落地（`PeerAuth.java` + `PROTO_VERSION` 2，dex 重建），详见 `AND.md` 本条与 `.ai/memory/2026-12-13.md`。真机未测。

- 级别：原登记 高 → 复查新定级 中（本次维持 中）。
- 原条目位置：`docs/40-回顾/review-2026-12-12/AND.md:7-13`；复查行 `verify-AND.md:8`。
- 证据摘要：守护进程以 root app_process 常驻，`new LocalServerSocket("auradsp-watch")` 后 accept 即 serve，dispatch 不查 peer credentials；命令含 start/uids/param/stop。
- 复查行依据：accept 后直接 serve、dispatch 无 `getPeerCredentials` 属实；缺真机证据证明 untrusted_app 能穿过 SELinux 连上 root 域抽象 socket（同域/已 root 进程可达已确定）。
- 缺什么证据：普通应用（untrusted_app）到 root 域抽象 socket 的可达性，即 SELinux 是否拦截。
- 判定：**转正**
- 依据：
  - ① 服务端全链路无对端判定：`app/auradsp_app/android/daemon/src/com/auradsp/watch/WatchDaemon.java:37` `private static final String SOCKET_NAME = "auradsp-watch";`；`:74` `LocalServerSocket server = new LocalServerSocket(SOCKET_NAME);`；`:84-107` accept 循环 `LocalSocket client = server.accept();` 后只有并发槽位限制即 `serve(c)`；`:158` `private void serve(LocalSocket client)`；`:189-260` `dispatch`：`case "start"` → `updateUids(cmd); startWatcher();`，`case "uids"`，`case "stop"` → `stopWatcherAndDetach(); … stopAllAndExit(300);`，`case "param"` → `core.setParam(name, value)`，`case "getparam"`。
  - ① `git grep getPeerCredentials|PEER_CRED` 在全仓 Java/Kotlin 零命中，仅 POSIX 插件宿主有 `SO_PEERCRED`，与本守护进程无关。
  - ① 客户端就在普通 App 进程内：`app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/WatchDaemonClient.kt:128` `ProcessBuilder("su", "-c", script)` 拉起守护进程；`:181-182` `s.connect(LocalSocketAddress(SOCKET_NAME, LocalSocketAddress.Namespace.ABSTRACT))`；调用方 `MainActivity.kt:441-475`（watchStart/Uids/Stop/SetParam/GetParam）。
  - ① App 是普通应用：`app/auradsp_app/android/app/src/main/AndroidManifest.xml` 无 `sharedUserId`，全仓无 priv-app 部署痕迹。
  - ② 仓内真机记录：`.ai/memory/2026-12-06.md:3`「D2 OnePlus ACE 6T / Android 16 / SELinux Permissive」；`WatchDaemon.java:23` 记真机为 ACE6T/ColorOS。即有记录的实机上 SELinux 为 Permissive，抽象命名空间又没有文件权限这道门，任何本地应用与 AuraDSP App 处于同等可达位置。
- 最小修法：`serve()` 入口校验 `client.getPeerCredentials().getUid()` 等于 App uid（守护进程启动参数带入，或按包名查 uid），不等则 `close()` 并记日志。
- 是否需 owner 裁定：否。
- 备注：未做「第三方 App 实连」的真机复现；Enforcing 设备上第三方 App 的可达性未取证。这两点不影响「无对端认证」这一缺陷成立。
- 近两日改动交集：无。`WatchDaemon.java` / `WatchDaemonClient.kt` 自基线仅 `e3a9293e`（12-11，AND-06/18/21/22）改过，未加对端认证。

## AND-02 [高] HAL 命名参数面无调用方区分：能创建 EQ 型效果的应用即可下发任意引擎参数（含脚本/文件路径类）存疑

- 级别：原登记 高 → 复查新定级 高（维持）。
- 原条目位置：`AND.md:15-21`；复查行 `verify-AND.md:9`。
- 证据摘要：效果以标准 EQ type UUID 注册；命名参数（paramId=0x100）只做长度校验便转发引擎参数面，引擎侧仅拦截几何 id；参数集含 liveprog.code 与文件路径类参数。
- 复查行依据：命名参数仅几何 id 被拦截、其余直达 `setNamedParam`；缺真机证据证明普通应用能创建该 EQ 型效果并下发 vendor 参数。
- 缺什么证据：「普通应用创建 EQ 型效果并下发 vendor 命名参数」的可达性。
- 判定：**转正**
- 依据：
  - ① 只拦几何：`core/android/hal/src/AidlEffectBase.cpp:1299-1302`
    ```cpp
    if (geometryParamKind(name.c_str()) != GeometryParamKind::kOther) {
        return applyGeometryNamedParam(name, value, vsize);
    }
    if (!mEngine->setNamedParam(name.c_str(), value, vsize)) {
    ```
  - ① 引擎侧同样只拦钉死的几何：`core/android/hal/effect/AuradspEngine.cpp:459-467`（`isPinnedGeometryId(id)` 之外直接 `setEngineParam`）。
  - ① 高权限参数在表内：`engine/engine_param_table.h:1539` `PARAM_CUSTOM("liveprog.code", set_liveprog_code, get_liveprog_code),`；`:1351` `PARAM_CUSTOM_SET_ONLY("convolver.ir.path", set_convolver_ir_path),`。
  - ① 以标准 EQ type 注册，任何应用都能按 type 命中：`core/android/hal/effect/main.cpp:19,21`（impl / type UUID）；`core/android/ksu_module/post-fs-data.sh:89`（注入 `<effect name="auradsp" … type="0bed4300-ddd6-11db-8f34-0002a5d5c51b"/>`）。
  - ① 产品自己的普通 App 进程已在走同一路径：`app/auradsp_app/android/app/src/main/kotlin/com/auradsp/app/RootEffectBridge.kt:14-17`「AudioEffect 句柄由 App 进程创建」；`:142-152` 反射构造 `ctor.newInstance(TYPE_UUID, IMPL_UUID, priority, sessionId)`（`:34`、`:37` 的两个 UUID 与 HAL 相同）；`:260-284` `setParam` 经 `setParamBytesMethod.invoke(e, area, value)`（@hide `setParameter(byte[], byte[])`）；`MainActivity.kt:393` `RootEffectBridge.attach(session, priority)`。
  - ② 真机记录：`.ai/memory/2026-12-06.md:5-8`（App 为 HEAD 构建的 0.1.0；「replayed 160/160 params」「导入的 gainControl 脚本仍生效」）。
  - ① HAL 侧无任何调用方判定：`git grep getCallingUid|AIBinder_getCallingUid|IPCThreadState` 在 `core/android/hal` 零命中，无 allowlist。
  - 推理：AuraDSP App 与任意第三方 App 在框架和 HAL 眼里同为「持 normal 权限的普通应用」，HAL 不区分调用方。既然前者可达，后者同样可达；唯一没做的是第三方 App 的实连。
- 最小修法：HAL 侧对命名参数默认拒绝脚本/路径类（`liveprog.code`、`convolver.ir.path`、`ddc.load` 等），或整体 allowlist；只经 App 自有通道（带签名校验的 token 或经守护进程）放行。binder 调用方是 audioserver，不能靠 uid 区分。
- 是否需 owner 裁定：是（allowlist 范围 = 是否允许其它应用调参）。
- 近两日改动交集：无。`AidlEffectBase.cpp` 自基线被 `3ceb1a47`（12-11，AND-03…13）与 `542d419b`（12-12 16:05）改过，命名参数转发逻辑未动。

## AND-15 [中] 描述符声明 Volume::CTRL 但 volumeStereo 只记录不路由，音量控制契约存疑

- 级别：原登记 中 → 复查新定级 中。
- 原条目位置：`AND.md:119-125`；复查行 `verify-AND.md:22`。
- 证据摘要：`flags.volume=CTRL` 而实现只存回读值；缺该 ROM/AudioFlinger 是否仍在效果外施加音量的验证记录。
- 复查行依据：声明与不路由已证实；缺真机证据：该 ROM 下框架是否因此停止外施音量。
- 缺什么证据：CTRL 声明下框架是否仍外施音量的实测记录。
- 判定：**证伪**
- 依据：
  - ① `core/android/hal/src/Exports.cpp:44` `d.common.flags.volume = Flags::Volume::CTRL;`；`AidlEffectBase.cpp:991-997` `mVolumeStereo = in_param.get<Parameter::volumeStereo>();` 并打日志 `(accepted, not routed)`；`:1130-1133` 仅回读。
  - ② 复查行说「未见」的验证记录其实在仓内：`.ai/memory/2026-10-09.md:82-85`「**volumeStereo 实测结论（13:53 用户调音量）**：framework 以线性增益下发流音量（实测 L=R=0.008→0.021…），且我们未路由时用户音量正常 ⟹ framework 侧仍在衰减，postGain 接 volumeStereo 会双重衰减。**决定：volumeStereo 永久只 log**」。
  - ① 与 AOSP 参照实现同式：`core/android/platform-src/android_hardware_interfaces/audio/aidl/default/equalizer/EqualizerSw.cpp:95`、`bassboost/BassBoostSw.cpp:74` 均 `.volume = Flags::Volume::CTRL`，而 `default/EffectContext.cpp:155-161` 也只存取 `mVolumeStereo`，process 不施加（该文件含 volume 的仅此三行）。
- 复核结论：框架仍在效果外施加音量；「CTRL + 只存不施加」正是 AOSP 默认软件效果的写法，原条目担心的「音量键失效/双重衰减」不成立。
- 需 owner 裁定：复查行标「是」，证伪后无需裁定（不需要改 Flags，也不需要路由）。
- 备注：证据类别 ②+①；未在 HEAD 重新实测，但相关代码行未变。可选加固：在 `Exports.cpp:44` 旁注明「CTRL 但不路由，依赖框架外施」。
- 近两日改动交集：无（两文件仅 12-11/12-12 的 AND 修复批改动，volume 分支未动）。

## APP1-20 [中] LiveProg 整数步进/enum 滑块拖动绕过 35ms 节流，每 tick 同步编译整段代码

- **【2026-12-13 已修复】**按修法一（并入 35 ms 节流，并取消挂起的补发）；修法二（编译移出音频 isolate）未做。详见 `APP1.md` 本条。 **【2026-12-25 已完工】** 修法二已落地（`2448ed1c`），见 [实施记录](../../90-归档/20-执行/APP1-20修法二-EEL编译移出音频isolate-实施-2026-12-25.md)。

- 级别：原登记 中 → 复查新定级 中。
- 原条目位置：`APP1.md:165-171`；复查行 `verify-APP1.md:96`。
- 证据摘要：整数步进/enum 滑块不走节流，每 tick 下发整段代码并在音频 isolate 同步编译；缺单次 EEL 编译耗时与 underrun 定量证据。
- 复查行依据：代码属实（state.dart 旧行号 1479-1512）；缺编译耗时与泵 underrun 的定量证据。
- 缺什么证据：单次 EEL 编译耗时，以及 isolate 停顿与爆音的对应关系。
- 判定：**转正**
- 依据：
  - ① 绕过节流：`app/auradsp_app/lib/core/state.dart:1447` `setLiveprogSliderVal`；`:1483-1487`
    ```dart
    if (m.enumOptions.isNotEmpty || m.step >= 1.0) {
      _sendLiveprogCodeNow(code);
    } else {
      _scheduleLiveprogCodeReload(code);
    }
    ```
    `:1492-1497` `_sendLiveprogCodeNow` 直接 `send({'cmd': 'setParamStr', 'id': ParamId.lpCode, 'text': code});`；35 ms 节流（`const throttleMs = 35;`）只在 `:1499-1516` 的 `_scheduleLiveprogCodeReload`。
  - ① 调用频率：`app/auradsp_app/lib/features/liveprog/sliders/liveprog_sliders_panel.dart:159,364` 滑块 onChanged 每 tick 调一次。
  - ① isolate 内同步编译：`app/auradsp_app/lib/engine/audio_isolate.dart:1982-1991`（HEAD）`case 'setParamStr': … final rc = AuraDspLib.setString(lib!, handle!, m['id'] as String, m['text'] as String);`。
  - ② 编译耗时（复查行缺的第一项）：`test/smoke/smoke_liveprog_race.py:4`「大脚本实测 ~38ms，用户自述可达 ≥2s」、`:121`「~227KB，实测编译 ~38ms」；`docs/30-审查/未决问题登记-2026-11-13.md:1272`「重编译墙钟 23.9ms」。
  - ② 停顿与爆音的对应（复查行缺的第二项）：`app/auradsp_app/lib/engine/audio_out/audio_out_wasapi.dart:211-216`
    ```dart
    // 40 ms shared-mode buffer (was 20 ms): the pump polls every 5 ms and
    // the engine returned 1056 frames (22 ms). A single isolate stall over
    // one period produced an audible dropout. 40 ms absorbs typical command/
    // GC jitter while keeping interaction latency far below the old ring
    // backlog. Both Initialize calls (native + requested-rate fallback) use it.
    static const int _kSharedBuffer100Ns = 400000;
    ```
  - 推理：单次编译 24–38 ms（大脚本更长）在 isolate 内同步执行，而仓内留档「一次超过一个周期的 isolate 停顿即爆音」；整数/enum 滑块每 tick 触发一次，拖动期间 isolate 被连续编译占用。
- 最小修法：整数步进/enum 的代码重写也走 `_scheduleLiveprogCodeReload`（同一 35 ms 节流）。若要保留即时性，则把 EEL 编译移出音频 isolate（影子 VM 先编译再原子换入，`smoke_liveprog_race.py` 已是此范式）。
- 是否需 owner 裁定：否。
- 备注：影响面限于「脚本以字面赋值声明滑块变量」的 int/enum 滑块。缓冲改为 40 ms 后单次编译多可被吸收，但连续拖动与 ≥2 s 级大脚本仍超一个周期；40 ms 下的可闻程度未重新实测。
- 近两日改动交集：相关但未修复。`b215d3e7`（12-13 06:34）把 WASAPI 共享缓冲 20 ms → 40 ms，提高单次停顿的容忍度，属缓解；`state.dart` 仅 12-11 的 `1b43f996` / `8ec83027` 改过，节流分支未动。

## APP1-52 [低] builtin_dirs rel 未做穿越校验，../ 可把插件扫描目录指到安装根外

- 级别：原登记 中 → 复查新定级 低。
- 原条目位置：`APP1.md:421-427`；复查行 `verify-APP1.md:128`。
- 证据摘要：rel 未校验穿越，`../` 可越出安装根；缺登记文件信任边界定案。
- 复查行依据：越界机制属实；但登记文件位于安装目录，能改它者多半已能换 DLL/插件，缺信任边界定案。
- 缺什么证据：登记文件的信任边界（是否要求登记目录必须在安装根内）。
- 判定：**证伪**
- 依据：
  - ① 代码事实成立：`app/auradsp_app/lib/core/io/builtin_dirs.dart:56-57` `out[kind] = '$baseRoot$sep${rel.replaceAll('/', sep)}';`，确无穿越校验。
  - ① 登记文件只从安装目录读：`builtin_dirs.dart:37-42`（根 = Android 覆盖值或 `'$exeDir${sep}resources'`）、`:44` `File('$resRoot${sep}builtin_dirs.json')`、`:50` `final baseRoot = Directory(resRoot).parent.path;`；`app/auradsp_app/lib/platform/platform_profile.dart:248-250` `executableDir` 即安装目录。
  - ① rel 由打包器固定生成：`installer/packkit/resources.py:30-39`（`"rel": "resources/convolver"` 等五条）；`app/auradsp_app/lib/core/io/resource_unpacker.dart:107-116`（`'rel': '$rootDirName/$kind'`）。
  - ① 「扫描目录在安装根之外」本身是产品既有能力：`app/auradsp_app/lib/core/state/state_session.dart:108-119` `addPluginScanDir(String dir)` 接受任意路径并持久化。
- 复核结论：复查行缺的「信任边界定案」由源码给出。登记文件在安装目录 resources 下，能改写它的人已具备安装目录写权限（等同可替换 DLL/插件）；而把扫描目录指到安装根外是用户经 UI 即可做的合法操作。没有被绕过的信任边界，不构成安全缺陷；`../` 校验至多是加固项。
- 需 owner 裁定：复查行标「是」；建议结案为否。若 owner 仍要限定登记目录必须在安装根内，则转为低级别加固待办（rel 规范化后做前缀校验）。
- 近两日改动交集：无（`builtin_dirs.dart` 自基线 0 提交）。

## APP1-64 [低] ASIO 参数载荷 8127B 按字母序截断丢尾，graph.order 恒最先丢

- **【2026-12-13 复核】存疑 → 确认（低）**：实测日常配置远低于上限，两套脚本各用满 64 个滑块时达到并超过；修法待裁定。详见 `APP1.md` 本条。

- 级别：原登记 中 → 复查新定级 低。
- 原条目位置：`APP1.md:517-523`；复查行 `verify-APP1.md:140`。
- 证据摘要：载荷超限按字母序截断，`graph.order` 追加最后恒最先被丢，状态层无感知；缺载荷实际大小分布。
- 复查行依据：机制属实；粗估全量约 4.6–6.9KB 未超限，缺真实镜像载荷分布。
- 缺什么证据：真实镜像载荷的实际大小分布。
- 判定：**仍存疑**
- 依据：
  - ① `app/auradsp_app/lib/engine/audio_isolate_asio.dart:33-35` `_asioParamsBytes = 8192`、`_asioParamsPayloadOffset = 64`、`_asioParamsPayloadCap = _asioParamsBytes - _asioParamsPayloadOffset - 1;`（= 8127）。
  - ① `:47-74` `serializeAsioParamPayload`：`final ids = mirror.keys.toList()..sort();`，末尾才 `parts.add('graph.order=$order');`。
  - ① `:222-234` `flushAll`：`if (bytes.length > _asioParamsPayloadCap) { … while (end > 0 && bytes[end] != 0x3B) { end--; } bytes = bytes.sublist(0, end); dbgLog('asio publisher: payload truncated to $end bytes'); }`，仅记日志。
  - 静态界（本次用只读脚本按 `engine/engine_param_table.h` 统计，未运行 App）：数值参数 187 个（float 116 / bool 40 / int 31），动态浮点族 149 个（`stereo.band1-5`、`input.balance/gain.1-8`、`liveprog.param1-64`、`liveprogmc.param1-64`）。载荷估算（上限 8127）：仅 187 数值 ≈ 3.7–5.6 KB；+16 动态 ≈ 4.0–6.1 KB；+42 动态 ≈ 4.6–7.1 KB；全部 149 动态时短浮点文本 ≈ 7.0–7.6 KB（未超），长浮点文本（≥12 字符，如 float32 展开成 double 的 `0.699999988079071`）≈ 9.2–11.3 KB（超限）。复查行的 4.6–6.9KB 没有计入长浮点文本与全量动态族。
- 需要的测量：真实会话下截断判断前的 `bytes.length` 分布。做法二选一：在 `audio_isolate_asio.dart:225-226` 加一行长度日志；或写宿主侧 Dart 单测，对全量 preset 镜像直接调 `serializeAsioParamPayload` 量长度。真实镜像可达 8127 → 转正（修法：`graph.order` 优先保留，或截断时显式报错/扩块分片）；稳定低于 8127 → 降为加固项。
- 需 owner 裁定：是（扩块/分片契约版本），待测量后。
- 近两日改动交集：无（该文件自基线 0 提交）。

## APP1-79 [中] WASAPI 格式解析不校验位深/声道掩码，非 float32/16/32 格式被按 int32 误读误写

- 级别：原登记 中 → 复查新定级 中。
- 原条目位置：`APP1.md:637-643`；复查行 `verify-APP1.md:155`。
- 证据摘要：`WavFormatEx.read` 不读 dwChannelMask/validBits/blockAlign；转换只分 float/16/其余 int32。
- 复查行依据：代码事实成立；缺共享模式 GetMixFormat 实际给出非 float32/16/32 格式的实机证据。
- 缺什么证据：共享模式下出现 float32/16/32 之外格式的实机证据。
- 判定：**仍存疑**
- 依据：
  - ① `app/auradsp_app/lib/engine/audio_out/audio_out_wasapi.dart:82-102` `WavFormatEx.read`：只取 `tag/ch/rate/bits/cbSize` 与 SubFormat 是否 float（`if (tag == 0xFFFE && cbSize >= 22)`），不读 dwChannelMask / validBits / blockAlign。
  - ① `:177-188` `_writeToDevice`：`if (mix.isFloat) {…} else if (mix.bitsPerSample == 16) {…} else { devOut.cast<Int32>()[i] = (c * 2147483647).toInt(); }`。
  - ② 仓内唯一相关记录只有一条，且是捕获端点：`docs/20-执行/VAIO捕获格式锁与麦克风音质修复-实施计划-2026-12-13.md:184`「本机实测：Windows 对 capture 端点只接受 **PCM16 48k** 设备格式…；`GetMixFormat` 仍是 `48000/2ch/float32`」。
- 需要的测量：真机/多机采集共享模式 `GetMixFormat`（若 App 走独占初始化，再加 `GetDeviceFormat`）返回的位深与 SubFormat 分布。出现 float32/16/32 之外的格式即转正（修法：init 显式校验支持集合，不支持则失败或请求可支持格式）。
- 需 owner 裁定：是（是否正式支持 24 位 packed、float64）。
- 近两日改动交集：`b215d3e7` 改了同文件的缓冲时长（20 → 40 ms），未触及格式解析。

## APP1-99 [低] MilkDrop 用户/内置绝对路径随预设导出，未统一转 builtin: 可移植引用

- 级别：原登记 低 → 复查新定级 低。
- 原条目位置：`APP1.md:791-797`；复查行 `verify-APP1.md:175`。
- 证据摘要：预设/会话边界未统一把 MilkDrop 路径转 `builtin:` 可移植引用；缺预设携带 MilkDrop 选择的口径定案。
- 复查行依据：内置半已中和（选择时转 builtin:，存量死路径自愈）；余用户文件绝对路径随预设导出，是否应携带及形态无定案。
- 缺什么证据：预设是否携带 MilkDrop 选择及其形态的产品口径。
- 判定：**仍存疑**
- 依据：
  - ① 内置半已中和：`app/auradsp_app/lib/features/visualizer_page.dart:609-617` `preset.isBuiltin && root != null ? (MilkdropPreset.portableRefFor(preset.filePath, root) ?? preset.filePath) : preset.filePath`；`app/auradsp_app/lib/features/visualizer/plugins/milkdrop_preset.dart:184` `portableRefFor`；存量死路径自愈 `visualizer_page.dart:303-315`。
  - ① 用户文件半仍在：`visualizer_page.dart:357-359` `milkdropPresetPath: path`、`:402-407` `milkdropPresetPath: presets.first.filePath`（绝对路径）；随参数表原样导出：`app/auradsp_app/lib/core/param_schema.dart:1811-1819` `vizMilkdropPresetPath`（string，getter 原样返回）。
- 需要的裁决：预设是否携带 MilkDrop 选择；若携带，用户文件取什么形态（只存文件名并提示重选 / 不携带 / 保持绝对路径）。这是产品口径，源码无法定案。
- 需 owner 裁定：是。
- 近两日改动交集：`9631761a` 只改了 `visualizer_page.dart:173` 一处（UI 录制），未触及路径持久化。

## APP1-124 [低] ASIO telemetry version>4 整块拒绝并报 absent

- 级别：原登记 低 → 复查新定级 低。
- 原条目位置：`APP1.md:968-973`；复查行 `verify-APP1.md:200`。
- 证据摘要：版本高于已知即整块拒绝，新驱动旧 App 时误报 DAW 缺席；缺 v5 只追加承诺。
- 复查行依据：属实；缺 v5 只追加承诺，无法判拒绝是缺陷还是安全口径。
- 缺什么证据：telemetry 版本「只追加、读方向前兼容」的成文契约。
- 判定：**仍存疑**
- 依据：
  - ① `app/auradsp_app/lib/engine/audio_isolate_asio.dart:332-336` `if (magic != _asioTelemetryMagic || version < 1 || version > 4) { return null; }`
  - ① `core/desktop/windows-drivers/04_asio_driver/AsioDriverShared.h:40` `#define ASIO_DRIVER_TELEMETRY_VERSION 4u`；`:131-146` 的 static_assert 钉死 `spectrum == 264u`、`eqInSpectrum == 392u`（v2）、`peakInCh == 520u` / `peakOutCh == 552u`（v3 尾部）、`requestSeq == 584u`（v4 尾部），历史上是尾部追加。
- 复核结论：v2→v3→v4 确为尾部追加（可引），但仓内没有任何「v5 只追加、读方须向前兼容」的成文承诺；读方整块拒绝是否符合契约无法由源码判定。
- 需要的裁决：确认 telemetry 版本契约。若承诺只追加 → 转正（读方对 `version > 已知` 按已知前缀解析而非报 absent），并在 `AsioDriverShared.h` 写明；若不承诺 → 现状是安全口径，结案。
- 需 owner 裁定：是。
- 近两日改动交集：无（两文件自基线 0 提交）。

## APP2-154 [中] 键盘监听不判页面激活，保活页可能在其它页面响应 F11/Esc（存疑）

- 级别：原登记 中 → 复查新定级 中。
- 原条目位置：`APP2.md:1153-1156`；复查行 `verify-APP2.md:162`。
- 证据摘要：`KeyboardListener` autofocus 且 `_handleKeyEvent` 不查 active；是否实际发生取决于 shell 焦点管理。
- 复查行依据：handler 不查 active 且 autofocus；缺 IndexedStack 保活时焦点是否被 shell 收走的实证。
- 缺什么证据：页面切走后键盘焦点是否离开该页。
- 判定：**证伪**
- 依据：
  - ① 代码事实成立：`app/auradsp_app/lib/features/visualizer_page.dart:464-478` `_handleKeyEvent` 不查 `active`；`:513-516` `KeyboardListener(focusNode: _focusNode, autofocus: true, onKeyEvent: _handleKeyEvent, …)`。
  - ① 页面唯一宿主是 IndexedStack：`app/auradsp_app/lib/features/shell.dart:367-384` `IndexedStack(index: page.index, children: [for … TickerMode(enabled: i == page.index, child: _PageTransitionChild(active: i == page.index, child: …))])`；全仓 `VisualizerPage(` 只在 `shell.dart:210` 构造，`IndexedStack(` 只此一处；`shell.dart` 无手工焦点管理（无 `Focus(`/`requestFocus`）。
  - ③ 所钉 SDK 的实现源码（Flutter 3.47.9）：`packages/flutter/lib/src/widgets/indexed_stack.dart:104-110`
    ```dart
    final wrappedChildren = List<Widget>.generate(children.length, (int i) {
      final isSelected = i == index;
      return _VisibilityScope(
        isVisible: isSelected,
        child: ExcludeFocus(excluding: !isSelected, child: children[i]),
      );
    });
    ```
    `focus_scope.dart:992-1001` ExcludeFocus 即 `Focus(canRequestFocus: false, skipTraversal: true, includeSemantics: false, descendantsAreFocusable: !excluding, child: child)`，文档 `:970-972`「If any descendants are focused when this is set to true, they will be unfocused.」；`focus_manager.dart:544-545` `bool get canRequestFocus => _canRequestFocus && ancestors.every(_allowDescendantsToBeFocused);`，`:597-599` `if (!value && hasFocus) { unfocus(…) }`。
- 复核结论：复查行缺的「焦点是否被收走」由所钉版本回答。IndexedStack 自带 `ExcludeFocus`：切走时后代焦点被解除，被排除期间 `autofocus: true` 与 `requestFocus()` 都取不到焦点，键盘事件到不了 `_handleKeyEvent`；回到页面时 `visualizer_page.dart:154-161` 重新 `requestFocus()`。
- 需 owner 裁定：否。
- 备注：证据类别 ③（SDK 实现源码，非仅文档）。若将来把页面移出 IndexedStack（如改 Navigator 路由），需重新评估。
- 近两日改动交集：`9631761a` 改了 `shell.dart`（217、750–1405 行段）与 `visualizer_page.dart:173`，未触及 IndexedStack 与 KeyboardListener。

## ENG-24 [低] geometry reset 请求在代际竞态下可被丢弃（存疑）

- **【2026-12-13 已修复】**按修法 (a) 写成契约并加契约测试（178 checks）；修法 (b) 未做。详见 `ENG.md` 本条。

- 级别：原登记 低 → 复查新定级 低。
- 原条目位置：`ENG.md:190-196`；复查行 `verify-ENG.md:32`。
- 证据摘要：claim 先 exchange 取走，claimed≠active 再 CAS 放回；放回窗口内被新请求覆盖则旧 claimed 丢弃；若宿主长期按旧代 process，reset 永不执行。
- 复查行依据：机制属实；是否构成问题取决于宿主是否保证新代必然激活，缺宿主契约证据。
- 缺什么证据：宿主是否保证请求新代后必然激活新代。
- 判定：**转正**（机制修正）
- 依据：
  - ① claim：`engine/geometry_snapshot.h:108-122`，`claimed = reset_request.exchange(0, …)` 后 `if (active_generation != 0 && claimed == active_generation) return true;`，否则 CAS 放回。
  - ① 非几何重置绑到 pending 代：`engine/chain/engine_chain.cpp:316-321` `if (target_generation == 0) { target_generation = h->pending_generation…; if (target_generation == 0) target_generation = h->active_generation…; } h->reset_req.store(target_generation, …);`；调用点 `engine/engine_param_table.h:207`（`hook_spatial_enable`）、`:218`（`hook_spatial_binaural`）。
  - ① RT 只消费 active 代：`engine/auradsp_engine.cpp:461-462` `if (claim_geometry_reset(h->reset_req, active.generation)) reset_channel_state_rt(h);`；宿主可停留旧代：`:437-441`，expected 等于 active 即保留。
  - ① 宿主契约（复查行缺的证据）：`engine/auradsp_engine.h:218-222`「引擎只处理 expected：它等于 active 时保留该代（即使期间到达新 pending），或等于 pending 时先激活该代。」契约明确允许宿主长期不激活新代。
  - ① 既有测试钉死该语义：`engine/tests/geometry_atomic_test.cpp:578-581` `std::atomic<uint64_t> reset{8}; Check(!claim_geometry_reset(reset, 7) && reset.load(…) == 8, "reset for a future generation is restored, not consumed early");`
- 机制修正：原登记的「CAS 放回失败丢旧请求」本身无害。CAS 失败必因控制侧刚写入更新的请求，被丢弃的旧值已被取代。真正的缺口是确定性的、不需要竞态：pending 已发布而宿主仍按旧代处理时，非几何重置被绑到 pending 代，RT 只消费 active 代，该重置在宿主采纳新代之前永不执行。
- 最小修法：二选一。(a) 在 `auradsp_engine.h` 写明「request 后宿主应在下一块以 expected=pending 或 NULL 处理」，把现行为钉为契约；(b) 给 `reset_req` 加非几何标记位（或第二个槽），RT 对非几何重置不分代立即消费，且不覆盖 pending 代的几何重置。不能简单改成绑定 active：单槽下会冲掉 pending 代的几何重置。
- 是否需 owner 裁定：否（(a)/(b) 均可，建议先 (a)）。
- 备注：现网宿主都在下一块采纳。HAL 在 `core/android/hal/effect/AuradspEngine.cpp:306-338` request 后即更新 `mPinned`；Dart isolate 走 `auradsp_process`，`auradsp_engine.cpp:450-456` 在 expected 为空时直接采纳 pending。暴露窗口 ≤ 1 块，缺陷在引擎对外契约层。
- 近两日改动交集：无。`geometry_snapshot.h`、`geometry_atomic_test.cpp` 自基线 0 提交；`engine_chain.cpp` / `auradsp_engine.cpp` / `auradsp_engine.h` 仅被 12-11 的 ENG-08/09/10/11/16、PLT-01 修复批改过，reset 绑定与 claim 逻辑未动。

## INS-61 [中] 卸载数据根整目录递归删除不查 reparse，安装目录内链接实体不清理（原 C-17）

- **【2026-12-13 已修复】**保留的「链接残留」半已补 `Link` 分支并补上 Windows 运行时验证（5 例）。详见 `INS.md` 本条。

- 级别：原登记 中 → 复查新定级 中。
- 原条目位置：`INS.md:512-518`；复查行 `verify-INS.md:140`。
- 证据摘要：数据根被预置为 junction 时 `delete(recursive:true)` 会跟随删除目标；安装目录枚举只处理 File，链接实体永不删除。
- 复查行依据：链接实体不清理一节源码确凿；junction 被跟随删除一节取决于 Dart/Windows 对 reparse 的语义，缺真机 junction 复现。
- 缺什么证据：Dart/Windows 下递归删除对 reparse point 的语义。
- 判定：**证伪**（「误删」半）；「链接残留」半成立，建议整条降为 低 保留
- 依据：
  - ① 数据根删除仍在：`installer/windows/custom_installer/wizard/lib/src/engine/install_engine.dart:1607-1621` `if (!keepData) { for (final d in dataRoots) { … if (await target.exists()) await target.delete(recursive: true); } }`（`dataRoots` 为 `%APPDATA%\AuraDSP`、`%LOCALAPPDATA%\AuraDSP`）。
  - ③ 所钉 SDK 的文档契约（Dart SDK 3.13.7，随 Flutter 3.47.9）：`bin/cache/dart-sdk/lib/io/directory.dart:289-292`「Links are not followed when deleting recursively. Only the link is deleted, not its target. This behavior allows [delete] to be used to unconditionally delete any file system object.」
  - ① 链接残留半：`install_engine.dart:1559`「6) 文件：按清单分类逐文件删除，不再整目录 delete(recursive)。」；`:1570-1571` `await for (final e in dir.list(recursive: true, followLinks: false)) { if (e is File) allFiles.add(e);`；`:1671-1689` `_pruneEmptyDirs` 只收 `if (e is Directory) dirs.add(e);` 再 `await d.delete();`。
- 复核结论：复查行缺的语义由项目所钉 SDK 的契约给出。递归删除不跟随链接、只删链接本身，「数据根被预置为 junction 即误删目标」不成立。但安装目录枚举只处理 File/Directory、Link 实体永不删除并导致根目录静默删不掉一节成立（复查行已认「源码确凿」）。
- 需 owner 裁定：否。建议把本条由「存疑·中」改记为「确认·低」，只保留链接残留半（修法：枚举补 `Link` 分支，`_pruneEmptyDirs` 一并删 Link）。
- 备注：证据类别 ③（文档契约）。VM 的原生实现不在本机 SDK 内，未做 Windows 运行时验证；如需零疑义，一条「`mklink /J` 后 `Directory.delete(recursive: true)`」的真机用例即可。
- 近两日改动交集：`4ba340cf`（12-12 14:10）与 12-11 的 `240e5945` / `60758efa` 改过本文件（INS-62 junction 守卫、清单逐文件删除），数据根 `delete(recursive: true)` 与 Link 分支未动。

## PLG-12 [低] 毒化泵被新泵替换后同 DLL 出现两条 main 线程；acquire 持注册表锁启动线程

- 级别：原登记 中 → 复查新定级 低。
- 原条目位置：`PLG.md:106-112`；复查行 `verify-PLG.md:23`。
- 证据摘要：abandoned 泵仍有实例持有时新建泵并覆盖注册表，破坏「同模块单 main 线程」不变量；`start()` 在 `s_registryMutex` 内，阻塞所有模块 acquire。
- 复查行依据：「两条 main 线程并发」被部分反证；残余仅换线程的亲和性破坏（明示有意）与持注册表锁 start 最长约 2s，缺插件实测。
- 缺什么证据：真实插件在「挂死→换泵」后的行为，以及持锁启动的实际阻塞时长。
- 判定：**仍存疑**
- 依据：
  - ① 有意设计：`engine/plugins/platform/win32/module_pump.h:44`「abandoned（毒化/停失败）的泵永不被 registry 复用，新实例建新线程。」
  - ① 持锁启动：`:53-74` `acquire` 在 `std::lock_guard<std::mutex> lock(s_registryMutex);` 内调用 `raw->start()`；`:213-227` `start()` 等 ready 最多 `200 × Sleep(10)` = 2000 ms。
  - ① 崩溃毒化路径线程会退出：`:269-273` `drainTasks(); if (m_abandoned…) break;`；`:308-315` SEH 捕获后置 abandoned。
  - ① 挂死路径可与旧线程并存：`:242-249` 等 3 s 超时后 `m_detached = true; m_thread.detach();`，旧线程仍挂在插件代码里，此后新 `acquire` 建新线程。
- 复核结论：复查行「stop 超时置 abandoned 时已无持有者」属实。残余两点都无法仅凭源码定罪：(1) 挂死的旧线程若日后从插件代码返回，会与新泵线程并发执行同 DLL 代码，需真实插件复现；(2) 持注册表锁的时长是线程启动耗时，2 s 只是启动失败时的上界，是否实际拖住其它模块加载需实测。
- 需要的测量：选一个假设主线程亲和的插件（JUCE 系），构造「任务超时 → 挂死 → 新实例加载」，观察两条线程是否并发进入插件代码及是否崩溃；同时在 `acquire` 前后打点，量 `start()` 实际耗时分布。
- 需 owner 裁定：是（毒化后新实例语义：拒绝 / 等待 / 换线程）。
- 近两日改动交集：相关但未修复。`939d4fc7`（12-11，PLG-01/02/37）把 `stop()` 串行化并记住 detach（`:231-249`），`024c54f6` 改了生命周期；abandoned 泵不复用的策略未变。

## PLT-09 [低] （存疑）Windows gmem VEH 区域表上限 64，超限后 VM 分配静默失败

- **【2026-12-13 复核】存疑 → 确认并已修复**：实测更正两处口径（每台引擎最多 4 个区而非 6；满表的真实表现是宿主进程访问违例而非静默失败）。P-087 + P-088，详见 `PLT.md` 本条。

- 级别：原登记 中 → 复查新定级 低。
- 原条目位置：`PLT.md:71-77`；复查行 `verify-PLT.md:15`。
- 证据摘要：每引擎 stereo 3 槽 + MC 3 槽 VM，多引擎同进程可逼近或超过 64 区；超限表现为静默 NULL。
- 复查行依据：上限与静默 NULL 属实；但称「MC 宿主在产品路径从不 load（仅 probe）」，每引擎至多 3 区、9 引擎 27 区。
- 缺什么证据：同进程实际 gmem 区峰值计数。
- 判定：**仍存疑**（复查行的「每引擎 3 区」口径有误，阈值应下调）
- 依据：
  - ① 上限与静默失败：`engine/legacy/jdsp/Effects/aura_eel_ram.c:24` `#define AURA_RAM_MAX_REGIONS 64`；`:99-103` `if (g_region_count >= AURA_RAM_MAX_REGIONS) { … VirtualFree(base, 0, MEM_RELEASE); return NULL; }`。
  - ① 区按 VM 惰性分配、VM 释放时归还：`engine/legacy/jdsp/Effects/eel2/nseel-compiler.c:9147-9149` `if (!ctx->ram_state) ctx->ram_state = (float*)aura_eel_ram_alloc();`（经 `eel2/ns-eel-int.h:147` `#define EEL_RAM(c) NSEEL_VM_getram((NSEEL_VMCTX)(c))`，脚本用到 gmem 才分配）；`:9199` `aura_eel_ram_free(ctx->ram_state);`。
  - ① 每引擎 VM 上限是 6 而非 3。stereo 3 槽：`engine/legacy/jdsp/jdsp_header.h:546` `#define AURA_LIVEPROG_SLOTS 3`、`engine/legacy/jdsp/Effects/liveprogWrapper.c:137-138`。MC 3 槽：`engine/dsp/dsp_mc_liveprog.cpp:27` `constexpr int kMcSlots = 3;`、`:285` 逐槽 `mc_slot_init_vm`、`:102` `s->vm = NSEEL_VM_alloc();`。而且产品引擎每台都建 MC 宿主：`engine/auradsp_engine.cpp:319` `h->mc_lp = mc_liveprog_create(sample_rate, h->channel_count.load());`。复查行「MC 宿主产品路径从不 load」与源码不符。
  - ① 同进程引擎数：VB 插件 `kMaxGroups = 8`（`core/desktop/windows-drivers/02_voicemeeter_client/VmPumpCore.h:105`；`VmAudioCallback.cpp:329-339` 每组建一台），上限 8 × 6 = 48 区。APO 宿主每个 APO 实例一台引擎（`core/desktop/windows-drivers/03_system_apo/AuraApo.cpp:53`、`ApoEngineHost.cpp:483`），但先经 `ClaimSeat()`（`ApoEngineHost.cpp:261-280`，每个 telemetry 块单座位，占不到座不建引擎），而块按端点分（`:184-196`）。所以 audiodg 内引擎数等于装了 APO 的端点数，取决于机器，仓内没有常量上界。
- 复核结论：满载阈值是「同进程 ≥ 11 台引擎、每台 6 槽都编译过 gmem 脚本」，不是复查行写的 21 台。只有 VB 时 48 区够不到上限；APO 全端点安装的机器端点数不受约束，无法用静态界证伪。
- 需要的测量：在 `aura_eel_ram_alloc` 加峰值计数并在上限处留可诊断错误，于「VB 8 组 + 多端点 APO + 全槽 gmem 脚本」的最坏配置下读峰值。峰值低于 64 即可降为加固项。
- 需 owner 裁定：否。
- 近两日改动交集：无（`aura_eel_ram.c` 仅 `f86a6c93`，12-11，POSIX 分支 PLT-08）。

## TLS-149 [低] cal2vdc 只在 44.1k 拟合校验，48k 响应从未核对

- **【2026-12-13 复核】存疑 → 确认并已补核对**：「48k 系统性不准」的影响假设证伪；换算器补 48k 回读与报告列。阈值与双采样率拟合待裁定。详见 `TLS.md` 本条。

- 级别：原登记 中 → 复查新定级 低。
- 原条目位置：`TLS.md:1231-1237`；复查行 `verify-TLS.md:247`（附注 `:436`）。
- 证据摘要：拟合与校验只在 44.1kHz 做，48kHz 下响应偏差从未核对。
- 复查行依据：48k 系数逐采样率重算非复用，偏差量级未证显著；缺真实曲线在 48k 的偏差量级与可接受阈值裁定。
- 缺什么证据：真实校准曲线在 48k 的偏差量级，以及可接受阈值。
- 判定：**仍存疑**
- 依据：
  - ① `tools/themes/calibration/cal2vdc.py:53` `TARGET_RATES = (44100, 48000)`；`:288-304` `build_vdc_text` 对 `for fs in TARGET_RATES:` 逐采样率以同一 (gain, fc, q) 重算 peaking 系数，48k 不复用 44.1k 系数。
  - ① 拟合与回读校验只用首采样率：`:429` `build_target(freqs, mags, TARGET_RATES[0])`；`:430` `fit_peaks(grid, target, fit_w, TARGET_RATES[0], nsec, max_gain)`；`:447-453` 回读 `sos_cascade_db(grid, TARGET_RATES[0], parsed[TARGET_RATES[0]])`。
  - ① 仓内唯一报告 `assets/ddc/Microphone Calibration/conversion_report.csv`（8 条库文件）只有 44.1k 的 `rms_db` / `data_rms_db` / `max_err_db` 与 `parsed_44k_48k` 列，没有 48k 偏差列；`.vdc` 库本体不在仓内。
- 需要的测量与裁决：(1) 纯计算测量，不需要硬件。对 8 条真实库曲线，用 44.1k 拟合出的 (gain, fc, q) 在 48k 网格上对源曲线求偏差（≤10k / 16k / 20k 分段），写入 conversion_report。(2) owner 给出可接受阈值；复查行附注的合成曲线参考是 ≤10 kHz 最大 0.11 dB、16 kHz 0.40 dB、20 kHz 0.81 dB。
- 需 owner 裁定：是（拟合口径）。
- 近两日改动交集：无（仅 `cfbcab6d` 12-12 目录搬迁；`201e992e` 12-11 的 TLS-145/148/166/168/169/171 未涉及 48k 校验）。

## TST2-37 [低] 若干数值/计数断言过宽（存疑，收紧目标需裁定）

- 级别：原登记 低 → 复查新定级 低。
- 原条目位置：`TST2.md:299-305`；复查行 `verify-TST2.md:45`。
- 证据摘要：CAVA 平坦比 ±33%、直通只查 |g|<0.5dB、EQ 只查 maxGain>4 不查峰位、回放只查总数与 2 个 id、图标数只查 ≥5。
- 复查行依据：容差确实宽，但多处与注释预期量级一致；缺 owner 收紧目标值。
- 缺什么证据：各断言应收紧到多少的目标值。
- 判定：**仍存疑**
- 依据（HEAD 现状，均未收紧）：
  - ① `app/auradsp_app/test/cava_feature_engine_test.dart:35-36` `expect(ratioHigh, inInclusiveRange(0.75, 1.33));`、`expect(ratioTop, inInclusiveRange(0.75, 1.33));`
  - ① `chain_spectrum_analyzer_test.dart:59` `expect(g.abs(), lessThan(0.5));`；`:125` `expect(res.minGain, greaterThan(4.0));`；`:158` `expect(res.maxGain, greaterThan(4.0));`
  - ① `debug_trace_test.dart:27` `expect(lines, isNotEmpty);`；`:51` `expect(t.ackCount, greaterThanOrEqualTo(1));`
  - ① `android_root_param_route_test.dart:97-100` `expect(root.paramCalls.length, greaterThan(20));`，另只断言含 `bass.enable`、`tube.enable`。
  - ① `about_page_test.dart:71` `expect(count, greaterThanOrEqualTo(5),`
- 需要的裁决：各断言的目标值（平坦比容差、峰位、回放 id 全集、图标数等于分类数）由 owner 给出；源码无法判定是缺陷还是有意量级。
- 需 owner 裁定：是。
- 近两日改动交集：`9631761a` 改了 `debug_trace_test.dart`（UI 录制），上述断言未动；其余文件仅 12-11 / 12-12 早些的提交改过。

## WIN-05 [高] VAIO 控制设备未钩 READ/WRITE 等 MajorFunction，IRP 落入 PortCls 分发（存疑，需真机验证）

- 级别：原登记 高 → 复查新定级 高。
- 原条目位置：`WIN.md:43-49`；复查行 `verify-WIN.md:58`。
- 证据摘要：只覆写五类 MajorFunction；控制设备扩展 0、SDDL 允许 IU 打开；Create 内即清 DO_DEVICE_INITIALIZING，分发覆写在其后。
- 复查行依据：属实；PortCls 对外来 DEVICE_OBJECT 是否验身份/蓝屏缺真机证据。
- 缺什么证据：PortCls 分发对「非其创建的设备对象」的行为（外部契约）。
- 判定：**仍存疑**
- 依据：
  - ① `core/desktop/windows-drivers/01_vaio_driver/src/Driver.cpp:118-121` `PcInitializeAdapterDriver(…)`；`:133` `ntStatus = AuraControlDevice_Create(DriverObject);`；之后 `:143-147` 才覆写 `IRP_MJ_PNP / CREATE / CLOSE / CLEANUP / DEVICE_CONTROL` 五项，READ / WRITE / POWER 等仍走 PortCls。已钩的五项按设备身份分流（`Driver.cpp:198-209`：控制设备走自有分发，否则 `PcDispatchIrp`）。
  - ① `…/src/ControlDevice.cpp:130` SDDL `L"D:P(A;;GA;;;SY)(A;;GA;;;BA)(A;;GRGWGX;;;IU)"`（IU 可开）；`:132-141` `IoCreateDeviceSecure(DriverObject, 0, …)`（扩展大小 0）；`:281` `g_pControlDeviceObject->Flags &= ~DO_DEVICE_INITIALIZING;` 在 Create 内执行，早于 `Driver.cpp:143-147` 的分发覆写，存在 CREATE 窗口期。设备名 `\\Device\\AuraVaioControl`（`core/desktop/windows-drivers/common/AuraVaioIpc.h:35-36`）。
- 复核结论：代码事实与基线完全一致（`Driver.cpp` 自基线 0 提交）。缺的是外部契约：PortCls 分发收到外来 DEVICE_OBJECT 时是返回 `STATUS_INVALID_DEVICE_REQUEST` 还是解引用空扩展。仓内没有 WDK 文档或头文件证据，也没有真机 ReadFile/WriteFile 记录。
- 需要的测量：真机从普通用户进程对控制设备发 `ReadFile` / `WriteFile` / 未知 IOCTL，看返回值与是否 BugCheck（建议同时开 Driver Verifier）；或查 WDK 文档中 PortCls 分发对未知设备对象的行为。
- 可选的防御性修法（不依赖验证，S 级）：覆写全部 MajorFunction 到统一分发（控制设备返回 `STATUS_INVALID_DEVICE_REQUEST`，否则 `PcDispatchIrp`），并把分发覆写移到 `AuraControlDevice_Create` 之前。
- 需 owner 裁定：否。
- 近两日改动交集：无（`Driver.cpp` 0 提交；`ControlDevice.cpp` 的 WIN-21 与 `9631761a` 改动未触及创建与分发）。

## WIN-22 [中] VAIO SetFormat/SetState/FreeAudioBuffer 与 GetPosition 共享成员无锁（存疑）

- 级别：原登记 中 → 复查新定级 中。
- 原条目位置：`WIN.md:185-191`；复查行 `verify-WIN.md:75`。
- 证据摘要：SetFormat 改 BlockAlign/BytesPerSecond、Clock.Start 与 m_KsState 写、FreeAudioBuffer 置空 m_pDmaBuffer 均在 PositionLock 外，GetPosition 在锁内读。
- 复查行依据：属实；PortCls 是否串行化 SetFormat/Free 与 GetPosition 缺外部契约证据。
- 缺什么证据：PortCls 对这些流方法的串行化保证。
- 判定：**仍存疑**
- 依据（HEAD 行号）：
  - ① `…/src/MiniportWaveRTStream.cpp:220-229` 注释承认运行中原地换格式是真实路径（「the audio engine can also renegotiate in place on a running stream」）。
  - ① `SetFormat :204-282`：`m_ulBlockAlign = wfx->nBlockAlign; m_ulBytesPerSecond = wfx->nAvgBytesPerSec;`（`:277-278`）在 `m_PositionLock` 外。
  - ① `SetState :284-359`：`m_Clock.Stop(qpc.QuadPart);`（`:307`、`:330`）、`m_Clock.Start(qpc.QuadPart);`（`:336`）、`m_KsState = State;`（`:356`）在锁外。
  - ① `GetPosition :431-458`：`:444` `KeAcquireSpinLock(&m_PositionLock, &oldIrql);` 后读 `m_KsState`（`:446`）并 `AdvanceAndCopyLocked`。
  - ① `FreeAudioBuffer :550-597`：`UnmapAllocatedPages(m_pDmaBuffer, …)`（`:566`）、`m_pDmaBuffer = NULL;`（`:595`）在锁外。
- 复核结论：代码事实未变；复查行缺的 PortCls 串行化契约，仓内仍没有。
- 需要的证据/测量：WDK WaveRT 文档中属性/状态请求与流位置的同步保证；或在各写点与 `GetPosition` 加并发打点做真机格式切换复现。防御性修法（S 级）：成员更新纳入 `m_PositionLock`。
- 需 owner 裁定：否。
- 近两日改动交集：`e37bebdb`（12-13 05:58，WIN-21）改了本文件 Init/SetFormat 的捕获校验分支，未触及锁范围。

## WIN-25 [中] VAIO DriverUnload 在任意进程上下文 MmUnmapLockedPages 并释放环（存疑）

- 级别：原登记 中 → 复查新定级 中。
- 原条目位置：`WIN.md:209-215`；复查行 `verify-WIN.md:78`。
- 证据摘要：Destroy 发现映射仍在直接 `MmUnmapLockedPages`，Unload 通常在 System 上下文，`__try` 兜不住；随后释放环/MDL，读写路径无引用计数同步。
- 复查行依据：属实；但映射存活意味着句柄未关、驱动通常不可卸载，触发面是否可达缺真机证据。
- 缺什么证据：映射存活时驱动能否被卸载。
- 判定：**仍存疑**
- 依据：
  - ① `Driver.cpp:164-175` `DriverUnload` → `AuraControlDevice_Destroy(DriverObject);`
  - ① `ControlDevice.cpp:289-335` `AuraControlDevice_Destroy`：`MmUnmapLockedPages(g_pMappedUserAddress, g_pRingMdl);`（`:305`）、`MmUnmapLockedPages(g_pProcMappedUserAddress, g_pProcRingMdl);`（`:325`），只有 `__try` 兜底，没有进程上下文判定；对照 `:431-433` 的 Cleanup 路径有 `g_pMappedProcess == currentProc` 判定。随后 `IoFreeMdl`（`:339`、`:353`）、`ExFreePoolWithTag(g_pRingBuffer…)`（`:359`）。
  - ① `ControlDevice.cpp:56-59` 的注释只约束 IRQL（不得在 DISPATCH_LEVEL 自旋锁内调用），未约束进程上下文。
- 复核结论：代码事实未变。仓内没有任何 DriverUnload / 强制卸载的实测记录（`git grep DriverUnload|NtUnloadDriver|强制卸载` 在 docs 与 `.ai` 只命中审查文件本身）。
- 需要的测量：真机保持控制句柄与环映射存活时尝试卸载（`sc stop`、`pnputil /restart-driver` 或卸载器路径），确认 I/O 管理器是否拒绝卸载；若可卸载，观察是否 BugCheck。防御性修法（S 级）：Destroy 中映射非空只记账不解映射（进程退出由 MM 回收），或 `KeStackAttachProcess` 到持有者后再解映射。
- 需 owner 裁定：否。
- 近两日改动交集：无（`9631761a` 只改了 `WriteRenderSamples` 的溢出裁剪，Destroy 未动）。

## WIN-26 [低] VAIO legacy 轨 NonPagedPool 可执行池 + MdlMappingNoExecute 在 Win7 语义（存疑）

- 级别：原登记 中 → 复查新定级 低。
- 原条目位置：`WIN.md:217-223`；复查行 `verify-WIN.md:79`。
- 证据摘要：legacy 用 NonPagedPool（Win7 可执行）分配环并映射用户态；`MdlMappingNoExecute` 为 Win8+ 标志，Win7 语义未交代。
- 复查行依据：属实；但 legacy 驱动不进发行包，且是否仍在支持矩阵需裁定。
- 缺什么证据：legacy 轨是否仍在支持矩阵。
- 判定：**证伪**（发行包口径；legacy 轨若入发行包则复活）
- 依据：
  - ① `…/src/NewDelete.h:36-53`：现代分支 `ExAllocatePool2(Flags, NumberOfBytes, Tag)`；legacy 分支注释「NonPagedPool (not NonPagedPoolNx) is deliberate: the NX pool type only exists from Windows 8 on, and this branch is the Win7-class one.」，用 `ExAllocatePoolWithTag(… ? PagedPool : NonPagedPool, …)`。
  - ① `…/src/AuraPoolCompat.h:12-15`：modern = WDK 28000 + VS2026，TargetVersion=Windows10（NTDDI 0x0A000012）；legacy = EWDK 19041 + VS2019，TargetVersion=Windows7。
  - ① `ControlDevice.cpp:616-622`、`:790-796` `MmMapLockedPagesSpecifyCache(… NormalPagePriority | MdlMappingNoExecute)`。
  - ① 发行包不含 legacy：`installer/packkit/windows/driver.py:38-39` `parents = {sysfile.parent for sysfile in DRIVER_SRC_ROOT.rglob("*.sys") if "legacy" not in sysfile.parts}  # legacy 驱动不进发行包`。legacy 只由开发脚本构建和安装（`core/desktop/windows-drivers/01_vaio_driver/build_drivers.ps1:69`、`install_driver.ps1:84`）。
- 复核结论：发行产物恒为 modern 轨（NX 池，且 `MdlMappingNoExecute` 在其目标系统上有效）。「Win7 语义」只存在于不进发行包的 legacy 轨，对发行产品不成立。
- 需 owner 裁定：是（legacy 轨是否仍在支持矩阵）。`docs/10-架构/Windows通用底层音频驱动与四模式架构方案-2026-10-13.md:12` 的目标系统仍列 Windows 7 SP1，与 packkit 的「不进发行包」不一致。需二选一：明确 legacy 不支持（结案并在 `build_legacy.ps1` 注明），或 legacy 入发行包前在 Win7 实测映射页保护。
- 近两日改动交集：无。

## WIN-31 [中] APO 中转围栏只做词法检查，不防 junction/symlink 与中转根 ACL 漂移（存疑）

- 级别：原登记 中 → 复查新定级 中。
- 原条目位置：`WIN.md:257-263`；复查行 `verify-WIN.md:84`。
- 证据摘要：`IsUnderTransitRoot` 用 `GetFullPathNameW` 词法规范化、不解析 reparse point；doctor 不校验普通用户写权。
- 复查行依据：围栏确为词法；App 侧只给 LocalService 读；缺真机中转根继承 ACL 与 junction 可建性证据。
- 缺什么证据：中转根的实际 ACL 与 junction 可建性。
- 判定：**转正**
- 依据：
  - ① 围栏只做词法：`core/desktop/windows-drivers/03_system_apo/ApoEngineHost.cpp:51-79` `IsUnderTransitRoot`。注释 `:67-72`「GetFullPathNameW resolves "." / ".." segments without touching the filesystem」；`:74` `GetFullPathNameW(w.c_str(), MAX_PATH, canon, nullptr);` 之后只做前缀比较（`:76-78`）。
  - ① 围栏自述的威胁模型：`ApoEngineHost.cpp:36-39`「App 发布者写块前已换成中转副本（ApoTransit），此处是第二道围栏——参数块写方异常/被劫持时，受保护进程也不得被指去打开任意文件。」
  - ① 中转根由当前用户新建、未加固：`app/auradsp_app/lib/engine/apo_transit.dart:70-74`（根 = `%ProgramData%\AuraDSP\apo-assets`）；`:86-98`「目录创建走当前用户身份（ProgramData 下用户可建目录）」与 `if (!d.existsSync()) d.createSync(recursive: true);`。
  - ① 唯一的 ACL 操作只是给 LocalService 加读：`app/auradsp_app/lib/platform/system/windows_system_tools.dart:426-444` `Process.runSync(_icaclsExe, [dirPath, '/grant', r'*S-1-5-19:(OI)(CI)R'], …)`。
  - ① 参数块任意交互用户可写：`core/desktop/windows-drivers/03_system_apo/ApoShared.h:41` `#define AURA_APO_PARAMS_SDDL L"D:(A;;GA;;;LS)(A;;GA;;;IU)(A;;GA;;;OW)…"`。
- 复核结论：复查行缺的证据由源码给出更强的一条。根目录是 App 以当前用户身份新建的，创建者对它拥有完全控制；而参数块写方（App 同一用户的进程）正是围栏自述威胁模型里「写方被劫持」的主体。该主体可以在根内建 junction，或把 `apo-assets` 删掉重建为 junction，词法围栏照过，audiodg（LocalService）被指向任意文件。
- 最小修法：(1) App 侧建根后加固 DACL（仅 Owner / SYSTEM / Administrators 可写，LocalService 只读）；(2) APO 侧对路径逐级查 `FILE_ATTRIBUTE_REPARSE_POINT`，或以 `FILE_FLAG_OPEN_REPARSE_POINT` 打开后用 `GetFinalPathNameByHandleW` 复核真实路径仍在根内。
- 是否需 owner 裁定：是。原「先核 App 侧 icacls 实际授权再定级」已核：App 侧只授 LocalService 读，没有普通用户写授权。同一用户逃逸已可定罪；跨用户可写性取决于机器上 ProgramData 的继承 ACL，建议真机 `icacls` 取证后再定 中/低。
- 近两日改动交集：无（`ApoEngineHost.cpp` 仅 12-11 / 12-12 的 WIN-07/08/28/32/34/35 改动，围栏未动；`apo_transit.dart` 0 提交）。

## WIN-39 [中] VB 回调 nbi/nbo<8 时仍访问组内 8 个指针槽（存疑）

- 级别：原登记 中 → 复查新定级 中。
- 原条目位置：`WIN.md:321-327`；复查行 `verify-WIN.md:92`。
- 证据摘要：入口只要求 nbo≥2，`ng` 为 0 时强制 1；随后访问组内 8 个槽（有空守卫），槽内容不可全信。
- 复查行依据：属实，槽在 `r[128]`/`w[128]` 内不越界；风险取决于 VB 契约，源码无此证据。
- 缺什么证据：VB 契约（nbi/nbo 是否恒为 8 的倍数、未用槽是否清零）。
- 判定：**仍存疑**
- 依据：
  - ① `core/desktop/windows-drivers/02_voicemeeter_client/VmPumpCore.h:56-63` `struct VbAudioBuffer { long sr; long nbs; long nbi; long nbo; float* r[128]; float* w[128]; };`
  - ① `:1022` 入口只拦 `ab->nbo < 2 || ab->nbs <= 0 || ab->nbs > kMaxNbs`；`:1031-1032` `int ng = (int)(ab->nbi < ab->nbo ? ab->nbi : ab->nbo) / 8; if (ng < 1) ng = 1;`
  - ① `:726-728` `for (long ch = base + 2; ch < base + 8; ++ch) { if (ab->w[ch] && ab->r[ch] && ab->w[ch] != ab->r[ch]) memcpy(…); }`；`:757-758` `for (long ch = base; ch < base + 8; ++ch) { if (ab->w[ch]) memset(ab->w[ch], 0, …); }`（只有空守卫）。
  - ① 仓内没有 VB SDK 头（`VBVBAudioBuffer` / `VoicemeeterDefines` 零命中）；唯一实测记录 `.ai/memory/2026-10-23.md:19`「桥版面 **8 组**（Potato）」，即实机 nbi/nbo 是 8 的倍数。
- 复核结论：代码事实未变；VB 契约仓内仍无文档证据，实测只见 8 的倍数。
- 需要的测量/证据：Voicemeeter 官方文档或 SDK 头中 `VBVBAudioBuffer` 的约定；或在回调入口记录 nbi/nbo 实值分布；`vm_parallel_test` 补 nbo<8 用例看未用槽内容。
- 需 owner 裁定：是（VB 契约是否保证 8 倍数且未用槽清零；复查行标否，但原条目标是）。
- 近两日改动交集：无（`VmPumpCore.h` 仅 `58c737c4` / `4093d14c`，WIN-09/10/14/44）。

## WIN-64 [中] projectM Android EGL：destroy 一实例 eglTerminate 共享 display 波及其它实例

- 级别：原登记 中 → 复查新定级 中。
- 原条目位置：`WIN.md:521-527`；复查行 `verify-WIN.md:117`。
- 证据摘要：每实例独立 init/terminate 同一 `EGL_DEFAULT_DISPLAY`，无引用计数；多实例并存销毁其一使其它失效。
- 复查行依据：属实；缺现 App 是否多实例并存、以及 eglTerminate 后的实际失效程度。
- 缺什么证据：现 App 是否多实例并存。
- 判定：**证伪**（现 App 单实例；库层无引用计数保留为加固项）
- 依据：
  - ① 库层：`core/desktop/visualizer/projectm_bridge/projectm_bridge.cpp:212-287` `struct EglContext`，每实例 `eglInitialize(display, nullptr, nullptr)`（`:222`）、`eglTerminate(display)`（`:279`），无引用计数。
  - ① App 层是进程级单例：`app/auradsp_app/lib/features/visualizer/plugins/projectm_native_bridge.dart:625-638` `abstract final class ProjectMBridgeFactory { static ProjectMBridge? _instance; static ProjectMBridge get instance { … _instance = create(); … return _instance!; } }`；唯一取用点 `app/auradsp_app/lib/features/visualizer_page.dart:503` `final projectMBridge = ProjectMBridgeFactory.instance;`；重初始化守卫 `projectm_native_bridge.dart:229-232` `if (_pendingHandle != null || _handle != nullptr) { await _cleanupPending(); if (…) return false; }`，同时最多一个 native 句柄。
- 复核结论：复查行缺的「是否多实例并存」已可回答。Dart 侧工厂是进程级单例且同时只持一个句柄，「多实例并存、销毁其一」在现 App 不可达。
- 需 owner 裁定：否。可选加固：`EglContext` 对 display 做进程级引用计数。
- 近两日改动交集：`9631761a` 只改了本文件两处注释（`GL platform layer (WGL / EGL / GLX)`），EGL 生命周期未动。

## WIN-70 [低] VAIO DataRangeIntersection/Init/SetFormat 格式字段防御校验不足（存疑）

- 级别：原登记 低 → 复查新定级 低。
- 原条目位置：`WIN.md:571-577`；复查行 `verify-WIN.md:123`。
- 证据摘要：仅凭 FormatSize 读 WAVEFORMATEXTENSIBLE 字段；Init/SetFormat 不校验声道/位深/采样率即发布共享头；NewStream 不校验 Pin 与 Capture 方向一致。
- 复查行依据：Init/SetFormat 仅查 nBlockAlign/nAvgBytesPerSec 非零即发布属实；DataRangeIntersection 已校验；缺 PortCls 是否只递协商格式的证据。
- 缺什么证据：PortCls 是否保证只把协商过的格式递给 Init/SetFormat。
- 判定：**仍存疑**（捕获半已修复，渲染半未修）
- 依据：
  - ① 已修复（捕获）：`…/src/MiniportWaveRTStream.cpp:161-176`（Init）与 `:256-271`（SetFormat）对捕获流走 `AuraControlDevice_SetCaptureFormat(…)`，失败即 `return captureStatus;`（注释「WIN-21 (2026-12-13)… fails closed」）；`ControlDevice.cpp:1080-1118` 校验采样率/声道/位深/有效位，不支持返回 `STATUS_INVALID_PARAMETER`。引入提交 `e37bebdb`（12-13 05:58，WIN-21），后续 `5c8a32a6`、`87ed4b7f` 扩表。`DataRangeIntersection` 对捕获具体格式同样拒绝（`…/src/MiniportWaveRT.cpp:342-349`）。
  - ① 未修（渲染）：`MiniportWaveRTStream.cpp:141` 只有 `if (wfx->nBlockAlign == 0 || wfx->nAvgBytesPerSec == 0) return STATUS_INVALID_PARAMETER;`，随后按 `DataFormat->FormatSize` 读字段，并经 `AuraControlDevice_OnFormatChange(Capture, wfx->nSamplesPerSec, wfx->nChannels, wfx->wBitsPerSample, fmtKind, validBits);`（`:177-180`；SetFormat 同 `:272-275`）直接发布；`ControlDevice.cpp:1029-1078` 不做任何校验就写共享头。
  - ① `NewStream` 仍不校验 Pin 与 Capture 一致：`MiniportWaveRT.cpp:519-523` 只判 `Pin != KSPIN_WAVE_RENDER_SINK && Pin != KSPIN_WAVE_CAPTURE_SINK`。
- 复核结论：复查行「Init/SetFormat 仅查非零即发布」对捕获流已不成立，对渲染流仍成立。复查行缺的 PortCls 契约证据仓内仍没有。
- 需要的证据/测量：WDK 契约（PortCls 递给 Init/SetFormat 的 DataFormat 是否必经 DataRangeIntersection）；或真机注入异常格式。防御性修法（S 级）：渲染流同样经校验入口发布共享头，并在 `NewStream` 校验 `Pin` 与 `Capture` 一致。
- 需 owner 裁定：否。
- 近两日改动交集：**有**。`e37bebdb` / `5c8a32a6` / `87ed4b7f`（均 12-13，WIN-21）改了 `MiniportWaveRTStream.cpp`、`MiniportWaveRT.cpp`、`ControlDevice.cpp`，修复了捕获半；渲染半未动。

## WIN-72 [低] VAIO PnpHandler 对 STOP 也释放 AdapterCommon，重启重复注册子设备（存疑）

- 级别：原登记 低 → 复查新定级 低。
- 原条目位置：`WIN.md:587-593`；复查行 `verify-WIN.md:125`。
- 证据摘要：REMOVE/SURPRISE/STOP 同处理 Cleanup+Release；STOP 后 START 再次 `InstallSubdevice` → `PcRegisterSubdevice` 同名注册。
- 复查行依据：属实；缺真机 disable/enable 下是否失败或双份子设备。
- 缺什么证据：STOP/START 后同名重复注册在真机上的实际结果。
- 判定：**仍存疑**
- 依据：
  - ① `Driver.cpp:433-444` `case IRP_MN_REMOVE_DEVICE: case IRP_MN_SURPRISE_REMOVAL: case IRP_MN_STOP_DEVICE:` 同走 `pExtension->m_pCommon->Cleanup(); pExtension->m_pCommon->Release(); pExtension->m_pCommon = NULL;`，随后 `:453` `return PcDispatchIrp(DeviceObject, Irp);`。
  - ① 启动路径重新注册子设备：`Driver.cpp:344`、`:363` `adapterCommon->InstallSubdevice(…)`，`:398-402` 把 `adapterCommon` 存回 `pExtension->m_pCommon`。
  - ① `Driver.cpp` 自基线 0 提交。
- 复核结论：代码事实未变；仓内没有任何设备禁用/启用或资源再平衡的真机记录（`git grep Disable-PnpDevice|重新启用|再平衡|rebalance` 在 docs 与 `.ai` 只命中审查文件本身）。
- 需要的测量：真机对 AuraVAIO 执行禁用 → 启用（`pnputil /restart-device` 或设备管理器），观察端点是否恢复、是否出现重复子设备或 `PcRegisterSubdevice` 失败。防御性修法（S 级）：STOP 只保存状态，Cleanup 限 REMOVE/SURPRISE。
- 需 owner 裁定：否。
- 近两日改动交集：无。

---

## 汇总表

| ID | 级别 | 判定 | 一句话依据 |
|---|---|---|---|
| AND-01 | 中 | 转正 | accept → serve 全链路无对端凭据校验；仓内真机记录为 SELinux Permissive，抽象 socket 对任意本地应用同等可达 |
| AND-02 | 高 | 转正 | 命名参数除几何 id 外直达引擎（含 liveprog.code、convolver.ir.path），HAL 无调用方判定；产品自己的普通 App 进程已在真机走通同一路径 |
| AND-15 | 中 | 证伪 | 仓内真机记录：未路由时框架仍外施音量；AOSP 默认软件效果同为 CTRL + 只存不施加 |
| APP1-20 | 中 | 转正 | 整数/enum 滑块每 tick 同步 `setParamStr` 绕过 35 ms 节流；仓内记录编译 24–38 ms 且单周期停顿即爆音 **【2026-12-25 修法二已完工（`2448ed1c`）】** |
| APP1-52 | 低 | 证伪 | 登记文件在安装目录、rel 由打包器固定生成，「安装根外扫描目录」本就是用户可加的合法能力，无信任边界被绕过 |
| APP1-64 | 低 | 仍存疑 | 截断机制属实；静态界 7.0–11.3 KB 跨过 8127 上限，取决于真实镜像的浮点文本长度，需实测载荷长度 |
| APP1-79 | 中 | 仍存疑 | 解析与转换未变；仓内仅一条 GetMixFormat=float32 的留档，缺非 float32/16/32 格式的实机证据 |
| APP1-99 | 低 | 仍存疑 | 内置半已转 `builtin:`，用户文件绝对路径仍随预设导出；是否携带及形态属产品口径 |
| APP1-124 | 低 | 仍存疑 | 读方对 version>4 整块拒绝；历史为尾部追加，但无成文的 v5 只追加承诺 |
| APP2-154 | 中 | 证伪 | 所钉 Flutter 3.47.9 的 IndexedStack 对未选中子项包 `ExcludeFocus`，切页即解除焦点 |
| ENG-24 | 低 | 转正 | 宿主契约明示可停留旧代；此时非几何 reset 绑到 pending 代而 RT 只消费 active 代，确定性地不执行（原 CAS 丢包机制本身无害） |
| INS-61 | 中 | 证伪 | Dart SDK 3.13.7 文档契约：递归删除不跟随链接，「误删」半不成立；「链接残留」半成立，建议降为 低 保留 |
| PLG-12 | 低 | 仍存疑 | abandoned 泵不复用是明示设计；挂死旧线程与新泵并发、持锁启动的实际影响需真实插件实测 |
| PLT-09 | 低 | 仍存疑 | 上限 64 与静默 NULL 属实；每引擎 VM 上限是 6 而非复查行的 3，audiodg 引擎数随端点数，无法静态证伪 |
| TLS-149 | 低 | 仍存疑 | 拟合与回读仍只在 44.1k；conversion_report 无 48k 偏差列，需纯计算测量加阈值裁定 |
| TST2-37 | 低 | 仍存疑 | 宽松断言原样未动，收紧目标值需 owner 给出 |
| WIN-05 | 高 | 仍存疑 | 仅钩五类 MajorFunction、CREATE 窗口期、扩展 0 均属实；PortCls 对外来设备对象的行为缺外部契约与真机证据 |
| WIN-22 | 中 | 仍存疑 | SetFormat/SetState/FreeAudioBuffer 仍在 PositionLock 外写共享成员；缺 PortCls 串行化契约 |
| WIN-25 | 中 | 仍存疑 | Destroy 仍无条件 `MmUnmapLockedPages`；映射存活时能否卸载缺真机强制卸载验证 |
| WIN-26 | 低 | 证伪 | 发行包明确排除 legacy 驱动，发行产物恒为 modern 轨（legacy 入发行包则复活，支持矩阵需裁定） |
| WIN-31 | 中 | 转正 | 围栏只做词法规范化；中转根由当前用户新建且未加固 ACL，参数块写方（同一用户）可植 junction 绕过其自述威胁模型 |
| WIN-39 | 中 | 仍存疑 | nbi/nbo<8 强制 ng=1 后访问组内 8 槽属实；缺 VB 契约，仓内只见 8 组（Potato）记录 |
| WIN-64 | 中 | 证伪 | 库层无引用计数属实，但 Dart 侧工厂为进程级单例且同时只持一个句柄，多实例并存不可达 |
| WIN-70 | 低 | 仍存疑 | 捕获半已由 `e37bebdb`（WIN-21）改为校验后失败关闭；渲染半仍不校验即发布共享头 |
| WIN-72 | 低 | 仍存疑 | STOP 仍与 REMOVE/SURPRISE 同走 Cleanup+Release；无禁用/启用真机记录 |

- 合计 25：转正 5（AND-01、AND-02、APP1-20、ENG-24、WIN-31）；证伪 6（AND-15、APP1-52、APP2-154、INS-61、WIN-26、WIN-64）；已修复 0；仍存疑 14（APP1-64、APP1-79、APP1-99、APP1-124、PLG-12、PLT-09、TLS-149、TST2-37、WIN-05、WIN-22、WIN-25、WIN-39、WIN-70、WIN-72）。
- **【2026-12-13 复核】第二批处理后**：已修复 6（AND-01、APP1-20、ENG-24 修法 (a)、INS-61 的链接残留半、PLT-09、TLS-149 的核对缺口）；转正待裁定修法 1（APP1-64）。存疑 14 → 11：PLT-09、APP1-64、TLS-149 三条由存疑转确认（均为低）。TLS-149 的「48k 系统性不准」这一影响假设证伪，但「48k 从未核对」的缺口属实并已补。
- 与近两日提交有交集的条目：APP1-20（`b215d3e7` 缓解）、APP1-79（同文件缓冲改动）、APP1-99 与 APP2-154 与 TST2-37 与 WIN-25 与 WIN-64（`9631761a` 触及文件但未触及关注点）、WIN-22 与 WIN-70 与 WIN-05（WIN-21 系列提交 `e37bebdb` / `5c8a32a6` / `87ed4b7f`；其中只有 WIN-70 捕获半被修复）。`f5ab89ac` 只改文档。
