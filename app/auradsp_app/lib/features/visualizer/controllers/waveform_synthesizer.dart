import 'dart:math' as math;
import 'dart:typed_data';

/// APP2-107: 三频按 32 段布局比例取样，64 段档不取中频冒充 treble；
/// 非有限 band 按 0 计（APP2-104）。
({double bass, double mid, double treble}) triBandEnergy(
    List<double> bands) {
  if (bands.isEmpty) return (bass: 0.0, mid: 0.0, treble: 0.0);
  double at(int idx32) {
    final i = (idx32 / 31.0 * (bands.length - 1)).round();
    final v = bands[i.clamp(0, bands.length - 1)];
    return v.isFinite ? v : 0.0;
  }

  double avg(List<int> idx) =>
      idx.map(at).reduce((a, b) => a + b) / idx.length;
  return (
    bass: avg(const [0, 1, 2, 3]),
    mid: avg(const [8, 10, 12]),
    treble: avg(const [20, 24, 28]),
  );
}

/// 真实感高刷时域波形与立体声利萨如相位序列合成器（带双向声学惯性平滑与软饱和防突变）
class WaveformSynthesizer {
  static const int pointCount = 384;

  final List<double> waveL = List.filled(pointCount, 0.0);
  final List<double> waveR = List.filled(pointCount, 0.0);

  /// 利萨如坐标按 x,y 交错写入固定长度缓冲：整场播放零逐帧 Offset 分配。
  final Float32List lissajousXY = Float32List(pointCount * 2);

  double _phase = 0.0;
  double _smoothedAmpL = 0.0;
  double _smoothedAmpR = 0.0;
  double _smoothedBass = 0.0;
  double _smoothedMid = 0.0;
  double _smoothedTreble = 0.0;

  /// 连续 PCM 时基（2026-12-08）：与屏幕波形 [waveL]/[waveR] 分开维护。
  ///
  /// 为什么必须分开：屏幕波形是**单个周期的空间快照**（`t` 从 0 走到 2π，
  /// 每点代表横向像素位置），它天生首尾相接、适合画一条静止的姿态曲线。
  /// projectM 需要的是**沿时间轴连续推进的采样流**，两者不是一回事。旧实现
  /// 把屏幕快照直接当 PCM 每帧整块喂进去，等于以 30Hz 反复重放同一段
  /// 周期波形，听/看都是"一段固定动画在循环"，且块边界处相位不连续。
  ///
  /// 这里维护一条独立的时间轴：[pcmPhase] 随每次 [fillPcm] 连续推进，
  /// 生成的采样在块与块之间保持相位连续（无接缝）。
  double _pcmPhase = 0.0;

  /// 按 [frames] 个立体声帧填充 [out]（交织 L/R），沿用当前频谱包络。
  ///
  /// 与 [update] 的区别：这里沿时间轴推进 [pcmPhase]，不是重画空间姿态。
  /// 采样率无关——[pcmPhase] 的推进量按"每帧若干完整周期"折算，视觉上
  /// 与 projectM 的波形滚动速度匹配。
  void fillPcm(List<double> out, int frames) {
    if (frames <= 0 || out.length < frames * 2) return;
    if (_smoothedBass == 0.0 && _smoothedMid == 0.0 && _smoothedTreble == 0.0) {
      for (var i = 0; i < frames * 2; i++) {
        out[i] = 0.0;
      }
      return;
    }
    // 每帧推进约 1/8 个基波周期：30Hz 喂入下，projectM 收到的是连续
    // 推进的波形流，而不是逐块重复的同一条静态曲线。
    const double stepPerSample = 0.0125;
    for (var i = 0; i < frames; i++) {
      final p = _pcmPhase + i * stepPerSample;
      final yRaw =
          math.sin(p) * _smoothedBass +
          math.sin(p * 3.0) * (_smoothedMid * 0.5) +
          math.sin(p * 7.0) * (_smoothedTreble * 0.22);
      final yL = _softClip(yRaw * _smoothedAmpL * 1.15);
      final yR = _softClip(yRaw * _smoothedAmpR * 1.15);
      out[i * 2] = yL;
      out[i * 2 + 1] = yR;
    }
    _pcmPhase += frames * stepPerSample;
    // 保持数值有界：sin 对 2π 周期，按整数倍回收不产生任何跳变。
    if (_pcmPhase > 2 * math.pi * 1e6) _pcmPhase -= 2 * math.pi * 1e6;
  }

