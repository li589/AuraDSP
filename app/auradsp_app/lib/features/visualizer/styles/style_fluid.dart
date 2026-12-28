import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../models/visualizer_themes.dart';
import 'visualizer_sprite_atlas.dart';
import 'visualizer_time_aware.dart';

/// 流体动力学：基于 Stable Fluids（Jos Stam）的二维不可压流场模拟
///
/// 与旧的“多层绸带”绘图不同，这里真正求解速度场：
/// 1. 每个频段在画面底部注入上升浮力（低频居中、高频推向两侧），并叠加
///    随频段能量增强的交替横向剪切，让烟柱自然卷曲；
/// 2. 半拉格朗日平流推进速度场，再以压力泊松迭代（8 次 Jacobi）求出压力，
///    减去压力梯度得到无散（不可压）速度场；
/// 3. 染料浓度场在同一速度场中输运并缓慢耗散，模拟墨迹在流体里的扩散。
///
/// 渲染采用 128×72 固定低分双缓冲像素解码方案，结合 GPU 硬件双线性插值铺满全屏；
/// 彻底废除每帧新建 ui.Vertices.raw 导致的底层 SkVertices 显存雪崩（曾导致可视化页内存狂飙至 2GB+），
/// 显存与原生内存恒定在 72KB 以内，零 GC 压力，渲染帧率更高。
class FluidDynamicsPainter extends CustomPainter
    implements VisualizerTimeAware {
  List<double> bands;
  VisualizerPalette palette;
  double bloom;
  Color? backgroundColor;
  double animationTime;

  /// 流场状态跨帧保留，但属于当前画笔；不同视口与测试互不污染。
  /// 视口会缓存画笔实例，因此每帧仍只有这一份场状态。
  final _FluidField _field;

  FluidDynamicsPainter({
    required this.bands,
    required this.palette,
    required this.bloom,
    required this.animationTime,
    this.backgroundColor,
    @visibleForTesting int? pressureIterations,
  }) : _field = _FluidField(pressureIterations: pressureIterations);

  /// 原地更新配置（VIZ-1，2026-11-30 增量审查）：与 tornado 的
  /// updateConfiguration 同口径——视口在风格不变时复用本画笔，
  /// 只换数据/调色/辉光/底色，_field 的速度/染料场跨配置保留。
  /// 此前画笔字段全 final、无此等价物，任何 config 新实例都整
  /// 画笔重建、流场清零重撒（拖滑杆时逐 tick 发生）。
  void updateConfiguration({
    required List<double> bands,
    required VisualizerPalette palette,
    required double bloom,
    required Color? backgroundColor,
  }) {
    this.bands = bands;
    this.palette = palette;
    this.bloom = bloom;
    this.backgroundColor = backgroundColor;
  }

  @override
  void setVisualizerTime(double time) => animationTime = time;

  /// Dye concentration at a simulation cell, exposed only for regression tests.
  @visibleForTesting
  double debugDyeAt(int x, int y) => _field.debugDyeAt(x, y);

  /// Reusable attack/release buffer, exposed only for allocation regressions.
  @visibleForTesting
  Float32List get debugSmoothedBands => _field.smoothedBands;

  @visibleForTesting
  Float32List get debugDyeField => _field.debugDyeField;

  @visibleForTesting
  int get debugPressureIterations => _field.pressureIterations;

  @visibleForTesting
  Int32List get debugAtlasColors => _field.atlasColors;

  @visibleForTesting
  void debugClearDye() => _field.debugClearDye();

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    _field.step(animationTime, bands);
    _field.paint(canvas, size, palette, bloom, backgroundColor);
  }

  @override
  bool shouldRepaint(covariant FluidDynamicsPainter oldDelegate) => true;
}

/// 固定分辨率的二维流场：速度、染料、压力与散度全部按格心存储。
class _FluidField {
  static const int _nx = 128;
  static const int _ny = 72;
  static const int _cells = _nx * _ny;
  static const int _pressureIterationsMax = 12;
  static const int _pressureIterationsMin = 5;
  static const double _attackSeconds = 0.035;
  static const double _releaseSeconds = 0.24;

  /// 当前压力投影迭代数：自适应调节（见 step），初值即上限（质量优先）。
  int _pressureIters;
  final int? _fixedPressureIterations;
  final Stopwatch _stepWatch = Stopwatch();
  double _stepEmaMs = 0;
  static const int _lutSize = 128;

  // 稀疏渲染网格：更大的柔边精灵重叠成连续流体，避免可见采样晶格。
  static const int _rnx = 32;
  static const int _rny = 18;
  static const int _maxSprites = _rnx * _rny; // 576
  static const double _spriteOverlap = 2.4;
  // 大精灵覆盖面积高于旧网格，压低单次 alpha 防止流体糊成均匀浓雾。
  static const double _spriteOpacity = 0.68;
  static const int _bottomCoverageRows = 8;
  static const int _sideCoverageColumns = 5;

  // 速度场与染料场的双缓冲
  final Float32List _u = Float32List(_cells);
  final Float32List _v = Float32List(_cells);
  final Float32List _uPrev = Float32List(_cells);
  final Float32List _vPrev = Float32List(_cells);
  // 速度场 MacCormack 平流的前向/回推中间场
  final Float32List _uForward = Float32List(_cells);
  final Float32List _vForward = Float32List(_cells);
  final Float32List _uBackward = Float32List(_cells);
  final Float32List _vBackward = Float32List(_cells);
  final Float32List _dye = Float32List(_cells);
  final Float32List _dyePrev = Float32List(_cells);
  // MacCormack 平流的前向/回推中间场
  final Float32List _dyeForward = Float32List(_cells);
  final Float32List _dyeBackward = Float32List(_cells);

  // 压力投影与涡量约束用的临时场
  final Float32List _pressure = Float32List(_cells);
  final Float32List _divergence = Float32List(_cells);
  final Float32List _curl = Float32List(_cells);

