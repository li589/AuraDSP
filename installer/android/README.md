# Android 发行规范 (APK / AAB / KSU)

本目录定义 AuraDSP 面向 Android 平台的签名、打包与分发标准。实现收在
`installer/packkit/android/`（与 Windows/Linux 同分层），本目录只放薄入口：

```text
installer/android/
├── pack.py     # CLI 薄壳（导入 packkit.android.cli.main）
├── pack.sh     # 转发壳，命令行与 pack.py 一致
├── deploy.py   # 真机部署薄壳（导入 packkit.android.deploy.main）
└── README.md   # 本文档
```

> **状态（2026-12-06）**：真机部署工具已集成——安装/卸载 APK、刷入/卸载
> KSU 模块、重启（可等待启动完成）、只读状态报告全部走
> `installer/android/deploy.py`（实现 `installer/packkit/android/deploy.py`），
> 设备口径收敛为「必须显式 --serial / AURADSP_ANDROID_SERIAL」＋可选白名单
> `AURADSP_ANDROID_ALLOWED_SERIALS`。真机播放验收仍不接入 CI
> （2026-12-04 裁定不变），设备登记见
> `docs/20-执行/Android测试设备登记-2026-12-03.md`。
>
> **日常命令见 [`docs/20-执行/Android构建部署速查-2026-12-06.md`](../../docs/20-执行/Android构建部署速查-2026-12-06.md)**：
> 构建 HAL/APK、打包 KSU、刷入/回滚、模块覆盖安装的正确顺序、Enforcing 与
> versionCode 等已知坑，都在那一页，不要每次现拼 adb。

---

## 1. 产物矩阵与命名

默认输出 `dist/android/`；走 `release.py` 时归集到 `dist/deliver-rNN/`。
交付名 = 构建名（Android 没有 Windows 那种「构建名带批次、交付名去批次」的
改名需求）。

| 产物 | 文件名 | 说明 |
| :--- | :--- | :--- |
| split APK（64 位） | `AuraDSP-v<ver>-android-arm64-v8a.apk` | 主流真机 |
| split APK（32 位） | `AuraDSP-v<ver>-android-armeabi-v7a.apk` | 老设备 / 老车机 |
| universal APK | `AuraDSP-v<ver>-android-universal.apk` | GitHub Releases 侧载 |
| AAB | `AuraDSP-v<ver>.aab` | Google Play 分发包 |
| KSU 模块（可选） | `AuraDSP-KSU-v<module_ver>-code<code>.zip` | Root 效果库注册；版本线取自 `core/android/ksu_module/module.prop`，与本体版本独立 |

同目录还会生成：

- `SHA256SUMS.txt`：小写十六进制、LF、按文件名排序；
- `android-manifest.txt`：版本、ABI、逐产物 SHA256/字节数/签名状态。

`versionCode` 由 Flutter 按 ABI split 规则自动加成；KSU 的 `versionCode`
来自 `module.prop`，两者不要求相等（模块独立版本线）。

---

## 2. 打包入口

统一命令（与 Windows/Linux 同形；`build-android` / `pack-android` 为等价别名）：

```bash
# 1) 环境自检（只读）：SDK/NDK/JDK/GRADLE_USER_HOME
python tools/run.py build --platform android --verify
# 2) 仅构建（Flutter APK/AAB + HAL 效果库 + KSU 模块），不打包
python tools/run.py build --platform android --config Release
# 3) 一键构建 + 打包（推荐；正式发布用 --ksu require）
python tools/run.py pack --platform android --build --ksu require --config Release
# 4) 只归集现有构建产物（默认；不触发 Flutter/HAL/KSU 构建）
python tools/run.py pack --platform android
```

`--config` 统一构建配置（`Release`/`Debug`，大小写不敏感，默认 `Release`；仅 `--build` 生效）。
`--ksu` 策略：`auto`（默认，有 HAL 效果库就打包，缺 NDK/HAL 告警跳过）、
`require`（缺 HAL 效果库或构建前置失败即报错）、`skip`（跳过 HAL 与 KSU）。
`--what-if` 只推演路径与门禁，不构建/不复制/不写清单；有阻塞门（FAIL）时退出码 2、否则 0（INS-82，2026-12-28：此前恒为 0，`release.py` 以 check=True 调它拿不到失败信号）。签名校验在复制之前对源产物做：验签失败不会在 `--out` 留下「新产物 + 旧清单」。
薄壳直调等价：`python installer/android/pack.py`（命令行契约不变）。

