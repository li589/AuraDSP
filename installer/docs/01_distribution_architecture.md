# AuraDSP 全平台发行架构与产物规范

本文档定义了 AuraDSP (JamesDSP Desktop & Multiplatform) 的全平台打包与发布技术架构，明确各平台编译产物如何被采集、校验、打包并最终汇聚到 `dist/` 根发布目录。

> **发布规范总则（2026-11-06 owner 裁定，本文件为其落点）**
> - **版本号**：格式 `vXX.XX.X`——主版本、次版本各最多两位数，修订号一位起；**首个正式版本为 v0.1.0**（此前 0.5.0 为开发期内部版本，不再沿用）。
> - **平台范围**：发行平台为 **Windows + Linux + Android**；Android 发版工具链已于 2026-12-04 落地（真机验收待做），macOS 仍为规格预留（不阻塞当前发行）。
> - **发行分支**：正式发行**只能从 `main` 分支构建**（开发走 `feature/* → dev → main` 单向合并，见 AGENT.md 分支策略）。
> - **发行门禁**：构建发行前，CI 十一个 job、各平台冒烟与 Dart 单测必须全绿；任一红灯不得发行。
> - **完整发行**：每个平台必须同时具备三件——**驱动包、便携包、正式安装包**（构成见 §2.3），缺一不算完整发行。
> - **前置条件**：`installer/` 子项目（打包工具链与各平台安装包实现）完善后方可首发；Linux 部分已于 2026-11-06 落地（见 `installer/linux/pack.sh` 与 05 号设计规划），Windows 部分按 02 号设计推进。
> - **资源包独立发行（2026-11-06 owner 裁定）**：资源包与软件本体**分开发行、独立版本线**——资源包版本从 `0.0.1` 起、tag 为 `resources-v{版本}`（与本体 `v{版本}` 严格区分，见 §2.4）；本体发版**不重复附带**资源包，仅当资源内容真有变更时才发新的资源包版本。
> - **存储口径**：GitHub **Release 资产与 Actions artifacts 是两套独立存储**（见 §5 注记）——Release 单文件 <2 GiB、单 Release ≤1000 个资产、总容量与带宽官方明确不限；artifacts 有账户配额，靠 `retention-days` 控制保留期。两者不可混淆。

---

## 1. 发行流水线总览 (Pipeline Architecture)

AuraDSP 的发布流程采用“**两阶段解耦模型**”：
1. **阶段一（Build & Stage）**：负责编译 C++ 原生引擎、驱动常驻桥、插件隔离宿主，以及 Flutter 桌面端/移动端宿主，并将二进制与声学资源按各平台目录规范对齐（Staging）。
2. **阶段二（Pack & Distribute）**：由 `installer/` 目录下的打包工具链读取 Staging 目录中的规范产物，完成资源内嵌、压缩封装、代码签名、注册表配置、桌面文件集成，最终生成各平台面向终端用户的安装包或独立便携包并输出至 `dist/`。

```mermaid
flowchart TD
    subgraph S1["阶段一: 源码编译与产物收集 (Build & Stage)"]
        SrcCPP["C++ 引擎与驱动<br/>(auradsp_engine, bridges, plugin_hosts)"] --> StageBin["Staging 目录<br/>(dist/AuraDSP-Windows-x64<br/>dist/AuraDSP-Linux-x64)"]
        SrcFlutter["Flutter 应用本体<br/>(auradsp_app UI Runner + assets)"] --> StageBin
        SrcRes["声学资源库<br/>(DDC / Convolver / Liveprog)"] --> StageBin
    end

    subgraph S2["阶段二: 发行打包流水线 (installer/ Tools)"]
        StageBin --> WinPack["installer/windows/"]
        StageBin --> LinuxPack["installer/linux/"]
        StageBin --> MobilePack["installer/android/ & macos/"]

        WinPack --> WinZip["便携压缩: AuraDSP-Windows-x64.zip"]
        WinPack --> WinSetup["自研安装向导: AuraDSP-Setup-x64.exe"]

        LinuxPack --> LinuxDeb["APT 安装包: auradsp_amd64.deb"]
        LinuxPack --> LinuxAppImage["通用免安装: AuraDSP-x86_64.AppImage"]
        LinuxPack -.-> LinuxStore["(预留) Flatpak / Snap"]

        MobilePack --> AndroidApk["Android: .apk / .aab"]
        MobilePack --> MacosDmg["macOS: .dmg"]
    end

    subgraph S3["阶段三: 最终成果归集 (Unified dist/)"]
        WinZip --> DistRoot["dist/ 发布根目录"]
        WinSetup --> DistRoot
        LinuxDeb --> DistRoot
        LinuxAppImage --> DistRoot
        LinuxStore --> DistRoot
        AndroidApk --> DistRoot
        MacosDmg --> DistRoot
    end
```