  // 湍流力场的三角函数按行/列预计算，逐格只做乘加
  final Float32List _waveXSin1 = Float32List(_nx);
  final Float32List _waveXCos1 = Float32List(_nx);
  final Float32List _waveXSin2 = Float32List(_nx);
  final Float32List _waveXCos2 = Float32List(_nx);
  final Float32List _waveXSin3 = Float32List(_nx);
  final Float32List _waveXCos3 = Float32List(_nx);
  final Float32List _waveYSin1 = Float32List(_ny);
  final Float32List _waveYCos1 = Float32List(_ny);
  final Float32List _waveYSin2 = Float32List(_ny);
  final Float32List _waveYCos2 = Float32List(_ny);
  final Float32List _waveYSin3 = Float32List(_ny);
  final Float32List _waveYCos3 = Float32List(_ny);

  // drawRawAtlas 顶点与颜色提交缓冲（零逐帧分配，零 SkVertices 原生泄漏）
  final Float32List _rst = Float32List(_maxSprites * 4);
  final Float32List _rects = Float32List(_maxSprites * 4);
  final Int32List _spriteColors = Int32List(_maxSprites);
  final VisualizerSpriteAtlas _atlas = VisualizerSpriteAtlas.instance;
  final Paint _batchPaint = Paint()
    ..filterQuality = FilterQuality.low
    ..isAntiAlias = true
    ..color = const Color(0xFFFFFFFF);

  Int32List? _colorTable;
  List<Color>? _tableColors;
  double? _tableBloom;
  Color? _tablePeak;
  Color? _tableBackground;

  double _lastTime = double.nan;
  double _simTime = 0.0;
  bool _primed = false;
  Float32List _smoothedBands = Float32List(0);
  final math.Random _rng = math.Random(0x5F3A21);

  _FluidField({int? pressureIterations})
    : _pressureIters = pressureIterations ?? _pressureIterationsMax,
      _fixedPressureIterations = pressureIterations;

  @visibleForTesting
  double debugDyeAt(int x, int y) => _dye[y * _nx + x];

  @visibleForTesting
  Float32List get debugDyeField => _dye;

  @visibleForTesting
  int get pressureIterations => _pressureIters;

  @visibleForTesting
  Int32List get atlasColors => _spriteColors;

  @visibleForTesting
  void debugClearDye() => _dye.fillRange(0, _dye.length, 0.0);

  @visibleForTesting
  Float32List get smoothedBands => _smoothedBands;

  /// 推进一步模拟。[time] 为外部动画时间轴（秒），[bands] 为低→高排列的能量。
  void step(double time, List<double> bands) {
    final dt = _consumeDelta(time);
    if (dt <= 0) return;

    // 自适应压力迭代（2026-11-08）：投影是全场最贵的一步（迭代 × 9216 格）。
    // 统计步进耗时 EMA：持续 >9ms 时逐帧降迭代（下限 _pressureIterationsMin，
    // 不可压性略降但视觉无感），持续 <3.5ms 时逐帧回升至上限——快机器永远
    // 满质量，慢机器自动保帧率。每帧至多调整 1 次，避免档位震荡。
    final adaptivePressure = _fixedPressureIterations == null;
    if (adaptivePressure) {
      _stepWatch.reset();
      _stepWatch.start();
    }
    _simTime += dt;
    if (!_primed) {
      _seedDye();
      _primed = true;
    }
    _smoothBands(dt, bands);
    _applyFlow(dt, _smoothedBands);
    _applyTurbulence(dt, _smoothedBands);
    _inject(dt, _smoothedBands);
    _injectHaze();
    _advectVelocity(dt);
    _confineVorticity(dt);
    _project();
    _advectDye(dt);
    _coverViewportEdges();
    _relaxVelocity(dt);
    if (adaptivePressure) {
      _stepWatch.stop();
      final ms = _stepWatch.elapsedMicroseconds / 1000.0;
      _stepEmaMs = _stepEmaMs == 0 ? ms : _stepEmaMs * 0.9 + ms * 0.1;
      if (_stepEmaMs > 9.0 && _pressureIters > _pressureIterationsMin) {
        _pressureIters--;
      } else if (_stepEmaMs < 3.5 && _pressureIters < _pressureIterationsMax) {
        _pressureIters++;
      }
    }
  }

  /// 全场漂移墨云（2026-10-31）：旧实现只从底边喷嘴注入染料，上半屏几乎是
  /// 空的，看起来「整个背景都不动」。这里在整张画布上维持 3 团缓慢游走的
  /// 低浓度墨云——它们被流场拉伸后铺满整屏，任何时刻都有可见的流动结构。
  ///
  /// 只覆盖 blob 的包围盒（每团约 40×40 格），不遍历全网格；用 max 而非累加，
  /// 避免持续注入把画面堆成一层均匀浓雾。
  void _injectHaze() {
    // 每条：[横向中心, 横向游走幅度, 角频率X, 纵向中心, 纵向游走幅度, 角频率Y, 半径(格), 峰值浓度]
    const blobs = <List<double>>[
      [0.50, 0.35, 0.55, 0.50, 0.28, 0.35, 28.0, 0.16],
      [0.26, 0.20, 0.85, 0.24, 0.18, 0.55, 24.0, 0.14],
      [0.74, 0.20, 0.90, 0.26, 0.18, 0.60, 24.0, 0.14],
      [0.35, 0.25, 1.10, 0.72, 0.18, 0.45, 22.0, 0.13],
      [0.80, 0.16, 0.75, 0.64, 0.20, 0.70, 20.0, 0.12],
    ];

    for (var bi = 0; bi < blobs.length; bi++) {
      final b = blobs[bi];
      final centerX =
          (_nx - 1) * (b[0] + b[1] * math.sin(_simTime * b[2] + bi * 1.3));
      final centerY =
          (_ny - 1) * (b[3] + b[4] * math.sin(_simTime * b[5] + bi * 2.1));
      // 索引修正（2026-11-08）：半径/峰值应取 b[6]/b[7]。旧代码误取
      // b[4]（纵向游走幅度 ≈0.2）与 b[5]（角频率 ≈0.5），墨云实际缩成
      // 半径 ≤2 格的高浓度小点，设计中的大团漂移墨云从未真正出现过。
      final radius = b[6] + 2.0 * math.sin(_simTime * 0.12 + bi * 2.0);
      final peak = b[7];
      final r2 = radius * radius;

      final xStart = (centerX - radius * 1.6).floor().clamp(1, _nx - 2);
      final xEnd = (centerX + radius * 1.6).ceil().clamp(1, _nx - 2);
      final yStart = (centerY - radius * 1.6).floor().clamp(1, _ny - 2);
      final yEnd = (centerY + radius * 1.6).ceil().clamp(1, _ny - 2);

      for (var y = yStart; y <= yEnd; y++) {
        final rowBase = y * _nx;
        final dy = y - centerY;
        for (var x = xStart; x <= xEnd; x++) {
          final dx = x - centerX;
          final d2 = dx * dx + dy * dy;
          if (d2 > r2 * 2.6) continue;
          final falloff = math.exp(-d2 / (r2 * 1.6)) * (1.0 - d2 / (r2 * 3.4));
          if (falloff <= 0.02) continue;
          final target = peak * falloff;
          final cell = rowBase + x;
          if (target > _dye[cell]) _dye[cell] = target;
          // 搭配极弱的上升/旋转扰动，让墨云自己也在缓慢变形
          _v[cell] -= falloff * 0.6;
          _u[cell] += math.sin(_simTime * 0.2 + y * 0.3) * falloff * 0.5;
        }
      }
    }
  }

