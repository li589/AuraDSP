// dyneq_spec_range_test.dart — DynEQ 全局 attack / midFreq 的 spec 范围（APP2-35，批 D1）。
//
// spec 的 min/max 是「经 spec.write / 预设 / 会话恢复」这条路径的钳位口径。
// 此前 dyneq.attack 的 spec min 是 1.0、dyneq.mid.freq 的 spec max 是 5000，
// 而卡片、setter、引擎表都是 [0.1,100] / [200,8000]：0.1–1.0 ms 与 5000–8000 Hz
// 的值在卡片上能调出来，一经预设/会话恢复就被钳掉。这里钉住 spec 与 setter 同域，
// 以及恢复值原样落地的正向行为。
import 'package:auradsp_app/core/param_schema.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppModel m;
  setUp(() => m = AppModel(testing: true));
  tearDown(() => m.dispose());

  final attack = ParamRegistry.byId['dyneq.attack']!;
  final midFreq = ParamRegistry.byId['dyneq.mid.freq']!;

  test('dyneq.attack spec 范围 == setter 钳位范围 [0.1, 100]', () {
    expect(attack.min, 0.1);
    expect(attack.max, 100.0);
    // setter 的实际钳位：越界写入后读回边界值
    m.setDyneqAttack(0.05);
    expect(m.dyneqAttackMs, 0.1);
    m.setDyneqAttack(500);
    expect(m.dyneqAttackMs, 100.0);
  });

  test('dyneq.mid.freq spec 范围 == setter 钳位范围 [200, 8000]', () {
    expect(midFreq.min, 200.0);
    expect(midFreq.max, 8000.0);
    m.setDyneqMidFreq(50);
    expect(m.dyneqMidFreq, 200.0);
    m.setDyneqMidFreq(12000);
    expect(m.dyneqMidFreq, 8000.0);
  });

  test('0.1–1.0 ms 与 5000–8000 Hz 的值经 spec.write 恢复后不被钳掉', () {
    // 这两个区间正是此前被 spec 抬高/钳回的部分
    for (final v in [0.1, 0.3, 0.7, 1.0]) {
      attack.write(m, v);
      expect(m.dyneqAttackMs, closeTo(v, 1e-9), reason: 'attack=$v');
    }
    for (final v in [5000.0, 6000.0, 8000.0]) {
      midFreq.write(m, v);
      expect(m.dyneqMidFreq, closeTo(v, 1e-9), reason: 'midFreq=$v');
    }
    // 越界值仍被 spec 钳在引擎域内
    attack.write(m, 0.0);
    expect(m.dyneqAttackMs, 0.1);
    midFreq.write(m, 9000.0);
    expect(m.dyneqMidFreq, 8000.0);
  });
}
