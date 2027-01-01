import 'package:auradsp_app/core/audio_modes.dart';
import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/engine/audio_out/pulse_context.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('windows offers exactly the four documented backends', () {
    expect(AudioModes.optionsFor('windows'),
        ['vaio', 'vbcallback', 'sysapo', 'asio']);
  });

  test('android offers six modes (rootless_attach first, round 9 order)', () {
    expect(AudioModes.optionsFor('android'), [
      'rootless_attach',
      'rootless',
      'rootless_shizuku',
      'system_fx',
      'root',
      'root_enhanced',
    ]);
  });

  test('linux offers the duo, macos keeps the tentative trio', () {
    // 2026-12-09 业主裁定：Linux 取消 system（全局音效器无空档），
    // macOS 为未落地占位不动。
    expect(AudioModes.optionsFor('linux'), ['virtual', 'driver']);
    expect(AudioModes.optionsFor('macos'), ['system', 'virtual', 'driver']);
  });

  test('unknown platform falls back to auto', () {
    expect(AudioModes.optionsFor('other'), ['auto']);
    expect(AudioModes.defaultFor('other'), 'auto');
  });

  test('normalize keeps valid ids and repairs unknown ones', () {
    expect(AudioModes.normalize('sysapo', 'windows'), 'sysapo');
    expect(AudioModes.normalize('nope', 'windows'),
        AudioModes.defaultFor('windows'));
    expect(AudioModes.normalize(null, 'android'),
        AudioModes.defaultFor('android'));
  });

  test('defaults are safe per platform', () {
    // 2026-12-29 owner 第一批反馈：Windows 鲜装默认改为管线范式
    // （composeMode 产出 vaio → 进程内 WASAPI-WASAPI 捕获链）。
    expect(AudioModes.defaultFor('windows'), 'vaio');
    expect(AudioModes.defaultFor('android'), 'rootless');
    expect(AudioModes.defaultFor('linux'), 'virtual');
    expect(AudioModes.defaultFor('macos'), 'system');
  });

  test('reconcileMode 收口 Windows 旧默认 sysapo × pipeline 混合态', () {
    // 旧默认鲜装产物：audioMode 归一为 sysapo，类别仍是 pipeline。
    var fix = AudioModes.reconcileMode(
      audioMode: 'sysapo',
      modeCategory: AudioModes.categoryPipeline,
      attachmentMode: AudioModes.attachSysApo,
      pipelineInput: AudioModes.inputWasapi,
      pipelineOutput: AudioModes.outputWasapi,
      os: 'windows',
    );
    expect(fix.audioMode, 'vaio');
    expect(fix.modeCategory, AudioModes.categoryPipeline);

    // 真正的附加范式 sysapo 保持不变。
    fix = AudioModes.reconcileMode(
      audioMode: 'sysapo',
      modeCategory: AudioModes.categoryAttachment,
      attachmentMode: AudioModes.attachSysApo,
      pipelineOutput: AudioModes.outputWasapi,
      os: 'windows',
    );
    expect(fix.audioMode, 'sysapo');
    expect(fix.modeCategory, AudioModes.categoryAttachment);

    // 类别缺失/非法时由 audioMode 推导；管线对含 ASIO 升 ASIO 范式。
    fix = AudioModes.reconcileMode(
      audioMode: 'vbcallback',
      modeCategory: 'bogus',
      attachmentMode: AudioModes.attachVoicemeeterApi,
      os: 'windows',
    );
    expect(fix.audioMode, 'vbcallback');
    expect(fix.modeCategory, AudioModes.categoryAttachment);
    fix = AudioModes.reconcileMode(
      audioMode: 'sysapo',
      modeCategory: AudioModes.categoryPipeline,
      attachmentMode: AudioModes.attachSysApo,
      pipelineInput: AudioModes.inputAsioDriver,
      pipelineOutput: AudioModes.outputWasapi,
      os: 'windows',
    );
    expect(fix.audioMode, 'asio');
    expect(fix.modeCategory, AudioModes.categoryAsio);
    expect(fix.asioFlavor, AudioModes.asioVirtual);

    // 非 Windows 维持原平台模式归一，不参与范式合成。
    fix = AudioModes.reconcileMode(
      audioMode: 'driver',
      modeCategory: AudioModes.categoryPipeline,
      attachmentMode: AudioModes.attachSysApo,
      os: 'linux',
    );
    expect(fix.audioMode, 'driver');
    expect(fix.modeCategory, AudioModes.categoryPlatform);
  });

  test('asio mode is among windows options and normalizes safely', () {
    expect(AudioModes.optionsFor('windows'), contains('asio'));
    expect(AudioModes.normalize('asio', 'windows'), 'asio');
    // 非法值回退平台默认（asio 不会凭空出现）。
    expect(AudioModes.normalize('asio', 'android'),
        AudioModes.defaultFor('android'));
  });

  test('asio bridge config fields default to zero-config start', () {
    final cfg = AppConfig();
    expect(cfg.asioDriver, ''); // '' = 未选择（isolate 内部取清单第一个）
    expect(cfg.asioBufSize, 0); // 0 = 驱动 preferredSize
    expect(cfg.asioOutPair, 0); // ch1/2
  });

  test('asio bridge config fields roundtrip through json', () {
    final cfg = AppConfig(
        asioDriver: 'FL Studio ASIO', asioBufSize: 512, asioOutPair: 1);
    final back = AppConfig.fromJson(cfg.toJson());
    expect(back.asioDriver, 'FL Studio ASIO');
    expect(back.asioBufSize, 512);
    expect(back.asioOutPair, 1);
  });

  test('asio bridge config tolerates legacy json without the new keys', () {
    final back = AppConfig.fromJson({
      'audio': {'sampleRate': 48000, 'audioMode': 'asio'},
    });
    expect(back.audioMode, 'asio');
    expect(back.asioDriver, '');
    expect(back.asioBufSize, 0);
    expect(back.asioOutPair, 0);
  });

  test('ADR-009 two paradigms category inference and composing', () {
    expect(AudioModes.categoryForMode('sysapo'), AudioModes.categoryAttachment);
    expect(AudioModes.categoryForMode('vbcallback'), AudioModes.categoryAttachment);
    expect(AudioModes.categoryForMode('vaio'), AudioModes.categoryPipeline);
    // 2026-11-20 ASIO 重构：'asio' 模式归 ASIO 范式（第三范式）。
    expect(AudioModes.categoryForMode('asio'), AudioModes.categoryAsio);

    expect(
        AudioModes.composeMode(
            category: AudioModes.categoryAttachment,
            attachmentMode: AudioModes.attachSysApo),
        'sysapo');
    expect(
        AudioModes.composeMode(
            category: AudioModes.categoryAttachment,
            attachmentMode: AudioModes.attachVoicemeeterApi),
        'vbcallback');
    expect(
        AudioModes.composeMode(
            category: AudioModes.categoryPipeline,
            pipelineOut: AudioModes.outputAsioClient),
        'asio');
    expect(
        AudioModes.composeMode(
            category: AudioModes.categoryPipeline,
            pipelineOut: AudioModes.outputWasapi),
        'vaio');
    // ASIO 范式恒合成 'asio'（两子形态同模式）。
    expect(
        AudioModes.composeMode(category: AudioModes.categoryAsio),
        'asio');
  });

  test('ASIO paradigm migration matrix (2026-11-20 restructure S1)', () {
    // 存量：管线类别 + 输入 ASIO 驱动（DAW 注入）→ ASIO 范式/virtual。
    var mig = AudioModes.migrateParadigm(
      category: AudioModes.categoryPipeline,
      pipelineInput: AudioModes.inputAsioDriver,
      pipelineOutput: AudioModes.outputWasapi,
    );
    expect(mig.category, AudioModes.categoryAsio);
    expect(mig.flavor, AudioModes.asioVirtual);
    // 存量：管线类别 + 输出 ASIO Client → ASIO 范式/client。
    mig = AudioModes.migrateParadigm(
      category: AudioModes.categoryPipeline,
      pipelineInput: AudioModes.inputWasapi,
      pipelineOutput: AudioModes.outputAsioClient,
    );
    expect(mig.category, AudioModes.categoryAsio);
    expect(mig.flavor, AudioModes.asioClient);
    // 两侧皆 ASIO：输入优先（DAW 注入是主语义）→ virtual。
    mig = AudioModes.migrateParadigm(
      category: AudioModes.categoryPipeline,
      pipelineInput: AudioModes.inputAsioDriver,
      pipelineOutput: AudioModes.outputAsioClient,
    );
    expect(mig.category, AudioModes.categoryAsio);
    expect(mig.flavor, AudioModes.asioVirtual);
    // 已存合法 flavor 优先于推导。
    mig = AudioModes.migrateParadigm(
      category: AudioModes.categoryPipeline,
      pipelineInput: AudioModes.inputAsioDriver,
      pipelineOutput: AudioModes.outputAsioClient,
      asioFlavor: AudioModes.asioClient,
    );
    expect(mig.flavor, AudioModes.asioClient);
    // 非 ASIO 组合：类别不动，flavor 给出推导值（client 缺省）。
    mig = AudioModes.migrateParadigm(
      category: AudioModes.categoryPipeline,
      pipelineInput: AudioModes.inputVaio,
      pipelineOutput: AudioModes.outputWasapi,
    );
    expect(mig.category, AudioModes.categoryPipeline);
    expect(mig.flavor, AudioModes.asioClient);
    // 附加类别即使管线对残留 ASIO 值也不提升（附加不消费管线对）。
    mig = AudioModes.migrateParadigm(
      category: AudioModes.categoryAttachment,
      pipelineInput: AudioModes.inputAsioDriver,
      pipelineOutput: AudioModes.outputAsioClient,
    );
    expect(mig.category, AudioModes.categoryAttachment);
    // 已是 ASIO 范式：保持，非法 flavor 回推导。
    mig = AudioModes.migrateParadigm(
      category: AudioModes.categoryAsio,
      pipelineInput: AudioModes.inputVaio,
      pipelineOutput: AudioModes.outputVaio,
      asioFlavor: 'bogus',
    );
    expect(mig.category, AudioModes.categoryAsio);
    expect(mig.flavor, AudioModes.asioClient);
  });

  test('config load migrates legacy pipeline-ASIO into ASIO paradigm', () {
    final back = AppConfig.fromJson({
      'audio': {
        'audioMode': 'vaio',
        'modeCategory': 'pipeline',
        'pipelineInput': 'asio_driver',
        'pipelineOutput': 'wasapi',
      },
    });
    expect(back.modeCategory, AudioModes.categoryAsio);
    expect(back.asioFlavor, AudioModes.asioVirtual);
    // 新格式往返：asio 类别 + flavor 原样保留。
    final back2 = AppConfig.fromJson(back.toJson());
    expect(back2.modeCategory, AudioModes.categoryAsio);
    expect(back2.asioFlavor, AudioModes.asioVirtual);
    // 普通管线存量不受迁移影响。
    final back3 = AppConfig.fromJson({
      'audio': {
        'audioMode': 'vaio',
        'modeCategory': 'pipeline',
        'pipelineInput': 'vaio',
        'pipelineOutput': 'wasapi',
      },
    });
    expect(back3.modeCategory, AudioModes.categoryPipeline);
  });

  test('Linux two modes (ADR-012 D-5, 2026-12-09 rev): options, normalize, compose', () {
    expect(AudioModes.optionsFor('linux'), ['virtual', 'driver']);
    expect(AudioModes.defaultFor('linux'), 'virtual');
    expect(AudioModes.normalize('virtual', 'linux'), 'virtual');
    expect(AudioModes.normalize('driver', 'linux'), 'driver');
    // 已取消的 system 与 Windows ids 在 Linux 上都非法，归一到默认
    // （业主裁定不做旧配置兼容，normalize 归一即全部处理）。
    expect(AudioModes.normalize('system', 'linux'), 'virtual');
    expect(AudioModes.normalize('vaio', 'linux'), 'virtual');
    expect(AudioModes.normalize(null, 'linux'), 'virtual');
    expect(AudioModes.categoryForMode('virtual'), AudioModes.categoryPlatform);
    expect(AudioModes.categoryForMode('driver'), AudioModes.categoryPlatform);
    // composeMode with os=linux produces each of the two ids directly.
    for (final id in ['virtual', 'driver']) {
      expect(
          AudioModes.composeMode(
              category: AudioModes.categoryPipeline,
              pipelineOut: id,
              os: 'linux'),
          id);
      expect(
          AudioModes.composeMode(
              category: AudioModes.categoryAttachment,
              attachmentMode: id,
              os: 'linux'),
          id);
    }
    // Unknown candidates fall back to the Linux default.
    expect(
        AudioModes.composeMode(
            category: AudioModes.categoryPipeline,
            pipelineOut: 'vaio',
            os: 'linux'),
        'virtual');
  });

  test('Android 模式（B3 + system_fx + rootless_attach）：options, category, compose, normalize', () {
    expect(AudioModes.optionsFor('android'), [
      'rootless_attach',
      'rootless',
      'rootless_shizuku',
      'system_fx',
      'root',
      'root_enhanced',
    ]);
    expect(AudioModes.defaultFor('android'), 'rootless');
    expect(AudioModes.categoryForMode('root'), AudioModes.categoryPlatform);
    expect(AudioModes.categoryForMode('rootless'), AudioModes.categoryPlatform);
    expect(AudioModes.categoryForMode('rootless_attach'),
        AudioModes.categoryPlatform);
    expect(AudioModes.categoryForMode('rootless_shizuku'),
        AudioModes.categoryPlatform);
    expect(AudioModes.categoryForMode('root_enhanced'),
        AudioModes.categoryPlatform);
    expect(AudioModes.categoryForMode('system_fx'),
        AudioModes.categoryPlatform);

    expect(AudioModes.normalize('root', 'android'), 'root');
    expect(AudioModes.normalize('rootless_attach', 'android'),
        'rootless_attach');
    expect(AudioModes.normalize('rootless_shizuku', 'android'),
        'rootless_shizuku');
    expect(AudioModes.normalize('system_fx', 'android'), 'system_fx');
    expect(AudioModes.normalize('root_enhanced', 'android'), 'root_enhanced');
    expect(AudioModes.normalize('vaio', 'android'), 'rootless');
    expect(AudioModes.normalize(null, 'android'), 'rootless');

    for (final id in [
      'root',
      'rootless',
      'rootless_attach',
      'rootless_shizuku',
      'system_fx',
      'root_enhanced',
    ]) {
      expect(
          AudioModes.composeMode(
              category: AudioModes.categoryPlatform,
              attachmentMode: id,
              os: 'android'),
          id);
      expect(
          AudioModes.composeMode(
              category: AudioModes.categoryPipeline,
              pipelineOut: id,
              os: 'android'),
          id);
    }
    expect(
        AudioModes.composeMode(
            category: AudioModes.categoryPipeline,
            pipelineOut: 'vaio',
            os: 'android'),
        'rootless');
  });

  test('loopback source selection prefers sink monitor (snd-aloop)', () {
    const mon = 'alsa_output.platform-snd_aloop.0.analog-stereo.monitor';
    const inp = 'alsa_input.platform-snd_aloop.0.analog-stereo';
    // 2026-11-02 实机：只有同名 sink 的 monitor 能采到回环信号；
    // 两种服务端枚举顺序下都必须稳定选 monitor。
    expect(pickLoopbackSource([mon, inp]), mon);
    expect(pickLoopbackSource([inp, mon]), mon);
    // 无 monitor 时回退到其它 loopback 源（兼容非标准命名）。
    expect(pickLoopbackSource([inp]), inp);
    expect(pickLoopbackSource(['auradsp_virtual.monitor', inp]), inp);
    expect(pickLoopbackSource(['auradsp_virtual.monitor']), isNull);
  });

  group('linuxModeHintId (polish phase 2)', () {
    String hint({
      String mode = 'virtual',
      String note = '',
      bool driverLoaded = false,
      bool captureActive = false,
      bool virtualSinkPresent = false,
      bool defaultIsVirtual = false,
    }) =>
        linuxModeHintId(
          mode: mode,
          note: note,
          driverLoaded: driverLoaded,
          captureActive: captureActive,
          virtualSinkPresent: virtualSinkPresent,
          defaultIsVirtual: defaultIsVirtual,
        );

    test('specific isolate notes win over derived hints', () {
      expect(hint(mode: 'virtual', note: 'virtual-sink-unavailable'),
          'note:virtual-sink-unavailable');
      expect(hint(mode: 'driver', note: 'alsa-capture-unavailable',
          driverLoaded: true), 'note:alsa-capture-unavailable');
      expect(hint(mode: 'virtual', note: 'capture-lost',
          captureActive: false), 'note:capture-lost');
      // 具体 note 优先于反馈告警（先处理失败原因）。
      expect(hint(mode: 'virtual', note: 'pulse-unavailable',
          defaultIsVirtual: true), 'note:pulse-unavailable');
    });

    test('snd-aloop note and missing module map to driver-missing', () {
      expect(hint(mode: 'driver', note: 'snd-aloop-not-loaded'),
          'driver-missing');
      expect(hint(mode: 'driver'), 'driver-missing');
    });

    test('unknown notes fall through to derived hints', () {
      expect(hint(mode: 'virtual', note: 'some-future-note',
          captureActive: true, virtualSinkPresent: true), 'virtual-ready');
    });

    test('feedback warning beats ready, inactive beats ready', () {
      // 默认输出=虚拟 sink：反馈告警优先于就绪指引。
      expect(hint(mode: 'virtual', captureActive: true,
          virtualSinkPresent: true, defaultIsVirtual: true),
          'feedback-warning');
      // sink 在位但采集未建立：报未建立，不报就绪（二期顺序修正）。
      expect(hint(mode: 'virtual', virtualSinkPresent: true),
          'capture-inactive');
    });

    test('output-to-virtual is a soft notice outside virtual mode', () {
      expect(hint(mode: 'driver', driverLoaded: true, captureActive: true,
          defaultIsVirtual: true), 'output-to-virtual');
    });

    test('quiet states produce no hint', () {
      expect(hint(mode: 'driver', driverLoaded: true, captureActive: true),
          '');
      expect(hint(mode: 'virtual', captureActive: true,
          virtualSinkPresent: true), 'virtual-ready');
    });
  });

  group('linuxAlsaLoopbackRisk (2026-12-10)', () {
    bool risk({
      String mode = 'virtual',
      String backend = 'alsa',
      String dev = '',
      bool defaultIsVirtual = true,
    }) =>
        linuxAlsaLoopbackRisk(
          mode: mode,
          backend: backend,
          alsaOutputDevice: dev,
          defaultIsVirtual: defaultIsVirtual,
        );

    test('trap combo: virtual + alsa + unset device + default is virtual',
        () {
      expect(risk(), isTrue);
      // 显式写出 'default' 与留空同义（config 口径 '' -> 'default'）。
      expect(risk(dev: 'default'), isTrue);
      expect(risk(dev: '  default  '), isTrue);
    });

    test('explicit real device breaks the loop', () {
      expect(risk(dev: 'plughw:1,0'), isFalse);
      expect(risk(dev: 'hw:1,0'), isFalse);
    });

    test('no risk when default output is a real device', () {
      expect(risk(defaultIsVirtual: false), isFalse);
    });

    test('pulse backend and driver mode are out of scope', () {
      expect(risk(backend: 'pulse'), isFalse);
      // driver 模式采集走 snd-aloop，与虚拟 sink 不成环。
      expect(risk(mode: 'driver'), isFalse);
    });
  });
  group('ModeCaps（Part I Q0-7 定版）', () {
    test('sysapo: apo processing + file via transit, no mc', () {
      final c = AudioModes.capsFor('sysapo');
      expect(c.pluginProcessing, PluginProcessing.apo);
      expect(c.routeSelector, isFalse);
      // 资源计划 P4：卷积/DDC 经 APO 文件中转后可用（此前为
      // false = 进 APO 模式自动关闭，计划书 Part C 取代之）。
      expect(c.fileEffects, isTrue);
      expect(c.mcScript, isFalse);
    });

    test('vbcallback: local + route selector on（VB 下拉唯一来源）', () {
      final c = AudioModes.capsFor('vbcallback');
      expect(c.pluginProcessing, PluginProcessing.local);
      expect(c.routeSelector, isTrue);
      expect(c.fileEffects, isTrue);
      expect(c.mcScript, isTrue);
      // 存量别名与归一化 id 同表。
      expect(AudioModes.capsFor('voicemeeter_api').routeSelector, isTrue);
    });

    test('vaio/asio/linux duo: local default, no route selector', () {
      for (final m in ['vaio', 'asio', 'virtual', 'driver']) {
        final c = AudioModes.capsFor(m);
        expect(c.pluginProcessing, PluginProcessing.local, reason: m);
        expect(c.routeSelector, isFalse, reason: m);
        expect(c.fileEffects, isTrue, reason: m);
        expect(c.mcScript, isTrue, reason: m);
      }
    });

    test('sysapo 下路线选择器恒关（VB 下拉不出现——钉死）', () {
      // plugins_hero 与频谱仪的 VB 区块都只看 routeSelector；
      // sysapo 为 false 即结构性不渲染，与模式字符串无关。
      expect(AudioModes.capsFor('sysapo').routeSelector, isFalse);
    });

    test('unknown mode falls back to local default', () {
      final c = AudioModes.capsFor('nope');
      expect(c.pluginProcessing, PluginProcessing.local);
      expect(c.fileEffects, isTrue);
    });
  });
}
