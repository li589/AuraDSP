/*
 * chain_spectrum_analyzer.dart — 处理链频响测量组件（EqualizerAPO 风格）
 * 1. 端到端全链路复合传递函数解析（从首个效果器到末级插件槽位，纯内存静音仿真，绝不向扬声器发声）
 * 2. 真实声学参数联动：EQ、Filter、Shelf、Bass、Dynamic EQ、Loudness、Crossfeed、
 *    Tube/Exciter、Spatial（空间声学耳廓滤波）、Convolver（卷积IR频谱）、
 *    DDC（VDC耳机校准滤波）、Liveprog（脚本特征响应）、Limiter等全链路联动
 * 3. 多声道动态适配：严格对齐设置中的有效声道数（2/4/6/8声道），提供 FL/FR/C/LFE/SL/SR/BL/BR 逐声道分析
 * 4. Voicemeeter (VB) 驱动严格隔离：仅在 ModeCaps.routeSelector 为真的模式下展示总线下拉
 * 5. 延迟精准测定与反哺：同步更新 model.latencyMs 与主状态机
 * 6. 交互式 EqualizerAPO 风格曲线/折线图：对数网格、十字准星探针、dB刻度线、几何节点折线模式
 */

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/audio_modes.dart';
import '../../core/design.dart';
import '../../core/effect_registry.dart';
import '../../core/error_sink.dart';
import '../../core/io/resource_gate.dart';
import '../../core/channel_layout.dart';
// arbmag_card.dart 是 effects_page.dart 的 part 文件，节点解析函数归父库。
import '../effects_page.dart' show parseArbmagNodes;
import '../../core/eel_slider_parser.dart';
import '../../core/state.dart';
import '../../core/theme.dart';
import '../../core/ui_helpers.dart';
import '../../ui/widgets.dart' show vbBusNames;

/// 频响分析计算结果结构体
class FullChainResponseResult {
  final List<double> frequencies;
  final List<double> gainsDb;
  final double totalLatencyMs;
  final double coreLatencyMs;
  final double pluginLatencyMs;
  final bool isBusBypassed;
  final double minGain;
  final double maxGain;

  const FullChainResponseResult({
    required this.frequencies,
    required this.gainsDb,
    required this.totalLatencyMs,
    required this.coreLatencyMs,
    required this.pluginLatencyMs,
    this.isBusBypassed = false,
    required this.minGain,
    required this.maxGain,
  });
}

/// 固定频率轴的三角值缓存（按采样率缓存，避免每个频带/频点重复算 sin/cos）。
class _FreqTrig {
  final List<double> cosW;
  final List<double> sinW;
  final List<double> cos2W;
  final List<double> sin2W;

  _FreqTrig(List<double> freqs, int sampleRate)
    : cosW = List<double>.filled(freqs.length, 0.0),
      sinW = List<double>.filled(freqs.length, 0.0),
      cos2W = List<double>.filled(freqs.length, 0.0),
      sin2W = List<double>.filled(freqs.length, 0.0) {
    for (var i = 0; i < freqs.length; i++) {
      final w = 2.0 * math.pi * freqs[i] / sampleRate;
      cosW[i] = math.cos(w);
      sinW[i] = math.sin(w);
      cos2W[i] = math.cos(2.0 * w);
      sin2W[i] = math.sin(2.0 * w);
    }
  }

  int get length => cosW.length;
}

/// 归一化前的二阶传递函数系数（b0,b1,b2,a0,a1,a2）。
class _BiquadCoeffs {
  final double b0, b1, b2, a0, a1, a2;
  const _BiquadCoeffs(this.b0, this.b1, this.b2, this.a0, this.a1, this.a2);

  double _magSq(double cosW, double sinW, double cos2W, double sin2W) {
    final numRe = b0 + b1 * cosW + b2 * cos2W;
    final numIm = -(b1 * sinW + b2 * sin2W);
    final denRe = a0 + a1 * cosW + a2 * cos2W;
    final denIm = -(a1 * sinW + a2 * sin2W);
    return (numRe * numRe + numIm * numIm) /
        (denRe * denRe + denIm * denIm);
  }

  double magSqAt(double f, int sampleRate) {
    final w = 2.0 * math.pi * f / sampleRate;
    return _magSq(
      math.cos(w),
      math.sin(w),
      math.cos(2.0 * w),
      math.sin(2.0 * w),
    );
  }

  double magSqAtTrig(_FreqTrig trig, int i) =>
      _magSq(trig.cosW[i], trig.sinW[i], trig.cos2W[i], trig.sin2W[i]);

  double dbAt(double f, int sampleRate) {
    final magSq = magSqAt(f, sampleRate);
    if (!magSq.isFinite || magSq <= 0) return 0.0;
    return 10.0 * math.log(magSq) / math.ln10;
  }

  double dbAtTrig(_FreqTrig trig, int i) {
    final magSq = magSqAtTrig(trig, i);
    if (!magSq.isFinite || magSq <= 0) return 0.0;
    return 10.0 * math.log(magSq) / math.ln10;
  }
}

/// 纯静音频响分析计算器（绝不发声，内存数学传递函数解析）
class FullChainTransferCalculator {
  static const int kPointCount = 256;
  static const double kMinFreq = 20.0;
  static const double kMaxFreq = 20000.0;

  // 缓存 VDC 滤波系数避免频繁解析
  static String? _cachedVdcKey;
  static List<List<double>> _cachedVdcBiquads = [];
  static DateTime? _cachedVdcAt;

  /// 等比对数频率点（固定 256 点，只算一次）。
  /// 旧实现每次 compute/构建都重新做 256 次 exp 并分配列表。
  static final List<double> _logFrequencies = List<double>.unmodifiable(
    List<double>.generate(kPointCount, (i) {
      final logMin = math.log(kMinFreq);
      final logMax = math.log(kMaxFreq);
      final t = i / (kPointCount - 1);
      return math.exp(logMin + t * (logMax - logMin));
    }),
  );

  /// 生成等比对数频率点
  static List<double> getLogFrequencies() => _logFrequencies;

  static int? _trigRate;
  static _FreqTrig? _trigCache;

  static _FreqTrig _trigFor(int sampleRate) {
    if (_trigRate == sampleRate && _trigCache != null) return _trigCache!;
    final trig = _FreqTrig(_logFrequencies, sampleRate);
    _trigRate = sampleRate;
    _trigCache = trig;
    return trig;
  }

  static _BiquadCoeffs? _peakingCoeffs({
    required double center,
    required double gainDb,
    required double q,
    required int sampleRate,
  }) {
    if (!gainDb.isFinite || gainDb.abs() < 1e-9) return null;
    if (center <= 0 || sampleRate <= 0) return null;
    final qq = q.isFinite ? q.clamp(0.3, 10.0).toDouble() : 0.707;
    final a = math.pow(10.0, gainDb / 40.0).toDouble();
    final w0 = 2.0 * math.pi * center / sampleRate;
    final alpha = math.sin(w0) / (2.0 * qq);
    final cosW0 = math.cos(w0);
    final b0 = 1.0 + alpha * a;
    final b1 = -2.0 * cosW0;
    final b2 = 1.0 - alpha * a;
    final a0 = 1.0 + alpha / a;
    final a1 = -2.0 * cosW0;
    final a2 = 1.0 - alpha / a;
    return _BiquadCoeffs(b0, b1, b2, a0, a1, a2);
  }

  /// RBJ Peaking EQ 增益计算 (dB)
  static double calcPeakingDb({
    required double f,
    required double center,
    required double gainDb,
    required double q,
    required int sampleRate,
  }) {
    if (f <= 0) return 0.0;
    final coeffs = _peakingCoeffs(
      center: center,
      gainDb: gainDb,
      q: q,
      sampleRate: sampleRate,
    );
    if (coeffs == null) return 0.0;
    return coeffs.dbAt(f, sampleRate);
  }

  static _BiquadCoeffs? _lowShelfCoeffs({
    required double cutoff,
    required double gainDb,
    required double q,
    required int sampleRate,
  }) {
    if (!gainDb.isFinite || gainDb.abs() < 1e-9) return null;
    if (cutoff <= 0 || sampleRate <= 0) return null;
    final a = math.pow(10.0, gainDb / 40.0).toDouble();
    final w0 = 2.0 * math.pi * cutoff / sampleRate;
    final cosW0 = math.cos(w0);
    final sinW0 = math.sin(w0);
    final qq = q.isFinite && q > 0 ? q : 0.707;
    final radicand = (a + 1.0 / a) * (1.0 / qq - 1.0) + 2.0;
    final alpha = (sinW0 / 2.0) * math.sqrt(math.max(0.0, radicand));
    final twoSqrtAAlpha = 2.0 * math.sqrt(a) * alpha;

    final b0 = a * ((a + 1.0) - (a - 1.0) * cosW0 + twoSqrtAAlpha);
    final b1 = 2.0 * a * ((a - 1.0) - (a + 1.0) * cosW0);
    final b2 = a * ((a + 1.0) - (a - 1.0) * cosW0 - twoSqrtAAlpha);
    final a0 = (a + 1.0) + (a - 1.0) * cosW0 + twoSqrtAAlpha;
    final a1 = -2.0 * ((a - 1.0) + (a + 1.0) * cosW0);
    final a2 = (a + 1.0) + (a - 1.0) * cosW0 - twoSqrtAAlpha;
    return _BiquadCoeffs(b0, b1, b2, a0, a1, a2);
  }

  /// RBJ Low-Shelf 滤波器传递函数增益 (dB)
  static double calcLowShelfDb({
    required double f,
    required double cutoff,
    required double gainDb,
    required double q,
    required int sampleRate,
  }) {
    if (f <= 0) return 0.0;
    final coeffs = _lowShelfCoeffs(
      cutoff: cutoff,
      gainDb: gainDb,
      q: q,
      sampleRate: sampleRate,
    );
    if (coeffs == null) return 0.0;
    return coeffs.dbAt(f, sampleRate);
  }