**HAL 效果库自动构建（D7-A）**：`--build` 在 APK/AAB 之后、KSU 之前自动用
NDK toolchain + SDK CMake + Ninja 构建 `core/android/hal/effect`（`arm64-v8a`，
`android-34`，输出 `build/libauradsp_effect.so`）。`aidl-gen/gen-src` 缺失时
先用 SDK build-tools 的 `aidl` 自动生成；NDK/NDK toolchain/CMake/Ninja/aidl
缺失时 `--ksu auto` 告警跳过、`--ksu require` 失败；编译失败始终向上抛出。
`build --platform android --targets` 支持 `all,flutter,hal,ksu`（默认 `all` 含 HAL；
`--ksu skip` 且未显式指定 `hal` 时跳过 HAL；显式 `--targets hal` 缺依赖即失败）。

**SDK 默认来自仓库根 `toolchain.json` / `toolchain.local.json` 的 `android` 段**
（`sdk_root` / `ndk_root` / `java_home`）：显式 `ANDROID_HOME` → `ANDROID_SDK_ROOT` →
`ANDROID_SDK` 仍最高优先，其次 toolchain，最后回退 `app/auradsp_app/android/local.properties`；
JDK 取 `JAVA_HOME` → toolchain `android.java_home` → `tools.java` → PATH。子进程环境由
`child_signing_env()` 叠加 toolchain `env` 段（如 `GRADLE_USER_HOME`）与签名四变量。

`--build` 的固定顺序（实现见 `packkit/android/build.py`）：

1. `flutter build apk --release --split-per-abi`
2. `flutter build apk --release`（universal）
3. `flutter build appbundle --release`
4. HAL 效果库（NDK toolchain + SDK CMake + Ninja；`--ksu auto` 缺前置告警跳过）
5. `core/android/ksu_module/build_module.py`（HAL 效果库在位时）

三条 Flutter 命令都带 `--target-platform android-arm,android-arm64` 与
`--no-tree-shake-icons`（后者是仓库硬性要求：动态 `IconData` 会被摇树裁成
空白）。`abiFilters` 只在非 split 构建生效——AGP 不允许它与
`--split-per-abi` 的 splits 同时存在（2026-12-04 实跑定罪）。

### 2.1 排障与单组件（手工 HAL / 发布编排）

需要单独重跑 HAL 或手工控制构建步骤时：

```bash
# 只构建 HAL 目标（缺 NDK/CMake/Ninja/aidl 直接失败；aidl-gen 缺失时自动生成）
python tools/run.py build --platform android --targets hal --config Release
# 只构建 Flutter APK/AAB
python tools/run.py build --platform android --targets flutter --config Release
# 只构建 KSU 模块（要求 HAL 效果库已在位）
python tools/run.py build --platform android --targets ksu --ksu require

# 统一发布编排（单档位 release；产物归集到 deliver-rNN）
python installer/release.py --platform android --round 1 --build
python installer/release.py --platform android --round 1 --android-ksu skip
```

---

## 3. 真机部署入口（deploy.py）

`installer/android/deploy.py` 面向已授权的测试机做设备侧操作，实现收在
`installer/packkit/android/deploy.py`；命名与日志沿用 `[pack]` 前缀契约。

```bash
# 列出 adb 设备（不需要 --serial）
python installer/android/deploy.py --list-devices

# 只读状态：应用版本、Root、模块安装/启用、tmpfs 叠加与 xml bind 是否生效
python installer/android/deploy.py --serial <SN> --status

# APK 安装/卸载（默认按设备 ABI 选 split，其次 universal）
python installer/android/deploy.py --serial <SN> --install-app
python installer/android/deploy.py --serial <SN> --uninstall-app

# KSU 模块刷入/卸载：ksud 暂存，重启后生效
python installer/android/deploy.py --serial <SN> --flash-module
python installer/android/deploy.py --serial <SN> --uninstall-module

# 重启（--wait 轮询 sys.boot_completed，默认 180s 上限）
python installer/android/deploy.py --serial <SN> --reboot --wait
```

安全口径（2026-12-06 裁定，工具强制而非靠记忆）：

- **必须显式指定设备**：`--serial` 或环境变量 `AURADSP_ANDROID_SERIAL`；
  工具绝不在多设备/未知设备上猜测目标。
- 可选白名单 `AURADSP_ANDROID_ALLOWED_SERIALS`（逗号分隔，如
  `3B65CC01SWN00000`）——设置后名单外设备一律拒绝，用于把「某些机器
  严禁任何授权操作」固化成工具行为。
