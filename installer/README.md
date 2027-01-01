# AuraDSP 发行与安装程序体系 (Installer & Distribution System)

欢迎来到 **AuraDSP (JamesDSP Desktop & Multiplatform)** 的安装与发行工程目录。

本项目目录汇总了 AuraDSP 面向所有支持平台的安装包制作、打包脚本、元数据管理，以及**自主研发的 Windows 安装向导子项目**。所有发行产物均遵循统一的工程标准，最终成果集中输出至根目录下的 `dist/` 目录。

> **当前状态（2026-12-26 更新）**：**发布规范已裁定**（版本号 `vXX.XX.X`、首版 v0.1.0、发行平台 Win+Linux+Android、只从 `main` 构建、门禁全绿、每平台驱动包+便携包+正式安装包三件齐备，见 `docs/01_distribution_architecture.md` 发布总则）。**统一命令已就位**：构建层收进 `installer/build/`（统一 `build --platform <p>`，`build-<p>` 为等价别名），打包层收进 `installer/packkit/` + 统一入口 `installer/pack.py`（`pack --platform <p>`，`pack-<p>` 为等价别名）；三端一键构建并打包统一为 `pack --platform <p> --build`（Windows 等价 `--build-staging --build-installer`），`--config Release|Debug` 三端同名同义。**三侧均已落地到「拉取即可构建发行包」**：Linux 一键 `python tools/run.py pack --platform linux --build`（引擎→bundle→同步→deb / 驱动配置包 / AppImage / tar.gz）；Windows 构建入口 `python tools/run.py build --platform windows`（底层 `installer/build/windows/build_windows.ps1`，引擎/桥/APO→Flutter→staging 补齐，非交互；`build-windows --package` 仅遗留便携 zip），打包入口 `python tools/run.py pack --platform windows`（实现见 `packkit/windows/`）；Android 一键 `python tools/run.py pack --platform android --build --ksu require`（实现见 `packkit/android/`，split/universal/AAB + HAL 效果库 + 可选 KSU 模块；HAL 由构建层用 toolchain NDK/SDK CMake 自动构建；签名走 `AURADSP_KEYSTORE*` / `toolchain.local.json` 的 `signing.android`，缺密钥回退 debug 并只告警）——**一轮完整交付**统一走 `release.py`（预检→分档打包→交付归集→哈希清单→平台自检；加 --publish 经 gh CLI 发布 GitHub Release），配自研两段式安装程序（C++ 引导壳 + Flutter 极光向导，见 `docs/02_windows_installer_design.md` 与 `docs/20-执行/Windows安装程序与打包脚本实施设计-2026-11-06.md`），由 `.github/workflows/windows-installer.yml` 在 windows-latest 持续验证编译与打包逻辑。资源包独立版本线（`resources-v*`，从 0.0.1 起）见 01 §2.4；资源包构建实现位于 `installer/build/resources/build_packages.py`（`python tools/run.py res-build`）。
>
> **SDK 归口（2026-12-24）**：Android SDK/NDK/JDK 默认读仓库根 `toolchain.json` / `toolchain.local.json` 的 `android` 段（`sdk_root` / `ndk_root` / `java_home`），显式环境变量最高优先；发布签名由 `signing.android` 段兜底（支持 `*_password_cmd`）；Linux projectM SDK 取 `sdk.projectm_linux_x64`，无效时回退本地 vendor 重编。
>
> **工具链版本（A5，2026-12-14）**：Flutter 3.50.3 / Dart 3.14.3（CI 钉版，两工程 `pubspec.yaml` 钉 `sdk: ^3.14.0`）、Gradle wrapper 9.9.1 + AGP 9.1.1 + JDK 17；各工具路径与第三方 SDK 登记见仓库根 `toolchain.json`（本机覆盖 `toolchain.local.json`，不入库），用 `python tools/run.py check-toolchain --probe` 探测。
>
> **未决外部项**：Windows 驱动正式签名（Attestation/EV，现为测试签名，见 05 号规划风险项）；Android 真机安装/播放验收**已有工具但暂未接入 CI**——`android/deploy.py` 支持安装/卸载 APK、刷入/卸载 KSU 模块、重启与只读状态，设备须显式 `--serial`，命令与已知坑见 `docs/20-执行/Android构建部署速查-2026-12-06.md`（2026-12-04「真机验收暂未接入 CI」裁定不变：工具在手、CI 不跑真机）。