  /// RBJ High-Shelf 滤波器传递函数增益 (dB)
  static double calcHighShelfDb({
    required double f,
    required double cutoff,
    required double gainDb,
    required double q,
    required int sampleRate,
  }) {
    if (!gainDb.isFinite || gainDb.abs() < 1e-9) return 0.0;
    if (f <= 0 || cutoff <= 0 || sampleRate <= 0) return 0.0;
    final a = math.pow(10.0, gainDb / 40.0);
    final w0 = 2.0 * math.pi * cutoff / sampleRate;
    final cosW0 = math.cos(w0);
    final sinW0 = math.sin(w0);
    final qq = q.isFinite && q > 0 ? q : 0.707;
    final radicand = (a + 1.0 / a) * (1.0 / qq - 1.0) + 2.0;
    final alpha = (sinW0 / 2.0) * math.sqrt(math.max(0.0, radicand));
    final twoSqrtAAlpha = 2.0 * math.sqrt(a) * alpha;

    final b0 = a * ((a + 1.0) + (a - 1.0) * cosW0 + twoSqrtAAlpha);
    final b1 = -2.0 * a * ((a - 1.0) + (a + 1.0) * cosW0);
    final b2 = a * ((a + 1.0) + (a - 1.0) * cosW0 - twoSqrtAAlpha);
    final a0 = (a + 1.0) - (a - 1.0) * cosW0 + twoSqrtAAlpha;
    final a1 = 2.0 * ((a - 1.0) - (a + 1.0) * cosW0);
    final a2 = (a + 1.0) - (a - 1.0) * cosW0 - twoSqrtAAlpha;

    final w = 2.0 * math.pi * f / sampleRate;
    final cosW = math.cos(w);
    final cos2W = math.cos(2.0 * w);
    final sinW = math.sin(w);
    final sin2W = math.sin(2.0 * w);
    final numRe = b0 + b1 * cosW + b2 * cos2W;
    final numIm = -(b1 * sinW + b2 * sin2W);
    final denRe = a0 + a1 * cosW + a2 * cos2W;
    final denIm = -(a1 * sinW + a2 * sin2W);
    final magSq =
        (numRe * numRe + numIm * numIm) / (denRe * denRe + denIm * denIm);
    if (!magSq.isFinite || magSq <= 0) return 0.0;
    return 10.0 * math.log(magSq) / math.ln10;
  }

  /// RBJ Notch 陷波滤波器传递函数增益 (dB)
  static double calcNotchDb({
    required double f,
    required double cutoff,
    required double q,
    required int sampleRate,
  }) {
    if (f <= 0 || cutoff <= 0 || sampleRate <= 0) return 0.0;
    final w0 = 2.0 * math.pi * cutoff / sampleRate;
    final cosW0 = math.cos(w0);
    final alpha = math.sin(w0) / (2.0 * (q.isFinite ? q.clamp(0.1, 10.0) : 0.707));
    final b0 = 1.0;
    final b1 = -2.0 * cosW0;
    final b2 = 1.0;
    final a0 = 1.0 + alpha;
    final a1 = -2.0 * cosW0;
    final a2 = 1.0 - alpha;
    final w = 2.0 * math.pi * f / sampleRate;
    final cosW = math.cos(w);
    final cos2W = math.cos(2.0 * w);
    final sinW = math.sin(w);
    final sin2W = math.sin(2.0 * w);
    final numRe = b0 + b1 * cosW + b2 * cos2W;
    final numIm = -(b1 * sinW + b2 * sin2W);
    final denRe = a0 + a1 * cosW + a2 * cos2W;
    final denIm = -(a1 * sinW + a2 * sin2W);
    final magSq =
        (numRe * numRe + numIm * numIm) / (denRe * denRe + denIm * denIm);
    if (magSq <= 1e-12) return -60.0;
    return (10.0 * math.log(magSq) / math.ln10).clamp(-60.0, 40.0);
  }

  static double _wrapDeg(double deg) {
    if (!deg.isFinite) return 0.0;
    return (deg + 180.0) % 360.0 - 180.0;
  }

  static double _calcOnePoleLpMagSq(double f, double fc, int sampleRate) {
    final a = 1.0 - math.exp(-2.0 * math.pi * fc / sampleRate);
    final w = 2.0 * math.pi * f / sampleRate;
    final oneMinusA = 1.0 - a;
    final den = 1.0 + oneMinusA * oneMinusA - 2.0 * oneMinusA * math.cos(w);
    return (a * a) / (den > 1e-12 ? den : 1e-12);
  }

  static void _applySpatialDb({
    required AppModel model,
    required List<double> freqs,
    required List<double> gains,
    required String channel,
    required int sampleRate,
  }) {
    final ch = model.effectiveChannelCount;
    final isBinaural = model.spatialBinaural && model.spatialOn && ch >= 4;
    final isDiscrete = !isBinaural && ch >= 4 && model.channelsMode == 1;
    final isLfe = channel == 'LFE';
    final isFrontPair = channel == 'FL' || channel == 'FR';

    if (!isBinaural && isLfe) return;
    double spatialWeight = 1.0;
    if (isDiscrete) {
      if (isFrontPair) {
        spatialWeight = 1.0;
      } else if (channel == 'all') {
        spatialWeight = 2.0 / ch;
      } else {
        return;
      }
    } else if (isBinaural && !isFrontPair && channel != 'all') {
      return;
    }

    final room = model.spatialRoom.clamp(0.0, 1.0);
    final width = model.spatialWidth.clamp(0.5, 1.5);
    final center = model.spatialCenter.clamp(0.0, 1.0);
    final outGainDb = model.spatialOutGain.clamp(-12.0, 6.0);
    final mix = model.spatialMix.clamp(0.0, 1.0);
    if (mix <= 0.0 && outGainDb == 0.0) return;
    final elev = model.spatialElevation.clamp(-30.0, 30.0);
    final head = model.spatialHeadAzim.clamp(-180.0, 180.0);
    final ev = (elev / 30.0).clamp(-1.0, 1.0);
    final outGainLinSq = model.spatialAutoGain
        ? 1.0
        : math.pow(10.0, outGainDb / 10.0).toDouble();

    final srcDeg = <double>[];
    final srcPowWeight = <double>[];
    final double norm;
    if (!isBinaural) {
      const kSpatDeg = [-30.0, 0.0, 30.0, -110.0, 110.0];
      srcDeg.addAll([for (final d in kSpatDeg) _wrapDeg(d * width - head)]);
      srcPowWeight.addAll([1.0, 0.5 * center * center, 1.0, 0.49, 0.49]);
      norm =
          1.0 /
          math.sqrt(
            2.0 +
                0.5 * center * center +
                0.98 +
                (room > 0.001 ? room * 0.4 : 0.0),
          );
    } else {
      final nsrc = ch.clamp(2, 8);
      const kBinauralDeg = [
        -30.0,
        30.0,
        0.0,
        0.0,
        -110.0,
        110.0,
        -150.0,
        150.0,
      ];
      final cGain = 0.5 + 0.5 * center;
      for (var c = 0; c < nsrc; c++) {
        if (c == 3) continue; // LFE 不进入空间源表
        final base = kBinauralDeg[c];
        srcDeg.add(_wrapDeg(c == 2 ? -head : base * width - head));
        srcPowWeight.add(c == 2 ? cGain * cGain : 1.0);
      }
      norm = 1.0 / math.sqrt(2.0 + 0.5 * (nsrc - 2));
    }

    // B3c 矩形房间 1/2 阶镜像源能量和（平滑无梳状纹路）
    var reflPowL = 0.0;
    var reflPowR = 0.0;
    if (room > 0.0005) {
      final hx = 0.8 + 1.7 * room;
      final hy = 1.2 + 2.3 * room;
      const ey = 1.5;
      final refl = 0.5 + 0.4 * room;
      final ix = <double>[
        2 * hx,
        -2 * hx,
        0,
        0,
        4 * hx,
        -4 * hx,
        0,
        0,
        -2 * hx,
        -2 * hx,
        2 * hx,
        2 * hx,
      ];
      final iy = <double>[
        ey,
        ey,
        2 * hy - ey,
        -2 * hy - ey,
        ey,
        ey,
        4 * hy - ey,
        -4 * hy - ey,
        -(2 * hy - ey),
        (2 * hy - ey),
        -(2 * hy - ey),
        (2 * hy - ey),
      ];
      const ord = [1, 1, 1, 1, 2, 2, 2, 2, 2, 2, 2, 2];
      const monoSendVar = 0.5;
      for (var k = 0; k < 12; k++) {
        final dist = math.sqrt(ix[k] * ix[k] + iy[k] * iy[k]);
        final az = _wrapDeg(math.atan2(ix[k], iy[k]) * 180.0 / math.pi - head);
        final s = math.sin(az * math.pi / 180.0);
        final gl = s > 0.0 ? 1.0 - 0.5 * s : 1.0;
        final gr = s > 0.0 ? 1.0 : 1.0 - 0.5 * (-s);
        final rp = ord[k] >= 2 ? refl * refl : refl;
        final g = room * rp / (dist < 0.5 ? 0.5 : dist);
        reflPowL += monoSendVar * (g * gl) * (g * gl);
        reflPowR += monoSendVar * (g * gr) * (g * gr);
      }
    }

    final nFreq = freqs.length;
    final wetPows = List<double>.filled(nFreq, 0.0);
    final fc1 = 7200.0 + 2600.0 * ev;
    final g1 = -2.2 * (0.7 + 0.3 * ev.abs());
    final normSq = norm * norm;

    double earTransferPow(int ear, double f) {
      var dirPow = 0.0;
      for (var s = 0; s < srcDeg.length; s++) {
        final deg = srcDeg[s];
        final isCenter = deg.abs() < 0.5;
        final isFar =
            !isCenter && ((deg > 0.5 && ear == 0) || (deg < -0.5 && ear == 1));
        final th = deg.abs() * math.pi / 180.0;
        double headPow = 1.0;
        if (isFar) {
          final ax = (th / (math.pi * 0.5)).clamp(0.0, 1.0);
          final farGain = 1.0 - 0.5 * ax;
          final ax2 = (th / (110.0 * math.pi / 180.0)).clamp(0.0, 1.0);
          final fcLp = (8000.0 - 5500.0 * ax2).clamp(1500.0, 8000.0);
          headPow =
              farGain * farGain * _calcOnePoleLpMagSq(f, fcLp, sampleRate);
        }
        final rear = deg.abs() > 90.0;
        final g0 = (rear ? -4.0 : 2.2) - (isFar ? 1.0 : 0.0);
        final p0Db = calcPeakingDb(
          f: f,
          center: rear ? 10500.0 : 8200.0,
          gainDb: g0,
          q: 1.1,
          sampleRate: sampleRate,
        );
        final p1Db = calcPeakingDb(
          f: f,
          center: fc1,
          gainDb: g1,
          q: 2.0,
          sampleRate: sampleRate,
        );
        final pinnaPow = math.pow(10.0, (p0Db + p1Db) / 10.0).toDouble();
        dirPow += srcPowWeight[s] * headPow * pinnaPow;
      }

      var rPow = 0.0;
      final baseRefl = ear == 0 ? reflPowL : reflPowR;
      if (baseRefl > 0.0) {
        final r0Db = calcPeakingDb(
          f: f,
          center: 8000.0,
          gainDb: 2.5,
          q: 1.0,
          sampleRate: sampleRate,
        );
        final r1Db = calcPeakingDb(
          f: f,
          center: 12500.0,
          gainDb: -3.0,
          q: 2.0,
          sampleRate: sampleRate,
        );
        rPow = baseRefl * math.pow(10.0, (r0Db + r1Db) / 10.0).toDouble();
      }
      return normSq * (dirPow + rPow) * outGainLinSq;
    }

    var meanWetPow = 0.0;
    for (var i = 0; i < nFreq; i++) {
      final f = freqs[i];
      final double ep;
      if (channel == 'FL') {
        ep = earTransferPow(0, f);
      } else if (channel == 'FR') {
        ep = earTransferPow(1, f);
      } else {
        ep = 0.5 * (earTransferPow(0, f) + earTransferPow(1, f));
      }
      wetPows[i] = ep;
      meanWetPow += ep;
    }
    meanWetPow /= nFreq;

    final agScale = (model.spatialAutoGain && meanWetPow > 1e-6)
        ? 1.0 / meanWetPow
        : 1.0;

    for (var i = 0; i < nFreq; i++) {
      final wetAmp = math.sqrt(wetPows[i] * agScale);
      var totalAmp = (1.0 - mix) + mix * wetAmp;
      if (isDiscrete && channel == 'all') {
        totalAmp = math.sqrt(
          (1.0 - spatialWeight) + spatialWeight * totalAmp * totalAmp,
        );
      }
      gains[i] += 20.0 * math.log(math.max(totalAmp, 1e-6)) / math.ln10;
    }
  }

