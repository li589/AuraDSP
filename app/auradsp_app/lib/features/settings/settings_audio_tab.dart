part of '../settings_page.dart';

/*
 * settings_audio_tab.dart — 音频设置页
 * 包含：处理范式与模式、I/O 配置、采样率、声道（数量与模式合并）、
 * 驱动（第四十四轮 S2 重构：原「设备」卡拆 I/O 与驱动两卡、
 * 声道数量与声道模式合一卡、驱动置页末）
 */

List<Widget> buildAudioTab(BuildContext context, AppModel model) {
  final l = l10nOf(context);
  final p = paletteOf(context);

  return [
    // 1. 音频模式。Linux（ADR-012 D-5）无范式分层、直选三模式；其余
    // 平台走三范式（附加模式原地挂载；管线模式端到端流转；ASIO
    // 模式 2026-11-20 重构升为独立范式，子形态二选一）。
    if (PlatformProfile.isAndroid)
      _androidModeCard(context, model)
    else if (PlatformProfile.isLinux)
      _linuxModeCard(context, model)
    else
      SectionCard(
      title: l.audioParadigm,
      hint: l.audioParadigmHint,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 第一级：三大范式选择（切离 APO 的自动卸载在途时全卡
          // 禁选——业主 2026-11-12：等待落定前如何点都不生效）
          AuraSegmented<String>(
            segments: [
              AuraSegment(AudioModes.categoryAttachment, l.paradigmAttachment),
              AuraSegment(AudioModes.categoryPipeline, l.paradigmPipeline),
              AuraSegment(AudioModes.categoryAsio, l.paradigmAsio),
            ],
            selected: model.modeCategory,
            onChanged: model.apoDetachBlocking
                ? null
                : (v) => model.setModeCategory(v),
          ),
          const SizedBox(height: AuraSpace.sm),
          // 第二级：细分形态
          if (model.modeCategory == AudioModes.categoryAttachment) ...[
            Text(l.audioMode, style: labelOf(p, size: 12, color: p.textDim)),
            const SizedBox(height: AuraSpace.xs),
            AuraSegmented<String>(
              segments: [
                AuraSegment(AudioModes.attachSysApo, l.modeSysApo),
                AuraSegment(AudioModes.attachVoicemeeterApi, l.modeVoicemeeterApi),
              ],
              selected: model.attachmentMode,
              onChanged: model.apoDetachBlocking
                  ? null
                  : (v) => model.setAttachmentMode(v),
            ),
          ] else if (model.modeCategory == AudioModes.categoryAsio) ...[
            // ASIO 范式：子形态二选一（虚拟 ASIO = 我们是驱动、
            // DAW 是宿主；ASIO Client = App 是宿主、开第三方
            // 驱动）。本范式下不再出现输入/输出端选择——ASIO
            // 全双工单设备，两线各自的连接配置在下方 I/O 卡
            // （S2 整卡重画；S1 先行为等价搬家）。
            Text(l.audioMode, style: labelOf(p, size: 12, color: p.textDim)),
            const SizedBox(height: AuraSpace.xs),
            AuraSegmented<String>(
              segments: [
                AuraSegment(AudioModes.asioVirtual, l.asioFlavorVirtual,
                    tooltip: l.tooltipInputAsioDriver),
                AuraSegment(AudioModes.asioClient, l.asioFlavorClient,
                    tooltip: l.tooltipOutputAsioClient),
              ],
              selected: model.asioFlavor,
              onChanged: model.apoDetachBlocking
                  ? null
                  : (v) => model.setAsioFlavor(v),
            ),
          ] else ...[
            // 管线模式：输入端 + 输出端（上下文字对齐，帮助提示统一由 InfoBadge 承担）
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(l.pipelineIn, style: labelOf(p, size: 12, color: p.textDim)),
                const SizedBox(width: AuraSpace.xs),
                InfoBadge(message: l.pipelineInHint),
              ],
            ),
            const SizedBox(height: AuraSpace.xs),
            AuraSegmented<String>(
              segments: [
                AuraSegment(AudioModes.inputWasapi, l.inputWasapi,
                    tooltip: l.tooltipInputWasapi),
                AuraSegment(AudioModes.inputVaio, l.inputVaio,
                    tooltip: l.tooltipInputVaio),
              ],
              selected: model.pipelineInput,
              onChanged: model.apoDetachBlocking
                  ? null
                  : (v) => model.setPipelineInput(v),
            ),
            const SizedBox(height: AuraSpace.sm),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(l.pipelineOut, style: labelOf(p, size: 12, color: p.textDim)),
                const SizedBox(width: AuraSpace.xs),
                InfoBadge(message: l.pipelineOutHint),
              ],
            ),
            const SizedBox(height: AuraSpace.xs),
            AuraSegmented<String>(
              segments: [
                AuraSegment(AudioModes.outputWasapi, l.outputWasapi,
                    tooltip: l.tooltipOutputWasapi),
                AuraSegment(AudioModes.outputVaio, l.outputVaio,
                    tooltip: l.tooltipOutputVaio),
              ],
              selected: model.pipelineOutput,
              onChanged: model.apoDetachBlocking
                  ? null
                  : (v) => model.setPipelineOutput(v),
            ),
          ],
        ],
      ),
    ),

    // 1.5 切离 APO 的等待呈现已改为设置页级全覆盖层（第三十五
    // 轮，业主裁定全覆盖）：见 settings_page.dart 的 detachCover
    // 盖层——本页所有区块（含下方设备区）统一被盖，不再在此出卡。

    // 2. I/O 配置（第四十四轮 S2：原「设备」卡拆分——本卡只剩
    // 输入/输出配置本体，驱动信息移至页末驱动卡）
    SectionCard(
      title: l.ioConfigTitle,
      child: _IoConfigPanel(model: model),
    ),

    // 3. 采样率（移入音频页；VB/ASIO 等桥模式跟随驱动，此处作为软件请求值与内部回退基准）
    SectionCard(
      title: l.sampleRate,
      // 全面复审 S2（UI-4）：sysapo 下采样率由端点流格式决定，
      // 与桥模式同型补跟随说明（此前无置灰无说明、可操作不生效）。
      hint: model.audioMode == 'sysapo'
          ? l.sampleRateFollowApo
          : (model.audioMode == 'vbcallback' || model.audioMode == 'asio')
              ? l.sampleRateFollowBridge
              : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AuraSegmented<int>(
            segments: const [
              AuraSegment(44100, '44100'),
              AuraSegment(48000, '48000'),
              AuraSegment(96000, '96000'),
            ],
            selected: model.config.sampleRate,
            onChanged: (v) => model.setSampleRate(v),
          ),
          // 诚实标注实际协商率
          if (model.engineRate > 0 &&
              model.engineRate != model.config.sampleRate) ...[
            const SizedBox(height: AuraSpace.sm),
            Text(
              l.sampleRateDeviceActual(model.engineRate),
              style: captionOf(p, color: p.textDim).copyWith(fontSize: 11),
            ),
          ],
        ],
      ),
    ),

    // 4. 声道（第四十四轮 S2 合并：数量 + 模式 + 填充同卡；
    // 第四十二轮 S2 的全局唯一口径沿用——所有模式都编辑全局
    // 值，引擎侧覆写表休眠；实际生效值看页末驱动卡的引擎
    // 生效值，本卡不再另行「引擎实际生效」行）
    Builder(builder: (context) {
      final shownMode = model.channelsMode;
      final shownFill = model.channelsUpmixFill;
      return SectionCard(
        title: l.channelCardTitle,
        // 全面复审 S2（UI-4）：sysapo 下补归属说明（声道由端点
        // 流格式决定 / 全局设置对所有已附加端点一致）。虚拟 ASIO
        // 下声道数量与驱动档位同源，补一句写注册表、DAW 重连生效
        // （真机 2026-11-21：用户改 7.1 后不知为何仍是 2.0）。
        hint: model.audioMode == 'sysapo'
            ? '${l.channelCountHint}\n${l.channelsFollowApo}\n'
                '${l.channelPhaseA}\n${l.apoChannelsGlobal}'
            : (model.audioMode == 'asio' &&
                    model.asioFlavor == AudioModes.asioVirtual)
                ? '${l.channelCountHint}\n${l.channelPhaseA}\n'
                    '${l.asioDriverChannelsHint}'
                : '${l.channelCountHint}\n${l.channelPhaseA}',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l.channelCount,
                style: labelOf(p, size: 12, color: p.textDim)),
            const SizedBox(height: AuraSpace.xs),
            AuraSegmented<int>(
              segments: [
                AuraSegment(0, l.channelCountAuto),
                const AuraSegment(2, '2.0'),
                const AuraSegment(4, '4.0'),
                const AuraSegment(6, '5.1'),
                const AuraSegment(8, '7.1'),
              ],
              selected: model.channelsCountMode == 0 ? 0 : model.channelsCount,
              onChanged: (v) {
                if (v == 0) {
                  model.setChannelsCountMode(0);
                } else {
                  model.setChannelsCountMode(1);
                  model.setChannelsCount(v);
                }
              },
            ),
            if (model.channelsCountMode == 0) ...[
              const SizedBox(height: AuraSpace.xs),
              Padding(
                padding: const EdgeInsets.only(top: 2, left: 2),
                child: Text(
                  l.channelCountAutoDesc(model.autoEffectiveChannelCount ??
                      model.effectiveChannelCount),
                  style: captionOf(p, color: p.textDim).copyWith(fontSize: 11),
                ),
              ),
            ],
            const SizedBox(height: AuraSpace.md),
            Text(l.channelMode,
                style: labelOf(p, size: 12, color: p.textDim)),
            const SizedBox(height: AuraSpace.xs),
            AuraSegmented<int>(
              segments: [
                AuraSegment(0, l.channelsMatrix),
                AuraSegment(1, l.channelsDiscrete),
              ],
              selected: shownMode.clamp(0, 1),
              onChanged: (v) => model.setInt('channels.mode', v),
            ),
            // [channels.upmix_fill] 仅矩阵模式相关：关闭后立体声源不铺满
            // 未使用声道；环绕源（5.1/7.1 有源声道）与 LFE 直通不受影响。
            if (shownMode == 0) ...[
              const SizedBox(height: AuraSpace.sm),
              Row(
                children: [
                  Text(l.upmixFill, style: captionOf(p, color: p.text)),
                  const Spacer(),
                  AuraSwitch(
                    value: shownFill != 0,
                    onChanged: (on) =>
                        model.setInt('channels.upmix_fill', on ? 1 : 0),
                  ),
                ],
              ),
              const SizedBox(height: AuraSpace.xs),
              Text(
                l.upmixFillHint,
                style: captionOf(p, color: p.textDim).copyWith(fontSize: 11),
              ),
            ],
          ],
        ),
      );
    }),

    // 5. 驱动（第四十四轮 S2：自原「设备」卡拆出、置页末；
    // Linux/Android 分别展示各自后端/引擎状态块）
    SectionCard(
      title: l.driverCardTitle,
      child: PlatformProfile.isAndroid
          ? _AndroidDriverBlocks(model: model)
          : PlatformProfile.isLinux
              ? _LinuxDriverBlocks(model: model)
              : _DriverLayer(model: model),
    ),
  ];
}