---

## 2. 版本号与命名规范 (Versioning & Naming Standard)

### 2.1 统一版本真相源 (Single Source of Truth)
AuraDSP 的版本号统一定义在 `app/auradsp_app/pubspec.yaml`：
```yaml
version: 0.1.0
```
其中：
- `0.1.0` 为版本号 `Major.Minor.Patch`，格式受发布总则约束：对外标签写作 `v0.1.0`（`vXX.XX.X`——主、次版本各最多两位数，修订号一位起；修订号超过 9 时进位次版本）。首个正式版本即 `v0.1.0`。
- 未显式书写 `+构建号` 时，`version_resolver` 默认 `BUILD_NUMBER=1`；对外版本与构建清单版本均保持 `0.1.0`，内部完整版本仍为 `0.1.0.1`。

> **模块独立版本线（2026-12-08 起）**：Magisk / KernelSU 模块只含 HAL 引擎与挂载逻辑、不含 App，走独立版本线。首版同为 `0.1.0`，定义源为 `core/android/ksu_module/module.prop`（`version=` / `versionCode=`），产物名 `AuraDSP_Engine_v{版本}.zip`。主线 App 与模块版本解耦、可各自演进；完整口径见 [`docs/10-架构/版本双线规范-2026-12-08.md`](../../docs/10-架构/版本双线规范-2026-12-08.md)。

在跨平台打包工具启动时，由 `installer/shared/version_resolver.py` 直接解析 `pubspec.yaml`，向各平台打包工具导出统一的环境变量：
- `AURADSP_VERSION="0.1.0"`
- `AURADSP_BUILD="1"`
- `AURADSP_FULL_VERSION="0.1.0.1"`
- `AURADSP_TAG="v0.1.0"`

### 2.2 产物命名范式
所有存入 `dist/` 的发行文件名必须遵循严谨、自解释的命名结构，方便终端用户识别与 CI 自动抓取：

```text
AuraDSP-Windows-x64-v{VERSION}.zip          # Windows 64位绿色便携版
AuraDSP-Setup-x64-v{VERSION}.exe            # Windows 64位自研安装程序
auradsp_{VERSION}_{BUILD}_amd64.deb         # Linux Debian/Ubuntu APT 包
AuraDSP-v{VERSION}-x86_64.AppImage          # Linux 64位通用 AppImage
org.auradsp.AuraDSP-{VERSION}.flatpak       # Linux Flatpak 商店包（预留）
auradsp_{VERSION}_amd64.snap                # Linux Snap 商店包（预留）
AuraDSP-v{VERSION}-android-arm64-v8a.apk    # Android 64位真机包（split）
AuraDSP-v{VERSION}-android-armeabi-v7a.apk  # Android 32位兼容包（split）
AuraDSP-v{VERSION}-android-universal.apk    # Android 全架构通用包
AuraDSP-v{VERSION}.aab                      # Android Google Play 商店包
AuraDSP-KSU-v{MODULE_VERSION}-code{CODE}.zip # Android KSU 模块（独立版本线）
AuraDSP-v{VERSION}-macOS-Universal.dmg      # macOS 通用架构 DMG 安装镜像
AuraDSP-Driver-x64-v{VERSION}.zip           # Windows 驱动包（AuraVAIO 驱动 + install_driver.ps1）
auradsp-driver-loopback_{VERSION}-{DRIVER_REVISION}_all.deb   # Linux 驱动包（snd-aloop 自启配置，独立 revision，见 03 §6）
AuraDSP-Linux-x64-v{VERSION}.tar.gz         # Linux 便携包（AppImage 的等价补充形态）
```