  /// 首帧铺一层很淡的全场染料。
  ///
  /// 只靠底边注入的话，上升流要十几秒才能把染料带到上半屏，切换风格后
  /// 画面下半部浓、上半部空。先撒一层有起伏的底噪，之后它会被涡旋反复
  /// 拉伸、折叠成丝状结构，整屏从一开始就有流体质感。
  void _seedDye() {
    // 白噪声 + 两遍可分离模糊：得到不规则的多尺度云纹。
    // 用解析正弦（如等间距条带）做初值时，流场会把它拉伸成规则网格，
    // 看起来像贴图而不是流体，所以这里必须用伪随机底噪。
    for (var i = 0; i < _cells; i++) {
      _dye[i] = _rng.nextDouble();
    }
    // 6 遍可分离模糊：得到更接近墨云的大尺度底噪。3 遍时特征只有 2~3 格宽，
    // 平流后整屏都是高频颗粒，看起来像噪点而不是流体。
    for (var pass = 0; pass < 6; pass++) {
      _blurField(_dye, _dyePrev);
    }

    var maxValue = 1e-4;
    for (var i = 0; i < _cells; i++) {
      if (_dye[i] > maxValue) maxValue = _dye[i];
    }
    // 立方曲线把大部分区域压到接近 0，只留下稀疏的高浓度团块：
    // 全场都是中等浓度时，屏幕上只剩一层均匀的雾，看不出任何流体结构。
    for (var i = 0; i < _cells; i++) {
      final normalized = _dye[i] / maxValue;
      _dye[i] = normalized * normalized * normalized * 0.95;
    }
  }

  /// 可分离的 1-2-1 模糊（先横向后纵向），[temp] 需与 [field] 等长。
  void _blurField(Float32List field, Float32List temp) {
    for (var y = 0; y < _ny; y++) {
      final rowBase = y * _nx;
      for (var x = 0; x < _nx; x++) {
        final left = field[rowBase + (x > 0 ? x - 1 : 0)];
        final center = field[rowBase + x];
        final right = field[rowBase + (x < _nx - 1 ? x + 1 : _nx - 1)];
        temp[rowBase + x] = (left + center * 2.0 + right) * 0.25;
      }
    }
    for (var y = 0; y < _ny; y++) {
      final rowBase = y * _nx;
      final upBase = (y > 0 ? y - 1 : 0) * _nx;
      final downBase = (y < _ny - 1 ? y + 1 : _ny - 1) * _nx;
      for (var x = 0; x < _nx; x++) {
        field[rowBase + x] =
            (temp[upBase + x] + temp[rowBase + x] * 2.0 + temp[downBase + x]) *
            0.25;
      }
    }
  }

  /// 计算与上一帧的时间差：首帧、时间回退或异常步长都退化为 1/60。
  double _consumeDelta(double time) {
    if (!_lastTime.isFinite) {
      _lastTime = time;
      return 1.0 / 60.0;
    }
    final raw = time - _lastTime;
    _lastTime = time;
    // 同一时间戳的重复绘制（如尺寸变化触发二次 paint）不推进模拟
    if (!raw.isFinite || raw <= 0) return 0.0;
    if (raw < 0.004) return 0.0;
    return raw.clamp(0.008, 0.05);
  }

  /// 频段包络：快起慢落，且只在频段数量变化时重新分配 typed buffer。
  void _smoothBands(double dt, List<double> bands) {
    if (_smoothedBands.length != bands.length) {
      final previous = _smoothedBands;
      final next = Float32List(bands.length);
      if (previous.isNotEmpty && next.isNotEmpty) {
        for (var i = 0; i < next.length; i++) {
          next[i] = _bandEnergy(
            previous,
            next.length == 1 ? 0.0 : i / (next.length - 1),
          );
        }
      }
      _smoothedBands = next;
    }

    final attack = 1.0 - math.exp(-dt / _attackSeconds);
    final release = 1.0 - math.exp(-dt / _releaseSeconds);
    for (var i = 0; i < bands.length; i++) {
      final band = bands[i];
      final target = band.isFinite ? band.clamp(0.0, 1.0).toDouble() : 0.0;
      final current = _smoothedBands[i];
      final blend = target > current ? attack : release;
      _smoothedBands[i] = current + (target - current) * blend;
    }
  }

