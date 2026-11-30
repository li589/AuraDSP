import * as THREE from '../vendor/three/three.module.min.js';
import { createSignalChain } from './signal-chain.mjs';

export const VIEWS = [
  {
    id: 'overview', target: [0, 0.02, 0], offset: [-0.8, 3.8, 13.5],
    fov: 32, roll: -0.035, moduleIndex: -1,
    progressTarget: [-4.05, -0.02, 0.18], progressOffset: [-2.4, 1.25, 4.5],
  },
  {
    id: 'capture', target: [-3.25, 0.14, 0.16], offset: [-1.9, 1.1, 3.9],
    fov: 28, roll: 0.045, moduleIndex: 1,
  },
  {
    id: 'preamp', target: [-2.1, -0.1, 0.16], offset: [-1.55, 0.95, 3.7],
    fov: 28, roll: -0.035, moduleIndex: 2,
  },
  {
    id: 'rack', target: [-0.95, 0.2, 0.12], offset: [-1.45, 1.05, 3.65],
    fov: 28, roll: 0.025, moduleIndex: 3,
  },
  {
    id: 'processing', target: [0.28, -0.14, 0.16], offset: [-1.85, 1.2, 4.25],
    fov: 27, roll: -0.045, moduleIndex: 4,
  },
  {
    id: 'plugins', target: [1.48, 0.12, 0.16], offset: [-1.65, 1.0, 3.7],
    fov: 28, roll: 0.035, moduleIndex: 5,
  },
  {
    id: 'output', target: [2.64, -0.07, 0.16], offset: [-1.55, 0.95, 3.7],
    fov: 28, roll: -0.025, moduleIndex: 6,
  },
  {
    id: 'engine', target: [3.82, 0.2, 0.14], offset: [-2.15, 1.35, 4.45],
    fov: 27, roll: 0.04, moduleIndex: 7,
  },
  {
    id: 'platforms', target: [3.84, 0.54, -0.04], offset: [-1.85, 1.45, 3.95],
    fov: 27, roll: -0.03, moduleIndex: 7,
  },
  {
    id: 'final-overview', target: [0, 0.04, 0], offset: [0.8, 3.65, 13.2],
    fov: 32, roll: 0.035, moduleIndex: -1,
  },
];

const UP = new THREE.Vector3(0, 1, 0);

export function getCameraLayout(width, height) {
  const safeWidth = Math.max(1, Math.round(Number(width) || 1));
  const safeHeight = Math.max(1, Math.round(Number(height) || 1));
  const mobile = safeWidth <= 720 && safeHeight > 500;
  const compactPortrait = mobile && safeHeight <= 700;
  return {
    width: safeWidth,
    height: safeHeight,
    mobile,
    compactPortrait,
    viewOffsetX: mobile ? 0 : -safeWidth * 0.18,
    viewOffsetY: compactPortrait ? safeHeight * 0.18 : mobile ? -safeHeight * 0.025 : 0,
    safeBounds: {
      minX: mobile ? -0.9 : safeWidth <= 1100 ? -0.08 : -0.24,
      maxX: 0.9,
      minY: compactPortrait ? 0.12 : -0.84,
      maxY: compactPortrait ? 0.55 : 0.84,
    },
  };
}

