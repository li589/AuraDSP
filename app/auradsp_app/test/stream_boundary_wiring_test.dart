// stream_boundary_wiring_test.dart — ENG-03 阶段2 Dart 侧接线契约。
//
// auradsp_stream_boundary 清流级粘滞（mx_true_mc_latched /
// upmix_hold），须在新流开始时调用：切源、切模式、切设备。
// 接线分工（防重复发送语义噪）：
//   isolate 内嵌：source 本地路径、capturemode/capturerestart
//     attach、linuxmode applyMode、linuxreopen reopen；
//   state 补发（普通 send，非 _sendVizProducerCommand——边界
//     不清屏、不推进 viz 代际）：桥/APO 模式进出、管线改选落
//     桥链、ASIO 子形态/驱动参数、VAIO 端点/镜像、APO 目标。
// 本测试以源码契约钉住调用点存在与相对顺序（注释已剥，
// 字样在注释里不能满足断言），行为语义由引擎 smoke 覆盖。
import 'package:flutter_test/flutter_test.dart';

import '_source_guard.dart';

String _read(String relPath) => readRepoSource(relPath);

/// [start] 标记到 [end] 标记之间的源码段（不含 end）。
String _segment(String src, String start, String end) {
  final a = src.indexOf(start);
  expect(a, greaterThanOrEqualTo(0), reason: '找不到段首 $start');
  final b = src.indexOf(end, a + start.length);
  expect(b, greaterThan(a), reason: '找不到段尾 $end');
  return src.substring(a, b);
}

