# tools/ — 开发辅助工具

> **唯一入口：`python tools/run.py`**
>
> 新增工具必须先在 `tools/registry.json` 登记，再写脚本。
> 未登记的脚本 `run.py` 调不到，CI 也发现不了——**注册即真相**。

---

## 1. 怎么用

```bash
python tools/run.py list                  # 按组列出全部工具
python tools/run.py list --group gate     # 只看某组
python tools/run.py gate all              # 跑全部门禁（跳过 manual_only）
python tools/run.py gate abi              # 跑单项
python tools/run.py test tools            # 跑工具自身的测试
python tools/run.py check-toolchain --probe  # 探测工具链配置（新设备部署先跑这个）
python tools/run.py build --platform linux   # 统一构建入口（windows|linux|android；build-<p> 为等价别名）
python tools/run.py pack --platform android --build  # 统一打包入口（pack-<p> 为等价别名；--build 先构建）
python tools/run.py pack-android --build     # 平台打包别名（缺产物预检如实失败）
python tools/run.py <name> [args...]      # 调任意已注册工具，参数透传
```

> **工具路径不要硬编码。** 全部工具位置在仓库根 `toolchain.json`，
> 由 `tools/lib/toolchain.py`（Python）与 `tools/build/toolchain.ps1`（PowerShell）
> 读取。换机器部署只需改那一个文件。详见
> [`docs/20-执行/toolchain配置说明-2026-12-12.md`](../docs/20-执行/toolchain配置说明-2026-12-12.md)。

调用器负责：平台门禁（不支持的平台明确拒绝）、前置检查（缺前置报 SKIP
而非 FAIL）、统一 UTF-8、剥离不成对的 `GIT_CONFIG_*`、日志落 `tools/logs/`
（按工具保留最近 5 个）、退出码透传（可直接 `run.py gate all || exit 1`）。

**CI 也已迁移到 `run.py`**（2026-12-12）：`ci.yml` 的 5 处门禁调用与
`linux-pack.yml` 的归档校验步都改走统一入口。注意 `paths:` 过滤器
**仍按具体工具路径**写（如 `tools/gates/dist_manifest.py`）——它匹配的是
文件变更，不是调用，改成 `run.py` 会让触发条件失效。

## 2. 目录职责

| 目录 | 职责 |
| :--- | :--- |
| `run.py` | **唯一对外入口**（统一调用器） |
| `registry.json` | **工具注册表**（唯一真相源，新增工具必登） |
| `README.md` | 本文件 |
| `gates/` | 门禁扫描器：有断言、可无人值守跑完、进 `gate all` |
| `lib/toolchain.py` | 工具链配置的 **Python 侧读取器**（与 `build/toolchain.ps1` 同源） |
| `build/toolchain.ps1` | 工具链配置的 **PowerShell 侧读取器** |
| `build/` | 共享构建 helper（`sync_artifacts`、`win_env_sanitize`、`progress_ui`、`verify_dll_copies`、`toolchain.ps1`）与旧入口薄壳（`build_watch_dex.py` 转发 `installer/build/android/`）；构建/打包实现均在 `installer/` |
| `build/windows/` | Windows 旧入口兼容薄壳（转发 `installer/build/windows/` 实现；`sync_artifacts.ps1` 转发 `tools/build/sync_artifacts.py`） |
| `gen/` | 生成器（`gen_theme`、`gen_apo_param_layout`、`gen_param_contract`、`l10n_cjk_scan`、`gen_reverb_presets`） |
| `gen/uitest/` | UI 录制与坐标化用例生成（`ui_trace_collect` / `ui_case_gen`） |
| `gen/spatial_audio/` | 空间音频测试资产套件：HRIR/BRIR/头部 3D/混响/WAV 的 JSON 生成、SOFA/WAV 转换、ITD/ILD/EDC/三视图 SVG、数据集清单与打包（见该目录 `README.md`） |
| `lib/` | 被 import 的共享模块（`viz_frame.py` = VizFrame 唯一 Python 镜像） |
| `probes/` | 诊断探针（内存族、viz 开销、文件句柄、AOCI 维护工具、`scan_engine_strings`、`patch_flutter_tester_profiler`） |
| `probes/debug/` | 调试体系（`run_debug.ps1` + `summarize_trace.py`） |
| `themes/` | 主题工具（`calibration/` 校准换算、`resource_pipeline/` 资源包流水线；`build_packages.py` 为转发 `installer/build/resources/` 的薄壳） |
| `recovery/` | **恢复与急救**（`Emergency_Fix_Audio.cmd` 等，改动系统状态，不进 `gate all`） |
| `remote/` | VM 远程执行/同步、GitHub API 拉取/推送/Release 下载（`fetch_via_api`、`push_via_api`、`download_release`）；`remote/agentd/` 是远程长任务监视器 |
| `tests/` | **工具自身测试**，经 `run.py test tools` 统一跑 |
| `logs/` `data/` | 运行产物（gitignore，勿手工维护） |
| `archive/` | 历史归档（gitignore）；`archive/tools-retired-2026-12/` 记已退役工具 |

