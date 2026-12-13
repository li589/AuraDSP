import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../models/visualizer_themes.dart';
import 'visualizer_sprite_atlas.dart';
import 'visualizer_time_aware.dart';

typedef TornadoParticleMetrics = ({
  int particleCount,
  int trailSamples,
  int batchCount,
  double meanHeight,
  double centroidX,
  double mirrorError,
  double speed,
  double spread,
  double brightness,
  double meanParticleDiameter,
  double colorShift,
});

typedef TornadoCameraState = ({
  double progress,
  double distance,
  double yaw,
  double pitch,
  double projectionScale,
});

typedef TornadoAtlasBuffers = ({
  Float32List transforms,
  Float32List rects,
  Int32List colors,
  int spriteCount,
  int capacity,
});

/// Deterministic 3D helical particle flow inspired by the reference canvas.
///
/// The painter owns one reusable simulation and one set of typed atlas buffers.
/// Frames do not allocate particle objects, projection lists, paths, or shaders.
/// APP2-102: 色相按色环取模，长播不饱和到 LUT 末端。
int tornadoHueIndex(double phase) {
  if (!phase.isFinite) return 0;
  return (phase % 1.0 * 255.0).round().clamp(0, 255);
}

class TornadoParticlePainter extends CustomPainter
    implements VisualizerTimeAware {
  List<double> bands;
  VisualizerPalette palette;
  double bloom;
  double sensitivity;
  double time;

  final _TornadoParticleField _field = _TornadoParticleField();

  TornadoParticlePainter({
    required this.bands,
    required this.palette,
    required this.bloom,
    required this.time,
    this.sensitivity = 1.0,
  });

  void updateConfiguration({
    required List<double> bands,
    required VisualizerPalette palette,
    required double bloom,
    required double sensitivity,
  }) {
    this.bands = bands;
    this.palette = palette;
    this.bloom = bloom;
    this.sensitivity = sensitivity;
  }

  @override
  void setVisualizerTime(double time) => this.time = time;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    _field.render(canvas, size, time, bands, palette, bloom, sensitivity);
  }

  @override
  bool shouldRepaint(covariant TornadoParticlePainter oldDelegate) => true;

  @visibleForTesting
  Float32List get debugParticlePositions => _field.positions;

  @visibleForTesting
  Float32List get debugTrailHistory => _field.trailHistory;

  @visibleForTesting
  int get debugTrailHistoryCount => _field.trailHistoryCount;

  @visibleForTesting
  Float32List get debugHeadScreenPositions => _field.headScreenPositions;

  @visibleForTesting
  Float32List get debugTrailScreenPositions => _field.trailScreenPositions;

  @visibleForTesting
  TornadoAtlasBuffers get debugAtlasBuffers => _field.debugAtlasBuffers;

  @visibleForTesting
  TornadoParticleMetrics get debugParticleMetrics => _field.debugMetrics;

  @visibleForTesting
  TornadoCameraState get debugCameraState => _field.debugCameraState;
}

/// Reusable CPU simulation, projection, and atlas submission seam.
class _TornadoParticleField {
  static const int particleCount = 900;
  static const int trailSamples = 3;
  static const int _spriteCapacity = particleCount * (trailSamples + 1);
  static const double _tau = math.pi * 2;
  static const double _floor = -6.0;
  static const double _height = 12.0;
  static const double _cameraFar = 30.0;
  static const double _cameraNear = 18.0;
  static const double _introDuration = 2.4;

  static final Float32List _radiusProfile = _buildRadiusProfile();

  final Float32List _heightU = Float32List(particleCount);
  final Float32List _angle = Float32List(particleCount);
  final Float32List _seedHeight = Float32List(particleCount);
  final Float32List _seedAngle = Float32List(particleCount);
  final Float32List _seedPositions = Float32List(particleCount * 3);
  final Float32List _radiusJitter = Float32List(particleCount);
  final Float32List _riseSpeed = Float32List(particleCount);
  final Float32List _spinBias = Float32List(particleCount);
  final Float32List _particleSize = Float32List(particleCount);
  final Float32List _baseBrightness = Float32List(particleCount);
  final Float32List _colorPhase = Float32List(particleCount);
  final Int32List _tier = Int32List(particleCount);

