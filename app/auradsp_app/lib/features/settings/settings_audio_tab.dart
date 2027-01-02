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
    // owner 2026-12-06 裁定：采样率真正可调之前，Android 一律钉死
    // （Linux/Windows 不受影响）——三档置灰、样式不动，卡内如实给出系统会话实际值。
    _sampleRateCard(context, model, pinned: PlatformProfile.isAndroid),

    // 4. 声道（第四十四轮 S2 合并：数量 + 模式 + 填充同卡；
    // 第四十二轮 S2 的全局唯一口径沿用——所有模式都编辑全局
    // 值，引擎侧覆写表休眠；实际生效值看页末驱动卡的引擎
    // 生效值，本卡不再另行「引擎实际生效」行）
    _channelCard(context, model, pinned: PlatformProfile.isAndroid),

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

/// 采样率卡。`pinned` = 本平台把采样率交给系统会话（Android：捕获侧恒
/// 48 kHz、引擎按同一率建，`config.sampleRate` 只是从未被采用的请求值）。
///
/// 钉死态（owner 2026-12-06 裁定 4「UI 钉死但样式不动，其余诚实」）：
/// - 三档照旧排布、字号标签卡片结构一律不动，只把 `onChanged` 置空
///   （AuraSegmented 自带禁用视觉：选中块转 hairline、文字转 textDim）；
/// - 选中位跟随系统实际值，避免高亮一个不生效的配置值；
/// - 卡内**始终**给出实际值说明行（非钉死平台仍维持「仅协商值不等于
///   配置值时才显示」的既有逻辑，零变更）。
///
/// P3（2026-12-06）：说明行不再只报一个数字——HAL `session.state` 里有
/// 会话的真实状态（处理中 / 重建中 / 旁通 / 降级 + 成因）。状态未知
/// （非 Root、首帧未到）时文案与行为与从前完全一致。
Widget _sampleRateCard(BuildContext context, AppModel model,
    {required bool pinned}) {
  final l = l10nOf(context);
  final p = paletteOf(context);
  final caption = captionOf(p, color: p.textDim).copyWith(fontSize: 11);
  final replayFailed = model.sessionReplayFailed ?? 0;
  return SectionCard(
    title: l.sampleRate,
    // 全面复审 S2（UI-4）：sysapo 下采样率由端点流格式决定，
    // 与桥模式同型补跟随说明（此前无置灰无说明、可操作不生效）。
    // 钉死态的实际值交代改由卡内说明行承担，此处逻辑不变。
    hint: model.audioMode == 'sysapo'
        ? l.sampleRateFollowApo
        : (model.audioMode == 'vbcallback' || model.audioMode == 'asio')
            ? l.sampleRateFollowBridge
            : null,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AuraSegmented<int>(
          segments: [
            // 窄屏收紧标签（用户裁定 2026-12-04）：44.1K / 48K / 96K。
            AuraSegment(44100, context.isCompactWidth ? '44.1K' : '44100'),
            AuraSegment(48000, context.isCompactWidth ? '48K' : '48000'),
            AuraSegment(96000, context.isCompactWidth ? '96K' : '96000'),
          ],
          // 选中位跟随**系统实际值**：P3 起 engineRate 在有会话遥测时是
          // 会话真实处理率（可能被系统换到 44.1k/96k），不再恒 48k。
          // 只有落在三档之一时才能高亮（如 88200 无对应档位 → 回落
          // 48k 档，卡内说明行仍报真实值，不让高亮说谎也不让档位失踪）。
          selected: pinned
              ? (_pinnedRateSegments.contains(model.engineRate)
                  ? model.engineRate
                  : kAndroidCaptureRate)
              : model.config.sampleRate,
          onChanged: pinned ? null : (v) => model.setSampleRate(v),
        ),
        if (pinned) ...[
          // 钉死态：系统会话实际采样率 + 会话状态（恒显，不再看配置值差异）。
          const SizedBox(height: AuraSpace.sm),
          Text(
            sessionRatePinnedText(
              l,
              state: model.sessionState,
              reason: model.sessionReason,
              rate: model.engineRate,
            ),
            style: caption,
          ),
          if (replayFailed > 0) ...[
            // 回放漏了参数 → 必须说，否则用户只看到「已接管」却听不见某效果。
            const SizedBox(height: AuraSpace.xs),
            Text(l.sessionReplayFailedHint(replayFailed), style: caption),
          ],
        ] else if (model.outputDeviceRate > 0 &&
            model.outputDeviceRate != model.config.sampleRate) ...[
          // 诚实标注设备实际率（WASAPI 输出设备回落原生率 / VAIO 桥 sr
          // 变化都经 outputInfo / vaiostatus 刷新，不再停留在旧值）
          const SizedBox(height: AuraSpace.sm),
          Text(
            l.sampleRateDeviceActual(model.outputDeviceRate),
            style: caption,
          ),
        ],
      ],
    ),
  );
}

/// 采样率卡钉死态可高亮的三档（与 AuraSegmented 的档位一一对应）。
const List<int> _pinnedRateSegments = <int>[44100, 48000, 96000];

