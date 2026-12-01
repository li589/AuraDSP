/* ==========================================
   AuraDSP 产品官网 - 新交互层
   ========================================== */

import * as THREE from '../vendor/three/three.module.min.js';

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

  function startAutoplay() {
    stopAutoplay();
    if (reducedMotion.matches || document.hidden) return;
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
      label.textContent = open ? '关闭导航菜单' : '打开导航菜单';
    }
  }

  if (menuToggle && nav) {
    menuToggle.addEventListener('click', () => {
      const isOpen = nav.getAttribute('aria-expanded') !== 'true';
      setMenu(isOpen);
    });

    nav.addEventListener('click', (event) => {
      if (event.target.closest('a')) {
        setMenu(false);
      }
    });

    document.addEventListener('keydown', (event) => {
      if (event.key === 'Escape') {
        setMenu(false);
      }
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
      link.setAttribute('aria-current', isActive ? 'page' : 'false');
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
  initCardTilt();
  initRevealAnimations();
}

if (document.readyState === 'loading') {
  document.addEventListener('DOMContentLoaded', initSite);
} else {
  initSite();
}