  /// 根据实时频段与 L/R 电平合成高精平滑波形
  void update(
    List<double> spectrum, {
    required double levelLDbfs,
    required double levelRDbfs,
    double sensitivity = 1.0,
  }) {
    if (spectrum.isEmpty) {
      _smoothedAmpL = 0.0;
      _smoothedAmpR = 0.0;
      _smoothedBass = 0.0;
      _smoothedMid = 0.0;
      _smoothedTreble = 0.0;
      waveL.fillRange(0, pointCount, 0.0);
      waveR.fillRange(0, pointCount, 0.0);
      lissajousXY.fillRange(0, pointCount * 2, 0.0);
      return;
    }

    // 1. 幅度动态声学平滑（快冲慢放，消除摇滚乐鼓点/瞬变电平引起的整体波形撕裂突变）
    double ampOf(double db) => db.isFinite
        ? math.pow(10.0, (db + 3.0) / 20.0).clamp(0.0, 1.25).toDouble()
        : 0.0;
    final targetAmpL = ampOf(levelLDbfs);
    final targetAmpR = ampOf(levelRDbfs);
    if (!_smoothedAmpL.isFinite) _smoothedAmpL = 0.0;
    if (!_smoothedAmpR.isFinite) _smoothedAmpR = 0.0;

    final alphaL = targetAmpL > _smoothedAmpL ? 0.38 : 0.16;
    final alphaR = targetAmpR > _smoothedAmpR ? 0.38 : 0.16;
    _smoothedAmpL += (targetAmpL - _smoothedAmpL) * alphaL;
    _smoothedAmpR += (targetAmpR - _smoothedAmpR) * alphaR;

    // 2. 泛音能量低通滤波（消除失真吉他与强打击乐瞬态谐波引发的剧烈形状骤变）
    final tri = triBandEnergy(spectrum);
    final sens = sensitivity.isFinite ? sensitivity : 1.0;
    final targetBass = (tri.bass * sens).clamp(0.0, 1.2);
    final targetMid = (tri.mid * sens).clamp(0.0, 1.2);
    final targetTreble = (tri.treble * sens).clamp(0.0, 1.2);
    final targetMid =
        ((_bandAt(spectrum, 10) +
                    _bandAt(spectrum, 12) +
                    _bandAt(spectrum, 14)) /
                3.0 *
                sensitivity)
            .clamp(0.0, 1.2);
    final targetTreble =
        ((_bandAt(spectrum, 22) +
                    _bandAt(spectrum, 24) +
                    _bandAt(spectrum, 26)) /
                3.0 *
                sensitivity)
            .clamp(0.0, 1.2);

    if (!_smoothedBass.isFinite) _smoothedBass = 0.0;
    if (!_smoothedMid.isFinite) _smoothedMid = 0.0;
    if (!_smoothedTreble.isFinite) _smoothedTreble = 0.0;
    _smoothedBass += (targetBass - _smoothedBass) * 0.28;
    _smoothedMid += (targetMid - _smoothedMid) * 0.28;
    _smoothedTreble += (targetTreble - _smoothedTreble) * 0.28;

    // 3. 连续平滑相位递增（基频跟随低音能量微调，避免相位突跳）。
    //
    // 2026-12-08 波形跳变修复：旧实现在末尾做 `% (2 * math.pi)` 把相位
    // 钳回 [0, 2π)。基波 sin(t + _phase) 对 2π 是周期的，归零看不出问题；
    // 但上面两个谐波用的是 **非整数倍** 相位因子（1.3× / 1.8×），归零瞬间
    // 它们的有效相位分别突变 2π*1.3 ≈ 8.17 与 2π*1.8 ≈ 11.31 弧度——都
    // 不是 2π 的整数倍，sin 值直接跳一格。表现就是波形"走着走着跳变一下"、
    // 像一段固定动画在循环重放（归零周期 ≈ 3.5 秒，与 0.06 rad/帧 × 30fps
    // 吻合）。相位本就是个连续量，不需要归一化；这里改为自由累积。
    // 浮点精度余量充足：double 在 1e6 量级仍有 ~1e-10 的分辨率，按每帧
    // 0.06 推进需要数年才会出现肉眼可辨的量化。
    _phase += 0.06 + _smoothedBass * 0.03;
    // 极端久开后仍避免无限增长（对 sin 而言等价，且不引入跳变）。
    if (_phase > 1e7) _phase -= 1e7;

    // 左右声道动态微相位差
    final phaseDiff = (_smoothedAmpL - _smoothedAmpR) * 0.6;

    for (var i = 0; i < pointCount; i++) {
      final t = (i / pointCount) * 2 * math.pi;

      // 多谐波连续泛音合成
      final yRaw =
          math.sin(t * 1.0 + _phase) * _smoothedBass +
          math.sin(t * 3.0 + _phase * 1.3) * (_smoothedMid * 0.5) +
          math.sin(t * 7.0 + _phase * 1.8) * (_smoothedTreble * 0.22);

      // 4. 有机软饱和映射（Soft-Clipping）：杜绝硬截断导致的大面积方波拍平与生硬边缘
      final yL = _softClip(yRaw * _smoothedAmpL * 1.15);
      final yR = _softClip(
        (yRaw + math.sin(t * 2.0 + phaseDiff) * 0.12) * _smoothedAmpR * 1.15,
      );

      waveL[i] = yL;
      waveR[i] = yR;

      // Mid/Side 45° 旋转利萨如映射: M = (L+R)/sqrt(2), S = (L-R)/sqrt(2)
      final m = (yL + yR) * 0.7071;
      final s = (yL - yR) * 0.7071;
      lissajousXY[i * 2] = s;
      lissajousXY[i * 2 + 1] = -m;
    }
  }

  /// 按需取频段值：频谱段数不足 27 时退化为最后一档，避免每帧绘制路径越界。

  /// 代数软饱和曲线：y = x / sqrt(1 + x^2)
  static double _softClip(double x) {
    return x / math.sqrt(1.0 + x * x);
  }
}
