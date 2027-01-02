part of '../settings_page.dart';

/*
 * settings_test_tab.dart — 测试页（第四十四轮 S4 三段化）
 * 包含：波形生成（正弦/方波/三角/粉噪、0–20000 Hz 对数连续
 * 调频、自动全频段扫频）、使用源测试（单个「打开音频」、
 * 播放/暂停 + 可拖动比率进度条、无时间显示）、调试（调试
 * 模式开关占位段）。波形源与文件源经 AppModel.setSource
 * 唯一互斥点切换——同一时刻只有一个实际发声源。
 */

List<Widget> buildTestTab(BuildContext context, AppModel model) {
  final l = l10nOf(context);

  return [
    // 1. 波形生成
    SectionCard(
      title: l.testWaveTitle,
      hint: PlatformProfile.isAndroid
          ? l.testAndroidDirectHint
          : l.testSrcHint,
      // 播放/停止为符号按钮，随标题同行右对齐（用户 2026-12-04 裁定）。
      keepCompactTrailingInline: true,
      trailing: _WaveGenPlayAction(model: model),
      child: _WaveGenPanel(model: model),
    ),
    // 2. 使用源测试
    SectionCard(
      title: l.testUseSrcTitle,
      hint: PlatformProfile.isAndroid ? l.testAndroidDirectHint : null,
      child: _FileSourcePanel(model: model),
    ),
    // 3. 调试（先占位：仅调试模式开关，接既有 DebugTrace 设施）
    SectionCard(
      title: l.testDebugTitle,
      child: _DebugPanel(model: model),
    ),
  ];
}

/// 极简拖动条（轨道 + 圆钮）：频率对数标尺与文件进度共用。
/// [value] 为 0..1 比率；拖动连续回调 onChanged，松手/点按
/// 落点回调 onChangeEnd（文件定位只在落点发命令）。
class _TestSlider extends StatefulWidget {
  final double value;
  final bool enabled;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;
  final VoidCallback? onChangeCancel;
  const _TestSlider({
    required this.value,
    this.enabled = true,
    this.onChanged,
    this.onChangeEnd,
    this.onChangeCancel,
  });

  @override
  State<_TestSlider> createState() => _TestSliderState();
}

