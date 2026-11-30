import {
  chapters,
  clamp,
  lerp,
  chapterPosition,
  narrativePhase,
  getChapterIndex,
} from './chapters.mjs';
import { ProductRenderer } from './renderer.mjs';

const $ = (selector) => document.querySelector(selector);
const $$ = (selector) => [...document.querySelectorAll(selector)];
const canvas = $('#product-canvas');
const stage = $('#product-stage');
const dragSurface = $('#drag-surface');
const controls = $('#chapter-controls');
const reduceQuery = matchMedia('(prefers-reduced-motion: reduce)');
const state = {
  index: 0,
  progress: 0,
  overall: 0,
  reduced: reduceQuery.matches,
  lowPower: Boolean(navigator.connection?.saveData || navigator.deviceMemory <= 2),
  explosion: 0,
  signalFlow: true,
  playing: false,
  pin: null,
  hover: null,
};

let distance = 1;
let renderedChapter = -1;
let jumpAnimation = null;
let lastTick = 0;
let drag = null;
let pinchDistance = 0;
const pointers = new Map();

const renderer = new ProductRenderer(canvas, {
  onReady() {
    stage.dataset.renderer = 'webgl';
    stage.classList.add('is-webgl-ready');
    dragSurface.removeAttribute('inert');
    dragSurface.dataset.interactive = 'true';
    $('#loading-status').classList.add('ready');
    $('#webgl-error').hidden = true;
    $('#render-label-text').textContent = '实时 3D';
    queueMicrotask(renderControls);
  },
  onError(error) {
    stage.dataset.renderer = 'static';
    stage.classList.remove('is-webgl-ready');
    dragSurface.setAttribute('inert', '');
    dragSurface.dataset.interactive = 'false';
    $('#loading-status').classList.add('ready');
    $('#webgl-error').hidden = false;
    $('#render-label-text').textContent = '静态预览';
    canvas.dataset.error = error instanceof Error ? error.message : String(error);
    queueMicrotask(renderControls);
  },
});

const iconArrow = '<span class="action-arrow" aria-hidden="true">↗</span>';
const segment = (items, action, selected) => `<div class="segmented">${items.map(([id, label]) => `<button type="button" data-action="${action}" data-value="${id}" aria-pressed="${String(id) === String(selected)}">${label}</button>`).join('')}</div>`;
const zoomControls = '<div class="control-row zoom-row"><span class="control-caption">视角</span><div class="zoom-controls" role="group" aria-label="缩放控制"><button type="button" data-action="zoom-out" aria-label="缩小三维视图">−</button><button type="button" data-action="reset-view" aria-label="重置三维视角">重置</button><button type="button" data-action="zoom-in" aria-label="放大三维视图">+</button></div></div>';
const flowControl = '<button class="flow-button" type="button" data-action="flow" aria-label="信号流动" aria-pressed="true"><span class="flow-indicator" aria-hidden="true"></span><span data-flow-label>暂停信号</span></button>';

function createNavigation() {
  $('#chapter-rail').innerHTML = chapters.map((chapter, index) => `<button class="chapter-point" type="button" data-jump="${index}" aria-label="第 ${chapter.num} 章：${chapter.name}"><span class="rail-tooltip">${chapter.short}</span><span class="rail-number">${chapter.num}</span><span class="chapter-tick" aria-hidden="true"></span></button>`).join('');
  $('#timeline').innerHTML = chapters.map((chapter, index) => `<button class="timeline-segment" type="button" data-jump="${index}" aria-label="前往第 ${chapter.num} 章：${chapter.name}"></button>`).join('');
}

