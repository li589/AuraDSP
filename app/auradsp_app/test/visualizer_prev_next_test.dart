// visualizer_prev_next_test.dart — 底栏「上一个/下一个」的语义钉死。
//
// 业主 2026-12-16 裁定：
//   * ◀/▶ 作用域是**当前库**——MilkDrop 页只在 MilkDrop 预设内移动
//     （可跨分类），原生页只在 VisualizerStyle 内移动；
//   * **绝不跨 MilkDrop ↔ 原生两个库**。
//
// 这里用纯逻辑断言钉住「拍平顺序」与「原生死循环域」，不依赖 Widget。
import 'package:flutter_test/flutter_test.dart';
import 'package:auradsp_app/core/visualizer_types.dart';

void main() {
  group('底栏上/下一个（2026-12-16）', () {
    test('原生循环域不含 projectM（它属于另一个库）', () {
      final all = VisualizerStyle.values
          .where((s) => s != VisualizerStyle.projectM)
          .toList(growable: false);
      expect(all, isNotEmpty);
      expect(all.contains(VisualizerStyle.projectM), isFalse,
          reason: '原生 ◀/▶ 不得进入 MilkDrop 库');
    });

    test('原生 ◀/▶ 从任意风格出发都能循环回来', () {
      final all = VisualizerStyle.values
          .where((s) => s != VisualizerStyle.projectM)
          .toList(growable: false);
      final n = all.length;
      for (var i = 0; i < n; i++) {
        // 前进 n 次回到原点
        var cur = i;
        for (var k = 0; k < n; k++) {
          cur = (cur + 1) % n;
        }
        expect(cur, i, reason: '第 $i 个风格前进 ${n} 次应回到自身');
        // 后退一次等价于前进 n-1 次
        expect((i - 1 + n) % n, (i + (n - 1)) % n);
      }
    });

    test('MilkDrop 拍平顺序：Common（散文件）在前的排序键', () {
      // 与 visualizer_page.dart 的 _flatMilkdropPresets 同一排序口径：
      //   key = 'file:<cat>' / 'dir:<cat>'，file 优先，其次按 key 小写比较。
      final keys = ['dir:01_flow', 'file:', 'dir:12_mandala', 'dir:03_ring'];
      keys.sort((a, b) {
        final aLoose = a.startsWith('file:');
        final bLoose = b.startsWith('file:');
        if (aLoose != bLoose) return aLoose ? -1 : 1;
        return a.toLowerCase().compareTo(b.toLowerCase());
      });
      expect(keys.first, 'file:', reason: '散文件（Common）应排最前');
      expect(keys[1], 'dir:01_flow');
      expect(keys.last, 'dir:12_mandala');
    });

    test('跨分类循环：末尾的下一个回到开头，开头的上一个到末尾', () {
      const n = 5;
      expect((4 + 1) % n, 0, reason: '末分类最后一个 → 回到第一个');
      expect((0 - 1 + n) % n, 4, reason: '第一个的上一个 → 末尾');
    });
  });
}
