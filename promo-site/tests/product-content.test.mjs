// promo-site/tests/product-content.test.mjs
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';

const html = await readFile(new URL('../index.html', import.meta.url), 'utf8');
const script = await readFile(new URL('../assets/js/site.js', import.meta.url), 'utf8');
const styles = await readFile(new URL('../assets/css/site-new.css', import.meta.url), 'utf8');

test('contains the four public site sections', () => {
  for (const id of ['home', 'features', 'docs', 'download']) {
    assert.match(html, new RegExp(`id="${id}"`));
  }
});

test('loads the module-based interactive site script', () => {
  assert.match(html, /<script type="module" src="\.\/assets\/js\/site\.js"><\/script>/);
});

test('contains all eight real product screenshots', () => {
  for (const name of ['home', 'effects', 'eel2', 'plugins', 'chain', 'visualization', 'settings-light', 'settings-dark']) {
    assert.match(html, new RegExp(`assets/images/${name}\\.webp`));
  }
});

test('states platform and product capability facts', () => {
  assert.match(html, /VST3\/CLAP\/VST2 x86\/x64/);
  assert.match(html, /Android Root\/Rootless/);
  assert.match(html, /<h4>Android<\/h4>/);
  assert.match(html, /Rootless 会话级引擎仍在开发规划中/);
  assert.match(html, /MilkDrop 实时可视化/);
});

test('provides localized documentation and an accessible overlay', () => {
  assert.equal((html.match(/data-doc="/g) || []).length, 21);
  assert.match(html, /role="dialog" aria-modal="true"/);
  for (const id of ['quickstart', 'eel2-basics', 'faq-android', 'windows-requirements', 'linux-install', 'android-install']) {
    assert.match(html, new RegExp(`data-doc="${id}"`));
    assert.ok(script.includes(id), `documentation content is missing: ${id}`);
  }
  assert.match(script, /event\.key === 'Escape'/);
  assert.match(script, /event\.target === overlay/);
  assert.match(script, /event\.key !== 'Tab'/);
});

test('supports Chinese, English, and Japanese UI and reduced motion', () => {
  assert.match(html, /<option value="zh-CN">中文<\/option>/);
  assert.match(html, /<option value="en">English<\/option>/);
  assert.match(html, /<option value="ja">日本語<\/option>/);
  assert.match(script, /en:\s*\{/);
  assert.match(script, /ja:\s*\{/);
  assert.match(styles, /prefers-reduced-motion: reduce/);
});

test('does not leave dead hash links in the site', () => {
  assert.doesNotMatch(html, /href="#"/);
});

test('keeps both brand marks square', () => {
  assert.equal((html.match(/class="brand-mark"/g) || []).length, 2);
  assert.match(styles, /\.brand-mark\s*\{[^}]*aspect-ratio:\s*1\s*\/\s*1/s);
});
