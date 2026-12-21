import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../core/error_sink.dart';
/// OpenTrack UDP 头部跟踪接收器。
///
/// 协议：OpenTrack 默认向 UDP 4242 发送 6 个 little-endian 值：
/// - 48 字节：6 × double（x, y, z, yaw, pitch, roll）——OpenTrack
///   真实布局平移在前、旋转在后（RV18-APP-01，此前读反）
/// - 24 字节：6 × float
/// 旋转量为角度（度），平移量为厘米；本类消费 yaw/pitch/roll 三轴姿态，
/// x/y/z 位置暂不消费。默认只绑定回环地址（OpenTrack 与本机同机运行），
/// 避免任意局域网主机向 4242 注入姿态。
class HeadTracker {
  RawDatagramSocket? _socket;
  Timer? _timer;
  ({double yaw, double pitch, double roll})? _pending;
  DateTime _lastEmit = DateTime.fromMillisecondsSinceEpoch(0);
  static const int defaultPort = 4242;
  static const int _minIntervalMs = 33; // ~30Hz，引擎侧再做 15ms 平滑

  /// APP-2（2026-11-30 增量审查）：start 世代号。stop() 每次调用都
  /// 推进世代；在途 bind 落地时若世代已变，本次 start 作废并自关
  /// socket。此前 bind 完成前 _socket 恒 null，快速「开→关」时
  /// stop() 是空操作，bind 落地后跟踪器在字段已关时常驻监听。
  int _generation = 0;
  double _yawOffset = 0.0;
  double _pitchOffset = 0.0;
  double _rollOffset = 0.0;
  ({double yaw, double pitch, double roll})? _lastPose;

  bool get isRunning => _socket != null;

  /// 测试探针：实际绑定的 UDP 端口（未运行为 null）。
  int? get boundPort => _socket?.port;

  /// 测试探针：节流队列里是否还压着一帧（APP-37 回中用例用它把「确有
  /// 排队帧」变成可等待的前提，不靠 sleep 猜收包时机）。
  bool get hasPendingPoseForTesting => _pending != null;

