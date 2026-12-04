# Android 发行规范 (APK / AAB / KSU)

本目录定义 AuraDSP 面向 Android 平台的签名、打包与分发标准。实现收在
`installer/packkit/android/`（与 Windows/Linux 同分层），本目录只放薄入口：

```text
installer/android/
├── pack.py     # CLI 薄壳（导入 packkit.android.cli.main）
├── pack.sh     # 转发壳，命令行与 pack.py 一致
└── README.md   # 本文档
```

> **状态（2026-12-04）**：发版工具链已落地——split / universal / AAB /
> 可选 KSU 模块、验签、ABI 与 16KB 页对齐校验、命名归集、哈希清单、
> `release.py --platform android` 与 CI J9 均已接线。**真机安装/播放验收
> 暂未接入**（2026-12-04 裁定），设备登记见
> `docs/20-执行/Android测试设备登记-2026-12-03.md`。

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

```bash
# 只归集现有构建产物（默认；不触发 Flutter）
python installer/android/pack.py

# 先构建再归集：split APK + universal APK + AAB + 可选 KSU
python installer/android/pack.py --build

# KSU 策略：auto=有 HAL 效果库就打包（默认），require=缺则失败，skip=跳过
python installer/android/pack.py --build --ksu require

# 只推演路径与门禁，不构建/不复制/不写清单
python installer/android/pack.py --what-if

# 统一发布编排（单档位 release；产物归集到 deliver-rNN）
python installer/release.py --platform android --round 1 --build
python installer/release.py --platform android --round 1 --android-ksu skip
```

`--build` 的固定顺序（实现见 `packkit/android/build.py`）：

1. `flutter build apk --release --split-per-abi`
2. `flutter build apk --release`（universal）
3. `flutter build appbundle --release`
4. `core/android/ksu_module/build_module.py`（HAL 效果库在位时）

三条 Flutter 命令都带 `--target-platform android-arm,android-arm64` 与
`--no-tree-shake-icons`（后者是仓库硬性要求：动态 `IconData` 会被摇树裁成
空白）。`abiFilters` 只在非 split 构建生效——AGP 不允许它与
`--split-per-abi` 的 splits 同时存在（2026-12-04 实跑定罪）。

---

## 3. 签名与密钥管理

**发布签名只走四个环境变量**，不读 `key.properties`：

| 变量 | 含义 |
| :--- | :--- |
| `AURADSP_KEYSTORE` | keystore 文件路径 |
| `AURADSP_KEYSTORE_PASSWORD` | keystore 口令 |
| `AURADSP_KEY_ALIAS` | key alias |
| `AURADSP_KEY_PASSWORD` | key 口令 |

- 四者**缺一**：Gradle 回退 debug 签名（仅限本地验证），`pack.py` 只告警、
  不失败，并在 `android-manifest.txt` 标注 `signing: debug`。
- 四者齐备：使用正式签名；`pack.py` 用 `apksigner verify --print-certs`
  验 APK、`jarsigner -verify` 验 AAB，签名损坏直接失败。
- 私钥**严禁入库**：`.gitignore` 已忽略 `*.keystore`、`*.jks`、
  `key.properties`；CI 只做 debug 签名，不接触发布密钥。
- `release.py --platform android --sign` 会被明确拒绝——Android 签名由
  环境变量决定，`--sign` 是 Windows Setup 专用参数。

---

## 4. 结构与质量门禁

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

## 5. CI J9（build-app-android）

`.github/workflows/ci.yml` 的 J9 先跑 `installer/tests/test_android_pack_unit.py`
（平台层纯函数），再按发布口径构建三形态（split / universal / AAB），然后跑
`python3 installer/android/pack.py --out dist/android --ksu skip`
做归集、验签与结构校验，最后上传 `dist/android/*` 与清单，`retention-days: 7`。

- CI 无 `AURADSP_KEYSTORE*` → debug 签名只 WARN；结构不合格仍红。
- KSU 需要 HAL 效果库，J9 不构建 HAL，故 `--ksu skip`；KSU 产物在带
  `core/android/hal/effect/build/libauradsp_effect.so` 的本机/发布机构建。
- Actions artifacts 只作同一 run 内排障，不是 Release 资产。

---

## 6. 尚未接线

- `installer/release.py --publish` 仍明确失败：产物只归集，不上传、不投放。
- 真机 `adb install` / `logcat` / `dumpsys` 冒烟未接入（2026-12-04 裁定）。
- Google Play 上架所需的 Play App Signing / 隐私清单等商店侧流程不在本目录。
