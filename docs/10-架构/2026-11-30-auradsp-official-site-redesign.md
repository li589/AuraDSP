# AuraDSP Official Site Redesign Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Rebuild `promo-site/` as a formal AuraDSP product website with static-readable content, real product screenshots, restrained motion, and direct `file://` compatibility.

**Architecture:** All product copy and navigation live in semantic static HTML. A single classic JavaScript file enhances screenshot tabs, mobile navigation, scroll reveal, current-section state, and a lightweight SVG signal animation. No framework, build step, backend, ES Module, or Three.js runtime is required.

**Tech Stack:** HTML5, CSS Cascade Layers, classic JavaScript, inline SVG, WebP images, Node built-in test runner, Edge headless with SwiftShader, Python Pillow/fontTools for asset verification.

**Spec:** `docs/superpowers/specs/2026-11-30-auradsp-official-site-redesign.md`

## Global Constraints

- Zero build, zero backend, zero external runtime requests.
- All runtime assets are local and use relative paths.
- The page must remain readable when JavaScript is disabled.
- Load `assets/js/product.js` with `<script src="./assets/js/product.js" defer></script>`; do not use `type="module"`.
- Do not use `import`, `export`, or top-level `await` in `product.js`.
- Keep near-black `#08090B` and acid green `#D4FF3F`; acid green is limited to actions, links, and state.
- Remove all chapter, narration, hotspot, timeline, placeholder, and 3D language from the rendered site.
- Download links point to `https://github.com/li589/AuraDSP/releases`; do not claim installers are already published.
- Do not commit, push, or publish unless the user explicitly requests it.
- Do not modify original screenshots under `docs/ui-redesign/`.
- Respect `prefers-reduced-motion` and keep all content visible without JavaScript.

---

### Task 1: Prepare Real Product Screenshot Assets

**Files:**
- Create: `promo-site/assets/images/home.webp`
- Create: `promo-site/assets/images/chain.webp`
- Create: `promo-site/assets/images/plugins.webp`
- Create: `promo-site/assets/images/eel2.webp`
- Create: `promo-site/tests/product-assets.test.mjs`
- Temporary: `tmp/prepare_product_images.py`

**Interfaces:**
- Consumes: existing repository screenshots only.
- Produces: four local WebP assets at a consistent 16:10 aspect ratio for the product gallery.

- [ ] **Step 1: Write the failing asset test**

```js
// promo-site/tests/product-assets.test.mjs
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';

const assets = ['home', 'chain', 'plugins', 'eel2'];

function readVp8Dimensions(bytes) {
  assert.equal(bytes.subarray(0, 4).toString('ascii'), 'RIFF');
  assert.equal(bytes.subarray(8, 12).toString('ascii'), 'WEBP');
  let offset = 12;
  while (offset + 8 <= bytes.length) {
    const chunkName = bytes.toString('ascii', offset, offset + 4);
    const chunkSize = bytes.readUInt32LE(offset + 4);
    const payloadOffset = offset + 8;
    const payloadEnd = payloadOffset + chunkSize;
    assert.ok(payloadEnd <= bytes.length);
    if (chunkName === 'VP8 ') {
      assert.ok(chunkSize >= 10);
      const frame = bytes.subarray(payloadOffset, payloadEnd);
      assert.deepEqual([...frame.subarray(3, 6)], [0x9d, 0x01, 0x2a]);
      return {
        width: frame.readUInt16LE(6) & 0x3fff,
        height: frame.readUInt16LE(8) & 0x3fff,
      };
    }
    offset = payloadEnd + (chunkSize % 2);
  }
  assert.fail('WebP file does not contain a VP8 frame');
}

for (const name of assets) {
  test(`${name} is a non-empty 1600x1000 WebP asset`, async () => {
    const bytes = await readFile(new URL(`../assets/images/${name}.webp`, import.meta.url));
    const { width, height } = readVp8Dimensions(bytes);
    assert.equal(width, 1600);
    assert.equal(height, 1000);
    assert.ok(bytes.length > 10_000);
  });
}
```

- [ ] **Step 2: Run the test and verify RED**

Run: `node --test promo-site/tests/product-assets.test.mjs`

Expected: FAIL because `promo-site/assets/images/*.webp` do not exist.

- [ ] **Step 3: Create the deterministic crop/convert script**

```python
# tmp/prepare_product_images.py
from pathlib import Path
from PIL import Image, ImageOps

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "promo-site" / "assets" / "images"
OUT.mkdir(parents=True, exist_ok=True)

JOBS = [
    ("docs/ui-redesign/01-home.png", "home.webp", (25, 56, 2038, 1314)),
    ("docs/ui-redesign/12-chain-page.png", "chain.webp", (216, 0, 2344, 1330)),
    ("docs/ui-redesign/plugin_m1_01_overview.png", "plugins.webp", (54, 56, 1346, 864)),
    ("docs/ui-redesign/eel_01_syntax_highlight_and_sliders.png", "eel2.webp", (54, 56, 1346, 864)),
]

for source, target, box in JOBS:
    image = Image.open(ROOT / source).convert("RGB").crop(box)
    image = ImageOps.fit(image, (1600, 1000), method=Image.Resampling.LANCZOS, centering=(0.5, 0.5))
    image.save(OUT / target, "WEBP", quality=88, method=6)
    print(f"{target}: {image.size}, {(OUT / target).stat().st_size} bytes")
```

- [ ] **Step 4: Run the asset script**

Run: `python tmp/prepare_product_images.py`

Expected: four WebP files are created under `promo-site/assets/images/`.

- [ ] **Step 5: Run the asset test and verify GREEN**

Run: `node --test promo-site/tests/product-assets.test.mjs`

Expected: 4 passed, 0 failed.

- [ ] **Step 6: Remove the temporary script**

Delete `tmp/prepare_product_images.py` after the assets and test pass. Do not delete the generated WebP files.

---

### Task 2: Replace the Chapter Shell with the Static Product Website

**Files:**
- Modify: `promo-site/index.html`
- Create: `promo-site/tests/product-content.test.mjs`

**Interfaces:**
- Consumes: screenshot assets from Task 1.
- Produces: static section IDs `product`, `capabilities`, `platforms`, `download`, `opensource`; screenshot tabs `data-screen="home|chain|plugins|eel2"`; classic script entry `assets/js/product.js`.

- [ ] **Step 1: Write the failing content contract test**

