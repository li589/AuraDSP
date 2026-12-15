# MilkDrop 预设测试器

GUI + CLI 可视化测试 `assets/milkdrop/` 下的全部预设。**零第三方依赖**
（只用 Python 标准库 tkinter + ctypes + zlib）。

## 用法

```bash
# GUI
python tools/run.py milkdrop-preview

# CLI（无界面，适合批量/脚本）
python tools/probes/milkdrop/preview_tk.py --scan                 # 扫全部
python tools/probes/milkdrop/preview_tk.py --scan 01_flow         # 扫一个分类
python tools/probes/milkdrop/preview_tk.py --shot 01_flow/deep_currents
python tools/probes/milkdrop/preview_tk.py --shot-all out/        # 全部截图
python tools/probes/milkdrop/preview_tk.py --size 640x360 --scan
```

CLI 参数：

| 参数 | 说明 |
|---|---|
| `--root DIR` | 预设根目录（默认 `assets/milkdrop`） |
| `--scan [CATEGORY]` | 无 GUI 全量扫描；默认所有分类 |
| `--shot CAT/NAME` | 截一个预设的 PNG |
| `--shot-all OUTDIR` | 全部预设各截一帧 |
| `--size WxH` | 渲染分辨率（默认 480x270） |
| `--seconds N` | 扫描时每预设渲染秒数（默认 2.0） |
| `--threshold F` | 判定「衰减」的亮度阈值（默认 0.5） |
| `--transition` | 保留过渡动画（默认跳过） |

## 界面

```
┌──────────────────────────────────────────────────────────┐
│ [目录…] …\assets\milkdrop [分辨率▼] [截图] [◀] [▶] [扫描] │
├──────────┬────────────┬────────────────────────────────┤
│ 分类 (22)│ 预设 (5)   │        画面预览（可调分辨率）   │
│ 01_flow  │ deep_curr… │        480×270                 │
│ 02_ripple│ graphite   │                                │
├──────────┴────────────┴────────────────────────────────┤
│ 01_flow/deep_currents 480x270 0.6ms/帧 峰值 145 近期 112 ✅│
└──────────────────────────────────────────────────────────┘
```

## 键盘

| 键 | 作用 |
|---|---|
| `空格` | 暂停 / 继续渲染 |
| `←` `→` | 上一个 / 下一个预设（**跨分类**循环） |
| `r` | 重测当前预设的衰减 |
| `a` | 全量扫描当前分类（4 秒/个，产出报告） |
| `s` / `S` | 截图到 `tools/logs/shots/` |
| `1`–`4` | 切分辨率 320×180 / 480×270 / 640×360 / 960×540 |

## 跳过过渡动画（2026-12-16 新增）

默认跳过 projectM 的预设过渡（soft cut）。桥新增
`auradsp_projectm_create_ex(..., no_transition=1)`，把 soft cut 设 0、
预设时长设极大、关掉 hard cut —— 加载后**约 0.1 秒**即显示目标画面，
而默认要等约 2 秒淡入。快速逐个检查时省时明显。

`--transition` 可切回保留过渡。

## 修复：切换时列表选中态不同步

旧实现 `_sync_lists → _on_cat → _on_preset → _load` 递归触发加载，
会覆盖刚设好的选中项，快速点击时状态错乱。现在加载与列表刷新**完全
解耦**：`_select(path)` 只负责把列表滚动/高亮到目标，`_load(path)` 只
负责渲染，二者不互相调用。

## 衰减判定

底栏实时显示「近期」亮度——它是**末 5 帧中位数**，低于 `0.5` 就标
`❌ 衰减到黑`。这与 `tools/gen` 里黑屏排查用的判据完全一致。

判定依据（2026-12-16 源码级排查结论）：projectM 的 comp 着色器里若用了
`fract()`，或 `step()` 驱动的 `mix()` 硬切换，画面会在约 1.6 秒后衰减
到全黑。生成器的 `check_milkdrop_presets.py` 已静态拦截这两类写法。

## 输出目录

| 产物 | 位置 |
|---|---|
| GUI 全量扫描报告 | `tools/logs/milkdrop-audit-<ts>.txt` |
| CLI 扫描报告 | `tools/logs/milkdrop-cli-scan-<ts>.txt` |
| 截图 | `tools/logs/shots/<分类>__<预设>.png` |

## 依赖

- **Windows 专用**：桥使用 WGL 上下文（Linux 桥另有实现，GUI 未适配）
- 需要先构建桥：`python tools/run.py build-windows`（本轮新增的
  `create_ex` 需要重新构建才有）
- 桥路径优先从 `toolchain.json` 的 `artifacts.projectm_bridge` 读取，
  其次回落 `build/projectm-bridge/Release/`

## 为什么用 PPM 而不是 PIL

`tk.PhotoImage` 原生支持 **PPM (P6)** 格式，直接喂字节流即可；PNG 截图
用标准库 `zlib` 手写（约 20 行）。引入 PIL 会破坏项目的「零第三方依赖」
铁律。实测 480×270 渲染耗时 **0.6 ms/帧**，完全够测试用。

