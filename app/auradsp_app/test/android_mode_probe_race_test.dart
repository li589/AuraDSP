// android_mode_probe_race_test.dart — Android 四模式探测的并发乱序回写（APP-29，
// 批 D14，2026-12-20）。
//
// 设置页进页 / 改模式 / 授权返回都会触发 refreshAndroidModeProbe()，探测耗时
// 不定。此前无代际守卫：先发慢的那次迟到的旧快照会覆盖后发快的结果——用户刚
// 授权完，卡片又跳回「未授权」。
import 'dart:async';

import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/platform/port/shizuku.dart';
import 'package:flutter_test/flutter_test.dart';

/// 每次 probe() 返回一个独立 Completer，由测试决定完成顺序。
class _ControlledShizuku implements ShizukuPort {
  final pending = <Completer<ShizukuProbe?>>[];

  @override
  Future<ShizukuProbe?> probe() {
    final c = Completer<ShizukuProbe?>();
    pending.add(c);
    return c.future;
  }

  @override
  Future<bool> requestPermission() async => false;
  @override
  Future<bool> grantSelf() async => false;
  @override
  Future<bool> openShizuku() async => false;
  @override
  Future<List<ShizukuSession>> sessions() async => const [];
}

ShizukuProbe _probe({bool granted = false, bool running = false}) => ShizukuProbe(
      installed: true,
      running: running,
      granted: granted,
      rootAvailable: false,
      moduleInstalled: false,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppModel m;
  late _ControlledShizuku port;
  setUp(() {
    port = _ControlledShizuku();
    m = AppModel(testing: true, shizuku: port);
    // 构造函数在注入了非空端口时会自己先发一次启动探测（state.dart），
    // 让它立刻失败落定；此后 port.pending 的新条目才对应测试自己发起的探测。
    expect(port.pending, hasLength(1), reason: '前提：启动探测只发一次');
    port.pending[0].complete(null);
  });
  tearDown(() => m.dispose());

  test('后发探测先完成 → 采纳；先发的迟到旧快照不得覆盖', () async {
    final base = port.pending.length;
    final first = m.refreshAndroidModeProbe(); // 慢（授权前的旧状态）
    final second = m.refreshAndroidModeProbe(); // 快（授权后的新状态）
    final cFirst = port.pending[base];
    final cSecond = port.pending[base + 1];

    cSecond.complete(_probe(granted: true, running: true));
    await second;
    expect(m.androidModeProbe.shizukuGranted, isTrue, reason: '最新一次探测的结果要落地');
    expect(m.androidModeProbe.shizukuRunning, isTrue);

    cFirst.complete(_probe()); // 迟到：授权前的旧快照
    await first;
    expect(m.androidModeProbe.shizukuGranted, isTrue,
        reason: '先发探测的迟到结果不得把新状态打回旧状态');
    expect(m.androidModeProbe.shizukuRunning, isTrue);
  });

  test('只有一次探测时照常写入（代际守卫不误伤正常路径）', () async {
    final f = m.refreshAndroidModeProbe();
    port.pending.last.complete(_probe(granted: true));
    await f;
    expect(m.androidModeProbe.shizukuGranted, isTrue);
  });

  test('按发起顺序而不是完成顺序判定新旧：中间夹一次失败也不放行更早的成功', () async {
    final base = port.pending.length;
    final a = m.refreshAndroidModeProbe();
    final b = m.refreshAndroidModeProbe();
    final c = m.refreshAndroidModeProbe();
    // c（最新）失败：按口径保持旧值；a/b 的旧成功不得被采纳。
    port.pending[base + 2].complete(null);
    await c;
    port.pending[base].complete(_probe(granted: true));
    await a;
    expect(m.androidModeProbe.shizukuGranted, isFalse, reason: 'a 不是最新一次探测');
    port.pending[base + 1].complete(_probe(running: true));
    await b;
    expect(m.androidModeProbe.shizukuRunning, isFalse);
  });
}
