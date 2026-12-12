import 'package:flutter_test/flutter_test.dart';
import 'package:auradsp_app/engine/seqlock_seq.dart';

void main() {
  group('APP1-03 seqlock sequence parity', () {
    test('adopting an odd sequence normalizes to the next even value', () {
      expect(adoptedSeqlockSeq(0), 0);
      expect(adoptedSeqlockSeq(41), 42);
      expect(adoptedSeqlockSeq(42), 42);
      expect(adoptedSeqlockSeq(-1), 0);
    });

    test('begin is always odd and end is always even', () {
      for (final start in [0, 1, 41, 42, -2, -1]) {
        final begin = beginSeqlockSeq(start);
        expect(begin.isOdd, isTrue, reason: 'start=$start');
        expect(endSeqlockSeq(begin).isEven, isTrue, reason: 'start=$start');
      }
    });
  });
}
