# toolchain.json — 工具链统一配置

> **新设备部署本项目，只需要改这一个文件。**
>
> `toolchain.json` 留在**仓库根**（显眼、一眼能找到），读取实现在
> `tools/lib/toolchain.py`，由 tools 统一管理。

它是三合一：

| 用途 | 说明 |
| :--- | :--- |
| **工具自动加载** | 声明 Python/CMake/Flutter/AOCI/Git/Gradle/Java 等的位置，`tools/run.py` 调用时自动叠加到环境 |
| **测试与编译自动加载** | `test/runner.py` 与构建脚本经同一份配置取工具路径，不再各拼各的 |
| **第三方 SDK 登记区** | VST3/ASIO/Voicemeeter/projectM/JUCE/WDK/WinDbg 等的位置记录（**仅登记，不自动进编译路径**） |

## 快速上手

```bash
# 1. 改工具链配置（仓库根 toolchain.json）
# 2. 自检
python tools/run.py check-toolchain --probe
```

输出示例：

```
OK   cmake        cmake version 4.4.0-rc2
OK   flutter      Flutter 3.47.9 • channel stable
OK   gradle       gradle 8.13
WARN windbg       无法执行
...
registered sdks (11)  —— 仅登记，不自动进编译路径:
     vst3               C:\FreeRulesPrograms\BasicToolkits\SteinbergDev\VST_SDK\vst3sdk
     asio               ...\SteinbergDev\ASIOSDK
     voicemeeter        ...\Voicemeeter-SDK
     projectm           ...\projectm-sdk
```

**缺失不算失败**——多数工具只在特定任务里用到。

## 结构（schema_version 2）

```jsonc
{
  "schema_version": 2,
  "shell": "powershell",          // powershell / pwsh / bash
  "search_dirs": ["C:\\...\\CMake\\bin"],   // 只写命令名时先在这找
  "sdk_dir": "C:\\FreeRulesPrograms\\BasicToolkits",  // SDK 根目录

  "tools": {
    "cmake":  { "path": "C:\\...\\cmake.exe" },
    "java":   { "path": "...", "args": ["-Xmx2g"] },   // args = 固定前缀参数
    "git":    { "path": "git.exe" }                     // 只写命令名 = 走 PATH
  },

  "sdk": {                        // 登记区：仅记录，不自动生效
    "vst3":       "C:\\...\\VST_SDK\\vst3sdk",
    "vst2":       "",             // 留空 = 本机未安装
    "asio":       "C:\\...\\ASIOSDK",
    "voicemeeter": "C:\\...\\Voicemeeter-SDK",
    "projectm":   "C:\\...\\projectm-sdk",
    "juce_windows": "C:\\...\\juce-9.0.6-windows",
    "windows_sdk_root": "C:\\Program Files (x86)\\Windows Kits\\10",
    "wdk_root":   ""
  },

  "android": { "sdk_root": "", "ndk_root": "", "java_home": "" },
  "env": {},                      // 额外变量；null 值 = 删除该变量
  "vars": {}                      // 任意自定义变量
}
```

### `tools` 段：会自动生效

能写可执行文件路径或裸命令名。解析顺序：

1. **显式路径**（写了就原样返回，**即使文件不存在**——让调用方拿到确切
   路径去报错，而不是静默换成 PATH 里的另一个版本）
2. `search_dirs` 里逐个目录找（含 `.exe/.bat/.cmd` 尝试）
3. `PATH`
4. 都找不到 → 返回原字符串，由具体工具报错

### `sdk` 段：只是登记

**这里的路径不会自动加入编译路径。** 本仓的编译路径由 `CMakePresets.json`
与各 `CMakeLists.txt` 决定。这个段的用途是：

- 新设备部署时对照「我机器上这些东西在哪」；
- 脚本需要时查询（`tc.sdk('projectm')`）；
- `check-toolchain` 校验路径是否存在，换机器后一眼看出哪些没配。

有少数键有对应的标准环境变量，留空时回落（`windows_sdk_root` →
`WindowsSdkDir`，`wdk_root` → `WDKContentRoot`，`vulkan` → `VULKAN_SDK` 等）。

> `overlay_env()` 只**回填环境里没有的**标准变量，**不覆盖**已有值——
> sdk 是登记区不是权威来源，硬覆盖会把正确的系统配置冲掉。

## 怎么用

### Python

```python
import sys, pathlib
# 本脚本在 <repo>/xxx/ 下时（按实际深度调整 parents 层数）
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1] / "tools" / "lib"))
import toolchain as tc

tc.tool("cmake")                  # -> 绝对路径
tc.command("cmake", "--version")  # -> [cmake, *固定args, "--version"]
tc.sdk("vst3")                    # -> SDK 路径（登记值或环境变量回落）
tc.list_sdks()                    # -> 已登记且非空的 SDK 字典
tc.preferred_shell()              # -> "powershell"
tc.overlay_env()                  # -> 叠加 env 段后的环境 dict
```

### PowerShell

```powershell
. tools/build/toolchain.ps1

$cmake = Get-ToolchainTool 'cmake'
$env2  = Get-ToolchainEnv
Invoke-ToolchainTool 'cmake' @('--build', '--preset', 'windows-x64-release')
```

### 命令行

```bash
python tools/lib/toolchain.py            # 打印解析结果（含 sdk 登记）
python tools/lib/toolchain.py --probe    # 探测工具可用性
python tools/run.py check-toolchain --probe   # 同上，经统一入口
```

## 为什么用 JSON

零第三方依赖——本仓其余工具（`tools/run.py`、`tools/registry.json`）都只用
标准库，引入 YAML/TOML 会为「少写几行配置」付出一个新依赖。

## 常见问题

**Q: 显式写了路径但它不存在，会怎样？**
A: 原样返回那个路径。工具执行时报错，报错里就是你写的路径。
这是刻意的——静默退回 PATH 会让你以为在用配置的版本。

**Q: `sdk` 段能替代 CMake 的 find_package 吗？**
A: 不能，也不该。CMake 有自己的查找机制（`CMAKE_PREFIX_PATH` 等）。
`check-toolchain` 只保证「登记的位置是对的」，不改变构建行为。
需要让 CMake 用特定 SDK 版本，仍然走 `CMakePresets.json`。

**Q: `GIT_CONFIG_*` 要不要写进 `env` 段？**
A: **不要**。`tools/run.py` 已有更聪明的处理：三者齐备就保留，缺一才
整体剥掉。在 `env` 里写死 `null` 会连正常配置一起删（这条曾被
`tools/tests/test_run_behaviour.py` 抓到）。

**Q: 哪些脚本已经在用？**
A: `tools/run.py`（入口，叠加环境变量）、`tools/lib/toolchain.py`、
`tools/build/toolchain.ps1`。其余脚本逐步迁移——新写脚本请直接用。

## 相关

- 实现：`tools/lib/toolchain.py`、`tools/build/toolchain.ps1`
- 测试：`tools/tests/test_toolchain.py`（15 项，钉住解析与 sdk 登记语义）
- 自检：`python tools/run.py check-toolchain --probe`
- 工具注册：`tools/registry.json`、`tools/README.md`
