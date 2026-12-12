# test/binaries/ — 测试二进制集中区

> **本目录整体被 `.gitignore` 忽略，不由 git 跟踪。**
> 所有测试运行时需要的本仓构建二进制都放这里，不再散落在 `test/` 根或
> 各 smoke 目录旁。

## 为什么集中

`test/` 根过去直接摊着 9 个二进制（引擎库、插件宿主、三桥 DLL、nativeapi、
两个测试插件 EXE）。它们与 `smoke/`、`ui/` 这些**源码目录**混在一起：

- `test/` 根的文件列表看不出哪些是产物、哪些是源码；
- 每个 smoke 要自己拼 `os.path.join(ROOT, "core", ..., "out", "Release", ...)`，
  引擎产物位置一变就要全仓改（曾有 100+ 处）；
- 换了平台（Windows ↔ Linux）文件名全变，写法各不统一。

现在统一到 `binaries/<platform>/`，**路径只在 `test/engine_artifact.py`
定义一次**。

## 目录

```text
test/binaries/
  windows/    auradsp_engine.dll, plugin_host_x64.exe, plugin_host_x86.exe,
              auraasio_bridge.dll, auravm_bridge.dll, auravaio_bridge.dll,
              cnativeapi.dll, test_plugin_chain.exe, test_plugin_direct.exe
  linux/      libauradsp_engine.so, plugin_host_x64, plugin_host_x86
```

## 怎么来的

**不要手工往这里拷文件。** 由构建/同步流程写入：

```bash
# 全套同步（引擎、桥、宿主 → test/binaries/ + app runner + dist）
python tools/run.py sync-artifacts

# 只校验三处副本哈希一致
python tools/run.py verify-dll
```

Windows 上 `core/desktop/windows/build_engine.sh` 在编译成功后会调用
`sync_artifacts`，自动落到这里。

## smoke 怎么找二进制

**唯一入口是 `test/engine_artifact.py`**，禁止再拼字面路径：

```python
import sys, os
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import engine_artifact as EA

dll = EA.resolve_engine_lib()          # 引擎库：真相源 → binaries/ → 旧 test/ 根
host = EA.resolve_binary("plugin_host_x64.exe")   # 任意测试二进制
```

候选顺序由 `engine_artifact` 决定：

1. **构建真相源**（`core/desktop/<plat>/out/<Config>/`）——最新
2. `test/binaries/<platform>/`——同步副本
3. `test/<name>`——旧的散落位置（兼容期保留，后续移除）

回落非真相源时它会打印实际路径与 mtime，并在副本旧于真相源时警告——
**测旧产物而不自知**是这套机制要防的主要风险。

## 与别的目录的区别

| 目录 | 入库 | 内容 |
| :--- | :--- | :--- |
| `test/binaries/` | ❌ | **本仓构建产物**（引擎、宿主、桥、测试 EXE） |
| `test/prebuilt/` | 部分 | 第三方预置**二进制依赖**（如 `libprojectM-4.so.4`），有明确消费方 |
| `test/fixtures/` | ✅ | 手工维护的微型测试插件**源码**，现场编译 |
| `test/archive/` | ❌ | 一次性下载物的归档，无运行时消费方 |

## 环境变量覆盖

排障时可显式指定，**写错路径会判 FAIL 而不是静默回落**：

| 变量 | 作用 |
| :--- | :--- |
| `AURADSP_ENGINE_DLL` | 引擎库路径 |
| `AURADSP_ASIO_BRIDGE_DLL` | ASIO 桥路径 |
| （其它 smoke 自定） | 见各脚本头部 |
