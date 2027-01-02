# AuraDSP 品牌标记 v1 — 声波光环 A（已归档）

> **归档日期：2027-01-02**（owner 指令：旧方案统一归档；v2 重设计启动，备选见 `../candidates-2027-01/`）
> 本目录为**只读历史资产**，不再更新；重建脚本保留仅供追溯（输出已改回本目录）。
> 品牌设计思路与字体/字标设计已保留在上级 `README.md` 与 `../typography/`。

**原概念（2026-10-28 定稿）**：声波光环 A —— 字母 A 为骨架，横杠是一条平滑波形，外圈双层光环表示辐射。
**原渐变**：酸绿 `#D4FF3F` → 青 `#64F0DC`（深色主题）；浅色主题使用令牌内的橄榄绿 → 深青。

## 原文件表

| 文件 | 用途 |
|---|---|
| `auradsp-mark.svg` | 主标记，透明底，用于深色背景 |
| `auradsp-mark-light.svg` | 浅色背景版（olive → teal 渐变，保证对比度） |
| `auradsp-mark-mono.svg` | 单色版（`currentColor`），用于印刷/单色场景 |
| `auradsp-lockup-dark.svg` / `-light.svg` | 横排锁定（深/浅背景） |
| `auradsp-app-icon.svg` / `auradsp-app-icon-small.svg` | App 图标（深色圆角底）/ 16·20·24px 简化版（去光环、A 放大） |
| `auradsp-tray.svg` / `-dark.svg` / `-light.svg` | 托盘图标（渐变 / 深色 / 浅色） |
| `concept-1-aura-a.svg`、`concept-2-ripple-source.svg`、`concept-3-aura-cut.svg` | 早期三稿概念（未采用） |
| `icons/` | 29 PNG（app 16–1024、tray 渐变 16–256、tray-dark 16–40、mark/lockup 大图）+ `auradsp.ico`（16–256）+ `auradsp-tray.ico`（16–64） |
| `brand-sheet.png` | 品牌一页纸预览 |
| `final.html`、`preview.html` | 预览页（内部相对链接随目录保留） |
| `build_assets.py` | v1 资产生成脚本（输出目录已改回 `archive-v1/`，融合 Edge 渲染） |

> 字标原为 `auradsp-wordmark-{light,dark}.svg`，已移入 `../typography/` 保留为字体设计。

## 原规格

- **构图**：256 单位网格；A 顶点 `(128,52)`，双脚 `(58,198)/(198,198)`，主笔画 23；波形横杠基线 `y=150`、振幅 ±10、笔画 11，两端水平接入两腿内缘；光环 `r=94/104`。
- **颜色**：深色渐变 `#D4FF3F → #9BF873 → #64F0DC`；图标底 `#0E0F13`；浅色渐变 `#5B7A00 → #2F7D46 → #0E7C6B`。
- **最小尺寸**：符号 ≥16px；横排锁定 ≥96px 宽。16/20/24px 的 App 图标使用简化版（去光环、A 放大）；托盘图标始终使用去光环版本。
- **留白**：横排锁定四周留白 ≥ 字标大写高度的 50%。

## 已接入记录（2026-10-28，v2 定稿后统一替换）

| App 路径 | 来源 |
|---|---|
| `app/auradsp_app/windows/runner/resources/app_icon.ico` | `icons/auradsp.ico` |
| `app/auradsp_app/assets/tray_icon.ico` | `icons/auradsp-tray.ico` |
| `app/auradsp_app/res/drawable/ic_launcher_foreground.xml`（Android） | `auradsp-app-icon.svg` 转 VectorDrawable |
