# Android 与 macOS 发行与签名规范方案

本文档涵盖移动端（Android）与苹果桌面端（macOS）的标准打包、代码签名、分包与产物输出规格。

> **状态（2026-12-04）**：Android 发版工具链已落地（`installer/android/pack.py` + `installer/packkit/android/`，`release.py --platform android`，CI J9），真机安装/播放验收待做；macOS 仍为预留规格、未实现。正式发行平台见 [01_distribution_architecture.md](01_distribution_architecture.md) 发布总则。

---

## 1. Android 发行体系 (APK / AAB)

Android 平台的构建依托 Flutter 与 Gradle 体系。所有生成的安装包统一归集到 `dist/`。

### 1.1 产物矩阵
| 产物文件 | 格式 | 目标受众与场景 |
| :--- | :--- | :--- |
| `dist/AuraDSP-v<ver>-android-arm64-v8a.apk` | 单架构 APK | 现代主流 64 位手机与高端车载系统（体积最小） |
| `dist/AuraDSP-v<ver>-android-armeabi-v7a.apk` | 单架构 APK | 老旧 32 位设备与老款车载系统 |
| `dist/AuraDSP-v<ver>-android-universal.apk` | 通用胖 APK | GitHub Releases 供用户直接侧载（Sideloading），包含所有架构 |
| `dist/AuraDSP-v<ver>.aab` | Android App Bundle | Google Play 官方分发包（应用商店自动按设备拆分下发） |
| `dist/AuraDSP-KSU-v<module_ver>-code<code>.zip` | KSU 模块 | Root 模式效果库注册（可选；版本线取自 `core/android/ksu_module/module.prop`） |

### 1.2 签名与密钥管理 (Signing & Keystore)
1. **不读 `key.properties`**：release 签名优先读四个环境变量
   （`app/auradsp_app/android/app/build.gradle.kts`）：
   `AURADSP_KEYSTORE`、`AURADSP_KEYSTORE_PASSWORD`、`AURADSP_KEY_ALIAS`、
   `AURADSP_KEY_PASSWORD`；环境变量未设时由 `toolchain.local.json` 的
   `signing.android` 段兜底（支持 `*_password_cmd` 避免明文），经
   `child_signing_env()` 注入 Gradle 子进程。
2. **缺一即回退 debug 签名**（用户 2026-12-04 裁定）：本地验证可用，
   `pack.py` 只告警并在 `android-manifest.txt` 标注 `signing: debug`；
   发布产物必须带齐四项。签名损坏（`apksigner` / `jarsigner` 非零）仍失败。
   加 `--signature-mode production` 把缺签名升级为硬失败。
3. **私钥不入库**：`.gitignore` 忽略 `*.keystore`、`*.jks`、
   `key.properties`；CI 只做 debug 签名，不接触发布密钥。
4. **ProGuard / R8 混淆规则**：
   - 保持 C++ JNI / FFI 导出符号不被混淆。
   - 保持音频核心数据类序列化字段不被擦除。

### 1.3 命令行触发规格 (Pack Commands)
```bash
# 统一入口（推荐；与 build-android 成对；SDK/NDK/JDK 默认读 toolchain*.json 的 android 段）
python tools/run.py pack-android --build --ksu require
python tools/run.py build-android --verify

# 薄壳直调（契约不变）：构建 + 归集（split/universal/AAB + 可选 KSU）
python installer/android/pack.py --build
python installer/android/pack.py --build --ksu require

# 只归集现有构建产物 / 只推演
python installer/android/pack.py
python installer/android/pack.py --what-if

# 统一发布编排（单档位 release，归集到 deliver-rNN）
python installer/release.py --platform android --round 1 --build
```

`pack.py` 默认输出 `dist/android/`，并生成 `SHA256SUMS.txt`（小写/LF）与
`android-manifest.txt`。归集前校验：ABI 与文件名一致、三个自家 `.so` 齐全、
`PT_LOAD` 对齐 ≥ 0x4000（Android 15+ 16KB 页）、KSU zip 结构/版本一致。
CI J9（`build-app-android`）按同一口径构建三形态、跑 `pack.py` 验签与结构
校验，并上传 artifacts（`retention-days: 7`）。

### 1.4 projectM（MilkDrop）口径

与桌面同规（PM-NORM-1，规范正文见 07 §8.5）：桥
`libauradsp_projectm_bridge.so` 是发行必需件。Android 形态为
Gradle/CMake 目标——`core/android/engine/CMakeLists.txt` 无条件
`add_subdirectory` 引入桥工程，桥内静态链接 `vendor/libprojectm`
（GLES 开、其余特性口径与桌面 SDK 对齐）；`packkit/android/
artifacts.py` 把桥列入必需产物清单，缺失即拒包。无开关、无降级。

---

## 2. macOS 发行体系 (.app / DMG)

macOS 平台要求极其严格的代码签名（Code Signing）与苹果官方公证（Notarization），否则会在 Gatekeeper 拦截下提示“无法打开，因为无法验证开发者”。

### 2.1 产物矩阵
- `dist/AuraDSP-v<ver>-macOS-Universal.dmg`：苹果磁盘镜像，内含漂亮的项目背景图、带有光效的 `AuraDSP.app` 图标，以及指向 `/Applications` 文件夹的拖放快捷方式。
- `dist/AuraDSP-v<ver>-macOS.zip`：便携归档包。

### 2.2 签名与公证流程 (Hardened Runtime & Notarization)
1. **深度递归代码签名 (Deep Codesign)**：
   - 必须先对内部依赖的 C++ 动态库（如 `libauradsp_engine.dylib`）以及 Flutter 框架库单独签名：
     ```bash
     codesign --force --verify --verbose --sign "Developer ID Application: YourTeam" \
       --options runtime --entitlements entitlements.plist \
       "AuraDSP.app/Contents/Frameworks/..."
     ```
   - 最后对主执行程序与整个 App Bundle 签名：
     ```bash
     codesign --force --verify --verbose --sign "Developer ID Application: YourTeam" \
       --options runtime --entitlements entitlements.plist \
       "AuraDSP.app"
     ```
2. **苹果官方公证 (Notarization via notarytool)**：
   ```bash
   xcrun notarytool submit "AuraDSP.dmg" --keychain-profile "AC_PASSWORD" --wait
   # 公证通过后执行打标 (Staple)
   xcrun stapler staple "AuraDSP.dmg"
   ```
3. **DMG 生成工具选型**：
   采用主流开源工具 `create-dmg`，生成具有高质量窗口背景与图标网格对齐的标准 DMG 安装镜像。

