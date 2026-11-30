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