  /// 四周边缘的柔和连续性衬底：只补低浓度缝隙，不叠加饱和亮带。
  void _coverViewportEdges() {
    var active = 0.0;
    for (var i = 0; i < _smoothedBands.length; i++) {
      active = math.max(active, _smoothedBands[i]);
    }
    if (active < 0.01) return;

    final phase = _simTime * 0.65;
    for (var x = 0; x < _nx; x++) {
      final local = _bandEnergy(_smoothedBands, x / (_nx - 1));
      final ripple =
          math.sin(x * 0.47 + phase) * 0.5 +
          math.sin(x * 0.19 - phase * 0.73) * 0.5;
      final edgeFloor = 0.172 + local * 0.035 + ripple * 0.008;
      for (var row = 0; row < _bottomCoverageRows; row++) {
        final t = row / (_bottomCoverageRows - 1);
        final falloff = 1.0 - t * t * (3.0 - 2.0 * t);
        final bottomCell = (_ny - 1 - row) * _nx + x;
        final bottomFloor = edgeFloor * falloff;
        if (_dye[bottomCell] < bottomFloor) _dye[bottomCell] = bottomFloor;

        final topCell = row * _nx + x;
        final topFloor = edgeFloor * falloff * 0.68;
        if (_dye[topCell] < topFloor) _dye[topCell] = topFloor;
      }
    }

    for (var y = 0; y < _ny; y++) {
      final local = _bandEnergy(_smoothedBands, y / (_ny - 1));
      final ripple =
          math.sin(y * 0.43 + phase * 0.82) * 0.5 +
          math.sin(y * 0.17 - phase * 0.58) * 0.5;
      final edgeFloor = 0.168 + local * 0.028 + ripple * 0.007;
      for (var column = 0; column < _sideCoverageColumns; column++) {
        final t = column / (_sideCoverageColumns - 1);
        final falloff = 1.0 - t * t * (3.0 - 2.0 * t);
        final floor = edgeFloor * falloff;
        final leftCell = y * _nx + column;
        final rightCell = y * _nx + (_nx - 1 - column);
        if (_dye[leftCell] < floor) _dye[leftCell] = floor;
        if (_dye[rightCell] < floor) _dye[rightCell] = floor;
      }
    }
  }

  /// 频段驱动的源项：底边若干“喷口”按频段能量注入染料与上升射流。
  ///
  /// 整排注入会让底边变成一条饱和亮带，且染料被均匀推开后只剩一团结实的
  /// 雾。这里改为离散喷嘴：每个喷嘴只填一个半径有限的核，边界梯度很陡，
  /// 被平流拉伸后自然形成细丝；喷嘴位置还会随时间缓慢摆动。
  void _inject(double dt, List<double> bands) {
    if (bands.isEmpty) return;

    const nozzleCount = 9;
    // 注入点贴紧底边缘，保证射流与染料完整铺满下视口
    final bottom = _ny - 1;
    const rowWeights = <double>[1.0, 0.85, 0.65, 0.40];

    for (var i = 0; i < nozzleCount; i++) {
      final phase = i / (nozzleCount - 1);
      final energy = _bandEnergy(bands, phase);
      if (!energy.isFinite || energy < 0.02) continue;

      final wander = math.sin(_simTime * 0.45 + i * 1.9) * _nx * 0.025;
      final centerX = 4.0 + (_nx - 9.0) * phase + wander;
      final radius = 2.0 + energy * 2.0;
      final coreDye = 0.5 + energy * 0.45;

      final xStart = (centerX - radius * 2.5).floor().clamp(1, _nx - 2);
      final xEnd = (centerX + radius * 2.5).ceil().clamp(1, _nx - 2);
      for (var x = xStart; x <= xEnd; x++) {
        final dx = x - centerX;
        final falloff = math.exp(-(dx * dx) / (radius * radius * 2.0));
        if (falloff < 0.02) continue;

        for (var dy = 0; dy < rowWeights.length; dy++) {
          final weight = falloff * rowWeights[dy];
          final cell = (bottom - dy) * _nx + x;

          // 染料用“不低于目标值”而不是累加：核心浓度恒定，被带走后由喷口补足
          final dye = coreDye * weight;
          if (dye > _dye[cell]) _dye[cell] = dye;

          // 射流：温和的上升速度（负值向上），过高会把染料瞬间抹匀
          final jet = -(1.2 + energy * 5.5) * weight;
          if (jet < _v[cell]) _v[cell] = jet;

          // 交替横向剪切：让相邻射流互相卷绕
          _u[cell] +=
              math.sin(_simTime * 1.5 + i * 2.1) * energy * 2.0 * weight * dt;
        }
      }
    }
  }

  /// 把 [t]（0 = 低频/画面中央，1 = 高频/两侧）映射回频段能量并线性插值。
  double _bandEnergy(List<double> bands, double t) {
    final n = bands.length;
    if (n == 0) return 0.0;
    if (n == 1) {
      final single = bands.first;
      return single.isFinite ? single.clamp(0.0, 1.0).toDouble() : 0.0;
    }

    final position = t.clamp(0.0, 1.0) * (n - 1);
    final low = position.floor();
    final high = low + 1 < n ? low + 1 : n - 1;
    final blend = position - low;
    final lowBand = bands[low];
    final highBand = bands[high];
    final lowEnergy = lowBand.isFinite ? lowBand.clamp(0.0, 1.0) : 0.0;
    final highEnergy = highBand.isFinite ? highBand.clamp(0.0, 1.0) : 0.0;
    return lowEnergy * (1.0 - blend) + highEnergy * blend;
  }

