# AuraDSP 品牌标记与 logo 设计

> 版本：v2.1（2027-01-02；v2.0 重整 + 同日 v2 矢量重绘）
> 状态：**v2 矢量重绘完成，待 owner 目检** —— owner 选定 D·Impulse Core，并裁定不采用 D 族位图素材、以四方案概念集原型图（`v2/prototype.png`）为唯一原型；v2 全套资产在 `v2/`。**各端图标当前仍沿用 v1 资产**，目检通过后统一替换（含**官网 favicon 与头部标记**，见 §4）。

## 1. 目录结构

| 目录 | 内容 | 状态 |
|---|---|---|
| `candidates-2027-01/` | 2027-01-02 owner 初筛后的备选：A/B/C/D 四方向概念研究稿（docx）+ 17 件图 | **备选·已裁定方向 D（不采用 D 族位图）** |
| `v2/` | v2 Impulse Core 矢量全套：mark/app-icon/tray/竖横锁定 SVG、`icons/` PNG+ICO、`preview.html` 目检页、`build_assets.py`、`prototype.png` 唯一原型 | **待目检** |
| `typography/` | 字体/字标设计（保留）：字标 SVG（Bricolage Grotesque 700 转曲）、`build_wordmark.py`、字距试验页 | 保留 |
| `archive-v1/` | v1「声波光环 A」全部视觉资产：mark/lockup/app-icon/tray SVG、`icons/` PNG+ICO、概念稿、预览页与生成脚本 | **已归档（只读）** |

## 2. 品牌设计思路（保留）

- 设计原则（v1 定稿口径，继续有效）：**辨识度不依赖发光、阴影或复杂细节**，先建立可识别的几何轮廓。
- v2 探索方向（《AuraDSP Logo 四套方案深入探索》）：从旧有「A 字母 + 正弦波 + 双层光环」跳出；避免均衡器柱/音符/耳机等泛音频符号；优先使用信号通道、相位关系、模块路由、冲激响应等专业隐喻；16–24px 清晰轮廓，可转单色/反白/低对比版本。
- **v2 定色（docx §07 建议色，2027-01-02 起）**：石墨黑 `#101319` / 冰青 `#72DCE5` / 冷白 `#D9F2F4` / 蓝灰 `#8B9AA6`；旧荧光绿保留为 UI 强调色候选，不作 logo 主色。v2 几何与规格见 `v2/README.md`。
- 品牌命名体系（名称为准）：[`docs/00-总览/产品架构总览.md`](../../../../docs/00-总览/产品架构总览.md) §1（唯一真相源）。
- v1 完整概念与规格原文见 `archive-v1/README.md`（声波光环 A：A 字形骨架 + 波形横杠 + 双层光环；深色渐变 `#D4FF3F → #9BF873 → #64F0DC`）。

## 3. 字体设计（保留）

- 字标：**Bricolage Grotesque 700** 转曲（`typography/auradsp-wordmark-{light,dark}.svg`），不依赖目标机器安装字体；字体本体在 `app/auradsp_app/assets/fonts/BricolageGrotesque.ttf`。
- 字距与 pair-kern 口径见 `typography/build_wordmark.py` 顶部 `TRACKING` / `PAIR_KERN`。
- 重建：`python app/auradsp_app/design/logo/typography/build_wordmark.py`（fontTools）。

## 4. 各端图标现状（v1 资产仍在生效，v2 定稿后统一替换）

| 落点 | 当前来源 |
|---|---|
| Windows exe 图标 | `app/auradsp_app/windows/runner/resources/app_icon.ico`（来自 `archive-v1/icons/auradsp.ico`） |
| 托盘 | `app/auradsp_app/assets/tray_icon.{ico,png}`、`tray_icon_256.png` |
| Android 自适应图标 | `res/drawable/ic_launcher_foreground.xml`（自 v1 `auradsp-app-icon.svg` 转换）+ `mipmap-anydpi-v26/ic_launcher(_round).xml` + `values/ic_launcher_background.xml` |
| 安装器 | `installer/windows/custom_installer/{bootstrapper/resources,wizard/windows/runner/resources}/app_icon.ico` |
| 官网 | `promo-site/assets/favicon.svg` + `index.html` / `docs.html` 头部 `.brand-mark` 内联 SVG |

> ⚠️ **待统一事项（owner 2027-01-02：网站图标之后一并统一）**：官网现用的标记是**双椭圆交环 + 中心圆点**（2026-12 官网改版引入、不在 v1 设计目录内），与 App 端 v1「声波光环 A」**并存两套**。v2 定稿后须把 App 图标/托盘/安装器/Android 与**官网 favicon + 头部标记**一并替换为同一 v2 标记。

## 5. 相关

- 设计令牌（颜色单一真相源）：`app/auradsp_app/design/tokens/aura.tokens.json`
- 归档纪律：[`docs/00-总览/文档真相源规范-2027-01-01.md`](../../../../docs/00-总览/文档真相源规范-2027-01-01.md)（快照不改写）
