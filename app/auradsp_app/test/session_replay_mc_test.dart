// APP1-07：会话回放补齐多声道 LiveProg、exciter.even、stereo.bandUsed
// 关闭态与 conv/ddc/arbmag 的显式关闭下发。
//
// 背景：replaySessionToEngine 是手写清单（不遍历 spec）。旧清单只回放
// 立体声 lpCode/lpEnabled/lpParams 与 exciter 三项；lpMc* 与 exciterEven
// 全仓零命中，stereo.bandUsed 只在 true 时下发，conv/ddc/arbmag 的
// enable 只在资源非空时下发。重启后引擎停在默认值与 UI 镜像分叉。
import 'dart:async';
import 'dart:isolate';

import 'package:auradsp_app/core/state.dart';
import 'package:flutter_test/flutter_test.dart';

class _IsoCommands {
  final ReceivePort _port = ReceivePort();
  final List<Map<String, dynamic>> sent = [];
  late final StreamSubscription<dynamic> _subscription;

  _IsoCommands(AppModel model) {
    _subscription = _port.listen((raw) {
      if (raw is Map) sent.add(Map<String, dynamic>.from(raw));
    });
    model.handleMessageForTesting({'evt': 'isoReady', 'port': _port.sendPort});
  }

  Future<void> flush() => Future<void>.delayed(Duration.zero);

  Future<void> close() async {
    await _subscription.cancel();
    _port.close();
  }

  Map<String, dynamic>? lastParam(String id) {
    for (final command in sent.reversed) {
      if (command['cmd'] == 'setParam' && command['id'] == id) return command;
    }
    return null;
  }

  Map<String, dynamic>? lastParamStr(String id) {
    for (final command in sent.reversed) {
      if (command['cmd'] == 'setParamStr' && command['id'] == id) return command;
    }
    return null;
  }
}

void main() {
  test('APP1-07 回放多声道 LiveProg 代码/开关/滑块', () async {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);
    final commands = _IsoCommands(m);
    addTearDown(commands.close);

    m.lpMcCode = '@init\nx = 0;\n@sample\nx = x + 1;\n';
    m.lpMcEnabled = true;
    m.lpMcParams[0] = 0.25;
    m.lpMcParams[2] = 0.5;

    await m.replaySessionToEngine();
    await commands.flush();

    expect(commands.lastParamStr('liveprogmc.code')?['text'],
        contains('x = x + 1'));
    expect(commands.lastParam('liveprogmc.enable')?['value'], 1);
    expect(commands.lastParam('liveprogmc.param1')?['value'], 0.25);
    expect(commands.lastParam('liveprogmc.param3')?['value'], 0.5);
  });

  test('APP1-07 回放 exciter.even 与 stereo.bandUsed 关闭态', () async {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);
    final commands = _IsoCommands(m);
    addTearDown(commands.close);

    m.exciterEven = 0.4;
    m.stereoBandUsed = false;

    await m.replaySessionToEngine();
    await commands.flush();

    expect(commands.lastParam('exciter.even')?['value'], closeTo(0.4, 1e-9));
    expect(commands.lastParam('stereo.bandUsed')?['value'], 0);
  });

  test('APP1-07 资源缺失或关闭时显式下发 enable=0', () async {
    final m = AppModel(testing: true);
    addTearDown(m.dispose);
    final commands = _IsoCommands(m);
    addTearDown(commands.close);

    // 镜像里残留「开」但资源路径为空：必须显式关闭，不能让引擎停在默认。
    m.convIrPath = '';
    m.convEnabled = true;
    m.ddcPath = '';
    m.ddcOn = true;
    m.arbmagString = '';
    m.arbmagOn = true;

    await m.replaySessionToEngine();
    await commands.flush();

    expect(commands.lastParam('convolver.enable')?['value'], 0);
    expect(commands.lastParam('ddc.enable')?['value'], 0);
    expect(commands.lastParam('arbmag.enable')?['value'], 0);
  });
}