  final Float32List positions = Float32List(particleCount * 3);
  final Float32List trailHistory = Float32List(
    particleCount * 3 * trailSamples,
  );
  final Float32List headScreenPositions = Float32List(particleCount * 2);
  final Float32List trailScreenPositions = Float32List(
    particleCount * trailSamples * 2,
  );
  final Float32List _depth = Float32List(particleCount);
  final Int32List _order = Int32List(particleCount);
  final Float32List _transforms = Float32List(_spriteCapacity * 4);
  final Float32List _rects = Float32List(_spriteCapacity * 4);
  final Int32List _colors = Int32List(_spriteCapacity);
  final Float32List _mirrorBins = Float32List(32);

  final VisualizerSpriteAtlas _atlas = VisualizerSpriteAtlas.instance;
  final Paint _batchPaint = Paint()
    ..filterQuality = FilterQuality.low
    ..isAntiAlias = true
    ..color = const Color(0xFFFFFFFF);
  final Int32List _colorLut = Int32List(256);

  VisualizerPalette? _lutPalette;
  double _lastTime = double.nan;
  double _flow = 0.0;
  double _smoothedBass = 0.0;
  double _smoothedMid = 0.0;
  double _smoothedTreble = 0.0;
  double _smoothedEnergy = 0.0;
  double _speedFactor = 1.0;
  double _spreadFactor = 1.0;
  double _brightness = 0.62;
  double _colorShift = 0.0;
  double _introElapsed = 0.0;
  double _cameraDistance = _cameraFar;
  double _cameraYaw = 0.48;
  double _cameraPitch = 0.28;
  double _diameterSum = 0.0;
  int _diameterSamples = 0;
  double _meanHeight = 0.0;
  double _centroidX = 0.0;
  double _mirrorError = 0.0;
  int _spriteCount = 0;
  int _batchCount = 0;
  int trailHistoryCount = 0;

  double _cosYaw = 1.0;
  double _sinYaw = 0.0;
  double _cosPitch = 1.0;
  double _sinPitch = 0.0;
  double _projectionScale = 1.0;
  double _pixelScale = 1.0;
  double _centerX = 0.0;
  double _centerY = 0.0;
  double _projectedX = 0.0;
  double _projectedY = 0.0;
  double _projectedDepth = 0.0;

  _TornadoParticleField() {
    final random = math.Random(0x70A0D);
    for (var i = 0; i < particleCount; i++) {
      _heightU[i] = random.nextDouble();
      // 黄金角步进替代纯随机相位：随机撒点会结块，旋转起来一片稀一片密
      // （用户实测"散布不均匀"）。留 0.18rad 抖动避免机械感。
      _angle[i] = (i * 2.399963229728653) % _tau + random.nextDouble() * 0.18;
      _radiusJitter[i] = 0.76 + random.nextDouble() * 0.48;
      _riseSpeed[i] = 0.78 + random.nextDouble() * 0.44;
      _spinBias[i] = 0.82 + random.nextDouble() * 0.36;
      _particleSize[i] = random.nextDouble();
      _baseBrightness[i] = 0.52 + random.nextDouble() * 0.48;
      _colorPhase[i] = random.nextDouble();
      _tier[i] = (random.nextDouble() * 4).floor().clamp(0, 3);
      _order[i] = i;
    }
    for (var i = 0; i < particleCount; i++) {
      _writePosition(i, _heightU[i], _angle[i], 1.0, positions, i * 3);
    }
    _seedHeight.setAll(0, _heightU);
    _seedAngle.setAll(0, _angle);
    _seedPositions.setAll(0, positions);
  }