  static List<double> _interpolateProbeCurve(
    List<double> freqs,
    List<double> probeDb,
    double fMax,
  ) {
    final n = probeDb.length;
    if (n < 2) return List<double>.filled(freqs.length, 0.0);
    final f0 = 20.0;
    final f1 = math.max(fMax, f0 + 1.0);
    final lf0 = math.log(f0);
    final span = math.log(f1) - lf0;
    return List<double>.generate(freqs.length, (i) {
      final f = freqs[i].clamp(f0, f1);
      final u = ((math.log(f) - lf0) / span).clamp(0.0, 1.0) * (n - 1);
      final idx0 = u.floor().clamp(0, n - 1);
      final idx1 = (idx0 + 1).clamp(0, n - 1);
      final frac = u - idx0;
      return probeDb[idx0] * (1.0 - frac) + probeDb[idx1] * frac;
    }, growable: false);
  }

  static double? _resolveEelToken(
    String raw,
    Map<int, double> sliderValues,
    List<double> params,
    Map<int, EelSliderMeta> metas,
  ) {
    final s = raw.trim();
    final lit = double.tryParse(s);
    if (lit != null) return lit;
    final m = RegExp(r'^slider(\d+)$').firstMatch(s);
    if (m != null) {
      final idx = int.tryParse(m.group(1)!) ?? 0;
      if (idx >= 1) {
        if (sliderValues.containsKey(idx)) return sliderValues[idx];
        if (idx - 1 < params.length) return params[idx - 1];
        return metas[idx]?.defaultVal ?? 0.0;
      }
    }
    return null;
  }

  /// 纯 Dart 离线脚本分析回退（用于无 DLL 单元测试或异步探针就绪前的首帧）
  static List<double> _calcLiveprogFallbackDb({
    required String code,
    required List<double> params,
    required Map<int, double> sliderValues,
    required Map<int, EelSliderMeta> metas,
    required List<double> freqs,
    required int sampleRate,
    required String channel,
  }) {
    final out = List<double>.filled(freqs.length, 0.0);
    final trimmed = code.trim();
    if (trimmed.isEmpty) return out;

    // 发生器脚本不叠加假染色
    if (trimmed.contains('GeneratePinkNoise') ||
        trimmed.contains('InitPinkNoise')) {
      return out;
    }

    // 1. 解析 EqualizerAPO / RBJ 导出脚本中的 preamp 与每滤波器段
    // APP2-08: 注释掉的赋值不算，后写覆盖取末次。
    final codeOnly = trimmed
        .split('\n')
        .map((line) {
          final i = line.indexOf('//');
          return i >= 0 ? line.substring(0, i) : line;
        })
        .join('\n');
    RegExpMatch? lastMatchOf(String pattern) {
      final all = RegExp(pattern).allMatches(codeOnly).toList();
      return all.isEmpty ? null : all.last;
    }

    final gPre = lastMatchOf(r'g_preamp_db\s*=\s*([-+]?\d+(?:\.\d+)?)');
    final lPre = lastMatchOf(r'l_preamp_db\s*=\s*([-+]?\d+(?:\.\d+)?)');
    final rPre = lastMatchOf(r'r_preamp_db\s*=\s*([-+]?\d+(?:\.\d+)?)');

    final filterCommentRe = RegExp(
      r'//\s*Filter\s+\d+:\s*(PK|LSC|HSC|LP|HP|BP|NO)\s+([-+]?\d+(?:\.\d+)?)\s*Hz\s+([-+]?\d+(?:\.\d+)?)\s*dB\s+Q=([-+]?\d+(?:\.\d+)?)',
      caseSensitive: false,
    );
    final calcBiquadRe = RegExp(
      r'([A-Za-z_]\w*)\.calc_biquad\(\s*([^,]+?)\s*,\s*([^,]+?)\s*,\s*([^)]+?)\s*\)',
    );

    if (gPre != null || filterCommentRe.hasMatch(trimmed)) {
      final gp = double.tryParse(gPre?.group(1) ?? '') ?? 0.0;
      final lp = double.tryParse(lPre?.group(1) ?? '') ?? 0.0;
      final rp = double.tryParse(rPre?.group(1) ?? '') ?? 0.0;
      final chPreamp =
          gp +
          (channel == 'FL' ? lp : (channel == 'FR' ? rp : 0.5 * (lp + rp)));
      if (chPreamp != 0.0) {
        for (var i = 0; i < freqs.length; i++) {
          out[i] += chPreamp;
        }
      }

      var scope = 'all'; // 'all' | 'FL' | 'FR'
      for (final line in trimmed.split('\n')) {
        final ls = line.trim();
        if (ls.contains('Channel L Specific')) {
          scope = 'FL';
          continue;
        }
        if (ls.contains('Channel R Specific')) {
          scope = 'FR';
          continue;
        }
        if (ls.contains('Global Filters')) {
          scope = 'all';
          continue;
        }
        final fm = filterCommentRe.firstMatch(ls);
        if (fm == null) continue;
        if (scope == 'FL' && channel == 'FR') continue;
        if (scope == 'FR' && channel == 'FL') continue;
        final kind = fm.group(1)!.toUpperCase();
        final fc = double.tryParse(fm.group(2)!) ?? 1000.0;
        final gDb = double.tryParse(fm.group(3)!) ?? 0.0;
        final q = double.tryParse(fm.group(4)!) ?? 0.707;
        final w = (scope != 'all' && channel == 'all') ? 0.5 : 1.0;
        for (var i = 0; i < freqs.length; i++) {
          final f = freqs[i];
          final double db = switch (kind) {
            'PK' => calcPeakingDb(
              f: f,
              center: fc,
              gainDb: gDb,
              q: q,
              sampleRate: sampleRate,
            ),
            'LSC' => calcLowShelfDb(
              f: f,
              cutoff: fc,
              gainDb: gDb,
              q: q,
              sampleRate: sampleRate,
            ),
            'HSC' => calcHighShelfDb(
              f: f,
              cutoff: fc,
              gainDb: gDb,
              q: q,
              sampleRate: sampleRate,
            ),
            'LP' => calcFilterDb(
              f: f,
              cutoff: fc,
              type: 1,
              q: q,
              sampleRate: sampleRate,
            ),
            'HP' => calcFilterDb(
              f: f,
              cutoff: fc,
              type: 0,
              q: q,
              sampleRate: sampleRate,
            ),
            'BP' => calcFilterDb(
              f: f,
              cutoff: fc,
              type: 2,
              q: q,
              sampleRate: sampleRate,
            ),
            'NO' => calcNotchDb(f: f, cutoff: fc, q: q, sampleRate: sampleRate),
            _ => 0.0,
          };
          out[i] += db * w;
        }
      }
      return out;
    }

    // 2. Peaking EQ 模板（obj.calc_biquad(freq, q, gain_db)）
    final bqMatches = calcBiquadRe.allMatches(codeOnly).toList();
    if (bqMatches.isNotEmpty) {
      final seenObjs = <String>{};
      // APP2-08: 同对象二次配置取末次。
      for (final m in bqMatches.reversed) {
        final obj = m.group(1)!;
        final objUpper = obj.toUpperCase();
        final isObjL = objUpper.endsWith('L');
        final isObjR = objUpper.endsWith('R') && !objUpper.endsWith('FILTER');
        if (isObjL && !isObjR && channel == 'FR') continue;
        if (isObjR && !isObjL && channel == 'FL') continue;
        if (!seenObjs.add(obj)) continue;
        final fc = _resolveEelToken(m.group(2)!, sliderValues, params, metas);
        final q = _resolveEelToken(m.group(3)!, sliderValues, params, metas);
        final g = _resolveEelToken(m.group(4)!, sliderValues, params, metas);
        if (fc != null && q != null && g != null) {
          // APP2-08: all 声道下单侧滤波半权重，不双倍叠加。
          final w = (channel == 'all' && (isObjL != isObjR)) ? 0.5 : 1.0;
          for (var i = 0; i < freqs.length; i++) {
            out[i] += w * calcPeakingDb(
              f: freqs[i],
              center: fc,
              gainDb: g,
              q: q,
              sampleRate: sampleRate,
            );
          }
        }
      }
      return out;
    }

    // 3. 三频段分频模板（IIRBandSplitterInit(mem, fLo, fHi)）
    final splitMatch = RegExp(
      r'IIRBandSplitterInit\(\s*[^,]+,\s*([-+]?\d+(?:\.\d+)?)\s*,\s*([-+]?\d+(?:\.\d+)?)\s*\)',
    ).firstMatch(codeOnly);
    if (splitMatch != null) {
      var fLo = (double.tryParse(splitMatch.group(1)!) ?? 250.0)
          .clamp(20.0, 20000.0);
      var fHi = (double.tryParse(splitMatch.group(2)!) ?? 3500.0)
          .clamp(20.0, 20000.0);
      if (fHi <= fLo) fHi = fLo * 2;
      final gLo = math.pow(
        10.0,
        (_resolveEelToken('slider1', sliderValues, params, metas) ?? 0.0) /
            20.0,
      );
      final gMid = math.pow(
        10.0,
        (_resolveEelToken('slider2', sliderValues, params, metas) ?? 0.0) /
            20.0,
      );
      final gHi = math.pow(
        10.0,
        (_resolveEelToken('slider3', sliderValues, params, metas) ?? 0.0) /
            20.0,
      );
      for (var i = 0; i < freqs.length; i++) {
        final f = freqs[i];
        final r1 = f / fLo;
        final lp = 1.0 / (1.0 + math.pow(r1, 4));
        final r2 = f / fHi;
        final hp = math.pow(r2, 4) / (1.0 + math.pow(r2, 4));
        final bp = math.max(0.0, 1.0 - lp - hp);
        final amp = (lp * gLo + bp * gMid + hp * gHi).clamp(1e-3, 100.0);
        out[i] = 20.0 * math.log(amp) / math.ln10;
      }
      return out;
    }

    // 4. 滑块 dB 增益映射（如 gain = 10 ^ (slider1 / 20)）
    final dbGainMatch = RegExp(
      r'10\s*\^\s*\(\s*(slider\d+)\s*/\s*20(?:\.0+)?\s*\)',
    ).firstMatch(codeOnly);
    if (dbGainMatch != null) {
      final gDb = _resolveEelToken(
        dbGainMatch.group(1)!,
        sliderValues,
        params,
        metas,
      );
      if (gDb != null) {
        final cl = gDb.clamp(-60.0, 30.0);
        for (var i = 0; i < freqs.length; i++) {
          out[i] = cl;
        }
      }
      return out;
    }

    // 5. 常量乘子（如 spl0 *= 0.5 / spl0 = 0）
    final mulMatch = RegExp(r'spl[01]\s*\*=\s*([-+]?\d+(?:\.\d+)?)')
        .firstMatch(codeOnly);
    if (mulMatch != null) {
      final lin = double.tryParse(mulMatch.group(1)!)?.abs() ?? 1.0;
      final db = lin <= 1e-3
          ? -60.0
          : (20.0 * math.log(lin) / math.ln10).clamp(-60.0, 30.0);
      for (var i = 0; i < freqs.length; i++) {
        out[i] = db;
      }
    }
    return out;
  }