---

## 1. 目录结构全景

```text
installer/
├── README.md                      # 本文档：发行与安装工程总纲
├── release.py                     # 统一发布编排（预检→构建→分档打包→交付归集；本轮不发布）
├── pack.py                        # 统一打包入口（pack --platform <p>；转发 packkit/<p>/cli.py）
├── build/                         # 构建层：统一 build.py + windows/linux/android 平台构建（Windows 全栈实现在 build/windows/；资源包构建在 build/resources/；watch_daemon.dex 在 build/android/）
├── packkit/                       # 打包工具链内核（平台无关内核 + windows/ + linux/ + android/ 平台层，见 docs/07）
├── tests/                         # packkit 内核单测（windows/linux/android 三层，CI 同跑）
├── docs/                          # 详细架构与技术设计文档
│   ├── 01_distribution_architecture.md   # 发行架构总纲与跨平台分发规范
│   ├── 02_windows_installer_design.md     # 自研 Windows 安装程序设计方案
│   ├── 03_linux_packaging_spec.md        # Linux (DEB/AppImage/Flatpak/Snap) 打包规格
│   ├── 04_mobile_macos_spec.md           # Android & macOS 打包与签名规范
│   ├── 05_installer设计与实施规划-2026-11-06.md  # 子项目总体设计、选型调研与阶段计划
│   └── 07_打包工具链分层与发布编排-2026-11-20.md # 工具链分层、命名规范、驱动门禁、发布编排
├── shared/                        # 跨平台共享资源与元数据
│   ├── README.md                  # 共享资源说明
│   ├── assets/                    # 图标、横幅、徽标 (.ico, .png, .svg)
│   ├── license/                   # 许可协议文本 (EULA, LICENSE, 三方声明)
│   └── metadata/                  # 应用元数据 (app_info.json, 多语言描述)
├── windows/                       # Windows 发行与打包体系
│   ├── README.md                  # Windows 打包体系说明
│   ├── pack.py                    # Windows 打包 CLI 薄壳（四模式，实现见 packkit/windows）
│   ├── tests/                     # pack.py CLI 契约自测（CI 同跑）
│   ├── portable/                  # 便携版 (Portable Zip) 说明
│   │   └── README.md
│   └── custom_installer/          # 自研安装程序子项目 (AuraDSP Setup Wizard)
│       ├── README.md              # 自研安装程序说明
│       ├── architecture.md        # 安装程序内核、Payload、驱动注册架构详解
│       ├── bootstrapper/          # C++ 引导壳（零第三方依赖，stored-zip 解包 + SHA256 校验）
│       └── wizard/                # Flutter 安装向导 auradsp_setup（极光 UI + 安装引擎）
├── linux/                         # Linux 发行与打包体系
│   ├── README.md                  # Linux 打包说明与运行时矩阵
│   ├── pack.sh                    # 转发壳：bash pack.sh 命令行不变
│   ├── pack.py                    # Linux 打包 CLI 薄壳（实现见 packkit/linux）
│   ├── shared/                    # desktop 入口等共享静态资源
│   ├── deb/                       # Debian / Ubuntu (.deb) 规格说明
│   │   └── README.md
│   ├── driver/                    # snd-aloop 驱动配置包说明
│   ├── appimage/                  # AppImage 规格、AppRun 与工具钉版表
│   │   └── README.md
│   ├── portable/                  # tar.gz 便携包说明与包内 README
│   ├── flatpak/                   # Flatpak (Flathub 商店预留)
│   │   └── README.md
│   └── snap/                      # Snapcraft (Snap 商店预留)
│       └── README.md
├── android/                       # Android 发行套件 (APK / AAB / KSU)
│   ├── README.md                  # 移动端签名、分包与产物输出规格、真机部署口径
│   ├── pack.py                    # Android 打包 CLI 薄壳（实现见 packkit/android）
│   ├── deploy.py                  # 真机部署 CLI 薄壳（安装/卸载 APK、刷入/卸载 KSU 模块、重启、状态）
│   └── pack.sh                    # 转发壳：bash pack.sh 命令行与 pack.py 一致
└── macos/                         # macOS 发行套件 (.app / DMG)
    └── README.md                  # 桌面端公证、代码签名与 DMG 制作规范
```