  /// 全场湍流搅动：三个尺度的无散涡旋力场（流函数取旋度）。
  ///
  /// 只用底部上升流时染料会像烟柱一样停在底部，无法铺满画面。
  /// 这里叠加一层随音乐增强的湍流：它由流函数 ψ 的旋度给出，天然无散，
  /// 不破坏压力投影；把染料反复拉伸、折叠，形成细长的丝状结构。
  /// 三个尺度分别负责大涡、中尺度卷曲与细丝褶皱。
  /// 三角函数按行/列预计算，逐格只做乘加。
  void _applyTurbulence(double dt, List<double> bands) {
    // 低频驱动大涡，中频驱动卷曲，高频驱动细丝；包络已在 step 中平滑。
    final bassEnd = (bands.length * 0.25).round();
    final midEnd = (bands.length * 0.70).round();
    var bass = 0.0;
    var mid = 0.0;
    var treble = 0.0;
    var bassCount = 0;
    var midCount = 0;
    var trebleCount = 0;
    for (var i = 0; i < bands.length; i++) {
      final band = bands[i];
      if (!band.isFinite) continue;
      final energy = band.clamp(0.0, 1.0);
      if (i < bassEnd) {
        bass += energy;
        bassCount++;
      } else if (i < midEnd) {
        mid += energy;
        midCount++;
      } else {
        treble += energy;
        trebleCount++;
      }
    }
    if (bassCount > 0) bass /= bassCount;
    if (midCount > 0) mid /= midCount;
    if (trebleCount > 0) treble /= trebleCount;

    // 力的大小必须让流速保持在 1~4 格/秒，否则半拉格朗日平流一步跨大半格，
    // 染料会被数值扩散抹成均匀雾。
    final largeStrength = (0.90 + bass * 2.00) * dt;
    final curlStrength = (0.45 + mid * 1.55) * dt;
    final filamentStrength = (0.18 + treble * 0.95) * dt;
    final time = _simTime;

    final kx1 = 0.07 + bass * 0.03;
    final ky1 = 0.09 + bass * 0.035;
    const kx2 = 0.22;
    const ky2 = 0.26;
    const kx3 = 0.46;
    const ky3 = 0.50;
    final phaseX1 = time * 0.62;
    final phaseY1 = time * 0.48;
    final phaseX2 = -time * 0.95 + 1.3;
    final phaseY2 = time * 0.83 + 0.7;
    final phaseX3 = time * 1.15 + 2.6;
    final phaseY3 = -time * 0.92 + 4.1;

    for (var x = 0; x < _nx; x++) {
      final arg1 = kx1 * x + phaseX1;
      final arg2 = kx2 * x + phaseX2;
      final arg3 = kx3 * x + phaseX3;
      _waveXSin1[x] = math.sin(arg1);
      _waveXCos1[x] = math.cos(arg1);
      _waveXSin2[x] = math.sin(arg2);
      _waveXCos2[x] = math.cos(arg2);
      _waveXSin3[x] = math.sin(arg3);
      _waveXCos3[x] = math.cos(arg3);
    }
    for (var y = 0; y < _ny; y++) {
      final arg1 = ky1 * y + phaseY1;
      final arg2 = ky2 * y + phaseY2;
      final arg3 = ky3 * y + phaseY3;
      _waveYSin1[y] = math.sin(arg1);
      _waveYCos1[y] = math.cos(arg1);
      _waveYSin2[y] = math.sin(arg2);
      _waveYCos2[y] = math.cos(arg2);
      _waveYSin3[y] = math.sin(arg3);
      _waveYCos3[y] = math.cos(arg3);
    }

    for (var y = 1; y < _ny - 1; y++) {
      final rowBase = y * _nx;
      final sinY1 = _waveYSin1[y];
      final cosY1 = _waveYCos1[y];
      final sinY2 = _waveYSin2[y];
      final cosY2 = _waveYCos2[y];
      final sinY3 = _waveYSin3[y];
      final cosY3 = _waveYCos3[y];
      for (var x = 1; x < _nx - 1; x++) {
        final cell = rowBase + x;
        // u = ∂ψ/∂y，v = -∂ψ/∂x
        final du =
            -ky1 * _waveXSin1[x] * sinY1 * largeStrength -
            ky2 * _waveXSin2[x] * sinY2 * curlStrength -
            ky3 * _waveXSin3[x] * sinY3 * filamentStrength;
        final dv =
            -kx1 * _waveXCos1[x] * cosY1 * largeStrength -
            kx2 * _waveXCos2[x] * cosY2 * curlStrength -
            kx3 * _waveXCos3[x] * cosY3 * filamentStrength;
        _u[cell] += du;
        _v[cell] += dv;
      }
    }
  }

  /// 全局流场：整体缓慢上升 + 绕画面中心的旋转 + 按行剪切。
  ///
  /// 只有“横流 + 底部浮力”时，染料会被推到上边界后堆成亮带；改成
  /// 以中央涡旋为主、叠加一层很弱的上升漂移后，染料沿螺旋轨迹铺满整屏，
  /// 边界只承担吸收作用，不再需要靠浮力硬顶。
  void _applyFlow(double dt, List<double> bands) {
    var level = 0.0;
    for (var i = 0; i < bands.length; i++) {
      final band = bands[i];
      if (band.isFinite) level += band.clamp(0.0, 1.0);
    }
    if (bands.isNotEmpty) level /= bands.length;

    // 能量越高：旋转越快、上升越强、按行剪切越明显
    // 速度都用“格/秒”计，过大会让半拉格朗日平流每一步跨多半格，把染料抹成雾
    final base = 1.0 + level * 2.0;
    final drift = 1.2 + level * 2.8;
    // 旋转略强于旧值：整个背景要能看出缓慢旋转，而不是只有底部在冒气
    final omega = 0.055 + level * 0.145;
    // 牵引强度不宜过大，否则每帧都把湍流速度拉回刚性旋转场，涡旋长不出来；
    // 但也不能太小，否则背景大尺度运动几乎停滞。
    final blend = math.min(1.0, dt * 0.6);
    final centerX = (_nx - 1) * 0.5;
    final centerY = (_ny - 1) * 0.5;

    for (var y = 0; y < _ny; y++) {
      final rowBase = y * _nx;
      final dy = y - centerY;
      final shear =
          base *
          (0.35 + 0.65 * math.sin(y / _ny * math.pi * 1.7 + _simTime * 0.7));
      for (var x = 0; x < _nx; x++) {
        final cell = rowBase + x;
        final dx = x - centerX;
        // 围绕中心的旋转场（屏幕 y 轴向下，方向仅影响观感，不影响无散性）
        final targetU = shear - omega * dy;
        final targetV = -drift + omega * dx * 0.55;
        _u[cell] += (targetU - _u[cell]) * blend;
        _v[cell] += (targetV - _v[cell]) * blend;
      }
    }
  }