function renderControls() {
  const chapter = chapters[state.index];
  const active = document.activeElement;
  const focusAction = active instanceof HTMLElement && controls.contains(active) ? active.dataset.action : null;
  const focusValue = focusAction ? active.dataset.value : null;
  const replaceControls = (html) => {
    controls.innerHTML = html;
    if (!focusAction) return;
    const next = $$('[data-action]').find((element) => element.dataset.action === focusAction && (!focusValue || element.dataset.value === focusValue));
    (next || controls).focus({ preventScroll: true });
  };
  if (stage.dataset.renderer !== 'webgl') {
    $('#hotspots').innerHTML = '';
    replaceControls(state.index === chapters.length - 1
      ? `<a class="primary-action" href="https://github.com/li589/AuraDSP" target="_blank" rel="noopener noreferrer"><span>查看 GitHub</span>${iconArrow}</a><button class="reset-control" type="button" data-action="replay">重新播放 ↺</button>`
      : '<p class="control-placeholder">当前为静态预览，可使用章节导航继续浏览。</p>');
    return;
  }
  if (state.index === 0) {
    replaceControls(`<button class="primary-action" type="button" data-action="inside" aria-label="内部视图" aria-pressed="false"><span data-inside-label>进入内部</span>${iconArrow}</button>${flowControl}${zoomControls}<button class="reset-control" type="button" data-action="reset-view">重置视角 ↺</button>`);
  } else if (chapter.spots.length) {
    replaceControls(`<p class="control-caption"><span>检查部件</span><span>${String(chapter.spots.length).padStart(2, '0')} POINTS</span></p>${segment(chapter.spots.map((spot) => [spot.id, spot.name]), 'focus', '')}${flowControl}${zoomControls}<button class="reset-control" type="button" data-action="reset-view">重置视角 ↺</button>`);
  } else {
    replaceControls(`<a class="primary-action" href="https://github.com/li589/AuraDSP" target="_blank" rel="noopener noreferrer"><span>查看 GitHub</span>${iconArrow}</a>${flowControl}${zoomControls}<button class="reset-control" type="button" data-action="replay">重新播放 ↺</button>`);
  }
  syncControls();
}

function syncControls() {
  $$('[data-action="focus"]').forEach((button) => button.setAttribute('aria-pressed', button.dataset.value === state.pin));
  const inside = $('[data-action="inside"]');
  if (inside) {
    inside.setAttribute('aria-pressed', String(state.explosion > 50));
    $('[data-inside-label]').textContent = state.explosion > 50 ? '回到外形' : '进入内部';
  }
  const flow = $('[data-action="flow"]');
  if (flow) {
    flow.setAttribute('aria-pressed', String(state.signalFlow));
    $('[data-flow-label]').textContent = state.signalFlow ? '暂停信号' : '继续信号';
  }
  $$('.hotspot').forEach((button) => button.setAttribute('aria-pressed', button.dataset.spot === state.pin));
}

function enterChapter(index) {
  const focusedSpot = document.activeElement?.classList.contains('hotspot') ? document.activeElement.dataset.spot : null;
  state.pin = null;
  state.hover = null;
  renderer.resetOrbit();
  dragSurface.classList.remove('is-dragging');
  $('#inspection-note').hidden = true;
  const chapter = chapters[index];
  $('#chapter-number').textContent = chapter.num;
  $('#figure-number').textContent = chapter.num;
  $('#chapter-name').textContent = chapter.name;
  $('#chapter-title').innerHTML = chapter.title.map((line) => `<span>${line}</span>`).join('');
  $('#chapter-description').textContent = chapter.description;
  $('#chapter-tag').textContent = chapter.tag;
  $('#interaction-hint').innerHTML = `<span class="hint-symbol" aria-hidden="true">↔</span><span>${chapter.hint}</span>`;
  $('#next-label').innerHTML = index === chapters.length - 1 ? '重新播放<span class="footer-sub">BACK TO THE START</span>' : '下一章<span class="footer-sub">CONTINUE THE STORY</span>';
  $('#next-chapter').setAttribute('aria-label', index === chapters.length - 1 ? '重新播放' : `前往第 ${chapters[index + 1].num} 章`);
  $('#pointer-hint').innerHTML = '拖拽旋转 <span>↔</span>';
  dragSurface.setAttribute('aria-label', '三维信号链。拖拽或使用方向键旋转，使用加减键缩放。');
  $('#hotspots').innerHTML = chapter.spots.map((spot) => `<button class="hotspot" type="button" data-spot="${spot.id}" aria-label="检查${spot.name}" aria-pressed="false"><span class="hotspot-dot"></span><span class="hotspot-line"></span><span class="hotspot-label">${spot.name}</span></button>`).join('');
  $$('.chapter-point').forEach((button, buttonIndex) => {
    if (buttonIndex === index) button.setAttribute('aria-current', 'step');
    else button.removeAttribute('aria-current');
  });
  $$('.timeline-segment').forEach((button, buttonIndex) => {
    if (buttonIndex === index) button.setAttribute('aria-current', 'step');
    else button.removeAttribute('aria-current');
  });
  $$('.primary-nav button').forEach((button) => {
    const selected = index < 2 ? button.dataset.jump === '0' : index < 9 ? button.dataset.jump === '2' : button.dataset.jump === '9';
    if (selected) button.setAttribute('aria-current', 'page');
    else button.removeAttribute('aria-current');
  });
  canvas.setAttribute('aria-label', `AuraDSP 三维信号链：${chapter.name}。${chapter.description}`);
  renderControls();
  if (focusedSpot) {
    const next = $(`.hotspot[data-spot="${focusedSpot}"]`);
    (next || controls).focus({ preventScroll: true });
  }
  $('#announcer').textContent = `第 ${chapter.num} 章，共 10 章。${chapter.name}。`;
  const hash = `#chapter-${chapter.num}`;
  if (location.hash !== hash) history.replaceState(null, '', hash);
  renderedChapter = index;
}

