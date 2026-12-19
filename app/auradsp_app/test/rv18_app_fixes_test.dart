// rv18_app_fixes_test.dart — 2026-12-18 新增改动审查 app 分区修复回归
// RV18-APP-02/03/04/06/08/09/10（APP-01/05 在 head_tracker_test）。
import 'dart:io';

import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/core/param_schema.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('RV18-APP-09 撤销通知不被同文去重吞', () {
    test('带 onAction 的同文通知逐条入队，普通同文仍去重', () {
      final m = AppModel(testing: true);
      addTearDown(m.dispose);
      var undos = 0;
      m.postNotice('已替换 3 处', actionLabel: '撤销', onAction: () => undos++);
      m.postNotice('已替换 3 处', actionLabel: '撤销', onAction: () => undos++);
      final n1 = m.takeNotice();
      final n2 = m.takeNotice();
      expect(n1, isNotNull);
      expect(n2, isNotNull, reason: '第二次撤销入口不得被去重吞掉');
      n2!.onAction!.call();
      expect(undos, 1);
      // 普通通知同文去重保持。
      m.postNotice('警告');
      m.postNotice('警告');
      expect(m.takeNotice()?.text, '警告');
      expect(m.takeNotice(), isNull);
    });
  });

  group('RV18-APP-08 MB 段频率对数刻度', () {
    test('compFreq1..7 unit 为 Hz（ValueSlider 据此启用对数刻度）', () {
      for (final spec in ParamRegistry.compFreqs) {
        expect(spec.unit, 'Hz', reason: '${spec.id} 无 Hz 单位则线性刻度');
        expect(spec.min, greaterThan(0));
        expect(spec.max / spec.min, greaterThanOrEqualTo(10));
      }
    });
  });

  group('RV18-APP-02 systemFx comp 参数桥消费', () {
    test('签名覆盖 knee/attack/release，不含豁免的 mix/scHpf', () {
      Map<String, Object?> p({double knee = 0, double mix = 1}) => {
        'freqs': [100.0],
        'gains': [0.0],
        'preampDb': 0.0,
        'bassOn': false,
        'bassGain': 0.0,
        'bassCutoff': 80.0,
        'compOn': true,
        'compThreshold': -18.0,
        'compRatio': 4.0,
        'compKnee': knee,
        'compMix': mix,
        'compAttack': 0.02,
        'compRelease': 0.14,
        'compScHpf': 0.0,
        'compTimeconstant': 0.14,
        'limiterOn': false,
        'limiterThreshold': -1.0,
        'limiterReleaseMs': 60.0,
      };
      expect(systemFxSignature(p()), isNot(systemFxSignature(p(knee: 6))));
      expect(
        systemFxSignature(p()),
        systemFxSignature(p(mix: 0.5)),
        reason: 'mix 已豁免，改它不应触发同步',
      );
    });

    test('Kotlin 桥真读 knee/attack/release（源码契约）', () {
      final kt = File(
        'android/app/src/main/kotlin/com/auradsp/app/SystemFxBridge.kt',
      ).readAsStringSync();
      expect(kt, contains('params["compAttack"]'));
      expect(kt, contains('params["compRelease"]'));
      expect(kt, contains('params["compKnee"]'));
      expect(kt, isNot(contains('20f, // attack ms')));
      expect(kt, isNot(contains('6f, // knee dB')));
    });
  });

  group('RV18-APP-10 守护进程读线程排空', () {
    test('超限后继续读管道（源码契约）', () {
      final java = File('android/daemon/src/com/auradsp/watch/WatchDaemon.java')
          .readAsStringSync();
      expect(java, contains('while ((n = br.read(buf)) >= 0) {'));
      expect(java, isNot(contains('&& total < 65536)')));
      final kt = File(
        'android/app/src/main/kotlin/com/auradsp/app/WatchDaemonClient.kt',
      ).readAsStringSync();
      expect(kt, contains('RV18-APP-10'));
    });
  });

  group('RV18-APP-03/04 HRIR 提交点与回放代际', () {
    late Directory tempDir;
    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('rv18_hrtf_');
      ConfigManager.baseDirOverride = tempDir.path;
    });
    tearDown(() {
      ConfigManager.baseDirOverride = null;
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('hrtfStatus 失败不提交字段、过期回执被忽略', () {
      final m = AppModel(testing: true);
      addTearDown(m.dispose);
      m.hrtfName = 'old';
      m.hrtfCount = 12;
      m.hrtfTaps = 128;
      // 无 pending 时失败回执：count/taps 归零不谎报生效。
      m.handleMessageForTesting({
        'evt': 'hrtfStatus',
        'error': '引擎拒绝',
        'count': 12,
      });
      expect(m.hrtfError, '引擎拒绝');
      expect(m.hrtfCount, 0);
      expect(m.hrtfTaps, 0);
      // 过期代际回执不得改字段。
      m.hrtfCount = 7;
      m.handleMessageForTesting({
        'evt': 'hrtfStatus',
        'gen': 999999,
        'error': '',
        'count': 3,
      });
      expect(m.hrtfCount, 7, reason: '过期 gen 回执必须忽略');
    });

    test('并发回放两次都完成且标志收敛', () async {
      final m = AppModel(testing: true);
      addTearDown(m.dispose);
      final f1 = m.replaySessionToEngine();
      final f2 = m.replaySessionToEngine();
      await Future.wait([f1, f2]);
      // 标志已清：scheduleAutoSave 不再记账（testing 下直接返回，
      // 以再次回放可正常完成为收敛证据）。
      await m.replaySessionToEngine();
    });
  });
}
