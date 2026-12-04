import * as THREE from '../vendor/three/three.module.min.js';

const SIGNAL_COUNT = 48;
const ACCENT = '#D4FF3F';
const MODULE_DEFINITIONS = [
  { id: 'system-input', x: -4.45, y: -0.18, z: 0.02, width: 1.04 },
  { id: 'capture', x: -3.28, y: 0.16, z: -0.06, width: 1.02 },
  { id: 'preamp', x: -2.12, y: -0.12, z: 0.08, width: 1.02 },
  { id: 'rack', x: -0.96, y: 0.22, z: 0, width: 1.02 },
  { id: 'processing', x: 0.28, y: -0.16, z: -0.08, width: 1.18 },
  { id: 'plugins', x: 1.48, y: 0.14, z: 0.06, width: 1.02 },
  { id: 'output', x: 2.64, y: -0.08, z: 0, width: 1.02 },
  { id: 'engine-platform-core', x: 3.84, y: 0.18, z: -0.04, width: 1.18 },
];

const ANCHOR_LAYOUT = [
  ['system-input', 0, [-0.31, 0.43, 0.64]],
  ['engine-entry', 0, [0.29, -0.28, 0.64]],
  ['capture-port', 1, [-0.3, 0.42, 0.64]],
  ['device-route', 1, [0.29, -0.25, 0.64]],
  ['gate', 2, [-0.3, 0.4, 0.64]],
  ['filter', 2, [0.28, -0.03, 0.64]],
  ['unit-slot', 3, [-0.31, 0.4, 0.64]],
  ['chain-order', 3, [0.3, -0.31, 0.64]],
  ['eq', 4, [-0.34, 0.42, 0.64]],
  ['convolver', 4, [0, -0.06, 0.65]],
  ['spatial', 4, [0.34, 0.26, 0.64]],
  ['plugin-host', 5, [-0.3, 0.39, 0.64]],
  ['plugin-slot', 5, [0.29, -0.28, 0.64]],
  ['output-bus', 6, [-0.3, 0.38, 0.64]],
  ['limiter', 6, [0.29, -0.19, 0.64]],
  ['dsp-core', 7, [0, 0.12, 0.66]],
  ['memory', 7, [-0.34, 0.39, 0.64]],
  ['clock', 7, [0.34, -0.29, 0.64]],
  ['windows', 7, [-0.29, 0.78, 0.02]],
  ['linux', 7, [0.29, 0.78, 0.02]],
];

function clamp01(value) {
  const number = Number(value);
  if (!Number.isFinite(number)) return 0;
  return Math.min(1, Math.max(0, number));
}

function mulberry32(seed) {
  let state = seed >>> 0;
  return () => {
    state += 0x6d2b79f5;
    let value = state;
    value = Math.imul(value ^ (value >>> 15), value | 1);
    value ^= value + Math.imul(value ^ (value >>> 7), value | 61);
    return ((value ^ (value >>> 14)) >>> 0) / 4294967296;
  };
}

function roundedHousingGeometry(width, height, depth, radius = 0.08) {
  const halfWidth = width / 2;
  const halfHeight = height / 2;
  const shape = new THREE.Shape();
  shape.moveTo(-halfWidth + radius, -halfHeight);
  shape.lineTo(halfWidth - radius, -halfHeight);
  shape.quadraticCurveTo(halfWidth, -halfHeight, halfWidth, -halfHeight + radius);
  shape.lineTo(halfWidth, halfHeight - radius);
  shape.quadraticCurveTo(halfWidth, halfHeight, halfWidth - radius, halfHeight);
  shape.lineTo(-halfWidth + radius, halfHeight);
  shape.quadraticCurveTo(-halfWidth, halfHeight, -halfWidth, halfHeight - radius);
  shape.lineTo(-halfWidth, -halfHeight + radius);
  shape.quadraticCurveTo(-halfWidth, -halfHeight, -halfWidth + radius, -halfHeight);

  const geometry = new THREE.ExtrudeGeometry(shape, {
    depth: Math.max(0.02, depth - 0.08),
    steps: 1,
    bevelEnabled: true,
    bevelSegments: 2,
    bevelSize: 0.035,
    bevelThickness: 0.04,
    curveSegments: 4,
  });
  geometry.center();
  geometry.computeVertexNormals();
  return geometry;
}

