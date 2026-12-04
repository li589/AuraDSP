import test from 'node:test';
import assert from 'node:assert/strict';
import * as chapterApi from '../assets/js/chapters.mjs';

const {
  chapters,
  clamp,
  lerp,
  chapterPosition,
  narrativePhase,
  getChapterIndex,
  getChapterById,
} = chapterApi;

const expectedIds = [
  'connect',
  'capture',
  'preamp',
  'rack',
  'processing',
  'plugins',
  'output',
  'engine',
  'platforms',
  'start',
];

const expectedLabels = [
  '连接',
  '捕获',
  '前级',
  '机架',
  '处理',
  '扩展',
  '输出',
  '内核',
  '平台',
  '开始',
];

const expectedTitles = [
  ['信号，', '从这里进入。'],
  ['先看见', '声音的来处。'],
  ['先清理，', '再修饰。'],
  ['每一步，', '都能单独改。'],
  ['频响、卷积', '与空间。'],
  ['插件，', '接在同一链路。'],
  ['峰值，', '在越界前停住。'],
  ['64 位', '实时处理。'],
  ['同一引擎，', '不同平台。'],
  ['从一条', '信号链开始。'],
];

const expectedSpotIds = [
  ['system-input', 'engine-entry'],
  ['capture-port', 'device-route'],
  ['gate', 'filter'],
  ['unit-slot', 'chain-order'],
  ['eq', 'convolver', 'spatial'],
  ['plugin-host', 'plugin-slot'],
  ['output-bus', 'limiter'],
  ['dsp-core', 'memory', 'clock'],
  ['windows', 'linux'],
  [],
];

test('exports exactly the public chapter data and helper contracts', () => {
  assert.deepEqual(Object.keys(chapterApi).sort(), [
    'chapterPosition',
    'chapters',
    'clamp',
    'getChapterById',
    'getChapterIndex',
    'lerp',
    'narrativePhase',
  ]);
});

test('preserves the exact ten-chapter order, numbers, labels, and titles', () => {
  assert.equal(chapters.length, 10);
  assert.deepEqual(chapters.map((chapter) => chapter.id), expectedIds);
  assert.deepEqual(chapters.map((chapter) => chapter.num), [
    '01', '02', '03', '04', '05', '06', '07', '08', '09', '10',
  ]);
  assert.deepEqual(chapters.map((chapter) => chapter.name), expectedLabels);
  assert.deepEqual(chapters.map((chapter) => chapter.short), expectedLabels);
  assert.deepEqual(chapters.map((chapter) => chapter.title), expectedTitles);
});

test('uses unique chapter IDs and short names', () => {
  assert.equal(new Set(chapters.map((chapter) => chapter.id)).size, 10);
  assert.equal(new Set(chapters.map((chapter) => chapter.short)).size, 10);
});

test('provides the required chapter fields and simplified-Chinese placeholder copy', () => {
  const chapterKeys = ['description', 'hint', 'id', 'name', 'num', 'short', 'spots', 'tag', 'title'];
  const chinese = /[\u3400-\u9fff]/;

  for (const chapter of chapters) {
    assert.deepEqual(Object.keys(chapter).sort(), chapterKeys);
    assert.equal(chapter.title.length, 2);
    assert.match(chapter.description, chinese);
    assert.match(chapter.description, /框架/);
    assert.match(chapter.description, /后续|稍后/);
    assert.match(chapter.hint, chinese);
    assert.match(chapter.tag, chinese);
    assert.ok(chapter.hint.length <= 12);
    assert.ok(chapter.tag.length <= 12);
  }
});

test('preserves the exact spot ID matrix and unique valid spot contracts', () => {
  assert.deepEqual(
    chapters.map((chapter) => chapter.spots.map((spot) => spot.id)),
    expectedSpotIds,
  );

  const allSpots = chapters.flatMap((chapter) => chapter.spots);
  const allIds = allSpots.map((spot) => spot.id);
  const chinese = /[\u3400-\u9fff]/;

  assert.equal(allSpots.length, 20);
  assert.equal(new Set(allIds).size, allIds.length);

  for (const spot of allSpots) {
    assert.deepEqual(Object.keys(spot).sort(), ['id', 'name', 'text']);
    assert.match(spot.id, /^[a-z][a-z0-9]*(?:-[a-z0-9]+)*$/);
    assert.match(spot.name, chinese);
    assert.match(spot.text, chinese);
    assert.match(spot.text, /后续|稍后/);
  }
});

