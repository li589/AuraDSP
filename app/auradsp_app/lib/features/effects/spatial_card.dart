// part of effects_page.dart —— “空间音效” mega 卡（P3）。
// hero：风格三预设 + 极坐标全息声场雷达图（随 width 张开）+ 早期反射包络（随 room 动态伸缩）；
// 空间核心展开；混响 / 脉冲 / 声场（crossfeed+haas）/ 立体声折叠搬入。
// 共享 import 与 EffectsPage/ValueSlider/SectionCard 见父文件。
part of '../effects_page.dart';

/* ---- 09 空间音效（L1 参数化 HRTF + 早期反射；haas 后 / exciter 前） ---- */
class _SpatialCard extends StatelessWidget {
  final AppModel model;
  const _SpatialCard({required this.model});

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);
    final p = paletteOf(context);

    return SectionCard(
      index: kEffectCardIndex['spatial'],
      title: l.spatialTitle,
      titleTooltip: l.spatialHint,
      // 2026-12-04（用户裁定）：空间卡无编号，窄屏下开关仍与标题同行；
      // 只有真正放不下时才由标题文字省略，不再整行下移留白。
      keepCompactTrailingInline: true,
      collapsed: !model.spatialOn,
      latencyMs: model.componentLatency('spatial').ms,
      latencyEnabled: model.isSectionEnabled('spatial'),
      latencyMeasured: model.componentLatency('spatial').measured,
      latencyEstimated: model.componentLatency('spatial').estimated,
      latencyMode: model.componentLatency('spatial').mode,
      latencyProbing: model.isProbingLatency('spatial'),
      onRefreshLatency: AppModel.hasLatencyRefresh('spatial')
          ? () => model.refreshComponentLatency('spatial')
          : null,
      latencyTick: model.getComponentLatencyTick('spatial'),
      trailing: ParamSwitch(
        param: ParamRegistry.spatialEnable,
        model: model,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 风格预设选择（自适应行）
          ParamLabeledChoiceRow(
            param: ParamRegistry.spatialStyle,
            model: model,
            label: l.spatialStyle,
            infoMessage: l.spatialStyleInfo,
            labels: [
              l.spatialStyleCinema,
              l.spatialStyleImaging,
              l.spatialStyleNeutral,
              l.spatialStyleCustom,
            ],
            dropdownOnMobile: true,
          ),
          // BUG-S01：耳机/扬声器输出目标，决定 binaural 是否允许生效。
          ParamLabeledChoiceRow(
            param: ParamRegistry.spatialOutput,
            model: model,
            label: l.spatialOutput,
            infoMessage: l.spatialOutputInfo,
            labels: [
              l.spatialOutputAuto,
              l.spatialOutputHeadphones,
              l.spatialOutputSpeakers,
            ],
          ),
          const SizedBox(height: AuraSpace.sm),

          // 极简物理声场渲染视效
          _SpatialStageView(
            width: model.spatialWidth,
            room: model.spatialRoom,
            center: model.spatialCenter,
            binauralEffective: model.spatialBinauralActive,
            channelCount: model.effectiveChannelCount,
            channelsLayout: model.channelsLayout,
            channelsMode: model.channelsMode,
            motion: model.spatialMotion,
            motionSpeed: model.spatialMotionSpeed,
            headYaw: model.spatialHeadAzim,
            headPitch: model.spatialHeadPitch,
            elevation: model.spatialElevation,
            hrtfActive: model.spatialHrtf && model.hrtfCount > 0,
            autoGain: model.spatialAutoGain,
            outputTarget: model.spatialOutput,
            palette: p,
            active: model.spatialOn,
          ),
          const SizedBox(height: AuraSpace.sm),
          ParamSlider(
            param: ParamRegistry.spatialMix,
            model: model,
            customLabel: l.spatialMix,
            infoMessage: l.spatialMixInfo,
          ),
          const SizedBox(height: AuraSpace.sm),

          // 核心空间控制滑块
          ParamSlider(
            param: ParamRegistry.spatialRoom,
            model: model,
            customLabel: l.spatialRoom,
            infoMessage: l.spatialHintRoom,
          ),
          // Phase 1：虚拟源距离/空气吸收（0 = 旧行为）。
          ParamSlider(
            param: ParamRegistry.spatialDistance,
            model: model,
            customLabel: l.spatialDistance,
            infoMessage: l.spatialDistanceInfo,
          ),
          ParamSlider(
            param: ParamRegistry.spatialLateSend,
            model: model,
            customLabel: l.spatialLateSend,
            infoMessage: l.spatialLateSendInfo,
          ),
          const SizedBox(height: AuraSpace.sm),
          // 2026-12-18（UI 优化）：HRIR 区做成淡背景小卡片——标题与导入按钮
          // 同行（标题+说明气泡靠左、按钮靠右），静态说明并入 InfoBadge，
          // 只保留动态状态（已加载 profile / 错误）为小字。
          Container(
            key: const ValueKey('spatialHrtfCard'),
            padding: const EdgeInsets.all(AuraSpace.sm),
            decoration: BoxDecoration(
              color: p.panel.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(AuraRadius.sm),
              border: Border.all(color: p.hairline.withValues(alpha: 0.45)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              l.spatialHrtfTitle,
                              style: labelOf(p, color: p.text),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 4),
                          InfoBadge(message: l.spatialHrtfHint),
                        ],
                      ),
                    ),
                    const SizedBox(width: 4),
                    TextButton.icon(
                      onPressed:
                          model.hrtfBusy ? null : () => _pickHrtf(context),
                      icon: const Icon(Icons.folder_open, size: 16),
                      label: Text(l.spatialHrtfImport),
                    ),
                    if (model.hrtfCount > 0)
                      TextButton(
                        onPressed: model.clearHrtfProfile,
                        child: Text(l.spatialHrtfClear),
                      ),
                  ],
                ),
                if (model.hrtfError != null || model.hrtfCount > 0) ...[
                  const SizedBox(height: 2),
                  Text(
                    model.hrtfError != null
                        ? '${l.spatialHrtfError}: ${model.hrtfError}'
                        : l.spatialHrtfLoaded(
                            model.hrtfName, model.hrtfCount, model.hrtfTaps),
                    style: captionOf(p,
                            color: model.hrtfError != null
                                ? p.warning
                                : p.textDim)
                        .copyWith(fontSize: 11.5),
                  ),
                ],
                const SizedBox(height: 4),
                _FxParamSwitchRow(
                  param: ParamRegistry.spatialHrtf,
                  model: model,
                  label: l.spatialHrtfUse,
                  infoMessage: l.spatialHrtfUseInfo,
                  enabled: model.spatialOn && model.hrtfCount > 0,
                ),
              ],
            ),
          ),
          const SizedBox(height: AuraSpace.sm),
          ParamSlider(
            param: ParamRegistry.spatialWidth,
            model: model,
            customLabel: l.spatialWidth,
            infoMessage: l.spatialHintWidth,
          ),
          const SizedBox(height: AuraSpace.sm),
          ParamSlider(
            param: ParamRegistry.spatialCenter,
            model: model,
            customLabel: l.spatialCenter,
            infoMessage: l.spatialHintFocus,
          ),
          const SizedBox(height: AuraSpace.sm),
          ParamSlider(
            param: ParamRegistry.spatialElevation,
            model: model,
            customLabel: l.spatialElevation,
            infoMessage: l.spatialElevationInfo,
          ),
          const SizedBox(height: AuraSpace.sm),
          _FxParamSwitchRow(
            param: ParamRegistry.spatialBinaural,
            model: model,
            label: l.spatialBinaural,
            infoMessage: (model.spatialOutput == 2 ||
                    model.effectiveChannelCount < 4)
                ? l.spatialBinauralUnavailable
                : l.spatialBinauralInfo,
            // 扬声器目标或声道不足时双耳无意义：禁用并给出原因，避免
            // 用户打开一个不生效的开关（BUG-S12）。
            enabled: model.spatialOn &&
                model.spatialOutput != 2 &&
                model.effectiveChannelCount >= 4,
            // L-37（2026-12-21）：不生效时不显示 ON（底层值保留，条件
            // 恢复即恢复显示）——此前开关只置灰，仍亮着 ON 误导用户。
            displayValue: (model.spatialOn &&
                    model.spatialOutput != 2 &&
                    model.effectiveChannelCount >= 4)
                ? null
                : false,
          ),
          const SizedBox(height: AuraSpace.sm),
          ParamLabeledChoiceRow(
            param: ParamRegistry.spatialMotion,
            model: model,
            label: l.spatialMotion,
            infoMessage: l.spatialMotionInfo,
            labels: [
              l.spatialMotionNone,
              l.spatialMotionHead,
              l.spatialMotionOrbit,
            ],
          ),
          if (model.spatialMotion == 1) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(l.spatialHeadTrack,
                            style: labelOf(p, color: p.text),
                            overflow: TextOverflow.ellipsis),
                      ),
                      const SizedBox(width: 4),
                      InfoBadge(message: l.spatialHeadTrackInfo),
                    ],
                  ),
                ),
                _HeadPortField(model: model, enabled: model.spatialOn),
                const SizedBox(width: 4),
                ParamSwitch(
                  param: ParamRegistry.spatialHeadTrack,
                  model: model,
                  enabled: model.spatialOn,
                ),
              ],
            ),
            ParamSlider(
              param: ParamRegistry.spatialHeadAzim,
              model: model,
              customLabel: l.spatialHeadAzim,
              infoMessage: l.spatialHeadAzimInfo,
              enabled: model.spatialOn && !model.spatialHeadTrack,
            ),
            ParamSlider(
              param: ParamRegistry.spatialHeadPitch,
              model: model,
              customLabel: l.spatialHeadPitch,
              infoMessage: l.spatialHeadPitchInfo,
              enabled: model.spatialOn && !model.spatialHeadTrack,
            ),
            if (model.spatialHeadTrack)
              Text(l.spatialHeadNoData,
                  style: captionOf(p, color: p.textDim)
                      .copyWith(fontSize: 11.5)),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: model.spatialOn
                    ? () => model.recenterHeadTracking()
                    : null,
                child: Text(l.spatialHeadRecenter),
              ),
            ),
          ],
          if (model.spatialMotion == 2) ...[
            const SizedBox(height: 4),
            // 2026-12-18（UI 优化）：方向选择（正/负角速度）+ 静态说明入气泡。
            Row(
              children: [
                Expanded(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(l.spatialMotionDirection,
                            style: labelOf(p, color: p.text),
                            overflow: TextOverflow.ellipsis),
                      ),
                      const SizedBox(width: 4),
                      InfoBadge(message: l.spatialMotionOrbitInfo),
                    ],
                  ),
                ),
                _OptionChip(
                  label: l.spatialMotionCw,
                  selected: model.spatialMotionSpeed > 0,
                  onTap: () => _setOrbitDirection(clockwise: true),
                ),
                const SizedBox(width: 6),
                _OptionChip(
                  label: l.spatialMotionCcw,
                  selected: model.spatialMotionSpeed < 0,
                  onTap: () => _setOrbitDirection(clockwise: false),
                ),
              ],
            ),
            ParamSlider(
              param: ParamRegistry.spatialMotionSpeed,
              model: model,
              customLabel: l.spatialMotionSpeed,
              infoMessage: l.spatialMotionSpeedInfo,
            ),
          ],
          // BUG-S10：提示按实际路径条件化（双耳模式作用于全部声道；
          // 矩阵路径作用于折叠后的 L/R；离散模式仅 FL/FR）。
          const SizedBox(height: AuraSpace.sm),
          Text(
            model.spatialBinauralActive
                ? l.spatialHintBinauralAll
                : (model.channelsMode == 0 && model.effectiveChannelCount > 2
                    ? l.spatialHintMatrixPath
                    : l.flfrOnlyHint),
            style: captionOf(p, color: p.textDim).copyWith(fontSize: 11.5),
          ),
          const SizedBox(height: AuraSpace.sm),
          // M-23（2026-12-21）：输出增益/自动补偿必须入 OutputGainFrame
          // 并固定在卡片末尾（AGENT.md §3.1 输出门铁律）。
          OutputGainFrame(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ParamOutputGainSlider(
                  param: ParamRegistry.spatialOutGain,
                  model: model,
                  label: l.spatialOutGain,
                  infoMessage: l.spatialHintGain,
                ),
                const SizedBox(height: AuraSpace.xs),
                _FxParamSwitchRow(
                  param: ParamRegistry.spatialAutoGain,
                  model: model,
                  label: l.spatialAutoGain,
                  infoMessage: l.spatialHintLoudness,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 3D 环绕方向：以速度符号表示（正=顺时针，负=逆时针）。
  /// 速度为 0 时取默认 30°/s，否则只翻转符号、保留幅度。
  void _setOrbitDirection({required bool clockwise}) {
    final mag = model.spatialMotionSpeed.abs();
    final magnitude = mag < 0.5 ? 30.0 : mag;
    model.setSpatialMotionSpeed(clockwise ? magnitude : -magnitude);
  }

  Future<void> _pickHrtf(BuildContext context) async {
    final l = l10nOf(context);
    final selected = await AuraPathPickerDialog.show(
      context,
      title: l.spatialHrtfImportTitle,
      mode: ResourcePickMode.directory,
      memorySlot: 'spatialHrtf',
    );
    if (!context.mounted || selected == null) return;
    await model.importHrtfDirectory(selected);
  }
}

/// 头部跟随端口输入框（文字左对齐、输入框在开关左侧；失焦/回车提交）。
class _HeadPortField extends StatefulWidget {
  final AppModel model;
  final bool enabled;
  const _HeadPortField({required this.model, required this.enabled});

  @override
  State<_HeadPortField> createState() => _HeadPortFieldState();
}

class _HeadPortFieldState extends State<_HeadPortField> {
  late final TextEditingController _controller;
  late final FocusNode _focus;
  late int _lastPort;

  @override
  void initState() {
    super.initState();
    _lastPort = widget.model.headTrackerPort;
    _controller = TextEditingController(text: '$_lastPort');
    _focus = FocusNode()..addListener(() {
      if (!_focus.hasFocus) _commit();
    });
  }

  @override
  void didUpdateWidget(covariant _HeadPortField oldWidget) {
    super.didUpdateWidget(oldWidget);
    // APP-21（2026-12-21）：正在编辑（有焦点）时不被外部变更覆盖输入。
    if (_focus.hasFocus) return;
    if (widget.model.headTrackerPort != _lastPort) {
      _lastPort = widget.model.headTrackerPort;
      _controller.text = '$_lastPort';
    }
  }

  void _commit() {
    final raw = _controller.text.trim();
    final v = int.tryParse(raw);
    if (v == null || v < 1 || v > 65535) {
      // APP-21：无效输入给出提示（不再静默回滚）。
      if (raw != '${widget.model.headTrackerPort}') {
        widget.model.postNotice(l10nOf(context).spatialHeadPortInvalid);
      }
      _controller.text = '${widget.model.headTrackerPort}';
      return;
    }
    widget.model.setHeadTrackerPort(v);
    _lastPort = v;
  }

  @override
  void dispose() {
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);
    final p = paletteOf(context);
    return SizedBox(
      width: 92,
      child: TextField(
        controller: _controller,
        focusNode: _focus,
        enabled: widget.enabled,
        keyboardType: TextInputType.number,
        textAlign: TextAlign.center,
        style: monoOf(p, size: 11, color: p.text),
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: InputDecoration(
          isDense: true,
          labelText: l.spatialHeadPort,
          labelStyle: captionOf(p, color: p.textDim).copyWith(fontSize: 10),
          contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AuraRadius.xs),
            borderSide: BorderSide(color: p.hairline),
          ),
        ),
        onSubmitted: (_) => _commit(),
      ),
    );
  }
}
