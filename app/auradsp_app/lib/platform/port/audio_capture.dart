/// 无 Root 捕获端口（Android M-A3）。
///
/// 语义：把「其它应用正在播放的声音」抓进来处理再放出去，就是无 Root 版
/// JamesDSP 的核心能力。桌面没有这个概念（设备枚举与泵都在原生侧），所以
/// 端口只在有 App 内捕获管线的平台有真实实现，其余平台走 [NullAudioCapture]。
///
/// 引擎句柄由 Dart 创建并持有；这里只把地址借给原生侧，参数与生命周期不变。
library;

/// 启动结果。[started] 为 false 时 [error] 是原生给的短码（denied /
/// projection_stopped / pump_failed …），由调用方翻译成用户文案——
/// 原生不回可直接展示的句子，避免两套语言各写一遍。
class CaptureStartResult {
  final bool started;
  final String? error;

  const CaptureStartResult(this.started, this.error);

  const CaptureStartResult.ok() : this(true, null);
}

/// 当前捕获态。被系统撤销投射、泵内异常都会经 [AudioCapturePort.changes]
/// 推到这一层，UI 无需轮询。
class CaptureStatus {
  final bool capturing;
  final String? error;

  const CaptureStatus(this.capturing, this.error);

  static const idle = CaptureStatus(false, null);
}

abstract class AudioCapturePort {
  /// 该平台是否有 App 内捕获管线（决定 UI 是否把电源开关接到捕获上）。
  bool get supported;

  /// 发起捕获。[engineHandle] 是 Dart 侧 `auradsp_create` 的地址。
  /// 会弹系统授权框，因此调用方必须处于前台。
  Future<CaptureStartResult> start(
    int engineHandle, {
    int frames = 256,
    int sampleRate = 48000,
  });

  Future<void> stop();

  /// 拉一次当前态（App 重启后与原生侧对齐用）。
  Future<CaptureStatus> status();

  /// 捕获态变化流（广播）。
  Stream<CaptureStatus> get changes;
}

/// 无捕获管线平台的空实现。
class NullAudioCapture implements AudioCapturePort {
  const NullAudioCapture();

  @override
  bool get supported => false;

  @override
  Future<CaptureStartResult> start(
    int engineHandle, {
    int frames = 256,
    int sampleRate = 48000,
  }) async =>
      const CaptureStartResult(false, 'unsupported');

  @override
  Future<void> stop() async {}

  @override
  Future<CaptureStatus> status() async => CaptureStatus.idle;

  @override
  Stream<CaptureStatus> get changes => const Stream<CaptureStatus>.empty();
}