function createMaterials() {
  return {
    metal: new THREE.MeshStandardMaterial({
      color: '#59616B', metalness: 0.9, roughness: 0.26,
    }),
    darkMetal: new THREE.MeshStandardMaterial({
      color: '#20252C', metalness: 0.78, roughness: 0.34,
    }),
    surface: new THREE.MeshStandardMaterial({
      color: '#12151A', metalness: 0.5, roughness: 0.42,
    }),
    pcb: new THREE.MeshStandardMaterial({
      color: '#123128', metalness: 0.22, roughness: 0.62,
    }),
    chip: new THREE.MeshStandardMaterial({
      color: '#080A0D', metalness: 0.28, roughness: 0.46,
    }),
    ceramic: new THREE.MeshStandardMaterial({
      color: '#A7ADA9', metalness: 0.12, roughness: 0.7,
    }),
    accent: new THREE.MeshStandardMaterial({
      color: ACCENT, emissive: ACCENT, emissiveIntensity: 0.35,
      metalness: 0.25, roughness: 0.3, toneMapped: false,
    }),
    glass: new THREE.MeshPhysicalMaterial({
      color: '#B5D5DC', metalness: 0, roughness: 0.08,
      transmission: 0.92, thickness: 0.12, ior: 1.45,
      transparent: true, opacity: 0.2, depthWrite: false,
      side: THREE.DoubleSide,
    }),
    housing: new THREE.MeshPhysicalMaterial({
      color: '#9DB4BD', metalness: 0, roughness: 0.12,
      transmission: 0.42, thickness: 0.16, ior: 1.4,
      transparent: true, opacity: 0.27, depthWrite: false,
      side: THREE.DoubleSide,
    }),
    cable: new THREE.MeshStandardMaterial({
      color: '#252D2B', metalness: 0.25, roughness: 0.58,
    }),
    edge: new THREE.LineBasicMaterial({
      color: '#84909A', transparent: true, opacity: 0.42,
    }),
    trace: new THREE.LineBasicMaterial({
      color: '#7EA764', transparent: true, opacity: 0.52,
    }),
    signal: new THREE.PointsMaterial({
      color: ACCENT, size: 0.052, sizeAttenuation: true,
      transparent: true, opacity: 0.95, depthWrite: false,
      blending: THREE.AdditiveBlending, toneMapped: false,
    }),
  };
}

function addBox(parent, name, material, position, scale, geometry = new THREE.BoxGeometry(1, 1, 1)) {
  const mesh = new THREE.Mesh(geometry, material);
  mesh.name = name;
  mesh.position.set(...position);
  mesh.scale.set(...scale);
  parent.add(mesh);
  return mesh;
}

function addEdges(parent, name, geometry, material, position = [0, 0, 0]) {
  const edges = new THREE.LineSegments(new THREE.EdgesGeometry(geometry, 28), material);
  edges.name = name;
  edges.position.set(...position);
  parent.add(edges);
  return edges;
}

function buildShell(root, materials) {
  const shell = new THREE.Group();
  shell.name = 'transparent-rack-shell';
  root.add(shell);

  const baseGeometry = new THREE.BoxGeometry(10.9, 0.08, 2.05);
  const base = new THREE.Mesh(baseGeometry, materials.darkMetal);
  base.name = 'base-plate';
  base.position.y = -1.22;
  shell.add(base);
  addEdges(shell, 'base-plate-edges', baseGeometry, materials.edge, [0, -1.22, 0]);

  const topGeometry = new THREE.BoxGeometry(10.86, 0.035, 2.02);
  const top = new THREE.Mesh(topGeometry, materials.glass);
  top.name = 'glass-top';
  top.position.y = 1.26;
  top.renderOrder = 3;
  shell.add(top);
  addEdges(shell, 'glass-top-edges', topGeometry, materials.edge, [0, 1.26, 0]);

  for (const side of [-1, 1]) {
    const sideGeometry = new THREE.BoxGeometry(0.035, 2.36, 2.02);
    const panel = new THREE.Mesh(sideGeometry, materials.glass);
    panel.name = side < 0 ? 'glass-side-left' : 'glass-side-right';
    panel.position.set(side * 5.43, 0.02, 0);
    panel.renderOrder = 3;
    shell.add(panel);
    addEdges(shell, `${panel.name}-edges`, sideGeometry, materials.edge, panel.position.toArray());
  }

  for (const y of [-1.14, 1.18]) {
    for (const z of [-0.98, 0.98]) {
      addBox(shell, 'long-frame-rail', materials.metal, [0, y, z], [10.9, 0.08, 0.08]);
    }
  }
  for (const x of [-5.42, 5.42]) {
    for (const z of [-0.98, 0.98]) {
      addBox(shell, 'upright-frame-rail', materials.metal, [x, 0.02, z], [0.08, 2.36, 0.08]);
    }
    addBox(shell, 'rack-cross-brace', materials.darkMetal, [x, -1.14, 0], [0.08, 0.08, 1.96]);
    addBox(shell, 'rack-top-brace', materials.darkMetal, [x, 1.18, 0], [0.08, 0.08, 1.96]);
  }

  addBox(shell, 'front-accent-rail', materials.accent, [0, 1.18, 1.025], [10.55, 0.014, 0.014]);
  addBox(shell, 'rear-accent-rail', materials.accent, [0, -1.14, -1.025], [10.55, 0.012, 0.012]);

  for (const x of [-4.85, 4.85]) {
    for (const z of [-0.78, 0.78]) {
      const foot = new THREE.Mesh(new THREE.CylinderGeometry(0.09, 0.11, 0.12, 12), materials.darkMetal);
      foot.name = 'rack-foot';
      foot.position.set(x, -1.31, z);
      shell.add(foot);
    }
  }

  const portGeometry = new THREE.CylinderGeometry(0.075, 0.075, 0.09, 16);
  portGeometry.rotateZ(Math.PI / 2);
  const socketGeometry = new THREE.CylinderGeometry(0.038, 0.038, 0.095, 12);
  socketGeometry.rotateZ(Math.PI / 2);
  for (const side of [-1, 1]) {
    addBox(
      shell,
      'external-io-plate',
      materials.surface,
      [side * 5.45, -0.48, 0],
      [0.06, 0.58, 1.52],
    );
    for (const z of [-0.48, 0, 0.48]) {
      const port = new THREE.Mesh(portGeometry, materials.metal);
      port.name = 'external-connector-port';
      port.position.set(side * 5.5, -0.48, z);
      shell.add(port);
      const socket = new THREE.Mesh(socketGeometry, materials.chip);
      socket.name = 'external-connector-socket';
      socket.position.set(side * 5.505, -0.48, z);
      shell.add(socket);
    }
  }

  return shell;
}