```js
// promo-site/tests/product-content.test.mjs
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';

const html = await readFile(new URL('../index.html', import.meta.url), 'utf8');

test('contains the formal product sections', () => {
  for (const id of ['product', 'capabilities', 'platforms', 'download', 'opensource']) {
    assert.match(html, new RegExp(`id="${id}"`));
  }
});

test('loads the classic deferred product script', () => {
  assert.match(html, /<script src="\.\/assets\/js\/product\.js" defer><\/script>/);
  assert.doesNotMatch(html, /type="module"/);
});

test('contains real screenshot references', () => {
  for (const name of ['home', 'chain', 'plugins', 'eel2']) {
    assert.match(html, new RegExp(`assets/images/${name}\\.webp`));
  }
});

test('removes chapter and placeholder language', () => {
  for (const phrase of ['把声音拆开看', '播放讲解', '章节框架已就绪', '三维交互待接入', '检查部件']) {
    assert.equal(html.includes(phrase), false, phrase);
  }
});
```

- [ ] **Step 2: Run the test and verify RED**

Run: `node --test promo-site/tests/product-content.test.mjs`

Expected: FAIL because the current HTML still contains the chapter shell and module script.

- [ ] **Step 3: Replace `promo-site/index.html`**

Use this complete document as the implementation target:

```html
<!DOCTYPE html>
<html lang="zh-CN">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0, viewport-fit=cover">
  <meta name="theme-color" content="#08090B">
  <meta name="description" content="AuraDSP 是面向 Windows、Linux 与 Android Root 的系统级音频处理引擎，集成 DSP、插件、脚本与系统音频。">
  <meta property="og:title" content="AuraDSP — 系统级音频处理引擎">
  <meta property="og:description" content="Windows、Linux 与 Android Root。DSP、插件、脚本与系统音频集成，共用一套处理链。">
  <meta property="og:type" content="website">
  <meta property="og:locale" content="zh_CN">
  <title>AuraDSP — 系统级音频处理引擎</title>
  <link rel="icon" href="assets/favicon.svg" type="image/svg+xml">
  <link rel="stylesheet" href="assets/css/fonts.css">
  <link rel="stylesheet" href="assets/css/base.css">
  <link rel="stylesheet" href="assets/css/product.css">
  <link rel="stylesheet" href="assets/css/responsive.css">
</head>
<body>
  <a class="skip-link" href="#main">跳到主要内容</a>

  <header class="site-header" data-header>
    <div class="header-inner">
      <a class="brand" href="#product" aria-label="AuraDSP 首页">
        <svg class="brand-mark" viewBox="0 0 38 38" aria-hidden="true" focusable="false">
          <ellipse cx="19" cy="19" rx="7" ry="16" transform="rotate(-35 19 19)"/>
          <ellipse cx="19" cy="19" rx="7" ry="16" transform="rotate(35 19 19)"/>
          <circle cx="19" cy="19" r="2.2" fill="currentColor" stroke="none"/>
        </svg>
        <span class="wordmark">AuraDSP</span>
      </a>

      <nav id="primary-nav" class="primary-nav" aria-label="主导航" data-nav>
        <a href="#product" aria-current="page">产品</a>
        <a href="#capabilities">能力</a>
        <a href="#platforms">平台</a>
        <a href="#download">下载</a>
        <a href="#opensource">开源</a>
      </nav>

      <a class="header-github" href="https://github.com/li589/AuraDSP" target="_blank" rel="noopener noreferrer">GitHub <span aria-hidden="true">↗</span></a>

      <button class="menu-toggle" type="button" aria-expanded="false" aria-controls="primary-nav" data-menu-toggle>
        <span class="visually-hidden">打开导航菜单</span>
        <span aria-hidden="true"></span>
        <span aria-hidden="true"></span>
      </button>
    </div>
  </header>

  <main id="main">
    <section id="product" class="hero section-shell" aria-labelledby="hero-title">
      <div class="hero-copy reveal">
        <p class="eyebrow">AuraDSP · 系统音频处理</p>
        <h1 id="hero-title">系统级<br>音频处理引擎</h1>
        <p class="hero-subtitle">Windows、Linux 与 Android Root。DSP、插件、脚本与系统音频集成，共用一套处理链。</p>
        <div class="hero-actions">
          <a class="button button-primary" href="#download">查看下载</a>
          <a class="button button-secondary" href="https://github.com/li589/AuraDSP" target="_blank" rel="noopener noreferrer">GitHub <span aria-hidden="true">↗</span></a>
        </div>
        <p class="hero-status">Windows 10/11 · Linux · Android Root</p>
      </div>

      <div class="product-gallery reveal" data-gallery>
        <div class="gallery-tabs" role="tablist" aria-label="产品界面">
          <button id="tab-home" type="button" role="tab" aria-selected="true" aria-controls="shot-home" data-screen="home">主页</button>
          <button id="tab-chain" type="button" role="tab" aria-selected="false" aria-controls="shot-chain" data-screen="chain" tabindex="-1">处理链</button>
          <button id="tab-plugins" type="button" role="tab" aria-selected="false" aria-controls="shot-plugins" data-screen="plugins" tabindex="-1">插件</button>
          <button id="tab-eel2" type="button" role="tab" aria-selected="false" aria-controls="shot-eel2" data-screen="eel2" tabindex="-1">EEL2</button>
        </div>
        <div class="gallery-frame">
          <figure id="shot-home" role="tabpanel" aria-labelledby="tab-home" data-shot="home">
            <img src="assets/images/home.webp" width="1600" height="1000" alt="AuraDSP 主页界面，显示音频源、实时频谱与旁路状态" fetchpriority="high">
          </figure>
          <figure id="shot-chain" role="tabpanel" aria-labelledby="tab-chain" data-shot="chain" hidden>
            <img src="assets/images/chain.webp" width="1600" height="1000" alt="AuraDSP 处理链界面，显示可调整顺序的效果节点" loading="lazy">
          </figure>
          <figure id="shot-plugins" role="tabpanel" aria-labelledby="tab-plugins" data-shot="plugins" hidden>
            <img src="assets/images/plugins.webp" width="1600" height="1000" alt="AuraDSP 插件中心界面，显示四个插件槽与扫描目录" loading="lazy">
          </figure>
          <figure id="shot-eel2" role="tabpanel" aria-labelledby="tab-eel2" data-shot="eel2" hidden>
            <img src="assets/images/eel2.webp" width="1600" height="1000" alt="AuraDSP EEL2 脚本编辑器界面，显示代码与参数滑块" loading="lazy">
          </figure>
        </div>
      </div>
    </section>

    <section id="capabilities" class="section-shell capabilities" aria-labelledby="capabilities-title">
      <div class="section-heading reveal">
        <p class="eyebrow">核心能力</p>
        <h2 id="capabilities-title">从系统输入到最终输出</h2>
        <p>音频处理、插件与脚本位于同一条可调整的信号链中。</p>
      </div>

      <div class="capability-grid">
        <article class="capability reveal">
          <span class="capability-index">01</span>
          <h3>系统级接入</h3>
          <p>Windows WASAPI、AuraVAIO、ASIO 与系统 APO；Linux PulseAudio、PipeWire 与 ALSA。</p>
        </article>
        <article class="capability reveal">
          <span class="capability-index">02</span>
          <h3>自研 DSP 链</h3>
          <p>均衡、压缩、低音、卷积、DDC、空间与输出效果，可按需要调整顺序。</p>
        </article>
        <article class="capability reveal">
          <span class="capability-index">03</span>
          <h3>插件宿主</h3>
          <p>支持 VST3、CLAP 与 VST2，四个插件槽与多级插入。</p>
        </article>
        <article class="capability reveal">
          <span class="capability-index">04</span>
          <h3>EEL2 脚本</h3>
          <p>实时可编程 DSP，支持立体声与多声道脚本、参数滑块和脚本库。</p>
        </article>
        <article class="capability reveal">
          <span class="capability-index">05</span>
          <h3>卷积与校准</h3>
          <p>脉冲响应卷积、VDC 耳机校准与资源库管理。</p>
        </article>
        <article class="capability reveal">
          <span class="capability-index">06</span>
          <h3>实时可视化</h3>
          <p>频谱、波形与信号链状态随音频处理实时更新。</p>
        </article>
      </div>
    </section>

    <section class="section-shell signal-section" aria-labelledby="signal-title">
      <div class="section-heading reveal">
        <p class="eyebrow">信号链</p>
        <h2 id="signal-title">一条链路，完整处理</h2>
        <p>信号依次经过输入、捕获、前级、机架、处理、扩展与输出，由统一引擎调度。</p>
      </div>

      <div class="signal-diagram reveal" data-signal>
        <svg viewBox="0 0 1200 220" role="img" aria-labelledby="signal-svg-title signal-svg-desc">
          <title id="signal-svg-title">AuraDSP 信号链</title>
          <desc id="signal-svg-desc">输入、捕获、前级、机架、处理、扩展、输出与引擎八个节点依次连接。</desc>
          <defs>
            <linearGradient id="signal-line" x1="0" x2="1">
              <stop offset="0" stop-color="#D4FF3F" stop-opacity=".25"/>
              <stop offset=".5" stop-color="#D4FF3F"/>
              <stop offset="1" stop-color="#D4FF3F" stop-opacity=".25"/>
            </linearGradient>
          </defs>
          <path class="signal-path" d="M60 110 H1140" pathLength="1"/>
          <g class="signal-nodes">
            <g data-stage="0"><circle cx="60" cy="110" r="7"/><text x="60" y="150" text-anchor="middle">输入</text></g>
            <g data-stage="1"><circle cx="214" cy="110" r="7"/><text x="214" y="150" text-anchor="middle">捕获</text></g>
            <g data-stage="2"><circle cx="368" cy="110" r="7"/><text x="368" y="150" text-anchor="middle">前级</text></g>
            <g data-stage="3"><circle cx="522" cy="110" r="7"/><text x="522" y="150" text-anchor="middle">机架</text></g>
            <g data-stage="4"><circle cx="676" cy="110" r="7"/><text x="676" y="150" text-anchor="middle">处理</text></g>
            <g data-stage="5"><circle cx="830" cy="110" r="7"/><text x="830" y="150" text-anchor="middle">扩展</text></g>
            <g data-stage="6"><circle cx="984" cy="110" r="7"/><text x="984" y="150" text-anchor="middle">输出</text></g>
            <g data-stage="7"><circle cx="1140" cy="110" r="7"/><text x="1140" y="150" text-anchor="middle">引擎</text></g>
          </g>
          <circle class="signal-dot" r="5" fill="#D4FF3F">
            <animateMotion dur="6s" repeatCount="indefinite" path="M60 110 H1140"/>
          </circle>
        </svg>
      </div>
    </section>

    <section id="platforms" class="section-shell platforms" aria-labelledby="platforms-title">
      <div class="section-heading reveal">
        <p class="eyebrow">平台</p>
        <h2 id="platforms-title">同一引擎，不同平台</h2>
        <p>桌面端提供完整界面与插件工作流，Android Root 提供系统级音频注入。</p>
      </div>

      <div class="platform-grid">
        <article class="platform-card reveal">
          <p class="platform-label">Windows</p>
          <h3>Windows 10 / 11</h3>
          <p>WASAPI、AuraVAIO、ASIO、Voicemeeter 与系统 APO。</p>
          <span class="status">主力形态</span>
        </article>
        <article class="platform-card reveal">
          <p class="platform-label">Linux</p>
          <h3>Ubuntu / PipeWire</h3>
          <p>PulseAudio、PipeWire、虚拟设备与 ALSA 专家模式。</p>
          <span class="status">功能对等</span>
        </article>
        <article class="platform-card reveal">
          <p class="platform-label">Android</p>
          <h3>Android Root</h3>
          <p>通过 KernelSU / Magisk 与 AIDL effects HAL 注入系统音频。</p>
          <span class="status">端到端打通</span>
        </article>
      </div>
    </section>

    <section id="download" class="section-shell download" aria-labelledby="download-title">
      <div class="download-panel reveal">
        <div>
          <p class="eyebrow">下载</p>
          <h2 id="download-title">从 GitHub Releases 获取</h2>
          <p>安装包、便携包与更新以 GitHub Releases 页面为准。</p>
        </div>
        <a class="button button-primary" href="https://github.com/li589/AuraDSP/releases" target="_blank" rel="noopener noreferrer">打开发布页面 <span aria-hidden="true">↗</span></a>
      </div>
    </section>

    <section id="opensource" class="section-shell opensource" aria-labelledby="opensource-title">
      <div class="section-heading reveal">
        <p class="eyebrow">开源</p>
        <h2 id="opensource-title">源码、文档与问题反馈</h2>
        <p>AuraDSP 采用 GPL-3.0 许可。引擎、界面、安装器与测试均在仓库中维护。</p>
      </div>
      <div class="link-grid">
        <a class="link-card reveal" href="https://github.com/li589/AuraDSP" target="_blank" rel="noopener noreferrer"><span>源代码</span><span aria-hidden="true">↗</span></a>
        <a class="link-card reveal" href="https://github.com/li589/AuraDSP/issues" target="_blank" rel="noopener noreferrer"><span>问题反馈</span><span aria-hidden="true">↗</span></a>
        <a class="link-card reveal" href="https://github.com/li589/AuraDSP/releases" target="_blank" rel="noopener noreferrer"><span>发布记录</span><span aria-hidden="true">↗</span></a>
      </div>
    </section>

    <section class="section-shell faq" aria-labelledby="faq-title">
      <div class="section-heading reveal">
        <p class="eyebrow">常见问题</p>
        <h2 id="faq-title">安装与使用</h2>
      </div>
      <div class="faq-list">
        <details class="reveal"><summary>支持哪些平台？</summary><p>Windows 10/11、Linux 桌面与 Android Root。各平台接入方式不同，具体以 Releases 和仓库文档为准。</p></details>
        <details class="reveal"><summary>在哪里下载？</summary><p>所有下载入口统一指向 GitHub Releases，不提供未经确认的直链。</p></details>
        <details class="reveal"><summary>是否支持第三方插件？</summary><p>支持 VST3、CLAP 与 VST2，具体兼容性取决于插件与平台。</p></details>
        <details class="reveal"><summary>是否开源？</summary><p>是，项目采用 GPL-3.0 许可，源码与文档公开维护。</p></details>
      </div>
    </section>

    <section class="section-shell changelog" aria-labelledby="changelog-title">
      <div class="section-heading reveal">
        <p class="eyebrow">更新日志</p>
        <h2 id="changelog-title">近期变更</h2>
      </div>
      <ol class="changelog-list">
        <li class="reveal"><time datetime="2026-11-30">2026-11-30</time><div><h3>安装器安全门</h3><p>直压打包前增加驱动签名验证，提权恢复状态缺失时失败关闭。</p></div></li>
        <li class="reveal"><time datetime="2026-11-29">2026-11-29</time><div><h3>可视化与插件链路</h3><p>完善可视化反馈、插件宿主与多声道电平处理。</p></div></li>
        <li class="reveal"><time datetime="2026-11-20">2026-11-20</time><div><h3>Linux 与打包工具链</h3><p>完成 Linux 功能收编，推进打包工具链平台化。</p></div></li>
      </ol>
    </section>
  </main>

  <footer class="site-footer">
    <div class="footer-inner">
      <a class="brand footer-brand" href="#product" aria-label="AuraDSP 首页"><span class="wordmark">AuraDSP</span></a>
      <p>系统级音频处理引擎 · GPL-3.0</p>
      <nav aria-label="页脚导航">
        <a href="#product">产品</a>
        <a href="#download">下载</a>
        <a href="https://github.com/li589/AuraDSP" target="_blank" rel="noopener noreferrer">GitHub</a>
      </nav>
    </div>
  </footer>

  <script src="./assets/js/product.js" defer></script>
</body>
</html>
```