  /// 涡量约束：把 |curl| 的梯度方向作为力，放大已有涡旋，避免数值耗散抹平细节。
  void _confineVorticity(double dt) {
    for (var y = 0; y < _ny; y++) {
      final rowBase = y * _nx;
      for (var x = 0; x < _nx; x++) {
        final cell = rowBase + x;
        final left = x > 0 ? _v[cell - 1] : 0.0;
        final right = x < _nx - 1 ? _v[cell + 1] : 0.0;
        final up = y > 0 ? _u[cell - _nx] : 0.0;
        final down = y < _ny - 1 ? _u[cell + _nx] : 0.0;
        _curl[cell] = 0.5 * ((right - left) - (down - up));
      }
    }

    const strength = 3.5;
    final step = strength * dt;

    for (var y = 1; y < _ny - 1; y++) {
      final rowBase = y * _nx;
      for (var x = 1; x < _nx - 1; x++) {
        final cell = rowBase + x;
        final gx = _curl[cell + 1].abs() - _curl[cell - 1].abs();
        final gy = _curl[cell + _nx].abs() - _curl[cell - _nx].abs();
        final length = math.sqrt(gx * gx + gy * gy);
        if (length < 1e-4) continue;

        final invLength = step / length;
        final curl = _curl[cell];
        // f = ε · (N × ω)，ω 指向屏幕外
        _u[cell] += gy * invLength * curl;
        _v[cell] -= gx * invLength * curl;
      }
    }
  }

  /// 速度平流：同样使用 MacCormack 修正。
  ///
  /// 纯半拉格朗日平流会持续削掉小尺度涡，速度场越来越光滑，染料只能顺着
  /// 几条大流线漂移，看起来像雾而不像流体。用二阶修正保住涡量后，
  /// 涡旋才能逐级拉出细丝。
  void _advectVelocity(double dt) {
    _uPrev.setAll(0, _u);
    _vPrev.setAll(0, _v);
    final damping = math.exp(-0.12 * dt);

    for (var y = 0; y < _ny; y++) {
      final rowBase = y * _nx;
      for (var x = 0; x < _nx; x++) {
        final cell = rowBase + x;
        final px = x - dt * _uPrev[cell];
        final py = y - dt * _vPrev[cell];
        _uForward[cell] = _sample(_uPrev, px, py);
        _vForward[cell] = _sample(_vPrev, px, py);
      }
    }

    for (var y = 0; y < _ny; y++) {
      final rowBase = y * _nx;
      for (var x = 0; x < _nx; x++) {
        final cell = rowBase + x;
        final px = x + dt * _uPrev[cell];
        final py = y + dt * _vPrev[cell];
        _uBackward[cell] = _sample(_uForward, px, py);
        _vBackward[cell] = _sample(_vForward, px, py);
      }
    }

    for (var y = 0; y < _ny; y++) {
      final rowBase = y * _nx;
      for (var x = 0; x < _nx; x++) {
        final cell = rowBase + x;
        final leftU = _uPrev[rowBase + (x > 0 ? x - 1 : 0)];
        final rightU = _uPrev[rowBase + (x < _nx - 1 ? x + 1 : _nx - 1)];
        final upU = _uPrev[(y > 0 ? y - 1 : 0) * _nx + x];
        final downU = _uPrev[(y < _ny - 1 ? y + 1 : _ny - 1) * _nx + x];
        final leftV = _vPrev[rowBase + (x > 0 ? x - 1 : 0)];
        final rightV = _vPrev[rowBase + (x < _nx - 1 ? x + 1 : _nx - 1)];
        final upV = _vPrev[(y > 0 ? y - 1 : 0) * _nx + x];
        final downV = _vPrev[(y < _ny - 1 ? y + 1 : _ny - 1) * _nx + x];

        _u[cell] =
            _macCormack(
              forward: _uForward[cell],
              backward: _uBackward[cell],
              previous: _uPrev[cell],
              low: math.min(math.min(leftU, rightU), math.min(upU, downU)),
              high: math.max(math.max(leftU, rightU), math.max(upU, downU)),
            ) *
            damping;
        _v[cell] =
            _macCormack(
              forward: _vForward[cell],
              backward: _vBackward[cell],
              previous: _vPrev[cell],
              low: math.min(math.min(leftV, rightV), math.min(upV, downV)),
              high: math.max(math.max(leftV, rightV), math.max(upV, downV)),
            ) *
            damping;
      }
    }
  }

  /// MacCormack 修正并把结果夹到回溯点邻域的极值之间（抑制振铃）。
  double _macCormack({
    required double forward,
    required double backward,
    required double previous,
    required double low,
    required double high,
  }) {
    final corrected = forward + 0.5 * (previous - backward);
    if (!corrected.isFinite) return forward;
    if (corrected < low) return low;
    if (corrected > high) return high;
    return corrected;
  }

  /// 压力投影：求散度 → Jacobi 迭代压力 → 减去压力梯度，得到无散速度场。
  void _project() {
    for (var y = 0; y < _ny; y++) {
      final rowBase = y * _nx;
      for (var x = 0; x < _nx; x++) {
        final cell = rowBase + x;
        final left = x > 0 ? _u[cell - 1] : 0.0;
        final right = x < _nx - 1 ? _u[cell + 1] : 0.0;
        final up = y > 0 ? _v[cell - _nx] : 0.0;
        final down = y < _ny - 1 ? _v[cell + _nx] : 0.0;
        _divergence[cell] = -0.5 * (right - left + down - up);
        _pressure[cell] = 0.0;
      }
    }

    for (var iteration = 0; iteration < _pressureIters; iteration++) {
      for (var y = 0; y < _ny; y++) {
        final rowBase = y * _nx;
        for (var x = 0; x < _nx; x++) {
          final cell = rowBase + x;
          final left = x > 0 ? _pressure[cell - 1] : _pressure[cell];
          final right = x < _nx - 1 ? _pressure[cell + 1] : _pressure[cell];
          final up = y > 0 ? _pressure[cell - _nx] : _pressure[cell];
          final down = y < _ny - 1 ? _pressure[cell + _nx] : _pressure[cell];
          _pressure[cell] =
              (_divergence[cell] + left + right + up + down) * 0.25;
        }
      }
    }

    for (var y = 0; y < _ny; y++) {
      final rowBase = y * _nx;
      for (var x = 0; x < _nx; x++) {
        final cell = rowBase + x;
        final left = x > 0 ? _pressure[cell - 1] : _pressure[cell];
        final right = x < _nx - 1 ? _pressure[cell + 1] : _pressure[cell];
        final up = y > 0 ? _pressure[cell - _nx] : _pressure[cell];
        final down = y < _ny - 1 ? _pressure[cell + _nx] : _pressure[cell];
        _u[cell] -= 0.5 * (right - left);
        _v[cell] -= 0.5 * (down - up);
      }
    }

    // 边界：顶部与左右为固壁，底部保留上升入流（注入点就在其上方）
    for (var x = 0; x < _nx; x++) {
      _v[x] = 0.0;
      _u[(_ny - 1) * _nx + x] = 0.0;
    }
    for (var y = 0; y < _ny; y++) {
      _u[y * _nx] = 0.0;
      _u[y * _nx + _nx - 1] = 0.0;
    }
  }