> **根级只允许 3 个文件**：`run.py` / `registry.json` / `README.md`。
> 其余一律归入子目录——包括旧版薄转发（已清除，见 §5），
> 避免「根级散落脚本」回潮。

## 3. 登记规范

### 3.1 什么该注册

| 类别 | 是否注册 | 例子 |
| :--- | :--- | :--- |
| 能独立运行、有明确输入输出的工具 | ✅ **必须** | 门禁、生成器、探针、构建脚本 |
| 被 `import` 的共享模块 | ❌ 不注册 | `lib/viz_frame.py` |
| 工具自身测试 | ❌ 不注册 | `tests/test_*.py`（由 `run.py test tools` 统一跑） |
| 统一入口自身 | ❌ 不注册 | `run.py` |

注册表里用 `_excluded_from_registry` 字段显式记录排除项与理由，
避免下一个人疑惑「为什么这个脚本没注册」。

### 3.2 字段

在 `tools/registry.json` 的 `tools` 数组加一项：

```json
{
  "name": "my-gate",
  "path": "gates/my_gate.py",
  "group": "gate",
  "kind": "gate",
  "platforms": ["win", "linux", "mac"],
  "desc": "一句话说清它守什么"
}
```

字段：

| 字段 | 必填 | 说明 |
| :--- | :--- | :--- |
| `name` | ✅ | 调用名，全局唯一；`run.py <name>` 用它 |
| `path` | ✅ | 相对 `tools/`；**必须真实存在**（`test_run_registry` 会校验） |
| `group` | ✅ | `gate`/`build`/`pack`/`gen`/`test`/`probe`/`aoci`/`remote`，决定 `list` 分组 |
| `desc` | ✅ | 一行说明 |
| `platforms` | 可选 | 默认全平台；不匹配时 `run.py` 明确拒绝 |
| `interpreter` | 可选 | 默认 `python`；另支持 `pwsh` / `bash` |
| `kind` | 可选 | `gate` 表示进 `gate all` |
| `manual_only` | 可选 | `true` 时 `gate all` 跳过（如 doc-links：owner 裁定不进 CI） |
| `requires` | 可选 | 前置路径列表；缺失时报 SKIP 而非 FAIL（如 dist-manifest 需先出包） |

## 4. 新增工具怎么做

1. **判断归属**：有断言能无人值守跑完 → `gates/`；生成产物 → `gen/`；
   只观测取证/开发机补丁 → `probes/`；远程/网络工具 → `remote/`。
   构建/打包实现一律放 `installer/`（`installer/build/`、`installer/packkit/`），
   `tools/` 只留薄壳/调用器与注册表；`tools/build/` 仅保留共享 helper
   （`sync_artifacts`、`verify_dll_copies`、`win_env_sanitize`、`progress_ui`、`toolchain.ps1`）。
