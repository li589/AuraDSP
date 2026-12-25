// backend_switch_test.dart — D4-a 门禁：后端互斥切换不允许静默双开。
//
// 缺陷（审查 D4-a）：三处后端切换（VB / ASIO / VAIO）都是
//     try { wasapi?.stop(); } catch (_) {}
//     source = null; <mode>Active = true;
// 「停不下来」与「停下来了」在控制流上完全等价 → 旧后端还在出声，新后端已起来
// → 两路同时出声（真实双声/梳状），而且日志里一个字都没有。
// 更底层：`WasapiOut.stop()` 丢弃 `IAudioClient::Stop` 的 HRESULT 并无条件把
// `started` 清零，连"其实还在跑"这个事实都没留下。
//
// 本测试两层：
//   [A] runHandover 的失败语义（纯逻辑）：停旧失败 → 必须回滚新后端 + 返回失败；
//       停旧成功 → 不得回滚。
//   [B] 源码不变式：三处切换点走 runHandover（不再有裸 catch 包 stop）、
//       WasapiOut.start/stop 检查 HRESULT、恢复 WASAPI 失败要上报。
import 'package:auradsp_app/engine/backend_switch.dart';
import 'package:flutter_test/flutter_test.dart';

import '_source_guard.dart';

/// 源码不变式读取：锚定包根 + 剥注释（TST2-16）。注释/死代码里的
/// 字样不再能满足断言，cwd 不同也不会读到错误副本。
String _read(String relPath) => readRepoSource(relPath);

