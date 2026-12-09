# vendor/libprojectm 溯源记录

- **来源仓库**：https://github.com/projectM-visualizer/projectm.git
- **对应参考分支与提交**：`master@9e26f5b5b` (`9e26f5b5bf89b015f197a16a61bcb21f4946d985`)
- **许可证**：LGPL-2.1-or-later（各源文件头为 "either version 2.1 ... or any later version"，与 GPL-3.0 兼容；`LICENSE.txt` / `COPYING` 随源码保留）。
- **内容与提取范围**：
  - `include/projectM-4/`：libprojectM v4.2+ 官方公开 C-API 头文件集合（Windows/Linux 桥与 Dart FFI 共用）。
  - `source/`：2026-12-04 Android 正式编译用 projectM 源码子集（`CMakeLists.txt`、`config.h.cmake.in`、`features.cmake`、`cmake/`、`src/`、`vendor/`：glad/glm/hlslparser/projectm-eval/stb_image）。排除 `docs/`、`tests/`、`scripts/`、`presets/`、`.github/` 与历史构建目录 `build-aura/`。
- **定位与合规约束**：
  - 本目录为第三方隔离区，**构建脚本只允许引用 `vendor/libprojectm/`**，严禁引用只读参考区 `source/projectm/`。
  - Windows/Linux 桌面（PM-NORM-1，2026-12-08 起）：packkit 平台层自
    本目录 `source/` 构建 libprojectM SDK（安装于
    `build/projectm-sdk/<平台>/install`，不入库），桥 CMake 以
    `find_library(REQUIRED)` 定位该 SDK；不再使用外部预编译 SDK
    或环境变量门控。
  - Android：`core/android/visualizer/projectm_bridge/CMakeLists.txt` 以 `add_subdirectory(vendor/libprojectm/source)` 静态编译（GLES/EGL 由 projectM 内置 glad 解析），最终链入 `libauradsp_projectm_bridge.so`（LGPL 允许与 GPL-3.0 工程组合分发）。
  - 仅暴露标准 C-ABI 给 `core/desktop/visualizer/projectm_bridge/` 与前端 Dart FFI。