function applyCameraLayout(camera, layout) {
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

export function fitCameraDistance(camera, box, {
  target,
  direction,
  safeBounds,
  minDistance = 0.05,
  maxDistance = Number.POSITIVE_INFINITY,
} = {}) {
  if (!target?.isVector3 || !direction?.isVector3 || !box?.isBox3 || !safeBounds) {
    throw new TypeError('fitCameraDistance requires a Three.js camera, box, target, direction, and safe bounds.');
  }
  const length = direction.length();
  if (!Number.isFinite(length) || length < 1e-8) {
    throw new TypeError('fitCameraDistance requires a non-zero camera direction.');
  }
  const backX = direction.x / length;
  const backY = direction.y / length;
  const backZ = direction.z / length;

  let rightX = backZ;
  let rightY = 0;
  let rightZ = -backX;
  let rightLength = Math.hypot(rightX, rightZ);
  if (rightLength < 1e-8) {
    rightX = 1;
    rightZ = 0;
    rightLength = 1;
  }
  rightX /= rightLength;
  rightZ /= rightLength;
  const upX = backY * rightZ - backZ * rightY;
  const upY = backZ * rightX - backX * rightZ;
  const upZ = backX * rightY - backY * rightX;

  const projection = camera.projectionMatrix.elements;
  const scaleX = projection[0];
  const scaleY = projection[5];
  const offsetX = projection[8];
  const offsetY = projection[9];
  let distance = minDistance;

  for (const x of [box.min.x, box.max.x]) {
    for (const y of [box.min.y, box.max.y]) {
      for (const z of [box.min.z, box.max.z]) {
        const dx = x - target.x;
        const dy = y - target.y;
        const dz = z - target.z;
        const cameraX = dx * rightX + dy * rightY + dz * rightZ;
        const cameraY = dx * upX + dy * upY + dz * upZ;
        const cameraZ = dx * backX + dy * backY + dz * backZ;
        distance = Math.max(distance, cameraZ + camera.near);

        for (const bound of [safeBounds.minX, safeBounds.maxX]) {
          const denominator = bound + offsetX;
          if (Math.abs(denominator) < 1e-10) continue;
          distance = Math.max(
            distance,
            (scaleX * cameraX + offsetX * cameraZ + bound * cameraZ) / denominator,
          );
        }
        for (const bound of [safeBounds.minY, safeBounds.maxY]) {
          const denominator = bound + offsetY;
          if (Math.abs(denominator) < 1e-10) continue;
          distance = Math.max(
            distance,
            (scaleY * cameraY + offsetY * cameraZ + bound * cameraZ) / denominator,
          );
        }
      }
    }
  }
  return Math.min(maxDistance, distance);
}

export function createCameraBoundsTracker(product) {
  const assembled = new THREE.Box3().setFromObject(product.root);
  product.setExplosion(1);
  product.root.updateMatrixWorld(true);
  const exploded = new THREE.Box3().setFromObject(product.root);
  product.setExplosion(0);
  product.root.updateMatrixWorld(true);

  const moduleBounds = product.modules.map((module) => {
    const world = new THREE.Box3().setFromObject(module);
    world.applyMatrix4(module.matrixWorld.clone().invert());
    for (const [id, moduleIndex] of Object.entries(product.anchorModules)) {
      if (moduleIndex === product.modules.indexOf(module)) {
        world.expandByPoint(product.anchors[id].position);
      }
    }
    return world;
  });

  return {
    root(explosion = 0, target = new THREE.Box3()) {
      const amount = clamp(explosion, 0, 1);
      target.min.lerpVectors(assembled.min, exploded.min, amount);
      target.max.lerpVectors(assembled.max, exploded.max, amount);
      return target.applyMatrix4(product.root.matrixWorld);
    },
    module(index, target = new THREE.Box3()) {
      return target.copy(moduleBounds[index]).applyMatrix4(product.modules[index].matrixWorld);
    },
  };
}

export function shouldAdvanceSignal(state = {}) {
  return state.signalFlow !== false && !state.reduced;
}

export function disposeSceneResources(scene) {
  if (!scene) return;
  const geometries = new Set();
  const materials = new Set();
  const textures = new Set();
  scene.traverse((object) => {
    if (object.geometry) geometries.add(object.geometry);
    if (!object.material) return;
    for (const material of Array.isArray(object.material) ? object.material : [object.material]) {
      materials.add(material);
      for (const value of Object.values(material)) {
        if (value?.isTexture) textures.add(value);
      }
    }
  });
  for (const texture of textures) texture.dispose();
  for (const material of materials) material.dispose();
  for (const geometry of geometries) geometry.dispose();
  scene.clear();
}

function clamp(value, min, max) {
  const number = Number(value);
  if (!Number.isFinite(number)) return min;
  return Math.min(max, Math.max(min, number));
}

function finiteDelta(value) {
  const number = Number(value);
  return Number.isFinite(number) ? Math.min(0.05, Math.max(0, number)) : 1 / 60;
}

function createStudioEnvironment(renderer) {
  const studio = new THREE.Scene();
  studio.background = new THREE.Color('#06080B');

  const room = new THREE.Mesh(
    new THREE.BoxGeometry(24, 18, 24),
    new THREE.MeshBasicMaterial({ color: '#11161C', side: THREE.BackSide }),
  );
  studio.add(room);

  const addStrip = (width, height, position, intensity, tint = '#FFFFFF') => {
    const color = new THREE.Color(tint).multiplyScalar(intensity);
    const panel = new THREE.Mesh(
      new THREE.PlaneGeometry(width, height),
      new THREE.MeshBasicMaterial({ color, side: THREE.DoubleSide }),
    );
    panel.position.set(...position);
    panel.lookAt(0, 0, 0);
    studio.add(panel);
  };

  addStrip(3, 12, [-5, 4, 5], 5.5, '#E9F2FF');
  addStrip(2, 10, [5, 2, -4], 3.8, '#D4FF3F');
  addStrip(8, 2, [0, 7, 1], 3.2, '#FFFFFF');
  addStrip(4, 4, [0, -5, 4], 1.1, '#8DA0B5');

  const pmrem = new THREE.PMREMGenerator(renderer);
  let environment;
  try {
    environment = pmrem.fromScene(studio, 0.055, 0.1, 50);
  } finally {
    pmrem.dispose();
    studio.traverse((object) => {
      object.geometry?.dispose();
      if (object.material) {
        const materials = Array.isArray(object.material) ? object.material : [object.material];
        for (const material of materials) material.dispose();
      }
    });
  }
  return environment;
}

function anchorId(value) {
  return typeof value === 'string' && value.length > 0 ? value : null;
}

export class ProductRenderer {
  constructor(canvas, { onReady = () => {}, onError = () => {} } = {}) {
    this.canvas = canvas;
    this.onReady = onReady;
    this.onError = onError;
    this.ready = false;
    this.failed = false;
    this.disposed = false;
    this.currentChapter = -1;
    this.frameCount = 0;
    this.framesRendered = 0;
    this.signalPhase = 0;
    this.currentExplosion = 0;
    this.currentRoll = VIEWS[0].roll;
    this.currentZoom = 1;
    this.targetZoom = 1;
    this.orbit = { x: 0, y: 0 };
    this.currentOrbit = { x: 0, y: 0 };
    this.activeFocus = null;
    this.currentState = {
      index: 0,
      progress: 0,
      reduced: false,
      signalFlow: true,
      pin: null,
      hover: null,
    };
    this.width = 1;
    this.height = 1;
    this.mobile = false;
    this.lowPower = false;
    this.moduleCount = 0;
    this.anchorCount = 0;
    this.meshCount = 0;
    this.cameraLayout = getCameraLayout(1, 1);

    this.canvas.dataset.engine = 'three-webgl2';
    this.canvas.dataset.ready = 'false';

    try {
      const probe = document.createElement('canvas').getContext('webgl2');
      if (!probe) throw new Error('WebGL2 is required for the AuraDSP signal-chain renderer.');
      probe.getExtension('WEBGL_lose_context')?.loseContext();
      this.gl = new THREE.WebGLRenderer({
        canvas,
        antialias: true,
        alpha: true,
        powerPreference: 'low-power',
      });
      const context = this.gl.getContext();
      if (!context) {
        throw new Error('WebGL2 is required for the AuraDSP signal-chain renderer.');
      }
      const version = context.getParameter(context.VERSION);
      if (typeof version !== 'string' || !version.includes('WebGL 2')) {
        throw new Error('WebGL2 is required for the AuraDSP signal-chain renderer.');
      }

      this.lowPower = Boolean(
        navigator.connection?.saveData
        || navigator.deviceMemory <= 2
        || navigator.hardwareConcurrency <= 4,
      );
      this.pixelRatioCap = this.lowPower ? 1 : this.mobile ? 1.25 : 1.5;
      this.gl.setPixelRatio(Math.min(window.devicePixelRatio || 1, this.pixelRatioCap));
      this.gl.setClearColor(0x000000, 0);
      this.gl.toneMapping = THREE.ACESFilmicToneMapping;
      this.gl.toneMappingExposure = 1.08;
      this.gl.outputColorSpace = THREE.SRGBColorSpace;
      this.gl.transmissionResolutionScale = this.lowPower ? 0.45 : 0.75;

      this.scene = new THREE.Scene();
      this.camera = new THREE.PerspectiveCamera(VIEWS[0].fov, 1, 0.05, 80);
      this.cameraTarget = new THREE.Vector3(...VIEWS[0].target);
      this.cameraOffset = new THREE.Vector3(...VIEWS[0].offset);
      this.desiredTarget = new THREE.Vector3();
      this.desiredOffset = new THREE.Vector3();
      this.progressTarget = new THREE.Vector3(...VIEWS[0].progressTarget);
      this.progressOffset = new THREE.Vector3(...VIEWS[0].progressOffset);
      this.orbitOffset = new THREE.Vector3();
      this.orbitAxis = new THREE.Vector3();
      this.focusPoint = new THREE.Vector3();
      this.lightOffset = new THREE.Vector3(0, 0.25, 0.45);
      this.projectPoint = new THREE.Vector3();
      this.fitDirection = new THREE.Vector3();
      this.subjectFitBox = new THREE.Box3();
      this.scene.matrixWorldAutoUpdate = false;

      this.environment = createStudioEnvironment(this.gl);
      this.scene.environment = this.environment.texture;
      this.scene.environmentIntensity = 0.62;

      const key = new THREE.DirectionalLight('#F2F6FF', 2.5);
      key.position.set(-4, 6, 7);
      const fill = new THREE.DirectionalLight('#AFC7E8', 1.05);
      fill.position.set(5, 1, 4);
      const rim = new THREE.DirectionalLight('#D4FF3F', 0.85);
      rim.position.set(2, 4, -5);
      const hemisphere = new THREE.HemisphereLight('#DCE9F5', '#171B20', 0.7);
      this.accentLight = new THREE.PointLight('#D4FF3F', 5.5, 11, 2);
      this.accentLight.position.set(0, 1.4, 3.2);
      this.scene.add(key, fill, rim, hemisphere, this.accentLight);

      this.product = createSignalChain();
      this.scene.add(this.product.root);
      this.product.updateSignals(0);
      const productDiagnostics = this.product.diagnostics();
      this.meshCount = productDiagnostics.meshes;
      this.moduleCount = productDiagnostics.modules;
      this.anchorCount = productDiagnostics.anchorCount;
      this.cameraBounds = createCameraBoundsTracker(this.product);
      this.scene.updateMatrixWorld(true);

      this.camera.position.copy(this.cameraTarget).add(this.cameraOffset);
      this.camera.lookAt(this.cameraTarget);

      this.handleContextLost = (event) => {
        event.preventDefault();
        this.ready = false;
        this.failed = true;
        this.canvas.dataset.ready = 'false';
        this.onError(new Error('The WebGL context was lost. Reload to restore the 3D stage.'));
      };
      canvas.addEventListener('webglcontextlost', this.handleContextLost, false);

      this.resize();
      this.product.root.rotation.z = this.currentRoll;
      this.scene.updateMatrixWorld(true);
      this.desiredTarget.fromArray(VIEWS[0].target);
      this.product.root.localToWorld(this.desiredTarget);
      this.cameraBounds.root(0, this.subjectFitBox);
      this.fitDirection.fromArray(VIEWS[0].offset).normalize();
      const initialDistance = fitCameraDistance(this.camera, this.subjectFitBox, {
        target: this.desiredTarget,
        direction: this.fitDirection,
        safeBounds: this.cameraLayout.safeBounds,
      });
      this.cameraTarget.copy(this.desiredTarget);
      this.cameraOffset.copy(this.fitDirection).multiplyScalar(initialDistance);
      this.camera.position.copy(this.cameraTarget).add(this.cameraOffset);
      this.camera.lookAt(this.cameraTarget);
      this.camera.updateMatrixWorld(true);
      this.writeDataset(0, VIEWS[0].id);
      this.ready = true;
      this.canvas.dataset.ready = 'true';
      this.onReady();
    } catch (error) {
      this.dispose();
      this.canvas.dataset.error = error instanceof Error ? error.message : String(error);
      this.onError(error);
    }
  }

  resize() {
    if (this.failed || this.disposed || !this.gl) return;
    const rect = this.canvas.getBoundingClientRect();
    this.width = Math.max(1, Math.round(rect.width || window.innerWidth || 1));
    this.height = Math.max(1, Math.round(rect.height || window.innerHeight || 1));
    this.cameraLayout = getCameraLayout(this.width, this.height);
    this.mobile = this.cameraLayout.mobile;
    this.pixelRatioCap = this.lowPower ? 1 : this.mobile ? 1.25 : 1.5;
    this.gl.setPixelRatio(Math.min(window.devicePixelRatio || 1, this.pixelRatioCap));
    this.gl.setSize(this.width, this.height, false);
    applyCameraLayout(this.camera, this.cameraLayout);
  }

  resetOrbit() {
    if (!this.orbit) return;
    this.orbit.x = 0;
    this.orbit.y = 0;
  }

  orbitBy(dx, dy) {
    if (!this.orbit || this.failed || this.disposed) return;
    const horizontal = Number(dx);
    const vertical = Number(dy);
    if (Number.isFinite(horizontal)) this.orbit.x += horizontal * 0.006;
    if (Number.isFinite(vertical)) {
      this.orbit.y = clamp(this.orbit.y + vertical * 0.005, -0.72, 0.72);
    }
  }

  zoomBy(delta) {
    if (this.failed || this.disposed) return;
    const amount = Number(delta);
    if (!Number.isFinite(amount)) return;
    this.targetZoom = clamp(this.targetZoom * Math.exp(amount * 0.001), 0.55, 1.8);
  }

  reset() {
    if (this.failed || this.disposed) return;
    this.resetOrbit();
    this.orbit.x = 0;
    this.orbit.y = 0;
    this.currentOrbit.x = 0;
    this.currentOrbit.y = 0;
    this.targetZoom = 1;
    this.currentZoom = 1;
    this.activeFocus = null;
  }

  targetFor(id) {
    if (this.disposed) return null;
    const anchor = this.product?.anchors[id];
    return anchor ? anchor.getWorldPosition(this.focusPoint) : null;
  }

  project(id) {
    if (!this.ready || this.disposed || !this.product?.anchors[id]) return null;
    this.scene.updateMatrixWorld(true);
    this.camera.updateMatrixWorld(true);
    const point = this.product.anchors[id].getWorldPosition(this.projectPoint);
    point.project(this.camera);
    return {
      x: (point.x * 0.5 + 0.5) * this.width,
      y: (-point.y * 0.5 + 0.5) * this.height,
      depth: point.z,
      visible: point.z >= -1 && point.z <= 1 && Math.abs(point.x) <= 1 && Math.abs(point.y) <= 1,
    };
  }

  writeDataset(index, viewName) {
    const dataset = this.canvas.dataset;
    dataset.engine = 'three-webgl2';
    dataset.ready = this.ready ? 'true' : 'false';
    dataset.chapter = String(index + 1);
    dataset.framesRendered = String(this.framesRendered);
    dataset.orbit = `${this.currentOrbit.x.toFixed(3)},${this.currentOrbit.y.toFixed(3)}`;
    dataset.zoom = this.currentZoom.toFixed(3);
    dataset.explosion = this.currentExplosion.toFixed(3);
    dataset.signalPhase = this.signalPhase.toFixed(4);
    dataset.signalFlow = this.currentState.signalFlow === false ? 'false' : 'true';
    dataset.meshes = String(this.meshCount);
    dataset.triangles = String(this.gl?.info?.render?.triangles || 0);
    dataset.modules = String(this.moduleCount);
    dataset.anchors = String(this.anchorCount);
    dataset.view = viewName;
  }

  render(state = {}, dt = 1 / 60) {
    if (!this.ready || this.failed || this.disposed) return;

    const delta = finiteDelta(dt);
    const index = clamp(Math.round(Number(state.index) || 0), 0, VIEWS.length - 1);
    const progress = clamp(Number(state.progress) || 0, 0, 1);
    const reduced = Boolean(state.reduced);
    const signalFlow = state.signalFlow !== false;
    const requestedExplosion = clamp(Number(state.explosion) || 0, 0, 100) / 100;
    const view = VIEWS[index];
    const damping = reduced ? 1 : 1 - Math.exp(-delta * 5.5);

    if (index !== this.currentChapter) {
      this.currentChapter = index;
      this.resetOrbit();
    }
    this.currentState.index = index;
    this.currentState.progress = progress;
    this.currentState.reduced = reduced;
    this.currentState.signalFlow = signalFlow;

    if (shouldAdvanceSignal(this.currentState)) {
      this.signalPhase = (this.signalPhase + delta * 0.105) % 1;
      this.product.updateSignals(this.signalPhase);
    }

    this.currentExplosion = THREE.MathUtils.lerp(this.currentExplosion, requestedExplosion, damping);
    this.currentRoll = THREE.MathUtils.lerp(this.currentRoll, view.roll, damping);
    this.product.root.rotation.z = this.currentRoll;
    this.product.setExplosion(this.currentExplosion, false);
    this.scene.updateMatrixWorld(true);

    const pin = anchorId(state.pin);
    const hover = anchorId(state.hover);
    this.currentState.pin = pin;
    this.currentState.hover = hover;
    const pinnedAnchor = pin && this.product.anchors[pin];
    const hoveredAnchor = !pinnedAnchor && hover && this.product.anchors[hover];
    this.activeFocus = pinnedAnchor ? pin : hoveredAnchor ? hover : null;

    this.desiredTarget.fromArray(view.target);
    this.desiredOffset.fromArray(view.offset);
    if (index === 0 && view.progressTarget && view.progressOffset) {
      this.desiredTarget.lerp(this.progressTarget, progress);
      this.desiredOffset.lerp(this.progressOffset, progress);
    }
    this.product.root.localToWorld(this.desiredTarget);

    if (pinnedAnchor) {
      this.product.anchors[this.activeFocus].getWorldPosition(this.focusPoint);
      this.desiredTarget.copy(this.focusPoint);
    }

    const subjectModuleIndex = pinnedAnchor
      ? this.product.anchorModules[this.activeFocus]
      : index === 0 && progress > 0.55
        ? 0
        : view.moduleIndex;
    if (subjectModuleIndex >= 0) {
      this.cameraBounds.module(subjectModuleIndex, this.subjectFitBox);
    } else {
      this.cameraBounds.root(this.currentExplosion, this.subjectFitBox);
    }

    this.camera.fov = THREE.MathUtils.lerp(this.camera.fov, view.fov, damping);
    this.camera.updateProjectionMatrix();
    this.fitDirection.copy(this.desiredOffset).normalize();
    const fittedDistance = fitCameraDistance(this.camera, this.subjectFitBox, {
      target: this.desiredTarget,
      direction: this.fitDirection,
      safeBounds: this.cameraLayout.safeBounds,
    });
    this.desiredOffset.copy(this.fitDirection).multiplyScalar(fittedDistance);

    this.cameraTarget.lerp(this.desiredTarget, damping);
    this.cameraOffset.lerp(this.desiredOffset, damping);
    this.currentOrbit.x = THREE.MathUtils.lerp(this.currentOrbit.x, this.orbit.x, damping);
    this.currentOrbit.y = THREE.MathUtils.lerp(this.currentOrbit.y, this.orbit.y, damping);
    this.currentZoom = THREE.MathUtils.lerp(this.currentZoom, this.targetZoom, damping);

    this.orbitOffset.copy(this.cameraOffset).multiplyScalar(this.currentZoom);
    this.orbitOffset.applyAxisAngle(UP, this.currentOrbit.x);
    this.orbitAxis.crossVectors(this.orbitOffset, UP);
    if (this.orbitAxis.lengthSq() > 1e-8) {
      this.orbitAxis.normalize();
      this.orbitOffset.applyAxisAngle(this.orbitAxis, this.currentOrbit.y);
    }
    this.camera.position.copy(this.cameraTarget).add(this.orbitOffset);
    this.camera.lookAt(this.cameraTarget);

    const focusedModule = this.activeFocus ? this.product.anchorModules[this.activeFocus] : -1;
    for (let moduleIndex = 0; moduleIndex < this.product.modules.length; moduleIndex += 1) {
      const glow = this.product.modules[moduleIndex].userData.glowMaterial;
      let targetIntensity = 0.16;
      if (moduleIndex === view.moduleIndex) targetIntensity = 0.42;
      if (moduleIndex === focusedModule) targetIntensity = this.activeFocus === pin ? 1.65 : 1.05;
      glow.emissiveIntensity = THREE.MathUtils.lerp(glow.emissiveIntensity, targetIntensity, damping);
    }

    if (this.activeFocus) {
      this.product.anchors[this.activeFocus].getWorldPosition(this.focusPoint);
      this.accentLight.position.copy(this.focusPoint).add(this.lightOffset);
      this.accentLight.intensity = THREE.MathUtils.lerp(this.accentLight.intensity, 9, damping);
    } else {
      this.accentLight.intensity = THREE.MathUtils.lerp(this.accentLight.intensity, 5.5, damping);
    }
    this.accentLight.updateMatrixWorld(true);

    this.gl.render(this.scene, this.camera);
    this.frameCount += 1;
    this.framesRendered = this.frameCount;
    const viewName = index === 0 && progress > 0.55 ? 'input' : view.id;
    this.writeDataset(index, viewName);
  }

  dispose() {
    if (this.disposed) return;
    this.disposed = true;
    this.ready = false;
    this.failed = true;
    if (this.handleContextLost) {
      this.canvas.removeEventListener('webglcontextlost', this.handleContextLost, false);
      this.handleContextLost = null;
    }
    if (this.scene) {
      this.scene.environment = null;
      disposeSceneResources(this.scene);
    }
    if (this.environment) {
      this.environment.dispose();
      this.environment = null;
    }
    if (this.gl) {
      this.gl.dispose();
      try {
        this.gl.forceContextLoss();
      } catch {}
      this.gl = null;
    }
    this.canvas.dataset.ready = 'false';
  }

  diagnostics() {
    const product = this.product?.diagnostics() || {
      modules: 0,
      moduleCount: 0,
      moduleNames: [],
      anchorCount: 0,
      anchors: [],
      meshes: 0,
      textures: 0,
      imageTextures: 0,
      videoTextures: 0,
      signalCount: 0,
      finiteSignals: false,
    };
    return {
      ready: this.ready,
      failed: this.failed,
      disposed: this.disposed,
      engine: 'Three.js WebGL2',
      ...product,
      meshCount: product.meshes,
      anchorNames: [...product.anchors],
      textures: product.textures,
      textureCount: product.textures,
      framesRendered: this.framesRendered,
      chapter: this.currentChapter < 0 ? 0 : this.currentChapter + 1,
      view: this.currentState.index === 0 && this.currentState.progress > 0.55 ? 'input' : VIEWS[Math.max(0, this.currentChapter)]?.id,
      orbit: { x: this.currentOrbit.x, y: this.currentOrbit.y },
      zoom: this.currentZoom,
      explosion: this.currentExplosion,
      signalPhase: this.signalPhase,
      pin: anchorId(this.currentState.pin),
      hover: anchorId(this.currentState.hover),
      reduced: Boolean(this.currentState.reduced),
      signalFlow: this.currentState.signalFlow !== false,
      mobile: this.mobile,
      safeBounds: { ...this.cameraLayout.safeBounds },
      drawCalls: this.gl?.info?.render?.calls || 0,
      triangles: this.gl?.info?.render?.triangles || 0,
      camera: this.camera?.position.toArray() || [],
      target: this.cameraTarget?.toArray() || [],
      pixelRatio: this.gl?.getPixelRatio() || 0,
      pixelRatioCap: this.pixelRatioCap || 0,
      transmissionScale: this.gl?.transmissionResolutionScale || 0,
      lowPower: this.lowPower,
      environmentTexture: Boolean(this.environment?.texture),
      width: this.width,
      height: this.height,
    };
  }
}
