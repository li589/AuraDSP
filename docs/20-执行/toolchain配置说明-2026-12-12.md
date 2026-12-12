# toolchain.json — 工具链统一配置

> **新设备部署本项目，只需要改这一个文件。**
> 所有工具路径（Python、CMake、GCC/MSVC、Flutter、AOCI、Git、WDK/SDK、
> Gradle、Java，以及用哪个 shell）都在这里集中声明。

## 快速上手

```bash
# 1. 改工具链配置（本文件）
#    把 tools.<名字>.path 改成你机器上的实际位置

# 2. 自检：逐个探测工具是否可用并打印版本
python tools/run.py check-toolchain --probe

# 3. 看解析结果（不执行工具）
python tools/run.py check-toolchain
```

`--probe` 会输出类似：

```
OK   cmake        cmake version 4.4.0-rc2
OK   flutter      Flutter 3.47.9 • channel stable
WARN gradle       不存在: gradle
...
[toolchain] 1 个工具暂不可用：gradle
```

**缺失不算失败**——多数工具只在特定任务里用到，用不到就不用装。

## 结构

```jsonc
{
  "schema_version": 1,
  "shell": "powershell",          // powershell / pwsh / bash
  "search_dirs": [],              // 额外搜索目录（先于 PATH）

  "tools": {
    "cmake":   { "path": "C:\\...\\cmake.exe" },
    "java":    { "path": "...", "args": ["-Xmx2g"] },   // args = 固定前缀参数
    "git":     { "path": "git.exe" }                     // 只写命令名 = 走 PATH
  },

  "sdk": {
    "windows_sdk_root": "C:\\Program Files (x86)\\Windows Kits\\10",
    "wdk_root": "",                // 留空则用 WDKContentRoot 环境变量
    "vs_root": "",                 // 留空则用 VSINSTALLDIR
    "msvc_version": "",
    "windows_sdk_version": ""
  },

  "android": {
    "sdk_root": "",                // 留空则用 ANDROID_HOME / ANDROID_SDK_ROOT
    "ndk_root": "",
    "java_home": ""
  },

  "env": {},                       // 额外环境变量；null 值 = 删除该变量
  "vars": {}                       // 任意自定义变量，脚本里 tc.var('x') 取
}
```

## 解析优先级

对 `tools.<名字>`：

1. **显式路径**（写了就原样返回，**即使文件不存在**——让调用方拿到确切
   路径去报错，而不是静默换成 PATH 里的另一个版本）
2. `search_dirs` 里逐个目录找（含 `.exe/.bat/.cmd` 后缀尝试）
3. `PATH`
4. 都找不到 → 返回原字符串，由具体工具报错

对 `sdk.*` / `android.*`：**配置非空就用配置，否则回落对应环境变量**。
这样既能在配置里锁死版本，也能沿用系统已有的正确设置。

## 怎么用

### Python

```python
import sys, pathlib
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[2]))  # 指向仓库根
import toolchain as tc

tc.tool("cmake")                 # -> 绝对路径
tc.command("cmake", "--version") # -> [cmake, *固定args, "--version"]
tc.sdk("windows_sdk_root")
tc.preferred_shell()             # -> "powershell"
tc.overlay_env()                 # -> 叠加 env 段后的环境 dict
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
python toolchain.py              # 打印解析结果
python toolchain.py --probe      # 探测可用性
```

## 为什么用 JSON

零第三方依赖——本仓其余工具（`tools/run.py`、`tools/registry.json`）都只用
标准库，引入 YAML/TOML 会为「少写几行配置」付出一个新依赖。JSON 的注释
问题用 `_README` / `_comment` 字段解决。

## 常见问题

**Q: 显式写了路径但它不存在，会怎样？**
A: 原样返回那个路径。工具执行时报错，报错里就是你写的路径。
这是刻意的——静默退回 PATH 会让你以为在用配置的版本。

**Q: 能写相对路径吗？**
A: 可以，相对路径按**当前工作目录**解析。建议写绝对路径。

**Q: `GIT_CONFIG_*` 要不要写进 `env` 段？**
A: **不要**。`tools/run.py` 已有更聪明的处理：三者齐备就保留，缺一才
整体剥掉。在 `env` 里写死 `null` 会连正常配置一起删（这条曾被
`tools/tests/test_run_behaviour.py` 抓到）。

**Q: 构建链条里哪些脚本已经在用这个配置？**
A: `tools/run.py`（入口，叠加环境变量）、`toolchain.py`（Python 侧）、
`tools/build/toolchain.ps1`（PowerShell 侧）。其余脚本逐步迁移——
新写的脚本请直接用，不要再硬编码路径。

## 相关

- 测试：`tools/tests/test_toolchain.py`（10 项，钉住解析语义）
- 自检入口：`python tools/run.py check-toolchain --probe`
- 工具注册：`tools/registry.json`、`tools/README.md`
