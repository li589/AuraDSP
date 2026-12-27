/* ==========================================
   AuraDSP 产品官网 - 新交互层
   ========================================== */

import * as THREE from '../vendor/three/three.module.min.js';
import { DOC_EXTRA } from './docs-extra.js';

// ==========================================
// Three.js 3D 背景
// ==========================================

function initHeroCanvas() {
  const canvas = document.getElementById('hero-canvas');
  if (!canvas) return null;

  const container = document.getElementById('hero-canvas-container');
  const width = container.clientWidth;
  const height = container.clientHeight;

  const renderer = new THREE.WebGLRenderer({ canvas, alpha: true, antialias: true });
  renderer.setPixelRatio(Math.min(window.devicePixelRatio, 2));
  renderer.setSize(width, height);

  const scene = new THREE.Scene();
  const camera = new THREE.PerspectiveCamera(50, width / height, 0.1, 100);
  camera.position.set(0, 2, 8);
  camera.lookAt(0, 0, 0);

  // 灯光
  const ambient = new THREE.AmbientLight(0xffffff, 0.6);
  scene.add(ambient);
  const directional = new THREE.DirectionalLight(0xffffff, 0.8);
  directional.position.set(5, 10, 7);
  scene.add(directional);

  // 创建程序化信号链几何
  const modules = [];
  const moduleGroup = new THREE.Group();
  scene.add(moduleGroup);

  const moduleGeometry = new THREE.BoxGeometry(0.8, 0.4, 0.2);
  const moduleMaterial = new THREE.MeshStandardMaterial({
    color: 0x12151a,
    roughness: 0.4,
    metalness: 0.6,
  });

  const accentMaterial = new THREE.MeshStandardMaterial({
    color: 0xd4ff3f,
    roughness: 0.3,
    metalness: 0.2,
    emissive: 0xd4ff3f,
    emissiveIntensity: 0.15,
  });

  const moduleNames = [
    'Input', 'Capture', 'Preamp', 'Rack', 'Processing', 'Plugins', 'Output', 'Engine'
  ];

  for (let i = 0; i < 8; i++) {
    const mesh = new THREE.Mesh(moduleGeometry, moduleMaterial.clone());
    mesh.position.x = (i - 3.5) * 1.2;
    mesh.position.y = 0;
    
    // 顶部 LED
    const ledGeom = new THREE.SphereGeometry(0.04, 8, 8);
    const led = new THREE.Mesh(ledGeom, accentMaterial);
    led.position.y = 0.22;
    mesh.add(led);
    
    moduleGroup.add(mesh);
    modules.push(mesh);
  }

  // 连接线
  const lineMaterial = new THREE.LineBasicMaterial({ color: 0xd4ff3f, transparent: true, opacity: 0.4 });
  const lineGeometry = new THREE.BufferGeometry();
  const linePoints = [];
  for (let i = 0; i < modules.length - 1; i++) {
    const start = modules[i].position.clone();
    start.x += 0.4;
    const end = modules[i + 1].position.clone();
    end.x -= 0.4;
    linePoints.push(start.x, start.y + 0.05, start.z);
    linePoints.push(end.x, end.y + 0.05, end.z);
  }
  lineGeometry.setAttribute('position', new THREE.Float32BufferAttribute(linePoints, 3));
  const lines = new THREE.LineSegments(lineGeometry, lineMaterial);
  moduleGroup.add(lines);

  // 信号点动画
  const dotMaterial = new THREE.MeshBasicMaterial({ color: 0xd4ff3f });
  const dotGeom = new THREE.SphereGeometry(0.06, 12, 12);
  const dot = new THREE.Mesh(dotGeom, dotMaterial);
  scene.add(dot);

  // 粒子背景
  const particlesGeometry = new THREE.BufferGeometry();
  const particlesCount = 300;
  const posArray = new Float32Array(particlesCount * 3);
  for (let i = 0; i < particlesCount * 3; i++) {
    posArray[i] = (Math.random() - 0.5) * 20;
  }
  particlesGeometry.setAttribute('position', new THREE.BufferAttribute(posArray, 3));
  const particlesMaterial = new THREE.PointsMaterial({
    size: 0.02,
    color: 0xd4ff3f,
    transparent: true,
    opacity: 0.4,
  });
  const particles = new THREE.Points(particlesGeometry, particlesMaterial);
  scene.add(particles);

  // 动画状态
  let animationTime = 0;
  let mouseX = 0;
  let mouseY = 0;
  let targetRotationY = 0;
  let targetRotationX = 0;

  // 鼠标交互
  canvas.addEventListener('mousemove', (e) => {
    const rect = canvas.getBoundingClientRect();
    mouseX = ((e.clientX - rect.left) / rect.width) * 2 - 1;
    mouseY = -((e.clientY - rect.top) / rect.height) * 2 + 1;
    targetRotationY = mouseX * 0.3;
    targetRotationX = mouseY * 0.15;
  });

  // 触摸交互
  canvas.addEventListener('touchmove', (e) => {
    if (e.touches.length > 0) {
      const rect = canvas.getBoundingClientRect();
      mouseX = ((e.touches[0].clientX - rect.left) / rect.width) * 2 - 1;
      mouseY = -((e.touches[0].clientY - rect.top) / rect.height) * 2 + 1;
      targetRotationY = mouseX * 0.3;
      targetRotationX = mouseY * 0.15;
    }
  }, { passive: true });

  function animate() {
    requestAnimationFrame(animate);

    animationTime += 0.01;

    // 平滑旋转
    moduleGroup.rotation.y += (targetRotationY - moduleGroup.rotation.y) * 0.05;
    moduleGroup.rotation.x += (targetRotationX - moduleGroup.rotation.x) * 0.05;

    // 自动缓慢旋转
    if (Math.abs(targetRotationY) < 0.01 && Math.abs(targetRotationX) < 0.01) {
      moduleGroup.rotation.y += 0.002;
    }

    // LED 闪烁
    modules.forEach((module, i) => {
      const led = module.children[0];
      if (led && led.material && led.material.emissiveIntensity !== undefined) {
        led.material.emissiveIntensity = 0.15 + Math.sin(animationTime * 2 + i * 0.5) * 0.1;
      }
    });

    // 信号点动画
    const pathLength = modules.length - 1;
    const segment = Math.floor((animationTime * 0.5) % pathLength);
    const t = (animationTime * 0.5) % 1;
    if (modules[segment] && modules[segment + 1]) {
      dot.position.x = modules[segment].position.x + (modules[segment + 1].position.x - modules[segment].position.x) * t;
      dot.position.y = 0.05;
    }

    // 粒子旋转
    particles.rotation.y += 0.0005;

    renderer.render(scene, camera);
  }

  animate();

  // 响应窗口大小变化
  const resizeObserver = new ResizeObserver(() => {
    const w = container.clientWidth;
    const h = container.clientHeight;
    renderer.setSize(w, h);
    camera.aspect = w / h;
    camera.updateProjectionMatrix();
  });

  resizeObserver.observe(container);

  return { renderer, scene, camera };
}

// ==========================================
// 展示轮播
// ==========================================

function initShowcase() {
  const dots = document.querySelectorAll('[data-showcase-dot]');
  const items = document.querySelectorAll('[data-showcase-item]');

  if (!dots.length || !items.length) return;

  let activeIndex = 0;
  let autoplayTimer = null;
  const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)');
  const AUTOPLAY_DELAY = 5000;

  function selectShowcaseItem(index) {
    activeIndex = index;
    dots.forEach((dot, i) => {
      const isActive = i === index;
      dot.classList.toggle('is-active', isActive);
      dot.setAttribute('aria-current', isActive ? 'true' : 'false');
    });
    items.forEach((item, i) => {
      const isActive = i === index;
      item.hidden = !isActive;
      if (isActive) {
        item.classList.add('is-active');
      } else {
        item.classList.remove('is-active');
      }
    });
  }

  function nextShowcaseItem() {
    const next = (activeIndex + 1) % dots.length;
    selectShowcaseItem(next);
  }

  function prevShowcaseItem() {
    const prev = (activeIndex - 1 + dots.length) % dots.length;
    selectShowcaseItem(prev);
  }

  function startAutoplay() {
    stopAutoplay();
    if (document.hidden) return;
    autoplayTimer = setInterval(nextShowcaseItem, AUTOPLAY_DELAY);
  }

  function stopAutoplay() {
    if (autoplayTimer) {
      clearInterval(autoplayTimer);
      autoplayTimer = null;
    }
  }

  dots.forEach((dot, index) => {
    dot.addEventListener('click', () => {
      selectShowcaseItem(index);
      startAutoplay();
    });
  });

  document.querySelectorAll('[data-showcase-arrow]').forEach((arrow) => {
    arrow.addEventListener('click', () => {
      if (arrow.dataset.showcaseArrow === 'prev') prevShowcaseItem();
      else nextShowcaseItem();
      startAutoplay();
    });
  });

  // 悬停暂停
  const showcaseFrame = document.querySelector('[data-showcase]');
  if (showcaseFrame) {
    showcaseFrame.addEventListener('mouseenter', stopAutoplay);
    showcaseFrame.addEventListener('mouseleave', startAutoplay);
    showcaseFrame.addEventListener('touchstart', stopAutoplay, { passive: true });
    showcaseFrame.addEventListener('touchend', () => {
      setTimeout(startAutoplay, 2000);
    });
  }

  // 初始启动；减少动态模式下由用户决定截图切换时机。
  selectShowcaseItem(0);
  startAutoplay();
  reducedMotion.addEventListener('change', startAutoplay);
  document.addEventListener('visibilitychange', () => {
    if (document.hidden) stopAutoplay();
    else startAutoplay();
  });
}

// ==========================================
// 导航菜单
// ==========================================

function initCardTilt() {
  const cards = document.querySelectorAll('.feature-card, .feature-detail, .doc-category, .download-card');
  const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)');
  const finePointer = window.matchMedia('(hover: hover) and (pointer: fine)');

  if (reducedMotion.matches || !finePointer.matches) return;

  cards.forEach((card) => {
    let bounds = null;
    let frame = 0;

    const reset = () => {
      cancelAnimationFrame(frame);
      card.style.setProperty('--card-rotate-x', '0deg');
      card.style.setProperty('--card-rotate-y', '0deg');
      card.style.setProperty('--card-pointer-x', '50%');
      card.style.setProperty('--card-pointer-y', '0%');
    };

    card.addEventListener('pointerenter', () => {
      bounds = card.getBoundingClientRect();
    });

    card.addEventListener('pointermove', (event) => {
      if (event.pointerType !== 'mouse' || !bounds) return;
      cancelAnimationFrame(frame);
      frame = requestAnimationFrame(() => {
        const x = Math.min(1, Math.max(0, (event.clientX - bounds.left) / bounds.width));
        const y = Math.min(1, Math.max(0, (event.clientY - bounds.top) / bounds.height));
        const rotateY = (x - 0.5) * 5;
        const rotateX = (0.5 - y) * 4;
        card.style.setProperty('--card-rotate-x', `${rotateX.toFixed(2)}deg`);
        card.style.setProperty('--card-rotate-y', `${rotateY.toFixed(2)}deg`);
        card.style.setProperty('--card-pointer-x', `${(x * 100).toFixed(1)}%`);
        card.style.setProperty('--card-pointer-y', `${(y * 100).toFixed(1)}%`);
      });
    });

    card.addEventListener('pointerleave', reset);
    card.addEventListener('pointercancel', reset);
    card.addEventListener('focusout', (event) => {
      if (!card.contains(event.relatedTarget)) reset();
    });
    card.addEventListener('pointerdown', () => {
      bounds = card.getBoundingClientRect();
    });
  });
}

function initNavigation() {
  const header = document.querySelector('[data-header]');
  const nav = document.querySelector('[data-nav]');
  const menuToggle = document.querySelector('[data-menu-toggle]');
  const navLinks = document.querySelectorAll('.primary-nav a');

  function setMenu(open) {
    if (!nav || !menuToggle) return;
    nav.classList.toggle('is-open', open);
    menuToggle.setAttribute('aria-expanded', String(open));
    const label = menuToggle.querySelector('.visually-hidden');
    if (label) {
      const locale = document.documentElement.lang;
      const labels = locale === 'en'
        ? ['Open navigation menu', 'Close navigation menu']
        : locale === 'ja'
          ? ['ナビゲーションを開く', 'ナビゲーションを閉じる']
          : ['打开导航菜单', '关闭导航菜单'];
      label.textContent = labels[Number(open)];
    }
  }

  if (menuToggle && nav) {
    menuToggle.addEventListener('click', () => {
      const isOpen = menuToggle.getAttribute('aria-expanded') !== 'true';
      setMenu(isOpen);
    });

    nav.addEventListener('click', (event) => {
      if (event.target.closest('a')) {
        setMenu(false);
      }
    });

    document.addEventListener('click', (event) => {
      if (!menuToggle.contains(event.target) && !nav.contains(event.target)) {
        setMenu(false);
      }
    });

    document.addEventListener('keydown', (event) => {
      if (event.key === 'Escape') {
        setMenu(false);
      }
    });

    window.addEventListener('resize', () => {
      if (window.innerWidth > 1200) setMenu(false);
    });
  }

  // 滚动时更新当前导航项
  function updateActiveNav() {
    const sections = document.querySelectorAll('main section[id]');
    let currentId = 'home';

    sections.forEach((section) => {
      const rect = section.getBoundingClientRect();
      if (rect.top <= 150 && rect.bottom >= 150) {
        currentId = section.id;
      }
    });

    navLinks.forEach((link) => {
      const href = link.getAttribute('href');
      const isActive = href === `#${currentId}`;
      if (isActive) link.setAttribute('aria-current', 'page');
      else link.removeAttribute('aria-current');
    });
  }

  // 头部滚动样式
  function updateHeader() {
    if (!header) return;
    const scrolled = window.scrollY > 50;
    header.classList.toggle('is-scrolled', scrolled);
  }

  window.addEventListener('scroll', updateHeader, { passive: true });
  window.addEventListener('scroll', updateActiveNav, { passive: true });
  updateHeader();
  updateActiveNav();
}

function initBackToTop() {
  const button = document.querySelector('[data-back-to-top]');
  if (!button) return;

  let frame = 0;
  function update() {
    frame = 0;
    const visible = window.scrollY > Math.min(720, window.innerHeight * 0.8);
    button.classList.toggle('is-visible', visible);
    button.tabIndex = visible ? 0 : -1;
    if (!visible && button === document.activeElement) button.blur();
  }
  function schedule() {
    if (!frame) frame = requestAnimationFrame(update);
  }

  button.addEventListener('click', () => {
    const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    window.scrollTo({ top: 0, left: 0, behavior: reducedMotion ? 'auto' : 'smooth' });
  });
  window.addEventListener('scroll', schedule, { passive: true });
  window.addEventListener('resize', schedule, { passive: true });
  update();
}

// ==========================================
// 滚动动画
// ==========================================

function initRevealAnimations() {
  const revealItems = Array.from(document.querySelectorAll('.reveal'));
  const prefersReducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;

  // 首屏内容立即显示
  const heroRevealItems = revealItems.filter(item => {
    const section = item.closest('section');
    return section && section.id === 'home';
  });
  heroRevealItems.forEach((item) => item.classList.add('is-visible'));

  const remainingItems = revealItems.filter(item => !heroRevealItems.includes(item));

  if (prefersReducedMotion) {
    remainingItems.forEach((item) => item.classList.add('is-visible'));
    return;
  }

  if (!('IntersectionObserver' in window)) {
    remainingItems.forEach((item) => item.classList.add('is-visible'));
    return;
  }

  const observer = new IntersectionObserver(
    (entries) => {
      entries.forEach((entry) => {
        if (entry.isIntersecting) {
          entry.target.classList.add('is-visible');
          observer.unobserve(entry.target);
        }
      });
    },
    {
      rootMargin: '0px 0px -60px 0px',
      threshold: 0.1,
    }
  );

  remainingItems.forEach((item, index) => {
    item.style.transitionDelay = `${(index % 4) * 80}ms`;
    observer.observe(item);
  });
}

// ==========================================
// 文档阅读器与站点语言
// ==========================================

