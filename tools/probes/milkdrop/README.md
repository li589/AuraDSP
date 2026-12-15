# MilkDrop 预设测试器

GUI 可视化测试 `assets/milkdrop/` 下的全部预设。**零第三方依赖**
（只用 Python 标准库 tkinter + ctypes）。

## 用法

```bash
python tools/run.py milkdrop-preview
# 或直接
python tools/probes/milkdrop/preview_tk.py
```

## 界面

```
┌──────────────────────────────────────────────────────────┐
│ [选择目录…] …\assets\milkdrop   [全量扫描] [重测] [◀] [▶] │
├──────────┬────────────┬────────────────────────────────┤
│ 分类 (22)│ 预设 (5)   │        画面预览                │
│ 01_flow  │ deep_curr… │        480×270                 │
│ 02_ripple│ graphite   │                                │
│ …        │ …          │                                │
├──────────┴────────────┴────────────────────────────────┤
│ 01_flow/deep_currents  0.6ms/帧  峰值 145  近期 112 ✅稳定 │
└──────────────────────────────────────────────────────────┘
```

## 键盘

| 键 | 作用 |
|---|---|
| `空格` | 暂停 / 继续渲染 |
| `←` `→` | 上一个 / 下一个预设（**跨分类**循环） |
| `r` | 重测当前预设的衰减 |
| `a` | **全量扫描当前分类**（4 秒/个，产出报告） |

## 衰减判定

底栏实时显示「近期」亮度——它是**末 5 帧中位数**，低于 `0.5` 就标
`❌ 衰减到黑`。这与 `tools/gen` 里黑屏排查用的判据完全一致。

判定依据（2026-12-16 源码级排查结论）：projectM 的 comp 着色器里若用了
`fract()`，或 `step()` 驱动的 `mix()` 硬切换，画面会在约 1.6 秒后衰减
到全黑。生成器的 `check_milkdrop_presets.py` 已静态拦截这两类写法。

## 全量扫描报告

点「全量扫描本分类」会逐个渲染该分类的预设，报告写到：

```
tools/logs/milkdrop-audit-<时间戳>.txt
```

格式：

```
分类 01_flow：5 个预设，衰减 0 个
  deep_currents              rc=0 峰 145.0 尾 111.8  OK
  graphite                   rc=0 峰 128.2 尾  92.1  OK
  ...
```

## 依赖

- **Windows 专用**：桥使用 WGL 上下文（Linux 桥另有实现，GUI 未适配）
- 需要先构建桥：`python tools/run.py build-windows`
- 桥路径优先从 `toolchain.json` 的 `artifacts.projectm_bridge` 读取，
  其次回落 `build/projectm-bridge/Release/`

## 为什么用 PPM 而不是 PIL

`tk.PhotoImage` 原生支持 **PPM (P6)** 格式，直接喂字节流即可；引入 PIL
会破坏项目的「零第三方依赖」铁律。实测 480×270 渲染耗时 **0.6 ms/帧**，
完全够测试用。