  /// 染料平流：MacCormack 格式 + 指数耗散。
  ///
  /// 纯半拉格朗日平流每步都要做一次双线性插值，几帧内就把染料抹成均匀雾，
  /// 看不出丝状结构。MacCormack 先前向平流、再从结果回推，用两者的差值
  /// 抵消一阶数值扩散，最后把结果夹在回溯点邻域的极值之间避免振铃。
  void _advectDye(double dt) {
    _dyePrev.setAll(0, _dye);
    // 染料耗散放慢：旧值 0.03 会让结构在几秒内淡掉，背景很快变回静止底图
    final decay = math.exp(-0.012 * dt);

    for (var y = 0; y < _ny; y++) {
      final rowBase = y * _nx;
      for (var x = 0; x < _nx; x++) {
        final cell = rowBase + x;
        _dyeForward[cell] = _sample(
          _dyePrev,
          x - dt * _u[cell],
          y - dt * _v[cell],
        );
      }
    }

    for (var y = 0; y < _ny; y++) {
      final rowBase = y * _nx;
      for (var x = 0; x < _nx; x++) {
        final cell = rowBase + x;
        _dyeBackward[cell] = _sample(
          _dyeForward,
          x + dt * _u[cell],
          y + dt * _v[cell],
        );
      }
    }

    for (var y = 0; y < _ny; y++) {
      final rowBase = y * _nx;
      for (var x = 0; x < _nx; x++) {
        final cell = rowBase + x;
        final left = _dyePrev[rowBase + (x > 0 ? x - 1 : 0)];
        final right = _dyePrev[rowBase + (x < _nx - 1 ? x + 1 : _nx - 1)];
        final up = _dyePrev[(y > 0 ? y - 1 : 0) * _nx + x];
        final down = _dyePrev[(y < _ny - 1 ? y + 1 : _ny - 1) * _nx + x];
        final low = math.min(math.min(left, right), math.min(up, down));
        final high = math.max(math.max(left, right), math.max(up, down));
        final corrected =
            _dyeForward[cell] + 0.5 * (_dyePrev[cell] - _dyeBackward[cell]);
        final clamped = corrected < low
            ? low
            : (corrected > high ? high : corrected);
        _dye[cell] = clamped * decay;
      }
    }

    // 边界饱和度柔和夹取，防止极度堆叠的同时确保上下边缘不留空白
    final floorRow = (_ny - 1) * _nx;
    for (var x = 0; x < _nx; x++) {
      if (_dye[floorRow + x] > 0.82) _dye[floorRow + x] = 0.82;
      if (_dye[x] > 0.82) _dye[x] = 0.82;
    }
  }

  /// 速度回稳：限制极值并对整体做轻度阻尼，防止强瞬态让流场发散。
  void _relaxVelocity(double dt) {
    final damping = math.exp(-0.05 * dt);
    for (var i = 0; i < _cells; i++) {
      _u[i] = (_u[i] * damping).clamp(-10.0, 10.0);
      _v[i] = (_v[i] * damping).clamp(-10.0, 10.0);
    }
  }

  /// 双线性采样（越界坐标夹取到网格内，速度过高时也不会取到 NaN）。
  double _sample(Float32List field, double x, double y) {
    final sx = x.isFinite ? x.clamp(0.0, _nx - 1.0) : 0.0;
    final sy = y.isFinite ? y.clamp(0.0, _ny - 1.0) : 0.0;
    final x0 = sx.floor();
    final y0 = sy.floor();
    final x1 = math.min(x0 + 1, _nx - 1);
    final y1 = math.min(y0 + 1, _ny - 1);
    final fx = sx - x0;
    final fy = sy - y0;

    final top = field[y0 * _nx + x0] * (1.0 - fx) + field[y0 * _nx + x1] * fx;
    final bottom =
        field[y1 * _nx + x0] * (1.0 - fx) + field[y1 * _nx + x1] * fx;
    return top * (1.0 - fy) + bottom * fy;
  }

  /// 把染料场映射为单批次 GPU 柔光精灵渲染（零 GC，零原生泄漏）。
  void paint(
    Canvas canvas,
    Size size,
    VisualizerPalette palette,
    double bloom,
    Color? backgroundColor,
  ) {
    _atlas.ensureImage();
    final atlas = _atlas.imageOrNull;
    if (atlas == null) {
      _paintFallback(canvas, size, palette, backgroundColor);
      return;
    }

    final table = _resolveColorTable(palette, bloom, backgroundColor);

    var total = 0.0;
    const double stepX = (_nx - 1.0) / (_rnx - 1);
    const double stepY = (_ny - 1.0) / (_rny - 1);
    final cellW = size.width / _rnx;
    final cellH = size.height / _rny;
    // 采样点位于网格中心，柔边超出视口；底部不会因中心压在边缘而漏空。
    final spriteScale = math.max(cellW, cellH) * _spriteOverlap / 192.0;
    final blob = _atlas.blob;
    final bx = blob.rect[0];
    final by = blob.rect[1];
    final bw = blob.rect[2];
    final bh = blob.rect[3];
    final halfBlobScaled = 96.0 * spriteScale;

    var spriteCount = 0;
    for (var y = 0; y < _rny; y++) {
      final sampleY = (y * stepY).clamp(0.0, _ny - 1.0);
      final py = (y + 0.5) * cellH;
      for (var x = 0; x < _rnx; x++) {
        final sampleX = (x * stepX).clamp(0.0, _nx - 1.0);
        final dye = _sample(_dye, sampleX, sampleY);
        total += dye;
        final level = _gammaIndex(dye);
        if (level <= 0) continue;
        final color = table[level];
        if ((color & 0xFF000000) == 0) continue;

        final px = (x + 0.5) * cellW;
        final o = spriteCount * 4;
        _rects[o] = bx;
        _rects[o + 1] = by;
        _rects[o + 2] = bw;
        _rects[o + 3] = bh;

        _rst[o] = spriteScale;
        _rst[o + 1] = 0.0;
        _rst[o + 2] = px - halfBlobScaled;
        _rst[o + 3] = py - halfBlobScaled;

        final alpha = (color >>> 24) & 0xFF;
        final softenedAlpha = (alpha * _spriteOpacity).round();
        _spriteColors[spriteCount] =
            (color & 0x00FFFFFF) | (softenedAlpha << 24);
        spriteCount++;
      }
    }

    // drawRawAtlas 仍接收固定容量缓冲；未使用槽位必须每帧清零，否则稀疏帧
    // 会把上一帧的精灵继续提交给 GPU。
    _spriteColors.fillRange(spriteCount, _maxSprites, 0);

    if (total < _maxSprites * 0.02) {
      _primed = false;
      return;
    }

    if (spriteCount > 0) {
      canvas.drawRawAtlas(
        atlas,
        _rst,
        _rects,
        _spriteColors,
        BlendMode.modulate,
        null,
        _batchPaint,
      );
    }
  }