export const DOCUMENTS = {
  quickstart: {
    title: ['快速入门指南', 'Quick start', 'クイックスタート'],
    body: [
      '<p>发布后从对应平台的 Release 下载 AuraDSP。Windows 选择安装包或便携版；Linux 选择 deb、AppImage 或 tar.gz；Android 提供 Rootless（普通独占 / Shizuku / 系统全局）与 Root（经典模块 / 增强按应用）双形态（均已可用）。</p><h3>首次启动</h3><ol><li>安装并启动应用，确认音频后端已连接。</li><li>打开主页检查输入、输出设备与当前处理状态。</li><li>在“效果”页启用需要的处理单元，从较低强度开始试听。</li><li>使用“处理链”调整顺序，确认输出没有削波后保存会话。</li></ol><div class="doc-callout">建议先下载资源包，以启用卷积混响、耳机校准数据与脚本示例。</div>',
      '<p>Once released, download AuraDSP from Releases for your platform. Windows offers an installer or portable build; Linux offers deb, AppImage, or tar.gz; Android provides both Rootless (Plain exclusive / Shizuku / System-wide) and Root editions (classic module / per-app enhanced).</p><h3>First launch</h3><ol><li>Install and start the app, then confirm the audio backend is connected.</li><li>Check input, output, and processing status on Home.</li><li>Enable the processors you need and start with conservative settings.</li><li>Adjust order in Processing Chain, check for clipping, then save the session.</li></ol><div class="doc-callout">Download the resource pack to use convolution IRs, headphone calibration data, and script examples.</div>',
      '<p>リリース後、各プラットフォーム向けの AuraDSP を Releases からダウンロードします。Windows はインストーラーまたはポータブル版、Linux は deb・AppImage・tar.gz を選択できます。Android は Rootless（通常独占 / Shizuku / システム全域）と Root（クラシックモジュール / アプリ別拡張）の両形態が利用可能です。</p><h3>初回起動</h3><ol><li>アプリをインストールして起動し、オーディオバックエンドの接続を確認します。</li><li>ホームで入力・出力デバイスと処理状態を確認します。</li><li>「エフェクト」で必要な処理を有効にし、控えめな設定から試聴します。</li><li>「処理チェーン」で順序を調整し、クリッピングがないことを確認してセッションを保存します。</li></ol><div class="doc-callout">コンボリューション IR、ヘッドホン補正データ、スクリプト例を使うにはリソースパックをダウンロードしてください。</div>'
    ]
  },
  interface: {
    title: ['界面导览', 'Interface tour', '画面の見方'],
    body: [
      '<p>主页汇总引擎连接状态、频谱与电平；效果页集中管理 DSP 单元；脚本页用于编辑 EEL2；插件页扫描并管理桌面插件；处理链页查看顺序与节点状态；可视化页提供 MilkDrop 等视觉反馈。</p><h3>常用操作</h3><ul><li>使用页面导航切换工作区，顶部状态区查看引擎状态。</li><li>效果卡片的主开关控制该处理单元是否参与音频链。</li><li>点击参数标签或使用支持的双击手势可恢复默认值。</li><li>处理链中的启用状态、排序与各效果参数共同决定最终声音。</li></ul>',
      '<p>Home summarizes engine status, spectrum, and meters. Effects manages DSP units; Script is the EEL2 editor; Plugins scans and manages desktop plug-ins; Processing Chain shows order and stage status; Visualization provides MilkDrop and other visual feedback.</p><h3>Common controls</h3><ul><li>Use page navigation to switch workspaces and the top status area to check the engine.</li><li>The main switch on an effect card controls whether that processor is active.</li><li>Parameter labels and supported double-click gestures can restore defaults.</li><li>Chain order, enable states, and effect parameters together shape the output.</li></ul>',
      '<p>ホームにはエンジン状態、スペクトラム、メーターを表示します。「エフェクト」は DSP、「スクリプト」は EEL2 エディター、「プラグイン」はデスクトップ用プラグインの管理、「処理チェーン」は順序と各段の状態、「可視化」は MilkDrop などの映像表示です。</p><h3>基本操作</h3><ul><li>ページナビゲーションで作業画面を切り替え、上部のステータスでエンジンを確認します。</li><li>エフェクトカードのメインスイッチで処理の有効・無効を切り替えます。</li><li>パラメーターのラベルや対応するダブルクリック操作で既定値に戻せます。</li><li>チェーンの順序、有効状態、各エフェクトの設定が出力音を決めます。</li></ul>'
    ]
  },
  effects: {
    title: ['效果器详解', 'Effects overview', 'エフェクト概要'],
    body: [
      '<p>AuraDSP 将自研效果与经典处理单元组织在统一处理链中。实际可用节点会随平台和后端能力有所不同。</p><h3>建议的调试顺序</h3><ol><li>先校准输入增益，避免信号过载。</li><li>用门限和滤波处理底噪与无关频段。</li><li>再调整均衡、压缩、激励等音色与动态效果。</li><li>最后添加空间、卷积或限幅处理，并留出峰值余量。</li></ol><div class="doc-callout">一次只改少量参数，并通过旁路对比确认变化确实改善了听感。</div>',
      '<p>AuraDSP places custom and classic processors in one processing chain. Available stages can vary by platform and backend.</p><h3>A practical tuning order</h3><ol><li>Set input gain first and avoid clipping.</li><li>Use gating and filters to address noise and unwanted bands.</li><li>Shape tone and dynamics with EQ, compression, or excitation.</li><li>Add spatial, convolution, or limiting stages last, preserving peak headroom.</li></ol><div class="doc-callout">Change a few parameters at a time and compare with bypass to verify the result.</div>',
      '<p>AuraDSP は独自エフェクトとクラシックな処理を一つのチェーンにまとめます。利用できる段はプラットフォームやバックエンドによって異なります。</p><h3>調整の基本順序</h3><ol><li>まず入力ゲインを調整し、クリッピングを避けます。</li><li>ゲートやフィルターでノイズや不要な帯域を処理します。</li><li>EQ、コンプレッサー、エキサイターで音色とダイナミクスを整えます。</li><li>最後に空間系、コンボリューション、リミッターを加え、ピーク余裕を確保します。</li></ol><div class="doc-callout">一度に少数のパラメーターを変更し、バイパス比較で効果を確認してください。</div>'
    ]
  },
  presets: {
    title: ['预设与会话', 'Presets and sessions', 'プリセットとセッション'],
    body: [
      '<p>预设适合保存一组效果参数；会话用于记录更完整的工作状态。保存前确认当前引擎已连接，插件或资源路径在目标设备可访问。</p><h3>管理建议</h3><ul><li>用设备、耳机或用途命名预设，避免覆盖出厂项目。</li><li>重要调整另存新版本，便于 A/B 对比和回退。</li><li>迁移会话时同时检查插件、IR 与 VDC 文件是否存在。</li></ul>',
      '<p>Presets are useful for effect settings; sessions store a broader working state. Before saving, confirm the engine is connected and plug-in or resource paths are available on the target device.</p><h3>Good practices</h3><ul><li>Name presets by device, headphones, or use case and keep factory items intact.</li><li>Save major changes as a new version for A/B comparison and rollback.</li><li>When moving a session, verify plug-ins, IRs, and VDC files are present.</li></ul>',
      '<p>プリセットはエフェクト設定の保存に、セッションはより広い作業状態の保存に適しています。保存前にエンジン接続と、移行先でプラグインやリソースのパスが利用可能か確認してください。</p><h3>管理のヒント</h3><ul><li>デバイス、ヘッドホン、用途などを名前に含め、初期項目を上書きしないようにします。</li><li>大きな変更は別バージョンとして保存し、A/B 比較や復元に備えます。</li><li>セッション移行時はプラグイン、IR、VDC ファイルも確認します。</li></ul>'
    ]
  },
  plugins: {
    title: ['插件宿主使用', 'Using the plug-in host', 'プラグインホストの使い方'],
    body: [
      '<p>桌面插件宿主支持 VST3、CLAP 与 VST2（Windows 与 Linux），并提供 5 级处理阶段插入点。Windows 上 32 位插件经 plugin_host_x86 位桥加载。</p><h3>加载流程</h3><ol><li>在插件页添加包含插件的扫描目录。</li><li>执行扫描，检查格式、位数与兼容状态。</li><li>选择插件并指定处理阶段；初次加载建议保持旁路。</li><li>打开编辑器确认参数，再解除旁路试听。</li></ol><div class="doc-callout">桌面插件格式不适用于 Android；请使用各平台提供的原生处理单元。</div>',
      '<p>The desktop host supports VST3, CLAP, and VST2 on both Windows and Linux, with five insertion stages. On Windows, 32-bit plug-ins load through the plugin_host_x86 bit bridge.</p><h3>Loading steps</h3><ol><li>Add plug-in folders on the Plugins page.</li><li>Scan and review format, architecture, and compatibility.</li><li>Select a plug-in and stage; keep it bypassed on first load.</li><li>Open its editor, check parameters, then un-bypass to audition.</li></ol><div class="doc-callout">Desktop plug-in formats are not available on Android. Use the native processors provided for each platform.</div>',
      '<p>デスクトップ版ホストは VST3、CLAP、VST2（Windows と Linux）に対応し、5 段の挿入位置を備えます。Windows では 32-bit プラグインを plugin_host_x86 ビットブリッジ経由で読み込みます。</p><h3>読み込み手順</h3><ol><li>「プラグイン」でプラグインフォルダーを追加します。</li><li>スキャンし、形式、アーキテクチャ、互換性を確認します。</li><li>プラグインと処理段を選び、初回はバイパス状態にします。</li><li>エディターでパラメーターを確認してからバイパスを解除します。</li></ol><div class="doc-callout">デスクトップ用プラグイン形式は Android では利用できません。各プラットフォームの標準プロセッサーを使用してください。</div>'
    ]
  },
  routing: {
    title: ['音频路由配置', 'Audio routing', 'オーディオルーティング'],
    body: [
      '<p>先在系统或应用中选择正确的播放设备，再在 AuraDSP 检查对应后端与采样格式。Windows 可按设备选择 WASAPI、ASIO 或项目提供的系统级路径；Linux 经 PulseAudio（PipeWire 兼容）的虚拟声卡 / 内核回环两模式，另有 ALSA 专家直连。</p><h3>无声排查</h3><ul><li>确认应用输出设备与系统当前设备一致。</li><li>检查系统音量、静音状态和 AuraDSP 引擎连接。</li><li>暂时旁路全部效果，排除极端参数或插件导致的静音。</li><li>检查采样率、声道数及设备独占状态。</li></ul>',
      '<p>Select the correct playback device in the OS or app, then verify the matching backend and audio format in AuraDSP. Windows can use WASAPI, ASIO, or the system-level route provided by the build. Linux uses the virtual-sink / kernel-loopback modes over PulseAudio (PipeWire-compatible), plus ALSA expert direct access.</p><h3>Troubleshooting silence</h3><ul><li>Confirm the app output matches the active system device.</li><li>Check system volume, mute state, and engine connection.</li><li>Bypass all effects temporarily to isolate extreme settings or a plug-in.</li><li>Verify sample rate, channel count, and exclusive device access.</li></ul>',
      '<p>OS またはアプリで正しい再生デバイスを選び、AuraDSP で対応するバックエンドと音声形式を確認します。Windows はビルドに応じて WASAPI、ASIO、システム経路を利用できます。Linux は PulseAudio（PipeWire 互換）の仮想シンク / カーネルループバックの 2 モードと、ALSA エキスパート直接接続を利用できます。</p><h3>音が出ない場合</h3><ul><li>アプリの出力先が現在のシステムデバイスと一致するか確認します。</li><li>システム音量、ミュート、エンジン接続を確認します。</li><li>すべてのエフェクトを一時的にバイパスし、極端な設定やプラグインを切り分けます。</li><li>サンプルレート、チャンネル数、デバイスの排他状態を確認します。</li></ul>'
    ]
  },
  'eel2-basics': {
    title: ['EEL2 语法基础', 'EEL2 language basics', 'EEL2 言語の基礎'],
    body: [
      '<p>EEL2 是面向实时音频脚本的表达式语言。脚本由代码段、变量与表达式组成；赋值使用 <code>=</code>，语句以分号结束。建议先从简单增益或混音开始。</p><pre>@init\n  gain = 1;\n\n@sample\n  spl0 *= gain;\n  spl1 *= gain;</pre><p><code>spl0</code> 与 <code>spl1</code> 表示左右声道当前采样。表达式运行于音频线程，避免无界循环和不必要的大量计算。</p>',
      '<p>EEL2 is an expression language for real-time audio scripts. A script combines sections, variables, and expressions. Assign with <code>=</code> and end statements with semicolons. Start with a simple gain or mix.</p><pre>@init\n  gain = 1;\n\n@sample\n  spl0 *= gain;\n  spl1 *= gain;</pre><p><code>spl0</code> and <code>spl1</code> are the current left and right samples. Code runs on the audio thread, so avoid unbounded loops and excessive work.</p>',
      '<p>EEL2 はリアルタイム音声スクリプト向けの式言語です。コードセクション、変数、式で構成され、代入には <code>=</code>、文末にはセミコロンを使います。まずは簡単なゲインやミックスから始めます。</p><pre>@init\n  gain = 1;\n\n@sample\n  spl0 *= gain;\n  spl1 *= gain;</pre><p><code>spl0</code> と <code>spl1</code> は左右チャンネルの現在サンプルです。音声スレッド上で実行されるため、無制限ループや過剰な計算を避けてください。</p>'
    ]
  },
  'eel2-sections': {
    title: ['四段执行区', 'The four execution sections', '4 つの実行セクション'],
    body: [
      '<p><code>@init</code> 在脚本初始化时运行；<code>@slider</code> 在界面参数变化时更新派生值；<code>@block</code> 每个音频块运行一次；<code>@sample</code> 对每个采样执行实时处理。</p><h3>实践建议</h3><ul><li>把常量、滤波器状态初始化放在 @init。</li><li>将昂贵但不必逐采样计算的系数更新放在 @slider 或 @block。</li><li>@sample 只保留必要的轻量运算。</li><li>变量需在不同段之间共享时，明确其初始化与更新时机。</li></ul>',
      '<p><code>@init</code> runs when the script initializes. <code>@slider</code> updates derived values when UI parameters change. <code>@block</code> runs once per audio block. <code>@sample</code> processes each sample in real time.</p><h3>Practical guidance</h3><ul><li>Initialize constants and filter state in @init.</li><li>Move coefficient updates that do not need per-sample work to @slider or @block.</li><li>Keep @sample limited to necessary, lightweight operations.</li><li>Make shared variables’ initialization and update timing explicit.</li></ul>',
      '<p><code>@init</code> はスクリプト初期化時、<code>@slider</code> は UI パラメーター変更時、<code>@block</code> は音声ブロックごと、<code>@sample</code> は各サンプルのリアルタイム処理で実行されます。</p><h3>実装のヒント</h3><ul><li>定数やフィルター状態は @init で初期化します。</li><li>サンプルごとに不要な係数更新は @slider または @block に移します。</li><li>@sample には必要最小限の軽い演算だけを置きます。</li><li>複数セクションで共有する変数の初期化と更新タイミングを明確にします。</li></ul>'
    ]
  },
  'eel2-functions': {
    title: ['内置函数与寄存器', 'Built-ins and registers', '組み込み関数とレジスター'],
    body: [
      '<p>脚本可使用 EEL2/NSEEL 表达式与音频宿主提供的寄存器。常用音频值包括 <code>spl0</code>、<code>spl1</code> 与 <code>srate</code>。可用函数以编辑器内置手册及当前版本运行环境为准。</p><div class="doc-callout">不要假定其他 JSFX 宿主的扩展变量在 AuraDSP 中完全相同；先用短脚本验证。</div>',
      '<p>Scripts use EEL2/NSEEL expressions and registers exposed by the audio host. Common audio values include <code>spl0</code>, <code>spl1</code>, and <code>srate</code>. The built-in manual and current runtime are the reference for available functions.</p><div class="doc-callout">Do not assume extensions from another JSFX host behave identically in AuraDSP. Verify with a small script first.</div>',
      '<p>スクリプトでは EEL2/NSEEL の式と、オーディオホストが公開するレジスターを使用します。代表的な音声値は <code>spl0</code>、<code>spl1</code>、<code>srate</code> です。利用可能な関数は内蔵マニュアルと現在のランタイムを参照してください。</p><div class="doc-callout">他の JSFX ホストの拡張変数が AuraDSP でも同様に動作するとは限りません。小さなスクリプトで確認してください。</div>'
    ]
  },
  'eel2-example': {
    title: ['示例脚本分析', 'Script example', 'スクリプト例'],
    body: [
      '<p>下面的增益示例将 UI 参数或初始化值用于左右声道：</p><pre>@init\n  preamp = 1.5;\n\n@sample\n  spl0 *= preamp;\n  spl1 *= preamp;</pre><p>数值 1.5 约等于 +3.5 dB 的线性增益。实际使用时应提供可调参数，并观察输出峰值，避免过载。</p>',
      '<p>This gain example applies an initialized value to both channels:</p><pre>@init\n  preamp = 1.5;\n\n@sample\n  spl0 *= preamp;\n  spl1 *= preamp;</pre><p>A linear gain of 1.5 is about +3.5 dB. In practice, expose a control and watch output peaks to avoid overload.</p>',
      '<p>次のゲイン例では、初期化した値を左右チャンネルに適用します。</p><pre>@init\n  preamp = 1.5;\n\n@sample\n  spl0 *= preamp;\n  spl1 *= preamp;</pre><p>線形ゲイン 1.5 は約 +3.5 dB です。実際には調整可能なパラメーターを用意し、出力ピークを確認して過負荷を防いでください。</p>'
    ]
  },
  'eel2-debug': {
    title: ['调试与优化', 'Debugging and optimization', 'デバッグと最適化'],
    body: [
      '<p>编辑器会反馈编译错误与对应行号。遇到无声、爆音或负载过高时，先缩小问题脚本，再逐步恢复功能。</p><h3>排查清单</h3><ul><li>确认必需代码段名称与语法正确。</li><li>检查变量是否先初始化、除数是否可能为零。</li><li>在旁路状态与低增益下验证输出。</li><li>避免 @sample 中的无界循环、文件操作或重计算。</li></ul>',
      '<p>The editor reports compilation errors and line numbers. If audio is silent, distorted, or CPU-heavy, reduce the script to a minimal case and add behavior back gradually.</p><h3>Checklist</h3><ul><li>Verify section names and syntax.</li><li>Initialize variables and guard against zero divisors.</li><li>Test with bypass and low gain.</li><li>Avoid unbounded loops, file operations, or heavy work in @sample.</li></ul>',
      '<p>エディターはコンパイルエラーと行番号を表示します。無音、歪み、CPU 負荷が発生した場合は、スクリプトを最小構成にし、機能を少しずつ戻します。</p><h3>確認項目</h3><ul><li>セクション名と構文を確認します。</li><li>変数を初期化し、ゼロ除算を防ぎます。</li><li>バイパス状態と低ゲインでテストします。</li><li>@sample では無制限ループ、ファイル操作、重い処理を避けます。</li></ul>'
    ]
  },
  'eel2-compat': {
    title: ['JSFX 兼容指南', 'JSFX compatibility', 'JSFX 互換性'],
    body: [
      '<p>AuraDSP 的脚本引擎基于 EEL2/NSEEL，常见表达式与音频段结构相似，但并不保证所有 JSFX API、图形界面或宿主专属变量可直接移植。</p><h3>迁移方法</h3><ol><li>先复制核心 DSP 表达式，移除宿主 UI 与文件访问依赖。</li><li>确认使用的寄存器和内置函数在 AuraDSP 手册中存在。</li><li>逐段编译并用已知输入信号验证输出。</li></ol>',
      '<p>AuraDSP uses EEL2/NSEEL. Common expressions and audio sections are similar, but not every JSFX API, UI, or host-specific variable is portable.</p><h3>Porting steps</h3><ol><li>Copy the core DSP expressions first; remove host UI and file-access dependencies.</li><li>Verify registers and built-ins against AuraDSP’s manual.</li><li>Compile incrementally and test output with a known signal.</li></ol>',
      '<p>AuraDSP のスクリプトエンジンは EEL2/NSEEL に基づいています。一般的な式や音声セクションは似ていますが、すべての JSFX API、UI、ホスト固有変数が移植できるわけではありません。</p><h3>移行手順</h3><ol><li>まず DSP の中核式を移し、ホスト UI やファイルアクセス依存を取り除きます。</li><li>レジスターと組み込み関数が AuraDSP のマニュアルにあるか確認します。</li><li>段階的にコンパイルし、既知の信号で出力を検証します。</li></ol>'
    ]
  },
  'signal-chain': {
    title: ['处理链与信号流', 'Processing chain and signal flow', '処理チェーンと信号の流れ'],
    body: [
      '<p>处理链按音频实际经过的顺序组织：输入 → 前级整形 → 音色与空间 → 主输出。每个效果单元都能单独启用或旁路，修改参数会立即作用于当前音频流。</p><h3>桌面端插入结构</h3><p>Windows 与 Linux 桌面版提供 4 槽 × 5 级插入点：Pre-DSP、Pre-Vendor、Post-Vendor、Post-Reverb、Post-Limiter，两平台均支持 VST3、CLAP 与 VST2。新挂载的插件默认旁路，解除旁路后才会进入音频链。</p><h3>排序建议</h3><ol><li>先放输入增益、门限与滤波，清理信号。</li><li>再安排均衡、压缩、激励等音色与动态处理。</li><li>卷积、空间与限幅处理靠后，避免后续级被过载信号驱动。</li><li>用旁路对比确认每一级的贡献，再保存会话。</li></ol><div class="doc-callout">Android 版使用原生处理单元，不提供桌面插件格式。</div>',
      '<p>The chain follows the order audio actually travels: input → pre-shaping → tone and space → master output. Each processor can be enabled or bypassed independently, and parameter changes apply to the live audio stream.</p><h3>Desktop insertion structure</h3><p>The Windows and Linux desktop builds offer four slots across five stages: Pre-DSP, Pre-Vendor, Post-Vendor, Post-Reverb, and Post-Limiter, with VST3, CLAP, and VST2 on both platforms. Newly loaded plug-ins start bypassed and only enter the chain once un-bypassed.</p><h3>Ordering guide</h3><ol><li>Place input gain, gating, and filtering first to clean the signal.</li><li>Follow with EQ, compression, and excitation for tone and dynamics.</li><li>Put convolution, spatial, and limiting stages later to avoid driving them with an overloaded signal.</li><li>Compare with bypass to confirm each stage, then save the session.</li></ol><div class="doc-callout">The Android edition uses native processors and does not provide desktop plug-in formats.</div>',
      '<p>処理チェーンは音声が実際に通る順番に従います：入力 → 前段整形 → 音色と空間 → マスター出力。各プロセッサーは個別に有効・バイパスでき、パラメーター変更は現在の音声ストリームに即時反映されます。</p><h3>デスクトップ版の挿入構造</h3><p>Windows と Linux のデスクトップ版は 5 段（Pre-DSP、Pre-Vendor、Post-Vendor、Post-Reverb、Post-Limiter）に計 4 スロットを提供し、両プラットフォームで VST3、CLAP、VST2 に対応します。新しく読み込んだプラグインは既定でバイパスされ、解除すると音声チェーンに入ります。</p><h3>並べ替えのヒント</h3><ol><li>入力ゲイン、ゲート、フィルターを先に置き、信号を整えます。</li><li>次に EQ、コンプレッサー、エキサイターで音色とダイナミクスを整えます。</li><li>コンボリューション、空間系、リミッターは後段に置き、過負荷信号で駆動しないようにします。</li><li>バイパス比較で各段の効果を確認してからセッションを保存します。</li></ol><div class="doc-callout">Android 版は標準プロセッサーを使用し、デスクトップ用プラグイン形式には対応しません。</div>'
    ]
  },
  visualization: {
    title: ['可视化与 MilkDrop', 'Visualization and MilkDrop', '可視化と MilkDrop'],
    body: [
      '<p>可视化页提供频谱、波形与多声道电平监看，并给出 MilkDrop 风格的音频响应式视觉反馈。具体视觉预设与桥接能力取决于发行构建：部分构建使用原生回退，部分构建提供 projectM 桥接。</p><h3>监看要点</h3><ul><li>用频谱确认处理前后频段变化，避免某一段过度提升。</li><li>用波形与电平发现削波、静音或异常峰值。</li><li>多声道电平可定位声道不平衡与路由错误。</li><li>视觉预设适合快速感受音乐动态，不替代客观电平测量。</li></ul><div class="doc-callout">若某项视觉未出现，请检查当前平台的发行说明中是否启用对应能力。</div>',
      '<p>The visualization page combines spectrum, waveform, and multi-channel meters with MilkDrop-style audio-reactive feedback. Visual presets and bridge support depend on the release build: some builds use a native fallback, while others provide a projectM bridge.</p><h3>What to watch</h3><ul><li>Use the spectrum to compare frequency bands before and after processing and avoid excessive boosts.</li><li>Use the waveform and meters to spot clipping, silence, or abnormal peaks.</li><li>Multi-channel meters reveal imbalance and routing mistakes.</li><li>Visual presets give a quick sense of dynamics but do not replace objective level measurement.</li></ul><div class="doc-callout">If a visual is missing, check whether the current platform release enables that capability.</div>',
      '<p>可視化ページでは、スペクトラム、波形、マルチチャンネルメーターと、MilkDrop 風の音声反応ビジュアルを確認できます。ビジュアルプリセットとブリッジ対応はリリース構成によって異なり、ネイティブフォールバック版と projectM ブリッジ版があります。</p><h3>確認のポイント</h3><ul><li>スペクトラムで処理前後の帯域を比較し、過度なブーストを避けます。</li><li>波形とメーターでクリッピング、無音、異常ピークを見つけます。</li><li>マルチチャンネルメーターは左右不平衡やルーティングミスの発見に役立ちます。</li><li>ビジュアルは動態を直感的に把握する用途で、客観的なレベル測定の代用にはなりません。</li></ul><div class="doc-callout">ビジュアルが表示されない場合は、利用中のプラットフォーム向けリリースでその機能が有効か確認してください。</div>'
    ]
  },
  resources: {
    title: ['资源包与 IR / VDC', 'Resource pack, IR and VDC', 'リソースパックと IR / VDC'],
    body: [
      '<p>资源包包含卷积混响所需的脉冲响应（IR）、耳机空间校正 VDC 数据以及 EEL2 脚本示例。资源采用独立版本线发行，使用前请确认当前项目说明与版本兼容。</p><h3>安装与验证</h3><ol><li>从 Releases 下载资源包并解压到用户可访问的目录。</li><li>在设置中指定资源目录并触发重新扫描。</li><li>在效果器中选择一个 IR 或 VDC 项目，试听并观察电平。</li><li>迁移设备时同时复制资源目录，否则预设中的资源引用会失效。</li></ol><div class="doc-callout">资源加载失败时，先检查路径、文件完整性与当前构建是否支持对应资源类型。</div>',
      '<p>The resource pack contains impulse responses for convolution reverb, headphone correction VDC data, and EEL2 script examples. Resources use a separate version line; check compatibility with the current project notes before use.</p><h3>Install and verify</h3><ol><li>Download the pack from Releases and extract it to an accessible folder.</li><li>Set the resource folder in Settings and trigger a rescan.</li><li>Select an IR or VDC item in an effect, audition it, and watch the meters.</li><li>Copy the resource folder when migrating devices, otherwise preset references will break.</li></ol><div class="doc-callout">If a resource fails to load, check the path, file integrity, and whether your build supports that resource type.</div>',
      '<p>リソースパックにはコンボリューションリバーブ用のインパルスレスポンス（IR）、ヘッドホン補正 VDC データ、EEL2 スクリプト例が含まれます。リソースは独立したバージョン線で配布されるため、利用前に現在のプロジェクト説明との互換性を確認してください。</p><h3>導入と確認</h3><ol><li>Releases からパックをダウンロードし、アクセス可能なフォルダーに展開します。</li><li>設定でリソースフォルダーを指定し、再スキャンを実行します。</li><li>エフェクトで IR または VDC を選び、試聴してメーターを確認します。</li><li>端末を移行する際はリソースフォルダーもコピーしてください。コピーしないとプリセットの参照が切れます。</li></ol><div class="doc-callout">読み込みに失敗した場合は、パス、ファイルの完全性、使用中のビルドがその形式に対応しているかを確認してください。</div>'
    ]
  },
  'windows-requirements': {
    title: ['Windows 系统要求', 'Windows system requirements', 'Windows のシステム要件'],
    body: [
      '<p>Windows 版本面向 Windows 10/11 64 位系统。建议使用支持 WASAPI 的音频设备；使用 ASIO 时请先安装设备厂商提供的驱动。</p><h3>安装前检查</h3><ul><li>确认系统为 64 位 Windows 10 或 11。</li><li>从 GitHub Releases 获取最新安装包或便携版。</li><li>若安装后设备未出现，检查系统隐私设置、音频驱动与输出设备选择。</li></ul>',
      '<p>The Windows build targets 64-bit Windows 10 and 11. A WASAPI-capable audio device is recommended; install the device vendor’s driver before using ASIO.</p><h3>Before installing</h3><ul><li>Confirm you are running 64-bit Windows 10 or 11.</li><li>Get the latest installer or portable build from GitHub Releases.</li><li>If a device is missing, check privacy settings, audio drivers, and the selected output.</li></ul>',
      '<p>Windows 版は 64-bit の Windows 10/11 を対象としています。WASAPI 対応デバイスを推奨します。ASIO を使用する場合は、先に機器メーカーのドライバーをインストールしてください。</p><h3>インストール前の確認</h3><ul><li>64-bit Windows 10 または 11 であることを確認します。</li><li>GitHub Releases から最新のインストーラーまたはポータブル版を取得します。</li><li>デバイスが表示されない場合は、プライバシー設定、ドライバー、出力先を確認します。</li></ul>'
    ]
  },
  'linux-install': {
    title: ['Linux 安装指南', 'Linux installation guide', 'Linux インストールガイド'],
    body: [
      '<p>根据发行版选择 deb、AppImage 或 tar.gz 包。安装后确认桌面会话的音频服务正常，再启动 AuraDSP 并选择对应的音频后端。</p><h3>常见步骤</h3><ol><li>从 Releases 下载与发行版匹配的构建包。</li><li>deb 包使用系统软件安装器安装；AppImage 需赋予可执行权限；tar.gz 解压到用户目录。</li><li>PipeWire 或 PulseAudio 用户确认服务已启动；ALSA 专家模式需正确配置设备权限。</li><li>若设备列表为空，检查用户组、设备权限和音频服务日志。</li></ol>',
      '<p>Choose a deb, AppImage, or tar.gz package for your distribution. Confirm the desktop audio service is running, then start AuraDSP and select the matching backend.</p><h3>Typical steps</h3><ol><li>Download a build for your distribution from Releases.</li><li>Install the deb with the system package installer; grant execute permission to AppImage; or extract tar.gz under your home directory.</li><li>Confirm PipeWire or PulseAudio is running. ALSA expert mode may require correct device permissions.</li><li>If the device list is empty, check group membership, device permissions, and audio service logs.</li></ol>',
      '<p>ディストリビューションに合わせて deb、AppImage、tar.gz を選択します。デスクトップの音声サービスが動作していることを確認してから AuraDSP を起動し、対応するバックエンドを選びます。</p><h3>基本手順</h3><ol><li>Releases からディストリビューションに合うビルドをダウンロードします。</li><li>deb はシステムのパッケージインストーラーで導入し、AppImage は実行権限を付与します。tar.gz はユーザーディレクトリに展開します。</li><li>PipeWire または PulseAudio が起動していることを確認します。ALSA エキスパートモードではデバイス権限の設定が必要な場合があります。</li><li>デバイス一覧が空の場合は、グループ、権限、音声サービスのログを確認します。</li></ol>'
    ]
  },
  'android-install': {
    title: ['Android Root 版安装说明', 'Android Root edition installation', 'Android Root 版のインストール'],
    body: [
      '<p>Android 提供 Rootless 与 Root 两种形态。Rootless 应用为 v0.1.0；Root 经典走模块独立版本线（首版 v0.1.0），Root 增强经 root 守护进程按应用名单 attach、无需刷模块。Rootless 免 Root：普通独占（媒体压零 + 通知/闹钟流输出）、Shizuku 按应用名单、系统全局 DynamicsProcessing；Root 经典经 AIDL effects HAL 接入系统音频，Root 增强按会话直通 / 处理；均支持多声道与多采样率。</p><h3>安装步骤</h3><ol><li>应用最低支持 Android 8.0（minSdk 26）；播放捕获模式需 Android 10+，系统全局 DynamicsProcessing 需 Android 9+。</li><li>Rootless：直接安装 APK，按提示授予录音 / 屏幕捕获权限；歌词同步需在系统设置中授予「通知使用权」。</li><li>Root 经典：在 KernelSU / Magisk 中安装 v0.1.0 模块并重启，再安装或更新控制应用；覆盖安装须先卸载旧模块并重启回原厂状态。Root 增强无需刷模块，在 Root 管理器中授权控制应用后由 App 拉起守护进程。</li><li>首次启动时检查模式探测与音频服务连接；出现问题时查看 Root 管理器日志和项目 Issues。</li></ol><div class="doc-callout">Root 形态会接入系统音频链路。安装模块前请确认设备和系统镜像可恢复。</div>',
      '<p>Android offers both Rootless and Root editions. The Rootless app is v0.1.0; Root classic follows the module version line (v0.1.0 first release), while Root enhanced uses a root daemon to attach selected apps without flashing a module. Rootless works without root: Plain exclusive (media muted + notification/alarm stream), Shizuku per-app capture, and System-wide DynamicsProcessing. Root classic connects through the AIDL effects HAL; Root enhanced attaches selected app sessions. Both support multichannel and multirate.</p><h3>Installation</h3><ol><li>The app supports Android 8.0+ (minSdk 26); playback capture modes require Android 10+, and System-wide DynamicsProcessing requires Android 9+.</li><li>Rootless: install the APK and grant audio capture / screen capture permissions. Lyrics sync requires notification access in system settings.</li><li>Root classic: install the v0.1.0 module in KernelSU / Magisk and reboot, then install or update the control app; to overwrite an older module, uninstall it and reboot back to stock first. Root enhanced needs no module: grant root to the control app and it starts the daemon.</li><li>On first launch, check mode detection and audio service connection. For issues, review Root manager logs and the issue tracker.</li></ol><div class="doc-callout">Root editions integrate with the system audio path. Ensure you can recover the device and system image before installing the module.</div>',
      '<p>Android は Rootless と Root の両形態を提供します。Rootless アプリは v0.1.0、Root クラシックはモジュール独立バージョン線（初版 v0.1.0）、Root 拡張は root デーモン経由でアプリ別に attach し、モジュール不要です。Rootless は Root 不要：通常独占（メディアを 0 にし通知/アラームストリームで出力）、Shizuku によるアプリ別キャプチャ、システム全域 DynamicsProcessing。Root クラシックは AIDL effects HAL 経由、Root 拡張はセッション単位で直通 / 処理します。いずれもマルチチャンネル/マルチレートに対応します。</p><h3>インストール手順</h3><ol><li>アプリは Android 8.0 以降に対応（minSdk 26）。再生キャプチャは Android 10 以降、システム全域 DynamicsProcessing は Android 9 以降が必要です。</li><li>Rootless：APK をインストールし、音声キャプチャ / 画面キャプチャの権限を許可します。歌詞同期にはシステム設定で「通知へのアクセス」が必要です。</li><li>Root クラシック：KernelSU / Magisk で v0.1.0 モジュールを導入して再起動し、制御アプリを導入または更新します。上書き導入の場合は旧モジュールをアンインストールして再起動し、ストック状態に戻してください。Root 拡張はモジュール不要で、Root 管理アプリで制御アプリを許可するとデーモンが起動します。</li><li>初回起動時にモード検出と音声サービス接続を確認します。問題があれば Root 管理アプリのログと Issues を確認してください。</li></ol><div class="doc-callout">Root 形態はシステム音声経路に接続します。モジュール導入前に端末とシステムイメージを復元できることを確認してください。</div>'
    ]
  },
  'capability-matrix': {
    title: ['平台能力与状态', 'Platform capability matrix', 'プラットフォーム対応状況'],
    body: [
      '<p>按形态列出发布状态与开发中状态。桌面端与 Android 走不同音频路径，插件能力与可视化可用性也随之不同。</p><h3>Windows / Linux（即将发布）</h3><ul><li>DSP：24 个效果单元、统一处理链与预设体系。</li><li>插件：4 槽 × 5 级插入；VST3 / CLAP / VST2 双平台，Windows 32 位经位桥。</li><li>可视化：频谱、波形、多声道电平与 MilkDrop 风格反馈；projectM 桥接按发行构建提供。</li><li>资源：IR、VDC 与 EEL2 示例包，独立版本线发行。</li></ul><h3>Android Rootless（已可用）</h3><ul><li>接入：普通独占（媒体压零 + 通知/闹钟流）、Shizuku 按应用名单、系统全局 DynamicsProcessing。</li><li>能力：系统全局模式提供 EQ/低音/压限/限制器近似；本地链共享桌面 24 个处理单元。</li><li>附加：歌词同步与播放检测（需通知使用权）、测试源直通试听。</li></ul><h3>Android Root（经典 + 增强可用）</h3><ul><li>接入：Root 经典 = AIDL effects HAL 全局处理（KernelSU / Magisk 模块 v0.1.0）；Root 增强 = root 守护进程按应用名单 per-session attach。</li><li>能力：支持多声道（2/4/6/8ch）与多采样率，非标准格式以旁通会话 fail-open；参数通道、电平 / 频谱反向上行与会话真值（state/rate/channels）已打通。</li><li>采样率与声道在 Android 由系统会话决定，App 只显示真值、不提供假调节。</li><li>插件与桌面可视化不适用，Android 使用原生处理单元。</li></ul><div class="doc-callout">能力与系统限制以发行说明为准，研究线与开发中项目可能随版本调整。</div>',
      '<p>Capabilities are listed by edition, with release status and in-development status separated. Desktop and Android use different audio paths, so plug-in and visualization availability differ.</p><h3>Windows / Linux (coming soon)</h3><ul><li>DSP: 24 effect units with a unified chain and preset system.</li><li>Plug-ins: four slots across five stages; VST3, CLAP, and VST2 on both platforms, with a Windows-only bit bridge for 32-bit plug-ins.</li><li>Visualization: spectrum, waveform, multi-channel meters, and MilkDrop-style feedback; projectM bridge support depends on the release build.</li><li>Resources: IR, VDC, and EEL2 example packs on a separate version line.</li></ul><h3>Android Rootless (available)</h3><ul><li>Integration: Plain exclusive (media muted + notification/alarm stream), Shizuku per-app capture, and System-wide DynamicsProcessing.</li><li>Capabilities: System-wide mode provides EQ/bass/compressor/limiter approximations; the local chain shares the same 24 processors as desktop.</li><li>Extras: lyrics sync and playback detection (notification access required), direct test monitoring.</li></ul><h3>Android Root (classic + enhanced available)</h3><ul><li>Integration: Root classic = system-wide processing through the AIDL effects HAL (KernelSU / Magisk module v0.1.0); Root enhanced = root daemon attaching selected apps per session.</li><li>Capabilities: multichannel (2/4/6/8ch) and multirate support, with fail-open pass-through for non-standard formats; parameter sync, level/spectrum reverse telemetry, and session truth (state/rate/channels) are connected.</li><li>On Android, sample rate and channel count are decided by the system session; the app shows the true values rather than offering fake controls.</li><li>Desktop plug-ins and visualization do not apply; Android uses native processors.</li></ul><div class="doc-callout">Capabilities and system limits follow release notes; research and in-development items may change between versions.</div>',
      '<p>形態ごとに公開状態と開発中の状態を分けて示します。デスクトップと Android は音声経路が異なるため、プラグインと可視化の対応も変わります。</p><h3>Windows / Linux（近日公開）</h3><ul><li>DSP：24 種のエフェクト、統一チェーンとプリセット体系。</li><li>プラグイン：5 段に計 4 スロット。VST3 / CLAP / VST2 は両プラットフォーム、32-bit は Windows のビットブリッジ経由。</li><li>可視化：スペクトラム、波形、マルチチャンネルメーター、MilkDrop 風フィードバック。projectM ブリッジはリリース構成によります。</li><li>リソース：IR、VDC、EEL2 サンプルを個別バージョン線で配布。</li></ul><h3>Android Rootless（利用可能）</h3><ul><li>接続：通常独占（メディアを 0 にし通知/アラームストリームで出力）、Shizuku によるアプリ別キャプチャ、システム全域 DynamicsProcessing。</li><li>機能：システム全域モードは EQ/低音/コンプ/リミッターの近似を提供。ローカルチェーンはデスクトップと同じ 24 種のプロセッサーを共有します。</li><li>追加：歌詞同期と再生検出（通知アクセスが必要）、テスト音源の直通試聴。</li></ul><h3>Android Root（クラシック + 拡張が利用可能）</h3><ul><li>接続：Root クラシック = AIDL effects HAL によるシステム全体処理（KernelSU / Magisk モジュール v0.1.0）、Root 拡張 = root デーモンによるアプリ別 per-session attach。</li><li>機能：マルチチャンネル（2/4/6/8ch）とマルチレートに対応し、非標準フォーマットはパススルーで fail-open。パラメーター同期、レベル/スペクトラムの逆方向テレメトリー、セッション真値（state/rate/channels）に対応。</li><li>Android ではサンプルレートとチャンネル数はシステムセッションが決定し、アプリは真値を表示するだけで調整できません。</li><li>デスクトップ用プラグインと可視化は対象外で、Android はネイティブ処理を使用。</li></ul><div class="doc-callout">対応状況とシステム制限はリリースノートに従います。研究版と開発中の項目はバージョンにより変わります。</div>'
    ]
  },
  'android-roadmap': {
    title: ['Android 开发进度', 'Android development roadmap', 'Android 開発ロードマップ'],
    body: [
      '<p>Android 路线按 M-A0 至 M-A6 分阶段推进，M-A0 ~ M-A3 已完成。</p><h3>已完成</h3><ul><li>M-A0 基础壳层、M-A2 运行时底座：引擎库、APK、资源解包、SAF 导入、前台服务。</li><li>M-A1 HAL 单核统一：HAL 与 App 内置引擎共用 engine/ 唯一内核与参数通道。</li><li>M-A3 播放捕获：普通独占 / Shizuku / 系统全局三模式，Rootless 免 Root。</li><li>Root 经典 v0.1.0：AIDL effects HAL、参数通道、电平 / 频谱反向上行与 session.state 真值遥测。</li><li>Root 增强 per-app：root 守护进程 + 抽象 socket，按名单 attach 与参数回放，App 冻结期保持处理（真机验收）。</li><li>HAL 多声道 / 多采样率（P1–P3）：2/4/6/8ch 与多采样率的 fail-open 接入、换率旁通重建、App 侧会话真值显示与可视化归零。</li></ul><h3>进行中</h3><ul><li>M-A4 双形态无感切换与产品化（Root 增强 per-app attach 已落地）。</li></ul><h3>规划中</h3><ul><li>M-A5 多 OEM 模块与签名发布（AAB / Play）；M-A6 USB DAC 直通输出。</li></ul><div class="doc-callout">路线随开发推进调整，具体状态以仓库提交与发行说明为准。</div>',
      '<p>The Android roadmap advances in stages from M-A0 to M-A6; M-A0 through M-A3 are complete.</p><h3>Completed</h3><ul><li>M-A0 foundation shell and M-A2 runtime foundation: engine library, APK, resource unpacking, SAF import, and foreground service.</li><li>M-A1 HAL single-core unification: the HAL and in-app engine share the single engine/ core and parameter channel.</li><li>M-A3 playback capture: Plain exclusive / Shizuku / System-wide modes, all Rootless.</li><li>Root classic v0.1.0: AIDL effects HAL, parameter sync, level/spectrum reverse telemetry, and session.state truth telemetry.</li><li>Root enhanced per-app: root daemon + abstract socket with per-app attach and parameter replay, staying active while the app is frozen (device-verified).</li><li>HAL multichannel / multirate (P1–P3): fail-open attach for 2/4/6/8ch and multiple rates, bypass-and-rebuild on rate change, app-side session truth display, and visualization zeroing.</li></ul><h3>In progress</h3><ul><li>M-A4 seamless switching between editions and productization (per-app enhanced attach already landed).</li></ul><h3>Planned</h3><ul><li>M-A5 multi-OEM modules and signed releases (AAB / Play); M-A6 USB DAC pass-through output.</li></ul><div class="doc-callout">The roadmap evolves with development; check repository commits and release notes for current status.</div>',
      '<p>Android ロードマップは M-A0 から M-A6 まで段階的に進み、M-A0 〜 M-A3 は完了しました。</p><h3>完了</h3><ul><li>M-A0 基礎シェルと M-A2 ランタイム基盤：エンジンライブラリ、APK、リソース展開、SAF 取り込み、フォアグラウンドサービス。</li><li>M-A1 HAL 単一コア統合：HAL とアプリ内エンジンが engine/ の単一コアとパラメーターチャネルを共有。</li><li>M-A3 再生キャプチャ：通常独占 / Shizuku / システム全域の 3 モード、Rootless で Root 不要。</li><li>Root クラシック v0.1.0：AIDL effects HAL、パラメーター同期、レベル / スペクトラムの逆方向テレメトリー、session.state 真値テレメトリー。</li><li>Root 拡張 per-app：root デーモン + 抽象ソケットでアプリ別 attach とパラメーター復元、アプリ凍結中も処理を維持（実機検証済み）。</li><li>HAL マルチチャンネル / マルチレート（P1–P3）：2/4/6/8ch と複数レートの fail-open 接続、レート変更時のバイパス再構築、アプリ側のセッション真値表示と可視化のゼロ化。</li></ul><h3>進行中</h3><ul><li>M-A4 2 形態のシームレス切り替えと製品化（Root 拡張 per-app attach は実装済み）。</li></ul><h3>計画中</h3><ul><li>M-A5 複数 OEM モジュールと署名リリース（AAB / Play）；M-A6 USB DAC パススルー出力。</li></ul><div class="doc-callout">ロードマップは開発に合わせて変化します。最新状況はリポジトリのコミットとリリースノートを確認してください。</div>'
    ]
  }
};

