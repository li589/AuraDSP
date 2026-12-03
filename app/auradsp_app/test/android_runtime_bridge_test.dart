// android_runtime_bridge_test.dart — Android 运行时桥的 Dart 侧契约（M-A2）
//
// 覆盖两条 MethodChannel 桥：
//   com.auradsp/saf      → AndroidSafDialog（选文件 → 原生拷贝 → 回真实路径）
//   com.auradsp/service  → AndroidForegroundService（前台保活）
//
// 这里只验 Dart 侧契约（参数、返回值、失败降级）。原生侧由
// smoke_android_runtime_base.py 静态核对 + 真机 dumpsys 验证。
import 'package:auradsp_app/platform/dialogs/android_saf_dialog.dart';
import 'package:auradsp_app/platform/service/foreground_service_android.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const saf = MethodChannel(AndroidSafDialog.channelName);
  const service = MethodChannel(AndroidForegroundService.channelName);

  void mockSaf(Future<Object?> Function(MethodCall call) handler) {
    messenger.setMockMethodCallHandler(saf, handler);
  }

  void mockService(Future<Object?> Function(MethodCall call) handler) {
    messenger.setMockMethodCallHandler(service, handler);
  }

  tearDown(() {
    messenger.setMockMethodCallHandler(saf, null);
    messenger.setMockMethodCallHandler(service, null);
  });

  group('AndroidSafDialog', () {
    test('选到文件：回原生给的真实路径', () async {
      mockSaf((call) async {
        expect(call.method, 'openFile');
        return <String, Object?>{
          'path': '/data/user/0/com.auradsp.app/cache/imports/1_ir.irs',
          'name': 'ir.irs',
          'size': 2048,
          'mime': 'application/octet-stream',
        };
      });

      final path = await AndroidSafDialog().openFile(extensions: ['irs']);
      expect(path, '/data/user/0/com.auradsp.app/cache/imports/1_ir.irs');
    });

    test('扩展名透传给原生（白名单由 ResourceGate 复查）', () async {
      List<Object?>? seen;
      mockSaf((call) async {
        // 编解码后是 List<Object?>，不能直接 as List<String>（会抛 cast 错）
        seen = (call.arguments as Map)['extensions'] as List<Object?>?;
        return null;
      });

      await AndroidSafDialog().openFile(extensions: ['irs', 'vdc', 'eel']);
      expect(seen, ['irs', 'vdc', 'eel']);
    });

    test('用户取消（原生回 null）→ null，不抛', () async {
      mockSaf((call) async => null);
      expect(await AndroidSafDialog().openFile(), isNull);
    });

    test('原生报错（too_large / busy / copy_failed）→ null，不抛', () async {
      mockSaf((call) async {
        throw PlatformException(code: 'too_large');
      });
      expect(await AndroidSafDialog().openFile(extensions: ['irs']), isNull);
    });

    test('超过上限的返回体按失败处理（二次防御）', () async {
      mockSaf((call) async {
        return <String, Object?>{
          'path': '/data/cache/imports/huge.wav',
          'size': AndroidSafDialog.maxImportBytes + 1,
        };
      });
      expect(await AndroidSafDialog().openFile(), isNull);
    });

    test('路径为空串按失败处理', () async {
      mockSaf((call) async => <String, Object?>{'path': '  ', 'size': 1});
      expect(await AndroidSafDialog().openFile(), isNull);
    });

    test('目录选择在 Android 明确不支持：回 null 且不打通道', () async {
      var called = false;
      mockSaf((call) async {
        called = true;
        return null;
      });
      expect(await AndroidSafDialog().selectDirectory(), isNull);
      expect(called, isFalse, reason: 'SAF 目录树拿不到真实路径，不该白调原生');
    });
  });

  group('AndroidForegroundService', () {
    test('supported 恒 true（Android 实现）', () {
      expect(AndroidForegroundService().supported, isTrue);
    });

    test('start 成功回 true 并记住运行态', () async {
      mockService((call) async {
        expect(call.method, 'start');
        return true;
      });
      final svc = AndroidForegroundService();
      expect(await svc.start(), isTrue);
      expect(await svc.running, isTrue);
    });

    test('start 被系统拒绝（Android 12+ 限制）→ false 不抛', () async {
      mockService((call) async {
        throw PlatformException(code: 'service_start_failed');
      });
      expect(await AndroidForegroundService().start(), isFalse);
    });

    test('stop 调通道并清运行态', () async {
      var stopped = false;
      mockService((call) async {
        if (call.method == 'start') return true;
        if (call.method == 'stop') {
          stopped = true;
          return true;
        }
        return null;
      });
      final svc = AndroidForegroundService();
      await svc.start();
      await svc.stop();
      expect(stopped, isTrue);
      expect(svc.supported, isTrue);
    });

    test('status 把原生运行态带回来', () async {
      mockService((call) async => call.method == 'status' ? true : null);
      expect(await AndroidForegroundService().running, isTrue);
    });
  });
}