test('clamp includes both bounds and supports custom ranges', () => {
  assert.equal(clamp(-1), 0);
  assert.equal(clamp(0), 0);
  assert.equal(clamp(0.25), 0.25);
  assert.equal(clamp(1), 1);
  assert.equal(clamp(2), 1);
  assert.equal(clamp(-5, 10, 20), 10);
  assert.equal(clamp(10, 10, 20), 10);
  assert.equal(clamp(15, 10, 20), 15);
  assert.equal(clamp(20, 10, 20), 20);
  assert.equal(clamp(25, 10, 20), 20);
});

test('lerp interpolates without clamping the interpolation factor', () => {
  assert.equal(lerp(10, 20, 0), 10);
  assert.equal(lerp(10, 20, 0.25), 12.5);
  assert.equal(lerp(10, 20, 1), 20);
  assert.equal(lerp(10, 20, -1), 0);
  assert.equal(lerp(10, 20, 2), 30);
});

test('chapterPosition follows scroll boundaries and chapter transitions', () => {
  const cases = [
    [-100, 1000, { index: 0, progress: 0, overall: 0 }],
    [0, 1000, { index: 0, progress: 0, overall: 0 }],
    [250, 1000, { index: 0, progress: 0.25, overall: 0.025 }],
    [1000, 1000, { index: 1, progress: 0, overall: 0.1 }],
    [1250, 1000, { index: 1, progress: 0.25, overall: 0.125 }],
    [9000, 1000, { index: 9, progress: 0, overall: 0.9 }],
    [9500, 1000, { index: 9, progress: 0.5, overall: 0.95 }],
    [10000, 1000, { index: 9, progress: 1, overall: 1 }],
    [12000, 1000, { index: 9, progress: 1, overall: 1 }],
  ];

  for (const [scroll, distance, expected] of cases) {
    assert.deepEqual(chapterPosition(scroll, distance), expected);
  }
});

test('chapterPosition guards zero and negative distances', () => {
  assert.deepEqual(chapterPosition(0, 0), { index: 0, progress: 0, overall: 0 });
  assert.deepEqual(chapterPosition(0.25, 0), { index: 0, progress: 0.25, overall: 0.025 });
  assert.deepEqual(chapterPosition(0.25, -50), { index: 0, progress: 0.25, overall: 0.025 });
  assert.deepEqual(chapterPosition(12, 0), { index: 9, progress: 1, overall: 1 });
});

test('narrativePhase changes at the exact reveal, hold, and exit thresholds', () => {
  const cases = [
    [-0.1, 'entrance'],
    [0, 'entrance'],
    [0.1199, 'entrance'],
    [0.12, 'reveal'],
    [0.4799, 'reveal'],
    [0.48, 'hold'],
    [0.6999, 'hold'],
    [0.70, 'exit'],
    [1, 'exit'],
    [1.1, 'exit'],
  ];

  for (const [progress, expected] of cases) {
    assert.equal(narrativePhase(progress), expected);
  }
});

test('getChapterIndex accepts zero-based numbers and numeric strings with clamping', () => {
  const cases = [
    [-12, 0],
    [-1, 0],
    [0, 0],
    [6, 6],
    [9, 9],
    [10, 9],
    [42, 9],
    ['-12', 0],
    ['-1', 0],
    ['0', 0],
    ['6', 6],
    ['9', 9],
    ['10', 9],
    ['42', 9],
  ];

  for (const [value, expected] of cases) {
    assert.equal(getChapterIndex(value), expected);
  }
});

test('getChapterIndex converts one-based chapter hashes and rejects invalid ranges', () => {
  assert.equal(getChapterIndex('#chapter-01'), 0);
  assert.equal(getChapterIndex('#chapter-07'), 6);
  assert.equal(getChapterIndex('#chapter-10'), 9);

  const invalid = [
    undefined,
    null,
    '',
    ' ',
    'abc',
    NaN,
    Infinity,
    -Infinity,
    true,
    {},
    [],
    '#chapter',
    '#chapter-x',
    '#chapter-00',
    '#chapter-11',
  ];

  for (const value of invalid) {
    assert.equal(getChapterIndex(value), 0);
  }
});

test('getChapterById returns zero-based indexes and -1 for absent IDs', () => {
  expectedIds.forEach((id, index) => {
    assert.equal(getChapterById(id), index);
  });

  assert.equal(getChapterById('missing'), -1);
  assert.equal(getChapterById('CONNECT'), -1);
  assert.equal(getChapterById(), -1);
});