class _TestSliderState extends State<_TestSlider> {
  double? _lastRatio;

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final enabled = widget.enabled;
    final onChanged = widget.onChanged;
    final onChangeEnd = widget.onChangeEnd;
    final v = widget.value.clamp(0.0, 1.0).toDouble();
    return LayoutBuilder(
      builder: (context, c) {
        double ratioAt(double dx) =>
            (dx / c.maxWidth).clamp(0.0, 1.0).toDouble();
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: enabled && onChanged != null
              ? (d) {
                  final r = ratioAt(d.localPosition.dx);
                  onChanged(r);
                  onChangeEnd?.call(r);
                }
              : null,
          onHorizontalDragUpdate: enabled && onChanged != null
              ? (d) {
                  _lastRatio = ratioAt(d.localPosition.dx);
                  onChanged(_lastRatio!);
                }
              : null,
          // APP2-87: 落点用拖动终点比率；取消必须复位拖动态。
          onHorizontalDragEnd: enabled && onChangeEnd != null
              ? (_) => onChangeEnd(_lastRatio ?? v)
              : null,
          onHorizontalDragCancel: () {
            _lastRatio = null;
            widget.onChangeCancel?.call();
          },
          child: SizedBox(
            // UX-SET-10：拖动命中带触屏抬到 44，轨道视觉不变。
            height: context.touchTargetAtLeast(28),
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                Container(
                  height: 4,
                  decoration: BoxDecoration(
                    color: p.hairline,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                FractionallySizedBox(
                  widthFactor: v,
                  child: Container(
                    height: 4,
                    decoration: BoxDecoration(
                      color: enabled ? p.accent : p.textDim,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Align(
                  alignment: Alignment(-1 + 2 * v, 0),
                  child: Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      color: enabled ? p.accent : p.textDim,
                      shape: BoxShape.circle,
                      border: Border.all(color: p.panel, width: 2),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// ASIO 标记 + ? 气泡（第四十八轮 S3 建、第四十九轮 S3
/// 改判）：输入或输出任一端经 ASIO 时测试一律无效，标
/// 记放播放按钮同行右对齐（user 裁定，不再独占一行）。
/// 显隐以合成链谓词 asioInChain 为准（第五十轮 S2 订
/// 正——旧 audioMode 判定在输入 ASIO 拓扑下不亮）。
/// 调用方负责同行布局（Spacer 顶右）。
class _AsioBadge extends StatelessWidget {
  final AppModel model;
  const _AsioBadge({required this.model});

  @override
  Widget build(BuildContext context) {
    if (!model.asioInChain) return const SizedBox.shrink();
    final l = l10nOf(context);
    final p = paletteOf(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('ASIO', style: monoOf(p, size: 12, color: p.textDim)),
        const SizedBox(width: AuraSpace.xs),
        InfoBadge(message: l.testAsioHint),
      ],
    );
  }
}

/// 波形生成卡标题行右侧动作：ASIO 标记 + 播放/停止符号按钮。
/// 2026-12-04（用户裁定）：不再占卡片底部整行，也不带「播放」文字。
class _WaveGenPlayAction extends StatelessWidget {
  final AppModel model;
  const _WaveGenPlayAction({required this.model});

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);
    final p = paletteOf(context);
    return ListenableBuilder(
      listenable: model,
      builder: (_, _) {
        final active = model.waveActive;
        // ASIO 链路下起播无效：起播禁用，停止永远可用（与状态层同口径）。
        final disabled = model.asioInChain && !active;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (model.asioInChain) ...[
              _AsioBadge(model: model),
              const SizedBox(width: AuraSpace.sm),
            ],
            Tooltip(
              message: active ? l.srcStop : l.wavePlay,
              child: InkWell(
                onTap: disabled ? null : () => model.toggleWave(),
                borderRadius: BorderRadius.circular(16),
                // UX-SET-10：命中抬到 44，圆形视觉居中不变。
                child: SizedBox(
                  width: context.touchTargetAtLeast(32),
                  height: context.touchTargetAtLeast(32),
                  child: Center(
                    child: Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: active
                        ? p.error.withValues(alpha: 0.12)
                        : p.panelRaised,
                    border: Border.all(
                      color: active
                          ? p.error.withValues(alpha: 0.6)
                          : p.hairline,
                    ),
                  ),
                  child: Icon(
                    active ? Icons.stop_rounded : Icons.play_arrow_rounded,
                    size: 18,
                    color: disabled ? p.textDim : (active ? p.error : p.accent),
                  ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 波形生成卡：波形四选一 + 对数调频 + 扫频开关 + 播放/停止。
class _WaveGenPanel extends StatelessWidget {
  final AppModel model;
  const _WaveGenPanel({required this.model});

  static double _freqToRatio(double hz) =>
      (math.log(hz) - math.log(20)) / (math.log(20000) - math.log(20));
  static double _ratioToFreq(double r) => (20 * math.pow(1000, r)).toDouble();

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);
    final p = paletteOf(context);
    return ListenableBuilder(
      listenable: model,
      builder: (_, _) {
        final isPink = model.waveShape == 'pink';
        final freqEnabled = !isPink && !model.waveSweep;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AuraSegmented<String>(
              segments: [
                AuraSegment('sine', l.waveSine),
                AuraSegment('square', l.waveSquare),
                AuraSegment('triangle', l.waveTriangle),
                AuraSegment('pink', l.srcPink),
              ],
              selected: model.sourceKind == 'pink' ? 'pink' : model.waveShape,
              onChanged: (v) => model.setWaveShape(v),
            ),
            const SizedBox(height: AuraSpace.md),
            Row(
              children: [
                Text(l.waveFreq, style: labelOf(p, size: 12, color: p.textDim)),
                const Spacer(),
                Text(
                  '${model.waveFreq.round()} Hz',
                  style: monoOf(
                    p,
                    size: 12,
                    color: freqEnabled ? p.text : p.textDim,
                  ),
                ),
              ],
            ),
            _TestSlider(
              value: _freqToRatio(model.waveFreq),
              enabled: freqEnabled,
              onChanged: (r) => model.setWaveFreq(_ratioToFreq(r)),
            ),
            Row(
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 粉噪无频率概念：扫频开关与频率条同口径
                    // 禁用（第四十八轮 S4，user 宾机反馈）。
                    Text(
                      l.waveSweep,
                      style: captionOf(p, color: isPink ? p.textDim : p.text),
                    ),
                    Text(
                      l.waveSweepDesc,
                      style: captionOf(
                        p,
                        color: p.textDim,
                      ).copyWith(fontSize: 11),
                    ),
                  ],
                ),
                const Spacer(),
                AuraSwitch(
                  value: model.waveSweep,
                  onChanged: isPink ? null : (on) => model.setWaveSweep(on),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// 使用源测试卡：左 = 未选提示 / 播放暂停键 + 进度条；
/// 右 = 「打开音频」（wav/mp3 单按钮，可替换当前文件）。
class _FileSourcePanel extends StatefulWidget {
  final AppModel model;
  const _FileSourcePanel({required this.model});

  @override
  State<_FileSourcePanel> createState() => _FileSourcePanelState();
}

class _FileSourcePanelState extends State<_FileSourcePanel> {
  bool _seeking = false;
  double _seekRatio = 0;

  AppModel get model => widget.model;

  Future<void> _openAudio(BuildContext context) async {
    final l = l10nOf(context);
    final path = await AuraPathPickerDialog.show(
      context,
      title: l.testOpenAudio,
      prompt: l.testAudioAnyPrompt,
      allowedExtensions: const ['wav', 'mp3'],
      memorySlot: PathMemory.slotTestAudio,
      confirmLabel: l.testAudioLoad,
    );
    if (path != null) model.setSource('file', path: path);
  }

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);
    final p = paletteOf(context);
    return ListenableBuilder(
      listenable: model,
      builder: (_, _) {
        final hasFile = model.sourcePath.isNotEmpty;
        final filePlaying = model.sourceKind == 'file' && !model.sourcePaused;
        final asioBlocked = model.asioInChain;
        final compact = context.isCompactWidth;
        final openAudioButton = AuraChip(
          l.testOpenAudio,
          icon: Icons.folder_open_outlined,
          onTap: asioBlocked ? null : () => _openAudio(context),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // UX-SET-04：已选文件显示文件名（全路径在 Tooltip）。
            if (hasFile) ...[
              Tooltip(
                message: model.sourcePath,
                child: Text(
                  model.sourcePath.split(RegExp(r'[/\\]')).last,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: captionOf(p, color: p.text),
                ),
              ),
              const SizedBox(height: AuraSpace.xs),
            ],
            Row(
              children: [
                Expanded(
                  child: !hasFile
                      ? Text(
                          l.testNoSource,
                          style: captionOf(p, color: p.textDim),
                        )
                      : Row(
                          children: [
                            GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: asioBlocked
                                  ? null
                                  : () => model.toggleFilePlay(),
                              // UX-SET-10：命中抬到 44，视觉不变。
                              child: SizedBox(
                                width: context.touchTargetAtLeast(32),
                                height: context.touchTargetAtLeast(32),
                                child: Center(
                                  child: Container(
                                width: 32,
                                height: 32,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(color: p.hairline),
                                  color: p.panelRaised,
                                ),
                                child: Icon(
                                  filePlaying
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  size: 18,
                                  color: p.text,
                                ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: AuraSpace.sm),
                            Expanded(
                              child: _TestSlider(
                                value: _seeking
                                    ? _seekRatio
                                    : model.sourcePosRatio,
                                enabled: !asioBlocked,
                                onChanged: (r) => setState(() {
                                  _seeking = true;
                                  _seekRatio = r;
                                }),
                                onChangeEnd: (r) {
                                  model.seekSource(r);
                                  setState(() => _seeking = false);
                                },
                                onChangeCancel: () =>
                                    setState(() => _seeking = false),
                              ),
                            ),
                          ],
                        ),
                ),
                const SizedBox(width: AuraSpace.sm),
                if (model.sourceKind == 'file') ...[
                  AuraChip(
                    l.srcStop,
                    icon: Icons.stop_rounded,
                    danger: true,
                    selected: true,
                    onTap: () => model.setSource('stop'),
                  ),
                  const SizedBox(width: AuraSpace.sm),
                ],
                if (!compact) openAudioButton,
                // ASIO 标记与播放钮同行右对齐（S3 改判）：本行
                // 末位即视觉右端。
                if (asioBlocked) ...[
                  const SizedBox(width: AuraSpace.sm),
                  _AsioBadge(model: model),
                ],
              ],
            ),
            if (compact) ...[
              const SizedBox(height: AuraSpace.xs),
              Align(alignment: Alignment.centerRight, child: openAudioButton),
            ],
            if (model.sourceKind == 'file' && model.fileChannels > 2) ...[
              const SizedBox(height: AuraSpace.sm),
              Wrap(
                spacing: AuraSpace.sm,
                runSpacing: AuraSpace.sm,
                children: [
                  AuraChip(
                    l.src51Fold,
                    icon: Icons.alt_route_rounded,
                    selected: model.source51Mode == 0,
                    onTap: () => model.setSource51Mode(0),
                  ),
                  AuraChip(
                    l.src51Pass,
                    icon: Icons.arrow_forward_rounded,
                    selected: model.source51Mode == 1,
                    onTap: () => model.setSource51Mode(1),
                  ),
                  InfoBadge(message: l.src51Hint),
                ],
              ),
            ],
          ],
        );
      },
    );
  }
}

/// 调试卡：「调试模式」开关（运行时启停既有 DebugTrace，开态时根部 HUD
/// 随之挂载）与 A-07 无效参数预设生成器（重放失败降级真机测试用）。
class _DebugPanel extends StatefulWidget {
  final AppModel model;
  const _DebugPanel({required this.model});

  @override
  State<_DebugPanel> createState() => _DebugPanelState();
}

class _DebugPanelState extends State<_DebugPanel> {
  String? _feedback;
  bool _failed = false;

  void _generateA07Preset() {
    final l = l10nOf(context);
    final name = widget.model.generateInvalidParamTestPreset();
    setState(() {
      _failed = name == null;
      _feedback = name == null ? l.testDebugA07Failed : l.testDebugA07Generated;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);
    final p = paletteOf(context);
    final model = widget.model;
    return ListenableBuilder(
      listenable: model,
      builder: (_, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(l.testDebugMode, style: captionOf(p, color: p.text)),
              const Spacer(),
              AuraSwitch(
                value: model.config.debugMode,
                onChanged: (on) => model.setDebugMode(on),
              ),
            ],
          ),
          const SizedBox(height: AuraSpace.sm),
          Text(l.testDebugA07Hint, style: captionOf(p, color: p.textDim)),
          const SizedBox(height: AuraSpace.sm),
          OutlinedButton(
            key: const ValueKey('testDebugA07Generate'),
            onPressed: _generateA07Preset,
            child: Text(l.testDebugA07Generate),
          ),
          if (_feedback != null) ...[
            const SizedBox(height: AuraSpace.xs),
            Text(
              _feedback!,
              style: captionOf(p, color: _failed ? p.error : p.textDim),
            ),
          ],
        ],
      ),
    );
  }
}
