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
///
/// [exclusive] = 独占静音正在生效（媒体流被压零、处理音走通知流）。
/// 铃声切到静音/振动时原生会自行解除静音并把这里置 false —— UI 据此
/// 提示「已回退混音」，不允许默默改变用户系统的音量状态。
class CaptureStatus {
  final bool capturing;
  final String? error;
  final bool exclusive;

  const CaptureStatus(this.capturing, this.error, {this.exclusive = false});

  static const idle = CaptureStatus(false, null);
}

abstract class AudioCapturePort {
  /// 该平台是否有 App 内捕获管线（决定 UI 是否把电源开关接到捕获上）。
  bool get supported;

  /// 独占输出当前是否可用（存在 notification/alarm 任一可用流）。
  /// 无独占概念的平台返回 false。
  Future<bool> canExclusive();

  /// 独占输出流选择（2026-12-04）：'notification' / 'alarm' / null。
  /// DND 压制通知类播放时原生自动改走闹钟流；null = 拒绝独占。
  Future<String?> exclusiveOutput();

  /// 发起捕获。[engineHandle] 是 Dart 侧 `auradsp_create` 的地址。
  /// 会弹系统授权框，因此调用方必须处于前台。
  ///
  /// [output]：处理音输出流，'music'（默认，混音）或 'notification'
  /// （独占，静音媒体原声后走通知流）。[muteMedia]：是否把媒体流压零。
  /// [uids]：per-app 捕获白名单（Shizuku 模式）；空 = 按 usage 全量捕获。
  /// [muteSessions]：是否逐会话静音原声（Rootless 附加 / Shizuku 模式），
  /// 输出走普通媒体流，不改系统流音量。
  Future<CaptureStartResult> start(
    int engineHandle, {
    int frames = 256,
    int sampleRate = 48000,
    String output = 'music',
    bool muteMedia = false,
    List<int> uids = const <int>[],
    bool muteSessions = false,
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
  Future<bool> canExclusive() async => false;

  @override
  Future<String?> exclusiveOutput() async => null;

  @override
  Future<CaptureStartResult> start(
    int engineHandle, {
    int frames = 256,
    int sampleRate = 48000,
    String output = 'music',
    bool muteMedia = false,
    List<int> uids = const <int>[],
    bool muteSessions = false,
  }) async =>
      const CaptureStartResult(false, 'unsupported');

  @override
  Future<void> stop() async {}

  @override
  Future<CaptureStatus> status() async => CaptureStatus.idle;

  @override
  Stream<CaptureStatus> get changes => const Stream<CaptureStatus>.empty();
}