function measure() {
  distance = Math.max(1, ($('#scroll-track').offsetHeight - innerHeight) / chapters.length);
  renderer.resize();
}

function readScroll() {
  const position = chapterPosition(scrollY, distance);
  Object.assign(state, position);
  if (state.index !== renderedChapter) enterChapter(state.index);
  document.body.dataset.chapter = state.index + 1;
  document.body.dataset.phase = narrativePhase(state.progress);
  $$('.timeline-segment').forEach((button, index) => {
    button.style.setProperty('--fill', index < state.index ? 1 : index === state.index ? state.progress : 0);
  });
  $('#overall-progress').textContent = `${Math.round(state.overall * 100)}%`;
}

function stopPresentation() {
  if (!state.playing) return;
  state.playing = false;
  $('#presentation').setAttribute('aria-pressed', 'false');
  $('.presentation-label').textContent = '播放讲解';
}

function jump(index, progress = 0.5) {
  stopPresentation();
  const target = (clamp(index, 0, chapters.length - 1) + progress) * distance;
  if (state.reduced) {
    window.scrollTo({ top: target, behavior: 'instant' });
    readScroll();
    return;
  }
  jumpAnimation = { from: scrollY, to: target, elapsed: 0, duration: Math.abs(target - scrollY) > distance * 1.5 ? 1.05 : 0.8 };
}

function replay() {
  stopPresentation();
  jumpAnimation = null;
  Object.assign(state, { explosion: 0, signalFlow: true, pin: null, hover: null });
  renderer.reset();
  window.scrollTo({ top: 0, behavior: 'instant' });
  readScroll();
  renderControls();
}

function showNote(spot) {
  const note = $('#inspection-note');
  note.hidden = !spot;
  if (spot) note.innerHTML = `<button type="button" data-action="close-note" aria-label="关闭部件说明">×</button><strong>${spot.name}</strong><p>${spot.text}</p>`;
}

function selectSpot(id) {
  stopPresentation();
  const spot = chapters[state.index].spots.find((item) => item.id === id);
  if (!spot) return;
  state.pin = state.pin === id ? null : id;
  renderer.resetOrbit();
  showNote(state.pin ? spot : null);
  syncControls();
}

function positionHotspots() {
  const shortLandscape = innerWidth <= 720 && innerHeight <= 500;
  const compactPortrait = innerWidth <= 720 && innerHeight > 500 && innerHeight <= 700;
  const headerBottom = shortLandscape || compactPortrait ? $('.header').getBoundingClientRect().bottom : 0;
  const stageBottom = shortLandscape ? $('.story-footer').getBoundingClientRect().top : innerHeight * 0.45;
  $$('.hotspot').forEach((button) => {
    const point = renderer.project(button.dataset.spot);
    if (!point) return;
    button.style.left = `${point.x}px`;
    button.style.top = `${point.y}px`;
    button.dataset.side = point.x > innerWidth * (innerWidth <= 720 ? 0.52 : 0.74) ? 'left' : 'right';
    const topLimit = shortLandscape || compactPortrait ? headerBottom + 8 : innerWidth <= 720 ? innerHeight * 0.31 : 110;
    const bottomLimit = shortLandscape ? stageBottom - 8 : compactPortrait ? stageBottom - 8 : innerWidth <= 720 ? innerHeight - 215 : innerHeight - 125;
    button.style.visibility = point.visible && point.x > 24 && point.x < innerWidth - 48 && point.y > topLimit && point.y < bottomLimit ? 'visible' : 'hidden';
  });
}