/// HAL 会话状态码 → 采样率卡钉死态说明行（纯函数，测试可直调）。
///
/// - processing / 未知 → 沿用原句「系统会话实际：{rate} Hz · …暂不可调」
///   （行为与 P3 之前完全一致）；
/// - rebuilding → 交代「正在按新采样率重建」（此时旧率已拆、新率未定，
///   只报一个数字会让人以为卡住了）；
/// - degraded(replay_failed) → 引擎仍在处理，只是部分参数未回放成功：
///   不得说成「已旁通」（AND-17）；
/// - pass_through / 其它 degraded → 交代旁通 + 成因（用户必须知道这不是在
///   处理，否则会以为 DSP 坏了）。
String sessionRatePinnedText(
  AppLocalizations l, {
  required int? state,
  required int? reason,
  required int rate,
}) {
  if (state == AndroidSessionState.stateRebuilding) {
    return l.sampleRatePinnedRebuilding(rate);
  }
  if (state == AndroidSessionState.stateDegraded &&
      reason == AndroidSessionState.reasonReplayFailed) {
    return l.sampleRatePinnedReplayFailed(rate);
  }
  if (state == AndroidSessionState.statePassThrough ||
      state == AndroidSessionState.stateDegraded) {
    return l.sampleRatePinnedBypassed(sessionReasonText(l, reason), rate);
  }
  return l.sampleRatePinnedBySystem(rate);
}

/// HAL 会话原因码 → 已本地化文案（纯函数，四种状态 × 主要原因共用）。
String sessionReasonText(AppLocalizations l, int? reason) {
  switch (reason) {
    case AndroidSessionState.reasonUnsupportedWidth:
      return l.sessionReasonUnsupportedWidth;
    case AndroidSessionState.reasonRateOutOfRange:
      return l.sessionReasonRateOutOfRange;
    case AndroidSessionState.reasonEngineReject:
      return l.sessionReasonEngineReject;
    case AndroidSessionState.reasonGeometryMismatch:
      return l.sessionReasonGeometryMismatch;
    case AndroidSessionState.reasonReplayFailed:
      return l.sessionReasonReplayFailed;
    default:
      // none / 未上报 / 未知码：如实说「未上报」，不编造成因。
      return l.sessionReasonUnspecified;
  }
}

/// 声道卡钉死态在旁通/降级时的原因行；处理中 / 重建中 / 未知 → null
/// （此时不该多出一行，宽度说明本身已足够）。
String? sessionChannelReasonText(
  AppLocalizations l, {
  required int? state,
  required int? reason,
}) {
  if (state != AndroidSessionState.statePassThrough &&
      state != AndroidSessionState.stateDegraded) {
    return null;
  }
  // AND-17：replay_failed 的 degraded 仍在处理，声道宽度不是成因。
  if (state == AndroidSessionState.stateDegraded &&
      reason == AndroidSessionState.reasonReplayFailed) {
    return null;
  }
  return l.channelWidthNotApplied(sessionReasonText(l, reason));
}