  /// 染料浓度 → ARGB 查找表（含透明度渐变），仅在配色或辉光参数变化时重建。
  Paint? _fallbackPaint;
  Size? _fallbackSize;
  VisualizerPalette? _fallbackPalette;
  Color? _fallbackBackground;

  /// APP2-109：图集未就绪/解码失败时的廉价底色兜底，避免 Fluid 整屏空白。
  /// 按尺寸/调色板/底色缓存渐变 shader，不逐帧新建。
  void _paintFallback(
    Canvas canvas,
    Size size,
    VisualizerPalette palette,
    Color? backgroundColor,
  ) {
    if (_fallbackPaint == null ||
        _fallbackSize != size ||
        _fallbackPalette != palette ||
        _fallbackBackground != backgroundColor) {
      final base = backgroundColor ?? const Color(0xFF01030A);
      final colors = palette.gradient.isNotEmpty
          ? palette.gradient
          : <Color>[palette.primary, palette.secondary];
      _fallbackPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            base,
            Color.lerp(base, colors.first, 0.18)!,
            Color.lerp(base, colors.last, 0.28)!,
          ],
          stops: const [0.0, 0.55, 1.0],
        ).createShader(Offset.zero & size);
      _fallbackSize = size;
      _fallbackPalette = palette;
      _fallbackBackground = backgroundColor;
    }
    canvas.drawRect(Offset.zero & size, _fallbackPaint!);
  }

  Int32List _resolveColorTable(
    VisualizerPalette palette,
    double bloom,
    Color? backgroundColor,
  ) {
    final colors = palette.gradient;
    final cached = _colorTable;
    if (cached != null &&
        _tableBloom == bloom &&
        _tablePeak == palette.peak &&
        _tableBackground == backgroundColor &&
        _sameColors(_tableColors, colors)) {
      return cached;
    }

    final table = cached ?? Int32List(_lutSize);
    _tableBackground = backgroundColor;
    // 固定预设的 peak 可能仍是白色；舞台实际底色才是浅色对比度的真相源。
    final lightBackground = backgroundColor != null
        ? backgroundColor.computeLuminance() > 0.5
        : palette.peak.computeLuminance() < 0.5;
    // 只用前两段配色，末尾收到峰值色：多数主题的第三色是品红/紫，
    // 整段走完会把染料核心染成粉色花斑，反而看不出流体结构。
    final stops = <Color>[
      colors.isNotEmpty ? colors.first : palette.primary,
      colors.length > 1 ? colors[1] : palette.secondary,
      palette.peak,
    ];
    final rampStart = lightBackground ? 0.06 : 0.10;
    final rampSpan = lightBackground ? 0.42 : 0.55;
    final rampExponent = lightBackground ? 0.9 : 0.85;

    for (var i = 0; i < _lutSize; i++) {
      final t = i / (_lutSize - 1);
      final scaled = t * (stops.length - 1);
      final lowIndex = scaled.floor().clamp(0, stops.length - 1);
      final highIndex = math.min(lowIndex + 1, stops.length - 1);
      var base = Color.lerp(
        stops[lowIndex],
        stops[highIndex],
        scaled - lowIndex,
      )!;
      // 浅色底上，主题色本身偏亮，半透明只会把底色调成一片淡色；
      // 往黑里压一档当作“墨水”，与米色底拉开明度差。
      if (lightBackground) {
        base = Color.lerp(base, const Color(0xFF000000), 0.35)!;
      }
      // 只让高浓度区域显影：低浓度一律透明，画面才是一缕缕丝而不是一层雾
      final rampSpanT = ((t - rampStart) / rampSpan).clamp(0.0, 1.0).toDouble();
      final alpha = (math.pow(rampSpanT, rampExponent).toDouble() *
              (0.95 + bloom * 0.1))
          .clamp(0.0, 1.0); // APP2-111
      table[i] = base.withValues(alpha: alpha).toARGB32();
    }

    _colorTable = table;
    _tableColors = List<Color>.of(colors);
    _tableBloom = bloom;
    _tablePeak = palette.peak;
    return table;
  }

  /// 染料浓度 → 颜色表下标。gamma 预先算成 256 项查表，
  /// 避免每帧对近万个顶点各调用一次 pow。
  int _gammaIndex(double dye) {
    if (!(dye > 0)) return 0;
    final index = (dye * 255.0).round();
    return _gammaLut[index > 255 ? 255 : index];
  }

  static final Uint8List _gammaLut = _buildGammaLut();

  static Uint8List _buildGammaLut() {
    final lut = Uint8List(256);
    for (var i = 0; i < 256; i++) {
      final shaped = math.pow(i / 255.0, 1.15).toDouble() * (_lutSize - 1);
      lut[i] = shaped.round().clamp(0, _lutSize - 1);
    }
    return lut;
  }

  bool _sameColors(List<Color>? cached, List<Color> colors) {
    if (cached == null || cached.length != colors.length) return false;
    for (var i = 0; i < colors.length; i++) {
      if (cached[i].toARGB32() != colors[i].toARGB32()) return false;
    }
    return true;
  }
}
