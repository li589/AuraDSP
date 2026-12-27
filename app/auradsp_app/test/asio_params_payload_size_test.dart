// asio_params_payload_size_test.dart — APP1-64（审查登记 2026-12-12）：
// 虚拟 ASIO 参数块载荷的长度分布测量与超限形态。
//
// AsioParamPublisher.flushAll 把参数镜像序列化成 "id=value;…" 写进
// Local\AuraDSP_AsioDriverParams，载荷上限 8127 字节（载荷区 8192 −
// 头 64 − 终止符 1；v4 块 1048576，字符串槽从偏移 8192 起）。装不下时在
// cap 内最后一个 ';' 处截断，丢的是载荷尾部。
//
// 2026-12-13 修（owner 裁定只改 App 侧，不动驱动契约）：graph.order 从
// 末尾挪到最前——它记的是链里有哪些模块、什么顺序，此前恒第一个被丢，
// DAW 侧继续跑旧链；截断不再无声——被丢的参数点名进日志，每段超限向
// 界面报一次（AsioTruncationRun → asioPayloadTruncated 事件）。驱动逐项
// 解析、不分先后，位置对读者无差别。
//
// 存疑点是「真实镜像到底有多大」。本文件不估算：镜像取自真实的
// replaySessionToEngine 下发清单与真实出厂预设，序列化走真实的
// serializeAsioParamPayload。2026-12-13 实测（cap = 8127）：
//
//   出厂会话回放              155 条   2876 字节（浮点值 float32 展开 3104）
//   出厂预设 13 份，最大                3657 字节（float32 展开 3971）
//   出厂预设并集（效果全开过）193 条   3878 字节
//     + 两套脚本各 56 个滑块           7556 字节（余 571）
//     + 两套脚本各 64 个滑块           8132 字节（超 5）
//   出厂预设 + 两套脚本各 64 个滑块    8225 字节（13 份里 2 份超限）
//   上界：全部数值 schema + 动态族满编 331 条  9026 字节（超 899）
//
// 结论：真实镜像可达上限——两套 Liveprog 脚本同时用满 64 个滑块、会话较
// 满时触发，属于极端但可达的配置。触发后字母序尾部的数值参数不达 DAW
// 侧引擎，graph.order 不在其中，界面有提示。本文件钉住这组事实：出厂
// 预设单独用远低于上限（不会被无关的默认值微调触发），极端配置确实
// 超限，丢弃形态是字母序尾部且不含 graph.order，超限段只报一次。
import 'dart:convert';
import 'dart:typed_data';

import 'package:auradsp_app/core/presets.dart';
import 'package:auradsp_app/core/param_schema.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/engine/audio_isolate.dart';
import 'package:flutter_test/flutter_test.dart';

typedef _Entry = ({bool isFloat, double value});

/// float32 往返：经引擎读回的值在 App 里就是这个形态的 double
/// （0.7 → 0.699999988079071，17 位有效数字，是最长的现实文本）。
double _f32(double v) {
  final list = Float32List(1);
  list[0] = v;
  return list[0];
}

/// 与音频 isolate 的 paramMirror 同构：App 成功下发过的数值参数。
Map<String, _Entry> _mirrorOfSent(AppModel m) => {
      for (final p in m.sentParamsForTesting)
        if (p['cmd'] == 'setParam' && p['id'] is String && p['value'] is num)
          p['id'] as String: (
            isFloat: p['isFloat'] == true,
            value: (p['value'] as num).toDouble(),
          ),
    };

Map<String, _Entry> _longFloats(Map<String, _Entry> mirror) => mirror.map(
      (id, e) => MapEntry(
        id,
        (isFloat: e.isFloat, value: e.isFloat ? _f32(e.value) : e.value),
      ),
    );

/// 两套 Liveprog 脚本各声明 [n] 个滑块时回放的参数。
Map<String, _Entry> _withSliders(Map<String, _Entry> base, int n) => {
      ...base,
      for (var i = 1; i <= n; i++) ...{
        'liveprog.param$i': (isFloat: true, value: _f32(0.7)),
        'liveprogmc.param$i': (isFloat: true, value: _f32(0.7)),
      },
    };