  static Float32List _buildRadiusProfile() {
    final profile = Float32List(256);
    for (var i = 0; i < profile.length; i++) {
      // The reference projects its wide spawning mouth to the top of the screen.
      final t = i / 255.0;
      // 旧实现用 smoothstep 缓动两端，它在 t→0 处导数为 0，于是底部一整段
      // 半径几乎不变——视觉上是一根等粗的管道，而不是收拢的喇叭口。
      // 换成幂曲线：底部更细、开口更陡，中段才快速展开。
      final eased = math.pow(t, 1.9).toDouble();
      profile[i] = 0.13 + 3.92 * eased;
    }
    return profile;
  }

  void _reset() {
    _heightU.setAll(0, _seedHeight);
    _angle.setAll(0, _seedAngle);
    positions.setAll(0, _seedPositions);
    _flow = 0.0;
    _lastTime = double.nan;
    _smoothedBass = 0.0;
    _smoothedMid = 0.0;
    _smoothedTreble = 0.0;
    _smoothedEnergy = 0.0;
    _speedFactor = 1.0;
    _spreadFactor = 1.0;
    _brightness = 0.62;
    _colorShift = 0.0;
    _introElapsed = 0.0;
    _cameraDistance = _cameraFar;
    _cameraYaw = 0.48;
    _cameraPitch = 0.28;
    trailHistory.fillRange(0, trailHistory.length, 0.0);
    trailHistoryCount = 0;
  }

