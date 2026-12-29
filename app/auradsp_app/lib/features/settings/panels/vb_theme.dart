part of '../../settings_page.dart';
// part of '../settings_page.dart' —— P1-1（2026-10-23）机械拆分，零逻辑改动。


class _EngineInfo extends StatelessWidget {
  final AppModel model;
  const _EngineInfo({required this.model});

  /// 当前模式的短名（与音频页分段控件同口径）：Linux 直选三模式；
  /// Windows 附加范式显形态名，管线范式显范式名。
  String _modeLabel(AppLocalizations l) {
    if (PlatformProfile.isAndroid) {
      return switch (model.audioMode) {
        'root' => l.androidModeRoot,
        'root_enhanced' => l.androidModeRootEnhanced,
        'rootless_shizuku' => l.androidModeShizuku,
        'rootless' => l.androidModeRootless,
        'system_fx' => l.androidModeSystemFx,
        _ => model.audioMode,
      };
    }
    if (PlatformProfile.isLinux) {
      return switch (model.audioMode) {
        'virtual' => l.linuxModeVirtual,
        'driver' => l.linuxModeDriver,
        _ => model.audioMode,
      };
    }
    if (model.modeCategory == AudioModes.categoryAttachment) {
      return model.attachmentMode == AudioModes.attachSysApo
          ? l.modeSysApo
          : l.modeVoicemeeterApi;
    }
    return l.paradigmPipeline;
  }

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);
    final info = model.info;
    // 状态行与主页徽标同口径（engineDisplay 四态），随模型通知
    // 即时刷新；原先嵌在本卡的「关于」正文与关于页重复，第三
    // 十六轮去除——关于信息只在关于页维护一份。
    final stateText = switch (model.engineDisplay) {
      EngineDisplay.processing => l.stateProcessing,
      EngineDisplay.bypass => l.stateBypass,
      EngineDisplay.error => l.stateError,
      EngineDisplay.idle => l.stateIdle,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _InfoRow(l.statusLabel, stateText),
        _InfoRow(l.audioMode, _modeLabel(l)),
        _InfoRow(l.sampleRate, '${model.engineRate} Hz'),
        _InfoRow(
          l.latencyLabel,
          LatencyPresenter.format(model.latencyMs),
          valueColor: model.pluginChainLatencyMs >= 100 ? p.warning : null,
        ),
        if (info != null) _InfoRow('ABI', 'v${info.abi} · ${info.version}'),
        // 第四十四轮 S3（user 裁定）：操作系统行自音频页驱动
        // 区移入本卡，串经平台层清洗（去 Dart 原串的引号）。
        _InfoRow(l.osVersionLabel, PlatformProfile.osDisplay),
      ],
    );
  }
}

/// 已处理帧计数格式化（第四十四轮 S2）：千分位分组；极大值
/// 按 M/B 进位，避免长串数字撑版（48kHz 连续运行一天约
/// 4.1e9 帧）。刷新节流由 _ProcessedFramesRow 的 1 秒定时器
/// 承担，本函数只管格式（可单测）。
String formatFrameCount(int frames) {
  if (frames < 0) return '0';
  if (frames < 1000000) {
    final s = frames.toString();
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
      b.write(s[i]);
    }
    return b.toString();
  }
  String scaled(double v, String unit) {
    var t = v.toStringAsFixed(2);
    if (t.contains('.')) {
      t = t.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
    }
    return '$t$unit';
  }

  if (frames < 1000000000) return scaled(frames / 1e6, 'M');
  return scaled(frames / 1e9, 'B');
}