/// 上界：schema 里的全部数值参数 + 动态族满编，长浮点文本。
Map<String, _Entry> _schemaWide() {
  final out = <String, _Entry>{};
  for (final spec in ParamRegistry.allParams) {
    final d = spec.defaultValue;
    if (spec.type == ParamType.float && d is num) {
      out[spec.id] = (isFloat: true, value: _f32(d.toDouble()));
    } else if ((spec.type == ParamType.int32 || spec.type == ParamType.boolean) &&
        d != null) {
      out[spec.id] = (
        isFloat: false,
        value: (d is num ? d : (d == true ? 1 : 0)).toDouble(),
      );
    }
  }
  final dynamic = _withSliders(const {}, 64);
  for (var i = 1; i <= 8; i++) {
    dynamic['input.balance.$i'] = (isFloat: true, value: _f32(0.7));
    dynamic['input.gain.$i'] = (isFloat: true, value: _f32(0.7));
  }
  for (var i = 1; i <= 5; i++) {
    dynamic['stereo.band$i'] = (isFloat: true, value: _f32(0.7));
  }
  out.addAll(dynamic);
  // P2：上界测试要用“MB 开 + 段参数非默认”才能把 56 个 band 键计入载荷；
  // 生产序列化在 MB 关闭/默认值时省略它们（容量保护）。
  out['comp.mb_enable'] = (isFloat: false, value: 1.0);
  for (var b = 1; b <= 7; b++) {
    out['comp.band$b.threshold'] = (isFloat: true, value: _f32(-17.0));
    out['comp.band$b.ratio'] = (isFloat: true, value: _f32(5.0));
    out['comp.band$b.knee'] = (isFloat: true, value: _f32(6.0));
    out['comp.band$b.attack'] = (isFloat: true, value: _f32(0.15));
    out['comp.band$b.release'] = (isFloat: true, value: _f32(0.15));
    out['comp.band$b.enable'] = (isFloat: false, value: 0.0);
    out['comp.band$b.solo'] = (isFloat: false, value: 1.0);
    out['comp.band$b.mute'] = (isFloat: false, value: 1.0);
  }
  // P2 band 参数已改走 comp.bandpack；补足长尾参数保持“上界超 cap”场景。
  for (var i = 1; i <= 40; i++) {
    out['test.pad$i'] = (isFloat: true, value: _f32(1.234567));
  }
  return out;
}

String _idOf(String part) => part.split('=').first;

