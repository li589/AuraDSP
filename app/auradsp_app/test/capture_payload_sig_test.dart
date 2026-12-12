// APP1-23：捕获链运行中 WASAPI↔VAIO 输出轴切换必须重发载荷。
import 'dart:io';

import 'package:auradsp_app/core/state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('载荷签名区分输出端点与镜像有无', () {
    final wasapi = {
      'cmd': 'capturemode',
      'captureEndpoint': 'cap',
      'loopback': true,
      'outputEndpoint': 'spk',
    };
    final vaio = {...wasapi, 'outputEndpoint': 'vaio-ep'};
    final vaioMirror = {...vaio, 'mirrorEndpoint': 'spk'};
    final vaioMirrorDefault = {...vaio, 'mirrorEndpoint': ''};
    expect(capturePayloadSignature(wasapi),
        isNot(capturePayloadSignature(vaio)));
    expect(capturePayloadSignature(vaio),
        isNot(capturePayloadSignature(vaioMirror)));
    expect(capturePayloadSignature(vaioMirror),
        isNot(capturePayloadSignature(vaioMirrorDefault)));
    // cmd 本身不入签名（capturemode/capturerestart 同载荷同签名）。
    expect(
        capturePayloadSignature({...wasapi, 'cmd': 'capturerestart'}),
        capturePayloadSignature(wasapi));
  });

  test('applyPipelineChain 运行中签名变化走 capturerestart', () {
    final src = File('lib/core/state/state_audio_pipeline.dart')
        .readAsStringSync();
    final start = src.indexOf('void applyPipelineChain()');
    final body = src.substring(start, src.indexOf('void _pipelineDeviceChanged()'));
    expect(body.contains('capturePayloadSignature(payload)'), isTrue);
    expect(body.contains("'capturerestart'"), isTrue,
        reason: 'captureActive 时载荷变化必须重发，否则渲染仍去旧端点');
  });
}