$('#presentation').addEventListener('click', () => {
  if (state.playing) {
    stopPresentation();
    return;
  }
  if (state.overall > 0.995) replay();
  jumpAnimation = null;
  state.playing = true;
  $('#presentation').setAttribute('aria-pressed', 'true');
  $('.presentation-label').textContent = '暂停讲解';
});

$('#next-chapter').addEventListener('click', () => state.index === chapters.length - 1 ? replay() : jump(state.index + 1));
$('#reload-3d').addEventListener('click', () => location.reload());
$('.skip-link').addEventListener('click', (event) => {
  event.preventDefault();
  controls.focus({ preventScroll: true });
  controls.scrollIntoView({ block: 'nearest' });
});

document.addEventListener('click', (event) => {
  const nav = event.target.closest('[data-jump]');
  if (nav) {
    jump(Number(nav.dataset.jump));
    return;
  }
  const spot = event.target.closest('[data-spot]');
  if (spot) {
    selectSpot(spot.dataset.spot);
    return;
  }
  const button = event.target.closest('[data-action]');
  if (!button) return;
  stopPresentation();
  jumpAnimation = null;
  const action = button.dataset.action;
  if (action === 'replay') replay();
  if (action === 'inside') state.explosion = state.explosion > 50 ? 0 : 100;
  if (action === 'focus') selectSpot(button.dataset.value);
  if (action === 'reset-view' || action === 'close-note') {
    state.pin = null;
    renderer.reset();
    showNote(null);
  }
  if (action === 'zoom-in') renderer.zoomBy(-180);
  if (action === 'zoom-out') renderer.zoomBy(180);
  if (action === 'flow') state.signalFlow = !state.signalFlow;
  syncControls();
});

$('#hotspots').addEventListener('pointerover', (event) => {
  const spot = event.target.closest('[data-spot]');
  if (!spot) return;
  state.hover = spot.dataset.spot;
  if (!state.pin) showNote(chapters[state.index].spots.find((item) => item.id === state.hover));
});
$('#hotspots').addEventListener('pointerout', (event) => {
  if (event.relatedTarget?.closest?.('#hotspots')) return;
  state.hover = null;
  if (!state.pin) showNote(null);
});

dragSurface.addEventListener('keydown', (event) => {
  if (['ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown'].includes(event.key)) {
    event.preventDefault();
    event.stopPropagation();
    stopPresentation();
    jumpAnimation = null;
    renderer.orbitBy(event.key === 'ArrowRight' ? 25 : event.key === 'ArrowLeft' ? -25 : 0, event.key === 'ArrowDown' ? 20 : event.key === 'ArrowUp' ? -20 : 0);
  }
  if (event.key === '+' || event.key === '=') renderer.zoomBy(-120);
  if (event.key === '-' || event.key === '_') renderer.zoomBy(120);
  if (event.key === '0') renderer.reset();
});

dragSurface.addEventListener('pointerdown', (event) => {
  if (event.button !== 0) return;
  stopPresentation();
  jumpAnimation = null;
  pointers.set(event.pointerId, { x: event.clientX, y: event.clientY });
  if (pointers.size === 2) {
    const [first, second] = [...pointers.values()];
    pinchDistance = Math.hypot(first.x - second.x, first.y - second.y);
    drag = null;
    return;
  }
  drag = { id: event.pointerId, x: event.clientX, y: event.clientY, startX: event.clientX, startY: event.clientY, active: event.pointerType !== 'touch' };
  if (drag.active) dragSurface.setPointerCapture(event.pointerId);
});

dragSurface.addEventListener('pointermove', (event) => {
  if (!pointers.has(event.pointerId)) return;
  pointers.set(event.pointerId, { x: event.clientX, y: event.clientY });
  if (pointers.size === 2) {
    const [first, second] = [...pointers.values()];
    const current = Math.hypot(first.x - second.x, first.y - second.y);
    if (pinchDistance > 0) renderer.zoomBy((pinchDistance - current) * 2.2);
    pinchDistance = current;
    event.preventDefault();
    return;
  }
  if (!drag || drag.id !== event.pointerId) return;
  const dx = event.clientX - drag.x;
  const dy = event.clientY - drag.y;
  if (!drag.active && Math.abs(event.clientX - drag.startX) > 8 && Math.abs(event.clientX - drag.startX) > Math.abs(event.clientY - drag.startY)) {
    drag.active = true;
    dragSurface.setPointerCapture(event.pointerId);
  }
  if (drag.active) {
    dragSurface.classList.add('is-dragging');
    renderer.orbitBy(dx, dy);
    event.preventDefault();
  }
  drag.x = event.clientX;
  drag.y = event.clientY;
});

