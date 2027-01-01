// 第四十一轮（APO 多端点 v2）App 侧契约测试：
// ① 端点 id 的 FNV-1a 哈希与 C++ ApoEndpointProps.h 同算法——
//    向量取 S0 尖刺实测（开发机 Voicemeeter AUX 端点 id 的哈希
//    由原生侧算得 a1c76bcb09ad3503），双侧必须恒等，否则分端点
//    telemetry 块名全部错位。
// ② 第四十二轮 S2：分端点声道覆写已废除——旧 config 的
//    apoEndpointChannels 键加载忽略、保存消失。
// ③ 参数块 v3 布局常量（生成文件）：覆写表偏移 = v2 used bytes
//    （表本体保留休眠，块版本不动）。
import 'package:flutter_test/flutter_test.dart';

import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/engine/apo_param_index.dart';
import 'package:auradsp_app/engine/audio_isolate.dart';

void main() {
  group('第四十一轮：端点哈希与分块名（与原生同算法）', () {
    const vbId = '{0.0.0.00000000}.{4de6de64-cb29-4d51-8fc0-26e25654314d}';
    test('FNV-1a 向量（S0 尖刺原生实测值）', () {
      expect(apoEndpointHash(vbId), 0xa1c76bcb09ad3503);
    });
    test('分块名 = Global 前缀 + 小写 16 位哈希', () {
      expect(apoTelemetryNameFor(vbId),
          'Global\\AuraDSP_ApoTelemetry_a1c76bcb09ad3503');
    });
    test('不同端点哈希不同（基本健全性）', () {
      expect(apoEndpointHash('{0.0.0.00000000}.{3e07aa9a-3203-41a9-8d18-aa5a413c228d}'),
          isNot(apoEndpointHash(vbId)));
    });
  });

  group('第四十二轮 S2：覆写配置键已废除', () {
    test('旧 config 的 apoEndpointChannels 加载忽略、保存消失', () {
      final legacy = AppConfig().toJson();
      (legacy['audio'] as Map<String, dynamic>)['apoEndpointChannels'] = {
        'ep-x': {'mode': 1, 'fill': 1},
      };
      final back = AppConfig.fromJson(legacy);
      final audio = back.toJson()['audio'] as Map<String, dynamic>;
      expect(audio.containsKey('apoEndpointChannels'), isFalse);
    });
  });

  group('第四十一轮立项、第四十七轮升 v4、Task 18 升 v6、Task 1 升 v7、R-G04-1 升 v8、P2 升 v13、deesser.channels 升 v20、稳定槽位升 v22、deesser.threshold@417：参数块布局常量', () {
    test('旧压缩阈值/比率槽保持，P2 追加到 350..399', () {
      expect(kApoParamBlockVersion, 23);
      expect(kApoNumParamCount, 418);
      // v22：数值区按容量预留，字符串区偏移固定，新增参数不再移动字符串。
      expect(kApoValuesCapacity, 480);
      expect(kApoStrMaskBase, kApoValuesCapacity);
      expect(kApoNumParamTypes.length, kApoValuesCapacity);
      expect(kApoBlockStringsOffset,
          kApoBlockValuesOffset + 4 * kApoValuesCapacity);
      expect(kApoNumParamIndex['convolver.enable'], 340);
      expect(kApoNumParamIndex['ddc.enable'], 341);
      expect(kApoNumParamIndex['comp.threshold'], 342);
      expect(kApoNumParamIndex['comp.ratio'], 343);
      expect(kApoNumParamIndex['exciter.even'], 344);
      expect(kApoNumParamIndex['channels.count'], 335);
      expect(kApoNumParamIndex['viz.fftSize'], 339);
      expect(kApoNumParamIndex['comp.sc_hpf'], 349);
      expect(kApoNumParamIndex['comp.mb_enable'], 350);
      expect(kApoNumParamIndex['comp.band7.mute'], 399);
      expect(kApoNumParamIndex['spatial.output'], 400);
      expect(kApoNumParamIndex['spatial.headpitch'], 401);
      expect(kApoNumParamIndex['spatial.headroll'], 402);
      expect(kApoNumParamIndex['spatial.distance'], 403);
      expect(kApoNumParamIndex['spatial.late_send'], 404);
      expect(kApoNumParamIndex['spatial.hrtf'], 405);
      expect(kApoNumParamIndex['channels.layout'], 406);
      expect(kApoNumParamIndex['spatial.motion'], 407);
      expect(kApoNumParamIndex['spatial.motion_speed'], 408);
      expect(kApoNumParamIndex['deesser.channels'], 409);
      expect(kApoNumParamIndex['comp.band1.knee'], 410);
      expect(kApoNumParamIndex['comp.band7.knee'], 416);
      expect(kApoNumParamIndex['deesser.threshold'], 417);
      expect(kApoEpOverrideOffset, 1061888);
      expect(kApoEpOverrideCount, 8);
      expect(kApoEpOverrideEntryBytes, 24);
      expect(kApoBlockUsedBytes, 1062080);
      expect(kApoBlockUsedBytes,
          kApoEpOverrideOffset + kApoEpOverrideCount * kApoEpOverrideEntryBytes);
      expect(kApoBlockUsedBytes, lessThan(kApoBlockMappingBytes));
    });
  });

  group('v22 参数块陈旧判定（publisher 纯函数）', () {
    test('版本不符 / 旧 count 重铺；相同或更大 count 保留', () {
      const localVersion = 23;
      const localCount = 418;
      expect(
        apoParamBlockStale(
          blockVersion: 21,
          blockCount: 417,
          localVersion: localVersion,
          localCount: localCount,
        ),
        isTrue,
      );
      expect(
        apoParamBlockStale(
          blockVersion: 23,
          blockCount: 417,
          localVersion: localVersion,
          localCount: localCount,
        ),
        isTrue,
      );
      expect(
        apoParamBlockStale(
          blockVersion: 23,
          blockCount: 418,
          localVersion: localVersion,
          localCount: localCount,
        ),
        isFalse,
      );
      expect(
        apoParamBlockStale(
          blockVersion: 23,
          blockCount: 419,
          localVersion: localVersion,
          localCount: localCount,
        ),
        isFalse,
      );
    });
  });
}
