# toolchain 配置：模板 + 本机覆盖

> **新设备部署 = 复制示例文件、改里面的路径。** 模板本身入库共享。

## 只有两个文件

| 文件 | 入库 | 作用 |
| :--- | :--- | :--- |
| `toolchain.json` | ✅ | **模板**：结构、注释、通用默认值（多数键写命令名走 PATH） |
| `toolchain.local.json` | ❌ | **本机覆盖**：只写你要改的键（gitignore 已忽略） |

**深合并**：`local` 里写了的键覆盖模板，没写的沿用模板。
只改一个工具不必把整个 `tools` 段抄一遍。

## 部署新设备

在仓库根新建 `toolchain.local.json`，只写要改的键：

```json
{
  "tools": {
    "python":  { "path": "C:\\Program Files\\Python\\Python312\\python.exe" },
    "flutter": { "path": "D:\\flutter\\bin\\flutter.bat" },
    "aoci":    { "path": "D:\\aoci\\aoci.exe" }
  },
  "search_dirs": ["D:\\cmake\\bin"],
  "sdk": { "vst3": "D:\\SDK\\vst3sdk" },
  "android": {
    "sdk_root": "D:\\Android\\Sdk",
    "ndk_root": "D:\\Android\\Sdk\\ndk\\30.0.14904198",
    "java_home": "C:\\Program Files\\Java\\jdk-17"
  },
  "signing": { "android": {
    "keystore": "D:\\certs\\auradsp-release.jks",
    "key_alias": "auradsp",
    "store_password_cmd": "powershell -NoProfile -Command \"Get-Content -Raw certs\\auradsp-release.pw\"",
    "key_password_cmd": "..." } }
}
```

没写的键沿用模板（大多写命令名，走 PATH 即可）。然后：

```bash
python tools/run.py check-toolchain --probe
```

输出会标出每个值的来源：

```
[local] 300x  ← 来自 toolchain.local.json
（无标记）    ← 来自模板
```

缺失的工具只 `WARN`，不阻断——多数工具只在特定任务里用到。

## 为什么拆

原先是单文件，里面写着作者本机的绝对路径（`C:\Users\likr\...`、
`C:\FreeRulesPrograms\...`）。入库后：

- 别人拉下来看到的是一堆不属于自己的路径；
- 一旦有人手滑提交了自己的配置，会覆盖别人的；
- 想改一个路径要改一个和他人共享的文件，容易冲突。

拆开后模板保持干净（全是通用值），本机差异独立且永不入库。

## 结构（schema_version 2）

```jsonc
{
  "schema_version": 2,
  "shell": "powershell",          // powershell / pwsh / bash
  "search_dirs": [],              // tools 只写命令名时先在这找
  "sdk_dir": "C:\\FreeRulesPrograms\\BasicToolkits",

  "tools": { "cmake": { "path": "cmake" } },      // 命令名 = 走 PATH
  "sdk":   { "vst3": "", "projectm": "" },        // 登记区：仅记录
  "android": { "sdk_root": "", "ndk_root": "", "java_home": "" },
  "env": {},                      // 额外变量；null 值 = 删除
  "vars": {}                      // 任意自定义变量
}
```

### `tools` 段：会自动生效

解析顺序：**显式路径 → `search_dirs` → `PATH`**。
显式路径即使不存在也原样返回（让调用方拿到确切路径去报错，而不是静默换成
PATH 里的另一个版本）。

### `sdk` 段：只是登记（但 projectM 有一处例外）

**普通登记项不会自动加入编译路径。** 编译路径由 `CMakePresets.json` 与各
`CMakeLists.txt` 决定。这个段的用途：

- 新设备部署时对照「我机器上这些东西在哪」；
- 脚本查询（`tc.sdk('projectm')`）；
- `check-toolchain` 校验路径存在性。

