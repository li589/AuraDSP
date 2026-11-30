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
