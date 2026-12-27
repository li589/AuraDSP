// wasapi_pump_stats.dart — WASAPI 泵卡顿诊断统计器（批 I，2026-12-24）。
//
// 口径（owner 2026-12-16 裁定）：只埋点测量，不修复；测量结果出来后定方案。
// 记录：
//   - 泵轮询间隔分布（pumpIntervalMs）：isolate 调度迟到（stalls = 超过阈值）；
//   - 写入间隔分布（writeGapMs）：两次成功 write 的间隔，超过缓冲时长即
//     starved（设备缓冲必然被抽干）；
//   - 欠载（underruns）：有音源且已开始写入后，轮询时设备缓冲 padding==0；
//   - 缓冲水位（bufferLevel）：padding 帧数/占缓冲比例的 min/avg/max 与直方图。
//
// 纯 Dart、无 Flutter 依赖，便于单测；时间由调用方传入微秒（Stopwatch）。
// 环形窗口只保留最近 [window] 个样本算分位数，内存有界。
import 'dart:collection';

class WasapiPumpStats {
  WasapiPumpStats({
    this.stallThresholdMs = 15.0,
    this.window = 4096,
  });

  /// 泵轮询间隔超过该值（ms）计一次 stalls（本地泵标称 5ms）。
  final double stallThresholdMs;

  /// 分位数环形窗口大小（最近 N 个样本）。
  final int window;

  int polls = 0;
  int writes = 0;
  int framesWritten = 0;
  int underruns = 0;
  int starved = 0;
  int stalls = 0;

  int _pumpSamples = 0;
  int _gapSamples = 0;
  int? _lastPollUs;
  int? _lastWriteUs;
  int _bufferFrames = 0;
  double _bufferMs = 40.0;

  bool _hasPadding = false;
  int _paddingMin = 0;
  int _paddingMax = 0;
  double _paddingSum = 0;
  bool _hasAvail = false;
  int _availMin = 0;
  int _availMax = 0;
  double _availSum = 0;

  final ListQueue<int> _pumpRing = ListQueue<int>();
  final ListQueue<int> _gapRing = ListQueue<int>();
  final List<int> _pumpHist = List<int>.filled(8, 0);
  final List<int> _gapHist = List<int>.filled(8, 0);
  final List<int> _levelHist = List<int>.filled(5, 0);

  static const List<String> _bucketLabels = [
    '0-5',
    '5-10',
    '10-20',
    '20-40',
    '40-80',
    '80-160',
    '160-320',
    '320+',
  ];

  static const List<String> _levelLabels = [
    '0',
    '0-25%',
    '25-50%',
    '50-75%',
    '75-100%',
  ];

  static double _r(double v) => (v * 1000).round() / 1000.0;

  static int _bucketOfMs(double ms) {
    if (ms < 5) return 0;
    if (ms < 10) return 1;
    if (ms < 20) return 2;
    if (ms < 40) return 3;
    if (ms < 80) return 4;
    if (ms < 160) return 5;
    if (ms < 320) return 6;
    return 7;
  }

  void _addInterval(ListQueue<int> ring, List<int> hist, int us) {
    if (ring.length >= window) ring.removeFirst();
    ring.addLast(us);
    hist[_bucketOfMs(us / 1000.0)]++;
  }

  /// 每次泵轮询（读取 padding 之后）调用。
  void onPoll({
    required int nowUs,
    required int padding,
    required int bufferFrames,
    required bool hasSource,
  }) {
    polls++;
    if (_lastPollUs != null) {
      final d = nowUs - _lastPollUs!;
      if (d >= 0) {
        _pumpSamples++;
        _addInterval(_pumpRing, _pumpHist, d);
        if (d / 1000.0 > stallThresholdMs) stalls++;
      }
    }
    _lastPollUs = nowUs;

    if (bufferFrames > 0) {
      _bufferFrames = bufferFrames;
      final p = padding.clamp(0, bufferFrames);
      if (!_hasPadding) {
        _hasPadding = true;
        _paddingMin = p;
        _paddingMax = p;
      } else {
        if (p < _paddingMin) _paddingMin = p;
        if (p > _paddingMax) _paddingMax = p;
      }
      _paddingSum += p;
      final avail = bufferFrames - p;
      if (!_hasAvail) {
        _hasAvail = true;
        _availMin = avail;
        _availMax = avail;
      } else {
        if (avail < _availMin) _availMin = avail;
        if (avail > _availMax) _availMax = avail;
      }
      _availSum += avail;
      final ratio = p / bufferFrames;
      final bucket = ratio <= 0
          ? 0
          : ratio <= 0.25
              ? 1
              : ratio <= 0.5
                  ? 2
                  : ratio <= 0.75
                      ? 3
                      : 4;
      _levelHist[bucket]++;
    }

    if (hasSource && writes > 0 && padding <= 0) underruns++;
  }

