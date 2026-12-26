# core/android — Android 效果 HAL 工程

> 定位：Android 侧**进程外**效果注入（audioserver/vendor 进程 dlopen 效果库）+ App 引擎
> Android 构建，与 Windows 桌面构建完全独立；根 CMake 不包含本目录。平台契约见
> [engine/platform/android/README.md](../../engine/platform/android/README.md)。

## 1. 目录

| 目录 | 角色 | 入口 |
|---|---|---|
| `aidl-gen/` | AIDL NDK 生成桩（`include/` + `gen-src/`）；**构建时生成物，`.gitignore` 排除** | 见 §2 再生成命令 |
| `platform-src/` | 上游平台源码整合：libfmq、binder NDK 头、system_media、AIDL 接口（原 `vendor-src/`，libjamesdsp 已删） | `platform-src/ORIGIN.md` |
| `stubs/` | vendor 进程缺失的 libcutils/libbase/libutils 最小替代（隐藏可见性） | [stubs/README.md](stubs/README.md) |
| `hal/` | 效果库核心（原 `registrar/`）：`registrar::IAudioEngine` + FMQ 数据面 + 三导出 | [hal/README.md](hal/README.md)；`bash hal/build_spike_legacy.sh`（遗留 spike，非正式产物） |
| `hal/effect/` | **正式产物** `libauradsp_effect.so`：hal 核心 + `engine/` 唯一内核（CMake 构建） | `hal/effect/CMakeLists.txt`（用法见文件头注释） |
| `hal/examples/spike_eq/` | 最小 EQ 接入示例（构建管线验证用） | — |
| `ksu_module/` | KSU 模块：boot 时注册效果库（tmpfs overlay + 现场 patch xml + bind），运行时可逆 | [ksu_module/README.md](ksu_module/README.md)；`python ksu_module/build_module.py` |
| `engine/` | **App 内引擎**的 Android NDK 构建（C ABI `.so`，供 Flutter 打包） | `engine/CMakeLists.txt`；门禁 `test/smoke/smoke_android_source_table.py` |
| `_archive/spike-global-effect/` | M0 可行性 Spike 归档（legacy `audio_effect_library_t` + 部署/回滚脚本，仅作历史参考） | — |

## 2. 生成物与符号契约

- `aidl-gen/` 由 `platform-src/` 的 `.aidl` 源生成：
  `aidl --lang=ndk --structured --stability=vintf --version {3|4|2|1|4} --min_sdk_version=34`。
  包→版本：effect=V3、audio.common=V4、hardware.common=V2、common.fmq=V1、
  media.audio.common=V4（含 media.audio.eraser、media.soundtrigger，
  同为 V4）。不入库（`.gitignore` 排除），tag `aidl-gen-backup-20261013`
  留档；新机按 [platform-src/ORIGIN.md](platform-src/ORIGIN.md) 重建。
  构建层（`python tools/run.py build --platform android --targets hal` 或
  `pack --platform android --build`）在 `aidl-gen` 缺失/印章（`.stamp.json` 源清单哈希）失效时会自动调用
  SDK build-tools 的 `aidl` 生成；手工重建也可直接跑上述命令。
- `hal/version_script.txt`：只导出 `createEffect` / `queryEffect` / `destroyEffect`，
  其余 `local: *` —— 与 vendor 进程内真库零符号冲突（`llvm-nm -D` 实测 3 条）。

## 3. 构建与部署入口

以下命令在**仓库根**执行（各脚本用 `dirname "$0"` 自解析路径）。

| 目的 | 命令 |
|---|---|
| 构建正式效果库 | `python tools/run.py build --platform android --targets hal --config Release`（自动生成 `aidl-gen`；手工 CMake 命令见 `hal/effect/CMakeLists.txt` 头注释） |
| 构建 hal 示例（spike_eq，⚠ 非正式产物） | `cd core/android/hal && bash build_spike_legacy.sh`（NDK r30 clang / `aarch64-linux-android34`） |
| 打包 KSU 模块 | `python core/android/ksu_module/build_module.py`（.so 打包时 strip，36MB → ~2MB） |
| 构建 App 内引擎 | 由 Flutter 侧 Gradle/CMake 驱动（`core/android/engine/CMakeLists.txt`） |

部署流程见 [ksu_module/README.md](ksu_module/README.md)：tmpfs 覆盖
`/vendor/lib64/soundfx`（stock 快照还原 + 新 so，chcon `vendor_file`）→ 现场 patch
odm `audio_effects_config.xml`（只注入 `<library>`/`<effect>`，**不注入 `<postprocess>`**）
→ bind-mount → 无服务重启（post-fs-data 早于 audioserver）。`-Wl,-z,max-page-size=16384`
为 Android 15+ 16KB page 硬要求。

> **NDK 路径（CP-13，2026-11-01）**：构建脚本优先读 `ANDROID_NDK` /
> `ANDROID_NDK_HOME`，未设置时回退到历史 Windows 路径
> （`D:/myPrograms/.../ndk/30.0.14904198`）。宿主标签按 `uname -s` 自动选择。

## 4. 验证结论入口

- hal 核心（AIDL/FMQ 骨架）：[hal/README.md](hal/README.md) —— Spike2 报告
  [Spike2-AIDL效果库验证报告.md](../../docs/30-审查/Spike2-AIDL效果库验证报告.md)。
- 正式库 `libauradsp_effect.so`（B4/M-A1，2026-12-04，ACE6T）：HAL 注册
  （`nonProxyEffects` 9→10）、attach 生命周期、**数据面已闭环**——memfd 直通
  （`memfd fd=...`）、`dataPlane: in=3840 outW=7680 / wrote status`、
  `engine 1s: in=0.252 out=0.252` 稳态、STOP/close 干净；重启后（boot 期 ksud
  自动应用 sepolicy + 重建 tmpfs/bind）复验通过。曾误判为「设备不喂 track」，
  真因是模块安装后未重启、SELinux 规则未生效 → memfd 增长 EACCES → file-backed
  MQ 使客户端 `invalid efGroup`。部署注意：装模块后须重启或确认
  `ksud sepolicy apply` 已执行（customize.sh 已自动做后者）。详见
  [Android 四模式实施计划 §9 B4 记录](../../docs/20-执行/Android四模式与平台拆分实施方案-2026-12-03.md)。

## 5. 已知限制

- QTI HAL `queryProcessing` 原生失败 → `<postprocess>` 自动挂链不可用；且 ACE6T
  实测显式 attach 后 track 也不入链（B4 记录），Root 模式的音频处理路线需按计划
  §9 重估（候选：root 下复用捕获管线）。
- FMQ 共享内存三级回退：memfd → `/dev/ashmem` → `/data/vendor/audio` 文件
  （Oplus 收紧 SELinux 后 file-backed 为实际生效路径）。
- 效果库部署依赖 sepolicy 规则（ksu_module/sepolicy.rule）；临时挂载仅用于验证。
- 本目录不进入根 CMake / Windows 构建；改 `stubs/` 必须重跑 `hal/build_spike_legacy.sh` + 真机验证。