/// 设置页键值行单一实现（2026-11-23 重复代码收敛轮 D5：原
/// hardware_drivers 的 _DriverKv 与本类同形、仅度量不同，已并
/// 入本类）。默认度量 = 信息行（标签宽 104 / 字号 12 / 带纵向
/// 间距）；驱动卡紧凑度量走 labelWidth 76 / fontSize 11 /
/// padded false，逐像素与旧 _DriverKv 一致。
class _InfoRow extends StatelessWidget {
  final String k, v;
  final double labelWidth;
  final double fontSize;
  final bool padded;
  final Color? valueColor;
  const _InfoRow(
    this.k,
    this.v, {
    this.labelWidth = 104,
    this.fontSize = 12,
    this.padded = true,
    this.valueColor,
  });

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          // UX-SET-27：窄屏标签收缩，值区多留宽。
          width: context.isCompactWidth && labelWidth > 72 ? 72 : labelWidth,
          child: Text(k, style: labelOf(p, size: fontSize, color: p.textDim)),
        ),
        Expanded(
          child: Text(v, style: monoOf(p, size: fontSize, color: valueColor)),
        ),
      ],
    );
    if (!padded) return row;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AuraSpace.xs),
      child: row,
    );
  }
}

/* ---- VB 总线：版型→总线名 + 每总线电平 + 处理开关 ----
 * SDK BUFFER_OUT 布局：每条总线 8 通道 = 泵的 1 组（g0 起）。
 * 版型→总线名共享版见 widgets.dart vbBusNames()。
 * 开关 = vb_set_bus_mask 对应 bit；关=该总线直通（电平表照常计量）。
 * 复选框 = vb_plugin_group_enable 对应 bit（按路插件处理，2026-10-22）；
 * 勾选 = 挂载的插件处理该路；厂商 DSP 不受影响。
 * 电平来自 vbstatus 心跳的 peakGrp（约 1/s，桥内半衰期约 1s）。 */

class _VbBuses extends StatelessWidget {
  final AppModel model;
  const _VbBuses({required this.model});

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);
    final info = model.vbInfo;
    final edition = (info['edition'] as num?)?.toInt() ?? 0;
    final groups = (info['groups'] as num?)?.toInt() ?? 0;
    final names = vbBusNames(edition);
    final peaks = (info['peakGrp'] as List?)
            ?.map((e) => (e as num?)?.toDouble() ?? 0.0)
            .toList() ??
        const <double>[];
    final live = (info['grpLive'] as num?)?.toInt() ?? 0;
    // 按路状态（桥 status.routeState）：0=路关闭(直通)，1=加载中(该路仍直通)，
    // 2=就绪(DSP 处理中)，3=失败/超时(直通，链保持关闭)。加载中必须显式可见，
    // 不能让人以为已在处理；1/3 都由桥收敛，UI 不自行保持"加载"。
    final routeStates = (info['routeState'] as List?)
            ?.map((e) => (e as num?)?.toInt() ?? 0)
            .toList() ??
        const <int>[];
    final n = groups.clamp(0, names.length);
    if (n <= 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: AuraSpace.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l.vbBuses, style: labelOf(p, size: 12, color: p.textDim)),
          const SizedBox(height: AuraSpace.xs),
          for (var g = 0; g < n; g++)
            _VbBusRow(
              name: names[g],
              peak: g < peaks.length ? peaks[g] : 0.0,
              live: (live & (1 << g)) != 0,
              on: (model.vbBusMask & (1 << g)) != 0,
              onToggle: (v) => model.setVbBus(g, v),
              pluginOn: (model.vbPluginGroupMask & (1 << g)) != 0,
              onPluginToggle: (v) => model.setVbPluginGroup(g, v),
              state: g < routeStates.length
                  ? routeStates[g]
                  : ((model.vbBusMask & (1 << g)) != 0 ? 2 : 0),
              // 异步启停的本地在途态：点击即置位（比 1s 心跳更快），
              // 由心跳 routeState 收尾后解除。
              busy: model.vbRouteBusy(g),
              pendingOn: model.vbRoutePendingOn(g),
            ),
          const SizedBox(height: AuraSpace.sm),
          _VbProtectRow(model: model),
        ],
      ),
    );
  }
}

/* ---- Z12 超预算自动保护（2026-10-23）：开关 + 预算占用/激活态 ----
 * 数据来自 vbstatus 心跳的 protect/cbEmaUs/budgetUs（约 1s 一拍）。
 * 激活 = 非监听总线插件直通——用户听感变化必须可见可解，故 warning 醒目提示；
 * budgetUs<=0（桥未运行/旧桥 DLL）时只显示开关。 */