  static void _applyLiveprogStageDb({
    required AppModel model,
    required bool multichannel,
    required List<double> freqs,
    required List<double> gains,
    required String channel,
    required int sampleRate,
  }) {
    final code = (multichannel ? model.lpMcCode : model.lpCode)?.trim() ?? '';
    if (code.isEmpty) return;

    final chCount = model.effectiveChannelCount;
    final isBinaural = model.spatialBinaural && model.spatialOn && chCount >= 4;
    final isDiscrete = !isBinaural && chCount >= 4 && model.channelsMode == 1;
    final isLfe = channel == 'LFE';
    final isFrontPair = channel == 'FL' || channel == 'FR';

    double stageWeight = 1.0;
    String probeCh = channel;
    if (!multichannel) {
      if (isLfe) return;
      if (isDiscrete) {
        if (isFrontPair) {
          stageWeight = 1.0;
        } else if (channel == 'all') {
          stageWeight = 2.0 / chCount;
        } else {
          return;
        }
      }
      probeCh = isFrontPair ? channel : 'all';
    }

    final cached = model.cachedLiveprogResponse(
      multichannel: multichannel,
      spectrumChannel: probeCh,
    );
    final workRate = multichannel ? sampleRate : eqWorkingRateFor(sampleRate);
    final List<double> deltaDb;
    if (cached != null) {
      deltaDb = _interpolateProbeCurve(freqs, cached.gainsDb, cached.fMax);
    } else {
      deltaDb = _calcLiveprogFallbackDb(
        code: code,
        params: model.effectiveLiveprogParams(multichannel: multichannel),
        sliderValues: multichannel
            ? model.lpMcSliderValues
            : model.lpSliderValues,
        metas: multichannel ? model.lpMcSliderMetas : model.lpSliderMetas,
        freqs: freqs,
        sampleRate: workRate,
        channel: probeCh,
      );
    }

    for (var i = 0; i < freqs.length; i++) {
      final d = deltaDb[i];
      if (stageWeight >= 0.999) {
        gains[i] += d;
      } else {
        final linPow = math.pow(10.0, d / 10.0).toDouble();
        final avgPow = (1.0 - stageWeight) + stageWeight * linPow;
        gains[i] += (10.0 * math.log(math.max(avgPow, 1e-6)) / math.ln10).clamp(
          -60.0,
          30.0,
        );
      }
    }
  }

  /// 二阶通用滤波传递函数增益 (HPF, LPF, BPF)
  static _BiquadCoeffs? _filterCoeffs({
    required double cutoff,
    required int type, // 0 = HPF, 1 = LPF, 2 = BPF
    required double q,
    required int sampleRate,
  }) {
    if (cutoff <= 0 || sampleRate <= 0) return null;
    final w0 = 2.0 * math.pi * cutoff / sampleRate;
    final cosW0 = math.cos(w0);
    final sinW0 = math.sin(w0);
    final alpha = sinW0 / (2.0 * q.clamp(0.1, 10.0));

    double b0 = 0.0, b1 = 0.0, b2 = 0.0;
    final a0 = 1.0 + alpha;
    final a1 = -2.0 * cosW0;
    final a2 = 1.0 - alpha;

    switch (type) {
      case 0: // HPF
        b0 = (1.0 + cosW0) / 2.0;
        b1 = -(1.0 + cosW0);
        b2 = (1.0 + cosW0) / 2.0;
        break;
      case 1: // LPF
        b0 = (1.0 - cosW0) / 2.0;
        b1 = 1.0 - cosW0;
        b2 = (1.0 - cosW0) / 2.0;
        break;
      case 2: // BPF
        b0 = alpha;
        b1 = 0.0;
        b2 = -alpha;
        break;
    }
    return _BiquadCoeffs(b0, b1, b2, a0, a1, a2);
  }

  static double calcFilterDb({
    required double f,
    required double cutoff,
    required int type, // 0 = HPF, 1 = LPF, 2 = BPF
    required double q,
    required int sampleRate,
  }) {
    if (f <= 0) return 0.0;
    final coeffs = _filterCoeffs(
      cutoff: cutoff,
      type: type,
      q: q,
      sampleRate: sampleRate,
    );
    if (coeffs == null) return 0.0;
    final magSq = coeffs.magSqAt(f, sampleRate);
    if (magSq <= 1e-12) return -60.0;
    return (10.0 * math.log(magSq) / math.ln10).clamp(-60.0, 40.0);
  }

  static void _addBiquadGains(
    List<double> gains,
    _FreqTrig trig,
    _BiquadCoeffs coeffs,
  ) {
    for (var i = 0; i < trig.length; i++) {
      gains[i] += coeffs.dbAtTrig(trig, i);
    }
  }

  static void _addFilterGains(
    List<double> gains,
    _FreqTrig trig,
    _BiquadCoeffs coeffs,
  ) {
    for (var i = 0; i < trig.length; i++) {
      final magSq = coeffs.magSqAtTrig(trig, i);
      if (magSq <= 1e-12) {
        gains[i] += -60.0;
      } else {
        gains[i] += (10.0 * math.log(magSq) / math.ln10).clamp(-60.0, 40.0);
      }
    }
  }

  static void _addRawBiquadGains(
    List<double> gains,
    _FreqTrig trig,
    double b0,
    double b1,
    double b2,
    double a1,
    double a2,
  ) {
    for (var i = 0; i < trig.length; i++) {
      final cosW = trig.cosW[i];
      final sinW = trig.sinW[i];
      final cos2W = trig.cos2W[i];
      final sin2W = trig.sin2W[i];
      final numRe = b0 + b1 * cosW + b2 * cos2W;
      final numIm = -(b1 * sinW + b2 * sin2W);
      final denRe = 1.0 + a1 * cosW + a2 * cos2W;
      final denIm = -(a1 * sinW + a2 * sin2W);
      final denMagSq = denRe * denRe + denIm * denIm;
      if (denMagSq < 1e-12) continue;
      final magSq = (numRe * numRe + numIm * numIm) / denMagSq;
      if (magSq <= 1e-12) {
        gains[i] += -60.0;
      } else {
        gains[i] += (10.0 * math.log(magSq) / math.ln10).clamp(-30.0, 30.0);
      }
    }
  }

