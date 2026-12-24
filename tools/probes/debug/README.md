# 调试体系与控件实测

## 启动

```powershell
# 需要先构建 Release（会同时带上引擎 DLL）
cd app\auradsp_app
flutter build windows --release --no-tree-shake-icons

# 从仓库根启动调试实例，并在终端跟随 JSONL
powershell -ExecutionPolicy Bypass -File tools\probes\debug\run_debug.ps1 -Tail
```

自定义日志路径/可执行文件：

```powershell
powershell -File tools\probes\debug\run_debug.ps1 -Log D:\tmp\aura_trace.jsonl -Exe D:\...\auradsp_app.exe
```

`--debug` 打开调试总线；`--debug-log=<path>` 指定 JSONL；`--debug-console`
同时写 stdout（从终端启动时可见）。默认路径
`%TEMP%\auradsp_debug_trace.jsonl`。不传 `--debug` 时调试总线完全关闭，
不产生文件、定时器或额外格式化。设置页「调试模式」开关是同一总线的运行时
入口（与 `--debug` 并存）。**UI 录制与由此生成的 UI 测试都依赖这条总线，
必须在 debug 模式下启动。**

## ui 事件只有一条通道（2026-12-13）

一次交互只出一条 ui 控件事件 `control.hit`，没有并行的第二套：

- **接了 `ValueKey<String>` 的控件**：key 即录制 id。控件自己在**构建期**发
  `control.register`、被点到时发 `control.hit`（带自身几何）。参数绑定控件
  另带 `param`（引擎参数 id）。这是可回放、可算覆盖率的唯一来源。
- **没接 key 的控件**：只退化发一条 `ui.tap`（类别 + 可读 label），给调试
  面板看个大概；没有几何、不进覆盖率、不能回放。
- 旧的值事件通道 `ui.control`（`uiControl`）已删。它原先按裸引擎参数 id
  另发一条，与 `control.hit` 重复，还把覆盖率分母撑大——裸 id 永远等不到
  命中，特效页点遍也到不了 90%。链路核对改读 `control.hit` 的 `param`。

约定正文与适用范围见 `app/auradsp_app/lib/core/debug/debug_trace.dart`
的 `baseControlTraceId` 注释。

## 事件流

每行一个 JSON：

| cat | action | 含义 |
|---|---|---|
| `ui` | `control.register` | 可录控件在**构建期**登记；id 与它的 `control.hit` 逐字相同，是录制覆盖率的分母 |
| `ui` | `control.hit` | 用户操作了带 `ValueKey<String>` 的控件：稳定 id、几何（`rect`/`localPoint`/`viewport`/`dpr`）、值；参数绑定控件另带 `param`（引擎参数 id） |
| `ui` | `tap` | 未接 key 的控件的兜底：只有类别与可读 label，无几何、不进覆盖率、不能回放 |
| `ui` | `pointer` | 根级指针兜底（x/y），覆盖没有语义标签的自定义控件 |
| `param` | `send` | 主 isolate 发往音频 isolate 的 `setParam`/`setParamStr` |
| `engine` | `ack` | DSP 层回执 `paramResult`：`value`（已接收值）、`rc`、`tookMs`、拒绝原因 |
| `command` | `send` | 非参数命令（bypass、getParams、音频模式、播放等） |
| `lifecycle`/`error` | `app.start`/`log` | 生命周期与异常 |

## 汇总核对

手动操作结束后：

```powershell
python tools\probes\debug\summarize_trace.py %TEMP%\auradsp_debug_trace.jsonl
```

输出事件计数、UI/param/ack id 数，并列出 **有 ui/param 但没有 engine.ack**
的 id。UI 侧的引擎参数 id 取自 `control.hit` 的 `param` 字段（旧录制里的
`ui.control` 行仍兼容读取）。`RESULT: PASS` 表示所有用户操作都收到了 DSP
回执。

录制覆盖率与性能基线用另一个脚本（只做事实汇总，不做通过/失败判定）：

```powershell
python tools\gen\uitest\ui_perf_report.py --trace %TEMP%\auradsp_debug_trace.jsonl
```

它给出帧性能（全局 / 交互窗口内 / 按 route）、交互延迟、引擎回执往返耗时，
以及录制覆盖率（命中 ∩ 登记 / 登记）和**登记了但没点到**的控件清单。

## WASAPI 泵卡顿诊断（批 I，2026-12-24）

口径：只埋点测量，不修复（测量结果出来后另立修复批次）。Windows 本地输出
（`WasapiOut` / 镜像 `MirrorAudioOut`）在泵循环里统计：

- `underruns`：有音源且已开始写入后，轮询时设备缓冲 `padding == 0` 的次数；
- `starved`：两次成功 `write` 的间隔超过缓冲时长（`bufferFrames / sampleRate`）的次数；
- `stalls`：泵轮询间隔超过 15 ms（标称 5 ms）的次数；
- `pumpIntervalMs` / `writeGapMs`：间隔分布（n / 均值 / p50 / p95 / p99 / 最大 + 毫秒直方图）；
- `bufferLevel`：缓冲水位（padding 帧数与占缓冲比例的 min/avg/max + 直方图）。

输出两条通道（同一份快照，每 10 s 一次 + 泵收尾一次）：

1. `auradsp_debug_iso.log` 里的 `wasapi-perf:` / `wasapi-perf(final):` 单行摘要；
2. 音频 isolate 经 `wasapiPerf` 事件送主 isolate → 调试总线
   `cat=perf, action=wasapi.stats`（JSONL），由
   `ui_perf_report.py` 的「WASAPI 泵诊断」段汇总（`--json` 里在 `wasapi.latest`，
   `--compare` 会给出欠载/饿死/迟到与间隔 p95、水位 min 的差值）。

实测在 owner 机器：`run_debug.ps1 -Tail` 启动后正常播放一段时间，再跑
`ui_perf_report.py --trace <jsonl>` 读取该段。

## 控件实测流程

1. 用 `run_debug.ps1 -Tail` 启动，右上/右下角出现 `DEBUG TRACE` HUD；
2. 依次进入 Home / Effects / Chain / Settings / Liveprog / Visualizer；
3. 对每个滑块拖动一次、每个开关切换一次、每个 chip/dropdown 点击一次；
4. HUD 头部 `UI x/y · ACK z` 会实时增长：
   - `x` = 已被点过的可录控件数；
   - `y` = 构建期登记的可录控件数（`x/y` 即录制覆盖率）；
   - `z` = 已收到成功引擎回执的参数数；
5. 在 JSONL 中核对同一引擎参数 id 的 `ui.control.hit`（`param` 字段）→
   `param.send` → `engine.ack` 是否连续出现；若只有 `ui`/`param` 没有
   `engine.ack`，说明音频 isolate 未回执或引擎未处理。

## 打印规范

- 业务代码禁止直接 `print(` / `debugPrint(`；统一走 `dbgLog`（崩溃/错误
  文件日志）或 `DebugTrace`（结构化调试事件）。
- `tools/gates/debug_log_scan.py` 与 `test/smoke/smoke_debug_policy.py`
  会拒绝新增的直接打印。
- 引擎侧继续使用编译期 `AURADSP_DBG_LOG` + 运行期 `AURADSP_LOG=0|1|2`
  （`engine/debug_log.h`），RT 路径禁止任何日志。
- 调试事件不得记录用户音频内容、完整脚本源码或密钥；`DebugTrace`
  对字符串事件截断到 240 字符。