  void _step(double time, List<double> bands, double sensitivity) {
    if (!time.isFinite) time = 0.0;
    if (_lastTime.isFinite && time < _lastTime) _reset();
    final firstFrame = !_lastTime.isFinite;
    final dt = firstFrame ? 1.0 / 30.0 : (time - _lastTime).clamp(0.0, 0.1);
    _lastTime = time;
    if (!firstFrame && dt == 0.0) return;

    if (!firstFrame) {
      final stride = positions.length;
      for (var sample = trailSamples - 1; sample > 0; sample--) {
        final target = sample * stride;
        final source = (sample - 1) * stride;
        for (var offset = 0; offset < stride; offset++) {
          trailHistory[target + offset] = trailHistory[source + offset];
        }
      }
      for (var offset = 0; offset < stride; offset++) {
        trailHistory[offset] = positions[offset];
      }
      if (trailHistoryCount < trailSamples) trailHistoryCount++;
    }

    var bass = 0.0;
    var mid = 0.0;
    var treble = 0.0;
    final n = bands.length;
    if (n > 0) {
      final bassEnd = math.max(1, n ~/ 8);
      final midStart = n ~/ 4;
      final midEnd = math.max(midStart + 1, n ~/ 2);
      final trebleStart = (n * 3) ~/ 4;
      for (var i = 0; i < bassEnd; i++) {
        bass += bands[i].isFinite ? bands[i] : 0.0;
      }
      for (var i = midStart; i < midEnd; i++) {
        mid += bands[i].isFinite ? bands[i] : 0.0;
      }
      for (var i = trebleStart; i < n; i++) {
        treble += bands[i].isFinite ? bands[i] : 0.0;
      }
      bass = (bass / bassEnd * sensitivity).clamp(0.0, 1.25);
      mid = (mid / (midEnd - midStart) * sensitivity).clamp(0.0, 1.25);
      treble = (treble / (n - trebleStart) * sensitivity).clamp(0.0, 1.25);
    }
    final energy = (bass * 0.42 + mid * 0.38 + treble * 0.20).clamp(0.0, 1.0);
    if (firstFrame) {
      _smoothedBass = bass;
      _smoothedMid = mid;
      _smoothedTreble = treble;
      _smoothedEnergy = energy;
    } else {
      final audioEase = 1.0 - math.exp(-dt * 5.0);
      _smoothedBass += (bass - _smoothedBass) * audioEase;
      _smoothedMid += (mid - _smoothedMid) * audioEase;
      _smoothedTreble += (treble - _smoothedTreble) * audioEase;
      _smoothedEnergy += (energy - _smoothedEnergy) * audioEase;
    }

    final targetSpeed = 1.0 + _smoothedBass * 1.25 + _smoothedMid * 0.32;
    final targetSpread = 1.0 + _smoothedBass * 0.10 + _smoothedMid * 0.18;
    final targetBrightness = 0.62 + _smoothedEnergy * 0.38;
    if (firstFrame) {
      _speedFactor = targetSpeed;
      _spreadFactor = targetSpread;
      _brightness = targetBrightness;
    } else {
      final motionEase = 1.0 - math.exp(-dt * 4.0);
      _speedFactor += (targetSpeed - _speedFactor) * motionEase;
      _spreadFactor += (targetSpread - _spreadFactor) * motionEase;
      _brightness += (targetBrightness - _brightness) * motionEase;
    }
    _flow += dt * 0.50 * _speedFactor;
    _introElapsed = math.min(_introDuration, _introElapsed + dt);
    // 旧系数（mid*0.16 + treble*0.10）峰峰值不到 0.26，肉眼几乎看不出
    // 色彩在跟音频走。提高幅度并让低频参与，形成"随拍起伏"的色环。
    _colorShift = _smoothedBass * 0.26 +
        _smoothedMid * 0.34 +
        _smoothedTreble * 0.22;

    for (var i = 0; i < particleCount; i++) {
      final currentU = _heightU[i];
      final profileIndex = (currentU * 255.0).round().clamp(0, 255);
      // 半径比例即「外圈程度」：profile 从底部 0.20 涨到顶部 4.05。
      final radiusFraction =
          (_radiusProfile[profileIndex] * _radiusJitter[i] / 4.05).clamp(
            0.0,
            1.0,
          );
      // 旧系数 0.08 + 1.92*(1-r) 把内外圈速度差拉到约 25 倍：顶部（r≈1）
      // 几乎停滞，粒子几秒内全被吸到顶端堆成实心云，漏斗中段被抽空
      // （用户实测：顶部一片密、下面几乎全空，且要等很久才"稳定"）。
      // 压到约 2.3 倍——保留「内圈快、外圈慢」的观感，但顶部持续通过，
      // 密度呈下密上疏的漏斗，不再有死区。
      final riseWeight = 0.52 + 0.68 * (1.0 - radiusFraction);
      // 基础速度约 3.5 秒爬完整个高度（旧值一圈 7 秒以上）。
      final verticalVelocity =
          (0.220 + 0.060 * _riseSpeed[i]) * _speedFactor * riseWeight;
      var u = currentU + dt * verticalVelocity;
      if (u >= 1.0) u -= 1.0;
      _heightU[i] = u;
      final omega =
          (1.15 / (0.38 + u * 1.25) + 0.35 * _spinBias[i]) * _speedFactor;
      final angle = (_angle[i] + dt * omega) % _tau;
      _angle[i] = angle;
      _writePosition(i, u, angle, _spreadFactor, positions, i * 3);
    }
    _measureDistribution();
  }

  void _writePosition(
    int i,
    double u,
    double angle,
    double spread,
    Float32List out,
    int offset,
  ) {
    u = u.clamp(0.0, 1.0);
    final profileIndex = (u * 255.0).round().clamp(0, 255);
    final radius = _radiusProfile[profileIndex] * _radiusJitter[i] * spread;
    // 横向弯曲与湍流都必须跟着当地半径走。旧实现给定值（bend ±0.38、
    // turbulence ±0.12），而底部半径只有 0.13：整根细柱被甩出约 3 倍半径，
    // 还按两个不同相位的三角函数缓慢绕圈——这就是"龙卷风有时候是歪的"。
    // 湍流占半径 38% 也让底部轮廓发毛、帧间跳动。
    final radiusRatio = (radius / 4.05).clamp(0.0, 1.0);
    final bendScale = 0.10 + 0.90 * radiusRatio;
    final core = 1.0 - _smoothstep(0.45, 1.0, u);
    final bendX = (math.sin(_flow * 0.82 + u * 2.4) * 0.30 +
            math.sin(u * 9.0 - _flow * 0.37) * 0.08) *
        core *
        bendScale;
    final bendZ = (math.cos(_flow * 0.69 - u * 2.1) * 0.22 +
            math.cos(u * 8.1 + _flow * 0.41) * 0.07) *
        core *
        bendScale;
    final turbulence =
        math.sin(u * 13.0 + _colorPhase[i] * _tau + _flow * 0.7) * 0.09 +
        math.sin(u * 27.0 - _colorPhase[i] * 11.0 - _flow * 0.43) * 0.035;
    final r = radius +
        turbulence * (0.35 + spread * 0.18) * (0.20 + 0.80 * radiusRatio);
    out[offset] = bendX + math.cos(angle) * r;
    out[offset + 1] = _floor + u * _height;
    out[offset + 2] = bendZ + math.sin(angle) * r * 0.88;
  }