### 2.3 完整发行构成（每平台三件，缺一不可）

| 平台 | 驱动包 | 便携包 | 正式安装包 |
| :--- | :--- | :--- | :--- |
| Windows | `AuraDSP-Driver-x64-v{VERSION}.zip`（AuraVAIO 驱动 + `install_driver.ps1`，含 DRV 规约残留清理） | `AuraDSP-Windows-x64-v{VERSION}.zip`（绿色包） | `AuraDSP-Setup-x64-v{VERSION}.exe`（自研安装向导，见 02） |
| Linux | `auradsp-driver-loopback_{VERSION}-{DRIVER_REVISION}_all.deb`（snd-aloop 模块自启 + 参数配置，独立 revision，见 03 §6） | `AuraDSP-v{VERSION}-x86_64.AppImage` + `AuraDSP-Linux-x64-v{VERSION}.tar.gz` | `auradsp_{VERSION}_amd64.deb`（见 03 §2） |

Android 不套用桌面「驱动包 + 便携包 + 安装包」三件式：一次 `release` 档位
产出 split APK（arm64-v8a / armeabi-v7a）+ universal APK + AAB，KSU 模块
（`AuraDSP-KSU-v{MODULE_VERSION}-code{CODE}.zip`）按 HAL 效果库是否在位可选
附带。KSU 版本线取自 `core/android/ksu_module/module.prop`，与本体版本独立。

资源包（§2.4 / §4）独立发行，不随本体 Release 重复附带，不计入三件构成；本体 Release 说明中必须写明配套资源包的版本、下载地址与校验值（引用契约见 §4）。

### 2.4 资源包版本线（独立于本体，2026-11-06 owner 裁定）

资源包（声学资源库：DDC 曲线 / IR 卷积库 / Liveprog 脚本及其扩展包）与软件本体分开发行，理由是体量悬殊：本体安装包以十 MB 计，资源全量包以百 MB 计；若随本体每版重复附带，既浪费发布带宽，也让用户在每次升级时重复下载未变更的大文件。

- **版本规则**：独立序列，格式同为 `X.Y.Z` 数字版本，**首版 `0.0.1`**，只随资源内容变更递增，与本体版本（如 `v0.1.0`）无对应关系。哪个本体版本配套哪个资源包版本，以本体 Release 说明中的「配套资源包」条目为准（见 §4 引用契约）。
- **tag 命名**：`resources-v{版本}`（如 `resources-v0.0.1`）。前缀 `resources-` 与本体 tag `v{版本}` 严格区分、避免撞名；同时 §5 的本体发行流水线以 `v*` 为触发条件，`resources-v*` 不会误触发本体发行（将来资源包自动化时用独立的 `resources-v*` 触发条件，二者互不干扰）。
- **Release 形态**：标题建议 `AuraDSP 资源包 resources-v{版本}`；资产为 `installer/build/resources/build_packages.py`（`python tools/run.py res-build`）的产出（文件名不含版本号，版本由 tag 承载）：`auradsp-resource-core.zip`、`auradsp-resource-full.zip`、`auradsp-addon-headphone-ddc.zip`、`auradsp-addon-acoustic-spaces.zip`、`auradsp-addon-community-tuning.zip`，外加该 Release 专属的 `SHA256SUMS.txt`（§3 同格式）。
- **何时发新版**：仅当资源内容真有变更（曲线 / IR / 脚本增删改）时；本体发版、修复、重打包均不触发资源包发版。
- **历史 `v0.5.0` 的处置**：现有 `v0.5.0` Release 实为资源包性质的历史发行（2026-10-12），**先保留、不动**；待 `resources-v0.0.1` 建好并校验通过（资产齐全、SHA256 对得上、可正常下载）后，再由 owner 决定删除或保留，删除动作不在任何自动化流程内。在新资源包 Release 就绪前，文档与说明中不把 `v0.5.0` 作为规范引用目标，新引用一律指向 `resources-v*` 系列。
  - **处置结果（2026-11-20 owner 裁定并执行）**：既有 `v0.5.0` Release 已直接改名承接资源包版本线——在同一提交 `4fe1175c` 上新建 tag `resources-v0.0.1`（tag 说明沿用原文），Release 改指新 tag 并更名为「AuraDSP 资源包 0.0.1 — 统一声学资源库与分发包」（正文版本号一并订正，5 个资产原样保留），旧 tag `v0.5.0` 已删除。自此资源包版本线正式启用：资源包按 `x.x.x` 格式单独发版、tag 为 `resources-v{版本}`；软件包维持现行 `vxx.xx.xx`（每段最多两位数）口径不变。