function buildModule(root, definition, index, materials) {
  const module = new THREE.Group();
  module.name = definition.id;
  module.position.set(definition.x, definition.y, definition.z);
  module.userData.basePosition = module.position.clone();
  module.userData.explodedOffset = new THREE.Vector3(
    (index - 3.5) * 0.17,
    index % 2 === 0 ? -0.42 : 0.48,
    ((index % 3) - 1) * 0.36,
  );
  module.userData.chapterIndex = index;
  const glowMaterial = materials.accent.clone();
  glowMaterial.emissiveIntensity = 0.22;
  module.userData.glowMaterial = glowMaterial;
  root.add(module);

  const width = definition.width;
  const height = 1.42;
  const depth = 1.08;
  const housingGeometry = roundedHousingGeometry(width, height, depth);
  const housing = new THREE.Mesh(housingGeometry, materials.housing);
  housing.name = 'transparent-module-housing';
  housing.renderOrder = 2;
  module.add(housing);
  addEdges(module, 'module-housing-edges', housingGeometry, materials.edge);

  addBox(
    module,
    'visible-pcb',
    materials.pcb,
    [0, 0.01, 0.29],
    [width * 0.8, height * 0.7, 0.045],
  );

  addBox(module, 'module-accent-top', glowMaterial, [0, 0.61, 0.555], [width * 0.76, 0.026, 0.028]);
  addBox(module, 'module-accent-bottom', glowMaterial, [0, -0.59, 0.555], [width * 0.76, 0.018, 0.024]);
  addBox(module, 'module-side-accent', glowMaterial, [-width * 0.455, 0, 0.49], [0.018, 0.92, 0.025]);

  const random = mulberry32(0xa0d5f00d + index * 7919);
  const chipGeometry = new THREE.BoxGeometry(1, 1, 1);
  const chipPositions = [];
  const chipCount = index === 7 ? 7 : 8;
  for (let chipIndex = 0; chipIndex < chipCount; chipIndex += 1) {
    const column = chipIndex % 3;
    const row = Math.floor(chipIndex / 3);
    const x = -0.29 + column * 0.29 + (random() - 0.5) * 0.035;
    const y = 0.37 - row * 0.25 + (random() - 0.5) * 0.025;
    const chipWidth = 0.13 + random() * 0.08;
    const chipHeight = 0.075 + random() * 0.055;
    const chip = addBox(
      module,
      'pcb-chip',
      materials.chip,
      [x, y, 0.345 + random() * 0.018],
      [chipWidth, chipHeight, 0.065],
      chipGeometry,
    );
    chipPositions.push([x, y]);
    if (random() > 0.35) {
      addBox(module, 'chip-pin', materials.metal, [x - chipWidth / 2 - 0.012, y, 0.35], [0.024, chipHeight * 0.72, 0.035], chipGeometry);
      addBox(module, 'chip-pin', materials.metal, [x + chipWidth / 2 + 0.012, y, 0.35], [0.024, chipHeight * 0.72, 0.035], chipGeometry);
    }
  }

  if (index === 7) {
    addBox(module, 'dsp-core-package', materials.darkMetal, [0, 0.12, 0.385], [0.42, 0.28, 0.09], chipGeometry);
    addBox(module, 'dsp-core-die', materials.accent, [0, 0.12, 0.438], [0.22, 0.13, 0.018], chipGeometry);
    addBox(module, 'clock-oscillator', materials.metal, [0.31, -0.27, 0.37], [0.18, 0.1, 0.08], chipGeometry);
    for (const side of [-1, 1]) {
      addBox(module, 'platform-blade', materials.darkMetal, [side * 0.29, 0.77, -0.12], [0.38, 0.16, 0.42], chipGeometry);
      addBox(module, 'platform-blade-accent', glowMaterial, [side * 0.29, 0.86, -0.12], [0.28, 0.014, 0.32], chipGeometry);
    }
  }

  if (index === 3) {
    for (const y of [-0.34, -0.08, 0.18, 0.44]) {
      addBox(module, 'rack-unit-slot', materials.metal, [0, y, 0.405], [width * 0.66, 0.025, 0.035], chipGeometry);
    }
  }

  if (index === 5) {
    for (const x of [-0.28, 0, 0.28]) {
      addBox(module, 'plugin-slot-frame', materials.metal, [x, -0.15, 0.415], [0.2, 0.32, 0.04], chipGeometry);
      addBox(module, 'plugin-slot-accent', glowMaterial, [x, -0.32, 0.44], [0.15, 0.018, 0.018], chipGeometry);
    }
  }

  const capacitorGeometry = new THREE.CylinderGeometry(0.032, 0.032, 0.085, 10);
  capacitorGeometry.rotateX(Math.PI / 2);
  for (let capacitorIndex = 0; capacitorIndex < 4; capacitorIndex += 1) {
    const capacitor = new THREE.Mesh(capacitorGeometry, materials.ceramic);
    capacitor.name = 'pcb-capacitor';
    capacitor.position.set(
      -0.34 + random() * 0.68,
      -0.42 + random() * 0.84,
      0.365,
    );
    module.add(capacitor);
  }

  const tracePositions = [];
  for (let traceIndex = 0; traceIndex < chipPositions.length; traceIndex += 1) {
    const [x, y] = chipPositions[traceIndex];
    const edgeX = traceIndex % 2 === 0 ? -width * 0.37 : width * 0.37;
    const edgeY = y + (random() - 0.5) * 0.18;
    tracePositions.push(
      x, y, 0.318,
      (x + edgeX) / 2, y + (random() - 0.5) * 0.08, 0.318,
      (x + edgeX) / 2, y + (random() - 0.5) * 0.08, 0.318,
      edgeX, edgeY, 0.318,
    );
  }
  const traceGeometry = new THREE.BufferGeometry();
  traceGeometry.setAttribute('position', new THREE.Float32BufferAttribute(tracePositions, 3));
  const traces = new THREE.LineSegments(traceGeometry, materials.trace);
  traces.name = 'pcb-traces';
  module.add(traces);

  const connectorGeometry = new THREE.CylinderGeometry(0.062, 0.062, 0.09, 16);
  connectorGeometry.rotateX(Math.PI / 2);
  const socketGeometry = new THREE.CylinderGeometry(0.031, 0.031, 0.095, 12);
  socketGeometry.rotateX(Math.PI / 2);
  for (const x of [-width * 0.31, width * 0.31]) {
    const connector = new THREE.Mesh(connectorGeometry, materials.metal);
    connector.name = 'module-connector';
    connector.position.set(x, 0.48, 0.565);
    module.add(connector);
    const socket = new THREE.Mesh(socketGeometry, materials.chip);
    socket.name = 'module-connector-socket';
    socket.position.set(x, 0.48, 0.57);
    module.add(socket);
  }

  return module;
}