void main() {
  final isolate = _read('lib/engine/audio_isolate.dart');
  final modes = _read('lib/core/state/state_audio_modes.dart');
  final pipeline = _read('lib/core/state/state_audio_pipeline.dart');
  final vbAsio = _read('lib/core/state/state_vb_asio.dart');
  final linux = _read('lib/core/state/state_audio_linux.dart');
  const call = 'lib?.streamBoundary?.call(handle)';

  group('ENG-03 isolate 内嵌调用', () {
    test('调用点总数与 handle 空守卫', () {
      // source / capturemode / capturerestart / linuxmode /
      // linuxreopen = 5 处；streamBoundary 命令已转控制 worker（1 处）。
      expect(call.allMatches(isolate).length, 5);
      // 每处调用都带 handle != null 守卫（引擎未建/已毁时不崩）。
      final guarded = RegExp(
        r'handle != null\)?\s*\{?\s*' + RegExp.escape(call),
      );
      expect(guarded.allMatches(isolate).length, 5);
      final worker = _read('lib/engine/isolate/audio_control_worker.dart');
      expect(worker.contains('lib.streamBoundary?.call(handle)'), isTrue);
    });

    test('source 本地路径：kind!=stop、赋值后 playing 回执前', () {
      final seg = _segment(isolate, "case 'source':", "case 'sourceparam':");
      expect(seg, contains("kind != 'stop' && handle != null"));
      final at = seg.indexOf(call);
      expect(
        at,
        greaterThan(seg.indexOf('linuxModes.userSourceStopped()')),
        reason: '本地源赋值完成之后',
      );
      expect(
        at,
        lessThan(seg.lastIndexOf("'evt': 'playing'")),
        reason: 'playing 回执之前',
      );
    });

    test('capturemode / capturerestart attach 后调用', () {
      final cap = _segment(
        isolate,
        "case 'capturemode':",
        "case 'capturerestart':",
      );
      expect(
        cap.indexOf(call),
        greaterThan(cap.indexOf('windowsCapture.attach(')),
      );
      final restart = _segment(
        isolate,
        "case 'capturerestart':",
        "case 'vbmode':",
      );
      expect(
        restart.indexOf(call),
        greaterThan(restart.indexOf('windowsCapture.attach(')),
      );
    });

    test('linuxmode applyMode / linuxreopen reopen 后调用', () {
      final mode = _segment(
        isolate,
        "case 'linuxmode':",
        "case 'linuxstatus':",
      );
      expect(
        mode.indexOf(call),
        greaterThan(mode.indexOf('linuxModes.applyModeAsync(')),
      );
      final reopen = _segment(
        isolate,
        "case 'linuxreopen':",
        "case 'capturemode':",
      );
      expect(reopen.indexOf(call), greaterThan(reopen.indexOf('.reopen(')));
    });

    test("case 'streamBoundary' 在 shutdown 前、转发控制 worker", () {
      final seg = _segment(
        isolate,
        "case 'streamBoundary':",
        "case 'shutdown':",
      );
      expect(seg, contains('unawaited(handleStreamBoundary())'));
      final helper = extractBodyAfter(isolate, 'Future<void> handleStreamBoundary()');
      expect(helper, contains("'op': 'streamBoundary'"));
      expect(
        isolate.indexOf("case 'streamBoundary':"),
        lessThan(isolate.indexOf("case 'shutdown':")),
      );
      final worker = _read('lib/engine/isolate/audio_control_worker.dart');
      expect(worker, contains("op == 'streamBoundary'"));
      expect(worker, contains('lib.streamBoundary?.call(handle)'));
    });
  });

  group('ENG-03 state 侧收口补发', () {
    test('helper 用普通 send、不用 _sendVizProducerCommand', () {
      final body = extractBodyAfter(modes, 'void _sendStreamBoundary()');
      expect(body, contains("send({'cmd': 'streamBoundary'})"));
      for (final src in [modes, pipeline, vbAsio, linux]) {
        expect(
          RegExp(r'_sendVizProducerCommand\(\{[^}]*streamBoundary')
              .hasMatch(src),
          isFalse,
          reason: '边界不清屏/不推进 viz 代际，不得走 viz 生产者通道',
        );
      }
    });

    test('模式收口：setAudioMode 桥/APO 进出补发、capture 链除外', () {
      final body = extractBodyAfter(modes, 'void setAudioMode(String id)');
      expect(body, contains('_sendStreamBoundary()'));
      expect(
        body,
        contains('pipelineChain != PipelineChain.capture'),
        reason: 'capture 链由 capturemode 内嵌覆盖，不重复发',
      );
    });

    test('设备/形态收口补发', () {
      expect(
        extractBodyAfter(pipeline, 'void setAsioFlavor(String flavor)'),
        contains('_sendStreamBoundary()'),
      );
      expect(
        extractBodyAfter(pipeline, 'void setPipelineInput(String inType)'),
        contains('_sendStreamBoundary()'),
      );
      expect(
        extractBodyAfter(pipeline, 'void setPipelineOutput(String outType)'),
        contains('_sendStreamBoundary()'),
      );
      expect(
        extractBodyAfter(
          pipeline,
          'void setPipelineInputEnabled(bool enabled)',
        ),
        contains('_sendStreamBoundary()'),
      );
      expect(
        extractBodyAfter(
          pipeline,
          'void setPipelineOutputEnabled(bool enabled)',
        ),
        contains('_sendStreamBoundary()'),
      );
      expect(
        extractBodyAfter(pipeline, 'void setAsioChainEnabled(bool enabled)'),
        contains('_sendStreamBoundary()'),
      );
      expect(
        extractBodyAfter(
          pipeline,
          'void setApoTargetEndpoint(String endpoint)',
        ),
        contains('_sendStreamBoundary()'),
      );
      expect(
        extractBodyAfter(pipeline, 'void setMonitorMirroring(bool enabled)'),
        contains('_sendStreamBoundary()'),
      );
      expect(
        extractBodyAfter(vbAsio, 'void setVaioOutputEndpoint(String endpoint)'),
        contains('_sendStreamBoundary()'),
      );
      expect(
        extractBodyAfter(vbAsio, 'void _sendAsioRestart()'),
        contains('_sendStreamBoundary()'),
        reason: 'ASIO 驱动/缓冲/输出对三 setter 收口于此',
      );
    });

    test('内嵌已覆盖路径 state 不重复发', () {
      // Linux 换 sink → linuxreopen 内嵌；管线设备改选 →
      // capturerestart 内嵌。state 再发即语义噪。
      expect(
        extractBodyAfter(linux, 'void setLinuxOutputSink(String sink)'),
        isNot(contains('_sendStreamBoundary()')),
      );
      expect(
        extractBodyAfter(
          pipeline,
          'void setPipelineInputDevice(String device)',
        ),
        isNot(contains('_sendStreamBoundary()')),
      );
      expect(
        extractBodyAfter(
          pipeline,
          'void setPipelineOutputDevice(String device)',
        ),
        isNot(contains('_sendStreamBoundary()')),
      );
    });
  });

  test('ENG-03 FFI 可选绑定在位（旧引擎缺失退化）', () {
    final ffi = _read('lib/engine/auradsp_ffi.dart');
    expect(ffi, contains("'auradsp_stream_boundary'"));
    expect(ffi, contains('int Function(Pointer<Void>)? streamBoundary'));
  });
}