  void _measureDistribution() {
    _mirrorBins.fillRange(0, _mirrorBins.length, 0.0);
    var heightSum = 0.0;
    var centroidSum = 0.0;
    for (var i = 0; i < particleCount; i++) {
      final offset = i * 3;
      final x = positions[offset];
      final u = (positions[offset + 1] - _floor) / _height;
      heightSum += u;
      centroidSum += x;
      final bin = ((x.abs() / 5.5) * (_mirrorBins.length - 1)).floor().clamp(
        0,
        _mirrorBins.length - 1,
      );
      _mirrorBins[bin] += x < 0 ? -1.0 : 1.0;
    }
    var mismatch = 0.0;
    for (var i = 0; i < _mirrorBins.length; i++) {
      // Each bin holds left (-1) and right (+1) particles at the same radius.
      mismatch += _mirrorBins[i].abs();
    }
    _meanHeight = heightSum / particleCount;
    _centroidX = centroidSum / particleCount;
    _mirrorError = mismatch / particleCount;
  }

  void render(
    Canvas canvas,
    Size size,
    double time,
    List<double> bands,
    VisualizerPalette palette,
    double bloom,
    double sensitivity,
  ) {
    _atlas.ensureImage();
    final image = _atlas.imageOrNull;
    if (image == null) return;
    _step(time, bands, sensitivity);

    _resolveColorLut(palette, bloom);
    final minDimension = math.min(size.width, size.height);
    final introT = _introElapsed / _introDuration;
    final introEase = 1.0 - math.pow(1.0 - introT, 3.0);
    _cameraYaw = 0.48 + (0.22 - 0.48) * introEase;
    _cameraPitch = 0.28 + (0.16 - 0.28) * introEase;
    _cameraDistance = _cameraFar + (_cameraNear - _cameraFar) * introEase;
    _cosYaw = math.cos(_cameraYaw);
    _sinYaw = math.sin(_cameraYaw);
    _cosPitch = math.cos(_cameraPitch);
    _sinPitch = math.sin(_cameraPitch);
    _projectionScale = minDimension * (0.82 + 0.56 * introEase);
    _pixelScale = math.sqrt(minDimension / 320.0).clamp(0.65, 1.8);
    _centerX = size.width * 0.5;
    _centerY = size.height * 0.50;
    headScreenPositions.fillRange(0, headScreenPositions.length, double.nan);
    trailScreenPositions.fillRange(0, trailScreenPositions.length, double.nan);

    for (var i = 0; i < particleCount; i++) {
      final offset = i * 3;
      if (_project(
        positions[offset],
        positions[offset + 1],
        positions[offset + 2],
      )) {
        _depth[i] = _projectedDepth;
        headScreenPositions[i * 2] = _projectedX;
        headScreenPositions[i * 2 + 1] = _projectedY;
      } else {
        _depth[i] = double.infinity;
      }
    }
    _sortByDepth();

    _spriteCount = 0;
    _diameterSum = 0.0;
    _diameterSamples = 0;
    // drawRawAtlas consumes the full typed buffers. Clear unused color slots so
    // a smaller visible count cannot reuse stale sprites from the prior frame.
    _colors.fillRange(0, _spriteCapacity, 0);
    for (var orderIndex = particleCount - 1; orderIndex >= 0; orderIndex--) {
      _renderParticle(_order[orderIndex], size);
    }
    if (_spriteCount == 0) return;

    canvas.drawRawAtlas(
      image,
      _transforms,
      _rects,
      _colors,
      BlendMode.modulate,
      null,
      _batchPaint,
    );
    _batchCount++;
  }