class _VbProtectRow extends StatelessWidget {
  final AppModel model;
  const _VbProtectRow({required this.model});

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);
    final info = model.vbInfo;
    final prot = (info['protect'] as num?)?.toInt() ?? 0;
    final emaUs = (info['cbEmaUs'] as num?)?.toInt() ?? 0;
    final budgetUs = (info['budgetUs'] as num?)?.toInt() ?? 0;
    final active = prot == 1;

    final double emaMs = emaUs / 1000.0;
    final double budgetMs = budgetUs / 1000.0;
    final int pct = budgetUs > 0 ? ((emaUs * 100) / budgetUs).round() : 0;

    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: AuraSpace.sm, vertical: AuraSpace.xs),
      decoration: BoxDecoration(
        color: active ? p.warning.withValues(alpha: 0.12) : p.panel,
        borderRadius: BorderRadius.circular(AuraRadius.sm),
        border: Border.all(
          color: active ? p.warning : p.hairline,
          width: active ? 1.2 : 1,
        ),
      ),
      child: Row(
        children: [
          // UX-SET-26：标签组可收缩省略，预算胶囊与开关不被挤出。
          // 左侧占满剩余宽度（Expanded），把胶囊和开关固定推到最右；
          // 若与 Spacer 同时用 Flex，Flexible 会分走一半空白导致右侧留白。
          Expanded(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    l.vbAutoProtect,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: labelOf(p, size: 12).copyWith(
                      fontWeight: FontWeight.w600,
                      color: active ? p.warning : p.text,
                    ),
                  ),
                ),
                const SizedBox(width: AuraSpace.xs),
                InfoBadge(message: l.vbProtectHint),
                if (active) ...[
                  const SizedBox(width: AuraSpace.xs),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                    decoration: BoxDecoration(
                      color: p.warning.withValues(alpha: 0.20),
                      borderRadius: BorderRadius.circular(AuraRadius.xs),
                      border: Border.all(
                          color: p.warning.withValues(alpha: 0.6),
                          width: 0.8),
                    ),
                    child: Text(
                      l.vbProtectActiveTag,
                      style: captionOf(p, color: p.warning).copyWith(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (budgetUs > 0) ...[
            Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: AuraSpace.xs + 2, vertical: 2.5),
              decoration: BoxDecoration(
                color: (active || pct >= 85)
                    ? p.warning.withValues(alpha: 0.15)
                    : p.panelRaised,
                borderRadius: BorderRadius.circular(AuraRadius.xs),
                border: Border.all(
                  color: (active || pct >= 85)
                      ? p.warning.withValues(alpha: 0.5)
                      : p.hairline.withValues(alpha: 0.6),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.speed_rounded,
                    size: 13,
                    color: (active || pct >= 85) ? p.warning : p.accent,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '${emaMs.toStringAsFixed(1)} / ${budgetMs.toStringAsFixed(1)} ms ($pct%)',
                    style: monoOf(p,
                        size: 11,
                        color: (active || pct >= 85) ? p.warning : p.text),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AuraSpace.sm),
          ],
          _MiniToggle(
            on: model.vbAutoProtect,
            onToggle: (v) => model.setVbAutoProtect(v),
          ),
        ],
      ),
    );
  }
}

/* ---- VB 总线行：名 + LED 灯段表 + 紧凑开关 ----
 * 灯段 12 格，dB 刻度（-54..0，每格 4.5dB；0dB 以上并入顶格）：
 * 低 9 格 success、上 2 格 warning、顶格 error——颜色全取自 palette，
 * 换主题自动跟；熄灭格用 hairline 做"暗槽"，复古调音台味。
 * 心跳约 1/s，灯段天然低刷新；行内另做 100ms 淡入淡出防闪烁即可。 */