  /// 通用标准 Biquad (SOS) 传递函数增益计算 (b0, b1, b2, a1, a2)
  static double calcBiquadDb({
    required double f,
    required double b0,
    required double b1,
    required double b2,
    required double a1,
    required double a2,
    required int sampleRate,
  }) {
    if (f <= 0 || sampleRate <= 0) return 0.0;
    final w = 2.0 * math.pi * f / sampleRate;
    final cosW = math.cos(w);
    final cos2W = math.cos(2.0 * w);
    final sinW = math.sin(w);
    final sin2W = math.sin(2.0 * w);

    final numRe = b0 + b1 * cosW + b2 * cos2W;
    final numIm = -(b1 * sinW + b2 * sin2W);
    final denRe = 1.0 + a1 * cosW + a2 * cos2W;
    final denIm = -(a1 * sinW + a2 * sin2W);

    final denMagSq = denRe * denRe + denIm * denIm;
    if (denMagSq < 1e-12) return 0.0;
    final magSq = (numRe * numRe + numIm * numIm) / denMagSq;
    if (magSq <= 1e-12) return -60.0;
    return (10.0 * math.log(magSq) / math.ln10).clamp(-30.0, 30.0);
  }

  /// 解析并获取 VDC 耳机校正文件的 Biquad 级联系数
  static List<List<double>> _getVdcBiquads(String path, int sampleRate) {
    // APP2-03: 键含采样率；空结果也缓存。无 stat 接缝，以短 TTL
    // 界定外部改写后的陈旧窗口，避免每帧同步读盘。
    final key = '$path@$sampleRate';
    final at = _cachedVdcAt;
    if (_cachedVdcKey == key &&
        at != null &&
        DateTime.now().difference(at) < const Duration(seconds: 5)) {
      return _cachedVdcBiquads;
    }
    final list = <List<double>>[];
    try {
      final read = ResourceGate.readText(path);
      if (!read.ok || read.text == null) {
        _cachedVdcKey = key;
        _cachedVdcBiquads = list;
        _cachedVdcAt = DateTime.now();
        return list;
      }
      final lines = read.text!.split(RegExp(r'\r?\n'));
      String targetLine = '';
      for (final line in lines) {
        if (line.startsWith('SR_$sampleRate:')) {
          targetLine = line;
          break;
        }
      }
      if (targetLine.isEmpty) {
        targetLine = lines.firstWhere(
          (l) => l.startsWith('SR_'),
          orElse: () => '',
        );
      }
      if (targetLine.isNotEmpty) {
        final colonIdx = targetLine.indexOf(':');
        if (colonIdx != -1) {
          final coeffs = targetLine.substring(colonIdx + 1).split(',');
          for (var i = 0; i + 4 < coeffs.length; i += 5) {
            final b0 = double.tryParse(coeffs[i].trim()) ?? 0.0;
            final b1 = double.tryParse(coeffs[i + 1].trim()) ?? 0.0;
            final b2 = double.tryParse(coeffs[i + 2].trim()) ?? 0.0;
            final a1 = double.tryParse(coeffs[i + 3].trim()) ?? 0.0;
            final a2 = double.tryParse(coeffs[i + 4].trim()) ?? 0.0;
            list.add([b0, b1, b2, a1, a2]);
          }
        }
      }
      _cachedVdcKey = key;
      _cachedVdcBiquads = list;
      _cachedVdcAt = DateTime.now();
    } catch (e, st) {
      swallow(e, st);
    }
    return list;
  }

  /// 全链路端到端频响与延迟分析计算（纯内存计算）
  /// arbmag 节点的对数频轴 dB 插值；节点区间外保持端点常值。
  /// 与曲线卡片预览（log 轴折线）同一口径。
  static double _interpArbmagDb(
    List<({double freq, double gain})> nodes,
    double f,
  ) {
    if (f <= nodes.first.freq) return nodes.first.gain;
    if (f >= nodes.last.freq) return nodes.last.gain;
    final lf = math.log(f);
    for (var i = 1; i < nodes.length; i++) {
      if (f <= nodes[i].freq) {
        final lo = math.log(nodes[i - 1].freq);
        final hi = math.log(nodes[i].freq);
        final t = hi > lo ? (lf - lo) / (hi - lo) : 0.0;
        return nodes[i - 1].gain + (nodes[i].gain - nodes[i - 1].gain) * t;
      }
    }
    return nodes.last.gain;
  }

  static FullChainResponseResult compute({
    required AppModel model,
    required String
    channel, // 'all', 'FL', 'FR', 'C', 'LFE', 'SL', 'SR', 'BL', 'BR'
    int? vbBusIndex,
  }) {
    final freqs = getLogFrequencies();
    final gains = List<double>.filled(freqs.length, 0.0);
    final sampleRate = model.engineRate > 0 ? model.engineRate : 48000;
    final trig = _trigFor(sampleRate);

    // 1. Voicemeeter 总线路由判定
    // VB 总线掩码语义：合成模式为 VB（routeSelector）或附加
    // 端已选 Voicemeeter 时都生效——后者是计算器既有契约
    // （范式未切附加时掩码已先行，chain_spectrum_analyzer_test
    // 钉死）；总线下拉等 UI 显现仍只看 routeSelector。
    final isVbMode =
        model.modeCaps.routeSelector ||
        model.attachmentMode == AudioModes.attachVoicemeeterApi;
    bool isBypassed = false;
    if (isVbMode && vbBusIndex != null) {
      final busMask = model.vbBusMask;
      if ((busMask & (1 << vbBusIndex)) == 0) {
        isBypassed = true;
      }
    }

    final isLfe = channel == 'LFE';
    final isSurround =
        channel == 'SL' ||
        channel == 'SR' ||
        channel == 'BL' ||
        channel == 'BR';

    if (!isBypassed) {
      // 2. 核心滤波与前置阶段
      if (model.isStageEnabled('filter')) {
        final coeffs = _filterCoeffs(
          cutoff: model.filterFreq,
          type: model.filterType,
          q: model.filterQ,
          sampleRate: sampleRate,
        );
        if (coeffs != null) _addFilterGains(gains, trig, coeffs);
      }

      // 低架滤波 (Shelf)
      if (model.isStageEnabled('shelf') && model.shelfGain != 0) {
        final coeffs = _lowShelfCoeffs(
          cutoff: model.shelfFreq,
          gainDb: model.shelfGain,
          q: 0.707,
          sampleRate: sampleRate,
        );
        if (coeffs != null) _addBiquadGains(gains, trig, coeffs);
      }

      // 低音增强 (Bass Boost) - LFE 默认直通或按主声道
      if (model.isStageEnabled('bass') && model.bassGain != 0) {
        final coeffs = _peakingCoeffs(
          center: model.bassCutoff,
          gainDb: model.bassGain,
          q: 1.0,
          sampleRate: sampleRate,
        );
        if (coeffs != null) _addBiquadGains(gains, trig, coeffs);
      }

      // 参量均衡器 (EQ)
      if (model.isStageEnabled('eq')) {
        final eqFreqs = model.eqFrequencies;
        final eqGains = model.eqGains;
        final eqQs = model.eqQs;
        final n = math.min(
          eqFreqs.length,
          math.min(eqGains.length, eqQs.length),
        );
        for (var b = 0; b < n; b++) {
          final g = eqGains[b];
          if (g.abs() < 1e-6) continue;
          final coeffs = _peakingCoeffs(
            center: eqFreqs[b],
            gainDb: g,
            q: eqQs[b],
            sampleRate: sampleRate,
          );
          if (coeffs != null) _addBiquadGains(gains, trig, coeffs);
        }
      }

      // 动态均衡器 (Dynamic EQ 静态基底) - 引擎默认排除 LFE (0xF7)
      if (model.isStageEnabled('dyneq') && !isLfe) {
        if (model.dyneqLowOn && model.dyneqLowGain.abs() > 1e-6) {
          final coeffs = _peakingCoeffs(
            center: model.dyneqLowFreq,
            gainDb: model.dyneqLowGain,
            q: model.dyneqLowQ,
            sampleRate: sampleRate,
          );
          if (coeffs != null) _addBiquadGains(gains, trig, coeffs);
        }
        if (model.dyneqMidOn && model.dyneqMidGain.abs() > 1e-6) {
          final coeffs = _peakingCoeffs(
            center: model.dyneqMidFreq,
            gainDb: model.dyneqMidGain,
            q: model.dyneqMidQ,
            sampleRate: sampleRate,
          );
          if (coeffs != null) _addBiquadGains(gains, trig, coeffs);
        }
        if (model.dyneqHighOn && model.dyneqHighGain.abs() > 1e-6) {
          final coeffs = _peakingCoeffs(
            center: model.dyneqHighFreq,
            gainDb: model.dyneqHighGain,
            q: model.dyneqHighQ,
            sampleRate: sampleRate,
          );
          if (coeffs != null) _addBiquadGains(gains, trig, coeffs);
        }
      }

      // VDC 空间校正 (DDC) — 真实 Biquad 滤波器级联解析
      if (model.isStageEnabled('ddc') && model.ddcReady && !isLfe) {
        if (model.ddcPath != null && model.ddcPath!.isNotEmpty) {
          final biquads = _getVdcBiquads(model.ddcPath!, sampleRate);
          if (biquads.isNotEmpty) {
            for (final bq in biquads) {
              _addRawBiquadGains(
                gains,
                trig,
                bq[0],
                bq[1],
                bq[2],
                bq[3],
                bq[4],
              );
            }
          } else {
            // 默认耳机校准响应（中频抚平与高频延伸）
            for (var i = 0; i < freqs.length; i++) {
              final f = freqs[i];
              if (f > 2000 && f < 8000) {
                gains[i] -= 1.2 * math.sin((f - 2000) / 6000 * math.pi);
              } else if (f <= 200) {
                gains[i] += 0.8 * (1.0 - f / 200);
              }
            }
          }
        }
      }

      // 脉冲响应 (Convolver) — 卷积 IR 频谱真实叠加
      if (model.isStageEnabled('convolver') && model.convReady) {
        final mix = model.convMix.clamp(0.0, 1.0);
        if (model.convSpectrum.isNotEmpty && model.convSpectrum[0].isNotEmpty) {
          final spec = model.convSpectrum[0];
          for (var i = 0; i < freqs.length; i++) {
            final t = i / (freqs.length - 1);
            final idx = (t * (spec.length - 1))
                .clamp(0, spec.length - 1)
                .toInt();
            final specDb = spec[idx];
            gains[i] += (specDb * 0.5 * mix).clamp(-12.0, 12.0);
          }
        } else {
          // 典型卷积混响/箱体阻尼频响轮廓
          for (var i = 0; i < freqs.length; i++) {
            final f = freqs[i];
            if (f > 4000) {
              final att = (math.log(f / 4000) / math.ln10 * 3.0 * mix).clamp(
                0.0,
                9.0,
              );
              gains[i] -= att;
            } else if (f < 200) {
              gains[i] += 1.0 * mix;
            }
          }
        }
      }

      // 空间音效 (Spatial) — 基于 dsp_spatial.cpp 的平滑连续声学模型（LFE/离散声道对齐）
      if (model.isStageEnabled('spatial')) {
        _applySpatialDb(
          model: model,
          freqs: freqs,
          gains: gains,
          channel: channel,
          sampleRate: sampleRate,
        );
      }

      // Liveprog 动态脚本（立体声宿主 + 多声道母带宿主 MC，优先 C++ 实测探针缓存）
      if (model.isStageEnabled('liveprog')) {
        _applyLiveprogStageDb(
          model: model,
          multichannel: false,
          freqs: freqs,
          gains: gains,
          channel: channel,
          sampleRate: sampleRate,
        );
      }
      if (model.lpMcEnabled && model.effectiveChannelCount > 2) {
        _applyLiveprogStageDb(
          model: model,
          multichannel: true,
          freqs: freqs,
          gains: gains,
          channel: channel,
          sampleRate: sampleRate,
        );
      }

      // 响度均衡 (Loudness ISO 226 轮廓模拟)
      if (model.isStageEnabled('loudness')) {
        for (var i = 0; i < freqs.length; i++) {
          final f = freqs[i];
          if (f < 300) {
            final t = (300.0 - f) / 280.0;
            gains[i] += 4.5 * t * t;
          } else if (f > 8000) {
            final t = (f - 8000.0) / 12000.0;
            gains[i] += 2.0 * t;
          }
        }
      }

      // 双耳交叉互馈 (Crossfeed - 左右声道有明显声学差异)
      if (model.isStageEnabled('crossfeed') && !isLfe && !isSurround) {
        for (var i = 0; i < freqs.length; i++) {
          final f = freqs[i];
          if (channel == 'FL' || channel == 'FR') {
            if (f > 1000) {
              final att = (math.log(f / 1000) / math.ln10 * 1.2).clamp(
                0.0,
                2.5,
              );
              gains[i] -= att;
            }
          } else {
            if (f < 500) {
              gains[i] += 0.4;
            }
          }
        }
      }

      // 任意幅度均衡 (arbmag) - 纯线性分块 FFT 卷积：节点在对数频轴上
      // 折线插值 dB，与曲线卡片预览同一插值口径（EqualizerAPO GraphicEQ）。
      // [遗漏补齐 2026-11-29 审计] 此前最终频响完全不含本效果器。
      if (model.isStageEnabled('arbmag') &&
          model.arbmagOn &&
          model.arbmagReady) {
        final nodes = parseArbmagNodes(model.arbmagString)
            .where((n) => n.freq > 0)
            .toList(growable: false);
        if (nodes.length >= 2) {
          for (var i = 0; i < freqs.length; i++) {
            gains[i] += _interpArbmagDb(nodes, freqs[i]);
          }
        }
      }

      // 电子管与激励器 (Tube & Exciter) - 引擎默认排除 LFE
      if ((model.isStageEnabled('tube') || model.isStageEnabled('exciter')) &&
          !isLfe) {
        for (var i = 0; i < freqs.length; i++) {
          if (freqs[i] > 3000) {
            final t = ((freqs[i] - 3000) / 17000).clamp(0.0, 1.0);
            gains[i] += (model.isStageEnabled('exciter') ? 1.0 : 0.4) * t;
          }
        }
      }

      // 后级增益
      final baseGain = model.postGain;
      for (var i = 0; i < freqs.length; i++) {
        gains[i] += baseGain;
      }
    }

    // 3. 延迟拆分统一走 AppModel 口径（R-05）：总延迟与插件部分都由
    //    state 单点计算，分析器不再自行遍历槽位换算，避免两套数值。
    // [用户裁定 2026-11-29] PDC 显示改为端到端口径（pathLatencyMs +
    // fullChainLatencyMs），与顶栏/主页同源同值——旧口径只含处理链，
    // 与顶栏差出一段路径延迟，用户实测"两处 PDC 对不上"。
    final totalLat = model.latencyMs;
    final pluginLat = model.pluginChainLatencyMs;
    final coreLat = model.coreChainLatencyMs;

    // 增益极值统计（APP2-06/07）：非有限值归零，极值以真实曲线为准。
    var minG = double.infinity;
    var maxG = double.negativeInfinity;
    for (var i = 0; i < gains.length; i++) {
      if (!gains[i].isFinite) gains[i] = 0.0;
      if (gains[i] < minG) minG = gains[i];
      if (gains[i] > maxG) maxG = gains[i];
    }
    if (!minG.isFinite) {
      minG = 0.0;
      maxG = 0.0;
    }

    return FullChainResponseResult(
      frequencies: freqs,
      gainsDb: gains,
      totalLatencyMs: totalLat,
      coreLatencyMs: coreLat,
      pluginLatencyMs: pluginLat,
      isBusBypassed: isBypassed,
      minGain: minG,
      maxGain: maxG,
    );
  }
}