  bool _project(double x, double y, double z) {
    final rx = x * _cosYaw - z * _sinYaw;
    final rz = x * _sinYaw + z * _cosYaw;
    final depth = _cameraDistance - rz;
    if (depth <= 1.0) return false;
    final ry = y * _cosPitch - rz * _sinPitch;
    final perspective = _projectionScale / depth;
    _projectedX = _centerX + rx * perspective;
    _projectedY = _centerY - ry * perspective;
    _projectedDepth = depth;
    return true;
  }

  void _sortByDepth() {
    for (var start = (particleCount - 2) ~/ 2; start >= 0; start--) {
      _siftDown(start, particleCount);
    }
    for (var end = particleCount - 1; end > 0; end--) {
      final first = _order[0];
      _order[0] = _order[end];
      _order[end] = first;
      _siftDown(0, end);
    }
  }

  void _siftDown(int root, int count) {
    while (true) {
      var child = root * 2 + 1;
      if (child >= count) return;
      if (child + 1 < count &&
          _depth[_order[child + 1]] > _depth[_order[child]]) {
        child++;
      }
      if (_depth[_order[root]] >= _depth[_order[child]]) return;
      final swap = _order[root];
      _order[root] = _order[child];
      _order[child] = swap;
      root = child;
    }
  }

  void _renderParticle(int i, Size size) {
    final offset = i * 3;
    if (!_project(
      positions[offset],
      positions[offset + 1],
      positions[offset + 2],
    )) {
      return;
    }
    final x = _projectedX;
    final y = _projectedY;
    final depth = _projectedDepth;
    final diameter =
        ((3.20 + _particleSize[i] * 4.60) *
                (_cameraNear / depth) *
                _pixelScale *
                (1.0 + _smoothedTreble * 0.10))
            .clamp(1.8, 11.0);
    final margin = diameter * 2.0 + 8.0;
    if (x < -margin ||
        x > size.width + margin ||
        y < -margin ||
        y > size.height + margin) {
      return;
    }

    _diameterSum += diameter;
    _diameterSamples++;
    final u = _heightU[i];
    final slice = _atlas.starTiers[_tier[i]];
    // A traveling hue wave moves upward through the funnel, with the audio
    // envelope controlling both phase velocity and color excursion.
    final wavePhase = _flow * 2.7 + u * _tau * 1.35 + _colorPhase[i] * _tau;
    final colorPulse =
        (_smoothedMid * 0.10 + _smoothedTreble * 0.15) * math.sin(wavePhase);
    // APP2-102：旧权重让每粒子的随机 _colorPhase[i]（0..1，权重 1.0）主导
    // 色相，高度只占 0.32，整体呈"五彩噪点"而非可辨识的色环；_flow*0.025
    // 约 80 秒才绕一圈，时间流动肉眼不可见。改为高度 u 主导色带（0.85 圈
    // 自底向顶渐进），随机相位压成轻微抖动（0.18），并把流动系数提到 0.06
    // （约 33 秒一圈，可辨但不晕）。_colorShift 仍按音频驱动整体偏移。
    final hue = tornadoHueIndex(u * 0.85 +
        _colorPhase[i] * 0.18 +
        _flow * 0.06 +
        _colorShift +
        colorPulse);
    final rgb = _colorLut[hue] & 0x00FFFFFF;
    final edgeFade =
        _smoothstep(0.0, 0.07, u) * (1.0 - _smoothstep(0.90, 1.0, u));
    final audioShimmer =
        1.0 -
        _smoothedTreble *
            0.18 *
            (0.5 + 0.5 * math.sin(_flow * 3.1 + _colorPhase[i] * _tau));
    final headAlpha =
        _baseBrightness[i] * _brightness * edgeFade * audioShimmer;

    for (var trail = trailSamples; trail >= 1; trail--) {
      if (trail > trailHistoryCount) continue;
      final historyOffset = (trail - 1) * positions.length + offset;
      if (!_project(
        trailHistory[historyOffset],
        trailHistory[historyOffset + 1],
        trailHistory[historyOffset + 2],
      )) {
        continue;
      }
      final screenOffset = (i * trailSamples + trail - 1) * 2;
      trailScreenPositions[screenOffset] = _projectedX;
      trailScreenPositions[screenOffset + 1] = _projectedY;
      final trailAlpha = switch (trail) {
        1 => 0.22,
        2 => 0.11,
        _ => 0.05,
      };
      _appendSprite(
        slice,
        _projectedX,
        _projectedY,
        diameter * (1.0 - trail * 0.22),
        _argb(rgb, headAlpha * trailAlpha),
      );
    }
    _appendSprite(slice, x, y, diameter, _argb(rgb, headAlpha));
  }