class _VbBusRow extends StatelessWidget {
  final String name;
  final double peak;
  final bool live;
  final bool on;
  final ValueChanged<bool> onToggle;
  /// 按路插件处理（2026-10-22）：复选框位于 DSP 开关左侧，
  /// hover 气泡说明语义；勾选 = 挂载的插件处理该路。
  final bool pluginOn;
  final ValueChanged<bool> onPluginToggle;
  /// 桥上报的按路状态：0=关(直通)，1=加载中(仍直通)，2=就绪，
  /// 3=失败/超时(直通)。1/3 都是桥侧收敛后的确定态，动画只由 1 驱动。
  final int state;
  /// 异步启停在途（本地立即置位，心跳收尾）：true=建/挂载中，false=释放中。
  /// 在途期间该路**始终直通**（不断声），开关禁点防命令堆积。
  final bool busy;
  final bool pendingOn;
  const _VbBusRow(
      {required this.name,
      required this.peak,
      required this.live,
      required this.on,
      required this.onToggle,
      required this.pluginOn,
      required this.onPluginToggle,
      this.state = 2,
      this.busy = false,
      this.pendingOn = true});

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 52,
            child: Text(name,
                style: monoOf(p, size: 12,
                    color: live ? p.text : p.textDim)),
          ),
          // 路状态指示（2026-11-07 真机反馈修正）：转圈只在**真的在途**时出现，
          // 且是挂在名称与电平表之间的 10px 角标——行内其余内容（名称、电平表、
          // 复选框、开关）始终原样可见可操作，绝不替换整行。
          // state：0=关(直通) 1=加载中(直通) 2=就绪 3=失败/超时(直通)。
          // 1 只在桥还可能在等的窗口内出现（native 侧集齐/失败/20s 超时一律收敛到
          // 2 或 3）；3 用静态文案，不再转圈。此处**没有**"静态加载中…"分支：
          // 那正是之前"永久挂着看起来在加载"的观感来源。
          if (busy) ...[
            const SizedBox(width: 6),
            _RouteBusyBadge(
              label: pendingOn ? l.vbRouteLoading : l.vbRouteReleasing,
              color: p.accent,
            ),
          ] else if (state == 1) ...[
            const SizedBox(width: 6),
            _RouteBusyBadge(label: l.vbRouteLoading, color: p.accent),
          ] else if (state == 3) ...[
            const SizedBox(width: 6),
            Text(l.vbRouteFailed,
                style: monoOf(p, size: 10, color: p.warning)),
          ] else if (on && state == 0) ...[
            const SizedBox(width: 6),
            Text(l.vbRouteNotApplied,
                style: monoOf(p, size: 10, color: p.textDim)),
          ],
          Expanded(child: _LedMeter(peak: live ? peak : 0.0, on: on)),
          const SizedBox(width: AuraSpace.sm),
          // 按路插件处理复选框（DSP 开关左侧）：视觉密度与 _MiniToggle 对齐。
          // 通道处理开关（右侧）关闭时整组直通、插件不跑；复选框灰显但保留
          // 勾选状态（这是"该路插件是否参与处理"的用户意图）。注意：路开关
          // 才是实例生死——关路会卸载该路实例与效果器/脚本内存，重开时整套
          // 重新加载（重插件 2-4s，期间该路直通并显示"加载中"）。
          Tooltip(
            message: on ? l.vbPluginTooltip : l.vbPluginLockedHint,
            triggerMode: TooltipTriggerMode.tap,
            showDuration: const Duration(seconds: 4),
            child: SizedBox(
              // UX-SET-11：命中触屏抬到 44。
              width: context.touchTargetAtLeast(30),
              height: context.touchTargetAtLeast(28),
              child: Checkbox(
                value: pluginOn,
                onChanged: on ? (v) => onPluginToggle(v ?? false) : null,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
              ),
            ),
          ),
          const SizedBox(width: AuraSpace.sm),
          // 开关始终可操作：加载/释放期间也允许反向点击（取消加载或立刻关回），
          // 命令去重由 model.setVbBus 负责——加载态不得夺走行内控件。
          _MiniToggle(on: on, onToggle: onToggle),
        ],
      ),
    );
    // VB 没给这条总线 buffer（未路由/未分配）：整行置灰，开关照常可用
    // （VB 一旦送数，处理立刻生效）。
    if (!live) return Opacity(opacity: 0.45, child: row);
    return row;
  }
}

