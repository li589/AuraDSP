// APP3-14/23：Root 参数通道串行化与增强态真值；Android 存储/
// 前台服务/测试源失败不缓存成确定状态。
import 'dart:async';

import 'package:auradsp_app/platform/android/root_effect_port_impl.dart';
import 'package:auradsp_app/platform/service/foreground_service_android.dart';
import 'package:auradsp_app/platform/storage/app_storage_android.dart';
import 'package:auradsp_app/platform/test_source/android_test_source.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void _mock(String channel, Future<Object?>? Function(MethodCall) handler) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(MethodChannel(channel), handler);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() {
    for (final c in [
      'com.auradsp/root_effect',
      'com.auradsp/storage',
      'com.auradsp/service',
      'com.auradsp/testsource',
    ]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(c), null);
    }
  });

  group('APP3-14 Root 增强态', () {
    test('start 失败保留旧增强态，参数仍走守护通道', () async {
      final calls = <String>[];
      var startOk = true;
      _mock('com.auradsp/root_effect', (call) async {
        calls.add(call.method);
        return switch (call.method) {
          'watchStart' => startOk,
          'watchSetParam' || 'setParam' => true,
          _ => null,
        };
      });
      final port = AndroidRootEffectPort();
      expect(await port.startWatcher(const []), isTrue);
      startOk = false;
      expect(await port.startWatcher(const []), isFalse);
      await port.setParam('x', const [1]);
      expect(calls.last, 'watchSetParam');
    });

    test('stop 未确认前参数不抢跑到经典通道（串行化）', () async {
      final calls = <String>[];
      final stopGate = Completer<bool>();
      _mock('com.auradsp/root_effect', (call) async {
        calls.add(call.method);
        return switch (call.method) {
          'watchStart' => true,
          'watchStop' => stopGate.future,
          'watchSetParam' || 'setParam' => true,
          _ => null,
        };
      });
      final port = AndroidRootEffectPort();
      await port.startWatcher(const []);
      final stopping = port.stopWatcher();
      final setting = port.setParam('x', const [1]);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      // setParam 必须等 stop 完成，不能与之并发抢通道。
      expect(calls, isNot(contains('setParam')));
      expect(calls, isNot(contains('watchSetParam')));
      stopGate.complete(true);
      await stopping;
      expect(await setting, isTrue);
      expect(calls.last, 'setParam');
    });

    test('detach 后参数回经典通道；capacity 上限', () async {
      final calls = <String>[];
      _mock('com.auradsp/root_effect', (call) async {
        calls.add(call.method);
        return switch (call.method) {
          'watchStart' => true,
          'detach' => true,
          'watchSetParam' || 'setParam' => true,
          _ => null,
        };
      });
      final port = AndroidRootEffectPort();
      await port.startWatcher(const []);
      await port.detach();
      await port.setParam('x', const [1]);
      expect(calls.last, 'setParam');
      expect(await port.getParam('x', 1 << 30), isNull);
      expect(calls.where((c) => c.contains('etParam')).length, 1);
    });
  });

  group('APP3-23 Android 失败不缓存', () {
    test('存储 init 失败可重试，并发 init 合并', () async {
      var attempts = 0;
      _mock(AndroidAppStorage.channelName, (call) async {
        attempts++;
        if (attempts == 1) {
          throw PlatformException(code: 'boom');
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return {'filesDir': '/data/files'};
      });
      final storage = AndroidAppStorage();
      await storage.init();
      expect(storage.configBaseDir, isNull);
      await Future.wait([storage.init(), storage.init()]);
      expect(storage.configBaseDir, isNotNull);
      expect(attempts, 2);
    });

    test('存储拒绝相对 filesDir', () async {
      _mock(AndroidAppStorage.channelName,
          (call) async => {'filesDir': 'relative/files'});
      final storage = AndroidAppStorage();
      await storage.init();
      expect(storage.configBaseDir, isNull);
    });

    test('前台服务 start 失败清旧态，stop 失败不清', () async {
      var mode = 'ok';
      _mock(AndroidForegroundService.channelName, (call) async {
        return switch ((call.method, mode)) {
          ('start', 'ok') => true,
          ('start', _) => throw PlatformException(code: 'denied'),
          ('stop', 'stopfail') => throw PlatformException(code: 'x'),
          ('status', _) => mode == 'ok',
          _ => true,
        };
      });
      final svc = AndroidForegroundService();
      expect(await svc.start(), isTrue);
      mode = 'stopfail';
      await svc.stop();
      // stop 未确认：running 查询走原生真值，不被本地 false 冒充。
      mode = 'ok';
      expect(await svc.running, isTrue);
      mode = 'denied';
      expect(await svc.start(), isFalse);
    });

    test('测试源尊重 ok=false 并校验参数', () async {
      final seen = <MethodCall>[];
      _mock('com.auradsp/testsource', (call) async {
        seen.add(call);
        return {'ok': false, 'error': 'no_device'};
      });
      final src = AndroidTestSource();
      expect(
          await src.startTone(shape: 'bogus', freq: double.nan, sweep: false),
          'no_device');
      final args = seen.single.arguments as Map;
      expect(args['shape'], 'sine');
      expect((args['freq'] as double).isFinite, isTrue);
      await src.seek(double.nan);
      final seekArgs = seen.last.arguments as Map;
      expect((seekArgs['ratio'] as double).isFinite, isTrue);
    });
  });
}