2. **写脚本**：按所在深度推导仓库根——
   - `tools/<sub>/x.py`（如 `gates/`、`build/`、`gen/`、`probes/`）→
     `Path(__file__).resolve().parents[2]`
   - `tools/<sub>/<subsub>/x.py`（如 `build/windows/`、`gen/uitest/`、
     `probes/debug/`）→ `Path(__file__).resolve().parents[3]`

   **放错层级是最常见的断链原因**：下移一层后旧写法会把仓库根解析成
   `tools/`，脚本直接找不到源文件（`gen/` 迁移时实测踩过）。
   `run.py test tools` 的「注册即真相」只能查 path 是否存在，
   **查不出根推导错误**——必须实际跑一次脚本。
3. **登记 `registry.json`**。
4. **写测试**：`tools/tests/test_<名字>.py`，用 `run.py test tools` 验证。
5. **更新本文件 §2/§6**（目录职责或工具表有变化时）。

**判据（铁律）**：有断言、能无人值守跑完、用于回归门禁 → 进 `test/` 并
**必须登记 `test/runner.py`**；只做观测/取证/生成、需要人工参与 → 留 `tools/`
并在 `registry.json` 登记。

## 5. 兼容转发层已清除（2026-12-12 收尾）

P2-b 拆分时在 `bin/` 留了 25 个转发层，P1 迁移 `viz_frame` 时在 `bin/` 留了 1 个。
P3 完成后已**全部删除**，`tools/bin/` 目录不再存在。删除时同批完成：

- 18 处 `from viz_frame import` 的 `sys.path` 目标由 `tools/bin` 改为 `tools/lib`；
- `smoke_g7_1_viz_mirror.py` 的 `BIN` 改指 `tools/gates`（导入 `abi_consistency`），
  并额外加入 `tools/lib`（导入 `viz_frame`）；
- 全仓 `tools/bin/<x>` 的三种写法（连写、`os.path.join` 分段、`Path` 分段）统一改写；
- `core/desktop/windows/build_engine.sh` 的 `SYNC_PS` 指向
  `tools/build/windows/sync_artifacts.ps1`。

**若发现旧外部脚本仍引用 `tools/bin/`**：按新目录结构改到对应位置即可
（门禁→`gates/`，构建→`build/`，生成器→`gen/`，共享模块→`lib/`）。

## 6. 工具一览

用 `python tools/run.py list` 取实时清单（注册表是真相源，本文件不重复维护）。

### 门禁（`gate all` 的成员）

| 工具 | 用途 |
| :--- | :--- |
| `abi` | `.def` / `engine.h` / `ffi.dart` 导出符号三处一致性 |
| `swallow` | Dart 静默异常门禁（R1–R4） |
| `patch-id` | 补丁编号 `P-NNN` 登记门禁 |
| `debug-log` | 业务代码禁直接 `print`/`debugPrint` |
| `assets` | `.irs`/`.vdc` 大二进制不得回到 git 跟踪（D-2） |
| `engine-map` | 由 `.def` 同源生成 Linux version script |
| `dist-manifest` | 发行产物清单生成与校验（`requires` 出包目录） |
| `doc-links` | 文档相对链接检查（`manual_only`：owner 裁定不进 CI，大量文档更新后必手跑） |
| `doc-paths` | 文档内脚本路径存在性（活文档路径 token 必须能在仓内定位；防文档漂移复发） |
| `hardcoded-paths` | 全仓禁写死工具链/仓库绝对路径（R1 工具链自有根 / R2 仓内路径） |

### 测试

| 工具 | 用途 |
| :--- | :--- |
| `dart-tests` | Dart 测试门禁（按文件串行 + 失败重试） |
| `smoke` | 引擎冒烟（转发 `test/runner.py`） |

### 构建（`group: build`）

实现位于 `installer/build/`（统一入口 + windows/linux/android 平台层；Windows 全栈脚本与 perf/gpu/批处理实现在 `installer/build/windows/`），构建层不反向依赖 packkit。

`build` 同时是组名与统一构建工具名：`build --platform <p>` 或 `build windows|linux|android` 走统一工具，`build <工具>` 走分组单目标；`build all` 已取消（C-13，返回 2）。

