// 安装版布局工具定位契约（2026-11-09，V-01/V-03 修复 F1）。
//
// 真机报告的共同根因：app 按源码树相对路径找脚本/工具，安装版是
// 扁平 driver/ 布局 → 全部落空。本测试以源码不变式钉住收口口径：
//   1. 四组工具（VAIO 安装脚本 / ASIO 注册脚本 / APO 配置脚本 /
//      端点探测 exe）一律随包定位（findInstalledFile）优先、
//      源码树（findRepoFile）兜底；
//   2. 随包定位以可执行文件目录为基准（Platform.resolvedExecutable），
//      不依赖 Directory.current；
//   3. 命令按脚本类型分支：随包 VAIO 脚本不传 -Config，随包 ASIO
//      脚本走 -Unregister 开关口径；
//   4. refreshAudioDevices 全程守卫且工具缺失显式报错（F0/V-02）。
import 'dart:io';

import 'package:auradsp_app/core/ports/null_ports.dart';
import 'package:auradsp_app/platform/system/windows_system_tools.dart';
import 'package:flutter_test/flutter_test.dart';

import '_source_guard.dart';

/// 源码不变式读取：锚定包根 + 剥注释（TST2-16），注释里的字样
/// 不再能满足断言，cwd 不同也不会读到错误副本。
String _read(String relPath) => readRepoSource(relPath);

