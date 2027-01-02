# AuraDSP logo 备选方案 2027-01（初筛入库）

> 入库日期：2027-01-02；来源：owner 初筛后的 `AuraDSP Logo设计` 目录（17 件全量收录，含文档）。
> 状态：**方向已裁定（2027-01-02）** —— owner 选定 D·Impulse Core；21:26 追加裁定：**不采用 D 族位图素材**，以四方案概念集原型图（已复制为 `../v2/prototype.png`）为唯一原型重绘矢量，成果在 `../v2/`。其余族素材仅作研究存档；各端图标目检通过前仍用 v1（见上级 `README.md` §4）。
> 素材均为位图（JPEG/PNG/WebP），选定后须按上级目录的 SVG 源 + 尺寸导出链路重绘为矢量。

## 1. 四套方向（源自《AuraDSP Logo 四套方案深入探索.docx》）

| 方案 | 核心隐喻 | 气质 | 本目录文件族 | 件数 |
|---|---|---|---|---|
| **A / Signal Aperture**（信号透镜） | 两侧收敛的几何构成受控信号入口/出口，中心节点代表聚焦重构 | 精密、理性 | `auradsp-signal-aperture-logo-symbol*.jpeg` | 5 |
| **B / Phase Knot**（相位结） | 两条连续路径在中心交织，表达双声道/相位差/信号叠加 | 抽象、优雅 | `auradsp-phase-knot-logo*.jpeg` | 2 |
| **C / Signal Chain**（模块信号链） | 输入/处理/输出节点与路径连接（本目录图形为齿轮+电路走线模块链） | 工程、系统化 | `auradsp-minimalist-vector-logo.jpeg`、`auradsp-compact-minimalist-vector-logo.jpeg` | 2 |
| **D / Impulse Core**（脉冲核心） | 中心冲激 + 同心/衰减响应 | 技术、专业 | `auradsp-impulse-core-logo-symbol*.jpeg` | 4 |

其他文件：
- `AuraDSP Logo 四套方案深入探索.docx` — 概念研究稿（A–D 四路线 + 横向比较，非最终定稿）
- `AuraDSP四象限标志概念集.png` — 四方向 2×2 总览（各带 AuraDSP 字标与副标）
- `increation-80a5275d-output-0.png`、`increation-b59a35f3-output-0.webp` — 生成参考稿（未标方向）

## 2. 文件清单（17 件）

```
AuraDSP Logo 四套方案深入探索.docx          (165 KB)
AuraDSP四象限标志概念集.png                  (1.6 MB)
auradsp-signal-aperture-logo-symbol.jpeg     + (1)(2)(3)(4)   ← A
auradsp-phase-knot-logo.jpeg + variation-3-smooth-natural      ← B
auradsp-minimalist-vector-logo.jpeg            ← C
auradsp-compact-minimalist-vector-logo.jpeg    ← C
auradsp-impulse-core-logo-symbol.jpeg          + (1)(2)(3)    ← D
increation-80a5275d-output-0.png
increation-b59a35f3-output-0.webp
```

## 3. 文档要点摘要（docx）

- **目标**：logo 要表达「能接管、组织并实时处理系统音频的技术系统」，兼顾工程可信度、信号处理能力与产品完成度；从旧 v1「A 字母 + 正弦波 + 双层光环」跳出。
- **设计原则**：先建立可识别几何轮廓，再考虑渐变/材质/动效；辨识度不依赖发光、阴影或复杂细节；16–24px 仍清晰，可转单色/反白/低对比。
- **避免**：均衡器柱、音符、耳机等泛音频符号；优先信号通道、相位关系、模块路由、冲激响应等专业隐喻。
- **横向比较要点**（详见 docx §06）：DSP 专业指向 D 最高、A/C 高、B 中高；独立品牌辨识潜力 B 很高、A 高、D 中高、C 中。C 与产品架构最一致但需防「流程图感」；D 需防「雷达/声呐感」；B 需防「∞ 符号感」。

## 4. 后续

1. owner 按四方向筛选 → 选定 1 个方向；
2. 按 v1 工程链路转 SVG 源 + 生成各尺寸导出（占位：`../archive-v1/build_assets.py` 仅供参考，v2 需新规格）；
3. 各端落点统一替换（App 图标/托盘/Android/安装器/**官网 favicon 与头部标记**，见上级 `README.md` §4）。
