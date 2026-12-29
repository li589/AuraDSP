// auto_effective_ch_test.dart — 自动档统一生效值（2026-12-03
// user 裁定，APO 式）：管线 capture/vaio 链在自动档下由状态层
// 算出生效声道 eff = min{输入实际, 输出实际} 并真正下发，选项
// 块「自动协商」文案与主页显示都读 eff；手动值不参与自动档。
//
// 背景（真机实报 + 源码定罪）：此前自动档三个面各算各的——
// isolate 泵按 localEngineChannels 自选（入流宽∩输出宽，实跑
// 7.1）、选项块文案读 channelsCount 镜像（WASAPI 链无人回写、
// 恒停默认 2）、状态层 min 只喂显示钳制与手动派发。显示 2 而
// 实际 7.1，且 min 对引擎宽不生效。
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/settings_page.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:auradsp_app/platform/platform_profile.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const _in = '{0.0.1.00000000}.{aaaaaaa1-0000-0000-0000-000000000001}';
const _out = '{0.0.0.00000000}.{bbbbbbb2-0000-0000-0000-000000000002}';
const _vaioEp = '{0.0.0.00000000}.{ddddddd4-0000-0000-0000-000000000004}';

AppModel _captureModel({required int inCh, required int outCh}) {
  final m = AppModel(testing: true);
  // 显式钉自动档：AppModel 构造会读 ConfigManager 的已存配置，
  // 同文件先行用例 save 过手动档时会把默认值污染成 1。
  m.channelsCountMode = 0;
  m.config.channelsCountMode = 0;
  m.audioMode = 'vaio'; // 管线合成模式 id（链由 in/out 决定）
  m.config.audioMode = 'vaio';
  m.config.modeCategory = 'pipeline';
  m.config.pipelineInput = 'wasapi';
  m.config.pipelineOutput = 'wasapi';
  m.config.pipelineInputDevice = _in;
  m.config.pipelineOutputDevice = _out;
  m.wasapiDevices = [
    AudioDeviceItem(id: _in, name: 'In', isRender: false, ch: inCh),
    AudioDeviceItem(id: _out, name: 'Out', isRender: true, ch: outCh),
  ];
  return m; // channelsCountMode 默认 0 = 自动
}

Widget _app(AppModel model) => MaterialApp(
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      locale: model.locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Scaffold(body: SettingsPage(model: model)),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('自动档统一生效值（Windows 管线）', () {
  test('capture auto: eff = min(in, out), manual value not involved', () {
    final m = _captureModel(inCh: 8, outCh: 6);
    addTearDown(m.dispose);
    expect(m.channelsCountMode, 0);
    expect(m.channelsCount, 2); // 手动镜像停在默认 2
    expect(m.autoEffectiveChannelCount, 6); // eff 取设备 min
    expect(m.displayChannelCount, 6); // 显示合成读 eff，不再读镜像
  });

  test('capture auto: low side wins on input too', () {
    final m = _captureModel(inCh: 2, outCh: 8);
    addTearDown(m.dispose);
    expect(m.autoEffectiveChannelCount, 2);
  });

  test('capture auto: previous manual pick does not cap eff', () {
    final m = _captureModel(inCh: 8, outCh: 8);
    addTearDown(m.dispose);
    m.setChannelsCountMode(1);
    m.setChannelsCount(4);
    m.setChannelsCountMode(0);
    expect(m.autoEffectiveChannelCount, 8); // 不是 4：手动值不参与
  });

  test('vaio auto: VAIO endpoint format enters the min', () {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);
    m.channelsCountMode = 0; // 同 _captureModel：防已存配置污染
    m.config.channelsCountMode = 0;
    m.audioMode = 'vaio';
    m.config.audioMode = 'vaio';
    m.config.modeCategory = 'pipeline';
    m.config.pipelineInput = 'vaio';
    m.config.pipelineOutput = 'vaio';
    m.config.vaioOutputEndpoint = 'Out';
    m.wasapiDevices = const [
      AudioDeviceItem(id: _out, name: 'Out', isRender: true, ch: 8),
      AudioDeviceItem(
          id: _vaioEp,
          name: 'AuraVAIO Virtual Speaker',
          isRender: true,
          ch: 2),
    ];
    expect(m.autoEffectiveChannelCount, 2);
  });

  test('vb auto: 默认 8（未协商），协商 6 后取 6', () {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);
    m.channelsCountMode = 0;
    m.config.channelsCountMode = 0;
    m.audioMode = 'vbcallback';
    m.config.audioMode = 'vbcallback';
    m.config.modeCategory = 'attachment';
    expect(m.autoEffectiveChannelCount, 8);
    m.vbNegotiatedCh = 6;
    expect(m.autoEffectiveChannelCount, 6);
  });

  test('manual mode: no auto eff', () {
    final m = _captureModel(inCh: 8, outCh: 6);
    addTearDown(m.dispose);
    m.setChannelsCountMode(1);
    expect(m.autoEffectiveChannelCount, isNull);
  });

  testWidgets('settings label shows the auto eff, not the stale mirror',
      (tester) async {
    final m = _captureModel(inCh: 8, outCh: 6);
    addTearDown(m.dispose);
    await tester.pumpWidget(_app(m));
    // 定长 pump（不用 pumpAndSettle）：页面自带刷新节拍会让
    // settle 口径下的设备状态漂移，标签判读以首帧合成值为准。
    await tester.pump(const Duration(milliseconds: 200));
    // 文案口径随 S2 平实化（channelCountAutoDesc 现行串为
    // 「自动协商中 · 现在是 N 声道」），断言跟随现行文案。
    expect(find.text('自动协商中 · 现在是 6 声道'), findsWidgets);
    expect(find.text('自动协商中 · 现在是 2 声道'), findsNothing);
  });
  }, skip: PlatformProfile.isWindows ? false : '自动档 eff 为 Windows capture/VAIO 管线语义，非 Windows 不执行');
}