function buildSignalRoute(root, materials) {
  const curve = new THREE.CatmullRomCurve3([
    new THREE.Vector3(-5.12, -0.32, 0.72),
    new THREE.Vector3(-4.45, -0.2, 0.76),
    new THREE.Vector3(-3.28, 0.14, 0.8),
    new THREE.Vector3(-2.12, -0.14, 0.78),
    new THREE.Vector3(-0.96, 0.2, 0.82),
    new THREE.Vector3(0.28, -0.18, 0.84),
    new THREE.Vector3(1.48, 0.12, 0.82),
    new THREE.Vector3(2.64, -0.1, 0.8),
    new THREE.Vector3(3.84, 0.16, 0.82),
    new THREE.Vector3(5.12, -0.28, 0.72),
  ], false, 'catmullrom', 0.35);

  const cable = new THREE.Mesh(
    new THREE.TubeGeometry(curve, 180, 0.018, 6, false),
    materials.cable,
  );
  cable.name = 'visible-signal-cable';
  root.add(cable);

  const routeGeometry = new THREE.BufferGeometry().setFromPoints(curve.getPoints(180));
  const route = new THREE.Line(routeGeometry, materials.trace);
  route.name = 'signal-route-guide';
  route.position.z = 0.012;
  root.add(route);

  const positions = new Float32Array(SIGNAL_COUNT * 3);
  const geometry = new THREE.BufferGeometry();
  const attribute = new THREE.BufferAttribute(positions, 3);
  attribute.setUsage(THREE.DynamicDrawUsage);
  geometry.setAttribute('position', attribute);
  const points = new THREE.Points(geometry, materials.signal);
  points.name = 'moving-signal-points';
  points.frustumCulled = false;
  root.add(points);

  const sample = new THREE.Vector3();
  const updateSignals = (phase) => {
    const safePhase = Number.isFinite(phase) ? phase : 0;
    for (let index = 0; index < SIGNAL_COUNT; index += 1) {
      const t = ((index / SIGNAL_COUNT + safePhase) % 1 + 1) % 1;
      curve.getPoint(t, sample);
      positions[index * 3] = sample.x;
      positions[index * 3 + 1] = sample.y;
      positions[index * 3 + 2] = sample.z;
    }
    attribute.needsUpdate = true;
  };
  updateSignals(0);

  return { curve, points, positions, updateSignals };
}