---

## 2. 目标发行产物矩阵 (Dist Matrix)

无论在何种平台、执行何种打包任务，**最终生成的发布包全部统一归集到根目录下的 `dist/` 目录**。

| 目标平台 | 产物形态 | 文件命名范式 | 特性与适用场景 |
| :--- | :--- | :--- | :--- |
| **Windows x64** | **绿色便携版** | `dist/AuraDSP-Windows-x64-v<ver>.zip` | 解压即用，不写注册表，配置与声学资源就地保存 |
| **Windows x64** | **自研安装版** | `dist/AuraDSP-Setup-x64-v<ver>.exe` | 自主设计现代 UI、自动注册 ASIO/VAIO 驱动桥、快捷方式、控制面板卸载 |
| **Linux x64** | **DEB 安装包** | `dist/auradsp_<ver>_amd64.deb` | 面向 Debian/Ubuntu/Mint/Deepin 等 APT 系发行版，集成系统图标与菜单 |
| **Linux x64** | **AppImage** | `dist/AuraDSP-v<ver>-x86_64.AppImage` | 通用独立单文件运行包，针对 PipeWire/PulseAudio 解耦优化，跨主流发行版免安装 |
| **Linux x64** | *Flatpak (预留)* | `dist/org.auradsp.AuraDSP.flatpak` | 沙盒化现代应用分发，Flathub 官方上架标准 |
| **Linux x64** | *Snap (预留)* | `dist/auradsp_<ver>_amd64.snap` | Canonical Ubuntu 软件商店集成分发 |
| **Android** | **Release APK（split）** | `dist/AuraDSP-v<ver>-android-arm64-v8a.apk` / `-armeabi-v7a.apk` | 按 ABI 切分的侧载包，主流真机与老设备各取所需 |
| **Android** | **Release APK（universal）** | `dist/AuraDSP-v<ver>-android-universal.apk` | 手机与车载系统通用侧载安装包 |
| **Android** | **App Bundle** | `dist/AuraDSP-v<ver>.aab` | Google Play 官方分发包 |
| **Android** | **KSU 模块** | `dist/AuraDSP-KSU-v<module_ver>-code<code>.zip` | Root 模式效果库注册（可选件，版本线取自 `core/android/ksu_module/module.prop`） |
| **macOS** | **DMG 镜像** | `dist/AuraDSP-v<ver>-macOS.dmg` | 包含已签名公证的 `AuraDSP.app` 与 `/Applications` 软链接 |

---

## 3. 设计原则与工程纪律

1. **源产物独立性 (Decoupled Build)**：
   - 打包体系本身不承担复杂的 C++ 编译或 Flutter 核心业务代码编译。
   - 打包流水线严格依赖于前置阶段已生成的编译产物（例如 `core/.../out/Release` 与 `app/.../build/...` 阶段的二进制），打包工具只负责**搬运、校验、封装、压缩、生成元数据和建立安装壳**。
2. **零环境污染 (No System Pollution)**：
   - 打包脚本不修改主机全局状态。
   - Linux AppImage 严防把主机独占的显卡或底层音频驱动 `.so` 强行打包进去；Windows 便携版严禁在目标机器上留下残留注册表。
3. **单向产物汇聚 (Unified Dist)**：
   - 所有中间打包临时文件放入各平台目录下的 `.tmp/` 或 `build/` 中并被 `.gitignore` 排除。
   - 唯有经过哈希校验的最终发布文件才被拷贝或移动到 `dist/`。
4. **统一命名与版本真相源 (Single Version Source)**：
   - 应用版本号统一从 `app/auradsp_app/pubspec.yaml`（或统一的 version 配置文件）动态解析提取，杜绝各平台打包脚本内硬编码版本号导致的分歧。

### 发布入口（2026-12-26 统一口径）

- **统一入口（推荐）**：`python tools/run.py pack --platform <windows|linux|android> ...`
  （`pack-<p>` 为等价别名；一键构建并打包统一用 `pack --platform <p> --build`，
  Windows 等价 `--build-staging --build-installer`；`--config Release|Debug` 三端同名同义（Windows 同时作用于 staging 与 installer），
  Windows `--build-type` 为兼容别名）。
