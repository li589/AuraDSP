import 'dart:io';

import 'package:auradsp_app/core/android_processing_mode.dart';
import 'package:auradsp_app/core/audio_modes.dart';
import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/core/design.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/core/theme.dart';
import 'package:auradsp_app/features/settings_page.dart';
import 'package:auradsp_app/features/widgets.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:auradsp_app/platform/platform_profile.dart';
import 'package:auradsp_app/ui/chrome.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrap(AppModel model, Widget child) => MaterialApp(
      theme: withAuraExtension(ThemeData.dark(), auraDark),
      locale: model.locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Android mode card: 一级 Rootless/Root + 二级 2 列磁贴',
      (tester) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    // 直接置字段绕过平台归一（host 是 windows，Android id 会被折回）。
    model.audioMode = 'rootless';
    model.config.modeCategory = AudioModes.categoryPlatform;
    // Root 前置就绪：磁贴应可选。
    model.androidModeProbe = const ModeProbeResult(
        rootAvailable: true, moduleInstalled: true);

    await tester.pumpWidget(
      _wrap(
        model,
        Builder(builder: (context) => buildAndroidModeCardForTest(context, model)),
      ),
    );
    await tester.pumpAndSettle();

    // 一级选项卡
    expect(find.text('Rootless'), findsOneWidget);
    expect(find.text('Root'), findsOneWidget);
    // 二级：Rootless 分组四个磁贴
    expect(find.text('普通独占'), findsOneWidget);
    expect(find.text('附加'), findsOneWidget);
    expect(find.text('Shizuku'), findsOneWidget);
    expect(find.text('系统全局'), findsOneWidget);
    // 第 9 轮 owner 裁定：附加第一（左上）、普通独占第二（右上）。
    final attachAt = tester.getTopLeft(find.text('附加'));
    final plainAt = tester.getTopLeft(find.text('普通独占'));
    expect(attachAt.dy, closeTo(plainAt.dy, 0.5),
        reason: '附加与普通独占应在同一行');
    expect(attachAt.dx, lessThan(plainAt.dx),
        reason: '附加必须排在普通独占之前');
    expect(find.text('利用通知或闹铃通道独占输出'), findsOneWidget);
    expect(find.text('抓全部应用并逐会话静音原声（免 Shizuku）'), findsOneWidget);
    // 不出现 Windows 专有 ID
    expect(find.textContaining('WASAPI'), findsNothing);
    expect(find.textContaining('ASIO'), findsNothing);
    expect(find.textContaining('Voicemeeter'), findsNothing);
    expect(find.textContaining('System APO'), findsNothing);

    // 切到 Root 分组 → 经典/增强磁贴
    await tester.tap(find.text('Root'));
    await tester.pumpAndSettle();
    expect(find.text('经典'), findsOneWidget);
    expect(find.text('增强'), findsOneWidget);
    expect(find.textContaining('接管全系统声音，装好模块后'), findsOneWidget);

    // 前置就绪时点经典磁贴 → setAudioMode('root') 被调用。host 非
    // Android，归一精确落到本平台默认模式（TST2-52：旧断言只查
    // != rootless，落到任意错误模式也绿）。
    await tester.tap(find.text('经典'));
    await tester.pumpAndSettle();
    expect(
      model.audioMode,
      AudioModes.defaultFor(AudioModes.currentOs()),
      reason: '经典磁贴必须请求 root，host 归一后精确落平台默认',
    );
  });

  testWidgets('Root 分组前置缺失时显示不可用原因', (tester) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.audioMode = 'root';
    // 默认探测全不可用
    await tester.pumpWidget(
      _wrap(
        model,
        Builder(builder: (context) => buildAndroidModeCardForTest(context, model)),
      ),
    );
    await tester.pumpAndSettle();
    // 初始分组跟随当前模式 = Root
    expect(find.text('经典'), findsOneWidget);
    expect(find.textContaining('还没检测到 Root 或系统模块'), findsOneWidget);
  });

  testWidgets('Shizuku 磁贴：已安装未授权仍可选（可进入模式页引导）',
      (tester) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.audioMode = 'rootless';
    model.config.modeCategory = AudioModes.categoryPlatform;
    // 已安装且已启动、尚未授权：磁贴必须可点，不能因未授权禁用。
    model.androidModeProbe = const ModeProbeResult(
        shizukuInstalled: true, shizukuRunning: true, shizukuGranted: false);

    await tester.pumpWidget(
      _wrap(
        model,
        Builder(builder: (context) => buildAndroidModeCardForTest(context, model)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Shizuku'));
    await tester.pumpAndSettle();
    // 已启用：走 _pickMode → setAudioMode（host 归一落到平台默认），
    // 不会弹出「不可用」说明框。
    expect(
      model.audioMode,
      AudioModes.defaultFor(AudioModes.currentOs()),
      reason: '已安装 Shizuku 时磁贴必须可点并提交切换',
    );
    expect(find.text('未检测到 Shizuku，请先安装 Shizuku App'), findsNothing);
  });

  testWidgets('Shizuku 磁贴：未安装保持禁用并提示安装', (tester) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.audioMode = 'rootless';
    model.androidModeProbe = const ModeProbeResult(
        shizukuInstalled: false, shizukuRunning: true, shizukuGranted: true);

    await tester.pumpWidget(
      _wrap(
        model,
        Builder(builder: (context) => buildAndroidModeCardForTest(context, model)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Shizuku'));
    await tester.pumpAndSettle();
    // 禁用：点击只弹安装提示，不切模式。
    expect(find.text('未检测到 Shizuku，请先安装 Shizuku App'), findsOneWidget);
    expect(model.audioMode, 'rootless');
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();
  });

  testWidgets('Shizuku 模式页：已安装未授权时显示请求授权引导', (tester) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.audioMode = 'rootless_shizuku';
    model.androidModeProbe = const ModeProbeResult(
        shizukuInstalled: true, shizukuRunning: true, shizukuGranted: false);

    await tester.pumpWidget(
      _wrap(
        model,
        Builder(builder: (context) => buildAndroidModeCardForTest(context, model)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('尚未授权 AuraDSP 使用 Shizuku'), findsOneWidget);
    expect(find.text('请求授权'), findsOneWidget);
  });

  testWidgets('Android I/O panel and driver blocks show Root/Rootless & USB DAC reservation',
      (tester) async {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.info = EngineInfo(1, 'test', 48000, 2, 256);
    model.androidModeProbe = const ModeProbeResult(moduleInstalled: true);

    await tester.pumpWidget(
      _wrap(
        model,
        Column(
          children: [
            SectionCard(
              title: 'I/O',
              child: buildAndroidIoPanelForTest(model),
            ),
            SectionCard(
              title: 'Driver',
              child: buildAndroidDriverBlocksForTest(model),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('USB DAC 独占直通'), findsNWidgets(2));
    expect(find.text('专有输出通道预留（M-A6 规划）'), findsNWidgets(2));
    expect(find.text('Root 系统模块（Magisk / KSU）'), findsOneWidget);
    expect(find.text('已安装并注册（/vendor/lib64/soundfx）'), findsOneWidget);
    expect(find.text('本地引擎已就绪（可以开始 Rootless 捕获）'), findsOneWidget);
    expect(
      find.textContaining('点底部电源开关'),
      findsOneWidget,
    );
    expect(find.text('Android 引擎'), findsOneWidget);
    expect(find.textContaining('WASAPI'), findsNothing);
    expect(find.textContaining('PulseAudio'), findsNothing);
  });

  test('localBackendState event keeps wasapiError empty and records backend state',
      () {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.handleMessageForTesting({
      'evt': 'localBackendState',
      'state': 'pending-platform-service',
    });
    expect(model.androidBackendState, 'pending-platform-service');
    expect(model.wasapiError, isEmpty);
  });

  /* ---- owner 2026-12-06 裁定 4：采样率/声道「UI 钉死、样式不动、其余诚实」 ----
   *
   * 生产侧判据是 `PlatformProfile.isAndroid`（settings_audio_tab 里传参），
   * 而 flutter test 跑在 host（本机 Windows）上，无法把平台事实改成 Android。
   * 因此卡片把判据做成入参暴露（buildSampleRateCardForTest /
   * buildChannelCardForTest 的 `pinned`，与生产传参一一对应）：本组断言
   * `pinned: true` = Android 钉死态，`pinned: false` = 其余平台回归护栏。
   * 平台判据接线由本组末尾的源码审计钉死传参表达式（TST2-52）。
   */
  group('Android 钉死态：采样率 / 声道（pinned）', () {
    Directory? tempDir;
    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('android_pinned_');
      ConfigManager.baseDirOverride = tempDir!.path;
    });
    tearDown(() {
      ConfigManager.baseDirOverride = null;
      try {
        tempDir?.deleteSync(recursive: true);
      } catch (_) {}
    });

    testWidgets('采样率：三档禁用（onChanged 为空）且恒定显示系统会话在用值',
        (tester) async {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      // Android：无本地设备，info.deviceRate=0 → engineRate 回 48 kHz。
      model.info = EngineInfo(1, 'test', 48000, 0, 256);
      final before = model.config.sampleRate;

      await tester.pumpWidget(
        _wrap(
          model,
          Builder(builder: (context) =>
              buildSampleRateCardForTest(context, model, pinned: true)),
        ),
      );
      await tester.pumpAndSettle();

      final seg = tester.widget<AuraSegmented<int>>(
          find.byType(AuraSegmented<int>));
      // 禁用态：onChanged 为空（AuraSegmented 据此走 hairline/textDim 视觉，
      // 尺寸、字号、分段数量、卡片结构均不变）。
      expect(seg.onChanged, isNull, reason: 'Android 钉死态必须不可调');
      expect(seg.segments.length, 3, reason: '三档照旧在位，不得删档位');
      expect(seg.selected, 48000, reason: '选中位跟随系统实际值（非无效配置值）');
      expect(find.text('44100'), findsOneWidget);
      expect(find.text('48000'), findsOneWidget);
      expect(find.text('96000'), findsOneWidget);

      // 实际值说明恒显（不再要求 engineRate != config.sampleRate）。
      expect(find.textContaining('系统会话在用'), findsOneWidget);
      expect(find.textContaining('48000 Hz'), findsOneWidget);
      expect(find.textContaining('暂时改不了'), findsOneWidget);

      // 点非选中档：不产生任何写入。
      await tester.tap(find.text('96000'));
      await tester.pumpAndSettle();
      expect(model.config.sampleRate, before, reason: '禁用态点击不得改配置');
    });

    testWidgets('采样率：非 Android（pinned=false）三档仍可点，文案逻辑不变',
        (tester) async {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      model.info = EngineInfo(1, 'test', 48000, 2, 256);

      await tester.pumpWidget(
        _wrap(
          model,
          Builder(builder: (context) =>
              buildSampleRateCardForTest(context, model, pinned: false)),
        ),
      );
      await tester.pumpAndSettle();

      final seg = tester.widget<AuraSegmented<int>>(
          find.byType(AuraSegmented<int>));
      expect(seg.onChanged, isNotNull, reason: '非钉死平台保持可调');
      expect(seg.selected, model.config.sampleRate);
      // 钉死态专用文案不得出现在其它平台。
      expect(find.textContaining('系统会话在用'), findsNothing);
    });

    testWidgets('声道：数量与模式两档均禁用 + 两行说明（宽度/HAL）', (tester) async {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      // 新默认（Windows 管线范式）下 displayChannelCount 走管线自动档；
      // 本用例模拟 Android 钉死态，显式置平台范式（与 Android 运行一致）。
      model.audioMode = 'rootless';
      model.config.audioMode = 'rootless';
      model.config.modeCategory = AudioModes.categoryPlatform;
      model.info = EngineInfo(1, 'test', 48000, 0, 256);

      await tester.pumpWidget(
        _wrap(
          model,
          Builder(builder: (context) =>
              buildChannelCardForTest(context, model, pinned: true)),
        ),
      );
      await tester.pumpAndSettle();

      final segs = tester
          .widgetList<AuraSegmented<int>>(find.byType(AuraSegmented<int>))
          .toList();
      expect(segs.length, 2, reason: '数量档 + 模式档，结构不变');
      expect(segs[0].onChanged, isNull, reason: '声道数量档必须不可调');
      expect(segs[1].onChanged, isNull, reason: '声道模式档暂不可调（等 HAL）');
      expect(segs[0].segments.length, 5, reason: '自动/2.0/4.0/5.1/7.1 全部在位');

      // 宽度说明：数量 = displayChannelCount（默认 2）。
      expect(find.textContaining('宽度由系统会话决定'), findsOneWidget);
      expect(find.textContaining('当前 2 声道'), findsOneWidget);
      // 模式说明：等系统级多声道支持落地。
      expect(find.textContaining('系统级多声道支持就绪'), findsOneWidget);
      // 钉死态不再宣称「自动协商中」/「也可手动锁定」。
      expect(find.textContaining('自动协商中'), findsNothing);
      expect(find.textContaining('也可手动锁定'), findsNothing);
      // 填充开关保留（只影响矩阵上混，不改声道数）。
      expect(find.byType(AuraSwitch), findsOneWidget);

      // 点 5.1 / 离散逐声道：均不得写入。
      await tester.tap(find.text('5.1'));
      await tester.tap(find.text('离散逐声道'));
      await tester.pumpAndSettle();
      expect(model.channelsCountMode, 0, reason: '禁用态点击不得改数量档');
      expect(model.channelsMode, 0, reason: '禁用态点击不得改模式档');
    });

    testWidgets('声道：非 Android（pinned=false）两档可调且保留自动协商行',
        (tester) async {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      model.info = EngineInfo(1, 'test', 48000, 2, 256);

      await tester.pumpWidget(
        _wrap(
          model,
          Builder(builder: (context) =>
              buildChannelCardForTest(context, model, pinned: false)),
        ),
      );
      await tester.pumpAndSettle();

      final segs = tester
          .widgetList<AuraSegmented<int>>(find.byType(AuraSegmented<int>))
          .toList();
      expect(segs[0].onChanged, isNotNull);
      expect(segs[1].onChanged, isNotNull);
      expect(find.textContaining('自动协商中'), findsOneWidget);
      expect(find.textContaining('宽度由系统会话决定'), findsNothing);
    });

    test('生产判据接线：两卡 pinned 表达式恒为 PlatformProfile.isAndroid', () {
      // TST2-52：旧用例只断言宿主 isAndroid==false，不读生产传参——
      // 生产写成 pinned:!isAndroid 或写死 true 都绿。host 上无法把
      // 平台事实改成 Android，故审计生产源码的传参表达式本身：
      // 采样率卡与声道卡各一处，且全文件不得出现取反/写死形式。
      final src =
          File('lib/features/settings/settings_audio_tab.dart')
              .readAsStringSync();
      final pinnedArgs =
          RegExp(r'pinned:\s*([^,\n)]+)').allMatches(src).toList();
      // 生产调用点恰两处（采样率/声道）；ForTest 壳的转发是
      // `pinned: pinned`，同样不得取反。
      final production = pinnedArgs
          .map((m) => m.group(1)!.trim())
          .where((expr) => expr != 'pinned')
          .toList();
      expect(
        production,
        <String>[
          'PlatformProfile.isAndroid',
          'PlatformProfile.isAndroid',
        ],
        reason: '两卡生产传参必须恒为 PlatformProfile.isAndroid，'
            '取反或写死都会让 Android 钉死态在真机失效',
      );
      // 宿主事实自检：本机非 Android，上面两处在本机求值均为 false，
      // 与 pinned=false 组的行为断言对应。
      expect(PlatformProfile.isAndroid, isFalse);
    });
  });

  /* ---- P3（2026-12-06）：HAL `session.state` 遥测接进钉死态卡片 ----
   *
   * 真机路径：Root 模式 attach 期间每 ≈480ms 读一次 `session.state`，
   * 解析后写进 model 的只读字段（详见 test/android_session_state_test.dart）。
   * 这里只验「卡片是不是照着这些真实值说话」，因此直接注入遥测
   * （applyRootSessionStateForTesting），不启动轮询。
   */
  group('P3 会话遥测：钉死态卡片的真实值呈现', () {
    Directory? tempDir;
    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('android_session_');
      ConfigManager.baseDirOverride = tempDir!.path;
    });
    tearDown(() {
      ConfigManager.baseDirOverride = null;
      try {
        tempDir?.deleteSync(recursive: true);
      } catch (_) {}
    });

    AppModel rootModel() {
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      // Root 经典模式：遥测只有在 requiresRoot 模式下才被采信。
      model.audioMode = 'root';
      return model;
    }

    testWidgets('采样率卡：pass_through 显示旁通原因 + 会话真实率，回放失败有提示',
        (tester) async {
      final model = rootModel();
      model.applyRootSessionStateForTesting(const AndroidSessionState(
        state: AndroidSessionState.statePassThrough,
        reason: AndroidSessionState.reasonUnsupportedWidth,
        rate: 44100,
        channels: 2,
        mode: 0,
        pinnedGeneration: 7,
        clampedParamCount: 0,
        replayFailed: 2,
      ));

      await tester.pumpWidget(
        _wrap(
          model,
          Builder(builder: (context) =>
              buildSampleRateCardForTest(context, model, pinned: true)),
        ),
      );
      await tester.pumpAndSettle();

      final seg =
          tester.widget<AuraSegmented<int>>(find.byType(AuraSegmented<int>));
      // 三档仍禁用、结构不变；高亮跟随会话真实率（44100 有对应档位）。
      expect(seg.onChanged, isNull);
      expect(seg.segments.length, 3);
      expect(seg.selected, 44100, reason: '选中位跟随会话真值，不谎报 48k');

      // 旁通态必须交代：既不说「暂时改不了」（听着像在正常处理），
      // 也不隐瞒原因。
      expect(find.textContaining('已旁通'), findsOneWidget);
      expect(find.textContaining('这个输出格式还不支持'), findsOneWidget);
      expect(find.textContaining('44100 Hz'), findsOneWidget);
      expect(find.textContaining('系统会话在用'), findsNothing);
      // 回放漏了 2 项参数 → 必须单独提示。
      expect(find.textContaining('2 项参数未回放成功'), findsOneWidget);
    });

    testWidgets('采样率卡：rebuilding 交代按新率重建', (tester) async {
      final model = rootModel();
      model.applyRootSessionStateForTesting(const AndroidSessionState(
        state: AndroidSessionState.stateRebuilding,
        reason: AndroidSessionState.reasonNone,
        rate: 96000,
        channels: 2,
        mode: 0,
        pinnedGeneration: 8,
        clampedParamCount: 0,
        replayFailed: 0,
      ));

      await tester.pumpWidget(
        _wrap(
          model,
          Builder(builder: (context) =>
              buildSampleRateCardForTest(context, model, pinned: true)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('重建'), findsOneWidget);
      expect(find.textContaining('96000 Hz'), findsOneWidget);
      expect(find.textContaining('已旁通'), findsNothing);
      // replayFailed = 0 → 不出现回放提示行。
      expect(find.textContaining('未回放成功'), findsNothing);
    });

    testWidgets('采样率卡：degraded(replay_failed) 不说已旁通，显示未恢复提示',
        (tester) async {
      final model = rootModel();
      model.applyRootSessionStateForTesting(const AndroidSessionState(
        state: AndroidSessionState.stateDegraded,
        reason: AndroidSessionState.reasonReplayFailed,
        rate: 96000,
        channels: 2,
        mode: 0,
        pinnedGeneration: 10,
        clampedParamCount: 0,
        replayFailed: 3,
      ));

      await tester.pumpWidget(
        _wrap(
          model,
          Builder(builder: (context) =>
              buildSampleRateCardForTest(context, model, pinned: true)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('部分参数未恢复'), findsOneWidget);
      expect(find.textContaining('96000 Hz'), findsOneWidget);
      expect(find.textContaining('已旁通'), findsNothing);
      expect(find.textContaining('3 项参数未回放成功'), findsOneWidget);
    });

    testWidgets('声道卡：degraded(replay_failed) 不显示声道原因行',
        (tester) async {
      final model = rootModel();
      model.applyRootSessionStateForTesting(const AndroidSessionState(
        state: AndroidSessionState.stateDegraded,
        reason: AndroidSessionState.reasonReplayFailed,
        rate: 48000,
        channels: 2,
        mode: 0,
        pinnedGeneration: 11,
        clampedParamCount: 0,
        replayFailed: 1,
      ));

      await tester.pumpWidget(
        _wrap(
          model,
          Builder(builder: (context) =>
              buildChannelCardForTest(context, model, pinned: true)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('声道数没生效'), findsNothing);
    });

    testWidgets('声道卡：degraded 时宽度说明附原因；processing 时不多一行',
        (tester) async {
      final model = rootModel();
      model.applyRootSessionStateForTesting(const AndroidSessionState(
        state: AndroidSessionState.stateDegraded,
        reason: AndroidSessionState.reasonGeometryMismatch,
        rate: 48000,
        channels: 2,
        mode: 0,
        pinnedGeneration: 9,
        clampedParamCount: 0,
        replayFailed: 0,
      ));

      await tester.pumpWidget(
        _wrap(
          model,
          Builder(builder: (context) =>
              buildChannelCardForTest(context, model, pinned: true)),
        ),
      );
      await tester.pumpAndSettle();

      // 宽度取会话真值（2 声道），并交代「为什么没生效」。
      expect(find.textContaining('宽度由系统会话决定'), findsOneWidget);
      expect(find.textContaining('当前 2 声道'), findsOneWidget);
      expect(find.textContaining('声道数没生效'), findsOneWidget);
      expect(find.textContaining('声道数不能直接改（要重建会话）'), findsOneWidget);

      // 会话报 processing（正常处理）→ 不该冒出一行「声道数没生效」。
      model.applyRootSessionStateForTesting(const AndroidSessionState(
        state: AndroidSessionState.stateProcessing,
        reason: AndroidSessionState.reasonNone,
        rate: 48000,
        channels: 6,
        mode: 1,
        pinnedGeneration: 10,
        clampedParamCount: 0,
        replayFailed: 0,
      ));
      // 卡片是无状态构建函数（production 由设置页整体 listen 重建），
      // 测试里重 pump 才能反映新遥测。
      await tester.pumpWidget(
        _wrap(
          model,
          Builder(builder: (context) =>
              buildChannelCardForTest(context, model, pinned: true)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('声道数没生效'), findsNothing);
      // 宽度跟着会话变（6 声道），不是配置里的旧值。
      expect(find.textContaining('当前 6 声道'), findsOneWidget);
    });
  });
}
