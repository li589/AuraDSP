// block_resampler.dart — 引擎率与输出设备率不一致时的流式线性重采样。
//
// WASAPI 共享模式端点可能拒绝引擎协商率并回落到原生混音率（如 48k
// 引擎 → 44.1k 设备）。旧路径直接拒绝起链并回滚输出，导致设备选择与
// 实际输出脱节。本类在泵写设备前按引擎率→设备率重采样：跨块保留
// 分数相位与上一块末样本，允许任意块长输入输出，不引入额外延迟。
import 'dart:typed_data';

final class BlockResampler {
  int _inRate = 0;
  int _outRate = 0;
  int _ch = 0;
  double _phase = 0;
  Float32List _prev = Float32List(0);

  /// 下一输出帧在下一输入块中的起始相位（单位：输入帧；范围约 [-0.5, 0.5]）。
  double get phase => _phase;

  void reset() {
    _phase = 0;
    for (var i = 0; i < _prev.length; i++) {
      _prev[i] = 0;
    }
  }

  /// 设定当前输入/输出率；率变化时重置相位（声道数变化不重置相位）。
  void configure(int inRate, int outRate) {
    if (_inRate == inRate && _outRate == outRate) return;
    _inRate = inRate;
    _outRate = outRate;
    _phase = 0;
  }

  /// 按当前相位估算 [outFrames] 个输出帧所需的输入帧数（至少 1）。
  int inputFramesFor(int outFrames, int inRate, int outRate) {
    if (outFrames <= 0 || outRate <= 0) return 0;
    if (inRate == outRate) return outFrames;
    final n = (outFrames * (inRate / outRate) + _phase).round();
    return n < 1 ? 1 : n;
  }

  /// 将 [inFrames] 帧 [src]（inRate/ch）重采样为 [outFrames] 帧 [dst]（outRate/ch）。
  /// 返回写入 dst 的帧数（正常等于 outFrames）。[src]/[dst] 均为交织 float。
  int process(
    Float32List src,
    int inFrames,
    int inRate,
    int outRate,
    int ch,
    Float32List dst,
    int outFrames,
  ) {
    if (ch <= 0 || outFrames <= 0) return 0;
    if (_inRate != inRate || _outRate != outRate) {
      _inRate = inRate;
      _outRate = outRate;
      _phase = 0;
    }
    if (_ch != ch) {
      _ch = ch;
      _prev = Float32List(ch);
    }
    if (inRate == outRate) {
      final n = inFrames < outFrames ? inFrames : outFrames;
      for (var i = 0; i < n * ch; i++) {
        dst[i] = src[i];
      }
      if (inFrames > 0) {
        final base = (inFrames - 1) * ch;
        for (var c = 0; c < ch; c++) {
          _prev[c] = src[base + c];
        }
      }
      return n;
    }
    if (inFrames <= 0) return 0;
    final ratio = inRate / outRate;
    for (var i = 0; i < outFrames; i++) {
      final pos = _phase + i * ratio;
      final d = i * ch;
      if (pos < 0) {
        final f = pos + 1.0;
        for (var c = 0; c < ch; c++) {
          dst[d + c] = _prev[c] * (1.0 - f) + src[c] * f;
        }
      } else {
        final i0 = pos.floor();
        final f = pos - i0;
        if (i0 >= inFrames - 1) {
          final base = (inFrames - 1) * ch;
          for (var c = 0; c < ch; c++) {
            dst[d + c] = src[base + c];
          }
        } else {
          final a = i0 * ch;
          final b = a + ch;
          for (var c = 0; c < ch; c++) {
            dst[d + c] = src[a + c] * (1.0 - f) + src[b + c] * f;
          }
        }
      }
    }
    _phase = _phase + outFrames * ratio - inFrames;
    final last = (inFrames - 1) * ch;
    for (var c = 0; c < ch; c++) {
      _prev[c] = src[last + c];
    }
    return outFrames;
  }
}