---

## 3. 发行产物完整性清单与校验机制 (Integrity & Checksums)

在打包流水线的最后一步，必须对 `dist/` 目录下生成的所有最终产物自动生成校验和清单：
- `dist/SHA256SUMS.txt`：包含所有正式发布包的 SHA-256 哈希值。
- `dist/RELEASE_NOTES.md`：本次版本的更新日志与分发说明。

**校验清单格式示例**：
```text
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  AuraDSP-Windows-x64-v0.1.0.zip
a8f5f167f44f4964e6c998dee827110c01759f33b30bcd8822533036ca6d5f70  AuraDSP-Setup-x64-v0.1.0.exe
7d1a54127b222502f5b79b5fb0803061152a44f92b37e23c65c541ce5d5eabc1  auradsp_0.1.0_amd64.deb
b5a2c96250612366ea8c4146d73f5d44547047106130ea0945a1a227a80c611e  AuraDSP-v0.1.0-x86_64.AppImage
```

---

## 4. 依赖管理与资源分发策略 (Asset Distribution Strategy)

AuraDSP 包含较为庞大的声学核心资源库（DDC 耳机校准曲线、IR 脉冲响应卷积库、Liveprog 声学着色脚本）：
1. **核心随包预设 (In-Box Presets)**：
   - 随主程序安装包或便携包内置分发，保证开箱即用。
   - 存放在运行目录的 `resources/` 下。
2. **独立资源包 Release (Standalone Resource Release)**：
   - 由 `installer/build/resources/build_packages.py`（`python tools/run.py res-build`）生成（core 约 20MB / full 约 180MB / addons 若干，如 AutoEq 完整耳机库万条曲线），按 §2.4 的独立版本线单独发 Release，不塞入基础安装包以控制安装程序体积（建议主安装包控制在 60MB~90MB 以内），本体发版时不重复上传这些资产。
   - **引用契约（本体如何指向资源包）**：
     - 每个本体 Release 的说明（`RELEASE_NOTES.md` 与 GitHub Release 正文）必须包含「配套资源包」条目：资源包版本号、tag、下载地址与 SHA-256 校验值（抄自资源包 Release 的 `SHA256SUMS.txt`）。
     - 下载地址为版本钉死的直链，不用浮动地址：`https://github.com/li589/AuraDSP/releases/download/resources-v{RESVER}/auradsp-resource-full.zip`（addons 同理换文件名）。钉死版本保证校验值长期有效、配套关系可复现。
     - 用户（及将来的向导内下载功能）取得资源包后，必须先比对 SHA-256 与上述条目一致才可导入；导入合并语义与打包侧一致（core→full→addons 顺序覆盖、`user_data/` 隔离，见 `installer/windows/pack.py` 的资源合并规则）。
     - 校验执行点（2026-11-08 审计补齐，此前只有契约没有代码）：`build_packages.py` 构建后在 `dist/resources/` 生成 `SHA256SUMS.txt` 随 Release 发布；`pack.py` 合并资源包时若同目录存在该文件，逐包对账（未登记或哈希不符直接拒绝合并），fixture 测试覆盖放行/拒绝两路。App 运行时无资源包导入路径，用户手工放散文件时靠引擎逐文件门卫（IR/DDC 加载校验）兜底。
     - 本体安装包 / 便携包内置 core 预设保证开箱即用（上文第 1 点）；full 与 addons 属可选扩展，由用户从资源包 Release 按需获取。

---

## 5. CI/CD 自动化发布集成路线 (CI/CD Matrix)

**现状（2026-12-28 订正，INS-93）**：CI 只做 **fixture 级**的打包冒烟——用合成产物走通 `pack.py`／packkit 与发布自检，**不产出可发布的安装包**。正式产物由维护者在各平台本机经 `installer/release.py` 编排产出（见 `installer/README.md`「发布入口」；交付轮次默认要求 `main`、干净工作区、tag 指向 HEAD，`--dev` 可放行本地试打；`--publish` 另要求 HEAD 提交的 CI 全绿）。仓库里实际存在的工作流：

