/// 空闲补帧状态机（B1 从 audio_isolate.dart 抽取）。
///
/// 欠载（avail<=0）或无音源时引擎不再产出 viz 帧，UI 会把最后一帧
/// 电平永久冻住；持续空闲后补发一帧全零，使电平与频谱回落到 0。
///
/// 关键：WASAPI 下 avail 间歇性 <= 0 是常态，若「每次进入空闲就补发」，
/// 零帧会与紧随其后的真实帧在 ~200Hz 上交替，表现为频谱/电平疯狂闪烁。
/// 故必须持续空闲满 [idleMs] 才补发一次。
///
/// 用**时间**而非轮数计时：泵的轮询间隔会随场景在 5/10/20ms 间切换
/// （见 pump()），按轮数计会在慢泵下把 400ms 拖成 1.6s。
///
/// 语义与旧实现的两个散落变量一一对应：`_sinceMs` = idleSinceMs，
/// `_sent` = idleVizSent。
class IdleVizGate {
  IdleVizGate({this.idleMs = 400});

  final int idleMs;
  int _sinceMs = 0; // 0 = 当前不在空闲期
  bool _sent = false;

  /// 记录一次空闲轮；持续空闲满 [idleMs] 且本空闲期未补发 → true。
  ///
  /// 只放行、不记账：调用方真正发出补帧后必须调 [markSent]。
  /// 若调用方因 vizSuspended 提前返回（未调 markSent），下一轮仍会
  /// 返回 true，直到解除挂起后真正补出一帧——与旧实现一致。
  bool shouldSend(int nowMs) {
    if (_sinceMs == 0) _sinceMs = nowMs;
    return !_sent && nowMs - _sinceMs >= idleMs;
  }

  void markSent() => _sent = true;

  /// 音频已喂/捕获帧新鲜：结束空闲期。
  void markActive() => _sinceMs = 0;

  /// 真 viz 帧到达：本空闲期的补帧记忆复位。
  void markFrameArrived() => _sent = false;
}