export const FAQ_DOCUMENTS = {
  'faq-platforms': ['支持哪些平台？', 'Which platforms are supported?', '対応プラットフォームは？'],
  'faq-android': ['Android 必须 Root 吗？', 'Does Android require Root?', 'Android には Root が必要ですか？'],
  'faq-plugins': ['如何安装插件？', 'How do I install plug-ins?', 'プラグインをインストールするには？'],
  'faq-eel2': ['EEL2 脚本如何调试？', 'How do I debug an EEL2 script?', 'EEL2 スクリプトをデバッグするには？'],
  'faq-linux': ['Linux 有图形界面吗？', 'Does Linux have a GUI?', 'Linux に GUI はありますか？']
};

export const FAQ_ANSWERS = {
  'faq-platforms': [
    '桌面端支持 Windows 与 Linux。Android 提供 Rootless（普通独占 / Shizuku / 系统全局）与 Root 模块两种形态，均已可用，并接入歌词同步与播放检测。',
    'Desktop builds support Windows and Linux. Android offers both Rootless (Plain exclusive / Shizuku / System-wide) and Root module editions, with lyrics sync and playback detection.',
    'デスクトップ版は Windows と Linux に対応します。Android は Rootless（通常独占 / Shizuku / システム全域）と Root モジュールの両形態が利用可能で、歌詞同期と再生検出にも対応します。'
  ],
  'faq-android': [
    '不必须。Rootless 免 Root 即可使用（普通独占 / Shizuku / 系统全局）；只有 Root 模块版需要 KernelSU 或 Magisk。',
    'No. Rootless works without root (Plain exclusive / Shizuku / System-wide); only the Root module edition requires KernelSU or Magisk.',
    '必須ではありません。Rootless は Root なしで利用できます（通常独占 / Shizuku / システム全域）。Root モジュール版のみ KernelSU または Magisk が必要です。'
  ],
  'faq-plugins': [
    '在插件页面添加扫描目录并启动扫描。识别到插件后选择插入阶段；首次加载建议保持旁路，确认界面和参数正常后再启用。',
    'Add scan folders on the Plugins page and start a scan. Choose an insertion stage for a detected plug-in. Keep it bypassed on first load and enable it after checking its editor and parameters.',
    '「プラグイン」でスキャンフォルダーを追加してスキャンします。検出後に挿入段を選択します。初回はバイパス状態でエディターとパラメーターを確認してから有効にしてください。'
  ],
  'faq-eel2': [
    'EEL2 IDE 会显示编译反馈与错误行号。建议先从最小脚本开始，检查变量初始化和分段名称，并避免 @sample 中的高开销运算。',
    'The EEL2 IDE shows compilation feedback and error line numbers. Start with a minimal script, check variable initialization and section names, and avoid expensive work in @sample.',
    'EEL2 IDE はコンパイル結果とエラー行を表示します。最小スクリプトから始め、変数初期化とセクション名を確認し、@sample で重い処理を避けてください。'
  ],
  'faq-linux': [
    '有。Linux 版本使用 Flutter 图形界面，并支持 PipeWire、PulseAudio 与 ALSA 专家模式等音频接入方式。',
    'Yes. The Linux build has a Flutter GUI and supports audio routes including PipeWire, PulseAudio, and ALSA expert mode.',
    'はい。Linux 版には Flutter GUI があり、PipeWire、PulseAudio、ALSA エキスパートモードなどの音声経路に対応します。'
  ]
};