- [ ] **Step 4: Run the content test and verify GREEN**

Run: `node --test promo-site/tests/product-content.test.mjs`

Expected: 4 passed, 0 failed.

---

### Task 3: Add Classic-Script Product Interactions

**Files:**
- Create: `promo-site/assets/js/product.js`
- Create: `promo-site/tests/product-core.test.mjs`

**Interfaces:**
- Consumes: DOM contracts from Task 2.
- Produces: `clamp(value, min, max)`, `getScreenshotIndex(current, direction, count)`, `getSignalStage(index, count)`, `shouldAnimateSignals({ reduced, visible })`, and `initProduct()`.

- [ ] **Step 1: Write the failing core tests**

```js
// promo-site/tests/product-core.test.mjs
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import test from 'node:test';

const require = createRequire(import.meta.url);
const core = require('../assets/js/product.js');

test('clamp keeps values inside the requested range', () => {
  assert.equal(core.clamp(-1, 0, 10), 0);
  assert.equal(core.clamp(5, 0, 10), 5);
  assert.equal(core.clamp(11, 0, 10), 10);
});

test('screenshot tabs wrap in both directions', () => {
  assert.equal(core.getScreenshotIndex(0, -1, 4), 3);
  assert.equal(core.getScreenshotIndex(3, 1, 4), 0);
  assert.equal(core.getScreenshotIndex(1, 1, 4), 2);
});

test('signal stage clamps to the available nodes', () => {
  assert.equal(core.getSignalStage(-2, 8), 0);
  assert.equal(core.getSignalStage(4, 8), 4);
  assert.equal(core.getSignalStage(99, 8), 7);
});

test('signal animation respects reduced motion and visibility', () => {
  assert.equal(core.shouldAnimateSignals({ reduced: false, visible: true }), true);
  assert.equal(core.shouldAnimateSignals({ reduced: true, visible: true }), false);
  assert.equal(core.shouldAnimateSignals({ reduced: false, visible: false }), false);
});
```

- [ ] **Step 2: Run the test and verify RED**

Run: `node --test promo-site/tests/product-core.test.mjs`

Expected: FAIL because `assets/js/product.js` does not exist.

- [ ] **Step 3: Implement `product.js`**