- **仅构建**：`python tools/run.py build --platform <p> ...`（`build-<p>` 为等价别名）。
- **单平台打包（薄壳，契约不变）**：`python installer/windows/pack.py ...` / `python installer/linux/pack.py ...`
  / `python installer/android/pack.py ...`
  （或历史入口 `bash installer/linux/pack.sh ...`、`bash installer/android/pack.sh ...`），命令行契约不变。
- **遗留兼容**：`build-windows --package` 只做驱动签名校验并压出便携 zip，不产出 Setup/driver/portable 发行包；
  完整打包请用 `pack --platform windows --build`。
- **一轮完整交付**：`python installer/release.py [--platform windows|linux|android] --round <NN>`
  —— 预检门禁 → 分档打包 → 归集 `deliver-r<NN>/` → 大写哈希清单 + 说明卡 →
  平台自检。`--plan` 只读，`--dry-run` 只做资产探测。
  - Windows：**light 先、full 后**，四件（Setup/Full/Light/Driver）；
  - Linux：四件（deb / 驱动 deb / AppImage / tar.gz），**单档位**——
    产物名不含档位后缀，两档会互相覆盖（`release.py` 直接拒绝）；
  - Android：**单档位 `release`**，一次出 split APK（arm64-v8a / armeabi-v7a）
    + universal APK + AAB + 可选 KSU 模块；`--android-ksu auto|require|skip`
    控制 KSU（默认有 HAL 效果库就打包）；签名走 `AURADSP_KEYSTORE*` 四环境变量
    （或 `toolchain.local.json` 的 `signing.android` 段，支持 `*_password_cmd`），
    缺一即回退 debug 并只告警；加 `--signature-mode production` 则把缺签名升级为硬失败
    （防 debug 签名溜进发布产物；2026-12-16 起 Android 也接受该开关）。`--sign` 在 Android 上会被明确拒绝。
- **交付门禁（INS-05）**：未指定 `--publish` 的交付轮次同样要求 main 分支、干净工作区、tag 指向 HEAD（预检与构建后各查一遍）；本地试打用 `--dev` 把三项降为 WARN 并在说明卡标记 `dev=yes`（与 `--publish` 互斥）。
- **发布**：`--publish` 经 `gh` CLI 把交付目录资产上传到 GitHub Release（tag = 版本 tag；要求 main 分支、干净工作区、tag 指向 HEAD、gh 可用、HEAD 提交的 CI 运行全绿；已存在 Release 时 `upload --clobber`）。未指定 `--publish` 时只归集不发布。
- **静默安装退出码（INS-51）**：仅 `/silent`、`--silent`、`/S` 按 0 成功 / 1 失败 / 2 降级完成 / 3 需重启 / 4 需提权且无法继续退出，显式静默会随提权参数传播，bootstrapper 透传向导退出码；`--auto-start` / `--auto-uninstall` 是交互提权续跑标志，不改变完成页/错误页行为；`QuietUninstallString` 保持 `"<InstallDir>\uninstall.exe" /silent`。详见 `docs/02_windows_installer_design.md` §4.3。
- **进度小窗**：构建（`build`/`build-*`）、三端打包（`pack`/`pack-*`）、`release.py` 与测试 runner 默认打开进度小窗（`tools/build/progress_ui.py`；Linux 无显示环境静默跳过），`--no-progress-ui`（构建/打包/发布）或环境变量 `AURADSP_NO_UI=1` 可关；只读调用（`--help`/`--plan`/`--verify`/`--what-if`）不开窗。终端日志随构建进度实时输出，不压到结束才打印。
- 分层、命名规范与驱动门禁细则见 `docs/07_打包工具链分层与发布编排-2026-11-20.md`。

---

## 4. 详细技术方案导航

深入了解各个技术环节的架构设计与实现细则，请参阅 `docs/` 目录：
- [01. 全平台发行架构与产物规范](docs/01_distribution_architecture.md)
- [02. 自研 Windows 安装程序设计方案](docs/02_windows_installer_design.md)
- [03. Linux (DEB / AppImage / Flatpak / Snap) 规格方案](docs/03_linux_packaging_spec.md)
- [04. Android 与 macOS 发行与签名规格方案](docs/04_mobile_macos_spec.md)
- [05. installer 子项目设计与实施规划](docs/05_installer设计与实施规划-2026-11-06.md)
- [07. 打包工具链分层与发布编排](docs/07_打包工具链分层与发布编排-2026-11-20.md)

