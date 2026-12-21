import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/notice.dart';
import 'package:auradsp_app/core/plugins/plugin_manager.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/engine/apo_transit.dart';
import 'package:auradsp_app/features/notice_host.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2026-10-18 UI 排查回归：引擎事件同因抑制 + NoticeHost 一次性触发。
///
/// 背景（用户上报「通知条出问题通知一两次就够了，结果经常持续不断重复弹出」）：
/// - paramResult rc!=0（guard 拒绝）与 error 事件在 AppModel 侧零去重，
///   预设全量 apply / session 回放 / EQ 曲线节流下发 / liveprog 编译重试
///   任一批量路径都会把 N 个拒绝排成一串 4s SnackBar；
/// - NoticeHost 旧实现把 addPostFrameCallback 放在 build 里，首次事件后
///   eventSeq 永不为 0，父级每次重建都重复注册消费回调（帧间连发还会吞事件）。
Map<String, dynamic> _guardMsg(String id, String msg) => {
      'evt': 'paramResult',
      'id': id,
      'rc': -1,
      'msg': msg,
    };

Widget _wrap(Widget child) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('zh'),
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      home: Scaffold(body: child),
    );

void main() {
  group('AppModel 引擎事件同因抑制', () {
    test('同因 guard 拒绝 5s 窗口内只提示一次', () {
      final m = AppModel(testing: true);
      final base = m.eventSeq.value;

      m.handleMessageForTesting(_guardMsg('reverb.preset', 'out of range'));
      expect(m.eventSeq.value, base + 1);
      expect(m.lastGuard, isNotNull);
      expect(m.lastGuard!.message, 'out of range');
      m.clearLastGuard(); // 模拟 NoticeHost 消费

      // 同一 (id, msg) 再次到达：抑制，不自增、不重设一次性字段
      m.handleMessageForTesting(_guardMsg('reverb.preset', 'out of range'));
      expect(m.eventSeq.value, base + 1);
      expect(m.lastGuard, isNull);
      expect(m.debugEventSuppressedCount, 1);

      // 连续第三次同样抑制
      m.handleMessageForTesting(_guardMsg('reverb.preset', 'out of range'));
      expect(m.eventSeq.value, base + 1);
      expect(m.debugEventSuppressedCount, 2);
    });

    test('不同成因立即放行（id 不同 / msg 不同各自计数）', () {
      final m = AppModel(testing: true);
      final base = m.eventSeq.value;

      m.handleMessageForTesting(_guardMsg('reverb.preset', 'out of range'));
      m.clearLastGuard();
      m.handleMessageForTesting(_guardMsg('freeverb.roomsize', 'out of range'));
      expect(m.eventSeq.value, base + 2);

      m.clearLastGuard();
      m.handleMessageForTesting(_guardMsg('reverb.preset', 'value rejected'));
      expect(m.eventSeq.value, base + 3);
      expect(m.lastGuard!.message, 'value rejected');
    });

    test('窗口过期后同因再现视为新事件', () {
      final m = AppModel(testing: true);
      final base = m.eventSeq.value;
      final t0 = 1000000;

      m.debugNowOverride = t0;
      m.handleMessageForTesting(_guardMsg('filter.q', 'too low'));
      m.clearLastGuard();
      m.handleMessageForTesting(_guardMsg('filter.q', 'too low'));
      expect(m.eventSeq.value, base + 1); // 窗口内抑制

      m.debugNowOverride = t0 + 5000; // 恰好越过 5s 窗口
      m.handleMessageForTesting(_guardMsg('filter.q', 'too low'));
      expect(m.eventSeq.value, base + 2);
      m.debugNowOverride = null;
    });

    test('error 事件与 guard 共用同因抑制', () {
      final m = AppModel(testing: true);
      final base = m.eventSeq.value;

      m.handleMessageForTesting({'evt': 'error', 'msg': 'pump failure'});
      expect(m.lastEngineError, 'pump failure');
      m.clearLastEngineError();

      m.handleMessageForTesting({'evt': 'error', 'msg': 'pump failure'});
      expect(m.eventSeq.value, base + 1); // 抑制
      expect(m.lastEngineError, isNull);

      m.handleMessageForTesting({'evt': 'error', 'msg': 'another failure'});
      expect(m.eventSeq.value, base + 2);
    });

    test('liveprog 编译失败仍写 lpError（内联标红不丢）', () {
      final m = AppModel(testing: true);
      m.handleMessageForTesting(
          _guardMsg('liveprog.code', 'syntax error at line 3'));
      expect(m.lpError, 'syntax error at line 3');
    });
  });

  group('APO 文件中转失败可见性', () {
    test('复用 apotelemetry 错误补丁且不覆盖引擎运行状态，显式空输入可清除', () {
      final m = AppModel(testing: true);
      m.apoEngineActive = true;
      m.apoEngineRate = 48000;
      m.convReady = true;
      const error = 'convolver.ir.path: source file is missing';
      m.handleMessageForTesting({
        'evt': 'apotelemetry',
        'endpointId': '',
        'transitFileError': true,
        'previousTransitFileError': '',
        'lastFileError': error,
        'fileStatusValid': true,
        'convReady': false,
        'ddcReady': true,
      });
      expect(m.apoLastFileError, error);
      expect(m.lastApoError, error);
      expect(m.convReady, isFalse);
      expect(m.ddcReady, isTrue);
      expect(m.apoEngineActive, isTrue);
      expect(m.apoEngineRate, 48000);
      expect(m.hasPendingNotice, isTrue);

      // An intentional empty user path is a successful unload, not another
      // conversion failure. It clears only the transit error it previously set.
      m.handleMessageForTesting({
        'evt': 'apotelemetry',
        'endpointId': '',
        'transitFileError': true,
        'previousTransitFileError': error,
        'lastFileError': '',
        'fileStatusValid': true,
        'convReady': false,
        'ddcReady': true,
      });
      expect(m.apoLastFileError, isEmpty);
      expect(m.lastApoError, isNull);
      expect(m.apoEngineActive, isTrue);
      expect(m.apoEngineRate, 48000);
      m.dispose();
    });
  });

  group('APO 插件不支持状态', () {
    test('经 pluginSlotLoaded 现有路由到达插件状态消费方', () async {
      final m = AppModel(testing: true);
      const reason = '当前版本不支持在系统 APO 内加载第三方插件';
      final transit = await ApoTransit.transitPluginPathForAsync(
        r'C:\fixtures\unsupported.clap',
      );
      m.handleMessageForTesting({
        'evt': 'pluginSlotLoaded',
        'slot': 0,
        'path': r'C:\fixtures\unsupported.clap',
        'rc': 0,
        'status': '{}',
        'stage': 3,
        'errorMessage': transit.errorMessage,
      });
      expect(m.pluginManager.lastError, reason);
      m.dispose();
    });
  });

  group('NoticeHost 一次性触发', () {
    testWidgets('一次事件一个 SnackBar；同因重复不再弹', (tester) async {
      final model = AppModel(testing: true);
      await tester.pumpWidget(_wrap(NoticeHost(model: model)));

      model.handleMessageForTesting(
          _guardMsg('eq.curve', 'first problem'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.text('first problem'), findsOneWidget);

      // 同因第二次：模型层已抑制（无 seq 自增 → 无回调），SnackBar 不新增
      model.handleMessageForTesting(
          _guardMsg('eq.curve', 'first problem'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.text('first problem'), findsOneWidget);
    });

    testWidgets('不同成因顺序弹出（排队而不是吞掉）', (tester) async {
      final model = AppModel(testing: true);
      await tester.pumpWidget(_wrap(NoticeHost(model: model)));

      model.handleMessageForTesting(
          _guardMsg('eq.curve', 'first problem'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('first problem'), findsOneWidget);

      model.handleMessageForTesting(
          _guardMsg('arbmag.string', 'second problem'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      // 第一个还在展示期内（UX-SHELL-35：warning 级 6s），第二个
      // 进入队列（不丢不吞）
      expect(find.byType(SnackBar), findsOneWidget);
      // 逐帧推进：第一个到期退场后，第二个接着显示（6s+退场动画）
      for (var i = 0; i < 16; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(find.text('second problem'), findsOneWidget);
    });
  });

  group('通用通知队列（2026-11-09 组件化 postNotice）', () {
    test('入队保序、等级保留、eventSeq 逐条递增', () {
      final m = AppModel(testing: true);
      final base = m.eventSeq.value;
      m.postNotice('第一条');
      m.postNotice('第二条', level: NoticeLevel.warning);
      m.postNotice('第三条', level: NoticeLevel.error);
      expect(m.eventSeq.value, base + 3);
      expect(m.hasPendingNotice, isTrue);
      final n1 = m.takeNotice();
      final n2 = m.takeNotice();
      final n3 = m.takeNotice();
      expect(n1?.text, '第一条');
      expect(n1?.level, NoticeLevel.info);
      expect(n2?.text, '第二条');
      expect(n2?.level, NoticeLevel.warning);
      expect(n3?.text, '第三条');
      expect(n3?.level, NoticeLevel.error);
      expect(m.takeNotice(), isNull);
      expect(m.hasPendingNotice, isFalse);
    });

    test('空文案不入队不递增', () {
      final m = AppModel(testing: true);
      final base = m.eventSeq.value;
      m.postNotice('');
      expect(m.eventSeq.value, base);
      expect(m.hasPendingNotice, isFalse);
    });
  });

  group('PDC 引擎真值同步（F2，2026-11-09）', () {
    test('引擎自动关 → 开关同步为关 + warning 通知', () {
      final m = AppModel(testing: true);
      m.pluginManager.setPdc(true);
      expect(m.pluginManager.pdcEnabled, isTrue);
      m.handleMessageForTesting({'evt': 'pluginPdcSync', 'pdc': false});
      expect(m.pluginManager.pdcEnabled, isFalse);
      expect(m.hasPendingNotice, isTrue);
      final n = m.takeNotice();
      expect(n?.level, NoticeLevel.warning);
      expect(n?.text, contains('PDC'));
      expect(n?.text, contains('已自动关闭'));
    });

    test('真值与 UI 一致时不通知；关→开同步也不通知', () {
      final m = AppModel(testing: true);
      m.handleMessageForTesting({'evt': 'pluginPdcSync', 'pdc': false});
      expect(m.pluginManager.pdcEnabled, isFalse);
      expect(m.hasPendingNotice, isFalse);
      m.handleMessageForTesting({'evt': 'pluginPdcSync', 'pdc': true});
      expect(m.pluginManager.pdcEnabled, isTrue);
      expect(m.hasPendingNotice, isFalse);
    });
  });
}