- adb 发现顺序：`--adb` → `AURADSP_ADB` → `PATH` →
  `ANDROID_HOME`/`ANDROID_SDK_ROOT` 的 `platform-tools/adb`。仓库不内置
  开发机路径（产品铁律）。
- 刷入/卸载模块只做 ksud 暂存，不自动重启；`--reboot --wait` 显式组合。
  卸载反悔（重启前）：`su -c 'ksud module restore <id>'`。
- 只依赖 KernelSU 系（含 SukiSU）的 `ksud module install/uninstall/restore`
  子命令；Magisk 设备请改用 `magisk --install-module`（不在本工具范围）。

单测：`python installer/tests/test_android_deploy_unit.py`（纯函数/命令
构造，不连设备）；真机行为由发布前的手工验证步骤覆盖。

---

## 4. 签名与密钥管理

**发布签名优先读四个环境变量，未设时由 `toolchain.local.json` 的 `signing.android` 段兜底**
（支持 `store_password_cmd` / `key_password_cmd` 避免明文），不读 `key.properties`：

| 变量 | 含义 |
| :--- | :--- |
| `AURADSP_KEYSTORE` | keystore 文件路径 |
| `AURADSP_KEYSTORE_PASSWORD` | keystore 口令 |
| `AURADSP_KEY_ALIAS` | key alias |
| `AURADSP_KEY_PASSWORD` | key 口令 |

- 生效四者**缺一**：Gradle 回退 debug 签名（仅限本地验证），`pack.py` 只告警、
  不失败，并在 `android-manifest.txt` 标注 `signing: debug`。
- 四者齐备：使用正式签名；`pack.py` 用 `apksigner verify --print-certs`
  验 APK、`jarsigner -verify` 验 AAB，签名损坏直接失败。
- 私钥**严禁入库**：`.gitignore` 已忽略 `*.keystore`、`*.jks`、
  `key.properties`；CI 只做 debug 签名，不接触发布密钥。
- `release.py --platform android --sign` 会被明确拒绝——Android 签名由
  环境变量决定，`--sign` 是 Windows Setup 专用参数。

---

## 5. 结构与质量门禁

`pack.py` 在归集前对每个产物做纯 Python（zipfile/struct）校验，Windows 与
Linux CI 同口径：

- APK / AAB 必须同时含 `libauradsp_engine.so`、`libauradsp_audio.so`、
  `libauradsp_projectm_bridge.so`；
- split APK 的 ABI 必须与文件名一致；universal 允许额外 ABI（如模拟器
  x86_64），但两个发行 ABI 必须在；
- 自家 `.so` 的所有 `PT_LOAD` 对齐必须 ≥ `0x4000`（Android 15+ 16KB 页）；
- KSU zip 必须含 `module.prop`、四个脚本、`sepolicy.rule` 与
  `files/libauradsp_effect.so`，且 `module.prop` 版本与打包上下文一致。

静态契约由两道门禁守着：

```bash
python test/smoke/smoke_android_installer_contract.py   # 文件/接线/CI/忽略规则
python installer/tests/test_android_pack_unit.py        # 命名/ELF/APK/AAB/KSU/清单
python test/runner.py --android                         # 全部 Android 静态门禁
```

---

## 6. CI J9（build-app-android）

`.github/workflows/ci.yml` 的 J9 先跑 `installer/tests/test_android_pack_unit.py`
（平台层纯函数），再按发布口径构建三形态（split / universal / AAB），然后跑
`python3 installer/android/pack.py --out dist/android --ksu skip`
做归集、验签与结构校验，最后上传 `dist/android/*` 与清单，`retention-days: 7`。

- CI 无 `AURADSP_KEYSTORE*` → debug 签名只 WARN；结构不合格仍红。
- KSU 需要 HAL 效果库，J9 不构建 HAL，故 `--ksu skip`；KSU 产物在带
  `core/android/hal/effect/build/libauradsp_effect.so` 的本机/发布机构建。
- Actions artifacts 只作同一 run 内排障，不是 Release 资产。

---

## 7. 发布与未接线项

- `installer/release.py --publish` 已接线：经 `gh` CLI 上传 GitHub Release（main/干净/tag/gh 门禁）；未指定 `--publish` 时只归集不投放。
- 真机 `adb install` / `logcat` / `dumpsys` 冒烟未接入（2026-12-04 裁定）。
- Google Play 上架所需的 Play App Signing / 隐私清单等商店侧流程不在本目录。
