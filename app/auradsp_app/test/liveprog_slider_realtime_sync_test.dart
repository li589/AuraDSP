import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/eel_slider_parser.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/liveprog/sliders/liveprog_sliders_panel.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';

Widget _wrap(Widget child) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('zh'),
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      home: Scaffold(body: child),
    );

/// 条件轮询等待字符串参数下发数到达 [target]（节流补发走真实定时器），
/// 3s 未到达判红并带上实际计数。
Future<void> waitForStrSends(AppModel model, int target) async {
  final deadline = DateTime.now().add(const Duration(seconds: 3));
  while (model.sentStrParamsForTesting.length < target) {
    if (DateTime.now().isAfter(deadline)) {
      fail('节流补发在 3s 内未到达：'
          'sent=${model.sentStrParamsForTesting.length} target=$target');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('EelSliderParser 动态变量匹配与热替换测试', () {
    test('hasVariableAssignment 与 replaceVariableValue 正确识别并替换 EEL2 脚本赋值', () {
      const script = '''
slider1:0<0,18,1{A,B,C}>dPreset
slider2:50<0,100,1>dBassGain
@init
dPreset = 18;
dBassGain = 100;
freq = 60.5;
@sample
spl0 = spl0;
''';

      expect(EelSliderParser.hasVariableAssignment(script, 'dPreset'), isTrue);
      expect(EelSliderParser.hasVariableAssignment(script, 'dBassGain'), isTrue);
      expect(EelSliderParser.hasVariableAssignment(script, 'freq'), isTrue);
      expect(EelSliderParser.hasVariableAssignment(script, 'unknownVar'), isFalse);
      // 词界测试：不应误匹配前缀重合的变量名
      expect(EelSliderParser.hasVariableAssignment(script, 'dPre'), isFalse);

      final replaced1 = EelSliderParser.replaceVariableValue(script, 'dPreset', 3, step: 1.0);
      expect(replaced1, contains('dPreset = 3;'));
      expect(replaced1, isNot(contains('dPreset = 18;')));

      final replaced2 = EelSliderParser.replaceVariableValue(replaced1, 'freq', -12.5, step: 0.1);
      expect(replaced2, contains('freq = -12.5;'));
    });

    test('alignCodeWithSliders 在编译前完成声明默认值与代码硬编码值的全量对齐', () {
      const script = '''
slider1:0<0,18,1{Off,Preset1,Preset2}>dPreset
slider2:50<0,100,1>dBassGain
@init
dPreset = 18;
dBassGain = 100;
@sample
spl0 = spl0;
''';

      final metas = EelSliderParser.parse(script);
      final sliderValues = <int, double>{
        1: 2.0, // 用户或状态恢复为 Preset2
      };

      final aligned = EelSliderParser.alignCodeWithSliders(script, sliderValues, metas);
      // dPreset 应该被对齐为 sliderValues 里的 2
      expect(aligned, contains('dPreset = 2;'));
      // dBassGain 未在 sliderValues 中，应被对齐为 meta.defaultVal (50)
      expect(aligned, contains('dBassGain = 50;'));
      expect(aligned, isNot(contains('dBassGain = 100;')));
    });
  });

  group('AppModel Liveprog 滑块与预设下拉实时生效链路测试', () {
    test('setLiveprogCode 自动对齐代码并注册 lpSliderMetas 与下发命令', () {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);

      const script = '''
slider1:0<0,18,1{Off,Preset1,Preset2}>dPreset
slider2:80<0,100,1>dBassGain
@init
dPreset = 18;
dBassGain = 100;
@sample
spl0 = spl0;
''';

      model.setLiveprogCode(script);

      // 验证 metas 已被记录
      expect(model.lpSliderMetas.containsKey(1), isTrue);
      expect(model.lpSliderMetas.containsKey(2), isTrue);

      // 验证 lpCode 被 alignCodeWithSliders 规范化
      expect(model.lpCode, contains('dPreset = 0;'));
      expect(model.lpCode, contains('dBassGain = 80;'));

      // 验证向测试总线发送了 setParamStr
      expect(
        model.sentStrParamsForTesting.any((p) => p['id'] == 'liveprog.code'),
        isTrue,
      );
    });

    test('离散步进/预设下拉切换时立即触发代码热重载并下发', () {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);

      const script = '''
slider1:0<0,2,1{Flat,Punchy,Deep}>dPreset
@init
dPreset = 0;
@sample
spl0 = spl0;
''';

      model.setLiveprogCode(script);
      final initialSentCount = model.sentStrParamsForTesting.length;

      // 模拟用户下拉选择预设 "Punchy" (index 1)
      final meta = model.lpSliderMetas[1]!;
      model.setLiveprogSliderVal(1, 1.0, meta: meta);

      // 验证模型状态立即更新
      expect(model.lpSliderValues[1], equals(1.0));
      expect(model.lpCode, contains('dPreset = 1;'));

      // APP1-20 后离散取值也走 35ms 节流；这是窗口外的首次取值，前沿照常
      // 立即下发——单次点选下拉与修前无感知差异。
      expect(model.sentStrParamsForTesting.length, equals(initialSentCount + 1));
      // 同时作为 slider1 也会向 engine 参数表下发 setFloat
      expect(
        model.sentParamsForTesting.any((p) => p['id'] == 'liveprog.param1' && p['value'] == 1.0),
        isTrue,
      );
    });

    test('连续滑块调节在 35ms 节流下重载代码并下发', () async {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);

      const script = '''
slider1:0<-12,12,0.1>gain
@init
gain = 0;
@sample
spl0 = spl0;
''';

      model.setLiveprogCode(script);
      final initialSentCount = model.sentStrParamsForTesting.length;

      final meta = model.lpSliderMetas[1]!;
      // 模拟快速拖动滑块
      model.setLiveprogSliderVal(1, 3.5, meta: meta);
      model.setLiveprogSliderVal(1, 6.0, meta: meta);

      // 立即检查：代码中的数值已经及时更新
      expect(model.lpCode, contains('gain = 6;'));

      // TST2-51：条件轮询节流尾部补发（35ms 窗口），带超时判红；
      // 旧版固定等 50ms 后只断言发送计数变大，不验末值。
      // 首值 3.5 立即下发、末值 6.0 经节流补发，共恰好两次。
      final deadline = DateTime.now().add(const Duration(seconds: 3));
      while (model.sentStrParamsForTesting.length < initialSentCount + 2) {
        if (DateTime.now().isAfter(deadline)) {
          fail('节流补发在 3s 内未到达：'
              'sent=${model.sentStrParamsForTesting.length} '
              'initial=$initialSentCount');
        }
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(model.sentStrParamsForTesting.length, initialSentCount + 2);
      expect(
        model.sentStrParamsForTesting.last['len'],
        model.lpCode!.length,
        reason: '末次下发的代码长度与含末值的 lpCode 一致',
      );
      // 参数通道末值精确为 6.0（不是中间值 3.5）。
      final paramSends = model.sentParamsForTesting
          .where((e) => e['id'] == 'liveprog.param1')
          .toList();
      expect(paramSends.last['value'], 6.0);
      expect(model.lpSliderValues[1], 6.0);
    });

    test('APP1-20：enum 下拉窗口内连续取值合并为一次，末值经补发必达', () async {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);

      const script = '''
slider1:0<0,2,1{Flat,Punchy,Deep}>dPreset
@init
dPreset = 0;
@sample
spl0 = spl0;
''';

      model.setLiveprogCode(script);
      final initialSentCount = model.sentStrParamsForTesting.length;
      final meta = model.lpSliderMetas[1]!;

      // 窗口外首次取值：前沿立即下发。
      model.setLiveprogSliderVal(1, 2.0, meta: meta);
      expect(model.sentStrParamsForTesting.length, initialSentCount + 1);
      // 窗口内再连续两次取值：不得各下发一次整段代码（修前每 tick 编译一次）。
      model.setLiveprogSliderVal(1, 1.0, meta: meta);
      model.setLiveprogSliderVal(1, 0.0, meta: meta);
      expect(model.sentStrParamsForTesting.length, initialSentCount + 1,
          reason: '窗口内的离散取值不得立即下发整段代码');
      expect(model.lpCode, contains('dPreset = 0;'),
          reason: '界面状态与 lpCode 即时更新，不经节流');

      await waitForStrSends(model, initialSentCount + 2);
      // 留出远超节流窗口的时间，确认没有第三次下发。
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(model.sentStrParamsForTesting.length, initialSentCount + 2,
          reason: '三次取值合计只应下发两次（前沿 + 尾沿）');
      expect(model.sentStrParamsForTesting.last['len'], model.lpCode!.length,
          reason: '末次下发的必须是含末值的代码');
    });

    test('APP1-20：整数步进滑块连续拖动只按节流下发，末值必达', () async {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);

      const script = '''
slider1:0<0,100,1>dBassGain
@init
dBassGain = 0;
@sample
spl0 = spl0;
''';

      model.setLiveprogCode(script);
      final initialSentCount = model.sentStrParamsForTesting.length;
      final meta = model.lpSliderMetas[1]!;

      // 模拟拖动：同一帧内连续五个 tick。
      for (final v in const [10.0, 20.0, 30.0, 40.0, 50.0]) {
        model.setLiveprogSliderVal(1, v, meta: meta);
      }
      expect(model.lpCode, contains('dBassGain = 50;'));
      expect(model.sentStrParamsForTesting.length, initialSentCount + 1,
          reason: '五个 tick 里只有前沿那一次立即下发');

      await waitForStrSends(model, initialSentCount + 2);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(model.sentStrParamsForTesting.length, initialSentCount + 2,
          reason: '五个 tick 合计两次下发；修前是五次整段代码编译');
      expect(model.sentStrParamsForTesting.last['len'], model.lpCode!.length);
    });

    test('APP1-20：整批离散滑块一起改值（恢复默认的形态）只下发两次', () async {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);

      const script = '''
slider1:0<0,2,1{A,B,C}>mode
slider2:0<0,100,1>amount
slider3:0<0,10,1>count
@init
mode = 0;
amount = 0;
count = 0;
@sample
spl0 = spl0;
''';

      model.setLiveprogCode(script);
      final initialSentCount = model.sentStrParamsForTesting.length;

      // 滑块面板「恢复默认」就是在一次点击里对全部滑块逐个调本方法。
      for (final meta in model.lpSliderMetas.values.toList()) {
        model.setLiveprogSliderVal(meta.index, meta.defaultVal + 1, meta: meta);
      }
      expect(model.sentStrParamsForTesting.length, initialSentCount + 1,
          reason: '整批里只有第一次取值立即下发');

      await waitForStrSends(model, initialSentCount + 2);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(model.sentStrParamsForTesting.length, initialSentCount + 2,
          reason: '三个离散滑块合计两次下发；修前是三次');
      expect(model.lpCode, contains('mode = 1;'));
      expect(model.lpCode, contains('amount = 1;'));
      expect(model.lpCode, contains('count = 1;'));
      expect(model.sentStrParamsForTesting.last['len'], model.lpCode!.length);
    });

    test('APP1-20：应用新代码取消挂起的节流补发，不重复下发', () async {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);

      const script = '''
slider1:0<0,2,1{Flat,Punchy,Deep}>dPreset
@init
dPreset = 0;
@sample
spl0 = spl0;
''';
      // 多一行注释：长度与第一份不同，便于确认末次下发的是哪一份。
      const nextScript = '''
slider1:0<0,2,1{Flat,Punchy,Deep}>dPreset
@init
// second version
dPreset = 0;
@sample
spl0 = spl0;
''';

      model.setLiveprogCode(script);
      final initialSentCount = model.sentStrParamsForTesting.length;
      final meta = model.lpSliderMetas[1]!;

      model.setLiveprogSliderVal(1, 2.0, meta: meta); // 前沿，立即下发
      model.setLiveprogSliderVal(1, 1.0, meta: meta); // 窗口内，补发挂起
      model.setLiveprogCode(nextScript); // 直接下发新代码，并应取消挂起的补发
      expect(model.sentStrParamsForTesting.length, initialSentCount + 2);

      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(model.sentStrParamsForTesting.length, initialSentCount + 2,
          reason: '挂起的补发只会把同一份新代码再编译一次');
      expect(model.sentStrParamsForTesting.last['len'],
          model.lpCode!.length);
      expect(model.lpCode, contains('// second version'));
    });
  });

  group('LiveprogSlidersPanel UI 交互端到端测试', () {
    testWidgets('枚举下拉框选中预设项立即更新代码并通知引擎', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final model = AppModel(testing: true);
      addTearDown(model.dispose);

      const script = '''
slider1:0<0,2,1{Normal,BassBoost,TrebleBoost}>presetMode
@init
presetMode = 0;
@sample
spl0 = spl0;
''';

      model.setLiveprogCode(script);
      final metas = EelSliderParser.parse(script);

      await tester.pumpWidget(_wrap(LiveprogSlidersPanel(
        model: model,
        activeSliders: metas,
      )));
      await tester.pumpAndSettle();

      // 验证界面渲染了预设名与当前选项 Normal
      expect(find.text('Normal'), findsOneWidget);

      // 点击下拉框打开菜单
      await tester.tap(find.text('Normal'));
      await tester.pumpAndSettle();

      // 验证下拉列表项
      expect(find.text('BassBoost'), findsOneWidget);
      expect(find.text('TrebleBoost'), findsOneWidget);

      // 选择 BassBoost
      await tester.tap(find.text('BassBoost').last);
      await tester.pumpAndSettle();

      // 验证模型状态与代码已被同步修改为 1
      expect(model.lpSliderValues[1], equals(1.0));
      expect(model.lpCode, contains('presetMode = 1;'));
      expect(find.text('BassBoost'), findsOneWidget);
    });
  });
}
