# Windows 便携版 (Portable Zip) 规范

本模块负责从 Staging 目录（`dist/AuraDSP-Windows-x64/`）生成开箱即用的便携式 `.zip` 归档。

## 1. 规整清单 (Staged Files)

便携包内必须包含以下核心组件（INS-95 按现行载荷口径订正；
旧名 `auravaio_bridge`/`auraasio_bridge`/`auravm_bridge` 与
`portable.dat` 均不存在于现行载荷，勿按旧清单抽验）：
- **主可执行程序**：`auradsp_app.exe`
- **核心音效引擎**：`auradsp_engine.dll`（App 同目录）
- **projectM 桥对**（发行必需，缺桥拒包）：`auradsp_projectm_bridge.dll` + `projectM-4.dll`
- **插件隔离宿主**：`plugin_host_x64.exe`, `plugin_host_x86.exe`, `plugin_host_arm64.exe`（ARM64 原生宿主，按构建产物随包）
- **Flutter 运行时**：`flutter_windows.dll` 及插件 DLLs
- **驱动目录**：`driver/`（只放驱动：`auraasio_driver.dll`、
  VAIO `.sys`/`.inf`/`.cat`、`install_vaio.ps1`、`apo_config.exe`、
  `AuraApo.dll`、`auradsp_engine_apo.dll`、`devcon.exe` 等；
  根目录不放驱动，2026-12-02 布局裁定）
- **数据与资产目录**：`data/` (Dart snapshot, shaders, fonts)
- **声学核心资源**：`resources/` (DDC, Convolver, Liveprog 核心脚本)
- **便携标记**：`portable.flag`（2026-12-29 落地）：App 检测到它就把
  配置/会话/插件数据写到 exe 同目录的 `portable_data/`，不与安装版的
  `%APPDATA%\AuraDSP` 共享；Setup 载荷组装前剥离该标记。

## 2. 输出要求
- 输出路径：`dist/AuraDSP-Windows-x64-v{VERSION}.zip`
- 压缩标准：ZIP64 规范，最高压缩比（Deflate 或 7z LZMA 压缩），保持相对目录树。