function initDocLinks() {
  document.querySelectorAll('[data-doc]').forEach((button) => {
    button.addEventListener('click', () => {
      window.location.href = `./docs.html?doc=${encodeURIComponent(button.dataset.doc)}#${encodeURIComponent(button.dataset.doc)}`;
    });
  });
}

function initDocumentReader() {
  if (document.body.dataset.page === 'docs') return;
  const overlay = document.querySelector('[data-doc-overlay]');
  const dialog = document.querySelector('[data-doc-dialog]');
  const title = document.querySelector('[data-doc-title]');
  const content = document.querySelector('[data-doc-content]');
  const closeButton = document.querySelector('[data-doc-close]');
  if (!overlay || !dialog || !title || !content || !closeButton) {
    initDocLinks();
    return;
  }

  let trigger = null;
  let closeTimer = 0;
  const language = () => document.documentElement.lang === 'en' ? 1 : document.documentElement.lang === 'ja' ? 2 : 0;

  function close() {
    if (!overlay.classList.contains('is-open')) return;
    overlay.classList.remove('is-open');
    overlay.setAttribute('aria-hidden', 'true');
    document.body.classList.remove('has-open-doc');
    window.clearTimeout(closeTimer);
    closeTimer = window.setTimeout(() => {
      overlay.hidden = true;
      if (trigger?.isConnected) trigger.focus();
    }, 260);
  }

  function open(key, element) {
    const lang = language();
    trigger = element;
    const doc = DOCUMENTS[key];
    if (doc) {
      title.textContent = doc.title[lang];
      content.innerHTML = doc.body[lang];
    } else if (key === 'faq-all') {
      const keys = Object.keys(FAQ_DOCUMENTS);
      title.textContent = ['常见问题', 'Frequently asked questions', 'よくある質問'][lang];
      content.innerHTML = keys.map((faqKey) => `<h3>${FAQ_DOCUMENTS[faqKey][lang]}</h3><p>${FAQ_ANSWERS[faqKey][lang]}</p>`).join('');
    } else if (FAQ_DOCUMENTS[key]) {
      title.textContent = FAQ_DOCUMENTS[key][lang];
      content.innerHTML = `<p>${FAQ_ANSWERS[key][lang]}</p>`;
    } else {
      return;
    }
    window.clearTimeout(closeTimer);
    overlay.hidden = false;
    overlay.setAttribute('aria-hidden', 'false');
    document.body.classList.add('has-open-doc');
    requestAnimationFrame(() => {
      overlay.classList.add('is-open');
      closeButton.focus();
    });
  }

  document.querySelectorAll('[data-doc]').forEach((button) => {
    button.addEventListener('click', () => {
      window.location.href = `./docs.html?doc=${encodeURIComponent(button.dataset.doc)}#${encodeURIComponent(button.dataset.doc)}`;
    });
  });
  document.addEventListener('site-language-change', () => {
    if (overlay.classList.contains('is-open') && trigger?.dataset.doc) open(trigger.dataset.doc, trigger);
  });
  closeButton.addEventListener('click', close);
  overlay.addEventListener('click', (event) => {
    if (event.target === overlay) close();
  });
  document.addEventListener('keydown', (event) => {
    if (!overlay.classList.contains('is-open')) return;
    if (event.key === 'Escape') {
      event.preventDefault();
      close();
      return;
    }
    if (event.key !== 'Tab') return;
    const focusable = [...dialog.querySelectorAll('button, a[href], input, select, textarea, [tabindex]:not([tabindex="-1"])')].filter((item) => !item.disabled);
    if (!focusable.length) return;
    const first = focusable[0];
    const last = focusable[focusable.length - 1];
    if (event.shiftKey && document.activeElement === first) { event.preventDefault(); last.focus(); }
    else if (!event.shiftKey && document.activeElement === last) { event.preventDefault(); first.focus(); }
  });
}

const DOCS_GROUPS = [
  { label: ['使用手册', 'User guide', 'ユーザーガイド'], items: ['quickstart', 'interface', 'effects', 'presets', 'plugins', 'routing', 'signal-chain'] },
  { label: ['EEL2 开发手册', 'EEL2 development guide', 'EEL2 開発ガイド'], items: ['eel2-basics', 'eel2-sections', 'eel2-functions', 'eel2-example', 'eel2-debug', 'eel2-compat'] },
  { label: ['平台指南', 'Platform guides', 'プラットフォームガイド'], items: ['windows-requirements', 'linux-install', 'android-install', 'android-roadmap', 'capability-matrix'] },
  { label: ['扩展主题', 'Further topics', '関連トピック'], items: ['visualization', 'resources'] },
  { label: ['常见问题', 'Frequently asked questions', 'よくある質問'], items: ['faq-platforms', 'faq-android', 'faq-plugins', 'faq-eel2', 'faq-linux', 'faq-all'] }
];

const DOCS_UI = {
  eyebrow: ['AuraDSP 手册', 'AuraDSP manual', 'AuraDSP マニュアル'],
  title: ['文档中心', 'Documentation', 'ドキュメント'],
  search: ['搜索文档…', 'Search documentation…', 'ドキュメントを検索…'],
  searchLabel: ['搜索文档', 'Search documentation', 'ドキュメントを検索'],
  toc: ['本页目录', 'On this page', 'このページの目次'],
  back: ['返回官网', 'Back to site', 'サイトに戻る'],
  faqAll: ['常见问题汇总', 'All FAQs', 'よくある質問一覧'],
  prev: ['上一篇', 'Previous', '前へ'],
  next: ['下一篇', 'Next', '次へ'],
  noResults: ['没有匹配的文档', 'No matching documents', '一致するドキュメントはありません'],
  note: ['文档随版本更新，具体能力以当前源码与发行说明为准。', 'Documentation evolves with releases; check current source and release notes for exact capabilities.', 'ドキュメントはリリースとともに更新されます。具体的な対応状況は最新のソースとリリースノートを確認してください。']
};

