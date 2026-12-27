// promo-site/tests/product-content.test.mjs
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { copyFile, mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { readFile } from 'node:fs/promises';
import test from 'node:test';

const html = await readFile(new URL('../index.html', import.meta.url), 'utf8');
const docsHtml = await readFile(new URL('../docs.html', import.meta.url), 'utf8');
const script = await readFile(new URL('../assets/js/site.js', import.meta.url), 'utf8');
const styles = await readFile(new URL('../assets/css/site-new.css', import.meta.url), 'utf8');
const docsExtra = await readFile(new URL('../assets/js/docs-extra.js', import.meta.url), 'utf8');

test('contains the five public site sections', () => {
  for (const id of ['home', 'features', 'roadmap', 'docs', 'download']) {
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
  assert.match(html, /VST3 \/ CLAP \/ VST2 插件宿主/);
  assert.match(html, /Android Root/);
  assert.match(html, /Android Rootless/);
  assert.match(html, /<h4>Android<\/h4>/);
  assert.match(html, /Android 提供 Rootless（普通独占 \/ Shizuku \/ 系统全局）与 Root（经典模块全局 \/ 增强按应用）两种形态/);
  assert.match(html, /MilkDrop 实时可视化/);
});

test('separates coming-soon and in-development status on the roadmap', () => {
  assert.match(html, /id="roadmap"/);
  assert.match(html, /class="status-pill is-dev">即将发布/);
  assert.match(html, /class="status-pill is-released">已可用/);
  assert.match(html, /即将发布/);
  assert.doesNotMatch(html, /正式发行/);
  assert.doesNotMatch(html, /已发布/);
  assert.match(docsExtra, /即将发布/);
  assert.doesNotMatch(docsExtra, /已发布/);
  assert.match(html, /class="status-pill is-research">模块可用/);
  assert.match(html, /M-A3/);
  assert.match(html, /M-A1<\/span>[\s\S]{0,200}?已完成<\/span>/);
  for (const id of ['android-roadmap', 'capability-matrix']) {
    assert.match(html, new RegExp(`data-doc="${id}"`));
    assert.ok(script.includes(`'${id}'`), `roadmap documentation is missing: ${id}`);
  }
});

test('lists all 24 effect units in the feature inventory', () => {
  assert.equal((html.match(/data-fx-unit/g) || []).length, 24);
  assert.match(html, /class="fx-inventory"/);
  assert.match(html, /class="fx-group is-classic"/);
  assert.doesNotMatch(html, /effects-chain-preview|chain-flow/);
  for (const name of ['噪声门', '齿音消除', '心理声学低音', '任意响应 EQ', 'DDC 空间校正', 'EEL2 脚本', '串扰消除', '多声道混响', '等响度补偿']) {
    assert.ok(html.includes(name), `effect unit is missing: ${name}`);
  }
  assert.match(styles, /\.fx-inventory\s*\{/);
  assert.match(styles, /\.fx-unit-name/);
  assert.doesNotMatch(styles, /effects-chain-preview|\.chain-flow/);
  for (const key of ['噪声门', '齿音消除', '心理声学低音', '输出级 · 增益与限幅', '24 个处理单元']) {
    assert.ok(script.includes(`'${key}'`), `effect unit translation is missing: ${key}`);
  }
});

test('enriches every manual chapter with concrete follow-up sections', () => {
  const ids = ['quickstart', 'interface', 'effects', 'presets', 'plugins', 'routing', 'signal-chain',
    'eel2-basics', 'eel2-sections', 'eel2-functions', 'eel2-example', 'eel2-debug', 'eel2-compat',
    'visualization', 'resources', 'windows-requirements', 'linux-install', 'android-install',
    'capability-matrix', 'android-roadmap'];
  assert.match(script, /import \{ DOC_EXTRA \} from '\.\/docs-extra\.js'/);
  assert.match(script, /DOC_EXTRA\[key\]/);
  assert.match(docsExtra, /export const DOC_EXTRA/);
  for (const id of ids) {
    assert.ok(new RegExp(`(^|\\n)  '?${id}'?: \\[`).test(docsExtra), `missing doc extra: ${id}`);
  }
  assert.ok((docsExtra.match(/<h3>/g) || []).length >= ids.length * 3, 'each chapter needs headings in three languages');
  assert.match(docsExtra, /实际执行顺序/);
  assert.match(docsExtra, /Stage 0/);
});

test('ships carousel arrows, consistent feature icons, and platform glyphs', () => {
  assert.match(html, /data-showcase-arrow="prev"/);
  assert.match(html, /data-showcase-arrow="next"/);
  assert.match(script, /function prevShowcaseItem\(\)/);
  assert.match(script, /\[data-showcase-arrow\]/);
  assert.doesNotMatch(html, /fx-icon-label/);
  assert.doesNotMatch(styles, /fx-icon-label|feature-icon-effects/);
  assert.equal((html.match(/class="platform-logo"/g) || []).length, 3);
  assert.doesNotMatch(html, /class="platform-logo">Win</);
  const linuxCard = html.match(/<!-- Linux -->([\s\S]*?)<\/article>/)[1];
  assert.match(linuxCard, /M11\.44 11\.2 12\.66/);
  assert.doesNotMatch(linuxCard, /17\.93/);
});

test('offers the AutoEQ headphone curve entry above the resource pack', () => {
  assert.match(html, /https:\/\/autoeq\.app/);
  assert.match(html, /AutoEQ 耳机曲线库/);
  assert.match(html, /AutoEQ 耳机曲线入口/);
  assert.ok(html.indexOf('AutoEQ 耳机曲线库') < html.indexOf('AuraDSP Resources'), 'AutoEQ entry should precede the resource pack');
  for (const key of ['AutoEQ 耳机曲线库', 'GraphicEQ · 任意响应 EQ 导入', '打开 AutoEQ']) {
    assert.ok(script.includes(`'${key}'`), `missing translation: ${key}`);
  }
  assert.match(docsExtra, /8192/);
});

test('links every documentation entry to the standalone manual', () => {
  assert.equal((html.match(/data-doc="/g) || []).length, 24);
  assert.match(html, /href="\.\/docs\.html"/);
  assert.doesNotMatch(html, /data-doc-overlay|role="dialog"/);
  assert.match(script, /\.\/docs\.html\?doc=\$\{encodeURIComponent/);
  for (const id of ['quickstart', 'eel2-basics', 'faq-android', 'windows-requirements', 'linux-install', 'android-install']) {
    assert.match(html, new RegExp(`data-doc="${id}"`));
    assert.ok(script.includes(id), `documentation content is missing: ${id}`);
  }
});

test('ships a browsable standalone documentation page', () => {
  assert.match(docsHtml, /<body data-page="docs">/);
  assert.match(docsHtml, /data-docs-sidebar/);
  assert.match(docsHtml, /data-docs-search/);
  assert.match(docsHtml, /data-docs-nav/);
  assert.match(docsHtml, /data-doc-article/);
  assert.match(docsHtml, /data-docs-toc/);
  assert.match(docsHtml, /data-docs-pager/);
  assert.match(docsHtml, /data-doc-content/);
  assert.match(docsHtml, /<script type="module" src="\.\/assets\/js\/site\.js"><\/script>/);
  assert.match(script, /function initDocsPage\(\)/);
  assert.match(script, /export const DOCUMENTS/);
  assert.match(script, /export const FAQ_ANSWERS/);
  for (const id of ['signal-chain', 'visualization', 'resources', 'faq-all', 'android-roadmap', 'capability-matrix']) {
    assert.ok(script.includes(id), `standalone manual section is missing: ${id}`);
  }
  assert.match(styles, /\.docs-page-shell/);
  assert.match(styles, /\.doc-page-content/);
});

test('site script parses as an ES module', async () => {
  const dir = await mkdtemp(join(tmpdir(), 'auradsp-site-'));
  try {
    const target = join(dir, 'site.mjs');
    await copyFile(new URL('../assets/js/site.js', import.meta.url), target);
    execFileSync(process.execPath, ['--check', target], { stdio: 'pipe' });
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
});

test('supports Chinese, English, and Japanese UI and reduced motion', () => {
  for (const file of [html, docsHtml]) {
    assert.match(file, /data-language-option="zh-CN"/);
    assert.match(file, /data-language-option="en"/);
    assert.match(file, /data-language-option="ja"/);
  }
  assert.match(script, /en:\s*\{/);
  assert.match(script, /ja:\s*\{/);
  assert.match(script, /ArrowDown/);
  assert.match(script, /event\.key === 'Escape'/);
  assert.match(styles, /prefers-reduced-motion: reduce/);
  // 自动轮播不受系统"减少动态"开关影响；减少动态只取消滑动过渡。
  assert.doesNotMatch(script, /reducedMotion\.matches \|\| document\.hidden/);
  assert.match(script, /if \(document\.hidden\) return;\s*autoplayTimer = setInterval\(nextShowcaseItem/);
  assert.match(styles, /prefers-reduced-motion: reduce[\s\S]*\.showcase-figure \{ transition: none; \}/);
});

test('does not leave dead hash links in the site', () => {
  assert.doesNotMatch(html, /href="#"/);
});

test('keeps both brand marks square', () => {
  assert.equal((html.match(/class="brand-mark"/g) || []).length, 2);
  assert.match(styles, /\.brand-mark\s*\{[^}]*aspect-ratio:\s*1\s*\/\s*1/s);
});

test('closes the mobile navigation and keeps documentation icons accented', () => {
  assert.match(script, /menuToggle\.getAttribute\('aria-expanded'\)/);
  assert.doesNotMatch(script, /nav\.getAttribute\('aria-expanded'\)/);
  assert.match(script, /if \(!menuToggle\.contains\(event\.target\) && !nav\.contains\(event\.target\)\)/);
  assert.match(styles, /\.menu-toggle\[aria-expanded="true"\] span:nth-child\(4\)/);
  assert.match(styles, /\.doc-icon\.code-icon\s*\{[^}]*var\(--site-accent\)/s);
});

test('provides an auto-hiding back-to-top control on both pages', () => {
  for (const file of [html, docsHtml]) {
    assert.match(file, /data-back-to-top/);
    assert.match(file, /aria-label="回到开头"/);
  }
  assert.match(script, /function initBackToTop\(\)/);
  assert.match(script, /initBackToTop\(\);/);
  assert.match(script, /button\.classList\.toggle\('is-visible', visible\)/);
  assert.match(script, /Back to top/);
  assert.match(styles, /\.back-to-top\.is-visible/);
  assert.match(styles, /prefers-reduced-motion: reduce[\s\S]*\.back-to-top \{ transition: none/);
});