| 工作流（job） | 执行环境 | 做什么 | 与发行的关系 |
| :--- | :--- | :--- | :--- |
| `windows-installer.yml`（`build-and-pack`） | `windows-latest` | 构建向导与引导壳 → packkit 单测与发布计划冒烟 → `pack.py` fixture 全模式冒烟（含 Setup 拼装与 `--verify`） | 不出正式包；验证 Windows 打包链无回归 |
| `linux-pack.yml`（`pack`） | `ubuntu-latest` | packkit 内核与 Linux 平台层单测 → 合成 fake bundle → 打 deb／驱动 deb／tar.gz → 结构与权限断言 → `release.py --platform linux` 端到端（四件 + deliver-r1 + 哈希自校验） → 多档位必须被拒 | 不出正式包；验证 Linux 打包链与发布编排 |
| `ci.yml`（`build-app-linux`／`build-app-android`） | `ubuntu-latest` | 只构建 App（Android 另把构建产物作为 artifact 上传） | 构建产物，不是发行包 |

**尚未自动化（规划，未排期）**：tag 触发的各平台正式打包 job、macOS 打包（`installer/macos/` 目前只有 README）、汇集各平台产物生成 `SHA256SUMS.txt` 并发布 GitHub Release 的 job。旧版本文档里的 `package-windows`／`package-linux`（`ubuntu-22.04`）／`package-android`／`package-macos`（`bash installer/macos/pack.sh`）／`release-publish` 五个 job **都不存在**，勿按它们排错；2026-11 的两份实施计划（`installer/docs/05_…`、`docs/20-执行/Windows安装程序与打包脚本实施计划-…`）提到的同名 job 指的也是这项未落地的规划。

**发行门禁（与发布总则一致，CI 流水线必须强制）**：

1. 发行构建只接受 `main` 分支上、且标签为 `vXX.XX.X` 格式的提交；标签版本必须与 `pubspec.yaml` 一致（由 version_resolver 校验，不一致即中止）。
2. 触发发行前，该提交的 CI 十一个 job 必须全绿（success），且各平台冒烟（Windows 全量 / Linux 口径 / Android 静态契约）与 Dart 单测无 FAIL。
3. 每平台产物齐备且通过 `dist_manifest.py --check` 与 SHA256 清单校验后，才允许 publish 到 GitHub Release；Android 的完整交付为 split APK ×2 + universal APK + AAB（KSU 模块可选）。
4. 工具强制（INS-05，2026-12-29）：`installer/release.py` 的交付轮次（未加 `--publish`）同样执行 main 分支、干净工作区、tag 指向 HEAD 三项硬门（预检与构建后复检，git 查询失败按不通过处理）；本地试打用 `--dev` 降为 WARN 并在说明卡标记 `dev=yes`（与 `--publish` 互斥）。`--publish` 额外要求 HEAD 提交存在 CI 运行记录且全部完成并成功（`gh run list --commit HEAD`，fail-closed：缺 gh、查询失败、无记录、未完成、失败/取消均拒绝）。`ci.yml` 的 push 触发分支已含 `main`，保证 dev→main 合并后该提交有 CI 运行记录。

**存储与配额注记（勿混淆）**：GitHub Release 资产与 Actions artifacts 是两套独立存储，互不占用——
- **Release 资产**：单个文件 <2 GiB、单个 Release 最多 1000 个资产，**总容量与下载带宽官方明确不限**。资源包按 §2.4 独立发 Release，不受 artifacts 配额影响，本体发版不重复附带它纯粹是为省带宽与用户下载量，不是空间不够。
- **Actions artifacts**：CI 中间产物存储，有账户级配额（本仓库曾因默认 90 天保留囤积 128 个占满）。`ci.yml` / `windows-installer.yml` 的 `upload-artifact` 必须显式设置 `retention-days`（现行 **7 天**：足够失败排障与复跑取证，又不长期囤积）；新增上传步骤不得省略。已囤积的旧 artifacts 由 owner 在 GitHub 网页端删除（API 令牌无此权限）。