/// 声道卡（数量 + 模式 + 填充）。
///
/// `pinned` = 本平台把声道宽度交给系统会话（Android：捕获面只有立体声，
/// 引擎按 2 声道建）。钉死态的最小诚实化（owner 2026-12-06 裁定 4）：
/// - 数量档、模式档置灰（`onChanged: null`），排布/字号/层级不动；
/// - 数量下补一行「宽度由系统会话决定（当前 n 声道）」，n 取显示唯一
///   口径 `displayChannelCount`（流活跃时为流真值），替代原「自动协商
///   生效中」行（Android 上没有协商）；
/// - 模式下补一行「系统级多声道支持落地后开放」；
/// - hint 去掉「也可手动锁定 …」（不可点，那句已不成立），保留多声道
///   处理策略说明；填充开关仍可用（只影响矩阵上混，不改声道数）。
Widget _channelCard(BuildContext context, AppModel model,
    {required bool pinned}) {
  final l = l10nOf(context);
  final p = paletteOf(context);
  final shownMode = model.channelsMode;
  final shownFill = model.channelsUpmixFill;
  final caption = captionOf(p, color: p.textDim).copyWith(fontSize: 11);
  // P3：HAL 会话旁通/降级时的成因（否则 null —— 不多出一行）。
  final String? widthReason = pinned
      ? sessionChannelReasonText(l,
          state: model.sessionState, reason: model.sessionReason)
      : null;
  // 全面复审 S2（UI-4）：sysapo 下补归属说明（声道由端点
  // 流格式决定 / 全局设置对所有已附加端点一致）。虚拟 ASIO
  // 下声道数量与驱动档位同源，补一句写注册表、DAW 重连生效
  // （真机 2026-11-21：用户改 7.1 后不知为何仍是 2.0）。
  final String hint;
  if (pinned) {
    hint = l.channelPhaseA;
  } else if (model.audioMode == 'sysapo') {
    hint = '${l.channelCountHint}\n${l.channelsFollowApo}\n'
        '${l.channelPhaseA}\n${l.apoChannelsGlobal}';
  } else if (model.audioMode == 'asio' &&
      model.asioFlavor == AudioModes.asioVirtual) {
    hint = '${l.channelCountHint}\n${l.channelPhaseA}\n'
        '${l.asioDriverChannelsHint}';
  } else {
    hint = '${l.channelCountHint}\n${l.channelPhaseA}';
  }
  return SectionCard(
    title: l.channelCardTitle,
    hint: hint,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l.channelCount, style: labelOf(p, size: 12, color: p.textDim)),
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
          onChanged: pinned
              ? null
              : (v) {
                  if (v == 0) {
                    model.setChannelsCountMode(0);
                  } else {
                    // APP2-90：档位 + 数值一次落地，不先按存量旧值重派。
                    model.setManualChannelsCount(v);
                  }
                },
        ),
        if (pinned) ...[
          const SizedBox(height: AuraSpace.xs),
          Padding(
            padding: const EdgeInsets.only(top: 2, left: 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  // P3：宽度取真实数据面宽度（Root 下 = HAL 会话上报值），
                  // Rootless / 桌面维持原合成口径。
                  l.channelWidthPinnedBySystem(model.displayChannelCount),
                  style: caption,
                ),
                if (widthReason != null) ...[
                  // 旁通/降级时多交代一行成因：宽度没生效必须说清为什么，
                  // 否则「当前 2 声道」会被读成「系统只给 2 声道」。
                  const SizedBox(height: AuraSpace.xs),
                  Text(widthReason, style: caption),
                ],
              ],
            ),
          ),
        ] else if (model.channelsCountMode == 0) ...[
          const SizedBox(height: AuraSpace.xs),
          Padding(
            padding: const EdgeInsets.only(top: 2, left: 2),
            child: Text(
              l.channelCountAutoDesc(model.autoEffectiveChannelCount ??
                  model.effectiveChannelCount),
              style: caption,
            ),
          ),
        ] else if (model.effectiveManualChannelCount <
            model.channelsCount) ...[
          // 手动值高于输出路径能力：说明生效宽被钳到多少、为何无效，
          // 不再让用户把「切了没反应」误判成开关失效。
          const SizedBox(height: AuraSpace.xs),
          Padding(
            padding: const EdgeInsets.only(top: 2, left: 2),
            child: Text(
              l.channelCountClampedDesc(model.effectiveManualChannelCount),
              style: caption,
            ),
          ),
        ],
        const SizedBox(height: AuraSpace.md),
        Text(l.channelMode, style: labelOf(p, size: 12, color: p.textDim)),
        const SizedBox(height: AuraSpace.xs),
        AuraSegmented<int>(
          segments: [
            AuraSegment(0, l.channelsMatrix),
            AuraSegment(1, l.channelsDiscrete),
          ],
          selected: shownMode.clamp(0, 1),
          onChanged: pinned ? null : (v) => model.setInt('channels.mode', v),
        ),

        if (pinned) ...[
          const SizedBox(height: AuraSpace.xs),
          Text(l.channelModePendingHal, style: caption),
        ],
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
          Text(l.upmixFillHint, style: caption),
        ],
      ],
    ),
  );
}

/// Linux 两模式直选卡（ADR-012 D-5）：virtual / driver
/// （system 于 2026-12-09 业主裁定取消）。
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
        // 声道说明（2026-12-08）：Linux 两模式都受系统默认输出布局约束，
        // 这里把「系统给的是几声道」摆到明面，并给出改法——此前用户只能
        // 猜「是不是 App 只支持 2.0」。
        const SizedBox(height: AuraSpace.sm),
        Text(
          l.linuxSinkChannelsHint,
          style: labelOf(p, size: 11, color: p.textDim),
        ),
      ],
    ),
  );
}

/// Android 模式卡（B5b 首版四段直选 → B5c/M-A4 两层改版）：
/// 一级 Rootless / Root 选项卡，二级为该分组下两个模式的磁贴
/// （窄屏 2 列不拥挤，对齐 Windows 范式的两级选择）。
Widget _androidModeCard(BuildContext context, AppModel model) =>
    _AndroidModeCard(model: model);

class _AndroidModeCard extends StatefulWidget {
  const _AndroidModeCard({required this.model});

  final AppModel model;

  @override
  State<_AndroidModeCard> createState() => _AndroidModeCardState();
}

