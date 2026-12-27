/*
 * editor_search_overlay.dart — Liveprog 编辑器查找命中的绘制层
 *
 * 命中高亮不进 TextSpan（2026-12-27）。此前命中样式合在段落里：查找框
 * 每敲一个字、每按一次「下一个」都换一份 span，整段重新排版——200KB
 * 单行脚本约 1.2s/键，83KB 约 80ms。段落只认语法着色与错误行（这些只在
 * 文本/字号变化时才变，本来就要重排）；查找命中在编辑器**下方**直接画
 * 矩形：几何取自同一个 RenderEditable（[EditorParagraphGeometry]），
 * 只算视口内的命中，命中再多也只画看得见的那几条。
 *
 * 画在编辑器下方的做法：CustomPaint 带子树时先画 painter 再画 child，
 * 所以它包在编辑器子树外面就是「文字下面的一层」，不需要 Stack 对位。
 */
import 'package:material_ui/material_ui.dart';

import 'eel_editor_support.dart';
import 'line_number_gutter.dart';

/// 非当前项：淡蓝底。
const kSearchHitColor = Color(0x5579C0FF);

/// 当前项：琥珀底（在任意语法色上都一眼可见）。
const kSearchActiveColor = Color(0xCCFFB74D);

class SearchHighlightPainter extends CustomPainter {
  SearchHighlightPainter({
    required this.controller,
    required this.geometry,
    required this.scrollController,
    required Listenable repaint,
    this.hitColor = kSearchHitColor,
    this.activeColor = kSearchActiveColor,
  }) : super(repaint: repaint);

  final EelSyntaxTextEditingController controller;
  final EditorParagraphGeometry geometry;
  final ScrollController scrollController;
  final Color hitColor;
  final Color activeColor;

  /// 当前视口内命中的矩形（CustomPaint 本地坐标）与「是否当前项」。
  ///
  /// 纯读取：不改任何渲染状态；段落还在等本帧重排时返回空（宿主会像
  /// 行号栏那样在帧后让绘制层重画一次）。
  List<(Rect, bool)> visibleRects() {
    final matches = controller.searchMatches;
    final e = geometry.editable;
    final root = geometry.root;
    if (matches.isEmpty || e == null || root == null || !geometry.ready) {
      return const [];
    }
    if (root is! RenderBox || !scrollController.hasClients) return const [];

    final starts = geometry.lineStarts;
    if (starts.isEmpty) return const [];
    final lines = geometry.visibleLines(
      viewportHeight: root.size.height,
      scrollOffset: scrollController.offset,
    );
    if (lines.isEmpty) return const [];

    // 视口覆盖的文本区间 [startOff, endOff)。
    final textLen = controller.text.length;
    final startOff = starts[lines.first.index];
    final last = lines.last.index;
    final endOff = last + 1 < starts.length ? starts[last + 1] : textLen;

    // 首个起点 ≥ startOff 的命中，再回退一条（起点在区间前、延伸进来的）。
    var lo = 0, hi = matches.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (matches[mid].$1 < startOff) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    var i = lo > 0 ? lo - 1 : 0;

    final origin = EditorParagraphGeometry.insetOf(e, root);
    final out = <(Rect, bool)>[];
    final active = controller.activeSearchMatch;
    for (; i < matches.length; i++) {
      final (s, en) = matches[i];
      if (s >= endOff) break;
      if (en <= startOff) continue;
      final selection = TextSelection(
        baseOffset: s.clamp(0, textLen),
        extentOffset: en.clamp(0, textLen),
      );
      for (final box in e.getBoxesForSelection(selection)) {
        out.add((
          Rect.fromLTRB(
            box.left + origin.dx,
            box.top + origin.dy,
            box.right + origin.dx,
            box.bottom + origin.dy,
          ),
          i == active,
        ));
      }
    }
    return out;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final rects = visibleRects();
    if (rects.isEmpty) return;
    final e = geometry.editable!;
    final origin = EditorParagraphGeometry.insetOf(e, geometry.root!);
    // 命中矩形裁在编辑器视口里：半露在视口上/下沿的行不能画到留白上。
    canvas.save();
    canvas.clipRect(origin & e.size);
    final hitPaint = Paint()..color = hitColor;
    final activePaint = Paint()..color = activeColor;
    for (final (r, isActive) in rects) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(r, const Radius.circular(2.5)),
        isActive ? activePaint : hitPaint,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant SearchHighlightPainter oldDelegate) =>
      oldDelegate.controller != controller ||
      oldDelegate.geometry != geometry ||
      oldDelegate.scrollController != scrollController ||
      oldDelegate.hitColor != hitColor ||
      oldDelegate.activeColor != activeColor;
}

/// 把编辑器子树包进查找高亮绘制层（画在文字下面）。
class SearchHighlightOverlay extends StatelessWidget {
  const SearchHighlightOverlay({
    super.key,
    required this.controller,
    required this.geometry,
    required this.scrollController,
    required this.refresh,
    required this.child,
  });

  final EelSyntaxTextEditingController controller;
  final EditorParagraphGeometry geometry;
  final ScrollController scrollController;

  /// 编辑器重排后的帧后刷新信号（与行号栏共用）；段落尚待重排的帧里
  /// 画不出命中，这一帧之后补画。
  final Listenable refresh;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: SearchHighlightPainter(
        controller: controller,
        geometry: geometry,
        scrollController: scrollController,
        repaint: Listenable.merge([controller, scrollController, refresh]),
      ),
      child: child,
    );
  }
}