function initDocsPage() {
  const article = document.querySelector('[data-doc-article]');
  const sidebar = document.querySelector('[data-docs-sidebar]');
  if (!article || !sidebar) return;
  const content = article.querySelector('[data-doc-content]');
  const titleEl = article.querySelector('[data-doc-title]');
  const ledeEl = article.querySelector('[data-doc-lede]');
  const breadcrumb = article.querySelector('[data-docs-breadcrumb]');
  const toc = article.querySelector('[data-docs-toc]');
  const pager = article.querySelector('[data-docs-pager]');
  const search = sidebar.querySelector('[data-docs-search]');
  const nav = sidebar.querySelector('[data-docs-nav]');
  if (!content || !titleEl || !nav) return;

  const lang = () => document.documentElement.lang === 'en' ? 1 : document.documentElement.lang === 'ja' ? 2 : 0;
  const ui = (key) => DOCS_UI[key][lang()];
  const order = DOCS_GROUPS.flatMap((group) => group.items);

  function labelFor(id) {
    if (id === 'faq-all') return ui('faqAll');
    if (DOCUMENTS[id]) return DOCUMENTS[id].title[lang()];
    if (FAQ_DOCUMENTS[id]) return FAQ_DOCUMENTS[id][lang()];
    return id;
  }

  function resolve(key) {
    if (DOCUMENTS[key]) {
      const extra = DOC_EXTRA[key];
      const body = DOCUMENTS[key].body[lang()] + (extra ? extra[lang()] : '');
      return { title: DOCUMENTS[key].title[lang()], body };
    }
    if (key === 'faq-all') {
      const faqKeys = Object.keys(FAQ_DOCUMENTS);
      return {
        title: ui('faqAll'),
        body: faqKeys.map((faqKey) => `<h3>${FAQ_DOCUMENTS[faqKey][lang()]}</h3><p>${FAQ_ANSWERS[faqKey][lang()]}</p>`).join('')
      };
    }
    if (FAQ_DOCUMENTS[key]) return { title: FAQ_DOCUMENTS[key][lang()], body: `<p>${FAQ_ANSWERS[key][lang()]}</p>` };
    return null;
  }

  function filterNav() {
    const query = (search?.value || '').trim().toLowerCase();
    nav.querySelectorAll('.docs-nav-link').forEach((link) => {
      link.hidden = Boolean(query) && !link.textContent.toLowerCase().includes(query);
    });
    nav.querySelectorAll('.docs-nav-group').forEach((group) => {
      group.hidden = !group.querySelector('.docs-nav-link:not([hidden])');
    });
  }

  function buildNav() {
    nav.innerHTML = DOCS_GROUPS.map((group) => `
      <section class="docs-nav-group">
        <h2>${group.label[lang()]}</h2>
        ${group.items.map((id) => `<button type="button" class="docs-nav-link" data-doc="${id}">${labelFor(id)}</button>`).join('')}
      </section>`).join('');
    nav.querySelectorAll('[data-doc]').forEach((link) => {
      link.addEventListener('click', () => select(link.dataset.doc, true));
    });
    filterNav();
  }

  function select(key, push = false) {
    const doc = resolve(key);
    if (!doc) return;
    if (push) history.pushState({ doc: key }, '', `./docs.html?doc=${encodeURIComponent(key)}#${encodeURIComponent(key)}`);
    titleEl.textContent = doc.title;
    if (ledeEl) ledeEl.textContent = ui('note');
    content.innerHTML = doc.body;
    if (breadcrumb) {
      breadcrumb.innerHTML = `<a href="./index.html">AuraDSP</a><span aria-hidden="true">/</span><span>${ui('title')}</span><span aria-hidden="true">/</span><span>${doc.title}</span>`;
    }
    const headings = [...content.querySelectorAll('h3')];
    headings.forEach((heading, index) => { heading.id = `doc-section-${index + 1}`; });
    if (toc) {
      toc.innerHTML = headings.length
        ? `<p>${ui('toc')}</p>${headings.map((heading) => `<a href="#${heading.id}">${heading.textContent}</a>`).join('')}`
        : '';
    }
    nav.querySelectorAll('[data-doc]').forEach((link) => link.classList.toggle('is-active', link.dataset.doc === key));
    if (pager) {
      const index = order.indexOf(key);
      const previous = index > 0 ? order[index - 1] : null;
      const next = index >= 0 && index < order.length - 1 ? order[index + 1] : null;
      pager.innerHTML = [
        previous ? `<button type="button" data-docs-go="${previous}"><span>${ui('prev')}</span><strong>${labelFor(previous)}</strong></button>` : '<span></span>',
        next ? `<button type="button" data-docs-go="${next}"><span>${ui('next')}</span><strong>${labelFor(next)}</strong></button>` : '<span></span>'
      ].join('');
      pager.querySelectorAll('[data-docs-go]').forEach((button) => {
        button.addEventListener('click', () => select(button.dataset.docsGo, true));
      });
    }
    document.title = `${doc.title} — AuraDSP ${ui('title')}`;
    if (push) article.scrollIntoView({ behavior: 'smooth', block: 'start' });
  }

  function keyFromLocation() {
    const params = new URLSearchParams(window.location.search);
    const hash = decodeURIComponent(window.location.hash.replace(/^#/, ''));
    return params.get('doc') || hash || 'quickstart';
  }

  function render() {
    document.querySelectorAll('[data-docs-label]').forEach((element) => {
      const key = element.dataset.docsLabel;
      if (DOCS_UI[key]) element.textContent = ui(key);
    });
    if (search) {
      search.placeholder = ui('search');
      search.setAttribute('aria-label', ui('searchLabel'));
    }
    buildNav();
    select(keyFromLocation());
  }

  search?.addEventListener('input', filterNav);
  window.addEventListener('popstate', () => select(keyFromLocation()));
  window.addEventListener('hashchange', () => select(keyFromLocation()));
  document.addEventListener('site-language-change', render);
  render();
}

const TRANSLATIONS = {
  en: {
    '跳到主要内容':'Skip to main content','主导航':'Primary navigation','打开导航菜单':'Open navigation menu','关闭导航菜单':'Close navigation menu',
    '系统级音频处理引擎':'System-level audio processing engine','AuraDSP — 系统级音频处理引擎':'AuraDSP — System-level audio processing engine','AuraDSP — 系统级音频处理引擎。Windows 与 Linux 即将发布，Android Rootless / Root 全模式可用。提供 DSP、插件、EEL2 实时脚本与 MilkDrop 风格可视化。':'AuraDSP — System-level audio processing. Windows and Linux are coming soon; Android Rootless and Root modes are all available. DSP, plug-ins, real-time EEL2 scripting, and MilkDrop-style visualization.','Windows 与 Linux 即将发布；Android 免 Root 与 Root 双形态全模式可用。DSP、插件、脚本与系统音频集成，共用一套处理链。':'Windows and Linux are coming soon; Android Rootless and Root modes are all available. DSP, plug-ins, scripting, and system audio in one processing chain.','AuraDSP — 系统级音频处理引擎。Windows 与 Linux 即将发布，Android Rootless / Root 全模式可用。提供 DSP、插件、EEL2 实时脚本与 MilkDrop 风格可视化。':'AuraDSP — System-level audio processing. Windows and Linux are coming soon; Android Rootless and Root modes are all available. DSP, plug-ins, real-time EEL2 scripting, and MilkDrop-style visualization.','首页':'Home','特性':'Features','文档':'Docs','下载':'Download','实时音频处理 · 系统级集成':'Real-time audio processing · System integration','中文':'Chinese','日本語':'Japanese','Windows 10/11':'Windows 10/11','Windows、Linux、Android 统一体验':'Consistent experience across Windows, Linux, and Android','24 个效果单元，自由组合':'24 processors, arranged as needed','VST3 / CLAP / VST2 多格式':'VST3 / CLAP / VST2 formats','实时可编程 DSP':'Programmable DSP in real time','频谱、波形、电平实时监控':'Live spectrum, waveform, and meters','丰富的 IR、VDC 音频资源':'IR, VDC, and audio resources','跨平台支持':'Cross-platform support','AuraDSP 覆盖 Windows、Linux 与 Android。Windows 支持系统音频和插件工作流，Linux 以 PulseAudio（PipeWire 兼容）实现虚拟声卡 / 内核回环与 ALSA 专家直连；Android 提供 Rootless（普通独占 / Shizuku / 系统全局）与 Root（经典模块全局 / 增强按应用）两种形态，均已可用，并接入歌词同步与播放检测。':'AuraDSP supports Windows, Linux, and Android. Windows offers system audio and plug-in workflows; Linux uses PulseAudio (PipeWire compatible) for virtual-sink / kernel-loopback and ALSA expert routing. Android provides both Rootless (Plain exclusive / Shizuku / System-wide) and Root (classic module system-wide / enhanced per-app) editions, with lyrics sync and playback detection.','WASAPI、AuraVAIO、ASIO、系统 APO':'WASAPI, AuraVAIO, ASIO, system APO','虚拟声卡 / 内核回环 · ALSA 专家（PipeWire 兼容）':'Virtual sink / kernel loopback · ALSA expert (PipeWire compatible)','Rootless 免 Root 捕获 · Root 经典 / 增强双形态':'Rootless without root · Root classic / enhanced forms','主力形态':'Primary build','功能对等':'Feature parity','Root 版本可用':'Root edition available','SOURCE':'SOURCE','输入':'Input','音源接入':'Audio source','PRE · 信号整形':'PRE · Signal shaping','前级 / 门限':'Preamp / gate','增益 · 降噪':'Gain · noise reduction','均衡':'Equalizer','滤波 · 动态 EQ':'Filtering · dynamic EQ','FX · 音色与空间':'FX · Tone and space','动态处理':'Dynamics','压缩 · 激励':'Compression · excitation','空间效果':'Spatial effects','卷积 · 环绕':'Convolution · surround','MASTER':'MASTER','输出':'Output','限幅 · 监听':'Limiting · monitoring','按处理顺序组织效果单元 · 可在处理链中调整次序':'Organize processors by signal order · Reorder in the chain','Stage 0':'Stage 0','Stage 1':'Stage 1','空':'Empty','/* EEL2 实时脚本示例 */':'/* EEL2 real-time script example */','30 FPS':'30 FPS','IR 脉冲响应':'IR impulse responses','VDC 校准数据':'VDC calibration data','EEL2 脚本':'EEL2 scripts',    'AuraDSP 引擎主页，显示实时频谱、电平与处理状态':'AuraDSP engine home with live spectrum, meters, and processing status','AuraDSP 效果器页面，展示低音增强和多段图形均衡器':'AuraDSP effects page with bass enhancement and multi-band graphic EQ','AuraDSP EEL2 编辑器，显示实时运行的八段频率分割脚本和参数滑块':'AuraDSP EEL2 editor running an eight-band crossover script with parameter sliders','AuraDSP 插件中心，显示已加载的 Element 插件及扫描目录':'AuraDSP plug-in manager showing a loaded Element plug-in and scan folders','AuraDSP 处理链，展示频响曲线和可排序的效果单元':'AuraDSP processing chain with a response curve and reorderable processors','AuraDSP 可视化页面，展示 MilkDrop 频谱响应画面':'AuraDSP visualization page showing an audio-reactive MilkDrop scene','AuraDSP 浅色设置面板，含配色、背景和语言选项':'AuraDSP light settings with color, background, and language options','AuraDSP 深色设置面板，含配色、背景和语言选项':'AuraDSP dark settings with color, background, and language options',
    '下载 AuraDSP':'Download AuraDSP','打开导航菜单':'Open navigation menu','关闭导航菜单':'Close navigation menu','关闭文档':'Close document','AuraDSP 首页':'AuraDSP home','语言':'Language','查看全部 FAQ →':'View all FAQs →','查看引擎主页':'View engine home','查看效果器':'View effects','查看 EEL2 实时脚本':'View EEL2 live scripting','查看插件宿主':'View plug-in host','查看处理链':'View processing chain','查看实时可视化':'View live visualization','查看浅色主题设置':'View light theme settings','查看深色主题设置':'View dark theme settings',
    '立即下载':'Download','GitHub 开源':'Open source on GitHub','Android Root/Rootless':'Android Root/Rootless','引擎主页':'Engine home','效果器':'Effects','EEL2 实时脚本':'EEL2 live scripting','插件宿主':'Plug-in host','处理链':'Processing chain','实时可视化':'Live visualization','浅色主题与设置':'Light theme and settings','深色主题与设置':'Dark theme and settings',
    '查看引擎主页':'View engine home','查看效果器':'View effects','查看 EEL2 实时脚本':'View EEL2 scripting','查看插件宿主':'View plug-in host','查看处理链':'View processing chain','查看实时可视化':'View live visualization','查看浅色主题设置':'View light theme settings','查看深色主题设置':'View dark theme settings',
    '跨平台':'Cross-platform','Windows、Linux、Android 统一体验':'Consistent experience across Windows, Linux, and Android','多效果器':'24 effect units','24 个效果单元，自由组合':'24 processors, arranged as needed','插件支持':'Plug-in hosting','VST3 / CLAP / VST2 多格式':'VST3 / CLAP / VST2 formats','EEL2 脚本':'EEL2 scripting','实时可编程 DSP':'Programmable DSP in real time','可视化':'Visualization','MilkDrop 视觉效果与实时音频监看':'MilkDrop-style visuals and real-time audio monitoring','资源库':'Resource library','丰富的 IR、VDC 音频资源':'IR, VDC, and audio resources',
    '核心特性':'Core features','从输入到输出，完整掌控':'Control from input to output','一条信号链，24 个效果单元，多平台统一体验。':'One processing chain, 24 effect units, a consistent multi-platform workflow.','主力形态':'Primary build','功能对等':'Feature parity','Root 版本可用':'Root edition available','Windows':'Windows','Linux':'Linux','Android':'Android','支持自定义顺序，拖拽调整':'Arrange processors in the chain order','按处理顺序组织效果单元 · 可在处理链中调整次序':'Organize processors by signal flow; adjust order in the chain','24 个效果单元':'24 effect units','从门限、滤波到动态均衡、卷积混响，覆盖音频处理全链路。12 个自研 TU + 12 级经典算法链，可按需求自由重排序。':'From gating and filtering to dynamic EQ and convolution reverb, the chain covers a broad range of audio processing. Reorder stages to suit your workflow.','噪声门、齿音消除、动态均衡器':'Noise gate, de-esser, dynamic EQ','卷积混响、DDC 空间校正':'Convolution reverb, DDC correction','哈斯环绕、空间音效、高频激励器':'Haas widening, spatial effects, high-frequency exciter','前瞻限幅器、等响度补偿':'Look-ahead limiter, loudness compensation',
    '多格式插件支持':'Multi-format plug-in hosting','Windows 桌面版提供 4 槽 × 5 级插入点，支持 VST3、CLAP 与 VST2，32 位插件可经位桥隔离。Linux 插件宿主支持范围以当前发行版本为准。':'The Windows desktop build provides four slots across five insertion stages for VST3, CLAP, and VST2. 32-bit plug-ins can use an isolated bit bridge. Check the current Linux release for plug-in host availability.','5 级阶段插入：Pre-DSP / Pre-Vendor / Post-Vendor / Post-Reverb / Post-Limiter':'Five insertion points: Pre-DSP / Pre-Vendor / Post-Vendor / Post-Reverb / Post-Limiter','挂载即旁路，解旁路才进链':'New plug-ins start bypassed','自动扫描、分类管理、厂商分组':'Automatic scanning, categories, and vendor groups',
    'EEL2 实时可编程 DSP':'Real-time programmable DSP with EEL2','内置专业 IDE，支持 @init、@slider、@block、@sample 四段独立解析。实时编译，即时生效。兼容官方模板，自带内置手册。':'An integrated IDE supports @init, @slider, @block, and @sample sections. Compile and apply scripts in real time, with templates and an in-app manual.','双栏现代 IDE 界面':'Modern two-pane IDE','参数滑块自动生成':'Automatic parameter sliders','脚本库管理与分类':'Script library and categories','EqualizerAPO 极简转换':'Minimal EqualizerAPO conversion',
    'MilkDrop 实时可视化':'MilkDrop real-time visualization','viz-description':'Give music a visual form. AuraDSP provides MilkDrop-style audio-reactive visuals alongside spectrum, waveform, and multi-channel meters to make playback and processing status easy to read.','viz-feature-milkdrop':'MilkDrop-style audio-reactive presets','viz-feature-bridge':'Native fallback and projectM bridge support vary by release build','让音乐拥有可见的形状。AuraDSP 集成 MilkDrop 预设视觉体验，并提供频谱、波形与多声道电平监看，让播放反馈与处理状态一目了然。':'Give music a visual form. AuraDSP integrates MilkDrop presets alongside spectrum, waveform, and multi-channel meters to make playback and processing status easy to read.','MilkDrop 音频响应式预设画面':'Audio-reactive MilkDrop presets','实时频谱与波形视图':'Live spectrum and waveform','多声道及处理链节点电平':'Multi-channel and per-stage meters','切换预设，呈现不同视觉风格':'Switch presets for different visual styles',
    '丰富音频资源库':'Audio resource library','卷积混响所需的脉冲响应、耳机校准 VDC 数据、EEL2 示例脚本、MilkDrop 预设与随包 CLAP 插件。统一资源管理，六道门卫校验，防崩溃与内存溢出。':'Impulse responses for convolution reverb, headphone calibration VDC data, EEL2 examples, MilkDrop presets, and bundled CLAP plug-ins, managed through a validated resource workflow.','Convolver IR 资源库':'Convolver IR library','MilkDrop 预设与 CLAP 插件':'MilkDrop presets and CLAP plug-ins','VDC 耳机空间校正数据':'VDC headphone correction data','Liveprog 脚本示例库':'Liveprog script examples','资源包独立版本线发行':'Separately versioned resource packs',
    'docs-open':'Open the full manual','文档中心':'Documentation','从入门到精通':'Guides for every stage','使用手册、开发指南与常见问题解答。':'User guides, development notes, and frequently asked questions.','使用手册':'User guide','快速上手 AuraDSP，了解界面布局、效果器配置、预设管理、插件使用等核心功能。':'Get started with AuraDSP, its interface, effects, presets, and plug-in host.','快速入门指南':'Quick start','界面导览':'Interface tour','效果器详解':'Effects overview','预设与会话':'Presets and sessions','插件宿主使用':'Using the plug-in host','音频路由配置':'Audio routing','EEL2 代码开发手册':'EEL2 development guide','学习 EEL2 脚本语言，编写自定义实时 DSP 处理逻辑。从基础语法到高级技巧。':'Learn EEL2 scripting and write custom real-time DSP, from syntax basics to practical techniques.','EEL2 语法基础':'EEL2 language basics','@init / @slider / @block / @sample':'@init / @slider / @block / @sample','内置函数与寄存器':'Built-ins and registers','示例脚本分析':'Script example','调试与优化':'Debugging and optimization','JSFX 兼容指南':'JSFX compatibility','常见问题':'Frequently asked questions','安装、配置、使用中可能遇到的问题及解决方案。':'Answers to common installation, setup, and usage questions.','支持哪些平台？':'Which platforms are supported?','Android 必须 Root 吗？':'Does Android require Root?','如何安装插件？':'How do I install plug-ins?','EEL2 脚本如何调试？':'How do I debug an EEL2 script?','Linux 有图形界面吗？':'Does Linux have a GUI?','查看全部 FAQ →':'View all FAQs →','更多资源':'More resources','完整文档仓库':'Full documentation','更新日志':'Release notes','社区讨论':'Community discussions',
    '获取 AuraDSP':'Get AuraDSP','下载与安装':'Download and install','选择适合你的平台，开始音频处理之旅。':'Choose your platform and get started.','支持 Windows 10 / 11（64位）。包含安装向导与便携版。':'Windows 10 / 11 (64-bit). Installer and portable builds.','即将发布：Windows + Linux':'Coming soon: Windows + Linux','发布后可从 Releases 获取安装包与便携版':'Installer and portable builds will be available from Releases','驱动与资源按发行版本提供':'Drivers and resources follow the release build','下载安装包':'Download installer','系统要求':'System requirements','支持 Ubuntu 20.04+、Fedora、Arch。提供 deb、AppImage 与 tar.gz。':'Ubuntu 20.04+, Fedora, and Arch. deb, AppImage, and tar.gz.','即将发布：Linux 桌面版':'Coming soon: Linux desktop','提供 deb、AppImage 与 tar.gz':'Available as deb, AppImage, and tar.gz','插件宿主：VST3 / CLAP / VST2（原生 64 位 .so）':'Plug-in host: VST3 / CLAP / VST2 (native 64-bit .so)','选择包格式':'Choose a package','安装指南':'Installation guide','Android 提供免 Root（普通独占 / Shizuku / 系统全局）与 Root（经典模块 / 增强按应用）双形态；App v0.1.0，Root 模块独立版本线首版 v0.1.0。':'Android offers Rootless (Plain exclusive / Shizuku / System-wide) and Root (classic module / enhanced per-app) editions; app v0.1.0, with the Root module on an independent version line also starting at v0.1.0.','Root 形态：经典 AIDL HAL 全局 / 增强 per-app 守护进程':'Root editions: classic AIDL HAL system-wide / enhanced per-app daemon','控制端：APK + KSU / Magisk 模块；歌词同步需通知使用权':'Control: APK + KSU / Magisk module; lyrics sync requires notification access','Rootless：普通独占 / Shizuku / 系统全局':'Rootless: Plain exclusive / Shizuku / System-wide','获取 APK / 模块':'Get APK / module','安装说明':'Install notes','资源包':'Resource pack','卷积混响 IR、VDC 校准数据、EEL2 脚本示例。首次使用建议下载。':'Convolution IRs, VDC calibration data, and EEL2 examples. Recommended for first-time users.','下载资源包':'Download resources','开源与贡献':'Open source and contributions','AuraDSP 采用 GPL-3.0 许可。源代码、文档与问题反馈均在 GitHub 维护。':'AuraDSP is licensed under GPL-3.0. Source, documentation, and issue tracking are hosted on GitHub.','源代码仓库':'Source repository','提交问题':'Report an issue','所有版本':'All releases','系统级音频处理引擎 · GPL-3.0':'System-level audio processing engine · GPL-3.0','© 2026 AuraDSP Project. 保留所有权利。':'© 2026 AuraDSP Project. All rights reserved.','AuraDSP 首页':'AuraDSP home','关闭文档':'Close document',
    '进度':'Roadmap','即将发布':'Coming soon','研究版':'Research','模块可用':'Module available','可用':'Available','开发中':'In development','Rootless 可用':'Rootless available','Android Root':'Android Root','Android Rootless':'Android Rootless',
    'Windows + Linux 即将发布 · Android 全模式可用':'Windows + Linux coming soon · Android all modes available',
    'Windows 与 Linux 即将发布，Android Rootless / Root（经典 + 增强）全模式可用。集成 24 个效果单元、VST3 / CLAP / VST2 插件宿主（Windows 32 位经位桥）、EEL2 实时可编程脚本，使用统一处理链。':'Windows and Linux are coming soon; Android Rootless and Root (classic + enhanced) modes are all available. 24 effect units, VST3 / CLAP / VST2 plug-in hosting (Windows 32-bit via bit bridge), and real-time EEL2 scripting in one processing chain.',
    '开发进度':'Roadmap','即将发布，与开发中':'Coming soon and in development',
    '发布状态与开发中里程碑分开标注，具体能力以发行说明与源码为准。':'Release status and in-development milestones are marked separately. See release notes and source for exact details.',
    'Android 路线阶段':'Android roadmap stages',
    '基础壳层':'Foundation shell','HAL 单核统一':'HAL single-core unification','运行时底座':'Runtime foundation','播放捕获':'Playback capture','远期路线':'Longer-term roadmap',
    '已完成':'Completed','规划中（并行）':'Planned (in parallel)','进行中':'In progress','规划中':'Planned',
    '桌面版即将发布':'Desktop release coming soon',
    'Windows 与 Linux 共用同一引擎与界面，首个正式版 v0.1.0 即将发布。':'Windows and Linux share one engine and interface; the first stable release v0.1.0 is coming soon.',
    'Windows：安装向导与便携版':'Windows: installer and portable build',
    'Linux：deb、AppImage 与 tar.gz':'Linux: deb, AppImage, and tar.gz',
    '24 效果单元、插件宿主、EEL2 IDE 与资源包':'24 effect units, plug-in host, EEL2 IDE, and resource packs',
    'Android Root 形态':'Android Root editions',
    'Root 经典经 AIDL effects HAL 接入系统音频（KernelSU / Magisk 模块 v0.1.0，独立版本线）；Root 增强经 root 守护进程按应用名单 per-session attach，App 退后台冻结期仍保持处理。两种形态均已真机验收，支持多声道与多采样率，参数通道、会话真值遥测与反向上行已打通。':'Root classic connects to system audio through the AIDL effects HAL (KernelSU / Magisk module v0.1.0, independent version line); Root enhanced attaches per app through a root daemon on a per-session basis and keeps processing while the app is frozen in the background. Both forms are device-verified, with multichannel and multirate support, parameter sync, session-truth telemetry, and reverse telemetry.',
    'Root 经典：session 0 全局处理，重启后保持':'Root classic: system-wide processing in session 0, persists across reboots',
    'Root 增强：按应用直通 / 处理名单，无需常驻 UI':'Root enhanced: per-app routing and allow-list, no persistent UI needed',
    '电平 / 频谱反向上行与参数同步':'Level / spectrum reverse telemetry and parameter sync',
    '应用内会话级处理，无需 Root：普通独占、Shizuku 按应用、系统全局 DynamicsProcessing 三种模式均已可用。':'Session-level processing inside the app without Root: Plain exclusive, Shizuku per-app, and System-wide DynamicsProcessing modes are all available.',
    '普通独占：媒体压零 + 通知/闹钟流输出':'Plain exclusive: media muted + notification/alarm stream output',
    'Shizuku 按应用名单处理':'Shizuku per-app capture',
    '系统全局模式与歌词同步已接入':'System-wide mode and lyrics sync included',
    '双形态切换、发布工程化与 USB DAC 直通。':'Root/Rootless switching, release engineering, and USB DAC pass-through.',
    'M-A4 双形态无感切换（Root 增强 per-app 已落地，余产品化）':'M-A4 seamless switching across both forms (Root enhanced per-app landed; productization remains)',
    'M-A5 多 OEM 模块与签名发布（AAB / Play）':'M-A5 multi-OEM module and signed releases (AAB / Play)',
    'M-A6 USB DAC 直通输出（接口预留）':'M-A6 USB DAC pass-through output (interface reserved)',
    '里程碑随开发推进更新，以仓库提交与发行说明为准。':'Milestones evolve with development; check repository commits and release notes.',
    '阅读开发路线':'Read the roadmap',
    'AuraDSP 覆盖 Windows、Linux 与 Android。Windows 支持系统音频和插件工作流，Linux 以 PulseAudio（PipeWire 兼容）实现虚拟声卡 / 内核回环与 ALSA 专家直连；Android 提供 Rootless（普通独占 / Shizuku / 系统全局）与 Root（经典模块全局 / 增强按应用）两种形态，均已可用，并接入歌词同步与播放检测。':'AuraDSP supports Windows, Linux, and Android. Windows offers system audio and plug-in workflows; Linux uses PulseAudio (PipeWire compatible) for virtual-sink / kernel-loopback and ALSA expert routing. Android provides both Rootless (Plain exclusive / Shizuku / System-wide) and Root (classic module system-wide / enhanced per-app) editions, with lyrics sync and playback detection.',
    'Windows 与 Linux 桌面版提供 4 槽 × 5 级插入点，支持 VST3、CLAP 与 VST2；Windows 上 32 位插件经 plugin_host_x86 位桥隔离加载。':'The Windows and Linux desktop builds provide four slots across five insertion stages for VST3, CLAP, and VST2; on Windows, 32-bit plug-ins load through the isolated plugin_host_x86 bit bridge.',
    'Android 提供免 Root（普通独占 / Shizuku / 系统全局）与 Root（经典模块 / 增强按应用）双形态；App v0.1.0，Root 模块独立版本线首版 v0.1.0。':'Android offers Rootless (Plain exclusive / Shizuku / System-wide) and Root (classic module / enhanced per-app) editions; app v0.1.0, with the Root module on an independent version line also starting at v0.1.0.',
    'Rootless：普通独占 / Shizuku / 系统全局':'Rootless: Plain exclusive / Shizuku / System-wide',
    '控制端：APK + KSU / Magisk 模块；歌词同步需通知使用权':'Control: APK + KSU / Magisk module; lyrics sync requires notification access',
    '获取 APK / 模块':'Get APK / module',
    '平台能力与状态':'Platform capability matrix','Android 开发进度':'Android roadmap',
    '音源 / 设备':'Source / device','信号整形':'Signal shaping','前级与门限':'Preamp / gate','音色与空间':'Tone and space','主输出':'Master output',
    '排序可调':'Reorderable','效果按实时音频路径串接，支持在处理链中调整顺序。':'Processors run along the live audio path and can be reordered in the chain.','独立资源版本线':'Separate resource version line',
    '24 个效果单元清单':'Inventory of 24 effect units','24 个处理单元':'24 processing units','前级整形':'Pre-shaping','经典算法链':'Classic algorithm chain','后级与空间':'Post stage and spatial',
    '12 · 11 级可重排':'12 · 11 reorderable','每级独立启停':'Per-stage on/off',
    '噪声门':'Noise gate','齿音消除':'De-esser','独立滤波':'Standalone filter','低音单声道':'Bass mono','低频搁架':'Low shelf','动态均衡':'Dynamic EQ','心理声学低音':'Psychoacoustic bass',
    '电子管模拟':'Tube emulation','低音增强':'Bass enhancement','图形均衡':'Graphic EQ','动态压限器':'Compressor','任意响应 EQ':'Arbitrary-response EQ','卷积':'Convolution',
    'DDC 空间校正':'DDC room correction','EEL2 脚本':'EEL2 scripting','串扰消除':'Crossfeed','立体声展宽':'Stereo widening','混响':'Reverb','输出级 · 增益与限幅':'Output gain + limiter',
    '哈斯环绕':'Haas surround','空间音效':'Spatial effects','激励器':'Exciter','多声道混响':'Multichannel reverb','等响度补偿':'Loudness compensation',
    '共 24 个处理单元：前级 7 个自研单元，经典算法链 12 级（其中 11 级可重排），后级 5 个自研单元。':'24 processing units in total: seven in-house pre-stage units, a 12-stage classic chain (11 stages reorderable), and five post-stage units.',
    '12 个自研单元 + 12 级经典算法链':'12 in-house units + 12-stage classic chain','经典链 12 级中 11 级可自由重排，输出级固定收尾':'11 of the 12 classic stages can be reordered freely; the output stage stays fixed at the end',
    '每级独立旁路，参数立即生效':'Each stage bypasses independently with live parameter updates','插件 4 槽 × 5 级插入点另计':'Four plug-in slots across five stages are counted separately',
    '上一个界面':'Previous screenshot','下一个界面':'Next screenshot',
    '卷积混响 IR、VDC 校准数据、EEL2 脚本、MilkDrop 预设、CLAP 插件与 AutoEQ 耳机曲线入口。首次使用建议下载。':'Convolution IRs, VDC calibration data, EEL2 scripts, MilkDrop presets, CLAP plug-ins, and an entry to AutoEQ headphone curves. Recommended for first-time use.',
    'AutoEQ 耳机曲线库':'AutoEQ headphone curves','第三方':'External','GraphicEQ · 任意响应 EQ 导入':'GraphicEQ · import into arbitrary-response EQ','打开 AutoEQ':'Open AutoEQ'
  },
  ja: {
    '跳到主要内容':'メインコンテンツへ','主导航':'メインナビゲーション','打开导航菜单':'ナビゲーションを開く','关闭导航菜单':'ナビゲーションを閉じる',
    'AuraDSP — 系统级音频处理引擎':'AuraDSP — システムレベルのオーディオ処理エンジン','AuraDSP — 系统级音频处理引擎。Windows 与 Linux 即将发布，Android Rootless / Root 全模式可用。提供 DSP、插件、EEL2 实时脚本与 MilkDrop 风格可视化。':'AuraDSP — システムレベルのオーディオ処理エンジン。Windows と Linux は近日公開予定で、Android の Rootless / Root 全モードが利用可能です。DSP、プラグイン、EEL2 リアルタイムスクリプト、MilkDrop 風の可視化に対応。','Windows 与 Linux 即将发布；Android 免 Root 与 Root 双形态全模式可用。DSP、插件、脚本与系统音频集成，共用一套处理链。':'Windows と Linux は近日公開予定で、Android の Rootless / Root 両形態が全モード利用可能です。DSP、プラグイン、スクリプト、システム音声を一つの処理チェーンに統合します。','AuraDSP — 系统级音频处理引擎。Windows 与 Linux 即将发布，Android Rootless / Root 全模式可用。提供 DSP、插件、EEL2 实时脚本与 MilkDrop 风格可视化。':'AuraDSP — システムレベルのオーディオ処理エンジン。Windows と Linux は近日公開予定で、Android の Rootless / Root 全モードが利用可能です。DSP、プラグイン、EEL2 リアルタイムスクリプト、MilkDrop 風の可視化に対応。','AuraDSP — 系统级音频处理引擎。Windows 与 Linux 即将发布，Android Rootless / Root 全模式可用。提供 DSP、插件、EEL2 实时脚本与 MilkDrop 风格可视化。':'AuraDSP — システムレベルのオーディオ処理エンジン。Windows と Linux は近日公開予定で、Android の Rootless / Root 全モードが利用可能です。DSP、プラグイン、EEL2 リアルタイムスクリプト、MilkDrop 風の可視化に対応。','Windows 与 Linux 即将发布；Android 免 Root 与 Root 双形态全模式可用。DSP、插件、脚本与系统音频集成，共用一套处理链。':'Windows と Linux は近日公開予定で、Android の Rootless / Root 両形態が全モード利用可能です。DSP、プラグイン、スクリプト、システム音声を一つの処理チェーンに統合します。','首页':'ホーム','特性':'機能','文档':'ドキュメント','下载':'ダウンロード','实时音频处理 · 系统级集成':'リアルタイム音声処理 · システム統合','中文':'中国語','English':'英語','Windows、Linux、Android 统一体验':'Windows、Linux、Android で共通の操作体験','24 个效果单元，自由组合':'24 種のプロセッサーを自由に構成','VST3 / CLAP / VST2 多格式':'VST3 / CLAP / VST2 形式','实时可编程 DSP':'リアルタイム DSP プログラミング','频谱、波形、电平实时监控':'スペクトラム、波形、メーターのリアルタイム表示','丰富的 IR、VDC 音频资源':'IR、VDC などの音声リソース','跨平台支持':'クロスプラットフォーム対応','AuraDSP 覆盖 Windows、Linux 与 Android。Windows 支持系统音频和插件工作流，Linux 以 PulseAudio（PipeWire 兼容）实现虚拟声卡 / 内核回环与 ALSA 专家直连；Android 提供 Rootless（普通独占 / Shizuku / 系统全局）与 Root（经典模块全局 / 增强按应用）两种形态，均已可用，并接入歌词同步与播放检测。':'AuraDSP は Windows、Linux、Android に対応します。Windows はシステム音声とプラグイン、Linux は PulseAudio（PipeWire 互換）による仮想シンク / カーネルループバックと ALSA エキスパート直結を提供します。Android は Rootless（通常独占 / Shizuku / システム全域）と Root（クラシックモジュール全域 / 拡張アプリ別）の両形態が利用可能で、歌詞同期と再生検出にも対応します。','WASAPI、AuraVAIO、ASIO、系统 APO':'WASAPI、AuraVAIO、ASIO、システム APO','虚拟声卡 / 内核回环 · ALSA 专家（PipeWire 兼容）':'仮想シンク / カーネルループバック · ALSA エキスパート（PipeWire 互換）','Rootless 免 Root 捕获 · Root 经典 / 增强双形态':'Rootless は Root 不要 · Root はクラシック / 拡張の 2 形態','主力形态':'主力ビルド','功能对等':'機能同等','Root 版本可用':'Root 版を提供','SOURCE':'SOURCE','输入':'入力','音源接入':'音源接続','PRE · 信号整形':'PRE · 信号整形','前级 / 门限':'プリアンプ / ゲート','增益 · 降噪':'ゲイン · ノイズ低減','均衡':'イコライザー','滤波 · 动态 EQ':'フィルター · ダイナミック EQ','FX · 音色与空间':'FX · 音色と空間','动态处理':'ダイナミクス','压缩 · 激励':'コンプレッション · 励起','空间效果':'空間エフェクト','卷积 · 环绕':'コンボリューション · サラウンド','MASTER':'MASTER','输出':'出力','限幅 · 监听':'リミッター · モニター','按处理顺序组织效果单元 · 可在处理链中调整次序':'信号順にエフェクトを配置 · チェーンで順序を変更','Stage 0':'ステージ 0','Stage 1':'ステージ 1','空':'空き','/* EEL2 实时脚本示例 */':'/* EEL2 リアルタイムスクリプト例 */','30 FPS':'30 FPS','IR 脉冲响应':'IR インパルス応答','VDC 校准数据':'VDC 補正データ','独立资源版本线':'個別バージョンのリソースパック',
    '中文':'中国語','English':'英語','Windows 10/11':'Windows 10/11','Windows、Linux、Android 统一体验':'Windows、Linux、Android で共通の操作体験','24 个效果单元，自由组合':'24 種のプロセッサーを自由に構成','VST3 / CLAP / VST2 多格式':'VST3 / CLAP / VST2 形式','实时可编程 DSP':'リアルタイム DSP プログラミング','频谱、波形、电平实时监控':'スペクトラム、波形、メーターのリアルタイム表示','丰富的 IR、VDC 音频资源':'IR、VDC などの音声リソース','跨平台支持':'クロスプラットフォーム対応','AuraDSP 覆盖 Windows、Linux 与 Android。Windows 支持系统音频和插件工作流，Linux 以 PulseAudio（PipeWire 兼容）实现虚拟声卡 / 内核回环与 ALSA 专家直连；Android 提供 Rootless（普通独占 / Shizuku / 系统全局）与 Root（经典模块全局 / 增强按应用）两种形态，均已可用，并接入歌词同步与播放检测。':'AuraDSP は Windows、Linux、Android に対応します。Windows はシステム音声とプラグイン、Linux は PulseAudio（PipeWire 互換）による仮想シンク / カーネルループバックと ALSA エキスパート直結を提供します。Android は Rootless（通常独占 / Shizuku / システム全域）と Root（クラシックモジュール全域 / 拡張アプリ別）の両形態が利用可能で、歌詞同期と再生検出にも対応します。',
    'WASAPI、AuraVAIO、ASIO、系统 APO':'WASAPI、AuraVAIO、ASIO、システム APO','虚拟声卡 / 内核回环 · ALSA 专家（PipeWire 兼容）':'仮想シンク / カーネルループバック · ALSA エキスパート（PipeWire 互換）','Rootless 免 Root 捕获 · Root 经典 / 增强双形态':'Rootless は Root 不要 · Root はクラシック / 拡張の 2 形態','主力形态':'主力ビルド','功能对等':'機能同等','Root 版本可用':'Root 版を提供','SOURCE':'SOURCE','输入':'入力','音源接入':'音源接続','PRE · 信号整形':'PRE · 信号整形','前级 / 门限':'プリアンプ / ゲート','增益 · 降噪':'ゲイン · ノイズ低減','均衡':'イコライザー','滤波 · 动态 EQ':'フィルター · ダイナミック EQ','FX · 音色与空间':'FX · 音色と空間','动态处理':'ダイナミクス','压缩 · 激励':'コンプレッション · 励起','空间效果':'空間エフェクト','卷积 · 环绕':'コンボリューション · サラウンド','MASTER':'MASTER','输出':'出力','限幅 · 监听':'リミッター · モニター','按处理顺序组织效果单元 · 可在处理链中调整次序':'信号順にエフェクトを配置 · チェーンで順序を変更','Stage 0':'ステージ 0','Stage 1':'ステージ 1','空':'空き','/* EEL2 实时脚本示例 */':'/* EEL2 リアルタイムスクリプト例 */','30 FPS':'30 FPS','IR 脉冲响应':'IR インパルス応答','VDC 校准数据':'VDC 補正データ','独立资源版本线':'個別バージョンのリソースパック',
    '系统级音频处理引擎':'システムレベルのオーディオ処理エンジン','AuraDSP — 系统级音频处理引擎。Windows 与 Linux 即将发布，Android Rootless / Root 全模式可用。提供 DSP、插件、EEL2 实时脚本与 MilkDrop 风格可视化。':'AuraDSP — システムレベルのオーディオ処理エンジン。Windows と Linux は近日公開予定で、Android の Rootless / Root 全モードが利用可能です。DSP、プラグイン、EEL2 リアルタイムスクリプト、MilkDrop 風の可視化に対応。',
    '立即下载':'ダウンロード','GitHub 开源':'GitHub オープンソース','Android Root/Rootless':'Android Root / Rootless','引擎主页':'エンジンホーム','效果器':'エフェクト','EEL2 实时脚本':'EEL2 ライブスクリプト','插件宿主':'プラグインホスト','处理链':'処理チェーン','实时可视化':'リアルタイム可視化','浅色主题与设置':'ライトテーマと設定','深色主题与设置':'ダークテーマと設定',
    '查看引擎主页':'エンジンホームを見る','查看效果器':'エフェクトを見る','查看 EEL2 实时脚本':'EEL2 スクリプトを見る','查看插件宿主':'プラグインホストを見る','查看处理链':'処理チェーンを見る','查看实时可视化':'可視化を見る','查看浅色主题设置':'ライトテーマ設定を見る','查看深色主题设置':'ダークテーマ設定を見る',
    '跨平台':'クロスプラットフォーム','Windows、Linux、Android 统一体验':'Windows、Linux、Android で共通の操作体験','多效果器':'24 種のエフェクト','24 个效果单元，自由组合':'24 種のプロセッサーを自由に構成','插件支持':'プラグインホスト','VST3 / CLAP / VST2 多格式':'VST3 / CLAP / VST2 形式','EEL2 脚本':'EEL2 スクリプト','实时可编程 DSP':'リアルタイム DSP プログラミング','可视化':'可視化','MilkDrop 视觉效果与实时音频监看':'MilkDrop 映像とリアルタイム音声モニター','资源库':'リソースライブラリ','丰富的 IR、VDC 音频资源':'IR、VDC などの音声リソース',
    '核心特性':'主な機能','从输入到输出，完整掌控':'入力から出力までをコントロール','一条信号链，24 个效果单元，多平台统一体验。':'一つの処理チェーン、24 種のエフェクト、複数プラットフォームで共通の操作。','主力形态':'主力ビルド','功能对等':'機能同等','Root 版本可用':'Root 版を提供','Android Root':'Android','支持自定义顺序，拖拽调整':'チェーン内で順序を調整','按处理顺序组织效果单元 · 可在处理链中调整次序':'信号の流れに沿ってエフェクトを配置し、チェーンで順序を調整','24 个效果单元':'24 種のエフェクト','从门限、滤波到动态均衡、卷积混响，覆盖音频处理全链路。12 个自研 TU + 12 级经典算法链，可按需求自由重排序。':'ゲートやフィルターからダイナミック EQ、コンボリューションリバーブまで、幅広い音声処理をカバーします。用途に応じて順序を変更できます。','噪声门、齿音消除、动态均衡器':'ノイズゲート、ディエッサー、ダイナミック EQ','卷积混响、DDC 空间校正':'コンボリューションリバーブ、DDC 補正','哈斯环绕、空间音效、高频激励器':'ハースワイド、空間効果、高域エキサイター','前瞻限幅器、等响度补偿':'先読みリミッター、ラウドネス補正',
    '多格式插件支持':'複数形式のプラグイン','Windows 桌面版提供 4 槽 × 5 级插入点，支持 VST3、CLAP 与 VST2，32 位插件可经位桥隔离。Linux 插件宿主支持范围以当前发行版本为准。':'Windows デスクトップ版は 4 スロット × 5 段の挿入位置で VST3、CLAP、VST2 をサポートし、32-bit プラグインは分離ブリッジで動作します。Linux 版のホスト対応状況は各リリースで確認してください。','5 级阶段插入：Pre-DSP / Pre-Vendor / Post-Vendor / Post-Reverb / Post-Limiter':'5 つの挿入位置：Pre-DSP / Pre-Vendor / Post-Vendor / Post-Reverb / Post-Limiter','挂载即旁路，解旁路才进链':'読み込み時はバイパス状態','自动扫描、分类管理、厂商分组':'自動スキャン、分類、メーカー別表示',
    'EEL2 实时可编程 DSP':'EEL2 リアルタイム DSP','内置专业 IDE，支持 @init、@slider、@block、@sample 四段独立解析。实时编译，即时生效。兼容官方模板，自带内置手册。':'@init、@slider、@block、@sample に対応する IDE を内蔵。リアルタイムでコンパイル・適用でき、テンプレートとマニュアルも利用できます。','双栏现代 IDE 界面':'2 ペイン IDE','参数滑块自动生成':'パラメーターの自動スライダー','脚本库管理与分类':'スクリプトライブラリと分類','EqualizerAPO 极简转换':'EqualizerAPO 変換',
    'MilkDrop 实时可视化':'MilkDrop リアルタイム可視化','viz-description':'音楽を映像で表現します。MilkDrop 風の音声反応ビジュアルに加え、スペクトラム、波形、マルチチャンネルメーターで再生と処理の状態を確認できます。','viz-feature-milkdrop':'MilkDrop 風の音声反応プリセット','viz-feature-bridge':'ネイティブフォールバックと projectM ブリッジの対応はリリース構成によって異なります','让音乐拥有可见的形状。AuraDSP 集成 MilkDrop 预设视觉体验，并提供频谱、波形与多声道电平监看，让播放反馈与处理状态一目了然。':'音楽を映像で表現します。MilkDrop 風の音声反応ビジュアルに加え、スペクトラム、波形、マルチチャンネルメーターで再生と処理の状態を確認できます。','MilkDrop 音频响应式预设画面':'音声に反応する MilkDrop プリセット','实时频谱与波形视图':'リアルタイムスペクトラムと波形','多声道及处理链节点电平':'マルチチャンネルと各段のメーター','切换预设，呈现不同视觉风格':'プリセットを切り替えて映像スタイルを変更',
    '丰富音频资源库':'オーディオリソースライブラリ','卷积混响所需的脉冲响应、耳机校准 VDC 数据、EEL2 示例脚本、MilkDrop 预设与随包 CLAP 插件。统一资源管理，六道门卫校验，防崩溃与内存溢出。':'コンボリューション用 IR、ヘッドホン補正 VDC、EEL2 サンプル、MilkDrop プリセット、同梱 CLAP プラグインを検証付きのリソース管理で提供します。','Convolver IR 资源库':'Convolver IR ライブラリ','MilkDrop 预设与 CLAP 插件':'MilkDrop プリセットと CLAP プラグイン','VDC 耳机空间校正数据':'VDC ヘッドホン補正データ','Liveprog 脚本示例库':'Liveprog スクリプト例','资源包独立版本线发行':'個別バージョンのリソースパック',
    'docs-open':'マニュアルを開く','文档中心':'ドキュメント','从入门到精通':'使い始めから活用まで','使用手册、开发指南与常见问题解答。':'ユーザーガイド、開発ガイド、よくある質問。','使用手册':'ユーザーガイド','快速上手 AuraDSP，了解界面布局、效果器配置、预设管理、插件使用等核心功能。':'AuraDSP の画面、エフェクト、プリセット、プラグインホストの基本を紹介します。','快速入门指南':'クイックスタート','界面导览':'画面の見方','效果器详解':'エフェクト概要','预设与会话':'プリセットとセッション','插件宿主使用':'プラグインホストの使い方','音频路由配置':'オーディオルーティング','EEL2 代码开发手册':'EEL2 開発ガイド','学习 EEL2 脚本语言，编写自定义实时 DSP 处理逻辑。从基础语法到高级技巧。':'EEL2 スクリプトでリアルタイム DSP を作成します。基本構文から実践的な使い方まで解説します。','EEL2 语法基础':'EEL2 言語の基礎','@init / @slider / @block / @sample':'@init / @slider / @block / @sample','内置函数与寄存器':'組み込み関数とレジスター','示例脚本分析':'スクリプト例','调试与优化':'デバッグと最適化','JSFX 兼容指南':'JSFX 互換性','常见问题':'よくある質問','安装、配置、使用中可能遇到的问题及解决方案。':'インストール、設定、使い方に関する質問。','支持哪些平台？':'対応プラットフォームは？','Android 必须 Root 吗？':'Android には Root が必要ですか？','如何安装插件？':'プラグインをインストールするには？','EEL2 脚本如何调试？':'EEL2 スクリプトをデバッグするには？','Linux 有图形界面吗？':'Linux に GUI はありますか？','查看全部 FAQ →':'FAQ をすべて見る →','更多资源':'その他のリソース','完整文档仓库':'ドキュメント一覧','更新日志':'リリースノート','社区讨论':'コミュニティ',
    '获取 AuraDSP':'AuraDSP を入手','下载与安装':'ダウンロードとインストール','选择适合你的平台，开始音频处理之旅。':'プラットフォームを選択して利用を開始します。','支持 Windows 10 / 11（64位）。包含安装向导与便携版。':'Windows 10 / 11（64-bit）。インストーラーとポータブル版。','下载安装包':'インストーラーをダウンロード','系统要求':'システム要件','支持 Ubuntu 20.04+、Fedora、Arch。提供 deb、AppImage 与 tar.gz。':'Ubuntu 20.04+、Fedora、Arch に対応。deb、AppImage、tar.gz を提供。','选择包格式':'パッケージを選択','插件宿主：VST3 / CLAP / VST2（原生 64 位 .so）':'プラグインホスト：VST3 / CLAP / VST2（ネイティブ 64-bit .so）','安装指南':'インストールガイド','Android 提供免 Root（普通独占 / Shizuku / 系统全局）与 Root（经典模块 / 增强按应用）双形态；App v0.1.0，Root 模块独立版本线首版 v0.1.0。':'Android は Rootless（通常独占 / Shizuku / システム全域）と Root（クラシックモジュール / 拡張アプリ別）の両形態を提供します。アプリは v0.1.0、Root モジュールは独立バージョン線の初版 v0.1.0 です。','Android 提供免 Root（普通独占 / Shizuku / 系统全局）与 Root（经典模块 / 增强按应用）双形态；App v0.1.0，Root 模块独立版本线首版 v0.1.0。':'Android は Rootless（通常独占 / Shizuku / システム全域）と Root（クラシックモジュール / 拡張アプリ別）の両形態を提供します。アプリは v0.1.0、Root モジュールは独立バージョン線の初版 v0.1.0 です。','获取 APK / 模块':'APK / モジュールを入手','安装说明':'インストール方法','资源包':'リソースパック','卷积混响 IR、VDC 校准数据、EEL2 脚本示例。首次使用建议下载。':'コンボリューション IR、VDC 補正データ、EEL2 スクリプト例。初回利用時におすすめです。','下载资源包':'リソースをダウンロード','开源与贡献':'オープンソースと貢献','AuraDSP 采用 GPL-3.0 许可。源代码、文档与问题反馈均在 GitHub 维护。':'AuraDSP は GPL-3.0 ライセンスです。ソース、ドキュメント、課題管理は GitHub で公開しています。','源代码仓库':'ソースコード','提交问题':'問題を報告','所有版本':'すべてのリリース','系统级音频处理引擎 · GPL-3.0':'システムレベルのオーディオ処理エンジン · GPL-3.0','© 2026 AuraDSP Project. 保留所有权利。':'© 2026 AuraDSP Project. All rights reserved.','AuraDSP 首页':'AuraDSP ホーム','关闭文档':'ドキュメントを閉じる',
    '进度':'ロードマップ','即将发布':'近日公開','研究版':'研究版','模块可用':'モジュール利用可能','可用':'利用可能','开发中':'開発中','Rootless 可用':'Rootless 利用可能','Android Root':'Android Root','Android Rootless':'Android Rootless',
    'Windows + Linux 即将发布 · Android 全模式可用':'Windows + Linux 近日公開 · Android 全モード利用可能',
    'Windows 与 Linux 即将发布，Android Rootless / Root（经典 + 增强）全模式可用。集成 24 个效果单元、VST3 / CLAP / VST2 插件宿主（Windows 32 位经位桥）、EEL2 实时可编程脚本，使用统一处理链。':'Windows と Linux は近日公開予定で、Android の Rootless / Root（クラシック + 拡張）全モードが利用可能です。24 種のエフェクト、VST3 / CLAP / VST2 プラグインホスト（Windows 32-bit はビットブリッジ経由）、EEL2 リアルタイムスクリプトを一つの処理チェーンで利用できます。',
    '开发进度':'開発状況','即将发布，与开发中':'近日公開と開発中',
    '发布状态与开发中里程碑分开标注，具体能力以发行说明与源码为准。':'公開状態と開発中のマイルストーンを分けて表示します。詳細はリリースノートとソースを参照してください。',
    'Android 路线阶段':'Android ロードマップの段階',
    '基础壳层':'基礎シェル','HAL 单核统一':'HAL 単一コア統合','运行时底座':'ランタイム基盤','播放捕获':'再生キャプチャ','远期路线':'長期ロードマップ',
    '已完成':'完了','规划中（并行）':'計画中（並行）','进行中':'進行中','规划中':'計画中',
    '桌面版即将发布':'デスクトップ版近日公開',
    'Windows 与 Linux 共用同一引擎与界面，首个正式版 v0.1.0 即将发布。':'Windows と Linux は同じエンジンと UI を共有し、最初の正式版 v0.1.0 は近日公開予定です。',
    'Windows：安装向导与便携版':'Windows：インストーラーとポータブル版',
    'Linux：deb、AppImage 与 tar.gz':'Linux：deb、AppImage、tar.gz',
    '24 效果单元、插件宿主、EEL2 IDE 与资源包':'24 種のエフェクト、プラグインホスト、EEL2 IDE、リソースパック',
    'Android Root 形态':'Android Root の形態',
    'Root 经典经 AIDL effects HAL 接入系统音频（KernelSU / Magisk 模块 v0.1.0，独立版本线）；Root 增强经 root 守护进程按应用名单 per-session attach，App 退后台冻结期仍保持处理。两种形态均已真机验收，支持多声道与多采样率，参数通道、会话真值遥测与反向上行已打通。':'Root クラシックは AIDL effects HAL 経由でシステム音声に接続します（KernelSU / Magisk モジュール v0.1.0、独立バージョン線）。Root 拡張は root デーモンが対象アプリ一覧へセッション単位で attach し、アプリがバックグラウンドで凍結中も処理を維持します。両形態とも実機検証済みで、マルチチャンネル / マルチレート、パラメーター同期、セッション真値テレメトリー、逆方向テレメトリーに対応します。',
    'Root 经典：session 0 全局处理，重启后保持':'Root クラシック：session 0 でシステム全域処理、再起動後も維持',
    'Root 增强：按应用直通 / 处理名单，无需常驻 UI':'Root 拡張：アプリ別ルーティング / 処理リスト、常駐 UI 不要',
    '电平 / 频谱反向上行与参数同步':'レベル / スペクトラムの逆方向テレメトリーとパラメーター同期',
    '应用内会话级处理，无需 Root：普通独占、Shizuku 按应用、系统全局 DynamicsProcessing 三种模式均已可用。':'Root 不要のアプリ内セッション処理です。通常独占、Shizuku アプリ別、システム全域 DynamicsProcessing の 3 モードが利用可能です。',
    '普通独占：媒体压零 + 通知/闹钟流输出':'通常独占：メディアを 0 にし通知/アラームストリームで出力',
    'Shizuku 按应用名单处理':'Shizuku によるアプリ別キャプチャ',
    '系统全局模式与歌词同步已接入':'システム全域モードと歌詞同期に対応',
    '双形态切换、发布工程化与 USB DAC 直通。':'2 形態の切り替え、リリース整備、USB DAC パススルー。',
    'M-A4 双形态无感切换（Root 增强 per-app 已落地，余产品化）':'M-A4 2 形態のシームレス切り替え（Root 拡張 per-app は実装済み、残りは製品化）',
    'M-A5 多 OEM 模块与签名发布（AAB / Play）':'M-A5 複数 OEM モジュールと署名リリース（AAB / Play）',
    'M-A6 USB DAC 直通输出（接口预留）':'M-A6 USB DAC パススルー出力（インターフェース予約）',
    '里程碑随开发推进更新，以仓库提交与发行说明为准。':'マイルストーンは開発に合わせて更新されます。リポジトリのコミットとリリースノートを参照してください。',
    '阅读开发路线':'ロードマップを読む',
    'AuraDSP 覆盖 Windows、Linux 与 Android。Windows 支持系统音频和插件工作流，Linux 以 PulseAudio（PipeWire 兼容）实现虚拟声卡 / 内核回环与 ALSA 专家直连；Android 提供 Rootless（普通独占 / Shizuku / 系统全局）与 Root（经典模块全局 / 增强按应用）两种形态，均已可用，并接入歌词同步与播放检测。':'AuraDSP は Windows、Linux、Android に対応します。Windows はシステム音声とプラグイン、Linux は PulseAudio（PipeWire 互換）による仮想シンク / カーネルループバックと ALSA エキスパート直結を提供します。Android は Rootless（通常独占 / Shizuku / システム全域）と Root（クラシックモジュール全域 / 拡張アプリ別）の両形態が利用可能で、歌詞同期と再生検出にも対応します。',
    'Windows 与 Linux 桌面版提供 4 槽 × 5 级插入点，支持 VST3、CLAP 与 VST2；Windows 上 32 位插件经 plugin_host_x86 位桥隔离加载。':'Windows と Linux のデスクトップ版は 5 段に計 4 スロットを提供し、VST3、CLAP、VST2 に対応します。Windows では 32-bit プラグインを plugin_host_x86 ビットブリッジで分離読み込みします。',
    'Android 提供免 Root（普通独占 / Shizuku / 系统全局）与 Root（经典模块 / 增强按应用）双形态；App v0.1.0，Root 模块独立版本线首版 v0.1.0。':'Android は Rootless（通常独占 / Shizuku / システム全域）と Root（クラシックモジュール / 拡張アプリ別）の両形態を提供します。アプリは v0.1.0、Root モジュールは独立バージョン線の初版 v0.1.0 です。',
    'Rootless：普通独占 / Shizuku / 系统全局':'Rootless：通常独占 / Shizuku / システム全域',
    'Root 形态：经典 AIDL HAL 全局 / 增强 per-app 守护进程':'Root 形態：クラシック AIDL HAL 全域 / 拡張 per-app デーモン',
    '控制端：APK + KSU / Magisk 模块；歌词同步需通知使用权':'制御：APK + KSU / Magisk モジュール。歌詞同期には通知アクセスが必要です',
    '平台能力与状态':'プラットフォーム対応状況','Android 开发进度':'Android 開発状況','Rootless 開発中':'Rootless 利用可能',
    '音源 / 设备':'音源 / デバイス','信号整形':'信号整形','前级与门限':'プリアンプ / ゲート','音色与空间':'音色と空間','主输出':'マスター出力',
    '排序可调':'並べ替え可能','效果按实时音频路径串接，支持在处理链中调整顺序。':'エフェクトはリアルタイムの音声経路に沿って接続され、チェーン内で順序を変更できます。','独立资源版本线':'独立したリソースバージョン線',
    '24 个效果单元清单':'24 個のエフェクトユニット一覧','24 个处理单元':'24 個の処理ユニット','前级整形':'前段整形','经典算法链':'クラシックアルゴリズムチェーン','后级与空间':'後段と空間',
    '12 · 11 级可重排':'12 · 11 段並べ替え可','每级独立启停':'各段を個別にオン・オフ',
    '噪声门':'ノイズゲート','齿音消除':'ディエッサー','独立滤波':'独立フィルター','低音单声道':'低音モノラル','低频搁架':'低域シェルフ','动态均衡':'ダイナミック EQ','心理声学低音':'心理音響ベース',
    '电子管模拟':'真空管エミュレーション','低音增强':'低音強化','图形均衡':'グラフィック EQ','动态压限器':'コンプレッサー','任意响应 EQ':'任意応答 EQ','卷积':'コンボリューション',
    'DDC 空间校正':'DDC 空間補正','EEL2 脚本':'EEL2 スクリプト','串扰消除':'クロスフィード','立体声展宽':'ステレオワイドニング','混响':'リバーブ','输出级 · 增益与限幅':'出力段 · ゲインとリミッター',
    '哈斯环绕':'ハースサラウンド','空间音效':'空間エフェクト','激励器':'エキサイター','多声道混响':'マルチチャンネルリバーブ','等响度补偿':'ラウドネス補正',
    '共 24 个处理单元：前级 7 个自研单元，经典算法链 12 级（其中 11 级可重排），后级 5 个自研单元。':'合計 24 の処理ユニット：前段 7 ユニット、クラシックチェーン 12 段（うち 11 段は並べ替え可能）、後段 5 ユニット。',
    '12 个自研单元 + 12 级经典算法链':'自社開発 12 ユニット + クラシックチェーン 12 段','经典链 12 级中 11 级可自由重排，输出级固定收尾':'クラシックチェーン 12 段のうち 11 段は自由に並べ替え可能で、出力段は末尾に固定',
    '每级独立旁路，参数立即生效':'各段を独立にバイパスでき、パラメーターは即時反映','插件 4 槽 × 5 级插入点另计':'プラグインは 5 段 × 4 スロットで別枠',
    '上一个界面':'前の画面','下一个界面':'次の画面',
    '卷积混响 IR、VDC 校准数据、EEL2 脚本、MilkDrop 预设、CLAP 插件与 AutoEQ 耳机曲线入口。首次使用建议下载。':'コンボリューション IR、VDC 補正データ、EEL2 スクリプト、MilkDrop プリセット、CLAP プラグイン、AutoEQ ヘッドホンカーブへの入口。初回利用時にダウンロードを推奨します。',
    'AutoEQ 耳机曲线库':'AutoEQ ヘッドホンカーブ','第三方':'外部','GraphicEQ · 任意响应 EQ 导入':'GraphicEQ · 任意応答 EQ へ読み込み','打开 AutoEQ':'AutoEQ を開く'
  }
};

function initLanguage() {
  const switcher = document.querySelector('[data-language-switcher]');
  if (!switcher) return;
  const trigger = switcher.querySelector('[data-language-trigger]');
  const menu = switcher.querySelector('[data-language-menu]');
  const current = switcher.querySelector('[data-language-current]');
  const options = [...switcher.querySelectorAll('[data-language-option]')];
  const languageNames = { 'zh-CN': '中文', en: 'English', ja: '日本語' };
  const saved = localStorage.getItem('auradsp-site-language');
  const initial = ['zh-CN', 'en', 'ja'].includes(saved) ? saved : 'zh-CN';
  const originalText = new WeakMap();
  const originalAttributes = new WeakMap();

  function applyLanguage(locale) {
    const map = TRANSLATIONS[locale === 'ja' ? 'ja' : 'en'];
    const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
    const textNodes = [];
    while (walker.nextNode()) textNodes.push(walker.currentNode);
    textNodes.forEach((node) => {
      if (node.parentElement.closest('script, style, [data-language-switcher], .doc-dialog-content, .doc-page-content')) return;
      if (!originalText.has(node)) originalText.set(node, node.nodeValue);
      const original = originalText.get(node);
      const trimmed = original.trim();
      if (!trimmed) return;
      const key = node.parentElement?.dataset.i18nKey;
      const translated = locale === 'zh-CN' ? trimmed : (map[key] || map[trimmed] || trimmed);
      node.nodeValue = original.replace(trimmed, translated);
    });
    document.querySelectorAll('[aria-label], [alt], [title]').forEach((element) => {
      for (const name of ['aria-label', 'alt', 'title']) {
        if (!element.hasAttribute(name)) continue;
        if (!originalAttributes.has(element)) originalAttributes.set(element, {});
        const stored = originalAttributes.get(element);
        if (!(name in stored)) stored[name] = element.getAttribute(name);
        const original = stored[name];
        const key = element.dataset.i18nKey;
        element.setAttribute(name, locale === 'zh-CN' ? original : (map[key] || map[original] || original));
      }
    });
    document.querySelectorAll('[data-i18n-key]').forEach((element) => {
      const key = element.dataset.i18nKey;
      if (key === 'viz-description' || key === 'viz-feature-milkdrop' || key === 'viz-feature-bridge') {
        const values = {
          'viz-description': {
            'zh-CN': '让音乐拥有可见的形状。AuraDSP 提供 MilkDrop 风格的音频响应式视觉体验，并提供频谱、波形与多声道电平监看，让播放反馈与处理状态一目了然。',
            en: map['viz-description'],
            ja: '音楽を映像で表現します。MilkDrop 風の音声反応ビジュアルに加え、スペクトラム、波形、マルチチャンネルメーターで再生と処理の状態を確認できます。'
          },
          'viz-feature-milkdrop': {
            'zh-CN': 'MilkDrop 风格音频响应式预设',
            en: map['viz-feature-milkdrop'],
            ja: 'MilkDrop 風の音声反応プリセット'
          },
          'viz-feature-bridge': {
            'zh-CN': '原生回退与 projectM 桥接能力按发行构建提供',
            en: map['viz-feature-bridge'],
            ja: 'ネイティブフォールバックと projectM ブリッジの対応はリリース構成によって異なります'
          }
        };
        element.textContent = values[key][locale];
      }
    });
    const metaTranslations = {
      title: {
        zh: 'AuraDSP — 系统级音频处理引擎',
        en: 'AuraDSP — System-level audio processing engine',
        ja: 'AuraDSP — システムレベルのオーディオ処理エンジン'
      },
      description: {
        zh: 'AuraDSP — 系统级音频处理引擎。Windows 与 Linux 即将发布，Android Rootless / Root 全模式可用。提供 DSP、插件、EEL2 实时脚本与 MilkDrop 风格可视化。',
        en: 'AuraDSP — System-level audio processing. Windows and Linux are coming soon; Android Rootless and Root modes are all available. DSP, plug-ins, real-time EEL2 scripting, and MilkDrop-style visualization.',
        ja: 'AuraDSP — システムレベルのオーディオ処理エンジン。Windows と Linux は近日公開予定で、Android の Rootless / Root 全モードが利用可能です。DSP、プラグイン、EEL2 リアルタイムスクリプト、MilkDrop 風の可視化に対応。'
      }
    };
    document.querySelectorAll('[data-i18n-meta]').forEach((element) => {
      const key = element.dataset.i18nMeta;
      const values = metaTranslations[key];
      if (!values) return;
      element.setAttribute('content', values[locale === 'en' ? 'en' : locale === 'ja' ? 'ja' : 'zh']);
      if (element.tagName === 'TITLE') element.textContent = values[locale === 'en' ? 'en' : locale === 'ja' ? 'ja' : 'zh'];
    });
    document.documentElement.lang = locale;
    current.textContent = languageNames[locale];
    options.forEach((option) => {
      const selected = option.dataset.languageOption === locale;
      option.setAttribute('aria-selected', String(selected));
      option.tabIndex = selected ? 0 : -1;
    });
    switcher.querySelector('#language-switcher-label')?.replaceChildren(document.createTextNode(locale === 'en' ? 'Language' : locale === 'ja' ? '言語' : '语言'));
    document.querySelectorAll('.primary-nav').forEach((nav) => nav.setAttribute('aria-label', locale === 'en' ? 'Primary navigation' : locale === 'ja' ? 'メインナビゲーション' : '主导航'));
    document.querySelectorAll('[data-menu-toggle] .visually-hidden').forEach((label) => {
      const isOpen = document.querySelector('[data-menu-toggle]')?.getAttribute('aria-expanded') === 'true';
      const labels = locale === 'en'
        ? ['Open navigation menu', 'Close navigation menu']
        : locale === 'ja'
          ? ['ナビゲーションを開く', 'ナビゲーションを閉じる']
          : ['打开导航菜单', '关闭导航菜单'];
      label.textContent = labels[Number(isOpen)];
    });
    document.querySelectorAll('.brand').forEach((brand) => brand.setAttribute('aria-label', locale === 'en' ? 'AuraDSP home' : locale === 'ja' ? 'AuraDSP ホーム' : 'AuraDSP 首页'));
    const close = document.querySelector('[data-doc-close]');
    if (close) close.setAttribute('aria-label', locale === 'en' ? 'Close document' : locale === 'ja' ? 'ドキュメントを閉じる' : '关闭文档');
    const backToTop = document.querySelector('[data-back-to-top]');
    if (backToTop) {
      const backToTopLabel = locale === 'en' ? 'Back to top' : locale === 'ja' ? '先頭に戻る' : '回到开头';
      backToTop.setAttribute('aria-label', backToTopLabel);
      backToTop.setAttribute('title', backToTopLabel);
    }
    localStorage.setItem('auradsp-site-language', locale);
    document.dispatchEvent(new CustomEvent('site-language-change'));
  }

  function closeMenu(returnFocus = false) {
    menu.hidden = true;
    trigger.setAttribute('aria-expanded', 'false');
    if (returnFocus) trigger.focus();
  }

  function openMenu() {
    menu.hidden = false;
    trigger.setAttribute('aria-expanded', 'true');
    const selected = options.find((option) => option.dataset.languageOption === document.documentElement.lang) || options[0];
    options.forEach((option) => { option.tabIndex = option === selected ? 0 : -1; });
    selected.focus();
  }

  trigger.addEventListener('click', () => menu.hidden ? openMenu() : closeMenu());
  options.forEach((option, index) => {
    option.addEventListener('click', () => {
      applyLanguage(option.dataset.languageOption);
      closeMenu(true);
    });
    option.addEventListener('keydown', (event) => {
      let nextIndex = null;
      if (event.key === 'ArrowDown') nextIndex = (index + 1) % options.length;
      if (event.key === 'ArrowUp') nextIndex = (index - 1 + options.length) % options.length;
      if (event.key === 'Home') nextIndex = 0;
      if (event.key === 'End') nextIndex = options.length - 1;
      if (nextIndex !== null) {
        event.preventDefault();
        options.forEach((item, i) => { item.tabIndex = i === nextIndex ? 0 : -1; });
        options[nextIndex].focus();
      } else if (event.key === 'Escape') {
        event.preventDefault();
        closeMenu(true);
      }
    });
  });
  document.addEventListener('click', (event) => {
    if (!switcher.contains(event.target)) closeMenu();
  });
  document.addEventListener('keydown', (event) => {
    if (event.key === 'Escape' && !menu.hidden) closeMenu(true);
  });
  applyLanguage(initial);
}

// ==========================================
// 初始化
// ==========================================

function initSite() {
  document.documentElement.classList.add('js');
  try {
    initHeroCanvas();
  } catch (e) {
    console.warn('Hero canvas init failed:', e);
  }
  try {
    initShowcase();
  } catch (e) {
    console.warn('Showcase init failed:', e);
  }
  initNavigation();
  initBackToTop();
  initCardTilt();
  if (document.body.dataset.page === 'docs') initDocsPage();
  else initDocumentReader();
  initLanguage();
  initRevealAnimations();
}

if (document.readyState === 'loading') {
  document.addEventListener('DOMContentLoaded', initSite);
} else {
  initSite();
}
