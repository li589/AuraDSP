import test from 'node:test';
import assert from 'node:assert/strict';
import { createSignalChain } from '../assets/js/signal-chain.mjs';

const moduleIds = [
  'system-input',
  'capture',
  'preamp',
  'rack',
  'processing',
  'plugins',
  'output',
  'engine-platform-core',
];

const anchorIds = [
  'system-input',
  'engine-entry',
  'capture-port',
  'device-route',
  'gate',
  'filter',
  'unit-slot',
  'chain-order',
  'eq',
  'convolver',
  'spatial',
  'plugin-host',
  'plugin-slot',
  'output-bus',
  'limiter',
  'dsp-core',
  'memory',
  'clock',
  'windows',
  'linux',
];

const anchorModules = [
  0, 0,
  1, 1,
  2, 2,
  3, 3,
  4, 4, 4,
  5, 5,
  6, 6,
  7, 7, 7, 7, 7,
];

function assertFiniteGeometry(root) {
  let geometryCount = 0;
  root.traverse((object) => {
    if (!object.geometry) return;
    geometryCount += 1;
    const position = object.geometry.getAttribute('position');
    assert.ok(position, `${object.name || object.type} needs a position attribute`);
    for (const value of position.array) {
      assert.ok(Number.isFinite(value), `${object.name || object.type} has non-finite geometry`);
    }
  });
  assert.ok(geometryCount > 0, 'the rack should contain geometry');
}

function textureCount(root) {
  const materials = new Set();
  root.traverse((object) => {
    if (!object.material) return;
    for (const material of Array.isArray(object.material) ? object.material : [object.material]) {
      materials.add(material);
    }
  });

  let count = 0;
  let imageTextures = 0;
  let videoTextures = 0;
  for (const material of materials) {
    for (const value of Object.values(material)) {
      if (!value?.isTexture) continue;
      count += 1;
      if (value.isVideoTexture) videoTextures += 1;
      if (value.isImageTexture) imageTextures += 1;
    }
  }
  return { count, imageTextures, videoTextures };
}

function distance(a, b) {
  return Math.hypot(a.x - b.x, a.y - b.y, a.z - b.z);
}

function componentSignature(chain) {
  return chain.modules.map((module) => {
    const chips = [];
    const capacitors = [];
    const traces = [];
    module.traverse((object) => {
      if (object.name === 'pcb-chip') chips.push(object.position.toArray());
      if (object.name === 'pcb-capacitor') capacitors.push(object.position.toArray());
      if (object.name === 'pcb-traces') {
        traces.push(Array.from(object.geometry.getAttribute('position').array));
      }
    });
    return { chips, capacitors, traces };
  });
}

test('exposes the complete signal-chain interface', () => {
  const chain = createSignalChain();
  assert.deepEqual(Object.keys(chain).sort(), [
    'anchorModules',
    'anchors',
    'diagnostics',
    'materials',
    'modules',
    'root',
    'setExplosion',
    'shell',
    'signalCount',
    'signalCurve',
    'signalPoints',
    'signalPositions',
    'updateSignals',
  ]);
});

test('builds eight ordered modules and exactly twenty Task 11 anchors with correct parenting', () => {
  const chain = createSignalChain();
  assert.equal(chain.modules.length, 8);
  assert.deepEqual(chain.modules.map((module) => module.name), moduleIds);
  assert.deepEqual(Object.keys(chain.anchors), anchorIds);
  assert.equal(new Set(Object.keys(chain.anchors)).size, 20);

  anchorIds.forEach((id, index) => {
    const anchor = chain.anchors[id];
    assert.equal(anchor.name, id);
    assert.equal(anchor.isObject3D, true);
    assert.equal(anchor.parent, chain.modules[anchorModules[index]]);
    assert.equal(chain.anchorModules[id], anchorModules[index]);
  });

  const baseX = chain.modules.map((module) => module.userData.basePosition.x);
  for (let index = 1; index < baseX.length; index += 1) {
    assert.ok(baseX[index] > baseX[index - 1], 'modules should follow the signal path left to right');
  }
});

test('uses finite built-in geometry and transparent physical glass without image or video textures', () => {
  const chain = createSignalChain();
  assert.ok(chain.root.isObject3D);
  assert.ok(chain.shell.isObject3D);
  assertFiniteGeometry(chain.root);
  assert.equal(chain.materials.glass.transparent, true);
  assert.ok(chain.materials.glass.transmission > 0);
  assert.ok(chain.materials.glass.opacity < 1);
  assert.equal(chain.materials.glass.isMeshPhysicalMaterial, true);

  const textures = textureCount(chain.root);
  assert.deepEqual(textures, { count: 0, imageTextures: 0, videoTextures: 0 });
});

