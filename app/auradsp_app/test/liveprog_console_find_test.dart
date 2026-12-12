import 'package:auradsp_app/features/liveprog/console/liveprog_console_panel.dart';
import 'package:auradsp_app/features/liveprog/find_replace_bar.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('APP2-60 console state', () {
    test('error without text is not success', () {
      expect(lpConsoleState(-1, null), 'error');
      expect(lpConsoleState(0, 'boom'), 'error');
      expect(lpConsoleState(1, null), 'ok');
      expect(lpConsoleState(0, null), 'idle');
      expect(lpConsoleState(2, null), 'idle');
    });
  });

  group('APP2-61 case-insensitive offsets', () {
    test('length-changing lowercase does not shift matches', () {
      // 'İ'.toLowerCase() is two code units in Dart.
      final m = findTextMatches('İxX', 'x', matchCase: false);
      expect(m, [(1, 2), (2, 3)]);
    });
    test('match case exact', () {
      expect(findTextMatches('aAa', 'A', matchCase: true), [(1, 2)]);
    });
  });
}