```js
(function () {
  'use strict';

  function clamp(value, min, max) {
    return Math.min(max, Math.max(min, value));
  }

  function getScreenshotIndex(current, direction, count) {
    if (count <= 0) return 0;
    return ((current + direction) % count + count) % count;
  }

  function getSignalStage(index, count) {
    if (count <= 0) return 0;
    return clamp(Math.trunc(index), 0, count - 1);
  }

  function shouldAnimateSignals(state) {
    return Boolean(state && !state.reduced && state.visible);
  }

  function initProduct() {
    document.documentElement.classList.add('js');
    const header = document.querySelector('[data-header]');
    const nav = document.querySelector('[data-nav]');
    const menuToggle = document.querySelector('[data-menu-toggle]');
    const tabs = Array.from(document.querySelectorAll('[data-screen]'));
    const shots = Array.from(document.querySelectorAll('[data-shot]'));
    const reduceQuery = window.matchMedia('(prefers-reduced-motion: reduce)');
    const signal = document.querySelector('[data-signal] svg');
    let activeScreen = 0;

    function setMenu(open) {
      if (!nav || !menuToggle) return;
      nav.classList.toggle('is-open', open);
      menuToggle.setAttribute('aria-expanded', String(open));
      menuToggle.querySelector('.visually-hidden').textContent = open ? '关闭导航菜单' : '打开导航菜单';
    }

    function selectScreen(index, focusTab) {
      activeScreen = getSignalStage(index, tabs.length);
      tabs.forEach((tab, tabIndex) => {
        const selected = tabIndex === activeScreen;
        tab.setAttribute('aria-selected', String(selected));
        tab.tabIndex = selected ? 0 : -1;
        if (selected && focusTab) tab.focus();
      });
      shots.forEach((shot) => {
        shot.hidden = shot.dataset.shot !== tabs[activeScreen].dataset.screen;
      });
    }

    if (menuToggle && nav) {
      menuToggle.addEventListener('click', () => {
        setMenu(menuToggle.getAttribute('aria-expanded') !== 'true');
      });
      nav.addEventListener('click', (event) => {
        if (event.target.closest('a')) setMenu(false);
      });
      document.addEventListener('keydown', (event) => {
        if (event.key === 'Escape') setMenu(false);
      });
    }

    tabs.forEach((tab, index) => {
      tab.addEventListener('click', () => selectScreen(index, false));
      tab.addEventListener('keydown', (event) => {
        let next = index;
        if (event.key === 'ArrowRight') next = getScreenshotIndex(index, 1, tabs.length);
        else if (event.key === 'ArrowLeft') next = getScreenshotIndex(index, -1, tabs.length);
        else if (event.key === 'Home') next = 0;
        else if (event.key === 'End') next = tabs.length - 1;
        else return;
        event.preventDefault();
        selectScreen(next, true);
      });
    });

    const revealItems = Array.from(document.querySelectorAll('.reveal'));
    if ('IntersectionObserver' in window && !reduceQuery.matches) {
      document.documentElement.classList.add('has-reveal');
      const revealObserver = new IntersectionObserver((entries) => {
        entries.forEach((entry) => {
          if (!entry.isIntersecting) return;
          entry.target.classList.add('is-visible');
          revealObserver.unobserve(entry.target);
        });
      }, { rootMargin: '0px 0px -8% 0px', threshold: 0.08 });
      revealItems.forEach((item) => revealObserver.observe(item));
    } else {
      revealItems.forEach((item) => item.classList.add('is-visible'));
    }

    if ('IntersectionObserver' in window) {
      const sectionObserver = new IntersectionObserver((entries) => {
        entries.forEach((entry) => {
          if (!entry.isIntersecting) return;
          document.querySelectorAll('.primary-nav a').forEach((link) => {
            const active = link.getAttribute('href') === `#${entry.target.id}`;
            if (active) link.setAttribute('aria-current', 'page');
            else link.removeAttribute('aria-current');
          });
        });
      }, { rootMargin: '-20% 0px -65% 0px', threshold: 0 });
      document.querySelectorAll('main section[id]').forEach((section) => sectionObserver.observe(section));
    }

    function updateHeader() {
      if (!header) return;
      header.classList.toggle('is-scrolled', window.scrollY > 12);
    }

    function updateSignal() {
      if (!signal) return;
      const visible = !document.hidden;
      const animate = shouldAnimateSignals({ reduced: reduceQuery.matches, visible });
      if (animate && typeof signal.unpauseAnimations === 'function') signal.unpauseAnimations();
      else if (typeof signal.pauseAnimations === 'function') signal.pauseAnimations();
    }

    updateHeader();
    updateSignal();
    window.addEventListener('scroll', updateHeader, { passive: true });
    document.addEventListener('visibilitychange', updateSignal);
    if (typeof reduceQuery.addEventListener === 'function') {
      reduceQuery.addEventListener('change', () => {
        if (reduceQuery.matches) revealItems.forEach((item) => item.classList.add('is-visible'));
        updateSignal();
      });
    }
  }

  const api = {
    clamp,
    getScreenshotIndex,
    getSignalStage,
    shouldAnimateSignals,
    initProduct,
  };

  if (typeof module === 'object' && module.exports) module.exports = api;
  if (typeof window !== 'undefined') window.AuraProduct = api;
  if (typeof document !== 'undefined') {
    if (document.readyState === 'loading') {
      document.addEventListener('DOMContentLoaded', initProduct, { once: true });
    } else {
      initProduct();
    }
  }
})();
```

- [ ] **Step 4: Run the core test and verify GREEN**

Run: `node --test promo-site/tests/product-core.test.mjs`

Expected: 4 passed, 0 failed.

---

### Task 4: Implement the Near-Black Product Visual System

**Files:**
- Modify: `promo-site/assets/css/base.css`
- Create: `promo-site/assets/css/product.css`
- Modify: `promo-site/assets/css/responsive.css`
- Create: `promo-site/tests/product-style.test.mjs`

**Interfaces:**
- Consumes: static HTML contracts from Task 2.
- Produces: responsive product layout, gallery tabs, signal diagram, platform cards, FAQ, footer, reduced-motion behavior.

- [ ] **Step 1: Write the failing style contract test**

```js
// promo-site/tests/product-style.test.mjs
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';

const base = await readFile(new URL('../assets/css/base.css', import.meta.url), 'utf8');
const product = await readFile(new URL('../assets/css/product.css', import.meta.url), 'utf8');
const responsive = await readFile(new URL('../assets/css/responsive.css', import.meta.url), 'utf8');

