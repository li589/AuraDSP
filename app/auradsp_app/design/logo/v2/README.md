# AuraDSP v2 · Impulse Core（脉冲核心）

> 版本：v2.0（2027-01-02 矢量重绘完成）
> 状态：**待 owner 目检** —— 目检通过后统一替换各端图标与官网 favicon/头部标记（见上级 `README.md` §4）。
> 原型权威：`prototype.png` —— owner 2027-01-02 贴出的四方案概念集原型图（D 象限面板）。
> **owner 21:26 裁定：不采用本目录备选库的 D 族位图素材（impulse-core jpeg 族），直接以该原型图为唯一原型重绘矢量。**

## 1. 设计意图

- 方向 D「Impulse Core」：中心冲激 = 系统对瞬态的响应轴；外围断环 = 单层响应结构（docx 建议只保留 1–2 层，防雷达/声呐感）。
- 四弧断环在上下左右留缺口，冲激主轴与水平尾线穿过缺口——「核心稳定、响应在外」的几何叙事。
- 色彩采用 docx §07 统一视觉系统建议色（旧荧光绿保留为 UI 强调色候选，不作 logo 主色）：

| 角色 | 色值 | 用途 |
|---|---|---|
| 石墨黑 | `#101319` | 深色底 / 应用图标容器 |
| 冰青 | `#72DCE5` | 主识别色（冲激 / DSP 字标） |
| 冷白 | `#D9F2F4` | 反白图形 / Aura 字标 |
| 蓝灰 | `#8B9AA6` | 断环渐变尾 / 标语 / 次级 |

- 字标双色：Aura 冷白 / DSP 冰青；字形沿用 `../typography/build_wordmark.py`（Bricolage Grotesque 700 转曲，字距口径不变）。

## 2. 几何规格（256 网格）

- 断环：R=96，笔画 13，圆头；四弧各 62°，四维方向各留 28° 缺口。
- 冲激（完整形）：基线 y=128；尾线 x=18→88 与 162→238；双 blip 峰 y=108；主峰 (128,26)；谷 (141,198)；笔画 10，圆头圆角。
- 简化形（16/20/24px App 与托盘）：去尾线与 blip，环笔画 19（托盘 16）、冲激笔画 15（托盘 12）并放大 1.22×。
- 竖排锁定（原型形态）：标记 232 + 字标 cap64 + 标语「IMPULSE CORE」cap17、字距 +150 font units，两侧短划同标语色。
- 横排锁定：标记 72 + 字标 cap40（页眉 / README 横幅用）。
- 浅底变体：环 `#5E7386→#31435A`、冲激 `#0891B2→#0E7490`、Aura `#16202B` / DSP `#0891B2`，保证浅底对比度。
- 单色版：`auradsp-mark-mono.svg`（currentColor），供反白/纯黑/印刷。

## 3. 文件清单

| 文件 | 内容 |
|---|---|
| `prototype.png` | 唯一原型（概念集 D 象限截图，owner 提供） |
| `auradsp-mark.svg` / `-light` / `-mono` | 主标记 深/浅/单色 |
| `auradsp-app-icon.svg` / `-small` | 应用图标（圆角方形容器）/ 小尺寸简化 |
| `auradsp-tray.svg` / `-light` / `-dark` | 托盘：彩色（深任务栏）/ 浅字（深任务栏）/ 深字（浅任务栏） |
| `auradsp-lockup-stacked-dark/light.svg` | 竖排锁定 + 标语（原型形态） |
| `auradsp-lockup-dark/light.svg` | 横排锁定 |
| `auradsp-wordmark-two-dark/light.svg` | 双色字标独立件 |
| `icons/` | app 16–1024 PNG、tray 16–256 PNG、tray-dark 16–40 PNG、mark 512/1024、`auradsp.ico`、`auradsp-tray.ico`、四件锁定 PNG |
| `preview.html` | 目检页（深/浅锁定、尺寸矩阵、任务栏、单色、色板、规格） |
| `build_assets.py` | 生成脚本（SVG 源 + Edge 无头渲染 + LANCZOS 导出 + ICO 打包） |

## 4. 重建

```bash
# 依赖：Pillow / numpy / fontTools + Edge（本机 Python 3.12 已具备）
python app/auradsp_app/design/logo/v2/build_assets.py
```

## 5. 最小尺寸与留白

- 符号单独 ≥16px；横排锁定 ≥96px 宽；竖排锁定 ≥180px 宽。
- 16/20/24px 一律简化形；托盘 16px 已验证冲激可读。
- 留白：竖排锁定最小留白 = 字标大写高度 50%；图标四周 ≥ 圆角半径 1/2。

## 6. 待办（目检通过后）

各端落点统一替换：Windows exe / 托盘 / Android 自适应图标 / 安装器 ×2 / **官网 favicon + 头部 `.brand-mark`**（退役双椭圆交环标记），清单见上级 `README.md` §4。