class _AndroidModeCardState extends State<_AndroidModeCard>
    with WidgetsBindingObserver {
  late String _family;
  late String _lastAudioMode;
  late String _lastSnapshot;

  AppModel get model => widget.model;

  /// A-03：卡片只关心与 Android 模式/探测/会话列表/应用图标/勾选相关的
  /// 状态；其它参数或 viz 通知不重建（设置页整卡较重）。此前只跟踪
  /// audioMode，刷新按钮更新探测与会话后卡片不重建，界面停在旧文案。
  String _snapshot() => [
        model.audioMode,
        identityHashCode(model.androidModeProbe),
        identityHashCode(model.shizukuSessions),
        identityHashCode(model.rootSessions),
        identityHashCode(model.appIcons),
        model.appListPermissionAvailable,
        model.appListPermissionGranted,
        model.config.androidCaptureUids.join(','),
      ].join('|');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lastAudioMode = model.audioMode;
    _lastSnapshot = _snapshot();
    _family = AndroidProcessingMode.fromId(_lastAudioMode)?.family ??
        AndroidProcessingMode.familyRootless;
    model.addListener(_onModelChanged);
    // 进入设置页时刷新探测：用户可能刚安装/启动 Shizuku 后回来。
    unawaited(model.refreshAndroidModeProbe());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 从 Shizuku / 授权框返回前台：重新探测，避免运行/授权状态陈旧。
    if (state == AppLifecycleState.resumed && mounted) {
      unawaited(model.refreshAndroidModeProbe());
    }
  }

  @override
  void didUpdateWidget(covariant _AndroidModeCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.model != widget.model) {
      oldWidget.model.removeListener(_onModelChanged);
      widget.model.addListener(_onModelChanged);
    }
    _lastSnapshot = _snapshot();
    _syncFamilyFromModel(notify: false);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    model.removeListener(_onModelChanged);
    super.dispose();
  }

  void _onModelChanged() {
    final snap = _snapshot();
    if (snap == _lastSnapshot) return;
    _lastSnapshot = snap;
    if (!mounted) return;
    setState(() => _syncFamilyFromModel(notify: false));
  }

  void _syncFamilyFromModel({required bool notify}) {
    if (model.audioMode == _lastAudioMode) return;
    _lastAudioMode = model.audioMode;
    final nextFamily = AndroidProcessingMode.fromId(_lastAudioMode)?.family ??
        AndroidProcessingMode.familyRootless;
    if (nextFamily != _family) {
      if (notify && mounted) {
        setState(() => _family = nextFamily);
      } else {
        _family = nextFamily;
      }
    }
  }

  void _pickFamily(String family) {
    if (family == _family) return;
    setState(() => _family = family);
    // 切换分组时刷新探测：root/模块/Shizuku 状态可能刚刚变化
    //（装模块 / 安装或启动 Shizuku / 授权）。
    unawaited(model.refreshAndroidModeProbe());
  }

  Future<void> _pickMode(AndroidProcessingMode mode) async {
    // 普通独占：媒体输入 + 闹钟输出、媒体音量压零，行为对用户不直观。
    // 每次点击该磁贴都弹出说明（文字 + 循环图示）——即使当前已是该模式
    // （rootless 是 Android 默认模式，首次可能从未「切换」过）；首次必须
    // 读满 3 秒才能确认，确认过一次后只弹框、不再限时（2026-12-04 user 裁定）。
    if (mode == AndroidProcessingMode.rootlessExclusive) {
      final firstTime = !model.config.rootlessExclusiveNoticeSeen;
      final ok = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        barrierColor: Colors.black.withValues(alpha: 0.6),
        builder: (_) => _RootlessExclusiveNoticeDialog(firstTime: firstTime),
      );
      if (!mounted || ok != true) return;
      if (firstTime) {
        model.config.rootlessExclusiveNoticeSeen = true;
        model.persistRoutingChange();
      }
    }
    if (!mounted) return;
    model.setAudioMode(mode.id);
    if (mode.requiresShizuku) model.refreshAndroidModeProbe();
  }

  bool _enabled(AndroidModeResolver resolver, AndroidProcessingMode mode) =>
      resolver.availability(mode).available;

  String _title(AppLocalizations l, AndroidProcessingMode m) => switch (m) {
        AndroidProcessingMode.rootlessExclusive => l.androidModePlain,
        AndroidProcessingMode.rootlessAttach => l.androidModeAttach,
        AndroidProcessingMode.rootlessShizuku => l.androidModeShizukuShort,
        AndroidProcessingMode.rootClassic => l.androidModeClassic,
        AndroidProcessingMode.rootEnhanced => l.androidModeEnhanced,
        AndroidProcessingMode.systemFx => l.androidModeSystemFx,
      };

  String _subtitle(AppLocalizations l, AndroidProcessingMode m) => switch (m) {
        AndroidProcessingMode.rootlessExclusive => l.androidModePlainDesc,
        AndroidProcessingMode.rootlessAttach => l.androidModeAttachDesc,
        AndroidProcessingMode.rootlessShizuku => l.androidModeShizukuDesc,
        AndroidProcessingMode.rootClassic => l.androidModeClassicDesc,
        AndroidProcessingMode.rootEnhanced => l.androidModeEnhancedDesc,
        AndroidProcessingMode.systemFx => l.androidModeSystemFxDesc,
      };

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);
    final p = paletteOf(context);
    final current = AndroidProcessingMode.fromId(model.audioMode);
    final resolver = AndroidModeResolver(probe: model.androidModeProbe);
    final modes = AndroidProcessingMode.modesOf(_family);
    final caption = captionOf(p, color: p.textDim).copyWith(fontSize: 11);

    return SectionCard(
      title: l.audioParadigm,
      hint: l.androidModeHint,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l.audioMode, style: labelOf(p, size: 12, color: p.textDim)),
          const SizedBox(height: AuraSpace.xs),
          // 一级：Rootless / Root 接入形态
          AuraSegmented<String>(
            segments: [
              AuraSegment(
                  AndroidProcessingMode.familyRootless, l.androidModeRootless),
              AuraSegment(AndroidProcessingMode.familyRoot, l.androidModeRoot),
            ],
            selected: _family,
            onChanged: _pickFamily,
          ),
          const SizedBox(height: AuraSpace.sm),
          // 二级：该分组下的模式（Rootless 4 个 / Root 2 个）。
          // 用 Wrap 两列排布：窄屏不挤，多出的自动换到下一行。
          LayoutBuilder(
            builder: (ctx, box) {
              final tileW = math.max(0.0, (box.maxWidth - AuraSpace.xs) / 2);
              return Wrap(
                spacing: AuraSpace.xs,
                runSpacing: AuraSpace.xs,
                children: [
                  for (final mode in modes)
                    SizedBox(
                      width: tileW,
                      child: _AndroidModeTile(
                        title: _title(l, mode),
                        subtitle: _subtitle(l, mode),
                        selected: current == mode,
                        enabled: _enabled(resolver, mode),
                        // UX-SET-21：禁用磁贴点按说明原因。
                        disabledReason: switch (
                            resolver.availability(mode).reason) {
                          ModeUnavailableReason.rootMissing =>
                            l.setUxModeUnavailableRoot,
                          ModeUnavailableReason.moduleMissing =>
                            l.setUxModeUnavailableModule,
                          ModeUnavailableReason.shizukuMissing =>
                            l.androidShizukuNotInstalled,
                          ModeUnavailableReason.none => null,
                        },
                        onTap: () => _pickMode(mode),
                      ),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: AuraSpace.sm),
          if (_family == AndroidProcessingMode.familyRootless)
            if (model.audioMode == 'rootless_shizuku')
              _shizukuStatusBlock(context, model)
            else if (model.audioMode == AndroidProcessingMode.rootlessAttach.id)
              _attachStatusBlock(context, model)
            else if (model.audioMode == AndroidProcessingMode.systemFx.id)
              Text(l.androidModeSystemFxHint, style: caption)
            else
              Text(l.androidPendingServiceHint, style: caption)
          else if (model.audioMode == AndroidProcessingMode.rootEnhanced.id)
            resolver
                    .availability(AndroidProcessingMode.rootEnhanced)
                    .available
                ? _rootEnhancedListBlock(context, model)
                : Text(l.androidRootUnavailableHint, style: caption)
          else if (!resolver
              .availability(AndroidProcessingMode.rootClassic)
              .available)
            Text(l.androidRootUnavailableHint, style: caption)
          else
            Text(l.androidModeClassicHint, style: caption),
        ],
      ),
    );
  }
}