void main() {
  group('Part A runHandover 失败语义', () {
    test('停旧成功：不回滚，结果为 ok', () {
      var halted = 0;
      var rolledBack = 0;
      final errs = <String>[];
      final r = runHandover(
        haltOld: () => halted++,
        rollbackNew: () => rolledBack++,
        onError: errs.add,
      );
      expect(r.ok, isTrue);
      expect(r.reason, isEmpty);
      expect(halted, 1);
      expect(rolledBack, 0, reason: '成功路径不得回滚新后端');
      expect(errs, isEmpty);
    });

    test('停旧失败：必须回滚新后端、返回失败并带原因', () {
      var rolledBack = 0;
      final errs = <String>[];
      final r = runHandover(
        haltOld: () => throw StateError('WASAPI Stop failed hr=0x80070005'),
        rollbackNew: () => rolledBack++,
        onError: errs.add,
      );
      expect(r.ok, isFalse);
      expect(
        r.reason,
        contains('WASAPI Stop failed'),
        reason: '原因要能写进 *status 事件的 note',
      );
      expect(rolledBack, 1, reason: '停不下来必须把已起来的新后端拆掉');
      expect(errs.length, 1);
      expect(errs.single, contains('halt-old failed'));
    });

    test('回滚本身失败：结果仍是 failed（不得因为二次失败变成 ok）', () {
      final errs = <String>[];
      final r = runHandover(
        haltOld: () => throw StateError('stop-failed'),
        rollbackNew: () => throw StateError('rollback-failed'),
        onError: errs.add,
      );
      expect(r.ok, isFalse);
      expect(r.reason, contains('stop-failed'));
      expect(errs.length, 2);
      expect(errs.last, contains('rollback-new failed'));
    });

    test('onError 可省略（不崩）', () {
      final r = runHandover(
        haltOld: () => throw StateError('x'),
        rollbackNew: () {},
      );
      expect(r.ok, isFalse);
    });
  });

  group('Part A2 VAIO 自愈重试不反复打断已恢复的 WASAPI', () {
    test('自动重试 + WASAPI 在跑：必须推迟，不得再次停旧', () {
      expect(
        shouldDeferVaioAutoRetry(automaticRetry: true, wasapiRunning: true),
        isTrue,
      );
    });

    test('WASAPI 未恢复：允许继续自愈重试', () {
      expect(
        shouldDeferVaioAutoRetry(automaticRetry: true, wasapiRunning: false),
        isFalse,
      );
    });

    test('用户显式切换：即使 WASAPI 在跑也必须走正常交接', () {
      expect(
        shouldDeferVaioAutoRetry(automaticRetry: false, wasapiRunning: true),
        isFalse,
      );
    });

    test('泵循环是唯一自动重试入口且带 automaticRetry 标记', () {
      final isolate = _read('lib/engine/audio_isolate.dart');
      final retryAt = isolate.indexOf('vaiomode: retrying start');
      expect(retryAt, greaterThan(0));
      // 重试调用必须紧跟日志（同一语句块），不是文件别处的同名字样。
      final call = isolate.substring(retryAt, retryAt + 500);
      expect(call, contains('startVaioBridge('));
      expect(call, contains('automaticRetry: true'));
      // 推迟判定在 startVaioBridge 函数体内、且在 runHandover 之前。
      final body = extractBodyAfter(isolate, 'Future<void> startVaioBridge({');
      final defer = body.indexOf('shouldDeferVaioAutoRetry(');
      final handover = body.indexOf('final handover = runHandover(');
      expect(defer, greaterThanOrEqualTo(0));
      expect(handover, greaterThan(defer),
          reason: '推迟必须发生在停旧之前');
    });
  });

  group('Part B 源码不变式（切换路径不许静默）', () {
    final isolate = _read('lib/engine/audio_isolate.dart');
    final device = _read('lib/engine/audio_out/audio_out_wasapi.dart');
    final switchSrc = _read('lib/engine/backend_switch.dart');

    test('runHandover 实现含「停旧→回滚」两条路径', () {
      final body = extractBodyAfter(switchSrc, 'HandoverResult runHandover({');
      expect(body, contains('haltOld()'));
      expect(body, contains('HandoverResult.ok()'));
      expect(body, contains('rollbackNew()'));
      expect(body, contains('rollback-new failed'));
      // 顺序：先停旧，失败才回滚。
      expect(body.indexOf('haltOld()'),
          lessThan(body.indexOf('rollbackNew()')));
    });

    // 三处切换的真实函数体（剥注释后提取）：断言限定在函数体内，
    // 注释/死代码/别处同名字样不能冒充（TST2-16）。
    final startBodies = <String, String>{
      'Future<void> startVbBridge() async': 'vb!.start(',
      'Future<void> startAsioBridge({': 'ab!.start(',
      'Future<void> startVaioBridge({': 'vaio!.start(',
    };

    test('三处切换点都走 runHandover 且失败分支在位（VB / ASIO / VAIO）', () {
      for (final fn in startBodies.keys) {
        final body = extractBodyAfter(isolate, fn);
        expect(body, contains('final handover = runHandover('),
            reason: '$fn 内没有 runHandover —— 切换又变回裸 stop');
        expect(body, contains('if (!handover.ok)'),
            reason: '$fn 内没有失败分支 —— 停不下来照样起新后端（双声）');
        expect(body, contains('bridgeManager.switchTo('),
            reason: '$fn 内没有 switchTo 记账');
      }
    });

    test('三处切换点必须先停旧、再起新桥（R19）', () {
      // 旧实现是 start → replay → 停旧，start 到 haltOld 之间两路真实
      // 同开。函数体内顺序：runHandover < 失败分支 < 桥 start < switchTo。
      for (final entry in startBodies.entries) {
        final body = extractBodyAfter(isolate, entry.key);
        final ho = body.indexOf('runHandover(');
        final failBranch = body.indexOf('if (!handover.ok)');
        final st = body.indexOf(entry.value);
        final sw = body.indexOf('bridgeManager.switchTo(');
        expect(ho, greaterThanOrEqualTo(0), reason: '${entry.key} 无交接');
        expect(st, greaterThan(failBranch),
            reason: 'R19 回归：${entry.value} 在失败分支之前就起桥');
        expect(failBranch, greaterThan(ho));
        expect(sw, greaterThan(st),
            reason: '${entry.key} switchTo 记账应在桥 start 之后');
      }
    });

    test('不再有 try{wasapi?.stop()}catch(_){} 这种静默停机', () {
      final silent = RegExp(
        r'try\s*\{\s*wasapi\?\.stop\(\);\s*\}\s*catch\s*\(_\)\s*\{\s*\}',
      );
      expect(silent.hasMatch(isolate), isFalse, reason: '三处切换点必须确认停旧结果，不能再吞异常');
    });

    test('WasapiOut.stop 检查 HRESULT 且失败时保持 started', () {
      final stopBody = extractBodyAfter(device, 'void stop()');
      expect(stopBody, contains("_hr('Stop', hr)"),
          reason: 'Stop 的 HRESULT 被丢弃 → 停不下来也当已停');
      expect(stopBody, contains('_kAudclntEDeviceInvalidated'),
          reason: '端点已消失白名单必须在 stop 体内参与判定');
      expect(
        stopBody.indexOf("_hr('Stop'"),
        lessThan(stopBody.indexOf('started = false;')),
        reason: '必须先检查再清 started（顺序反了等于没检查）',
      );
      expect(device, contains('_kAudclntEDeviceInvalidated = 0x88890004'));
    });

    test('WasapiOut.start 检查 HRESULT 且在置 started 之前', () {
      final startBody = extractBodyAfter(device, 'void start()');
      expect(startBody, contains("_hr('Start'"));
      expect(startBody.indexOf("_hr('Start'"),
          lessThan(startBody.indexOf('started = true;')));
    });

    test('恢复 WASAPI 失败必须上报（不能静默失声）', () {
      expect(isolate, contains('String? resumeWasapi('));
      // 六条恢复路径逐函数体核：三条 stop*Bridge + 三条 start*Bridge
      // 起新桥失败后把旧输出拉回来，每条恰一处上报（全文件计数
      // 会被别处字样凑数，TST2-16）。
      for (final fn in const [
        'void stopVbBridge()',
        'void stopAsioBridge()',
        'void stopVaioBridge()',
        'Future<void> startVbBridge() async',
        'Future<void> startAsioBridge({',
        'Future<void> startVaioBridge({',
      ]) {
        final body = extractBodyAfter(isolate, fn);
        expect('wasapi-resume-failed'.allMatches(body).length, 1,
            reason: '$fn 内恢复失败上报应恰一处');
        expect(body, contains('resumeWasapi('),
            reason: '$fn 内应真的调用 resumeWasapi');
      }
      final silent = RegExp(
        r'try\s*\{\s*wasapi\?\.start\(\);\s*\}\s*catch\s*\(_\)\s*\{\s*\}',
      );
      expect(silent.hasMatch(isolate), isFalse);
    });

    test('初始化期 Start 失败走 audioOutError 降级（不静默、不升级 fatal）', () {
      expect(isolate, contains("audioOutError ??= 'wasapi-start: \$e'"));
    });
  });
}
