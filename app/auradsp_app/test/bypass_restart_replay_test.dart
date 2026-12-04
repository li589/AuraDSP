// 回归（review-83caf966 finding-1）：普通 isolate 重启也必须重放全局 bypass。
//
// 新 isolate 的局部 bypass 从缺省 false 起，不继承 AppModel。此前只有采样率
// 切换会置 _pendingRestartPush，Linux 后端/ALSA 设备、WASAPI retry/fatal 等
// 普通重启不重放——UI 显示旁路而新 isolate 照常处理，听觉与显示相反。
import 'dart:async';
import 'dart:isolate';

import 'package:auradsp_app/core/state.dart';
import 'package:flutter_test/flutter_test.dart';

class _IsoSink {
  final ReceivePort _port = ReceivePort();
  final List<Map<String, dynamic>> sent = [];
  late final StreamSubscription<dynamic> _sub;

  _IsoSink(AppModel model) {
    _sub = _port.listen((raw) {
      if (raw is Map) sent.add(Map<String, dynamic>.from(raw));
    });
    model.handleMessageForTesting({'evt': 'isoReady', 'port': _port.sendPort});
  }

  Future<void> flush() => Future<void>.delayed(Duration.zero);

  Future<void> close() async {
    await _sub.cancel();
    _port.close();
  }
}

Map<String, dynamic> _readyEvt() => {
      'evt': 'ready',
      'abi': 1,
      'version': 'test',
      'deviceRate': 48000,
      'deviceCh': 2,
      'bufferFrames': 512,
      'latencyMs': 0.0,
      'handle': 0,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('普通 restart 后 ready 无条件重放 bypass=true', () async {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);
    final sink = _IsoSink(m);
    addTearDown(sink.close);
    await sink.flush();

    m.bypass = true;
    sink.sent.clear();

    // 不经过 _pendingRestartPush：模拟 Linux 后端/设备切换等普通重启。
    m.handleMessageForTesting(_readyEvt());
    await sink.flush();

    final bypassCmds =
        sink.sent.where((c) => c['cmd'] == 'bypass').toList();
    expect(bypassCmds, hasLength(1), reason: '普通重启也必须补推 bypass');
    expect(bypassCmds.single['value'], isTrue);
  });

  test('bypass=false 也显式下发，清掉新 isolate 的缺省歧义', () async {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);
    final sink = _IsoSink(m);
    addTearDown(sink.close);
    await sink.flush();

    m.bypass = false;
    sink.sent.clear();

    m.handleMessageForTesting(_readyEvt());
    await sink.flush();

    final bypassCmds =
        sink.sent.where((c) => c['cmd'] == 'bypass').toList();
    expect(bypassCmds, hasLength(1));
    expect(bypassCmds.single['value'], isFalse);
  });
}