class _LedMeter extends StatelessWidget {
  final double peak;
  final bool on;
  const _LedMeter({required this.peak, required this.on});

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    // 线性峰值→dB；底噪以下钳 -60。
    final db = peak <= 0
        ? -60.0
        : (20 * (math.log(peak) / math.ln10)).clamp(-60.0, 3.0);
    // -54dB 起亮，每格 4.5dB，12 格到 0dB。
    final lit = ((db + 54) / 4.5).floor().clamp(0, 12);
    // P0-3：12 格灯段每秒随心跳重绘，隔离重绘区。
    return RepaintBoundary(
      child: SizedBox(
        height: 8,
        child: Row(
          children: [
            for (var i = 0; i < 12; i++)
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(right: i == 11 ? 0 : 3),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 100),
                    curve: Curves.easeOut,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(1.5),
                      color: i < lit
                          ? (i < 9
                              ? p.success
                              : i < 11
                                  ? p.warning
                                  : p.error)
                          : p.hairline,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/* 紧凑开关 30×18：胶囊底 + 滑块点，120ms 位移动画；关=直通。 */

class _MiniToggle extends StatelessWidget {
  final bool on;
  final ValueChanged<bool> onToggle;
  const _MiniToggle({required this.on, required this.onToggle});

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    // UX-SET-11：命中触屏抬到 44，胶囊视觉居中不变。
    return Semantics(
      toggled: on,
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onToggle(!on),
        child: SizedBox(
          width: context.touchTargetAtLeast(30),
          height: context.touchTargetAtLeast(18),
          child: Center(
            child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        width: 30,
        height: 18,
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(9),
          color: on ? p.accent : p.panelRaised,
          border: Border.all(color: on ? p.accent : p.hairline, width: 1),
        ),
        alignment: on ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: on ? p.accentContrast : p.textDim,
          ),
        ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 路开关的"在途"角标：微型进度环 + 文字（如「加载中 · 直通」）。
/// 只在这里重绘，且尺寸固定（不引起行高/列宽跳动）。
class _RouteBusyBadge extends StatelessWidget {
  final String label;
  final Color color;
  const _RouteBusyBadge({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    return RepaintBoundary(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 10,
            height: 10,
            child: CircularProgressIndicator(strokeWidth: 1.6, color: color),
          ),
          const SizedBox(width: 4),
          Text(label, style: monoOf(p, size: 10, color: color)),
        ],
      ),
    );
  }
}



class _ThemeCard extends StatefulWidget {
  final String name;
  final bool selected;
  final List<Color> swatch;
  final VoidCallback onTap;
  const _ThemeCard({
    super.key,
    required this.name,
    required this.selected,
    required this.swatch,
    required this.onTap,
  });

  @override
  State<_ThemeCard> createState() => _ThemeCardState();
}

class _ThemeCardState extends State<_ThemeCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final border = widget.selected
        ? p.accent
        : (_hover ? p.textDim.withValues(alpha: 0.5) : p.hairline);
    // UX-SET-21：选中语义（勾标见名称行）。
    return Semantics(
      button: true,
      selected: widget.selected,
      label: widget.name,
      child: MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: AuraDur.base,
          curve: AuraCurve.standard,
          padding: const EdgeInsets.all(AuraSpace.sm),
          decoration: BoxDecoration(
            color: widget.selected
                ? p.accent.withValues(alpha: 0.06)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(AuraRadius.sm),
            border: Border.all(color: border, width: widget.selected ? 1.5 : 1),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(AuraRadius.xs),
                child: SizedBox(
                  height: 28,
                  child: Row(
                    children: [
                      for (final c in widget.swatch)
                        Expanded(child: Container(color: c)),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AuraSpace.sm),
              AnimatedDefaultTextStyle(
                duration: AuraDur.fast,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: widget.selected ? p.text : p.textDim,
                ),
                child: Row(
                  children: [
                    if (widget.selected) ...[
                      Icon(Icons.check_rounded, size: 13, color: p.accent),
                      const SizedBox(width: 3),
                    ],
                    Expanded(
                      child: Text(widget.name,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }
}

