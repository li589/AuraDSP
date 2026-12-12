# toolchain 配置：模板 + 本机覆盖

> **新设备部署 = 复制示例文件、改里面的路径。** 模板本身入库共享。

## 两个文件

| 文件 | 入库 | 作用 |
| :--- | :--- | :--- |
| `toolchain.json` | ✅ | **模板**：结构、注释、通用默认值（多数键写命令名走 PATH） |
| `toolchain.local.example.json` | ✅ | **示例**：给人抄的样板，含本机常见路径 |
| `toolchain.local.json` | ❌ | **本机覆盖**：只写你这台机器要改的键（gitignore 已忽略） |

**深合并**：`local` 里写了的键覆盖模板，没写的沿用模板。
只改一个工具不必把整个 `tools` 段抄一遍。

## 部署新设备

```bash
cp toolchain.local.example.json toolchain.local.json
# 编辑 toolchain.local.json，把路径改成这台机器的实际位置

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
  "android": { "sdk_root": "" },
  "env": {},                      // 额外变量；null 值 = 删除
  "vars": {}                      // 任意自定义变量
}
```

### `tools` 段：会自动生效

解析顺序：**显式路径 → `search_dirs` → `PATH`**。
显式路径即使不存在也原样返回（让调用方拿到确切路径去报错，而不是静默换成
PATH 里的另一个版本）。

### `sdk` 段：只是登记

**不自动加入编译路径。** 编译路径由 `CMakePresets.json` 与各
`CMakeLists.txt` 决定。这个段的用途：

- 新设备部署时对照「我机器上这些东西在哪」；
- 脚本查询（`tc.sdk('projectm')`）；
- `check-toolchain` 校验路径存在性。

`overlay_env()` 只**回填环境里没有的**标准变量，**不覆盖**已有值——
sdk 是登记区不是权威来源。

## 怎么用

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

各平台在 `toolchain.local.json` 的 `sdk` 段登记为
`projectm_<平台>`。构建桥时把它传给 CMake：

```bash
cmake -DAURADSP_PROJECTM_ROOT="<projectm-sdk>/windows-x64-msvc" ...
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
