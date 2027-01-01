# test/ — 测试套件与自动化验证

> 本目录集中管理 AuraDSP 的所有自动化测试用例与基建。
> **唯一入口：`python test/runner.py`**（见下「运行方式」）。

## 目录结构

| 路径 | 内容 |
| :--- | :--- |
| `runner.py` | **测试执行器（唯一入口）**：smoke / ui / android / perf 四类 |
| `engine_artifact.py` | **测试二进制路径的唯一解析器**。禁止再拼字面路径 |
| `smoke/` | C++ 音频引擎冒烟（约 260 个，`ctypes` 直载引擎库） |
| `ui/` | Win11 活动桌面严格前置置顶 UI 自动化与像素断言 |
| `ui/uispec/` | UI 录制场景描述（`ui_case_gen` 的输入） |
| `data/` | 测试输入数据与音频基准（IR 脉冲、DDC 校正文件等）。`Spatial Sound Test Audio/`（6 套公开 HRIR/BRIR/SOFA，~760MB）与 `my_hrir_profile/`（由其生成的 32 方向导入 profile）均**不入库**，用 `tools/run.py spatial-catalog` / `spatial-hrir build` 重建，见 `tools/gen/spatial_audio/README.md` |
| `fixtures/` | 手工维护的微型测试插件**源码**（如 `vst2_gain`），现场编译 |
| `prebuilt/` | 第三方预置**二进制依赖**（如 `libprojectM-4.so.4`），有明确消费方 |
| `vm/` | 虚拟机内运行的验证执行器，由宿主机脚本拷入 guest |
| `date/<YYYY-MM-DD>/<task>/` | 日期任务过程目录：`work/` 放临时产物（忽略），结论文档入库 |
| `build/<name>/` | **编译验证子项目的唯一合法落点**（见下「构建树规范」） |
| `binaries/` | **测试二进制集中区**：`<platform>/` 下放引擎库、宿主、桥 DLL、测试 EXE（**不入库**，见 `binaries/README.md`） |
| `archive/` | **下载物归档**：插件样本压缩包、旧 API 样本（**不入库**，见 `archive/README.md`） |

Dart 单测在 `app/auradsp_app/test/`，入口 `tools/gates/run_dart_tests.py`
（或 `python tools/run.py dart-tests`）。

## 运行方式

```bash
python test/runner.py                 # 全量 smoke（本平台）
python test/runner.py --smoke         # 同上，显式
python test/runner.py --list          # 列出清单与平台归属，不执行
python test/runner.py --only abi,g7_1 # 定向跑（名字包含即匹配，逗号分隔）
python test/runner.py --platform linux --list   # 预览他平台清单
python test/runner.py --android       # Android 静态契约门（主机侧，无需设备）
python test/runner.py --ui            # UI 自动化（仅 Windows）
python test/runner.py --ui slider_reset   # 单个 UI 用例
python test/runner.py --perf all      # Windows 性能回归（需前台桌面）

# 经 tools 统一入口（等价，推荐）：
python tools/run.py smoke
python tools/run.py smoke --only abi
```

常用选项：

| 选项 | 作用 |
| :--- | :--- |
| `--list` | 只列清单（按平台分组），不执行 |
| `--only <pattern>` | 只跑名字包含 `pattern` 的 smoke，逗号分隔多个 |
| `--platform <p>` | 覆盖平台判定：`windows`/`linux`/`macos`/`other`/`auto` |
| `--timeout <s>` | 单文件超时（<=0 关闭，仅人工调试） |
| `--no-progress-ui` | 不打开进度小窗（等效 `AURADSP_NO_UI=1`） |

## 多平台支持

每条 smoke 在 `runner.py` 的平台集合里登记归属：

| 集合 | 含义 |
| :--- | :--- |
| `PLATFORM_ANY` | 跨平台可跑（纯源码扫描、ABI 检查等） |
| `PLATFORM_WINDOWS` / `PLATFORM_LINUX` | 仅对应平台可跑 |
| `ANDROID_SMOKES` | Android 静态契约门（主机侧，无需设备） |

**未登记任何集合 = 默认跨平台**（S1 翻转后的政策：禁止借分组静默跳过）。
`smoke_runner_registry.py` 会校验这一点，新增 smoke 必须登记。

非本平台的用例会打印 `SKIP` 并计入 `SKIP` 计数，不算失败。

## 资源锁：墙钟敏感的用例独占运行（2026-12-12）