List<String> _idsOf(String payload) =>
    payload.split(';').map(_idOf).toList();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final cap = asioParamsPayloadCap;
  late List<AuraPreset> presets;
  late List<Map<String, _Entry>> presetMirrors;
  late Map<String, _Entry> replay;
  late String vendorOrder;

  String payloadOf(Map<String, _Entry> mirror) =>
      serializeAsioParamPayload(mirror, {'graph.order': vendorOrder});

  int bytesOf(Map<String, _Entry> mirror) =>
      utf8.encode(payloadOf(mirror)).length;

  setUpAll(() async {
    await PresetLibrary.preloadFactoryAssets();
    final probe = AppModel(testing: true);
    vendorOrder = AppModel.filterVendorOrder(
        probe.graphOrder ?? AppModel.normalizeChainOrder(''));
    probe.dispose();

    final m = AppModel(testing: true);
    await m.replaySessionToEngine();
    replay = _mirrorOfSent(m);
    m.dispose();

    presets = PresetLibrary.listAll();
    presetMirrors = <Map<String, _Entry>>[];
    for (final preset in presets) {
      final pm = AppModel(testing: true);
      pm.loadPreset(preset);
      await pm.replaySessionToEngine();
      presetMirrors.add(_mirrorOfSent(pm));
      pm.dispose();
    }
  });

  test('出厂会话回放与全部出厂预设都远低于上限', () {
    final replayLong = bytesOf(_longFloats(replay));
    var presetMax = 0;
    var presetMaxName = '';
    for (var i = 0; i < presetMirrors.length; i++) {
      final bytes = bytesOf(_longFloats(presetMirrors[i]));
      if (bytes > presetMax) {
        presetMax = bytes;
        presetMaxName = presets[i].name;
      }
    }
    // ignore: avoid_print
    print('APP1-64 cap=$cap；出厂会话回放 ${replay.length} 条 '
        '$replayLong 字节；出厂预设 ${presets.length} 份，float32 展开后最大 '
        '$presetMax 字节（$presetMaxName）');

    expect(replay, isNotEmpty);
    expect(presets, isNotEmpty);
    // 两个阈值都留了一倍以上余量：出厂内容离上限很远，靠近时这里先红。
    expect(replayLong, lessThan(cap ~/ 2), reason: '出厂会话回放的载荷');
    expect(presetMax, lessThan(cap * 6 ~/ 10), reason: '出厂预设的载荷');
  });

  test('触发边界：两套 Liveprog 脚本各用满 64 个滑块时达到并超过上限', () {
    // 全部出厂预设回放过的参数取并集 = 「每个效果都开过一遍」的近似。
    final union = <String, _Entry>{};
    for (final mirror in presetMirrors) {
      union.addAll(mirror);
    }
    final unionLong = _longFloats(union);
    final sweep = <int, int>{
      for (var n = 0; n <= 64; n += 8) n: bytesOf(_withSliders(unionLong, n)),
    };
    // ignore: avoid_print
    print('APP1-64 预设并集 ${unionLong.length} 条，叠加每套脚本 N 个滑块：'
        '$sweep');

    // 滑块线性叠加：并集里已有默认脚本的 liveprog.param1-8，所以从 32 到 40
    // 这一段是干净的两套共 16 条，约 576 字节。
    final perStep = sweep[40]! - sweep[32]!;
    expect(perStep, greaterThan(400), reason: '滑块参数确实计入载荷');
    expect(sweep[32], lessThan(cap), reason: '各 32 个滑块仍在限内');
    // 顶部落在上限附近（实测 8132，超 5）。只钉「贴着上限」，
    // 具体超不超由默认值文本长度决定，不作为断言。
    expect(sweep[64]!, greaterThan(cap - 4 * perStep),
        reason: '各 64 个滑块时载荷应贴着上限');

    // 出厂预配上极端脚本：至少有一份超限（实测 13 份里 2 份）。
    final over = <String>[];
    var maxWithSliders = 0;
    for (var i = 0; i < presetMirrors.length; i++) {
      final bytes = bytesOf(_withSliders(_longFloats(presetMirrors[i]), 64));
      if (bytes > maxWithSliders) maxWithSliders = bytes;
      if (bytes > cap) over.add(presets[i].name);
    }
    // ignore: avoid_print
    print('APP1-64 出厂预设 + 两套脚本各 64 滑块：最大 $maxWithSliders 字节，'
        '超限 ${over.length} 份 $over');
    expect(over, isNotEmpty, reason: '真实出厂预配上极端脚本可达上限');
  });

  test('上界超限：丢弃形态是字母序尾部，graph.order 恒保留', () {
    final wide = _schemaWide();
    final payload = payloadOf(wide);
    final all = utf8.encode(payload);
    final pack = packAsioParamPayload(payload, cap);
    final dropped = pack.dropped;
    // ignore: avoid_print
    print('APP1-64 上界 ${wide.length} 条 ${all.length} 字节，被丢 ${dropped.length} 条：'
        '${dropped.join(',')}');

    // 余量近 900 字节：schema 略有增减不改变「上界超限」这个事实。
    expect(all.length, greaterThan(cap + 400), reason: '上界确实超限');

    // 载荷顺序 = 首位的 graph.order + 字母序的数值参数；截断掉的必是它的尾部。
    final bandIds = wide.keys.where((id) => id.startsWith('comp.band')).toSet();
    final numeric = wide.keys.where((id) => !bandIds.contains(id)).toList()..sort();
    final expectedIds = [
      'graph.order',
      if (wide['comp.mb_enable']?.value == 1.0) 'comp.bandpack',
      ...numeric,
    ];
    expect(_idsOf(payload), expectedIds);
    expect(dropped, numeric.sublist(numeric.length - dropped.length));
    expect(dropped, isNot(contains('graph.order')),
        reason: 'graph.order 排在最前，恒保留');

    // 写进块的字节：以 graph.order 整条开头，留下的每条参数都完整（驱动
    // 按 ';' 切分，半条会被当成坏参数）。
    final kept = utf8.decode(pack.bytes);
    expect(kept.startsWith('graph.order=$vendorOrder;'), isTrue);
    expect(_idsOf(kept), [
      'graph.order',
      if (wide['comp.mb_enable']?.value == 1.0) 'comp.bandpack',
      ...numeric.take(numeric.length - dropped.length),
    ]);
    for (final part in kept.split(';')) {
      expect(part, contains('='), reason: '留下的每条参数都完整');
    }

    // 截断规则不变：与修前内联在 flushAll 的算法（cap 内最后一个 ';'
    // 处截断、不含那个 ';'）逐字节一致——本次只改顺序与提示。
    var end = cap;
    while (end > 0 && all[end] != 0x3B) {
      end--;
    }
    expect(pack.bytes, all.sublist(0, end));
  });

  test('数值部分装得下、加上 graph.order 才超限时，丢的仍是末尾的数值参数', () {
    // 修前 graph.order 追加在末尾：这种形态下它恒被丢，DAW 侧拿不到链。
    final orderEntry = 'graph.order=$vendorOrder';
    final mirror = <String, _Entry>{};
    for (var n = 0;; n++) {
      mirror['zz.param$n'] = (isFloat: true, value: 0.7);
      if (utf8.encode(serializeAsioParamPayload(mirror, const {})).length +
              1 +
              orderEntry.length >
          cap) {
        break;
      }
    }
    final numericBytes =
        utf8.encode(serializeAsioParamPayload(mirror, const {})).length;
    final pack = packAsioParamPayload(
        serializeAsioParamPayload(mirror, {'graph.order': vendorOrder}), cap);
    expect(numericBytes, lessThan(cap), reason: '数值部分自己装得下');
    expect(pack.dropped, isNotEmpty, reason: '加上 graph.order 才超限');
    expect(pack.dropped.last, startsWith('zz.param'),
        reason: '丢的是字母序尾部的数值参数');
    expect(pack.dropped, isNot(contains('graph.order')));
    expect(utf8.decode(pack.bytes).startsWith('$orderEntry;'), isTrue);
  });

  test('装得下时原样返回，dropped 为空', () {
    final payload = 'graph.order=a,b;c=1;d=2.5';
    final pack = packAsioParamPayload(payload, utf8.encode(payload).length);
    expect(utf8.decode(pack.bytes), payload);
    expect(pack.dropped, isEmpty);
  });

  test('cap 内没有任何 ; 时整条丢、写入为空（退化分支）', () {
    // 唯一一条比 cap 还长、且没有分隔符：没有可截断的点，一条完整参数都
    // 保不住（实际载荷里 graph.order 远短于 cap，这条只钉算法本身）。
    final payload = List.filled(cap + 10, 'x').join();
    final pack = packAsioParamPayload(payload, cap);
    expect(pack.bytes, isEmpty);
    expect(pack.dropped, [payload]);
  });

  test('AsioTruncationRun：每段超限只在段首报一次', () {
    final run = AsioTruncationRun();
    expect(run.note(const []), isNull, reason: '一直装得下：什么都不用做');
    expect(run.note(const ['a', 'b'])!.started, isTrue, reason: '段首');
    expect(run.note(const ['a', 'b']), isNull, reason: '段内同集合不重复');
    final grown = run.note(const ['a', 'b', 'c'])!;
    expect(grown.started, isFalse, reason: '段内集合变化：记日志，不再报界面');
    expect(grown.dropped, ['a', 'b', 'c']);
    final fit = run.note(const [])!;
    expect(fit.started, isFalse);
    expect(fit.dropped, isEmpty, reason: '段尾');
    expect(run.note(const []), isNull);
    expect(run.note(const ['a'])!.started, isTrue, reason: '下一段再报');
  });

  test('P2 MB 全 56 段非默认由 bandpack 无损装下', () {
    final mirror = <String, _Entry>{};
    for (var b = 1; b <= 7; b++) {
      mirror['comp.band$b.threshold'] = (isFloat: true, value: _f32(-30.0));
      mirror['comp.band$b.ratio'] = (isFloat: true, value: _f32(5.0));
      mirror['comp.band$b.knee'] = (isFloat: true, value: _f32(6.0));
      mirror['comp.band$b.attack'] = (isFloat: true, value: _f32(0.03));
      mirror['comp.band$b.release'] = (isFloat: true, value: _f32(0.2));
      mirror['comp.band$b.enable'] = (isFloat: false, value: 0.0);
      mirror['comp.band$b.solo'] = (isFloat: false, value: 1.0);
      mirror['comp.band$b.mute'] = (isFloat: false, value: 1.0);
    }
    mirror['comp.mb_enable'] = (isFloat: false, value: 1.0);
    final payload = payloadOf(mirror);
    final packed = packAsioParamPayload(payload, cap);
    expect(packed.dropped, isEmpty, reason: 'bandpack 必须无损装下');
    expect(payload, contains('comp.bandpack='));
    final value = payload.split(';').firstWhere((p) => p.startsWith('comp.bandpack='));
    final fields = value.substring('comp.bandpack='.length).split(',');
    expect(fields, hasLength(56));
    // APP-35（2026-12-20）：此前只数 56 个字段。逐槽核对 band1：阈值/比例/
    // 膝/起始/释放按 4 位小数，使能/独奏/静音按整数——错位或格式漂移会红。
    expect(fields.sublist(0, 8), [
      '-30.0000', '5.0000', '6.0000', '0.0300', '0.2000', '0', '1', '1',
    ]);
  });

  test('P2 bandpack 断言值：段优先、键序固定、缺键补默认（APP-35）', () {
    final mirror = <String, _Entry>{
      'comp.mb_enable': (isFloat: false, value: 1.0),
      'comp.band1.threshold': (isFloat: true, value: _f32(-25.5)),
      'comp.band1.ratio': (isFloat: true, value: 3.0),
      'comp.band3.solo': (isFloat: false, value: 1.0),
      'comp.band7.release': (isFloat: true, value: _f32(0.2)),
    };
    final payload = payloadOf(mirror);
    final pack = payload
        .split(';')
        .firstWhere((p) => p.startsWith('comp.bandpack='));
    final fields = pack.substring('comp.bandpack='.length).split(',');
    const defaults = [
      '-18.0000', '4.0000', '0.0000', '0.1400', '0.1400', '1', '0', '0',
    ];
    List<String> band([Map<int, String> over = const {}]) => [
          for (var k = 0; k < 8; k++) over[k] ?? defaults[k],
        ];
    expect(fields, [
      ...band({0: '-25.5000', 1: '3.0000'}),
      ...band(),
      ...band({6: '1'}),
      ...band(),
      ...band(),
      ...band(),
      ...band({4: '0.2000'}),
    ]);
    // 段优先而非键优先：第 9 个字段是 band2 的阈值默认值，不是 band1 的比例。
    expect(fields[8], '-18.0000');
    // 载荷里只有打包通道；50 个独立 band 键不得再单独出现。
    expect(payload, isNot(contains('comp.band1.threshold=')));
    expect(_idsOf(payload), ['graph.order', 'comp.bandpack', 'comp.mb_enable']);
  });

  test('bandpack 里的非有限值落回默认（APP-37，批 D17）', () {
    // NaN.toInt() 会抛；Infinity 会被写成 "Infinity" 交给驱动当坏参数。
    final mirror = <String, _Entry>{
      'comp.mb_enable': (isFloat: false, value: 1.0),
      'comp.band1.threshold': (isFloat: true, value: double.nan),
      'comp.band1.ratio': (isFloat: true, value: double.infinity),
      'comp.band1.attack': (isFloat: true, value: double.negativeInfinity),
      'comp.band1.enable': (isFloat: false, value: double.nan),
      'comp.band1.solo': (isFloat: false, value: double.infinity),
    };
    final payload = payloadOf(mirror);
    final pack = payload
        .split(';')
        .firstWhere((p) => p.startsWith('comp.bandpack='));
    final fields = pack.substring('comp.bandpack='.length).split(',');
    expect(fields, hasLength(56));
    // band1：阈值 -18、比例 4、膝 0、起始/释放 0.14、使能 1、独奏 0、静音 0。
    expect(fields.sublist(0, 8), [
      '-18.0000', '4.0000', '0.0000', '0.1400', '0.1400', '1', '0', '0',
    ]);
    expect(payload, isNot(contains('NaN')));
    expect(payload, isNot(contains('Infinity')));
  });
}