test('keeps procedural placement deterministic across instances', () => {
  const first = createSignalChain();
  const second = createSignalChain();
  assert.equal(first.modules.length, second.modules.length);
  assert.deepEqual(
    first.modules.map((module) => module.position.toArray()),
    second.modules.map((module) => module.position.toArray()),
  );
  assert.deepEqual(
    first.modules.map((module) => module.userData.explodedOffset.toArray()),
    second.modules.map((module) => module.userData.explodedOffset.toArray()),
  );
  assert.equal(first.diagnostics().meshes, second.diagnostics().meshes);
  assert.deepEqual(first.diagnostics().anchors, second.diagnostics().anchors);

  const firstSignature = componentSignature(first);
  assert.deepEqual(firstSignature, componentSignature(second));
  assert.equal(firstSignature.flatMap((module) => module.chips).length, 63);
  assert.equal(firstSignature.flatMap((module) => module.capacitors).length, 32);
  assert.equal(firstSignature.flatMap((module) => module.traces).length, 8);
  assert.ok(
    new Set(firstSignature.flatMap((module) => module.chips).map((position) => position.join(','))).size > 50,
    'deterministic jitter should produce distinct chip placements rather than a fixed grid',
  );
  assert.ok(
    new Set(firstSignature.flatMap((module) => module.capacitors).map((position) => position.join(','))).size > 20,
    'deterministic jitter should produce distinct capacitor placements',
  );
});

test('clamps explosion and places each module at base plus offset times amount', () => {
  const chain = createSignalChain();
  for (const module of chain.modules) {
    assert.ok(module.userData.basePosition?.isVector3);
    assert.ok(module.userData.explodedOffset?.isVector3);
    assert.equal(module.userData.chapterIndex, chain.modules.indexOf(module));
    assert.ok(module.userData.glowMaterial?.isMaterial);
  }

  chain.setExplosion(-5);
  chain.modules.forEach((module, index) => {
    assert.ok(distance(module.position, module.userData.basePosition) < 1e-9);
    assert.equal(module.userData.chapterIndex, index);
  });

  chain.setExplosion(0.5);
  chain.modules.forEach((module) => {
    const expected = module.userData.basePosition.clone().addScaledVector(module.userData.explodedOffset, 0.5);
    assert.ok(distance(module.position, expected) < 1e-9);
  });

  chain.setExplosion(5);
  chain.modules.forEach((module) => {
    const expected = module.userData.basePosition.clone().add(module.userData.explodedOffset);
    assert.ok(distance(module.position, expected) < 1e-9);
  });

  chain.setExplosion(0);
  chain.modules.forEach((module) => {
    assert.ok(distance(module.position, module.userData.basePosition) < 1e-9);
  });
});

test('moves 48 preallocated finite signal points along one Catmull-Rom curve', () => {
  const chain = createSignalChain();
  assert.equal(chain.signalCount, 48);
  assert.equal(chain.signalPoints.isPoints, true);
  assert.equal(chain.signalPositions instanceof Float32Array, true);
  assert.equal(chain.signalPositions.length, 48 * 3);
  assert.equal(chain.signalCurve.isCatmullRomCurve3, true);

  const attribute = chain.signalPoints.geometry.getAttribute('position');
  assert.equal(attribute.array, chain.signalPositions);
  chain.updateSignals(0);
  const initial = Array.from(chain.signalPositions);
  const initialVersion = attribute.version;
  chain.updateSignals(0.125);

  assert.equal(chain.signalPoints.geometry.getAttribute('position').array, chain.signalPositions);
  assert.ok(attribute.version > initialVersion, 'signal positions should be marked for upload');
  assert.notDeepEqual(Array.from(chain.signalPositions), initial);
  for (let index = 0; index < chain.signalCount; index += 1) {
    const expected = chain.signalCurve.getPoint((index / chain.signalCount + 0.125) % 1);
    assert.ok(Math.abs(chain.signalPositions[index * 3] - expected.x) < 1e-6);
    assert.ok(Math.abs(chain.signalPositions[index * 3 + 1] - expected.y) < 1e-6);
    assert.ok(Math.abs(chain.signalPositions[index * 3 + 2] - expected.z) < 1e-6);
  }
});

test('does not recompute signal bounds while frustum culling is disabled', () => {
  const chain = createSignalChain();
  assert.equal(chain.signalPoints.frustumCulled, false);
  const geometry = chain.signalPoints.geometry;
  const original = geometry.computeBoundingSphere;
  let calls = 0;
  geometry.computeBoundingSphere = function computeBoundingSphere() {
    calls += 1;
    return original.call(this);
  };
  chain.updateSignals(0.2);
  assert.equal(calls, 0, 'frustum-culled=false points do not need per-frame sphere recomputation');
});

test('reports diagnostics required by later renderer tasks', () => {
  const chain = createSignalChain();
  chain.updateSignals(0.25);
  const diagnostics = chain.diagnostics();
  assert.equal(diagnostics.modules, 8);
  assert.equal(diagnostics.anchorCount, 20);
  assert.deepEqual(diagnostics.anchors, anchorIds);
  assert.ok(diagnostics.meshes > 0);
  assert.equal(diagnostics.textures, 0);
  assert.equal(diagnostics.imageTextures, 0);
  assert.equal(diagnostics.videoTextures, 0);
  assert.equal(diagnostics.signalCount, 48);
  assert.equal(diagnostics.finiteSignals, true);
});
