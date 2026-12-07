/*
 * _ui_probe_self_test.dart — 生成式 UI 测试链路的自证（2026-12-07）
 *
 * 这条用例的意义：证明「录制 → 采集器 → 生成器 → 可跑的测试」不是纸面
 * 流程。它同时锁住三件事：
 *   1. expectRelRect 的比例换算正确（录制值 → 回放断言）；
 *   2. tapControl 的锚点语义正确（点控件内相对位置，而非中心）；
 *   3. 容差口径可检出真实偏移（负向验证：挪 20px 必须失败）。
 *
 * 为什么文件名以 _ 开头：它是辅助库的测试，不是场景测试；`flutter test`
 * 会跑它，但生成器不会把它的产物混进场景目录。
 */
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '_ui_probe.dart';

/// 被测探针控件：固定位置、可点击、可记录点击点。
class _Probe extends StatefulWidget {
  const _Probe({required this.onTapAt});
  final void Function(Offset local) onTapAt;

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  Offset? lastTap;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: GestureDetector(
            key: const ValueKey('probe.box'),
            onTapUp: (d) {
              setState(() => lastTap = d.localPosition);
              widget.onTapAt(d.localPosition);
            },
            child: Container(width: 200, height: 40, color: Colors.blueGrey),
          ),
        ),
      ),
    );
  }
}

void main() {
  testWidgets('expectRelRect 用比例换算断言位置', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 860);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: SizedBox()));

    // 手工摆一个 200×40 的方块在 (100, 60)，换算成比例：
    final box = find.byKey(const ValueKey('probe.box'));
    // 本用例只验证 expectRelRect 的算术：直接用真实矩形反推比例，必须通过。
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              Positioned(
                left: 100,
                top: 60,
                child: SizedBox(
                  key: const ValueKey('probe.box'),
                  width: 200,
                  height: 40,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    expect(box, findsOneWidget);

    // 比例：x=100/1280≈0.0781, y=60/860≈0.0698, w=200/1280≈0.15625
    expectRelRect(
      tester,
      box,
      const Rect.fromLTWH(100 / 1280, 60 / 860, 200 / 1280, 40 / 860),
      tolerance: 0.001,
    );
  });

  testWidgets('expectRelRect 能检出 20px 偏移（负向验证）', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 860);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final box = find.byKey(const ValueKey('probe.box'));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              Positioned(
                left: 100,
                top: 60,
                child: SizedBox(
                  key: const ValueKey('probe.box'),
                  width: 200,
                  height: 40,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    // 期望值故意右移 20px：严格容差下必须断言失败。
    // 这正是「布局被改动时测试会红」的保证。
    expect(
      () => expectRelRect(
        tester,
        box,
        const Rect.fromLTWH(120 / 1280, 60 / 860, 200 / 1280, 40 / 860),
        tolerance: 2.0,
        toleranceKind: 'px',
      ),
      throwsA(isA<TestFailure>()),
      reason: '偏离 20px 必须被检出，否则测试形同虚设',
    );
  });

  testWidgets('tapControl 按锚点点控件内相对位置', (tester) async {
    Offset? tapped;
    await tester.pumpWidget(_Probe(onTapAt: (p) => tapped = p));

    // 容器 200×40，锚点 (0.25, 0.5) → 本地坐标 (50, 20)。
    await tapControl(
      tester,
      find.byKey(const ValueKey('probe.box')),
      anchor: const Offset(0.25, 0.5),
    );

    expect(tapped, isNotNull);
    expect(
      tapped!.dx,
      closeTo(50, 1.0),
      reason: '锚点 x=0.25 应命中 200px 宽控件的 50px 处',
    );
    expect(tapped!.dy, closeTo(20, 1.0));
  });

  testWidgets('tapControl 无锚点时点中心', (tester) async {
    Offset? tapped;
    await tester.pumpWidget(_Probe(onTapAt: (p) => tapped = p));

    await tapControl(tester, find.byKey(const ValueKey('probe.box')));

    expect(tapped!.dx, closeTo(100, 1.0));
    expect(tapped!.dy, closeTo(20, 1.0));
  });
}
