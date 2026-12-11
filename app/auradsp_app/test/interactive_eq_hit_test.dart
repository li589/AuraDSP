import 'dart:ui';

import 'package:auradsp_app/features/interactive_eq.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('APP2-15 命中取最近节点而非首个', () {
    const nodes = [Offset(0, 0), Offset(20, 0)];
    expect(nearestEqNodeIndex(nodes, const Offset(14, 0)), 1);
    expect(nearestEqNodeIndex(nodes, const Offset(6, 0)), 0);
    expect(nearestEqNodeIndex(nodes, const Offset(100, 0)), isNull);
  });
}
