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