  void _appendSprite(
    SpriteSlice slice,
    double x,
    double y,
    double diameter,
    int color,
  ) {
    if (_spriteCount >= _spriteCapacity) return;
    final offset = _spriteCount * 4;
    _rects[offset] = slice.rect[0];
    _rects[offset + 1] = slice.rect[1];
    _rects[offset + 2] = slice.rect[2];
    _rects[offset + 3] = slice.rect[3];
    final scale = diameter / 64.0;
    _transforms[offset] = scale;
    _transforms[offset + 1] = 0.0;
    _transforms[offset + 2] = x - scale * 32.0;
    _transforms[offset + 3] = y - scale * 32.0;
    _colors[_spriteCount] = color;
    _spriteCount++;
  }

  int _argb(int rgb, double alpha) {
    final a = (alpha.clamp(0.0, 1.0) * 255.0).round();
    return (a << 24) | rgb;
  }

  double _smoothstep(double edge0, double edge1, double value) {
    final t = ((value - edge0) / (edge1 - edge0)).clamp(0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
  }

  void _resolveColorLut(VisualizerPalette palette, double bloom) {
    if (identical(_lutPalette, palette) && _lutBloom == bloom) return;
    _lutPalette = palette;
    _lutBloom = bloom;
    // 旧版把 [primary, g0, secondary, peak] 四色均分 0..1，而 peak 通常是
    // 近白色——等于四分之一条色带恒为白/浅灰。色相再怎么随音频偏移，落进
    // 这一段也看不出来，实测就是"粒子一片白、色彩不跟音乐动"。
    // 现在把 peak 压到末尾 ~12%，并在回到 primary 前闭合色环，让 0..0.88
    // 都是可辨识的彩色区间。
    final stops = <Color>[
      palette.primary,
      palette.gradient.isNotEmpty ? palette.gradient.first : palette.secondary,
      palette.secondary,
      palette.primary,
      palette.peak,
    ];
    const lutStops = <double>[0.0, 0.30, 0.55, 0.88, 1.0];
    final lightBackground = palette.peak.computeLuminance() < 0.45;
    for (var i = 0; i < _colorLut.length; i++) {
      final t = i / (_colorLut.length - 1);
      var seg = 0;
      while (seg < lutStops.length - 2 && t > lutStops[seg + 1]) {
        seg++;
      }
      final span = lutStops[seg + 1] - lutStops[seg];
      final local = span <= 0 ? 0.0 : ((t - lutStops[seg]) / span).clamp(0.0, 1.0);
      var color = Color.lerp(stops[seg], stops[seg + 1], local)!;
      if (lightBackground) {
        color = Color.lerp(color, const Color(0xFF000000), 0.22)!;
      }
      _colorLut[i] = color.toARGB32() & 0x00FFFFFF;
    }
  }

  double? _lutBloom;

  TornadoAtlasBuffers get debugAtlasBuffers => (
    transforms: _transforms,
    rects: _rects,
    colors: _colors,
    spriteCount: _spriteCount,
    capacity: _spriteCapacity,
  );

  TornadoParticleMetrics get debugMetrics => (
    particleCount: particleCount,
    trailSamples: trailSamples,
    batchCount: _batchCount,
    meanHeight: _meanHeight,
    centroidX: _centroidX,
    mirrorError: _mirrorError,
    speed: _speedFactor,
    spread: _spreadFactor,
    brightness: _brightness,
    meanParticleDiameter: _diameterSamples == 0
        ? 0.0
        : _diameterSum / _diameterSamples,
    colorShift: _colorShift,
  );

  TornadoCameraState get debugCameraState => (
    progress: _introElapsed / _introDuration,
    distance: _cameraDistance,
    yaw: _cameraYaw,
    pitch: _cameraPitch,
    projectionScale: _projectionScale,
  );
}

/// 龙卷风的主题自适应基底：明暗渐变 + 轻微渐晕（不含多余假球）。
class TornadoBackdropPainter extends CustomPainter {
  final VisualizerPalette palette;
  final double bloom;