function endDrag(event) {
  pointers.delete(event.pointerId);
  if (pointers.size < 2) pinchDistance = 0;
  const remaining = pointers.size === 1 ? [...pointers.entries()][0] : null;
  drag = remaining
    ? { id: remaining[0], x: remaining[1].x, y: remaining[1].y, startX: remaining[1].x, startY: remaining[1].y, active: false }
    : null;
  if (dragSurface.hasPointerCapture(event.pointerId)) dragSurface.releasePointerCapture(event.pointerId);
  dragSurface.classList.remove('is-dragging');
}
dragSurface.addEventListener('pointerup', endDrag);
dragSurface.addEventListener('pointercancel', endDrag);
dragSurface.addEventListener('lostpointercapture', endDrag);

window.addEventListener('scroll', readScroll, { passive: true });
window.addEventListener('resize', () => {
  measure();
  readScroll();
});
window.addEventListener('wheel', () => {
  stopPresentation();
  jumpAnimation = null;
}, { passive: true });
window.addEventListener('touchstart', (event) => {
  if (event.target.closest('#presentation')) return;
  stopPresentation();
  jumpAnimation = null;
}, { passive: true });
document.addEventListener('pointerdown', (event) => {
  if (!event.target.closest('#presentation')) {
    stopPresentation();
    jumpAnimation = null;
  }
});
document.addEventListener('keydown', (event) => {
  if (event.key === 'Escape') {
    stopPresentation();
    jumpAnimation = null;
    state.pin = null;
    showNote(null);
    syncControls();
    return;
  }
  if (['INPUT', 'BUTTON', 'A'].includes(event.target.tagName) || event.target === dragSurface) return;
  if (event.key === 'PageDown' || event.key === 'ArrowRight') {
    event.preventDefault();
    jump(Math.min(chapters.length - 1, state.index + 1));
  }
  if (event.key === 'PageUp' || event.key === 'ArrowLeft') {
    event.preventDefault();
    jump(Math.max(0, state.index - 1));
  }
  if (event.key === 'Home') replay();
  if (event.key === 'End') jump(chapters.length - 1);
});
reduceQuery.addEventListener('change', (event) => {
  state.reduced = event.matches;
  stopPresentation();
  jumpAnimation = null;
});
window.addEventListener('hashchange', () => {
  if (!/^#chapter-\d+$/.test(location.hash)) return;
  const index = getChapterIndex(location.hash);
  if (index !== state.index) jump(index);
});
window.addEventListener('pagehide', (event) => {
  if (!event.persisted) renderer.dispose();
});

function tick(timestamp) {
  requestAnimationFrame(tick);
  const dt = Math.min(lastTick ? (timestamp - lastTick) / 1000 : 0.016, 0.07);
  lastTick = timestamp;
  if (document.hidden) return;
  if (jumpAnimation) {
    jumpAnimation.elapsed += dt;
    const t = clamp(jumpAnimation.elapsed / jumpAnimation.duration, 0, 1);
    const eased = t * t * (3 - 2 * t);
    window.scrollTo({ top: lerp(jumpAnimation.from, jumpAnimation.to, eased), behavior: 'instant' });
    if (t === 1) jumpAnimation = null;
  }
  if (state.playing) {
    const next = scrollY + distance * dt / 7;
    window.scrollTo({ top: next, behavior: 'instant' });
    if (next >= distance * chapters.length - 1) stopPresentation();
  }
  if (!renderer.ready) return;
  renderer.render(state, dt);
  positionHotspots();
}

createNavigation();
measure();
const initialChapter = getChapterIndex(location.hash);
if (initialChapter > 0) window.scrollTo({ top: (initialChapter + 0.5) * distance, behavior: 'instant' });
readScroll();
renderer.render({ ...state, reduced: true }, 0.016);
if (renderer.ready) positionHotspots();
requestAnimationFrame(tick);

window.__AURA_SITE__ = Object.freeze({
  renderer,
  state,
  jump,
  replay,
  diagnostics: () => ({ ...renderer.diagnostics(), state: { ...state } }),
});