**例外：projectM。** `tools/run.py` 会把登记里**真正可用**的那个根导出成
`AURADSP_PROJECTM_ROOT`，并置 `AURADSP_BUILD_PROJECTM_BRIDGE=ON`；
`CMakePresets.json` 的 `windows-x64` / `linux-x64` 预设通过
`cacheVariables` 消费这两个环境变量。

Linux 构建（`installer/build/linux/build.py`，`build-linux`）还直接消费
`sdk.projectm_linux_x64`（其次 `sdk.projectm`）：有效时作为桥的
`-DAURADSP_PROJECTM_ROOT` 并跳过 vendor 重编，无效时回退本地
`build/projectm-sdk/linux-x64/install`。

「真正可用」的判据（`run._projectm_root`）：

1. 目录存在；
2. 有 `include/projectM-4/core.h`（或 `Release/include/...`）；
3. `lib/` 或 `bin/` 下有 `libprojectM-4.so*` / `projectM-4.lib` /
   `libprojectM-4.dll.a` / `libprojectM-4.dylib`。

**任一条不满足就返回空串，桥保持关闭**——登记了路径但尚未 build 过的
目录很常见（Linux VM 实测 `build/projectm-sdk/linux-x64/Release` 里只有
`config.h` 没有 `.so`），把坏路径交给 CMake 会让整个配置失败。

验证链路：

```bash
python tools/run.py check-toolchain        # 看 projectm 登记项是否 MISS
# 手工验证一次（以 Linux 为例）：
export AURADSP_PROJECTM_ROOT=<sdk 根>
export AURADSP_BUILD_PROJECTM_BRIDGE=ON
cmake --preset linux-x64 && cmake --build build/linux/x64 --target projectm_bridge
# 产物：build/linux/x64/core/desktop/visualizer/projectm_bridge/auradsp_projectm_bridge.so
```

> **注意**：默认 `AURADSP_BUILD_PROJECTM_BRIDGE=OFF`。工具链登记有效时由
> `run.py` 自动置 ON；直接用 `cmake --preset` 而不经 `run.py` 时需要自己
> export 这两个变量。

## 怎么用

### `android` 段与 `signing.android` 段：构建/打包直接消费（2026-12-24 补充）

`android` 段登记 `sdk_root` / `ndk_root` / `java_home`，由 Android 构建与打包读取：

- SDK：显式 `ANDROID_HOME` → `ANDROID_SDK_ROOT` → `ANDROID_SDK` 最高，其次
  `android.sdk_root`，最后回退 `app/auradsp_app/android/local.properties` 的 `sdk.dir=`；
- JDK：`JAVA_HOME` → `android.java_home` → `tools.java` → PATH；`jarsigner` 同型；
- 子进程环境：`child_signing_env()` 在父环境上叠加 `env` 段（如 `GRADLE_USER_HOME`）
  与缺失的 `ANDROID_HOME` / `ANDROID_SDK_ROOT` / `ANDROID_NDK_ROOT` / `JAVA_HOME`
  回填（已有值不覆盖），再叠加签名四变量。

`signing.android` 段（真实值只写本机 `toolchain.local.json`）为签名四变量兜底：
`keystore` / `key_alias` / `store_password`（或 `store_password_cmd`）/
`key_password`（或 `key_password_cmd`）。优先级：显式环境变量 > 本段；
`*_password_cmd` 取命令 stdout 末行。缺签名仍回退 debug 并只告警
（`--signature-mode production` 才硬失败）。示例见
`docs/20-执行/Android构建部署速查-2026-12-06.md` §3。

### Python

```python
import sys, pathlib
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1] / "tools" / "lib"))
import toolchain as tc

tc.tool("cmake")                  # -> 绝对路径
tc.command("cmake", "--version")
tc.sdk("projectm")                # 合并后的值
tc.list_sdks()
tc.preferred_shell()
tc.overlay_env()
```

### PowerShell

```powershell
. tools/build/toolchain.ps1
$cmake = Get-ToolchainTool 'cmake'
```

