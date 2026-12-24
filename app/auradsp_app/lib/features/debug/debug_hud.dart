/*
 * debug_hud.dart — `--debug` 启动时的实时调试面板（仅调试构建/启动参数）
 *
 * 面板刻意用英文，避免 l10n 硬编码门禁；显示最近 UI/param/engine 事件，
 * 以及录制覆盖率「已点过的可录控件 / 构建期登记的可录控件」与已收到引擎
 * 回执的参数数。点击标题折叠，避免遮挡具体控件。
 */
import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/debug/debug_trace.dart';

/// 根部调试 HUD 叠层：订阅 [DebugTrace.enabledListenable]，运行时开关
/// 立即挂载/卸下；窄屏（<600）把面板抬到底栏上方，避免被底栏遮住。
class DebugHudOverlay extends StatelessWidget {
  final Widget child;
  const DebugHudOverlay({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: DebugTrace.instance.enabledListenable,
      builder: (context, enabled, _) {
        final size = MediaQuery.maybeSizeOf(context);
        final narrow = size != null && size.width < 600;
        return Stack(
          children: [
            child,
            if (enabled)
              Positioned(
                right: 12,
                bottom: 12 + (narrow ? 64 : 0),
                child: const DebugTraceHud(),
              ),
          ],
        );
      },
    );
  }
}

class DebugTraceHud extends StatefulWidget {
  const DebugTraceHud({super.key});

  @override
  State<DebugTraceHud> createState() => _DebugTraceHudState();
}

class _DebugTraceHudState extends State<DebugTraceHud> {
  bool _expanded = true;

  /// 定时采样保证面板始终跟随事件流。
  ///
  /// 事件可能在 build/布局阶段产生（控件登记就发生在 build 里），此时
  /// ValueNotifier 触发的 markNeedsBuild 会被同帧合并甚至丢弃，面板会
  /// 停在旧数据上，必须点标题触发一次 setState 才恢复。改为按 seq 轮询，
  /// 与事件来自哪个阶段无关。
  Timer? _tick;
  int _lastSeq = -1;

  @override
  void initState() {
    super.initState();
    _lastSeq = _currentSeq();
    _tick = Timer.periodic(const Duration(milliseconds: 150), (_) {
      final seq = _currentSeq();
      if (seq == _lastSeq) return;
      _lastSeq = seq;
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _tick = null;
    super.dispose();
  }

  int _currentSeq() {
    final events = DebugTrace.instance.lastEvents;
    return events.isEmpty ? 0 : events.last.seq;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final events = DebugTrace.instance.lastEvents;
    final shown = _expanded ? events.reversed.take(8).toList() : const <DebugEvent>[];
    final screen = MediaQuery.maybeSizeOf(context);
    final panelWidth = screen == null
        ? 390.0
        : math.min(390.0, math.max(0.0, screen.width - 24));
    final panelMaxHeight = screen == null
        ? 260.0
        : math.min(260.0, math.max(0.0, screen.height - 24));
    return Material(
      color: Colors.transparent,
      child: Container(
        width: panelWidth,
        constraints: BoxConstraints(maxHeight: panelMaxHeight),
        decoration: BoxDecoration(
          color: scheme.surface.withValues(alpha: 0.94),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: scheme.outline.withValues(alpha: 0.5)),
          boxShadow: const [
            BoxShadow(color: Colors.black38, blurRadius: 12, offset: Offset(0, 4)),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: () => setState(() => _expanded = !_expanded),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
                child: Row(
                  children: [
                    Icon(Icons.bug_report_rounded,
                        size: 15, color: scheme.primary),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        // 录制覆盖率 = 已点过的可录控件 / 构建期登记的可录控件
                        // （S2「点遍全页」的实时读数）。分母不再是 ParamRegistry
                        // 的参数总数：2026-12-13 ui 事件合并成单通道后，登记的
                        // 是录制 id，与引擎参数个数不是同一口径。
                        'DEBUG TRACE  ·  UI ${DebugTrace.instance.hitCount}'
                        '/${DebugTrace.instance.controlCount}'
                        '  ·  ACK ${DebugTrace.instance.ackCount}',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                    Icon(_expanded ? Icons.expand_less : Icons.expand_more,
                        size: 16, color: scheme.onSurfaceVariant),
                  ],
                ),
              ),
            ),
            if (_expanded)
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
                  itemCount: shown.length,
                  itemBuilder: (_, i) {
                    final e = shown[i];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Text(
                        e.oneLine,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10,
                          height: 1.25,
                          fontFamily: 'Consolas',
                          color: e.cat == 'engine'
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