/// 二级模式磁贴（标题 + 一行说明，选中态高亮边框）。
class _AndroidModeTile extends StatelessWidget {
  const _AndroidModeTile({
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.enabled,
    this.disabledReason,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final bool selected;
  final bool enabled;
  final String? disabledReason;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    // UX-SET-21：选中语义+勾标；禁用可点出原因。
    return Semantics(
      button: true,
      selected: selected,
      enabled: enabled,
      label: title,
      child: Opacity(
      opacity: enabled ? 1 : 0.45,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled
            ? onTap
            : (disabledReason == null
                ? null
                : () => showAuraChoiceDialog<bool>(
                      context: context,
                      title: title,
                      message: disabledReason,
                      blocking: false,
                      actions: [
                        AuraChoiceAction(
                          label: l10nOf(context).setUxOk,
                          value: true,
                          primary: true,
                        ),
                      ],
                    )),
        child: Container(
          padding: const EdgeInsets.symmetric(
              horizontal: AuraSpace.sm, vertical: AuraSpace.xs),
          decoration: BoxDecoration(
            color: selected ? p.panelRaised : Colors.transparent,
            borderRadius: BorderRadius.circular(AuraRadius.sm),
            border: Border.all(
              color: selected ? p.accent : p.hairline,
              width: selected ? 1.4 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (selected) ...[
                    Icon(Icons.check_rounded, size: 13, color: p.accent),
                    const SizedBox(width: 3),
                  ],
                  Expanded(
                    child: Text(title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: labelOf(p,
                            size: 12,
                            color: selected ? p.accent : p.text)),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: captionOf(p, color: p.textDim).copyWith(fontSize: 10.5),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }
}

/// Rootless 附加模式的会话权限块：DUMP 已授予 → 就绪；未授予 → 可借
/// 已就绪的 Shizuku 一键补授权，或给出一次性 ADB 命令（无需 Shizuku 常驻）。
Widget _attachStatusBlock(BuildContext context, AppModel model) {
  final l = l10nOf(context);
  final p = paletteOf(context);
  final probe = model.androidModeProbe;
  final caption = captionOf(p, color: p.textDim).copyWith(fontSize: 11);
  final rows = <Widget>[
    Text(l.androidAttachHint, style: caption),
    const SizedBox(height: AuraSpace.xs),
  ];
  if (probe.dumpGranted) {
    rows.add(Text(
      l.androidAttachDumpReady,
      style: caption.copyWith(color: p.success),
    ));
  } else {
    rows.add(Text(
      l.androidAttachDumpMissing,
      style: caption.copyWith(color: p.warning),
    ));
    if (probe.shizukuRunning && probe.shizukuGranted) {
      rows.add(const SizedBox(height: AuraSpace.xs));
      rows.add(
        Align(
          alignment: Alignment.centerLeft,
          child: AuraChip(
            l.androidAttachGrantDump,
            icon: Icons.verified_user_outlined,
            onTap: () => model.grantSessionDump(),
          ),
        ),
      );
    } else {
      rows.add(const SizedBox(height: AuraSpace.xs));
      rows.add(
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(
            horizontal: AuraSpace.sm,
            vertical: AuraSpace.xs,
          ),
          decoration: BoxDecoration(
            color: p.panelRaised,
            borderRadius: BorderRadius.circular(AuraRadius.sm),
            border: Border.all(color: p.hairline),
          ),
          child: SelectableText(
            l.androidAttachDumpAdb,
            style: caption.copyWith(fontFamily: 'monospace'),
          ),
        ),
      );
    }
  }
  return Column(crossAxisAlignment: CrossAxisAlignment.start, children: rows);
}

/// 会话列表应用图标（A-05 第 9 轮）：仅当已获得「获取应用列表」权限并
/// 取到该包图标时渲染 26px 圆角图标；无权限/无图标返回零尺寸，保持原布局。
Widget _sessionAppIcon(AppModel model, String packageName) {
  final bytes = model.appIcons[packageName];
  if (bytes == null) return const SizedBox.shrink();
  return Padding(
    padding: const EdgeInsets.only(right: AuraSpace.xs),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: Image.memory(
        bytes,
        width: 26,
        height: 26,
        fit: BoxFit.cover,
        gaplessPlayback: true,
      ),
    ),
  );
}

/// 有「获取应用列表」权限入口但尚未授予时的授权 chip（无该权限的设备不显示）。
Widget? _appListPermissionChip(
  BuildContext context,
  AppModel model,
  AppLocalizations l,
) {
  if (!model.appListPermissionAvailable || model.appListPermissionGranted) {
    return null;
  }
  return Align(
    alignment: Alignment.centerLeft,
    child: AuraChip(
      l.androidAppListGrant,
      icon: Icons.apps,
      onTap: () => model.requestAppListPermission(),
    ),
  );
}

/// Shizuku 模式的引导块：未安装 → 未运行 → 未授权 → 就绪（会话名单）。
Widget _shizukuStatusBlock(BuildContext context, AppModel model) {
  final l = l10nOf(context);
  final p = paletteOf(context);
  final probe = model.androidModeProbe;
  final caption = captionOf(p, color: p.textDim).copyWith(fontSize: 11);
  final rows = <Widget>[];

  final refreshChip = AuraChip(
    l.androidShizukuRefresh,
    icon: Icons.refresh,
    onTap: () => model.refreshShizukuStatus(),
  );
  if (!probe.shizukuInstalled) {
    rows.add(Text(l.androidShizukuNotInstalled, style: caption));
    rows.add(const SizedBox(height: AuraSpace.xs));
    rows.add(Align(
      alignment: Alignment.centerLeft,
      child: refreshChip,
    ));
  } else if (!probe.shizukuRunning) {
    rows.add(Text(l.androidShizukuNotRunning, style: caption));
    rows.add(const SizedBox(height: AuraSpace.xs));
    rows.add(Wrap(
      spacing: AuraSpace.xs,
      runSpacing: AuraSpace.xs,
      children: [
        AuraChip(
          l.androidShizukuOpen,
          icon: Icons.open_in_new,
          onTap: () async {
            await model.openShizukuApp();
            // 用户可能刚在 Shizuku 里启动了服务，稍候刷新一次探测
            await Future<void>.delayed(const Duration(milliseconds: 800));
            await model.refreshAndroidModeProbe();
          },
        ),
        refreshChip,
      ],
    ));
  } else if (!probe.shizukuGranted) {
    rows.add(Text(l.androidShizukuNotGranted, style: caption));
    rows.add(const SizedBox(height: AuraSpace.xs));
    rows.add(Wrap(
      spacing: AuraSpace.xs,
      runSpacing: AuraSpace.xs,
      children: [
        AuraChip(
          l.androidShizukuRequest,
          icon: Icons.verified_user_outlined,
          onTap: () => model.requestShizukuPermission(),
        ),
        refreshChip,
      ],
    ));
  } else {
    rows.add(Text(l.androidShizukuReady, style: caption));
    rows.add(const SizedBox(height: AuraSpace.xs));
    final chips = <Widget>[refreshChip];
    final permChip = _appListPermissionChip(context, model, l);
    if (permChip != null) chips.add(permChip);
    rows.add(Wrap(
      spacing: AuraSpace.xs,
      runSpacing: AuraSpace.xs,
      children: chips,
    ));
    final sessions = model.shizukuSessions;
    if (sessions.isEmpty) {
      rows.add(const SizedBox(height: AuraSpace.xs));
      rows.add(Text(l.androidSessionsEmpty, style: caption));
    } else {
      rows.add(const SizedBox(height: AuraSpace.sm));
      rows.add(Text(l.androidSessionsTitle,
          style: labelOf(p, size: 12, color: p.textDim)));
      final selected = model.config.androidCaptureUids;
      rows.add(ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 280),
        child: ListView(
          key: const ValueKey('shizuku-session-list'),
          shrinkWrap: true,
          primary: false,
          padding: EdgeInsets.zero,
          children: [
            for (final s in sessions)
              InkWell(
                onTap: s.captureAllowed
                    ? () => model.toggleShizukuUid(s.uid)
                    : null,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      Checkbox(
                        value: selected.contains(s.uid),
                        onChanged: s.captureAllowed
                            ? (_) => model.toggleShizukuUid(s.uid)
                            : null,
                        visualDensity: VisualDensity.compact,
                      ),
                      _sessionAppIcon(model, s.packageName),
                      Expanded(
                        // UX-SET-30：末段名作标题、完整包名作副行，便于认应用。
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s.packageName.split('.').last,
                              style: caption.copyWith(
                                fontSize: 12.5,
                                color: s.captureAllowed ? p.text : p.textDim,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              s.captureAllowed
                                  ? s.packageName
                                  : '${s.packageName}（${l.androidSessionBlocked}）',
                              style: caption.copyWith(
                                fontSize: 12,
                                color: s.captureAllowed ? p.text : p.textDim,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ));
      rows.add(Text(l.androidSessionsHint, style: caption));
    }
  }
  return Column(crossAxisAlignment: CrossAxisAlignment.start, children: rows);
}

/// Root 增强模式的名单块：已接入计数 + 刷新 + 当前出声应用勾选。
/// 与 Shizuku 共用同一份 uid 名单（config.androidCaptureUids）：
/// 不勾选任何应用 = 处理全部；改动在下一轮 2s 轮询即生效。
Widget _rootEnhancedListBlock(BuildContext context, AppModel model) {
  final l = l10nOf(context);
  final p = paletteOf(context);
  final caption = captionOf(p, color: p.textDim).copyWith(fontSize: 11);
  final rows = <Widget>[];

  rows.add(Text(
    model.rootEnhancedSessionCount > 0
        ? l.androidEnhancedAttached(model.rootEnhancedSessionCount)
        : l.androidModeEnhancedDesc,
    style: caption,
  ));
  rows.add(const SizedBox(height: AuraSpace.xs));
  final chips = <Widget>[
    AuraChip(
      l.androidShizukuRefresh,
      icon: Icons.refresh,
      onTap: () => model.refreshRootSessions(),
    ),
  ];
  final permChip = _appListPermissionChip(context, model, l);
  if (permChip != null) chips.add(permChip);
  rows.add(Wrap(
    spacing: AuraSpace.xs,
    runSpacing: AuraSpace.xs,
    children: chips,
  ));
  final sessions = model.rootSessions;
  if (sessions.isEmpty) {
    rows.add(const SizedBox(height: AuraSpace.xs));
    rows.add(Text(l.androidSessionsEmpty, style: caption));
  } else {
    rows.add(const SizedBox(height: AuraSpace.sm));
    rows.add(Text(l.androidSessionsTitle,
        style: labelOf(p, size: 12, color: p.textDim)));
    final selected = model.config.androidCaptureUids;
    rows.add(ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 280),
      child: ListView(
        key: const ValueKey('root-session-list'),
        shrinkWrap: true,
        primary: false,
        padding: EdgeInsets.zero,
        children: [
          for (final s in sessions)
            InkWell(
              onTap: () => model.toggleProcessingUid(s.uid),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Checkbox(
                      value: selected.contains(s.uid),
                      onChanged: (_) => model.toggleProcessingUid(s.uid),
                      visualDensity: VisualDensity.compact,
                    ),
                    _sessionAppIcon(model, s.packageName),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            s.packageName.split('.').last,
                            style: caption.copyWith(
                                fontSize: 12.5, color: p.text),
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            s.packageName,
                            style: caption,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    ));
  }
  rows.add(const SizedBox(height: AuraSpace.xs));
  rows.add(Text(l.androidEnhancedAllHint, style: caption));
  return Column(crossAxisAlignment: CrossAxisAlignment.start, children: rows);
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

/// 采样率卡测试入口。`pinned` 对应生产侧的 `PlatformProfile.isAndroid`：
/// host 单测（Windows）无法改平台事实，故把判据作为入参暴露，钉死态与
/// 非钉死态两条路径都可断言（见 test/settings_android_mode_test.dart）。
@visibleForTesting
Widget buildSampleRateCardForTest(BuildContext context, AppModel model,
        {bool pinned = false}) =>
    _sampleRateCard(context, model, pinned: pinned);

/// 声道卡测试入口（同上：`pinned` = 生产侧的 `PlatformProfile.isAndroid`）。
@visibleForTesting
Widget buildChannelCardForTest(BuildContext context, AppModel model,
        {bool pinned = false}) =>
    _channelCard(context, model, pinned: pinned);

/* ---- 普通独占模式说明框（2026-12-04）：文字 + 循环图示 + 首次 3 秒 ---- */

class _RootlessExclusiveNoticeDialog extends StatefulWidget {
  const _RootlessExclusiveNoticeDialog({required this.firstTime});

  /// 首次进入：确认按钮锁定 3 秒（倒计时），迫使阅读；之后只弹框不限时。
  final bool firstTime;

  @override
  State<_RootlessExclusiveNoticeDialog> createState() =>
      _RootlessExclusiveNoticeDialogState();
}

class _RootlessExclusiveNoticeDialogState
    extends State<_RootlessExclusiveNoticeDialog>
    with SingleTickerProviderStateMixin {
  static const int _waitSeconds = 3;

  late final AnimationController _loop;
  Timer? _ticker;
  int _remaining = _waitSeconds;

  @override
  void initState() {
    super.initState();
    // 循环动画：媒体 → AuraDSP → 闹钟的流向示意（2.4s 一圈）。
    _loop = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    )..repeat();
    if (widget.firstTime) {
      _ticker = Timer.periodic(const Duration(seconds: 1), (t) {
        if (!mounted) return;
        setState(() => _remaining--);
        if (_remaining <= 0) {
          t.cancel();
          _ticker = null;
        }
      });
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _loop.dispose();
    super.dispose();
  }

  bool get _locked => widget.firstTime && _remaining > 0;

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);
    // AlertDialog 默认左右各 40 内缩：内容宽度必须再留出这部分，否则窄屏
    // （360dp）会超出对话框内容区 8px。
    final width = math.min(380.0, MediaQuery.sizeOf(context).width - 96);
    // UX-SET-32：首次锁定期间返回键与点框外同口径拦截，读满才放行；
    // 非首次可返回取消（与取消钮一致）。
    return PopScope(
      canPop: !_locked,
      child: AlertDialog(
      backgroundColor: p.panel,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AuraRadius.md),
        side: BorderSide(color: p.hairline),
      ),
      titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
      contentPadding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
      actionsPadding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
      title: Row(
        children: [
          Icon(Icons.headphones_rounded, size: 18, color: p.accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              l.exclusiveNoticeTitle,
              style: sectionOf(p).copyWith(fontSize: 15),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: width,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _diagram(l, p),
              const SizedBox(height: AuraSpace.md),
              _line(p, Icons.music_note_rounded, l.exclusiveNoticeMedia),
              const SizedBox(height: AuraSpace.sm),
              _line(p, Icons.alarm_rounded, l.exclusiveNoticeAlarm),
              const SizedBox(height: AuraSpace.sm),
              _line(
                p,
                Icons.headphones_rounded,
                l.exclusiveNoticeHeadphone,
                color: p.warning,
              ),
              const SizedBox(height: AuraSpace.sm),
              _line(
                p,
                Icons.volume_off_rounded,
                l.exclusiveNoticeMuted,
                color: p.warning,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l.dlgCancel),
        ),
        FilledButton(
          onPressed: _locked ? null : () => Navigator.of(context).pop(true),
          child: Text(
            _locked
                ? l.exclusiveNoticeWait(_remaining)
                : l.exclusiveNoticeConfirm,
          ),
        ),
      ],
      ),
    );
  }

  Widget _diagram(AppLocalizations l, AuraPalette p) {
    return Container(
      height: 96,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: p.panelRaised,
        borderRadius: BorderRadius.circular(AuraRadius.md),
        border: Border.all(color: p.hairline),
      ),
      child: AnimatedBuilder(
        animation: _loop,
        builder: (context, _) {
          final t = _loop.value;
          return Row(
            children: [
              _node(p, Icons.music_note_rounded, l.exclusiveNoticeMediaTag),
              Expanded(child: _link(t, p)),
              Transform.scale(
                scale: 1 + 0.04 * math.sin(t * 2 * math.pi),
                child: _node(p, Icons.graphic_eq_rounded, 'AuraDSP',
                    highlight: true),
              ),
              Expanded(child: _link((t + 0.5) % 1.0, p)),
              _node(p, Icons.alarm_rounded, l.exclusiveNoticeAlarmTag),
            ],
          );
        },
      ),
    );
  }

  Widget _node(AuraPalette p, IconData icon, String label,
      {bool highlight = false}) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: (highlight ? p.accent : p.textDim).withValues(alpha: 0.12),
            shape: BoxShape.circle,
            border: Border.all(color: highlight ? p.accent : p.hairline),
          ),
          child: Icon(icon, size: 18, color: highlight ? p.accent : p.text),
        ),
        const SizedBox(height: 4),
        Text(
          label,
          style: captionOf(p, color: p.textDim)
              .copyWith(fontSize: 10, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }

  Widget _link(double t, AuraPalette p) {
    return SizedBox(
      height: 34,
      child: CustomPaint(
        painter: _FlowLinkPainter(progress: t, color: p.accent),
      ),
    );
  }

  Widget _line(AuraPalette p, IconData icon, String text, {Color? color}) {
    final c = color ?? p.accent;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 15, color: c),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: captionOf(p, color: color ?? p.text).copyWith(fontSize: 12),
          ),
        ),
      ],
    );
  }
}

/// 流向连线：底轨 + 沿轨循环移动的光点（带短拖尾）。
class _FlowLinkPainter extends CustomPainter {
  _FlowLinkPainter({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 6 || size.height <= 0) return;
    final y = size.height / 2;
    canvas.drawLine(
      Offset(2, y),
      Offset(size.width - 2, y),
      Paint()
        ..color = color.withValues(alpha: 0.25)
        ..strokeWidth = 1,
    );
    final x = 2 + (size.width - 4) * progress.clamp(0.0, 1.0);
    for (var i = 2; i >= 0; i--) {
      final tx = x - i * 7.0;
      if (tx < 2 || tx > size.width - 2) continue;
      final alpha = i == 0 ? 1.0 : (0.35 / i);
      canvas.drawCircle(
        Offset(tx, y),
        i == 0 ? 3.0 : 1.8,
        Paint()
          ..color = color.withValues(alpha: alpha)
          ..maskFilter = i == 0
              ? const MaskFilter.blur(BlurStyle.normal, 3)
              : null,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _FlowLinkPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}