### 命令行

```bash
python tools/lib/toolchain.py             # 打印解析结果（标注来源）
python tools/run.py check-toolchain --probe
```

## projectM 多平台

`C:\FreeRulesPrograms\BasicToolkits\projectm-sdk` 已按平台分目录：

```
projectm-sdk/
  windows-x64-msvc/    bin/ include/ lib/   ← 完整（含 playlist + CMake 包）
  windows-x64-mingw/   bin/ include/ lib/   ← 完整（.dll.a + CMake 包）
  linux-x64/           README.md            ← 待补齐
  macos-x64/           README.md            ← 待补齐
  macos-arm64/         README.md            ← 待补齐
  legacy-flat/         早期的平铺布局（保留备查）
```

各平台在 `toolchain.local.json` 的 `sdk` 段登记为 `projectm_<平台>`
（`projectm_windows_x64_msvc` / `projectm_linux_x64` / `projectm_macos_arm64` …）。
`run.py` 按当前平台挑第一个**可用**的根交给 CMake，见上「`sdk` 段」的例外说明。

**Linux 上补齐 projectM 的方法**（本机实测可行）：

```bash
# 1. 编 projectM 4.x 并安装到一个自包含目录
cmake -S <projectm-source> -B build/pm -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_INSTALL_PREFIX=<sdk>/linux-x64/release-install
cmake --build build/pm -j
cmake --install build/pm
# 2. 目录里应有 include/projectM-4/ 与 lib/libprojectM-4.so
# 3. 在 toolchain.local.json 登记
#    "sdk": { "projectm_linux_x64": "<sdk>/linux-x64/release-install" }
# 4. 之后 python tools/run.py build-linux / pack-linux --build 直接消费该外部 SDK
#    （跳过 vendor 重编）；无效或未登记则回退本地 build/projectm-sdk/linux-x64/install
```

## 常见问题

**Q: 改了模板但没生效？**
A: 看 `check-toolchain` 输出里有没有 `[local]` 标记——若有，说明
`toolchain.local.json` 里也写了同名键，local 优先。

**Q: `sdk` 段能替代 CMake 的 find_package 吗？**
A: 不能，也不该。要指定 SDK 版本仍走 `CMakePresets.json`。

**Q: `GIT_CONFIG_*` 要不要写进 `env` 段？**
A: **不要**。`tools/run.py` 已有「三者齐备才保留」的处理，写死 `null`
会连正常配置一起删（曾被 `test_run_behaviour` 抓到）。

## 相关

- 实现：`tools/lib/toolchain.py`、`tools/build/toolchain.ps1`
- 测试：`tools/tests/test_toolchain.py`（19 项，含深合并语义）
- 自检：`python tools/run.py check-toolchain --probe`

---

> **2026-12-26 路径/命令口径更新**：`tools/build/{fetch_via_api,push_via_api,download_release}.py` → `tools/remote/`；`tools/build/{patch_flutter_tester_profiler,scan_engine_strings}.py` → `tools/probes/`；`tools/build/build_watch_dex.py` → `installer/build/android/build_watch_dex.py`；`tools/themes/resource_pipeline/build_packages.py` → `installer/build/resources/build_packages.py`（旧路径保留薄壳转发）；`sync_artifacts.py`、`verify_dll_copies.py`、`win_env_sanitize.py`、`progress_ui.py` 四个共享 helper 保留在 `tools/build/`。三端命令统一为 `build --platform <p>` / `pack --platform <p>`（`build-<p>` / `pack-<p>` 为等价别名），一键构建并打包统一 `pack --platform <p> --build`；`--config` 三端同名同义；Android HAL 由构建层自动构建；`build-windows --package` 仅遗留兼容。详见 `docs/10-架构/三端构建命令统一与README口径规范-2026-12-26.md` 与 `docs/10-架构/构建打包命令与参数总表-2026-12-26.md`。本文原文保留作历史记录。