  /// 每次成功 write 之后调用。
  void onWrite({
    required int nowUs,
    required int frames,
    required int bufferFrames,
    required int sampleRate,
  }) {
    writes++;
    framesWritten += frames;
    if (bufferFrames > 0 && sampleRate > 0) {
      _bufferMs = bufferFrames * 1000.0 / sampleRate;
    }
    if (_lastWriteUs != null) {
      final d = nowUs - _lastWriteUs!;
      if (d >= 0) {
        _gapSamples++;
        _addInterval(_gapRing, _gapHist, d);
        if (d / 1000.0 > _bufferMs) starved++;
      }
    }
    _lastWriteUs = nowUs;
  }

  void reset() {
    polls = 0;
    writes = 0;
    framesWritten = 0;
    underruns = 0;
    starved = 0;
    stalls = 0;
    _pumpSamples = 0;
    _gapSamples = 0;
    _lastPollUs = null;
    _lastWriteUs = null;
    _bufferFrames = 0;
    _bufferMs = 40.0;
    _hasPadding = false;
    _paddingMin = 0;
    _paddingMax = 0;
    _paddingSum = 0;
    _hasAvail = false;
    _availMin = 0;
    _availMax = 0;
    _availSum = 0;
    _pumpRing.clear();
    _gapRing.clear();
    _pumpHist.fillRange(0, _pumpHist.length, 0);
    _gapHist.fillRange(0, _gapHist.length, 0);
    _levelHist.fillRange(0, _levelHist.length, 0);
  }

  Map<String, Object?> _dist(
      ListQueue<int> ring, List<int> hist, int total) {
    final buckets = <String, int>{
      for (var i = 0; i < _bucketLabels.length; i++)
        _bucketLabels[i]: hist[i],
    };
    if (ring.isEmpty) {
      return {
        'n': total,
        'window': 0,
        'meanMs': null,
        'p50Ms': null,
        'p95Ms': null,
        'p99Ms': null,
        'maxMs': null,
        'bucketsMs': buckets,
      };
    }
    final sorted = ring.toList()..sort();
    final n = sorted.length;
    double pct(double q) {
      final k = (q * n).ceil().clamp(1, n);
      return sorted[k - 1] / 1000.0;
    }

    var sum = 0;
    for (final v in sorted) {
      sum += v;
    }
    return {
      'n': total,
      'window': n,
      'meanMs': _r(sum / n / 1000.0),
      'p50Ms': _r(pct(0.50)),
      'p95Ms': _r(pct(0.95)),
      'p99Ms': _r(pct(0.99)),
      'maxMs': _r(sorted.last / 1000.0),
      'bucketsMs': buckets,
    };
  }

  Map<String, Object?> snapshot() {
    final padAvg = _hasPadding && polls > 0 ? _paddingSum / polls : null;
    final availAvg = _hasAvail && polls > 0 ? _availSum / polls : null;
    double? pctOf(num? frames) =>
        (frames != null && _bufferFrames > 0)
            ? _r(frames * 100.0 / _bufferFrames)
            : null;
    return {
      'polls': polls,
      'writes': writes,
      'framesWritten': framesWritten,
      'underruns': underruns,
      'starved': starved,
      'stalls': stalls,
      'bufferFrames': _bufferFrames,
      'bufferMs': _r(_bufferMs),
      'pumpIntervalMs': _dist(_pumpRing, _pumpHist, _pumpSamples),
      'writeGapMs': _dist(_gapRing, _gapHist, _gapSamples),
      'bufferLevel': {
        'minFrames': _hasPadding ? _paddingMin : null,
        'avgFrames': padAvg == null ? null : _r(padAvg),
        'maxFrames': _hasPadding ? _paddingMax : null,
        'minPct': pctOf(_hasPadding ? _paddingMin : null),
        'avgPct': pctOf(padAvg),
        'maxPct': pctOf(_hasPadding ? _paddingMax : null),
        'availMinFrames': _hasAvail ? _availMin : null,
        'availAvgFrames': availAvg == null ? null : _r(availAvg),
        'availMaxFrames': _hasAvail ? _availMax : null,
        'histogram': {
          for (var i = 0; i < _levelLabels.length; i++)
            _levelLabels[i]: _levelHist[i],
        },
      },
    };
  }

  /// 单行摘要（dbgLog 用）；可传入已算好的 snapshot，避免重复排序。
  String summaryLine([Map<String, Object?>? precomputed]) {
    final s = precomputed ?? snapshot();
    final pump = s['pumpIntervalMs'] as Map<String, Object?>;
    final gap = s['writeGapMs'] as Map<String, Object?>;
    final lvl = s['bufferLevel'] as Map<String, Object?>;
    String f(Object? v) => v == null ? '-' : v.toString();
    return 'polls=$polls writes=$writes frames=$framesWritten '
        'underruns=$underruns starved=$starved stalls=$stalls '
        'pumpMs(mean/p95/max)=${f(pump['meanMs'])}/${f(pump['p95Ms'])}/${f(pump['maxMs'])} '
        'gapMs(mean/p95/max)=${f(gap['meanMs'])}/${f(gap['p95Ms'])}/${f(gap['maxMs'])} '
        'padFrames(min/avg/max)=${f(lvl['minFrames'])}/${f(lvl['avgFrames'])}/${f(lvl['maxFrames'])} '
        'padPct(min/avg/max)=${f(lvl['minPct'])}/${f(lvl['avgPct'])}/${f(lvl['maxPct'])}';
  }
}
