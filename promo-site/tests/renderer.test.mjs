import test from 'node:test';
import assert from 'node:assert/strict';
import * as THREE from '../assets/vendor/three/three.module.min.js';
import * as renderer from '../assets/js/renderer.mjs';
import { createSignalChain } from '../assets/js/signal-chain.mjs';

const viewports = [
  { width: 1280, height: 800 },
  { width: 390, height: 844 },
  { width: 320, height: 740 },
  { width: 320, height: 568 },
  { width: 360, height: 640 },
  { width: 390, height: 667 },
  { width: 844, height: 390 },
  { width: 721, height: 800 },
  { width: 740, height: 800 },
  { width: 760, height: 800 },
];

const viewStates = [
  { index: 0, progress: 0 },
  { index: 0, progress: 1 },
  ...Array.from({ length: 9 }, (_, index) => ({ index: index + 1, progress: 0.5 })),
];

function requireExport(name) {
  assert.equal(typeof renderer[name], 'function', `renderer must export ${name}`);
  return renderer[name];
}

function configureCamera(camera, layout) {
  camera.aspect = layout.width / layout.height;
  camera.setViewOffset(
    layout.width,
    layout.height,
    layout.viewOffsetX,
    layout.viewOffsetY,
    layout.width,
    layout.height,
  );
  camera.updateProjectionMatrix();
}

function projectBounds(camera, box) {
  const points = [];
  for (const x of [box.min.x, box.max.x]) {
    for (const y of [box.min.y, box.max.y]) {
      for (const z of [box.min.z, box.max.z]) {
        points.push(new THREE.Vector3(x, y, z).project(camera));
      }
    }
  }
  return {
    minX: Math.min(...points.map((point) => point.x)),
    maxX: Math.max(...points.map((point) => point.x)),
    minY: Math.min(...points.map((point) => point.y)),
    maxY: Math.max(...points.map((point) => point.y)),
  };
}

function assertInside(label, bounds, safe) {
  assert.ok(bounds.minX >= safe.minX - 1e-6, `${label} minX ${bounds.minX} must stay inside ${safe.minX}`);
  assert.ok(bounds.maxX <= safe.maxX + 1e-6, `${label} maxX ${bounds.maxX} must stay inside ${safe.maxX}`);
  assert.ok(bounds.minY >= safe.minY - 1e-6, `${label} minY ${bounds.minY} must stay inside ${safe.minY}`);
  assert.ok(bounds.maxY <= safe.maxY + 1e-6, `${label} maxY ${bounds.maxY} must stay inside ${safe.maxY}`);
}

test('exports Node-safe camera fitting, signal-state, and disposal helpers', () => {
  for (const name of [
    'getCameraLayout',
    'fitCameraDistance',
    'createCameraBoundsTracker',
    'shouldAdvanceSignal',
    'disposeSceneResources',
  ]) {
    requireExport(name);
  }
  assert.ok(Array.isArray(renderer.VIEWS));
  assert.equal(renderer.VIEWS.length, 10);
  assert.equal(typeof renderer.ProductRenderer.prototype.dispose, 'function');
});

test('fits a real Three.js camera to hand-derived symmetric and asymmetric safe bounds', () => {
  const fitCameraDistance = requireExport('fitCameraDistance');
  const camera = new THREE.PerspectiveCamera(90, 1, 0.1, 100);
  camera.updateProjectionMatrix();
  const box = new THREE.Box3(new THREE.Vector3(-1, -1, -1), new THREE.Vector3(1, 1, 1));
  const target = new THREE.Vector3();
  const direction = new THREE.Vector3(0, 0, 1);

  const symmetric = fitCameraDistance(camera, box, {
    target,
    direction,
    safeBounds: { minX: -1, maxX: 1, minY: -1, maxY: 1 },
  });
  assert.ok(Math.abs(symmetric - 2) < 1e-6, `nearest box corner requires distance 2, received ${symmetric}`);

  const asymmetric = fitCameraDistance(camera, box, {
    target,
    direction,
    safeBounds: { minX: -0.5, maxX: 1, minY: -1, maxY: 1 },
  });
  assert.ok(Math.abs(asymmetric - 3) < 1e-6, `left safe edge requires distance 3, received ${asymmetric}`);
});

test('uses the 720px CSS breakpoint and matching desktop copy-safe regions', () => {
  const getCameraLayout = requireExport('getCameraLayout');
  const mobile = getCameraLayout(720, 800);
  assert.equal(mobile.mobile, true);
  assert.equal(mobile.viewOffsetX, 0);
  assert.equal(mobile.safeBounds.minX, -0.9);

  for (const width of [721, 740, 760]) {
    const desktop = getCameraLayout(width, 800);
    assert.equal(desktop.mobile, false, `${width}px must use the desktop CSS layout`);
    assert.ok(desktop.viewOffsetX < 0);
    assert.equal(desktop.safeBounds.minX, -0.08);
  }
  assert.equal(getCameraLayout(1100, 800).safeBounds.minX, -0.08);
  assert.equal(getCameraLayout(1101, 800).safeBounds.minX, -0.24);
  const shortLandscape = getCameraLayout(568, 320);
  assert.equal(shortLandscape.mobile, false, 'short landscape must use the compact desktop camera layout');
  assert.ok(shortLandscape.viewOffsetX < 0);
  assert.equal(shortLandscape.safeBounds.minX, -0.08);
  const compactPortrait = getCameraLayout(320, 568);
  assert.equal(compactPortrait.compactPortrait, true);
  assert.ok(compactPortrait.viewOffsetY > 0);
  assert.ok(compactPortrait.safeBounds.minY > 0);
});

