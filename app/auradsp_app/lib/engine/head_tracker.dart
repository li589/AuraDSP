import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../core/error_sink.dart';
/// OpenTrack UDP 头部跟踪接收器。
///
/// 协议：OpenTrack 默认向 UDP 4242 发送 6 个 little-endian 值：
/// - 48 字节：6 × double（yaw, pitch, roll, x, y, z）
/// - 24 字节：6 × float
/// 旋转量为角度（度），平移量为厘米；本类只消费 yaw。
class HeadTracker {
  RawDatagramSocket? _socket;
  Timer? _timer;
  double? _pending;
  DateTime _lastEmit = DateTime.fromMillisecondsSinceEpoch(0);
  static const int defaultPort = 4242;
  static const int _minIntervalMs = 33; // ~30Hz，引擎侧再做 15ms 平滑

  /// APP-2（2026-11-30 增量审查）：start 世代号。stop() 每次调用都
  /// 推进世代；在途 bind 落地时若世代已变，本次 start 作废并自关
  /// socket。此前 bind 完成前 _socket 恒 null，快速「开→关」时
  /// stop() 是空操作，bind 落地后跟踪器在字段已关时常驻监听。
  int _generation = 0;

  bool get isRunning => _socket != null;

  Future<bool> start({
    int port = defaultPort,
    required void Function(double yawDeg) onYaw,
  }) async {
    // 世代必须在入口先认领：若等内部 stop 之后再捕获，调用方在
    // 这段让出窗口里发的 stop 推进的世代会被一并「捕获」进去，
    // 作废判定失效（首版修复实测仍红，教训在此）。
    final gen = ++_generation;
    await _closeSocket();
    try {
      final socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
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
        final yaw = parseOpenTrackYaw(datagram.data);
        if (yaw == null) return;
        _emit(yaw, onYaw);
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

  void _emit(double yaw, void Function(double) onYaw) {
    final now = DateTime.now();
    final elapsed = now.difference(_lastEmit).inMilliseconds;
    if (elapsed >= _minIntervalMs) {
      _lastEmit = now;
      _pending = null;
      onYaw(yaw);
      return;
    }
    _pending = yaw;
    _timer ??= Timer(Duration(milliseconds: _minIntervalMs - elapsed), () {
      _timer = null;
      final value = _pending;
      _pending = null;
      if (value == null) return;
      _lastEmit = DateTime.now();
      onYaw(value);
    });
  }
}

/// 解析 OpenTrack UDP 包中的 yaw（度）。返回 null 表示长度/数值非法。
double? parseOpenTrackYaw(List<int> bytes) {
  double? value;
  if (bytes.length >= 48) {
    final data = ByteData.sublistView(Uint8List.fromList(bytes));
    value = data.getFloat64(0, Endian.little);
  } else if (bytes.length >= 24) {
    final data = ByteData.sublistView(Uint8List.fromList(bytes));
    value = data.getFloat32(0, Endian.little);
  }
  if (value == null || !value.isFinite) return null;
  return value.clamp(-180.0, 180.0).toDouble();
}