void main() {
  // B3（2026-12-03）：Windows 范式块已迁 state_audio_pipeline.dart；
  // 契约面向「模式/管线源码」整体，拼读两文件，不再绑单文件路径。
  final state =
      '${_read('app/auradsp_app/lib/core/state/state_audio_modes.dart')}\n'
      '${_read('app/auradsp_app/lib/core/state/state_audio_pipeline.dart')}';
  final tools =
      _read('app/auradsp_app/lib/platform/system/windows_system_tools.dart');
  final port = _read('app/auradsp_app/lib/platform/port/windows_system.dart');

  group('随包定位优先于源码树', () {
    test('四组工具的随包候选先于源码树候选出现', () {
      final pairs = <List<String>>[
        ['driver/install_vaio.ps1', '01_vaio_driver/install_driver.ps1'],
        ['driver/register_asio.ps1', '04_asio_driver/register_driver.ps1'],
        ['driver/apo_config.exe', 'out/Release/apo_config.exe'],
        [
          'driver/apo_inspect.exe',
          'windows-drivers/out/Release/apo_inspect.exe'
        ],
      ];
      for (final p in pairs) {
        final bi = state.indexOf(p[0]);
        final ri = state.indexOf(p[1]);
        expect(bi, greaterThanOrEqualTo(0), reason: '缺随包候选 ${p[0]}');
        expect(ri, greaterThanOrEqualTo(0), reason: '缺源码树候选 ${p[1]}');
        expect(bi, lessThan(ri), reason: '${p[0]} 必须先于 ${p[1]} 被查找');
      }
      expect(state, contains('findInstalledFile'));
    });

    test('port 声明 findInstalledFile，实现以可执行文件目录为基准', () {
      expect(port, contains('findInstalledFile'));
      expect(tools, contains('findInstalledFile'));
      expect(tools, contains('Platform.resolvedExecutable'));
    });

    test('APO 工具链零 Python 依赖（2026-11-09 §2.3 方案 A）', () {
      // 真机实证：目标机无 Python 时旧链路（python apo_config.py）
      // 必然失败。钉死 tools 实现不得再以 python 为执行体，且
      // state 定位只认原生 apo_config.exe。
      expect(tools, isNot(contains("'python'")));
      expect(tools, isNot(contains('apo_config.py')));
      expect(state, contains('driver/apo_config.exe'));
    });

    test('非 Windows 实现恒返回 null（定位不泄漏到其它平台）', () {
      expect(const NullWindowsSystem().findInstalledFile(const ['x']), isNull);
      if (!Platform.isWindows) {
        expect(
            const WindowsSystemTools().findInstalledFile(const ['x']), isNull);
      }
    });
  });

  group('命令按脚本类型分支', () {
    test('vaioDriver 带 bundled 分支且 -Config 只在非随包口径拼接', () {
      expect(tools, contains('bool bundled = false'));
      // APP3-02 后提权/非提权共用同一参数表：-Config 受
      // install && !bundled 守卫，随包脚本恒不传。
      expect(tools, contains("if (install && !bundled) ...['-Config', 'Release']"));
    });

    test('随包 ASIO 走 -Unregister 开关口径', () {
      expect(tools, contains("'-Unregister'"));
      expect(tools, contains("if (!register) '-Unregister'"));
    });
  });

  group('V-01 检测状态机（F2）', () {
    test('isolate ready 后自动触发一次 VAIO 检测', () {
      final events =
          _read('app/auradsp_app/lib/core/state/state_events.dart');
      // E1（2026-12-16）拆分后，`case 'ready':` 在分发器（单行转发）与
      // `_onIsoLifecycle`（case 体）各出现一次：取「到下一个 case 为止」
      // 的窗口含 body 的那一处。
      var i = events.indexOf("case 'ready':");
      expect(i, greaterThanOrEqualTo(0));
      while (i >= 0) {
        final next = events.indexOf("\n      case '", i + 1);
        final window =
            events.substring(i, next < 0 ? events.length : next);
        if (window.contains('PlatformProfile.supportsBridges')) {
          expect(window, contains('refreshVaioDetect()'));
          return;
        }
        i = events.indexOf("case 'ready':", i + 1);
      }
      fail('state_events.dart 里没找到含 body 的 case \'ready\' 分支');
    });

    test('驱动行三态：未检测不显示为未安装', () {
      final hw = _read(
          'app/auradsp_app/lib/features/settings/panels/hardware_drivers.dart');
      expect(hw, contains('det.isNotEmpty'));
      expect(hw, contains('l.setVaioUnknown'));
      expect(hw, contains('if (detected && !found)'));
    });

    test('setVaioUnknown 三语齐全', () {
      for (final lang in const ['zh', 'en', 'ja']) {
        final arb = _read('app/auradsp_app/lib/l10n/app_$lang.arb');
        expect(arb, contains('"setVaioUnknown"'), reason: 'app_$lang.arb');
      }
    });
  });

  group('V-03 接线与静默点（F3）', () {
    final sections =
        _read('app/auradsp_app/lib/features/settings/panels/sections.dart');
    final coreState = _read('app/auradsp_app/lib/core/state.dart');

    test('APO 面板刷新 = 端点 detect + 状态查询合并', () {
      expect(sections, contains('model.refreshVaioDetect();'));
      expect(sections, contains('model.checkApoStatus();'));
    });

    test('VB 内部 token 语义化，不直接外显', () {
      expect(sections, contains('_vbNoteText'));
      expect(sections, contains('l.setVbNotEnabled'));
      // 集成订正：token 已泛化为 slug 形正则统一映射（不再逐个
      // 枚举 'no-voicemeeter-remote-dll' 等字面量，该字样现仅在
      // 注释里，剥注释后不存在）。钉映射不变量：bridge-missing
      // 前缀与 slug 形 note 一律映射 setVbNotEnabled，不外显。
      final note = extractBodyAfter(
          sections, 'String _vbNoteText(AppLocalizations l, Object? note)');
      expect(note, contains("startsWith('bridge-missing')"));
      expect(note, contains(r"RegExp(r'^[a-z0-9]+(-[a-z0-9]+)+$')"));
      expect(note, contains('return l.setVbNotEnabled;'));
    });

    test('APO 模式语义说明在面板内明示', () {
      expect(sections, contains('l.apoModeHint'));
    });

    test('静默失败清零：状态查询与 ASIO 注册缺脚本均置错', () {
      // UX 横切批：APO 错误文案入 l10n，钉键名（zh 文案不变）。
      expect(state, contains('lastApoError = l10n.noticeApoStatusQueryFailed'));
      expect(state, contains('未找到 ASIO 注册脚本'));
      expect(state, contains('lastApoError = l10n.noticeApoToolMissing'));
      // 初始化后台探测保持静默，不攒陈旧报错
      expect(coreState, contains('checkApoStatus(silent: true)'));
    });

    test('新词条三语齐全', () {
      for (final lang in const ['zh', 'en', 'ja']) {
        final arb = _read('app/auradsp_app/lib/l10n/app_$lang.arb');
        expect(arb, contains('"setVbNotEnabled"'), reason: lang);
        expect(arb, contains('"apoModeHint"'), reason: lang);
      }
    });
  });

  group('V-04 设备卡信息架构（F5）', () {
    final hw = _read(
        'app/auradsp_app/lib/features/settings/panels/hardware_drivers.dart');
    final ioOut = _read(
        'app/auradsp_app/lib/features/settings/panels/hardware_io_output.dart');
    final sections =
        _read('app/auradsp_app/lib/features/settings/panels/sections.dart');
    final profile =
        _read('app/auradsp_app/lib/platform/platform_profile.dart');

    test('驱动层恒显示自有驱动状态，且不含设置控件（r44：OS 行移系统页）', () {
      expect(profile, contains('get osDisplay'));
      final start = hw.indexOf('class _DriverLayer');
      final end = hw.indexOf('class _AsioClientDriverRow');
      expect(start, greaterThanOrEqualTo(0));
      expect(end, greaterThan(start));
      final layer = hw.substring(start, end);
      // 状态行齐全，且 ASIO Client 设置行已下沉（R4）
      expect(layer, contains('_VaioDriverRow'));
      expect(layer, contains('_VirtualAsioDriverCard'));
      expect(layer, contains('_WasapiDriverRow'));
      expect(layer, isNot(contains('_AsioClientDriverRow(')));
      // 旧的按输入/输出组合裁剪行已消除（R3/R5）
      expect(layer, isNot(contains('pipelineInput ==')));
      expect(layer, isNot(contains('pipelineOutput ==')));
      // 第四十四轮 S2/S3：层内标题行与 OS 行撤下（卡标题代之，
      // OS 显示移至设置-系统引擎卡）
      expect(layer, isNot(contains('driverLayerTitle')));
      expect(layer, isNot(contains('osVersionLabel')));
    });

    test('ASIO Client 设置行落在输出层（R5）', () {
      expect(ioOut, contains('_AsioClientDriverRow(model: model)'));
    });

    test('r44 分卡：I/O 面板不含驱动层，驱动卡在音频页最后', () {
      final tab = _read(
          'app/auradsp_app/lib/features/settings/settings_audio_tab.dart');
      // I/O 面板只承输入/输出（范式分支在面板内）
      expect(sections, contains('class _IoConfigPanel'));
      expect(sections, isNot(contains('_DriverLayer(model: model)')));
      expect(sections, isNot(contains('_PipelineThreeLayerCard')));
      // 音频页顺序：I/O 配置卡在前、驱动卡收尾
      final io = tab.indexOf('_IoConfigPanel(model: model)');
      final drv = tab.indexOf('_DriverLayer(model: model)');
      expect(io, greaterThanOrEqualTo(0));
      expect(drv, greaterThan(io));
      expect(tab, contains('l.ioConfigTitle'));
      expect(tab, contains('l.driverCardTitle'));
    });

    test('注册按钮同行右对齐（R1）', () {
      expect(hw, contains('WrapAlignment.end'));
    });

    test('驱动块版式统一（2026-11-10 用户裁定）：三块与 Linux 面共用 _DriverBlock', () {
      // Windows 三块一律 _DriverBlock（文字左、按钮同行右）
      for (final cls in [
        'class _VaioDriverRow',
        'class _VirtualAsioDriverCard',
        'class _WasapiDriverRow',
      ]) {
        final s = hw.indexOf(cls);
        final e = hw.indexOf('\nclass ', s + 1);
        expect(s, greaterThanOrEqualTo(0), reason: cls);
        expect(hw.substring(s, e < 0 ? hw.length : e),
            contains('return _DriverBlock('),
            reason: cls);
      }
      // ASIO 检测/注销不再有卡底独占行：卡内除 _DriverBlock 的
      // WrapAlignment.end 外不得再出现对齐 Wrap
      final as = hw.indexOf('class _VirtualAsioDriverCard');
      final ae = hw.indexOf('\nclass ', as + 1);
      final card = hw.substring(as, ae < 0 ? hw.length : ae);
      expect(card, isNot(contains('Wrap(')));
      // 按钮顺序（2026-11-10 用户裁定）：注册/注销在左、检测在右；
      // 源码中检测项必须出现在两类动作文案之后。
      final checkIdx = card.indexOf('l.asioStatusCheck');
      expect(checkIdx, greaterThan(card.indexOf('l.setAsioRegisterUac')));
      expect(checkIdx,
          greaterThan(card.indexOf('l.asioDriverActionUnregister')));
      // 统一组件本体在位
      expect(hw, contains('class _DriverBlock extends StatelessWidget'));
      // Linux 同口径（第四十四轮 S2 拆分）：驱动块组独立为
      // _LinuxDriverBlocks（驱动卡）、I/O 行归 _LinuxIoPanel；
      // OS 行已移出（S3 入系统页引擎卡）
      final lp = sections.indexOf('class _LinuxDriverBlocks');
      expect(lp, greaterThanOrEqualTo(0));
      final le = sections.indexOf('\nclass ', lp + 1);
      final linux = sections.substring(lp, le < 0 ? sections.length : le);
      expect(linux, contains('_DriverBlock('));
      expect(linux, isNot(contains('osVersionLabel')));
      expect(sections, contains('class _LinuxIoPanel'));
      expect(sections, isNot(contains('_InfoRow(l.osVersionLabel')));
    });
  });

  group('第六轮项 2：工具结果通道 BOM 容忍', () {
    test('_parseApoJson 先剥 UTF-8 BOM 再过滤 JSON 行', () {
      // 随包 ps1（PS 5.1 Set-Content -Encoding UTF8）写的结果
      // 文件带 BOM；不剥则首行 '{' 过滤恒落空、真实成败被吞。
      expect(tools, contains("text.startsWith('\\uFEFF')"));
    });
  });

  group('第六轮项 3：APO 附加真值与卸载对象', () {
    test('状态含任意端点附加真值，卸载对实际附加端点执行', () {
      // checkApoStatus 维护与所选目标无关的真值字段
      expect(state, contains('apoAnyAttached = installed.isNotEmpty'));
      expect(state, contains('bool _apoEndpointMatches('));
      // detach 先刷新清单、非空时以首个已附加端点为卸载对象，
      // 裁定按被卸端点复核（不用所选目标的 apoAttached）
      final seg = extractBodyAfter(state, 'Future<bool> detachSystemApo');
      expect(seg, contains('apoInstalledEndpoints.isNotEmpty'));
      expect(seg, contains('stillThere'));
      expect(seg, isNot(contains('&& !apoAttached')));
    });

    test('面板状态行三态：目标附加 / 他端点具名 / 未附加', () {
      // sections 变量只在 F5 组闭包内，本组自读。
      final sections =
          _read('app/auradsp_app/lib/features/settings/panels/sections.dart');
      final seg = extractBodyAfter(sections, 'class _SystemApoPanel');
      expect(seg, contains('l.apoAttachedOn(model.apoAttachedName)'));
      expect(seg, contains('model.apoAnyAttached'));
    });
  });

  group('第六轮补装：VAIO 崩溃断路器接线', () {
    test('构造消费标记、干净退出解除、ready 跳过自启并通知', () {
      final core = _read('app/auradsp_app/lib/core/state.dart');
      final events =
          _read('app/auradsp_app/lib/core/state/state_events.dart');
      expect(core, contains('VaioBootGuard.consume(ConfigManager.dataDir)'));
      expect(core, contains('VaioBootGuard.disarm(ConfigManager.dataDir)'));
      expect(core, contains('bool vaioBootGuardTripped = false'));
      expect(events, contains('vaio-guard: skip VAIO autostart once'));
      expect(events, contains('_vaioGuardNoticeShown'));
    });

    test('对账补发受断路器门控，手动进 VAIO 解除并布防', () {
      // state 变量即 state_audio_modes.dart（本文件既有口径）。
      expect(state, contains('vaiomode resend suppressed (breaker)'));
      expect(state, contains('vaioBootGuardTripped = false'));
      expect(state, contains('void _armVaioGuard()'));
      expect(state, contains('void _disarmVaioGuard()'));
    });
  });

  group('V-02 刷新链守卫（F0）', () {
    test('refreshAudioDevices 有埋点且工具缺失显式置错', () {
      expect(state, contains("dbgLog('devices.refresh: start', sync: true)"));
      expect(state, contains('端点探测工具不可用'));
    });

    test('inspectAudioDevices 带超时', () {
      // 集成订正（APP3-25）：超时改为经 _runTool 统一真杀子
      // 进程（旧 Future.timeout 只弃 Future、挂死工具残留）。
      // 钉不变量：inspect 传 10 秒超时，_runTool 超时 sigkill
      // 后 rethrow，异常上抛由调用方置错。
      final inspect = extractBodyAfter(
          tools, 'Future<ProcessResult> inspectAudioDevices(String exePath)');
      expect(inspect, contains('timeout: const Duration(seconds: 10)'));
      final runTool =
          extractBodyAfter(tools, 'Future<ProcessResult> _runTool(');
      expect(runTool, contains('proc.exitCode.timeout(timeout)'));
      expect(runTool, contains('proc.kill(ProcessSignal.sigkill)'));
      expect(runTool, contains('rethrow;'));
    });

    test('刷新链全部埋点保持 sync 形（细审 R-D L9：防节流形静默退化）', () {
      // devices.refresh 全段（state_audio_modes.dart）
      for (final lit in [
        r"dbgLog('devices.refresh: start', sync: true)",
        r"dbgLog('devices.refresh: apo_inspect unavailable', sync: true)",
        r"dbgLog('devices.refresh: inspect exit=${res.exitCode}', sync: true)",
        r"dbgLog('devices.refresh: done n=${items.length}', sync: true)",
        r"dbgLog('devices.refresh: notified', sync: true)",
        r"dbgLog('devices.refresh: no endpoints parsed', sync: true)",
        r"dbgLog('devices.refresh: empty stdout', sync: true)",
        r"dbgLog('devices.refresh: inspect failed', sync: true)",
        r"dbgLog('devices.refresh: error $e', sync: true)",
      ]) {
        expect(state, contains(lit), reason: '缺埋点 $lit');
      }
      // detect 双路 state 发送端（state_vb_asio.dart）
      final vbAsio =
          _read('app/auradsp_app/lib/core/state/state_vb_asio.dart');
      expect(vbAsio,
          contains(r"dbgLog('ui.refreshVaioDetect: send', sync: true)"));
      expect(vbAsio,
          contains(r"dbgLog('ui.refreshAsioDrivers: send', sync: true)"));
      // detect 双路 isolate FFI 前后（audio_isolate.dart）
      final iso = _read('app/auradsp_app/lib/engine/audio_isolate.dart');
      for (final lit in [
        r"dbgLog('vaiodetect: detect begin', sync: true)",
        r"dbgLog('vaiodetect: detect done', sync: true)",
        r"dbgLog('asiodetect: detect begin', sync: true)",
        r"dbgLog('asiodetect: detect done', sync: true)",
      ]) {
        expect(iso, contains(lit), reason: '缺埋点 $lit');
      }
    });
  });

  group('通知组件化接线（④）', () {
    Directory libDir() {
      final d = Directory('${packageRoot().path}/lib');
      if (!d.existsSync()) {
        throw StateError('找不到 lib 目录（${d.path}）');
      }
      return d;
    }

    test('全仓 showSnackBar 只许出现在 NoticeHost', () {
      final offenders = <String>[];
      for (final entity in libDir().listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        // Windows 路径分隔符是反斜杠，先归一再比对白名单，
        // 否则 NoticeHost 自身会被误判为违规（Windows 专属误报）。
        final path = entity.path.replaceAll('\\', '/');
        if (path.endsWith('features/notice_host.dart')) continue;
        if (stripSourceComments(entity.readAsStringSync())
            .contains('showSnackBar(')) {
          offenders.add(entity.path);
        }
      }
      expect(offenders, isEmpty,
          reason: '通知必须经 AppModel.postNotice → NoticeHost 呈现');
    });

    test('PDC 真值同步接线（F2/③）', () {
      final isolate = _read('app/auradsp_app/lib/engine/audio_isolate.dart');
      // Phase 1 把 pluginGetPdcWrap 读取迁到控制面 worker；音频 isolate 仍
      // 负责 pluginPdcSync 事件回推。锚点随迁移落到 worker，保留原断言意图。
      final worker = _read(
          'app/auradsp_app/lib/engine/isolate/audio_control_worker.dart');
      expect('pluginGetPdcWrap'.allMatches(worker).length,
          greaterThanOrEqualTo(2));
      expect(isolate, contains("'pluginPdcSync'"));
      final events = _read('app/auradsp_app/lib/core/state/state_events.dart');
      expect(events, contains("case 'pluginPdcSync':"));
      expect(events, contains('NoticeLevel.warning'));
      final slots =
          _read('app/auradsp_app/lib/core/plugins/plugin_manager_slots.dart');
      expect(slots, contains('syncPdcFromEngine'));
    });

    test('NoticeHost 消费通用队列 + main 挂载点已换', () {
      final host = _read('app/auradsp_app/lib/features/notice_host.dart');
      expect(host, contains('takeNotice()'));
      expect(host, contains('hasPendingNotice'));
      final coreState = _read('app/auradsp_app/lib/core/state.dart');
      expect(coreState, contains('void postNotice('));
      final main = _read('app/auradsp_app/lib/main.dart');
      expect(main, contains('NoticeHost(model: model)'));
      expect(main, isNot(contains('EventBanner(')));
    });
  });
}