test('defines the approved color tokens', () => {
  assert.match(base, /--site-bg:\s*#08090B/);
  assert.match(base, /--site-accent:\s*#D4FF3F/);
});

test('styles the product gallery and signal diagram', () => {
  assert.match(product, /\.product-gallery/);
  assert.match(product, /\.gallery-tabs/);
  assert.match(product, /\.signal-diagram/);
});

test('includes mobile and reduced-motion rules', () => {
  assert.match(responsive, /max-width:\s*720px/);
  assert.match(responsive, /prefers-reduced-motion:\s*reduce/);
});
```

- [ ] **Step 2: Run the test and verify RED**

Run: `node --test promo-site/tests/product-style.test.mjs`

Expected: FAIL because `product.css` does not exist and the old CSS does not contain the new contracts.

- [ ] **Step 3: Replace `base.css` with the site foundation**

```css
@layer reset, tokens, base, components, utilities;

@layer reset {
  *, *::before, *::after { box-sizing: border-box; }
  html { scroll-behavior: smooth; }
  body { margin: 0; }
  img, svg { display: block; max-width: 100%; }
  button, input, textarea, select { font: inherit; }
  a { color: inherit; text-decoration: none; }
}

@layer tokens {
  :root {
    --site-bg: #08090B;
    --site-surface: #12151A;
    --site-surface-2: #171B21;
    --site-fg: #F6F4EE;
    --site-muted: rgba(246, 244, 238, .64);
    --site-border: rgba(246, 244, 238, .14);
    --site-accent: #D4FF3F;
    --site-on-accent: #08090B;
    --content-max: 1200px;
    --header-height: 72px;
    --radius-sm: 10px;
    --radius-md: 16px;
    --radius-lg: 24px;
    --font-sans: "Aura Sans", "Noto Sans SC", "Microsoft YaHei", sans-serif;
    --font-latin: "Inter", var(--font-sans);
    --font-wordmark: "Aura Serif", Georgia, serif;
  }
}

@layer base {
  body {
    background: var(--site-bg);
    color: var(--site-fg);
    font-family: var(--font-sans);
    font-size: 16px;
    line-height: 1.65;
    -webkit-font-smoothing: antialiased;
  }
  ::selection { background: var(--site-accent); color: var(--site-on-accent); }
  :focus-visible { outline: 2px solid var(--site-accent); outline-offset: 4px; }
  h1, h2, h3, p { margin-top: 0; }
  h1, h2, h3 { line-height: 1.15; letter-spacing: -.025em; }
  h2 { font-size: clamp(2rem, 4vw, 3.6rem); }
  h3 { font-size: clamp(1.15rem, 2vw, 1.5rem); }
  .visually-hidden {
    position: absolute; width: 1px; height: 1px; padding: 0; margin: -1px;
    overflow: hidden; clip: rect(0, 0, 0, 0); white-space: nowrap; border: 0;
  }
  .skip-link {
    position: fixed; top: 12px; left: 12px; z-index: 100;
    padding: 10px 16px; background: var(--site-accent); color: var(--site-on-accent);
    transform: translateY(-160%);
  }
  .skip-link:focus { transform: translateY(0); }
}

@layer components {
  .section-shell { width: min(var(--content-max), calc(100% - 48px)); margin-inline: auto; }
  .eyebrow {
    margin-bottom: 18px; color: var(--site-accent); font: 600 .75rem/1.2 var(--font-latin);
    letter-spacing: .12em; text-transform: uppercase;
  }
  .section-heading { max-width: 760px; margin-bottom: 56px; }
  .section-heading p:last-child { color: var(--site-muted); font-size: 1.0625rem; }
  .button {
    display: inline-flex; align-items: center; justify-content: center; gap: 10px;
    min-height: 48px; padding: 0 22px; border: 1px solid var(--site-border);
    border-radius: 999px; font-weight: 600; transition: background .2s, border-color .2s, transform .2s;
  }
  .button:hover { transform: translateY(-1px); }
  .button-primary { background: var(--site-accent); border-color: var(--site-accent); color: var(--site-on-accent); }
  .button-primary:hover { background: #e1ff7a; }
  .button-secondary { background: transparent; color: var(--site-fg); }
  .button-secondary:hover { background: var(--site-surface); border-color: rgba(246,244,238,.28); }
}

@layer utilities {
  [hidden] { display: none !important; }
}
```

- [ ] **Step 4: Create `product.css`**

```css
@layer components {
  .site-header {
    position: sticky; top: 0; z-index: 50; height: var(--header-height);
    border-bottom: 1px solid transparent; transition: background .2s, border-color .2s;
  }
  .site-header.is-scrolled {
    background: rgba(8, 9, 11, .88); border-bottom-color: var(--site-border);
    backdrop-filter: blur(18px);
  }
  .header-inner {
    width: min(var(--content-max), calc(100% - 48px)); height: 100%; margin-inline: auto;
    display: flex; align-items: center; gap: 36px;
  }
  .brand { display: inline-flex; align-items: center; gap: 10px; }
  .brand-mark { width: 30px; height: 30px; color: var(--site-accent); }
  .wordmark { font: 700 1.35rem/1 var(--font-wordmark); letter-spacing: -.03em; }
  .primary-nav { display: flex; align-items: center; gap: 28px; margin-left: auto; }
  .primary-nav a { color: var(--site-muted); font-size: .9375rem; }
  .primary-nav a:hover, .primary-nav a[aria-current="page"] { color: var(--site-fg); }
  .header-github {
    padding: 9px 16px; border: 1px solid var(--site-border); border-radius: 999px;
    font: 600 .875rem/1 var(--font-latin);
  }
  .header-github:hover { border-color: var(--site-accent); }
  .menu-toggle { display: none; }

  .hero { display: grid; grid-template-columns: .9fr 1.1fr; gap: 72px; align-items: center; padding-block: 96px 80px; }
  .hero h1 { margin-bottom: 24px; font-size: clamp(3.4rem, 6.4vw, 6.6rem); letter-spacing: -.06em; }
  .hero-subtitle { max-width: 540px; color: var(--site-muted); font-size: 1.125rem; }
  .hero-actions { display: flex; flex-wrap: wrap; gap: 12px; margin-top: 32px; }
  .hero-status { margin-top: 22px; color: var(--site-muted); font: 500 .8125rem/1.4 var(--font-latin); }

  .product-gallery { min-width: 0; }
  .gallery-tabs { display: flex; gap: 6px; margin-bottom: 14px; }
  .gallery-tabs button {
    padding: 8px 14px; border: 1px solid transparent; border-radius: 999px;
    background: transparent; color: var(--site-muted); cursor: pointer;
  }
  .gallery-tabs button[aria-selected="true"] { color: var(--site-fg); border-color: var(--site-border); background: var(--site-surface); }
  .gallery-frame {
    overflow: hidden; border: 1px solid var(--site-border); border-radius: var(--radius-md);
    background: var(--site-surface); box-shadow: 0 30px 80px rgba(0,0,0,.35);
  }
  .gallery-frame figure { margin: 0; aspect-ratio: 16 / 10; }
  .gallery-frame img { width: 100%; height: 100%; object-fit: cover; }

  .capabilities, .platforms, .signal-section, .opensource, .faq, .changelog { padding-block: 104px; border-top: 1px solid var(--site-border); }
  .capability-grid { display: grid; grid-template-columns: repeat(3, 1fr); gap: 1px; background: var(--site-border); border: 1px solid var(--site-border); border-radius: var(--radius-md); overflow: hidden; }
  .capability { min-height: 230px; padding: 32px; background: var(--site-bg); }
  .capability-index { color: var(--site-accent); font: 600 .75rem/1 var(--font-latin); }
  .capability h3 { margin: 36px 0 12px; }
  .capability p { margin-bottom: 0; color: var(--site-muted); }

  .signal-diagram { padding: 42px 24px; border: 1px solid var(--site-border); border-radius: var(--radius-md); background: var(--site-surface); }
  .signal-path { fill: none; stroke: url(#signal-line); stroke-width: 2; vector-effect: non-scaling-stroke; }
  .signal-nodes circle { fill: var(--site-surface); stroke: var(--site-accent); stroke-width: 2; vector-effect: non-scaling-stroke; }
  .signal-nodes text { fill: var(--site-muted); font: 500 .875rem/1 var(--font-sans); }
  .signal-nodes g:hover circle { fill: var(--site-accent); }
  .signal-nodes g:hover text { fill: var(--site-fg); }

  .platform-grid { display: grid; grid-template-columns: repeat(3, 1fr); gap: 18px; }
  .platform-card { padding: 30px; border: 1px solid var(--site-border); border-radius: var(--radius-md); background: var(--site-surface); }
  .platform-label { margin-bottom: 28px; color: var(--site-accent); font: 600 .75rem/1 var(--font-latin); letter-spacing: .1em; text-transform: uppercase; }
  .platform-card p:not(.platform-label) { color: var(--site-muted); }
  .status { display: inline-flex; margin-top: 18px; padding: 5px 10px; border: 1px solid var(--site-border); border-radius: 999px; color: var(--site-fg); font-size: .8125rem; }

  .download { padding-block: 72px; }
  .download-panel {
    display: flex; align-items: center; justify-content: space-between; gap: 32px;
    padding: 48px; border: 1px solid var(--site-border); border-radius: var(--radius-lg);
    background: linear-gradient(135deg, var(--site-surface), var(--site-bg));
  }
  .download-panel h2 { margin-bottom: 12px; }
  .download-panel p:last-child { margin-bottom: 0; color: var(--site-muted); }

  .link-grid { display: grid; grid-template-columns: repeat(3, 1fr); gap: 14px; }
  .link-card { display: flex; justify-content: space-between; padding: 22px 24px; border: 1px solid var(--site-border); border-radius: var(--radius-sm); }
  .link-card:hover { border-color: var(--site-accent); }

  .faq-list { border-top: 1px solid var(--site-border); }
  .faq-list details { border-bottom: 1px solid var(--site-border); }
  .faq-list summary { padding: 22px 0; cursor: pointer; font-weight: 600; }
  .faq-list details p { max-width: 760px; padding-bottom: 22px; color: var(--site-muted); }

  .changelog-list { margin: 0; padding: 0; list-style: none; border-top: 1px solid var(--site-border); }
  .changelog-list li { display: grid; grid-template-columns: 150px 1fr; gap: 24px; padding: 28px 0; border-bottom: 1px solid var(--site-border); }
  .changelog-list time { color: var(--site-accent); font: 500 .875rem/1.6 var(--font-latin); }
  .changelog-list h3 { margin-bottom: 8px; }
  .changelog-list p { margin-bottom: 0; color: var(--site-muted); }

  .site-footer { border-top: 1px solid var(--site-border); }
  .footer-inner {
    width: min(var(--content-max), calc(100% - 48px)); margin-inline: auto; padding-block: 36px;
    display: flex; align-items: center; gap: 28px; color: var(--site-muted); font-size: .875rem;
  }
  .footer-inner nav { display: flex; gap: 22px; margin-left: auto; }
  .footer-inner a:hover { color: var(--site-fg); }

  .has-reveal .reveal { opacity: 0; transform: translateY(18px); transition: opacity .55s ease, transform .55s ease; }
  .has-reveal .reveal.is-visible { opacity: 1; transform: none; }
}

@layer utilities {
  @media (prefers-reduced-motion: reduce) {
    html { scroll-behavior: auto; }
    *, *::before, *::after { animation-duration: .01ms !important; animation-iteration-count: 1 !important; transition-duration: .01ms !important; }
    .has-reveal .reveal { opacity: 1; transform: none; }
    .signal-dot { display: none; }
  }
}
```

- [ ] **Step 5: Replace `responsive.css`**

```css
@layer components {
  @media (max-width: 1024px) {
    .hero { grid-template-columns: 1fr; gap: 48px; padding-top: 72px; }
    .capability-grid { grid-template-columns: repeat(2, 1fr); }
    .platform-grid { grid-template-columns: 1fr; }
    .link-grid { grid-template-columns: 1fr; }
  }

  @media (max-width: 720px) {
    :root { --header-height: 64px; }
    .section-shell, .header-inner, .footer-inner { width: min(100% - 32px, var(--content-max)); }
    .header-inner { gap: 16px; }
    .header-github { margin-left: auto; }
    .js .menu-toggle {
      display: inline-flex; flex-direction: column; justify-content: center; gap: 5px;
      width: 44px; height: 44px; padding: 0; border: 1px solid var(--site-border);
      border-radius: 50%; background: transparent; color: var(--site-fg);
    }
    .menu-toggle span:not(.visually-hidden) { width: 16px; height: 1px; background: currentColor; }
    .js .primary-nav {
      position: fixed; inset: var(--header-height) 0 auto; display: none; flex-direction: column;
      align-items: stretch; gap: 0; margin: 0; padding: 12px 16px 20px;
      background: rgba(8,9,11,.97); border-bottom: 1px solid var(--site-border);
    }
    .js .primary-nav.is-open { display: flex; }
    .primary-nav a { padding: 14px 8px; }
    .hero { padding-block: 56px 48px; }
    .hero h1 { font-size: clamp(3rem, 15vw, 4.6rem); }
    .hero-actions { flex-direction: column; align-items: stretch; }
    .gallery-tabs { overflow-x: auto; padding-bottom: 4px; }
    .gallery-tabs button { flex: 0 0 auto; }
    .capabilities, .platforms, .signal-section, .opensource, .faq, .changelog { padding-block: 72px; }
    .capability-grid { grid-template-columns: 1fr; }
    .capability { min-height: 0; }
    .signal-diagram { overflow-x: auto; padding: 24px 12px; }
    .signal-diagram svg { min-width: 760px; }
    .download { padding-block: 48px; }
    .download-panel { flex-direction: column; align-items: flex-start; padding: 30px; }
    .changelog-list li { grid-template-columns: 1fr; gap: 8px; }
    .footer-inner { flex-wrap: wrap; gap: 16px; }
    .footer-inner nav { width: 100%; margin-left: 0; }
  }
}
```

- [ ] **Step 6: Run the style test and verify GREEN**

Run: `node --test promo-site/tests/product-style.test.mjs`

Expected: 3 passed, 0 failed.

---

### Task 5: Remove Obsolete Chapter/3D Assets and Update the Design Contract

**Files:**
- Delete: `promo-site/assets/js/app.mjs`
- Delete: `promo-site/assets/js/chapters.mjs`
- Delete: `promo-site/assets/js/renderer.mjs`
- Delete: `promo-site/assets/js/signal-chain.mjs`
- Delete: `promo-site/assets/css/scene.css`
- Delete: `promo-site/assets/css/chapters.css`
- Delete: `promo-site/assets/vendor/three/`
- Delete: `promo-site/tests/app-browser.mjs`
- Delete: `promo-site/tests/chapters.test.mjs`
- Delete: `promo-site/tests/renderer.test.mjs`
- Delete: `promo-site/tests/signal-chain.test.mjs`
- Modify: `promo-site/DESIGN.md`
- Modify: `promo-site/tests/product-content.test.mjs`

**Interfaces:**
- Consumes: passing Tasks 1–4.
- Produces: a site tree with only the product website runtime and tests.

- [ ] **Step 1: Add the failing obsolete-file test**

```js
test('obsolete chapter and 3D runtime files are removed', async () => {
  for (const path of [
    '../assets/js/app.mjs',
    '../assets/js/chapters.mjs',
    '../assets/js/renderer.mjs',
    '../assets/js/signal-chain.mjs',
    '../assets/css/scene.css',
    '../assets/css/chapters.css',
  ]) {
    await assert.rejects(readFile(new URL(path, import.meta.url)), { code: 'ENOENT' });
  }
});
```

- [ ] **Step 2: Run the test and verify RED**

Run: `node --test promo-site/tests/product-content.test.mjs`

Expected: FAIL because obsolete files still exist.

- [ ] **Step 3: Delete the listed obsolete files**

Remove only the exact files and `promo-site/assets/vendor/three/` directory listed above. Do not touch files outside `promo-site/`.

- [ ] **Step 4: Replace `promo-site/DESIGN.md`**

The replacement document must state:

```markdown
# AuraDSP Product Website Design

Zero-build static product website for GitHub Pages-compatible hosting.

## Structure

- Static semantic HTML contains all product copy and navigation.
- `assets/js/product.js` is a classic deferred script with no imports.
- Real product screenshots are local WebP assets under `assets/images/`.
- Secondary motion is limited to scroll reveal, gallery transitions, and an SVG signal dot.
- No chapters, narration, hotspots, timeline, Three.js, or 3D renderer remain.

## Visual System

- Background `#08090B`, surface `#12151A`, foreground `#F6F4EE`.
- Acid green `#D4FF3F` is reserved for actions, links, and state.
- Desktop 12-column intent with a 1200px content maximum.
- Mobile single-column layout below 720px.

## Engineering

- Direct `file://` opening must remain readable and interactive.
- All runtime requests stay on the local origin or local filesystem.
- `prefers-reduced-motion` disables reveal motion and pauses the SVG signal.
- Download links point to GitHub Releases and do not claim unpublished installers.
```

- [ ] **Step 5: Verify the self-hosted font subset covers every visible character**

```python
# tmp/check_product_font_coverage.py
from pathlib import Path
from fontTools.ttLib import TTFont
import re

ROOT = Path(__file__).resolve().parents[1]
SITE = ROOT / "promo-site"
html = (SITE / "index.html").read_text(encoding="utf-8")
html = re.sub(r"<script\b[\s\S]*?</script>|<style\b[\s\S]*?</style>", "", html)
text = re.sub(r"<[^>]+>", "", html)
required = {ord(char) for char in text if not char.isspace()}

for weight in (400, 500, 700):
    path = SITE / "assets" / "fonts" / f"aura-sans-{weight}.woff2"
    font = TTFont(path)
    cmap = font.getBestCmap() or {}
    missing = sorted(required - set(cmap))
    print(f"{weight}: {len(missing)} missing")
    if missing:
        print(" ".join(f"U+{code:04X}" for code in missing))
        raise SystemExit(1)
```

Run: `python tmp/check_product_font_coverage.py`

Expected: `0 missing` for 400, 500, and 700. If the check fails, regenerate the Aura Sans subsets from the same compatible Noto Sans SC source used for the existing files; do not use the AGPL reference tree under `source/fxsound-app`. Delete the temporary script after the check passes.

- [ ] **Step 6: Run all unit tests and verify GREEN**

Run: `node --test promo-site/tests/*.test.mjs`

Expected: all tests pass.

---

### Task 6: Browser Acceptance and Final Verification

**Files:**
- Create: `promo-site/tests/product-browser.mjs`
- Modify: only files required to fix failures found by this task.

**Interfaces:**
- Consumes: complete static site from Tasks 1–5.
- Produces: browser evidence for HTTP and direct `file://` viewing, desktop/mobile layout, keyboard interaction, reduced motion, local-only requests, and runtime errors.

- [ ] **Step 1: Create the browser harness**

Reuse the existing Edge/CDP harness pattern, but set `root` to `promo-site`, use port 9334, and include these exact checks:

```js
const checks = [
  'HTTP homepage renders all required sections',
  'file protocol renders all required sections',
  'classic product script runs without module CORS errors',
  'gallery tabs switch screenshots by click',
  'gallery tabs support ArrowRight and ArrowLeft',
  'mobile menu opens and closes',
  'reduced motion keeps all reveal content visible',
  'signal animation is paused when document is hidden',
  'all runtime requests stay local',
  'no browser runtime or network errors',
  '1440x900 has no horizontal overflow',
  '390x844 has no horizontal overflow',
  '320x568 has no horizontal overflow',
];
```

The harness must launch Edge with:

```js
const edge = 'C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe';
const args = [
  '--headless=new',
  '--no-first-run',
  '--no-default-browser-check',
  '--disable-extensions',
  '--disable-background-networking',
  '--disable-component-update',
  '--disable-default-apps',
  '--no-pings',
  '--use-gl=angle',
  '--use-angle=swiftshader',
  '--enable-unsafe-swiftshader',
  `--user-data-dir=${profile}`,
  '--remote-debugging-port=9334',
  'about:blank',
];
```

- [ ] **Step 2: Run the browser test and fix real failures**

Run: `node promo-site/tests/product-browser.mjs`

Expected: 13 passed, 0 failed. If a check fails, fix the site or test synchronization root cause; do not skip the check.

- [ ] **Step 3: Verify direct `file://` behavior explicitly**

Navigate to:

```text
file:///D:/temp_desktop/Proj/JamesDSP/promo-site/index.html
```

Assert:

```js
assert.equal(await evaluate(`document.querySelectorAll('main section').length >= 6`), true);
assert.equal(await evaluate(`Boolean(window.AuraProduct)`), true);
assert.equal(await evaluate(`document.querySelector('#product-stage')`), null);
```

- [ ] **Step 4: Run final unit tests**

Run: `node --test promo-site/tests/*.test.mjs`

Expected: all tests pass.

- [ ] **Step 5: Run JavaScript syntax check**

Run: `node --check promo-site/assets/js/product.js`

Expected: exit code 0.

- [ ] **Step 6: Run whitespace check**

Run: `git diff --check -- promo-site docs/superpowers/specs/2026-11-30-auradsp-official-site-redesign.md docs/superpowers/plans/2026-11-30-auradsp-official-site-redesign.md`

Expected: no whitespace errors; repository CRLF normalization warnings are acceptable.

- [ ] **Step 7: Report evidence without committing**

Record the exact test counts, browser check counts, direct `file://` result, and any unverified hardware/browser limitations. Do not run `git commit`, `git push`, or a publication command.