/// Linux 三模式直选卡（ADR-012 D-5）：system / virtual / driver。
/// 提示文案由纯决策 linuxModeHintId 收敛（打磨二期）：
/// isolate 的具体失败 note（linuxModeNote，此前只存不用）优先渲染，
/// 其次是默认输出=虚拟 sink 的反馈告警，其余派生提示（驱动缺失 /
/// 采集未建立 / 虚拟就绪指引）按状态旗标给出。
Widget _linuxModeCard(BuildContext context, AppModel model) {
  final l = l10nOf(context);
  final p = paletteOf(context);
  final hintId = linuxModeHintId(
    mode: model.audioMode,
    note: model.linuxModeNote,
    driverLoaded: model.linuxDriverLoaded,
    captureActive: model.linuxCaptureActive,
    virtualSinkPresent: model.linuxVirtualSink,
    defaultIsVirtual: model.linuxDefaultIsVirtual,
  );
  final String? note = switch (hintId) {
    'note:virtual-sink-unavailable' => l.linuxNoteVirtualUnavailable,
    'note:loopback-source-unavailable' => l.linuxNoteLoopbackUnavailable,
    'note:alsa-capture-unavailable' => l.linuxNoteAlsaCaptureUnavailable,
    'note:pulse-unavailable' => l.linuxNotePulseUnavailable,
    'note:capture-lost' => l.linuxNoteCaptureLost,
    'driver-missing' => l.linuxDriverMissingHint,
    'feedback-warning' => l.linuxFeedbackWarning,
    'capture-inactive' => l.linuxCaptureInactiveHint,
    'output-to-virtual' => l.linuxOutputToVirtualHint,
    'virtual-ready' => l.linuxVirtualReadyHint,
    _ => null,
  };
  return SectionCard(
    title: l.audioParadigm,
    hint: l.linuxModeHint,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l.audioMode, style: labelOf(p, size: 12, color: p.textDim)),
        const SizedBox(height: AuraSpace.xs),
        AuraSegmented<String>(
          segments: [
            AuraSegment('system', l.linuxModeSystem),
            AuraSegment('virtual', l.linuxModeVirtual),
            AuraSegment('driver', l.linuxModeDriver),
          ],
          selected: model.audioMode,
          onChanged: (v) => model.setAudioMode(v),
        ),
        if (note != null) ...[
          const SizedBox(height: AuraSpace.sm),
          Text(note, style: labelOf(p, size: 12, color: p.textDim)),
        ],
      ],
    ),
  );
}