/// 处理链频响测量组件 (EqualizerAPO 风格)
class ChainSpectrumAnalyzer extends StatefulWidget {
  final AppModel model;
  const ChainSpectrumAnalyzer({super.key, required this.model});

  @override
  State<ChainSpectrumAnalyzer> createState() => _ChainSpectrumAnalyzerState();
}

class _ChainSpectrumAnalyzerState extends State<ChainSpectrumAnalyzer> {
  String _selectedChannel =
      'FL'; // 'all', 'FL', 'FR', 'C', 'LFE', 'SL', 'SR', 'BL', 'BR'
  int _selectedVbBus = 0; // Voicemeeter 总线索引 (0 = A1)
  bool _isSmoothCurve = true; // 曲线平滑 vs 折线
  // APP2-02: 探针坐标走 notifier，悬停只重绘 painter 不重算频响。
  final ValueNotifier<Offset?> _hoverPos = ValueNotifier(null);

  /// 获取当前设置中支持的声道代码列表（布局唯一源见 core/channel_layout.dart）
  List<String> _getAvailableChannels() => [
    for (final c in channelLayoutFor(widget.model.effectiveChannelCount,
        layout: widget.model.channelsLayout))
      c.code,
  ];

  double _measureMonoText(BuildContext context, String text, TextStyle style) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    return tp.width;
  }

  @override
  void dispose() {
    _hoverPos.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);
    final availableChannels = _getAvailableChannels();
    // 声道越界自愈
    if (_selectedChannel != 'all' &&
        !availableChannels.contains(_selectedChannel)) {
      _selectedChannel = availableChannels.first;
    }

    final isVb = widget.model.modeCaps.routeSelector;

    // Voicemeeter 总线列表（仅在 isVb 模式下计算）
    final enabledVbBuses = <({int index, String name})>[];
    if (isVb) {
      final edition = (widget.model.vbInfo['edition'] as num?)?.toInt() ?? 0;
      final allVbNames = vbBusNames(edition);
      for (var i = 0; i < allVbNames.length; i++) {
        if ((widget.model.vbBusMask & (1 << i)) != 0 || i == 0) {
          enabledVbBuses.add((index: i, name: allVbNames[i]));
        }
      }
    }

    // APP2-05: 总线集收缩时自愈，避免 DropdownButton value 不在 items。
    if (enabledVbBuses.isNotEmpty &&
        !enabledVbBuses.any((b) => b.index == _selectedVbBus)) {
      _selectedVbBus = enabledVbBuses.first.index;
    }

    // 获取当前计算结果
    widget.model.ensureLiveprogResponse(_selectedChannel);
    final res = FullChainTransferCalculator.compute(
      model: widget.model,
      channel: _selectedChannel,
      vbBusIndex: isVb ? _selectedVbBus : null,
    );

    // 频响极值胶囊（桌面在标题行右侧；窄屏下沉到第二行，避免与标题争宽）
    final rangeChip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: p.panelRaised,
        borderRadius: BorderRadius.circular(AuraRadius.xs),
        border: Border.all(color: p.hairline),
      ),
      child: Text(
        '${l.shellSpectrumRange} ${res.minGain >= 0 ? "+" : ""}${res.minGain.toStringAsFixed(1)} ~ ${res.maxGain >= 0 ? "+" : ""}${res.maxGain.toStringAsFixed(1)} dB',
        style: monoOf(p, size: 10, color: p.textDim),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
    final compact = context.isCompactWidth;

    return Container(
      margin: const EdgeInsets.only(bottom: AuraSpace.md),
      padding: const EdgeInsets.all(AuraSpace.md),
      decoration: BoxDecoration(
        color: p.panel,
        borderRadius: BorderRadius.circular(AuraRadius.lg),
        border: Border.all(color: p.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 顶部标题与控制工具条（2026-11-23 user 裁定）：标题
          // 改「最终频响」并走 l10n；左组 Expanded 占满，两个
          // 工具按钮按构造贴卡片右缘（旧 Flexible+Spacer 拼法
          // 在宽屏下按钮视觉漂移）。
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Container(
                      width: 3.5,
                      height: 14,
                      decoration: BoxDecoration(
                        color: p.accent,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        l.chainFinalResponseTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: p.text,
                        ),
                      ),
                    ),
                    const SizedBox(width: AuraSpace.sm),
                    // 频响极值胶囊（窄屏下沉，见下方 compact 分支）
                    if (!compact) rangeChip,
                  ],
                ),
              ),

              // 曲线/折线模式切换按钮
              IconButton(
                tooltip: _isSmoothCurve
                    ? l.shellSpectrumToPolyline
                    : l.shellSpectrumToSmooth,
                icon: Icon(
                  _isSmoothCurve
                      ? Icons.show_chart_rounded
                      : Icons.timeline_rounded,
                  size: 18,
                  color: p.accent,
                ),
                onPressed: () =>
                    setState(() => _isSmoothCurve = !_isSmoothCurve),
                visualDensity: VisualDensity.compact,
              ),

              // 重新测定刷新按钮（统一走 model.refreshAllComponentLatencies()，确保与右上角 PDC 数值完全一致）
              IconButton(
                tooltip: l.chainFreqRefreshTooltip,
                icon: Icon(Icons.refresh_rounded, size: 18, color: p.accent),
                onPressed: () async {
                  await Future.wait([
                    widget.model.refreshAllComponentLatencies(),
                    widget.model.refreshLiveprogResponseNow(_selectedChannel),
                  ]);
                  if (context.mounted) {
                    setState(() {});
                    // 全面复审 S2（UI-15）：通知按成分分级——含估算
                    // 成分时明示，不再一律宣称「测定完成」。
                    final m = widget.model;
                    final hasEstimate =
                        kFullChainStageIds.any(
                          (id) =>
                              m.isStageEnabled(id) &&
                              m.componentLatency(id).estimated,
                        ) ||
                        (m.limiterOn &&
                            m.componentLatency('limiter').estimated);
                    widget.model.postNotice(
                      (hasEstimate
                          ? l.chainLatencyMeasuredPartialMsg
                          : l.chainLatencyMeasuredMsg)(
                        LatencyPresenter.number(
                          widget.model.fullChainLatencyMs,
                        ),
                      ),
                    );
                  }
                },
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),

          const SizedBox(height: AuraSpace.sm),

          // 声道/总线下拉行（左）；延迟 chip 同行贴右缘（窄屏下沉仍右对齐）
          // [用户裁定 2026-11-29] 旧布局 chip 在 Wrap 里紧贴声道下拉，
          // 独占一行又偏离标题区，最终取「同行两端」排布。
          LayoutBuilder(
            builder: (context, constraints) {
              // 声道下拉框（宽窄屏一致，风格与 VB 总线下拉协调）
              final channelDropdown = Tooltip(
                message: l.channelSelection,
                child: Container(
                  // APP-30（2026-12-21）+ RV22-APP-37：触屏命中高——
                  // 容器最小高度之外，下拉按钮本体也撑到同一高度，
                  // 否则上下留白区点按无反应（假 44）。
                  constraints: BoxConstraints(
                    minHeight: context.touchTargetAtLeast(24),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: p.panelRaised,
                    borderRadius: BorderRadius.circular(AuraRadius.sm),
                    border: Border.all(color: p.hairline),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.surround_sound_rounded,
                        size: 14,
                        color: p.accent,
                      ),
                      const SizedBox(width: 6),
                      DropdownButtonHideUnderline(
                        child: SizedBox(
                          height: context.touchTargetAtLeast(24),
                          child: DropdownButton<String>(
                          value: _selectedChannel,
                          dropdownColor: p.panelRaised,
                          isDense: true,
                          style: monoOf(
                            p,
                            size: 11,
                            color: p.accent,
                          ).copyWith(fontWeight: FontWeight.w600),
                          items: [
                            DropdownMenuItem<String>(
                              value: 'all',
                              child: Text(l.shellChannelAll),
                            ),
                            for (final ch in availableChannels)
                              DropdownMenuItem<String>(
                                value: ch,
                                child: Text(ch),
                              ),
                          ],
                            onChanged: (val) {
                              if (val != null) {
                                setState(() {
                                  _selectedChannel = val;
                                });
                              }
                            },
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );

              // Voicemeeter 专属总线下拉菜单（严格仅在 isVbMode 下显现）
              final vbBusDropdown = Tooltip(
                message: l.shellVbBus,
                child: Container(
                constraints: BoxConstraints(
                  minHeight: context.touchTargetAtLeast(24),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: p.panelRaised,
                  borderRadius: BorderRadius.circular(AuraRadius.sm),
                  border: Border.all(color: p.hairline),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.alt_route_rounded, size: 14, color: p.accent),
                    const SizedBox(width: 6),
                    DropdownButtonHideUnderline(
                      child: SizedBox(
                        height: context.touchTargetAtLeast(24),
                        child: DropdownButton<int>(
                        value: _selectedVbBus,
                        dropdownColor: p.panelRaised,
                        isDense: true,
                        style: monoOf(
                          p,
                          size: 11,
                          color: p.text,
                        ).copyWith(fontWeight: FontWeight.w600),
                        items: enabledVbBuses.map((b) {
                          final isMaster = b.index == 0;
                          return DropdownMenuItem<int>(
                            value: b.index,
                            child: Text(
                              '${b.name}${isMaster ? " (Master)" : ""}',
                            ),
                          );
                        }).toList(),
                          onChanged: (val) {
                            if (val != null) {
                              setState(() {
                                _selectedVbBus = val;
                              });
                            }
                          },
                        ),
                      ),
                    ),
                  ],
                ),
                ),
              );

              // 延迟提示（端到端口径与顶栏同值）
              final latencyChip = Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: p.bg.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(AuraRadius.xs),
                  border: Border.all(color: p.hairline.withValues(alpha: 0.6)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.schedule_rounded, size: 13, color: p.accent),
                    const SizedBox(width: 4),
                    Text(
                      l.shellPdcLatency(res.totalLatencyMs.toStringAsFixed(1)),
                      style: monoOf(
                        p,
                        size: 11,
                        color: p.accent,
                      ).copyWith(fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              );

              // 宽屏：声道下拉 + VB 总线下拉 + 延迟 chip 同一行，延迟贴右。
              // 窄屏：下拉保持自然宽度（不撑满整行），延迟 chip 下沉靠右、
              // 紧邻下方频谱图。
              if (!compact) {
                return Row(
                  key: const ValueKey('chainSpectrumControlsRow'),
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    channelDropdown,
                    if (isVb) ...[
                      const SizedBox(width: AuraSpace.sm),
                      vbBusDropdown,
                    ],
                    const Spacer(),
                    const SizedBox(width: AuraSpace.sm),
                    latencyChip,
                  ],
                );
              }
              // A-02：窄屏能一行就一行——声道/VB 总线下拉与右对齐延迟
              // chip 同排；估算宽度确实放不下时才退回上下两行。
              final monoStyle = monoOf(p, size: 11)
                  .copyWith(fontWeight: FontWeight.w600);
              var channelMax = _measureMonoText(
                  context, l.shellChannelAll, monoStyle);
              for (final ch in availableChannels) {
                final w = _measureMonoText(context, ch, monoStyle);
                if (w > channelMax) channelMax = w;
              }
              var totalEstimate = channelMax + 100;
              if (isVb) {
                var vbMax = 0.0;
                for (final b in enabledVbBuses) {
                  final label = '${b.name}${b.index == 0 ? " (Master)" : ""}';
                  final w = _measureMonoText(context, label, monoStyle);
                  if (w > vbMax) vbMax = w;
                }
                totalEstimate += AuraSpace.sm + vbMax + 100;
              }
              final latencyText =
                  l.shellPdcLatency(res.totalLatencyMs.toStringAsFixed(1));
              totalEstimate += AuraSpace.sm +
                  _measureMonoText(context, latencyText, monoStyle) +
                  44;
              if (totalEstimate <= constraints.maxWidth) {
                return Row(
                  key: const ValueKey('chainSpectrumControlsRow'),
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    channelDropdown,
                    if (isVb) ...[
                      const SizedBox(width: AuraSpace.sm),
                      vbBusDropdown,
                    ],
                    const Spacer(),
                    const SizedBox(width: AuraSpace.sm),
                    latencyChip,
                  ],
                );
              }
              return Column(
                key: const ValueKey('chainSpectrumControlsRow'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: AuraSpace.sm,
                    runSpacing: AuraSpace.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      channelDropdown,
                      if (isVb) vbBusDropdown,
                    ],
                  ),
                  const SizedBox(height: AuraSpace.xs),
                  Align(
                    alignment: Alignment.centerRight,
                    child: latencyChip,
                  ),
                ],
              );
            },
          ),

          const SizedBox(height: AuraSpace.sm),

          // 主图表画布容器
          LayoutBuilder(
            builder: (context, constraints) {
              final w = constraints.maxWidth;
              const h = 210.0;
              return ClipRRect(
                borderRadius: BorderRadius.circular(AuraRadius.md),
                child: MouseRegion(
                  onHover: (event) => _hoverPos.value = event.localPosition,
                  onExit: (_) => _hoverPos.value = null,
                  // UX-SHELL-33：触屏点按/拖动同样出探针读数，抬手保留。
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (d) => _hoverPos.value = d.localPosition,
                    onPanUpdate: (d) => _hoverPos.value = d.localPosition,
                    child: Container(
                    width: w,
                    height: h,
                    decoration: BoxDecoration(
                      color: p.bg,
                      borderRadius: BorderRadius.circular(AuraRadius.md),
                      border: Border.all(color: p.hairline),
                    ),
                    child: ValueListenableBuilder<Offset?>(
                      valueListenable: _hoverPos,
                      builder: (context, hover, _) => CustomPaint(
                        size: Size(w, h),
                        painter: _SpectrumGraphPainter(
                          result: res,
                          palette: p,
                          isSmooth: _isSmoothCurve,
                          hoverPos: hover,
                        ),
                      ),
                    ),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

/// EqualizerAPO 风格对数频响曲线绘制器
class _SpectrumGraphPainter extends CustomPainter {
  final FullChainResponseResult result;
  final AuraPalette palette;
  final bool isSmooth;
  final Offset? hoverPos;

  static const List<double> kFreqGrid = [
    20,
    50,
    100,
    200,
    500,
    1000,
    2000,
    5000,
    10000,
    20000,
  ];
  static const List<double> kDbGrid = [-30, -20, -10, 0, 10, 20];

  const _SpectrumGraphPainter({
    required this.result,
    required this.palette,
    required this.isSmooth,
    this.hoverPos,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const padLeft = 36.0;
    const padRight = 12.0;
    const padTop = 14.0;
    const padBottom = 22.0;

    final plotWidth = size.width - padLeft - padRight;
    final plotHeight = size.height - padTop - padBottom;
    if (plotWidth <= 0 || plotHeight <= 0) return;

    final logMin = math.log(FullChainTransferCalculator.kMinFreq);
    final logMax = math.log(FullChainTransferCalculator.kMaxFreq);

    double freqToX(double f) {
      final lf = math.log(
        f.clamp(
          FullChainTransferCalculator.kMinFreq,
          FullChainTransferCalculator.kMaxFreq,
        ),
      );
      final t = (lf - logMin) / (logMax - logMin);
      return padLeft + t * plotWidth;
    }

    double dbToY(double db) {
      final clamped = db.clamp(-35.0, 25.0);
      final t = (clamped - (-35.0)) / (25.0 - (-35.0));
      return padTop + (1.0 - t) * plotHeight;
    }

    double xToFreq(double x) {
      final t = ((x - padLeft) / plotWidth).clamp(0.0, 1.0);
      return math.exp(logMin + t * (logMax - logMin));
    }


    // 1. 绘制网格与刻度
    final gridPaint = Paint()
      ..color = palette.hairline.withValues(alpha: 0.35)
      ..strokeWidth = 1.0;

    final zeroLinePaint = Paint()
      ..color = palette.accent.withValues(alpha: 0.45)
      ..strokeWidth = 1.2;

    final textStyle = TextStyle(
      color: palette.textDim.withValues(alpha: 0.6),
      fontSize: 9.5,
      fontFamily: 'monospace',
    );

    // Y 轴 dB 刻度线
    for (final db in kDbGrid) {
      final y = dbToY(db);
      if (db == 0.0) {
        // 0 dB 基准线：明显的高亮发光线
        canvas.drawLine(
          Offset(padLeft, y),
          Offset(padLeft + plotWidth, y),
          zeroLinePaint,
        );
      } else {
        canvas.drawLine(
          Offset(padLeft, y),
          Offset(padLeft + plotWidth, y),
          gridPaint,
        );
      }

      final textSpan = TextSpan(
        text: '${db > 0 ? "+" : ""}${db.toInt()}',
        style: textStyle,
      );
      final tp = TextPainter(text: textSpan, textDirection: TextDirection.ltr);
      tp.layout();
      tp.paint(canvas, Offset(padLeft - tp.width - 4, y - tp.height / 2));
    }

    // X 轴对数频率刻度线
    for (final f in kFreqGrid) {
      final x = freqToX(f);
      canvas.drawLine(
        Offset(x, padTop),
        Offset(x, padTop + plotHeight),
        gridPaint,
      );

      final label = f >= 1000 ? '${(f / 1000).toInt()}k' : '${f.toInt()}';
      final textSpan = TextSpan(text: label, style: textStyle);
      final tp = TextPainter(text: textSpan, textDirection: TextDirection.ltr);
      tp.layout();
      tp.paint(canvas, Offset(x - tp.width / 2, padTop + plotHeight + 4));
    }

    // 2. 绘制频响曲线 / 折线
    if (result.frequencies.isNotEmpty && result.gainsDb.isNotEmpty) {
      final path = Path();
      final fillPath = Path();

      final points = <Offset>[];
      for (var i = 0; i < result.frequencies.length; i++) {
        final x = freqToX(result.frequencies[i]);
        final y = dbToY(result.gainsDb[i]);
        points.add(Offset(x, y));
      }

      final zeroY = dbToY(0.0);

      if (isSmooth && points.length > 2) {
        // === 平滑连续曲线模式 ===
        path.moveTo(points[0].dx, points[0].dy);
        fillPath.moveTo(points[0].dx, zeroY);
        fillPath.lineTo(points[0].dx, points[0].dy);

        for (var i = 0; i < points.length - 1; i++) {
          final p0 = points[i];
          final p1 = points[i + 1];
          final mx = (p0.dx + p1.dx) / 2.0;
          path.cubicTo(mx, p0.dy, mx, p1.dy, p1.dx, p1.dy);
          fillPath.cubicTo(mx, p0.dy, mx, p1.dy, p1.dx, p1.dy);
        }

        fillPath.lineTo(points.last.dx, zeroY);
        fillPath.close();

        final fillPaint = Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              palette.accent.withValues(alpha: 0.22),
              palette.accent.withValues(alpha: 0.02),
            ],
          ).createShader(Rect.fromLTWH(padLeft, padTop, plotWidth, plotHeight))
          ..style = PaintingStyle.fill;

        canvas.drawPath(fillPath, fillPaint);

        final glowPaint = Paint()
          ..color = palette.accent.withValues(alpha: 0.35)
          ..strokeWidth = 3.6
          ..style = PaintingStyle.stroke;
        canvas.drawPath(path, glowPaint);

        final linePaint = Paint()
          ..color = palette.accent
          ..strokeWidth = 2.0
          ..style = PaintingStyle.stroke;
        canvas.drawPath(path, linePaint);
      } else {
        // === 几何折线模式：抽取 32 点关键采样与节点圆环 ===
        final polyPoints = <Offset>[];
        const step = 8; // 256 / 8 = 32 个节点
        for (var i = 0; i < points.length; i += step) {
          polyPoints.add(points[i]);
        }
        if (polyPoints.last != points.last) {
          polyPoints.add(points.last);
        }

        path.moveTo(polyPoints[0].dx, polyPoints[0].dy);
        fillPath.moveTo(polyPoints[0].dx, zeroY);
        fillPath.lineTo(polyPoints[0].dx, polyPoints[0].dy);

        for (var i = 1; i < polyPoints.length; i++) {
          path.lineTo(polyPoints[i].dx, polyPoints[i].dy);
          fillPath.lineTo(polyPoints[i].dx, polyPoints[i].dy);
        }

        fillPath.lineTo(polyPoints.last.dx, zeroY);
        fillPath.close();

        final fillPaint = Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              palette.accent.withValues(alpha: 0.18),
              palette.accent.withValues(alpha: 0.02),
            ],
          ).createShader(Rect.fromLTWH(padLeft, padTop, plotWidth, plotHeight))
          ..style = PaintingStyle.fill;
        canvas.drawPath(fillPath, fillPaint);

        final linePaint = Paint()
          ..color = palette.accent
          ..strokeWidth = 1.8
          ..style = PaintingStyle.stroke;
        canvas.drawPath(path, linePaint);

        // 绘制折线转折节点小圆点
        final nodeBg = Paint()
          ..color = palette.bg
          ..style = PaintingStyle.fill;
        final nodeStroke = Paint()
          ..color = palette.accent
          ..strokeWidth = 1.2
          ..style = PaintingStyle.stroke;

        for (final pt in polyPoints) {
          canvas.drawCircle(pt, 2.8, nodeBg);
          canvas.drawCircle(pt, 2.8, nodeStroke);
        }
      }
    }

    // 3. 绘制十字准星交互探针与悬浮 Tooltip
    if (hoverPos != null) {
      final hx = hoverPos!.dx.clamp(padLeft, padLeft + plotWidth);
      final hy = hoverPos!.dy.clamp(padTop, padTop + plotHeight);

      final hoverFreq = xToFreq(hx);
      // APP2-06: 探针读曲线值（对数频率插值），不是光标纵坐标。
      var hoverDb = 0.0;
      final freqs = result.frequencies;
      final gains = result.gainsDb;
      if (freqs.isNotEmpty && gains.isNotEmpty) {
        final n = math.min(freqs.length, gains.length);
        if (hoverFreq <= freqs.first) {
          hoverDb = gains.first;
        } else if (hoverFreq >= freqs[n - 1]) {
          hoverDb = gains[n - 1];
        } else {
          var lo = 0;
          var hi = n - 1;
          while (hi - lo > 1) {
            final mid = (lo + hi) ~/ 2;
            if (freqs[mid] <= hoverFreq) {
              lo = mid;
            } else {
              hi = mid;
            }
          }
          final t = (math.log(hoverFreq) - math.log(freqs[lo])) /
              (math.log(freqs[hi]) - math.log(freqs[lo]));
          hoverDb = gains[lo] + (gains[hi] - gains[lo]) * t;
        }
      }
      final curveY = dbToY(hoverDb);

      final crosshairPaint = Paint()
        ..color = palette.textDim.withValues(alpha: 0.5)
        ..strokeWidth = 1.0;

      canvas.drawLine(
        Offset(hx, padTop),
        Offset(hx, padTop + plotHeight),
        crosshairPaint,
      );
      canvas.drawLine(
        Offset(padLeft, curveY),
        Offset(padLeft + plotWidth, curveY),
        crosshairPaint,
      );

      final pointPaint = Paint()
        ..color = palette.accent
        ..style = PaintingStyle.fill;
      canvas.drawCircle(Offset(hx, curveY), 3.5, pointPaint);

      final fStr = hoverFreq >= 1000
          ? '${(hoverFreq / 1000).toStringAsFixed(2)} kHz'
          : '${hoverFreq.toStringAsFixed(0)} Hz';
      final dbStr =
          '${hoverDb >= 0 ? "+" : ""}${hoverDb.toStringAsFixed(1)} dB';
      final tooltipText = '$fStr  ·  $dbStr';

      final tipSpan = TextSpan(
        text: tooltipText,
        style: TextStyle(
          color: palette.text,
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          fontFamily: 'monospace',
        ),
      );
      final tp = TextPainter(text: tipSpan, textDirection: TextDirection.ltr);
      tp.layout();

      const tipPadding = 6.0;
      final tipW = tp.width + tipPadding * 2;
      final tipH = tp.height + tipPadding * 2;

      var tipX = hx + 10.0;
      if (tipX + tipW > size.width - 8) {
        tipX = hx - tipW - 10.0;
      }
      var tipY = hy - tipH - 8.0;
      if (tipY < padTop) {
        tipY = hy + 8.0;
      }

      final tipRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(tipX, tipY, tipW, tipH),
        const Radius.circular(4.0),
      );

      final tipBgPaint = Paint()
        ..color = palette.panelRaised.withValues(alpha: 0.95)
        ..style = PaintingStyle.fill;
      final tipBorderPaint = Paint()
        ..color = palette.accent.withValues(alpha: 0.7)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0;

      canvas.drawRRect(tipRect, tipBgPaint);
      canvas.drawRRect(tipRect, tipBorderPaint);
      tp.paint(canvas, Offset(tipX + tipPadding, tipY + tipPadding));
    }
  }

  @override
  bool shouldRepaint(covariant _SpectrumGraphPainter oldDelegate) {
    return oldDelegate.result != result ||
        oldDelegate.palette != palette ||
        oldDelegate.isSmooth != isSmooth ||
        oldDelegate.hoverPos != hoverPos;
  }
}
