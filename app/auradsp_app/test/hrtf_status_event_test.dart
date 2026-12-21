// hrtfStatus 事件的行为契约（缺口#15，2026-12-20；批 C13）。
//
// `_onHrtfStatus` 此前没有任何行为测试：回执的四种形态（成功 / error /
// 空对象 / 字段类型错误）与「过期代际整条丢弃」都没被钉住。每个用例都从
// 非默认哨兵出发——fresh model 的 0/null 恰是「没写入」时的值，直接断言
// 等于默认值是同义反复。
import 'package:auradsp_app/core/state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppModel m;

  setUp(() {
    m = AppModel(testing: true);
    m.handleMessageForTesting({'evt': 'hrtfStatus', 'count': 7, 'taps': 128});
    expect(m.hrtfCount, 7, reason: '前提：哨兵已置入');
    expect(m.hrtfTaps, 128);
  });

  tearDown(() => m.dispose());

  test('成功回执：清错误、按回执更新 count/taps', () {
    m.handleMessageForTesting({'evt': 'hrtfStatus', 'error': 'boom'});
    expect(m.hrtfError, 'boom');

    m.handleMessageForTesting({'evt': 'hrtfStatus', 'count': 3, 'taps': 64});
    expect(m.hrtfError, isNull, reason: '成功回执必须清掉上一次的错误');
    expect(m.hrtfCount, 3);
    expect(m.hrtfTaps, 64);
  });

  test('空对象：只清错误，count/taps 保持原值（不谎报成 0）', () {
    // 错误回执本身会把 count/taps 归零（见上一条），所以这里直接置错误字段，
    // 才能区分「空对象保留了数值」与「数值被归零」。
    m.hrtfError = 'stale';
    m.handleMessageForTesting({'evt': 'hrtfStatus'});
    expect(m.hrtfError, isNull);
    expect(m.hrtfCount, 7);
    expect(m.hrtfTaps, 128);
  });

  test('error 回执：错误可见；非导入路径上 count/taps 归零（不谎报已生效）', () {
    m.handleMessageForTesting({
      'evt': 'hrtfStatus',
      'error': 'bad ir',
      'count': 9,
      'taps': 9,
    });
    expect(m.hrtfError, 'bad ir');
    expect(m.hrtfCount, 0, reason: '恢复路径被引擎拒绝：不得保留旧的生效数值');
    expect(m.hrtfTaps, 0);
  });

  test('count/taps 类型错误：按「没有该字段」处理，不抛、不写入', () {
    // 分发器会吞掉异常（只进 dbgLog），「不抛」只能间接证明：让另一个字段
    // 合法——处理若在中途抛出，后面的合法字段和 _notifyUi 都不会发生。
    var notified = 0;
    m.addListener(() => notified++);

    m.handleMessageForTesting({
      'evt': 'hrtfStatus',
      'count': 'seven',
      'taps': 64,
    });
    expect(m.hrtfCount, 7, reason: '类型错误的 count 不得写入');
    expect(m.hrtfTaps, 64, reason: '坏 count 不得中断后面的合法 taps');
    expect(notified, 1);

    m.handleMessageForTesting({
      'evt': 'hrtfStatus',
      'count': 5,
      'taps': [1, 2],
    });
    expect(m.hrtfCount, 5);
    expect(m.hrtfTaps, 64, reason: '类型错误的 taps 不得写入');
    expect(notified, 2);
    expect(m.hrtfError, isNull);
  });

  test('error 类型错误（非字符串）：不当作错误', () {
    m.handleMessageForTesting({'evt': 'hrtfStatus', 'error': 12345, 'count': 5});
    expect(m.hrtfError, isNull);
    expect(m.hrtfCount, 5);
  });

  test('空串 error 等于没有错误', () {
    m.handleMessageForTesting({'evt': 'hrtfStatus', 'error': '', 'taps': 256});
    expect(m.hrtfError, isNull);
    expect(m.hrtfTaps, 256);
  });

  test('过期代际的回执整条丢弃；非数字 gen 按当前代际处理', () {
    m.clearHrtfProfile(); // 代际 0 → 1，字段清零
    expect(m.hrtfCount, 0);
    expect(m.hrtfTaps, 0);

    // 旧代际（上传已被 clear 取代）迟到的成功回执：不得把旧值写回。
    m.handleMessageForTesting({'evt': 'hrtfStatus', 'gen': 0, 'count': 11});
    expect(m.hrtfCount, 0);

    // 旧代际迟到的错误回执同样丢弃：不得把错误/归零带到新一轮。
    m.handleMessageForTesting({'evt': 'hrtfStatus', 'gen': 0, 'error': 'late'});
    expect(m.hrtfError, isNull);

    // 当前代际的回执照常生效。
    m.handleMessageForTesting({'evt': 'hrtfStatus', 'gen': 1, 'count': 11});
    expect(m.hrtfCount, 11);

    // 无 gen / 非数字 gen：兼容旧回执，按当前代际处理。
    m.handleMessageForTesting({'evt': 'hrtfStatus', 'gen': 'x', 'taps': 33});
    expect(m.hrtfTaps, 33);
  });

  test('isolate 机器码回执渲染成本地化文案（isolate 不持有文案）', () {
    // M-17 / D13（2026-12-20）：isolate 只回 hrtf_* 码，由主 isolate 用 l10n 渲染。
    m.handleMessageForTesting({'evt': 'hrtfStatus', 'error': 'hrtf_local_only'});
    expect(m.hrtfError, m.l10n.spatialHrtfLocalOnly);
    expect(m.hrtfError, isNot(contains('hrtf_local_only')),
        reason: '机器码不得原样出现在界面上');
    expect(m.hrtfError, isNotEmpty);

    m.handleMessageForTesting({
      'evt': 'hrtfStatus',
      'error': 'hrtf_shape',
      'detail': 'left 8 != 16',
    });
    expect(m.hrtfError, m.l10n.spatialHrtfShapeError('left 8 != 16'));
    expect(m.hrtfError, contains('left 8 != 16'), reason: '机器可读的原因要带给用户');

    // detail 缺失/类型不符：用通用错误文案，不把 null 拼进去。
    m.handleMessageForTesting({'evt': 'hrtfStatus', 'error': 'hrtf_shape'});
    expect(m.hrtfError, m.l10n.spatialHrtfShapeError(m.l10n.spatialHrtfError));
    m.handleMessageForTesting({'evt': 'hrtfStatus', 'error': 'hrtf_shape', 'detail': 42});
    expect(m.hrtfError, m.l10n.spatialHrtfShapeError(m.l10n.spatialHrtfError));

    // 引擎原文（lastError）不是机器码：原样透出。
    m.handleMessageForTesting({'evt': 'hrtfStatus', 'error': 'E_PARAM: bad ir'});
    expect(m.hrtfError, 'E_PARAM: bad ir');
  });
}