| 工具 | 用途 |
| :--- | :--- |
| `build` | 统一构建入口：`--platform windows\|linux\|android`（`build-<p>` 等价别名；`--package` 仅 Windows 遗留便携 zip） |
| `build-windows` | Windows 全栈构建（`build --platform windows` 的等价别名；兼容旧参数/旧路径） |
| `build-linux` | Linux 构建（`build --platform linux` 的等价别名；CMake/projectM → Flutter/sync） |
| `build-android` | Android 构建（`build --platform android` 的等价别名；Flutter APK/AAB + HAL + KSU） |
| `build-watch-dex` | 构建 `watch_daemon.dex`（实现位于 `installer/build/android/`） |
| `sync-artifacts` | 引擎/宿主/桥产物分发改到 test/、app-runner、dist 三处 |
| `verify-dll` | DLL 三处同哈希单向校验 |
| `win-env` | Windows 环境变量大小写归一化启动器（构建链必经） |
| `progress-ui` | 构建/打包/发布/测试进度小窗（build、pack、release 与 runner 共用） |

### 打包（`group: pack`）

`pack` 同时是组名与统一打包工具名：`pack --platform <p>` 或 `pack windows|linux|android` 走统一工具，`pack <工具>` 走分组单目标；`pack all` 已取消（C-13，返回 2）。

| 工具 | 用途 |
| :--- | :--- |
| `pack` | 统一打包入口：`--platform windows\|linux\|android`（`pack-<p>` 等价别名；`--build` 先构建） |
| `pack-windows` | Windows 打包（driver/portable/setup/staging；`--build` = `--build-staging --build-installer`；`--config` / `--build-type`） |
| `pack-linux` | Linux 打包（deb/driver/AppImage/portable；`--build` 先构建；`--config`；仅 Linux） |
| `pack-android` | Android 打包（APK/AAB/KSU；`--build` 先构建含 HAL；`--config`） |

### 生成器

`theme`（设计令牌→主题代码）· `apo-layout`（APO 参数块布局）·
`param-contract`（C++→Dart 参数契约）· `l10n-cjk`（硬编码中文扫描/基线）·
`reverb-presets`（混响预设矩阵）· `spatial-hrir`（HRIR profile/AHR1/分析）·
`spatial-sofa`（SOFA→profile）· `spatial-wav-json` · `spatial-reverb-json` ·
`spatial-head3d` · `spatial-catalog` · `spatial-pack` · `spatial-bench` · `spatial-abx`（空间音频资产套件、基准、参数标定与 ABX 盲听，见 `gen/spatial_audio/README.md`）

> 生成物头部带 `GENERATED` 标记，**禁止手改**；改源后重跑生成器。

### 探针与运维

`mem` · `viz-cost` · `file-holders` · `aoci-e-report` · `aoci-efix` ·
`scan-strings`（引擎字符串/预设数值扫描）· `patch-tester`（开发机 Flutter SDK 补丁）·
`jobctl` / `agentd`（远程长任务）· `fetch-api` / `push-api` / `fetch-release`（GitHub API 兜底）

## 7. 边界（勿越界）

- **发行物只由 `installer/` 产**：`installer/build/windows/build_windows.ps1` 是开发循环的
  构建+测试+staging 编排，与发行打包是两回事。
- **`Emergency_Fix_Audio.cmd` 保持根级直达**：面向用户的音频急救工具，
  内容被 `test/smoke/smoke_remote_tooling.py` 钉住。
- **远程长任务一律走 `remote/agentd/`**（`jobctl submit/status/wait`），
  不拼 nohup + sleep 轮询。
- **临时产物只落 `.tmp/`**（入库忽略）；`tools/logs/`、`tools/data/`
  是运行产物，勿手工维护。
- **不改历史文档里的路径提及**：`docs/90-归档/`、各审查报告保持原样。

## 8. 相关文档

- 重构方案与业主裁定：[`docs/20-执行/tools目录重构方案-2026-12-12.md`](../docs/20-执行/tools目录重构方案-2026-12-12.md)
- 协作总纲：[`AGENT.md`](../AGENT.md) §2（目录职责）、§3.3（测试铁律）
- 调试体系：[`probes/debug/README.md`](probes/debug/README.md)
- 远程任务：[`remote/README.md`](remote/README.md)、[`remote/agentd/README.md`](remote/agentd/README.md)
