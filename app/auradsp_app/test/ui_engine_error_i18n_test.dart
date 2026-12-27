import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/engine_error_map.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/liveprog_page.dart';
import 'package:auradsp_app/features/notice_host.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '_source_guard.dart';

/// B-2（计划 D2 §4.3）：引擎错误展示层本地化 + 脱敏验收。
/// - token 命中 → 三语词条；detail（含 gate.maxFileMb 等内部名）整体丢弃；
/// - token 未命中 → scrub 兜底（内部名/盘符抹除），EEL 原文透传；
/// - NoticeHost 横幅显示本地化文案而非英文原文。

Map<String, dynamic> _guardMsg(String id, String msg) =>
    {'evt': 'paramResult', 'id': id, 'rc': -1, 'msg': msg};

Widget _wrap(Widget child) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('zh'),
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      home: Scaffold(body: child),
    );

Future<AppLocalizations> _zh() =>
    AppLocalizations.delegate.load(const Locale('zh'));

Future<AppLocalizations> _en() =>
    AppLocalizations.delegate.load(const Locale('en'));

void main() {
  group('engine_error_map 本地化与脱敏', () {
    test('token 命中：detail 丢弃 + 中文词条（内部配置名不泄露）', () async {
      final l = await _zh();
      final out = localizeEngineError(
          'convolver.ir: file too large (exceeds configured gate.maxFileMb)', l);
      expect(out, 'convolver.ir: 文件大小超出限制');
      expect(out.contains('gate.maxFileMb'), isFalse);
      expect(out.contains('exceeds'), isFalse);
    });

    test('全部 14 token 在 zh/en 均被翻译（非原文、非空）', () async {
      final zh = await _zh();
      final en = await _en();
      for (final tok in kEngineReasonTokens) {
        final raw = 'eq.curve: $tok (detail)';
        final z = localizeEngineError(raw, zh);
        final e = localizeEngineError(raw, en);
        expect(z, isNot(equals(raw)), reason: '$tok 在 zh 未翻译');
        expect(e, isNot(equals(raw)), reason: '$tok 在 en 未翻译');
        expect(z.length, greaterThan(3));
        expect(e.length, greaterThan(3));
      }
    });

    test('token 未命中：EEL 原文透传 / 内部名脱敏 / 空串保空', () async {
      final l = await _zh();
      expect(localizeEngineError('Syntax error at @init section', l),
          'Syntax error at @init section');
      expect(localizeEngineError('', l), '');
      final scrubbed = localizeEngineError(
          'convolver.ir: future reason (see C:\\data\\gate.maxFileMb file)', l);
      expect(scrubbed.contains('gate.maxFileMb'), isFalse);
      expect(scrubbed.contains(r'C:\data'), isFalse);
      expect(scrubbed.isNotEmpty, isTrue);
    });
  });

  group('NoticeHost 横幅本地化', () {
    testWidgets('guard 拒绝显示中文词条而非英文原文', (tester) async {
      final model = AppModel(testing: true);
      await tester.pumpWidget(_wrap(NoticeHost(model: model)));
      model.handleMessageForTesting(_guardMsg('convolver.ir',
          'convolver.ir: file too large (exceeds configured gate.maxFileMb)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('convolver.ir: 文件大小超出限制'), findsOneWidget);
      expect(find.textContaining('gate.maxFileMb'), findsNothing);
      expect(find.textContaining('file too large'), findsNothing);
    });

    testWidgets('error 事件同样本地化', (tester) async {
      final model = AppModel(testing: true);
      await tester.pumpWidget(_wrap(NoticeHost(model: model)));
      model.handleMessageForTesting({
        'evt': 'error',
        'msg': 'viz.fftSize: out of range (power of two within [1024, 8192])',
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('viz.fftSize: 数值超出允许范围'), findsOneWidget);
      expect(find.textContaining('power of two'), findsNothing);
    });
  });

  group('APP2-23 Liveprog 状态胶囊的原文第二行也脱敏（2026-12-20）', () {
    test('scrubEngineError：盘符路径与含内部配置名的括注被抹除', () {
      final out = scrubEngineError(
          'compile failed (see C:\\data\\gate.maxFileMb) at D:\\presets\\x.eel:12');
      expect(out.contains(r'C:\data'), isFalse);
      expect(out.contains('gate.maxFileMb'), isFalse);
      expect(out.contains(r'D:\presets'), isFalse);
      expect(out, contains('compile failed'));
      expect(out, isNot(contains(r'\')), reason: '路径分隔符不得残留');
    });

    test('失败胶囊的第二行经 scrubEngineError 后才传入，没有任何胶囊直显原文', () {
      final src = readRepoSource('lib/features/liveprog_page.dart');
      // 2026-12-27：失败胶囊的第 4 个参数由字面量 t 改成表达式（结构化文案 +
      // 运行旧代码括注），匹配不再钉死参数形状，只钉「图标 → … err: … );」
      // 这一段；脱敏要求本身不变。
      final failed = RegExp(r'Icons\.error_outline_rounded,\s*[^;]*?err:\s*'
              r'([^;]+?)\);')
          .firstMatch(src);
      expect(failed, isNotNull, reason: '找不到编译失败胶囊的构造');
      expect(failed![1], contains('scrubEngineError('),
          reason: '原文第二行必须先脱敏（内部配置名/盘符路径不得直达界面）');
      for (final m in RegExp(r'\berr:\s*([^,;)]+)').allMatches(src)) {
        expect(m[1]!.trim(), isNot(anyOf('err', '_tError')),
            reason: '不得把引擎原文原样塞进胶囊第二行');
      }
    });

    testWidgets('失败胶囊在界面上不出现盘符路径与内部配置名（行为级，不依赖调用形状）',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final l = await _zh();

      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      const code = '@init\nx = 1;\n@sample\nspl0 *= x;\n';
      model.lpStatus = -1;
      model.lpCode = code;
      model.lpDraftCode = code;
      final raw = 'Syntax error at D:\\presets\\x.eel:12 (see C:\\data\\gate.maxFileMb)';
      model.lpError = raw;
      await tester.pumpWidget(_wrap(LiveprogPage(model: model)));
      await tester.pumpAndSettle();

      // 胶囊确实处于失败态，第二行是脱敏后的原文（EEL 原文透传）。
      final scrubbed = scrubEngineError(raw);
      expect(scrubbed, contains('Syntax error'));
      expect(scrubbed, isNot(contains(r'\')));
      expect(scrubbed, isNotEmpty);
      expect(find.textContaining(l.lpStatusError), findsWidgets);
      expect(find.textContaining(scrubbed), findsOneWidget);
      expect(find.textContaining('gate.maxFileMb'), findsNothing);
      expect(find.textContaining(r'C:\data'), findsNothing);
      expect(find.textContaining(r'D:\presets'), findsNothing);
    });
  });
}