function collectTextureCounts(root) {
  const materials = new Set();
  root.traverse((object) => {
    if (!object.material) return;
    for (const material of Array.isArray(object.material) ? object.material : [object.material]) {
      materials.add(material);
    }
  });

  let textures = 0;
  let imageTextures = 0;
  let videoTextures = 0;
  for (const material of materials) {
    for (const value of Object.values(material)) {
      if (!value?.isTexture) continue;
      textures += 1;
      if (value.isImageTexture) imageTextures += 1;
      if (value.isVideoTexture) videoTextures += 1;
    }
  }
  return { textures, imageTextures, videoTextures };
}

export function createSignalChain() {
  const root = new THREE.Group();
  root.name = 'AuraDSP-procedural-signal-chain';
  const materials = createMaterials();
  const shell = buildShell(root, materials);
  const modules = MODULE_DEFINITIONS.map((definition, index) => (
    buildModule(root, definition, index, materials)
  ));

  const anchors = {};
  const anchorModules = {};
  for (const [id, moduleIndex, position] of ANCHOR_LAYOUT) {
    const anchor = new THREE.Object3D();
    anchor.name = id;
    anchor.position.set(...position);
    modules[moduleIndex].add(anchor);
    anchors[id] = anchor;
    anchorModules[id] = moduleIndex;
  }

  const { curve, points, positions, updateSignals } = buildSignalRoute(root, materials);
  root.updateMatrixWorld(true);

  let meshCount = 0;
  root.traverse((object) => {
    if (object.isMesh) meshCount += 1;
  });
  const textureCounts = collectTextureCounts(root);
  const anchorNames = Object.keys(anchors);

  const setExplosion = (amount, updateMatrixWorld = true) => {
    const clamped = clamp01(amount);
    for (const module of modules) {
      module.position.copy(module.userData.basePosition).addScaledVector(
        module.userData.explodedOffset,
        clamped,
      );
    }
    if (updateMatrixWorld) root.updateMatrixWorld(true);
  };

  const diagnostics = () => {
    let finiteSignals = true;
    for (const value of positions) {
      if (!Number.isFinite(value)) {
        finiteSignals = false;
        break;
      }
    }
    return {
      modules: modules.length,
      moduleCount: modules.length,
      moduleNames: modules.map((module) => module.name),
      anchorCount: anchorNames.length,
      anchors: [...anchorNames],
      meshes: meshCount,
      ...textureCounts,
      signalCount: SIGNAL_COUNT,
      finiteSignals,
    };
  };

  return {
    root,
    modules,
    anchors,
    anchorModules,
    materials,
    shell,
    signalCurve: curve,
    signalPoints: points,
    signalPositions: positions,
    signalCount: SIGNAL_COUNT,
    setExplosion,
    updateSignals,
    diagnostics,
  };
}