test('keeps overview roots, close-up modules, and their anchors inside safe NDC at every required viewport', () => {
  const getCameraLayout = requireExport('getCameraLayout');
  const fitCameraDistance = requireExport('fitCameraDistance');
  const createCameraBoundsTracker = requireExport('createCameraBoundsTracker');
  assert.ok(Array.isArray(renderer.VIEWS));

  const chain = createSignalChain();
  const tracker = createCameraBoundsTracker(chain);
  const overviewDistances = {};

  for (const viewport of viewports) {
    const layout = getCameraLayout(viewport.width, viewport.height);
    for (const state of viewStates) {
      const view = renderer.VIEWS[state.index];
      chain.setExplosion(0, false);
      chain.root.rotation.z = view.roll;
      chain.root.updateMatrixWorld(true);

      const target = new THREE.Vector3().fromArray(view.target);
      const direction = new THREE.Vector3().fromArray(view.offset);
      if (state.index === 0) {
        target.lerp(new THREE.Vector3().fromArray(view.progressTarget), state.progress);
        direction.lerp(new THREE.Vector3().fromArray(view.progressOffset), state.progress);
      }
      chain.root.localToWorld(target);

      const moduleIndex = state.index === 0 && state.progress > 0.55
        ? 0
        : view.moduleIndex;
      const isRoot = moduleIndex < 0;
      const box = isRoot ? tracker.root(0) : tracker.module(moduleIndex);
      const camera = new THREE.PerspectiveCamera(view.fov, viewport.width / viewport.height, 0.05, 80);
      configureCamera(camera, layout);
      const distance = fitCameraDistance(camera, box, {
        target,
        direction,
        safeBounds: layout.safeBounds,
      });
      camera.position.copy(target).addScaledVector(direction.normalize(), distance);
      camera.lookAt(target);
      camera.updateMatrixWorld(true);

      const label = `${viewport.width}x${viewport.height} ${view.id}${state.index === 0 ? ` progress=${state.progress}` : ''}`;
      assertInside(`${label} subject`, projectBounds(camera, box), layout.safeBounds);
      if (isRoot) {
        assertInside(`${label} root`, projectBounds(camera, tracker.root(0)), layout.safeBounds);
        overviewDistances[`${viewport.width}x${viewport.height}`] = distance;
      }
      for (const [id, anchor] of Object.entries(chain.anchors)) {
        if (!isRoot && chain.anchorModules[id] !== moduleIndex) continue;
        const point = anchor.getWorldPosition(new THREE.Vector3()).project(camera);
        assertInside(`${label} anchor ${id}`, {
          minX: point.x, maxX: point.x, minY: point.y, maxY: point.y,
        }, layout.safeBounds);
      }
    }
  }

  assert.ok(overviewDistances['390x844'] > overviewDistances['1280x800']);
  assert.ok(overviewDistances['320x740'] > overviewDistances['390x844']);
});

test('advances signal motion only when signalFlow is not false and reduced motion is off', () => {
  const shouldAdvanceSignal = requireExport('shouldAdvanceSignal');
  assert.equal(shouldAdvanceSignal({}), true);
  assert.equal(shouldAdvanceSignal({ signalFlow: true, reduced: false }), true);
  assert.equal(shouldAdvanceSignal({ signalFlow: false, reduced: false }), false);
  assert.equal(shouldAdvanceSignal({ signalFlow: true, reduced: true }), false);
  assert.equal(shouldAdvanceSignal({ signalFlow: false, reduced: true }), false);
  assert.equal(shouldAdvanceSignal({ signalFlow: 0, reduced: false }), true, 'only literal false pauses signal flow');
});

test('disposes real Three.js scene geometries, materials, and textures exactly once', () => {
  const disposeSceneResources = requireExport('disposeSceneResources');
  const scene = new THREE.Scene();
  const geometry = new THREE.BoxGeometry(1, 1, 1);
  const texture = new THREE.Texture();
  const material = new THREE.MeshStandardMaterial({ map: texture });
  const mesh = new THREE.Mesh(geometry, material);
  scene.add(mesh);

  const counts = { geometry: 0, material: 0, texture: 0 };
  geometry.addEventListener('dispose', () => { counts.geometry += 1; });
  material.addEventListener('dispose', () => { counts.material += 1; });
  texture.addEventListener('dispose', () => { counts.texture += 1; });

  disposeSceneResources(scene);
  disposeSceneResources(scene);
  assert.deepEqual(counts, { geometry: 1, material: 1, texture: 1 });
  assert.equal(scene.children.length, 0);
});