  Future<bool> start({
    int port = defaultPort,
    InternetAddress? bindAddress,
    required void Function(double yawDeg) onYaw,
    void Function(double pitchDeg)? onPitch,
    void Function(double rollDeg)? onRoll,
  }) async {
    // 世代必须在入口先认领：若等内部 stop 之后再捕获，调用方在
    // 这段让出窗口里发的 stop 推进的世代会被一并「捕获」进去，
    // 作废判定失效（首版修复实测仍红，教训在此）。
    final gen = ++_generation;
    await _closeSocket();
    _yawOffset = _pitchOffset = _rollOffset = 0.0;
    _lastPose = null;
    try {
      final socket = await RawDatagramSocket.bind(
        bindAddress ?? InternetAddress.loopbackIPv4,
        port,
        reuseAddress: true,
      );
      if (gen != _generation) {
        // 在途期间已被 stop() 或后发 start() 取代：不接管监听。
        socket.close();
        return false;
      }
      _socket = socket;
      socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final datagram = socket.receive();
        if (datagram == null) return;
        final pose = parseOpenTrackPose(datagram.data);
        if (pose == null) return;
        _lastPose = pose;
        _emit(_applyOffset(pose), onYaw, onPitch, onRoll);
      });
      return true;
    } catch (e, st) {
      swallow(e, st);
      if (gen == _generation) _socket = null;
      return false;
    }
  }

  Future<void> stop() async {
    _generation++;
    await _closeSocket();
    _yawOffset = _pitchOffset = _rollOffset = 0.0;
    _lastPose = null;
  }

  /// 把当前姿态设为零点（用户点击“回中”/快捷键）。之后收到的绝对姿态
  /// 都减去该偏移；未收到过数据时清除偏移。
  void recenter() {
    // APP-37（2026-12-21）：节流队列里可能还压着一帧「回中前」的绝对姿态
    // （已按旧偏移算好）。放行它会在新零点上跳一帧；丢弃，等下一包。
    _pending = null;
    final p = _lastPose;
    if (p == null) {
      _yawOffset = _pitchOffset = _rollOffset = 0.0;
      return;
    }
    _yawOffset = p.yaw;
    _pitchOffset = p.pitch;
    _rollOffset = p.roll;
  }

  ({double yaw, double pitch, double roll}) _applyOffset(
      ({double yaw, double pitch, double roll}) pose) {
    double yaw = pose.yaw - _yawOffset;
    while (yaw > 180.0) {
      yaw -= 360.0;
    }
    while (yaw < -180.0) {
      yaw += 360.0;
    }
    return (
      yaw: yaw,
      pitch: (pose.pitch - _pitchOffset).clamp(-80.0, 80.0).toDouble(),
      roll: (pose.roll - _rollOffset).clamp(-80.0, 80.0).toDouble(),
    );
  }

  /// 关停当前 socket 与节流计时器；不推进世代（世代推进只由
  /// stop() 与 start() 入口认领负责）。
  Future<void> _closeSocket() async {
    _timer?.cancel();
    _timer = null;
    _pending = null;
    _socket?.close();
    _socket = null;
  }

  void _emit(({double yaw, double pitch, double roll}) pose,
             void Function(double) onYaw,
             void Function(double)? onPitch,
             void Function(double)? onRoll) {
    final now = DateTime.now();
    final elapsed = now.difference(_lastEmit).inMilliseconds;
    if (elapsed >= _minIntervalMs) {
      _lastEmit = now;
      _pending = null;
      _dispatch(pose, onYaw, onPitch, onRoll);
      return;
    }
    _pending = pose;
    _timer ??= Timer(Duration(milliseconds: _minIntervalMs - elapsed), () {
      _timer = null;
      final value = _pending;
      _pending = null;
      if (value == null) return;
      _lastEmit = DateTime.now();
      _dispatch(value, onYaw, onPitch, onRoll);
    });
  }

  void _dispatch(({double yaw, double pitch, double roll}) pose,
                 void Function(double) onYaw,
                 void Function(double)? onPitch,
                 void Function(double)? onRoll) {
    onYaw(pose.yaw);
    onPitch?.call(pose.pitch);
    onRoll?.call(pose.roll);
  }
}

/// 解析 OpenTrack UDP 包中的 6DoF 姿态（yaw/pitch/roll，度）。
/// 布局 x,y,z,yaw,pitch,roll：48 字节 = 6×float64（旋转 offset
/// 24/32/40）；24 字节 = 6×float32（旋转 offset 12/16/20）；
/// x/y/z 位置暂不消费。
/// 返回 null 表示长度/数值非法；yaw 钳到 ±180，pitch/roll 钳到 ±80（与引擎一致）。
({double yaw, double pitch, double roll})? parseOpenTrackPose(
    List<int> bytes) {
  double? x, y, z;
  if (bytes.length >= 48) {
    final data = ByteData.sublistView(Uint8List.fromList(bytes));
    x = data.getFloat64(24, Endian.little);
    y = data.getFloat64(32, Endian.little);
    z = data.getFloat64(40, Endian.little);
  } else if (bytes.length >= 24) {
    final data = ByteData.sublistView(Uint8List.fromList(bytes));
    x = data.getFloat32(12, Endian.little);
    y = data.getFloat32(16, Endian.little);
    z = data.getFloat32(20, Endian.little);
  }
  if (x == null || y == null || z == null) return null;
  if (!x.isFinite || !y.isFinite || !z.isFinite) return null;
  return (
    yaw: x.clamp(-180.0, 180.0).toDouble(),
    pitch: y.clamp(-80.0, 80.0).toDouble(),
    roll: z.clamp(-80.0, 80.0).toDouble(),
  );
}

/// 兼容旧调用：只取 yaw。
double? parseOpenTrackYaw(List<int> bytes) => parseOpenTrackPose(bytes)?.yaw;