少数用例断言**墙钟性能**（如 `smoke_vm_parallel` 的并行加速比、straggler
fan-in 截止）。机器同时在做构建或别的测试时，它们会**偶发红、单独跑必过**
——这是最难判读的失败形态。runner 对这类用例加了跨进程独占锁 + CPU 空载等待：

```python
EXCLUSIVE_SMOKES = {"smoke_vm_parallel.py"}
```

执行前会：① 拿 `.tmp/locks/<name>.lock` 的独占锁（多 runner 互斥）；
② 等到 CPU 占用连续两次采样低于 15%；③ 拿不到就**明确警告**再跑。

被警告时判断方法：**先确认机器是否在并行构建**。若因此变红、单跑又绿，
那是环境噪音而非回归。

| 环境变量 | 默认 | 作用 |
| :--- | :--- | :--- |
| `AURADSP_LOCK_TIMEOUT_S` | 600 | 等待锁的上限，超时则警告后继续 |
| `AURADSP_LOCK_STALE_S` | 3600 | 陈旧锁判据（持有者崩溃留下的锁，按 mtime 清理） |
| `AURADSP_CPU_IDLE_WAIT_S` | 20 | 等 CPU 空载的上限，超时则警告后继续 |

> ⚠️ `LOCK_TIMEOUT_S` 与 `LOCK_STALE_S` **语义不同**，不要混用。早期实现拿
> 「等待上限」当陈旧阈值，导致 `TIMEOUT=1` 时刚被他人持有的锁 1 秒就被强删，
> 互斥性直接失效（已由 `smoke_runner_lock.py` 钉住）。

新增墙钟敏感用例时，把它加进 `EXCLUSIVE_SMOKES`，并确认
`smoke_runner_lock.py` 的 `[L1]` 仍通过（它校验名单里的文件真实存在）。

## 测试二进制规范（T1，2026-12-12）

**所有测试二进制集中在 `test/binaries/<platform>/`，路径只在
`engine_artifact.py` 定义一次。**

```python
import os, sys
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import engine_artifact as EA

dll  = EA.resolve_engine_lib()                   # 引擎库
host = EA.resolve_binary("plugin_host_x64.exe")  # 任意测试二进制
```

候选顺序（由 `engine_artifact` 决定）：

1. **构建真相源** `core/desktop/<plat>/out/<Config>/` —— 最新
2. `test/binaries/<platform>/` —— 同步副本
3. `test/<name>` —— 旧散落位置（兼容期，后续移除）

回落非真相源时打印实际路径与 mtime，副本旧于真相源时**告警**——
防止「测旧产物而不自知」。`AURADSP_ENGINE_DLL` 等环境变量可显式覆盖，
**写错路径判 FAIL 而非静默回落**。

> ⚠️ **禁止在 smoke 里写 `os.path.join(ROOT, "core", "desktop", ...)`**。
> 2026-12-12 一次清理了 100 处这种写法。

## 构建树与临时产物规范

- **编译验证用的独立 CMake 构建树**（如 APO-only 配置 `test/build/apo-windows/`）
  一律放在 `test/build/<name>/`：该目录被 `.gitignore` 的 `**/build/` 规则覆盖，
  天然不污染 `git status`。**禁止在仓库根或源码目录随手创建 `build_*` 临时树**
  ——第十七轮的根目录 `build_apo_r17/` 曾一次冒出 283 个未跟踪文件，即为此规之由。
- 一次性探针/取证程序若有留存价值，归位到对应源码目录的 `tools/`（如
  `core/desktop/windows-drivers/tools/`）并登记其 README，不要留在 `test/` 根
  或系统临时目录。

## 新增测试的规则

1. **有断言、能无人值守跑完、用于回归** → 放 `test/smoke/` 并
   **必须在 `runner.py` 登记**（`smoke_files` 列表 + 平台集合）。
2. **需要人工参与/只观测取证** → 留 `tools/probes/` 并在 `tools/registry.json` 登记。
3. 定位二进制一律走 `engine_artifact`（见上）。
4. 加完跑一次 `python test/smoke/smoke_runner_registry.py` 验证登记完整性。

## 相关文档

- 目录整理方案：[`docs/20-执行/test目录整理方案-2026-12-12.md`](../docs/20-执行/test目录整理方案-2026-12-12.md)
- 工具入口：[`tools/README.md`](../tools/README.md)
- 协作总纲：[`AGENT.md`](../AGENT.md) §3.3（测试铁律）、§4（命令速查）
