// asio_params_payload_size_test.dart — APP1-64（审查登记 2026-12-12）：
// 虚拟 ASIO 参数块载荷的长度分布测量。
//
// 缺口：AsioParamPublisher.flushAll 把参数镜像序列化成 "id=value;…" 写进
// Local\AuraDSP_AsioDriverParams，载荷上限 8127 字节（块 8192 − 头 64 −
// 终止符 1）。超限按字母序在 cap 内最后一个 ';' 处截断：graph.order 追加
// 在末尾，恒最先被丢；状态层无感知，只记一条日志。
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
//   上界：全部数值 schema + 动态族满编 331 条  9026 字节（超 899，丢 38 条）
//
// 结论：真实镜像可达上限——两套 Liveprog 脚本同时用满 64 个滑块、会话较
// 满时触发，属于极端但可达的配置。触发后字母序尾部的参数静默不达 DAW
// 侧引擎，graph.order 恒是第一个被丢的。本文件钉住这组事实：出厂预设
// 单独用远低于上限（不会被无关的默认值微调触发），极端配置确实超限，
// 丢弃形态是字母序尾部。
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
  return out;
}

/// 复刻 flushAll 的截断规则，返回被丢掉的参数 id（按载荷原序）。
List<String> _droppedIds(String payload, int cap) {
  final bytes = utf8.encode(payload);
  if (bytes.length <= cap) return const [];
  var end = cap;
  while (end > 0 && bytes[end] != 0x3B) {
    end--;
  }
  final keptIds = utf8
      .decode(bytes.sublist(0, end))
      .split(';')
      .map((e) => e.split('=').first)
      .toSet();
  return payload
      .split(';')
      .map((e) => e.split('=').first)
      .where((id) => !keptIds.contains(id))
      .toList();
}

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

  test('上界超限，丢弃形态是字母序尾部且 graph.order 恒在其中', () {
    final wide = _schemaWide();
    final payload = payloadOf(wide);
    final bytes = utf8.encode(payload).length;
    final dropped = _droppedIds(payload, cap);
    // ignore: avoid_print
    print('APP1-64 上界 ${wide.length} 条 $bytes 字节，被丢 ${dropped.length} 条，'
        '前几条 ${dropped.take(4).toList()}');

    // 余量近 900 字节：schema 略有增减不改变「上界超限」这个事实。
    expect(bytes, greaterThan(cap + 400), reason: '上界确实超限');

    // 载荷顺序 = 字母序的数值参数 + 末尾的 graph.order；截断掉的必是它的尾部。
    final order = [...wide.keys.toList()..sort(), 'graph.order'];
    expect(payload.split(';').map((e) => e.split('=').first).toList(), order);
    expect(dropped, order.sublist(order.length - dropped.length));
    expect(dropped.last, 'graph.order',
        reason: 'graph.order 追加在末尾，恒是第一个被丢的');
  });
}
