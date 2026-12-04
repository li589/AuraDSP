# Android 发行规范 (APK & AAB)

本目录定义 AuraDSP 面向 Android 平台的签名、打包与分发标准。

---

## 1. 产物矩阵与命名

所有由 Gradle / Flutter 编译生成的发布包统一输出至 `dist/`：

1. **GitHub Releases 直装包 (Sideload APK)**：
   - 通用胖包：`dist/AuraDSP-v<ver>-android-universal.apk`
   - 主流真机包（体积优化）：`dist/AuraDSP-v<ver>-android-arm64-v8a.apk`
   - 兼容老设备：`dist/AuraDSP-v<ver>-android-armeabi-v7a.apk`
2. **应用商店分发包 (Google Play Store)**：
   - 标准 AAB：`dist/AuraDSP-v<ver>.aab`

---

## 2. 密钥管理规范

- **私钥存储**：严禁提交私钥 `*.keystore` 至公共仓库。
- **本地构建**：由开发者在本地环境变量中指定（**M-A5 起的实际读取口径**）：
  `AURADSP_KEYSTORE`（keystore 路径）、`AURADSP_KEYSTORE_PASSWORD`、
  `AURADSP_KEY_ALIAS`、`AURADSP_KEY_PASSWORD`。四者缺一，release 构建回退
  debug 签名（仅限本地验证，发布产物必须带齐四项）。
- **CI/CD 流水线**：由 GitHub Secrets 提供 base64 编码的密钥字符串，解出到
  临时文件后注入上述环境变量；J9（build-app-android）只做 debug 构建，
  不接触发布密钥。

---

## 3. 打包命令标准

```bash
# 进入 Flutter 工程目录
cd app/auradsp_app

# 编译拆分架构 APK（发布用；签名走 AURADSP_* 环境变量）
flutter build apk --release --split-per-abi

# 编译全架构通用 APK
flutter build apk --release

# 编译 Google Play App Bundle
flutter build appbundle --release

# 本地验证（debug 签名，不用于发布）
flutter build apk --debug --target-platform android-arm64
```

版本单源：`app/auradsp_app/pubspec.yaml` 的 `version:`（`dist_manifest.py`
同样以它为产品版本来源）；`versionCode` 由 Flutter 按 ABI split 规则自动加成。