/// Android 双模式直选卡（Batch 1 B1-T4）：rootless（应用独立）与 root（Magisk/KSU 模块）。
Widget _androidModeCard(BuildContext context, AppModel model) {
  final l = l10nOf(context);
  final p = paletteOf(context);
  return SectionCard(
    title: l.audioParadigm,
    hint: l.androidModeHint,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l.audioMode, style: labelOf(p, size: 12, color: p.textDim)),
        const SizedBox(height: AuraSpace.xs),
        AuraSegmented<String>(
          segments: [
            AuraSegment('rootless', l.androidModeRootless),
            AuraSegment('root', l.androidModeRoot),
          ],
          selected: model.audioMode == 'root' ? 'root' : 'rootless',
          onChanged: (v) => model.setAudioMode(v),
        ),
        const SizedBox(height: AuraSpace.sm),
        Text(
          l.androidPendingServiceHint,
          style: captionOf(p, color: p.textDim).copyWith(fontSize: 11),
        ),
      ],
    ),
  );
}

@visibleForTesting
Widget buildAndroidModeCardForTest(BuildContext context, AppModel model) =>
    _androidModeCard(context, model);

@visibleForTesting
Widget buildAndroidIoPanelForTest(AppModel model) =>
    _AndroidIoPanel(model: model);

@visibleForTesting
Widget buildAndroidDriverBlocksForTest(AppModel model) =>
    _AndroidDriverBlocks(model: model);