  Paint? _bgPaint;
  Paint? _vignettePaint;
  Paint? _groundGlowPaint;
  Size? _shaderSize;

  TornadoBackdropPainter({required this.palette, required this.bloom});

  void _ensureShaders(Size size) {
    if (_bgPaint != null && _shaderSize == size) return;
    _shaderSize = size;
    final peakLuminance = palette.peak.computeLuminance().clamp(0.0, 1.0);
    final base = Color.lerp(
      const Color(0xFFF4F7FB),
      // 参考稿是纯黑底 + 地面辉光：暗主题再压深一档，让粒子自身发光承担
      // 全部亮度，而不是被一层灰蓝渐变抬起来。
      const Color(0xFF01030A),
      peakLuminance,
    )!;
    _bgPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        // Opaque stops avoid a hard transparent band at the midpoint. Peak
        // luminance selects a light or dark base so light themes stay light.
        colors: [
          Color.lerp(base, palette.primary, 0.035 + bloom * 0.035)!,
          base,
          Color.lerp(base, palette.secondary, 0.070 + bloom * 0.050)!,
        ],
        stops: const [0.0, 0.45, 1.0],
      ).createShader(Offset.zero & size);

    _vignettePaint = Paint()
      ..shader = RadialGradient(
        colors: const [Color(0x00000000), Color(0x12000000), Color(0x56000000)],
        stops: const [0.0, 0.55, 1.0],
      ).createShader(Offset.zero & size);

    // 地面辉光：参考稿是黑底 + 地面升起的光晕。只在暗主题铺——亮主题叠一层
    // 暗色会把底衬压灰，破坏"背景跟随主题亮度"的既有契约（实测亮度掉到 170）。
    if (peakLuminance > 0.45) {
      final ground =
          Color.lerp(palette.secondary, const Color(0xFF000000), 0.55)!;
      _groundGlowPaint = Paint()
        ..shader = RadialGradient(
          center: const Alignment(0.0, 0.92),
          radius: 0.72,
          colors: [
            ground.withValues(alpha: 0.28 + bloom * 0.10),
            ground.withValues(alpha: 0.0),
          ],
          stops: const [0.0, 1.0],
        ).createShader(Offset.zero & size);
    } else {
      _groundGlowPaint = null;
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    _ensureShaders(size);
    canvas.drawRect(Offset.zero & size, _bgPaint!);
    if (_groundGlowPaint != null) {
      canvas.drawRect(Offset.zero & size, _groundGlowPaint!);
    }
    canvas.drawRect(Offset.zero & size, _vignettePaint!);
  }

  @override
  bool shouldRepaint(covariant TornadoBackdropPainter oldDelegate) =>
      oldDelegate.palette != palette || oldDelegate.bloom != bloom;
}
