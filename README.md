# AuraDSP

![version](https://img.shields.io/badge/version-0.1.0-2f81f7?style=flat-square)
![platform](https://img.shields.io/badge/platform-Windows_10%2F11_%7C_Linux_%7C_Android-0078d6?style=flat-square)
![engine](https://img.shields.io/badge/engine-C%2B%2B20-00599c?style=flat-square)
![ui](https://img.shields.io/badge/UI-Flutter_3.50-02569b?style=flat-square)
![dsp](https://img.shields.io/badge/DSP-24_units-8957e5?style=flat-square)
![plugins](https://img.shields.io/badge/plugins-VST3_%7C_CLAP_%7C_VST2-4b8bbe?style=flat-square)
![license](https://img.shields.io/badge/license-GPL--3.0-green?style=flat-square)

**跨平台全局音频效果系统** —— 一套 Flutter 界面 + 一族自研引擎，把系统级音频链路接管下来做实时 DSP。
UI 与引擎之间只有一层 **C ABI**（`engine/auradsp_engine.h`）：UI 不感知引擎形态，也不感知引擎在哪个进程。

![AuraDSP 主页](promo-site/assets/images/home.webp)

> **项目状态**：首个正式发行版 **v0.1.0**（筹备中）—— **Android / Linux / Windows 三平台同时发布**，
> 只从 `main` 构建。
>
> | 产品线 | 首版 | 说明 |
> | :--- | :--- | :--- |
> | **主线 App** | `0.1.0` | Windows 10/11 · Linux（Debian/Ubuntu 系）· Android（Rootless + Root） |
> | **Root 模块**（Magisk/KernelSU） | `0.1.0` | 独立包，通常与 App 同版本，预发布加 `-rc1`/`-rc2` |
> | **资源包** | `0.0.1` | 独立版本线：IR / DDC / EEL2 / MilkDrop / CLAP 插件 |
>
> 版本约定详见 [`docs/10-架构/版本线与发行规范-2026-12-12.md`](docs/10-架构/版本线与发行规范-2026-12-12.md)。

## 目录

- [特性](#特性)
- [快速开始](#快速开始)
- [开发环境与 SDK 版本](#开发环境与-sdk-版本)
- [从源码构建](#从源码构建)
- [打包发行](#打包发行)
- [形态矩阵](#形态矩阵)
- [音频链路](#音频链路)
- [质量门禁](#质量门禁)
- [仓库结构](#仓库结构)
- [文档入口](#文档入口)
- [参与贡献](#参与贡献)
- [许可证与致谢](#许可证与致谢)

## 特性

- **一套界面，多种形态**：Windows 桌面（WASAPI / AuraVAIO 虚拟声卡 / Voicemeeter / ASIO）、
  Linux 桌面（虚拟声卡 / 内核驱动两模式 + ALSA 专家模式）、Android Rootless（附加 / 普通独占 / Shizuku / 系统全局）与 Root（经典 AIDL effects HAL 全局 / 增强按应用）。
- **自研 DSP 链**：12 个自研效果 TU + 12 级经典算法链（可重排序）+ 卷积 / DDC / EEL2 可编程脚本；
  参数与预设全数据驱动，引擎参数表单一真源、双端对账门禁看守。
- **真插件宿主**：VST3 / CLAP / VST2 三格式、4 槽 × 5 级插入；64 位进程内加载，
  32 位自动经 `plugin_host_x86` 位桥隔离，Windows ARM64 走原生 `plugin_host_arm64` 宿主（PLG-57 三架构路由）；
  原生编辑器窗口在 Windows 与 Linux（X11）双平台对等开放，
  特调名单插件的编辑器走专用子宿主进程隔离。
- **多声道全链**：2 / 4 / 6 / 8 声道（立体声 / 4.0 / 5.1 / 7.1）从采集、处理到输出全程贯通，
  声道序以引擎 `channel_map.h` 为单一真相。
- **系统级集成**：自研 AuraVAIO 内核虚拟声卡（多声道 WaveRT）、虚拟 ASIO、系统 APO、Voicemeeter 回调桥。
- **工程纪律**：RT 线程零分配零锁零 IO；主 CI 12 个 job；296 个已登记冒烟脚本与多道脚本门禁。

三条贯穿全仓的约束（细节见 [`AGENT.md`](AGENT.md)）：

1. **C ABI 是唯一边界** —— UI 只能经 `engine/auradsp_engine.h` 与引擎通信，符号多处对齐由脚本门禁强制。
2. **RT 线程绝对禁区** —— 音频回调内不分配、不加锁、不做 IO；控制侧改动走影子快照 + 块边界原子换指针。
3. **数据驱动，禁止硬置入** —— 参数、预设、效果注册表以引擎参数表 / `graph.effects` / JSON 资产为真源。

## 快速开始

### 安装发行包

从仓库 [Releases](https://github.com/li589/AuraDSP/releases) 下载对应平台的安装包：

| 平台 | 推荐产物 | 说明 |
| :--- | :--- | :--- |
| Windows | `AuraDSP-Setup-x64-v<ver>.exe` | 单文件安装向导，含 AuraVAIO 驱动与系统 APO 注册；测试签名版本需在系统信任测试证书 |
| Windows | `AuraDSP-Windows-x64-v<ver>.zip` | 绿色便携版，解压即用、不写注册表 |
| Linux | `.deb` / `.AppImage` / `.tar.gz` | deb 面向 APT 系；AppImage 跨发行版免安装 |
| Android | `AuraDSP-v<ver>-android-arm64-v8a.apk` | Rootless 普通安装即可（附加/Shizuku 的逐会话原声静音建议一次性 ADB 或 Shizuku 授予 DUMP 会话权限）；Root 经典全局效果另需 Magisk / KernelSU 模块，Root 增强按应用无需刷模块 |

> 测试签名 / debug 签名的包仅供本地功能验证，**不可作为正式发行**。正式版签名口径见
> [`installer/android/README.md`](installer/android/README.md) 与
> [`installer/docs/06_安装向导更新与驱动签名-2026-11-06.md`](installer/docs/06_安装向导更新与驱动签名-2026-11-06.md)。

资源包（IR / 脚本等运行资源）走独立版本线，Release notes 会注明配对资源版本与固定下载地址。

## 开发环境与 SDK 版本

仓库用 [`toolchain.json`](toolchain.json)（入库模板）+ `toolchain.local.json`（本机覆盖，不入库）统一管理
工具位置与第三方 SDK 登记，两者深合并。**首次配置或个人机器路径变化时只改 `toolchain.local.json`**，
不要改入库模板。配置后用下面的命令探测，输出带 `[local]` 标记的即本机覆盖项。
构建打包也从这里取 SDK 默认值：Android 读 `android` 段（`sdk_root` / `ndk_root` / `java_home`）
与 `signing.android`，Linux projectM 读 `sdk.projectm_linux_x64`；显式环境变量仍最高优先。

### 推荐版本（与 CI 钉版一致）

| 类别 | 工具 / SDK | 推荐版本 | 说明 |
| :--- | :--- | :--- | :--- |
| 运行时 | Python | **3.12.x**（3.10+） | 全仓脚本；本机探测 3.12.9 |
| 工具 | Git / CMake / Ninja | Git 2.55+ / CMake 3.22+ / Ninja 1.13+ | Android NDK 构建固定用 NDK 自带 CMake 3.22.1 |
| UI | **Flutter** | **3.50.3**（Dart **3.14.3**） | A5（2026-12-14）钉版，CI 五处 + 两工程 `pubspec.yaml` 均钉 `sdk: ^3.14.0`；旧 3.47.9 仅作回退 |
| Android | JDK | **17** | Gradle / AGP 运行要求，CI `java-version: '17'` |
| Android | Gradle（wrapper） | **9.9.1** | `android/gradle/wrapper/gradle-wrapper.properties`；须带独立 `GRADLE_USER_HOME`（见下） |
| Android | AGP / Kotlin 插件 | **9.1.1** / 2.4.0 | Flutter 3.50.3 最低要求 AGP 9.1.1（9.1.0 会被依赖校验拒绝） |
| Android | NDK / API | **30.0.14904198** / android-34 | HAL 效果库 `libauradsp_effect.so` 交叉编译 |
| Windows | MSVC / Windows SDK / WDK | VS 2026 MSVC x64（14.52+）/ 10.0.28000 / WDK | 引擎、驱动、引导壳；SDK 版本实际以本机 WDK 安装为准 |
| 第三方 SDK | VST3 · ASIO · Voicemeeter · projectM · JUCE 9 | 见 [`toolchain.json`](toolchain.json) `sdk` 段 | 只登记路径、不自动进编译路径；ASIO SDK 必须，缺它时构建加 `-DAURADSP_BUILD_BRIDGES=OFF` |

Dart 关键依赖（两工程 `pubspec.yaml`）：`window_manager ^0.7.2`（native 窗口核，无 legacy 桥）、
`nativeapi` / `nativeapi_flutter ^0.6.3`、`material_ui ^1.13.0`（Flutter 3.50 拆包后 `material.dart` 的替代）。

### 环境检测

```bash
python tools/run.py check-toolchain --probe   # 探测工具版本 + SDK 登记；带 [local] 的是本机覆盖
python tools/run.py list                      # 列出全部已注册工具与门禁名
```

`tools/run.py` 是 `tools/` 的唯一对外入口：调用方只认注册名（如 `gate abi`、`sync-artifacts`），
脚本实际位置由注册表收回，不再写死路径。

> **版本漂移是最常见的构建失败源**。A5（2026-12-14）从 Flutter 3.47.9 升到 3.50.3 后，
> 若仍把旧 SDK 手动塞进 PATH，Dart 3.13.7 会顶上来导致 pub 解析失败；CI 已五处钉版，
> 本机请同步切换 PATH / IDE，并以 `check-toolchain --probe` 结果为准。详见
> [`docs/90-归档/20-执行/A5工具链升级执行记录-2026-12-14.md`](docs/90-归档/20-执行/A5工具链升级执行记录-2026-12-14.md)。

## 从源码构建

> 统一命令矩阵（三端一致；`build-<p>` / `pack-<p>` 为等价别名）：

| 场景 | Windows | Linux | Android |
| :--- | :--- | :--- | :--- |
| 环境检测 | `python tools/run.py build --platform windows --verify` | `python tools/run.py build --platform linux --verify` | `python tools/run.py build --platform android --verify` |
| 仅构建 | `python tools/run.py build --platform windows --config Release` | `python tools/run.py build --platform linux --config Release` | `python tools/run.py build --platform android --config Release` |
| 一键构建并打包 | `python tools/run.py pack --platform windows --build --mode all --signature-mode test --sha256sums` | `python tools/run.py pack --platform linux --build` | `python tools/run.py pack --platform android --build --ksu require` |
| 仅打包（已有产物） | `python tools/run.py pack --platform windows --mode all --signature-mode test --sha256sums` | `python tools/run.py pack --platform linux` | `python tools/run.py pack --platform android --ksu require` |

- `--config Release|Debug` 三端同名同义（Windows 同时作用于 staging 与 installer）；Windows 打包的 `--build-type` 为兼容别名。
- `pack --platform windows --build` 等价 `--build-staging --build-installer`；`build-windows --package` 仅遗留兼容（只出便携 zip），不作为一键打包入口。
- `pack all` 已取消（C-13）；统一入口是 `pack --platform <p>` 或等价的 `pack windows|linux|android`。
- 宿主限制：Windows 目标只能在 Windows 宿主构建/打包，Linux 目标只能在 Linux 宿主，Android 目标可在 Windows/Linux 交叉构建/打包。
- 完整交付（预检→分档打包→交付归集→哈希清单）用 `python installer/release.py --platform <p> --round <NN>`；加 `--publish` 经 `gh` CLI 发布 GitHub Release（main/干净/tag/gh 门禁）。

### Windows

前置条件：Windows 10/11、MSVC x64、Windows SDK/WDK、CMake/Ninja、Flutter 3.50.3、PowerShell（pwsh 优先）；工具路径写入 `toolchain.local.json`。

```powershell
python tools/run.py build --platform windows --verify
python tools/run.py build --platform windows --config Release
python tools/run.py pack --platform windows --build --mode all --signature-mode test --sha256sums
python tools/run.py pack --platform windows --mode all --signature-mode test --sha256sums
```

- 仅构建等价别名：`python tools/run.py build-windows --config Release`。
- 仅打包等价别名：`python tools/run.py pack-windows ...`；需要重建引导壳/向导时加 `--build-installer`，全量重建加 `--build-staging`。
- `pack --platform windows --verify <Setup.exe>` 只校验已生成的 Setup exe；与构建层 `--verify`（只验证环境）不同。
- 驱动签名：发行用 `--signature-mode production`；测试用 `--signature-mode test`；`--allow-unsigned-driver` 仅供 fixture 测试。

### Linux

前置条件：Linux 宿主、Flutter 3.50.3、CMake/Ninja、GTK3 等桌面依赖、PulseAudio；projectM SDK 读 `toolchain*.json` 的 `sdk.projectm_linux_x64`，无效时回退本地 vendor 构建。

```bash
python tools/run.py build --platform linux --verify
python tools/run.py build --platform linux --config Release
python tools/run.py pack --platform linux --build
python tools/run.py pack --platform linux
```

- 仅构建等价别名：`python tools/run.py build-linux`；仅打包等价别名：`python tools/run.py pack-linux`。
- `--config Debug` 可用于开发验证；发行文档与签名门以 Release 为准。
- 产物：deb / 驱动配置包 / AppImage / tar.gz；`--only` 可只产指定模式。

### Android

前置条件：Flutter 3.50.3、Android SDK、NDK 30.0.14904198、JDK 17、Gradle wrapper；SDK/NDK/JDK 默认读 `toolchain*.json` 的 `android` 段（`sdk_root` / `ndk_root` / `java_home`），显式环境变量最高优先。

```bash
python tools/run.py build --platform android --verify
python tools/run.py build --platform android --config Release
python tools/run.py pack --platform android --build --ksu require
python tools/run.py pack --platform android --ksu require
```

- 仅构建等价别名：`python tools/run.py build-android`；仅打包等价别名：`python tools/run.py pack-android`。
- 构建层 `--targets`：`all`（默认，含 `flutter` + `hal` + `ksu`）、`flutter`、`hal`、`ksu`；`--ksu auto` 缺 NDK/HAL 告警跳过，`require` 失败，`skip` 完全不碰。
- HAL 效果库 `libauradsp_effect.so` 由构建层用 toolchain 的 NDK/SDK CMake/Ninja 自动构建，`aidl-gen` 缺失时自动用 SDK build-tools 的 `aidl` 生成，无需先手工跑 NDK 命令；手工命令仅保留在排障附录。
- 签名：`AURADSP_KEYSTORE*` 四变量或 `toolchain.local.json` 的 `signing.android`；缺密钥回退 debug 并告警，`--signature-mode production` 将缺签名升级为硬失败。

### 排障与单组件

以下命令仅用于排障/单组件构建，日常请走上面的统一命令。

```powershell
# Windows 底层脚本直调（与统一构建等价）
.\installer\build\windows\build_windows.ps1 -BuildType Release
# Windows 单组件
cmake --preset windows-x64
cmake --build --preset windows-x64-release --target auradsp_engine plugin_host_x64
cd app/auradsp_app; flutter build windows --release --no-tree-shake-icons
```

```bash
# Linux 单组件
cmake --preset linux-x64
cmake --build --preset linux-x64-release
cd app/auradsp_app && flutter build linux --release --no-tree-shake-icons
python tools/run.py sync-artifacts

# Android HAL 手工构建（排障用；正式构建由 build --platform android 自动完成）
NDK=<Android SDK>/ndk/30.0.14904198
CM=<Android SDK>/cmake/3.22.1/bin/cmake
"$CM" -S core/android/hal/effect -B core/android/hal/effect/build -G Ninja \
  -DCMAKE_TOOLCHAIN_FILE="$NDK/build/cmake/android.toolchain.cmake" \
  -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-34 -DCMAKE_BUILD_TYPE=Release
"$CM" --build core/android/hal/effect/build -j 8
cd app/auradsp_app && flutter build apk --debug
```

- `build_windows.ps1` 会自行前置工具目录到 PATH、处理文件锁并补齐 dist staging；其内部调用的 `pack.py` 一律非交互运行。
- `build-windows --package` 为遗留兼容开关：只做驱动签名校验并压出 `dist/AuraDSP-Windows-x64.zip`（便携 zip），不产出 Setup/driver/portable 发行包；完整打包请用 `pack --platform windows --build`。

## 打包发行

打包体系只做搬运、校验、封装，不重新编译核心代码；产物统一归集到 `dist/`。构建层入口 `build --platform <p>`（`build-<p>` 别名），打包层入口 `pack --platform <p>`（`pack-<p>` 别名），一轮完整交付用 `installer/release.py`。

- 仅打包：`python tools/run.py pack --platform <p> ...`；已有产物时使用，缺产物由各包预检如实失败。
- 一键构建并打包：`python tools/run.py pack --platform <p> --build ...`；Windows 等价 `--build-staging --build-installer`。
- 完整交付：`python installer/release.py --platform <p> --round <NN>`（预检 → 可选构建 → 分档打包 → 归集 `deliver-rNN/` → 哈希清单 → 平台自检；加 --publish 经 gh CLI 发布 GitHub Release）。
- `python tools/run.py pack all` 已取消（C-13）；单平台统一入口是 `pack --platform <p>`（或 `pack windows|linux|android`）。
- SDK 位置默认读仓库根 `toolchain.json` / `toolchain.local.json`（Android `android` 段与 `signing.android`、Linux `sdk.projectm_linux_x64`；显式环境变量仍最高优先），`GRADLE_USER_HOME` 等子进程环境由 toolchain 的 `env` 段注入，无需手写 `export`。
- 正式签名：Android 走 `AURADSP_KEYSTORE*` 四环境变量（或 `toolchain.local.json` 的 `signing.android` 段，支持 `*_password_cmd` 避免明文），缺一则回退 debug 并**告警**（不可发布）；加 `--signature-mode production` 会把缺签名升级为**硬失败**（防 debug 签名溜进发布产物）。Windows Setup 走 `--signature-mode production`。私钥严禁入库（`certs/*.jks`、`certs/*.pw` 已被 .gitignore 排除）。
- 真机部署：`python installer/android/deploy.py --status / --install-app / --flash-module`（设备须显式 `--serial`），操作口径与已知坑见 [`docs/20-执行/Android构建部署速查-2026-12-06.md`](docs/20-执行/Android构建部署速查-2026-12-06.md)。
- 进度小窗：构建、三端打包、发布编排与测试 runner 默认开启（Linux 无显示环境静默跳过）；`--no-progress-ui`（构建/打包/发布）或 `AURADSP_NO_UI=1` 关闭；只读调用（`--help`/`--verify`/`--plan`/`--what-if`）不开窗。终端日志随构建进度实时输出（`tools/run.py` 流式转发，`win_env_sanitize --log` 同时写日志与终端）。
- 资源包独立版本线：`python tools/run.py res-build`（实现位于 `installer/build/resources/build_packages.py`），产物在 `dist/resources/`。

## 形态矩阵

| 形态 | 平台 | 接入方式 | 状态 |
|---|---|---|---|
| **Desktop** | Windows 10 / 11 | WASAPI 泵 + `auradsp_engine.dll` 进程内 FFI | ● 主力，全功能 |
| **Linux** | Ubuntu（PulseAudio / PipeWire） | 同一 C ABI 的 `libauradsp_engine.so` + PA simple API（ALSA 直连为专家模式） | ● 已交付，与 Windows 功能对等 |
| **Root** | Android（KSU / Magisk） | 经典 AIDL effects HAL 全局 / 增强 per-app 守护进程 | ● 模块 v0.1.0 可用（经典全局 + 增强按应用） |
| **Rootless** | Android APK | 播放捕获 + 原生 DSP（附加 / 普通独占 / Shizuku / 系统全局） | ● v0.1.0 可用，无需 Root |

Windows 主卡三范式（ADR-014，`audio_modes.dart`）：**附加模式**（`sysapo` 系统 APO，默认）·
**普通管线模式**（端点含 `vaio` AuraVAIO 虚拟声卡与 `vbcallback` Voicemeeter 回调；管线内输入/输出各自独立二选一 WASAPI / VAIO、四格自由组合，VAIO 输出时可把处理后音频镜像监听到所选 WASAPI 设备）·
**ASIO 模式**（虚拟 ASIO / ASIO Client 二选一，2/4/6/8 声道）。
Linux 两模式：`virtual`（null-sink 虚拟声卡，默认）· `driver`（snd-aloop 内核回环），外加 ALSA 专家直连；
早期的 `system` 模式已于 2026-12 取消（与全局音效器定位相悖）。
Android Rootless 四模式（`audio_modes.dart`，设置页磁贴顺序）：**附加**（抓全部应用并逐会话静音原声，处理声走普通媒体流，耳机/蓝牙正常，免 Shizuku）· **普通独占**（媒体压零 + 通知/闹钟流输出；连接耳机时闹钟通道通常仍从扬声器外放）· **Shizuku**（只处理勾选应用并逐会话静音原声，Shizuku 仅用于按应用附加与一次性授权）· **系统全局**（DynamicsProcessing 就地处理）。方案见 [`docs/20-执行/Android Rootless附加模式方案-2026-12-31.md`](docs/20-执行/Android Rootless附加模式方案-2026-12-31.md)。APK 内置资源包携带 MilkDrop 预设（110 个）、全部 LiveProg 脚本（47 个）、core tier 轻量卷积 IR（32 条）与插件许可文本，另带 449 个 VDC 耳机校正（addon 包）；资源包版本 5。

## 音频链路

精确顺序与门控以 `engine/chain/engine_chain.cpp` 的 `process_stereo_chain` 为准：

```text
输入
 ├→ 前级：filter · deesser · gate · bassmono · bass（心理声学）· Stage 0 插件 · shelf · dyneq · Stage 1 插件
 ├→ vendor 12 级链（legacy，内部可重排序）：tube · bass · eq · comp · arbmag · convolver · ddc
 │    · liveprog（EEL2）· crossfeed · stereo · reverb · post + limiter
 ├→ 后级：Stage 2 插件 · haas · spatial · exciter ·（多声道 FDN 混响）· Stage 3 插件
 └→ 输出：loudness · Lookahead Limiter → 安全钳位 → Stage 4 插件
输出
```

处理能力共 24 个效果单元（2026-12-18 齿音消除独立后 +1）；插件 4 槽 × 5 级插入点（Pre-DSP / Pre-Vendor / Post-Vendor /
Post-Reverb / Post-Limiter），挂载即旁路、解旁路才进链。EEL2 脚本系统自带专业 IDE 与
内置手册（与 VM 函数表门禁对账）；脚本经 `spl0/spl1` 处理前两声道，宿主以 `num_ch`
告知当前链路声道数（2/4/6/8）。完整参数语义以代码为准——引擎参数表 + `graph.effects` 注册表。

![可视化](promo-site/assets/images/visualization.webp)

## 质量门禁

| 门禁 | 覆盖 |
|---|---|
| `flutter analyze` / Dart 单测 | 全量 lib + test 零问题；单测按文件串行跑（CI J6/J8，`python tools/run.py gate dart-tests`） |
| 引擎冒烟 `test/runner.py` | 296 个已登记冒烟脚本（含 EEL gmem 守卫与 47 资产 × 4 采样率矩阵）：DSP 正确性、插件生命周期、桥 ABI、竞态；按平台自动切换 |
| 脚本门禁 | `python tools/run.py gate all`：ABI 一致性 · 补丁编号 P-NNN · 静默异常留痕 · EEL 手册↔VM 对账 · 硬编码中文棘轮 · 资源守卫 |
| CI（`.github/workflows/`） | 主 CI 12 个 job（`ci.yml` 11 + `windows-installer.yml` 1）：静态门禁 / 双平台引擎构建 / APO 构建 / Linux 冒烟 / ABI / 双平台 Dart 测试 / 资源守卫 / Linux 与 Android App 打包 / 安装器；另有 `pages.yml`（官网发布）、`linux-pack.yml`（Linux 打包验证）、`branch-flow-guard.yml`（分支流守卫）辅助工作流 |
| 文档链接 | `python tools/run.py gate doc-links`（owner 裁定不进 CI；大量文档更新后**必须手跑**，活文档须 0 missing） |

## 仓库结构

```text
engine/        桌面引擎（C++20）：auradsp_engine.{h,cpp,def} C ABI · chain/ 信号链与 IO
               · dsp/ 12 个自研效果 TU · plugins/ 插件宿主 · legacy/ JamesDSP 核 + PATCHES.md
vendor/        第三方接口头只读（CLAP / VST3 / VST2 净室头 + libprojectM 头）
assets/        运行资源（convolver / ddc / liveprog + manifest.json）
core/desktop/  windows CMake 与构建脚本 · windows-drivers/ VAIO/VM/APO/ASIO 与三桥 · linux CMake
core/android/  HAL effects HAL · ksu_module/ Root 模块打包
app/auradsp_app/  Flutter UI（效果卡 / 处理链 / 插件页 / 脚本 IDE / 可视化）
promo-site/     AuraDSP 产品主页：多文件、零构建、零外部运行时依赖静态站点（index.html + docs.html + assets/）；设计契约见 `promo-site/DESIGN.md`
installer/     三平台发行：packkit 内核 + build/ 构建层 · windows 单文件向导 · linux deb/AppImage · android APK/KSU 模块
test/          runner.py 唯一入口 · smoke/ 冒烟门禁 · ui/ 自动化与录制场景 · binaries/ 测试二进制
tools/         run.py 唯一入口 + registry.json · gates/ 门禁 · build/ 构建 · gen/ 生成器 · probes/ 探针
docs/          00-总览 10-架构 20-执行 30-审查 40-回顾 90-归档 + adr/
toolchain.json 工具链与 SDK 唯一配置（本机覆盖放 toolchain.local.json，不入库）
source/        第三方参考仓库只读快照 · dist/ 发布产物（不进 git）
```

## 文档入口

| 文档 | 定位 |
|---|---|
| [`AGENT.md`](AGENT.md) | 智能体协作总纲：铁律 / 目录规范 / 命令速查 |
| [`CLAUDE.md`](CLAUDE.md) | 构建与测试命令速查 |
| [`docs/README.md`](docs/README.md) | `docs/` 完整导航索引 |
| [`docs/00-总览/项目架构与开发规范.md`](docs/00-总览/项目架构与开发规范.md) | 工程唯一真相源：目录 / 分层 / 构建 / 已验证决策 |
| [`docs/00-总览/产品架构总览.md`](docs/00-总览/产品架构总览.md) | 产品与品牌真相源：命名体系 / 形态矩阵 |
| [`docs/20-执行/Android构建部署速查-2026-12-06.md`](docs/20-执行/Android构建部署速查-2026-12-06.md) | Android 构建 / 打包 / 真机部署命令表与已知坑 |
| [`docs/90-归档/20-执行/A5工具链升级执行记录-2026-12-14.md`](docs/90-归档/20-执行/A5工具链升级执行记录-2026-12-14.md) | Flutter 3.50.3 / Dart 3.14.3 钉版与全量验证记录 |
| [`installer/README.md`](installer/README.md) | 三平台发行与安装程序体系总纲 |
| [`installer/docs/01_distribution_architecture.md`](installer/docs/01_distribution_architecture.md) | 发行架构：版本规范 / 双平台产物 / 资源包独立版本线 |
| [`promo-site/DESIGN.md`](promo-site/DESIGN.md) | 产品主页设计契约：视觉、排版、交互、性能与静态发布约束 |

`promo-site/index.html` 与 `docs.html` 可直接在浏览器打开预览；该站点无构建步骤和外部运行时依赖。架构决策记录见 `docs/adr/`。

## 参与贡献

- 动手前先读 [`AGENT.md`](AGENT.md)（铁律、目录规范、命令速查）与
  [`docs/00-总览/项目架构与开发规范.md`](docs/00-总览/项目架构与开发规范.md)。
- 分支流：功能分支（`feature/linux` 等）→ `dev` → `main`（发布分支，单向合并）；正式版只从 `main` 构建。
- 提交前在本机跑通「质量门禁」一节的检查；引擎改动注意参数表/契约类生成脚本的同轮再生要求（见 AGENT.md）。
- 大量文档 / 报告更新后手跑 `python tools/run.py gate doc-links`，活文档须 0 missing。
- 借用第三方代码必须先登记来源与许可证（`source/` + `ORIGIN.md`），与 GPL-3.0 不兼容者仅可阅读、不得并入。

## 许可证与致谢

- 本项目以 [GNU GPL v3.0](LICENSE) 开源（全文见仓库根 `LICENSE`）。
- 引擎核心衍生自 [JamesDSP](https://github.com/james34602/JamesDSPManager)（libjamesdsp，收编于 `engine/legacy/`），遵循其上游 GPL 系许可证；所有补丁登记在 `engine/legacy/PATCHES.md`。
- 第三方插件 API（`vendor/`：CLAP / Steinberg VST3 / VST2 Xaymar 净室头）遵循各自许可证；VST2 仅以 BSD-3-Clause 净室头编译。
- 运行资源（IR / VDC / Liveprog 脚本）来自上游社区，清单见 `assets/manifest.json`；参照项目快照溯源见 `source/ORIGIN.md` 与 `vendor/ORIGIN.md`。
